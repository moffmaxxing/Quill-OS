"""Builds osimage/system/dict/qav.z - the dictionary behind Auto Complete and the Insert tool for .qav song files.

Run:  python tools/make_qavdict.py          (from the Quill OS folder)

Line kinds in the compressed file (one per line, TAB separated; a newline inside a template is written \\n):
  K|key|description|template              a header key:  tempo: 120      (offered at the start of a line)
  W|word|description|template             a word inside music:  mf  q.  tempo=140
  V|key|value|description                 a value for  key:  or  key=    (wave: square)
  P|category|trigger|title|template       a phrase: Insert tool (ALT I) and Auto Complete at the start of a line
In templates: $0 is where the cursor lands, %{Label|default} is a blank the Insert tool asks for.
"""
import os
import sys
import zlib

K = []   # header keys
W = []   # words
V = []   # values
P = []   # phrases


def key(k, desc, tpl=None):
    K.append((k, desc, tpl or k + ": $0"))


def word(w, desc, tpl=None):
    W.append((w, desc, tpl or w))


def val(k, v, desc=""):
    V.append((k, v, desc))


def phrase(cat, trig, title, tpl):
    P.append((cat, trig, title, tpl))


# ------------------------------------------------------------------------------ header keys
key("qav", "the file format number (always 1)", "qav: 1$0")
key("title", "the name of the song", "title: $0")
key("artist", "who plays or arranged it", "artist: $0")
key("by", "who wrote the tune", "by: $0")
key("album", "the collection it belongs to", "album: $0")
key("about", "a one line description", "about: $0")
key("tempo", "beats per minute (a beat is a quarter note), 20 - 400", "tempo: 120$0")
key("meter", "beats per bar: 4/4  3/4  6/8 ...", "meter: 4/4$0")
key("wave", "the sound of the voice: square sine triangle saw pulse noise", "wave: square$0")
key("volume", "how loud, 0 - 100", "volume: 80$0")
key("octave", "the octave notes are played in (4 holds middle C), 0 - 8", "octave: 4$0")
key("staccato", "percent of each note that sounds, 10 - 100", "staccato: 90$0")
key("transpose", "shift every note by semitones, -48 to 48", "transpose: 0$0")
key("length", "the note length used until you change it: w h q e s t", "length: q$0")
key("loop", "yes = play the song again and again", "loop: yes$0")
key("lyrics", "words to sing: one syllable per note, a trailing - joins syllables, _ skips a note", "lyrics: $0")

# ------------------------------------------------------------------------------ structure words
word("scene", "a text picture: scene name yellow on blue ... end", "scene $0\n  |\nend")
word("play", "play a [section] here:  play chorus  or  play chorus x2", "play $0")
word("end", "closes a scene block", "end")
word("[song]", "the arrangement: the order sections are played", "[song]\nplay $0")
word("show:", "switch to a scene from here on:  show:sunrise", "show:$0")

# ------------------------------------------------------------------------------ lengths
LENS = [("w", "whole note (4 beats)"), ("h", "half note (2 beats)"), ("q", "quarter note (1 beat)"),
        ("e", "eighth note (1/2 beat)"), ("s", "sixteenth note (1/4 beat)"), ("t", "thirty-second note (1/8 beat)")]
for l, d in LENS:
    word(l, "length: " + d, l)
    val("length", l, d)
for l, d in LENS[:-1]:
    word(l + ".", "dotted %s (1.5 times as long)" % d.split(" (")[0], l + ".")
    val("length", l + ".", "dotted " + d.split(" (")[0])
for l, d in LENS[:-1]:
    word(l + "3", "triplet %s (2/3 as long)" % d.split(" (")[0], l + "3")
    val("length", l + "3", "triplet " + d.split(" (")[0])
val("length", "h+q", "tied: half + quarter")
val("length", "q+e", "tied: quarter + eighth")
word("R", "a rest (silence); R:h is a half rest", "R")
word("R:q", "a quarter rest", "R:q")
word("R:h", "a half rest", "R:h")
word("R:w", "a whole rest", "R:w")

# ------------------------------------------------------------------------------ dynamics
for n, d in [("ppp", "very very soft"), ("pp", "very soft"), ("p", "soft"), ("mp", "medium soft"), ("mf", "medium loud"),
             ("f", "loud"), ("ff", "very loud"), ("fff", "as loud as it gets")]:
    word(n, "volume: " + d, n)

# ------------------------------------------------------------------------------ settings inside music
word("tempo=", "change the tempo from here: tempo=140", "tempo=120")
word("T", "short for tempo=  (T140)", "T120")
word("meter=", "change the meter from here: meter=3/4", "meter=4/4")
word("M", "short for meter=  (M3/4)", "M4/4")
word("wave=", "change the voice from here: wave=sine", "wave=square")
word("volume=", "change the volume from here: volume=60", "volume=80")
word("v", "short for volume=  (v60)", "v80")
word("octave=", "set the octave from here: octave=5", "octave=4")
for _o, _d in [(2, "low"), (3, "below middle C"), (4, "middle C"), (5, "above middle C"), (6, "high")]:
    word("o%d" % _o, "octave %d (%s) from here on" % (_o, _d), "o%d" % _o)
