#!/bin/bash
# The native app has no network dependency. These are build-time sources only.
set -euo pipefail
mkdir -p "$1"
cd "$1"
fetch() {
    local file="$1" url="$2" digest="$3"
    if [[ ! -f "$file" ]]; then
        curl --fail --location --retry 2 --connect-timeout 15 --max-time 240 "$url" -o "$file.part"
        printf '%s  %s\n' "$digest" "$file.part" | shasum -a 256 -c -
        mv "$file.part" "$file"
    fi
    printf '%s  %s\n' "$digest" "$file" | shasum -a 256 -c -
}
fetch knf-all.tgz https://codeload.github.com/csukuangfj/kaldi-native-fbank/tar.gz/refs/tags/v1.23.3 \
  1f14b426da8701b6e14acf6c72e7517f42710d7239dc2868e6610b8fc46ae4b0
fetch kissfft.zip https://codeload.github.com/mborgerding/kissfft/zip/febd4caeed32e33ad8b2e0bb5ea77542c40f18ec \
  497103e664168ebe39580b757adbe616f6cf85a16572af581ca7bc42d0ab13fd
tar xzf knf-all.tgz
unzip -qo kissfft.zip
touch .verified
