"""Quill OS 2D physics: rigid bodies (circles and convex polygons), joints, a text scene format (.qph) and a renderer.

Units are metres and seconds, y points UP, angles in a scene are in degrees.

A scene is a dict (what the Physics Lab edits and what the text file holds):
    {"name", "about", "by", "gravity": [gx, gy], "view": [cx, cy, width] or None, "palette": {"a": "#E05A5A", ...},
     "bodies": [{"name", "kind": "circle|box|poly", "r", "w", "h", "pts": [[x, y], ...], "x", "y", "angle",
                 "vx", "vy", "spin", "static", "density", "friction", "bounce", "colour"}],
     "joints": [{"kind": "hinge|rod|rope|spring", "a", "b" ("world" allowed), "la": [x, y], "lb": [x, y],
                 "length", "k", "damp"}]}
la / lb are the joint's anchor points in each body's own frame (for "world" they are world positions).
"""
import math
import re

import qmodel

MAX_BODIES = 300
MAX_JOINTS = 200
MAX_VERTS = 12
MAX_TEXT = 400000
SUB = 1.0 / 120.0               # one physics step
MAX_SUB = 12                    # most steps for one call (so a slow frame never snowballs)
ITER = 14                       # solver passes per step
BETA = 0.2                      # how hard overlaps are pushed apart
SLOP = 0.005
RESTING = 1.0                   # bounces slower than this (m/s) are not bounces

DEFAULT_PALETTE = {"a": "#E05A5A", "b": "#E8A23C", "c": "#E8D84A", "d": "#5AC05A", "e": "#4A9AE0", "f": "#8A8A99",
                   "g": "#B060D0", "h": "#E080B0"}
KINDS = ("circle", "box", "poly")
JOINTS = ("hinge", "rod", "rope", "spring")
_NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
_HEX = re.compile(r"^#[0-9A-Fa-f]{6}$")


def _num(s):
    try:
        v = float(s)
    except (TypeError, ValueError):
        raise ValueError("%r is not a number" % (s,))
    if v != v or v in (float("inf"), float("-inf")) or abs(v) > 1e6:
        raise ValueError("%r is not a usable number" % (s,))
    return v


def _fmt(x):
    x = round(float(x), 4)
    if x == int(x):
        return str(int(x))
    return ("%.4f" % x).rstrip("0").rstrip(".")


# ============================================================================== scenes ======
def new_scene(name="scene"):
    return {"name": str(name), "about": "", "by": "", "gravity": [0.0, -9.8], "view": None,
            "palette": dict(DEFAULT_PALETTE), "bodies": [], "joints": []}


def new_body(kind, o=None):
    """A body with sensible defaults. o may set name, x, y, r, w, h, angle, colour, static ..."""
    o = dict(o or {})
    if kind not in KINDS:
        raise ValueError("a body is a circle, a box or a poly")
    b = {"name": str(o.get("name", kind)), "kind": kind, "r": 0.5, "w": 1.0, "h": 1.0,
         "pts": [[-0.5, -0.5], [0.5, -0.5], [0.0, 0.6]], "x": 0.0, "y": 0.0, "angle": 0.0, "vx": 0.0, "vy": 0.0,
         "spin": 0.0, "static": False, "density": 1.0, "friction": 0.4, "bounce": 0.3, "colour": "a"}
    for k in b:
        if k in o and k != "name":
            b[k] = o[k]
    if kind == "poly" and "pts" in o:
        b["pts"] = [[float(p[0]), float(p[1])] for p in o["pts"]]
    return b


def unique_name(scene, base):
    base = re.sub(r"[^A-Za-z0-9_]", "", str(base)) or "body"
    if not (base[0].isalpha() or base[0] == "_"):
        base = "b" + base
    names = {b["name"] for b in scene["bodies"]} | {"world"}
    if base not in names:
        return base
    i = 2
    while "%s%d" % (base, i) in names:
        i += 1
    return "%s%d" % (base, i)


def _rot(x, y, a):
    c, s = math.cos(a), math.sin(a)
    return x * c - y * s, x * s + y * c


def body_by_name(scene, name):
    for b in scene["bodies"]:
        if b["name"] == name:
            return b
    return None


def colour_of(scene, c):
    c = str(c)
    pal = scene.get("palette") or DEFAULT_PALETTE
    if c in pal:
        return pal[c]
    if _HEX.match(c):
        return c.upper()
    return "#C0C0C0"


def _hull(pts):
    """convex hull (counter-clockwise), duplicates removed"""
    p = sorted(set((round(float(x), 6), round(float(y), 6)) for x, y in pts))
    if len(p) < 3:
        return p

    def cross(o, a, b):
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])
    lo = []
    for q in p:
        while len(lo) >= 2 and cross(lo[-2], lo[-1], q) <= 1e-12:
            lo.pop()
        lo.append(q)
    up = []
    for q in reversed(p):
        while len(up) >= 2 and cross(up[-2], up[-1], q) <= 1e-12:
            up.pop()
        up.append(q)
    return lo[:-1] + up[:-1]


def shape_points(b):
    """the polygon of a box / poly body in its own frame (counter-clockwise), or None for a circle"""
    if b["kind"] == "circle":
        return None
    if b["kind"] == "box":
        w, h = b["w"] / 2.0, b["h"] / 2.0
        return [(-w, -h), (w, -h), (w, h), (-w, h)]
    return _hull(b["pts"])[:MAX_VERTS]


def check_scene(scene):
    """-> list of (line, text) problems; empty when the scene can be built"""
    errs = []
    if len(scene["bodies"]) > MAX_BODIES:
        errs.append((0, "a scene can have at most %d bodies" % MAX_BODIES))
    if len(scene["joints"]) > MAX_JOINTS:
        errs.append((0, "a scene can have at most %d joints" % MAX_JOINTS))
    seen = set()
    for b in scene["bodies"]:
        n = b["name"]
        if not _NAME.match(n) or n == "world":
            errs.append((b.get("line", 0), "'%s' is not a good body name (letters, digits and _ , not 'world')" % n))
        if n in seen:
            errs.append((b.get("line", 0), "two bodies are called '%s'" % n))
        seen.add(n)
        if b["kind"] == "circle" and not 0.02 <= b["r"] <= 1000:
            errs.append((b.get("line", 0), "%s: the radius must be 0.02 or more" % n))
        if b["kind"] == "box" and (b["w"] < 0.04 or b["h"] < 0.04):
            errs.append((b.get("line", 0), "%s: a box must be at least 0.04 wide and high" % n))
        if b["kind"] == "poly":
            if len(_hull(b["pts"])) < 3:
                errs.append((b.get("line", 0), "%s: a poly needs at least 3 points that are not in a line" % n))
        if b["density"] <= 0 and not b["static"]:
            errs.append((b.get("line", 0), "%s: density must be above 0" % n))
        if b["friction"] < 0 or b["bounce"] < 0 or b["bounce"] > 1.5:
            errs.append((b.get("line", 0), "%s: friction is 0 or more, bounce 0 to 1.5" % n))
    for j in scene["joints"]:
        if j["kind"] not in JOINTS:
            errs.append((j.get("line", 0), "a joint is a hinge, rod, rope or spring"))
        for end in ("a", "b"):
            if j[end] != "world" and j[end] not in seen:
                errs.append((j.get("line", 0), "the joint uses '%s', which is not a body" % j[end]))
        if j["a"] == j["b"]:
            errs.append((j.get("line", 0), "a joint needs two different bodies"))
    return errs