word("o", "short for octave=  (o5)", "o4")
word("staccato=", "percent of a note that sounds: staccato=50", "staccato=90")
word("transpose=", "shift by semitones from here: transpose=2", "transpose=0")
word("length=", "the note length from here: length=e", "length=q")
word(">", "up one octave", ">")
word("<", "down one octave", "<")
word("|", "bar line (checked against the meter)", "|")
word("|:", "start of a repeat", "|:")
word(":|", "end of a repeat (twice)", ":|")
word(":|x3", "end of a repeat, three times in all", ":|x3")

# ------------------------------------------------------------------------------ values
for w, d in [("square", "buzzy, the classic beep"), ("sine", "pure and soft"), ("triangle", "mellow, hollow"),
             ("saw", "bright and edgy"), ("pulse", "thin and nasal"), ("noise", "hiss: drums and effects")]:
    val("wave", w, d)
for m, d in [("4/4", "four beats - common time"), ("3/4", "three beats - waltz"), ("2/4", "two beats - march"),
             ("6/8", "six eighths - lilting"), ("2/2", "two half-note beats"), ("5/4", "five beats"),
             ("7/8", "seven eighths"), ("12/8", "twelve eighths")]:
    val("meter", m, d)
for t, d in [("60", "largo - slow"), ("72", "adagio"), ("90", "andante - walking"), ("108", "moderato"), ("120", "allegro - lively"),
             ("144", "vivace - quick"), ("176", "presto - fast")]:
    val("tempo", t, d)
for v, d in [("100", "full"), ("80", "normal"), ("60", "medium"), ("40", "soft"), ("20", "very soft"), ("0", "silent")]:
    val("volume", v, d)
for v, d in [("2", "low"), ("3", "below middle C"), ("4", "middle C"), ("5", "above middle C"), ("6", "high")]:
    val("octave", v, d)
for v, d in [("100", "notes run into each other"), ("90", "normal"), ("70", "slightly detached"), ("50", "staccato"), ("25", "very short")]:
    val("staccato", v, d)
for v, d in [("0", "as written"), ("2", "up a tone"), ("12", "up an octave"), ("-12", "down an octave"), ("-2", "down a tone"), ("7", "up a fifth")]:
    val("transpose", v, d)
val("loop", "yes", "repeat the song forever")
val("loop", "no", "play once")
val("qav", "1", "format number")

# ------------------------------------------------------------------------------ phrases (Insert tool: ALT I)
S = "Song setup"
phrase(S, "header", "Song header", "qav: 1\ntitle: %{Title|My song}\nartist: %{Artist|}\nby: %{Composer|}\ntempo: %{Tempo (beats per minute)|120}\nmeter: %{Meter|4/4}\nwave: %{Voice (square sine triangle saw pulse noise)|square}\nvolume: 80\n\n$0")
phrase(S, "tempo", "Tempo change", "tempo=%{Beats per minute|120} $0")
phrase(S, "meter", "Meter change", "meter=%{Meter|3/4} $0")
phrase(S, "voice", "Change the voice", "wave=%{Voice (square sine triangle saw pulse noise)|sine} $0")
phrase(S, "volume", "Volume", "volume=%{Volume 0-100|80} $0")
phrase(S, "octave", "Set the octave", "o%{Octave 0-8|4} $0")
phrase(S, "transpose", "Transpose", "transpose=%{Semitones (-48 to 48)|2} $0")
phrase(S, "staccato", "Short, detached notes", "staccato=%{Percent that sounds (10-100)|50} $0")
phrase(S, "loopsong", "Loop the song", "loop: yes\n$0")
phrase(S, "crescendo", "Crescendo (getting louder)", "q p C D E F | mp G A B C5 | mf D5 E5 F5 G5 | f A5 B5 C6 D6 |\n$0")

