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
PACKAGES=(SystemBridge NotchUI NotchKit Features)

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
swift format lint --strict --recursive App Packages

# Each package's unit tests.
for package in "${PACKAGES[@]}"; do
    # Heading per package.
    step "swift test $package"
    # Run the package's Swift Testing suites; a fresh manifest so new feature folders are never missed.
    swift test --package-path "Packages/$package" --manifest-cache none
done

# Generate the Xcode project.
step "xcodegen generate"
# Quiet: only errors.
xcodegen generate --quiet

# Universal Release build, signed ad hoc.
step "xcodebuild release (arm64 + x86_64)"
# The generic destination builds every architecture (a "My Mac" destination builds only this
# Mac's); -quiet keeps the log to warnings and errors.
xcodebuild \
    -project BetterNotchOut.xcodeproj \
    -scheme BetterNotchOut \
    -configuration Release \
    -derivedDataPath "$DERIVED_DATA" \
    -destination 'generic/platform=macOS' \
    -quiet \
    build

# The built app's executable.
BINARY="$DERIVED_DATA/Build/Products/Release/BetterNotchOut.app/Contents/MacOS/BetterNotchOut"
# Check both architectures are in it.
step "universal binary check"
# The architectures lipo finds.
ARCHS="$(lipo -archs "$BINARY")"
# Show them.
echo "architectures: $ARCHS"
# Fail unless both are present.
if [[ "$ARCHS" != *arm64* || "$ARCHS" != *x86_64* ]]; then
    # Explain.
    echo "error: expected a universal binary (arm64 and x86_64)" >&2
    # Fail.
    exit 1
fi

# The hardened runtime must be on.
step "signature check"
# codesign prints the flags on stderr.
FLAGS="$(codesign -dv "$DERIVED_DATA/Build/Products/Release/BetterNotchOut.app" 2>&1 | grep -o 'flags=[^ ]*')"
# Show them.
echo "$FLAGS"
# Fail without the runtime flag.
if [[ "$FLAGS" != *runtime* ]]; then
    # Explain.
    echo "error: hardened runtime is off" >&2
    # Fail.
    exit 1
fi

# Everything passed.
step "ci passed"
