import Foundation
import WebKit

enum WebImageExtractorError: Error {
    case evaluationFailed
    case noImagesFound
}

@MainActor
final class WKWebImageExtractor {
    static let shared = WKWebImageExtractor()
    private init() {}

    func extractImageURLs(from webView: WKWebView) async throws -> [URL] {
        let js = """
        (() => {
            const imgs = Array.from(document.querySelectorAll('img'));
            const urls = [];
            const seen = new Set();
            for (const img of imgs) {
                const raw = img.currentSrc || img.getAttribute('data-src') || img.getAttribute('data-lazy-src') || img.src || '';
                if (!raw || raw.startsWith('data:')) continue;
                let abs = raw;
                try { abs = new URL(raw, document.baseURI).href; } catch (_) {}
                const w = img.naturalWidth || img.width || 0;
                const h = img.naturalHeight || img.height || 0;
                if ((w > 0 && w < 120) || (h > 0 && h < 120)) continue;
                if (!seen.has(abs)) {
                    seen.add(abs);
                    urls.push(abs);
                }
            }
            return urls;
        })();
        """

        let result: Any = try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(js) { value, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else if let value = value {
                    continuation.resume(returning: value)
                } else {
                    continuation.resume(throwing: WebImageExtractorError.evaluationFailed)
                }
            }
        }

        guard let rawList = result as? [String] else {
            throw WebImageExtractorError.evaluationFailed
        }

        let urls = rawList.compactMap { URL(string: $0) }
        guard !urls.isEmpty else {
            throw WebImageExtractorError.noImagesFound
        }
        return urls
    }
}
