"""qsite - the website tools behind the Site app and the `publish` command.

* preview : serves the site on http://127.0.0.1:<port>/ (this computer only) and opens it in the browser
* export  : writes the site into a real folder on this computer
* publish : uploads the site to Cloudflare Pages ("Direct Upload") on a background thread, so the desktop never freezes

A site is a dict {"index.html": bytes, "css/site.css": bytes, ...}.  Quill OS files are text, so pictures and other binary
files come from an optional folder on the real computer (the "images folder"), which is added to the site as it is sent.
"""
import base64
import http.server
import json
import mimetypes
import os
import re
import socketserver
import struct
import tempfile
import threading
import urllib.error
import urllib.request
import uuid
import webbrowser

API = os.environ.get("QUILLOS_CF_API", "https://api.cloudflare.com/client/v4")
MAX_FILES = 5000
MAX_FILE = 25 * 1024 * 1024
MAX_ASSET_TOTAL = 200 * 1024 * 1024


# ----------------------------------------------------------------------------- BLAKE3 (Cloudflare names uploaded files by it)
_IV = [0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A, 0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19]
_PERM = [2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8]
_M = 0xFFFFFFFF
_START, _END, _PARENT, _ROOT = 1, 2, 4, 8


def _rotr(x, n):
    return ((x >> n) | (x << (32 - n))) & _M


def _compress(cv, block, counter, blen, flags):
    s = list(cv) + _IV[:4] + [counter & _M, (counter >> 32) & _M, blen, flags]
    m = list(block)

    def g(a, b, c, d, x, y):
        s[a] = (s[a] + s[b] + x) & _M
        s[d] = _rotr(s[d] ^ s[a], 16)
        s[c] = (s[c] + s[d]) & _M
        s[b] = _rotr(s[b] ^ s[c], 12)
        s[a] = (s[a] + s[b] + y) & _M
        s[d] = _rotr(s[d] ^ s[a], 8)
        s[c] = (s[c] + s[d]) & _M
        s[b] = _rotr(s[b] ^ s[c], 7)

    for r in range(7):
        g(0, 4, 8, 12, m[0], m[1]); g(1, 5, 9, 13, m[2], m[3])
        g(2, 6, 10, 14, m[4], m[5]); g(3, 7, 11, 15, m[6], m[7])
        g(0, 5, 10, 15, m[8], m[9]); g(1, 6, 11, 12, m[10], m[11])
        g(2, 7, 8, 13, m[12], m[13]); g(3, 4, 9, 14, m[14], m[15])
        if r < 6:
            m = [m[i] for i in _PERM]
    for i in range(8):
        s[i] ^= s[i + 8]
        s[i + 8] ^= cv[i]
    return s


