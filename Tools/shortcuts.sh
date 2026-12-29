#!/bin/bash
# «Быстрые команды» → «Запустить скрипт оболочки» → вход как аргументы.
set -euo pipefail
if (( $# < 4 )); then
    echo 'Укажи Scanline.app, папку вывода, профиль и снимки.' >&2
    exit 2
fi
app=$1
out=$2
profile=$3
shift 3
for file in "$@"; do
    "$app/Contents/MacOS/Scanline" --cli file "$file" "$out" "$profile"
done
