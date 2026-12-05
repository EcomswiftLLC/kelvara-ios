"""Writes DNG layout variants made from a bundled sample, to learn which ones an older system can read."""
import struct, sys
from pathlib import Path
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT = Path(sys.argv[1]); OUT.mkdir(parents=True, exist_ok=True)
XYZ_TO_RGB = [3.2406, -1.5372, -0.4986, -0.9689, 1.8758, 0.0415, 0.0557, -0.2040, 1.0570]
FMT = {1: "B", 3: "H", 4: "I", 5: "II", 10: "ii"}


def entry(tag, typ, values):
    if typ == 2:
        b = values.encode() + b"\0"
        return (tag, typ, len(b), b)
    b = b""
    for v in values:
        b += struct.pack("<" + FMT[typ], int(round(v * 10000)), 10000) if typ in (5, 10) else struct.pack("<" + FMT[typ], v)
    return (tag, typ, len(values), b)


def ifd_bytes(entries, start):
    entries = sorted(entries, key=lambda e: e[0])
    size = 2 + len(entries) * 12 + 4
    out, extra = struct.pack("<H", len(entries)), b""
    for tag, typ, count, b in entries:
        if len(b) > 4:
            out += struct.pack("<HHII", tag, typ, count, start + size + len(extra))
            extra += b + (b"\0" if len(b) % 2 else b"")
        else:
            out += struct.pack("<HHI", tag, typ, count) + b.ljust(4, b"\0")
    return out + struct.pack("<I", 0) + extra


def pixels(w, h, bayer):
    img = Image.open(ROOT / "Sources/Resources/Samples/lake-autumn.jpg").convert("RGB").resize((w, h), Image.LANCZOS)
    s = np.asarray(img).astype(np.float64) / 255
    lin = (np.clip(np.where(s <= 0.04045, s / 12.92, ((s + 0.055) / 1.055) ** 2.4), 0, 1) * 65535).round().astype("<u2")
    if bayer:
        m = lin[:, :, 1].copy()
        m[0::2, 0::2] = lin[0::2, 0::2, 0]
        m[1::2, 1::2] = lin[1::2, 1::2, 2]
        lin = m
    return lin.tobytes(), img


def write(name, w=600, h=400, bayer=False, crop=False, sub=False, version=(1, 4), make="Ecom Swift LLC", model="Kelvara test fixture", unique="Kelvara Test Camera"):
    data, img = pixels(w, h, bayer)
    spp = 1 if bayer else 3
    raw = [entry(254, 4, [0]), entry(256, 4, [w]), entry(257, 4, [h]), entry(258, 3, [16] * spp), entry(259, 3, [1]),
           entry(262, 3, [32803 if bayer else 34892]), entry(277, 3, [spp]), entry(278, 4, [h]), entry(279, 4, [len(data)]),
           entry(284, 3, [1]), entry(50714, 4, [0] * spp), entry(50717, 4, [65535] * spp)]
    if bayer:
        raw += [entry(33421, 3, [2, 2]), entry(33422, 1, [0, 1, 1, 2]), entry(50710, 1, [0, 1, 2]), entry(50711, 3, [1])]
    if crop:
        raw += [entry(50718, 5, [1, 1]), entry(50719, 4, [0, 0]), entry(50720, 4, [w, h]), entry(50829, 4, [0, 0, h, w])]
    cam = [entry(271, 2, make), entry(272, 2, model), entry(274, 3, [1]), entry(50706, 1, [version[0], version[1], 0, 0]),
           entry(50707, 1, [1, 1, 0, 0]), entry(50708, 2, unique), entry(50721, 10, XYZ_TO_RGB), entry(50728, 5, [1, 1, 1]),
           entry(50730, 10, [0]), entry(50778, 3, [21])]
    if not sub:
        def build(offset):
            return ifd_bytes(raw + cam + [entry(273, 4, [offset])], 8)
        head = build(0)
        blob = b"II*\0" + struct.pack("<I", 8) + build(8 + len(head)) + data
    else:
        t = img.resize((150, 100))
        thumb = t.tobytes()
        first = [entry(254, 4, [1]), entry(256, 4, [150]), entry(257, 4, [100]), entry(258, 3, [8, 8, 8]), entry(259, 3, [1]),
                 entry(262, 3, [2]), entry(277, 3, [3]), entry(278, 4, [100]), entry(279, 4, [len(thumb)]), entry(284, 3, [1])]
        def build0(thumb_at, sub_at):
            return ifd_bytes(first + cam + [entry(273, 4, [thumb_at]), entry(330, 4, [sub_at])], 8)
        n0 = len(build0(0, 0))
        sub_at = 8 + n0
        def build1(offset):
            return ifd_bytes(raw + [entry(273, 4, [offset])], sub_at)
        n1 = len(build1(0))
        thumb_at = sub_at + n1
        data_at = thumb_at + len(thumb)
        blob = b"II*\0" + struct.pack("<I", 8) + build0(thumb_at, sub_at) + build1(data_at) + thumb + data
    (OUT / f"{name}.dng").write_bytes(blob)


for bayer in (False, True):
    k = "bayer" if bayer else "linear"
    write(f"{k}-1-flat", bayer=bayer)
    write(f"{k}-2-crop", bayer=bayer, crop=True)
    write(f"{k}-3-sub", bayer=bayer, sub=True)
    write(f"{k}-4-sub-crop", bayer=bayer, sub=True, crop=True)
    write(f"{k}-5-sub-crop-large", w=4032, h=3024, bayer=bayer, sub=True, crop=True)
    write(f"{k}-6-sub-crop-v12", bayer=bayer, sub=True, crop=True, version=(1, 2))
