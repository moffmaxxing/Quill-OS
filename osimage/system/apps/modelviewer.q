# name: Model Viewer
# icon: 3
# group: MEDIA
# version: 1.0
# size: 100x33
# mouse: drag
# desc: Shows 3D models (.qm3): turn them with the arrows or the mouse, solid or wire, play their animations

let LIBTAG = "@models/"
let mid = 0                    # the loaded model (0 = none)
let info = nil
let mname = ""
let mfile = ""                 # the file it came from ("" for a built-in model)
let rx = 20
let ry = 30
let rz = 0
let zoom = 1.0
let mode = "solid"
let spin = true
let spin_t0 = 0
let anim = ""                  # "" = none
let anim_t0 = 0
let paused = false
let paused_at = 0
let shade = true
let msg = ""
let view = "model"             # model | list | help
let items = []                 # the list: [label, path]
let sel = 0
let top = 0
let dragging = false
let dx0 = 0
let dy0 = 0
let drx = 0
let dry = 0
let spin_base = 30

fn say(s) { msg = s }

fn unload() {
    if mid > 0 { model_free(mid) mid = 0 }
    info = nil
}

fn load_text(text, label, file) {
    let r = model_text(text)
    if not r["ok"] { say(r["error"]) return false }
    unload()
    mid = r["id"]
    info = r
    mname = label
    mfile = file
    rx = 20
    ry = 30
    rz = 0
    zoom = 1.0
    anim = ""
    paused = false
    spin = true
    spin_t0 = os_clock()
    spin_base = 30
    if len(r["animnames"]) > 0 { anim = r["animnames"][0] anim_t0 = os_clock() }
    win_title("Model Viewer - " + label)
    say("")
    return true
}

fn open_path(p) {
    let text = nil
    let file = p
    let label = p
    if str_starts(p, LIBTAG) {
        text = os_try(model_lib_read, [slice(p, len(LIBTAG))])
        file = ""
        label = slice(p, len(LIBTAG))
    } else { text = os_try(fs_read, [p]) }
    if not text["ok"] { say(text["error"]) return false }
    return load_text(text["value"], label, file)
}

fn build_list() {
    items = []
    for n in model_lib() { push(items, ["* " + n + "   (built in)", LIBTAG + n]) }
    let dir = "/home/" + os_user() + "/models"
    let r = os_try(fs_list, [dir])
    if r["ok"] {
        for n in r["value"] {
            if str_ends(lower(n), ".qm3") { push(items, [n + "   (~/models)", dir + "/" + n]) }
        }
    }
    sel = 0
    top = 0
}

fn init(args) {
    build_list()
    if len(args) > 0 and open_path(args[0]) { view = "model" }
    else { view = "list" win_title("Model Viewer") }
}

fn tick() {
    if view == "model" and mid > 0 and ((spin and not dragging) or (anim != "" and not paused)) { os_busy(true) } else { os_busy(false) }
}

fn anim_ms() {
    if paused { return paused_at }
    return floor((os_clock() - anim_t0) * 1000)
}

fn cycle_anim() {
    let names = info["animnames"]
    if len(names) == 0 { say("This model has no animations") return nil }
    let i = -1
    let k = 0
    for n in names { if n == anim { i = k } k = k + 1 }
    i = i + 1
    if i >= len(names) { anim = "" say("Animation off") }
    else { anim = names[i] anim_t0 = os_clock() paused = false say("Animation: " + anim) }
}

fn open_selected() {
    if len(items) == 0 { return nil }
    if open_path(items[sel][1]) { view = "model" }
}

fn view_key(k) {
    if k == "esc" or k == "q" { build_list() view = "list" return nil }
    if k == "left" { spin = false ry = ry - 8 }
    else if k == "right" { spin = false ry = ry + 8 }
    else if k == "up" { rx = max(-90, rx - 8) }
    else if k == "down" { rx = min(90, rx + 8) }
    else if k == "," { rz = rz - 8 }
    else if k == "." { rz = rz + 8 }
    else if k == "+" or k == "=" { zoom = min(4.0, zoom * 1.15) }
    else if k == "-" { zoom = max(0.25, zoom / 1.15) }
    else if k == "m" {
        if mode == "solid" { mode = "wire" } else if mode == "wire" { mode = "both" } else { mode = "solid" }
        say("Drawing: " + mode)
    }
    else if k == "r" { spin = not spin spin_t0 = os_clock() spin_base = ry if spin { say("Spinning") } else { say("Spin off") } }
    else if k == "a" { cycle_anim() }
    else if k == " " {
        if anim == "" { cycle_anim() }
        else if paused { paused = false anim_t0 = os_clock() - paused_at / 1000 say("Playing") }
        else { paused_at = anim_ms() paused = true say("Paused") }
    }
    else if k == "s" { shade = not shade if shade { say("Shading on") } else { say("Shading off") } }
    else if k == "0" { rx = 20 ry = 30 rz = 0 zoom = 1.0 spin_base = 30 spin_t0 = os_clock() say("View reset") }
    else if k == "e" {
        if mfile != "" { os_launch("/system/apps/modeleditor.q", [mfile]) }
        else { os_launch("/system/apps/modeleditor.q", [LIBTAG + mname]) }
    }
    else if k == "l" { build_list() view = "list" }
    else if k == "f1" { view = "help" }
    return nil
}

