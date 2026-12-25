import Foundation
import JavaScriptCore
import SwiftSoup

// MARK: - JavaScript plugins

/// Runs one JavaScript plugin on its own queue. See repo/README.md for the plugin format.
final class JSSource: MangaSource {
    private let queue: DispatchQueue
    private let code: String
    private let name: String
    private var context: JSContext?
    private var lastError: String?

    init(name: String, code: String) {
        self.name = name
        self.code = code
        self.queue = DispatchQueue(label: "plugin.\(name)")
    }

    func popular(page: Int) async throws -> SResults { try await call("popular", [page]) }
    func latest(page: Int) async throws -> SResults { try await call("latest", [page]) }
    func search(_ query: String, page: Int) async throws -> SResults { try await call("search", [query, page]) }
    func details(_ id: String) async throws -> SManga { try await call("details", [id]) }
    func chapters(_ id: String) async throws -> [SChapter] { try await call("chapters", [id]) }
    func pages(_ chapterID: String) async throws -> [SPage] { try await call("pages", [chapterID]) }

    private func call<T: Decodable>(_ function: String, _ arguments: [Any]) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try self.run(function, arguments) })
            }
        }
    }

    private func run<T: Decodable>(_ function: String, _ arguments: [Any]) throws -> T {
        let context = try prepared()
        lastError = nil
        let result = context.objectForKeyedSubscript("__call").call(withArguments: [function, arguments])
        if let lastError { throw AppError("\(name): \(lastError)") }
        guard let text = result?.toString(), result?.isString == true else { throw AppError("\(name) returned nothing for \(function).") }
        do {
            return try JSONDecoder().decode(T.self, from: Data(text.utf8))
        } catch {
            throw AppError("\(name) returned data in the wrong shape for \(function).")
        }
    }

    private func prepared() throws -> JSContext {
        if let context { return context }
        guard let context = JSContext() else { throw AppError("Could not start the plugin engine.") }
        lastError = nil
        context.exceptionHandler = { [weak self] _, value in self?.lastError = value?.toString() ?? "Unknown error" }

        let request: @convention(block) (String, String, [String: String], String) -> [String: Any] = JSSource.fetch
        let select: @convention(block) (String, String) -> [[String: Any]] = JSSource.select
        context.setObject(request, forKeyedSubscript: "__http" as NSString)
        context.setObject(select, forKeyedSubscript: "__select" as NSString)
        context.evaluateScript(JSSource.prelude)
        context.evaluateScript(code)
        if let lastError { throw AppError("\(name) could not start: \(lastError)") }
        self.context = context
        return context
    }

    private static let prelude = """
    var console = { log: function () {} };
    var http = {
      request: function (method, url, headers, body) {
        var r = __http(method, String(url), headers || {}, body == null ? '' : String(body));
        if (r.error) throw new Error(r.error);
        return r.body;
      },
      get: function (url, headers) { return http.request('GET', url, headers); },
      post: function (url, body, headers) { return http.request('POST', url, headers, body); },
      json: function (url, headers) { return JSON.parse(http.get(url, headers)); }
    };
    var html = {
      select: function (text, css) { return __select(String(text), css); },
      first: function (text, css) { return __select(String(text), css)[0] || null; }
    };
    function __call(name, args) {
      if (typeof source === 'undefined' || typeof source[name] !== 'function') throw new Error('Missing function source.' + name);
      return JSON.stringify(source[name].apply(source, args));
    }
    """

    /// Plugins use simple blocking requests, so this waits on the plugin's own queue.
    private static func fetch(method: String, url: String, headers: [String: String], body: String) -> [String: Any] {
        guard let target = try? HTTP.url(url) else { return ["error": "Invalid address: \(url)"] }
        var request = URLRequest(url: target)
        request.httpMethod = method
        // iOS refuses to load a page when a GET request carries a body.
        if method != "GET" { request.httpBody = Data(body.utf8) }
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        var answer: [String: Any] = ["error": "No answer"]
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { answer = ["body": String(decoding: try await HTTP.data(request), as: UTF8.self)] }
            catch { answer = ["error": error.localizedDescription] }
            done.signal()
        }
        done.wait()
        return answer
    }

    private static func select(text: String, css: String) -> [[String: Any]] {
        guard let found = try? SwiftSoup.parse(text).select(css) else { return [] }
        return found.array().map { element in
            var attributes: [String: String] = [:]
            element.getAttributes()?.forEach { attributes[$0.getKey()] = $0.getValue() }
            return ["text": (try? element.text()) ?? "", "html": (try? element.outerHtml()) ?? "", "attr": attributes]
        }
    }
}

