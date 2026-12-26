import AppKit
import Foundation
import MarkdownCore
import Quartz
import WebKit

@objc(PreviewViewController)
final class PreviewViewController: NSViewController, @preconcurrency QLPreviewingController, WKNavigationDelegate, WKScriptMessageHandler {
    private static let maxHistoryDepth = 50

    private var webView: WKWebView!
    private var imageSchemeHandler: LocalImageSchemeHandler!
    private var pendingHandler: (((any Error)?) -> Void)?
    private var fallbackWorkItem: DispatchWorkItem?
    private var loadGeneration: UInt64 = 0
    private var currentNavigation: WKNavigation?
    private var waitingForMermaid = false
    private var currentFileURL: URL?
    private var history: [URL] = []
    private var currentLocalLinks: [String: URL] = [:]
    private var pendingFragment: String?

    override func loadView() {
        preferredContentSize = CGSize(width: 980, height: 820)
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let proxy = WeakScriptMessageHandler(self)
        config.userContentController.add(proxy, contentWorld: .defaultClient, name: "mdReady")
        config.userContentController.add(proxy, contentWorld: .defaultClient, name: "mdCopy")
        config.userContentController.add(proxy, contentWorld: .defaultClient, name: "mdBack")
        imageSchemeHandler = WebPreviewSupport.makeImageSchemeHandler(for: config)
        webView = WKWebView(frame: NSRect(origin: .zero, size: preferredContentSize), configuration: config)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        view = webView
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping ((any Error)?) -> Void) {
        history.removeAll()
        loadDocument(at: url, fragment: nil, completionHandler: handler)
    }

    private func loadDocument(
        at url: URL,
        fragment: String?,
        pushToHistory: URL? = nil,
        completionHandler handler: (((any Error)?) -> Void)?
    ) {
        // Complete any superseded request and cancel stale timeout timers on controller reuse.
        finishPreview(error: nil)
        loadGeneration &+= 1
        currentNavigation = nil
        let currentGen = loadGeneration

        do {
            let markdown = try WebPreviewSupport.readText(from: url)
            var nextHistory = history
            if let previous = pushToHistory {
                nextHistory.append(previous)
                if nextHistory.count > Self.maxHistoryDepth {
                    nextHistory.removeFirst(nextHistory.count - Self.maxHistoryDepth)
                }
            }
            let rendered = MarkdownRenderer.render(
                markdown,
                title: url.lastPathComponent,
                baseDirectory: url.deletingLastPathComponent(),
                canGoBack: !nextHistory.isEmpty
            )

            // Ensure view & webView are initialized.
            _ = view

            history = nextHistory
            currentFileURL = url
            currentLocalLinks = rendered.localLinks
            pendingFragment = fragment
            pendingHandler = handler
            let loadResult = WebPreviewSupport.load(
                rendered,
                into: webView,
                schemeHandler: imageSchemeHandler,
                generation: currentGen
            )
            currentNavigation = loadResult.navigation
            waitingForMermaid = loadResult.waitingForMermaid

            if handler != nil {
                let workItem = DispatchWorkItem { [weak self] in
                    guard let self, self.loadGeneration == currentGen else { return }
                    self.finishPreview(error: nil)
                }
                fallbackWorkItem = workItem
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: workItem)
            }
        } catch {
            handler?(error)
        }
    }

    private func navigateToLocalMarkdown(_ targetURL: URL, fragment: String?) {
        loadDocument(at: targetURL, fragment: fragment, pushToHistory: currentFileURL, completionHandler: nil)
    }

    private func navigateBack() {
        guard let previousURL = history.popLast() else { return }
        loadDocument(at: previousURL, fragment: nil, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation, navigation === currentNavigation else { return }
        if !waitingForMermaid {
            scrollToPendingFragmentIfNeeded()
            finishPreview(error: nil)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        guard let navigation, navigation === currentNavigation, !isCancelledError(error) else { return }
        finishPreview(error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        guard let navigation, navigation === currentNavigation, !isCancelledError(error) else { return }
        finishPreview(error: error)
    }

    private func isCancelledError(_ error: any Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let policy = WebPreviewSupport.navigationPolicy(
            for: navigationAction,
            localLinks: currentLocalLinks,
            onOpenLocalMarkdown: { [weak self] targetURL, fragment in
                self?.navigateToLocalMarkdown(targetURL, fragment: fragment)
            }
        )
        decisionHandler(policy)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "mdReady":
            guard let gen = message.body as? String, gen == String(loadGeneration) else { return }
            scrollToPendingFragmentIfNeeded()
            finishPreview(error: nil)
        case "mdCopy":
            WebPreviewSupport.handleCopyMessage(message)
        case "mdBack":
            navigateBack()
        default:
            break
        }
    }

    private func scrollToPendingFragmentIfNeeded() {
        guard let fragment = pendingFragment else { return }
        pendingFragment = nil
        WebPreviewSupport.scrollToFragment(fragment, in: webView)
    }

    private func finishPreview(error: (any Error)?) {
        fallbackWorkItem?.cancel()
        fallbackWorkItem = nil
        guard let handler = pendingHandler else { return }
        pendingHandler = nil
        handler(error)
    }
}
