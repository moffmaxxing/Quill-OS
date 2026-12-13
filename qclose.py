"""What happens when Quill OS's window is closed with the X button (Windows).

Windows does not let a program refuse that click: once the window is closed the program ends.  What this module does is
the way round it is to grey out the X button (so the window cannot be closed behind Quill OS's back) and watch for a
click on it.  A click shows a Yes / No box: system data could be lost, close from inside with the built-in commands
(shutdown in the Terminal, or the Power menu) after saving and closing every application.  Only Yes closes Quill OS
(the disk is saved and the system shuts down normally); No carries on.  Closing the window some other way (taskbar
menu, Task Manager) cannot be refused by any program, so there the disk is saved and a warning shown.
Nothing here runs outside Windows, and nothing here can raise.
"""
import sys
import threading
import time

TITLE = "Quill OS"
WARNING = (
    "Closing the Quill OS window this way is not safe.\n\n"
    "System data could be lost.\n\n"
    "Next time, save your work, close all applications, and shut the system down with the built-in commands "
    "(type  shutdown  in the Terminal, or use the Power menu) before closing this window."
)

_handler = None            # kept so it is not garbage collected
_state = {"get": None}
EXIT = threading.Event()   # set when the user confirmed: the main loop then shuts the system down in the normal way

CONFIRM = (
    "Closing Quill OS by clicking X is not safe.\n\n"
    "System data could be lost.\n\n"
    "Please save your work, close all applications, and shut the system down with the built-in commands "
    "(type  shutdown  in the Terminal, or use the Power menu).\n\n"
    "Close Quill OS anyway?"
)


def _sync():
    try:
        getk = _state["get"]
        k = getk() if getk else None
        if k is not None:
            k.vfs.sync(True)
    except Exception:
        pass


def _on_event(kind):
    """The console was closed some other way (taskbar menu, Task Manager's window close ...): Windows ends the program
    a few seconds later whatever we do, so all that is possible is to save the disk and say so."""
    if kind not in (2, 5, 6):                       # CTRL_CLOSE_EVENT, CTRL_LOGOFF_EVENT, CTRL_SHUTDOWN_EVENT
        return False
    _sync()
    try:
        import ctypes
        # MB_OK | MB_ICONWARNING | MB_SYSTEMMODAL | MB_SETFOREGROUND
        _box(None, WARNING, 0x00 | 0x30 | 0x1000 | 0x10000)
    except Exception:
        pass
    return True


def _box(owner, text, flags):
    """MessageBoxW with the Quill icon in its title bar.  A box takes its icon from its owner window, which here is the
    console (it belongs to Windows' console host, so its icon cannot be relied on) - so a hook on this thread puts the
    icon on the box itself the moment it opens."""
    import ctypes
    from ctypes import wintypes
    u = ctypes.windll.user32
    hook = [None]
    proc = None
    icons = _state.get("icons")
    if icons and (icons[0] or icons[1]):
        HOOKPROC = ctypes.WINFUNCTYPE(ctypes.c_ssize_t, ctypes.c_int, ctypes.c_size_t, ctypes.c_ssize_t)
        u.CallNextHookEx.restype = ctypes.c_ssize_t
        u.CallNextHookEx.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_size_t, ctypes.c_ssize_t]
        u.SendMessageW.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_void_p, ctypes.c_void_p]

        def cbt(code, wp, lp):
            if code == 5:                                   # HCBT_ACTIVATE: wp = the box
                try:
                    if icons[0]:
                        u.SendMessageW(wp, 0x0080, 1, icons[0])
                    if icons[1]:
                        u.SendMessageW(wp, 0x0080, 0, icons[1])
                except Exception:
                    pass
            return u.CallNextHookEx(hook[0], code, wp, lp)
        proc = HOOKPROC(cbt)
        u.SetWindowsHookExW.restype = ctypes.c_void_p
        u.SetWindowsHookExW.argtypes = [ctypes.c_int, HOOKPROC, ctypes.c_void_p, ctypes.c_uint]
        hook[0] = u.SetWindowsHookExW(5, proc, None, ctypes.windll.kernel32.GetCurrentThreadId())
    try:
        u.MessageBoxW.argtypes = [ctypes.c_void_p, ctypes.c_wchar_p, ctypes.c_wchar_p, ctypes.c_uint]
        return u.MessageBoxW(owner, text, TITLE, flags)
    finally:
        if hook[0]:
            u.UnhookWindowsHookEx(ctypes.c_void_p(hook[0]))


