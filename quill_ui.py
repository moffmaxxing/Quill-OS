"""
quill_ui - console UI primitives for Quill programs.

Gives Quill (via builtins named ui_*) the ability to draw coloured text and
rectangles anywhere on the console and to receive MOUSE CLICKS / TOUCH TAPS,
so programs can have real on-screen buttons and need no keyboard.

  Windows : console API through ctypes (mouse records) + VT escape codes (Windows 10+)
  Linux/macOS : ANSI escape codes + SGR mouse reporting + termios

Quill-side API
  ui_begin(min_cols, min_rows)   enter UI mode, returns [cols, rows]
  ui_end()                       restore the console
  ui_size()                      [cols, rows]
  ui_text(x, y, text, fg, bg)    colours are "#rrggbb" strings (or nil)
  ui_rect(x, y, w, h, bg)        filled rectangle
  ui_flush()                     show everything drawn since the last flush
  ui_wait(timeout_ms)            next event or nil on timeout:
                                   {"type": "click",  "x": 3, "y": 5}
                                   {"type": "key",    "key": "7"}   ("enter", "esc", ...)
                                   {"type": "wheel",  "delta": 1}    (1 = scroll down, -1 = up)
                                   {"type": "hwheel", "delta": 1}    (sideways wheel: 1 = right, -1 = left)
                                   {"type": "drag", "x": 5, "y": 3}  /  {"type": "release", "x": 5, "y": 3}   (left button held while moving / let go)
                                   {"type": "resize", "cols": 80, "rows": 30}
  ui_title(text)                 set the console window title
  ui_window(title, icon)         Windows: open this program in its OWN window (classic console host),
                                 set its title and taskbar icon (icon = .ico file name, looked up in the
                                 program's folder and its assets/ folder).  Returns true when a new
                                 window was opened - the caller should then simply quit.  Returns
                                 false when already in the right window (or on other systems).
"""
import atexit
import os
import re
import subprocess
import sys
import time

IS_WIN = os.name == "nt"


class UIError(Exception):
    pass


_active = False
_buf = []
_pending = []
_saved = {}
_state = {"size": None, "left": False, "decoder": None, "partial": ""}
_w = {}          # Windows handles / structures


# ----------------------------------------------------------------------------
# helpers
# ----------------------------------------------------------------------------

def _size():
    try:
        s = os.get_terminal_size(sys.stdout.fileno())
        return (s.columns, s.lines)
    except OSError:
        import shutil
        s = shutil.get_terminal_size((80, 24))
        return (s.columns, s.lines)


def _rgb(c):
    if c is None:
        return None
    if isinstance(c, str) and re.fullmatch(r"#[0-9a-fA-F]{6}", c):
        return (int(c[1:3], 16), int(c[3:5], 16), int(c[5:7], 16))
    if isinstance(c, list) and len(c) == 3:
        return tuple(max(0, min(255, int(v))) for v in c)
    raise UIError(f"bad colour {c!r} (use \"#rrggbb\")")


def _sgr(fg, bg):
    parts = []
    if fg:
        parts.append("38;2;%d;%d;%d" % fg)
    if bg:
        parts.append("48;2;%d;%d;%d" % bg)
    return "\033[" + ";".join(parts) + "m" if parts else ""


def _require():
    if not _active:
        raise UIError("call ui_begin() first")


# ----------------------------------------------------------------------------
# drawing
# ----------------------------------------------------------------------------

# Double buffering: draw calls only change `_next`; flush() sends just the cells that differ from what is
# already on screen (`_shown`). That removes the flicker of repainting the whole window every frame.
_BLANK = (" ", None, None)
_next = []
_shown = []


def _fresh(cols, rows, fill):
    return [[fill] * cols for _ in range(rows)]


def _ensure():
    global _next, _shown
    cols, rows = _state["size"]
    if len(_next) != rows or (rows and len(_next[0]) != cols):
        _next = _fresh(cols, rows, _BLANK)
        _shown = _fresh(cols, rows, None)          # None = unknown: repaint everything


