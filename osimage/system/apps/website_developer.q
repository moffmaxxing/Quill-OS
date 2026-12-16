# name: Website Developer
# icon: W
# group: WRITE & PROGRAM
# version: 1.0
# size: 100x33
# desc: Build a website: edit its files, preview it, publish it to Cloudflare Pages

let root = ""
let proj = ""
let view = "projects"          # projects | files | settings
let items = []
let sel = 0
let top = 0
let msg = ""
let msg_kind = "ok"
let mode = "list"              # list | prompt | confirm
let plabel = ""
let ptext = ""
let pmode = ""
let pmask = false
let btns = []                  # clickable buttons drawn this frame: [x, y, w, key]
let cfg = {}
let was_running = false
let spin = 0
let frames = 0

fn say(text, kind) { msg = text msg_kind = kind }

fn folder() { return root + "/" + proj }

fn init(args) {
    root = "/home/" + os_user() + "/sites"
    if not fs_isdir(root) { os_try(fs_mkdir, [root]) }
    cfg = os_site_config()
    refresh()
    if len(items) == 0 { say("Press N to create your first website.", "dim") }
}

fn safe_name(s) {
    let out = ""
    for c in str_trim(s) {
        let o = ord(c)
        if (o >= 48 and o <= 57) or (o >= 65 and o <= 90) or (o >= 97 and o <= 122) or c == "-" or c == "_" { out = out + c }
        else if c == " " { out = out + "-" }
    }
    return out
}

fn walk(dir, rel, out) {
    let names = os_try(fs_list, [dir])
    if not names["ok"] { return nil }
    for n in names["value"] {
        if len(out) >= 400 { return nil }
        if not str_starts(n, ".") {
            if str_ends(n, "/") { walk(dir + "/" + slice(n, 0, len(n) - 1), rel + n, out) }
            else { push(out, rel + n) }
        }
    }
}

fn refresh() {
    items = []
    if view == "projects" {
        let names = os_try(fs_list, [root])
        if names["ok"] {
            for n in names["value"] {
                if str_ends(n, "/") { push(items, slice(n, 0, len(n) - 1)) }
            }
        }
    } else if view == "files" {
        walk(folder(), "", items)
    }
    if sel >= len(items) { sel = max(0, len(items) - 1) }
}

# ------------------------------------------------------------------ starter files
fn html_page(title) {
    return join(["<!DOCTYPE html>", "<html lang='en'>", "<head>", "  <meta charset='utf-8'>",
        "  <meta name='viewport' content='width=device-width, initial-scale=1'>",
        "  <title>" + title + "</title>", "  <link rel='stylesheet' href='style.css'>", "</head>", "<body>",
        "  <header><h1>" + title + "</h1></header>", "  <main>", "    <p>Welcome! Edit this page in Quill OS, then press P to preview it and U to publish it.</p>",
        "  </main>", "  <script src='script.js'></script>", "</body>", "</html>", ""], "\n")
}

fn starter(name) {
    let low = lower(name)
    let base = name
    if str_ends(low, ".html") or str_ends(low, ".htm") { return html_page(name) }
    if str_ends(low, ".css") { return "/* styles */\nbody {\n    font-family: sans-serif;\n    margin: 0;\n    padding: 1rem;\n}\n" }
    if str_ends(low, ".js") { return "// scripts\nconsole.log('hello');\n" }
    return ""
}

fn ensure_dirs(path) {
    let parts = split(path, "/")
    let cur = ""
    let i = 1
    while i < len(parts) - 1 {
        cur = cur + "/" + parts[i]
        if not fs_isdir(cur) { fs_mkdir(cur) }
        i = i + 1
    }
}

fn make_project(name) {
    let n = safe_name(name)
    if n == "" { say("Type a name using letters, numbers and dashes.", "err") return nil }
    if fs_exists(root + "/" + n) { say("A site called " + n + " already exists.", "err") return nil }
    let r = os_try(fs_mkdir, [root + "/" + n])
    if not r["ok"] { say("Cannot create it: " + r["error"], "err") return nil }
    fs_write(root + "/" + n + "/index.html", html_page(n))
    fs_write(root + "/" + n + "/style.css", "body {\n    font-family: sans-serif;\n    max-width: 40rem;\n    margin: 2rem auto;\n    padding: 0 1rem;\n    line-height: 1.5;\n}\n")
    fs_write(root + "/" + n + "/script.js", "// your scripts go here\n")
    proj = n
    view = "files"
    sel = 0
    top = 0
    refresh()
    say("Created " + n + ". Select a file and press Enter to edit it.", "ok")
}

