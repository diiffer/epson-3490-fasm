#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d "$PWD/build/Menu.XXXXXXXX")
app="$dir/MenuFlow.app"
mkdir -p "$app/Contents/MacOS"
cp App/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.scanline.test.menu "$app/Contents/Info.plist"
sed '/^@main$/d' App/Scanline.swift >"$dir/Scanline.swift"
sources=()
for file in App/*.swift; do
    if [[ "$file" != App/Scanline.swift ]]; then sources+=("$file"); fi
done
swiftc -j 4 -module-cache-path build/cache "${sources[@]}" "$dir/Scanline.swift" Tests/MenuFlow.swift -o "$app/Contents/MacOS/Scanline"
codesign --force --sign - "$app"
"$app/Contents/MacOS/Scanline" --offline --private
