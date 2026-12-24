# Installs BetterNotchOut with Homebrew: brew install --cask zakiaminn/tap/betternotchout
#
# This is the pattern. `Scripts/release.sh build` fills in the version and the checksum and puts the finished
# file into dist/; it belongs into Casks/ of github.com/zakiaminn/homebrew-tap. Homebrew's own collection only
# takes apps that Apple has notarized.
cask "betternotchout" do
  # The release this file installs.
  version "@VERSION@"
  # The disk image's checksum: Homebrew refuses anything else.
  sha256 "@SHA256@"

  # The same file as on the release page.
  url "https://github.com/zakiaminn/BetterNotchOut/releases/download/v#{version}/BetterNotchOut.dmg"
  # As people know it.
  name "BetterNotchOut"
  # In a few words.
  desc "Dynamic Island for the notch"
  # The website.
  homepage "https://zakiaminn.github.io/BetterNotchOut/"

  # Where newer versions show up; betas are left out.
  livecheck do
    # The repository above.
    url :url
    # Its newest ordinary release.
    strategy :github_latest
  end

  # The app looks for updates itself, if the user wants that.
  auto_updates true
  # The oldest macOS it runs on.
  depends_on macos: :sonoma

  # Into Applications.
  app "BetterNotchOut.app"

  # Quit it before it's replaced or removed.
  uninstall quit: "io.github.zakiaminn.betternotchout"

  # What `brew uninstall --zap` removes as well: settings, data and caches.
  zap trash: [
    "~/Library/Application Support/BetterNotchOut",
    "~/Library/Caches/io.github.zakiaminn.betternotchout",
    "~/Library/Caches/io.github.zakiaminn.betternotchout.updater",
    "~/Library/HTTPStorages/io.github.zakiaminn.betternotchout",
    "~/Library/HTTPStorages/io.github.zakiaminn.betternotchout.binarycookies",
    "~/Library/HTTPStorages/io.github.zakiaminn.betternotchout.updater",
    "~/Library/HTTPStorages/io.github.zakiaminn.betternotchout.updater.binarycookies",
    "~/Library/Preferences/io.github.zakiaminn.betternotchout.plist",
    "~/Library/Preferences/io.github.zakiaminn.betternotchout.updater.plist",
    "~/Library/Saved Application State/io.github.zakiaminn.betternotchout.savedState",
    "~/Library/Saved Application State/io.github.zakiaminn.betternotchout.updater.savedState",
    "~/Library/WebKit/io.github.zakiaminn.betternotchout",
  ]

  # What people have to know.
  caveats <<~EOS
    Apple hasn't notarized BetterNotchOut, so macOS blocks it the first time. Open it once,
    then allow it in System Settings → Privacy & Security → Open Anyway.

    To remove everything, uninstall it from inside the app first (Settings → Backup & Reset):
    only the app can take back its lines in ~/.zshrc and in the settings of Claude Code and
    Codex, and its Keychain entries.
  EOS
end
