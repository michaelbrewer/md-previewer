cask "md-previewer" do
  version "1.0.0"
  sha256 :no_check # Replace with the SHA-256 from MDPreviewer-<version>.dmg.sha256 on release

  url "https://github.com/michaelbrewer/md-previewer/releases/download/v#{version}/MDPreviewer-#{version}.dmg"
  name "MD Previewer"
  desc "Offline macOS Quick Look extension for formatted Markdown, Mermaid, and syntax highlighting"
  homepage "https://github.com/michaelbrewer/md-previewer"

  depends_on macos: ">= :sonoma"

  app "MDPreviewer.app"

  caveats <<~EOS
    To activate the Finder Quick Look extension:
      1. Open MDPreviewer.app once to register the extension.
      2. Enable "MD Previewer Quick Look" in:
         System Settings → General → Login Items & Extensions → Quick Look
      3. If Finder still shows plain text, run: qlmanage -r
  EOS

  zap trash: [
    "~/Library/Containers/io.github.michaelbrewer.md-previewer",
    "~/Library/Containers/io.github.michaelbrewer.md-previewer.quicklook",
  ]
end
