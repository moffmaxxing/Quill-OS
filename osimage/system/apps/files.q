# name: Files
# icon: F
# group: SYSTEM
# version: 1.0
# size: 100x33
# desc: File manager - browse, copy, move, rename, delete, install

let path = "/"
let entries = []
let sel = 0
let top = 0
let msg = ""
let mode = "list"              # list | view | prompt | confirm | find | quit
let qsel = 0                   # the quit box: 0 = Quit, 1 = Stay
let plabel = ""
let ptext = ""
let pmode = ""
let board = ""
let board_cut = false
let view_lines = []
let view_top = 0
let confirm_path = ""
let last_click = -1
let fq = ""               # Find: what has been typed
let fres = []             # matches: [full path, is folder]
let fsel = 0
let ffocus = false        # the match list has the keyboard (Tab)
let FROWS = 10

fn init(args) {
    path = "/home/" + os_user()
    if len(args) > 0 and fs_isdir(args[0]) { path = args[0] }
    if not fs_isdir(path) { path = "/" }
    reload()
}

fn clean(n) {
    if str_ends(n, "/") { return slice(n, 0, len(n) - 1) }
    return n
}

fn full(n) {
    if path == "/" { return "/" + clean(n) }
    return path + "/" + clean(n)
}

fn reload() {
    let r = os_try(fs_list, [path])
    if r["ok"] { entries = r["value"] } else { entries = [] msg = r["error"] }
    if path != "/" { entries = [".."] + entries }
    if sel >= len(entries) { sel = max(0, len(entries) - 1) }
    win_title("Files - " + path)
}

fn cur() {
    if len(entries) == 0 { return "" }
    return entries[sel]
}

fn go_up() {
    if path == "/" { return nil }
    let parts = split(path, "/")
    let keep = []
    let i = 1
    while i < len(parts) - 1 { push(keep, parts[i]) i = i + 1 }
    path = "/" + join(keep, "/")
    sel = 0 top = 0
    reload()
}

fn open_sel() {
    let n = cur()
    if n == "" { return nil }
    if n == ".." { go_up() return nil }
    if str_ends(n, "/") {
        path = full(n)
        sel = 0 top = 0
        reload()
    } else if str_ends(lower(n), ".qsp") {
        os_launch("/system/apps/spriteeditor.q", [full(n)])
    } else if str_ends(lower(n), ".qm3") {
        os_launch("/system/apps/modelviewer.q", [full(n)])
    } else if str_ends(lower(n), ".qav") {
        os_launch("/system/apps/composer.q", [full(n)])
    } else if str_ends(lower(n), ".qph") {
        os_launch("/system/apps/physics.q", [full(n)])
    } else {
        os_launch("/system/apps/editor.q", [full(n)])
    }
}

fn attempt(f, args, done) {
    let r = os_try(f, args)
    if r["ok"] { msg = done } else { msg = "Error: " + r["error"] snd_event("error") }
    reload()
}

fn start_prompt(label, op, text) {
    mode = "prompt"
    plabel = label
    pmode = op
    ptext = text
}

fn run_sel() {
    let n = cur()
    if n == "" or str_ends(n, "/") or n == ".." { return nil }
    if not str_ends(n, ".q") { msg = "Only .q programs can be run" return nil }
    let r = os_try(fs_read, [full(n)])
    if not r["ok"] { msg = r["error"] return nil }
    if str_find(r["value"], "fn draw(") >= 0 {
        os_launch(full(n), [])
        msg = "Started " + n
    } else {
        let o = os_exec(full(n))
        view_lines = split("Output of " + n + ":\n\n" + o, "\n")
        view_top = 0
        mode = "view"
    }
}

# ---------------------------------------------------------------- Find ------
fn find_walk(dir, q, res, counter, depth) {
    if counter[0] > 4000 or depth > 8 or len(res) >= 200 { return nil }
    let r = os_try(fs_list, [dir])
    if not r["ok"] { return nil }
    for n in r["value"] {
        counter[0] = counter[0] + 1
        let nm = clean(n)
        let p = dir + "/" + nm
        if dir == "/" { p = "/" + nm }
        let isdir = str_ends(n, "/")
        if str_find(lower(nm), q) >= 0 { push(res, [p, isdir]) }
        if isdir and p != "/usb" { find_walk(p, q, res, counter, depth + 1) }
    }
}

