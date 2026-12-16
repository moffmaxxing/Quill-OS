# name: Settings
# icon: S
# group: SYSTEM
# version: 1.1
# size: 60x25
# mode: center
# desc: Theme, sound, disk size and system information

let msg = ""

fn bump(d) {
    snd_volume(max(0, min(100, snd_volume() + d)))
    snd_event("info")
}

fn do_test() {
    if snd_event("ok", true) { msg = "Playing a test sound" } else { msg = "No sound: muted or volume 0" }
}

fn do_key(k) {
    if k == "1" { os_set_theme("templeos") msg = "Theme: TempleOS" }
    else if k == "2" { os_set_theme("classic") msg = "Theme: Classic" }
    else if k == "3" { os_set_theme("dark") msg = "Theme: Dark" }
    else if k == "4" { os_set_theme("amber") msg = "Theme: Amber" }
    else if (k == "+" or k == "=" or k == "-") and not user_is_admin() { msg = "Changing the disk size needs administrator permission" }
    else if k == "+" or k == "=" { os_set_limit(floor(fs_usage()["limit"] / 1048576) + 8) msg = "Asked for 8 MB more disk space" }
    else if k == "-" { os_set_limit(floor(fs_usage()["limit"] / 1048576) - 8) msg = "Asked for 8 MB less disk space" }
    else if k == "[" or k == "," { bump(-10) msg = "Volume " + str(snd_volume()) + " %" }
    else if k == "]" or k == "." { bump(10) msg = "Volume " + str(snd_volume()) + " %" }
    else if k == "m" {
        snd_mute(not snd_mute())
        if snd_mute() { msg = "Sound muted" } else { msg = "Sound on" snd_event("info") }
    }
    else if k == "e" {
        snd_events(not snd_events())
        if snd_events() { msg = "System sounds on" snd_event("info") } else { msg = "System sounds off" }
    }
    else if k == "t" { do_test() }
    else if k == "l" {
        if os_spell_lang() == "us" { os_spell_set_lang("gb") msg = "Editor spelling: UK English" }
        else { os_spell_set_lang("us") msg = "Editor spelling: US English" }
    }
}

fn event(ev) {
    let k = ""
    if ev["type"] == "key" { k = lower(ev["key"]) }
    if ev["type"] == "click" {
        if ev["y"] == 3 {
            if ev["x"] >= 1 and ev["x"] < 12 { k = "1" }
            else if ev["x"] >= 13 and ev["x"] < 24 { k = "2" }
            else if ev["x"] >= 25 and ev["x"] < 33 { k = "3" }
            else if ev["x"] >= 34 and ev["x"] < 43 { k = "4" }
        }
        if ev["y"] == 8 {
            if ev["x"] >= 2 and ev["x"] < 12 { k = "-" }
            else if ev["x"] >= 14 and ev["x"] < 24 { k = "+" }
        }
        if ev["y"] == 12 {
            if ev["x"] >= 2 and ev["x"] < 12 { k = "[" }
            else if ev["x"] >= 14 and ev["x"] < 24 { k = "]" }
            else if ev["x"] >= 26 and ev["x"] < 42 { k = "m" }
        }
        if ev["y"] == 13 {
            if ev["x"] >= 2 and ev["x"] < 26 { k = "e" }
            else if ev["x"] >= 28 and ev["x"] < 44 { k = "t" }
        }
        if ev["y"] == 16 and ev["x"] >= 2 and ev["x"] < 40 { k = "l" }
        if ev["y"] == 11 and ev["x"] >= 2 and ev["x"] < 44 {
            snd_volume(max(0, min(100, floor((ev["x"] - 3) * 100 / 30))))
            snd_event("info")
            msg = "Volume " + str(snd_volume()) + " %"
        }
    }
    if k == "esc" or k == "q" { return "close" }
    if k != "" { do_key(k) }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    win_rect(0, 0, w, sz[1], t["bg"])
    win_text(1, 1, "Appearance   (keys 1 2 3 4)", t["accent"], t["bg"])
    win_text(1, 3, " 1 TempleOS ", t["selfg"], t["sel"])
    win_text(13, 3, " 2 Classic ", t["selfg"], t["sel"])
    win_text(25, 3, " 3 Dark ", t["selfg"], t["sel"])
    win_text(34, 3, " 4 Amber ", t["selfg"], t["sel"])
    let u = fs_usage()
    let pct = floor(u["used"] * 100 / u["limit"])
    win_text(1, 5, "Virtual disk", t["accent"], t["bg"])
    let n = floor(pct * 40 / 100)
    win_text(2, 6, "[" + str_rep("#", n) + str_rep(".", 40 - n) + "] " + str(pct) + "%", t["fg"], t["bg"])
    win_text(2, 7, str(round(u["used"] / 1024, 1)) + " KB used of " + str(floor(u["limit"] / 1048576)) + " MB", t["fg"], t["bg"])
    if user_is_admin() {
        win_text(2, 8, " - 8 MB ", t["selfg"], t["sel"])
        win_text(14, 8, " + 8 MB ", t["selfg"], t["sel"])
    } else {
        win_text(2, 8, "Only administrators can change the disk size.", t["dim"], t["bg"])
    }
    win_text(1, 10, "Sound   (keys [ ] M E T)", t["accent"], t["bg"])
    let vol = snd_volume()
    let bars = floor(vol * 30 / 100)
    let vc = t["fg"]
    if snd_mute() { vc = t["dim"] }
    win_text(2, 11, "[" + str_rep("#", bars) + str_rep(".", 30 - bars) + "] " + str(vol) + " %", vc, t["bg"])
    win_text(2, 12, " - 10 %  ", t["selfg"], t["sel"])
    win_text(14, 12, " + 10 %  ", t["selfg"], t["sel"])
    let mt = " M  Sound: on   "
    if snd_mute() { mt = " M  Sound: MUTED" }
    win_text(26, 12, mt, t["selfg"], t["sel"])
    let et = " E  System sounds: on  "
    if not snd_events() { et = " E  System sounds: off " }
    win_text(2, 13, et, t["selfg"], t["sel"])
    win_text(28, 13, " T  Test sound ", t["selfg"], t["sel"])
    let info = snd_info()
    win_text(2, 14, "Output: " + info["backend"] + "   (beeps, errors, chimes)", t["dim"], t["bg"])
    win_text(1, 15, "Spelling   (key L)", t["accent"], t["bg"])
    let sl = " L  Editor spelling: UK English "
    if os_spell_lang() == "us" { sl = " L  Editor spelling: US English " }
    win_text(2, 16, sl, t["selfg"], t["sel"])
    win_text(36, 16, "for .txt files", t["dim"], t["bg"])
    win_text(1, 18, "About", t["accent"], t["bg"])
    win_text(2, 19, "Quill OS " + os_version() + "  -  kernel, shell, desktop and apps are Quill programs", t["fg"], t["bg"])
    win_text(2, 20, "User: " + os_user() + "     Uptime: " + str(floor(os_uptime() / 60)) + " min", t["fg"], t["bg"])
    win_text(2, 21, "System files: /system (read-only, rebuilt every start)", t["fg"], t["bg"])
    win_text(1, 23, msg, t["ok"], t["bg"])
}
