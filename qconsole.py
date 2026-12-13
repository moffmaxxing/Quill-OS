"""
qconsole - Windows console integration for Quill OS.

  * window       : ANSI support, window size, Quill icon on the window / taskbar button, title
  * clipboard    : copy text (file paths) to the system clipboard
  * tools        : launch Windows programs for the `open` command (notepad, paint, cmd, ...)
  * shortcuts    : Desktop + Start Menu shortcuts that carry the icon

Everything is a safe no-op (or a clear message) on non-Windows systems and never raises.
"""
import base64
import os
import shutil
import subprocess
import sys
import time

IS_WIN = os.name == "nt"
APP_NAME = "Quill OS"


def frozen():
    return bool(getattr(sys, "frozen", False))


def app_dir():
    """Folder holding bundled resources (assets/...)."""
    if frozen():
        return getattr(sys, "_MEIPASS", os.path.dirname(sys.executable))
    return os.path.dirname(os.path.abspath(__file__))


def asset(name):
    return os.path.join(app_dir(), "assets", name)


def exe_path():
    return sys.executable if frozen() else os.path.abspath(sys.argv[0])


# ----------------------------------------------------------------------------- window
def own_console():
    """True when this process owns its console window (double-click / drag-and-drop launch)."""
    if not IS_WIN:
        return False
    try:
        import ctypes
        pids = (ctypes.c_uint * 8)()
        n = ctypes.windll.kernel32.GetConsoleProcessList(pids, 8)
        return n <= (2 if frozen() else 1)       # a one-file exe has a bootloader + child process
    except Exception:
        return False


def enable_vt():
    """Turn on ANSI/VT escape processing (Windows 10+). Returns True when colours will work."""
    if not IS_WIN:
        return True
    try:
        import ctypes
        from ctypes import wintypes
        k = ctypes.windll.kernel32
        k.GetStdHandle.restype = wintypes.HANDLE
        h = k.GetStdHandle(-11)
        mode = wintypes.DWORD()
        if not k.GetConsoleMode(h, ctypes.byref(mode)):
            return False
        return bool(k.SetConsoleMode(h, mode.value | 0x0001 | 0x0004))
    except Exception:
        return False


def set_window_size(cols, lines):
    if IS_WIN:
        os.system(f"mode con: cols={int(cols)} lines={int(lines)} >nul 2>&1")


def set_window_icon(ico_path=None):
    """Quill icon on the console window and its taskbar button."""
    if not IS_WIN:
        return False
    try:
        import ctypes
        ico_path = ico_path or asset("quillos.ico")
        if not os.path.isfile(ico_path):
            return False
        u, k = ctypes.windll.user32, ctypes.windll.kernel32
        k.GetConsoleWindow.restype = ctypes.c_void_p
        hwnd = k.GetConsoleWindow()
        if not hwnd:
            return False
        u.LoadImageW.restype = ctypes.c_void_p
        u.SendMessageW.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_void_p, ctypes.c_void_p]
        LR_LOADFROMFILE = 0x10
        big = u.LoadImageW(None, ico_path, 1, 32, 32, LR_LOADFROMFILE)
        small = u.LoadImageW(None, ico_path, 1, 16, 16, LR_LOADFROMFILE)
        if big:
            u.SendMessageW(hwnd, 0x0080, 1, big)             # WM_SETICON, ICON_BIG   (taskbar / Alt+Tab)
        if small:
            u.SendMessageW(hwnd, 0x0080, 0, small)           # WM_SETICON, ICON_SMALL (title bar)
        return bool(big or small)
    except Exception:
        return False


def set_title(text):
    if IS_WIN:
        try:
            import ctypes
            ctypes.windll.kernel32.SetConsoleTitleW(text)
            return
        except Exception:
            pass
    try:
        sys.stdout.write(f"\033]0;{text}\a")
        sys.stdout.flush()
    except Exception:
        pass


