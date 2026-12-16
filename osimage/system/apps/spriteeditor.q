# name: Sprite Editor
# icon: S
# group: CREATE
# version: 1.0
# size: 100x33
# mouse: drag
# desc: Draw sprites (.qsp): palette, frames, animation preview

let LP = 24                    # width of the left panel
let sw = 16
let sh = 16
let pal = [["r", "#FF5555"], ["g", "#55FF55"], ["b", "#5555FF"], ["y", "#FFFF55"], ["w", "#FFFFFF"], ["k", "#202020"]]
let frames = []                # [name, rows, shapes]   rows = list of strings, shapes = list of shape lines
let anims = []                 # "walk = a b c @ 6"
let fi = 0                     # current frame
let ci = 0                     # current colour (index in pal); -1 = rubber (see-through)
let tool = "pencil"            # pencil | erase | fill | pick | line | rect | circle
let mirror = false
let onion = true
let cx = 0
let cy = 0
let ox = 0
let oy = 0
let zx = 2
let sname = "sprite"
let file = ""
let dirty = false
let msg = ""
let mode = "edit"              # edit | prompt | saveas | leave | help
let sd = nil                   # the Save box: {"title","field","folder","name","err","confirm","after"}
let lv = nil                   # the "save before leaving?" box: {"sel","after"}
let plabel = ""
let phint = ""
let ptext = ""
let pkind = ""
let undo_s = []
let redo_s = []
let pv_id = 0
let pv_dirty = true
let pv_anim = ""
let pv_t0 = 0
let drawing = false
let last_key = ""
let anchor = nil              # the first point of a line / rectangle / circle being drawn
let filled = false
let comp = {}                 # frame name -> the rows as they look with the shapes drawn on top

fn say(s) { msg = s }

fn blank_rows(w, h) {
    let rows = []
    let r = str_rep(".", w)
    for i in range(0, h) { push(rows, r) }
    return rows
}

fn cur_rows() { return frames[fi][1] }

fn copy_rows(rows) {
    let c = []
    for r in rows { push(c, r) }
    return c
}

fn all_blank(rows) {
    for r in rows { if r != str_rep(".", len(r)) { return false } }
    return true
}

# the rows as they look: pixels plus shapes (worked out by the kernel when anything changed)
fn shown_rows() {
    let n = frames[fi][0]
    if has(comp, n) { return comp[n] }
    return frames[fi][1]
}

fn set_px(rows, x, y, ch) {
    if x < 0 or y < 0 or x >= sw or y >= sh { return nil }
    let r = rows[y]
    rows[y] = slice(r, 0, x) + ch + slice(r, x + 1)
}

fn px(rows, x, y) { return slice(rows[y], x, x + 1) }

fn cur_char() {
    if ci < 0 or ci >= len(pal) { return "." }
    return pal[ci][0]
}

fn colour_of(ch) {
    if ch == "." { return nil }
    for p in pal { if p[0] == ch { return p[1] } }
    return nil
}

# ---------------------------------------------------------------- file ------
fn load_text(text) {
    let info = sprite_text(text)
    if not info["ok"] { say(info["error"]) return false }
    sw = info["w"]
    sh = info["h"]
    sname = info["name"]
    pal = []
    for k in keys(info["palette"]) {
        if k != "." {
            let c = info["palette"][k]
            if c == nil { c = "#000000" }
            push(pal, [k, c])
        }
    }
    frames = []
    for n in info["frames"] { push(frames, [n, copy_rows(info["base"][n]), copy_rows(info["shapes"][n])]) }
    anims = []
    for an in keys(info["anims"]) {
        let a = info["anims"][an]
        let line = an + " = " + join(a["frames"], " ") + " @ " + str(a["fps"])
        if a["once"] { line = line + " once" }
        push(anims, line)
    }
    fi = 0
    ci = 0
    sprite_free(info["id"])
    return true
}

