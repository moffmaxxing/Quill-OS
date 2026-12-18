# name: Terminal
# icon: T
# group: SYSTEM
# version: 1.0
# size: 100x33
# mouse: drag
# desc: The command line (home screen) - type Help

let lines = []
let store = []            # the lines as written (lines = store wrapped to the window)
let head_n = 0
let wrap_done = 0
let cwd = "/"
let buf = ""
let cur = 0
let hist = []
let hpos = 0
let scroll = 0            # the line the screen shows now (0 = the newest lines)
let scroll_t = 0          # where scrolling is heading: the screen eases towards it, a little each frame
let wheel_at = 0
let wheel_gain = 1
let view_avail = 20
let wrap_w = 80
let pending = nil
let pwflow = nil          # asking for a password (hidden): {"mode": "passwd"|"adduser", "who", "step": "new"|"again"|"key", "pw"}
let side_mode = false     # this is the small terminal opened beside an app with Ctrl+T
let ac_focus = false      # the Auto Complete menu has the keyboard (Tab)
let ac_sel = 0
let ac_x = 0              # where the Auto Complete menu was drawn (for clicks)
let ac_y = 0
let ac_w = 0
let ac_n = 0
let appnames = []
let head = []             # the first lines of the screen: they stay at the top after  clear
let CMDS = ["adduser", "apps", "backup", "backups", "beep", "cat", "cd", "clear", "cls", "comp", "compose", "composer", "copy", "cp", "cpu", "date", "del", "deluser", "df", "dir", "echo", "ed", "edit", "eject", "exec", "export", "files", "find", "fps", "fs", "fullscreen", "grant", "help", "history", "import", "install", "kernel", "keys", "kill", "lock", "logout", "ls", "media", "memory", "mkdir", "model", "models", "mount", "move", "mute", "mv", "passwd", "phys", "physics", "play", "ps", "publish", "pwd", "reboot", "resetchars", "restore", "resetsound", "restart", "revoke", "rm", "run", "screen", "shortcuts", "shutdown", "sound", "sprite", "sprites", "start", "test", "testerror", "testsound", "theme", "touch", "tree", "type", "umount", "uninstall", "unmount", "uptime", "users", "ver", "volume", "whoami", "win", "window", "wipe", "wipedisk"]
let keymodal = ""         # a new recovery key that must be copied before this window can be used again
let kcopied = false
let knote = ""
let kx = 0
let ky = 0
let kw = 0
let view_first = 0
let sel = nil             # mouse selection: {"a": [line, col], "b": [line, col], "down": true while the button is held, "moved": true once dragged}
let job = nil             # a task that takes a while, run in small steps with a progress window: see job_start
let kbx = 0               # where the buttons of the key window are (set when it is drawn)
let kby = 0
let kcx = 0
let kcy = 0

fn out(text, kind) {
    if kind == "err" { snd_event("error") }
    outl(text, kind, nil)
}

# a line you can click: link = ["cd", path] | ["open", path] | ["app", path]
# `store` keeps every printed line as it was written; `lines` is the same text wrapped to the window width,
# so a resized window re-wraps everything.
fn outl(text, kind, link) {
    for part in split(str(text), "\n") {
        push(store, [part, kind, link])
        wrap_into(part, kind, link)
    }
    if len(store) > 700 {
        let cut = len(store) - 500
        store = slice(store, cut)
        head_n = max(0, head_n - cut)
        rewrap()
    }
    scroll = 0
    scroll_t = 0
}

# how far continuation lines are indented: the line's own indent, or the column of a "name   text" listing
fn wrap_indent(s, width) {
    let n = 0
    while n < len(s) and slice(s, n, n + 1) == " " { n = n + 1 }
    let ind = n
    let i = n
    while i < len(s) and slice(s, i, i + 2) != "  " { i = i + 1 }
    if i < len(s) {
        while i < len(s) and slice(s, i, i + 1) == " " { i = i + 1 }
        if i < len(s) and i <= 26 { ind = i }
    }
    return min(ind, floor(width / 3))
}

# cuts one line at spaces (words stay whole); long words are cut only when they cannot fit at all
fn wrap_line(s, width) {
    if len(s) <= width { return [s] }
    let ind = wrap_indent(s, width)
    let res = []
    let rest = s
    let first = true
    while len(rest) > 0 {
        let room = width
        let prefix = ""
        if not first {
            prefix = str_pad("", ind)
            room = width - ind
        }
        if len(rest) <= room {
            push(res, prefix + rest)
            rest = ""
        } else {
            let cut = 0
            let k = room
            let floor_k = 0
            if first { floor_k = ind }
            while k > floor_k and cut == 0 {
                if slice(rest, k, k + 1) == " " { cut = k }
                k = k - 1
            }
            if cut == 0 { cut = room }
            push(res, prefix + slice(rest, 0, cut))
            rest = slice(rest, cut)
            while len(rest) > 0 and slice(rest, 0, 1) == " " { rest = slice(rest, 1) }
        }
        first = false
    }
    return res
}

fn wrap_into(part, kind, link) {
    if len(part) == 0 { push(lines, ["", kind, nil]) return nil }
    for piece in wrap_line(part, wrap_w) { push(lines, [piece, kind, link]) }
}

fn rewrap() {
    sel = nil
    lines = []
    for e in store { wrap_into(e[0], e[1], e[2]) }
    wrap_done = wrap_w
}

fn tokens(s) {
    let res = []
    let word = ""
    let inq = false
    let have = false
    for c in s {
        if c == "\"" { inq = not inq have = true }
        else if c == " " and not inq {
            if have {
                push(res, word)
                word = ""
                have = false
            }
        } else {
            word = word + c
            have = true
        }
    }
    if have { push(res, word) }
    return res
}

fn P(p) {
    let q = p
    if q == "~" { q = "/home/" + os_user() }
    else if str_starts(q, "~/") { q = "/home/" + os_user() + slice(q, 1) }
    return fs_abs(cwd, q)
}

fn base(p) {
    let parts = split(str_replace(p, "\\", "/"), "/")
    let i = len(parts) - 1
    while i >= 0 {
        if parts[i] != "" { return parts[i] }
        i = i - 1
    }
    return "file"
}

fn size_text(n) {
    if n < 1024 { return str(n) + " B" }
    if n < 1048576 { return str(round(n / 1024, 1)) + " KB" }
    return str(round(n / 1048576, 1)) + " MB"
}

fn show_key() {
    let kk = key_pending()
    if kk != "" {
        keymodal = kk
        kcopied = false
        knote = ""
    }
}

fn init(args) {
    show_key()
    if fs_exists("/home/" + os_user()) { cwd = "/home/" + os_user() }
    if len(args) > 0 and args[0] == "side" {
        side_mode = true
        out("Side terminal - Ctrl+T or Esc closes it.", "ok")
        out("", "plain")
    } else {
        out("Quill OS " + os_version() + "   -   command line and full-screen apps.   Type Help.", "ok")
        out("Click a name in a listing to open it.   F12 leaves a full-screen app.", "dim")
        out("", "plain")
    }
    load_appnames()
    head_n = len(store)
}

fn clear_screen() {
    store = slice(store, 0, head_n)
    rewrap()
    scroll = 0
    scroll_t = 0
}

# ---------------------------------------------------------------- mouse selection (drag to highlight, Ctrl+C copies) ------
fn cell_at(ev) {
    if len(lines) == 0 { return [0, 0] }
    let idx = max(0, min(len(lines) - 1, view_first + ev["y"]))
    let col = max(0, min(len(lines[idx][0]), ev["x"] - 1))
    return [idx, col]
}

fn sel_ends() {
    let a = sel["a"]
    let b = sel["b"]
    if a[0] > b[0] or (a[0] == b[0] and a[1] > b[1]) { return [b, a] }
    return [a, b]
}

# the part of line i that is highlighted: [from, to) or nil
fn sel_span(i) {
    if sel == nil or not sel["moved"] { return nil }
    let e = sel_ends()
    if i < e[0][0] or i > e[1][0] { return nil }
    let n = len(lines[i][0])
    let c0 = 0
    let c1 = n
    if i == e[0][0] { c0 = e[0][1] }
    if i == e[1][0] { c1 = e[1][1] }
    if c1 <= c0 { return nil }
    return [c0, c1]
}

fn rtrim(t) {
    let n = len(t)
    while n > 0 and slice(t, n - 1, n) == " " { n = n - 1 }
    return slice(t, 0, n)
}

fn sel_text() {
    if sel == nil or not sel["moved"] { return "" }
    let e = sel_ends()
    let rows = []
    let i = e[0][0]
    while i <= e[1][0] and i < len(lines) {
        let sp = sel_span(i)
        let t = ""
        if sp != nil { t = slice(lines[i][0], sp[0], sp[1]) }
        push(rows, rtrim(t))
        i = i + 1
    }
    return join(rows, "\n")
}

fn copy_selection() {
    let text = sel_text()
    sel = nil
    if text == "" { return nil }
    if os_clip_set(text) { os_notify("Copied " + str(len(text)) + " characters") }
    else { os_notify("The clipboard is not reachable") }
}

fn sel_mouse(ev) {
    let ty = ev["type"]
    if ty == "click" {
        let c = cell_at(ev)
        sel = {"a": c, "b": c, "down": true, "moved": false}
    }
    else if ty == "drag" and sel != nil and sel["down"] {
        let c = cell_at(ev)
        sel["b"] = c
        if c[0] != sel["a"][0] or c[1] != sel["a"][1] { sel["moved"] = true }
        if ev["y"] < 0 { scroll_to(scroll_t + 1) }
        else if ev["y"] >= view_avail { scroll_to(scroll_t - 1) }
    }
    else if ty == "release" and sel != nil and sel["down"] {
        sel["down"] = false
        if not sel["moved"] {                                  # a plain click (no drag): follow the link on that line
            let idx = sel["a"][0]
            sel = nil
            if idx >= 0 and idx < len(lines) and len(lines[idx]) > 2 and lines[idx][2] != nil { follow(lines[idx][2]) }
        }
    }
}

# ---------------------------------------------------------------- smooth scrolling ------
fn scroll_limit() { return max(0, len(lines) - view_avail) }

fn scroll_to(v) {
    scroll_t = max(0, min(scroll_limit(), v))
    if scroll != scroll_t { os_busy(2) }                  # frames come quickly while it moves
}

# one small step towards the target: fast when far away, slow when close, so it glides and never jumps
fn scroll_step() {
    if scroll > scroll_limit() { scroll = scroll_limit() }
    if scroll_t > scroll_limit() { scroll_t = scroll_limit() }
    if scroll == scroll_t {
        if job == nil { os_busy(false) }
        return nil
    }
    let d = scroll_t - scroll
    let n = floor(abs(d) / 4)
    if n < 1 { n = 1 }
    if n > 8 { n = 8 }
    if d < 0 { n = 0 - n }
    scroll = scroll + n
}

fn wheel_scroll(delta) {
    let now = os_clock()
    if now - wheel_at < 0.2 { wheel_gain = min(4, wheel_gain + 1) } else { wheel_gain = 1 }
    wheel_at = now
    scroll_to(scroll_t - delta * wheel_gain)
}

fn load_appnames() {
    let res = []
    for path in app_paths() {
        let b = lower(base(path))
        push(res, slice(b, 0, len(b) - 2))
    }
    appnames = res
}

# ---------------------------------------------------------------- apps ------
fn app_paths() {
    let res = []
    for dir in ["/system/apps", "/apps"] {
        if fs_exists(dir) {
            for f in fs_list(dir) {
                if str_ends(f, ".q") { push(res, dir + "/" + f) }
            }
        }
    }
    return res
}

fn find_app(name) {
    let n = lower(name)
    for path in app_paths() {
        let stem = lower(slice(base(path), 0, len(base(path)) - 2))
        let m = os_app_meta(path)
        if stem == n or lower(m["name"]) == n { return path }
    }
    return nil
}

# ---------------------------------------------------------------- commands ------
# publish [site] : sends a website from /home/<you>/sites to Cloudflare Pages, with the progress window
fn c_publish(a) {
    let name = ""
    if len(a) > 0 { name = str_trim(join(a, " ")) }
    let base = "/home/" + os_user() + "/sites"
    let names = []
    let r = os_try(fs_list, [base])
    if r["ok"] { for n in r["value"] { if str_ends(n, "/") { push(names, slice(n, 0, len(n) - 1)) } } }
    if name == "" and len(names) == 1 { name = names[0] }
    if name == "" {
        out("Usage: Publish <site>", "plain")
        if len(names) == 0 { out("You have no websites yet. Type Website Developer to make one.", "dim") }
        else { out("Your sites: " + join(names, "  "), "dim") }
        return nil
    }
    if not fs_isdir(base + "/" + name) { out("There is no site called " + name + " in " + base, "err") return nil }
    let p = os_try(os_site_publish, [base + "/" + name])
    if not p["ok"] { out(p["error"], "err") return nil }
    job_start("publish", "Publishing " + name, {"name": name})
}

fn publish_work() {
    let st = os_site_status()
    if st["state"] == "running" {
        job["pct"] = st["pct"]
        job["detail"] = st["msg"]
        return nil
    }
    let nm = job["name"]
    job_end()
    if st["state"] == "done" { out("Published " + nm + ": " + st["msg"] + "  " + st["url"], "ok") snd_event("ok") }
    else if st["msg"] == "Cancelled." { out("Publishing cancelled.", "warn") }
    else { out(st["msg"], "err") snd_event("error") }
}

# kernel : opens the kernel console (built into the program; asks for the System password)
fn c_kernel(a) {
    out("Opening the kernel console ... (type  exit  there to come back)", "ok")
    os_kernel()
}

# ---------------------------------------------------------------- the lists: Help, Apps, Shortcuts ------
# Each list is split into sections: a heading, then rows of  "what to type   what it does".
# A row with an empty left side is a note (dimmed).
fn heading(title) {
    out("", "plain")
    out("== " + title + " " + str_rep("=", max(4, 58 - len(title))), "ok")
}

fn rows_out(rows, width) {
    for r in rows {
        if r[0] == "" { out("  " + r[1], "dim") }
        else { out("  " + str_pad(r[0], width) + r[1], "plain") }
    }
}

# the sections whose id starts with the word typed after the command; nil = all of them
fn pick_sections(secs, word) {
    if word == "" { return secs }
    let w = lower(word)
    let res = []
    for s in secs {
        if str_find(s[0], w) == 0 or str_find(lower(s[1]), w) >= 0 { push(res, s) }
    }
    return res
}

fn section_ids(secs) {
    let ids = []
    for s in secs { push(ids, s[0]) }
    return join(ids, "  ")
}

