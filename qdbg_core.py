"""
qdbg_core - helpers for Quill Debugger that have nothing to do with drawing:

  * %USERNAME%  - Windows-style placeholders that work on every machine (expand / make portable)
  * settings    - the Output folder and recent files, stored with %USERNAME% so they move between PCs
  * decompile   - turns the tree inside a .qc file back into readable Quill source
  * highlight   - splits a line of Quill code into coloured pieces
  * file I/O    - safe reading (bad bytes never raise) and atomic writing (a failed save never
                  destroys the old file)
"""
import getpass
import json
import os
import re
import tempfile

IS_WIN = os.name == "nt"

# ============================================================================ %USERNAME% placeholders
_PCT = re.compile(r"%([A-Za-z_][A-Za-z0-9_()]*)%")


def username():
    return os.environ.get("USERNAME") or os.environ.get("USER") or _safe(getpass.getuser, "user")


def _safe(fn, default):
    try:
        return fn()
    except Exception:
        return default


def _lookup(name):
    up = name.upper()
    for k, v in os.environ.items():
        if k.upper() == up:
            return v
    if up == "USERNAME":
        return username()
    if up in ("USERPROFILE", "HOME"):
        return os.path.expanduser("~")
    if up == "DOCUMENTS":
        return os.path.join(os.path.expanduser("~"), "Documents")
    return None


def expand(text):
    """Expand %NAME% placeholders (any case, any OS) and a leading ~.  Unknown names stay as typed."""
    if not text:
        return text
    out = _PCT.sub(lambda m: _lookup(m.group(1)) if _lookup(m.group(1)) is not None else m.group(0), str(text))
    if out.startswith("~"):
        out = os.path.expanduser(out)
    return out


def portable(path):
    """The reverse: replace this user's name inside a path by %USERNAME% so the path works on any PC."""
    if not path:
        return path
    me = username()
    if not me:
        return path
    sep = "\\" if "\\" in path else "/"
    parts = path.split(sep)
    return sep.join("%USERNAME%" if p.lower() == me.lower() else p for p in parts)


# ============================================================================ settings
def settings_path():
    override = os.environ.get("QUILL_DEBUGGER_SETTINGS")
    if override:
        return override
    if IS_WIN:
        base = os.environ.get("APPDATA") or os.path.expanduser("~")
    else:
        base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(base, "QuillDebugger", "settings.json")


def default_output_template():
    if IS_WIN:
        return r"C:\Users\%USERNAME%\Documents\Quill Debugger\Output"
    return "~/Documents/Quill Debugger/Output"


class Settings:
    """Small JSON file. Paths are stored with %USERNAME% in them, never the real user name."""

    def __init__(self):
        self.path = settings_path()
        self.data = {"output_dir": default_output_template(), "recent": []}
        self.load()

    def load(self):
        try:
            with open(self.path, encoding="utf-8") as f:
                d = json.load(f)
            if isinstance(d, dict):
                if isinstance(d.get("output_dir"), str) and d["output_dir"].strip():
                    self.data["output_dir"] = d["output_dir"]
                if isinstance(d.get("recent"), list):
                    self.data["recent"] = [r for r in d["recent"] if isinstance(r, str)][:10]
        except (OSError, ValueError):
            pass

    def save(self):
        try:
            os.makedirs(os.path.dirname(self.path), exist_ok=True)
            write_atomic(self.path, json.dumps(self.data, indent=2).encode("utf-8"))
            return True
        except OSError:
            return False

    @property
    def output_template(self):
        return self.data["output_dir"]

    @property
    def output_dir(self):
        return os.path.abspath(expand(self.data["output_dir"]))

    def set_output(self, text):
        self.data["output_dir"] = portable(text.strip().strip('"'))
        return self.save()

    def add_recent(self, path):
        p = portable(os.path.abspath(path))
        rec = [r for r in self.data["recent"] if r.lower() != p.lower()]
        self.data["recent"] = ([p] + rec)[:10]
        self.save()

    def recent(self):
        return [expand(r) for r in self.data["recent"]]


