# name: Editor
# icon: E
# group: WRITE & PROGRAM
# version: 1.4
# size: 78x24
# desc: Text and website editor (CTRL S saves, CTRL Z / Y undo and redo, CTRL A / L select, ALT H sideways scroll, CTRL P saves as, Auto Complete, ALT I inserts HTML / sprite / model phrases, F5 opens .qsp sprites and .qm3 models, ALT K checks them, ALT C compiles .q programs, ALT Q spelling in .txt, ALT S spell check on/off)

let lines = [""]
let path = ""
let cy = 0
let cx = 0
let top = 0
let left = 0
let want = 0
let dirty = false
let undo = []
let redo = []
let skip_snap = false     # the next snap() is already covered (a selection was just replaced)
let sy = -1               # the selection: anchor row (-1 = nothing selected) and column; the other end is the cursor
let sx = 0
let hmode = "smooth"      # sideways scrolling: smooth (a few columns at a time) | fixed (whole pages)
let free_view = false     # the view was scrolled by hand: it stays put until the cursor moves
let gen = 0               # changes whenever the text changes
let maxgen = -1
let maxn = -1
let maxw = 0              # length of the longest line
let gtw = 60              # text columns on screen (set by draw)
let gth = 20
let hb_on = false         # the sideways scroll bar is shown
let hb_y = 0
let hb_len = 1
let hb_ts = 1
let hb_tp = 0
let hscroll_file = ""
let last_op = ""
let msg = ""
let quit_warn = false
let mode = "edit"
let ptext = ""
let plabel = ""
let pmode = ""
let findtext = ""
let sd = nil              # the Save / Save as box: {"title","field","folder","name","type","err","confirm","after"}
let lv = nil              # the "save before leaving?" box: {"sel","after"}
let TYPES = [".txt", ".q", ".md", ".json", ".csv", ".html", ".css", ".js", ".qsp", ".qm3", ".py", ".log", "(any)"]

# spelling (.txt files only): the word list is decompressed by the system the first time any Editor opens in a session
let spell_ok = false
let spell_on = true
let sp_cache = {}         # line text -> misspelled words in it
let sp_gen = -1
let pers_file = ""
let m_items = []          # the menu on the right: Auto Complete words, or spelling suggestions (ALT Q)
let m_kind = ""
let m_word = ""
let m_start = 0
let m_end = 0
let m_add = false         # the last row of the menu is "Add to dictionary"
let m_focus = false       # the menu has the keyboard (Tab / ALT Q)
let m_sel = 0
let m_sig = ""
let m_dismiss = ""
let m_tpls = []           # website files: what each Auto Complete row inserts
let ins = nil             # the Insert tool (ALT I): {"stage","cats","ci","sel","top","items","tpl","fields","fi","vals","text","filter","assets","kind","title"}
let m_x = 0
let m_y = 0
let m_w = 0
let m_n = 0

fn tabs(s) { return str_replace(s, "\t", "    ") }

fn load_file(p) {
    let text = fs_read(p)
    let ls = split(tabs(text), "\n")
    if len(ls) > 1 and ls[len(ls) - 1] == "" { pop(ls) }
    lines = ls
    path = p
    cy = 0 cx = 0 top = 0 left = 0 want = 0
    dirty = false
    undo = []
    redo = []
    sy = -1
    gen = gen + 1
    free_view = false
    msg = "Opened " + p
    if lower(ext_of(p)) == ".qav" { msg = "Songs are made in the Music Composer (type  composer) - not saved here" }
    win_title("Editor - " + p)
}

fn load_personal() {
    if fs_exists(pers_file) {
        let r = os_try(fs_read, [pers_file])
        if r["ok"] { os_spell_personal(split(r["value"], "\n")) }
    }
}

fn spell_start() {
    let r = os_spell_load()
    spell_ok = r["ok"]
    if not spell_ok { msg = "Spell check is unavailable: the dictionary could not be read" }
    spell_on = os_cfg_get("spell_on", "1") != "0"
    pers_file = "/home/" + os_user() + "/personal_dictionary.txt"
    load_personal()
}

fn init(args) {
    spell_start()
    hscroll_file = "/home/" + os_user() + "/.editor_scroll"
    if fs_exists(hscroll_file) {
        let hr = os_try(fs_read, [hscroll_file])
        if hr["ok"] and str_trim(hr["value"]) == "fixed" { hmode = "fixed" }
    }
    if len(args) > 0 {
        let r = os_try(load_file, [args[0]])
        if not r["ok"] {
            path = args[0]
            msg = "New file " + path + " (created when you save)"
            win_title("Editor - " + path)
        } else if len(args) > 1 {
            # a second argument is a line number to go to (the Compiler sends you to the problem)
            let ln = os_try(num, [args[1]])
            if ln["ok"] {
                cy = max(0, min(len(lines) - 1, floor(ln["value"]) - 1))
                cx = 0
                want = 0
                msg = "Line " + str(cy + 1)
            }
        }
    }
}

fn snap(kind) {
    if skip_snap {
        skip_snap = false
        last_op = kind
        return nil
    }
    if kind == last_op and (kind == "type" or kind == "back") { return nil }
    push(undo, [slice(lines, 0), cy, cx])
    if len(undo) > 100 { undo = slice(undo, 1) }
    last_op = kind
}

fn after_restore(word) {
    cy = max(0, min(len(lines) - 1, cy))
    cx = min(cx, len(lines[cy]))
    want = cx
    dirty = true
    quit_warn = false
    last_op = ""
    sy = -1
    gen = gen + 1
    free_view = false
    msg = word
}

fn do_undo() {
    if len(undo) == 0 { msg = "Nothing to undo" return nil }
    push(redo, [slice(lines, 0), cy, cx])
    let s = pop(undo)
    lines = s[0] cy = s[1] cx = s[2]
    after_restore("Undone  (" + str(len(undo)) + " more)   CTRL Y redoes")
}

fn do_redo() {
    if len(redo) == 0 { msg = "Nothing to redo" return nil }
    push(undo, [slice(lines, 0), cy, cx])
    let s = pop(redo)
    lines = s[0] cy = s[1] cx = s[2]
    after_restore("Redone  (" + str(len(redo)) + " more)")
}

# ---- selection ----
fn has_sel() { return sy >= 0 and not (sy == cy and sx == cx) }

fn sel_range() {
    if sy < cy or (sy == cy and sx <= cx) { return [sy, sx, cy, cx] }
    return [cy, cx, sy, sx]
}

fn sel_text() {
    let r = sel_range()
    if r[0] == r[2] { return slice(lines[r[0]], r[1], r[3]) }
    let out = [slice(lines[r[0]], r[1])]
    let i = r[0] + 1
    while i < r[2] { push(out, lines[i]) i = i + 1 }
    push(out, slice(lines[r[2]], 0, r[3]))
    return join(out, "\n")
}

fn sel_delete() {
    let r = sel_range()
    let head = slice(lines[r[0]], 0, r[1])
    let tail = slice(lines[r[2]], r[3])
    lines = slice(lines, 0, r[0]) + [head + tail] + slice(lines, r[2] + 1)
    cy = r[0]
    cx = r[1]
    want = cx
    sy = -1
}

fn select_all() {
    sy = 0 sx = 0
    cy = len(lines) - 1
    cx = len(lines[cy])
    want = cx
    msg = "Selected everything  (CTRL C copies, CTRL X cuts, typing replaces it)"
}

fn select_line() {
    if has_sel() and sx == 0 and cx == 0 and cy > sy {
        if cy < len(lines) - 1 { cy = cy + 1 } else { cx = len(lines[cy]) }
    } else {
        sy = cy sx = 0
        if cy < len(lines) - 1 { cy = cy + 1 cx = 0 } else { cx = len(lines[cy]) }
    }
    want = cx
    if has_sel() { msg = "Line selected  (CTRL L again adds the next line)" }
    else { msg = "That line is empty" sy = -1 }
}

# ---- sideways scrolling ----
fn hstep() { return max(8, gtw - 8) }

fn hscroll(d) {
    free_view = true
    if hmode == "fixed" {
        let st = hstep()
        let p = floor(left / st) + d
        if d < 0 and left % st != 0 { p = floor(left / st) }
        left = max(0, min(p * st, floor(max(0, maxw - 1) / st) * st))
    } else {
        left = max(0, min(left + d * 6, max(0, maxw - gtw + 2)))
    }
}