def _watch(hwnd):
    """The window's X button is greyed out (so Windows cannot close the window before the user has answered).  This
    thread notices a click on it and asks.  Yes = save the disk and shut down normally; No = carry on."""
    import ctypes
    from ctypes import wintypes
    u = ctypes.windll.user32
    u.GetAsyncKeyState.restype = ctypes.c_short
    u.WindowFromPoint.restype = ctypes.c_void_p
    u.WindowFromPoint.argtypes = [wintypes.POINT]
    u.SendMessageW.restype = ctypes.c_ssize_t
    u.SendMessageW.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_void_p, ctypes.c_void_p]
    u.GetWindowRect.argtypes = [ctypes.c_void_p, ctypes.POINTER(wintypes.RECT)]
    u.IsWindow.argtypes = [ctypes.c_void_p]
    down = False
    while not EXIT.is_set() and u.IsWindow(hwnd):
        time.sleep(0.02)
        try:
            pressed = bool(u.GetAsyncKeyState(0x01) & 0x8000)          # VK_LBUTTON
            if pressed and not down:
                pt = wintypes.POINT()
                u.GetCursorPos(ctypes.byref(pt))
                over = u.WindowFromPoint(pt)
                if over is not None and over == hwnd:
                    lp = (pt.x & 0xFFFF) | ((pt.y & 0xFFFF) << 16)
                    hit = u.SendMessageW(hwnd, 0x0084, 0, lp)           # WM_NCHITTEST: 20 = HTCLOSE
                    rc = wintypes.RECT()
                    u.GetWindowRect(hwnd, ctypes.byref(rc))
                    try:
                        dpi = u.GetDpiForWindow(ctypes.c_void_p(hwnd)) or 96
                    except Exception:
                        dpi = 96
                    near = pt.x >= rc.right - int(50 * dpi / 96) and pt.y <= rc.top + int(34 * dpi / 96)
                    if hit == 20 or near:
                        down = True
                        # MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2 | MB_SYSTEMMODAL | MB_SETFOREGROUND
                        r = _box(hwnd, CONFIRM, 0x04 | 0x30 | 0x100 | 0x1000 | 0x10000)
                        if r == 6:                                       # IDYES
                            _sync()
                            EXIT.set()
                            return
                        continue
            down = pressed
        except Exception:
            time.sleep(0.2)


def _icon(hwnd, path):
    """Quill icon on the console window - by WM_SETICON (title bar, taskbar) and as the window class icon, which is the
    one the Yes / No box borrows for its own title bar."""
    import ctypes
    u = ctypes.windll.user32
    u.LoadImageW.restype = ctypes.c_void_p
    u.LoadImageW.argtypes = [ctypes.c_void_p, ctypes.c_wchar_p, ctypes.c_uint, ctypes.c_int, ctypes.c_int, ctypes.c_uint]
    u.SendMessageW.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_void_p, ctypes.c_void_p]
    u.SetClassLongPtrW.restype = ctypes.c_void_p
    u.SetClassLongPtrW.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    big = u.LoadImageW(None, path, 1, 32, 32, 0x10)
    small = u.LoadImageW(None, path, 1, 16, 16, 0x10)
    if big:
        u.SendMessageW(hwnd, 0x0080, 1, big)
        u.SetClassLongPtrW(hwnd, -14, big)          # GCLP_HICON
    if small:
        u.SendMessageW(hwnd, 0x0080, 0, small)
        u.SetClassLongPtrW(hwnd, -34, small)        # GCLP_HICONSM
    _state["icons"] = (big, small)


def install(get_kernel, ico_path=None):
    """get_kernel() returns the running Kernel (or None).  Returns True when the handler was set."""
    global _handler
    if not sys.platform.startswith("win"):
        return False
    try:
        import ctypes
        _state["get"] = get_kernel
        proto = ctypes.WINFUNCTYPE(ctypes.c_int, ctypes.c_uint)
        _handler = proto(lambda kind: 1 if _on_event(kind) else 0)
        ok = bool(ctypes.windll.kernel32.SetConsoleCtrlHandler(_handler, 1))
        k, u = ctypes.windll.kernel32, ctypes.windll.user32
        k.GetConsoleWindow.restype = ctypes.c_void_p
        hwnd = k.GetConsoleWindow()
        if hwnd and ico_path:
            try:
                _icon(hwnd, ico_path)
            except Exception:
                pass
        if hwnd:
            u.GetSystemMenu.restype = ctypes.c_void_p
            u.GetSystemMenu.argtypes = [ctypes.c_void_p, ctypes.c_int]
            u.EnableMenuItem.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_uint]
            menu = u.GetSystemMenu(hwnd, 0)
            if menu:
                u.EnableMenuItem(menu, 0xF060, 0x0001 | 0x0003)   # SC_CLOSE, MF_BYCOMMAND | MF_GRAYED: X cannot close it
                threading.Thread(target=_watch, args=(hwnd,), daemon=True).start()
        return ok
    except Exception:
        return False