fn make_file(name) {
    let n = str_trim(name)
    if n == "" { say("Cancelled", "dim") return nil }
    if str_starts(n, "/") or str_find(n, "..", 0) >= 0 or str_find(n, "\\", 0) >= 0 { say("Use a simple name like about.html or css/site.css", "err") return nil }
    if str_find(n, ".", 0) < 0 { n = n + ".html" }
    let p = folder() + "/" + n
    if fs_exists(p) { say(n + " already exists.", "err") return nil }
    let r = os_try(ensure_dirs, [p])
    let w = os_try(fs_write, [p, starter(n)])
    if not w["ok"] { say("Cannot create it: " + w["error"], "err") return nil }
    refresh()
    os_launch("/system/apps/editor.q", [p])
}

# ------------------------------------------------------------------ actions
fn do_preview() {
    let r = os_try(os_site_preview, [folder()])
    if r["ok"] { say("Preview opened in your browser: " + r["value"] + "   (press P again after editing)", "ok") }
    else { say(r["error"], "err") }
}

fn do_publish() {
    let r = os_try(os_site_publish, [folder()])
    if r["ok"] { say("Publishing...", "ok") os_busy(2) was_running = true }
    else { say(r["error"], "err") snd_event("error") }
}

fn do_export(real) {
    let r = os_try(os_site_export, [folder(), real])
    if r["ok"] { say("Copied " + str(r["value"][0]) + " files to " + r["value"][1], "ok") }
    else { say(r["error"], "err") }
}

fn ask(label, text, kind, mask) {
    mode = "prompt"
    plabel = label
    ptext = text
    pmode = kind
    pmask = mask
}

fn finish_prompt() {
    let v = ptext
    let kind = pmode
    mode = "list"
    pmask = false
    if kind == "newproj" { make_project(v) }
    else if kind == "newfile" { make_file(v) }
    else if kind == "export" { do_export(v) }
    else if kind == "account" {
        os_try(os_site_set, ["account", v])
        cfg = os_site_config()
        say("Account ID saved.", "ok")
    } else if kind == "token" {
        os_try(os_site_set, ["token", v])
        cfg = os_site_config()
        say("API token saved in your home folder (.site_config).", "ok")
    } else if kind == "assets" {
        os_try(os_site_set, ["assets", v])
        cfg = os_site_config()
        if str_trim(v) == "" { say("Images folder cleared.", "ok") } else { say("Images folder set.", "ok") }
    }
}

fn prompt_key(k) {
    if k == "enter" { finish_prompt() }
    else if k == "esc" { mode = "list" pmask = false say("Cancelled", "dim") }
    else if k == "backspace" { if len(ptext) > 0 { ptext = slice(ptext, 0, len(ptext) - 1) } }
    else if k == "ctrl-u" { ptext = "" }
    else if k == "ctrl-v" { ptext = ptext + str_trim(split(os_clip_get(), "\n")[0]) }
    else if len(k) == 1 and ord(k) >= 32 and len(ptext) < 200 { ptext = ptext + k }
}

fn open_item() {
    if len(items) == 0 { return nil }
    if view == "projects" {
        proj = items[sel]
        view = "files"
        sel = 0
        top = 0
        refresh()
        say("", "dim")
    } else if view == "files" {
        os_launch("/system/apps/editor.q", [folder() + "/" + items[sel]])
    }
}

fn go_back() {
    if view == "files" { view = "projects" sel = 0 top = 0 proj = "" refresh() say("", "dim") return nil }
    if view == "settings" { view = "files" sel = 0 top = 0 refresh() return nil }
    return "close"
}

fn key_action(k) {
    if mode == "confirm" {
        mode = "list"
        if k == "y" {
            let r = os_try(fs_rm, [folder() + "/" + items[sel]])
            if r["ok"] { say("Deleted.", "ok") refresh() } else { say(r["error"], "err") }
        } else { say("Cancelled", "dim") }
        return nil
    }
    if view == "settings" {
        if k == "a" { ask("Cloudflare Account ID:", "", "account", false) }
        else if k == "t" { ask("Cloudflare API token (hidden):", "", "token", true) }
        else if k == "i" { ask("Images folder on this computer (blank = none):", cfg["assets"], "assets", false) }
        else if k == "c" { os_try(os_site_set, ["token", ""]) cfg = os_site_config() say("Token removed.", "ok") }
        else if k == "esc" or k == "backspace" { return go_back() }
        return nil
    }
    if k == "esc" { return go_back() }
    if k == "up" { sel = max(0, sel - 1) }
    else if k == "down" { sel = min(len(items) - 1, sel + 1) }
    else if k == "pageup" { sel = max(0, sel - 10) }
    else if k == "pagedown" { sel = max(0, min(len(items) - 1, sel + 10)) }
    else if k == "home" { sel = 0 }
    else if k == "end" { sel = max(0, len(items) - 1) }
    else if k == "enter" or k == "e" { open_item() }
    else if k == "backspace" { return go_back() }
    else if k == "n" {
        if view == "projects" { ask("New website name:", "", "newproj", false) }
        else { ask("New file name (for example about.html or css/extra.css):", "", "newfile", false) }
    }
    else if view == "files" {
        if k == "p" { do_preview() }
        else if k == "u" { do_publish() }
        else if k == "x" { ask("Copy the site to this folder on your computer:", "%USERPROFILE%\\Documents\\Quill\\Sites\\" + proj, "export", false) }
        else if k == "s" { view = "settings" }
        else if k == "delete" or k == "d" {
            if len(items) > 0 { mode = "confirm" say("Delete " + items[sel] + " ?  Y = yes, any other key = no", "warn") }
        }
    }
    return nil
}

