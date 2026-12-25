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

    func pullAll() async throws {
        let list = Dictionary(try await MALClient.shared.wholeList().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for manga in Store.library() {
            guard let record = manga.tracking, !record.needsSync, let item = list[record.malID] else { continue }
            apply(item, to: record)
            markRead(manga, upTo: record.progress)
        }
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
