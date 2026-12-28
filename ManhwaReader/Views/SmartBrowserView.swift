import SwiftUI
import SwiftData
import WebKit

/// One browser page: loading, ad blocking, and spotting series pages.
@MainActor
final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    /// Kept while the app runs, so changing tabs does not lose your place.
    static let shared = BrowserModel()

    @Published private(set) var webView: WKWebView?
    @Published private(set) var progress = 0.0
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var url: URL?
    @Published private(set) var series: WebSeries?
    @Published var errorText: String?
    /// True while you scroll down, so the page can fill the screen.
    @Published private(set) var barsHidden = false

    /// Chapter pages also lose the website's own menu bars.
    private let forReading: Bool
    init(forReading: Bool = false) { self.forReading = forReading }

    private var turnedAt = 0.0
    private var lastOffset = 0.0

    /// Scrolling down hides the bars. Scrolling up, or reaching the top or bottom, brings them back.
    private func scrolled(_ scroll: UIScrollView) {
        let y = Double(scroll.contentOffset.y + scroll.adjustedContentInset.top)
        let end = Double(scroll.contentSize.height - scroll.bounds.height)
        guard scroll.isDragging || scroll.isDecelerating else { lastOffset = y; turnedAt = y; return }
        if forReading {
            restoring?.cancel()
            wanted = nil
            scheduleMeasure()
        }
        // Remember where the finger last changed direction.
        if (y > lastOffset) == barsHidden { turnedAt = y }
        lastOffset = y
        if y < 20 || (forReading && end > 0 && y > end - 40) { showBars() }
        else if !barsHidden, y - turnedAt > 40 { withAnimation(.easeOut(duration: 0.2)) { barsHidden = true }; turnedAt = y }
        else if barsHidden, turnedAt - y > 120 { showBars() }
    }

    func showBars() {
        turnedAt = lastOffset
        if barsHidden { withAnimation(.easeOut(duration: 0.2)) { barsHidden = false } }
    }

    // MARK: Remembering your place in a chapter

    /// Called while you scroll, with the place you reached.
    var onPosition: ((WebPosition) -> Void)?
    private var wanted: (page: Int, fraction: Double, counted: Bool)?
    private var restoring: Task<Void, Never>?
    private var measuring: Task<Void, Never>?
    /// True after you tapped a link to another page, so that page does not change the saved place.
    private var leftChapter = false
    private var chapterItem: WKBackForwardListItem?

    /// Opens a chapter and goes back to the saved place.
    func open(_ url: URL, page: Int, fraction: Double, counted: Bool) {
        restoring?.cancel()
        measuring?.cancel()
        measuring = nil
        leftChapter = false
        wanted = (page, fraction, counted)
        load(url)
    }

    private func scheduleMeasure() {
        guard measuring == nil else { return }
        measuring = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            measuring = nil
            await measure()
        }
    }

    /// Also called when the chapter closes, so the last moment is not lost.
    func measure() async {
        // Nothing to save before the page has gone back to the old place.
        guard let webView, !leftChapter, wanted == nil, let save = onPosition else { return }
        // `save` belongs to the chapter that was open when measuring began.
        if let position = await WebPosition.measure(webView) { save(position) }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard forReading else { return }
        if leftChapter {
            // Going back to the chapter counts as reading it again.
            if webView.backForwardList.currentItem === chapterItem { leftChapter = false }
            return
        }
        chapterItem = webView.backForwardList.currentItem
        restoring?.cancel()
        guard let wanted, wanted.page > 0 || wanted.fraction > 0 else { return }
        restoring = Task {
            var settled = 0
            // Pictures above your place may still load and push it down, so set it a few times. Touching the page stops this.
            for _ in 0..<50 where settled < 8 {
                try? await Task.sleep(for: .seconds(0.4))
                guard !Task.isCancelled else { return }
                if await WebPosition.restore(webView, page: wanted.page, fraction: wanted.fraction, counted: wanted.counted) { settled += 1 }
            }
            self.wanted = nil
        }
    }

    private var watchers: [NSKeyValueObservation] = []
    private var detection: Task<Void, Never>?

    /// Accepts a web address, or searches for anything else.
    func go(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let looksLikeAddress = !text.contains(" ") && text.contains(".")
        var search = URLComponents(string: "https://duckduckgo.com/")!
        search.queryItems = [URLQueryItem(name: "q", value: text)]
        let address = text.lowercased().hasPrefix("http") ? text : (looksLikeAddress ? "https://" + text : search.url!.absoluteString)
        guard let url = try? HTTP.url(address) else { errorText = "This is not a valid web address."; return }
        load(url)
    }

    func load(_ url: URL) {
        errorText = nil
        showBars()
        Task {
            let view = await prepared()
            view.load(URLRequest(url: url))
        }
    }

    private func prepared() async -> WKWebView {
        if let webView { return webView }
        let configuration = await AdBlocker.configuration()
        if let webView { return webView }
        if forReading { configuration.userContentController.addUserScript(AdBlocker.hideSiteBars) }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.accessibilityIdentifier = "browserPage"
        watchers = [
            view.observe(\.estimatedProgress) { [weak self] v, _ in MainActor.assumeIsolated { self?.progress = v.estimatedProgress } },
            view.observe(\.isLoading) { [weak self] v, _ in MainActor.assumeIsolated { self?.loadingChanged(v.isLoading) } },
            view.observe(\.canGoBack) { [weak self] v, _ in MainActor.assumeIsolated { self?.canGoBack = v.canGoBack } },
            view.observe(\.canGoForward) { [weak self] v, _ in MainActor.assumeIsolated { self?.canGoForward = v.canGoForward } },
            // Also catches sites that change the address without loading a new page.
            view.observe(\.url) { [weak self] v, _ in MainActor.assumeIsolated { self?.url = v.url; self?.showBars(); if self?.forReading == false { self?.detect() } } },
            view.scrollView.observe(\.contentOffset) { [weak self] v, _ in MainActor.assumeIsolated { self?.scrolled(v) } },
        ]
        webView = view
        return view
    }

    private func loadingChanged(_ loading: Bool) {
        isLoading = loading
        // A slow page may finish after the first search gave up, so look again.
        if !loading, !forReading, series == nil { detect() }
    }

    /// Looks a few times, because many sites fill in their chapter list late.
    private func detect() {
        detection?.cancel()
        series = nil
        // Search results link to many series, so they are never a series themselves.
        guard webView?.url?.host?.hasSuffix("duckduckgo.com") != true else { return }
        detection = Task {
            for wait in [1.0, 1.5, 2.5, 4.0] {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let webView else { return }
                if let found = try? await SmartWebExtractor.series(in: webView), !Task.isCancelled, found.chapters.count >= 3 { series = found }
            }
        }
    }

    /// WEBTOON series use WEBTOON's own feed, which is more exact than reading the page.
    var webtoonLink: String? {
        guard let url, url.host?.hasSuffix("webtoons.com") == true, url.query?.contains("title_no=") == true else { return nil }
        return url.absoluteString
    }

    func addToLibrary() async throws -> Manga {
        let manga = try await saveSeries()
        Library.add(manga, to: manga.categories)
        if manga.sourceID.hasPrefix(WebSource.prefix) { try? Websites.add(String(manga.sourceID.dropFirst(WebSource.prefix.count))) }
        return manga
    }

    /// Saves the series on screen with its chapters, without adding it to the library yet.
    func saveSeries() async throws -> Manga {
        if let webtoonLink {
            guard let item = try await SourceManager.shared.source("webtoon").search(webtoonLink, page: 1).items.first else { throw AppError("This WEBTOON series was not found.") }
            let manga = Library.manga(for: item, sourceID: "webtoon")
            try await Library.refresh(manga, details: false)
            return manga
        }
        guard let webView else { throw AppError("Open a series page first.") }
        let found = try await SmartWebExtractor.series(in: webView)
        guard !found.chapters.isEmpty else { throw AppError("No chapters were found on this page.") }
        return Library.save(found)
    }

    // MARK: Popups and ads

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, ["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") else { return .cancel }
        if AdBlocker.isAd(url) { return .cancel }
        if forReading, action.targetFrame?.isMainFrame == true, action.navigationType == .linkActivated || action.navigationType == .formSubmitted,
           url.absoluteString.components(separatedBy: "#")[0] != webView.url?.absoluteString.components(separatedBy: "#")[0] { leftChapter = true }
        return .allow
    }

    /// Pages may not open new windows. A tapped link to the same site opens in this one instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.navigationType == .linkActivated, let url = action.request.url, url.host == webView.url?.host || webView.url?.host?.hasSuffix("duckduckgo.com") == true { webView.load(action.request) }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        // Cancelled and blocked pages are not problems.
        if code != NSURLErrorCancelled, code != 102, code != 104 { errorText = error.localizedDescription }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}

