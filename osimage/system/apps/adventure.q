# name: Adventure
# icon: A
# group: GAMES
# version: 1.0
# size: 100x33
# desc: Adventure - find keys, open the castles, slay dragons and bring the chalice home
#
# An original re-creation of the classic "carry one thing at a time" adventure idea:
# a world of 20 screens, three castles with locked gates, three dragons, a thieving bat,
# a sword, a bridge, a magnet and a chalice. Everything here (map, art, code) is new.
#
# Keys: arrows move (hold to keep moving), Space picks up / drops, P pause, R restart, Esc menu.

let AW = 80
let AH = 26
let NR = 20
let NAMES = ["left", "right", "up", "down"]

# ------------------------------------------------------------ world data
let R_NAME = ["Gold Castle Hall", "Gold Castle", "Meadow West", "Meadow Path", "Black Castle", "Black Castle Hall", "Black Maze", "Treasure Maze", "White Castle", "White Castle Hall", "Forest", "Dark Forest", "Hilltop", "Crossroads", "Stone Fields", "Catacomb I", "Catacomb II", "Catacomb III", "Sealed Crypt", "Catacomb V"]
let R_COL = ["#FFFF55", "#FFFF55", "#00AA00", "#00AA00", "#555555", "#555555", "#555555", "#555555", "#FFFFFF", "#FFFFFF", "#00AA00", "#00AA55", "#AA5500", "#55FF55", "#55FF55", "#AA00AA", "#AA00AA", "#AA00AA", "#AA00AA", "#AA00AA"]
let R_T = [1, 10, 4, 5, 10, 11, 12, 13, 10, 6, 3, 2, 1, 4, 5, 6, 3, 2, 14, 4]
let GATE_ROOM = [1, 4, 8]
let LN = []
let WALLS = []
let RECTS = []

# wall templates: [row0, col0, row1, col1] in tiles (a tile is 2 x 2 characters; the room is 40 x 13 tiles)
let TEMPL = [
    [],
    [[3, 6, 4, 7], [3, 32, 4, 33], [8, 6, 9, 7], [8, 32, 9, 33]],
    [[4, 14, 8, 25]],
    [[2, 3, 2, 16], [2, 3, 5, 4], [10, 23, 10, 36], [7, 35, 10, 36]],
    [[3, 1, 3, 24], [9, 15, 9, 38]],
    [[2, 8, 5, 9], [7, 8, 10, 9], [2, 30, 5, 31], [7, 30, 10, 31]],
    [[1, 10, 3, 12], [1, 27, 3, 29], [9, 10, 11, 12], [9, 27, 11, 29]],
    []
]

# ------------------------------------------------------------ game state
let state = "menu"
let game = 2
let gt = 0
let last_now = 0
let msg = ""
let msg_until = 0
let started = 0
let final_time = 0

let pr = 1
let px = 38
let py = 22
let hold = -1
let fdx = 1
let fdy = 0
let pnx = 0
let pny = 0
let HELD = [false, false, false, false]
let STAMP = [0, 0, 0, 0]
let TAP = [false, false, false, false]
let KH_OK = false

let gate_open = [false, false, false]

let IT_W = [4, 4, 4, 5, 10, 3, 3]
let IT_H = [1, 1, 1, 1, 6, 2, 2]
let IT_NAME = ["gold key", "black key", "white key", "sword", "bridge", "magnet", "chalice"]
let IT_room = [0, 0, 0, 0, 0, 0, 0]
let IT_x = [0, 0, 0, 0, 0, 0, 0]
let IT_y = [0, 0, 0, 0, 0, 0, 0]
let IT_hold = [0, 0, 0, 0, 0, 0, 0]

let D_NAME = ["Yorgle", "Grundle", "Rhindle"]
let D_COL = ["#FFFF55", "#55FF55", "#FF5555"]
let D_SPEED = [0.085, 0.07, 0.05]
let D_room = [-1, -1, -1]
let D_x = [0, 0, 0]
let D_y = [0, 0, 0]
let D_alive = [true, true, true]
let D_next = [0, 0, 0]
let D_hop = [0, 0, 0]
let D_bite = [0, 0, 0]
let D_face = [1, 1, 1]
let killer = -1

let B_on = false
let B_room = 0
let B_x = 0
let B_y = 0
let B_hold = -1
let B_vx = 1
let B_vy = 0
let B_next = 0
let B_turn = 0
let B_hop = 0
let B_drop = 0
let B_cool = 0
let B_frame = 0
let mag_next = 0

let menu_game = 2

# ------------------------------------------------------------ small helpers
fn sgn(v) {
    if v > 0 { return 1 }
    if v < 0 { return -1 }
    return 0
}

fn ov(ax, ay, aw, ah, bx, by, bw, bh) {
    return ax < bx + bw and bx < ax + aw and ay < by + bh and by < ay + ah
}

