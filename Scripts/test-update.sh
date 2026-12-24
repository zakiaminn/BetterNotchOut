#!/usr/bin/env bash
# Tries the updater from end to end, without the network, the real key or the real app (docs/adr/0012).
#
# Usage: Scripts/test-update.sh <a built BetterNotchOut.app>
#
# A small stand-in app gets the built updater, a key that's thrown away and a list of versions on this Mac. Then
# it's updated the way "Install updates by itself" does it, which needs no clicks: found, loaded, checked and
# installed when the stand-in quits. After that come the updates that must be refused.

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail

# The repository root, wherever the script is called from.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The built app the updater comes from.
BUILT="${1:?usage: test-update.sh <BetterNotchOut.app>}"
# The updater's name.
NAME="BetterNotchOut Updater"
# The stand-in's identifier; no app has it.
ID="io.github.zakiaminn.betternotchout.updatetest"
# Sparkle's tool, from where Xcode put the package.
TOOL="$(find "$ROOT/build" -path '*artifacts/sparkle/Sparkle/bin/sign_update' -not -path '*old_dsa*' | head -1)"
# Without it nothing can be signed.
[[ -x "$TOOL" ]] || { echo "error: no sign_update under build/ (build the app with Xcode first)" >&2; exit 1; }

# Everything happens in here.
WORK="$(mktemp -d /private/tmp/betternotchout-update.XXXXXX)"
# The web server's process.
SERVER=""

# Takes everything away again, however the script ends.
cleanup() {
    # The web server.
    [[ -z "$SERVER" ]] || kill "$SERVER" 2>/dev/null || true
    # The stand-in, the updater and Sparkle's installer; all of them run from this folder or its cache.
    pkill -f "$WORK" 2>/dev/null || true
    # The cache Sparkle made for the stand-in.
    pkill -f "$HOME/Library/Caches/$ID" 2>/dev/null || true
    # The cache itself, and what the web loader left.
    rm -rf "$HOME/Library/Caches/$ID" "$HOME/Library/Caches/$ID.updater" "$HOME/Library/HTTPStorages/$ID.updater"
    # The settings Sparkle wrote.
    defaults delete "$ID" >/dev/null 2>&1 || true
    # The updater's own.
    defaults delete "$ID.updater" >/dev/null 2>&1 || true
    # The empty files macOS leaves of both.
    rm -f "$HOME/Library/Preferences/$ID.plist" "$HOME/Library/Preferences/$ID.updater.plist"
    # The folder.
    rm -rf "$WORK"
}
# Always.
trap cleanup EXIT

# Prints an error and stops.
fail() {
    # To stderr.
    echo "error: $1" >&2
    # Stop.
    exit 1
}

# A key pair that nobody will ever use again.
swift - "$WORK/private" "$WORK/public" <<'SWIFT'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try Data(key.rawRepresentation.base64EncodedString().utf8).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
try Data(key.publicKey.rawRepresentation.base64EncodedString().utf8).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
SWIFT
# A second one, for the updates that must be refused.
swift - "$WORK/other" <<'SWIFT'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try Data(key.rawRepresentation.base64EncodedString().utf8).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
SWIFT
# Where the list of versions will be.
mkdir "$WORK/web"
# A port that's free now.
PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
# Only for this Mac.
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$WORK/web" >"$WORK/web.log" 2>&1 &
# To stop it.
SERVER=$!

# The stand-in: an app without windows that waits until it's asked to quit.
cat > "$WORK/main.swift" <<'SWIFT'
import AppKit
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
SWIFT
# One program for all versions.
swiftc -o "$WORK/standin" "$WORK/main.swift"

# Makes a version of the stand-in. $1 is the folder, $2 the build number.
make_app() {
    # The app.
    local app="$1/StandIn.app"
    # Its folders.
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
    # Its program.
    cp "$WORK/standin" "$app/Contents/MacOS/StandIn"
    # The keys Sparkle reads, as they are in the real app.
    cp "$BUILT/Contents/Info.plist" "$app/Contents/Info.plist"
    # Its own values.
    plutil -replace CFBundleIdentifier -string "$ID" "$app/Contents/Info.plist"
    # Its program's name.
    plutil -replace CFBundleExecutable -string StandIn "$app/Contents/Info.plist"
    # Its name.
    plutil -replace CFBundleName -string StandIn "$app/Contents/Info.plist"
    # Its version.
    plutil -replace CFBundleShortVersionString -string "$2.0.0" "$app/Contents/Info.plist"
    # What Sparkle compares.
    plutil -replace CFBundleVersion -string "$2" "$app/Contents/Info.plist"
    # The list on this Mac.
    plutil -replace SUFeedURL -string "http://127.0.0.1:$PORT/appcast.xml" "$app/Contents/Info.plist"
    # The key that's thrown away.
    plutil -replace SUPublicEDKey -string "$(cat "$WORK/public")" "$app/Contents/Info.plist"
    # The real updater.
    ditto "$BUILT/Contents/Helpers/$NAME.app" "$app/Contents/Helpers/$NAME.app"
    # Under the stand-in's name.
    plutil -replace CFBundleIdentifier -string "$ID.updater" "$app/Contents/Helpers/$NAME.app/Contents/Info.plist"
    # It may load from this Mac without encryption.
    plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking": true}' \
        "$app/Contents/Helpers/$NAME.app/Contents/Info.plist"
    # Signed again, ad hoc.
    codesign --force --sign - --options runtime --entitlements "$ROOT/App/Updater/Updater.entitlements" \
        "$app/Contents/Helpers/$NAME.app" 2>/dev/null
    # The stand-in too.
    codesign --force --sign - --options runtime "$app" 2>/dev/null
}