# ============================================================================== text format ======
def parse(text):
    """.qph text -> {"ok", "errors": [(line, msg)], "scene"}"""
    sc = new_scene("scene")
    errs = []
    text = str(text)[:MAX_TEXT].replace("\r\n", "\n")
    seen_head = False
    pending = []
    for n, raw in enumerate(text.split("\n"), 1):
        line = re.sub(r"(^|\s)#.*$", "", raw).strip()
        if not line:
            continue
        try:
            if line.startswith("body ") or line.startswith("body\t"):
                sc["bodies"].append(_parse_body(line[5:], n))
                continue
            if ":" not in line:
                raise ValueError("I don't understand this line")
            key, _, val = line.partition(":")
            key = key.strip().lower()
            val = val.strip()
            if key == "qph":
                seen_head = True
                if val != "1":
                    raise ValueError("this is qph version %s - only version 1 is known" % val)
            elif key in ("name", "about", "by"):
                sc[key] = val[:200]
            elif key == "gravity":
                p = val.split()
                if len(p) != 2:
                    raise ValueError("gravity needs two numbers: gravity: 0 -9.8")
                sc["gravity"] = [_num(p[0]), _num(p[1])]
            elif key == "view":
                p = val.split()
                if len(p) != 3 or _num(p[2]) <= 0:
                    raise ValueError("view needs centre x, centre y and a width in metres")
                sc["view"] = [_num(p[0]), _num(p[1]), _num(p[2])]
            elif key == "palette":
                for item in val.split():
                    if "=" not in item:
                        raise ValueError("a palette entry looks like  a=#E05A5A")
                    k, _, c = item.partition("=")
                    if len(k) != 1 or not _HEX.match(c):
                        raise ValueError("a palette entry looks like  a=#E05A5A  (one letter, six hex digits)")
                    sc["palette"][k] = c.upper()
            elif key == "joint":
                pending.append((n, val))
            else:
                raise ValueError("unknown setting '%s'" % key)
        except ValueError as e:
            errs.append((n, str(e)))
    if not seen_head and text.strip():
        errs.append((1, "a scene starts with the line  qph: 1"))
    for n, val in pending:
        try:
            sc["joints"].append(_parse_joint(sc, val, n))
        except ValueError as e:
            errs.append((n, str(e)))
    if not errs:
        errs = check_scene(sc)
    return {"ok": not errs, "errors": errs, "scene": sc, "error": ("line %d: %s" % errs[0]) if errs and errs[0][0] else (errs[0][1] if errs else "")}


def _take(tokens, i, n, what):
    if i + n > len(tokens):
        raise ValueError("'%s' needs %d number%s" % (what, n, "" if n == 1 else "s"))
    return [_num(t) for t in tokens[i:i + n]]


def _parse_body(rest, n):
    if ":" not in rest:
        raise ValueError("a body line looks like  body ball: circle r 0.5 at 0 5")
    name, _, spec = rest.partition(":")
    name = name.strip()
    tok = spec.split()
    if not tok or tok[0] not in KINDS:
        raise ValueError("after the name comes circle, box or poly")
    b = new_body(tok[0], {"name": name})
    b["line"] = n
    i = 1
    pts = []
    while i < len(tok):
        w = tok[i].lower()
        i += 1
        if w == "r":
            b["r"] = _take(tok, i, 1, "r")[0]
            i += 1
        elif w == "size":
            b["w"], b["h"] = _take(tok, i, 2, "size")
            i += 2
        elif w == "points":
            while i < len(tok) and _isnum(tok[i]):
                pts.append(_num(tok[i]))
                i += 1
            if len(pts) % 2 or len(pts) < 6:
                raise ValueError("points needs x y pairs (at least 3 points)")
            b["pts"] = [[pts[k], pts[k + 1]] for k in range(0, len(pts), 2)]
        elif w == "at":
            b["x"], b["y"] = _take(tok, i, 2, "at")
            i += 2
        elif w == "vel":
            b["vx"], b["vy"] = _take(tok, i, 2, "vel")
            i += 2
        elif w in ("angle", "spin", "density", "friction", "bounce"):
            b[w] = _take(tok, i, 1, w)[0]
            i += 1
        elif w in ("colour", "color"):
            if i >= len(tok):
                raise ValueError("colour needs a palette letter or #RRGGBB")
            b["colour"] = tok[i]
            i += 1
        elif w == "static":
            b["static"] = True
        else:
            raise ValueError("I don't know '%s' in a body line" % tok[i - 1])
    if b["kind"] == "poly" and not pts:
        raise ValueError("a poly needs  points x1 y1 x2 y2 x3 y3 ...")
    return b


def _isnum(s):
    try:
        float(s)
        return True
    except ValueError:
        return False


def _parse_joint(sc, val, n):
    tok = val.split()
    if len(tok) < 3 or tok[0] not in JOINTS:
        raise ValueError("a joint looks like  joint: hinge a b at 0 5   (hinge, rod, rope or spring)")
    kind, a, b = tok[0], tok[1], tok[2]
    j = {"kind": kind, "a": a, "b": b, "la": None, "lb": None, "length": None, "k": 40.0, "damp": 0.6, "line": n}
    pa = pb = at = None
    i = 3
    while i < len(tok):
        w = tok[i].lower()
        i += 1
        if w == "at":
            at = _take(tok, i, 2, "at")
            i += 2
        elif w == "from":
            pa = _take(tok, i, 2, "from")
            i += 2
        elif w == "to":
            pb = _take(tok, i, 2, "to")
            i += 2
        elif w in ("length", "k", "damp"):
            j[w] = _take(tok, i, 1, w)[0]
            i += 1
        else:
            raise ValueError("I don't know '%s' in a joint line" % tok[i - 1])
    ba = body_by_name(sc, a)
    bb = body_by_name(sc, b) if b != "world" else None
    if ba is None:
        raise ValueError("the joint uses '%s', which is not a body" % a)
    if b != "world" and bb is None:
        raise ValueError("the joint uses '%s', which is not a body" % b)
    if kind == "hinge":
        if at is None:
            raise ValueError("a hinge needs  at x y  (where it is pinned)")
        pa = pb = at
    wa = pa if pa else [ba["x"], ba["y"]]
    wb = pb if pb else ([bb["x"], bb["y"]] if bb else [wa[0], wa[1]])
    j["la"] = to_local(ba, wa)
    j["lb"] = to_local(bb, wb) if bb else [wb[0], wb[1]]
    if kind in ("rod", "rope", "spring") and j["length"] is None:
        j["length"] = round(math.hypot(wb[0] - wa[0], wb[1] - wa[1]), 4)
    return j


