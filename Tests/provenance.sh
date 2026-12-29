#!/usr/bin/env bash
# Проверяем отказ упаковки на отдельной копии. Исходная сборка остаётся неизменной.
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/.."
app="${SCANLINE_BUILD_DIR:-build/Checked}/Scanline.app"
codesign --verify --strict "$app"
bash Tools/provenance.sh | cmp - "$app/Contents/Resources/Sources.sha256"
dir=$(mktemp -d "$PWD/build/Provenance.XXXXXXXX")
trap 'rm -rf "$dir"' EXIT
copy="$dir/Scanline.app"
ditto --noextattr --noqtn "$app" "$copy"
reject() {
    codesign --force --sign - "$copy"
    codesign --verify --strict "$copy"
    if SCANLINE_BUILD_DIR="$dir" bash Tools/package.sh >"$dir/result" 2>&1; then
        echo "Ошибка проверки упаковки" >&2
        exit 1
    fi
}
printf '%064d\n' 0 > "$copy/Contents/Resources/Sources.sha256"
reject
grep -q 'differ' "$dir/result"
cp "$app/Contents/Resources/Sources.sha256" "$copy/Contents/Resources/Sources.sha256"
echo 'synthetic fixture' > "$copy/Contents/Resources/unexpected"
reject
grep -q 'Unexpected bundle contents' "$dir/result"
echo "Stale source digest and unexpected resource rejected OK"
