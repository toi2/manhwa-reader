import LocalAuthentication
import SafariServices
import SwiftUI

struct RootView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var router = Router.shared
    @Environment(\.scenePhase) private var phase
    @State private var locked = AppSettings.shared.appLock
    @State private var covered = false
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        TabView {
            LibraryView().tabItem { Label("Library", systemImage: "books.vertical.fill") }
            UpdatesView().tabItem { Label("Updates", systemImage: "bell.badge.fill") }
            HistoryView().tabItem { Label("History", systemImage: "clock.fill") }
            BrowseView().tabItem { Label("Browse", systemImage: "safari.fill") }
            MoreView().tabItem { Label("More", systemImage: "ellipsis") }
        }
        .fullScreenCover(item: $router.reading) { ReaderView(manga: $0.manga, chapter: $0.chapter).modifier(Themed()).overlay { shield } }
        .fullScreenCover(item: $router.webChapter) { WebChapterView(chapter: $0).modifier(Themed()).overlay { shield } }
        .sheet(item: $router.website, onDismiss: router.websiteClosed) { SafariView(url: $0.url).ignoresSafeArea() }
        .alert("Did you finish it?", isPresented: Binding(get: { router.askFinished != nil }, set: { if !$0 { router.askFinished = nil } }), presenting: router.askFinished) { chapter in
            Button("Mark as read") { Library.setRead([chapter], true) }
            Button("Not yet", role: .cancel) {}
        } message: { Text($0.name) }
        .alert("These chapters cannot be downloaded", isPresented: Binding(get: { downloads.notice != nil }, set: { if !$0 { downloads.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(downloads.notice ?? "") }
        .overlay { shield }
        .modifier(Themed())
        .onChange(of: phase) { _, new in
            covered = settings.appLock && new != .active
            if new == .background, settings.appLock { locked = true }
            if new == .active { Task { await MALSync.shared.runQuietly() } }
        }
        .task {
            DownloadManager.shared.start()
            await ImagePipeline.shared.trimDisk()
        }
    }

    @ViewBuilder private var shield: some View {
        if settings.appLock, locked || covered { LockView(locked: $locked) }
    }
}

struct Themed: ViewModifier {
    @ObservedObject private var settings = AppSettings.shared
    func body(content: Content) -> some View {
        content.tint(settings.accent.color).preferredColorScheme(settings.theme.scheme)
    }
}

struct LockView: View {
    @Binding var locked: Bool

    var body: some View {
        ZStack {
            Rectangle().fill(Color(.systemBackground)).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
                if locked { Button("Unlock", action: unlock).buttonStyle(.borderedProminent) }
            }
        }
        .task { if locked { unlock() } }
    }

    private func unlock() {
        let context = LAContext()
        var error: NSError?
        // A phone without a passcode cannot check anyone, so do not trap its owner outside.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            if (error as? LAError)?.code == .passcodeNotSet { locked = false }
            return
        }
        Task {
            if (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your library")) == true { locked = false }
        }
    }
}

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// Pure black backgrounds when AMOLED mode is on and the app is dark.
struct ScreenBackground: ViewModifier {
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        if settings.amoled || settings.accent == .midnight, scheme == .dark {
            content.scrollContentBackground(.hidden).background(Color.black.ignoresSafeArea())
                .toolbarBackground(Color.black, for: .navigationBar, .tabBar)
        } else { content }
    }
}

extension View {
    func screenBackground() -> some View { modifier(ScreenBackground()) }

    func errorAlert(_ text: Binding<String?>) -> some View {
        alert("Something went wrong", isPresented: Binding(get: { text.wrappedValue != nil }, set: { if !$0 { text.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(text.wrappedValue ?? "") }
    }
}

extension Date {
    /// "Today", "Yesterday", or the full date.
    var dayTitle: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return "Today" }
        if calendar.isDateInYesterday(self) { return "Yesterday" }
        return formatted(date: .long, time: .omitted)
    }
}

/// Splits a list that is already sorted by date into days.
func groupedByDay<T>(_ items: [T], _ date: (T) -> Date) -> [(day: Date, items: [T])] {
    var result: [(day: Date, items: [T])] = []
    for item in items {
        let day = Calendar.current.startOfDay(for: date(item))
        if result.last?.day == day { result[result.count - 1].items.append(item) } else { result.append((day, [item])) }
    }
    return result
}
