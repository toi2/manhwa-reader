import Foundation
import ImageIO
import ZIPFoundation

/// One chapter found in the files you picked.
struct LocalChapter: Identifiable, Sendable {
    enum Pages: Sendable {
        case files([URL])
        /// Paths inside a CBZ or ZIP file.
        case archive(URL, [String])
    }
    let id = UUID()
    var name: String
    var pages: Pages
    var count: Int { switch pages { case .files(let list): list.count; case .archive(_, let list): list.count } }
}

/// Reads CBZ files, ZIP files and folders of pictures.
enum LocalArchiveReader {
    private static let pictures: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "heic", "avif", "bmp"]
    private static let archives: Set<String> = ["cbz", "zip"]
    /// No comic page is this big, so a larger one is a broken or harmful file.
    private static let largestPage: UInt64 = 200_000_000

    static func scan(_ urls: [URL]) throws -> [LocalChapter] {
        var found: [LocalChapter] = []
        for url in urls {
            var problem: NSError?
            var result: Result<[LocalChapter], Error> = .success([])
            // Asks iCloud Drive to download the file first when it is not on the phone yet.
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &problem) { place in
                result = Result { try isFolder(place) ? scanFolder(place) : scanArchive(place) }
            }
            if let problem { throw problem }
            found += try result.get()
        }
        guard !found.isEmpty else { throw AppError("No pictures were found in these files.") }
        return found.sorted { ordered($0.name, $1.name) }
    }

    /// "Page 2" comes before "Page 10".
    private static func ordered(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }

    private static func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }

    private static func scanFolder(_ folder: URL) throws -> [LocalChapter] {
        let list = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        let files = (list?.allObjects as? [URL]) ?? []
        var chapters = try files.filter { archives.contains($0.pathExtension.lowercased()) }.flatMap(scanArchive)
        let groups = Dictionary(grouping: files.filter { pictures.contains($0.pathExtension.lowercased()) }) { $0.deletingLastPathComponent().path }
        for (path, pages) in groups {
            let sorted = pages.sorted { ordered($0.lastPathComponent, $1.lastPathComponent) }
            chapters.append(LocalChapter(name: URL(fileURLWithPath: path).lastPathComponent, pages: .files(sorted)))
        }
        return chapters
    }

    private static func scanArchive(_ url: URL) throws -> [LocalChapter] {
        let archive = try open(url)
        let paths = archive.filter { $0.type == .file }.map(\.path).filter { path in
            let name = (path as NSString).lastPathComponent
            return pictures.contains((path as NSString).pathExtension.lowercased()) && !name.hasPrefix(".") && !path.hasPrefix("__MACOSX")
        }
        let groups = Dictionary(grouping: paths) { ($0 as NSString).deletingLastPathComponent }
        let fileName = url.deletingPathExtension().lastPathComponent
        return groups.map { folder, pages in
            // One folder inside the file is a single chapter, so the file's own name says more.
            let name = groups.count == 1 || folder.isEmpty ? fileName : (folder as NSString).lastPathComponent
            return LocalChapter(name: name, pages: .archive(url, pages.sorted(by: ordered)))
        }
    }

    private static func open(_ url: URL) throws -> Archive {
        do { return try Archive(url: url, accessMode: .read, pathEncoding: nil) } catch {
            throw AppError("\(url.lastPathComponent) could not be opened. It may be damaged or not a real CBZ or ZIP file.")
        }
    }

    /// Copies the pages into the app as 0001.jpg, 0002.jpg and so on. The original names are never used as paths.
    static func copy(_ chapter: LocalChapter, to final: URL) throws {
        let manager = FileManager.default
        let temporary = final.appendingPathExtension("part")
        try? manager.removeItem(at: temporary)
        try manager.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: temporary) }
        func target(_ index: Int, _ name: String) -> URL {
            temporary.appending(path: String(format: "%04d.", index + 1) + (name as NSString).pathExtension.lowercased())
        }
        switch chapter.pages {
        case .files(let files):
            for (index, file) in files.enumerated() {
                try Task.checkCancellation()
                try manager.copyItem(at: file, to: target(index, file.lastPathComponent))
            }
        case .archive(let url, let paths):
            let archive = try open(url)
            let entries = Dictionary(archive.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            for (index, path) in paths.enumerated() {
                try Task.checkCancellation()
                guard let entry = entries[path], UInt64(entry.uncompressedSize) <= largestPage else { throw AppError("A page in \(url.lastPathComponent) is too large.") }
                do { _ = try archive.extract(entry, to: target(index, path)) } catch {
                    throw AppError("\(url.lastPathComponent) could not be unpacked. It may be damaged, locked with a password, or your iPhone may be full.")
                }
            }
        }
        let first = try manager.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil).min { $0.lastPathComponent < $1.lastPathComponent }
        guard let first, let picture = CGImageSourceCreateWithURL(first as CFURL, nil), CGImageSourceGetCount(picture) > 0 else {
            throw AppError("The pictures in \"\(chapter.name)\" cannot be read. The file may be damaged or locked with a password.")
        }
        try manager.moveItem(at: temporary, to: final)
    }

    /// Guesses the series name: "Tower_of_Dawn - Chapter 12.cbz" becomes "Tower of Dawn".
    static func title(from name: String) -> String {
        var text = name.replacingOccurrences(of: "_", with: " ")
        for pattern in [#"(?i)(?:^|[\s\-]+)(?:volume|vol|chapter|ch|episode|ep|#)[\s.\-]*\d.*$"#, #"[\s\-]+\d+(?:\.\d+)?$"#] {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? name : text
    }

    /// Uses the numbers in the names. Counts up instead when one is missing or used twice.
    static func numbers(for names: [String], after taken: Set<Double>) -> [Double] {
        let found = names.map(\.chapterNumber)
        if !found.contains(nil), Set(found).count == names.count, taken.isDisjoint(with: found.compactMap { $0 }) { return found.compactMap { $0 } }
        let start = (taken.max() ?? 0).rounded(.down)
        return names.indices.map { start + Double($0 + 1) }
    }
}

