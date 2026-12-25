import SwiftData
import SwiftUI

struct UpdatesView: View {
    @Query private var chapters: [Chapter]
    @ObservedObject private var updater = LibraryUpdater.shared

    init() {
        var d = FetchDescriptor<Chapter>(predicate: #Predicate { $0.isUpdate }, sortBy: [SortDescriptor(\.dateFetched, order: .reverse)])
        d.fetchLimit = 300
        _chapters = Query(d)
    }

    var body: some View {
        NavigationStack {
            List {
                if updater.isRunning { ProgressView(value: updater.progress) { Text("Checking \(updater.current)").font(.caption).lineLimit(1) } }
                ForEach(groupedByDay(chapters.filter { $0.manga?.inLibrary == true }, \.dateFetched), id: \.day) { group in
                    Section(group.day.dayTitle) { ForEach(group.items) { UpdateRow(chapter: $0) } }
                }
            }
            .listStyle(.plain)
            .overlay {
                if chapters.isEmpty, !updater.isRunning {
                    ContentUnavailableView("No new chapters", systemImage: "bell", description: Text("Pull down to check your library. New chapters will appear here."))
                }
            }
            .refreshable { await Task { await LibraryUpdater.shared.run() }.value }
            .screenBackground()
            .navigationTitle("Updates")
            .navigationDestination(for: Manga.self) { MangaDetailView(manga: $0) }
        }
    }
}

private struct UpdateRow: View {
    let chapter: Chapter

    var body: some View {
        if let manga = chapter.manga {
            HStack(spacing: 12) {
                NavigationLink(value: manga) { CoverImage(url: manga.coverURL, width: 150).frame(width: 44, height: 62).clipShape(.rect(cornerRadius: 6)) }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel("Open \(manga.title)")
                Button { Router.shared.read(chapter) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(manga.title).font(.body.weight(.medium)).lineLimit(1)
                        Text(chapter.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .opacity(chapter.read ? 0.45 : 1)
                }
                .buttonStyle(.plain)
                DownloadButton(chapter: chapter)
            }
            .listRowBackground(Color.clear)
            .swipeActions {
                Button(chapter.read ? "Unread" : "Read", systemImage: chapter.read ? "circle" : "checkmark") { Library.setRead([chapter], !chapter.read) }.tint(.blue)
            }
        }
    }
}

struct DownloadButton: View {
    let chapter: Chapter
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        if chapter.externalURL != nil {
            Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary).accessibilityLabel("Opens on the publisher's website")
        } else if chapter.downloaded {
            Menu {
                Button("Delete download", systemImage: "trash", role: .destructive) { downloads.delete([chapter]) }
            } label: { Image(systemName: "checkmark.circle.fill").font(.title3) }
            .accessibilityLabel("Downloaded")
        } else if downloads.currentKey == chapter.key {
            Button { downloads.cancel([chapter.key]) } label: { ProgressView(value: downloads.progress).progressViewStyle(.circular) }
                .buttonStyle(.borderless).accessibilityLabel("Cancel download")
        } else if downloads.queued.contains(chapter.key) {
            Button { downloads.cancel([chapter.key]) } label: { Image(systemName: "clock").font(.title3) }
                .buttonStyle(.borderless).accessibilityLabel("Waiting to download. Tap to cancel.")
        } else {
            Button { downloads.add([chapter]) } label: { Image(systemName: "arrow.down.circle").font(.title3) }
                .buttonStyle(.borderless).accessibilityLabel("Download")
        }
    }
}

struct HistoryView: View {
    @Query(sort: \HistoryItem.readAt, order: .reverse) private var items: [HistoryItem]
    @State private var confirmClear = false
    @State private var search = ""

    /// Only the latest chapter of each series.
    private var latest: [HistoryItem] {
        var seen = Set<String>()
        return items.filter { item in
            guard let manga = item.chapter?.manga, search.isEmpty || manga.title.localizedCaseInsensitiveContains(search) else { return false }
            return seen.insert(manga.key).inserted
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(groupedByDay(latest, \.readAt), id: \.day) { group in
                    Section(group.day.dayTitle) { ForEach(group.items) { row($0) } }
                }
            }
            .listStyle(.plain)
            .overlay {
                if items.isEmpty { ContentUnavailableView("Nothing read yet", systemImage: "clock", description: Text("Series you read will appear here.")) }
            }
            .searchable(text: $search, prompt: "Search history")
            .screenBackground()
            .navigationTitle("History")
            .navigationDestination(for: Manga.self) { MangaDetailView(manga: $0) }
            .toolbar { Button("Clear history", systemImage: "trash") { confirmClear = true }.disabled(items.isEmpty) }
            .confirmationDialog("Clear all history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear all history", role: .destructive) { remove(items) }
            } message: { Text("Chapters stay marked as read.") }
        }
    }

    private func remove(_ list: [HistoryItem]) {
        for item in list {
            item.chapter?.history = nil
            Store.context.delete(item)
        }
        Store.save()
    }

    @ViewBuilder private func row(_ item: HistoryItem) -> some View {
        if let chapter = item.chapter, let manga = chapter.manga {
            HStack(spacing: 12) {
                NavigationLink(value: manga) { CoverImage(url: manga.coverURL, width: 150).frame(width: 48, height: 68).clipShape(.rect(cornerRadius: 6)) }
                    .buttonStyle(.plain).fixedSize().accessibilityLabel("Open \(manga.title)")
                VStack(alignment: .leading, spacing: 3) {
                    Text(manga.title).font(.body.weight(.medium)).lineLimit(2)
                    Text("\(chapter.name) · \(item.readAt.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Resume", systemImage: "play.fill") { if let next = Library.resumeChapter(manga) { Router.shared.read(next) } }
                    .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
            }
            .listRowBackground(Color.clear)
            .swipeActions {
                Button("Remove", systemImage: "trash", role: .destructive) { remove(items.filter { $0.chapter?.manga?.key == manga.key }) }
            }
        }
    }
}
