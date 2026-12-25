#!/usr/bin/env bash
# Checks the keeper, the small program that holds the app's secrets (docs/adr/0014). Its file must be the same in
# every release: with another one, macOS asks everybody who updates for their Mac's password, once for every secret.
#
# Usage:
#   Scripts/check-keeper.sh                          check the finished one in this repository
#   Scripts/check-keeper.sh --released               check that it's the one that was in the last release
#   Scripts/check-keeper.sh <BetterNotchOut.app>     check that this app has the same one, and may use it
#   Scripts/check-keeper.sh --record                 print the record for a new one (Scripts/make-keeper.sh)

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail

# The repository root, wherever the script is called from.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The keeper's package.
KEEPER="$ROOT/Packages/Keeper"
# The file's name.
NAME="BetterNotchOut Keeper.xpc"
# The finished one.
SIGNED="$KEEPER/Signed/$NAME"
# Its program.
PROGRAM="$SIGNED/Contents/MacOS/BetterNotchOut Keeper"

# Prints an error and stops.
fail() {
    # To stderr.
    echo "error: $1" >&2
    # Where to read on.
    echo "       (docs/adr/0014, \"The day it has to change\")" >&2
    # Stop.
    exit 1
}

# Prints the hash macOS knows the program by, for one kind of processor. $1 is the kind.
identity() {
    # codesign prints it on stderr.
    codesign -dvvv --arch "$1" "$SIGNED" 2>&1 | sed -n 's/^CDHash=//p'
}

# Prints what this Mac would build it with.
tools() {
    # The compiler, in one line, and the SDK.
    echo "$(swiftc --version 2>/dev/null | sed -n 1p) SDK $(xcrun --sdk macosx --show-sdk-build-version)"
}

# Prints the record of the finished one.
record() {
    # What it's made from, whatever the folder is called. Names count too.
    echo "source: $(cd "$KEEPER" && find Sources Service -type f ! -name .DS_Store | LC_ALL=C sort \
        | while read -r file; do shasum -a 256 "$file"; done | shasum -a 256 | cut -d ' ' -f 1)"
    # What macOS knows it by.
    echo "arm64: $(identity arm64)"
    # The same for Intel.
    echo "x86_64: $(identity x86_64)"
}

# A new one was made.
if [[ "${1:-}" == "--record" ]]; then
    # What can be checked anywhere.
    record
    # What can only be checked with the same tools.
    echo "tools: $(tools)"
    # Done.
    exit 0
fi

# What people have on their Macs.
if [[ "${1:-}" == "--released" ]]; then
    # Its place in the repository.
    path="Packages/Keeper/Signed/$NAME"
    # The one that's committed, as Git names a folder with exactly these files.
    now="$(git -C "$ROOT" rev-parse "HEAD:$path")"
    # Every release, the newest first. Only the public repository has them, and that's where releases are built.
    for tag in $(git -C "$ROOT" tag --list 'v*' --sort=-creatordate); do
        # Its keeper; the first releases had none.
        before="$(git -C "$ROOT" rev-parse --quiet --verify "$tag:$path" || true)"
        # The next older one.
        [[ -n "$before" ]] || continue
        # The same files.
        if [[ "$now" == "$before" ]]; then
            # Good.
            echo "keeper: the same as in $tag"
            # Done.
            exit 0
        fi
        # Another one, unless somebody has thought about it.
        [[ "${BNO_NEW_KEEPER:-}" == "yes" ]] || fail "the keeper isn't the one in $tag any more"
        # Then nobody should miss it.
        echo "keeper: NOT the one in $tag. macOS will ask everybody who updates for their Mac's password."
        # As they wish.
        exit 0
    done
    # Nothing to compare with.
    echo "keeper: no release in this repository has one yet"
    # Fine.
    exit 0
fi