fn make_text() {
    let L = ["qsp: 1", "name: " + sname, "size: " + str(sw) + "x" + str(sh)]
    let pl = []
    for p in pal { push(pl, p[0] + "=" + p[1]) }
    if len(pl) > 0 { push(L, "palette: " + join(pl, " ")) }
    for f in frames {
        if len(f[2]) > 0 and all_blank(f[1]) { push(L, "frame: " + f[0] + " vector") }
        else {
            push(L, "frame: " + f[0])
            for r in f[1] { push(L, r) }
        }
        for sl in f[2] { push(L, sl) }
    }
    for a in anims { push(L, "anim: " + a) }
    return join(L, "\n") + "\n"
}

fn save_to(p) {
    let r = os_try(fs_write, [p, make_text()])
    if not r["ok"] { say(r["error"]) return false }
    file = p
    dirty = false
    say("Saved " + p)
    return true
}

fn my_dir() { return "/home/" + os_user() + "/sprites" }

fn do_save() {
    if file == "" { open_save_box("") return nil }
    save_to(file)
}

fn open_path(p) {
    let r = nil
    if str_starts(p, "@sprites/") { r = os_try(sprite_lib_read, [slice(p, 9)]) }
    else { r = os_try(fs_read, [p]) }
    if not r["ok"] { say(r["error"]) return nil }
    if load_text(r["value"]) {
        if str_starts(p, "@sprites/") { file = "" sname = sname + "_copy" } else { file = p }
        dirty = false
        undo_s = []
        redo_s = []
        pv_dirty = true
        say("Opened " + p)
    }
}

# ---------------------------------------------------------------- undo ------
fn state_now() {
    let s = []
    for f in frames { push(s, [f[0], copy_rows(f[1]), copy_rows(f[2])]) }
    let p2 = []
    for p in pal { push(p2, [p[0], p[1]]) }
    return [s, fi, p2, sw, sh]
}

fn snap() {
    push(undo_s, state_now())
    if len(undo_s) > 60 { undo_s = slice(undo_s, 1) }
    redo_s = []
    dirty = true
    pv_dirty = true
}

fn restore(st) {
    frames = []
    for f in st[0] { push(frames, [f[0], copy_rows(f[1]), copy_rows(f[2])]) }
    pal = []
    for p in st[2] { push(pal, [p[0], p[1]]) }
    sw = st[3]
    sh = st[4]
    fi = min(st[1], len(frames) - 1)
    ci = min(ci, len(pal) - 1)
    cx = min(cx, sw - 1)
    cy = min(cy, sh - 1)
    pv_dirty = true
    dirty = true
}

fn do_undo() {
    if len(undo_s) == 0 { say("Nothing to undo") return nil }
    push(redo_s, state_now())
    restore(pop(undo_s))
    say("Undone")
}

fn do_redo() {
    if len(redo_s) == 0 { say("Nothing to redo") return nil }
    push(undo_s, state_now())
    restore(pop(redo_s))
    say("Redone")
}

# ---------------------------------------------------------------- painting ------
fn paint_at(x, y, ch) {
    pv_dirty = true
    set_px(cur_rows(), x, y, ch)
    if mirror { set_px(cur_rows(), sw - 1 - x, y, ch) }
}

fn flood(x, y, ch) {
    pv_dirty = true
    let rows = cur_rows()
    let target = px(rows, x, y)
    if target == ch { return nil }
    let stack = [[x, y]]
    let n = 0
    while len(stack) > 0 and n < 20000 {
        let p = pop(stack)
        n = n + 1
        if p[0] >= 0 and p[1] >= 0 and p[0] < sw and p[1] < sh {
            if px(rows, p[0], p[1]) == target {
                set_px(rows, p[0], p[1], ch)
                push(stack, [p[0] + 1, p[1]])
                push(stack, [p[0] - 1, p[1]])
                push(stack, [p[0], p[1] + 1])
                push(stack, [p[0], p[1] - 1])
            }
        }
    }
}

fn apply_tool(x, y, fresh) {
    if x < 0 or y < 0 or x >= sw or y >= sh { return nil }
    if is_shape_tool() { shape_point(x, y, fresh) return nil }
    if tool == "pick" {
        let ch = px(shown_rows(), x, y)
        if ch == "." { ci = -1 say("Picked: see-through") return nil }
        let i = 0
        for p in pal { if p[0] == ch { ci = i } i = i + 1 }
        tool = "pencil"
        say("Picked colour " + ch)
        return nil
    }
    if fresh { snap() }
    if tool == "pencil" { paint_at(x, y, cur_char()) }
    else if tool == "erase" { paint_at(x, y, ".") }
    else if tool == "fill" { flood(x, y, cur_char()) }
}

