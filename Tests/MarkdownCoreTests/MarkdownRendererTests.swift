import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import MarkdownCore

@Test func rendersGFMElementsFrontMatterAndReadOnlyChecklists() {
    let md = """
    ---
    title: Spec
    # comment line ignored
    author: Alice
    ---

    # Hello

    *Italic*, **bold**, ~~strike~~, and `inline`.

    - [x] Done
    - [ ] Todo
      - [x] Nested done

    3. Third item
    4. Fourth item

    | Left | Center | Right |
    | :--- | :---: | ---: |
    | A | B | 1 |

    ```swift title="Example.swift"
    let x = 1 < 2
    ```
    """

    let result = MarkdownRenderer.render(md, title: "spec.md")
    #expect(!result.hasMermaid)
    #expect(result.hasCodeBlocks)
    #expect(result.hasCopyableCodeBlocks)
    #expect(result.html.contains("<section class=\"front-matter\">"))
    #expect(result.html.contains("<th>title</th><td>Spec</td>"))
    #expect(result.html.contains("<th>author</th><td>Alice</td>"))
    #expect(!result.html.contains("comment line ignored"))
    #expect(result.html.contains("<h1 id=\"hello\">Hello"))
    #expect(result.html.contains("<em>Italic</em>"))
    #expect(result.html.contains("<strong>bold</strong>"))
    #expect(result.html.contains("<del>strike</del>"))
    #expect(result.html.contains("<code>inline</code>"))
    #expect(result.html.contains("<input type=\"checkbox\" disabled checked>"))
    #expect(result.html.contains("<input type=\"checkbox\" disabled>"))
    #expect(result.html.contains("class=\"task-list-item is-checked\""))
    #expect(result.html.contains("<ol start=\"3\">"))
    #expect(result.html.contains("style=\"text-align:left\""))
    #expect(result.html.contains("style=\"text-align:center\""))
    #expect(result.html.contains("style=\"text-align:right\""))
    // Fence info metadata (`title="Example.swift"`) is stripped to the language token only.
    #expect(result.html.contains("<span class=\"code-lang\">swift</span>"))
    #expect(result.html.contains("class=\"language-swift\""))
    #expect(result.html.contains("class=\"copy-btn\""))
    #expect(result.html.contains("let x = 1 &lt; 2"))
}

@Test func rendersCollapsibleTOCAndDeduplicatedHeadingSlugs() {
    let md = """
    # Overview

    ## Setup

    ## Setup

    ### Deep Dive
    """

    let result = MarkdownRenderer.render(md)
    #expect(result.html.contains("<details class=\"toc\">"))
    #expect(result.html.contains("<summary>Contents (4)</summary>"))
    #expect(result.html.contains("id=\"overview\""))
    #expect(result.html.contains("id=\"setup\""))
    #expect(result.html.contains("id=\"setup-1\""))
    #expect(result.html.contains("id=\"deep-dive\""))
    #expect(result.html.contains("href=\"#setup-1\""))

    // Fewer than 3 headings omits TOC.
    let shortResult = MarkdownRenderer.render("# Only One\n\n## Two\n")
    #expect(!shortResult.html.contains("<details class=\"toc\">"))
}

@Test func rendersSafeGitHubHTMLStripsCommentsAndEscapesUnsafeTags() {
    let md = """
    <!-- markdownlint-disable MD033 -->

    Press <kbd>Space</kbd> for H<sub>2</sub>O<sup>2</sup><br/>next line.

    <details>
    <summary>Expand me</summary>

    Inside details.

    </details>

    <details onclick="alert(1)"><summary>Bad attr</summary></details>
    """

    let result = MarkdownRenderer.render(md)
    #expect(!result.html.contains("markdownlint-disable"))
    #expect(result.html.contains("<kbd>Space</kbd>"))
    #expect(result.html.contains("H<sub>2</sub>O<sup>2</sup><br>next line."))
    #expect(result.html.contains("<details>\n<summary>Expand me</summary>"))
    #expect(result.html.contains("</details>"))
    // Tag with disallowed attribute is escaped rather than rendered raw.
    #expect(result.html.contains("&lt;details onclick=&quot;alert(1)&quot;&gt;"))
}

