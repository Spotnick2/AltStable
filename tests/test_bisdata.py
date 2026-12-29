"""Tests for Tools/BisData/gen-bis.py (#16): the guide TSV to BisData.lua."""
import importlib.util
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("genbis", os.path.join(HERE, "..", "Tools", "BisData", "gen-bis.py"))
gen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)

passed = failed = 0


def check(name, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("  FAIL: %s  -- %s" % (name, detail))


def raises(fn):
    try:
        fn()
    except gen.DataError:
        return True
    return False


COLUMNS = ["class", "spec", "phase", "list", "slot", "guide_slot", "rank", "tier", "situational",
           "item_id", "item", "item_level", "source", "guide", "required_level", "same_as"]
G = "https://www.wowhead.com/forever/guide/classes/mage/frost/bis-gear"


def row(item, tier, slot="head", rank=None, situational="", spec_="frost", guide=G, cls="mage", req=60,
        lst="ranked", same=""):
    return {"class": cls, "spec": spec_, "phase": "1", "list": lst, "slot": slot, "guide_slot": "",
            "rank": rank if rank is not None else tier, "tier": tier, "situational": situational,
            "item_id": str(item), "item": "x", "item_level": "", "source": "", "guide": guide,
            "required_level": str(req), "same_as": same}


rows = [
    row(10, "Great"),
    row(11, "BiS"),
    row(10, "BiS"),            # a later, better grade for 10: its first place in the guide kept
    row(12, "BiS", rank="BiS against Undead", situational="situational"),
    row(13, "", slot="ring"),
    row(12, "Good"),           # a general grade beats the situational one
    row(14, "Great", rank="Great (when AoE involved)", situational="situational", slot="trinket"),
]
lists = gen.build(rows)
head = lists["mage/frost"]["slots"]["head"]
check("best grade first, then the guide's order", head == [(10, "BiS"), (11, "BiS"), (12, "Good")], head)
check("an ungraded item is Listed", lists["mage/frost"]["slots"]["ring"] == [(13, "Listed")])
check("a situational grade keeps its words", lists["mage/frost"]["slots"]["trinket"] == [(14, "~Great (when AoE involved)")])
check("the label from the slug", lists["mage/frost"]["label"] == "Frost")
check("the feral labels", gen.label("feral-tank") == "Feral (bear)" and gen.label("beast-mastery") == "Beast Mastery")
check("an unknown tier stops it", raises(lambda: gen.build([row(1, "Legendary")])))
order = gen.build([row(1, "Budget"), row(2, "Pre-BiS"), row(3, "Ranked BiS"), row(4, "Great"), row(5, "BiS"),
                   row(6, "Near BiS")])
check("the set grades between BiS and Great",
      [i for i, _ in order["mage/frost"]["slots"]["head"]] == [5, 3, 6, 2, 1, 4], order["mage/frost"]["slots"]["head"])
check("an unknown slot stops it", raises(lambda: gen.build([row(1, "BiS", slot="tabard")])))

# From which level (#673): a pre-raid set's median required level, of its items
# that have one. A BiS set has none: it counts from 60 (Codex on #676).
lv = gen.build([row(1, "BiS", req=55), row(2, "BiS", req=56, slot="neck")])
check("a BiS set has no level of its own", "from" not in lv["mage/frost"], lv["mage/frost"].keys())
check("  no requirement left out, none at all is the cap",
      gen.from_level({1: 0, 2: 56, 3: 58}) == 56 and gen.from_level({}) == 60 and gen.from_level({1: 0}) == 60)
check("  an even count takes the lower middle", gen.from_level({1: 55, 2: 57}) == 55)
check("a TSV without required levels stops it",
      raises(lambda: gen.build([{k: v for k, v in row(1, "BiS").items() if k != "required_level"}])))
check("a bad required level stops it", raises(lambda: gen.build([row(1, "BiS", req="x")])))

# The pre-raid set (#674): the set table's Pre-BiS rows, not a ranking's.
pre = gen.build([row(1, "BiS", lst="overview"), row(2, "Pre-BiS", lst="overview", req=55),
                 row(3, "Pre-BiS", lst="overview", slot="ring", req=57),
                 row(4, "Pre-BiS", lst="overview", slot="ring", req=58),
                 row(5, "Pre-BiS", lst="ranked", slot="neck", req=40),
                 row(2, "Pre-BiS", lst="overview", req=55)])
pr = pre["mage/frost"]["preraid"]
check("the pre-raid set by slot, in the guide's order, once each",
      pr and pr["slots"] == {"head": [2], "ring": [3, 4]}, pr)
check("  its own level", pr["from"] == 57, pr)
check("  a ranking's Pre-BiS isn't the set", "neck" not in pr["slots"])
# Faction counterparts (Codex on #676): same_as, both ways, with SIDES.
pairs = gen.alike([row(12543, "Pre-BiS", same="12545"), row(1, "BiS")])
check("a counterpart both ways", pairs == {12543: 12545, 12545: 12543}, pairs)
check("an item with two counterparts stops it",
      raises(lambda: gen.alike([row(12543, "BiS", same="12545"), row(12543, "BiS", same="7888")])))
check("a pair with one side unknown stops it", raises(lambda: gen.alike([row(12543, "BiS", same="999")])))
check("a pair on one side stops it", raises(lambda: gen.alike([row(12543, "BiS", same="7673")])))
check("a pair neither side knows is fine", gen.alike([row(998, "BiS", same="999")]) == {998: 999, 999: 998})
atext = gen.render(lists, "t.tsv", (52, 34, "1.60.1.71427"), {12543: 12545, 12545: 12543, 998: 999, 999: 998})
check("rendered: the pairs and the sides it knows",
      "    alike = { [998] = 999, [999] = 998, [12543] = 12545, [12545] = 12543 }," in atext
      and '    side = { [12543] = "Alliance", [12545] = "Horde" },' in atext, atext[:900])
check("every SIDES item has an opposite partner in it",
      all(any(SIDES_b != s_ for b, SIDES_b in gen.SIDES.items() if b != a) for a, s_ in gen.SIDES.items()))

check("no set table: no pre-raid set", gen.build([row(1, "BiS"), row(2, "Pre-BiS")])["mage/frost"]["preraid"] is None)
ptext = gen.render(pre, "t.tsv", (52, 34, "1.60.1.71427"))
check("rendered: the set and its level", not any(l.startswith("            from = ") for l in ptext.splitlines())
      and "            preraid = {" in ptext
      and "                from = 57," in ptext and "                ring = { 3, 4 }," in ptext, ptext)
check("a bad item id stops it", raises(lambda: gen.build([row("x1", "BiS")])))
check("one list from two guides stops it", raises(lambda: gen.build([row(1, "BiS"), row(2, "BiS", guide=G + "-2")])))

text = gen.render(lists, "forever-bis-test.tsv", (52, 34, "1.60.1.71427"))
check("the header says generated", text.startswith("-- BisData.lua: GENERATED by Tools/BisData/gen-bis.py"))
check("the Thick Hide record", "feral = { spec = 1484, nodes = 52, thickHide = 34 }," in text, text[:600])
check("a new build with the same talent tree changes nothing",
      gen.render(lists, "forever-bis-test.tsv", (52, 34, "1.60.1.99999")) == text)
check("  a moved node does",
      gen.render(lists, "forever-bis-test.tsv", (52, 35, "1.60.1.71427")) != text)
check("a slot as item, grade pairs", 'head = { 10, "BiS", 11, "BiS", 12, "Good" },' in text)
check("slots in the sheet's order", text.index("head =") < text.index("ring =") < text.index("trinket ="))
check("quotes escaped", gen.lua_string('a"b\\c') == '"a\\"b\\\\c"')

# Thick Hide's position from the client's TraitNode table.
db = tempfile.mkdtemp()
with open(os.path.join(db, "forever-traitnode-1.60.1.99999.csv"), "w", encoding="utf-8", newline="") as f:
    f.write("ID,TraitTreeID,PosX,PosY,Type,Flags,TraitSubTreeID\n")
    for nid in (104950, 104942, 104900, 104943):
        f.write("%d,1089,0,0,0,0,0\n" % nid)
    f.write("104941,1114,0,0,0,0,0\n")
count, position, build = gen.thick_hide(db)
check("the druid tree's nodes only", count == 4, count)
check("  Thick Hide's place by ascending node ID", position == 2, position)
check("  at the build of the newest table", build == "1.60.1.99999", build)
with open(os.path.join(db, "forever-traitnode-1.60.1.99999.csv"), "w", encoding="utf-8", newline="") as f:
    f.write("ID,TraitTreeID,PosX,PosY,Type,Flags,TraitSubTreeID\n104900,1089,0,0,0,0,0\n")
check("Thick Hide gone from the tree stops it", raises(lambda: gen.thick_hide(db)))

# main: writes, then --check passes; a change makes --check fail.
tmp = tempfile.mkdtemp()
tsv = os.path.join(tmp, "forever-bis-test.tsv")
with open(tsv, "w", encoding="utf-8", newline="") as f:
    f.write("\t".join(COLUMNS) + "\n")
    for r in rows:
        f.write("\t".join(r[c] for c in COLUMNS) + "\n")
with open(os.path.join(db, "forever-traitnode-1.60.1.99999.csv"), "w", encoding="utf-8", newline="") as f:
    f.write("ID,TraitTreeID,PosX,PosY,Type,Flags,TraitSubTreeID\n104942,1089,0,0,0,0,0\n")
out = os.path.join(tmp, "BisData.lua")
devnull = open(os.devnull, "w")
saved, sys.stdout = sys.stdout, devnull
try:
    rc_write = gen.main(["--tsv", tsv, "--client-db", db, "--out", out])
    rc_check = gen.main(["--tsv", tsv, "--client-db", db, "--out", out, "--check"])
    with open(tsv, "a", encoding="utf-8", newline="") as f:
        f.write("\t".join(row(99, "BiS")[c] for c in COLUMNS) + "\n")
    rc_stale = gen.main(["--tsv", tsv, "--client-db", db, "--out", out, "--check"])
    rc_bad = gen.main(["--tsv", os.path.join(tmp, "missing-*.tsv"), "--client-db", db, "--out", out])
finally:
    sys.stdout = saved
check("main writes", rc_write == 0 and os.path.exists(out), rc_write)
check("--check passes on its own output", rc_check == 0, rc_check)
with open(out, encoding="utf-8") as f:
    wrote_nothing = "99," not in f.read()   # before the regeneration below
saved, sys.stdout = sys.stdout, devnull
try:
    gen.main(["--tsv", tsv, "--client-db", db, "--out", out])   # the TSV as it is now
finally:
    sys.stdout = saved
with open(out, encoding="utf-8", newline="") as f:
    lf = f.read()
with open(out, "w", encoding="utf-8", newline="") as f:
    f.write(lf.replace("\n", "\r\n"))
saved, sys.stdout = sys.stdout, devnull
try:
    rc_crlf = gen.main(["--tsv", tsv, "--client-db", db, "--out", out, "--check"])
finally:
    sys.stdout = saved
check("  and on a CRLF checkout of it", rc_crlf == 0, rc_crlf)
check("--check fails when the TSV changed", rc_stale == 1, rc_stale)
check("--check wrote nothing", wrote_nothing)
check("a missing TSV is an error, not a crash", rc_bad == 2, rc_bad)

# The committed file is the generator's output for the newest reference TSV.
ref = gen.BIS_DIR
if os.path.isdir(ref) and os.path.isdir(gen.CLIENT_DB):
    saved, sys.stdout = sys.stdout, devnull
    try:
        rc = gen.main(["--check"])
    finally:
        sys.stdout = saved
    check("BisData.lua is up to date with the reference TSV", rc == 0, rc)

print("test_bisdata: %d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
