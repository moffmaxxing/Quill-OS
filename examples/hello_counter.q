# name: Hello Counter
# icon: H
# version: 1.0
# size: 30x8
# mode: center
# desc: Click or press a key to count (Q quits)
let n = 0

fn event(ev) {
    if ev["type"] == "key" and ev["key"] == "q" { return "close" }
    if ev["type"] == "key" or ev["type"] == "click" { n = n + 1 }
}

fn draw() {
    let t = os_theme()
    win_rect(0, 0, 30, 8, t["panel"])
    win_text(2, 2, "Count: " + str(n), t["fg"], t["panel"])
    win_text(2, 5, "click or press a key", t["dim"], t["panel"])
    win_title("Counter " + str(n))
}
