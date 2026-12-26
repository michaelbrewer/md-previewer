cask "md-previewer" do
  version "1.0.0"
  sha256 "786f71784f5e1947f035e20fea93556599f8135ae8f0f355ccb203056bacf985"

  url "https://github.com/michaelbrewer/md-previewer/releases/download/v#{version}/MDPreviewer-#{version}.dmg"
  name "MD Previewer"
  desc "Offline Quick Look extension for formatted Markdown, Mermaid, and code"
  homepage "https://github.com/michaelbrewer/md-previewer"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "MDPreviewer.app"

  zap trash: [
    "~/Library/Containers/io.github.michaelbrewer.md-previewer",
    "~/Library/Containers/io.github.michaelbrewer.md-previewer.quicklook",
  ]

  caveats <<~EOS
    Ad-hoc signed releases are quarantined by macOS Gatekeeper. Clear the
    quarantine flag before opening the app:
      xattr -dr com.apple.quarantine /Applications/MDPreviewer.app

    To activate the Finder Quick Look extension:
      1. Open MDPreviewer.app once to register the extension.
      2. Enable "MD Previewer Quick Look" in:
         System Settings → General → Login Items & Extensions → Quick Look
      3. If Finder still shows plain text, run:
         qlmanage -r && killall QuickLookUIService
  EOS
end
