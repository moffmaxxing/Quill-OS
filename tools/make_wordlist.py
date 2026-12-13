"""Builds osimage/system/dict/words.z from a SCOWL-derived Hunspell dictionary (.dic + .aff).

    python tools/make_wordlist.py en_US.dic en_US.aff

Output is a zlib-compressed text file with three sections:
    #COMMON  words spelled the same in UK and US English
    #NAMES   proper nouns (valid, but not offered as suggestions)
    #US      US-only spellings (color, center, analyze ...)
    #GB      UK-only spellings (colour, centre, analyse ...)
The UK spellings are derived from the US list with the rules below.  If you have a real en_GB SCOWL list,
put its words in the #GB section instead (and move the US-only ones to #US) - qspell.py reads it the same way.
"""
import re, sys, zlib, os


def parse_aff(path):
    rules = {}                       # flag -> ("SFX"/"PFX", [(strip, add, cond_regex)])
    cur = None
    for line in open(path, encoding="utf-8"):
        p = line.split()
        if len(p) >= 4 and p[0] in ("SFX", "PFX") and p[3].isdigit():
            cur = (p[0], p[1])
            rules[p[1]] = (p[0], [])
        elif len(p) >= 4 and p[0] in ("SFX", "PFX") and cur and p[1] == cur[1]:
            strip = "" if p[2] == "0" else p[2]
            add = p[3].split("/")[0]
            add = "" if add == "0" else add
            cond = p[4] if len(p) > 4 else "."
            rx = re.compile((cond + "$") if p[0] == "SFX" else ("^" + cond))
            rules[p[1]][1].append((strip, add, rx))
    return rules


def expand(word, flags, rules):
    out = {word}
    for f in flags:
        if f not in rules:
            continue
        kind, rl = rules[f]
        for strip, add, rx in rl:
            if not rx.search(word):
                continue
            if kind == "SFX":
                if strip and not word.endswith(strip):
                    continue
                out.add(word[: len(word) - len(strip)] + add)
            else:
                if strip and not word.startswith(strip):
                    continue
                out.add(add + word[len(strip):])
    return out


# ---------------------------------------------------------------- US -> UK spelling rules
OUR = "color honor favor labor neighbor humor flavor harbor behavior rumor vapor savior odor armor candor clamor endeavor fervor glamor parlor rigor splendor tumor valor vigor demeanor ardor arbor rancor succor".split()
OUR_SUF = ["", "s", "ed", "ing", "ful", "less", "able", "ably", "ite", "ites", "ist", "ists", "ize", "ized", "izing", "ous", "ously", "ful", "fully", "y", "ier", "iest", "ily", "ing", "ings", "ation", "ations", "ary", "ed"]
OUR_PRE = ["", "dis", "mis", "water", "over", "under", "multi", "tri", "bi", "re", "un", "wine", "off", "self", "tech", "co", "pre", "tech"]
RE = "center theater fiber liter caliber somber specter luster meager saber sepulcher".split()
LL = "travel cancel label model level fuel signal counsel jewel marvel quarrel channel tunnel equal total rival pedal panel shovel victual dial duel libel medal metal kennel funnel gravel grovel hospital?".replace("?", "").split()
LL_SUF = {"ed": "led", "ing": "ling", "er": "ler", "ers": "lers", "or": "lor", "ors": "lors", "ist": "list", "ists": "lists"}
PREFIXES = [("anesth", "anaesth"), ("anemi", "anaemi"), ("pediat", "paediat"), ("hemorrh", "haemorrh"), ("hemo", "haemo"),
            ("leukem", "leukaem"), ("esthet", "aesthet"), ("orthoped", "orthopaed"), ("diarrhea", "diarrhoea"),
            ("edema", "oedema"), ("estrogen", "oestrogen"), ("fetus", "foetus"), ("fetal", "foetal"), ("maneuver", "manoeuvre"),
            ("archeolog", "archaeolog"), ("paleo", "palaeo"), ("ameba", "amoeba"), ("ischem", "ischaem"), ("septicem", "septicaem")]
EXACT = {"aluminum": "aluminium", "mold": "mould", "molds": "moulds", "molded": "moulded", "molding": "moulding", "moldy": "mouldy",
         "plow": "plough", "plows": "ploughs", "plowed": "ploughed", "plowing": "ploughing",
         "skeptic": "sceptic", "skeptics": "sceptics", "skeptical": "sceptical", "skepticism": "scepticism",
         "sulfur": "sulphur", "jewelry": "jewellery", "pajamas": "pyjamas", "pajama": "pyjama", "cozy": "cosy",
         "mom": "mum", "moms": "mums", "smolder": "smoulder", "smoldering": "smouldering", "mustache": "moustache",
         "mustaches": "moustaches", "donut": "doughnut", "donuts": "doughnuts", "sizable": "sizeable", "ax": "axe", "axes": "axes",
         "artifact": "artefact", "artifacts": "artefacts", "fulfill": "fulfil", "fulfills": "fulfils", "skillful": "skilful",
         "willful": "wilful", "installment": "instalment", "installments": "instalments", "enrollment": "enrolment",
         "enrollments": "enrolments", 
         "pretense": "pretence",
         "defense": "defence", "defenses": "defences", "defenseless": "defenceless", "offense": "offence", "offenses": "offences",
         "offenseless": "offenceless", "catalog": "catalogue", "catalogs": "catalogues",
         "cataloged": "catalogued", "cataloging": "cataloguing", "analog": "analogue", "analogs": "analogues",
         "monolog": "monologue", "monologs": "monologues",
         "acknowledgment": "acknowledgement",
         
         "sulfate": "sulphate",
         "sulfide": "sulphide", "sulfuric": "sulphuric", "behavior": "behaviour", }