@Test func autoClosesUnclosedDetailsTags() {
    let md = """
    <details>
    <summary>Never closed</summary>

    Still inside.
    """
    let result = MarkdownRenderer.render(md)
    #expect(result.html.contains("<details>"))
    #expect(result.html.contains("<p>Still inside.</p>\n</details>"))
}

@Test func rendersSafeAnchorTagsAndEscapesUnsafeAnchors() {
    let md = """
    <a id="what-is-a-support-bundle"></a>

    ## Bundle contents

    <a name="legacy"></a>

    <a id='single-quote_1.2:a'></a>

    Inline <a id="mid"></a>text.

    <a id="ok" href="javascript:alert(1)">bad</a>

    <a onclick="alert(1)">bad2</a>

    <a id="has space"></a>

    <a id="dangling">
    """
    let result = MarkdownRenderer.render(md)
    #expect(result.html.contains("<a id=\"what-is-a-support-bundle\"></a>\n<h2 id=\"bundle-contents\">"))
    #expect(!result.html.contains("<p><a id=\"what-is-a-support-bundle\"></a></p>"))
    #expect(result.html.contains("<a id=\"legacy\"></a>\n"))
    #expect(result.html.contains("<a id=\"single-quote_1.2:a\"></a>\n"))
    #expect(result.html.contains("<p>Inline <a id=\"mid\"></a>text.</p>"))
    #expect(!result.html.contains("&lt;a id=\"what-is-a-support-bundle\""))
    #expect(!result.html.contains("&lt;a id=&quot;what-is-a-support-bundle&quot;"))
    #expect(!result.html.contains("&lt;a name=&quot;legacy&quot;"))
    // Unsafe anchors stay escaped.
    #expect(result.html.contains("&lt;a id=&quot;ok&quot; href=&quot;javascript:alert(1)&quot;&gt;"))
    #expect(result.html.contains("&lt;a onclick=&quot;alert(1)&quot;&gt;"))
    #expect(result.html.contains("&lt;a id=&quot;has space&quot;&gt;"))
    // Unclosed safe anchor auto-closes before </article>.
    #expect(result.html.contains("<a id=\"dangling\">"))
    #expect(result.html.contains("</a>\n\n</article>"))

    // Unmatched closing </a> is never emitted raw.
    let unmatched = MarkdownRenderer.render("Hello</a>world")
    #expect(!unmatched.html.contains("</a>"))
}

@Test func rendersSafeStructuralDivsAndEscapesUnsafeDivs() {
    let md = """
    <div class="cards">

    - One
    - Two

    </div>

    <div align="center">

    Centered copy.

    </div>

    <div id="sec" class="external-class" align="RIGHT">

    Section body.

    </div>

    <div onclick="alert(1)">bad click</div>

    <div style="position:fixed">bad style</div>

    <div data-x="1">bad data</div>

    <div align="justify">bad align</div>

    <div id="has space">bad id</div>

    <div id="unclosed">

    Still open.
    """
    let result = MarkdownRenderer.render(md)
    #expect(result.html.contains("<div>\n\n<ul>"))
    #expect(!result.html.contains("cards"))
    #expect(!result.html.contains("external-class"))
    #expect(result.html.contains("<div class=\"align-center\">"))
    #expect(result.html.contains("<div id=\"sec\" class=\"align-right\">"))
    #expect(result.html.contains(".align-center { text-align: center; }"))
    // Unsafe divs stay escaped (including invalid id/align values).
    #expect(result.html.contains("&lt;div onclick=&quot;alert(1)&quot;&gt;"))
    #expect(result.html.contains("&lt;div style=&quot;position:fixed&quot;&gt;"))
    #expect(result.html.contains("&lt;div data-x=&quot;1&quot;&gt;"))
    #expect(result.html.contains("&lt;div align=&quot;justify&quot;&gt;"))
    #expect(result.html.contains("&lt;div id=&quot;has space&quot;&gt;"))
    // Unclosed safe div auto-closes before </article>.
    #expect(result.html.contains("<div id=\"unclosed\">"))
    #expect(result.html.contains("<p>Still open.</p>\n</div>\n\n</article>"))

    // Nested unclosed tags auto-close in LIFO order.
    let nested = MarkdownRenderer.render("<details>\n<summary>S</summary>\n\n<div>\n\nBody")
    #expect(nested.html.contains("<p>Body</p>\n</div>\n</details>\n\n</article>"))

    // Unmatched closing </div> is dropped, not emitted raw.
    let unmatched = MarkdownRenderer.render("</div>\n\nHello")
    #expect(!unmatched.html.contains("</div>"))
    #expect(!unmatched.html.contains("raw-html"))
}

