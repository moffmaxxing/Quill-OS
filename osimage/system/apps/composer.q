# name: Music Composer
# icon: N
# group: CREATE
# version: 1.0
# size: 100x33
# mouse: drag
# desc: Write songs (.qav): type the notes or click the staff and the piano tiles, set the tempo with the slider, add words, play them

# ---------------------------------------------------------------- the song ------
let BASE = [4.0, 2.0, 1.0, 0.5, 0.25, 0.125]
let LNAMES = ["whole", "half", "quarter", "eighth", "16th", "32nd"]
let LCODE = ["w", "h", "q", "e", "s", "t"]
let PC_LETTER = [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6]
let PC_SHARP = [false, true, false, true, false, false, true, false, true, false, true, false]
let WHITE_PC = [0, 2, 4, 5, 7, 9, 11]
let LETTERS = ["C", "D", "E", "F", "G", "A", "B"]
let WAVES = ["square", "sine", "triangle", "saw", "pulse", "noise"]
let MAX_NOTES = 4000
let T_MIN = 40
let T_MAX = 240

let song = {"title": "", "artist": "", "by": "", "album": "", "about": "", "tempo": 120, "meter": "4/4", "wave": "square", "volume": 80, "loop": false}
let notes = []                 # [midi, beats, syllable]    midi -1 = a rest
let ci = 0                     # the cursor sits BEFORE notes[ci]; the note just before it (notes[ci-1]) is the one the edit keys change
let oct = 4                    # the octave typed notes go in
let li = 2                     # the length of new notes: index in BASE (2 = quarter)
let dot = false
let trip = false
let file = ""
let sname = "song"
let dirty = false
let msg = ""
let mode = "edit"              # edit | open | saveas | leave | info | words | help
let sd = nil                   # the Save box
let lv = nil                   # the "save before leaving?" box
let inf = nil                  # the song info box
let ptext = ""                 # the Open box text
let wi = 0                     # words mode: the note being named
let wtext = ""
let undo_s = []
let redo_s = []
let vtop = 42                  # the staff's top row is this step (step = octave * 7 + letter; C4 = 28)
let hx = 0                     # the staff's sideways scroll
let xs = []                    # where each note starts (and the end), in staff columns
let bars = []                  # staff columns that get a bar line
let lay_ok = false
let hot = []                   # clickable places: [x, y, w, h, name, arg]
let play_on = false
let pstarts = []
let pidx = -1
let last_key_midi = -1
let slider_x = 0
let slider_w = 0
let slider_drag = false
let lib_open = false           # a built-in song that has not been changed (nothing to lose)
let key_midi = -1              # the piano tile last played

fn say(s) { msg = s }

# ---------------------------------------------------------------- notes and pitches ------
fn midi_step(m) { return (floor(m / 12) - 1) * 7 + PC_LETTER[m % 12] }

fn step_midi(s) { return (floor(s / 7) + 1) * 12 + WHITE_PC[s % 7] }

fn midi_name(m) {
    if m < 0 { return "rest" }
    let nm = LETTERS[PC_LETTER[m % 12]]
    if PC_SHARP[m % 12] { nm = nm + "#" }
    return nm + str(floor(m / 12) - 1)
}

fn cur_beats() {
    let b = BASE[li]
    if dot { b = b * 1.5 }
    if trip { b = b * 2.0 / 3.0 }
    return b
}

fn len_label(b) {
    let i = 0
    while i < 6 {
        if abs(BASE[i] - b) < 0.0001 { return LCODE[i] }
        if abs(BASE[i] * 1.5 - b) < 0.0001 { return LCODE[i] + "." }
        if abs(BASE[i] * 2.0 / 3.0 - b) < 0.0001 { return LCODE[i] + "3" }
        i = i + 1
    }
    return str(round(b, 2))
}

fn len_words(b) {
    let i = 0
    while i < 6 {
        if abs(BASE[i] - b) < 0.0001 { return LNAMES[i] }
        if abs(BASE[i] * 1.5 - b) < 0.0001 { return "dotted " + LNAMES[i] }
        if abs(BASE[i] * 2.0 / 3.0 - b) < 0.0001 { return "triplet " + LNAMES[i] }
        i = i + 1
    }
    return str(round(b, 2)) + " beats"
}

fn bar_beats() {
    let p = split(song["meter"], "/")
    return to_num(p[0]) * 4.0 / to_num(p[1])
}

fn touch() { lay_ok = false dirty = true }

fn copy_notes(src) {
    let out = []
    for n in src { push(out, [n[0], n[1], n[2]]) }
    return out
}

fn copy_song() {
    let out = {}
    for k in keys(song) { out[k] = song[k] }
    return out
}

# ---------------------------------------------------------------- undo ------
fn snap() {
    push(undo_s, {"notes": copy_notes(notes), "ci": ci, "song": copy_song()})
    if len(undo_s) > 120 { pop(undo_s, 0) }
    redo_s = []
}

fn state_now() { return {"notes": copy_notes(notes), "ci": ci, "song": copy_song()} }

fn restore(st) {
    notes = copy_notes(st["notes"])
    ci = min(st["ci"], len(notes))
    song = st["song"]
    touch()
}

fn do_undo() {
    if len(undo_s) == 0 { say("Nothing to undo") return nil }
    push(redo_s, state_now())
    let st = pop(undo_s, len(undo_s) - 1)
    restore(st)
    say("Undone")
}

fn do_redo() {
    if len(redo_s) == 0 { say("Nothing to redo") return nil }
    push(undo_s, state_now())
    let st = pop(redo_s, len(redo_s) - 1)
    restore(st)
    say("Redone")
}

# ---------------------------------------------------------------- layout of the staff ------
fn cell_w(i) {
    let w = 2 + round(notes[i][1] * 3)
    if w < 3 { w = 3 }
    let sy = notes[i][2]
    if len(sy) + 1 > w { w = len(sy) + 1 }
    return w
}

fn layout() {
    if lay_ok { return nil }
    lay_ok = true
    xs = []
    bars = []
    let x = 0
    let t = 0.0
    let bb = bar_beats()
    let i = 0
    let n = len(notes)
    while i < n {
        push(xs, x)
        x = x + cell_w(i)
        t = t + notes[i][1]
        let kk = t / bb
        if abs(kk - round(kk, 0)) < 0.0001 and round(kk, 0) > 0 {
            push(bars, x)
            x = x + 1
        }
        i = i + 1
    }
    push(xs, x)
}

fn sum_beats(upto) {
    let t = 0.0
    let i = 0
    while i < upto and i < len(notes) {
        t = t + notes[i][1]
        i = i + 1
    }
    return t
}

# ---------------------------------------------------------------- making the file text ------
fn song_dict() {
    let d = copy_song()
    d["notes"] = notes
    return d
}

fn make_text() {
    let r = os_try(compose_text, [song_dict()])
    if not r["ok"] { say(r["error"]) return nil }
    return r["value"]
}

