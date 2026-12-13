#!/usr/bin/env python3
"""
make_icon.py - builds assets/quillos.ico (+ assets/quillos_preview.png) from the 16 x 16 pixel art below
(a Q on a tiny screen). Edit ART / PALETTE, run this again, and the .ico changes.
Pure standard library; run on any OS:   python make_icon.py
"""
import os
import struct
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))

# . = transparent   D dark screen   E screen edge   C cyan letter   B bright cyan   T title bar   W white
ART = [
    "EEEEEEEEEEEEEEEE",
    "ETTTTTTTTTTTWDWE",
    "EEEEEEEEEEEEEEEE",
    "EDDDDDDDDDDDDDDE",
    "EDDDDCCCCCCDDDDE",
    "EDDDCCBBBBCCDDDE",
    "EDDDCCDDDDCCDDDE",
    "EDDDCCDDDDCCDDDE",
    "EDDDCCDDDDCCDDDE",
    "EDDDCCDDCDCCDDDE",
    "EDDDCCBBBCCCDDDE",
    "EDDDDCCCCCCCDDDE",
    "EDDDDDDDDDCCDDDE",
    "EDDWDDDDDDDDDDDE",
    "EDDDDDDDDDDDDDDE",
    "EEEEEEEEEEEEEEEE",
]
PALETTE = {"D": "#06121c", "E": "#4f7f90", "C": "#2b8aa8", "B": "#7fd4e0", "T": "#000080",
           "W": "#ffffff"}


def to_pixels(art, palette):
    px = []
    for row in art:
        out = []
        for ch in row:
            if ch == ".":
                out.append((0, 0, 0, 0))                 # transparent corner
            else:
                h = palette[ch].lstrip("#")
                out.append((int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), 255))
        px.append(out)
    assert len(px) == 16 and all(len(r) == 16 for r in px), "the icon art must be 16 x 16"
    return px


def scale(px, size):                       # nearest-neighbour keeps the pixels crisp
    n = len(px)
    return [[px[y * n // size][x * n // size] for x in range(size)] for y in range(size)]


def png(rows):
    h, w = len(rows), len(rows[0])
    raw = b"".join(b"\x00" + b"".join(bytes(p) for p in r) for r in rows)

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def dib(rows):                             # classic icon bitmap (best compatibility for small sizes)
    s = len(rows)
    head = struct.pack("<IiiHHIIiiII", 40, s, s * 2, 1, 32, 0, s * s * 4, 0, 0, 0, 0)
    pix = b"".join(bytes((b, g, r, a)) for row in reversed(rows) for (r, g, b, a) in row)
    return head + pix + b"\x00" * (((s + 31) // 32) * 4 * s)


def build_ico(px, sizes=(16, 24, 32, 48, 64, 128, 256)):
    images = [(s, png(scale(px, s)) if s >= 64 else dib(scale(px, s))) for s in sizes]
    out = struct.pack("<HHH", 0, 1, len(images))
    offset = 6 + 16 * len(images)
    for s, data in images:
        b = s if s < 256 else 0
        out += struct.pack("<BBBBHHII", b, b, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    return out + b"".join(d for _, d in images)


if __name__ == "__main__":
    px = to_pixels(ART, PALETTE)
    os.makedirs(os.path.join(HERE, "assets"), exist_ok=True)
    open(os.path.join(HERE, "assets", "quillos.ico"), "wb").write(build_ico(px))
    open(os.path.join(HERE, "assets", "quillos_preview.png"), "wb").write(png(scale(px, 256)))
    print("wrote assets/quillos.ico and assets/quillos_preview.png")