def to_local(b, p):
    """a world point in the frame of body b (origin = the body's x, y)"""
    dx, dy = p[0] - b["x"], p[1] - b["y"]
    x, y = _rot(dx, dy, -math.radians(b["angle"]))
    return [round(x, 4), round(y, 4)]


def to_world(b, p):
    x, y = _rot(p[0], p[1], math.radians(b["angle"]))
    return [b["x"] + x, b["y"] + y]


def serialize(sc):
    problems = check_scene(sc)
    if problems:
        raise ValueError(problems[0][1])
    out = ["qph: 1", "name: " + str(sc.get("name", "")).replace("\n", " ")]
    for k in ("about", "by"):
        if sc.get(k):
            out.append("%s: %s" % (k, str(sc[k]).replace("\n", " ")))
    out.append("gravity: %s %s" % (_fmt(sc["gravity"][0]), _fmt(sc["gravity"][1])))
    if sc.get("view"):
        out.append("view: %s %s %s" % tuple(_fmt(x) for x in sc["view"]))
    pal = sc.get("palette") or DEFAULT_PALETTE
    if pal != DEFAULT_PALETTE:
        out.append("palette: " + " ".join("%s=%s" % (k, pal[k]) for k in sorted(pal)))
    out.append("")
    for b in sc["bodies"]:
        t = ["body %s: %s" % (b["name"], b["kind"])]
        if b["kind"] == "circle":
            t.append("r %s" % _fmt(b["r"]))
        elif b["kind"] == "box":
            t.append("size %s %s" % (_fmt(b["w"]), _fmt(b["h"])))
        else:
            t.append("points " + " ".join("%s %s" % (_fmt(p[0]), _fmt(p[1])) for p in b["pts"]))
        t.append("at %s %s" % (_fmt(b["x"]), _fmt(b["y"])))
        if b["angle"]:
            t.append("angle %s" % _fmt(b["angle"]))
        if b["vx"] or b["vy"]:
            t.append("vel %s %s" % (_fmt(b["vx"]), _fmt(b["vy"])))
        if b["spin"]:
            t.append("spin %s" % _fmt(b["spin"]))
        if b["static"]:
            t.append("static")
        else:
            if b["density"] != 1.0:
                t.append("density %s" % _fmt(b["density"]))
        if b["friction"] != 0.4:
            t.append("friction %s" % _fmt(b["friction"]))
        if b["bounce"] != 0.3:
            t.append("bounce %s" % _fmt(b["bounce"]))
        t.append("colour %s" % b["colour"])
        out.append(" ".join(t))
    if sc["joints"]:
        out.append("")
    for j in sc["joints"]:
        ba = body_by_name(sc, j["a"])
        bb = body_by_name(sc, j["b"]) if j["b"] != "world" else None
        wa = to_world(ba, j["la"])
        wb = to_world(bb, j["lb"]) if bb else list(j["lb"])
        t = ["joint: %s %s %s" % (j["kind"], j["a"], j["b"])]
        if j["kind"] == "hinge":
            t.append("at %s %s" % (_fmt(wa[0]), _fmt(wa[1])))
        else:
            t.append("from %s %s to %s %s" % (_fmt(wa[0]), _fmt(wa[1]), _fmt(wb[0]), _fmt(wb[1])))
            t.append("length %s" % _fmt(j["length"] if j["length"] is not None else math.hypot(wb[0] - wa[0], wb[1] - wa[1])))
            if j["kind"] == "spring":
                t.append("k %s damp %s" % (_fmt(j["k"]), _fmt(j["damp"])))
        out.append(" ".join(t))
    return "\n".join(out) + "\n"


def copy_scene(sc):
    return parse(serialize(sc))["scene"]


def bounds(sc):
    """(min x, min y, max x, max y) of everything in the scene"""
    xs, ys = [], []
    for b in sc["bodies"]:
        if b["kind"] == "circle":
            xs += [b["x"] - b["r"], b["x"] + b["r"]]
            ys += [b["y"] - b["r"], b["y"] + b["r"]]
        else:
            pts = shape_points(b) or []
            for p in pts:
                q = to_world(b, p)
                xs.append(q[0])
                ys.append(q[1])
    if not xs:
        return (-5.0, -1.0, 5.0, 8.0)
    return (min(xs), min(ys), max(xs), max(ys))


# ============================================================================== the world ======
class Body:
    __slots__ = ("name", "circle", "r", "lv", "x", "y", "a", "vx", "vy", "w", "im", "ii", "mass", "fr", "bo", "static",
                 "colour", "wv", "wn", "box", "c", "s", "idx", "ox", "oy", "grav", "live")

    def refresh(self):
        c, s = math.cos(self.a), math.sin(self.a)
        self.c, self.s = c, s
        x, y = self.x, self.y
        if self.circle:
            r = self.r
            self.box = (x - r, y - r, x + r, y + r)
            return
        wv = [(x + c * px - s * py, y + s * px + c * py) for px, py in self.lv]
        n = len(wv)
        wn = []
        for i in range(n):
            ex = wv[(i + 1) % n][0] - wv[i][0]
            ey = wv[(i + 1) % n][1] - wv[i][1]
            ln = math.hypot(ex, ey) or 1.0
            wn.append((ey / ln, -ex / ln))
        self.wv, self.wn = wv, wn
        xs = [p[0] for p in wv]
        ys = [p[1] for p in wv]
        self.box = (min(xs), min(ys), max(xs), max(ys))


class Contact:
    __slots__ = ("a", "b", "nx", "ny", "px", "py", "sep", "jn", "jt", "mn", "mt", "bias", "rax", "ray", "rbx", "rby", "mu")


