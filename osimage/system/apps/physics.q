# name: Physics Lab
# icon: P
# version: 1.0
# size: 100x33
# mouse: drag
# desc: A 2D physics sandbox: build scenes of circles, boxes and joints, press Play, and grab things with the mouse

# ---------------------------------------------------------------- state ------
let TOOLS = ["Select", "Hand", "Circle", "Box", "Triangle", "Ground", "Hinge", "Rod", "Rope", "Spring"]
let TOOL_KEYS = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
let scene = nil
let wid = 0                    # the running world
let state = "edit"             # edit (the scene as saved) | run | pause
let tool = 0
let sel = ""                   # the selected body's name
let sel_joint = -1             # the selected joint (index)
let cx = 0.0                   # the camera: world point at the middle of the view, and pixels per metre
let cy = 4.0
let ppm = 10.0
let speed = 1.0
let show_vec = false
let show_con = false
let show_grid = true
let file = ""
let dirty = false
let lib_open = false
let msg = ""
let mode = "edit"              # edit | open | saveas | leave | props | settings | help
let sd = nil
let lv = nil
let pf = nil                   # the properties / settings box
let ptext = ""
let undo_s = []
let redo_s = []
let hot = []
let last_clock = 0.0
let drag = ""                  # "" | move | grab | pan | shape | joint
let p0x = 0.0
let p0y = 0.0
let off_x = 0.0
let off_y = 0.0
let pan_x = 0
let pan_y = 0
let pan_cx = 0.0
let pan_cy = 0.0
let ghost = nil
let jline = nil
let pend = nil                 # a joint waiting for its second click: {"kind", "a", "la"}
let VY = 3                     # the first row of the view

fn say(s) { msg = s }

fn yes(b) {
    if b { return "on" }
    return "off"
}

fn to_num(x) {
    let r = os_try(num, [x])
    if r["ok"] { return r["value"] }
    return nil
}

fn r1(x) { return round(x * 20, 0) / 20 }

fn leaf_of(p) {
    let parts = split(p, "/")
    return parts[len(parts) - 1]
}

fn dir_of(p) {
    let parts = split(p, "/")
    let keep = []
    let i = 1
    while i < len(parts) - 1 { push(keep, parts[i]) i = i + 1 }
    return "/" + join(keep, "/")
}

fn my_dir() { return "/home/" + os_user() + "/physics" }

# ---------------------------------------------------------------- view maths ------
fn view_rows() {
    let sz = win_size()
    return max(4, sz[1] - VY - 3)
}

fn to_wx(x) {
    let sz = win_size()
    return cx + ((x + 0.5) - sz[0] / 2.0) / ppm
}

fn to_wy(y) {
    let hp = view_rows() * 2
    return cy - (((y - VY) * 2 + 1.0) - hp / 2.0) / ppm
}

fn fit_view() {
    let sz = win_size()
    let f = phys_fit(scene, sz[0], view_rows())
    cx = f[0]
    cy = f[1]
    ppm = f[2]
}

fn zoom_by(f) {
    ppm = max(2.0, min(400.0, ppm * f))
}

# ---------------------------------------------------------------- the world ------
fn rebuild() {
    if wid > 0 { phys_free(wid) }
    let r = phys_world(scene)
    if r["ok"] { wid = r["id"] }
    else { wid = 0 say(r["error"]) }
}

fn snap() {
    push(undo_s, phys_copy(scene))
    if len(undo_s) > 80 { pop(undo_s, 0) }
    redo_s = []
}

fn changed() {
    dirty = true
    rebuild()
}

fn do_undo() {
    if state != "edit" { say("Reset first (R) to edit the scene") return nil }
    if len(undo_s) == 0 { say("Nothing to undo") return nil }
    push(redo_s, phys_copy(scene))
    scene = pop(undo_s, len(undo_s) - 1)
    sel = ""
    sel_joint = -1
    changed()
    say("Undone")
}

fn do_redo() {
    if state != "edit" { say("Reset first (R) to edit the scene") return nil }
    if len(redo_s) == 0 { say("Nothing to redo") return nil }
    push(undo_s, phys_copy(scene))
    scene = pop(redo_s, len(redo_s) - 1)
    sel = ""
    sel_joint = -1
    changed()
    say("Redone")
}

fn body_of(name) {
    for b in scene["bodies"] {
        if b["name"] == name { return b }
    }
    return nil
}

fn needs_save() {
    if dirty { return true }
    return file == "" and not lib_open and (len(scene["bodies"]) > 0)
}

fn can_close() {
    if mode == "leave" { return false }
    if needs_save() { ask_leave("quit") return false }
    if wid > 0 { phys_free(wid) }
    os_busy(false)
    return true
}

fn new_scene() {
    scene = phys_new("scene")
    file = ""
    dirty = false
    lib_open = false
    undo_s = []
    redo_s = []
    sel = ""
    sel_joint = -1
    state = "edit"
    pend = nil
    os_busy(false)
    rebuild()
    cx = 0.0
    cy = 4.0
    ppm = 10.0
    say("New scene. Pick a tool (1 - 0), drag in the view to make things, then press Space.")
}

fn open_path(p) {
    let lib = str_starts(p, "@physics/")
    let r = nil
    if lib { r = os_try(phys_lib_read, [slice(p, 9)]) }
    else { r = os_try(fs_read, [p]) }
    if not r["ok"] { say(r["error"]) return false }
    let c = phys_parse(r["value"])
    if not c["ok"] { say(c["error"]) return false }
    scene = c["scene"]
    if lib { file = "" } else { file = p }
    lib_open = lib
    dirty = false
    undo_s = []
    redo_s = []
    sel = ""
    sel_joint = -1
    state = "edit"
    pend = nil
    os_busy(false)
    rebuild()
    fit_view()
    if lib { say("Opened " + leaf_of(p) + " - press Space to play; Save makes your own copy") }
    else { say("Opened " + p) }
    return true
}

