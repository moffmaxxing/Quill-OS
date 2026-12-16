# name: Player
# icon: M
# group: MEDIA
# version: 1.0
# size: 100x33
# desc: Media player - mp3, wav and more from your real music folder (shown as /media)

# The music folder is a real folder on your computer (default: Music in your user folder).
# Change it with the command   media <folder>   e.g.  media C:\Users\%USERNAME%\Music
# Music keeps playing in the background when you leave the player (Terminal: music stop).
#
# Keys: Up/Down choose   Enter open or play   Backspace up one folder   Space play/pause
#       N next   P previous   S stop   Left/Right seek 10 s   +/- volume   M mute
#       H shuffle   R repeat (off/all/one)   Esc leave (music keeps playing)

let AUDIO = ["mp3", "wav", "ogg", "wma", "m4a", "aac", "flac"]
let cur = "/media"
let entries = []
let sel = 0
let top = 0
let msg = ""
let msg_until = 0
let last_click = -1
let cache = {}

fn ext_of(n) {
    let parts = split(n, ".")
    if len(parts) < 2 { return "" }
    return lower(parts[len(parts) - 1])
}

fn is_audio(n) {
    let e = ext_of(n)
    for a in AUDIO { if a == e { return true } }
    return false
}

fn clean(n) {
    if str_ends(n, "/") { return slice(n, 0, len(n) - 1) }
    return n
}

fn full(n) { return cur + "/" + clean(n) }

fn say(t) {
    msg = t
    msg_until = os_clock() + 4
}

fn reload() {
    let r = os_try(fs_list, [cur])
    entries = []
    if cur != "/media" { push(entries, "..") }
    if r["ok"] {
        for n in r["value"] {
            if str_ends(n, "/") or is_audio(n) { push(entries, n) }
        }
    } else { say(r["error"]) }
    if sel >= len(entries) { sel = max(0, len(entries) - 1) }
    win_title("Player - " + cur)
}

fn init(args) {
    if len(args) > 0 {
        let p = args[0]
        if str_starts(p, "/media") {
            if fs_isdir(p) { cur = p }
            else if fs_exists(p) {
                let parts = split(p, "/")
                let keep = []
                let i = 1
                while i < len(parts) - 1 { push(keep, parts[i]) i = i + 1 }
                cur = "/" + join(keep, "/")
                reload()
                let k = 0
                for n in entries { if n == parts[len(parts) - 1] { sel = k } k = k + 1 }
                start_queue()
                return nil
            }
        }
    }
    reload()
}

fn go_up() {
    if cur == "/media" { return nil }
    let parts = split(cur, "/")
    let keep = []
    let i = 1
    while i < len(parts) - 1 { push(keep, parts[i]) i = i + 1 }
    cur = "/" + join(keep, "/")
    sel = 0
    top = 0
    reload()
}

fn start_queue() {
    if len(entries) == 0 { return nil }
    let n = entries[sel]
    if str_ends(n, "/") or n == ".." { return nil }
    let paths = []
    let start = 0
    for e in entries {
        if not str_ends(e, "/") and e != ".." {
            if e == n { start = len(paths) }
            push(paths, full(e))
        }
    }
    let r = music_queue(paths, start)
    if not r["ok"] { say("Cannot play: " + r["error"]) }
}

fn activate() {
    if len(entries) == 0 { return nil }
    let n = entries[sel]
    if n == ".." { go_up() }
    else if str_ends(n, "/") {
        cur = full(n)
        sel = 0
        top = 0
        reload()
    } else { start_queue() }
}

fn mmss(ms) {
    let s = floor(ms / 1000)
    let m = floor(s / 60)
    let ss = s % 60
    let t = str(m) + ":"
    if ss < 10 { t = t + "0" }
    return t + str(ss)
}

fn bar(frac, width) {
    let f = max(0, min(1, frac))
    let n = floor(f * width)
    return str_rep("#", n) + str_rep("-", width - n)
}

fn do_action(a) {
    let st = music_state()
    if a == "toggle" { music_toggle() }
    else if a == "stop" { music_stop() }
    else if a == "next" { music_next() }
    else if a == "prev" { music_prev() }
    else if a == "shuffle" { music_shuffle(not st["shuffle"]) }
    else if a == "repeat" {
        if st["repeat"] == "off" { music_repeat("all") }
        else if st["repeat"] == "all" { music_repeat("one") }
        else { music_repeat("off") }
    }
    else if a == "voldown" { snd_volume(max(0, snd_volume() - 10)) }
    else if a == "volup" { snd_volume(min(100, snd_volume() + 10)) }
    else if a == "mute" { snd_mute(not snd_mute()) }
}

fn buttons(st) {
    let rep = "Repeat: " + st["repeat"]
    let shuf = "Shuffle: off"
    if st["shuffle"] { shuf = "Shuffle: on" }
    let pp = "Play"
    if st["state"] == "playing" { pp = "Pause" }
    let mu = "Mute"
    if snd_mute() { mu = "Unmute" }
    let defs = [["prev", " |<< Prev "], ["toggle", " " + pp + " "], ["stop", " Stop "], ["next", " Next >>| "],
                ["shuffle", " " + shuf + " "], ["repeat", " " + rep + " "], ["voldown", " Vol - "], ["volup", " Vol + "], ["mute", " " + mu + " "]]
    let out = []
    let x = 1
    for d in defs {
        push(out, [d[0], x, len(d[1]), d[1]])
        x = x + len(d[1]) + 1
    }
    return out
}