def invalidate():
    """Forget what is on screen (after the console was cleared or resized)."""
    global _shown
    cols, rows = _state["size"]
    _shown = _fresh(cols, rows, None)


CHAR_MAP = None


def text(x, y, s, fg=None, bg=None):
    _require()
    _ensure()
    x, y, s = int(x), int(y), str(s)
    if CHAR_MAP is not None:
        s = s.translate(CHAR_MAP)                    # characters this computer cannot show -> plain look-alikes
    cols, rows = _state["size"]
    if y < 0 or y >= rows or x >= cols:
        return None
    if x < 0:
        s, x = s[-x:], 0
    s = s[: max(0, cols - x)]
    if s:
        f, b = _rgb(fg), _rgb(bg)
        row = _next[y]
        for i, ch in enumerate(s):
            if ch in "\r\n\t\0":
                ch = " "
            row[x + i] = (ch, f, b)
    return None


def rect(x, y, w, h, bg=None):
    _require()
    _ensure()
    x, y, w, h = int(x), int(y), int(w), int(h)
    cols, rows = _state["size"]
    if x < 0:
        w, x = w + x, 0
    w = min(w, cols - x)
    if w <= 0:
        return None
    cell = (" ", None, _rgb(bg))
    for row in range(max(0, y), min(rows, y + h)):
        _next[row][x:x + w] = [cell] * w
    return None


def paint(items):
    """Paint text straight onto the screen, right now, without touching the drawing buffer.
    items = [(x, y, text, fg, bg), ...].  The covered cells are marked unknown, so the next normal flush
    repaints them (whatever was painted here vanishes by itself)."""
    if not _active:
        return None
    _ensure()
    cols, rows = _state["size"]
    out = []
    for x, y, s, fg, bg in items:
        x, y, s = int(x), int(y), str(s)
        if CHAR_MAP is not None:
            s = s.translate(CHAR_MAP)
        if y < 0 or y >= rows or x < 0 or x >= cols:
            continue
        s = s[: cols - x]
        for i in range(len(s)):
            _shown[y][x + i] = None
        out.append(f"\033[{y + 1};{x + 1}H{_sgr(_rgb(fg), _rgb(bg))}{s}\033[0m")
    if out:
        sys.stdout.write("".join(out))
        sys.stdout.flush()
    return None


def overlay(x, y, s, fg=None, bg=None):
    return paint([(x, y, s, fg, bg)])


def poll_keys():
    """Non-blocking: the keys typed since the last call (other events are dropped).  Used by the busy box, which
    runs while an app is stuck and so can not wait for events the normal way."""
    if not _active:
        return []
    ev = list(_pending)
    _pending.clear()
    for _ in range(32):
        more = _win_read(0) if IS_WIN else _posix_read(0)
        if not more:
            break
        ev.extend(more)
    return [e.get("key") for e in ev if e.get("type") == "key"]


def flush():
    if _active:
        _ensure()
        out = []
        for y, (new, old) in enumerate(zip(_next, _shown)):
            x, n = 0, len(new)
            while x < n:
                if new[x] == old[x]:
                    x += 1
                    continue
                attrs = new[x][1:]
                j = x
                chars = []
                while j < n and new[j][1:] == attrs and new[j] != old[j]:
                    chars.append(new[j][0])
                    j += 1
                out.append(f"\033[{y + 1};{x + 1}H{_sgr(attrs[0], attrs[1])}{''.join(chars)}\033[0m")
                x = j
            _shown[y] = list(new)
        if out:
            sys.stdout.write("".join(out))
    if _buf:
        sys.stdout.write("".join(_buf))
        _buf.clear()
    sys.stdout.flush()
    return None


def size():
    return list(_size())


def title(t):
    t = str(t)
    if IS_WIN:
        try:
            import ctypes
            ctypes.windll.kernel32.SetConsoleTitleW(t)
            return None
        except Exception:
            pass
    sys.stdout.write(f"\033]0;{t}\a")
    sys.stdout.flush()
    return None


# ----------------------------------------------------------------------------
# lifecycle
# ----------------------------------------------------------------------------

