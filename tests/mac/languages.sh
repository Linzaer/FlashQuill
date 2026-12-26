#!/bin/bash
# Exercise AppKit resource resolution in an isolated, offscreen bundle.
set -euo pipefail
cd "$(dirname "$0")/../../xnative"
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
app="$tmp/LanguageCheck.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp -R resources/*.lproj "$app/Resources/"
cp ../src-tauri/Info.plist "$app/Info.plist"
plutil -replace CFBundleIdentifier -string "local.flashquill.test.$(uuidgen)" "$app/Info.plist"
plutil -insert CFBundleDevelopmentRegion -string en "$app/Info.plist"
plutil -replace CFBundleShortVersionString -string "$(sed -n 's/.*Set :CFBundleShortVersionString \([0-9.]*\).*/\1/p' tools/package.sh)" "$app/Info.plist"
clang -fobjc-arc -fblocks -I../src-tauri/mac -DXASR_NATIVE -DXASR_SETTINGS_TEST \
    -framework QuartzCore -framework AppKit -framework Carbon -framework UniformTypeIdentifiers \
    -framework ServiceManagement -framework CoreAudio -framework AVFoundation -framework AudioToolbox \
    -framework ApplicationServices ../tests/mac/settings_check.m -o "$app/MacOS/xasr-mac"
for lang in zh-Hans en; do
    for dark in 0 1; do
        out=""
        if [[ -n "${FQ_SCREENSHOTS:-}" ]]; then
            out="$FQ_SCREENSHOTS/$lang-$dark"
            mkdir -p "$out"
        fi
        FQ_TEST_LANG="$lang" XASR_PREVIEW="$out" XASR_PREVIEW_DARK="$dark" \
            "$app/MacOS/xasr-mac" -AppleLanguages "($lang)"
    done
done
