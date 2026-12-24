#!/usr/bin/env bash
# Checks that Sparkle is in the updater and nowhere else (docs/adr/0012): the app holds Accessibility and may hold
# the login password, so it must not load other people's libraries.
# Usage: check-updater.sh <path to BetterNotchOut.app>

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail

# The app to check.
app="${1:?usage: check-updater.sh <BetterNotchOut.app>}"
# The exception a program needs to load libraries of another team.
exception="com.apple.security.cs.disable-library-validation"
# The updater inside it.
updater="$app/Contents/Helpers/BetterNotchOut Updater.app"

# Prints an error and stops.
fail() {
    # To stderr.
    echo "error: $1" >&2
    # Stop.
    exit 1
}

# What the app may do.
rights="$(codesign -d --entitlements - --xml "$app" 2>/dev/null)"
# Not that.
[[ "$rights" != *"$exception"* ]] || fail "the app has the library validation exception"
# The libraries the main program loads.
libraries="$(otool -L "$app/Contents/MacOS/BetterNotchOut")"
# Sparkle isn't one of them.
[[ "$libraries" != *Sparkle* ]] || fail "the app itself links Sparkle"
# Nor does it lie where the app could find it.
[[ ! -e "$app/Contents/Frameworks/Sparkle.framework" ]] || fail "Sparkle is in the app's own frameworks"
# The updater is there.
[[ -d "$updater" ]] || fail "the updater is missing"
# With Sparkle.
[[ -d "$updater/Contents/Frameworks/Sparkle.framework" ]] || fail "the updater has no Sparkle"
# Without the parts only sandboxed apps need.
[[ ! -e "$updater/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" ]] \
    || fail "Sparkle's services weren't taken out"
# What the updater may do.
rights="$(codesign -d --entitlements - --xml "$updater" 2>/dev/null)"
# It couldn't start otherwise.
[[ "$rights" == *"$exception"* ]] || fail "the updater can't load Sparkle"
# It asks for nothing else.
for right in apple-events camera audio-input calendars addressbook location; do
    # Those belong to the app.
    [[ "$rights" != *"$right"* ]] || fail "the updater has a permission it doesn't need: $right"
done
