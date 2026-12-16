# name: Hex Color
# icon: #
# group: TOOLS
# version: 1.0
# size: 84x26
# mode: center
# desc: Colour picker - RGB sliders, hex / rgb() codes to copy, and all 148 named CSS colours

# Built in:  start it by typing   hexcolor
#
# Sliders: click a bar to set that channel, or Up / Down pick a channel and Left / Right change it by 1
#          (PageUp / PageDown by 16, Home / End = 0 / 255).
# Copy:    click a Copy button, or press C (hex)  R (rgb)  P (plain r, g, b)  N (CSS name).
# Type:    press Tab or / and type a hex code (#ff8800), rgb(255, 136, 0), 255 136 0 or a colour name (navy).
#          Typing also filters the list of CSS names; Up / Down choose one, Enter applies it.
# Esc closes (or clears the text box).

let CSS_DATA = "aliceblue f0f8ff,antiquewhite faebd7,aqua 00ffff,aquamarine 7fffd4,azure f0ffff,beige f5f5dc," +
    "bisque ffe4c4,black 000000,blanchedalmond ffebcd,blue 0000ff,blueviolet 8a2be2,brown a52a2a," +
    "burlywood deb887,cadetblue 5f9ea0,chartreuse 7fff00,chocolate d2691e,coral ff7f50," +
    "cornflowerblue 6495ed,cornsilk fff8dc,crimson dc143c,cyan 00ffff,darkblue 00008b," +
    "darkcyan 008b8b,darkgoldenrod b8860b,darkgray a9a9a9,darkgreen 006400,darkgrey a9a9a9," +
    "darkkhaki bdb76b,darkmagenta 8b008b,darkolivegreen 556b2f,darkorange ff8c00,darkorchid 9932cc," +
    "darkred 8b0000,darksalmon e9967a,darkseagreen 8fbc8f,darkslateblue 483d8b,darkslategray 2f4f4f," +
    "darkslategrey 2f4f4f,darkturquoise 00ced1,darkviolet 9400d3,deeppink ff1493,deepskyblue 00bfff," +
    "dimgray 696969,dimgrey 696969,dodgerblue 1e90ff,firebrick b22222,floralwhite fffaf0," +
    "forestgreen 228b22,fuchsia ff00ff,gainsboro dcdcdc,ghostwhite f8f8ff,gold ffd700," +
    "goldenrod daa520,gray 808080,green 008000,greenyellow adff2f,grey 808080,honeydew f0fff0," +
    "hotpink ff69b4,indianred cd5c5c,indigo 4b0082,ivory fffff0,khaki f0e68c,lavender e6e6fa," +
    "lavenderblush fff0f5,lawngreen 7cfc00,lemonchiffon fffacd,lightblue add8e6,lightcoral f08080," +
    "lightcyan e0ffff,lightgoldenrodyellow fafad2,lightgray d3d3d3,lightgreen 90ee90," +
    "lightgrey d3d3d3,lightpink ffb6c1,lightsalmon ffa07a,lightseagreen 20b2aa,lightskyblue 87cefa," +
    "lightslategray 778899,lightslategrey 778899,lightsteelblue b0c4de,lightyellow ffffe0," +
    "lime 00ff00,limegreen 32cd32,linen faf0e6,magenta ff00ff,maroon 800000,mediumaquamarine 66cdaa," +
    "mediumblue 0000cd,mediumorchid ba55d3,mediumpurple 9370db,mediumseagreen 3cb371," +
    "mediumslateblue 7b68ee,mediumspringgreen 00fa9a,mediumturquoise 48d1cc,mediumvioletred c71585," +
    "midnightblue 191970,mintcream f5fffa,mistyrose ffe4e1,moccasin ffe4b5,navajowhite ffdead," +
    "navy 000080,oldlace fdf5e6,olive 808000,olivedrab 6b8e23,orange ffa500,orangered ff4500," +
    "orchid da70d6,palegoldenrod eee8aa,palegreen 98fb98,paleturquoise afeeee,palevioletred db7093," +
    "papayawhip ffefd5,peachpuff ffdab9,peru cd853f,pink ffc0cb,plum dda0dd,powderblue b0e0e6," +
    "purple 800080,rebeccapurple 663399,red ff0000,rosybrown bc8f8f,royalblue 4169e1," +
    "saddlebrown 8b4513,salmon fa8072,sandybrown f4a460,seagreen 2e8b57,seashell fff5ee," +
    "sienna a0522d,silver c0c0c0,skyblue 87ceeb,slateblue 6a5acd,slategray 708090,slategrey 708090," +
    "snow fffafa,springgreen 00ff7f,steelblue 4682b4,tan d2b48c,teal 008080,thistle d8bfd8," +
    "tomato ff6347,turquoise 40e0d0,violet ee82ee,wheat f5deb3,white ffffff,whitesmoke f5f5f5," +
    "yellow ffff00,yellowgreen 9acd32,"

