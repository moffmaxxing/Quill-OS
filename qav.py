"""qav - Quill Audio Video: the .qav song format, its single-voice player, and its Editor dictionary.

A .qav file is plain text.  ONE voice only (like the PC speaker of old): one note sounds at a time.

    qav: 1
    title: Ode to Joy
    tempo: 108
    wave: square
    o4 q E E F G | G F E D | C C D E | E:q. D:e D:h |      # notes are capitals, lengths are lowercase
    lyrics: Joy- ful joy- ful we a- dore thee                 # one syllable per note
    scene sun yellow on blue                                  # the "video" part: a text picture ...
      |  \\ | /
    end
    show:sun C D E                                            # ... shown from this point of the song

Everything about the format is in QAV_FORMAT.txt.  This module has
  parse(text)        -> ParseResult   (syntax, spans for colouring, issues)
  compile_song(text) -> Song          (timeline of notes, lyrics, scene cues, issues)
  render(...)        -> 16-bit mono WAV (pure Python; no numpy)
  SongPlayer         plays a Song through the Quill OS sound system in the background
  QavDict            the dictionary behind Auto Complete / Insert for .qav files in the Editor
"""
import array
import bisect
import difflib
import io
import math
import os
import random
import re
import sys
import threading
import time
import wave
import zlib

FORMAT_VERSION = 1
RATE = 22050
MAX_EVENTS = 40000
MAX_MS = 10 * 60 * 1000
MAX_TEXT = 300000
MAX_SCENE_ROWS = 24
MAX_SCENE_COLS = 78

WAVES = ("square", "sine", "triangle", "saw", "pulse", "noise")
LEN_BEATS = {"w": 4.0, "h": 2.0, "q": 1.0, "e": 0.5, "s": 0.25, "t": 0.125}
DYNAMICS = {"ppp": 15, "pp": 28, "p": 42, "mp": 58, "mf": 72, "f": 86, "ff": 96, "fff": 100}
SEMITONE = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
COLOURS = {"black": "#000000", "white": "#FFFFFF", "red": "#FF5555", "green": "#55FF55", "blue": "#5555FF",
           "yellow": "#FFFF55", "cyan": "#55FFFF", "magenta": "#FF55FF", "orange": "#FFAA00", "pink": "#FF99CC",
           "purple": "#AA55FF", "brown": "#AA5500", "grey": "#AAAAAA", "gray": "#AAAAAA", "navy": "#0000AA",
           "teal": "#00AAAA", "gold": "#FFD700", "silver": "#C0C0C0"}
META_KEYS = ("qav", "title", "artist", "album", "by", "about", "loop")
MUSIC_KEYS = ("tempo", "meter", "wave", "volume", "octave", "staccato", "transpose", "length")
HEADER_KEYS = META_KEYS + MUSIC_KEYS
LYRIC_KEYS = ("lyrics", "lyric")

# span classes for the Editor's colouring
C_COMMENT, C_KEY, C_VALUE, C_NOTE, C_REST, C_SETTING, C_BAR, C_WORD, C_LYRIC, C_ART, C_ERROR = range(11)

_LEN = r"[whqest](?:\.\.?|3)?"
_LENSUM = r"%s(?:\+%s)*" % (_LEN, _LEN)
_RE_LENSUM = re.compile(r"^" + _LENSUM + r"$")
_RE_LEN1 = re.compile(r"^([whqest])(\.\.?|3)?$")
_RE_NOTE = re.compile(r"^([A-G])([#b]?)(\d)?(?::(" + _LENSUM + r"))?$")
_RE_REST = re.compile(r"^R(?::(" + _LENSUM + r"))?$")
_RE_MANY = re.compile(r"^(?:[A-G][#b]?\d?(?::[a-z.0-9+]+)?){2,}$")
_RE_HDR = re.compile(r"^([a-z]+)\s*:\s*(.*)$")
_RE_SECTION = re.compile(r"^\[([A-Za-z0-9_-]+)\]$")
_RE_PLAY = re.compile(r"^play\s+([A-Za-z0-9_-]+)(?:\s+x(\d+))?$")
_RE_SCENE = re.compile(r"^scene\s+([A-Za-z0-9_-]+)\s*(.*)$")
_RE_NAME = re.compile(r"^[A-Za-z0-9_-]+$")

# every word the parser knows - used for "did you mean ...?"
KNOWN_WORDS = (["tempo=", "meter=", "wave=", "volume=", "octave=", "staccato=", "transpose=", "length=", "show:"] +
               list(DYNAMICS) + list(LEN_BEATS) + ["R", "T", "M", "o", "v"] + list(WAVES))


def fmt_len(beats):
    return ("%.3f" % beats).rstrip("0").rstrip(".")


