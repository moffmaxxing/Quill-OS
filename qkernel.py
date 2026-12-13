"""qkernel - the Quill OS KERNEL CONSOLE.

A small, separate terminal that is built into the program itself (it is a Python module bundled inside QuillOS.exe).
It does NOT use /system, the virtual disk, boot.q or any Quill code to run, so it still opens when those are missing,
damaged or crashing.  Open it with:

    kernel                   typed in the Quill OS terminal
    Ctrl + K                 on the blue KERNEL PANIC screen
    QuillOS.exe --kernel     from the command line (the system is not started)

It can explain a panic in detail (which function and line, which Python objects and their memory addresses), check
the core files and the disk image, show memory, and restart or stop the system.  It asks for the System password first
(read straight from the disk image).  It never runs arbitrary code and it cannot read or change raw memory.

Standard library only.
"""
import gc
import importlib.util
import json
import os
import platform
import sys
import time
import traceback
import zlib

import quill_ui as ui

BG = "#000000"
FG = "#c0c0c0"
HEAD = "#00ffff"
OK = "#00ff00"
BAD = "#ff5050"
WARN = "#ffff00"
DIM = "#808080"
ADDR = "#ff80ff"

BUNDLED = ["quill", "quill_ui", "quillos", "qkernel", "qout", "qstats", "qaudio", "qconsole", "qdbg_core", "qsound", "qusb",
           "qchars", "qsingle", "qhtml", "qpaint", "qsite", "qspell", "qbrowser", "qfiles", "quillc"]

LAST = {"record": None, "exc": None}          # the most recent panic of this run (live objects are kept for  frame / inspect)


# ============================================================================================ panic records
def _short(obj, n=80):
    try:
        s = repr(obj)
    except Exception:
        s = "<unprintable " + type(obj).__name__ + ">"
    s = s.replace("\n", " ")
    return s if len(s) <= n else s[:n - 3] + "..."


def _hex(n):
    return "0x%016X" % n


def classify(exc_type, msg):
    """Plain-language guess at the cause, and what to try."""
    t, m = exc_type, (msg or "").lower()
    if "memory" in t.lower() or "out of memory" in m:
        return ("The program ran out of memory.", "Close other programs, then use  mem  and  objects  to see what is using it.")
    if "recursion" in t.lower() or "stack" in m:
        return ("Something called itself too many times (a stack overflow).", "Use  trace  to see the repeating function.")
    if "disk" in t.lower() or "disk image" in m or "checksum" in m or "zlib" in m:
        return ("The virtual disk image is damaged or unreadable.", "Run  disk check.  If you made a  disk backup  earlier, use  disk restore.")
    if "boot.q" in m or "system files" in m or isinstance(t, str) and t in ("FileNotFoundError",):
        return ("A core system file is missing or has a mistake in it.", "Run  check  to test every core file.  Re-extracting QuillOS.zip restores /system.")
    if "permission" in t.lower() or "oserror" in t.lower():
        return ("The operating system refused to read or write a file.", "Check that the QuillOS folder and the data folder are not locked or read-only.")
    if "quillerror" in t.lower() or "line " in m:
        return ("A Quill program (the desktop or an app) hit a mistake it could not handle.", "Use  trace  and  log  to find which program; a restart usually clears it.")
    if "zerodivision" in t.lower() or "keyerror" in t.lower() or "typeerror" in t.lower() or "valueerror" in t.lower() or "attributeerror" in t.lower() or "indexerror" in t.lower():
        return ("A bug inside the kernel's Python code.", "Use  trace  to see the exact line, and send the error log to the developer.")
    return ("An unexpected error.", "Use  trace  and  log  for details, then  reboot.")


