import Foundation
import SwiftData

/// One row on the Extensions screen.
struct AvailableExtension: Identifiable, Hashable {
    enum Kind: Hashable { case plugin(SourceKind), mihon }
    var id: String
    var name: String
    var lang: String
    var version: String
    var nsfw: Bool
    var kind: Kind
    var website: String?
    var codeURL: String?
    var iconURL: String?
    var repoURL: String
}

/// This app's own repository format (see repo/index.json).
struct NativeRepoIndex: Codable {
    struct Entry: Codable {
        var id: String
        var name: String
        var lang: String
        var version: String
        var type: SourceKind
        var url: String
        var baseUrl: String?
        var iconUrl: String?
        var nsfw: Bool?
    }
    var name: String
    var sources: [Entry]
}

/// One entry of a Mihon/Tachiyomi `index.min.json`.
struct MihonExtension: Decodable {
    struct Source: Decodable { var name: String; var lang: String; var baseUrl: String? }
    var name: String
    var pkg: String
    var lang: String
    var version: String
    var nsfw: Int?
    var sources: [Source]?
}

enum RepoParser {
    static func parse(_ data: Data, repoURL: String) throws -> (name: String, items: [AvailableExtension]) {
        let decoder = JSONDecoder()
        if let native = try? decoder.decode(NativeRepoIndex.self, from: data) {
            let base = URL(string: repoURL)
            let items = native.sources.filter { $0.type != .builtin }.map {
                AvailableExtension(id: $0.id, name: $0.name, lang: $0.lang, version: $0.version, nsfw: $0.nsfw ?? false,
                                   kind: .plugin($0.type), website: $0.baseUrl,
                                   codeURL: URL(string: $0.url, relativeTo: base)?.absoluteString, iconURL: $0.iconUrl, repoURL: repoURL)
            }
            return (native.name, items)
        }
        if let mihon = try? decoder.decode([MihonExtension].self, from: data) {
            let items = mihon.map {
                AvailableExtension(id: $0.pkg, name: $0.name.replacingOccurrences(of: "Tachiyomi: ", with: ""), lang: $0.lang,
                                   version: $0.version, nsfw: ($0.nsfw ?? 0) != 0, kind: .mihon,
                                   website: $0.sources?.compactMap(\.baseUrl).first, codeURL: nil, iconURL: nil, repoURL: repoURL)
            }
            return (URL(string: repoURL)?.pathComponents.dropFirst().first ?? "Mihon repository", items)
        }
        let start = String(decoding: data.prefix(500), as: UTF8.self).lowercased()
        if start.contains("<html") || start.contains("<!doctype") { throw AppError("This is a website, not a repository. Open it in Browse > Web instead.") }
        if repoURL.lowercased().hasSuffix(".pb") { throw AppError("This is a list of Android extensions for Mihon. They cannot run in this app.") }
        throw AppError("This address is not an extension repository.")
    }
}

@MainActor
final class SourceManager: ObservableObject {
    static let shared = SourceManager()
    static let officialRepo = "https://raw.githubusercontent.com/toi2/manhwa-reader/main/repo/index.json"

    @Published private(set) var available: [AvailableExtension] = []
    @Published var repoErrors: [String: String] = [:]
    private var running: [String: any MangaSource] = [:]

    /// Makes sure the bundled sources exist. Runs at every launch, so app updates refresh them.
    func prepare() {
        let dex = record(MangaDexSource.id) ?? insert(SourceRecord(id: MangaDexSource.id, name: "MangaDex", lang: "all", version: "1.0", kind: .builtin))
        dex.trusted = true
        dex.baseURL = "https://mangadex.org"

        bundled("webtoon", "WEBTOON", lang: "all", version: "1.1.0", site: "https://www.webtoons.com")
        bundled("peppercarrot", "Pepper&Carrot", lang: "en", version: "1.0.0", site: "https://www.peppercarrot.com")
        if ((try? Store.context.fetchCount(FetchDescriptor<ExtensionRepo>())) ?? 0) == 0 && (!UserDefaults.standard.bool(forKey: "didAddRepo") || ProcessInfo.processInfo.arguments.contains("-inMemory")) {
            Store.context.insert(ExtensionRepo(url: Self.officialRepo, name: "Manhwa Reader sources"))
            UserDefaults.standard.set(true, forKey: "didAddRepo")
        }
        Store.save()
    }

