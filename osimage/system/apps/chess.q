# name: Chess
# icon: K
# group: GAMES
# version: 1.0
# size: 100x33
# desc: Chess against an engine (4 levels) or a friend - mouse or keyboard
# ===================================================================== ENGINE
# board: 120-square mailbox (21..98 are the real squares, 99 = off board). a8 = 21, h1 = 98.
# pieces: 1 pawn 2 knight 3 bishop 4 rook 5 queen 6 king; white = positive, black = negative.
let NOFF = [-21, -19, -12, -8, 8, 12, 19, 21]
let BOFF = [-11, -9, 9, 11]
let ROFF = [-10, -1, 1, 10]
let KOFF = [-11, -10, -9, -1, 1, 9, 10, 11]
let MAT = [0, 100, 320, 330, 500, 900, 20000]
let MATE = 30000
let INF = 100000

let PSTROWS = [
    [], 
    [0,0,0,0,0,0,0,0, 50,50,50,50,50,50,50,50, 10,10,20,30,30,20,10,10, 5,5,10,25,25,10,5,5, 0,0,0,20,20,0,0,0, 5,-5,-10,0,0,-10,-5,5, 5,10,10,-20,-20,10,10,5, 0,0,0,0,0,0,0,0],
    [-50,-40,-30,-30,-30,-30,-40,-50, -40,-20,0,0,0,0,-20,-40, -30,0,10,15,15,10,0,-30, -30,5,15,20,20,15,5,-30, -30,0,15,20,20,15,0,-30, -30,5,10,15,15,10,5,-30, -40,-20,0,5,5,0,-20,-40, -50,-40,-30,-30,-30,-30,-40,-50],
    [-20,-10,-10,-10,-10,-10,-10,-20, -10,0,0,0,0,0,0,-10, -10,0,5,10,10,5,0,-10, -10,5,5,10,10,5,5,-10, -10,0,10,10,10,10,0,-10, -10,10,10,10,10,10,10,-10, -10,5,0,0,0,0,5,-10, -20,-10,-10,-10,-10,-10,-10,-20],
    [0,0,0,0,0,0,0,0, 5,10,10,10,10,10,10,5, -5,0,0,0,0,0,0,-5, -5,0,0,0,0,0,0,-5, -5,0,0,0,0,0,0,-5, -5,0,0,0,0,0,0,-5, -5,0,0,0,0,0,0,-5, 0,0,0,5,5,0,0,0],
    [-20,-10,-10,-5,-5,-10,-10,-20, -10,0,0,0,0,0,0,-10, -10,0,5,5,5,5,0,-10, -5,0,5,5,5,5,0,-5, 0,0,5,5,5,5,0,-5, -10,5,5,5,5,5,0,-10, -10,0,5,0,0,0,0,-10, -20,-10,-10,-5,-5,-10,-10,-20],
    [-30,-40,-40,-50,-50,-40,-40,-30, -30,-40,-40,-50,-50,-40,-40,-30, -30,-40,-40,-50,-50,-40,-40,-30, -30,-40,-40,-50,-50,-40,-40,-30, -20,-30,-30,-40,-40,-30,-30,-20, -10,-20,-20,-20,-20,-20,-20,-10, 20,20,0,0,0,0,20,20, 20,30,10,0,0,10,30,20]
]

let SQS = []
let MIR = []
let PST = []
let bd = []
let side = 1
let cw = [1, 1, 1, 1]
let ep = -1
let half = 0
let ksq = [95, 25]
let score = 0
let us = []
let nodes = 0

fn init_tables() {
    SQS = []
    MIR = []
    let i = 0
    while i < 120 { push(MIR, 0) i = i + 1 }
    for r in range(0, 8) {
        for f in range(0, 8) {
            push(SQS, 21 + r * 10 + f)
            MIR[21 + r * 10 + f] = 21 + (7 - r) * 10 + f
        }
    }
    PST = [[]]
    for t in range(1, 7) {
        let arr = []
        let k = 0
        while k < 120 { push(arr, 0) k = k + 1 }
        for r in range(0, 8) {
            for f in range(0, 8) { arr[21 + r * 10 + f] = PSTROWS[t][r * 8 + f] }
        }
        push(PST, arr)
    }
}

fn val(p, sq) {
    if p > 0 { return MAT[p] + PST[p][sq] }
    return 0 - (MAT[0 - p] + PST[0 - p][MIR[sq]])
}

