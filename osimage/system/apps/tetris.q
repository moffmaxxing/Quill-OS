# name: Tetris
# icon: T
# version: 1.0
# size: 100x33
# desc: Tetris - NES style Mode A (endless) and Mode B (25 lines, garbage heights 0-5)

# Controls: Left/Right move, Down soft drop, D rotate counter-clockwise, F rotate clockwise,
#           P pause, Esc back to the menu.
# Board: 10 x 20, index = row * 10 + col, row 0 is the top. 0 = empty, 1..7 = piece colour, 8 = garbage.
# Piece ids: 1 I, 2 O, 3 T, 4 S, 5 Z, 6 J, 7 L.

let COLS = ["#000000", "#55FFFF", "#FFFF55", "#FF55FF", "#55FF55", "#FF5555", "#5555FF", "#FFAA00", "#AAAAAA"]
let GRAV = [48, 43, 38, 33, 28, 23, 18, 13, 8, 6, 5, 5, 5, 4, 4, 4, 3, 3, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1]
let SCORES = [0, 40, 100, 300, 1200]
let STAT_ORDER = [3, 6, 5, 2, 4, 7, 1]
let ORI = []

let state = "menu"
let bd = []
let cur = 1
let nxt = 1
let rot = 0
let cx = 3
let cy = 0
let next_drop = 0
let clear_t = 0
let clear_rows = []
let score = 0
let lines = 0
let level = 0
let nextup = 10
let counts = [0, 0, 0, 0, 0, 0, 0]
let top_a = 0
let top_b = 0

# menu
let mode_b = false
let start_level = 0
let height = 0
let field = 0
let SAVE = ""

# ------------------------------------------------------------ pieces
# ------------------------------------------------------------ sound effects (silent when muted)
fn sfx(n) {
    if n == "move" { snd_tone([[300, 25, 60, "square"]]) }
    else if n == "rot" { snd_tone([[520, 25, 60, "square"]]) }
    else if n == "lock" { snd_tone([[130, 60, 90, "triangle"]]) }
    else if n == "line" { snd_tone([[523, 60, 80, "square"], [659, 60, 80, "square"], [784, 100, 80, "square"]]) }
    else if n == "tetris" { snd_tone([[523, 60, 90, "square"], [659, 60, 90, "square"], [784, 60, 90, "square"], [1047, 60, 90, "square"], [784, 60, 90, "square"], [1047, 200, 90, "square"]]) }
    else if n == "level" { snd_tone([[784, 70, 80, "triangle"], [988, 70, 80, "triangle"], [1175, 140, 80, "triangle"]]) }
    else if n == "over" { snd_tone([[392, 140, 90, "square"], [330, 140, 90, "square"], [262, 140, 90, "square"], [196, 400, 90, "square"]]) }
    else if n == "win" { snd_tone([[523, 100, 90, "triangle"], [659, 100, 90, "triangle"], [784, 100, 90, "triangle"], [1047, 350, 90, "triangle"]]) }
}

fn rot_cw(cells, n) {
    let out = []
    for c in cells { push(out, [c[1], n - 1 - c[0]]) }
    return out
}

fn four(c0) {
    let a = rot_cw(c0, 3)
    let b = rot_cw(a, 3)
    let d = rot_cw(b, 3)
    return [c0, a, b, d]
}

fn build_pieces() {
    ORI = [[]]
    push(ORI, [[[1, 0], [1, 1], [1, 2], [1, 3]], [[0, 2], [1, 2], [2, 2], [3, 2]]])
    push(ORI, [[[0, 0], [0, 1], [1, 0], [1, 1]]])
    push(ORI, four([[0, 0], [0, 1], [0, 2], [1, 1]]))
    push(ORI, [[[0, 1], [0, 2], [1, 0], [1, 1]], [[0, 0], [1, 0], [1, 1], [2, 1]]])
    push(ORI, [[[0, 0], [0, 1], [1, 1], [1, 2]], [[0, 1], [1, 0], [1, 1], [2, 0]]])
    push(ORI, four([[0, 0], [0, 1], [0, 2], [1, 2]]))
    push(ORI, four([[0, 0], [0, 1], [0, 2], [1, 0]]))
}

fn pick(prev) {
    let i = os_rand(8)
    if i == 7 or i + 1 == prev { i = os_rand(7) }
    return i + 1
}

