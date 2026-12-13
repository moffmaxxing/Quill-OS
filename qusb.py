"""qusb - notices USB / removable drives for Quill OS.

A background thread watches the computer's drives.  Removable drives that appear or vanish create events;
the OS shows them as a message in the terminal and a banner.  Drives are never opened until the user mounts them.

On Windows the real drive list comes from kernel32.  For testing anywhere else, point QUILLOS_FAKE_USB_FILE at a
text file whose lines look like   E|/some/folder|LABEL|1     (letter | real folder | label | removable 1/0).
"""
import os
import sys
import threading
import time

POLL = 2.0


def human(n):
    n = float(n or 0)
    for u in ("B", "KB", "MB", "GB", "TB"):
        if n < 1024 or u == "TB":
            return (f"{n:.0f} {u}" if u == "B" else f"{n:.1f} {u}")
        n /= 1024
    return ""


def _windows_drives():
    import ctypes
    k = ctypes.windll.kernel32
    old = k.SetErrorMode(1)                      # no "insert a disk" pop-ups
    out = {}
    try:
        mask = k.GetLogicalDrives()
        sysdrive = (os.environ.get("SystemDrive") or "C:")[:1].upper()
        for i in range(26):
            if not mask & (1 << i):
                continue
            letter = chr(65 + i)
            root = letter + ":\\"
            kind = k.GetDriveTypeW(root)         # 2 removable, 3 fixed
            if kind not in (2, 3) or letter == sysdrive:
                continue
            label = ctypes.create_unicode_buffer(261)
            ok = k.GetVolumeInformationW(root, label, 261, None, None, None, None, 0)
            if not ok:
                continue                         # empty card reader / not ready
            free, total, tfree = ctypes.c_ulonglong(), ctypes.c_ulonglong(), ctypes.c_ulonglong()
            k.GetDiskFreeSpaceExW(root, ctypes.byref(free), ctypes.byref(total), ctypes.byref(tfree))
            out[letter] = {"drive": letter, "root": root, "label": label.value, "size": int(total.value),
                           "removable": kind == 2}
    finally:
        k.SetErrorMode(old)
    return out


def _fake_drives(path):
    out = {}
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                bits = line.rstrip("\n").split("|")
                if len(bits) < 3 or not bits[0].strip() or not os.path.isdir(bits[1]):
                    continue
                letter = bits[0].strip()[:1].upper()
                size = 0
                try:
                    st = os.statvfs(bits[1])
                    size = st.f_blocks * st.f_frsize
                except (OSError, AttributeError):
                    pass
                out[letter] = {"drive": letter, "root": bits[1], "label": bits[2],
                               "size": size, "removable": (bits[3].strip() != "0") if len(bits) > 3 else True}
    except OSError:
        pass
    return out


class UsbWatcher:
    def __init__(self):
        self.drives = {}
        self.events = []
        self.seq = 0
        self.lock = threading.Lock()
        self.on_remove = None
        self.primed = False
        self.thread = None
        self.stop = False

    def scan(self):
        fake = os.environ.get("QUILLOS_FAKE_USB_FILE")
        try:
            if fake:
                return _fake_drives(fake)
            if sys.platform == "win32":
                return _windows_drives()
        except Exception:
            pass
        return {}

    def poll_once(self):
        now = self.scan()
        with self.lock:
            first = not self.primed
            self.primed = True
            old = self.drives
            self.drives = now
            for letter, d in now.items():
                if letter not in old and d["removable"]:
                    self._event("added", d, first)
            gone = [l for l, d in old.items() if l not in now and d["removable"]]
            for letter in gone:
                self._event("removed", old[letter], False)
        cb = self.on_remove
        if cb:
            for letter in gone:
                try:
                    cb(letter)
                except Exception:
                    pass

    def _event(self, kind, d, at_start):
        self.seq += 1
        self.events.append({"id": self.seq, "type": kind, "drive": d["drive"], "label": d["label"],
                            "size": d["size"], "size_text": human(d["size"]), "at_start": at_start})
        del self.events[:-50]

    def start(self):
        if self.thread is not None:
            return
        def loop():
            while not self.stop:
                try:
                    self.poll_once()
                except Exception:
                    pass
                time.sleep(POLL)
        self.thread = threading.Thread(target=loop, daemon=True)
        self.thread.start()

    def list(self):
        with self.lock:
            return [dict(d) for _, d in sorted(self.drives.items())]

    def get(self, letter):
        with self.lock:
            d = self.drives.get(letter)
            return dict(d) if d else None

    def since(self, last):
        with self.lock:
            return [dict(e) for e in self.events if e["id"] > last], self.seq


_watcher = None


def watcher():
    global _watcher
    if _watcher is None:
        _watcher = UsbWatcher()
        _watcher.poll_once()
        _watcher.start()
    return _watcher
