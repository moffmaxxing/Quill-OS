"""
qscreen.py - fullscreen / window / maximized for the Quill OS console window (Windows).

How it works (tested with screenprobe.py on Windows 11):
  * Quill OS opens its own classic console window (conhost.exe).  That window is a real "ConsoleWindowClass" window, so
    SetConsoleDisplayMode can put it into the console's own FULLSCREEN mode (like Alt+Enter) and back.
  * A copy that runs inside Windows Terminal (or any other program) gets a hidden stand-in window, which can not be resized:
    there set_mode() says so and points to Windows Terminal's own F11.
  * After every change the screen buffer is made exactly as big as the window (a bigger buffer gives scrollbars / blank bands).
  * Borderless "fake" fullscreen was tried and dropped: a console window snaps to whole text cells and ignores the move.

set_mode("full" | "window" | "max" | "toggle" | "status") -> {"ok", "mode", "cols", "rows", "note"/"error"}
Never raises.
"""
import atexit
import os
import sys
import time

IS_WIN = os.name == "nt"
_entered = {"full": False}

if IS_WIN:
    import ctypes
    from ctypes import wintypes

    class COORD(ctypes.Structure):
        _fields_ = [("X", ctypes.c_short), ("Y", ctypes.c_short)]

    class SMALL_RECT(ctypes.Structure):
        _fields_ = [("Left", ctypes.c_short), ("Top", ctypes.c_short), ("Right", ctypes.c_short), ("Bottom", ctypes.c_short)]

    class CSBI(ctypes.Structure):
        _fields_ = [("dwSize", COORD), ("dwCursorPosition", COORD), ("wAttributes", ctypes.c_ushort),
                    ("srWindow", SMALL_RECT), ("dwMaximumWindowSize", COORD)]

    # PRIVATE copies of the Windows libraries: ctypes.windll.kernel32 is shared by every module, and quill_ui / qconsole set
    # their own argument types (with their own CSBI class) on the same functions, which broke these calls
    # ("expected LP_CSBI instance instead of pointer to CSBI").
    _k = ctypes.WinDLL("kernel32", use_last_error=True)
    _u = ctypes.WinDLL("user32", use_last_error=True)
    _k.GetConsoleWindow.restype = ctypes.c_void_p
    _k.GetStdHandle.restype = ctypes.c_void_p
    _k.GetStdHandle.argtypes = [wintypes.DWORD]
    _k.GetConsoleScreenBufferInfo.argtypes = [ctypes.c_void_p, ctypes.POINTER(CSBI)]
    _k.SetConsoleScreenBufferSize.argtypes = [ctypes.c_void_p, COORD]
    _k.SetConsoleWindowInfo.argtypes = [ctypes.c_void_p, wintypes.BOOL, ctypes.POINTER(SMALL_RECT)]
    _k.GetCurrentConsoleFont.argtypes = [ctypes.c_void_p, wintypes.BOOL, ctypes.c_void_p]
    _k.SetConsoleDisplayMode.argtypes = [ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(COORD)]
    _k.GetConsoleDisplayMode.argtypes = [ctypes.POINTER(wintypes.DWORD)]
    _u.GetClientRect.argtypes = [ctypes.c_void_p, ctypes.POINTER(wintypes.RECT)]
    _u.IsIconic.argtypes = [ctypes.c_void_p]
    _u.SetWindowLongW.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_long]
    _u.GetWindowLongW.argtypes = [ctypes.c_void_p, ctypes.c_int]
    _u.GetWindowLongW.restype = ctypes.c_long
    _u.SetWindowPos.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_uint]
    _u.IsWindowVisible.argtypes = [ctypes.c_void_p]
    _u.IsZoomed.argtypes = [ctypes.c_void_p]
    _u.GetClassNameW.argtypes = [ctypes.c_void_p, wintypes.LPWSTR, ctypes.c_int]
    _u.ShowWindow.argtypes = [ctypes.c_void_p, ctypes.c_int]


def _hwnd():
    return _k.GetConsoleWindow()


def _hout():
    return _k.GetStdHandle(-11)


def is_real_console():
    """True when this is a classic console window (the kind that can be resized / put into fullscreen)."""
    if not IS_WIN:
        return False
    try:
        h = _hwnd()
        if not h:
            return False
        cls = ctypes.create_unicode_buffer(256)
        _u.GetClassNameW(h, cls, 256)
        return cls.value == "ConsoleWindowClass" and bool(_u.IsWindowVisible(h))
    except Exception:
        return False


def display_mode():
    m = wintypes.DWORD(0)
    try:
        _k.GetConsoleDisplayMode(ctypes.byref(m))
    except Exception:
        return 0
    return m.value


