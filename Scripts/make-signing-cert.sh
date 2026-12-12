#!/usr/bin/env bash
# Makes the certificate releases are signed with. Run it once, on the maintainer's Mac.
#
# macOS remembers permissions (Accessibility and others) by an app's signature. Signing every
# release with the same certificate lets those permissions survive updates, even though the
# certificate is self-signed and Apple doesn't know it.
#
# The key goes into the login keychain, plus one backup file protected by a password you choose.
# Keep that backup somewhere safe and private:
#   - if the key is lost, the next release asks every user for their permissions again;
#   - if someone else gets it, they can sign an app that inherits those permissions.
#
# Usage: Scripts/make-signing-cert.sh [backup.p12]

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail
# Files made here are readable by this user only.
umask 077

# The certificate's name; Scripts/release.sh looks for the same one.
NAME="BetterNotchOut Release"
# Where the backup goes: the first argument, or the home folder.
BACKUP="${1:-$HOME/BetterNotchOut-release-signing.p12}"
# The keychain codesign looks in by default.
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
# macOS's own openssl, whose files the keychain can read (Homebrew's newer one needs extra flags).
OPENSSL=/usr/bin/openssl

# Read the whole list first: grep -q on a pipe could stop the tool early and fail at random.
IDENTITIES="$(security find-identity -p codesigning)"
# A second certificate with the same name would make signing ambiguous.
if [[ "$IDENTITIES" == *"\"$NAME\""* ]]; then
    # Say so.
    echo "error: a certificate named \"$NAME\" already exists; nothing was changed" >&2
    # Fail.
    exit 1
fi
# Never write over an older backup.
if [[ -e "$BACKUP" ]]; then
    # Say so.
    echo "error: $BACKUP already exists; move it or give another path" >&2
    # Fail.
    exit 1
fi

# A private scratch folder for the key while it's being made.
WORK="$(mktemp -d)"
# Delete it however the script ends.
trap 'rm -rf "$WORK"' EXIT

# What the certificate says: a name, and that it's only for signing code.
cat > "$WORK/cert.cnf" <<CONFIG
[req]
distinguished_name = name
x509_extensions = usage
prompt = no
[name]
CN = $NAME
[usage]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG

# A new key and a certificate that lasts 20 years, because replacing it resets everyone's permissions.
"$OPENSSL" req -x509 -newkey rsa:3072 -nodes -days 7300 -config "$WORK/cert.cnf" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

# The backup first, so there's never a key in the keychain without one.
echo "Choose a password for the backup file:"
# openssl asks for the password itself, twice; it's never shown or stored.
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" -out "$BACKUP"

# A random one-time password for the copy the keychain reads.
ONCE="$("$OPENSSL" rand -hex 24)"
# That copy.
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
    -passout "pass:$ONCE" -out "$WORK/import.p12"
# Put it in the login keychain; only codesign may use the key without asking for access to it.
security import "$WORK/import.p12" -k "$KEYCHAIN" -P "$ONCE" -T /usr/bin/codesign

# Done.
echo "Made \"$NAME\"."
# Where the backup is.
echo "Backup: $BACKUP (keep it private, off GitHub, and not only on this Mac)"
# What macOS does on the first use.
echo "The first time you sign, macOS asks whether codesign may use the key: press Always Allow."