fn save_to(p) {
    let r = os_try(phys_serialize, [scene])
    if not r["ok"] { say(r["error"]) return false }
    let w = os_try(fs_write, [p, r["value"]])
    if not w["ok"] { say(w["error"]) return false }
    file = p
    dirty = false
    lib_open = false
    say("Saved " + p)
    return true
}

fn do_save() {
    if file == "" { open_save_box("") return nil }
    save_to(file)
}

# ---------------------------------------------------------------- running ------
fn play() {
    if wid == 0 { say("The scene cannot be built - fix it first") return nil }
    if state == "edit" { rebuild() }
    state = "run"
    last_clock = os_clock()
    os_busy(true)
    sel_joint = -1
    say("Running - drag things with the mouse (Select tool).  Space pauses, R resets")
}

fn pause() {
    state = "pause"
    os_busy(false)
    say("Paused")
}

fn reset() {
    state = "edit"
    os_busy(false)
    pend = nil
    drag = ""
    rebuild()
    say("Back to the saved scene")
}

fn toggle_play() {
    if state == "run" { pause() }
    else { play() }
}

fn step_once() {
    if wid == 0 { return nil }
    if state == "edit" { rebuild() }
    state = "pause"
    os_busy(false)
    phys_step(wid, 1.0 / 60.0)
    say("One step")
}

fn tick() {
    if state != "run" or wid == 0 { return nil }
    let now = os_clock()
    let dt = min(0.05, now - last_clock) * speed
    last_clock = now
    phys_step(wid, dt)
    os_busy(true)
}

# ---------------------------------------------------------------- making and changing things ------
fn make_shape(kind, x0, y0, x1, y1, dragged) {
    let o = {}
    let ax = abs(x1 - x0)
    let ay = abs(y1 - y0)
    let b = nil
    if kind == "Circle" {
        let rr = 0.5
        if dragged { rr = max(0.1, r1(sqrt(ax * ax + ay * ay))) }
        b = phys_body("circle", {"r": rr, "x": r1(x0), "y": r1(y0), "colour": "a"})
    } else if kind == "Box" {
        let bw = 1.0
        let bh = 1.0
        let bx = x0
        let by = y0
        if dragged { bw = max(0.2, r1(ax)) bh = max(0.2, r1(ay)) bx = (x0 + x1) / 2 by = (y0 + y1) / 2 }
        b = phys_body("box", {"w": bw, "h": bh, "x": r1(bx), "y": r1(by), "colour": "e"})
    } else if kind == "Triangle" {
        let tw = 1.2
        let th = 1.2
        let tx = x0
        let ty = y0
        if dragged { tw = max(0.2, r1(ax)) th = max(0.2, r1(ay)) tx = (x0 + x1) / 2 ty = (y0 + y1) / 2 }
        b = phys_body("poly", {"pts": [[-tw / 2, -th / 2], [tw / 2, -th / 2], [0, th / 2]], "x": r1(tx), "y": r1(ty), "colour": "d"})
    } else {
        let gw = 4.0
        let gh = 0.5
        let gx = x0
        let gy = y0
        if dragged { gw = max(0.2, r1(ax)) gh = max(0.2, r1(ay)) gx = (x0 + x1) / 2 gy = (y0 + y1) / 2 }
        b = phys_body("box", {"w": gw, "h": gh, "x": r1(gx), "y": r1(gy), "static": true, "colour": "f"})
    }
    return b
}

fn add_shape(kind, x0, y0, x1, y1, dragged) {
    let b = make_shape(kind, x0, y0, x1, y1, dragged)
    if state != "edit" {
        if kind == "Ground" { b["static"] = true }
        let r = os_try(phys_spawn, [wid, b])
        if r["ok"] { say("Added a live " + kind + " (it is gone after Reset)") }
        else { say(r["error"]) }
        return nil
    }
    if len(scene["bodies"]) >= 300 { say("The scene is full (300 bodies)") return nil }
    snap()
    b["name"] = phys_name(scene, lower(kind))
    push(scene["bodies"], b)
    sel = b["name"]
    sel_joint = -1
    changed()
    say("Added " + b["name"] + "   (drag a shape to size it; Enter edits its details)")
}

fn delete_selection() {
    if state != "edit" { say("Reset first (R) to edit the scene") return nil }
    if sel_joint >= 0 and sel_joint < len(scene["joints"]) {
        snap()
        scene["joints"] = slice(scene["joints"], 0, sel_joint) + slice(scene["joints"], sel_joint + 1)
        sel_joint = -1
        changed()
        say("Joint deleted")
        return nil
    }
    if sel == "" { say("Click something first") return nil }
    snap()
    let keep = []
    for b in scene["bodies"] { if b["name"] != sel { push(keep, b) } }
    scene["bodies"] = keep
    let jk = []
    for j in scene["joints"] { if j["a"] != sel and j["b"] != sel { push(jk, j) } }
    scene["joints"] = jk
    say("Deleted " + sel)
    sel = ""
    changed()
}

fn duplicate_selection() {
    if state != "edit" { say("Reset first (R) to edit the scene") return nil }
    let b = body_of(sel)
    if b == nil { say("Click a body first") return nil }
    if len(scene["bodies"]) >= 300 { say("The scene is full (300 bodies)") return nil }
    snap()
    let c = phys_copy(scene)
    let nb = body_of_in(c, sel)
    nb["name"] = phys_name(scene, sel)
    nb["x"] = nb["x"] + 0.6
    nb["y"] = nb["y"] + 0.6
    push(scene["bodies"], nb)
    sel = nb["name"]
    changed()
    say("Copied to " + sel)
}