fn help_sections() {
    return [
        ["basics", "THE BASICS", [
            ["", "Type a command and press Enter. Commands ignore capital letters."],
            ["Tab", "opens Auto Complete (Up / Down, then Enter)"],
            ["Up / Down", "earlier / later commands"],
            ["F12", "closes the current app (or the Exit button)"],
            ["/  ~  /system", "/ is the top, ~ is your home folder, /system is read-only"],
            ["", "Click a name in a listing to open it. Type an app's name to start it."]]],
        ["files", "FILES", [
            ["Dir [path]", "list a folder (also Ls)"],
            ["Cd <path>   Pwd", "change folder / show where you are"],
            ["Type <file>", "show a file (also Cat)"],
            ["MkDir <dir>", "make a folder"],
            ["Touch <file>", "make an empty file"],
            ["Del [-r] <path>", "delete a file, or a folder with -r (it asks first)"],
            ["Cp <a> <b>   Mv <a> <b>", "copy / move or rename"],
            ["Echo <text> [> file]", "print text, or write it to a file"],
            ["Find <text>", "search file names and contents"],
            ["Tree [path]", "show a folder and everything inside"],
            ["Files [path]", "the file manager app"]]],
        ["apps", "APPS AND PROGRAMS", [
            ["Apps", "list the apps, in sections (type  apps  to see how to open each)"],
            ["Run <app>", "start an app (or just type its name)"],
            ["Exec <file.q>", "run a plain Quill program and show its output"],
            ["Install [real path]", "install a .q or .qc program from your computer"],
            ["Uninstall <app>", "remove an app you installed"],
            ["Import <real file> [name]", "copy a file from your computer into Quill OS"],
            ["Export <file> <real path>", "copy a file out to your computer"]]],
        ["program", "WRITE AND PROGRAM", [
            ["Ed <file>", "the text and website editor (also Edit). ALT C in it opens the Compiler"],
            ["Comp [file]", "the Compiler: F6 Compile Check (finds mistakes, runs nothing), F5 compile and run, F7 write a .qc file"],
            ["Comp check <file>", "Compile Check here in the Terminal: lists the problems, runs nothing"],
            ["Website Developer", "build a website (also  site  or  webdev)"],
            ["Publish [site]", "send a website to Cloudflare Pages (a progress window shows the upload)"]]],
        ["create", "CREATE", [
            ["Paint", "draw pictures; File > Export makes .bmp / .ico / .png files"],
            ["Sprite <name>", "the sprite editor (.qsp, in ~/sprites)"],
            ["Model [name]", "the 3D model viewer.  Model edit <name>  Model new  Model import <file.obj>   (.qm3, ~/models)"],
            ["Composer [song]", "the Music Composer: writes songs (.qav, in ~/songs). Also  Compose"],
            ["Physics [scene]", "the Physics Lab: a 2D physics sandbox (.qph, in ~/physics). Also  Phys"]]],
        ["media", "MUSIC AND MEDIA", [
            ["Player", "the media player (mp3, wav ...)"],
            ["Media [folder]", "show your real music folder (shown as /media)"],
            ["Music [pause|stop|next|prev|<file>]", "control the music"],
            ["Jukebox", "plays .qav songs (built-in songs and ~/songs)"],
            ["Play <song>", "play a song.  Play o4 q C D E G plays notes.  Play stop | pause | resume"]]],
        ["tools", "TOOLS AND GAMES", [
            ["Calculator", "powers, brackets and a safe 0/0"],
            ["Hexcolor", "the colour picker: RGB sliders, hex codes to copy, all the CSS colour names"],
            ["Chess   Checkers", "play against the engine (4 levels) or a friend"],
            ["Adventure", "find keys, open the castles, slay dragons"],
            ["", "Games and tools start by name. Type  apps  to see them all."]]],
        ["system", "SYSTEM", [
            ["Ps   Kill <pid>", "running apps / end one"],
            ["Df", "virtual disk space"],
            ["Date   Uptime   Ver", "the date and time / how long it has been on / the version"],
            ["Whoami   Users", "who you are / the accounts"],
            ["Memory   Cpu", "more detail on memory / the processor"],
            ["Fps [5-240|off]", "cap the frame rate (a lower cap uses less CPU)"],
            ["Theme templeos|classic|dark|amber", "change the colours"]]],
        ["sound", "SOUND", [
            ["Volume [0-100]", "set the volume"],
            ["Mute [on|off]", "silence everything"],
            ["Beep [Hz] [ms]", "make a beep"],
            ["Sound [on|off]", "system sounds on or off"],
            ["Resetsound   Testsound <name>", "put the sounds back / try one"]]],
        ["accounts", "ACCOUNTS (administrators)", [
            ["AddUser <name>", "make an account (the password is asked for, hidden)"],
            ["DelUser <name> [-keep]", "delete an account"],
            ["Passwd [user]", "change a password"],
            ["Grant <user>   Revoke <user>", "make / stop an administrator (System only)"],
            ["", "The disk size is an administrator setting too. Changing the System password asks for the recovery key; a new key is made each time."]]],
        ["data", "BACKUPS AND DATA", [
            ["Backup [user] [file]", "save an account's files in a locked file  (backup help: who may do what)"],
            ["Restore <file> [user]", "bring a backup back"],
            ["Backups [count|all] [user]", "list the newest backups (default 10) from /backups"],
            ["Fullscreen (FS)  Window (Win) [max]  Screen", "fullscreen / normal window / maximized (F11 toggles; remembered)"],
            ["Wipe [user]", "erase an account's files"],
            ["WipeDisk", "erase the whole disk (System only)"]]],
        ["security", "SECURITY AND SESSION", [
            ["Lock   (or F10)", "hide the session until your password is typed; it locks by itself after 5 minutes idle"],
            ["Lock timeout <minutes|off>", "change the idle lock"],
            ["Logout", "back to the login screen"],
            ["Restart   Shutdown", "restart or switch off (also Reboot)"],
            ["Kernel", "the kernel console: diagnose panics, check core files, reboot (also Ctrl+K on a panic screen)"]]],
        ["usb", "USB DRIVES", [
            ["Mount [drive]", "a plugged-in USB drive must be mounted before use: /usb/E"],
            ["Unmount <drive>", "unmount it before you unplug it (also Eject)"]]],
        ["testing", "TESTING", [
            ["Test <name>", "loadingbar | kernelpanic | chars | error [name]   (type  test  for the list)"],
            ["Resetchars", "put the special characters back"]]],
        ["screen", "SCREEN AND HISTORY", [
            ["Cls", "clear the screen (also Clear)"],
            ["History", "the commands you typed"],
            ["Shortcuts", "the keyboard shortcuts, in sections"]]]
    ]
}

fn c_help(a) {
    let secs = help_sections()
    let word = ""
    if len(a) > 0 { word = join(a, " ") }
    let shown = pick_sections(secs, word)
    if len(shown) == 0 {
        out("There is no help section called '" + word + "'.", "err")
        out("Sections:  " + section_ids(secs), "plain")
        return nil
    }
    if word == "" {
        out("QUILL OS HELP", "ok")
        out("Type  help <section>  to see just one:  " + section_ids(secs), "dim")
    }
    for s in shown {
        heading(s[1])
        rows_out(s[2], 36)
    }
    if word == "" {
        out("", "plain")
        out("Apps: type  apps.    Keys: type  shortcuts.", "dim")
    }
}

fn c_ls(a) {
    let path = cwd
    if len(a) > 0 { path = P(a[0]) }
    let names = fs_list(path)
    if len(names) == 0 { out("(empty)", "dim") }
    for n in names {
        let pp = path
        if pp == "/" { pp = "" }
        if str_ends(n, "/") { outl("  " + str_pad(n, 28) + "<folder>", "dir", ["cd", pp + "/" + clean(n)]) }
        else {
            let st = fs_stat(pp + "/" + n)
            outl("  " + str_pad(n, 28) + size_text(st["size"]), "link", ["open", pp + "/" + n])
        }
    }
}

fn c_cd(a) {
    let path = "/home/" + os_user()
    if len(a) > 0 { path = P(a[0]) }
    if not fs_isdir(path) { out("Not a folder: " + path, "err") return nil }
    cwd = path
}

fn c_cat(a) {
    if len(a) == 0 { out("Usage: cat <file>", "warn") return nil }
    let ls = split(fs_read(P(a[0])), "\n")
    let i = 0
    for l in ls {
        if i < 300 { out(l, "plain") }
        i = i + 1
    }
    if i > 300 { out("... " + str(i - 300) + " more line(s)", "warn") }
}

fn c_mkdir(a) {
    if len(a) == 0 { out("Usage: mkdir <folder>", "warn") return nil }
    fs_mkdir(P(a[0]))
}

fn c_touch(a) {
    if len(a) == 0 { out("Usage: touch <file>", "warn") return nil }
    let p = P(a[0])
    if not fs_exists(p) { fs_write(p, "") }
}

fn c_echo(a) {
    let i = 0
    let target = nil
    let mode = ""
    let words = []
    for t in a {
        if (t == ">" or t == ">>") and target == nil and i + 1 < len(a) { mode = t target = a[i + 1] }
        else if target == nil or i == 0 { push(words, t) }
        i = i + 1
    }
    let text = join(words, " ")
    if target == nil { out(text, "plain") return nil }
    if mode == ">>" { fs_append(P(target), text + "\n") } else { fs_write(P(target), text + "\n") }
}

fn c_rm(a) {
    let rec = false
    let names = []
    for t in a {
        if t == "-r" or t == "-rf" { rec = true } else { push(names, t) }
    }
    if len(names) == 0 { out("Usage: rm [-r] <file or folder>", "warn") return nil }
    let paths = []
    for n in names { push(paths, P(n)) }
    out("Delete " + join(paths, ", ") + " for good? (y/n)", "warn")
    pending = {"op": "rm", "paths": paths, "rec": rec}
}

fn dest_for(src, dst) {
    let d = P(dst)
    if fs_isdir(d) { return d + "/" + base(src) }
    return d
}

fn c_cp(a) {
    if len(a) < 2 { out("Usage: cp <from> <to>", "warn") return nil }
    let s = P(a[0])
    let d = dest_for(s, a[1])
    if fs_isdir(s) and s != "/" {
        if fs_exists(d) { out("The destination already exists: " + d, "err") return nil }
        if str_starts(d + "/", s + "/") { out("Cannot copy a folder into itself.", "err") return nil }
        let ops = []
        collect_copy(s, d, ops)
        job_start("copy", "Copying", {"ops": ops, "i": 0, "skipped": [], "dst": d})
        return nil
    }
    fs_cp(s, d)
}

fn c_mv(a) {
    if len(a) < 2 { out("Usage: mv <from> <to>", "warn") return nil }
    let s = P(a[0])
    fs_mv(s, dest_for(s, a[1]))
}

fn walk(path, depth, prefix) {
    let names = fs_list(path)
    let i = 0
    for n in names {
        let last = i == len(names) - 1
        let branch = "├── "
        let more = "│   "
        if last { branch = "└── " more = "    " }
        out(prefix + branch + n, "plain")
        if str_ends(n, "/") and depth < 4 and path != "/system" {
            walk(path + "/" + slice(n, 0, len(n) - 1), depth + 1, prefix + more)
        }
        i = i + 1
    }
}

fn c_tree(a) {
    let p = cwd
    if len(a) > 0 { p = P(a[0]) }
    out(p, "ok")
    if p == "/" { p = "" }
    walk(p, 0, "")
}

fn search(path, needle, found) {
    for n in fs_list(path) {
        let clean = n
        if str_ends(n, "/") { clean = slice(n, 0, len(n) - 1) }
        let full = path + "/" + clean
        if path == "/" { full = "/" + clean }
        if str_find(lower(clean), needle) >= 0 { push(found, full) }
        if str_ends(n, "/") and len(found) < 100 and full != "/system" { search(full, needle, found) }
    }
}

fn c_find(a) {
    if len(a) == 0 { out("Usage: find <part of a name>", "warn") return nil }
    job_start("find", "Searching", {"needle": lower(join(a, " ")), "queue": [cwd], "qi": 0, "found": []})
}

# what to type to open an app, besides its name
fn app_opens(path, m) {
    let stem = slice(base(path), 0, len(base(path)) - 2)
    let n = m["name"]
    if n == "Editor" { return "ed  edit" }
    if n == "Compiler" { return "comp" }
    if n == "Music Composer" { return "composer  compose" }
    if n == "Physics Lab" { return "physics  phys" }
    if n == "Website Developer" { return "site  webdev" }
    if n == "Sprite Editor" { return "sprite" }
    if n == "Model Viewer" { return "model" }
    if n == "Model Editor" { return "model edit" }
    if n == "Terminal" { return "(you are here)" }
    return stem
}

fn c_apps(a) {
    let order = ["SYSTEM", "WRITE & PROGRAM", "CREATE", "MEDIA", "TOOLS", "GAMES"]
    let groups = {}
    let names = []
    for g in order { groups[g] = [] push(names, g) }
    for path in app_paths() {
        let m = os_app_meta(path)
        let g = upper(m["group"])
        let inst = str_starts(path, "/apps/")
        if g == "" {
            if inst { g = "MY APPS" } else { g = "OTHER" }
        }
        if not has(groups, g) { groups[g] = [] push(names, g) }
        push(groups[g], [path, m, inst])
    }
    let word = ""
    if len(a) > 0 { word = lower(join(a, " ")) }
    let shown = []
    for g in names {
        if len(groups[g]) > 0 and (word == "" or str_find(lower(g), word) >= 0) { push(shown, g) }
    }
    if len(shown) == 0 {
        out("There is no app section called '" + word + "'.", "err")
        out("Sections:  " + lower(join(names, "  ")), "plain")
        return nil
    }
    out("APPS   (click one, or type its name or the shortcut on its right)", "ok")
    out("       " + str_pad("Name", 21) + str_pad("Version", 9) + "Type", "dim")
    for g in shown {
        heading(g)
        for e in groups[g] {
            let m = e[1]
            let tag = ""
            if e[2] { tag = "   (installed)" }
            outl("  " + m["icon"] + "  " + str_pad(m["name"], 21) + str_pad(m["version"], 9) + app_opens(e[0], m) + tag, "link", ["app", e[0]])
        }
    }
    out("", "plain")
    out("Type  apps <section>  to see one section, e.g.  apps create.   Install adds your own apps.", "dim")
}

