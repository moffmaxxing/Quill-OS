"""
qbrowser - the Search window behind the `search` command.

    Mouse / touch                                  Keyboard
    ------------------------------------------     ------------------------------------------
    click          select a row                    Up/Down/PgUp/PgDn/Home/End   move
    double-click   open: folder -> go inside,      Enter        open
                   .q/.qc -> run, other -> the     Space        tick / untick a file (folder: expand)
                   default Windows program         Delete       delete the ticked / selected files
    [ ] box        tick a file (multi-select)      C / Ctrl+C   copy files      V / Ctrl+V   paste
    ALL / NONE     tick / untick every file        P            copy the file PATH to the clipboard
    COPY / PASTE / DELETE / COPY PATH buttons      /            search box (type to search this folder
    click [+] / [-] to expand a folder                            and everything under it)
    wheel          scroll                          Backspace    up one folder      Esc   close

Every delete asks for a Y/N confirmation.  Files only are deleted / copied.
Status messages: green = success, yellow = warning / cancelled, red = error.

Only characters that exist in the classic OEM console font are used for the interface.
"""
import datetime
import fnmatch
import os
import subprocess
import sys
import time
from collections import deque

import qconsole
import qfiles
import qout
import quill_ui as ui

# classic Windows (NT 4 / 95) palette
C = {
    "title_bg": "#000080", "title_fg": "#ffffff",
    "tool_bg": "#808080", "btn_bg": "#c0c0c0", "btn_fg": "#000000", "btn_on": "#ffff80",
    "danger_bg": "#a00000", "danger_fg": "#ffffff",
    "body_bg": "#c0c0c0", "body_fg": "#000000",
    "sel_bg": "#000080", "sel_fg": "#ffffff", "check_bg": "#a8c8f0",
    "dir_fg": "#000080", "q_fg": "#006000", "qc_fg": "#800080", "dim_fg": "#606060",
    "bar_track": "#808080", "bar_thumb": "#000000",
    "box_bg": "#ffffff", "box_focus": "#ffffc0", "box_fg": "#000000",
    "status_bg": "#000000", "status_fg": "#c0c0c0", "hint_bg": "#404040", "hint_fg": "#e0e0e0",
    # message colours: green = success, yellow = warning, red = error
    "ok": "#55ff55", "warn": "#ffff55", "err": "#ff5555", "info": "#c0c0c0",
}
MIN_COLS, MIN_ROWS = 64, 14
LIST_TOP = 4                       # rows 0..3: title, two toolbars, search box
DOUBLE_CLICK_S = 0.5
MAX_PER_DIR = 2000
BOX_X0 = 10


# ----------------------------------------------------------------------------- file system helpers
def _is_hidden(name, st):
    if os.name == "nt":
        return bool(getattr(st, "st_file_attributes", 0) & 0x2)
    return name.startswith(".")


def scan(path, show_hidden=False):
    """-> (entries, hidden_skipped, truncated). entries: dicts sorted folders-first."""
    entries, skipped, truncated = [], 0, 0
    with os.scandir(path) as it:
        for e in it:
            try:
                is_dir = e.is_dir()
            except OSError:
                is_dir = False
            try:
                st = e.stat()
                size, mtime = st.st_size, st.st_mtime
            except OSError:
                st, size, mtime = None, 0, None
            hidden = _is_hidden(e.name, st) if st is not None else e.name.startswith(".")
            if hidden and not show_hidden:
                skipped += 1
                continue
            if len(entries) >= MAX_PER_DIR:
                truncated += 1
                continue
            entries.append({"path": e.path, "name": e.name, "is_dir": is_dir, "size": size, "mtime": mtime})
    entries.sort(key=lambda d: (not d["is_dir"], d["name"].lower()))
    return entries, skipped, truncated


def match_name(name, query):
    q, n = query.lower(), name.lower()
    if qfiles.has_wildcard(q):
        return fnmatch.fnmatchcase(n, q)
    return q in n


def search(root, query, show_hidden=False, limit=2000, max_scan=40000, seconds=1.0):
    """Breadth-first name search below root. -> (results, incomplete)"""
    results, scanned, t0 = [], 0, time.time()
    pending = deque([root])
    while pending:
        folder = pending.popleft()
        try:
            entries, _, _ = scan(folder, show_hidden)
        except OSError:
            continue
        for e in entries:
            scanned += 1
            if match_name(e["name"], query):
                item = dict(e)
                item["rel"] = os.path.relpath(e["path"], root)
                results.append(item)
                if len(results) >= limit:
                    return results, True
            if e["is_dir"] and not os.path.islink(e["path"]):
                pending.append(e["path"])
        if pending and (scanned >= max_scan or time.time() - t0 > seconds):
            return results, True
    return results, False


