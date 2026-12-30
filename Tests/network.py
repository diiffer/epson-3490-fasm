"""Проверки протокола с хоста. Требуется запущенный сервер."""
import itertools
import json
import math
import os
import re
import socket
import struct
import subprocess
import tempfile
import time
from contextlib import contextmanager
from fractions import Fraction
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


def histogram(values):
    bins = [0] * 256
    for pixel in values:
        bins[pixel] += 1
    return bins


def photo_query(w, h, rgb, op, jobs=4):
    size = 324 if op == 14 else 3072
    with connect() as sock:
        sock.sendall(request(w, h, op, jobs) + rgb)
        assert receive(sock, 24) == request(w, h, op, min(jobs, h), size=size)
        return struct.unpack("<%di" % (size//4), receive(sock, size))


def check_photo_edges():
    def frames(w, h, patches, drift=0):
        area = bytearray(v for y in range(h) for v in [230 - drift*y//(h-1)]*w)
        for x, y, width, height, gray in patches:
            for row in range(y, y+height):
                start = row*w+x
                area[start:start+width] = bytes([gray])*width
        rgb = bytes(channel for level in area for channel in [level]*3)
        result = photo_query(w, h, rgb, 14)
        return [result[i:i+5] for i in range(1, 1+result[0]*5, 5)]

    def box(x, y, w, h):
        return (256*x, 256*(x+w-1), 256*y, 256*(y+h-1), 0)

    # Одна строка в полосе замера не должна менять фон всего кадра.
    pair = [(50, 45, 145, 130, 40), (325, 45, 145, 130, 40)]
    for row in [4, 395]:
        streak = [(0, row, 620, 1, 140)]
        assert not frames(620, 400, streak)
        assert frames(620, 400, streak+pair) == [box(*p[:4]) for p in pair]

    # Перекрыты обе полосы. Между снимками остаётся видимый фон.
    pair = [(60, 0, 360, 195, 40), (60, 285, 360, 195, 40)]
    assert frames(480, 480, pair) == [box(*p[:4]) for p in pair]
    for y in [0, 295]:
        assert frames(480, 480, [(100, y, 280, 185, 200)]) == [box(100, y, 280, 185)]

    # Кромка в 1/24 ширины или высоты отсекается с обеих сторон.
    for pos in [0, 460]:
        assert not frames(480, 480, [(pos, 90, 20, 300, 30)])
        assert not frames(480, 480, [(90, pos, 300, 20, 30)])
    assert not frames(480, 480, [], drift=54)
    assert not frames(480, 480, [(0, 0, 12, 480, 45), (468, 0, 12, 480, 45)])
    print("Photo sampling, opposing prints, gradient and edge symmetry OK")


def check_photos():
    check_photo_edges()
    w, h = 620, 400
    rgb = bytearray([247]) * (3*w*h)
    photos = [(145, 150, 210, 144, 0), (450, 225, 180, 260, 8)]
    for cx, cy, width, height, angle in photos:
        a = math.radians(angle)
        for y in range(h):
            for x in range(w):
                u = (x-cx)*math.cos(a) + (y-cy)*math.sin(a)
                v = (y-cy)*math.cos(a) - (x-cx)*math.sin(a)
                if abs(u) <= width/2 and abs(v) <= height/2:
                    i = (y*w+x)*3
                    rgb[i:i+3] = bytes([50+x%61, 110, 150+y%53])
    rgb[3:6] = bytes(3)
    result = photo_query(w, h, rgb, 14)
    assert result[0] == 2 and not any(result[11:]), result[:11]
    for i, (cx, cy, width, height, angle) in enumerate(photos):
        left, right, top, bottom, k = result[1+i*5:6+i*5]
        length = math.hypot(256, k)
        assert abs(math.degrees(math.atan(k/256)) - angle) < 0.4
        assert abs((right-left)/length - width) < 2 and abs((bottom-top)/length - height) < 2
        assert abs((left+right)/2 - 256*cx - k*cy) < 300
        assert abs((top+bottom)/2 - 256*cy + k*cx) < 300
    assert photo_query(w, h, rgb, 14, 1) == result
    assert photo_query(w, h, bytes(255-v for v in rgb), 14, 8) == result
    # У Epson тёмная кромка слева, засветка справа и плавный перепад по высоте.
    # Углы дают уровень около 155, хотя фон в середине намного светлее.
    def platen(x, y):
        if x < 18:
            return 55 if y < 25 or y >= h-25 else 32
        if x == w-1:
            return 255
        return 221 + 32*x//w - 23*y//h

    bed = bytes(v for y in range(h) for x in range(w) for v in [platen(x, y)]*3)
    assert not any(photo_query(w, h, bed, 14))
    pair = bytearray(bed)
    for i in range(0, len(rgb), 3):
        if rgb[i+1] == 110:
            pair[i:i+3] = rgb[i:i+3]
    assert photo_query(w, h, pair, 14) == result
    assert photo_query(w, h, bytes(255-v for v in pair), 14, 8) == result
    # Один снимок доходит до верхнего края. Вторая полоса осталась свободной.
    top = bytearray(v for y in range(120) for x in range(100)
                    for v in [40 if 20 <= x < 80 and y < 70 else 230]*3)
    top[:3] = top[-300:-297] = bytes([55])*3
    assert photo_query(100, 120, top, 14)[:6] == (1, 20*256, 79*256, 0, 69*256, 0)
    assert not any(photo_query(1, 1, bytes(3), 14))
    assert not any(photo_query(1600, 3, bytes(1600*3*3), 14))
    assert not any(photo_query(1600, 40, bytes(1600*40*3), 14))
    # Много отдельных пятен. Ответ ограничен 16 рамками, крайние точки не замыкают соседние строки.
    grid = bytes(v for y in range(160) for x in range(160)
                 for v in [255 if x%32 < 5 or y%32 < 5 else 0]*3)
    assert photo_query(160, 160, grid, 14)[0] == 16
    assert photo_query(w, h, rgb, 15) == tuple(n for c in range(3) for n in histogram(rgb[c::3]))
    print("Photo rotation, bounds, RGB histograms and empty platen OK")


check_photos()


def check_ocr(w, h, jobs, rgb):
    assert len(rgb) == 3*w*h
    with connect() as sock:
        sock.sendall(request(w, h, 8, jobs) + rgb)
        assert receive(sock, 24) == request(w, h, 8, min(h, jobs), size=w*h)
        actual = receive(sock, w*h)
    gray = [(77*r + 150*g + 29*b) // 256 for r, g, b in zip(*[iter(rgb)]*3)]
    # Эталон на отсортированном массиве без гистограммы и таблицы замены.
    ordered = sorted(gray)
    skip = len(gray) // 200
    low, high = ordered[skip], ordered[-1-skip]
    if high - low >= 16:
        gray = [min(255, max(0, (v-low)*255 // (high-low))) for v in gray]
    if sum(v < 128 for v in gray) * 2 > len(gray):
        gray = [255-v for v in gray]
    assert actual == bytes(gray)


def otsu(bins):
    # Сравниваем межклассовые дисперсии точно, при равенстве берём первый порог.
    n = sum(bins)
    total = sum(i * count for i, count in enumerate(bins))
    best, threshold = 0, 128
    count = weight = 0
    for i, size in enumerate(bins):
        if not size:
            continue
        count += size
        weight += i * size
        if count == n:
            break
        score = Fraction((n * weight - total * count)**2, count * (n - count))
        if score > best:
            best, threshold = score, i + 1
    return threshold


def suggest(bins):
    cut = otsu(bins)
    n = sum(bins)
    dark = sum(bins[:cut])
    light = n - dark
    mean = Fraction(sum(i * count for i, count in enumerate(bins)), n)
    variance = sum((i - mean)**2 * count for i, count in enumerate(bins)) / n
    choice = 0
    if min(dark, light) > n // 1000 and variance >= 9:
        paper = Fraction(sum(i * bins[i] for i in range(cut, 256)), light)
        ink = Fraction(sum(i * bins[i] for i in range(cut)), dark)
        between = dark * light * (paper - ink)**2 / n**2
        choice = 14 if between >= Fraction(9, 10) * variance else 16 if paper > 175 and dark * 3 < n else 15
    return cut, choice


def check_histogram(w, h, rgb):
    bins = histogram((77*r + 150*g + 29*b) // 256 for r, g, b in zip(*[iter(rgb)]*3))
    cut, choice = suggest(bins)
    with connect() as sock:
        sock.sendall(request(w, h, 13) + rgb)
        assert receive(sock, 24) == request(w, h, 13, min(h, 4), size=1032)
        assert receive(sock, 1032) == struct.pack("<258I", *bins, cut, choice)


def sauvola(src, w, h, x, y):
    window = [src[j*w+i] for j in range(max(0, y-7), min(y+8, h))
              for i in range(max(0, x-7), min(x+8, w))]
    n = len(window)
    mean = sum(window) / n
    sigma = math.sqrt(sum((v - mean)**2 for v in window) / n)
    return 255 if src[y*w+x] >= mean * (1 + 0.2 * (sigma / 128 - 1)) else 0


def kernel(code, window):
    a, b, c, d, e, f, g, h, i = window
    if code == 17:
        value = 5*e - b - d - f - h
    elif code == 18:
        value = (a + 2*b + c + 2*d + 4*e + 2*f + g + 2*h + i) // 16
    elif code == 19:
        value = abs(c + 2*f + i - a - 2*d - g) + abs(g + 2*h + i - a - 2*b - c)
    elif code == 20:
        value = min(window)
    else:
        value = max(window)
    return max(0, min(255, value))


def pipeline(w, h, jobs, steps, threshold=135, op=6, rgb=None):
    if rgb is None:
        rgb = bytes((i * 43 + i // 7 * 17) % 256 for i in range(w*h*3))
    assert len(rgb) == w*h*3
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
        if code == 23:
            _, code = suggest(histogram(src))
            if not code:
                continue
        if code == 14:
            cut = otsu(histogram(src))
        elif code == 15:
            low, high = min(src), max(src)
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
            elif code == 14:
                values[i] = 255 if pixel >= cut else 0
            elif code == 15 and low != high:
                values[i] = (pixel - low) * 255 // (high - low)
            elif code == 16:
                values[i] = sauvola(src, w, h, x, y)
            elif 17 <= code <= 21 and 0 < x < w-1 and 0 < y < h-1:
                values[i] = kernel(code, [src[i+j+k] for j in (-w, 0, w) for k in (-1, 0, 1)])
            elif code in (24, 25) and 0 < x < w-1 and 0 < y < h-1:
                neighbors = [src[i+j+k] for j in (-w, 0, w) for k in (-1, 0, 1) if j or k]
                if code == 24 and pixel <= 96 and min(neighbors) >= 220:
                    values[i] = min(neighbors)
                if code == 25 and 185 <= pixel < 240 and max(neighbors+[pixel])-min(neighbors+[pixel]) <= 12:
                    values[i] += (255-pixel)//4
            elif code == 22:
                values[i] = 255 - pixel
    if actual != bytes(values):
        i = next(i for i, pixel in enumerate(values) if actual[i] != pixel)
        raise AssertionError((w, h, jobs, op, steps, i, actual[i], values[i]))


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
# Ответ с обеих сторон границы страницы после частичного munmap.
for size in (4095, 4096, 4097):
    pipeline(size, 1, 2, (22,))
    pipeline(size, 1, 2, (22, 3))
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

for op in (6, 7):
    for levels in ([210], [20, 230], [20, 90, 150], [50] + [170]*4 + [240]*5):
        pipeline(20, 15, 4, (23,), op=op, rgb=bytes(v for v in levels for _ in range(3))*(300//len(levels)))
    pipeline(41, 13, 8, (3, 23, 22), op=op)
print("Automatic document profile and chained filters OK")
check_histogram(1, 1, bytes([210])*3)
check_histogram(2, 1, bytes([80])*3 + bytes([82])*3)
check_histogram(2, 1, bytes([20])*3 + bytes([230])*3)
check_histogram(20, 50, bytes([50])*300 + bytes([170])*1350 + bytes([240])*1350)
check_histogram(3, 1, bytes([30])*3 + bytes([90])*3 + bytes([150])*3)
check_histogram(32, 8, bytes(range(256))*3)
# Равные оценки Оцу, дисперсия ровно 9 и доля межклассовой дисперсии ровно 90%.
tie = bytes(3*24906) + bytes([60])*(3*23127) + bytes([130])*(3*14232)
check_histogram(105, 593, tie)
pipeline(105, 593, 4, (14,), rgb=tie)
check_histogram(513, 1542, bytes([237])*(3*395523) + bytes([243])*(3*395523))
check_histogram(3, 3, bytes(12) + bytes([23])*3 + bytes([46])*12)
check_histogram(1600, 1600, bytes(3*1024000) + bytes([127])*(3*512000) + bytes([254])*(3*1024000))
for jobs in (1, 2, 4, 8):
    for step, paper, center in [(24, 220, 96), (24, 219, 96), (24, 255, 97),
                                (25, 197, 185), (25, 198, 185), (25, 240, 240)]:
        pixels = bytearray([paper]*99)
        pixels[49] = center
        pipeline(11, 9, jobs, (step,), rgb=bytes(v for v in pixels for _ in range(3)))
    pipeline(41, 13, jobs, (24, 25, 23), op=7)
for code in range(14, 23):
    pipeline(23, 19, 8, (code,))
for jobs in (1, 4):
    pipeline(21, 67, jobs, (18, 15, 16), op=7)
    pipeline(19, 33, jobs, (15, 17, 14))
pipeline(3, 3, 8, (20, 21, 22), op=7)
pipeline(1, 1, 8, (16,), rgb=bytes(3))
pipeline(2, 9, 8, (19, 18, 16))
pipeline(5, 1, 2, (15,), rgb=bytes([137])*15)
pipeline(2, 3, 4, (14,), rgb=bytes([100])*18)
pipeline(11, 9, 2, (14, 22, 2), op=7)
for steps, t in [((14, 0, 0), 1), ((15, 15, 0), 0), ((22, 0, 16), 0), ((26, 0, 0), 0)]:
    with connect() as sock:
        sock.sendall(request(1, 1, 6, 1, t) + bytes(steps))
        assert header.unpack(receive(sock, header.size))[4] == 1
print("Histogram, Otsu, Sauvola, contrast, kernels and enhanced chains OK")

# Прямой запрос OCR без списка шагов, в том числе кадр шире превью.
ocr_rgb = b"".join(bytes([x, x + 5, x + 15])*2048 for x in range(25, 205, 20))
for jobs in (1, 2, 4, 8):
    check_ocr(2048, 9, jobs, ocr_rgb)
for values in ([32], [180], [0, 255], [64, 64, 192, 192, 192],
               [125, 140, 140], [125, 141, 141], [125, 125, 133, 141, 141],
               [0] + [75]*160 + [162]*38 + [255], [0] + [200]*198 + [255]):
    check_ocr(len(values), 1, 8, bytes(v for x in values for v in (x, x, x)))
for op in (6, 7):
    with connect() as sock:
        sock.sendall(request(1, 1, op) + bytes([8, 0, 0]))
        assert header.unpack(receive(sock, header.size))[4] == 1
print("OCR levels, polarity, narrow ranges and strip boundaries OK")

for w, h, start, end, expected in [(1, 1, 0, 0, 0), (103, 65, 0, 0, 51),
                                    (300, 180, 118, 126, 122), (1600, 127, 920, 928, 924)]:
    with connect() as sock:
        row = bytes(80 if start <= x < end else 250 for x in range(w) for _ in range(3))
        sock.sendall(request(w, h, 16, 4) + row*h)
        assert receive(sock, 24) == request(w, h, 16, min(4,h), size=16)
        split, confidence, a, b = struct.unpack("<4i", receive(sock, 16))
        assert split == expected and (confidence >= 24) == (end > start) and a == b == 0
print("Book fold, weak contrast, tiny frames and maximum preview width OK")

for jobs in (1, 2, 4, 8):
    for w,h in [(1, 1), (39, 21)]:
        values = [((k*15317+255)&65535) for k in range(w*h*3)]
        values[:3] = [65535]*3
        data = struct.pack("<%dH"%len(values), *values)
        with connect() as sock:
            sock.sendall(request(w,h,9,jobs,size=len(data)) + data)
            assert receive(sock,24) == request(w,h,9,min(jobs,h),size=w*h*2)
            result = struct.unpack("<%dH"%(w*h), receive(sock,w*h*2))
            assert list(result) == [(77*r+150*g+29*b)//256 for r,g,b in zip(*[iter(values)]*3)]
print("RGB16 and Gray16 preserve low bytes and worker boundaries OK")

for packet, code in [
    (request(1601, 1, op=16), 2), (request(1, 1, op=16, t=1), 1),
    (request(1, 1, op=8, t=1), 1), (request(1, 1, op=8, jobs=9), 1),
    (request(1, 1, op=8, size=1), 1), (request(8192, 8192, op=8), 2),
    (request(1, 1, op=9), 1), (request(8192, 4096, op=9, size=8192*4096*6), 2),
    (request(1601, 1, op=14), 2), (request(1, 1601, op=15), 2),
    (request(1601, 1, op=13), 2), (request(1, 1, op=13, t=1), 1),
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