fn setup_start() {
    bd = []
    let i = 0
    while i < 120 { push(bd, 99) i = i + 1 }
    for sq in SQS { bd[sq] = 0 }
    let back = [4, 2, 3, 5, 6, 3, 2, 4]
    for f in range(0, 8) {
        bd[21 + f] = 0 - back[f]
        bd[31 + f] = -1
        bd[81 + f] = 1
        bd[91 + f] = back[f]
    }
    side = 1
    cw = [1, 1, 1, 1]
    ep = -1
    half = 0
    ksq = [95, 25]
    us = []
    recompute_score()
}

fn recompute_score() {
    score = 0
    for sq in SQS {
        if bd[sq] != 0 { score = score + val(bd[sq], sq) }
    }
}

# FEN -> position (used by the tests); returns true if it looked valid
fn load_fen(fen) {
    let parts = split(fen, " ")
    bd = []
    let i = 0
    while i < 120 { push(bd, 99) i = i + 1 }
    for sq in SQS { bd[sq] = 0 }
    let rows = split(parts[0], "/")
    let codes = {"p": 1, "n": 2, "b": 3, "r": 4, "q": 5, "k": 6}
    for r in range(0, 8) {
        let f = 0
        for c in rows[r] {
            if c >= "1" and c <= "8" { f = f + num(c) }
            else {
                let lc = lower(c)
                let v = codes[lc]
                if c == lc { v = 0 - v }
                bd[21 + r * 10 + f] = v
                if v == 6 { ksq[0] = 21 + r * 10 + f }
                if v == -6 { ksq[1] = 21 + r * 10 + f }
                f = f + 1
            }
        }
    }
    side = 1
    if parts[1] == "b" { side = -1 }
    cw = [0, 0, 0, 0]
    if str_find(parts[2], "K") >= 0 { cw[0] = 1 }
    if str_find(parts[2], "Q") >= 0 { cw[1] = 1 }
    if str_find(parts[2], "k") >= 0 { cw[2] = 1 }
    if str_find(parts[2], "q") >= 0 { cw[3] = 1 }
    ep = -1
    if len(parts) > 3 and parts[3] != "-" {
        let file = ord(parts[3][0]) - 97
        let rank = num(parts[3][1])
        ep = 21 + (8 - rank) * 10 + file
    }
    half = 0
    us = []
    recompute_score()
    return true
}

fn attacked(sq, by) {
    if by == 1 {
        if bd[sq + 9] == 1 or bd[sq + 11] == 1 { return true }
    } else {
        if bd[sq - 9] == -1 or bd[sq - 11] == -1 { return true }
    }
    let kn = 2 * by
    for d in NOFF { if bd[sq + d] == kn { return true } }
    let kg = 6 * by
    for d in KOFF { if bd[sq + d] == kg { return true } }
    let bq1 = 3 * by
    let bq2 = 5 * by
    for d in BOFF {
        let t = sq + d
        while bd[t] == 0 { t = t + d }
        if bd[t] == bq1 or bd[t] == bq2 { return true }
    }
    let rq1 = 4 * by
    for d in ROFF {
        let t = sq + d
        while bd[t] == 0 { t = t + d }
        if bd[t] == rq1 or bd[t] == bq2 { return true }
    }
    return false
}

fn in_check(s) {
    let k = ksq[0]
    if s == -1 { k = ksq[1] }
    return attacked(k, 0 - s)
}