def make_record(exc, kernel=None, where="kernel"):
    """Build the panic record (JSON-safe) for the console; keeps the live exception for  frame  and  inspect."""
    rec = {"time": time.strftime("%Y-%m-%d %H:%M:%S"), "where": where, "type": type(exc).__name__,
           "message": str(exc)[:500], "frames": [], "extra": {}}
    try:
        rec["name"] = getattr(exc, "name", "")
        if rec["name"]:
            rec["type"] = rec["name"] + " (test)"
        if hasattr(exc, "line") and hasattr(exc, "msg"):
            rec["quill_line"] = exc.line
            rec["message"] = "line %s: %s" % (exc.line, exc.msg)
    except Exception:
        pass
    tb = getattr(exc, "__traceback__", None)
    while tb is not None:
        f = tb.tb_frame
        loc = []
        try:
            for k, v in list(f.f_locals.items())[:14]:
                loc.append({"name": k, "type": type(v).__name__, "addr": _hex(id(v)), "value": _short(v)})
        except Exception:
            pass
        rec["frames"].append({"file": f.f_code.co_filename, "line": tb.tb_lineno, "func": f.f_code.co_name,
                              "code_addr": _hex(id(f.f_code)), "frame_addr": _hex(id(f)), "locals": loc})
        tb = tb.tb_next
    try:
        rec["trace_text"] = "".join(traceback.format_exception(type(exc), exc, exc.__traceback__))[-6000:]
    except Exception:
        rec["trace_text"] = ""
    cause, fix = classify(rec["type"], rec["message"])
    rec["cause"], rec["fix"] = cause, fix
    try:
        import qstats
        rec["extra"]["process_memory"] = qstats._process_memory()
    except Exception:
        pass
    try:
        if kernel is not None:
            rec["extra"]["user"] = getattr(kernel, "user", "")
            rec["extra"]["apps_running"] = [(p.pid, p.name) for p in list(kernel.procs.values())][:30]
            rec["extra"]["uptime_s"] = int(time.time() - getattr(kernel, "boot_time", time.time()))
    except Exception:
        pass
    LAST["record"], LAST["exc"] = rec, exc
    return rec


def save_record(rec, folder):
    try:
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, "lastpanic.json"), "w", encoding="utf-8") as f:
            json.dump(rec, f)
    except Exception:
        pass


