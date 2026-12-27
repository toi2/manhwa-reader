import Compression
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Everything in a backup file. Downloads and logins are not included.
struct BackupFile: Codable {
    struct MangaItem: Codable {
        var sourceID, remoteID, title, author, artist, synopsis, genres, status: String
        var cover, webURL, readerMode: String?
        var malID: Int?
        var inLibrary: Bool
        var dateAdded: Date
        var lastReadAt, lastUpdatedAt, lastCheckedAt: Date?
        var readSeconds: Double
        var categories: [String]
        var chapters: [ChapterItem]
        var tracking: TrackingItem?
    }
    struct ChapterItem: Codable {
        var id, name, scanlator: String
        var number: Double
        var order: Int
        var dateUpload: Date?
        var dateFetched: Date
        var externalURL: String?
        var read, bookmarked, isUpdate: Bool
        var lastPage: Int
        /// Missing in older backups.
        var lastFraction: Double?
        var readAt: Date?
    }
    struct TrackingItem: Codable {
        var malID: Int
        var title, status: String
        var score, progress, total: Int
        var start, finish: Date?
    }
    struct SourceItem: Codable {
        var id, name, lang, version, kind, code, baseURL: String
        var iconURL, repoURL: String?
        var nsfw, enabled, pinned: Bool
    }
    var format = "manhwa-reader-backup"
    var version = 1
    var created = Date.now
    var categories: [String]
    var repos: [String]
    var sources: [SourceItem]
    var manga: [MangaItem]
}

@MainActor
enum Backup {
    static func export() throws -> Data {
        let all = try Store.context.fetch(FetchDescriptor<Manga>())
        let kept = all.filter { m in m.inLibrary || m.chapters.contains { $0.read || $0.history != nil } }
        let manga = kept.map { m in
            BackupFile.MangaItem(
                sourceID: m.sourceID, remoteID: m.remoteID, title: m.title, author: m.author, artist: m.artist, synopsis: m.synopsis,
                genres: m.genresText, status: m.statusRaw, cover: m.coverURL, webURL: m.webURL, readerMode: m.readerModeRaw, malID: m.malID,
                inLibrary: m.inLibrary, dateAdded: m.dateAdded, lastReadAt: m.lastReadAt, lastUpdatedAt: m.lastUpdatedAt,
                lastCheckedAt: m.lastCheckedAt, readSeconds: m.readSeconds, categories: m.categories.map(\.name),
                chapters: m.chapters.map { c in
                    BackupFile.ChapterItem(id: c.remoteID, name: c.name, scanlator: c.scanlator, number: c.number, order: c.sourceOrder,
                                           dateUpload: c.dateUpload, dateFetched: c.dateFetched, externalURL: c.externalURL, read: c.read,
                                           bookmarked: c.bookmarked, isUpdate: c.isUpdate, lastPage: c.lastPage, lastFraction: c.lastFraction, readAt: c.history?.readAt)
                },
                tracking: m.tracking.map { t in
                    BackupFile.TrackingItem(malID: t.malID, title: t.title, status: t.statusRaw, score: t.score, progress: t.progress,
                                            total: t.totalChapters, start: t.startDate, finish: t.finishDate)
                })
        }
        let sources = try Store.context.fetch(FetchDescriptor<SourceRecord>()).map { s in
            BackupFile.SourceItem(id: s.id, name: s.name, lang: s.lang, version: s.version, kind: s.kindRaw, code: s.code, baseURL: s.baseURL,
                                  iconURL: s.iconURL, repoURL: s.repoURL, nsfw: s.nsfw, enabled: s.enabled, pinned: s.pinned)
        }
        let file = BackupFile(categories: Store.categories().map(\.name), repos: try Store.context.fetch(FetchDescriptor<ExtensionRepo>()).map(\.url),
                              sources: sources, manga: manga)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(file)
    }

