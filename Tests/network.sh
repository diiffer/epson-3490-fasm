#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

python3 Tests/network.py
build/scan-client build/test.ppm "$tmp/gray.pgm" 4
build/scan-client build/test.ppm "$tmp/bw.pgm" 2 128
build/scan-client build/test.ppm "$tmp/median.pgm" 2 median
cmp "$tmp/median.pgm" build/gray.pgm
cmp "$tmp/gray.pgm" build/gray.pgm
cmp "$tmp/bw.pgm" build/binary.pgm
build/scan-client build/test.ppm "$tmp/chain.pgm" 4 median,clean,128
build/scan-client build/test.ppm "$tmp/chain1.pgm" 1 median,clean,128
cmp "$tmp/chain.pgm" "$tmp/chain1.pgm"
build/scan-client build/test.ppm "$tmp/otsu.pgm" 1 otsu
build/scan-client build/test.ppm "$tmp/auto.pgm" 4 contrast,otsu
cmp "$tmp/otsu.pgm" "$tmp/auto.pgm"
printf 'P5\n3 2\n255\n\000\377\000\000\377\377' > "$tmp/expected.pgm"
cmp "$tmp/otsu.pgm" "$tmp/expected.pgm"
build/scan-client build/test.ppm "$tmp/paper.pgm" 4 dust,bleed
cmp "$tmp/paper.pgm" build/gray.pgm
echo 'Swift client matches FASM file mode and automatic threshold'
