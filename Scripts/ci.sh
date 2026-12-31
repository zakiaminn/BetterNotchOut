#!/usr/bin/env bash
# Runs the same checks as CI, locally: format lint, every package's tests, and a universal
# Release build of the app. Usage: Scripts/ci.sh

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail

# The repository root, wherever the script is called from.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Work from the root so relative paths below are stable.
cd "$ROOT"
# Build output stays inside the (gitignored) build folder.
DERIVED_DATA="$ROOT/build/DerivedData"
# The packages to test, lowest layer first.
PACKAGES=(Packages/Keeper Packages/SystemBridge Packages/NotchUI Packages/NotchKit Packages/Features)
# The folders whose formatting is checked.
FORMATTED=(App Packages)
# The privileged helper, where its source is here.
if [[ -d Helper ]]; then
    # Test it too.
    PACKAGES+=(Helper)
    # Check its formatting too.
    FORMATTED+=(Helper)
    # Have project.yml build it into the app.
    export BNO_HELPER=YES
fi

# Prints a section heading so the log is easy to scan.
step() {
    # Bold-ish marker plus the heading.
    printf '\n==> %s\n' "$1"
}

# XcodeGen generates the .xcodeproj from project.yml.
if ! command -v xcodegen >/dev/null; then
    # Say how to get it.
    echo "error: xcodegen not found (brew install xcodegen)" >&2
    # Fail.
    exit 1
fi

# Show the toolchain in the log.
step "toolchain"
# Xcode version.
xcodebuild -version
# Swift version.
swift --version

# Formatting matches the committed .swift-format config.
step "swift format lint"
# --strict turns lint warnings into failures.
swift format lint --strict --recursive "${FORMATTED[@]}"

# The script that writes the list of versions for the updater.
step "appcast tests"
# It decides what people are offered.
Scripts/test-appcast.py

# A translation with a missing placeholder could crash the app.
step "translations"
# Placeholders, plurals, and texts that are gone from the code. Also in the languages that don't ship.
/usr/bin/python3 Scripts/languages.py check

# The program that holds the app's secrets. Another file would cost everybody who updates a question from macOS.
step "keeper"
# Finished, signed, made from its source, and the one the app expects.
Scripts/check-keeper.sh
# The one people have already.
Scripts/check-keeper.sh --released

# Each package's unit tests.
for package in "${PACKAGES[@]}"; do
    # Heading per package.
    step "swift test $package"
    # Run the package's Swift Testing suites; a fresh manifest so new feature folders are never missed.
    swift test --package-path "$package" --manifest-cache none
done

# Generate the Xcode project.
step "xcodegen generate"
# Quiet: only errors.
xcodegen generate --quiet

# Universal Release build, signed ad hoc.
step "xcodebuild release (arm64 + x86_64)"
# The generic destination builds every architecture (a "My Mac" destination builds only this
# Mac's); -quiet keeps the log to warnings and errors. SwiftTerm brings a small build plugin, which
# Xcode wants a person to allow, and a Metal shader that we don't use and that needs an extra download
# to compile, so it's left out; docs/adr/0008 has both.
xcodebuild \
    -skipPackagePluginValidation \
    -project BetterNotchOut.xcodeproj \
    -scheme BetterNotchOut \
    -configuration Release \
    -derivedDataPath "$DERIVED_DATA" \
    -destination 'generic/platform=macOS' \
    -quiet \
    EXCLUDED_SOURCE_FILE_NAMES=Shaders.metal \
    build

# The built app.
APP="$DERIVED_DATA/Build/Products/Release/BetterNotchOut.app"
# The privileged helper inside it, where the app looks for it when the user installs it.
HELPER="$APP/Contents/Library/LaunchServices/io.github.zakiaminn.betternotchout.helper"
# The updater, a program of its own inside the app.
UPDATER="$APP/Contents/Helpers/BetterNotchOut Updater.app"
# The programs to check.
PROGRAMS=("$APP/Contents/MacOS/BetterNotchOut" "$UPDATER/Contents/MacOS/BetterNotchOut Updater")
# What's signed on its own.
SIGNED=("$APP" "$UPDATER")
# The helper counts where it was built.
if [[ -d Helper ]]; then
    # A program of its own.
    PROGRAMS+=("$HELPER")
    # With a signature of its own.
    SIGNED+=("$HELPER")
fi
# Check both architectures are in each program.
step "universal binary check"
# Each program.
for binary in "${PROGRAMS[@]}"; do
    # The architectures lipo finds.
    ARCHS="$(lipo -archs "$binary")"
    # Show them.
    echo "$(basename "$binary"): $ARCHS"
    # Fail unless both are present.
    if [[ "$ARCHS" != *arm64* || "$ARCHS" != *x86_64* ]]; then
        # Explain.
        echo "error: expected a universal binary (arm64 and x86_64)" >&2
        # Fail.
        exit 1
    fi
done

# The hardened runtime must be on.
step "signature check"
# The app and the helper.
for signed in "${SIGNED[@]}"; do
    # codesign prints the flags on stderr.
    FLAGS="$(codesign -dv "$signed" 2>&1 | grep -o 'flags=[^ ]*')"
    # Show them.
    echo "$(basename "$signed"): $FLAGS"
    # Fail without the runtime flag.
    if [[ "$FLAGS" != *runtime* ]]; then
        # Explain.
        echo "error: hardened runtime is off" >&2
        # Fail.
        exit 1
    fi
done
# The helper has a name of its own, so nothing signed as the app can pass for it or the other way round.
# Read to the end (no grep -q), or codesign could fail on the closed pipe.
if [[ -d Helper && "$(codesign -dv "$HELPER" 2>&1 | sed -n 's/^Identifier=//p')" != "$(basename "$HELPER")" ]]; then
    # Explain.
    echo "error: the helper is signed with the wrong identifier" >&2
    # Fail.
    exit 1
fi
# Sparkle is in the updater and nowhere else.
Scripts/check-updater.sh "$APP"
# The keeper came through the build unchanged.
Scripts/check-keeper.sh "$APP"
# Only the languages in App/Languages/shipped.txt are in it, also in the libraries.
/usr/bin/python3 Scripts/languages.py verify "$APP"
# Nothing inside was changed after signing.
codesign --verify --deep --strict "$APP"

# Everything passed.
step "ci passed"
