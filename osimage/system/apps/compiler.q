# name: Compiler
# icon: Q
# group: WRITE & PROGRAM
# version: 1.0
# size: 100x33
# mouse: click
# desc: Compile Quill programs (.q): Compile Check finds the mistakes without running anything, F5 compiles and runs, F7 writes a .qc file

# Modelled after the TempleOS compiler: a plain report of the passes, then every problem with its line,
# and Enter takes you to the problem in the Editor.

# ---------------------------------------------------------------- state ------
let path = ""
let text = ""
let report = []                # [text, kind, diagnostic index or -1]
let diags = []                 # [severity, line, message] of the last compile
let sel = -1                   # the selected problem (index into diags)
let top = 0                    # first report line shown
let mode = "log"               # report | listing | open | help
let listing = []
let ltop = 0
let msg = ""
let result = ""                # the bottom result line
let result_kind = "dim"
let runs = 0
let hot = []
let ptext = ""
let src_lines = []
let last_kind = ""             # check | compile | run

fn say(s) { msg = s }

fn commas(n) {
    let s = str(floor(n))
    let out = ""
    let c = 0
    let i = len(s) - 1
    while i >= 0 {
        out = slice(s, i, i + 1) + out
        c = c + 1
        if c % 3 == 0 and i > 0 { out = "," + out }
        i = i - 1
    }
    return out
}

fn ms(x) { return str(round(x * 10, 0) / 10) + " ms" }

fn plural(n, one, many) {
    if n == 1 { return "1 " + one }
    return str(n) + " " + many
}

fn leaf_of(p) {
    let parts = split(p, "/")
    return parts[len(parts) - 1]
}

fn stem_of(p) {
    let n = leaf_of(p)
    if str_ends(lower(n), ".q") { return slice(n, 0, len(n) - 2) }
    return n
}

fn home() { return "/home/" + os_user() }

fn add(t, k, d) { push(report, [t, k, d]) }

fn dots(label, w) {
    return label + " " + str_rep(".", max(2, w - len(label) - 1)) + " "
}

# ---------------------------------------------------------------- reading the program ------
fn read_source() {
    if path == "" { say("No program yet - press O to open one") return false }
    let r = os_try(fs_read, [path])
    if not r["ok"] {
        add("Cannot read " + path + ": " + r["error"], "err", -1)
        result = "Cannot read the file"
        result_kind = "err"
        return false
    }
    text = r["value"]
    src_lines = split(text, "\n")
    return true
}

fn src_line(n) {
    if n < 1 or n > len(src_lines) { return "" }
    return src_lines[n - 1]
}

# ---------------------------------------------------------------- the passes ------
fn new_log() {
    msg = ""
    report = []
    diags = []
    sel = -1
    top = 0
    mode = "log"
}

fn show_diags(r) {
    let d = r["diags"]
    if len(d) == 0 { return nil }
    add("", "plain", -1)
    let i = 0
    for x in d {
        let kind = "warn"
        if x[0] == "error" { kind = "err" }
        add(leaf_of(path) + ":" + str(x[1]) + "   " + x[0] + ": " + x[2], kind, i)
        let sl = src_line(x[1])
        if sl != "" { add("      " + str_pad(str(x[1]), 5) + "| " + str_trim(sl), "dim", i) }
        push(diags, x)
        i = i + 1
    }
    # keep `diags` exactly as the analyser gave them
    if len(diags) > 0 { sel = 0 }
}

fn passes(r, full) {
    add("Compiling: " + path, "head", -1)
    add("  " + dots("Pass 1  reading", 44) + commas(r["lines"]) + " lines, " + commas(r["bytes"]) + " bytes", "plain", -1)
    if r["fatal"] {
        add("  " + dots("Pass 2  parsing", 44) + "FAILED   " + ms(r["t_parse"]), "err", -1)
        return nil
    }
    add("  " + dots("Pass 2  parsing", 44) + commas(r["nodes"]) + " nodes, " + plural(r["functions"], "function", "functions") + "   " + ms(r["t_parse"]), "plain", -1)
    let ck = plural(r["errors"], "error", "errors") + ", " + plural(r["warnings"], "warning", "warnings")
    let kind = "plain"
    if r["errors"] > 0 { kind = "err" }
    add("  " + dots("Pass 3  checking", 44) + ck + "   " + ms(r["t_check"]), kind, -1)
    if full and r["ok"] {
        let saved = 0
        if r["nodes"] > 0 { saved = round((r["nodes"] - r["nodes_after"]) * 100 / r["nodes"], 1) }
        add("  " + dots("Pass 4  optimizing", 44) + "folded " + str(r["folded"]) + ", simplified " + str(r["simplified"]) + ", dead code " + str(r["dead"]) + " (" + str(saved) + "% smaller)   " + ms(r["t_opt"]), "plain", -1)
        add("  " + dots("Pass 5  writing code", 44) + commas(r["qc_size"]) + " bytes   " + ms(r["t_write"]), "plain", -1)
    }
}

