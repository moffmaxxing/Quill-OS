#!/usr/bin/env python3
"""
quillos - the "hardware" under Quill OS.

Everything you see in Quill OS (boot, login, desktop, shell, apps) is written in Quill and lives in
osimage/system (read-only, rebuilt on every boot) or on the virtual disk (your files and installed apps).
This file is the thin layer that plays the part of the machine:

    VFS        a virtual disk: one image file, size-capped, saved atomically
    processes  every app gets its own Quill interpreter; a crash or hang only stops that app
    drawing    window-clipped text/rect calls, and the real screen for the desktop
    host       import / export / install files from the real computer

Run it with   python quillos.py   (or build QuillOS.exe with build.bat).
"""
import hashlib
import json
import random
import os
import sys
import threading
import time
import zlib

import qbrowser
import qaudio
import qerrors
import qav
import qcompose
import qphysics
import qconsole
import qdbg_core as core
import qout
import qsound
import qsprite
import qmodel
import qstats
import qusb
import qchars
import qsingle
import qhtml
import qkernel
import qboot
import qclose
import qbackup
import qpaint
import qscreen
import qsite
import qspell
import quill
import quill_ui as ui
import quillc
from quill import Interpreter, Parser, QuillError, fmt, lex

VERSION = "5.4"
WANT_COLS, WANT_ROWS = 100, 34
DEFAULT_LIMIT = 16 * 1024 * 1024
MAX_LIMIT = 128 * 1024 * 1024
BUSY_BOX_AFTER = 1.5                     # seconds before the full-screen "System is busy" box replaces the small tag
BUSY_BOX_BUDGET = 10.0                   # seconds the box waits before it stops the program by itself (any key = another stretch)
BUSY_AFTER = 0.5                         # seconds into one app call before the yellow BUSY tag appears in the top bar
CALL_BUDGET = 3.0                       # seconds one app call may take before the app is stopped
BAD_NAME = set('\\:*?"<>|\0')


class Reboot(Exception):
    pass


DAYS = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November",
          "December"]


class PanicTest(BaseException):
    """Raised by  test kernelpanic : not an Exception, so nothing in an app can catch it - it reaches the panic screen."""
    def __init__(self, name, msg):
        super().__init__(msg)
        self.name = name


class Shutdown(Exception):
    pass


class StopSystem(BaseException):
    """Another Quill OS was opened: this one stops at once (BaseException so that no app's error handling swallows it)."""


def fail(msg):
    raise QuillError(msg)


def data_dir():
    base = os.environ.get("QUILLOS_HOME")
    if base:
        return base
    if os.name == "nt":
        return os.path.join(os.environ.get("APPDATA") or os.path.expanduser("~"), "QuillOS")
    return os.path.join(os.path.expanduser("~"), ".config", "QuillOS")


def rom_dir():
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
    p = os.path.join(base, "osimage", "system")
    if not os.path.isdir(p):                         # e.g. started by another program that passed on its own settings
        for alt in (os.path.dirname(os.path.abspath(sys.executable)), os.path.dirname(os.path.abspath(__file__))):
            q = os.path.join(alt, "osimage", "system")
            if os.path.isdir(q):
                return q
    return p


# ============================================================================ virtual disk
def now():
    return time.time()


def new_dir():
    return {"t": "d", "c": {}, "m": now()}


def norm(path, cwd="/"):
    path = str(path)
    if not path.startswith("/"):
        path = str(cwd).rstrip("/") + "/" + path
    out = []
    for part in path.replace("\\", "/").split("/"):
        if part in ("", "."):
            continue
        if part == "..":
            if out:
                out.pop()
            continue
        if len(part) > 255 or any(c in BAD_NAME for c in part):
            fail(f"bad name: '{part}'")
        out.append(part)
    return out


def join(parts):
    return "/" + "/".join(parts)


class VFS:
    def __init__(self, image_path):
        self.image = image_path
        self.limit = DEFAULT_LIMIT
        self.root = new_dir()
        self.dirty = False
        self.lock = threading.RLock()
        self.fresh = False
        self.media_root = ""
        self.usb = {}                    # mounted drives: letter -> real folder
        self.load()

    # ---- image file --------------------------------------------------------------------------------
    def load(self):
        try:
            with open(self.image, "rb") as f:
                raw = f.read()
            obj = json.loads(zlib.decompress(raw).decode("utf-8"))
            self.root, self.limit = obj["root"], int(obj.get("limit", DEFAULT_LIMIT))
            top = self.root["c"]
            if "etc" in top and "systemconfig" not in top:      # older disks: /etc became /systemconfig
                top["systemconfig"] = top.pop("etc")
                self.dirty = True
        except FileNotFoundError:
            self.fresh = True
        except Exception as e:                           # damaged image: keep it aside, start fresh
            try:
                os.replace(self.image, self.image + ".damaged")
            except OSError:
                pass
            qout.log_exception("loading the disk image", e)
            self.fresh = True
        if self.fresh:
            for d in ("home", "apps", "systemconfig", "tmp"):
                self.root["c"][d] = new_dir()
            self.dirty = True

    def sync(self, force=False):
        with self.lock:
            if not (self.dirty or force):
                return True
            try:
                os.makedirs(os.path.dirname(self.image), exist_ok=True)
                blob = zlib.compress(json.dumps({"limit": self.limit, "root": self.root}).encode("utf-8"), 6)
                tmp = self.image + ".tmp"
                with open(tmp, "wb") as f:
                    f.write(blob)
                    f.flush()
                    os.fsync(f.fileno())
                os.replace(tmp, self.image)
                self.dirty = False
                return True
            except OSError as e:
                qout.log_exception("saving the disk image", e)
                return False

    # ---- mounted USB drives (/usb/E/...) -------------------------------------------------------------
    USB_HIDDEN = ("system volume information", "$recycle.bin", "$recycle.bin")
    USB_READ_MAX = 2 * 1024 * 1024
    USB_WRITE_MAX = 8 * 1024 * 1024

    def usb_real(self, parts, must_exist=False):
        """Real path for /usb/<letter>/...  (None for the /usb folder itself).  Never leaves the drive."""
        if len(parts) < 2:
            return None
        root = self.usb.get(parts[1].upper())
        if not root:
            fail("that USB drive is not mounted - mount it first (terminal:  mount " + parts[1].upper() + ":)")
        for p in parts[2:]:
            if p.lower() in self.USB_HIDDEN:
                fail("not found")
        real = os.path.join(root, *parts[2:])
        base = os.path.realpath(root)
        rr = os.path.realpath(real)
        if rr != base and not rr.startswith(base.rstrip(os.sep) + os.sep):
            fail("that path leaves the USB drive")
        if not os.path.isdir(base):
            fail(qerrors.message("usbremoved"))
        return real

    def usb_stat(self, parts):
        if len(parts) <= 1:
            return {"type": "dir", "size": 0, "mtime": now(), "rom": True}
        if parts[1].upper() not in self.usb:
            return None
        try:
            rp = self.usb_real(parts)
        except QuillError:
            return None
        if len(parts) == 2:
            return {"type": "dir", "size": 0, "mtime": now(), "rom": False}
        try:
            if os.path.isdir(rp):
                return {"type": "dir", "size": 0, "mtime": os.path.getmtime(rp), "rom": False}
            if os.path.isfile(rp):
                return {"type": "file", "size": os.path.getsize(rp), "mtime": os.path.getmtime(rp), "rom": False}
        except OSError:
            pass
        return None

    def usb_list(self, parts):
        if len(parts) <= 1:
            return [(k, True) for k in sorted(self.usb)]
        rp = self.usb_real(parts)
        if not os.path.isdir(rp):
            fail("not a folder")
        try:
            names = [(n, os.path.isdir(os.path.join(rp, n))) for n in os.listdir(rp)]
        except OSError as e:
            fail("cannot read the folder: " + str(e))
        return [(n, d) for n, d in names if n.lower() not in self.USB_HIDDEN]

    def usb_read(self, parts):
        rp = self.usb_real(parts)
        if rp is None or not os.path.isfile(rp):
            fail("file not found")
        if os.path.getsize(rp) > self.USB_READ_MAX:
            fail("that file is too large to open here (limit 2 MB)")
        with open(rp, "rb") as f:
            raw = f.read()
        bad = qerrors.check_bytes(raw)
        if bad:
            fail(qerrors.message(bad))
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            text = raw.decode("cp1252", "replace")
        return text.replace("\r\n", "\n")

    def usb_write(self, parts, text, append=False):
        rp = self.usb_real(parts)
        if rp is None or len(parts) < 3:
            fail("choose a file inside the drive, for example /usb/" + (parts[1].upper() if len(parts) > 1 else "E") + "/notes.txt")
        if os.path.isdir(rp):
            fail("that is a folder")
        if not os.path.isdir(os.path.dirname(rp)):
            fail("the folder does not exist")
        data = str(text).encode("utf-8")
        if len(data) > self.USB_WRITE_MAX:
            fail("too large to write here (limit 8 MB)")
        try:
            with open(rp, "ab" if append else "wb") as f:
                f.write(data)
        except OSError as e:
            fail("cannot write to the USB drive: " + str(e))

    def usb_mkdir(self, parts):
        rp = self.usb_real(parts)
        if rp is None or len(parts) < 3:
            fail("choose a folder name inside the drive")
        if os.path.exists(rp):
            fail("that name already exists")
        try:
            os.mkdir(rp)
        except OSError as e:
            fail("cannot create the folder: " + str(e))

    def usb_remove(self, parts, recursive=False):
        rp = self.usb_real(parts)
        if rp is None or len(parts) < 3:
            fail("cannot remove the drive itself - use  unmount")
        try:
            if os.path.isdir(rp):
                if recursive:
                    fail("removing whole folders from a USB drive is not allowed - empty the folder first")
                os.rmdir(rp)
            elif os.path.isfile(rp):
                os.remove(rp)
            else:
                fail("not found")
        except OSError as e:
            fail("cannot remove it: " + str(e))

    def usb_move(self, src, dst, copy):
        su = bool(src) and src[0] == "usb"
        du = bool(dst) and dst[0] == "usb"
        if su and len(src) < 3:
            fail("choose a file inside the drive")
        st = self.stat(src)
        if st is None:
            fail("not found")
        if st["type"] == "dir":
            fail("folders cannot be copied or moved to or from a USB drive - move the files one by one")
        if self.stat(dst) is not None:
            fail("the destination already exists")
        if su and du:
            a, b = self.usb_real(src), self.usb_real(dst)
            try:
                import shutil
                (shutil.copyfile if copy else shutil.move)(a, b)
            except OSError as e:
                fail("cannot copy: " + str(e))
            return
        text = self.usb_read(src) if su else self.read(src)
        if du:
            self.usb_write(dst, text)
        else:
            self.write(dst, text)
        if not copy:
            if su:
                self.usb_remove(src)
            elif src[0] not in ("system", "media"):
                self.remove(src)
            else:
                fail("/" + src[0] + " is read-only")

    # ---- lookup --------------------------------------------------------------------------------------
    def rom_path(self, parts):
        if parts and parts[0] == "media":
            if not self.media_root:
                return ""
            return os.path.join(self.media_root, *parts[1:])
        return os.path.join(rom_dir(), *parts[1:])

    def mounted(self, parts):
        return bool(parts) and parts[0] in ("system", "media")

    def get(self, parts):
        node = self.root
        for p in parts:
            if node["t"] != "d" or p not in node["c"]:
                return None
            node = node["c"][p]
        return node

    def used(self):
        total = 0
        stack = [self.root]
        while stack:
            n = stack.pop()
            total += 64
            if n["t"] == "d":
                stack.extend(n["c"].values())
            else:
                total += len(n["d"].encode("utf-8"))
        return total

    # ---- operations (paths are lists of parts) ----------------------------------------------------
    def stat(self, parts):
        if parts and parts[0] == "usb":
            return self.usb_stat(parts)
        if parts == ["media"]:
            return {"type": "dir", "size": 0, "mtime": now(), "rom": True}
        if self.mounted(parts):
            rp = self.rom_path(parts)
            if not rp:
                return None
            if os.path.isdir(rp):
                return {"type": "dir", "size": 0, "mtime": os.path.getmtime(rp), "rom": True}
            if os.path.isfile(rp):
                return {"type": "file", "size": os.path.getsize(rp), "mtime": os.path.getmtime(rp), "rom": True}
            return None
        n = self.get(parts)
        if n is None:
            return None
        if n["t"] == "d":
            return {"type": "dir", "size": 0, "mtime": n["m"], "rom": False}
        return {"type": "file", "size": len(n["d"].encode("utf-8")), "mtime": n["m"], "rom": False}

    def listdir(self, parts):
        if parts and parts[0] == "usb":
            names = self.usb_list(parts)
            names.sort(key=lambda t: (not t[1], t[0].lower()))
            return [n + "/" if d else n for n, d in names]
        if self.mounted(parts):
            rp = self.rom_path(parts)
            if not rp or not os.path.isdir(rp):
                if parts == ["media"]:
                    return []
                fail("not a folder")
            try:
                names = [(n, os.path.isdir(os.path.join(rp, n))) for n in os.listdir(rp)]
            except OSError as e:
                fail("cannot read the folder: " + str(e))
            if parts[0] == "media":
                names = [(n, d) for n, d in names if not n.startswith(".")]
        elif not parts:
            names = [(n, c["t"] == "d") for n, c in self.root["c"].items()] + [("system", True), ("media", True), ("usb", True)]
        else:
            n = self.get(parts)
            if n is None or n["t"] != "d":
                fail("not a folder")
            names = [(k, c["t"] == "d") for k, c in n["c"].items()]
        names.sort(key=lambda t: (not t[1], t[0].lower()))
        return [n + "/" if d else n for n, d in names]

    def read(self, parts):
        if parts and parts[0] == "usb":
            return self.usb_read(parts)
        if self.mounted(parts):
            rp = self.rom_path(parts)
            if not rp or not os.path.isfile(rp):
                fail("file not found")
            if parts[0] == "media":
                if qaudio.ext_of(rp) in qaudio.AUDIO_EXT or os.path.getsize(rp) > 2 * 1024 * 1024:
                    fail("this is an audio / large file - open it with the media player")
            with open(rp, "rb") as f:
                raw = f.read()
            bad = qerrors.check_bytes(raw)
            if bad:
                fail(qerrors.message(bad))
            return raw.decode("utf-8", "replace").replace("\r\n", "\n")
        n = self.get(parts)
        if n is None:
            fail("file not found")
        if n["t"] != "f":
            fail("that is a folder")
        bad = qerrors.check_text(n["d"])
        if bad:
            fail(qerrors.message(bad))
        return n["d"]

    def _writable(self, parts):
        if not parts:
            fail("cannot change the root folder")
        if parts[0] == "system":
            fail("/system is read-only")
        if parts[0] == "media":
            fail("/media is your real music folder and is read-only here")
        if parts[0] == "usb" and len(parts) < 3:
            fail("choose a file or folder inside a mounted drive, for example /usb/E/notes.txt")

    def _parent(self, parts, create=False):
        parent = self.get(parts[:-1])
        if parent is None or parent["t"] != "d":
            fail("the folder does not exist")
        return parent

    def write(self, parts, text, append=False):
        self._writable(parts)
        if parts[0] == "usb":
            return self.usb_write(parts, text, append)
        text = str(text)
        with self.lock:
            parent = self._parent(parts)
            old = parent["c"].get(parts[-1])
            if old is not None and old["t"] == "d":
                fail("that is a folder")
            cur = old["d"] if (old is not None and append) else ""
            new = cur + text
            delta = len(new.encode("utf-8")) - (len(old["d"].encode("utf-8")) if old else -64)
            if delta > 0 and self.used() + delta > self.limit:
                fail(qerrors.message("diskfull"))
            if old is None:
                parent["c"][parts[-1]] = {"t": "f", "d": new, "m": now()}
            else:
                old["d"], old["m"] = new, now()
            parent["m"] = now()
            self.dirty = True

    def mkdir(self, parts):
        self._writable(parts)
        if parts[0] == "usb":
            return self.usb_mkdir(parts)
        with self.lock:
            parent = self._parent(parts)
            if parts[-1] in parent["c"]:
                fail("that name already exists")
            if self.used() + 64 > self.limit:
                fail(qerrors.message("diskfull"))
            parent["c"][parts[-1]] = new_dir()
            self.dirty = True

    def remove(self, parts, recursive=False):
        self._writable(parts)
        if parts[0] == "usb":
            return self.usb_remove(parts, recursive)
        with self.lock:
            parent = self._parent(parts)
            n = parent["c"].get(parts[-1])
            if n is None:
                fail("not found")
            if n["t"] == "d" and n["c"] and not recursive:
                fail("the folder is not empty")
            del parent["c"][parts[-1]]
            self.dirty = True

    def copy_node(self, n):
        return json.loads(json.dumps(n))

    def move(self, src, dst, copy=False):
        self._writable(dst)
        if not copy:
            self._writable(src)
        if src[0] == "usb" or dst[0] == "usb":
            return self.usb_move(src, dst, copy)
        with self.lock:
            if src[0] == "media":
                fail("/media is read-only - play files with the media player")
            if src[0] == "system":
                if copy:
                    st = self.stat(src)
                    if st is None:
                        fail("not found")
                    if st["type"] == "dir":
                        fail("copying folders out of /system is not supported")
                    node = {"t": "f", "d": self.read(src), "m": now()}
                else:
                    fail("/system is read-only")
            else:
                node = self.get(src)
                if node is None:
                    fail("not found")
                node = self.copy_node(node) if copy else node
            if dst[:len(src)] == src and len(dst) > len(src):
                fail("cannot put a folder inside itself")
            parent = self._parent(dst)
            if dst[-1] in parent["c"]:
                fail("the destination already exists")
            if copy and self.used() + len(json.dumps(node)) > self.limit:
                fail(qerrors.message("diskfull"))
            if not copy and src[0] != "system":
                del self.get(src[:-1])["c"][src[-1]]
            parent["c"][dst[-1]] = node
            self.dirty = True


