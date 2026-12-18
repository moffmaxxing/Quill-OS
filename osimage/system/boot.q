# ============================================================================
#  QUILL OS  -  boot, login and desktop.  Written in Quill.
#  This file lives in /system (read-only) and is loaded fresh on every start.
# ============================================================================

let THEMES = {
    "templeos": {"desk": "#0000AA", "bg": "#0000AA", "fg": "#FFFFFF", "panel": "#0000AA", "accent": "#FFFF55",
                 "dim": "#55FFFF", "sel": "#FFFF55", "selfg": "#0000AA", "ok": "#55FF55", "warn": "#FFFF55",
                 "err": "#FF5555", "title": "#FFFF55", "titlefg": "#0000AA", "inactive": "#555555",
                 "task": "#0000AA", "taskfg": "#FFFFFF", "border": "#FFFFFF"},
    "classic": {"desk": "#008080", "bg": "#AAAAAA", "fg": "#000000", "panel": "#ffffff", "accent": "#00AAAA",
                "dim": "#555555", "sel": "#00AAAA", "selfg": "#ffffff", "ok": "#006000", "warn": "#806000",
                "err": "#b00000", "title": "#00AAAA", "titlefg": "#ffffff", "inactive": "#808080",
                "task": "#AAAAAA", "taskfg": "#000000", "border": "#000000"},
    "dark": {"desk": "#1e1e2e", "bg": "#252535", "fg": "#d4d4d4", "panel": "#1b1b28", "accent": "#569cd6",
             "dim": "#808080", "sel": "#264f78", "selfg": "#ffffff", "ok": "#55ff55", "warn": "#ffff55",
             "err": "#ff5555", "title": "#3a3d6e", "titlefg": "#ffffff", "inactive": "#2f2f3f",
             "task": "#14141e", "taskfg": "#d4d4d4", "border": "#569cd6"},
    "amber": {"desk": "#000000", "bg": "#100800", "fg": "#ffb000", "panel": "#000000", "accent": "#ffd060",
              "dim": "#a06000", "sel": "#ffb000", "selfg": "#000000", "ok": "#ffd060", "warn": "#ffe080",
              "err": "#ff6030", "title": "#ffb000", "titlefg": "#000000", "inactive": "#503000",
              "task": "#201000", "taskfg": "#ffb000", "border": "#ffb000"}
}
let T = THEMES["templeos"]
let COLS = 100
let ROWS = 34

let GLYPHS = {
    "Q": [" ### ", "#   #", "# # #", "#  ##", " ####"],
    "U": ["#   #", "#   #", "#   #", "#   #", " ### "],
    "I": ["#####", "  #  ", "  #  ", "  #  ", "#####"],
    "L": ["#    ", "#    ", "#    ", "#    ", "#####"],
    "O": [" ### ", "#   #", "#   #", "#   #", " ### "],
    "S": [" ####", "#    ", " ### ", "    #", "#### "],
    " ": ["  ", "  ", "  ", "  ", "  "]
}

fn set_theme(name) {
    let n = name
    if not has(THEMES, n) { n = "templeos" }
    T = THEMES[n]
    sys_set_theme(T)
    os_cfg_set("theme", n)
}

fn refresh_size() {
    let sz = ui_size()
    COLS = sz[0]
    ROWS = sz[1]
}

# ---------------------------------------------------------------- boot screen ------
fn draw_logo(top) {
    let word = "QUILL OS"
    let width = 0
    for ch in word { width = width + len(GLYPHS[ch][0]) + 1 }
    let x0 = floor((COLS - width) / 2)
    for row in range(0, 5) {
        let x = x0
        for ch in word {
            let g = GLYPHS[ch][row]
            let line = ""
            for c in g {
                if c == "#" { line = line + "█" } else { line = line + " " }
            }
            ui_text(x, top + row, line, T["accent"], T["desk"])
            x = x + len(g) + 1
        }
    }
}

fn splash() {
    snd_event("boot")
    refresh_size()
    ui_rect(0, 0, COLS, ROWS, T["desk"])
    draw_logo(5)
    let msg = "version " + os_version() + "  -  written in Quill"
    ui_text(floor((COLS - len(msg)) / 2), 11, msg, T["dim"], T["desk"])
    let steps = [
        "Starting the kernel",
        "Mounting /system (read-only)",
        "Mounting the virtual disk",
        "Checking the disk image",
        "Loading the window manager",
        "Starting services"
    ]
    let usage = fs_usage()
    let i = 0
    for s in steps {
        let line = "[ OK ] " + s
        if i == 3 { line = line + "  (" + str(floor(usage["used"] / 1024)) + " KB used of " + str(floor(usage["limit"] / 1048576)) + " MB)" }
        ui_text(floor(COLS / 2) - 26, 14 + i, line, T["ok"], T["desk"])
        let bar = str_rep("█", floor((i + 1) * 40 / len(steps))) + str_rep("░", 40 - floor((i + 1) * 40 / len(steps)))
        ui_text(floor((COLS - 40) / 2), 22, bar, T["accent"], T["desk"])
        ui_flush()
        let ev = ui_wait(220)
        i = i + 1
    }
    ui_wait(300)
}

# ---------------------------------------------------------------- text prompt screen ------
# Cuts a text into lines that fit `width` columns (long words are broken), so nothing runs over the edge of a box.
fn wrap_text(text, width) {
    let w = max(4, width)
    let lines = []
    let cur = ""
    for word in split(str(text), " ") {
        let wd = word
        while len(wd) > w {
            if cur != "" { push(lines, cur) cur = "" }
            push(lines, slice(wd, 0, w))
            wd = slice(wd, w, len(wd))
        }
        if cur == "" { cur = wd }
        else if len(cur) + 1 + len(wd) <= w { cur = cur + " " + wd }
        else { push(lines, cur) cur = wd }
    }
    if cur != "" { push(lines, cur) }
    if len(lines) == 0 { push(lines, "") }
    return lines
}

fn box_width() {
    refresh_size()
    return max(24, min(COLS - 4, 64))
}

