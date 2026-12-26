import Foundation
import Markdown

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

    private struct PendingFrontMatterEntry {
        let key: String
        let isBlock: Bool
        var value: String
        var listItems: [String] = []
        var lines: [String] = []

        mutating func appendContinuation(_ trimmed: String) {
            if !isBlock && value.isEmpty && lines.isEmpty && trimmed.hasPrefix("- ") {
                let item = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if !item.isEmpty {
                    listItems.append(item)
                }
            } else if !listItems.isEmpty {
                listItems[listItems.count - 1] += " " + trimmed
            } else {
                lines.append(trimmed)
            }
        }

        func finalize() -> FrontMatterEntry? {
            let finalValue: String
            if !listItems.isEmpty {
                finalValue = listItems.joined(separator: ", ")
            } else if !lines.isEmpty {
                let parts = value.isEmpty ? lines : [value] + lines
                finalValue = parts.joined(separator: " ")
            } else {
                finalValue = value
            }
            guard !finalValue.isEmpty else { return nil }
            return FrontMatterEntry(key: key, value: finalValue)
        }
    }

    private static let blockScalarIndicators: Set<String> = ["|", ">", "|-", ">-", "|+", ">+"]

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
        // Every non-empty, non-comment line in front matter must look like YAML (`key: ...` or indented/list continuation),
        // preventing a horizontal rule + later `---` from being misread as front matter.
        var pending: [PendingFrontMatterEntry] = []
        for rawLine in yamlBlock.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t") || trimmed.hasPrefix("- ") {
                guard !pending.isEmpty else { return (nil, source) }
                pending[pending.count - 1].appendContinuation(trimmed)
                continue
            }
            guard let colon = trimmed.firstIndex(of: ":") else {
                return (nil, source)
            }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
            let val = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { return (nil, source) }
            let isBlock = blockScalarIndicators.contains(val)
            pending.append(PendingFrontMatterEntry(key: key, isBlock: isBlock, value: isBlock ? "" : val))
        }

        let entries = pending.compactMap { $0.finalize() }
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

    // MARK: - Escaping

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

    // MARK: - AST -> HTML Visitor

    private struct HTMLVisitor: MarkupVisitor {
        typealias Result = String

        let baseDirectory: URL?
        let linkRoot: URL?
        var hasMermaid = false
        var hasCodeBlocks = false
        var hasCopyableCodeBlocks = false
        var headings: [HeadingItem] = []
        var htmlState = HTMLSanitizer.TagState()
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
            if HTMLSanitizer.isAnchorOnlyHTML(inner) {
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
            if let fragment = resolved.fragment, HTMLSanitizer.isSafeHTMLID(fragment) {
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
            if let safe = HTMLSanitizer.sanitizeHTMLBlock(html.rawHTML, state: &htmlState) {
                return safe
            }
            return "<pre class=\"raw-html\"><code>\(MarkdownRenderer.escapeHTML(html.rawHTML))</code></pre>\n"
        }

        mutating func visitInlineHTML(_ inlineHTML: InlineHTML) -> String {
            if let safe = HTMLSanitizer.canonicalInlineHTML(inlineHTML.rawHTML, state: &htmlState) {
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
}
