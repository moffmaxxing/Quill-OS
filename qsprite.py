"""qsprite - .qsp sprites for Quill OS: a plain-text picture format with frames and animations.

    qsp: 1
    name: ball
    size: 4x4
    palette: r=red w=white
    frame: a
    .rr.
    rwrr
    rrrr
    .rr.
    anim: spin = a b @ 6

Rows are exactly `size` wide; '.' is see-through (unless the palette says otherwise).  Every pixel is half a
terminal cell tall, so two pixel rows share one text row (drawn with the half-block characters)."""
import math
import re
import qav

MAX_SIDE = 64
MAX_FRAMES = 64
KEYS = ("qsp", "name", "size", "palette", "frame", "anim", "about", "by")
TOP, BOTTOM, FULL = "▀", "▄", "█"
_HEX = re.compile(r"^#[0-9a-fA-F]{6}$")

# vector shapes: drawn on top of a frame's pixel rows, in the order they are written
SHAPES = {"dot": 1, "line": 2, "rect": 2, "box": 2, "circle": 2, "disc": 2, "poly": 3, "fill": 1}


def colour(word):
    """a colour name or #RRGGBB -> '#RRGGBB'; 'none' -> None; anything else -> raises ValueError"""
    w = str(word).strip()
    if w.lower() in ("none", "clear", "transparent"):
        return None
    if _HEX.match(w):
        return w.upper()
    if w.lower() in qav.COLOURS:
        return qav.COLOURS[w.lower()]
    raise ValueError("unknown colour '%s' - use a name (red, navy ...), #RRGGBB or none" % w)


# ---------------------------------------------------------------------------------------------- shapes ------
def _line_pts(x0, y0, x1, y1):
    pts = []
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    sx = 1 if x0 < x1 else -1
    sy = 1 if y0 < y1 else -1
    err = dx + dy
    for _ in range(400):
        pts.append((x0, y0))
        if x0 == x1 and y0 == y1:
            break
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x0 += sx
        if e2 <= dx:
            err += dx
            y0 += sy
    return pts


def _circle_pts(cx, cy, r):
    pts = []
    x, y, d = r, 0, 1 - r
    while x >= y:
        for a, b in ((x, y), (y, x), (-x, y), (-y, x), (x, -y), (y, -x), (-x, -y), (-y, -x)):
            pts.append((cx + a, cy + b))
        y += 1
        if d < 0:
            d += 2 * y + 1
        else:
            x -= 1
            d += 2 * (y - x) + 1
    return pts


def _poly_fill(points):
    pts = []
    ys = [p[1] for p in points]
    for y in range(min(ys), max(ys) + 1):
        xs = []
        n = len(points)
        for i in range(n):
            (x1, y1), (x2, y2) = points[i], points[(i + 1) % n]
            if y1 == y2:
                continue
            fy = y + 0.5
            if min(y1, y2) <= fy < max(y1, y2) or min(y1, y2) < fy <= max(y1, y2):
                xs.append(x1 + (fy - y1) * (x2 - x1) / float(y2 - y1))
        xs.sort()
        for k in range(0, len(xs) - 1, 2):
            for x in range(int(math.ceil(xs[k] - 0.5)), int(math.floor(xs[k + 1] - 0.5)) + 1):
                pts.append((x, y))
    for i in range(len(points)):
        a, b = points[i], points[(i + 1) % len(points)]
        pts.extend(_line_pts(a[0], a[1], b[0], b[1]))
    return pts


def shape_points(kw, nums):
    """the pixels a shape covers: nums is a list of (x, y) pairs, or [(x, y), (r, 0)] for circles"""
    if kw == "dot":
        return [nums[0]]
    if kw == "line":
        return _line_pts(nums[0][0], nums[0][1], nums[1][0], nums[1][1])
    if kw in ("rect", "box"):
        (x0, y0), (x1, y1) = nums[0], nums[1]
        x0, x1, y0, y1 = min(x0, x1), max(x0, x1), min(y0, y1), max(y0, y1)
        if kw == "box":
            return [(x, y) for y in range(y0, y1 + 1) for x in range(x0, x1 + 1)]
        pts = []
        for x in range(x0, x1 + 1):
            pts += [(x, y0), (x, y1)]
        for y in range(y0, y1 + 1):
            pts += [(x0, y), (x1, y)]
        return pts
    if kw in ("circle", "disc"):
        (cx, cy), r = nums[0], nums[1][0]
        if kw == "circle":
            return _circle_pts(cx, cy, r)
        return [(x, y) for y in range(cy - r, cy + r + 1) for x in range(cx - r, cx + r + 1)
                if (x - cx) ** 2 + (y - cy) ** 2 <= r * r + r * 0.8]
    if kw == "poly":
        return _poly_fill(nums)
    return []


