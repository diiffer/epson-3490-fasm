#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./run_fasm.sh make build/server
files=(App/{Backend,Document,Editing,Images,ScanProtocol,PDFTools,OCR,SearchablePDF}.swift)
for test in SearchablePDFTest OCRFlow; do
    swiftc -module-cache-path build/cache "${files[@]}" "Tests/$test.swift" -o "build/$test"
    "./build/$test"
done
./build/OCRFlow --fasm
