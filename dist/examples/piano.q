# name: Piano
# icon: P
# version: 1.0
# size: 60x14
# mode: center
# desc: A tiny keyboard - shows how an app plays sounds with snd_beep and snd_tone

# Keys A S D F G H J K play C D E F G A B C.  1-4 choose the wave shape.  Esc closes.
let KEYS = ["a", "s", "d", "f", "g", "h", "j", "k"]
let NOTES = [262, 294, 330, 349, 392, 440, 494, 523]
let LABELS = ["C", "D", "E", "F", "G", "A", "B", "C"]
let WAVES = ["sine", "square", "triangle", "noise"]
let wave = 1
let lit = -1
let lit_until = 0

fn play(i) {
    snd_beep(NOTES[i], 220, WAVES[wave])
    lit = i
    lit_until = os_clock() + 0.25
}

fn event(ev) {
    if ev["type"] == "click" {
        if ev["y"] >= 3 and ev["y"] <= 8 {
            let i = floor((ev["x"] - 2) / 7)
            if i >= 0 and i < 8 { play(i) }
        }
        return nil
    }
    if ev["type"] != "key" { return nil }
    let k = lower(ev["key"])
    if k == "esc" { return "close" }
    for i in range(0, 8) { if KEYS[i] == k { play(i) } }
    if k == "1" { wave = 0 }
    else if k == "2" { wave = 1 }
    else if k == "3" { wave = 2 }
    else if k == "4" { wave = 3 }
    return nil
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    win_rect(0, 0, sz[0], sz[1], t["bg"])
    win_text(2, 1, "Piano - press A S D F G H J K or click a key", t["accent"], t["bg"])
    for i in range(0, 8) {
        let bg = "#FFFFFF"
        if i == lit and os_clock() < lit_until { bg = "#FFFF55" }
        win_rect(2 + i * 7, 3, 6, 6, bg)
        win_text(2 + i * 7 + 2, 7, LABELS[i], "#000000", bg)
        win_text(2 + i * 7 + 2, 8, KEYS[i], "#555555", bg)
    }
    win_text(2, 10, "Wave:  1 sine  2 square  3 triangle  4 noise", t["fg"], t["bg"])
    win_text(2, 11, "Now: " + WAVES[wave] + "     volume " + str(snd_volume()) + " %  (see Settings)", t["dim"], t["bg"])
    if snd_mute() { win_text(2, 12, "Sound is muted.", t["warn"], t["bg"]) }
}
