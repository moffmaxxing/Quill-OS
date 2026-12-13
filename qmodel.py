"""qmodel - .qm3 models for Quill OS: a plain-text 3D format (points, flat-coloured faces, lines, parts, animations)
and a small software renderer that draws them with the same half-block characters as the sprites.

    qm3: 1
    name: cube
    palette: r=red b=blue
    v -1 -1 -1          # a point (x y z); y is up.  Points are numbered 0, 1, 2 ... in the order they are written
    v  1 -1 -1
    ...
    part: top pivot 0 1 0   # optional: faces and lines after this belong to the part "top" (it can move on its own)
    f r 0 1 2 3         # a face: colour character, then three or more point numbers (a polygon)
    e k 0 4             # a line: colour character, then two point numbers
    anim: spin = all ry 0 360 @ 4        # part (or all), axis (rx ry rz), from, to degrees, @ seconds, loop | once | swing

Everything is drawn flat-shaded (a fixed light), nearest face last, so models stay small and low-poly."""
import math
import re
import qsprite

MAX_VERTS = 3000
MAX_FACES = 2500
MAX_EDGES = 2500
MAX_PARTS = 32
MAX_SIDE = 400
AXES = ("rx", "ry", "rz")
MODES = ("solid", "wire", "both")
KEYS = ("qm3", "name", "about", "by", "palette", "part", "anim")
PRIMS = ("cube", "pyramid", "prism", "cylinder", "cone", "sphere", "plane", "diamond", "torus")
DEFAULT_PALETTE = [["a", "#5599FF"], ["b", "#FFAA33"], ["c", "#55CC66"], ["d", "#EE5566"], ["e", "#FFFFFF"], ["f", "#888888"]]


_COMMENT = re.compile(r"(^|\s)#.*$")


def _num(s):
    return float(s)


def _fmt(x):
    x = round(float(x), 4)
    if x == int(x):
        return str(int(x))
    return repr(x)


# ============================================================================================ the model ======
class Model:
    def __init__(self):
        self.name = "model"
        self.about = ""
        self.by = ""
        self.palette = {}                 # char -> '#RRGGBB'
        self.parts = {"main": [0.0, 0.0, 0.0]}
        self.verts = []
        self.faces = []                   # [char, [indices], part]
        self.edges = []                   # [char, a, b, part]
        self.anims = {}                   # name -> {"tracks": [[part, axis, a, b, secs, mode]], "len": secs}
        self.errors = []                  # [(line number, text)]
        self.ok = True
        self._radius = None

    def first_error(self):
        if not self.errors:
            return ""
        n, t = self.errors[0]
        return ("line %d: " % n if n else "") + t

    def radius(self):
        if self._radius is None:
            r = 0.0
            for x, y, z in self.verts:
                r = max(r, math.sqrt(x * x + y * y + z * z))
            self._radius = r if r > 1e-6 else 1.0
        return self._radius

    # ---- animation
    def anim_length(self, name):
        a = self.anims.get(name)
        return int(a["len"] * 1000) if a else 0

    def pose(self, name, ms):
        """{part: [rx, ry, rz]} for the animation at time ms"""
        out = {}
        a = self.anims.get(name)
        if not a:
            return out
        t = max(0.0, float(ms) / 1000.0)
        for part, axis, f, to, secs, mode in a["tracks"]:
            secs = max(0.001, secs)
            if mode == "once":
                u = min(1.0, t / secs)
            elif mode == "swing":
                u = (t / secs) % 2.0
                u = u if u <= 1.0 else 2.0 - u
            else:
                u = (t / secs) % 1.0
            ang = f + (to - f) * u
            names = list(self.parts) if part == "all" else [part]
            for p in names:
                if p in self.parts:
                    cur = out.setdefault(p, [0.0, 0.0, 0.0])
                    cur[AXES.index(axis)] += ang
        return out


