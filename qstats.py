"""qstats - the computer's real CPU and memory load, for the Quill OS top bar.

Windows: kernel32 (GetSystemTimes, GlobalMemoryStatusEx).  Linux: /proc (used when testing).  Anything that
cannot be read comes back as -1 and the bar shows "--".  Values are refreshed at most once a second.
"""
import sys
import time

_last = 0.0
_cache = {"cpu": -1, "mem": -1, "mem_used": 0, "mem_total": 0}
_prev = None


def _cpu_times():
    """(idle, total) cumulative counters, or None."""
    if sys.platform == "win32":
        import ctypes
        from ctypes import wintypes
        idle, kern, user = wintypes.FILETIME(), wintypes.FILETIME(), wintypes.FILETIME()
        if not ctypes.windll.kernel32.GetSystemTimes(ctypes.byref(idle), ctypes.byref(kern), ctypes.byref(user)):
            return None
        val = lambda f: (f.dwHighDateTime << 32) | f.dwLowDateTime
        return val(idle), val(kern) + val(user)         # kernel time already includes idle time
    try:
        with open("/proc/stat") as f:
            nums = [int(x) for x in f.readline().split()[1:]]
        return nums[3] + (nums[4] if len(nums) > 4 else 0), sum(nums[:8])
    except Exception:
        return None


def _memory():
    """(percent used, used bytes, total bytes), or None."""
    if sys.platform == "win32":
        import ctypes

        class MEMORYSTATUSEX(ctypes.Structure):
            _fields_ = [("dwLength", ctypes.c_ulong), ("dwMemoryLoad", ctypes.c_ulong),
                        ("ullTotalPhys", ctypes.c_ulonglong), ("ullAvailPhys", ctypes.c_ulonglong),
                        ("ullTotalPageFile", ctypes.c_ulonglong), ("ullAvailPageFile", ctypes.c_ulonglong),
                        ("ullTotalVirtual", ctypes.c_ulonglong), ("ullAvailVirtual", ctypes.c_ulonglong),
                        ("ullAvailExtendedVirtual", ctypes.c_ulonglong)]
        m = MEMORYSTATUSEX()
        m.dwLength = ctypes.sizeof(m)
        if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(m)):
            return None
        return int(m.dwMemoryLoad), int(m.ullTotalPhys - m.ullAvailPhys), int(m.ullTotalPhys)
    try:
        info = {}
        with open("/proc/meminfo") as f:
            for line in f:
                k, _, rest = line.partition(":")
                info[k] = int(rest.split()[0]) * 1024
        total, avail = info["MemTotal"], info["MemAvailable"]
        return int(round((total - avail) * 100 / total)), total - avail, total
    except Exception:
        return None


def sample():
    """{"cpu": 0-100 or -1, "mem": 0-100 or -1, "mem_used": bytes, "mem_total": bytes}"""
    global _last, _prev
    now = time.time()
    if now - _last < 1.0:
        return dict(_cache)
    _last = now
    try:
        cur = _cpu_times()
        if cur is not None and _prev is not None and cur[1] > _prev[1]:
            busy = 1.0 - (cur[0] - _prev[0]) / float(cur[1] - _prev[1])
            _cache["cpu"] = max(0, min(100, int(round(busy * 100))))
        if cur is not None:
            _prev = cur
        m = _memory()
        if m is not None:
            _cache["mem"], _cache["mem_used"], _cache["mem_total"] = m
    except Exception:
        pass
    return dict(_cache)


