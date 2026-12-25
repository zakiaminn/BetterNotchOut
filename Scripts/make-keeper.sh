#!/usr/bin/env bash
# Builds the keeper, the small program that holds the app's secrets (docs/adr/0014).
#
# Usage:
#   Scripts/make-keeper.sh <folder>    build "BetterNotchOut Keeper.xpc" there, to compare or try it
#   Scripts/make-keeper.sh --ship      replace the finished one in Packages/Keeper/Signed
#
# DON'T USE --ship. macOS gives a stored secret only to the exact file that stored it. With another file, macOS asks
# everybody who updates for their Mac's password again, once for every secret. docs/adr/0014, "The day it has to
# change", says what has to be thought of first.
#
# The same source and the same Xcode always make exactly the same file, so anybody can check that the finished one
# is made from this source. Scripts/check-keeper.sh does that.

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail

# The repository root, wherever the script is called from.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The keeper's package.
KEEPER="$ROOT/Packages/Keeper"
# Its name.
NAME="BetterNotchOut Keeper"
# Its identifier.
ID="io.github.zakiaminn.betternotchout.keeper"
# Where it goes.
OUT="${1:?usage: make-keeper.sh <folder>}"
# The finished one gets a record, too.
[[ "$OUT" != "--ship" ]] || OUT="$KEEPER/Signed"

# Everything in between happens in here.
WORK="$(mktemp -d)"
# Delete it however the script ends.
trap 'rm -rf "$WORK"' EXIT

# Builds the program for one kind of processor. $1 is the kind.
compile() {
    # A folder of its own.
    mkdir "$WORK/$1"
    # Small, without anything about this Mac in it.
    local flags=(-swift-version 6 -Osize -whole-module-optimization -gnone -target "$1-apple-macosx14.0"
        -file-prefix-map "$KEEPER=." -I "$WORK/$1" -L "$WORK/$1")
    # The two libraries, one after the other because the second needs the first.
    local module
    # Each from its folder.
    for module in KeeperInterface KeeperCore; do
        # Linked into the program below.
        swiftc "${flags[@]}" -parse-as-library -emit-library -static -emit-module -module-name "$module" \
            -emit-module-path "$WORK/$1/$module.swiftmodule" -o "$WORK/$1/lib$module.a" \
            "$KEEPER/Sources/$module"/*.swift
    done
    # The program, without what's never used.
    swiftc "${flags[@]}" -module-name BetterNotchOutKeeper -lKeeperCore -lKeeperInterface -Xlinker -dead_strip \
        -o "$WORK/$1/program" "$KEEPER/Sources/BetterNotchOutKeeper/main.swift"
    # Without names nobody needs.
    strip "$WORK/$1/program" 2>/dev/null
}

# Both kinds of Mac at the same time.
compile arm64 &
# To notice if it fails.
ARM=$!
# The other one.
compile x86_64
# Both have to work.
wait "$ARM"

# The bundle.
BUNDLE="$WORK/$NAME.xpc"
# Its folders.
mkdir -p "$BUNDLE/Contents/MacOS"
# Its description.
cp "$KEEPER/Service/Info.plist" "$BUNDLE/Contents/Info.plist"
# One program for both.
lipo -create "$WORK/arm64/program" "$WORK/x86_64/program" -output "$BUNDLE/Contents/MacOS/$NAME"
# Runnable by everybody, whatever this Mac's settings are.
chmod 755 "$BUNDLE/Contents/MacOS/$NAME"
# Readable by everybody.
chmod 644 "$BUNDLE/Contents/Info.plist"
# Signed without a certificate, so that anybody gets the same result. Who it is, is decided by the file's hash
# alone, for macOS and for the app. The hardened runtime keeps other programs out of it.
codesign --force --sign - --options runtime --timestamp=none --identifier "$ID" "$BUNDLE" 2>/dev/null

# The folder may be new.
mkdir -p "$OUT"
# The old one goes.
rm -rf "${OUT:?}/$NAME.xpc"
# The new one comes.
ditto "$BUNDLE" "$OUT/$NAME.xpc"
# Only the finished one has a record.
[[ "$OUT" == "$KEEPER/Signed" ]] || exit 0
# What it was made from and with.
"$ROOT/Scripts/check-keeper.sh" --record > "$OUT/record.txt"
# Shown.
cat "$OUT/record.txt"