fn collides(p, r, x, y) {
    for c in ORI[p][r] {
        let rr = y + c[0]
        let cc = x + c[1]
        if cc < 0 or cc > 9 or rr > 19 { return true }
        if rr >= 0 and bd[rr * 10 + cc] != 0 { return true }
    }
    return false
}

fn grav() {
    let i = level
    if i > 29 { i = 29 }
    return GRAV[i] / 60
}

fn zpad(n, w) {
    let s = str(n)
    while len(s) < w { s = "0" + s }
    return s
}

fn set_run(on) {
    if on { os_busy(2) } else { os_busy(false) }
}

# ------------------------------------------------------------ saving the best scores
fn load_top() {
    SAVE = "/home/" + os_user() + "/tetris.sav"
    let r = os_try(fs_read, [SAVE])
    if r["ok"] {
        let parts = split(str_trim(r["value"]), " ")
        if len(parts) >= 2 {
            let a = os_try(num, [parts[0]])
            let b = os_try(num, [parts[1]])
            if a["ok"] { top_a = a["value"] }
            if b["ok"] { top_b = b["value"] }
        }
    }
}

fn save_top() {
    os_try(fs_write, [SAVE, str(top_a) + " " + str(top_b) + "\n"])
}

# ------------------------------------------------------------ game logic
fn spawn() {
    cur = nxt
    nxt = pick(cur)
    rot = 0
    cx = 3
    if cur == 2 { cx = 4 }
    let mn = 9
    for c in ORI[cur][0] {
        if c[0] < mn { mn = c[0] }
    }
    cy = 0 - mn
    counts[cur - 1] = counts[cur - 1] + 1
    next_drop = os_clock() + grav()
    if collides(cur, rot, cx, cy) { end_game(false) }
}

fn make_garbage(hh) {
    let rows = hh * 3
    for r in range(20 - rows, 20) {
        let filled = 0
        for c in range(0, 10) {
            if os_rand(2) == 1 {
                bd[r * 10 + c] = 8
                filled = filled + 1
            }
        }
        if filled == 10 { bd[r * 10 + os_rand(10)] = 0 }
    }
}

fn start_game() {
    bd = []
    for i in range(0, 200) { push(bd, 0) }
    score = 0
    lines = 0
    level = start_level
    nextup = min(start_level * 10 + 10, max(100, start_level * 10 - 50))
    counts = [0, 0, 0, 0, 0, 0, 0]
    clear_rows = []
    if mode_b { make_garbage(height) }
    nxt = pick(0)
    state = "play"
    set_run(true)
    spawn()
}

fn end_game(won) {
    if won { state = "win" sfx("win") } else { state = "over" sfx("over") }
    set_run(false)
    if mode_b {
        if score > top_b { top_b = score }
    } else {
        if score > top_a { top_a = score }
    }
    save_top()
}

fn try_move(dx, dy) {
    if collides(cur, rot, cx + dx, cy + dy) { return false }
    cx = cx + dx
    cy = cy + dy
    if dx != 0 { sfx("move") }
    return true
}

fn rotate(dir) {
    let n = len(ORI[cur])
    if n == 1 { return nil }
    let nr = (rot + dir + n) % n
    if not collides(cur, nr, cx, cy) { rot = nr sfx("rot") }
}

fn lock_piece() {
    for c in ORI[cur][rot] {
        let rr = cy + c[0]
        let cc = cx + c[1]
        if rr >= 0 { bd[rr * 10 + cc] = cur }
    }
    let full = []
    for r in range(0, 20) {
        let f = true
        for c in range(0, 10) {
            if bd[r * 10 + c] == 0 { f = false }
        }
        if f { push(full, r) }
    }
    if len(full) > 0 {
        clear_rows = full
        state = "clear"
        clear_t = os_clock() + 0.5
        if len(full) >= 4 { sfx("tetris") } else { sfx("line") }
    } else { sfx("lock") spawn() }
}

fn has_row(r) {
    for x in clear_rows { if x == r { return true } }
    return false
}

fn finish_clear() {
    let nb = []
    for r in range(0, 20) {
        if not has_row(r) { nb = nb + slice(bd, r * 10, r * 10 + 10) }
    }
    let k = len(clear_rows)
    let pad = []
    for i in range(0, k * 10) { push(pad, 0) }
    bd = pad + nb
    clear_rows = []
    score = score + SCORES[k] * (level + 1)
    lines = lines + k
    if mode_b {
        if lines >= 25 {
            end_game(true)
            return nil
        }
    } else {
        while lines >= nextup {
            level = level + 1
            nextup = nextup + 10
            sfx("level")
        }
    }
    state = "play"
    spawn()
}

