# name: Checkers
# icon: C
# group: GAMES
# version: 1.0
# size: 100x33
# desc: Checkers (draughts) against an engine (4 levels) or a friend - forced captures, multi-jumps, kings

# Board: 64 cells, index = row * 8 + col, row 0 is the top. Dark squares have (row + col) odd.
# Pieces: 1 = red man, 2 = red king, -1 = white man, -2 = white king (0 = empty).
# Red starts at the bottom and moves first. A move is [from, to, captured_squares, path].

let LEVELS = ["Easy", "Normal", "Hard", "Master"]
let LEVELD = [2, 4, 6, 10]
let CAPS = [1, 3, 6, 12]
let INF = 100000

let bd = []
let turn = 1
let sc = 0
let us = []
let DARK = []
let VALT = []
let DIRSL = []
let CEN = [0, 2, 4, 6, 6, 4, 2, 0]

# game state
let human = 1
let level = 2
let flip = false
let hist = []
let seen = []
let nps = []
let noprog = 0
let over = ""
let last = [-1, -1]
let sel = -1
let targets = []
let cursor = 45
let thinking = false
let hint_mode = false
let hint = nil
let msg = ""
let info = ""

# search state
let deadline = 0
let aborted = false
let nodes = 0
let s_depth = 0
let s_max = 0
let s_best = nil
let s_score = 0
let s_t0 = 0

fn build_tables() {
    DARK = []
    for sq in range(0, 64) {
        if (floor(sq / 8) + sq % 8) % 2 == 1 { push(DARK, sq) }
    }
    let kd = [[-1, -1], [-1, 1], [1, -1], [1, 1]]
    DIRSL = [kd, [[1, -1], [1, 1]], [], [[-1, -1], [-1, 1]], kd]
    VALT = [[], [], [], [], []]
    for i in range(0, 5) {
        for sq in range(0, 64) { push(VALT[i], 0) }
    }
    for sq in DARK {
        let r = floor(sq / 8)
        let c = sq % 8
        let rm = 100 + (7 - r) * 6 + floor(CEN[c] / 2)
        if r == 7 { rm = rm + 10 }
        let wm = 100 + r * 6 + floor(CEN[c] / 2)
        if r == 0 { wm = wm + 10 }
        let k = 170 + CEN[c] + CEN[r]
        VALT[3][sq] = rm
        VALT[4][sq] = k
        VALT[1][sq] = 0 - wm
        VALT[0][sq] = 0 - k
    }
}

fn setup_board() {
    bd = []
    for sq in range(0, 64) { push(bd, 0) }
    for sq in DARK {
        let r = floor(sq / 8)
        if r < 3 { bd[sq] = -1 }
        if r > 4 { bd[sq] = 1 }
    }
    sc = 0
    for sq in DARK { if bd[sq] != 0 { sc = sc + VALT[bd[sq] + 2][sq] } }
    turn = 1
    us = []
}

# ------------------------------------------------------------ move generation
fn has_sq(list, q) {
    for x in list { if x == q { return true } }
    return false
}

fn find_jumps(r, c, p, caps, path, out, from) {
    let found = false
    for d in DIRSL[p + 2] {
        let lr = r + 2 * d[0]
        let lc = c + 2 * d[1]
        if lr >= 0 and lr <= 7 and lc >= 0 and lc <= 7 {
            let ms = (r + d[0]) * 8 + c + d[1]
            let ls = lr * 8 + lc
            if bd[ms] * p < 0 and bd[ls] == 0 and not has_sq(caps, ms) {
                found = true
                let nc = caps + [ms]
                let np = path + [ls]
                let crowned = (p == 1 and lr == 0) or (p == -1 and lr == 7)
                let more = false
                if not crowned { more = find_jumps(lr, lc, p, nc, np, out, from) }
                if not more { push(out, [from, ls, nc, np]) }
            }
        }
    }
    return found
}