fn c_run(a) {
    if len(a) == 0 { out("Usage: run <app name or path>", "warn") return nil }
    let path = find_app(a[0])
    if path == nil {
        let p = P(a[0])
        if fs_exists(p) and not fs_isdir(p) { path = p }
    }
    if path == nil { out("No app called '" + a[0] + "'. Type apps to see them.", "err") return nil }
    let rest = []
    let i = 1
    while i < len(a) { push(rest, a[i]) i = i + 1 }
    os_launch(path, rest)
}

fn c_edit(a) {
    let args = []
    if len(a) > 0 { args = [P(a[0])] }
    os_launch("/system/apps/editor.q", args)
}

fn c_files(a) {
    let args = [cwd]
    if len(a) > 0 { args = [P(a[0])] }
    os_launch("/system/apps/files.q", args)
}

fn c_exec(a) {
    if len(a) == 0 { out("Usage: exec <file.q>   (runs a plain Quill program and shows its output)", "warn") return nil }
    out(os_exec(P(a[0])), "plain")
}

fn c_install(a) {
    let src = nil
    if len(a) == 0 { src = host_pick(".") if src == nil { out("Cancelled.", "dim") return nil } }
    else { src = join(a, " ") }
    let vp = os_try(P, [src])
    if vp["ok"] and fs_exists(vp["value"]) and not fs_isdir(vp["value"]) {
        let dest = "/apps/" + base(vp["value"])
        fs_cp(vp["value"], dest)
        out("installed " + dest, "ok")
    } else {
        let r = os_install(src)
        if r["ok"] { out(r["msg"] + "  ->  " + r["path"], "ok") } else { out(r["msg"], "err") }
    }
}

fn c_uninstall(a) {
    if len(a) == 0 { out("Usage: uninstall <app>", "warn") return nil }
    out("removed " + os_uninstall(a[0]), "ok")
}

fn c_import(a) {
    if len(a) == 0 { out("Usage: import <real file> [name in Quill OS]", "warn") return nil }
    let dest = cwd + "/" + base(a[0])
    if len(a) > 1 { dest = P(a[1]) }
    if cwd == "/" and len(a) == 1 { dest = "/" + base(a[0]) }
    host_import(a[0], dest)
    out("imported to " + dest, "ok")
}

fn c_export(a) {
    if len(a) < 2 { out("Usage: export <file> <real path, e.g. C:\\Users\\%USERNAME%\\Desktop\\x.q>", "warn") return nil }
    out("saved " + host_export(P(a[0]), a[1]), "ok")
}

fn c_ps(a) {
    out(str_pad("PID", 6) + str_pad("NAME", 18) + str_pad("STATE", 10) + "CPU ms", "dim")
    for p in os_ps() {
        let kind = "plain"
        if p["state"] != "running" { kind = "err" }
        out(str_pad(p["pid"], 6) + str_pad(p["name"], 18) + str_pad(p["state"], 10) + str(p["cpu"]), kind)
    }
}

fn c_kill(a) {
    if len(a) == 0 { out("Usage: kill <pid>", "warn") return nil }
    os_kill(num(a[0]))
    out("asked process " + a[0] + " to stop", "ok")
}

fn c_df(a) {
    let u = fs_usage()
    let pct = floor(u["used"] * 100 / u["limit"])
    out("Virtual disk: " + size_text(u["used"]) + " used of " + size_text(u["limit"]) + "  (" + str(pct) + "%)", "plain")
    let n = floor(pct * 40 / 100)
    out("[" + str_rep("#", n) + str_rep(".", 40 - n) + "]", "ok")
}

fn c_uptime(a) {
    let s = os_uptime()
    out("up " + str(floor(s / 3600)) + "h " + str(floor(s / 60) % 60) + "m " + str(s % 60) + "s", "plain")
}

fn role_text(u) {
    if u["core"] { return "system administrator" }
    if u["admin"] { return "administrator" }
    return "standard user"
}

fn c_users(a) {
    for u in user_list() {
        let tag = ""
        if u["core"] { tag = "   [System - system administrator]" }
        else if u["admin"] { tag = "   [administrator]" }
        out("  " + u["name"] + tag, "plain")
    }
}

fn c_whoami(a) {
    let role = "standard user"
    if user_is_system() { role = "system administrator" }
    else if user_is_admin() { role = "administrator" }
    out(os_user() + "   (" + role + ")", "plain")
}

fn clean(s) {
    let r = ""
    for c in lower(s) {
        if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c == "_" or c == "-" { r = r + c }
    }
    return r
}

fn pw_prompt(step, who) {
    if pwflow != nil and has(pwflow, "steps") { return pwflow["steps"][pwflow["i"]][1] }
    if step == "new" { return "New password for " + who + " (Enter = none)> " }
    if step == "again" { return "Type it again> " }
    return "Recovery key> "
}

fn c_adduser(a) {
    if len(a) == 0 { out("Usage: adduser <name>      (needs administrator permission; the password is asked for next, hidden)", "warn") return nil }
    if len(a) > 1 { out("Type only the name - the password is asked for separately so nobody can read it.", "warn") return nil }
    if not user_is_admin() { out("Administrator permission is needed to create users.", "err") return nil }
    pwflow = {"mode": "adduser", "who": a[0], "step": "new", "pw": ""}
    out("Choose a password for " + a[0] + " (what you type is hidden; Esc cancels).", "dim")
}

fn c_passwd(a) {
    # passwd [user]    asks (hidden, twice) for a new password for you, or for another user (administrators only)
    if len(a) > 1 { out("Type only  passwd [user]  - the password is asked for next, and what you type is hidden.", "warn") return nil }
    let who = os_user()
    if len(a) == 1 { who = a[0] }
    if not user_is_admin() { out("Administrator permission is needed to set or change passwords.", "err") return nil }
    let found = false
    for u in user_list() { if lower(u["name"]) == lower(who) { who = u["name"] found = true } }
    if not found { out("There is no user called '" + who + "'.", "err") return nil }
    pwflow = {"mode": "passwd", "who": who, "step": "new", "pw": ""}
    out("New password for " + who + " (what you type is hidden; Esc cancels).", "dim")
}

# ---- backing up, restoring and wiping account data --------------------------------------------------------
# The kernel decides who may do what and checks the passwords; this only asks for them (hidden) and shows the result.
fn pw_visible() {
    if pwflow == nil or not has(pwflow, "steps") { return false }
    return pwflow["steps"][pwflow["i"]][2]
}

fn who_text(t) {
    if lower(t) == lower(os_user()) { return "your own account" }
    return "the account '" + t + "'"
}

fn data_start(kind, target, extra) {
    let chk = data_check(kind, target)
    if not chk["ok"] { out(chk["error"], "err") return nil }
    let t = chk["target"]
    let me = os_user()
    let steps = []
    if kind == "wipe" {
        out("This permanently deletes ALL files in " + who_text(t) + " (/home/" + t + "). The account and its password stay.", "warn")
        push(steps, ["confirm", "Type YES to wipe " + t + "'s files> ", true])
    }
    if kind == "diskwipe" {
        out("This permanently erases the WHOLE DISK: every account, every file, all settings. Quill OS restarts like a new computer.", "warn")
        out("Backups kept on the disk are erased too. Copy them to a USB drive first if you want to keep them (backup <user> /usb/E/name.qbk).", "warn")
        push(steps, ["phrase", "Type  WIPE DISK  to continue> ", true])
    }
    if chk["need_actor_pw"] { push(steps, ["actor", "Your password (" + me + ")> ", false]) }
    if kind == "backup" and chk["need_target_pw"] { push(steps, ["target", "Password of " + t + " (the backup is locked with it)> ", false]) }
    if kind == "restore" {
        let hint = "Password of " + t + " when the backup was made"
        if chk["same"] { hint = hint + " (Enter = your current password)" }
        push(steps, ["backup", hint + "> ", false])
    }
    pwflow = {"mode": "data", "kind": kind, "target": t, "steps": steps, "i": 0, "ans": {}, "extra": extra, "who": t, "step": "data"}
    if len(steps) == 0 { let f = pwflow pwflow = nil data_run(f) return nil }
    if kind == "backup" or kind == "restore" { out("What you type is hidden. Esc cancels.", "dim") }
}

fn data_line(line) {
    let f = pwflow
    let st = f["steps"][f["i"]]
    f["ans"][st[0]] = line
    if st[0] == "phrase" and line != "WIPE DISK" {
        pwflow = nil
        out("Cancelled - the disk was not wiped. (You have to type exactly:  WIPE DISK)", "warn")
        return nil
    }
    if st[0] == "confirm" and lower(line) != "yes" and lower(line) != "y" {
        pwflow = nil
        out("Cancelled - nothing was wiped.", "warn")
        return nil
    }
    f["i"] = f["i"] + 1
    if f["i"] >= len(f["steps"]) {
        pwflow = nil
        data_run(f)
    }
}

fn ans(f, k) {
    if has(f["ans"], k) { return f["ans"][k] }
    return ""
}

fn data_run(f) {
    let k = f["kind"]
    let t = f["target"]
    if k == "backup" {
        let r = data_backup(t, ans(f, "actor"), ans(f, "target"), f["extra"])
        if not r["ok"] { out(r["error"], "err") return nil }
        out("Backed up " + str(r["files"]) + " file(s) of " + r["name"] + " to " + r["path"], "ok")
        out("It is locked with " + r["name"] + "'s password - without it the backup can not be opened or restored.", "dim")
        out("To keep a copy off this disk:  copy " + r["path"] + " /usb/E/", "dim")
    } else if k == "restore" {
        let r = data_restore(f["extra"], t, ans(f, "actor"), ans(f, "backup"))
        if not r["ok"] { out(r["error"], "err") return nil }
        out("Restored " + str(r["files"]) + " file(s) into /home/" + r["name"] + ". The old files in that folder were replaced.", "ok")
    } else if k == "wipe" {
        let r = data_wipe(t, ans(f, "actor"))
        if not r["ok"] { out(r["error"], "err") return nil }
        out("Wiped " + str(r["files"]) + " file(s) from /home/" + r["name"] + ".", "ok")
    } else {
        let r = disk_wipe(ans(f, "actor"), ans(f, "phrase"))
        if not r["ok"] { out(r["error"], "err") return nil }
    }
}

fn c_backup(a) {
    if len(a) == 1 and (lower(a[0]) == "help" or a[0] == "?") {
        out("BACKUP - saves an account's files in a locked file. Usage:  backup [user] [file]", "ok")
        out("  The backup is locked with that account's password (it needs one), and is saved in /backups unless you name a file.", "plain")
        out("  Standard users can back up themselves. Administrators: themselves and standard users. System: any account.", "plain")
        out("  Restore it with  restore <file> [user]    List them with  backups    Wipe an account's files:  wipe [user]", "dim")
        out("  Whole disk (System only):  wipedisk", "dim")
        return nil
    }
    let t = os_user()
    let dest = ""
    if len(a) >= 1 { t = a[0] }
    if len(a) >= 2 { dest = P(a[1]) }
    if len(a) > 2 { out("Usage: backup [user] [file]", "warn") return nil }
    for u in user_list() { if lower(u["name"]) == lower(t) { t = u["name"] } }
    data_start("backup", t, dest)
}

fn c_restore(a) {
    if len(a) == 0 or len(a) > 2 { out("Usage: restore <backup file> [user]   (replaces that account's files with the backup; needs the account's password)", "warn") return nil }
    let t = os_user()
    if len(a) == 2 { t = a[1] }
    let src = a[0]
    if not str_starts(src, "/") and not str_starts(src, "~") and str_find(src, "/") < 0 and fs_exists("/backups/" + src) { src = "/backups/" + src }
    else { src = P(src) }
    if not fs_exists(src) { out("There is no backup file called " + src + ".  List them with:  backups", "err") return nil }
    for u in user_list() { if lower(u["name"]) == lower(t) { t = u["name"] } }
    data_start("restore", t, src)
}

# backups                 the 10 newest backup files in /backups      backups 25   the 25 newest      backups all   every one
# backups <user>          only that account's backups (can be combined:  backups bob 5)
fn backup_when(name) {
    let parts = split(name, "-")
    if len(parts) < 3 { return "?" }
    let d = parts[len(parts) - 2]
    let t = slice(parts[len(parts) - 1], 0, 6)
    if len(d) != 8 or len(t) != 6 { return "?" }
    return slice(d, 0, 4) + "-" + slice(d, 4, 6) + "-" + slice(d, 6, 8) + " " + slice(t, 0, 2) + ":" + slice(t, 2, 4) + ":" + slice(t, 4, 6)
}

fn c_backups(a) {
    let limit = 10
    let who = ""
    for w in a {
        if lower(w) == "all" { limit = 100000 }
        else {
            let r = os_try(num, [w])
            if r["ok"] and r["value"] >= 1 { limit = floor(r["value"]) } else { who = lower(w) }
        }
    }
    let none = "There are no backups yet. Make one with:  backup"
    if not fs_exists("/backups") { out(none, "dim") return nil }
    let rows = []
    for f in fs_list("/backups") {
        let nm = f
        if len(nm) > 4 and slice(nm, len(nm) - 4) == ".qbk" {
            let st = os_try(fs_stat, ["/backups/" + nm])
            let mt = 0
            let sz = 0
            if st["ok"] and st["value"] != nil { mt = st["value"]["mtime"] sz = st["value"]["size"] }
            if who == "" or str_find(lower(nm), who + "-") == 0 { push(rows, [nm, mt, sz]) }
        }
    }
    if len(rows) == 0 {
        if who == "" { out(none, "dim") } else { out("No backups found for '" + who + "'.", "dim") }
        return nil
    }
    let sorted_rows = reverse(sort(rows, fn(r) { return backup_when(r[0]) + "|" + str(r[1]) }))
    out("MOST RECENT BACKUPS  (newest first)", "ok")
    out(str_pad("  WHEN", 22) + str_pad("SIZE", 10) + "FILE", "dim")
    let shown = 0
    for r in sorted_rows {
        if shown < limit {
            out("  " + str_pad(backup_when(r[0]), 20) + str_pad(size_text(r[2]), 10) + "/backups/" + r[0], "plain")
            shown = shown + 1
        }
    }
    let more = len(rows) - shown
    if more > 0 { out("  ... and " + str(more) + " older.  backups all  shows every one.", "dim") }
    else { out("  " + str(len(rows)) + " backup file(s).  Restore one with:  restore /backups/<file>", "dim") }
}

