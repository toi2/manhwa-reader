import AuthenticationServices
import Foundation
import Security

enum MALStatus: String, CaseIterable, Codable {
    case reading, completed, on_hold, dropped, plan_to_read
    var label: String {
        switch self {
        case .reading: "Reading"
        case .completed: "Completed"
        case .on_hold: "On Hold"
        case .dropped: "Dropped"
        case .plan_to_read: "Plan to Read"
        }
    }
}

struct MALManga: Decodable, Identifiable, Hashable {
    struct Picture: Decodable, Hashable { var medium: String?; var large: String? }
    struct Titles: Decodable, Hashable { var synonyms: [String]?; var en: String?; var ja: String? }
    struct ListStatus: Decodable, Hashable {
        var status: String?
        var score: Int?
        var num_chapters_read: Int?
        var start_date: String?
        var finish_date: String?
    }
    var id: Int
    var title: String
    var main_picture: Picture?
    var alternative_titles: Titles?
    var num_chapters: Int?
    var my_list_status: ListStatus?
    var allTitles: [String] {
        ([title, alternative_titles?.en, alternative_titles?.ja].compactMap { $0 } + (alternative_titles?.synonyms ?? [])).filter { !$0.isEmpty }
    }
}

/// Keeps the login in the iPhone's secure storage.
enum Keychain {
    private static func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.toi2.manhwareader", kSecAttrAccount: key]
    }
    static func set(_ data: Data?, for key: String) {
        SecItemDelete(query(key) as CFDictionary)
        guard let data else { return }
        var item = query(key)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
    static func get(_ key: String) -> Data? {
        var item = query(key)
        item[kSecReturnData] = true
        var result: AnyObject?
        return SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }
}