fn body_of_in(sc, name) {
    for b in sc["bodies"] {
        if b["name"] == name { return b }
    }
    return nil
}

fn add_joint(kind, a, la, b, lb) {
    snap()
    let j = {"kind": kind, "a": a, "b": b, "la": la, "lb": lb, "length": nil, "k": 40.0, "damp": 0.6}
    let ba = body_of(a)
    let wa = phys_to_world(ba, la[0], la[1])
    let wb = [lb[0], lb[1]]
    if b != "world" { wb = phys_to_world(body_of(b), lb[0], lb[1]) }
    let dx = wb[0] - wa[0]
    let dy = wb[1] - wa[1]
    j["length"] = round(sqrt(dx * dx + dy * dy), 3)
    if kind != "hinge" and j["length"] < 0.1 { j["length"] = 0.1 }
    push(scene["joints"], j)
    sel_joint = len(scene["joints"]) - 1
    sel = ""
    changed()
    say("Added a " + kind + " between " + a + " and " + b)
}

fn joint_click(wx, wy) {
    let kind = lower(TOOLS[tool])
    if state != "edit" { say("Reset first (R) to add joints") return nil }
    if len(scene["joints"]) >= 200 { say("The scene has all the joints it can (200)") return nil }
    let under = phys_pick_all(wid, wx, wy)
    if kind == "hinge" {
        if len(under) == 0 { say("A hinge pins a body: click on a body (on two bodies to join them)") return nil }
        let a = body_of(under[0])
        let la = phys_to_local(a, wx, wy)
        if len(under) >= 2 {
            let b = body_of(under[1])
            add_joint("hinge", under[0], la, under[1], phys_to_local(b, wx, wy))
        } else {
            add_joint("hinge", under[0], la, "world", [wx, wy])
        }
        return nil
    }
    if pend == nil {
        if len(under) == 0 { say("Click the first body (or the wall's spot first, then a body)")
            pend = {"kind": kind, "a": "world", "la": [wx, wy]}
            say("Now click the body it is tied to")
            return nil }
        let a2 = body_of(under[0])
        pend = {"kind": kind, "a": under[0], "la": phys_to_local(a2, wx, wy)}
        say("Now click the second body (empty space = fixed point)")
        return nil
    }
    let first = pend
    pend = nil
    if first["a"] == "world" {
        if len(under) == 0 { say("A joint needs at least one body") return nil }
        let bb = body_of(under[0])
        add_joint(kind, under[0], phys_to_local(bb, wx, wy), "world", first["la"])
        return nil
    }
    if len(under) == 0 {
        add_joint(kind, first["a"], first["la"], "world", [wx, wy])
        return nil
    }
    if under[0] == first["a"] {
        if len(under) < 2 { say("Pick a different body for the other end") return nil }
        under = [under[1]]
    }
    let b2 = body_of(under[0])
    add_joint(kind, first["a"], first["la"], under[0], phys_to_local(b2, wx, wy))
}

fn pick_joint(wx, wy) {
    let pts = phys_joint_pts(scene)
    let best = -1
    let bd = 0.35 / max(1.0, ppm / 20.0)
    let i = 0
    for p in pts {
        let d1 = sqrt((p[0] - wx) * (p[0] - wx) + (p[1] - wy) * (p[1] - wy))
        let d2 = sqrt((p[2] - wx) * (p[2] - wx) + (p[3] - wy) * (p[3] - wy))
        let mx = (p[0] + p[2]) / 2
        let my = (p[1] + p[3]) / 2
        let d3 = sqrt((mx - wx) * (mx - wx) + (my - wy) * (my - wy))
        let d = min(d1, min(d2, d3))
        if d < bd { best = i bd = d }
        i = i + 1
    }
    return best
}

# ---------------------------------------------------------------- the mouse ------
fn add_hot(x, y, w, h, name, arg) { push(hot, [x, y, w, h, name, arg]) }

fn hot_at(x, y) {
    for h in hot {
        if x >= h[0] and x < h[0] + h[2] and y >= h[1] and y < h[1] + h[3] { return h }
    }
    return nil
}

fn run_button(name) {
    if name == "Play" { toggle_play() }
    else if name == "Step" { step_once() }
    else if name == "Reset" { reset() }
    else if name == "New" { if not leave_for("new") { new_scene() } }
    else if name == "Open" { if not leave_for("open") { mode = "open" ptext = "" } }
    else if name == "Save" { do_save() }
    else if name == "Edit" { open_props() }
    else if name == "Scene" { open_settings() }
    else if name == "Help" { mode = "help" }
}

fn on_click(x, y) {
    let h = hot_at(x, y)
    if h != nil {
        if h[4] == "btn" { run_button(h[5]) }
        else if h[4] == "tool" { tool = h[5] pend = nil say(TOOLS[tool] + " tool") }
        return nil
    }
    if y < VY or y >= VY + view_rows() { return nil }
    let wx = to_wx(x)
    let wy = to_wy(y)
    let t = TOOLS[tool]
    drag = ""
    if t == "Hand" {
        drag = "pan"
        pan_x = x
        pan_y = y
        pan_cx = cx
        pan_cy = cy
        return nil
    }
    if t == "Select" {
        let top = phys_pick(wid, wx, wy)
        if top != nil {
            sel = top
            sel_joint = -1
            let b = body_of(top)
            if state == "edit" {
                if b != nil {
                    snap()
                    pan_x = x
                    pan_y = y
                    off_x = b["x"] - wx
                    off_y = b["y"] - wy
                    drag = "move"
                }
            } else {
                if phys_grab(wid, top, wx, wy) { drag = "grab" }
                else { say(top + " is fixed in place") }
            }
            return nil
        }
        if state == "edit" {
            let jn = pick_joint(wx, wy)
            if jn >= 0 { sel_joint = jn sel = "" say("Joint selected: Enter edits it, Del removes it") return nil }
        }
        sel = ""
        sel_joint = -1
        drag = "pan"
        pan_x = x
        pan_y = y
        pan_cx = cx
        pan_cy = cy
        return nil
    }
    if t == "Circle" or t == "Box" or t == "Triangle" or t == "Ground" {
        drag = "shape"
        p0x = wx
        p0y = wy
        ghost = nil
        return nil
    }
    joint_click(wx, wy)
}

