# name: Jukebox
# icon: J
# group: MEDIA
# version: 1.0
# size: 100x33
# desc: Plays .qav songs - one voice, with lyrics that follow the notes and little text pictures (ENTER plays, SPACE pauses, E edits in the Music Composer)

# Songs are plain text files ending in .qav.  The built-in ones come with Quill OS (press 1); yours go in
# /home/<you>/songs (press 2).  The song keeps playing when you leave the Jukebox (Terminal: play stop).
# E opens a song in the Music Composer (a built-in song is copied to your songs folder first, so you can change it).
#
# Keys: Up/Down choose   Enter play or open   Backspace up one folder   Space pause / resume   S stop
#       Left/Right jump 5 s   [ ] speed   L loop   A play the next song by itself   N next   P previous
#       E edit the song in the Music Composer   + - volume   M mute   1 built-in songs   2 my songs   Esc leave

let LIB = "@songs"           # the built-in songs: a pretend folder that every user can open
let cur = "@songs"
let entries = []
let sel = 0
let top = 0
let msg = ""
let msg_until = 0
let last_click = -1
let info = nil            # what the system says about the song that is playing: title, lyrics, scenes ...
let my_sid = -1
let auto = true           # go on to the next song by itself
let ended_seen = false
let wave_t = 0

fn say(t) {
    msg = t
    msg_until = os_clock() + 4
}

fn clean(n) {
    if str_ends(n, "/") { return slice(n, 0, len(n) - 1) }
    return n
}

fn full(n) {
    if cur == "/" { return "/" + clean(n) }
    return cur + "/" + clean(n)
}

fn shown(p) {
    if p == LIB { return "built-in songs" }
    return p
}

fn is_song(n) { return str_ends(lower(n), ".qav") }

fn my_dir() { return "/home/" + os_user() + "/songs" }

fn reload() {
    entries = []
    if cur == LIB {
        for n in qav_lib() { push(entries, n) }
    } else {
        let r = os_try(fs_list, [cur])
        if cur != "/" { push(entries, "..") }
        if r["ok"] {
            for n in r["value"] {
                if str_ends(n, "/") or is_song(n) { push(entries, n) }
            }
        } else { say(r["error"]) }
    }
    if sel >= len(entries) { sel = max(0, len(entries) - 1) }
    win_title("Jukebox - " + shown(cur))
}

fn go_to(p) {
    cur = p
    sel = 0
    top = 0
    reload()
}

fn go_up() {
    if cur == "/" { return nil }
    if cur == LIB { go_to(my_dir()) return nil }
    let parts = split(cur, "/")
    let keep = []
    let i = 1
    while i < len(parts) - 1 { push(keep, parts[i]) i = i + 1 }
    go_to("/" + join(keep, "/"))
}

fn start_file(p) {
    let r = nil
    if str_starts(p, LIB + "/") { r = os_try(qav_lib_read, [slice(p, len(LIB) + 1)]) }
    else { r = os_try(fs_read, [p]) }
    if not r["ok"] { say("Cannot read it: " + r["error"]) return false }
    let pr = qav_play(r["value"], 0, 0, p)
    if not pr["ok"] {
        say(pr["error"] + "   (open it with E, then ALT K)")
        snd_event("error")
        return false
    }
    ended_seen = false
    if pr["warnings"] > 0 { say("Playing - the song has " + str(pr["warnings"]) + " warning(s) (E opens it, ALT K shows them)") }
    return true
}

fn init(args) {
    let play_this = ""
    if len(args) > 0 and str_starts(args[0], LIB + "/") {
        play_this = args[0]
    } else if len(args) > 0 {
        let p = args[0]
        if fs_isdir(p) { cur = p }
        else if fs_exists(p) {
            let parts = split(p, "/")
            let keep = []
            let i = 1
            while i < len(parts) - 1 { push(keep, parts[i]) i = i + 1 }
            cur = "/" + join(keep, "/")
            play_this = p
        }
    }
    reload()
    let i = 0
    while i < len(entries) {
        if play_this != "" and full(entries[i]) == play_this { sel = i }
        i = i + 1
    }
    if play_this != "" { start_file(play_this) }
}

