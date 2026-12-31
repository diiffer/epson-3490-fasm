#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
dir=$(mktemp -d "$PWD/build/Menu.XXXXXXXX")
app="$dir/MenuFlow.app"
mkdir -p "$app/Contents/MacOS"
cp App/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.scanline.test.menu "$app/Contents/Info.plist"
sed -e '/^@main$/d' -e 's/lifecycle.workspace = model/lifecycle.workspace = model; MenuFlow.workspace = model/' App/Scanline.swift >"$dir/Scanline.swift"
sources=()
for file in App/*.swift; do
    if [[ "$file" != App/Scanline.swift ]]; then sources+=("$file"); fi
done
swiftc -j 4 -module-cache-path build/cache "${sources[@]}" "$dir/Scanline.swift" Tests/MenuFlow.swift -o "$app/Contents/MacOS/Scanline"
codesign --force --sign - "$app"
"$app/Contents/MacOS/Scanline" --offline --private | tee "$dir/results"
grep -q 'Quit cancelled with unsaved PDF copy OK' "$dir/results"