struct WebPage: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// The Web section of Browse.
struct SmartBrowserView: View {
    @ObservedObject private var model = BrowserModel.shared
    @Query(filter: #Predicate<Manga> { $0.inLibrary }) private var library: [Manga]
    @State private var address = ""
    @State private var adding = false
    @State private var added: Manga?
    @State private var opened: Manga?
    @FocusState private var typing: Bool

    private var existing: Manga? {
        guard let series = model.series, model.webtoonLink == nil else { return nil }
        return library.first { $0.key == Manga.key(series.sourceID, series.url) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.barsHidden { addressBar }
            if model.isLoading, !model.barsHidden { ProgressView(value: model.progress).progressViewStyle(.linear) }
            ZStack(alignment: .bottom) {
                if let webView = model.webView { WebPage(webView: webView).ignoresSafeArea(edges: model.barsHidden ? .all : []) } else { welcome }
                if model.series != nil || model.webtoonLink != nil { addButton }
            }
        }
        .onChange(of: model.url) { _, new in if !typing { address = new?.absoluteString ?? "" } }
        .onAppear { if address.isEmpty { address = model.url?.absoluteString ?? "" } }
        .sheet(item: $added) { CategoryPicker(manga: $0).presentationDetents([.medium, .large]) }
        .navigationDestination(item: $opened) { MangaDetailView(manga: $0) }
        .errorAlert($model.errorText)
    }

    private var addressBar: some View {
        HStack(spacing: 14) {
            Button("Back", systemImage: "chevron.left") { model.webView?.goBack() }.disabled(!model.canGoBack)
            Button("Forward", systemImage: "chevron.right") { model.webView?.goForward() }.disabled(!model.canGoForward)
            TextField("Type a website or search", text: $address)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.webSearch).submitLabel(.go)
                .focused($typing)
                .onSubmit { model.go(address) }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color(.secondarySystemFill), in: .capsule)
                .accessibilityIdentifier("addressBar")
            Button(model.isLoading ? "Stop" : "Reload", systemImage: model.isLoading ? "xmark" : "arrow.clockwise") {
                if model.isLoading { model.webView?.stopLoading() } else { model.webView?.reload() }
            }
            .disabled(model.webView == nil)
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal).padding(.bottom, 8)
    }

    private var welcome: some View {
        ContentUnavailableView("Browse any website", systemImage: "globe", description: Text("Type its address above. When you open a series page, an Add to Library button appears."))
            .frame(maxHeight: .infinity)
    }

    private var addButton: some View {
        Button {
            if let existing { opened = existing; return }
            adding = true
            Task {
                do { added = try await model.addToLibrary() } catch { model.errorText = error.localizedDescription }
                adding = false
            }
        } label: {
            HStack(spacing: 8) {
                if adding { ProgressView().tint(.white) } else { Image(systemName: existing == nil ? "plus" : "checkmark") }
                Text(existing == nil ? "Add to Library" : "In Library")
                if model.webtoonLink == nil, let count = model.series?.chapters.count { Text("\(count) chapters").font(.caption).opacity(0.8) }
            }
            .font(.headline).padding(.horizontal, 10).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).shadow(radius: 6)
        .disabled(adding)
        .padding(.bottom, 16)
        .accessibilityIdentifier("addFromWeb")
    }
}