let NAMES = []
let RGBS = []
let HEXD = "0123456789abcdef"
let DIG = "0123456789"

let cr = 52
let cg = 152
let cb = 219
let chan = 0
let mode = "sliders"      # sliders | type
let box = ""
let flt = []              # indexes of the names that match the text box
let lcur = 0
let ltop = 0
let moved = false
let status = ""
let status_until = 0
let btns = []

let BX = 5
let BW = 34
let LROWS = 21

# ------------------------------------------------------------ number / text helpers
fn hex2(n) {
    let a = floor(n / 16)
    let b = n % 16
    return slice(HEXD, a, a + 1) + slice(HEXD, b, b + 1)
}

fn hex_of(r, g, b) {
    return "#" + upper(hex2(r) + hex2(g) + hex2(b))
}

fn all_digits(s) {
    if len(s) == 0 { return false }
    for i in range(0, len(s)) {
        if str_find(DIG, slice(s, i, i + 1)) < 0 { return false }
    }
    return true
}

fn to_int(s) {
    let v = 0
    for i in range(0, len(s)) { v = v * 10 + str_find(DIG, slice(s, i, i + 1)) }
    return v
}

fn hexval(s) {
    let v = 0
    for i in range(0, len(s)) {
        let d = str_find(HEXD, slice(s, i, i + 1))
        if d < 0 { return -1 }
        v = v * 16 + d
    }
    return v
}

fn clamp(n) {
    if n < 0 { return 0 }
    if n > 255 { return 255 }
    return floor(n)
}

fn set_rgb(r, g, b) {
    cr = clamp(r)
    cg = clamp(g)
    cb = clamp(b)
}

fn getc(i) {
    if i == 0 { return cr }
    if i == 1 { return cg }
    return cb
}

fn setc(i, v) {
    if i == 0 { cr = clamp(v) }
    else if i == 1 { cg = clamp(v) }
    else { cb = clamp(v) }
}

# black or white, whichever is easier to read on this colour
fn ink(r, g, b) {
    if r * 299 + g * 587 + b * 114 > 128000 { return "#000000" }
    return "#ffffff"
}

# ------------------------------------------------------------ the CSS colour table
fn load_names() {
    let items = split(CSS_DATA, ",")
    for it in items {
        let p = split(it, " ")
        if len(p) == 2 {
            push(NAMES, p[0])
            let h = p[1]
            push(RGBS, [hexval(slice(h, 0, 2)), hexval(slice(h, 2, 4)), hexval(slice(h, 4, 6))])
        }
    }
}

fn name_index(s) {
    for i in range(0, len(NAMES)) {
        if NAMES[i] == s { return i }
    }
    return -1
}

# every CSS name that has exactly this colour (aqua / cyan, gray / grey ...)
fn names_for(r, g, b) {
    let out = []
    for i in range(0, len(NAMES)) {
        let c = RGBS[i]
        if c[0] == r and c[1] == g and c[2] == b { push(out, NAMES[i]) }
    }
    return out
}

fn closest_name(r, g, b) {
    let best = 0
    let bd = 999999999
    for i in range(0, len(NAMES)) {
        let c = RGBS[i]
        let d = (c[0] - r) * (c[0] - r) * 2 + (c[1] - g) * (c[1] - g) * 4 + (c[2] - b) * (c[2] - b) * 3
        if d < bd {
            bd = d
            best = i
        }
    }
    return best
}

fn refilter() {
    let q = lower(str_trim(str_replace(box, "#", "")))
    flt = []
    for i in range(0, len(NAMES)) {
        if q == "" or str_find(NAMES[i], q) >= 0 { push(flt, i) }
    }
    lcur = 0
    ltop = 0
    moved = false
}

