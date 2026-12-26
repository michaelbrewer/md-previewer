cask "md-previewer" do
  version "1.0.1"
  sha256 "a03642e850ddf1ac18893f34b8291198f92c75e7cf1ad32f93ace2eeb701b5cf"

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