fn my_dir() { return "/home/" + os_user() + "/songs" }

fn save_to(p) {
    let txt = make_text()
    if txt == nil { return false }
    let r = os_try(fs_write, [p, txt])
    if not r["ok"] { say(r["error"]) return false }
    file = p
    dirty = false
    say("Saved " + p)
    return true
}

fn do_save() {
    if file == "" { open_save_box("") return nil }
    save_to(file)
}

fn apply_loaded(r, p, lib) {
    song["title"] = r["title"]
    song["artist"] = r["artist"]
    song["by"] = r["by"]
    song["album"] = r["album"]
    song["about"] = r["about"]
    song["tempo"] = r["tempo"]
    song["meter"] = r["meter"]
    song["wave"] = r["wave"]
    song["volume"] = r["volume"]
    song["loop"] = r["loop"]
    notes = copy_notes(r["notes"])
    ci = 0
    hx = 0
    undo_s = []
    redo_s = []
    lay_ok = false
    dirty = false
    if lib { file = "" } else { file = p }
    lib_open = lib
    let nm = r["title"]
    if nm == "" { nm = leaf_of(p) }
    sname = nm
}

fn open_path(p) {
    let lib = str_starts(p, "@songs/")
    let r = nil
    if lib { r = os_try(qav_lib_read, [slice(p, 7)]) }
    else { r = os_try(fs_read, [p]) }
    if not r["ok"] { say(r["error"]) return false }
    let c = os_try(compose_load, [r["value"]])
    if not c["ok"] { say(c["error"]) return false }
    if not c["value"]["ok"] { say(c["value"]["error"]) return false }
    apply_loaded(c["value"], p, lib)
    let note = "Opened " + p
    if lib { note = "Opened the built-in song " + leaf_of(p) + " - Save makes your own copy" }
    if len(c["value"]["lossy"]) > 0 { note = note + "   The Composer does not keep: " + join(c["value"]["lossy"], "; ") }
    if c["value"]["cut"] { note = note + "   (only the first " + str(MAX_NOTES) + " notes were read)" }
    say(note)
    return true
}

fn new_song() {
    song = {"title": "", "artist": "", "by": "", "album": "", "about": "", "tempo": 120, "meter": "4/4", "wave": "square", "volume": 80, "loop": false}
    notes = []
    ci = 0
    hx = 0
    file = ""
    sname = "song"
    undo_s = []
    redo_s = []
    lay_ok = false
    dirty = false
    lib_open = false
    say("New song")
}

# ---------------------------------------------------------------- playing ------
fn stop_play() {
    if play_on { qav_stop() }
    play_on = false
    pidx = -1
    os_busy(false)
}

fn start_play(from_cursor) {
    if len(notes) == 0 { say("Nothing to play yet - type some notes (A to G) first") return nil }
    let has_note = false
    for n in notes { if n[0] >= 0 { has_note = true } }
    if not has_note { say("There are only rests - add a note first") return nil }
    let txt = make_text()
    if txt == nil { return nil }
    let start = 0
    pstarts = []
    let ms = 0.0
    let per = 60000.0 / song["tempo"]
    for n in notes {
        push(pstarts, ms)
        ms = ms + n[1] * per
    }
    push(pstarts, ms)
    if from_cursor and ci < len(notes) { start = floor(pstarts[ci]) }
    let r = qav_play(txt, start, 0, "composer")
    if not r["ok"] { say(r["error"]) snd_event("error") return nil }
    play_on = true
    pidx = -1
    os_busy(true)
    say("Playing  (Enter stops)")
}

fn toggle_play(from_cursor) {
    if play_on { stop_play() say("Stopped") return nil }
    start_play(from_cursor)
}

fn hear(m, b) {
    if m < 0 { return nil }
    if play_on { stop_play() }
    compose_note(m, min(b, 1.0), song["tempo"], song["wave"], song["volume"])
    key_midi = m
}

fn tick() {
    if not play_on { return nil }
    let st = qav_state()
    if st["label"] != "composer" or st["state"] == "stopped" or st["ended"] {
        play_on = false
        pidx = -1
        os_busy(false)
        say("Finished")
        return nil
    }
    let p = st["pos"]
    let n = len(notes)
    if pidx < 0 or pidx >= n or pstarts[pidx] > p { pidx = 0 }
    while pidx + 1 < n and pstarts[pidx + 1] <= p { pidx = pidx + 1 }
    os_busy(true)
}

# ---------------------------------------------------------------- editing ------
fn put_note(m, b) {
    if len(notes) >= MAX_NOTES { say("The song is full (" + str(MAX_NOTES) + " notes)") return nil }
    if m > 119 or (m >= 0 and m < 12) { say("That note is outside the range C0 to B8") return nil }
    snap()
    notes = slice(notes, 0, ci) + [[m, b, ""]] + slice(notes, ci)
    ci = ci + 1
    touch()
    hear(m, b)
    if m >= 0 { say(midi_name(m) + "  " + len_words(b)) } else { say("Rest  " + len_words(b)) }
}

fn type_letter(ch) {
    let i = 0
    let pc = 0
    while i < 7 {
        if LETTERS[i] == upper(ch) { pc = WHITE_PC[i] }
        i = i + 1
    }
    put_note((oct + 1) * 12 + pc, cur_beats())
}

fn prev_note() {
    if ci == 0 { say("Type a note first - the edit keys change the note just before the cursor") return -1 }
    return ci - 1
}

fn shift_pitch(d) {
    let k = prev_note()
    if k < 0 { return nil }
    if notes[k][0] < 0 { say("That is a rest") return nil }
    let m = notes[k][0] + d
    if m < 12 or m > 119 { say("That note is outside the range C0 to B8") return nil }
    snap()
    notes[k][0] = m
    touch()
    hear(m, notes[k][1])
    say(midi_name(m))
}

fn change_length(f) {
    let k = prev_note()
    if k < 0 { return nil }
    let b = notes[k][1] * f
    if b < 0.12 or b > 8.01 { say("That is as short / long as a note goes") return nil }
    snap()
    notes[k][1] = b
    touch()
    say(len_words(b))
}

fn set_length(i) {
    li = i
    say("New notes are: " + len_words(cur_beats()))
}

fn do_delete(back) {
    if back {
        if ci == 0 { return nil }
        snap()
        notes = slice(notes, 0, ci - 1) + slice(notes, ci)
        ci = ci - 1
    } else {
        if ci >= len(notes) { return nil }
        snap()
        notes = slice(notes, 0, ci) + slice(notes, ci + 1)
    }
    touch()
}

fn set_tempo(v) {
    let nv = max(20, min(400, round(v, 0)))
    if nv != song["tempo"] {
        snap()
        song["tempo"] = nv
        dirty = true
    }
}

fn set_octave(o) {
    oct = max(1, min(8, o))
    say("New notes go in octave " + str(oct))
}

