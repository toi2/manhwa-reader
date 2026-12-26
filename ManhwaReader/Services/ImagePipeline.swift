import ImageIO
import SwiftUI
import UIKit

struct ImageRequest: Hashable {
    var url: String
    var headers: [String: String] = [:]
    /// Pixel width to decode to. Zero means full size.
    var width: Int = 0
    var crop = false
    var cacheKey: String { "\(url)|\(width)|\(crop)" }
}

/// Loads images with a memory cache, a disk cache, and no duplicate downloads.
actor ImagePipeline {
    static let shared = ImagePipeline()

    private nonisolated(unsafe) let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 220 * 1024 * 1024
        return cache
    }()
    private var downloads: [String: Task<Data, Error>] = [:]
    private var decodes: [String: Task<UIImage, Error>] = [:]

    static let folder: URL = {
        let url = URL.cachesDirectory.appending(path: "Images")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Instant answer when the image is already in memory.
    nonisolated func cached(_ request: ImageRequest) -> UIImage? { memory.object(forKey: request.cacheKey as NSString) }

    func image(_ request: ImageRequest) async throws -> UIImage {
        if let hit = cached(request) { return hit }
        if let running = decodes[request.cacheKey] { return try await running.value }
        let task = Task { () throws -> UIImage in
            let data = try await self.data(request.url, headers: request.headers)
            let image = try await Task.detached(priority: .userInitiated) { try Self.decode(data, width: request.width, crop: request.crop) }.value
            let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
            self.memory.setObject(image, forKey: request.cacheKey as NSString, cost: cost)
            return image
        }
        decodes[request.cacheKey] = task
        defer { decodes[request.cacheKey] = nil }
        return try await task.value
    }

    func data(_ url: String, headers: [String: String] = [:]) async throws -> Data {
        if url.hasPrefix(LocalFiles.scheme) { return try Data(contentsOf: LocalFiles.file(url)) }
        if let file = URL(string: url), file.isFileURL { return try Data(contentsOf: file) }
        let file = Self.folder.appending(path: Self.fileName(url))
        if let data = try? Data(contentsOf: file) {
            try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
            return data
        }
        if let running = downloads[url] { return try await running.value }
        let task = Task { () throws -> Data in
            let data = try await HTTP.data(url, headers: headers, limited: false)
            guard CGImageSourceCreateWithData(data as CFData, nil).map({ CGImageSourceGetCount($0) > 0 }) == true else {
                throw AppError("The site did not send a picture.")
            }
            try? data.write(to: file, options: .atomic)
            return data
        }
        downloads[url] = task
        defer { downloads[url] = nil }
        return try await task.value
    }

    /// Page servers change address between visits, so MangaDex files are keyed by their unique file name.
    private static func fileName(_ url: String) -> String {
        var key = url
        if let u = URL(string: url), u.host?.hasSuffix("mangadex.network") == true { key = u.path }
        var hash: UInt64 = 14_695_981_039_346_656_037
        var second: UInt64 = 5381
        for byte in key.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
            second = second &* 33 &+ UInt64(byte)
        }
        return String(hash, radix: 36) + String(second, radix: 36)
    }

    nonisolated static func decode(_ data: Data, width: Int, crop: Bool) throws -> UIImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else {
            throw AppError("This picture is damaged.")
        }
        let scale = width > 0 ? min(1, Double(width) / Double(w)) : 1
        // Graphics chips cannot draw anything taller than 16384 pixels.
        let longest = min(Double(max(w, h)) * scale, 16_000)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: Int(longest)]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw AppError("This picture is damaged.") }
        if crop, let rect = contentRect(image), let cropped = image.cropping(to: rect) { image = cropped }
        return UIImage(cgImage: image)
    }

    /// Finds the picture inside plain white or black borders, using a small gray copy.
    private nonisolated static func contentRect(_ image: CGImage) -> CGRect? {
        let w = min(200, image.width), h = min(400, image.height)
        guard w > 20, h > 20 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        let corner = Int(pixels[0])
        guard corner > 235 || corner < 20 else { return nil }
        func plain(_ i: Int) -> Bool { abs(Int(pixels[i]) - corner) < 18 }
        func rowPlain(_ y: Int) -> Bool { (0..<w).allSatisfy { plain(y * w + $0) } }
        func columnPlain(_ x: Int) -> Bool { (0..<h).allSatisfy { plain($0 * w + x) } }
        guard let top = (0..<h).first(where: { !rowPlain($0) }), let bottom = (0..<h).last(where: { !rowPlain($0) }),
              let left = (0..<w).first(where: { !columnPlain($0) }), let right = (0..<w).last(where: { !columnPlain($0) }) else { return nil }
        let sx = Double(image.width) / Double(w), sy = Double(image.height) / Double(h)
        let rect = CGRect(x: Double(left) * sx, y: Double(top) * sy, width: Double(right - left + 1) * sx, height: Double(bottom - top + 1) * sy)
        // Cropping away most of a page is surely a mistake.
        guard rect.width > Double(image.width) * 0.4, rect.height > Double(image.height) * 0.4 else { return nil }
        return rect.integral
    }

    nonisolated func clearMemory() { memory.removeAllObjects() }

    func clearDisk() {
        try? FileManager.default.removeItem(at: Self.folder)
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        clearMemory()
    }

    /// Deletes the oldest files once the cache passes its limit.
    func trimDisk(limit: Int = 1_000_000_000) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: Array(keys))) ?? []
        var entries = files.compactMap { url -> (URL, Int, Date)? in
            guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.1 }
        guard total > limit else { return }
        entries.sort { $0.2 < $1.2 }
        for (url, size, _) in entries where total > limit * 3 / 4 {
            try? FileManager.default.removeItem(at: url)
            total -= size
        }
    }
}

func folderSize(_ folder: URL) -> Int {
    guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
    return files.reduce(0) { $0 + (((($1 as? URL)?.resourceValuesSize)) ?? 0) }
}

private extension URL {
    var resourceValuesSize: Int? { try? resourceValues(forKeys: [.fileSizeKey]).fileSize }
}

/// A cover picture that fills its frame.
struct CoverImage: View {
    let url: String?
    var width = 400
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "book.closed").font(.title2).foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else { image = nil; return }
                let request = ImageRequest(url: url, width: width)
                image = ImagePipeline.shared.cached(request)
                if image == nil { image = try? await ImagePipeline.shared.image(request) }
            }
            .accessibilityHidden(true)
    }
}