@Test func frontMatterHandlesBOMCRLFAndIgnoresPlainHorizontalRule() {
    let hrDoc = "---\n\nNot front matter.\n\n---\n"
    let hrResult = MarkdownRenderer.render(hrDoc)
    #expect(!hrResult.html.contains("<section class=\"front-matter\">"))
    #expect(hrResult.html.contains("<hr>"))

    let bomCrlf = "\u{FEFF}---\r\ntitle: BOM\r\n---   \r\n\r\n# Body\r\n"
    let bomResult = MarkdownRenderer.render(bomCrlf)
    #expect(bomResult.html.contains("<th>title</th><td>BOM</td>"))
    #expect(bomResult.html.contains("<h1 id=\"body\">Body"))
}

@Test func rendersAllGitHubCalloutsIncludingHardLineBreakAfterTag() {
    let md = """
    > [!NOTE]  
    > A note after hard break.

    > [!TIP]
    > A tip.

    > [!IMPORTANT]
    > Important info.

    > [!WARNING]
    > Watch out.

    > [!CAUTION]
    > Danger zone.

    > Ordinary quote.
    """

    let result = MarkdownRenderer.render(md)
    #expect(result.html.contains("<div class=\"callout-title\">Note</div>\n<p>A note after hard break.</p>"))
    #expect(result.html.contains("class=\"callout callout-tip\""))
    #expect(result.html.contains("class=\"callout callout-important\""))
    #expect(result.html.contains("class=\"callout callout-warning\""))
    #expect(result.html.contains("class=\"callout callout-caution\""))
    #expect(result.html.contains("<blockquote>\n<p>Ordinary quote.</p>\n</blockquote>"))
}

@Test func flagsMermaidCopyableAndHighlightableCodeBlocksIndependently() {
    let mermaidOnly = """
    ```MERMAID
    flowchart LR
      A[Line 1<br/>Line 2] --> B[(DB)]
    ```
    """
    let mermaidResult = MarkdownRenderer.render(mermaidOnly)
    #expect(mermaidResult.hasMermaid)
    #expect(!mermaidResult.hasCodeBlocks)
    #expect(!mermaidResult.hasCopyableCodeBlocks)
    #expect(mermaidResult.html.contains("<div class=\"mermaid-wrap\">"))
    #expect(mermaidResult.html.contains("A[Line 1&lt;br/&gt;Line 2] --&gt; B[(DB)]"))

    let unlabeledCode = """
    ```
    plain log line
    ```
    """
    let unlabeledResult = MarkdownRenderer.render(unlabeledCode)
    #expect(!unlabeledResult.hasCodeBlocks)
    #expect(unlabeledResult.hasCopyableCodeBlocks)
    #expect(!unlabeledResult.hasMermaid)
    #expect(unlabeledResult.html.contains("class=\"copy-btn\""))
}

