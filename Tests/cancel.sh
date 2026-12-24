#!/usr/bin/env bash
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for signal in INT TERM KILL; do
    ./build/scan-pause build/test.ppm "$tmp/out.pgm" -j 8 2>"$tmp/error" &
    parent=$!
    children=()
    for ((i=0; i<200; i++)); do
        read -ra children < "/proc/$parent/task/$parent/children" || true
        if (( ${#children[@]} >= 2 )); then break; fi
        sleep 0.01
    done
    if [[ $signal == KILL && ${#children[@]} == 2 ]]; then
        kill -KILL "${children[0]}"
    else
        kill -"$signal" "$parent"
    fi
    result=0
    wait "$parent" || result=$?
    test "$result" = 1
    test "${#children[@]}" = 2
    for pid in "${children[@]}"; do
        test ! -e "/proc/$pid"
    done
    test ! -e "$tmp/out.pgm"
    grep -q 'Processing failed or cancelled' "$tmp/error"
done
echo 'Cancellation and child failure checks OK'