# ---------------------------------------------------------------- the Open box and words ------
fn start_words() {
    if len(notes) == 0 { say("Type some notes first, then add the words") return nil }
    # start at the first note that has no word yet (or, if every note has one, at the note before the cursor)
    let k = 0
    while k < len(notes) and (notes[k][0] < 0 or notes[k][2] != "") { k = k + 1 }
    if k >= len(notes) {
        k = ci - 1
        if k < 0 { k = 0 }
        while k < len(notes) and notes[k][0] < 0 { k = k + 1 }
    }
    if k >= len(notes) { say("There are no notes to put words under") return nil }
    wi = k
    wtext = notes[k][2]
    mode = "words"
    stop_play()
}

fn next_sung(k, d) {
    let j = k + d
    while j >= 0 and j < len(notes) and notes[j][0] < 0 { j = j + d }
    return j
}

fn words_commit(d) {
    if notes[wi][2] != wtext {
        snap()
        notes[wi][2] = wtext
        touch()
    }
    let j = next_sung(wi, d)
    if j < 0 or j >= len(notes) {
        mode = "edit"
        ci = min(len(notes), wi + 1)
        say("Words saved")
        return nil
    }
    wi = j
    wtext = notes[j][2]
}

fn words_key(k) {
    if k == "esc" {
        if notes[wi][2] != wtext {
            snap()
            notes[wi][2] = wtext
            touch()
        }
        mode = "edit"
        ci = min(len(notes), wi + 1)
        say("Words saved")
        return nil
    }
    if k == "enter" or k == " " { words_commit(1) return nil }
    if k == "tab" or k == "down" { words_commit(1) return nil }
    if k == "shift-tab" or k == "up" { words_commit(-1) return nil }
    if k == "backspace" {
        if len(wtext) > 0 { wtext = slice(wtext, 0, len(wtext) - 1) }
        else {
            let j = next_sung(wi, -1)
            if j >= 0 { wi = j wtext = notes[j][2] }
        }
        return nil
    }
    if k == "ctrl-u" { wtext = "" return nil }
    if len(k) == 1 and ord(k) >= 33 and len(wtext) < 30 { wtext = wtext + k }
}

fn open_box_key(k) {
    if k == "esc" { mode = "edit" say("Cancelled") return nil }
    if k == "enter" {
        let p = str_trim(ptext)
        if p == "" { mode = "edit" return nil }
        let lib_name = ""
        for nm in qav_lib() {
            if lower(nm) == lower(p) or lower(nm) == lower(p) + ".qav" { lib_name = nm }
        }
        mode = "edit"
        if lib_name != "" { open_path("@songs/" + lib_name) return nil }
        if not str_starts(p, "/") and not str_starts(p, "@") { p = my_dir() + "/" + p }
        if not str_ends(lower(p), ".qav") and not fs_exists(p) { p = p + ".qav" }
        open_path(p)
        return nil
    }
    if k == "backspace" { if len(ptext) > 0 { ptext = slice(ptext, 0, len(ptext) - 1) } }
    else if k == "ctrl-v" { ptext = ptext + str_trim(split(os_clip_get(), "\n")[0]) }
    else if k == "ctrl-u" { ptext = "" }
    else if len(k) == 1 and ord(k) >= 32 and len(ptext) < 200 { ptext = ptext + k }
}

# ---------------------------------------------------------------- the song info box ------
fn to_num(x) {
    let r = os_try(num, [x])
    if r["ok"] { return r["value"] }
    return nil
}

fn open_info() {
    inf = {"sel": 0, "err": "",
           "f": [song["title"], song["artist"], song["by"], str(song["tempo"]), song["meter"], song["wave"], str(song["volume"]), "no"]}
    if song["loop"] { inf["f"][7] = "yes" }
    mode = "info"
}

fn info_apply() {
    let f = inf["f"]
    let tp = to_num(f[3])
    if tp == nil or tp < 20 or tp > 400 { inf["err"] = "Tempo is beats per minute, 20 to 400." inf["sel"] = 3 return nil }
    let mp = split(f[4], "/")
    if len(mp) != 2 { inf["err"] = "Meter looks like 4/4, 3/4 or 6/8." inf["sel"] = 4 return nil }
    let top = to_num(mp[0])
    let bot = to_num(mp[1])
    if top == nil or bot == nil or top < 1 or top > 32 or floor(top) != top or (bot != 1 and bot != 2 and bot != 4 and bot != 8 and bot != 16 and bot != 32) {
        inf["err"] = "Meter looks like 4/4, 3/4 or 6/8 (bottom number 1, 2, 4, 8, 16 or 32)."
        inf["sel"] = 4
        return nil
    }
    let vl = to_num(f[6])
    if vl == nil or vl < 0 or vl > 100 { inf["err"] = "Volume is 0 to 100." inf["sel"] = 6 return nil }
    snap()
    song["title"] = str_trim(f[0])
    song["artist"] = str_trim(f[1])
    song["by"] = str_trim(f[2])
    song["tempo"] = tp
    song["meter"] = str(floor(top)) + "/" + str(floor(bot))
    song["wave"] = f[5]
    song["volume"] = floor(vl)
    song["loop"] = f[7] == "yes"
    if song["title"] != "" { sname = song["title"] }
    inf = nil
    mode = "edit"
    touch()
    say("Song details saved")
}

fn cycle_choice(idx, d) {
    if idx == 5 {
        let p = 0
        let i = 0
        for w in WAVES { if w == inf["f"][5] { p = i } i = i + 1 }
        inf["f"][5] = WAVES[(p + d + len(WAVES)) % len(WAVES)]
    } else if idx == 7 {
        if inf["f"][7] == "yes" { inf["f"][7] = "no" } else { inf["f"][7] = "yes" }
    }
}

fn info_key(k) {
    inf["err"] = ""
    if k == "esc" { inf = nil mode = "edit" say("Cancelled") return nil }
    if k == "enter" { info_apply() return nil }
    if k == "tab" or k == "down" { inf["sel"] = (inf["sel"] + 1) % 8 return nil }
    if k == "shift-tab" or k == "up" { inf["sel"] = (inf["sel"] + 7) % 8 return nil }
    let s = inf["sel"]
    if s == 5 or s == 7 {
        if k == "left" { cycle_choice(s, -1) }
        else if k == "right" or k == " " { cycle_choice(s, 1) }
        return nil
    }
    let v = inf["f"][s]
    if k == "backspace" { if len(v) > 0 { v = slice(v, 0, len(v) - 1) } }
    else if k == "ctrl-u" { v = "" }
    else if k == "ctrl-v" { v = v + str_trim(split(os_clip_get(), "\n")[0]) }
    else if len(k) == 1 and ord(k) >= 32 and len(v) < 60 { v = v + k }
    inf["f"][s] = v
}

# ---------------------------------------------------------------- the Save box and the leave box (same as the File Editor's) ------
fn ask_leave(after) {
    lv = {"sel": 0, "after": after}
    mode = "leave"
}