def parse_shape(line):
    """'circle r 4,4 3' -> (kw, ch, nums) or raises ValueError with a friendly message"""
    w = line.split()
    kw = w[0]
    if len(w) < 3:
        raise ValueError("%s needs a palette character and its points, for example:  %s" % (kw, SHAPE_HELP[kw]))
    ch, args = w[1], w[2:]
    if len(ch) != 1:
        raise ValueError("after %s comes ONE palette character (like r), then the points" % kw)
    nums = []
    try:
        if kw in ("circle", "disc"):
            if len(args) != 2:
                raise ValueError
            x, y = args[0].split(",")
            nums = [(int(x), int(y)), (int(args[1]), 0)]
            if not 0 <= nums[1][0] <= 64:
                raise ValueError("the radius is 0 - 64")
        else:
            for a in args:
                x, y = a.split(",")
                nums.append((int(x), int(y)))
            need = SHAPES[kw]
            if (kw != "poly" and len(nums) != need) or (kw == "poly" and len(nums) < 3):
                raise ValueError
            if len(nums) > 40:
                raise ValueError("a poly has at most 40 points")
    except ValueError as e:
        if str(e):
            raise
        raise ValueError("%s looks like:  %s" % (kw, SHAPE_HELP[kw]))
    return kw, ch, nums


SHAPE_HELP = {"dot": "dot r 3,3", "line": "line r 0,0 7,7", "rect": "rect r 1,1 6,6   (outline)", "box": "box r 1,1 6,6   (filled)",
              "circle": "circle r 4,4 3   (centre, radius)", "disc": "disc r 4,4 3   (filled)",
              "poly": "poly r 1,1 6,1 3,6   (filled, 3 or more points)", "fill": "fill r 2,2   (floods the area under that pixel)"}


def draw_shape(grid, w, h, kw, ch, nums):
    """paints one shape onto grid (a list of lists of characters)"""
    if kw == "fill":
        x, y = nums[0]
        if not (0 <= x < w and 0 <= y < h):
            return
        target = grid[y][x]
        if target == ch:
            return
        stack = [(x, y)]
        while stack:
            px, py = stack.pop()
            if 0 <= px < w and 0 <= py < h and grid[py][px] == target:
                grid[py][px] = ch
                stack += [(px + 1, py), (px - 1, py), (px, py + 1), (px, py - 1)]
        return
    for x, y in shape_points(kw, nums):
        if 0 <= x < w and 0 <= y < h:
            grid[y][x] = ch


def raster(base, shapes, w, h):
    """base rows + parsed shapes -> the finished rows"""
    grid = [list(r) for r in base]
    for kw, ch, nums in shapes:
        draw_shape(grid, w, h, kw, ch, nums)
    return ["".join(r) for r in grid]


