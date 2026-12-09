#!/usr/bin/env python3
"""Reference Guardian rules for the Lorewright sample world.

Runs the deterministic rules from plan section M7 A on world.json and manuscript/*.md,
compares the result with key.json and writes families.ged.

This is a test oracle for the data set, written together with it. It shows that every
planted rule error is findable from the data alone and that the traps stay quiet. It does
not show that the app will find them: the app must pass the same key on its own.

Usage: python3 -I check.py [--quiet]
Standard library only.
"""
import json, math, re, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
W = json.loads((HERE / "world.json").read_text(encoding="utf-8"))
KEY = json.loads((HERE / "key.json").read_text(encoding="utf-8"))
MONTHS = W["calendar"]["months"]
DPM = W["calendar"]["daysPerMonth"]
YEAR = DPM * len(MONTHS)
E = {e["id"]: e for e in W["entities"]}

# ---------- dates ----------
def day(s):
    """'3 Sowing 584' -> absolute day number. None stays None."""
    if s is None:
        return None
    d, m, y = s.split()
    return int(y) * YEAR + MONTHS.index(m) * DPM + int(d) - 1

def age_on(born, date):
    return (day(date) - day(born)) // YEAR

def canon(e):
    return e.get("status") == "canon"

def facts(entity, attribute, at):
    """Canon facts valid on day `at` (from inclusive, until exclusive)."""
    out = []
    for f in W["facts"]:
        if f["entity"] != entity or f["attribute"] != attribute or f["status"] != "canon":
            continue
        a, b = day(f["from"]), day(f["until"])
        if (a is None or a <= at) and (b is None or at < b):
            out.append(f)
    return out

# ---------- manuscript ----------
def load_scenes():
    scenes = []
    for p in sorted((HERE / "manuscript").glob("*.md")):
        txt = p.read_text(encoding="utf-8")
        _, head, body = txt.split("---", 2)
        meta = {}
        for line in head.strip().splitlines():
            k, v = line.split(":", 1)
            meta[k.strip()] = v.strip()
        meta["present"] = [x.strip() for x in meta.get("present", "").split(",") if x.strip()]
        meta["day"] = day(meta["date"])
        meta["text"] = body
        meta["words"] = len(re.findall(r"[A-Za-z’']+", body))
        scenes.append(meta)
    scenes.sort(key=lambda s: (s["day"], s["id"]))
    return scenes

def sentences(text):
    text = re.sub(r"\s+", " ", text)
    return [s.strip() for s in re.split(r"(?<=[.!?”])\s+(?=[“A-Z])", text) if s.strip()]

def aliases(eid):
    e = E[eid]
    names = [e["name"]] + e.get("aliases", [])
    return sorted(set(names), key=len, reverse=True)

def find_entities(sentence, kinds=None):
    """Mentions in a sentence, longest alias first, no overlaps. Case sensitive. -> [(start, eid)]"""
    cands = []
    for eid, e in E.items():
        if kinds and e["kind"] not in kinds:
            continue
        for a in aliases(eid):
            for m in re.finditer(r"(?<![A-Za-z])" + re.escape(a) + r"(?![A-Za-z])", sentence):
                cands.append((m.start(), m.end(), eid))
    cands.sort(key=lambda c: (c[0], -(c[1] - c[0])))
    out, last = [], -1
    for s, t, eid in cands:
        if s >= last:
            out.append((s, eid)); last = t
    return out

