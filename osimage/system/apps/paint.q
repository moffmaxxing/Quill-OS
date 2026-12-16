# name: Paint
# icon: P
# group: CREATE
# version: 1.0
# size: 100x33
# mouse: drag
# desc: Draw pictures: any canvas size, hex colours, fill, eraser, shapes. Exports BMP, ICO (website icons) and PNG

let LP = 15                    # width of the tool panel on the left
let tool = "pencil"
let fg = 0
let bg = 16777215
let tgt = "draw"               # which colour the palette changes: draw | back
let size = 1
let fill_shapes = false
let zoom = 2
let ox = 0
let oy = 0
let grid = false
let cw = 32
let ch = 32
let file = ""                  # the .qpaint file on the Quill OS disk ("" = not saved yet)
let msg = ""
let mode = "edit"              # edit | prompt | menu | leave | help
let plabel = ""
let phint = ""
let ptext = ""
let pmode = ""
let menu = nil                 # {"x", "items", "sel"}
let lv_after = ""
let lv_sel = 0
let drawing = false
let drag_seen = false
let lx = 0
let ly = 0
let sx0 = 0
let sy0 = 0
let kb = false                 # the keyboard cursor is shown
let kx = 0
let ky = 0
let px_pos = [0, 0]
let pal = []
let recent = []
let exp_kind = ""
let exp_path = ""
let started = false

let HEX = ["#000000", "#808080", "#800000", "#808000", "#008000", "#008080", "#000080", "#800080", "#c0c0c0", "#ffffff", "#ff0000", "#ffff00", "#00ff00", "#00ffff", "#0000ff", "#ff00ff", "#402010", "#804000", "#ff8000", "#ffc040", "#ffe0a0", "#a0ff40", "#008040", "#40c0a0", "#80c0ff", "#4080ff", "#4040a0", "#8040c0", "#ff80c0", "#ffc0c0", "#606060", "#e0e0e0"]
let TOOLS = [["pencil", "P", "Pencil"], ["eraser", "E", "Eraser"], ["fill", "F", "Fill"], ["spray", "S", "Spray"], ["line", "L", "Line"], ["rect", "R", "Rectangle"], ["ellipse", "O", "Ellipse"], ["pick", "K", "Picker"]]
let PRESETS = [["16 x 16  (small icon)", 16, 16], ["32 x 32  (icon)", 32, 32], ["48 x 48", 48, 48], ["64 x 64", 64, 64], ["128 x 128", 128, 128], ["256 x 256  (large icon)", 256, 256], ["Custom size ...", 0, 0]]

fn say(t) { msg = t }

# ---------------------------------------------------------------------------------------------- helpers
fn vw() { return win_size()[0] - LP }
fn vh() { return win_size()[1] - 5 }
fn pw() { if zoom >= 2 { return zoom } return 1 }
fn view_cols() { return max(1, floor(vw() / pw())) }
fn view_rows() { return max(1, floor(vh() * 2 / zoom)) }

fn clamp_view() {
    ox = max(0, min(ox, max(0, cw - view_cols())))
    oy = max(0, min(oy, max(0, ch - view_rows())))
}

fn refresh_size() {
    let s = os_paint_size()
    cw = s[0]
    ch = s[1]
    kx = max(0, min(kx, cw - 1))
    ky = max(0, min(ky, ch - 1))
    clamp_view()
}

fn fit_zoom() {
    let z = 16
    zoom = 1
    while z >= 2 {
        if cw * z <= vw() and ch * z <= vh() * 2 { zoom = z break }
        z = floor(z / 2)
    }
    if zoom == 1 and cw * 2 <= vw() and ch <= vh() + 4 { zoom = 2 }
    ox = 0
    oy = 0
    clamp_view()
}

fn lum(c) {
    let r = floor(c / 65536)
    let g = floor(c / 256) % 256
    let b = c % 256
    return r * 299 + g * 587 + b * 114
}

fn hexs(c) { return os_paint_hex(c) }

fn swatch(x, y, w, c) {
    if c < 0 { win_text(x, y, str_rep("▒", w), "#808080", "#ffffff") }
    else { win_rect(x, y, w, 1, hexs(c)) }
}

fn title_now() {
    let n = "untitled"
    if file != "" {
        let parts = split(file, "/")
        n = parts[len(parts) - 1]
    }
    let star = ""
    if os_paint_dirty() { star = "*" }
    win_title("Paint - " + n + star)
}

fn base_name() {
    if file == "" { return "picture" }
    let parts = split(file, "/")
    let n = parts[len(parts) - 1]
    if str_ends(lower(n), ".qpaint") { n = slice(n, 0, len(n) - 7) }
    return n
}

fn add_recent(c) {
    if c < 0 { return nil }
    for p in pal { if p == c { return nil } }
    let out = [c]
    for r in recent {
        if r != c and len(out) < 12 { push(out, r) }
    }
    recent = out
}

fn set_color(c) {
    if tgt == "back" { bg = c } else { fg = c }
    add_recent(c)
}

fn tool_name() {
    for t in TOOLS { if t[0] == tool { return t[2] } }
    return tool
}

