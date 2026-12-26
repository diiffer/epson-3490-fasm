"""Проверки протокола с хоста. Требуется запущенный сервер."""
import itertools
import json
import os
import re
import socket
import struct
import subprocess
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path

session = Path(tempfile.gettempdir()) / f"scanline-cli-{os.getuid()}.session"
assert session.stat().st_mode & 0o777 == 0o600
data = session.read_bytes()
name, token = data[:41].decode("ascii"), data[41:]
assert re.fullmatch("scan-[a-f0-9-]{36}", name) and len(token) == 32
docker = ["docker", "--context", "desktop-linux"]
info = json.loads(subprocess.check_output(docker + ["inspect", name]))[0]
host = info["HostConfig"]
assert host["NetworkMode"] == "none" and not host["PortBindings"]
assert host["ReadonlyRootfs"] and not host["Privileged"]
assert info["Config"]["User"] == "65534:65534"
assert "ALL" in host["CapDrop"] and "no-new-privileges" in host["SecurityOpt"]
assert host["Memory"] == host["MemorySwap"] == 512 * 1024**2
assert host["NanoCpus"] == 2_000_000_000 and host["PidsLimit"] == 48
assert host["LogConfig"]["Type"] == "none"
assert [(m["Destination"], m["RW"]) for m in info["Mounts"]] == [("/server", False)]
subprocess.run(docker + ["exec", name, "sh", "-ec",
    """
    test "$(id -u)" = 65534
    test ! -w /server
    test "$(wc -l < /proc/net/route)" = 1
    grep -Eq '^CapEff:[[:space:]]+0+$' /proc/self/status
    grep -Eq '^NoNewPrivs:[[:space:]]+1$' /proc/self/status
    for flags in /sys/class/net/*/flags; do
        if [ "$flags" != /sys/class/net/lo/flags ]; then
            value=$(cat "$flags")
            test "$((value & 1))" = 0
        fi
    done
    """], check=True)
print("Container isolation OK")
header = struct.Struct("<4sBBBBIIII")


@contextmanager
def connect(key=token):
    sock, peer = socket.socketpair()
    sock.settimeout(10)
    proc = subprocess.Popen(docker + ["exec", "-i", name, "/server", "--relay"], stdin=peer, stdout=peer)
    peer.close()
    try:
        sock.sendall(key)
        if key == token:
            assert sock.recv(1) == bytes([2])
        yield sock
    finally:
        sock.close()
        proc.wait(timeout=10)


def receive(sock, size):
    result = bytearray()
    while len(result) < size:
        data = sock.recv(size - len(result))
        assert data, "Соединение закрыто раньше конца ответа"
        result.extend(data)
    return bytes(result)


def request(w, h, op=1, jobs=4, t=0, size=None, magic=b"SCAN", version=2):
    if size is None:
        size = 3 * w * h
    return header.pack(magic, version, op, jobs, t, 3490, w, h, size)


