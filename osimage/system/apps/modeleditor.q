# name: Model Editor
# icon: M
# group: CREATE
# version: 1.0
# size: 110x34
# mouse: drag
# desc: Build 3D models (.qm3): points, faces, lines, parts, colours, animations, with a live preview

let LP = 38                    # width of the left panel
let LISTS = ["Points", "Faces", "Lines", "Parts", "Colours", "Anims"]
let STEPS = [0.05, 0.1, 0.25, 0.5, 1, 2]
let D = nil                    # the model: {name, about, by, palette, parts, verts, faces, edges, anims}
let li = 0                     # which list is shown (0 points, 1 faces, 2 lines, 3 parts, 4 colours, 5 anims)
let sels = [0, 0, 0, 0, 0, 0]
let tops = [0, 0, 0, 0, 0, 0]
let picked = []                # points chosen (in order) for a new face or line
let cc = "a"                   # the colour new faces get
let stepi = 2
let rx = 20
let ry = 30
let zoom = 1.0
let vmode = "solid"
let spin = false
let spin_t0 = 0
let spin_base = 30
let show_pts = true
let anim_pv = ""
let anim_t0 = 0
let mid = 0                    # the preview model
let pinfo = nil
let pv_dirty = true
let proj = []
let sname = "model"
let file = ""
let dirty = false
let msg = ""
let mode = "edit"              # edit | prompt | saveas | leave | help
let sd = nil
let lv = nil
let plabel = ""
let phint = ""
let panim = "new"
let ptext = ""
let pkind = ""
let undo_s = []
let redo_s = []
let dragging = false
let dx0 = 0
let dy0 = 0
let drx = 0
let dry = 0
let px0 = 0
let py0 = 1
let pw = 40
let ph = 20

fn say(s) { msg = s }
fn r4(x) { return round(x, 4) }
fn step() { return STEPS[stepi] }

fn copy_list(a) {
    let c = []
    for x in a { push(c, x) }
    return c
}

fn remove_at(a, i) {
    let c = []
    let k = 0
    for x in a {
        if k != i { push(c, x) }
        k = k + 1
    }
    return c
}

fn list_len(n) {
    if n == 0 { return len(D["verts"]) }
    if n == 1 { return len(D["faces"]) }
    if n == 2 { return len(D["edges"]) }
    if n == 3 { return len(D["parts"]) }
    if n == 4 { return len(D["palette"]) }
    return len(D["anims"])
}

fn sel() { return sels[li] }

fn clamp_sels() {
    for n in range(0, 6) {
        let c = list_len(n)
        if sels[n] >= c { sels[n] = max(0, c - 1) }
    }
}

fn set_sel(n, v) { sels[n] = v }

# ---------------------------------------------------------------- the document ------
fn new_doc(kind) {
    D = model_new("model")
    if kind != "" { D = model_add(D, kind, {"colour": "a", "alt": "b"}) }
    sname = "model"
    cc = "a"
    picked = []
    sels = [0, 0, 0, 0, 0, 0]
    tops = [0, 0, 0, 0, 0, 0]
    pv_dirty = true
}

fn from_info(r) {
    D = {"name": r["name"], "about": r["about"], "by": r["by"], "palette": r["palette"], "parts": r["parts"],
         "verts": r["verts"], "faces": r["faces"], "edges": r["edges"], "anims": r["anims"]}
    sname = r["name"]
    if len(D["palette"]) > 0 { cc = D["palette"][0][0] } else { cc = "a" }
    picked = []
    clamp_sels()
    pv_dirty = true
}

fn make_text() {
    D["name"] = sname
    return model_serialize(D)
}

fn snap() {
    push(undo_s, make_text())
    if len(undo_s) > 80 { undo_s = remove_at(undo_s, 0) }
    redo_s = []
    dirty = true
    pv_dirty = true
}

fn restore_text(text) {
    let r = os_try(model_text, [text])
    if not r["ok"] { say(r["error"]) return false }
    from_info(r["value"])
    if r["value"]["id"] > 0 { model_free(r["value"]["id"]) }
    return true
}

fn do_undo() {
    if len(undo_s) == 0 { say("Nothing to undo") return nil }
    push(redo_s, make_text())
    let t = undo_s[len(undo_s) - 1]
    undo_s = remove_at(undo_s, len(undo_s) - 1)
    if restore_text(t) { dirty = true say("Undone") }
}

fn do_redo() {
    if len(redo_s) == 0 { say("Nothing to redo") return nil }
    push(undo_s, make_text())
    let t = redo_s[len(redo_s) - 1]
    redo_s = remove_at(redo_s, len(redo_s) - 1)
    if restore_text(t) { dirty = true say("Redone") }
}

fn rebuild() {
    pv_dirty = false
    D["name"] = sname
    let r = os_try(model_make, [D])
    if not r["ok"] { say("Preview: " + r["error"]) return nil }
    let v = r["value"]
    if not v["ok"] { say("Model problem: " + v["error"]) return nil }
    if mid > 0 { model_free(mid) }
    mid = v["id"]
    pinfo = v
}

# ---------------------------------------------------------------- file ------
fn my_dir() { return "/home/" + os_user() + "/models" }

fn save_to(p) {
    let r = os_try(fs_write, [p, make_text()])
    if not r["ok"] { say(r["error"]) return false }
    file = p
    dirty = false
    say("Saved " + p)
    return true
}

fn do_save() {
    if file == "" { open_save_box("") return nil }
    save_to(file)
}