# An app that has it inside.
if [[ -n "${1:-}" ]]; then
    # Its copy.
    copy="$1/Contents/XPCServices/$NAME"
    # It's there.
    [[ -d "$copy" ]] || fail "the keeper is missing from the app"
    # Byte for byte the same: Xcode and codesign must leave it alone.
    diff -r "$SIGNED" "$copy" >/dev/null || fail "the app's keeper isn't the finished one"
    # Still signed.
    codesign --verify --strict "$copy" || fail "the signature of the app's keeper is broken"
    # Only the released app talks to it.
    signature="$(codesign -dvv "$1" 2>&1)"
    # Builds from source and trials without the certificate use the keychain themselves.
    if [[ "$signature" != *"Authority=BetterNotchOut Release"* ]]; then
        # Say so.
        echo "keeper: the same file; this app isn't signed for a release and won't use it"
        # Fine.
        exit 0
    fi
    # Whom it answers, as it's written in the program, once for each kind of processor.
    callers="$(strings -a "$PROGRAM" | grep '^identifier "io.github.zakiaminn.betternotchout" and ' | sort -u)"
    # This app is one of them.
    codesign --verify -R="$callers" "$1" || fail "the keeper wouldn't answer this app"
    # It reads the version from here, and gives nothing to an app that has none it understands.
    version="$(plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist")"
    # The same form as in KeeperCore/AppVersion.swift.
    [[ "$version" =~ ^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}(-beta\.[0-9]{1,9})?$ ]] \
        || fail "the keeper doesn't understand the version \"$version\""
    # Good.
    echo "keeper: the same file, and it answers this app"
    # Done.
    exit 0
fi

# It's there.
[[ -f "$PROGRAM" ]] || fail "the finished keeper is missing"
# Nobody touched it.
codesign --verify --strict "$SIGNED" || fail "the finished keeper was changed after it was signed"
# What it was when it was finished, without the tools.
was="$(grep -v '^tools: ' "$KEEPER/Signed/record.txt")"
# What it is now.
is="$(record)"
# The first line is about the source, the others about the file.
[[ "$(tail -n 2 <<< "$was")" == "$(tail -n 2 <<< "$is")" ]] || fail "the finished keeper isn't the recorded one any more"
# Its source.
[[ "$(head -n 1 <<< "$was")" == "$(head -n 1 <<< "$is")" ]] \
    || fail "the keeper's source changed, but the finished file is still made from the old one"
# The app has to expect exactly this file.
for arch in arm64 x86_64; do
    # Written down in the app's code.
    grep -q "\"$(identity "$arch")\"" "$ROOT/Packages/NotchKit/Sources/NotchKit/Keeper/KeeperClient.swift" \
        || fail "KeeperClient.swift doesn't name the finished keeper ($arch)"
done
# Both kinds of Mac.
[[ "$(lipo -archs "$PROGRAM")" == *x86_64*arm64* || "$(lipo -archs "$PROGRAM")" == *arm64*x86_64* ]] \
    || fail "the keeper isn't made for both kinds of Mac"
# How it's signed.
signature="$(codesign -dv "$SIGNED" 2>&1)"
# Other programs stay out.
[[ "$signature" == *"runtime)"* ]] || fail "the keeper has no hardened runtime"
# And it has no exceptions at all.
[[ -z "$(codesign -d --entitlements - --xml "$SIGNED" 2>/dev/null)" ]] || fail "the keeper has entitlements"
# Swift's main actor ends a program without windows on macOS 14 (KeeperCore/KeeperService.swift).
imports="$(nm -u "$PROGRAM")"
# Nothing of Swift's concurrency is in it.
[[ "$imports" != *swift_task* ]] || fail "the keeper uses Swift's concurrency, which macOS 14 may end it for"
# With the same tools the source gives the same file.
if [[ "$(sed -n 's/^tools: //p' "$KEEPER/Signed/record.txt")" == "$(tools)" ]]; then
    # Somewhere else.
    work="$(mktemp -d)"
    # Delete it however the script ends.
    trap 'rm -rf "$work"' EXIT
    # Made again.
    "$ROOT/Scripts/make-keeper.sh" "$work"
    # Byte for byte the same.
    diff -r "$SIGNED" "$work/$NAME" >/dev/null || fail "the finished keeper isn't what its source makes"
    # Good.
    echo "keeper: unchanged, and its source makes exactly this file"
else
    # Another Xcode makes another file, which says nothing.
    echo "keeper: unchanged (made with other tools than this Mac's, so it wasn't built again to compare)"
fi
