import Foundation
import WebKit

/// What was found on a series page.
struct WebSeries: Decodable {
    struct Link: Decodable { var url: String; var name: String; var number: Double }
    var url: String
    var title: String
    var cover: String?
    var synopsis: String?
    /// Highest number first.
    var chapters: [Link]

    var sourceID: String { WebSource.prefix + (URL(string: url)?.host ?? "website") }
    var manga: SManga { SManga(id: url, title: title, cover: cover, synopsis: synopsis, webURL: url) }
    var sourceChapters: [SChapter] {
        chapters.map { SChapter(id: $0.url, name: $0.name, number: $0.number, externalURL: $0.url) }
    }
}

/// Reads the title, cover, description and chapter links from the page you are looking at.
@MainActor
enum SmartWebExtractor {
    static func series(in webView: WKWebView) async throws -> WebSeries {
        // An isolated world, so the page's own scripts cannot interfere.
        let result = try await webView.callAsyncJavaScript(script, contentWorld: .defaultClient)
        guard let text = result as? String else { throw AppError("This page could not be read.") }
        return try JSONDecoder().decode(WebSeries.self, from: Data(text.utf8))
    }

    private static let script = #"""
    const meta = (...names) => {
      for (const n of names) {
        const e = document.querySelector(`meta[property="${n}"], meta[name="${n}"]`);
        if (e && e.content && e.content.trim()) return e.content.trim();
      }
      return null;
    };
    const clean = s => (s || '').replace(/\s+/g, ' ').trim();
    const absolute = u => { try { return new URL(u, location.href).href; } catch { return null; } };

    const heading = document.querySelector('h1');
    const title = clean(meta('og:title') || (heading && heading.innerText) || document.title) || location.hostname;

    let cover = meta('og:image', 'twitter:image');
    if (!cover) {
      let best = 0;
      for (const img of document.images) {
        const area = img.naturalWidth * img.naturalHeight;
        // Covers are taller than they are wide.
        if (img.naturalWidth >= 120 && img.naturalHeight > img.naturalWidth && area > best) { best = area; cover = img.currentSrc || img.src; }
      }
    }