fn sfx(n) {
    if n == "pick" { snd_tone([[660, 40, 70, "square"], [880, 60, 70, "square"]]) }
    else if n == "drop" { snd_tone([[440, 40, 70, "square"], [330, 60, 70, "square"]]) }
    else if n == "slay" { snd_tone([[300, 60, 90, "noise"], [600, 60, 90, "square"], [900, 120, 90, "square"]]) }
    else if n == "dead" { snd_tone([[220, 70, 90, "square"], [196, 70, 90, "square"], [175, 70, 90, "square"], [147, 70, 90, "square"], [131, 70, 90, "square"], [110, 70, 90, "square"], [98, 70, 90, "square"], [82, 300, 90, "square"]]) }
    else if n == "gate" { snd_tone([[196, 120, 80, "triangle"], [262, 120, 80, "triangle"], [392, 200, 80, "triangle"]]) }
    else if n == "bat" { snd_tone([[900, 50, 70, "triangle"], [600, 50, 70, "triangle"], [900, 50, 70, "triangle"]]) }
    else if n == "win" { snd_tone([[523, 110, 90, "square"], [523, 110, 90, "square"], [523, 110, 90, "square"], [523, 330, 90, "square"], [415, 330, 90, "square"], [466, 330, 90, "square"], [523, 110, 90, "square"], [0, 50, 0, "sine"], [466, 110, 90, "square"], [523, 600, 90, "square"]]) }
}

fn say(t) {
    msg = t
    msg_until = os_clock() + 3.5
}

fn zpad(n, w) {
    let s = str(n)
    while len(s) < w { s = "0" + s }
    return s
}

fn set_run(on) {
    if on { os_busy(2) } else { os_busy(false) }
}

# ------------------------------------------------------------ building the world
fn vedge(a, b) {
    LN[a][2] = b
    LN[b][0] = a
}

fn hedge(a, b) {
    LN[a][1] = b
    LN[b][3] = a
}

fn build_links() {
    LN = []
    for i in range(0, NR) { push(LN, [-1, -1, -1, -1]) }
    vedge(0, 1)
    vedge(5, 4)
    vedge(9, 8)
    vedge(1, 10)
    vedge(2, 13)
    vedge(3, 14)
    vedge(4, 11)
    vedge(8, 12)
    vedge(10, 15)
    vedge(13, 16)
    vedge(14, 17)
    vedge(11, 18)
    vedge(12, 19)
    hedge(1, 2)
    hedge(2, 3)
    hedge(3, 4)
    hedge(4, 8)
    hedge(10, 13)
    hedge(13, 14)
    hedge(14, 11)
    hedge(11, 12)
    hedge(15, 16)
    hedge(16, 17)
    hedge(17, 18)
    hedge(18, 19)
    hedge(7, 6)
    hedge(6, 5)
}

fn fill(w, r0, c0, r1, c1, val) {
    for r in range(r0, r1 + 1) {
        for c in range(c0, c1 + 1) { w[r * 40 + c] = val }
    }
}

fn build_room(id) {
    let w = []
    for i in range(0, 520) { push(w, 0) }
    fill(w, 0, 0, 0, 39, 1)
    fill(w, 12, 0, 12, 39, 1)
    fill(w, 0, 0, 12, 0, 1)
    fill(w, 0, 39, 12, 39, 1)
    if LN[id][0] >= 0 { fill(w, 0, 16, 0, 23, 0) }
    if LN[id][2] >= 0 { fill(w, 12, 16, 12, 23, 0) }
    if LN[id][1] >= 0 { fill(w, 5, 39, 7, 39, 0) }
    if LN[id][3] >= 0 { fill(w, 5, 0, 7, 0, 0) }
    let k = R_T[id]
    if k <= 7 {
        for rc in TEMPL[k] { fill(w, rc[0], rc[1], rc[2], rc[3], 1) }
    } else if k == 10 {
        fill(w, 1, 12, 5, 17, 1)
        fill(w, 1, 22, 5, 27, 1)
        fill(w, 6, 12, 6, 12, 1)
        fill(w, 6, 27, 6, 27, 1)
    } else if k == 11 {
        fill(w, 3, 1, 3, 30, 1)
        fill(w, 6, 9, 6, 38, 1)
        fill(w, 9, 1, 9, 30, 1)
    } else if k == 12 {
        fill(w, 1, 10, 8, 10, 1)
        fill(w, 4, 20, 11, 20, 1)
        fill(w, 1, 30, 8, 30, 1)
    } else if k == 13 {
        fill(w, 1, 30, 8, 30, 1)
        fill(w, 4, 20, 11, 20, 1)
        fill(w, 1, 10, 8, 10, 1)
        fill(w, 10, 1, 10, 5, 1)
    } else if k == 14 {
        fill(w, 3, 14, 9, 25, 1)
        fill(w, 4, 15, 8, 24, 0)
    }
    return w
}

fn make_rects(w) {
    let out = []
    for r in range(0, 13) {
        let c = 0
        while c < 40 {
            if w[r * 40 + c] == 1 {
                let c1 = c
                while c1 + 1 < 40 and w[r * 40 + c1 + 1] == 1 { c1 = c1 + 1 }
                let merged = false
                for q in out {
                    if not merged and q[3] == r - 1 and q[0] == c and q[2] == c1 {
                        q[3] = r
                        merged = true
                    }
                }
                if not merged { push(out, [c, r, c1, r]) }
                c = c1 + 1
            } else { c = c + 1 }
        }
    }
    let res = []
    for q in out { push(res, [q[0] * 2, q[1] * 2, (q[2] - q[0] + 1) * 2, (q[3] - q[1] + 1) * 2]) }
    return res
}

fn build_world() {
    build_links()
    WALLS = []
    RECTS = []
    for id in range(0, NR) {
        let w = build_room(id)
        push(WALLS, w)
        push(RECTS, make_rects(w))
    }
}

