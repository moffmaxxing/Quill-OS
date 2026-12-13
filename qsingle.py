"""qsingle - only one Quill OS may run at a time (a safety measure: two systems would both write the same disk).

Every running Quill OS keeps a small "heartbeat" file in <data folder>/instances.  A Quill OS that starts and finds
another one alive writes a "conflict" marker and stops; the one that was already running sees the marker and stops too,
so BOTH windows end.  A crashed instance leaves a file that goes stale after a few seconds and is then ignored.
"""
import os
import threading
import time

BEAT = 0.4
STALE = 4.0


class Guard:
    def __init__(self, folder):
        self.folder = folder
        self.me = os.path.join(folder, "inst-%d-%d.lock" % (os.getpid(), int(time.time() * 1000) % 100000))
        self.marker = os.path.join(folder, "conflict")
        self.started = time.time()
        self.tripped = threading.Event()
        self.registered = False
        self.stop = False

    def _others(self):
        out, now = [], time.time()
        try:
            names = os.listdir(self.folder)
        except OSError:
            return out
        for n in names:
            if not (n.startswith("inst-") and n.endswith(".lock")):
                continue
            p = os.path.join(self.folder, n)
            if p == self.me:
                continue
            try:
                age = now - os.path.getmtime(p)
            except OSError:
                continue
            if age > 60:
                try:
                    os.remove(p)
                except OSError:
                    pass
            elif age < STALE:
                out.append(p)
        return out

    def _touch(self, path):
        with open(path, "w") as f:
            f.write(str(os.getpid()))

    def _marker_after_start(self):
        try:
            return os.path.getmtime(self.marker) > self.started
        except OSError:
            return False

    def _conflict(self):
        try:
            self._touch(self.marker)
        except OSError:
            pass
        self.tripped.set()

    def begin(self):
        """True when this is the only Quill OS; False when another one is already running (this one must stop)."""
        try:
            os.makedirs(self.folder, exist_ok=True)
            if self._others():
                self._conflict()
                return False
            self._touch(self.me)
            self.registered = True
        except OSError:
            return True                                     # cannot tell (read-only folder?): do not block starting
        threading.Thread(target=self._loop, daemon=True).start()
        return True

    def _loop(self):
        while not self.stop:
            try:
                self._touch(self.me)
                if self._marker_after_start() or self._others():
                    self._conflict()
                    return
            except OSError:
                pass
            time.sleep(BEAT)

    def check(self):
        return self.tripped.is_set()

    def end(self):
        self.stop = True
        if self.registered:
            try:
                os.remove(self.me)
            except OSError:
                pass