@Test func blocksEntityEncodedAndArbitraryUnsafeURLs() {
    let md = """
    <script>alert(1)</script>

    Inline <b>tag</b> here.

    [js](javascript:alert(1))
    [ent](java&#x09;script:alert(1))
    [vb](vbscript:msgbox(1))
    [file](file:///etc/passwd)
    [data](data:text/html,<script>x</script>)
    [mail](mailto:hi@example.com)
    [anchor](#section-1)
    [safe](https://example.com "Example")
    """

    let result = MarkdownRenderer.render(md)
    #expect(result.html.contains("Content-Security-Policy"))
    #expect(!result.html.contains("<script>"))
    #expect(result.html.contains("&lt;script&gt;"))
    #expect(result.html.contains("&lt;b&gt;tag&lt;/b&gt;"))
    #expect(!result.html.contains("javascript:"))
    #expect(!result.html.contains("java\tscript:"))
    #expect(!result.html.contains("vbscript:"))
    #expect(!result.html.contains("file:///etc/passwd"))
    #expect(!result.html.contains("data:text/html"))
    #expect(result.html.contains("href=\"mailto:hi@example.com\""))
    #expect(result.html.contains("href=\"#section-1\""))
    #expect(result.html.contains("href=\"https://example.com\" title=\"Example\""))
}

@Test func registersSafeLocalImagesAndRendersPlaceholdersForRemoteOrBlockedImages() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let outsideDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: tempDir)
        try? FileManager.default.removeItem(at: outsideDir)
    }

    let imgURL = tempDir.appendingPathComponent("my pixel.png")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imgURL)

    let svgURL = tempDir.appendingPathComponent("diagram.svg")
    try "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"></svg>".write(
        to: svgURL,
        atomically: true,
        encoding: .utf8
    )

    let secretURL = outsideDir.appendingPathComponent("secret.png")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: secretURL)
    let symlinkURL = tempDir.appendingPathComponent("escape.png")
    try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: secretURL)

    let md = """
    ![ok](my%20pixel.png#gh-dark-mode-only)
    ![vec](diagram.svg)
    ![sym](escape.png)
    ![nope](../etc/passwd)
    ![badge](https://img.shields.io/badge/build-passing-brightgreen)
    ![js](javascript:alert(1))
    """
    let result = MarkdownRenderer.render(md, baseDirectory: tempDir)

    #expect(result.localImages.count == 2)
    #expect(result.localImages["1"]?.mime == "image/png")
    #expect(result.localImages["2"]?.mime == "image/svg+xml")
    #expect(result.html.contains("src=\"mdlocal://img/1\" alt=\"ok\" loading=\"lazy\" decoding=\"async\""))
    #expect(result.html.contains("src=\"mdlocal://img/2\" alt=\"vec\" loading=\"lazy\" decoding=\"async\""))
    #expect(!result.html.contains("src=\"https://"))
    #expect(!result.html.contains("javascript:"))
    // Blocked symlink, traversal, and remote images render clean placeholders.
    #expect(result.html.contains("class=\"img-placeholder\" title=\"Remote image blocked (offline mode)\">badge</span>"))
    #expect(result.html.contains("class=\"img-placeholder\" title=\"Local image unavailable\">sym</span>"))
}

@Test func downscalesOversizedRasterImagesToMaxPixelSize() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // Create a 2400x1200 opaque PNG to verify CoreGraphics downscaling to <= 1920px.
    let bigURL = tempDir.appendingPathComponent("large.png")
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: 2400,
        height: 1200,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 2400, height: 1200))
    let cgImg = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(bigURL as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cgImg, nil)
    #expect(CGImageDestinationFinalize(dest))

    let asset = try #require(LocalImageLoader.resolveSafeAsset(relativePath: "large.png", in: tempDir))
    let loaded = try #require(LocalImageLoader.loadImageData(for: asset))
    let outSource = try #require(CGImageSourceCreateWithData(loaded.data as CFData, nil))
    let props = try #require(CGImageSourceCopyPropertiesAtIndex(outSource, 0, nil) as? [CFString: Any])
    let outW = try #require(props[kCGImagePropertyPixelWidth] as? Int)
    let outH = try #require(props[kCGImagePropertyPixelHeight] as? Int)
    #expect(outW == 1920)
    #expect(outH == 960)
}

