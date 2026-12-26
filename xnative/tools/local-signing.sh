#!/bin/bash
# Local builds only. No Apple account, trust override or access to TCC.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
name="XASR Native Local Development"
keychain="$HOME/Library/Keychains/login.keychain-db"
config="$HOME/Library/Application Support/XASR Native/Signing"
pin="$config/identity.sha1"

die() { printf '%s\n' "$*" >&2; exit 1; }
[[ -f "$keychain" ]] || die 'Login keychain unavailable. Use XASR_SIGN_IDENTITY for a different signing identity.'

# A locally issued certificate is not an Apple distribution certificate.
# Look up its exact identity without installing a trust anchor.
lookup() {
    /usr/bin/security find-identity -p codesigning "$keychain" |
        /usr/bin/awk -F'"' -v name="$name" '$2==name { split($1,fields," "); print fields[2] }'
}

if [[ "$1" = setup && ! -e "$pin" ]]; then
    mkdir -p "$config"
    [[ ! -L "$config" ]] || die 'Unexpected signing directory symlink.'
    lock="$config/creating"
    mkdir "$lock" || die 'Signing setup is already running.'
    cleanup() {
        if [[ -e "$lock/import" ]]; then unlink "$lock/import"; fi
        if [[ -e "$lock/pin" ]]; then unlink "$lock/pin"; fi
        rmdir "$lock"
    }
    trap cleanup EXIT
    [[ ! -e "$pin" ]] || die 'Signing already configured.'
    if [[ -z "$(lookup)" ]]; then
        if /usr/bin/security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
            die 'An XASR certificate already exists without a matching signing identity. Check the login keychain.'
        fi
        /usr/bin/clang -fobjc-arc -Wno-deprecated-declarations -framework Foundation -framework Security \
            import-signing-key.m -o "$lock/import"
        # The key goes directly from the generator into the Keychain importer.
        /usr/bin/openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
            -config local-signing.cnf -keyout /dev/stdout -out /dev/stdout |
            "$lock/import" "$keychain"
    fi
    hash=$(lookup)
    [[ "$hash" =~ ^[A-F0-9]{40}$ ]] || die 'Expected exactly one XASR local code-signing identity.'
    printf '%s\n' "$hash" >"$lock/pin"
    mv "$lock/pin" "$pin"
fi

[[ -f "$pin" && ! -L "$pin" ]] ||
    die 'First build: run make setup-signing or set XASR_SIGN_IDENTITY. Refusing to fall back to ad hoc signing.'
hash=$(cat "$pin")
[[ "$hash" =~ ^[A-F0-9]{40}$ && "$(lookup)" = "$hash" ]] ||
    die 'XASR signing identity unavailable or changed. Check the login keychain. Existing build not replaced.'
/usr/bin/security find-certificate -c "$name" -p "$keychain" |
    /usr/bin/openssl x509 -checkend 0 -noout >/dev/null || die 'XASR local signing certificate expired.'
printf '%s\n' "$hash"