fn activate() {
    if len(entries) == 0 { return nil }
    let n = entries[sel]
    if n == ".." { go_up() }
    else if str_ends(n, "/") { go_to(full(n)) }
    else { start_file(full(n)) }
}

fn song_index(p) {
    let i = 0
    while i < len(entries) {
        if not str_ends(entries[i], "/") and entries[i] != ".." and full(entries[i]) == p { return i }
        i = i + 1
    }
    return -1
}

# the next (step = 1) or previous (step = -1) song in this folder
fn step_song(step) {
    let st = qav_state()
    let i = song_index(st["label"])
    if i < 0 { i = sel }
    let n = len(entries)
    let tries = 0
    while tries < n {
        i = i + step
        if i >= n { i = 0 }
        if i < 0 { i = n - 1 }
        if not str_ends(entries[i], "/") and entries[i] != ".." {
            sel = i
            start_file(full(entries[i]))
            return nil
        }
        tries = tries + 1
    }
}

fn mmss(ms) {
    let s = floor(ms / 1000)
    let r = str(floor(s / 60)) + ":"
    if s % 60 < 10 { r = r + "0" }
    return r + str(s % 60)
}

fn bar(frac, width) {
    let f = max(0, min(1, frac))
    let n = floor(f * width)
    return str_rep("#", n) + str_rep("-", width - n)
}

fn do_action(a) {
    let st = qav_state()
    if a == "toggle" {
        if st["state"] == "stopped" and st["label"] == "" and len(entries) > 0 { activate() }
        else if st["state"] == "stopped" and st["label"] != "" { start_file(st["label"]) }
        else { qav_toggle() }
    }
    else if a == "stop" { qav_stop() }
    else if a == "next" { step_song(1) }
    else if a == "prev" { step_song(-1) }
    else if a == "loop" { qav_loop(not st["loop"]) }
    else if a == "auto" { auto = not auto }
    else if a == "slower" { qav_speed(st["speed"] - 0.1) }
    else if a == "faster" { qav_speed(st["speed"] + 0.1) }
    else if a == "voldown" { snd_volume(max(0, snd_volume() - 10)) }
    else if a == "volup" { snd_volume(min(100, snd_volume() + 10)) }
    else if a == "mute" { snd_mute(not snd_mute()) }
    else if a == "edit" {
        let p = st["label"]
        if len(entries) > 0 and not str_ends(entries[sel], "/") and entries[sel] != ".." { p = full(entries[sel]) }
        if p == "" { return nil }
        if str_starts(p, LIB + "/") {
            let nm = slice(p, len(LIB) + 1)
            let d = my_dir()
            if not fs_exists(d) { os_try(fs_mkdir, [d]) }
            let dest = d + "/" + nm
            if not fs_exists(dest) {
                let w = os_try(fs_write, [dest, qav_lib_read(nm)])
                if not w["ok"] { say("Cannot copy it: " + w["error"]) return nil }
                say("Copied to " + dest + " so you can change it")
            } else { say("Opening your copy: " + dest) }
            p = dest
        }
        os_launch("/system/apps/composer.q", [p])
    }
}

fn buttons(st) {
    let pp = "Play"
    if st["state"] == "playing" { pp = "Pause" }
    let lp = "Loop: off"
    if st["loop"] { lp = "Loop: on" }
    let au = "Auto-next: off"
    if auto { au = "Auto-next: on" }
    let mu = "Mute"
    if snd_mute() { mu = "Unmute" }
    let defs = [["prev", " |<< "], ["toggle", " " + pp + " "], ["stop", " Stop "], ["next", " >>| "],
                ["slower", " Slower "], ["faster", " Faster "], ["loop", " " + lp + " "], ["auto", " " + au + " "],
                ["voldown", " Vol - "], ["volup", " Vol + "], ["mute", " " + mu + " "], ["edit", " Edit "]]
    let out = []
    let x = 1
    for d in defs {
        push(out, [d[0], x, len(d[1]), d[1]])
        x = x + len(d[1]) + 1
    }
    return out
}

