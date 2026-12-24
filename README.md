---
title: MD Previewer
platform: macOS 14+
license: MIT
---

# MD Previewer

A fast, offline macOS Quick Look extension that formats Markdown files cleanly when you press <kbd>Space</kbd> in Finder.

> [!TIP]
> Press <kbd>Space</kbd> on this `README.md` in Finder to see formatted headings, a collapsible Table of Contents, read-only checklists, copyable syntax-highlighted code blocks, and Mermaid diagrams.

## Features

- [x] **GitHub Flavored Markdown** — tables with alignment, read-only checklists (including nested lists), strikethrough, autolinks, and GitHub callouts (`NOTE`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`)
- [x] **Collapsible Table of Contents & Heading Anchors** — auto-generated `Contents` outline on documents with 3+ headings and working `#section` jump links
- [x] **Hover Copy Button on Code Blocks** — one-click copy straight to the macOS clipboard
- [x] **Offline Mermaid Diagrams** — flowcharts, sequence diagrams, ER diagrams, and subgraphs rendered locally with Mermaid 11
- [x] **Offline Syntax Highlighting** — Highlight.js 11 (`bash`, `java`, `swift`, `typescript`/`tsx`, `python`, `sql`, `yaml`, `json`, `go`, `rust`, `c#`, etc.) plus custom `tf`/`hcl` (Terraform) and `dockerfile` grammars
- [x] **Common GitHub README HTML** — strips `<!-- comments -->` and safely renders `<details>`, `<summary>`, `<kbd>`, `<br>`, `<sub>`, and `<sup>` while keeping all other raw HTML escaped
- [x] **Automatic Light & Dark Mode** — follows macOS system appearance for typography, syntax colors, and Mermaid diagrams
- [x] **YAML Front Matter** — rendered as a clean metadata header card

## Preview Example

```tf
resource "aws_s3_bucket" "docs" {
  bucket        = "md-previewer-docs-${var.env}"
  force_destroy = false
}
```

```mermaid
flowchart LR
  MD[Markdown file] --> QL[MDQuickLook.appex]
  QL --> HTML[swift-markdown + Highlight.js]
  HTML --> SVG[Offline Mermaid SVG]
```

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

Once a GitHub Release is published, you can install directly via this repository's Homebrew Cask ([Casks/md-previewer.rb](Casks/md-previewer.rb)):

```bash
brew tap michaelbrewer/md-previewer https://github.com/michaelbrewer/md-previewer
brew install --cask md-previewer
```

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

- All HTML is rendered offline with `Content-Security-Policy: default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:;`.
- Raw HTML and unsafe URL schemes (`javascript:`, `vbscript:`, `data:text/html`, `file:`) are escaped or blocked via a strict allowlist.
- `Resources/Sandbox.entitlements` enables `com.apple.security.app-sandbox` and `com.apple.security.network.client` solely because macOS WebKit refuses to spawn its out-of-process `WebContent` XPC helper inside a sandboxed Quick Look extension without it; the document CSP blocks all outbound requests.

## Packaging & Release

```bash
# Native DMG + SHA-256
./scripts/build.sh --dmg

# Universal (arm64 + x86_64) signed & notarized DMG
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notarytool-profile" \
./scripts/build.sh --universal --dmg
```

A Homebrew Cask template is included at [Casks/md-previewer.rb](Casks/md-previewer.rb). Tagging `v<version>` matching `VERSION` triggers [.github/workflows/release.yml](.github/workflows/release.yml) to build a universal DMG and publish a GitHub Release.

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
