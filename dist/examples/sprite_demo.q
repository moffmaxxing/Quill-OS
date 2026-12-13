# name: Sprite Demo
# icon: H
# version: 1.0
# size: 60x20
# desc: A hero walks with the arrow keys (uses the built-in sprites)

let hero = 0
let star = 0
let x = 10
let y = 6
let walking = false
let flip = false
let t0 = 0

fn load(name) {
    let info = sprite_text(sprite_lib_read(name))
    if not info["ok"] { return 0 }
    return info["id"]
}

fn init(args) {
    hero = load("hero.qsp")
    star = load("star.qsp")
    t0 = os_clock()
    win_title("Sprite Demo")
}

fn tick() { os_busy(true) }

fn event(ev) {
    if ev["type"] != "key" { return nil }
    let k = ev["key"]
    walking = true
    if k == "left" { x = max(0, x - 1) flip = true }
    else if k == "right" { x = x + 1 flip = false }
    else if k == "up" { y = max(1, y - 1) }
    else if k == "down" { y = y + 1 }
    else if k == "esc" { return "close" }
    else { walking = false }
    return nil
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    win_rect(0, 0, sz[0], sz[1], t["bg"])
    win_text(1, 0, "Arrow keys walk, Esc quits", t["dim"], t["bg"])
    let ms = floor((os_clock() - t0) * 1000)
    if hero > 0 {
        let what = "stand"
        if walking { what = "walk" }
        sprite_draw(hero, x, y, what, {"time": ms, "flip": flip, "bg": t["bg"]})
    }
    if star > 0 { sprite_draw(star, sz[0] - 10, 2, "twinkle", {"time": ms, "bg": t["bg"]}) }
    walking = false
}