# the files and folders (here and below) whose names contain what was typed; names that START with it come first
fn find_update() {
    let q = lower(str_trim(fq))
    fsel = 0
    if q == "" { fres = [] return nil }
    let all = []
    find_walk(path, q, all, [0], 0)
    let first = []
    let rest = []
    for m in all {
        let nm = lower(base_name(m[0]))
        if str_starts(nm, q) { push(first, m) } else { push(rest, m) }
    }
    fres = first + rest
}

fn base_name(p) {
    let parts = split(p, "/")
    return parts[len(parts) - 1]
}

fn parent_of(p) {
    let parts = split(p, "/")
    let keep = []
    let i = 1
    while i < len(parts) - 1 { push(keep, parts[i]) i = i + 1 }
    return "/" + join(keep, "/")
}

fn find_start() {
    mode = "find"
    fq = ""
    fres = []
    fsel = 0
    ffocus = false
}

# opens the chosen match: a folder is entered, a file is selected in its folder and opened
fn find_open(i) {
    if i < 0 or i >= len(fres) { return nil }
    let m = fres[i]
    mode = "list"
    ffocus = false
    if m[1] {
        path = m[0]
        sel = 0 top = 0
        reload()
        msg = "Opened " + m[0]
        return nil
    }
    path = parent_of(m[0])
    sel = 0 top = 0
    reload()
    let name = base_name(m[0])
    let k = 0
    for e in entries {
        if e == name { sel = k }
        k = k + 1
    }
    os_launch("/system/apps/editor.q", [m[0]])
}

fn find_key(k) {
    if k == "esc" {
        if ffocus { ffocus = false } else { mode = "list" msg = "" }
        return nil
    }
    if k == "tab" {
        if len(fres) == 0 { return nil }
        if ffocus { fsel = (fsel + 1) % len(fres) } else { ffocus = true }
        return nil
    }
    if ffocus {
        if k == "up" { fsel = (fsel + len(fres) - 1) % len(fres) return nil }
        if k == "down" { fsel = (fsel + 1) % len(fres) return nil }
        if k == "pageup" { fsel = max(0, fsel - FROWS) return nil }
        if k == "pagedown" { fsel = min(len(fres) - 1, fsel + FROWS) return nil }
        if k == "enter" { find_open(fsel) return nil }
    }
    if k == "enter" {
        if len(fres) > 0 { find_open(0) }
        return nil
    }
    ffocus = false
    if k == "backspace" { if len(fq) > 0 { fq = slice(fq, 0, len(fq) - 1) } find_update() }
    else if k == "ctrl-u" { fq = "" find_update() }
    else if k == "ctrl-v" { fq = fq + str_trim(split(os_clip_get(), "\n")[0]) find_update() }
    else if len(k) == 1 and ord(k) >= 32 and len(fq) < 60 { fq = fq + k find_update() }
}

fn finish_prompt() {
    let v = str_trim(ptext)
    mode = "list"
    if v == "" { msg = "Cancelled" return nil }
    if pmode == "mkdir" { attempt(fs_mkdir, [fs_abs(path, v)], "Created folder " + v) }
    else if pmode == "touch" { attempt(fs_write, [fs_abs(path, v), ""], "Created file " + v) }
    else if pmode == "rename" { attempt(fs_mv, [full(cur()), fs_abs(path, v)], "Renamed to " + v) }
    else if pmode == "goto" {
        if fs_isdir(fs_abs("/", v)) { path = fs_abs("/", v) sel = 0 top = 0 reload() } else { msg = "Not a folder" }
    }
}

fn do_paste() {
    if board == "" { msg = "Nothing copied yet (C = copy, X = cut)" return nil }
    let name = clean(board)
    let parts = split(board, "/")
    let leaf = parts[len(parts) - 1]
    let dest = full(leaf)
    if board_cut and dest == board { msg = "Already in this folder" return nil }
    let tries = 1
    while fs_exists(dest) {
        dest = full("copy" + str(tries) + "_of_" + leaf)
        tries = tries + 1
    }
    if board_cut { attempt(fs_mv, [board, dest], "Moved here") board = "" }
    else { attempt(fs_cp, [board, dest], "Pasted " + leaf) }
}

