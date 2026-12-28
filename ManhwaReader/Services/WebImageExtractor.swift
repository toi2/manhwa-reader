import Foundation

enum WebImageExtractor {
    static func extractPageURLs(from html: String, baseURL: URL) -> [URL] {
        let patterns = [
            #"(?i)<img[^>]+(?:data-src|data-lazy-src|data-original|src)=["']([^"']+)["']"#,             #"(?i)(?:data-src|data-lazy-src|data-original)=["']([^"']+)["']"#         ]
        var urls: [URL] = []
        var seen = Set<String>()
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            for match in regex.matches(in: html, range: range) {
                guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: html) else { continue }
                let raw = html[r].trimmingCharacters(in: .whitespacesAndNewlines)
                if raw.isEmpty || raw.hasPrefix("data:") || raw.hasPrefix("blob:") { continue }
                guard let resolved = URL(string: raw, relativeTo: baseURL)?.absoluteURL else { continue }
                if seen.insert(resolved.absoluteString).inserted { urls.append(resolved) }
            }
        }
        return urls
    }

    static func fetchHTML(from url: URL, headers: [String: String] = [:]) async throws -> String {
        var req = URLRequest(url: url)
        req.setValue(url.absoluteString, forHTTPHeaderField: "Referer")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, _) = try await URLSession.shared.data(for: req)
        return String(decoding: data, as: UTF8.self)
    }
}