fn pick_tool(name) {
    if drawing { end_stroke() }
    tool = name
    say("Tool: " + tool_name())
}

fn init(args) {
    for h in HEX { push(pal, os_paint_color(h)) }
    fg = 0
    bg = 16777215
    os_paint_new(32, 32, 16777215)
    os_paint_clean()
    refresh_size()
    fit_zoom()
    title_now()
    if len(args) > 0 { open_path(args[0]) }
    say("Welcome!  Click or drag on the picture to draw.  F1 = help,  H = type a hex colour")
}

# ---------------------------------------------------------------------------------------------- drawing
fn ink() {
    if tool == "eraser" { return -1 }
    return fg
}

fn inside(x, y) { return x >= 0 and y >= 0 and x < cw and y < ch }

fn shape_preview(x, y) {
    os_paint_restore()
    if tool == "line" { os_paint_line(sx0, sy0, x, y, fg, size) }
    else if tool == "rect" { os_paint_rect(sx0, sy0, x, y, fg, size, fill_shapes) }
    else if tool == "ellipse" { os_paint_ellipse(sx0, sy0, x, y, fg, size, fill_shapes) }
}

fn is_shape() { return tool == "line" or tool == "rect" or tool == "ellipse" }

fn ptr_down(x, y) {
    px_pos = [x, y]
    if tool == "pick" {
        if inside(x, y) {
            let c = os_paint_get(x, y)
            if c != nil {
                set_color(c)
                say("Picked " + hexs(c))
            }
        }
        return nil
    }
    if not inside(x, y) and not is_shape() { return nil }
    if tool == "fill" {
        os_paint_begin()
        let n = os_paint_fill(x, y, fg)
        if n == 0 { os_paint_cancel() say("Nothing to fill - that area is already this colour") }
        else { say("Filled " + str(n) + " pixels") }
        title_now()
        return nil
    }
    os_paint_begin()
    drawing = true
    lx = x ly = y sx0 = x sy0 = y
    if tool == "pencil" or tool == "eraser" { os_paint_dot(x, y, ink(), size) }
    else if tool == "spray" { os_paint_spray(x, y, fg, size) }
    else { shape_preview(x, y) }
    title_now()
}

fn ptr_move(x, y) {
    px_pos = [x, y]
    if not drawing { return nil }
    if tool == "pencil" or tool == "eraser" { os_paint_line(lx, ly, x, y, ink(), size) }
    else if tool == "spray" { os_paint_spray(x, y, fg, size) }
    else if is_shape() { shape_preview(x, y) }
    lx = x
    ly = y
}

fn end_stroke() {
    drawing = false
    title_now()
}

fn ptr_up(x, y) {
    if not drawing { return nil }
    ptr_move(x, y)
    end_stroke()
}

fn cancel_stroke() {
    if drawing {
        os_paint_cancel()
        drawing = false
        say("Cancelled")
        title_now()
    }
}

fn to_canvas(sx, sy) {
    let cx = ox + floor((sx - LP) / pw())
    let cy = 0
    if zoom == 1 { cy = oy + 2 * (sy - 1) } else { cy = oy + floor((sy - 1) * 2 / zoom) }
    return [cx, cy]
}

fn in_view(sx, sy) { return sx >= LP and sy >= 1 and sy <= vh() }

# ---------------------------------------------------------------------------------------------- files
fn do_undo() {
    if drawing { cancel_stroke() return nil }
    if os_paint_undo() { refresh_size() say("Undone") } else { say("Nothing to undo") }
    title_now()
}

fn do_redo() {
    if os_paint_redo() { refresh_size() say("Redone") } else { say("Nothing to redo") }
    title_now()
}

fn new_canvas(w, h, transparent) {
    let c = bg
    if transparent or c < 0 { c = -1 }
    else { c = 16777215 }
    let r = os_try(os_paint_new, [w, h, c])
    if not r["ok"] { say(r["error"]) return nil }
    file = ""
    os_paint_clean()
    refresh_size()
    fit_zoom()
    kx = 0
    ky = 0
    say("New canvas " + str(cw) + " x " + str(ch) + ".  Zoom " + str(zoom) + " (+ / - changes it)")
    title_now()
}

fn ensure_dir() {
    let home = "/home/" + os_user()
    let d = home + "/paintings"
    if not fs_isdir(d) { fs_mkdir(d) }
    return d
}

fn save_to(p) {
    let r = os_try(fs_write, [p, os_paint_text()])
    if not r["ok"] { say("Could not save: " + r["error"]) return false }
    file = p
    os_paint_clean()
    say("Saved " + p + "   (File > Export makes a .bmp / .ico / .png)")
    title_now()
    return true
}

fn do_save() {
    if file == "" { ask_text("saveas", "Save picture as (a name, or a full path):", "Saved on the Quill OS disk as a .qpaint file", ensure_dir() + "/untitled.qpaint") return false }
    return save_to(file)
}