def load_record(folder):
    try:
        with open(os.path.join(folder, "lastpanic.json"), encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return None


# ============================================================================================ reading the disk
def _read_image(path):
    with open(path, "rb") as f:
        raw = f.read()
    return json.loads(zlib.decompress(raw).decode("utf-8"))


def _node(root, parts):
    n = root
    for p in parts:
        n = n["c"][p]
    return n


def password_state(disk, hash_pw):
    """('none', None) no System password;  ('ok', hash);  ('unknown', None) the store can not be read."""
    try:
        obj = _read_image(disk)
        text = _node(obj["root"], ["systemconfig", "passwd"])["d"]
    except FileNotFoundError:
        return "unknown", None
    except Exception:
        return "unknown", None
    for line in text.split("\n"):
        p = line.split(":")
        if len(p) >= 2 and p[0].lower() == "system":
            return ("ok", p[1]) if p[1] else ("none", None)
    return "none", None


# ============================================================================================ the console
class Console:
    def __init__(self, ctx):
        self.ctx = ctx
        self.lines = []            # (text, colour)
        self.scroll = 0
        self.inp = ""
        self.hist = []
        self.hi = 0
        self.result = None
        self.prompt = "kernel> "
        self.unlocked = False
        self.rec = ctx.get("record") or LAST["record"] or load_record(ctx["data_dir"])
        self.dirty = True
        self.ac_focus = False      # the Auto Complete box has the keyboard (Tab)
        self.ac_sel = 0

    # ---- output
    def say(self, text="", col=FG):
        try:
            w = max(40, ui.size()[0] - 2)
        except Exception:
            w = 100
        for ln in str(text).split("\n"):
            while len(ln) > w:
                self.lines.append((ln[:w], col))
                ln = "   " + ln[w:]
            self.lines.append((ln, col))
        self.scroll = 0
        if len(self.lines) > 3000:
            del self.lines[:1000]

    def draw(self, mask=False):
        cols, rows = ui.size()
        ui.rect(0, 0, cols, rows, BG)
        ui.text(0, 0, (" QUILL OS KERNEL CONSOLE  -  v%s  -  %s " % (self.ctx["version"], self.ctx["mode"])).ljust(cols)[:cols], "#000000", HEAD)
        avail = rows - 3
        end = len(self.lines) - self.scroll
        start = max(0, end - avail)
        for i, (t, c) in enumerate(self.lines[start:end]):
            ui.text(0, 1 + i, t[:cols], c, BG)
        shown = ("*" * len(self.inp)) if mask else self.inp
        line = self.prompt + shown
        if len(line) > cols - 2:
            line = line[-(cols - 2):]
        ui.text(0, rows - 1, line, "#ffffff", BG)
        ui.text(min(len(line), cols - 1), rows - 1, "_", OK, BG)
        if not mask:
            self.draw_ac(cols, rows)
        if self.scroll:
            ui.text(max(0, cols - 22), rows - 2, " (scrolled: PageDown) ", "#000000", WARN)
        else:
            ui.text(0, rows - 2, "Tab = Auto Complete   PgUp/PgDn scroll   Up/Down history   type  help", DIM, BG)
        ui.flush()

    def read_line(self, prompt, mask=False):
        old = self.prompt
        self.prompt, self.inp, self.hi = prompt, "", len(self.hist)
        try:
            while True:
                self.draw(mask)
                ev = ui.wait(400)
                if not ev:
                    continue
                if ev["type"] == "resize":
                    continue
                if ev["type"] == "wheel":
                    self.scroll = max(0, min(len(self.lines), self.scroll + (3 if ev.get("delta", 0) < 0 else -3)))
                    continue
                if ev["type"] != "key":
                    continue
                k = ev["key"]
                if self.ac_focus and not mask:
                    items = self.ac_items()[1]
                    if not items:
                        self.ac_focus = False
                    elif k == "up":
                        self.ac_sel = (self.ac_sel - 1) % len(items)
                        continue
                    elif k == "down":
                        self.ac_sel = (self.ac_sel + 1) % len(items)
                        continue
                    elif k == "enter":
                        self.ac_accept(items[min(self.ac_sel, len(items) - 1)])
                        continue
                    elif k in ("esc", "tab"):
                        self.ac_focus = False
                        continue
                    else:
                        self.ac_focus = False
                if k == "enter":
                    s = self.inp
                    if not mask and s.strip():
                        self.hist.append(s)
                    return s
                if k == "esc":
                    self.inp = ""
                elif k == "backspace":
                    self.inp = self.inp[:-1]
                elif k == "up" and not mask and self.hist:
                    self.hi = max(0, self.hi - 1)
                    self.inp = self.hist[self.hi]
                elif k == "down" and not mask and self.hist:
                    self.hi = min(len(self.hist), self.hi + 1)
                    self.inp = self.hist[self.hi] if self.hi < len(self.hist) else ""
                elif k == "tab" and not mask:
                    self.tab_complete()
                elif k == "pageup":
                    self.scroll = min(max(0, len(self.lines) - 5), self.scroll + 10)
                elif k == "pagedown":
                    self.scroll = max(0, self.scroll - 10)
                elif k == "ctrl-l":
                    self.lines = []
                elif k == "ctrl-c":
                    self.inp = ""
                elif len(k) == 1 and k >= " ":
                    self.inp += k
        finally:
            self.prompt = old

    # ---- auto complete
    COMMANDS = ["help", "panic", "why", "diag", "trace", "frame", "addr", "inspect", "mem", "memory", "objects", "check", "disk",
                "log", "ps", "info", "ver", "sync", "clear", "cls", "history", "ls", "dir", "reboot", "restart", "shutdown",
                "halt", "poweroff", "exit", "quit", "resume"]
    SUBS = {"disk": ["check", "backup", "restore"]}

    def _paths(self, text):
        """names inside the folder that  text  points into (read only view of the saved disk image)"""
        t = text.replace("\\", "/")
        head, _, tail = t.rpartition("/")
        folder = [p for p in head.split("/") if p]
        try:
            n = _node(_read_image(self.ctx["disk"])["root"], folder)
        except Exception:
            return head, []
        if n.get("t") != "d":
            return head, []
        out = []
        for name in sorted(n["c"]):
            if name.lower().startswith(tail.lower()):
                out.append(name + ("/" if n["c"][name].get("t") == "d" else ""))
        return head, out

    def completions(self, inp):
        """(start index of the word being completed, [full words that fit])"""
        parts = inp.split(" ")
        word = parts[-1]
        start = len(inp) - len(word)
        if len(parts) == 1:
            return start, [c for c in self.COMMANDS if c.startswith(word.lower())]
        cmd = parts[0].lower()
        if len(parts) == 2 and cmd in self.SUBS:
            return start, [c for c in self.SUBS[cmd] if c.startswith(word.lower())]
        if cmd in ("ls", "dir") and len(parts) == 2:
            head, names = self._paths(word)
            base = (head + "/") if "/" in word.replace("\\", "/") else ""
            if word.startswith("/") and not base:
                base = "/"
            return start, [base + n for n in names]
        if cmd == "frame" and len(parts) == 2:
            n = len((self.rec or {}).get("frames") or [])
            return start, [str(i) for i in range(n) if str(i).startswith(word)]
        if cmd in ("addr", "inspect") and len(parts) == 2:
            adds = []
            for f in (self.rec or {}).get("frames") or []:
                for k in ("code_addr", "frame_addr"):
                    if f.get(k) and f[k] not in adds:
                        adds.append(f[k])
            return start, [a for a in adds if a.lower().startswith(word.lower())]
        return start, []

    @staticmethod
    def _subseq(p, n):
        i = 0
        for c in n:
            if i < len(p) and c == p[i]:
                i += 1
        return i == len(p)

    def ac_items(self):
        """(where the word being typed starts, the words to offer - at most 8).  Like the terminal's menu, the first word
        is matched by 'starts with', then 'contains', then 'letters in order'."""
        inp = self.inp
        if not inp.strip():
            return 0, []
        start, c = self.completions(inp)
        if " " not in inp:
            p = inp.lower()
            pre = sorted(x for x in self.COMMANDS if x.startswith(p))
            cont = sorted(x for x in self.COMMANDS if p in x and not x.startswith(p))
            sub = sorted(x for x in self.COMMANDS if len(p) >= 2 and p not in x and self._subseq(p, x))
            c = pre + cont + sub
        if len(c) == 1 and c[0].lower() == inp[start:].lower():
            return start, []
        return start, c[:8]

    def ac_accept(self, word):
        start = self.ac_items()[0]
        self.inp = self.inp[:start] + word + ("" if word.endswith("/") else " ")
        self.ac_focus = False
        self.ac_sel = 0

    def tab_complete(self):
        items = self.ac_items()[1]
        if not items:
            self.ac_focus = False
        elif len(items) == 1:
            self.ac_accept(items[0])
        else:
            self.ac_focus = True
            self.ac_sel = 0

    def draw_ac(self, cols, rows):
        """the Auto Complete box on the right-hand side, just above the input line (same look as the terminal's)"""
        items = self.ac_items()[1]
        if not items:
            self.ac_focus = False
            return
        if cols < 40 or rows < 8:
            return
        n = min(len(items), max(1, rows - 6))
        mw = 30
        x = cols - mw - 1
        y = rows - 3 - n - 1                  # the bottom edge sits just above the hint line
        hint = " Up/Down Enter " if self.ac_focus else " Tab = choose "
        ui.text(x, y, ("┌ Auto Complete " + "─" * (mw - 17) + "┐")[:mw], HEAD, BG)
        for i in range(n):
            label = (" " + items[i]).ljust(mw - 2)[:mw - 2]
            ui.text(x, y + 1 + i, "│", HEAD, BG)
            if self.ac_focus and i == self.ac_sel:
                ui.text(x + 1, y + 1 + i, label, "#000000", HEAD)
            else:
                ui.text(x + 1, y + 1 + i, label, FG, BG)
            ui.text(x + mw - 1, y + 1 + i, "│", HEAD, BG)
        ui.text(x, y + n + 1, ("└" + hint + "─" * (mw - 2 - len(hint)) + "┘")[:mw], HEAD, BG)

    # ---- login
    def login(self):
        disk = self.ctx["disk"]
        state, h = password_state(disk, self.ctx["hash_pw"])
        if state == "none":
            self.say("No System password is set on this disk - access granted.", WARN)
            return True
        if state == "unknown":
            self.say("The password store can not be read (the disk image is missing or damaged),", WARN)
            self.say("so the console opens without a password.  Nothing here can read your files' contents.", WARN)
            return True
        self.say("Enter the System password to use the kernel console.  (3 tries; Esc clears the line; Ctrl+C or empty line x3 leaves.)", FG)
        for i in range(3):
            pw = self.read_line("System password: ", True)
            if self.ctx["hash_pw"](pw) == h:
                self.say("Access granted.", OK)
                return True
            self.say("Wrong password.", BAD)
        return False

    # ---- commands
    def run(self):
        self.say("Quill OS kernel console.  This terminal is built into the program, so it works even when /system or the disk can not be read.", HEAD)
        if self.ctx.get("mode") == "KERNEL PANIC" and self.rec:
            self.say("")
        if not self.login():
            self.say("Too many wrong passwords.  Leaving the kernel console.", BAD)
            self.draw()
            time.sleep(1.5)
            return "back" if self.ctx["panic"] else "resume"
        self.unlocked = True
        if self.rec and self.ctx["panic"]:
            self.cmd_panic([])
        self.say("Type  help  for the commands.", DIM)
        while self.result is None:
            line = self.read_line(self.prompt)
            self.say(self.prompt + line, "#ffffff")
            try:
                self.dispatch(line)
            except (ui.UIError,):
                raise
            except Exception as e:                      # the console itself must never die
                self.say("Internal error in the console: %s: %s" % (type(e).__name__, e), BAD)
        return self.result

    def dispatch(self, line):
        parts = line.strip().split()
        if not parts:
            return
        c, a = parts[0].lower(), parts[1:]
        table = {"help": self.cmd_help, "?": self.cmd_help, "panic": self.cmd_panic, "why": self.cmd_panic,
                 "diag": self.cmd_panic, "trace": self.cmd_trace, "frame": self.cmd_frame, "addr": self.cmd_addr,
                 "inspect": self.cmd_addr, "mem": self.cmd_mem, "memory": self.cmd_mem, "objects": self.cmd_objects,
                 "check": self.cmd_check, "disk": self.cmd_disk, "log": self.cmd_log, "ps": self.cmd_ps,
                 "info": self.cmd_info, "ver": self.cmd_info, "sync": self.cmd_sync, "clear": self.cmd_clear,
                 "cls": self.cmd_clear, "history": self.cmd_history, "ls": self.cmd_ls, "dir": self.cmd_ls}
        if c in table:
            table[c](a)
        elif c in ("reboot", "restart"):
            self.result = "reboot"
        elif c in ("shutdown", "halt", "poweroff"):
            self.result = "shutdown"
        elif c in ("exit", "quit", "resume", "q"):
            if self.ctx["panic"]:
                self.result = "quit" if c in ("quit", "q") else "back"
            else:
                self.result = "resume"
        else:
            self.say("Unknown command '%s'.  Type  help." % c, BAD)

    def cmd_help(self, a):
        rows = [
            ("DIAGNOSE", None),
            ("panic", "what went wrong: type, message, cause, the guilty function and its memory address"),
            ("trace", "the full call chain at the moment of the panic (file, line, function, addresses)"),
            ("frame <n>", "the local variables of one frame, with the address of each"),
            ("addr <0xADDRESS>", "look up the Python object living at an address (type, size, value, who refers to it)"),
            ("log [n]", "the last n lines of the error log (default 40)"),
            ("CHECK", None),
            ("check", "test every core file: boot.q, every system app, the dictionaries, the program modules"),
            ("disk check", "test that the disk image opens and its folders are sound"),
            ("disk backup | restore", "copy the disk image to  quillos.disk.kernel.bak  /  put that copy back"),
            ("mem", "memory used by Quill OS, the computer's memory, Python's garbage collector"),
            ("objects [n]", "which kinds of Python objects use the most memory slots"),
            ("SYSTEM", None),
            ("info", "versions, paths, platform"),
            ("ps", "running apps (only when the system is running)"),
            ("ls [path]", "list a folder on the virtual disk (read only)"),
            ("sync", "save the virtual disk now"),
            ("reboot", "restart Quill OS"),
            ("shutdown", "stop Quill OS"),
            ("exit / resume", "leave the console and go back to where you were (from the terminal) / to the panic screen"),
            ("quit", "after a panic: close Quill OS"),
            ("clear, history", "tidy the screen / list the commands you typed"),
            ("TAB", "Auto Complete: a box on the right lists commands that fit what you type (also disk check / backup / restore, ls folders, frame numbers, addresses). Tab opens it, Up/Down + Enter pick one (it is typed, not run), Esc closes it"),
        ]
        for n, d in rows:
            if d is None:
                self.say(n, HEAD)
            else:
                self.say("  " + n.ljust(22) + d)

    def need_record(self):
        if self.rec:
            return True
        self.say("There is no panic on record: Quill OS has not crashed since this program was installed.", DIM)
        self.say("(Try  test kernelpanic  in the terminal to make a harmless one.)", DIM)
        return False

    def cmd_panic(self, a):
        if not self.need_record():
            return
        r = self.rec
        self.say("KERNEL PANIC REPORT", HEAD)
        self.say("  time      " + r.get("time", "?"))
        self.say("  type      " + r.get("type", "?"), BAD)
        self.say("  message   " + r.get("message", ""), BAD)
        self.say("  raised in " + r.get("where", "?") + (("   (Quill line %s)" % r["quill_line"]) if "quill_line" in r else ""))
        self.say("  likely    " + r.get("cause", ""), WARN)
        self.say("  try       " + r.get("fix", ""), OK)
        fr = r.get("frames") or []
        if fr:
            f = fr[-1]
            self.say("GUILTY CODE (innermost frame)", HEAD)
            self.say("  function  %s()   %s:%s" % (f["func"], os.path.basename(f["file"]), f["line"]))
            self.say("  code object at  " + f["code_addr"], ADDR)
            self.say("  stack frame at  " + f["frame_addr"], ADDR)
        ex = r.get("extra", {})
        if ex.get("process_memory", -1) and ex.get("process_memory", -1) > 0:
            self.say("  memory in use   %.1f MB" % (ex["process_memory"] / 1048576.0))
        if ex.get("apps_running"):
            self.say("  apps running    " + ", ".join("%s(%s)" % (n, p) for p, n in ex["apps_running"]))
        self.say("Note: Quill OS runs inside Python, so it has no raw RAM addresses of its own.  The addresses above are the real", DIM)
        self.say("memory addresses of the Python objects involved (valid only while this program is still running).", DIM)
        self.say("Use  trace  for the whole call chain,  frame <n>  for variables,  addr <0x...>  to look inside an address.", DIM)

    def cmd_trace(self, a):
        if not self.need_record():
            return
        fr = self.rec.get("frames") or []
        if not fr:
            self.say("The record has no call chain (the error was raised without a traceback).", DIM)
            self.say(self.rec.get("trace_text", ""), DIM)
            return
        self.say("CALL CHAIN  (outermost first; the last line is where it failed)", HEAD)
        for i, f in enumerate(fr):
            last = i == len(fr) - 1
            self.say("  #%d %s()  %s:%s" % (i, f["func"], f["file"], f["line"]), BAD if last else FG)
            self.say("      code %s   frame %s" % (f["code_addr"], f["frame_addr"]), ADDR)

    def cmd_frame(self, a):
        if not self.need_record():
            return
        fr = self.rec.get("frames") or []
        try:
            n = int(a[0]) if a else len(fr) - 1
            f = fr[n]
        except (ValueError, IndexError):
            self.say("Usage:  frame <number>   (0 to %d, see  trace)" % max(0, len(fr) - 1), BAD)
            return
        self.say("FRAME #%d  %s()  %s:%s" % (n, f["func"], os.path.basename(f["file"]), f["line"]), HEAD)
        if not f["locals"]:
            self.say("  (no local variables)", DIM)
        for v in f["locals"]:
            self.say("  %-14s %-12s %s   %s" % (v["name"][:14], v["type"][:12], v["addr"], v["value"]), FG)
        if len(f["locals"]) >= 14:
            self.say("  (only the first 14 variables are kept)", DIM)

    def cmd_addr(self, a):
        if not a:
            self.say("Usage:  addr 0x7FF6C0A12340     (use an address from  panic,  trace  or  frame)", BAD)
            return
        try:
            want = int(a[0], 16)
        except ValueError:
            self.say("That is not a hexadecimal address.", BAD)
            return
        self.say("Searching the live Python objects for %s ..." % _hex(want), DIM)
        self.draw()
        found = None
        try:
            for o in gc.get_objects():
                if id(o) == want:
                    found = o
                    break
        except Exception as e:
            self.say("The search failed: %s" % e, BAD)
            return
        if found is None:                              # not GC-tracked: try the frames of the live exception
            exc = LAST["exc"]
            tb = getattr(exc, "__traceback__", None)
            while tb is not None and found is None:
                f = tb.tb_frame
                for cand in (f, f.f_code):
                    if id(cand) == want:
                        found = cand
                for v in list(f.f_locals.values()):
                    if id(v) == want:
                        found = v
                tb = tb.tb_next
        if found is None:
            self.say("Nothing lives at that address any more (it was freed, or it is from an earlier run), or it is not a tracked object.", WARN)
            return
        self.say("OBJECT AT " + _hex(want), HEAD)
        self.say("  type        " + type(found).__name__)
        try:
            self.say("  size        %d bytes (the object itself)" % sys.getsizeof(found))
        except Exception:
            pass
        self.say("  value       " + _short(found, 300))
        try:
            refs = gc.get_referrers(found)
            self.say("  referred to by %d object(s)" % len(refs))
            for r in refs[:4]:
                self.say("      %s at %s" % (type(r).__name__, _hex(id(r))), ADDR)
        except Exception:
            pass

    def cmd_mem(self, a):
        self.say("MEMORY", HEAD)
        try:
            import qstats
            pm = qstats._process_memory()
            if pm and pm > 0:
                self.say("  Quill OS (this program)   %.1f MB" % (pm / 1048576.0))
            d = qstats.detail()
            if d.get("mem_total", 0) > 0:
                self.say("  Computer memory           %.0f MB used of %.0f MB   (%.0f MB free)" % (
                    d["mem_used"] / 1048576.0, d["mem_total"] / 1048576.0, d["mem_free"] / 1048576.0))
        except Exception as e:
            self.say("  (could not read the memory counters: %s)" % e, DIM)
        try:
            cnt = gc.get_count()
            st = gc.get_stats()
            self.say("  Python objects tracked    %d" % len(gc.get_objects()))
            self.say("  garbage collector         young/mid/old counts %s, collections %s" % (cnt, [s["collections"] for s in st]))
        except Exception:
            pass
        vfs = self.ctx.get("vfs")
        if vfs is not None:
            try:
                self.say("  Virtual disk              %.2f MB used of %d MB" % (vfs.used() / 1048576.0, vfs.limit // 1048576))
            except Exception:
                pass
        self.say("  Python recursion limit    %d" % sys.getrecursionlimit())

    def cmd_objects(self, a):
        try:
            n = int(a[0]) if a else 12
        except ValueError:
            n = 12
        counts, sizes = {}, {}
        for o in gc.get_objects():
            t = type(o).__name__
            counts[t] = counts.get(t, 0) + 1
            try:
                sizes[t] = sizes.get(t, 0) + sys.getsizeof(o)
            except Exception:
                pass
        self.say("PYTHON OBJECTS BY SIZE", HEAD)
        for t in sorted(sizes, key=lambda k: -sizes[k])[:max(1, min(60, n))]:
            self.say("  %-22s %8d objects   %9.1f KB" % (t, counts[t], sizes[t] / 1024.0))

    def cmd_check(self, a):
        rom, bad = self.ctx["rom"], 0
        self.say("CORE FILE CHECK   (system folder: %s)" % rom, HEAD)
        if not os.path.isdir(rom):
            self.say("  The system folder is MISSING.  Re-extract QuillOS.zip next to the program.", BAD)
            return
        try:
            import quill
            parse = lambda src: quill.Parser(quill.lex(src)).program()
        except Exception as e:
            parse = None
            self.say("  The Quill language module can not be loaded (%s: %s)" % (type(e).__name__, e), BAD)
            bad += 1
        files = [os.path.join(rom, "boot.q")]
        appdir = os.path.join(rom, "apps")
        if os.path.isdir(appdir):
            files += [os.path.join(appdir, f) for f in sorted(os.listdir(appdir)) if f.endswith(".q")]
        else:
            self.say("  apps folder MISSING", BAD)
            bad += 1
        for fp in files:
            name = os.path.relpath(fp, rom).replace("\\", "/")
            if not os.path.isfile(fp):
                self.say("  [MISSING] " + name, BAD)
                bad += 1
                continue
            try:
                with open(fp, encoding="utf-8") as f:
                    src = f.read()
                if parse:
                    parse(src)
                self.say("  [ok]      %s  (%d bytes)" % (name, len(src.encode("utf-8"))), OK)
            except Exception as e:
                msg = getattr(e, "msg", str(e))
                self.say("  [BROKEN]  %s  line %s: %s" % (name, getattr(e, "line", "?"), msg), BAD)
                bad += 1
        dd = os.path.join(rom, "dict")
        for f in ("words.z", "html.z"):
            fp = os.path.join(dd, f)
            try:
                with open(fp, "rb") as fh:
                    zlib.decompress(fh.read())
                self.say("  [ok]      dict/" + f, OK)
            except FileNotFoundError:
                self.say("  [MISSING] dict/" + f + "   (only spell check / HTML Auto Complete are affected)", WARN)
            except Exception as e:
                self.say("  [BROKEN]  dict/%s  %s" % (f, e), BAD)
                bad += 1
        self.say("PROGRAM MODULES", HEAD)
        missing = []
        for m in BUNDLED:
            try:
                if m in sys.modules or importlib.util.find_spec(m) is not None:
                    continue
            except Exception:
                pass
            missing.append(m)
        if missing:
            self.say("  not found: " + ", ".join(missing), BAD)
            bad += len(missing)
        else:
            self.say("  all %d program modules are present" % len(BUNDLED), OK)
        self.say("RESULT: " + ("no problems found." if not bad else "%d problem(s) found." % bad), OK if not bad else BAD)

    def cmd_disk(self, a):
        disk = self.ctx["disk"]
        sub = a[0].lower() if a else "check"
        bak = disk + ".kernel.bak"
        if sub == "check":
            self.say("DISK IMAGE  " + disk, HEAD)
            if not os.path.exists(disk):
                self.say("  The disk image does not exist (a new one is made at the next start).", WARN)
                return
            self.say("  size on the real disk   %.1f KB" % (os.path.getsize(disk) / 1024.0))
            try:
                obj = _read_image(disk)
            except Exception as e:
                self.say("  The image can NOT be read: %s: %s" % (type(e).__name__, e), BAD)
                if os.path.exists(bak):
                    self.say("  A kernel backup exists - run  disk restore.", WARN)
                if os.path.exists(disk + ".damaged"):
                    self.say("  An earlier damaged copy was kept as quillos.disk.damaged.", DIM)
                return
            files, folders, size = 0, 0, 0
            stack = [obj["root"]]
            bad = 0
            while stack:
                n = stack.pop()
                if not isinstance(n, dict) or "t" not in n:
                    bad += 1
                    continue
                if n["t"] == "d":
                    folders += 1
                    stack.extend(n.get("c", {}).values())
                else:
                    files += 1
                    size += len(n.get("d", ""))
            self.say("  folders %d   files %d   text stored %.1f KB   limit %s MB" % (folders, files, size / 1024.0, int(obj.get("limit", 0)) // 1048576))
            top = obj["root"].get("c", {})
            for need in ("home", "apps", "systemconfig"):
                self.say("  /%s  %s" % (need, "ok" if need in top else "MISSING (made again at the next start)"), OK if need in top else WARN)
            self.say("RESULT: " + ("the disk image is sound." if not bad else "%d damaged entries." % bad), OK if not bad else BAD)
        elif sub == "backup":
            try:
                import shutil
                shutil.copyfile(disk, bak)
                self.say("Backup written: " + bak, OK)
            except Exception as e:
                self.say("Backup failed: %s" % e, BAD)
        elif sub == "restore":
            if not os.path.exists(bak):
                self.say("There is no kernel backup (make one with  disk backup).", BAD)
                return
            yn = self.read_line("Replace the disk image with the backup? Changes since the backup are lost.  Type YES: ")
            if yn.strip() != "YES":
                self.say("Cancelled.", WARN)
                return
            try:
                import shutil
                shutil.copyfile(bak, disk)
                self.say("Disk image restored.  Type  reboot  to start with it.", OK)
            except Exception as e:
                self.say("Restore failed: %s" % e, BAD)
        else:
            self.say("Usage:  disk check | disk backup | disk restore", BAD)

    def cmd_log(self, a):
        try:
            n = int(a[0]) if a else 40
        except ValueError:
            n = 40
        p = self.ctx["log"]
        try:
            with open(p, encoding="utf-8", errors="replace") as f:
                lines = f.read().split("\n")
        except Exception:
            self.say("There is no error log yet (%s)." % p, DIM)
            return
        self.say("ERROR LOG  " + p, HEAD)
        for ln in lines[-max(1, min(500, n)):]:
            self.say(ln, DIM)

    def cmd_ps(self, a):
        k = self.ctx.get("kernel")
        if k is None or self.ctx["panic"]:
            self.say("The system is not running, so there are no apps.", DIM)
            if self.rec and self.rec.get("extra", {}).get("apps_running"):
                self.say("At the time of the panic: " + ", ".join("%s(%s)" % (n, p) for p, n in self.rec["extra"]["apps_running"]), DIM)
            return
        self.say("  PID  NAME", HEAD)
        for p in list(k.procs.values()):
            self.say("  %-4s %s   %s" % (p.pid, p.name, "(busy)" if getattr(p, "busy", False) else ""))

    def cmd_info(self, a):
        c = self.ctx
        self.say("Quill OS %s" % c["version"], HEAD)
        self.say("  mode           " + c["mode"])
        self.say("  python         %s  (%s)" % (sys.version.split()[0], "program (.exe)" if getattr(sys, "frozen", False) else "script"))
        self.say("  platform       %s" % platform.platform())
        self.say("  system folder  " + c["rom"])
        self.say("  data folder    " + c["data_dir"])
        self.say("  disk image     " + c["disk"])
        self.say("  error log      " + c["log"])

    def cmd_sync(self, a):
        v = self.ctx.get("vfs")
        if v is None:
            self.say("The virtual disk is not loaded.", DIM)
            return
        try:
            self.say("Disk saved." if v.sync(True) else "Saving the disk FAILED (see log).", OK)
        except Exception as e:
            self.say("Saving failed: %s" % e, BAD)

    def cmd_clear(self, a):
        self.lines = []

    def cmd_history(self, a):
        for i, h in enumerate(self.hist):
            self.say("  %3d  %s" % (i + 1, h), DIM)

    def cmd_ls(self, a):
        try:
            obj = _read_image(self.ctx["disk"])
            path = [p for p in (a[0] if a else "/").replace("\\", "/").split("/") if p]
            n = _node(obj["root"], path)
        except Exception:
            self.say("That folder can not be read (read-only view of the saved disk image).", BAD)
            return
        if n.get("t") != "d":
            self.say("That is a file (%d characters)." % len(n.get("d", "")), DIM)
            return
        for name in sorted(n["c"]):
            c = n["c"][name]
            self.say("  %-30s %s" % (name, "<folder>" if c.get("t") == "d" else "%d bytes" % len(c.get("d", ""))))
        if not n["c"]:
            self.say("  (empty)", DIM)


def run(ctx):
    """Open the console.  ctx: version, mode, panic(bool), disk, data_dir, rom, log, hash_pw, kernel, vfs, record.
    Returns 'reboot', 'shutdown', 'quit', 'resume' or 'back'."""
    saved = ui.HOOK
    try:
        con = Console(ctx)
        return con.run()
    finally:
        ui.HOOK = saved


def run_standalone(ctx):
    """QuillOS.exe --kernel : the console without starting the system."""
    ui.begin(120, 36)
    ui.title("Quill OS kernel console")
    try:
        return run(ctx)
    finally:
        ui.end()
