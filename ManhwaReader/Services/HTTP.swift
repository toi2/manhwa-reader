import Foundation

/// Spaces out requests to one site so it never sees a flood of traffic.
actor RateLimiter {
    static let shared = RateLimiter()
    private var nextSlot: [String: Date] = [:]

    func wait(for host: String) async throws {
        let gap = host == "api.mangadex.org" ? 0.25 : 0.1
        let slot = max(Date.now, nextSlot[host] ?? .distantPast)
        nextSlot[host] = slot.addingTimeInterval(gap)
        let delay = slot.timeIntervalSinceNow
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
    }
}

enum HTTP {
    static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return "ManhwaReader/\(version)"
    }()

    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = ["User-Agent": userAgent]
        config.timeoutIntervalForRequest = 30
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()

    static func url(_ string: String) throws -> URL {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw AppError("This is not a valid web address: \(string)")
        }
        return url
    }

    /// Downloads data, waiting and trying again when a site says it is busy.
    static func data(_ request: URLRequest, limited: Bool = true) async throws -> Data {
        for attempt in 0..<3 {
            if limited { try await RateLimiter.shared.wait(for: request.url?.host ?? "") }
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 200
            if (200..<300).contains(code) { return data }
            if [429, 502, 503].contains(code), attempt < 2 {
                let retry = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? Double(attempt + 1) * 2
                try await Task.sleep(for: .seconds(min(max(retry, 1), 30)))
                continue
            }
            throw AppError(message(for: code, host: request.url?.host ?? "The site"))
        }
        throw AppError("The site is busy. Try again in a minute.")
    }

    static func data(_ string: String, headers: [String: String] = [:], limited: Bool = true) async throws -> Data {
        var request = URLRequest(url: try url(string))
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        return try await data(request, limited: limited)
    }

    static func json<T: Decodable>(_ type: T.Type, _ string: String, headers: [String: String] = [:]) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await data(string, headers: headers))
    }

    private static func message(for code: Int, host: String) -> String {
        switch code {
        case 401, 403: "\(host) refused access (error \(code))."
        case 404: "\(host) could not find this (error 404)."
        case 429: "\(host) is limiting requests. Try again in a minute."
        default: "\(host) returned error \(code)."
        }
    }
}