# Compile Check: everything except running and writing
fn do_check() {
    if not read_source() { return nil }
    new_log()
    last_kind = "check"
    let r = comp_check(text)
    passes(r, false)
    show_diags(r)
    add("", "plain", -1)
    if r["ok"] {
        result = "Compile Check: OK - " + plural(r["errors"], "error", "errors") + ", " + plural(r["warnings"], "warning", "warnings") + ".  Nothing was run, nothing was written."
        result_kind = "ok"
    } else {
        result = "Compile Check: " + plural(r["errors"], "error", "errors") + " found.  Nothing was run, nothing was written."
        result_kind = "err"
        snd_event("error")
    }
    focus_sel()
}

fn real_target() {
    return "%USERPROFILE%\\Documents\\Quill\\Compiled\\" + stem_of(path) + ".qc"
}

# F7: compile to a .qc file on your computer
fn do_compile() {
    if not read_source() { return nil }
    new_log()
    last_kind = "compile"
    let r = comp_compile(text, leaf_of(path), true)
    passes(r, true)
    show_diags(r)
    add("", "plain", -1)
    if not r["ok"] {
        result = "Not compiled: " + plural(r["errors"], "error", "errors") + " found."
        result_kind = "err"
        snd_event("error")
        focus_sel()
        return nil
    }
    let w = os_try(comp_export, [text, real_target(), leaf_of(path), true])
    if not w["ok"] {
        add("Cannot write the .qc file: " + w["error"], "err", -1)
        result = "Compiled, but the file could not be written"
        result_kind = "err"
        return nil
    }
    add("Output: " + w["value"] + "   (" + commas(r["qc_size"]) + " bytes)", "ok", -1)
    add("A .qc file keeps the checked program in compiled form; Install can read it.", "dim", -1)
    result = "Compiled OK - " + plural(r["warnings"], "warning", "warnings") + ".  Written to " + w["value"]
    result_kind = "ok"
    focus_sel()
}

fn is_app() { return str_find(text, "fn draw(") >= 0 }

# F5: compile, and run it if there are no errors
fn do_run() {
    if not read_source() { return nil }
    new_log()
    last_kind = "run"
    let r = comp_compile(text, leaf_of(path), true)
    passes(r, true)
    show_diags(r)
    add("", "plain", -1)
    if not r["ok"] {
        result = "Not run: " + plural(r["errors"], "error", "errors") + " found."
        result_kind = "err"
        snd_event("error")
        focus_sel()
        return nil
    }
    runs = runs + 1
    if is_app() {
        add("Running as an app (it has a draw function): " + leaf_of(path), "head", -1)
        os_launch(path, [])
        result = "Started " + leaf_of(path) + " as an app - close it with F12"
        result_kind = "ok"
        return nil
    }
    add("Running " + leaf_of(path) + " ...  (its output follows)", "head", -1)
    add("", "plain", -1)
    let o = os_try(os_exec, [path])
    if not o["ok"] {
        add(o["error"], "err", -1)
        result = "The program stopped: " + o["error"]
        result_kind = "err"
        return nil
    }
    let outl = split(o["value"], "\n")
    let n = 0
    let bad = false
    for l in outl {
        if n < 400 {
            if str_starts(l, "Error") { add(l, "err", -1) bad = true }
            else { add(l, "plain", -1) }
        }
        n = n + 1
    }
    if n > 400 { add("... " + str(n - 400) + " more line(s)", "warn", -1) }
    add("", "plain", -1)
    if bad {
        result = "The program stopped with an error (see above)"
        result_kind = "err"
        snd_event("error")
    } else {
        result = "Finished.  " + plural(r["warnings"], "warning", "warnings") + " while compiling."
        result_kind = "ok"
    }
    top = max(0, len(report) - log_rows())
}

fn do_listing() {
    if not read_source() { return nil }
    let r = comp_check(text)
    if not r["ok"] {
        do_check()
        say("A program with errors has no listing - fix the problems first")
        return nil
    }
    listing = comp_listing(text)
    ltop = 0
    mode = "listing"
    say(commas(len(listing)) + " stack-code lines (Up / Down / PgUp / PgDn scroll, Esc goes back)")
}

