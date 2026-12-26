import SwiftUI

/// Which country's comics MangaDex lists show.
enum ComicType: String, CaseIterable { case all, manhwa, manga, manhua
    var label: String { ["all": "All comics", "manhwa": "Manhwa (Korean)", "manga": "Manga (Japanese)", "manhua": "Manhua (Chinese)"][rawValue]! }
    var languages: [String] { ["manhwa": ["ko"], "manga": ["ja"], "manhua": ["zh", "zh-hk"]][rawValue] ?? [] }
}
enum LibraryLayout: String, CaseIterable { case compact, comfortable, coverOnly, list
    var label: String { ["compact": "Compact grid", "comfortable": "Comfortable grid", "coverOnly": "Cover only", "list": "List"][rawValue]! }
}
enum LibrarySort: String, CaseIterable { case alphabetical, lastRead, lastUpdated, unread, total, dateAdded
    var label: String { ["alphabetical": "Alphabetical", "lastRead": "Last read", "lastUpdated": "Last updated", "unread": "Unread count", "total": "Total chapters", "dateAdded": "Date added"][rawValue]! }
}
enum ReaderMode: String, CaseIterable { case webtoon, vertical, leftToRight, rightToLeft
    var label: String { ["webtoon": "Webtoon", "vertical": "Continuous vertical", "leftToRight": "Left to right", "rightToLeft": "Right to left"][rawValue]! }
    var isPaged: Bool { self == .leftToRight || self == .rightToLeft }
}
enum TapLayout: String, CaseIterable { case standard, lShaped, edges, off
    var label: String { ["standard": "Left / centre / right", "lShaped": "L-shaped", "edges": "Both edges go forward", "off": "Menu only"][rawValue]! }
}
enum ReaderBackground: String, CaseIterable { case black, darkGray, white, automatic
    var label: String { ["black": "Black", "darkGray": "Dark gray", "white": "White", "automatic": "Automatic"][rawValue]! }
    var color: UIColor {
        switch self {
        case .black: .black
        case .darkGray: UIColor(white: 0.13, alpha: 1)
        case .white: .white
        case .automatic: .systemBackground
        }
    }
}
enum RotationLock: String, CaseIterable { case auto, portrait, landscape
    var label: String { rawValue.capitalized }
    var mask: UIInterfaceOrientationMask {
        switch self {
        case .auto: .allButUpsideDown
        case .portrait: .portrait
        case .landscape: .landscape
        }
    }
}
enum ThemeMode: String, CaseIterable { case system, light, dark
    var label: String { rawValue.capitalized }
    var scheme: ColorScheme? { self == .system ? nil : (self == .light ? .light : .dark) }
}
enum AccentTheme: String, CaseIterable { case blue, midnight, lavender, greenApple, sunset, strawberry, teal
    var label: String { ["blue": "Default Blue", "midnight": "Midnight", "lavender": "Lavender", "greenApple": "Green Apple", "sunset": "Sunset", "strawberry": "Strawberry", "teal": "Teal"][rawValue]! }
    var color: Color {
        switch self {
        case .blue: Color(red: 0.18, green: 0.42, blue: 0.90)
        case .midnight: Color(red: 0.45, green: 0.52, blue: 0.72)
        case .lavender: Color(red: 0.58, green: 0.47, blue: 0.85)
        case .greenApple: Color(red: 0.20, green: 0.62, blue: 0.28)
        case .sunset: Color(red: 0.93, green: 0.42, blue: 0.22)
        case .strawberry: Color(red: 0.86, green: 0.22, blue: 0.36)
        case .teal: Color(red: 0.05, green: 0.56, blue: 0.58)
        }
    }
}

/// Every preference in one place. Values are saved automatically.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    // Appearance
    @AppStorage("theme") var theme: ThemeMode = .system
    @AppStorage("accent") var accent: AccentTheme = .blue
    @AppStorage("amoled") var amoled = false

    // Library
    @AppStorage("libraryLayout") var libraryLayout: LibraryLayout = .compact
    @AppStorage("libraryColumns") var libraryColumns = 3
    @AppStorage("librarySort") var librarySort: LibrarySort = .alphabetical
    @AppStorage("librarySortAscending") var librarySortAscending = true
    @AppStorage("badgeUnread") var badgeUnread = true
    @AppStorage("badgeDownloaded") var badgeDownloaded = true
    @AppStorage("badgeSource") var badgeSource = false
    @AppStorage("skipCompleted") var skipCompleted = true
    @AppStorage("skipUnstarted") var skipUnstarted = false
    @AppStorage("skipUnread") var skipUnread = false

    // Reader
    @AppStorage("readerMode") var readerMode: ReaderMode = .webtoon
    @AppStorage("tapLayout") var tapLayout: TapLayout = .standard
    @AppStorage("readerBackground") var readerBackground: ReaderBackground = .black
    @AppStorage("rotationLock") var rotationLock: RotationLock = .auto
    @AppStorage("keepAwake") var keepAwake = true
    @AppStorage("cropBorders") var cropBorders = false
    @AppStorage("pageGap") var pageGap = 12.0
    @AppStorage("preloadPages") var preloadPages = 5
    @AppStorage("showPageNumber") var showPageNumber = true

    // Downloads and browsing
    @AppStorage("wifiOnly") var wifiOnly = false
    @AppStorage("deleteAfterRead") var deleteAfterRead = false
    @AppStorage("chapterLanguage") var chapterLanguage = "en"
    @AppStorage("comicType") var comicType: ComicType = .manhwa
    @AppStorage("showNSFW") var showNSFW = false
    @AppStorage("dataSaver") var dataSaver = false
    /// Saved websites, one per line.
    @AppStorage("websites") var websites = "webtoons.com"

    // Modes, security, tracking
    @AppStorage("downloadedOnly") var downloadedOnly = false
    @AppStorage("incognito") var incognito = false
    @AppStorage("appLock") var appLock = false
    @AppStorage("autoSync") var autoSync = true
    @AppStorage("malClientID") var malClientID = ""
}