fn see_cursor() {
    if lcur < ltop { ltop = lcur }
    if lcur >= ltop + LROWS { ltop = lcur - LROWS + 1 }
    let mx = max(0, len(flt) - LROWS)
    if ltop > mx { ltop = mx }
    if ltop < 0 { ltop = 0 }
}

# ------------------------------------------------------------ parsing what the user typed
fn parse_hex(h) {
    if len(h) == 3 {
        let a = hexval(slice(h, 0, 1))
        let b = hexval(slice(h, 1, 2))
        let c = hexval(slice(h, 2, 3))
        if a < 0 or b < 0 or c < 0 { return nil }
        return [a * 17, b * 17, c * 17]
    }
    if len(h) == 6 {
        let a = hexval(slice(h, 0, 2))
        let b = hexval(slice(h, 2, 4))
        let c = hexval(slice(h, 4, 6))
        if a < 0 or b < 0 or c < 0 { return nil }
        return [a, b, c]
    }
    return nil
}

fn parse_color(text) {
    let s = lower(str_trim(text))
    if s == "" { return nil }
    let n = name_index(s)
    if n >= 0 { return RGBS[n] }
    if str_starts(s, "#") { return parse_hex(slice(s, 1, len(s))) }
    let t = str_replace(str_replace(str_replace(s, "rgb", ""), "(", ""), ")", "")
    t = str_replace(str_replace(t, ",", " "), ";", " ")
    let parts = []
    for w in split(t, " ") {
        if w != "" { push(parts, w) }
    }
    if len(parts) == 3 {
        let ok = true
        for w in parts {
            if not all_digits(w) { ok = false }
        }
        if ok {
            let r = to_int(parts[0])
            let g = to_int(parts[1])
            let b = to_int(parts[2])
            if r > 255 or g > 255 or b > 255 { return nil }
            return [r, g, b]
        }
        return nil
    }
    if len(parts) == 1 { return parse_hex(parts[0]) }
    return nil
}

# ------------------------------------------------------------ copying
fn say(text) {
    status = text
    status_until = os_clock() + 3
}

fn copy_text(label, text) {
    os_clip_set(text)
    say("Copied " + label + ":  " + text)
}

fn copy_hex() { copy_text("hex", hex_of(cr, cg, cb)) }
fn copy_rgb() { copy_text("rgb", "rgb(" + str(cr) + ", " + str(cg) + ", " + str(cb) + ")") }
fn copy_plain() { copy_text("values", str(cr) + ", " + str(cg) + ", " + str(cb)) }

fn copy_name() {
    let ns = names_for(cr, cg, cb)
    if len(ns) == 0 { say("This colour has no CSS name - the closest is " + NAMES[closest_name(cr, cg, cb)]) }
    else { copy_text("name", ns[0]) }
}

# ------------------------------------------------------------ app entry points
fn init(args) {
    load_names()
    refilter()
    win_title("Hex Color")
    if len(args) > 0 {
        let c = parse_color(join(args, " "))
        if c != nil { set_rgb(c[0], c[1], c[2]) }
    }
}

fn apply_typed() {
    let c = nil
    if not moved { c = parse_color(box) }
    if c == nil and len(flt) > 0 {
        if moved or str_trim(box) != "" { c = RGBS[flt[lcur]] }
    }
    if c == nil {
        say("Not a colour - try #ff8800, rgb(255, 136, 0) or a name like navy")
        return nil
    }
    set_rgb(c[0], c[1], c[2])
    let ns = names_for(cr, cg, cb)
    if len(ns) > 0 { say("Colour set: " + ns[0] + "  " + hex_of(cr, cg, cb)) }
    else { say("Colour set: " + hex_of(cr, cg, cb)) }
}

fn click_bar(x, y) {
    let row = -1
    if y == 2 { row = 0 }
    else if y == 4 { row = 1 }
    else if y == 6 { row = 2 }
    if row < 0 or x < BX or x >= BX + BW { return false }
    chan = row
    setc(row, round((x - BX) * 255 / (BW - 1)))
    mode = "sliders"
    return true
}