class Sprite:
    def __init__(self):
        self.name = ""
        self.about = ""
        self.by = ""
        self.w = 0
        self.h = 0
        self.palette = {".": None}
        self.frames = {}            # name -> list of finished rows (strings): pixel rows with the shapes drawn on top
        self.base = {}              # name -> the pixel rows as written
        self.shapes = {}            # name -> the shape lines as written
        self.order = []             # frame names in file order
        self.anims = {}             # name -> {"frames": [...], "fps": n, "once": bool}
        self.errors = []            # (line, message)

    @property
    def ok(self):
        return not self.errors

    def first_error(self):
        return "line %d: %s" % self.errors[0] if self.errors else ""

    # ---- pixels ---------------------------------------------------------------------------------------------
    def frame_names(self):
        return list(self.order)

    def pixels(self, frame=None, flip=False, vflip=False, scale=1):
        """rows of '#RRGGBB' or None for the named frame (or the first), optionally mirrored and enlarged"""
        if not self.order:
            return []
        name = frame if frame in self.frames else self.order[0]
        rows = [[self.palette.get(c) for c in r] for r in self.frames[name]]
        if flip:
            rows = [r[::-1] for r in rows]
        if vflip:
            rows = rows[::-1]
        s = max(1, min(4, int(scale or 1)))
        if s > 1:
            rows = [[p for p in r for _ in range(s)] for r in rows for _ in range(s)]
        return rows

    def anim_frame(self, anim, ms):
        """the frame name an animation shows after `ms` milliseconds"""
        a = self.anims.get(anim)
        if not a or not a["frames"]:
            return self.order[0] if self.order else ""
        n = int(max(0, ms) * a["fps"] / 1000.0)
        fr = a["frames"]
        return fr[min(n, len(fr) - 1)] if a["once"] else fr[n % len(fr)]

    def anim_length(self, anim):
        a = self.anims.get(anim)
        return int(len(a["frames"]) * 1000.0 / a["fps"]) if a else 0

    # ---- drawing: rows of runs (x, text, fg, bg) ------------------------------------------------------------
    def cells(self, frame=None, back="#000000", flip=False, vflip=False, scale=1):
        return cells_of(self.pixels(frame, flip, vflip, scale), back)

    def hit(self, frame, x, y, other, oframe, ox, oy):
        """True when an opaque pixel of this sprite (drawn with its top-left at x, y) overlaps one of `other`"""
        a, b = self.pixels(frame), other.pixels(oframe)
        x, y, ox, oy = int(x), int(y), int(ox), int(oy)
        for j, row in enumerate(a):
            for i, p in enumerate(row):
                if p is None:
                    continue
                bi, bj = x + i - ox, y + j - oy
                if 0 <= bj < len(b) and 0 <= bi < len(b[bj]) and b[bj][bi] is not None:
                    return True
        return False

    def to_text(self):
        return serialize(self)


def cells_of(pix, back):
    """pixel rows -> text rows.  Two pixel rows make one text row; see-through pixels show `back`."""
    out = []
    for y in range(0, len(pix), 2):
        top = pix[y]
        bot = pix[y + 1] if y + 1 < len(pix) else [None] * len(top)
        runs, cur = [], None
        for x in range(len(top)):
            t, b = top[x], bot[x]
            if t is None and b is None:
                cell = None
            elif t is None:
                cell = (BOTTOM, b, back)
            elif b is None:
                cell = (TOP, t, back)
            elif t == b:
                cell = (FULL, t, t)
            else:
                cell = (TOP, t, b)
            if cell is None:
                cur = None
                continue
            if cur and cur[0] + len(cur[1]) == x and cur[2] == cell[1] and cur[3] == cell[2]:
                cur[1] += cell[0]
            else:
                cur = [x, cell[0], cell[1], cell[2]]
                runs.append(cur)
        out.append([tuple(r) for r in runs])
    return out