# ------------------------------------------------------------ collision
fn gate_of(room) {
    for k in range(0, 3) { if GATE_ROOM[k] == room { return k } }
    return -1
}

fn tile_wall(room, r, c) {
    if r < 0 or r > 12 or c < 0 or c > 39 { return false }
    return WALLS[room][r * 40 + c] == 1
}

fn bridge_free(room, r, c) {
    if IT_room[4] != room or IT_hold[4] != 0 { return false }
    let tx = c * 2 + 1
    let ty = r * 2 + 1
    return tx >= IT_x[4] + 2 and tx < IT_x[4] + 8 and ty >= IT_y[4] and ty < IT_y[4] + 6
}

fn hits_wall(room, x, y, w, h, use_bridge) {
    let r0 = floor(y / 2)
    let r1 = floor((y + h - 1) / 2)
    let c0 = floor(x / 2)
    let c1 = floor((x + w - 1) / 2)
    for r in range(r0, r1 + 1) {
        for c in range(c0, c1 + 1) {
            if tile_wall(room, r, c) {
                if not (use_bridge and bridge_free(room, r, c)) { return true }
            }
        }
    }
    let g = gate_of(room)
    if g >= 0 and not gate_open[g] {
        if ov(x, y, w, h, 36, 10, 8, 2) { return true }
    }
    return false
}

fn link_ok(room, d) {
    if d == 0 {
        let g = gate_of(room)
        if g >= 0 and not gate_open[g] { return false }
    }
    return LN[room][d] >= 0
}

fn edge_cross(room, x, y, w, h) {
    let d = -1
    if x < 0 { d = 3 }
    else if x + w > AW { d = 1 }
    else if y < 0 { d = 0 }
    else if y + h > AH { d = 2 }
    if d == -1 { return nil }
    if not link_ok(room, d) { return nil }
    let nx = x
    let ny = y
    if d == 3 { nx = AW - w }
    else if d == 1 { nx = 0 }
    else if d == 0 { ny = AH - h }
    else { ny = 0 }
    return [LN[room][d], nx, ny, d]
}

fn free_at(room, x, y, w, h) {
    if x < 0 or y < 0 or x + w > AW or y + h > AH { return false }
    return not hits_wall(room, x, y, w, h, false)
}

fn find_spot(room, w, h, x, y) {
    if free_at(room, x, y, w, h) { return [x, y] }
    for rad in range(1, 45) {
        for dy in range(0 - rad, rad + 1) {
            for dx in range(0 - rad, rad + 1) {
                if abs(dx) == rad or abs(dy) == rad {
                    if free_at(room, x + dx, y + dy, w, h) { return [x + dx, y + dy] }
                }
            }
        }
    }
    return [x, y]
}

fn random_spot(room, w, h) {
    for t in range(0, 300) {
        let x = 2 + os_rand(AW - w - 3)
        let y = 2 + os_rand(AH - h - 3)
        if free_at(room, x, y, w, h) { return [x, y] }
    }
    return find_spot(room, w, h, 38, 12)
}

# ------------------------------------------------------------ setting up a game
fn put_item(i, room, x, y) {
    let s = find_spot(room, IT_W[i], IT_H[i], x, y)
    IT_room[i] = room
    IT_x[i] = s[0]
    IT_y[i] = s[1]
    IT_hold[i] = 0
}

fn put_dragon(d, room, x, y) {
    let s = find_spot(room, 7, 3, x, y)
    D_room[d] = room
    D_x[d] = s[0]
    D_y[d] = s[1]
    D_alive[d] = true
    D_bite[d] = 0
    D_next[d] = 0
    D_hop[d] = 3 + os_rand(4)
}

fn rand_room(banned) {
    let r = os_rand(NR)
    while has_room(banned, r) { r = os_rand(NR) }
    return r
}

fn has_room(list, r) {
    for x in list { if x == r { return true } }
    return false
}

fn place_fixed() {
    put_item(0, 14, 50, 20)
    put_item(1, 9, 38, 12)
    put_item(2, 18, 38, 12)
    put_item(3, 12, 60, 8)
    put_item(4, 10, 20, 20)
    put_item(5, 16, 20, 6)
    put_item(6, 7, 8, 14)
    put_dragon(0, 13, 40, 12)
    put_dragon(1, 17, 40, 20)
    put_dragon(2, 11, 20, 18)
    B_room = 2
    B_x = 30
    B_y = 10
}

fn place_random() {
    let nobody = [0, 18]
    let ok = false
    let tries = 0
    while not ok and tries < 200 {
        tries = tries + 1
        for i in range(0, 7) {
            let banned = [0, 18]
            if i == 1 { banned = [0, 18, 5, 6, 7] }
            if i == 2 { banned = [0, 18, 9] }
            if i == 0 { banned = [0, 18] }
            let r = rand_room(banned)
            let s = random_spot(r, IT_W[i], IT_H[i])
            IT_room[i] = r
            IT_x[i] = s[0]
            IT_y[i] = s[1]
            IT_hold[i] = 0
        }
        ok = solvable()
    }
    for d in range(0, 3) {
        let r = rand_room([0, 1, 5, 9, 18])
        let s = random_spot(r, 7, 3)
        put_dragon(d, r, s[0], s[1])
    }
    B_room = rand_room([0, 18])
    let bs = random_spot(B_room, 5, 1)
    B_x = bs[0]
    B_y = bs[1]
}