# ----------------------------------------------------------------------------- clipboard (text)
def _win_clipboard(text):
    import ctypes
    from ctypes import wintypes
    u, k = ctypes.windll.user32, ctypes.windll.kernel32
    k.GlobalAlloc.restype = wintypes.HGLOBAL
    k.GlobalAlloc.argtypes = [wintypes.UINT, ctypes.c_size_t]
    k.GlobalLock.restype = wintypes.LPVOID
    k.GlobalLock.argtypes = [wintypes.HGLOBAL]
    k.GlobalUnlock.argtypes = [wintypes.HGLOBAL]
    k.GlobalFree.argtypes = [wintypes.HGLOBAL]
    u.OpenClipboard.argtypes = [wintypes.HWND]
    u.SetClipboardData.argtypes = [wintypes.UINT, wintypes.HANDLE]
    u.SetClipboardData.restype = wintypes.HANDLE
    data = (text + "\0").encode("utf-16-le")
    for _ in range(20):                                       # the clipboard can be briefly busy
        if u.OpenClipboard(None):
            break
        time.sleep(0.05)
    else:
        return False
    try:
        u.EmptyClipboard()
        handle = k.GlobalAlloc(0x0002, len(data))             # GMEM_MOVEABLE
        if not handle:
            return False
        ptr = k.GlobalLock(handle)
        if not ptr:
            k.GlobalFree(handle)
            return False
        ctypes.memmove(ptr, data, len(data))
        k.GlobalUnlock(handle)
        if not u.SetClipboardData(13, handle):                # CF_UNICODETEXT
            k.GlobalFree(handle)
            return False
        return True
    finally:
        u.CloseClipboard()


def copy_text(text):
    """Put text on the system clipboard. -> (ok, how)"""
    try:
        if IS_WIN:
            return (True, "clipboard") if _win_clipboard(text) else (False, "Windows clipboard is busy")
        for cmd in (["pbcopy"], ["wl-copy"], ["xclip", "-selection", "clipboard"], ["xsel", "--clipboard", "--input"]):
            if shutil.which(cmd[0]):
                r = subprocess.run(cmd, input=text.encode("utf-8"), capture_output=True, timeout=5)
                if r.returncode == 0:
                    return True, cmd[0]
        if sys.stdout.isatty():                               # OSC 52: many terminals accept this
            payload = base64.b64encode(text.encode("utf-8")).decode("ascii")
            sys.stdout.write(f"\033]52;c;{payload}\a")
            sys.stdout.flush()
            return True, "terminal (OSC 52)"
        return False, "no clipboard available"
    except Exception as e:
        return False, str(e)


def _win_paste():
    import ctypes
    from ctypes import wintypes
    u, k = ctypes.windll.user32, ctypes.windll.kernel32
    k.GlobalLock.restype = wintypes.LPVOID
    k.GlobalLock.argtypes = [wintypes.HGLOBAL]
    k.GlobalUnlock.argtypes = [wintypes.HGLOBAL]
    u.GetClipboardData.restype = wintypes.HANDLE
    u.OpenClipboard.argtypes = [wintypes.HWND]
    for _ in range(20):
        if u.OpenClipboard(None):
            break
        time.sleep(0.05)
    else:
        return None
    try:
        h = u.GetClipboardData(13)                            # CF_UNICODETEXT
        if not h:
            return ""
        ptr = k.GlobalLock(h)
        if not ptr:
            return None
        try:
            return ctypes.wstring_at(ptr)
        finally:
            k.GlobalUnlock(h)
    finally:
        u.CloseClipboard()


def paste_text():
    """Text from the system clipboard, or None when it can't be read."""
    try:
        if IS_WIN:
            return _win_paste()
        for cmd in (["pbpaste"], ["wl-paste", "-n"], ["xclip", "-selection", "clipboard", "-o"], ["xsel", "--clipboard", "--output"]):
            if shutil.which(cmd[0]):
                r = subprocess.run(cmd, capture_output=True, timeout=5)
                if r.returncode == 0:
                    return r.stdout.decode("utf-8", "replace")
        return None
    except Exception:
        return None