fn hscroll_to(frac) {
    free_view = true
    let span = max(0, maxw + 1 - gtw)
    left = max(0, min(span, floor(frac * span + 0.5)))
    if hmode == "fixed" {
        let st = hstep()
        left = floor(left / st) * st
    }
}

fn hmode_toggle() {
    if hmode == "smooth" { hmode = "fixed" } else { hmode = "smooth" }
    if hmode == "fixed" { msg = "Sideways scrolling: FIXED - the view moves in whole pages (ALT H changes it)" }
    else { msg = "Sideways scrolling: SMOOTH - a few columns at a time (ALT H changes it)" }
    if hmode == "fixed" { left = floor(left / hstep()) * hstep() }
    if hscroll_file != "" { os_try(fs_write, [hscroll_file, hmode]) }
}

fn touch() {
    redo = []
    gen = gen + 1
    free_view = false
    dirty = true
    quit_warn = false
    want = cx
}

fn save_to(p) {
    if lower(ext_of(p)) == ".qav" { error("songs are made in the Music Composer (type  composer)") }
    fs_write(p, join(lines, "\n") + "\n")
    path = p
    dirty = false
    msg = "Saved " + p
    win_title("Editor - " + p)
}

# ---------------------------------------------------------------- saving, Save as, leaving ------
fn ext_of(name) {
    let at = -1
    let i = 0
    for c in name {
        if c == "." { at = i }
        i = i + 1
    }
    if at <= 0 { return "" }
    return slice(name, at)
}

fn type_index(ext) {
    let i = 0
    for t in TYPES {
        if t == lower(ext) { return i }
        i = i + 1
    }
    return len(TYPES) - 1
}

fn dir_of(p) {
    let parts = split(p, "/")
    let keep = []
    let i = 1
    while i < len(parts) - 1 { push(keep, parts[i]) i = i + 1 }
    return "/" + join(keep, "/")
}

fn leaf_of(p) {
    let parts = split(p, "/")
    return parts[len(parts) - 1]
}

# opens the box where the file is named.  after = what to do after saving: "" | "quit" | "new" | "open"
fn open_save_box(as_new, after) {
    let folder = "/home/" + os_user()
    let name = ""
    let ty = 0
    let title = "Name your file"
    if path != "" and not as_new {
        folder = dir_of(path)
        name = leaf_of(path)
        ty = type_index(ext_of(name))
        title = "Save as"
    }
    if not fs_isdir(folder) { folder = "/" }
    sd = {"title": title, "field": 1, "folder": folder, "name": name, "type": ty, "err": "", "confirm": false, "after": after}
    mode = "saveas"
}

fn do_save() {
    if path == "" { open_save_box(true, "") return nil }
    let r = os_try(save_to, [path])
    if not r["ok"] { msg = "Cannot save: " + r["error"] snd_event("error") }
}

fn final_name() {
    let n = str_trim(sd["name"])
    if n == "" { return "" }
    let ty = TYPES[sd["type"]]
    if ty != "(any)" and ext_of(n) == "" { n = n + ty }
    return n
}

fn final_path() {
    let f = fs_abs("/", str_trim(sd["folder"]))
    if f == "/" { return "/" + final_name() }
    return f + "/" + final_name()
}

# a different type was chosen: the extension in the name follows it
fn set_type(i) {
    let n = str_trim(sd["name"])
    sd["type"] = i
    if n == "" { return nil }
    let old = ext_of(n)
    let base = n
    if old != "" { base = slice(n, 0, len(n) - len(old)) }
    if TYPES[i] != "(any)" { sd["name"] = base + TYPES[i] }
}

fn proceed(after) {
    if after == "quit" { return "close" }
    if after == "new" {
        lines = [""] path = "" cy = 0 cx = 0 top = 0 left = 0 dirty = false undo = [] redo = [] sy = -1 gen = gen + 1 msg = "New file"
        win_title("Editor")
    } else if after == "open" {
        mode = "prompt" plabel = "Open (full path):" pmode = "open" ptext = "/home/" + os_user() + "/"
    }
    return nil
}

fn save_box_commit() {
    if final_name() == "" { sd["err"] = "Type a file name first." return nil }
    let folder = fs_abs("/", str_trim(sd["folder"]))
    if not fs_isdir(folder) { sd["err"] = "That folder does not exist." return nil }
    let p = final_path()
    if fs_isdir(p) { sd["err"] = "That name is a folder." return nil }
    if fs_exists(p) and p != path and not sd["confirm"] { sd["confirm"] = true return nil }
    let r = os_try(save_to, [p])
    if not r["ok"] { sd["err"] = "Cannot save: " + r["error"] sd["confirm"] = false snd_event("error") return nil }
    let after = sd["after"]
    sd = nil
    mode = "edit"
    return proceed(after)
}

fn save_box_key(k) {
    if sd["confirm"] {
        if lower(k) == "y" or k == "enter" { return save_box_commit() }
        sd["confirm"] = false
        return nil
    }
    sd["err"] = ""
    if k == "esc" { sd = nil mode = "edit" msg = "Cancelled" return nil }
    if k == "enter" { return save_box_commit() }
    if k == "tab" or k == "down" { sd["field"] = (sd["field"] + 1) % 3 return nil }
    if k == "up" or k == "shift-tab" { sd["field"] = (sd["field"] + 2) % 3 return nil }
    let f = sd["field"]
    if f == 2 {
        if k == "left" { set_type((sd["type"] + len(TYPES) - 1) % len(TYPES)) }
        else if k == "right" or k == " " { set_type((sd["type"] + 1) % len(TYPES)) }
        return nil
    }
    let key = "folder"
    if f == 1 { key = "name" }
    let v = sd[key]
    if k == "backspace" { if len(v) > 0 { v = slice(v, 0, len(v) - 1) } }
    else if k == "ctrl-v" { v = v + str_trim(split(os_clip_get(), "\n")[0]) }
    else if k == "ctrl-u" { v = "" }
    else if len(k) == 1 and ord(k) >= 32 and len(v) < 120 { v = v + k }
    sd[key] = v
    if f == 1 and ext_of(str_trim(v)) != "" { sd["type"] = type_index(ext_of(str_trim(v))) }
    return nil
}

# leaving (Esc, the Exit button or F12), starting a new file, or opening another one while there are unsaved changes
fn ask_leave(after) {
    lv = {"sel": 0, "after": after}
    mode = "leave"
}

fn leave_choose(i) {
    let after = lv["after"]
    if i == 0 {
        if path == "" {
            lv = nil
            open_save_box(true, after)
            return nil
        }
        let r = os_try(save_to, [path])
        if not r["ok"] {
            msg = "Cannot save: " + r["error"]
            snd_event("error")
            lv = nil
            mode = "edit"
            return nil
        }
        lv = nil
        mode = "edit"
        return proceed(after)
    }
    if i == 1 {
        lv = nil
        mode = "edit"
        dirty = false
        return proceed(after)
    }
    lv = nil
    mode = "edit"
    msg = "Cancelled"
    return nil
}

fn leave_key(k) {
    let key = lower(k)
    if key == "left" or key == "shift-tab" { lv["sel"] = (lv["sel"] + 2) % 3 }
    else if key == "right" or key == "tab" { lv["sel"] = (lv["sel"] + 1) % 3 }
    else if key == "enter" { return leave_choose(lv["sel"]) }
    else if key == "esc" or key == "c" { return leave_choose(2) }
    else if key == "s" { return leave_choose(0) }
    else if key == "d" or key == "n" { return leave_choose(1) }
    return nil
}

# asked by the desktop when F12 / the Exit button is used: false = stay (the box above is shown)
fn can_close() {
    if dirty and mode != "leave" {
        ask_leave("quit")
        return false
    }
    if mode == "leave" { return false }
    return true
}

fn indent_of(s) {
    let n = 0
    for c in s {
        if c == " " { n = n + 1 } else { break }
    }
    return n
}