fn event(ev) {
    if os_site_status()["state"] == "running" {
        if ev["type"] == "key" and ev["key"] == "esc" { os_site_cancel() say("Cancelling...", "warn") }
        return nil
    }
    if ev["type"] == "wheel" { sel = max(0, min(len(items) - 1, sel + ev["delta"] * 3)) return nil }
    if ev["type"] == "click" {
        if mode != "list" { return nil }
        for b in btns {
            if ev["y"] == b[1] and ev["x"] >= b[0] and ev["x"] < b[0] + b[2] { return key_action(b[3]) }
        }
        if view == "settings" {
            if ev["y"] == 3 { return key_action("a") }
            if ev["y"] == 4 { return key_action("t") }
            if ev["y"] == 5 { return key_action("i") }
            return nil
        }
        let row = top + ev["y"] - 2
        if ev["y"] >= 2 and row >= 0 and row < len(items) {
            if row == sel { open_item() } else { sel = row }
        }
        return nil
    }
    if ev["type"] != "key" { return nil }
    let k = ev["key"]
    if mode == "prompt" { prompt_key(k) return nil }
    if k != "ctrl-v" { k = lower(k) }
    let r = key_action(k)
    refresh()
    return r
}

fn tick() {
    frames = frames + 1
    let st = os_site_status()
    if st["state"] == "running" { say(st["msg"] + "  " + str(st["pct"]) + "%", "ok") was_running = true }
    else if was_running {
        was_running = false
        os_busy(false)
        if st["state"] == "done" { say(st["msg"] + "  Your site: " + st["url"], "ok") snd_event("ok") }
        else if st["state"] == "error" { say(st["msg"], "err") snd_event("error") }
    }
    if frames % 60 == 0 and mode == "list" { refresh() }
}

# ------------------------------------------------------------------ drawing
fn colour(t, kind) {
    if kind == "err" { return t["err"] }
    if kind == "warn" { return t["warn"] }
    if kind == "dim" { return t["dim"] }
    return t["ok"]
}

fn button(t, x, y, label, key) {
    let txt = " " + label + " "
    win_text(x, y, txt, t["selfg"], t["sel"])
    push(btns, [x, y, len(txt), key])
    return x + len(txt) + 1
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    btns = []
    win_rect(0, 0, w, h, t["bg"])
    win_rect(0, 0, w, 1, t["accent"])
    let head = " Websites"
    if view == "files" { head = " Website: " + proj + "      (publishes to " + os_site_project(folder()) + ".pages.dev)" }
    if view == "settings" { head = " Cloudflare settings" }
    win_text(0, 0, slice(head, 0, w), t["titlefg"], t["accent"])
    if view == "settings" {
        draw_settings(t, w, h)
    } else {
        let rows = h - 10
        if sel < top { top = sel }
        if sel >= top + rows { top = sel - rows + 1 }
        let y = 0
        while y < rows {
            let i = top + y
            if i < len(items) {
                let label = items[i]
                if view == "projects" { label = label + "/" }
                if i == sel { win_rect(0, y + 2, w, 1, t["sel"]) win_text(2, y + 2, slice(label, 0, w - 4), t["selfg"], t["sel"]) }
                else { win_text(2, y + 2, slice(label, 0, w - 4), t["fg"], t["bg"]) }
            }
            y = y + 1
        }
        if len(items) == 0 {
            if view == "projects" { win_text(2, 3, "No websites yet.  Press N to make one.", t["dim"], t["bg"]) }
            else { win_text(2, 3, "This site has no files.  Press N to add one.", t["dim"], t["bg"]) }
        }
    }
    let by = h - 7
    win_rect(0, by - 1, w, 1, t["panel"])
    if view == "files" {
        let acct = "not set"
        if cfg["account"] != "" { acct = "set" }
        let tok = "not saved"
        if cfg["has_token"] { tok = "saved" }
        let img = "none"
        if cfg["assets"] != "" { img = cfg["assets"] }
        win_text(1, by - 1, slice("Cloudflare: account " + acct + ", token " + tok + "     Images folder: " + img + "     (S = change)", 0, w - 2), t["dim"], t["panel"])
    } else if view == "projects" {
        win_text(1, by - 1, "Sites live in " + root, t["dim"], t["panel"])
    }
    let x = 1
    if mode == "list" and view == "projects" {
        x = button(t, x, by + 3, "N New site", "n")
        x = button(t, x, by + 3, "Enter Open", "enter")
        x = button(t, x, by + 3, "Esc Close", "esc")
    } else if mode == "list" and view == "files" {
        x = button(t, x, by + 3, "N New file", "n")
        x = button(t, x, by + 3, "Enter Edit", "enter")
        x = button(t, x, by + 3, "P Preview", "p")
        x = button(t, x, by + 3, "U Publish", "u")
        x = button(t, x, by + 3, "X Copy to PC", "x")
        x = button(t, x, by + 3, "S Settings", "s")
        x = button(t, x, by + 3, "D Delete", "d")
        x = button(t, x, by + 3, "Esc Back", "esc")
    } else if mode == "list" and view == "settings" {
        x = button(t, x, by + 3, "Esc Back", "esc")
    }
    if mode == "prompt" {
        win_rect(0, h - 2, w, 2, t["panel"])
        win_text(1, h - 2, slice(plabel, 0, w - 2), t["accent"], t["panel"])
        let shown = ptext
        if pmask { shown = str_rep("*", len(ptext)) }
        if len(shown) > w - 4 { shown = slice(shown, len(shown) - (w - 4)) }
        win_text(1, h - 1, shown + "_", t["fg"], t["panel"])
    } else {
        win_text(1, h - 1, slice(msg, 0, w - 2), colour(t, msg_kind), t["bg"])
    }
    let st = os_site_status()
    if st["state"] == "running" { draw_progress(t, w, h, st) }
}