def begin(min_cols=0, min_rows=0):
    global _active
    if _active:
        return list(_size())
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        raise UIError("this program needs an interactive console (it can't run with redirected input/output)")
    if IS_WIN:
        _win_begin(int(min_cols), int(min_rows))
    else:
        _posix_begin()
    _active = True
    _pending.clear()
    _state["size"] = _size()
    _state["left"] = False
    global _next
    _next = []
    esc = "\033[?1049h\033[?25l\033[?7l\033[2J"
    if not IS_WIN:
        esc += "\033[?1002h\033[?1006h"
    sys.stdout.write(esc)
    sys.stdout.flush()
    atexit.register(end)
    return list(_state["size"])


def end():
    global _active
    if not _active:
        return None
    _active = False
    _buf.clear()
    esc = "\033[0m\033[?7h\033[?25h"
    if not IS_WIN:
        esc += "\033[?1006l\033[?1002l"
    esc += "\033[?1049l"
    try:
        sys.stdout.write(esc)
        sys.stdout.flush()
    except Exception:
        pass
    try:
        if IS_WIN:
            _win_end()
        else:
            _posix_end()
    except Exception:
        pass
    return None


# ----------------------------------------------------------------------------
# events
# ----------------------------------------------------------------------------

HOOK = None


def wait(timeout_ms=None):
    _require()
    flush()
    deadline = None if timeout_ms is None else time.time() + float(timeout_ms) / 1000.0
    while True:
        if HOOK is not None:
            HOOK()                                   # may raise to stop the program (used by quillos for its safety stop)
        if _pending:
            return _pending.pop(0)
        sz = _size()
        if sz != _state["size"]:
            sz = _size()
            _state["size"] = sz
            sys.stdout.write("\033[2J")
            _ensure()
            invalidate()
            return {"type": "resize", "cols": sz[0], "rows": sz[1]}
        slice_s = 0.1
        if deadline is not None:
            remaining = deadline - time.time()
            if remaining <= 0:
                return None
            slice_s = min(slice_s, remaining)
        _pending.extend(_win_read(slice_s) if IS_WIN else _posix_read(slice_s))


# ---- POSIX -------------------------------------------------------------------

def _posix_begin():
    import termios
    import codecs
    fd = sys.stdin.fileno()
    _saved["attrs"] = termios.tcgetattr(fd)
    attrs = termios.tcgetattr(fd)
    attrs[0] &= ~(termios.IXON | termios.ICRNL)
    attrs[3] &= ~(termios.ECHO | termios.ICANON | termios.ISIG | termios.IEXTEN)
    attrs[6][termios.VMIN] = 1
    attrs[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSADRAIN, attrs)
    _state["decoder"] = codecs.getincrementaldecoder("utf-8")("ignore")
    _state["partial"] = ""


def _posix_end():
    import termios
    if "attrs" in _saved:
        termios.tcsetattr(sys.stdin.fileno(), termios.TCSADRAIN, _saved.pop("attrs"))


_SGR_MOUSE = re.compile(r"\x1b\[<(\d+);(\d+);(\d+)([Mm])")
_CSI = re.compile(r"\x1b\[([0-9;]*)([A-Za-z~])")
_TILDE_KEYS = {"3": "delete", "5": "pageup", "6": "pagedown", "1": "home", "7": "home", "4": "end", "8": "end",
               "15": "f5", "17": "f6", "18": "f7", "19": "f8", "20": "f9", "21": "f10", "23": "f11", "24": "f12"}
_SS3_KEYS = {"P": "f1", "Q": "f2", "R": "f3", "S": "f4"}
_CSI_KEYS = {"A": "up", "B": "down", "C": "right", "D": "left", "H": "home", "F": "end", "Z": "shift-tab"}