fn on_key(k) {
    if mode == "view" {
        if k == "up" { view_top = max(0, view_top - 1) }
        else if k == "down" { view_top = view_top + 1 }
        else if k == "pageup" { view_top = max(0, view_top - 10) }
        else if k == "pagedown" { view_top = view_top + 10 }
        else { mode = "list" }
        return nil
    }
    if mode == "prompt" {
        if k == "enter" { finish_prompt() }
        else if k == "esc" { mode = "list" msg = "Cancelled" }
        else if k == "backspace" { if len(ptext) > 0 { ptext = slice(ptext, 0, len(ptext) - 1) } }
        else if len(k) == 1 and ord(k) >= 32 { ptext = ptext + k }
        return nil
    }
    if mode == "find" { find_key(k) return nil }
    if mode == "confirm" {
        if lower(k) == "y" {
            mode = "list"
            attempt(fs_rm, [confirm_path, true], "Deleted " + confirm_path)
        } else { mode = "list" msg = "Nothing was deleted" }
        return nil
    }
    msg = ""
    let n = cur()
    if k == "ctrl-c" { k = "c" }
    else if k == "ctrl-x" { k = "x" }
    else if k == "ctrl-v" { k = "v" }
    if k == "up" { sel = max(0, sel - 1) }
    else if k == "down" { sel = min(len(entries) - 1, sel + 1) }
    else if k == "pageup" { sel = max(0, sel - 10) }
    else if k == "pagedown" { sel = min(len(entries) - 1, sel + 10) }
    else if k == "home" { sel = 0 }
    else if k == "end" { sel = max(0, len(entries) - 1) }
    else if k == "enter" or k == "right" { open_sel() }
    else if k == "left" or k == "backspace" { go_up() }
    else if k == "h" { path = "/home/" + os_user() sel = 0 top = 0 reload() }
    else if k == "f" or k == "/" or k == "ctrl-f" { find_start() }
    else if k == "g" { start_prompt("Go to folder:", "goto", path) }
    else if k == "n" { start_prompt("New folder name:", "mkdir", "") }
    else if k == "t" { start_prompt("New file name:", "touch", "") }
    else if k == "f2" or k == "r" {
        if n != ".." and n != "" { start_prompt("Rename to:", "rename", clean(n)) }
    }
    else if k == "c" or k == "x" {
        if n != ".." and n != "" {
            board = full(n)
            board_cut = k == "x"
            msg = "Copied " + clean(n) + " - press V in the destination folder"
            if board_cut { msg = "Cut " + clean(n) + " - press V in the destination folder" }
        }
    }
    else if k == "v" { do_paste() }
    else if k == "delete" or k == "d" {
        if n != ".." and n != "" {
            confirm_path = full(n)
            mode = "confirm"
        }
    }
    else if k == "e" { if n != ".." and n != "" and not str_ends(n, "/") { if str_ends(lower(n), ".qav") { os_launch("/system/apps/composer.q", [full(n)]) } else if str_ends(lower(n), ".qph") { os_launch("/system/apps/physics.q", [full(n)]) } else { os_launch("/system/apps/editor.q", [full(n)]) } } }
    else if k == "p" {
        if str_ends(lower(n), ".qav") { os_launch("/system/apps/jukebox.q", [full(n)]) }
        else { msg = "Select a .qav song to play it in the Jukebox" }
    }
    else if k == "i" {
        if str_ends(n, ".q") { attempt(fs_cp, [full(n), "/apps/" + n], "Installed " + n + " into /apps") }
        else { msg = "Select a .q program to install it" }
    }
    else if k == "u" { run_sel() }
    else if k == "f5" { reload() msg = "Refreshed" }
}

fn ask_quit() {
    qsel = 1
    mode = "quit"
}

# asked by the desktop when F12 / the Exit button is used: false = stay (the box is shown)
fn can_close() {
    if mode == "quit" { return false }
    ask_quit()
    return false
}