fn soft_drop() {
    if state != "play" { return nil }
    if try_move(0, 1) {
        score = score + 1
        next_drop = os_clock() + grav()
    } else { lock_piece() }
}

fn tick() {
    let now = os_clock()
    if state == "play" {
        let n = 0
        while now >= next_drop and n < 5 and state == "play" {
            n = n + 1
            if try_move(0, 1) { next_drop = next_drop + grav() } else { lock_piece() }
        }
        if state == "play" and next_drop < now - 0.5 { next_drop = now }
    } else if state == "clear" {
        if now >= clear_t { finish_clear() }
    }
}

# ------------------------------------------------------------ input
fn fields() {
    if mode_b { return ["mode", "level", "height", "start"] }
    return ["mode", "level", "start"]
}

fn cur_field() {
    let f = fields()
    if field >= len(f) { field = len(f) - 1 }
    return f[field]
}

fn change(dir) {
    let f = cur_field()
    if f == "mode" { mode_b = not mode_b }
    else if f == "level" { start_level = max(0, min(9, start_level + dir)) }
    else if f == "height" { height = max(0, min(5, height + dir)) }
}

fn menu_key(k) {
    if k == "esc" { return "close" }
    if k == "up" { field = max(0, field - 1) }
    else if k == "down" { field = min(len(fields()) - 1, field + 1) }
    else if k == "left" { change(-1) }
    else if k == "right" { change(1) }
    else if k == "a" { mode_b = false }
    else if k == "b" { mode_b = true }
    else if k == "enter" or k == " " {
        if cur_field() == "start" { start_game() } else { field = min(len(fields()) - 1, field + 1) }
    }
    else if len(k) == 1 and ord(k) >= 48 and ord(k) <= 57 {
        let d = ord(k) - 48
        let f = cur_field()
        if f == "height" { if d <= 5 { height = d } }
        else { start_level = d }
    }
    return nil
}

fn to_menu() {
    state = "menu"
    set_run(false)
}

fn event(ev) {
    if ev["type"] == "click" { return on_click(ev["x"], ev["y"]) }
    if ev["type"] != "key" { return nil }
    let k = lower(ev["key"])
    if state == "menu" { return menu_key(k) }
    if state == "over" or state == "win" {
        if k == "enter" or k == "r" or k == " " { start_game() }
        else if k == "esc" or k == "m" { to_menu() }
        return nil
    }
    if k == "esc" { to_menu() return nil }
    if state == "paused" {
        if k == "p" {
            state = "play"
            next_drop = os_clock() + grav()
            set_run(true)
        }
        return nil
    }
    if state != "play" { return nil }
    if k == "left" { try_move(-1, 0) }
    else if k == "right" { try_move(1, 0) }
    else if k == "down" { soft_drop() }
    else if k == "d" { rotate(-1) }
    else if k == "f" { rotate(1) }
    else if k == "p" {
        state = "paused"
        set_run(false)
    }
    return nil
}

let MX = 0
let MODE_Y = 11
let LEVEL_Y = 14
let HEIGHT_Y = 17

fn start_y() {
    if mode_b { return 20 }
    return 17
}

fn on_click(x, y) {
    if state != "menu" { return nil }
    let sz = win_size()
    let vx = floor(sz[0] / 2) - 18
    if y >= MODE_Y and y <= MODE_Y + 1 {
        field = 0
        if x >= vx + 20 { mode_b = true } else { mode_b = false }
    }
    else if y >= LEVEL_Y and y <= LEVEL_Y + 1 {
        field = 1
        let i = floor((x - vx) / 3)
        if i >= 0 and i <= 9 { start_level = i }
    }
    else if mode_b and y >= HEIGHT_Y and y <= HEIGHT_Y + 1 {
        field = 2
        let i = floor((x - vx) / 3)
        if i >= 0 and i <= 5 { height = i }
    }
    else if y >= start_y() and y <= start_y() + 1 {
        field = len(fields()) - 1
        start_game()
    }
    return nil
}

# ------------------------------------------------------------ drawing
let GLYPH_T = ["XXX", ".X.", ".X.", ".X.", ".X."]
let GLYPH_E = ["XXX", "X..", "XX.", "X..", "XXX"]
let GLYPH_R = ["XX.", "X.X", "XX.", "X.X", "X.X"]
let GLYPH_I = ["XXX", ".X.", ".X.", ".X.", "XXX"]
let GLYPH_S = ["XXX", "X..", "XXX", "..X", "XXX"]