// MARK: - JSON plugins

/// A source described only by web addresses and CSS selectors, with no code.
struct DeclarativeSource: MangaSource {
    struct Listing: Codable {
        var url: String
        var item: String
        var link: String
        var title: String
        var cover: String?
        var next: String?
    }
    struct Details: Codable {
        var title: String?
        var cover: String?
        var author: String?
        var artist: String?
        var synopsis: String?
        var genres: String?
        var status: String?
    }
    struct Chapters: Codable {
        var item: String
        var link: String
        var name: String
        var oldestFirst: Bool?
    }
    struct Pages: Codable { var image: String }
    struct Definition: Codable {
        var baseUrl: String
        var headers: [String: String]?
        var popular: Listing
        var latest: Listing?
        var search: Listing
        var details: Details
        var chapters: Chapters
        var pages: Pages
    }

    let definition: Definition

    init(code: String) throws {
        do { definition = try JSONDecoder().decode(Definition.self, from: Data(code.utf8)) }
        catch { throw AppError("This JSON source is not written correctly.") }
    }

    func popular(page: Int) async throws -> SResults { try await list(definition.popular, "", page) }
    func latest(page: Int) async throws -> SResults { try await list(definition.latest ?? definition.popular, "", page) }
    func search(_ query: String, page: Int) async throws -> SResults { try await list(definition.search, query, page) }

    func details(_ id: String) async throws -> SManga {
        let page = try await document(id)
        let d = definition.details
        let genres = try d.genres.map { try values(page, $0) }
        return SManga(id: id, title: try value(page, d.title) ?? "", cover: try value(page, d.cover), author: try value(page, d.author),
                      artist: try value(page, d.artist), synopsis: try value(page, d.synopsis), genres: genres,
                      status: try value(page, d.status)?.lowercased(), webURL: id)
    }

    func chapters(_ id: String) async throws -> [SChapter] {
        let rules = definition.chapters
        let found: [SChapter] = try await document(id).select(rules.item).array().compactMap { element in
            guard let link = try value(element, rules.link), let name = try value(element, rules.name) else { return nil }
            return SChapter(id: link, name: name, number: name.chapterNumber)
        }
        return rules.oldestFirst == true ? found.reversed() : found
    }

    func pages(_ chapterID: String) async throws -> [SPage] {
        var headers = definition.headers ?? [:]
        headers["Referer"] = headers["Referer"] ?? chapterID
        return try values(try await document(chapterID), definition.pages.image).map { SPage(url: $0, headers: headers) }
    }

    private func list(_ rules: Listing, _ query: String, _ page: Int) async throws -> SResults {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let address = rules.url
            .replacingOccurrences(of: "{page}", with: "\(page)")
            .replacingOccurrences(of: "{query}", with: query.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        let page = try await document(address)
        let items: [SManga] = try page.select(rules.item).array().compactMap { element in
            guard let link = try value(element, rules.link), let title = try value(element, rules.title) else { return nil }
            return SManga(id: link, title: title, cover: try value(element, rules.cover))
        }
        return SResults(items: items, hasNext: try rules.next.map { try !page.select($0).isEmpty() } ?? false)
    }

    private func document(_ address: String) async throws -> Document {
        guard let base = URL(string: definition.baseUrl), let url = URL(string: address, relativeTo: base)?.absoluteString else {
            throw AppError("Invalid address: \(address)")
        }
        let data = try await HTTP.data(url, headers: definition.headers ?? [:])
        return try SwiftSoup.parse(String(decoding: data, as: UTF8.self), url)
    }

    /// Rules look like "h3 a" (its text) or "img@src" (one attribute). "@href" reads the element itself.
    private func values(_ element: Element, _ rule: String) throws -> [String] {
        let parts = rule.components(separatedBy: "@")
        let css = parts[0].trimmingCharacters(in: .whitespaces)
        let targets = css.isEmpty ? [element] : try element.select(css).array()
        return try targets.compactMap { target in
            guard parts.count > 1 else { return try target.text() }
            let name = parts[1]
            let absolute = ["href", "src", "data-src"].contains(name) ? try target.absUrl(name) : ""
            let result = absolute.isEmpty ? try target.attr(name) : absolute
            return result.isEmpty ? nil : result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func value(_ element: Element, _ rule: String?) throws -> String? {
        guard let rule else { return nil }
        return try values(element, rule).first { !$0.isEmpty }
    }
}
