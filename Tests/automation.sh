#!/usr/bin/env bash
# Только синтетика. Тестируется именно точка входа приложения.
set -euo pipefail
cd "$(dirname "$0")/.."
bin="${SCANLINE_BUILD_DIR:-build/Checked}/Scanline.app/Contents/MacOS/Scanline"
root=$(mktemp -d "${TMPDIR:-/tmp}/scanline.XXXXXXXX")
pid=''
cleanup() {
    if [[ -n "$pid" ]]; then kill -TERM "$pid" 2>/dev/null || true; wait "$pid" || true; fi
    rm -rf "$root"
}
trap cleanup EXIT
mkdir "$root/input" "$root/out" "$root/watch"
swiftc -parse-as-library -module-cache-path build/cache Tests/AutomationFlow.swift -o build/check-AutomationFlow
./build/check-AutomationFlow "$root"
"$bin" --cli profiles | awk '$1=="document"{found=1} END{exit !found}'
run() { "$bin" --cli file "$root/sheet.png" "$root/out" "$@"; }
run archive --formats png,tiff,jpg,ocr --ocr-name
run archive --formats png --ocr-name
run document --formats pdf,png
if run quick --formats ocr,pdf; then exit 1; fi
if "$bin" --cli watch "$root/input" "$root/input" archive; then exit 1; fi
./build/check-AutomationFlow "$root" verify
mkdir "$root/shortcuts"
bash Tools/shortcuts.sh "${bin%/Contents/MacOS/Scanline}" "$root/shortcuts" quick "$root/sheet.png" "$root/sheet.png"
[[ $(find "$root/shortcuts" -name '*.jpg' | wc -l) -eq 2 ]]
if [[ "${1:-}" == --fasm ]]; then
    run document --formats png --fasm
    ./build/check-AutomationFlow "$root" compare
fi
ln -s "$root/sheet.png" "$root/input/skip.png"
size=$(stat -f %z "$root/sheet.png")
head -c "$((size-1))" "$root/sheet.png" > "$root/input/partial.png"
"$bin" --cli watch "$root/input" "$root/watch" quick --formats png,jpg &
pid=$!
count() { find "$root/watch" -type f | wc -l; }
sleep 3
kill -0 "$pid"
[[ $(count) -eq 0 ]]
cp "$root/sheet.png" "$root/input/partial.png"
for n in {1..100}; do
    if [[ $(count) -eq 2 ]]; then break; fi
    sleep 0.1
done
[[ $(count) -eq 2 ]]
sleep 2
[[ $(count) -eq 2 ]]
kill -INT "$pid"
status=0
wait "$pid" || status=$?
pid=''
[[ $status == 130 ]]
cp "$root/sheet.png" "$root/input/new.png"
[[ $(count) -eq 2 ]]
mkdir "$root/replace"
"$bin" --cli watch "$root/replace" "$root/watch" quick &
pid=$!
sleep 1
kill -0 "$pid"
mv "$root/replace" "$root/previous"
ln -s "$root/input" "$root/replace"
for n in {1..30}; do
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.1
done
if kill -0 "$pid" 2>/dev/null; then exit 1; fi
status=0
wait "$pid" || status=$?
pid=''
[[ $status == 1 && $(count) -eq 2 ]]
echo 'Watch, partial copy, symlink, folder replacement, deduplication and SIGINT OK'
