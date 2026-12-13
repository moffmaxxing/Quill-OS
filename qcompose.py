"""Quill OS Music Composer: turns the Composer's list of notes into a .qav song (and a .qav song back into notes).

A song in the Composer is  {title, artist, by, album, about, tempo, meter, wave, volume, loop, notes}
where notes is a list of  [midi, beats, syllable]   (midi -1 = a rest, beats 1.0 = a quarter note).
"""
import re

import qav

MAX_NOTES = 4000
_BASE = [("w", 4.0), ("h", 2.0), ("q", 1.0), ("e", 0.5), ("s", 0.25), ("t", 0.125)]
_SHARP = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
_EPS = 1e-6


def len_spec(beats):
    """The shortest .qav length for a number of beats: q  e.  h3  or a tie such as  h+e ."""
    beats = float(beats)
    if beats <= 0:
        return "q"
    one = _single(beats)
    if one:
        return one
    # a tie: take the biggest single length that fits, again and again
    parts = []
    left = beats
    cand = []
    for name, b in _BASE:
        cand.append((b * 1.5, name + "."))
        cand.append((b, name))
    cand.sort(reverse=True)
    guard = 0
    while left > _EPS and guard < 8:
        guard += 1
        pick = None
        for b, nm in cand:
            if b <= left + _EPS:
                pick = (b, nm)
                break
        if pick is None:
            break
        parts.append(pick[1])
        left -= pick[0]
    return "+".join(parts) if parts else "q"


def _single(beats):
    for name, b in _BASE:
        for mod, mult in (("", 1.0), (".", 1.5), ("3", 2.0 / 3.0)):
            if abs(b * mult - beats) < _EPS:
                return name + mod
    return ""


def note_token(midi, beats):
    spec = len_spec(beats)
    if midi < 0:
        return "R:" + spec
    name = _SHARP[midi % 12]
    return "%s%d:%s" % (name, midi // 12 - 1, spec)


def _clean(s, limit=120):
    return " ".join(str(s).replace("\n", " ").replace("\r", " ").split())[:limit]


def to_text(d):
    """The .qav text for a Composer song.  Raises ValueError for a song that can not be written."""
    notes = d.get("notes") or []
    if len(notes) > MAX_NOTES:
        raise ValueError("a song can have at most %d notes" % MAX_NOTES)
    tempo = float(d.get("tempo", 120))
    ok, tempo = qav.check_setting("tempo", tempo)
    if not ok:
        raise ValueError(tempo)
    meter = str(d.get("meter", "4/4"))
    ok, mt = qav.check_setting("meter", meter)
    if not ok:
        raise ValueError(mt)
    wave = str(d.get("wave", "square"))
    ok, wave = qav.check_setting("wave", wave)
    if not ok:
        raise ValueError(wave)
    vol = int(d.get("volume", 80))
    ok, vol = qav.check_setting("volume", vol)
    if not ok:
        raise ValueError(vol)
    out = ["qav: 1", "# Made with the Quill OS Music Composer"]
    for key in ("title", "artist", "by", "album", "about"):
        val = _clean(d.get(key, ""))
        if val:
            out.append("%s: %s" % (key, val))
    if d.get("loop"):
        out.append("loop: yes")
    out.append("tempo: %s" % qav.fmt_len(tempo))
    out.append("meter: %d/%d" % mt)
    out.append("wave: %s" % wave)
    out.append("volume: %d" % vol)
    out.append("")
    bar = mt[0] * 4.0 / mt[1]
    t = 0.0
    line = []
    syls = []
    count = 0
    chunk_notes = 0

    def flush():
        nonlocal line, syls, chunk_notes
        if not line:
            return
        out.append(" ".join(line))
        if any(s for s in syls):
            out.append("lyrics: " + " ".join(s if s else "_" for s in syls))
        out.append("")
        line = []
        syls = []
        chunk_notes = 0

    for n in notes:
        midi, beats = int(n[0]), float(n[1])
        syl = _clean(n[2], 40).replace(" ", "") if len(n) > 2 else ""
        if midi >= 0 and not 12 <= midi <= 119:
            raise ValueError("a note is outside the range C0 - B8")
        line.append(note_token(midi, beats))
        if midi >= 0:
            syls.append(syl)
            chunk_notes += 1
        t += beats
        # a bar line whenever a whole bar has been filled
        k = t / bar
        if abs(k - round(k)) < 1e-4 and round(k) > 0:
            line.append("|")
            if chunk_notes >= 14 or len(line) > 40:
                flush()
        count += 1
    flush()
    while out and out[-1] == "":
        out.pop()
    return "\n".join(out) + "\n"


def from_text(text):
    """A .qav song as Composer notes.  -> dict with 'ok', 'error', the song fields, 'notes' and 'lossy' (what the Composer can not keep)."""
    text = str(text)
    pr = qav.parse(text)
    song = qav.compile_song(text, pr)
    if song.errors:
        return {"ok": False, "error": song.first_error()}
    if not song.events:
        return {"ok": False, "error": "this song has no notes"}
    tempo = song.tempo or 120.0
    notes = []
    vols = set()
    waves = set()
    for ev in song.events:
        beats = ev["ms"] * tempo / 60000.0
        syl = ""
        if ev["ll"] >= 0 and not ev["rest"]:
            syl = ev["syl"] or "_"
        midi = -1 if ev["rest"] and ev["midi"] < 0 else ev["midi"]
        if ev["rest"] and midi >= 0:
            midi = -1                     # a note too high or low to play is kept as a rest
        notes.append([midi, round(beats, 5), syl])
        if not ev["rest"]:
            vols.add(ev["v"])
            waves.add(ev["w"])
    lossy = []
    if pr.has_play or len(pr.blocks) > 1:
        lossy.append("sections and repeats are written out in full")
    if song.scenes:
        lossy.append("scenes (pictures) are dropped")
    if len(waves) > 1:
        lossy.append("only one voice (wave) is kept")
    if len(vols) > 1:
        lossy.append("loudness changes are dropped")
    if re.search(r"(^|\s)(tempo=|T\d)", text) or len(re.findall(r"(?m)^\s*tempo\s*:", text)) > 1:
        lossy.append("tempo changes are dropped")
    if re.search(r"(?m)(^|\s)(transpose=|staccato=)", text) or re.search(r"(?m)^\s*(transpose|staccato)\s*:", text):
        lossy.append("transpose / staccato settings are dropped")
    m = song.meta
    wv = next(iter(waves)) if len(waves) >= 1 else "square"
    vol = next(iter(vols)) if len(vols) >= 1 else 80
    return {"ok": True, "error": "", "title": song.title, "artist": m.get("artist", ""), "by": m.get("by", ""),
            "album": m.get("album", ""), "about": m.get("about", ""), "tempo": tempo,
            "meter": "%d/%d" % song.meter, "wave": wv, "volume": vol, "loop": bool(song.loop),
            "notes": notes[:MAX_NOTES], "lossy": lossy, "cut": len(notes) > MAX_NOTES}