fn on_click(x, y) {
    if click_bar(x, y) { return nil }
    for b in btns {
        if y == b["y"] and x >= b["x"] and x < b["x"] + 10 {
            if b["name"] == "hex" { copy_hex() }
            else if b["name"] == "rgb" { copy_rgb() }
            else if b["name"] == "plain" { copy_plain() }
            else if b["name"] == "name" { copy_name() }
            return nil
        }
    }
    # a name in the list
    if x >= 46 and y >= 2 and y < 2 + LROWS {
        let k = ltop + (y - 2)
        if k < len(flt) {
            lcur = k
            let c = RGBS[flt[k]]
            set_rgb(c[0], c[1], c[2])
            say("Colour set: " + NAMES[flt[k]] + "  " + hex_of(cr, cg, cb))
        }
        return nil
    }
    # the text box
    if y >= 21 and y <= 23 and x < 44 { mode = "type" }
}

fn type_key(k) {
    if k == "tab" { mode = "sliders" return nil }
    if k == "esc" {
        if box != "" {
            box = ""
            refilter()
        } else { mode = "sliders" }
        return nil
    }
    if k == "enter" { apply_typed() return nil }
    if k == "backspace" {
        if len(box) > 0 {
            box = slice(box, 0, len(box) - 1)
            refilter()
        }
        return nil
    }
    if k == "up" { if lcur > 0 { lcur = lcur - 1 moved = true } see_cursor() return nil }
    if k == "down" { if lcur < len(flt) - 1 { lcur = lcur + 1 moved = true } see_cursor() return nil }
    if k == "pageup" { lcur = max(0, lcur - LROWS) moved = true see_cursor() return nil }
    if k == "pagedown" { lcur = max(0, min(len(flt) - 1, lcur + LROWS)) moved = true see_cursor() return nil }
    if k == "space" { k = " " }
    if len(k) == 1 and len(box) < 40 {
        box = box + k
        refilter()
    }
}

fn event(ev) {
    if ev["type"] == "click" { return on_click(ev["x"], ev["y"]) }
    if ev["type"] == "wheel" {
        ltop = ltop + ev["delta"] * 3
        let mx = max(0, len(flt) - LROWS)
        if ltop > mx { ltop = mx }
        if ltop < 0 { ltop = 0 }
        return nil
    }
    if ev["type"] != "key" { return nil }
    let k = ev["key"]
    if k == " " { k = "space" }
    if len(k) > 1 { k = lower(k) }
    if mode == "type" { return type_key(k) }
    let kl = lower(k)
    if k == "esc" { return "close" }
    if k == "tab" or k == "/" { mode = "type" }
    else if k == "up" { chan = (chan + 2) % 3 }
    else if k == "down" { chan = (chan + 1) % 3 }
    else if k == "left" or k == "-" { setc(chan, getc(chan) - 1) }
    else if k == "right" or k == "+" or k == "=" { setc(chan, getc(chan) + 1) }
    else if k == "pageup" { setc(chan, getc(chan) + 16) }
    else if k == "pagedown" { setc(chan, getc(chan) - 16) }
    else if k == "home" { setc(chan, 0) }
    else if k == "end" { setc(chan, 255) }
    else if kl == "c" or kl == "h" { copy_hex() }
    else if kl == "r" { copy_rgb() }
    else if kl == "p" { copy_plain() }
    else if kl == "n" { copy_name() }
}

fn tick() { }

# ------------------------------------------------------------ drawing
fn button(x, y, label, name, t) {
    win_text(x, y, "[ " + str_pad(label, 6) + " ]", t["selfg"], t["sel"])
    push(btns, {"x": x, "y": y, "name": name})
}

