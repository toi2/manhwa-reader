import Foundation
import SwiftData

/// Everything that changes series and chapters goes through here, so counts stay right.
@MainActor
enum Library {
    // MARK: Fetching from sources

    /// Finds the saved series, or creates it from a source result.
    static func manga(for item: SManga, sourceID: String) -> Manga {
        if let existing = Store.manga(Manga.key(sourceID, item.id)) { return existing }
        let manga = Manga(sourceID: sourceID, remoteID: item.id, title: item.title)
        apply(item, to: manga)
        Store.context.insert(manga)
        Store.save()
        return manga
    }

    private static func apply(_ item: SManga, to manga: Manga) {
        if !item.title.isEmpty { manga.title = item.title }
        if let v = item.cover { manga.coverURL = v }
        if let v = item.author { manga.author = v }
        if let v = item.artist { manga.artist = v }
        if let v = item.synopsis { manga.synopsis = v }
        if let v = item.genres { manga.genresText = v.joined(separator: "\n") }
        if let v = item.status { manga.statusRaw = PublicationStatus(rawValue: v.lowercased())?.rawValue ?? "unknown" }
        if let v = item.webURL { manga.webURL = v }
        if let v = item.malID { manga.malID = v }
    }

    /// Updates details and chapters. Returns how many new chapters were found.
    @discardableResult
    static func refresh(_ manga: Manga, details: Bool = true) async throws -> Int {
        let source = try SourceManager.shared.source(manga.sourceID)
        let remoteID = manga.remoteID
        if details { apply(try await source.details(remoteID), to: manga) }
        let fetched = try await source.chapters(remoteID)
        // The series may have been removed while waiting.
        guard !manga.isDeleted, manga.modelContext != nil else { return 0 }
        return merge(fetched, into: manga)
    }

    /// Saves a series found by the browser, without loading the page again.
    static func save(_ found: WebSeries) -> Manga {
        let manga = manga(for: found.manga, sourceID: found.sourceID)
        _ = merge(found.sourceChapters, into: manga)
        return manga
    }

    private static func merge(_ fetched: [SChapter], into manga: Manga) -> Int {
        let firstLoad = manga.lastCheckedAt == nil
        let progress = Double(manga.tracking?.progress ?? 0)
        var existing = Dictionary(manga.chapters.map { ($0.remoteID, $0) }, uniquingKeysWith: { a, _ in a })
        let readNumbers = Set(manga.chapters.filter { $0.read && $0.number > 0 }.map(\.number))
        var seen = Set<String>()
        var added = 0
        for (index, item) in fetched.enumerated() where seen.insert(item.id).inserted {
            let chapter: Chapter
            if let old = existing.removeValue(forKey: item.id) {
                chapter = old
            } else {
                chapter = Chapter(mangaKey: manga.key, remoteID: item.id, name: item.name)
                Store.context.insert(chapter)
                chapter.manga = manga
            }
            let isNew = chapter.number < 0
            let placeholder = item.placeholder == true
            if isNew || !placeholder {
                chapter.name = item.name
                chapter.dateUpload = item.date.map { Date(timeIntervalSince1970: $0) }
                chapter.externalURL = item.externalURL
            }
            chapter.number = max(0, item.number ?? item.name.chapterNumber ?? 0)
            chapter.scanlator = item.scanlator ?? ""
            chapter.sourceOrder = index
            if isNew {
                // A new upload of a chapter that was already read should not come back as unread.
                chapter.read = chapter.number > 0 && (chapter.number <= progress || readNumbers.contains(chapter.number))
                chapter.isUpdate = !firstLoad && manga.inLibrary && !chapter.read && !placeholder
                if chapter.isUpdate { added += 1 }
            }
        }
        // Remove chapters the source deleted, but keep downloads and website links: feeds like
        // WEBTOON's only list the newest episodes. An empty answer removes nothing.
        if !fetched.isEmpty {
            var next = fetched.count
            for old in existing.values.sorted(by: { $0.sourceOrder < $1.sourceOrder }) {
                if old.downloaded || old.externalURL != nil {
                    old.sourceOrder = next
                    next += 1
                } else {
                    manga.chapters.removeAll { $0.key == old.key }
                    Store.context.delete(old)
                }
            }
        }
        manga.lastCheckedAt = .now
        if added > 0 || firstLoad { manga.lastUpdatedAt = manga.chapters.compactMap(\.dateUpload).max() ?? .now }
        manga.recount()
        Store.save()
        return added
    }

    // MARK: Library membership

    static func add(_ manga: Manga, to categories: [MangaCategory]) {
        let isNew = !manga.inLibrary
        if isNew { manga.inLibrary = true; manga.dateAdded = .now }
        manga.categories = categories
        Store.save()
        if isNew { Task { await Tracker.shared.linkIfListed(manga) } }
    }

    static func remove(_ manga: Manga) {
        manga.inLibrary = false
        manga.categories = []
        Store.save()
    }

    // MARK: Chapter state

    static func setRead(_ chapters: [Chapter], _ read: Bool, sync: Bool = true) {
        for chapter in chapters {
            chapter.read = read
            chapter.lastPage = 0
            chapter.lastFraction = 0
        }
        finishChange(chapters)
        guard read, sync, let manga = chapters.first?.manga, let highest = chapters.map(\.number).max() else { return }
        Tracker.shared.chapterFinished(manga, number: highest)
    }