# ---------------------------------------------------------------- problems ------
fn log_rows() {
    let sz = win_size()
    return max(3, sz[1] - 6)
}

fn problem_row(i) {
    let n = 0
    for e in report {
        if e[2] == i { return n }
        n = n + 1
    }
    return -1
}

fn focus_sel() {
    if sel < 0 { top = 0 return nil }
    let r = problem_row(sel)
    if r < 0 { return nil }
    let rows = log_rows()
    if r < top or r >= top + rows - 1 { top = max(0, r - 3) }
}

fn move_sel(d) {
    if len(diags) == 0 { say("There are no problems to go through") return nil }
    sel = (sel + d + len(diags)) % len(diags)
    focus_sel()
}

fn edit_here() {
    if path == "" { say("Open a program first (O)") return nil }
    let line = 1
    if sel >= 0 and sel < len(diags) and diags[sel][1] > 0 { line = diags[sel][1] }
    os_launch("/system/apps/editor.q", [path, str(line)])
    say("Editor opened at line " + str(line) + " - save, come back here, and press F6 to check again")
}

# ---------------------------------------------------------------- opening a program ------
fn open_path(p) {
    let q = str_trim(p)
    if q == "" { return nil }
    if not str_starts(q, "/") { q = home() + "/" + q }
    if not fs_exists(q) and fs_exists(q + ".q") { q = q + ".q" }
    if not fs_exists(q) or fs_isdir(q) { say("There is no file " + q) snd_event("error") return nil }
    path = q
    win_title("Compiler - " + leaf_of(q))
    do_check()
}

fn open_key(k) {
    if k == "esc" { mode = "log" say("Cancelled") return nil }
    if k == "enter" { mode = "log" open_path(ptext) return nil }
    if k == "backspace" { if len(ptext) > 0 { ptext = slice(ptext, 0, len(ptext) - 1) } return nil }
    if k == "ctrl-u" { ptext = "" return nil }
    if k == "ctrl-v" { ptext = ptext + str_trim(split(os_clip_get(), "\n")[0]) return nil }
    if len(k) == 1 and ord(k) >= 32 and len(ptext) < 200 { ptext = ptext + k }
}

# ---------------------------------------------------------------- kk and mouse ------
fn add_hot(x, y, w, h, name) { push(hot, [x, y, w, h, name]) }

fn press(name) {
    if name == "Run" { do_run() }
    else if name == "Check" { do_check() }
    else if name == "Compile" { do_compile() }
    else if name == "Listing" { do_listing() }
    else if name == "Edit" { edit_here() }
    else if name == "Open" { mode = "open" ptext = "" }
    else if name == "Help" { mode = "help" }
}

fn scroll_log(d) {
    let rows = log_rows()
    top = max(0, min(max(0, len(report) - rows), top + d))
}

fn on_key(k) {
    let lk = lower(k)
    if mode == "open" { open_key(k) return nil }
    if mode == "help" { mode = "log" return nil }
    if mode == "listing" {
        let rows = log_rows()
        let mx = max(0, len(listing) - rows)
        if k == "esc" or k == "f8" { mode = "log" return nil }
        if k == "up" { ltop = max(0, ltop - 1) }
        else if k == "down" { ltop = min(mx, ltop + 1) }
        else if k == "pgup" { ltop = max(0, ltop - rows + 1) }
        else if k == "pgdn" { ltop = min(mx, ltop + rows - 1) }
        else if k == "home" { ltop = 0 }
        else if k == "end" { ltop = mx }
        return nil
    }
    if k == "esc" { return "close" }
    if k == "f5" { do_run() return nil }
    if k == "f6" or lk == "c" { do_check() return nil }
    if k == "f7" or lk == "b" { do_compile() return nil }
    if k == "f8" or lk == "l" { do_listing() return nil }
    if k == "f1" or k == "?" { mode = "help" return nil }
    if lk == "o" or k == "ctrl-o" { mode = "open" ptext = "" return nil }
    if lk == "e" or k == "enter" { edit_here() return nil }
    if lk == "r" { do_run() return nil }
    if k == "down" or k == "tab" { move_sel(1) return nil }
    if k == "up" or k == "shift-tab" { move_sel(-1) return nil }
    if k == "pgup" { scroll_log(-(log_rows() - 1)) return nil }
    if k == "pgdn" { scroll_log(log_rows() - 1) return nil }
    if k == "home" { top = 0 return nil }
    if k == "end" { top = max(0, len(report) - log_rows()) return nil }
    return nil
}

