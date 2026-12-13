"""qerrors - the catalogue of friendly error messages, and the checks that tell a damaged / encrypted /
binary file from a normal text file.  Used by the file system, the Terminal (`test error`) and the apps."""

# code: (title, what happened, what to do)
CATALOG = {
    "corrupted":  ("The file is corrupted",
                   "Its text is garbled - parts of it can not be read as characters.",
                   "Restore an earlier copy (a backup or the USB drive it came from). Do not save over it."),
    "binary":     ("This is a binary file, not text",
                   "It holds raw data (a picture, a program, an archive ...) that can not be shown as text.",
                   "Open it with the program made for it: Paint for pictures, the Player for sound."),
    "encrypted":  ("The file is encrypted",
                   "Its contents are scrambled on purpose and need the right password or key to read.",
                   "Decrypt it with the program that locked it, then open the plain copy."),
    "bitlocker":  ("The drive is encrypted",
                   "This drive is protected by drive encryption (such as BitLocker) and can not be read here.",
                   "Unlock it on a computer that has the password or recovery key, or copy files off first."),
    "zipbad":     ("The zip file is damaged",
                   "The archive is cut short or its index is broken, so its files can not be extracted.",
                   "Download or copy the zip again. A partly downloaded file is the usual cause."),
    "zippass":    ("The zip file needs a password",
                   "Some or all files in this archive are locked with a password.",
                   "Extract it on a computer where you know the password."),
    "diskdamaged": ("The virtual disk is damaged",
                   "The disk image could not be read correctly. The damaged copy is kept aside.",
                   "Run  disk check.  If you made a  disk backup  earlier, use  disk restore."),
    "diskfull":   ("The disk is full",
                   "There is no room left for this file.",
                   "Delete files you do not need, or ask an administrator for a bigger disk (settings)."),
    "toolarge":   ("The file is too large",
                   "It is bigger than Quill OS can open or hold in one piece here.",
                   "Open a smaller file, or split it up first."),
    "permission": ("Permission denied",
                   "Your account is not allowed to do that.",
                   "Ask an administrator, or work in your own folder (/home/<you>)."),
    "readonly":   ("This place is read-only",
                   "Nothing can be changed or saved here (for example /system or /media).",
                   "Save your copy in your home folder instead."),
    "notfound":   ("File not found",
                   "There is nothing with that name at that place.",
                   "Check the spelling, or use  ls  to look around."),
    "exists":     ("That name is already taken",
                   "A file or folder with that name is already there.",
                   "Pick another name, or remove the old one first."),
    "notempty":   ("The folder is not empty",
                   "A folder must be empty before it can be removed.",
                   "Delete or move what is inside first."),
    "badname":    ("That name can not be used",
                   "Names can not be empty or contain  /  or  ..  and a few other marks.",
                   "Use letters, numbers, dots, dashes and underscores."),
    "usbremoved": ("The USB drive was removed",
                   "The drive is no longer connected, so nothing more can be read or written.",
                   "Plug it in again and type  mount  - and always use  unmount  before pulling it out."),
    "locked":     ("The file is in use",
                   "Another program has it open and will not let go.",
                   "Close the other program and try again."),
}


def info(code):
    t = CATALOG.get(str(code).lower())
    if not t:
        return None
    return {"code": str(code).lower(), "title": t[0], "what": t[1], "fix": t[2]}


def names():
    return list(CATALOG)


def message(code):
    t = CATALOG[code]
    return t[0] + " - " + t[1][0].lower() + t[1][1:]


# signatures at the start of encrypted things
_ENC_PREFIX = (b"-----BEGIN PGP", b"-----BEGIN ENCRYPTED", b"-----BEGIN AGE", b"Salted__", b"age-encryption.org",
               b"QENC1", b"openssl enc", b"\x85\x01", b"\x8c\x0d\x04")
_BITLOCKER = (b"-FVE-FS-",)


def check_bytes(raw):
    """Looks at the first bytes of a file.  Returns None for ordinary text, or one of
    'encrypted', 'bitlocker', 'binary', 'corrupted'."""
    head = raw[:4096]
    for sig in _BITLOCKER:
        if sig in raw[:16]:
            return "bitlocker"
    for sig in _ENC_PREFIX:
        if head.startswith(sig):
            return "encrypted"
    if head.startswith(b"PK\x03\x04") and len(head) >= 8 and head[6] & 1:
        return "zippass"
    if b"\0" in head:
        # lots of NULs in an otherwise text-like file is damage; a mix of every byte value is plain binary
        if len(head) and head.count(b"\0") * 4 > len(head) and sum(1 for b in head if 32 <= b < 127) * 2 > len(head):
            return "corrupted"
        return "binary"
    try:
        raw[:200000].decode("utf-8")
    except UnicodeDecodeError as e:
        # a cut at the very end of the sample is not damage
        if e.start < min(len(raw), 200000) - 4:
            bad = raw[:200000].decode("utf-8", "replace").count("�")
            if bad >= 3:
                return "corrupted"
    return None


def check_text(text):
    """Same idea for text already decoded: NUL characters, or many replacement characters."""
    t = text[:200000]
    if "\0" in t[:4096]:
        return "binary"
    bad = t.count("�")
    if bad >= 3 and bad * 50 > len(t):
        return "corrupted"
    if bad >= 20:
        return "corrupted"
    return check_bytes(t[:4096].encode("utf-8", "replace")) if t[:6] in ("Salted", "-----B") else None