fn on_drag(x, y) {
    if drag == "" { return nil }
    let wx = to_wx(x)
    let wy = to_wy(y)
    if drag == "pan" {
        cx = pan_cx - (x - pan_x) / ppm
        cy = pan_cy + ((y - pan_y) * 2) / ppm
    } else if drag == "move" {
        let b = body_of(sel)
        if b != nil {
            b["x"] = r1(wx + off_x)
            b["y"] = r1(wy + off_y)
            changed()
        }
    } else if drag == "grab" {
        phys_pull(wid, wx, wy)
    } else if drag == "shape" {
        let k = TOOLS[tool]
        let dx = abs(wx - p0x)
        let dy = abs(wy - p0y)
        if k == "Circle" {
            ghost = {"kind": "circle", "x": p0x, "y": p0y, "r": max(0.1, sqrt(dx * dx + dy * dy))}
            say("Circle, radius " + str(r1(sqrt(dx * dx + dy * dy))))
        } else {
            let gk = "box"
            if k == "Triangle" { gk = "tri" }
            ghost = {"kind": gk, "x": (p0x + wx) / 2, "y": (p0y + wy) / 2, "w": max(0.2, dx), "h": max(0.2, dy)}
            say(k + ", " + str(r1(dx)) + " by " + str(r1(dy)))
        }
    }
}

fn on_release(x, y) {
    if drag == "grab" { phys_release(wid) }
    else if drag == "shape" {
        let wx = to_wx(x)
        let wy = to_wy(y)
        let dxs = abs(wx - p0x)
        let dys = abs(wy - p0y)
        let moved = dxs > 0.25 or dys > 0.25
        add_shape(TOOLS[tool], p0x, p0y, wx, wy, moved)
    } else if drag == "move" and (abs(x - pan_x) + abs(y - pan_y)) > 0 {
        say("Moved " + sel)
    }
    ghost = nil
    drag = ""
}

# ---------------------------------------------------------------- the details boxes ------
fn field(label, key, val, kind) { return {"l": label, "k": key, "v": val, "t": kind} }

fn open_props() {
    if state != "edit" { say("Reset first (R) to edit the scene") return nil }
    if sel_joint >= 0 and sel_joint < len(scene["joints"]) {
        let j = scene["joints"][sel_joint]
        let fl = [field("Length (m)", "length", str(j["length"]), "num")]
        if j["kind"] == "spring" {
            push(fl, field("Stiffness (k)", "k", str(j["k"]), "num"))
            push(fl, field("Damping (0 - 2)", "damp", str(j["damp"]), "num"))
        }
        if j["kind"] == "hinge" { say("A hinge has nothing to set - Del removes it") return nil }
        pf = {"title": "Joint: " + j["kind"] + " " + j["a"] + " - " + j["b"], "fields": fl, "sel": 0, "err": "", "joint": sel_joint}
        mode = "props"
        return nil
    }
    let b = body_of(sel)
    if b == nil { say("Click a body first (Select tool), then press Enter") return nil }
    let fl2 = [field("Name", "name", b["name"], "text")]
    if b["kind"] == "circle" { push(fl2, field("Radius (m)", "r", str(b["r"]), "num")) }
    if b["kind"] == "box" {
        push(fl2, field("Width (m)", "w", str(b["w"]), "num"))
        push(fl2, field("Height (m)", "h", str(b["h"]), "num"))
    }
    if b["kind"] == "poly" {
        let ps = []
        for p in b["pts"] { push(ps, str(p[0])) push(ps, str(p[1])) }
        push(fl2, field("Points (x y x y ...)", "pts", join(ps, " "), "text"))
    }
    push(fl2, field("X", "x", str(b["x"]), "num"))
    push(fl2, field("Y", "y", str(b["y"]), "num"))
    push(fl2, field("Angle (degrees)", "angle", str(b["angle"]), "num"))
    push(fl2, field("Start speed X", "vx", str(b["vx"]), "num"))
    push(fl2, field("Start speed Y", "vy", str(b["vy"]), "num"))
    push(fl2, field("Spin (deg/s)", "spin", str(b["spin"]), "num"))
    push(fl2, field("Fixed in place (Left / Right)", "static", yn(b["static"]), "bool"))
    push(fl2, field("Density", "density", str(b["density"]), "num"))
    push(fl2, field("Friction (0 - 2)", "friction", str(b["friction"]), "num"))
    push(fl2, field("Bounce (0 - 1)", "bounce", str(b["bounce"]), "num"))
    push(fl2, field("Colour (a - h or #RRGGBB)", "colour", b["colour"], "text"))
    pf = {"title": "Body: " + b["name"] + " (" + b["kind"] + ")", "fields": fl2, "sel": 0, "err": "", "joint": -1}
    mode = "props"
}

fn yn(b) {
    if b { return "yes" }
    return "no"
}

fn open_settings() {
    if state != "edit" { say("Reset first (R) to edit the scene") return nil }
    let fl = [field("Name", "name", scene["name"], "text"),
              field("About", "about", scene["about"], "text"),
              field("Gravity X", "gx", str(scene["gravity"][0]), "num"),
              field("Gravity Y (-9.8 = Earth)", "gy", str(scene["gravity"][1]), "num")]
    pf = {"title": "Scene settings", "fields": fl, "sel": 0, "err": "", "joint": -2}
    mode = "settings"
}

