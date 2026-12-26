import Foundation

/// Strict canonical HTML allowlist for common GitHub README / docs markup.
enum HTMLSanitizer {
    struct TagState {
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

    static func isSafeHTMLID(_ value: String) -> Bool {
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
    static func isAnchorOnlyHTML(_ html: String) -> Bool {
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
    static func canonicalInlineHTML(_ raw: String, state: inout TagState) -> String? {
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
            return "<a id=\"\(MarkdownRenderer.escapeHTML(id))\">"
        case "div":
            let allowedDivAttrs: Set<String> = ["id", "class", "align"]
            guard tag.attributes.keys.allSatisfy({ allowedDivAttrs.contains($0) }) else {
                return nil
            }
            var out = "<div"
            if let id = tag.attributes["id"] {
                guard isSafeHTMLID(id) else { return nil }
                out += " id=\"\(MarkdownRenderer.escapeHTML(id))\""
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
    static func sanitizeHTMLBlock(_ raw: String, state: inout TagState) -> String? {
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
                output += MarkdownRenderer.escapeHTML(String(strippedComments[i..<nextTag]))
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
}