# fullscreen            real console fullscreen        window         back to a normal window
# window max            maximized window               screen [full|window|max|toggle|status]
fn c_screen(a) {
    let mode = "help"
    if len(a) > 0 { mode = lower(a[0]) }
    if mode == "fs" { mode = "full" }
    if mode == "win" { mode = "window" }
    if mode == "window" and len(a) > 1 and lower(a[1]) == "max" { mode = "max" }
    if mode == "help" or mode == "?" {
        out("SCREEN - fullscreen or window (F11 also toggles)", "ok")
        out("  fullscreen   (fs)   real fullscreen (only in Quill OS's own console window)", "plain")
        out("  window       (win)  back to a normal window         window max    a maximized window", "plain")
        out("  screen full|window|max|toggle|status    the same, in one command", "plain")
        out("  screen fit          tidy the window now (scrollbars after dragging an edge): same as running window again", "plain")
        out("  screen debug        facts about the console window (for bug reports)", "plain")
        out("The choice is remembered for the next start.", "dim")
        return nil
    }
    let r = os_screen(mode)
    if not r["ok"] { out(r["error"], "warn") return nil }
    let name = {"full": "Fullscreen", "window": "Window mode", "max": "Maximized window"}[r["mode"]]
    out(name + ": " + str(r["cols"]) + " columns x " + str(r["rows"]) + " rows.", "ok")
    if r["note"] != "" { out(r["note"], "dim") }
    if has(r, "debug") { for d in r["debug"] { out("  " + d, "plain") } }
}

fn c_wipe(a) {
    let t = os_user()
    if len(a) > 1 { out("Usage: wipe [user]", "warn") return nil }
    if len(a) == 1 { t = a[0] }
    for u in user_list() { if lower(u["name"]) == lower(t) { t = u["name"] } }
    data_start("wipe", t, "")
}

fn c_wipedisk(a) {
    data_start("diskwipe", "", "")
}

fn pw_finish(f, key) {
    if f["mode"] == "adduser" {
        let r = user_add(f["who"], f["pw"])
        if r["ok"] { out("created user " + r["name"], "ok") } else { out(r["error"], "err") }
        return nil
    }
    let r = user_passwd(f["who"], f["pw"], key)
    if not r["ok"] {
        out(r["error"], "err")
        return nil
    }
    if f["pw"] == "" { out("password removed for " + r["name"], "ok") } else { out("password changed for " + r["name"], "ok") }
    if has(r, "new_key") and r["new_key"] {
        out("A NEW recovery key was made - the old one no longer works.", "ok")
        show_key()
    }
}

# one line typed while a password is being asked for (never stored in the history)
fn pw_line(line) {
    let f = pwflow
    if has(f, "steps") { data_line(line) return nil }
    if f["step"] == "new" {
        if line == "" {
            if f["mode"] == "passwd" and lower(f["who"]) == "system" {
                f["pw"] = ""
                f["step"] = "key"
                out("Changing the System password needs the recovery key. Type it now (Esc cancels).", "warn")
                return nil
            }
            pwflow = nil
            pw_finish(f, "")
            return nil
        }
        f["pw"] = line
        f["step"] = "again"
        return nil
    }
    if f["step"] == "again" {
        if line != f["pw"] {
            pwflow = nil
            out("The two passwords were different. Nothing was changed.", "err")
            return nil
        }
        if f["mode"] == "passwd" and lower(f["who"]) == "system" {
            f["step"] = "key"
            out("Changing the System password needs the recovery key. Type it now (Esc cancels).", "warn")
            return nil
        }
        pwflow = nil
        pw_finish(f, "")
        return nil
    }
    pwflow = nil
    pw_finish(f, line)
}

fn c_deluser(a) {
    let keep = false
    let names = []
    for t in a {
        if lower(t) == "-keep" or lower(t) == "/keep" { keep = true } else { push(names, t) }
    }
    if len(names) == 0 { out("Usage: deluser <name> [-keep]      (needs administrator permission; -keep leaves the home folder)", "warn") return nil }
    if not user_is_admin() { out("Administrator permission is needed to delete users.", "err") return nil }
    let found = false
    for u in user_list() { if lower(u["name"]) == lower(names[0]) { found = true } }
    if not found { out("There is no user called '" + names[0] + "'.", "err") return nil }
    if lower(names[0]) == "system" { out("The System account cannot be deleted.", "err") return nil }
    let extra = " and their home folder"
    if keep { extra = " (their home folder is kept)" }
    out("Delete user " + names[0] + extra + " for good? (y/n)", "warn")
    pending = {"op": "deluser", "name": names[0], "keep": keep}
}

fn c_grant(a) {
    if len(a) == 0 { out("Usage: grant <user>      gives a user administrator permission (System only)", "warn") return nil }
    let r = user_grant(a[0])
    if r["ok"] { out(r["name"] + " is now an administrator.", "ok") } else { out(r["error"], "err") }
}

fn c_revoke(a) {
    if len(a) == 0 { out("Usage: revoke <user>      takes administrator permission away (System only)", "warn") return nil }
    let r = user_revoke(a[0])
    if r["ok"] { out(r["name"] + " is no longer an administrator.", "ok") } else { out(r["error"], "err") }
}

fn c_theme(a) {
    if len(a) == 0 { out("Usage: theme templeos | classic | dark | amber", "warn") return nil }
    os_set_theme(lower(a[0]))
}

fn c_volume(a) {
    if len(a) > 0 {
        let r = os_try(num, [a[0]])
        if not r["ok"] { out("Volume is a number from 0 to 100.", "err") return nil }
        snd_volume(max(0, min(100, floor(r["value"]))))
        snd_event("info")
    }
    let m = ""
    if snd_mute() { m = "  (muted)" }
    out("Volume " + str(snd_volume()) + " %" + m, "ok")
}

fn c_mute(a) {
    if len(a) > 0 {
        let w = lower(a[0])
        if w == "on" or w == "1" or w == "yes" { snd_mute(true) }
        else if w == "off" or w == "0" or w == "no" { snd_mute(false) }
        else { out("Usage: mute on | mute off", "warn") return nil }
    } else { snd_mute(not snd_mute()) }
    if snd_mute() { out("Sound is muted.", "ok") } else { out("Sound is on.", "ok") snd_event("info") }
}

fn c_beep(a) {
    let f = 880
    let ms = 150
    if len(a) > 0 {
        let r = os_try(num, [a[0]])
        if r["ok"] { f = r["value"] } else { out("Usage: beep [Hz] [milliseconds]", "warn") return nil }
    }
    if len(a) > 1 {
        let r2 = os_try(num, [a[1]])
        if r2["ok"] { ms = r2["value"] }
    }
    if not snd_beep(f, ms) { out("(no sound - muted, or volume 0)", "dim") }
}

let SOUND_NAMES = ["error", "warn", "info", "ok", "notify", "boot", "login", "logout", "shutdown", "crash"]

fn c_sound(a) {
    if len(a) > 0 {
        let w = lower(a[0])
        if w == "on" or w == "off" {
            snd_events(w == "on")
            out("System sounds " + w + ".", "ok")
            return nil
        }
        if w == "reset" or w == "repair" {
            out("Use  resetsound  to restart the sound system.", "warn")
            return nil
        }
        out("To play a system sound use  testsound " + w, "warn")
        c_testsound(a)
        return nil
    }
    let i = snd_info()
    let m = "on"
    if i["muted"] { m = "muted" }
    let e = "on"
    if not i["events"] { e = "off" }
    out("Sound: " + m + "   volume " + str(i["volume"]) + " %   system sounds " + e + "   output: " + i["backend"], "ok")
    out("Switch system sounds:  sound on | sound off", "dim")
    out("Play a system sound:  testsound <name>        Sound stopped working?  resetsound", "dim")
}

# testsound ok / testsound error / ...
fn c_testsound(a) {
    if len(a) == 0 {
        out("TESTSOUND - plays one of the system sounds. Usage:  testsound <name>", "ok")
        out("Names: " + join(SOUND_NAMES, "  "), "plain")
        return nil
    }
    let w = lower(a[0])
    let found = false
    for n in SOUND_NAMES { if n == w { found = true } }
    if not found { out("Unknown sound '" + w + "'. Names: " + join(SOUND_NAMES, " "), "warn") return nil }
    if snd_event(w, true) { out("Played the '" + w + "' sound.", "ok") }
    else { out("(no sound - muted, or volume 0)", "dim") }
}

fn c_resetsound(a) {
    let b = snd_reset()
    snd_event("ok", true)
    out("Sound system reset and restarted (output: " + b + ").", "ok")
}

# 'reset' alone never restarts anything
fn c_reset(a) {
    out("'reset' does nothing on its own.  resetsound  resets the sound system,  resetchars  resets characters and fonts.", "warn")
    out("To restart Quill OS type  restart  (or  reboot).", "dim")
}

# ---------------------------------------------------------------- test commands ------
fn c_test(a) {
    if len(a) == 0 {
        out("TEST COMMANDS - try out system features", "ok")
        out("  test loadingbar            the progress window used for long tasks", "plain")
        out("  test kernelpanic [kind]    crash the system on purpose (administrators only)", "plain")
        out("  test busy [app] [secs] [backup]   pretend an app hangs, to see the BUSY tag and the System is busy box", "plain")
        out("  test chars                 check and show every character and font Quill OS uses", "plain")
        out("  test error [name]          show an error message (corrupted, encrypted, diskfull ...)", "plain")
        out("  testsound <name>           play a system sound (testsound ok, testsound error ...)", "plain")
        out("Repairs:  resetchars (characters and fonts)   resetsound (sound system)", "dim")
        return nil
    }
    let w = lower(a[0])
    let rest = []
    let i = 1
    while i < len(a) { push(rest, a[i]) i = i + 1 }
    if w == "loadingbar" or w == "loading" or w == "progress" { job_start("demo", "Loading bar test", {"t0": os_clock(), "frames": 0}) }
    else if w == "kernelpanic" or w == "panic" { c_test_panic(rest) }
    else if w == "busy" or w == "hang" { c_test_busy(rest) }
    else if w == "chars" or w == "characters" { c_test_chars(rest) }
    else if w == "sound" { c_testsound(rest) }
    else if w == "error" or w == "errors" { c_test_error(rest) }
    else { out("Unknown test '" + w + "'. Type  test  to see them.", "warn") }
}

# test error            lists every message;   test error <name>   shows one;   test error all   shows them all
fn show_error(code) {
    let r = os_error_sample(code)
    if not r["ok"] { out(r["error"], "warn") return nil }
    out("Error: " + r["title"], "err")
    out("  " + r["what"], "plain")
    out("  What to do: " + r["fix"], "dim")
    if r["detected"] == true { out("  (the real file check found this in a sample file)", "dim") }
    else if r["detected"] == false { out("  (the sample was NOT recognised - this is a bug)", "warn") }
}

fn c_test_error(a) {
    let list = os_error_list()
    if len(a) == 0 {
        out("TEST ERROR - shows the message you would get. Usage:  test error <name>   (or  test error all)", "ok")
        for e in list { out("  " + str_pad(e[0], 13) + e[1], "plain") }
        out("Files that are really damaged, encrypted or binary give these messages when you open them.", "dim")
        return nil
    }
    let w = lower(a[0])
    if w == "all" {
        for e in list { show_error(e[0]) out("", "plain") }
        return nil
    }
    show_error(w)
}

# sprite            lists the built-in sprites     sprite <name or file>   opens it in the Sprite Editor
fn c_sprite(a) {
    if len(a) == 0 {
        out("SPRITES - small pictures with frames and animations (.qsp files). Usage:  sprite <name or file>", "ok")
        out("Built-in: " + join(sprite_lib(), "  "), "plain")
        out("Type  sprite new  or just  sprite editor  to start a new one. Programs use sprite_text() and sprite_draw().", "dim")
        return nil
    }
    let w = a[0]
    if lower(w) == "new" or lower(w) == "editor" { os_launch("/system/apps/spriteeditor.q", []) return nil }
    let lib = sprite_lib()
    for n in lib {
        if lower(n) == lower(w) or lower(n) == lower(w) + ".qsp" { os_launch("/system/apps/spriteeditor.q", ["@sprites/" + n]) return nil }
    }
    os_launch("/system/apps/spriteeditor.q", [P(w)])
}

# model             lists the built-in 3D models     model <name or file>   shows it     model edit <name or file>   Model Editor
# model new         starts a new model               model import <file.obj>   turns a Wavefront .obj into a .qm3 and opens it
fn model_lib_name(w) {
    for n in model_lib() {
        if lower(n) == lower(w) or lower(n) == lower(w) + ".qm3" { return n }
    }
    return ""
}

# lock                 locks the session now (also F10, or Ctrl+Q then Lock)
# lock timeout <minutes | off>   how long without any key or mouse use before this account locks by itself (default 5)
fn c_lock(a) {
    let key = "autolock_" + os_user()
    if len(a) > 0 and (lower(a[0]) == "timeout" or lower(a[0]) == "auto" or lower(a[0]) == "status") {
        if len(a) < 2 {
            let v = os_cfg_get(key, "5")
            if lower(v) == "off" { out("Auto lock is OFF for " + os_user() + ".   lock timeout <minutes>  turns it on.", "ok") }
            else { out("This session locks by itself after " + v + " minute(s) of no activity.   lock timeout <minutes | off>  changes it.", "ok") }
            return nil
        }
        let w = lower(a[1])
        if w == "off" or w == "never" or w == "0" { os_cfg_set(key, "off") out("Auto lock is now OFF for " + os_user() + ".", "ok") return nil }
        let r = os_try(num, [w])
        if not r["ok"] or r["value"] < 1 or r["value"] > 1440 { out("Type a number of minutes from 1 to 1440, or  off.", "err") return nil }
        os_cfg_set(key, str(floor(r["value"])))
        out("This session now locks by itself after " + str(floor(r["value"])) + " minute(s) of no activity.", "ok")
        return nil
    }
    if len(a) > 0 { out("Usage:  lock   |   lock timeout <minutes | off>", "err") return nil }
    os_lock()
}

