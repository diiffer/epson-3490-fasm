#!/usr/bin/env bash
# Создаём только локальный образ из распакованного архива с проверенной подписью.
set -euo pipefail
cd "$(dirname "$0")/.."
archive=$(bash Tools/package.sh | tail -1)
out=$(dirname "$archive")
image="${archive%.zip}.dmg"
mkdir "$out/Install"
ditto --noextattr --noqtn "$out/Scanline.app" "$out/Install/Scanline.app"
ln -s /Applications "$out/Install/Applications"
hdiutil create -quiet -fs HFS+ -format UDZO -volname Scanline -srcfolder "$out/Install" "$image"
hdiutil verify -quiet "$image"
(cd "$out" && shasum -a 256 "$(basename "$image")" >> SHA256SUMS && shasum -a 256 -c SHA256SUMS)
echo "$image"