fn draw_slider(row, label, idx, t) {
    let y = 2 + row * 2
    let val = getc(idx)
    let sel = (chan == idx)
    if sel { win_text(1, y, ">", t["accent"], t["bg"]) }
    win_text(3, y, label, t["accent"], t["bg"])
    let mi = round(val * (BW - 1) / 255)
    for i in range(0, BW) {
        let v = round(i * 255 / (BW - 1))
        let r = cr
        let g = cg
        let b = cb
        if idx == 0 { r = v } else if idx == 1 { g = v } else { b = v }
        if i == mi { win_text(BX + i, y, "|", "#000000", "#ffffff") }
        else { win_rect(BX + i, y, 1, 1, hex_of(r, g, b)) }
    }
    win_text(BX + BW + 1, y, str_rjust(val, 3), t["fg"], t["bg"])
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    win_rect(0, 0, sz[0], sz[1], t["bg"])
    btns = []
    win_text(1, 0, " HEX COLOR ", t["selfg"], t["sel"])
    win_text(14, 0, "pick a colour, copy its code", t["dim"], t["bg"])

    draw_slider(0, "R", 0, t)
    draw_slider(1, "G", 1, t)
    draw_slider(2, "B", 2, t)
    win_text(2, 7, "Click a bar, or Up/Down + Left/Right", t["dim"], t["bg"])

    let hx = hex_of(cr, cg, cb)
    let col = lower(hx)
    let fg = ink(cr, cg, cb)
    win_rect(2, 9, 41, 6, col)
    win_text(2 + floor((41 - len(hx)) / 2), 11, hx, fg, col)
    let rg = "rgb(" + str(cr) + ", " + str(cg) + ", " + str(cb) + ")"
    win_text(2 + floor((41 - len(rg)) / 2), 12, rg, fg, col)

    let ns = names_for(cr, cg, cb)
    win_text(2, 16, "HEX", t["accent"], t["bg"])
    win_text(9, 16, hx, t["fg"], t["bg"])
    button(32, 16, "Copy", "hex", t)
    win_text(2, 17, "RGB", t["accent"], t["bg"])
    win_text(9, 17, rg, t["fg"], t["bg"])
    button(32, 17, "Copy", "rgb", t)
    win_text(2, 18, "R,G,B", t["accent"], t["bg"])
    win_text(9, 18, str(cr) + ", " + str(cg) + ", " + str(cb), t["fg"], t["bg"])
    button(32, 18, "Copy", "plain", t)
    win_text(2, 19, "NAME", t["accent"], t["bg"])
    if len(ns) > 0 {
        win_text(9, 19, join(ns, " / "), t["ok"], t["bg"])
        button(32, 19, "Copy", "name", t)
    } else {
        let ci = closest_name(cr, cg, cb)
        win_text(9, 19, "closest: " + NAMES[ci], t["dim"], t["bg"])
    }

    # text box
    let tb = t["panel"]
    win_text(2, 21, "Type a hex code, rgb value or colour name:", t["dim"], t["bg"])
    win_rect(2, 22, 41, 1, tb)
    let shown = box
    if mode == "type" { shown = box + "_" }
    win_text(3, 22, slice(shown, max(0, len(shown) - 38), len(shown)), t["fg"], tb)
    if mode == "type" {
        let pc = nil
        if not moved { pc = parse_color(box) }
        if pc != nil { win_text(2, 23, "Enter -> " + hex_of(pc[0], pc[1], pc[2]), t["ok"], t["bg"]) }
        else { win_text(2, 23, "Enter applies   Up/Down pick from the list   Tab = sliders", t["dim"], t["bg"]) }
    } else {
        win_text(2, 23, "Tab or / to type   C hex  R rgb  P r,g,b  N name", t["dim"], t["bg"])
    }
    if status != "" and os_clock() < status_until {
        win_text(2, 25, slice(status, 0, 80), t["ok"], t["bg"])
    }

    # list of CSS names
    let rx = 46
    win_text(rx, 1, "CSS NAMED COLORS  (" + str(len(flt)) + ")", t["accent"], t["bg"])
    for k in range(0, LROWS) {
        let n = ltop + k
        if n < len(flt) {
            let i = flt[n]
            let c = RGBS[i]
            let y = 2 + k
            let here = (n == lcur and mode == "type")
            let rowbg = t["bg"]
            let rowfg = t["fg"]
            if here {
                rowbg = t["sel"]
                rowfg = t["selfg"]
            }
            win_rect(rx, y, 36, 1, rowbg)
            win_rect(rx, y, 3, 1, hex_of(c[0], c[1], c[2]))
            win_text(rx + 4, y, NAMES[i], rowfg, rowbg)
            win_text(rx + 28, y, hex_of(c[0], c[1], c[2]), t["dim"], rowbg)
            if c[0] == cr and c[1] == cg and c[2] == cb { win_text(rx + 36, y, "*", t["ok"], t["bg"]) }
        }
    }
    if len(flt) == 0 { win_text(rx, 3, "No colour name contains that text.", t["dim"], t["bg"]) }
    win_text(rx, 24, "Click a name to use it  (wheel scrolls)", t["dim"], t["bg"])
}