UNITS = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
TENS = {"twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90}
def num(w):
    w = w.lower()
    if w.isdigit():
        return int(w)
    if w in UNITS:
        return UNITS.index(w)
    if w in TENS:
        return TENS[w]
    if "-" in w:
        a, b = w.split("-", 1)
        if a in TENS and b in UNITS:
            return TENS[a] + UNITS.index(b)
    return None
NUMW = r"(\d{1,3}|(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:-(?:one|two|three|four|five|six|seven|eight|nine))?|" + "|".join(UNITS[1:]) + r")"
AGE_PATTERNS = [
    re.compile(r"\b(?:barely|nearly|not yet|almost|just)\s+" + NUMW + r"\b", re.I),
    re.compile(r"\b" + NUMW + r"[- ]years?[- ]old\b", re.I),
    re.compile(r"\baged\s+" + NUMW + r"\b", re.I),
]

# ---------- rules ----------
issues = []
def issue(rule, scene, entity, msg, attribute=None):
    issues.append({"rule": rule, "scene": scene, "entity": entity, "attribute": attribute, "msg": msg})

def rule_alive(scenes):
    for s in scenes:
        for p in s["present"]:
            e = E[p]
            if not canon(e):
                continue
            if e.get("born") and s["day"] < day(e["born"]):
                issue("alive", s["id"], p, f"{e['name']} is on stage on {s['date']} but is born {e['born']}.")
            if e.get("died") and s["day"] >= day(e["died"]):
                issue("alive", s["id"], p, f"{e['name']} is on stage on {s['date']} but died {e['died']}.")

def rule_two_places(scenes):
    for s in scenes:
        for p in s["present"]:
            if not canon(E[p]):
                continue
            for f in facts(p, "location", s["day"]):
                if f.get("firm") and f["value"] != s["place"]:
                    issue("two-places", s["id"], p, f"{E[p]['name']} is in {E[s['place']]['name']} on {s['date']}, canon has them in {E[f['value']]['name']} ({f['source']}).")
    by_day = {}
    for s in scenes:
        for p in s["present"]:
            by_day.setdefault((p, s["day"]), set()).add((s["place"], s["id"]))
    for (p, d), places in by_day.items():
        if len({pl for pl, _ in places}) > 1 and canon(E[p]):
            for pl, sid in places:
                issue("two-places", sid, p, f"{E[p]['name']} is in several places on the same day.")

def dist(a, b):
    (x1, y1), (x2, y2) = E[a]["coords"], E[b]["coords"]
    return math.hypot(x2 - x1, y2 - y1)

def rule_travel(scenes):
    speed = W["travel"]["speeds"][W["travel"]["default"]]
    last = {}
    for s in scenes:
        for p in s["present"]:
            if not canon(E[p]):
                continue
            if p in last:
                prev = last[p]
                if prev["place"] != s["place"]:
                    miles = dist(prev["place"], s["place"])
                    need = miles / speed
                    have = s["day"] - prev["day"]
                    if need > have:
                        issue("travel", s["id"], p, f"{E[p]['name']}: {E[prev['place']]['name']} ({prev['date']}) to {E[s['place']]['name']} ({s['date']}) is {miles:.0f} miles in {have} days; needs {need:.1f} days on horseback.")
            last[p] = s

def rule_age(scenes):
    for s in scenes:
        for sent in sentences(s["text"]):
            ments = [(i, eid) for i, eid in find_entities(sent, {"person"})]
            if not ments:
                continue
            for pat in AGE_PATTERNS:
                for m in pat.finditer(sent):
                    n = num(m.group(1))
                    if n is None:
                        continue
                    before = [x for x in ments if x[0] <= m.start()]
                    eid = (before[-1] if before else ments[0])[1]
                    e = E[eid]
                    if not canon(e) or not e.get("born"):
                        continue
                    real = age_on(e["born"], s["date"])
                    if abs(real - n) > 1:
                        issue("age", s["id"], eid, f"“{m.group(0)}” but {e['name']} is {real} on {s['date']}.")

RELS = {"brother": ("sibling", "M"), "sister": ("sibling", "F"), "cousin": ("cousin", None),
        "father": ("parent", "M"), "mother": ("parent", "F"), "son": ("child", "M"), "daughter": ("child", "F")}
def relation(a, b):
    """What a is to b."""
    pa, pb = set(E[a].get("parents", [])), set(E[b].get("parents", []))
    if a in pb: return "parent"
    if b in pa: return "child"
    if pa & pb: return "sibling"
    for x in pa:
        for y in pb:
            if set(E[x].get("parents", [])) & set(E[y].get("parents", [])):
                return "cousin"
    return None

def rule_relation(scenes):
    names = {}
    for eid, e in E.items():
        if e["kind"] == "person":
            for a in aliases(eid):
                names[a] = eid
    alt = "|".join(re.escape(n) for n in sorted(names, key=len, reverse=True))
    pat = re.compile(r"(?<![A-Za-z])(" + alt + r"), (" + alt + r")[’']s (" + "|".join(RELS) + r")\b")
    for s in scenes:
        for m in pat.finditer(re.sub(r"\s+", " ", s["text"])):
            a, b, word = names[m.group(1)], names[m.group(2)], m.group(3)
            if not (canon(E[a]) and canon(E[b])):
                continue
            want, sex = RELS[word]
            got = relation(a, b)
            if got != want or (sex and E[a].get("sex") != sex):
                issue("relation", s["id"], a, f"“{m.group(0)}” but {E[a]['name']} is {E[b]['name']}'s {got or 'no relation in the tree'}.")

def rule_attribute(scenes):
    spec = W["attributes"]
    on_purpose = {(o["scene"], o["entity"], o["attribute"]) for o in W.get("onPurpose", [])}
    subjects = {(f["entity"], f["attribute"]) for f in W["facts"] if f["attribute"] in spec and f["status"] == "canon"}
    for s in scenes:
        for sent in sentences(s["text"]):
            ments = {eid for _, eid in find_entities(sent)}
            for ent, attr in subjects:
                if ent not in ments:
                    continue
                sp = spec[attr]
                if not any(re.search(r"\b" + re.escape(k) + r"\b", sent, re.I) for k in sp["keywords"]):
                    continue
                said = {v for v, words in sp["values"].items() if any(re.search(r"(?<![A-Za-z])" + re.escape(w) + r"(?![A-Za-z])", sent) for w in words)}
                if not said:
                    continue
                now = {f["value"] for f in facts(ent, attr, s["day"])}
                if now and not (said & now):
                    tag = " (marked on purpose)" if (s["id"], ent, attr) in on_purpose else ""
                    issue("attribute", s["id"], ent, f"{E[ent]['name']}, {attr}: text says {', '.join(sorted(said))}, canon on {s['date']} is {', '.join(sorted(now))}.{tag}", attr)

def rule_cause_order():
    ev = {e["id"]: e for e in W["events"]}
    for e in W["events"]:
        for c in e.get("causedBy", []):
            if day(ev[c]["date"]) > day(e["date"]):
                issue("cause-order", None, e["id"], f"“{e['name']}” ({e['date']}) is before its cause “{ev[c]['name']}” ({ev[c]['date']}).")

# ---------- GEDCOM ----------
def gedcom():
    people = [e for e in W["entities"] if e["kind"] == "person" and e["status"] != "draft"]
    ids = {e["id"]: f"@I{i+1}@" for i, e in enumerate(people)}
    fams = {}
    for e in people:
        ps = tuple(sorted(p for p in e.get("parents", []) if p in ids))
        if ps:
            fams.setdefault(ps, []).append(e["id"])
    for f in W["facts"]:
        if f["attribute"] == "spouse" and f["status"] == "canon":
            fams.setdefault(tuple(sorted((f["entity"], f["value"]))), [])
    L = ["0 HEAD", "1 SOUR LOREWRIGHT_SAMPLE", "1 GEDC", "2 VERS 5.5.1", "2 FORM LINEAGE-LINKED", "1 CHAR UTF-8",
         "1 NOTE Dates are in the Saltmarch reckoning (12 months of 30 days, era AR). Each date is written as a GEDCOM date phrase and in the _WDATE field."]
    def date(tag, v):
        if v:
            L.extend([f"1 {tag}", f"2 DATE ({v} AR)", f"2 _WDATE {v} AR"])
    fid = {k: f"@F{i+1}@" for i, k in enumerate(fams)}
    for e in people:
        given, _, surname = e["name"].rpartition(" ") if " " in e["name"] else (e["name"], "", "")
        L += [f"0 {ids[e['id']]} INDI", f"1 NAME {given} /{surname}/", f"1 SEX {e.get('sex', 'U')}"]
        date("BIRT", e.get("born")); date("DEAT", e.get("died"))
        if e["status"] == "decide":
            L.append("1 NOTE Status: to decide. " + " / ".join(f"{v['source']}" for v in e.get("versions", [])))
        for k, kids in fams.items():
            if e["id"] in kids: L.append(f"1 FAMC {fid[k]}")
            if e["id"] in k: L.append(f"1 FAMS {fid[k]}")
    for k, kids in fams.items():
        L.append(f"0 {fid[k]} FAM")
        for p in k:
            L.append(f"1 {'HUSB' if E[p].get('sex') == 'M' else 'WIFE'} {ids[p]}")
        for c in kids:
            L.append(f"1 CHIL {ids[c]}")
    L.append("0 TRLR")
    (HERE / "families.ged").write_text("\n".join(L) + "\n", encoding="utf-8")
    return len(people), len(fams)

# ---------- run ----------
def main():
    quiet = "--quiet" in sys.argv
    scenes = load_scenes()
    for e in W["entities"]:
        for ref in ("family", "seat"):
            if e.get(ref) and e[ref] not in E:
                sys.exit(f"bad reference {e['id']}.{ref} -> {e[ref]}")
        for p in e.get("parents", []):
            if p not in E: sys.exit(f"bad parent {e['id']} -> {p}")
    for s in scenes:
        for p in s["present"] + [s["place"], s["pov"]]:
            if p not in E: sys.exit(f"{s['id']}: unknown entity {p}")

    rule_alive(scenes); rule_two_places(scenes); rule_travel(scenes); rule_age(scenes)
    rule_relation(scenes); rule_attribute(scenes); rule_cause_order()

    def k(x): return (x["rule"], x["scene"], x["entity"])
    found = {k(i): i for i in issues}
    expected = {(r["rule"], r["scene"], r["entity"]): r["id"] for r in KEY["rules"]}
    purpose = {(r["rule"], r["scene"], r["entity"]): r["id"] for r in KEY["onPurpose"]}
    traps = {(r["rule"], r["scene"], r["entity"]): r["id"] for r in KEY["traps"]}

    hit = [expected[x] for x in expected if x in found]
    miss = [expected[x] for x in expected if x not in found]
    phit = [purpose[x] for x in purpose if x in found and "on purpose" in found[x]["msg"]]
    sprung = [traps[x] for x in traps if x in found]
    extra = [found[x] for x in found if x not in expected and x not in purpose]

    words = sum(s["words"] for s in scenes)
    people_n, fam_n = gedcom()
    print(f"World: {len(W['entities'])} entries, {len(W['facts'])} facts, {len(W['events'])} events; manuscript {len(scenes)} scenes, {words} words.")
    print(f"GEDCOM: families.ged, {people_n} people, {fam_n} families.")
    print(f"Rule errors found: {len(hit)}/{len(expected)}  missed: {', '.join(miss) or 'none'}")
    print(f"On purpose found and marked: {len(phit)}/{len(purpose)}")
    print(f"Traps sprung: {len(sprung)}/{len(traps)} {', '.join(sprung)}")
    print(f"Unexpected reports (false alarms): {len(extra)}")
    if not quiet:
        print()
        for i in sorted(issues, key=lambda i: (i["scene"] or "", i["rule"])):
            print(f"[{i['rule']}] {i['scene'] or 'data'}: {i['msg']}")
        for x in extra:
            print(f"UNEXPECTED [{x['rule']}] {x['scene']}: {x['msg']}")
    ok = not miss and len(phit) == len(purpose) and not sprung and not extra
    sys.exit(0 if ok else 1)

if __name__ == "__main__":
    main()