fn pf_key(k) {
    pf["err"] = ""
    let fl = pf["fields"]
    if k == "esc" { pf = nil mode = "edit" say("Cancelled") return nil }
    if k == "enter" { pf_apply() return nil }
    if k == "tab" or k == "down" { pf["sel"] = (pf["sel"] + 1) % len(fl) return nil }
    if k == "shift-tab" or k == "up" { pf["sel"] = (pf["sel"] + len(fl) - 1) % len(fl) return nil }
    let f = fl[pf["sel"]]
    if f["t"] == "bool" {
        if k == "left" or k == "right" or k == " " { if f["v"] == "yes" { f["v"] = "no" } else { f["v"] = "yes" } }
        return nil
    }
    let v = f["v"]
    if k == "backspace" { if len(v) > 0 { v = slice(v, 0, len(v) - 1) } }
    else if k == "ctrl-u" { v = "" }
    else if k == "ctrl-v" { v = v + str_trim(split(os_clip_get(), "\n")[0]) }
    else if len(k) == 1 and ord(k) >= 32 and len(v) < 120 { v = v + k }
    f["v"] = v
}

fn pf_get(key) {
    for f in pf["fields"] { if f["k"] == key { return f["v"] } }
    return ""
}

fn pf_apply() {
    let fl = pf["fields"]
    let idx = 0
    # numbers must be numbers
    for f in fl {
        if f["t"] == "num" {
            if to_num(f["v"]) == nil { pf["err"] = f["l"] + " needs a number." pf["sel"] = idx return nil }
        }
        idx = idx + 1
    }
    snap()
    if pf["joint"] == -2 {
        scene["name"] = str_trim(pf_get("name"))
        scene["about"] = str_trim(pf_get("about"))
        scene["gravity"] = [to_num(pf_get("gx")), to_num(pf_get("gy"))]
        pf = nil
        mode = "edit"
        changed()
        say("Scene settings saved")
        return nil
    }
    if pf["joint"] >= 0 {
        let j = scene["joints"][pf["joint"]]
        let keep = phys_copy(scene)
        j["length"] = max(0.05, to_num(pf_get("length")))
        if j["kind"] == "spring" {
            j["k"] = max(0.1, to_num(pf_get("k")))
            j["damp"] = max(0.0, min(3.0, to_num(pf_get("damp"))))
        }
        pf = nil
        mode = "edit"
        changed()
        say("Joint changed")
        return nil
    }
    let b = body_of(sel)
    let old = b["name"]
    let nn = str_trim(pf_get("name"))
    let bad = nil
    for f in fl {
        let key = f["k"]
        if f["t"] == "num" { b[key] = to_num(f["v"]) }
        else if key == "static" { b["static"] = f["v"] == "yes" }
        else if key == "colour" { b["colour"] = str_trim(f["v"]) }
        else if key == "pts" {
            let parts = split(str_trim(f["v"]), " ")
            let pts = []
            let q = 0
            let okp = true
            while q + 1 < len(parts) {
                let px = to_num(parts[q])
                let py = to_num(parts[q + 1])
                if px == nil or py == nil { okp = false }
                else { push(pts, [px, py]) }
                q = q + 2
            }
            if okp and len(pts) >= 3 { b["pts"] = pts } else { bad = "Points need at least 3 pairs of numbers." }
        }
    }
    if nn != old {
        for other in scene["bodies"] { if other["name"] == nn { bad = "There is already a body called " + nn } }
        b["name"] = nn
    }
    let probs = phys_check(scene)
    if bad == nil and len(probs) > 0 { bad = probs[0][1] }
    if bad != nil {
        scene = pop(undo_s, len(undo_s) - 1)
        sel = old
        pf["err"] = bad
        mode = "props"
        return nil
    }
    if nn != old {
        for j2 in scene["joints"] {
            if j2["a"] == old { j2["a"] = nn }
            if j2["b"] == old { j2["b"] = nn }
        }
        sel = nn
    }
    pf = nil
    mode = "edit"
    changed()
    say("Changed " + sel)
}

# ---------------------------------------------------------------- save, open, leave boxes ------
fn ask_leave(after) {
    lv = {"sel": 0, "after": after}
    mode = "leave"
}

fn leave_for(after) {
    if needs_save() { ask_leave(after) return true }
    return false
}