fn open_path(p) {
    let r = nil
    let lib = str_starts(p, "@models/")
    if lib { r = os_try(model_lib_read, [slice(p, 8)]) }
    else { r = os_try(fs_read, [p]) }
    if not r["ok"] { say(r["error"]) return false }
    let m = os_try(model_text, [r["value"]])
    if not m["ok"] { say(m["error"]) return false }
    if not m["value"]["ok"] { say(m["value"]["error"]) return false }
    from_info(m["value"])
    if m["value"]["id"] > 0 { model_free(m["value"]["id"]) }
    if lib { file = "" sname = sname + "_copy" } else { file = p }
    dirty = false
    undo_s = []
    redo_s = []
    sels = [0, 0, 0, 0, 0, 0]
    tops = [0, 0, 0, 0, 0, 0]
    say("Opened " + p)
    return true
}

# ---------------------------------------------------------------- editing ------
fn cur_part() {
    let n = sels[3]
    if n < len(D["parts"]) { return D["parts"][n][0] }
    return "main"
}

fn colour_ok(ch) {
    for p in D["palette"] { if p[0] == ch { return true } }
    return false
}

fn next_colour(ch, d) {
    let n = len(D["palette"])
    if n == 0 { return ch }
    let i = 0
    let k = 0
    for p in D["palette"] { if p[0] == ch { i = k } k = k + 1 }
    return D["palette"][(i + d + n) % n][0]
}

fn renum(idx, gone) {
    let out = []
    for v in idx {
        if v > gone { push(out, v - 1) } else { push(out, v) }
    }
    return out
}

fn uses(idx, v) {
    for x in idx { if x == v { return true } }
    return false
}

fn add_vertex(x, y, z) {
    snap()
    push(D["verts"], [x, y, z])
    li = 0
    sels[0] = len(D["verts"]) - 1
    say("Added point " + str(sels[0]))
}

fn del_vertex(i) {
    if i >= len(D["verts"]) { return nil }
    snap()
    let nf = []
    let gone = 0
    for f in D["faces"] {
        if uses(f[1], i) { gone = gone + 1 } else { push(nf, [f[0], renum(f[1], i), f[2]]) }
    }
    let ne = []
    for e in D["edges"] {
        if e[1] == i or e[2] == i { gone = gone + 1 }
        else {
            let a = e[1]
            let b = e[2]
            if a > i { a = a - 1 }
            if b > i { b = b - 1 }
            push(ne, [e[0], a, b, e[3]])
        }
    }
    D["verts"] = remove_at(D["verts"], i)
    D["faces"] = nf
    D["edges"] = ne
    let np = []
    for p in picked { if p != i { if p > i { push(np, p - 1) } else { push(np, p) } } }
    picked = np
    clamp_sels()
    if gone > 0 { say("Deleted point " + str(i) + " and " + str(gone) + " face(s) / line(s) that used it") } else { say("Deleted point " + str(i)) }
}

fn nudge(axis, dir) {
    if len(D["verts"]) == 0 { return nil }
    snap()
    let v = D["verts"][sels[0]]
    v[axis] = r4(v[axis] + dir * step())
    say("Point " + str(sels[0]) + ":  " + str(v[0]) + "  " + str(v[1]) + "  " + str(v[2]))
}

fn toggle_pick(i) {
    let np = []
    let was = false
    for p in picked { if p == i { was = true } else { push(np, p) } }
    if was { picked = np say("Unpicked point " + str(i)) }
    else { push(picked, i) say("Picked point " + str(i) + "  (" + str(len(picked)) + " picked)   F makes a face, L a line") }
}

fn make_face() {
    if len(picked) < 3 { say("Pick at least 3 points first (Space on a point, or click it twice)") return nil }
    snap()
    push(D["faces"], [cc, copy_list(picked), cur_part()])
    li = 1
    sels[1] = len(D["faces"]) - 1
    say("Made a face from " + str(len(picked)) + " points")
    picked = []
}

fn make_line() {
    if len(picked) != 2 { say("Pick exactly 2 points first") return nil }
    snap()
    push(D["edges"], [cc, picked[0], picked[1], cur_part()])
    li = 2
    sels[2] = len(D["edges"]) - 1
    say("Made a line")
    picked = []
}

fn delete_item() {
    if li == 0 { del_vertex(sels[0]) return nil }
    if li == 1 {
        if len(D["faces"]) == 0 { return nil }
        snap()
        D["faces"] = remove_at(D["faces"], sels[1])
        clamp_sels()
        say("Deleted the face")
    } else if li == 2 {
        if len(D["edges"]) == 0 { return nil }
        snap()
        D["edges"] = remove_at(D["edges"], sels[2])
        clamp_sels()
        say("Deleted the line")
    } else if li == 3 {
        let p = D["parts"][sels[3]]
        if p[0] == "main" { say("The part  main  cannot be deleted") return nil }
        snap()
        for f in D["faces"] { if f[2] == p[0] { f[2] = "main" } }
        for e in D["edges"] { if e[3] == p[0] { e[3] = "main" } }
        D["parts"] = remove_at(D["parts"], sels[3])
        clamp_sels()
        say("Deleted the part (its faces moved to main)")
    } else if li == 4 {
        if len(D["palette"]) <= 1 { say("Keep at least one colour") return nil }
        let ch = D["palette"][sels[4]][0]
        for f in D["faces"] { if f[0] == ch { say("Colour " + ch + " is used by faces - change them first (C on a face)") return nil } }
        for e in D["edges"] { if e[0] == ch { say("Colour " + ch + " is used by lines - change them first") return nil } }
        snap()
        D["palette"] = remove_at(D["palette"], sels[4])
        clamp_sels()
        if cc == ch { cc = D["palette"][0][0] }
        say("Deleted colour " + ch)
    } else {
        if len(D["anims"]) == 0 { return nil }
        snap()
        D["anims"] = remove_at(D["anims"], sels[5])
        clamp_sels()
        anim_pv = ""
        say("Deleted the animation line")
    }
}

