---
title: MD Previewer
platform: macOS 14+
license: MIT
---

# MD Previewer

**Stop staring at raw `#`, `**`, and `|` pipes when you hit <kbd>Space</kbd> in Finder.**

By default, macOS Quick Look treats Markdown files as plain text. **MD Previewer** is a fast, free, offline Quick Look extension that turns Finder's Spacebar preview into a clean, readable GitHub-style document — complete with Mermaid diagrams, syntax-highlighted code, tables, checklists, and automatic Dark Mode.

![MD Previewer Dark Mode showing front matter, collapsible TOC, GitHub callout, and rendered Mermaid diagram](docs/screenshots/preview-dark.png)

![MD Previewer Light Mode showing read-only checklists, aligned tables, and Terraform and Bash syntax highlighting](docs/screenshots/preview-light.png)

## Why MD Previewer?

- **Read Markdown without opening an editor** — Select any `.md` file in Finder and tap <kbd>Space</kbd> to skim READMEs, specs, runbooks, and notes without launching VS Code, Obsidian, or a browser.
- **Diagrams actually draw** — Embedded Mermaid flowcharts, sequence diagrams, and architecture maps render cleanly on the spot instead of dumping raw diagram syntax.
- **Readable code, one-click copy** — Automatic syntax highlighting for 35+ languages (including `tf`/`hcl` Terraform, `bash`, `java`, `swift`, `typescript`, `python`, `sql`, `yaml`, `json`, `go`, `rust`, and `dockerfile`) with a hover **Copy** button on every code block.
- **Built for real GitHub docs** — Long docs automatically get a collapsible **Contents** outline, working `#section` jump links, and clickable relative `.md` links (with a **← Back** bar / <kbd>⌘[</kbd> to return), alongside GitHub callouts (`NOTE`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`), aligned tables, read-only checklists, YAML front matter cards, and common README HTML (`<details>`, `<summary>`, `<a id>`, `<div>`, `<kbd>`, `<br>`, `<sub>`, `<sup>`).
- **Native look, zero tracking** — Automatically follows macOS Light & Dark mode, runs inside Apple's App Sandbox, has zero telemetry, and renders completely offline.

## Install

### Option 1 — Build from Source (Recommended)

Requires **macOS 14+** and **Xcode / Swift 6**.

```bash
git clone https://github.com/michaelbrewer/md-previewer.git
cd md-previewer
swift test
./scripts/build.sh --install
```

`build.sh` fetches pinned, SHA-256-verified copies of `mermaid.min.js` and `highlight.min.js`, signs the app and extension (using your local `Apple Development` or `Developer ID` cert, or ad-hoc `-`), installs `/Applications/MDPreviewer.app`, and enables the Quick Look extension.

### Option 2 — Homebrew Cask

Install via this repository's Homebrew Cask ([Casks/md-previewer.rb](Casks/md-previewer.rb)):

```bash
brew tap michaelbrewer/md-previewer https://github.com/michaelbrewer/md-previewer
brew install --cask md-previewer
xattr -dr com.apple.quarantine /Applications/MDPreviewer.app
```

Clearing the quarantine flag is needed while release DMGs are ad-hoc signed (not notarized with a paid Apple Developer ID); then open **MDPreviewer.app** once to register the Quick Look extension.

### Option 3 — GitHub Releases DMG

Download `MDPreviewer-<version>.dmg` from [Releases](https://github.com/michaelbrewer/md-previewer/releases), drag **MDPreviewer.app** into `/Applications`, and launch it once to register the Quick Look extension.

> [!NOTE]
> If a release DMG is ad-hoc signed (not notarized with a paid Apple Developer ID), macOS Gatekeeper may quarantine it and report that the app is damaged. Either build from source above or remove the quarantine attribute after copying to `/Applications`:
> ```bash
> xattr -dr com.apple.quarantine /Applications/MDPreviewer.app
> ```

### Enabling in System Settings

If Finder still shows plain text after installing:
1. Open **System Settings → General → Login Items & Extensions → Quick Look** (`i` button) and enable **MD Previewer Quick Look** (disable competing `.md` preview extensions if another app claims `.md`).
2. Refresh Quick Look:
   ```bash
   qlmanage -r && killall QuickLookUIService
   ```

## Security & Offline Design

- All HTML is rendered offline with `Content-Security-Policy: default-src 'none'; img-src mdlocal: data:; style-src 'unsafe-inline'; font-src data:;` and document-level JavaScript disabled in `WKWebView` (`allowsContentJavaScript = false`).
- Remote `https://` images are blocked (no tracking pixels or outbound requests) and shown as clean alt-text placeholders instead of broken image icons.
- Local relative images (`./images/*.png`, `*.svg`, etc.) are streamed on demand via a token-based `mdlocal://` `WKURLSchemeHandler` with lazy loading, strict symlink-resolved containment inside the `.md` file's own folder, and automatic CoreGraphics downscaling to ≤1920px Retina to avoid Quick Look memory spikes.
- Raw HTML and unsafe URL schemes (`javascript:`, `vbscript:`, `data:text/html`, `file:`) are escaped or blocked via a strict allowlist.
- `Resources/Sandbox.entitlements` enables `com.apple.security.app-sandbox`, `com.apple.security.network.client` (required by macOS WebKit to spawn its out-of-process `WebContent` XPC helper; outbound network requests remain blocked by CSP), and `com.apple.security.temporary-exception.files.home-relative-path.read-only` (`["/"]`) for two bounded features under `~`: same-folder local images (symlink-resolved; `../` image traversal stays blocked by design) and home-bounded clickable relative Markdown links (restricted to Markdown extensions).

## Packaging & Release

```bash
# Native DMG + SHA-256
./scripts/build.sh --dmg

# Universal (arm64 + x86_64) signed & notarized DMG
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notarytool-profile" \
./scripts/build.sh --universal --dmg
```

Tagging `v<version>` matching `VERSION` triggers [.github/workflows/release.yml](.github/workflows/release.yml) to build a universal DMG and publish a GitHub Release.

## Architecture

| Path | Role |
| --- | --- |
| `Sources/MarkdownCore/` | `swift-markdown` (`cmark-gfm`) AST → HTML renderer + shared `WKWebView` loader |
| `Sources/MDQuickLookExtension/` | View-based `QLPreviewingController` (`MDQuickLook.appex`) |
| `Sources/MDPreviewerApp/` | Minimal SwiftUI host app required by macOS to register the extension |
| `scripts/fetch-assets.sh` | Downloads SHA-256-verified `mermaid.min.js` and `highlight.min.js` |
| `scripts/make-icon.swift` | Generates multi-resolution `Resources/AppIcon.icns` |
| `scripts/build.sh` | Builds, signs, installs, and packages `.dmg` releases |

## License

MIT — see [LICENSE](LICENSE) and [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
