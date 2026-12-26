#!/usr/bin/env bash
set -euo pipefail

# В тестовой сборке ожидание сокращено до 1,5 с.
if ./build/server-idle </dev/null 2>/dev/null; then exit 1; fi
if head -c 32 /dev/zero | ./build/server-idle 2>/dev/null; then exit 1; fi
key=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
pipe_dir=$(mktemp -d)
mkfifo "$pipe_dir/owner"
./build/server-idle < "$pipe_dir/owner" &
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
read -r -N 1 -t 2 ack <&3
[[ "$ack" == $'\002' ]]
exec 3>&-
# Отказ в доступе не должен продлевать срок жизни сервера.
for ((i=0; i<6; i++)); do
    sleep 0.35
    if ! kill -0 "$parent" 2>/dev/null; then break; fi
    if ! { exec 3<>/dev/tcp/127.0.0.1/3490; } 2>/dev/null; then break; fi
    printf '%032d' 0 >&3
    if read -r -N 1 -t 1 ack <&3; then exit 1; fi
    exec 3>&-
done
wait "$parent"
trap - EXIT
echo 'Session key and idle timeout OK'
