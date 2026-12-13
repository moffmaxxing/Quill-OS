"""qhtml - the HTML / CSS / JavaScript dictionary behind Auto Complete and the Insert tool in the Editor (website files).

The dictionary is compressed in the read-only /system folder (osimage/system/dict/html.z) and decompressed the first time
it is used in a session.  The work is done here in Python; Quill code only asks.
"""
import re
import time
import zlib

_NAME = r"[A-Za-z][A-Za-z0-9-]*"
_FIELD = re.compile(r"%\{([^{}|@]*)(?:\|([^{}@]*))?(?:@(\w+))?\}")
_TOKEN = re.compile(r"<!--.*?-->|<(/?)(" + _NAME + r")\b[^<>]*?(/?)>", re.S)
VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}
KINDS = {".html": "html", ".htm": "html", ".css": "css", ".js": "js", ".qav": "qav", ".qsp": "qsp", ".qm3": "qm3"}
CATS = {"html": None, "css": ("Code: CSS",), "js": ("Code: JavaScript",)}


def kind_of(path):
    p = str(path).lower()
    for ext, k in KINDS.items():
        if p.endswith(ext):
            return k
    return ""


class Html:
    def __init__(self, path):
        self.path = path
        self.loaded = False
        self.error = ""
        self.tags, self.attrs, self.ents, self.css, self.phrases = [], [], [], [], []
        self._files = {}                      # project folder -> (time, [names])

    def load(self):
        if self.loaded:
            return True
        try:
            raw = zlib.decompress(open(self.path, "rb").read()).decode("utf-8")
        except Exception as e:
            self.error = "%s: %s" % (type(e).__name__, e)
            return False
        for line in raw.split("\n"):
            p = line.split("|")
            if not p or not p[0]:
                continue
            k = p[0]
            if k == "T" and len(p) >= 4:
                tpl = (p[4] if len(p) > 4 else "").replace("\\n", "\n")
                self.tags.append((p[1], p[2], p[3] == "1", tpl))
            elif k == "A" and len(p) >= 4:
                vals = [v.replace("\x00", ",") for v in (p[4].replace("\\,", "\x00").split(",") if len(p) > 4 and p[4] else [])]
                self.attrs.append((p[1], None if p[2] == "*" else set(p[2].split(",")), p[3] == "1", vals))
            elif k == "E" and len(p) >= 3:
                self.ents.append((p[1], p[2]))
            elif k == "C" and len(p) >= 2:
                self.css.append(p[1])
            elif k == "P" and len(p) >= 5:
                self.phrases.append((p[1], p[2], p[3], "|".join(p[4:]).replace("\\n", "\n")))
        self.loaded = True
        return True

    # ---- templates ----
    @staticmethod
    def fields(tpl):
        """What the Insert tool must ask for: [[label, default, kind], ...] (each label once)."""
        out, seen = [], set()
        for m in _FIELD.finditer(tpl):
            lab = m.group(1)
            if lab not in seen:
                seen.add(lab)
                out.append([lab, m.group(2) or "", m.group(3) or ""])
        return out

    @staticmethod
    def fill(tpl, values, indent=0):
        """Fills a template.  -> [text, cursor_row, cursor_col]  (continuation lines get the current indent)."""
        values = values or {}

        def sub(m):
            lab = m.group(1)
            v = values.get(lab)
            return str(v) if v is not None else (m.group(2) or "")
        txt = _FIELD.sub(sub, tpl)
        pad = " " * int(indent)
        lines = txt.split("\n")
        txt = "\n".join([lines[0]] + [pad + ln for ln in lines[1:]])
        at = txt.find("$0")
        if at < 0:
            at = len(txt)
        else:
            txt = txt.replace("$0", "", 1)
        txt = txt.replace("$0", "")
        before = txt[:at]
        row = before.count("\n")
        col = len(before) - (before.rfind("\n") + 1)
        return [txt, row, col]

    def catalog(self, kind):
        """[[category, [[title, trigger, template], ...]], ...] for the Insert tool."""
        allow = CATS.get(kind)
        cats = []
        for cat, trig, title, tpl in self.phrases:
            if allow is not None and cat not in allow:
                continue
            for c in cats:
                if c[0] == cat:
                    c[1].append([title, trig, tpl])
                    break
            else:
                cats.append([cat, [[title, trig, tpl]]])
        if kind == "html":                       # tags and entities as two more categories
            cats.append(["HTML tags", [["<%s>  %s" % (t[0], t[1]), t[0], self._tag_tpl(t)] for t in self.tags]])
            cats.append(["Special characters", [["&%s;  %s" % e, e[0], "&%s;" % e[0]] for e in self.ents]])
        elif kind == "css":
            cats.append(["CSS properties", [[c, c, c + ": $0;"] for c in self.css]])
        return cats

    @staticmethod
    def _tag_tpl(t):
        name, _desc, void, tpl = t
        if tpl:
            return tpl
        return "<%s>$0" % name if void else "<%s>$0</%s>" % (name, name)

    # ---- the open-tag stack (for closing tags) ----
    @staticmethod
    def open_tags(text):
        stack = []
        for m in _TOKEN.finditer(text[-20000:]):
            if m.group(0).startswith("<!--"):
                continue
            closing, name, selfclose = m.group(1), m.group(2).lower(), m.group(3)
            if closing:
                if name in stack:
                    while stack and stack.pop() != name:
                        pass
            elif name not in VOID and not selfclose:
                stack.append(name)
        return stack

    # ---- project file names (for src= / href= values) ----
    def file_names(self, provider, folder):
        if not folder:
            return []
        t = self._files.get(folder)
        if t is None or time.time() - t[0] > 5:
            try:
                names = provider(folder)
            except Exception:
                names = []
            t = (time.time(), names)
            self._files[folder] = t
        return t[1]

    # ---- Auto Complete ----
    def complete(self, kind, lines, cy, cx, provider=None, folder="", limit=8):
        """-> [start_col, [[label, template], ...]]  (empty list when there is nothing to offer)."""
        if not self.loaded or kind not in ("html", "css", "js") or cy >= len(lines):
            return [0, []]
        line = lines[cy][:cx]
        if kind == "html":
            r = self._html(line, lines, cy, provider, folder, limit)
            if r is not None:
                return r
        elif kind == "css":
            m = re.search(r"(?:^|[{;\s])([a-z-]+)$", line)
            if m and not re.search(r":\s*[^;{]*$", line[:m.start(1)]) and "(" not in line:
                pre = m.group(1)
                items = [[c, c + ": $0;"] for c in self.css if c.startswith(pre) and c != pre][:limit]
                if items:
                    return [m.start(1), items]
        return self._phrases(kind, line, limit)

    def _phrases(self, kind, line, limit):
        m = re.search(r"([A-Za-z][A-Za-z0-9]*)$", line)
        if not m or len(m.group(1)) < 2 or line[:m.start(1)].strip():
            return [0, []]                                  # phrases only start at the beginning of a line
        pre = m.group(1).lower()
        allow = CATS.get(kind)
        items = []
        for cat, trig, title, tpl in self.phrases:
            if allow is not None and cat not in allow:
                continue
            if trig.startswith(pre):
                items.append(["%s  %s" % (trig, title), tpl])
        return [m.start(1), items[:limit]]

    def _html(self, line, lines, cy, provider, folder, limit):
        i, j = line.rfind("<"), line.rfind(">")
        if i > j:                                            # inside a tag
            seg = line[i + 1:]
            if re.fullmatch(r"/?[A-Za-z0-9-]*", seg):
                if seg.startswith("/"):
                    pre = seg[1:].lower()
                    above = "\n".join(lines[max(0, cy - 400):cy]) + "\n" + line[:i]
                    names = []
                    for n in reversed(self.open_tags(above)):
                        if n not in names and n.startswith(pre):
                            names.append(n)
                    return [i, [["</%s>" % n, "</%s>$0" % n] for n in names[:limit]]]
                pre = seg.lower()
                items = [["<%s>  %s" % (t[0], t[1]), self._tag_tpl(t)] for t in self.tags if t[0].startswith(pre)]
                return [i, items[:limit]]
            tag = re.match(_NAME, seg)
            if not tag:
                return [0, []]
            tag = tag.group(0).lower()
            rest = seg[len(tag):]
            m = re.search(r"([\w:-]+)\s*=\s*(['\"])([^'\"]*)$", rest)
            if m:
                name, val = m.group(1).lower(), m.group(3)
                return [len(line) - len(val), self._values(tag, name, val, provider, folder, limit)]
            mp = re.search(r"(?:^|\s)([\w:-]*)$", rest)
            if not mp or (rest and not rest[-1:].isspace() and not mp.group(1)):
                return [0, []]
            pre = mp.group(1).lower()
            used = set(re.findall(r"([\w:-]+)\s*=", rest)) | set(re.findall(r"\s([\w:-]+)(?=\s|$)", rest[:len(rest) - len(pre)]))
            items = []
            for name, tags, boolean, vals in self.attrs:
                if name in used or not name.startswith(pre):
                    continue
                if tags is not None and tag not in tags:
                    continue
                items.append([name if boolean else name + "=''", name if boolean else ("%s='$0'" % name)])
            return [len(line) - len(pre), items[:limit]]
        m = re.search(r"&([A-Za-z0-9]*)$", line)
        if m:
            pre = m.group(1).lower()
            items = [["&%s;  %s" % (n, c), "&%s;" % n] for n, c in self.ents if n.lower().startswith(pre)]
            return [m.start(), items[:limit]]
        return None

    def _values(self, tag, attr, prefix, provider, folder, limit):
        out = []
        pre = prefix.lower()
        for name, tags, boolean, vals in self.attrs:
            if name == attr:
                out += [[v, v] for v in vals if v.lower().startswith(pre)]
                break
        if attr in ("src", "href", "poster", "srcset", "data", "action"):
            for f in self.file_names(provider, folder):
                if f.lower().startswith(pre) or ("/" + f.lower()).startswith(pre):
                    out.append([f, f])
        return out[:limit]