def _posix_read(timeout):
    import select
    fd = sys.stdin.fileno()
    ready, _, _ = select.select([fd], [], [], timeout)
    if not ready:
        return []
    data = os.read(fd, 4096)
    if not data:
        raise UIError("console input closed")
    s = _state["partial"] + _state["decoder"].decode(data)
    _state["partial"] = ""
    events, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\x1b":
            m = _SGR_MOUSE.match(s, i)
            if m:
                b, x, y, kind = int(m[1]), int(m[2]), int(m[3]), m[4]
                if kind == "M" and (b & 3) == 0 and not (b & 96):     # left press, not motion/wheel
                    events.append({"type": "click", "x": x - 1, "y": y - 1})
                elif kind == "M" and (b & 32) and (b & 3) == 0 and not (b & 64):             # moved with the left button held
                    events.append({"type": "drag", "x": x - 1, "y": y - 1})
                elif kind == "m" and (b & 3) == 0 and not (b & 64):                          # left button let go
                    events.append({"type": "release", "x": x - 1, "y": y - 1})
                elif kind == "M" and (b & 64) and not (b & 32) and (b & 3) in (0, 1):
                    events.append({"type": "wheel", "delta": -1 if (b & 3) == 0 else 1,
                                   "x": x - 1, "y": y - 1})
                elif kind == "M" and (b & 64) and not (b & 32) and (b & 3) in (2, 3):      # sideways wheel / touchpad swipe
                    events.append({"type": "hwheel", "delta": -1 if (b & 3) == 2 else 1,
                                   "x": x - 1, "y": y - 1})
                i = m.end()
                continue
            if s.startswith("\x1bO", i) and len(s) - i >= 3 and s[i + 2] in _SS3_KEYS:
                events.append({"type": "key", "key": _SS3_KEYS[s[i + 2]]})
                i += 3
                continue
            m = _CSI.match(s, i)
            if m:
                if m[2] == "~" and m[1] in _TILDE_KEYS:
                    events.append({"type": "key", "key": _TILDE_KEYS[m[1]]})
                elif m[2] in ("C", "D") and m[1] in ("1;5", "1;6"):                 # Ctrl + Left / Right
                    events.append({"type": "key", "key": "ctrl-right" if m[2] == "C" else "ctrl-left"})
                elif m[2] in _CSI_KEYS:
                    events.append({"type": "key", "key": _CSI_KEYS[m[2]]})
                i = m.end()
                continue
            if s.startswith("\x1b[", i) and len(s) - i < 20:
                _state["partial"] = s[i:]           # incomplete sequence: wait for the rest
                break
            if i + 1 < len(s) and s[i + 1].isalpha() and s[i + 1].isascii():     # Esc + letter = Alt + letter
                events.append({"type": "key", "key": "alt-" + s[i + 1].lower()})
                i += 2
                continue
            events.append({"type": "key", "key": "esc"})
            i += 1
            continue
        key = {"\r": "enter", "\n": "enter", "\x7f": "backspace", "\x08": "backspace",
               "\t": "tab"}.get(c, c)
        if key == c and 0 < ord(c) < 27:                       # Ctrl+A .. Ctrl+Z
            key = "ctrl-" + chr(ord(c) + 96)
        elif key == c and ord(c) < 32:
            i += 1
            continue
        events.append({"type": "key", "key": key})
        i += 1
    return events


# ---- Windows -----------------------------------------------------------------

