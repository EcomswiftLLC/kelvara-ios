"""Writes Tests/Fixtures/sample-linear.dng: a small LinearRaw DNG (the layout Apple ProRAW uses) made from the bundled
Pexels sample lake-autumn.jpg, so the unit tests can run the RAW path through CIRAWFilter. Usage: python tools/make_test_dng.py
"""
import struct
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "Sources/Resources/Samples/lake-autumn.jpg"
OUT = ROOT / "Tests/Fixtures/sample-linear.dng"

img = Image.open(SRC).convert("RGB").resize((600, 400), Image.LANCZOS)
srgb = np.asarray(img).astype(np.float64) / 255
lin = np.where(srgb <= 0.04045, srgb / 12.92, ((srgb + 0.055) / 1.055) ** 2.4)
data = (np.clip(lin, 0, 1) * 65535).round().astype("<u2").tobytes()
W, H = img.size

# XYZ (D65) -> linear sRGB: the "camera" is linear sRGB.
XYZ_TO_RGB = [3.2406, -1.5372, -0.4986, -0.9689, 1.8758, 0.0415, 0.0557, -0.2040, 1.0570]

entries = []  # (tag, type, count, value bytes)


def add(tag, typ, values):
    fmt = {1: "B", 2: "s", 3: "H", 4: "I", 5: "II", 10: "ii"}[typ]
    if typ == 2:
        b = values.encode() + b"\0"
        entries.append((tag, typ, len(b), b))
        return
    b = b""
    for v in values:
        if typ in (5, 10):
            den = 10000
            b += struct.pack("<" + fmt, int(round(v * den)), den)
        else:
            b += struct.pack("<" + fmt, v)
    entries.append((tag, typ, len(values), b))


add(254, 4, [0])
add(256, 4, [W])
add(257, 4, [H])
add(258, 3, [16, 16, 16])
add(259, 3, [1])
add(262, 3, [34892])
add(271, 2, "Ecom Swift LLC")
add(272, 2, "Kelvara test fixture")
add(273, 4, [0])  # strip offset, patched below
add(274, 3, [1])
add(277, 3, [3])
add(278, 4, [H])
add(279, 4, [len(data)])
add(284, 3, [1])
add(50706, 1, [1, 4, 0, 0])
add(50707, 1, [1, 1, 0, 0])
add(50708, 2, "Kelvara Test Camera")
add(50714, 4, [0, 0, 0])
add(50717, 4, [65535, 65535, 65535])
add(50721, 10, XYZ_TO_RGB)
add(50728, 5, [1, 1, 1])
add(50730, 10, [0])
add(50778, 3, [21])
entries.sort(key=lambda e: e[0])

n = len(entries)
ifd_size = 2 + n * 12 + 4
extra_start = 8 + ifd_size
extra = b""
offsets = {}
for tag, typ, count, b in entries:
    if len(b) > 4:
        offsets[tag] = extra_start + len(extra)
        extra += b + (b"\0" if len(b) % 2 else b"")
data_offset = extra_start + len(extra)
out = bytearray(b"II*\0" + struct.pack("<I", 8))
out += struct.pack("<H", n)
for tag, typ, count, b in entries:
    if tag == 273:
        b = struct.pack("<I", data_offset)
    if tag in offsets:
        out += struct.pack("<HHII", tag, typ, count, offsets[tag])
    else:
        out += struct.pack("<HHI", tag, typ, count) + b.ljust(4, b"\0")
out += struct.pack("<I", 0)
out += extra
out += data
OUT.write_bytes(bytes(out))
print("wrote", OUT, len(out), "bytes", W, "x", H)