def size():
    """(columns, rows) of the visible console window, or (0, 0)."""
    i = CSBI()
    if _k.GetConsoleScreenBufferInfo(_hout(), ctypes.byref(i)):
        w = i.srWindow
        return (w.Right - w.Left + 1, w.Bottom - w.Top + 1)
    return (0, 0)


_diag = []          # what the last fix_buffer() did (shown by  screen debug)


def _read():
    i = CSBI()
    if not _k.GetConsoleScreenBufferInfo(_hout(), ctypes.byref(i)):
        return None
    w = i.srWindow
    return {"cols": w.Right - w.Left + 1, "rows": w.Bottom - w.Top + 1, "left": w.Left, "top": w.Top,
            "bx": i.dwSize.X, "by": i.dwSize.Y, "maxc": i.dwMaximumWindowSize.X, "maxr": i.dwMaximumWindowSize.Y}


def _client_cells():
    """How many text cells the window's client area can really show: (columns, rows), or None."""
    try:
        h = _hwnd()
        if _u.IsIconic(h):
            return None
        rc = wintypes.RECT()
        _u.GetClientRect(h, ctypes.byref(rc))
        font = (ctypes.c_ulong * 2)()
        if not _k.GetCurrentConsoleFont(_hout(), False, ctypes.byref(font)):
            return None
        fw, fh = font[1] & 0xFFFF, (font[1] >> 16) & 0xFFFF
        if fw <= 0 or fh <= 0 or rc.right <= 0 or rc.bottom <= 0:
            return None
        return (max(20, rc.right // fw), max(5, rc.bottom // fh))
    except Exception:
        return None


def _scrollbar_bits():
    st = _u.GetWindowLongW(_hwnd(), -16) & 0xFFFFFFFF
    return bool(st & 0x200000), bool(st & 0x100000)


def _mode_con(cols, rows):
    """`mode con` sets the window AND the buffer to cols x rows in the right order.  Quill OS already uses it at start-up, where
    it never leaves scrollbars, so it is tried first (the direct calls below were refused by Windows with error 87)."""
    try:
        return os.system("mode con: cols=%d lines=%d >nul 2>&1" % (cols, rows)) == 0
    except Exception:
        return False


def _snap_window():
    """Trim the window frame to the text.  The cell size Windows reports is rounded (7 px when it is really about 7.5), so
    nothing is calculated: the frame is made smaller step by step (a binary search) for as long as the console still shows the
    same number of columns / rows.  The column and row counts never change."""
    try:
        h = _hwnd()
        if _u.IsZoomed(h) or _u.IsIconic(h) or display_mode() == 1:
            return "skipped (maximized or fullscreen)"
        r0 = _read()
        if not r0:
            return "skipped (console unreadable)"
        C, R = r0["cols"], r0["rows"]
        wr = wintypes.RECT()
        _u.GetWindowRect(h, ctypes.byref(wr))
        W0, H0 = wr.right - wr.left, wr.bottom - wr.top

        def shows(w, hh):
            _u.SetWindowPos(h, None, 0, 0, w, hh, 0x0002 | 0x0004 | 0x0010)       # NOMOVE | NOZORDER | NOACTIVATE
            time.sleep(0.08)
            r = _read()
            return bool(r) and r["cols"] >= C and r["rows"] >= R

        lo, hi = max(100, W0 // 2), W0                                            # width: smallest that still shows C columns
        while hi - lo > 1:
            mid = (lo + hi) // 2
            if shows(mid, H0):
                hi = mid
            else:
                lo = mid
        W = hi
        lo, hi = max(100, H0 // 2), H0                                            # height: the same for the rows
        while hi - lo > 1:
            mid = (lo + hi) // 2
            if shows(W, mid):
                hi = mid
            else:
                lo = mid
        shows(W, hi)
        return "frame %dx%d -> %dx%d px, keeping %dx%d cells" % (W0, H0, W, hi, C, R)
    except Exception as e:
        return "failed: %s" % e


def _strip_bars():
    v, h = _scrollbar_bits()
    if not (v or h):
        return ""
    st = _u.GetWindowLongW(_hwnd(), -16) & 0xFFFFFFFF
    new = st & ~0x300000
    if new >= 0x80000000:
        new -= 0x100000000                                     # the style is a signed 32-bit number
    _u.SetWindowLongW(_hwnd(), -16, new)
    _u.SetWindowPos(_hwnd(), None, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0004 | 0x0020)       # NOSIZE|NOMOVE|NOZORDER|FRAMECHANGED
    time.sleep(0.15)
    return "scrollbar bits were V=%s H=%s: removed -> V=%s H=%s" % ((v, h) + _scrollbar_bits())


def fix_buffer(tries=6, quick=False):
    """Make the buffer exactly the size of the window (never bigger, so there is nothing to scroll), remove the scrollbars, then
    trim the window frame to the text so no black band is left.  It never asks Windows for a bigger window (Windows refuses that
    with error 87 on some machines).  True when done."""
    del _diag[:]
    done = False
    for n in range(tries):
        r = _read()
        if r is None:
            _diag.append("could not read the console")
            return False
        _diag.append("try %d: window %dx%d at (%d,%d), buffer %dx%d" % (n + 1, r["cols"], r["rows"], r["left"], r["top"], r["bx"], r["by"]))
        if r["bx"] == r["cols"] and r["by"] == r["rows"] and r["left"] == 0 and r["top"] == 0:
            done = True
            break
        c, rw = min(r["cols"], r["bx"]), min(r["rows"], r["by"])
        rect = SMALL_RECT(0, 0, c - 1, rw - 1)
        a = bool(_k.SetConsoleWindowInfo(_hout(), True, ctypes.byref(rect)))      # the visible slice to the top-left corner
        b = bool(_k.SetConsoleScreenBufferSize(_hout(), COORD(c, rw)))            # buffer = the slice
        _diag.append("   window to top-left: %s, buffer cut to %dx%d: %s (last error %s)" % (a, c, rw, b, ctypes.get_last_error()))
        time.sleep(0.1)
    if not done:
        _diag.append("gave up: buffer and window still differ")
    msg = _strip_bars()
    if msg:
        _diag.append(msg)
    if display_mode() != 1:
        _diag.append("snap: " + _snap_window())
        r = _read()
        if r and not (r["bx"] == r["cols"] and r["by"] == r["rows"]):
            c, rw = r["cols"], r["rows"]                                           # the frame change moved the cells: match again
            rect = SMALL_RECT(0, 0, c - 1, rw - 1)
            _k.SetConsoleWindowInfo(_hout(), True, ctypes.byref(rect))
            _k.SetConsoleScreenBufferSize(_hout(), COORD(c, rw))
            _diag.append("matched again after the snap: %dx%d" % (c, rw))
        done = bool(r) and not _scrollbar_bits()[0] and not _scrollbar_bits()[1]
    return done


def debug_lines():
    """Facts about the console window, for  screen debug."""
    out = []
    try:
        r = _read()
        out.append("window %dx%d cells at (%d,%d); buffer %dx%d; largest possible window %dx%d" % (
            r["cols"], r["rows"], r["left"], r["top"], r["bx"], r["by"], r["maxc"], r["maxr"]) if r else "console size unknown")
        h = _hwnd()
        out.append("real console window: %s   display mode: %s   zoomed: %s" % (is_real_console(), display_mode(), bool(_u.IsZoomed(h))))
        _u.GetWindowLongW.argtypes = [ctypes.c_void_p, ctypes.c_int]
        _u.GetWindowLongW.restype = ctypes.c_long
        st = _u.GetWindowLongW(h, -16) & 0xFFFFFFFF
        out.append("window style bits: vertical scrollbar %s, horizontal scrollbar %s" % (bool(st & 0x200000), bool(st & 0x100000)))
        rc = wintypes.RECT()
        _u.GetWindowRect.argtypes = [ctypes.c_void_p, ctypes.POINTER(wintypes.RECT)]
        _u.GetWindowRect(h, ctypes.byref(rc))
        out.append("window rectangle (pixels): %d,%d to %d,%d" % (rc.left, rc.top, rc.right, rc.bottom))
        _u.GetClientRect.argtypes = [ctypes.c_void_p, ctypes.POINTER(wintypes.RECT)]
        _u.GetClientRect(h, ctypes.byref(rc))
        out.append("client area (pixels): %d x %d" % (rc.right - rc.left, rc.bottom - rc.top))
        font = (ctypes.c_ulong * 2)()
        if _k.GetCurrentConsoleFont(_hout(), False, ctypes.byref(font)):
            out.append("text cell (pixels): %d x %d" % (font[1] & 0xFFFF, (font[1] >> 16) & 0xFFFF))
    except Exception as e:
        out.append("debug failed: %s: %s" % (type(e).__name__, e))
    out.append("last buffer fix:")
    out.extend("  " + d for d in _diag)
    return out


def current():
    """'full' | 'max' | 'window'"""
    if display_mode() == 1:
        return "full"
    try:
        if _u.IsZoomed(_hwnd()):
            return "max"
    except Exception:
        pass
    return "window"


def _wait_size_settled(limit=1.5):
    last, stable, end = size(), 0, time.time() + limit
    while time.time() < end and stable < 3:
        time.sleep(0.1)
        now = size()
        stable = stable + 1 if now == last else 0
        last = now


def _set_display(mode):
    c = COORD(0, 0)
    _k.SetConsoleDisplayMode(_hout(), mode, ctypes.byref(c))
    end = time.time() + 1.5
    while time.time() < end:
        if display_mode() == mode:
            break
        time.sleep(0.05)
    _wait_size_settled()
    return display_mode() == mode


def _restore_windowed():
    try:
        if display_mode() == 1:
            _set_display(2)
    except Exception:
        pass


def _set_mode(mode="status"):
    mode = str(mode or "status").lower()
    names = {"fullscreen": "full", "f": "full", "full": "full", "window": "window", "windowed": "window", "w": "window",
             "max": "max", "maximize": "max", "maximized": "max", "toggle": "toggle", "status": "status", "": "status", "debug": "debug", "fit": "fit"}
    if mode not in names:
        return {"ok": False, "error": "Unknown mode '%s'. Use: full, window, max, toggle, status." % mode}
    mode = names[mode]
    if not IS_WIN:
        return {"ok": False, "mode": "window", "error": "Fullscreen only works in the Windows version (use your terminal's own fullscreen key)."}
    try:
        if not is_real_console():
            return {"ok": False, "mode": "window", "cols": size()[0], "rows": size()[1],
                    "error": "This window belongs to Windows Terminal (or another program), which Quill OS can not resize. "
                             "Press F11 in Windows Terminal for its own fullscreen, or start Quill OS with QuillOS.exe / "
                             "launch.bat so it opens its own window."}
        if mode == "fit":
            mode = current() if current() != "full" else "full"
            cur2 = current()
            fixed = fix_buffer()
            r = _result(cur2, "Window re-fitted." if fixed else "Could not fully fit the window: run  screen debug  and send me the lines.")
            if not fixed:
                r["debug"] = debug_lines()
            return r
        if mode == "debug":
            fix_buffer()
            return {"ok": True, "mode": current(), "cols": size()[0], "rows": size()[1], "note": "", "debug": debug_lines()}
        cur = current()
        if mode == "status":
            return _result(cur, "")
        if mode == "toggle":
            mode = "window" if cur == "full" else "full"
        if mode == cur:                                            # same mode again = tidy the window (re-fit text and buffer)
            fixed = fix_buffer()
            r = _result(cur, "Already in that mode - the window was re-fitted." if fixed else
                        "Already in that mode. Windows still shows scrollbars: run  screen debug  and send me the lines.")
            if not fixed:
                r["debug"] = debug_lines()
            return r
        note = ""
        if mode == "full":
            if cur == "max":
                _u.ShowWindow(_hwnd(), 9)                          # un-maximize first, so Window brings back the normal size
                time.sleep(0.2)
            if _set_display(1):
                _entered["full"] = True
                atexit.register(_restore_windowed)
            else:
                _u.ShowWindow(_hwnd(), 3)
                _wait_size_settled()
                note = "Real fullscreen was refused by this computer, so the window was maximized instead."
        elif mode == "window":
            if cur == "full":
                _set_display(2)
            if _u.IsZoomed(_hwnd()):
                _u.ShowWindow(_hwnd(), 9)
                _wait_size_settled()
        elif mode == "max":
            if cur == "full":
                _set_display(2)
            _u.ShowWindow(_hwnd(), 3)
            _wait_size_settled()
        fixed = fix_buffer()
        try:
            import quill_ui
            quill_ui.invalidate()                                  # repaint everything at the new size
        except Exception:
            pass
        r = _result(current(), note)
        if not fixed:
            r["note"] = (note + " " if note else "") + "The window edges may show scrollbars: run  screen debug  and send me the lines."
            r["debug"] = debug_lines()
        return r
    except Exception as e:
        try:
            import qout
            qout.log_exception("screen mode", e)
        except Exception:
            pass
        return {"ok": False, "error": "Could not change the screen mode: %s: %s" % (type(e).__name__, e)}


def _repaint():
    """The console may have been cleared or resized under the screen painter: re-read its size, clear, and draw everything again."""
    try:
        import quill_ui
        quill_ui._state["size"] = quill_ui._size()
        sys.stdout.write("\033[0m\033[2J\033[H")
        sys.stdout.flush()
        quill_ui._ensure()
        quill_ui.invalidate()
    except Exception:
        pass


def set_mode(mode="status"):
    r = _set_mode(mode)
    if IS_WIN and str(mode or "status").lower() not in ("status", ""):
        _repaint()
        r["cols"], r["rows"] = size()
    return r


def _result(mode, note):
    cols, rows = size()
    return {"ok": True, "mode": mode, "cols": cols, "rows": rows, "note": note, "debug": []}
