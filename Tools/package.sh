#!/usr/bin/env bash
# Локальная сборка для проверки. Никаких публикаций или загрузки сертификатов.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${SCANLINE_BUILD_DIR:-build/Checked}/Scanline.app"
codesign --verify --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
arch=$(uname -m)
lipo -verify_arch "$arch" "$app/Contents/MacOS/Scanline"
file "$app/Contents/Resources/server" | grep -q 'ELF 64-bit.*x86-64'
cmp App/Info.plist "$app/Contents/Info.plist"
cmp build/server "$app/Contents/Resources/server"
bash Tools/provenance.sh | cmp - "$app/Contents/Resources/Sources.sha256"
otool -L "$app/Contents/MacOS/Scanline" | tail -n +2 | awk '$1 !~ /^(\/System\/Library\/|\/usr\/lib\/|@rpath\/libswift)/ { exit 1 }'
out=$(mktemp -d "$PWD/build/Package.XXXXXXXX")
archive="$out/Scanline-$version-$arch.zip"
# Перечисляем файлы явно, чтобы исключить пользовательские данные и лишние ресурсы.
(
    cd "$(dirname "$app")"
    files=(Scanline.app/Contents/{Info.plist,MacOS/Scanline,Resources/Scanline.icns,Resources/Sources.sha256,Resources/server,_CodeSignature/CodeResources})
    if [[ -L Scanline.app || $(find Scanline.app ! -type d -print | wc -l) -ne ${#files[@]} ]]; then
        echo "Unexpected bundle contents" >&2
        exit 1
    fi
    for f in "${files[@]}"; do
        [[ -f "$f" && ! -L "$f" ]]
        if LC_ALL=C grep -aEq '/Users/|/private/var/folders/|BEGIN [A-Z ]*PRIVATE KEY|github_pat_|gh[pousr]_[A-Za-z0-9]{20,}' "$f"; then
            echo "Проверь содержимое $f" >&2
            exit 1
        fi
    done
    /usr/bin/zip -Xq "$archive" "${files[@]}"
)
unzip -tq "$archive"
unzip -q "$archive" -d "$out"
codesign --verify --strict "$out/Scanline.app"
diff -rq "$app" "$out/Scanline.app"
(cd "$out" && shasum -a 256 "$(basename "$archive")" > SHA256SUMS)
echo "$out/Scanline.app"
echo "$archive"