def open_external(path):
    """Open with the default program of the OS. -> (ok, message)"""
    name = os.path.basename(path.rstrip("\\/")) or path
    try:
        if os.name == "nt":
            os.startfile(path)                                          # noqa
        elif sys.platform == "darwin":
            subprocess.Popen(["open", path])
        else:
            subprocess.Popen(["xdg-open", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return True, f"Opened {name}"
    except Exception as e:
        return False, f"Cannot open {name}: {getattr(e, 'strerror', None) or e}"


def fmt_size(n):
    if n < 1024:
        return f"{n} B"
    for i, unit in enumerate(("KB", "MB", "GB", "TB"), 1):
        if n < 1024 ** (i + 1) or unit == "TB":
            return f"{n / 1024 ** i:.1f} {unit}"


def fmt_time(t):
    try:
        return datetime.datetime.fromtimestamp(t).strftime("%Y-%m-%d %H:%M")
    except (OSError, OverflowError, ValueError, TypeError):
        return " " * 16


def _clip(s, w):
    return s if len(s) <= w else s[: max(0, w - 3)] + "..."


# ----------------------------------------------------------------------------- plain-text output (like cmd's tree)
def print_tree(path, files=False, ascii_=False, out=None):
    out = out or sys.stdout
    t_mid, t_end, t_bar, t_gap = ("+---", "\\---", "|   ", "    ") if ascii_ else ("├───", "└───", "│   ", "    ")
    counts = {"dirs": 0, "files": 0}
    path = os.path.abspath(path)
    print("Folder PATH listing", file=out)
    print(path, file=out)

    def walk(p, prefix):
        try:
            entries, _, trunc = scan(p, show_hidden=True)
        except OSError:
            print(prefix + "(access denied)", file=out)
            return
        entries = [e for e in entries if e["is_dir"] or files]
        for i, e in enumerate(entries):
            last = i == len(entries) - 1
            print(prefix + (t_end if last else t_mid) + e["name"], file=out)
            if e["is_dir"]:
                counts["dirs"] += 1
                if not os.path.islink(e["path"]):
                    walk(e["path"], prefix + (t_gap if last else t_bar))
            else:
                counts["files"] += 1
        if trunc:
            print(prefix + f"({trunc} more not shown)", file=out)

    walk(path, "")
    print(f"\n{counts['dirs']} folder(s)" + (f", {counts['files']} file(s)" if files else ""), file=out)
    return counts


def print_matches(path, pattern, out=None):
    """Plain-text search: one matching path per line. -> number of matches"""
    out = out or sys.stdout
    results, incomplete = search(os.path.abspath(path), pattern, show_hidden=True, limit=5000,
                                 max_scan=200000, seconds=10)
    for r in sorted(results, key=lambda d: d["rel"].lower()):
        print(r["path"] + (os.sep if r["is_dir"] else ""), file=out)
    return len(results), incomplete


# ----------------------------------------------------------------------------- the window
class Browser:
    def __init__(self, path, mode="tree", show_hidden=False, query=""):
        self.root = os.path.abspath(path)
        self.mode = mode                       # "tree" | "list"
        self.show_hidden = show_hidden
        self.query = query
        self.focus = "list"                    # "list" | "search"
        self.incomplete = False
        self.expanded = set()
        self.checked = set()                   # ticked files (normalised paths)
        self.rows = []
        self.sel = 0
        self.top = 0
        self.msg, self.msg_kind, self.msg_until = "", "info", 0.0
        self.last_click = (-1, 0.0)
        self.size = (80, 25)
        self.buttons = []                      # (x0, x1, y, name)
        self.stats = (0, 0)
        self.dialog = None
        self.rebuild()

    # ---- helpers --------------------------------------------------------------------
    @staticmethod
    def key(path):
        return os.path.normcase(os.path.abspath(path))

    def say(self, text, kind="info", secs=6.0):
        self.msg, self.msg_kind, self.msg_until = text, kind, time.time() + secs

    def cur(self):
        return self.rows[self.sel] if 0 <= self.sel < len(self.rows) else None

    def is_file_row(self, r):
        return r["kind"] == "entry" and not r["is_dir"]

    # ---- data -----------------------------------------------------------------------
    def rebuild(self, keep=None):
        rows = []
        self.incomplete = False
        try:
            if self.query.strip():
                results, self.incomplete = search(self.root, self.query.strip(), self.show_hidden, seconds=0.8)
                results.sort(key=lambda d: d["rel"].lower())
                for e in results:
                    rows.append(dict(e, kind="entry", prefix="", label=e["rel"]))
                if not rows:
                    rows.append(self._note(f'(no matches for "{self.query.strip()}")'))
            elif self.mode == "tree":
                rows.append({"kind": "root", "path": self.root, "name": self.root, "is_dir": True,
                             "prefix": "", "size": 0, "mtime": None})
                self._walk(self.root, "", rows)
            else:
                parent = os.path.dirname(self.root)
                if parent != self.root:
                    rows.append({"kind": "up", "path": parent, "name": "..", "is_dir": True,
                                 "prefix": "", "size": 0, "mtime": None})
                entries, skipped, trunc = scan(self.root, self.show_hidden)
                for e in entries:
                    rows.append(dict(e, kind="entry", prefix=""))
                if trunc:
                    rows.append(self._note(f"({trunc} more not shown)"))
        except OSError as e:
            rows.append(self._note(f"(cannot read folder: {e.strerror})"))
        self.rows = rows
        ents = [r for r in rows if r["kind"] == "entry"]
        self.stats = (sum(1 for r in ents if r["is_dir"]), sum(1 for r in ents if not r["is_dir"]))
        self.sel = 0
        if keep:
            for i, r in enumerate(rows):
                if r.get("path") == keep:
                    self.sel = i
                    break
        self.sel = min(self.sel, max(0, len(rows) - 1))
        self.ensure_visible()

    @staticmethod
    def _note(text, prefix=""):
        return {"kind": "note", "name": text, "is_dir": False, "path": "", "prefix": prefix, "size": 0, "mtime": None}

    def _walk(self, path, prefix, rows):
        if len(rows) > 20000:
            return
        try:
            entries, skipped, trunc = scan(path, self.show_hidden)
        except OSError:
            rows.append(self._note("(access denied)", prefix + "    "))
            return
        for i, e in enumerate(entries):
            last = i == len(entries) - 1 and not trunc
            rows.append(dict(e, kind="entry", prefix=prefix + ("└── " if last else "├── ")))
            if e["is_dir"] and e["path"] in self.expanded:
                self._walk(e["path"], prefix + ("    " if last else "│   "), rows)
        if trunc:
            rows.append(self._note(f"({trunc} more not shown)", prefix + "└── "))

    # ---- geometry --------------------------------------------------------------------
    def list_h(self):
        return max(1, self.size[1] - LIST_TOP - 2)

    def ensure_visible(self):
        h = self.list_h()
        if self.sel < self.top:
            self.top = self.sel
        elif self.sel >= self.top + h:
            self.top = self.sel - h + 1
        self.clamp_top()

    def clamp_top(self):
        self.top = max(0, min(self.top, max(0, len(self.rows) - self.list_h())))

    # ---- drawing ---------------------------------------------------------------------
    def button(self, x, y, label, name, bg=None, fg=None):
        ui.text(x, y, label, fg or C["btn_fg"], bg or C["btn_bg"])
        self.buttons.append((x, x + len(label), y, name))
        return x + len(label) + 1

    def draw(self):
        cols, rows_ = self.size
        ui.rect(0, 0, cols, rows_, C["body_bg"])
        self.buttons = []
        if cols < MIN_COLS or rows_ < MIN_ROWS:
            ui.text(1, 1, _clip(f"Window too small ({cols}x{rows_}); need {MIN_COLS}x{MIN_ROWS}", cols - 2),
                    C["body_fg"], C["body_bg"])
            return
        # title bar
        title = " Quill Search  -  "
        suffix = f'   results for "{self.query.strip()}"' if self.query.strip() else ""
        room = cols - len(title) - len(suffix) - 1
        shown = self.root if len(self.root) <= room else "..." + self.root[-max(1, room - 3):]
        ui.rect(0, 0, cols, 1, C["title_bg"])
        ui.text(0, 0, _clip(title + shown + suffix, cols), C["title_fg"], C["title_bg"])
        # toolbar 1: navigation
        ui.rect(0, 1, cols, 1, C["tool_bg"])
        x = 1
        x = self.button(x, 1, " UP ", "up")
        x = self.button(x, 1, " LIST " if self.mode == "tree" else " TREE ", "mode")
        x = self.button(x, 1, " HIDDEN:on " if self.show_hidden else " HIDDEN:off ", "hidden",
                        bg=C["btn_on"] if self.show_hidden else None)
        self.button(x, 1, " REFRESH ", "refresh")
        self.button(cols - 9, 1, " CLOSE X ", "close", bg=C["danger_bg"], fg=C["danger_fg"])
        # toolbar 2: files
        ui.rect(0, 2, cols, 1, C["tool_bg"])
        x = 1
        x = self.button(x, 2, " ALL ", "all")
        x = self.button(x, 2, " NONE ", "none")
        x = self.button(x, 2, " COPY ", "copy")
        x = self.button(x, 2, " PASTE ", "paste")
        x = self.button(x, 2, " DELETE ", "delete", bg=C["danger_bg"], fg=C["danger_fg"])
        n_ticked = self.visible_ticked()
        info = f"{n_ticked} ticked" + (f"   clipboard: {len(qfiles.clipboard_paths())}" if qfiles.clipboard_paths() else "")
        ui.text(x + 1, 2, _clip(info, cols - x - 2), "#ffffff", C["tool_bg"])
        # search box
        ui.text(1, 3, "Search:", C["body_fg"], C["body_bg"])
        x_path = cols - 12
        x_clear = x_path - 4
        box_w = max(8, x_clear - 1 - BOX_X0)
        focused = self.focus == "search"
        ui.rect(BOX_X0, 3, box_w, 1, C["box_focus"] if focused else C["box_bg"])
        if self.query or focused:
            tail = self.query[-(box_w - 2):] if len(self.query) > box_w - 2 else self.query
            ui.text(BOX_X0, 3, " " + tail + ("_" if focused else ""), C["box_fg"], C["box_focus"] if focused else C["box_bg"])
        else:
            ui.text(BOX_X0, 3, _clip(" click here or press / to search", box_w), C["dim_fg"], C["box_bg"])
        self.search_box = (BOX_X0, BOX_X0 + box_w)
        self.button(x_clear, 3, " X ", "clear")
        self.button(x_path, 3, " COPY PATH ", "copypath")
        # rows
        h = self.list_h()
        width = cols - 1
        for i in range(h):
            idx = self.top + i
            if idx >= len(self.rows):
                break
            self.draw_row(self.rows[idx], LIST_TOP + i, width, idx == self.sel)
        # scrollbar
        total = len(self.rows)
        for i in range(h):
            ui.text(cols - 1, LIST_TOP + i, "░", C["bar_track"], C["body_bg"])
        if total > h:
            th = max(1, h * h // total)
            tp = (h - th) * self.top // max(1, total - h)
            for i in range(th):
                ui.text(cols - 1, LIST_TOP + tp + i, "█", C["bar_thumb"], C["body_bg"])
        # status line (green / yellow / red messages) + hints
        ui.rect(0, rows_ - 2, cols, 1, C["status_bg"])
        if time.time() < self.msg_until:
            status, color = " " + self.msg, C.get(self.msg_kind, C["info"])
        else:
            d, f = self.stats
            if self.query.strip():
                status = f" {len(self.rows) if self.stats != (0, 0) else 0} match(es) for \"{self.query.strip()}\""
                status += "  (list may be incomplete - refine the search)" if self.incomplete else ""
            elif self.mode == "list":
                status = f" {d} folder(s), {f} file(s)"
            else:
                status = f" {len(self.rows)} item(s)"
            cur = self.cur()
            if cur and cur["kind"] == "entry":
                status += "   |   " + cur["name"] + ("" if cur["is_dir"] else "  " + fmt_size(cur["size"]))
            color = C["status_fg"]
        ui.text(0, rows_ - 2, _clip(status, cols), color, C["status_bg"])
        hint = " Dbl-click:open  Space:tick  Del:delete  C:copy  V:paste  P:copy path  /:search  Esc:close"
        ui.rect(0, rows_ - 1, cols, 1, C["hint_bg"])
        ui.text(0, rows_ - 1, _clip(hint, cols - 1), C["hint_fg"], C["hint_bg"])

    def row_colors(self, r, selected):
        if selected:
            return C["sel_fg"], C["sel_bg"]
        bg = C["check_bg"] if (r["kind"] == "entry" and self.key(r["path"]) in self.checked) else C["body_bg"]
        if r["kind"] == "note":
            return C["dim_fg"], bg
        if r["is_dir"]:
            return C["dir_fg"], bg
        ext = os.path.splitext(r["name"])[1].lower()
        if ext == ".q":
            return C["q_fg"], bg
        if ext == ".qc":
            return C["qc_fg"], bg
        return C["body_fg"], bg

    def draw_row(self, r, y, width, selected):
        fg, bg = self.row_colors(r, selected)
        ui.rect(0, y, width, 1, bg)
        if self.is_file_row(r):                                  # tick box (files only)
            ticked = self.key(r["path"]) in self.checked
            ui.text(1, y, "[x]" if ticked else "[ ]", fg, bg)
        flat = bool(self.query.strip()) or self.mode == "list"
        if not flat:                                             # tree
            marker = "   "
            if r["kind"] == "root":
                marker = "[-]"
            elif r["kind"] == "entry" and r["is_dir"]:
                marker = "[-]" if r["path"] in self.expanded else "[+]"
            ui.text(5, y, _clip(r["prefix"] + marker + " " + r["name"], width - 5), fg, bg)
            return
        date_w = 17 if width >= 70 else 0
        size_w = 11
        name_w = width - 5 - size_w - date_w - 1
        if r["kind"] == "up":
            name = "[..] parent folder"
        elif r["kind"] == "note":
            name = r["name"]
        else:
            base = r.get("label") or r["name"]
            name = "[" + base + "]" if r["is_dir"] else base
        size = "" if r["kind"] in ("up", "note") else ("<DIR>" if r["is_dir"] else fmt_size(r["size"]))
        ui.text(5, y, _clip(name, name_w).ljust(name_w), fg, bg)
        ui.text(5 + name_w, y, size.rjust(size_w), fg, bg)
        if date_w and r["kind"] == "entry":
            ui.text(5 + name_w + size_w + 1, y, fmt_time(r["mtime"]), fg, bg)

    # ---- modal Y/N dialog -----------------------------------------------------------------
    def ask(self, title, lines, tone="danger"):
        """Blocking confirmation. Only 'Y' or clicking YES returns True; anything else is No."""
        cols, rows_ = self.size
        while True:
            self.draw()
            w = min(cols - 4, max(44, max(len(l) for l in lines) + 4, len(title) + 6))
            h = len(lines) + 5
            x0, y0 = (cols - w) // 2, max(1, (rows_ - h) // 2)
            head_bg = C["danger_bg"] if tone == "danger" else "#c8a000"
            head_fg = "#ffffff" if tone == "danger" else "#000000"
            ui.rect(x0, y0, w, h, C["body_bg"])
            ui.rect(x0, y0, w, 1, head_bg)
            ui.text(x0 + 1, y0, _clip(title, w - 2), head_fg, head_bg)
            for i, l in enumerate(lines):
                ui.text(x0 + 2, y0 + 2 + i, _clip(l, w - 4), C["body_fg"], C["body_bg"])
            by = y0 + h - 2
            yes_x, no_x = x0 + 4, x0 + 4 + 14
            ui.text(yes_x, by, " YES  (Y) ", "#ffffff", "#006000")
            ui.text(no_x, by, " NO  (N) ", "#ffffff", "#a00000")
            ev = ui.wait()
            if ev is None:
                continue
            if ev["type"] == "resize":
                self.size = (ev["cols"], ev["rows"])
                cols, rows_ = self.size
            elif ev["type"] == "key":
                k = ev["key"]
                if k in ("y", "Y"):
                    return True
                if k in ("n", "N", "esc", "enter", "ctrl-c"):
                    return False
            elif ev["type"] == "click":
                if by == ev["y"] and yes_x <= ev["x"] < yes_x + 10:
                    return True
                if by == ev["y"] and no_x <= ev["x"] < no_x + 9:
                    return False

    @staticmethod
    def _list_names(paths, limit=6):
        lines = [_clip(os.path.basename(p), 60) for p in paths[:limit]]
        if len(paths) > limit:
            lines.append(f"... and {len(paths) - limit} more")
        return lines

    # ---- selection ----------------------------------------------------------------------
    def tick_all(self):
        n = 0
        for r in self.rows:
            if self.is_file_row(r):
                self.checked.add(self.key(r["path"]))
                n += 1
        self.say(f"{n} file(s) ticked" if n else "There are no files to tick here", "ok" if n else "warn")

    def tick_none(self):
        n = self.visible_ticked()
        self.checked.clear()
        self.say(f"Cleared {n} tick(s)" if n else "Nothing was ticked", "ok" if n else "warn")

    def toggle_check(self, r):
        if not self.is_file_row(r):
            return
        k = self.key(r["path"])
        if k in self.checked:
            self.checked.discard(k)
        else:
            self.checked.add(k)

    def file_targets(self):
        """Ticked files that are VISIBLE in the current view, or else the selected file.

        Only what is on screen counts: ticks left in another folder (or inside a collapsed folder)
        are never deleted or copied by accident.
        """
        paths = [r["path"] for r in self.rows
                 if self.is_file_row(r) and self.key(r["path"]) in self.checked and os.path.isfile(r["path"])]
        if paths:
            return paths
        r = self.cur()
        return [r["path"]] if r and self.is_file_row(r) and os.path.isfile(r["path"]) else []

    def visible_ticked(self):
        return sum(1 for r in self.rows if self.is_file_row(r) and self.key(r["path"]) in self.checked)

    # ---- file operations (all go through qfiles) ------------------------------------------------
    def op_delete(self):
        files = self.file_targets()
        if not files:
            self.say("Select or tick a file first (only files can be deleted)", "warn")
            return

        def confirm(paths):
            head = f"Permanently delete {len(paths)} file(s)?" if len(paths) > 1 else "Permanently delete this file?"
            return self.ask("Delete", [head, ""] + self._list_names(paths) + ["", "This cannot be undone."], "danger")
        res = qfiles.delete_files(files, confirm)
        old = self.sel
        for p, _ in res.done:
            self.checked.discard(self.key(p))
        self.rebuild()
        self.sel = min(old, max(0, len(self.rows) - 1))
        self.ensure_visible()
        if res.cancelled:
            self.say("Delete cancelled - nothing was deleted", "warn")
        elif res.errors:
            p, why = res.errors[0]
            self.say(f"Deleted {len(res.done)}, failed {len(res.errors)}: {os.path.basename(p)} - {why}", "err")
        elif res.done:
            self.say(f"Deleted {len(res.done)} file(s)", "ok")
        elif res.skipped:
            self.say(f"{os.path.basename(res.skipped[0][0])} {res.skipped[0][1]}", "warn")

    def op_copy(self):
        files = self.file_targets()
        if not files:
            self.say("Select or tick a file first (only files can be copied)", "warn")
            return
        qfiles.set_clipboard(files)
        self.say(f"Copied {len(files)} file(s). Open the destination folder and press PASTE", "ok")

    def op_paste(self):
        if not qfiles.clipboard_paths():
            self.say("Nothing to paste - copy a file first", "warn")
            return
        r = self.cur()
        dest = r["path"] if r and r["kind"] == "entry" and r["is_dir"] and not self.query.strip() else self.root

        def overwrite(path):
            return self.ask("File already exists", [_clip(path, 60), "", "Replace it with the copied file?"], "warn")
        res = qfiles.paste_files(dest, overwrite)
        keep = res.done[0][0] if res.done else None
        self.rebuild(keep=keep)
        where = os.path.basename(dest.rstrip("\\/")) or dest
        if res.errors:
            p, why = res.errors[0]
            self.say(f"Pasted {len(res.done)}, failed {len(res.errors)}: {why}" + (f" ({os.path.basename(p)})" if p else ""), "err")
        elif res.skipped and not res.done:
            self.say(f"Nothing pasted: {os.path.basename(res.skipped[0][0])} {res.skipped[0][1]}", "warn")
        elif res.done:
            note = res.done[0][1] if len(res.done) == 1 else "all verified" if all("verified" in n for _, n in res.done) else ""
            extra = f", {len(res.skipped)} skipped" if res.skipped else ""
            self.say(f"Pasted {len(res.done)} file(s) into {where} ({note}){extra}".replace(" ()", ""), "warn" if res.skipped else "ok")

    def op_copy_path(self):
        files = self.file_targets()
        if files:
            paths = files
        else:
            r = self.cur()
            paths = [r["path"]] if r and r["kind"] in ("entry", "root", "up") and r.get("path") else [self.root]
        ok, how = qconsole.copy_text("\n".join(paths))
        if ok:
            self.say(("Copied path to the clipboard: " + _clip(paths[0], 60)) if len(paths) == 1
                     else f"Copied {len(paths)} paths to the clipboard", "ok")
        else:
            self.say(f"Could not copy the path: {how}", "err")

    # ---- navigation ----------------------------------------------------------------------
    def enter(self, path, keep=None):
        try:
            os.chdir(path)
        except OSError as e:
            self.say(f"Cannot open folder: {e.strerror}", "err")
            return False
        self.root = os.path.abspath(path)
        self.expanded = set()
        self.checked.clear()
        self.query = ""
        self.focus = "list"
        self.top = 0
        self.rebuild(keep)
        return True

    def go_up(self):
        parent = os.path.dirname(self.root)
        if parent == self.root:
            self.say("Already at the top of this drive", "warn")
            return
        self.enter(parent, keep=self.root)

    def toggle(self, row):
        if row["kind"] != "entry" or not row["is_dir"]:
            return
        if row["path"] in self.expanded:
            self.expanded.discard(row["path"])
        else:
            self.expanded.add(row["path"])
        self.rebuild(keep=row["path"])

    def open_row(self, row):
        """-> None, or ("run", path)"""
        kind = row["kind"]
        if kind == "up":
            self.go_up()
        elif kind == "root":
            self.say("This is the folder you are browsing (use UP or Backspace to go higher)", "warn")
        elif kind == "note":
            return None
        elif row["is_dir"]:
            self.enter(row["path"])
        else:
            ext = os.path.splitext(row["name"])[1].lower()
            if ext in (".q", ".qc"):
                return ("run", row["path"])
            ok, text = open_external(row["path"])
            self.say(text, "ok" if ok else "err")
        return None

    def set_mode(self, mode):
        self.mode = mode
        self.rebuild()

    def set_query(self, text):
        self.query = text
        self.rebuild()
        self.top = 0

    # ---- events ----------------------------------------------------------------------------
    def toolbar(self, name):
        if name == "close":
            return "close"
        if name == "up":
            self.go_up()
        elif name == "mode":
            self.set_mode("list" if self.mode == "tree" else "tree")
        elif name == "hidden":
            self.show_hidden = not self.show_hidden
            r = self.cur()
            self.rebuild(keep=r.get("path") if r else None)
        elif name == "refresh":
            r = self.cur()
            self.rebuild(keep=r.get("path") if r else None)
            self.say("Refreshed", "ok")
        elif name == "all":
            self.tick_all()
        elif name == "none":
            self.tick_none()
        elif name == "copy":
            self.op_copy()
        elif name == "paste":
            self.op_paste()
        elif name == "delete":
            self.op_delete()
        elif name == "copypath":
            self.op_copy_path()
        elif name == "clear":
            self.set_query("")
            self.focus = "list"
        return None

    def on_click(self, x, y):
        cols = self.size[0]
        if y in (1, 2, 3):
            for x0, x1, by, name in self.buttons:
                if by == y and x0 <= x < x1:
                    return self.toolbar(name)
            if y == 3 and self.search_box[0] <= x < self.search_box[1]:
                self.focus = "search"
            return None
        h = self.list_h()
        if not (LIST_TOP <= y < LIST_TOP + h):
            return None
        self.focus = "list"
        if x == cols - 1 and len(self.rows) > h:               # scrollbar track: page up / down
            th = max(1, h * h // len(self.rows))
            tp = LIST_TOP + (h - th) * self.top // max(1, len(self.rows) - h)
            self.top += -h if y < tp else (h if y >= tp + th else 0)
            self.clamp_top()
            return None
        idx = self.top + (y - LIST_TOP)
        if idx >= len(self.rows):
            return None
        row = self.rows[idx]
        self.sel = idx
        if self.is_file_row(row) and 1 <= x < 4:                # the [ ] tick box
            self.toggle_check(row)
            self.last_click = (-1, 0.0)
            return None
        flat = bool(self.query.strip()) or self.mode == "list"
        if not flat and row["kind"] == "entry" and row["is_dir"] \
                and 5 + len(row["prefix"]) <= x < 5 + len(row["prefix"]) + 3:   # the [+] / [-] marker
            self.toggle(row)
            self.last_click = (-1, 0.0)
            return None
        now = time.time()
        last_idx, last_t = self.last_click
        if last_idx == idx and now - last_t <= DOUBLE_CLICK_S:
            self.last_click = (-1, 0.0)
            return self.open_row(row)
        self.last_click = (idx, now)
        return None

    def key_search(self, key):
        if key == "esc":
            if self.query:
                self.set_query("")
            self.focus = "list"
        elif key in ("enter", "down", "tab"):
            self.focus = "list"
        elif key == "backspace":
            if self.query:
                self.set_query(self.query[:-1])
        elif key == "ctrl-u":
            self.set_query("")
        elif len(key) == 1 and ord(key) >= 32 and len(self.query) < 80:
            self.set_query(self.query + key)
        return None

    def on_key(self, key):
        if self.focus == "search":
            return self.key_search(key)
        h = self.list_h()
        n = len(self.rows)
        if key == "esc":
            if self.query:
                self.set_query("")
                return None
            return "close"
        if key in ("q", "Q"):
            return "close"
        if key in ("/", "ctrl-f"):
            self.focus = "search"
            return None
        if key == "up":
            self.sel = max(0, self.sel - 1)
        elif key == "down":
            self.sel = min(n - 1, self.sel + 1)
        elif key == "pageup":
            self.sel = max(0, self.sel - h)
        elif key == "pagedown":
            self.sel = min(n - 1, self.sel + h)
        elif key == "home":
            self.sel = 0
        elif key == "end":
            self.sel = n - 1
        elif key == "enter" and self.rows:
            return self.open_row(self.rows[self.sel])
        elif key in ("backspace", "u"):
            if self.query:
                self.set_query("")
            else:
                self.go_up()
            return None
        elif key == "delete":
            self.op_delete()
        elif key in ("c", "C", "ctrl-c"):
            self.op_copy()
        elif key in ("v", "V", "ctrl-v"):
            self.op_paste()
        elif key in ("p", "P"):
            self.op_copy_path()
        elif key in ("a", "A", "ctrl-a"):
            self.tick_all()
        elif key in ("n", "N"):
            self.tick_none()
        elif key == " " and self.rows:
            row = self.rows[self.sel]
            if self.is_file_row(row):
                self.toggle_check(row)
            elif row["kind"] == "entry" and row["is_dir"] and not self.query.strip() and self.mode == "tree":
                self.toggle(row)
        elif key == "right" and self.rows and self.mode == "tree" and not self.query.strip():
            row = self.rows[self.sel]
            if row["kind"] == "entry" and row["is_dir"] and row["path"] not in self.expanded:
                self.toggle(row)
        elif key == "left" and self.rows and self.mode == "tree" and not self.query.strip():
            row = self.rows[self.sel]
            if row["kind"] == "entry" and row["is_dir"] and row["path"] in self.expanded:
                self.toggle(row)
        elif key in ("t", "T"):
            self.set_mode("list" if self.mode == "tree" else "tree")
            return None
        elif key in ("h", "H"):
            return self.toolbar("hidden")
        elif key in ("r", "R"):
            return self.toolbar("refresh")
        self.ensure_visible()
        return None

    # ---- main loop -----------------------------------------------------------------------------
    def run(self):
        """Show the window. Returns None when closed, or ("run", path) when a program should be run."""
        cols, rows_ = ui.begin(MIN_COLS, MIN_ROWS)
        self.size = (cols, rows_)
        failures = 0
        try:
            while True:
                try:
                    self.clamp_top()
                    self.draw()
                    ev = ui.wait()
                    if ev is None:
                        continue
                    kind = ev["type"]
                    action = None
                    if kind == "resize":
                        self.size = (ev["cols"], ev["rows"])
                        self.ensure_visible()
                        continue
                    if time.time() >= self.msg_until:
                        self.msg = ""
                    if kind == "click":
                        action = self.on_click(ev["x"], ev["y"])
                    elif kind == "wheel":
                        self.top += ev["delta"] * 3
                        self.clamp_top()
                    elif kind == "key":
                        action = self.on_key(ev["key"])
                    failures = 0
                    if action == "close":
                        return None
                    if isinstance(action, tuple):
                        return action
                except ui.UIError:
                    raise
                except Exception as e:                       # an unexpected problem must not close the window
                    failures += 1
                    qout.log_exception("search window", e)
                    self.say(f"Error: {type(e).__name__}: {e}", "err", 8.0)
                    if failures >= 5:                        # stuck in a loop of failures: leave cleanly
                        return None
        finally:
            ui.end()