fn insert_text(t) {
    let parts = split(t, "\n")
    snap("paste")
    let ln = lines[cy]
    let head = slice(ln, 0, cx)
    let tail = slice(ln, cx)
    if len(parts) == 1 {
        lines[cy] = head + parts[0] + tail
        cx = cx + len(parts[0])
    } else {
        let newl = [head + parts[0]]
        let i = 1
        while i < len(parts) - 1 { push(newl, parts[i]) i = i + 1 }
        push(newl, parts[len(parts) - 1] + tail)
        lines = slice(lines, 0, cy) + newl + slice(lines, cy + 1)
        cy = cy + len(parts) - 1
        cx = len(parts[len(parts) - 1])
    }
    touch()
}

fn go(dy) {
    cy = max(0, min(len(lines) - 1, cy + dy))
    cx = min(want, len(lines[cy]))
}

fn find_next(needle) {
    if needle == "" { return nil }
    let n = lower(needle)
    let total = len(lines)
    let step = 0
    while step <= total {
        let row = (cy + step) % total
        let from = 0
        if step == 0 { from = cx + 1 }
        let idx = str_find(lower(lines[row]), n, from)
        if idx >= 0 {
            cy = row cx = idx want = idx
            msg = "Found at line " + str(row + 1)
            return nil
        }
        step = step + 1
    }
    msg = "'" + needle + "' was not found"
}

fn finish_prompt() {
    let v = ptext
    let op = pmode
    mode = "edit"
    if op == "save" {
        if str_trim(v) == "" { msg = "Cancelled" return nil }
        let r = os_try(save_to, [fs_abs("/", v)])
        if not r["ok"] { msg = "Cannot save: " + r["error"] snd_event("error") }
    } else if op == "open" {
        let r = os_try(load_file, [fs_abs("/", v)])
        if not r["ok"] { msg = "Cannot open: " + r["error"] snd_event("error") }
    } else if op == "goto" {
        let n = os_try(num, [v])
        if n["ok"] { cy = max(0, min(len(lines) - 1, n["value"] - 1)) cx = 0 want = 0 }
    } else if op == "find" {
        findtext = v
        find_next(v)
    }
}

fn prompt_key(k) {
    if k == "enter" { finish_prompt() }
    else if k == "esc" { mode = "edit" msg = "Cancelled" }
    else if k == "backspace" { if len(ptext) > 0 { ptext = slice(ptext, 0, len(ptext) - 1) } }
    else if k == "ctrl-v" { ptext = ptext + str_trim(split(os_clip_get(), "\n")[0]) }
    else if len(k) == 1 and ord(k) >= 32 { ptext = ptext + k }
}

# ---------------------------------------------------------------- spelling ------
fn is_txt() {
    if path == "" { return true }
    return lower(ext_of(path)) == ".txt"
}

fn is_quill() {
    if path == "" { return false }
    return lower(ext_of(path)) == ".q"
}

# ALT C: save the program, then open it in the Compiler (F5 runs it there, F6 checks it without running it)
fn open_compiler() {
    if not is_quill() {
        msg = "ALT C compiles Quill programs (.q files).  Spell check on / off is ALT S"
        return nil
    }
    if dirty { do_save() }
    if dirty { return nil }
    os_launch("/system/apps/compiler.q", [path])
}

fn spell_active() { return spell_ok and spell_on and is_txt() }

# website files get HTML / CSS / JavaScript Auto Complete and the Insert tool: "html" | "css" | "js" | ""
fn code_kind() {
    if path == "" { return "" }
    let ck = os_html_kind(path)
    if ck == "qav" { return "" }          # songs are made in the Music Composer, not here
    return ck
}

fn menu_on() { return spell_active() or code_kind() != "" }

# ---------------------------------------------------------------- .qav song files ------
# Colouring, F5 (play / stop), ALT K (check the song) and the highlight that follows the playing note.
let qv_gen = -1           # the text version the colours and the check were worked out for
let qv_spans = []
let qv_info = nil
let qv_nerr = 0
let qv_nwarn = 0
let qv_play_gen = -1      # the text version F5 played: the note highlight is only drawn while the text is unchanged
let qv_issue = -1
let busy_on = false
let follow_play = false   # the view follows the playing note (until a key or the mouse is used)

fn is_qav() { return false }          # songs (.qav) are written in the Music Composer
fn is_qsp() { return code_kind() == "qsp" }
fn is_qm3() { return code_kind() == "qm3" }

fn qv_time(ms) {
    let sec = floor(ms / 1000)
    let r = str(floor(sec / 60)) + ":"
    if sec % 60 < 10 { r = r + "0" }
    return r + str(sec % 60)
}

fn qv_refresh() {
    if qv_gen == gen and len(qv_spans) == len(lines) { return nil }
    qv_gen = gen
    if is_qsp() {
        qv_spans = sprite_colour_lines(lines)
        qv_info = {"issues": sprite_check(join(lines, "\n")), "length": 0, "notes": 0, "tempo": 0, "meter": ""}
    } else if is_qm3() {
        qv_spans = model_colour_lines(lines)
        qv_info = {"issues": model_check(join(lines, "\n")), "length": 0, "notes": 0, "tempo": 0, "meter": ""}
    } else {
        qv_spans = qav_colour(lines)
        qv_info = qav_info(join(lines, "\n"))
    }
    qv_nerr = 0
    qv_nwarn = 0
    for it in qv_info["issues"] {
        if it[2] == "error" { qv_nerr = qv_nerr + 1 } else { qv_nwarn = qv_nwarn + 1 }
    }
}

fn qv_col(cls, t) {
    if cls == 0 { return t["dim"] }
    if cls == 1 { return t["accent"] }
    if cls == 2 { return t["fg"] }
    if cls == 3 { return t["ok"] }
    if cls == 4 { return t["dim"] }
    if cls == 5 { return t["warn"] }
    if cls == 6 { return t["dim"] }
    if cls == 7 { return t["accent"] }
    if cls == 8 { return t["fg"] }
    if cls == 9 { return t["dim"] }
    return t["err"]
}

# F5: play the song in this window, or stop it
fn qv_play_toggle() {
    let st = qav_state()
    if st["state"] == "playing" {
        qav_stop()
        msg = "Stopped"
        return nil
    }
    let r = qav_play(join(lines, "\n"))
    if not r["ok"] {
        msg = r["error"] + "   (ALT K goes through the problems)"
        if r["line"] >= 0 and r["line"] < len(lines) {
            cy = r["line"]
            cx = min(r["col"], len(lines[cy]))
            want = cx
            free_view = false
        }
        snd_event("error")
        return nil
    }
    qv_play_gen = gen
    follow_play = true
    busy_on = true
    os_busy(true)
    msg = "Playing " + qv_time(r["length"]) + "   (F5 stops)"
    if r["warnings"] > 0 { msg = msg + "   " + str(r["warnings"]) + " warning(s): ALT K shows them" }
}

# ALT K: check the song; each press goes to the next problem
fn qv_check() {
    qv_refresh()
    let iss = qv_info["issues"]
    if len(iss) == 0 and is_qsp() {
        let si = sprite_text(join(lines, "\n"))
        msg = "No problems.   " + str(si["w"]) + "x" + str(si["h"]) + ",  " + str(len(si["frames"])) + " frame(s),  " + str(len(keys(si["anims"]))) + " animation(s)"
        sprite_free(si["id"])
        qv_issue = -1
        return nil
    }
    if len(iss) == 0 and is_qm3() {
        let mi = model_text(join(lines, "\n"))
        msg = "No problems.   " + str(len(mi["verts"])) + " points,  " + str(len(mi["faces"])) + " faces,  " + str(len(mi["edges"])) + " lines,  " + str(len(mi["parts"])) + " part(s),  " + str(len(mi["animnames"])) + " animation(s)"
        if mi["id"] > 0 { model_free(mi["id"]) }
        qv_issue = -1
        return nil
    }
    if len(iss) == 0 {
        msg = "No problems.   " + qv_time(qv_info["length"]) + ",  " + str(qv_info["notes"]) + " notes,  tempo " + str(qv_info["tempo"]) + ",  meter " + qv_info["meter"]
        qv_issue = -1
        return nil
    }
    qv_issue = qv_issue + 1
    if qv_issue >= len(iss) { qv_issue = 0 }
    let it = iss[qv_issue]
    cy = max(0, min(len(lines) - 1, it[0]))
    cx = max(0, min(len(lines[cy]), it[1]))
    want = cx
    free_view = false
    let kind = "Warning"
    if it[2] == "error" { kind = "Error" }
    msg = kind + " " + str(qv_issue + 1) + " of " + str(len(iss)) + ", line " + str(it[0] + 1) + ": " + it[3]
}

