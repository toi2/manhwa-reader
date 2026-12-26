import SwiftData
import SwiftUI

func languageName(_ code: String) -> String {
    code == "all" ? "Multi-language" : (Locale.current.localizedString(forIdentifier: code) ?? code)
}

struct BrowseView: View {
    enum Tab: String, CaseIterable { case web = "Web", sources = "Sources", extensions = "Extensions", migrate = "Migrate" }
    @AppStorage("browseTab") private var tab = Tab.web
    @ObservedObject private var browser = BrowserModel.shared
    /// The website fills the screen while you scroll down.
    private var fullScreen: Bool { tab == .web && browser.barsHidden }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !fullScreen {
                    Picker("Section", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }
                        .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
                }
                switch tab {
                case .web: SmartBrowserView()
                case .sources: SourcesTab()
                case .extensions: ExtensionsTab()
                case .migrate: MigrateTab()
                }
            }
            .screenBackground()
            .navigationTitle("Browse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(fullScreen ? .hidden : .automatic, for: .navigationBar, .tabBar)
            .statusBarHidden(fullScreen)
            .navigationDestination(for: Manga.self) { MangaDetailView(manga: $0) }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    NavigationLink { ImportView(kind: .mal) } label: { Label("Import from MyAnimeList", systemImage: "square.and.arrow.down") }
                    NavigationLink { GlobalSearchView() } label: { Label("Search all sources", systemImage: "magnifyingglass") }
                }
            }
        }
    }
}

struct SourcesTab: View {
    @Query(sort: \SourceRecord.name) private var records: [SourceRecord]
    @ObservedObject private var settings = AppSettings.shared
    @AppStorage("browseTab") private var tab = BrowseView.Tab.web