fn centered_box(title, h) {
    refresh_size()
    ui_rect(0, 0, COLS, ROWS, T["desk"])
    draw_logo(2)
    let w = box_width()
    let x = floor((COLS - w) / 2)
    let y = 10
    ui_rect(x, y, w, h, T["bg"])
    ui_text(x - 1, y - 1, "┌" + str_rep("─", w) + "┐", T["border"], T["bg"])
    ui_text(x - 1, y + h, "└" + str_rep("─", w) + "┘", T["border"], T["bg"])
    for i in range(0, h) {
        ui_text(x - 1, y + i, "│", T["border"], T["bg"])
        ui_text(x + w, y + i, "│", T["border"], T["bg"])
    }
    ui_rect(x, y, w, 1, T["title"])
    ui_text(x + 2, y, slice(title, 0, w - 4), T["titlefg"], T["title"])
    return [x, y, w]
}

# returns the typed text, or nil if Esc was pressed
fn ask_text(title, label, initial, secret, note) {
    let text = initial
    let msg = ""
    while true {
        let tw = box_width() - 4
        let ll = wrap_text(label, tw)
        let nl = []
        if note != "" { nl = wrap_text(note, tw) }
        let h = len(ll) + 6
        if len(nl) > 0 { h = h + len(nl) + 1 }
        let box = centered_box(title, h)
        let x = box[0]
        let y = box[1]
        let w = box[2]
        let ry = y + 2
        for ln in ll {
            ui_text(x + 2, ry, ln, T["fg"], T["bg"])
            ry = ry + 1
        }
        ui_rect(x + 2, ry, w - 4, 1, T["sel"])
        let shown = text
        if secret { shown = str_rep("*", len(text)) }
        shown = shown + "_"
        if len(shown) > w - 6 { shown = slice(shown, len(shown) - (w - 6), len(shown)) }
        ui_text(x + 3, ry, shown, T["selfg"], T["sel"])
        ry = ry + 2
        for ln in nl {
            ui_text(x + 2, ry, ln, T["dim"], T["bg"])
            ry = ry + 1
        }
        ui_text(x + 2, y + h - 2, "Enter = OK     Esc = back", T["dim"], T["bg"])
        ui_flush()
        let ev = ui_wait(1000)
        if ev != nil and ev["type"] == "key" {
            let k = ev["key"]
            if k == "enter" { return text }
            else if k == "esc" { return nil }
            else if k == "backspace" { if len(text) > 0 { text = slice(text, 0, len(text) - 1) } }
            else if k == "ctrl-v" {
                let clip = str_trim(split(os_clip_get(), "\n")[0])
                if len(text) + len(clip) <= 60 { text = text + clip }
            }
            else if len(k) == 1 and len(text) < 40 { text = text + k }
        }
    }
}

fn message_screen(title, text) {
    let ml = wrap_text(text, box_width() - 4)
    let box = centered_box(title, len(ml) + 6)
    let my = box[1] + 2
    for ln in ml {
        ui_text(box[0] + 2, my, ln, T["fg"], T["bg"])
        my = my + 1
    }
    ui_text(box[0] + 2, my + 1, "Press any key", T["dim"], T["bg"])
    ui_flush()
    let waiting = true
    while waiting {
        let ev = ui_wait(1000)
        if ev != nil and ev["type"] == "key" { waiting = false }
    }
}

# ---------------------------------------------------------------- accounts ------
fn read_users() {
    let out = []
    if fs_exists("/systemconfig/passwd") {
        for line in split(fs_read("/systemconfig/passwd"), "\n") {
            let p = split(line, ":")
            if len(p) >= 2 { push(out, {"name": p[0], "hash": p[1]}) }
        }
    }
    return out
}

fn find_user(name) {
    for u in read_users() {
        if lower(u["name"]) == lower(name) { return u }
    }
    return nil
}

fn clean_name(s) {
    let out = ""
    for c in lower(s) {
        if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c == "_" or c == "-" { out = out + c }
    }
    return out
}

fn add_user(name, pass) {
    let r = user_add(name, pass)
    if not r["ok"] { message_screen("Accounts", r["error"]) return nil }
    return r["name"]
}

fn ask_new_password(heading, label) {
    let pass = ""
    let done = false
    while not done {
        let p1 = ask_text(heading, label, "", true, "")
        if p1 == nil { p1 = "" }
        if p1 == "" { done = true }
        else {
            let p2 = ask_text(heading, "Type the password again:", "", true, "")
            if p2 == p1 { pass = p1 done = true }
            else { message_screen("Password", "The two passwords were different.") }
        }
    }
    return pass
}

# The "System" account is the system administrator. Every system gets one (also systems made before it existed).
fn ensure_system() {
    if find_user("system") == nil {
        message_screen("System administrator account", "Quill OS has a System account. It manages users, passwords and system settings.")
        let pass = ask_new_password("System administrator account", "Choose a password for System (leave empty for none):")
        add_user("System", pass)
        sys_sync()
    }
    ensure_key()
}

# The recovery key: needed to change the System password. A new installation (or one that has none yet) gets one.
fn ensure_key() {
    if not sys_key_exists() {
        sys_key_new()
        sys_sync()
    }
    if key_pending() != "" { key_screen(key_pending()) }
}