/// Reads a chapter on its website, with ads blocked and buttons for the next and previous chapter.
struct WebChapterView: View {
    @State var chapter: Chapter
    @StateObject private var model = BrowserModel(forReading: true)
    @Environment(\.dismiss) private var dismiss
    @State private var isDownloadingOffline = false
    @State private var offlineStatus: String?

    private func neighbour(_ step: Int) -> Chapter? {
        guard let manga = chapter.manga else { return nil }
        let order = manga.chapters.sorted { $0.number != $1.number ? $0.number < $1.number : $0.sourceOrder > $1.sourceOrder }
        guard let i = order.firstIndex(where: { $0.key == chapter.key }), order.indices.contains(i + step) else { return nil }
        return order[i + step]
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.barsHidden { topBar }
            if let webView = model.webView { WebPage(webView: webView).ignoresSafeArea(edges: model.barsHidden ? .all : []) } else { Spacer() }
            if !model.barsHidden { bottomBar }
        }
        .statusBarHidden(model.barsHidden)
        .persistentSystemOverlays(model.barsHidden ? .hidden : .automatic)
        .errorAlert($model.errorText)
        .onAppear { open() }
    }

    @ViewBuilder private var topBar: some View {
        HStack {
            Button("Close", systemImage: "xmark") { Task { await model.measure() }; dismiss() }.labelStyle(.iconOnly).accessibilityIdentifier("closeWebChapter")
            VStack {
                Text(chapter.manga?.title ?? "").font(.headline).lineLimit(1)
                Text(chapter.started && chapter.pageCount > 0 ? "\(chapter.name) · Page \(chapter.lastPage + 1) of \(chapter.pageCount)" : chapter.name)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).accessibilityIdentifier("webChapterName")
            }
            .frame(maxWidth: .infinity)
            Button("Save offline", systemImage: isDownloadingOffline ? "arrow.down.circle.dotted" : "arrow.down.circle") {
                Task { await saveOffline() }
            }
            .labelStyle(.iconOnly)
            .disabled(isDownloadingOffline)
            Button("Reload", systemImage: "arrow.clockwise") { model.webView?.reload() }.labelStyle(.iconOnly)
        }
        .padding(.horizontal).padding(.vertical, 8)
        if model.isLoading { ProgressView(value: model.progress).progressViewStyle(.linear) }
    }

    private var bottomBar: some View {
        HStack {
            Button("Previous", systemImage: "chevron.left") { move(-1) }.disabled(neighbour(-1) == nil)
            Spacer()
            Button(chapter.read ? "Read" : "Mark as read", systemImage: chapter.read ? "checkmark.circle.fill" : "circle") { Library.setRead([chapter], !chapter.read) }
            Spacer()
            Button("Next") { move(1) }.disabled(neighbour(1) == nil)
        }
        .padding()
    }

    private func open() {
        Router.shared.onWebsite = chapter
        guard let url = chapter.externalURL.flatMap(URL.init) else { return }
        let current = chapter
        model.onPosition = { position in
            guard !current.read, !AppSettings.shared.incognito else { return }
            current.lastPage = position.page
            current.lastFraction = position.fraction
            current.pageCount = position.count
            Store.save()
        }
        model.open(url, page: chapter.read ? 0 : chapter.lastPage, fraction: chapter.read ? 0 : chapter.lastFraction, counted: chapter.pageCount > 0)
        Library.recordHistory(chapter)
        Store.save()
    }

    private func move(_ step: Int) {
        guard let next = neighbour(step) else { return }
        // Going on to the next chapter means this one is finished.
        if step > 0, !chapter.read, !AppSettings.shared.incognito { Library.setRead([chapter], true) }
        chapter = next
        open()
    }

    private func saveOffline() async {
        guard let webView = model.webView else { return }
        isDownloadingOffline = true
        defer { isDownloadingOffline = false }
        let referer = webView.url ?? chapter.externalURL.flatMap(URL.init)
        let seriesId = chapter.manga?.key ?? "unknown_series"
        let chapterId = chapter.key
        do {
            let urls = try await WKWebImageExtractor.shared.extractImageURLs(from: webView)
            let saved = try await LocalDiskDownloader.shared.downloadChapter(
                seriesId: seriesId,
                chapterId: chapterId,
                imageURLs: urls,
                referer: referer
            ) { done, total in
                Task { @MainActor in
                    offlineStatus = "Saved \(done)/\(total)"
                }
            }
            offlineStatus = "Downloaded \(saved.count) pages"
        } catch {
            model.errorText = error.localizedDescription
        }
    }
}
