#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
image=epson-fasm
export DOCKER_CONTEXT=desktop-linux
if ! docker info >/dev/null 2>&1; then
    open -a Docker
    for ((i=0; i<60; i++)); do
        if docker info >/dev/null 2>&1; then break; fi
        sleep 2
    done
    docker info >/dev/null
fi

if [[ ${1:-} == --build ]]; then
    docker build --platform linux/amd64 -t "$image" .
    exit
fi
if ! docker image inspect "$image" >/dev/null 2>&1; then
    docker build --platform linux/amd64 -t "$image" .
fi

if [[ ${1:-} == --server ]]; then
    ./run_fasm.sh make build/server
    swiftc -O -module-cache-path build/cache App/Backend.swift App/ScanProtocol.swift Tools/ScanClient.swift -o build/scan-client
    exec ./build/scan-client --server
fi

flags=(-i)
if [[ -t 0 && -t 1 ]]; then flags+=(-t); fi
exec docker run --rm "${flags[@]}" --network none --platform linux/amd64 \
    -v "$PWD:/scanner" -w /scanner "$image" "$@"
