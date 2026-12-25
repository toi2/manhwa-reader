import Foundation

enum SourceKind: String, Codable { case builtin, js, json }

/// What a source returns for a series. Only `id` and `title` are required.
struct SManga: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var altTitles: [String]?
    var cover: String?
    var author: String?
    var artist: String?
    var synopsis: String?
    var genres: [String]?
    var status: String?
    var webURL: String?
    var malID: Int?
}

struct SChapter: Codable, Hashable {
    var id: String
    var name: String
    var number: Double?
    var scanlator: String?
    /// Seconds since 1970.
    var date: Double?
    /// Set when the chapter can only be read on the publisher's website.
    var externalURL: String?
    /// True when only the number is known. It never replaces a real name and never counts as new.
    var placeholder: Bool?
}

struct SPage: Codable, Hashable {
    var url: String
    var headers: [String: String]?
}

struct SResults: Codable {
    var items: [SManga]
    var hasNext: Bool
}

protocol MangaSource {
    func popular(page: Int) async throws -> SResults
    func latest(page: Int) async throws -> SResults
    func search(_ query: String, page: Int) async throws -> SResults
    func details(_ id: String) async throws -> SManga
    /// Newest first.
    func chapters(_ id: String) async throws -> [SChapter]
    func pages(_ chapterID: String) async throws -> [SPage]
}

struct AppError: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension String {
    /// Finds the chapter number in names such as "Chapter 12.5: The End".
    var chapterNumber: Double? {
        let patterns = [#"(?i)(?:chapter|ch\.?|episode|ep\.?|#)\s*(\d+(?:\.\d+)?)"#, #"(\d+(?:\.\d+)?)"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
                  let range = Range(match.range(at: 1), in: self) else { continue }
            return Double(self[range])
        }
        return nil
    }
}

extension Double {
    /// 12.0 becomes "12" and 12.5 stays "12.5".
    var chapterText: String { truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", self) : String(self) }
}
