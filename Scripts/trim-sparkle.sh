#!/bin/bash
# Takes out of a copied Sparkle.framework what this app never uses, and signs it again.
# Usage: trim-sparkle.sh <path to Sparkle.framework>
# Xcode runs it while building the updater; Scripts/release.sh signs everything once more afterwards.
set -euo pipefail

# The copy inside the updater.
framework="${1:?usage: trim-sparkle.sh <Sparkle.framework>}"
# Where the files are.
version="$framework/Versions/B"
# A different layout means a different Sparkle: look before trimming.
[[ -d "$version" ]] || { echo "error: $framework has no Versions/B" >&2; exit 1; }

# The services are only for sandboxed apps; Sparkle itself says to leave them out otherwise.
rm -rf "$version/XPCServices" "$framework/XPCServices"
# Nothing is compiled against this copy.
rm -rf "$version/Headers" "$version/PrivateHeaders" "$version/Modules"
# Nor through these links.
rm -f "$framework/Headers" "$framework/PrivateHeaders" "$framework/Modules"
# Its windows follow the app's languages, so it needs no others than the app.
/usr/bin/python3 "$(dirname "${BASH_SOURCE[0]}")/languages.py" trim "$framework"

# The identity Xcode signs with; ad hoc when there's none.
identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
# From the inside out: the installer, its progress window, then the framework around them.
for part in "$version/Autoupdate" "$version/Updater.app" "$framework"; do
    # The hardened runtime, as for everything else in the app.
    codesign --force --sign "$identity" --options runtime --timestamp=none "$part"
done
