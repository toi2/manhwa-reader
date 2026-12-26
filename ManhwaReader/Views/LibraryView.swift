import SwiftData
import SwiftUI

struct LibraryFilter: Equatable {
    var unread = false, downloaded = false, started = false, bookmarked = false, completed = false, tracked = false
    var isOn: Bool { self != LibraryFilter() }

    func allows(_ m: Manga) -> Bool {
        (!unread || m.unreadCount > 0) && (!downloaded || m.downloadedCount > 0) && (!started || m.readCount > 0)
            && (!bookmarked || m.bookmarkCount > 0) && (!completed || m.status == .completed) && (!tracked || m.tracking != nil)
    }
}

struct LibraryView: View {
    @Query(filter: #Predicate<Manga> { $0.inLibrary }) private var all: [Manga]
    @Query(sort: \MangaCategory.order) private var categories: [MangaCategory]
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var updater = LibraryUpdater.shared
    @State private var filter = LibraryFilter()
    @State private var search = ""
    @State private var selected: String?
    @State private var showOptions = false

    private var shown: [Manga] {
        let list = all.filter { m in
            (selected == nil || m.categories.contains { $0.name == selected })
                && (search.isEmpty || m.title.localizedCaseInsensitiveContains(search) || m.author.localizedCaseInsensitiveContains(search) || m.genresText.localizedCaseInsensitiveContains(search))
                && filter.allows(m) && (!settings.downloadedOnly || m.downloadedCount > 0)
        }
        let sorted = list.sorted { a, b in
            switch settings.librarySort {
            case .alphabetical: a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .lastRead: (a.lastReadAt ?? .distantPast) < (b.lastReadAt ?? .distantPast)
            case .lastUpdated: (a.lastUpdatedAt ?? .distantPast) < (b.lastUpdatedAt ?? .distantPast)
            case .unread: a.unreadCount < b.unreadCount
            case .total: a.totalCount < b.totalCount
            case .dateAdded: a.dateAdded < b.dateAdded
            }
        }
        return settings.librarySortAscending ? sorted : sorted.reversed()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !categories.isEmpty { categoryTabs }
                if updater.isRunning { ProgressView(value: updater.progress) { Text("Checking \(updater.current)").font(.caption).lineLimit(1) }.padding(.horizontal) }
                content
            }
            .screenBackground()
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Manga.self) { MangaDetailView(manga: $0) }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your library")
            .toolbar {
                NavigationLink { LocalImportView() } label: { Label("My files", systemImage: "folder.badge.plus") }
                NavigationLink { MALView() } label: { Label("MyAnimeList", systemImage: "arrow.triangle.2.circlepath") }
                Button("Filter and sort", systemImage: filter.isOn ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") { showOptions = true }
            }
            .sheet(isPresented: $showOptions) { LibraryOptions(filter: $filter).presentationDetents([.medium, .large]) }
            .alert("Library checked", isPresented: Binding(get: { updater.summary != nil }, set: { if !$0 { updater.summary = nil } })) {
                Button("OK") {}
            } message: { Text(updater.summary ?? "") }
        }
    }

    private var categoryTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                tab("All", nil)
                ForEach(categories) { tab($0.name, $0.name) }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private func tab(_ title: String, _ value: String?) -> some View {
        Button { selected = value } label: {
            Text(title).font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(selected == value ? settings.accent.color : Color(.secondarySystemFill), in: .capsule)
                .foregroundStyle(selected == value ? .white : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == value ? .isSelected : [])
    }

    @ViewBuilder private var content: some View {
        let list = shown
        ScrollView {
            if list.isEmpty {
                if all.isEmpty {
                    ContentUnavailableView("Your library is empty", systemImage: "books.vertical", description: Text("Find a series in Browse and tap Add to Library."))
                        .padding(.top, 80)
                    NavigationLink("Import from MyAnimeList") { ImportView(kind: .mal) }.buttonStyle(.borderedProminent)
                    NavigationLink("Import comics from Files") { LocalImportView() }.buttonStyle(.bordered)
                } else {
                    ContentUnavailableView("Nothing here", systemImage: "magnifyingglass", description: Text("Try another category or change the filters.")).padding(.top, 80)
                }
            } else if settings.libraryLayout == .list {
                LazyVStack(spacing: 0) {
                    ForEach(list) { manga in
                        NavigationLink(value: manga) { row(manga) }.buttonStyle(.plain)
                        Divider().padding(.leading, 76)
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: settings.libraryColumns), spacing: 12) {
                    ForEach(list) { manga in
                        NavigationLink(value: manga) { MangaCard(title: manga.title, cover: manga.coverURL, layout: settings.libraryLayout, badges: AnyView(badges(manga))) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
        }
        .refreshable {
            // A separate task keeps the check running if this screen goes away.
            let list = selected == nil ? nil : all.filter { m in m.categories.contains { $0.name == selected } }
            await Task { await LibraryUpdater.shared.run(list) }.value
        }
    }

    private func row(_ manga: Manga) -> some View {
        HStack(spacing: 12) {
            CoverImage(url: manga.coverURL, width: 150).frame(width: 48, height: 68).clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 4) {
                Text(manga.title).font(.body.weight(.medium)).lineLimit(2)
                if !manga.author.isEmpty { Text(manga.author).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            badges(manga)
        }
        .padding(.horizontal).padding(.vertical, 8)
        .contentShape(.rect)
    }

    private func badges(_ manga: Manga) -> some View {
        HStack(spacing: 0) {
            if settings.badgeDownloaded, manga.downloadedCount > 0 { badge("\(manga.downloadedCount)", .teal, "\(manga.downloadedCount) downloaded") }
            if settings.badgeUnread, manga.unreadCount > 0 { badge("\(manga.unreadCount)", settings.accent.color, "\(manga.unreadCount) unread") }
            if settings.badgeSource { badge(String(SourceManager.shared.name(manga.sourceID).prefix(2)).uppercased(), .gray, SourceManager.shared.name(manga.sourceID)) }
        }
        .clipShape(.rect(cornerRadius: 5))
    }

    private func badge(_ text: String, _ color: Color, _ label: String) -> some View {
        Text(text).font(.caption2.bold().monospacedDigit()).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3).background(color).accessibilityLabel(label)
    }
}

/// A cover with its title, used in the library and in Browse.
struct MangaCard: View {
    let title: String
    let cover: String?
    var layout: LibraryLayout = .compact
    var badges: AnyView?
    var dimmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: cover)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    if layout == .compact {
                        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                            .padding(8).padding(.top, 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                    }
                }
                .overlay(alignment: .topLeading) { badges?.padding(6) }
                .clipShape(.rect(cornerRadius: 10))
                .opacity(dimmed ? 0.45 : 1)
            if layout == .comfortable { Text(title).font(.caption.weight(.medium)).lineLimit(2) }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

struct LibraryOptions: View {
    @Binding var filter: LibraryFilter
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        NavigationStack {
            Form {
                Section("Show only") {
                    Toggle("Unread", isOn: $filter.unread)
                    Toggle("Downloaded", isOn: $filter.downloaded)
                    Toggle("Started", isOn: $filter.started)
                    Toggle("Bookmarked", isOn: $filter.bookmarked)
                    Toggle("Completed", isOn: $filter.completed)
                    Toggle("Tracked on MyAnimeList", isOn: $filter.tracked)
                }
                Section("Sort") {
                    Picker("Sort by", selection: $settings.librarySort) { ForEach(LibrarySort.allCases, id: \.self) { Text($0.label) } }
                    Picker("Order", selection: $settings.librarySortAscending) { Text("Ascending").tag(true); Text("Descending").tag(false) }.pickerStyle(.segmented)
                }
                LibraryDisplayOptions()
            }
            .navigationTitle("Library view")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct LibraryDisplayOptions: View {
    @ObservedObject private var settings = AppSettings.shared
    var body: some View {
        Section("Display") {
            Picker("Layout", selection: $settings.libraryLayout) { ForEach(LibraryLayout.allCases, id: \.self) { Text($0.label) } }
            Stepper("\(settings.libraryColumns) columns", value: $settings.libraryColumns, in: 2...6)
            Toggle("Unread badge", isOn: $settings.badgeUnread)
            Toggle("Downloaded badge", isOn: $settings.badgeDownloaded)
            Toggle("Source badge", isOn: $settings.badgeSource)
        }
    }
}
