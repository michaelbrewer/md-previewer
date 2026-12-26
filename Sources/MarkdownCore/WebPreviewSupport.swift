import AppKit
import Foundation
import WebKit

/// Shared WKWebView script injection, clipboard copy, link policy, and file reading
/// used by both MDPreviewer and MDQuickLook.
@MainActor
public enum WebPreviewSupport {
    private nonisolated static let maxFileBytes = 10 * 1024 * 1024
    private static var cachedScripts: [URL: WKUserScript] = [:]

    /// Registers a weak-proxied `LocalImageSchemeHandler` on `configuration` for `mdlocal://` URLs.
    public static func makeImageSchemeHandler(for configuration: WKWebViewConfiguration) -> LocalImageSchemeHandler {
        let handler = LocalImageSchemeHandler()
        configuration.setURLSchemeHandler(WeakURLSchemeHandler(handler), forURLScheme: LocalImageLoader.scheme)
        return handler
    }

    /// Configures `webView`'s user scripts for Mermaid, Highlight.js, and code-block Copy buttons
    /// (only when needed), updates `schemeHandler.allowedImages`, and loads the rendered HTML.
    /// Returns the started `WKNavigation` and whether Mermaid will signal `mdReady`.
    @discardableResult
    public static func load(
        _ rendered: RenderedMarkdown,
        into webView: WKWebView,
        schemeHandler: LocalImageSchemeHandler? = nil,
        bundle: Bundle = .main,
        generation: UInt64 = 0
    ) -> (navigation: WKNavigation?, waitingForMermaid: Bool) {
        schemeHandler?.allowedImages = rendered.localImages
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()

        var waitingForMermaid = false

        if rendered.hasMermaid, let mermaidScript = loadCachedScript(named: "mermaid.min", bundle: bundle) {
            waitingForMermaid = true
            controller.addUserScript(mermaidScript)
            controller.addUserScript(WKUserScript(
                source: MarkdownRenderer.mermaidInitScript(generation: generation),
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            ))
        }

        if rendered.hasCodeBlocks, let hljsScript = loadCachedScript(named: "highlight.min", bundle: bundle) {
            controller.addUserScript(hljsScript)
            controller.addUserScript(WKUserScript(
                source: MarkdownRenderer.highlightInitScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            ))
        }

        if rendered.hasCopyableCodeBlocks {
            controller.addUserScript(WKUserScript(
                source: MarkdownRenderer.copyCodeScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            ))
        }

        if rendered.hasNavBar {
            controller.addUserScript(WKUserScript(
                source: MarkdownRenderer.navBackScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            ))
        }

        let navigation = webView.loadHTMLString(rendered.html, baseURL: nil)
        return (navigation, waitingForMermaid)
    }

    /// Scrolls `webView` to the element matching `fragment` (safely JSON-encoded).
    public static func scrollToFragment(_ fragment: String, in webView: WKWebView) {
        guard !fragment.isEmpty,
              let encoded = try? JSONEncoder().encode(fragment),
              let literal = String(data: encoded, encoding: .utf8) else {
            return
        }
        webView.evaluateJavaScript(
            "document.getElementById(\(literal))?.scrollIntoView();",
            in: nil,
            in: .defaultClient,
            completionHandler: nil
        )
    }