# Shows the key once. It cannot be closed until the key has been copied to the clipboard with the button.
fn key_screen(key) {
    let copied = false
    let note = ""
    let notecolor = T["ok"]
    while true {
        let tw = box_width() - 4
        let intro = wrap_text("This key is needed to change the System password. It is shown ONLY ONCE - copy it and paste it somewhere safe.", tw)
        let kl = wrap_text(key, tw - 2)
        let nl = []
        if note != "" { nl = wrap_text(note, tw) }
        let h = len(intro) + len(kl) + len(nl) + 9
        if len(nl) == 0 { h = h - 1 }
        let box = centered_box("System recovery key", h)
        let x = box[0]
        let y = box[1]
        let w = box[2]
        let ry = y + 2
        for ln in intro {
            ui_text(x + 2, ry, ln, T["fg"], T["bg"])
            ry = ry + 1
        }
        ry = ry + 1
        ui_rect(x + 2, ry, w - 4, len(kl) + 2, T["panel"])
        let ky = ry + 1
        for ln in kl {
            ui_text(x + floor((w - len(ln)) / 2), ky, ln, T["accent"], T["panel"])
            ky = ky + 1
        }
        ry = ry + len(kl) + 3
        let label = "[ Copy key to clipboard ]"
        let bx = x + floor((w - len(label)) / 2)
        let by = ry
        ui_text(bx, by, label, T["selfg"], T["sel"])
        ry = ry + 2
        for ln in nl {
            ui_text(x + 2, ry, ln, notecolor, T["bg"])
            ry = ry + 1
        }
        if len(nl) > 0 { ry = ry + 1 }
        let cl = "[ Continue ]"
        let cx = x + floor((w - len(cl)) / 2)
        let cy = ry
        if copied { ui_text(cx, cy, cl, T["selfg"], T["sel"]) }
        else { ui_text(x + 2, cy, "Continue unlocks after you copy the key.", T["dim"], T["bg"]) }
        ui_flush()
        let ev = ui_wait(1000)
        let do_copy = false
        if ev != nil and ev["type"] == "click" {
            if ev["y"] == by and ev["x"] >= bx and ev["x"] < bx + len(label) { do_copy = true }
            else if copied and ev["y"] == cy and ev["x"] >= cx and ev["x"] < cx + len(cl) { break }
        } else if ev != nil and ev["type"] == "key" {
            let k = lower(ev["key"])
            if k == "c" { do_copy = true }
            else if k == "enter" {
                if copied { break } else { do_copy = true }
            }
        }
        if do_copy {
            let ok = os_clip_set(key)
            copied = true
            if ok { note = "Copied! Paste it somewhere safe now." notecolor = T["ok"] }
            else { note = "The clipboard is not reachable - write the key down!" notecolor = T["err"] }
        }
    }
    key_ack()
    sys_sync()
}

fn setup() {
    ensure_system()
    let name = ""
    while name == "" {
        let guess = clean_name(host_username())
        if guess == "" or guess == "system" { guess = "user" }
        let r = ask_text("Welcome to Quill OS", "Create your own account - user name:", guess, false, "Letters, numbers, - and _ only.")
        if r != nil { name = clean_name(r) }
        if name == "system" {
            message_screen("Accounts", "The name System is reserved.")
            name = ""
        }
    }
    let pass = ask_new_password("Welcome to Quill OS", "Password (leave empty for none):")
    let made = add_user(name, pass)
    if made != nil { os_cfg_set("last_user", made) }
    sys_sync()
}

# "Forgot my password": System or an administrator types THEIR password, then the user chooses a new one.
# For the System account the recovery key is needed too, and a new key is made.
fn forgot_password() {
    let t = ask_text("Forgot my password", "Whose password was forgotten? (user name)", "", false, "Esc = back")
    if t == nil { return nil }
    let plan = sys_reset_plan(clean_name(t))
    if not plan["ok"] { snd_event("error") message_screen("Forgot my password", plan["error"]) return nil }
    let target = plan["name"]
    let an = ""
    let ap = ""
    if plan["need_auth"] {
        let who = "System or an administrator must type their own name and password."
        if plan["auth_system_only"] { who = "Only System can reset an administrator's password. System: type your name and password." }
        message_screen("Forgot my password", who)
        let a = ask_text("Forgot my password", "Name of System / the administrator:", "", false, "Esc = back")
        if a == nil { return nil }
        an = clean_name(a)
        let p = ask_text("Forgot my password", "Password for " + an + ":", "", true, "Esc = back")
        if p == nil { return nil }
        ap = p
    }
    let key = ""
    if plan["need_key"] {
        let k = ask_text("Forgot my password", "Recovery key for the System account:", "", false, "The key you copied when it was made. Esc = back")
        if k == nil { return nil }
        key = k
    }
    let chk = sys_reset_check(target, an, ap, key)
    if not chk["ok"] {
        snd_event("error")
        message_screen("Forgot my password", chk["error"])
        return nil
    }
    let np = ask_new_password("New password for " + target, "Choose a new password for " + target + " (empty for none):")
    let r = sys_reset_password(target, an, ap, np, key)
    if not r["ok"] {
        snd_event("error")
        message_screen("Forgot my password", r["error"])
        return nil
    }
    snd_event("ok")
    message_screen("Forgot my password", "The password for " + r["name"] + " has been changed.")
    if key_pending() != "" { key_screen(key_pending()) }
    return nil
}

fn login() {
    let last = os_cfg_get("last_user", "")
    while true {
        let n = ask_text("Quill OS login", "User name:", last, false, "Forgot a password? Type ?   Esc = shut down or restart")
        if n != nil and (n == "?" or lower(n) == "forgot") and find_user("forgot") == nil {
            forgot_password()
        } else if n == nil {
            let p = ask_text("Power", "Type S to shut down or R to restart:", "", false, "")
            if p != nil and lower(p) == "s" { sys_shutdown() }
            if p != nil and lower(p) == "r" { sys_reboot() }
        } else {
            let u = find_user(clean_name(n))
            if u == nil { snd_event("error") message_screen("Login", "There is no user called '" + n + "'.") }
            else {
                if u["hash"] == "" { return u["name"] }
                let p = ask_text("Quill OS login", "Password for " + u["name"] + ":", "", true, "")
                if p != nil {
                    if os_hash(p) == u["hash"] { return u["name"] }
                    snd_event("error")
                    message_screen("Login", "Wrong password.  (Forgot it? Type ?  as the user name.)")
                }
            }
        }
    }
}

# ---------------------------------------------------------------- full-screen apps ------
# One app fills the screen at a time. Apps you start from the command line are stacked on top of it;
# F12 (or the Exit button) closes the top app and returns to the one below. The bottom one is the command line.
let stack = []
let notice = ""
let notice_until = 0
let last_sync = 0
let last_tick = 0
let logout_now = false
let SHELL = "/system/apps/terminal.q"

fn notify(text) {
    notice = text
    notice_until = os_clock() + 4
}

fn area_of(e) {
    refresh_size()
    if e["center"] {
        let w = min(e["w"], COLS - 4)
        let h = min(e["h"], ROWS - 5)
        return [floor((COLS - w) / 2), 2 + floor((ROWS - 3 - h) / 2), w, h]
    }
    return [0, 1, COLS, ROWS - 1]
}