class World:
    def __init__(self, scene):
        self.scene = scene
        self.g = (float(scene["gravity"][0]), float(scene["gravity"][1]))
        self.bodies = []
        self.by_name = {}
        self.joints = []
        self.t = 0.0
        self.acc = 0.0
        self.contacts = []
        self.drag = None
        self.ncontacts = 0
        for b in scene["bodies"]:
            self._add(b)
        for j in scene["joints"]:
            self._add_joint(j)

    # ---- building
    def _add(self, d):
        if len(self.bodies) >= MAX_BODIES:
            raise ValueError("the world is full (%d bodies)" % MAX_BODIES)
        b = Body()
        b.name = d["name"]
        b.idx = len(self.bodies)
        b.circle = d["kind"] == "circle"
        b.colour = colour_of(self.scene, d["colour"])
        b.static = bool(d["static"])
        b.fr = float(d["friction"])
        b.bo = float(d["bounce"])
        b.a = math.radians(d["angle"])
        b.vx, b.vy, b.w = float(d["vx"]), float(d["vy"]), math.radians(d["spin"])
        b.live = True
        b.wv = b.wn = None
        b.r = 0.0
        b.lv = None
        b.ox = b.oy = 0.0                      # where the body's centre of mass is, from its origin (own frame)
        if b.circle:
            b.r = float(d["r"])
            area = math.pi * b.r * b.r
            inertia_unit = 0.5 * b.r * b.r
        else:
            pts = shape_points(d)
            area, cx, cy, inertia_unit = _poly_props(pts)
            b.lv = [(p[0] - cx, p[1] - cy) for p in pts]
            b.ox, b.oy = cx, cy
        b.mass = area * float(d["density"])
        if b.static:
            b.im = b.ii = 0.0
            b.vx = b.vy = b.w = 0.0
        else:
            b.im = 1.0 / b.mass
            b.ii = 1.0 / (b.mass * inertia_unit)
        dx, dy = _rot(b.ox, b.oy, b.a)
        b.x = float(d["x"]) + dx
        b.y = float(d["y"]) + dy
        b.grav = 1.0
        b.refresh()
        self.bodies.append(b)
        self.by_name[b.name] = b
        return b

    def add_body(self, d):
        """add a body while the world runs (d is a scene body dict)"""
        d = dict(d)
        d["name"] = unique_name({"bodies": [{"name": b.name} for b in self.bodies]}, d.get("name", d["kind"]))
        return self._add(d)

    def _add_joint(self, d):
        a = self.by_name[d["a"]]
        b = self.by_name.get(d["b"]) if d["b"] != "world" else None
        j = {"kind": d["kind"], "a": a, "b": b, "k": float(d["k"]), "damp": float(d["damp"]), "len": d["length"], "acc": 0.0}
        la = d["la"]
        j["lax"], j["lay"] = la[0] - a.ox, la[1] - a.oy
        if b is not None:
            j["lbx"], j["lby"] = d["lb"][0] - b.ox, d["lb"][1] - b.oy
        else:
            j["lbx"], j["lby"] = d["lb"][0], d["lb"][1]
        if j["len"] is None:
            pa = self._anchor(a, j["lax"], j["lay"])
            pb = self._anchor(b, j["lbx"], j["lby"]) if b else (j["lbx"], j["lby"])
            j["len"] = math.hypot(pb[0] - pa[0], pb[1] - pa[1])
        self.joints.append(j)

    @staticmethod
    def _anchor(b, lx, ly):
        c, s = b.c, b.s
        return b.x + c * lx - s * ly, b.y + s * lx + c * ly

    # ---- the mouse
    def grab(self, name, wx, wy):
        b = self.by_name.get(name)
        if b is None or b.static:
            return False
        lx, ly = _rot(wx - b.x, wy - b.y, -b.a)
        self.drag = {"b": b, "lx": lx, "ly": ly, "tx": wx, "ty": wy}
        return True

    def pull(self, wx, wy):
        if self.drag:
            self.drag["tx"], self.drag["ty"] = wx, wy

    def release(self):
        self.drag = None

    def pick(self, wx, wy):
        """the topmost body under a world point (name) or None"""
        for b in reversed(self.bodies):
            if wx < b.box[0] or wx > b.box[2] or wy < b.box[1] or wy > b.box[3]:
                continue
            if b.circle:
                if (wx - b.x) ** 2 + (wy - b.y) ** 2 <= b.r * b.r:
                    return b.name
            else:
                if all((wx - v[0]) * n[0] + (wy - v[1]) * n[1] <= 0 for v, n in zip(b.wv, b.wn)):
                    return b.name
        return None

    def pick_all(self, wx, wy):
        """every body under a world point, topmost first"""
        out = []
        for b in reversed(self.bodies):
            if wx < b.box[0] or wx > b.box[2] or wy < b.box[1] or wy > b.box[3]:
                continue
            if b.circle:
                if (wx - b.x) ** 2 + (wy - b.y) ** 2 <= b.r * b.r:
                    out.append(b.name)
            elif all((wx - v[0]) * n[0] + (wy - v[1]) * n[1] <= 0 for v, n in zip(b.wv, b.wn)):
                out.append(b.name)
        return out

    # ---- stepping
    def step(self, dt):
        """advance by dt seconds (in fixed small steps); returns how many steps ran"""
        n = 0
        self.acc += max(0.0, min(0.25, float(dt)))
        while self.acc >= SUB and n < MAX_SUB:
            self._substep(SUB)
            self.acc -= SUB
            n += 1
        if n == MAX_SUB:
            self.acc = 0.0
        return n

    def _substep(self, h):
        bodies = self.bodies
        gx, gy = self.g
        for b in bodies:
            if b.im:
                b.vx += gx * h
                b.vy += gy * h
                b.vx *= 1.0 / (1.0 + 0.01 * h)
                b.vy *= 1.0 / (1.0 + 0.01 * h)
                b.w *= 1.0 / (1.0 + 0.05 * h)
        d = self.drag
        if d:
            b = d["b"]
            px, py = self._anchor(b, d["lx"], d["ly"])
            rx, ry = px - b.x, py - b.y
            k, cdamp = 140.0, 2.0 * math.sqrt(140.0)
            vx = b.vx - b.w * ry
            vy = b.vy + b.w * rx
            fx = (d["tx"] - px) * k - vx * cdamp
            fy = (d["ty"] - py) * k - vy * cdamp
            fl = math.hypot(fx, fy)
            lim = 60.0
            if fl > lim:
                fx, fy = fx * lim / fl, fy * lim / fl
            m = b.mass
            b.vx += fx * h
            b.vy += fy * h
            b.w += (rx * fy - ry * fx) * b.ii * m * h
        for j in self.joints:
            if j["kind"] == "spring":
                self._spring(j, h)
        contacts = self._collide()
        self.contacts = contacts
        self.ncontacts = len(contacts)
        inv_h = 1.0 / h
        for c in contacts:
            self._prepare(c, inv_h)
        for j in self.joints:
            j["acc"] = 0.0
            self._joint_prepare(j)
        for _ in range(ITER):
            for j in self.joints:
                self._joint_solve(j, inv_h)
            for c in contacts:
                self._solve_contact(c)
        for b in bodies:
            if b.im:
                b.x += b.vx * h
                b.y += b.vy * h
                b.a += b.w * h
                b.refresh()
        self.t += h

    # ---- joints
    def _spring(self, j, h):
        a, b = j["a"], j["b"]
        pa = self._anchor(a, j["lax"], j["lay"])
        pb = self._anchor(b, j["lbx"], j["lby"]) if b else (j["lbx"], j["lby"])
        dx, dy = pb[0] - pa[0], pb[1] - pa[1]
        ln = math.hypot(dx, dy)
        if ln < 1e-9:
            return
        ux, uy = dx / ln, dy / ln
        rax, ray = pa[0] - a.x, pa[1] - a.y
        va = (a.vx - a.w * ray, a.vy + a.w * rax)
        if b:
            rbx, rby = pb[0] - b.x, pb[1] - b.y
            vb = (b.vx - b.w * rby, b.vy + b.w * rbx)
        else:
            rbx = rby = 0.0
            vb = (0.0, 0.0)
        rel = (vb[0] - va[0]) * ux + (vb[1] - va[1]) * uy
        ma = a.mass if a.im else 0.0
        mb = b.mass if (b and b.im) else 0.0
        meff = (ma * mb / (ma + mb)) if (ma and mb) else (ma or mb)
        if not meff:
            return
        k = j["k"] * meff
        c = 2.0 * j["damp"] * math.sqrt(k * meff)
        f = k * (ln - j["len"]) + c * rel
        # keep a stiff spring from exploding: never push harder than would reverse the speed in one step
        fmax = meff * (abs(rel) + abs(ln - j["len"]) * 40.0 + 1.0) / h
        f = max(-fmax, min(fmax, f))
        ix, iy = ux * f * h, uy * f * h
        if a.im:
            a.vx += ix * a.im
            a.vy += iy * a.im
            a.w += (rax * iy - ray * ix) * a.ii
        if b and b.im:
            b.vx -= ix * b.im
            b.vy -= iy * b.im
            b.w -= (rbx * iy - rby * ix) * b.ii

    def _joint_prepare(self, j):
        a, b = j["a"], j["b"]
        j["pa"] = self._anchor(a, j["lax"], j["lay"])
        j["pb"] = self._anchor(b, j["lbx"], j["lby"]) if b else (j["lbx"], j["lby"])

    def _joint_solve(self, j, inv_h):
        kind = j["kind"]
        if kind == "spring":
            return
        a, b = j["a"], j["b"]
        pa, pb = j["pa"], j["pb"]
        # the anchors drift a little during the passes; recompute from the current angles (cheap)
        c, s = a.c, a.s
        rax = c * j["lax"] - s * j["lay"]
        ray = s * j["lax"] + c * j["lay"]
        pax, pay = a.x + rax, a.y + ray
        if b:
            c2, s2 = b.c, b.s
            rbx = c2 * j["lbx"] - s2 * j["lby"]
            rby = s2 * j["lbx"] + c2 * j["lby"]
            pbx, pby = b.x + rbx, b.y + rby
            ibm, ibi = b.im, b.ii
            bvx, bvy, bw = b.vx, b.vy, b.w
        else:
            rbx = rby = 0.0
            pbx, pby = pb
            ibm = ibi = 0.0
            bvx = bvy = bw = 0.0
        ima, iia = a.im, a.ii
        # relative velocity of the anchors  (b minus a)
        cvx = (bvx - bw * rby) - (a.vx - a.w * ray)
        cvy = (bvy + bw * rbx) - (a.vy + a.w * rax)
        ex, ey = pbx - pax, pby - pay
        if kind == "hinge":
            k11 = ima + ibm + iia * ray * ray + ibi * rby * rby
            k12 = -iia * rax * ray - ibi * rbx * rby
            k22 = ima + ibm + iia * rax * rax + ibi * rbx * rbx
            det = k11 * k22 - k12 * k12
            if abs(det) < 1e-12:
                return
            bx, by = cvx + BETA * inv_h * ex, cvy + BETA * inv_h * ey
            px = -(k22 * bx - k12 * by) / det
            py = -(-k12 * bx + k11 * by) / det
            self._apply(a, b, rax, ray, rbx, rby, px, py)
            return
        ln = math.hypot(ex, ey)
        if ln < 1e-9:
            return
        ux, uy = ex / ln, ey / ln
        cdot = cvx * ux + cvy * uy
        rna = rax * uy - ray * ux
        rnb = rbx * uy - rby * ux
        kk = ima + ibm + iia * rna * rna + ibi * rnb * rnb
        if kk <= 0:
            return
        if kind == "rod":
            p = -(cdot + BETA * inv_h * (ln - j["len"])) / kk
        else:                                           # rope: only pulls, never pushes
            target = (j["len"] - ln) * inv_h * 0.5
            p = -(cdot - target) / kk
            old = j["acc"]
            j["acc"] = min(0.0, old + p)
            p = j["acc"] - old
        self._apply(a, b, rax, ray, rbx, rby, p * ux, p * uy)

    @staticmethod
    def _apply(a, b, rax, ray, rbx, rby, px, py):
        if a.im:
            a.vx -= px * a.im
            a.vy -= py * a.im
            a.w -= a.ii * (rax * py - ray * px)
        if b is not None and b.im:
            b.vx += px * b.im
            b.vy += py * b.im
            b.w += b.ii * (rbx * py - rby * px)

    # ---- collisions
    def _collide(self):
        bodies = self.bodies
        order = sorted(bodies, key=lambda q: q.box[0])
        out = []
        n = len(order)
        for i in range(n):
            a = order[i]
            ax1 = a.box[2]
            for k in range(i + 1, n):
                b = order[k]
                if b.box[0] > ax1:
                    break
                if not (a.im or b.im):
                    continue
                if a.box[3] < b.box[1] or b.box[3] < a.box[1]:
                    continue
                if a.idx > b.idx:
                    a, b = b, a
                self._pair(a, b, out)
                a = order[i]
        return out

    def _pair(self, a, b, out):
        if a.circle and b.circle:
            self._circle_circle(a, b, out)
        elif a.circle:
            self._circle_poly(b, a, out, True)
        elif b.circle:
            self._circle_poly(a, b, out, False)
        else:
            self._poly_poly(a, b, out)

    @staticmethod
    def _mk(a, b, nx, ny, px, py, sep):
        c = Contact()
        c.a, c.b, c.nx, c.ny, c.px, c.py, c.sep = a, b, nx, ny, px, py, sep
        c.jn = c.jt = 0.0
        return c

    def _circle_circle(self, a, b, out):
        dx, dy = b.x - a.x, b.y - a.y
        rr = a.r + b.r
        d2 = dx * dx + dy * dy
        if d2 > rr * rr:
            return
        d = math.sqrt(d2)
        if d < 1e-9:
            nx, ny = 0.0, 1.0
        else:
            nx, ny = dx / d, dy / d
        out.append(self._mk(a, b, nx, ny, a.x + nx * a.r, a.y + ny * a.r, d - rr))

    def _circle_poly(self, p, c, out, circle_first):
        """p is the polygon, c the circle; contact normal is made to point from the lower index to the higher"""
        best, bi = -1e18, 0
        wv, wn = p.wv, p.wn
        cx, cy = c.x, c.y
        n = len(wv)
        for i in range(n):
            s = wn[i][0] * (cx - wv[i][0]) + wn[i][1] * (cy - wv[i][1])
            if s > best:
                best, bi = s, i
        if best > c.r:
            return
        v1, v2 = wv[bi], wv[(bi + 1) % n]
        u1 = (cx - v1[0]) * (v2[0] - v1[0]) + (cy - v1[1]) * (v2[1] - v1[1])
        u2 = (cx - v2[0]) * (v1[0] - v2[0]) + (cy - v2[1]) * (v1[1] - v2[1])
        if best < 1e-9:
            nx, ny = wn[bi]
            px, py = cx - nx * c.r, cy - ny * c.r
            sep = best - c.r
        elif u1 <= 0 or u2 <= 0:
            v = v1 if u1 <= 0 else v2
            dx, dy = cx - v[0], cy - v[1]
            d = math.hypot(dx, dy)
            if d > c.r:
                return
            nx, ny = (dx / d, dy / d) if d > 1e-9 else wn[bi]
            px, py = v
            sep = d - c.r
        else:
            nx, ny = wn[bi]
            px, py = cx - nx * c.r, cy - ny * c.r
            sep = best - c.r
        # (nx, ny) points from the polygon to the circle
        if circle_first:
            out.append(self._mk(c, p, -nx, -ny, px, py, sep))
        else:
            out.append(self._mk(p, c, nx, ny, px, py, sep))

    @staticmethod
    def _max_sep(A, B):
        best, bi = -1e18, 0
        bv = B.wv
        for i, (n, v) in enumerate(zip(A.wn, A.wv)):
            nx, ny = n
            vx, vy = v
            s = min(nx * (q[0] - vx) + ny * (q[1] - vy) for q in bv)
            if s > best:
                best, bi = s, i
        return best, bi

    def _poly_poly(self, A, B, out):
        sa, ia = self._max_sep(A, B)
        if sa > 0.0:
            return
        sb, ib = self._max_sep(B, A)
        if sb > 0.0:
            return
        if sb > sa + 0.0005:
            ref, inc, ri, flip = B, A, ib, True
        else:
            ref, inc, ri, flip = A, B, ia, False
        nx, ny = ref.wn[ri]
        # the incident edge: the edge of inc facing most against the reference normal
        wn = inc.wn
        j = min(range(len(wn)), key=lambda q: nx * wn[q][0] + ny * wn[q][1])
        iv1 = inc.wv[j]
        iv2 = inc.wv[(j + 1) % len(wn)]
        r1 = ref.wv[ri]
        r2 = ref.wv[(ri + 1) % len(ref.wv)]
        tx, ty = r2[0] - r1[0], r2[1] - r1[1]
        tl = math.hypot(tx, ty) or 1.0
        tx, ty = tx / tl, ty / tl
        side1 = -(tx * r1[0] + ty * r1[1])          # keep points past the start of the reference edge ...
        side2 = tx * r2[0] + ty * r2[1]             # ... and before its end
        pts = _clip([iv1, iv2], tx, ty, side1)
        if len(pts) < 2:
            return
        pts = _clip(pts, -tx, -ty, side2)
        if len(pts) < 2:
            return
        front = nx * r1[0] + ny * r1[1]
        for p in pts:
            sep = nx * p[0] + ny * p[1] - front
            if sep <= 0.02:
                if flip:
                    out.append(self._mk(A, B, -nx, -ny, p[0], p[1], sep))
                else:
                    out.append(self._mk(A, B, nx, ny, p[0], p[1], sep))

    # ---- contact solver
    def _prepare(self, c, inv_h):
        a, b = c.a, c.b
        c.rax, c.ray = c.px - a.x, c.py - a.y
        c.rbx, c.rby = c.px - b.x, c.py - b.y
        nx, ny = c.nx, c.ny
        rna = c.rax * ny - c.ray * nx
        rnb = c.rbx * ny - c.rby * nx
        kn = a.im + b.im + a.ii * rna * rna + b.ii * rnb * rnb
        c.mn = 1.0 / kn if kn else 0.0
        tx, ty = -ny, nx
        rta = c.rax * ty - c.ray * tx
        rtb = c.rbx * ty - c.rby * tx
        kt = a.im + b.im + a.ii * rta * rta + b.ii * rtb * rtb
        c.mt = 1.0 / kt if kt else 0.0
        c.mu = math.sqrt(a.fr * b.fr)
        vn = ((b.vx - b.w * c.rby) - (a.vx - a.w * c.ray)) * nx + ((b.vy + b.w * c.rbx) - (a.vy + a.w * c.ray)) * ny
        bias = -BETA * inv_h * min(0.0, c.sep + SLOP)
        e = max(a.bo, b.bo)
        if vn < -RESTING and e > 0:
            bias = max(bias, -e * vn)
        c.bias = bias

    def _solve_contact(self, c):
        a, b = c.a, c.b
        nx, ny = c.nx, c.ny
        dvx = (b.vx - b.w * c.rby) - (a.vx - a.w * c.ray)
        dvy = (b.vy + b.w * c.rbx) - (a.vy + a.w * c.rax)
        vn = dvx * nx + dvy * ny
        dj = c.mn * (-vn + c.bias)
        new = max(0.0, c.jn + dj)
        dj = new - c.jn
        c.jn = new
        px, py = nx * dj, ny * dj
        a.vx -= px * a.im
        a.vy -= py * a.im
        a.w -= a.ii * (c.rax * py - c.ray * px)
        b.vx += px * b.im
        b.vy += py * b.im
        b.w += b.ii * (c.rbx * py - c.rby * px)
        # friction
        dvx = (b.vx - b.w * c.rby) - (a.vx - a.w * c.ray)
        dvy = (b.vy + b.w * c.rbx) - (a.vy + a.w * c.rax)
        tx, ty = -ny, nx
        vt = dvx * tx + dvy * ty
        dt_ = c.mt * (-vt)
        lim = c.mu * c.jn
        new = max(-lim, min(lim, c.jt + dt_))
        dt_ = new - c.jt
        c.jt = new
        px, py = tx * dt_, ty * dt_
        a.vx -= px * a.im
        a.vy -= py * a.im
        a.w -= a.ii * (c.rax * py - c.ray * px)
        b.vx += px * b.im
        b.vy += py * b.im
        b.w += b.ii * (c.rbx * py - c.rby * px)

    # ---- numbers
    def energy(self):
        ke = pe = 0.0
        gy = self.g[1]
        gx = self.g[0]
        for b in self.bodies:
            if b.im:
                ke += 0.5 * b.mass * (b.vx * b.vx + b.vy * b.vy)
                if b.ii:
                    ke += 0.5 * b.w * b.w / b.ii
                pe -= b.mass * (gx * b.x + gy * b.y)
        return ke, pe

    def stats(self):
        ke, pe = self.energy()
        dyn = sum(1 for b in self.bodies if b.im)
        return {"bodies": len(self.bodies), "moving": dyn, "joints": len(self.joints), "contacts": self.ncontacts,
                "time": round(self.t, 3), "kinetic": round(ke, 3), "potential": round(pe, 3), "energy": round(ke + pe, 3)}

    def poses(self):
        out = []
        for b in self.bodies:
            dx, dy = _rot(b.ox, b.oy, b.a)
            out.append({"name": b.name, "x": b.x - dx, "y": b.y - dy, "angle": math.degrees(b.a), "vx": b.vx, "vy": b.vy})
        return out