fn anim_name_of(line) { return str_trim(split(line, "=")[0]) }

# ---------------------------------------------------------------- prompts ------
fn ask(kind, label, hint, start) {
    pkind = kind
    plabel = label
    phint = hint
    ptext = start
    mode = "prompt"
}

fn prompt_key(k) {
    if k == "esc" { mode = "edit" return nil }
    if k == "enter" { prompt_done() return nil }
    if k == "backspace" { if len(ptext) > 0 { ptext = slice(ptext, 0, len(ptext) - 1) } return nil }
    if k == "ctrl-u" { ptext = "" return nil }
    if len(k) == 1 { ptext = ptext + k }
}

fn words(t) {
    let out = []
    for w in split(str_trim(t), " ") { if w != "" { push(out, w) } }
    return out
}

fn numbers(ws) {
    let out = []
    for w in ws {
        let r = os_try(num, [w])
        if not r["ok"] { return nil }
        push(out, r["value"])
    }
    return out
}

fn prompt_done() {
    let t = str_trim(ptext)
    mode = "edit"
    if pkind == "vert" {
        let n = numbers(words(t))
        if n == nil or len(n) != 3 { say("Type three numbers:  x y z") return nil }
        snap()
        let v = D["verts"][sels[0]]
        v[0] = n[0]
        v[1] = n[1]
        v[2] = n[2]
        say("Point " + str(sels[0]) + " moved")
    } else if pkind == "pivot" {
        let n = numbers(words(t))
        if n == nil or len(n) != 3 { say("Type three numbers:  x y z") return nil }
        snap()
        D["parts"][sels[3]][1] = n
        say("Pivot set")
    } else if pkind == "part" {
        if t == "" or len(words(t)) != 1 { say("A part name is one word") return nil }
        for p in D["parts"] { if p[0] == t { say("There is already a part called " + t) return nil } }
        snap()
        push(D["parts"], [t, [0, 0, 0]])
        li = 3
        sels[3] = len(D["parts"]) - 1
        say("Added the part " + t + "   (new faces go into the part marked >; E sets its pivot)")
    } else if pkind == "colour" {
        let ws = words(t)
        if len(ws) != 2 or len(ws[0]) != 1 { say("Type one character and a colour:   g  green   or   g  #44cc66") return nil }
        let c = os_try(sprite_colour, [ws[1]])
        if not c["ok"] or c["value"] == nil { say("That is not a colour. Try  red  or  #ff8800") return nil }
        snap()
        let found = false
        for p in D["palette"] { if p[0] == ws[0] { p[1] = c["value"] found = true } }
        if not found { push(D["palette"], [ws[0], c["value"]]) sels[4] = len(D["palette"]) - 1 }
        li = 4
        say("Colour " + ws[0] + " = " + c["value"])
    } else if pkind == "newcol" {
        let c = os_try(sprite_colour, [t])
        if not c["ok"] or c["value"] == nil { say("That is not a colour. Try  red  or  #ff8800") return nil }
        snap()
        D["palette"][sels[4]][1] = c["value"]
        say("Colour changed to " + c["value"])
    } else if pkind == "anim" {
        if t == "" { return nil }
        if len(split(t, "=")) != 2 { say("Write it like   spin = all ry 0 360 @ 4") return nil }
        snap()
        if panim == "edit" and sels[5] < len(D["anims"]) { D["anims"][sels[5]] = t }
        else { push(D["anims"], t) sels[5] = len(D["anims"]) - 1 }
        li = 5
        pv_dirty = true
        rebuild()
        if pinfo != nil and pinfo["ok"] { anim_pv = anim_name_of(t) anim_t0 = os_clock() say("Animation saved - playing " + anim_pv) }
    } else if pkind == "cmd" {
        run_cmd(t)
    } else if pkind == "open" {
        if t != "" { open_path(t) }
    } else if pkind == "name" {
        if t != "" { snap() sname = t say("Named " + t) }
    }
}

# ---------------------------------------------------------------- the command line (:) ------
fn replace_doc(nd, note) {
    snap()
    D = nd
    clamp_sels()
    say(note)
}

