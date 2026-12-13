"""qchars - checks every character and every font Quill OS draws, and repairs what this computer cannot show.

Characters: every printable ASCII character plus every other character found in the system files (box lines, blocks,
bullets ...).  A character is a problem when the console cannot encode it, or it is not exactly one column wide
(wide, zero-width or control characters break the layout).
Fonts: the big-letter fonts (the logo on the boot screen, the Tetris title).  A glyph is a problem when its rows differ in
width, it has the wrong number of rows, or it uses a character other than the two it is drawn with.
Repair (resetchars): everything saved about characters is cleared; whatever this computer still cannot show is replaced by
a plain ASCII look-alike (saved in the config as chars_fix).
"""
import os
import re
import sys
import unicodedata

SAFE = {"─": "-", "│": "|", "┌": "+", "┐": "+", "└": "+", "┘": "+", "├": "+", "┤": "+", "┬": "+", "┴": "+", "┼": "+",
        "═": "=", "║": "|", "╔": "+", "╗": "+", "╚": "+", "╝": "+",
        "█": "#", "▓": "#", "▒": ":", "░": ".", "▀": "^", "▄": "_", "▌": "|", "▐": "|",
        "•": "*", "·": ".", "…": ".", "▸": ">", "►": ">", "◄": "<", "▲": "^", "▼": "v", "◆": "*", "●": "*", "○": "o",
        "✓": "v", "✗": "x", "→": ">", "←": "<", "↑": "^", "↓": "v", "×": "x", "°": "o", "«": "<", "»": ">"}

GROUPS = [("ASCII", 0x20, 0x7E), ("Box drawing", 0x2500, 0x257F), ("Block elements", 0x2580, 0x259F),
          ("Geometric shapes", 0x25A0, 0x25FF), ("Arrows", 0x2190, 0x21FF), ("Symbols", 0x2000, 0x2BFF),
          ("Latin extras", 0x80, 0x24F)]


def look_alike(ch):
    """A one-column ASCII stand-in for ch."""
    if ch in SAFE:
        return SAFE[ch]
    base = unicodedata.normalize("NFKD", ch).encode("ascii", "ignore").decode("ascii")
    return base[:1] if base else "?"


def char_map(chars):
    """{codepoint: replacement} for the characters listed (what ui.CHAR_MAP uses)."""
    return {ord(c): look_alike(c) for c in chars if c and ord(c) > 126}


def group_of(ch):
    o = ord(ch)
    for name, lo, hi in GROUPS:
        if lo <= o <= hi:
            return name
    return "Other"


def system_chars(rom):
    """Every character used by the system files: printable ASCII + all other characters found in them."""
    found = {chr(i) for i in range(0x20, 0x7F)}
    for root, _dirs, files in os.walk(rom):
        for f in files:
            if f.endswith(".q"):
                try:
                    with open(os.path.join(root, f), encoding="utf-8") as fh:
                        for ch in fh.read():
                            if ord(ch) > 126 and not ch.isspace() and unicodedata.category(ch)[0] not in "CZ":
                                found.add(ch)
                except OSError:
                    pass
    return sorted(found, key=ord)


def char_problem(ch, encoding):
    """None when the character is fine, otherwise why not."""
    try:
        ch.encode(encoding or "utf-8")
    except (UnicodeEncodeError, LookupError):
        return "the console cannot show it (%s)" % (encoding or "utf-8")
    cat = unicodedata.category(ch)
    if cat[0] == "C" or unicodedata.combining(ch) or cat in ("Mn", "Me", "Cf"):
        return "control / zero-width character"
    if unicodedata.east_asian_width(ch) in ("W", "F"):
        return "double-width (breaks the layout)"
    return None


def _font_defs(rom):
    """{name: {glyph: [rows]}} for the big-letter fonts: the boot-screen logo and the Tetris title."""
    fonts = {}
    try:
        with open(os.path.join(rom, "boot.q"), encoding="utf-8") as f:
            src = f.read()
        m = re.search(r"let GLYPHS = \{(.*?)\n\}", src, re.S)
        if m:
            fonts["Logo font (boot screen)"] = {"on": "#", "off": " ", "glyphs": {
                g[0]: re.findall(r'"([^"]*)"', g[1]) for g in re.findall(r'"(.)":\s*\[(.*?)\]', m.group(1))}}
    except OSError:
        pass
    try:
        with open(os.path.join(rom, "apps", "tetris.q"), encoding="utf-8") as f:
            src = f.read()
        gl = {}
        for name, body in re.findall(r"let GLYPH_(\w)\s*=\s*\[(.*?)\]", src):
            gl[name] = re.findall(r'"([^"]*)"', body)
        if gl:
            fonts["Tetris title font"] = {"on": "X", "off": ".", "glyphs": gl}
    except OSError:
        pass
    return fonts


def font_problems(font):
    errs = []
    g = font["glyphs"]
    if not g:
        return ["no glyphs found"]
    rows = max(len(v) for v in g.values())
    for k, v in sorted(g.items()):
        if len(v) != rows:
            errs.append("glyph '%s' has %d rows (expected %d)" % (k, len(v), rows))
            continue
        if len({len(r) for r in v}) != 1:
            errs.append("glyph '%s' has rows of different widths" % k)
        if any(c not in (font["on"], font["off"]) for r in v for c in r):
            errs.append("glyph '%s' uses a character that is not '%s' or '%s'" % (k, font["on"], font["off"]))
    return errs


def render_font(font, text):
    """The text drawn big, as a list of lines (█ for set pixels)."""
    g = font["glyphs"]
    rows = max(len(v) for v in g.values())
    out = []
    for r in range(rows):
        line = ""
        for ch in text:
            v = g.get(ch) or g.get(ch.upper())
            if not v or r >= len(v):
                line += "?  "
                continue
            line += "".join("█" if c == font["on"] else " " for c in v[r]) + " "
        out.append(line.rstrip())
    return out


def check(rom, encoding=None):
    """Full check.  -> dict with groups (to draw), problems, fonts (to draw) and totals."""
    enc = encoding or getattr(sys.stdout, "encoding", None) or "utf-8"
    chars = system_chars(rom)
    groups, problems = {}, []
    for ch in chars:
        groups.setdefault(group_of(ch), []).append(ch)
        why = char_problem(ch, enc)
        if why:
            problems.append({"ch": ch, "code": "U+%04X" % ord(ch), "why": why})
    fonts = []
    for name, font in _font_defs(rom).items():
        sample = "QUILL OS" if name.startswith("Logo") else "TETRIS"
        fonts.append({"name": name, "glyphs": len(font["glyphs"]), "errors": font_problems(font),
                      "lines": render_font(font, sample)})
    order = [g[0] for g in GROUPS] + ["Other"]
    return {"encoding": enc, "total": len(chars), "problems": problems,
            "groups": [{"name": n, "chars": "".join(groups[n])} for n in order if n in groups],
            "fonts": fonts, "font_errors": sum(len(f["errors"]) for f in fonts)}