# can the chalice (and the gold key) be reached from the start? (checked on the room graph)
fn solvable() {
    let reach = []
    for i in range(0, NR) { push(reach, false) }
    reach[1] = true
    let changed = true
    while changed {
        changed = false
        for r in range(0, NR) {
            if reach[r] {
                for d in range(0, 4) {
                    let n = LN[r][d]
                    if n >= 0 and not reach[n] {
                        let okp = true
                        if d == 0 {
                            let g = gate_of(r)
                            if g >= 0 and not reach[IT_room[g]] { okp = false }
                        }
                        if okp {
                            reach[n] = true
                            changed = true
                        }
                    }
                }
            }
        }
    }
    return reach[IT_room[0]] and reach[IT_room[6]]
}

fn start_game() {
    state = "play"
    game = menu_game
    gt = 0
    last_now = os_clock()
    started = 0
    msg = ""
    msg_until = 0
    gate_open = [false, false, false]
    HELD = [false, false, false, false]
    TAP = [false, false, false, false]
    KH_OK = os_key_held("left") != nil
    pr = 1
    px = 38
    py = 22
    hold = -1
    fdx = 1
    fdy = 0
    pnx = 0
    pny = 0
    killer = -1
    B_hold = -1
    B_vx = 1
    B_vy = 0
    B_next = 0
    B_turn = 1
    B_hop = 12
    B_drop = 0
    B_cool = 0
    mag_next = 0
    D_alive = [true, true, true]
    place_fixed()
    if game == 3 { place_random() }
    B_on = game != 1
    if game == 1 {
        D_room[2] = -1
        D_alive[2] = false
    }
    say("Find the chalice and carry it into the Gold Castle hall.")
    set_run(true)
}

# ------------------------------------------------------------ held items
fn held_pos(i) {
    let x = px + 3
    let y = py
    if i == 4 { x = px - 4 y = py - 5 }
    else if IT_H[i] == 2 { y = py - 1 }
    x = max(0, min(AW - IT_W[i], x))
    y = max(0, min(AH - IT_H[i], y))
    return [x, y]
}

fn sword_rect() {
    if fdx > 0 { return [px + 2, py - 1, 5, 3] }
    if fdx < 0 { return [px - 5, py - 1, 5, 3] }
    if fdy > 0 { return [px - 1, py + 1, 4, 4] }
    return [px - 1, py - 4, 4, 4]
}

fn do_action() {
    if hold >= 0 {
        let i = hold
        let p = held_pos(i)
        let nx = p[0]
        let ny = p[1]
        if i == 4 {
            nx = px - 4
            if nx < 0 { nx = 0 }
            if nx > AW - 10 { nx = AW - 10 }
            ny = max(0, min(AH - 6, py - 4))
        } else if hits_wall(pr, nx, ny, IT_W[i], IT_H[i], false) {
            nx = px
            ny = py
        }
        IT_room[i] = pr
        IT_x[i] = nx
        IT_y[i] = ny
        IT_hold[i] = 0
        hold = -1
        say("You dropped the " + IT_NAME[i] + ".")
        sfx("drop")
        return nil
    }
    let best = -1
    let bd = 9999
    for i in range(0, 7) {
        if IT_hold[i] == 0 and IT_room[i] == pr {
            if ov(px - 1, py - 1, 4, 3, IT_x[i], IT_y[i], IT_W[i], IT_H[i]) {
                let dd = abs(IT_x[i] - px) + abs(IT_y[i] - py)
                if dd < bd { bd = dd best = i }
            }
        }
    }
    if best == -1 {
        say("Nothing to pick up here.")
        return nil
    }
    if best == 4 and hits_wall(pr, px, py, 2, 1, false) {
        say("You cannot lift the bridge while standing in a wall.")
        return nil
    }
    hold = best
    IT_hold[best] = 1
    IT_room[best] = pr
    say("You picked up the " + IT_NAME[best] + ".")
    sfx("pick")
}

# ------------------------------------------------------------ player movement
fn try_player(dx, dy) {
    let nx = px + dx
    let ny = py + dy
    if hits_wall(pr, nx, ny, 2, 1, true) { return false }
    let c = edge_cross(pr, nx, ny, 2, 1)
    if c != nil {
        pr = c[0]
        px = c[1]
        py = c[2]
        if hold >= 0 { IT_room[hold] = pr }
        return true
    }
    if nx < 0 or ny < 0 or nx + 2 > AW or ny + 1 > AH { return false }
    px = nx
    py = ny
    return true
}

fn update_input() {
    let now = os_clock()
    for i in range(0, 4) {
        if HELD[i] {
            if KH_OK {
                if not os_key_held(NAMES[i]) { HELD[i] = false }
            } else if now - STAMP[i] > 0.18 { HELD[i] = false }
        }
    }
    let dx = 0
    let dy = 0
    if HELD[0] or TAP[0] { dx = dx - 1 }
    if HELD[1] or TAP[1] { dx = dx + 1 }
    if HELD[2] or TAP[2] { dy = dy - 1 }
    if HELD[3] or TAP[3] { dy = dy + 1 }
    TAP = [false, false, false, false]
    if dx != 0 or dy != 0 {
        if dx != 0 { fdx = dx fdy = 0 } else { fdx = 0 fdy = dy }
        if dx != 0 {
            let n = 0
            while gt >= pnx and n < 4 {
                try_player(dx, 0)
                pnx = pnx + 0.035
                n = n + 1
            }
            if pnx < gt - 0.2 { pnx = gt }
        }
        if dy != 0 {
            let n2 = 0
            while gt >= pny and n2 < 3 {
                try_player(0, dy)
                pny = pny + 0.07
                n2 = n2 + 1
            }
            if pny < gt - 0.3 { pny = gt }
        }
    } else {
        pnx = gt
        pny = gt
    }
}