    /// Adds a backup to what is already here. Read marks are never removed.
    static func restore(_ data: Data) throws -> Int {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(BackupFile.self, from: data), file.format == "manhwa-reader-backup" else {
            throw AppError("This file is not a Manhwa Reader backup.")
        }
        for name in file.categories { _ = Store.category(named: name) }
        let repos = Set(try Store.context.fetch(FetchDescriptor<ExtensionRepo>()).map(\.url))
        for url in file.repos where !repos.contains(url) {
            Store.context.insert(ExtensionRepo(url: url, name: URL(string: url)?.host ?? url))
        }
        for s in file.sources where SourceManager.shared.record(s.id) == nil {
            let new = SourceRecord(id: s.id, name: s.name, lang: s.lang, version: s.version, kind: SourceKind(rawValue: s.kind) ?? .js)
            new.code = s.code; new.baseURL = s.baseURL; new.iconURL = s.iconURL; new.repoURL = s.repoURL
            new.nsfw = s.nsfw; new.enabled = s.enabled; new.pinned = s.pinned
            // Plugin code from a file has to be trusted again by hand.
            new.trusted = false
            Store.context.insert(new)
        }
        for item in file.manga { restore(item) }
        Store.save()
        return file.manga.count
    }

    private static func restore(_ item: BackupFile.MangaItem) {
        let key = Manga.key(item.sourceID, item.remoteID)
        let manga = Store.manga(key) ?? {
            let new = Manga(sourceID: item.sourceID, remoteID: item.remoteID, title: item.title)
            Store.context.insert(new)
            new.author = item.author; new.artist = item.artist; new.synopsis = item.synopsis; new.genresText = item.genres
            new.statusRaw = item.status; new.coverURL = item.cover; new.webURL = item.webURL; new.malID = item.malID
            new.readerModeRaw = item.readerMode; new.dateAdded = item.dateAdded; new.lastCheckedAt = item.lastCheckedAt
            new.lastUpdatedAt = item.lastUpdatedAt
            return new
        }()
        manga.inLibrary = manga.inLibrary || item.inLibrary
        manga.readSeconds = max(manga.readSeconds, item.readSeconds)
        manga.lastReadAt = [manga.lastReadAt, item.lastReadAt].compactMap { $0 }.max()
        let names = Set(manga.categories.map(\.name))
        manga.categories += item.categories.filter { !names.contains($0) }.map { Store.category(named: $0) }

        let existing = Dictionary(manga.chapters.map { ($0.remoteID, $0) }, uniquingKeysWith: { a, _ in a })
        for c in item.chapters {
            let chapter = existing[c.id] ?? {
                let new = Chapter(mangaKey: key, remoteID: c.id, name: c.name)
                Store.context.insert(new)
                new.manga = manga
                new.number = c.number; new.scanlator = c.scanlator; new.sourceOrder = c.order; new.dateUpload = c.dateUpload
                new.dateFetched = c.dateFetched; new.externalURL = c.externalURL; new.isUpdate = c.isUpdate
                return new
            }()
            chapter.read = chapter.read || c.read
            chapter.bookmarked = chapter.bookmarked || c.bookmarked
            if !chapter.read, c.lastPage > chapter.lastPage || (c.lastPage == chapter.lastPage && (c.lastFraction ?? 0) > chapter.lastFraction) {
                chapter.lastPage = c.lastPage
                chapter.lastFraction = c.lastFraction ?? 0
            }
            if let readAt = c.readAt, chapter.history == nil {
                let h = HistoryItem(chapter: chapter, readAt: readAt)
                Store.context.insert(h)
                chapter.history = h
            }
        }
        if manga.tracking == nil, let t = item.tracking {
            let record = TrackingRecord(malID: t.malID, title: t.title)
            Store.context.insert(record)
            record.statusRaw = t.status; record.score = t.score; record.progress = t.progress
            record.totalChapters = t.total; record.startDate = t.start; record.finishDate = t.finish
            manga.tracking = record
        }
        manga.recount()
    }
}

struct BackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

// MARK: - Mihon backups

/// Reads Mihon's `.tachibk` files, which are gzip-compressed Protocol Buffers.
enum MihonBackup {
    static func isMihon(_ data: Data) -> Bool { data.starts(with: [0x1f, 0x8b]) }