# ---------------------------------------------------------------------------------------------- parsing ------
def parse(text):
    sp = Sprite()
    lines = str(text).replace("\r\n", "\n").split("\n")
    err = lambda n, m: sp.errors.append((n + 1, m))
    i = 0
    seen_head = False
    anims = []
    while i < len(lines):
        raw = lines[i]
        s = raw.strip()
        if not s or s.startswith("#"):
            i += 1
            continue
        m = re.match(r"^([a-z]+)\s*:\s*(.*)$", s)
        if not m or m.group(1) not in KEYS:
            err(i, "I do not understand this line (expected one of: %s)" % ", ".join(KEYS))
            i += 1
            continue
        key, val = m.group(1), m.group(2).strip()
        seen_head = True
        if key == "qsp":
            if val != "1":
                err(i, "this is format 1 - write  qsp: 1")
        elif key in ("name", "about", "by"):
            setattr(sp, key, val)
        elif key == "size":
            mm = re.match(r"^(\d+)\s*[x*]\s*(\d+)$", val)
            if not mm:
                err(i, "size looks like  size: 8x8")
            else:
                sp.w, sp.h = int(mm.group(1)), int(mm.group(2))
                if not (1 <= sp.w <= MAX_SIDE and 1 <= sp.h <= MAX_SIDE):
                    err(i, "size must be between 1x1 and %dx%d" % (MAX_SIDE, MAX_SIDE))
                    sp.w = sp.h = 0
        elif key == "palette":
            for word in val.replace(",", " ").split():
                mm = re.match(r"^(.)=(.+)$", word)
                if not mm or mm.group(1) in "#:" :
                    err(i, "palette entries look like  r=red  or  k=#202020  (the key is one character, not # or :)")
                    continue
                try:
                    sp.palette[mm.group(1)] = colour(mm.group(2))
                except ValueError as e:
                    err(i, str(e))
        elif key == "frame":
            if not sp.w or not sp.h:
                err(i, "write  size: WxH  before the first frame")
                i += 1
                continue
            vector = False
            if val.endswith(" vector") or val == "vector":
                vector = True
                val = val[:-6].strip()
            name = val or "frame%d" % (len(sp.order) + 1)
            if name in sp.frames:
                err(i, "there is already a frame called " + name)
            if len(sp.order) >= MAX_FRAMES:
                err(i, "at most %d frames" % MAX_FRAMES)
            rows = []
            if vector:
                rows = ["." * sp.w for _ in range(sp.h)]
            else:
                for k in range(sp.h):
                    j = i + 1 + k
                    if j >= len(lines):
                        err(i, "frame '%s' needs %d rows but the file ends" % (name, sp.h))
                        break
                    r = lines[j].rstrip("\r")
                    r = r.strip() if len(r.strip()) == sp.w else r.rstrip()
                    if len(r) != sp.w:
                        err(j, "this row is %d wide - the size says %d" % (len(r), sp.w))
                        r = (r + "." * sp.w)[:sp.w]
                    for c in set(r):
                        if c not in sp.palette:
                            err(j, "'%s' is not in the palette" % c)
                            break
                    rows.append(r)
                i += sp.h
            # shape lines that follow the rows
            parsed, shape_lines = [], []
            while True:
                j = i + 1
                while j < len(lines) and (not lines[j].strip() or lines[j].strip().startswith("#")):
                    j += 1
                if j >= len(lines) or lines[j].split()[:1] == [] or lines[j].split()[0] not in SHAPES:
                    break
                try:
                    kw, ch, nums = parse_shape(lines[j].strip())
                    if ch not in sp.palette:
                        raise ValueError("'%s' is not in the palette" % ch)
                    parsed.append((kw, ch, nums))
                    shape_lines.append(lines[j].strip())
                except ValueError as e:
                    err(j, str(e))
                i = j
            if name not in sp.frames:
                sp.base[name] = rows
                sp.shapes[name] = shape_lines
                sp.frames[name] = raster(rows, parsed, sp.w, sp.h) if parsed else rows
                sp.order.append(name)
        elif key == "anim":
            anims.append((i, val))
        i += 1
    for n, val in anims:
        mm = re.match(r"^([A-Za-z0-9_]+)\s*=\s*(.*?)\s*(?:@\s*(\d+(?:\.\d+)?))?\s*(once)?$", val)
        if not mm:
            err(n, "an animation looks like  anim: walk = a b c @ 8   (frames, then @ frames-per-second)")
            continue
        names = mm.group(2).split()
        for f in names:
            if f not in sp.frames:
                err(n, "this animation uses a frame that does not exist: " + f)
        fps = float(mm.group(3) or 6)
        if not 0.2 <= fps <= 60:
            err(n, "frames per second must be 0.2 - 60")
            fps = 6
        sp.anims[mm.group(1)] = {"frames": [f for f in names if f in sp.frames], "fps": fps, "once": bool(mm.group(4))}
    if not seen_head:
        err(0, "this is not a sprite file (it should start with  qsp: 1)")
    elif not sp.order and not sp.errors:
        err(0, "the sprite has no frames - add  frame: name  and its rows")
    return sp