fn c_model(a) {
    if len(a) == 0 {
        out("3D MODELS - low-poly models with colours, parts and animations (.qm3 files). Usage:  model <name or file>", "ok")
        out("Built-in: " + join(model_lib(), "  "), "plain")
        out("model edit <name or file>   opens the Model Editor     model new   starts a new model     model import <file.obj>   converts an .obj", "dim")
        out("Programs show a model with:  let m = model_text(fs_read(path))   model_draw(m[\"id\"], x, y, w, h, {\"ry\": 40})", "dim")
        return nil
    }
    let w = lower(a[0])
    if w == "new" or w == "editor" { os_launch("/system/apps/modeleditor.q", []) return nil }
    if w == "edit" {
        if len(a) < 2 { os_launch("/system/apps/modeleditor.q", []) return nil }
        let ln = model_lib_name(a[1])
        if ln != "" { os_launch("/system/apps/modeleditor.q", ["@models/" + ln]) return nil }
        os_launch("/system/apps/modeleditor.q", [P(a[1])])
        return nil
    }
    if w == "import" {
        if len(a) < 2 { out("Usage:  model import <file.obj> [name]", "err") return nil }
        let src = P(a[1])
        let r = os_try(fs_read, [src])
        if not r["ok"] { out(r["error"], "err") return nil }
        let nm = "model"
        if len(a) > 2 { nm = a[2] } else {
            let parts = split(src, "/")
            nm = parts[len(parts) - 1]
            if str_ends(lower(nm), ".obj") { nm = slice(nm, 0, len(nm) - 4) }
        }
        let d = os_try(model_from_obj, [r["value"], nm])
        if not d["ok"] { out(d["error"], "err") return nil }
        let dir = "/home/" + os_user() + "/models"
        if not fs_isdir(dir) { os_try(fs_mkdir, [dir]) }
        let dest = dir + "/" + nm + ".qm3"
        let wr = os_try(fs_write, [dest, model_serialize(d["value"])])
        if not wr["ok"] { out(wr["error"], "err") return nil }
        out("Imported " + str(len(d["value"]["verts"])) + " points, " + str(len(d["value"]["faces"])) + " faces to " + dest, "ok")
        os_launch("/system/apps/modeleditor.q", [dest])
        return nil
    }
    let ln = model_lib_name(a[0])
    if ln != "" { os_launch("/system/apps/modelviewer.q", ["@models/" + ln]) return nil }
    os_launch("/system/apps/modelviewer.q", [P(a[0])])
}

fn demo_work() {
    let el = os_clock() - job["t0"]
    let pct = floor(el * 100 / 6)
    job["frames"] = job["frames"] + 1
    let steps = ["Reading files", "Checking permissions", "Copying data", "Verifying", "Finishing up"]
    if pct >= 100 {
        let fr = job["frames"]
        job_end()
        out("Loading bar test finished: the bar filled in 6 seconds (" + str(fr) + " updates).", "ok")
        return nil
    }
    job["pct"] = pct
    job["detail"] = steps[min(4, floor(pct / 20))] + " ..."
}

# test busy                  hangs THIS Terminal for 12 s     test busy 30        for 30 s
# test busy <name> or #<pid>  hangs another open app (type ps to see them)
# test busy ... backup        also saves the disk when the test ends (a test saves nothing otherwise)
fn c_test_busy(a) {
    let target = ""
    let secs = 12
    let save = false
    let help = false
    for w in a {
        let lw = lower(w)
        if lw == "backup" or lw == "save" { save = true }
        else if lw == "help" or lw == "?" { help = true }
        else if slice(w, 0, 1) == "#" { target = slice(w, 1) }
        else {
            let t = w
            if len(t) > 1 and slice(t, len(t) - 1) == "s" { t = slice(t, 0, len(t) - 1) }
            let r = os_try(num, [t])
            if r["ok"] { secs = r["value"] } else { target = w }
        }
    }
    if help {
        out("TEST BUSY - pretend an app is stuck, to see the BUSY tag and the 'System is busy' box", "ok")
        out("  test busy                  hang this Terminal for 12 seconds", "plain")
        out("  test busy 30               ... for 30 seconds (2 to 120)", "plain")
        out("  test busy system           a pretend SYSTEM job (the small box with a progress bar, as when restoring a backup)", "plain")
        out("  test busy <name>           hang another open app instead (type ps to list them); #<pid> works too", "plain")
        out("  test busy ... backup       save the disk when the test ends (a test saves nothing otherwise)", "plain")
        out("The tag shows after 0.5 s, the box after 1.5 s. Esc or the 10 s deadline end the test; no app is really stopped.", "dim")
        return nil
    }
    let r = os_test_busy(target, secs, save)
    if not r["ok"] { out(r["error"], "err") return nil }
    if has(r, "done") { return nil }
    out("Busy test armed on " + r["name"] + " (pid " + str(r["pid"]) + "), " + str(r["seconds"]) + " s. It starts on that app's next move - the whole screen will freeze on purpose.", "ok")
    if save { out("The disk will be saved when the test ends.", "dim") }
    else { out("Nothing will be saved.", "dim") }
}

fn c_test_panic(a) {
    let kinds = os_panic_kinds()
    if len(a) == 0 {
        out("TEST KERNELPANIC - crashes Quill OS on purpose to try out the panic screen. Usage:  test kernelpanic <kind>", "ok")
        for k in kinds { out("  " + str_pad(k[0], 10) + k[1], "plain") }
        out("Save your work first: everything open is lost. The panic screen offers R (restart) or Q (quit).", "dim")
        return nil
    }
    let kind = lower(a[0])
    let ok = false
    for k in kinds { if k[0] == kind { ok = true } }
    if not ok { out("Unknown kind '" + kind + "'. Type  test kernelpanic  to see them.", "err") return nil }
    if not user_is_admin() { out("Only an administrator can trigger a kernel panic.", "err") return nil }
    pending = {"op": "panic", "kind": kind}
    out("This crashes Quill OS (kind: " + kind + "). Anything unsaved is LOST. Type y to continue, anything else cancels:", "warn")
}

fn chars_rows(chars, per) {
    let row = ""
    let n = 0
    for c in chars {
        if c != " " {
            row = row + c + " "
            n = n + 1
            if n >= per { out("   " + row, "plain") row = "" n = 0 }
        }
    }
    if row != "" { out("   " + row, "plain") }
}

fn c_test_chars(a) {
    out("TEST CHARS - every character and font Quill OS uses", "ok")
    let r = os_chars_check()
    out("Console encoding: " + r["encoding"] + "     Characters: " + str(r["total"]) + "     Fonts: " + str(len(r["fonts"])), "dim")
    out("", "plain")
    out("CHARACTERS (as drawn on this screen)", "ok")
    for g in r["groups"] {
        out(g["name"] + " (" + str(len(g["chars"])) + ")", "dim")
        chars_rows(g["chars"], 32)
    }
    out("", "plain")
    out("FONTS", "ok")
    for f in r["fonts"] {
        out(f["name"] + " - " + str(f["glyphs"]) + " glyphs", "dim")
        for ln in f["lines"] { out("   " + ln, "plain") }
    }
    out("", "plain")
    let bad = len(r["problems"]) + r["font_errors"]
    if bad == 0 {
        out("RESULT: all " + str(r["total"]) + " characters and " + str(len(r["fonts"])) + " fonts are fine.", "ok")
        if r["fix"] != "" { out("(repairs are active for: " + r["fix"] + " - type  resetchars  to put the originals back)", "dim") }
        return nil
    }
    out("RESULT: " + str(bad) + " problem(s) found:", "err")
    for p in r["problems"] { out("   " + p["code"] + "  " + p["ch"] + "   " + p["why"], "err") }
    for f in r["fonts"] { for e in f["errors"] { out("   " + f["name"] + ": " + e, "err") } }
    out("Type  resetchars  to repair them (resets every character and every font).", "warn")
}

fn c_resetchars(a) {
    out("RESETCHARS - resetting every character and every font to its default...", "ok")
    let r = os_chars_reset()
    if r["before"] != "" { out("Cleared the earlier repairs (" + r["before"] + ").", "dim") }
    if r["fixed"] == "" and r["font_errors"] == 0 {
        out("All " + str(r["total"]) + " characters and all fonts are fine - nothing needed repairing.", "ok")
        return nil
    }
    if r["fixed"] != "" {
        out("This computer cannot show: " + r["fixed"] + "   - plain look-alike characters are used instead (saved).", "warn")
        for p in r["problems"] { out("   " + p["code"] + "  " + p["why"], "dim") }
    }
    if r["font_errors"] > 0 {
        for f in r["fonts"] { for e in f["errors"] { out("   " + f["name"] + ": " + e, "err") } }
        out("Font files are part of /system and are rebuilt on every start - type  restart  to rebuild them.", "warn")
    }
}

fn c_media(a) {
    if len(a) > 0 {
        let p = join(a, " ")
        if lower(p) == "off" { p = "" }
        let r = media_set(p)
        if not r["ok"] { out(r["error"], "err") return nil }
    }
    let d = media_dir()
    if d == "" {
        out("No music folder is set. Use:  media <real folder>   e.g.  media C:\\Users\\%USERNAME%\\Music", "warn")
    } else {
        let names = fs_list("/media")
        out("Music folder: " + d + "   (" + str(len(names)) + " item(s), shown as /media)", "ok")
        out("Type  player  to play it.", "dim")
    }
}

# a song name or path -> the file ("@songs/name.qav" for a built-in song), or ""
fn find_song(name) {
    let cands = [P(name), P(name + ".qav"), "/home/" + os_user() + "/songs/" + name, "/home/" + os_user() + "/songs/" + name + ".qav"]
    for c in cands {
        if str_ends(lower(c), ".qav") and fs_exists(c) and not fs_isdir(c) { return c }
    }
    let lib = qav_lib()
    for n in lib {
        if lower(n) == lower(name) or lower(n) == lower(name) + ".qav" { return "@songs/" + n }
    }
    return ""
}

fn mmss(ms) {
    let s = floor(ms / 1000)
    let r = str(floor(s / 60)) + ":"
    if s % 60 < 10 { r = r + "0" }
    return r + str(s % 60)
}

# composer | compose [song]      the Music Composer, new or with a song (a .qav file or a built-in song name)
fn c_composer(a) {
    if len(a) == 0 { os_launch("/system/apps/composer.q", []) return nil }
    let name = join(a, " ")
    let f = find_song(name)
    if f == "" {
        let p = P(name)
        if not str_ends(lower(p), ".qav") { p = p + ".qav" }
        if fs_exists(p) { f = p }
    }
    if f == "" { out("There is no song called '" + name + "'. Type  composer  to start a new one (built-in songs: " + join(qav_lib(), " ") + ").", "err") return nil }
    os_launch("/system/apps/composer.q", [f])
}

# comp [file] | comp check <file>      the Compiler (a .q program), or Compile Check right here in the Terminal
fn c_comp(a) {
    if len(a) == 0 { os_launch("/system/apps/compiler.q", []) return nil }
    let check = false
    let words = a
    if lower(a[0]) == "check" {
        check = true
        words = slice(a, 1)
        if len(words) == 0 { out("Usage: comp check <file.q>   (finds the mistakes; runs nothing)", "warn") return nil }
    }
    let p = P(join(words, " "))
    if not fs_exists(p) and fs_exists(p + ".q") { p = p + ".q" }
    if not fs_exists(p) or fs_isdir(p) { out("There is no program " + p, "err") return nil }
    if not check { os_launch("/system/apps/compiler.q", [p]) return nil }
    let r = comp_check(fs_read(p))
    out("Compile Check: " + p, "ok")
    out("  " + str(r["lines"]) + " lines, " + str(r["nodes"]) + " nodes, " + str(r["functions"]) + " function(s)", "dim")
    for d in r["diags"] {
        let kind = "warn"
        if d[0] == "error" { kind = "err" }
        out("  line " + str(d[1]) + "   " + d[0] + ": " + d[2], kind)
    }
    if r["ok"] { out("OK - " + str(r["errors"]) + " errors, " + str(r["warnings"]) + " warnings. Nothing was run.", "ok") }
    else { out(str(r["errors"]) + " error(s), " + str(r["warnings"]) + " warning(s). Nothing was run.", "err") }
}

# physics | phys [scene]      the Physics Lab, new or with a scene (a .qph file or a built-in scene name)
fn c_physics(a) {
    if len(a) == 0 { os_launch("/system/apps/physics.q", []) return nil }
    let name = join(a, " ")
    let lib = ""
    for nm in phys_lib() {
        if lower(nm) == lower(name) or lower(nm) == lower(name) + ".qph" { lib = nm }
    }
    if lib != "" { os_launch("/system/apps/physics.q", ["@physics/" + lib]) return nil }
    let p = P(name)
    if not str_ends(lower(p), ".qph") and not fs_exists(p) { p = p + ".qph" }
    if not fs_exists(p) { out("There is no scene called '" + name + "'. Type  physics  to start a new one (built-in scenes: " + join(phys_lib(), " ") + ").", "err") return nil }
    os_launch("/system/apps/physics.q", [p])
}

# Play <song.qav> | Play <notes ...> | Play stop|pause|resume
fn c_play(a) {
    let st = qav_state()
    if len(a) == 0 {
        if st["title"] == "" and st["label"] == "" and st["state"] == "stopped" {
            out("Usage:  Play <song>   (a .qav file, or the name of a built-in song)      Play o4 q E E F G   (notes)      Play stop | pause | resume", "warn")
            out("Built-in songs: " + join(qav_lib(), "  ") + "      Type  jukebox  for the song player.", "dim")
            return nil
        }
        let name = st["title"]
        if name == "" { name = "(untitled)" }
        out(st["state"] + ":  " + name + "   " + mmss(st["pos"]) + " / " + mmss(st["len"]), "ok")
        return nil
    }
    let w = lower(a[0])
    if len(a) == 1 and w == "stop" { qav_stop() out("Stopped.", "ok") return nil }
    if len(a) == 1 and w == "pause" { qav_pause() out("Paused.", "ok") return nil }
    if len(a) == 1 and w == "resume" { qav_resume() return nil }
    if len(a) == 1 {
        let f = find_song(a[0])
        if f != "" {
            let r = nil
            if str_starts(f, "@songs/") { r = os_try(qav_lib_read, [slice(f, 7)]) } else { r = os_try(fs_read, [f]) }
            if not r["ok"] { out(r["error"], "err") return nil }
            let pr = qav_play(r["value"], 0, 0, f)
            if pr["ok"] {
                let nm = pr["title"]
                if nm == "" { nm = f }
                out("Playing " + nm + "  (" + mmss(pr["length"]) + ")   -  Play stop  ends it", "ok")
                if pr["warnings"] > 0 { out(str(pr["warnings"]) + " warning(s): open the song in the Music Composer (type  composer <song>)", "warn") }
            } else {
                out(f + ", line " + str(pr["line"] + 1) + ": " + pr["error"], "err")
            }
            return nil
        }
        if str_ends(lower(a[0]), ".qav") { out("No song called " + a[0], "err") return nil }
    }
    let r2 = os_try(play, [join(a, " ")])
    if r2["ok"] { out("Playing.", "ok") } else { out(r2["error"], "err") }
}

