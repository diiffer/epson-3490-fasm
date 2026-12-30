#!/usr/bin/env bash
# Программные проверки без сканера. --offline не обращается к Docker.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
export SCANLINE_BUILD_DIR="${SCANLINE_BUILD_DIR:-build/Checked}"
offline=0
case "${1:-}" in
    --offline) offline=1 ;;
    "") ;;
    *) echo "Usage: bash Tests/check.sh [--offline]" >&2; exit 2 ;;
esac
compile() {
    local name="$1"
    shift
    echo "$name"
    swiftc -O -module-cache-path build/cache "$@" "Tests/$name.swift" -o "build/check-$name"
}
run() {
    compile "$@"
    "./build/check-$1"
}
core=(App/{Images,ScanProtocol}.swift)
doc=("${core[@]}" App/{Document,PDFTools}.swift)
model=("${doc[@]}" App/{Backend,Batch,Editing,Scanner,Workspace,ScanTab,Photos,Native,Profiles,Smart,Book,LargeTIFF,Project,StudioOptions}.swift)
ocr=("${doc[@]}" App/{Backend,Editing,OCR,SearchablePDF}.swift)
run ReleaseFlow App/ReleaseVersion.swift
make test-usb
run StorageFlow "${core[@]}"
run SessionFlow App/{Backend,ScanProtocol}.swift
run WakeFlow "${core[@]}" App/Scanner.swift
run ButtonFlow "${core[@]}" App/Scanner.swift
run EditingFlow "${core[@]}" App/Editing.swift
run PDFTest "${doc[@]}"
run EditionFlow "${doc[@]}" App/PDFEdition.swift
run PDFEditorFlow "${doc[@]}"
run SearchablePDFTest "${ocr[@]}"
run OCRFlow "${ocr[@]}"
run InterfaceFlow "${model[@]}"
run MemoryFlow "${model[@]}"
compile ProjectFlow "${model[@]}"
./build/check-ProjectFlow --offline
compile LargeFlow "${model[@]}"
./build/check-LargeFlow --offline
compile BookFlow "${model[@]}" App/{OCR,SearchablePDF}.swift
./build/check-BookFlow --offline
compile SmartFlow "${model[@]}"
./build/check-SmartFlow --offline
compile ProfileFlow "${model[@]}"
./build/check-ProfileFlow --offline
compile WorkspaceFlow "${model[@]}"
./build/check-WorkspaceFlow --offline
compile BatchFlow "${model[@]}"
./build/check-BatchFlow --offline
compile PhotoFlow "${model[@]}"
./build/check-PhotoFlow --offline
if ((offline)); then
    echo 'Standalone checks OK'
    exit 0
fi

./run_fasm.sh make test demo test-usb-fasm
./build_app.sh
bash Tests/automation.sh --fasm
codesign --verify --strict --verbose "$SCANLINE_BUILD_DIR/Scanline.app"
swiftc -O -module-cache-path build/cache App/{Backend,ScanProtocol}.swift Tools/ScanClient.swift -o build/scan-client
(
    ./build/scan-client --server >build/check-server.log &
    pid=$!
    trap 'kill -INT "$pid" 2>/dev/null || true; wait "$pid" || true' EXIT
    for i in {1..150}; do
        kill -0 "$pid"
        if grep -q 'Scanline' build/check-server.log; then break; fi
        sleep 0.1
    done
    grep -q 'Scanline' build/check-server.log
    bash Tests/network.sh
)
run AppFlow "${core[@]}" App/Backend.swift
run NativeFlow "${core[@]}" App/{Backend,Native}.swift
./build/check-ProjectFlow
./build/check-LargeFlow
./build/check-BookFlow
./build/check-SmartFlow
./build/check-ProfileFlow
./build/check-WorkspaceFlow --fasm
./build/check-BatchFlow
./build/check-OCRFlow --fasm
./build/check-PhotoFlow
echo 'All software checks OK'
