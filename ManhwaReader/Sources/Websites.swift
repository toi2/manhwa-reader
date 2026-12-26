import Foundation

/// The websites you saved, shown next to the other sources.
@MainActor
enum Websites {
    /// Saved ones, plus every website a series in the library came from.
    static func all() -> [String] {
        let used = Store.library().filter { $0.sourceID.hasPrefix(WebSource.prefix) }.map { String($0.sourceID.dropFirst(WebSource.prefix.count)) }
        return Array(Set(saved + used.map(clean))).sorted()
    }

    static var saved: [String] {
        get { AppSettings.shared.websites.split(separator: "\n").map(String.init) }
        set { AppSettings.shared.websites = newValue.joined(separator: "\n") }
    }

    /// Accepts "example.com" as well as a whole link.
    static func add(_ text: String) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(" "), let host = try HTTP.url(text.lowercased().hasPrefix("http") ? text : "https://" + text).host, host.contains(".") else {
            throw AppError("This is not a website address. It should look like example.com.")
        }
        if !saved.contains(clean(host)) { saved.append(clean(host)) }
    }

    static func remove(_ host: String) { saved.removeAll { $0 == host } }

    static func clean(_ host: String) -> String {
        let host = host.lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Every website searches differently, so DuckDuckGo looks for the title on that one website.
    static func search(_ title: String, on host: String) -> String { "site:\(host) \(title)" }
}