fn open_path(p) {
    let q = str_trim(p)
    q = str_replace(q, "\"", "")
    if q == "" { return nil }
    if str_ends(lower(q), ".qpaint") {
        let t = os_try(fs_read, [q])
        if not t["ok"] { say("Could not open " + q + ": " + t["error"]) return nil }
        let r = os_try(os_paint_load, [t["value"]])
        if not r["ok"] { say(r["error"]) return nil }
        file = q
    } else {
        let r = os_try(os_paint_import, [q])
        if not r["ok"] { say(r["error"]) return nil }
        file = ""
    }
    os_paint_clean()
    refresh_size()
    fit_zoom()
    say("Opened " + q + "  (" + str(cw) + " x " + str(ch) + ")")
    title_now()
}

fn export_default(ext) {
    return "%USERPROFILE%\\Documents\\Quill\\Paint\\" + base_name() + "." + ext
}

fn start_export(kind) {
    exp_kind = kind
    let t = "BMP"
    let h = "24-bit bitmap.  Transparent areas become the Back colour."
    if kind == "ico" { t = "ICO" h = "A website / Windows icon.  The next question asks which sizes to put in it." }
    if kind == "png" { t = "PNG" h = "Keeps transparency.  Good for websites." }
    ask_text("export", "Export " + t + " to this file on your computer:", h, export_default(kind))
}

fn do_export(path, sizes) {
    let bgc = bg
    if bgc < 0 { bgc = 16777215 }
    let r = os_try(os_paint_export, [exp_kind, path, sizes, bgc])
    if not r["ok"] { say("Could not export: " + r["error"]) return nil }
    say("Exported " + r["value"][1] + "  (" + str(r["value"][0]) + " bytes)")
}

# ---------------------------------------------------------------------------------------------- prompts and menus
fn ask_text(kind, label, hint, start) {
    mode = "prompt"
    pmode = kind
    plabel = label
    phint = hint
    ptext = start
}

fn finish_prompt() {
    let text = str_trim(ptext)
    let kind = pmode
    mode = "edit"
    if text == "" { say("Cancelled") return nil }
    if kind == "newsize" {
        let d = os_paint_dims(text)
        if d == nil { say("Type a size like  64x64  or  48 x 32  (add  transparent  for a see-through canvas)") return nil }
        new_canvas(d["w"], d["h"], d["transparent"])
    }
    else if kind == "hex" {
        let low = lower(text)
        let t2 = tgt
        if str_starts(low, "bg ") or str_starts(low, "back ") { tgt = "back" text = str_trim(slice(text, str_find(text, " ", 0))) }
        else if str_starts(low, "fg ") or str_starts(low, "draw ") { tgt = "draw" text = str_trim(slice(text, str_find(text, " ", 0))) }
        let c = os_paint_color(text)
        if c == nil { say("That is not a colour.  Try  #ff8800,  ff8800,  #f80  or  255 136 0") tgt = t2 return nil }
        set_color(c)
        say("Colour set to " + hexs(c))
        tgt = t2
    }
    else if kind == "resize" {
        let d = os_paint_dims(text)
        if d == nil { say("Type a size like  64x64  (add  center  or  br  to anchor the old picture)") return nil }
        let fillc = bg
        if d["transparent"] { fillc = -1 }
        os_paint_begin()
        let r = os_try(os_paint_resize, [d["w"], d["h"], fillc, d["anchor"], d["anchor"]])
        if not r["ok"] { os_paint_cancel() say(r["error"]) return nil }
        refresh_size()
        say("Canvas is now " + str(cw) + " x " + str(ch))
    }
    else if kind == "scale" {
        let d = os_paint_dims(text)
        if d == nil { say("Type a size like  64x64") return nil }
        os_paint_begin()
        let r = os_try(os_paint_scale, [d["w"], d["h"]])
        if not r["ok"] { os_paint_cancel() say(r["error"]) return nil }
        refresh_size()
        say("Picture stretched to " + str(cw) + " x " + str(ch))
    }
    else if kind == "saveas" {
        let p = text
        if not str_starts(p, "/") { p = ensure_dir() + "/" + p }
        if not str_ends(lower(p), ".qpaint") { p = p + ".qpaint" }
        let ok = save_to(p)
        if ok and lv_after != "" {
            let a = lv_after
            lv_after = ""
            return proceed(a)
        }
    }
    else if kind == "open" { open_path(text) }
    else if kind == "export" {
        exp_path = text
        if exp_kind == "ico" {
            ask_text("icosizes", "Icon sizes (pixels, separated by commas):", "16, 32, 48 suit browsers; 256 is for large Windows icons. Website icon: 16, 32, 48", "16, 32, 48, 256")
        } else { do_export(text, []) }
    }
    else if kind == "icosizes" {
        let sz = os_paint_sizes(text)
        if sz == nil { say("Sizes must be numbers from 1 to 256, like  16, 32, 48") return nil }
        do_export(exp_path, sz)
    }
    title_now()
}

fn prompt_key(k) {
    if k == "enter" { finish_prompt() }
    else if k == "esc" { mode = "edit" lv_after = "" say("Cancelled") }
    else if k == "backspace" { if len(ptext) > 0 { ptext = slice(ptext, 0, len(ptext) - 1) } }
    else if k == "ctrl-u" { ptext = "" }
    else if k == "ctrl-v" {
        let t = os_clip_get()
        t = str_replace(str_replace(t, "\r", ""), "\n", "")
        ptext = ptext + t
    }
    else if len(k) == 1 and ord(k) >= 32 and len(ptext) < 240 { ptext = ptext + k }
}