fn gen(s) {
    let jumps = []
    for sq in DARK {
        let p = bd[sq]
        if p * s > 0 {
            bd[sq] = 0
            find_jumps(floor(sq / 8), sq % 8, p, [], [], jumps, sq)
            bd[sq] = p
        }
    }
    if len(jumps) > 0 { return jumps }
    let steps = []
    for sq in DARK {
        let p = bd[sq]
        if p * s > 0 {
            let r = floor(sq / 8)
            let c = sq % 8
            for d in DIRSL[p + 2] {
                let nr = r + d[0]
                let nc = c + d[1]
                if nr >= 0 and nr <= 7 and nc >= 0 and nc <= 7 {
                    let ns = nr * 8 + nc
                    if bd[ns] == 0 { push(steps, [sq, ns, [], [ns]]) }
                }
            }
        }
    }
    return steps
}

fn make(m) {
    let from = m[0]
    let to = m[1]
    let p = bd[from]
    let np = p
    let r = floor(to / 8)
    if p == 1 and r == 0 { np = 2 }
    if p == -1 and r == 7 { np = -2 }
    let capp = []
    sc = sc - VALT[p + 2][from] + VALT[np + 2][to]
    for c in m[2] {
        let q = bd[c]
        push(capp, q)
        sc = sc - VALT[q + 2][c]
        bd[c] = 0
    }
    bd[from] = 0
    bd[to] = np
    push(us, [m, p, capp])
    turn = 0 - turn
}

fn unmake() {
    let e = pop(us)
    let m = e[0]
    let p = e[1]
    let capp = e[2]
    let from = m[0]
    let to = m[1]
    let np = bd[to]
    sc = sc + VALT[p + 2][from] - VALT[np + 2][to]
    bd[to] = 0
    bd[from] = p
    let i = 0
    for c in m[2] {
        bd[c] = capp[i]
        sc = sc + VALT[capp[i] + 2][c]
        i = i + 1
    }
    turn = 0 - turn
}

# ------------------------------------------------------------ search
fn nega(depth, alpha, beta, ply) {
    nodes = nodes + 1
    if nodes % 200 == 0 and os_clock() > deadline { aborted = true }
    if aborted { return 0 }
    let ms = gen(turn)
    if len(ms) == 0 { return ply - 20000 }
    if depth <= 0 and len(ms[0][2]) == 0 { return sc * turn }
    for m in ms {
        make(m)
        let v = 0 - nega(depth - 1, 0 - beta, 0 - alpha, ply + 1)
        unmake()
        if aborted { return 0 }
        if v >= beta { return v }
        if v > alpha { alpha = v }
    }
    return alpha
}

fn search_root(d) {
    let ms = gen(turn)
    if s_best != nil {
        let i = 0
        for m in ms {
            if m[0] == s_best[0] and m[1] == s_best[1] and len(m[2]) == len(s_best[2]) and i > 0 {
                let first = ms[i]
                ms[i] = ms[0]
                ms[0] = first
                break
            }
            i = i + 1
        }
    }
    let alpha = 0 - INF
    let best = nil
    for m in ms {
        make(m)
        let v = 0 - nega(d - 1, 0 - INF, 0 - alpha, 1)
        unmake()
        if aborted { return false }
        if best == nil or v > alpha {
            alpha = v
            best = m
        }
    }
    s_best = best
    s_score = alpha
    return true
}

# ------------------------------------------------------------ game logic
fn sqnum(sq) { return floor(sq / 8) * 4 + floor((sq % 8) / 2) + 1 }

fn notate(m) {
    let sep = "-"
    if len(m[2]) > 0 { sep = "x" }
    let s = str(sqnum(m[0]))
    for q in m[3] { s = s + sep + str(sqnum(q)) }
    return s
}

fn position_key() { return join(bd, ",") + "|" + str(turn) }

fn new_game() {
    cancel_search()
    setup_board()
    hist = []
    nps = []
    noprog = 0
    over = ""
    last = [-1, -1]
    sel = -1
    targets = []
    hint = nil
    seen = [position_key()]
    msg = ""
    info = ""
    cursor = 45
    if human == -1 { cursor = 18 }
    maybe_engine()
}

fn sfx(n) {
    if n == "move" { snd_tone([[330, 30, 70, "triangle"], [247, 40, 70, "triangle"]]) }
    else if n == "cap" { snd_tone([[200, 30, 90, "square"], [0, 10, 0, "sine"], [150, 60, 90, "noise"]]) }
    else if n == "king" { snd_tone([[659, 60, 80, "triangle"], [988, 120, 80, "triangle"]]) }
    else if n == "end" { snd_tone([[523, 120, 90, "triangle"], [392, 120, 90, "triangle"], [262, 300, 90, "triangle"]]) }
}