def serialize(sp):
    L = ["qsp: 1"]
    if sp.name:
        L.append("name: " + sp.name)
    if sp.by:
        L.append("by: " + sp.by)
    if sp.about:
        L.append("about: " + sp.about)
    L.append("size: %dx%d" % (sp.w, sp.h))
    ent = []
    for k, v in sp.palette.items():
        if k != ".":
            ent.append("%s=%s" % (k, v if v else "none"))
    if ent:
        L.append("palette: " + " ".join(ent))
    for n in sp.order:
        base = sp.base.get(n, sp.frames[n])
        shapes = sp.shapes.get(n, [])
        if shapes and all(set(r) <= {"."} for r in base):
            L.append("frame: %s vector" % n)
        else:
            L.append("frame: " + n)
            L.extend(base)
        L.extend(shapes)
    for n, a in sp.anims.items():
        L.append("anim: %s = %s @ %g%s" % (n, " ".join(a["frames"]), a["fps"], " once" if a["once"] else ""))
    return "\n".join(L) + "\n"


def new_sprite(w, h, name="sprite"):
    sp = Sprite()
    sp.name, sp.w, sp.h = name, int(w), int(h)
    sp.frames["a"] = ["." * sp.w] * sp.h
    sp.base["a"] = list(sp.frames["a"])
    sp.shapes["a"] = []
    sp.order = ["a"]
    return sp


def info(sp):
    return {"ok": sp.ok, "error": sp.first_error(), "name": sp.name, "about": sp.about, "by": sp.by, "w": sp.w, "h": sp.h,
            "frames": sp.frame_names(), "anims": {k: {"frames": v["frames"], "fps": v["fps"], "once": v["once"]} for k, v in sp.anims.items()},
            "palette": {k: v for k, v in sp.palette.items()}, "rows": {n: list(r) for n, r in sp.frames.items()},
            "base": {n: list(r) for n, r in sp.base.items()}, "shapes": {n: list(r) for n, r in sp.shapes.items()}}


# ============================================================================ Editor support: colours, checker, Auto Complete
# span classes (the Editor maps them to theme colours, like .qav): 0 comment  1 key word  2 text  3 colour value
# 4 see-through pixel  5 number  7 shape word  8 palette character  10 error.  A span may carry two extra
# items [fg, bg] - pixel rows are shown as little colour blocks.
def _contrast(hexcol):
    r, g, b = int(hexcol[1:3], 16), int(hexcol[3:5], 16), int(hexcol[5:7], 16)
    return "#000000" if (r * 299 + g * 587 + b * 114) / 1000 > 140 else "#FFFFFF"


