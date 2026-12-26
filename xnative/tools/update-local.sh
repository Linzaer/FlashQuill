#!/bin/bash
# Local developer install only. Build and verify before touching the running app.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(cd .. && pwd -P)
dest="$root/dist/FlashQuill.app"
legacy="$root/dist/XASR Native.app"
installed="$dest"
if [[ -e "$legacy" || -L "$legacy" ]]; then
    if [[ -e "$dest" || -L "$dest" ]]; then
        echo 'Both FlashQuill and XASR Native exist. Keeping both copies unchanged.' >&2
        exit 1
    fi
    installed="$legacy"
fi
[[ ! -L "$installed" ]] || { echo 'Unexpected installation symlink.' >&2; exit 1; }
mkdir -p "$root/dist"
stage=$(mktemp -d "$root/dist/.update.XXXXXXXX")
cleanup() {
    if [[ -d "$stage/previous.app" && ! -d "$dest" ]]; then
        echo "Previous app saved at $stage/previous.app" >&2
        return
    fi
    /usr/bin/python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$stage"
}
trap cleanup EXIT
hash=$(bash tools/local-signing.sh lookup)
id=local.xasr.input.native
requirement="identifier \"$id\" and certificate leaf = H\"$hash\""
if [[ -e "$installed" ]]; then
    [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$installed/Contents/Info.plist")" == "$id" ]] || exit 1
    /usr/bin/codesign --verify --deep --strict "$installed"
    if ! /usr/bin/codesign --verify --strict -R="$requirement" "$installed" 2>/dev/null; then
        prior=$(/usr/bin/codesign -dv "$installed" 2>&1)
        if ! grep -qx 'Signature=adhoc' <<<"$prior"; then
            echo 'Another signing identity is installed. Keeping the original app.' >&2
            exit 1
        fi
        echo 'Migrating from temporary signing. macOS may require fresh consent.'
    fi
fi
make package OUTPUT="$stage" XASR_SIGN_IDENTITY=
new="$stage/FlashQuill.app"
/usr/bin/codesign --verify --strict --deep "$new"
/usr/bin/codesign --verify --strict -R="$requirement" "$new"
/usr/bin/clang -fobjc-arc -framework Cocoa -framework CoreGraphics tools/idle-app.m -o "$stage/idle"
status=0
"$stage/idle" "$installed" --terminate-if-idle || status=$?
if [[ $status != 0 && $status != 8 ]]; then
    echo 'App busy or in an unexpected location. Not updating.' >&2
    exit "$status"
fi
if [[ -d "$installed" ]]; then mv "$installed" "$stage/previous.app"; fi
if ! mv "$new" "$dest"; then
    if [[ -d "$stage/previous.app" ]]; then
        mv "$stage/previous.app" "$installed"
        if [[ $status = 0 ]]; then /usr/bin/open -g "$installed"; fi
    fi
    exit 1
fi
if ! bash tools/launch-checked.sh "$dest"; then
    echo "Launch unconfirmed. Preserving the old app under $stage." >&2
    trap - EXIT
    exit 1
fi