# ============================================================================ processes
class SystemTask:
    """A slow job the OS itself does (restoring a backup, wiping a disk ...).  Use as:  with SystemTask(kernel, "Restoring ...") as t:
    t.step(10, 40, "Decrypting")  ...   If it lasts more than BUSY_AFTER seconds a labelled "System is busy" box with a progress bar
    is painted by a helper thread (the work itself blocks the main thread).  It can not be cancelled, and while it runs the
    calling app's 3 s safety stop is paused."""

    def __init__(self, kernel, title, test=False):
        self.k, self.title, self.test = kernel, title, test
        self.stage, self.lo, self.hi, self.pct = "", 0, 100, 0.0
        self.t0 = 0.0
        self.stop = threading.Event()
        self.thread = None
        self.shown = False
        self.saved = (False, 0.0)

    def step(self, lo, hi, text):
        self.stage, self.lo, self.hi = text, float(lo), float(hi)
        self.pct = max(self.pct, self.lo)

    def __enter__(self):
        self.t0 = time.perf_counter()
        self.saved = (self.k.in_dialog, self.k.dialog_end)
        self.k.in_dialog = True                      # the calling app's safety stop must not fire during this job
        self.thread = threading.Thread(target=self._paint_loop, daemon=True)
        self.thread.start()
        return self

    def __exit__(self, *exc):
        self.stop.set()
        if self.thread is not None:
            self.thread.join(1.0)
        self.k.in_dialog = self.saved[0]
        self.k.dialog_end = time.time()
        if self.shown:
            try:
                import quill_ui
                quill_ui.invalidate()
                quill_ui.poll_keys()                 # keys typed while it was working are dropped, like Windows 9x
            except Exception:
                pass
        return False

    def _paint_loop(self):
        try:
            import quill_ui
        except Exception:
            return
        while not self.stop.wait(0.15):
            el = time.perf_counter() - self.t0
            if el < BUSY_AFTER:
                continue
            # creep towards the end of the current stage so the bar never looks frozen
            self.pct = min(self.hi - 1, self.pct + max(0.2, (self.hi - self.pct) * 0.04))
            try:
                quill_ui.paint(self.items(quill_ui, el, not self.shown))
                self.shown = True
            except Exception:
                return

    def items(self, ui, el, full):
        cols, rows = ui._state["size"]
        BG, FG, YEL, CY, DIM = "#0000aa", "#ffffff", "#ffff55", "#55ffff", "#aaaaaa"
        w = max(30, min(cols - 4, 58))
        h = 10
        x0, top = max(0, (cols - w) // 2), max(1, (rows - h) // 2)
        left = x0 + 3
        out = []
        if full:
            out.append((x0, top, "┌" + "─" * (w - 2) + "┐", FG, BG))
            for y in range(1, h - 1):
                out.append((x0, top + y, "│" + " " * (w - 2) + "│", FG, BG))
            out.append((x0, top + h - 1, "└" + "─" * (w - 2) + "┘", FG, BG))
            out.append((x0 + 1, top, (" System is busy" + ("  (TEST)" if self.test else "")).ljust(w - 2), BG, YEL))
            out.append((left, top + 2, str(self.title)[: w - 6], FG, BG))
            out.append((left, top + 8, "Please wait - this cannot be cancelled safely."[: w - 6], DIM, BG))
        out.append((left, top + 4, str(self.stage).ljust(w - 6)[: w - 6], CY, BG))
        bw = w - 6 - 5
        filled = int(bw * min(1.0, self.pct / 100.0))
        out.append((left, top + 6, "█" * filled, YEL, BG))
        out.append((left + filled, top + 6, "░" * (bw - filled), YEL, BG))
        out.append((left + bw + 1, top + 6, ("%d%%" % int(self.pct)).rjust(4), FG, BG))
        tag = " # BUSY %.1fs " % el
        out.append((cols - len(tag), 0, tag, BG, YEL))
        return out


class Proc:
    def __init__(self, pid, path, name, meta):
        self.pid, self.path, self.name, self.meta = pid, path, name, meta
        self.interp = None
        self.error = None
        self.title = name
        self.reqs = []
        self.ctx = (0, 0, 80, 24)
        self.cpu = 0.0
        self.calls = 0
        self.started = time.time()
        self.busy = False
        self.fast = False
        self.test_busy = None                     # set by  test busy : the next call pretends to hang


def parse_meta(text, filename):
    meta = {"name": os.path.splitext(os.path.basename(filename))[0].replace("_", " ").title(),
            "version": "", "icon": "*", "w": 44, "h": 16, "desc": "", "group": "", "center": False}
    for line in text.split("\n")[:30]:
        s = line.strip()
        if not s.startswith("#"):
            if s:
                break
            continue
        body = s.lstrip("#").strip()
        if ":" not in body:
            continue
        k, v = body.split(":", 1)
        k, v = k.strip().lower(), v.strip()
        if k == "size" and "x" in v:
            try:
                w, h = v.lower().split("x")
                meta["w"], meta["h"] = max(16, min(200, int(w))), max(5, min(80, int(h)))
            except ValueError:
                pass
        elif k in ("name", "version", "desc", "author", "group"):
            meta[k] = v[:60]
        elif k == "mode":
            meta["center"] = v.lower() == "center"
        elif k == "icon" and v:
            meta["icon"] = v[:1]
        elif k == "mouse":
            meta["drag"] = "drag" in v.lower()
    return meta


class Kernel:
    def __init__(self, prev=None):
        qstats.sample()
        self.vfs = VFS(os.environ.get("QUILLOS_DISK") or os.path.join(data_dir(), "quillos.disk"))
        self.procs = {}
        self.next_pid = 100
        self.log = []
        self.user = ""
        self.theme = {}
        self.clipboard = ""
        self.boot_time = time.time()
        try:
            self.fps_cap = int(self.cfg_get("fps_cap", "0") or 0)
        except (ValueError, QuillError):
            self.fps_cap = 0
        self.apply_chars_fix()
        self.apply_saved_screen_mode()          # start in fullscreen / maximized again if it was left that way
        self.notices = []                       # boxes the desktop should show: {"title", "text", "restart"}
        self.apply_resize_marker(silent=True)   # a disk size chosen in the Installer while Quill OS was closed
        self.site = qsite.Site()
        self.html = qhtml.Html(os.path.join(rom_dir(), "dict", "html.z"))     # decompressed the first time it is needed
        self.spell = qspell.Spell(os.path.join(rom_dir(), "dict", "words.z"))     # decompressed on the first Editor open
        self.qavdict = qav.QavDict(os.path.join(rom_dir(), "dict", "qav.z"))      # Auto Complete / Insert for .qav song files
        self.qav_cache = {}
        self.key_pending = getattr(prev, "key_pending", "") if prev is not None else ""   # new recovery key not yet copied
        self.busy_test_result = ""              # outcome of the last  test busy  (the Terminal picks it up)
        self.in_dialog = False                  # a real-computer dialog (the file picker) is open: the app is waiting for YOU
        self.dialog_end = 0.0
        self.running_exec = None
        if prev is not None and getattr(prev, "sound", None) is not None:
            # a reboot keeps the SAME sound system (a fresh backend, same settings) instead of building another one
            self.sound = prev.sound
            try:
                prev.music.shutdown()
            except Exception:
                pass
            try:
                prev.songs.shutdown()
            except Exception:
                pass
            self.sound.reset()
        else:
            self.sound = qsound.SoundSystem(data_dir())
        self.usbw = qusb.watcher()              # one watcher for the whole run (survives reboots)
        self.usbw.on_remove = self.usb_gone
        self.usb_seen = {}                      # each reader (desktop, terminal) keeps its own place in the event list
        self.load_sound_cfg()
        self.set_media_dir(self.cfg_get("media_dir", "") or os.environ.get("QUILLOS_MEDIA", "") or
                           os.path.join(os.path.expanduser("~"), "Music"), save=False)
        self.music = qaudio.MusicPlayer(qaudio.make_music_backend(self.sound_log), self.media_real,
                                        lambda: 0 if self.sound.muted else self.sound.volume, self.sound_log)
        self.sprite_store = {}
        self.sprite_next = 1
        self.model_store = {}
        self.model_next = 1
        self.phys_store = {}
        self.phys_next = 1
        self.songs = qav.SongPlayer(self.sound)  # .qav songs: one voice, played in the background

    # ---- shared builtin helpers ---------------------------------------------------------------------
    def say(self, text):
        self.log.append(text)
        del self.log[:-500]

    def base_interp(self, proc=None):
        """An interpreter with the language builtins but no direct screen access."""
        interp = Interpreter()
        v = interp.globals.vars
        for k in list(v):
            if k.startswith("ui_"):
                del v[k]
        v["print"] = lambda *a: self.say(" ".join(fmt(x, False) for x in a))

        def _input(*a):
            raise QuillError("input() is not available in apps - use a text box in your window")
        v["input"] = _input

        def _sleep(s):
            time.sleep(min(0.2, max(0.0, float(s))))
        v["sleep"] = _sleep
        self.add_fs(v)
        self.add_os(v)
        v["os_try"] = self.make_try(interp)
        return interp

    def add_fs(self, v):
        vfs = self.vfs
        def chk(p, op):                      # normalise a path and check the account is allowed to touch it
            parts = norm(p)
            why = self.access(parts, op)
            if why:
                fail(why)
            return parts

        def stat_ok(p):                      # looking at something you may not open: it just "does not exist"
            parts = norm(p)
            return None if self.access(parts, "stat") else parts

        def _list(p="/"):
            parts = chk(p, "list")
            names = vfs.listdir(parts)
            if not parts and self.user != "":
                hide = set()
                if not self.is_core():
                    hide.update(("system", "system/"))
                if not self.has_admin():
                    hide.update(("systemconfig", "systemconfig/"))
                names = [n for n in names if (n[0] if isinstance(n, (list, tuple)) else n) not in hide]
            return names

        def _stat(p):
            parts = stat_ok(p)
            return None if parts is None else vfs.stat(parts)

        v["fs_abs"] = lambda cwd, p: join(norm(p, cwd))
        v["fs_list"] = _list
        v["fs_stat"] = _stat
        v["fs_exists"] = lambda p: _stat(p) is not None
        v["fs_isdir"] = lambda p: (_stat(p) or {}).get("type") == "dir"
        v["fs_read"] = lambda p: vfs.read(chk(p, "r"))
        v["fs_write"] = lambda p, t: vfs.write(chk(p, "w"), t)
        v["fs_append"] = lambda p, t: vfs.write(chk(p, "w"), t, append=True)
        v["fs_mkdir"] = lambda p: vfs.mkdir(chk(p, "w"))
        v["fs_rm"] = lambda p, rec=False: vfs.remove(chk(p, "w"), bool(rec))
        v["fs_mv"] = lambda a, b: vfs.move(chk(a, "r") and chk(a, "w"), chk(b, "w"))
        v["fs_cp"] = lambda a, b: vfs.move(chk(a, "r"), chk(b, "w"), copy=True)
        v["fs_usage"] = lambda: {"used": vfs.used(), "limit": vfs.limit}

    def make_try(self, interp):
        def _try(f, args=None):
            try:
                return {"ok": True, "value": interp.call(f, list(args or []))}
            except QuillError as e:
                if e.msg == "interrupted":
                    raise
                return {"ok": False, "error": e.msg}
            except (ZeroDivisionError, IndexError, KeyError, TypeError, ValueError, OSError, OverflowError) as e:
                return {"ok": False, "error": f"{type(e).__name__}: {e}"}
        return _try

    def add_os(self, v):
        def _pad(s, n):
            s, n = fmt(s, False), int(n)
            return s[:n] if len(s) >= n else s + " " * (n - len(s))

        def _rjust(s, n):
            s, n = fmt(s, False), int(n)
            return s[-n:] if len(s) >= n and n > 0 else (s if n <= 0 else " " * (n - len(s)) + s)

        def _find(s, sub, start=0):
            return str(s).find(str(sub), int(start))
        v["str_pad"], v["str_rjust"] = _pad, _rjust
        v["str_rep"] = lambda s, n: str(s) * max(0, min(int(n), 5000))
        v["str_find"] = _find
        v["str_replace"] = lambda s, a, b: str(s).replace(str(a), str(b)) if str(a) else str(s)
        v["str_trim"] = lambda s: str(s).strip()
        v["str_starts"] = lambda s, p: str(s).startswith(str(p))
        v["str_ends"] = lambda s, p: str(s).endswith(str(p))
        v["chr"] = lambda n: chr(int(n))
        v["ord"] = lambda c: ord(str(c)[0])
        v["int"] = lambda x: int(x)
        v["os_rand"] = lambda n: random.randrange(max(1, int(n)))
        v["os_time"] = lambda: time.strftime("%Y-%m-%d %H:%M:%S")
        v["os_clock"] = time.time
        v["os_user"] = lambda: self.user
        v["os_theme"] = lambda: dict(self.theme)
        v["os_uptime"] = lambda: int(time.time() - self.boot_time)
        v["os_version"] = lambda: VERSION
        v["os_rom_path"] = lambda: rom_dir()
        v["os_stats"] = self.stats
        v["os_sysinfo"] = qstats.detail
        v["os_fps_cap"] = lambda: self.fps_cap
        v["os_test_panic"] = self.test_panic
        v["os_panic_kinds"] = self.panic_kinds
        v["os_error_list"] = lambda: [[c, qerrors.CATALOG[c][0]] for c in qerrors.names()]
        v["os_error_info"] = lambda c: qerrors.info(c)
        v["os_error_sample"] = self.error_sample
        v["os_chars_check"] = self.chars_check
        v["os_chars_reset"] = self.chars_reset
        v["os_set_fps_cap"] = self.set_fps_cap
        v["os_ps"] = self.ps
        v["os_html_load"] = lambda: self.html.load()
        v["os_html_kind"] = lambda p: qhtml.kind_of(p)
        v["os_html_complete"] = self.html_complete
        v["os_html_fields"] = lambda tpl: qhtml.Html.fields(str(tpl))
        v["os_html_fill"] = lambda tpl, vals, ind=0: qhtml.Html.fill(str(tpl), dict(vals or {}), int(ind))
        v["os_html_catalog"] = self.html_catalog
        v["os_notice"] = self.next_notice
        v["os_site_cancel"] = lambda: self.site.cancel()
        v["os_site_assets"] = self.site_assets
        v["os_site_config"] = self.site_config
        v["os_site_set"] = self.site_set
        v["os_site_preview"] = self.site_preview
        v["os_site_export"] = self.site_export
        v["os_site_publish"] = self.site_publish
        v["os_site_status"] = lambda: self.site.status()
        v["os_site_project"] = lambda folder: qsite.clean_name(norm(folder)[-1] if norm(folder) else "")
        v["os_spell_load"] = self.spell_load
        v["os_spell_scan"] = lambda line: self.spell.scan(str(line))
        v["os_spell_valid"] = lambda w: self.spell.valid(str(w))
        v["os_spell_complete"] = lambda w, n=8: self.spell.complete(str(w), int(n))
        v["os_spell_suggest"] = lambda w, n=8: self.spell.suggest(str(w), int(n))
        v["os_spell_case"] = lambda typed, w: qspell.match_case(str(typed), str(w))
        v["os_spell_personal"] = lambda words: self.spell.set_personal(list(words))
        v["os_spell_word_at"] = lambda line, cx: self.spell.word_at(str(line), int(cx))
        v["os_spell_word_near"] = lambda line, cx: self.spell.word_near(str(line), int(cx))
        v["os_spell_gen"] = lambda: self.spell.gen
        v["os_spell_add"] = lambda w: self.spell.add_personal(str(w))
        v["os_spell_lang"] = lambda: self.spell_lang()
        v["os_spell_set_lang"] = self.spell_set_lang
        v["os_clip_get"] = self.get_clip
        v["os_clip_set"] = self.set_clip
        v["os_hash"] = self.hash_pw
        v["os_app_meta"] = self.app_meta
        v["os_log"] = lambda: list(self.log[-200:])
        v["host_expand"] = lambda p: core.expand(str(p))
        v["host_username"] = core.username
        v["host_import"] = self.host_import
        v["host_export"] = self.host_export
        v["host_pick"] = self.host_pick
        v["os_install"] = self.install
        v["os_uninstall"] = self.uninstall
        v["os_exec"] = self.exec_text
        v["key_pending"] = self.key_pending_get
        v["key_ack"] = self.key_ack
        v["user_list"] = self.user_list
        v["user_is_admin"] = lambda name=None: self.has_admin(name) if name is not None else (self.user != "" and self.has_admin())
        v["user_is_system"] = lambda: self.is_core()
        v["user_is_core"] = lambda: self.is_core()          # old name, same meaning
        v["user_add"] = self.user_add
        v["user_passwd"] = self.user_passwd
        v["user_delete"] = lambda name, keep=False: self.user_delete(name, bool(keep))
        v["data_check"] = self.data_check
        v["data_backup"] = lambda target, apw="", tpw="", dest="": self.acct_backup(target, apw, tpw, dest)
        v["data_restore"] = lambda src, target, apw="", bpw="": self.acct_restore(src, target, apw, bpw)
        v["data_wipe"] = lambda target, apw="": self.acct_wipe(target, apw)
        v["disk_wipe"] = lambda apw="", phrase="": self.disk_wipe(apw, phrase)
        v["user_grant"] = lambda name: self.user_grant(name, True)
        v["user_revoke"] = lambda name: self.user_grant(name, False)
        v["os_cfg_get"] = self.cfg_get
        v["os_cfg_set"] = self.cfg_set
        self.add_sound(v)
        self.add_music(v)
        self.add_qav(v)
        self.add_compose(v)
        self.add_compiler(v)
        self.add_usb(v)

    # ---- sound -----------------------------------------------------------------------------------------
    def sound_log(self, text):
        if self.sound.backend.name == "log":
            try:
                with open(self.sound.log_path, "a", encoding="utf-8") as f:
                    f.write(json.dumps({"t": round(time.time(), 3), "label": text}) + "\n")
            except OSError:
                pass

    def set_media_dir(self, path, save=True):
        path = core.expand(str(path)).strip().strip('"') if path else ""
        if path and not os.path.isdir(path):
            if save:
                return {"ok": False, "error": "That folder does not exist: " + path}
            self.vfs.media_root = ""
            return {"ok": True, "path": ""}
        self.vfs.media_root = os.path.abspath(path) if path else ""
        if save:
            self.cfg_set("media_dir", self.vfs.media_root)
        return {"ok": True, "path": self.vfs.media_root}

    def media_real(self, vpath):
        """Real file for a virtual /media/... path (None when it is not a file inside the media folder)."""
        try:
            parts = norm(vpath)
        except QuillError:
            return None
        if not parts or parts[0] != "media" or not self.vfs.media_root:
            return None
        rp = self.vfs.rom_path(parts)
        return rp if os.path.isfile(rp) else None

    # ---- USB drives --------------------------------------------------------------------------------------
    @staticmethod
    def usb_letter(d):
        d = str(d).strip().strip("/\\").upper()
        if d.startswith("USB/"):
            d = d[4:]
        d = d.rstrip(":\\/")
        return d[:1] if len(d) == 1 and d.isalpha() else ""

    def usb_gone(self, letter):
        self.vfs.usb.pop(letter, None)

    def usb_list(self):
        return [{"drive": d["drive"], "label": d["label"], "size": d["size"], "size_text": qusb.human(d["size"]),
                 "removable": d["removable"], "mounted": d["drive"] in self.vfs.usb}
                for d in self.usbw.list()]

    def usb_mount(self, drive):
        let = self.usb_letter(drive)
        d = self.usbw.get(let) if let else None
        if d is None:
            return {"ok": False, "error": "No drive '" + str(drive) + "' was detected. Type  mount  to list the drives."}
        if let in self.vfs.usb:
            return {"ok": True, "path": "/usb/" + let, "note": "already mounted"}
        if not d["removable"]:
            bad = self.need_admin("mount a drive that is not removable")
            if bad:
                return bad
        if not os.path.isdir(d["root"]):
            return {"ok": False, "error": "The drive is not ready."}
        self.vfs.usb[let] = d["root"]
        return {"ok": True, "path": "/usb/" + let}

    def usb_unmount(self, drive):
        let = self.usb_letter(drive)
        if not let or let not in self.vfs.usb:
            return {"ok": False, "error": "That drive is not mounted."}
        del self.vfs.usb[let]
        return {"ok": True}

    def usb_events(self, reader="x"):
        last = self.usb_seen.get(str(reader), 0)
        evs, newest = self.usbw.since(last)
        self.usb_seen[str(reader)] = newest
        return evs

    def usb_guard(self, real):
        """Real-path import/export must not sneak around the mount step for a detected removable drive."""
        key = os.path.normcase(os.path.abspath(real))
        for d in self.usbw.list():
            if not d["removable"] or d["drive"] in self.vfs.usb:
                continue
            root = os.path.normcase(os.path.abspath(d["root"])).rstrip(os.sep)
            if key == root or key.startswith(root + os.sep):
                fail("Drive " + d["drive"] + ": is a USB drive that is not mounted - type  mount " + d["drive"] + ":  first.")

    def qav_compiled(self, text):
        """(ParseResult, Song) for a song text; the last few are kept so the Editor can ask every frame."""
        text = str(text)
        key = (len(text), hash(text))
        hit = self.qav_cache.get(key)
        if hit is None:
            pr = qav.parse(text)
            hit = (pr, qav.compile_song(text, pr))
            if len(self.qav_cache) > 6:
                self.qav_cache.clear()
            self.qav_cache[key] = hit
        return hit

    def add_qav(self, v):
        sp = self.songs

        def info(text):
            return qav.song_info(self.qav_compiled(text)[1])

        def colour(lines):
            return self.qav_compiled("\n".join(str(x) for x in lines))[0].spans

        def play_text(text, start=0, speed=0, label=""):
            song = self.qav_compiled(text)[1]
            if not song.ok:
                errs = song.errors
                return {"ok": False, "error": song.first_error(), "line": errs[0][0] if errs else -1, "col": errs[0][1] if errs else 0}
            if speed:
                sp.set_speed(speed)
            sp.play(song, float(start or 0), str(label))
            return {"ok": True, "error": "", "line": -1, "col": 0, "title": song.title, "length": int(song.length),
                    "warnings": len([x for x in song.issues if x[2] == "warn"])}

        def play_notes(notes, tempo=120):
            r = qav.snippet_song(notes, tempo)
            song = r
            if not song.ok:
                fail("play: " + song.first_error().replace("line 2: ", ""))
            sp.play(song, 0.0, "play()")
            return True

        v["qav_info"] = info
        v["qav_colour"] = colour
        v["qav_play"] = play_text
        v["qav_stop"] = lambda: sp.stop()
        v["qav_pause"] = lambda: sp.pause()
        v["qav_resume"] = lambda: sp.resume()
        v["qav_toggle"] = lambda: sp.toggle()
        v["qav_seek"] = lambda ms: sp.seek(ms)
        v["qav_speed"] = lambda x=None: sp.set_speed(x) if x is not None else sp.speed
        v["qav_loop"] = lambda flag=None: sp.set_loop(flag) if flag is not None else sp._looping()
        v["qav_state"] = lambda: sp.status()
        def lib_dir():
            return os.path.join(rom_dir(), "songs")

        def lib_list():
            # the songs that come with Quill OS: every user can play them, but /system itself stays closed to normal users
            try:
                return sorted(n for n in os.listdir(lib_dir()) if n.lower().endswith(".qav") and os.path.isfile(os.path.join(lib_dir(), n)))
            except OSError:
                return []

        def lib_read(name):
            name = str(name)
            if name not in lib_list():
                fail("there is no built-in song called " + name)
            with open(os.path.join(lib_dir(), name), "rb") as f:
                return f.read().decode("utf-8", "replace").replace("\r\n", "\n")

        v["qav_lib"] = lib_list
        v["qav_lib_read"] = lib_read
        v["qav_now"] = lambda: (qav.song_info(sp.song) if sp.song is not None else None)
        v["play"] = play_notes

    def add_compiler(self, v):
        """the Compiler: check a program without running it, compile it, list its stack code, write a .qc file"""
        kernel = self
        MAX = 400000

        def known():
            return kernel.app_names if kernel.app_names is not None else frozenset(v)

        def build(text, name, do_opt, parts_only=False):
            text = str(text)
            if len(text) > MAX:
                fail("that program is longer than %d characters" % MAX)
            T = time.perf_counter
            r = {"ok": False, "fatal": False, "errors": 0, "warnings": 0, "diags": [], "lines": text.count("\n") + 1,
                 "bytes": len(text.encode("utf-8")), "nodes": 0, "functions": 0, "statements": 0,
                 "folded": 0, "simplified": 0, "dead": 0, "nodes_after": 0, "qc_size": 0, "sha": "",
                 "t_parse": 0.0, "t_check": 0.0, "t_opt": 0.0, "t_write": 0.0, "optimized": bool(do_opt)}
            t0 = T()
            try:
                ast = quillc.parse_source(text)
            except QuillError as e:
                r["diags"].append(["error", int(e.line or 0), e.msg])
                r.update(fatal=True, errors=1)
                r["t_parse"] = (T() - t0) * 1000
                return r, None
            except RecursionError:
                r["diags"].append(["error", 0, "the program is nested too deeply"])
                r.update(fatal=True, errors=1)
                return r, None
            r["t_parse"] = (T() - t0) * 1000
            r["nodes"] = quillc.count_nodes(ast)
            r["functions"] = quillc.count_tag(ast, "fn")
            r["statements"] = sum(quillc.count_tag(ast, t) for t in ("let", "assign", "expr", "if", "while", "for",
                                                                      "return", "break", "continue"))
            t0 = T()
            try:
                diags = quillc.analyze(ast, known())
            except RecursionError:
                diags = [("warning", 0, "the program is nested too deeply to check completely")]
            except Exception as e:
                diags = [("warning", 0, "the checker stopped early (%s)" % type(e).__name__)]
            r["t_check"] = (T() - t0) * 1000
            r["diags"] = [[d[0], int(d[1] or 0), str(d[2])] for d in diags]
            r["errors"] = sum(1 for d in r["diags"] if d[0] == "error")
            r["warnings"] = sum(1 for d in r["diags"] if d[0] != "error")
            r["ok"] = r["errors"] == 0
            if parts_only or not r["ok"]:
                return r, ast
            t0 = T()
            stats = {"nodes_before": r["nodes"], "nodes_after": r["nodes"], "folded": 0, "simplified": 0, "dead": 0}
            out = ast
            if do_opt:
                try:
                    out, stats = quillc.optimize(ast)
                except RecursionError:
                    out = ast
            stats["functions"] = r["functions"]
            stats["statements"] = r["statements"]
            r["t_opt"] = (T() - t0) * 1000
            r["folded"], r["simplified"], r["dead"] = stats.get("folded", 0), stats.get("simplified", 0), stats.get("dead", 0)
            r["nodes_after"] = stats.get("nodes_after", r["nodes"])
            meta = {"format": quillc.IR_FORMAT, "compiler": quillc.COMPILER_VERSION, "language": quillc.LANGUAGE_VERSION,
                    "source": os.path.basename(str(name)), "optimized": bool(do_opt),
                    "sha256": hashlib.sha256(text.encode("utf-8")).hexdigest(),
                    "created": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
            t0 = T()
            blob = quillc.dumps_qc(out, meta, stats)
            r["t_write"] = (T() - t0) * 1000
            r["qc_size"] = len(blob)
            r["sha"] = meta["sha256"][:12]
            r["_out"] = (out, meta, stats)
            return r, out

        def public(r):
            return {k: v2 for k, v2 in r.items() if not k.startswith("_")}

        def check(text):
            r, _ = build(text, "program.q", False, True)
            return public(r)

        def compile_(text, name="program.q", do_opt=True):
            r, _ = build(text, name, bool(do_opt))
            return public(r)

        def listing(text):
            r, ast = build(text, "program.q", False, True)
            if not r["ok"] or ast is None:
                return []
            try:
                return [str(x) for x in quillc.disassemble(ast)[:6000]]
            except Exception as e:
                fail("cannot list that program: %s" % e)

        def export(text, real, name="program.q", do_opt=True):
            r, _ = build(text, name, bool(do_opt))
            if not r["ok"]:
                fail("the program has errors - fix them first")
            real = os.path.abspath(core.expand(str(real).strip().strip('"')))
            kernel.usb_guard(real)
            out, meta, stats = r["_out"]
            try:
                os.makedirs(os.path.dirname(real), exist_ok=True)
                quillc.dump_qc(real, out, meta, stats)
            except OSError as e:
                fail("cannot write %s: %s" % (real, e.strerror))
            return real

        v["comp_check"] = check
        v["comp_compile"] = compile_
        v["comp_listing"] = listing
        v["comp_export"] = export

    def add_compose(self, v):
        """the Music Composer: notes <-> .qav text, and a single note to listen to"""
        sp = self.songs

        def to_text(d):
            try:
                return qcompose.to_text(d)
            except (ValueError, TypeError, IndexError, KeyError) as e:
                fail("the song can not be written: " + str(e))

        def load(text):
            try:
                return qcompose.from_text(str(text)[:qav.MAX_TEXT])
            except Exception as e:
                return {"ok": False, "error": "that song could not be read: " + str(e)}

        def preview(midi, beats=1.0, tempo=120, wave="square", volume=80):
            # one note, now (it replaces whatever is playing)
            try:
                text = qcompose.to_text({"tempo": tempo, "wave": wave, "volume": volume, "notes": [[int(midi), float(beats), ""]]})
                song = qav.compile_song(text)
            except (ValueError, TypeError) as e:
                return False
            if not song.ok:
                return False
            sp.play(song, 0.0, "composer")
            return True

        v["compose_text"] = to_text
        v["compose_load"] = load
        v["compose_note"] = preview

    def add_usb(self, v):
        v["usb_list"] = self.usb_list
        v["usb_mount"] = self.usb_mount
        v["usb_unmount"] = self.usb_unmount
        v["usb_events"] = self.usb_events

    def add_music(self, v):
        mp = self.music

        def _reply(r):
            return {"ok": bool(r.get("ok")), "error": r.get("error", "")}

        v["media_dir"] = lambda: self.vfs.media_root
        v["media_set"] = lambda p: self.set_media_dir(p)          # the music folder is open to every user
        v["media_info"] = lambda p: (qaudio.probe(self.media_real(p)) if self.media_real(p) else {"format": "", "len": 0, "title": "", "artist": "", "album": ""})
        v["music_play"] = lambda p: _reply(mp.play_queue([p], 0))
        v["music_queue"] = lambda paths, start=0: _reply(mp.play_queue(list(paths), start))
        v["music_pause"] = lambda: mp.pause()
        v["music_resume"] = lambda: mp.resume()
        v["music_toggle"] = lambda: mp.toggle()
        v["music_stop"] = lambda: mp.stop()
        v["music_next"] = lambda: mp.next()
        v["music_prev"] = lambda: mp.prev()
        v["music_seek"] = lambda ms: mp.seek(ms)
        v["music_repeat"] = lambda mode=None: mp.set_repeat(mode) if mode is not None else mp.repeat
        v["music_shuffle"] = lambda flag=None: mp.set_shuffle(flag) if flag is not None else mp.shuffle
        v["music_state"] = lambda: mp.snapshot()

    def load_sound_cfg(self):
        try:
            self.sound.set_volume(int(self.cfg_get("snd_vol", "60") or 60))
        except ValueError:
            pass
        self.sound.set_muted(self.cfg_get("snd_mute", "0") == "1")
        self.sound.set_events(self.cfg_get("snd_events", "1") != "0")

    def add_sound(self, v):
        snd = self.sound

        def _volume(val=None):
            if val is not None:
                snd.set_volume(val)
                self.cfg_set("snd_vol", snd.volume)
                self.music.apply_volume()
                self.songs.apply_volume()
            return snd.volume

        def _mute(flag=None):
            if flag is not None:
                snd.set_muted(flag)
                self.cfg_set("snd_mute", "1" if snd.muted else "0")
                self.music.apply_volume()
                self.songs.apply_volume()
            return snd.muted

        def _events(flag=None):
            if flag is not None:
                snd.set_events(flag)
                self.cfg_set("snd_events", "1" if snd.events_on else "0")
            return snd.events_on

        v["snd_beep"] = lambda freq=880, ms=120, wave="square": snd.beep(freq, ms, str(wave))
        v["snd_tone"] = lambda seq: snd.tone(seq)
        v["snd_event"] = lambda name, force=False: snd.event(name, bool(force))
        v["snd_stop"] = lambda: snd.stop()
        v["snd_reset"] = lambda: (self.music.reset(), self.songs.stop(), snd.reset())[2]
        v["snd_volume"] = _volume
        v["snd_mute"] = _mute
        v["snd_events"] = _events
        v["snd_info"] = lambda: snd.info()

    def spell_lang(self):
        return "us" if self.cfg_get("spell_lang", "gb") == "us" else "gb"

    # ---- disk size changed from the Installer ----
    def resize_marker(self):
        return self.vfs.image + ".resize"

    def apply_resize_marker(self, silent=False):
        """The Installer leaves  quillos.disk.resize  (the new size in MB) next to the disk.  It is applied here, and
        a box asks for a restart - this is a normal message, never a kernel panic."""
        mk = self.resize_marker()
        try:
            if not os.path.isfile(mk):
                return
            with open(mk, "r", encoding="utf-8", errors="replace") as f:
                raw = f.read().strip()
            os.remove(mk)
            mb = int(raw)
        except (OSError, ValueError):
            try:
                os.remove(mk)
            except OSError:
                pass
            return
        if mb < 1 or mb * 1024 * 1024 > MAX_LIMIT:
            if not silent:
                self.notices.append({"title": "Disk size not changed", "restart": False,
                                     "text": "The size %s MB is not allowed (1 to %d MB)." % (raw, MAX_LIMIT // 1024 // 1024)})
            return
        used = self.vfs.used()
        if mb * 1024 * 1024 < used:
            if not silent:
                self.notices.append({"title": "Disk size not changed", "restart": False,
                                     "text": "%d MB is smaller than the %.1f MB already stored. The disk keeps its size of %d MB." % (
                                         mb, used / 1048576.0, self.vfs.limit // 1048576)})
            return
        self.vfs.limit = mb * 1024 * 1024
        self.vfs.dirty = True
        self.vfs.sync(True)
        if not silent:
            self.notices.append({"title": "Disk size changed", "restart": True,
                                 "text": "The Quill OS disk size has been changed to %d MB. The system must be restarted to finish "
                                         "applying it. Save any unfinished work in your open apps first." % mb})

    def next_notice(self):
        if not self.notices:
            self.apply_resize_marker()
        return self.notices.pop(0) if self.notices else None

    # ---- websites (the Site app and the publish command) ----
    def site_cfg_parts(self):
        return ["home", self.user, ".site_config"]

    def site_read_cfg(self):
        cfg = {}
        try:
            for line in self.vfs.read(self.site_cfg_parts()).split("\n"):
                if "=" in line:
                    k, _, val = line.partition("=")
                    cfg[k.strip()] = val.strip()
        except QuillError:
            pass
        return cfg

    def site_config(self):
        c = self.site_read_cfg()
        return {"account": c.get("account", ""), "assets": c.get("assets", ""), "has_token": c.get("token", "") != ""}

    def site_project_of(self, path):
        parts = norm(path)
        if len(parts) >= 4 and parts[0] == "home" and parts[2] == "sites":
            return join(parts[:4])
        return ""

    def site_names(self, folder):
        parts = norm(folder)
        out = []

        def walk(pp, rel):
            if len(out) > 300:
                return
            for n in self.vfs.listdir(pp):
                nm = n.rstrip("/")
                if nm.startswith("."):
                    continue
                if n.endswith("/"):
                    walk(pp + [nm], rel + nm + "/")
                else:
                    out.append(rel + nm)
        if not self.access(parts, "list"):
            walk(parts, "")
        for a in qsite.list_assets(self.site_read_cfg().get("assets", ""), 200):
            if a not in out:
                out.append(a)
        return out

    def html_catalog(self, kind):
        if str(kind) == "qav":
            return (self.qavdict.load() and self.qavdict.catalog()) or []
        if str(kind) == "qsp":
            return qsprite.catalog()
        if str(kind) == "qm3":
            return qmodel.catalog()
        return (self.html.load() and self.html.catalog(str(kind))) or []

    def html_complete(self, kind, lines, cy, cx, path=""):
        if str(kind) == "qsp":
            return qsprite.complete([str(x) for x in lines], int(cy), int(cx))
        if str(kind) == "qm3":
            return qmodel.complete([str(x) for x in lines], int(cy), int(cx))
        if str(kind) == "qav":
            if not self.qavdict.load():
                return [0, []]
            return self.qavdict.complete([str(x) for x in lines], int(cy), int(cx))
        if not self.html.load():
            return [0, []]
        return self.html.complete(str(kind), lines, int(cy), int(cx), self.site_names, self.site_project_of(path))

    def site_assets(self):
        return qsite.list_assets(self.site_read_cfg().get("assets", ""))

    def site_set(self, key, val):
        if key not in ("account", "token", "assets"):
            fail("unknown setting")
        c = self.site_read_cfg()
        c[key] = str(val).strip().strip('"')
        if c[key] == "":
            c.pop(key, None)
        self.vfs.write(self.site_cfg_parts(), "".join("%s=%s\n" % (k, c[k]) for k in ("account", "token", "assets") if k in c))
        return True

    def site_collect(self, folder):
        parts = norm(folder)
        why = self.access(parts, "list")
        if why:
            fail(why)
        files = {}

        def walk(pp, rel):
            for n in self.vfs.listdir(pp):
                isdir = n.endswith("/")
                name = n.rstrip("/")
                if name.startswith("."):
                    continue
                if len(files) >= qsite.MAX_FILES:
                    fail("too many files in the site")
                if isdir:
                    walk(pp + [name], rel + name + "/")
                else:
                    if self.access(pp + [name], "r"):
                        continue
                    files[rel + name] = self.vfs.read(pp + [name]).encode("utf-8")
        walk(parts, "")
        try:
            return qsite.merge_assets(files, self.site_read_cfg().get("assets", ""))
        except ValueError as e:
            fail(str(e))

    def site_preview(self, folder):
        site = self.site_collect(folder)
        if not site:
            fail("this site has no files yet")
        try:
            return self.site.preview(site)
        except OSError as e:
            fail("cannot start the preview: " + str(e))

    def site_export(self, folder, real):
        site = self.site_collect(folder)
        real = os.path.abspath(core.expand(str(real).strip().strip('"')))
        self.usb_guard(real)
        try:
            n = self.site.export(site, real)
        except OSError as e:
            fail("cannot write %s: %s" % (real, e.strerror))
        return [n, real]

    def site_publish(self, folder):
        c = self.site_read_cfg()
        if not c.get("account") or not c.get("token"):
            fail("set the Cloudflare Account ID and API token first (S in the Site app)")
        site = self.site_collect(folder)
        if not site:
            fail("this site has no files yet")
        try:
            self.site.publish(site, c["account"], norm(folder)[-1] if norm(folder) else "site", c["token"])
        except ValueError as e:
            fail(str(e))
        return True

    def spell_set_lang(self, lang):
        lang = "us" if str(lang).lower() == "us" else "gb"
        self.cfg_set("spell_lang", lang)
        self.spell.set_lang(lang)
        return lang

    def spell_load(self):
        """Decompresses the dictionary the first time it is asked for in a session.  Returns {"ok", "lang", "error"}."""
        ok = self.spell.load()
        self.spell.set_lang(self.spell_lang())
        return {"ok": ok, "lang": self.spell.lang, "error": self.spell.error}

    def get_clip(self):
        """The REAL clipboard of the computer (so text copied in Windows can be pasted); the OS's own copy if it cannot be read."""
        try:
            t = qconsole.paste_text()
        except Exception:
            t = None
        if t is None:
            return self.clipboard
        return str(t).replace("\r\n", "\n").replace("\r", "\n")[:100000]

    def set_clip(self, s):
        self.clipboard = str(s)[:100000]
        try:
            return bool(qconsole.copy_text(self.clipboard)[0])
        except Exception:
            return False

    # ---- config file (/systemconfig/config, key=value lines) ----------------------------------------------------
    def cfg_get(self, key, default=""):
        try:
            for line in self.vfs.read(["systemconfig", "config"]).split("\n"):
                if "=" in line:
                    k, val = line.split("=", 1)
                    if k == key:
                        return val
        except QuillError:
            pass
        return default

    def cfg_set(self, key, val):
        lines, found = [], False
        try:
            lines = self.vfs.read(["systemconfig", "config"]).split("\n")
        except QuillError:
            pass
        out = []
        for line in lines:
            if line.startswith(str(key) + "="):
                out.append(f"{key}={val}")
                found = True
            elif line:
                out.append(line)
        if not found:
            out.append(f"{key}={val}")
        self.vfs.write(["systemconfig", "config"], "\n".join(out) + "\n")

    # ---- apps ---------------------------------------------------------------------------------------------
    app_names = None            # every name a program can use (set when the first app is loaded); the Compiler checks against it

    def app_meta(self, path):
        parts = norm(path)
        try:
            text = self.vfs.read(parts)
        except QuillError:
            return None
        return parse_meta(text, parts[-1] if parts else "app")

    def load(self, path, args=None):
        parts = norm(path)
        text = self.vfs.read(parts)
        try:
            ast = Parser(lex(text)).program()
        except QuillError as e:
            fail(f"{parts[-1]}: error on line {e.line}: {e.msg}")
        except RecursionError:
            fail("the program is nested too deeply")
        pid = self.next_pid
        self.next_pid += 1
        meta = parse_meta(text, parts[-1])
        proc = Proc(pid, join(parts), meta["name"], meta)
        interp = self.base_interp(proc)
        proc.interp = interp
        v = interp.globals.vars
        v["win_text"] = lambda x, y, s, fg=None, bg=None: self.win_text(proc, x, y, s, fg, bg)
        v["win_rect"] = lambda x, y, w, h, bg=None: self.win_rect(proc, x, y, w, h, bg)
        v["win_size"] = lambda: [proc.ctx[2], proc.ctx[3]]
        v["win_title"] = lambda s: setattr(proc, "title", str(s)[:60])
        v["os_launch"] = lambda p, a=None: proc.reqs.append({"op": "launch", "path": str(p), "args": a})
        def _busy(f):
            proc.busy = bool(f)
            proc.fast = (f == 2 and not isinstance(f, bool))
        v["os_busy"] = _busy
        self.add_paint(proc, v)
        self.add_sprite(proc, v)
        self.add_model(proc, v)
        self.add_physics(proc, v)
        def _key_held(name):
            # Real "is this key physically down right now" (Windows only; nil elsewhere).
            if os.name != "nt":
                return None
            try:
                import ctypes
                vk = {"left": 0x25, "up": 0x26, "right": 0x27, "down": 0x28, "space": 0x20}.get(str(name))
                if vk is None:
                    return None
                return bool(ctypes.windll.user32.GetAsyncKeyState(vk) & 0x8000)
            except Exception:
                return None
        v["os_key_held"] = _key_held
        v["os_exit"] = lambda: proc.reqs.append({"op": "close"})
        v["os_test_busy"] = lambda target="", seconds=12, save=False: self.test_busy(proc, target, seconds, save)
        v["os_test_busy_result"] = self.take_busy_test_result
        v["os_screen"] = lambda mode="status": self.screen_mode(mode)
        v["os_kill"] = lambda pid: proc.reqs.append({"op": "kill", "pid": int(pid)})
        v["os_notify"] = lambda s: proc.reqs.append({"op": "notify", "text": str(s)[:80]})
        v["os_kernel"] = lambda: proc.reqs.append({"op": "kernel"})
        v["os_power"] = lambda what: proc.reqs.append({"op": "power", "what": str(what)})
        v["os_set_theme"] = lambda name: proc.reqs.append({"op": "theme", "name": str(name)})
        v["os_set_limit"] = lambda mb: proc.reqs.append({"op": "limit", "mb": int(mb)})
        v["os_logout"] = lambda: proc.reqs.append({"op": "logout"})
        v["os_lock"] = lambda: proc.reqs.append({"op": "lock"})
        v["os_args"] = args if isinstance(args, list) else []
        if self.app_names is None:
            self.app_names = frozenset(v)
        self.procs[pid] = proc
        self.guarded(proc, lambda: interp.block(ast, interp.globals))
        return pid

    def guarded(self, proc, fn):
        st = {"timer": None, "done": False}

        def arm():
            tm = threading.Timer(CALL_BUDGET, fire)
            tm.daemon = True
            st["timer"] = tm
            tm.start()

        def fire():
            if st["done"]:
                return
            # time spent in the file picker does not count: wait for a fresh budget after it closes
            if self.in_dialog or time.time() - self.dialog_end < CALL_BUDGET:
                arm()
                return
            if clock["box"]:                      # the "System is busy" box is up: it has its own, longer deadline
                arm()
                return
            proc.interp.interrupted = True

        t0 = time.perf_counter()
        clock = {"t": t0, "last": 0.0, "box": False, "deadline": 0.0, "why": "", "test": None}
        spin = "|/-\\"

        def beat():
            # called by the app's interpreter every ~2000 statements: BUSY tag after BUSY_AFTER s, full box after BUSY_BOX_AFTER s
            now = time.perf_counter()
            if self.in_dialog or time.time() - self.dialog_end < 0.5:
                clock["t"] = now                      # waiting for YOU in the file picker is not "busy"
                return
            el = now - clock["t"]
            if el < BUSY_AFTER or now - clock["last"] < 0.2:
                return
            clock["last"] = now
            if el >= BUSY_BOX_AFTER or clock["box"]:
                self.busy_box(proc, clock, el)
            else:
                self.show_busy_tag(el, spin[int(el * 6) % 4])

        proc.interp.heartbeat = beat
        arm()
        try:
            tst = proc.test_busy
            if tst:
                proc.test_busy = None
                self.run_busy_test(proc, clock, beat, tst, arm, st)
                clock.update({"t": time.perf_counter(), "last": 0.0, "box": False, "why": "", "test": None})
            return fn()
        except QuillError as e:
            if e.msg == "interrupted":
                proc.error = clock["why"] or f"not responding (stopped after {CALL_BUDGET:.0f}s)"
            else:
                proc.error = f"line {e.line or proc.interp.line}: {e.msg}"
        except (quill.ReturnEx, quill.BreakEx, quill.ContinueEx):
            proc.error = "return/break/continue used outside a function or loop"
        except RecursionError:
            proc.error = "stack overflow"
        except ZeroDivisionError:
            proc.error = f"line {proc.interp.line}: division by zero"
        except (Reboot, Shutdown):
            raise
        except Exception as e:
            qout.log_exception(f"app {proc.name}", e)
            proc.error = f"line {proc.interp.line}: {type(e).__name__}: {e}"
        finally:
            st["done"] = True
            if st["timer"] is not None:
                st["timer"].cancel()
            proc.interp.heartbeat = None
            proc.interp.interrupted = False
            proc.cpu += time.perf_counter() - t0
            proc.calls += 1
            if clock["box"]:
                self.close_busy_box()
                if proc.error and clock["why"]:            # a real stop: make sure nothing is lost
                    try:
                        self.vfs.sync()
                    except Exception:
                        pass
        return None

    def show_busy_tag(self, elapsed, spin):
        """Yellow BUSY tag at the right end of the top bar, painted straight onto the screen (the next normal redraw removes it)."""
        try:
            import quill_ui
            tag = " %s BUSY %.1fs " % (spin, elapsed)
            cols = quill_ui._state["size"][0]
            quill_ui.overlay(cols - len(tag), 0, tag, "#0000aa", "#ffff55")
        except Exception:
            pass

    # ---- the full-screen "System is busy" box (like Windows 9x) ---------------------------------------------------
    def busy_box(self, proc, clock, el):
        """Called from the stuck app's own interpreter.  First call opens the box; later calls refresh the clock,
        read the keyboard and, on Esc or when the deadline passes, ask the app to stop (clock['why'] says why)."""
        try:
            import quill_ui
        except Exception:
            return
        test = clock["test"]
        first = not clock["box"]
        if first:
            clock["box"] = True
            clock["deadline"] = BUSY_BOX_BUDGET
            quill_ui.poll_keys()                    # keys typed while the app was stuck must not count as an answer
        for k in quill_ui.poll_keys():
            if k == "esc":
                clock["why"] = "stopped by you (Esc) after %.1fs" % el
                proc.interp.interrupted = True
                return
            clock["deadline"] = el + BUSY_BOX_BUDGET   # any other key: keep waiting, a fresh stretch
        if el >= clock["deadline"]:
            clock["why"] = "not responding (stopped after %.0fs)" % clock["deadline"]
            proc.interp.interrupted = True
            return
        try:
            quill_ui.paint(self.busy_box_items(proc, el, clock["deadline"], test, full=first))
        except Exception:
            pass

    def busy_box_items(self, proc, el, deadline, test, full=True):
        import quill_ui
        cols, rows = quill_ui._state["size"]
        BG, FG, YEL, CY, DIM = "#0000aa", "#ffffff", "#ffff55", "#55ffff", "#aaaaaa"
        name = str(proc.title or proc.name)[:30]
        w = max(30, min(cols - 4, 76))
        x0 = max(0, (cols - w) // 2)
        left = x0 + 3
        top = max(0, (rows - 17) // 2)
        items = []
        if full:
            for y in range(rows):
                items.append((0, y, " " * cols, FG, BG))
            h = 17
            items.append((x0, top, "┌" + "─" * (w - 2) + "┐", FG, BG))
            for y in range(1, h - 1):
                items.append((x0, top + y, "│" + " " * (w - 2) + "│", FG, BG))
            items.append((x0, top + h - 1, "└" + "─" * (w - 2) + "┘", FG, BG))
            items.append((x0 + 1, top, (" System is busy" + ("  (TEST)" if test else "")).ljust(w - 2), BG, YEL))
            items.append((left, top + 2, "%s is taking longer than expected to respond." % name, FG, BG))
            items.append((left + 2, top + 4, "*  Press ", FG, BG))
            items.append((left + 11, top + 4, "Esc", YEL, BG))
            items.append((left + 15, top + 4, ("to end %s and return to Quill OS." % name) if not test
                          else "to end this test.", FG, BG))
            items.append((left + 2, top + 5, "*  Press ", FG, BG))
            items.append((left + 11, top + 5, "any other key", YEL, BG))
            items.append((left + 25, top + 5, "to keep waiting.", FG, BG))
            if test:
                items.append((left, top + 7, "TEST: nothing is really stopped. %s keeps running." % name, CY, BG))
            else:
                items.append((left, top + 7, "Your files are safe: only this program will be stopped.", CY, BG))
            note = ("The disk is saved afterwards only with 'backup'." if test
                    else "Task Manager shows the program as 'stopped' afterwards.")
            items.append((left, top + 14, note[: w - 6], DIM, BG))
        remaining = max(0.0, deadline - el)
        items.append((left, top + 9, ("Waiting " + ("%.1f" % el).rjust(5) + " s").ljust(22) +
                      ("Stops by itself in " + ("%.1f" % remaining).rjust(4) + " s").ljust(w - 28), DIM, BG))
        items.append((left + 8, top + 9, ("%.1f" % el).rjust(5), YEL, BG))
        bw = w - 8
        filled = int(bw * min(1.0, el / max(0.1, deadline)))
        items.append((left, top + 11, "█" * filled, YEL, BG))
        items.append((left + filled, top + 11, "░" * (bw - filled), YEL, BG))
        return items

    def close_busy_box(self):
        try:
            import quill_ui
            quill_ui.invalidate()
            quill_ui.poll_keys()                    # throw away the key that answered the box
        except Exception:
            pass

    # ---- test busy: a pretend hang, so the feature can be tried without a really slow program -------------------------
    def run_busy_test(self, proc, clock, beat, tst, arm, st):
        """Runs INSIDE the next call of the chosen app (so the real code path is used): waits `seconds`, calling the
        heartbeat like a stuck interpreter would.  Esc or the deadline only end the pretend hang; nothing is stopped."""
        secs = float(tst["seconds"])
        clock["test"] = True
        t_start = time.perf_counter()
        clock["t"] = t_start
        verdict = "the pretend hang ran its full %.0fs" % secs
        while time.perf_counter() - t_start < secs:
            time.sleep(0.02)
            beat()
            if proc.interp.interrupted:
                proc.interp.interrupted = False
                verdict = ("you pressed Esc: a real stop would have happened here"
                           if clock["why"].startswith("stopped by you") else
                           "the deadline passed: a real stop would have happened here")
                break
        took = time.perf_counter() - t_start
        if clock["box"]:
            self.close_busy_box()
        if st["timer"] is not None:
            st["timer"].cancel()
        arm()
        msg = "Busy test on %s finished after %.1fs: %s." % (proc.title or proc.name, took, verdict)
        if tst.get("save"):
            try:
                self.vfs.sync(True)
                msg += " The disk was saved (backup)."
            except Exception as e:
                msg += " Saving the disk failed: %s" % e
        else:
            msg += " Nothing was saved."
        self.busy_test_result = msg

    # ---- fullscreen / window / maximized (qscreen.py) ----------------------------------------------------------------
    def screen_mode(self, mode="status"):
        """fullscreen | window | max | toggle | status.  The change can take a second or two, so the calling app's safety stop is
        paused meanwhile.  A successful change is remembered and used again at the next start."""
        saved = (self.in_dialog, self.dialog_end)
        self.in_dialog = True
        try:
            r = qscreen.set_mode(mode)
        finally:
            self.in_dialog = saved[0]
            self.dialog_end = time.time()
        if r.get("ok") and str(mode).lower() not in ("status", "", "debug"):
            try:
                self.cfg_set("screen_mode", r.get("mode", "window"))
            except Exception:
                pass
        return r

    def apply_saved_screen_mode(self):
        try:
            m = self.cfg_get("screen_mode", "window")
            if m in ("full", "max"):
                qscreen.set_mode(m)
        except Exception as e:
            qout.log_exception("restoring the screen mode", e)

    def take_busy_test_result(self):
        r, self.busy_test_result = self.busy_test_result, ""
        return r or None

    def test_busy(self, caller, target, seconds, save):
        t = caller
        key = str(target or "").strip()
        if key.lower() in ("system", "task", "kernel"):          # pretend SYSTEM job (the small box with a progress bar)
            try:
                seconds = max(2.0, min(120.0, float(seconds)))
            except (TypeError, ValueError):
                seconds = 12.0
            t0 = time.perf_counter()
            with SystemTask(self, "Pretend system task (test)", test=True) as task:
                names = ["Collecting files", "Locking with the password", "Writing", "Finishing"]
                while time.perf_counter() - t0 < seconds:
                    f = (time.perf_counter() - t0) / seconds
                    task.step(f * 100, min(100, f * 100 + 25), names[min(3, int(f * 4))])
                    time.sleep(0.05)
            msg = "Busy test (system task) finished after %.1fs." % (time.perf_counter() - t0)
            if save:
                self.vfs.sync(True)
                msg += " The disk was saved (backup)."
            else:
                msg += " Nothing was saved."
            self.busy_test_result = msg
            return {"ok": True, "name": "a system task", "pid": 0, "seconds": seconds, "done": True}
        if key:
            t = None
            for p in self.procs.values():
                if str(p.pid) == key or key.lower() in (str(p.name).lower(), str(p.title).lower()):
                    t = p
                    break
            if t is None:
                return {"ok": False, "error": "No running app called '%s'. Type  ps  to list them." % key}
        if t.error:
            return {"ok": False, "error": "%s has stopped working; pick another app." % (t.title or t.name)}
        try:
            seconds = float(seconds)
        except (TypeError, ValueError):
            seconds = 12.0
        seconds = max(2.0, min(120.0, seconds))
        t.test_busy = {"seconds": seconds, "save": bool(save)}
        return {"ok": True, "name": str(t.title or t.name), "pid": t.pid, "seconds": seconds}

    def call(self, pid, fname, args, x=0, y=0, w=80, h=24):
        proc = self.procs.get(int(pid))
        if proc is None or proc.error:
            return None
        f = proc.interp.globals.vars.get(fname)
        if not isinstance(f, quill.Function):
            return None
        if fname == "event" and args and isinstance(args[0], dict) and args[0].get("type") in ("drag", "release") \
                and not proc.meta.get("drag"):
            return None                                   # only apps that say  # mouse: drag  get these
        proc.ctx = (int(x), int(y), int(w), int(h))
        return self.guarded(proc, lambda: proc.interp.call(f, list(args or [])))

    # ---- Paint: the canvas lives here (qpaint.py); the Quill app asks for every change ------------------------------
    # ---- sprites (.qsp): see qsprite.py ---------------------------------------------------------------------------------
    def add_sprite(self, proc, v):
        store = self.sprite_store

        def sp_of(h):
            sp = store.get(int(h)) if isinstance(h, (int, float)) else None
            if sp is None:
                fail("sprite: that is not a loaded sprite (use sprite_text first)")
            return sp

        def from_text(text):
            sp = qsprite.parse(str(text)[:300000])
            r = qsprite.info(sp)
            r["id"] = 0
            if sp.ok:
                if len(store) >= 256:
                    store.pop(next(iter(store)))
                self.sprite_next += 1
                store[self.sprite_next] = sp
                r["id"] = self.sprite_next
            return r

        def draw(h, x, y, what=None, opts=None):
            sp = sp_of(h)
            o = dict(opts) if isinstance(opts, dict) else {}
            what = str(what) if what is not None else ""
            frame = what
            if what in sp.anims:
                frame = sp.anim_frame(what, float(o.get("time", 0) or 0))
            back = o.get("bg") or self.theme.get("panel", "#000000")
            rows = sp.cells(frame or None, back, bool(o.get("flip")), bool(o.get("vflip")), o.get("scale", 1))
            for j, runs in enumerate(rows):
                for rx, txt, fg, bg in runs:
                    self.win_text(proc, int(x) + rx, int(y) + j, txt, fg, bg)
            return [len(rows[0]) if rows else 0, len(rows)]

        def lib_dir():
            return os.path.join(rom_dir(), "sprites")

        def lib_list():
            try:
                return sorted(n for n in os.listdir(lib_dir()) if n.lower().endswith(".qsp"))
            except OSError:
                return []

        def lib_read(name):
            name = str(name)
            if name not in lib_list():
                fail("there is no built-in sprite called " + name)
            with open(os.path.join(lib_dir(), name), "rb") as f:
                return f.read().decode("utf-8", "replace").replace("\r\n", "\n")

        def hit(a, ax, ay, af, b, bx, by, bf):
            return sp_of(a).hit(af or None, ax, ay, sp_of(b), bf or None, bx, by)

        v["sprite_text"] = from_text
        v["sprite_info"] = lambda h: qsprite.info(sp_of(h))
        v["sprite_draw"] = draw
        v["sprite_hit"] = hit
        v["sprite_free"] = lambda h: store.pop(int(h), None) is not None
        v["sprite_anim_frame"] = lambda h, name, ms: sp_of(h).anim_frame(str(name), float(ms))
        v["sprite_anim_length"] = lambda h, name: sp_of(h).anim_length(str(name))
        v["sprite_colour"] = lambda w: qsprite.colour(w)
        v["sprite_lib"] = lib_list
        v["sprite_colour_lines"] = lambda lines: qsprite.colour_lines("\n".join(str(x) for x in lines))
        v["sprite_check"] = lambda text: qsprite.check_lines(str(text))
        v["sprite_lib_read"] = lib_read

    def add_model(self, proc, v):
        store = self.model_store

        def md_of(h):
            m = store.get(int(h)) if isinstance(h, (int, float)) else None
            if m is None:
                fail("model: that is not a loaded model (use model_text first)")
            return m

        def keep(m):
            r = qmodel.info(m)
            if m.ok:
                if len(store) >= 128:
                    store.pop(next(iter(store)))
                self.model_next += 1
                store[self.model_next] = m
                r["id"] = self.model_next
            return r

        def from_text(text):
            return keep(qmodel.parse(str(text)[:2000000]))

        def from_dict(d):
            return keep(qmodel.parse(qmodel.serialize(d)))

        def opts_of(o):
            o = dict(o) if isinstance(o, dict) else {}
            return o

        def view(h, w, hh, o):
            m = md_of(h)
            o = opts_of(o)
            pose = {}
            if o.get("anim"):
                pose = m.pose(str(o["anim"]), float(o.get("time", 0) or 0))
            if isinstance(o.get("pose"), dict):
                for k2, a in o["pose"].items():
                    pose[str(k2)] = [float(a[0]), float(a[1]), float(a[2])]
            w = max(2, min(qmodel.MAX_SIDE, int(w)))
            hh = max(1, min(qmodel.MAX_SIDE // 2, int(hh)))
            back = o.get("bg") or self.theme.get("panel", "#000000")
            return qmodel.cells(m, w, hh, back, float(o.get("rx", 20)), float(o.get("ry", 30)), float(o.get("rz", 0)),
                                float(o.get("scale", 1) or 1), str(o.get("mode", "solid")), pose, o.get("shade", True) is not False)

        def draw(h, x, y, w, hh, o=None):
            rows, proj = view(h, w, hh, o)
            for j, runs in enumerate(rows):
                for rx, txt, fg, bg in runs:
                    self.win_text(proc, int(x) + rx, int(y) + j, txt, fg, bg)
            return proj if (isinstance(o, dict) and o.get("points")) else []

        def lines(h, w, hh, o=None):
            rows, proj = view(h, w, hh, o)
            out = []
            for runs in rows:
                row = [" "] * int(w)
                for rx, txt, fg, bg in runs:
                    for i, ch in enumerate(txt):
                        if 0 <= rx + i < len(row):
                            row[rx + i] = ch
                out.append("".join(row))
            return out

        def lib_dir():
            return os.path.join(rom_dir(), "models")

        def lib_list():
            try:
                return sorted(n for n in os.listdir(lib_dir()) if n.lower().endswith(".qm3"))
            except OSError:
                return []

        def lib_read(name):
            name = str(name)
            if name not in lib_list():
                fail("there is no built-in model called " + name)
            with open(os.path.join(lib_dir(), name), "rb") as f:
                return f.read().decode("utf-8", "replace").replace("\r\n", "\n")

        def guard(fn):
            def inner(*a):
                try:
                    return fn(*a)
                except (ValueError, TypeError, IndexError, KeyError) as e:
                    fail(str(e) or "model: that did not work")
            return inner

        v["model_text"] = from_text
        v["model_make"] = guard(from_dict)
        v["model_info"] = lambda h: qmodel.info(md_of(h))
        v["model_draw"] = guard(draw)
        v["model_lines"] = guard(lines)
        v["model_free"] = lambda h: store.pop(int(h), None) is not None
        v["model_stats"] = lambda h: qmodel.stats(md_of(h))
        v["model_anim_length"] = lambda h, name: md_of(h).anim_length(str(name))
        v["model_pose"] = lambda h, name, ms: md_of(h).pose(str(name), float(ms))
        v["model_serialize"] = guard(lambda d: qmodel.serialize(d))
        v["model_new"] = lambda name="model": qmodel.new_model(str(name))
        v["model_shapes"] = lambda: list(qmodel.PRIMS)
        v["model_add"] = guard(lambda d, kind, o=None: qmodel.add_primitive(d, kind, opts_of(o)))
        v["model_change"] = guard(lambda d, op, args=None: qmodel.transform(d, op, list(args or [])))
        v["model_from_obj"] = guard(lambda text, name="model": qmodel.from_obj(str(text)[:4000000], str(name)))
        v["model_colour_lines"] = lambda lines: qmodel.colour_lines("\n".join(str(x) for x in lines))
        v["model_check"] = lambda text: qmodel.check_lines(str(text))
        v["model_lib"] = lib_list
        v["model_lib_read"] = lib_read

    def add_physics(self, proc, v):
        """2D physics: scenes (.qph), worlds that can be stepped, and drawing them"""
        store = self.phys_store

        def world(h):
            w = store.get(int(h)) if isinstance(h, (int, float)) else None
            if w is None:
                fail("physics: that is not a world (use phys_world first)")
            return w

        def guard(fn):
            def inner(*a):
                try:
                    return fn(*a)
                except (ValueError, TypeError, IndexError, KeyError, ZeroDivisionError) as e:
                    fail(str(e) or "physics: that did not work")
            return inner

        def parse(text):
            r = qphysics.parse(str(text))
            return {"ok": r["ok"], "error": r["error"], "errors": [[n, m] for n, m in r["errors"]], "scene": r["scene"]}

        def make(scene):
            try:
                problems = qphysics.check_scene(scene)
                if problems:
                    return {"ok": False, "error": problems[0][1], "id": 0}
                w = qphysics.World(scene)
            except (ValueError, TypeError, KeyError, IndexError, ZeroDivisionError) as e:
                return {"ok": False, "error": str(e) or "that scene cannot be built", "id": 0}
            if len(store) >= 16:
                store.pop(next(iter(store)))
            self.phys_next += 1
            store[self.phys_next] = w
            return {"ok": True, "error": "", "id": self.phys_next}

        def draw(h, x, y, w, hh, o=None):
            wd = world(h)
            o = dict(o) if isinstance(o, dict) else {}
            w = max(4, min(400, int(w)))
            hh = max(2, min(200, int(hh)))
            back = o.get("bg") or self.theme.get("panel", "#000000")
            pix = qphysics.render(wd, w, hh * 2, float(o.get("cx", 0)), float(o.get("cy", 0)), max(1.0, float(o.get("ppm", 20))), back, o)
            rows = qsprite.cells_of(pix, back)
            for j, runs in enumerate(rows):
                for rx, txt, fg, bg in runs:
                    self.win_text(proc, int(x) + rx, int(y) + j, txt, fg, bg)

        def lib_dir():
            return os.path.join(rom_dir(), "physics")

        def lib_list():
            try:
                return sorted(n for n in os.listdir(lib_dir()) if n.lower().endswith(".qph"))
            except OSError:
                return []

        def lib_read(name):
            name = str(name)
            if name not in lib_list():
                fail("there is no built-in scene called " + name)
            with open(os.path.join(lib_dir(), name), "rb") as f:
                return f.read().decode("utf-8", "replace").replace("\r\n", "\n")

        def spawn(h, b):
            try:
                return world(h).add_body(b).name
            except (ValueError, TypeError, KeyError) as e:
                fail(str(e))

        v["phys_parse"] = parse
        v["phys_serialize"] = guard(qphysics.serialize)
        v["phys_new"] = lambda name="scene": qphysics.new_scene(str(name))
        v["phys_body"] = guard(lambda kind, o=None: qphysics.new_body(str(kind), o if isinstance(o, dict) else {}))
        v["phys_name"] = lambda scene, base: qphysics.unique_name(scene, base)
        v["phys_copy"] = guard(qphysics.copy_scene)
        v["phys_check"] = lambda scene: [[n, m] for n, m in qphysics.check_scene(scene)]
        v["phys_world"] = make
        v["phys_free"] = lambda h: store.pop(int(h), None) is not None
        v["phys_step"] = guard(lambda h, dt: world(h).step(float(dt)))
        v["phys_draw"] = guard(draw)
        v["phys_stats"] = lambda h: world(h).stats()
        v["phys_poses"] = lambda h: world(h).poses()
        v["phys_pick"] = lambda h, x, y: world(h).pick(float(x), float(y))
        v["phys_grab"] = lambda h, name, x, y: world(h).grab(str(name), float(x), float(y))
        v["phys_pick_all"] = lambda h, x, y: world(h).pick_all(float(x), float(y))
        v["phys_joint_pts"] = lambda scene: qphysics.joint_points(scene)
        v["phys_pull"] = lambda h, x, y: world(h).pull(float(x), float(y))
        v["phys_release"] = lambda h: world(h).release()
        v["phys_spawn"] = spawn
        v["phys_fit"] = lambda scene, w, hh: list(qphysics.fit_camera(scene, int(w), int(hh) * 2))
        v["phys_to_local"] = lambda b, x, y: qphysics.to_local(b, [float(x), float(y)])
        v["phys_to_world"] = lambda b, x, y: qphysics.to_world(b, [float(x), float(y)])
        v["phys_colour"] = lambda scene, c: qphysics.colour_of(scene, c)
        v["phys_lib"] = lib_list
        v["phys_lib_read"] = lib_read

    def add_paint(self, proc, v):
        proc.canvas = None

        def cv():
            if proc.canvas is None:
                proc.canvas = qpaint.Canvas(32, 32)
            return proc.canvas

        def guard(fn):
            def run(*a):
                try:
                    return fn(*a)
                except ValueError as e:
                    fail(str(e))
                except (OSError, EOFError) as e:
                    fail("file problem: %s%s" % (getattr(e, "strerror", None) or e, (" - " + str(e.filename)) if getattr(e, "filename", None) else ""))
                except Exception as e:
                    if isinstance(e, QuillError):
                        raise
                    fail("Paint: %s" % e)
            return run

        def new(w, h, bg):
            proc.canvas = qpaint.Canvas(int(w), int(h), int(bg))
            return [proc.canvas.w, proc.canvas.h]

        def do_undo():
            return cv().do_undo()

        def do_redo():
            return cv().do_redo()

        def draw(x, y, w, h, ox, oy, zoom, mx=None, my=None, grid=False):
            cx, cy, cw, ch = proc.ctx
            x, y, w, h = int(x), int(y), int(w), int(h)
            w, h = min(w, cw - x), min(h, ch - y)
            if w <= 0 or h <= 0 or x < 0 or y < 0:
                return None
            marker = (int(mx), int(my)) if mx is not None and my is not None else None
            cv().draw(ui, (cx + x, cy + y, w, h), None, int(ox), int(oy), int(zoom), marker, bool(grid))
            return None

        def color(text):
            c = qpaint.parse_color(text)
            return c

        def load(text):
            proc.canvas = qpaint.Canvas.from_text(text)
            return [proc.canvas.w, proc.canvas.h]

        def real_path(p):
            real = os.path.abspath(core.expand(str(p).strip().strip('"')))
            self.usb_guard(real)
            return real

        def export(kind, real, sizes=None, bg=0xFFFFFF):
            real = real_path(real)
            n = qpaint.export_picture(cv(), kind, real, [int(s) for s in (sizes or [])] or None, int(bg))
            return [n, real]

        def imp(real):
            real = real_path(real)
            proc.canvas = qpaint.load_picture(real)
            return [proc.canvas.w, proc.canvas.h, real]

        def flip(d):
            c = cv()
            c.flip_h() if str(d).lower().startswith("h") else c.flip_v()

        v.update({
            "os_paint_new": guard(new),
            "os_paint_size": lambda: [cv().w, cv().h],
            "os_paint_dirty": lambda: bool(cv().dirty),
            "os_paint_clean": lambda: setattr(cv(), "dirty", False),
            "os_paint_begin": lambda: cv().begin(),
            "os_paint_restore": lambda: cv().restore_last(),
            "os_paint_cancel": lambda: cv().cancel(),
            "os_paint_undo": do_undo,
            "os_paint_redo": do_redo,
            "os_paint_steps": lambda: [len(cv().undo), len(cv().redo)],
            "os_paint_dot": lambda x, y, c, n=1: cv().dot(int(x), int(y), int(c), int(n)),
            "os_paint_line": lambda x0, y0, x1, y1, c, n=1: cv().line(x0, y0, x1, y1, int(c), int(n)),
            "os_paint_rect": lambda x0, y0, x1, y1, c, n=1, f=False: cv().rect(x0, y0, x1, y1, int(c), int(n), bool(f)),
            "os_paint_ellipse": lambda x0, y0, x1, y1, c, n=1, f=False: cv().ellipse(x0, y0, x1, y1, int(c), int(n), bool(f)),
            "os_paint_spray": lambda x, y, c, n=1: cv().spray(int(x), int(y), int(c), int(n)),
            "os_paint_fill": lambda x, y, c: cv().flood(int(x), int(y), int(c)),
            "os_paint_replace": lambda x, y, c: cv().replace_all(int(x), int(y), int(c)),
            "os_paint_get": lambda x, y: cv().get(int(x), int(y)),
            "os_paint_clear": lambda c: cv().clear(int(c)),
            "os_paint_resize": guard(lambda w, h, fill=0xFFFFFF, ax=0, ay=0: cv().resize(int(w), int(h), int(fill), int(ax), int(ay))),
            "os_paint_scale": guard(lambda w, h: cv().scale(int(w), int(h))),
            "os_paint_flip": flip,
            "os_paint_rotate": lambda q=1: cv().rotate(int(q)),
            "os_paint_invert": lambda: cv().invert(),
            "os_paint_draw": draw,
            "os_paint_color": color,
            "os_paint_dims": qpaint.parse_dims,
            "os_paint_sizes": qpaint.parse_sizes,
            "os_paint_hex": lambda c: qpaint.hex_of(int(c)),
            "os_paint_text": lambda: cv().to_text(),
            "os_paint_load": guard(load),
            "os_paint_export": guard(export),
            "os_paint_import": guard(imp),
        })

    def win_text(self, proc, x, y, s, fg, bg):
        cx, cy, cw, ch = proc.ctx
        x, y, s = int(x), int(y), str(s)
        if y < 0 or y >= ch or x >= cw:
            return
        if x < 0:
            s, x = s[-x:], 0
        s = s[:max(0, cw - x)]
        if s:
            ui.text(cx + x, cy + y, s, fg, bg)

    def win_rect(self, proc, x, y, w, h, bg):
        cx, cy, cw, ch = proc.ctx
        x, y, w, h = int(x), int(y), int(w), int(h)
        if x < 0:
            w, x = w + x, 0
        if y < 0:
            h, y = h + y, 0
        w, h = min(w, cw - x), min(h, ch - y)
        if w > 0 and h > 0:
            ui.rect(cx + x, cy + y, w, h, bg)

    def kernel_calls(self):
        """Builtins for the desktop (kernel) interpreter."""
        k = {
            "app_load": self.safe_load,
            "app_call": self.call,
            "app_error": lambda pid: getattr(self.procs.get(int(pid)), "error", "gone"),
            "app_busy": lambda pid: bool(getattr(self.procs.get(int(pid)), "busy", False)),
            "app_fast": lambda pid: bool(getattr(self.procs.get(int(pid)), "fast", False)),
            "app_title": lambda pid: getattr(self.procs.get(int(pid)), "title", ""),
            "app_info": lambda pid: self.proc_info(int(pid)),
            "app_poll": self.poll,
            "app_close": lambda pid: self.procs.pop(int(pid), None) and None,
            "sys_user": lambda: self.user,
            "sys_screen": lambda mode="status": self.screen_mode(mode),
            "sys_set_user": self.set_user,
            "sys_has_password": lambda: self._has_pw(self.user),
            "sys_check_password": lambda pw: self._pw_ok(self.user, str(pw)),
            "sys_stats": self.stats,
            "sys_fps_cap": lambda: self.fps_cap,
            "sys_key_exists": self.key_exists,
            "sys_key_new": self.key_new,
            "sys_reset_plan": self.reset_plan,
            "sys_reset_check": self.reset_check,
            "sys_reset_password": self.reset_login_password,
            "sys_set_theme": self.set_theme,
            "sys_sync": lambda: self.vfs.sync(),
            "sys_fresh": lambda: self.vfs.fresh,
            "sys_set_limit": self.set_limit,
            "sys_reboot": self.do_reboot,
            "sys_kernel": self.open_kernel,
            "sys_shutdown": self.do_shutdown,
            "sys_repair": lambda: None,
        }
        return k

    # ---- tests and repairs: test kernelpanic, test chars, resetchars -------------------------------------------------------
    PANIC_KINDS = {
        "general": ("RuntimeError", "simulated kernel panic"),
        "boot": ("RuntimeError", "boot.q error on line 42: unexpected '}'"),
        "memory": ("MemoryError", "out of memory while growing the kernel heap"),
        "disk": ("DiskError", "the virtual disk image is damaged (checksum mismatch in block 17)"),
        "quill": ("QuillError", "line 7: undefined variable 'ghost' in a kernel script"),
        "python": ("ZeroDivisionError", "division by zero inside a kernel call"),
        "stack": ("RecursionError", "kernel stack overflow (maximum recursion depth exceeded)"),
    }

    def test_panic(self, kind="general"):
        r = self.need_admin("trigger a kernel panic")
        if r:
            return r
        kind = str(kind or "general").lower()
        if kind not in self.PANIC_KINDS:
            return {"ok": False, "error": "Unknown kind. Try: " + ", ".join(self.PANIC_KINDS)}
        self.vfs.sync(True)
        name, msg = self.PANIC_KINDS[kind]
        raise PanicTest(name, msg)

    def error_sample(self, code):
        """test error <name>: runs the real check on a sample where there is one, so the message shown is the
        one a real damaged file would give."""
        code = str(code).lower()
        samples = {"corrupted": b"Dear diary, \xff\xfe\xc3\x28 today \xa0\xa1 was fine \x80\x81",
                   "binary": b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0",
                   "encrypted": b"-----BEGIN PGP MESSAGE-----\nhQEMA...",
                   "bitlocker": b"\xeb\x52\x90-FVE-FS-\0\2\10",
                   "zippass": b"PK\x03\x04\x14\x00\x01\x00\x08\x00"}
        found = None
        if code in samples:
            found = qerrors.check_bytes(samples[code])
        i = qerrors.info(code)
        if not i:
            return {"ok": False, "error": "Unknown error name. Try: " + ", ".join(qerrors.names())}
        i["ok"] = True
        i["detected"] = (found == code) if code in samples else None
        return i

    def panic_kinds(self):
        return [[k, v[1]] for k, v in self.PANIC_KINDS.items()]

    def apply_chars_fix(self):
        fix = self.cfg_get("chars_fix", "")
        ui.CHAR_MAP = qchars.char_map(fix) if fix else None

    def chars_check(self):
        saved, ui.CHAR_MAP = ui.CHAR_MAP, None          # test the real characters, not the stand-ins
        try:
            res = qchars.check(rom_dir())
        finally:
            ui.CHAR_MAP = saved
        res["fix"] = self.cfg_get("chars_fix", "")
        return res

    def chars_reset(self):
        """resetchars: forget everything saved about characters and fonts, test again, and replace whatever this
        computer still cannot show with plain look-alikes."""
        before = self.cfg_get("chars_fix", "")
        self.cfg_set("chars_fix", "")
        ui.CHAR_MAP = None
        res = qchars.check(rom_dir())
        bad = "".join(p["ch"] for p in res["problems"])
        self.cfg_set("chars_fix", bad)
        self.apply_chars_fix()
        return {"before": before, "problems": res["problems"], "fixed": bad, "font_errors": res["font_errors"],
                "fonts": [{"name": f["name"], "errors": f["errors"]} for f in res["fonts"]], "total": res["total"]}

    def set_fps_cap(self, n):
        """0 = no limit; otherwise 5..240 redraws per second."""
        n = int(n)
        if n != 0:
            n = max(5, min(240, n))
        self.fps_cap = n
        self.cfg_set("fps_cap", str(n))
        return n

    def stats(self):
        """Real values from the host computer for the top bar."""
        s = qstats.sample()
        t = time.localtime()
        s["date"] = time.strftime("%d/%m/%Y", t)
        s["weekday"] = DAYS[t.tm_wday][:3]
        s["weekday_full"] = DAYS[t.tm_wday]
        s["date_long"] = "%s %d %s %d" % (DAYS[t.tm_wday], t.tm_mday, MONTHS[t.tm_mon - 1], t.tm_year)
        s["time"] = time.strftime("%H:%M:%S", t)
        return s

    def safe_load(self, path, args=None):
        try:
            pid = self.load(path, args)
        except QuillError as e:
            return {"error": e.msg}
        proc = self.procs.get(pid)
        if proc is not None and proc.error:
            return {"error": proc.error, "pid": pid}
        return {"pid": pid}

    def proc_info(self, pid):
        p = self.procs.get(pid)
        if p is None:
            return None
        return {"pid": p.pid, "name": p.name, "path": p.path, "error": p.error, "cpu": p.cpu, "calls": p.calls}

    def poll(self, pid):
        p = self.procs.get(int(pid))
        if p is None or not p.reqs:
            return []
        out, p.reqs = p.reqs, []
        return out

    def ps(self):
        return [{"pid": p.pid, "name": p.name, "title": p.title, "path": p.path,
                 "cpu": int(p.cpu * 1000), "state": "crashed" if p.error else "running",
                 "age": int(time.time() - p.started)} for p in self.procs.values()]

    # ---- accounts and administrator permissions ------------------------------------------------------------
    # The account called "System" is the system administrator.  It always has every permission, it can not be
    # deleted, and only System can change its password or give / take away administrator permission.
    # (The account called "Admin" is an ordinary user with no special permissions.)
    # Everything below is enforced HERE, in the kernel, so no app can get around it.
    def is_core(self, name=None):
        n = self.user if name is None else str(name)
        return n.lower() == "system"

    def _users(self):
        try:
            text = self.vfs.read(["systemconfig", "passwd"])
        except QuillError:
            return []
        out = []
        for line in text.split("\n"):
            p = line.split(":")
            if len(p) >= 2 and p[0]:
                out.append([p[0], p[1]])
        return out

    def _write_users(self, users):
        self.vfs.write(["systemconfig", "passwd"], "".join(n + ":" + h + "\n" for n, h in users))

    def _admin_set(self):
        try:
            text = self.vfs.read(["systemconfig", "admins"])
        except QuillError:
            return set()
        return {ln.strip().lower() for ln in text.split("\n") if ln.strip()}

    def _write_admins(self, names):
        self.vfs.write(["systemconfig", "admins"], "".join(n + "\n" for n in sorted(names)))

    def has_admin(self, name=None):
        n = self.user if name is None else str(name)
        if name is None and n == "":
            return True                          # the system itself (login screen, first-run setup)
        return self.is_core(n) or n.lower() in self._admin_set()

    def _find_user(self, name):
        for rec in self._users():
            if rec[0].lower() == str(name).lower():
                return rec
        return None

    @staticmethod
    def _clean_user(name):
        return "".join(c for c in str(name).lower() if c.isascii() and (c.isalnum() or c in "_-"))

    def access(self, parts, op):
        """None when allowed, otherwise the reason text.  op: stat | list | r | w"""
        if self.user == "":
            return None
        parts = list(parts)
        top = parts[0] if parts else ""
        if top == "system" and not self.is_core():
            if op in ("stat", "list") and len(parts) >= 2 and parts[1] == "apps":
                return None                      # the list of built-in apps stays visible so the Start menu works
            return "access denied - /system can only be opened by the System account"
        if top == "systemconfig" and not self.has_admin():
            return "not found"
        if op == "w":
            for pr in (["systemconfig", "passwd"], ["systemconfig", "admins"], ["systemconfig", "syskey"]):
                if parts == pr or (len(parts) < len(pr) and pr[:len(parts)] == parts):
                    return "access denied - user accounts are managed with the user commands"
        if top == "systemconfig" and len(parts) >= 2 and parts[1] in ("passwd", "admins", "syskey") and op in ("r", "list"):
            return "access denied - account data is private"
        return None

    def need_admin(self, what):
        if not self.has_admin():
            return {"ok": False, "error": "Administrator permission is needed to " + what + "."}
        return None

    def user_list(self):
        admins = self._admin_set()
        return [{"name": n, "core": self.is_core(n), "admin": self.is_core(n) or n.lower() in admins}
                for n, _ in self._users()]

    def user_add(self, name, password=""):
        r = self.need_admin("create users")
        if r:
            return r
        n = self._clean_user(name)
        if not n:
            return {"ok": False, "error": "That is not a valid name (letters, numbers, - and _ only)."}
        if self._find_user(n) is not None:
            return {"ok": False, "error": "That user already exists."}
        if self.is_core(n) and self.user != "":
            return {"ok": False, "error": "The name System is reserved."}
        n = "System" if self.is_core(n) else n
        h = self.hash_pw(password) if str(password) != "" else ""
        users = self._users() + [[n, h]]
        self._write_users(users)
        for path in (["home", n],):
            if self.vfs.stat(path) is None:
                try:
                    self.vfs.mkdir(path)
                except QuillError:
                    pass
        readme = ["home", n, "readme.txt"]
        if self.vfs.stat(readme) is None:
            try:
                self.vfs.write(readme, "Welcome to Quill OS, " + n + "!\n\nThis is your home folder.\n- Open the Start menu (bottom left or F10) to run apps.\n- The Terminal has a help command.\n- Install new apps with the Installer (Start menu) or:  install C:\\path\\to\\app.q\n")
            except QuillError:
                pass
        return {"ok": True, "name": n}

    @staticmethod
    def hash_pw(s):
        return hashlib.sha256(("quillos:" + str(s)).encode("utf-8")).hexdigest()

    # ---- the System recovery key ------------------------------------------------------------------------
    # A one-use key is needed to change the System password.  Only a salted hash is stored (/systemconfig/syskey);
    # the key itself is shown once, and a new one is made every time the System password changes.
    KEY_LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz"
    KEY_DIGITS = "23456789"
    KEY_SPECIAL = "!@#$%&*?+="

    @classmethod
    def make_key(cls):
        import secrets
        pool = cls.KEY_LETTERS + cls.KEY_DIGITS + cls.KEY_SPECIAL
        while True:
            raw = "".join(secrets.choice(pool) for _ in range(20))
            if (any(c in cls.KEY_LETTERS for c in raw) and any(c in cls.KEY_DIGITS for c in raw)
                    and any(c in cls.KEY_SPECIAL for c in raw)):
                return "-".join(raw[i:i + 5] for i in range(0, 20, 5))

    @staticmethod
    def _key_hash(salt, key):
        return hashlib.sha256(("quillos-key:" + salt + ":" + key).encode("utf-8")).hexdigest()

    def key_exists(self):
        return self.vfs.stat(["systemconfig", "syskey"]) is not None

    def key_new(self):
        """Make a new recovery key, remember only its hash, and keep the key itself until it has been copied."""
        if self.user != "" and not self.is_core():
            fail("only System can make a new recovery key")
        import secrets
        key = self.make_key()
        salt = secrets.token_hex(8)
        self.vfs.write(["systemconfig", "syskey"], salt + ":" + self._key_hash(salt, key) + "\n")
        self.key_pending = key
        return key

    def key_check(self, key):
        try:
            salt, h = self.vfs.read(["systemconfig", "syskey"]).strip().split(":", 1)
        except (QuillError, ValueError):
            return False
        import hmac
        return hmac.compare_digest(self._key_hash(salt, str(key).strip()), h)

    def key_pending_get(self):
        return self.key_pending if (self.user == "" or self.is_core()) else ""

    def key_ack(self):
        if self.user == "" or self.is_core():
            self.key_pending = ""
        return None

    def user_passwd(self, name, password="", key=""):
        r = self.need_admin("set or change passwords")
        if r:
            return r
        rec = self._find_user(name)
        if rec is None:
            return {"ok": False, "error": "There is no user called '" + str(name) + "'."}
        target = rec[0]
        if self.is_core(target) and not self.is_core() and self.user != "":
            return {"ok": False, "error": "Only the System account can change the System password."}
        if (not self.is_core(target)) and target.lower() in self._admin_set() and not self.is_core() \
                and target.lower() != self.user.lower() and self.user != "":
            return {"ok": False, "error": "Only System can change another administrator's password."}
        if self.is_core(target) and self.user != "":
            if not str(key).strip():
                return {"ok": False, "error": "The System password needs the recovery key.", "need_key": True}
            if not self.key_check(key):
                return {"ok": False, "error": "That recovery key is not correct.", "need_key": True}
        rec[1] = self.hash_pw(password) if str(password) != "" else ""
        users = [[n, rec[1] if n == target else h] for n, h in self._users()]
        self._write_users(users)
        if self.is_core(target):
            self.key_new()                      # the old key is now useless; the screen shows the new one
            return {"ok": True, "name": target, "new_key": True}
        return {"ok": True, "name": target}

    # ---- "Forgot my password" (login screen only) -------------------------------------------------------------
    def reset_plan(self, name):
        """What the login screen has to ask for to reset this user's password."""
        if self.user != "":
            return {"ok": False, "error": "This is only available on the login screen."}
        rec = self._find_user(name)
        if rec is None:
            return {"ok": False, "error": "There is no user called '" + str(name) + "'."}
        target = rec[0]
        core = self.is_core(target)
        others = [n for n, _ in self._users() if (not self.is_core(n)) and n.lower() in self._admin_set() and n != target]
        admin_target = (not core) and target.lower() in self._admin_set()
        need_auth = True
        if core and not others:
            need_auth = False                    # nobody else could confirm it: the recovery key alone is the proof
        return {"ok": True, "name": target, "need_key": core, "need_auth": need_auth,
                "auth_system_only": admin_target, "auth_any_admin": need_auth and not admin_target}

    def reset_check(self, target, auth_name, auth_pw, key=""):
        """Checks the proof for a login-screen password reset. -> {"ok": True} or {"ok": False, "error": ...}"""
        def deny(msg, **extra):
            time.sleep(1.0)                      # slows down guessing
            return dict({"ok": False, "error": msg}, **extra)
        plan = self.reset_plan(target)
        if not plan["ok"]:
            return plan
        if plan["need_auth"]:
            arec = self._find_user(auth_name)
            if arec is None:
                return deny("There is no user called '" + str(auth_name) + "'.")
            an = arec[0]
            if not (self.is_core(an) or an.lower() in self._admin_set()):
                return deny("'" + an + "' is not an administrator.")
            if plan["auth_system_only"] and not self.is_core(an):
                return deny("Only System can reset another administrator's password.")
            if arec[1] == "" or self.hash_pw(auth_pw) != arec[1]:
                return deny("Wrong password for " + an + ".")
        if plan["need_key"]:
            if not str(key).strip():
                return deny("The System password needs the recovery key.")
            if not self.key_check(key):
                return deny("That recovery key is not correct.")
        return {"ok": True, "name": plan["name"], "need_key": plan["need_key"]}

    def reset_login_password(self, target, auth_name, auth_pw, new_pw, key=""):
        """Set a new password from the login screen.  An administrator (or System) proves who they are with THEIR password;
        for the System account the recovery key is needed as well.  The System password change makes a new key."""
        chk = self.reset_check(target, auth_name, auth_pw, key)
        if not chk["ok"]:
            return chk
        target = chk["name"]
        h = self.hash_pw(new_pw) if str(new_pw) != "" else ""
        self._write_users([[n, h if n == target else old] for n, old in self._users()])
        out = {"ok": True, "name": target}
        if chk["need_key"]:
            self.key_new()
            out["new_key"] = True
        self.vfs.sync(True)
        return out

    def user_delete(self, name, keep_home=False):
        r = self.need_admin("delete users")
        if r:
            return r
        rec = self._find_user(name)
        if rec is None:
            return {"ok": False, "error": "There is no user called '" + str(name) + "'."}
        target = rec[0]
        if self.is_core(target):
            return {"ok": False, "error": "The System account cannot be deleted."}
        if target.lower() == self.user.lower():
            return {"ok": False, "error": "You cannot delete the account you are signed in with."}
        if target.lower() in self._admin_set() and not self.is_core():
            return {"ok": False, "error": "Only System can delete an administrator. Ask System to revoke the permission first."}
        self._write_users([[n, h] for n, h in self._users() if n != target])
        adm = self._admin_set()
        if target.lower() in adm:
            adm.discard(target.lower())
            self._write_admins(adm)
        if not keep_home:
            try:
                self.vfs.remove(["home", target], True)
            except QuillError:
                pass
        return {"ok": True, "name": target, "kept_home": bool(keep_home)}

    def user_grant(self, name, flag=True):
        if not self.is_core():
            return {"ok": False, "error": "Only the System account can give or take away administrator permission."}
        rec = self._find_user(name)
        if rec is None:
            return {"ok": False, "error": "There is no user called '" + str(name) + "'."}
        if self.is_core(rec[0]):
            return {"ok": False, "error": "System always has every permission."}
        adm = self._admin_set()
        if flag:
            adm.add(rec[0].lower())
        else:
            adm.discard(rec[0].lower())
        self._write_admins(adm)
        return {"ok": True, "name": rec[0], "admin": bool(flag)}

    # ---- wiping and backing up account data ---------------------------------------------------------------
    # Who may do what (checked HERE, in the kernel):
    #   wipe an account's files   own account;   an administrator: own + standard users;   System: itself (a reset - the
    #                             System account can never be deleted) and ANY other account
    #   back up / restore         own account;   an administrator: own + standard users;   System: any account
    #   wipe the whole disk       System only
    # The person doing it must type their own password, and a backup is locked with the password of the account whose
    # files it holds, so it can not be read or restored without that password.
    def _pw_ok(self, name, pw):
        rec = self._find_user(name)
        if rec is None:
            return False
        if rec[1] == "":
            return str(pw) == ""
        import hmac
        ok = hmac.compare_digest(self.hash_pw(pw), rec[1])
        if not ok:
            time.sleep(1.0)                      # slows down guessing
        return ok

    def _has_pw(self, name):
        rec = self._find_user(name)
        return rec is not None and rec[1] != ""

    def data_check(self, action, target=""):
        """What the Terminal has to ask for.  -> {"ok": False, "error"} or {"ok": True, "target", "same", "need_actor_pw",
        "need_target_pw"}.  action: backup | restore | wipe | diskwipe"""
        action = str(action)
        if self.user == "":
            return {"ok": False, "error": "Nobody is signed in."}
        if action == "diskwipe":
            if not self.is_core():
                return {"ok": False, "error": "Only the System account can wipe the whole disk."}
            return {"ok": True, "target": "", "same": True, "need_actor_pw": self._has_pw(self.user), "need_target_pw": False}
        rec = self._find_user(target or self.user)
        if rec is None:
            return {"ok": False, "error": "There is no user called '" + str(target) + "'."}
        t = rec[0]
        same = t.lower() == self.user.lower()
        verb = {"backup": "back up", "restore": "restore", "wipe": "wipe"}.get(action)
        if verb is None:
            return {"ok": False, "error": "Unknown action."}
        if not same:
            t_admin = (not self.is_core(t)) and t.lower() in self._admin_set()
            if self.is_core():
                pass                                 # System may wipe, back up and restore any account (with that account's password)
            elif self.has_admin():
                if self.is_core(t) or t_admin:
                    return {"ok": False, "error": "Administrators can " + verb + " their own account and standard users - not " +
                                                  ("System." if self.is_core(t) else "another administrator (System can wipe it).")}
            else:
                return {"ok": False, "error": "You can only " + verb + " your own account."}
        if action in ("backup", "restore") and not self._has_pw(t):
            return {"ok": False, "error": t + " has no password. A backup is locked with the account's password, so set one first (passwd)."}
        return {"ok": True, "target": t, "same": same, "need_actor_pw": self._has_pw(self.user),
                "need_target_pw": action in ("backup", "restore") and not same}

    def _data_gate(self, action, target, actor_pw, target_pw=None):
        chk = self.data_check(action, target)
        if not chk["ok"]:
            return chk
        if not self._pw_ok(self.user, actor_pw):
            return {"ok": False, "error": "Wrong password for " + self.user + "."}
        if action == "backup" and not chk["same"] and not self._pw_ok(chk["target"], target_pw or ""):
            return {"ok": False, "error": "Wrong password for " + chk["target"] + "."}
        return chk

    @staticmethod
    def _count_files(n):
        if n["t"] == "f":
            return 1
        return sum(Kernel._count_files(c) for c in n["c"].values())

    def acct_backup(self, target, actor_pw="", target_pw="", dest=""):
        chk = self._data_gate("backup", target, actor_pw, target_pw)
        if not chk["ok"]:
            return chk
        t = chk["target"]
        pw = actor_pw if chk["same"] else target_pw
        with SystemTask(self, "Backing up the files of " + t) as task:
            task.step(0, 8, "Collecting files")
            with self.vfs.lock:
                node = self.vfs.get(["home", t])
                if node is None or node["t"] != "d":
                    return {"ok": False, "error": t + " has no home folder to back up."}
                files = self._count_files(node)
                task.step(8, 80, "Locking the backup with the password")
                text = qbackup.pack(node, t, pw)
            task.step(80, 100, "Writing the backup file")
            return self._backup_write(t, dest, text, files)

    def _backup_write(self, t, dest, text, files):
        try:
            if str(dest).strip():
                parts = norm(dest, "/")
            else:
                if self.vfs.stat(["backups"]) is None:
                    self.vfs.mkdir(["backups"])
                parts = ["backups", t + "-" + time.strftime("%Y%m%d-%H%M%S") + ".qbk"]
            why = self.access(parts, "w")
            if why:
                return {"ok": False, "error": why}
            self.vfs.write(parts, text)
        except QuillError as e:
            return {"ok": False, "error": e.msg}
        return {"ok": True, "name": t, "path": join(parts), "files": files, "bytes": len(text)}

    def acct_restore(self, src, target, actor_pw="", backup_pw=""):
        chk = self._data_gate("restore", target, actor_pw)
        if not chk["ok"]:
            return chk
        t = chk["target"]
        try:
            parts = norm(src, "/")
            why = self.access(parts, "r")
            if why:
                return {"ok": False, "error": why}
            text = self.vfs.read(parts)
        except QuillError as e:
            return {"ok": False, "error": e.msg}
        with SystemTask(self, "Restoring backup " + os.path.basename(src.replace("\\", "/"))) as task:
            task.step(0, 55, "Opening the backup with the password")
            try:
                user, made, node = qbackup.unpack(text, backup_pw if backup_pw != "" else (actor_pw if chk["same"] else ""))
            except qbackup.BackupError as e:
                time.sleep(1.0)
                return {"ok": False, "error": str(e)}
            if user.lower() != t.lower():
                return {"ok": False, "error": "This backup belongs to '" + user + "', not '" + t + "'."}
            task.step(55, 70, "Checking the data")
            if not qbackup.node_ok(node):
                return {"ok": False, "error": "This backup is damaged inside (it opened, but its data is not valid)."}
            task.step(70, 88, "Replacing the files")
            with self.vfs.lock:
                old = self.vfs.get(["home", t])
                old_size = len(json.dumps(old)) if old else 0
                if self.vfs.used() - old_size + len(json.dumps(node)) > self.vfs.limit:
                    return {"ok": False, "error": qerrors.message("diskfull")}
                self.vfs.root["c"]["home"]["c"][t] = node
                node["m"] = now()
                self.vfs.dirty = True
            task.step(88, 100, "Saving the disk")
            self.vfs.sync(True)
            return {"ok": True, "name": t, "files": self._count_files(node), "made": made}

    def acct_wipe(self, target, actor_pw=""):
        chk = self._data_gate("wipe", target, actor_pw)
        if not chk["ok"]:
            return chk
        t = chk["target"]
        with SystemTask(self, "Wiping the files of " + t) as task:
            task.step(0, 60, "Removing the files")
            return self._wipe_account(t, chk, task)

    def _wipe_account(self, t, chk, task):
        with self.vfs.lock:
            old = self.vfs.get(["home", t])
            files = self._count_files(old) if old else 0
            fresh = new_dir()
            fresh["c"]["readme.txt"] = {"t": "f", "m": now(), "d": "Welcome to Quill OS, " + t + "!\n\nThis is your home folder. It was wiped, so it is empty again.\n"}
            self.vfs.root["c"].setdefault("home", new_dir())["c"][t] = fresh
            self.vfs.dirty = True
        task.step(60, 100, "Saving the disk")
        self.vfs.sync(True)
        return {"ok": True, "name": t, "files": files, "self": chk["same"]}

    def _shred(self, path, remove):
        """Overwrites a real file with zeros before it is removed / replaced (best effort: SSDs and backups made by
        Windows itself may still hold older copies)."""
        try:
            size = os.path.getsize(path)
            with open(path, "r+b") as f:
                chunk = b"\0" * 65536
                left = size
                while left > 0:
                    f.write(chunk[:min(left, len(chunk))])
                    left -= len(chunk)
                f.flush()
                os.fsync(f.fileno())
            if remove:
                os.remove(path)
        except OSError as e:
            qout.log_exception("wiping " + path, e)

    def disk_wipe(self, actor_pw="", phrase=""):
        chk = self.data_check("diskwipe")
        if not chk["ok"]:
            return chk
        if str(phrase).strip() != "WIPE DISK":
            return {"ok": False, "error": "To wipe the disk type exactly:  WIPE DISK"}
        if not self._pw_ok(self.user, actor_pw):
            return {"ok": False, "error": "Wrong password for " + self.user + "."}
        img = self.vfs.image
        with SystemTask(self, "Wiping the whole disk") as task, self.vfs.lock:
            task.step(0, 90, "Overwriting the old data")
            self.vfs.root = new_dir()
            for d in ("home", "apps", "systemconfig", "tmp"):
                self.vfs.root["c"][d] = new_dir()
            self.vfs.dirty = True
            for extra in (".bak", ".damaged", ".tmp"):
                if os.path.exists(img + extra):
                    self._shred(img + extra, True)
            if os.path.exists(img):
                self._shred(img, False)
            self.vfs.sync(True)
        self.say("the disk was wiped")
        self.do_reboot()                          # starts again like a brand new computer (first-time setup)

    def set_user(self, name):
        self.user = str(name)

    def set_theme(self, d):
        self.theme = dict(d) if isinstance(d, dict) else {}

    def set_limit(self, mb):
        if not self.has_admin():
            fail("only administrators can change the disk size")
        mb = int(mb)
        if mb < 1 or mb * 1024 * 1024 > MAX_LIMIT:
            fail(f"the disk size must be between 1 and {MAX_LIMIT // 1024 // 1024} MB")
        if mb * 1024 * 1024 < self.vfs.used():
            fail("that is smaller than the data already stored")
        self.vfs.limit = mb * 1024 * 1024
        self.vfs.dirty = True

    def kernel_ctx(self, panic, record=None):
        return {"version": VERSION, "mode": "KERNEL PANIC" if panic else "system running", "panic": panic,
                "disk": self.vfs.image, "data_dir": data_dir(), "rom": rom_dir(), "log": qout.log_path(),
                "hash_pw": self.hash_pw, "kernel": self, "vfs": self.vfs, "record": record}

    def open_kernel(self):
        """The kernel console, opened from the terminal (command  kernel).  Runs on the main thread, over the whole screen."""
        try:
            self.vfs.sync(True)
        except Exception:
            pass
        r = qkernel.run(self.kernel_ctx(False))
        try:
            ui.invalidate()
        except Exception:
            pass
        if r == "reboot":
            self.do_reboot()
        if r == "shutdown":
            self.do_shutdown()
        return None

    def do_reboot(self):
        self.vfs.sync(True)
        self.music.stop()
        self.songs.stop()
        self.sound.stop()
        raise Reboot()

    def do_shutdown(self):
        self.vfs.sync(True)
        self.music.stop()
        self.songs.stop()
        if self.sound.event("shutdown") and self.sound.backend.name != "off":
            self.sound.wait(1.5)
            time.sleep(0.7)
        raise Shutdown()

    # ---- text programs ---------------------------------------------------------------------------------
    def exec_text(self, path):
        parts = norm(path)
        why = self.access(parts, "r")
        if why:
            fail(why)
        text = self.vfs.read(parts)
        try:
            ast = Parser(lex(text)).program()
        except QuillError as e:
            return f"Error on line {e.line}: {e.msg}"
        proc = Proc(-1, join(parts), parts[-1], {})
        interp = self.base_interp(proc)
        proc.interp = interp
        out = []
        interp.globals.vars["print"] = lambda *a: out.append(" ".join(fmt(x, False) for x in a))
        self.guarded(proc, lambda: interp.block(ast, interp.globals))
        if proc.error:
            out.append(f"Error: {proc.error}")
        return "\n".join(out)[:20000]

    # ---- the real computer ------------------------------------------------------------------------------
    def read_real(self, real):
        real = os.path.abspath(core.expand(str(real).strip().strip('"')))
        if not os.path.isfile(real):
            fail(f"cannot find the file: {real}")
        if os.path.getsize(real) > 4 * 1024 * 1024:
            fail("that file is larger than 4 MB")
        if quillc.is_qc(real):
            try:
                _, ast, _ = quillc.load_qc(real)
                return real, core.decompile(ast), True
            except Exception as e:
                fail(f"cannot read the compiled file: {e}")
        with open(real, "rb") as f:
            raw = f.read()
        try:
            return real, raw.decode("utf-8-sig").replace("\r\n", "\n"), False
        except UnicodeDecodeError:
            fail("only text files (.q) and compiled .qc files can be imported")

    def host_import(self, real, dest):
        self.usb_guard(core.expand(str(real).strip().strip('"')))
        real, text, _ = self.read_real(real)
        parts = norm(dest)
        why = self.access(parts, "w")
        if why:
            fail(why)
        self.vfs.write(parts, text)
        return os.path.basename(real)

    def host_export(self, src, real):
        parts = norm(src)
        why = self.access(parts, "r")
        if why:
            fail(why)
        text = self.vfs.read(parts)
        real = os.path.abspath(core.expand(str(real).strip().strip('"')))
        self.usb_guard(real)
        try:
            os.makedirs(os.path.dirname(real), exist_ok=True)
            core.write_atomic(real, text.encode("utf-8"))
        except OSError as e:
            fail(f"cannot write {real}: {e.strerror}")
        return real

    def host_pick(self, start="."):
        ui.end()
        path = None
        self.in_dialog = True
        try:
            act = qbrowser.Browser(os.path.abspath(core.expand(str(start))), "tree").run()
            if isinstance(act, tuple):
                path = os.path.abspath(act[1])
        except Exception as e:
            qout.log_exception("file picker", e)
        finally:
            self.in_dialog = False
            self.dialog_end = time.time()
            ui.begin(WANT_COLS, WANT_ROWS)
        return path

    def install(self, real):
        """Copy a .q / .qc from the real computer into /apps. -> {ok, msg, path}"""
        try:
            real, text, compiled = self.read_real(real)
            try:
                Parser(lex(text)).program()
            except QuillError as e:
                return {"ok": False, "msg": f"not installed - the program has an error on line {e.line}: {e.msg}", "path": ""}
            meta = parse_meta(text, os.path.basename(real))
            stem = "".join(c if c.isalnum() or c in "-_" else "_" for c in os.path.splitext(os.path.basename(real))[0])[:40] or "app"
            dest = f"/apps/{stem}.q"
            existed = self.vfs.stat(norm(dest)) is not None
            self.vfs.write(norm(dest), text)
            note = " (replaced the older version)" if existed else ""
            if compiled:
                note += " (rebuilt from a .qc file)"
            return {"ok": True, "msg": f"installed {meta['name']}{note}", "path": dest}
        except QuillError as e:
            return {"ok": False, "msg": "not installed - " + e.msg, "path": ""}

    def uninstall(self, name):
        stem = str(name).strip()
        if stem.endswith(".q"):
            stem = stem[:-2]
        path = ["apps", stem + ".q"]
        if self.vfs.stat(path) is None:
            fail(f"'{stem}' is not an installed app (built-in apps cannot be removed)")
        self.vfs.remove(path)
        return stem


# ============================================================================ the machine
def run_kernel(kernel):
    """One boot: run /system/boot.q on the main thread until it ends."""
    interp = Interpreter()
    v = interp.globals.vars
    kernel.add_fs(v)
    kernel.add_os(v)
    v["os_try"] = kernel.make_try(interp)
    v.update(kernel.kernel_calls())
    v["print"] = lambda *a: kernel.say(" ".join(fmt(x, False) for x in a))
    boot = os.path.join(rom_dir(), "boot.q")
    with open(boot, encoding="utf-8") as f:
        src = f.read()
    try:
        ast = Parser(lex(src)).program()
    except QuillError as e:
        raise RuntimeError(f"boot.q error on line {e.line}: {e.msg}")
    interp.block(ast, interp.globals)


def panic_screen(msg):
    cols, rows = ui.size()
    ui.rect(0, 0, cols, rows, "#0000aa")
    lines = ["", "  QUILL OS - KERNEL PANIC", "", "  " + msg[:cols - 4], "",
             "  The system files are rebuilt on every start, and your disk is safe.",
             "  Press R to restart, or Q to quit.", "  Press Ctrl+K for the kernel console (diagnose, check, repair).", "",
             "  Error log: " + qout.log_path()]
    for i, line in enumerate(lines):
        ui.text(1, 1 + i, line[:cols - 2], "#ffffff", "#0000aa")
    ui.flush()


def panic(kernel, msg, record=None):
    """The blue screen.  Returns True to restart.  Ctrl+K opens the kernel console (built into the program, needs no system files)."""
    try:
        while True:
            panic_screen(msg)
            ev = ui.wait(500)
            if ev and ev["type"] == "resize":
                continue
            if ev and ev["type"] == "key":
                k = ev["key"].lower()
                if k in ("r", "q"):
                    return k == "r"
                if k == "ctrl-k":
                    ctx = {"version": VERSION, "mode": "KERNEL PANIC", "panic": True,
                           "disk": os.environ.get("QUILLOS_DISK") or os.path.join(data_dir(), "quillos.disk"),
                           "data_dir": data_dir(), "rom": rom_dir(), "log": qout.log_path(), "hash_pw": Kernel.hash_pw,
                           "kernel": None, "vfs": getattr(kernel, "vfs", None), "record": record}
                    try:
                        res = qkernel.run(ctx)
                    except ui.UIError:
                        raise
                    except Exception as e:
                        qout.log_exception("kernel console", e)
                        res = "back"
                    if res == "reboot":
                        return True
                    if res in ("shutdown", "quit"):
                        return False
    except ui.UIError:
        return False


def stop_screen(text):
    try:
        cols, rows = ui.size()
        ui.rect(0, 0, cols, rows, "#0000aa")
        lines = ["", "  QUILL OS STOPPED", "", "  " + text, "",
                 "  Only one Quill OS can run at a time (two would write the same disk).",
                 "  Your files are safe.  Press any key to close; start Quill OS once more when you are ready."]
        for i, line in enumerate(lines):
            ui.text(1, 1 + i, line[:cols - 2], "#ffffff", "#0000aa")
        ui.flush()
        ui.HOOK = None
        end = time.time() + 20
        while time.time() < end:
            ev = ui.wait(500)
            if ev and ev["type"] == "key":
                break
    except Exception:
        pass


def main(argv):
    ui.begin(WANT_COLS, WANT_ROWS)
    ui.title("Quill OS")
    guard = qsingle.Guard(os.path.join(data_dir(), "instances"))
    if not guard.begin():
        stop_screen("Another Quill OS is already open - this one was stopped, and so is the other.")
        ui.end()
        return 0

    def hook():
        if guard.check():
            raise StopSystem()
        if qclose.EXIT.is_set():
            raise Shutdown()
    ui.HOOK = hook

    def watchdog():                                          # if the main loop is stuck, still end within seconds
        guard.tripped.wait()
        time.sleep(6)
        try:
            ui.end()
        finally:
            os._exit(0)
    threading.Thread(target=watchdog, daemon=True).start()
    kernel = None
    qclose.install(lambda: kernel, ui.find_asset("quillos.ico"))                           # the window's X button: save the disk and warn
    try:
        while True:
            try:
                if kernel is None:
                    kernel = Kernel()
                run_kernel(kernel)
                break                                    # boot.q ended: power off
            except Shutdown:
                break
            except Reboot:
                kernel = Kernel_reboot(kernel)
                continue
            except ui.UIError:
                raise
            except StopSystem:
                try:
                    kernel.vfs.sync(True)
                except Exception:
                    pass
                stop_screen("A second Quill OS was opened, so this one stopped for safety.")
                break
            except BaseException as e:
                if isinstance(e, (KeyboardInterrupt, SystemExit)):
                    break
                qout.log_exception("kernel", e)
                msg = e.msg if isinstance(e, QuillError) else f"{type(e).__name__}: {e}"
                if isinstance(e, PanicTest):
                    msg = f"{e.name}: {e.args[0]}   (this is a TEST)"
                if isinstance(e, QuillError):
                    msg = f"line {e.line}: {e.msg}"
                rec = None
                try:
                    rec = qkernel.make_record(e, kernel, "boot" if kernel is None else "kernel")
                    qkernel.save_record(rec, data_dir())
                except Exception:
                    pass
                try:
                    if kernel is not None:
                        kernel.vfs.sync(True)
                except Exception:
                    pass
                if not panic(kernel, msg, rec):
                    break
                try:
                    kernel = Kernel_reboot(kernel) if kernel is not None else None
                except BaseException as e2:
                    qout.log_exception("restart", e2)
                    kernel = None
    finally:
        guard.stop = True
        ui.HOOK = None
        try:
            if kernel is not None:
                kernel.vfs.sync(True)
        finally:
            guard.end()
            ui.end()
    return 0


def Kernel_reboot(old):
    old.vfs.sync(True)
    k = Kernel(prev=old)
    return k


def reset_system():
    """Recovery (run from the real computer):  quillos.py --reset-admin   removes the System password."""
    path = os.environ.get("QUILLOS_DISK") or os.path.join(data_dir(), "quillos.disk")
    if not os.path.exists(path):
        print("No Quill OS disk found at " + path)
        return 1
    vfs = VFS(path)
    try:
        lines = vfs.read(["systemconfig", "passwd"]).split("\n")
    except QuillError:
        lines = []
    out, found = [], False
    for ln in lines:
        p = ln.split(":")
        if len(p) >= 2 and p[0].lower() == "system":
            out.append(p[0] + ":")
            found = True
        elif ln.strip():
            out.append(ln)
    if not found:
        print("There is no System account on this disk yet - it will be created the next time Quill OS starts.")
        return 1
    vfs.write(["systemconfig", "passwd"], "\n".join(out) + "\n")
    try:
        vfs.remove(["systemconfig", "syskey"])           # a new recovery key is made (and shown) the next time Quill OS starts
    except QuillError:
        pass
    vfs.sync(True)
    print("The System password has been removed and the old recovery key cancelled.")
    print("Start Quill OS: it shows a NEW recovery key; then set a password with:  passwd System <new password>")
    return 0


def start():
    argv = sys.argv[1:]
    if "--reset-system" in argv or "--reset-admin" in argv:
        sys.exit(reset_system())
    if "--here" in argv:
        os.environ["QUILL_NO_RELAUNCH"] = "1"
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="replace")
        except Exception:
            pass
    sys.setrecursionlimit(20000)
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
    ui.SEARCH_DIRS.append(base)
    ui.SEARCH_DIRS.append(os.path.dirname(os.path.abspath(sys.executable if getattr(sys, "frozen", False) else __file__)))
    # Where to boot?  Asked once, in a small window, before anything else opens (the window that is
    # started afterwards is told the answer with --boot, so it does not ask again).
    choice = qboot.from_args(argv, os.environ)
    hidden = False
    if choice is None:
        hidden = qboot.hide_console()
        r = qboot.ask(ui.find_asset("quillos.ico"))
        if r == qboot.CANCEL:
            return 0                                     # Cancel: booting is cancelled and Quill OS closes
        choice = "terminal" if r == qboot.UNAVAILABLE else r
        argv = [a for a in argv if a != "--kernel"] + ["--boot", choice]
    ui.RELAUNCH = ([sys.executable] if getattr(sys, "frozen", False)
                   else [sys.executable, os.path.abspath(__file__)]) + argv
    if ui.window("Quill OS", "quillos.ico"):
        return 0
    if hidden:
        qboot.show_console()                             # no new window was opened: show this one again
    if choice == "kernel":
        ctx = {"version": VERSION, "mode": "kernel console (system not started)", "panic": False,
               "disk": os.environ.get("QUILLOS_DISK") or os.path.join(data_dir(), "quillos.disk"),
               "data_dir": data_dir(), "rom": rom_dir(), "log": qout.log_path(), "hash_pw": Kernel.hash_pw,
               "kernel": None, "vfs": None, "record": None}
        r = qkernel.run_standalone(ctx)
        return 0
    code = 1
    try:
        code = main(argv)
    except Exception as e:
        ui.end()
        qout.log_exception("quillos", e)
        print(f"Quill OS stopped because of an internal error: {type(e).__name__}: {e}", file=sys.stderr)
        print(f"Details: {qout.log_path()}", file=sys.stderr)
    if code and qconsole.own_console():
        try:
            input("\nPress Enter to close...")
        except EOFError:
            pass
    return code


if __name__ == "__main__":
    sys.exit(start())