def parse(text):
    m = Model()
    cur = "main"
    text = str(text).replace("\r\n", "\n")
    seen_header = False
    palette_line = False

    def err(n, s):
        m.errors.append((n, s))

    for n, raw in enumerate(text.split("\n"), 1):
        line = _COMMENT.sub("", raw).strip()
        if not line:
            continue
        mk = re.match(r"^([a-z0-9]+)\s*:\s*(.*)$", line)
        if mk and mk.group(1) in KEYS:
            key, val = mk.group(1), mk.group(2).strip()
            if key == "qm3":
                seen_header = True
                if val and val != "1":
                    err(n, "this file says qm3: %s - only version 1 is known" % val)
            elif key == "name":
                m.name = val[:60] or "model"
            elif key == "about":
                m.about = val[:200]
            elif key == "by":
                m.by = val[:60]
            elif key == "palette":
                palette_line = True
                for mm in re.finditer(r"(\S)=(\S+)", val):
                    try:
                        c = qsprite.colour(mm.group(2))
                    except ValueError as e:
                        err(n, str(e))
                        continue
                    if c:
                        m.palette[mm.group(1)] = c
            elif key == "part":
                pm = re.match(r"^(\S+)(?:\s+pivot\s+(\S+)\s+(\S+)\s+(\S+))?$", val)
                if not pm:
                    err(n, "part: needs a name, and may have  pivot x y z")
                    continue
                if len(m.parts) >= MAX_PARTS and pm.group(1) not in m.parts:
                    err(n, "too many parts (the most is %d)" % MAX_PARTS)
                    continue
                piv = [0.0, 0.0, 0.0]
                if pm.group(2):
                    try:
                        piv = [_num(pm.group(2)), _num(pm.group(3)), _num(pm.group(4))]
                    except ValueError:
                        err(n, "the pivot must be three numbers")
                        continue
                cur = pm.group(1)
                if cur not in m.parts or pm.group(2):
                    m.parts[cur] = piv
            elif key == "anim":
                am = re.match(r"^([A-Za-z0-9_]+)\s*=\s*(\S+)\s+(rx|ry|rz)\s+(-?[\d.]+)\s+(-?[\d.]+)\s*@\s*([\d.]+)\s*(loop|once|swing)?$", val)
                if not am:
                    err(n, "anim: name = part rx|ry|rz from to @ seconds [loop|once|swing]   (part can be  all)")
                    continue
                try:
                    f, to, secs = float(am.group(4)), float(am.group(5)), float(am.group(6))
                except ValueError:
                    err(n, "the animation numbers are not numbers")
                    continue
                a = m.anims.setdefault(am.group(1), {"tracks": [], "len": 0.0})
                a["tracks"].append([am.group(2), am.group(3), f, to, secs, am.group(7) or "loop"])
                a["len"] = max(a["len"], secs)
            continue
        w = line.split()
        k = w[0]
        if k == "v":
            if len(w) != 4:
                err(n, "a point is  v x y z")
                continue
            try:
                p = [_num(w[1]), _num(w[2]), _num(w[3])]
            except ValueError:
                err(n, "the point's numbers are not numbers")
                continue
            if len(m.verts) >= MAX_VERTS:
                err(n, "too many points (the most is %d)" % MAX_VERTS)
                continue
            if any(abs(c) > 1e6 or c != c for c in p):
                err(n, "that number is too big")
                continue
            m.verts.append(p)
        elif k == "f":
            if len(w) < 5:
                err(n, "a face is  f colour p1 p2 p3 ...  (at least three points)")
                continue
            if len(m.faces) >= MAX_FACES:
                err(n, "too many faces (the most is %d)" % MAX_FACES)
                continue
            try:
                idx = [int(x) for x in w[2:]]
            except ValueError:
                err(n, "the face's point numbers must be whole numbers")
                continue
            m.faces.append([w[1], idx, cur])
        elif k == "e":
            if len(w) != 4:
                err(n, "a line is  e colour p1 p2")
                continue
            if len(m.edges) >= MAX_EDGES:
                err(n, "too many lines (the most is %d)" % MAX_EDGES)
                continue
            try:
                m.edges.append([w[1], int(w[2]), int(w[3]), cur])
            except ValueError:
                err(n, "the line's point numbers must be whole numbers")
        else:
            err(n, "I do not know '%s' (use v, f, e, part:, anim:, palette: ...)" % k[:20])
    if not seen_header and (m.verts or m.faces):
        m.errors.insert(0, (0, "the first line of a model file should be  qm3: 1"))
    # checks that need the whole file
    nv = len(m.verts)
    for i, (ch, idx, part) in enumerate(m.faces):
        if ch not in m.palette:
            m.errors.append((0, "face %d uses colour '%s' which is not in the palette" % (i, ch[:3])))
        for p in idx:
            if p < 0 or p >= nv:
                m.errors.append((0, "face %d uses point %d, but there are only %d points" % (i, p, nv)))
                break
    for i, (ch, a, b, part) in enumerate(m.edges):
        if ch not in m.palette:
            m.errors.append((0, "line %d uses colour '%s' which is not in the palette" % (i, ch[:3])))
        if not (0 <= a < nv and 0 <= b < nv):
            m.errors.append((0, "line %d uses a point that does not exist" % i))
    for an, a in m.anims.items():
        for tr in a["tracks"]:
            if tr[0] != "all" and tr[0] not in m.parts:
                m.errors.append((0, "animation %s uses the part '%s' which does not exist" % (an, tr[0][:20])))
    if not m.verts and not seen_header and not m.errors and text.strip():
        m.errors.append((0, "this does not look like a Quill model (.qm3) file"))
    m.ok = not m.errors
    return m


