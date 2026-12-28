import SwiftData
import SwiftUI

struct MangaDetailView: View {
    @Bindable var manga: Manga
    @ObservedObject private var settings = AppSettings.shared
    @State private var loading = false
    @State private var errorText: String?
    @State private var expanded = false
    @State private var sheet: Sheet?
    @State private var selection: Set<String>?
    @State private var chapters: [Chapter] = []

    private enum Sheet: String, Identifiable { case categories, tracking, options; var id: String { rawValue } }

    private func visibleChapters() -> [Chapter] {
        let list = manga.chapters.filter {
            (!manga.onlyUnread || !$0.read) && (!manga.onlyBookmarked || $0.bookmarked) && (!(manga.onlyDownloaded || settings.downloadedOnly) || $0.downloaded)
        }
        // Sources list the newest first, so a small sourceOrder means a recent chapter.
        let newestFirst = list.sorted { a, b in
            if manga.sortByNumber, a.number != b.number { return a.number > b.number }
            return a.sourceOrder < b.sourceOrder
        }
        return manga.sortAscending ? newestFirst.reversed() : newestFirst
    }

    /// Explains a list that does not start at the beginning.
    private var missingNote: String? {
        guard manga.sourceID != LocalSource.id, !chapters.isEmpty, let first = manga.chapters.map(\.number).filter({ $0 > 0 }).min(), first >= 2 else { return nil }
        return "\(SourceManager.shared.name(manga.sourceID)) does not have the chapters before \(first.chapterText). Publishers often have them removed."
    }

    /// Everything that changes which chapters are visible.
    private var listKey: [AnyHashable] {
        [manga.totalCount, manga.unreadCount, manga.bookmarkCount, manga.downloadedCount, manga.onlyUnread, manga.onlyBookmarked,
         manga.onlyDownloaded, manga.sortByNumber, manga.sortAscending, settings.downloadedOnly, manga.lastCheckedAt]
    }