fn needs_save() {
    if dirty { return true }
    return file == "" and len(notes) > 0 and not lib_open
}

fn can_close() {
    if needs_save() and mode != "leave" { stop_play() ask_leave("quit") return false }
    if mode == "leave" { return false }
    stop_play()
    return true
}

fn leave_choose(i) {
    let after = lv["after"]
    lv = nil
    mode = "edit"
    if i == 0 {
        if file == "" { open_save_box(after) return nil }
        if save_to(file) { if after == "new" { new_song() return nil } return "close" }
        return nil
    }
    if i == 1 {
        dirty = false
        if after == "new" { new_song() return nil }
        if after == "open" { mode = "open" ptext = "" return nil }
        return "close"
    }
    say("Cancelled")
    return nil
}

fn leave_key(k) {
    let key = lower(k)
    if key == "left" or key == "shift-tab" { lv["sel"] = (lv["sel"] + 2) % 3 }
    else if key == "right" or key == "tab" { lv["sel"] = (lv["sel"] + 1) % 3 }
    else if key == "enter" { return leave_choose(lv["sel"]) }
    else if key == "esc" or key == "c" { return leave_choose(2) }
    else if key == "s" or key == "y" { return leave_choose(0) }
    else if key == "d" or key == "n" { return leave_choose(1) }
    return nil
}

fn dir_of(p) {
    let parts = split(p, "/")
    let keep = []
    let i = 1
    while i < len(parts) - 1 { push(keep, parts[i]) i = i + 1 }
    return "/" + join(keep, "/")
}

fn leaf_of(p) {
    let parts = split(p, "/")
    return parts[len(parts) - 1]
}

fn file_stem() {
    let nm = song["title"]
    if nm == "" { nm = "song" }
    let out = ""
    for c in lower(nm) {
        if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") { out = out + c }
        else if c == " " or c == "_" or c == "-" { out = out + "_" }
    }
    if out == "" { out = "song" }
    return out
}

fn open_save_box(after) {
    let folder = my_dir()
    if not fs_isdir(folder) { os_try(fs_mkdir, [folder]) }
    if not fs_isdir(folder) { folder = "/home/" + os_user() }
    if not fs_isdir(folder) { folder = "/" }
    let name = file_stem() + ".qav"
    if file != "" { folder = dir_of(file) name = leaf_of(file) }
    sd = {"title": "Name your song", "field": 1, "folder": folder, "name": name, "err": "", "confirm": false, "after": after}
    mode = "saveas"
}

fn final_name() {
    let n = str_trim(sd["name"])
    if n == "" { return "" }
    if not str_ends(lower(n), ".qav") { n = n + ".qav" }
    return n
}

fn final_path() {
    let f = fs_abs("/", str_trim(sd["folder"]))
    if f == "/" { return "/" + final_name() }
    return f + "/" + final_name()
}

fn save_box_commit() {
    if final_name() == "" { sd["err"] = "Type a file name first." return nil }
    let folder = fs_abs("/", str_trim(sd["folder"]))
    if not fs_isdir(folder) { sd["err"] = "That folder does not exist." return nil }
    let p = final_path()
    if fs_isdir(p) { sd["err"] = "That name is a folder." return nil }
    if fs_exists(p) and p != file and not sd["confirm"] { sd["confirm"] = true return nil }
    if not save_to(p) { sd["err"] = "Cannot save: " + msg sd["confirm"] = false snd_event("error") return nil }
    let after = sd["after"]
    sd = nil
    mode = "edit"
    if after == "quit" { return "close" }
    if after == "new" { new_song() }
    if after == "open" { mode = "open" ptext = "" }
    return nil
}

fn save_box_key(k) {
    if sd["confirm"] {
        if lower(k) == "y" or k == "enter" { return save_box_commit() }
        sd["confirm"] = false
        return nil
    }
    sd["err"] = ""
    if k == "esc" { sd = nil mode = "edit" say("Cancelled") return nil }
    if k == "enter" { return save_box_commit() }
    if k == "tab" or k == "down" { sd["field"] = (sd["field"] + 1) % 3 return nil }
    if k == "up" or k == "shift-tab" { sd["field"] = (sd["field"] + 2) % 3 return nil }
    let f = sd["field"]
    if f == 2 { return nil }
    let key = "folder"
    if f == 1 { key = "name" }
    let v = sd[key]
    if k == "backspace" { if len(v) > 0 { v = slice(v, 0, len(v) - 1) } }
    else if k == "ctrl-v" { v = v + str_trim(split(os_clip_get(), "\n")[0]) }
    else if k == "ctrl-u" { v = "" }
    else if len(k) == 1 and ord(k) >= 32 and len(v) < 120 { v = v + k }
    sd[key] = v
    return nil
}

# ---------------------------------------------------------------- keys ------
fn leave_for(after) {
    if needs_save() { stop_play() ask_leave(after) return true }
    return false
}

fn on_key(k) {
    let lk = lower(k)
    if k == "esc" {
        if play_on { stop_play() say("Stopped") return nil }
        if needs_save() { ask_leave("quit") return nil }
        return "close"
    }
    if k == "ctrl-s" { do_save() return nil }
    if k == "ctrl-p" { open_save_box("") return nil }
    if k == "ctrl-z" { do_undo() return nil }
    if k == "ctrl-y" { do_redo() return nil }
    if k == "ctrl-n" {
        if not leave_for("new") { new_song() }
        return nil
    }
    if k == "ctrl-o" {
        if not leave_for("open") { mode = "open" ptext = "" }
        return nil
    }
    if k == "f1" or k == "?" { mode = "help" return nil }
    if k == "f2" { open_info() return nil }
    if k == "f3" { set_tempo(song["tempo"] - 5) say("Tempo " + str(song["tempo"])) return nil }
    if k == "f4" { set_tempo(song["tempo"] + 5) say("Tempo " + str(song["tempo"])) return nil }
    if k == "enter" { toggle_play(false) return nil }
    if k == "left" { if ci > 0 { ci = ci - 1 } return nil }
    if k == "right" { if ci < len(notes) { ci = ci + 1 } return nil }
    if k == "home" { ci = 0 return nil }
    if k == "end" { ci = len(notes) return nil }
    if k == "up" { shift_pitch(1) return nil }
    if k == "down" { shift_pitch(-1) return nil }
    if k == "pgup" or k == "pageup" { shift_pitch(12) return nil }
    if k == "pgdn" or k == "pagedown" { shift_pitch(-12) return nil }
    if k == "backspace" { do_delete(true) return nil }
    if k == "delete" { do_delete(false) return nil }
    if k == " " or lk == "r" { put_note(-1, cur_beats()) return nil }
    if k == "#" or k == "+" { shift_pitch(1) return nil }
    if k == "-" { shift_pitch(-1) return nil }
    if k == "[" { change_length(0.5) return nil }
    if k == "]" { change_length(2.0) return nil }
    if k == "<" or lk == "z" { set_octave(oct - 1) return nil }
    if k == ">" or lk == "x" { set_octave(oct + 1) return nil }
    if k == "." { dot = not dot trip = false say("Dotted notes: " + str_yes(dot)) return nil }
    if lk == "t" { trip = not trip dot = false say("Triplet notes: " + str_yes(trip)) return nil }
    if lk == "p" { toggle_play(true) return nil }
    if lk == "w" { start_words() return nil }
    if lk == "i" { open_info() return nil }
    if lk == "l" { snap() song["loop"] = not song["loop"] dirty = true say("Loop: " + str_yes(song["loop"])) return nil }
    if lk == "v" { cycle_wave() return nil }
    if len(k) == 1 and k >= "1" and k <= "6" { set_length(num(k) - 1) return nil }
    if len(k) == 1 and (lk == "a" or lk == "b" or lk == "c" or lk == "d" or lk == "e" or lk == "f" or lk == "g") { type_letter(k) return nil }
    return nil
}

