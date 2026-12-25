import Foundation

/// Finds the same series on another source, shows what it found, then moves the ones you approve.
@MainActor
final class Migrator: ObservableObject {
    enum State: Equatable { case waiting, working, found, notFound, moved, failed(String) }

    struct Row: Identifiable {
        let manga: Manga
        var id: String { manga.key }
        var match: SManga?
        var chapters = 0
        /// Read chapters that have no partner on the new source.
        var missingRead = 0
        var selected = false
        var state = State.waiting
    }

    @Published var rows: [Row] = []
    @Published private(set) var isRunning = false

    func load(target: String) {
        rows = Store.library().filter { $0.sourceID != target }.map { Row(manga: $0) }
    }

    func findMatches(on target: String) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        for index in rows.indices where rows[index].state != .moved && rows[index].state != .found {
            rows[index].state = .working
            do {
                let source = try SourceManager.shared.source(target)
                let manga = rows[index].manga
                guard let match = Self.best(for: manga, in: try await source.search(manga.title, page: 1).items) else {
                    rows[index].state = .notFound
                    continue
                }
                let numbers = Set(try await source.chapters(match.id).map { $0.number ?? $0.name.chapterNumber ?? 0 })
                rows[index].match = match
                rows[index].chapters = numbers.count
                rows[index].missingRead = Set(manga.chapters.filter(\.read).map(\.number)).subtracting(numbers).count
                // Anything that would lose progress has to be picked by hand.
                rows[index].selected = !numbers.isEmpty && rows[index].missingRead == 0
                rows[index].state = .found
            } catch {
                if Task.isCancelled { rows[index].state = .waiting; return }
                rows[index].state = .failed(error.localizedDescription)
            }
        }
    }

    func moveSelected(to target: String) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        for index in rows.indices where rows[index].selected && rows[index].state == .found {
            guard !Task.isCancelled, let match = rows[index].match else { return }
            rows[index].state = .working
            do {
                _ = try await Library.migrate(rows[index].manga, to: match, sourceID: target)
                rows[index].state = .moved
            } catch { rows[index].state = .failed(error.localizedDescription) }
            rows[index].selected = false
        }
    }

    static func best(for manga: Manga, in results: [SManga]) -> SManga? {
        let wanted = ImportCandidate(id: manga.key, title: manga.title, detail: "", malID: manga.malID ?? manga.tracking?.malID)
        let scored = results.map { (item: $0, score: Importer.score(wanted, $0)) }
        guard let top = scored.max(by: { $0.score < $1.score }), top.score >= 0.85 else { return nil }
        return top.item
    }
}