# ============================================================================ file I/O
def read_text(path):
    """-> (text with \\n line ends, eol string).  Bad bytes become replacement characters."""
    with open(path, "rb") as f:
        raw = f.read()
    text = raw.decode("utf-8-sig", errors="replace")
    eol = "\r\n" if text.count("\r\n") > text.count("\n") / 2 and "\r\n" in text else "\n"
    return text.replace("\r\n", "\n").replace("\r", "\n"), eol


def write_atomic(path, data):
    """Write bytes so that a failure leaves the old file untouched."""
    folder = os.path.dirname(os.path.abspath(path)) or "."
    fd, tmp = tempfile.mkstemp(prefix=".qdbg-", dir=folder)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            try:
                os.fsync(f.fileno())
            except OSError:
                pass
        os.replace(tmp, path)
    except BaseException:
        try:
            os.remove(tmp)
        except OSError:
            pass
        raise


def write_text(path, text, eol="\n"):
    write_atomic(path, text.replace("\n", eol).encode("utf-8"))


# ============================================================================ decompiler (.qc -> source)
_ESC = {"\\": "\\\\", '"': '\\"', "\n": "\\n", "\t": "\\t", "\r": "\\r", "\0": "\\0"}
_CMP = {"==", "!=", "<", ">", "<=", ">="}
OR, AND, NOT, CMP, ADD, MUL, UNARY, POW, POST, ATOM = range(1, 11)


