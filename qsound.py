"""Quill OS sound: synthesised beeps and tones, plus a small "sound scheme" for system events.

How it works
  * Sounds are generated in memory as 16-bit mono WAV data (sine / square / triangle / noise),
    cached as small temp files and played by the host.
  * Windows: Windows' built-in media interface (MCI, through ctypes) plays them - several at once.
    If that fails the standard winsound module is used.
  * Other systems (and QUILLOS_SOUND=off): silent.  QUILLOS_SOUND=log writes what would have been
    played to <data dir>/sound.log - the tests use that.
Playback runs on a background thread, so a slow sound never slows the screen down.
"""
import array
import io
import itertools
import json
import math
import os
import queue
import random
import sys
import tempfile
import threading
import time
import wave

RATE = 22050
MAX_NOTES = 64
MAX_TOTAL_MS = 12000
MAX_VOICES = 8

# Process-wide counters: names for Windows audio handles and temp files are NEVER reused, even after a
# reboot of Quill OS, so an old handle can not collide with a new one.
_ALIASES = itertools.count(1)
_FILES = itertools.count(1)
_TIDIED = [False]

# name -> [[frequency Hz (0 = rest), milliseconds, volume 0-100, wave], ...]
EVENTS = {
    "error": [[220, 110, 100, "square"], [165, 170, 100, "square"]],
    "warn": [[440, 90, 90, "square"], [0, 50, 0, "sine"], [440, 90, 90, "square"]],
    "info": [[660, 90, 80, "sine"]],
    "ok": [[523, 70, 80, "triangle"], [784, 120, 80, "triangle"]],
    "notify": [[880, 90, 70, "sine"], [1175, 150, 70, "sine"]],
    "boot": [[262, 90, 80, "triangle"], [330, 90, 80, "triangle"], [392, 90, 80, "triangle"], [523, 260, 80, "triangle"]],
    "login": [[392, 80, 80, "triangle"], [523, 80, 80, "triangle"], [659, 170, 80, "triangle"]],
    "logout": [[659, 80, 80, "triangle"], [523, 80, 80, "triangle"], [392, 170, 80, "triangle"]],
    "shutdown": [[659, 90, 80, "triangle"], [523, 90, 80, "triangle"], [392, 90, 80, "triangle"], [262, 280, 80, "triangle"]],
    "crash": [[392, 120, 70, "triangle"], [330, 120, 70, "triangle"], [262, 120, 70, "triangle"], [196, 380, 70, "triangle"]],
    "click": [[1000, 14, 50, "square"]],
}
WAVES = ("sine", "square", "triangle", "noise")


def clean_sequence(seq):
    """Turn whatever an app passed in into a safe list of [freq, ms, vol, wave]."""
    out = []
    total = 0
    if not isinstance(seq, (list, tuple)):
        return out
    for note in list(seq)[:MAX_NOTES]:
        if not isinstance(note, (list, tuple)) or len(note) < 2:
            continue
        try:
            freq = float(note[0])
            ms = float(note[1])
            vol = float(note[2]) if len(note) > 2 else 100.0
        except (TypeError, ValueError):
            continue
        wv = str(note[3]) if len(note) > 3 else "square"
        if wv not in WAVES:
            wv = "square"
        freq = 0.0 if not (freq == freq) else max(0.0, min(8000.0, freq))
        ms = 1.0 if not (ms == ms) else max(1.0, min(5000.0, ms))
        vol = 100.0 if not (vol == vol) else max(0.0, min(100.0, vol))
        if total + ms > MAX_TOTAL_MS:
            ms = MAX_TOTAL_MS - total
            if ms < 1:
                break
        total += ms
        out.append([freq, ms, vol, wv])
    return out