def colour_lines(text):
    lines = str(text).replace("\r\n", "\n").split("\n")
    sp = parse(text)
    pal = dict(sp.palette)
    bad_rows = {n - 1 for n, _ in sp.errors}
    out = []
    rows_left = 0
    w = h = 0
    for n, raw in enumerate(lines):
        spans = []
        st = raw.strip()
        lead = len(raw) - len(raw.lstrip())
        if rows_left > 0:
            rows_left -= 1
            for k, ch in enumerate(raw):
                if ch == ".":
                    spans.append([k, k + 1, 4])
                elif ch in pal and pal[ch]:
                    spans.append([k, k + 1, 3, _contrast(pal[ch]), pal[ch]])
                elif ch != " ":
                    spans.append([k, k + 1, 10])
            out.append(spans)
            continue
        if not st:
            out.append(spans)
            continue
        if st.startswith("#"):
            out.append([[lead, len(raw), 0]])
            continue
        m = re.match(r"^(\s*)([a-z]+)(\s*:\s*)(.*)$", raw)
        if m and m.group(2) in KEYS:
            key = m.group(2)
            a = len(m.group(1))
            b = a + len(key)
            spans.append([a, b, 1])
            vstart = b + len(m.group(3))
            val = m.group(4)
            if key == "size":
                for mm in re.finditer(r"\d+", val):
                    spans.append([vstart + mm.start(), vstart + mm.end(), 5])
                mm = re.match(r"^(\d+)\s*[x*]\s*(\d+)$", val.strip())
                if mm:
                    w, h = int(mm.group(1)), int(mm.group(2))
            elif key == "palette":
                for mm in re.finditer(r"(\S)=(\S+)", val):
                    spans.append([vstart + mm.start(1), vstart + mm.end(1), 8])
                    try:
                        c = colour(mm.group(2))
                        spans.append([vstart + mm.start(2), vstart + mm.end(2), 3] + ([_contrast(c), c] if c else []))
                    except ValueError:
                        spans.append([vstart + mm.start(2), vstart + mm.end(2), 10])
            elif key == "anim":
                mm = re.match(r"^([A-Za-z0-9_]+)(\s*=\s*)(.*?)(\s*@\s*)?(\d+(?:\.\d+)?)?\s*(once)?$", val)
                if mm:
                    spans.append([vstart + mm.start(1), vstart + mm.end(1), 8])
                    if mm.group(5):
                        spans.append([vstart + mm.start(5), vstart + mm.end(5), 5])
                    if mm.group(6):
                        spans.append([vstart + mm.start(6), vstart + mm.end(6), 7])
                else:
                    spans.append([vstart, len(raw), 2])
            elif key == "frame":
                v = val.strip()
                if v.endswith("vector") and (v == "vector" or v[-7] == " "):
                    pos = raw.rindex("vector")
                    spans.append([pos, pos + 6, 7])
                    if pos > vstart:
                        spans.append([vstart, pos, 2])
                elif val:
                    spans.append([vstart, len(raw), 2])
                if not (v.endswith("vector") and (v == "vector" or v[-7] == " ")) and w and h:
                    rows_left = h
            elif val:
                spans.append([vstart, len(raw), 2])
            out.append(spans)
            continue
        w0 = st.split()[0]
        if w0 in SHAPES:
            a = lead
            spans.append([a, a + len(w0), 7])
            rest = raw[a + len(w0):]
            pos = a + len(w0)
            for k, mm in enumerate(re.finditer(r"\S+", rest)):
                tok, s0 = mm.group(0), pos + mm.start()
                if k == 0:
                    spans.append([s0, s0 + len(tok), 8])
                else:
                    spans.append([s0, s0 + len(tok), 5])
            out.append(spans)
            continue
        out.append([[lead, len(raw), 10]])
    return out


def check_lines(text):
    """every problem: [[line (0-based), col, 'error', message], ...]"""
    sp = parse(text)
    return [[n - 1, 0, "error", m] for n, m in sp.errors]


_KEY_TPL = [("qsp", "the format number (always 1)", "qsp: 1$0"), ("name", "the name of the sprite", "name: $0"),
            ("by", "who made it", "by: $0"), ("about", "a short description", "about: $0"),
            ("size", "width x height in pixels (1-64)", "size: 8x8$0"),
            ("palette", "the colours: r=red k=#202020", "palette: r=red $0"),
            ("frame", "a picture (then its rows)", "frame: $0"), ("anim", "an animation of frames", "anim: $0 = a b @ 6")]
_SHAPE_ARGS = {"dot": "3,3", "line": "0,0 7,7", "rect": "1,1 6,6", "box": "1,1 6,6", "circle": "4,4 3", "disc": "4,4 3",
               "poly": "1,1 6,1 3,6", "fill": "2,2"}
_SHAPE_DESC = {"dot": "one pixel", "line": "a straight line", "rect": "a rectangle outline", "box": "a filled rectangle",
               "circle": "a circle outline (centre, radius)", "disc": "a filled circle", "poly": "a filled polygon (3+ points)",
               "fill": "flood-fills the area under a pixel"}


def _palette_of(lines):
    pal = {}
    for t in lines:
        m = re.match(r"^\s*palette\s*:\s*(.*)$", t)
        if m:
            for mm in re.finditer(r"(\S)=(\S+)", m.group(1)):
                pal[mm.group(1)] = mm.group(2)
    return pal


