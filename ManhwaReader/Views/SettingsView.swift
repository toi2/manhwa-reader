import LocalAuthentication
import SwiftUI

struct SettingsView: View {
    var body: some View {
        List {
            link("Appearance", "paintpalette") { AppearanceSettings() }
            link("Library", "books.vertical") { LibrarySettings() }
            link("Reader", "book") { ReaderOptions() }
            link("Downloads", "arrow.down.circle") { DownloadSettings() }
            link("Tracking", "arrow.triangle.2.circlepath") { TrackingSettings() }
            link("Browse", "safari") { BrowseSettings() }
            link("Security", "lock") { SecuritySettings() }
            link("Advanced", "wrench.and.screwdriver") { AdvancedSettings() }
        }
        .screenBackground()
        .navigationTitle("Settings")
    }

    private func link<Content: View>(_ title: String, _ icon: String, @ViewBuilder _ content: @escaping () -> Content) -> some View {
        NavigationLink { Form { content() }.screenBackground().navigationTitle(title).navigationBarTitleDisplayMode(.inline) } label: { Label(title, systemImage: icon) }
    }
}

private struct AppearanceSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    var body: some View {
        Section("Theme") {
            Picker("Theme", selection: $settings.theme) { ForEach(ThemeMode.allCases, id: \.self) { Text($0.label) } }.pickerStyle(.segmented)
            Toggle("Pure black in dark mode", isOn: $settings.amoled)
        }
        Section("Accent color") {
            ForEach(AccentTheme.allCases, id: \.self) { accent in
                Button { settings.accent = accent } label: {
                    HStack {
                        Circle().fill(accent.color).frame(width: 24, height: 24)
                        Text(accent.label).foregroundStyle(Color.primary)
                        Spacer()
                        if settings.accent == accent { Image(systemName: "checkmark") }
                    }
                }
                .accessibilityAddTraits(settings.accent == accent ? .isSelected : [])
            }
        }
    }
}

private struct LibrarySettings: View {
    @ObservedObject private var settings = AppSettings.shared
    var body: some View {
        LibraryDisplayOptions()
        Section("When checking for new chapters, skip") {
            Toggle("Completed series", isOn: $settings.skipCompleted)
            Toggle("Series I have not started", isOn: $settings.skipUnstarted)
            Toggle("Series with unread chapters", isOn: $settings.skipUnread)
        }
    }
}

private struct DownloadSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    var body: some View {
        Section {
            Toggle("Only download on Wi-Fi", isOn: $settings.wifiOnly)
            Toggle("Delete chapters after reading", isOn: $settings.deleteAfterRead)
        } footer: { Text("Keep the app open while downloading. iOS pauses downloads soon after you leave the app.") }
    }
}

/// Account, sync and import. Opened from More, Library and Settings.
struct MALView: View {
    var body: some View {
        Form { TrackingSettings() }
            .screenBackground()
            .navigationTitle("MyAnimeList")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct TrackingSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var mal = MALClient.shared
    @ObservedObject private var sync = MALSync.shared
    var body: some View {
        MALLoginSection()
        if mal.isLoggedIn {
            Section {
                Button { Task { await sync.run() } } label: {
                    HStack { Label("Sync now", systemImage: "arrow.triangle.2.circlepath"); if sync.isRunning { Spacer(); ProgressView() } }
                }
                .disabled(sync.isRunning)
                if let message = sync.message { Text(message).font(.subheadline).foregroundStyle(.secondary) }
                Toggle("Sync automatically", isOn: $settings.autoSync)
            } header: { Text("Two-way sync") } footer: {
                Text("Series in your library that are also on your MyAnimeList are linked by title. If one is not linked, open it and tap Tracking. Finished chapters are sent to MyAnimeList, and progress from MyAnimeList is marked as read here.")
            }
            Section {
                NavigationLink { ImportView(kind: .mal) } label: { Label("Import my list into the library", systemImage: "square.and.arrow.down") }
            } footer: { Text("Searches all your sources for each series.") }
        }
    }
}

private struct BrowseSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    private let languages = ["en", "ko", "ja", "zh", "es", "es-la", "fr", "de", "it", "pt-br", "ru", "ar", "id", "vi", "th", "tr", "pl"]
    var body: some View {
        Section {
            Picker("MangaDex chapter language", selection: $settings.chapterLanguage) { ForEach(languages, id: \.self) { Text(languageName($0)).tag($0) } }
            Toggle("Show 18+ sources and results", isOn: $settings.showNSFW)
            Toggle("Data saver images (MangaDex)", isOn: $settings.dataSaver)
        } footer: { Text("Repositories are in Browse > Extensions.") }
    }
}

private struct SecuritySettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var errorText: String?
    var body: some View {
        Section {
            Toggle("Lock with Face ID or passcode", isOn: Binding(get: { settings.appLock }, set: change))
        } footer: { Text("Also hides the app's contents in the app switcher.") }
        .errorAlert($errorText)
    }

    private func change(_ on: Bool) {
        // Proves that unlocking works before the lock can turn on.
        Task {
            do {
                if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: on ? "Turn on App Lock" : "Turn off App Lock") { settings.appLock = on }
            } catch { errorText = error.localizedDescription }
        }
    }
}

private struct AdvancedSettings: View {
    @State private var confirm = false
    var body: some View {
        Section {
            Button("Check every series now") { Task { await LibraryUpdater.shared.run() } }
            Button("Forget series outside my library", role: .destructive) { confirm = true }
        } footer: { Text("Removes saved details and history of series you opened but did not add.") }
        .confirmationDialog("Forget these series?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Forget", role: .destructive) {
                let old = (try? Store.context.fetch(.init(predicate: #Predicate<Manga> { !$0.inLibrary }))) ?? []
                for manga in old {
                    DownloadManager.shared.delete(manga.chapters)
                    Store.context.delete(manga)
                }
                Store.save()
            }
        }
    }
}

struct AboutView: View {
    var body: some View {
        List {
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
            Link("Source code", destination: URL(string: "https://github.com/toi2/manhwa-reader")!)
            Section("Thanks to") {
                Link("MangaDex and its scanlation groups", destination: URL(string: "https://mangadex.org")!)
                Link("Pepper&Carrot by David Revoy (CC BY 4.0)", destination: URL(string: "https://www.peppercarrot.com")!)
                Link("SwiftSoup", destination: URL(string: "https://github.com/scinfu/SwiftSoup")!)
            }
        }
        .screenBackground()
        .navigationTitle("About")
    }
}