# ---- detailed figures for the  memory  and  cpu  commands --------------------------------------------------------
def _process_memory():
    """Memory used by this Quill OS program itself (bytes) or -1."""
    try:
        if sys.platform == "win32":
            import ctypes
            from ctypes import wintypes

            class PMC(ctypes.Structure):
                _fields_ = [("cb", wintypes.DWORD), ("PageFaultCount", wintypes.DWORD),
                            ("PeakWorkingSetSize", ctypes.c_size_t), ("WorkingSetSize", ctypes.c_size_t),
                            ("QuotaPeakPagedPoolUsage", ctypes.c_size_t), ("QuotaPagedPoolUsage", ctypes.c_size_t),
                            ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t), ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
                            ("PagefileUsage", ctypes.c_size_t), ("PeakPagefileUsage", ctypes.c_size_t)]
            pmc = PMC()
            pmc.cb = ctypes.sizeof(pmc)
            k = ctypes.windll.kernel32
            k.GetCurrentProcess.restype = ctypes.c_void_p
            h = k.GetCurrentProcess()
            fn = ctypes.windll.psapi.GetProcessMemoryInfo
            fn.argtypes = [ctypes.c_void_p, ctypes.POINTER(PMC), wintypes.DWORD]
            if fn(h, ctypes.byref(pmc), pmc.cb):
                return int(pmc.WorkingSetSize)
            return -1
        with open("/proc/self/status") as f:
            for line in f:
                if line.startswith("VmRSS:"):
                    return int(line.split()[1]) * 1024
    except Exception:
        pass
    return -1


def _swap():
    """(used, total) of the page file / swap in bytes, or None."""
    try:
        if sys.platform == "win32":
            import ctypes

            class MS(ctypes.Structure):
                _fields_ = [("dwLength", ctypes.c_ulong), ("dwMemoryLoad", ctypes.c_ulong),
                            ("ullTotalPhys", ctypes.c_ulonglong), ("ullAvailPhys", ctypes.c_ulonglong),
                            ("ullTotalPageFile", ctypes.c_ulonglong), ("ullAvailPageFile", ctypes.c_ulonglong),
                            ("ullTotalVirtual", ctypes.c_ulonglong), ("ullAvailVirtual", ctypes.c_ulonglong),
                            ("ullAvailExtendedVirtual", ctypes.c_ulonglong)]
            m = MS()
            m.dwLength = ctypes.sizeof(m)
            ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(m))
            total = int(m.ullTotalPageFile - m.ullTotalPhys)          # the page file alone
            avail = int(m.ullAvailPageFile - m.ullAvailPhys)
            return (max(0, total - avail), total) if total > 0 else None
        info = {}
        with open("/proc/meminfo") as f:
            for line in f:
                k, _, rest = line.partition(":")
                info[k] = int(rest.split()[0]) * 1024
        return info["SwapTotal"] - info["SwapFree"], info["SwapTotal"]
    except Exception:
        return None


def _cpu_name():
    try:
        if sys.platform == "win32":
            import winreg
            key = winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"HARDWARE\DESCRIPTION\System\CentralProcessor\0")
            return str(winreg.QueryValueEx(key, "ProcessorNameString")[0]).strip(), int(winreg.QueryValueEx(key, "~MHz")[0])
        with open("/proc/cpuinfo") as f:
            name, mhz = "", 0
            for line in f:
                if line.startswith("model name") and not name:
                    name = line.split(":", 1)[1].strip()
                if line.startswith("cpu MHz") and not mhz:
                    mhz = int(float(line.split(":", 1)[1]))
            return name, mhz
    except Exception:
        return "", 0


def detail():
    """Everything the  memory  and  cpu  commands show.  Values that cannot be read are -1 / empty."""
    import os
    s = sample()
    sw = _swap()
    name, mhz = _cpu_name()
    cores = os.cpu_count() or 0
    cpu_s = time.process_time()
    return {"cpu": s["cpu"], "mem": s["mem"], "mem_used": s["mem_used"], "mem_total": s["mem_total"],
            "mem_free": max(0, s["mem_total"] - s["mem_used"]),
            "swap_used": sw[0] if sw else -1, "swap_total": sw[1] if sw else -1,
            "proc_mem": _process_memory(), "cpu_name": name, "cpu_mhz": mhz, "cores": cores,
            "proc_cpu_seconds": round(cpu_s, 1), "platform": sys.platform}