def serialize(d):
    """the editor's dict -> .qm3 text.  d = {name, about, by, palette [[ch, hex]], parts [[name, [x,y,z]]],
    verts [[x,y,z]], faces [[ch, [i...], part]], edges [[ch, a, b, part]], anims [line]}"""
    L = ["qm3: 1", "name: " + str(d.get("name") or "model")]
    if d.get("about"):
        L.append("about: " + str(d["about"]))
    if d.get("by"):
        L.append("by: " + str(d["by"]))
    pal = d.get("palette") or []
    if pal:
        L.append("palette: " + " ".join("%s=%s" % (p[0], p[1]) for p in pal))
    for v in d.get("verts") or []:
        L.append("v %s %s %s" % (_fmt(v[0]), _fmt(v[1]), _fmt(v[2])))
    parts = d.get("parts") or [["main", [0, 0, 0]]]
    first = True
    for name, piv in parts:
        fs = [f for f in (d.get("faces") or []) if (f[2] if len(f) > 2 else "main") == name]
        es = [e for e in (d.get("edges") or []) if (e[3] if len(e) > 3 else "main") == name]
        if name == "main" and first and not any(abs(c) > 1e-9 for c in piv):
            pass
        elif fs or es or name != "main" or any(abs(c) > 1e-9 for c in piv):
            L.append("part: %s pivot %s %s %s" % (name, _fmt(piv[0]), _fmt(piv[1]), _fmt(piv[2])))
        first = False
        for f in fs:
            L.append("f %s %s" % (f[0], " ".join(str(int(i)) for i in f[1])))
        for e in es:
            L.append("e %s %d %d" % (e[0], int(e[1]), int(e[2])))
    for a in d.get("anims") or []:
        L.append("anim: " + str(a))
    return "\n".join(L) + "\n"


def to_dict(m):
    anims = []
    for name, a in m.anims.items():
        for part, axis, f, to, secs, mode in a["tracks"]:
            anims.append("%s = %s %s %s %s @ %s %s" % (name, part, axis, _fmt(f), _fmt(to), _fmt(secs), mode))
    return {"name": m.name, "about": m.about, "by": m.by, "palette": [[k, v] for k, v in m.palette.items()],
            "parts": [[k, list(v)] for k, v in m.parts.items()], "verts": [list(v) for v in m.verts],
            "faces": [[f[0], list(f[1]), f[2]] for f in m.faces], "edges": [list(e) for e in m.edges], "anims": anims}


def info(m):
    d = to_dict(m)
    d.update({"ok": m.ok, "error": m.first_error(), "errors": [[n, t] for n, t in m.errors],
              "animnames": list(m.anims), "radius": m.radius(), "id": 0})
    return d


def new_model(name="model"):
    d = {"name": name, "about": "", "by": "", "palette": [list(p) for p in DEFAULT_PALETTE], "parts": [["main", [0, 0, 0]]],
         "verts": [], "faces": [], "edges": [], "anims": []}
    return d