# ------------------------------------------------------------ dragons
fn room_toward(a, b) {
    # first step of the shortest route a -> b through the room graph (-1 when unreachable)
    if a == b { return a }
    let prev = []
    for i in range(0, NR) { push(prev, -2) }
    prev[a] = -1
    let queue = [a]
    let qi = 0
    while qi < len(queue) {
        let r = queue[qi]
        qi = qi + 1
        for d in range(0, 4) {
            let n = LN[r][d]
            if n >= 0 and prev[n] == -2 and link_ok(r, d) {
                prev[n] = r
                push(queue, n)
            }
        }
    }
    if prev[b] == -2 { return -1 }
    let cur = b
    while prev[cur] != a { cur = prev[cur] }
    return cur
}

fn dragon_step(d, dx, dy) {
    let nx = D_x[d] + dx
    let ny = D_y[d] + dy
    if hits_wall(D_room[d], nx, ny, 7, 3, false) { return false }
    let c = edge_cross(D_room[d], nx, ny, 7, 3)
    if c != nil {
        D_room[d] = c[0]
        D_x[d] = c[1]
        D_y[d] = c[2]
        return true
    }
    if nx < 0 or ny < 0 or nx + 7 > AW or ny + 3 > AH { return false }
    D_x[d] = nx
    D_y[d] = ny
    if dx != 0 { D_face[d] = dx }
    return true
}

fn dragon_hop(d) {
    let r = D_room[d]
    let target = room_toward(r, pr)
    let go = -1
    if target >= 0 and target != r and os_rand(100) < 55 { go = target }
    if go == -1 {
        let opts = []
        for k in range(0, 4) { if link_ok(r, k) { push(opts, LN[r][k]) } }
        if len(opts) > 0 { go = opts[os_rand(len(opts))] }
    }
    if go == -1 { return nil }
    let dd = -1
    for k in range(0, 4) { if LN[r][k] == go and link_ok(r, k) { dd = k } }
    if dd == -1 { return nil }
    let nx = 36
    let ny = 11
    if dd == 0 { ny = AH - 3 }
    else if dd == 2 { ny = 0 }
    else if dd == 1 { nx = 0 }
    else { nx = AW - 7 }
    let s = find_spot(go, 7, 3, nx, ny)
    D_room[d] = go
    D_x[d] = s[0]
    D_y[d] = s[1]
}

fn update_dragons() {
    for d in range(0, 3) {
        if D_alive[d] and D_room[d] >= 0 {
            if D_room[d] == pr {
                if gt >= D_next[d] {
                    let tx = px + 1 - (D_x[d] + 3)
                    let ty = py - (D_y[d] + 1)
                    let sx = sgn(tx)
                    let sy = sgn(ty)
                    let moved = false
                    let slow = D_SPEED[d]
                    if abs(tx) >= abs(ty) * 2 {
                        if sx != 0 { moved = dragon_step(d, sx, 0) }
                        if not moved and sy != 0 { moved = dragon_step(d, 0, sy) slow = slow * 2 }
                    } else {
                        if sy != 0 { moved = dragon_step(d, 0, sy) slow = slow * 2 }
                        if not moved and sx != 0 { moved = dragon_step(d, sx, 0) slow = D_SPEED[d] }
                    }
                    if not moved {
                        if os_rand(2) == 0 { dragon_step(d, os_rand(3) - 1, 0) } else { dragon_step(d, 0, os_rand(3) - 1) }
                    }
                    D_next[d] = gt + slow
                }
                if D_room[d] == pr {
                    if hold == 3 {
                        let sr = sword_rect()
                        if ov(sr[0], sr[1], sr[2], sr[3], D_x[d], D_y[d], 7, 3) {
                            D_alive[d] = false
                            say("You slew " + D_NAME[d] + "!")
                            sfx("slay")
                        }
                    }
                }
                if D_alive[d] and D_room[d] == pr and state == "play" {
                    if ov(px, py, 2, 1, D_x[d], D_y[d], 7, 3) {
                        if D_bite[d] == 0 { D_bite[d] = gt }
                        else if gt - D_bite[d] >= 0.15 {
                            killer = d
                            sfx("dead")
                            state = "dead"
                            set_run(false)
                        }
                    } else { D_bite[d] = 0 }
                }
            } else {
                D_bite[d] = 0
                if gt >= D_hop[d] {
                    D_hop[d] = gt + 2.5 + os_rand(30) / 10
                    dragon_hop(d)
                }
            }
        }
    }
}