fn open_menu(name) {
    let items = []
    let x = 1
    if name == "file" {
        items = [["New canvas ...", "ctrl-n", "new"], ["Open picture ...", "ctrl-o", "open"], ["Open from this computer ...", "", "openpc"], ["Save", "ctrl-s", "save"], ["Save as ...", "", "saveas"],
                 ["Export BMP ...", "", "exbmp"], ["Export ICO (website icon) ...", "", "exico"], ["Export PNG ...", "", "expng"], ["Quit", "esc", "quit"]]
        x = 1
    }
    else if name == "edit" {
        items = [["Undo", "ctrl-z", "undo"], ["Redo", "ctrl-y", "redo"], ["Type a hex colour ...", "H", "hex"], ["Swap colours", "X", "swap"], ["Palette changes: draw / back colour", "B", "tgt"],
                 ["Replace this colour everywhere (click it)", "", "replace"], ["Clear canvas (Back colour)", "", "clear"]]
        x = 7
    }
    else if name == "image" {
        items = [["Canvas size ...", "", "resize"], ["Stretch picture to size ...", "", "scale"], ["Flip left / right", "", "fliph"], ["Flip up / down", "", "flipv"], ["Rotate 90 degrees", "", "rot"],
                 ["Invert colours", "", "invert"], ["Zoom in", "+", "zin"], ["Zoom out", "-", "zout"], ["Pixel grid on / off", "G", "grid"]]
        x = 13
    }
    else { mode = "help" return nil }
    menu = {"x": x, "items": items, "sel": 0, "name": name}
    mode = "menu"
}

fn menu_geom() {
    let w = 0
    for it in menu["items"] {
        let n = len(it[0]) + len(it[1]) + 6
        if n > w { w = n }
    }
    return [menu["x"], 1, w + 2, len(menu["items"]) + 2]
}

fn run_action(a) {
    if a == "new" { new_dialog() }
    else if a == "open" { ask_text("open", "Open:  a picture saved in Quill OS (.qpaint), or the full path of a BMP / PNG on your computer", "e.g. /home/" + os_user() + "/paintings/logo.qpaint   or   C:\\Users\\me\\Pictures\\logo.png", "/home/" + os_user() + "/paintings/") }
    else if a == "openpc" {
        let p = host_pick("%USERPROFILE%\\Pictures")
        if p != nil { open_path(p) }
    }
    else if a == "save" { do_save() }
    else if a == "saveas" { ask_text("saveas", "Save picture as (a name, or a full path):", "Saved on the Quill OS disk as a .qpaint file", ensure_dir() + "/" + base_name() + ".qpaint") }
    else if a == "exbmp" { start_export("bmp") }
    else if a == "exico" { start_export("ico") }
    else if a == "expng" { start_export("png") }
    else if a == "quit" { return "quit" }
    else if a == "undo" { do_undo() }
    else if a == "redo" { do_redo() }
    else if a == "hex" { ask_text("hex", "Colour (hex) - paste or type it:", "#ff8800   ff8800   #f80   255 136 0   transparent      (start with  bg  to set the Back colour)", "") }
    else if a == "swap" { swap_colors() }
    else if a == "tgt" { toggle_tgt() }
    else if a == "replace" { say("Click the colour you want to replace with the Draw colour") tool = "replace" }
    else if a == "clear" { os_paint_begin() os_paint_clear(bg) say("Canvas cleared") title_now() }
    else if a == "resize" { ask_text("resize", "New canvas size (width x height):", "The picture keeps its pixels from the top-left.  Add  center  or  br  to move it; add  transparent  for a see-through new area", str(cw) + "x" + str(ch)) }
    else if a == "scale" { ask_text("scale", "Stretch the picture to (width x height):", "Pixels are enlarged or dropped, the picture is not smoothed", str(cw) + "x" + str(ch)) }
    else if a == "fliph" { os_paint_begin() os_paint_flip("h") say("Flipped left / right") title_now() }
    else if a == "flipv" { os_paint_begin() os_paint_flip("v") say("Flipped up / down") title_now() }
    else if a == "rot" { os_paint_begin() os_paint_rotate(1) refresh_size() say("Rotated 90 degrees") title_now() }
    else if a == "invert" { os_paint_begin() os_paint_invert() say("Colours inverted") title_now() }
    else if a == "zin" { set_zoom(1) }
    else if a == "zout" { set_zoom(-1) }
    else if a == "grid" { grid = not grid }
    return nil
}

fn new_dialog() {
    menu = {"x": 1, "items": [], "sel": 1, "name": "new"}
    for p in PRESETS { push(menu["items"], [p[0], "", "preset"]) }
    mode = "menu"
}

fn swap_colors() {
    let t = fg
    fg = bg
    bg = t
    if fg < 0 { fg = 0 }
    say("Colours swapped")
}