# pseudo-legal moves for the side to move: [from, to, promotion, flag]
# flag: 0 normal, 1 double pawn push, 2 en passant, 3 castle king side, 4 castle queen side
fn gen(caps) {
    let mv = []
    let dir = -10 * side
    for sq in SQS {
        let p = bd[sq]
        if p * side > 0 {
            let a = abs(p)
            if a == 1 {
                let t = sq + dir
                let last = false
                if side == 1 and t < 29 { last = true }
                if side == -1 and t > 90 { last = true }
                if bd[t] == 0 and (not caps or last) {
                    if last {
                        for pr in [5, 4, 3, 2] { push(mv, [sq, t, pr, 0]) }
                    } else {
                        push(mv, [sq, t, 0, 0])
                        if not caps {
                            let start = false
                            if side == 1 and sq > 80 { start = true }
                            if side == -1 and sq < 39 { start = true }
                            if start and bd[t + dir] == 0 { push(mv, [sq, t + dir, 0, 1]) }
                        }
                    }
                }
                for dx in [-1, 1] {
                    let c = sq + dir + dx
                    let cp = bd[c]
                    if cp != 99 and cp * side < 0 {
                        if last {
                            for pr in [5, 4, 3, 2] { push(mv, [sq, c, pr, 0]) }
                        } else { push(mv, [sq, c, 0, 0]) }
                    } else if c == ep and cp == 0 {
                        push(mv, [sq, c, 0, 2])
                    }
                }
            }
            else if a == 2 or a == 6 {
                let offs = NOFF
                if a == 6 { offs = KOFF }
                for d in offs {
                    let t = sq + d
                    let tp = bd[t]
                    if tp == 0 { if not caps { push(mv, [sq, t, 0, 0]) } }
                    else if tp != 99 and tp * side < 0 { push(mv, [sq, t, 0, 0]) }
                }
                if a == 6 and not caps {
                    if side == 1 and sq == 95 {
                        if cw[0] == 1 and bd[96] == 0 and bd[97] == 0 and bd[98] == 4 {
                            if not attacked(95, -1) and not attacked(96, -1) and not attacked(97, -1) { push(mv, [95, 97, 0, 3]) }
                        }
                        if cw[1] == 1 and bd[94] == 0 and bd[93] == 0 and bd[92] == 0 and bd[91] == 4 {
                            if not attacked(95, -1) and not attacked(94, -1) and not attacked(93, -1) { push(mv, [95, 93, 0, 4]) }
                        }
                    }
                    if side == -1 and sq == 25 {
                        if cw[2] == 1 and bd[26] == 0 and bd[27] == 0 and bd[28] == -4 {
                            if not attacked(25, 1) and not attacked(26, 1) and not attacked(27, 1) { push(mv, [25, 27, 0, 3]) }
                        }
                        if cw[3] == 1 and bd[24] == 0 and bd[23] == 0 and bd[22] == 0 and bd[21] == -4 {
                            if not attacked(25, 1) and not attacked(24, 1) and not attacked(23, 1) { push(mv, [25, 23, 0, 4]) }
                        }
                    }
                }
            }
            else {
                let offs = ROFF
                if a == 3 { offs = BOFF }
                if a == 5 { offs = KOFF }
                for d in offs {
                    let t = sq + d
                    while bd[t] == 0 {
                        if not caps { push(mv, [sq, t, 0, 0]) }
                        t = t + d
                    }
                    let tp = bd[t]
                    if tp != 99 and tp * side < 0 { push(mv, [sq, t, 0, 0]) }
                }
            }
        }
    }
    return mv
}

fn make(m) {
    let f = m[0]
    let t = m[1]
    let pr = m[2]
    let fl = m[3]
    let p = bd[f]
    let cap = bd[t]
    push(us, [f, t, cap, p, ep, half, slice(cw, 0), fl, score])
    let np = p
    if pr != 0 { np = pr * side }
    bd[f] = 0
    bd[t] = np
    score = score - val(p, f) + val(np, t)
    if cap != 0 { score = score - val(cap, t) }
    if fl == 2 {
        let cs = t + 10 * side
        score = score - val(0 - side, cs)
        bd[cs] = 0
    }
    else if fl == 3 {
        bd[t + 1] = 0
        bd[t - 1] = 4 * side
        score = score - val(4 * side, t + 1) + val(4 * side, t - 1)
    }
    else if fl == 4 {
        bd[t - 2] = 0
        bd[t + 1] = 4 * side
        score = score - val(4 * side, t - 2) + val(4 * side, t + 1)
    }
    if p == 6 { ksq[0] = t cw[0] = 0 cw[1] = 0 }
    else if p == -6 { ksq[1] = t cw[2] = 0 cw[3] = 0 }
    if f == 91 or t == 91 { cw[1] = 0 }
    if f == 98 or t == 98 { cw[0] = 0 }
    if f == 21 or t == 21 { cw[3] = 0 }
    if f == 28 or t == 28 { cw[2] = 0 }
    if fl == 1 { ep = f - 10 * side } else { ep = -1 }
    if p == 1 or p == -1 or cap != 0 { half = 0 } else { half = half + 1 }
    side = 0 - side
}