    static func setBookmarked(_ chapters: [Chapter], _ value: Bool) {
        chapters.forEach { $0.bookmarked = value }
        finishChange(chapters)
    }

    private static func finishChange(_ chapters: [Chapter]) {
        Set(chapters.compactMap(\.manga)).forEach { $0.recount() }
        Store.save()
    }

    static func recordHistory(_ chapter: Chapter) {
        guard !AppSettings.shared.incognito else { return }
        if let item = chapter.history {
            item.readAt = .now
        } else {
            let item = HistoryItem(chapter: chapter)
            Store.context.insert(item)
            chapter.history = item
        }
        chapter.manga?.lastReadAt = .now
    }

    /// Oldest to newest, with only one version of each chapter number.
    static func readingOrder(_ manga: Manga, preferring scanlator: String? = nil) -> [Chapter] {
        let readable = manga.chapters.filter { $0.externalURL == nil }
        let sorted = readable.sorted { $0.number != $1.number ? $0.number < $1.number : $0.sourceOrder > $1.sourceOrder }
        guard Set(sorted.map(\.number)).count > 1 else { return sorted }
        var result: [Chapter] = []
        for chapter in sorted {
            if let last = result.last, last.number == chapter.number, last.number > 0 {
                if let scanlator, chapter.scanlator == scanlator, last.scanlator != scanlator { result[result.count - 1] = chapter }
            } else { result.append(chapter) }
        }
        return result
    }

    /// The chapter the Start/Resume button opens.
    static func resumeChapter(_ manga: Manga) -> Chapter? {
        var order = readingOrder(manga)
        // Series that can only be read on the publisher's website.
        if order.isEmpty { order = manga.chapters.sorted { $0.number < $1.number } }
        let unfinished = order.filter { $0.started }.max { ($0.history?.readAt ?? .distantPast) < ($1.history?.readAt ?? .distantPast) }
        if let unfinished { return unfinished }
        if let lastRead = order.lastIndex(where: \.read), let next = order[(lastRead + 1)...].first { return next }
        return order.first { !$0.read } ?? order.last
    }

    // MARK: Migration

    /// Copies progress, bookmarks and categories to the same series on another source.
    static func migrate(_ old: Manga, to item: SManga, sourceID: String) async throws -> Manga {
        let new = manga(for: item, sourceID: sourceID)
        guard new.key != old.key else { throw AppError("This is the same series on the same source.") }
        try await refresh(new)
        // Without chapters there is nowhere to keep the reading progress.
        guard !new.chapters.isEmpty else { throw AppError("\(SourceManager.shared.name(sourceID)) has no chapters for \"\(new.title)\", so nothing was moved.") }
        transfer(old, to: new)
        return new
    }

    /// Moves progress and settings to a series whose chapters are already loaded, then takes the old one out of the library.
    static func transfer(_ old: Manga, to new: Manga) {
        let read = Set(old.chapters.filter(\.read).map(\.number))
        let marked = Set(old.chapters.filter(\.bookmarked).map(\.number))
        let pages = Dictionary(old.chapters.filter(\.started).map { ($0.number, $0.lastPage) }, uniquingKeysWith: max)
        for chapter in new.chapters {
            if read.contains(chapter.number) { chapter.read = true }
            if marked.contains(chapter.number) { chapter.bookmarked = true }
            if !chapter.read, let page = pages[chapter.number] { chapter.lastPage = page }
        }
        new.dateAdded = old.dateAdded
        new.lastReadAt = old.lastReadAt
        new.readSeconds += old.readSeconds
        new.readerModeRaw = old.readerModeRaw
        new.inLibrary = true
        new.categories = old.categories
        if let tracking = old.tracking {
            let cloned = new.tracking ?? TrackingRecord(service: tracking.service, remoteID: tracking.remoteID)
            cloned.remoteID = tracking.remoteID
            cloned.title = tracking.title
            cloned.progress = tracking.progress
            cloned.status = tracking.status
            cloned.score = tracking.score
            new.tracking = cloned
        new.recount()
        old.inLibrary = false
        old.categories = []
        Store.save()
    }
}

/// Checks the whole library for new chapters.
@MainActor
final class LibraryUpdater: ObservableObject {
    static let shared = LibraryUpdater()
    @Published private(set) var isRunning = false
    @Published private(set) var progress = 0.0
    @Published private(set) var current = ""
    @Published var summary: String?

    func run(_ list: [Manga]? = nil) async {
        guard !isRunning else { return }
        let s = AppSettings.shared
        let targets = (list ?? Store.library()).filter { m in
            !(s.skipCompleted && m.status == .completed && m.totalCount > 0)
                && !(s.skipUnstarted && m.readCount == 0 && m.totalCount > 0)
                && !(s.skipUnread && m.unreadCount > 0)
        }
        isRunning = true
        defer { isRunning = false; current = "" }
        var added = 0, failed = 0
        for (index, manga) in targets.enumerated() {
            if Task.isCancelled { break }
            current = manga.title
            progress = Double(index) / Double(max(targets.count, 1))
            do { added += try await Library.refresh(manga, details: false) } catch { failed += 1 }
        }
        progress = 1
        var text = added == 0 ? "No new chapters" : "\(added) new chapter\(added == 1 ? "" : "s")"
        if failed > 0 { text += ". Could not check \(failed) series" }
        summary = text
    }
}
}