fn toggle_tgt() {
    if tgt == "draw" { tgt = "back" say("The palette now changes the BACK colour (B switches back)") }
    else { tgt = "draw" say("The palette now changes the DRAWING colour") }
}

fn set_zoom(d) {
    let zs = [1, 2, 4, 8, 16]
    let i = 0
    let at = 1
    for z in zs {
        if z == zoom { at = i }
        i = i + 1
    }
    at = max(0, min(len(zs) - 1, at + d))
    zoom = zs[at]
    clamp_view()
    if zoom == 1 { say("Zoom 1: a small preview (two pixel rows per text row).  Zoom 2 or more is for exact drawing.") }
    else { say("Zoom " + str(zoom)) }
}

fn proceed(after) {
    if after == "quit" { return "close" }
    if after == "new" { new_dialog() }
    if after == "open" { run_action("open") }
    return nil
}

fn ask_leave(after) {
    lv_after = after
    lv_sel = 0
    mode = "leave"
}

fn can_close() {
    if os_paint_dirty() and mode != "leave" {
        ask_leave("quit")
        return false
    }
    if mode == "leave" { return false }
    return true
}

fn leave_key(k) {
    let c = lower(k)
    if k == "left" or k == "up" or k == "shift-tab" { lv_sel = (lv_sel + 2) % 3 return nil }
    if k == "right" or k == "down" or k == "tab" { lv_sel = (lv_sel + 1) % 3 return nil }
    if k == "enter" {
        if lv_sel == 1 { c = "d" } else if lv_sel == 2 { c = "c" } else { c = "s" }
    }
    if c == "s" or c == "y" {
        mode = "edit"
        let after = lv_after
        if file == "" {
            do_save()
            return nil
        }
        if save_to(file) {
            lv_after = ""
            return proceed(after)
        }
    }
    else if c == "d" or c == "n" {
        mode = "edit"
        os_paint_clean()
        let after = lv_after
        lv_after = ""
        return proceed(after)
    }
    else if k == "esc" or c == "c" { mode = "edit" lv_after = "" }
    return nil
}

# ---------------------------------------------------------------------------------------------- keys
fn move_cursor(dx, dy) {
    kb = true
    kx = max(0, min(cw - 1, kx + dx))
    ky = max(0, min(ch - 1, ky + dy))
    if kx < ox { ox = kx }
    if kx >= ox + view_cols() { ox = kx - view_cols() + 1 }
    if ky < oy { oy = ky }
    if ky >= oy + view_rows() { oy = ky - view_rows() + 1 }
    clamp_view()
    px_pos = [kx, ky]
    if drawing { ptr_move(kx, ky) }
}

fn on_key(k) {
    if k == "ctrl-z" { do_undo() return nil }
    if k == "ctrl-y" or k == "alt-z" { do_redo() return nil }
    if k == "ctrl-n" { if os_paint_dirty() { ask_leave("new") } else { new_dialog() } return nil }
    if k == "ctrl-o" { if os_paint_dirty() { ask_leave("open") } else { run_action("open") } return nil }
    if k == "ctrl-s" { do_save() return nil }
    if k == "ctrl-e" { start_export("bmp") return nil }
    if k == "f1" or k == "?" { mode = "help" return nil }
    if k == "f2" { open_menu("file") return nil }
    if k == "f3" { open_menu("edit") return nil }
    if k == "f4" { open_menu("image") return nil }
    if k == "esc" {
        if drawing { cancel_stroke() return nil }
        if tool == "replace" { tool = "pencil" say("Cancelled") return nil }
        if not can_close() { return nil }
        return "close"
    }
    if k == "left" { move_cursor(-1, 0) return nil }
    if k == "right" { move_cursor(1, 0) return nil }
    if k == "up" { move_cursor(0, -1) return nil }
    if k == "down" { move_cursor(0, 1) return nil }
    if k == "ctrl-left" { ox = max(0, ox - 4) clamp_view() return nil }
    if k == "ctrl-right" { ox = ox + 4 clamp_view() return nil }
    if k == "pageup" { oy = max(0, oy - floor(view_rows() / 2)) clamp_view() return nil }
    if k == "pagedown" { oy = oy + floor(view_rows() / 2) clamp_view() return nil }
    if k == "home" { ox = 0 oy = 0 return nil }
    if k == " " or k == "enter" {
        kb = true
        if tool == "replace" { replace_at(kx, ky) return nil }
        if drawing { ptr_up(kx, ky) say("Pen up") }
        else {
            ptr_down(kx, ky)
            if drawing and (tool == "pencil" or tool == "eraser" or tool == "spray") { say("Pen down - move with the arrow keys, Space lifts it") }
            else if drawing { say("Start point set - move, then press Space for the end point") }
        }
        return nil
    }
    if len(k) != 1 { return nil }
    let c = lower(k)
    for t in TOOLS {
        if lower(t[1]) == c { pick_tool(t[0]) return nil }
    }
    if k == "[" { size = max(1, size - 1) say("Brush size " + str(size)) }
    else if k == "]" { size = min(16, size + 1) say("Brush size " + str(size)) }
    else if k == "+" or k == "=" { set_zoom(1) }
    else if k == "-" or k == "_" { set_zoom(-1) }
    else if c == "g" { grid = not grid }
    else if c == "h" or c == "c" { run_action("hex") }
    else if c == "x" { swap_colors() }
    else if c == "b" { toggle_tgt() }
    else if c == "v" { fill_shapes = not fill_shapes if fill_shapes { say("Rectangles and ellipses are filled") } else { say("Rectangles and ellipses are outlines") } }
    else if c == "z" { do_undo() }
    else if c == "y" { do_redo() }
    return nil
}

