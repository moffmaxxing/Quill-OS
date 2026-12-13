"""qbackup - encrypted account backups for Quill OS.

A backup holds one account's files (its /home/<name> folder).  It is locked with that account's PASSWORD, so the
data can not be read, listed or restored without it.  Nothing about the contents is visible in the file.

  file       text:  a first line  QUILLBACKUP1  then the data in base64 (so it can live on the virtual disk or a USB drive)
  data       QBK1 | salt(16) | nonce(16) | tag(32) | ciphertext
  key        PBKDF2-HMAC-SHA256 (200 000 rounds, random salt) -> 64 bytes: 32 for encrypting, 32 for the seal
  encrypt    the data is compressed, then XORed with HMAC-SHA256(key, nonce | counter) (a stream cipher)
  seal       HMAC-SHA256 over everything (encrypt-then-MAC): a wrong password or a changed byte is detected before
             anything is decrypted

Pure standard library.  (Passwords are only as strong as the person makes them: a short password can be guessed.)"""
import base64
import hashlib
import hmac
import json
import os
import time
import zlib

MAGIC = b"QBK1"
HEADER = "QUILLBACKUP1"
ROUNDS = 200000


class BackupError(Exception):
    pass


def _keys(password, salt, rounds=ROUNDS):
    k = hashlib.pbkdf2_hmac("sha256", ("quillos-backup:" + str(password)).encode("utf-8"), salt, rounds, 64)
    return k[:32], k[32:]


def _stream(key, nonce, n):
    out = bytearray()
    ctr = 0
    while len(out) < n:
        out += hmac.new(key, nonce + ctr.to_bytes(8, "big"), hashlib.sha256).digest()
        ctr += 1
    return bytes(out[:n])


def _xor(data, ks):
    return (int.from_bytes(data, "big") ^ int.from_bytes(ks, "big")).to_bytes(len(data), "big") if data else b""


def encrypt(plain, password, rounds=ROUNDS):
    salt, nonce = os.urandom(16), os.urandom(16)
    ek, mk = _keys(password, salt, rounds)
    ct = _xor(plain, _stream(ek, nonce, len(plain)))
    tag = hmac.new(mk, MAGIC + salt + nonce + ct, hashlib.sha256).digest()
    return MAGIC + salt + nonce + tag + ct


def decrypt(blob, password, rounds=ROUNDS):
    if len(blob) < 68 or blob[:4] != MAGIC:
        raise BackupError("This is not a Quill OS backup, or it is damaged.")
    salt, nonce, tag, ct = blob[4:20], blob[20:36], blob[36:68], blob[68:]
    ek, mk = _keys(password, salt, rounds)
    if not hmac.compare_digest(hmac.new(mk, MAGIC + salt + nonce + ct, hashlib.sha256).digest(), tag):
        raise BackupError("Wrong password for this backup (or the backup is damaged).")
    return _xor(ct, _stream(ek, nonce, len(ct)))


def pack(node, user, password, rounds=ROUNDS):
    """a folder node -> backup text"""
    doc = {"v": 1, "user": user, "made": time.time(), "node": node}
    raw = zlib.compress(json.dumps(doc).encode("utf-8"), 6)
    b64 = base64.b64encode(encrypt(raw, password, rounds)).decode("ascii")
    return HEADER + "\n" + "\n".join(b64[i:i + 76] for i in range(0, len(b64), 76)) + "\n"


def unpack(text, password, rounds=ROUNDS):
    """backup text -> (user, made, node).  Raises BackupError with a plain message."""
    lines = str(text).replace("\r\n", "\n").split("\n")
    if not lines or lines[0].strip() != HEADER:
        raise BackupError("This is not a Quill OS backup file.")
    try:
        blob = base64.b64decode("".join(l.strip() for l in lines[1:]), validate=True)
    except Exception:
        raise BackupError("This backup file is damaged (it can not be read).")
    raw = decrypt(blob, password, rounds)
    try:
        doc = json.loads(zlib.decompress(raw).decode("utf-8"))
        node = doc["node"]
        if doc.get("v") != 1 or node.get("t") != "d":
            raise ValueError
        return str(doc["user"]), float(doc.get("made", 0)), node
    except Exception:
        raise BackupError("This backup is damaged inside (it opened, but its data is not valid).")


def node_ok(node, depth=0):
    """a restored folder is checked before it goes on the disk: only plain folders and text files, sane names"""
    if depth > 40 or not isinstance(node, dict) or node.get("t") not in ("d", "f"):
        return False
    if node["t"] == "f":
        return isinstance(node.get("d"), str)
    c = node.get("c")
    if not isinstance(c, dict):
        return False
    for k, v in c.items():
        if not k or "/" in k or "\\" in k or k in (".", "..") or len(k) > 255 or not node_ok(v, depth + 1):
            return False
    return True
