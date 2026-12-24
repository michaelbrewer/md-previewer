import Foundation
import Markdown
import UniformTypeIdentifiers

public struct RenderedMarkdown: Sendable {
    public let html: String
    public let hasMermaid: Bool
    public let hasCodeBlocks: Bool
    public let hasCopyableCodeBlocks: Bool
    public let hasNavBar: Bool
    public let localImages: [String: LocalImageAsset]
    public let localLinks: [String: URL]
}

public enum MarkdownRenderer {
    /// JavaScript runner injected via WKUserScript after mermaid.min.js.
    /// Renders `.mermaid` blocks matching light/dark mode and always notifies `mdReady`.
    public static let mermaidInitScript = #"""
    (async () => {
        const notify = (status) => {
            try {
                window.webkit?.messageHandlers?.mdReady?.postMessage(status);
            } catch (_) {}
        };
        try {
            const nodes = Array.from(document.querySelectorAll('pre.mermaid'));
            if (!nodes.length || typeof globalThis.mermaid === 'undefined') {
                return;
            }
            nodes.forEach((el) => {
                el.dataset.mermaidSource = el.textContent || '';
            });
            const media = window.matchMedia('(prefers-color-scheme: dark)');
            const renderAll = async (isDark) => {
                globalThis.mermaid.initialize({
                    startOnLoad: false,
                    securityLevel: 'strict',
                    theme: isDark ? 'dark' : 'default',
                    fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
                    flowchart: { useMaxWidth: true, htmlLabels: true }
                });
                for (let i = 0; i < nodes.length; i++) {
                    const el = nodes[i];
                    const source = el.dataset.mermaidSource || '';
                    try {
                        const { svg } = await globalThis.mermaid.render('mmd-' + i + '-' + Date.now(), source);
                        el.innerHTML = svg;
                    } catch (_) {
                        el.textContent = source;
                        el.classList.add('mermaid-error');
                    }
                }
            };
            await renderAll(media.matches);
            media.addEventListener('change', (e) => { renderAll(e.matches); });
        } finally {
            notify('done');
        }
    })();
    """#

    /// JavaScript runner injected via WKUserScript after highlight.min.js.
    /// Registers Terraform/HCL and Dockerfile grammars, adds common aliases, and highlights labeled code blocks.
    public static let highlightInitScript = #"""
    (() => {
        const hljs = globalThis.hljs;
        if (!hljs) return;

        hljs.registerLanguage('terraform', (h) => {
            const INTERP = {
                className: 'subst',
                begin: '\\$\\{',
                end: '\\}',
                keywords: { literal: 'true false null' }
            };
            const STR = {
                className: 'string',
                begin: '"',
                end: '"',
                contains: [h.BACKSLASH_ESCAPE, INTERP]
            };
            const HEREDOC = {
                className: 'string',
                begin: '<<-?\\s*([A-Za-z_][A-Za-z0-9_]*)',
                end: '^\\s*[A-Za-z_][A-Za-z0-9_]*$',
                contains: [INTERP]
            };
            return {
                name: 'Terraform',
                aliases: ['tf', 'hcl', 'tfvars'],
                keywords: {
                    keyword: 'resource data variable output provider locals module terraform backend lifecycle dynamic provisioner connection moved import removed check assert for in if',
                    literal: 'true false null',
                    type: 'string number bool list set map object tuple any'
                },
                contains: [
                    h.COMMENT('#', '$'),
                    h.COMMENT('//', '$'),
                    h.C_BLOCK_COMMENT_MODE,
                    HEREDOC,
                    STR,
                    h.C_NUMBER_MODE,
                    { className: 'attr', begin: '\\b[A-Za-z_][A-Za-z0-9_-]*(?=\\s*=[^=])' },
                    { className: 'title.function', begin: '\\b[A-Za-z_][A-Za-z0-9_]*(?=\\()' }
                ]
            };
        });

        hljs.registerLanguage('dockerfile', (h) => ({
            name: 'Dockerfile',
            aliases: ['docker'],
            case_insensitive: true,
            keywords: {
                keyword: 'from maintainer run cmd label expose env add copy entrypoint volume user workdir arg onbuild stopsignal healthcheck shell'
            },
            contains: [h.HASH_COMMENT_MODE, h.APOS_STRING_MODE, h.QUOTE_STRING_MODE, h.NUMBER_MODE]
        }));

        const aliases = {
            zsh: 'bash',
            sh: 'bash',
            tsx: 'typescript',
            jsx: 'javascript',
            toml: 'ini',
            env: 'ini',
            yml: 'yaml',
            txt: 'plaintext',
            text: 'plaintext',
            'c#': 'csharp',
            'c++': 'cpp',
            'obj-c': 'objectivec'
        };

        document.querySelectorAll('pre code[class*="language-"]').forEach((el) => {
            const match = el.className.match(/language-([^\s]+)/);
            if (!match) return;
            const raw = match[1].toLowerCase();
            const lang = aliases[raw] || raw;
            if (!hljs.getLanguage(lang)) return;
            el.className = 'language-' + lang;
            hljs.highlightElement(el);
        });
    })();
    """#

    /// Event-delegated copy handler for `.copy-btn` buttons inside `.code-block`.
    /// Routes clipboard writes through Swift (`mdCopy`) because Quick Look `about:blank` blocks `navigator.clipboard`.
    public static let copyCodeScript = #"""
    (() => {
        document.addEventListener('click', (event) => {
            const btn = event.target?.closest?.('button.copy-btn');
            if (!btn) return;
            const code = btn.closest('.code-block')?.querySelector('pre code');
            if (!code) return;
            const text = code.textContent || '';
            try {
                window.webkit?.messageHandlers?.mdCopy?.postMessage(text);
                btn.textContent = 'Copied';
                btn.classList.add('is-copied');
                clearTimeout(btn._copyTimer);
                btn._copyTimer = setTimeout(() => {
                    btn.textContent = 'Copy';
                    btn.classList.remove('is-copied');
                }, 1400);
            } catch (_) {}
        });
    })();
    """#

    /// Handles the in-preview Back button and `⌘[` shortcut when viewing a linked local Markdown file.
    /// Does not intercept Space, Esc, or arrow keys so Finder Quick Look navigation remains native.
    public static let navBackScript = #"""
    (() => {
        const goBack = () => {
            try { window.webkit?.messageHandlers?.mdBack?.postMessage(true); } catch (_) {}
        };
        document.querySelector('button.nav-back')?.addEventListener('click', goBack);
        document.addEventListener('keydown', (e) => {
            if (e.metaKey && !e.shiftKey && !e.altKey && !e.ctrlKey && e.key === '[') {
                e.preventDefault();
                goBack();
            }
        });
    })();
    """#

    /// Renders Markdown into a self-contained HTML document styled for macOS Quick Look.
    /// When `baseDirectory` is provided, readable images inside that directory (no symlink escapes)
    /// are registered in `localImages` (`mdlocal://img/<token>`), and readable relative Markdown links
    /// inside `linkRoot` (defaulting to the user's home folder) are registered in `localLinks` (`mdlink://doc/<token>`).
    public static func render(
        _ markdown: String,
        title: String = "Markdown Preview",
        baseDirectory: URL? = nil,
        linkRoot: URL? = nil,
        canGoBack: Bool = false
    ) -> RenderedMarkdown {
        let strippedBOM = markdown.hasPrefix("\u{FEFF}") ? String(markdown.dropFirst()) : markdown
        let (frontMatter, bodySource) = extractFrontMatter(from: strippedBOM)
        let document = Document(parsing: bodySource)
        var visitor = HTMLVisitor(baseDirectory: baseDirectory, linkRoot: linkRoot)
        var bodyHTML = visitor.visit(document)
        // Auto-close any unclosed allowed HTML tags in LIFO order so malformed HTML cannot break layout.
        bodyHTML += visitor.htmlState.closingTagsForRemaining()

        let frontMatterHTML = frontMatter.map(renderFrontMatter) ?? ""
        let tocHTML = renderTableOfContents(visitor.headings)
        let navBarHTML = canGoBack ? """
        <header class="nav-bar">
        <button class="nav-back" type="button" aria-label="Go back">← Back</button>
        <span class="nav-title">\(escapeHTML(title))</span>
        </header>
        """ : ""

        let fullHTML = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(LocalImageLoader.scheme): data:; style-src 'unsafe-inline'; font-src data:;">
        <title>\(escapeHTML(title))</title>
        <style>
        \(stylesheet)
        </style>
        </head>
        <body\(canGoBack ? " class=\"has-nav-bar\"" : "")>
        \(navBarHTML)<article class="markdown-body">
        \(frontMatterHTML)\(tocHTML)\(bodyHTML)
        </article>
        </body>
        </html>
        """