def _chunk(data, index, root):
    """chaining value (8 words) of one chunk; for a root chunk the full 16-word output."""
    cv = list(_IV)
    nblocks = max(1, (len(data) + 63) // 64)
    for b in range(nblocks):
        blk = data[b * 64:(b + 1) * 64]
        blen = len(blk)
        words = list(struct.unpack("<16I", blk.ljust(64, b"\0")))
        fl = (_START if b == 0 else 0) | (_END if b == nblocks - 1 else 0)
        if root and b == nblocks - 1:
            fl |= _ROOT
        out = _compress(cv, words, index, blen, fl)
        cv = out[:8]
    return out if root else cv


def _tree(data, first, root):
    n = max(1, (len(data) + 1023) // 1024)
    if n == 1:
        return _chunk(data, first, root)
    left = 1 << ((n - 1).bit_length() - 1)
    lcv = _tree(data[:left * 1024], first, False)
    rcv = _tree(data[left * 1024:], first + left, False)
    out = _compress(_IV, lcv + rcv, 0, 64, _PARENT | (_ROOT if root else 0))
    return out if root else out[:8]


def blake3_hex(data):
    out = _tree(bytes(data), 0, True)
    return struct.pack("<8I", *out[:8]).hex()


def cf_hash(data, name):
    """The name Cloudflare Pages gives a file: BLAKE3(base64 of the file + its extension), first 32 hex characters."""
    ext = os.path.splitext(name)[1].lstrip(".")
    return blake3_hex((base64.b64encode(data).decode("ascii") + ext).encode("utf-8"))[:32]


# ----------------------------------------------------------------------------- gathering files
def merge_assets(site, assets_dir):
    """Adds the files of a real folder (pictures, fonts ...) to the site; the project's own files win."""
    if not assets_dir:
        return site
    root = os.path.abspath(os.path.expandvars(os.path.expanduser(str(assets_dir).strip().strip('"'))))
    if not os.path.isdir(root):
        raise ValueError("the images folder does not exist: " + root)
    total = 0
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if not d.startswith(".")]
        for fn in fns:
            if fn.startswith("."):
                continue
            full = os.path.join(dp, fn)
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            if rel in site:
                continue
            size = os.path.getsize(full)
            if size > MAX_FILE:
                raise ValueError("%s is larger than 25 MB (the Cloudflare limit)" % rel)
            total += size
            if total > MAX_ASSET_TOTAL or len(site) >= MAX_FILES:
                raise ValueError("the images folder is too big (limit 200 MB / %d files)" % MAX_FILES)
            with open(full, "rb") as f:
                site[rel] = f.read()
    return site


def clean_name(project):
    p = re.sub(r"[^a-z0-9-]+", "-", str(project).lower()).strip("-")[:58]
    return p or "my-site"


# ----------------------------------------------------------------------------- preview
class _Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


class Site:
    def __init__(self):
        self.lock = threading.Lock()
        self.state = {"state": "idle", "msg": "", "pct": 0, "url": "", "when": 0}
        self.server = None
        self.pdir = None
        self.port = 0
        self._cancel = False

    # ---- local copy / preview
    def write_tree(self, site, folder):
        for rel, data in site.items():
            dest = os.path.normpath(os.path.join(folder, *rel.split("/")))
            if not os.path.abspath(dest).startswith(os.path.abspath(folder)):
                continue
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            with open(dest, "wb") as f:
                f.write(data)

    def export(self, site, folder):
        folder = os.path.abspath(folder)
        os.makedirs(folder, exist_ok=True)
        self.write_tree(site, folder)
        return len(site)

    def preview(self, site, page="index.html"):
        if self.pdir is None:
            self.pdir = tempfile.mkdtemp(prefix="quillos_site_")
        for dp, dns, fns in os.walk(self.pdir):                    # start from a clean copy every time
            for fn in fns:
                try:
                    os.remove(os.path.join(dp, fn))
                except OSError:
                    pass
        self.write_tree(site, self.pdir)
        if self.server is None:
            pdir = self.pdir

            class H(_Quiet):
                def __init__(self, *a, **k):
                    super().__init__(*a, directory=pdir, **k)

            class S(socketserver.ThreadingMixIn, http.server.HTTPServer):
                daemon_threads = True

            self.server = S(("127.0.0.1", 0), H)
            self.port = self.server.server_address[1]
            threading.Thread(target=self.server.serve_forever, daemon=True).start()
        url = "http://127.0.0.1:%d/%s" % (self.port, page if page in site else "")
        try:
            webbrowser.open(url)
        except Exception:
            pass
        return url

    # ---- publishing
    def status(self):
        with self.lock:
            return dict(self.state)

    def _set(self, **kw):
        with self.lock:
            self.state.update(kw)

    def cancel(self):
        self._cancel = True

    def publish(self, site, account, project, token, branch="main"):
        self._cancel = False
        with self.lock:
            if self.state["state"] == "running":
                raise ValueError("a publish is already running")
            self.state = {"state": "running", "msg": "Starting...", "pct": 0, "url": "", "when": 0}
        if "index.html" not in site:
            self._set(state="error", msg="The site needs an index.html (the home page).")
            return
        t = threading.Thread(target=self._publish, args=(site, str(account).strip(), clean_name(project), str(token).strip(), branch), daemon=True)
        t.start()

    def _call(self, method, url, token, body=None, ctype="application/json"):
        if self._cancel:
            raise RuntimeError("Cancelled.")
        data = body
        if body is not None and ctype == "application/json":
            data = json.dumps(body).encode("utf-8")
        req = urllib.request.Request(url, data=data, method=method)
        req.add_header("Authorization", "Bearer " + token)
        if data is not None:
            req.add_header("Content-Type", ctype)
        req.add_header("User-Agent", "QuillOS-Site")
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
        except urllib.error.HTTPError as e:
            raw = e.read()
            try:
                js = json.loads(raw.decode("utf-8", "replace"))
                msgs = "; ".join(str(x.get("message", x)) for x in js.get("errors", []))
            except Exception:
                msgs = ""
            if e.code in (400, 401, 403) and ("uthenticat" in msgs or e.code != 400):
                msgs = (msgs + " " if msgs else "") + "(check that the API token was copied whole - a token, not the Global API Key - has 'Account > Cloudflare Pages > Edit', and that the Account ID belongs to the same account)"
            raise RuntimeError("Cloudflare said %d: %s" % (e.code, msgs or e.reason))
        except urllib.error.URLError as e:
            raise RuntimeError("cannot reach Cloudflare: %s" % (getattr(e, "reason", e)))
        try:
            return json.loads(raw.decode("utf-8"))
        except ValueError:
            raise RuntimeError("Cloudflare sent an answer that is not understood")

    def _publish(self, site, account, project, token, branch):
        try:
            if not account or not token:
                raise RuntimeError("Set the Account ID and API token first (S in the Site app, or 'publish setup').")
            if not re.fullmatch(r"[0-9a-fA-F]{32}", account):
                raise RuntimeError("The Account ID should be 32 letters/numbers (from the Cloudflare dashboard).")
            base = "%s/accounts/%s/pages/projects" % (API, account)
            self._set(msg="Checking the project '%s'..." % project, pct=5)
            sub = ""
            try:
                sub = (self._call("GET", "%s/%s" % (base, project), token).get("result") or {}).get("subdomain", "")
            except RuntimeError as e:
                if " 404" in str(e) or "8000007" in str(e) or "not found" in str(e).lower():
                    self._set(msg="Creating the project '%s'..." % project)
                    sub = (self._call("POST", base, token, {"name": project, "production_branch": branch}).get("result") or {}).get("subdomain", "")
                else:
                    raise
            self._set(msg="Getting upload permission...", pct=10)
            jwt = self._call("GET", "%s/%s/upload-token" % (base, project), token)["result"]["jwt"]
            manifest, files, special = {}, {}, {}
            for rel, data in site.items():
                if rel in ("_headers", "_redirects", "_routes.json", "_worker.js") or rel.startswith("functions/"):
                    if rel in ("_headers", "_redirects"):
                        special[rel] = data
                    continue
                h = cf_hash(data, rel)
                manifest["/" + rel] = h
                files[h] = (rel, data)
            self._set(msg="Checking which files are new...", pct=20)
            hashes = list(files)
            missing = self._call("POST", API + "/pages/assets/check-missing", jwt, {"hashes": hashes}).get("result", hashes)
            done = 0
            batch, size = [], 0
            todo = [h for h in hashes if h in set(missing)]
            for h in todo:
                rel, data = files[h]
                batch.append({"key": h, "value": base64.b64encode(data).decode("ascii"),
                              "metadata": {"contentType": mimetypes.guess_type(rel)[0] or "application/octet-stream"}, "base64": True})
                size += len(data)
                if size > 4 * 1024 * 1024 or len(batch) >= 50:
                    self._call("POST", API + "/pages/assets/upload", jwt, batch)
                    done += len(batch)
                    batch, size = [], 0
                    self._set(msg="Uploading %d of %d files..." % (done, len(todo)), pct=20 + int(60 * done / max(1, len(todo))))
            if batch:
                self._call("POST", API + "/pages/assets/upload", jwt, batch)
                done += len(batch)
            self._set(msg="Saving the file list...", pct=85)
            self._call("POST", API + "/pages/assets/upsert-hashes", jwt, {"hashes": hashes})
            self._set(msg="Creating the new version of the site...", pct=92)
            bound = uuid.uuid4().hex
            parts = []

            def field(name, value, fname=None):
                head = 'Content-Disposition: form-data; name="%s"' % name
                if fname:
                    head += '; filename="%s"' % fname
                parts.append(("--%s\r\n%s\r\n\r\n" % (bound, head)).encode() + (value if isinstance(value, bytes) else value.encode()) + b"\r\n")

            field("manifest", json.dumps(manifest))
            field("branch", branch)
            for name, data in special.items():
                field(name, data, name)
            parts.append(("--%s--\r\n" % bound).encode())
            res = self._call("POST", "%s/%s/deployments" % (base, project), token, b"".join(parts), "multipart/form-data; boundary=" + bound)
            if not res.get("success", True):
                raise RuntimeError("Cloudflare refused the new version: " + str(res.get("errors")))
            url = "https://" + (sub or project + ".pages.dev")
            self._set(state="done", msg="Published %d files." % len(site), pct=100, url=url)
        except Exception as e:                                                   # shown in the app, never crashes the OS
            m = str(e).replace(token, "***") if token else str(e)
            at = self.state.get("msg", "").rstrip(".")
            if m.startswith("Cancelled"):
                self._set(state="error", msg="Cancelled.")
            else:
                self._set(state="error", msg=(m + "  [while: " + at + "]")[:400])


def list_assets(assets_dir, limit=400):
    """Relative paths of the files in the images folder (for the Insert tool), pictures first."""
    if not assets_dir:
        return []
    root = os.path.abspath(os.path.expandvars(os.path.expanduser(str(assets_dir).strip().strip('"'))))
    out = []
    if not os.path.isdir(root):
        return out
    for dp, dns, fns in os.walk(root):
        dns[:] = sorted(d for d in dns if not d.startswith("."))
        for fn in sorted(fns):
            if not fn.startswith("."):
                out.append(os.path.relpath(os.path.join(dp, fn), root).replace(os.sep, "/"))
                if len(out) >= limit:
                    return out
    pics = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".ico", ".avif")
    out.sort(key=lambda n: (not n.lower().endswith(pics), n.lower()))
    return out