    /// Handles `mdCopy` messages from the page by writing text to the macOS pasteboard.
    public static func handleCopyMessage(_ message: WKScriptMessage) {
        guard message.name == "mdCopy", let text = message.body as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Navigation policy allowing initial HTML loads and same-document `#anchor` jumps,
    /// routing opaque `mdlink://doc/<token>` clicks to `onOpenLocalMarkdown`,
    /// and opening `http`/`https`/`mailto` links in the user's default macOS app.
    public static func navigationPolicy(
        for navigationAction: WKNavigationAction,
        localLinks: [String: URL] = [:],
        onOpenLocalMarkdown: ((URL, String?) -> Void)? = nil
    ) -> WKNavigationActionPolicy {
        guard navigationAction.navigationType == .linkActivated else {
            return .allow
        }
        guard let url = navigationAction.request.url else {
            return .cancel
        }
        return linkNavigationPolicy(
            for: url,
            localLinks: localLinks,
            onOpenLocalMarkdown: onOpenLocalMarkdown
        )
    }

    static func linkNavigationPolicy(
        for url: URL,
        localLinks: [String: URL] = [:],
        onOpenLocalMarkdown: ((URL, String?) -> Void)? = nil
    ) -> WKNavigationActionPolicy {
        let absolute = url.absoluteString
        let lowerAbsolute = absolute.lowercased()
        // WebKit's bridged NSURL leaves `url.fragment` nil on `about:blank#<slug>`,
        // and macOS 15's NSURL->URL bridge can percent-encode `#` as `%23`.
        for prefix in ["about:blank#", "about:blank%23"] {
            if lowerAbsolute.hasPrefix(prefix) {
                return lowerAbsolute.count > prefix.count ? .allow : .cancel
            }
        }
        let scheme = url.scheme?.lowercased()
        if scheme == LocalImageLoader.linkScheme, url.host == "doc" {
            let token = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if let targetURL = localLinks[token] {
                let rawFragment = url.fragment ?? URLComponents(string: absolute)?.fragment
                let nonEmptyFragment = (rawFragment?.isEmpty == false) ? rawFragment : nil
                onOpenLocalMarkdown?(targetURL, nonEmptyFragment)
            }
            return .cancel
        }
        if scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
        }
        return .cancel
    }

    /// Reads text from `url` (capped at 10 MB to protect Quick Look memory), supporting UTF-8,
    /// UTF-16 BOM, and ISO-Latin-1 legacy files without reading the file twice.
    public nonisolated static func readText(from url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxFileBytes + 1) ?? Data()
        let truncated = data.count > maxFileBytes
        let slice = truncated ? data.prefix(maxFileBytes) : data

        let decoded: String
        let hasUTF16BOM = slice.count >= 2 && (
            (slice[slice.startIndex] == 0xFE && slice[slice.index(after: slice.startIndex)] == 0xFF) ||
            (slice[slice.startIndex] == 0xFF && slice[slice.index(after: slice.startIndex)] == 0xFE)
        )
        if let utf8 = String(data: slice, encoding: .utf8) {
            decoded = utf8
        } else if hasUTF16BOM, let utf16 = String(data: slice, encoding: .utf16) {
            decoded = utf16
        } else if let latin1 = String(data: slice, encoding: .isoLatin1) {
            decoded = latin1
        } else {
            decoded = String(decoding: slice, as: UTF8.self)
        }

        if truncated {
            return decoded + "\n\n---\n\n> [!NOTE]\n> Preview truncated at 10 MB.\n"
        }
        return decoded
    }

    private static func loadCachedScript(named name: String, bundle: Bundle) -> WKUserScript? {
        guard let url = locateAsset(named: name, ext: "js", bundle: bundle) else { return nil }
        if let cached = cachedScripts[url] {
            return cached
        }
        guard let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let script = WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
        cachedScripts[url] = script
        return script
    }

    /// Looks in `bundle`'s Resources first, then falls back to the embedded Quick Look extension's
    /// Resources so the host app doesn't duplicate 3.5 MB of vendor JS on disk.
    private static func locateAsset(named name: String, ext: String, bundle: Bundle) -> URL? {
        if let direct = bundle.url(forResource: name, withExtension: ext) {
            return direct
        }
        let appexResource = bundle.bundleURL
            .appendingPathComponent("Contents/PlugIns/MDQuickLook.appex/Contents/Resources/\(name).\(ext)")
        if FileManager.default.fileExists(atPath: appexResource.path) {
            return appexResource
        }
        return nil
    }
}

/// Weak proxy preventing WKUserContentController -> WKScriptMessageHandler retain cycles.
@MainActor
public final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: (any WKScriptMessageHandler)?

    public init(_ target: any WKScriptMessageHandler) {
        self.target = target
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