fn str_yes(b) {
    if b { return "on" }
    return "off"
}

fn cycle_wave() {
    let p = 0
    let i = 0
    for w in WAVES { if w == song["wave"] { p = i } i = i + 1 }
    snap()
    song["wave"] = WAVES[(p + 1) % len(WAVES)]
    dirty = true
    say("Voice: " + song["wave"])
}

# ---------------------------------------------------------------- the mouse ------
fn hot_at(x, y) {
    for h in hot {
        if x >= h[0] and x < h[0] + h[2] and y >= h[1] and y < h[1] + h[3] { return h }
    }
    return nil
}

fn run_button(name) {
    if name == "New" { if not leave_for("new") { new_song() } }
    else if name == "Open" { if not leave_for("open") { mode = "open" ptext = "" } }
    else if name == "Save" { do_save() }
    else if name == "Play" { toggle_play(false) }
    else if name == "Words" { start_words() }
    else if name == "Info" { open_info() }
    else if name == "Help" { mode = "help" }
}

fn staff_geometry() {
    let sz = win_size()
    let h = sz[1]
    let ph = max(9, min(17, h - 16))
    return [4, ph]
}

fn staff_click(x, y) {
    let g = staff_geometry()
    let ph = g[1]
    let r = y - 4
    if r < 0 or r >= ph { return nil }
    let step = vtop - r
    let m = step_midi(step)
    if m < 12 or m > 119 { return nil }
    layout()
    let col = x - 4 + hx - 1
    let n = len(notes)
    let i = 0
    let hit = -1
    while i < n {
        if col >= xs[i] - 1 and col < xs[i] + cell_w(i) - 1 { hit = i }
        i = i + 1
    }
    if hit >= 0 {
        if notes[hit][0] < 0 and false { return nil }
        if notes[hit][0] != m {
            snap()
            notes[hit][0] = m
            touch()
            hear(m, notes[hit][1])
            say(midi_name(m))
        }
        ci = hit + 1
        return nil
    }
    if col < 0 { return nil }
    ci = n
    put_note(m, cur_beats())
}

fn tempo_from_x(x) {
    let pos = max(0, min(slider_w - 1, x - slider_x))
    return T_MIN + round(pos * (T_MAX - T_MIN) / (slider_w - 1), 0)
}

fn on_click(x, y) {
    let h = hot_at(x, y)
    if h != nil {
        let nm = h[4]
        if nm == "btn" { run_button(h[5]) }
        else if nm == "len" { set_length(h[5]) }
        else if nm == "dot" { dot = not dot trip = false say("Dotted notes: " + str_yes(dot)) }
        else if nm == "trip" { trip = not trip dot = false say("Triplet notes: " + str_yes(trip)) }
        else if nm == "oct" { set_octave(oct + h[5]) }
        else if nm == "slider" { slider_drag = true set_tempo(tempo_from_x(x)) }
        else if nm == "wave" { cycle_wave() }
        else if nm == "key" { put_note(h[5], cur_beats()) }
        else if nm == "rest" { put_note(-1, cur_beats()) }
        return nil
    }
    staff_click(x, y)
}

# ---------------------------------------------------------------- life cycle ------
fn init(args) {
    new_song()
    if len(args) > 0 { open_path(args[0]) }
    else { say("New song.   Type A to G for notes, 1 to 6 for the length, Enter plays, F1 = help") }
    win_title("Music Composer")
}

fn event(ev) {
    let t = ev["type"]
    if t == "key" {
        let k = ev["key"]
        if mode == "open" { open_box_key(k) return nil }
        if mode == "saveas" { return save_box_key(k) }
        if mode == "leave" { return leave_key(k) }
        if mode == "info" { info_key(k) return nil }
        if mode == "words" { words_key(k) return nil }
        if mode == "help" { mode = "edit" return nil }
        return on_key(k)
    }
    if mode != "edit" { return nil }
    if t == "wheel" {
        vtop = max(24, min(60, vtop + ev["delta"]))
        return nil
    }
    if t == "click" { on_click(ev["x"], ev["y"]) return nil }
    if t == "drag" and slider_drag { set_tempo(tempo_from_x(ev["x"])) return nil }
    if t == "release" { slider_drag = false }
    return nil
}