fn do_move(m) {
    let p = bd[m[0]]
    push(nps, noprog)
    push(hist, notate(m))
    if len(m[2]) > 0 or abs(p) == 1 { noprog = 0 } else { noprog = noprog + 1 }
    make(m)
    last = [m[0], m[1]]
    sel = -1
    targets = []
    hint = nil
    msg = ""
    push(seen, position_key())
    check_end()
    if over != "" { sfx("end") }
    else if len(m[2]) > 0 { sfx("cap") }
    else if (p == 1 and floor(m[1] / 8) == 0) or (p == -1 and floor(m[1] / 8) == 7) { sfx("king") }
    else { sfx("move") }
    maybe_engine()
}

fn undo_one() {
    if len(us) == 0 { return nil }
    unmake()
    pop(hist)
    pop(seen)
    noprog = pop(nps)
    over = ""
    if len(hist) > 0 { last = [-1, -1] }
    last = [-1, -1]
}

fn check_end() {
    let ms = gen(turn)
    if len(ms) == 0 {
        if turn == 1 { over = "White wins - Red has no moves" } else { over = "Red wins - White has no moves" }
        return nil
    }
    if noprog >= 80 { over = "Draw - 40 moves without progress" return nil }
    let k = seen[len(seen) - 1]
    let n = 0
    for x in seen { if x == k { n = n + 1 } }
    if n >= 3 { over = "Draw - position repeated 3 times" }
}

fn engine_turn() { return over == "" and human != 0 and turn != human }

fn maybe_engine() {
    if thinking or over != "" { return nil }
    if engine_turn() { engine_begin(false) }
}

fn cancel_search() {
    if thinking {
        thinking = false
        os_busy(false)
    }
}

fn engine_begin(hm) {
    hint_mode = hm
    let ms = gen(turn)
    if len(ms) == 0 { return nil }
    if len(ms) == 1 and not hm { do_move(ms[0]) return nil }
    if not hm and level == 1 and os_rand(100) < 30 {
        do_move(ms[os_rand(len(ms))])
        return nil
    }
    thinking = true
    s_best = nil
    s_score = 0
    s_depth = 1
    s_max = LEVELD[level - 1]
    if hm and s_max < 6 { s_max = 6 }
    nodes = 0
    s_t0 = os_clock()
    os_busy(true)
    info = "thinking"
}

fn finish_search() {
    thinking = false
    os_busy(false)
    let best = s_best
    if best == nil {
        let ms = gen(turn)
        if len(ms) > 0 { best = ms[0] }
    }
    if best == nil { return nil }
    info = "depth " + str(s_depth - 1) + ", " + str(nodes) + " positions"
    if hint_mode {
        hint = best
        msg = "Hint: " + notate(best)
    } else { do_move(best) }
}

fn tick() {
    if not thinking { return nil }
    let cap = CAPS[level - 1]
    if hint_mode { cap = 6 }
    let now = os_clock()
    if now - s_t0 > cap or s_depth > s_max { finish_search() return nil }
    deadline = now + 1.2
    if s_t0 + cap < deadline { deadline = s_t0 + cap }
    aborted = false
    let ok = search_root(s_depth)
    if ok { s_depth = s_depth + 1 } else { finish_search() }
    if abs(s_score) > 15000 and ok { finish_search() }
}

# ------------------------------------------------------------ input
fn human_turn() { return over == "" and not thinking and (human == 0 or turn == human) }

fn click_square(sq) {
    if over != "" or thinking { return nil }
    if not human_turn() { return nil }
    if sel != -1 {
        let cands = []
        for m in targets { if m[1] == sq { push(cands, m) } }
        if len(cands) > 0 { do_move(cands[0]) return nil }
    }
    if bd[sq] * turn > 0 {
        sel = sq
        targets = []
        let forced = false
        for m in gen(turn) {
            if m[0] == sq { push(targets, m) }
            if len(m[2]) > 0 { forced = true }
        }
        if len(targets) == 0 {
            if forced { msg = "You must capture - pick a piece that can jump" } else { msg = "That piece cannot move" }
        }
    } else { sel = -1 targets = [] }
}

