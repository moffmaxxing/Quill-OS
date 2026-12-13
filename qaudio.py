"""Quill OS music: reading tags / lengths from audio files, and a background music player with a queue.

  probe(path)       title / artist / album / length for wav, mp3, ogg (Vorbis/Opus) and flac files - pure Python
  MusicPlayer       queue, shuffle, repeat, pause, seek; keeps playing in the background and moves on by itself
  backends          MCIMusic   Windows' built-in media interface (mp3, wav, wma, m4a ...)
                    FakeMusic  a pretend sound card (QUILLOS_SOUND=log) used by the tests
                    NullMusic  no audio output (other systems)
"""
import os
import random
import struct
import threading
import time
import wave

AUDIO_EXT = ("mp3", "wav", "ogg", "wma", "m4a", "aac", "flac")


def ext_of(path):
    return os.path.splitext(str(path))[1][1:].lower()


# ============================================================================ tags and lengths
def _syncsafe(b):
    return (b[0] << 21) | (b[1] << 14) | (b[2] << 7) | b[3]


def _id3_text(body):
    if not body:
        return ""
    enc = body[0]
    raw = body[1:]
    try:
        if enc == 0:
            s = raw.decode("latin-1")
        elif enc == 1:
            s = raw.decode("utf-16")
        elif enc == 2:
            s = raw.decode("utf-16-be")
        else:
            s = raw.decode("utf-8", "replace")
    except (UnicodeDecodeError, ValueError):
        s = raw.decode("latin-1", "replace")
    return s.split("\x00")[0].strip()


def _read_id3v2(data):
    """(tags dict, total tag size in bytes) from the start of an mp3 file."""
    if data[:3] != b"ID3" or len(data) < 10:
        return {}, 0
    ver = data[3]
    flags = data[5]
    size = _syncsafe(data[6:10])
    body = data[10:10 + size]
    total = 10 + size
    pos = 0
    if flags & 0x40 and ver >= 3 and len(body) >= 4:        # extended header
        ext = _syncsafe(body[0:4]) if ver == 4 else int.from_bytes(body[0:4], "big") + 4
        pos = min(ext, len(body))
    names = {"TIT2": "title", "TT2": "title", "TPE1": "artist", "TP1": "artist", "TALB": "album", "TAL": "album"}
    tags = {}
    fid_len, hdr_len = (3, 6) if ver == 2 else (4, 10)
    while pos + hdr_len <= len(body):
        fid = body[pos:pos + fid_len]
        if fid[0] == 0:
            break
        if ver == 2:
            fsize = int.from_bytes(body[pos + 3:pos + 6], "big")
        elif ver == 3:
            fsize = int.from_bytes(body[pos + 4:pos + 8], "big")
        else:
            fsize = _syncsafe(body[pos + 4:pos + 8])
        content = body[pos + hdr_len:pos + hdr_len + fsize]
        pos += hdr_len + fsize
        key = names.get(fid.decode("latin-1", "replace"))
        if key and content and key not in tags:
            tags[key] = _id3_text(content)
        if fsize <= 0:
            break
    return tags, total


