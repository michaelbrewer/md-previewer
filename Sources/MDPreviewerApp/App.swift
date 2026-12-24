import AppKit
import MarkdownCore
import SwiftUI
import WebKit

@main
struct MDPreviewerApp: App {
    var body: some Scene {
        WindowGroup("MD Previewer") {
            ContentView()
                .frame(minWidth: 720, minHeight: 580)
        }
        .defaultSize(width: 860, height: 700)
    }
}

private struct ContentView: View {
    private let rendered = MarkdownRenderer.render(Self.sampleMarkdown, title: "MD Previewer")

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MD Previewer Quick Look Extension")
                        .font(.headline)
                    Text("Enable under System Settings → General → Login Items & Extensions → Quick Look, then press Space on any .md file in Finder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Extensions Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)

            Divider()

            HTMLPreviewView(rendered: rendered)
        }
    }

    private static let sampleMarkdown = """
    ---
    title: MD Previewer
    status: Ready
    ---

    # Markdown Quick Look Preview

    Press <kbd>Space</kbd> on any `.md` or `.markdown` file in Finder to see formatted previews like this.

    > [!TIP]
    > Dark mode, light mode, **Mermaid diagrams**, **syntax highlighting**, and **code Copy buttons** all work offline.

    ## Features Included

    - [x] GitHub Flavored Markdown (tables, checklists, strikethrough, callouts)
      - [x] Nested checklists with completed styling
    - [x] Collapsible Table of Contents & clickable `#heading` anchors
    - [x] Hover **Copy** button on code blocks
    - [x] Offline **Mermaid** diagrams & Highlight.js (`tf`, `bash`, `java`, `swift`, `ts`, `python`, `sql`, `yaml`, `json`, etc.)

    <details>
    <summary>Safe GitHub README HTML works too</summary>
    Collapsible sections, <kbd>⌘C</kbd> shortcuts, and line breaks<br>render cleanly while untrusted HTML stays escaped.
    </details>

    ## Code Examples

    ```tf
    resource "aws_s3_bucket" "docs" {
      bucket        = "my-markdown-docs-${var.env}"
      force_destroy = false
    }
    ```

    ```bash
    swift test && ./scripts/build.sh --install
    ```

    ## Architecture

    ```mermaid
    flowchart LR
      MD[Markdown file] --> QL[MDQuickLook.appex]
      QL --> HTML[cmark-gfm + Highlight.js]
      HTML --> SVG[Offline Mermaid SVG]
    ```
    """
}

private struct HTMLPreviewView: NSViewRepresentable {
    let rendered: RenderedMarkdown

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakMessageProxy(context.coordinator), name: "mdCopy")
        let schemeHandler = WebPreviewSupport.makeImageSchemeHandler(for: config)
        context.coordinator.imageSchemeHandler = schemeHandler
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        WebPreviewSupport.load(rendered, into: webView, schemeHandler: schemeHandler)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var imageSchemeHandler: LocalImageSchemeHandler?
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            WebPreviewSupport.handleCopyMessage(message)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            decisionHandler(WebPreviewSupport.navigationPolicy(for: navigationAction))
        }
    }
}

private final class WeakMessageProxy: NSObject, WKScriptMessageHandler {
    private weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
