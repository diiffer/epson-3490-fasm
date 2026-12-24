"""Проверки протокола с хоста. Требуется запущенный сервер."""
import socket
import struct
import time

address = ("127.0.0.1", 3490)
header = struct.Struct("<4sBBBBIIII")


def connect():
    return socket.create_connection(address, timeout=10)


def receive(sock, size):
    result = bytearray()
    while len(result) < size:
        data = sock.recv(size - len(result))
        assert data, "Соединение закрыто раньше конца ответа"
        result.extend(data)
    return bytes(result)


def request(w, h, op=1, jobs=4, t=0, size=None, magic=b"SCAN", version=1):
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
        assert reply == header.pack(b"SCAN", 1, op, min(jobs, h), 0, 3490, w, h, w*h)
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


for attempt in range(100):
    try:
        with connect():
            break
    except OSError:
        time.sleep(0.05)
else:
    raise RuntimeError("Сервис не запущен")

check(31, 7, 1, 8, 0, True)
check(513, 257, 2, 4, 128)
check(89, 11, 3, 8, 0, True)
for packet, code in [
    (request(1, 1, magic=b"XXXX"), 1), (request(1, 1, version=2), 1),
    (request(0, 4), 1), (request(1, 1, op=4), 1),
    (request(1, 1, jobs=0), 1), (request(1, 1, jobs=9), 1),
    (request(1, 1, size=4), 1), (request(8192, 8192), 2),
    (request(2**32-1, 2**32-1, size=3), 2)
]:
    with connect() as sock:
        sock.sendall(packet)
        reply = header.unpack(receive(sock, header.size))
        assert reply[4] == code and reply[5] == 3490 and reply[-1] == 0

with connect() as sock:
    sock.sendall(b"SC")
    assert sock.recv(1) == b""
with connect() as sock:
    sock.sendall(request(16, 16) + b"partial")
with connect() as sock:
    sock.sendall(request(2048, 2048, jobs=8) + bytes(3 * 2048**2))
check(1, 1, 2, 8, 0)
check(17, 7, 2, 2, 255)
print("TCP checks OK")