fn list_width(w) { return floor(w * 34 / 100) }

fn event(ev) {
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    let rows = h - 7
    if ev["type"] == "wheel" {
        top = max(0, min(max(0, len(entries) - rows), top + ev["delta"] * 3))
        return nil
    }
    if ev["type"] == "click" {
        let st = qav_state()
        let by = h - 4
        if ev["y"] == by or ev["y"] == by - 1 {
            let bl = buttons(st)
            let bw = 0
            for b in bl { bw = max(bw, b[1] + b[2]) }
            if ev["y"] == by {
                for b in bl {
                    if ev["x"] >= b[1] and ev["x"] < b[1] + b[2] { do_action(b[0]) }
                }
            }
            return nil
        }
        let lw = list_width(w)
        if ev["x"] < lw and ev["y"] >= 2 and ev["y"] < 2 + rows {
            let i = top + ev["y"] - 2
            if i < len(entries) {
                if i == sel and last_click == i { activate() }
                sel = i
                last_click = i
            }
            return nil
        }
        let rx = lw + 2
        let rw = w - rx - 2
        if ev["y"] == 6 and ev["x"] >= rx and ev["x"] < rx + rw and st["len"] > 0 {
            qav_seek(floor(st["len"] * (ev["x"] - rx) / rw))
        }
        return nil
    }
    if ev["type"] != "key" { return nil }
    let k = lower(ev["key"])
    if k == "esc" { return "close" }
    let st = qav_state()
    if k == "up" { sel = max(0, sel - 1) }
    else if k == "down" { sel = min(max(0, len(entries) - 1), sel + 1) }
    else if k == "pageup" { sel = max(0, sel - 10) }
    else if k == "pagedown" { sel = min(max(0, len(entries) - 1), sel + 10) }
    else if k == "home" { sel = 0 }
    else if k == "end" { sel = max(0, len(entries) - 1) }
    else if k == "enter" { activate() }
    else if k == "backspace" { go_up() }
    else if k == " " { do_action("toggle") }
    else if k == "s" { do_action("stop") }
    else if k == "n" { do_action("next") }
    else if k == "p" { do_action("prev") }
    else if k == "l" { do_action("loop") }
    else if k == "a" { do_action("auto") }
    else if k == "e" { do_action("edit") }
    else if k == "m" { do_action("mute") }
    else if k == "[" { do_action("slower") }
    else if k == "]" { do_action("faster") }
    else if k == "+" or k == "=" { do_action("volup") }
    else if k == "-" { do_action("voldown") }
    else if k == "1" { go_to(LIB) }
    else if k == "2" {
        let d = my_dir()
        if not fs_exists(d) { os_try(fs_mkdir, [d]) }
        go_to(d)
    }
    else if k == "r" { reload() }
    else if k == "right" { if st["len"] > 0 { qav_seek(st["pos"] + 5000) } }
    else if k == "left" { if st["len"] > 0 { qav_seek(max(0, st["pos"] - 5000)) } }
    return nil
}

fn refresh_info(st) {
    if st["sid"] != my_sid {
        my_sid = st["sid"]
        info = qav_now()
    }
}

fn tick() {
    let st = qav_state()
    refresh_info(st)
    if st["state"] == "playing" { os_busy(true) } else { os_busy(false) }
    if st["ended"] and not ended_seen {
        ended_seen = true
        if auto and st["label"] != "" and song_index(st["label"]) >= 0 and not st["loop"] { step_song(1) }
    }
    if not st["ended"] { ended_seen = false }
}

# ---------------------------------------------------------------- drawing ------