    var body: some View {
        List {
            header.listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
            actions.listRowSeparator(.hidden).listRowBackground(Color.clear)
            about.listRowSeparator(.hidden).listRowBackground(Color.clear)
            Section {
                ForEach(chapters) { chapterRow($0) }
                if chapters.isEmpty, !loading {
                    Text(manga.totalCount == 0 ? "This source has no readable chapters for this series. Try searching for it on another source." : "No chapters match your filters.")
                        .foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
                if let missingNote { Text(missingNote).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear) }
            } header: {
                HStack {
                    Text("\(chapters.count) chapter\(chapters.count == 1 ? "" : "s")").font(.headline).foregroundStyle(.primary)
                    if loading { ProgressView().padding(.leading, 4) }
                    Spacer()
                    Button("Filter and sort", systemImage: "line.3.horizontal.decrease") { sheet = .options }.labelStyle(.iconOnly)
                }
                .textCase(nil)
            }
        }
        .listStyle(.plain)
        .screenBackground()
        .safeAreaInset(edge: .bottom) { bottomBar }
        .refreshable { await load() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(item: $sheet) { which in
            switch which {
            case .categories: CategoryPicker(manga: manga).presentationDetents([.medium, .large])
            case .tracking: TrackingSheet(manga: manga).presentationDetents([.large])
            case .options: options.presentationDetents([.medium])
            }
        }
        .errorAlert($errorText)
        .onChange(of: listKey, initial: true) { chapters = visibleChapters() }
        .task {
            let old = manga.lastCheckedAt.map { $0.timeIntervalSinceNow < -3600 } ?? true
            if old { await load() }
            if manga.tracking != nil, MALClient.shared.isLoggedIn { try? await Tracker.shared.pull(manga) }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        // Runs apart from the screen, so leaving early does not show a false error.
        do { _ = try await Task { try await Library.refresh(manga) }.value } catch { errorText = error.localizedDescription }
    }

    // MARK: Top of the screen

    private var header: some View {
        HStack(alignment: .bottom, spacing: 16) {
            CoverImage(url: manga.coverURL).frame(width: 116, height: 174).clipShape(.rect(cornerRadius: 10)).shadow(radius: 6)
            VStack(alignment: .leading, spacing: 6) {
                Text(manga.title).font(.title3.bold()).lineLimit(4).textSelection(.enabled)
                if !manga.author.isEmpty { Label(manga.author, systemImage: "person").lineLimit(1) }
                if !manga.artist.isEmpty, manga.artist != manga.author { Label(manga.artist, systemImage: "paintbrush").lineLimit(1) }
                Label("\(manga.status.label) · \(SourceManager.shared.name(manga.sourceID))", systemImage: manga.status == .completed ? "checkmark.circle" : "clock").lineLimit(1)
            }
            .font(.subheadline)
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background {
            CoverImage(url: manga.coverURL).blur(radius: 24).opacity(0.35)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                .clipped()
        }
    }

    private var actions: some View {
        HStack {
            action(manga.inLibrary ? "In Library" : "Add to Library", manga.inLibrary ? "heart.fill" : "heart", on: manga.inLibrary) {
                if manga.inLibrary || !Store.categories().isEmpty { sheet = .categories } else { Library.add(manga, to: []) }
            }
            action(manga.tracking == nil ? "Tracking" : "Tracked", manga.tracking == nil ? "arrow.triangle.2.circlepath" : "checkmark", on: manga.tracking != nil) { sheet = .tracking }
            action("Website", "globe", on: false) { Router.shared.open(manga.webURL) }.disabled(manga.webURL == nil)
        }
    }

    private func action(_ title: String, _ icon: String, on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(on ? settings.accent.color : .secondary)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(title)
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !manga.synopsis.isEmpty {
                Text(manga.synopsis).font(.subheadline).foregroundStyle(.secondary).lineLimit(expanded ? nil : 3)
                    .contentShape(.rect)
                    .onTapGesture { withAnimation { expanded.toggle() } }
                    .accessibilityAddTraits(.isButton)
            }
            if !manga.genres.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(manga.genres, id: \.self) { Text($0).font(.caption).padding(.horizontal, 10).padding(.vertical, 5).background(Color(.secondarySystemFill), in: .capsule) } }
                }
            }
        }
    }

    // MARK: Chapters

    private func chapterRow(_ chapter: Chapter) -> some View {
        HStack(spacing: 10) {
            if let selection { Image(systemName: selection.contains(chapter.key) ? "checkmark.circle.fill" : "circle").foregroundStyle(settings.accent.color) }
            Button {
                if selection != nil { toggle(chapter) } else { Router.shared.read(chapter) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        if chapter.bookmarked { Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(settings.accent.color).accessibilityLabel("Bookmarked") }
                        Text(chapter.name).lineLimit(1)
                    }
                    Text(subtitle(chapter)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .opacity(chapter.read ? 0.45 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("chapterRow")
            if selection == nil, manga.sourceID != LocalSource.id { DownloadButton(chapter: chapter) }
        }
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing) {
            Button(chapter.read ? "Unread" : "Read", systemImage: chapter.read ? "circle" : "checkmark") { Library.setRead([chapter], !chapter.read) }.tint(.blue)
            Button("Read up to here", systemImage: "checkmark.circle") { markPrevious(chapter) }.tint(.indigo)
        }
        .swipeActions(edge: .leading) {
            Button("Bookmark", systemImage: chapter.bookmarked ? "bookmark.slash" : "bookmark") { Library.setBookmarked([chapter], !chapter.bookmarked) }.tint(.orange)
        }
        .contextMenu {
            Button("Select", systemImage: "checkmark.circle") { selection = [chapter.key] }
            Button("Mark this and earlier as read", systemImage: "checkmark") { markPrevious(chapter) }
        }
    }

    private func subtitle(_ c: Chapter) -> String {
        var parts: [String] = []
        if let d = c.dateUpload { parts.append(d.formatted(date: .abbreviated, time: .omitted)) }
        if c.started { parts.append(c.pageCount > 0 ? "Page \(c.lastPage + 1) of \(c.pageCount)" : "\(Int(c.lastFraction * 100))%") }
        if !c.scanlator.isEmpty { parts.append(c.scanlator) }
        return parts.joined(separator: " · ")
    }

    private func toggle(_ chapter: Chapter) {
        if selection?.remove(chapter.key) == nil { selection?.insert(chapter.key) }
    }

    private func markPrevious(_ chapter: Chapter) {
        let earlier = manga.chapters.filter { !$0.read && ($0.key == chapter.key || (chapter.number > 0 ? $0.number <= chapter.number : $0.sourceOrder >= chapter.sourceOrder)) }
        Library.setRead(earlier, true)
    }

    // MARK: Bars

    @ViewBuilder private var bottomBar: some View {
        if let selection {
            let chosen = manga.chapters.filter { selection.contains($0.key) }
            HStack {
                Button("Read", systemImage: "checkmark") { Library.setRead(chosen, true); self.selection = nil }
                Spacer()
                Button("Unread", systemImage: "circle") { Library.setRead(chosen, false); self.selection = nil }
                Spacer()
                Button("Bookmark", systemImage: "bookmark") { Library.setBookmarked(chosen, true); self.selection = nil }
                Spacer()
                Button("Download", systemImage: "arrow.down.circle") { DownloadManager.shared.enqueueOverwrite(chosen.sorted { $0.number < $1.number }); self.selection = nil }
                Spacer()
                Button("Delete download", systemImage: "trash") { DownloadManager.shared.delete(chosen); self.selection = nil }
            }
            .labelStyle(.iconOnly).font(.title3).disabled(chosen.isEmpty)
            .padding().background(.regularMaterial)
        } else if let next = Library.resumeChapter(manga) {
            HStack {
                Spacer()
                Button { Router.shared.read(next) } label: {
                    Label(manga.readCount > 0 || next.started ? "Resume" : "Start", systemImage: "play.fill").font(.headline).padding(.horizontal, 8).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).shadow(radius: 4)
                .accessibilityIdentifier("resumeButton")
            }
            .padding(.horizontal).padding(.bottom, 8)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let selection {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.selection = nil } }
            ToolbarItem(placement: .primaryAction) {
                Button("All") { self.selection = Set(chapters.map(\.key)) }.disabled(selection.count == chapters.count)
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                if let link = manga.webURL.flatMap(URL.init) { ShareLink(item: link, subject: Text(manga.title)) }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis.circle") {
                    Menu("Download", systemImage: "arrow.down.circle") {
                        Button("Next 5 unread") { download(5) }
                        Button("Next 10 unread") { download(10) }
                        Button("All unread") { download(nil) }
                    }
                    Button("Refresh Chapters", systemImage: "arrow.clockwise") { Task { await load() } }.disabled(loading)
                    Button("Select chapters", systemImage: "checkmark.circle") { selection = [] }
                    if manga.inLibrary {
                        Button("Remove from library", systemImage: "heart.slash", role: .destructive) { Library.remove(manga) }
                    }
                }
            }
        }
    }

    private func download(_ count: Int?) {
        var list = Library.readingOrder(manga).filter { !$0.read && !$0.downloaded }
        // The reading order leaves out website chapters. Pass them on, so the app can explain why nothing downloads.
        if list.isEmpty { list = manga.chapters.filter { $0.externalURL != nil } }
        DownloadManager.shared.enqueueOverwrite(Array(list.prefix(count ?? list.count)))
    }

    private var options: some View {
        NavigationStack {
            Form {
                Section("Show only") {
                    Toggle("Unread", isOn: $manga.onlyUnread)
                    Toggle("Bookmarked", isOn: $manga.onlyBookmarked)
                    Toggle("Downloaded", isOn: $manga.onlyDownloaded)
                }
                Section("Sort") {
                    Picker("Sort by", selection: $manga.sortByNumber) { Text("Source order").tag(false); Text("Chapter number").tag(true) }
                    Picker("Order", selection: $manga.sortAscending) { Text("Newest first").tag(false); Text("Oldest first").tag(true) }.pickerStyle(.segmented)
                }
            }
            .navigationTitle("Chapters").navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct CategoryPicker: View {
    let manga: Manga
    @Query(sort: \MangaCategory.order) private var categories: [MangaCategory]
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []

    var body: some View {
        NavigationStack {
            List(categories) { category in
                Button {
                    if chosen.remove(category.name) == nil { chosen.insert(category.name) }
                } label: {
                    HStack {
                        Text(category.name).foregroundStyle(Color.primary)
                        Spacer()
                        if chosen.contains(category.name) { Image(systemName: "checkmark") }
                    }
                }
                .accessibilityAddTraits(chosen.contains(category.name) ? .isSelected : [])
            }
            .navigationTitle(manga.inLibrary ? "Categories" : "Add to Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(manga.inLibrary ? "Save" : "Add") {
                        Library.add(manga, to: categories.filter { chosen.contains($0.name) })
                        dismiss()
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    if manga.inLibrary { Button("Remove from library", role: .destructive) { Library.remove(manga); dismiss() } }
                }
            }
            .onAppear { chosen = Set(manga.categories.map(\.name)) }
        }
    }
}