def synthesize(seq, master):
    """WAV file bytes for a cleaned sequence at master volume 0-100."""
    gain = (max(0.0, min(100.0, float(master))) / 100.0) ** 2
    pcm = array.array("h")
    rnd = random.Random(1234)
    for freq, ms, vol, wv in seq:
        n = int(RATE * ms / 1000.0)
        if n <= 0:
            continue
        if freq <= 0 or vol <= 0:
            pcm.extend([0] * n)
            continue
        amp = 32767 * 0.32 * gain * (vol / 100.0)
        att = max(1, min(n // 4, int(RATE * 0.004)))
        rel = max(1, min(n // 3, int(RATE * 0.012)))
        step = freq / RATE
        phase = 0.0
        two_pi = 2.0 * math.pi
        for i in range(n):
            if wv == "sine":
                s = math.sin(two_pi * phase)
            elif wv == "square":
                s = 0.7 if phase < 0.5 else -0.7
            elif wv == "triangle":
                s = 4.0 * abs(phase - 0.5) - 1.0
            else:
                s = rnd.uniform(-1.0, 1.0)
            if i < att:
                s *= i / att
            elif i > n - rel:
                s *= (n - i) / rel
            pcm.append(int(s * amp))
            phase += step
            if phase >= 1.0:
                phase -= 1.0
    if sys.byteorder == "big":
        pcm.byteswap()
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())
    return buf.getvalue()


def duration_ms(seq):
    return sum(n[1] for n in seq)


# ------------------------------------------------------------------------------ backends
class NullBackend:
    name = "off"

    def play(self, path, ms, label):
        return True

    def stop_all(self):
        pass

    def close(self):
        pass


class LogBackend:
    name = "log"

    def __init__(self, log_path):
        self.log_path = log_path

    def play(self, path, ms, label):
        try:
            with open(self.log_path, "a", encoding="utf-8") as f:
                f.write(json.dumps({"t": round(time.time(), 3), "label": label, "ms": int(ms), "file": os.path.basename(path)}) + "\n")
        except OSError:
            pass
        return True

    def stop_all(self):
        pass

    def close(self):
        pass


class WindowsBackend:
    """MCI (winmm) for overlapping playback; winsound as the fallback."""
    name = "windows"

    def __init__(self):
        import ctypes
        self.ctypes = ctypes
        self.mci = ctypes.windll.winmm.mciSendStringW
        self.buf = ctypes.create_unicode_buffer(256)
        self.cmds = queue.Queue()
        threading.Thread(target=self._mci_loop, daemon=True).start()
        self.lock = threading.Lock()
        self.voices = []          # aliases, oldest first
        self.timers = {}
        import winsound
        self.winsound = winsound

    # Every media command runs on ONE thread: a sound opened on one thread can not be reliably stopped from another
    # (that made a song keep playing after Pause / Stop).
    def _mci_loop(self):
        while True:
            text, box, done = self.cmds.get()
            try:
                box.append(self.mci(text, self.buf, 255, 0))
            except Exception:
                box.append(-1)
            done.set()

    def _cmd(self, text):
        box, done = [], threading.Event()
        self.cmds.put((text, box, done))
        if not done.wait(3.0):
            return -1
        return box[0] if box else -1

    def _end(self, alias):
        """Stop a sound and release it."""
        self._cmd("stop " + alias)
        return self._cmd("close " + alias)

    def _close(self, alias):
        with self.lock:
            self.timers.pop(alias, None)
            if alias in self.voices:
                self.voices.remove(alias)
                self._end(alias)

    def play(self, path, ms, label):
        try:
            with self.lock:
                while len(self.voices) >= MAX_VOICES:
                    old = self.voices.pop(0)
                    self._end(old)
                    tm = self.timers.pop(old, None)
                    if tm:
                        tm.cancel()
                alias = "qsnd%d_%d" % (os.getpid(), next(_ALIASES))
                ok = self._cmd('open "%s" type waveaudio alias %s' % (path, alias)) == 0
                if ok and self._cmd("play " + alias) == 0:
                    self.voices.append(alias)
                    t = threading.Timer(ms / 1000.0 + 0.5, self._close, args=(alias,))
                    t.daemon = True
                    self.timers[alias] = t
                    t.start()
                    return True
                if ok:
                    self._end(alias)
            self.winsound.PlaySound(path, self.winsound.SND_FILENAME | self.winsound.SND_ASYNC)
            return True
        except Exception:
            return False

    def stop_all(self):
        with self.lock:
            for alias in self.voices:
                self._end(alias)
            self.voices = []
            for tm in self.timers.values():
                tm.cancel()
            self.timers = {}
        try:
            self.winsound.PlaySound(None, self.winsound.SND_PURGE)
        except Exception:
            pass

    def close(self):
        self.stop_all()


def make_backend(log_path):
    mode = os.environ.get("QUILLOS_SOUND", "auto").lower()
    if mode == "off":
        return NullBackend()
    if mode == "log":
        return LogBackend(log_path)
    if os.name == "nt":
        try:
            return WindowsBackend()
        except Exception:
            return NullBackend()
    return NullBackend()


# ------------------------------------------------------------------------------ the sound system
class SoundSystem:
    def __init__(self, data_dir):
        self.volume = 60
        self.muted = False
        self.events_on = True
        self.log_path = os.path.join(data_dir, "sound.log")
        self.backend = make_backend(self.log_path)
        self.dir = os.path.join(tempfile.gettempdir(), "quillos_snd")
        try:
            os.makedirs(self.dir, exist_ok=True)
            if not _TIDIED[0]:                          # tidy up files from earlier runs (once per program start)
                _TIDIED[0] = True
                for name in os.listdir(self.dir):
                    if name.endswith(".wav"):
                        try:
                            os.remove(os.path.join(self.dir, name))
                        except OSError:
                            pass
        except OSError:
            pass
        self.cache = {}
        self.last_event = {}
        self.q = queue.Queue()
        self.pending = 0
        self.worker = None
        self.lock = threading.Lock()

    # ---- settings
    def set_volume(self, v):
        try:
            self.volume = int(max(0, min(100, round(float(v)))))
        except (TypeError, ValueError):
            pass
        return self.volume

    def set_muted(self, flag):
        self.muted = bool(flag)
        if self.muted:
            self.backend.stop_all()
        return self.muted

    def set_events(self, flag):
        self.events_on = bool(flag)
        return self.events_on

    def info(self):
        return {"backend": self.backend.name, "volume": self.volume, "muted": self.muted, "events": self.events_on}

    # ---- playing
    def _ensure_worker(self):
        if self.worker is None or not self.worker.is_alive():
            self.worker = threading.Thread(target=self._run, daemon=True)
            self.worker.start()

    def _run(self):
        while True:
            item = self.q.get()
            if item is None:                           # shut down
                self.q.task_done()
                return
            seq, vol, label = item
            try:
                key = (json.dumps(seq), vol)
                path = self.cache.get(key)
                if path is None or not os.path.exists(path):
                    data = synthesize(seq, vol)
                    path = os.path.join(self.dir, "s%d_%d.wav" % (os.getpid(), next(_FILES)))
                    with open(path, "wb") as f:
                        f.write(data)
                    if len(self.cache) > 200:
                        self.cache.clear()
                    self.cache[key] = path
                self.backend.play(path, duration_ms(seq), label)
            except Exception:
                pass
            finally:
                with self.lock:
                    self.pending -= 1
                self.q.task_done()

    def tone(self, seq, label="tone"):
        """Play a sequence of [freq, ms, vol, wave] notes.  Returns True when it was accepted."""
        if self.muted or self.volume <= 0:
            return False
        clean = clean_sequence(seq)
        if not clean:
            return False
        with self.lock:
            if self.pending >= 12:
                return False
            self.pending += 1
        self._ensure_worker()
        self.q.put((clean, self.volume, label))
        return True

    def beep(self, freq=880, ms=120, wave_name="square"):
        return self.tone([[freq, ms, 100, wave_name]], "beep")

    def event(self, name, force=False):
        """A system event sound (error, warn, info, ok, notify, boot, login, ...).
        force=True plays it even when system sounds are switched off (for testing)."""
        name = str(name)
        if name not in EVENTS or (not self.events_on and not force):
            return False
        now = time.time()
        if now - self.last_event.get(name, 0) < 0.15:
            return False
        self.last_event[name] = now
        return self.tone(EVENTS[name], "event:" + name)

    def stop(self):
        self.backend.stop_all()

    def reset(self):
        """Throw away the audio backend and start a fresh one (repairs sound that stopped working).
        Volume, mute and system-sound settings are kept."""
        try:
            self.backend.close()
        except Exception:
            pass
        with self.lock:
            self.pending = 0
            self.cache.clear()
            self.last_event.clear()
        try:
            while True:
                self.q.get_nowait()
                self.q.task_done()
        except queue.Empty:
            pass
        self.backend = make_backend(self.log_path)
        return self.backend.name

    def wait(self, timeout=2.0):
        """Wait until everything queued has been handed to the sound card (used before shutdown and in tests)."""
        end = time.time() + timeout
        while time.time() < end:
            with self.lock:
                if self.pending <= 0:
                    return True
            time.sleep(0.02)
        return False