# ------------------------------------------------------------ the bat
fn update_bat() {
    if not B_on { return nil }
    if gt >= B_next {
        B_next = gt + 0.045
        B_frame = 1 - B_frame
        let tx = 0
        let ty = 0
        let chase = false
        if B_hold == -1 and gt >= B_cool {
            let bd = 9999
            for i in range(0, 7) {
                if IT_room[i] == B_room and IT_hold[i] == 0 {
                    let dd = abs(IT_x[i] - B_x) + abs(IT_y[i] - B_y)
                    if dd < bd { bd = dd tx = IT_x[i] ty = IT_y[i] chase = true }
                }
            }
            if B_room == pr and hold >= 0 and bd > 12 {
                tx = px
                ty = py
                chase = true
            }
        }
        if chase {
            B_vx = sgn(tx - B_x)
            B_vy = sgn(ty - B_y)
        } else if gt >= B_turn {
            B_turn = gt + 0.4 + os_rand(8) / 10
            B_vx = os_rand(3) - 1
            B_vy = os_rand(3) - 1
            if B_vx == 0 and B_vy == 0 { B_vx = 1 }
        }
        B_x = max(0, min(AW - 5, B_x + B_vx))
        if os_rand(2) == 0 { B_y = max(0, min(AH - 1, B_y + B_vy)) }
        if B_hold >= 0 {
            IT_x[B_hold] = max(0, min(AW - IT_W[B_hold], B_x))
            IT_y[B_hold] = max(0, min(AH - IT_H[B_hold], B_y))
            IT_room[B_hold] = B_room
        }
    }
    if B_hold >= 0 and gt >= B_drop {
        let i = B_hold
        B_hold = -1
        B_cool = gt + 5
        IT_hold[i] = 0
        let s = find_spot(B_room, IT_W[i], IT_H[i], IT_x[i], IT_y[i])
        IT_x[i] = s[0]
        IT_y[i] = s[1]
    }
    if B_hold == -1 and gt >= B_cool {
        for i in range(0, 7) {
            if B_hold == -1 and IT_room[i] == B_room and IT_hold[i] == 0 {
                if ov(B_x, B_y, 5, 1, IT_x[i], IT_y[i], IT_W[i], IT_H[i]) {
                    B_hold = i
                    IT_hold[i] = 2
                    B_drop = gt + 4 + os_rand(5)
                }
            }
        }
    }
    if B_room == pr and hold >= 0 and B_hold == -1 and gt >= B_cool {
        if ov(B_x, B_y, 5, 1, px - 1, py - 1, 4, 3) {
            let i = hold
            hold = -1
            B_hold = i
            IT_hold[i] = 2
            B_drop = gt + 4 + os_rand(5)
            say("The bat snatched your " + IT_NAME[i] + "!")
            sfx("bat")
        }
    }
    if gt >= B_hop {
        B_hop = gt + 10 + os_rand(10)
        if B_hold == -1 {
            let opts = []
            for k in range(0, 4) { if link_ok(B_room, k) { push(opts, LN[B_room][k]) } }
            if len(opts) > 0 { B_room = opts[os_rand(len(opts))] }
        }
    }
}

# ------------------------------------------------------------ magnet, gates, winning
fn update_magnet() {
    if gt < mag_next { return nil }
    mag_next = gt + 0.3
    let mr = IT_room[5]
    let mx = IT_x[5] + 1
    let my = IT_y[5]
    if IT_hold[5] == 2 { return nil }
    if IT_hold[5] == 1 {
        mr = pr
        mx = px
        my = py
    }
    for i in range(0, 7) {
        if i != 5 and IT_hold[i] == 0 and IT_room[i] == mr {
            let tx = mx - (IT_x[i] + 1)
            let ty = my - IT_y[i]
            if abs(tx) + abs(ty) > 4 {
                let ndx = 0
                let ndy = 0
                if abs(tx) >= abs(ty) * 2 { ndx = sgn(tx) } else { ndy = sgn(ty) }
                if not hits_wall(mr, IT_x[i] + ndx, IT_y[i] + ndy, IT_W[i], IT_H[i], false) {
                    IT_x[i] = IT_x[i] + ndx
                    IT_y[i] = IT_y[i] + ndy
                }
            }
        }
    }
}

fn update_gates() {
    if hold >= 0 and hold <= 2 {
        let g = hold
        if GATE_ROOM[g] == pr and not gate_open[g] {
            if ov(px - 2, py - 2, 6, 5, 36, 10, 8, 2) {
                gate_open[g] = true
                say("The " + IT_NAME[g] + " fits - the gate swings open!")
                sfx("gate")
            }
        }
    }
    if pr == 0 and hold == 6 {
        state = "win"
        sfx("win")
        final_time = gt
        set_run(false)
    }
}

fn tick() {
    let now = os_clock()
    let dt = now - last_now
    last_now = now
    if state != "play" { return nil }
    if dt > 0.1 { dt = 0.1 }
    gt = gt + dt
    update_input()
    if hold >= 0 { IT_room[hold] = pr }
    update_dragons()
    if state != "play" { return nil }
    update_bat()
    update_magnet()
    update_gates()
}

# ------------------------------------------------------------ input
fn press_dir(i) {
    HELD[i] = true
    TAP[i] = true
    STAMP[i] = os_clock()
}

fn menu_key(k) {
    if k == "esc" { return "close" }
    if k == "left" or k == "up" { menu_game = max(1, menu_game - 1) }
    else if k == "right" or k == "down" { menu_game = min(3, menu_game + 1) }
    else if k == "1" { menu_game = 1 }
    else if k == "2" { menu_game = 2 }
    else if k == "3" { menu_game = 3 }
    else if k == "enter" or k == " " { start_game() }
    return nil
}

