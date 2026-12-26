import Foundation

struct LocalChapterManifest: Codable {
    let seriesId: String
    let chapterId: String
    let files: [String]
    let updatedAt: Date
}

actor LocalDiskDownloader {
    static let shared = LocalDiskDownloader()

    private let session: URLSession
    private let fileManager = FileManager.default

    init(session: URLSession = .shared) {
        self.session = session
    }

    func chapterDirectory(seriesId: String, chapterId: String) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = base
            .appendingPathComponent("ManhwaReader", isDirectory: true)
            .appendingPathComponent("Downloads", isDirectory: true)
            .appendingPathComponent(sanitize(seriesId), isDirectory: true)
            .appendingPathComponent(sanitize(chapterId), isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func localPages(seriesId: String, chapterId: String) -> [URL] {
        guard let dir = try? chapterDirectory(seriesId: seriesId, chapterId: chapterId) else {
            return []
        }
        let manifestURL = dir.appendingPathComponent("manifest.json")
        if let data = try? Data(contentsOf: manifestURL),
           let manifest = try? JSONDecoder().decode(LocalChapterManifest.self, from: data) {
            let urls = manifest.files.map { dir.appendingPathComponent($0) }
            if !urls.isEmpty && urls.allSatisfy({ fileManager.fileExists(atPath: $0.path) }) {
                return urls
            }
        }
        let contents = (try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil
        )) ?? []
        return contents
            .filter { ["jpg", "jpeg", "png", "webp"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @discardableResult
    func downloadChapter(
        seriesId: String,
        chapterId: String,
        imageURLs: [URL],
        referer: URL? = nil,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> [URL] {
        let dir = try chapterDirectory(seriesId: seriesId, chapterId: chapterId)
        var savedNames: [String] = []

        for (index, url) in imageURLs.enumerated() {
            var request = URLRequest(url: url)
            if let referer = referer {
                request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
            }
            let (tempURL, response) = try await session.download(for: request)
            let ext = inferredExtension(from: response, fallbackURL: url)
            let filename = String(format: "%04d.%@", index + 1, ext)
            let destURL = dir.appendingPathComponent(filename)

            if fileManager.fileExists(atPath: destURL.path) {
                try fileManager.removeItem(at: destURL)
            }
            try fileManager.moveItem(at: tempURL, to: destURL)
            savedNames.append(filename)
            onProgress?(index + 1, imageURLs.count)
        }

        let manifest = LocalChapterManifest(
            seriesId: seriesId,
            chapterId: chapterId,
            files: savedNames,
            updatedAt: Date()
        )
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)

        return savedNames.map { dir.appendingPathComponent($0) }
    }

    private func inferredExtension(from response: URLResponse, fallbackURL: URL) -> String {
        if let mime = (response as? HTTPURLResponse)?.mimeType?.lowercased() {
            if mime.contains("png") { return "png" }
            if mime.contains("webp") { return "webp" }
            if mime.contains("jpeg") || mime.contains("jpg") { return "jpg" }
        }
        let ext = fallbackURL.pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "webp"].contains(ext) ? ext : "jpg"
    }

    private func sanitize(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return String(value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }
}