fn tick() {
    let want_busy = false
    if is_qav() and qv_play_gen == gen {
        let st = qav_state()
        if st["state"] == "playing" { want_busy = true }
    }
    if want_busy != busy_on {
        busy_on = want_busy
        os_busy(want_busy)
    }
}

# puts text (already indented) in place of columns start..end of the cursor line; the cursor goes where the template said
fn place_text(text, row, col, start, end) {
    snap("paste")
    let ln = lines[cy]
    let head = slice(ln, 0, start)
    let tail = slice(ln, end)
    let newl = split(text, "\n")
    newl[0] = head + newl[0]
    newl[len(newl) - 1] = newl[len(newl) - 1] + tail
    lines = slice(lines, 0, cy) + newl + slice(lines, cy + 1)
    if row == 0 { cx = start + col }
    else {
        cy = cy + row
        cx = col
    }
    touch()
}

fn code_accept(i) {
    let f = os_html_fill(m_tpls[i], {}, indent_of(lines[cy]))
    place_text(f[0], f[1], f[2], m_start, m_end)
    close_menu()
}

fn menu_sig() { return str(cy) + "|" + str(cx) + "|" + lines[cy] }

fn menu_total() {
    let n = len(m_items)
    if m_add { n = n + 1 }
    return n
}

fn close_menu() {
    m_focus = false
    m_items = []
    m_add = false
    m_sig = ""
    m_dismiss = menu_sig()
}

# works out what the menu shows for the cursor's position (Auto Complete while a word is being typed)
fn menu_update() {
    if mode != "edit" or not menu_on() {
        m_items = []
        m_add = false
        m_focus = false
        return nil
    }
    let sig = menu_sig()
    if sig == m_sig { return nil }
    m_sig = sig
    m_items = []
    m_add = false
    m_kind = ""
    m_focus = false
    m_sel = 0
    if sig == m_dismiss { return nil }
    let ck = code_kind()
    if ck != "" {
        let r = os_html_complete(ck, lines, cy, cx, path)
        if len(r[1]) > 0 {
            m_tpls = []
            for it in r[1] {
                push(m_items, it[0])
                push(m_tpls, it[1])
            }
            m_kind = "code"
            m_start = r[0]
            m_end = cx
            m_word = ""
        }
        return nil
    }
    if not spell_active() { return nil }
    let wd = os_spell_word_at(lines[cy], cx)
    if len(wd) == 0 { return nil }
    if cx == wd[1] and wd[1] - wd[0] >= 3 {
        let c = os_spell_complete(wd[2], 8)
        if len(c) > 0 {
            m_items = c
            m_kind = "complete"
            m_word = wd[2]
            m_start = wd[0]
            m_end = wd[1]
        }
    }
}

fn spell_guard() {
    if not is_txt() { msg = "Spelling tools work in .txt files only" return false }
    if not spell_ok { msg = "The dictionary is not available" return false }
    if not spell_on { msg = "Spell check is off (ALT S turns it on)" return false }
    return true
}

# ALT Q: suggestions for the word at the cursor (corrections if it is misspelled, otherwise longer words)
fn spell_suggest() {
    if code_kind() != "" {
        m_dismiss = ""
        m_sig = ""
        menu_update()
        if len(m_items) > 0 { m_focus = true m_sel = 0 } else { msg = "No suggestions here" }
        return nil
    }
    if not spell_guard() { return nil }
    let wd = os_spell_word_near(lines[cy], cx)
    if len(wd) == 0 { msg = "There is no word here" return nil }
    let items = []
    let kind = "fix"
    let add = false
    if os_spell_valid(wd[2]) {
        items = os_spell_complete(wd[2], 8)
        kind = "complete"
        if len(items) == 0 { msg = "'" + wd[2] + "' is spelled correctly" return nil }
    } else {
        items = os_spell_suggest(wd[2], 8)
        add = true
    }
    m_items = items
    m_kind = kind
    m_add = add
    m_word = wd[2]
    m_start = wd[0]
    m_end = wd[1]
    m_sig = menu_sig()
    m_dismiss = ""
    m_sel = 0
    m_focus = true
}

fn add_word(w) {
    let nw = os_spell_add(w)
    if nw == "" { return nil }
    let old = ""
    if fs_exists(pers_file) {
        let r = os_try(fs_read, [pers_file])
        if r["ok"] { old = r["value"] }
    }
    if old != "" and not str_ends(old, "\n") { old = old + "\n" }
    let r2 = os_try(fs_write, [pers_file, old + nw + "\n"])
    if r2["ok"] { msg = "Added '" + nw + "' to your dictionary" }
    else { msg = "Added for now, but it could not be saved: " + r2["error"] }
}

# ALT D: add the word at the cursor to your personal dictionary
fn spell_add_here() {
    if not spell_guard() { return nil }
    let wd = os_spell_word_near(lines[cy], cx)
    if len(wd) == 0 { msg = "There is no word to add" return nil }
    add_word(wd[2])
    close_menu()
}

# ALT S
fn spell_toggle() {
    if not is_txt() { msg = "Spell check works in .txt files only" return nil }
    if not spell_ok { msg = "The dictionary is not available" return nil }
    spell_on = not spell_on
    if spell_on { os_try(os_cfg_set, ["spell_on", "1"]) msg = "Spell check ON" }
    else { os_try(os_cfg_set, ["spell_on", "0"]) msg = "Spell check OFF" }
    m_items = []
    m_add = false
    m_focus = false
    m_sig = ""
}

fn menu_accept(i) {
    if m_kind == "code" {
        code_accept(i)
        return nil
    }
    if i >= len(m_items) {
        add_word(m_word)
        close_menu()
        return nil
    }
    let nw = os_spell_case(m_word, m_items[i])
    snap("paste")
    let ln = lines[cy]
    lines[cy] = slice(ln, 0, m_start) + nw + slice(ln, m_end)
    cx = m_start + len(nw)
    touch()
    close_menu()
}

# keys while the menu has the keyboard; false = not used here, the Editor handles the key as usual
fn menu_key(k) {
    let n = menu_total()
    if k == "up" {
        m_sel = m_sel - 1
        if m_sel < 0 { m_sel = n - 1 }
        return true
    }
    if k == "down" or k == "tab" {
        m_sel = m_sel + 1
        if m_sel >= n { m_sel = 0 }
        return true
    }
    if k == "enter" { menu_accept(m_sel) return true }
    if k == "esc" { close_menu() return true }
    m_focus = false
    return false
}

fn spans_for(ln) {
    if has(sp_cache, ln) { return sp_cache[ln] }
    let r = os_spell_scan(ln)
    if len(sp_cache) > 300 { sp_cache = {} }
    sp_cache[ln] = r
    return r
}

