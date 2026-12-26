#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

./run_fasm.sh make build/server
app="${SCANLINE_BUILD_DIR:-build}/Scanline.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -target "$(uname -m)-apple-macosx14.0" -O -module-cache-path build/cache App/*.swift -o "$app/Contents/MacOS/Scanline"
swift -module-cache-path build/cache Tools/Icon.swift
iconutil -c icns build/Scanline.iconset -o "$app/Contents/Resources/Scanline.icns"
cp App/Info.plist "$app/Contents/Info.plist"
cp build/server "$app/Contents/Resources/server"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