fn c_music(a) {
    let st = music_state()
    if len(a) == 0 {
        if st["state"] == "idle" and st["title"] == "" { out("Nothing is playing.  Type  player  or  music <file under /media>", "dim") return nil }
        out(st["state"] + ":  " + st["title"] + "   " + str(floor(st["pos"] / 1000)) + " s / " + str(floor(st["len"] / 1000)) + " s   (track " + str(st["index"]) + " of " + str(st["count"]) + ")", "ok")
        if st["state"] == "error" { out(st["error"], "err") }
        return nil
    }
    let w = lower(a[0])
    if w == "pause" { music_pause() }
    else if w == "resume" or w == "play" and len(a) == 1 { music_resume() }
    else if w == "stop" { music_stop() out("Stopped.", "ok") }
    else if w == "next" { music_next() }
    else if w == "prev" or w == "previous" { music_prev() }
    else if w == "shuffle" { music_shuffle(not st["shuffle"]) out("Shuffle " + str(music_shuffle()), "ok") }
    else if w == "repeat" {
        let m = "off"
        if len(a) > 1 { m = lower(a[1]) }
        music_repeat(m)
        out("Repeat " + music_repeat(), "ok")
    }
    else {
        let p = join(a, " ")
        if str_starts(lower(a[0]), "play") and len(a) > 1 {
            let rest = []
            let i = 1
            while i < len(a) { push(rest, a[i]) i = i + 1 }
            p = join(rest, " ")
        }
        if not str_starts(p, "/") { p = "/media/" + p }
        let r = music_play(p)
        if r["ok"] { out("Playing " + p, "ok") } else { out(r["error"], "err") }
    }
}

fn usb_describe(d) {
    let t = d["drive"] + ":"
    if d["label"] != "" { t = t + " (" + d["label"] + ", " + d["size_text"] + ")" }
    else { t = t + " (" + d["size_text"] + ")" }
    return t
}

fn usb_notice(ev) {
    if ev["type"] == "added" {
        let who = usb_describe(ev)
        out("", "plain")
        out("USB drive detected: " + who, "warn")
        out("You must MOUNT it before you can open it or write / export to or from it:", "warn")
        out("      mount " + ev["drive"] + ":", "ok")
        out("Once mounted it appears as /usb/" + ev["drive"] + "  -  use Cp, Mv, Cat, Echo > file, Import and Export with it.", "dim")
        out("Type  unmount " + ev["drive"] + ":  before unplugging it.", "dim")
    } else if ev["type"] == "removed" {
        out("USB drive " + ev["drive"] + ": was removed (it has been unmounted).", "warn")
    }
}

fn tick() {
    let bt = os_test_busy_result()
    if bt != nil { out(bt, "ok") }
    scroll_step()
    if job != nil { job_step() return nil }
    if keymodal == "" { show_key() }
    let evs = usb_events("term")
    let i = 0
    while i < len(evs) {
        usb_notice(evs[i])
        i = i + 1
    }
}

fn c_mount(a) {
    if len(a) == 0 {
        let ds = usb_list()
        if len(ds) == 0 { out("No USB drives detected.", "dim") return nil }
        let i = 0
        while i < len(ds) {
            let d = ds[i]
            let state = "not mounted"
            if d["mounted"] { state = "mounted at /usb/" + d["drive"] }
            let kind = "USB"
            if not d["removable"] { kind = "fixed disk (administrator)" }
            out(usb_describe(d) + "   " + kind + "   " + state, "plain")
            i = i + 1
        }
        out("Mount a drive with:  mount <letter>:", "dim")
        return nil
    }
    let r = usb_mount(a[0])
    if r["ok"] {
        out("Mounted at " + r["path"] + ".  Try:  dir " + r["path"] + "   or   cp notes.txt " + r["path"] + "/", "ok")
    } else { out(r["error"], "err") }
}

fn c_unmount(a) {
    if len(a) == 0 { out("Usage: unmount <drive letter>   e.g.  unmount E:", "warn") return nil }
    let r = usb_unmount(a[0])
    if r["ok"] { out("Unmounted " + a[0] + " - it is safe to unplug the drive.", "ok") }
    else { out(r["error"], "err") }
}

# ---------------------------------------------------------------- jobs with a progress window ------
# A task that takes a while is done in small steps from tick(); a window with a green progress bar is drawn over the
# terminal until it is finished, then it disappears and the result is printed here.  Esc cancels.
fn job_start(kind, title, data) {
    job = data
    job["kind"] = kind
    job["title"] = title
    job["pct"] = 0
    job["detail"] = ""
    os_busy(2)
    job_step()
}

fn job_end() {
    job = nil
    os_busy(false)
}

fn job_fail(why) {
    job_end()
    out(why, "err")
}

fn job_step() {
    if job == nil { return nil }
    let r = os_try(job_work, [])
    if not r["ok"] { job_fail(r["error"]) }
}

fn job_work() {
    let k = job["kind"]
    if k == "find" { find_work() }
    else if k == "copy" { copy_work() }
    else if k == "rm" { rm_work() }
    else if k == "demo" { demo_work() }
    else if k == "publish" { publish_work() }
}

fn job_cancel() {
    let k = job["kind"]
    if k == "publish" { os_site_cancel() }
    let done_n = 0
    if has(job, "i") { done_n = job["i"] }
    job_end()
    out("Cancelled.", "warn")
}

fn find_work() {
    let n = 0
    while n < 4 and job["qi"] < len(job["queue"]) and len(job["found"]) < 100 {
        let path = job["queue"][job["qi"]]
        job["qi"] = job["qi"] + 1
        job["detail"] = path
        let r = os_try(fs_list, [path])
        if r["ok"] {
            for nm in r["value"] {
                let cl = nm
                if str_ends(nm, "/") { cl = slice(nm, 0, len(nm) - 1) }
                let full = path + "/" + cl
                if path == "/" { full = "/" + cl }
                if str_find(lower(cl), job["needle"]) >= 0 { push(job["found"], full) }
                if str_ends(nm, "/") and full != "/system" { push(job["queue"], full) }
            }
        }
        n = n + 1
    }
    let total = len(job["queue"])
    let pct = floor(job["qi"] * 100 / total)
    if pct > job["pct"] { job["pct"] = pct }
    if job["qi"] >= total or len(job["found"]) >= 100 {
        let found = job["found"]
        job_end()
        for f in found {
            let kd = "open"
            if fs_isdir(f) { kd = "cd" }
            outl("  " + f, "link", [kd, f])
        }
        out(str(len(found)) + " match(es)", "ok")
    }
}

fn collect_copy(src, dst, ops) {
    if fs_isdir(src) {
        push(ops, ["d", dst])
        for nm in fs_list(src) {
            let cl = nm
            if str_ends(nm, "/") { cl = slice(nm, 0, len(nm) - 1) }
            collect_copy(src + "/" + cl, dst + "/" + cl, ops)
        }
    } else { push(ops, ["f", src, dst]) }
}

fn copy_work() {
    let n = 0
    let ops = job["ops"]
    while n < 12 and job["i"] < len(ops) {
        let op = ops[job["i"]]
        job["i"] = job["i"] + 1
        job["detail"] = op[1]
        if op[0] == "d" {
            let r = os_try(fs_mkdir, [op[1]])
            if not r["ok"] { job_fail("Copy stopped: " + r["error"]) return nil }
        } else {
            let r = os_try(fs_cp, [op[1], op[2]])
            if not r["ok"] {
                if str_find(r["error"], "disk full") >= 0 { job_fail("Copy stopped: the disk is full.") return nil }
                push(job["skipped"], op[1] + "  (" + r["error"] + ")")
            }
        }
        n = n + 1
    }
    job["pct"] = floor(job["i"] * 100 / len(ops))
    if job["i"] >= len(ops) {
        let sk = job["skipped"]
        let target = job["dst"]
        let total = len(ops)
        job_end()
        out("copied " + str(total - len(sk)) + " item(s) to " + target, "ok")
        if len(sk) > 0 {
            out(str(len(sk)) + " file(s) could not be copied:", "warn")
            let shown = 0
            for line in sk {
                if shown < 5 { out("  " + line, "warn") }
                shown = shown + 1
            }
        }
    }
}

fn collect_rm(path, ops) {
    if fs_isdir(path) {
        for nm in fs_list(path) {
            let cl = nm
            if str_ends(nm, "/") { cl = slice(nm, 0, len(nm) - 1) }
            collect_rm(path + "/" + cl, ops)
        }
        push(ops, ["d", path])
    } else { push(ops, ["f", path]) }
}

fn rm_work() {
    let n = 0
    let ops = job["ops"]
    while n < 25 and job["i"] < len(ops) {
        let op = ops[job["i"]]
        job["i"] = job["i"] + 1
        job["detail"] = op[1]
        let r = os_try(fs_rm, [op[1], false])
        if not r["ok"] { job_fail("Delete stopped at " + op[1] + ": " + r["error"]) return nil }
        n = n + 1
    }
    job["pct"] = floor(job["i"] * 100 / len(ops))
    if job["i"] >= len(ops) {
        let names = job["names"]
        job_end()
        for nm in names { out("deleted " + nm, "ok") }
    }
}

# draws the progress window
fn draw_job(t, w, h) {
    let bw = max(24, min(w - 4, 56))
    let o = frame_box(t, w, h, bw, 8, job["title"])
    let x = o[0]
    let y = o[1]
    let d = job["detail"]
    if len(d) > bw - 6 { d = "..." + slice(d, len(d) - (bw - 9), len(d)) }
    win_text(x + 3, y + 2, d, t["fg"], t["bg"])
    let inner = bw - 12
    let filled = floor(inner * job["pct"] / 100)
    win_rect(x + 3, y + 4, inner, 1, "#404040")
    if filled > 0 { win_rect(x + 3, y + 4, filled, 1, "#00c800") }
    win_text(x + 4 + inner, y + 4, str_rjust(str(job["pct"]) + "%", 4), t["fg"], t["bg"])
    win_text(x + 3, y + 6, "Esc cancels", t["dim"], t["bg"])
}

fn shortcut_sections() {
    return [
        ["general", "EVERYWHERE", [
            ["Shift+Tab", "go back to the previous app (both stay open; press it again to come back)"],
            ["Shift+Ctrl", "tap Shift and Ctrl together: the list of open apps - Up/Down or Tab choose, Enter switches, Esc cancels, 1-9 picks one, or click an app"],
            ["Ctrl+Q", "Logout / Reboot / Shutdown buttons (each one asks you to confirm first)"],
            ["Ctrl+T", "inside an app: a Terminal on the right-hand side. Ctrl+T or Esc closes it"],
            ["F10", "lock the session (only your own password unlocks it)"],
            ["F11", "fullscreen / window (also the commands  fullscreen  and  window)"],
            ["F12", "close the current app (the Terminal itself stays open)"],
            ["Esc", "cancel a running task or an unfinished command"]]],
        ["terminal", "THE TERMINAL", [
            ["Up / Down", "earlier / later commands"],
            ["Tab", "open Auto Complete (then Up/Down, Enter)"],
            ["PgUp / PgDn", "scroll"],
            ["Ctrl+L", "clear the screen"],
            ["Drag the mouse", "highlight text (a plain click still opens a listed name)"],
            ["Ctrl+C   Ctrl+V", "copy the highlighted text (nothing highlighted: cancel the line) / paste"],
            ["", "Short names that open apps:  ed  comp  composer  compose  physics  phys  site  webdev  sprite  model  files  hexcolor"]]],
        ["editor", "THE EDITOR", [
            ["Ctrl+S   Ctrl+P", "save / save as"],
            ["Ctrl+O   Ctrl+F", "open a file / find"],
            ["Ctrl+Z   Ctrl+Y", "undo / redo"],
            ["Ctrl+A   Ctrl+L", "select everything / select the line"],
            ["Alt+C", "save a .q program and open it in the Compiler"],
            ["Alt+I", "the Insert tool (HTML, sprite and model phrases)"],
            ["Alt+H", "sideways scrolling: smooth or whole pages"],
            ["Alt+K", "check a sprite or model file"],
            ["Alt+Q   Alt+D   Alt+S", "in .txt files: spelling suggestions / add a word / spell check on or off"],
            ["F5", "open a .qsp sprite or .qm3 model in its editor"]]],
        ["compiler", "THE COMPILER", [
            ["F6  or  C", "Compile Check: find the mistakes, run nothing, write nothing"],
            ["F5  or  R", "compile and run (a program with a draw function starts as an app)"],
            ["F7  or  B", "compile to a .qc file on your computer"],
            ["F8  or  L", "the stack-code listing"],
            ["Up / Down", "choose the next problem"],
            ["Enter  or  E", "open the Editor at the problem"],
            ["O", "open another program"],
            ["F1   Esc", "help / close"]]],
        ["composer", "THE MUSIC COMPOSER", [
            ["A - G", "type a note   (1-6 pick the length, . dotted, T triplet, Z / X octave, # sharp, Space a rest)"],
            ["Up / Down", "change the last note a semitone"],
            ["[  ]", "change the last note's length"],
            ["W", "type the words under the notes"],
            ["Enter   P", "play from the start / from the cursor"],
            ["F2", "title, artist, tempo, meter, voice, volume, loop"],
            ["Ctrl+S   Ctrl+Z   Ctrl+Y", "save / undo / redo"]]],
        ["physics", "THE PHYSICS LAB", [
            ["1 - 0", "pick a tool: Select Hand Circle Box Triangle Ground Hinge Rod Rope Spring"],
            ["Space   .   R", "play or pause / one step / put everything back"],
            ["Enter   Del   D", "the body's details / remove it / copy it"],
            ["V   C   G", "speed arrows / contact points / grid"],
            ["[  ]   +  -   F", "slower / faster, zoom, fit the whole scene"],
            ["F2", "gravity and the scene name"],
            ["Ctrl+S P O N   Ctrl+Z Y", "save / save as / open / new, undo / redo"]]],
        ["website", "THE WEBSITE DEVELOPER", [
            ["Up / Down", "choose a site or a file (PgUp / PgDn / Home / End jump)"],
            ["Enter   E", "open the site, or edit the file in the Editor"],
            ["N", "new site, or new file inside a site"],
            ["P", "preview the site"],
            ["U", "publish the site to Cloudflare Pages"],
            ["X", "copy the site to a folder on your computer"],
            ["S", "settings: Cloudflare account, token, images folder"],
            ["D   Delete", "delete the chosen file (asks first)"],
            ["Esc   Backspace", "go back / close"]]],
        ["sprite", "THE SPRITE EDITOR", [
            ["Arrows   Space", "move the cursor / paint (a mouse click or drag paints too)"],
            ["P  E  F  I  M", "pencil / eraser / fill / colour picker / mirror"],
            ["L  B  J  G", "line / rectangle / circle / outline or filled   (Q removes the last shape, K turns shapes into pixels)"],
            ["1 - 9   [  ]", "choose a colour / previous or next colour"],
            ["X   C", "see-through colour / add a colour"],
            [",  .   PgUp  PgDn", "previous / next frame"],
            ["N  U  D  R", "new frame / copy frame / delete frame / rename frame"],
            ["A   V", "make an animation / preview another animation"],
            ["Ctrl+arrows   H", "shift the picture / flip it"],
            ["W   O   Z", "canvas size / onion skin / zoom"],
            ["Ctrl+S  O  Z  Y", "save / open / undo / redo"],
            ["T   F1   Esc", "sprite name / help / quit"]]],
        ["modeleditor", "THE MODEL EDITOR", [
            ["Tab   1 - 6", "change the list: Points, Faces, Lines, Parts, Colours, Anims"],
            ["[  ]   PgUp  PgDn", "choose the previous / next item"],
            ["Arrows   + -   0", "turn the model / zoom / reset the view"],
            ["M   R   G", "solid or wire / spin / show points"],
            ["x X  y Y  z Z", "move the chosen point down / up by the step   (,  . change the step, E types exact numbers)"],
            ["A   U   D", "new point / copy of the point / delete"],
            ["Space   F   L", "pick points in order / make a face from them / make a line   (Esc clears the picks)"],
            ["C   R   P", "on a face: next colour / turn it round / move it to the current part"],
            ["N   E   Enter", "colours, parts and anims: new / edit (pivot) / use it"],
            [":", "the command line (scale 2, move 0 1 0, rotate y 45, mirror x, add sphere ...)"],
            ["Ctrl+S  O  Z  Y", "save / open / undo / redo"],
            ["T   V   F1   Esc", "model name / open in the viewer / help / quit"]]],
        ["modelviewer", "THE MODEL VIEWER", [
            ["Arrows   ,  .", "turn the model / roll it"],
            ["+  -   0", "zoom / reset the view"],
            ["M   S", "solid, wire or both / shading on or off"],
            ["R   A   Space", "spin / next animation / play the animation"],
            ["E   L", "edit in the Model Editor / back to the list"],
            ["F1   Esc", "help / back to the list (Esc again closes)"]]],
        ["hexcolor", "HEX COLOR", [
            ["Click a bar   Up / Down", "set a colour channel / choose the red, green or blue bar"],
            ["Left / Right", "change the chosen channel by 1 (PgUp / PgDn by 16, Home / End = 0 / 255)"],
            ["C  R  P  N", "copy the colour as hex / rgb() / plain r, g, b / its CSS name"],
            ["Tab   /", "type a hex code (#ff8800), rgb(255, 136, 0), 255 136 0 or a colour name; the list of names filters as you type"],
            ["Enter", "apply the chosen name"],
            ["Esc", "clear the text box / close"]]],
        ["files", "FILES", [
            ["Enter", "open the file or folder (a .q opens in the Editor, .qav in the Composer, .qph in the Physics Lab)"],
            ["E   P", "edit / play a song in the Jukebox"],
            ["I", "install a .q program"],
            ["N   V   Delete", "new folder / paste / delete"]]]
    ]
}