def _poly_props(pts):
    """area, centroid and (inertia / mass) about the centroid of a counter-clockwise polygon"""
    area = 0.0
    cx = cy = 0.0
    inert = 0.0
    n = len(pts)
    ox, oy = pts[0]
    for i in range(1, n - 1):
        ax, ay = pts[i][0] - ox, pts[i][1] - oy
        bx, by = pts[i + 1][0] - ox, pts[i + 1][1] - oy
        cr = ax * by - ay * bx
        ar = 0.5 * cr
        area += ar
        cx += ar * (ax + bx) / 3.0
        cy += ar * (ay + by) / 3.0
        inert += ar * (ax * ax + ax * bx + bx * bx + ay * ay + ay * by + by * by) / 6.0
    cx, cy = cx / area, cy / area
    inert_o = inert / area                          # about the first vertex frame origin (per unit mass)
    # parallel axis back to the centroid: I_c/m = I_o/m - |c|^2
    unit = inert_o - (cx * cx + cy * cy)
    return area, cx + ox, cy + oy, max(unit, 1e-9)


def _clip(vs, nx, ny, offset):
    """keep the part of segment vs that has  n . p + offset >= 0"""
    d0 = nx * vs[0][0] + ny * vs[0][1] + offset
    d1 = nx * vs[1][0] + ny * vs[1][1] + offset
    out = []
    if d0 >= 0:
        out.append(vs[0])
    if d1 >= 0:
        out.append(vs[1])
    if d0 * d1 < 0:
        t = d0 / (d0 - d1)
        out.append((vs[0][0] + t * (vs[1][0] - vs[0][0]), vs[0][1] + t * (vs[1][1] - vs[0][1])))
    return out