YZE = "analyze paralyze catalyze electrolyze hydrolyze".split()
IZE_KEEP = {"size", "prize", "seize", "maize", "capsize", "assize", "baize", "resize", "outsize", "oversize", "undersize", "downsize", "upsize", "bonsize"}


def uk(w):
    """UK spelling of a US word, or None when it is the same."""
    if w in EXACT:
        r = EXACT[w]
        return r if r != w else None
    for p, q in PREFIXES:
        if w.startswith(p):
            return q + w[len(p):]
    for st in OUR:
        base = st[:-2]                                   # colo|r
        for pre in OUR_PRE:
            if w.startswith(pre + st):
                rest = w[len(pre + st):]
                if rest in OUR_SUF or rest == "":
                    if rest in ("ite", "ites", "ize", "ized", "izing", "ation", "ations", "ist", "ists", "ary", "ous", "ously") and st not in ("color", "honor", "favor", "humor", "labor", "vapor", "rumor", "armor"):
                        pass
                    return pre + base + "our" + rest if rest not in ("ful", "fully", "ous", "ously", "ation", "ations", "ist", "ists", "ize", "ized", "izing") or st in ("color", "honor", "favor", "labor", "humor", "vapor", "rumor", "armor", "flavor", "savior", "harbor", "neighbor", "behavior", "odor", "vigor", "rigor", "valor", "tumor", "ardor", "arbor") else None
    for st in RE:
        base = st[:-2]
        for suf, rep in (("", "re"), ("s", "res"), ("ed", "red"), ("ing", "ring")):
            if w == st + suf:
                return base + rep
    for st in YZE:
        for suf in ("", "s", "d", "r", "rs"):
            if w == st + suf or (suf in ("", "s", "d", "r", "rs") and w == st[:-1] + "e" + suf and False):
                return w.replace("yze", "yse") if w.startswith(st[:-3]) else None
        for suf in ("ing", "ed"):
            pass
    for st in YZE:
        if w in (st + "d", st + "s", st + "r", st + "rs"):
            return w.replace("yz", "ys")
        if w == st[:-1] + "ing":
            return w.replace("yz", "ys")
    for st in LL:
        for suf, rep in LL_SUF.items():
            if w == st + suf:
                return st + rep
    return None


def main(dic, aff, out):
    rules = parse_aff(aff)
    words = set()
    caps, lows = set(), set()                  # words written with a capital / without one (names: Tehran, Paris ...)
    for i, line in enumerate(open(dic, encoding="utf-8")):
        if i == 0 and line.strip().isdigit():
            continue
        line = line.strip().replace("’", "'")
        if not line or line.startswith("#"):
            continue
        base, _, flags = line.partition("/")
        if flags.startswith("\t"):
            flags = ""
        flags = flags.split("\t")[0]
        if not base or any(c.isdigit() for c in base) or "!" in flags:
            continue
        for w in expand(base, flags, rules):
            (caps if w[:1].isupper() else lows).add(w.lower())
            w = w.lower()
            if not w or any(c.isdigit() for c in w) or w.startswith("-") or w.endswith("-") or "." in w:
                continue
            words.add(w)
    us_only, gb_only = set(), set()
    for w in sorted(words):
        v = uk(w)
        if v and v != w and w not in IZE_KEEP:
            us_only.add(w)
            gb_only.add(v)
    for w in sorted(words):                              # -ize is fine in the UK too (Oxford spelling); -ise is added
        for a, b in (("ization", "isation"), ("izations", "isations"), ("izing", "ising"), ("izable", "isable"),
                     ("izers", "isers"), ("izer", "iser"), ("ized", "ised"), ("izes", "ises"), ("ize", "ise")):
            if w.endswith(a) and len(w) - len(a) >= 3 and w not in IZE_KEEP and not any(w.endswith(k) for k in IZE_KEEP):
                gb_only.add(w[: len(w) - len(a)] + b)
                break
    for pre in ("", "kilo", "centi", "milli", "deci", "deca", "hecto", "nano", "micro"):
        for suf in ("", "s"):                            # metre (the unit); "meter" stays valid in both
            gb_only.add(pre + "metre" + suf)
    for w in ("grey", "greys", "greyer", "greyest", "greying", "greyed", "tyre", "tyres", "kerb", "kerbs", "cheque", "cheques",
              "programme", "programmes", "mum", "mums", "whisky", "storey", "storeys", "practise", "practised", "practising", "licence", "licences", "ageing"):
        gb_only.add(w)
    gb_only.discard("")
    gb_only -= words
    gb_only |= {v for v in gb_only}
    common = words - us_only
    gb_only |= {"grey", "greys"}
    names = (caps - lows) & common             # proper nouns: accepted as spelled, but never offered as suggestions
    common -= names
    parts = []
    for tag, grp in (("#COMMON", common), ("#NAMES", names), ("#US", us_only), ("#GB", gb_only)):
        parts.append(tag)
        parts.extend(sorted(grp))
    data = ("\n".join(parts) + "\n").encode("utf-8")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    open(out, "wb").write(zlib.compress(data, 9))
    print(len(names), "names;", len(common), "common", len(us_only), "US-only", len(gb_only), "UK-only;", len(data), "bytes ->", os.path.getsize(out))


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.join(here, "..", "osimage", "system", "dict", "words.z")
    main(sys.argv[1] if len(sys.argv) > 1 else "/usr/share/hunspell/en_US.dic",
         sys.argv[2] if len(sys.argv) > 2 else "/usr/share/hunspell/en_US.aff", out)
