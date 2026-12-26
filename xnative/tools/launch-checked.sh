#!/bin/bash
# Use this after the previous process has exited. Do not open a second copy.
set -euo pipefail
app="$1"
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == local.xasr.input.native ]] || exit 1
/usr/bin/codesign --verify --deep --strict "$app"
log=$(mktemp -t xasr-startup)
trap 'unlink "$log"' EXIT
/usr/bin/open -g --stdout "$log" "$app" --args --report-startup-access
for ((i=0; i<100; i++)); do
    if grep -Eq '^pid=[0-9]+ mic_authorized=[01] accessibility=[01]$' "$log"; then
        cat "$log"
        exit 0
    fi
    sleep .1
done
echo 'No startup report. The app may already have been running. Permission state unknown.' >&2
exit 1