fn top_entry() {
    if len(stack) == 0 { return nil }
    return stack[len(stack) - 1]
}

fn launch(path, args) {
    if not fs_exists(path) {
        notify("Cannot find " + path)
        snd_event("error")
        return nil
    }
    let meta = os_app_meta(path)
    let r = app_load(path, args)
    if has(r, "error") and not has(r, "pid") {
        notify("Could not start: " + r["error"])
        snd_event("error")
        return nil
    }
    let e = {"pid": r["pid"], "icon": meta["icon"], "center": meta["center"], "w": meta["w"], "h": meta["h"],
             "name": meta["name"], "dead": false, "path": path}
    push(stack, e)
    let a = area_of(e)
    app_call(e["pid"], "init", [args], a[0], a[1], a[2], a[3])
    handle_reqs(e)
    return e
}

fn drop_entry(e) {
    app_close(e["pid"])
    let keep = []
    for x in stack { if x["pid"] != e["pid"] { push(keep, x) } }
    stack = keep
    if len(stack) == 0 { launch(SHELL, []) }
}

fn find_entry(pid) {
    for e in stack { if e["pid"] == pid { return e } }
    return nil
}

# ---------------------------------------------------------------- confirmation boxes, Ctrl+Q, side terminal ------
# A box over the desktop with buttons. Returns the number of the button chosen (or cancel_idx for Esc / N).
# The desktop is drawn ONCE; after that only the box itself is redrawn, and only when something changes, so nothing flashes.
fn modal_layout(text, labels) {
    let w = min(COLS - 4, 56)
    let tl = wrap_text(text, w - 6)
    let h = len(tl) + 8
    let x = floor((COLS - w) / 2)
    let y = max(1, floor((ROWS - h) / 2))
    return [x, y, w, h, tl]
}

fn draw_modal(title, labels, sel, hint, lay) {
    let x = lay[0]
    let y = lay[1]
    let w = lay[2]
    let h = lay[3]
    let tl = lay[4]
    ui_rect(x, y, w, h, T["bg"])
    ui_text(x - 1, y - 1, "┌" + str_rep("─", w) + "┐", T["border"], T["bg"])
    ui_text(x - 1, y + h, "└" + str_rep("─", w) + "┘", T["border"], T["bg"])
    for i in range(0, h) {
        ui_text(x - 1, y + i, "│", T["border"], T["bg"])
        ui_text(x + w, y + i, "│", T["border"], T["bg"])
    }
    ui_rect(x, y, w, 1, T["title"])
    ui_text(x + 2, y, slice(title, 0, w - 4), T["titlefg"], T["title"])
    let ty = y + 2
    for ln in tl {
        ui_text(x + 3, ty, ln, T["fg"], T["bg"])
        ty = ty + 1
    }
    let total = 0
    for lb in labels { total = total + len(lb) + 4 }
    total = total + len(labels) - 1
    let bx = x + max(1, floor((w - total) / 2))
    let by = y + h - 3
    let i = 0
    for lb in labels {
        let txt = "  " + lb + "  "
        if i == sel { ui_text(bx, by, txt, T["selfg"], T["sel"]) }
        else { ui_text(bx, by, txt, T["fg"], T["inactive"]) }
        bx = bx + len(txt) + 1
        i = i + 1
    }
    ui_text(x + 3, y + h - 1, slice(hint, 0, w - 6), T["dim"], T["bg"])
}

fn modal_buttons_x(labels, lay) {
    let total = 0
    for lb in labels { total = total + len(lb) + 4 }
    total = total + len(labels) - 1
    let bx = lay[0] + max(1, floor((lay[2] - total) / 2))
    let xs = []
    for lb in labels {
        push(xs, bx)
        bx = bx + len(lb) + 5
    }
    return xs
}

fn choose_modal(title, text, labels, sel0, cancel_idx) {
    let sel = sel0
    let lay = modal_layout(text, labels)
    let hint = "Left/Right + Enter    Esc = cancel"
    draw_scene()
    draw_modal(title, labels, sel, hint, lay)
    ui_flush()
    while true {
        let ev = ui_wait(1000)
        if ev != nil {
            let again = false
            if ev["type"] == "resize" {
                lay = modal_layout(text, labels)
                draw_scene()
                again = true
            } else if ev["type"] == "key" {
                let k = lower(ev["key"])
                if k == "left" or k == "shift-tab" { sel = sel - 1 if sel < 0 { sel = len(labels) - 1 } again = true }
                else if k == "right" or k == "tab" or k == "down" { sel = sel + 1 if sel >= len(labels) { sel = 0 } again = true }
                else if k == "enter" { return sel }
                else if k == "esc" or (k == "n" and cancel_idx >= 0) { return cancel_idx }
                else {
                    let j = 0
                    for lb in labels {
                        if k == lower(slice(lb, 0, 1)) { return j }
                        j = j + 1
                    }
                }
            } else if ev["type"] == "click" {
                let xs = modal_buttons_x(labels, lay)
                let by = lay[1] + lay[3] - 3
                let j = 0
                for lb in labels {
                    if ev["y"] == by and ev["x"] >= xs[j] and ev["x"] < xs[j] + len(lb) + 4 { return j }
                    j = j + 1
                }
            }
            if again {
                draw_modal(title, labels, sel, hint, lay)
                ui_flush()
            }
        }
    }
}

# ---------------------------------------------------------------- locking the session ------
# Lock = hide everything behind a password box.  The apps stay open exactly as they were; the same user's password
# (and only that) brings them back.  Esc offers to log out instead (unsaved work is lost).
let last_input = 0

fn has_password() { return sys_has_password() }

# minutes of no keyboard / mouse use before the session locks by itself: 0 = never.  Each user chooses their own.
fn autolock_minutes() {
    let v = lower(os_cfg_get("autolock_" + os_user(), "5"))
    if v == "off" or v == "never" { return 0 }
    let r = os_try(num, [v])
    if not r["ok"] or r["value"] < 0 { return 5 }
    return r["value"]
}