fn run_cmd(t) {
    let ws = words(t)
    if len(ws) == 0 { return nil }
    let c = lower(ws[0])
    let rest = []
    let i = 1
    while i < len(ws) { push(rest, ws[i]) i = i + 1 }
    if c == "scale" or c == "move" or c == "snap" {
        let n = numbers(rest)
        if n == nil { say(c + " needs numbers") return nil }
        let r = os_try(model_change, [D, c, n])
        if not r["ok"] { say(r["error"]) return nil }
        replace_doc(r["value"], "Done: " + t)
    } else if c == "rotate" or c == "mirror" {
        let r = os_try(model_change, [D, c, rest])
        if not r["ok"] { say(r["error"]) return nil }
        replace_doc(r["value"], "Done: " + t)
    } else if c == "center" or c == "centre" {
        let n = []
        if len(rest) > 0 { n = [1] }
        let r = os_try(model_change, [D, "center", n])
        if not r["ok"] { say(r["error"]) return nil }
        replace_doc(r["value"], "Centred" + " (with  center fit  the model is also resized to fit)")
    } else if c == "add" or c == "new" {
        if len(rest) == 0 { say("Shapes: " + join(model_shapes(), ", ")) return nil }
        let o = {"colour": cc, "alt": cc, "part": cur_part()}
        if len(rest) > 1 { o["colour"] = rest[1] o["alt"] = rest[1] }
        if len(rest) > 2 { o["alt"] = rest[2] }
        if len(rest) > 3 { let sz = numbers([rest[3]]) if sz != nil { o["size"] = sz[0] } }
        if len(rest) > 6 {
            let p = numbers([rest[4], rest[5], rest[6]])
            if p != nil { o["x"] = p[0] o["y"] = p[1] o["z"] = p[2] }
        }
        let base = D
        if c == "new" { base = model_new(sname) }
        let r = os_try(model_add, [base, rest[0], o])
        if not r["ok"] { say(r["error"]) return nil }
        if c == "new" { snap() D = r["value"] li = 0 sels = [0, 0, 0, 0, 0, 0] say("New " + rest[0]) }
        else { replace_doc(r["value"], "Added a " + rest[0] + "   (:add " + rest[0] + " colour alt size x y z)") }
    } else if c == "name" {
        if len(rest) > 0 { snap() sname = join(rest, " ") say("Named " + sname) }
    } else if c == "by" {
        snap()
        D["by"] = join(rest, " ")
        say("Author set")
    } else if c == "about" {
        snap()
        D["about"] = join(rest, " ")
        say("Description set")
    } else if c == "colour" or c == "color" {
        ptext = join(rest, " ")
        pkind = "colour"
        prompt_done()
    } else if c == "part" {
        if len(rest) == 0 { say("part <name> [x y z]") return nil }
        ptext = rest[0]
        pkind = "part"
        prompt_done()
        if len(rest) == 4 {
            let n = numbers([rest[1], rest[2], rest[3]])
            if n != nil { D["parts"][sels[3]][1] = n }
        }
    } else if c == "anim" {
        ptext = join(rest, " ")
        pkind = "anim"
        panim = "new"
        prompt_done()
    } else if c == "help" or c == "?" {
        mode = "help"
    } else {
        say("Commands: scale move rotate mirror center snap add new name by about colour part anim   (F1 shows how)")
    }
}

# ---------------------------------------------------------------- keys ------
fn go_item(d) {
    let n = list_len(li)
    if n == 0 { return nil }
    sels[li] = max(0, min(n - 1, sels[li] + d))
}

fn cycle_mode() {
    if vmode == "solid" { vmode = "wire" } else if vmode == "wire" { vmode = "both" } else { vmode = "solid" }
    say("Drawing: " + vmode)
}

fn enter_item() {
    if li == 3 { say("Current part: " + cur_part()) }
    else if li == 4 {
        cc = D["palette"][sels[4]][0]
        say("New faces and lines use colour " + cc)
    } else if li == 5 {
        if len(D["anims"]) == 0 { return nil }
        let nm = anim_name_of(D["anims"][sels[5]])
        if anim_pv == nm { anim_pv = "" say("Animation off") }
        else { anim_pv = nm anim_t0 = os_clock() say("Playing " + nm) }
    } else if li == 0 { toggle_pick(sels[0]) }
}

fn list_key(k) {
    if li == 0 {
        if k == "x" { nudge(0, -1) return true }
        if k == "X" { nudge(0, 1) return true }
        if k == "y" { nudge(1, -1) return true }
        if k == "Y" { nudge(1, 1) return true }
        if k == "z" { nudge(2, -1) return true }
        if k == "Z" { nudge(2, 1) return true }
        if k == "e" {
            if len(D["verts"]) == 0 { return true }
            let v = D["verts"][sels[0]]
            ask("vert", "Point " + str(sels[0]) + " - type x y z:", "three numbers, e.g.  0.5 1 -1", str(v[0]) + " " + str(v[1]) + " " + str(v[2]))
            return true
        }
        if k == "a" { add_vertex(0, 0, 0) return true }
        if k == "u" {
            if len(D["verts"]) == 0 { return true }
            let v = D["verts"][sels[0]]
            add_vertex(v[0], v[1], v[2])
            return true
        }
        if k == " " { if len(D["verts"]) > 0 { toggle_pick(sels[0]) } return true }
        if k == "f" { make_face() return true }
        if k == "l" { make_line() return true }
    }
    if li == 1 and len(D["faces"]) > 0 {
        let f = D["faces"][sels[1]]
        if k == "c" { snap() f[0] = next_colour(f[0], 1) say("Face colour " + f[0]) return true }
        if k == "C" { snap() f[0] = next_colour(f[0], -1) say("Face colour " + f[0]) return true }
        if k == "r" { snap() f[1] = reverse(f[1]) say("Face turned round") return true }
        if k == "p" { snap() f[2] = cur_part() say("Face moved to the part " + f[2]) return true }
        if k == "enter" { picked = copy_list(f[1]) li = 0 sels[0] = f[1][0] say("The face's points are picked") return true }
    }
    if li == 2 and len(D["edges"]) > 0 {
        let e = D["edges"][sels[2]]
        if k == "c" { snap() e[0] = next_colour(e[0], 1) say("Line colour " + e[0]) return true }
        if k == "p" { snap() e[3] = cur_part() say("Line moved to the part " + e[3]) return true }
    }
    if li == 3 {
        if k == "n" { ask("part", "New part name:", "one word, e.g.  arm", "") return true }
        if k == "e" {
            let p = D["parts"][sels[3]]
            ask("pivot", "Pivot of " + p[0] + " - x y z:", "the point it turns around", str(p[1][0]) + " " + str(p[1][1]) + " " + str(p[1][2]))
            return true
        }
    }
    if li == 4 {
        if k == "n" { ask("colour", "New colour:", "a character and a colour:   g  green   or   g  #44cc66", "") return true }
        if k == "c" { ask("newcol", "Colour " + D["palette"][sels[4]][0] + ":", "a name (red, navy ...) or #RRGGBB", D["palette"][sels[4]][1]) return true }
    }
    if li == 5 {
        if k == "n" { panim = "new" ask("anim", "New animation line:", "name = part axis from to @ seconds [loop|once|swing]   e.g.  spin = all ry 0 360 @ 4", "") return true }
        if k == "e" and len(D["anims"]) > 0 {
            panim = "edit"
            ask("anim", "Edit the animation line:", "change it and press Enter", D["anims"][sels[5]])
            return true
        }
    }
    if k == "d" or k == "delete" { delete_item() return true }
    if k == "enter" { enter_item() return true }
    return false
}