fn replace_at(x, y) {
    tool = "pencil"
    if not inside(x, y) { return nil }
    os_paint_begin()
    let n = os_paint_replace(x, y, fg)
    if n == 0 { os_paint_cancel() say("Nothing changed") }
    else { say("Replaced " + str(n) + " pixels") }
    title_now()
}

fn menu_key(k) {
    let n = len(menu["items"])
    if k == "up" { menu["sel"] = (menu["sel"] + n - 1) % n }
    else if k == "down" { menu["sel"] = (menu["sel"] + 1) % n }
    else if k == "esc" { mode = "edit" }
    else if k == "left" or k == "right" {
        let names = ["file", "edit", "image"]
        let i = 0
        let at = 0
        for nm in names { if nm == menu["name"] { at = i } i = i + 1 }
        if menu["name"] != "new" {
            if k == "left" { at = (at + 2) % 3 } else { at = (at + 1) % 3 }
            open_menu(names[at])
        }
    }
    else if k == "enter" { return menu_pick(menu["sel"]) }
    return nil
}

fn menu_pick(i) {
    let it = menu["items"][i]
    let name = menu["name"]
    mode = "edit"
    if it[2] == "preset" {
        let p = PRESETS[i]
        if p[1] == 0 { ask_text("newsize", "Canvas size (width x height):", "e.g. 64x64   or   100 x 60 transparent   (largest 512 x 512)", "64x64") }
        else { new_canvas(p[1], p[2], false) }
        return nil
    }
    let r = run_action(it[2])
    if r == "quit" {
        if not can_close() { return nil }
        return "close"
    }
    return nil
}

fn event(ev) {
    let sz = win_size()
    let t = ev["type"]
    if t == "key" {
        let k = ev["key"]
        if mode == "prompt" { prompt_key(k) return nil }
        if mode == "menu" { return menu_key(k) }
        if mode == "leave" { return leave_key(k) }
        if mode == "help" { mode = "edit" return nil }
        return on_key(k)
    }
    if mode != "edit" and t != "click" { return nil }
    if t == "wheel" {
        oy = max(0, oy + ev["delta"] * 3)
        clamp_view()
        return nil
    }
    if t == "hwheel" {
        ox = max(0, ox + ev["delta"] * 4)
        clamp_view()
        return nil
    }
    if t == "drag" {
        drag_seen = true
        if drawing {
            let c = to_canvas(max(LP, ev["x"]), max(1, ev["y"]))
            ptr_move(c[0], c[1])
        }
        return nil
    }
    if t == "release" {
        drag_seen = true
        if drawing {
            let c = to_canvas(max(LP, ev["x"]), max(1, ev["y"]))
            ptr_up(c[0], c[1])
        }
        return nil
    }
    if t == "click" { return on_click(ev["x"], ev["y"], sz) }
    return nil
}

fn on_click(x, y, sz) {
    if mode == "help" { mode = "edit" return nil }
    if mode == "leave" {
        let g = leave_geom(sz)
        if y == g[1] + 4 {
            if x >= g[0] + 2 and x < g[0] + 10 { return leave_key("s") }
            if x >= g[0] + 13 and x < g[0] + 27 { return leave_key("d") }
            if x >= g[0] + 29 and x < g[0] + 39 { return leave_key("esc") }
        }
        return nil
    }
    if mode == "prompt" { return nil }
    if mode == "menu" {
        let g = menu_geom()
        if x > g[0] and x < g[0] + g[2] - 1 and y > g[1] and y < g[1] + g[3] - 1 { return menu_pick(y - g[1] - 1) }
        mode = "edit"
        return nil
    }
    if y == 0 {
        if x >= 1 and x < 6 { open_menu("file") }
        else if x >= 7 and x < 12 { open_menu("edit") }
        else if x >= 13 and x < 19 { open_menu("image") }
        else if x >= 20 and x < 25 { mode = "help" }
        return nil
    }
    let h = sz[1]
    if x >= LP and y >= 1 and y <= vh() {
        let c = to_canvas(x, y)
        kb = false
        if tool == "replace" { replace_at(c[0], c[1]) return nil }
        if drawing and not drag_seen and is_shape() { ptr_up(c[0], c[1]) return nil }
        ptr_down(c[0], c[1])
        return nil
    }
    if x < LP and y >= 2 and y < 2 + len(TOOLS) { pick_tool(TOOLS[y - 2][0]) return nil }
    if x < LP and y == 11 {
        if x <= 6 { size = max(1, size - 1) } else if x >= 11 { size = min(16, size + 1) }
        say("Brush size " + str(size))
        return nil
    }
    if x < LP and y == 12 { fill_shapes = not fill_shapes return nil }
    if x < LP and y == 13 {
        if x <= 6 { set_zoom(-1) } else if x >= 11 { set_zoom(1) }
        return nil
    }
    if x < LP and y == 14 { grid = not grid return nil }
    if x < LP and y >= h - 4 and y <= h - 3 {
        if y == h - 4 { tgt = "draw" } else { tgt = "back" }
        run_action("hex")
        return nil
    }
    if y == h - 4 or y == h - 3 {
        let i = floor((x - LP) / 3)
        if i >= 0 and i < 16 {
            let c = pal[i + (y - (h - 4)) * 16]
            set_color(c)
            return nil
        }
    }
    if y == h - 2 and x >= LP + 9 {
        let i = floor((x - LP - 9) / 3)
        if i >= 0 and i < len(recent) { set_color(recent[i]) }
    }
    if y == h - 4 and x >= LP + 50 { run_action("hex") }
    return nil
}

