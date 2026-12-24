#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
image=epson-fasm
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
    exec docker run --rm --platform linux/amd64 --init \
        -p 127.0.0.1:3490:3490 -v "$PWD/build/server:/server:ro" \
        "$image" /server --docker
fi

flags=(-i)
if [[ -t 0 && -t 1 ]]; then flags+=(-t); fi
exec docker run --rm "${flags[@]}" --platform linux/amd64 \
    -v "$PWD:/scanner" -w /scanner "$image" "$@"
