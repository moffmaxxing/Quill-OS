# name: Task Manager
# icon: M
# group: SYSTEM
# version: 1.0
# size: 100x33
# desc: See running apps and end the ones that misbehave (Del / E ends a task, S / P N T C A sort, R reverses, F1 lists the keys)

let sel = 0
let msg = ""
let rows = []
let SORTS = ["pid", "name", "state", "cpu", "age"]
let sort_i = 0
let rev = false

fn less(a, b) {
    let k = SORTS[sort_i]
    let x = a[k]
    let y = b[k]
    if k == "name" or k == "state" { x = lower(x) y = lower(y) }
    if rev { return x > y }
    return x < y
}

# the process list in the chosen order (insertion sort: the list is short)
fn get_rows() {
    let src = os_ps()
    let out = []
    for p in src {
        let i = len(out)
        push(out, p)
        while i > 0 and less(p, out[i - 1]) {
            out[i] = out[i - 1]
            i = i - 1
        }
        out[i] = p
    }
    return out
}

fn init(args) { rows = get_rows() }

fn tick() { rows = get_rows() }

fn set_sort(i) {
    if sort_i == i { rev = not rev } else { sort_i = i rev = false }
    let dir = "ascending"
    if rev { dir = "descending" }
    msg = "Sorted by " + SORTS[sort_i] + " (" + dir + ")"
    rows = get_rows()
}

fn end_task() {
    if sel >= 0 and sel < len(rows) {
        os_kill(rows[sel]["pid"])
        msg = "Asked " + rows[sel]["name"] + " to stop"
    }
}

fn event(ev) {
    rows = get_rows()
    if ev["type"] == "key" {
        let k = lower(ev["key"])
        if k == "esc" or k == "q" { return "close" }
        if k == "up" { sel = max(0, sel - 1) }
        else if k == "down" { sel = min(len(rows) - 1, sel + 1) }
        else if k == "pageup" or k == "pgup" { sel = max(0, sel - 10) }
        else if k == "pagedown" or k == "pgdn" { sel = min(len(rows) - 1, sel + 10) }
        else if k == "home" { sel = 0 }
        else if k == "end" { sel = max(0, len(rows) - 1) }
        else if k == "delete" or k == "k" or k == "e" or k == "ctrl-k" { end_task() }
        else if k == "s" { set_sort((sort_i + 1) % len(SORTS)) }
        else if k == "r" { rev = not rev msg = "Order reversed" rows = get_rows() }
        else if k == "p" { set_sort(0) }
        else if k == "n" { set_sort(1) }
        else if k == "t" { set_sort(2) }
        else if k == "c" { set_sort(3) }
        else if k == "a" { set_sort(4) }
        else if k == "f5" { msg = "Refreshed" rows = get_rows() }
        else if k == "f1" or k == "?" or k == "h" { msg = "Del / E / K end task   S sort   P N T C A sort by PID Name State CPU Age   R reverse   Home End PgUp PgDn   Q quit" }
    }
    else if ev["type"] == "click" {
        if ev["y"] == 2 {
            let x = ev["x"]
            if x < 7 { set_sort(0) } else if x < 27 { set_sort(1) } else if x < 37 { set_sort(2) } else if x < 46 { set_sort(3) } else { set_sort(4) }
        }
        if ev["y"] >= 3 and ev["y"] < 3 + len(rows) { sel = ev["y"] - 3 }
        if ev["y"] == win_size()[1] - 1 and ev["x"] < 12 { end_task() }
    }
}

fn draw() {
    let t = os_theme()
    let sz = win_size()
    let w = sz[0]
    let h = sz[1]
    rows = get_rows()
    if sel >= len(rows) { sel = max(0, len(rows) - 1) }
    win_rect(0, 0, w, h, t["panel"])
    let s = os_uptime()
    let u = fs_usage()
    win_text(1, 0, "Up " + str(floor(s / 60)) + "m " + str(s % 60) + "s    Processes: " + str(len(rows)) + "    Disk: " + str(floor(u["used"] / 1024)) + " KB / " + str(floor(u["limit"] / 1048576)) + " MB", t["fg"], t["panel"])
    win_rect(0, 2, w, 1, t["accent"])
    let marks = ["", "", "", "", ""]
    marks[sort_i] = " v"
    if rev { marks[sort_i] = " ^" }
    win_text(1, 2, str_pad("PID" + marks[0], 6) + str_pad("Name" + marks[1], 20) + str_pad("State" + marks[2], 10) + str_pad("CPU ms" + marks[3], 9) + "Age s" + marks[4], t["titlefg"], t["accent"])
    let i = 0
    for p in rows {
        if 3 + i < h - 1 {
            let bg = t["panel"]
            let fg = t["fg"]
            if p["state"] != "running" { fg = t["err"] }
            if i == sel { bg = t["sel"] fg = t["selfg"] }
            win_rect(0, 3 + i, w, 1, bg)
            win_text(1, 3 + i, str_pad(p["pid"], 6) + str_pad(p["name"], 20) + str_pad(p["state"], 10) + str_pad(p["cpu"], 9) + str(p["age"]), fg, bg)
        }
        i = i + 1
    }
    win_rect(0, h - 1, w, 1, t["bg"])
    win_text(0, h - 1, " [End Task] ", t["selfg"], t["err"])
    win_text(13, h - 1, slice(msg, 0, max(0, w - 14)), t["fg"], t["bg"])
    if msg == "" { win_text(13, h - 1, slice("Del/E end task   S sort   P N T C A sort by column   R reverse   Home End PgUp PgDn   F1 help   Q quit", 0, max(0, w - 14)), t["dim"], t["bg"]) }
}