fn event(ev) {
    if ev["type"] != "key" { return nil }
    let k = lower(ev["key"])
    if state == "menu" { return menu_key(k) }
    if state == "dead" or state == "win" {
        if k == "enter" or k == "r" { start_game() }
        else if k == "esc" or k == "m" { state = "menu" set_run(false) }
        return nil
    }
    if k == "esc" { state = "menu" set_run(false) return nil }
    if state == "paused" {
        if k == "p" {
            state = "play"
            last_now = os_clock()
            set_run(true)
        }
        return nil
    }
    if k == "left" { press_dir(0) }
    else if k == "right" { press_dir(1) }
    else if k == "up" { press_dir(2) }
    else if k == "down" { press_dir(3) }
    else if k == " " or k == "x" { do_action() }
    else if k == "p" { state = "paused" set_run(false) }
    else if k == "r" { start_game() }
    return nil
}

# ------------------------------------------------------------ drawing
let AX = 0
let AY = 2

fn draw_item(i, x, y, held) {
    let sx = AX + x
    let sy = AY + y
    if i <= 2 {
        let cols = ["#FFFF55", "#555555", "#FFFFFF"]
        let fg = "#000000"
        if i == 1 { fg = "#FFFFFF" }
        win_text(sx, sy, "o==+", fg, cols[i])
    } else if i == 3 {
        if held and fdx == 0 {
            if fdy > 0 {
                win_text(sx, sy, "+", "#55FFFF", "#000000")
            }
        } else { win_text(sx, sy, "+--->", "#55FFFF", "#000000") }
    } else if i == 4 {
        win_rect(sx, sy, 2, 6, "#FF55FF")
        win_rect(sx + 8, sy, 2, 6, "#FF55FF")
        win_text(sx + 2, sy, "======", "#FF55FF", "#000000")
        win_text(sx + 2, sy + 5, "......", "#AA00AA", "#000000")
    } else if i == 5 {
        win_text(sx, sy, "| |", "#FF5555", "#000000")
        win_text(sx, sy + 1, "\\_/", "#FF5555", "#000000")
    } else {
        win_text(sx, sy, "\\_/", "#FFFF55", "#000000")
        win_text(sx, sy + 1, " | ", "#FFFF55", "#000000")
    }
}

fn draw_held_sword() {
    let sx = AX + px
    let sy = AY + py
    if fdx > 0 { win_text(sx + 2, sy, "+--->", "#55FFFF", "#000000") }
    else if fdx < 0 { win_text(sx - 5, sy, "<---+", "#55FFFF", "#000000") }
    else if fdy < 0 {
        win_text(sx, sy - 3, "^", "#55FFFF", "#000000")
        win_text(sx, sy - 2, "|", "#55FFFF", "#000000")
        win_text(sx, sy - 1, "+", "#55FFFF", "#000000")
    } else {
        win_text(sx, sy + 1, "+", "#55FFFF", "#000000")
        win_text(sx, sy + 2, "|", "#55FFFF", "#000000")
        win_text(sx, sy + 3, "v", "#55FFFF", "#000000")
    }
}

fn draw_dragon(d) {
    let sx = AX + D_x[d]
    let sy = AY + D_y[d]
    let col = D_COL[d]
    if not D_alive[d] {
        win_text(sx, sy + 1, "x_xxx_x", "#AAAAAA", "#000000")
        return nil
    }
    if D_face[d] >= 0 {
        win_text(sx, sy, "   /^\\ ", col, "#000000")
        win_text(sx, sy + 1, "~(@@ )>", col, "#000000")
        win_text(sx, sy + 2, " \\__/  ", col, "#000000")
    } else {
        win_text(sx, sy, " /^\\   ", col, "#000000")
        win_text(sx, sy + 1, "<( @@)~", col, "#000000")
        win_text(sx, sy + 2, "  \\__/ ", col, "#000000")
    }
    if D_bite[d] != 0 { win_text(sx + 2, sy + 1, "!", "#FFFFFF", "#000000") }
}

fn draw_gate(t) {
    let g = gate_of(pr)
    if g < 0 { return nil }
    if gate_open[g] {
        win_text(AX + 36, AY + 10, "  open  ", "#555555", "#000000")
    } else {
        win_rect(AX + 36, AY + 10, 8, 2, "#000000")
        win_text(AX + 36, AY + 10, "|#|#|#|#", R_COL[pr], "#000000")
        win_text(AX + 36, AY + 11, "|#|#|#|#", R_COL[pr], "#000000")
    }
}

