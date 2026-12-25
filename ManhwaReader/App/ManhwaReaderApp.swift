import SwiftData
import SwiftUI

/// The app's front door: iOS starts here.
@main
struct ManhwaReaderApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        Store.seed()
        SourceManager.shared.prepare()
    }

    var body: some Scene {
        WindowGroup { RootView() }
            .modelContainer(Store.container)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Orientation.current.mask
    }
}

@MainActor
enum Orientation {
    private(set) static var current = RotationLock.auto

    static func set(_ lock: RotationLock) {
        guard lock != current else { return }
        current = lock
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            var controller = scene.keyWindow?.rootViewController
            while let c = controller {
                c.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = c.presentedViewController
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: lock.mask))
        }
    }
}

/// Opens the reader from anywhere in the app.
@MainActor
final class Router: ObservableObject {
    static let shared = Router()
    struct Reading: Identifiable {
        let manga: Manga
        let chapter: Chapter
        var id: String { chapter.key }
    }
    @Published var reading: Reading?
    @Published var website: Website?
    /// A chapter of a series that was added from the browser.
    @Published var webChapter: Chapter?
    /// The app cannot see how far you read on a website, so it asks when the page closes.
    @Published var askFinished: Chapter?
    private var onWebsite: Chapter?

    func websiteClosed() {
        if let chapter = onWebsite, !chapter.read, !AppSettings.shared.incognito { askFinished = chapter }
        onWebsite = nil
    }

    func read(_ chapter: Chapter) {
        if chapter.externalURL != nil, chapter.manga?.sourceID.hasPrefix(WebSource.prefix) == true {
            webChapter = chapter
        } else if let link = chapter.externalURL {
            open(link)
            onWebsite = chapter
            Library.recordHistory(chapter)
            Store.save()
        } else if let manga = chapter.manga { reading = Reading(manga: manga, chapter: chapter) }
    }

    func open(_ address: String?) {
        guard let address, let url = try? HTTP.url(address) else { return }
        website = Website(url: url)
    }
}

struct Website: Identifiable {
    let url: URL
    var id: URL { url }
}