# ---------------------------------------------------------------- shapes ------
fn shape_text(a, b) {
    let ch = cur_char()
    if tool == "line" { return "line " + ch + " " + str(a[0]) + "," + str(a[1]) + " " + str(b[0]) + "," + str(b[1]) }
    if tool == "rect" {
        let kw = "rect"
        if filled { kw = "box" }
        return kw + " " + ch + " " + str(a[0]) + "," + str(a[1]) + " " + str(b[0]) + "," + str(b[1])
    }
    let dx = b[0] - a[0]
    let dy = b[1] - a[1]
    let r = floor(sqrt(dx * dx + dy * dy) + 0.5)
    let kw2 = "circle"
    if filled { kw2 = "disc" }
    return kw2 + " " + ch + " " + str(a[0]) + "," + str(a[1]) + " " + str(r)
}

fn is_shape_tool() { return tool == "line" or tool == "rect" or tool == "circle" }

fn shape_point(x, y, fresh) {
    if anchor == nil {
        anchor = [x, y]
        say("Start " + str(x) + "," + str(y) + " - move, then Space for the end point (Esc cancels)")
        return nil
    }
    snap()
    push(frames[fi][2], shape_text(anchor, [x, y]))
    anchor = nil
    say("Shape added (Q removes the last one, K turns the shapes into pixels)")
}

fn undo_shape() {
    if len(frames[fi][2]) == 0 { say("No shapes on this frame") return nil }
    snap()
    frames[fi][2] = slice(frames[fi][2], 0, len(frames[fi][2]) - 1)
    say("Last shape removed")
}

fn bake() {
    if len(frames[fi][2]) == 0 { say("No shapes on this frame") return nil }
    snap()
    refresh_comp()
    frames[fi][1] = copy_rows(shown_rows())
    frames[fi][2] = []
    refresh_comp()
    say("Shapes turned into pixels")
}

fn refresh_comp() {
    if not pv_dirty and pv_id > 0 { return nil }
    if pv_id > 0 { sprite_free(pv_id) pv_id = 0 }
    let info = sprite_text(make_text())
    comp = {}
    if info["ok"] {
        pv_id = info["id"]
        comp = info["rows"]
    }
    pv_dirty = false
}

# ---------------------------------------------------------------- geometry ------
fn canvas_x() { return LP + 2 }
fn canvas_y() { return 2 }

fn view_fit(sz) {
    let vw = floor((sz[0] - canvas_x() - 1) / zx)
    let vh = sz[1] - canvas_y() - 2
    return [max(4, vw), max(4, vh)]
}

fn follow(sz) {
    let f = view_fit(sz)
    if cx < ox { ox = cx }
    if cx >= ox + f[0] { ox = cx - f[0] + 1 }
    if cy < oy { oy = cy }
    if cy >= oy + f[1] { oy = cy - f[1] + 1 }
    ox = max(0, ox)
    oy = max(0, oy)
}

fn to_px(x, y) {
    return [floor((x - canvas_x()) / zx) + ox, y - canvas_y() + oy]
}

# ---------------------------------------------------------------- prompts ------
fn ask(kind, label, hint, start) {
    pkind = kind
    plabel = label
    phint = hint
    ptext = start
    mode = "prompt"
}

fn next_char() {
    let want = "rgbykwopnmcdtqhjuvxzlfae123456789"
    for i in range(0, len(want)) {
        let ch = slice(want, i, i + 1)
        let used = false
        for p in pal { if p[0] == ch { used = true } }
        if not used { return ch }
    }
    return nil
}

