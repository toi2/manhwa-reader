import Foundation

/// A series waiting to be matched with a source, from MyAnimeList or a Mihon backup.
struct ImportCandidate: Identifiable {
    enum State: Equatable { case waiting, working, matched(String), notFound, failed(String) }
    var id: String
    var title: String
    var otherTitles: [String] = []
    var cover: String?
    var category: String?
    var detail: String
    var progress = 0
    var readNumbers: Set<Double> = []
    var bookmarks: Set<Double> = []
    var mal: MALManga?
    var malID: Int?
    /// Set when the exact series is already known.
    var direct: (source: String, id: String)?
    var selected = true
    var state = State.waiting
}

@MainActor
final class Importer: ObservableObject {
    @Published var candidates: [ImportCandidate] = []
    @Published private(set) var isRunning = false
    @Published private(set) var done = 0

    func loadMAL() async throws {
        let linked = Set(Store.library().compactMap { $0.tracking?.malID })
        candidates = try await MALClient.shared.wholeList().map { item in
            let status = MALStatus(rawValue: item.my_list_status?.status ?? "") ?? .reading
            let read = item.my_list_status?.num_chapters_read ?? 0
            let total = item.num_chapters.flatMap { $0 > 0 ? " of \($0)" : nil } ?? ""
            var c = ImportCandidate(id: "mal\(item.id)", title: item.title, otherTitles: item.allTitles, cover: item.main_picture?.medium,
                                    category: status.label, detail: "\(status.label) · \(read)\(total) chapters read", progress: read, mal: item, malID: item.id)
            c.selected = !linked.contains(item.id)
            if linked.contains(item.id) { c.detail += " · already added" }
            return c
        }
    }

    func run() async {
        guard !isRunning else { return }
        isRunning = true
        done = 0
        defer { isRunning = false }
        for index in candidates.indices where candidates[index].selected {
            if Task.isCancelled { return }
            if case .matched = candidates[index].state { continue }
            candidates[index].state = .working
            do { candidates[index].state = try await importOne(candidates[index]) }
            catch is CancellationError { candidates[index].state = .waiting; return }
            catch { candidates[index].state = .failed(error.localizedDescription) }
            done += 1
        }
    }

    /// Imports one series with a match the user picked by hand.
    func use(_ item: SManga, from source: String, for id: String) async {
        guard let index = candidates.firstIndex(where: { $0.id == id }) else { return }
        candidates[index].direct = (source, item.id)
        candidates[index].state = .working
        do { candidates[index].state = try await importOne(candidates[index]) } catch { candidates[index].state = .failed(error.localizedDescription) }
    }

    private func importOne(_ c: ImportCandidate) async throws -> ImportCandidate.State {
        let manga: Manga
        if let direct = c.direct {
            manga = Library.manga(for: SManga(id: direct.id, title: c.title, cover: c.cover), sourceID: direct.source)
        } else {
            guard let match = try await findMatch(c) else { return .notFound }
            manga = Library.manga(for: match.item, sourceID: match.source)
        }
        try await Library.refresh(manga)
        Library.add(manga, to: Array(Set(manga.categories + (c.category.map { [Store.category(named: $0)] } ?? []))))
        if let mal = c.mal { Tracker.shared.link(manga, to: mal) }
        for chapter in manga.chapters {
            if c.readNumbers.contains(chapter.number) || (chapter.number > 0 && chapter.number <= Double(c.progress)) { chapter.read = true }
            if c.bookmarks.contains(chapter.number) { chapter.bookmarked = true }
        }
        manga.recount()
        Store.save()
        return .matched(SourceManager.shared.name(manga.sourceID))
    }

    private func findMatch(_ c: ImportCandidate) async throws -> (source: String, item: SManga)? {
        var best: (score: Double, source: String, item: SManga)?
        var lastError: Error?
        var answered = false
        let queries = Self.unique([c.title] + c.otherTitles.filter { $0.canBeConverted(to: .isoLatin1) }).prefix(3)
        for record in SourceManager.shared.active() {
            let source = try SourceManager.shared.source(record.id)
            for query in queries {
                do {
                    let results = try await source.search(query, page: 1).items
                    answered = true
                    for item in results {
                        let score = Self.score(c, item)
                        if score > (best?.score ?? 0) { best = (score, record.id, item) }
                    }
                } catch {
                    try Task.checkCancellation()
                    lastError = error
                }
                if let best, best.score >= 0.98 { return (best.source, best.item) }
            }
        }
        if let best, best.score >= 0.8 { return (best.source, best.item) }
        if !answered, let lastError { throw lastError }
        return nil
    }

    nonisolated static func score(_ c: ImportCandidate, _ item: SManga) -> Double {
        // A shared MyAnimeList number is proof. Two different numbers mean two different series.
        if let a = c.malID, let b = item.malID { return a == b ? 1 : 0 }
        let mine = unique([c.title] + c.otherTitles), theirs = unique([item.title] + (item.altTitles ?? []))
        return mine.flatMap { a in theirs.map { b in similarity(a, b) } }.max() ?? 0
    }

    nonisolated private static func unique(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// 1 means the same letters and 0 means nothing in common.
    nonisolated static func similarity(_ a: String, _ b: String) -> Double {
        func clean(_ s: String) -> [Character] {
            Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber })
        }
        let x = clean(a), y = clean(b)
        if x.isEmpty || y.isEmpty { return 0 }
        if x == y { return 1 }
        guard x.count > 1, y.count > 1 else { return 0 }
        var pairs: [String: Int] = [:]
        for i in 0..<(x.count - 1) { pairs[String(x[i...(i + 1)]), default: 0] += 1 }
        var shared = 0
        for i in 0..<(y.count - 1) {
            let pair = String(y[i...(i + 1)])
            if let n = pairs[pair], n > 0 { shared += 1; pairs[pair] = n - 1 }
        }
        // Only identical titles may reach a full score.
        return min(0.97, 2 * Double(shared) / Double(x.count + y.count - 2))
    }
}