def note_name(midi):
    return NAMES[midi % 12] + str(midi // 12 - 1)


def midi_freq(midi):
    return 440.0 * 2.0 ** ((midi - 69) / 12.0)


def parse_len(spec):
    """'q' 'e.' 'h+q' 's3' -> beats (a quarter note is 1.0) or None."""
    if not spec or not _RE_LENSUM.match(spec):
        return None
    total = 0.0
    for part in spec.split("+"):
        m = _RE_LEN1.match(part)
        if not m:
            return None
        b = LEN_BEATS[m.group(1)]
        mod = m.group(2)
        if mod == ".":
            b *= 1.5
        elif mod == "..":
            b *= 1.75
        elif mod == "3":
            b *= 2.0 / 3.0
        total += b
    return total


def check_setting(key, val):
    """Validates a setting.  -> (True, value) or (False, 'what is wrong')."""
    val = str(val).strip()
    try:
        if key == "tempo":
            x = float(val)
            if not 20 <= x <= 400:
                return False, "tempo is beats per minute from 20 to 400"
            return True, x
        if key == "meter":
            m = re.match(r"^(\d+)/(\d+)$", val)
            if not m or not 1 <= int(m.group(1)) <= 32 or int(m.group(2)) not in (1, 2, 4, 8, 16, 32):
                return False, "meter looks like 4/4, 3/4 or 6/8 (bottom number 1, 2, 4, 8, 16 or 32)"
            return True, (int(m.group(1)), int(m.group(2)))
        if key == "wave":
            if val not in WAVES:
                return False, "wave is one of: " + ", ".join(WAVES)
            return True, val
        if key == "volume":
            x = int(val)
            if not 0 <= x <= 100:
                return False, "volume is 0 to 100"
            return True, x
        if key == "octave":
            x = int(val)
            if not 0 <= x <= 8:
                return False, "octave is 0 to 8 (4 holds middle C)"
            return True, x
        if key == "staccato":
            x = int(val)
            if not 10 <= x <= 100:
                return False, "staccato is the percent of each note that sounds, 10 to 100"
            return True, x
        if key == "transpose":
            x = int(val)
            if not -48 <= x <= 48:
                return False, "transpose is a number of semitones from -48 to 48"
            return True, x
        if key == "length":
            b = parse_len(val)
            if b is None or "+" in val:
                return False, "length is w h q e s t, optionally with . or 3 (for example q. or e3)"
            return True, b
        if key == "loop":
            low = val.lower()
            if low in ("yes", "true", "on", "1"):
                return True, True
            if low in ("no", "false", "off", "0"):
                return True, False
            return False, "loop is yes or no"
    except ValueError:
        return False, "%s needs a number" % key
    return False, "unknown setting"


def parse_colour(word):
    w = str(word).strip()
    if w.lower() in COLOURS:
        return COLOURS[w.lower()]
    if re.match(r"^#[0-9A-Fa-f]{6}$", w):
        return w.upper()
    return None


def suggest(word, pool=None):
    pool = pool or KNOWN_WORDS
    near = difflib.get_close_matches(word, pool, n=1, cutoff=0.6)
    return near[0] if near else ""


# ============================================================================ parsing
class ParseResult:
    def __init__(self):
        self.meta = {}
        self.blocks = []            # [{"name", "line", "items", "flat"}]
        self.scenes = {}
        self.issues = []
        self.spans = []
        self.has_play = False


def _issue(res, line, col, sev, msg):
    key = (line, col, msg)
    if key in res._seen:
        return
    res._seen.add(key)
    if len(res.issues) < 300:
        res.issues.append([line, col, sev, msg])


def _words_nc(s):
    """Words of a line up to a comment.  '#FF0000' is a colour, any other word starting with # is a comment."""
    out = []
    for w in s.split():
        if w.startswith("#") and not re.match(r"^#[0-9A-Fa-f]{6}$", w):
            break
        out.append(w)
    return out


def _tokens(s):
    """[(col, text)] for a music line; a word that starts with # begins a comment."""
    out = []
    for m in re.finditer(r"\S+", s):
        if m.group(0).startswith("#"):
            break
        out.append((m.start(), m.group(0)))
    return out


def _classify(text):
    """-> (kind, data, span class) or (None, error message, C_ERROR)."""
    if text in ("|", "||", "|]"):
        return "bar", None, C_BAR
    if text == "|:":
        return "open", None, C_BAR
    m = re.match(r"^:\|(?:x(\d+))?$", text)
    if m:
        n = int(m.group(1)) if m.group(1) else 2
        if not 1 <= n <= 64:
            return None, "a repeat count is 1 to 64 (:|x3 plays the bars three times)", C_ERROR
        return "close", n, C_BAR
    if text == ">":
        return "oct", 1, C_SETTING
    if text == "<":
        return "oct", -1, C_SETTING
    m = _RE_NOTE.match(text)
    if m:
        octv = int(m.group(3)) if m.group(3) is not None else None
        b = parse_len(m.group(4)) if m.group(4) else None
        return "note", (m.group(1), m.group(2), octv, b), C_NOTE
    m = _RE_REST.match(text)
    if m:
        b = parse_len(m.group(1)) if m.group(1) else None
        return "rest", b, C_REST
    if _RE_LENSUM.match(text) and "+" not in text:
        return "len", parse_len(text), C_SETTING
    if text in DYNAMICS:
        return "dyn", DYNAMICS[text], C_SETTING
    m = re.match(r"^T(\d+(?:\.\d+)?)$", text)
    if m:
        ok, v = check_setting("tempo", m.group(1))
        return ("set", ("tempo", v), C_SETTING) if ok else (None, v, C_ERROR)
    m = re.match(r"^M(\d+/\d+)$", text)
    if m:
        ok, v = check_setting("meter", m.group(1))
        return ("set", ("meter", v), C_SETTING) if ok else (None, v, C_ERROR)
    m = re.match(r"^o(\d+)$", text)
    if m:
        ok, v = check_setting("octave", m.group(1))
        return ("set", ("octave", v), C_SETTING) if ok else (None, v, C_ERROR)
    m = re.match(r"^v(\d+)$", text)
    if m:
        ok, v = check_setting("volume", m.group(1))
        return ("set", ("volume", v), C_SETTING) if ok else (None, v, C_ERROR)
    m = re.match(r"^([a-z]+)=(\S*)$", text)
    if m and m.group(1) in MUSIC_KEYS:
        ok, v = check_setting(m.group(1), m.group(2))
        return ("set", (m.group(1), v), C_SETTING) if ok else (None, v, C_ERROR)
    if m:
        s = suggest(m.group(1) + "=", ["%s=" % k for k in MUSIC_KEYS])
        return None, "unknown setting '%s'%s" % (m.group(1), (" - did you mean %s?" % s) if s else ""), C_ERROR
    m = re.match(r"^show:(.*)$", text)
    if m:
        if not _RE_NAME.match(m.group(1)):
            return None, "show: needs a scene name, for example show:sunrise", C_ERROR
        return "show", m.group(1), C_WORD
    # ---- diagnose the mistake
    if _RE_MANY.match(text) or ("+" in text and re.match(r"^[A-G]", text)):
        return None, "one voice only - write one note at a time (C E G), not a chord", C_ERROR
    if re.match(r"^[A-G][#b]?\d{2,}", text):
        return None, "octaves are a single digit 0-8 (C4 is middle C)", C_ERROR
    m = re.match(r"^[A-GR][#b]?\d?:(.*)$", text)
    if m and m.group(1) == "":
        return None, "write the length right after the colon: %sq  (w h q e s t)" % text, C_ERROR
    if m:
        return None, "'%s' is not a length - use w h q e s t, with . or 3, joined by + (E:q  E:q.  E:h+e)" % m.group(1), C_ERROR
    if re.match(r"^[a-g][#b]?\d?$", text) and text not in ("e",):
        return None, "notes are capital letters (%s); lengths are lowercase" % (text[0].upper() + text[1:]), C_ERROR
    if text == "r":
        return None, "a rest is a capital R", C_ERROR
    s = suggest(text)
    return None, "unknown word '%s'%s" % (text, (" - did you mean '%s'?" % s) if s else ""), C_ERROR


def parse(text):
    res = ParseResult()
    res._seen = set()
    text = str(text).replace("\r", "")
    if len(text) > MAX_TEXT:
        _issue(res, 0, 0, "error", "this song file is too big (over %d characters)" % MAX_TEXT)
        text = text[:MAX_TEXT]
    lines = text.split("\n")
    res.spans = [[] for _ in lines]
    cur = {"name": "", "line": -1, "items": []}
    res.blocks.append(cur)
    names = {"": cur}
    i = 0
    n = len(lines)

    def span(row, a, b, cls):
        if b > a:
            res.spans[row].append([a, b, cls])

    while i < n:
        raw = lines[i]
        s = raw.strip()
        ind = len(raw) - len(raw.lstrip())
        if s == "":
            if cur["items"] and cur["items"][-1]["k"] != "gap":
                cur["items"].append({"k": "gap", "line": i})
            i += 1
            continue
        if s.startswith("#"):
            span(i, ind, len(raw), C_COMMENT)
            i += 1
            continue
        # ---- scene ... end
        m = _RE_SCENE.match(s)
        if m:
            name = m.group(1)
            rest = _words_nc(m.group(2))
            fg, bg = "", ""
            span(i, ind, ind + 5, C_WORD)
            span(i, ind + 6, ind + 6 + len(name), C_WORD)
            if name in res.scenes:
                _issue(res, i, ind + 6, "error", "there is already a scene called '%s'" % name)
            col = raw.find(m.group(2), ind + 6 + len(name)) if m.group(2) else len(raw)
            words = rest
            k = 0
            if k < len(words) and words[k] != "on":
                c = parse_colour(words[k])
                if c is None:
                    _issue(res, i, col, "error", "unknown colour '%s' - use a name (%s ...) or #RRGGBB" % (words[k], ", ".join(list(COLOURS)[:6])))
                else:
                    fg = c
                k += 1
            if k < len(words):
                if words[k] == "on" and k + 1 < len(words):
                    c = parse_colour(words[k + 1])
                    if c is None:
                        _issue(res, i, col, "error", "unknown colour '%s'" % words[k + 1])
                    else:
                        bg = c
                    k += 2
                else:
                    _issue(res, i, col, "error", "a scene line looks like:  scene name yellow on blue")
                    k = len(words)
            if k < len(words):
                _issue(res, i, col, "error", "extra words after the scene colours: '%s'" % " ".join(words[k:]))
            if rest:
                last = rest[-1]
                span(i, col, raw.rfind(last) + len(last), C_VALUE)
                hash_at = raw.find(" #", raw.rfind(last) + len(last) - 1) if not last.startswith("#") else raw.find(" #", raw.rfind(last) + len(last))
                if hash_at >= 0 and raw[hash_at + 1:hash_at + 8] and not re.match(r"^#[0-9A-Fa-f]{6}(\s|$)", raw[hash_at + 1:]):
                    span(i, hash_at + 1, len(raw), C_COMMENT)
            art = []
            j = i + 1
            closed = False
            while j < n:
                r2 = lines[j]
                s2 = r2.strip()
                if s2 == "end":
                    span(j, len(r2) - len(r2.lstrip()), len(r2.rstrip()), C_WORD)
                    closed = True
                    break
                lead = r2.lstrip()
                if lead.startswith("|"):
                    row = lead[1:].rstrip()
                    if len(art) < MAX_SCENE_ROWS:
                        if len(row) > MAX_SCENE_COLS:
                            _issue(res, j, 0, "warn", "scene picture rows are cut at %d characters" % MAX_SCENE_COLS)
                            row = row[:MAX_SCENE_COLS]
                        art.append(row)
                    elif len(art) == MAX_SCENE_ROWS:
                        _issue(res, j, 0, "warn", "a scene has at most %d rows - the rest is ignored" % MAX_SCENE_ROWS)
                        art.append(None)
                    span(j, 0, len(r2), C_ART)
                elif s2 == "":
                    if len(art) < MAX_SCENE_ROWS:
                        art.append("")
                elif s2.startswith("#"):
                    span(j, 0, len(r2), C_COMMENT)
                else:
                    _issue(res, j, 0, "error", "picture rows start with |  (or close the scene with: end)")
                    span(j, 0, len(r2), C_ERROR)
                j += 1
            if not closed:
                _issue(res, i, 0, "error", "scene '%s' is never closed - finish it with a line that says: end" % name)
            art = [a for a in art if a is not None]
            while art and art[-1] == "":
                art.pop()
            res.scenes.setdefault(name, {"fg": fg, "bg": bg, "art": art, "line": i})
            i = j + 1
            continue
        # ---- [section]
        m = _RE_SECTION.match(s)
        if m:
            name = m.group(1)
            if name in names:
                _issue(res, i, ind, "error", "there is already a section called '%s'" % name)
            cur = {"name": name, "line": i, "items": []}
            res.blocks.append(cur)
            names.setdefault(name, cur)
            span(i, ind, ind + len(s), C_WORD)
            i += 1
            continue
        # ---- play name [xN]
        m = _RE_PLAY.match(s.split(" #")[0].strip())
        if m:
            cnt = int(m.group(2)) if m.group(2) else 1
            if not 1 <= cnt <= 64:
                _issue(res, i, ind, "error", "play name x3 repeats a section 1 to 64 times")
                cnt = 1
            res.has_play = True
            cur["items"].append({"k": "play", "name": m.group(1), "n": cnt, "line": i, "col": ind + 5})
            span(i, ind, ind + 4, C_WORD)
            span(i, ind + 5, ind + 5 + len(m.group(1)), C_VALUE)
            rest_at = ind + 5 + len(m.group(1))
            if m.group(2):
                span(i, raw.find(" x", rest_at) + 1, raw.find(" x", rest_at) + 2 + len(m.group(2)), C_SETTING)
            hash_at = raw.find(" #", rest_at)
            if hash_at >= 0:
                span(i, hash_at + 1, len(raw), C_COMMENT)
            i += 1
            continue
        if s.startswith("play"):
            if s == "play" or s.startswith("play "):
                _issue(res, i, ind, "error", "play needs a section name:  play chorus   or   play chorus x2")
                i += 1
                continue
        # ---- header / lyrics:  key: value
        m = _RE_HDR.match(s)
        if m and not (m.group(1) == "show" and re.match(r"^show:\S", s)):
            key = m.group(1)
            vstart = raw.find(":", ind) + 1
            while vstart < len(raw) and raw[vstart] == " ":
                vstart += 1
            body = raw[vstart:]
            if key in LYRIC_KEYS:
                body_nc = body.split(" #")[0] if " #" in body else body
                body_nc = body_nc.rstrip()
                span(i, ind, ind + len(key), C_KEY)
                span(i, vstart, vstart + len(body_nc), C_LYRIC)
                if " #" in body:
                    span(i, vstart + body.index(" #") + 1, len(raw), C_COMMENT)
                syls = body_nc.split()
                if not syls:
                    _issue(res, i, ind, "warn", "this lyrics line is empty")
                cur["items"].append({"k": "lyr", "syls": syls, "line": i})
                i += 1
                continue
            if key in HEADER_KEYS:
                val = body.split(" #")[0].strip() if key not in ("title", "artist", "album", "by", "about") else body.strip()
                span(i, ind, ind + len(key), C_KEY)
                span(i, vstart, vstart + len(body.rstrip()), C_VALUE)
                if key in META_KEYS:
                    if key == "qav":
                        try:
                            v = int(val)
                            if v > FORMAT_VERSION:
                                _issue(res, i, vstart, "warn", "this song is format %d - this Quill OS knows format %d" % (v, FORMAT_VERSION))
                        except ValueError:
                            _issue(res, i, vstart, "error", "qav: needs the format number (qav: 1)")
                    elif key == "loop":
                        ok, v = check_setting("loop", val)
                        if not ok:
                            _issue(res, i, vstart, "error", v)
                        else:
                            res.meta["loop"] = v
                    else:
                        res.meta[key] = val
                else:
                    ok, v = check_setting(key, val)
                    if not ok:
                        _issue(res, i, vstart, "error", v)
                    else:
                        cur["items"].append({"k": "set", "key": key, "val": v, "line": i, "col": ind})
                i += 1
                continue
            if key == "show":
                _issue(res, i, ind, "error", "write show:name with no space, for example  show:sunrise")
                span(i, ind, ind + len(key), C_ERROR)
                i += 1
                continue
            if m.group(2) != "" or s.endswith(":"):
                s1 = suggest(key, list(HEADER_KEYS) + list(LYRIC_KEYS))
                _issue(res, i, ind, "error", "unknown setting '%s'%s" % (key, (" - did you mean '%s'?" % s1) if s1 else ""))
                span(i, ind, ind + len(key), C_ERROR)
                i += 1
                continue
        # ---- a line of music
        for col, tok in _tokens(raw):
            kind, data, cls = _classify(tok)
            if kind is None:
                _issue(res, i, col, "error", data)
                span(i, col, col + len(tok), C_ERROR)
                continue
            span(i, col, col + len(tok), cls)
            cur["items"].append({"k": "tok", "kind": kind, "data": data, "text": tok, "line": i, "col": col})
        hash_at = -1
        for mm in re.finditer(r"(?:^|\s)#", raw):
            hash_at = mm.end() - 1
            break
        if hash_at >= 0:
            span(i, hash_at, len(raw), C_COMMENT)
        i += 1
    for row in res.spans:
        row.sort()
    for blk in res.blocks:
        blk["flat"] = _expand(res, blk)
    return res


def _expand(res, blk):
    """Unrolls |: ... :|x3 repeats inside a section."""
    out = []
    stack = []
    for it in blk["items"]:
        if it["k"] == "tok" and it["kind"] == "open":
            stack.append(len(out))
            out.append(it)
        elif it["k"] == "tok" and it["kind"] == "close":
            if not stack:
                _issue(res, it["line"], it["col"], "error", "':|' has no '|:' before it")
                out.append(it)
                continue
            start = stack.pop()
            seg = list(out[start:])
            out.append(it)
            seg2 = seg + [it]
            for _ in range(it["data"] - 1):
                out.extend(seg2)
                if len(out) > 400000:
                    _issue(res, it["line"], it["col"], "error", "too many repeats")
                    return out
        else:
            out.append(it)
    for start in stack:
        it = out[start]
        _issue(res, it["line"], it["col"], "error", "'|:' is never closed with ':|'")
    return out


# ============================================================================ compiling
class Song:
    def __init__(self):
        self.meta = {}
        self.title = ""
        self.events = []
        self.starts = []
        self.cues = []
        self.cue_times = []
        self.scenes = {}
        self.lyrics = []
        self.issues = []
        self.length = 0.0
        self.notes = 0
        self.tempo = 120.0
        self.meter = (4, 4)
        self.loop = False
        self.waves = []

    @property
    def errors(self):
        return [x for x in self.issues if x[2] == "error"]

    @property
    def ok(self):
        return not self.errors and bool(self.events)

    def first_error(self):
        e = self.errors
        if e:
            return "line %d: %s" % (e[0][0] + 1, e[0][3])
        if not self.events:
            return "this song has no notes"
        return ""


class _State:
    def __init__(self):
        self.tempo = 120.0
        self.meter = (4, 4)
        self.wave = "square"
        self.vol = 80
        self.octave = 4
        self.dlen = 1.0
        self.stac = 90
        self.trans = 0
        self.t = 0.0
        self.bar_beats = 0.0
        self.bar_no = 1
        self.pend = []                # notes (since the last blank line / lyrics line) waiting for their words
        self.first = True


def compile_song(text, pr=None):
    pr = pr or parse(text)
    song = Song()
    song.meta = dict(pr.meta)
    song.title = pr.meta.get("title", "")
    song.scenes = pr.scenes
    song.loop = bool(pr.meta.get("loop", False))
    song.issues = pr.issues
    blocks = {b["name"]: b for b in pr.blocks}
    st = _State()
    used = set()
    res = pr
    waves_used = []

    def apply_setting(key, val):
        if key == "tempo":
            st.tempo = val
        elif key == "meter":
            st.meter = val
        elif key == "wave":
            st.wave = val
        elif key == "volume":
            st.vol = val
        elif key == "octave":
            st.octave = val
        elif key == "staccato":
            st.stac = val
        elif key == "transpose":
            st.trans = val
        elif key == "length":
            st.dlen = val

    def bar_check(line, col):
        want = st.meter[0] * 4.0 / st.meter[1]
        if st.bar_beats > 0 and abs(st.bar_beats - want) > 1e-6:
            if not (st.bar_no == 1 and st.bar_beats < want):
                _issue(res, line, col, "warn", "bar %d has %s beats but %d/%d wants %s" % (st.bar_no, fmt_len(st.bar_beats), st.meter[0], st.meter[1], fmt_len(want)))
        if st.bar_beats > 0:
            st.bar_no += 1
        st.bar_beats = 0.0

    def run(blk, depth, stack):
        used.add(blk["name"])
        for it in blk["flat"]:
            if len(song.events) >= MAX_EVENTS:
                _issue(res, it.get("line", 0), 0, "error", "this song has too many notes (over %d)" % MAX_EVENTS)
                return False
            if st.t > MAX_MS:
                _issue(res, it.get("line", 0), 0, "error", "this song is longer than 10 minutes")
                return False
            k = it["k"]
            if k == "set":
                apply_setting(it["key"], it["val"])
            elif k == "gap":
                st.pend = []
            elif k == "lyr":
                li = len(song.lyrics)
                syls = it["syls"]
                song.lyrics.append(list(syls))
                above = st.pend
                st.pend = []
                for j in range(min(len(syls), len(above))):
                    above[j]["ll"], above[j]["si"] = li, j
                    above[j]["syl"] = "" if syls[j] == "_" else syls[j]
                if not above and syls:
                    _issue(res, it["line"], 0, "warn", "there are no notes above this lyrics line - put the words directly under their notes")
                elif syls and len(syls) != len(above):
                    _issue(res, it["line"], 0, "warn", "this lyrics line has %d syllable%s but %d note%s sit above it (a _ holds a syllable over a note)" % (len(syls), "" if len(syls) == 1 else "s", len(above), "" if len(above) == 1 else "s"))
            elif k == "play":
                nm = it["name"]
                if nm not in blocks or nm == "":
                    _issue(res, it["line"], it["col"], "error", "there is no section called '%s' - add a line  [%s]" % (nm, nm))
                    continue
                if nm in stack or depth >= 6:
                    _issue(res, it["line"], it["col"], "error", "section '%s' plays itself" % nm)
                    continue
                st.pend = []
                for _ in range(it["n"]):
                    if run(blocks[nm], depth + 1, stack | {nm}) is False:
                        return False
                st.pend = []
            else:
                kind = it["kind"]
                data = it["data"]
                if kind == "set":
                    apply_setting(data[0], data[1])
                elif kind == "len":
                    st.dlen = data
                elif kind == "dyn":
                    st.vol = data
                elif kind == "oct":
                    o = st.octave + data
                    if not 0 <= o <= 8:
                        _issue(res, it["line"], it["col"], "warn", "the octave can not go beyond 0 - 8")
                    st.octave = max(0, min(8, o))
                elif kind == "bar":
                    bar_check(it["line"], it["col"])
                elif kind == "open":
                    bar_check(it["line"], it["col"])
                elif kind == "close":
                    bar_check(it["line"], it["col"])
                elif kind == "show":
                    if data not in pr.scenes:
                        _issue(res, it["line"], it["col"], "error", "there is no scene called '%s' - add a block:  scene %s ... end" % (data, data))
                    else:
                        song.cues.append((st.t, data))
                elif kind in ("note", "rest"):
                    if kind == "note":
                        letter, acc, octv, b = data
                    else:
                        b = data
                    if st.first:
                        st.first = False
                        song.tempo = st.tempo
                        song.meter = st.meter
                    beats = b if b is not None else st.dlen
                    # an inline length may be a sum (E:q+e): re-read it from the token text
                    if ":" in it["text"]:
                        beats = parse_len(it["text"].split(":", 1)[1])
                    ms = beats * 60000.0 / st.tempo
                    ev = {"t": st.t, "ms": ms, "snd": ms, "f": 0.0, "w": st.wave, "v": st.vol, "rest": kind == "rest",
                          "name": "R", "midi": -1, "line": it["line"], "col": it["col"], "len": len(it["text"]),
                          "syl": "", "ll": -1, "si": -1}
                    if kind == "note":
                        o = octv if octv is not None else st.octave
                        midi = (o + 1) * 12 + SEMITONE[letter] + (1 if acc == "#" else -1 if acc == "b" else 0) + st.trans
                        f = midi_freq(midi)
                        if not 20 <= f <= 8000:
                            _issue(res, it["line"], it["col"], "warn", "%s is outside the range this speaker can play (20 - 8000 Hz) - it is made silent" % it["text"])
                            ev["rest"] = True
                            ev["f"] = 0.0
                        else:
                            ev["f"] = f
                        ev["midi"] = midi
                        ev["name"] = note_name(midi) if 0 <= midi < 128 else it["text"]
                        ev["snd"] = ms * st.stac / 100.0
                        if not ev["rest"]:
                            song.notes += 1
                            if st.wave not in waves_used:
                                waves_used.append(st.wave)
                            st.pend.append(ev)
                    song.events.append(ev)
                    st.t += ms
                    st.bar_beats += beats
        return True

    # With  play  lines the song is the notes above the first [section] plus the [song] section; without, everything in order.
    plan = ([pr.blocks[0]] + [b for b in pr.blocks if b["name"] == "song"]) if pr.has_play else list(pr.blocks)
    for blk in plan:
        if run(blk, 0, frozenset()) is False:
            break
    if pr.has_play:
        for b in pr.blocks[1:]:
            if b["name"] not in used and b["name"] != "song":
                _issue(res, b["line"], 0, "warn", "section '%s' is never played - add a line  play %s" % (b["name"], b["name"]))
    # sticky lyric position for every event (the syllable that was sung last)
    ll, si = -1, -1
    for ev in song.events:
        if ev["ll"] >= 0:
            ll, si = ev["ll"], ev["si"]
        ev["ll_cur"], ev["si_cur"] = ll, si
    song.length = st.t
    song.starts = [e["t"] for e in song.events]
    song.cues.sort(key=lambda c: c[0])
    song.cue_times = [c[0] for c in song.cues]
    song.waves = waves_used
    if not song.events and not any(x[2] == "error" for x in res.issues):
        _issue(res, 0, 0, "warn", "this song has no notes")
    song.issues = res.issues
    return song


def song_info(song, pr_scenes=True):
    """What apps are told about a song (plain data)."""
    lyr = []
    for line in song.lyrics:
        row = []
        for sy in line:
            if sy == "_":
                row.append(["", 1])
            elif sy.endswith("-") and len(sy) > 1:
                row.append([sy[:-1], 1])
            else:
                row.append([sy, 0])
        lyr.append(row)
    return {"ok": song.ok, "error": song.first_error(), "title": song.title, "artist": song.meta.get("artist", ""),
            "album": song.meta.get("album", ""), "by": song.meta.get("by", ""), "about": song.meta.get("about", ""),
            "tempo": song.tempo, "meter": "%d/%d" % song.meter, "loop": song.loop, "length": int(song.length),
            "notes": song.notes, "issues": sorted([list(x) for x in song.issues], key=lambda x: (x[0], x[1])), "lyrics": lyr,
            "scenes": {k: {"fg": v["fg"], "bg": v["bg"], "art": list(v["art"])} for k, v in song.scenes.items()},
            "waves": list(song.waves)}


# ============================================================================ sound
_CYCLES = {}


def _cycle(wv, freq, amp):
    """One short loop of the wave: a whole number of periods, so tiling it gives a steady, in-tune tone."""
    key = (wv, int(round(freq * 100)), amp)
    c = _CYCLES.get(key)
    if c is not None:
        return c
    per = RATE / freq
    best_m, best_err = 1, 9.0
    m = 1
    while m <= 24 and (m * per <= 4000 or m == 1):
        err = abs(m * per - round(m * per)) / (m * per)
        if err < best_err:
            best_m, best_err = m, err
        if err < 0.0004:
            break
        m += 1
    n = max(2, int(round(best_m * per)))
    out = array.array("h", [0]) * n
    two_pi = 2.0 * math.pi
    for i in range(n):
        p = (i * best_m / n) % 1.0
        if wv == "sine":
            s = math.sin(two_pi * p)
        elif wv == "square":
            s = 0.7 if p < 0.5 else -0.7
        elif wv == "triangle":
            s = 4.0 * abs(p - 0.5) - 1.0
        elif wv == "saw":
            s = 1.6 * p - 0.8
        else:                                       # pulse: a thin square wave
            s = 0.7 if p < 0.25 else -0.7
        out[i] = int(s * amp)
    if len(_CYCLES) > 600:
        _CYCLES.clear()
    _CYCLES[key] = out
    return out


def _tone(wv, freq, vol, n, gain, rnd):
    if n <= 0:
        return array.array("h")
    amp = int(32767 * 0.32 * gain * vol / 100.0)
    if amp <= 0 or freq <= 0:
        return array.array("h", bytes(2 * n))
    if wv == "noise":
        out = array.array("h", [rnd.randint(-amp, amp) for _ in range(n)])
    else:
        cyc = _cycle(wv, freq, amp)
        out = (cyc * (n // len(cyc) + 1))[:n]
    att = max(1, min(n // 4, int(RATE * 0.004)))
    rel = max(1, min(n // 3, int(RATE * 0.012)))
    for i in range(att):
        out[i] = int(out[i] * i / att)
    for i in range(rel):
        out[n - 1 - i] = int(out[n - 1 - i] * i / rel)
    return out


def render(song, master=60, start_ms=0.0, speed=1.0):
    """The song (from start_ms) as 16-bit mono samples.  -> (array('h'), milliseconds of sound at this speed)."""
    gain = (max(0.0, min(100.0, float(master))) / 100.0) ** 2
    speed = max(0.25, min(4.0, float(speed)))
    rnd = random.Random(7)
    pcm = array.array("h")
    first = max(0, bisect.bisect_right(song.starts, start_ms) - 1)
    cur = 0
    for ev in song.events[first:]:
        t0 = ev["t"]
        t1 = t0 + ev["ms"]
        if t1 <= start_ms:
            continue
        a = max(t0, start_ms)
        end_s = int(round((t1 - start_ms) / speed * RATE / 1000.0))
        slot = end_s - cur
        if slot <= 0:
            continue
        snd_end = t0 + ev["snd"]
        snd_n = int(round((snd_end - a) / speed * RATE / 1000.0)) if snd_end > a else 0
        snd_n = max(0, min(slot, snd_n))
        if ev["rest"] or snd_n <= 0:
            pcm.extend(array.array("h", bytes(2 * slot)))
        else:
            pcm.extend(_tone(ev["w"], ev["f"], ev["v"], snd_n, gain, rnd))
            if slot > snd_n:
                pcm.extend(array.array("h", bytes(2 * (slot - snd_n))))
        cur = end_s
    if sys.byteorder == "big":
        pcm.byteswap()
    return pcm, len(pcm) * 1000.0 / RATE


def write_wav(path, pcm):
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())


# ============================================================================ the player
class SongPlayer:
    """Plays one song at a time in the background.  Rendering happens on a worker thread; the clock that drives
    the lyrics / scenes / editor highlight is the wall clock from the moment the sound was handed to the sound card."""

    def __init__(self, sound):
        self.sound = sound
        self.lock = threading.RLock()
        self.song = None
        self.state = "stopped"
        self.ended = False
        self.loading = False
        self.speed = 1.0
        self.loop = None                    # None = what the song says
        self.base = 0.0
        self.anchor = 0.0
        self.gen = 0
        self.timer = None
        self.file = ""
        self.error = ""
        self.audible = False
        self.counter = 0
        self.label = ""
        self.cached = None                  # (key, path, ms): the last full play-through, reused when looping
        self.sid = 0                        # changes whenever a different song is started
        self.made = []                      # temp .wav files this player wrote (old ones are deleted)

    # ---- helpers
    def _looping(self):
        if self.loop is not None:
            return bool(self.loop)
        return bool(self.song and self.song.loop)

    def _cancel(self):
        if self.timer is not None:
            self.timer.cancel()
            self.timer = None

    def _silence(self):
        try:
            self.sound.backend.stop_all()
        except Exception:
            pass

    def position(self):
        with self.lock:
            if self.song is None:
                return 0.0
            if self.state == "playing" and not self.loading:
                p = self.base + (time.time() - self.anchor) * 1000.0 * self.speed
                return max(0.0, min(self.song.length, p))
            return self.base

    # ---- control
    def play(self, song, start_ms=0.0, label=""):
        with self.lock:
            self._cancel()
            self._silence()
            self.song = song
            self.sid += 1
            self.label = label
            self.ended = False
            self.error = ""
            self._start(start_ms)

    def _start(self, start_ms):
        with self.lock:
            self.gen += 1
            g = self.gen
            self._cancel()
            self.state = "playing"
            self.loading = True
            self.ended = False
            self.base = max(0.0, min(self.song.length, float(start_ms)))
            threading.Thread(target=self._go, args=(g, self.base, self.speed), daemon=True).start()

    def _go(self, g, start_ms, speed):
        song = self.song
        path = ""
        audible = not self.sound.muted and self.sound.volume > 0 and self.sound.backend.name != "off"
        ms = max(0.0, (song.length - start_ms) / speed)
        try:
            if audible and ms > 0:
                key = (id(song), self.sound.volume, speed)
                c = self.cached
                if start_ms == 0 and c and c[0] == key and os.path.exists(c[1]):
                    path, ms = c[1], c[2]
                else:
                    pcm, ms = render(song, self.sound.volume, start_ms, speed)
                    with self.lock:
                        if g != self.gen:
                            return
                        self.counter += 1
                        path = "%s/song%d_%d.wav" % (self.sound.dir, id(self) % 100000, self.counter)
                    write_wav(path, pcm)
                    if start_ms == 0:
                        self.cached = (key, path, ms)
        except Exception as e:
            with self.lock:
                if g == self.gen:
                    self.error = "could not make the sound: %s" % e
            path = ""
        with self.lock:
            if g != self.gen:
                return
            if path:
                try:
                    self.sound.backend.play(path, ms, "song:" + (self.song.title or "untitled"))
                except Exception as e:
                    self.error = "could not play: %s" % e
                self.file = path
                self._tidy(path)
            self.audible = bool(path)
            self.anchor = time.time()
            self.loading = False
            self.timer = threading.Timer(max(0.05, ms / 1000.0 + 0.05), self._finished, args=(g,))
            self.timer.daemon = True
            self.timer.start()

    def _tidy(self, current):
        """Deletes the sound files of earlier plays (not the one playing, nor the one kept for looping)."""
        keep = {current}
        if self.cached:
            keep.add(self.cached[1])
        if current not in self.made:
            self.made.append(current)
        left = []
        for p in self.made:
            if p in keep:
                left.append(p)
                continue
            try:
                os.remove(p)
            except FileNotFoundError:
                pass
            except OSError:
                left.append(p)                  # still in use (Windows): try again next time
        self.made = left[-12:]

    def _finished(self, g):
        with self.lock:
            if g != self.gen or self.state != "playing":
                return
            if self._looping():
                self._start(0.0)
                return
            self.state = "stopped"
            self.ended = True
            self.base = self.song.length if self.song else 0.0
            self.timer = None

    def pause(self):
        with self.lock:
            if self.state != "playing":
                return False
            pos = self.position()
            self.gen += 1
            self._cancel()
            self._silence()
            self.state = "paused"
            self.loading = False
            self.base = pos
            return True

    def resume(self):
        with self.lock:
            if self.state == "paused" and self.song is not None:
                self._start(self.base)
                return True
            if self.state == "stopped" and self.song is not None:
                self._start(0.0)
                return True
            return False

    def toggle(self):
        with self.lock:
            if self.state == "playing":
                return self.pause()
            return self.resume()

    def stop(self):
        with self.lock:
            self.gen += 1
            self._cancel()
            self._silence()
            self.state = "stopped"
            self.loading = False
            self.ended = False
            self.base = 0.0

    def shutdown(self):
        self.stop()

    def seek(self, ms):
        with self.lock:
            if self.song is None:
                return False
            ms = max(0.0, min(self.song.length, float(ms)))
            if self.state == "playing":
                self._silence()
                self._start(ms)
            else:
                self.base = ms
            return True

    def set_speed(self, x):
        with self.lock:
            try:
                x = max(0.5, min(2.0, round(float(x) * 20) / 20.0))
            except (TypeError, ValueError):
                return self.speed
            if self.state == "playing" and self.song is not None:
                pos = self.position()
                self.speed = x
                self._silence()
                self._start(pos)
            else:
                self.speed = x
            return self.speed

    def set_loop(self, flag):
        with self.lock:
            self.loop = None if flag is None else bool(flag)
            return self._looping()

    def apply_volume(self):
        """The volume or mute setting changed: start again from where we are so the new level is used."""
        with self.lock:
            if self.state == "playing" and self.song is not None and not self.loading:
                pos = self.position()
                self._silence()
                self._start(pos)

    # ---- what apps ask for, every frame
    def status(self):
        with self.lock:
            s = self.song
            pos = self.position()
            d = {"state": self.state, "ended": self.ended, "loading": self.loading, "pos": int(pos),
                 "len": int(s.length) if s else 0, "title": s.title if s else "", "artist": s.meta.get("artist", "") if s else "",
                 "by": s.meta.get("by", "") if s else "", "speed": self.speed, "loop": self._looping(),
                 "audible": self.audible, "error": self.error, "label": self.label, "sid": self.sid,
                 "volume": self.sound.volume, "muted": self.sound.muted,
                 "note": "", "midi": -1, "freq": 0, "rest": True, "line": -1, "col": 0, "tlen": 0, "syl": "",
                 "ll": -1, "si": -1, "scene": ""}
            if s is None or not s.events:
                return d
            i = bisect.bisect_right(s.starts, pos) - 1
            if i < 0:
                i = 0
            ev = s.events[min(i, len(s.events) - 1)]
            if self.state in ("playing", "paused") or pos > 0:
                d.update({"note": ev["name"], "midi": ev["midi"], "freq": int(ev["f"]), "rest": ev["rest"] or pos >= ev["t"] + ev["snd"],
                          "line": ev["line"], "col": ev["col"], "tlen": ev["len"], "syl": (ev["syl"][:-1] if ev["syl"].endswith("-") and len(ev["syl"]) > 1 else ev["syl"]),
                          "ll": ev["ll_cur"], "si": ev["si_cur"]})
            j = bisect.bisect_right(s.cue_times, pos) - 1
            if j >= 0:
                d["scene"] = s.cues[j][1]
            return d


# ============================================================================ the Editor dictionary
class QavDict:
    """Auto Complete and Insert phrases for .qav files.  The data is compressed in /system/dict/qav.z
    (built by tools/make_qavdict.py) and read the first time it is needed."""

    def __init__(self, path):
        self.path = path
        self.loaded = False
        self.error = ""
        self.keys, self.words, self.values, self.phrases = [], [], {}, []

    def load(self):
        if self.loaded:
            return True
        try:
            raw = zlib.decompress(open(self.path, "rb").read()).decode("utf-8")
        except Exception as e:
            self.error = "%s: %s" % (type(e).__name__, e)
            return False
        for line in raw.split("\n"):
            p = line.split("\t")
            if len(p) < 3:
                continue
            k = p[0]
            if k == "K":
                self.keys.append((p[1], p[2], (p[3] if len(p) > 3 else "").replace("\\n", "\n")))
            elif k == "W":
                self.words.append((p[1], p[2], (p[3] if len(p) > 3 else p[1]).replace("\\n", "\n")))
            elif k == "V":
                self.values.setdefault(p[1], []).append((p[2], p[3] if len(p) > 3 else ""))
            elif k == "P" and len(p) >= 5:
                self.phrases.append((p[1], p[2], p[3], p[4].replace("\\n", "\n")))
        self.loaded = True
        return True

    def catalog(self):
        """[[category, [[title, trigger, template], ...]], ...] for the Insert tool."""
        cats = []
        for cat, trig, title, tpl in self.phrases:
            for c in cats:
                if c[0] == cat:
                    c[1].append([title, trig, tpl])
                    break
            else:
                cats.append([cat, [[title, trig, tpl]]])
        return cats

    def complete(self, lines, cy, cx, limit=8):
        """-> [start_col, [[label, template], ...]]"""
        if not self.loaded or cy >= len(lines):
            return [0, []]
        line = lines[cy][:cx]
        if re.search(r"(?:^|\s)#", line):
            return [0, []]                                       # inside a comment
        # a picture row of a scene: no completion
        for k in range(cy - 1, max(-1, cy - 60), -1):
            t = lines[k].strip()
            if t == "end":
                break
            if _RE_SCENE.match(t):
                return [0, []]
        m = re.search(r"(\S*)$", line)
        pre = m.group(1)
        start = m.start(1)
        before = line[:start].strip()
        # ---- values after  key:   or  key=
        mh = re.match(r"^\s*([a-z]+)\s*:\s*(\S*)$", line)
        if mh and mh.group(1) in self.values:
            key, p = mh.group(1), mh.group(2)
            items = [["%s  %s" % (v, d) if d else v, v] for v, d in self.values[key] if v.lower().startswith(p.lower())]
            return [len(line) - len(p), items[:limit]]
        me = re.search(r"([a-z]+)=(\S*)$", line)
        if me and me.group(1) in self.values:
            key, p = me.group(1), me.group(2)
            items = [["%s=%s  %s" % (key, v, d) if d else "%s=%s" % (key, v), v] for v, d in self.values[key] if v.lower().startswith(p.lower())]
            return [len(line) - len(p), items[:limit]]
        if re.match(r"^\s*(?:lyrics?|title|artist|album|by|about)\s*:", line):
            return [0, []]
        # ---- scene and section names
        if pre.startswith("show:"):
            p = pre[5:]
            names = [mm.group(1) for t in lines for mm in [_RE_SCENE.match(t.strip())] if mm]
            return [start + 5, [[n, n] for n in names if n.lower().startswith(p.lower())][:limit]]
        if re.match(r"^\s*play\s+\S*$", line) and before == "play":
            p = pre
            names = [mm.group(1) for t in lines for mm in [_RE_SECTION.match(t.strip())] if mm]
            return [start, [[n, n] for n in names if n.lower().startswith(p.lower())][:limit]]
        if not pre:
            return [0, []]
        # ---- the length after a note:  E4:q
        mn = re.match(r"^([A-GR][#b]?\d?):([whqest.3+]*)$", pre)
        if mn:
            head, p = mn.group(1), mn.group(2)
            outs = []
            for v, d in self.values.get("length", []):
                if v.startswith(p) and (head + ":" + v) != pre:
                    outs.append(["%s:%s  %s" % (head, v, d), "%s:%s" % (head, v)])
            return [start, outs[:limit]]
        # ---- notes:  C#  ->  C#3 C#4 C#5 ...
        mn = re.match(r"^([A-G])([#b]?)(\d?)$", pre)
        if mn and mn.group(2) and not mn.group(3):
            letter, acc, dg = mn.group(1), mn.group(2), mn.group(3)
            outs = []
            for o in (4, 5, 3, 6, 2):
                if str(o).startswith(dg):
                    midi = (o + 1) * 12 + SEMITONE[letter] + (1 if acc == "#" else -1 if acc == "b" else 0)
                    outs.append(["%s%s%d  %d Hz" % (letter, acc, o, round(midi_freq(midi))), "%s%s%d" % (letter, acc, o)])
            return [start, outs[:limit]]
        low = pre.lower() if not pre[:1].isupper() else pre
        items = []
        first_in_line = before == ""
        if first_in_line:                                       # header keys, structure words and phrases
            for key, desc, tpl in self.keys:
                if key.startswith(pre):
                    items.append(["%s:  %s" % (key, desc), tpl or key + ": $0"])
            for cat, trig, title, tpl in self.phrases:
                if trig.startswith(pre.lower()) and len(pre) >= 2:
                    items.append(["%s  %s" % (trig, title), tpl])
        for word, desc, tpl in self.words:
            if word.startswith(low) and word != pre:
                items.append(["%s  %s" % (word, desc), tpl])
        return [start, items[:limit]]


def colour_lines(text):
    """Colour spans for every line: [[ [start, end, class], ...], ...]"""
    return parse(text).spans


# ============================================================================ a one-line "play this" helper
def snippet_song(notes, tempo=120):
    """compile_song for a bare string of notes (play("o4 q E D C"))."""
    return compile_song("tempo: %s\n%s\n" % (tempo, str(notes).replace("\n", " ")))
