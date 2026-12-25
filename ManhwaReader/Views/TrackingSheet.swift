import SwiftUI

struct TrackingSheet: View {
    let manga: Manga
    @ObservedObject private var mal = MALClient.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if !mal.isLoggedIn {
                    Form { MALLoginSection() }
                } else if let record = manga.tracking {
                    TrackingEditor(manga: manga, record: record)
                } else {
                    MALSearch(manga: manga)
                }
            }
            .navigationTitle("MyAnimeList")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct TrackingEditor: View {
    let manga: Manga
    @Bindable var record: TrackingRecord
    @State private var errorText: String?
    @State private var changed = false

    var body: some View {
        Form {
            Section(record.title) {
                Picker("Status", selection: $record.statusRaw) { ForEach(MALStatus.allCases, id: \.self) { Text($0.label).tag($0.rawValue) } }
                Stepper("Chapters read: \(record.progress)\(record.totalChapters > 0 ? " of \(record.totalChapters)" : "")", value: $record.progress,
                        in: 0...max(record.totalChapters > 0 ? record.totalChapters : 9999, record.progress))
                Picker("Score", selection: $record.score) {
                    Text("No score").tag(0)
                    ForEach((1...10).reversed(), id: \.self) { Text("\($0)").tag($0) }
                }
                date("Start date", $record.startDate)
                date("Finish date", $record.finishDate)
            }
            Section {
                if record.needsSync { Label("Waiting to sync", systemImage: "clock.arrow.circlepath").foregroundStyle(.secondary) }
                Button("Open on MyAnimeList", systemImage: "globe") { UIApplication.shared.open(URL(string: "https://myanimelist.net/manga/\(record.malID)")!) }
                Button("Stop tracking", systemImage: "xmark", role: .destructive) { changed = false; Tracker.shared.unlink(manga) }
            } footer: { Text("Changes are sent to MyAnimeList automatically. Stop tracking does not delete the entry on MyAnimeList.") }
        }
        .onChange(of: [record.statusRaw, "\(record.progress)", "\(record.score)", "\(String(describing: record.startDate))", "\(String(describing: record.finishDate))"]) { changed = true }
        // Waits until the last tap so a stepper does not send twenty updates.
        .task(id: "\(record.statusRaw)\(record.progress)\(record.score)\(String(describing: record.startDate))\(String(describing: record.finishDate))") {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await send() }
        }
        .onDisappear { Task { await send() } }
        .errorAlert($errorText)
    }

    private func send() async {
        guard changed, record.modelContext != nil else { return }
        changed = false
        if let error = await Task(operation: { await Tracker.shared.send(record) }).value { errorText = "Saved here. It will be sent later. \(error.localizedDescription)" }
    }

    @ViewBuilder private func date(_ title: String, _ value: Binding<Date?>) -> some View {
        if value.wrappedValue != nil {
            HStack {
                DatePicker(title, selection: Binding(get: { value.wrappedValue ?? .now }, set: { value.wrappedValue = $0 }), displayedComponents: .date)
                Button("Clear", systemImage: "xmark.circle.fill") { value.wrappedValue = nil }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        } else {
            LabeledContent(title) { Button("Set") { value.wrappedValue = .now } }
        }
    }
}

private struct MALSearch: View {
    let manga: Manga
    @State private var text = ""
    @State private var results: [MALManga] = []
    @State private var loading = true
    @State private var errorText: String?

    var body: some View {
        List(results) { item in
            Button {
                Tracker.shared.link(manga, to: item)
                if item.my_list_status == nil, let record = manga.tracking {
                    let done = manga.chapters.filter(\.read).map(\.number).max() ?? 0
                    record.progress = Int(done)
                    record.status = done > 0 ? .reading : .plan_to_read
                    Task { await Tracker.shared.send(record) }
                }
            } label: {
                HStack(spacing: 12) {
                    CoverImage(url: item.main_picture?.medium, width: 150).frame(width: 44, height: 62).clipShape(.rect(cornerRadius: 6))
                    VStack(alignment: .leading) {
                        Text(item.title).foregroundStyle(Color.primary)
                        if let s = item.my_list_status?.status.flatMap(MALStatus.init) { Text("On your list: \(s.label)").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .overlay {
            if loading { ProgressView() } else if results.isEmpty { ContentUnavailableView.search(text: text) }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search MyAnimeList")
        .onSubmit(of: .search) { Task { await search() } }
        .errorAlert($errorText)
        .task {
            text = manga.title
            if let id = manga.malID, let exact = try? await MALClient.shared.manga(id) { results = [exact]; loading = false } else { await search() }
        }
    }

    private func search() async {
        loading = true
        defer { loading = false }
        do { results = try await MALClient.shared.search(text) } catch { errorText = error.localizedDescription }
    }
}

/// Client ID box plus login button. Used in Settings, tracking and importing.
struct MALLoginSection: View {
    @ObservedObject private var mal = MALClient.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var errorText: String?
    @State private var working = false

    var body: some View {
        if mal.isLoggedIn {
            Section("Account") {
                LabeledContent("Logged in as", value: mal.username ?? "MyAnimeList user")
                Button("Log out", role: .destructive) { mal.logout() }
            }
        } else {
            Section {
                TextField("Client ID", text: $settings.malClientID).textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced())
                Button {
                    working = true
                    Task {
                        do { try await mal.login(); await MALSync.shared.run() } catch is CancellationError {} catch { errorText = error.localizedDescription }
                        working = false
                    }
                } label: { HStack { Text("Log in to MyAnimeList"); if working { Spacer(); ProgressView() } } }
                .disabled(settings.malClientID.isEmpty || working)
            } header: { Text("MyAnimeList") } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("To get a free Client ID:\n1. Open the page below and tap Create ID.\n2. For App Type, choose **iOS**.\n3. For App Redirect URL, use the address below.\n4. Fill in the other boxes and submit.\n5. Copy the Client ID and paste it above.")
                    HStack {
                        Text(MALClient.redirect).font(.footnote.monospaced())
                        Button("Copy") { UIPasteboard.general.string = MALClient.redirect }.font(.footnote)
                    }
                    Link("Open MyAnimeList API page", destination: URL(string: "https://myanimelist.net/apiconfig")!).font(.footnote)
                }
            }
            .errorAlert($errorText)
        }
    }
}
