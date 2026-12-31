#!/usr/bin/env bash
# Builds a release and puts it on GitHub.
#
# Usage:
#   Scripts/release.sh build            build dist/BetterNotchOut.dmg from the public repo's main
#   Scripts/release.sh build --local    the same from this checkout's last commit, to try things out
#   Scripts/release.sh publish          put the built disk image on GitHub Releases
#
# A version like 1.1.0-beta.1 is a beta: it's published as a pre-release, and only people who turned betas on
# are offered it.
#
# A release is always built from a fresh copy of the public repo, so what people download is
# exactly the source they can read. `publish` refuses a --local build.
#
# Releases aren't notarized by Apple. They're signed with the maintainer's own certificate (see
# Scripts/make-signing-cert.sh), and users allow the app once in System Settings.
#
# Updates are signed with a second key, Sparkle's (docs/adr/0012). Its private half is in the maintainer's
# keychain; BNO_SPARKLE_KEY_FILE names a file with another one, for tests. Its public half is in
# Config/App.xcconfig or in BNO_SPARKLE_PUBLIC_KEY. Without a public key the app is built all the same and says
# that updates aren't set up; publishing it needs `publish --without-updates`.

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail

# The repository root, wherever the script is called from.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The public repo: where the source comes from and where releases go.
REPO="zakiaminn/BetterNotchOut"
# The certificate to sign with; a test can name another one, or "-" for a signature without any (--local only).
IDENTITY="${BNO_SIGNING_IDENTITY:-BetterNotchOut Release}"
# The released app's identifier. Permissions and settings belong to it, so it never changes; builds
# from source have another one (Config/App.xcconfig).
BUNDLE_ID="io.github.zakiaminn.betternotchout"
# Finished files go here (gitignored).
DIST="$ROOT/dist"
# The disk image. Its name never changes, so releases/latest/download/BetterNotchOut.dmg always works.
DMG="$DIST/BetterNotchOut.dmg"
# What the last build was made from, for publish.
INFO="$DIST/build-info"
# The list of versions the updater reads.
APPCAST="$DIST/appcast.xml"
# Where that list is online: always at the newest ordinary release, betas or not.
FEED="https://github.com/$REPO/releases/latest/download/appcast.xml"

# Prints a section heading so the log is easy to scan.
step() {
    # A marker plus the heading.
    printf '\n==> %s\n' "$1"
}

# Prints an error and stops.
fail() {
    # To stderr.
    echo "error: $1" >&2
    # Stop.
    exit 1
}

# Prints one version's part of a changelog, without its heading.
# $1 is the changelog, $2 the version.
changes() {
    # Print from the line after "## <version>" up to the next "## ".
    awk -v heading="## $2" '$0 == heading { on = 1; next } /^## / { on = 0 } on' "$1"
}

