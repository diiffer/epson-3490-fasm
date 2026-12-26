#!/usr/bin/env bash
set -euo pipefail

# Останавливаем исполнителей в grayscale или на последнем шаге цепочки.
server=./build/server-pause
if [[ ${1:-} == chain || ${1:-} == batch ]]; then server=./build/chain-pause; fi
key=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
pipe_dir=$(mktemp -d)
mkfifo "$pipe_dir/owner"
"$server" < "$pipe_dir/owner" &
parent=$!
exec 4>"$pipe_dir/owner"
unlink "$pipe_dir/owner"
rmdir "$pipe_dir"
printf '%s' "$key" >&4
trap 'kill -TERM "$parent" 2>/dev/null || true; wait "$parent" || true' EXIT

for ((i=0; i<100; i++)); do
    kill -0 "$parent"
    if { exec 3<>/dev/tcp/127.0.0.1/3490; } 2>/dev/null; then break; fi
    sleep 0.02
done
printf '%s' "$key" >&3
read -r -N 1 -t 3 ack <&3
[[ "$ack" == $'\002' ]]
if [[ ${1:-} == batch ]]; then
    # В общей очереди по одной строке на процесс. Оба ждут в threshold.
    printf 'SCAN\002\007\002\200\001\000\000\000\001\000\000\000\002\000\000\000\006\000\000\000\002\000\000abcdef' >&3
    sleep 0.3
elif [[ ${1:-} == chain ]]; then
    # Медиана, удаление фона, порог 128. Даём завершиться первым проходам.
    printf 'SCAN\002\006\002\200\001\000\000\000\001\000\000\000\002\000\000\000\006\000\000\000\003\005\002abcdef' >&3
    sleep 0.3
else
    printf 'SCAN\002\001\002\000\001\000\000\000\001\000\000\000\002\000\000\000\006\000\000\000abcdef' >&3
fi

wait_count() {
    local i
    for ((i=0; i<200; i++)); do
        kill -0 "$parent"
        read -ra children < "/proc/$parent/task/$parent/children" || true
        if (( ${#children[@]} == $1 )); then return 0; fi
        sleep 0.01
    done
    return 1
}

wait_count 2
if [[ ${1:-} == owner ]]; then
    exec 4>&-
    wait "$parent"
    trap - EXIT
    echo 'Owner disconnected: server exited during processing'
    exit 0
fi
exec 3>&-
wait_count 0
echo 'Disconnected client: both workers reaped'