_BR = {
    (1, 1): [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448],
    (1, 2): [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384],
    (1, 3): [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
    (2, 1): [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256],
    (2, 2): [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
    (2, 3): [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
}
_SR = {1: [44100, 48000, 32000], 2: [22050, 24000, 16000], 3: [11025, 12000, 8000]}


def _find_frame(data, start):
    """Parse the first valid MPEG audio frame header at or after start."""
    end = min(len(data) - 4, start + 65536)
    i = start
    while i < end:
        if data[i] == 0xFF and (data[i + 1] & 0xE0) == 0xE0:
            vbits = (data[i + 1] >> 3) & 3
            lbits = (data[i + 1] >> 1) & 3
            bri = data[i + 2] >> 4
            sri = (data[i + 2] >> 2) & 3
            if vbits != 1 and lbits != 0 and bri not in (0, 15) and sri != 3:
                ver = {3: 1, 2: 2, 0: 3}[vbits]          # 1 = MPEG1, 2 = MPEG2, 3 = MPEG2.5
                layer = {3: 1, 2: 2, 1: 3}[lbits]
                table = _BR[(1 if ver == 1 else 2, layer)]
                sr = _SR[ver][sri]
                mono = (data[i + 3] >> 6) == 3
                spf = 384 if layer == 1 else (1152 if (layer == 2 or ver == 1) else 576)
                return {"pos": i, "ver": ver, "layer": layer, "bitrate": table[bri] * 1000, "rate": sr,
                        "mono": mono, "spf": spf}
        i += 1
    return None


def _probe_mp3(path, size):
    with open(path, "rb") as f:
        head = f.read(262144)
        f.seek(max(0, size - 128))
        tail = f.read(128)
    tags, tag_len = _read_id3v2(head)
    if not tags and tail[:3] == b"TAG":
        tags = {"title": tail[3:33].split(b"\0")[0].decode("latin-1").strip(),
                "artist": tail[33:63].split(b"\0")[0].decode("latin-1").strip(),
                "album": tail[63:93].split(b"\0")[0].decode("latin-1").strip()}
    info = {"format": "mp3", "len": 0, "title": tags.get("title", ""), "artist": tags.get("artist", ""),
            "album": tags.get("album", "")}
    fr = _find_frame(head, tag_len)
    if not fr:
        return info
    info["rate"] = fr["rate"]
    info["channels"] = 1 if fr["mono"] else 2
    info["bitrate"] = fr["bitrate"]
    side = (17 if fr["mono"] else 32) if fr["ver"] == 1 else (9 if fr["mono"] else 17)
    x = fr["pos"] + 4 + side
    frames = 0
    if head[x:x + 4] in (b"Xing", b"Info") and len(head) >= x + 12:
        if struct.unpack(">I", head[x + 4:x + 8])[0] & 1:
            frames = struct.unpack(">I", head[x + 8:x + 12])[0]
    elif head[fr["pos"] + 36:fr["pos"] + 40] == b"VBRI" and len(head) >= fr["pos"] + 50:
        frames = struct.unpack(">I", head[fr["pos"] + 36 + 14:fr["pos"] + 36 + 18])[0]
    if frames:
        info["len"] = int(frames * fr["spf"] * 1000 / fr["rate"])
    elif fr["bitrate"]:
        audio = size - fr["pos"] - (128 if tail[:3] == b"TAG" else 0)
        info["len"] = int(audio * 8 * 1000 / fr["bitrate"])
    return info


def _probe_wav(path):
    info = {"format": "wav", "len": 0, "title": "", "artist": "", "album": ""}
    try:
        with wave.open(path, "rb") as w:
            info["rate"] = w.getframerate()
            info["channels"] = w.getnchannels()
            info["len"] = int(w.getnframes() * 1000 / max(1, w.getframerate()))
        return info
    except (wave.Error, EOFError):
        pass
    with open(path, "rb") as f:                       # other WAV flavours: read the chunk sizes
        data = f.read(65536)
    if data[:4] == b"RIFF" and data[8:12] == b"WAVE":
        pos = 12
        byte_rate = 0
        while pos + 8 <= len(data):
            cid = data[pos:pos + 4]
            sz = struct.unpack("<I", data[pos + 4:pos + 8])[0]
            if cid == b"fmt " and pos + 20 <= len(data):
                info["channels"] = struct.unpack("<H", data[pos + 10:pos + 12])[0]
                info["rate"] = struct.unpack("<I", data[pos + 12:pos + 16])[0]
                byte_rate = struct.unpack("<I", data[pos + 16:pos + 20])[0]
            elif cid == b"data" and byte_rate:
                info["len"] = int(sz * 1000 / byte_rate)
                break
            pos += 8 + sz + (sz & 1)
    return info


def _vorbis_comments(blob):
    """Parse a Vorbis comment block (after the packet type marker) into a dict of lower-case keys."""
    out = {}
    try:
        vlen = struct.unpack("<I", blob[0:4])[0]
        pos = 4 + vlen
        n = struct.unpack("<I", blob[pos:pos + 4])[0]
        pos += 4
        for _ in range(min(n, 200)):
            clen = struct.unpack("<I", blob[pos:pos + 4])[0]
            text = blob[pos + 4:pos + 4 + clen].decode("utf-8", "replace")
            pos += 4 + clen
            if "=" in text:
                k, v = text.split("=", 1)
                out.setdefault(k.lower(), v)
    except (struct.error, IndexError):
        pass
    return out


def _probe_ogg(path, size):
    with open(path, "rb") as f:
        head = f.read(65536)
        f.seek(max(0, size - 65536))
        tail = f.read(65536)
    info = {"format": "ogg", "len": 0, "title": "", "artist": "", "album": ""}
    rate = 0
    i = head.find(b"\x01vorbis")
    if i >= 0 and len(head) >= i + 16:
        info["channels"] = head[i + 11]
        rate = struct.unpack("<I", head[i + 12:i + 16])[0]
        info["bitrate"] = struct.unpack("<i", head[i + 20:i + 24])[0] if len(head) >= i + 24 else 0
        c = head.find(b"\x03vorbis")
        if c >= 0:
            tags = _vorbis_comments(head[c + 7:])
            info["title"], info["artist"], info["album"] = tags.get("title", ""), tags.get("artist", ""), tags.get("album", "")
    elif head.find(b"OpusHead") >= 0:
        i = head.find(b"OpusHead")
        info["channels"] = head[i + 9]
        rate = 48000
        c = head.find(b"OpusTags")
        if c >= 0:
            tags = _vorbis_comments(head[c + 8:])
            info["title"], info["artist"], info["album"] = tags.get("title", ""), tags.get("artist", ""), tags.get("album", "")
    info["rate"] = rate
    j = tail.rfind(b"OggS")
    if j >= 0 and rate and len(tail) >= j + 14:
        gp = struct.unpack("<q", tail[j + 6:j + 14])[0]
        if gp > 0:
            info["len"] = int(gp * 1000 / rate)
    return info


def _probe_flac(path):
    with open(path, "rb") as f:
        head = f.read(4096)
    info = {"format": "flac", "len": 0, "title": "", "artist": "", "album": ""}
    if head[:4] == b"fLaC" and len(head) >= 42 and (head[4] & 0x7F) == 0:
        si = head[8:42]
        rate = (si[10] << 12) | (si[11] << 4) | (si[12] >> 4)
        total = ((si[13] & 0x0F) << 32) | struct.unpack(">I", si[14:18])[0]
        info["rate"] = rate
        info["channels"] = ((si[12] >> 1) & 7) + 1
        if rate and total:
            info["len"] = int(total * 1000 / rate)
    return info


def probe(path):
    """Tags and length of an audio file; never raises (unknown parts are empty / 0)."""
    ext = ext_of(path)
    base = os.path.splitext(os.path.basename(str(path)))[0]
    info = {"format": ext, "len": 0, "title": "", "artist": "", "album": ""}
    try:
        size = os.path.getsize(path)
        if ext == "mp3":
            info = _probe_mp3(path, size)
        elif ext == "wav":
            info = _probe_wav(path)
        elif ext in ("ogg", "oga", "opus"):
            info = _probe_ogg(path, size)
        elif ext == "flac":
            info = _probe_flac(path)
    except (OSError, struct.error, ValueError, IndexError):
        pass
    if not info.get("title"):
        info["title"] = base
    return info


# ============================================================================ backends
class NullMusic:
    name = "off"

    def play(self, path, ext, length_ms):
        return False, "No audio output is available on this system."

    def pause(self):
        pass

    def resume(self):
        pass

    def stop(self):
        pass

    def seek(self, ms, paused):
        pass

    def position(self):
        return 0

    def length(self):
        return 0

    def finished(self):
        return False

    def set_volume(self, v):
        pass


class FakeMusic:
    """A pretend sound card driven by the clock - for tests (QUILLOS_SOUND=log)."""
    name = "log"

    def __init__(self, log):
        self.log = log
        self.speed = float(os.environ.get("QUILLOS_FAKE_SPEED", "1") or 1)
        self.no_ogg = os.environ.get("QUILLOS_FAKE_NOOGG") == "1"
        self.path = ""
        self.len = 0
        self.base = 0.0
        self.t0 = 0.0
        self.state = "idle"
        self.volume = 100

    def _note(self, text):
        self.log("music:" + text)

    def play(self, path, ext, length_ms):
        if self.no_ogg and ext == "ogg":
            return False, "This Windows cannot play .ogg files."
        self.path = path
        self.len = length_ms or 1000
        self.base = 0.0
        self.t0 = time.time()
        self.state = "playing"
        self._note("play:" + os.path.basename(path))
        return True, ""

    def position(self):
        if self.state == "playing":
            return min(self.len, int(self.base + (time.time() - self.t0) * 1000 * self.speed))
        return int(self.base)

    def pause(self):
        if self.state == "playing":
            self.base = self.position()
            self.state = "paused"
            self._note("pause")

    def resume(self):
        if self.state == "paused":
            self.t0 = time.time()
            self.state = "playing"
            self._note("resume")

    def stop(self):
        self.state = "idle"
        self.base = 0
        self._note("stop")

    def seek(self, ms, paused):
        self.base = max(0, min(self.len, ms))
        self.t0 = time.time()
        self._note("seek:%d" % ms)

    def length(self):
        return self.len

    def finished(self):
        return self.state == "playing" and self.position() >= self.len

    def set_volume(self, v):
        self.volume = v
        self._note("volume:%d" % v)


class MCIMusic:
    """Windows' built-in media interface (winmm MCI) - plays mp3, wav, wma, m4a ... one track at a time."""
    name = "windows"
    ALIAS = "qmusic"

    def __init__(self):
        import ctypes
        self.ctypes = ctypes
        self.mci = ctypes.windll.winmm.mciSendStringW
        self.buf = ctypes.create_unicode_buffer(512)
        self.is_open = False
        self.volume = 100
        self.ended_flag = False

    def _cmd(self, text):
        return self.mci(text, self.buf, 511, 0)

    def _error_text(self, code):
        b = self.ctypes.create_unicode_buffer(256)
        self.ctypes.windll.winmm.mciGetErrorStringW(code, b, 255)
        return b.value or ("error %d" % code)

    def _short(self, path):
        try:
            b = self.ctypes.create_unicode_buffer(1024)
            n = self.ctypes.windll.kernel32.GetShortPathNameW(path, b, 1024)
            return b.value if n else path
        except Exception:
            return path

    def _status(self, what):
        return self.buf.value if self._cmd("status %s %s" % (self.ALIAS, what)) == 0 else ""

    def play(self, path, ext, length_ms):
        self.stop()
        self._cmd("close " + self.ALIAS)             # in case a handle was left open by an earlier player
        kind = {"wav": " type waveaudio", "mp3": " type mpegvideo"}.get(ext, "")
        err = self._cmd('open "%s"%s alias %s' % (self._short(path), kind, self.ALIAS))
        if err:
            return False, self._error_text(err)
        self.is_open = True
        self._cmd("set %s time format milliseconds" % self.ALIAS)
        self.set_volume(self.volume)
        err = self._cmd("play " + self.ALIAS)
        if err:
            msg = self._error_text(err)
            self.stop()
            return False, msg
        return True, ""

    def position(self):
        try:
            return int(self._status("position"))
        except ValueError:
            return 0

    def length(self):
        try:
            return int(self._status("length"))
        except ValueError:
            return 0

    def mode(self):
        return self._status("mode")

    def pause(self):
        if self.is_open:
            self._cmd("pause " + self.ALIAS)

    def resume(self):
        if self.is_open:
            self._cmd("resume " + self.ALIAS)

    def seek(self, ms, paused):
        if not self.is_open:
            return
        self._cmd("seek %s to %d" % (self.ALIAS, max(0, int(ms))))
        self._cmd("play " + self.ALIAS)
        if paused:
            self._cmd("pause " + self.ALIAS)

    def finished(self):
        if not self.is_open:
            return False
        if self.mode() != "stopped":
            return False
        ln = self.length()
        return ln == 0 or self.position() >= ln - 500

    def stop(self):
        if self.is_open:
            self._cmd("stop " + self.ALIAS)
            self._cmd("close " + self.ALIAS)
            self.is_open = False

    def set_volume(self, v):
        self.volume = max(0, min(100, int(v)))
        if self.is_open:
            self._cmd("setaudio %s volume to %d" % (self.ALIAS, self.volume * 10))


# ============================================================================ the player
class MusicPlayer:
    def __init__(self, backend, resolve, volume_fn, log=None):
        self.b = backend
        self.resolve = resolve              # virtual path -> real path (or None)
        self.volume_fn = volume_fn          # () -> volume 0..100 (0 when muted)
        self.log = log or (lambda s: None)
        self.lock = threading.RLock()
        self.queue = []                     # virtual paths
        self.order = []                     # play order (indices into queue)
        self.cursor = -1                    # position within order
        self.repeat = "off"                 # off | all | one
        self.shuffle = False
        self.state = "idle"                 # idle | playing | paused | error
        self.meta = {}
        self.error = ""
        self.thread = None

    # ---- queue helpers
    def _make_order(self, first=None):
        idx = list(range(len(self.queue)))
        if self.shuffle:
            random.shuffle(idx)
            if first is not None and first in idx:
                idx.remove(first)
                idx.insert(0, first)
        self.order = idx
        self.cursor = 0 if first is None else self.order.index(first)

    def _current_index(self):
        if 0 <= self.cursor < len(self.order):
            return self.order[self.cursor]
        return -1

    def _start_current(self):
        i = self._current_index()
        if i < 0:
            self.state = "idle"
            return False
        vpath = self.queue[i]
        real = self.resolve(vpath)
        if not real:
            self.state, self.error = "error", "File not found: " + vpath
            return False
        self.meta = probe(real)
        self.meta["path"] = vpath
        ok, err = self.b.play(real, ext_of(real), self.meta.get("len", 0))
        if not ok:
            self.state, self.error = "error", err or "Cannot play this file."
            return False
        self.b.set_volume(self.volume_fn())
        self.state, self.error = "playing", ""
        self._ensure_thread()
        return True

    def _ensure_thread(self):
        if self.thread is None or not self.thread.is_alive():
            self.thread = threading.Thread(target=self._monitor, daemon=True)
            self.thread.start()

    def _monitor(self):
        while True:
            time.sleep(0.25)
            with self.lock:
                if self.state == "playing" and self.b.finished():
                    self._advance(True)
                if self.state not in ("playing", "paused"):
                    if self.state == "idle":
                        return

    def _advance(self, auto):
        """Move to the next track (auto = the previous one just ended)."""
        n = len(self.order)
        if n == 0:
            self.state = "idle"
            return
        if auto and self.repeat == "one":
            self._start_current()
            return
        nxt = self.cursor + 1
        if nxt >= n:
            if self.repeat == "all" or not auto:
                nxt = 0
                if self.shuffle and auto:
                    cur = self._current_index()
                    self._make_order(None)
                    self.cursor = 0
                    nxt = 0
            else:
                self.b.stop()
                self.state = "idle"
                self.cursor = n - 1
                return
        self.cursor = nxt
        # skip over files that cannot be played, but not forever
        for _ in range(n):
            if self._start_current():
                return
            self.cursor = (self.cursor + 1) % n
        # nothing playable

    # ---- commands
    def play_queue(self, vpaths, start=0):
        with self.lock:
            self.queue = [str(p) for p in vpaths]
            if not self.queue:
                self.b.stop()
                self.state = "idle"
                return {"ok": False, "error": "Nothing to play."}
            start = max(0, min(len(self.queue) - 1, int(start)))
            self._make_order(start)
            ok = self._start_current()
            return {"ok": ok, "error": self.error if not ok else ""}

    def pause(self):
        with self.lock:
            if self.state == "playing":
                self.b.pause()
                self.state = "paused"

    def resume(self):
        with self.lock:
            if self.state == "paused":
                self.b.resume()
                self.state = "playing"

    def toggle(self):
        with self.lock:
            if self.state == "playing":
                self.pause()
            elif self.state == "paused":
                self.resume()
            elif self.queue:
                if self.cursor < 0 or self.cursor >= len(self.order):
                    self.cursor = 0
                self._start_current()

    def stop(self):
        with self.lock:
            self.b.stop()
            if self.state != "error":
                self.state = "idle"

    def next(self):
        with self.lock:
            if self.queue:
                self._advance(False)

    def prev(self):
        with self.lock:
            if not self.queue:
                return
            if self.state in ("playing", "paused") and self.b.position() > 3000:
                self.b.seek(0, self.state == "paused")
                return
            n = len(self.order)
            self.cursor = (self.cursor - 1) % n
            self._start_current()

    def seek(self, ms):
        with self.lock:
            if self.state in ("playing", "paused"):
                ln = self.meta.get("len", 0) or self.b.length()
                ms = max(0, int(ms))
                if ln:
                    ms = min(ms, max(0, ln - 500))
                self.b.seek(ms, self.state == "paused")

    def set_repeat(self, mode):
        with self.lock:
            if mode in ("off", "all", "one"):
                self.repeat = mode
            return self.repeat

    def set_shuffle(self, flag):
        with self.lock:
            flag = bool(flag)
            if flag != self.shuffle:
                cur = self._current_index()
                self.shuffle = flag
                if self.queue:
                    self._make_order(cur if cur >= 0 else None)
            return self.shuffle

    def reset(self):
        """Stop and switch to a fresh audio backend (repairs music that stopped working)."""
        with self.lock:
            try:
                self.b.stop()
            except Exception:
                pass
            self.state = "idle"
            self.b = make_music_backend(self.log)
        return self.b.name

    def shutdown(self):
        """Stop playing and end the monitor thread (the player is being thrown away, e.g. on reboot)."""
        with self.lock:
            self.queue, self.order, self.cursor = [], [], -1
            try:
                self.b.stop()
            except Exception:
                pass
            self.state = "idle"
            self.resolve = lambda v: None

    def apply_volume(self):
        with self.lock:
            self.b.set_volume(self.volume_fn())

    def snapshot(self):
        with self.lock:
            pos = ln = 0
            if self.state in ("playing", "paused"):
                pos = self.b.position()
                ln = self.meta.get("len", 0) or self.b.length()
            return {"state": self.state, "pos": pos, "len": ln, "index": self.cursor + 1 if self.cursor >= 0 else 0,
                    "count": len(self.queue), "path": self.meta.get("path", "") if self.state in ("playing", "paused", "error") else "",
                    "title": self.meta.get("title", ""), "artist": self.meta.get("artist", ""),
                    "album": self.meta.get("album", ""), "format": self.meta.get("format", ""),
                    "bitrate": self.meta.get("bitrate", 0), "rate": self.meta.get("rate", 0),
                    "repeat": self.repeat, "shuffle": self.shuffle, "error": self.error, "output": self.b.name}


def make_music_backend(log):
    mode = os.environ.get("QUILLOS_SOUND", "auto").lower()
    if mode == "log":
        return FakeMusic(log)
    if mode != "off" and os.name == "nt":
        try:
            return MCIMusic()
        except Exception:
            return NullMusic()
    return NullMusic()