/// Runs an import and tells the screen how far it is.
@MainActor
final class LocalArchiveImporter: ObservableObject {
    @Published private(set) var chapters: [LocalChapter] = []
    @Published private(set) var isWorking = false
    @Published private(set) var progress = 0.0
    @Published var title = ""
    @Published var errorText: String?
    /// iOS lends access to picked files. It has to be given back when done.
    private var borrowed: [URL] = []

    func pick(_ urls: [URL]) async {
        clear()
        isWorking = true
        defer { isWorking = false }
        borrowed = urls.filter { $0.startAccessingSecurityScopedResource() }
        do {
            chapters = try await Task.detached { try LocalArchiveReader.scan(urls) }.value
            title = LocalArchiveReader.title(from: urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : chapters[0].name)
        } catch {
            clear()
            errorText = error.localizedDescription
        }
    }

    func clear() {
        borrowed.forEach { $0.stopAccessingSecurityScopedResource() }
        borrowed = []
        chapters = []
        progress = 0
    }

    /// Copies everything into the app and adds it to the library, as a new series or to one you imported before.
    func save(to existing: Manga? = nil) async -> Manga? {
        guard !isWorking, !chapters.isEmpty else { return nil }
        isWorking = true
        defer { isWorking = false }
        let seriesID = existing?.remoteID ?? UUID().uuidString
        var saved = LocalFiles.chapters(seriesID)
        let names = Set(saved.map(\.name))
        let new = chapters.filter { !names.contains($0.name) }
        guard !new.isEmpty else { errorText = "These chapters are already in this series."; return nil }
        let numbers = LocalArchiveReader.numbers(for: new.map(\.name), after: Set(saved.compactMap(\.number)))
        do {
            for (index, chapter) in new.enumerated() {
                let id = "\(seriesID)/\(UUID().uuidString)"
                let folder = try LocalFiles.directory(id)
                try await Task.detached { try LocalArchiveReader.copy(chapter, to: folder) }.value
                // Saved after every chapter, so a problem later on does not lose the earlier ones.
                saved.append(SChapter(id: id, name: chapter.name, number: numbers[index], date: Date.now.timeIntervalSince1970))
                try LocalFiles.save(saved, for: seriesID)
                progress = Double(index + 1) / Double(new.count)
            }
        } catch { errorText = error.localizedDescription; break }
        guard !saved.isEmpty else {
            if existing == nil, let folder = try? LocalFiles.directory(seriesID) { try? FileManager.default.removeItem(at: folder) }
            return nil
        }
        let name = title.trimmingCharacters(in: .whitespaces)
        let manga = existing ?? Library.manga(for: SManga(id: seriesID, title: name.isEmpty ? "Imported comic" : name), sourceID: LocalSource.id)
        do { try await Library.refresh(manga) } catch {
                    errorText = error.localizedDescription
                    break
                }
        for chapter in manga.chapters {
            let pages = LocalFiles.pages(chapter.remoteID).count
            chapter.downloaded = pages > 0
            chapter.pageCount = pages
        }
        manga.recount()
        Library.add(manga, to: manga.categories)
        clear()
        return manga
    }

    /// Removes the series and its copied files. The originals in the Files app stay.
    static func delete(_ manga: Manga) {
        guard manga.sourceID == LocalSource.id else { return }
        if let folder = try? LocalFiles.directory(manga.remoteID) { try? FileManager.default.removeItem(at: folder) }
        Store.context.delete(manga)
        Store.save()
    }
}