def _win_init():
    if _w:
        return
    import ctypes
    from ctypes import wintypes

    class COORD(ctypes.Structure):
        _fields_ = [("X", ctypes.c_short), ("Y", ctypes.c_short)]

    class SMALL_RECT(ctypes.Structure):
        _fields_ = [("Left", ctypes.c_short), ("Top", ctypes.c_short),
                    ("Right", ctypes.c_short), ("Bottom", ctypes.c_short)]

    class CSBI(ctypes.Structure):
        _fields_ = [("dwSize", COORD), ("dwCursorPosition", COORD), ("wAttributes", wintypes.WORD),
                    ("srWindow", SMALL_RECT), ("dwMaximumWindowSize", COORD)]

    class KEY_EVENT_RECORD(ctypes.Structure):
        _fields_ = [("bKeyDown", wintypes.BOOL), ("wRepeatCount", wintypes.WORD),
                    ("wVirtualKeyCode", wintypes.WORD), ("wVirtualScanCode", wintypes.WORD),
                    ("uChar", ctypes.c_wchar), ("dwControlKeyState", wintypes.DWORD)]

    class MOUSE_EVENT_RECORD(ctypes.Structure):
        _fields_ = [("dwMousePosition", COORD), ("dwButtonState", wintypes.DWORD),
                    ("dwControlKeyState", wintypes.DWORD), ("dwEventFlags", wintypes.DWORD)]

    class WINDOW_BUFFER_SIZE_RECORD(ctypes.Structure):
        _fields_ = [("dwSize", COORD)]

    class EVENT(ctypes.Union):
        _fields_ = [("KeyEvent", KEY_EVENT_RECORD), ("MouseEvent", MOUSE_EVENT_RECORD),
                    ("WindowBufferSizeEvent", WINDOW_BUFFER_SIZE_RECORD)]

    class INPUT_RECORD(ctypes.Structure):
        _fields_ = [("EventType", wintypes.WORD), ("Event", EVENT)]

    k = ctypes.windll.kernel32
    k.GetStdHandle.restype = wintypes.HANDLE
    k.GetStdHandle.argtypes = [wintypes.DWORD]
    k.GetConsoleMode.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
    k.SetConsoleMode.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    k.ReadConsoleInputW.argtypes = [wintypes.HANDLE, ctypes.POINTER(INPUT_RECORD),
                                    wintypes.DWORD, ctypes.POINTER(wintypes.DWORD)]
    k.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    k.WaitForSingleObject.restype = wintypes.DWORD
    k.GetConsoleScreenBufferInfo.argtypes = [wintypes.HANDLE, ctypes.POINTER(CSBI)]
    k.FlushConsoleInputBuffer.argtypes = [wintypes.HANDLE]
    _w.update(ctypes=ctypes, wintypes=wintypes, k=k, INPUT_RECORD=INPUT_RECORD, CSBI=CSBI,
              hin=k.GetStdHandle(-10), hout=k.GetStdHandle(-11))


def _win_begin(min_cols, min_rows):
    _win_init()
    ct, wt, k = _w["ctypes"], _w["wintypes"], _w["k"]
    m = wt.DWORD()
    k.GetConsoleMode(_w["hin"], ct.byref(m))
    _saved["in"] = m.value
    k.GetConsoleMode(_w["hout"], ct.byref(m))
    _saved["out"] = m.value
    cols, rows = _size()
    if cols < min_cols or rows < min_rows:      # works in the classic console; Windows Terminal ignores it
        os.system(f"mode con: cols={max(cols, min_cols)} lines={max(rows, min_rows)} >nul 2>&1")
    # output: keep processed output + enable ANSI/VT escape codes
    k.SetConsoleMode(_w["hout"], _saved["out"] | 0x0001 | 0x0004)
    # input: mouse + window events only (no line input, echo, quick-edit or Ctrl+C processing)
    k.SetConsoleMode(_w["hin"], 0x0080 | 0x0010 | 0x0008)
    k.FlushConsoleInputBuffer(_w["hin"])


def _win_end():
    if _w and "in" in _saved:
        k = _w["k"]
        k.SetConsoleMode(_w["hin"], _saved.pop("in"))
        k.SetConsoleMode(_w["hout"], _saved.pop("out"))


_WIN_VK_KEYS = {**{0x70 + i: "f%d" % (i + 1) for i in range(12)},
                0x25: "left", 0x26: "up", 0x27: "right", 0x28: "down",
                0x21: "pageup", 0x22: "pagedown", 0x23: "end", 0x24: "home"}