fn c_shortcuts(a) {
    let secs = shortcut_sections()
    let word = ""
    if len(a) > 0 { word = join(a, " ") }
    let shown = pick_sections(secs, word)
    if len(shown) == 0 {
        out("There is no shortcut section called '" + word + "'.", "err")
        out("Sections:  " + section_ids(secs), "plain")
        return nil
    }
    if word == "" {
        out("KEYBOARD SHORTCUTS", "ok")
        out("Type  shortcuts <section>  to see just one:  " + section_ids(secs), "dim")
    }
    for s in shown {
        heading(s[1])
        rows_out(s[2], 26)
    }
}

fn gb_text(n) {
    if n < 0 { return "unknown" }
    if n >= 1073741824 { return str(round(n / 1073741824, 1)) + " GB" }
    return size_text(n)
}

fn bar_text(pct, width) {
    if pct < 0 { return "[" + str_rep("?", width) + "]" }
    let n = floor(pct * width / 100)
    return "[" + str_rep("#", n) + str_rep(".", width - n) + "]"
}

fn c_date(a) {
    let st = os_stats()
    out(st["date_long"], "ok")
    out("Day of the week: " + st["weekday_full"] + "     Date: " + st["date"] + "     Time: " + st["time"], "plain")
}

fn c_memory(a) {
    let m = os_sysinfo()
    out("MEMORY (the computer Quill OS is running on)", "ok")
    out("  Total       " + gb_text(m["mem_total"]), "plain")
    out("  In use      " + gb_text(m["mem_used"]) + "   (" + str(m["mem"]) + "%)", "plain")
    out("  Free        " + gb_text(m["mem_free"]), "plain")
    out("  " + bar_text(m["mem"], 40), "ok")
    if m["swap_total"] > 0 { out("  Page file   " + gb_text(m["swap_used"]) + " of " + gb_text(m["swap_total"]) + " in use", "plain") }
    out("Quill OS itself uses " + gb_text(m["proc_mem"]) + ".", "dim")
    out("Virtual disk: type  df.   Running apps: type  ps.", "dim")
}

fn c_cpu(a) {
    let m = os_sysinfo()
    out("CPU (the computer Quill OS is running on)", "ok")
    if m["cpu_name"] != "" { out("  Processor   " + m["cpu_name"], "plain") }
    out("  Cores       " + str(m["cores"]) + " (logical)", "plain")
    if m["cpu_mhz"] > 0 { out("  Speed       " + str(m["cpu_mhz"]) + " MHz", "plain") }
    if m["cpu"] >= 0 { out("  Load        " + str(m["cpu"]) + "%", "plain") out("  " + bar_text(m["cpu"], 40), "ok") }
    else { out("  Load        not available on this computer", "dim") }
    out("Quill OS has used " + str(m["proc_cpu_seconds"]) + " s of processor time since it started.", "dim")
    out("Apps inside Quill OS (CPU ms used) - type  ps  for the full list:", "dim")
    for p in os_ps() { out("  " + str_pad(p["name"], 18) + str(p["cpu"]) + " ms", "plain") }
}

fn c_fps(a) {
    let cur = os_fps_cap()
    if len(a) == 0 {
        if cur == 0 { out("Frame rate: no limit (the screen redraws whenever something changes).", "plain") }
        else { out("Frame rate is capped at " + str(cur) + " FPS.", "plain") }
        out("Usage: fps <5-240>   caps the frame rate (a lower cap uses less CPU)", "dim")
        out("       fps off     removes the cap          The FPS counter is in the top bar.", "dim")
        return nil
    }
    let w = lower(a[0])
    if w == "off" or w == "none" or w == "unlimited" or w == "0" {
        os_set_fps_cap(0)
        out("Frame rate cap removed.", "ok")
        return nil
    }
    let n = num(w)
    if n == nil or n < 5 or n > 240 { out("Type a number from 5 to 240, or  off.", "err") return nil }
    let r = os_set_fps_cap(n)
    out("Frame rate capped at " + str(r) + " FPS.", "ok")
}

fn c_history(a) {
    let i = 1
    for h in hist { out(str_rjust(i, 4) + "  " + h, "plain") i = i + 1 }
}

fn run_line(line) {
    let a = tokens(line)
    if len(a) == 0 { return nil }
    let cmd = lower(a[0])
    let rest = []
    let i = 1
    while i < len(a) { push(rest, a[i]) i = i + 1 }
    if cmd == "help" or cmd == "?" { c_help(rest) }
    else if cmd == "ls" or cmd == "dir" { c_ls(rest) }
    else if cmd == "cd" { c_cd(rest) }
    else if cmd == "pwd" { out(cwd, "plain") }
    else if cmd == "cat" or cmd == "type" { c_cat(rest) }
    else if cmd == "mkdir" { c_mkdir(rest) }
    else if cmd == "touch" { c_touch(rest) }
    else if cmd == "echo" { c_echo(rest) }
    else if cmd == "rm" or cmd == "del" { c_rm(rest) }
    else if cmd == "cp" or cmd == "copy" { c_cp(rest) }
    else if cmd == "mv" or cmd == "move" { c_mv(rest) }
    else if cmd == "tree" { c_tree(rest) }
    else if cmd == "find" { c_find(rest) }
    else if cmd == "apps" { c_apps(rest) }
    else if cmd == "run" or cmd == "start" { c_run(rest) }
    else if cmd == "edit" or cmd == "ed" { c_edit(rest) }
    else if cmd == "publish" { c_publish(rest) }
    else if cmd == "files" { c_files(rest) }
    else if cmd == "exec" { c_exec(rest) }
    else if cmd == "install" { c_install(rest) }
    else if cmd == "uninstall" { c_uninstall(rest) }
    else if cmd == "import" { c_import(rest) }
    else if cmd == "export" { c_export(rest) }
    else if cmd == "ps" { c_ps(rest) }
    else if cmd == "kill" { c_kill(rest) }
    else if cmd == "df" { c_df(rest) }
    else if cmd == "date" { c_date(rest) }
    else if cmd == "memory" or cmd == "mem" { c_memory(rest) }
    else if cmd == "cpu" { c_cpu(rest) }
    else if cmd == "fps" { c_fps(rest) }
    else if cmd == "uptime" { c_uptime(rest) }
    else if cmd == "ver" { out("Quill OS " + os_version() + "  -  kernel, shell and apps written in Quill", "ok") out("System files: " + os_rom_path(), "dim") }
    else if cmd == "whoami" { c_whoami(rest) }
    else if cmd == "users" { c_users(rest) }
    else if cmd == "adduser" { c_adduser(rest) }
    else if cmd == "passwd" { c_passwd(rest) }
    else if cmd == "deluser" { c_deluser(rest) }
    else if cmd == "backup" { c_backup(rest) }
    else if cmd == "restore" { c_restore(rest) }
    else if cmd == "backups" { c_backups(rest) }
    else if cmd == "fullscreen" or cmd == "fs" { c_screen(["full"]) }
    else if cmd == "window" or cmd == "win" { c_screen(["window"] + rest) }
    else if cmd == "screen" { c_screen(rest) }
    else if cmd == "wipe" { c_wipe(rest) }
    else if cmd == "wipedisk" { c_wipedisk(rest) }
    else if cmd == "grant" { c_grant(rest) }
    else if cmd == "revoke" { c_revoke(rest) }
    else if cmd == "theme" { c_theme(rest) }
    else if cmd == "volume" or cmd == "vol" { c_volume(rest) }
    else if cmd == "mute" { c_mute(rest) }
    else if cmd == "beep" { c_beep(rest) }
    else if cmd == "sound" { c_sound(rest) }
    else if cmd == "testsound" { c_testsound(rest) }
    else if cmd == "resetsound" { c_resetsound(rest) }
    else if cmd == "resetchars" { c_resetchars(rest) }
    else if cmd == "test" { c_test(rest) }
    else if cmd == "sprite" or cmd == "sprites" { c_sprite(rest) }
    else if cmd == "model" or cmd == "models" { c_model(rest) }
    else if cmd == "testerror" { c_test_error(rest) }
    else if cmd == "reset" { c_reset(rest) }
    else if cmd == "media" { c_media(rest) }
    else if cmd == "mount" { c_mount(rest) }
    else if cmd == "shortcuts" or cmd == "keys" { c_shortcuts(rest) }
    else if cmd == "unmount" or cmd == "umount" or cmd == "eject" { c_unmount(rest) }
    else if cmd == "music" { c_music(rest) }
    else if cmd == "play" { c_play(rest) }
    else if cmd == "comp" { c_comp(rest) }
    else if cmd == "composer" or cmd == "compose" { c_composer(rest) }
    else if cmd == "physics" or cmd == "phys" { c_physics(rest) }
    else if cmd == "clear" or cmd == "cls" { clear_screen() }
    else if cmd == "history" { c_history(rest) }
    else if cmd == "logout" { os_logout() }
    else if cmd == "lock" { c_lock(rest) }
    else if cmd == "kernel" { c_kernel(rest) }
    else if cmd == "reboot" or cmd == "restart" { os_power("reboot") }
    else if cmd == "shutdown" { os_power("shutdown") }
    else {
        let path = find_app(line)
        if path == nil { path = find_app(cmd) }
        if path == nil and (cmd == "site" or cmd == "website" or cmd == "webdev" or cmd == "websitedeveloper") { path = find_app("website developer") }
        if path != nil { os_launch(path, rest) }
        else { out("'" + a[0] + "' is not a command. Type help.", "err") }
    }
}

fn do_pending(answer) {
    let p = pending
    pending = nil
    if lower(answer) != "y" and lower(answer) != "yes" {
        if p["op"] == "panic" { out("Cancelled - nothing happened.", "warn") } else { out("Nothing was deleted.", "warn") }
        return nil
    }
    if p["op"] == "panic" {
        let r = os_test_panic(p["kind"])
        if not r["ok"] { out(r["error"], "err") }
        return nil
    }
    if p["op"] == "deluser" {
        let r = user_delete(p["name"], p["keep"])
        if r["ok"] { out("deleted user " + r["name"], "ok") } else { out(r["error"], "err") }
        return nil
    }
    let ops = []
    let names = []
    for path in p["paths"] {
        if p["rec"] and fs_isdir(path) and not str_starts(path, "/usb") {
            collect_rm(path, ops)
            push(names, path)
        } else {
            fs_rm(path, p["rec"])
            out("deleted " + path, "ok")
        }
    }
    if len(ops) > 0 { job_start("rm", "Deleting", {"ops": ops, "i": 0, "names": names}) }
}

fn submit() {
    let line = buf
    buf = ""
    cur = 0
    if pwflow != nil {
        let shown_line = str_rep("*", len(line))
        if pw_visible() { shown_line = line }
        out(pw_prompt(pwflow["step"], pwflow["who"]) + shown_line, "cmd")
        let r = os_try(pw_line, [line])
        if not r["ok"] { out(r["error"], "err") pwflow = nil }
        return nil
    }
    if pending != nil {
        out(line, "cmd")
        let r = os_try(do_pending, [line])
        if not r["ok"] { out(r["error"], "err") pending = nil }
        return nil
    }
    out(cwd + "> " + line, "cmd")
    if str_trim(line) == "" { return nil }
    if len(hist) == 0 or hist[len(hist) - 1] != line { push(hist, line) }
    hpos = len(hist)
    let r = os_try(run_line, [line])
    if not r["ok"] { out(r["error"], "err") }
}