fn on_click(x, y) {
    for h in hot {
        if x >= h[0] and x < h[0] + h[2] and y >= h[1] and y < h[1] + h[3] {
            if h[4] == "row" { sel = h[5] return nil }
            press(h[4])
            return nil
        }
    }
}

fn init(args) {
    win_title("Compiler")
    add("QUILL COMPILER", "head", -1)
    add("", "plain", -1)
    add("  F5  compile and run         F6  Compile Check (finds the mistakes, runs nothing)", "plain", -1)
    add("  F7  compile to a .qc file   F8  stack-code listing      Enter  go to the problem in the Editor", "plain", -1)
    add("", "plain", -1)
    if len(args) > 0 { open_path(args[0]) }
    else { add("Press O to open a .q program, or type  comp <file>  in the Terminal.  F1 = help", "dim", -1) }
}

fn event(ev) {
    let t = ev["type"]
    if t == "key" { return on_key(ev["key"]) }
    if t == "wheel" {
        if mode == "listing" { ltop = max(0, min(max(0, len(listing) - log_rows()), ltop + ev["delta"] * 3)) }
        else if mode == "log" { scroll_log(ev["delta"] * 3) }
        return nil
    }
    if t == "click" and mode == "log" { on_click(ev["x"], ev["y"]) }
    return nil
}

# ---------------------------------------------------------------- drawing ------
fn colour_of(t, k) {
    if k == "ok" { return t["ok"] }
    if k == "err" { return t["err"] }
    if k == "warn" { return t["warn"] }
    if k == "dim" { return t["dim"] }
    if k == "head" { return t["accent"] }
    return t["fg"]
}

fn frame(t, x, y, bw, bh, title) {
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
    win_text(x + 2, y, slice(" " + title + " ", 0, bw - 4), t["selfg"], t["accent"])
}

fn draw_buttons(t, w) {
    let names = ["Run", "Check", "Compile", "Listing", "Edit", "Open", "Help"]
    let kk = ["F5", "F6", "F7", "F8", "E", "O", "F1"]
    let x = 1
    let i = 0
    for nm in names {
        let label = " " + kk[i] + " " + nm + " "
        win_text(x, 1, label, t["fg"], t["inactive"])
        add_hot(x, 1, len(label), 1, nm)
        x = x + len(label) + 1
        i = i + 1
    }
}

fn draw_log(t, w, h) {
    let rows = log_rows()
    let y = 3
    let i = top
    while i < len(report) and y < 3 + rows {
        let e = report[i]
        let fg = colour_of(t, e[1])
        let bg = t["panel"]
        if e[2] >= 0 and e[2] == sel { fg = t["selfg"] bg = t["sel"] }
        win_rect(0, y, w, 1, bg)
        win_text(1, y, slice(e[0], 0, w - 2), fg, bg)
        if e[2] >= 0 { push(hot, [0, y, w, 1, "row", e[2]]) }
        y = y + 1
        i = i + 1
    }
    if len(report) > rows {
        let at = floor(top * (rows - 1) / max(1, len(report) - rows))
        win_text(w - 1, 3 + min(rows - 1, at), "█", t["dim"], t["panel"])
    }
}

fn draw_listing(t, w, h) {
    let rows = log_rows()
    win_text(1, 2, slice("Stack code for " + leaf_of(path) + "  (" + commas(len(listing)) + " lines)", 0, w - 2), t["accent"], t["panel"])
    let y = 3
    let i = ltop
    while i < len(listing) and y < 3 + rows {
        win_text(1, y, slice(listing[i], 0, w - 2), t["fg"], t["panel"])
        y = y + 1
        i = i + 1
    }
}

# breaks text into lines that fit `width`, at spaces (a word longer than the width is cut)
fn wrap(txt, width) {
    let out = []
    let cur = ""
    for piece in split(txt, " ") {
        let word = piece
        while len(word) > width {
            if cur != "" { push(out, cur) cur = "" }
            push(out, slice(word, 0, width))
            word = slice(word, width)
        }
        if word == "" { word = "" }
        else if cur == "" { cur = word }
        else if len(cur) + 1 + len(word) <= width { cur = cur + " " + word }
        else { push(out, cur) cur = word }
    }
    if cur != "" { push(out, cur) }
    if len(out) == 0 { push(out, "") }
    return out
}