fn unmake() {
    let r = pop(us)
    side = 0 - side
    let f = r[0]
    let t = r[1]
    let p = r[3]
    let fl = r[7]
    bd[f] = p
    bd[t] = r[2]
    ep = r[4]
    half = r[5]
    cw = r[6]
    score = r[8]
    if fl == 2 { bd[t + 10 * side] = 0 - side }
    else if fl == 3 { bd[t - 1] = 0 bd[t + 1] = 4 * side }
    else if fl == 4 { bd[t + 1] = 0 bd[t - 2] = 4 * side }
    if p == 6 { ksq[0] = f } else if p == -6 { ksq[1] = f }
}

# every legal move for the side to move
fn legal_moves() {
    let res = []
    let me = side
    for m in gen(false) {
        make(m)
        if not in_check(me) { push(res, m) }
        unmake()
    }
    return res
}

fn perft(d) {
    if d == 0 { return 1 }
    let n = 0
    let me = side
    for m in gen(false) {
        make(m)
        if not in_check(me) { n = n + perft(d - 1) }
        unmake()
    }
    return n
}

fn move_key(m) {
    let cp = abs(bd[m[1]])
    let k = 0
    if cp != 0 { k = 100 * cp - abs(bd[m[0]]) + 1000 }
    if m[2] != 0 { k = k + 900 }
    return 0 - k
}

fn order(mv) {
    return sort(mv, move_key)
}

fn evaluate() {
    return score * side
}

# ---- resumable alpha-beta (runs in slices so the screen stays alive) -----------------------------
# frame: [moves, index, alpha, beta, best, depth, legal, current, bestmove, started]
let fr = []
let have_ret = false
let retv = 0
let s_done = true
let s_best = nil
let s_score = 0
let s_base = 0
let QMIN = -4

fn search_start(depth) {
    fr = [[nil, 0, -INF, INF, -INF, depth, 0, nil, nil, false]]
    have_ret = false
    s_done = false
    s_best = nil
    s_score = 0
    s_base = len(us)
    nodes = 0
}

fn search_abort() {
    while len(us) > s_base { unmake() }
    fr = []
    s_done = true
}

# runs until the deadline; returns true when the search is finished
fn search_step(dl) {
    while os_clock() < dl {
        if have_ret {
            have_ret = false
            if len(fr) == 0 { s_done = true return true }
            let p = fr[len(fr) - 1]
            unmake()
            let v = 0 - retv
            if v > p[4] { p[4] = v p[8] = p[7] }
            if v > p[2] { p[2] = v }
            if p[2] >= p[3] { p[1] = len(p[0]) }
        }
        let f = fr[len(fr) - 1]
        if not f[9] {
            f[9] = true
            nodes = nodes + 1
            if f[5] <= 0 {
                let st = score * side
                f[4] = st
                if st >= f[3] or f[5] <= QMIN {
                    pop(fr)
                    retv = st
                    have_ret = true
                    if len(fr) == 0 { s_best = nil s_score = st s_done = true return true }
                    continue
                }
                if st > f[2] { f[2] = st }
                f[0] = order(gen(true))
            } else {
                f[0] = order(gen(false))
            }
            f[1] = 0
        }
        let pushed = false
        let me = side
        while f[1] < len(f[0]) and not pushed {
            let m = f[0][f[1]]
            f[1] = f[1] + 1
            make(m)
            if in_check(me) { unmake() }
            else {
                f[6] = f[6] + 1
                f[7] = m
                push(fr, [nil, 0, 0 - f[3], 0 - f[2], -INF, f[5] - 1, 0, nil, nil, false])
                pushed = true
            }
        }
        if not pushed {
            let v = f[4]
            if f[5] > 0 and f[6] == 0 {
                if in_check(side) { v = 0 - MATE + (len(us) - s_base) } else { v = 0 }
            }
            pop(fr)
            if len(fr) == 0 {
                s_best = f[8]
                s_score = v
                s_done = true
                return true
            }
            retv = v
            have_ret = true
        }
    }
    return false
}
init_tables()

# ===================================================================== GAME + SCREEN
let PL = [" ", "P", "N", "B", "R", "Q", "K"]
let LEVELS = ["Easy", "Normal", "Hard", "Master"]
let LEVELD = [0, 1, 2, 3, 4]
let CAPS = [0, 3, 6, 12, 25]

let view = []
let level = 2
let human = 1
let flip = false
let sel = -1
let targets = []
let cursor = 85
let last = [0, 0]
let hist = []
let played = []
let seen = []
let over = ""
let mode = "play"
let pend = nil
let thinking = false
let hint_mode = false
let hint = nil
let t0 = 0
let msg = ""
let info = ""