fn on_key(k) {
    if k == "esc" {
        if len(picked) > 0 { picked = [] say("Picks cleared") return nil }
        if needs_save() { ask_leave("quit") return nil }
        return "close"
    }
    if k == "ctrl-s" { do_save() return nil }
    if k == "ctrl-z" { do_undo() return nil }
    if k == "ctrl-y" { do_redo() return nil }
    if k == "ctrl-o" { ask("open", "Open (path or @models/name.qm3):", "", "") return nil }
    if k == "f1" or k == "?" { mode = "help" return nil }
    if k == ":" { ask("cmd", "Command:", "scale 2   move 0 1 0   rotate y 45   mirror x   add sphere   new cube   colour g green   part arm   anim spin = all ry 0 360 @ 4", "") return nil }
    if k == "tab" { li = (li + 1) % 6 return nil }
    if k == "shift-tab" { li = (li + 5) % 6 return nil }
    if k == "[" or k == "pgup" { go_item(-1) return nil }
    if k == "]" or k == "pgdn" { go_item(1) return nil }
    if k == "home" { sels[li] = 0 return nil }
    if k == "end" { sels[li] = max(0, list_len(li) - 1) return nil }
    if k == "left" { spin = false ry = ry - 8 return nil }
    if k == "right" { spin = false ry = ry + 8 return nil }
    if k == "up" { rx = max(-90, rx - 8) return nil }
    if k == "down" { rx = min(90, rx + 8) return nil }
    if k == "+" or k == "=" { zoom = min(4.0, zoom * 1.15) return nil }
    if k == "-" { zoom = max(0.25, zoom / 1.15) return nil }
    if k == "0" { rx = 20 ry = 30 zoom = 1.0 spin = false say("View reset") return nil }
    if k == "m" { cycle_mode() return nil }
    if k == "r" and li != 1 {
        spin = not spin
        spin_t0 = os_clock()
        spin_base = ry
        if spin { say("Spinning") } else { say("Spin off") }
        return nil
    }
    if k == "g" { show_pts = not show_pts if show_pts { say("Points shown") } else { say("Points hidden") } return nil }
    if k == "," { stepi = max(0, stepi - 1) say("Step " + str(step())) return nil }
    if k == "." { stepi = min(len(STEPS) - 1, stepi + 1) say("Step " + str(step())) return nil }
    if k == "1" { li = 0 return nil }
    if k == "2" { li = 1 return nil }
    if k == "3" { li = 2 return nil }
    if k == "4" { li = 3 return nil }
    if k == "5" { li = 4 return nil }
    if k == "6" { li = 5 return nil }
    if k == "t" { ask("name", "Model name:", "", sname) return nil }
    if k == "v" {
        if file == "" or dirty { say("Save the model first (Ctrl+S), then V opens it in the Model Viewer") return nil }
        os_launch("/system/apps/modelviewer.q", [file])
        return nil
    }
    if list_key(k) { return nil }
    return nil
}

# ---------------------------------------------------------------- the Save box and the leave box (same as the File Editor) ------
fn ask_leave(after) {
    lv = {"sel": 0, "after": after}
    mode = "leave"
}

fn needs_save() {
    if dirty { return true }
    return file == "" and D != nil and len(D["verts"]) > 0
}

fn can_close() {
    if needs_save() and mode != "leave" { ask_leave("quit") return false }
    if mode == "leave" { return false }
    return true
}

fn leave_choose(i) {
    let after = lv["after"]
    lv = nil
    mode = "edit"
    if i == 0 {
        if file == "" { open_save_box(after) return nil }
        if save_to(file) { return "close" }
        return nil
    }
    if i == 1 { dirty = false return "close" }
    say("Cancelled")
    return nil
}

fn leave_key(k) {
    let key = lower(k)
    if key == "left" or key == "shift-tab" { lv["sel"] = (lv["sel"] + 2) % 3 }
    else if key == "right" or key == "tab" { lv["sel"] = (lv["sel"] + 1) % 3 }
    else if key == "enter" { return leave_choose(lv["sel"]) }
    else if key == "esc" or key == "c" { return leave_choose(2) }
    else if key == "s" or key == "y" { return leave_choose(0) }
    else if key == "d" or key == "n" { return leave_choose(1) }
    return nil
}

# ---------------------------------------------------------------- Save box (same as the File Editor's) ------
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

fn open_save_box(after) {
    let folder = my_dir()
    let name = sname + ".qm3"
    if not fs_isdir(folder) { folder = "/home/" + os_user() }
    if not fs_isdir(folder) { folder = "/" }
    sd = {"title": "Name your file", "field": 1, "folder": folder, "name": name, "err": "", "confirm": false, "after": after}
    mode = "saveas"
}