fn draw_glyph(g, x, y, col) {
    for r in range(0, 5) {
        for c in range(0, 3) {
            if slice(g[r], c, c + 1) == "X" { win_rect(x + c * 2, y + r, 2, 1, col) }
        }
    }
}

fn draw_title(w) {
    let x = floor((w - 46) / 2)
    draw_glyph(GLYPH_T, x, 2, COLS[5])
    draw_glyph(GLYPH_E, x + 8, 2, COLS[7])
    draw_glyph(GLYPH_T, x + 16, 2, COLS[2])
    draw_glyph(GLYPH_R, x + 24, 2, COLS[4])
    draw_glyph(GLYPH_I, x + 32, 2, COLS[1])
    draw_glyph(GLYPH_S, x + 40, 2, COLS[3])
}

fn draw_menu(t, w, h) {
    draw_title(w)
    let vx = floor(w / 2) - 18
    let lx = vx - 10
    let f = cur_field()
    let mk = " "
    win_text(lx, MODE_Y, "MODE", t["fg"], t["bg"])
    if f == "mode" { win_text(lx - 2, MODE_Y, ">", t["warn"], t["bg"]) }
    let fgA = t["fg"]
    let bgA = t["bg"]
    let fgB = t["fg"]
    let bgB = t["bg"]
    if not mode_b { fgA = t["selfg"] bgA = t["sel"] } else { fgB = t["selfg"] bgB = t["sel"] }
    win_text(vx, MODE_Y, " A-TYPE  endless   ", fgA, bgA)
    win_text(vx + 20, MODE_Y, " B-TYPE  25 lines  ", fgB, bgB)
    win_text(lx, LEVEL_Y, "LEVEL", t["fg"], t["bg"])
    if f == "level" { win_text(lx - 2, LEVEL_Y, ">", t["warn"], t["bg"]) }
    for i in range(0, 10) {
        let fg = t["fg"]
        let bg = t["bg"]
        if i == start_level { fg = t["selfg"] bg = t["sel"] }
        win_text(vx + i * 3, LEVEL_Y, " " + str(i) + " ", fg, bg)
    }
    if mode_b {
        win_text(lx, HEIGHT_Y, "HEIGHT", t["fg"], t["bg"])
        if f == "height" { win_text(lx - 2, HEIGHT_Y, ">", t["warn"], t["bg"]) }
        for i in range(0, 6) {
            let fg = t["fg"]
            let bg = t["bg"]
            if i == height { fg = t["selfg"] bg = t["sel"] }
            win_text(vx + i * 3, HEIGHT_Y, " " + str(i) + " ", fg, bg)
        }
    }
    let sy = start_y()
    if f == "start" { win_text(lx - 2, sy, ">", t["warn"], t["bg"]) }
    win_text(vx, sy, "   START GAME   ", t["titlefg"], t["accent"])
    let y = sy + 3
    if mode_b {
        win_text(vx, y, "Mode B: clear 25 lines. Height H starts the board", t["dim"], t["bg"])
        win_text(vx, y + 1, "with H x 3 rows of random blocks to dig through.", t["dim"], t["bg"])
    } else {
        win_text(vx, y, "Mode A: play until you top out. The level rises", t["dim"], t["bg"])
        win_text(vx, y + 1, "every 10 lines and the pieces fall faster.", t["dim"], t["bg"])
    }
    win_text(vx, y + 3, "Up/Down choose   Left/Right change   Enter start", t["fg"], t["bg"])
    win_text(vx, y + 4, "Keys 0-9 set the level   A / B switch mode", t["fg"], t["bg"])
    win_text(vx, y + 5, "In game: Left/Right move   Down soft drop", t["fg"], t["bg"])
    win_text(vx, y + 6, "D rotate left   F rotate right   P pause   Esc menu", t["fg"], t["bg"])
    win_text(vx, y + 8, "TOP A " + zpad(top_a, 6) + "     TOP B " + zpad(top_b, 6), t["accent"], t["bg"])
}

fn draw_cell(x, y, p, flash) {
    let col = COLS[p]
    if flash { col = "#FFFFFF" }
    win_rect(x, y, 2, 1, col)
    win_text(x, y, "[]", "#000000", col)
}

fn draw_mini(p, x, y) {
    for c in ORI[p][0] {
        win_rect(x + c[1] * 2, y + c[0], 2, 1, COLS[p])
        win_text(x + c[1] * 2, y + c[0], "[]", "#000000", COLS[p])
    }
}