N = "Notes and phrases"
phrase(N, "scale", "C major scale up", "o4 q C D E F | G A B C5 |\n$0")
phrase(N, "scaledown", "C major scale down", "o4 q C5 B A G | F E D C |\n$0")
phrase(N, "minor", "A minor scale", "o4 q A B > C D | E F G A |\n$0")
phrase(N, "arpeggio", "C major arpeggio", "o4 e C E G > C < G E C:q |\n$0")
phrase(N, "chromatic", "Chromatic run", "o4 e C C# D D# E F F# G | G# A A# B C5:h |\n$0")
phrase(N, "triplets", "Triplet run", "q3 C D E F G A |\n$0")
phrase(N, "trill", "Trill", "s E F E F E F E F E F E F E F E F | $0")
phrase(N, "octaves", "Octave jumps", "o3 e C > C < C > C < C > C < C > C |\n$0")
phrase(N, "fanfare", "Fanfare", "o4 e C C C C q E G | C5:w |\n$0")
phrase(N, "drum", "Noise drum hit (one beat)", "wave=noise staccato=30 q C wave=square staccato=90 $0")
phrase(N, "restbar", "Rest for a whole bar (4/4)", "R:w |\n$0")
phrase(N, "pickup", "Pickup note before bar 1", "q G | $0")
phrase(N, "bar4", "Four quarter notes", "q %{Note 1|C} %{Note 2|D} %{Note 3|E} %{Note 4|F} |\n$0")
phrase(N, "bar2", "Two half notes", "h %{Note 1|C} %{Note 2|G} |\n$0")
phrase(N, "bar1", "One whole note", "w %{Note|C} |\n$0")
phrase(N, "dotted", "Dotted quarter and eighth", "%{Note 1|E}:q. %{Note 2|D}:e %{Note 3|C}:h |\n$0")
phrase(N, "tie", "Tied notes (a long note over a bar)", "%{Note|C}:h+q+e $0")

T = "Structure"
phrase(T, "section", "New section", "[%{Section name|chorus}]\n$0")
phrase(T, "playsec", "Play a section", "play %{Section name|chorus}\n$0")
phrase(T, "playx", "Play a section several times", "play %{Section name|chorus} x%{Times|2}\n$0")
phrase(T, "repeat", "Repeat bars twice", "|: $0 :|")
phrase(T, "repeat3", "Repeat bars three times", "|: $0 :|x3")
phrase(T, "intro", "Song layout: intro, verse, chorus", "[intro]\n$0\n\n[verse]\n\n[chorus]\n\n[song]\nplay intro\nplay verse\nplay chorus\nplay verse\nplay chorus x2\n")
phrase(T, "song", "[song]: the order sections are played", "[song]\nplay %{First section|intro}\n$0")
phrase(T, "comment", "Comment", "# $0")

L = "Lyrics"
phrase(L, "lyrics", "Lyrics line (one syllable per note)", "lyrics: %{Words|La la la}\n$0")
phrase(L, "syllables", "Lyrics with joined syllables", "lyrics: Ba- by ho- ney\n$0")
phrase(L, "hold", "Hold a syllable over a note", "lyrics: Oh _ _ yes\n$0")

C = "Scenes (the picture)"
phrase(C, "scene", "Scene: your own picture", "scene %{Scene name|sunrise} %{Text colour|yellow} on %{Background colour|blue}\n  |%{Row 1|   .-~-.   }\n  |%{Row 2|  (  O  )  }\n  |%{Row 3|   '-~-'   }\nend\n$0")
phrase(C, "show", "Show a scene from here", "show:%{Scene name|sunrise} $0")
phrase(C, "sun", "Scene: sun", "scene sun yellow on blue\n  |    \\ | /\n  |   -- O --\n  |    / | \\\nend\n$0")
phrase(C, "moon", "Scene: moon and stars", "scene night white on black\n  |   *      .       *\n  |      _.._       .\n  |    .'    '.   *\n  |    '.    .'\n  |      '--'    .\nend\n$0")
phrase(C, "wave", "Scene: waves", "scene sea cyan on navy\n  |  ~~~~  ~~~~  ~~~~  ~~~~\n  |    ~~~~  ~~~~  ~~~~\n  |  ~~~~  ~~~~  ~~~~  ~~~~\nend\n$0")
phrase(C, "heart", "Scene: heart", "scene heart red on black\n  |   ##   ##\n  |  ##### #####\n  |  ###########\n  |   #########\n  |    #######\n  |      ###\n  |       #\nend\n$0")
phrase(C, "quill", "Scene: feather quill", "scene quill gold on navy\n  |          ,/\n  |        ,'/\n  |      ,' /\n  |    ,'  /_____,\n  |  .'____    ,'\n  |       /  ,'\n  |      / ,'\n  |     /,'\n  |    /'\nend\n$0")

# ------------------------------------------------------------------------------ build
def build():
    lines = []
    esc = lambda t: t.replace("\n", "\\n")
    SEP = "\t"
    for k, d, t in K:
        lines.append(SEP.join(["K", k, d, esc(t)]))
    for w, d, t in W:
        lines.append(SEP.join(["W", w, d, esc(t)]))
    for k, v, d in V:
        lines.append(SEP.join(["V", k, v, d]))
    for c, tr, ti, t in P:
        lines.append(SEP.join(["P", c, tr, ti, esc(t)]))
    for ln in lines:
        assert "\t" not in ln.replace(SEP, ""), ln
    return "\n".join(lines).encode("utf-8")


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.join(here, "..", "osimage", "system", "dict", "qav.z")
    raw = build()
    with open(out, "wb") as f:
        f.write(zlib.compress(raw, 9))
    print("wrote %s: %d keys, %d words, %d values, %d phrases (%d bytes -> %d)" % (os.path.normpath(out), len(K), len(W), len(V), len(P), len(raw), os.path.getsize(out)))