def _win_key(vk, ch, down, mods):
    """One Windows key record -> a list of Quill key events.  Shift+Tab gives "shift-tab".  Pressing Shift and Ctrl
    together and letting go (without another key) gives one "ctrl-shift" event.  (Kept apart so it can be tested.)"""
    shift, ctrl = bool(mods & 0x10), bool(mods & 0x0C)
    if vk in (0x10, 0x11):                                   # Shift or Ctrl on its own
        if down:
            if shift and ctrl:
                _state["chord"] = True                       # both are down: a Shift+Ctrl tap is under way
        elif _state.get("chord"):
            _state["chord"] = False
            return [{"type": "key", "key": "ctrl-shift"}]
        return []
    if down:
        _state["chord"] = False                              # any other key means it was a different shortcut
    else:
        return []
    if (mods & 0x03) and not ctrl and 0x41 <= vk <= 0x5A:    # Alt + a letter -> "alt-q" (AltGr counts as Ctrl+Alt, so it is left out)
        return [{"type": "key", "key": "alt-" + chr(vk + 32)}]
    if vk == 0x09 and shift and not ctrl:
        return [{"type": "key", "key": "shift-tab"}]
    if vk == 0x2E:
        return [{"type": "key", "key": "delete"}]
    if vk in (0x25, 0x27) and ctrl and not (mods & 0x03):                 # Ctrl + Left / Right
        return [{"type": "key", "key": "ctrl-left" if vk == 0x25 else "ctrl-right"}]
    if vk in _WIN_VK_KEYS:
        return [{"type": "key", "key": _WIN_VK_KEYS[vk]}]
    if ch and ch != "\0":
        key = {"\r": "enter", "\x08": "backspace", "\x1b": "esc", "\t": "tab"}.get(ch, ch)
        if key == ch and 0 < ord(ch) < 27:                 # Ctrl+A .. Ctrl+Z
            key = "ctrl-" + chr(ord(ch) + 96)
        elif key == ch and ord(ch) < 32:
            return []
        return [{"type": "key", "key": key}]
    return []


def _win_read(timeout):
    ct, wt, k = _w["ctypes"], _w["wintypes"], _w["k"]
    if k.WaitForSingleObject(_w["hin"], int(timeout * 1000)) != 0:
        return []
    rec, n = _w["INPUT_RECORD"](), wt.DWORD()
    if not k.ReadConsoleInputW(_w["hin"], ct.byref(rec), 1, ct.byref(n)) or n.value == 0:
        return []
    if rec.EventType == 1:                                   # KEY_EVENT
        ke = rec.Event.KeyEvent
        return _win_key(ke.wVirtualKeyCode, ke.uChar, bool(ke.bKeyDown), ke.dwControlKeyState)
    elif rec.EventType == 2:                                 # MOUSE_EVENT
        me = rec.Event.MouseEvent
        if me.dwEventFlags & 0x0008:                         # MOUSE_HWHEELED (sideways wheel / touchpad swipe)
            delta = ct.c_short((me.dwButtonState >> 16) & 0xFFFF).value
            if delta:
                return [{"type": "hwheel", "delta": 1 if delta > 0 else -1,
                         "x": me.dwMousePosition.X, "y": me.dwMousePosition.Y}]
            return []
        if me.dwEventFlags & 0x0004:                         # MOUSE_WHEELED
            delta = ct.c_short((me.dwButtonState >> 16) & 0xFFFF).value
            if delta:
                return [{"type": "wheel", "delta": -1 if delta > 0 else 1,
                         "x": me.dwMousePosition.X, "y": me.dwMousePosition.Y}]
            return []
        left = bool(me.dwButtonState & 0x0001)
        was, _state["left"] = _state["left"], left
        if left and was and (me.dwEventFlags & 0x0001):                    # moved with the left button held
            return [{"type": "drag", "x": me.dwMousePosition.X, "y": me.dwMousePosition.Y}]
        if was and not left:                                               # left button let go
            return [{"type": "release", "x": me.dwMousePosition.X, "y": me.dwMousePosition.Y}]
        if left and not was and me.dwEventFlags in (0, 2):
            info = _w["CSBI"]()
            k.GetConsoleScreenBufferInfo(_w["hout"], ct.byref(info))
            return [{"type": "click",
                     "x": me.dwMousePosition.X - info.srWindow.Left,
                     "y": me.dwMousePosition.Y - info.srWindow.Top}]
    return []                                                # resize is detected by polling _size()


def own_console():
    """True on Windows when this process owns its console window (double-click / drag-and-drop)."""
    if not IS_WIN:
        return False
    try:
        import ctypes
        pids = (ctypes.c_uint * 4)()
        return ctypes.windll.kernel32.GetConsoleProcessList(pids, 4) <= 2
    except Exception:
        return False