# draws part of a line of text that may be scrolled sideways: columns s0..e0 of `full` at x, with `shift` columns hidden
fn put(x, y, w, text, s0, e0, shift, fg, bg) {
    let a = max(s0, shift)
    let b = min(e0, shift + w)
    if b > a { win_text(x + a - shift, y, slice(text, a, b), fg, bg) }
}

# one line of lyrics, syllable by syllable; li = which lyrics line, cur = the syllable being sung (or -1)
fn draw_lyric(t, x, y, w, li, cur_si, active) {
    if info == nil or li < 0 or li >= len(info["lyrics"]) { return nil }
    let syls = info["lyrics"][li]
    let text = ""
    let marks = []
    for s in syls {
        let a = len(text)
        text = text + s[0]
        push(marks, [a, len(text)])
        if s[1] == 0 { text = text + " " }
    }
    let total = len(text)
    let shift = 0
    let fgl = t["dim"]
    if active { fgl = t["fg"] }
    let end_cur = total
    if active and cur_si >= 0 and cur_si < len(marks) { end_cur = marks[cur_si][1] }
    if total > w { shift = max(0, min(total - w, end_cur - floor(w * 2 / 3))) }
    let x0 = x
    if total <= w { x0 = x + floor((w - total) / 2) }
    put(x0, y, w, text, 0, total, shift, fgl, t["bg"])
    if active and cur_si >= 0 {
        let i = 0
        while i < len(marks) and i < len(syls) {
            if i < cur_si { put(x0, y, w, text, marks[i][0], marks[i][1], shift, t["ok"], t["bg"]) }
            else if i == cur_si { put(x0, y, w, text, marks[i][0], marks[i][1], shift, t["selfg"], t["sel"]) }
            i = i + 1
        }
    }
}