# ============================================================================== drawing ======
def _circle(pix, W, H, cx, cy, r, col):
    y0 = max(0, int(math.floor(cy - r)))
    y1 = min(H - 1, int(math.ceil(cy + r)))
    for y in range(y0, y1 + 1):
        dy = y + 0.5 - cy
        t = r * r - dy * dy
        if t < 0:
            continue
        hw = math.sqrt(t)
        a = max(0, int(math.ceil(cx - hw - 0.5)))
        b = min(W - 1, int(math.floor(cx + hw - 0.5)))
        row = pix[y]
        for x in range(a, b + 1):
            row[x] = col


def _arrow(pix, W, H, x0, y0, x1, y1, col):
    qmodel._line(pix, W, H, x0, y0, x1, y1, col)
    dx, dy = x1 - x0, y1 - y0
    ln = math.hypot(dx, dy)
    if ln < 4:
        return
    ux, uy = dx / ln, dy / ln
    for sgn in (1, -1):
        qmodel._line(pix, W, H, x1, y1, x1 - ux * 3 + sgn * -uy * 2, y1 - uy * 3 + sgn * ux * 2, col)


def render(world, W, H, cx, cy, ppm, back, opts=None):
    """-> pixel rows (None = see-through).  The camera looks at world point (cx, cy) with ppm pixels per metre."""
    o = opts or {}
    pix = [[None] * W for _ in range(H)]
    bg = back

    def sx(x):
        return (x - cx) * ppm + W / 2.0

    def sy(y):
        return H / 2.0 - (y - cy) * ppm
    for yy in range(H):
        pix[yy] = [bg] * W
    if o.get("grid", True):
        gc = _tone(bg, 1.25)
        step = _nice(60.0 / ppm)
        x = math.floor((cx - W / 2.0 / ppm) / step) * step
        while sx(x) < W:
            px = int(round(sx(x)))
            if 0 <= px < W:
                for yy in range(H):
                    pix[yy][px] = gc
            x += step
        y = math.floor((cy - H / 2.0 / ppm) / step) * step
        while sy(y) > 0:
            py = int(round(sy(y)))
            if 0 <= py < H:
                row = pix[py]
                for xx in range(W):
                    row[xx] = gc
            y += step
        ax = _tone(bg, 1.7)
        px = int(round(sx(0)))
        if 0 <= px < W:
            for yy in range(H):
                pix[yy][px] = ax
        py = int(round(sy(0)))
        if 0 <= py < H:
            for xx in range(W):
                pix[py][xx] = ax
    sel = o.get("select")
    for b in world.bodies:
        col = b.colour
        if b.static:
            col = _tone(col, 0.75)
        edge = _tone(col, 0.55)
        if b.circle:
            _circle(pix, W, H, sx(b.x), sy(b.y), b.r * ppm, col)
            # a ring and a spoke show how it turns
            ex, ey = sx(b.x + b.r * b.c), sy(b.y + b.r * b.s)
            qmodel._line(pix, W, H, sx(b.x), sy(b.y), ex, ey, edge)
            n = 28
            prev = None
            for k in range(n + 1):
                t = 2 * math.pi * k / n
                p = (sx(b.x + b.r * math.cos(t)), sy(b.y + b.r * math.sin(t)))
                if prev:
                    qmodel._line(pix, W, H, prev[0], prev[1], p[0], p[1], edge)
                prev = p
        else:
            pts = [(sx(v[0]), sy(v[1])) for v in b.wv]
            qmodel._fill_poly(pix, W, H, pts, col)
            for i in range(len(pts)):
                q = pts[(i + 1) % len(pts)]
                qmodel._line(pix, W, H, pts[i][0], pts[i][1], q[0], q[1], edge)
        if sel and b.name == sel:
            hi = o.get("hi", "#FFFFFF")
            if b.circle:
                n = 32
                prev = None
                for k in range(n + 1):
                    t = 2 * math.pi * k / n
                    p = (sx(b.x + (b.r + 0.08) * math.cos(t)), sy(b.y + (b.r + 0.08) * math.sin(t)))
                    if prev:
                        qmodel._line(pix, W, H, prev[0], prev[1], p[0], p[1], hi)
                    prev = p
            else:
                n = len(b.wv)
                ccx = sum(v[0] for v in b.wv) / n
                ccy = sum(v[1] for v in b.wv) / n
                ptsb = []
                for v in b.wv:
                    dx, dy = v[0] - ccx, v[1] - ccy
                    ln = math.hypot(dx, dy) or 1.0
                    ptsb.append((sx(v[0] + dx / ln * 0.08), sy(v[1] + dy / ln * 0.08)))
                for i in range(n):
                    q = ptsb[(i + 1) % n]
                    qmodel._line(pix, W, H, ptsb[i][0], ptsb[i][1], q[0], q[1], hi)
    jc = o.get("joint", "#F0F0F0")
    for j in world.joints:
        a, b = j["a"], j["b"]
        pa = world._anchor(a, j["lax"], j["lay"])
        pb = world._anchor(b, j["lbx"], j["lby"]) if b else (j["lbx"], j["lby"])
        x0, y0, x1, y1 = sx(pa[0]), sy(pa[1]), sx(pb[0]), sy(pb[1])
        if j["kind"] == "hinge":
            _circle(pix, W, H, x0, y0, max(1.5, 0.07 * ppm), jc)
        elif j["kind"] == "spring":
            _zigzag(pix, W, H, x0, y0, x1, y1, jc, max(2.0, 0.12 * ppm))
        elif j["kind"] == "rope":
            qmodel._line(pix, W, H, x0, y0, x1, y1, _tone(jc, 0.7))
            _circle(pix, W, H, x0, y0, 1.2, jc)
            _circle(pix, W, H, x1, y1, 1.2, jc)
        else:
            qmodel._line(pix, W, H, x0, y0, x1, y1, jc)
            qmodel._line(pix, W, H, x0, y0 + 1, x1, y1 + 1, jc)
            _circle(pix, W, H, x0, y0, 1.5, jc)
            _circle(pix, W, H, x1, y1, 1.5, jc)
    d = world.drag
    if d:
        b = d["b"]
        p = world._anchor(b, d["lx"], d["ly"])
        qmodel._line(pix, W, H, sx(p[0]), sy(p[1]), sx(d["tx"]), sy(d["ty"]), o.get("hi", "#FFFFFF"))
        _circle(pix, W, H, sx(p[0]), sy(p[1]), 1.5, o.get("hi", "#FFFFFF"))
    gh = o.get("ghost")
    if gh:
        hi = o.get("hi", "#FFFFFF")
        if gh.get("kind") == "circle":
            n = 28
            prev = None
            for k in range(n + 1):
                t = 2 * math.pi * k / n
                p = (sx(gh["x"] + gh["r"] * math.cos(t)), sy(gh["y"] + gh["r"] * math.sin(t)))
                if prev:
                    qmodel._line(pix, W, H, prev[0], prev[1], p[0], p[1], hi)
                prev = p
        else:
            hw, hh = gh["w"] / 2.0, gh["h"] / 2.0
            if gh.get("kind") == "tri":
                corners = [(-hw, -hh), (hw, -hh), (0, hh)]
            else:
                corners = [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)]
            pp = [(sx(gh["x"] + c[0]), sy(gh["y"] + c[1])) for c in corners]
            for i in range(len(pp)):
                q = pp[(i + 1) % len(pp)]
                qmodel._line(pix, W, H, pp[i][0], pp[i][1], q[0], q[1], hi)
    ln = o.get("line")
    if ln:
        qmodel._line(pix, W, H, sx(ln[0]), sy(ln[1]), sx(ln[2]), sy(ln[3]), o.get("hi", "#FFFFFF"))
    if o.get("contacts"):
        for c in world.contacts:
            _circle(pix, W, H, sx(c.px), sy(c.py), 1.3, "#FF3030")
    if o.get("vectors"):
        for b in world.bodies:
            if b.im and (abs(b.vx) + abs(b.vy)) > 0.05:
                _arrow(pix, W, H, sx(b.x), sy(b.y), sx(b.x + b.vx * 0.3), sy(b.y + b.vy * 0.3), "#30E0E0")
    return pix