fn prompt_done() {
    let t = str_trim(ptext)
    mode = "edit"
    if pkind == "save" {
        if t == "" { return nil }
        if not str_ends(lower(t), ".qsp") { t = t + ".qsp" }
        let d = split(t, "/")
        if len(d) > 2 { os_try(fs_mkdir, [slice(t, 0, len(t) - len(d[len(d) - 1]) - 1)]) }
        save_to(t)
    } else if pkind == "colour" {
        let r = os_try(sprite_colour, [t])
        if not r["ok"] or r["value"] == nil { say("That is not a colour. Try  red  or  #ff8800") return nil }
        let ch = next_char()
        if ch == nil { say("The palette is full") return nil }
        snap()
        push(pal, [ch, r["value"]])
        ci = len(pal) - 1
        say("Added colour '" + ch + "'  " + r["value"])
    } else if pkind == "name" {
        if t != "" { sname = t dirty = true say("Named " + t) }
    } else if pkind == "anim" {
        if t == "" { return nil }
        if not str_contains_eq(t) { say("Write it like   walk = a b c @ 6") return nil }
        let nm = str_trim(split(t, "=")[0])
        let body = split(split(t, "=")[1], "@")[0]
        for fnm in split(str_trim(body), " ") {
            if fnm != "" and not has_frame(fnm) { say("There is no frame called '" + fnm + "'") return nil }
        }
        let out_a = []
        for a in anims { if str_trim(split(a, "=")[0]) != nm { push(out_a, a) } }
        push(out_a, t)
        anims = out_a
        pv_anim = nm
        dirty = true
        pv_dirty = true
        say("Animation '" + nm + "' set")
    } else if pkind == "open" {
        if t != "" { open_path(t) }
    } else if pkind == "fname" {
        if t != "" and not has_frame(t) { frames[fi][0] = t dirty = true pv_dirty = true say("Frame renamed") }
    } else if pkind == "size" {
        let parts = split(lower(t), "x")
        if len(parts) != 2 { say("Write it like  16x16") return nil }
        resize(num(str_trim(parts[0])), num(str_trim(parts[1])))
    }
}

fn str_contains_eq(t) { return len(split(t, "=")) == 2 }

fn has_frame(n) {
    for f in frames { if f[0] == n { return true } }
    return false
}

fn resize(w, h) {
    if w < 1 or h < 1 or w > 64 or h > 64 { say("Sizes are 1x1 to 64x64") return nil }
    snap()
    for f in frames {
        let rows = []
        for y in range(0, h) {
            let r = "."
            if y < sh { r = f[1][y] } else { r = "" }
            if len(r) < w { r = r + str_rep(".", w - len(r)) }
            if len(r) > w { r = slice(r, 0, w) }
            push(rows, r)
        }
        f[1] = rows
    }
    sw = w
    sh = h
    cx = min(cx, w - 1)
    cy = min(cy, h - 1)
    say("Canvas is now " + str(w) + "x" + str(h))
}

fn prompt_key(k) {
    if k == "esc" { mode = "edit" return nil }
    if k == "enter" { prompt_done() return nil }
    if k == "backspace" { if len(ptext) > 0 { ptext = slice(ptext, 0, len(ptext) - 1) } return nil }
    if len(k) == 1 { ptext = ptext + k }
}

# ---------------------------------------------------------------- frames ------
fn new_frame(copy) {
    snap()
    let n = 1
    while has_frame("f" + str(n)) { n = n + 1 }
    let rows = blank_rows(sw, sh)
    let shp = []
    if copy { rows = copy_rows(cur_rows()) shp = copy_rows(frames[fi][2]) }
    let nf = []
    let i = 0
    for f in frames {
        push(nf, f)
        if i == fi { push(nf, ["f" + str(n), rows, shp]) }
        i = i + 1
    }
    frames = nf
    fi = fi + 1
    say("New frame f" + str(n))
}

fn del_frame() {
    if len(frames) < 2 { say("A sprite needs at least one frame") return nil }
    snap()
    let nf = []
    let i = 0
    for f in frames { if i != fi { push(nf, f) } i = i + 1 }
    frames = nf
    if fi >= len(frames) { fi = len(frames) - 1 }
    say("Frame deleted")
}

fn go_frame(d) {
    fi = (fi + d + len(frames)) % len(frames)
    pv_dirty = true
}

fn shift_all(dx, dy) {
    if len(frames[fi][2]) > 0 { bake() }
    snap()
    let rows = cur_rows()
    let out_r = []
    for y in range(0, sh) {
        let r = ""
        for x in range(0, sw) {
            let sx = (x - dx + sw) % sw
            let sy = (y - dy + sh) % sh
            r = r + px(rows, sx, sy)
        }
        push(out_r, r)
    }
    frames[fi][1] = out_r
}