# the picture: the song's own scene when it has shown one, otherwise a one-row keyboard that lights the note being played
fn draw_visual(t, x, y, w, h, st) {
    let sc = st["scene"]
    if info != nil and sc != "" and has(info["scenes"], sc) {
        let s = info["scenes"][sc]
        let bg = t["bg"]
        let fg = t["fg"]
        if s["bg"] != "" { bg = s["bg"] }
        if s["fg"] != "" { fg = s["fg"] }
        win_rect(x, y, w, h, bg)
        let art = s["art"]
        let mw = 0
        for row in art { mw = max(mw, len(row)) }
        let ox = x + max(0, floor((w - mw) / 2))
        let oy = y + max(0, floor((h - len(art)) / 2))
        let i = 0
        while i < len(art) and i < h {
            win_text(ox, oy + i, slice(art[i], 0, w), fg, bg)
            i = i + 1
        }
        return nil
    }
    win_rect(x, y, w, h, t["panel"])
    let mid = y + floor(h / 2)
    win_text(x, mid, str_rep(".", w), t["dim"], t["panel"])
    if st["state"] != "stopped" and st["midi"] >= 0 and not st["rest"] {
        let col = floor((st["midi"] - 36) * (w - 1) / 60)
        col = max(0, min(w - 1, col))
        win_text(x + col, mid, "#", t["selfg"], t["sel"])
        win_text(x + col, mid - 1, "|", t["accent"], t["panel"])
        let label = st["note"] + "  " + str(st["freq"]) + " Hz"
        let lx = max(x, min(x + w - len(label), x + col - floor(len(label) / 2)))
        win_text(lx, mid - 2, label, t["accent"], t["panel"])
    }
    if st["state"] == "stopped" and info == nil { win_text(x + 1, y + 1, "Choose a song and press Enter.", t["dim"], t["panel"]) }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    let rows = h - 7
    let lw = list_width(w)
    let st = qav_state()
    refresh_info(st)
    win_rect(0, 0, w, h, t["bg"])
    win_text(1, 0, "Q U I L L   J U K E B O X", t["accent"], t["bg"])
    win_text(30, 0, slice(shown(cur), 0, max(0, lw - 30)), t["dim"], t["bg"])
    # ---- the song list
    if sel < top { top = sel }
    if sel >= top + rows { top = sel - rows + 1 }
    let y = 0
    while y < rows {
        let i = top + y
        if i < len(entries) {
            let n = entries[i]
            let fg = t["fg"]
            let bg = t["bg"]
            if str_ends(n, "/") or n == ".." { fg = t["accent"] }
            let playing = st["state"] != "stopped" and not str_ends(n, "/") and n != ".." and st["label"] == full(n)
            if playing { fg = t["ok"] }
            if i == sel { fg = t["selfg"] bg = t["sel"] }
            win_rect(0, y + 2, lw, 1, bg)
            let mark = "  "
            if playing { mark = "> " }
            win_text(1, y + 2, mark + slice(n, 0, lw - 4), fg, bg)
        }
        y = y + 1
    }
    if len(entries) <= 1 and cur != "/" and cur != LIB { win_text(1, 4, "(no songs here)", t["dim"], t["bg"]) }
    # ---- now playing
    let rx = lw + 2
    let rw = w - rx - 2
    win_text(rx, 2, "NOW PLAYING", t["accent"], t["bg"])
    if info == nil {
        win_text(rx, 3, "Nothing is playing.", t["dim"], t["bg"])
    } else {
        let name = info["title"]
        if name == "" { name = "(untitled)" }
        win_text(rx, 3, slice(name, 0, rw), t["fg"], t["bg"])
        let who = info["by"]
        if info["artist"] != "" {
            if who != "" { who = who + "  -  " + info["artist"] } else { who = info["artist"] }
        }
        win_text(rx, 4, slice(who, 0, rw), t["dim"], t["bg"])
        let label = st["state"]
        let lc = t["ok"]
        if label == "paused" { lc = t["warn"] }
        if label == "stopped" { lc = t["dim"] }
        if st["loading"] { label = "getting the sound ready ..." lc = t["warn"] }
        let timing = mmss(st["pos"]) + " / " + mmss(st["len"]) + "   " + label
        if not st["audible"] and st["state"] == "playing" and not st["loading"] { timing = timing + "  (silent: muted or no sound)" }
        win_text(rx, 5, slice(timing, 0, rw), lc, t["bg"])
        let frac = 0
        if st["len"] > 0 { frac = st["pos"] / st["len"] }
        win_text(rx, 6, bar(frac, rw), t["accent"], t["bg"])
        let det = "tempo " + str(floor(info["tempo"])) + "   meter " + info["meter"] + "   " + str(info["notes"]) + " notes   speed x" + str(st["speed"])
        win_text(rx, 7, slice(det, 0, rw), t["dim"], t["bg"])
    }
    # ---- the picture and the words
    let vh = max(6, h - 20)
    draw_visual(t, rx, 9, rw, vh, st)
    let ly = 9 + vh + 1
    if info != nil and len(info["lyrics"]) > 0 {
        draw_lyric(t, rx, ly, rw, st["ll"] - 1, -1, false)
        if st["ll"] >= 0 {
            draw_lyric(t, rx, ly + 1, rw, st["ll"], st["si"], true)
            draw_lyric(t, rx, ly + 2, rw, st["ll"] + 1, -1, false)
        } else {
            draw_lyric(t, rx, ly + 1, rw, 0, -1, false)
        }
    }
    # ---- buttons and hints
    for b in buttons(st) { win_text(b[1], h - 4, b[3], t["selfg"], t["sel"]) }
    let vtxt = "Volume " + str(snd_volume()) + " %"
    if snd_mute() { vtxt = vtxt + " (muted)" }
    win_text(1, h - 3, vtxt, t["dim"], t["bg"])
    if os_clock() < msg_until { win_text(1, h - 2, slice(msg, 0, w - 2), t["warn"], t["bg"]) }
    win_text(1, h - 1, slice("Enter play  Space pause  Left/Right jump  [ ] speed  L loop  A auto-next  E edit  1 built-in  2 my songs  Esc leave", 0, w - 2), t["dim"], t["bg"])
}
