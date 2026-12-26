import Foundation
import WebKit

/// How far you are in a chapter on a website. It only measures where pictures sit on the screen.
struct WebPosition: Decodable {
    /// The picture in the middle of the screen, counted from 0.
    var page: Int
    /// Zero when the page has no pictures to count. Then `fraction` is about the whole web page.
    var count: Int
    var fraction: Double

    /// Comic pages fill at least half the width. Smaller pictures are buttons, icons and ads.
    private static let find = """
    const pages = [...document.images].filter(i => { const r = i.getBoundingClientRect(); return r.width >= innerWidth * 0.5 && r.height >= 100; });
    const length = () => Math.max(document.documentElement.scrollHeight - innerHeight, 1);
    """

    @MainActor
    static func measure(_ webView: WKWebView) async -> WebPosition? {
        let script = find + """
        if (scrollY < 20) return JSON.stringify({ page: 0, count: pages.length, fraction: 0 });
        if (pages.length < 3) return JSON.stringify({ page: 0, count: 0, fraction: Math.min(scrollY / length(), 1) });
        const middle = innerHeight / 2;
        let page = 0;
        pages.forEach((p, i) => { if (p.getBoundingClientRect().top <= middle) page = i; });
        const r = pages[page].getBoundingClientRect();
        return JSON.stringify({ page, count: pages.length, fraction: Math.min(Math.max((middle - r.top) / r.height, 0), 1) });
        """
        guard let text = try? await webView.callAsyncJavaScript(script, contentWorld: .defaultClient) as? String else { return nil }
        return try? JSONDecoder().decode(WebPosition.self, from: Data(text.utf8))
    }

    /// Scrolls to the saved place. Returns false while the website has not loaded that far yet.
    @MainActor
    static func restore(_ webView: WKWebView, page: Int, fraction: Double, counted: Bool) async -> Bool {
        let script = find + """
        if (!counted) { scrollTo(0, fraction * length()); return document.readyState === 'complete'; }
        if (pages.length > page) {
          const r = pages[page].getBoundingClientRect();
          scrollTo(0, scrollY + r.top + fraction * r.height - innerHeight / 2);
          return true;
        }
        // Many websites load the next pictures only when you get near them.
        if (pages.length) scrollTo(0, scrollY + pages[pages.length - 1].getBoundingClientRect().bottom - innerHeight / 2);
        return false;
        """
        let arguments: [String: Any] = ["page": page, "fraction": fraction, "counted": counted]
        return (try? await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: .defaultClient) as? Bool) == true
    }
}