fn leave_choose(i) {
    let after = lv["after"]
    lv = nil
    mode = "edit"
    if i == 0 {
        if file == "" { open_save_box(after) return nil }
        if save_to(file) { if after == "new" { new_scene() return nil } if after == "open" { mode = "open" ptext = "" return nil } return "close" }
        return nil
    }
    if i == 1 {
        dirty = false
        lib_open = true
        if after == "new" { new_scene() return nil }
        if after == "open" { mode = "open" ptext = "" return nil }
        return "close"
    }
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

fn file_stem() {
    let nm = scene["name"]
    if nm == "" { nm = "scene" }
    let out = ""
    for c in lower(nm) {
        if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") { out = out + c }
        else if c == " " or c == "_" or c == "-" { out = out + "_" }
    }
    if out == "" { out = "scene" }
    return out
}

fn open_save_box(after) {
    let folder = my_dir()
    if not fs_isdir(folder) { os_try(fs_mkdir, [folder]) }
    if not fs_isdir(folder) { folder = "/home/" + os_user() }
    if not fs_isdir(folder) { folder = "/" }
    let name = file_stem() + ".qph"
    if file != "" { folder = dir_of(file) name = leaf_of(file) }
    sd = {"title": "Name your scene", "field": 1, "folder": folder, "name": name, "err": "", "confirm": false, "after": after, "fresh": true}
    mode = "saveas"
}

fn final_name() {
    let n = str_trim(sd["name"])
    if n == "" { return "" }
    if not str_ends(lower(n), ".qph") { n = n + ".qph" }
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
    if after == "new" { new_scene() }
    if after == "open" { mode = "open" ptext = "" }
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
    if sd["fresh"] and len(k) == 1 and ord(k) >= 32 { v = "" }
    sd["fresh"] = false
    if k == "backspace" { if len(v) > 0 { v = slice(v, 0, len(v) - 1) } }
    else if k == "ctrl-v" { v = v + str_trim(split(os_clip_get(), "\n")[0]) }
    else if k == "ctrl-u" { v = "" }
    else if len(k) == 1 and ord(k) >= 32 and len(v) < 120 { v = v + k }
    sd[key] = v
    return nil
}

fn open_box_key(k) {
    if k == "esc" { mode = "edit" say("Cancelled") return nil }
    if k == "enter" {
        let p = str_trim(ptext)
        mode = "edit"
        if p == "" { return nil }
        let lib_name = ""
        for nm in phys_lib() {
            if lower(nm) == lower(p) or lower(nm) == lower(p) + ".qph" { lib_name = nm }
        }
        if lib_name != "" { open_path("@physics/" + lib_name) return nil }
        if not str_starts(p, "/") and not str_starts(p, "@") { p = my_dir() + "/" + p }
        if not str_ends(lower(p), ".qph") and not fs_exists(p) { p = p + ".qph" }
        open_path(p)
        return nil
    }
    if k == "backspace" { if len(ptext) > 0 { ptext = slice(ptext, 0, len(ptext) - 1) } }
    else if k == "ctrl-v" { ptext = ptext + str_trim(split(os_clip_get(), "\n")[0]) }
    else if k == "ctrl-u" { ptext = "" }
    else if len(k) == 1 and ord(k) >= 32 and len(ptext) < 200 { ptext = ptext + k }
}

# ---------------------------------------------------------------- keys ------
fn on_key(k) {
    let lk = lower(k)
    if k == "esc" {
        if state == "run" { pause() return nil }
        if pend != nil { pend = nil say("Cancelled") return nil }
        if needs_save() { ask_leave("quit") return nil }
        return "close"
    }
    if k == "ctrl-s" { do_save() return nil }
    if k == "ctrl-p" { open_save_box("") return nil }
    if k == "ctrl-z" { do_undo() return nil }
    if k == "ctrl-y" { do_redo() return nil }
    if k == "ctrl-n" { if not leave_for("new") { new_scene() } return nil }
    if k == "ctrl-o" { if not leave_for("open") { mode = "open" ptext = "" } return nil }
    if k == "f1" or k == "?" { mode = "help" return nil }
    if k == "f2" { open_settings() return nil }
    if k == " " { toggle_play() return nil }
    if k == "." or lk == "n" { step_once() return nil }
    if lk == "r" { reset() return nil }
    if k == "enter" { open_props() return nil }
    if k == "delete" or k == "backspace" or lk == "x" { delete_selection() return nil }
    if lk == "d" { duplicate_selection() return nil }
    if lk == "f" { fit_view() return nil }
    if lk == "v" { show_vec = not show_vec say("Speed arrows: " + yes(show_vec)) return nil }
    if lk == "c" { show_con = not show_con say("Contact points: " + yes(show_con)) return nil }
    if lk == "g" { show_grid = not show_grid say("Grid: " + yes(show_grid)) return nil }
    if k == "+" or k == "=" { zoom_by(1.25) return nil }
    if k == "-" { zoom_by(0.8) return nil }
    if k == "[" { speed = max(0.1, round(speed / 1.5 * 100, 0) / 100) say("Speed " + str(speed) + "x") return nil }
    if k == "]" { speed = min(4.0, round(speed * 1.5 * 100, 0) / 100) say("Speed " + str(speed) + "x") return nil }
    if k == "left" { cx = cx - 40 / ppm return nil }
    if k == "right" { cx = cx + 40 / ppm return nil }
    if k == "up" { cy = cy + 40 / ppm return nil }
    if k == "down" { cy = cy - 40 / ppm return nil }
    if k == "tab" { pick_next(1) return nil }
    if k == "shift-tab" { pick_next(-1) return nil }
    let i = 0
    for tk in TOOL_KEYS {
        if k == tk { tool = i pend = nil say(TOOLS[i] + " tool") return nil }
        i = i + 1
    }
    return nil
}

fn pick_next(d) {
    let n = len(scene["bodies"])
    if n == 0 { return nil }
    let at = -1
    let i = 0
    for b in scene["bodies"] { if b["name"] == sel { at = i } i = i + 1 }
    at = (at + d + n) % n
    sel = scene["bodies"][at]["name"]
    sel_joint = -1
}

# ---------------------------------------------------------------- life cycle ------
fn init(args) {
    new_scene()
    if len(args) > 0 { open_path(args[0]) }
    else { say("New scene. Pick a tool (1 - 0), drag in the view to make things, then press Space.  F1 = help") }
    win_title("Physics Lab")
}

fn event(ev) {
    let t = ev["type"]
    if t == "key" {
        let k = ev["key"]
        if mode == "open" { open_box_key(k) return nil }
        if mode == "saveas" { return save_box_key(k) }
        if mode == "leave" { return leave_key(k) }
        if mode == "props" or mode == "settings" { pf_key(k) return nil }
        if mode == "help" { mode = "edit" return nil }
        return on_key(k)
    }
    if mode != "edit" { return nil }
    if t == "wheel" { if ev["delta"] < 0 { zoom_by(1.2) } else { zoom_by(0.83) } return nil }
    if t == "click" { on_click(ev["x"], ev["y"]) return nil }
    if t == "drag" { on_drag(ev["x"], ev["y"]) return nil }
    if t == "release" { on_release(ev["x"], ev["y"]) return nil }
    return nil
}

# ---------------------------------------------------------------- drawing ------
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

fn draw_buttons(t, w) {
    let names = ["Play", "Step", "Reset", "New", "Open", "Save", "Edit", "Scene", "Help"]
    let x = 1
    for nm in names {
        let label = " " + nm + " "
        if nm == "Play" and state == "run" { label = " Pause " }
        let bg = t["inactive"]
        if nm == "Play" and state == "run" { bg = t["ok"] }
        win_text(x, 1, label, t["fg"], bg)
        add_hot(x, 1, len(label), 1, "btn", nm)
        x = x + len(label) + 1
    }
    let tail = "state: " + state
    if state == "edit" { tail = "editing" }
    if state == "run" { tail = "RUNNING" }
    if state == "pause" { tail = "paused" }
    win_text(w - len(tail) - 2, 1, tail, t["accent"], t["panel"])
}

fn draw_tools(t, w) {
    win_text(1, 2, "Tool", t["dim"], t["panel"])
    let x = 6
    let i = 0
    for nm in TOOLS {
        let label = " " + TOOL_KEYS[i] + " " + nm + " "
        if i == tool { win_text(x, 2, label, t["selfg"], t["sel"]) }
        else { win_text(x, 2, label, t["fg"], t["inactive"]) }
        add_hot(x, 2, len(label), 1, "tool", i)
        x = x + len(label) + 1
        i = i + 1
    }
}

fn draw_view(t, w) {
    let vr = view_rows()
    if wid == 0 {
        win_rect(0, VY, w, vr, t["bg"])
        win_text(2, VY + 2, "This scene cannot be built: " + msg, t["err"], t["bg"])
        return nil
    }
    let o = {"cx": cx, "cy": cy, "ppm": ppm, "grid": show_grid, "vectors": show_vec, "contacts": show_con, "bg": t["bg"], "hi": "#FFFFFF"}
    if sel != "" { o["select"] = sel }
    if ghost != nil { o["ghost"] = ghost }
    phys_draw(wid, 0, VY, w, vr, o)
}

fn sel_text() {
    if sel_joint >= 0 and sel_joint < len(scene["joints"]) {
        let j = scene["joints"][sel_joint]
        return "Joint " + j["kind"] + ": " + j["a"] + " - " + j["b"] + "   length " + str(j["length"])
    }
    let b = body_of(sel)
    if b == nil { return "" }
    let d = b["kind"]
    if b["kind"] == "circle" { d = d + " r " + str(b["r"]) }
    if b["kind"] == "box" { d = d + " " + str(b["w"]) + " x " + str(b["h"]) }
    if b["static"] { d = d + " fixed" }
    return b["name"] + ": " + d + " at (" + str(r1(b["x"])) + ", " + str(r1(b["y"])) + ")   bounce " + str(b["bounce"]) + "  friction " + str(b["friction"]) + "  density " + str(b["density"])
}

fn draw_status(t, w, h) {
    let line = ""
    if wid > 0 {
        let st = phys_stats(wid)
        line = "t " + str(round(st["time"], 2)) + " s   bodies " + str(st["bodies"]) + "   joints " + str(st["joints"]) + "   contacts " + str(st["contacts"]) + "   energy " + str(round(st["energy"], 1)) + "   speed " + str(speed) + "x   gravity " + str(scene["gravity"][1])
    }
    win_text(1, h - 3, slice(line, 0, w - 2), t["fg"], t["panel"])
    let sl = sel_text()
    if sl != "" and w > 40 {
        win_text(max(1, w - len(sl) - 1), h - 3, slice(sl, 0, w - 2), t["accent"], t["panel"])
    }
    if len(line) + len(sl) + 4 > w { win_rect(0, h - 3, w, 1, t["panel"]) win_text(1, h - 3, slice(sl, 0, w - 2), t["accent"], t["panel"]) }
    if w >= 96 { win_text(0, h - 2, slice(" Space play  . step  R reset  Enter details  Del remove  D copy  V arrows  C contacts  [ ] speed  + - zoom  F fit  F1 help", 0, w), t["dim"], t["panel"]) }
    else { win_text(0, h - 2, slice(" Space play  R reset  Enter details  Del remove  F1 help", 0, w), t["dim"], t["panel"]) }
    win_rect(0, h - 1, w, 1, t["bg"])
    let nm = scene["name"]
    if file != "" { nm = leaf_of(file) }
    if nm == "" { nm = "scene" }
    if dirty { nm = nm + "*" }
    nm = " " + nm
    if len(nm) > floor(w / 2) { nm = slice(nm, 0, floor(w / 2) - 1) + "~" }
    win_text(0, h - 1, nm, t["fg"], t["bg"])
    if msg != "" {
        let nx = len(nm)
        win_text(nx, h - 1, " | ", t["dim"], t["bg"])
        nx = nx + 3
        if nx < w { win_text(nx, h - 1, slice(" " + msg + " ", 0, w - nx), t["selfg"], t["sel"]) }
    }
}

fn draw_props(t, w, h) {
    let fl = pf["fields"]
    let bw = min(w - 2, 66)
    let bh = len(fl) + 6
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
    frame(t, x, y, bw, bh, pf["title"])
    let i = 0
    for f in fl {
        win_text(x + 2, y + 2 + i, str_pad(f["l"], 30), t["dim"], t["bg"])
        draw_field(t, x + 33, y + 2 + i, bw - 36, f["v"], pf["sel"] == i)
        i = i + 1
    }
    if pf["err"] != "" { win_text(x + 2, y + bh - 3, slice(pf["err"], 0, bw - 4), t["err"], t["bg"]) }
    else { win_text(x + 2, y + bh - 3, slice("Tab / Up / Down = next   Enter = OK   Esc = cancel", 0, bw - 4), t["dim"], t["bg"]) }
}

fn draw_open_box(t, w, h) {
    let bw = min(w - 2, 70)
    let x = floor((w - bw) / 2)
    let y = max(0, floor(h / 2) - 4)
    frame(t, x, y, bw, 9, "Open a scene")
    win_text(x + 2, y + 2, slice("File name or path (a built-in scene name works too):", 0, bw - 4), t["fg"], t["bg"])
    draw_field(t, x + 2, y + 3, bw - 4, ptext, true)
    win_text(x + 2, y + 5, slice("Built-in: " + join(phys_lib(), " "), 0, bw - 4), t["dim"], t["bg"])
    win_text(x + 2, y + 7, "Enter = open   Esc = cancel", t["dim"], t["bg"])
}

fn draw_save_box(t, w, h) {
    let bw = min(w - 2, 64)
    let bh = 14
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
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
    win_text(x + 3, y + 9, "<  .qph  >", tf, tb)
    let fname = final_name()
    if fname == "" { fname = "(no name yet)" }
    let shown = fs_abs("/", str_trim(sd["folder"])) + "/" + fname
    win_text(x + 2, y + 11, slice("Saves as: " + shown, 0, iw), t["dim"], t["bg"])
    if sd["confirm"] { win_text(x + 2, y + 12, slice("That file exists. Replace it? (Y/N)", 0, iw), t["warn"], t["bg"]) }
    else if sd["err"] != "" { win_text(x + 2, y + 12, slice(sd["err"], 0, iw), t["err"], t["bg"]) }
    else { win_text(x + 2, y + 12, slice("Tab / Up / Down = field   Enter = save   Esc = cancel", 0, iw), t["dim"], t["bg"]) }
}

fn draw_leave(t, w, h) {
    let bw = min(w - 2, 58)
    let bh = 10
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
    frame(t, x, y, bw, bh, "Unsaved changes")
    let nm = "this scene"
    if file != "" { nm = leaf_of(file) }
    win_text(x + 2, y + 2, slice("Save the changes to " + nm + "?", 0, bw - 4), t["fg"], t["bg"])
    win_text(x + 2, y + 3, slice("Unsaved changes will be LOST if you leave", 0, bw - 4), t["warn"], t["bg"])
    win_text(x + 2, y + 4, slice("without saving.", 0, bw - 4), t["warn"], t["bg"])
    let labels = ["Save", "Don't save", "Cancel"]
    let total = 2
    for lb in labels { total = total + len(lb) + 4 }
    let bx = x + max(1, floor((bw - total) / 2))
    let i = 0
    for lb in labels {
        let txt = "  " + lb + "  "
        if i == lv["sel"] { win_text(bx, y + bh - 3, txt, t["selfg"], t["sel"]) }
        else { win_text(bx, y + bh - 3, txt, t["fg"], t["inactive"]) }
        bx = bx + len(lb) + 5
        i = i + 1
    }
    win_text(x + 2, y + 8, slice("S / D / C or Left, Right + Enter", 0, bw - 4), t["dim"], t["bg"])
}

let HELP = [
    "PHYSICS LAB - a 2D physics sandbox  (units: metres, seconds; gravity pulls down)",
    "",
    "MAKING A SCENE (while it is NOT running - the title bar says 'editing')",
    "  Pick a tool with the buttons or the number keys:   1 Select   2 Hand   3 Circle   4 Box   5 Triangle",
    "     6 Ground (a box that never moves)    7 Hinge    8 Rod    9 Rope    0 Spring",
    "  Circle / Box / Triangle / Ground:  click for a standard size, or DRAG to choose the size.",
    "  Hinge: click on a body to pin it to the world; click where TWO bodies overlap to join them.",
    "  Rod / Rope / Spring: click the first body, then the second (empty space = a fixed point).",
    "  Select: click a body to select it and drag it to move it. Click empty space and drag to scroll.",
    "  Enter = the selected body's details (size, position, speed, density, friction, bounce, colour ...).",
    "  Del = remove    D = copy    Tab = next body    Ctrl+Z / Ctrl+Y = undo / redo    F2 = gravity and scene name",
    "",
    "RUNNING   Space plays / pauses   . steps one frame   R puts everything back as it was saved",
    "  While it runs, drag a body with the Select tool to throw it around, or add new shapes with the shape tools.",
    "  [ ] slower / faster    V speed arrows    C contact points    G grid    energy shows in the status line",
    "VIEW      arrows scroll   + - or the mouse wheel zoom   F fits the whole scene   the Hand tool scrolls",
    "FILES     Ctrl+S save   Ctrl+P save as   Ctrl+O open   Ctrl+N new      (scenes are .qph text files in ~/physics)",
    "          Built-in scenes: open one by name (cradle, bridge, plinko ...). They are in the Open box's list.",
    "",
    "Press any key to close this help."
]

fn draw_help(t, w, h) {
    let bw = min(w - 2, 108)
    let bh = min(h - 2, len(HELP) + 2)
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
    frame(t, x, y, bw, bh, "Help")
    let i = 0
    while i < bh - 2 and i < len(HELP) {
        win_text(x + 2, y + 1 + i, slice(HELP[i], 0, bw - 4), t["fg"], t["bg"])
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
    let nm = scene["name"]
    if file != "" { nm = leaf_of(file) }
    let star = ""
    if dirty { star = "*" }
    win_text(0, 0, str_pad(" Physics Lab  -  " + nm + star, w), t["selfg"], t["sel"])
    draw_buttons(t, w)
    draw_tools(t, w)
    draw_view(t, w)
    draw_status(t, w, h)
    if mode == "open" { draw_open_box(t, w, h) }
    else if mode == "saveas" { draw_save_box(t, w, h) }
    else if mode == "leave" { draw_leave(t, w, h) }
    else if mode == "props" or mode == "settings" { draw_props(t, w, h) }
    else if mode == "help" { draw_help(t, w, h) }
}
