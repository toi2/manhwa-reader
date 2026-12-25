import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct MoreView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $settings.downloadedOnly) { row("Downloaded only", "Show chapters you can read offline", "arrow.down.circle") }
                    Toggle(isOn: $settings.incognito) { row("Incognito mode", "Pauses history and tracking", "eyeglasses") }
                }
                Section {
                    NavigationLink { MALView() } label: { Label("MyAnimeList", systemImage: "arrow.triangle.2.circlepath") }
                }
                Section {
                    NavigationLink { DownloadQueueView() } label: { Label("Download queue", systemImage: "square.and.arrow.down.on.square").badge(downloads.queued.count) }
                    NavigationLink { CategoriesView() } label: { Label("Categories", systemImage: "tag") }
                    NavigationLink { StatisticsView() } label: { Label("Statistics", systemImage: "chart.bar") }
                    NavigationLink { DataView() } label: { Label("Data and storage", systemImage: "externaldrive") }
                }
                Section {
                    NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
                    NavigationLink { AboutView() } label: { Label("About", systemImage: "info.circle") }
                }
            }
            .screenBackground()
            .navigationTitle("More")
        }
    }

    private func row(_ title: String, _ detail: String, _ icon: String) -> some View {
        Label {
            VStack(alignment: .leading) { Text(title); Text(detail).font(.caption).foregroundStyle(.secondary) }
        } icon: { Image(systemName: icon) }
    }
}

struct DownloadQueueView: View {
    @Query(sort: \DownloadItem.order) private var items: [DownloadItem]
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        List {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.mangaTitle).lineLimit(1)
                    Text(item.chapterName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if downloads.currentKey == item.chapterKey { ProgressView(value: downloads.progress) }
                    if let error = item.errorText { Text(error).font(.caption).foregroundStyle(.red) }
                }
            }
            .onDelete { downloads.cancel($0.map { items[$0].chapterKey }) }
            .onMove { downloads.move(from: $0, to: $1) }
        }
        .overlay { if items.isEmpty { ContentUnavailableView("No downloads", systemImage: "arrow.down.circle") } }
        .screenBackground()
        .navigationTitle("Download queue")
        .toolbar {
            if !items.isEmpty {
                Button(downloads.paused ? "Resume" : "Pause", systemImage: downloads.paused ? "play.fill" : "pause.fill") { downloads.togglePause() }
                Menu("More", systemImage: "ellipsis.circle") {
                    if items.contains(where: { $0.errorText != nil }) { Button("Retry failed", systemImage: "arrow.clockwise") { downloads.retryFailed() } }
                    Button("Cancel all", systemImage: "xmark", role: .destructive) { downloads.cancel(items.map(\.chapterKey)) }
                }
                EditButton()
            }
        }
    }
}

struct CategoriesView: View {
    @Query(sort: \MangaCategory.order) private var categories: [MangaCategory]
    @State private var editing: MangaCategory?
    @State private var showEditor = false
    @State private var name = ""

    var body: some View {
        List {
            ForEach(categories) { category in
                Button { editing = category; name = category.name; showEditor = true } label: {
                    HStack { Text(category.name).foregroundStyle(Color.primary); Spacer(); Text("\(category.mangas.count)").foregroundStyle(.secondary) }
                }
            }
            .onDelete { $0.map { categories[$0] }.forEach(Store.context.delete); Store.save() }
            .onMove { from, to in
                var list = categories
                list.move(fromOffsets: from, toOffset: to)
                for (index, category) in list.enumerated() { category.order = index }
                Store.save()
            }
        }
        .screenBackground()
        .navigationTitle("Categories")
        .toolbar {
            EditButton()
            Button("Add category", systemImage: "plus") { editing = nil; name = ""; showEditor = true }
        }
        .alert(editing == nil ? "New category" : "Rename category", isPresented: $showEditor) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let clean = name.trimmingCharacters(in: .whitespaces)
                guard !clean.isEmpty, !categories.contains(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame && $0 !== editing }) else { return }
                if let editing { editing.name = clean } else { _ = Store.category(named: clean) }
                Store.save()
            }
        }
    }
}

