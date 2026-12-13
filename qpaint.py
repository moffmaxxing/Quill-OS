"""qpaint - the pixel canvas behind the Paint app.

All the heavy work (drawing, flood fill, undo, drawing the picture on screen, reading and writing BMP / ICO / PNG files)
is done here in Python; the Quill app (osimage/system/apps/paint.q) only decides what to do and calls it.

A pixel is an int: 0xRRGGBB, or -1 for "transparent".  Standard library only.
"""
import base64
import math
import os
import random
import struct
import zlib

T = -1
MAX_SIDE = 512
UNDO_PIXELS = 6_000_000          # all undo copies together stay under this many pixels


# ------------------------------------------------------------------------------------------ colours
def parse_color(text):
    """'#ff8800', 'ff8800', '#f80', 'rgb(255,136,0)', '255 136 0', 'transparent'  ->  int, or None when it is not a colour."""
    s = str(text).strip().lower()
    if s in ("transparent", "none", "clear"):
        return T
    if s.startswith("rgb"):
        s = s[s.find("(") + 1:].rstrip(") ")
    for sep in (",", ";"):
        s = s.replace(sep, " ")
    parts = s.split()
    if len(parts) == 3 and all(p.isdigit() for p in parts):
        r, g, b = (int(p) for p in parts)
        if max(r, g, b) <= 255:
            return (r << 16) | (g << 8) | b
        return None
    s = s.replace(" ", "").lstrip("#")
    if s.startswith("0x"):
        s = s[2:]
    if len(s) == 3:
        s = "".join(c * 2 for c in s)
    if len(s) == 8:                      # #rrggbbaa: alpha under half = transparent
        try:
            return T if int(s[6:], 16) < 128 else int(s[:6], 16)
        except ValueError:
            return None
    if len(s) != 6:
        return None
    try:
        return int(s, 16)
    except ValueError:
        return None


def parse_dims(text):
    """'64x48', '64 x 48', '64,48', '64' (square), plus the words transparent / t, tl / center / br.
    -> {"w", "h", "transparent", "anchor"} or None."""
    import re
    s = str(text).lower()
    nums = [int(n) for n in re.findall(r"\d+", s)]
    if not nums or len(nums) > 2:
        return None
    w = nums[0]
    h = nums[1] if len(nums) == 2 else nums[0]
    words = re.findall(r"[a-z]+", s.replace("x", " ") if re.search(r"\d\s*x\s*\d", s) else s)
    anchor = 0
    if "center" in words or "centre" in words or "middle" in words:
        anchor = 1
    if "br" in words or "bottom" in words:
        anchor = 2
    return {"w": w, "h": h, "transparent": bool({"transparent", "t", "clear"} & set(words)), "anchor": anchor}


def parse_sizes(text):
    """'16, 32 48 256' -> [16, 32, 48, 256] (1..256), or None."""
    import re
    nums = [int(n) for n in re.findall(r"\d+", str(text))]
    if not nums or any(n < 1 or n > 256 for n in nums):
        return None
    return sorted(set(nums))


_HEX = {}


def hex_of(c):
    if c < 0:
        return "transparent"
    h = _HEX.get(c)
    if h is None:
        h = _HEX[c] = "#%06x" % c
    return h


def _contrast(c):
    r, g, b = (c >> 16) & 255, (c >> 8) & 255, c & 255
    return "#000000" if (r * 299 + g * 587 + b * 114) > 128000 else "#ffffff"