def _num(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if v != v or v in (float("inf"), float("-inf")):
        return "(10 ** 308 * 10 ** 308)"                 # the closest honest spelling of an overflowed constant
    r = repr(v)
    if "e" in r or "E" in r:
        from decimal import Decimal
        r = format(Decimal(r), "f")
    if "." not in r:
        r += ".0"
    return r


def _lit(v):
    if v is None:
        return "nil", ATOM
    if v is True:
        return "true", ATOM
    if v is False:
        return "false", ATOM
    if isinstance(v, str):
        return '"' + "".join(_ESC.get(c, c) for c in v) + '"', ATOM
    t = _num(v)
    return (t, UNARY) if t.startswith("-") else (t, ATOM)


class _Dec:
    def __init__(self):
        self.ind = "    "

    # ---- expressions ----------------------------------------------------------------
    def ex(self, n, need, lvl):
        text, prec = self._ex(n, lvl)
        return text if prec >= need else "(" + text + ")"

    def _ex(self, n, lvl):
        tag = n[0]
        if tag == "lit":
            return _lit(n[1])
        if tag == "var":
            return n[1], ATOM
        if tag == "list":
            return "[" + ", ".join(self.ex(x, 1, lvl) for x in n[1]) + "]", ATOM
        if tag == "dict":
            return "{" + ", ".join(self.ex(k, 1, lvl) + ": " + self.ex(v, 1, lvl) for k, v in n[1]) + "}", ATOM
        if tag == "fn":
            return "fn(" + ", ".join(n[2]) + ") " + self.block(n[3], lvl), ATOM
        if tag == "call":
            return self.ex(n[1], POST, lvl) + "(" + ", ".join(self.ex(a, 1, lvl) for a in n[2]) + ")", POST
        if tag == "index":
            return self.ex(n[1], POST, lvl) + "[" + self.ex(n[2], 1, lvl) + "]", POST
        if tag == "neg":
            return "-" + self.ex(n[1], UNARY, lvl), UNARY
        if tag == "not":
            return "not " + self.ex(n[1], NOT, lvl), NOT
        if tag == "and":
            return self.ex(n[1], AND, lvl) + " and " + self.ex(n[2], NOT, lvl), AND
        if tag == "or":
            return self.ex(n[1], OR, lvl) + " or " + self.ex(n[2], AND, lvl), OR
        if tag == "bin":
            op = n[1]
            if op == "**":
                return self.ex(n[2], POST, lvl) + " ** " + self.ex(n[3], UNARY, lvl), POW
            if op in _CMP:
                return self.ex(n[2], CMP, lvl) + f" {op} " + self.ex(n[3], ADD, lvl), CMP
            if op in ("+", "-"):
                return self.ex(n[2], ADD, lvl) + f" {op} " + self.ex(n[3], MUL, lvl), ADD
            return self.ex(n[2], MUL, lvl) + f" {op} " + self.ex(n[3], UNARY, lvl), MUL
        raise ValueError("unknown expression kind " + repr(tag))

    # ---- statements ------------------------------------------------------------------
    def block(self, stmts, lvl):
        inner = [l for st in stmts for l in self.stmt(st, lvl + 1)]
        return "{\n" + "".join(l + "\n" for l in inner) + self.ind * lvl + "}"

    def stmt(self, st, lvl):
        """-> list of source lines with absolute indentation."""
        lines = self._stmt(st, lvl)
        lines[0] = self.ind * lvl + lines[0]
        return lines

    def _stmt(self, st, lvl):
        tag = st[0]
        if tag == "let":
            val = st[3]
            if val[0] == "fn" and val[1] == st[2]:
                head = "fn " + st[2] + "(" + ", ".join(val[2]) + ") "
                return (head + self.block(val[3], lvl)).split("\n")
            return self.safe(f"let {st[2]} = " + self.ex(val, 1, lvl))
        if tag == "assign":
            return self.safe(self.ex(st[2], POST, lvl) + " = " + self.ex(st[3], 1, lvl))
        if tag == "expr":
            return self.safe(self.ex(st[2], 1, lvl))
        if tag == "if":
            text = "if " + self.ex(st[2], 1, lvl) + " " + self.block(st[3], lvl)
            els = st[4]
            if els is not None:
                if len(els) == 1 and els[0][0] == "if":
                    text += " else " + "\n".join(self._stmt(els[0], lvl))
                else:
                    text += " else " + self.block(els, lvl)
            return text.split("\n")
        if tag == "while":
            return ("while " + self.ex(st[2], 1, lvl) + " " + self.block(st[3], lvl)).split("\n")
        if tag == "for":
            return (f"for {st[2]} in " + self.ex(st[3], 1, lvl) + " " + self.block(st[4], lvl)).split("\n")
        if tag == "return":
            return ["return" if st[2] is None else "return " + self.ex(st[2], 1, lvl)]
        if tag in ("break", "continue"):
            return [tag]
        raise ValueError("unknown statement kind " + repr(tag))

    @staticmethod
    def safe(text):
        # a line that starts with ( [ or - would be glued to the previous statement: a ';' prevents that
        lines = text.split("\n")
        if lines[0][:1] in ("(", "[", "-"):
            lines[0] = ";" + lines[0]
        return lines


def decompile(ast):
    """Source text for a .qc tree. Raises ValueError for a tree it cannot understand."""
    d = _Dec()
    lines = [l for st in ast for l in d.stmt(st, 0)]
    return "\n".join(lines) + ("\n" if lines else "")


# ============================================================================ syntax colouring
KEYWORDS = {"let", "fn", "if", "else", "while", "for", "in", "return", "break", "continue",
            "true", "false", "nil", "and", "or", "not"}
BUILTIN_WORDS = {"print", "len", "range", "push", "pop", "str", "num", "type", "input", "error", "clock",
                 "map", "filter", "reduce", "sort", "keys", "has", "join", "split", "upper", "lower", "abs",
                 "floor", "ceil", "sqrt", "min", "max", "sum", "reverse", "slice", "pi", "round", "log",
                 "log10", "sleep", "numfmt"}
_HL = re.compile(r'''
    (?P<comment>\#.*$)
  | (?P<string>"(?:\\.|[^"\\])*"?)
  | (?P<number>\d+(?:\.\d+)?)
  | (?P<word>[A-Za-z_]\w*)
  | (?P<other>.)
''', re.X)


def highlight(line):
    """-> list of (text, kind) with kind in comment|string|number|keyword|builtin|name|plain."""
    out, pos = [], 0
    while pos < len(line):
        m = _HL.match(line, pos)
        if not m:
            out.append((line[pos:], "plain"))
            break
        kind, text = m.lastgroup, m.group()
        pos = m.end()
        if kind == "word":
            kind = "keyword" if text in KEYWORDS else "builtin" if text in BUILTIN_WORDS else "name"
        elif kind == "other":
            kind = "plain"
        if out and out[-1][1] == kind and kind in ("plain", "name"):
            out[-1] = (out[-1][0] + text, kind)
        else:
            out.append((text, kind))
    return out
