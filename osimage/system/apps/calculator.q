# name: Calculator
# icon: C
# group: TOOLS
# version: 1.0
# size: 34x19
# mode: center
# desc: Calculator with powers, brackets and a safe 0/0 ("undefined")

let expr = ""
let answer = ""
let last = ""
let toks = []
let tp = 0

let LAYOUT = [
    ["C", "(", ")", "<"],
    ["7", "8", "9", "/"],
    ["4", "5", "6", "*"],
    ["1", "2", "3", "-"],
    ["0", ".", "^", "+"],
    ["ANS", "ANS", "=", "="]
]

fn is_digit(c) { return c >= "0" and c <= "9" }

fn tokenize(s) {
    let res = []
    let i = 0
    while i < len(s) {
        let c = s[i]
        if c == " " { i = i + 1 }
        else if is_digit(c) or c == "." {
            let j = i
            while j < len(s) and (is_digit(s[j]) or s[j] == ".") { j = j + 1 }
            let r = os_try(num, [slice(s, i, j)])
            if not r["ok"] { return nil }
            push(res, r["value"])
            i = j
        }
        else if has("+-*/^()", c) { push(res, c) i = i + 1 }
        else { return nil }
    }
    return res
}

fn bad(v) { return type(v) == "string" }

fn pnum() {
    if tp >= len(toks) { return "error" }
    let t = toks[tp]
    if t == "-" { tp = tp + 1 let v = ppow() if bad(v) { return v } return 0 - v }
    if t == "+" { tp = tp + 1 return ppow() }
    return ppow()
}

fn patom() {
    if tp >= len(toks) { return "error" }
    let t = toks[tp]
    if t == "(" {
        tp = tp + 1
        let v = psum()
        if tp >= len(toks) or toks[tp] != ")" { return "error" }
        tp = tp + 1
        return v
    }
    if type(t) == "number" { tp = tp + 1 return t }
    return "error"
}

fn ppow() {
    let a = patom()
    if bad(a) { return a }
    if tp < len(toks) and toks[tp] == "^" {
        tp = tp + 1
        let b = pnum()
        if bad(b) { return b }
        if a == 0 and b < 0 { return "undefined" }
        if a < 0 and b != floor(b) { return "undefined" }
        if abs(b) > 2000 or (abs(a) > 1 and abs(b) * log10(abs(a)) > 300) { return "too big" }
        return a ** b
    }
    return a
}

fn pterm() {
    let v = pnum()
    while not bad(v) and tp < len(toks) and (toks[tp] == "*" or toks[tp] == "/") {
        let op = toks[tp]
        tp = tp + 1
        let r = pnum()
        if bad(r) { return r }
        if op == "*" { v = v * r }
        else {
            if r == 0 { return "undefined" }
            v = v / r
        }
    }
    return v
}

fn psum() {
    let v = pterm()
    while not bad(v) and tp < len(toks) and (toks[tp] == "+" or toks[tp] == "-") {
        let op = toks[tp]
        tp = tp + 1
        let r = pterm()
        if bad(r) { return r }
        if op == "+" { v = v + r } else { v = v - r }
    }
    return v
}

fn show(v) {
    if bad(v) { return v }
    if v != floor(v) { return str(round(v, 10)) }
    if abs(v) < 1000000000000000 { return str(floor(v)) }
    return str(v)
}

fn evaluate() {
    if str_trim(expr) == "" { return nil }
    toks = tokenize(expr)
    if toks == nil { answer = "error" return nil }
    tp = 0
    let v = psum()
    if not bad(v) and tp < len(toks) { v = "error" }
    answer = show(v)
    if not bad(v) { last = answer }
    expr = ""
}

fn press(k) {
    if k == "q" or k == "ctrl-q" { return "close" }
    if k == "C" or k == "esc" { expr = "" answer = "" }
    else if k == "<" or k == "backspace" { if len(expr) > 0 { expr = slice(expr, 0, len(expr) - 1) } }
    else if k == "=" or k == "enter" { evaluate() }
    else if k == "ANS" { expr = expr + last }
    else if len(k) == 1 and has("0123456789.+-*/^()", k) { expr = expr + k }
    else if k == "x" { expr = expr + "*" }
    if len(expr) > 60 { expr = slice(expr, 0, 60) }
}

fn event(ev) {
    if ev["type"] == "key" { return press(ev["key"]) }
    else if ev["type"] == "click" {
        let col = floor(ev["x"] / 8)
        let row = floor((ev["y"] - 5) / 2)
        if ev["x"] < 32 and ev["y"] >= 5 and row < 6 and col < 4 { press(LAYOUT[row][col]) }
    }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    win_rect(0, 0, w, sz[1], t["bg"])
    win_rect(0, 0, w, 4, t["panel"])
    win_text(1, 0, slice(expr + "_", max(0, len(expr) + 1 - (w - 2)), len(expr) + 1), t["fg"], t["panel"])
    let a = answer
    if a == "" { a = "0" }
    let col = t["accent"]
    if a == "undefined" or a == "error" or a == "too big" { col = t["err"] }
    win_text(w - 1 - len(a), 2, a, col, t["panel"])
    win_text(1, 4, "keys work too: + - * / ^ ( )", t["dim"], t["bg"])
    let r = 0
    while r < 6 {
        let c = 0
        while c < 4 {
            let k = LAYOUT[r][c]
            let skip = false
            if k == "ANS" and c == 1 { skip = true }
            if k == "=" and c == 3 { skip = true }
            if not skip {
                let wide = 1
                if k == "ANS" or k == "=" { wide = 2 }
                let bg = t["panel"]
                let fg = t["fg"]
                if k == "=" { bg = t["sel"] fg = t["selfg"] }
                else if k == "C" { fg = t["err"] }
                else if has("/*-+^", k) { fg = t["accent"] }
                win_rect(c * 8, 5 + r * 2, wide * 8 - 1, 1, bg)
                let label = k
                if k == "<" { label = "del" }
                win_text(c * 8 + floor((wide * 8 - 1 - len(label)) / 2), 5 + r * 2, label, fg, bg)
            }
            c = c + 1
        }
        r = r + 1
    }
}
