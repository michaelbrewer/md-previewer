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
    private var waitingForMermaid = false
    private var currentFileURL: URL?
    private var history: [URL] = []
    private var currentLocalLinks: [String: URL] = [:]
    private var pendingFragment: String?

    override func loadView() {
        preferredContentSize = CGSize(width: 980, height: 820)
        let config = WKWebViewConfiguration()
        let proxy = WeakScriptMessageHandler(self)
        config.userContentController.add(proxy, name: "mdReady")
        config.userContentController.add(proxy, name: "mdCopy")
        config.userContentController.add(proxy, name: "mdBack")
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
        completionHandler handler: (((any Error)?) -> Void)?
    ) {
        // Complete any superseded request and cancel stale timeout timers on controller reuse.
        finishPreview(error: nil)
        loadGeneration &+= 1
        let currentGen = loadGeneration

        do {
            let markdown = try WebPreviewSupport.readText(from: url)
            let rendered = MarkdownRenderer.render(
                markdown,
                title: url.lastPathComponent,
                baseDirectory: url.deletingLastPathComponent(),
                canGoBack: !history.isEmpty
            )

            // Ensure view & webView are initialized.
            _ = view

            currentFileURL = url
            currentLocalLinks = rendered.localLinks
            pendingFragment = fragment
            pendingHandler = handler
            waitingForMermaid = WebPreviewSupport.load(rendered, into: webView, schemeHandler: imageSchemeHandler)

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
        if let current = currentFileURL {
            history.append(current)
            if history.count > Self.maxHistoryDepth {
                history.removeFirst(history.count - Self.maxHistoryDepth)
            }
        }
        loadDocument(at: targetURL, fragment: fragment, completionHandler: nil)
    }

    private func navigateBack() {
        guard let previousURL = history.popLast() else { return }
        loadDocument(at: previousURL, fragment: nil, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !waitingForMermaid {
            scrollToPendingFragmentIfNeeded()
            finishPreview(error: nil)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finishPreview(error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finishPreview(error: error)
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

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