# ======================================================================================= shapes to start from ======
def primitive(kind, o=None):
    """a dict {verts, faces} for a ready-made shape, about 2 units across; o = {colour, alt, size, n}"""
    o = o or {}
    kind = str(kind).lower()
    c1 = str(o.get("colour") or "a")[:1]
    c2 = str(o.get("alt") or c1)[:1]
    n = max(3, min(48, int(o.get("n") or 12)))
    V, F = [], []
    if kind == "cube":
        for z in (-1, 1):
            for y in (-1, 1):
                for x in (-1, 1):
                    V.append([x, y, z])
        for q in ((0, 1, 3, 2), (4, 6, 7, 5), (0, 2, 6, 4), (1, 5, 7, 3), (0, 4, 5, 1), (2, 3, 7, 6)):
            F.append([c1, list(q)])
    elif kind == "pyramid":
        V = [[-1, -1, -1], [1, -1, -1], [1, -1, 1], [-1, -1, 1], [0, 1, 0]]
        F = [[c1, [0, 1, 2, 3]], [c2, [0, 1, 4]], [c1, [1, 2, 4]], [c2, [2, 3, 4]], [c1, [3, 0, 4]]]
    elif kind == "diamond":
        V = [[0, 1.2, 0], [1, 0, 0], [0, 0, 1], [-1, 0, 0], [0, 0, -1], [0, -1.2, 0]]
        for i in range(4):
            a, b = 1 + i, 1 + (i + 1) % 4
            F.append([c1 if i % 2 == 0 else c2, [0, a, b]])
            F.append([c2 if i % 2 == 0 else c1, [5, b, a]])
    elif kind == "plane":
        V = [[-1, 0, -1], [1, 0, -1], [1, 0, 1], [-1, 0, 1]]
        F = [[c1, [0, 1, 2, 3]]]
    elif kind in ("prism", "cylinder", "cone"):
        sides = n if kind != "prism" else max(3, min(12, int(o.get("n") or 6)))
        top = kind != "cone"
        for i in range(sides):
            a = 2 * math.pi * i / sides
            V.append([math.cos(a), -1, math.sin(a)])
        if top:
            for i in range(sides):
                a = 2 * math.pi * i / sides
                V.append([math.cos(a), 1, math.sin(a)])
        else:
            V.append([0, 1, 0])
        for i in range(sides):
            j = (i + 1) % sides
            col = c1 if i % 2 == 0 else c2
            if top:
                F.append([col, [i, j, sides + j, sides + i]])
            else:
                F.append([col, [i, j, sides]])
        F.append([c1, list(range(sides - 1, -1, -1))])
        if top:
            F.append([c1, [sides + i for i in range(sides)]])
    elif kind == "sphere":
        rings, segs = max(3, min(16, n // 2 + 1)), max(4, min(32, n))
        V.append([0, 1, 0])
        for r in range(1, rings):
            phi = math.pi * r / rings
            for s in range(segs):
                th = 2 * math.pi * s / segs
                V.append([math.sin(phi) * math.cos(th), math.cos(phi), math.sin(phi) * math.sin(th)])
        V.append([0, -1, 0])
        last = len(V) - 1
        for s in range(segs):
            t = (s + 1) % segs
            F.append([c1 if s % 2 == 0 else c2, [0, 1 + t, 1 + s]])
        for r in range(rings - 2):
            for s in range(segs):
                t = (s + 1) % segs
                a, b = 1 + r * segs + s, 1 + r * segs + t
                F.append([c1 if (r + s) % 2 == 0 else c2, [a, b, b + segs, a + segs]])
        base = 1 + (rings - 2) * segs
        for s in range(segs):
            t = (s + 1) % segs
            F.append([c1 if (rings + s) % 2 == 0 else c2, [base + s, base + t, last]])
    elif kind == "torus":
        big, small = max(5, min(32, n)), max(4, min(16, n // 2 + 2))
        for i in range(big):
            a = 2 * math.pi * i / big
            for j in range(small):
                b = 2 * math.pi * j / small
                r = 1 + 0.4 * math.cos(b)
                V.append([r * math.cos(a), 0.4 * math.sin(b), r * math.sin(a)])
        for i in range(big):
            for j in range(small):
                i2, j2 = (i + 1) % big, (j + 1) % small
                F.append([c1 if (i + j) % 2 == 0 else c2, [i * small + j, i2 * small + j, i2 * small + j2, i * small + j2]])
    else:
        raise ValueError("there is no shape called '%s' (try: %s)" % (kind[:20], ", ".join(PRIMS)))
    size = float(o.get("size") or 1)
    return {"verts": [[p[0] * size, p[1] * size, p[2] * size] for p in V], "faces": F}


def add_primitive(d, kind, o=None):
    """a copy of the editor dict with a ready-made shape added (at o.x o.y o.z, in part o.part)"""
    o = o or {}
    p = primitive(kind, o)
    out = _copy(d)
    ox, oy, oz = float(o.get("x") or 0), float(o.get("y") or 0), float(o.get("z") or 0)
    part = str(o.get("part") or (out["parts"][0][0] if out["parts"] else "main"))
    names = [x[0] for x in out["parts"]]
    if part not in names:
        out["parts"].append([part, [0, 0, 0]])
    base = len(out["verts"])
    if base + len(p["verts"]) > MAX_VERTS or len(out["faces"]) + len(p["faces"]) > MAX_FACES:
        raise ValueError("the model would be too big")
    for v in p["verts"]:
        out["verts"].append([v[0] + ox, v[1] + oy, v[2] + oz])
    have = {c[0] for c in out["palette"]}
    for f in p["faces"]:
        for c in (f[0],):
            if c not in have:
                out["palette"].append([c, "#AAAAAA"])
                have.add(c)
        out["faces"].append([f[0], [i + base for i in f[1]], part])
    return out


def _copy(d):
    return {"name": d.get("name", "model"), "about": d.get("about", ""), "by": d.get("by", ""),
            "palette": [list(p) for p in d.get("palette", [])], "parts": [[p[0], list(p[1])] for p in d.get("parts", [["main", [0, 0, 0]]])],
            "verts": [list(v) for v in d.get("verts", [])], "faces": [[f[0], list(f[1]), f[2] if len(f) > 2 else "main"] for f in d.get("faces", [])],
            "edges": [list(e) for e in d.get("edges", [])], "anims": list(d.get("anims", []))}


def transform(d, op, args):
    """scale k | scale kx ky kz | move dx dy dz | rotate rx|ry|rz degrees | mirror x|y|z | center | snap step"""
    out = _copy(d)
    V = out["verts"]
    op = str(op).lower()
    a = [float(x) for x in args] if op not in ("rotate", "mirror") else args
    if op == "scale":
        if len(a) == 1:
            a = [a[0]] * 3
        if len(a) != 3 or any(abs(x) < 1e-6 for x in a):
            raise ValueError("scale needs one number (or three), and not 0")
        for v in V:
            v[0] *= a[0]
            v[1] *= a[1]
            v[2] *= a[2]
        for p in out["parts"]:
            p[1] = [p[1][0] * a[0], p[1][1] * a[1], p[1][2] * a[2]]
        if (a[0] < 0) != (a[1] < 0) != (a[2] < 0):
            _flip_windings(out)
    elif op == "move":
        if len(a) != 3:
            raise ValueError("move needs three numbers: dx dy dz")
        for v in V:
            v[0] += a[0]
            v[1] += a[1]
            v[2] += a[2]
        for p in out["parts"]:
            p[1] = [p[1][0] + a[0], p[1][1] + a[1], p[1][2] + a[2]]
    elif op == "rotate":
        ax, deg = str(args[0]).lower(), math.radians(float(args[1]))
        if ax not in ("x", "y", "z", "rx", "ry", "rz"):
            raise ValueError("rotate needs x, y or z and an angle in degrees")
        ax = ax[-1]
        for v in V:
            v[0], v[1], v[2] = _rot(v, ax, deg)
        for p in out["parts"]:
            p[1] = list(_rot(p[1], ax, deg))
    elif op == "mirror":
        ax = str(args[0]).lower()[-1:]
        if ax not in ("x", "y", "z"):
            raise ValueError("mirror needs x, y or z")
        i = "xyz".index(ax)
        for v in V:
            v[i] = -v[i]
        for p in out["parts"]:
            p[1][i] = -p[1][i]
        _flip_windings(out)
    elif op == "center":
        if V:
            lo = [min(v[i] for v in V) for i in range(3)]
            hi = [max(v[i] for v in V) for i in range(3)]
            c = [(lo[i] + hi[i]) / 2 for i in range(3)]
            ext = max(hi[i] - lo[i] for i in range(3)) or 1
            k = 2.0 / ext if (a and a[0] > 0) else 1.0
            for v in V:
                for i in range(3):
                    v[i] = (v[i] - c[i]) * k
            for p in out["parts"]:
                p[1] = [(p[1][i] - c[i]) * k for i in range(3)]
    elif op == "snap":
        st = a[0] if a else 0.25
        if st <= 0:
            raise ValueError("snap needs a step above 0")
        for v in V:
            for i in range(3):
                v[i] = round(v[i] / st) * st
    else:
        raise ValueError("unknown change '%s' (scale move rotate mirror center snap)" % str(op)[:20])
    return out


def _flip_windings(d):
    for f in d["faces"]:
        f[1] = list(reversed(f[1]))


def _rot(p, ax, a):
    c, s = math.cos(a), math.sin(a)
    x, y, z = p
    if ax == "x":
        return x, y * c - z * s, y * s + z * c
    if ax == "y":
        return x * c + z * s, y, -x * s + z * c
    return x * c - y * s, x * s + y * c, z


# ======================================================================================= OBJ import ======
OBJ_COLOURS = "abcdef"


def from_obj(text, name="model"):
    """Wavefront .obj text -> an editor dict (points and faces; every object / group gets the next colour)"""
    d = new_model(name)
    V, F = [], []
    grp = 0
    skipped = 0
    for raw in str(text).replace("\r\n", "\n").split("\n"):
        w = raw.strip().split()
        if not w:
            continue
        if w[0] == "v" and len(w) >= 4:
            try:
                V.append([float(w[1]), float(w[2]), float(w[3])])
            except ValueError:
                V.append([0.0, 0.0, 0.0])
        elif w[0] in ("o", "g", "usemtl"):
            grp += 1
        elif w[0] == "f" and len(w) >= 4:
            idx = []
            for tok in w[1:]:
                try:
                    i = int(tok.split("/")[0])
                except ValueError:
                    idx = []
                    break
                idx.append(i - 1 if i > 0 else len(V) + i)
            if len(idx) >= 3 and all(0 <= i < len(V) for i in idx):
                F.append([OBJ_COLOURS[grp % len(OBJ_COLOURS)], idx, "main"])
            else:
                skipped += 1
    if not V or not F:
        raise ValueError("no points and faces found - is this a Wavefront .obj file?")
    if len(V) > MAX_VERTS or len(F) > MAX_FACES:
        raise ValueError("this model is too big (%d points, %d faces; the most is %d and %d). Reduce it first." % (len(V), len(F), MAX_VERTS, MAX_FACES))
    # drop points nothing uses, so the file stays small
    used = sorted({i for f in F for i in f[1]})
    remap = {old: k for k, old in enumerate(used)}
    d["verts"] = [V[i] for i in used]
    d["faces"] = [[f[0], [remap[i] for i in f[1]], "main"] for f in F]
    d = transform(d, "center", [1])
    d["about"] = "imported from an .obj file" + ("  (%d bad face(s) skipped)" % skipped if skipped else "")
    return d


# ========================================================================================== rendering ======
_shade_cache = {}


def _shade(hexc, b):
    key = (hexc, int(b * 24))
    r = _shade_cache.get(key)
    if r is None:
        b = key[1] / 24.0
        c = [int(hexc[i:i + 2], 16) for i in (1, 3, 5)]
        r = "#%02X%02X%02X" % tuple(max(0, min(255, int(v * b + (255 * (b - 1) if b > 1 else 0)))) for v in c)
        if len(_shade_cache) > 4000:
            _shade_cache.clear()
        _shade_cache[key] = r
    return r


def _fill_poly(pix, W, H, pts, col):
    ys = [p[1] for p in pts]
    y0 = max(0, int(math.ceil(min(ys) - 0.5)))
    y1 = min(H - 1, int(math.floor(max(ys) - 0.5)))
    n = len(pts)
    for y in range(y0, y1 + 1):
        fy = y + 0.5
        xs = []
        for i in range(n):
            ax, ay = pts[i]
            bx, by = pts[(i + 1) % n]
            if ay == by:
                continue
            if (ay <= fy < by) or (by <= fy < ay):
                xs.append(ax + (fy - ay) * (bx - ax) / (by - ay))
        if len(xs) < 2:
            continue
        xs.sort()
        row = pix[y]
        for k in range(0, len(xs) - 1, 2):
            a = max(0, int(math.ceil(xs[k] - 0.5)))
            b = min(W - 1, int(math.floor(xs[k + 1] - 0.5)))
            for x in range(a, b + 1):
                row[x] = col


def _line(pix, W, H, x0, y0, x1, y1, col):
    x0, y0, x1, y1 = int(round(x0)), int(round(y0)), int(round(x1)), int(round(y1))
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    if dx > 4000 or -dy > 4000:
        return
    sx = 1 if x0 < x1 else -1
    sy = 1 if y0 < y1 else -1
    err = dx + dy
    for _ in range(dx - dy + 2):
        if 0 <= x0 < W and 0 <= y0 < H:
            pix[y0][x0] = col
        if x0 == x1 and y0 == y1:
            break
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x0 += sx
        if e2 <= dx:
            err += dx
            y0 += sy


def _matrix(rx, ry, rz):
    """rotation matrix: roll (z), then pitch (x), then yaw (y)"""
    ax, ay, az = math.radians(rx), math.radians(ry), math.radians(rz)
    cx, sx, cy, sy, cz, sz = math.cos(ax), math.sin(ax), math.cos(ay), math.sin(ay), math.cos(az), math.sin(az)
    Rz = ((cz, -sz, 0), (sz, cz, 0), (0, 0, 1))
    Rx = ((1, 0, 0), (0, cx, -sx), (0, sx, cx))
    Ry = ((cy, 0, sy), (0, 1, 0), (-sy, 0, cy))

    def mul(A, B):
        return tuple(tuple(sum(A[i][k] * B[k][j] for k in range(3)) for j in range(3)) for i in range(3))
    return mul(Ry, mul(Rx, Rz))


def _apply(M, p):
    return (M[0][0] * p[0] + M[0][1] * p[1] + M[0][2] * p[2],
            M[1][0] * p[0] + M[1][1] * p[1] + M[1][2] * p[2],
            M[2][0] * p[0] + M[2][1] * p[1] + M[2][2] * p[2])


LIGHT = (-0.40, 0.60, -0.70)


def render(m, W, H, rx=20.0, ry=30.0, rz=0.0, scale=1.0, mode="solid", pose=None, shade=True):
    """-> (pixel rows [[colour or None] * W] * H, projected points [[x, y, depth]])  (H counts half-rows: 2 per text row)"""
    W = max(2, min(MAX_SIDE, int(W)))
    H = max(2, min(MAX_SIDE, int(H)))
    pix = [[None] * W for _ in range(H)]
    mode = mode if mode in MODES else "solid"
    R = m.radius()
    dist = R * 4.0
    s = min(W, H) / 2.0 / R * 0.8 * float(scale or 1)
    M = _matrix(rx, ry, rz)
    pose = pose or {}
    Ms = {}
    for p, ang in pose.items():
        Ms[p] = _matrix(ang[0], ang[1], ang[2])
    # a moved point depends on its part, so a point used by two parts is worked out for each
    cache = {}
    cx, cy = W / 2.0, H / 2.0

    def point(i, part):
        key = (i, part)
        r = cache.get(key)
        if r is None:
            p = m.verts[i]
            if part in Ms:
                piv = m.parts.get(part, (0, 0, 0))
                q = _apply(Ms[part], (p[0] - piv[0], p[1] - piv[1], p[2] - piv[2]))
                p = (q[0] + piv[0], q[1] + piv[1], q[2] + piv[2])
            x, y, z = _apply(M, p)
            d = z + dist
            if d < dist * 0.15:
                r = (0.0, 0.0, d, x, y, z, False)
            else:
                f = dist / d * s
                r = (cx + x * f, cy - y * f, d, x, y, z, True)
            cache[key] = r
        return r

    items = []
    if m.ok or m.verts:
        nv = len(m.verts)
        for ch, idx, part in m.faces:
            if len(idx) < 3 or ch not in m.palette or any(not (0 <= i < nv) for i in idx):
                continue
            ps = [point(i, part) for i in idx]
            if not all(p[6] for p in ps):
                continue
            depth = sum(p[2] for p in ps) / len(ps)
            items.append((depth, 0, ch, ps))
        for ch, a, b, part in m.edges:
            if ch not in m.palette or not (0 <= a < nv and 0 <= b < nv):
                continue
            pa, pb = point(a, part), point(b, part)
            if pa[6] and pb[6]:
                items.append(((pa[2] + pb[2]) / 2 - 0.0001, 1, ch, [pa, pb]))
    items.sort(key=lambda it: -it[0])
    for depth, kind, ch, ps in items:
        base = m.palette[ch]
        if kind == 1:
            _line(pix, W, H, ps[0][0], ps[0][1], ps[1][0], ps[1][1], base)
            continue
        b = 1.0
        if shade:
            # the flat face's direction (a polygon's first three points), turned to face the viewer
            a, bb, c = ps[0], ps[1], ps[2]
            ux, uy, uz = bb[3] - a[3], bb[4] - a[4], bb[5] - a[5]
            vx, vy, vz = c[3] - a[3], c[4] - a[4], c[5] - a[5]
            nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
            ln = math.sqrt(nx * nx + ny * ny + nz * nz)
            if ln > 1e-9:
                nx, ny, nz = nx / ln, ny / ln, nz / ln
                if nz > 0:
                    nx, ny, nz = -nx, -ny, -nz
                b = 0.38 + 0.62 * max(0.0, nx * LIGHT[0] + ny * LIGHT[1] + nz * LIGHT[2])
        pts = [(p[0], p[1]) for p in ps]
        if mode in ("solid", "both"):
            _fill_poly(pix, W, H, pts, _shade(base, b))
        if mode == "wire":
            edge = _shade(base, 1.0)
        elif mode == "both":
            edge = _shade(base, max(0.25, b * 0.55))
        else:
            edge = None
        if edge:
            for i in range(len(pts)):
                j = (i + 1) % len(pts)
                _line(pix, W, H, pts[i][0], pts[i][1], pts[j][0], pts[j][1], edge)
    proj = []
    for i in range(len(m.verts)):
        r = point(i, "main") if not Ms else point(i, _part_of_vertex(m, i))
        proj.append([r[0], r[1], r[2]] if r[6] else [-1000.0, -1000.0, r[2]])
    return pix, proj


def _part_of_vertex(m, i):
    for ch, idx, part in m.faces:
        if i in idx:
            return part
    for ch, a, b, part in m.edges:
        if i in (a, b):
            return part
    return "main"


def cells(m, W, Hcells, back, rx=20.0, ry=30.0, rz=0.0, scale=1.0, mode="solid", pose=None, shade=True):
    """-> ([text rows of runs (x, text, fg, bg)], projected points in cell units [col, row, depth])"""
    pix, proj = render(m, W, Hcells * 2, rx, ry, rz, scale, mode, pose, shade)
    rows = qsprite.cells_of(pix, back)
    return rows, [[p[0], p[1] / 2.0, p[2]] for p in proj]


def stats(m):
    return {"verts": len(m.verts), "faces": len(m.faces), "edges": len(m.edges), "parts": len(m.parts), "anims": len(m.anims)}


# ============================================================================== Editor support (.qm3 files) ======
# span classes: 0 comment  1 key word  2 text  3 colour  5 number  7 special word  8 palette character  10 error
def colour_lines(text):
    lines = str(text).replace("\r\n", "\n").split("\n")
    m = parse(text)
    pal = dict(m.palette)
    bad = {n - 1 for n, _ in m.errors if n}
    out = []
    for n, raw in enumerate(lines):
        spans = []
        lead = len(raw) - len(raw.lstrip())
        cm = _COMMENT.search(raw)
        code = raw
        spans_comment = None
        if cm:                                   # a '#' inside a colour (a=#FF0000) is not a comment
            at = cm.start() + len(cm.group(1))
            code = raw[:at]
            spans_comment = [at, len(raw), 0]
        st = code.strip()
        if not st:
            out.append([spans_comment] if spans_comment else [])
            continue
        mk = re.match(r"^(\s*)([a-z0-9]+)(\s*:\s*)(.*)$", code)
        if mk and mk.group(2) in KEYS:
            key, a = mk.group(2), len(mk.group(1))
            spans.append([a, a + len(key), 1])
            vs = a + len(key) + len(mk.group(3))
            val = mk.group(4)
            if key == "palette":
                for mm in re.finditer(r"(\S)=(\S+)", val):
                    spans.append([vs + mm.start(1), vs + mm.end(1), 8])
                    try:
                        c = qsprite.colour(mm.group(2))
                        spans.append([vs + mm.start(2), vs + mm.end(2), 3] + ([qsprite._contrast(c), c] if c else []))
                    except ValueError:
                        spans.append([vs + mm.start(2), vs + mm.end(2), 10])
            elif key == "part":
                mm = re.match(r"^(\S+)(.*)$", val)
                if mm:
                    spans.append([vs, vs + len(mm.group(1)), 8])
                    for t in re.finditer(r"\S+", mm.group(2)):
                        w = t.group(0)
                        spans.append([vs + mm.start(2) + t.start(), vs + mm.start(2) + t.end(), 7 if w == "pivot" else 5])
            elif key == "anim":
                for t in re.finditer(r"\S+", val):
                    w = t.group(0)
                    cls = 2
                    if w in AXES or w in ("loop", "once", "swing", "all", "@"):
                        cls = 7
                    elif re.match(r"^-?[\d.]+$", w):
                        cls = 5
                    elif w == "=":
                        cls = 2
                    elif t.start() == 0 or re.match(r"^[A-Za-z0-9_]+$", w):
                        cls = 8 if t.start() == 0 else 2
                    spans.append([vs + t.start(), vs + t.end(), cls])
            elif val:
                spans.append([vs, len(code.rstrip()), 2])
        else:
            w = st.split()
            k = w[0]
            if k in ("v", "f", "e"):
                spans.append([lead, lead + 1, 1])
                for ti, t in enumerate(list(re.finditer(r"\S+", code))[1:]):
                    tok = t.group(0)
                    if ti == 0 and k in ("f", "e"):
                        c = pal.get(tok)
                        if c and len(tok) == 1:
                            spans.append([t.start(), t.end(), 3, qsprite._contrast(c), c])
                        else:
                            spans.append([t.start(), t.end(), 10])
                    else:
                        spans.append([t.start(), t.end(), 5])
            else:
                spans.append([lead, len(code.rstrip()), 10])
        if n in bad:
            spans = [[lead, len(code.rstrip()), 10]]
        if spans_comment:
            spans.append(spans_comment)
        out.append(spans)
    return out


def check_lines(text):
    """[[line, col, 'error'|'warning', message]] like the song checker"""
    m = parse(text)
    out = []
    for n, t in m.errors:
        out.append([max(0, n - 1), 0, "error", t])
    if m.ok and not m.verts:
        out.append([0, 0, "warning", "this model has no points yet"])
    if m.ok and m.verts and not m.faces and not m.edges:
        out.append([0, 0, "warning", "there are points but no faces or lines, so nothing will be drawn"])
    if m.ok:
        used = set()
        for f in m.faces:
            used.update(f[1])
        for e in m.edges:
            used.update((e[1], e[2]))
        loose = len(m.verts) - len(used)
        if loose > 0 and (m.faces or m.edges):
            out.append([0, 0, "warning", "%d point(s) are not used by any face or line" % loose])
    return out


_KEY_TPL = [
    ("qm3", "file type (first line)", "qm3: 1"),
    ("name", "the model's name", "name: $0"),
    ("palette", "colours:  a=red b=#5599FF", "palette: a=red b=blue"),
    ("part", "a part that can move on its own", "part: ${1:arm} pivot 0 0 0"),
    ("anim", "an animation", "anim: spin = all ry 0 360 @ 4"),
    ("v", "a point  x y z", "v 0 0 0"),
    ("f", "a face  colour p1 p2 p3 ...", "f a 0 1 2"),
    ("e", "a line  colour p1 p2", "e a 0 1"),
]


def complete(lines, cy, cx, limit=8):
    if cy >= len(lines):
        return [0, []]
    line = lines[cy][:cx]
    if line.lstrip().startswith("#"):
        return [0, []]
    m = parse("\n".join(lines))
    mm = re.search(r"(\S*)$", line)
    pre, start = mm.group(1), mm.start(1)
    before = line[:start].strip()
    ma = re.match(r"^\s*anim\s*:\s*[A-Za-z0-9_]+\s*=\s*(\S*)$", line)
    if ma:
        p = ma.group(1)
        names = ["all"] + list(m.parts)
        return [len(line) - len(p), [[n, n] for n in names if n.startswith(p)][:limit]]
    ma = re.match(r"^\s*anim\s*:.*\s(\S*)$", line)
    if ma and re.match(r"^\s*anim\s*:\s*[A-Za-z0-9_]+\s*=\s*\S+\s+(\S*)$", line):
        p = ma.group(1)
        return [len(line) - len(p), [[a, a] for a in AXES if a.startswith(p)]]
    if re.match(r"^\s*anim\s*:.*@\s*[\d.]+\s+(\S*)$", line):
        p = re.search(r"(\S*)$", line).group(1)
        return [len(line) - len(p), [[a, a] for a in ("loop", "once", "swing") if a.startswith(p)]]
    mp = re.match(r"^\s*palette\s*:.*\s(\S)=(\S*)$", line) or re.match(r"^\s*palette\s*:\s(\S)=(\S*)$", line)
    if mp:
        p = mp.group(2)
        import qav
        return [len(line) - len(p), [["%s  %s" % (n, qav.COLOURS[n]), n] for n in qav.COLOURS if n.startswith(p.lower())][:limit]]
    toks = line.split()
    if toks and toks[0] in ("f", "e") and (len(toks) == 1 and line.endswith(" ") or len(toks) == 2 and not line.endswith(" ")):
        p = toks[1] if len(toks) == 2 else ""
        return [len(line) - len(p), [["%s  %s" % (k, v), k] for k, v in m.palette.items() if k.startswith(p)][:limit]]
    if before == "" and pre:
        items = []
        for key, desc, tpl in _KEY_TPL:
            if key.startswith(pre.lower()):
                items.append(["%s  %s" % (key, desc), tpl])
        return [start, items[:limit]]
    return [start, []]


def catalog():
    return [
        ["Start", [["New model (a cube)", "new", "qm3: 1\nname: %{Name|model}\npalette: a=#5599FF b=#FFAA33\nv -1 -1 -1\nv 1 -1 -1\nv 1 1 -1\nv -1 1 -1\nv -1 -1 1\nv 1 -1 1\nv 1 1 1\nv -1 1 1\nf a 0 3 2 1\nf a 4 5 6 7\nf b 0 1 5 4\nf b 2 3 7 6\nf a 0 4 7 3\nf a 1 2 6 5\n$0"]]],
        ["Parts", [["Part", "part", "part: %{Name|arm} pivot %{Pivot|0 0 0}\n$0"]]],
        ["Shapes", [["Point", "v", "v %{x|0} %{y|0} %{z|0}\n$0"],
                    ["Face (triangle)", "f", "f %{Colour|a} %{p1|0} %{p2|1} %{p3|2}\n$0"],
                    ["Line", "e", "e %{Colour|a} %{p1|0} %{p2|1}\n$0"]]],
        ["Animation", [["Spin the whole model", "spin", "anim: %{Name|spin} = all ry 0 360 @ %{Seconds|4}\n$0"],
                       ["Swing a part", "swing", "anim: %{Name|wave} = %{Part|arm} rz %{From|-30} %{To|30} @ %{Seconds|1} swing\n$0"]]],
        ["Palette", [["Add colours", "palette", "palette: %{Entries|a=red b=blue}\n$0"]]],
    ]