# ----------------------------------------------------------------------------- Windows tools for `open`
def windows_dir():
    return os.environ.get("SystemRoot") or os.environ.get("windir") or r"C:\Windows"


# name -> candidate locations (first existing one wins). The first entry is the standard System32 path.
TOOLS = {
    "notepad":    [r"System32\notepad.exe"],
    "paint":      [r"System32\mspaint.exe"],
    "cmd":        [r"System32\cmd.exe"],
    "taskmgr":    [r"System32\taskmgr.exe"],
    "reg":        [r"System32\regedit.exe", r"regedit.exe"],
    "control":    [r"System32\control.exe"],
    "powershell": [r"System32\powershell.exe", r"System32\WindowsPowerShell\v1.0\powershell.exe"],
}
TOOL_NOTES = {
    "notepad": "Notepad", "paint": "Paint", "cmd": "Command Prompt", "taskmgr": "Task Manager",
    "reg": "Registry Editor", "control": "Control Panel", "powershell": "PowerShell",
}


def tool_path(name):
    """Full path of a tool: the first candidate that exists, else the standard System32 path."""
    candidates = [os.path.join(windows_dir(), c) for c in TOOLS[name]]
    for c in candidates:
        if os.path.isfile(c):
            return c
    return candidates[0]


def shell_execute(path, params="", cwd=None):
    """Start a program the way Explorer would (handles the UAC prompt some tools need). -> (ok, message)"""
    if not IS_WIN:
        return False, "this only works on Windows"
    try:
        import ctypes
        sh = ctypes.windll.shell32.ShellExecuteW
        sh.restype = ctypes.c_void_p
        sh.argtypes = [ctypes.c_void_p, ctypes.c_wchar_p, ctypes.c_wchar_p, ctypes.c_wchar_p,
                       ctypes.c_wchar_p, ctypes.c_int]
        rc = sh(None, "open", path, params or None, cwd or None, 1) or 0
        if rc > 32:
            return True, ""
        reasons = {2: "file not found", 3: "path not found", 5: "access denied", 1223: "cancelled by the user"}
        return False, reasons.get(rc, f"Windows error code {rc}")
    except Exception as e:
        return False, str(e)


def open_tool(name, args=""):
    """Launch one of the TOOLS. -> (ok, message)"""
    path = tool_path(name)
    if IS_WIN and not os.path.isfile(path):
        return False, f"{path} was not found"
    ok, why = shell_execute(path, args, os.getcwd())
    return (True, f"Opened {TOOL_NOTES[name]}") if ok else (False, f"Could not open {TOOL_NOTES[name]}: {why}")


# ----------------------------------------------------------------------------- shortcuts
def create_shortcuts(target=None, icon=None):
    """Desktop + Start Menu shortcuts. -> (list of created paths, error message or '')"""
    if not IS_WIN:
        return [], "shortcuts can only be created on Windows"
    target = target or exe_path()
    if not frozen():
        return [], "build QuillOS.exe first (build.bat); shortcuts point to the .exe"
    icon = icon or (target + ",0")
    q = lambda s: str(s).replace("'", "''")
    script = (
        "$ErrorActionPreference='Stop';"
        f"$t='{q(target)}';$i='{q(icon)}';$w='{q(os.path.dirname(target))}';"
        "$sh=New-Object -ComObject WScript.Shell;"
        "foreach($p in @([Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('Programs'))){"
        f"$l=$sh.CreateShortcut((Join-Path $p '{APP_NAME}.lnk'));"
        "$l.TargetPath=$t;$l.WorkingDirectory=$w;$l.IconLocation=$i;"
        f"$l.Description='{APP_NAME}';$l.Save();Write-Output $l.FullName}}")
    try:
        r = subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", script],
                           capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.SubprocessError) as e:
        return [], f"could not run PowerShell: {e}"
    paths = [ln.strip() for ln in r.stdout.splitlines() if ln.strip().lower().endswith(".lnk")]
    if r.returncode != 0 and not paths:
        return [], (r.stderr.strip().splitlines() or ["PowerShell reported an error"])[0]
    return paths, ""
