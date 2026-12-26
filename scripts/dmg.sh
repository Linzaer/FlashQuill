#!/bin/bash
# Build a disk image from the signed app. No credentials or developer keychain required.
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/FlashQuill.app
version=0.4.0-beta.1
file="FlashQuill-$version-arm64.dmg"
[[ $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") == "${version%%-*}" ]]
codesign --verify --deep --strict "$app"
stage=$(mktemp -d)
trap 'rm -r "$stage"' EXIT
mkdir "$stage/root"
ditto --norsrc --noextattr "$app" "$stage/root/FlashQuill.app"
ln -s /Applications "$stage/root/Applications"
cat > "$stage/root/Install.txt" <<'TEXT'
FlashQuill 闪羽 · Apple silicon · macOS 15+
将 FlashQuill 拖入「应用程序」，从那里打开。
若 macOS 无法验证开发者，确认来源可信后，在「系统设置 → 隐私与安全性」点「仍要打开」。
点菜单栏羽毛图标，在「设置 → 通用」中允许麦克风和辅助功能。
在输入框按住右 Command 说话，松开填入。按 Esc 取消。

Drag FlashQuill to Applications and launch it from there.
If macOS cannot verify the developer and you trust the download, use Open Anyway in System Settings → Privacy & Security.
From the menu bar feather, open Settings → General to grant Microphone and Accessibility access.
Hold Right Command to dictate, release to insert. Press Esc to cancel.
TEXT
codesign --verify --deep --strict "$stage/root/FlashQuill.app"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "FlashQuill $version" -srcfolder "$stage/root" "$stage/$file"
hdiutil verify -quiet "$stage/$file"
mv "$stage/$file" "dist/$file"
cd dist
shasum -a 256 "$file" > "$file.sha256"
shasum -a 256 -c "$file.sha256"