fn quit_key(k) {
    let key = lower(k)
    if key == "left" or key == "right" or key == "tab" or key == "shift-tab" { qsel = 1 - qsel }
    else if key == "enter" { if qsel == 0 { return "close" } mode = "list" }
    else if key == "y" or key == "q" { return "close" }
    else if key == "n" or key == "esc" { mode = "list" }
    return nil
}

fn draw_quit(t, w, h) {
    let bw = min(w - 2, 46)
    let bh = 8
    let x = floor((w - bw) / 2)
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
    win_text(x + 2, y, slice(" Close File Explorer ", 0, bw - 4), t["selfg"], t["accent"])
    win_text(x + 2, y + 2, slice("Close the File Explorer?", 0, bw - 4), t["fg"], t["bg"])
    let labels = ["Close", "Stay"]
    let bx = x + floor((bw - 19) / 2)
    let j = 0
    for lb in labels {
        let txt = "  " + lb + "  "
        if j == qsel { win_text(bx, y + 4, txt, t["selfg"], t["sel"]) }
        else { win_text(bx, y + 4, txt, t["fg"], t["inactive"]) }
        bx = bx + len(lb) + 6
        j = j + 1
    }
    win_text(x + 2, y + 6, slice("Y / N or Left, Right + Enter", 0, bw - 4), t["dim"], t["bg"])
}

fn event(ev) {
    let sz = win_size()
    let rows = sz[1] - 3
    if ev["type"] == "key" {
        if mode == "quit" { return quit_key(ev["key"]) }
        if mode == "list" and (ev["key"] == "esc" or ev["key"] == "q") { ask_quit() return nil }
        on_key(ev["key"])
    }
    else if ev["type"] == "wheel" and mode == "find" {
        if len(fres) > 0 { fsel = max(0, min(len(fres) - 1, fsel + ev["delta"])) }
    }
    else if ev["type"] == "wheel" {
        if mode == "view" { view_top = max(0, view_top + ev["delta"] * 3) }
        else { top = max(0, min(max(0, len(entries) - rows), top + ev["delta"] * 3)) }
    }
    else if ev["type"] == "click" and mode == "find" {
        let ly = find_box_y(sz[1])
        let first = find_first()
        let i = first + ev["y"] - ly - 1
        if ev["y"] > ly and ev["y"] <= ly + min(FROWS, len(fres)) and i < len(fres) { find_open(i) }
    }
    else if ev["type"] == "click" and mode == "list" {
        let i = top + ev["y"] - 1
        if ev["y"] >= 1 and ev["y"] <= rows and i < len(entries) {
            if i == sel and last_click == i { open_sel() }
            sel = i
            last_click = i
        } else { last_click = -1 }
    }
}

fn fmt_size(n) {
    if n < 1024 { return str(n) + " B" }
    if n < 1048576 { return str(round(n / 1024, 1)) + " KB" }
    return str(round(n / 1048576, 1)) + " MB"
}

fn find_box_y(h) {
    let n = min(FROWS, len(fres))
    return h - 3 - n - 1
}

fn find_first() {
    let first = 0
    if fsel >= FROWS { first = fsel - FROWS + 1 }
    return first
}

fn draw_find(t, w, h) {
    let n = min(FROWS, len(fres))
    if n == 0 { return nil }
    let bw = min(w - 2, 76)
    let y = find_box_y(h)
    let x = 1
    win_rect(x, y, bw, n + 2, t["bg"])
    win_text(x, y, "┌ Matches (" + str(len(fres)) + ") " + str_rep("─", max(0, bw - 14 - len(str(len(fres))))) + "┐", t["border"], t["bg"])
    win_text(x, y + n + 1, "└" + str_rep("─", bw - 2) + "┘", t["border"], t["bg"])
    let first = find_first()
    let i = 0
    while i < n {
        let m = fres[first + i]
        let label = m[0]
        if m[1] { label = label + "/" }
        if len(label) > bw - 4 { label = "..." + slice(label, len(label) - (bw - 7)) }
        let fg = t["fg"]
        let bg = t["bg"]
        if m[1] { fg = t["accent"] }
        if ffocus and first + i == fsel { fg = t["selfg"] bg = t["sel"] }
        win_text(x, y + 1 + i, "│", t["border"], t["bg"])
        win_rect(x + 1, y + 1 + i, bw - 2, 1, bg)
        win_text(x + 2, y + 1 + i, label, fg, bg)
        win_text(x + bw - 1, y + 1 + i, "│", t["border"], t["bg"])
        i = i + 1
    }
}

