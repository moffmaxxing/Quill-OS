# name: Model Demo
# icon: D
# version: 1.0
# size: 70x26
# desc: Turns a built-in 3D model; left / right pick another, space plays its animation, M changes the drawing mode

let names = []
let pick = 0
let mid = 0
let info = nil
let anim = ""
let t0 = 0
let mode = "solid"

fn load(i) {
    if mid > 0 { model_free(mid) mid = 0 }
    let r = model_text(model_lib_read(names[i]))
    if not r["ok"] { return nil }
    mid = r["id"]
    info = r
    anim = ""
    if len(r["animnames"]) > 0 { anim = r["animnames"][0] }
    t0 = os_clock()
    win_title("Model Demo - " + names[i])
}

fn init(args) {
    names = model_lib()
    load(0)
}

fn tick() { os_busy(true) }

fn event(ev) {
    if ev["type"] != "key" { return nil }
    let k = ev["key"]
    if k == "esc" { return "close" }
    if k == "left" { pick = (pick + len(names) - 1) % len(names) load(pick) }
    if k == "right" { pick = (pick + 1) % len(names) load(pick) }
    if k == "m" { if mode == "solid" { mode = "wire" } else { mode = "solid" } }
    if k == " " and info != nil and len(info["animnames"]) > 0 {
        let i = 0
        let n = 0
        for a in info["animnames"] { if a == anim { i = n } n = n + 1 }
        anim = info["animnames"][(i + 1) % len(info["animnames"])]
    }
    return nil
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    win_rect(0, 0, sz[0], sz[1], t["panel"])
    win_text(1, 0, "Left / Right: model   Space: animation   M: wire   Esc: quit", t["dim"], t["panel"])
    if mid > 0 {
        let ms = floor((os_clock() - t0) * 1000)
        model_draw(mid, 0, 1, sz[0], sz[1] - 2, {"ry": 30 + ms / 20, "rx": 15, "anim": anim, "time": ms, "mode": mode, "bg": t["panel"]})
    }
    win_text(1, sz[1] - 1, names[pick] + "   animation: " + anim, t["accent"], t["panel"])
}
