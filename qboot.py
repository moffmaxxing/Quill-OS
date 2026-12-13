"""qboot - the "where do you want to boot to?" window shown when Quill OS starts.

A small window with a drop-down box ("Terminal" or "Kernel") and two buttons, Confirm and Cancel.
  Terminal   starts Quill OS normally (log in, the apps, the Terminal)
  Kernel     opens the kernel console without starting the system
  Cancel     stops booting and closes Quill OS

The choice can also be given on the command line (--boot terminal | --boot kernel) or with the QUILLOS_BOOT
environment variable; then the window is not shown."""
import sys

OPTIONS = ("Terminal", "Kernel")
CANCEL = "cancel"            # the person pressed Cancel (or closed the window)
UNAVAILABLE = "unavailable"  # no window could be opened (tkinter missing, no screen)


def from_args(argv, environ):
    """-> 'terminal' | 'kernel' | None (None = ask).  Looks at  --boot X,  --boot=X  and QUILLOS_BOOT."""
    want = None
    for i, a in enumerate(argv):
        if a == "--boot" and i + 1 < len(argv):
            want = argv[i + 1]
        elif a.startswith("--boot="):
            want = a[7:]
        elif a == "--kernel":
            want = "kernel"
    if want is None:
        want = environ.get("QUILLOS_BOOT")
    want = (want or "").strip().lower()
    return want if want in ("terminal", "kernel") else None


def ask(icon=None):
    """Shows the window. -> 'terminal' | 'kernel' | CANCEL | UNAVAILABLE"""
    try:
        import tkinter as tk
        from tkinter import ttk
        root = tk.Tk()
    except Exception:
        return UNAVAILABLE
    result = {"v": CANCEL}
    try:
        root.title("Quill OS")
        root.resizable(False, False)
        if icon and sys.platform == "win32":
            try:
                root.iconbitmap(icon)
            except Exception:
                pass
        frm = ttk.Frame(root, padding=18)
        frm.pack()
        ttk.Label(frm, text="Where do you want to boot to?", font=("Segoe UI", 11, "bold")).pack(anchor="w")
        ttk.Label(frm, justify="left", text="Terminal  -  starts Quill OS (log in, apps, the Terminal)\n"
                                            "Kernel  -  the kernel console, without starting the system"
                  ).pack(anchor="w", pady=(6, 10))
        var = tk.StringVar(value=OPTIONS[0])
        box = ttk.Combobox(frm, textvariable=var, values=list(OPTIONS), state="readonly", width=26)
        box.pack(anchor="w")

        def confirm(event=None):
            result["v"] = var.get().strip().lower() if var.get() in OPTIONS else "terminal"
            root.destroy()

        def cancel(event=None):
            result["v"] = CANCEL
            root.destroy()

        row = ttk.Frame(frm)
        row.pack(anchor="e", pady=(14, 0))
        ok = ttk.Button(row, text="Confirm", command=confirm, default="active")
        ok.pack(side="left", padx=(0, 6))
        ttk.Button(row, text="Cancel", command=cancel).pack(side="left")
        root.bind("<Return>", confirm)
        root.bind("<Escape>", cancel)
        root.protocol("WM_DELETE_WINDOW", cancel)
        root.update_idletasks()
        try:
            x = (root.winfo_screenwidth() - root.winfo_reqwidth()) // 2
            y = (root.winfo_screenheight() - root.winfo_reqheight()) // 3
            root.geometry("+%d+%d" % (max(0, x), max(0, y)))
            root.attributes("-topmost", True)
            root.lift()
            root.focus_force()
        except Exception:
            pass
        ok.focus_set()
        root.mainloop()
    except Exception:
        try:
            root.destroy()
        except Exception:
            pass
        return UNAVAILABLE
    return result["v"]


def hide_console():
    """Hides this program's own console window while the question is on screen. -> True if it was hidden"""
    if sys.platform != "win32":
        return False
    try:
        import ctypes
        import os
        import qconsole
        if not qconsole.own_console() or os.environ.get("WT_SESSION"):
            return False
        ctypes.windll.kernel32.GetConsoleWindow.restype = ctypes.c_void_p
        ctypes.windll.user32.ShowWindow.argtypes = [ctypes.c_void_p, ctypes.c_int]
        ctypes.windll.user32.ShowWindow(ctypes.windll.kernel32.GetConsoleWindow(), 0)
        return True
    except Exception:
        return False


def show_console():
    if sys.platform != "win32":
        return
    try:
        import ctypes
        ctypes.windll.kernel32.GetConsoleWindow.restype = ctypes.c_void_p
        ctypes.windll.user32.ShowWindow.argtypes = [ctypes.c_void_p, ctypes.c_int]
        ctypes.windll.user32.ShowWindow(ctypes.windll.kernel32.GetConsoleWindow(), 5)
    except Exception:
        pass