fn draw_game(t, w, h) {
    AX = floor((w - AW) / 2)
    let ttl = " " + R_NAME[pr]
    win_text(AX, 0, "A D V E N T U R E", t["accent"], t["bg"])
    win_text(AX + 22, 0, ttl, t["fg"], t["bg"])
    let hn = "nothing"
    if hold >= 0 { hn = IT_NAME[hold] }
    win_text(AX + 52, 0, "Carrying: " + str_pad(hn, 10), t["fg"], t["bg"])
    let secs = floor(gt)
    win_text(AX + 72, 0, zpad(floor(secs / 60), 2) + ":" + zpad(secs % 60, 2), t["dim"], t["bg"])
    win_rect(AX, AY, AW, AH, "#000000")
    let col = R_COL[pr]
    for q in RECTS[pr] { win_rect(AX + q[0], AY + q[1], q[2], q[3], col) }
    draw_gate(t)
    for i in range(0, 7) {
        if IT_hold[i] == 0 and IT_room[i] == pr { draw_item(i, IT_x[i], IT_y[i], false) }
    }
    for d in range(0, 3) {
        if D_room[d] == pr { draw_dragon(d) }
    }
    if B_on and B_room == pr {
        let bs = "/^v^\\"
        if B_frame == 1 { bs = "\\^v^/" }
        win_text(AX + B_x, AY + B_y, bs, "#FF55FF", "#000000")
        if B_hold >= 0 { draw_item(B_hold, IT_x[B_hold], IT_y[B_hold], false) }
    }
    if state != "dead" {
        win_text(AX + px, AY + py, "[]", "#000000", "#FFAA00")
        if hold >= 0 {
            if hold == 3 { draw_held_sword() }
            else {
                let hp = held_pos(hold)
                draw_item(hold, hp[0], hp[1], true)
            }
        }
    }
    if os_clock() < msg_until { win_text(AX, AY + AH + 1, msg, t["warn"], t["bg"]) }
    win_text(AX, AY + AH + 3, "Arrows move   Space pick up / drop   P pause   R restart   Esc menu", t["dim"], t["bg"])
    if state == "paused" {
        win_rect(AX + 28, AY + 9, 24, 5, "#000000")
        win_text(AX + 34, AY + 10, "PAUSED", t["warn"], "#000000")
        win_text(AX + 31, AY + 12, "P to continue", t["fg"], "#000000")
    }
    if state == "dead" {
        win_rect(AX + 14, AY + 8, 52, 8, "#000000")
        win_text(AX + 14, AY + 8, "+--------------------------------------------------+", "#FF5555", "#000000")
        win_text(AX + 14, AY + 15, "+--------------------------------------------------+", "#FF5555", "#000000")
        win_text(AX + 22, AY + 10, D_NAME[killer] + " swallowed you whole!", "#FF5555", "#000000")
        win_text(AX + 22, AY + 12, "R / Enter: try again    Esc: menu", t["fg"], "#000000")
    }
    if state == "win" {
        win_rect(AX + 14, AY + 7, 52, 10, "#000000")
        win_text(AX + 14, AY + 7, "+--------------------------------------------------+", "#FFFF55", "#000000")
        win_text(AX + 14, AY + 16, "+--------------------------------------------------+", "#FFFF55", "#000000")
        win_text(AX + 20, AY + 9, "THE CHALICE IS HOME - YOU WIN!", "#FFFF55", "#000000")
        let s2 = floor(final_time)
        win_text(AX + 20, AY + 11, "Time " + zpad(floor(s2 / 60), 2) + ":" + zpad(s2 % 60, 2) + "   Game " + str(game), t["fg"], "#000000")
        win_text(AX + 20, AY + 13, "R / Enter: play again    Esc: menu", t["fg"], "#000000")
    }
}

fn draw_menu(t, w, h) {
    let x = floor(w / 2) - 28
    win_text(x + 8, 3, "A   D   V   E   N   T   U   R   E", t["accent"], t["bg"])
    win_text(x + 8, 4, "=================================", t["dim"], t["bg"])
    win_text(x + 14, 6, "   /^\\", "#FFFF55", t["bg"])
    win_text(x + 14, 7, "~(@@ )>      o==+     \\_/", "#FFFF55", t["bg"])
    win_text(x + 14, 8, " \\__/", "#FFFF55", t["bg"])
    let names = ["GAME 1   Easy: two dragons, no bat", "GAME 2   Standard: three dragons and the bat", "GAME 3   Random: everything is placed anew"]
    for i in range(0, 3) {
        let fg = t["fg"]
        let bg = t["bg"]
        if i + 1 == menu_game { fg = t["selfg"] bg = t["sel"] }
        win_text(x + 4, 11 + i * 2, " " + str_pad(names[i], 50), fg, bg)
    }
    win_text(x + 4, 18, "Find the three keys, open the castles, slay the", t["fg"], t["bg"])
    win_text(x + 4, 19, "dragons or avoid them, and carry the CHALICE into", t["fg"], t["bg"])
    win_text(x + 4, 20, "the Gold Castle. You can carry only one thing.", t["fg"], t["bg"])
    win_text(x + 4, 22, "Arrows move (hold to keep going)    Space pick up / drop", t["dim"], t["bg"])
    win_text(x + 4, 23, "P pause    R restart    Esc menu", t["dim"], t["bg"])
    win_text(x + 4, 25, "Up/Down or 1-2-3 choose    Enter start", t["accent"], t["bg"])
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    win_rect(0, 0, w, h, t["bg"])
    if w < 82 or h < 32 {
        win_text(2, 2, "Adventure needs a window of at least 82 x 32 - this one is " + str(w) + " x " + str(h) + ".", t["warn"], t["bg"])
        win_text(2, 4, "Maximise the window (or Alt+Enter for full screen). F12 exits.", t["fg"], t["bg"])
        return nil
    }
    if state == "menu" { draw_menu(t, w, h) } else { draw_game(t, w, h) }
}

fn init(args) {
    build_world()
    state = "menu"
    set_run(false)
}