def complete(lines, cy, cx, limit=8):
    """Auto Complete -> [start_col, [[label, template], ...]]"""
    if cy >= len(lines):
        return [0, []]
    line = lines[cy][:cx]
    if line.lstrip().startswith("#"):
        return [0, []]
    sp = parse("\n".join(lines))
    # pixel rows get no suggestions
    rows_left = 0
    for n, t in enumerate(lines[:cy + 1]):
        if rows_left > 0:
            rows_left -= 1
            if n == cy:
                return [0, []]
            continue
        m = re.match(r"^\s*frame\s*:\s*(.*)$", t)
        if m and sp.h and not m.group(1).strip().endswith("vector"):
            rows_left = sp.h
    m = re.search(r"(\S*)$", line)
    pre, start = m.group(1), m.start(1)
    before = line[:start].strip()
    # values after  size:  frame:
    mk = re.match(r"^\s*size\s*:\s*(\S*)$", line)
    if mk:
        p = mk.group(1)
        sizes = ["8x8", "16x16", "32x32", "8x12", "16x24", "24x24", "64x64"]
        return [len(line) - len(p), [[x, x] for x in sizes if x.startswith(p)][:limit]]
    mf = re.match(r"^\s*frame\s*:\s*\S+\s+(\S*)$", line)
    if mf:
        p = mf.group(1)
        return [len(line) - len(p), [["vector  (no rows - draw it with shapes)", "vector"]] if "vector".startswith(p) else []]
    # palette entries:  r=   ->  colour names
    mp = re.match(r"^\s*palette\s*:.*\s(\S)=(\S*)$", line) or re.match(r"^\s*palette\s*:\s(\S)=(\S*)$", line)
    if mp:
        p = mp.group(2)
        names = list(qav.COLOURS) + ["none"]
        return [len(line) - len(p), [["%s  %s" % (n, qav.COLOURS.get(n, "see-through")), n] for n in names if n.startswith(p.lower())][:limit]]
    # animation frames
    ma = re.match(r"^\s*anim\s*:\s*[A-Za-z0-9_]+\s*=(.*?)(\S*)$", line)
    if ma:
        p = ma.group(2)
        items = [[n, n] for n in sp.order if n.startswith(p)]
        if not p:
            items += [["@ 6  (frames per second)", "@ 6"], ["once  (stop on the last frame)", "once"]]
        return [len(line) - len(p), items[:limit]]
    # a shape's palette character
    toks = line.split()
    if toks and toks[0] in SHAPES and (len(toks) == 1 and line.endswith(" ") or len(toks) == 2 and not line.endswith(" ")):
        p = toks[1] if len(toks) == 2 else ""
        pal = _palette_of(lines)
        items = [["%s  %s" % (k, v), k] for k, v in pal.items() if k.startswith(p)]
        if "." .startswith(p):
            items.append([".  see-through (erases)", "."])
        return [len(line) - len(p), items[:limit]]
    if before == "" and pre:
        items = []
        for key, desc, tpl in _KEY_TPL:
            if key.startswith(pre.lower()):
                items.append(["%s:  %s" % (key, desc), tpl])
        for kw in SHAPES:
            if kw.startswith(pre.lower()):
                items.append(["%s  %s" % (kw, _SHAPE_DESC[kw]), "%s $0 %s" % (kw, _SHAPE_ARGS[kw])])
        return [start, items[:limit]]
    return [start, []]


def catalog():
    """[[category, [[title, trigger, template], ...]], ...] for the Insert tool (ALT I)"""
    blank = "\\n".join(["........"] * 8)
    return [
        ["Start", [["New 8x8 sprite", "new", "qsp: 1\nname: %{Name|sprite}\nsize: 8x8\npalette: r=red b=blue k=#202020\nframe: a\n" + blank.replace("\\n", "\n") + "\n$0"]]],
        ["Frames", [["Blank 8x8 frame", "frame", "frame: %{Frame name|b}\n" + blank.replace("\\n", "\n") + "\n$0"],
                    ["Shapes-only frame", "vector", "frame: %{Frame name|b} vector\n$0"]]],
        ["Shapes", [[k + " - " + _SHAPE_DESC[k], k, "%s %%{Colour char|r} %s\n$0" % (k, _SHAPE_ARGS[k])] for k in SHAPES]],
        ["Animation", [["Animation", "anim", "anim: %{Name|walk} = %{Frames|a b} @ %{Speed|6}\n$0"],
                       ["Animation that stops", "once", "anim: %{Name|boom} = %{Frames|a b c} @ %{Speed|10} once\n$0"]]],
        ["Palette", [["Add colours", "palette", "palette: %{Entries|r=red b=blue k=#202020}\n$0"]]],
    ]
