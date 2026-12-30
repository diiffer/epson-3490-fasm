#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
image=$(bash Tools/dmg.sh | tail -1)
out=$(dirname "$image")
disk="$out/Volume"
mkdir "$disk"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$disk" "$image"
trap 'hdiutil detach -quiet "$disk"' EXIT
[[ $(readlink "$disk/Applications") == /Applications ]]
app="$disk/Scanline.app"
diff -rq "$out/Scanline.app" "$app"
codesign --verify --strict "$app"
swiftc -parse-as-library -module-cache-path build/cache Tests/LaunchFlow.swift -o build/check-LaunchFlow
./build/check-LaunchFlow "$app" --private
"$app/Contents/MacOS/Scanline" --cli --help | grep -q 'watch'
echo "$image"
