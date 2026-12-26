import Foundation
import SwiftData

enum PublicationStatus: String, CaseIterable, Codable {
    case ongoing, completed, hiatus, cancelled, unknown
    var label: String { rawValue.capitalized }
}

@Model
final class Manga {
    /// "sourceID|remoteID": the same series on two sources counts as two entries.
    @Attribute(.unique) var key: String
    var sourceID: String
    var remoteID: String
    var title: String
    var author: String = ""
    var artist: String = ""
    var synopsis: String = ""
    var genresText: String = ""
    var statusRaw: String = "unknown"
    var coverURL: String?
    var webURL: String?
    var malID: Int?

    var inLibrary: Bool = false
    var dateAdded: Date = Date.now
    var lastReadAt: Date?
    var lastUpdatedAt: Date?
    var lastCheckedAt: Date?
    var readSeconds: Double = 0

    // Counts are stored so the library never has to load every chapter.
    var totalCount: Int = 0
    var unreadCount: Int = 0
    var downloadedCount: Int = 0
    var bookmarkCount: Int = 0

    var readerModeRaw: String?
    var sortByNumber: Bool = false
    var sortAscending: Bool = false
    var onlyUnread: Bool = false
    var onlyBookmarked: Bool = false
    var onlyDownloaded: Bool = false

    @Relationship(deleteRule: .cascade, inverse: \Chapter.manga) var chapters: [Chapter] = []
    @Relationship(inverse: \MangaCategory.mangas) var categories: [MangaCategory] = []
    @Relationship(deleteRule: .cascade, inverse: \TrackingRecord.manga) var tracking: TrackingRecord?

    init(sourceID: String, remoteID: String, title: String) {
        self.key = Manga.key(sourceID, remoteID)
        self.sourceID = sourceID
        self.remoteID = remoteID
        self.title = title
    }

    static func key(_ sourceID: String, _ remoteID: String) -> String { "\(sourceID)|\(remoteID)" }

    var status: PublicationStatus { PublicationStatus(rawValue: statusRaw) ?? .unknown }
    var genres: [String] { genresText.split(separator: "\n").map(String.init) }
    var readCount: Int { totalCount - unreadCount }

    func recount() {
        totalCount = chapters.count
        unreadCount = chapters.lazy.filter { !$0.read }.count
        downloadedCount = chapters.lazy.filter(\.downloaded).count
        bookmarkCount = chapters.lazy.filter(\.bookmarked).count
    }
}

@Model
final class Chapter {
    @Attribute(.unique) var key: String
    var remoteID: String
    var name: String
    var number: Double = -1
    var scanlator: String = ""
    var dateUpload: Date?
    var dateFetched: Date = Date.now
    var sourceOrder: Int = 0
    var externalURL: String?

    var read: Bool = false
    var bookmarked: Bool = false
    var lastPage: Int = 0
    /// Where the middle of the screen was within that page, from 0 to 1.
    var lastFraction: Double = 0
    var pageCount: Int = 0
    var downloaded: Bool = false
    /// True when a library refresh discovered it, so it belongs in the Updates tab.
    var isUpdate: Bool = false

    var manga: Manga?
    @Relationship(deleteRule: .cascade, inverse: \HistoryItem.chapter) var history: HistoryItem?

    init(mangaKey: String, remoteID: String, name: String) {
        self.key = "\(mangaKey)|\(remoteID)"
        self.remoteID = remoteID
        self.name = name
    }

    var started: Bool { !read && (lastPage > 0 || lastFraction > 0) }
}

@Model
final class MangaCategory {
    var name: String
    var order: Int
    var mangas: [Manga] = []

    init(name: String, order: Int) {
        self.name = name
        self.order = order
    }
}

@Model
final class HistoryItem {
    @Attribute(.unique) var chapterKey: String
    var readAt: Date
    var chapter: Chapter?

    init(chapter: Chapter, readAt: Date = .now) {
        self.chapterKey = chapter.key
        self.readAt = readAt
        self.chapter = chapter
    }
}