def check(w, h, op, jobs, t, fragment=False):
    rgb = bytes(range(256)) * ((3*w*h + 255) // 256)
    rgb = rgb[:3*w*h]
    packet = request(w, h, op, jobs, t)
    with connect() as sock:
        if fragment:
            for byte in packet:
                sock.sendall(bytes([byte]))
                time.sleep(0.002)
            for i in range(0, len(rgb), 7):
                sock.sendall(rgb[i:i+7])
        else:
            sock.sendall(packet + rgb)
        reply = receive(sock, header.size)
        assert reply == header.pack(b"SCAN", 2, op, min(jobs, h), 0, 3490, w, h, w*h)
        pixels = receive(sock, w*h)
    gray = [(77*r + 150*g + 29*b) // 256 for r, g, b in zip(*[iter(rgb)]*3)]
    expected = gray.copy()
    if op == 2:
        expected = [255 if y >= t else 0 for y in gray]
    if op == 3:
        for y in range(1, h - 1):
            for x in range(1, w - 1):
                i = y*w + x
                window = [gray[i + dy + dx] for dy in (-w, 0, w) for dx in (-1, 0, 1)]
                expected[i] = sorted(window)[4]
    assert pixels == bytes(expected)


def pipeline(w, h, jobs, steps, threshold=135, op=6):
    rgb = bytes((i * 43 + i // 7 * 17) % 256 for i in range(w*h*3))
    t = threshold if 2 in steps else 0
    with connect() as sock:
        sock.sendall(request(w, h, op, jobs, t))
        for code in bytes(steps).ljust(3, b"\0"):
            sock.sendall(bytes([code]))
        sock.sendall(rgb)
        assert receive(sock, 24) == request(w, h, op, min(h, jobs), 0, w*h)
        actual = receive(sock, w*h)
    values = [(77*r + 150*g + 29*b) // 256 for r, g, b in zip(*[iter(rgb)]*3)]
    for code in steps:
        src = values.copy()
        for i, pixel in enumerate(src):
            y, x = divmod(i, w)
            if code == 2:
                values[i] = 255 if pixel >= t else 0
            elif code == 3 and 0 < x < w-1 and 0 < y < h-1:
                values[i] = sorted(src[i+j+k] for j in (-w, 0, w) for k in (-1, 0, 1))[4]
            elif code == 5:
                white = max(src[ny*w+nx] for d in (0, 3, 8, 16)
                            for nx, ny in ((x+d,y), (x-d,y), (x,y+d), (x,y-d))
                            if 0 <= nx < w and 0 <= ny < h)
                values[i] = min(255, pixel * 255 // max(144, white-12))
    assert actual == bytes(values), (w, h, jobs, steps)


for index in (0, 31):
    wrong = bytearray(token)
    wrong[index] ^= 1
    with connect(wrong) as sock:
        assert sock.recv(1) == b""
print("Wrong session keys rejected")

check(31, 7, 1, 8, 0, True)
check(513, 257, 2, 4, 128)
check(89, 11, 3, 8, 0, True)
for count in (1, 2, 3):
    for steps in itertools.permutations((3, 5, 2), count):
        pipeline(37, 19, 8, steps)
for w, h in [(1, 1), (2, 9), (8, 2), (3, 3), (35, 8), (31, 25)]:
    pipeline(w, h, 8, (3, 5, 2))
for jobs in (1, 2, 4, 8):
    pipeline(41, 33, jobs, (5, 3))
pipeline(13, 11, 3, (5, 2), 0)
pipeline(13, 11, 3, (3, 2), 255)
for steps, t in [([0, 0, 0], 0), ([3, 0, 5], 0), ([5, 5, 0], 0), ([2, 4, 0], 1),
                 ([3, 5, 0], 1), ([255, 0, 0], 0), ([2, 3, 2], 0)]:
    with connect() as sock:
        sock.sendall(request(1, 1, 6, 1, t) + bytes(steps))
        reply = header.unpack(receive(sock, header.size))
        assert reply[4] == 1 and reply[-1] == 0
check(13, 5, 1, 2, 0)
print("All 15 filter orders, strip boundaries, tiny frames and invalid chains OK")

# Высота 4225 заставляет кольцевую очередь дважды пройти через конец.
for jobs in (1, 2, 4, 8):
    pipeline(19, 4225, jobs, (3, 5, 2), op=7)
for steps in [(), (2,), (5, 3), (2, 3, 5)]:
    pipeline(13, 5, 8, steps, op=7)
pipeline(1, 1, 8, (3,), op=7)
for steps in [(0, 3, 0), (3, 3, 0), (7, 0, 0)]:
    with connect() as sock:
        sock.sendall(request(1, 1, 7) + bytes(steps))
        assert header.unpack(receive(sock, header.size))[4] == 1
for value, blank in [(255, 1), (235, 1), (234, 0), (0, 0)]:
    with connect() as sock:
        sock.sendall(request(200, 200, 12) + bytes([value]) * 120000)
        assert receive(sock, 24) == request(200, 200, 12, size=24)
        assert struct.unpack("<6i", receive(sock, 24))[5] == blank
print("Shared queue wrap-around, invalid requests and blank pages OK")

for packet, code in [
    (request(1, 1, magic=b"XXXX"), 1), (request(1, 1, version=1), 1),
    (request(1, 1, t=1), 1), (request(1601, 1, op=10), 2),
    (request(1, 1601, op=11), 2), (request(0, 4), 1), (request(1, 1, op=4), 1),
    (request(1, 1, jobs=0), 1), (request(1, 1, jobs=9), 1),
    (request(1, 1, size=4), 1), (request(8192, 8192), 2),
    (request(2**32-1, 2**32-1, size=3), 2)
]:
    with connect() as sock:
        sock.sendall(packet)
        reply = header.unpack(receive(sock, header.size))
        assert reply[4] == code and reply[5] == 3490 and reply[-1] == 0

with connect() as sock:
    for byte in b"SCAN":
        sock.sendall(bytes([byte]))
        time.sleep(1.1)
    start = time.monotonic()
    assert sock.recv(1) == b""
    assert time.monotonic() - start < 3
    print("Absolute header deadline OK")
with connect() as sock:
    sock.sendall(request(16, 16) + b"partial")
with connect() as sock:
    sock.sendall(request(2048, 2048, jobs=8) + bytes(3 * 2048**2))
check(1, 1, 2, 8, 0)
check(17, 7, 2, 2, 255)
print("TCP checks OK")