    static func candidates(_ data: Data) throws -> [ImportCandidate] {
        let root = try Proto(isMihon(data) ? try gunzip(data) : data)
        // A series refers to its categories by their order number.
        var categories: [UInt64: String] = [:]
        for c in try root.messages(2) { categories[c.number(2) ?? 0] = c.text(1) }
        var sourceNames: [UInt64: String] = [:]
        for s in try root.messages(101) { sourceNames[s.number(2) ?? 0] = s.text(1) }

        let result: [ImportCandidate] = try root.messages(1).enumerated().compactMap { index, m in
            guard let title = m.text(3), !title.isEmpty else { return nil }
            // Favourite is true unless the file says otherwise.
            guard m.number(100) != 0 else { return nil }
            let url = m.text(2) ?? ""
            let sourceName = sourceNames[m.number(1) ?? 0] ?? "Unknown source"
            var read = Set<Double>(), marked = Set<Double>()
            for c in try m.messages(16) {
                let number = c.float(9).map { (Double($0) * 1000).rounded() / 1000 } ?? c.text(2)?.chapterNumber ?? -1
                guard number >= 0 else { continue }
                if c.number(4) == 1 { read.insert(number) }
                if c.number(5) == 1 { marked.insert(number) }
            }
            let mal = try m.messages(18).first { $0.number(1) == 1 }
            let malID = mal.flatMap { $0.number(100) ?? $0.number(3) }.flatMap { $0 > 0 ? Int(exactly: $0) : nil }
            var c = ImportCandidate(id: "mihon\(index)", title: title, cover: m.text(9),
                                    category: m.numbers(17).compactMap { categories[$0] }.first,
                                    detail: "\(sourceName) · \(read.count) chapters read", malID: malID)
            c.readNumbers = read
            c.bookmarks = marked
            if sourceName.hasPrefix("MangaDex"), let id = url.split(separator: "/").last.map(String.init), UUID(uuidString: id) != nil {
                c.direct = (MangaDexSource.id, id)
            }
            return c
        }
        guard !result.isEmpty else { throw AppError("No series were found in this backup.") }
        return result
    }

    static func gunzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        let broken = AppError("This backup file is damaged.")
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { throw broken }
        let flags = bytes[3]
        var i = 10
        if flags & 4 != 0 { i += 2 + Int(bytes[10]) + Int(bytes[11]) << 8 }
        for flag in [UInt8(8), 16] where flags & flag != 0 {
            while i < bytes.count, bytes[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 2 != 0 { i += 2 }
        guard i < bytes.count - 8 else { throw broken }

        let body = Data(bytes[i..<max(i, bytes.count - 8)])
        var output = Data()
        do {
            let filter = try OutputFilter(.decompress, using: .zlib) { if let chunk = $0 { output.append(chunk) } }
            try filter.write(body)
            try filter.finalize()
        } catch { throw broken }
        return output
    }
}

/// A tiny Protocol Buffers reader.
struct Proto {
    private enum Value { case number(UInt64), bytes(Data), fixed32(UInt32) }
    private var fields: [Int: [Value]] = [:]

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        var i = 0
        let broken = AppError("This backup file is damaged.")
        func varint() throws -> UInt64 {
            var value: UInt64 = 0, shift: UInt64 = 0
            while true {
                guard i < bytes.count, shift < 64 else { throw broken }
                let byte = bytes[i]
                i += 1
                value |= UInt64(byte & 0x7f) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
            }
        }
        while i < bytes.count {
            let tag = try varint()
            let field = Int(tag >> 3)
            switch tag & 7 {
            case 0: fields[field, default: []].append(.number(try varint()))
            case 1:
                guard i + 8 <= bytes.count else { throw broken }
                i += 8
            case 2:
                guard let size = Int(exactly: try varint()), size <= bytes.count - i else { throw broken }
                fields[field, default: []].append(.bytes(Data(bytes[i..<(i + size)])))
                i += size
            case 5:
                guard i + 4 <= bytes.count else { throw broken }
                let v = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[i + $1]) << UInt32(8 * $1) }
                fields[field, default: []].append(.fixed32(v))
                i += 4
            default: throw broken
            }
        }
    }

    func number(_ field: Int) -> UInt64? { if case .number(let v)? = fields[field]?.last { v } else { nil } }
    func numbers(_ field: Int) -> [UInt64] { (fields[field] ?? []).compactMap { if case .number(let v) = $0 { v } else { nil } } }
    func text(_ field: Int) -> String? { if case .bytes(let v)? = fields[field]?.last { String(decoding: v, as: UTF8.self) } else { nil } }
    func float(_ field: Int) -> Float? { if case .fixed32(let v)? = fields[field]?.last { Float(bitPattern: v) } else { nil } }
    func messages(_ field: Int) throws -> [Proto] {
        try (fields[field] ?? []).compactMap { if case .bytes(let v) = $0 { try Proto(v) } else { nil } }
    }
}