        return RenderedMarkdown(
            html: fullHTML,
            hasMermaid: visitor.hasMermaid,
            hasCodeBlocks: visitor.hasCodeBlocks,
            hasCopyableCodeBlocks: visitor.hasCopyableCodeBlocks,
            hasNavBar: canGoBack,
            localImages: visitor.localImages,
            localLinks: visitor.localLinks
        )
    }

    // MARK: - Table of Contents & Heading Slugs

    private struct HeadingItem {
        let level: Int
        let text: String
        let id: String
    }

    static func slugify(_ text: String) -> String {
        var slug = ""
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" {
                slug.append(ch)
            } else if ch == " " {
                slug.append("-")
            }
        }
        return slug.isEmpty ? "section" : slug
    }

    private static func renderTableOfContents(_ headings: [HeadingItem]) -> String {
        // Only show collapsible TOC on longer documents with at least 3 headings.
        guard headings.count >= 3 else { return "" }
        let minLevel = headings.map(\.level).min() ?? 1
        let items = headings.map { h in
            let depth = min(max(h.level - minLevel, 0), 3)
            return "<li class=\"toc-d\(depth)\"><a href=\"#\(escapeHTML(h.id))\">\(escapeHTML(h.text))</a></li>"
        }.joined(separator: "\n")

        return """
        <details class="toc">
        <summary>Contents (\(headings.count))</summary>
        <nav aria-label="Table of contents">
        <ul>
        \(items)
        </ul>
        </nav>
        </details>
        """
    }

    // MARK: - Front Matter

    private struct FrontMatterEntry {
        let key: String
        let value: String
    }

    private static func extractFrontMatter(from source: String) -> ([FrontMatterEntry]?, String) {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else { return (nil, source) }

        let afterOpen = normalized.index(normalized.startIndex, offsetBy: 4)
        let rest = normalized[afterOpen...]

        // Find the first closing `---` line (allowing trailing spaces/tabs).
        var searchStart = rest.startIndex
        var closeLineStart: String.Index?
        var bodyStart: String.Index?

        while searchStart < rest.endIndex {
            let lineEnd = rest[searchStart...].firstIndex(of: "\n") ?? rest.endIndex
            let trimmedLine = rest[searchStart..<lineEnd].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            if trimmedLine == "---" {
                closeLineStart = searchStart
                bodyStart = lineEnd < rest.endIndex ? rest.index(after: lineEnd) : rest.endIndex
                break
            }
            if lineEnd == rest.endIndex { break }
            searchStart = rest.index(after: lineEnd)
        }

        guard let closeLineStart, let bodyStart else { return (nil, source) }

        let yamlBlock = String(rest[..<closeLineStart])
        // Every non-empty, non-comment line in front matter must look like YAML (`key: ...` or indented continuation),
        // preventing a horizontal rule + later `---` from being misread as front matter.
        var entries: [FrontMatterEntry] = []
        for rawLine in yamlBlock.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t") || trimmed.hasPrefix("- ") {
                continue
            }
            guard let colon = trimmed.firstIndex(of: ":") else {
                return (nil, source)
            }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
            let val = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { return (nil, source) }
            entries.append(FrontMatterEntry(key: key, value: val))
        }

        guard !entries.isEmpty else { return (nil, source) }
        return (entries, String(normalized[bodyStart...]))
    }

    private static func renderFrontMatter(_ entries: [FrontMatterEntry]) -> String {
        let rows = entries.map { entry in
            "<tr><th>\(escapeHTML(entry.key))</th><td>\(escapeHTML(entry.value))</td></tr>"
        }.joined(separator: "\n")
        return """
        <section class="front-matter">
        <table><tbody>
        \(rows)
        </tbody></table>
        </section>
        """
    }

    // MARK: - Escaping & Safe Canonical GitHub HTML

    static func escapeHTML(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(ch)
            }
        }
        return out
    }

    private struct HTMLTagState {
        enum Tag: String {
            case anchor = "a"
            case details = "details"
            case div = "div"
        }

        private var stack: [Tag] = []

        mutating func open(_ tag: Tag) {
            stack.append(tag)
        }

        mutating func close(_ tag: Tag) -> Bool {
            guard let idx = stack.lastIndex(of: tag) else { return false }
            stack.remove(at: idx)
            return true
        }

        func closingTagsForRemaining() -> String {
            stack.reversed().map { "</\($0.rawValue)>\n" }.joined()
        }
    }

    private struct ParsedTag {
        let name: String
        let attributes: [String: String]
    }

    private static func isHTMLWhitespace(_ ch: Character) -> Bool {
        ch == " " || ch == "\t" || ch == "\n" || ch == "\r" || ch == "\r\n" || ch == "\u{0C}"
    }

    private static func isSafeHTMLID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { b in
            (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(b) ||
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(b) ||
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b) ||
            b == UInt8(ascii: "_") || b == UInt8(ascii: ".") ||
            b == UInt8(ascii: ":") || b == UInt8(ascii: "-")
        }
    }

    /// Parses a strict HTML opening tag with quoted attributes (`name="value"` or `name='value'`).
    /// Rejects nested `<`/`>`, duplicate attributes, unquoted/boolean attributes, or malformed syntax.
    private static func parseOpeningTag(_ trimmed: String) -> ParsedTag? {
        guard trimmed.hasPrefix("<"), trimmed.hasSuffix(">") else { return nil }
        let inner = trimmed.dropFirst().dropLast()
        guard !inner.isEmpty, !inner.contains("<"), !inner.contains(">") else { return nil }

        var i = inner.startIndex
        let end = inner.endIndex

        let nameStart = i
        while i < end, inner[i].isASCII, inner[i].isLetter {
            i = inner.index(after: i)
        }
        guard i > nameStart else { return nil }
        let tagName = inner[nameStart..<i].lowercased()

        var attributes: [String: String] = [:]

        while i < end {
            let wsStart = i
            while i < end, isHTMLWhitespace(inner[i]) {
                i = inner.index(after: i)
            }
            if i == end { break }
            guard i > wsStart else { return nil }

            let attrStart = i
            guard inner[i].isASCII, inner[i].isLetter else { return nil }
            i = inner.index(after: i)
            while i < end, inner[i].isASCII,
                  (inner[i].isLetter || inner[i].isNumber || inner[i] == "-" || inner[i] == "_" || inner[i] == ":") {
                i = inner.index(after: i)
            }
            let attrName = inner[attrStart..<i].lowercased()
            guard attributes[attrName] == nil else { return nil }

            while i < end, isHTMLWhitespace(inner[i]) {
                i = inner.index(after: i)
            }
            guard i < end, inner[i] == "=" else { return nil }
            i = inner.index(after: i)
            while i < end, isHTMLWhitespace(inner[i]) {
                i = inner.index(after: i)
            }
            guard i < end, inner[i] == "\"" || inner[i] == "'" else { return nil }
            let quote = inner[i]
            i = inner.index(after: i)
            let valStart = i
            while i < end, inner[i] != quote {
                i = inner.index(after: i)
            }
            guard i < end else { return nil }
            attributes[attrName] = String(inner[valStart..<i])
            i = inner.index(after: i)
        }

        return ParsedTag(name: tagName, attributes: attributes)
    }

    /// Returns true when `html` contains only one or more empty canonical `<a id="..."></a>` anchors and whitespace.
    private static func isAnchorOnlyHTML(_ html: String) -> Bool {
        var rest = html[...]
        var count = 0
        while true {
            rest = rest.drop(while: isHTMLWhitespace)
            if rest.isEmpty { return count > 0 }
            guard rest.hasPrefix("<a id=\"") else { return false }
            rest = rest.dropFirst("<a id=\"".count)
            guard let closeQuote = rest.firstIndex(of: "\"") else { return false }
            let id = String(rest[..<closeQuote])
            guard isSafeHTMLID(id) else { return false }
            rest = rest[rest.index(after: closeQuote)...]
            guard rest.hasPrefix(">") else { return false }
            rest = rest.dropFirst().drop(while: isHTMLWhitespace)
            guard rest.hasPrefix("</a>") else { return false }
            rest = rest.dropFirst("</a>".count)
            count += 1
        }
    }

    /// Strict canonical tag allowlist for common GitHub README / docs HTML.
    /// Returns `nil` for anything outside the allowlist so the caller escapes it safely.
    private static func canonicalInlineHTML(_ raw: String, state: inout HTMLTagState) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<!--") && trimmed.hasSuffix("-->") {
            return ""
        }
        let lower = trimmed.lowercased()
        switch lower {
        case "<br>", "<br/>", "<br />":
            return "<br>"
        case "<kbd>": return "<kbd>"
        case "</kbd>": return "</kbd>"
        case "<sub>": return "<sub>"
        case "</sub>": return "</sub>"
        case "<sup>": return "<sup>"
        case "</sup>": return "</sup>"
        case "<summary>": return "<summary>"
        case "</summary>": return "</summary>"
        case "<details>":
            state.open(.details)
            return "<details>"
        case "<details open>", "<details open=\"\">", "<details open=\"open\">":
            state.open(.details)
            return "<details open>"
        case "</details>":
            return state.close(.details) ? "</details>" : ""
        case "</a>":
            return state.close(.anchor) ? "</a>" : ""
        case "</div>":
            return state.close(.div) ? "</div>" : ""
        default:
            break
        }

        guard let tag = parseOpeningTag(trimmed) else { return nil }
        switch tag.name {
        case "a":
            guard tag.attributes.count == 1,
                  let id = tag.attributes["id"] ?? tag.attributes["name"],
                  isSafeHTMLID(id) else {
                return nil
            }
            state.open(.anchor)
            return "<a id=\"\(escapeHTML(id))\">"
        case "div":
            let allowedDivAttrs: Set<String> = ["id", "class", "align"]
            guard tag.attributes.keys.allSatisfy({ allowedDivAttrs.contains($0) }) else {
                return nil
            }
            var out = "<div"
            if let id = tag.attributes["id"] {
                guard isSafeHTMLID(id) else { return nil }
                out += " id=\"\(escapeHTML(id))\""
            }
            if let rawAlign = tag.attributes["align"] {
                let align = rawAlign.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard align == "left" || align == "center" || align == "right" else { return nil }
                out += " class=\"align-\(align)\""
            }
            out += ">"
            state.open(.div)
            return out
        default:
            return nil
        }
    }

    /// Handles common GitHub README / docs HTML blocks: strips `<!-- ... -->` comments and allows
    /// canonical `<details>` / `<summary>` / `<br>` / `<kbd>` / `<sub>` / `<sup>` / `<a id|name>` / `<div>` tags.
    /// Any other HTML tag causes the whole block to render safely escaped.
    private static func sanitizeHTMLBlock(_ raw: String, state: inout HTMLTagState) -> String? {
        let strippedComments = stripHTMLComments(raw)
        if strippedComments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ""
        }

        // Scan `<...>` tags; every tag in the block must match our strict canonical allowlist.
        var output = ""
        var i = strippedComments.startIndex
        var pendingState = state
        var sawAllowedTag = false

        while i < strippedComments.endIndex {
            if strippedComments[i] == "<" {
                guard let close = strippedComments[i...].firstIndex(of: ">") else {
                    return nil
                }
                let tag = String(strippedComments[i...close])
                guard let canonical = canonicalInlineHTML(tag, state: &pendingState) else {
                    return nil
                }
                sawAllowedTag = true
                output += canonical
                i = strippedComments.index(after: close)
            } else {
                let nextTag = strippedComments[i...].firstIndex(of: "<") ?? strippedComments.endIndex
                output += escapeHTML(String(strippedComments[i..<nextTag]))
                i = nextTag
            }
        }

        guard sawAllowedTag else { return nil }
        state = pendingState
        if output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ""
        }
        return output + "\n"
    }

    private static func stripHTMLComments(_ input: String) -> String {
        var result = ""
        var i = input.startIndex
        while i < input.endIndex {
            if input[i...].hasPrefix("<!--") {
                let searchFrom = input.index(i, offsetBy: 4)
                if let endRange = input[searchFrom...].range(of: "-->") {
                    i = endRange.upperBound
                    continue
                } else {
                    // Unclosed comment: drop remainder rather than leaking raw markup.
                    break
                }
            }
            result.append(input[i])
            i = input.index(after: i)
        }
        return result
    }

    // MARK: - AST -> HTML Visitor

    private struct HTMLVisitor: MarkupVisitor {
        typealias Result = String

        let baseDirectory: URL?
        let linkRoot: URL?
        var hasMermaid = false
        var hasCodeBlocks = false
        var hasCopyableCodeBlocks = false
        var headings: [HeadingItem] = []
        var htmlState = HTMLTagState()
        var localImages: [String: LocalImageAsset] = [:]
        var localLinks: [String: URL] = [:]
        private var slugCounts: [String: Int] = [:]
        private var localImageCounter = 0
        private var localLinkCounter = 0

        init(baseDirectory: URL?, linkRoot: URL? = nil) {
            self.baseDirectory = baseDirectory
            self.linkRoot = linkRoot
        }

        mutating func defaultVisit(_ markup: any Markup) -> String {
            visitChildren(markup)
        }

        mutating func visitChildren(_ markup: any Markup) -> String {
            var out = ""
            for child in markup.children {
                out += visit(child)
            }
            return out
        }

        mutating func visitDocument(_ document: Document) -> String {
            visitChildren(document)
        }

        mutating func visitHeading(_ heading: Heading) -> String {
            let level = min(max(heading.level, 1), 6)
            let plain = heading.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseSlug = MarkdownRenderer.slugify(plain)
            let count = slugCounts[baseSlug, default: 0]
            slugCounts[baseSlug] = count + 1
            let uniqueID = count == 0 ? baseSlug : "\(baseSlug)-\(count)"
            headings.append(HeadingItem(level: level, text: plain, id: uniqueID))

            let escapedID = MarkdownRenderer.escapeHTML(uniqueID)
            let inner = visitChildren(heading)
            return "<h\(level) id=\"\(escapedID)\">\(inner)<a class=\"anchor\" href=\"#\(escapedID)\" aria-hidden=\"true\">#</a></h\(level)>\n"
        }

        mutating func visitParagraph(_ paragraph: Paragraph) -> String {
            let inner = visitChildren(paragraph)
            if MarkdownRenderer.isAnchorOnlyHTML(inner) {
                return inner.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
            }
            return "<p>\(inner)</p>\n"
        }

        mutating func visitText(_ text: Text) -> String {
            MarkdownRenderer.escapeHTML(text.string)
        }

        mutating func visitEmphasis(_ emphasis: Emphasis) -> String {
            "<em>\(visitChildren(emphasis))</em>"
        }

        mutating func visitStrong(_ strong: Strong) -> String {
            "<strong>\(visitChildren(strong))</strong>"
        }

        mutating func visitStrikethrough(_ strikethrough: Strikethrough) -> String {
            "<del>\(visitChildren(strikethrough))</del>"
        }

        mutating func visitInlineCode(_ inlineCode: InlineCode) -> String {
            "<code>\(MarkdownRenderer.escapeHTML(inlineCode.code))</code>"
        }

        mutating func visitCodeBlock(_ codeBlock: CodeBlock) -> String {
            // Take only the first whitespace-delimited token (e.g., `ts title="app.ts"` -> `ts`).
            let rawInfo = codeBlock.language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lang = rawInfo.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            let escapedCode = MarkdownRenderer.escapeHTML(codeBlock.code)

            if lang.lowercased() == "mermaid" {
                hasMermaid = true
                return """
                <div class="mermaid-wrap">
                <pre class="mermaid">\(escapedCode)</pre>
                </div>
                """
            }

            hasCopyableCodeBlocks = true
            let copyButton = "<button class=\"copy-btn\" type=\"button\" aria-label=\"Copy code\">Copy</button>"
            if lang.isEmpty {
                return """
                <div class="code-block">
                <div class="code-toolbar">\(copyButton)</div>
                <pre><code>\(escapedCode)</code></pre>
                </div>
                """
            }

            hasCodeBlocks = true
            let escapedLang = MarkdownRenderer.escapeHTML(lang)
            return """
            <div class="code-block">
            <div class="code-toolbar"><span class="code-lang">\(escapedLang)</span>\(copyButton)</div>
            <pre><code class="language-\(escapedLang)">\(escapedCode)</code></pre>
            </div>
            """
        }

        mutating func visitSoftBreak(_ softBreak: SoftBreak) -> String {
            "\n"
        }

        mutating func visitLineBreak(_ lineBreak: LineBreak) -> String {
            "<br>\n"
        }

        mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) -> String {
            "<hr>\n"
        }

        mutating func visitBlockQuote(_ blockQuote: BlockQuote) -> String {
            if let callout = renderCalloutIfMatched(blockQuote) {
                return callout
            }
            return "<blockquote>\n\(visitChildren(blockQuote))</blockquote>\n"
        }

        mutating func visitUnorderedList(_ unorderedList: UnorderedList) -> String {
            let hasTask = unorderedList.listItems.contains { $0.checkbox != nil }
            let cls = hasTask ? " class=\"task-list\"" : ""
            return "<ul\(cls)>\n\(visitChildren(unorderedList))</ul>\n"
        }

        mutating func visitOrderedList(_ orderedList: OrderedList) -> String {
            let start = orderedList.startIndex
            let startAttr = start == 1 ? "" : " start=\"\(start)\""
            let hasTask = orderedList.listItems.contains { $0.checkbox != nil }
            let cls = hasTask ? " class=\"task-list\"" : ""
            return "<ol\(cls)\(startAttr)>\n\(visitChildren(orderedList))</ol>\n"
        }

        mutating func visitListItem(_ listItem: ListItem) -> String {
            if let checkbox = listItem.checkbox {
                let isChecked = checkbox == .checked
                let checkedAttr = isChecked ? " checked" : ""
                let box = "<input type=\"checkbox\" disabled\(checkedAttr)>"
                var inner = ""
                var inserted = false
                for child in listItem.children {
                    if !inserted, let p = child as? Paragraph {
                        inner += "<span class=\"task-row\">\(box)<span class=\"task-text\">\(visitChildren(p))</span></span>\n"
                        inserted = true
                    } else {
                        inner += visit(child)
                    }
                }
                if !inserted {
                    inner = "<span class=\"task-row\">\(box)<span class=\"task-text\"></span></span>" + inner
                }
                let stateClass = isChecked ? " is-checked" : ""
                return "<li class=\"task-list-item\(stateClass)\">\(inner)</li>\n"
            }
            return "<li>\(visitChildren(listItem))</li>\n"
        }

        mutating func visitLink(_ link: Link) -> String {
            let rawDest = link.destination ?? ""
            let sanitized = sanitizeURL(rawDest)
            let href = resolveLocalLinkIfApplicable(sanitized) ?? sanitized
            let titleAttr = link.title.map { " title=\"\(MarkdownRenderer.escapeHTML($0))\"" } ?? ""
            return "<a href=\"\(MarkdownRenderer.escapeHTML(href))\"\(titleAttr)>\(visitChildren(link))</a>"
        }

        private mutating func resolveLocalLinkIfApplicable(_ sanitizedHref: String) -> String? {
            guard let baseDirectory,
                  localLinkCounter < LocalImageLoader.maxLinksPerDocument,
                  let resolved = LocalImageLoader.resolveSafeMarkdownLink(
                      relativeHref: sanitizedHref,
                      relativeTo: baseDirectory,
                      allowedRoot: linkRoot
                  ) else {
                return nil
            }
            localLinkCounter += 1
            let token = String(localLinkCounter)
            localLinks[token] = resolved.url
            if let fragment = resolved.fragment, MarkdownRenderer.isSafeHTMLID(fragment) {
                return "\(LocalImageLoader.linkScheme)://doc/\(token)#\(fragment)"
            }
            return "\(LocalImageLoader.linkScheme)://doc/\(token)"
        }

        mutating func visitImage(_ image: Image) -> String {
            let altText = image.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            let alt = MarkdownRenderer.escapeHTML(altText)
            let titleAttr = image.title.map { " title=\"\(MarkdownRenderer.escapeHTML($0))\"" } ?? ""
            let raw = (image.source ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            if let resolvedSrc = resolveImageSource(raw) {
                return "<img src=\"\(MarkdownRenderer.escapeHTML(resolvedSrc))\" alt=\"\(alt)\"\(titleAttr) loading=\"lazy\" decoding=\"async\">"
            }

            return renderImagePlaceholder(altText: altText, rawSource: raw)
        }

        mutating func visitTable(_ table: Table) -> String {
            let alignments = table.columnAlignments
            var html = "<div class=\"table-wrap\"><table>\n<thead>\n<tr>\n"
            for (idx, cell) in table.head.cells.enumerated() {
                html += "<th\(alignAttr(alignments, idx))>\(visitChildren(cell))</th>\n"
            }
            html += "</tr>\n</thead>\n<tbody>\n"
            for row in table.body.rows {
                html += "<tr>\n"
                for (idx, cell) in row.cells.enumerated() {
                    html += "<td\(alignAttr(alignments, idx))>\(visitChildren(cell))</td>\n"
                }
                html += "</tr>\n"
            }
            html += "</tbody>\n</table></div>\n"
            return html
        }

        mutating func visitHTMLBlock(_ html: HTMLBlock) -> String {
            if let safe = MarkdownRenderer.sanitizeHTMLBlock(html.rawHTML, state: &htmlState) {
                return safe
            }
            return "<pre class=\"raw-html\"><code>\(MarkdownRenderer.escapeHTML(html.rawHTML))</code></pre>\n"
        }

        mutating func visitInlineHTML(_ inlineHTML: InlineHTML) -> String {
            if let safe = MarkdownRenderer.canonicalInlineHTML(inlineHTML.rawHTML, state: &htmlState) {
                return safe
            }
            return MarkdownRenderer.escapeHTML(inlineHTML.rawHTML)
        }

        // MARK: - Helpers

        private func alignAttr(_ alignments: [Table.ColumnAlignment?], _ index: Int) -> String {
            guard index < alignments.count, let alignment = alignments[index] else { return "" }
            switch alignment {
            case .left: return " style=\"text-align:left\""
            case .center: return " style=\"text-align:center\""
            case .right: return " style=\"text-align:right\""
            }
        }

        private mutating func renderCalloutIfMatched(_ blockQuote: BlockQuote) -> String? {
            let children = Array(blockQuote.children)
            guard let firstPara = children.first as? Paragraph else { return nil }
            let paraChildren = Array(firstPara.children)
            guard let firstText = paraChildren.first as? Text else { return nil }

            let types: [(tag: String, cls: String, label: String)] = [
                ("[!NOTE]", "note", "Note"),
                ("[!TIP]", "tip", "Tip"),
                ("[!IMPORTANT]", "important", "Important"),
                ("[!WARNING]", "warning", "Warning"),
                ("[!CAUTION]", "caution", "Caution"),
            ]

            let trimmed = firstText.string.trimmingCharacters(in: .whitespaces)
            guard let matched = types.first(where: {
                trimmed.caseInsensitiveCompare($0.tag) == .orderedSame ||
                trimmed.uppercased().hasPrefix($0.tag + " ")
            }) else {
                return nil
            }

            let remainderText = String(trimmed.dropFirst(matched.tag.count)).trimmingCharacters(in: .whitespaces)
            var firstParaHTML = ""
            if !remainderText.isEmpty {
                firstParaHTML += MarkdownRenderer.escapeHTML(remainderText)
            }
            for node in paraChildren.dropFirst() {
                if firstParaHTML.isEmpty && (node is SoftBreak || node is LineBreak) { continue }
                firstParaHTML += visit(node)
            }

            var bodyHTML = ""
            if !firstParaHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                bodyHTML += "<p>\(firstParaHTML)</p>\n"
            }
            for child in children.dropFirst() {
                bodyHTML += visit(child)
            }

            return """
            <div class="callout callout-\(matched.cls)">
            <div class="callout-title">\(matched.label)</div>
            \(bodyHTML)</div>
            """
        }

        /// Strict URL allowlist: permits `#fragment`, `http`, `https`, `mailto`, and relative paths with no scheme.
        /// Strips ASCII control characters first to defeat entity-encoded scheme bypasses (e.g. `java&#x09;script:`).
        private func sanitizeURL(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "#" }

            let cleanedForScheme = String(trimmed.unicodeScalars.filter { $0.value > 0x1F && $0.value != 0x7F })
            if cleanedForScheme.hasPrefix("#") {
                return trimmed
            }

            // Check if a scheme prefix (`scheme:`) appears before any `/`, `?`, or `#`.
            let delimiterIdx = cleanedForScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? cleanedForScheme.endIndex
            if let colonIdx = cleanedForScheme[..<delimiterIdx].firstIndex(of: ":") {
                let scheme = cleanedForScheme[..<colonIdx].lowercased()
                if scheme == "http" || scheme == "https" || scheme == "mailto" {
                    return trimmed
                }
                return "#"
            }
            return trimmed
        }

        private mutating func resolveImageSource(_ trimmed: String) -> String? {
            guard !trimmed.isEmpty else { return nil }

            // Allow safe `data:` image URIs (including SVG, which WebKit renders as opaque graphic inside <img>).
            let lower = trimmed.lowercased()
            if lower.hasPrefix("data:") {
                for mime in LocalImageLoader.allowedImageMIMEs where lower.hasPrefix("data:\(mime);") {
                    return trimmed
                }
                return nil
            }

            let sanitized = sanitizeURL(trimmed)
            guard sanitized != "#" else { return nil }

            // Block remote http/https images in offline mode so visitImage renders a clean placeholder.
            let sanitizedLower = sanitized.lowercased()
            if sanitizedLower.hasPrefix("http://") || sanitizedLower.hasPrefix("https://") {
                return nil
            }

            guard let baseDirectory,
                  localImageCounter < LocalImageLoader.maxImagesPerDocument,
                  let asset = LocalImageLoader.resolveSafeAsset(relativePath: sanitized, in: baseDirectory) else {
                return nil
            }

            localImageCounter += 1
            let token = String(localImageCounter)
            localImages[token] = asset
            return "\(LocalImageLoader.scheme)://img/\(token)"
        }

        private func renderImagePlaceholder(altText: String, rawSource: String) -> String {
            let lower = rawSource.lowercased()
            let isRemote = lower.hasPrefix("http://") || lower.hasPrefix("https://")
            let label = altText.isEmpty ? (isRemote ? (URL(string: rawSource)?.host ?? "Remote image") : rawSource) : altText
            let cleanLabel = label.isEmpty ? "Image" : label
            let hint = isRemote ? "Remote image blocked (offline mode)" : "Local image unavailable"
            return "<span class=\"img-placeholder\" title=\"\(MarkdownRenderer.escapeHTML(hint))\">\(MarkdownRenderer.escapeHTML(cleanLabel))</span>"
        }
    }

    // MARK: - Stylesheet (GitHub-inspired, automatic Light & Dark mode)

    private static let stylesheet = """
    :root {
        color-scheme: light dark;
        --bg: #ffffff;
        --fg: #1f2328;
        --fg-muted: #59636e;
        --border: #d1d9e0;
        --border-subtle: #e5eaee;
        --surface: #f6f8fa;
        --code-bg: rgba(129, 139, 152, 0.14);
        --link: #0969da;
        --note: #0969da;
        --tip: #1a7f37;
        --important: #8250df;
        --warning: #9a6700;
        --caution: #cf222e;
        --hl-keyword: #cf222e;
        --hl-entity: #6639ba;
        --hl-constant: #0550ae;
        --hl-string: #0a3069;
        --hl-variable: #953800;
        --hl-comment: #57606a;
        --hl-tag: #116329;
        --hl-add-fg: #116329;
        --hl-add-bg: #dafbe1;
        --hl-del-fg: #82071e;
        --hl-del-bg: #ffebe9;
    }

    @media (prefers-color-scheme: dark) {
        :root {
            --bg: #1c1e22;
            --fg: #e6edf3;
            --fg-muted: #9198a1;
            --border: #3d444d;
            --border-subtle: #2b313a;
            --surface: #252930;
            --code-bg: rgba(145, 152, 161, 0.18);
            --link: #4493f8;
            --note: #4493f8;
            --tip: #3fb950;
            --important: #ab7df8;
            --warning: #d29922;
            --caution: #f85149;
            --hl-keyword: #ff7b72;
            --hl-entity: #d2a8ff;
            --hl-constant: #79c0ff;
            --hl-string: #a5d6ff;
            --hl-variable: #ffa657;
            --hl-comment: #8b949e;
            --hl-tag: #7ee787;
            --hl-add-fg: #aff5b4;
            --hl-add-bg: #033a16;
            --hl-del-fg: #ffdcd7;
            --hl-del-bg: #67060c;
        }
    }

    * { box-sizing: border-box; }

    html, body {
        margin: 0;
        padding: 0;
        background: var(--bg);
        color: var(--fg);
        font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
        font-size: 15px;
        line-height: 1.65;
        -webkit-font-smoothing: antialiased;
    }

    .markdown-body {
        max-width: 960px;
        margin: 0 auto;
        padding: 32px 36px 72px;
        word-wrap: break-word;
    }

    body.has-nav-bar .markdown-body {
        padding-top: 22px;
    }

    .nav-bar {
        position: sticky;
        top: 0;
        z-index: 20;
        display: flex;
        align-items: center;
        gap: 12px;
        padding: 9px 16px;
        background: var(--surface);
        border-bottom: 1px solid var(--border-subtle);
        font-size: 13px;
    }

    .nav-back {
        appearance: none;
        border: 1px solid var(--border);
        background: var(--bg);
        color: var(--fg);
        font: inherit;
        font-weight: 500;
        padding: 3px 10px;
        border-radius: 6px;
        cursor: pointer;
    }
    .nav-back:hover { border-color: var(--fg-muted); }

    .nav-title {
        color: var(--fg-muted);
        font-family: "SF Mono", ui-monospace, Menlo, monospace;
        font-size: 12px;
        overflow: hidden;
        text-overflow: ellipsis;
        white-space: nowrap;
    }

    .markdown-body > *:first-child { margin-top: 0; }
    body.has-nav-bar [id] { scroll-margin-top: 52px; }

    h1, h2, h3, h4, h5, h6 {
        font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "Helvetica Neue", sans-serif;
        font-weight: 600;
        line-height: 1.25;
        margin-top: 1.5em;
        margin-bottom: 0.6em;
        letter-spacing: -0.01em;
    }

    h1 { font-size: 2em; padding-bottom: 0.3em; border-bottom: 1px solid var(--border-subtle); }
    h2 { font-size: 1.5em; padding-bottom: 0.25em; border-bottom: 1px solid var(--border-subtle); }
    h3 { font-size: 1.25em; }
    h4 { font-size: 1.05em; }
    h5 { font-size: 0.92em; color: var(--fg-muted); }
    h6 { font-size: 0.85em; color: var(--fg-muted); }

    .anchor {
        margin-left: 0.35em;
        color: var(--fg-muted);
        opacity: 0;
        text-decoration: none;
        font-weight: 400;
        transition: opacity 0.12s ease;
    }
    h1:hover .anchor, h2:hover .anchor, h3:hover .anchor,
    h4:hover .anchor, h5:hover .anchor, h6:hover .anchor,
    .anchor:focus {
        opacity: 0.7;
        text-decoration: none;
    }

    p { margin: 0 0 1em; }

    .align-left { text-align: left; }
    .align-center { text-align: center; }
    .align-right { text-align: right; }

    a[href] { color: var(--link); text-decoration: none; }
    a[href]:hover { text-decoration: underline; }

    hr {
        border: 0;
        height: 1px;
        background: var(--border);
        margin: 1.8em 0;
    }

    kbd {
        display: inline-block;
        padding: 2px 6px;
        font-family: "SF Mono", ui-monospace, Menlo, monospace;
        font-size: 0.8em;
        line-height: 1.2;
        color: var(--fg);
        background: var(--surface);
        border: 1px solid var(--border);
        border-radius: 5px;
        box-shadow: inset 0 -1px 0 var(--border);
        vertical-align: middle;
    }

    details {
        margin: 0 0 1.1em;
        padding: 10px 14px;
        background: var(--surface);
        border: 1px solid var(--border-subtle);
        border-radius: 8px;
    }
    details > summary {
        cursor: pointer;
        font-weight: 600;
        user-select: none;
    }
    details[open] > summary {
        margin-bottom: 0.65em;
    }

    details.toc {
        margin: 0 0 1.5em;
        font-size: 0.92em;
    }
    details.toc summary {
        color: var(--fg-muted);
        font-size: 0.9em;
    }
    details.toc ul {
        list-style: none;
        margin: 0;
        padding: 0;
    }
    details.toc li { margin: 0.2em 0; }
    details.toc li.toc-d0 { padding-left: 0; font-weight: 500; }
    details.toc li.toc-d1 { padding-left: 1.1em; }
    details.toc li.toc-d2 { padding-left: 2.2em; font-size: 0.95em; }
    details.toc li.toc-d3 { padding-left: 3.3em; font-size: 0.92em; }

    ul, ol { margin: 0 0 1em; padding-left: 1.75em; }
    li { margin: 0.25em 0; }
    li > p { margin: 0.25em 0; }
    ul.task-list, ol.task-list { list-style: none; padding-left: 0.15em; }
    ul.task-list ul.task-list, ol.task-list ul.task-list, ul.task-list ol.task-list {
        padding-left: 1.65em;
        margin-top: 0.3em;
        margin-bottom: 0.3em;
    }
    li.task-list-item { margin: 0.35em 0; }
    .task-row {
        display: inline-flex;
        align-items: flex-start;
        gap: 0.55em;
    }
    .task-row input[type="checkbox"] {
        margin: 0.3em 0 0;
        width: 15px;
        height: 15px;
        accent-color: var(--link);
        flex-shrink: 0;
    }
    li.task-list-item.is-checked > .task-row .task-text {
        color: var(--fg-muted);
        text-decoration: line-through;
    }

    blockquote {
        margin: 0 0 1em;
        padding: 0.2em 1em;
        color: var(--fg-muted);
        border-left: 3.5px solid var(--border);
    }
    blockquote > :last-child { margin-bottom: 0; }

    .callout {
        margin: 0 0 1.1em;
        padding: 0.75em 1em;
        border-radius: 6px;
        border-left: 4px solid var(--note);
        background: var(--surface);
    }
    .callout > :last-child { margin-bottom: 0; }
    .callout-title {
        font-weight: 600;
        font-size: 0.88em;
        text-transform: uppercase;
        letter-spacing: 0.04em;
        margin-bottom: 0.35em;
        color: var(--note);
    }
    .callout-note { border-left-color: var(--note); }
    .callout-note .callout-title { color: var(--note); }
    .callout-tip { border-left-color: var(--tip); }
    .callout-tip .callout-title { color: var(--tip); }
    .callout-important { border-left-color: var(--important); }
    .callout-important .callout-title { color: var(--important); }
    .callout-warning { border-left-color: var(--warning); }
    .callout-warning .callout-title { color: var(--warning); }
    .callout-caution { border-left-color: var(--caution); }
    .callout-caution .callout-title { color: var(--caution); }

    code {
        font-family: "SF Mono", ui-monospace, Menlo, Monaco, Consolas, monospace;
        font-size: 0.88em;
        background: var(--code-bg);
        padding: 0.16em 0.4em;
        border-radius: 5px;
    }

    .code-block {
        position: relative;
        margin: 0 0 1.1em;
    }

    .code-toolbar {
        position: absolute;
        top: 6px;
        right: 8px;
        display: inline-flex;
        align-items: center;
        gap: 6px;
        z-index: 2;
    }

    .code-lang {
        font-family: "SF Mono", ui-monospace, Menlo, monospace;
        font-size: 11px;
        color: var(--fg-muted);
        text-transform: lowercase;
        user-select: none;
    }

    .copy-btn {
        appearance: none;
        border: 1px solid var(--border);
        background: var(--bg);
        color: var(--fg-muted);
        font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
        font-size: 11px;
        font-weight: 500;
        padding: 2px 8px;
        border-radius: 5px;
        cursor: pointer;
        opacity: 0;
        transition: opacity 0.12s ease, color 0.12s ease, border-color 0.12s ease;
    }
    .code-block:hover .copy-btn,
    .copy-btn:focus,
    .copy-btn.is-copied {
        opacity: 1;
    }
    .copy-btn:hover {
        color: var(--fg);
        border-color: var(--fg-muted);
    }
    .copy-btn.is-copied {
        color: var(--tip);
        border-color: var(--tip);
    }

    pre {
        margin: 0 0 1.1em;
        padding: 14px 16px;
        background: var(--surface);
        border: 1px solid var(--border-subtle);
        border-radius: 8px;
        overflow-x: auto;
        line-height: 1.5;
    }
    .code-block pre { margin: 0; padding-top: 28px; }
    pre code {
        background: transparent;
        padding: 0;
        border-radius: 0;
        font-size: 13px;
    }
    .hljs { color: var(--fg); background: transparent; }
    .hljs-doctag, .hljs-keyword, .hljs-meta .hljs-keyword,
    .hljs-template-tag, .hljs-template-variable, .hljs-type,
    .hljs-variable.language_ { color: var(--hl-keyword); }
    .hljs-title, .hljs-title.class_, .hljs-title.class_.inherited__,
    .hljs-title.function_ { color: var(--hl-entity); }
    .hljs-attr, .hljs-attribute, .hljs-literal, .hljs-meta, .hljs-number,
    .hljs-operator, .hljs-variable, .hljs-selector-attr,
    .hljs-selector-class, .hljs-selector-id { color: var(--hl-constant); }
    .hljs-regexp, .hljs-string, .hljs-meta .hljs-string { color: var(--hl-string); }
    .hljs-built_in, .hljs-symbol { color: var(--hl-variable); }
    .hljs-comment, .hljs-code, .hljs-formula { color: var(--hl-comment); }
    .hljs-name, .hljs-quote, .hljs-selector-tag, .hljs-selector-pseudo { color: var(--hl-tag); }
    .hljs-subst { color: var(--fg); }
    .hljs-section { color: var(--hl-constant); font-weight: 600; }
    .hljs-emphasis { font-style: italic; }
    .hljs-strong { font-weight: 600; }
    .hljs-addition { color: var(--hl-add-fg); background: var(--hl-add-bg); }
    .hljs-deletion { color: var(--hl-del-fg); background: var(--hl-del-bg); }

    .mermaid-wrap {
        margin: 0 0 1.25em;
        padding: 18px 16px;
        background: var(--surface);
        border: 1px solid var(--border-subtle);
        border-radius: 10px;
        overflow-x: auto;
        text-align: center;
    }
    .mermaid-wrap pre.mermaid {
        margin: 0;
        padding: 0;
        border: none;
        background: transparent;
        overflow: visible;
        text-align: center;
    }
    .mermaid-wrap pre.mermaid.mermaid-error {
        text-align: left;
        white-space: pre-wrap;
    }
    .mermaid-wrap svg {
        max-width: 100%;
        height: auto;
    }

    .table-wrap {
        overflow-x: auto;
        margin: 0 0 1.2em;
    }

    table {
        border-collapse: collapse;
        width: 100%;
        font-size: 0.94em;
    }

    th, td {
        padding: 8px 12px;
        border: 1px solid var(--border);
        text-align: left;
    }

    thead th {
        background: var(--surface);
        font-weight: 600;
    }

    tbody tr:nth-child(2n) {
        background: color-mix(in srgb, var(--surface) 55%, transparent);
    }

    img {
        max-width: 100%;
        height: auto;
        border-radius: 6px;
    }

    .img-placeholder {
        display: inline-flex;
        align-items: center;
        gap: 0.4em;
        padding: 4px 10px;
        margin: 2px 0;
        font-size: 0.85em;
        color: var(--fg-muted);
        background: var(--surface);
        border: 1px dashed var(--border);
        border-radius: 6px;
    }
    .img-placeholder::before {
        content: "🖼";
        font-size: 0.95em;
    }

    .front-matter {
        margin: 0 0 1.5em;
        padding: 10px 14px;
        background: var(--surface);
        border: 1px solid var(--border-subtle);
        border-radius: 8px;
        font-size: 0.88em;
    }
    .front-matter table { width: auto; }
    .front-matter th, .front-matter td {
        border: none;
        padding: 2px 12px 2px 0;
        background: transparent !important;
    }
    .front-matter th {
        color: var(--fg-muted);
        font-weight: 600;
        white-space: nowrap;
    }
    """
}
