#!/usr/bin/env bash
# Только хеш содержимого. Не включаем путь, пользователя, ветку или время сборки.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
files=(App/*.swift App/Info.plist Tools/Icon.swift Tools/provenance.sh build_app.sh Makefile
       Core/{server,batch,pipeline,protocol,session,relay,workers}.asm ImageProcessing/*.asm)
for f in "${files[@]}"; do [[ -f "$f" && ! -L "$f" ]]; done
shasum -a 256 "${files[@]}" | shasum -a 256 | cut -d' ' -f1