fn list_width(w) { return floor(w * 52 / 100) }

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
        let st = music_state()
        if ev["y"] == h - 4 {
            for b in buttons(st) {
                if ev["x"] >= b[1] and ev["x"] < b[1] + b[2] { do_action(b[0]) }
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
        if ev["y"] == 10 and ev["x"] >= rx and ev["x"] < rx + rw and st["len"] > 0 {
            music_seek(floor(st["len"] * (ev["x"] - rx) / rw))
        }
        return nil
    }
    if ev["type"] != "key" { return nil }
    let k = lower(ev["key"])
    if k == "esc" { return "close" }
    let st = music_state()
    if k == "up" { sel = max(0, sel - 1) }
    else if k == "down" { sel = min(max(0, len(entries) - 1), sel + 1) }
    else if k == "pageup" { sel = max(0, sel - 10) }
    else if k == "pagedown" { sel = min(max(0, len(entries) - 1), sel + 10) }
    else if k == "home" { sel = 0 }
    else if k == "end" { sel = max(0, len(entries) - 1) }
    else if k == "enter" { activate() }
    else if k == "backspace" { go_up() }
    else if k == " " { do_action("toggle") }
    else if k == "n" { do_action("next") }
    else if k == "p" { do_action("prev") }
    else if k == "s" { do_action("stop") }
    else if k == "h" { do_action("shuffle") }
    else if k == "r" { do_action("repeat") }
    else if k == "m" { do_action("mute") }
    else if k == "+" or k == "=" { do_action("volup") }
    else if k == "-" { do_action("voldown") }
    else if k == "right" { if st["len"] > 0 { music_seek(st["pos"] + 10000) } }
    else if k == "left" { if st["len"] > 0 { music_seek(max(0, st["pos"] - 10000)) } }
    return nil
}

fn tick() {
    let st = music_state()
    if st["state"] == "playing" { os_busy(true) } else { os_busy(false) }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    let rows = h - 7
    let lw = list_width(w)
    let st = music_state()
    win_rect(0, 0, w, h, t["bg"])
    win_text(1, 0, "Q U I L L   P L A Y E R", t["accent"], t["bg"])
    win_text(26, 0, slice(cur, 0, lw - 26), t["dim"], t["bg"])
    # ---- file list
    if media_dir() == "" and cur == "/media" {
        win_text(1, 3, "No music folder is set.", t["warn"], t["bg"])
        win_text(1, 5, "Type this at the command line:", t["fg"], t["bg"])
        win_text(1, 6, "   media C:\\Users\\<you>\\Music", t["accent"], t["bg"])
        win_text(1, 8, "(any real folder with mp3 / wav files)", t["dim"], t["bg"])
    } else {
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
                let playing = st["state"] != "idle" and not str_ends(n, "/") and n != ".." and st["path"] == full(n)
                if playing { fg = t["ok"] }
                if i == sel { fg = t["selfg"] bg = t["sel"] }
                win_rect(0, y + 2, lw, 1, bg)
                let mark = "  "
                if playing { mark = "> " }
                win_text(1, y + 2, mark + slice(n, 0, lw - 4), fg, bg)
            }
            y = y + 1
        }
        if len(entries) == 0 { win_text(1, 3, "(no music in this folder)", t["dim"], t["bg"]) }
    }
    # ---- now playing
    let rx = lw + 2
    let rw = w - rx - 2
    win_text(rx, 2, "NOW PLAYING", t["accent"], t["bg"])
    if st["state"] == "idle" and st["title"] == "" {
        win_text(rx, 4, "Nothing is playing.", t["dim"], t["bg"])
        win_text(rx, 5, "Choose a track and press Enter.", t["dim"], t["bg"])
    } else {
        win_text(rx, 4, slice(st["title"], 0, rw), t["fg"], t["bg"])
        if st["artist"] != "" { win_text(rx, 5, slice(st["artist"], 0, rw), t["fg"], t["bg"]) }
        if st["album"] != "" { win_text(rx, 6, slice(st["album"], 0, rw), t["dim"], t["bg"]) }
        let label = st["state"]
        let lc = t["ok"]
        if label == "paused" { lc = t["warn"] }
        if label == "idle" { label = "stopped" lc = t["dim"] }
        if label == "error" { label = "error" lc = t["err"] }
        win_text(rx, 8, mmss(st["pos"]) + " / " + mmss(st["len"]) + "    " + label, lc, t["bg"])
        let frac = 0
        if st["len"] > 0 { frac = st["pos"] / st["len"] }
        win_text(rx, 10, bar(frac, rw), t["accent"], t["bg"])
        let det = "Track " + str(st["index"]) + " of " + str(st["count"])
        if st["format"] != "" { det = det + "    " + st["format"] }
        if st["bitrate"] > 0 { det = det + " " + str(floor(st["bitrate"] / 1000)) + " kbps" }
        if st["rate"] > 0 { det = det + " " + str(st["rate"]) + " Hz" }
        win_text(rx, 12, slice(det, 0, rw), t["dim"], t["bg"])
        if st["state"] == "error" { win_text(rx, 14, slice(st["error"], 0, rw), t["err"], t["bg"]) }
    }
    let vol = snd_volume()
    let vtxt = "Volume " + str(vol) + " %"
    if snd_mute() { vtxt = vtxt + "  (muted)" }
    win_text(rx, 16, vtxt, t["fg"], t["bg"])
    win_text(rx, 17, bar(vol / 100, min(rw, 30)), t["accent"], t["bg"])
    win_text(rx, 19, "Output: " + st["output"], t["dim"], t["bg"])
    # ---- buttons and hints
    for b in buttons(st) { win_text(b[1], h - 4, b[3], t["selfg"], t["sel"]) }
    if os_clock() < msg_until { win_text(1, h - 2, msg, t["warn"], t["bg"]) }
    win_text(1, h - 1, "Enter play  Space pause  N/P track  Left/Right seek  H shuffle  R repeat  Esc leave (music keeps playing)", t["dim"], t["bg"])
}