# ----------------------------------------------------------------------------
# own window + taskbar icon (Windows)
# ----------------------------------------------------------------------------

RELAUNCH = None       # command list that starts this same program again (set by the launcher)
SEARCH_DIRS = []      # folders searched for icon files


def find_asset(name):
    name = str(name or "")
    if not name:
        return None
    if os.path.isabs(name):
        return name if os.path.isfile(name) else None
    dirs = list(SEARCH_DIRS)
    if getattr(sys, "_MEIPASS", None):
        dirs.append(sys._MEIPASS)
    dirs.append(os.getcwd())
    for d in dirs:
        for sub in ("", "assets"):
            cand = os.path.join(d, sub, name)
            if os.path.isfile(cand):
                return cand
    return None


def _set_icon(path):
    """Put the icon on this console window and its taskbar button (WM_SETICON)."""
    try:
        import ctypes
        u, k = ctypes.windll.user32, ctypes.windll.kernel32
        k.GetConsoleWindow.restype = ctypes.c_void_p
        hwnd = k.GetConsoleWindow()
        if not hwnd:
            return False
        u.LoadImageW.restype = ctypes.c_void_p
        u.LoadImageW.argtypes = [ctypes.c_void_p, ctypes.c_wchar_p, ctypes.c_uint, ctypes.c_int,
                                 ctypes.c_int, ctypes.c_uint]
        u.SendMessageW.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_void_p, ctypes.c_void_p]
        big = u.LoadImageW(None, path, 1, 32, 32, 0x10)       # IMAGE_ICON, LR_LOADFROMFILE
        small = u.LoadImageW(None, path, 1, 16, 16, 0x10)
        if big:
            u.SendMessageW(hwnd, 0x0080, 1, big)               # WM_SETICON / ICON_BIG   (taskbar, Alt+Tab)
        if small:
            u.SendMessageW(hwnd, 0x0080, 0, small)             # WM_SETICON / ICON_SMALL (title bar)
        return bool(big or small)
    except Exception:
        return False


def window(name="", icon=""):
    """See the module docstring. Never raises."""
    name = str(name or "")
    if not IS_WIN:
        if name:
            title(name)
        return False
    try:
        if (RELAUNCH and os.environ.get("QUILL_OWN_WINDOW") != "1"
                and os.environ.get("QUILL_NO_RELAUNCH") != "1"):
            env = dict(os.environ, QUILL_OWN_WINDOW="1", PYINSTALLER_RESET_ENVIRONMENT="1")
            try:
                subprocess.Popen(["conhost.exe"] + list(RELAUNCH), env=env, close_fds=True,
                                 creationflags=0x00000008 | 0x00000200)      # DETACHED_PROCESS | NEW_PROCESS_GROUP
            except OSError:
                pass                                                          # fall back to this window
            else:
                if own_console() and not os.environ.get("WT_SESSION"):
                    try:                                                      # hide the launcher's own window
                        import ctypes
                        ctypes.windll.kernel32.GetConsoleWindow.restype = ctypes.c_void_p
                        ctypes.windll.user32.ShowWindow.argtypes = [ctypes.c_void_p, ctypes.c_int]
                        ctypes.windll.user32.ShowWindow(ctypes.windll.kernel32.GetConsoleWindow(), 0)
                    except Exception:
                        pass
                return True
        if name:
            title(name)
        try:
            import ctypes
            ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("Quill." + (name or "Program").replace(" ", ""))
        except Exception:
            pass
        path = find_asset(icon)
        if path:
            _set_icon(path)
    except Exception:
        pass
    return False


# ----------------------------------------------------------------------------
# registration with the Quill interpreter
# ----------------------------------------------------------------------------

def builtins(QuillError):
    def wrap(fn):
        def inner(*a):
            try:
                return fn(*a)
            except UIError as e:
                raise QuillError(str(e))
        return inner
    return {
        "ui_begin": wrap(begin), "ui_end": end, "ui_size": wrap(size),
        "ui_text": wrap(text), "ui_rect": wrap(rect), "ui_flush": flush,
        "ui_wait": wrap(wait), "ui_title": title, "ui_window": window,
    }