@Test func readsUTF8AndLegacyEncodedFiles() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let utf8URL = tempDir.appendingPathComponent("utf8.md")
    try "# Café 🚀\n".write(to: utf8URL, atomically: true, encoding: .utf8)
    #expect(try WebPreviewSupport.readText(from: utf8URL) == "# Café 🚀\n")

    let latin1URL = tempDir.appendingPathComponent("latin1.md")
    try Data([0x23, 0x20, 0x43, 0x61, 0x66, 0xE9]).write(to: latin1URL)
    let readLatin1 = try WebPreviewSupport.readText(from: latin1URL)
    #expect(readLatin1 == "# Café")
}

@Test func resolvesSafeRelativeMarkdownLinksAndBlocksEscapesOrNonMarkdown() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let subDir = root.appendingPathComponent("docs/sub")
    try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: outside)
    }

    let siblingMD = subDir.appendingPathComponent("foo.md")
    try "# Foo".write(to: siblingMD, atomically: true, encoding: .utf8)

    let parentMD = root.appendingPathComponent("docs/guide.md")
    try "# Guide".write(to: parentMD, atomically: true, encoding: .utf8)

    let nonMD = root.appendingPathComponent("docs/LICENSE")
    try "MIT".write(to: nonMD, atomically: true, encoding: .utf8)

    let outsideMD = outside.appendingPathComponent("secret.md")
    try "# Secret".write(to: outsideMD, atomically: true, encoding: .utf8)
    let escapeLink = subDir.appendingPathComponent("escape.md")
    try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: outsideMD)

    let md = """
    - [Foo](foo.md)
    - [Guide](../guide.md#install-steps)
    - [Missing](nope.md)
    - [License](../LICENSE)
    - [Escape](escape.md)
    - [ParentEscape](../../../\(outside.lastPathComponent)/secret.md)
    - [Injected](mdlink://doc/1)
    - [External](https://github.com/michaelbrewer/md-previewer/blob/main/LICENSE)
    """

    let result = MarkdownRenderer.render(
        md,
        title: "sub.md",
        baseDirectory: subDir,
        linkRoot: root,
        canGoBack: true
    )

    #expect(result.hasNavBar)
    #expect(result.html.contains("<header class=\"nav-bar\">"))
    #expect(result.html.contains("<button class=\"nav-back\""))
    #expect(result.localLinks.count == 2)
    #expect(result.localLinks["1"]?.lastPathComponent == "foo.md")
    #expect(result.localLinks["2"]?.lastPathComponent == "guide.md")
    #expect(result.html.contains("href=\"mdlink://doc/1\""))
    #expect(result.html.contains("href=\"mdlink://doc/2#install-steps\""))
    // Raw injected mdlink:// is neutered to #.
    #expect(result.html.contains("<a href=\"#\">Injected</a>"))
    // External https link remains intact.
    #expect(result.html.contains("href=\"https://github.com/michaelbrewer/md-previewer/blob/main/LICENSE\""))
    // Non-markdown, missing, symlink escape, and outside-root links are NOT registered as mdlink://.
    #expect(!result.html.contains("href=\"mdlink://doc/3\""))

    let rootDoc = MarkdownRenderer.render("# Root", title: "root.md", baseDirectory: subDir, linkRoot: root)
    #expect(!rootDoc.hasNavBar)
    #expect(!rootDoc.html.contains("<header class=\"nav-bar\">"))
    #expect(!LocalImageLoader.realUserHomeDirectory().path.contains("/Library/Containers/"))
}