fn lock_screen(why) {
    if not sys_has_password() { return nil }
    sys_sync()
    let text = ""
    let msg = why
    let fails = 0
    let blocked_until = 0
    while true {
        let tw = box_width() - 4
        let ml = wrap_text(msg, tw)
        let box = centered_box("Quill OS - locked", 10 + len(ml))
        let x = box[0]
        let y = box[1]
        let w = box[2]
        ui_text(x + 2, y + 2, "This session is locked.", T["fg"], T["bg"])
        ui_text(x + 2, y + 3, "User: " + os_user(), T["dim"], T["bg"])
        ui_text(x + 2, y + 5, "Password:", T["fg"], T["bg"])
        ui_rect(x + 2, y + 6, w - 4, 1, T["sel"])
        let shown = str_rep("*", len(text)) + "_"
        if len(shown) > w - 6 { shown = slice(shown, len(shown) - (w - 6), len(shown)) }
        ui_text(x + 3, y + 6, shown, T["selfg"], T["sel"])
        let my = y + 8
        for ln in ml { ui_text(x + 2, my, ln, T["err"], T["bg"]) my = my + 1 }
        ui_text(x + 2, y + 9 + len(ml), "Enter = unlock     Esc = log out instead", T["dim"], T["bg"])
        ui_flush()
        let ev = ui_wait(500)
        let now = os_clock()
        if now < blocked_until {
            msg = "Wrong password. Try again in " + str(ceil(blocked_until - now)) + " s."
        } else if blocked_until > 0 {
            blocked_until = 0
            msg = ""
        }
        if ev != nil and ev["type"] == "key" and now >= blocked_until {
            let k = ev["key"]
            if k == "enter" {
                if sys_check_password(text) { return nil }
                snd_event("error")
                fails = fails + 1
                text = ""
                blocked_until = now + min(15, fails * 2)
                msg = "Wrong password. Try again in " + str(min(15, fails * 2)) + " s."
            }
            else if k == "esc" {
                let r = choose_modal("Log out?", "Log out instead of unlocking? Anything you have not saved in your open apps will be LOST.", ["Yes, log out", "Cancel"], 1, 1)
                if r == 0 { logout_now = true return nil }
            }
            else if k == "backspace" { if len(text) > 0 { text = slice(text, 0, len(text) - 1) } }
            else if k == "ctrl-v" {
                let clip = str_trim(split(os_clip_get(), "\n")[0])
                if len(text) + len(clip) <= 60 { text = text + clip }
            }
            else if len(k) == 1 and len(text) < 60 { text = text + k }
        }
    }
}

# why = shown on the lock screen (e.g. after inactivity).  Returns true if it could lock.
fn do_lock(why) {
    if not has_password() {
        notify("This account has no password, so the session cannot be locked. Set one with  passwd  first.")
        snd_event("error")
        return false
    }
    close_side()
    lock_screen(why)
    last_input = os_clock()
    return true
}

# logout / restart / shutdown always ask first: unsaved work is lost
fn request_power(what) {
    let verb = "log out"
    let title = "Log out"
    if what == "reboot" { verb = "restart" title = "Restart" }
    else if what == "shutdown" { verb = "shut down" title = "Shut down" }
    let r = choose_modal(title + " Quill OS?", "Save any unfinished work in your open apps first. Anything you have not saved will be LOST when you " + verb + ".", ["Yes, " + verb, "Cancel"], 1, 1)
    if r != 0 { return nil }
    if what == "shutdown" { sys_shutdown() }
    else if what == "reboot" { sys_reboot() }
    else { logout_now = true }
}

# Ctrl+Q
fn power_menu() {
    let r = choose_modal("Quill OS - power", "What would you like to do?  (F10 also locks the session)", ["Lock", "Logout", "Reboot", "Shutdown", "Cancel"], 4, 4)
    if r == 0 { do_lock("") }
    else if r == 1 { request_power("logout") }
    else if r == 2 { request_power("reboot") }
    else if r == 3 { request_power("shutdown") }
}

# Ctrl+T inside an app: a small terminal on the right-hand side
let side = nil
let side_last = 0

fn side_area() {
    refresh_size()
    let w = max(36, floor(COLS * 4 / 10))
    if w > COLS - 10 { w = COLS - 10 }
    return [COLS - w, 1, w, ROWS - 1]
}

fn open_side() {
    let e = top_entry()
    if e == nil or e["path"] == SHELL {
        notify("Ctrl+T opens a side terminal inside an app - you are already in the Terminal.")
        return nil
    }
    if app_error(e["pid"]) != nil { return nil }
    let r = app_load(SHELL, ["side"])
    if has(r, "error") and not has(r, "pid") {
        notify("Could not open the terminal: " + r["error"])
        return nil
    }
    side = {"pid": r["pid"], "for": e["pid"], "dead": false}
    let a = side_area()
    app_call(side["pid"], "init", [["side"]], a[0] + 1, a[1], a[2] - 1, a[3])
}

fn close_side() {
    if side == nil { return nil }
    let sp = side["pid"]
    side = nil
    app_close(sp)
}

fn side_event(ev) {
    if side == nil { return nil }
    let a = side_area()
    app_call(side["pid"], "event", [ev], a[0] + 1, a[1], a[2] - 1, a[3])
    side_reqs()
}

fn side_reqs() {
    if side == nil { return nil }
    let reqs = app_poll(side["pid"])
    for r in reqs {
        let op = r["op"]
        if op == "launch" { close_side() launch(r["path"], r["args"]) return nil }
        else if op == "close" { close_side() return nil }
        else if op == "notify" { notify(r["text"]) snd_event("notify") }
        else if op == "theme" { set_theme(r["name"]) }
        else if op == "logout" { request_power("logout") }
        else if op == "lock" { do_lock("") }
        else if op == "power" { request_power(r["what"]) }
        else if op == "kernel" { sys_kernel() }
        else if op == "kill" {
            let t = find_entry(r["pid"])
            if t != nil { t["dead"] = true } else { notify("No such process: " + str(r["pid"])) }
        }
        else if op == "limit" {
            let r2 = os_try(sys_set_limit, [r["mb"]])
            if r2["ok"] { notify("Disk size is now " + str(r["mb"]) + " MB") } else { notify(r2["error"]) }
        }
    }
}

