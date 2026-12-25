import Foundation
import SwiftData

/// Keeps reading progress the same in the app and on MyAnimeList.
@MainActor
final class Tracker {
    static let shared = Tracker()

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func date(_ text: String?) -> Date? { text.flatMap { day.date(from: $0) } }

    /// Called when a chapter is finished. Progress on MyAnimeList only ever goes up.
    func chapterFinished(_ manga: Manga, number: Double) {
        let s = AppSettings.shared
        guard s.autoSync, !s.incognito, let record = manga.tracking else { return }
        let chapter = Int(number)
        guard chapter > record.progress else { return }
        record.progress = record.totalChapters > 0 ? min(chapter, record.totalChapters) : chapter
        if record.startDate == nil { record.startDate = .now }
        if record.totalChapters > 0 && record.progress >= record.totalChapters {
            record.status = .completed
            record.finishDate = record.finishDate ?? .now
        } else if record.status != .reading {
            record.status = .reading
        }
        Task { await send(record) }
    }

    /// Sends one record. If that fails, it stays marked and is sent again at the next launch.
    @discardableResult
    func send(_ record: TrackingRecord) async -> Error? {
        record.needsSync = true
        Store.save()
        var fields = ["status": record.statusRaw, "score": "\(record.score)", "num_chapters_read": "\(record.progress)"]
        if let d = record.startDate { fields["start_date"] = Self.day.string(from: d) }
        if let d = record.finishDate { fields["finish_date"] = Self.day.string(from: d) }
        let sentProgress = record.progress
        do {
            try await MALClient.shared.update(record.malID, fields)
            guard record.modelContext != nil else { return nil }
            if record.progress == sentProgress { record.needsSync = false }
            Store.save()
            return nil
        } catch { return error }
    }

    func sendPending() async {
        guard MALClient.shared.isLoggedIn else { return }
        let waiting = (try? Store.context.fetch(FetchDescriptor<TrackingRecord>(predicate: #Predicate { $0.needsSync }))) ?? []
        for record in waiting { await send(record) }
    }

    func link(_ manga: Manga, to item: MALManga) {
        let record = manga.tracking ?? TrackingRecord(malID: item.id, title: item.title)
        if manga.tracking == nil {
            Store.context.insert(record)
            manga.tracking = record
        }
        record.malID = item.id
        record.title = item.title
        manga.malID = item.id
        apply(item, to: record)
        markRead(manga, upTo: record.progress)
    }

    func unlink(_ manga: Manga) {
        if let record = manga.tracking { manga.tracking = nil; Store.context.delete(record) }
        Store.save()
    }

    /// Brings changes made on MyAnimeList back into the app.
    func pull(_ manga: Manga) async throws {
        guard let record = manga.tracking, !record.needsSync else { return }
        let item = try await MALClient.shared.manga(record.malID)
        guard record.modelContext != nil else { return }
        apply(item, to: record)
        markRead(manga, upTo: record.progress)
    }

    private var listTask: (made: Date, task: Task<[MALManga], Error>)?

    /// Your whole MyAnimeList, kept for ten minutes so adding many series asks only once.
    private func myList(fresh: Bool = false) async throws -> [MALManga] {
        if !fresh, let saved = listTask, saved.made.timeIntervalSinceNow > -600 { return try await saved.task.value }
        let task = Task { try await MALClient.shared.wholeList() }
        listTask = (.now, task)
        do { return try await task.value } catch { listTask = nil; throw error }
    }

    /// Sends waiting changes, links library series that are on your list, and brings progress into the app.
    func syncAll() async throws -> (linked: Int, marked: Int) {
        await sendPending()
        let list = try await myList(fresh: true)
        let byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let library = Store.library()
        let readBefore = library.reduce(0) { $0 + $1.readCount }
        var linked = 0
        for manga in library {
            if let record = manga.tracking {
                guard !record.needsSync, let item = byID[record.malID] else { continue }
                apply(item, to: record)
                markRead(manga, upTo: record.progress)
            } else if let item = Self.match(manga, in: list) {
                link(manga, to: item)
                linked += 1
            }
        }
        return (linked, library.reduce(0) { $0 + $1.readCount } - readBefore)
    }

    /// Links a series that was just added, if it is already on your list.
    func linkIfListed(_ manga: Manga) async {
        guard MALClient.shared.isLoggedIn, manga.tracking == nil, let list = try? await myList() else { return }
        guard manga.modelContext != nil, manga.inLibrary, manga.tracking == nil, let item = Self.match(manga, in: list) else { return }
        link(manga, to: item)
    }

    /// Only the same MyAnimeList number or an identical title counts, so progress never lands on the wrong series.
    static func match(_ manga: Manga, in list: [MALManga]) -> MALManga? {
        let wanted = ImportCandidate(id: manga.key, title: manga.title, detail: "", malID: manga.malID)
        return list.first { Importer.score(wanted, SManga(id: "", title: $0.title, altTitles: $0.allTitles, malID: $0.id)) >= 0.98 }
    }

    private func apply(_ item: MALManga, to record: TrackingRecord) {
        record.totalChapters = item.num_chapters ?? record.totalChapters
        if let s = item.my_list_status {
            record.statusRaw = s.status ?? record.statusRaw
            record.score = s.score ?? 0
            record.progress = s.num_chapters_read ?? 0
            record.startDate = Self.date(s.start_date)
            record.finishDate = Self.date(s.finish_date)
        }
        Store.save()
    }

    private func markRead(_ manga: Manga, upTo progress: Int) {
        guard progress > 0 else { return }
        let done = manga.chapters.filter { !$0.read && $0.number > 0 && $0.number <= Double(progress) }
        if !done.isEmpty { Library.setRead(done, true, sync: false) }
    }
}

/// Runs the sync and reports how it went, for the buttons on screen.
@MainActor
final class MALSync: ObservableObject {
    static let shared = MALSync()
    @Published private(set) var isRunning = false
    @Published var message: String?
    private var lastRun = Date.distantPast

    func run() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            let result = try await Tracker.shared.syncAll()
            lastRun = .now
            message = "\(result.linked) series newly linked.\n\(result.marked) chapters marked as read."
        } catch { message = "Could not sync. \(error.localizedDescription)" }
    }

    /// When the app opens: at most every 30 minutes, and without any messages.
    func runQuietly() async {
        guard MALClient.shared.isLoggedIn, AppSettings.shared.autoSync, !isRunning else { return }
        guard lastRun.timeIntervalSinceNow < -1800 else { await Tracker.shared.sendPending(); return }
        isRunning = true
        defer { isRunning = false }
        if (try? await Tracker.shared.syncAll()) != nil { lastRun = .now }
    }
}