fn complete() {
    let a = tokens(buf)
    let last = ""
    if len(a) > 0 and slice(buf, len(buf) - 1) != " " { last = a[len(a) - 1] }
    let dir = cwd
    let part = last
    let at = -1
    let i = 0
    for c in last { if c == "/" { at = i } i = i + 1 }
    let prefix = ""
    if at >= 0 {
        prefix = slice(last, 0, at + 1)
        part = slice(last, at + 1)
        let d = os_try(P, [prefix])
        if not d["ok"] { return nil }
        dir = d["value"]
    }
    if not fs_isdir(dir) { return nil }
    let m = []
    for n in fs_list(dir) {
        if str_starts(lower(n), lower(part)) { push(m, n) }
    }
    if len(m) == 1 {
        let head = slice(buf, 0, len(buf) - len(last))
        let name = m[0]
        if str_find(name, " ") >= 0 { name = "\"" + prefix + name + "\"" } else { name = prefix + name }
        buf = head + name
        cur = len(buf)
    } else if len(m) > 1 {
        out(join(m, "  "), "dim")
    }
}

# ---------------------------------------------------------------- Auto Complete ------
fn is_subseq(p, n) {
    let i = 0
    for c in n {
        if i < len(p) and c == p[i] { i = i + 1 }
    }
    return i == len(p)
}

# the commands (and apps) closest to the letters typed so far: starts-with first, then contains, then in-order letters
fn ac_calc() {
    let res = []
    if pwflow != nil or pending != nil or job != nil or keymodal != "" { return res }
    if str_trim(buf) == "" or str_find(buf, " ") >= 0 { return res }
    let p = lower(buf)
    let seen = {}
    let pre = []
    let cont = []
    let sub = []
    let all = []
    for n in CMDS { push(all, n) }
    for n in appnames { push(all, n) }
    for n in all {
        if not has(seen, n) {
            seen[n] = true
            if str_starts(n, p) { push(pre, n) }
            else if str_find(n, p) >= 0 { push(cont, n) }
            else if len(p) >= 2 and is_subseq(p, n) { push(sub, n) }
        }
    }
    for n in sort(pre) { push(res, n) }
    for n in sort(cont) { push(res, n) }
    for n in sort(sub) { push(res, n) }
    if len(res) == 1 and res[0] == p { return [] }
    if len(res) > 8 { res = slice(res, 0, 8) }
    return res
}

# picking a command only types it (plus a space) - it is NOT run, so you can finish the line yourself
fn ac_accept(name) {
    buf = name + " "
    cur = len(buf)
    ac_focus = false
    ac_sel = 0
}

fn follow(link) {
    let op = link[0]
    if op == "cd" {
        cwd = link[1]
        out(cwd + "> Dir", "cmd")
        os_try(c_ls, [[]])
    }
    else if op == "open" { os_launch("/system/apps/editor.q", [link[1]]) }
    else if op == "app" { os_launch(link[1], []) }
}

fn key_copy() {
    let ok = os_clip_set(keymodal)
    kcopied = true
    if ok { knote = "Copied! Paste it somewhere safe now." }
    else { knote = "The clipboard is not reachable - write the key down!" }
}

fn key_event(ev) {
    if ev["type"] == "click" {
        if ev["y"] == kby and ev["x"] >= kbx and ev["x"] < kbx + 25 { key_copy() }
        else if kcopied and ev["y"] == kcy and ev["x"] >= kcx and ev["x"] < kcx + 12 {
            key_ack()
            keymodal = ""
        }
        return nil
    }
    if ev["type"] != "key" { return nil }
    let k = lower(ev["key"])
    if k == "c" { key_copy() }
    else if k == "enter" {
        if kcopied { key_ack() keymodal = "" } else { key_copy() }
    }
}

# cuts a text into lines of at most `width` characters (long words are broken) so nothing runs over a box edge
fn wrap_text(text, width) {
    let wmax = max(4, width)
    let ls = []
    let cur_line = ""
    for word in split(str(text), " ") {
        let wd = word
        while len(wd) > wmax {
            if cur_line != "" { push(ls, cur_line) cur_line = "" }
            push(ls, slice(wd, 0, wmax))
            wd = slice(wd, wmax, len(wd))
        }
        if cur_line == "" { cur_line = wd }
        else if len(cur_line) + 1 + len(wd) <= wmax { cur_line = cur_line + " " + wd }
        else { push(ls, cur_line) cur_line = wd }
    }
    if cur_line != "" { push(ls, cur_line) }
    if len(ls) == 0 { push(ls, "") }
    return ls
}

# a framed window drawn over the terminal; returns its top-left corner and size
fn frame_box(t, w, h, bw, bh, title) {
    let x = max(0, floor((w - bw) / 2))
    let y = max(0, floor((h - bh) / 2))
    win_rect(x, y, bw, bh, t["bg"])
    win_text(x, y, "┌" + str_rep("─", bw - 2) + "┐", t["border"], t["bg"])
    win_text(x, y + bh - 1, "└" + str_rep("─", bw - 2) + "┘", t["border"], t["bg"])
    for i in range(1, bh - 1) {
        win_text(x, y + i, "│", t["border"], t["bg"])
        win_text(x + bw - 1, y + i, "│", t["border"], t["bg"])
    }
    win_rect(x + 1, y, bw - 2, 1, t["accent"])
    win_text(x + 2, y, slice(" " + title + " ", 0, bw - 4), t["selfg"], t["accent"])
    return [x, y]
}

fn draw_key(t, w, h) {
    let bw = max(24, min(w - 2, 62))
    let tw = bw - 6
    let intro = wrap_text("This key is needed to change the System password. It is shown ONLY ONCE - copy it and keep it safe.", tw)
    let kl = wrap_text(keymodal, tw - 2)
    let nl = []
    if knote != "" { nl = wrap_text(knote, tw) }
    let bh = len(intro) + len(kl) + len(nl) + 10
    if len(nl) == 0 { bh = bh - 1 }
    let o = frame_box(t, w, h, bw, bh, "System recovery key")
    kx = o[0]
    ky = o[1]
    kw = bw
    let ry = ky + 2
    for ln in intro {
        win_text(kx + 3, ry, ln, t["fg"], t["bg"])
        ry = ry + 1
    }
    ry = ry + 1
    win_rect(kx + 3, ry, bw - 6, len(kl) + 2, t["panel"])
    let yy = ry + 1
    for ln in kl {
        win_text(kx + floor((bw - len(ln)) / 2), yy, ln, t["accent"], t["panel"])
        yy = yy + 1
    }
    ry = ry + len(kl) + 3
    let label = "[ Copy key to clipboard ]"
    kbx = kx + floor((bw - len(label)) / 2)
    kby = ry
    win_text(kbx, kby, label, t["selfg"], t["sel"])
    ry = ry + 2
    for ln in nl {
        win_text(kx + 3, ry, ln, t["ok"], t["bg"])
        ry = ry + 1
    }
    if len(nl) > 0 { ry = ry + 1 }
    let cl = "[ Continue ]"
    kcx = kx + floor((bw - len(cl)) / 2)
    kcy = ry
    if kcopied { win_text(kcx, kcy, cl, t["selfg"], t["sel"]) }
    else { win_text(kx + 3, kcy, slice("Continue unlocks after you copy the key.", 0, tw), t["dim"], t["bg"]) }
}

fn event(ev) {
    if keymodal != "" { return key_event(ev) }
    if job != nil {
        if ev["type"] == "key" and ev["key"] == "esc" { job_cancel() }
        return nil
    }
    if ev["type"] == "wheel" {
        wheel_scroll(ev["delta"])
        return nil
    }
    if ev["type"] == "click" {
        if ac_n > 0 and ev["x"] > ac_x and ev["x"] < ac_x + ac_w - 1 and ev["y"] > ac_y and ev["y"] <= ac_y + ac_n {
            let acl = ac_calc()
            let pick = ev["y"] - ac_y - 1
            if pick >= 0 and pick < len(acl) { ac_accept(acl[pick]) }
            return nil
        }
        sel_mouse(ev)
        return nil
    }
    if ev["type"] == "drag" or ev["type"] == "release" {
        sel_mouse(ev)
        return nil
    }
    if ev["type"] != "key" { return nil }
    let k = ev["key"]
    if sel != nil {
        if k == "ctrl-c" and not sel["down"] { copy_selection() return nil }
        sel = nil                                                  # any other key drops the highlight
    }
    let acl = ac_calc()
    if ac_focus {
        if len(acl) == 0 { ac_focus = false }
        else {
            if ac_sel >= len(acl) { ac_sel = 0 }
            if k == "up" {
                ac_sel = ac_sel - 1
                if ac_sel < 0 { ac_sel = len(acl) - 1 }
                return nil
            }
            if k == "down" or k == "tab" {
                ac_sel = ac_sel + 1
                if ac_sel >= len(acl) { ac_sel = 0 }
                return nil
            }
            if k == "enter" { ac_accept(acl[ac_sel]) return nil }
            if k == "esc" { ac_focus = false return nil }
            ac_focus = false
        }
    }
    if k == "enter" { submit() }
    else if k == "backspace" {
        if cur > 0 { buf = slice(buf, 0, cur - 1) + slice(buf, cur) cur = cur - 1 }
    }
    else if k == "delete" { buf = slice(buf, 0, cur) + slice(buf, cur + 1) }
    else if k == "left" { cur = max(0, cur - 1) }
    else if k == "right" { cur = min(len(buf), cur + 1) }
    else if k == "home" { cur = 0 }
    else if k == "end" { cur = len(buf) }
    else if k == "up" {
        if hpos > 0 { hpos = hpos - 1 buf = hist[hpos] cur = len(buf) }
    }
    else if k == "down" {
        if hpos < len(hist) - 1 { hpos = hpos + 1 buf = hist[hpos] } else { hpos = len(hist) buf = "" }
        cur = len(buf)
    }
    else if k == "pageup" { scroll_to(scroll_t + max(3, floor(view_avail / 2))) }
    else if k == "pagedown" { scroll_to(scroll_t - max(3, floor(view_avail / 2))) }
    else if k == "tab" {
        if len(acl) > 0 { ac_focus = true ac_sel = 0 } else { complete() }
    }
    else if k == "ctrl-l" { clear_screen() }
    else if k == "ctrl-c" { buf = "" cur = 0 pending = nil pwflow = nil }
    else if k == "esc" { if pwflow != nil { pwflow = nil buf = "" cur = 0 out("Cancelled.", "warn") } }
    else if k == "ctrl-u" { buf = "" cur = 0 }
    else if k == "ctrl-v" {
        let t = str_trim(split(os_clip_get(), "\n")[0])
        buf = slice(buf, 0, cur) + t + slice(buf, cur)
        cur = cur + len(t)
    }
    else if len(k) == 1 and ord(k) >= 32 {
        buf = slice(buf, 0, cur) + k + slice(buf, cur)
        cur = cur + 1
    }
}

fn kind_color(t, kind) {
    if kind == "ok" { return t["ok"] }
    if kind == "err" { return t["err"] }
    if kind == "warn" { return t["warn"] }
    if kind == "dim" { return t["dim"] }
    if kind == "dir" or kind == "link" { return t["accent"] }
    if kind == "cmd" { return t["fg"] }
    return t["fg"]
}

fn draw_ac(t, w, h, py) {
    ac_n = 0
    let acl = ac_calc()
    if len(acl) == 0 { ac_focus = false return nil }
    if w < 40 or h < 8 { return nil }
    let n = len(acl)
    let mw = 28
    let x = w - mw - 1
    let y = py + 1
    if y + n + 2 > h {
        y = py - n - 2
        if y < 0 {
            n = max(1, py - 2)
            y = max(0, py - n - 2)
        }
    }
    let hint = " Tab = choose "
    if ac_focus { hint = " Up/Down Enter " }
    let top = "┌ Auto Complete " + str_rep("─", mw - 17) + "┐"
    win_text(x, y, top, t["border"], t["panel"])
    let i = 0
    while i < n {
        let label = str_pad(" " + acl[i], mw - 2)
        win_text(x, y + 1 + i, "│", t["border"], t["panel"])
        if ac_focus and i == ac_sel { win_text(x + 1, y + 1 + i, label, t["panel"], t["accent"]) }
        else { win_text(x + 1, y + 1 + i, label, t["fg"], t["panel"]) }
        win_text(x + mw - 1, y + 1 + i, "│", t["border"], t["panel"])
        i = i + 1
    }
    win_text(x, y + n + 1, "└" + hint + str_rep("─", mw - 2 - len(hint)) + "┘", t["border"], t["panel"])
    ac_x = x
    ac_y = y
    ac_w = mw
    ac_n = n
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    wrap_w = max(10, w - 2)
    if wrap_w != wrap_done { rewrap() }
    win_rect(0, 0, w, h, t["panel"])
    let avail = h - 1
    view_avail = avail
    let total = len(lines)
    if scroll > scroll_limit() { scroll = scroll_limit() }
    let end = total - scroll
    if end < 0 { end = 0 }
    let start = max(0, end - avail)
    view_first = start
    let y = 0
    let i = start
    while i < end {
        win_text(1, y, lines[i][0], kind_color(t, lines[i][1]), t["panel"])
        let sp = sel_span(i)
        if sp != nil { win_text(1 + sp[0], y, slice(lines[i][0], sp[0], sp[1]), t["selfg"], t["sel"]) }
        y = y + 1
        i = i + 1
    }
    let py = h - 1
    if y < py { py = y }                      # after  clear  the prompt starts at the top
    let prompt = cwd + "> "
    if pending != nil { prompt = "(y/n) " }
    if pwflow != nil { prompt = pw_prompt(pwflow["step"], pwflow["who"]) }
    if len(prompt) > w - 8 { prompt = "..." + slice(prompt, len(prompt) - (w - 12)) }
    let room = w - len(prompt) - 2
    let first = max(0, cur - room + 1)
    let shown = slice(buf, first, first + room)
    if pwflow != nil and not pw_visible() { shown = str_rep("*", len(shown)) }
    win_text(1, py, prompt, t["accent"], t["panel"])
    win_text(1 + len(prompt), py, shown, t["fg"], t["panel"])
    let cx = cur - first
    let ch = " "
    if cx < len(shown) { ch = shown[cx] }
    win_text(1 + len(prompt) + cx, py, ch, t["panel"], t["fg"])
    draw_ac(t, w, h, py)
    if scroll > 0 { win_text(w - 22, 0, " scrolled ^ " + str(scroll) + " ", t["warn"], t["panel"]) }
    if job != nil { draw_job(t, w, h) }
    if keymodal != "" { draw_key(t, w, h) }
}