# closes the side terminal when its app is gone or has crashed
fn side_check() {
    if side == nil { return nil }
    let e = top_entry()
    if e == nil or e["pid"] != side["for"] or e["dead"] or app_error(e["pid"]) != nil or app_error(side["pid"]) != nil {
        close_side()
    }
}

fn draw_side() {
    if side == nil { return nil }
    let a = side_area()
    ui_rect(a[0], a[1], a[2], a[3], T["panel"])
    let i = 0
    while i < a[3] {
        ui_text(a[0], a[1] + i, "│", T["border"], T["panel"])
        i = i + 1
    }
    app_call(side["pid"], "draw", [], a[0] + 1, a[1], a[2] - 1, a[3])
}

fn handle_reqs(e) {
    let reqs = app_poll(e["pid"])
    for r in reqs {
        let op = r["op"]
        if op == "launch" { launch(r["path"], r["args"]) }
        else if op == "close" { e["dead"] = true }
        else if op == "kill" {
            let t = find_entry(r["pid"])
            if t != nil { t["dead"] = true } else { notify("No such process: " + str(r["pid"])) }
        }
        else if op == "notify" { notify(r["text"]) snd_event("notify") }
        else if op == "theme" { set_theme(r["name"]) }
        else if op == "logout" { request_power("logout") }
        else if op == "lock" { do_lock("") }
        else if op == "limit" {
            let r2 = os_try(sys_set_limit, [r["mb"]])
            if r2["ok"] { notify("Disk size is now " + str(r["mb"]) + " MB") } else { notify(r2["error"]) }
        }
        else if op == "power" { request_power(r["what"]) }
        else if op == "kernel" { sys_kernel() }
    }
}

fn reap() {
    let again = true
    while again {
        again = false
        for e in stack {
            if e["dead"] {
                drop_entry(e)
                again = true
                break
            }
        }
    }
}

fn app_event(e, ev) {
    if e["dead"] { return nil }
    let a = area_of(e)
    let r = app_call(e["pid"], "event", [ev], a[0], a[1], a[2], a[3])
    if r == "close" { e["dead"] = true }
    handle_reqs(e)
}

# ---------------------------------------------------------------- switching between open apps ------
# Every open app stays alive; the one on top of the stack is the one you see.
let switcher = nil        # the open-apps list: {"sel": row, "items": [apps, newest first]}

fn bring_to_top(e) {
    let keep = []
    for x in stack { if x["pid"] != e["pid"] { push(keep, x) } }
    push(keep, e)
    stack = keep
}

fn switch_back() {
    if len(stack) < 2 { notify("No other app is open.") return nil }
    let e = stack[len(stack) - 2]
    bring_to_top(e)
    notify("Switched to " + app_title(e["pid"]) + "   (Shift+Tab goes back)")
}

fn open_switcher() {
    if len(stack) < 2 { notify("Only one app is open.") return nil }
    let items = []
    let i = len(stack) - 1
    while i >= 0 {
        push(items, stack[i])
        i = i - 1
    }
    switcher = {"sel": 1, "items": items}
}

fn pick_app(idx) {
    let items = switcher["items"]
    switcher = nil
    if idx < 0 or idx >= len(items) { return nil }
    let e = find_entry(items[idx]["pid"])
    if e == nil { notify("That app has closed.") return nil }
    if idx > 0 {
        bring_to_top(e)
        notify("Switched to " + app_title(e["pid"]))
    }
}

fn live_items() {
    let keep = []
    for e in switcher["items"] {
        if find_entry(e["pid"]) != nil { push(keep, e) }
    }
    switcher["items"] = keep
    if len(keep) == 0 { switcher = nil }
}

fn switcher_key(k) {
    live_items()
    if switcher == nil { return nil }
    let n = len(switcher["items"])
    let s = switcher["sel"]
    if k == "esc" or k == "f12" { switcher = nil }
    else if k == "enter" { pick_app(s) }
    else if k == "up" or k == "shift-tab" { switcher["sel"] = (s + n - 1) % n }
    else if k == "down" or k == "tab" or k == "ctrl-shift" { switcher["sel"] = (s + 1) % n }
    else if len(k) == 1 and k >= "1" and k <= "9" {
        if num(k) <= n { pick_app(num(k) - 1) }
    }
}

# the list is drawn over whatever app is showing
fn switcher_box() {
    let n = len(switcher["items"])
    let w = max(24, min(COLS - 4, 54))
    let vis = max(1, min(n, ROWS - 8))
    let h = vis + 4
    return [floor((COLS - w) / 2), max(2, floor((ROWS - h) / 2)), w, h, vis]
}

fn draw_switcher() {
    live_items()
    if switcher == nil { return nil }
    let items = switcher["items"]
    let bx = switcher_box()
    let x = bx[0]
    let y = bx[1]
    let w = bx[2]
    let h = bx[3]
    let vis = bx[4]
    ui_rect(x, y, w, h, T["bg"])
    ui_text(x - 1, y - 1, "┌" + str_rep("─", w) + "┐", T["border"], T["bg"])
    ui_text(x - 1, y + h, "└" + str_rep("─", w) + "┘", T["border"], T["bg"])
    for i in range(0, h) {
        ui_text(x - 1, y + i, "│", T["border"], T["bg"])
        ui_text(x + w, y + i, "│", T["border"], T["bg"])
    }
    ui_rect(x, y, w, 1, T["title"])
    ui_text(x + 1, y, slice(" Open apps ", 0, w - 2), T["titlefg"], T["title"])
    let first = 0
    if switcher["sel"] >= vis { first = switcher["sel"] - vis + 1 }
    for k in range(0, vis) {
        let idx = first + k
        let e = items[idx]
        let line = " " + str(idx + 1) + "  " + e["icon"] + " " + app_title(e["pid"])
        if idx == 0 { line = line + "   (this one)" }
        if len(line) > w - 1 { line = slice(line, 0, w - 1) }
        let fg = T["fg"]
        let bg = T["bg"]
        if idx == switcher["sel"] {
            fg = T["selfg"]
            bg = T["sel"]
        }
        ui_rect(x, y + 2 + k, w, 1, bg)
        ui_text(x, y + 2 + k, line, fg, bg)
    }
    ui_text(x + 1, y + h - 1, slice("Up/Down  Enter = switch  Esc = cancel", 0, w - 2), T["dim"], T["bg"])
}