fn flip_frame() {
    if len(frames[fi][2]) > 0 { bake() }
    snap()
    let out_r = []
    for r in cur_rows() {
        let n = ""
        for i in range(0, sw) { n = n + slice(r, sw - 1 - i, sw - i) }
        push(out_r, n)
    }
    frames[fi][1] = out_r
    say("Flipped")
}

# ---------------------------------------------------------------- keys ------
fn ask_leave(after) {
    lv = {"sel": 0, "after": after}
    mode = "leave"
}

fn can_close() {
    if dirty and mode != "leave" { ask_leave("quit") return false }
    if mode == "leave" { return false }
    return true
}

fn move_c(dx, dy, sz) {
    cx = max(0, min(sw - 1, cx + dx))
    cy = max(0, min(sh - 1, cy + dy))
    follow(sz)
    if drawing_key and (tool == "pencil" or tool == "erase") { apply_tool(cx, cy, false) }
}

let drawing_key = false

fn on_key(k, sz) {
    if k == "esc" {
        if anchor != nil { anchor = nil say("Cancelled") return nil }
        if not can_close() { return nil }
        return "close"
    }
    if k == "left" { move_c(-1, 0, sz) return nil }
    if k == "right" { move_c(1, 0, sz) return nil }
    if k == "up" { move_c(0, -1, sz) return nil }
    if k == "down" { move_c(0, 1, sz) return nil }
    if k == " " or k == "enter" { apply_tool(cx, cy, true) return nil }
    if k == "ctrl-s" { do_save() return nil }
    if k == "ctrl-z" { do_undo() return nil }
    if k == "ctrl-y" { do_redo() return nil }
    if k == "f1" or k == "?" { mode = "help" return nil }
    if k == "p" { anchor = nil tool = "pencil" say("Pencil") return nil }
    if k == "e" { anchor = nil tool = "erase" say("Eraser") return nil }
    if k == "f" { anchor = nil tool = "fill" say("Fill") return nil }
    if k == "l" { tool = "line" anchor = nil say("Line: Space on the start, then on the end") return nil }
    if k == "b" { tool = "rect" anchor = nil say("Rectangle: Space on one corner, then the opposite corner") return nil }
    if k == "j" { tool = "circle" anchor = nil say("Circle: Space on the centre, then on the edge") return nil }
    if k == "g" {
        if filled { filled = false say("Shapes: outline") } else { filled = true say("Shapes: filled") }
        return nil
    }
    if k == "q" { undo_shape() return nil }
    if k == "k" { bake() return nil }
    if k == "i" { tool = "pick" say("Picker: press Space on a pixel") return nil }
    if k == "m" {
        if mirror { mirror = false say("Mirror off") } else { mirror = true say("Mirror ON") }
        return nil
    }
    if k == "o" {
        if onion { onion = false } else { onion = true }
        return nil
    }
    if k == "z" { if zx == 2 { zx = 1 } else { zx = 2 } follow(sz) return nil }
    if k == "x" { ci = -1 tool = "erase" say("See-through colour") return nil }
    if k == "[" { ci = max(-1, ci - 1) tool = "pencil" return nil }
    if k == "]" { ci = min(len(pal) - 1, ci + 1) tool = "pencil" return nil }
    if len(k) == 1 and k >= "1" and k <= "9" {
        let n = num(k) - 1
        if n < len(pal) { ci = n tool = "pencil" }
        return nil
    }
    if k == "c" { ask("colour", "New colour:", "a name (red, navy ...) or #RRGGBB", "") return nil }
    if k == "," or k == "pgup" { go_frame(-1) return nil }
    if k == "." or k == "pgdn" { go_frame(1) return nil }
    if k == "n" { new_frame(false) return nil }
    if k == "u" { new_frame(true) return nil }
    if k == "d" { del_frame() return nil }
    if k == "r" { ask("fname", "Frame name:", "letters and numbers", frames[fi][0]) return nil }
    if k == "a" { ask("anim", "Animation:", "name = frame frame ... @ speed   e.g.  walk = f1 f2 f3 @ 6", "") return nil }
    if k == "v" { cycle_anim() return nil }
    if k == "t" { ask("name", "Sprite name:", "", sname) return nil }
    if k == "w" { ask("size", "Canvas size:", "WIDTHxHEIGHT, 1 to 64 (cuts or adds see-through pixels)", str(sw) + "x" + str(sh)) return nil }
    if k == "h" { flip_frame() return nil }
    if k == "ctrl-o" { ask("open", "Open (path or @sprites/name.qsp):", "", "") return nil }
    if k == "ctrl-left" { shift_all(-1, 0) return nil }
    if k == "ctrl-right" { shift_all(1, 0) return nil }
    if k == "ctrl-up" { shift_all(0, -1) return nil }
    if k == "ctrl-down" { shift_all(0, 1) return nil }
    return nil
}