fn final_name() {
    let n = str_trim(sd["name"])
    if n == "" { return "" }
    if not str_ends(lower(n), ".qm3") { n = n + ".qm3" }
    return n
}

fn final_path() {
    let f = fs_abs("/", str_trim(sd["folder"]))
    if f == "/" { return "/" + final_name() }
    return f + "/" + final_name()
}

fn save_box_commit() {
    if final_name() == "" { sd["err"] = "Type a file name first." return nil }
    let folder = fs_abs("/", str_trim(sd["folder"]))
    if not fs_isdir(folder) { sd["err"] = "That folder does not exist." return nil }
    let p = final_path()
    if fs_isdir(p) { sd["err"] = "That name is a folder." return nil }
    if fs_exists(p) and p != file and not sd["confirm"] { sd["confirm"] = true return nil }
    if not save_to(p) { sd["err"] = "Cannot save: " + msg sd["confirm"] = false snd_event("error") return nil }
    let after = sd["after"]
    sd = nil
    mode = "edit"
    if after == "quit" { return "close" }
    return nil
}

fn save_box_key(k) {
    if sd["confirm"] {
        if lower(k) == "y" or k == "enter" { return save_box_commit() }
        sd["confirm"] = false
        return nil
    }
    sd["err"] = ""
    if k == "esc" { sd = nil mode = "edit" say("Cancelled") return nil }
    if k == "enter" { return save_box_commit() }
    if k == "tab" or k == "down" { sd["field"] = (sd["field"] + 1) % 3 return nil }
    if k == "up" or k == "shift-tab" { sd["field"] = (sd["field"] + 2) % 3 return nil }
    let f = sd["field"]
    if f == 2 { return nil }
    let key = "folder"
    if f == 1 { key = "name" }
    let v = sd[key]
    if k == "backspace" { if len(v) > 0 { v = slice(v, 0, len(v) - 1) } }
    else if k == "ctrl-v" { v = v + str_trim(split(os_clip_get(), "\n")[0]) }
    else if k == "ctrl-u" { v = "" }
    else if len(k) == 1 and ord(k) >= 32 and len(v) < 120 { v = v + k }
    sd[key] = v
    return nil
}