@MainActor
@Test func allowsInDocumentFragmentLinksAndRoutesLocalMarkdownFragments() throws {
    let aboutAnchor = try #require(NSURL(string: "about:blank#generate-with-the-cli") as URL?)
    #expect(
        WebPreviewSupport.linkNavigationPolicy(for: aboutAnchor) == .allow,
        "aboutAnchor.absoluteString = \(aboutAnchor.absoluteString)"
    )

    let aboutSwiftURL = try #require(URL(string: "about:blank#generate-with-the-cli"))
    #expect(WebPreviewSupport.linkNavigationPolicy(for: aboutSwiftURL) == .allow)

    let aboutEmpty = try #require(NSURL(string: "about:blank") as URL?)
    #expect(WebPreviewSupport.linkNavigationPolicy(for: aboutEmpty) == .cancel)

    let aboutEmptyHash = try #require(NSURL(string: "about:blank#") as URL?)
    #expect(WebPreviewSupport.linkNavigationPolicy(for: aboutEmptyHash) == .cancel)

    let aboutOther = try #require(NSURL(string: "about:srcdoc#sec") as URL?)
    #expect(WebPreviewSupport.linkNavigationPolicy(for: aboutOther) == .cancel)

    let target = URL(fileURLWithPath: "/tmp/guide.md")
    let localLink = try #require(NSURL(string: "mdlink://doc/1#install-steps") as URL?)
    var opened: (URL, String?)?
    let policy = WebPreviewSupport.linkNavigationPolicy(
        for: localLink,
        localLinks: ["1": target],
        onOpenLocalMarkdown: { url, frag in opened = (url, frag) }
    )
    #expect(policy == .cancel)
    #expect(opened?.0 == target)
    #expect(opened?.1 == "install-steps")
}

@Test func frontMatterParsesListsMultiLineScalarsAndDropsEmptyKeys() {
    let md = """
    ---
    title: Guide
    tags:
      - swift
      - macos
    description: >
      Line one
      Line two
    notes: |-
      Alpha
      Beta
    summary: Run build.sh
      - fast
    authors:
      - name: Alice
        role: Maintainer
      - name: Bob
    empty:
    empty_block: >
    ---

    # Body
    """
    let result = MarkdownRenderer.render(md)
    #expect(result.html.contains("<th>title</th><td>Guide</td>"))
    #expect(result.html.contains("<th>tags</th><td>swift, macos</td>"))
    #expect(result.html.contains("<th>description</th><td>Line one Line two</td>"))
    #expect(result.html.contains("<th>notes</th><td>Alpha Beta</td>"))
    #expect(result.html.contains("<th>summary</th><td>Run build.sh - fast</td>"))
    #expect(result.html.contains("<th>authors</th><td>name: Alice role: Maintainer, name: Bob</td>"))
    #expect(!result.html.contains("<th>empty</th>"))
    #expect(!result.html.contains("<th>empty_block</th>"))
    #expect(result.html.contains("<h1 id=\"body\">Body"))

    // Leading list/indented lines without a preceding key are rejected as non-front-matter.
    let leadingList = "---\n- one\n- two\n---\n"
    let leadingResult = MarkdownRenderer.render(leadingList)
    #expect(!leadingResult.html.contains("<section class=\"front-matter\">"))
}

@Test func resolveSafeAssetRejectsEmptyOversizedSVGAndDirectory() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let emptyPNG = tempDir.appendingPathComponent("empty.png")
    try Data().write(to: emptyPNG)
    #expect(LocalImageLoader.resolveSafeAsset(relativePath: "empty.png", in: tempDir) == nil)

    let hugeSVG = tempDir.appendingPathComponent("huge.svg")
    try Data(repeating: 0x20, count: LocalImageLoader.maxSVGBytes + 1).write(to: hugeSVG)
    #expect(LocalImageLoader.resolveSafeAsset(relativePath: "huge.svg", in: tempDir) == nil)

    let dirPNG = tempDir.appendingPathComponent("dir.png")
    try FileManager.default.createDirectory(at: dirPNG, withIntermediateDirectories: true)
    #expect(LocalImageLoader.resolveSafeAsset(relativePath: "dir.png", in: tempDir) == nil)
}

@Test func mermaidInitScriptPostsGenerationToken() {
    #expect(MarkdownRenderer.mermaidInitScript().contains("postMessage('0')"))
    #expect(MarkdownRenderer.mermaidInitScript(generation: 42).contains("postMessage('42')"))
}