# ------------------------------------------------------------------------------------------ the canvas
class Canvas:
    def __init__(self, w=32, h=32, fill=0xFFFFFF):
        w, h = self._clamp(w), self._clamp(h)
        self.w, self.h = w, h
        self.px = [fill] * (w * h)
        self.undo = []
        self.redo = []
        self.dirty = False
        self.rng = random.Random()

    @staticmethod
    def _clamp(n):
        n = int(n)
        if n < 1 or n > MAX_SIDE:
            raise ValueError("the size must be between 1 and %d pixels" % MAX_SIDE)
        return n

    # ---- history
    def _limit(self):
        return max(4, min(60, UNDO_PIXELS // max(1, self.w * self.h)))

    def begin(self):
        """Call before a change: the picture as it is now becomes one undo step."""
        self.undo.append((self.w, self.h, list(self.px)))
        if len(self.undo) > self._limit():
            del self.undo[0]
        self.redo = []
        self.dirty = True

    def restore_last(self):
        """Put back the picture from the last begin() (used to redraw a line / shape preview) without removing the step."""
        if self.undo:
            w, h, px = self.undo[-1]
            self.w, self.h, self.px = w, h, list(px)

    def cancel(self):
        if self.undo:
            w, h, px = self.undo.pop()
            self.w, self.h, self.px = w, h, px

    def do_undo(self):
        if not self.undo:
            return False
        self.redo.append((self.w, self.h, self.px))
        self.w, self.h, self.px = self.undo.pop()
        self.dirty = True
        return True

    def do_redo(self):
        if not self.redo:
            return False
        self.undo.append((self.w, self.h, self.px))
        self.w, self.h, self.px = self.redo.pop()
        self.dirty = True
        return True

    # ---- drawing
    def get(self, x, y):
        if 0 <= x < self.w and 0 <= y < self.h:
            return self.px[y * self.w + x]
        return None

    def set(self, x, y, c):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y * self.w + x] = c

    def dot(self, x, y, c, size=1):
        size = max(1, int(size))
        if size == 1:
            self.set(x, y, c)
            return
        r = size / 2.0
        x0 = x - (size - 1) // 2
        y0 = y - (size - 1) // 2
        for yy in range(y0, y0 + size):
            for xx in range(x0, x0 + size):
                if size <= 2 or (xx - x0 + 0.5 - r) ** 2 + (yy - y0 + 0.5 - r) ** 2 <= r * r + 0.25:
                    self.set(xx, yy, c)

    def line(self, x0, y0, x1, y1, c, size=1):
        x0, y0, x1, y1 = int(x0), int(y0), int(x1), int(y1)
        dx, dy = abs(x1 - x0), -abs(y1 - y0)
        sx = 1 if x0 < x1 else -1
        sy = 1 if y0 < y1 else -1
        err = dx + dy
        while True:
            self.dot(x0, y0, c, size)
            if x0 == x1 and y0 == y1:
                break
            e2 = 2 * err
            if e2 >= dy:
                err += dy
                x0 += sx
            if e2 <= dx:
                err += dx
                y0 += sy

    def rect(self, x0, y0, x1, y1, c, size=1, fill=False):
        x0, x1 = sorted((int(x0), int(x1)))
        y0, y1 = sorted((int(y0), int(y1)))
        if fill:
            for y in range(max(0, y0), min(self.h - 1, y1) + 1):
                for x in range(max(0, x0), min(self.w - 1, x1) + 1):
                    self.px[y * self.w + x] = c
            return
        for x in range(x0, x1 + 1):
            self.dot(x, y0, c, size)
            self.dot(x, y1, c, size)
        for y in range(y0, y1 + 1):
            self.dot(x0, y, c, size)
            self.dot(x1, y, c, size)

    def ellipse(self, x0, y0, x1, y1, c, size=1, fill=False):
        x0, x1 = sorted((int(x0), int(x1)))
        y0, y1 = sorted((int(y0), int(y1)))
        a, b = (x1 - x0) / 2.0, (y1 - y0) / 2.0
        cx, cy = x0 + a, y0 + b
        if a <= 0 or b <= 0:
            self.line(x0, y0, x1, y1, c, size)
            return
        if fill:
            for y in range(y0, y1 + 1):
                t = 1 - ((y - cy) / b) ** 2
                if t < 0:
                    continue
                dx = a * math.sqrt(t)
                for x in range(int(round(cx - dx)), int(round(cx + dx)) + 1):
                    self.set(x, y, c)
            return
        for y in range(y0, y1 + 1):
            t = 1 - ((y - cy) / b) ** 2
            if t < 0:
                continue
            dx = a * math.sqrt(t)
            self.dot(int(round(cx - dx)), y, c, size)
            self.dot(int(round(cx + dx)), y, c, size)
        for x in range(x0, x1 + 1):
            t = 1 - ((x - cx) / a) ** 2
            if t < 0:
                continue
            dy = b * math.sqrt(t)
            self.dot(x, int(round(cy - dy)), c, size)
            self.dot(x, int(round(cy + dy)), c, size)

    def spray(self, x, y, c, size=1):
        r = max(2, int(size) * 2 + 1)
        for _ in range(r * 2):
            ang = self.rng.random() * 6.2832
            d = math.sqrt(self.rng.random()) * r
            self.set(int(round(x + math.cos(ang) * d)), int(round(y + math.sin(ang) * d)), c)

    def flood(self, x, y, c):
        """Fill the area of identical pixels around (x, y).  Returns how many pixels changed."""
        w, h, px = self.w, self.h, self.px
        if not (0 <= x < w and 0 <= y < h):
            return 0
        target = px[y * w + x]
        if target == c:
            return 0
        n = 0
        stack = [(x, y)]
        while stack:
            sx, sy = stack.pop()
            row = sy * w
            if px[row + sx] != target:
                continue
            lo = sx
            while lo > 0 and px[row + lo - 1] == target:
                lo -= 1
            hi = sx
            while hi < w - 1 and px[row + hi + 1] == target:
                hi += 1
            for xx in range(lo, hi + 1):
                px[row + xx] = c
            n += hi - lo + 1
            for ny in (sy - 1, sy + 1):
                if 0 <= ny < h:
                    nrow = ny * w
                    inside = False
                    for xx in range(lo, hi + 1):
                        if px[nrow + xx] == target:
                            if not inside:
                                stack.append((xx, ny))
                                inside = True
                        else:
                            inside = False
        return n

    def replace_all(self, x, y, c):
        t = self.get(x, y)
        if t is None or t == c:
            return 0
        n = 0
        for i, v in enumerate(self.px):
            if v == t:
                self.px[i] = c
                n += 1
        return n

    # ---- whole-picture changes (each one is a single undo step, the caller calls begin() first)
    def clear(self, c):
        self.px = [c] * (self.w * self.h)

    def resize(self, nw, nh, fill=0xFFFFFF, ax=0, ay=0):
        """New canvas size.  The picture keeps its pixels, anchored top-left (ax=ay=0), centre (1) or bottom-right (2)."""
        nw, nh = self._clamp(nw), self._clamp(nh)
        out = [fill] * (nw * nh)
        ox = {0: 0, 1: (nw - self.w) // 2, 2: nw - self.w}[ax]
        oy = {0: 0, 1: (nh - self.h) // 2, 2: nh - self.h}[ay]
        for y in range(self.h):
            ty = y + oy
            if 0 <= ty < nh:
                for x in range(self.w):
                    tx = x + ox
                    if 0 <= tx < nw:
                        out[ty * nw + tx] = self.px[y * self.w + x]
        self.w, self.h, self.px = nw, nh, out

    def scale(self, nw, nh):
        """Stretch the whole picture to a new size (nearest pixel - keeps pixel art sharp)."""
        nw, nh = self._clamp(nw), self._clamp(nh)
        out = []
        for y in range(nh):
            sy = min(self.h - 1, y * self.h // nh)
            row = sy * self.w
            for x in range(nw):
                out.append(self.px[row + min(self.w - 1, x * self.w // nw)])
        self.w, self.h, self.px = nw, nh, out

    def flip_h(self):
        w = self.w
        self.px = [v for y in range(self.h) for v in reversed(self.px[y * w:(y + 1) * w])]

    def flip_v(self):
        w = self.w
        self.px = [v for y in reversed(range(self.h)) for v in self.px[y * w:(y + 1) * w]]

    def rotate(self, quarter=1):
        """Turn clockwise by 90 degrees (quarter=1), 180 (2) or 270 (3)."""
        for _ in range(int(quarter) % 4):
            w, h = self.w, self.h
            out = [0] * (w * h)
            for y in range(h):
                for x in range(w):
                    out[x * h + (h - 1 - y)] = self.px[y * w + x]
            self.w, self.h, self.px = h, w, out

    def invert(self):
        self.px = [v if v < 0 else v ^ 0xFFFFFF for v in self.px]

    # ---- showing it on the screen
    def draw(self, ui, area, view, ox, oy, zoom, marker=None, grid=False):
        """Draw the picture into the cells  area = (x, y, w, h)  of the real screen.  zoom 1: one pixel per column, two per row
        (half blocks);  zoom z>=2: each pixel is z columns by z/2 rows.  (ox, oy) is the top-left pixel shown.
        marker = (px, py) draws a cross on that pixel."""
        ax, ay, aw, ah = area
        w, h, px = self.w, self.h, self.px
        zoom = max(1, int(zoom))
        outside = "#2b2b2b"
        light, dark = "#ffffff", "#c9c9c9"

        def col(x, y):
            if x < 0 or y < 0 or x >= w or y >= h:
                return outside
            v = px[y * w + x]
            if v < 0:
                return light if (((x >> 1) + (y >> 1)) & 1) == 0 else dark
            return hex_of(v)

        if zoom == 1:
            for r in range(ah):
                py = oy + 2 * r
                x = 0
                while x < aw:
                    top, bot = col(ox + x, py), col(ox + x, py + 1)
                    run = 1
                    while x + run < aw and col(ox + x + run, py) == top and col(ox + x + run, py + 1) == bot:
                        run += 1
                    ui.text(ax + x, ay + r, "▀" * run, top, bot)
                    x += run
            if marker:
                mx, my = marker
                sx, sy = mx - ox, (my - oy) // 2
                if 0 <= sx < aw and 0 <= sy < ah:
                    top, bot = col(mx, my - ((my - oy) & 1)), col(mx, my - ((my - oy) & 1) + 1)
                    cc = _contrast(px[my * w + mx] if 0 <= mx < w and 0 <= my < h and px[my * w + mx] >= 0 else 0xFFFFFF)
                    if (my - oy) & 1:
                        ui.text(ax + sx, ay + sy, "▄", cc, top)
                    else:
                        ui.text(ax + sx, ay + sy, "▀", cc, bot)
            return
        pw, ph = zoom, max(1, zoom // 2)
        cols, rows = aw // pw + (1 if aw % pw else 0), ah // ph + (1 if ah % ph else 0)
        for r in range(rows):
            py = oy + r
            x = 0
            while x < cols:
                c = col(ox + x, py)
                run = 1
                while x + run < cols and col(ox + x + run, py) == c:
                    run += 1
                cw = min(run * pw, aw - x * pw)
                ch = min(ph, ah - r * ph)
                if cw > 0 and ch > 0:
                    ui.rect(ax + x * pw, ay + r * ph, cw, ch, c)
                x += run
            if grid and pw >= 4:
                for x in range(cols):
                    gx = x * pw
                    if gx < aw and ay + r * ph < ay + ah:
                        ui.text(ax + gx, ay + r * ph, "│" if False else "|", "#808080", col(ox + x, py))
        if marker:
            mx, my = marker
            sx, sy = (mx - ox) * pw, (my - oy) * ph
            if 0 <= mx - ox < cols and 0 <= my - oy < rows and sx < aw and sy < ah:
                v = px[my * w + mx] if 0 <= mx < w and 0 <= my < h else -1
                bgc = col(mx, my)
                cc = _contrast(v if v >= 0 else 0xFFFFFF)
                ui.text(ax + sx + (pw - 1) // 2, ay + sy + (ph - 1) // 2, "+" if pw < 4 else "┼" if False else "+", cc, bgc)

    # ---- native text format (saved on the virtual disk)
    def to_text(self):
        raw = struct.pack("<%di" % len(self.px), *self.px)
        return "QPAINT1 %d %d\n%s\n" % (self.w, self.h, base64.b64encode(zlib.compress(raw, 6)).decode("ascii"))

    @classmethod
    def from_text(cls, text):
        head, _, body = str(text).strip().partition("\n")
        parts = head.split()
        if len(parts) != 3 or parts[0] != "QPAINT1":
            raise ValueError("this is not a Paint picture")
        w, h = cls._clamp(parts[1]), cls._clamp(parts[2])
        raw = zlib.decompress(base64.b64decode("".join(body.split())))
        if len(raw) != w * h * 4:
            raise ValueError("the picture file is damaged")
        c = cls(w, h)
        c.px = list(struct.unpack("<%di" % (w * h), raw))
        return c

    # ---- pictures made from this canvas
    def rgba_rows(self, size=None, bg=None):
        """Rows of (r, g, b, a) for a w x h picture; with size=N the picture is fitted into an N x N square (box filter
        when shrinking, sharp pixels when enlarging).  bg (an int) fills transparent pixels instead of keeping alpha."""
        if size is None:
            out_w, out_h, ox, oy, scale = self.w, self.h, 0, 0, 1.0
        else:
            scale = size / float(max(self.w, self.h))
            out_w = out_h = int(size)
            ox, oy = (size - self.w * scale) / 2.0, (size - self.h * scale) / 2.0
        rows = []
        for y in range(out_h):
            row = []
            for x in range(out_w):
                if size is None:
                    v = self.px[y * self.w + x]
                    row.append((0, 0, 0, 0) if v < 0 else ((v >> 16) & 255, (v >> 8) & 255, v & 255, 255))
                    continue
                # source rectangle covered by this output pixel
                sx0, sx1 = (x - ox) / scale, (x + 1 - ox) / scale
                sy0, sy1 = (y - oy) / scale, (y + 1 - oy) / scale
                if sx1 <= 0 or sy1 <= 0 or sx0 >= self.w or sy0 >= self.h:
                    row.append((0, 0, 0, 0))
                    continue
                if scale >= 1.0:                                   # enlarging: nearest pixel
                    sx = min(self.w - 1, max(0, int((sx0 + sx1) / 2)))
                    sy = min(self.h - 1, max(0, int((sy0 + sy1) / 2)))
                    v = self.px[sy * self.w + sx]
                    row.append((0, 0, 0, 0) if v < 0 else ((v >> 16) & 255, (v >> 8) & 255, v & 255, 255))
                    continue
                ix0, ix1 = max(0, int(math.floor(sx0))), min(self.w, int(math.ceil(sx1)))
                iy0, iy1 = max(0, int(math.floor(sy0))), min(self.h, int(math.ceil(sy1)))
                tr = tg = tb = ta = 0.0
                tot = 0.0
                for yy in range(iy0, iy1):
                    wy = min(sy1, yy + 1) - max(sy0, yy)
                    for xx in range(ix0, ix1):
                        wt = wy * (min(sx1, xx + 1) - max(sx0, xx))
                        if wt <= 0:
                            continue
                        tot += wt
                        v = self.px[yy * self.w + xx]
                        if v >= 0:
                            ta += wt
                            tr += wt * ((v >> 16) & 255)
                            tg += wt * ((v >> 8) & 255)
                            tb += wt * (v & 255)
                if tot <= 0 or ta <= 0:
                    row.append((0, 0, 0, 0))
                else:
                    row.append((int(tr / ta + 0.5), int(tg / ta + 0.5), int(tb / ta + 0.5), int(255 * ta / tot + 0.5)))
            rows.append(row)
        if bg is not None:
            br, bgc, bb = (bg >> 16) & 255, (bg >> 8) & 255, bg & 255
            for row in rows:
                for i, (r, g, b, a) in enumerate(row):
                    if a < 255:
                        row[i] = ((r * a + br * (255 - a)) // 255, (g * a + bgc * (255 - a)) // 255, (b * a + bb * (255 - a)) // 255, 255)
        return rows


# ------------------------------------------------------------------------------------------ file formats
def _png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def encode_png(rows):
    h, w = len(rows), len(rows[0])
    raw = bytearray()
    for row in rows:
        raw.append(0)
        for r, g, b, a in row:
            raw += bytes((r, g, b, a))
    return (b"\x89PNG\r\n\x1a\n" + _png_chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + _png_chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + _png_chunk(b"IEND", b""))


def encode_bmp(rows):
    """24-bit BMP (no transparency: flatten the rows first)."""
    h, w = len(rows), len(rows[0])
    pad = (4 - (w * 3) % 4) % 4
    body = bytearray()
    for row in reversed(rows):
        for r, g, b, _ in row:
            body += bytes((b, g, r))
        body += b"\0" * pad
    head = struct.pack("<2sIHHI", b"BM", 54 + len(body), 0, 0, 54)
    info = struct.pack("<IiiHHIIiiII", 40, w, h, 1, 24, 0, len(body), 2835, 2835, 0, 0)
    return head + info + bytes(body)


def _ico_bmp_entry(rows):
    n = len(rows)
    px = bytearray()
    mask = bytearray()
    mrow = ((n + 31) // 32) * 4
    for row in reversed(rows):
        bits = bytearray(mrow)
        for x, (r, g, b, a) in enumerate(row):
            px += bytes((b, g, r, a))
            if a < 128:
                bits[x // 8] |= 0x80 >> (x % 8)
        mask += bits
    info = struct.pack("<IiiHHIIiiII", 40, n, n * 2, 1, 32, 0, len(px) + len(mask), 0, 0, 0, 0)
    return info + bytes(px) + bytes(mask)


def encode_ico(canvas, sizes):
    sizes = sorted({int(s) for s in sizes})
    if not sizes or any(s < 1 or s > 256 for s in sizes):
        raise ValueError("icon sizes must be between 1 and 256")
    images = []
    for s in sizes:
        rows = canvas.rgba_rows(s)
        images.append(encode_png(rows) if s >= 256 else _ico_bmp_entry(rows))
    out = bytearray(struct.pack("<HHH", 0, 1, len(images)))
    offset = 6 + 16 * len(images)
    for s, data in zip(sizes, images):
        out += struct.pack("<BBBBHHII", 0 if s >= 256 else s, 0 if s >= 256 else s, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    for data in images:
        out += data
    return bytes(out)


def _fail(msg):
    raise ValueError(msg)


def decode_bmp(data):
    if data[:2] != b"BM" or len(data) < 26:
        _fail("this is not a BMP file")
    off = struct.unpack_from("<I", data, 10)[0]
    hsize = struct.unpack_from("<I", data, 14)[0]
    if hsize == 12:
        w, h, planes, bpp = struct.unpack_from("<HHHH", data, 18)
        comp, ncol, topdown = 0, 0, False
    else:
        w, h, planes, bpp, comp = struct.unpack_from("<iiHHI", data, 18)
        ncol = struct.unpack_from("<I", data, 46)[0] if hsize >= 40 else 0
        topdown = h < 0
        h = abs(h)
    if w < 1 or h < 1 or w > MAX_SIDE or h > MAX_SIDE:
        _fail("the picture is too big (largest %d x %d)" % (MAX_SIDE, MAX_SIDE))
    if comp not in (0, 3) or bpp not in (1, 4, 8, 16, 24, 32):
        _fail("this kind of BMP is not supported (use an uncompressed 1/4/8/24/32-bit BMP)")
    pal = []
    if bpp <= 8:
        n = ncol or (1 << bpp)
        pstart = 14 + hsize
        step = 3 if hsize == 12 else 4
        n = max(0, min(n, (off - pstart) // step))
        for i in range(n):
            b, g, r = data[pstart + i * step], data[pstart + i * step + 1], data[pstart + i * step + 2]
            pal.append((r << 16) | (g << 8) | b)
    masks = None
    if bpp in (16, 32) and comp == 3:
        masks = struct.unpack_from("<III", data, 14 + 40)
    stride = ((w * bpp + 31) // 32) * 4
    c = Canvas(w, h)
    out = c.px
    alphas = []
    for row in range(h):
        y = row if topdown else h - 1 - row
        base = off + row * stride
        for x in range(w):
            if bpp == 24:
                i = base + x * 3
                v = (data[i + 2] << 16) | (data[i + 1] << 8) | data[i]
            elif bpp == 32:
                i = base + x * 4
                v = (data[i + 2] << 16) | (data[i + 1] << 8) | data[i]
                alphas.append((y * w + x, data[i + 3]))
            elif bpp == 16:
                i = base + x * 2
                p = data[i] | (data[i + 1] << 8)
                if masks:
                    chans = []
                    for m in masks:
                        sh = (m & -m).bit_length() - 1 if m else 0
                        mx = (m >> sh) if m else 1
                        chans.append(int(((p & m) >> sh) * 255 / mx) if m else 0)
                    v = (chans[0] << 16) | (chans[1] << 8) | chans[2]
                else:
                    v = (int(((p >> 10) & 31) * 255 / 31) << 16) | (int(((p >> 5) & 31) * 255 / 31) << 8) | int((p & 31) * 255 / 31)
            else:
                per = 8 // bpp
                byte = data[base + x // per]
                shift = 8 - bpp * (x % per + 1)
                idx = (byte >> shift) & ((1 << bpp) - 1)
                v = pal[idx] if idx < len(pal) else 0
            out[y * w + x] = v
    if alphas and any(a for _, a in alphas):          # a 32-bit BMP whose alpha bytes are all 0 is just opaque
        for i, a in alphas:
            if a < 128:
                out[i] = T
    return c


def decode_png(data):
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        _fail("this is not a PNG file")
    pos, idat, plte, trns = 8, b"", b"", b""
    ihdr = None
    while pos + 8 <= len(data):
        n, kind = struct.unpack_from(">I4s", data, pos)
        body = data[pos + 8:pos + 8 + n]
        if kind == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", body)
        elif kind == b"PLTE":
            plte = body
        elif kind == b"tRNS":
            trns = body
        elif kind == b"IDAT":
            idat += body
        elif kind == b"IEND":
            break
        pos += 12 + n
    if not ihdr:
        _fail("the PNG file is damaged")
    w, h, depth, ctype, _, _, interlace = ihdr
    if interlace:
        _fail("interlaced PNG files are not supported")
    if w > MAX_SIDE or h > MAX_SIDE:
        _fail("the picture is too big (largest %d x %d)" % (MAX_SIDE, MAX_SIDE))
    chans = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}.get(ctype)
    if chans is None or depth not in (1, 2, 4, 8, 16) or (ctype in (2, 4, 6) and depth < 8):
        _fail("this kind of PNG is not supported")
    bpp_bits = chans * depth
    stride = (w * bpp_bits + 7) // 8
    bpp = max(1, bpp_bits // 8)
    raw = zlib.decompress(idat)
    rows, prev = [], bytearray(stride)
    p = 0
    for _ in range(h):
        f = raw[p]
        cur = bytearray(raw[p + 1:p + 1 + stride])
        p += 1 + stride
        if f == 1:
            for i in range(bpp, stride):
                cur[i] = (cur[i] + cur[i - bpp]) & 255
        elif f == 2:
            for i in range(stride):
                cur[i] = (cur[i] + prev[i]) & 255
        elif f == 3:
            for i in range(stride):
                left = cur[i - bpp] if i >= bpp else 0
                cur[i] = (cur[i] + ((left + prev[i]) >> 1)) & 255
        elif f == 4:
            for i in range(stride):
                a = cur[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                cur[i] = (cur[i] + pr) & 255
        rows.append(cur)
        prev = cur
    cv = Canvas(w, h)
    step = 2 if depth == 16 else 1
    for y, cur in enumerate(rows):
        for x in range(w):
            if ctype == 3:
                per = 8 // depth
                idx = (cur[x // per] >> (8 - depth * (x % per + 1))) & ((1 << depth) - 1)
                r, g, b = plte[idx * 3], plte[idx * 3 + 1], plte[idx * 3 + 2]
                a = trns[idx] if idx < len(trns) else 255
            elif ctype == 0:
                g = cur[x * step] if depth >= 8 else (((cur[x * depth // 8] >> (8 - depth * (x % (8 // depth) + 1))) & ((1 << depth) - 1)) * 255 // ((1 << depth) - 1))
                r = b = g
                a = 255
            elif ctype == 4:
                r = g = b = cur[x * 2 * step]
                a = cur[x * 2 * step + step]
            elif ctype == 2:
                r, g, b = cur[x * 3 * step], cur[x * 3 * step + step], cur[x * 3 * step + 2 * step]
                a = 255
            else:
                r, g, b, a = cur[x * 4 * step], cur[x * 4 * step + step], cur[x * 4 * step + 2 * step], cur[x * 4 * step + 3 * step]
            cv.px[y * w + x] = T if a < 128 else (r << 16) | (g << 8) | b
    return cv


def load_picture(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:2] == b"BM":
        return decode_bmp(data)
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return decode_png(data)
    raise ValueError("only BMP and PNG pictures can be opened")


def export_picture(canvas, kind, path, sizes=None, bg=0xFFFFFF):
    """Write the picture as a real file.  kind: bmp | ico | png.  BMP has no transparency: it is flattened onto bg."""
    kind = str(kind).lower()
    if kind == "bmp":
        data = encode_bmp(canvas.rgba_rows(None, bg))
    elif kind == "png":
        data = encode_png(canvas.rgba_rows(None))
    elif kind == "ico":
        data = encode_ico(canvas, sizes or [16, 32, 48, 256])
    else:
        raise ValueError("unknown format " + kind)
    folder = os.path.dirname(path)
    if folder:
        os.makedirs(folder, exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    return len(data)