fn cycle_anim() {
    if len(anims) == 0 { say("No animations yet - press A to make one") return nil }
    let names = []
    for a in anims { push(names, str_trim(split(a, "=")[0])) }
    let i = -1
    let j = 0
    for n in names { if n == pv_anim { i = j } j = j + 1 }
    pv_anim = names[(i + 1) % len(names)]
    pv_t0 = os_clock()
    say("Previewing '" + pv_anim + "'")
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
    let name = sname + ".qsp"
    if not fs_isdir(folder) { folder = "/home/" + os_user() }
    if not fs_isdir(folder) { folder = "/" }
    sd = {"title": "Name your file", "field": 1, "folder": folder, "name": name, "err": "", "confirm": false, "after": after}
    mode = "saveas"
}

fn final_name() {
    let n = str_trim(sd["name"])
    if n == "" { return "" }
    if not str_ends(lower(n), ".qsp") { n = n + ".qsp" }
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
fn init(args) {
    frames = [["a", blank_rows(sw, sh), []]]
    if len(args) > 0 { open_path(args[0]) }
    else { say("New sprite 16x16.  F1 = help,  Space paints,  1-9 colours,  Ctrl+S saves") }
    win_title("Sprite Editor")
}

fn tick() {
    let n = len(frames)
    if n > 1 or pv_anim != "" { os_busy(true) } else { os_busy(false) }
}

fn event(ev) {
    let sz = win_size()
    let t = ev["type"]
    if t == "key" {
        let k = ev["key"]
        if mode == "prompt" { prompt_key(k) return nil }
        if mode == "saveas" { return save_box_key(k) }
        if mode == "leave" { return leave_key(k) }
        if mode == "help" { mode = "edit" return nil }
        return on_key(k, sz)
    }
    if mode != "edit" { return nil }
    if t == "click" { return on_click(ev["x"], ev["y"], sz) }
    if t == "drag" and drawing {
        let p = to_px(ev["x"], ev["y"])
        if p[0] >= 0 and p[1] >= 0 and p[0] < sw and p[1] < sh {
            cx = p[0]
            cy = p[1]
            if tool == "pencil" or tool == "erase" { apply_tool(p[0], p[1], false) }
        }
        return nil
    }
    if t == "release" {
        if drawing and anchor != nil and is_shape_tool() {
            let p = to_px(ev["x"], ev["y"])
            let px2 = max(0, min(sw - 1, p[0]))
            let py2 = max(0, min(sh - 1, p[1]))
            if px2 != anchor[0] or py2 != anchor[1] { cx = px2 cy = py2 shape_point(px2, py2, true) }
        }
        drawing = false
        return nil
    }
    return nil
}

fn on_click(x, y, sz) {
    if x < LP {
        # palette rows start at y = 2, frames below
        let r = y - 2
        if r >= 0 and r < len(pal) { ci = r tool = "pencil" return nil }
        if r == len(pal) { ci = -1 tool = "erase" return nil }
        let fy = y - (4 + len(pal))
        if fy >= 0 and fy < len(frames) { fi = fy pv_dirty = true }
        return nil
    }
    let p = to_px(x, y)
    if p[0] >= 0 and p[1] >= 0 and p[0] < sw and p[1] < sh {
        cx = p[0]
        cy = p[1]
        apply_tool(p[0], p[1], true)
        drawing = true
    }
    return nil
}

# ---------------------------------------------------------------- drawing ------
fn pix_colour(ch, t) {
    let c = colour_of(ch)
    if c == nil { return nil }
    return c
}

fn draw_pixels(rows, t, onion_rows) {
    let ax = canvas_x()
    let ay = canvas_y()
    let sz = win_size()
    let f = view_fit(sz)
    for j in range(0, f[1]) {
        let y = oy + j
        if y < sh {
            for i in range(0, f[0]) {
                let x = ox + i
                if x < sw {
                    let ch = px(rows, x, y)
                    let c = colour_of(ch)
                    let sx = ax + i * zx
                    let sy = ay + j
                    if c != nil { win_rect(sx, sy, zx, 1, c) }
                    else {
                        let bgc = t["bg"]
                        if (x + y) % 2 == 0 { bgc = t["sel"] }
                        let oc = nil
                        if onion_rows != nil { oc = colour_of(px(onion_rows, x, y)) }
                        if oc != nil { win_text(sx, sy, str_rep("░", zx), oc, t["bg"]) }
                        else { win_text(sx, sy, str_rep(" ", zx), t["dim"], bgc) }
                    }
                }
            }
        }
    }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    win_rect(0, 0, w, h, t["panel"])
    win_text(0, 0, str_pad(" Sprite Editor  -  " + sname + "  (" + str(sw) + "x" + str(sh) + ")" + file_note(), w), t["selfg"], t["sel"])
    # left panel: colours
    win_text(1, 1, "COLOURS", t["accent"], t["panel"])
    let y = 2
    let i = 0
    for p in pal {
        let mark = " "
        if i == ci { mark = ">" }
        win_text(0, y, mark, t["accent"], t["panel"])
        win_rect(1, y, 3, 1, p[1])
        let num_s = " "
        if i < 9 { num_s = str(i + 1) }
        win_text(5, y, num_s + " " + p[0] + "  " + p[1], t["fg"], t["panel"])
        y = y + 1
        i = i + 1
    }
    let m2 = " "
    if ci < 0 { m2 = ">" }
    win_text(0, y, m2, t["accent"], t["panel"])
    win_text(1, y, "░░░ X  see-through", t["dim"], t["panel"])
    y = y + 2
    win_text(1, y - 1, "FRAMES  (" + str(fi + 1) + "/" + str(len(frames)) + ")", t["accent"], t["panel"])
    let k = 0
    for f in frames {
        if y < h - 6 {
            let fg = t["fg"]
            let mk = " "
            if k == fi { fg = t["accent"] mk = ">" }
            win_text(0, y, mk + " " + slice(f[0], 0, LP - 3), fg, t["panel"])
            y = y + 1
        }
        k = k + 1
    }
    # tools line
    let tl = "Tool: " + tool
    if mirror { tl = tl + "  mirror" }
    if filled and is_shape_tool() { tl = tl + "  filled" }
    win_text(1, h - 5, tl, t["ok"], t["panel"])
    win_text(1, h - 4, "Cursor " + str(cx) + "," + str(cy) + "   shapes " + str(len(frames[fi][2])), t["dim"], t["panel"])
    # canvas
    follow(sz)
    let onion_rows = nil
    if onion and fi > 0 {
        onion_rows = frames[fi - 1][1]
        if has(comp, frames[fi - 1][0]) { onion_rows = comp[frames[fi - 1][0]] }
    }
    refresh_comp()
    draw_pixels(shown_rows(), t, onion_rows)
    # cursor
    let f2 = view_fit(sz)
    let cxs = canvas_x() + (cx - ox) * zx
    let cys = canvas_y() + (cy - oy)
    if cx - ox >= 0 and cx - ox < f2[0] and cy - oy >= 0 and cy - oy < f2[1] {
        let cc = colour_of(px(shown_rows(), cx, cy))
        let ink = t["warn"]
        win_text(cxs, cys, str_rep("▒", zx), ink, cc)
    }
    if anchor != nil {
        let ax = canvas_x() + (anchor[0] - ox) * zx
        let ay = canvas_y() + (anchor[1] - oy)
        if anchor[0] - ox >= 0 and anchor[0] - ox < f2[0] and anchor[1] - oy >= 0 and anchor[1] - oy < f2[1] { win_text(ax, ay, str_rep("◆", zx), t["accent"], t["bg"]) }
    }
    draw_preview(t, sz)
    win_text(0, h - 1, str_pad(" " + msg, w), t["dim"], t["panel"])
    win_text(0, h - 2, " P pencil  E erase  F fill  L line  B rect  J circle  G filled  N new frame  A anim  Ctrl+S save  F1 help", t["dim"], t["panel"])
    if mode == "prompt" { draw_prompt(t, sz) }
    else if mode == "saveas" { draw_save_box(t, sz[0], sz[1]) }
    else if mode == "leave" { draw_leave(t, sz[0], sz[1]) }
    else if mode == "help" { draw_help(t, sz) }
}

fn file_note() {
    let s = ""
    if file != "" { s = "   " + file }
    if dirty { s = s + "   [changed]" }
    return s
}

fn draw_preview(t, sz) {
    let w = sz[0]
    let px0 = canvas_x() + sw * zx + 3
    let pw = sw * 1 + 2
    if px0 + pw + 2 > w { return nil }
    refresh_comp()
    win_text(px0, 1, "PREVIEW", t["accent"], t["panel"])
    if pv_id == 0 { win_text(px0, 2, "(the sprite has a problem)", t["err"], t["panel"]) return nil }
    let what = frames[fi][0]
    if pv_anim != "" { what = pv_anim }
    else if len(frames) > 1 { what = "" }
    let ms = floor((os_clock() - pv_t0) * 1000)
    if what == "" and len(frames) > 1 {
        let idx = floor(ms / 250) % len(frames)
        what = frames[idx][0]
    }
    win_rect(px0 - 1, 2, pw + 1, ceil(sh / 2) + 2, t["bg"])
    sprite_draw(pv_id, px0, 3, what, {"time": ms, "bg": t["bg"]})
    win_text(px0, 4 + ceil(sh / 2), "V = anim", t["dim"], t["panel"])
}

fn draw_prompt(t, sz) {
    let w = sz[0]
    let bw = min(w - 4, 70)
    let x = floor((w - bw) / 2)
    let y = floor(sz[1] / 2) - 2
    win_rect(x, y, bw, 5, t["bg"])
    win_text(x + 1, y, plabel, t["accent"], t["bg"])
    win_text(x + 1, y + 2, "> " + slice(ptext, max(0, len(ptext) - bw + 6), len(ptext)) + "_", t["fg"], t["bg"])
    win_text(x + 1, y + 4, slice(phint, 0, bw - 2), t["dim"], t["bg"])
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
    win_text(x + 3, y + 9, "<  .qsp  >", tf, tb)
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
    let nm = "this sprite"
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

fn draw_help(t, sz) {
    let w = sz[0]
    let lines = [
        "SPRITE EDITOR",
        "",
        "Arrows move the cursor, Space or Enter paints.  A mouse click or drag paints too.",
        "P pencil   E eraser   F fill   I colour picker   M mirror (draws both sides)",
        "SHAPES  L line   B rectangle   J circle   G outline / filled   (Space or click on the start, then on the end; drag works too)",
        "        Q removes the last shape   K turns this frame's shapes into pixels.  Shapes stay as text in the .qsp file.",
        "1-9 choose a colour, [ ] previous / next, X see-through, C add a colour",
        ", .  (or PgUp PgDn) previous / next frame     N new frame   U copy frame   D delete   R rename",
        "A  make an animation:  walk = f1 f2 f3 @ 6      V  preview another animation",
        "Ctrl+arrows shift the picture   H flip   W change canvas size   O onion skin   Z zoom",
        "Ctrl+Z undo   Ctrl+Y redo   Ctrl+S save   Ctrl+O open   T name   Esc quit",
        "",
        "Programs show a sprite with:  let s = sprite_text(fs_read(path))   sprite_draw(s[\"id\"], x, y, \"walk\", {\"time\": ms})",
        "",
        "Press any key."
    ]
    let bw = min(w - 2, 100)
    win_rect(1, 2, bw, len(lines) + 2, t["bg"])
    let y = 3
    for l in lines { win_text(2, y, slice(l, 0, bw - 2), t["fg"], t["bg"]) y = y + 1 }
}