/// An installed source: built in, or a plugin added from a repository.
@Model
final class SourceRecord {
    @Attribute(.unique) var id: String
    var name: String
    var lang: String
    var version: String
    var kindRaw: String
    var code: String = ""
    var baseURL: String = ""
    var iconURL: String?
    var nsfw: Bool = false
    var enabled: Bool = true
    var pinned: Bool = false
    /// Plugins only run after the user has trusted them.
    var trusted: Bool = false
    var repoURL: String?

    init(id: String, name: String, lang: String, version: String, kind: SourceKind) {
        self.id = id
        self.name = name
        self.lang = lang
        self.version = version
        self.kindRaw = kind.rawValue
    }

    var kind: SourceKind { SourceKind(rawValue: kindRaw) ?? .js }
}

@Model
final class ExtensionRepo {
    @Attribute(.unique) var url: String
    var name: String
    var addedAt: Date = Date.now

    init(url: String, name: String) {
        self.url = url
        self.name = name
    }
}

@Model
final class TrackingRecord {
    var malID: Int
    var title: String
    var statusRaw: String = "reading"
    var score: Int = 0
    var progress: Int = 0
    var totalChapters: Int = 0
    var startDate: Date?
    var finishDate: Date?
    /// True when a change could not be sent yet, for example while offline.
    var needsSync: Bool = false
    var manga: Manga?

    init(malID: Int, title: String) {
        self.malID = malID
        self.title = title
    }

    var status: MALStatus {
        get { MALStatus(rawValue: statusRaw) ?? .reading }
        set { statusRaw = newValue.rawValue }
    }
}

@Model
final class DownloadItem {
    @Attribute(.unique) var chapterKey: String
    var mangaTitle: String
    var chapterName: String
    var order: Int
    var errorText: String?

    init(chapter: Chapter, order: Int) {
        self.chapterKey = chapter.key
        self.mangaTitle = chapter.manga?.title ?? ""
        self.chapterName = chapter.name
        self.order = order
    }
}

@MainActor
enum Store {
    static let container: ModelContainer = {
        let schema = Schema([Manga.self, Chapter.self, MangaCategory.self, HistoryItem.self,
                             SourceRecord.self, ExtensionRepo.self, TrackingRecord.self, DownloadItem.self])
        let testing = ProcessInfo.processInfo.arguments.contains("-inMemory")
        // On first launch this folder does not exist yet.
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        do {
            return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: testing))
        } catch {
            fatalError("Could not open the database: \(error)")
        }
    }()

    static var context: ModelContext { container.mainContext }

    static func save() {
        do { try context.save() } catch { print("Save failed: \(error)") }
    }

    static func manga(_ key: String) -> Manga? {
        var d = FetchDescriptor<Manga>(predicate: #Predicate { $0.key == key })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    static func chapter(_ key: String) -> Chapter? {
        var d = FetchDescriptor<Chapter>(predicate: #Predicate { $0.key == key })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    static func library() -> [Manga] {
        (try? context.fetch(FetchDescriptor<Manga>(predicate: #Predicate { $0.inLibrary }, sortBy: [SortDescriptor(\.title)]))) ?? []
    }

    static func categories() -> [MangaCategory] {
        (try? context.fetch(FetchDescriptor<MangaCategory>(sortBy: [SortDescriptor(\.order)]))) ?? []
    }

    static func category(named name: String) -> MangaCategory {
        let all = categories()
        if let found = all.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return found }
        let new = MangaCategory(name: name, order: (all.last?.order ?? -1) + 1)
        context.insert(new)
        return new
    }

    /// First launch: starter categories.
    static func seed() {
        let key = "didSeed"
        guard !UserDefaults.standard.bool(forKey: key) || ProcessInfo.processInfo.arguments.contains("-inMemory") else { return }
        for name in ["Reading", "Plan to Read", "Completed", "On Hold"] { _ = category(named: name) }
        UserDefaults.standard.set(true, forKey: key)
        save()
    }
}