fn list_key(k) {
    if k == "esc" or k == "q" { return "close" }
    if k == "up" { sel = max(0, sel - 1) }
    else if k == "down" { sel = min(len(items) - 1, sel + 1) }
    else if k == "pageup" { sel = max(0, sel - 10) }
    else if k == "pagedown" { sel = min(len(items) - 1, sel + 10) }
    else if k == "enter" { open_selected() }
    else if k == "f1" { view = "help" }
    return nil
}

fn event(ev) {
    let t = ev["type"]
    if t == "key" {
        let k = ev["key"]
        if view == "help" { view = "model" if mid == 0 { view = "list" } return nil }
        if view == "list" { return list_key(k) }
        return view_key(k)
    }
    if view == "list" {
        if t == "wheel" { top = max(0, top + ev["delta"] * 3) return nil }
        if t == "click" {
            let i = top + ev["y"] - 3
            if i >= 0 and i < len(items) {
                if i == sel { open_selected() } else { sel = i }
            }
        }
        return nil
    }
    if view != "model" { return nil }
    if t == "wheel" {
        if ev["delta"] < 0 { zoom = min(4.0, zoom * 1.15) } else { zoom = max(0.25, zoom / 1.15) }
        return nil
    }
    if t == "click" {
        dragging = true
        spin = false
        dx0 = ev["x"]
        dy0 = ev["y"]
        drx = rx
        dry = ry
    }
    if t == "drag" and dragging {
        ry = dry + (ev["x"] - dx0) * 4
        rx = max(-90, min(90, drx + (ev["y"] - dy0) * 8))
    }
    if t == "release" { dragging = false }
    return nil
}

fn mode_text() {
    let s = mode
    if not shade { s = s + ", flat" }
    return s
}

fn draw_help(t, w, h) {
    let lines = [
        "MODEL VIEWER",
        "",
        "Arrows turn the model (or drag with the mouse)   , .  roll   + -  or the mouse wheel zoom   0 resets the view",
        "M  solid / wire / both     S  shading on / off     R  spin on / off",
        "A  next animation     Space  play / pause the animation",
        "E  open it in the Model Editor     L  the list of models     Esc  back to the list, Esc again quits",
        "",
        "Programs show a model with:",
        "   let m = model_text(fs_read(path))",
        "   model_draw(m[\"id\"], x, y, w, h, {\"ry\": 40, \"anim\": \"walk\", \"time\": ms})",
        "",
        "Press any key."
    ]
    let bw = min(w - 2, 100)
    win_rect(1, 2, bw, len(lines) + 2, t["bg"])
    let y = 3
    for l in lines { win_text(2, y, slice(l, 0, bw - 2), t["fg"], t["bg"]) y = y + 1 }
}

fn draw_list(t, w, h) {
    win_text(0, 0, str_pad(" Model Viewer  -  choose a model", w), t["selfg"], t["sel"])
    win_text(1, 1, "ENTER or a click opens   Esc quits" + "   F1 help", t["dim"], t["panel"])
    let rows = h - 5
    if sel < top { top = sel }
    if sel >= top + rows { top = sel - rows + 1 }
    let i = top
    let y = 3
    while i < len(items) and y < h - 2 {
        if i == sel { win_text(0, y, str_pad(" > " + items[i][0], w), t["selfg"], t["sel"]) }
        else { win_text(0, y, "   " + items[i][0], t["fg"], t["panel"]) }
        i = i + 1
        y = y + 1
    }
    if len(items) == 0 { win_text(2, 3, "No models found. Make one with the Model Editor (type  model new).", t["dim"], t["panel"]) }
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
    if view == "list" { draw_list(t, w, h) }
    else {
        let head = " Model Viewer  -  " + mname
        win_text(0, 0, str_pad(head, w), t["selfg"], t["sel"])
        if mid > 0 {
            let st = model_stats(mid)
            let ay = ry
            if spin and not dragging { ay = spin_base + floor((os_clock() - spin_t0) * 50) }
            ry = ay
            let opts = {"rx": rx, "ry": ay, "rz": rz, "scale": zoom, "mode": mode, "shade": shade, "bg": t["panel"]}
            if anim != "" { opts["anim"] = anim opts["time"] = anim_ms() }
            model_draw(mid, 0, 1, w, h - 3, opts)
            let a = "no animation"
            if anim != "" { a = "anim " + anim }
            win_text(1, h - 2, slice(str(st["verts"]) + " points  " + str(st["faces"]) + " faces  " + str(st["edges"]) + " lines   " + mode_text() + "   " + a + "   " + info["about"], 0, w - 2), t["dim"], t["panel"])
        } else {
            win_text(2, 2, "No model loaded.   L opens the list.", t["dim"], t["panel"])
        }
        if msg != "" {
            let vn = mname
            if vn == "" { vn = "model" }
            draw_notice(t, w, h, vn, msg)
        }
        if msg == "" { win_text(0, h - 1, str_pad(" Arrows turn  M draw mode  A animation  R spin  E edit  L list  F1 help  Esc list", w), t["dim"], t["panel"]) }
    }
    if view == "help" { draw_help(t, w, h) }
}
