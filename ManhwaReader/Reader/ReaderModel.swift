import Combine
import SwiftUI

struct ReaderPage: Hashable {
    var chapterKey: String
    var index: Int
    var request: ImageRequest
    var id: String { "\(chapterKey)#\(index)" }
}

enum ReaderItem: Hashable {
    case page(ReaderPage)
    /// The card between two chapters.
    case transition(finished: String, next: String?)
}

enum ReaderCommand {
    case turn(Int)
    case jump(itemIndex: Int)
}

/// Decides what the reader shows and remembers where you are.
@MainActor
final class ReaderModel: ObservableObject {
    let manga: Manga
    @Published private(set) var items: [ReaderItem] = []
    @Published private(set) var chapter: Chapter
    @Published private(set) var pageIndex = 0
    @Published private(set) var pageCount = 0
    @Published private(set) var isLoading = false
    @Published var errorText: String?
    /// Changes when the list is replaced instead of extended.
    @Published private(set) var generation = 0
    private(set) var startItem = 0
    /// Where to continue within the first page shown, from 0 to 1.
    private(set) var startFraction = 0.0
    /// Where the middle of the screen is within the current page. Set by the page view.
    var pageFraction = 0.0

    let commands = PassthroughSubject<ReaderCommand, Never>()
    private let order: [Chapter]
    private var loadedKeys: [String] = []
    private var finished = Set<String>()
    private var appending = false
    private var loadTask: Task<Void, Never>?
    private var lastTick = Date.now

    init(manga: Manga, chapter: Chapter) {
        self.manga = manga
        self.chapter = chapter
        var order = Library.readingOrder(manga, preferring: chapter.scanlator)
        // The chapter that was tapped always replaces another version with the same number.
        if !order.contains(where: { $0.key == chapter.key }) {
            if let i = order.firstIndex(where: { $0.number == chapter.number }) { order[i] = chapter } else { order.append(chapter) }
        }
        self.order = order
    }

    func neighbour(_ step: Int) -> Chapter? {
        guard let i = order.firstIndex(where: { $0.key == chapter.key }), order.indices.contains(i + step) else { return nil }
        return order[i + step]
    }

    private func neighbour(after key: String) -> Chapter? {
        guard let i = order.firstIndex(where: { $0.key == key }), order.indices.contains(i + 1) else { return nil }
        return order[i + 1]
    }

    func name(_ key: String?) -> String? { order.first { $0.key == key }?.name }

    func open(_ target: Chapter, fromStart: Bool = false) {
        loadTask?.cancel()
        saveProgress()
        chapter = target
        errorText = nil
        isLoading = true
        items = []
        loadedKeys = []
        generation += 1
        loadTask = Task {
            do {
                let pages = try await fetch(target)
                try Task.checkCancellation()
                let start = fromStart || target.read ? 0 : min(target.lastPage, pages.count - 1)
                loadedKeys = [target.key]
                startItem = start
                startFraction = fromStart || target.read || start != target.lastPage ? 0 : target.lastFraction
                pageFraction = startFraction
                pageCount = pages.count
                pageIndex = start
                items = pages.map(ReaderItem.page) + [.transition(finished: target.key, next: neighbour(1)?.key)]
                generation += 1
                isLoading = false
                Library.recordHistory(target)
                Store.save()
            } catch {
                guard !Task.isCancelled else { return }
                isLoading = false
                errorText = error.localizedDescription
            }
        }
    }

    private func fetch(_ chapter: Chapter) async throws -> [ReaderPage] {
        let key = chapter.key
        let list: [ImageRequest]
        if chapter.downloaded {
            list = DownloadManager.files(key).map { ImageRequest(url: $0.absoluteString) }
        } else {
            let localPages = await LocalDiskDownloader.shared.localPages(
                seriesId: manga.key,
                chapterId: key
            )
            if !localPages.isEmpty {
                list = localPages.map { ImageRequest(url: $0.absoluteString) }
            } else {
                let pages = try await SourceManager.shared.source(manga.sourceID).pages(chapter.remoteID)
                let remoteURLs = pages.compactMap { URL(string: $0.url) }
                let resolved = await OfflineChapterLoader.resolvePages(
                    seriesId: manga.key,
                    chapterId: key,
                    remotePages: remoteURLs
                )
                if resolved.first?.isFileURL == true {
                    list = resolved.map { ImageRequest(url: $0.absoluteString) }
                } else {
                    list = pages.map { ImageRequest(url: $0.url, headers: $0.headers ?? [:]) }
                }
            }
        }
        guard !list.isEmpty else { throw AppError("This chapter has no pages.") }
        chapter.pageCount = list.count
        return list.enumerated().map { ReaderPage(chapterKey: key, index: $0.offset, request: $0.element) }
    }

    /// Adds the next chapter to the end so scrolling never has to stop.
    private func appendNext() {
        guard !appending, let last = loadedKeys.last, let next = neighbour(after: last) else { return }
        appending = true
        let current = generation
        Task {
            defer { appending = false }
            guard let pages = try? await fetch(next), current == generation else { return }
            loadedKeys.append(next.key)
            items += pages.map(ReaderItem.page) + [.transition(finished: next.key, next: neighbour(after: next.key)?.key)]
        }
    }

    // MARK: Position, reported by the page view

    func reached(_ index: Int, paged: Bool) {
        guard items.indices.contains(index) else { return }
        if index >= items.count - 5 { appendNext() }
        switch items[index] {
        case .page(let page):
            if page.chapterKey != chapter.key {
                guard let new = order.first(where: { $0.key == page.chapterKey }) else { return }
                saveProgress()
                chapter = new
                pageCount = new.pageCount
                Library.recordHistory(new)
            }
            if pageIndex != page.index { pageIndex = page.index }
            if paged, page.index == pageCount - 1 { finish(page.chapterKey) }
        case .transition(let key, _):
            finish(key)
        }
    }

    func finish(_ key: String) {
        guard finished.insert(key).inserted, let done = order.first(where: { $0.key == key }) else { return }
        guard !AppSettings.shared.incognito else { return }
        let sameNumber = done.number > 0 ? manga.chapters.filter { $0.number == done.number && !$0.read } : []
        Library.setRead(Array(Set(sameNumber + [done])), true)
        if AppSettings.shared.deleteAfterRead, done.downloaded { DownloadManager.shared.delete([done]) }
    }

    func scrub(to page: Int) {
        let target = items.firstIndex { if case .page(let p) = $0 { p.chapterKey == chapter.key && p.index == page } else { false } }
        if let target { commands.send(.jump(itemIndex: target)) }
    }

    func saveProgress() {
        let now = Date.now
        // Long gaps mean the phone was put down.
        let seconds = min(now.timeIntervalSince(lastTick), 300)
        lastTick = now
        guard !AppSettings.shared.incognito, pageCount > 0 else { return }
        manga.readSeconds += seconds
        if !finished.contains(chapter.key), !chapter.read {
            chapter.lastPage = pageIndex
            chapter.lastFraction = pageFraction
        }
        Store.save()
    }

    func close() {
        loadTask?.cancel()
        saveProgress()
        manga.recount()
        Store.save()
    }

    static func localPages(for chapterKey: String) -> [URL] {
        DownloadManager.files(chapterKey).filter { url in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            return size > 0
        }
    }
}
