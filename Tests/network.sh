#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

python3 Tests/network.py
build/scan-client build/test.ppm "$tmp/gray.pgm" 4
build/scan-client build/test.ppm "$tmp/bw.pgm" 2 128
cmp "$tmp/gray.pgm" build/gray.pgm
cmp "$tmp/bw.pgm" build/binary.pgm
echo 'Swift client matches FASM file mode'