# Builds, signs and checks the disk image. $1 is "--local" or empty.
build() {
    # Where the source comes from.
    local source="https://github.com/$REPO.git"
    # How publish can tell the two kinds of build apart.
    local origin="public"
    # A trial build uses this checkout instead.
    if [[ "${1:-}" == "--local" ]]; then
        # Its last commit; uncommitted changes aren't in it.
        source="$ROOT"
        # Remember that.
        origin="local"
    # Nothing else is understood.
    elif [[ -n "${1:-}" ]]; then
        # Say so.
        fail "unknown option $1"
    fi

    # Every code-signing certificate on this Mac (self-signed ones count as not trusted, which is fine).
    local identities
    # Read all of it before searching.
    identities="$(security find-identity -p codesigning)"
    # Without the release certificate there's nothing to sign with. A trial can do without.
    [[ "$identities" == *"\"$IDENTITY\""* || ( "$IDENTITY" == - && "$origin" == local ) ]] \
        || fail "no certificate named \"$IDENTITY\" (run Scripts/make-signing-cert.sh once)"

    # A scratch folder outside the home folder, so no personal path ends up inside the app.
    WORK="$(mktemp -d /private/tmp/betternotchout-release.XXXXXX)"
    # Delete it however the script ends.
    trap 'rm -rf "$WORK"' EXIT

    # Get the source.
    step "source ($origin)"
    # All of main's history, because the build number counts its commits.
    git clone --quiet "$source" "$WORK/source"
    # Work inside the copy from here on.
    cd "$WORK/source"
    # The commit being built.
    local commit
    # Its full hash.
    commit="$(git rev-parse HEAD)"
    # The public copy has no helper; a local one leaves it out to match.
    rm -rf Helper
    # And never asks project.yml for it.
    unset BNO_HELPER
    # The version users see, from project.yml.
    local version
    # The value after MARKETING_VERSION.
    version="$(sed -nE 's/^ *MARKETING_VERSION: *"?([0-9][0-9a-z.-]*)"? *$/\1/p' project.yml)"
    # It has to look like 1.2.3 or 1.2.3-beta.4.
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] \
        || fail "project.yml has no version like 1.2.3 or 1.2.3-beta.4 (found \"$version\")"
    # A build number that goes up with every commit.
    local number
    # How many commits led here.
    number="$(git rev-list --count HEAD)"
    # What changed, for the release notes.
    local notes
    # This version's part of the changelog.
    notes="$(changes CHANGELOG.md "$version")"
    # A release without notes is a mistake.
    [[ -n "${notes//[[:space:]]/}" ]] || fail "CHANGELOG.md has nothing under \"## $version\""
    # Settings for xcodebuild that only some builds have.
    local extra=()
    # Another public key than the one in Config/App.xcconfig.
    [[ -z "${BNO_SPARKLE_PUBLIC_KEY:-}" ]] || extra+=("BNO_SPARKLE_PUBLIC_KEY=$BNO_SPARKLE_PUBLIC_KEY")
    # Show what's being built.
    echo "BetterNotchOut $version ($number) from ${commit:0:7}"
    # The keeper has to be the same in every release, or macOS asks everybody who updates for their Mac's password
    # (docs/adr/0014). If it has to be another one, BNO_NEW_KEEPER=yes says that somebody has thought about it.
    step "keeper"
    # Finished, and made from its source.
    Scripts/check-keeper.sh
    # The one that was in the last release.
    Scripts/check-keeper.sh --released

    # Xcode remembers the features package by its text and can miss new feature folders; a line only
    # this build has makes it look again.
    printf '\n// Release %s, built %s.\n' "$version" "$(date +%s)" >> Packages/Features/Package.swift

    # Generate the Xcode project.
    step "xcodegen generate"
    # Quiet: only errors.
    xcodegen generate --quiet

    # A universal archive: unlike a plain build, it's stripped and keeps its debug symbols apart.
    step "xcodebuild archive (arm64 + x86_64)"
    # Signed ad hoc for now, whatever this Mac's own settings say; the real signature comes next.
    # SwiftTerm's build plugin is allowed here, since nobody is there to click, and its Metal shader is
    # left out, since we don't use it (docs/adr/0008).
    xcodebuild \
        -skipPackagePluginValidation \
        -project BetterNotchOut.xcodeproj \
        -scheme BetterNotchOut \
        -configuration Release \
        -derivedDataPath "$WORK/derived" \
        -destination 'generic/platform=macOS' \
        -archivePath "$WORK/BetterNotchOut.xcarchive" \
        -quiet \
        EXCLUDED_SOURCE_FILE_NAMES=Shaders.metal \
        CODE_SIGN_IDENTITY=- \
        CODE_SIGN_STYLE=Manual \
        DEVELOPMENT_TEAM= \
        BNO_BUNDLE_ID="$BUNDLE_ID" \
        CURRENT_PROJECT_VERSION="$number" \
        ${extra[@]+"${extra[@]}"} \
        archive

    # The folder that becomes the disk image.
    local image="$WORK/image"
    # Make it.
    mkdir "$image"
    # Copy the app in with its attributes.
    ditto "$WORK/BetterNotchOut.xcarchive/Products/Applications/BetterNotchOut.app" "$image/BetterNotchOut.app"
    # The app inside it.
    local app="$image/BetterNotchOut.app"

    # Sign from the inside out. The keeper isn't signed here: it has the signature it was finished with, which never
    # changes.
    step "sign with \"$IDENTITY\""
    # The library perl loads for Now Playing.
    codesign --force --sign "$IDENTITY" --options runtime --timestamp=none \
        "$app/Contents/Frameworks/libBNOMediaAdapter.dylib"
    # The updater inside the app, and Sparkle inside that.
    local updater="$app/Contents/Helpers/BetterNotchOut Updater.app"
    # Sparkle's own programs and files.
    local sparkle="$updater/Contents/Frameworks/Sparkle.framework"
    # The installer, its progress window, and the framework around them.
    local part
    # From the inside out.
    for part in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle"; do
        # The same certificate for everything.
        codesign --force --sign "$IDENTITY" --options runtime --timestamp=none "$part"
    done
    # The updater, which may load Sparkle.
    codesign --force --sign "$IDENTITY" --options runtime --timestamp=none \
        --entitlements App/Updater/Updater.entitlements "$updater"
    # The app itself, with its entitlements.
    codesign --force --sign "$IDENTITY" --options runtime --timestamp=none \
        --entitlements App/BetterNotchOut.entitlements "$app"

    # Check what people will run.
    step "checks"
    # Nothing is missing or changed, at any depth.
    codesign --verify --deep --strict "$app"
    # How macOS will recognize the app after an update.
    local requirement
    # codesign prints it after "designated =>".
    requirement="$(codesign -d -r- "$app" 2>/dev/null | sed -n 's/^designated => //p')"
    # Show it.
    echo "requirement: $requirement"
    # A signature without a certificate only ever names this exact build.
    if [[ "$IDENTITY" != - ]]; then
        # It must name the certificate, not this exact build, or permissions won't survive updates.
        [[ "$requirement" == *"certificate leaf"* ]] || fail "the signature isn't tied to the certificate"
        # It must name the released app too, or an update would start without permissions and settings.
        [[ "$requirement" == "identifier \"$BUNDLE_ID\" "* ]] || fail "the app isn't signed as $BUNDLE_ID"
    fi
    # The signature's details.
    local signature
    # Printed on stderr.
    signature="$(codesign -dv "$app" 2>&1)"
    # The hardened runtime must be on: "(runtime)", or "(adhoc,runtime)" in a trial.
    [[ "$signature" == *"runtime)"* ]] || fail "hardened runtime is off"
    # The main program.
    local program="$app/Contents/MacOS/BetterNotchOut"
    # The architectures in it.
    local archs
    # Ask lipo.
    archs="$(lipo -archs "$program")"
    # Show them.
    echo "architectures: $archs"
    # Both kinds of Mac must be covered.
    [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || fail "expected arm64 and x86_64"
    # Sparkle stays out of the app itself (docs/adr/0012).
    Scripts/check-updater.sh "$app"
    # The keeper came through unchanged, and it answers this app.
    Scripts/check-keeper.sh "$app"
    # No language gets out that isn't on the list (docs/adr/0013).
    /usr/bin/python3 Scripts/languages.py verify "$app"
    # The helper's source isn't public, so it must not be in a public release.
    [[ ! -e "$app/Contents/Library/LaunchServices" ]] || fail "the helper is in the app"
    # Every feature has to be in it.
    local folder missing=""
    # Each one's folder of texts and pictures becomes a bundle of its own in the app.
    for folder in Packages/Features/Sources/*/Resources; do
        # The feature's name.
        folder="$(basename "$(dirname "$folder")")"
        # Collect the ones that aren't there.
        [[ -d "$app/Contents/Resources/Features_$folder.bundle" ]] || missing+=" $folder"
    done
    # Xcode left some out.
    [[ -z "$missing" ]] || fail "features missing from the app:$missing"
    # Files that mention somebody's home folder.
    local personal
    # Text and binaries alike; no match is the good case.
    personal="$(grep -rlaE '/Users/[A-Za-z0-9._-]+/' "$app" || true)"
    # Paths on the build Mac are nobody else's business.
    [[ -z "$personal" ]] || fail "a home folder path is inside: ${personal//$app\//}"

    # Make the disk image.
    step "disk image"
    # A shortcut to drag the app onto.
    ln -s /Applications "$image/Applications"
    # How to open an app Apple hasn't checked, next to the app.
    cp Scripts/first-launch.txt "$image/How to open it.txt"
    # Start from an empty dist folder.
    rm -rf "$DIST"
    # Make it again.
    mkdir "$DIST"
    # LZMA compression: the smallest, and readable by every macOS the app supports.
    hdiutil create -quiet -volname BetterNotchOut -srcfolder "$image" -format ULMO "$DMG"
    # Check its checksums.
    hdiutil verify -quiet "$DMG"
    # The symbols to read crash reports with; kept here, not published.
    ditto -c -k --keepParent "$WORK/BetterNotchOut.xcarchive/dSYMs" "$DIST/symbols-$version-$number.zip"
    # From inside dist, so the checksum file holds a bare name.
    cd "$DIST"
    # What people can compare their download with.
    shasum -a 256 BetterNotchOut.dmg > BetterNotchOut.dmg.sha256

    # The release page's text.
    {
        # What changed.
        printf '%s\n\n' "$(sed -e '/./,$!d' <<< "$notes")"
        # How to open it, as the disk image says it.
        printf '## First launch\n\n%s\n\n' "$(tail -n +3 "$WORK/source/Scripts/first-launch.txt")"
        # The checksum.
        printf '## Checksum\n\n```\n%s\n```\n' "$(cat BetterNotchOut.dmg.sha256)"
    } > notes.md
    # The list of versions, if this build can update itself.
    appcast "$app" "$version" "$number" "$WORK"
    # The file for Homebrew.
    cask "$version" "$WORK/source/Scripts/homebrew/betternotchout.rb"
    # For publish: where it came from, the commit and the version.
    printf '%s %s %s\n' "$origin" "$commit" "$version" > "$INFO"

    # Done.
    step "built $DMG"
    # Sizes of the app and the download.
    du -sh "$app" "$DMG" | sed "s#$image/##; s#$DIST/##"
}

# Writes and signs the list of versions for the updater. $1 is the app, $2 its version, $3 its build number and
# $4 the scratch folder.
appcast() {
    # The public key inside the app.
    local key
    # Written by Xcode from Config/App.xcconfig or BNO_SPARKLE_PUBLIC_KEY.
    key="$(plutil -extract SUPublicEDKey raw "$1/Contents/Info.plist")"
    # None: the app says that updates aren't set up.
    if [[ -z "$key" ]]; then
        # Not an error, but nobody should miss it.
        echo "note: no public key, so this build can't update itself and there is no appcast"
        # Nothing to write.
        return
    fi
    # For the log.
    step "appcast"
    # Sparkle's tool, which came with the package.
    local tool="$4/derived/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
    # The maintainer's key in the keychain, or a file with another one.
    local from=()
    # For tests.
    [[ -z "${BNO_SPARKLE_KEY_FILE:-}" ]] || from=(--ed-key-file "$BNO_SPARKLE_KEY_FILE")
    # The disk image's signature.
    local signature
    # Only the signature itself.
    signature="$("$tool" ${from[@]+"${from[@]}"} -p "$DMG")"
    # Signed with the wrong key, every update would fail, and only after people have this version.
    swift "$4/source/Scripts/verify-update.swift" "$DMG" "$signature" "$key" \
        || fail "the private key doesn't belong to the public key in the app"
    # What's online now; nothing before the first release with an updater.
    curl --fail --silent --location --output "$4/old.xml" "$FEED" || rm -f "$4/old.xml"
    # This version's part of the changelog, without the first-launch text.
    changes "$4/source/CHANGELOG.md" "$2" > "$4/changes.md"
    # Betas are marked.
    local beta=()
    # By their version.
    [[ "$2" != *-beta.* ]] || beta=(--beta)
    # The list.
    "$4/source/Scripts/appcast.py" --old "$4/old.xml" --out "$APPCAST" --version "$2" --build "$3" \
        --url "https://github.com/$REPO/releases/download/v$2/BetterNotchOut.dmg" \
        --length "$(stat -f %z "$DMG")" --signature "$signature" --notes "$4/changes.md" \
        --bundle-id "$BUNDLE_ID" ${beta[@]+"${beta[@]}"}
    # Signed as a whole, so nobody else can change its words or links.
    "$tool" ${from[@]+"${from[@]}"} "$APPCAST"
}

# Writes the file for Homebrew. $1 is the version, $2 the pattern.
cask() {
    # Betas aren't offered there: a cask has one version for everybody.
    [[ "$1" != *-beta.* ]] || return 0
    # The disk image's checksum, without its name.
    local sum
    # As publish checks it.
    sum="$(cut -d ' ' -f 1 "$DIST/BetterNotchOut.dmg.sha256")"
    # An app that can't update itself has to be updated by Homebrew.
    local updates=()
    # Without the line that says it can, and the comment above it.
    [[ -f "$APPCAST" ]] || updates=(-e '/looks for updates itself/d' -e '/^  auto_updates /d')
    # Without the comment about being a pattern, too.
    sed -e '2,5d' -e "s/@VERSION@/$1/" -e "s/@SHA256@/$sum/" ${updates[@]+"${updates[@]}"} "$2" \
        > "$DIST/betternotchout.rb"
}

# Puts the built disk image on GitHub Releases. $1 is "--without-updates" or empty.
publish() {
    # There has to be one.
    [[ -f "$DMG" && -f "$INFO" ]] || fail "nothing built yet (run Scripts/release.sh build)"
    # Where it came from, its commit and its version.
    local origin commit version
    # Read them.
    read -r origin commit version < "$INFO"
    # A trial build may hold changes nobody can read.
    [[ "$origin" == "public" ]] || fail "this is a --local build; run Scripts/release.sh build first"
    # The disk image is still the one that was checked.
    (cd "$DIST" && shasum --quiet -a 256 -c BetterNotchOut.dmg.sha256) || fail "the disk image changed since it was built"
    # People who install a version that can't update itself have to do the next one by hand.
    if [[ ! -f "$APPCAST" && "${1:-}" != "--without-updates" ]]; then
        # Say how to go on.
        fail "this build can't update itself; set the public key, or use publish --without-updates"
    fi
    # A version is released once.
    if gh release view "v$version" --repo "$REPO" >/dev/null 2>&1; then
        # Say what to do.
        fail "v$version is already out; raise MARKETING_VERSION in project.yml"
    fi
    # What goes up.
    local files=("$DMG" "$DIST/BetterNotchOut.dmg.sha256")
    # A beta.
    if [[ "$version" == *-beta.* ]]; then
        # Tag the commit it was built from and upload the files.
        step "publish v$version (beta)"
        # A pre-release: "latest" and its download link stay with the newest ordinary version.
        gh release create "v$version" --repo "$REPO" --target "$commit" --title "BetterNotchOut $version" \
            --notes-file "$DIST/notes.md" --prerelease "${files[@]}"
        # The list is read from the newest ordinary release, so the new one goes there.
        if [[ -f "$APPCAST" ]]; then
            # Which one that is.
            local latest
            # Ask GitHub.
            latest="$(gh release view --repo "$REPO" --json tagName --jq .tagName)"
            # In place of the old list.
            gh release upload "$latest" --repo "$REPO" --clobber "$APPCAST"
        fi
        # Done.
        return
    fi
    # The list goes with an ordinary release.
    [[ ! -f "$APPCAST" ]] || files+=("$APPCAST")
    # Tag the commit it was built from and upload the files.
    step "publish v$version"
    # A normal release, not a pre-release: GitHub's "latest" link skips those.
    gh release create "v$version" \
        --repo "$REPO" \
        --target "$commit" \
        --title "BetterNotchOut $version" \
        --notes-file "$DIST/notes.md" \
        "${files[@]}"
    # Homebrew has a repository of its own.
    echo "for Homebrew: copy dist/betternotchout.rb to Casks/ in github.com/zakiaminn/homebrew-tap and push it"
}

# What to do.
case "${1:-}" in
    # Build, with an optional --local.
    build) build "${2:-}" ;;
    # Publish the last build.
    publish) publish "${2:-}" ;;
    # Anything else: print the usage lines at the top of this file.
    *) sed -n '4,7p' "${BASH_SOURCE[0]}" >&2; exit 2 ;;
esac