# frames per second = how many times the screen was redrawn during the last second
let fps_count = 0
let fps_start = 0
let fps_val = 0
let exit_x = 9999

fn pct_text(n) {
    if n < 0 { return " --" }
    return str_rjust(str(n) + "%", 3)
}

fn draw_screen() {
    draw_scene()
    ui_flush()
}

# draws everything but does not flush - a box drawn on top is then shown together with it in ONE update (no flicker)
fn draw_scene() {
    refresh_size()
    let tnow = os_clock()
    if fps_start == 0 { fps_start = tnow }
    fps_count = fps_count + 1
    if tnow - fps_start >= 1 {
        fps_val = round(fps_count / (tnow - fps_start))
        fps_count = 0
        fps_start = tnow
    }
    let st = sys_stats()
    let e = top_entry()
    ui_rect(0, 0, COLS, ROWS, T["bg"])
    ui_rect(0, 0, COLS, 1, T["title"])
    let right = os_user() + " "
    let can_exit = len(stack) > 1 and e["path"] != SHELL
    if can_exit { right = "[F12 Exit]  " + right }
    exit_x = COLS - len(right)
    if not can_exit { exit_x = 9999 }
    let room = exit_x - 1
    let stats = " " + st["weekday"] + " | " + os_user() + " | FPS " + str_rjust(fps_val, 2) + " | MEM " + pct_text(st["mem"]) + " | CPU " + pct_text(st["cpu"]) + " | " + st["date"] + " " + st["time"] + " "
    ui_text(0, 0, slice(stats, 0, room), T["titlefg"], T["title"])
    let left = "| QUILL OS  " + e["icon"] + " " + app_title(e["pid"])
    let lx = len(stats)
    if lx < room { ui_text(lx, 0, slice(left, 0, room - lx), T["titlefg"], T["title"]) }
    let mst = music_state()
    if mst["state"] == "playing" or mst["state"] == "paused" {
        let sym = ">"
        if mst["state"] == "paused" { sym = "||" }
        let np = sym + " " + slice(mst["title"], 0, 28)
        let nx = lx + len(left) + 2
        if nx + len(np) < room { ui_text(nx, 0, np, "#FFFF55", T["title"]) }
    }
    ui_text(exit_x, 0, right, T["titlefg"], T["title"])
    let a = area_of(e)
    if e["center"] {
        ui_text(a[0] - 1, a[1] - 1, "┌" + str_rep("─", a[2]) + "┐", T["border"], T["bg"])
        let i = 0
        while i < a[3] {
            ui_text(a[0] - 1, a[1] + i, "│", T["border"], T["bg"])
            ui_text(a[0] + a[2], a[1] + i, "│", T["border"], T["bg"])
            i = i + 1
        }
        ui_text(a[0] - 1, a[1] + a[3], "└" + str_rep("─", a[2]) + "┘", T["border"], T["bg"])
    }
    let err = app_error(e["pid"])
    if err != nil {
        ui_text(a[0] + 2, a[1] + 1, "This app stopped working:", T["err"], T["bg"])
        ui_text(a[0] + 2, a[1] + 3, slice(str(err), 0, max(0, a[2] - 4)), T["fg"], T["bg"])
        ui_text(a[0] + 2, a[1] + 5, "Press F12 to close it.", T["dim"], T["bg"])
    } else {
        app_call(e["pid"], "draw", [], a[0], a[1], a[2], a[3])
    }
    draw_side()
    if switcher != nil { draw_switcher() }
    if os_clock() < notice_until {
        let n = " " + notice + " "
        if len(n) > COLS - 2 { n = slice(n, 0, COLS - 2) }
        ui_text(max(0, floor((COLS - len(n)) / 2)), ROWS - 1, n, T["selfg"], T["sel"])
    }
}

fn exit_top() {
    let e = top_entry()
    if e == nil or len(stack) <= 1 { return nil }
    if e["path"] == SHELL {
        notify("The Terminal stays open - Shift+Tab goes to the other app.")
        return nil
    }
    if app_error(e["pid"]) == nil {
        let ca = area_of(e)
        let ok = app_call(e["pid"], "can_close", [], ca[0], ca[1], ca[2], ca[3])    # an app may ask first (e.g. unsaved changes)
        if ok == false { return nil }
    }
    e["dead"] = true
}

fn on_click(x, y) {
    if switcher != nil {
        live_items()
        if switcher == nil { return nil }
        let bx = switcher_box()
        let first = 0
        if switcher["sel"] >= bx[4] { first = switcher["sel"] - bx[4] + 1 }
        if x >= bx[0] and x < bx[0] + bx[2] and y >= bx[1] + 2 and y < bx[1] + 2 + bx[4] { pick_app(first + (y - bx[1] - 2)) }
        else { switcher = nil }
        return nil
    }
    if side != nil {
        let sa = side_area()
        if x >= sa[0] + 1 and y >= sa[1] {
            side_event({"type": "click", "x": x - sa[0] - 1, "y": y - sa[1]})
            return nil
        }
    }
    let e = top_entry()
    if y == 0 and len(stack) > 1 and x >= exit_x and x < exit_x + 10 { exit_top() return nil }
    let a = area_of(e)
    if x >= a[0] and x < a[0] + a[2] and y >= a[1] and y < a[1] + a[3] and app_error(e["pid"]) == nil {
        app_event(e, {"type": "click", "x": x - a[0], "y": y - a[1]})
    }
}

# the mouse moved with the button held / was let go: only the app on top hears about it (apps that say  # mouse: drag)
fn on_drag(ev) {
    if switcher != nil or side != nil { return nil }
    let e = top_entry()
    if e == nil or e["dead"] { return nil }
    let a = area_of(e)
    app_event(e, {"type": ev["type"], "x": ev["x"] - a[0], "y": ev["y"] - a[1]})
}

fn on_wheel(ev) {
    if switcher != nil { return nil }
    if side != nil and has(ev, "x") {
        let sa = side_area()
        if ev["x"] >= sa[0] + 1 {
            side_event({"type": ev["type"], "delta": ev["delta"], "x": ev["x"] - sa[0] - 1, "y": ev["y"] - sa[1]})
            return nil
        }
    }
    let e = top_entry()
    let a = area_of(e)
    let x = 0
    let y = 0
    if has(ev, "x") { x = ev["x"] y = ev["y"] }
    app_event(e, {"type": ev["type"], "delta": ev["delta"], "x": x - a[0], "y": y - a[1]})
}

