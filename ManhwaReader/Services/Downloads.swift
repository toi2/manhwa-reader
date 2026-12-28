import Foundation
import Network
import SwiftData
import UIKit

/// Downloads chapters one after another, a few pages at a time.
@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var paused = false
    @Published private(set) var currentKey: String?
    @Published private(set) var progress = 0.0
    @Published private(set) var queued: Set<String> = []
    /// Explains why nothing was downloaded.
    @Published var notice: String?

    private var worker: Task<Void, Never>?
    private let monitor = NWPathMonitor()
    private var onWifi = true

    static let folder: URL = {
        var url = URL.applicationSupportDirectory.appending(path: "Downloads")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    func start() {
        monitor.pathUpdateHandler = { path in
            let wifi = !path.isExpensive
            Task { @MainActor in
                self.onWifi = wifi
                if wifi { self.resumeWork() }
            }
        }
        monitor.start(queue: .main)
        queued = Set(items().map(\.chapterKey))
        resumeWork()
    }

    func items() -> [DownloadItem] {
        (try? Store.context.fetch(FetchDescriptor<DownloadItem>(sortBy: [SortDescriptor(\.order)]))) ?? []
    }

    func add(_ chapters: [Chapter]) {
        let websiteOnly = chapters.filter { $0.externalURL != nil }
        if let first = websiteOnly.first {
            let place = first.manga.map { SourceManager.shared.name($0.sourceID) } ?? "The website"
            notice = "\(place) chapters open on the website, so they cannot be saved in this app." + (websiteOnly.count < chapters.count ? " The other chapters are downloading." : "")
        }
        var order = (items().last?.order ?? 0) + 1
        for chapter in chapters where !chapter.downloaded && chapter.externalURL == nil && chapter.manga?.sourceID != LocalSource.id && !queued.contains(chapter.key) {
            Store.context.insert(DownloadItem(chapter: chapter, order: order))
            queued.insert(chapter.key)
            order += 1
        }
        Store.save()
        resumeWork()
    }

    func togglePause() {
        paused.toggle()
        if paused { worker?.cancel() } else { resumeWork() }
    }

    func cancel(_ keys: [String]) {
        for item in items() where keys.contains(item.chapterKey) { Store.context.delete(item) }
        keys.forEach { queued.remove($0) }
        Store.save()
        if let currentKey, keys.contains(currentKey) { worker?.cancel() }
    }

    func retryFailed() {
        items().forEach { $0.errorText = nil }
        Store.save()
        resumeWork()
    }

    func move(from: IndexSet, to: Int) {
        var list = items()
        list.move(fromOffsets: from, toOffset: to)
        for (index, item) in list.enumerated() { item.order = index }
        Store.save()
    }

    private func resumeWork() {
        guard worker == nil, !paused else { return }
        worker = Task {
            await run()
            worker = nil
            currentKey = nil
            // Cancelling one chapter should not stop the rest of the queue.
            if !paused, nextItem() != nil { resumeWork() }
        }
    }

    private func nextItem() -> DownloadItem? {
        guard onWifi || !AppSettings.shared.wifiOnly else { return nil }
        return items().first { $0.errorText == nil }
    }

    private func run() async {
        // iOS gives the app a short extra time when it moves to the background.
        let background = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(background) }
        while !Task.isCancelled, let item = nextItem() {
            let key = item.chapterKey
            currentKey = key
            progress = 0
            do {
                try await download(key)
                finish(key)
            } catch {
                if Task.isCancelled { return }
                if let item = items().first(where: { $0.chapterKey == key }) { item.errorText = error.localizedDescription }
                Store.save()
            }
        }
    }

    private func finish(_ key: String) {
        if let item = items().first(where: { $0.chapterKey == key }) { Store.context.delete(item) }
        queued.remove(key)
        Store.save()
    }

    private func download(_ key: String) async throws {
        guard let chapter = Store.chapter(key), let manga = chapter.manga else { return }
        let source = try SourceManager.shared.source(manga.sourceID)
        let pages = try await source.pages(chapter.remoteID)
        guard !pages.isEmpty else { throw AppError("This chapter has no pages.") }

        let final = Self.location(key)
        let temporary = final.appendingPathExtension("part")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)

        // Three workers share the pages: 0, 3, 6… and 1, 4, 7… and 2, 5, 8…
        let step = 1 / Double(pages.count)
        let workers = (0..<3).map { lane in
            Task { @MainActor in
                for index in stride(from: lane, to: pages.count, by: 3) {
                    try Task.checkCancellation()
                    try await Self.save(pages[index], to: temporary.appending(path: String(format: "%04d", index)))
                    self.progress = min(1, self.progress + step)
                }
            }
        }
        try await withTaskCancellationHandler {
            do { for worker in workers { try await worker.value } } catch {
                // Wait for the others to stop too, so none of them writes into the next chapter's progress.
                workers.forEach { $0.cancel() }
                for worker in workers { _ = await worker.result }
                throw error
            }
        } onCancel: { workers.forEach { $0.cancel() } }
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: final)
        try FileManager.default.moveItem(at: temporary, to: final)
        guard let chapter = Store.chapter(key) else { return }
        chapter.downloaded = true
        chapter.pageCount = pages.count
        chapter.manga?.recount()
        Store.save()
    }

    private nonisolated static func save(_ page: SPage, to file: URL) async throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: file.path) {
            let size = (try? fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
            if size > 0 { return }
            try? fm.removeItem(at: file)
        }
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try await fetch(page)
        try data.write(to: file, options: .atomic)
    }

    /// Tries a page up to three times on transient network or cancellation-safe errors.
    private nonisolated static func fetch(_ page: SPage) async throws -> Data {
        let headers = page.headers ?? [:]
        var lastError: Error?
        for attempt in 1...3 {
            do {
                let data = try await ImagePipeline.shared.data(page.url, headers: headers)
                if !data.isEmpty { return data }
                lastError = URLError(.zeroByteResource)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw error
            } catch {
                lastError = error
            }
            if attempt < 3 {
                try? await Task.sleep(for: .seconds(attempt * 2))
            }
        }
        throw lastError ?? URLError(.cannotLoadFromNetwork)
    }

    // MARK: Files

    static func location(_ key: String) -> URL {
        // Keys can hold web addresses, so make them safe to use as a folder name.
        let name = Data(key.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        // File names can be at most 255 characters long.
        let parts = stride(from: 0, to: name.count, by: 200).map { String(name.dropFirst($0).prefix(200)) }
        return parts.reduce(folder) { $0.appending(path: $1) }
    }

    static func files(_ key: String) -> [URL] {
        // Imported comics are read from their own folder.
        if key.hasPrefix(LocalSource.id + "|"), let id = key.split(separator: "|").last { return LocalFiles.pages(String(id)) }
        let list = (try? FileManager.default.contentsOfDirectory(at: location(key), includingPropertiesForKeys: nil)) ?? []
        return list.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func delete(_ chapters: [Chapter]) {
        // Imported comics are the only copy in the app, so "delete after reading" must not touch them.
        for chapter in chapters where chapter.downloaded && chapter.manga?.sourceID != LocalSource.id {
            try? FileManager.default.removeItem(at: Self.location(chapter.key))
            chapter.downloaded = false
        }
        Set(chapters.compactMap(\.manga)).forEach { $0.recount() }
        Store.save()
    }

    func deleteEverything() {
        let all = (try? Store.context.fetch(FetchDescriptor<Chapter>(predicate: #Predicate { $0.downloaded }))) ?? []
        delete(all)
    }



    // MARK: Overwrite Bulk Queue
    func enqueueOverwrite(_ chapters: [Chapter]) {
        for chapter in chapters {
            let dir = Self.location(chapter.key)
            try? FileManager.default.removeItem(at: dir)
            chapter.downloaded = false
        }
        self.enqueue(chapters)
    }
}