# ---------------------------------------------------------------- drawing ------
fn frame(t, x, y, bw, bh, title) {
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

fn draw_field(t, x, y, bw, text, active) {
    let bg = t["panel"]
    let fg = t["fg"]
    if active { bg = t["sel"] fg = t["selfg"] }
    win_rect(x, y, bw, 1, bg)
    let shown = text
    if active { shown = shown + "_" }
    if len(shown) > bw - 2 { shown = slice(shown, len(shown) - (bw - 2)) }
    win_text(x + 1, y, shown, fg, bg)
}

fn add_hot(x, y, w, h, name, arg) { push(hot, [x, y, w, h, name, arg]) }

fn draw_buttons(t, w) {
    let names = ["New", "Open", "Save", "Play", "Words", "Info", "Help"]
    let x = 1
    for nm in names {
        let label = " " + nm + " "
        if nm == "Play" and play_on { label = " Stop " }
        win_text(x, 1, label, t["fg"], t["inactive"])
        add_hot(x, 1, len(label), 1, "btn", nm)
        x = x + len(label) + 1
    }
    let tail = "Ctrl+S save  Ctrl+Z undo  F1 help"
    if x + len(tail) + 2 < w { win_text(w - len(tail) - 1, 1, tail, t["dim"], t["panel"]) }
}

fn draw_tempo(t, w) {
    win_text(1, 2, "Tempo", t["fg"], t["panel"])
    slider_x = 8
    slider_w = max(12, min(48, w - 60))
    win_rect(slider_x, 2, slider_w, 1, t["inactive"])
    let pos = floor((min(T_MAX, max(T_MIN, song["tempo"])) - T_MIN) * (slider_w - 1) / (T_MAX - T_MIN))
    win_rect(slider_x, 2, pos, 1, t["accent"])
    win_rect(slider_x + pos, 2, 1, 1, t["sel"])
    add_hot(slider_x, 2, slider_w, 1, "slider", 0)
    let x = slider_x + slider_w + 1
    win_text(x, 2, str(song["tempo"]) + " bpm", t["fg"], t["panel"])
    x = x + 9
    let info = song["meter"] + "   voice: " + song["wave"] + "   vol " + str(song["volume"])
    if song["loop"] { info = info + "   loop" }
    win_text(x, 2, info, t["dim"], t["panel"])
    add_hot(x + len(song["meter"]) + 3, 2, 8 + len(song["wave"]), 1, "wave", 0)
}

fn draw_lengths(t, w) {
    win_text(1, 3, "Notes", t["fg"], t["panel"])
    let x = 7
    let i = 0
    while i < 6 {
        let label = " " + str(i + 1) + " " + LNAMES[i] + " "
        if i == li { win_text(x, 3, label, t["selfg"], t["sel"]) } else { win_text(x, 3, label, t["fg"], t["inactive"]) }
        add_hot(x, 3, len(label), 1, "len", i)
        x = x + len(label) + 1
        i = i + 1
    }
    let dl = " . dotted "
    if dot { win_text(x, 3, dl, t["selfg"], t["sel"]) } else { win_text(x, 3, dl, t["fg"], t["inactive"]) }
    add_hot(x, 3, len(dl), 1, "dot", 0)
    x = x + len(dl) + 1
    let tl = " T triplet "
    if trip { win_text(x, 3, tl, t["selfg"], t["sel"]) } else { win_text(x, 3, tl, t["fg"], t["inactive"]) }
    add_hot(x, 3, len(tl), 1, "trip", 0)
    x = x + len(tl) + 1
    win_text(x, 3, " < ", t["fg"], t["inactive"])
    add_hot(x, 3, 3, 1, "oct", -1)
    win_text(x + 3, 3, " octave " + str(oct) + " ", t["fg"], t["panel"])
    win_text(x + 14, 3, " > ", t["fg"], t["inactive"])
    add_hot(x + 14, 3, 3, 1, "oct", 1)
}

fn ledger(x, row, ys, ph, t) {
    if row >= 0 and row < ph { win_text(x - 1, ys + row, "───", t["dim"], t["bg"]) }
}

fn draw_staff(t, w, ph) {
    let ys = 4
    layout()
    win_rect(0, ys, w, ph + 2, t["bg"])
    let n = len(notes)
    # keep the cursor and the last note in view
    let cur_x = xs[min(ci, n)]
    let vw = w - 6
    if cur_x - hx < 2 { hx = max(0, cur_x - 8) }
    if cur_x - hx > vw - 10 { hx = cur_x - vw + 14 }
    if play_on and pidx >= 0 and pidx < n {
        if xs[pidx] - hx < 2 or xs[pidx] - hx > vw - 10 { hx = max(0, xs[pidx] - 6) }
    }
    let vk = ci - 1
    if mode == "words" { vk = wi }
    if play_on and pidx >= 0 { vk = pidx }
    if vk >= 0 and vk < n and notes[vk][0] >= 0 {
        let rr = vtop - midi_step(notes[vk][0])
        if rr < 2 or rr > ph - 3 { vtop = midi_step(notes[vk][0]) + floor(ph / 2) }
    }
    # the five staff lines (E4 G4 B4 D5 F5) and the clef letter
    let line_steps = [30, 32, 34, 36, 38]
    for s in line_steps {
        let rr = vtop - s
        if rr >= 0 and rr < ph { win_text(3, ys + rr, str_rep("─", w - 4), t["dim"], t["bg"]) }
    }
    let gr = vtop - 32
    if gr >= 0 and gr < ph { win_text(1, ys + gr, "G", t["accent"], t["bg"]) }
    let x0 = 4
    for bx in bars {
        let cx = x0 + bx - hx
        if cx >= x0 and cx < w - 1 {
            let s = 30
            while s <= 38 {
                let rr = vtop - s
                if rr >= 0 and rr < ph { win_text(cx, ys + rr, "│", t["dim"], t["bg"]) }
                s = s + 1
            }
        }
    }
    # the cursor
    let ccx = x0 + cur_x - hx
    if mode == "edit" and ccx >= x0 - 1 and ccx < w - 1 {
        let r2 = 0
        while r2 < ph {
            win_text(ccx, ys + r2, "┃", t["accent"], t["bg"])
            r2 = r2 + 1
        }
    }
    # the notes
    let i = 0
    while i < n {
        let cx = x0 + xs[i] - hx + 1
        if cx > w - 2 { i = n }
        else {
            if cx + cell_w(i) > x0 - 1 {
                let nt = notes[i]
                let fgc = t["fg"]
                let bgc = t["bg"]
                if i == ci - 1 and mode == "edit" { fgc = t["selfg"] bgc = t["sel"] }
                if mode == "words" and i == wi { fgc = "#000000" bgc = t["warn"] }
                if play_on and i == pidx { fgc = "#000000" bgc = t["ok"] }
                if nt[0] < 0 {
                    let rr = vtop - 34
                    if rr >= 0 and rr < ph { win_text(cx, ys + rr, "=", fgc, bgc) }
                } else {
                    let st = midi_step(nt[0])
                    let rr = vtop - st
                    if st >= 40 {
                        let e = 40
                        while e <= st { ledger(cx, vtop - e, ys, ph, t) e = e + 2 }
                    } else if st <= 28 {
                        let e2 = 28
                        while e2 >= st { ledger(cx, vtop - e2, ys, ph, t) e2 = e2 - 2 }
                    }
                    if rr >= 0 and rr < ph {
                        let head = "@"
                        if nt[1] >= 2 - 0.0001 { head = "O" }
                        win_text(cx, ys + rr, head, fgc, bgc)
                        if PC_SHARP[nt[0] % 12] { win_text(cx - 1, ys + rr, "#", t["warn"], t["bg"]) }
                    }
                }
                win_text(cx, ys + ph, len_label(nt[1]), t["dim"], t["bg"])
                if nt[2] != "" { win_text(cx, ys + ph + 1, nt[2], t["accent"], t["bg"]) }
            }
            i = i + 1
        }
    }
    if n == 0 { win_text(x0 + 2, ys + floor(ph / 2), "Type a note (A to G), click the staff, or click a piano tile", t["dim"], t["bg"]) }
}

fn draw_piano(t, w, py) {
    let pov = max(0, min(6, oct - 1))
    let ntiles = min(22, floor((w - 3) / 3))
    let px = 2
    let act = -1
    if ci > 0 and notes[ci - 1][0] >= 0 { act = notes[ci - 1][0] }
    if mode == "words" and wi < len(notes) { act = notes[wi][0] }
    let playing = -1
    if play_on and pidx >= 0 and pidx < len(notes) { playing = notes[pidx][0] }
    win_rect(0, py - 1, w, 7, t["panel"])
    # the black keys come first in the click list (they sit on top)
    let k = 0
    while k < ntiles {
        let pc = WHITE_PC[k % 7]
        let m = (pov + floor(k / 7) + 1) * 12 + pc
        if (k % 7 == 0 or k % 7 == 1 or k % 7 == 3 or k % 7 == 4 or k % 7 == 5) and k + 1 < ntiles {
            add_hot(px + 3 * k + 2, py, 2, 2, "key", m + 1)
        }
        k = k + 1
    }
    k = 0
    while k < ntiles {
        let pc2 = WHITE_PC[k % 7]
        let m2 = (pov + floor(k / 7) + 1) * 12 + pc2
        let x = px + 3 * k
        let col = "#E6E6E6"
        if m2 == act { col = t["accent"] }
        if m2 == key_midi and not play_on { col = t["sel"] }
        if m2 == playing { col = t["ok"] }
        win_rect(x, py, 2, 4, col)
        add_hot(x, py, 3, 4, "key", m2)
        let lab = LETTERS[k % 7]
        if k % 7 == 0 { lab = "C" + str(pov + floor(k / 7)) }
        win_text(x, py + 4, lab, t["dim"], t["panel"])
        k = k + 1
    }
    k = 0
    while k < ntiles {
        let pc3 = WHITE_PC[k % 7]
        let m3 = (pov + floor(k / 7) + 1) * 12 + pc3
        if (k % 7 == 0 or k % 7 == 1 or k % 7 == 3 or k % 7 == 4 or k % 7 == 5) and k + 1 < ntiles {
            let bx = px + 3 * k + 2
            let bc = "#1A1A1A"
            if m3 + 1 == act { bc = t["accent"] }
            if m3 + 1 == playing { bc = t["ok"] }
            if m3 + 1 == key_midi and not play_on { bc = t["sel"] }
            win_rect(bx, py, 2, 2, bc)
        }
        k = k + 1
    }
    add_hot(px, py + 4, ntiles * 3, 1, "none", 0)
}

fn draw_status(t, w, h) {
    let n = len(notes)
    let info = ""
    if ci > 0 {
        let pn = notes[ci - 1]
        info = midi_name(pn[0]) + " " + len_words(pn[1])
        if pn[2] != "" { info = info + "  \"" + pn[2] + "\"" }
        info = "Last note: " + info + "     "
    }
    let bb = bar_beats()
    let at = sum_beats(ci)
    let barno = floor(at / bb) + 1
    let beat = round(at - floor(at / bb) * bb + 1, 2)
    if play_on and pidx >= 0 { info = "Playing note " + str(pidx + 1) + " of " + str(n) + "     " + info }
    info = info + "Note " + str(ci) + " of " + str(n) + "   bar " + str(barno) + " beat " + str(beat) + "   length: " + len_words(cur_beats()) + "   octave " + str(oct)
    let secs = floor(sum_beats(n) * 60.0 / song["tempo"])
    let sec2 = str(secs % 60)
    if secs % 60 < 10 { sec2 = "0" + sec2 }
    info = info + "   song " + str(floor(secs / 60)) + ":" + sec2
    win_text(1, h - 3, slice(info, 0, w - 2), t["fg"], t["panel"])
    if w >= 90 { win_text(0, h - 2, slice(" A-G note  Space rest  1-6 length  . dot  Z/X octave  Up/Down pitch  [ ] longer/shorter  W words  Enter play", 0, w), t["dim"], t["panel"]) }
    else { win_text(0, h - 2, slice(" A-G note  Space rest  1-6 length  Enter play  F1 help", 0, w), t["dim"], t["panel"]) }
    # the bottom line: the file name, a line ( | ), then the notice in a small highlighted box
    win_rect(0, h - 1, w, 1, t["bg"])
    let nm = sname
    if file != "" { nm = leaf_of(file) }
    if dirty { nm = nm + "*" }
    nm = " " + nm
    if len(nm) > floor(w / 2) { nm = slice(nm, 0, floor(w / 2) - 1) + "~" }
    win_text(0, h - 1, nm, t["fg"], t["bg"])
    if msg != "" {
        let nx = len(nm)
        win_text(nx, h - 1, " | ", t["dim"], t["bg"])
        nx = nx + 3
        if nx < w { win_text(nx, h - 1, slice(" " + msg + " ", 0, w - nx), t["selfg"], t["sel"]) }
    }
}

fn draw_open_box(t, w, h) {
    let bw = min(w - 2, 70)
    let x = floor((w - bw) / 2)
    let y = max(0, floor(h / 2) - 4)
    frame(t, x, y, bw, 9, "Open a song")
    win_text(x + 2, y + 2, slice("File name or path (a built-in song name works too):", 0, bw - 4), t["fg"], t["bg"])
    draw_field(t, x + 2, y + 3, bw - 4, ptext, true)
    win_text(x + 2, y + 5, slice("Built-in: " + join(qav_lib(), " "), 0, bw - 4), t["dim"], t["bg"])
    win_text(x + 2, y + 7, "Enter = open   Esc = cancel", t["dim"], t["bg"])
}

fn draw_words_box(t, w, h) {
    let bw = min(w - 2, 64)
    let x = floor((w - bw) / 2)
    let y = h - 12
    frame(t, x, y, bw, 7, "Words under the notes")
    let nt = notes[wi]
    win_text(x + 2, y + 1, slice("Note " + str(wi + 1) + ":  " + midi_name(nt[0]) + "  " + len_words(nt[1]), 0, bw - 4), t["fg"], t["bg"])
    draw_field(t, x + 2, y + 3, bw - 4, wtext, true)
    win_text(x + 2, y + 5, slice("Space / Enter = next note   Backspace = back   end with - to join syllables   _ holds   Esc = done", 0, bw - 4), t["dim"], t["bg"])
}

fn draw_info_box(t, w, h) {
    let bw = min(w - 2, 66)
    let bh = 17
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
    frame(t, x, y, bw, bh, "Song details")
    let labels = ["Title", "Artist", "Written by", "Tempo (20 - 400)", "Meter (4/4, 3/4, 6/8 ...)", "Voice (Left / Right)", "Volume (0 - 100)", "Loop (Left / Right)"]
    let i = 0
    while i < 8 {
        let ly = y + 2 + i
        win_text(x + 2, ly, str_pad(labels[i], 26), t["dim"], t["bg"])
        draw_field(t, x + 28, ly, bw - 30, inf["f"][i], inf["sel"] == i)
        i = i + 1
    }
    if inf["err"] != "" { win_text(x + 2, y + 12, slice(inf["err"], 0, bw - 4), t["err"], t["bg"]) }
    else { win_text(x + 2, y + 12, slice("Tab / Up / Down = next field   Enter = OK   Esc = cancel", 0, bw - 4), t["dim"], t["bg"]) }
    win_text(x + 2, y + 14, slice("These are saved in the song file (title, artist, tempo ...).", 0, bw - 4), t["dim"], t["bg"])
}

fn final_path_text(n) {
    let f = fs_abs("/", str_trim(sd["folder"]))
    if n == "(no name yet)" { return f + "/" }
    if f == "/" { return "/" + n }
    return f + "/" + n
}

fn draw_save_box(t, w, h) {
    let bw = min(w - 2, 64)
    let bh = 14
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
    frame(t, x, y, bw, bh, sd["title"])
    let iw = bw - 4
    win_text(x + 2, y + 2, "Folder:", t["dim"], t["bg"])
    draw_field(t, x + 2, y + 3, iw, sd["folder"], sd["field"] == 0 and not sd["confirm"])
    win_text(x + 2, y + 5, "File name:", t["dim"], t["bg"])
    draw_field(t, x + 2, y + 6, iw, sd["name"], sd["field"] == 1 and not sd["confirm"])
    win_text(x + 2, y + 8, "File type:", t["dim"], t["bg"])
    let tb = t["panel"]
    let tf = t["fg"]
    if sd["field"] == 2 and not sd["confirm"] { tb = t["sel"] tf = t["selfg"] }
    win_rect(x + 2, y + 9, iw, 1, tb)
    win_text(x + 3, y + 9, "<  .qav  >", tf, tb)
    let fname = final_name()
    if fname == "" { fname = "(no name yet)" }
    win_text(x + 2, y + 11, slice("Saves as: " + final_path_text(fname), 0, iw), t["dim"], t["bg"])
    if sd["confirm"] {
        win_text(x + 2, y + 12, slice("That file exists. Replace it? (Y/N)", 0, iw), t["warn"], t["bg"])
    } else if sd["err"] != "" {
        win_text(x + 2, y + 12, slice(sd["err"], 0, iw), t["err"], t["bg"])
    } else {
        win_text(x + 2, y + 12, slice("Tab / Up / Down = field   Enter = save   Esc = cancel", 0, iw), t["dim"], t["bg"])
    }
}

fn leave_layout(w, h) {
    let bw = min(w - 2, 58)
    let bh = 10
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
    let labels = ["Save", "Don't save", "Cancel"]
    let xl = []
    let total = 0
    for lb in labels { total = total + len(lb) + 4 }
    total = total + 2
    let bx = x + max(1, floor((bw - total) / 2))
    for lb in labels {
        push(xl, bx)
        bx = bx + len(lb) + 5
    }
    return [x, y, bw, bh, xl, y + bh - 3]
}

fn draw_leave(t, w, h) {
    let lay = leave_layout(w, h)
    let x = lay[0]
    let y = lay[1]
    let bw = lay[2]
    frame(t, x, y, bw, lay[3], "Unsaved changes")
    let nm = "this song"
    if file != "" { nm = leaf_of(file) }
    win_text(x + 2, y + 2, slice("Save the changes to " + nm + "?", 0, bw - 4), t["fg"], t["bg"])
    win_text(x + 2, y + 3, slice("Unsaved changes will be LOST if you leave", 0, bw - 4), t["warn"], t["bg"])
    win_text(x + 2, y + 4, slice("without saving.", 0, bw - 4), t["warn"], t["bg"])
    let labels = ["Save", "Don't save", "Cancel"]
    let i = 0
    for lb in labels {
        let txt = "  " + lb + "  "
        if i == lv["sel"] { win_text(lay[4][i], lay[5], txt, t["selfg"], t["sel"]) }
        else { win_text(lay[4][i], lay[5], txt, t["fg"], t["inactive"]) }
        i = i + 1
    }
    win_text(x + 2, y + 8, slice("S / D / C or Left, Right + Enter", 0, bw - 4), t["dim"], t["bg"])
}

let HELP = [
    "MUSIC COMPOSER - writes songs (.qav files)",
    "",
    "TYPING NOTES   (the cursor | sits between the notes; new notes go in at the cursor)",
    "  A B C D E F G    a note, in the current octave and length      Space or R   a rest",
    "  1 2 3 4 5 6      length of new notes: whole, half, quarter, eighth, 16th, 32nd",
    "  .   dotted notes (longer by half)        T   triplet notes",
    "  Z / X  (or < >)  octave down / up        you can also click the piano tiles or the staff",
    "",
    "CHANGING THE NOTE JUST BEFORE THE CURSOR (it is lit)",
    "  Up / Down  a semitone (that is how you make sharps and flats: # or + and - do the same)",
    "  PgUp / PgDn  an octave        [ ]  half as long / twice as long        Backspace  delete it",
    "  Left / Right / Home / End  move the cursor      Delete  deletes the note after the cursor",
    "  Click a note's column on the staff to select it or to move it to the row you click.",
    "",
    "PLAYING        Enter plays the whole song / stops      P  plays from the cursor",
    "TEMPO          drag the slider with the mouse, or F3 / F4 (5 slower / faster); F2 = exact value",
    "WORDS          W  puts words under the notes: type a syllable, Space for the next note",
    "               (end a syllable with - to join it to the next:  Joy- ful)",
    "SONG DETAILS   F2 or I: title, artist, tempo, meter, voice (wave), volume, loop      V  changes the voice",
    "FILES          Ctrl+S save   Ctrl+P save as   Ctrl+O open   Ctrl+N new   Ctrl+Z / Ctrl+Y undo / redo",
    "",
    "Songs are saved in /home/<you>/songs and play in the Jukebox and with  play  in the Terminal.",
    "Press any key to close this help."
]

fn draw_help(t, w, h) {
    let bw = min(w - 2, 104)
    let bh = min(h - 2, len(HELP) + 2)
    let x = floor((w - bw) / 2)
    let y = max(0, floor((h - bh) / 2))
    frame(t, x, y, bw, bh, "Help")
    let i = 0
    while i < bh - 2 and i < len(HELP) {
        win_text(x + 2, y + 1 + i, slice(HELP[i], 0, bw - 4), t["fg"], t["bg"])
        i = i + 1
    }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    hot = []
    win_rect(0, 0, w, h, t["panel"])
    let nm = sname
    if file != "" { nm = leaf_of(file) }
    let star = ""
    if dirty { star = "*" }
    win_text(0, 0, str_pad(" Music Composer  -  " + nm + star, w), t["selfg"], t["sel"])
    draw_buttons(t, w)
    draw_tempo(t, w)
    draw_lengths(t, w)
    let ph = max(9, min(17, h - 16))
    draw_staff(t, w, ph)
    draw_piano(t, w, 4 + ph + 3)
    draw_status(t, w, h)
    if mode == "open" { draw_open_box(t, w, h) }
    else if mode == "saveas" { draw_save_box(t, w, h) }
    else if mode == "leave" { draw_leave(t, w, h) }
    else if mode == "info" { draw_info_box(t, w, h) }
    else if mode == "words" { draw_words_box(t, w, h) }
    else if mode == "help" { draw_help(t, w, h) }
}