    const pattern = /(?:^|[^a-z])(?:chapter|chap|ch|episode|ep)[\s._-]*(\d+(?:\.\d+)?)/i;
    const here = location.href.split('#')[0];
    const groups = new Map();
    const seen = new Set();
    for (const a of document.querySelectorAll('a[href]')) {
      let link;
      try { link = new URL(a.href); } catch { continue; }
      if (link.hostname !== location.hostname || !/^https?:$/.test(link.protocol)) continue;
      link.hash = '';
      const url = link.href;
      if (url === here || seen.has(url)) continue;
      const text = clean(a.innerText || a.title);
      const path = decodeURIComponent(link.pathname + link.search);
      const match = pattern.exec(text) || pattern.exec(path);
      if (!match) continue;
      seen.add(url);
      const number = parseFloat(match[1]);
      const name = pattern.test(text) ? text.slice(0, 90) : 'Chapter ' + number;
      // Links to one series look alike once numbers and names after the number are removed.
      const at = path.search(pattern);
      const shape = (at >= 0 ? path.slice(0, at) : path).replace(/[0-9a-f]{8,}/gi, '#').replace(/\d+/g, '#');
      if (!groups.has(shape)) groups.set(shape, []);
      groups.get(shape).push({ url, name, number });
    }
    // Side bars link to other series. Prefer links that contain this page's own name, then the biggest group.
    const slug = location.pathname.split('/').filter(Boolean).pop() || '';
    const core = slug.replace(/\.html?$/, '').replace(/\d+/g, '#');
    let chapters = [], top = -1;
    for (const [shape, list] of groups) {
      const score = list.length + (core.length > 3 && shape.includes(core) ? 10000 : 0);
      if (score > top) { top = score; chapters = list; }
    }
    chapters.sort((a, b) => b.number - a.number);
    return JSON.stringify({ url: here, title, cover: cover ? absolute(cover) : null,
                            synopsis: meta('og:description', 'description'), chapters });
    """#
}

/// A website added from the browser. Its chapters open on the website.
struct WebSource: MangaSource {
    static let prefix = "web:"

    func popular(page: Int) async throws -> SResults { SResults(items: [], hasNext: false) }
    func latest(page: Int) async throws -> SResults { SResults(items: [], hasNext: false) }
    func search(_ query: String, page: Int) async throws -> SResults { SResults(items: [], hasNext: false) }
    func details(_ id: String) async throws -> SManga { try await PageLoader.series(at: id).manga }
    func chapters(_ id: String) async throws -> [SChapter] { try await PageLoader.series(at: id).sourceChapters }
    func pages(_ chapterID: String) async throws -> [SPage] { throw AppError("This chapter opens on its website.") }
}

/// Opens a saved series page out of sight to look for new chapters.
@MainActor
final class PageLoader: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var waiting: CheckedContinuation<Void, Error>?
    /// Details and chapters are asked for one after the other, so the page is loaded only once.
    private static var recent: (url: String, at: Date, series: WebSeries)?

    private init(configuration: WKWebViewConfiguration) {
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 874), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    static func series(at address: String) async throws -> WebSeries {
        if let recent, recent.url == address, recent.at.timeIntervalSinceNow > -30 { return recent.series }
        let loader = PageLoader(configuration: await AdBlocker.configuration())
        try await loader.load(try HTTP.url(address))
        var series = try await SmartWebExtractor.series(in: loader.webView)
        // Some sites add their chapter list a moment after the page opens.
        for _ in 0..<4 where series.chapters.isEmpty {
            try await Task.sleep(for: .seconds(1.5))
            series = try await SmartWebExtractor.series(in: loader.webView)
        }
        guard !series.chapters.isEmpty else { throw AppError("No chapters were found. Open the website once in Browse > Web to check that it loads.") }
        recent = (address, .now, series)
        return series
    }

    private func load(_ url: URL) async throws {
        let timeout = Task { [weak self] in
            try await Task.sleep(for: .seconds(30))
            self?.finish(.failure(AppError("The website took too long to answer.")))
        }
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            webView.load(URLRequest(url: url))
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
}

/// Blocks common advertising networks.
@MainActor
enum AdBlocker {
    static let domains = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adservice.google.com", "googletagservices.com", "adnxs.com",
        "amazon-adsystem.com", "taboola.com", "outbrain.com", "criteo.com", "criteo.net", "pubmatic.com", "rubiconproject.com", "openx.net",
        "casalemedia.com", "smartadserver.com", "adform.net", "mgid.com", "revcontent.com", "popads.net", "popcash.net", "propellerads.com",
        "onclickads.net", "onclckds.com", "adsterra.com", "adsterratech.com", "exoclick.com", "exosrv.com", "exdynsrv.com", "juicyads.com",
        "trafficjunky.net", "hilltopads.net", "adcash.com", "clickadu.com", "monetag.com", "ero-advertising.com", "tsyndicate.com",
        "bidvertiser.com", "adskeeper.com", "yllix.com", "pushwoosh.com", "onesignal.com", "disqusads.com", "a-ads.com", "adtng.com",
    ]

    private static var compiled: WKContentRuleList?

    static func rules() throws -> String {
        var list: [[String: Any]] = domains.map {
            let name = $0.replacingOccurrences(of: ".", with: "\\.")
            return ["trigger": ["url-filter": "^https?://([^/]+\\.)?\(name)[:/]"], "action": ["type": "block"]]
        }
        list.append(["trigger": ["url-filter": ".*"], "action": ["type": "css-display-none", "selector": ".adsbygoogle, ins.adsbygoogle, [id^='google_ads_'], [id^='div-gpt-ad']"]])
        return String(decoding: try JSONSerialization.data(withJSONObject: list), as: UTF8.self)
    }

    static func ruleList() async throws -> WKContentRuleList? {
        if let compiled { return compiled }
        compiled = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "ads", encodedContentRuleList: try rules())
        return compiled
    }

    static func configuration() async -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        if let list = try? await ruleList() { configuration.userContentController.add(list) }
        return configuration
    }

    /// Hides a website's own menu bars while you read a chapter. Tall elements stay, because they may hold the comic.
    static let hideSiteBars = WKUserScript(source: #"""
    (() => {
      const bars = 'header, footer, nav, [role="banner"], [role="navigation"], [role="contentinfo"], .viewer_footer, .downapp_area2, #_webToAppCTA';
      const hide = () => document.querySelectorAll(bars).forEach(e => {
        if (e.offsetHeight < 300 && !/cookie|consent/i.test(e.id + ' ' + e.className)) e.style.setProperty('display', 'none', 'important');
      });
      hide();
      addEventListener('load', hide);
      [800, 2000, 4000].forEach(t => setTimeout(hide, t));
    })();
    """#, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)

    static func isAd(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