fn draw_open(t, w, h) {
    let bw = min(w - 2, 70)
    let x = floor((w - bw) / 2)
    let tw = bw - 4
    let intro = wrap("File name or path of a .q program (a bare name looks in your home folder):", tw)
    let bh = len(intro) + 7
    let y = max(0, floor(h / 2) - floor(bh / 2))
    frame(t, x, y, bw, bh, "Open a program")
    let r = y + 2
    for l in intro {
        win_text(x + 2, r, l, t["fg"], t["bg"])
        r = r + 1
    }
    win_rect(x + 2, r, tw, 1, t["sel"])
    let shown = ptext + "_"
    if len(shown) > tw - 2 { shown = slice(shown, len(shown) - (tw - 2)) }
    win_text(x + 3, r, shown, t["selfg"], t["sel"])
    win_text(x + 2, r + 2, slice("Enter = open and check it   Esc = cancel", 0, tw), t["dim"], t["bg"])
}

# Help: [what to press, what it does]; an empty left side is a plain paragraph
let HELP = [
    ["", "COMPILER - compile Quill programs (.q)"],
    ["", ""],
    ["F6  or  C", "COMPILE CHECK: reads the program and looks for mistakes (syntax, undefined names, wrong argument counts, unreachable code ...) and lists them. Nothing runs and nothing is written."],
    ["F5  or  R", "Compile, then run: a program with a draw function starts as an app; any other program runs and its output is shown here. It is not run if there are errors."],
    ["F7  or  B", "Compile to a .qc file in Documents\\Quill\\Compiled on your computer (only if there are no errors)."],
    ["F8  or  L", "The stack-code listing: what the compiled program does, step by step."],
    ["Enter  or  E", "Open the Editor at the selected problem."],
    ["Up / Down", "Choose the next or previous problem (Tab does too)."],
    ["O", "Open another program."],
    ["PgUp / PgDn", "Scroll (the mouse wheel does too)."],
    ["Esc", "Close the Compiler."],
    ["", ""],
    ["", "In the Editor press ALT C to save the program and open it here. In the Terminal: comp [file] opens it, and comp check <file> prints the result in the Terminal."],
    ["", ""],
    ["", "Errors stop a compile. Warnings (like a variable that is never used) do not."],
    ["", ""],
    ["", "Press any key to close this help."]
]

fn help_lines(tw) {
    let kw = 15
    let res = []
    for e in HELP {
        if e[0] == "" {
            for l in wrap(e[1], tw) { push(res, ["", l, 0]) }
        } else {
            let first = true
            for l in wrap(e[1], tw - kw) {
                if first { push(res, [e[0], l, kw]) first = false }
                else { push(res, ["", l, kw]) }
            }
        }
    }
    return res
}

fn draw_help(t, w, h) {
    let bw = min(w - 2, 100)
    let tw = bw - 4
    let rows = help_lines(tw)
    let bh = min(h - 2, len(rows) + 2)
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
    frame(t, x, y, bw, bh, "Help")
    let i = 0
    while i < bh - 2 and i < len(rows) {
        let e = rows[i]
        if e[0] != "" { win_text(x + 2, y + 1 + i, e[0], t["accent"], t["bg"]) }
        win_text(x + 2 + e[2], y + 1 + i, e[1], t["fg"], t["bg"])
        i = i + 1
    }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    hot = []
    win_rect(0, 0, w, h, t["panel"])
    let nm = path
    if nm == "" { nm = "(no program)" }
    win_text(0, 0, str_pad(" Compiler  -  " + nm, w), t["selfg"], t["sel"])
    draw_buttons(t, w)
    if mode == "listing" { draw_listing(t, w, h) }
    else {
        if path != "" { win_text(1, 2, slice("Source: " + leaf_of(path) + ", " + commas(len(src_lines)) + " lines", 0, w - 2), t["dim"], t["panel"]) }
        draw_log(t, w, h)
    }
    # the result line, then the name | notice line
    win_rect(0, h - 2, w, 1, t["panel"])
    win_text(1, h - 2, slice(result, 0, w - 2), colour_of(t, result_kind), t["panel"])
    win_rect(0, h - 1, w, 1, t["bg"])
    let name = leaf_of(path)
    if path == "" { name = "compiler" }
    let n2 = " " + name
    if len(n2) > floor(w / 2) { n2 = slice(n2, 0, floor(w / 2) - 1) + "~" }
    win_text(0, h - 1, n2, t["fg"], t["bg"])
    if msg != "" {
        let nx = len(n2)
        win_text(nx, h - 1, " | ", t["dim"], t["bg"])
        nx = nx + 3
        if nx < w { win_text(nx, h - 1, slice(" " + msg + " ", 0, w - nx), t["selfg"], t["sel"]) }
    }
    if mode == "open" { draw_open(t, w, h) }
    else if mode == "help" { draw_help(t, w, h) }
}
