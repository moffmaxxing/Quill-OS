"""Quill OS spelling dictionary (used only by the File Editor for .txt files).

The word list lives compressed (zlib) in the read-only /system folder (osimage/system/dict/words.z), so it takes no room
on the virtual disk.  It is decompressed only the first time the File Editor is opened in a session, and kept in memory
until the system stops (it is never written back).  All the work is done here in Python; Quill code only calls it.
"""
import bisect
import os
import re
import zlib

_WORD = re.compile(r"[A-Za-zÀ-ɏ]+(?:['’][A-Za-z]+)*")
_LETTERS = "abcdefghijklmnopqrstuvwxyz'"


class Spell:
    def __init__(self, path):
        self.path = path
        self.loaded = False
        self.error = ""
        self.common = set()
        self.names = set()                 # proper nouns: valid, but never offered as suggestions
        self.region = {"us": set(), "gb": set()}
        self.lang = "gb"
        self.personal = set()
        self._sorted = {}                  # lang -> sorted list for prefix lookups
        self._cache = {}                   # (lang, word) -> bool
        self.gen = 0                       # goes up whenever the answers could change (language, personal words)

    # ---- loading (first Editor open of the session) ----
    def load(self):
        if self.loaded:
            return True
        try:
            raw = zlib.decompress(open(self.path, "rb").read()).decode("utf-8")
        except Exception as e:             # missing / damaged file: the editor just runs without spell check
            self.error = "%s: %s" % (type(e).__name__, e)
            return False
        sect, tgt = None, None
        for line in raw.split("\n"):
            if line.startswith("#"):
                sect = line[1:].strip().upper()
                tgt = {"COMMON": self.common, "NAMES": self.names, "US": self.region["us"], "GB": self.region["gb"]}.get(sect)
            elif line and tgt is not None:
                tgt.add(line)
        self.loaded = True
        return True

    def set_lang(self, lang):
        lang = "us" if str(lang).lower() in ("us", "en_us", "en-us") else "gb"
        if lang != self.lang:
            self.lang = lang
            self._cache.clear()
            self.gen += 1

    def set_personal(self, words):
        self.personal = {self._norm(w) for w in words if self._norm(w)}
        self._sorted.clear()
        self._cache.clear()
        self.gen += 1

    def add_personal(self, word):
        w = self._norm(word)
        if w:
            self.personal.add(w)
            self._sorted.clear()
            self._cache.clear()
            self.gen += 1
        return w

    @staticmethod
    def _norm(w):
        return str(w).strip().lower().replace("’", "'")

    # ---- checking ----
    def _has(self, w):
        return w in self.common or w in self.names or w in self.region[self.lang] or w in self.personal

    def valid(self, word):
        w = self._norm(word)
        if not self.loaded or not w:
            return True
        key = (self.lang, w)
        r = self._cache.get(key)
        if r is None:
            r = self._has(w)
            if not r and w.endswith("'s"):
                r = self._has(w[:-2])
            if not r and w.endswith("s'"):
                r = self._has(w[:-1])
            if not r and "'" in w and w.endswith("'"):
                r = self._has(w.rstrip("'"))
            if len(self._cache) > 50000:
                self._cache.clear()
            self._cache[key] = r
        return r

    def scan(self, line):
        """Misspelled words in one line of text: [[start, end, word], ...].  Acronyms, short words, file names,
        e-mail addresses and web addresses are left alone."""
        out = []
        if not self.loaded:
            return out
        for m in _WORD.finditer(line):
            a, b = m.span()
            w = m.group()
            if len(w) < 2 or (w.isupper() and len(w) <= 6):
                continue
            before = line[a - 1] if a > 0 else " "
            after = line[b] if b < len(line) else " "
            if before in "@/\\_#$%.-" and a > 0 and line[a - 1] != "-":
                continue
            if after in "@/\\_" or (after == "." and b + 1 < len(line) and line[b + 1].isalnum()):
                continue
            if after.isdigit() or before.isdigit():
                continue
            if not self.valid(w):
                out.append([a, b, w])
        return out

    def word_at(self, line, cx):
        """The word the cursor is in or touching: [start, end, word] (or [])."""
        for m in _WORD.finditer(line):
            if m.start() <= cx <= m.end():
                return [m.start(), m.end(), m.group()]
        return []

    def word_near(self, line, cx):
        """The word at the cursor, or else the last word before it."""
        w = self.word_at(line, cx)
        if w:
            return w
        last = []
        for m in _WORD.finditer(line):
            if m.end() <= cx:
                last = [m.start(), m.end(), m.group()]
        return last

    # ---- suggestions ----
    def _list(self):
        lst = self._sorted.get(self.lang)
        if lst is None:
            lst = sorted(self.common | self.region[self.lang] | self.personal)
            self._sorted[self.lang] = lst
        return lst

    def complete(self, prefix, limit=8):
        """Words that start with prefix (shortest first), not the prefix itself."""
        p = self._norm(prefix)
        if not self.loaded or len(p) < 1:
            return []
        lst = self._list()
        i = bisect.bisect_left(lst, p)
        found = []
        while i < len(lst) and lst[i].startswith(p):
            w = lst[i]
            if w != p and "'" not in w and (w in self.personal or True):
                found.append(w)
            i += 1
            if len(found) > 4000:
                break
        found.sort(key=lambda w: (w not in self.personal, len(w), w))
        return found[:limit]

    def _edits1(self, w):
        splits = [(w[:i], w[i:]) for i in range(len(w) + 1)]
        deletes = [a + b[1:] for a, b in splits if b]
        swaps = [a + b[1] + b[0] + b[2:] for a, b in splits if len(b) > 1]
        repl = [a + c + b[1:] for a, b in splits if b for c in _LETTERS]
        ins = [a + c + b for a, b in splits for c in _LETTERS]
        return set(deletes + swaps + repl + ins)

    @staticmethod
    def _dist(a, b, cap):
        """Damerau-style edit distance, stops early above cap."""
        if abs(len(a) - len(b)) > cap:
            return cap + 1
        prev2, prev = None, list(range(len(b) + 1))
        for i in range(1, len(a) + 1):
            cur = [i] + [0] * len(b)
            lo = min(cur[0], 9999)
            for j in range(1, len(b) + 1):
                c = 0 if a[i - 1] == b[j - 1] else 1
                v = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + c)
                if prev2 is not None and i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1]:
                    v = min(v, prev2[j - 2] + 1)
                cur[j] = v
                lo = min(lo, v)
            if lo > cap:
                return cap + 1
            prev2, prev = prev, cur
        return prev[-1]

    def suggest(self, word, limit=8):
        """Closest valid words to a misspelled word (best first)."""
        w = self._norm(word)
        if not self.loaded or not w:
            return []
        have = {}
        swaps = {w[:i] + w[i + 1] + w[i] + w[i + 2:] for i in range(len(w) - 1)}
        for c in self._edits1(w):
            if c != w and "'" not in c and self._has(c):
                have[c] = 0.5 if c in swaps else 1
        if len(have) < limit:
            lst = self._list()
            lo = bisect.bisect_left(lst, w[0])
            hi = bisect.bisect_left(lst, chr(ord(w[0]) + 1))
            for c in lst[lo:hi]:
                if c in have or "'" in c or abs(len(c) - len(w)) > 2:
                    continue
                d = self._dist(w, c, 2)
                if d <= 2:
                    have[c] = d
        ranked = sorted(have, key=lambda c: (have[c], c not in self.personal, c[0] != w[0], c[-1] != w[-1],
                                             abs(len(c) - len(w)), c))
        return ranked[:limit]


def match_case(typed, word):
    """Give a suggestion the capital letters the typed word had."""
    if typed[:1].isupper() and typed[1:].islower() or (len(typed) == 1 and typed.isupper()):
        return word[:1].upper() + word[1:]
    if len(typed) > 1 and typed.isupper():
        return word.upper()
    return word