fn sqname(s) { return chr(97 + (s - 21) % 10) + str(8 - floor((s - 21) / 10)) }

fn position_key() { return join(bd, ",") + "|" + str(side) + "|" + join(cw, "") + "|" + str(ep) }

fn sync_view() { view = slice(bd, 0) }

fn notate(m) {
    if m[3] == 3 { return "O-O" }
    if m[3] == 4 { return "O-O-O" }
    let p = abs(bd[m[0]])
    let cap = bd[m[1]] != 0 or m[3] == 2
    let s = ""
    if p != 1 { s = PL[p] }
    else if cap { s = chr(97 + (m[0] - 21) % 10) }
    if cap { s = s + "x" }
    s = s + sqname(m[1])
    if m[2] != 0 { s = s + "=" + PL[m[2]] }
    return s
}

fn insufficient() {
    let minors = 0
    for sq in SQS {
        let a = abs(bd[sq])
        if a == 1 or a == 4 or a == 5 { return false }
        if a == 2 or a == 3 { minors = minors + 1 }
    }
    return minors <= 1
}

fn check_end() {
    let lm = legal_moves()
    if len(lm) == 0 {
        if in_check(side) {
            if side == 1 { over = "Checkmate - Black wins" } else { over = "Checkmate - White wins" }
        } else { over = "Stalemate - draw" }
        return nil
    }
    if half >= 100 { over = "Draw - 50 move rule" return nil }
    if insufficient() { over = "Draw - not enough pieces" return nil }
    let k = position_key()
    let n = 0
    for x in seen { if x == k { n = n + 1 } }
    if n >= 3 { over = "Draw - repeated 3 times" }
}

fn sfx(n) {
    if n == "move" { snd_tone([[330, 30, 70, "triangle"], [247, 40, 70, "triangle"]]) }
    else if n == "cap" { snd_tone([[200, 30, 90, "square"], [0, 10, 0, "sine"], [150, 60, 90, "noise"]]) }
    else if n == "check" { snd_tone([[880, 60, 80, "square"], [1175, 100, 80, "square"]]) }
    else if n == "end" { snd_tone([[523, 120, 90, "triangle"], [392, 120, 90, "triangle"], [262, 300, 90, "triangle"]]) }
}

fn do_move(m) {
    let text = notate(m)
    let was_cap = bd[m[1]] != 0 or m[3] == 2
    make(m)
    push(seen, position_key())
    last = [m[0], m[1]]
    hint = nil
    sel = -1
    targets = []
    check_end()
    if over == "" and in_check(side) { text = text + "+" }
    if over != "" and in_check(side) { text = text + "#" }
    push(hist, text)
    push(played, m)
    if over != "" { sfx("end") }
    else if in_check(side) { sfx("check") }
    else if was_cap { sfx("cap") }
    else { sfx("move") }
    sync_view()
    msg = ""
    maybe_engine()
}

fn undo_one() {
    if len(played) == 0 { return false }
    unmake()
    pop(played)
    pop(hist)
    pop(seen)
    over = ""
    if len(played) > 0 { let lm = played[len(played) - 1] last = [lm[0], lm[1]] } else { last = [0, 0] }
    return true
}

fn cancel_search() {
    if thinking {
        search_abort()
        thinking = false
        os_busy(false)
    }
}

fn new_game() {
    cancel_search()
    setup_start()
    seen = [position_key()]
    hist = []
    played = []
    over = ""
    sel = -1
    targets = []
    last = [0, 0]
    hint = nil
    mode = "play"
    pend = nil
    msg = "New game"
    info = ""
    sync_view()
    maybe_engine()
}

fn engine_turn() {
    if over != "" or human == 0 { return false }
    return side != human
}

fn maybe_engine() {
    if thinking or mode != "play" { return nil }
    if engine_turn() { engine_begin(false) }
}

fn engine_begin(hm) {
    hint_mode = hm
    if not hm and level == 1 and os_rand(100) < 35 {
        let lm = legal_moves()
        if len(lm) > 0 { do_move(lm[os_rand(len(lm))]) return nil }
    }
    thinking = true
    let d = LEVELD[level]
    if hm and d < 3 { d = 3 }
    search_start(d)
    t0 = os_clock()
    os_busy(true)
    info = "depth " + str(d)
}