    var body: some View {
        let usable = records.filter { $0.enabled && $0.trusted && (!$0.nsfw || settings.showNSFW) }
        List {
            section("Pinned", usable.filter(\.pinned))
            ForEach(Set(usable.filter { !$0.pinned }.map(\.lang)).sorted(), id: \.self) { lang in
                section(languageName(lang), usable.filter { !$0.pinned && $0.lang == lang })
            }
            Section("Websites") {
                ForEach(Websites.all(), id: \.self) { host in
                    Button {
                        BrowserModel.shared.go(host)
                        tab = .web
                    } label: {
                        HStack(spacing: 12) {
                            SourceIcon(name: host)
                            Text(host).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                            Spacer()
                            Image(systemName: "globe").foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("website")
                    .swipeActions {
                        if Websites.saved.contains(host) { Button("Remove", systemImage: "trash", role: .destructive) { Websites.remove(host) } }
                    }
                }
                AddWebsiteButton()
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .overlay { if usable.isEmpty { ContentUnavailableView("No sources", systemImage: "puzzlepiece.extension", description: Text("Add one in Extensions.")) } }
    }

    @ViewBuilder private func section(_ title: String, _ list: [SourceRecord]) -> some View {
        if !list.isEmpty {
            Section(title) {
                ForEach(list) { record in
                    NavigationLink { SourceView(sourceID: record.id, name: record.name) } label: {
                        HStack(spacing: 12) {
                            SourceIcon(name: record.name)
                            Text(record.name).font(.body.weight(.medium))
                            Spacer()
                            if record.nsfw { Text("18+").font(.caption.bold()).foregroundStyle(.red) }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .swipeActions {
                        Button(record.pinned ? "Unpin" : "Pin", systemImage: record.pinned ? "pin.slash" : "pin") { record.pinned.toggle(); Store.save() }.tint(.orange)
                    }
                }
            }
        }
    }
}

struct AddWebsiteButton: View {
    @State private var adding = false
    @State private var address = ""
    @State private var errorText: String?

    var body: some View {
        Button("Add website", systemImage: "plus") { adding = true }
            .alert("Add website", isPresented: $adding) {
                TextField("example.com", text: $address).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Button("Cancel", role: .cancel) {}
                Button("Add") { do { try Websites.add(address); address = "" } catch { errorText = error.localizedDescription } }
            }
            .errorAlert($errorText)
    }
}

struct SourceIcon: View {
    let name: String
    var body: some View {
        Text(name.prefix(1)).font(.headline).foregroundStyle(.white).frame(width: 36, height: 36)
            .background(AppSettings.shared.accent.color.gradient, in: .rect(cornerRadius: 8)).accessibilityHidden(true)
    }
}

/// Browse or search one source.
struct SourceView: View {
    let sourceID: String
    let name: String
    /// When set, tapping a series picks it instead of opening it. Used for migration.
    var onPick: ((SManga) -> Void)?
    @State var query = ""
    @State private var latest = false
    @State private var items: [SManga] = []
    @State private var page = 1
    @State private var hasNext = false
    @State private var loading = false
    @State private var errorText: String?
    @State private var reloadID = 0
    @State private var submitted = ""
    @State private var opened: Manga?
    @Query(filter: #Predicate<Manga> { $0.inLibrary }) private var library: [Manga]
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        let owned = Set(library.map(\.key))
        ScrollView {
            if submitted.isEmpty {
                Picker("List", selection: $latest) { Text("Popular").tag(false); Text("Latest").tag(true) }.pickerStyle(.segmented).padding(.horizontal)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: settings.libraryColumns), spacing: 12) {
                ForEach(items) { item in
                    Button {
                        if let onPick { onPick(item) } else { opened = Library.manga(for: item, sourceID: sourceID) }
                    } label: { MangaCard(title: item.title, cover: item.cover, dimmed: owned.contains(Manga.key(sourceID, item.id))) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mangaCard")
                        .onAppear { if item.id == items.last?.id, hasNext, !loading { Task { await load(page + 1) } } }
                }
            }
            .padding(12)
            if loading { ProgressView().padding() }
            if let errorText {
                ContentUnavailableView { Label("Could not load", systemImage: "wifi.exclamationmark") } description: { Text(errorText) } actions: {
                    Button("Try again") { Task { await load(page) } }.buttonStyle(.bordered)
                }
            } else if items.isEmpty, !loading {
                if sourceID == "webtoon" { webtoonHelp } else { ContentUnavailableView("Nothing found", systemImage: "magnifyingglass") }
            }
        }
        .screenBackground()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { MangaDetailView(manga: $0) }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(name)")
        .onSubmit(of: .search) { submitted = query; reloadID += 1 }
        .onChange(of: query) { _, new in if new.isEmpty, !submitted.isEmpty { submitted = ""; reloadID += 1 } }
        .onChange(of: latest) { reloadID += 1 }
        .onChange(of: settings.comicType) { reloadID += 1 }
        .toolbar {
            if sourceID == MangaDexSource.id {
                Menu("Comic type", systemImage: "line.3.horizontal.decrease.circle") {
                    Picker("Comic type", selection: $settings.comicType) { ForEach(ComicType.allCases, id: \.self) { Text($0.label) } }
                }
            }
        }
        .task(id: reloadID) {
            // Coming back from a series should not start the list again.
            if reloadID == 0 {
                guard items.isEmpty else { return }
                submitted = query
            }
            items = []
            await load(1)
        }
    }

    private var webtoonHelp: some View {
        ContentUnavailableView {
            Label("Follow a WEBTOON series", systemImage: "link")
        } description: {
            Text("1. Open WEBTOON and find a series.\n2. Copy its link.\n3. Paste the link in the search box above and tap Search.\n\nNew episodes will appear in Updates and open on WEBTOON.")
        } actions: {
            Button("Open WEBTOON") { Router.shared.open("https://www.webtoons.com") }.buttonStyle(.borderedProminent)
        }
    }

    private func load(_ number: Int) async {
        loading = true
        errorText = nil
        do {
            let source = try SourceManager.shared.source(sourceID)
            let result = submitted.isEmpty ? (latest ? try await source.latest(page: number) : try await source.popular(page: number)) : try await source.search(submitted, page: number)
            guard !Task.isCancelled else { return }
            let known = Set(items.map(\.id))
            var fresh = Set<String>()
            items += result.items.filter { !known.contains($0.id) && fresh.insert($0.id).inserted }
            page = number
            hasNext = result.hasNext
        } catch {
            guard !Task.isCancelled else { return }
            errorText = error.localizedDescription
        }
        loading = false
    }
}

struct GlobalSearchView: View {
    var initial = ""
    /// Source ID and the chosen result.
    var onPick: ((String, SManga) -> Void)?
    /// Website and the title to look for. Websites are only listed when this is set.
    var onWebsite: ((String, String) -> Void)?
    @ObservedObject private var settings = AppSettings.shared
    private struct Result: Identifiable { var id: String; var name: String; var items: [SManga]?; var error: String? }
    @State private var query = ""
    @State private var submitted = ""
    @State private var results: [Result] = []
    @State private var opened: Manga?

    var body: some View {
        List {
            ForEach(results) { result in
                Section(result.name) {
                    if let items = result.items {
                        if items.isEmpty { Text("Nothing found").foregroundStyle(.secondary) } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 10) {
                                    ForEach(items) { item in
                                        Button {
                                            if let onPick { onPick(result.id, item) } else { opened = Library.manga(for: item, sourceID: result.id) }
                                        } label: { MangaCard(title: item.title, cover: item.cover).frame(width: 110) }.buttonStyle(.plain)
                                        .accessibilityIdentifier("searchResult")
                                    }
                                }
                            }
                        }
                    } else if let error = result.error { Text(error).foregroundStyle(.secondary) } else { ProgressView() }
                }
                .listRowBackground(Color.clear)
            }
            if let onWebsite {
                Section {
                    ForEach(Websites.all(), id: \.self) { host in
                        Button { onWebsite(host, query) } label: { Label("Search on \(host)", systemImage: "globe") }
                            .accessibilityIdentifier("searchWebsite")
                    }
                    AddWebsiteButton()
                } header: { Text("Websites") } footer: { Text("Not found? Type another name for the series above and tap Search, or look for it on a website.") }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .overlay { if results.isEmpty, onWebsite == nil { ContentUnavailableView("Search every source", systemImage: "magnifyingglass", description: Text("Type a title and tap Search.")) } }
        .screenBackground()
        .navigationTitle("Search all sources")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { MangaDetailView(manga: $0) }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .onSubmit(of: .search) { submitted = query }
        .onAppear { if query.isEmpty { query = initial; submitted = initial } }
        .task(id: submitted) { if !submitted.isEmpty, results.isEmpty || query == submitted { await search(submitted) } }
    }

    /// One independent job per source. A task group did this before, and iOS 27 stopped the app
    /// when a search finished while the screen was still opening.
    private func search(_ text: String) async {
        let sources = SourceManager.shared.active()
        results = sources.map { Result(id: $0.id, name: $0.name) }
        let jobs = sources.map(\.id).map { id in
            Task { @MainActor in
                var items: [SManga]?, problem: String?
                do { items = try await SourceManager.shared.source(id).search(text, page: 1).items } catch { problem = error.localizedDescription }
                guard !Task.isCancelled, let index = results.firstIndex(where: { $0.id == id }) else { return }
                results[index].items = items
                results[index].error = problem
            }
        }
        await withTaskCancellationHandler {
            for job in jobs { await job.value }
        } onCancel: { jobs.forEach { $0.cancel() } }
    }
}

// MARK: - Extensions

struct ExtensionsTab: View {
    @ObservedObject private var manager = SourceManager.shared
    @ObservedObject private var settings = AppSettings.shared
    @Query(sort: \SourceRecord.name) private var installed: [SourceRecord]
    @Query(sort: \ExtensionRepo.addedAt) private var repos: [ExtensionRepo]
    @State private var language = "any"
    @State private var newRepo = ""
    @State private var adding = false
    @State private var busy: String?
    @State private var confirming: AvailableExtension?
    @State private var errorText: String?
    @State private var loading = false

    private var available: [AvailableExtension] {
        let ids = Set(installed.map(\.id))
        return manager.available.filter { !ids.contains($0.id) && (language == "any" || $0.lang == language || $0.lang == "all") && (!$0.nsfw || settings.showNSFW) }
    }

    var body: some View {
        List {
            Section("Installed") {
                ForEach(installed) { record in installedRow(record) }
            }
            Section {
                Picker("Language", selection: $language) {
                    Text("Any language").tag("any")
                    ForEach(Set(manager.available.map(\.lang)).sorted(), id: \.self) { Text(languageName($0)).tag($0) }
                }
                Toggle("Show 18+ sources", isOn: $settings.showNSFW)
                if loading { ProgressView() }
                ForEach(available) { availableRow($0) }
                if !loading, available.isEmpty { Text("Nothing else to install from your repositories.").foregroundStyle(.secondary) }
            } header: { Text("Available") }
            Section {
                ForEach(repos) { repo in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(repo.name)
                        Text(repo.url).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        if let error = manager.repoErrors[repo.url] { Text(error).font(.caption).foregroundStyle(.red) }
                    }
                    .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { manager.removeRepo(repo) } }
                }
                Button("Add repository", systemImage: "plus") { adding = true }
            } header: { Text("Repositories") } footer: {
                Text("Mihon repositories (index.min.json) can be viewed, but their Android extensions cannot run on iPhone.")
            }
        }
        .refreshable { await manager.refreshRepos() }
        .task {
            guard manager.available.isEmpty else { return }
            loading = true
            await manager.refreshRepos()
            loading = false
        }
        .alert("Add repository", isPresented: $adding) {
            TextField("https://…/index.json", text: $newRepo).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                Task {
                    do { try await manager.addRepo(newRepo); newRepo = "" } catch { errorText = error.localizedDescription }
                }
            }
        } message: { Text("Only add repositories from people you trust.") }
        .alert("Trust \(confirming?.name ?? "")?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { item in
            Button("Cancel", role: .cancel) {}
            Button("Trust and install") { install(item) }
        } message: { _ in Text("A plugin is a small program written by someone else. It can contact websites from your phone.") }
        .errorAlert($errorText)
    }

    private func install(_ item: AvailableExtension) {
        busy = item.id
        Task {
            do { try await manager.install(item) } catch { errorText = error.localizedDescription }
            busy = nil
        }
    }

    private func update(for record: SourceRecord) -> AvailableExtension? {
        manager.available.first {
            guard case .plugin = $0.kind else { return false }
            return $0.id == record.id && $0.version.compare(record.version, options: .numeric) == .orderedDescending
        }
    }

    private func installedRow(_ record: SourceRecord) -> some View {
        HStack(spacing: 12) {
            SourceIcon(name: record.name)
            VStack(alignment: .leading) {
                Text(record.name)
                Text("\(languageName(record.lang)) · \(record.version)\(record.trusted ? "" : " · Not trusted")").font(.caption).foregroundStyle(record.trusted ? Color.secondary : .red)
            }
            Spacer()
            if busy == record.id { ProgressView() } else if let new = update(for: record) { Button("Update") { confirming = new }.buttonStyle(.bordered) }
            if !record.trusted {
                Button("Trust") { record.trusted = true; Store.save() }.buttonStyle(.bordered)
            } else {
                Toggle("Enabled", isOn: Binding(get: { record.enabled }, set: { record.enabled = $0; Store.save() })).labelsHidden()
            }
        }
        .swipeActions {
            if record.kind != .builtin { Button("Uninstall", systemImage: "trash", role: .destructive) { manager.uninstall(record) } }
        }
    }

    private func availableRow(_ item: AvailableExtension) -> some View {
        HStack(spacing: 12) {
            SourceIcon(name: item.name)
            VStack(alignment: .leading) {
                Text(item.name)
                Text("\(languageName(item.lang)) · \(item.version)\(item.nsfw ? " · 18+" : "")").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if case .mihon = item.kind {
                Button("Website") { Router.shared.open(item.website) }.font(.caption).buttonStyle(.bordered).disabled(item.website == nil)
                Text("Android").font(.caption).foregroundStyle(.secondary)
            } else if busy == item.id { ProgressView() } else { Button("Install") { confirming = item }.buttonStyle(.bordered) }
        }
    }
}

// MARK: - Migrate

struct MigrateTab: View {
    @Query(filter: #Predicate<Manga> { $0.inLibrary }, sort: \Manga.title) private var library: [Manga]

    var body: some View {
        List {
            if !library.isEmpty {
                Section {
                    NavigationLink { BulkMigrateView() } label: { Label("Move several series", systemImage: "arrow.left.arrow.right").font(.body.weight(.medium)) }
                }
                .listRowBackground(Color.clear)
            }
            Section("Move one series") {
                ForEach(library) { manga in
                    NavigationLink { MigrateView(manga: manga) } label: {
                        HStack(spacing: 12) {
                            CoverImage(url: manga.coverURL, width: 150).frame(width: 40, height: 56).clipShape(.rect(cornerRadius: 5))
                            VStack(alignment: .leading) {
                                Text(manga.title).lineLimit(2)
                                Text(SourceManager.shared.name(manga.sourceID)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .overlay { if library.isEmpty { ContentUnavailableView("Nothing to migrate", systemImage: "arrow.left.arrow.right", description: Text("Series in your library can be moved to another source here.")) } }
    }
}

struct MigrateView: View {
    let manga: Manga
    private struct Pick { var source: String; var item: SManga }
    private struct Site: Identifiable { var id: String; var title: String }
    @State private var picked: Pick?
    @State private var site: Site?
    @State private var working = false
    @State private var errorText: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GlobalSearchView(initial: manga.title, onPick: { picked = Pick(source: $0, item: $1) }, onWebsite: { site = Site(id: $0, title: $1) })
            .fullScreenCover(item: $site) { WebsitePicker(manga: manga, host: $0.id, title: $0.title) { dismiss() }.modifier(Themed()) }
            .navigationTitle("Move to…")
            .overlay { if working { ProgressView("Moving…").padding(24).background(.regularMaterial, in: .rect(cornerRadius: 12)) } }
            .disabled(working)
            .alert("Move this series?", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }), presenting: picked) { pick in
                Button("Cancel", role: .cancel) {}
                Button("Move") {
                    working = true
                    Task {
                        do { _ = try await Library.migrate(manga, to: pick.item, sourceID: pick.source); dismiss() } catch { errorText = error.localizedDescription }
                        working = false
                    }
                }
            } message: { Text("Read chapters, bookmarks, categories and tracking will move to \"\($0.item.title)\" on \(SourceManager.shared.name($0.source)).") }
            .errorAlert($errorText)
    }
}

/// Moves many series to one source at once.
struct BulkMigrateView: View {
    @StateObject private var migrator = Migrator()
    @State private var target = ""
    @State private var job: Task<Void, Never>?

    /// WEBTOON can only be searched by link, so it cannot be matched automatically.
    private var targets: [SourceRecord] { SourceManager.shared.active().filter { $0.id != "webtoon" } }
    private var selected: Int { migrator.rows.filter(\.selected).count }
    private var hasMatches: Bool { migrator.rows.contains { $0.state == .found } }

    var body: some View {
        List {
            Section {
                Picker("Move to", selection: $target) { ForEach(targets) { Text($0.name).tag($0.id) } }.disabled(migrator.isRunning)
            } footer: { Text("Read chapters, bookmarks, categories and tracking move too. Downloads do not.") }
            Section {
                ForEach($migrator.rows) { $row in
                    Button { row.selected.toggle() } label: {
                        HStack(spacing: 12) {
                            if row.state == .found { Image(systemName: row.selected ? "checkmark.circle.fill" : "circle").font(.title3) }
                            CoverImage(url: row.manga.coverURL, width: 150).frame(width: 40, height: 56).clipShape(.rect(cornerRadius: 5))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.manga.title).foregroundStyle(Color.primary).lineLimit(2)
                                status(row).font(.caption)
                            }
                        }
                    }
                    .disabled(migrator.isRunning || row.state != .found || row.chapters == 0)
                    .accessibilityIdentifier("migrateRow")
                    .accessibilityAddTraits(row.selected ? .isSelected : [])
                }
            }
        }
        .screenBackground()
        .navigationTitle("Move several series")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if migrator.rows.isEmpty, !target.isEmpty { ContentUnavailableView("Nothing to move", systemImage: "checkmark", description: Text("Everything in your library is already on this source.")) } }
        .onAppear { if target.isEmpty { target = targets.first?.id ?? "" } }
        .onChange(of: target) { _, new in migrator.load(target: new) }
        .onDisappear { job?.cancel() }
        .safeAreaInset(edge: .bottom) {
            Group {
                if migrator.isRunning {
                    HStack { ProgressView(); Text("Working…"); Spacer(); Button("Stop") { job?.cancel() }.buttonStyle(.bordered) }
                } else if hasMatches {
                    Button { job = Task { await migrator.moveSelected(to: target) } } label: { Text("Move \(selected) series").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(selected == 0)
                } else {
                    Button { job = Task { await migrator.findMatches(on: target) } } label: { Text("Find matches").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(migrator.rows.isEmpty)
                }
            }
            .padding()
            .background(.regularMaterial)
        }
    }

    @ViewBuilder private func status(_ row: Migrator.Row) -> some View {
        switch row.state {
        case .waiting: Text("\(SourceManager.shared.name(row.manga.sourceID)) · \(row.manga.totalCount) chapters").foregroundStyle(.secondary)
        case .working: Text("Working…").foregroundStyle(.blue)
        case .notFound: Label("No match", systemImage: "questionmark").foregroundStyle(.orange)
        case .moved: Label("Moved", systemImage: "checkmark").foregroundStyle(.green)
        case .failed(let text): Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        case .found:
            Text("Found: \(row.match?.title ?? "") · \(row.chapters) chapters (now \(row.manga.totalCount))").foregroundStyle(.secondary)
            if row.chapters == 0 { Text("No chapters there, so it cannot be moved.").foregroundStyle(.orange) }
            else if row.missingRead > 0 { Text("\(row.missingRead) chapters you read are missing there.").foregroundStyle(.orange) }
        }
    }
}