fn on_key(k) {
    if sy >= 0 and not has_sel() { sy = -1 }
    if k == "ctrl-left" { hscroll(-1) return nil }
    if k == "ctrl-right" { hscroll(1) return nil }
    if k == "alt-h" { hmode_toggle() return nil }
    if k == "ctrl-z" { do_undo() return nil }
    if k == "ctrl-y" or k == "alt-z" { do_redo() return nil }
    if k == "ctrl-a" { select_all() return nil }
    if k == "ctrl-l" { select_line() return nil }
    if has_sel() {
        if k == "esc" { sy = -1 return nil }
        if k == "ctrl-c" { os_clip_set(sel_text()) msg = "Copied the selection" return nil }
        if k == "ctrl-x" {
            os_clip_set(sel_text())
            snap("sel")
            sel_delete()
            touch()
            msg = "Cut the selection"
            return nil
        }
        if k == "backspace" or k == "delete" or k == "ctrl-k" {
            snap("sel")
            sel_delete()
            touch()
            return nil
        }
        if k == "enter" or k == "tab" or k == "ctrl-v" or (len(k) == 1 and ord(k) >= 32) {
            snap("sel")
            sel_delete()
            skip_snap = true
            gen = gen + 1
        }
        if k == "left" or k == "right" or k == "up" or k == "down" or k == "home" or k == "end" or k == "pageup" or k == "pagedown" { sy = -1 }
    }
    if k == "f5" and is_qav() { qv_play_toggle() return nil }
    if k == "f5" and is_qsp() {
        if path == "" or dirty { msg = "Save the sprite first (CTRL S), then F5 opens it in the Sprite Editor" return nil }
        os_launch("/system/apps/spriteeditor.q", [path])
        return nil
    }
    if k == "f5" and is_qm3() {
        if path == "" or dirty { msg = "Save the model first (CTRL S), then F5 opens it in the Model Editor" return nil }
        os_launch("/system/apps/modeleditor.q", [path])
        return nil
    }
    if (k == "alt-k") and (is_qav() or is_qsp() or is_qm3()) { qv_check() return nil }
    if k == "alt-q" { spell_suggest() return nil }
    if k == "alt-d" { spell_add_here() return nil }
    if k == "alt-c" { open_compiler() return nil }
    if k == "alt-s" { spell_toggle() return nil }
    if k == "alt-i" { open_insert() return nil }
    if k == "tab" and len(m_items) > 0 and menu_on() { m_focus = true m_sel = 0 return nil }
    if k == "ctrl-s" { do_save() return nil }
    if k == "ctrl-p" { open_save_box(false, "") return nil }
    if k == "esc" {
        if dirty { ask_leave("quit") return nil }
        return "close"
    }
    if k == "ctrl-o" {
        if dirty { ask_leave("open") return nil }
        proceed("open")
        return nil
    }
    if k == "ctrl-g" { mode = "prompt" plabel = "Go to line:" pmode = "goto" ptext = "" return nil }
    if k == "ctrl-f" { mode = "prompt" plabel = "Find:" pmode = "find" ptext = findtext return nil }
    if k == "f3" { find_next(findtext) return nil }
    if k == "ctrl-n" {
        if dirty { ask_leave("new") return nil }
        proceed("new")
        return nil
    }
    if k == "left" or k == "right" or k == "up" or k == "down" or k == "home" or k == "end" or k == "pageup" or k == "pagedown" { free_view = false }
    if k == "left" { if cx > 0 { cx = cx - 1 } else if cy > 0 { cy = cy - 1 cx = len(lines[cy]) } want = cx last_op = "" }
    else if k == "right" {
        if cx < len(lines[cy]) { cx = cx + 1 } else if cy < len(lines) - 1 { cy = cy + 1 cx = 0 }
        want = cx last_op = ""
    }
    else if k == "up" { go(-1) last_op = "" }
    else if k == "down" { go(1) last_op = "" }
    else if k == "pageup" { go(-15) }
    else if k == "pagedown" { go(15) }
    else if k == "home" {
        let first = indent_of(lines[cy])
        if cx != first { cx = first } else { cx = 0 }
        want = cx
    }
    else if k == "end" { cx = len(lines[cy]) want = cx }
    else if k == "enter" {
        snap("enter")
        let ln = lines[cy]
        let head = slice(ln, 0, cx)
        let tail = slice(ln, cx)
        let ind = indent_of(head)
        if str_ends(str_trim(head), "{") { ind = ind + 4 }
        if str_starts(str_trim(tail), "}") and ind >= 4 { ind = ind - 4 }
        lines[cy] = head
        lines = slice(lines, 0, cy + 1) + [str_rep(" ", ind) + str_trim(tail)] + slice(lines, cy + 1)
        cy = cy + 1
        cx = ind
        touch()
    }
    else if k == "backspace" {
        if cx > 0 {
            snap("back")
            lines[cy] = slice(lines[cy], 0, cx - 1) + slice(lines[cy], cx)
            cx = cx - 1
            touch()
        } else if cy > 0 {
            snap("join")
            let prev = len(lines[cy - 1])
            lines[cy - 1] = lines[cy - 1] + lines[cy]
            lines = slice(lines, 0, cy) + slice(lines, cy + 1)
            cy = cy - 1
            cx = prev
            touch()
        }
    }
    else if k == "delete" {
        if cx < len(lines[cy]) {
            snap("back")
            lines[cy] = slice(lines[cy], 0, cx) + slice(lines[cy], cx + 1)
            touch()
        } else if cy < len(lines) - 1 {
            snap("join")
            lines[cy] = lines[cy] + lines[cy + 1]
            lines = slice(lines, 0, cy + 1) + slice(lines, cy + 2)
            touch()
        }
    }
    else if k == "tab" {
        snap("type")
        let n = 4 - (cx % 4)
        lines[cy] = slice(lines[cy], 0, cx) + str_rep(" ", n) + slice(lines[cy], cx)
        cx = cx + n
        touch()
    }
    else if k == "ctrl-k" or k == "ctrl-x" {
        snap("line")
        if k == "ctrl-x" { os_clip_set(lines[cy] + "\n") }
        if len(lines) == 1 { lines = [""] } else { lines = slice(lines, 0, cy) + slice(lines, cy + 1) }
        if cy >= len(lines) { cy = len(lines) - 1 }
        cx = min(cx, len(lines[cy]))
        touch()
    }
    else if k == "ctrl-c" { os_clip_set(lines[cy] + "\n") msg = "Copied the line" }
    else if k == "ctrl-d" {
        snap("line")
        lines = slice(lines, 0, cy + 1) + [lines[cy]] + slice(lines, cy + 1)
        cy = cy + 1
        touch()
    }
    else if k == "ctrl-v" {
        let t = os_clip_get()
        if t != "" { insert_text(tabs(replace_cr(t))) }
    }
    else if len(k) == 1 and ord(k) >= 32 {
        snap("type")
        lines[cy] = slice(lines[cy], 0, cx) + k + slice(lines[cy], cx)
        cx = cx + 1
        touch()
    }
    return nil
}

fn replace_cr(t) { return str_replace(t, "\r", "") }

