# name: Installer
# icon: I
# group: SYSTEM
# version: 1.0
# size: 70x22
# mode: center
# desc: Install and remove apps (.q or compiled .qc files)

let path = ""
let msg = "Type a Windows path (like C:\\Users\\%USERNAME%\\Desktop\\app.q) and press Enter, or use Browse."
let kind = "dim"
let apps = []
let sel = 0
let focus = "field"
let confirm = false

fn init(args) {
    reload()
    if len(args) > 0 { path = args[0] }
}

fn reload() {
    apps = []
    if fs_exists("/apps") {
        for n in fs_list("/apps") {
            if str_ends(n, ".q") { push(apps, n) }
        }
    }
    if sel >= len(apps) { sel = max(0, len(apps) - 1) }
}

fn do_install(p) {
    if str_trim(p) == "" { msg = "Type or browse to a .q / .qc file first." kind = "warn" return nil }
    let r = os_install(p)
    msg = r["msg"]
    if r["ok"] { kind = "ok" path = "" } else { kind = "err" }
    reload()
}

fn browse() {
    let p = host_pick(".")
    if p == nil { msg = "Cancelled." kind = "dim" return nil }
    do_install(p)
}

fn do_remove() {
    if len(apps) == 0 { return nil }
    let n = apps[sel]
    let r = os_try(os_uninstall, [n])
    if r["ok"] { msg = "Removed " + n kind = "ok" } else { msg = r["error"] kind = "err" }
    confirm = false
    reload()
}

fn event(ev) {
    if ev["type"] == "key" {
        let k = ev["key"]
        if confirm {
            if lower(k) == "y" { do_remove() } else { confirm = false msg = "Nothing was removed." kind = "dim" }
            return nil
        }
        if k == "esc" { return "close" }
        if k == "tab" { if focus == "field" { focus = "list" } else { focus = "field" } }
        else if focus == "field" {
            if k == "enter" { do_install(path) }
            else if k == "backspace" { if len(path) > 0 { path = slice(path, 0, len(path) - 1) } }
            else if k == "ctrl-v" { path = path + split(os_clip_get(), "\n")[0] }
            else if k == "ctrl-b" { browse() }
            else if len(k) == 1 and ord(k) >= 32 { path = path + k }
        } else {
            if k == "up" { sel = max(0, sel - 1) }
            else if k == "down" { sel = min(len(apps) - 1, sel + 1) }
            else if k == "delete" or k == "d" { if len(apps) > 0 { confirm = true msg = "Remove " + apps[sel] + "? (Y/N)" kind = "warn" } }
            else if k == "r" { os_launch("/apps/" + apps[sel], []) }
        }
    }
    else if ev["type"] == "click" {
        if ev["y"] == 2 and ev["x"] < 12 { browse() }
        else if ev["y"] == 2 and ev["x"] >= 14 and ev["x"] < 25 { do_install(path) }
        else if ev["y"] == 3 { focus = "field" }
        else if ev["y"] >= 9 and ev["y"] < 9 + len(apps) { sel = ev["y"] - 9 focus = "list" }
        else if ev["y"] == win_size()[1] - 1 and ev["x"] < 30 {
            if len(apps) > 0 { confirm = true msg = "Remove " + apps[sel] + "? (Y/N)" kind = "warn" }
        }
    }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    win_rect(0, 0, w, h, t["bg"])
    win_text(1, 0, "Install apps from your computer into Quill OS", t["fg"], t["bg"])
    win_text(1, 2, " Browse... ", t["selfg"], t["sel"])
    win_text(14, 2, " Install ", t["selfg"], t["sel"])
    let fb = t["panel"]
    win_rect(1, 3, w - 2, 1, fb)
    let shown = path
    if focus == "field" { shown = path + "_" }
    win_text(2, 3, slice(shown, max(0, len(shown) - (w - 5))), t["fg"], fb)
    let col = t["dim"]
    if kind == "ok" { col = t["ok"] } else if kind == "err" { col = t["err"] } else if kind == "warn" { col = t["warn"] }
    win_text(1, 5, slice(msg, 0, w - 2), col, t["bg"])
    if len(msg) > w - 2 { win_text(1, 6, slice(msg, w - 2, 2 * w - 4), col, t["bg"]) }
    win_text(1, 8, "Installed apps (/apps)   Tab = switch to list, D = remove, R = run", t["accent"], t["bg"])
    let i = 0
    for n in apps {
        if 9 + i < h - 1 {
            let m = os_app_meta("/apps/" + n)
            let bg = t["panel"]
            let fg = t["fg"]
            if i == sel and focus == "list" { bg = t["sel"] fg = t["selfg"] }
            win_rect(0, 9 + i, w, 1, bg)
            win_text(1, 9 + i, str_pad(m["icon"] + " " + m["name"], 22) + m["version"], fg, bg)
        }
        i = i + 1
    }
    if len(apps) == 0 { win_text(1, 9, "Nothing installed yet. Built-in apps are in /system/apps.", t["dim"], t["bg"]) }
    win_rect(0, h - 1, w, 1, t["bg"])
    win_text(0, h - 1, " [Remove selected] ", t["selfg"], t["err"])
}