fn draw_game(t, w, h) {
    let bx = floor((w - 20) / 2)
    let by = 2
    win_text(bx, 0, "T E T R I S", t["accent"], t["bg"])
    win_rect(bx - 1, by - 1, 22, 22, "#AAAAAA")
    win_rect(bx, by, 20, 20, "#000000")
    let shown = state != "paused"
    if shown {
        let phase = false
        if state == "clear" { phase = floor((os_clock() - (clear_t - 0.5)) / 0.08) % 2 == 0 }
        for r in range(0, 20) {
            let flash = state == "clear" and phase and has_row(r)
            for c in range(0, 10) {
                let p = bd[r * 10 + c]
                if p != 0 { draw_cell(bx + c * 2, by + r, p, flash) }
            }
        }
        if state == "play" {
            for c in ORI[cur][rot] {
                let rr = cy + c[0]
                if rr >= 0 { draw_cell(bx + (cx + c[1]) * 2, by + rr, cur, false) }
            }
        }
    } else {
        win_text(bx + 7, by + 9, "PAUSED", t["warn"], "#000000")
        win_text(bx + 3, by + 11, "P to continue", t["fg"], "#000000")
    }
    if state == "over" {
        win_rect(bx + 1, by + 7, 18, 5, "#000000")
        win_text(bx + 5, by + 8, "GAME  OVER", "#FF5555", "#000000")
        win_text(bx + 2, by + 10, "Enter retry  Esc menu", t["fg"], "#000000")
    }
    if state == "win" {
        win_rect(bx + 1, by + 7, 18, 5, "#000000")
        win_text(bx + 5, by + 8, "25 LINES!", "#55FF55", "#000000")
        win_text(bx + 2, by + 10, "Enter again  Esc menu", t["fg"], "#000000")
    }
    # statistics panel (left)
    let lx = bx - 27
    win_text(lx, by, "STATISTICS", t["accent"], t["bg"])
    let i = 0
    for p in STAT_ORDER {
        let y = by + 2 + i * 3
        draw_mini(p, lx, y)
        win_text(lx + 12, y + 1, zpad(counts[p - 1], 3), t["fg"], t["bg"])
        i = i + 1
    }
    # score panel (right)
    let rx = bx + 24
    let tp = top_a
    let mname = "MODE A"
    if mode_b { tp = top_b mname = "MODE B" }
    win_text(rx, by, mname, t["accent"], t["bg"])
    win_text(rx, by + 2, "TOP    " + zpad(tp, 6), t["fg"], t["bg"])
    win_text(rx, by + 3, "SCORE  " + zpad(score, 6), t["fg"], t["bg"])
    if mode_b {
        win_text(rx, by + 5, "LINES LEFT " + zpad(max(0, 25 - lines), 2), t["fg"], t["bg"])
        win_text(rx, by + 6, "HEIGHT " + str(height), t["fg"], t["bg"])
    } else {
        win_text(rx, by + 5, "LINES  " + zpad(lines, 3), t["fg"], t["bg"])
    }
    win_text(rx, by + 7, "LEVEL  " + zpad(level, 2), t["fg"], t["bg"])
    win_text(rx, by + 9, "NEXT", t["accent"], t["bg"])
    win_rect(rx, by + 10, 12, 6, "#000000")
    if state != "paused" {
        let nx = rx + 2
        if nxt == 2 { nx = rx + 4 }
        if nxt == 1 { nx = rx + 2 }
        draw_mini(nxt, nx, by + 12)
    }
    win_text(rx, by + 17, "Left/Right  move", t["dim"], t["bg"])
    win_text(rx, by + 18, "Down        soft drop", t["dim"], t["bg"])
    win_text(rx, by + 19, "D / F       rotate", t["dim"], t["bg"])
    win_text(rx, by + 20, "P pause  Esc menu", t["dim"], t["bg"])
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    win_rect(0, 0, w, h, t["bg"])
    if w < 80 or h < 24 {
        win_text(2, 2, "Tetris needs a window of at least 80 x 24 - this one is " + str(w) + " x " + str(h) + ".", t["warn"], t["bg"])
        win_text(2, 4, "Maximise the window (or Alt+Enter for full screen). F12 exits.", t["fg"], t["bg"])
        return nil
    }
    if state == "menu" { draw_menu(t, w, h) } else { draw_game(t, w, h) }
}

fn init(args) {
    build_pieces()
    load_top()
    state = "menu"
    set_run(false)
}