# ---------------------------------------------------------------------------------------------- drawing the window
fn leave_geom(sz) {
    let bw = 44
    return [max(0, floor((sz[0] - bw) / 2)), max(0, floor(sz[1] / 2) - 3), bw, 7]
}

fn box(t, x, y, bw, bh, title) {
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

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    clamp_view()
    win_rect(0, 0, w, h, t["panel"])
    # --- top bar
    win_rect(0, 0, w, 1, t["accent"])
    win_text(0, 0, " File  Edit  Image  Help", t["titlefg"], t["accent"])
    let hint = "CTRL Z undo   CTRL Y redo   F1 help"
    if w > 70 { win_text(w - len(hint) - 1, 0, hint, t["titlefg"], t["accent"]) }
    # --- tools
    win_text(1, 1, "TOOLS", t["dim"], t["panel"])
    let y = 2
    for tl in TOOLS {
        let line = " " + tl[1] + "  " + tl[2]
        if tl[0] == tool { win_rect(0, y, LP - 1, 1, t["sel"]) win_text(0, y, str_pad(line, LP - 1), t["selfg"], t["sel"]) }
        else { win_text(0, y, line, t["fg"], t["panel"]) }
        y = y + 1
    }
    if tool == "replace" { win_text(0, 10, " Click a colour", t["warn"], t["panel"]) }
    win_text(0, 11, " Size  < " + str(size) + " >", t["fg"], t["panel"])
    let fs = "off"
    if fill_shapes { fs = "on" }
    win_text(0, 12, " Fill  " + fs, t["fg"], t["panel"])
    win_text(0, 13, " Zoom  < " + str(zoom) + " >", t["fg"], t["panel"])
    let gs = "off"
    if grid { gs = "on" }
    win_text(0, 14, " Grid  " + gs, t["fg"], t["panel"])
    win_text(0, 16, " Canvas", t["dim"], t["panel"])
    win_text(0, 17, " " + str(cw) + " x " + str(ch), t["fg"], t["panel"])
    win_text(0, 19, " [ ]  size", t["dim"], t["panel"])
    win_text(0, 20, " + -  zoom", t["dim"], t["panel"])
    win_text(0, 21, " Space pen", t["dim"], t["panel"])
    win_text(0, 22, " Arrows move", t["dim"], t["panel"])
    win_text(0, 23, " H hex colour", t["dim"], t["panel"])
    win_text(0, 24, " X swap B back", t["dim"], t["panel"])
    # --- the picture
    if kb { os_paint_draw(LP, 1, vw(), vh(), ox, oy, zoom, kx, ky, grid) }
    else { os_paint_draw(LP, 1, vw(), vh(), ox, oy, zoom, nil, nil, grid) }
    # --- colours
    win_text(0, h - 4, " Draw", t["fg"], t["panel"])
    swatch(6, h - 4, 7, fg)
    win_text(0, h - 3, " Back", t["fg"], t["panel"])
    swatch(6, h - 3, 7, bg)
    if tgt == "draw" { win_text(13, h - 4, "<", t["accent"], t["panel"]) } else { win_text(13, h - 3, "<", t["accent"], t["panel"]) }
    let i = 0
    while i < 32 {
        let c = pal[i]
        let px = LP + (i % 16) * 3
        let py = h - 4 + floor(i / 16)
        win_rect(px, py, 3, 1, hexs(c))
        let mark = ""
        if c == fg { mark = "D" }
        if c == bg { mark = "B" }
        if c == fg and c == bg { mark = "*" }
        if mark != "" {
            let fgc = "#ffffff"
            if lum(c) > 128000 { fgc = "#000000" }
            win_text(px + 1, py, mark, fgc, hexs(c))
        }
        i = i + 1
    }
    win_text(LP, h - 2, " Custom ", t["dim"], t["panel"])
    let n = 0
    for rc in recent {
        win_rect(LP + 9 + n * 3, h - 2, 3, 1, hexs(rc))
        n = n + 1
    }
    if n == 0 { win_text(LP + 9, h - 2, "(press H and type a hex colour)", t["dim"], t["panel"]) }
    win_text(LP + 50, h - 4, "Draw " + hexs(fg), t["fg"], t["panel"])
    win_text(LP + 50, h - 3, "Back " + hexs(bg), t["fg"], t["panel"])
    # --- status
    win_rect(0, h - 1, w, 1, t["bg"])
    let pos = "x " + str(px_pos[0]) + "  y " + str(px_pos[1]) + " "
    let left_text = msg
    if left_text == "" { left_text = tool_name() + "   size " + str(size) + "   zoom " + str(zoom) }
    win_text(0, h - 1, slice(" " + left_text, 0, max(0, w - len(pos) - 1)), t["fg"], t["bg"])
    win_text(w - len(pos), h - 1, pos, t["dim"], t["bg"])
    # --- boxes
    if mode == "prompt" { draw_prompt(t, w, h) }
    if mode == "menu" { draw_menu(t) }
    if mode == "leave" { draw_leave(t, sz) }
    if mode == "help" { draw_help(t, w, h) }
}