def _zigzag(pix, W, H, x0, y0, x1, y1, col, amp):
    dx, dy = x1 - x0, y1 - y0
    ln = math.hypot(dx, dy)
    if ln < 3:
        return
    ux, uy = dx / ln, dy / ln
    nx, ny = -uy, ux
    turns = max(4, int(ln / (amp * 1.6)))
    pts = [(x0, y0)]
    lead = min(ln * 0.12, amp * 2)
    for k in range(turns):
        t = lead + (ln - 2 * lead) * (k + 0.5) / turns
        sgn = 1 if k % 2 == 0 else -1
        pts.append((x0 + ux * t + nx * amp * sgn, y0 + uy * t + ny * amp * sgn))
    pts.append((x1, y1))
    for i in range(len(pts) - 1):
        qmodel._line(pix, W, H, pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1], col)


def _nice(x):
    """a round grid step (1, 2, 5 x 10^n) at least as big as x"""
    if x <= 0:
        return 1.0
    e = math.floor(math.log10(x))
    f = x / (10 ** e)
    for m in (1, 2, 5, 10):
        if f <= m:
            return m * (10 ** e)
    return 10 ** (e + 1)


def _tone(hexc, f):
    c = [int(hexc[i:i + 2], 16) for i in (1, 3, 5)]
    if f <= 1:
        r = [int(v * f) for v in c]
    else:
        r = [int(v + (255 - v) * (f - 1) * 0.35) if f < 1.5 else int(v + (255 - v) * 0.2 * (f - 1)) for v in c]
    return "#%02X%02X%02X" % tuple(max(0, min(255, v)) for v in r)


def joint_points(sc):
    """where each joint's two anchors are in the scene's starting pose: [[x0, y0, x1, y1], ...]"""
    out = []
    for j in sc["joints"]:
        ba = body_by_name(sc, j["a"])
        bb = body_by_name(sc, j["b"]) if j["b"] != "world" else None
        if ba is None:
            out.append([0, 0, 0, 0])
            continue
        wa = to_world(ba, j["la"])
        wb = to_world(bb, j["lb"]) if bb else list(j["lb"])
        out.append([wa[0], wa[1], wb[0], wb[1]])
    return out


def fit_camera(sc, W, H):
    """a camera (cx, cy, ppm) that shows the whole scene (or the scene's own view)"""
    v = sc.get("view")
    if v:
        return v[0], v[1], max(1.0, W / v[2])
    x0, y0, x1, y1 = bounds(sc)
    w = max(4.0, x1 - x0 + 2.0)
    h = max(3.0, y1 - y0 + 2.0)
    ppm = min(W / w, H / h)
    return (x0 + x1) / 2.0, (y0 + y1) / 2.0, max(2.0, ppm)
