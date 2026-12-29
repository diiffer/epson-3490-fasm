#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./run_fasm.sh make build/server
swiftc -module-cache-path build/cache App/{Backend,Batch,Document,PDFTools,Editing,Images,ScanProtocol,Scanner,Workspace,ScanTab,Photos,Native,Profiles,Smart,Book,LargeTIFF,Project,StudioOptions}.swift Tests/PhotoFlow.swift -o build/photo-test
./build/photo-test