fn draw_prompt(t, w, h) {
    let bw = min(w - 4, 90)
    let bx = floor((w - bw) / 2)
    let by = max(1, floor(h / 2) - 3)
    box(t, bx, by, bw, 7, "Paint")
    win_text(bx + 2, by + 1, slice(plabel, 0, bw - 4), t["fg"], t["bg"])
    win_rect(bx + 2, by + 3, bw - 4, 1, t["panel"])
    let shown = ptext
    let room = bw - 6
    if len(shown) > room { shown = slice(shown, len(shown) - room) }
    win_text(bx + 3, by + 3, shown + "_", t["fg"], t["panel"])
    win_text(bx + 2, by + 5, slice(phint, 0, bw - 4), t["dim"], t["bg"])
}

fn draw_menu(t) {
    let g = menu_geom()
    box(t, g[0], g[1], g[2], g[3], "")
    let i = 0
    for it in menu["items"] {
        let yy = g[1] + 1 + i
        let line = " " + it[0]
        let key = it[1]
        let gap = g[2] - 2 - len(line) - len(key) - 1
        if gap < 1 { gap = 1 }
        line = line + str_rep(" ", gap) + key + " "
        if i == menu["sel"] { win_rect(g[0] + 1, yy, g[2] - 2, 1, t["sel"]) win_text(g[0] + 1, yy, slice(line, 0, g[2] - 2), t["selfg"], t["sel"]) }
        else { win_text(g[0] + 1, yy, slice(line, 0, g[2] - 2), t["fg"], t["bg"]) }
        i = i + 1
    }
}

fn draw_leave(t, sz) {
    let g = leave_geom(sz)
    box(t, g[0], g[1], g[2], g[3], "Unsaved picture")
    win_text(g[0] + 2, g[1] + 2, "Save your changes before you go on?", t["fg"], t["bg"])
    let labels = ["[ Save ]", "[ Don't save ]", "[ Cancel ]"]
    let xs = [2, 13, 29]
    let i = 0
    for lb in labels {
        if i == lv_sel { win_text(g[0] + xs[i], g[1] + 4, lb, t["selfg"], t["sel"]) }
        else { win_text(g[0] + xs[i], g[1] + 4, lb, t["fg"], t["bg"]) }
        i = i + 1
    }
    win_text(g[0] + 2, g[1] + 5, "Arrow keys / Tab choose, Enter confirms", t["dim"], t["bg"])
}

fn draw_help(t, w, h) {
    let lines = [
        "PAINT  -  draw with the mouse (click and drag) or the keyboard",
        "",
        "TOOLS    P pencil   E eraser (makes see-through pixels)   F fill   S spray",
        "         L line   R rectangle   O ellipse   K picker (copies a colour)",
        "         V fill shapes on / off      [ and ]  brush size",
        "COLOURS  click a palette colour      H  type or paste a hex colour (#ff8800)",
        "         X swap Draw / Back          B  make the palette change the Back colour",
        "VIEW     + and -  zoom (zoom 1 is a small preview)     G grid",
        "         mouse wheel / sideways wheel / CTRL Left Right / PgUp PgDn  scroll",
        "KEYBOARD arrows move the cross, Space = pen down / up (shapes: start / end point)",
        "FILES    CTRL N new canvas (any size up to 512 x 512)   CTRL O open   CTRL S save",
        "         File > Export BMP / ICO / PNG writes a real file on your computer",
        "         An ICO can hold several sizes (16, 32, 48, 256) - ideal for a website icon",
        "EDIT     CTRL Z undo   CTRL Y redo   Esc cancels a shape you are drawing",
        "IMAGE    canvas size, stretch, flip, rotate, invert (menu Image)",
        "",
        "Press any key to close this help"]
    let bw = min(w - 2, 86)
    let bh = len(lines) + 2
    let bx = floor((w - bw) / 2)
    let by = max(0, floor((h - bh) / 2))
    box(t, bx, by, bw, bh, "Paint help")
    let i = 0
    for ln in lines {
        win_text(bx + 2, by + 1 + i, slice(ln, 0, bw - 4), t["fg"], t["bg"])
        i = i + 1
    }
}
