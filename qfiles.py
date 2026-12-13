"""
qfiles - file operations shared by the shell commands (del / copy / paste) and the search window.

Safety rules built into the code (not just the UI):
  * delete_files() refuses to run without a confirmation callback, and only deletes after the callback
    answers yes.  There is no way to delete a file through this module without asking first.
  * only FILES are deleted or copied (folders are reported, never touched)
  * copying is exact (content + timestamps) and is verified afterwards
  * an existing file is only overwritten after a yes from the overwrite callback

Nothing in here prints or draws; it returns a Result so the caller can show it (green / yellow / red).
"""
import filecmp
import glob
import os
import shutil

VERIFY_LIMIT = 256 * 1024 * 1024          # byte-compare files up to this size after copying
_clipboard = []                           # absolute paths of copied files (shared by commands and the window)


class Result:
    def __init__(self):
        self.done = []          # (path, extra) for each file that was processed
        self.skipped = []       # (path, reason)  - declined / not applicable
        self.errors = []        # (path, reason)  - something went wrong
        self.cancelled = False  # the user said no at the confirmation


# ----------------------------------------------------------------------------- clipboard
def clipboard_paths():
    return [p for p in _clipboard]


def set_clipboard(paths):
    _clipboard[:] = list(paths)


def clear_clipboard():
    _clipboard.clear()


# ----------------------------------------------------------------------------- finding files
def has_wildcard(text):
    return any(c in text for c in "*?[")


def expand(patterns, base=None):
    """Turn typed paths / wildcards into (files, folders, missing). Order is kept, duplicates removed."""
    files, folders, missing, seen = [], [], [], set()
    for pat in patterns:
        pat = os.path.expanduser(pat)
        if base and not os.path.isabs(pat):
            pat = os.path.join(base, pat)
        matches = sorted(glob.glob(pat)) if has_wildcard(pat) else ([pat] if os.path.lexists(pat) else [])
        if not matches:
            missing.append(pat)
            continue
        for m in matches:
            full = os.path.abspath(m)
            key = os.path.normcase(full)
            if key in seen:
                continue
            seen.add(key)
            if os.path.isdir(full) and not os.path.islink(full):
                folders.append(full)
            else:
                files.append(full)
    return files, folders, missing


# ----------------------------------------------------------------------------- delete
def delete_files(paths, confirm):
    """Delete files after confirm(files) -> bool says yes. `confirm` is mandatory."""
    if not callable(confirm):
        raise ValueError("deleting files requires a confirmation callback")
    result = Result()
    files = []
    for p in paths:
        if os.path.isdir(p) and not os.path.islink(p):
            result.skipped.append((p, "is a folder (only files can be deleted)"))
        elif not os.path.lexists(p):
            result.errors.append((p, "file not found"))
        else:
            files.append(p)
    if not files:
        return result
    if confirm(files) is not True:
        result.cancelled = True
        return result
    for p in files:
        try:
            os.remove(p)
            result.done.append((p, ""))
        except PermissionError:
            result.errors.append((p, "access denied (is it read-only or open in another program?)"))
        except OSError as e:
            result.errors.append((p, e.strerror or str(e)))
    return result


# ----------------------------------------------------------------------------- copy / paste
def unique_copy_name(path):
    """name.ext -> 'name - Copy.ext', 'name - Copy (2).ext', ..."""
    folder, base = os.path.split(path)
    stem, ext = os.path.splitext(base)
    n = 1
    while True:
        tag = " - Copy" if n == 1 else f" - Copy ({n})"
        candidate = os.path.join(folder, stem + tag + ext)
        if not os.path.lexists(candidate):
            return candidate
        n += 1


def _same_file(a, b):
    try:
        return os.path.exists(a) and os.path.exists(b) and os.path.samefile(a, b)
    except OSError:
        return False


def copy_exact(src, dst):
    """Copy one file exactly. Returns (verified: bool, note: str). Raises OSError on failure."""
    shutil.copy2(src, dst)
    size = os.path.getsize(src)
    if os.path.getsize(dst) != size:
        raise OSError("the copy has a different size than the original")
    if size <= VERIFY_LIMIT:
        if not filecmp.cmp(src, dst, shallow=False):
            raise OSError("the copy does not match the original")
        return True, "verified identical"
    return False, "size matches (too large to compare byte-by-byte)"


def copy_paths_to_clipboard(paths):
    """Remember files for a later paste. Returns (files_taken, folders_skipped)."""
    files = [p for p in paths if os.path.isfile(p)]
    folders = [p for p in paths if os.path.isdir(p)]
    if files:
        set_clipboard(files)
    return files, folders


def paste_files(dest, confirm_overwrite):
    """Paste the clipboard into `dest`.

    dest is an existing folder (each file keeps its name), or - for a single copied file - a new file
    path (the copy gets that name).  Pasting next to the original creates 'name - Copy.ext'.
    """
    result = Result()
    sources = clipboard_paths()
    if not sources:
        result.errors.append(("", "the clipboard is empty - copy a file first"))
        return result
    dest = os.path.abspath(os.path.expanduser(dest))
    if os.path.isdir(dest):
        targets = [(s, os.path.join(dest, os.path.basename(s))) for s in sources]
    elif len(sources) == 1:
        if not os.path.isdir(os.path.dirname(dest)):
            result.errors.append((dest, "the destination folder does not exist"))
            return result
        targets = [(sources[0], dest)]
    else:
        result.errors.append((dest, "folder not found (several files can only be pasted into a folder)"))
        return result
    for src, dst in targets:
        if not os.path.isfile(src):
            result.errors.append((src, "the original no longer exists"))
            continue
        try:
            if _same_file(src, dst):
                dst = unique_copy_name(dst)
            elif os.path.lexists(dst):
                if os.path.isdir(dst):
                    result.errors.append((dst, "a folder with that name already exists"))
                    continue
                if not (callable(confirm_overwrite) and confirm_overwrite(dst) is True):
                    result.skipped.append((dst, "already exists - not overwritten"))
                    continue
            verified, note = copy_exact(src, dst)
            result.done.append((dst, note))
        except PermissionError:
            result.errors.append((dst, "access denied"))
        except OSError as e:
            result.errors.append((dst, e.strerror or str(e)))
    return result