/// Talks to the official MyAnimeList API.
@MainActor
final class MALClient: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = MALClient()
    static let redirect = "manhwareader://mal-auth"

    private struct Token: Codable {
        var access_token: String
        var refresh_token: String
        var expires_in: Double
        var savedAt: Date?
    }

    @Published private(set) var username: String?
    private var token: Token?
    private var session: ASWebAuthenticationSession?
    private var refreshing: Task<Token, Error>?

    var isLoggedIn: Bool { token != nil }

    override init() {
        super.init()
        token = Keychain.get("mal").flatMap { try? JSONDecoder().decode(Token.self, from: $0) }
        username = token == nil ? nil : UserDefaults.standard.string(forKey: "malUsername")
    }

    // MARK: Login

    func login() async throws {
        let clientID = AppSettings.shared.malClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else { throw AppError("Paste your MyAnimeList Client ID first.") }
        // MyAnimeList only supports the "plain" kind of PKCE, where challenge and verifier are the same.
        let verifier = try Self.random(96), state = try Self.random(24)
        var parts = URLComponents(string: "https://myanimelist.net/v1/oauth2/authorize")!
        parts.queryItems = [.init(name: "response_type", value: "code"), .init(name: "client_id", value: clientID),
                            .init(name: "code_challenge", value: verifier), .init(name: "code_challenge_method", value: "plain"),
                            .init(name: "state", value: state), .init(name: "redirect_uri", value: Self.redirect)]
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: parts.url!, callbackURLScheme: "manhwareader") { url, error in
                if let url { continuation.resume(returning: url) } else {
                    let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                    continuation.resume(throwing: cancelled ? CancellationError() : (error ?? AppError("Login failed.")))
                }
            }
            session.presentationContextProvider = self
            self.session = session
            session.start()
        }
        session = nil
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value else { throw AppError("MyAnimeList did not approve the login.") }
        store(try await requestToken(["client_id": clientID, "grant_type": "authorization_code", "code": code,
                                      "code_verifier": verifier, "redirect_uri": Self.redirect]))
        struct User: Decodable { var name: String }
        let user: User = try await get("/users/@me")
        username = user.name
        UserDefaults.standard.set(user.name, forKey: "malUsername")
    }

    func logout() {
        token = nil
        username = nil
        Keychain.set(nil, for: "mal")
        UserDefaults.standard.removeObject(forKey: "malUsername")
    }

    private static func random(_ count: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { throw AppError("Could not create a secure login code.") }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func store(_ new: Token) {
        var new = new
        new.savedAt = .now
        token = new
        Keychain.set(try? JSONEncoder().encode(new), for: "mal")
        objectWillChange.send()
    }

    private func requestToken(_ fields: [String: String]) async throws -> Token {
        var request = URLRequest(url: URL(string: "https://myanimelist.net/v1/oauth2/token")!)
        request.httpMethod = "POST"
        request.httpBody = Self.form(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        return try JSONDecoder().decode(Token.self, from: try await HTTP.data(request))
    }

    private func accessToken() async throws -> String {
        guard let token else { throw AppError("Log in to MyAnimeList first.") }
        if let saved = token.savedAt, saved.addingTimeInterval(token.expires_in - 3600) > .now { return token.access_token }
        if let refreshing { return try await refreshing.value.access_token }
        let clientID = AppSettings.shared.malClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let task = Task { try await requestToken(["client_id": clientID, "grant_type": "refresh_token", "refresh_token": token.refresh_token]) }
        refreshing = task
        defer { refreshing = nil }
        let new = try await task.value
        store(new)
        return new.access_token
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }

    // MARK: Requests

    private static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
        return Data(fields.map { "\(escape($0))=\(escape($1))" }.joined(separator: "&").utf8)
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        var parts = URLComponents(string: "https://api.myanimelist.net/v2" + path)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0, value: $1) } }
        return try await fetch(parts.url!)
    }

    private func fetch<T: Decodable>(_ url: URL) async throws -> T {
        guard url.host == "api.myanimelist.net" else { throw AppError("Unexpected address from MyAnimeList.") }
        let token = try await accessToken()
        return try await HTTP.json(T.self, url.absoluteString, headers: ["Authorization": "Bearer \(token)"])
    }

    private static let fields = "alternative_titles,num_chapters,main_picture,my_list_status{status,score,num_chapters_read,start_date,finish_date}"

    func search(_ text: String) async throws -> [MALManga] {
        struct Page: Decodable { struct Node: Decodable { var node: MALManga }; var data: [Node] }
        // MyAnimeList refuses very short and very long searches.
        guard text.count >= 3 else { throw AppError("Type at least 3 letters.") }
        let page: Page = try await get("/manga", ["q": String(text.prefix(60)), "limit": "20", "nsfw": "true", "fields": Self.fields])
        return page.data.map(\.node)
    }

    func manga(_ id: Int) async throws -> MALManga { try await get("/manga/\(id)", ["fields": Self.fields]) }

    func wholeList() async throws -> [MALManga] {
        struct Page: Decodable {
            struct Row: Decodable { var node: MALManga; var list_status: MALManga.ListStatus? }
            struct Paging: Decodable { var next: String? }
            var data: [Row]
            var paging: Paging?
        }
        var result: [MALManga] = []
        var page: Page = try await get("/users/@me/mangalist", ["limit": "500", "nsfw": "true",
            "fields": "list_status{status,score,num_chapters_read,start_date,finish_date},alternative_titles,num_chapters,main_picture"])
        while true {
            result += page.data.map { row in
                var manga = row.node
                manga.my_list_status = row.list_status
                return manga
            }
            guard let next = page.paging?.next, let url = URL(string: next) else { return result }
            page = try await fetch(url)
        }
    }

    func update(_ id: Int, _ fields: [String: String]) async throws {
        var request = URLRequest(url: URL(string: "https://api.myanimelist.net/v2/manga/\(id)/my_list_status")!)
        request.httpMethod = "PATCH"
        request.httpBody = Self.form(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        _ = try await HTTP.data(request)
    }
}