fn draw_notice(t, w, h, name, note) {
    # the name, a line ( | ), then the notice in a small highlighted box
    win_rect(0, h - 1, w, 1, t["bg"])
    let nm = " " + name
    if len(nm) > floor(w / 2) { nm = slice(nm, 0, floor(w / 2) - 1) + "~" }
    win_text(0, h - 1, nm, t["fg"], t["bg"])
    if note != "" {
        let nx = len(nm)
        win_text(nx, h - 1, " | ", t["dim"], t["bg"])
        nx = nx + 3
        if nx < w { win_text(nx, h - 1, slice(" " + note + " ", 0, w - nx), t["selfg"], t["sel"]) }
    }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    let rows = h - 3
    win_rect(0, 0, w, h, t["panel"])
    win_rect(0, 0, w, 1, t["accent"])
    win_text(0, 0, slice(" " + path, 0, w), t["titlefg"], t["accent"])
    if mode == "view" {
        let i = 0
        while i < h - 2 {
            if view_top + i < len(view_lines) { win_text(1, 1 + i, slice(view_lines[view_top + i], 0, w - 2), t["fg"], t["panel"]) }
            i = i + 1
        }
        win_rect(0, h - 1, w, 1, t["bg"])
        win_text(0, h - 1, " Up/Down scroll - any other key closes", t["fg"], t["bg"])
        return nil
    }
    if sel < top { top = sel }
    if sel >= top + rows { top = sel - rows + 1 }
    let y = 0
    while y < rows {
        let i = top + y
        if i < len(entries) {
            let n = entries[i]
            let fg = t["fg"]
            let bg = t["panel"]
            if str_ends(n, "/") or n == ".." { fg = t["accent"] }
            if i == sel { fg = t["selfg"] bg = t["sel"] }
            win_rect(0, y + 1, w, 1, bg)
            let info = "<folder>"
            if not str_ends(n, "/") and n != ".." { info = fmt_size(fs_stat(full(n))["size"]) }
            if n == ".." { info = "" }
            win_text(1, y + 1, slice(n, 0, w - 14), fg, bg)
            win_text(w - 11, y + 1, str_rjust(info, 10), fg, bg)
        }
        y = y + 1
    }
    if mode == "find" { draw_find(t, w, h) }
    let u = fs_usage()
    win_rect(0, h - 2, w, 1, t["bg"])
    win_text(0, h - 2, " Disk: " + fmt_size(u["used"]) + " of " + fmt_size(u["limit"]) + "   " + str(len(entries)) + " item(s)", t["fg"], t["bg"])
    win_rect(0, h - 1, w, 1, t["bg"])
    if mode == "find" {
        win_text(0, h - 1, " Find: " + fq + "_", t["accent"], t["bg"])
        let hint = "Type to search here and below   Tab = list   Esc = close"
        if ffocus { hint = "Up/Down   Enter = open   Esc = back to typing" }
        if len(fres) == 0 and str_trim(fq) != "" { hint = "No matches" }
        win_text(max(len(fq) + 12, w - len(hint) - 1), h - 1, hint, t["dim"], t["bg"])
    }
    else if mode == "prompt" { win_text(0, h - 1, " " + plabel + " " + ptext + "_", t["fg"], t["bg"]) }
    else if mode == "confirm" { win_text(0, h - 1, " Delete " + confirm_path + " for good? (Y/N)", t["err"], t["bg"]) }
    else if msg != "" {
        let shown = path
        if shown == "" { shown = "/" }
        draw_notice(t, w, h, shown, msg)
    }
    else { win_text(0, h - 1, " Enter open  F find  N folder  T file  C/Ctrl+C copy  X cut  V/Ctrl+V paste  D delete  R rename  U run  P play song  I install", t["dim"], t["bg"]) }
    if mode == "quit" { draw_quit(t, w, h) }
}
