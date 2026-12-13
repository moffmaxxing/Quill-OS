"""
qout - colored messages and crash protection for Quill OS.

Color meaning (fixed, not configurable):
    GREEN   successful operations and executions
    YELLOW  detected mistakes and inaccuracies (warnings, usage hints, cancelled actions)
    RED     errors and exceptions   (everything written to stderr is shown in red)

Colors are only used when the output is a real terminal and ANSI is available; redirected output stays
plain text.  guard() makes sure an unexpected Python exception can never take the compiler down: the
problem is reported in red, a detailed traceback goes to an error log, and the prompt carries on.
"""
import datetime
import os
import sys
import traceback

GREEN, YELLOW, RED, RESET = "\033[92m", "\033[93m", "\033[91m", "\033[0m"
_state = {"enabled": True}


def set_enabled(flag):
    """Called at start-up with the result of enabling ANSI support (always True on Linux/macOS)."""
    _state["enabled"] = bool(flag)


def _use(stream):
    if os.environ.get("NO_COLOR") or not _state["enabled"]:
        return False
    try:
        return bool(stream.isatty())
    except Exception:
        return False


def paint(text, color, stream=None):
    stream = stream or sys.stdout
    return f"{color}{text}{RESET}" if _use(stream) else text


def ok(text="", end="\n"):
    """Success (green) on stdout."""
    print(paint(text, GREEN), end=end)


def warn(text="", end="\n"):
    """Mistake / inaccuracy / cancelled (yellow) on stdout."""
    print(paint(text, YELLOW), end=end)


def err(text=""):
    """Error (red) on stderr."""
    print(text, file=sys.stderr)


class _RedStderr:
    """Wraps stderr so everything written to it appears in red on a terminal."""

    def __init__(self, stream):
        self._s = stream

    def write(self, data):
        if data and _use(self._s):
            return self._s.write(f"{RED}{data}{RESET}")
        return self._s.write(data)

    def __getattr__(self, name):
        return getattr(self._s, name)


def install_red_stderr():
    if not isinstance(sys.stderr, _RedStderr):
        sys.stderr = _RedStderr(sys.stderr)


# ----------------------------------------------------------------------------- error log
def log_path():
    if os.name == "nt":
        base = os.environ.get("APPDATA") or os.path.expanduser("~")
    else:
        base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(base, "QuillOS", "errors.log")


def log_exception(where, exc):
    """Append a traceback to the error log. Returns the log path (or None if it can't be written)."""
    try:
        path = log_path()
        os.makedirs(os.path.dirname(path), exist_ok=True)
        try:
            if os.path.getsize(path) > 300_000:           # keep the log small
                with open(path, "rb") as f:
                    f.seek(-100_000, os.SEEK_END)
                    tail = f.read()
                with open(path, "wb") as f:
                    f.write(tail)
        except OSError:
            pass
        with open(path, "a", encoding="utf-8") as f:
            stamp = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
            f.write(f"\n[{stamp}] {where}\n")
            f.write("".join(traceback.format_exception(type(exc), exc, exc.__traceback__)))
        return path
    except Exception:
        return None


def report_exception(where, exc):
    """Show an unexpected exception without crashing."""
    path = log_exception(where, exc)
    err(f"Error: {where} failed ({type(exc).__name__}: {exc})")
    if path:
        warn(f"Details were saved to {path}")


def guard(where, fn, *args, **kwargs):
    """Run fn(*args); on any exception report it and return None. Never raises."""
    try:
        return fn(*args, **kwargs)
    except KeyboardInterrupt:
        warn("Interrupted.")
    except SystemExit:
        raise
    except BaseException as e:                            # noqa: BLE001 - the whole point
        report_exception(where, e)
    return None