    /// Adds a plugin that ships with the app, or updates it when the app has a newer version.
    private func bundled(_ id: String, _ name: String, lang: String, version: String, site: String) {
        guard let url = Bundle.main.url(forResource: id, withExtension: "js"), let code = try? String(contentsOf: url, encoding: .utf8) else { return }
        let existing = record(id)
        if let existing, existing.version.compare(version, options: .numeric) != .orderedAscending { return }
        let plugin = existing ?? insert(SourceRecord(id: id, name: name, lang: lang, version: version, kind: .js))
        plugin.version = version
        plugin.code = code
        plugin.baseURL = site
        plugin.trusted = true
    }

    private func insert(_ record: SourceRecord) -> SourceRecord {
        Store.context.insert(record)
        return record
    }

    func record(_ id: String) -> SourceRecord? {
        try? Store.context.fetch(FetchDescriptor<SourceRecord>(predicate: #Predicate { $0.id == id })).first
    }

    func name(_ id: String) -> String {
        if id == LocalSource.id { return "My files" }
        return id.hasPrefix(WebSource.prefix) ? String(id.dropFirst(WebSource.prefix.count)) : (record(id)?.name ?? id)
    }

    /// Sources that are switched on, trusted, and allowed by the 18+ setting. Pinned ones come first.
    func active() -> [SourceRecord] {
        let all = (try? Store.context.fetch(FetchDescriptor<SourceRecord>(sortBy: [SortDescriptor(\.name)]))) ?? []
        let usable = all.filter { $0.enabled && $0.trusted && (!$0.nsfw || AppSettings.shared.showNSFW) }
        return usable.filter(\.pinned) + usable.filter { !$0.pinned }
    }

    func source(_ id: String) throws -> any MangaSource {
        if id == LocalSource.id { return LocalSource() }
        if id.hasPrefix(WebSource.prefix) { return WebSource() }
        if let source = running[id] { return source }
        guard let record = record(id) else { throw AppError("The source \"\(id)\" is not installed.") }
        guard record.trusted else { throw AppError("\(record.name) is not trusted yet. You can trust it in Browse > Extensions.") }
        let source: any MangaSource
        switch record.kind {
        case .builtin: source = MangaDexSource()
        case .js: source = JSSource(name: record.name, code: record.code)
        case .json: source = try DeclarativeSource(code: record.code)
        }
        running[id] = source
        return source
    }

    // MARK: Repositories

    func refreshRepos() async {
        let repos = (try? Store.context.fetch(FetchDescriptor<ExtensionRepo>())) ?? []
        var found: [AvailableExtension] = []
        repoErrors = [:]
        for repo in repos {
            let url = repo.url
            do {
                let parsed = try RepoParser.parse(try await HTTP.data(url), repoURL: url)
                found += parsed.items
            } catch { repoErrors[url] = error.localizedDescription }
        }
        available = found
    }

    func addRepo(_ address: String) async throws {
        let url = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = try RepoParser.parse(try await HTTP.data(url), repoURL: url)
        let existing = try Store.context.fetchCount(FetchDescriptor<ExtensionRepo>(predicate: #Predicate { $0.url == url }))
        guard existing == 0 else { throw AppError("You already added this repository.") }
        Store.context.insert(ExtensionRepo(url: url, name: parsed.name))
        Store.save()
        available.removeAll { $0.repoURL == url }
        available += parsed.items
    }

    func removeRepo(_ repo: ExtensionRepo) {
        available.removeAll { $0.repoURL == repo.url }
        Store.context.delete(repo)
        Store.save()
    }

    /// Installs or updates a plugin. The user confirms trust on screen before this runs.
    func install(_ item: AvailableExtension) async throws {
        guard case .plugin(let kind) = item.kind, let codeURL = item.codeURL else { throw AppError("Android extensions cannot run on iPhone.") }
        guard item.id != MangaDexSource.id else { throw AppError("This plugin uses a reserved name.") }
        if let current = record(item.id), let origin = current.repoURL, origin != item.repoURL {
            throw AppError("A plugin with the same ID is already installed from another repository. Uninstall it first.")
        }
        let code = String(decoding: try await HTTP.data(codeURL), as: UTF8.self)
        if kind == .json { _ = try DeclarativeSource(code: code) }
        let target = record(item.id) ?? insert(SourceRecord(id: item.id, name: item.name, lang: item.lang, version: item.version, kind: kind))
        target.name = item.name
        target.lang = item.lang
        target.version = item.version
        target.kindRaw = kind.rawValue
        target.code = code
        target.baseURL = item.website ?? ""
        target.iconURL = item.iconURL
        target.nsfw = item.nsfw
        target.repoURL = item.repoURL
        target.trusted = true
        running[item.id] = nil
        Store.save()
    }

    func uninstall(_ record: SourceRecord) {
        running[record.id] = nil
        Store.context.delete(record)
        Store.save()
    }
}