# Puts a version online. $1 is its build number, $2 the key for the program, $3 the key for the list, $4 the app
# the list is for, and the rest goes to appcast.py.
offer() {
    # The version.
    rm -rf "$WORK/new" && make_app "$WORK/new" "$1"
    # Packed the way Finder does it.
    ditto -c -k --keepParent "$WORK/new/StandIn.app" "$WORK/web/$1.zip"
    # Some notes.
    echo "- Version $1" > "$WORK/notes.md"
    # The list.
    "$ROOT/Scripts/appcast.py" --old "$WORK/none" --out "$WORK/web/appcast.xml" --version "$1.0.0" --build "$1" \
        --url "http://127.0.0.1:$PORT/$1.zip" --length "$(stat -f %z "$WORK/web/$1.zip")" \
        --signature "$("$TOOL" --ed-key-file "$2" -p "$WORK/web/$1.zip")" --notes "$WORK/notes.md" \
        --bundle-id "$4" "${@:5}"
    # Signed, unless the test wants it otherwise.
    [[ -z "$3" ]] || "$TOOL" --ed-key-file "$3" "$WORK/web/appcast.xml" >/dev/null
}

# Starts version 1, lets the updater look once, quits version 1 and prints the version that's there afterwards.
# $@ goes to the updater.
update() {
    # A fresh version 1.
    rm -rf "$WORK/installed" "$HOME/Library/Caches/$ID" && make_app "$WORK/installed" 1
    # Its place.
    local app="$WORK/installed/StandIn.app"
    # Running.
    open -g "$app"
    # The updater looks, loads, checks and hands over to the installer; then it ends.
    open -g -W "$app/Contents/Helpers/$NAME.app" --args "$@"
    # The stand-in quits.
    pkill -f "$app/Contents/MacOS/StandIn" || true
    # The installer has a few seconds. If nothing was accepted, nothing changes.
    local tries
    # Half a second each.
    for tries in {1..20}; do
        # Installed.
        [[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist" 2>/dev/null)" == 1 ]] || break
        # No installer is at work, so nothing will come.
        [[ "$tries" -lt 4 ]] || pgrep -f "Caches/$ID|$WORK.*Autoupdate" >/dev/null || break
        # Again.
        sleep 0.5
    done
    # What's there now.
    plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"
}

# Compares what's installed with what should be. $1 says what's tried, $2 is what should be there, the rest goes
# to the updater.
expect() {
    # What's there afterwards.
    local found
    # As it is.
    found="$(update "${@:3}")"
    # The same, or not.
    [[ "$found" == "$2" ]] || fail "$1: version $found is installed, expected $2"
    # Fine.
    echo "ok: $1"
}

# A proper update.
offer 2 "$WORK/private" "$WORK/private" "$ID"
# Installed.
expect "an update is installed when the app quits" 2 --quiet --automatic
# It's still signed.
codesign --verify --deep --strict "$WORK/installed/StandIn.app" || fail "the installed app's signature is broken"
# Skipped by the user.
defaults write "$ID" SUSkippedVersion 2
# Not offered.
expect "a skipped version stays away" 1 --quiet --automatic
# Not skipped any more.
defaults delete "$ID" SUSkippedVersion

# A beta.
offer 3 "$WORK/private" "$WORK/private" "$ID" --beta
# For others.
expect "a beta isn't offered to everyone" 1 --quiet --automatic
# For those who want it.
expect "a beta is installed for those who want betas" 3 --quiet --automatic --betas

# A program signed by someone else.
offer 4 "$WORK/other" "$WORK/private" "$ID"
# Refused.
expect "a program with the wrong signature is refused" 1 --quiet --automatic
# A list signed by someone else.
offer 5 "$WORK/private" "$WORK/other" "$ID"
# Refused.
expect "a list with the wrong signature is refused" 1 --quiet --automatic
# A list without a signature.
offer 6 "$WORK/private" "" "$ID"
# Refused.
expect "a list without a signature is refused" 1 --quiet --automatic
# A list for another app.
offer 7 "$WORK/private" "$WORK/private" "com.example.other"
# Refused.
expect "a list for another app is refused" 1 --quiet --automatic