fn finish_search() {
    let best = s_best
    if not s_done {
        best = fr[0][8]
        search_abort()
    }
    thinking = false
    os_busy(false)
    if best == nil {
        let lm = legal_moves()
        if len(lm) > 0 { best = lm[0] }
    }
    if best == nil { return nil }
    info = "searched " + str(nodes) + " positions, eval " + str(round(s_score / 100, 2))
    if hint_mode { hint = best msg = "Hint: " + sqname(best[0]) + " to " + sqname(best[1]) }
    else { do_move(best) }
}

fn tick() {
    if not thinking { return nil }
    let cap = CAPS[level]
    if hint_mode { cap = 10 }
    let fin = search_step(os_clock() + 0.4)
    if fin or os_clock() - t0 > cap { finish_search() }
}

# ---------------------------------------------------------------- input ------
fn human_turn() { return over == "" and not thinking and (human == 0 or side == human) }

fn click_square(sq) {
    if over != "" or thinking or mode != "play" { return nil }
    if not human_turn() { return nil }
    if sel != -1 {
        let cands = []
        for m in targets { if m[1] == sq { push(cands, m) } }
        if len(cands) > 0 {
            if cands[0][2] != 0 { mode = "promo" pend = cands msg = "Promote to: Q R B N" return nil }
            do_move(cands[0])
            return nil
        }
    }
    if bd[sq] * side > 0 {
        sel = sq
        targets = []
        for m in legal_moves() { if m[0] == sq { push(targets, m) } }
        if len(targets) == 0 { msg = "That piece cannot move" }
    } else { sel = -1 targets = [] }
}

fn promote(code) {
    if mode != "promo" { return nil }
    for m in pend {
        if m[2] == code {
            mode = "play"
            pend = nil
            do_move(m)
            return nil
        }
    }
}

fn do_undo() {
    cancel_search()
    if len(played) == 0 { msg = "Nothing to undo" return nil }
    undo_one()
    if human != 0 and side != human { undo_one() }
    sel = -1
    targets = []
    mode = "play"
    hint = nil
    sync_view()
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
    if human == 1 { msg = "You play White" } else if human == -1 { msg = "You play Black" } else { msg = "Two players" }
}

fn key_to_cursor(dx, dy) {
    let r = floor((cursor - 21) / 10)
    let f = (cursor - 21) % 10
    if flip { dx = 0 - dx dy = 0 - dy }
    f = max(0, min(7, f + dx))
    r = max(0, min(7, r + dy))
    cursor = 21 + r * 10 + f
}

