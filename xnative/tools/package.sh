#!/bin/bash
set -euo pipefail
build="$1"
output="$2"
knf="$3"
kiss="$4"
tokens="$build/tokens.txt"
expected=b818a60878b9aae978cbb8ad594acbd403d76d1af2e31ef4197c84e2dbdba27c
[[ -s "$build/model.xai" && -s "$tokens" ]] || { echo 'Run make pack first' >&2; exit 1; }
[[ $(shasum -a 256 "$tokens" | cut -d ' ' -f 1) = "$expected" ]]
mkdir -p "$output"
dest="$output/FlashQuill.app"
if [[ -e "$output/XASR Native.app" || -L "$output/XASR Native.app" ]]; then
    echo 'Old installation found. Use make update-local for dist or choose a separate OUTPUT directory.' >&2
    exit 1
fi
identity="${XASR_SIGN_IDENTITY:-}"
local_signing=0
if [[ -z "$identity" ]]; then
    identity=$(bash tools/local-signing.sh lookup)
    local_signing=1
fi
id="local.xasr.input.native"
plist=/usr/libexec/PlistBuddy
if [[ -e "$dest" ]]; then
    [[ ! -L "$dest" && "$("$plist" -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist")" == "$id" ]] ||
        { echo 'Unexpected output bundle' >&2; exit 1; }
fi
tmp=$(mktemp -d "$output/.xnative.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
bundle="$tmp/FlashQuill.app"
bin="$bundle/Contents/MacOS"
res="$bundle/Contents/Resources"
info="$bundle/Contents/Info.plist"
mkdir -p "$bin" "$res/licenses" "$tmp/AppIcon.iconset"
cp ../src-tauri/Info.plist "$info"
"$plist" -c "Set :CFBundleIdentifier $id" -c 'Set :CFBundleName FlashQuill' \
    -c 'Set :CFBundleDisplayName FlashQuill' -c 'Set :CFBundleShortVersionString 0.4.0' \
    -c 'Set :CFBundleVersion 22' "$info"
"$plist" -c "Add :CFBundleDevelopmentRegion string en" "$info"
cp -R resources/*.lproj "$res/"
clang -fobjc-arc -framework AppKit tools/iconset.m -o "$tmp/iconset"
"$tmp/iconset" ../src-tauri/icons/flashquill.svg "$tmp/AppIcon.iconset"
iconutil -c icns "$tmp/AppIcon.iconset" -o "$res/AppIcon.icns"
cp "$build/xasr-mac" "$build/xasr" "$bin/"
# Rust debug records can contain the absolute path of the local toolchain.
# Strip only the staged copies before signing, then check raw Mach-O bytes.
/usr/bin/strip -S "$bin/xasr-mac" "$bin/xasr"
for executable in "$bin/xasr-mac" "$bin/xasr"; do
    if LC_ALL=C /usr/bin/grep -aFq -e '/Users/' -e '/private/var/folders/' "$executable"; then
        echo "Local build path found in ${executable##*/}. Packaging stopped." >&2
        exit 1
    else
        [[ $? == 1 ]] || exit 1
    fi
done
cp -c "$build/model.xai" "$res/" 2>/dev/null || cp "$build/model.xai" "$res/"
chmod 644 "$res/model.xai"
cp "$tokens" resources/ai-programming.txt THIRD_PARTY.md "$res/"
cp "$knf/LICENSE" "$res/licenses/kaldi-native-fbank.txt"
cat "$kiss/COPYING" "$kiss/LICENSES/BSD-3-Clause" > "$res/licenses/kissfft.txt"
cp ../LICENSE licenses/*.txt "$res/licenses/"
sign=(/usr/bin/codesign --force --sign "$identity")
if (( local_signing )); then
    sign+=(--keychain "$HOME/Library/Keychains/login.keychain-db" --timestamp=none)
fi
"${sign[@]}" "$bin/xasr"
"${sign[@]}" "$bundle"
/usr/bin/codesign --verify --deep --strict "$bundle"
if (( local_signing )); then
    # Pin both the app ID and the signing certificate. Never accept a cdhash-only identity.
    requirement="identifier \"$id\" and certificate leaf = H\"$identity\""
    /usr/bin/codesign --verify --strict -R="$requirement" "$bundle"
    dr=$(/usr/bin/codesign -d -r- "$bundle" 2>&1)
    [[ "$dr" == *"designated => identifier \"$id\" and certificate leaf = H\""* ]] ||
        { echo 'Unstable local signature. Previous build preserved.' >&2; exit 1; }
    if [[ -d "$dest" ]] && ! /usr/bin/codesign --verify --strict -R="$requirement" "$dest" 2>/dev/null; then
        echo 'Installed identity differs. Stage the migration using a separate OUTPUT directory.' >&2
        exit 1
    fi
fi
if [[ -e "$dest" ]]; then mv "$dest" "$tmp/previous.app"; fi
if ! mv "$bundle" "$dest"; then
    [[ ! -d "$tmp/previous.app" ]] || mv "$tmp/previous.app" "$dest"
    exit 1
fi
echo "Built $dest"