# the progress window (same look as the terminal's): a green bar, Esc cancels
fn draw_progress(t, w, h, st) {
    let bw = max(24, min(w - 4, 56))
    let bh = 8
    let x = max(0, floor((w - bw) / 2))
    let y = max(0, floor((h - bh) / 2))
    win_rect(x, y, bw, bh, t["bg"])
    win_text(x, y, "┌" + str_rep("─", bw - 2) + "┐", t["border"], t["bg"])
    win_text(x, y + bh - 1, "└" + str_rep("─", bw - 2) + "┘", t["border"], t["bg"])
    let i = 1
    while i < bh - 1 {
        win_text(x, y + i, "│", t["border"], t["bg"])
        win_text(x + bw - 1, y + i, "│", t["border"], t["bg"])
        i = i + 1
    }
    win_rect(x + 1, y, bw - 2, 1, t["accent"])
    win_text(x + 2, y, slice(" Publishing " + proj + " ", 0, bw - 4), t["selfg"], t["accent"])
    let d = st["msg"]
    if len(d) > bw - 6 { d = slice(d, 0, bw - 9) + "..." }
    win_text(x + 3, y + 2, d, t["fg"], t["bg"])
    let inner = bw - 12
    let filled = floor(inner * st["pct"] / 100)
    win_rect(x + 3, y + 4, inner, 1, "#404040")
    if filled > 0 { win_rect(x + 3, y + 4, filled, 1, "#00c800") }
    win_text(x + 4 + inner, y + 4, str_rjust(str(st["pct"]) + "%", 4), t["fg"], t["bg"])
    win_text(x + 3, y + 6, "Esc cancels", t["dim"], t["bg"])
}

fn draw_settings(t, w, h) {
    win_text(2, 2, "Click a line or press its key.", t["dim"], t["bg"])
    let acct = cfg["account"]
    if acct == "" { acct = "(not set)" }
    let tok = "(not saved)"
    if cfg["has_token"] { tok = "saved  (press C to remove it)" }
    let img = cfg["assets"]
    if img == "" { img = "(none)" }
    win_text(2, 3, "A  Account ID:     " + acct, t["fg"], t["bg"])
    win_text(2, 4, "T  API token:      " + tok, t["fg"], t["bg"])
    win_text(2, 5, "I  Images folder:  " + img, t["fg"], t["bg"])
    win_text(2, 7, "Account ID: Cloudflare dashboard > Workers & Pages (shown on the right).", t["dim"], t["bg"])
    win_text(2, 8, "API token:  My Profile > API Tokens > Create Token > Custom: Account > Cloudflare Pages > Edit.", t["dim"], t["bg"])
    win_text(2, 9, "The token is kept in /home/" + os_user() + "/.site_config on the virtual disk (not encrypted).", t["warn"], t["bg"])
    win_text(2, 11, "Images folder: a normal folder on this computer. Its files (pictures, fonts) are added to the site", t["dim"], t["bg"])
    win_text(2, 12, "when you preview or publish, because Quill OS files can only hold text.", t["dim"], t["bg"])
}