fn toggle_screen() {
    let r = sys_screen("toggle")
    if r["ok"] {
        if r["mode"] == "full" { notify("Fullscreen " + str(r["cols"]) + "x" + str(r["rows"]) + "  (F11 = back)") }
        else { notify("Window mode " + str(r["cols"]) + "x" + str(r["rows"])) }
    } else { notify("Fullscreen is not available in this window - type  fullscreen  for why") }
}

fn on_key(k) {
    if switcher != nil { switcher_key(k) return nil }
    if k == "f11" { toggle_screen() return nil }
    if k == "shift-tab" { close_side() switch_back() return nil }
    if k == "ctrl-shift" { open_switcher() return nil }
    if k == "ctrl-q" { power_menu() return nil }
    if k == "f10" { do_lock("") return nil }
    if k == "ctrl-t" {
        if side != nil { close_side() } else { open_side() }
        return nil
    }
    if side != nil and k != "f12" {
        if k == "esc" { close_side() return nil }
        side_event({"type": "key", "key": k})
        return nil
    }
    let e = top_entry()
    if k == "f12" {
        if len(stack) > 1 { exit_top() } else if app_error(e["pid"]) != nil { e["dead"] = true }
        return nil
    }
    if app_error(e["pid"]) != nil {
        if len(stack) > 1 { e["dead"] = true } else { e["dead"] = true }
        return nil
    }
    app_event(e, {"type": "key", "key": k})
}

fn desktop() {
    stack = []
    switcher = nil
    logout_now = false
    notify("Welcome, " + os_user() + "!   Type Help.   F12 leaves a full-screen app.")
    launch(SHELL, [])
    draw_screen()
    let last_notice = os_clock()
    let last_draw = os_clock()
    last_input = os_clock()
    let last_lockcheck = os_clock()
    let dirty = false
    side = nil
    while not logout_now {
        let cap = sys_fps_cap()
        let min_int = 0
        if cap > 0 { min_int = 1 / cap }
        let e0 = top_entry()
        let busy = e0 != nil and app_busy(e0["pid"])
        let fast = e0 != nil and app_fast(e0["pid"])
        let wait = 500
        if busy { wait = 20 }
        if min_int > 0 and dirty {                    # frame-rate cap: wake up when the next frame is allowed
            let rem = floor((min_int - (os_clock() - last_draw)) * 1000) + 1
            if rem < 1 { rem = 1 }
            if rem < wait { wait = rem }
        }
        let ev = ui_wait(wait)
        let now = os_clock()
        if ev != nil { dirty = true last_input = now }
        if now - last_lockcheck >= 2 {
            last_lockcheck = now
            let mins = autolock_minutes()
            if mins > 0 and now - last_input >= mins * 60 and has_password() {
                do_lock("Locked after " + str(mins) + " minute(s) of no activity.")
                dirty = true
                ev = nil
                now = os_clock()
            }
        }
        if ev != nil {
            if ev["type"] == "click" { on_click(ev["x"], ev["y"]) }
            else if ev["type"] == "key" { on_key(ev["key"]) }
            else if ev["type"] == "wheel" or ev["type"] == "hwheel" { on_wheel(ev) }
            else if ev["type"] == "drag" or ev["type"] == "release" { on_drag(ev) }
        }
        let e = top_entry()
        if e != nil and not e["dead"] and app_error(e["pid"]) == nil {
            if now - last_tick >= 1 or app_busy(e["pid"]) {
                last_tick = now
                let a = area_of(e)
                app_call(e["pid"], "tick", [], a[0], a[1], a[2], a[3])
                handle_reqs(e)
            }
        }
        if now - last_notice >= 2 {
            last_notice = now
            let nt = os_notice()
            if nt != nil {
                snd_event("notify")
                if nt["restart"] {
                    let rr = choose_modal(nt["title"], nt["text"], ["Restart now", "Later"], 0, 1)
                    if rr == 0 { sys_reboot() }
                } else {
                    choose_modal(nt["title"], nt["text"], ["OK"], 0, 0)
                }
                dirty = true
            }
        }
        let uevs = usb_events("desk")
        let ui = 0
        while ui < len(uevs) {
            if uevs[ui]["type"] == "added" {
                notify("USB drive " + uevs[ui]["drive"] + ": detected - open the Terminal and type  mount " + uevs[ui]["drive"] + ":")
                snd_event("notify")
            } else { notify("USB drive " + uevs[ui]["drive"] + ": removed") }
            ui = ui + 1
        }
        if side != nil {
            if now - side_last >= 1 {
                side_last = now
                let sa = side_area()
                app_call(side["pid"], "tick", [], sa[0] + 1, sa[1], sa[2] - 1, sa[3])
                side_reqs()
            }
        }
        side_check()
        let ec = top_entry()
        if ec != nil and not has(ec, "crashed") and app_error(ec["pid"]) != nil {
            ec["crashed"] = true
            snd_event("crash")
        }
        reap()
        if now - last_sync >= 3 {
            last_sync = now
            sys_sync()
        }
        let period = 0.5
        if busy { period = 0.3 }
        if fast { period = 0.04 }
        if (dirty or now - last_draw >= period) and now - last_draw >= min_int {
            last_draw = now
            dirty = false
            draw_screen()
        }
    }
    close_side()
    for e in stack { app_close(e["pid"]) }
    stack = []
    sys_sync()
}

fn main() {
    ui_begin(100, 34)
    ui_title("Quill OS")
    if os_cfg_get("ui", "") != "2" {
        os_cfg_set("theme", "templeos")
        os_cfg_set("ui", "2")
    }
    set_theme(os_cfg_get("theme", "templeos"))
    splash()
    if len(read_users()) == 0 { setup() } else { ensure_system() }
    while true {
        sys_set_user("")
        let u = login()
        snd_event("login")
        sys_set_user(u)
        os_cfg_set("last_user", u)
        desktop()
        snd_event("logout")
    }
}

main()
