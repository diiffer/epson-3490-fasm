"""Независимая проверка объектов синтетического PDF из EditionFlow. Только для формата вывода Quartz."""
import re
import sys
import zlib
from pathlib import Path


def objects(path):
    data = path.read_bytes()
    assert data.count(b"%%EOF") == 1
    xref = int(re.search(rb"startxref\s+(\d+)\s+%%EOF\s*$", data)[1])
    table, trailer = data[xref:].split(b"trailer", 1)
    assert b"/Prev" not in trailer
    lines = table.splitlines()
    assert lines[0].strip() == b"xref" and lines[1].split()[0] == b"0"
    positions = [(int(line.split()[0]), i) for i, line in enumerate(lines[2:]) if line.endswith((b"n ", b"n"))]
    positions.sort()
    result = {}
    for (offset, number), (end, _) in zip(positions, positions[1:]+[(xref, 0)]):
        record = data[offset:end].strip()
        assert record.startswith(b"%d 0 obj" % number) and record.endswith(b"endobj")
        result[number] = record.split(b"obj", 1)[1][:-6].strip()
    assert len(result) == len(re.findall(rb"(?m)^\d+ 0 obj", data))
    return result


def outline(path):
    obj = objects(path)
    catalog = next(o for o in obj.values() if b"/Type /Catalog" in o)
    root = obj[int(re.search(rb"/Outlines (\d+) 0 R", catalog)[1])]
    tree = obj[int(re.search(rb"/Pages (\d+) 0 R", catalog)[1])]
    kids = re.findall(rb"(\d+) 0 R", re.search(rb"/Kids\s*\[([^]]+)", tree)[1])
    first = re.search(rb"/First (\d+) 0 R", root)[1]
    last = re.search(rb"/Last (\d+) 0 R", root)[1]
    # Quartz может сохранить дубликат словаря последнего элемента под отдельным номером.
    for ref in (first,last):
        item = obj[int(ref)]
        assert b"/Title (SECOND)" in item and b"/Next" not in item and b"/Prev" not in item
        assert re.search(rb"/Dest\s*\[\s*(\d+) 0 R", item)[1] == kids[1]
    authors = [o for o in obj.values() if b"/Type /Annot" in o and b"/T " in o]
    assert authors and all(b"/T (Scanline)" in o for o in authors)
    print("Independent bookmark count, title and destination OK")


def raster(path):
    obj = objects(path)
    images, contents = {}, []
    for value in obj.values():
        header, sep, payload = value.partition(b"stream\n")
        assert not re.search(rb"/(OCG|OCProperties|Annots|Font|ActualText|Metadata|PieceInfo|SMask|Mask|EmbeddedFiles|AcroForm|Outlines|Form|Filespec|JavaScript|StructTreeRoot)\b",header)
        if not sep:
            continue
        assert b"/Filter /FlateDecode" in header
        length = int(re.search(rb"/Length (\d+)", header)[1])
        assert payload[length:].strip() == b"endstream"
        decoder = zlib.decompressobj()
        raw = decoder.decompress(payload[:length])
        assert decoder.eof and not decoder.unused_data
        if b"/Subtype /Image" in header:
            w = int(re.search(rb"/Width (\d+)", header)[1])
            h = int(re.search(rb"/Height (\d+)", header)[1])
            assert len(raw) == w*h*3 and b"/BitsPerComponent 8" in header
            images[len(images)] = (w,h,raw)
        elif b"/Alternate /DeviceRGB" in header:
            assert raw[36:40] == b"acsp"
        else:
            assert re.fullmatch(rb"(?:q |Q |/Perceptual ri )*280 0 0 360 0 0 cm /Im\d+ Do(?: Q)*\s*",raw)
            contents.append(raw)
    assert len(images) == len(contents) == 1
    return images[0]


def check(folder):
    outline(folder/"marked.pdf")
    w,h,first = raster(folder/"removed-a.pdf")
    assert (w,h,first) == raster(folder/"removed-b.pdf")
    # Сравниваем непосредственно распакованные пиксели, без рендеринга PDF.
    for y in range(int(h*76/360),int(h*124/360)):
        assert not any(first[(y*w+int(w*21/280))*3:(y*w+int(w*254/280))*3])
    print("Two distinct markers yield identical raw page images, black pixels, no hidden layers OK")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