# ---------------------------------------------------------------- life cycle ------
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
    win_text(x + 3, y + 9, "<  .qm3  >", tf, tb)
    let fname = final_name()
    if fname == "" { fname = "(no name yet)" }
    win_text(x + 2, y + 11, slice("Saves as: " + final_path_text(fname), 0, iw), t["dim"], t["bg"])
    if sd["confirm"] {
        win_text(x + 2, y + 12, slice("That file exists. Replace it? (Y/N)", 0, iw), t["warn"], t["bg"])
    } else if sd["err"] != "" {
        win_text(x + 2, y + 12, slice(sd["err"], 0, iw), t["err"], t["bg"])
    } else {
        win_text(x + 2, y + 12, slice("Tab / Up / Down = field   Enter = save   Esc = cancel", 0, iw), t["dim"], t["bg"])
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
    let nm = "this model"
    if file != "" { nm = leaf_of(file) }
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



# ---------------------------------------------------------------- program ------
fn init(args) {
    new_doc("cube")
    undo_s = []
    redo_s = []
    dirty = false
    if len(args) > 0 { open_path(args[0]) }
    else { say("New model.   F1 = help,   : opens the command line,   Tab changes the list,   Ctrl+S saves") }
    win_title("Model Editor")
}

fn tick() {
    if (spin and not dragging) or anim_pv != "" { os_busy(true) } else { os_busy(false) }
}

fn list_row_at(y) { return tops[li] + y - 3 }

fn near_vertex(x, y) {
    let best = -1
    let bd = 9999
    let bz = 999999
    let i = 0
    for p in proj {
        let cx = px0 + p[0]
        let cy = py0 + p[1]
        let dx = cx - x - 0.5
        let dy = (cy - y - 0.5) * 2
        let d = dx * dx + dy * dy
        if d < 5 and (d < bd - 0.01 or (d < bd + 0.01 and p[2] < bz)) { best = i bd = d bz = p[2] }
        i = i + 1
    }
    return best
}

fn tab_at(x) {
    let cx = 1
    let i = 0
    for n in LISTS {
        let wd = len(n) + 2
        if x >= cx and x < cx + wd { return i }
        cx = cx + wd + 1
        i = i + 1
    }
    return -1
}

fn on_click(x, y) {
    if x < LP {
        if y == 1 {
            let tb = tab_at(x)
            if tb >= 0 { li = tb }
            return nil
        }
        let i = list_row_at(y)
        if y >= 3 and i >= 0 and i < list_len(li) {
            if i == sels[li] { enter_item() } else { sels[li] = i }
        }
        return nil
    }
    let v = near_vertex(x, y)
    if v >= 0 {
        li = 0
        if sels[0] == v { toggle_pick(v) } else { sels[0] = v }
        return nil
    }
    dragging = true
    spin = false
    dx0 = x
    dy0 = y
    drx = rx
    dry = ry
}

fn event(ev) {
    let t = ev["type"]
    if t == "key" {
        let k = ev["key"]
        if mode == "prompt" { prompt_key(k) return nil }
        if mode == "saveas" { return save_box_key(k) }
        if mode == "leave" { return leave_key(k) }
        if mode == "help" { mode = "edit" return nil }
        return on_key(k)
    }
    if mode != "edit" { return nil }
    if t == "wheel" {
        if has(ev, "x") and ev["x"] < LP { go_item(ev["delta"]) } else {
            if ev["delta"] < 0 { zoom = min(4.0, zoom * 1.15) } else { zoom = max(0.25, zoom / 1.15) }
        }
        return nil
    }
    if t == "click" { return on_click(ev["x"], ev["y"]) }
    if t == "drag" and dragging {
        ry = dry + (ev["x"] - dx0) * 4
        rx = max(-90, min(90, drx + (ev["y"] - dy0) * 8))
        return nil
    }
    if t == "release" { dragging = false }
    return nil
}

# ---------------------------------------------------------------- drawing ------
fn fmt_n(x) { return str(r4(x)) }

fn item_text(n, i) {
    if n == 0 {
        let v = D["verts"][i]
        let mk0 = " "
        let k0 = 0
        for p in picked { if p == i { mk0 = str(k0 + 1) } k0 = k0 + 1 }
        return str_pad(str(i), 4) + str_pad(fmt_n(v[0]), 8) + str_pad(fmt_n(v[1]), 8) + fmt_n(v[2]) + "  " + mk0
    }
    if n == 1 {
        let f = D["faces"][i]
        return str_pad(str(i), 4) + f[0] + "  " + join(f[1], " ") + "   " + f[2]
    }
    if n == 2 {
        let e = D["edges"][i]
        return str_pad(str(i), 4) + e[0] + "  " + str(e[1]) + " - " + str(e[2]) + "   " + e[3]
    }
    if n == 3 {
        let p = D["parts"][i]
        let mk3 = " "
        if i == sels[3] { mk3 = ">" }
        return mk3 + " " + str_pad(p[0], 12) + "pivot " + fmt_n(p[1][0]) + " " + fmt_n(p[1][1]) + " " + fmt_n(p[1][2])
    }
    if n == 4 {
        let c = D["palette"][i]
        let mk4 = " "
        if c[0] == cc { mk4 = ">" }
        return mk4 + "     " + c[0] + "  " + c[1]
    }
    let mk5 = " "
    if anim_pv != "" and anim_name_of(D["anims"][i]) == anim_pv { mk5 = ">" }
    return mk5 + " " + D["anims"][i]
}

fn draw_left(t, w, h) {
    # tabs
    let x = 1
    let i = 0
    for n in LISTS {
        let label = " " + n + " "
        if i == li { win_text(x, 1, label, t["selfg"], t["sel"]) } else { win_text(x, 1, label, t["dim"], t["panel"]) }
        x = x + len(label) + 1
        i = i + 1
    }
    let heads = ["  #   x       y       z", "  #   colour  points   part", "  #   colour  from - to   part", "     part        pivot", "     char  colour", "  animation lines   (name = part axis from to @ seconds)"]
    win_text(1, 2, slice(heads[li], 0, LP - 2), t["dim"], t["panel"])
    let rows = h - 10
    let n = list_len(li)
    if sels[li] < tops[li] { tops[li] = sels[li] }
    if sels[li] >= tops[li] + rows { tops[li] = sels[li] - rows + 1 }
    let k = tops[li]
    let y = 3
    while k < n and y < 3 + rows {
        let line = item_text(li, k)
        if k == sels[li] { win_text(0, y, str_pad(" " + slice(line, 0, LP - 2), LP), t["selfg"], t["sel"]) }
        else { win_text(0, y, " " + slice(line, 0, LP - 2), t["fg"], t["panel"]) }
        if li == 4 {
            win_rect(2, y, 3, 1, D["palette"][k][1])
        }
        k = k + 1
        y = y + 1
    }
    if n == 0 { win_text(2, 3, "(none yet)", t["dim"], t["panel"]) }
    # info under the list
    let by = h - 7
    win_text(1, by, "Colour " + cc + "   step " + str(step()) + "   picked " + str(len(picked)), t["ok"], t["panel"])
    win_text(1, by + 1, "Part " + cur_part() + "   " + str(len(D["verts"])) + " pts " + str(len(D["faces"])) + " faces " + str(len(D["edges"])) + " lines", t["dim"], t["panel"])
    let hints = [
        "x/X y/Y z/Z move  E exact  A add  U copy",
        "C colour  R turn round  P to part  D delete",
        "C colour  P to part  D delete",
        "N new  E pivot  D delete  Enter = current",
        "N new  C change  D delete  Enter = use",
        "N new  E edit  D delete  Enter plays"
    ]
    win_text(1, by + 2, slice(hints[li], 0, LP - 2), t["dim"], t["panel"])
    if li == 0 { win_text(1, by + 3, "Space pick  F face  L line  D delete", t["dim"], t["panel"]) }
}

fn draw_preview(t, w, h) {
    px0 = LP + 1
    py0 = 1
    pw = w - px0 - 1
    ph = h - 3
    if pv_dirty { rebuild() }
    if mid == 0 { win_text(px0 + 1, 2, "No preview yet.", t["dim"], t["panel"]) return nil }
    let ay = ry
    if spin and not dragging { ay = spin_base + floor((os_clock() - spin_t0) * 50) ry = ay }
    let opts = {"rx": rx, "ry": ay, "rz": 0, "scale": zoom, "mode": vmode, "bg": t["panel"], "points": true}
    if anim_pv != "" { opts["anim"] = anim_pv opts["time"] = floor((os_clock() - anim_t0) * 1000) }
    proj = model_draw(mid, px0, py0, pw, ph, opts)
    # point marks
    let i = 0
    for p in proj {
        let cx = px0 + floor(p[0])
        let cy = py0 + floor(p[1])
        if cx >= px0 and cx < px0 + pw and cy >= py0 and cy < py0 + ph {
            let order = -1
            let k = 0
            for q in picked { if q == i { order = k } k = k + 1 }
            if order >= 0 { win_text(cx, cy, str(order + 1), t["selfg"], t["accent"]) }
            else if li == 0 and i == sels[0] { win_text(cx, cy, "◆", t["warn"], t["panel"]) }
            else if show_pts and len(proj) <= 150 { win_text(cx, cy, "·", t["dim"], t["panel"]) }
        }
        i = i + 1
    }
    # the chosen face / line, drawn as its points
    if li == 1 and len(D["faces"]) > 0 {
        for vi in D["faces"][sels[1]][1] {
            if vi < len(proj) {
                let cx = px0 + floor(proj[vi][0])
                let cy = py0 + floor(proj[vi][1])
                if cx >= px0 and cx < px0 + pw and cy >= py0 and cy < py0 + ph { win_text(cx, cy, "◇", t["warn"], t["panel"]) }
            }
        }
    }
}

fn file_note() {
    let s = ""
    if file != "" { s = "   " + file }
    if dirty { s = s + "   [changed]" }
    return s
}

fn draw_notice(t, w, h, name, note) {
    # the name, a line ( | ), then the notice in a small highlighted box
    win_rect(0, h - 1, w, 1, t["panel"])
    let nm = " " + name
    if len(nm) > floor(w / 2) { nm = slice(nm, 0, floor(w / 2) - 1) + "~" }
    win_text(0, h - 1, nm, t["fg"], t["panel"])
    if note != "" {
        let nx = len(nm)
        win_text(nx, h - 1, " | ", t["dim"], t["panel"])
        nx = nx + 3
        if nx < w { win_text(nx, h - 1, slice(" " + note + " ", 0, w - nx), t["selfg"], t["sel"]) }
    }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    win_rect(0, 0, w, h, t["panel"])
    win_text(0, 0, str_pad(" Model Editor  -  " + sname + file_note(), w), t["selfg"], t["sel"])
    clamp_sels()
    draw_left(t, w, h)
    draw_preview(t, w, h)
    win_text(0, h - 2, slice(" Tab list  [ ] item  arrows turn  M mode  R spin  G points  : command  Ctrl+S save  F1 help", 0, w), t["dim"], t["panel"])
    let nm = sname
    if file != "" { nm = leaf_of(file) }
    if dirty { nm = nm + "*" }
    draw_notice(t, w, h, nm, msg)
    if mode == "prompt" { draw_prompt(t, sz) }
    else if mode == "saveas" { draw_save_box(t, w, h) }
    else if mode == "leave" { draw_leave(t, w, h) }
    else if mode == "help" { draw_help(t, sz) }
}

fn draw_prompt(t, sz) {
    let w = sz[0]
    let bw = min(w - 4, 100)
    let iw = bw - 4
    # the hint, in lines that fit the box (at most 3)
    let hl = []
    let rest = phint
    while len(rest) > 0 and len(hl) < 3 {
        push(hl, slice(rest, 0, iw))
        rest = slice(rest, iw, len(rest))
    }
    let bh = 7 + len(hl)
    let x = floor((w - bw) / 2)
    let y = max(0, floor((sz[1] - bh) / 2))
    frame(t, x, y, bw, bh, plabel)
    draw_field(t, x + 2, y + 2, iw, ptext, true)
    let hy = y + 4
    for l in hl { win_text(x + 2, hy, l, t["dim"], t["bg"]) hy = hy + 1 }
    win_text(x + 2, y + bh - 2, "Enter = OK   Esc = cancel", t["dim"], t["bg"])
}

fn draw_help(t, sz) {
    let w = sz[0]
    let lines = [
        "MODEL EDITOR",
        "",
        "A model is POINTS (x y z, y is up), FACES (flat polygons made of points, with a colour) and LINES. Parts move on their own.",
        "Tab / 1-6 change the list (Points Faces Lines Parts Colours Anims)    [ ]  or PgUp PgDn choose an item    the mouse works too",
        "Arrows turn the model  (or drag)    + - zoom    0 reset the view    M solid / wire / both    R spin    G show points",
        "",
        "POINTS   x X  y Y  z Z move the point down / up by the step    , .  smaller / bigger step    E type exact numbers",
        "         A new point    U copy of this point    D delete    Click a point in the picture to choose it",
        "BUILDING Space (or click a chosen point again) picks points in order,  F makes a face from them,  L a line.   Esc clears the picks",
        "FACES    C next colour    R turn the face round (if it looks dark or wrong)    P move to the current part    D delete",
        "COLOURS  N add   C change   Enter = draw new faces with this colour       PARTS  N new   E pivot   Enter = current part",
        "ANIMS    N new   E edit   Enter plays        e.g.   spin = all ry 0 360 @ 4        wave = arm rz -30 30 @ 1 swing",
        "",
        ":  opens the command line:  scale 2   scale 1 2 1   move 0 1 0   rotate y 45   mirror x   center   snap 0.25",
        "                            add sphere [colour alt size x y z]   new cube   colour g green   part arm   anim ...   name ...",
        "Shapes: cube pyramid prism cylinder cone sphere plane diamond torus",
        "Ctrl+Z undo   Ctrl+Y redo   Ctrl+S save   Ctrl+O open   T name   V open in the viewer   Esc quit",
        "",
        "Press any key."
    ]
    let bw = min(w - 2, 126)
    win_rect(1, 1, bw, len(lines) + 2, t["bg"])
    let y = 2
    for l in lines { win_text(2, y, slice(l, 0, bw - 2), t["fg"], t["bg"]) y = y + 1 }
}