fn event(ev) {
    if not (ev["type"] == "key" and ev["key"] == "f5") { follow_play = false }
    let sz = win_size()
    let h = sz[1] - 2
    if mode == "insert" and ins != nil {
        if ev["type"] == "key" { ins_key(ev["key"]) }
        else if ev["type"] == "click" { ins_click(ev, sz[0], sz[1]) }
        else if ev["type"] == "wheel" { ins["sel"] = max(0, ins["sel"] + ev["delta"]) }
        return nil
    }
    if ev["type"] == "wheel" {
        top = max(0, min(len(lines) - 1, top + ev["delta"] * 3))
        return nil
    }
    if ev["type"] == "hwheel" {
        if mode == "edit" and maxw + 1 > gtw { hscroll(ev["delta"]) }
        return nil
    }
    if ev["type"] == "click" {
        if mode == "leave" {
            let lay = leave_layout(sz[0], sz[1])
            if ev["y"] == lay[5] {
                let i = 0
                let widths = [8, 14, 10]
                for bx in lay[4] {
                    if ev["x"] >= bx and ev["x"] < bx + widths[i] { return leave_choose(i) }
                    i = i + 1
                }
            }
            return nil
        }
        if mode == "saveas" and not sd["confirm"] {
            let by = save_box_y(sz[1])
            let r = ev["y"] - by
            if r == 3 or r == 4 { sd["field"] = 0 }
            else if r == 6 or r == 7 { sd["field"] = 1 }
            else if r == 9 or r == 10 { sd["field"] = 2 }
            return nil
        }
        if mode == "edit" and m_n > 0 and ev["x"] > m_x and ev["x"] < m_x + m_w - 1 and ev["y"] > m_y and ev["y"] <= m_y + m_n {
            menu_accept(ev["y"] - m_y - 1)
            return nil
        }
        if mode == "edit" and hb_on and ev["y"] == hb_y {
            let x = ev["x"]
            if x < 5 { hmode_toggle() }
            else if x == 5 { hscroll(-1) }
            else if x == sz[0] - 1 { hscroll(1) }
            else {
                let tx = x - 6
                if hmode == "fixed" {
                    if tx < hb_tp { hscroll(-1) } else if tx >= hb_tp + hb_ts { hscroll(1) }
                } else {
                    hscroll_to(tx / max(1, hb_len - 1))
                }
            }
            return nil
        }
        if mode == "edit" and ev["y"] >= 1 and ev["y"] <= gth {
            let row = top + ev["y"] - 1
            if row >= len(lines) { row = len(lines) - 1 }
            cy = row
            free_view = false
            if ev["x"] < 5 {
                sy = -1
                cx = 0
                select_line()
                return nil
            }
            sy = -1
            cx = max(0, min(len(lines[cy]), ev["x"] - 5 + left))
            want = cx
        }
        return nil
    }
    if ev["type"] != "key" { return nil }
    if mode == "saveas" { return save_box_key(ev["key"]) }
    if mode == "leave" { return leave_key(ev["key"]) }
    if mode == "prompt" { prompt_key(ev["key"]) return nil }
    menu_update()
    if m_focus and menu_key(ev["key"]) { return nil }
    return on_key(ev["key"])
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    let th = h - 2
    let tw = w - 5
    if maxgen != gen or maxn != len(lines) {
        maxgen = gen
        maxn = len(lines)
        let mw = 0
        for ln in lines { if len(ln) > mw { mw = len(ln) } }
        maxw = mw
    }
    hb_on = maxw + 1 > tw
    if hb_on { th = th - 1 }
    gtw = tw
    gth = th
    let qv_on = is_qav() or is_qsp() or is_qm3()
    let pst = nil
    let hl = false
    if qv_on {
        qv_refresh()
        pst = qav_state()
        hl = qv_play_gen == gen and pst["state"] == "playing" and pst["line"] >= 0
    }
    if hl and follow_play {
        # follow the music: keep the line being played in view (the cursor stays where it is)
        if pst["line"] < top or pst["line"] >= top + th { top = max(0, min(len(lines) - 1, pst["line"] - 3)) }
    } else {
        if cy < top { top = cy }
        if cy >= top + th { top = cy - th + 1 }
    }
    if not free_view {
        if hmode == "fixed" {
            if cx < left or cx >= left + tw { left = floor(cx / hstep()) * hstep() }
        } else {
            if cx < left { left = cx }
            if cx >= left + tw { left = cx - tw + 1 }
        }
    }
    if left > 0 and maxw + 1 <= tw { left = 0 }
    win_rect(0, 0, w, h, t["panel"])
    let name = path
    if name == "" { name = "untitled" }
    let star = ""
    if dirty { star = "*" }
    let info = " CTRL S Save   CTRL O Open   CTRL P Save As   CTRL F Find   ESC Quit"
    if w >= 78 and spell_active() { info = info + "  ALT Q Spell" }
    else if w >= 78 and is_qav() { info = " CTRL S Save  CTRL F Find  F5 Play  ALT K Check  ALT I Insert  ESC Quit" }
    else if w >= 78 and is_qm3() { info = " CTRL S Save  CTRL F Find  F5 Model Editor  ALT K Check  ALT I Insert  ESC Quit" }
    else if w >= 78 and is_qsp() { info = " CTRL S Save  CTRL F Find  F5 Sprite Editor  ALT K Check  ALT I Insert  ESC Quit" }
    else if w >= 78 and code_kind() != "" { info = info + "  ALT I Insert" }
    if w >= 78 and is_quill() { info = info + "  ALT C Compile" }

    let sp_on = spell_active()
    if os_spell_gen() != sp_gen {
        sp_cache = {}
        sp_gen = os_spell_gen()
    }
    win_rect(0, 0, w, 1, t["accent"])
    win_text(0, 0, slice(info, 0, w), t["titlefg"], t["accent"])
    let sel_on = has_sel()
    let sr = [0, 0, 0, 0]
    if sel_on { sr = sel_range() }
    let y = 0
    while y < th {
        let i = top + y
        if i < len(lines) {
            let g = str_rjust(i + 1, 4)
            let col = t["dim"]
            if i == cy { col = t["accent"] }
            win_text(0, y + 1, g, col, t["panel"])
            let fg = t["fg"]
            if str_starts(str_trim(lines[i]), "#") { fg = t["dim"] }
            win_text(5, y + 1, slice(lines[i], left, left + tw), fg, t["panel"])
            if qv_on and i < len(qv_spans) {
                for qs in qv_spans[i] {
                    let q0 = max(qs[0], left)
                    let q1 = min(qs[1], left + tw)
                    if q1 > q0 {
                        if len(qs) > 4 { win_text(5 + q0 - left, y + 1, slice(lines[i], q0, q1), qs[3], qs[4]) }
                        else { win_text(5 + q0 - left, y + 1, slice(lines[i], q0, q1), qv_col(qs[2], t), t["panel"]) }
                    }
                }
                if hl and i == pst["line"] {
                    let h0 = max(pst["col"], left)
                    let h1 = min(pst["col"] + pst["tlen"], left + tw)
                    if h1 > h0 { win_text(5 + h0 - left, y + 1, slice(lines[i], h0, h1), t["selfg"], t["sel"]) }
                }
            }
            if sp_on {
                for sw in spans_for(lines[i]) {
                    if not (i == cy and sw[0] <= cx and cx <= sw[1]) {
                        let s0 = max(sw[0], left)
                        let e0 = min(sw[1], left + tw)
                        if e0 > s0 { win_text(5 + s0 - left, y + 1, slice(lines[i], s0, e0), t["warn"], t["panel"]) }
                    }
                }
            }
            if sel_on and i >= sr[0] and i <= sr[2] {
                let f0 = 0
                let f1 = len(lines[i]) + 1
                if i == sr[0] { f0 = sr[1] }
                if i == sr[2] { f1 = sr[3] }
                let a0 = max(f0, left)
                let b0 = min(f1, left + tw)
                if b0 > a0 {
                    let seg = slice(lines[i], a0, b0)
                    seg = seg + str_rep(" ", (b0 - a0) - len(seg))
                    win_text(5 + a0 - left, y + 1, seg, t["selfg"], t["sel"])
                }
            }
        }
        y = y + 1
    }
    if hb_on {
        hb_y = h - 2
        hb_len = max(2, w - 7)
        let total = maxw + 1
        hb_ts = max(1, min(hb_len, floor(hb_len * tw / total)))
        let span = max(1, total - tw)
        hb_tp = floor((hb_len - hb_ts) * min(left, span) / span)
        win_rect(0, hb_y, w, 1, t["bg"])
        let lab = "Smth"
        if hmode == "fixed" { lab = "Fixd" }
        win_text(0, hb_y, lab, t["dim"], t["bg"])
        win_text(5, hb_y, "<", t["fg"], t["bg"])
        win_text(w - 1, hb_y, ">", t["fg"], t["bg"])
        win_rect(6, hb_y, hb_len, 1, t["panel"])
        win_rect(6 + hb_tp, hb_y, hb_ts, 1, t["accent"])
    }
    if mode == "prompt" {
        win_rect(0, h - 1, w, 1, t["bg"])
        win_text(0, h - 1, plabel + " " + ptext + "_", t["fg"], t["bg"])
    } else {
        win_rect(0, h - 1, w, 1, t["bg"])
        let pos = "Ln " + str(cy + 1) + ", Col " + str(cx + 1) + " "
        if sel_on {
            if sr[0] == sr[2] { pos = "Sel " + str(sr[3] - sr[1]) + " chars   " + pos }
            else { pos = "Sel " + str(sr[2] - sr[0] + 1) + " lines   " + pos }
        }
        if spell_ok and is_txt() {
            let lg = "UK"
            if os_spell_lang() == "us" { lg = "US" }
            if spell_on { pos = "Spell " + lg + "   " + pos } else { pos = "Spell off   " + pos }
        }
        if qv_on and qv_info != nil and (is_qsp() or is_qm3()) {
            if qv_nerr > 0 { pos = str(qv_nerr) + " problem(s)   " + pos }
        } else if qv_on and qv_info != nil {
            let piece = qv_time(qv_info["length"]) + "  " + str(qv_info["notes"]) + " notes"
            if qv_nerr > 0 { piece = piece + "  " + str(qv_nerr) + " error(s)" }
            else if qv_nwarn > 0 { piece = piece + "  " + str(qv_nwarn) + " warning(s)" }
            if pst["state"] == "playing" { piece = "> " + qv_time(pst["pos"]) + " / " + qv_time(pst["len"]) + "   " + piece }
            pos = piece + "   " + pos
        }
        let room = max(0, w - len(pos) - 2)
        let fname = " " + name + star
        if msg == "" {
            win_text(0, h - 1, slice(fname, 0, room), t["fg"], t["bg"])
        } else {
            # the file name, then a line ( | ), then the notice in a small highlighted box
            if len(fname) > floor(room / 2) { fname = slice(fname, 0, max(4, floor(room / 2) - 1)) + "~" }
            win_text(0, h - 1, fname, t["fg"], t["bg"])
            let nx = len(fname)
            win_text(nx, h - 1, " | ", t["dim"], t["bg"])
            nx = nx + 3
            if nx < room {
                win_text(nx, h - 1, slice(" " + msg + " ", 0, room - nx), t["selfg"], t["sel"])
            }
        }
        win_text(w - len(pos), h - 1, pos, t["dim"], t["bg"])
        let ch = " "
        if cx < len(lines[cy]) { ch = lines[cy][cx] }
        if mode == "edit" and cx >= left and cx < left + tw and cy >= top and cy < top + th { win_text(5 + cx - left, 1 + cy - top, ch, t["panel"], t["fg"]) }
    }
    draw_menu(t, w, h)
    if mode == "saveas" { draw_save_box(t, w, h) }
    if mode == "leave" { draw_leave(t, w, h) }
    if mode == "insert" and ins != nil { draw_insert(t, w, h) }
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

fn save_box_w(w) { return min(w - 2, 64) }

fn save_box_y(h) { return max(0, floor((h - 14) / 2)) }

fn draw_field(t, x, y, bw, text, active) {
    let bg = t["panel"]
    let fg = t["fg"]
    if active { bg = t["sel"] fg = t["selfg"] }
    win_rect(x, y, bw, 1, bg)
    let shown = text
    if active { shown = shown + "_" }
    if len(shown) > bw - 2 { shown = slice(shown, len(shown) - (bw - 2)) }
    win_text(x + 1, y, shown, fg, bg)
}

fn draw_save_box(t, w, h) {
    let bw = save_box_w(w)
    let bh = 14
    let x = floor((w - bw) / 2)
    let y = save_box_y(h)
    frame(t, x, y, bw, bh, sd["title"])
    let iw = bw - 4
    win_text(x + 2, y + 2, "Folder:", t["dim"], t["bg"])
    draw_field(t, x + 2, y + 3, iw, sd["folder"], sd["field"] == 0 and not sd["confirm"])
    win_text(x + 2, y + 5, "File name:", t["dim"], t["bg"])
    draw_field(t, x + 2, y + 6, iw, sd["name"], sd["field"] == 1 and not sd["confirm"])
    win_text(x + 2, y + 8, "File type:", t["dim"], t["bg"])
    let tb = t["panel"]
    let tf = t["fg"]
    if sd["field"] == 2 and not sd["confirm"] { tb = t["sel"] tf = t["selfg"] }
    win_rect(x + 2, y + 9, iw, 1, tb)
    win_text(x + 3, y + 9, "<  " + TYPES[sd["type"]] + "  >", tf, tb)
    let fname = final_name()
    if fname == "" { fname = "(no name yet)" }
    win_text(x + 2, y + 11, slice("Saves as: " + final_path_text(fname), 0, iw), t["dim"], t["bg"])
    if sd["confirm"] {
        win_text(x + 2, y + 12, slice("That file exists. Replace it? (Y/N)", 0, iw), t["warn"], t["bg"])
    } else if sd["err"] != "" {
        win_text(x + 2, y + 12, slice(sd["err"], 0, iw), t["err"], t["bg"])
    } else {
        win_text(x + 2, y + 12, slice("Tab / Up / Down = field   Left / Right = type   Enter = save   Esc = cancel", 0, iw), t["dim"], t["bg"])
    }
}

fn final_path_text(n) {
    let f = fs_abs("/", str_trim(sd["folder"]))
    if n == "(no name yet)" { return f + "/" }
    if f == "/" { return "/" + n }
    return f + "/" + n
}

fn leave_layout(w, h) {
    let bw = min(w - 2, 58)
    let bh = 10
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
    let labels = ["Save", "Don't save", "Cancel"]
    let xs = []
    let total = 0
    for lb in labels { total = total + len(lb) + 4 }
    total = total + 2
    let bx = x + max(1, floor((bw - total) / 2))
    for lb in labels {
        push(xs, bx)
        bx = bx + len(lb) + 5
    }
    return [x, y, bw, bh, xs, y + bh - 3]
}

fn draw_leave(t, w, h) {
    let lay = leave_layout(w, h)
    let x = lay[0]
    let y = lay[1]
    let bw = lay[2]
    frame(t, x, y, bw, lay[3], "Unsaved changes")
    let nm = "this new file"
    if path != "" { nm = leaf_of(path) }
    let first = "Save the changes to " + nm + "?"
    win_text(x + 2, y + 2, slice(first, 0, bw - 4), t["fg"], t["bg"])
    win_text(x + 2, y + 3, slice("Unsaved changes will be LOST if you leave", 0, bw - 4), t["warn"], t["bg"])
    win_text(x + 2, y + 4, slice("without saving.", 0, bw - 4), t["warn"], t["bg"])
    let labels = ["Save", "Don't save", "Cancel"]
    let i = 0
    for lb in labels {
        let txt = "  " + lb + "  "
        if i == lv["sel"] { win_text(lay[4][i], lay[5], txt, t["selfg"], t["sel"]) }
        else { win_text(lay[4][i], lay[5], txt, t["fg"], t["inactive"]) }
        i = i + 1
    }
    win_text(x + 2, y + 8, slice("S / D / C or Left, Right + Enter", 0, bw - 4), t["dim"], t["bg"])
}

fn draw_menu(t, w, h) {
    m_n = 0
    if mode != "edit" { return nil }
    menu_update()
    let total = menu_total()
    if total == 0 { return nil }
    if w < 40 or h < 8 { return nil }
    let mw = 28
    if m_kind == "code" {
        for lb in m_items { mw = max(mw, len(lb) + 4) }
        mw = max(20, min(mw, min(46, w - 4)))
    }
    let x = w - mw - 1
    let py = 1 + cy - top
    let y = py + 1
    if y + total + 2 > h { y = py - total - 2 }
    if y < 1 {
        y = 1
        total = min(total, h - 4)
    }
    let name = "Auto Complete"
    if m_kind == "fix" { name = "Spelling" }
    let title = " " + name + " "
    let hint = " Tab = choose "
    if m_focus { hint = " Up/Down Enter " }
    win_text(x, y, "┌" + title + str_rep("─", mw - 2 - len(title)) + "┐", t["border"], t["panel"])
    let i = 0
    while i < total {
        let label = " + Add to dictionary"
        if i < len(m_items) { label = " " + m_items[i] }
        label = str_pad(slice(label, 0, mw - 2), mw - 2)
        win_text(x, y + 1 + i, "│", t["border"], t["panel"])
        if m_focus and i == m_sel { win_text(x + 1, y + 1 + i, label, t["panel"], t["accent"]) }
        else { win_text(x + 1, y + 1 + i, label, t["fg"], t["panel"]) }
        win_text(x + mw - 1, y + 1 + i, "│", t["border"], t["panel"])
        i = i + 1
    }
    win_text(x, y + total + 1, "└" + hint + str_rep("─", mw - 2 - len(hint)) + "┘", t["border"], t["panel"])
    m_x = x
    m_y = y
    m_w = mw
    m_n = total
}

# ---------------------------------------------------------------- the Insert tool (ALT I) ------
fn open_insert() {
    let ck = code_kind()
    if ck == "" { msg = "The Insert tool works in website files (.html, .css, .js) sprites (.qsp) and models (.qm3)" return nil }
    let cats = os_html_catalog(ck)
    if len(cats) == 0 {
        if ck == "qav" { msg = "The song dictionary could not be read" } else if ck == "qsp" { msg = "The sprite phrases could not be read" } else if ck == "qm3" { msg = "The model phrases could not be read" } else { msg = "The HTML dictionary could not be read" }
        return nil
    }
    ins = {"stage": "cat", "cats": cats, "ci": 0, "sel": 0, "top": 0, "tpl": "", "fields": [], "fi": 0, "vals": {}, "text": "", "filter": "", "assets": [], "kind": ck, "title": "Insert", "hint": ""}
    mode = "insert"
    m_items = []
    m_focus = false
}

fn ins_close(note) {
    ins = nil
    mode = "edit"
    msg = note
    m_sig = ""
    m_dismiss = menu_sig()
}

# the rows shown in the list for the current step: [label, value]
fn ins_view() {
    let out = []
    let st = ins["stage"]
    if st == "cat" {
        for c in ins["cats"] { push(out, [c[0] + "  (" + str(len(c[1])) + ")", ""]) }
        return out
    }
    let f = lower(ins["filter"])
    if st == "item" {
        let i = 0
        for it in ins["cats"][ins["ci"]][1] {
            if f == "" or str_find(lower(it[0]), f, 0) >= 0 or str_find(lower(it[1]), f, 0) >= 0 { push(out, [it[0], i]) }
            i = i + 1
        }
    } else if st == "image" {
        if ins["filter"] != "" { push(out, ["use what I typed: " + ins["filter"], "typed"]) }
        for a in ins["assets"] {
            if f == "" or str_find(lower(a), f, 0) >= 0 { push(out, [a, a]) }
        }
    }
    return out
}

fn ins_next_field() {
    if ins["fi"] >= len(ins["fields"]) {
        let f = os_html_fill(ins["tpl"], ins["vals"], indent_of(lines[cy]))
        place_text(f[0], f[1], f[2], cx, cx)
        ins_close("Inserted: " + ins["title"])
        return nil
    }
    let fld = ins["fields"][ins["fi"]]
    ins["sel"] = 0
    ins["top"] = 0
    ins["filter"] = ""
    ins["hint"] = ""
    if fld[2] == "image" {
        ins["assets"] = os_site_assets()
        if len(ins["assets"]) > 0 { ins["stage"] = "image" return nil }
        ins["hint"] = "Tip: set the Images folder (Website Developer > S > I) to pick pictures from a list."
    }
    ins["stage"] = "field"
    ins["text"] = fld[1]
}

fn ins_pick_item(idx) {
    let it = ins["cats"][ins["ci"]][1][idx]
    ins["title"] = it[0]
    ins["tpl"] = it[2]
    ins["fields"] = os_html_fields(it[2])
    ins["fi"] = 0
    ins["vals"] = {}
    ins_next_field()
}

fn ins_enter() {
    let st = ins["stage"]
    if st == "cat" {
        ins["ci"] = ins["sel"]
        ins["stage"] = "item"
        ins["sel"] = 0
        ins["top"] = 0
        ins["filter"] = ""
        return nil
    }
    if st == "field" {
        ins["vals"][ins["fields"][ins["fi"]][0]] = ins["text"]
        ins["fi"] = ins["fi"] + 1
        ins_next_field()
        return nil
    }
    let v = ins_view()
    if len(v) == 0 { return nil }
    let at = min(ins["sel"], len(v) - 1)
    if st == "item" { ins_pick_item(v[at][1]) }
    else if st == "image" {
        let val = v[at][1]
        if val == "typed" { val = ins["filter"] }
        ins["vals"][ins["fields"][ins["fi"]][0]] = val
        ins["fi"] = ins["fi"] + 1
        ins_next_field()
    }
}

fn ins_key(k) {
    let st = ins["stage"]
    if k == "esc" {
        if st == "item" { ins["stage"] = "cat" ins["sel"] = ins["ci"] ins["filter"] = "" return nil }
        ins_close("Cancelled")
        return nil
    }
    if k == "enter" { ins_enter() return nil }
    if st == "field" {
        if k == "backspace" { if len(ins["text"]) > 0 { ins["text"] = slice(ins["text"], 0, len(ins["text"]) - 1) } }
        else if k == "ctrl-u" { ins["text"] = "" }
        else if k == "ctrl-v" { ins["text"] = ins["text"] + str_trim(split(os_clip_get(), "\n")[0]) }
        else if len(k) == 1 and ord(k) >= 32 and len(ins["text"]) < 200 { ins["text"] = ins["text"] + k }
        return nil
    }
    let n = len(ins_view())
    if k == "up" { ins["sel"] = max(0, ins["sel"] - 1) }
    else if k == "down" { ins["sel"] = min(max(0, n - 1), ins["sel"] + 1) }
    else if k == "pageup" { ins["sel"] = max(0, ins["sel"] - 8) }
    else if k == "pagedown" { ins["sel"] = min(max(0, n - 1), ins["sel"] + 8) }
    else if k == "home" { ins["sel"] = 0 }
    else if k == "end" { ins["sel"] = max(0, n - 1) }
    else if st != "cat" {
        if k == "backspace" {
            if len(ins["filter"]) > 0 { ins["filter"] = slice(ins["filter"], 0, len(ins["filter"]) - 1) ins["sel"] = 0 ins["top"] = 0 }
        }
        else if k == "ctrl-v" { ins["filter"] = ins["filter"] + str_trim(split(os_clip_get(), "\n")[0]) ins["sel"] = 0 }
        else if len(k) == 1 and ord(k) >= 32 and len(ins["filter"]) < 80 { ins["filter"] = ins["filter"] + k ins["sel"] = 0 ins["top"] = 0 }
    }
}

fn ins_geom(w, h) {
    let bw = min(w - 2, 64)
    let bh = min(h - 2, 20)
    return [max(0, floor((w - bw) / 2)), max(0, floor((h - bh) / 2)), bw, bh]
}

fn ins_click(ev, w, h) {
    let g = ins_geom(w, h)
    if ins["stage"] == "field" { return nil }
    let row = ev["y"] - (g[1] + 4)
    if row >= 0 and row < g[3] - 7 {
        let idx = ins["top"] + row
        if idx < len(ins_view()) {
            if idx == ins["sel"] { ins_enter() } else { ins["sel"] = idx }
        }
    }
}

fn draw_insert(t, w, h) {
    let g = ins_geom(w, h)
    let x = g[0]
    let y = g[1]
    let bw = g[2]
    let bh = g[3]
    let st = ins["stage"]
    let title = "Insert"
    if st == "item" { title = "Insert > " + ins["cats"][ins["ci"]][0] }
    else if st == "field" or st == "image" { title = "Insert > " + ins["title"] }
    frame(t, x, y, bw, bh, title)
    let iw = bw - 4
    if st == "field" {
        let fld = ins["fields"][ins["fi"]]
        win_text(x + 2, y + 2, slice("Step " + str(ins["fi"] + 1) + " of " + str(len(ins["fields"])) + ":", 0, iw), t["dim"], t["bg"])
        win_text(x + 2, y + 3, slice(fld[0] + ":", 0, iw), t["fg"], t["bg"])
        draw_field(t, x + 2, y + 5, iw, ins["text"], true)
        if ins["hint"] != "" { win_text(x + 2, y + 7, slice(ins["hint"], 0, iw), t["warn"], t["bg"]) }
        win_text(x + 2, y + bh - 2, slice("Enter = next   Esc = cancel   (leave blank to skip)", 0, iw), t["dim"], t["bg"])
        return nil
    }
    let lead = "Choose a group:"
    if st == "item" { lead = "Type to filter:  " + ins["filter"] + "_" }
    if st == "image" { lead = "Pick a picture (type to filter or to type a path / web address):  " + ins["filter"] + "_" }
    win_text(x + 2, y + 2, slice(lead, 0, iw), t["accent"], t["bg"])
    let v = ins_view()
    let rows = bh - 7
    if ins["sel"] >= len(v) { ins["sel"] = max(0, len(v) - 1) }
    if ins["sel"] < ins["top"] { ins["top"] = ins["sel"] }
    if ins["sel"] >= ins["top"] + rows { ins["top"] = ins["sel"] - rows + 1 }
    let r = 0
    while r < rows {
        let i = ins["top"] + r
        if i < len(v) {
            let label = str_pad(" " + v[i][0], iw)
            if i == ins["sel"] { win_text(x + 2, y + 4 + r, slice(label, 0, iw), t["panel"], t["accent"]) }
            else { win_text(x + 2, y + 4 + r, slice(label, 0, iw), t["fg"], t["bg"]) }
        }
        r = r + 1
    }
    if len(v) == 0 { win_text(x + 3, y + 4, "Nothing matches.", t["dim"], t["bg"]) }
    win_text(x + 2, y + bh - 2, slice("Up/Down choose   Enter = pick   Esc = back   click a row", 0, iw), t["dim"], t["bg"])
}