fn do_undo() {
    cancel_search()
    if len(hist) == 0 { msg = "Nothing to undo" return nil }
    undo_one()
    if human != 0 and turn != human and len(hist) > 0 { undo_one() }
    sel = -1
    targets = []
    hint = nil
    msg = "Move taken back"
    maybe_engine()
}

fn cycle_level() {
    level = level + 1
    if level > 4 { level = 1 }
    msg = "Level: " + LEVELS[level - 1]
}

fn cycle_side() {
    if human == 1 { human = -1 flip = true }
    else if human == -1 { human = 0 flip = false }
    else { human = 1 flip = false }
    new_game()
    if human == 1 { msg = "You play Red" } else if human == -1 { msg = "You play White" } else { msg = "Two players" }
}

fn key_to_cursor(dx, dy) {
    let r = floor(cursor / 8)
    let c = cursor % 8
    if flip { dx = 0 - dx dy = 0 - dy }
    c = max(0, min(7, c + dx))
    r = max(0, min(7, r + dy))
    cursor = r * 8 + c
}

fn event(ev) {
    if ev["type"] == "click" { return on_click(ev["x"], ev["y"]) }
    if ev["type"] != "key" { return nil }
    let k = lower(ev["key"])
    if k == "esc" {
        if sel != -1 { sel = -1 targets = [] return nil }
        cancel_search()
        return "close"
    }
    if k == "ctrl-q" { cancel_search() return "close" }
    if k == "n" { new_game() }
    else if k == "u" { do_undo() }
    else if k == "f" { flip = not flip }
    else if k == "l" { cycle_level() }
    else if k == "s" { cycle_side() }
    else if k == "h" { if human_turn() { engine_begin(true) msg = "Thinking of a hint..." } }
    else if k == "q" { cancel_search() return "close" }
    else if k == "left" { key_to_cursor(-1, 0) }
    else if k == "right" { key_to_cursor(1, 0) }
    else if k == "up" { key_to_cursor(0, -1) }
    else if k == "down" { key_to_cursor(0, 1) }
    else if k == "enter" or k == " " { click_square(cursor) }
    return nil
}

let BX = 6
let BY = 2
let SW = 7
let SH = 3
let PX = 66
let PY = 2

fn on_click(x, y) {
    if x >= BX and x < BX + 8 * SW and y >= BY and y < BY + 8 * SH {
        let f = floor((x - BX) / SW)
        let r = floor((y - BY) / SH)
        if flip { f = 7 - f r = 7 - r }
        cursor = r * 8 + f
        click_square(cursor)
        return nil
    }
    if x >= PX and x < PX + 32 {
        let row = y - (PY + 12)
        if row == 0 { new_game() }
        else if row == 1 { do_undo() }
        else if row == 2 { flip = not flip }
        else if row == 3 { cycle_level() }
        else if row == 4 { cycle_side() }
        else if row == 5 { if human_turn() { engine_begin(true) msg = "Thinking of a hint..." } }
        else if row == 6 { cancel_search() return "close" }
    }
    return nil
}