fn event(ev) {
    if ev["type"] == "click" { return on_click(ev["x"], ev["y"]) }
    if ev["type"] != "key" { return nil }
    let k = lower(ev["key"])
    if mode == "promo" {
        if k == "q" { promote(5) } else if k == "r" { promote(4) } else if k == "b" { promote(3) }
        else if k == "n" { promote(2) }
        else if k == "esc" { mode = "play" pend = nil sel = -1 targets = [] msg = "" }
        return nil
    }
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

fn on_click(x, y) {
    if mode == "promo" {
        # promotion chips drawn at px.. py
        if y == PY + 2 and x >= PX and x < PX + 16 {
            let i = floor((x - PX) / 4)
            if i == 0 { promote(5) } else if i == 1 { promote(4) } else if i == 2 { promote(3) } else if i == 3 { promote(2) }
        }
        return nil
    }
    if x >= BX and x < BX + 8 * SW and y >= BY and y < BY + 8 * SH {
        let f = floor((x - BX) / SW)
        let r = floor((y - BY) / SH)
        if flip { f = 7 - f r = 7 - r }
        let sq = 21 + r * 10 + f
        cursor = sq
        click_square(sq)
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

# ---------------------------------------------------------------- drawing ------
let PX = 66
let PY = 2

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    win_rect(0, 0, w, h, t["bg"])
    if w < 90 or h < 28 {
        win_text(2, 2, "Chess needs a window of at least 90 x 28 - this one is " + str(w) + " x " + str(h) + ".", t["warn"], t["bg"])
        win_text(2, 4, "Maximise the window (or Alt+Enter for full screen), then it appears. F12 exits.", t["fg"], t["bg"])
        return nil
    }
    let lightsq = "#AAAAAA"
    let darksq = "#00AAAA"
    for r in range(0, 8) {
        for f in range(0, 8) {
            let rr = r
            let ff = f
            if flip { rr = 7 - r ff = 7 - f }
            let sq = 21 + rr * 10 + ff
            let x = BX + f * SW
            let y = BY + r * SH
            let bg = darksq
            if (rr + ff) % 2 == 0 { bg = lightsq }
            if last[0] == sq or last[1] == sq { bg = "#AAAA55" }
            if hint != nil and (hint[0] == sq or hint[1] == sq) { bg = "#FF55FF" }
            if sel == sq { bg = "#FFFF55" }
            let is_target = false
            for m in targets { if m[1] == sq { is_target = true } }
            if is_target { bg = "#55FF55" }
            let p = view[sq]
            if abs(p) == 6 and over == "" and ((p > 0 and side == 1) or (p < 0 and side == -1)) and in_check_view(p) { bg = "#FF5555" }
            win_rect(x, y, SW, SH, bg)
            if p != 0 {
                let cbg = "#FFFFFF"
                let cfg = "#000000"
                if p < 0 { cbg = "#000000" cfg = "#FFFFFF" }
                win_text(x + 2, y + 1, " " + PL[abs(p)] + " ", cfg, cbg)
            } else if is_target { win_text(x + 3, y + 1, "•", "#005500", bg) }
            if cursor == sq and mode == "play" {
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
    # side panel
    win_text(PX, PY, "Q U I L L   C H E S S", t["accent"], t["bg"])
    let st = ""
    if over != "" { st = over }
    else if thinking {
        let dots = str_rep(".", 1 + floor(os_clock() * 2) % 3)
        st = "Engine is thinking" + dots
    } else {
        let who = "White"
        if side == -1 { who = "Black" }
        st = who + " to move"
        if in_check(side) { st = st + " - CHECK" }
    }
    let sc = t["ok"]
    if over != "" { sc = t["warn"] }
    win_text(PX, PY + 2, st, sc, t["bg"])
    let sidename = "Two players"
    if human == 1 { sidename = "You: White" }
    if human == -1 { sidename = "You: Black" }
    win_text(PX, PY + 4, sidename + "     Level: " + LEVELS[level - 1], t["fg"], t["bg"])
    win_text(PX, PY + 5, slice(info, 0, 32), t["dim"], t["bg"])
    let m1 = msg
    let m2 = ""
    if len(msg) > 32 {
        let cutp = 32
        while cutp > 0 and slice(msg, cutp, cutp + 1) != " " { cutp = cutp - 1 }
        if cutp == 0 { cutp = 32 }
        m1 = slice(msg, 0, cutp)
        m2 = str_trim(slice(msg, cutp, cutp + 32))
    }
    win_text(PX, PY + 6, m1, t["warn"], t["bg"])
    if m2 != "" { win_text(PX, PY + 7, m2, t["warn"], t["bg"]) }
    if mode == "promo" {
        win_text(PX, PY + 1, "Promote the pawn to:", t["warn"], t["bg"])
        win_text(PX, PY + 2, " Q   R   B   N ", t["selfg"], t["sel"])
    }
    let btn = ["[N] New game", "[U] Undo move", "[F] Flip board", "[L] Level", "[S] Side / players", "[H] Hint", "[Q] Quit"]
    let i = 0
    for b in btn {
        win_text(PX, PY + 12 + i, " " + str_pad(b, 20), t["selfg"], t["sel"])
        i = i + 1
    }
    win_text(PX, PY + 20, "Click a piece, then a square.", t["dim"], t["bg"])
    win_text(PX, PY + 21, "Or arrow keys + Enter.", t["dim"], t["bg"])
    # move list
    let n = len(hist)
    let start = max(0, n - 12)
    if start % 2 == 1 { start = start - 1 }
    let line = 0
    let k = start
    while k < n and line < 6 {
        let tx = str_rjust(floor(k / 2) + 1, 3) + ". " + str_pad(hist[k], 9)
        if k + 1 < n { tx = tx + hist[k + 1] }
        win_text(PX, PY + 23 + line, tx, t["fg"], t["bg"])
        k = k + 2
        line = line + 1
    }
}

fn in_check_view(p) {
    # is the king shown on the board attacked? (only called when the engine is idle)
    if thinking { return false }
    if p > 0 { return side == 1 and in_check(1) }
    return side == -1 and in_check(-1)
}

fn init(args) {
    new_game()
    msg = "Welcome! You are White."
}