struct StatisticsView: View {
    @Query(filter: #Predicate<Manga> { $0.inLibrary }) private var library: [Manga]
    @Query private var all: [Manga]

    var body: some View {
        let total = library.reduce(0) { $0 + $1.totalCount }, read = library.reduce(0) { $0 + $1.readCount }
        let finished = library.filter { $0.totalCount > 0 && $0.unreadCount == 0 }.count
        let scores = library.compactMap { $0.tracking?.score }.filter { $0 > 0 }
        List {
            Section("Library") {
                LabeledContent("Series", value: "\(library.count)")
                LabeledContent("Fully read", value: "\(finished)")
                LabeledContent("Tracked", value: "\(library.filter { $0.tracking != nil }.count)")
                if !scores.isEmpty { LabeledContent("Average score", value: String(format: "%.1f", Double(scores.reduce(0, +)) / Double(scores.count))) }
            }
            Section("Chapters") {
                LabeledContent("Total", value: "\(total)")
                LabeledContent("Read", value: "\(read)")
                LabeledContent("Downloaded", value: "\(library.reduce(0) { $0 + $1.downloadedCount })")
                LabeledContent("Completion rate", value: total == 0 ? "–" : (Double(read) / Double(total)).formatted(.percent.precision(.fractionLength(0))))
            }
            Section("Time") {
                LabeledContent("Reading time", value: Duration.seconds(all.reduce(0) { $0 + $1.readSeconds }).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2)))
            }
        }
        .screenBackground()
        .navigationTitle("Statistics")
    }
}

struct DataView: View {
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var message: String?
    @State private var errorText: String?
    @State private var cacheSize: Int?
    @State private var downloadSize: Int?
    @State private var mihon: [ImportCandidate]?
    @State private var confirmDelete = false

    var body: some View {
        List {
            Section {
                NavigationLink { ImportView(kind: .mal) } label: { Label("Import from MyAnimeList", systemImage: "square.and.arrow.down") }
            }
            Section {
                Button("Create backup", systemImage: "arrow.up.doc") {
                    do { document = BackupDocument(data: try Backup.export()); exporting = true } catch { errorText = error.localizedDescription }
                }
                Button("Restore backup", systemImage: "arrow.down.doc") { importing = true }
            } header: { Text("Backup") } footer: { Text("Opens backups from this app (.json) and from Mihon (.tachibk). Downloads and logins are not included.") }
            Section("Storage") {
                LabeledContent("Image cache", value: size(cacheSize))
                LabeledContent("Downloads", value: size(downloadSize))
                Button("Clear image cache") { Task { await ImagePipeline.shared.clearDisk(); await measure() } }
                Button("Delete all downloads", role: .destructive) { confirmDelete = true }
            }
        }
        .screenBackground()
        .navigationTitle("Data and storage")
        .task { await measure() }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "ManhwaReader-\(Date.now.formatted(.iso8601.year().month().day()))") {
            if case .failure(let error) = $0 { errorText = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            do { try open(try result.get()) } catch { errorText = error.localizedDescription }
        }
        .navigationDestination(isPresented: Binding(get: { mihon != nil }, set: { if !$0 { mihon = nil } })) { ImportView(kind: .list(mihon ?? [])) }
        .confirmationDialog("Delete all downloaded chapters?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete all downloads", role: .destructive) { DownloadManager.shared.deleteEverything(); Task { await measure() } }
        }
        .alert("Done", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} } message: { Text(message ?? "") }
        .errorAlert($errorText)
    }

    private func open(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        if MihonBackup.isMihon(data) {
            mihon = try MihonBackup.candidates(data)
        } else {
            let count = try Backup.restore(data)
            message = "Restored \(count) series."
        }
    }

    private func size(_ bytes: Int?) -> String { bytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "…" }

    private func measure() async {
        let cache = ImagePipeline.folder, downloads = DownloadManager.folder
        let result = await Task.detached { (folderSize(cache), folderSize(downloads)) }.value
        (cacheSize, downloadSize) = result
    }
}

