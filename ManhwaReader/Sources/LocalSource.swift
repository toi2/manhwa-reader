import Foundation

/// Where imported comics live: LocalComics/<series>/<chapter>/0001.jpg, plus a list of chapters per series.
enum LocalFiles {
    static let scheme = "local:"

    static let folder: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "LocalComics")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Series and chapter folders are always named by a UUID, so a damaged backup can never point somewhere else.
    static func directory(_ id: String) throws -> URL {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...2).contains(parts.count), parts.allSatisfy({ UUID(uuidString: $0) != nil }) else { throw AppError("This comic is not on this iPhone.") }
        return parts.reduce(folder) { $0.appending(path: $1) }
    }

    /// Turns "local:series/chapter/0001.jpg" into a file. The full path is never saved, because iOS moves the app's folder on updates.
    static func file(_ address: String) throws -> URL {
        var parts = address.dropFirst(scheme.count).split(separator: "/").map(String.init)
        guard parts.count == 3, let name = parts.popLast(), !name.hasPrefix(".") else { throw AppError("This comic is not on this iPhone.") }
        return try directory(parts.joined(separator: "/")).appending(path: name)
    }

    static func pages(_ chapterID: String) -> [URL] {
        guard let folder = try? directory(chapterID),
              let list = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return list.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func chapters(_ seriesID: String) -> [SChapter] {
        guard let file = try? directory(seriesID).appending(path: "chapters.json"), let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([SChapter].self, from: data)) ?? []
    }

    static func save(_ chapters: [SChapter], for seriesID: String) throws {
        try JSONEncoder().encode(chapters).write(to: try directory(seriesID).appending(path: "chapters.json"), options: .atomic)
    }
}

/// Comics you imported yourself. It answers the same questions as MangaDex, but from the phone's storage.
struct LocalSource: MangaSource {
    static let id = "local"

    func popular(page: Int) async throws -> SResults { SResults(items: [], hasNext: false) }
    func latest(page: Int) async throws -> SResults { SResults(items: [], hasNext: false) }
    func search(_ query: String, page: Int) async throws -> SResults { SResults(items: [], hasNext: false) }

    /// The cover is the first page of the first chapter. The empty title keeps the one you chose.
    func details(_ id: String) async throws -> SManga {
        let first = LocalFiles.chapters(id).min { ($0.number ?? 0) < ($1.number ?? 0) }
        let page = first.flatMap { LocalFiles.pages($0.id).first?.lastPathComponent }
        return SManga(id: id, title: "", cover: first.flatMap { c in page.map { "\(LocalFiles.scheme)\(c.id)/\($0)" } })
    }

    func chapters(_ id: String) async throws -> [SChapter] {
        LocalFiles.chapters(id).sorted { ($0.number ?? 0) > ($1.number ?? 0) }
    }

    func pages(_ chapterID: String) async throws -> [SPage] {
        let pages = LocalFiles.pages(chapterID).map { SPage(url: "\(LocalFiles.scheme)\(chapterID)/\($0.lastPathComponent)") }
        guard !pages.isEmpty else { throw AppError("This comic's files are not on this iPhone. Import them again.") }
        return pages
    }
}