# ------------------------------------------------------------ drawing
fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    win_rect(0, 0, w, h, t["bg"])
    if w < 90 or h < 28 {
        win_text(2, 2, "Checkers needs a window of at least 90 x 28 - this one is " + str(w) + " x " + str(h) + ".", t["warn"], t["bg"])
        win_text(2, 4, "Maximise the window (or Alt+Enter for full screen), then it appears. F12 exits.", t["fg"], t["bg"])
        return nil
    }
    let forced = false
    if human_turn() {
        for m in gen(turn) { if len(m[2]) > 0 { forced = true } }
    }
    for r in range(0, 8) {
        for f in range(0, 8) {
            let rr = r
            let ff = f
            if flip { rr = 7 - r ff = 7 - f }
            let sq = rr * 8 + ff
            let x = BX + f * SW
            let y = BY + r * SH
            let bg = "#AAAAAA"
            if (rr + ff) % 2 == 1 { bg = "#555555" }
            if last[0] == sq or last[1] == sq { bg = "#AAAA55" }
            if hint != nil and (hint[0] == sq or hint[1] == sq) { bg = "#FF55FF" }
            if sel == sq { bg = "#FFFF55" }
            let is_target = false
            for m in targets { if m[1] == sq { is_target = true } }
            if is_target { bg = "#55FF55" }
            win_rect(x, y, SW, SH, bg)
            let p = bd[sq]
            if p != 0 {
                let cbg = "#FF5555"
                let cfg = "#000000"
                if p < 0 { cbg = "#FFFFFF" }
                let label = " o "
                if abs(p) == 2 { label = " K " }
                win_text(x + 2, y + 1, label, cfg, cbg)
            } else if is_target { win_text(x + 3, y + 1, "•", "#005500", bg) }
            if cursor == sq {
                win_text(x, y + 1, "[", "#0000AA", bg)
                win_text(x + SW - 1, y + 1, "]", "#0000AA", bg)
            }
        }
    }
    for r in range(0, 8) {
        let n = 8 - r
        if flip { n = r + 1 }
        win_text(BX - 3, BY + r * SH + 1, str(n), t["accent"], t["bg"])
    }
    for f in range(0, 8) {
        let c = chr(97 + f)
        if flip { c = chr(97 + 7 - f) }
        win_text(BX + f * SW + 3, BY + 8 * SH, c, t["accent"], t["bg"])
    }
    win_text(PX, PY, "Q U I L L   C H E C K E R S", t["accent"], t["bg"])
    let st = ""
    if over != "" { st = over }
    else if thinking {
        st = "Engine is thinking" + str_rep(".", 1 + floor(os_clock() * 2) % 3)
    } else {
        let who = "Red"
        if turn == -1 { who = "White" }
        st = who + " to move"
        if forced { st = st + " - must capture" }
    }
    let sc2 = t["ok"]
    if over != "" { sc2 = t["warn"] }
    win_text(PX, PY + 2, slice(st, 0, 34), sc2, t["bg"])
    let sidename = "Two players"
    if human == 1 { sidename = "You: Red" }
    if human == -1 { sidename = "You: White" }
    win_text(PX, PY + 4, sidename + "     Level: " + LEVELS[level - 1], t["fg"], t["bg"])
    win_text(PX, PY + 5, slice(info, 0, 32), t["dim"], t["bg"])
    let m1 = msg
    let m2 = ""
    if len(msg) > 34 {
        let cutp = 34
        while cutp > 0 and slice(msg, cutp, cutp + 1) != " " { cutp = cutp - 1 }
        if cutp == 0 { cutp = 34 }
        m1 = slice(msg, 0, cutp)
        m2 = str_trim(slice(msg, cutp, cutp + 34))
    }
    win_text(PX, PY + 6, m1, t["warn"], t["bg"])
    if m2 != "" { win_text(PX, PY + 7, m2, t["warn"], t["bg"]) }
    let red = 0
    let wht = 0
    for sq in DARK {
        if bd[sq] > 0 { red = red + 1 }
        if bd[sq] < 0 { wht = wht + 1 }
    }
    win_text(PX, PY + 8, "Red " + str(red) + "   White " + str(wht), t["fg"], t["bg"])
    win_text(PX, PY + 9, "o = man   K = king", t["dim"], t["bg"])
    let btn = ["[N] New game", "[U] Undo move", "[F] Flip board", "[L] Level", "[S] Side / players", "[H] Hint", "[Q] Quit"]
    let i = 0
    for b in btn {
        win_text(PX, PY + 12 + i, " " + str_pad(b, 20), t["selfg"], t["sel"])
        i = i + 1
    }
    win_text(PX, PY + 20, "Click a piece, then a square.", t["dim"], t["bg"])
    win_text(PX, PY + 21, "Captures are compulsory.", t["dim"], t["bg"])
    let n = len(hist)
    let start = max(0, n - 12)
    if start % 2 == 1 { start = start - 1 }
    let line = 0
    let k = start
    while k < n and line < 6 {
        let tx = str_rjust(floor(k / 2) + 1, 3) + ". " + str_pad(hist[k], 11)
        if k + 1 < n { tx = tx + hist[k + 1] }
        win_text(PX, PY + 23 + line, tx, t["fg"], t["bg"])
        k = k + 2
        line = line + 1
    }
}

fn init(args) {
    build_tables()
    new_game()
    msg = "Welcome! You are Red and move first."
}
