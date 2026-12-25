import Foundation

/// MangaDex, through its official public API (api.mangadex.org).
struct MangaDexSource: MangaSource {
    static let id = "mangadex"
    private let api = "https://api.mangadex.org"
    private let pageSize = 24

    private var language: String { AppSettings.shared.chapterLanguage }

    private var ratings: [URLQueryItem] {
        let list = ["safe", "suggestive"] + (AppSettings.shared.showNSFW ? ["erotica", "pornographic"] : [])
        return list.map { URLQueryItem(name: "contentRating[]", value: $0) }
    }

    private func get<T: Decodable>(_ path: String, _ items: [URLQueryItem] = []) async throws -> T {
        var parts = URLComponents(string: api + path)!
        if !items.isEmpty { parts.queryItems = items }
        // URLComponents leaves "+" alone, but servers read it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return try await HTTP.json(T.self, parts.url!.absoluteString)
    }

    private func list(page: Int, _ extra: [URLQueryItem]) async throws -> SResults {
        let offset = (page - 1) * pageSize
        let items = [URLQueryItem(name: "limit", value: "\(pageSize)"), URLQueryItem(name: "offset", value: "\(offset)"),
                     URLQueryItem(name: "includes[]", value: "cover_art")] + ratings + extra
        let result: MDList<MDManga> = try await get("/manga", items)
        return SResults(items: result.data.map { $0.simple(language) }, hasNext: offset + pageSize < min(result.total ?? 0, 10_000))
    }

    /// For Popular and Latest. Searching always covers every type.
    private var readable: [URLQueryItem] {
        AppSettings.shared.comicType.languages.map { URLQueryItem(name: "originalLanguage[]", value: $0) } + [URLQueryItem(name: "hasAvailableChapters", value: "true"), URLQueryItem(name: "availableTranslatedLanguage[]", value: language)]
    }

    func popular(page: Int) async throws -> SResults {
        try await list(page: page, readable + [URLQueryItem(name: "order[followedCount]", value: "desc")])
    }

    func latest(page: Int) async throws -> SResults {
        try await list(page: page, readable + [URLQueryItem(name: "order[latestUploadedChapter]", value: "desc")])
    }

    func search(_ query: String, page: Int) async throws -> SResults {
        try await list(page: page, [URLQueryItem(name: "title", value: query), URLQueryItem(name: "order[relevance]", value: "desc")])
    }

    func details(_ id: String) async throws -> SManga {
        let result: MDOne<MDManga> = try await get("/manga/\(id)", ["cover_art", "author", "artist"].map { URLQueryItem(name: "includes[]", value: $0) })
        return result.data.simple(language)
    }

    func chapters(_ id: String) async throws -> [SChapter] {
        var all: [SChapter] = []
        var offset = 0
        let allRatings = ["safe", "suggestive", "erotica", "pornographic"].map { URLQueryItem(name: "contentRating[]", value: $0) }
        while true {
            let items = [URLQueryItem(name: "limit", value: "500"), URLQueryItem(name: "offset", value: "\(offset)"),
                         URLQueryItem(name: "translatedLanguage[]", value: language), URLQueryItem(name: "includes[]", value: "scanlation_group"),
                         URLQueryItem(name: "order[volume]", value: "desc"), URLQueryItem(name: "order[chapter]", value: "desc")] + allRatings
            let result: MDList<MDChapter> = try await get("/manga/\(id)/feed", items)
            all += result.data.compactMap(\.simple)
            offset += 500
            if result.data.isEmpty || offset >= (result.total ?? 0) { break }
        }
        return all
    }

    func pages(_ chapterID: String) async throws -> [SPage] {
        let home: MDHome = try await get("/at-home/server/\(chapterID)")
        let saver = AppSettings.shared.dataSaver
        let files = saver ? home.chapter.dataSaver : home.chapter.data
        return files.map { SPage(url: "\(home.baseUrl)/\(saver ? "data-saver" : "data")/\(home.chapter.hash)/\($0)", headers: nil) }
    }
}

// MARK: - The shapes of MangaDex's answers

private struct MDList<T: Decodable>: Decodable { var data: [T]; var total: Int? }
private struct MDOne<T: Decodable>: Decodable { var data: T }
private struct MDHome: Decodable {
    struct Files: Decodable { var hash: String; var data: [String]; var dataSaver: [String] }
    var baseUrl: String
    var chapter: Files
}

private struct MDRelation: Decodable {
    struct Attributes: Decodable { var name: String?; var fileName: String? }
    var type: String
    var attributes: Attributes?
}

/// MangaDex sends an empty list instead of an empty object for missing text.
private struct MDText: Decodable {
    var values: [String: String]
    init(from decoder: Decoder) throws {
        values = (try? decoder.singleValueContainer().decode([String: String].self)) ?? [:]
    }
    func best(_ language: String) -> String? {
        values[language] ?? values["en"] ?? values.first { $0.key.hasSuffix("-ro") }?.value ?? values.values.first
    }
}

private struct MDManga: Decodable {
    struct Tag: Decodable { struct A: Decodable { var name: MDText }; var attributes: A }
    struct Attributes: Decodable {
        var title: MDText
        var altTitles: [MDText]
        var description: MDText?
        var links: MDText?
        var status: String?
        var tags: [Tag]
    }
    var id: String
    var attributes: Attributes
    var relationships: [MDRelation]

    func simple(_ language: String) -> SManga {
        let a = attributes
        let localized = a.title.values[language] ?? a.altTitles.compactMap { $0.values[language] }.first
        func names(_ type: String) -> String? {
            let list = relationships.filter { $0.type == type }.compactMap { $0.attributes?.name }
            return list.isEmpty ? nil : list.joined(separator: ", ")
        }
        let file = relationships.first { $0.type == "cover_art" }?.attributes?.fileName
        return SManga(id: id, title: localized ?? a.title.best(language) ?? "Untitled",
                      altTitles: Array(a.title.values.values) + a.altTitles.flatMap { Array($0.values.values) },
                      cover: file.map { "https://uploads.mangadex.org/covers/\(id)/\($0).512.jpg" },
                      author: names("author"), artist: names("artist"),
                      synopsis: a.description?.best(language),
                      genres: a.tags.compactMap { $0.attributes.name.best("en") },
                      status: a.status, webURL: "https://mangadex.org/title/\(id)",
                      malID: a.links?.values["mal"].flatMap(Int.init))
    }
}

private struct MDChapter: Decodable {
    struct Attributes: Decodable {
        var chapter: String?
        var title: String?
        var volume: String?
        var externalUrl: String?
        var isUnavailable: Bool?
        var readableAt: String?
    }
    var id: String
    var attributes: Attributes
    var relationships: [MDRelation]

    var simple: SChapter? {
        let a = attributes
        if a.isUnavailable == true { return nil }
        var name = a.chapter.map { "Chapter \($0)" } ?? "Oneshot"
        if let title = a.title, !title.isEmpty { name = a.chapter == nil ? title : "\(name): \(title)" }
        let groups = relationships.filter { $0.type == "scanlation_group" }.compactMap { $0.attributes?.name }
        return SChapter(id: id, name: name, number: a.chapter.flatMap(Double.init) ?? 0,
                        scanlator: groups.joined(separator: ", "),
                        date: a.readableAt.flatMap { ISO8601DateFormatter().date(from: $0)?.timeIntervalSince1970 },
                        externalURL: a.externalUrl)
    }
}