/// The checklist for importing from MyAnimeList or a Mihon backup.
struct ImportView: View {
    enum Kind { case mal, list([ImportCandidate]) }
    let kind: Kind
    @StateObject private var importer = Importer()
    @ObservedObject private var mal = MALClient.shared
    @State private var loading = false
    @State private var errorText: String?
    @State private var job: Task<Void, Never>?
    @State private var searching: ImportCandidate?

    private var needsLogin: Bool { if case .mal = kind { !mal.isLoggedIn } else { false } }
    private var selected: Int { importer.candidates.lazy.filter(\.selected).count }

    var body: some View {
        Group {
            if needsLogin { Form { MALLoginSection() } } else { list }
        }
        .navigationTitle("Import")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: mal.isLoggedIn) { await load() }
        .onDisappear { job?.cancel() }
        .errorAlert($errorText)
        .sheet(item: $searching) { item in
            NavigationStack {
                GlobalSearchView(initial: item.title) { source, found in
                    searching = nil
                    Task { await importer.use(found, from: source, for: item.id) }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { searching = nil } } }
            }
        }
    }

    private var list: some View {
        List {
            ForEach($importer.candidates) { $item in
                Button { if item.state == .notFound { searching = item } else { item.selected.toggle() } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.selected ? "checkmark.circle.fill" : "circle").font(.title3)
                        CoverImage(url: item.cover, width: 150).frame(width: 44, height: 62).clipShape(.rect(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).foregroundStyle(Color.primary).lineLimit(2)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                            state(item.state)
                        }
                    }
                }
                .disabled(importer.isRunning)
                .accessibilityAddTraits(item.selected ? .isSelected : [])
            }
        }
        .listStyle(.plain)
        .screenBackground()
        .overlay {
            if loading { ProgressView("Loading your list…") } else if importer.candidates.isEmpty { ContentUnavailableView("Nothing to import", systemImage: "tray") }
        }
        .toolbar {
            Button(selected == importer.candidates.count ? "Select none" : "Select all") {
                let value = selected != importer.candidates.count
                for i in importer.candidates.indices { importer.candidates[i].selected = value }
            }
            .disabled(importer.isRunning || importer.candidates.isEmpty)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if importer.isRunning {
                    ProgressView(value: Double(importer.done), total: Double(max(selected, importer.done, 1)))
                    Text("Keep this screen open until it finishes.").font(.caption).foregroundStyle(.secondary)
                    Button("Stop") { job?.cancel() }.buttonStyle(.bordered)
                } else {
                    Button { job = Task { await importer.run() } } label: { Text("Import \(selected) series").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(selected == 0)
                }
            }
            .padding()
            .background(.regularMaterial)
        }
    }

    @ViewBuilder private func state(_ state: ImportCandidate.State) -> some View {
        switch state {
        case .waiting: EmptyView()
        case .working: Text("Searching…").font(.caption).foregroundStyle(.blue)
        case .matched(let source): Label("Added from \(source)", systemImage: "checkmark").font(.caption).foregroundStyle(.green)
        case .notFound: Label("Not found. Tap to search, or paste a WEBTOON link.", systemImage: "magnifyingglass").font(.caption).foregroundStyle(.orange)
        case .failed(let text): Label(text, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
        }
    }

    private func load() async {
        guard importer.candidates.isEmpty, !needsLogin else { return }
        if case .list(let items) = kind { importer.candidates = items; return }
        loading = true
        defer { loading = false }
        do { try await importer.loadMAL() } catch { if !Task.isCancelled { errorText = error.localizedDescription } }
    }
}
