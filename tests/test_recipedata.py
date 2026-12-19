#!/usr/bin/env python
"""Tests for the recipe data generator (Tools/RecipeData/gen-recipes.py, #14).

Plain stdlib, same shape as test_cutouts.py. The generator's network half is
never run here; these feed it trimmed copies of what Wowhead's pages actually
contain (measured 2026-09-29) and check the decisions: what is a recipe, what
makes a page untrustworthy, and that the output is stable.
"""

import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))

import importlib.util

spec = importlib.util.spec_from_file_location(
    "gen_recipes", os.path.join(HERE, "..", "Tools", "RecipeData", "gen-recipes.py"))
gen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)

passed = failed = 0


def check(label, cond, detail=""):
    global passed, failed
    if cond:
        passed += 1
    else:
        failed += 1
        print("  FAIL: %s  -- %s" % (label, detail))


def raises(fn):
    try:
        fn()
    except gen.DataError:
        return True
    return False


# ---------------------------------------------------------------------------
# Parsing the embedded JavaScript
# ---------------------------------------------------------------------------

# Trimmed from /forever/spells/professions/alchemy: quoted keys, then a few bare
# ones at the end of the record (quality:-1, popularity:80), exactly as served.
ALCHEMY_PAGE = r'''<script>
var listviewspells = [{"cat":11,"displayName":"Alchemy","id":2259,"learnedat":9999,"level":0,"name":"Alchemy","nskillup":1,"rank":"Apprentice","schools":1,"skill":[171],"source":[6],"trainingcost":10,"envChange":{"status":"unchanged","labels":[],"lines":[]},quality:-1,popularity:80},{"cat":11,"colors":[1,55,75,95],"creates":[2454,1,1],"displayName":"Elixir of Minor Strength","id":2329,"learnedat":1,"level":0,"name":"Elixir of Minor Strength","nskillup":1,"quality":1,"reagents":[[2449,1],[765,1],[3371,1]],"schools":1,"skill":[171],"source":[6],"trainingcost":50,"envChange":{"status":"updated","labels":["renamed","reworded"],"lines":["Renamed from Elixir of Lion's Strength","Same numbers, rew: {x} ]"]},popularity:12},{"cat":11,"colors":[140,165,185,205],"creates":[3390,1,1],"displayName":"Elixir of Lesser Agility","id":2333,"learnedat":140,"level":0,"name":"Elixir of Lesser Agility","nskillup":1,"quality":1,"reagents":[[3355,1]],"schools":1,"skill":[171],"source":[2,16],"envChange":{"status":"unchanged","labels":[],"lines":[]},popularity:76}];
new Listview({template: 'spell', id: 'spells', data: listviewspells});
</script>'''

recs = gen.parse_listview_var(ALCHEMY_PAGE, "listviewspells")
check("three records parsed", len(recs) == 3, str(len(recs)))
check("bare keys quoted (quality)", recs[0].get("quality") == -1, repr(recs[0].get("quality")))
check("a colon, braces and ] inside a string survive untouched",
      recs[1]["envChange"]["lines"][1] == "Same numbers, rew: {x} ]", repr(recs[1]["envChange"]["lines"]))
check("nested arrays (reagents)", recs[1]["reagents"] == [[2449, 1], [765, 1], [3371, 1]])

check("a key-looking word inside a string is not quoted",
      gen.js_to_json('{"name":"a,b:c",k:1}') == '{"name":"a,b:c","k":1}',
      gen.js_to_json('{"name":"a,b:c",k:1}'))
check("whitespace before a bare key", gen.js_to_json('{ a: 1, b :2}') == '{ "a": 1, "b" :2}',
      gen.js_to_json('{ a: 1, b :2}'))
check("a JS expression as a value is rejected, not guessed",
      raises(lambda: gen.parse_listview_var("var listviewspells = [{a: WH.TERMS.x}];", "listviewspells")))
check("single-quoted strings are refused", raises(lambda: gen.js_to_json("{a:'x'}")))
check("a page without the listview is an error", raises(lambda: gen.parse_listview_var("<html></html>", "listviewspells")))
check("an unbalanced array is an error", raises(lambda: gen.extract_array("x = [1, [2, 3]", 0)))

# ---------------------------------------------------------------------------
# Records -> recipes
# ---------------------------------------------------------------------------

check("the Apprentice rank spell (learnedat 9999) is dropped", gen.recipe_from_record(recs[0]) is None)

# A specialisation spell, as served on the Leatherworking page: 9999, no `rank`.
dragonscale = {"cat": 11, "id": 10656, "learnedat": 9999, "name": "Dragonscale Leatherworking",
               "skill": [165], "specialization": 10656, "quality": -1}
check("a specialisation spell (9999, no rank) is dropped", gen.recipe_from_record(dragonscale) is None)
find_herbs = {"id": 2383, "learnedat": 9999, "name": "Find Herbs", "skill": [182]}
check("a profession ability (Find Herbs) is dropped", gen.recipe_from_record(find_herbs) is None)

# ...but 9999 is Wowhead's "unknown", not "rank" (Codex review of #130): 28 new
# Forever recipes carry it WITH reagents. As served on the Leatherworking page:
adaptive = {"cat": 11, "id": 1252982, "learnedat": 9999, "name": "Beastculler's Adaptive Vest",
            "reagents": [[251651, 6], [8170, 32], [7082, 2]], "skill": [165]}
a = gen.recipe_from_record(adaptive)
check("a 9999 recipe with reagents is kept", a is not None, repr(a))
check("...with its requirement left unknown, not 9999 and not 0", a is not None and "learn" not in a, repr(a))

# The higher ranks, as served on the Alchemy page (review of #130: only 9999 was
# filtered, and 30 of these shipped as trainer recipes).
for rank, learn, sid in (("Journeyman", 50, 3101), ("Expert", 125, 3464), ("Artisan", 200, 11611)):
    rec = {"id": sid, "name": "Alchemy", "learnedat": learn, "rank": rank, "skill": [171], "source": [6]}
    check("the %s rank spell (learnedat %d) is dropped" % (rank, learn), gen.recipe_from_record(rec) is None)
# ...while Forever's Camping recipes carry a `rank` too, and are recipes.
mana_well = {"id": 1230564, "name": "Mana Well", "learnedat": 20, "rank": "Tier 1", "skill": [171],
             "colors": [0, 20, 22, 25], "creates": [279990, 1, 1], "source": [6]}
check("a Camping recipe with rank \"Tier 1\" is kept", gen.recipe_from_record(mana_well) is not None)
tier_enchant = {"id": 7, "learnedat": 40, "rank": "Tier 2", "skill": [333], "colors": [40, 50, 60, 70]}
check("a ranked recipe that makes nothing but has colours is kept", gen.recipe_from_record(tier_enchant) is not None)
r = gen.recipe_from_record(recs[2])
check("a recipe keeps skill, learn, colors, makes, src, and Wowhead's reagents",
      r == {"skill": [171], "learn": 140, "colors": [140, 165, 185, 205], "makes": 3390, "src": [2, 16],
            "reagents": [[3355, 1]]}, repr(r))
r2 = gen.recipe_from_record(recs[1])
check("Wowhead's reagents keep the order served", r2["reagents"] == [[2449, 1], [765, 1], [3371, 1]], repr(r2))

enchant = {"id": 13648, "skill": [333], "learnedat": 170, "colors": [170, 190, 210, 230], "source": [5]}
e = gen.recipe_from_record(enchant)
check("an itemless enchant has no `makes` and is still a recipe", e is not None and "makes" not in e, repr(e))
smelt = {"id": 3308, "skill": [186], "learnedat": 155, "creates": [3577, 1, 1], "source": [6]}
check("smelting is a recipe that makes a bar", gen.recipe_from_record(smelt)["makes"] == 3577)
nosrc = {"id": 1, "skill": [165], "learnedat": 10, "reagents": [[2318, 1]]}
check("an unknown source is left out, not invented", "src" not in gen.recipe_from_record(nosrc))
check("a record with no skill line is an error",
      raises(lambda: gen.recipe_from_record({"id": 5, "learnedat": 1, "reagents": [[2318, 1]]})))

# ---------------------------------------------------------------------------
# Recipe items -> recipes, by name within a profession
# ---------------------------------------------------------------------------

check("the item prefix goes", gen.match_name("Recipe: Elixir of Lesser Agility") == "elixir of lesser agility")
check("every profession's prefix goes",
      all(gen.match_name(p + ": Thing") == "thing"
          for p in ("Pattern", "Plans", "Schematic", "Formula", "Manual", "Design", "Blueprint")))
check("punctuation does not count: a transmute's colon",
      gen.match_name("Recipe: Transmute Iron to Gold") == gen.match_name("Transmute: Iron to Gold"))
check("nor a hyphen or doubled spaces",
      gen.match_name("Formula: Enchant Bracer - Deflection") == gen.match_name("Enchant Bracer -  Deflection"))
check("nor an apostrophe",
      gen.match_name("Recipe: Elixir of Ogre's Strength") == gen.match_name("Elixir of Ogres Strength")
      and "'" not in gen.match_name("Pattern: Enchanter's Cowl"))

rec = {
    2335: {"skill": [171], "learn": 60},
    3230: {"skill": [171], "learn": 1},
    11479: {"skill": [171], "learn": 225},
    500: {"skill": [171], "learn": 100},      # two Alchemy recipes of one name ...
    501: {"skill": [171], "learn": 200},
    9000: {"skill": [197], "learn": 1},       # ... and a Tailoring one that shares a name with an Alchemy item
}
names = {2335: "Swiftness Potion", 3230: "Elixir of Minor Agility", 11479: "Transmute: Iron to Gold",
         500: "Twin", 501: "Twin", 9000: "Elixir of Giants"}
items = [
    {"id": 2555, "classs": 9, "subclass": 6, "name": "Recipe: Swiftness Potion", "skill": 55},
    {"id": 2553, "classs": 9, "subclass": 6, "name": "Recipe: Elixir of Minor Agility", "skill": 1},
    {"id": 9303, "classs": 9, "subclass": 6, "name": "Recipe: Transmute Iron to Gold", "skill": 225},
    {"id": 7000, "classs": 9, "subclass": 6, "name": "Recipe: Twin", "skill": 100},
    {"id": 9224, "classs": 9, "subclass": 6, "name": "Recipe: Elixir of Giants", "skill": 245},
    {"id": 4444, "classs": 0, "subclass": 6, "name": "Swiftness Potion"},
]
linked, unmatched, ambiguous = gen.link_items(rec, names, items, 171)
check("an item links to the one recipe it names", rec[2335].get("items") == [2555], repr(rec[2335]))
check("a transmute links across the colon", rec[11479].get("items") == [9303], repr(rec[11479]))
check("an item naming two recipes links to neither", "items" not in rec[500] and "items" not in rec[501])
check("a recipe of another profession is never linked", "items" not in rec[9000])
check("a non-recipe item is ignored", all(4444 not in r.get("items", []) for r in rec.values()))
check("the counts add up", (linked, unmatched, ambiguous) == (3, 1, 1), repr((linked, unmatched, ambiguous)))

# Another profession's item on this listing does not link to a same-named recipe here.
rec2 = {3230: {"skill": [171], "learn": 1}}
stray = [{"id": 8888, "classs": 9, "subclass": 2, "name": "Recipe: Elixir of Minor Agility"}]
gen.link_items(rec2, {3230: "Elixir of Minor Agility"}, stray, 171, subclass=6)
check("an item of another profession's subclass is never linked", "items" not in rec2[3230], repr(rec2))

# Overrides: applied first, and an override that points at nothing is an error.
rec3 = {3188: {"skill": [171], "learn": 175}}
ogre = [{"id": 6211, "classs": 9, "subclass": 6, "name": "Recipe: Elixir of Ogre's Strength"}]
gen.link_items(rec3, {3188: "Elixir of Ogre Strength"}, ogre, 171, subclass=6, overrides={6211: 3188})
check("an override links a recipe whose name differs", rec3[3188].get("items") == [6211], repr(rec3))
check("an override to a recipe that is not there is an error",
      raises(lambda: gen.link_items({}, {}, ogre, 171, subclass=6, overrides={6211: 3188})))
check("every shipped override names a different item",
      len(set(gen.ITEM_OVERRIDES)) == len(gen.ITEM_OVERRIDES))

# The client's item -> spell decides first (Codex review of #634). Pattern: Guardian
# Belt names Forever's 3775 and Season of Discovery's 439112 alike; the client says 3775.
grec = {3775: {"skill": [165], "learn": 165}, 439112: {"skill": [165], "learn": 170}}
gnames = {3775: "Guardian Belt", 439112: "Guardian Belt"}
gitems = [{"id": 4298, "classs": 9, "subclass": 1, "name": "Pattern: Guardian Belt"}]
counts = gen.link_items(grec, gnames, gitems, 165, subclass=1, teaches={4298: 3775})
check("the client's link settles a name two recipes share",
      grec[3775].get("items") == [4298] and "items" not in grec[439112], repr(grec))
check("  and counts as linked", counts == (1, 0, 0), repr(counts))
check("  without it the name stays ambiguous",
      gen.link_items({k: dict(v) for k, v in grec.items()}, gnames, gitems, 165, subclass=1) == (0, 0, 1))
# The two Spiritcaller patterns: their names point the other way round.
srec2 = {1292972: {"skill": [165], "learn": 300}, 1299917: {"skill": [165], "learn": 300}}
snames = {1292972: "Spiritcaller Treads", 1299917: "Spiritcaller Boots"}
sitems = [{"id": 274003, "classs": 9, "subclass": 1, "name": "Pattern: Spiritcaller Boots"},
          {"id": 276545, "classs": 9, "subclass": 1, "name": "Pattern: Spiritcaller Treads"}]
gen.link_items(srec2, snames, sitems, 165, subclass=1, teaches={274003: 1292972, 276545: 1299917})
check("the client's link wins over the name",
      srec2[1292972].get("items") == [274003] and srec2[1299917].get("items") == [276545], repr(srec2))
# The client names a spell that isn't a recipe of this profession: no link, the name aside.
nrec = {3230: {"skill": [171], "learn": 1}, 7000: {"skill": [197], "learn": 1}}
nitems = [{"id": 2553, "classs": 9, "subclass": 6, "name": "Recipe: Elixir of Minor Agility"}]
counts = gen.link_items(nrec, {3230: "Elixir of Minor Agility"}, nitems, 171, subclass=6, teaches={2553: 7000})
check("a client link to another profession's spell links nothing, whatever the name",
      "items" not in nrec[3230] and "items" not in nrec[7000] and counts == (0, 1, 0), repr((nrec, counts)))
counts = gen.link_items(nrec, {3230: "Elixir of Minor Agility"}, nitems, 171, subclass=6, teaches={2553: 99999})
check("  nor does one to a spell that isn't a recipe", "items" not in nrec[3230] and counts == (0, 1, 0))
# An item the client has no row for is still matched by name.
frec2 = {3230: {"skill": [171], "learn": 1}}
gen.link_items(frec2, {3230: "Elixir of Minor Agility"}, nitems, 171, subclass=6, teaches={4298: 3775})
check("an item the client doesn't link falls back to its name", frec2[3230].get("items") == [2553], repr(frec2))
# Overrides must agree with the client.
check("an override the client contradicts is an error",
      raises(lambda: gen.link_items({3188: {"skill": [171], "learn": 1}, 3189: {"skill": [171], "learn": 1}},
                                    {}, ogre, 171, subclass=6, overrides={6211: 3188}, teaches={6211: 3189})))
arec = {3188: {"skill": [171], "learn": 175}}
gen.link_items(arec, {}, ogre, 171, subclass=6, overrides={6211: 3188}, teaches={6211: 3188})
check("  one it agrees with links", arec[3188].get("items") == [6211], repr(arec))

# The client's table: the learn effect (TriggerType 6), not the use spell every recipe item has.
IE = [{"ID": "97532", "TriggerType": "0", "SpellID": "402265"}, {"ID": "222394", "TriggerType": "6", "SpellID": "3775"},
      {"ID": "1", "TriggerType": "6", "SpellID": "10"}, {"ID": "2", "TriggerType": "6", "SpellID": "11"},
      {"ID": "3", "TriggerType": "6", "SpellID": "0"}]
IX = [{"ItemEffectID": "97532", "ItemID": "4298"}, {"ItemEffectID": "222394", "ItemID": "4298"},
      {"ItemEffectID": "1", "ItemID": "50"}, {"ItemEffectID": "2", "ItemID": "50"},
      {"ItemEffectID": "3", "ItemID": "51"}, {"ItemEffectID": "97532", "ItemID": "52"}]
taught = gen.item_teaches(IE, IX)
check("an item teaches the spell of its learn effect", taught.get(4298) == 3775, repr(taught))
check("  an item with two learn spells is left to its name", 50 not in taught, repr(taught))
check("  a learn effect with no spell, or a use effect alone, teaches nothing",
      51 not in taught and 52 not in taught, repr(taught))
check("no learn effect at all is an error, not a run on names alone",
      raises(lambda: gen.item_teaches(IE[:1], IX[:1])))

# ---------------------------------------------------------------------------
# Merchant's Favor (#270): the currency page's items, priced onto their recipes
# ---------------------------------------------------------------------------

# Trimmed from the ingested /forever/currency=3402 page, rows as wowhead.py list gives them.
check("a Favor price is read from Wowhead's cost",
      gen.favor_cost({"cost": [[0, [[3402, 180]], []]]}) == 180)
check("  another currency is not a Favor price",
      gen.favor_cost({"cost": [[0, [[1792, 50]], []]]}) is None)
check("  nor is gold alone, or no cost at all",
      gen.favor_cost({"cost": [[5000, [], []]]}) is None and gen.favor_cost({}) is None)
check("  a cost in Favor beside another currency still counts",
      gen.favor_cost({"cost": [[0, [[1792, 5], [3402, 30]], []]]}) == 30)

frec = {
    2335: {"skill": [171], "learn": 60},
    3230: {"skill": [171], "learn": 1},
    500: {"skill": [171], "learn": 100},
    501: {"skill": [171], "learn": 200},
    700: {"skill": [197], "learn": 1},
}
fnames = {2335: "Swiftness Potion", 3230: "Elixir of Minor Agility", 500: "Twin", 501: "Twin",
          700: "Bolt of Cloth"}
frows = [
    {"id": 2556, "classs": 9, "subclass": 6, "name": "Recipe: Swiftness Potion", "cost": [[0, [[3402, 45]], []]]},
    {"id": 2555, "classs": 9, "subclass": 6, "name": "Recipe: Swiftness Potion", "cost": [[0, [[3402, 90]], []]]},
    {"id": 7000, "classs": 9, "subclass": 6, "name": "Recipe: Twin", "cost": [[0, [[3402, 15]], []]]},
    {"id": 7100, "classs": 9, "subclass": 2, "name": "Pattern: Bolt of Cloth", "cost": [[0, [[3402, 30]], []]]},
    {"id": 7200, "classs": 9, "subclass": 6, "name": "Recipe: Elixir of Minor Agility", "cost": [[5000, [], []]]},
    {"id": 262766, "classs": 15, "subclass": 5, "name": "Reins of the Pack Kodo", "cost": [[0, [[3402, 6000]], []]]},
]
priced, unlinked = gen.apply_favor(frec, fnames, frows)
check("a recipe sold for Favor gets its price, and its item is linked",
      frec[2335].get("favor") == 45 and frec[2335].get("items") == [2555, 2556], repr(frec[2335]))
check("  two items teaching one recipe: the lower price", frec[2335].get("favor") == 45)
check("  each profession's items link to that profession's recipes only",
      frec[700].get("favor") == 30 and frec[700].get("items") == [7100], repr(frec[700]))
check("an item naming two recipes prices neither (and is reported)",
      "favor" not in frec[500] and "favor" not in frec[501] and 7000 in unlinked, repr(unlinked))
check("an item bought with gold gives no Favor price", "favor" not in frec[3230], repr(frec[3230]))
check("a non-recipe item (a mount) is neither priced nor reported", 262766 not in unlinked)
check("the counts add up", (priced, unlinked) == (3, [7000]), repr((priced, unlinked)))

# The override list reaches the currency page too (an item newer than the listings).
orec = {1250791: {"skill": [171], "learn": 125}, 439960: {"skill": [171], "learn": 210}}
orows = [{"id": 250378, "classs": 9, "subclass": 6, "name": "Recipe: Lesser Arcane Elixir",
          "cost": [[0, [[3402, 45]], []]]}]
gen.apply_favor(orec, {1250791: "Lesser Arcane Elixir", 439960: "Lesser Arcane Elixir"}, orows)
check("an override settles a name two recipes share",
      orec[1250791].get("favor") == 45 and "favor" not in orec[439960], repr(orec))
crec = {1250791: {"skill": [171], "learn": 125}, 439960: {"skill": [171], "learn": 210}}
crows = [{"id": 250999, "classs": 9, "subclass": 6, "name": "Recipe: Lesser Arcane Elixir",
          "cost": [[0, [[3402, 45]], []]]}]
gen.apply_favor(crec, {1250791: "Lesser Arcane Elixir", 439960: "Lesser Arcane Elixir"}, crows,
                {250999: 1250791})
check("  and so does the client's link, on the currency page too",
      crec[1250791].get("favor") == 45 and "favor" not in crec[439960], repr(crec))

# Reading the page from the shared tool's store.
class Done(object):
    def __init__(self, out, code=0, err=""):
        self.stdout, self.returncode, self.stderr = out, code, err
called = []
def fake_run(rows=None, error=None, raw=None):
    def run(argv, **kw):
        called.append(argv)
        if raw is not None:
            return Done(raw, 1, "boom")
        res = {"url": gen.FAVOR_URL, "listview": "items", "outcome": "cached" if rows else "missing"}
        if rows is not None:
            res["rows"] = rows
        if error:
            res["error"] = error
        return Done(json.dumps({"ok": bool(rows), "results": [res]}))
    return run
import json
got = gen.favor_rows("tool.py", fake_run(rows=frows))
check("the page's rows come from wowhead.py list", got == frows)
check("  asked for the currency page's items, all of them",
      gen.FAVOR_URL in called[-1] and "items" in called[-1] and "--limit" in called[-1], repr(called[-1]))
check("a page never ingested fails the run (a rerun must not drop every price)",
      raises(lambda: gen.favor_rows("tool.py", fake_run(error="no ingested listview"))))
check("  and so does a tool that gives no JSON",
      raises(lambda: gen.favor_rows("tool.py", fake_run(raw="Traceback ..."))))

ftext = gen.render_lua({2335: {"skill": [171], "learn": 60, "items": [2555], "favor": 45}}, "x")
check("the price is written after the items", "[2335]={skill={171},learn=60,items={2555},favor=45}," in ftext, ftext)
check("  and the header says what it is", "favor = its price in Merchant's Favor" in ftext)
check("the reference names the price", gen._sources({"src": [5], "favor": 90}) == "vendor, 90 Merchant's Favor",
      gen._sources({"src": [5], "favor": 90}))

good = [{"id": i, "classs": 9, "subclass": 6} for i in range(40)]
check("a listing of the profession's recipe items passes",
      not raises(lambda: gen.check_item_page(good, 6, "p")))
check("an empty listing is refused", raises(lambda: gen.check_item_page([], 6, "p")))
check("another profession's listing is refused",
      raises(lambda: gen.check_item_page([{"id": i, "classs": 9, "subclass": 2} for i in range(40)], 6, "p")))
check("a tiny listing that is half another profession's is refused (2 of 3)",
      raises(lambda: gen.check_item_page([{"id": 1, "classs": 9, "subclass": 9},
                                          {"id": 2, "classs": 9, "subclass": 2},
                                          {"id": 3, "classs": 9, "subclass": 2}], 9, "p")))
check("a listing that is not recipe items is refused",
      raises(lambda: gen.check_item_page([{"id": i, "classs": 4, "subclass": 6} for i in range(40)], 6, "p")))

linked_text = gen.render_lua({2335: {"skill": [171], "learn": 60, "items": [2555]}}, "x")
check("linked items are written", "[2335]={skill={171},learn=60,items={2555}}," in linked_text, linked_text)
reagent_text = gen.render_lua({2329: {"skill": [171], "learn": 1, "reagents": [[2449, 1], [765, 1], [3371, 1]]}}, "x")
check("reagents are written flat, item then count, in order",
      "[2329]={skill={171},learn=1,reagents={2449,1,765,1,3371,1}}," in reagent_text, reagent_text)

# ---------------------------------------------------------------------------
# Page checks and merging
# ---------------------------------------------------------------------------

check("an empty page is refused", raises(lambda: gen.check_page([], 171, "p")))
check("a 1000-row page is refused (Wowhead's cap: a wrong slug returns one)",
      raises(lambda: gen.check_page([{"id": i, "skill": [171]} for i in range(1000)], 171, "p")))
check("a mostly-foreign page is refused",
      raises(lambda: gen.check_page([{"id": i, "skill": [185]} for i in range(50)], 171, "p")))
check("a tiny page that is all someone else's is refused (2 foreign of 2)",
      raises(lambda: gen.check_page([{"id": i, "skill": [185]} for i in range(2)], 171, "p")))
check("a small page that is half someone else's is refused (2 foreign of 4)",
      raises(lambda: gen.check_page([{"id": i, "skill": [393]} for i in range(2)] + [{"id": 9 + i, "skill": [185]} for i in range(2)], 393, "p")))
check("a page with 3 foreign rows is refused however large",
      raises(lambda: gen.check_page([{"id": i, "skill": [197]} for i in range(40)] + [{"id": 90 + i, "skill": [165]} for i in range(3)], 197, "p")))
check("one neighbouring spell is tolerated (tailoring lists one leatherworking spell)",
      not raises(lambda: gen.check_page([{"id": i, "skill": [197]} for i in range(50)] + [{"id": 99, "skill": [165]}], 197, "p")))

held = {}
gen.merge(held, 1, {"skill": [171], "learn": 1}, "a")
check("the same recipe on two pages merges", not raises(lambda: gen.merge(held, 1, {"skill": [171], "learn": 1}, "b")))
check("a disagreeing duplicate is an error", raises(lambda: gen.merge(held, 1, {"skill": [171], "learn": 2}, "b")))

# ---------------------------------------------------------------------------
# Lua output: stable, and readable back for --check
# ---------------------------------------------------------------------------

recipes = {
    2333: {"skill": [171], "learn": 140, "colors": [140, 165, 185, 205], "makes": 3390, "src": [2, 16]},
    13648: {"skill": [333], "learn": 170, "src": [5]},
    3308: {"skill": [186], "learn": 155, "makes": 3577, "src": [6]},
    1252982: {"skill": [165]},
}
text = gen.render_lua(recipes, "wowhead forever 2026-09-30")
check("rows are sorted by spell ID", text.index("[2333]") < text.index("[3308]") < text.index("[13648]"))
check("the same data renders the same bytes", text == gen.render_lua(dict(reversed(list(recipes.items()))), "wowhead forever 2026-09-30"))
check("an itemless enchant has no makes=", "[13648]={skill={333},learn=170,src={5}}," in text, text)
check("the source line reads back", gen.source_line(text) == "wowhead forever 2026-09-30")
rows = gen.recipes_in_lua(text)
check("the rows read back", sorted(rows) == [2333, 3308, 13648, 1252982], repr(sorted(rows)))
check("an unknown requirement renders without learn=", "[1252982]={skill={165}}," in text, text)

# The file must be valid Lua: luac -p when it is on PATH (CI has luac5.1).
import shutil
import subprocess
luac = shutil.which("luac") or shutil.which("luac5.1")
if luac:
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8") as f:
        f.write(text)
    res = subprocess.run([luac, "-p", f.name], capture_output=True, text=True)
    os.unlink(f.name)
    check("the output is valid Lua", res.returncode == 0, res.stderr)

# ---------------------------------------------------------------------------
# Season of Discovery leftovers, by the client's tables (#267)
# ---------------------------------------------------------------------------

# The two wago.tools exports, trimmed: real headers (build 1.60.1.70532), real rows.
SLA_HEADER = ("AbilityVerb_lang,AbilityAllVerb_lang,ID,SkillLine,Spell,MinSkillLineRank,ClassMask,"
              "SupercedesSpell,AcquireMethod,TrivialSkillLineRankHigh,TrivialSkillLineRankLow,Flags,"
              "NumSkillUps,UniqueBit,TradeSkillCategoryID,SkillupSkillLineID,Field_5_5_4_67090_014_0,"
              "Field_5_5_4_67090_014_1,RaceMasks_0,RaceMasks_1")
SLA_ROWS = [
    ",,1378,171,2329,1,0,0,0,95,55,0,1,1047,2450,2937,0,0,0,0",       # Elixir of Minor Strength
    ",,49324,164,429348,1,0,0,0,205,175,0,1,0,2593,2938,0,0,0,0",     # Shifting Silver Breastplate (SoD)
    ",,54552,171,1250794,1,0,0,0,75,70,0,1,0,2450,2937,0,0,0,0",      # Elixir of Lesser Spirit (Forever)
    ",,90001,164,90001,1,0,0,0,0,0,0,1,0,9001,2938,0,0,0,0",          # made up: under an SoD child category
    ",,90002,164,90002,1,0,0,0,0,0,0,1,0,2593,2938,0,0,0,0",          # made up: one SoD row...
    ",,90003,165,90002,1,0,0,0,0,0,0,1,0,2450,2938,0,0,0,0",          # ...and one ordinary row
    ",,1420,129,3275,1,0,0,1,60,30,0,1,0,2530,2942,0,0,0,0",          # Linen Bandage: learned by itself at 1
    ",,8676,185,818,1,0,0,3,75,25,0,1,0,0,0,0,0,0,0",                  # the old Basic Campfire: no category (#725)
    ",,7316,333,13262,1,0,0,1,60,20,0,1,0,0,2940,0,0,0,0",            # Disenchant: no category either
    ",,90004,165,90004,1,0,0,0,0,0,0,1,0,0,2938,0,0,0,0",             # made up: one row with none...
    ",,90005,165,90004,1,0,0,0,0,0,0,1,0,2450,2938,0,0,0,0",          # ...and one with a category
]
TSC_HEADER = "ID,Name_lang,HordeName_lang,ParentTradeSkillCategoryID,SkillLineID,OrderIndex,Flags"
TSC_ROWS = [
    '2450,"Elixirs",,2425,2937,0,0',
    '2593,"SEASON OF DISCOVERY",,0,2938,0,0',
    '9001,"Runes",,2593,2938,0,0',
]


SR_HEADER = ("ID,SpellID," + ",".join("Reagent_%d" % i for i in range(8)) + ","
             + ",".join("ReagentCount_%d" % i for i in range(8)) + ","
             + ",".join("ReagentReCraftCount_%d" % i for i in range(8)) + ","
             + ",".join("ReagentSource_%d" % i for i in range(8)))
SR_ROWS = [
    "19558,2329,2449,765,3371,0,0,0,0,0,1,1,1,0,0,0,0,0" + ",0" * 16,     # Elixir of Minor Strength
    "36428,1250794,3355,785,3371,0,0,0,0,0,2,1,1,0,0,0,0,0" + ",0" * 16,  # Elixir of Lesser Spirit
]


# Cooldowns (#545), as the client's tables hold them on 1.60.1.71139 (trimmed):
# Arcanite and Elemental Fire share category 310; Iron to Gold and Mooncloth have
# their own recovery; 2329 has a cooldown row of 0.
SCD_HEADER = "ID,DifficultyID,CategoryRecoveryTime,RecoveryTime,StartRecoveryTime,AuraSpellID,SpellID"
SCD_ROWS = [
    "1,0,169200000,0,1500,0,17187",     # Transmute: Arcanite, 47 h on the category
    "2,0,600000,0,1500,0,25146",        # Transmute: Elemental Fire, 10 min on the category
    "3,0,0,3600000,1500,0,11479",       # Transmute: Iron to Gold, its own hour
    "4,0,0,342000000,1500,0,18560",     # Mooncloth, its own 95 h
    "5,0,0,0,1500,0,2329",              # Elixir of Minor Strength: none
    "6,0,0,300000,1500,0,3170",         # made up: five minutes, below the floor
]
SCAT_HEADER = ("ID,DifficultyID,Category,DefenseType,DiminishType,DispelType,Mechanic,PreventionType,"
               "StartRecoveryCategory,ChargeCategory,SpellID")
SCAT_ROWS = [
    "1,0,310,0,0,0,0,0,133,0,17187",
    "2,0,310,0,0,0,0,0,133,0,25146",
    "3,0,0,0,0,0,0,0,133,0,11479",
]


# The skill to learn a recipe (#632), trimmed from 1.60.1.71309: Pattern: Runecloth
# Bag asks Tailoring 215 (Wowhead's learnedat is 260), Manual: Greater Healing Potion
# asks First Aid's sub-line 2942 at 155 (learnedat 175), the two Patterns: Argent
# Boots ask 255 and 290, and an item that asks no skill.
ISP_HEADER = "ID,Display_lang,RequiredSkill,RequiredSkillRank,RequiredLevel"
ISP_ROWS = [
    '14468,"Pattern: Runecloth Bag",197,215,0',
    '255723,"Manual: Greater Healing Potion",2942,155,0',
    '19216,"Pattern: Argent Boots",197,255,0',
    '227896,"Pattern: Argent Boots",197,290,0',
    '6345,"Formula: Imbue Cloak - Protection",333,90,0',
    '2318,"Light Leather",0,0,0',
]
SKL_HEADER = "DisplayName_lang,ID,CategoryID,ParentSkillLineID"
SKL_ROWS = ['"First Aid",129,9,0', '"First Aid",2942,9,129', '"Tailoring",197,11,0']
IEF_HEADER = "ID,LegacySlotIndex,TriggerType,Charges,CoolDownMSec,CategoryCoolDownMSec,SpellCategoryID,SpellID,ChrSpecializationID,PlayerConditionID"
IEF_ROWS = ["99991,0,0,-1,-1,-1,0,402265,0,0", "222871,1,6,0,-1,-1,0,18405,0,0"]
IXE_HEADER = "ID,ItemEffectID,ItemID"
IXE_ROWS = ["138485,99991,14468", "153835,222871,14468"]

# Stations and tools (#642), trimmed from 1.60.1.71309: Smelt Copper (2657) at a
# Forge, Gnomish Goggles (3955) at an Anvil with a Blacksmith Hammer and an
# Arclight Spanner, 3956 with the spanner alone, the Basic Campfire (818) with
# Flint and Tinder (an item, not a kind of tool), and a requirement row with no
# station (a zone).
SCR_HEADER = ("ID,SpellID,FacingCasterFlags,MinFactionID,MinReputation,RequiredAreasID,"
              "RequiredAuraVision,RequiresSpellFocus")
SCR_ROWS = ["1,2657,0,0,0,0,0,3", "2,3955,0,0,0,0,0,1", "3,99999,0,0,0,5,0,0"]
SFO_HEADER = "ID,Name_lang"
SFO_ROWS = ['1,"Anvil"', '2,"Loom"', '3,"Forge"']
STO_HEADER = "ID,SpellID,RequiredTotemCategoryID_0,RequiredTotemCategoryID_1,Totem_0,Totem_1"
STO_ROWS = ["12364,3955,162,14,0,0", "12365,3956,0,14,0,0", "12348,818,0,0,4471,0"]
TCA_HEADER = "ID,Name_lang,TotemCategoryType,TotemCategoryMask"
TCA_ROWS = ['14,"Arclight Spanner",21,1', '162,"Blacksmith Hammer",21,2']


def write_client_db(directory, build, sla=True, tsc=True, tsc_rows=None, sr=True, sr_rows=None,
                    scd_rows=None, scat_rows=None, isp_rows=None, skl_rows=None, ief_rows=None,
                    scr_rows=None, sfo_rows=None, sto_rows=None, tca_rows=None):
    for table, header, rows, given in (("spellcastingrequirements", SCR_HEADER, SCR_ROWS, scr_rows),
                                       ("spellfocusobject", SFO_HEADER, SFO_ROWS, sfo_rows),
                                       ("spelltotems", STO_HEADER, STO_ROWS, sto_rows),
                                       ("totemcategory", TCA_HEADER, TCA_ROWS, tca_rows)):
        with open(os.path.join(directory, "forever-%s-%s.csv" % (table, build)), "w", encoding="utf-8") as f:
            f.write("\n".join([header] + (rows if given is None else given)) + "\n")
    with open(os.path.join(directory, "forever-itemeffect-%s.csv" % build), "w", encoding="utf-8") as f:
        f.write("\n".join([IEF_HEADER] + (IEF_ROWS if ief_rows is None else ief_rows)) + "\n")
    with open(os.path.join(directory, "forever-itemxitemeffect-%s.csv" % build), "w", encoding="utf-8") as f:
        f.write("\n".join([IXE_HEADER] + IXE_ROWS) + "\n")
    with open(os.path.join(directory, "forever-itemsparse-%s.csv" % build), "w", encoding="utf-8") as f:
        f.write("\n".join([ISP_HEADER] + (ISP_ROWS if isp_rows is None else isp_rows)) + "\n")
    with open(os.path.join(directory, "forever-skillline-%s.csv" % build), "w", encoding="utf-8") as f:
        f.write("\n".join([SKL_HEADER] + (SKL_ROWS if skl_rows is None else skl_rows)) + "\n")
    with open(os.path.join(directory, "forever-spellcooldowns-%s.csv" % build), "w", encoding="utf-8") as f:
        f.write("\n".join([SCD_HEADER] + (SCD_ROWS if scd_rows is None else scd_rows)) + "\n")
    with open(os.path.join(directory, "forever-spellcategories-%s.csv" % build), "w", encoding="utf-8") as f:
        f.write("\n".join([SCAT_HEADER] + (SCAT_ROWS if scat_rows is None else scat_rows)) + "\n")
    if sr:
        with open(os.path.join(directory, "forever-spellreagents-%s.csv" % build), "w", encoding="utf-8") as f:
            f.write("\n".join([SR_HEADER] + (SR_ROWS if sr_rows is None else sr_rows)) + "\n")
    if sla:
        with open(os.path.join(directory, "forever-skilllineability-%s.csv" % build), "w", encoding="utf-8") as f:
            f.write("\n".join([SLA_HEADER] + SLA_ROWS) + "\n")
    if tsc:
        with open(os.path.join(directory, "forever-tradeskillcategory-%s.csv" % build), "w", encoding="utf-8") as f:
            f.write("\n".join([TSC_HEADER] + (TSC_ROWS if tsc_rows is None else tsc_rows)) + "\n")


cdb = tempfile.mkdtemp()
write_client_db(cdb, "1.60.1.70450")
write_client_db(cdb, "1.60.1.70532")
write_client_db(cdb, "1.60.1.70999", tsc=False)   # incomplete: not a candidate
write_client_db(cdb, "1.60.1.71000", sr=False)    # nor this one (no SpellReagents)
picked = gen.client_tables(cdb)
check("the newest build with ALL the tables is used", picked[0] == "1.60.1.70532", repr(picked))
check("  with a path for each", sorted(picked[1]) == sorted(gen.CLIENT_TABLES), repr(picked[1]))
numeric = tempfile.mkdtemp()
write_client_db(numeric, "1.60.1.9999")
write_client_db(numeric, "1.60.1.70532")
check("builds compare as numbers, not text", gen.client_tables(numeric)[0] == "1.60.1.70532",
      repr(gen.client_tables(numeric)))
empty = tempfile.mkdtemp()
check("no tables at all is an error, not a run without the filter", raises(lambda: gen.client_tables(empty)))
check("a missing folder is an error too", raises(lambda: gen.client_tables(os.path.join(empty, "nope"))))
# --client-build (review of #553): the per-build check names its build, and an
# incomplete set at it is an error, never a quiet run on the previous build's.
check("a named build is used even when a newer one is complete",
      gen.client_tables(cdb, "1.60.1.70450")[0] == "1.60.1.70450", repr(gen.client_tables(cdb, "1.60.1.70450")))
check("  with its own files", all("70450" in p for p in gen.client_tables(cdb, "1.60.1.70450")[1].values()))


def error_of(fn):
    try:
        fn()
    except gen.DataError as e:
        return str(e)
    return None


partial = error_of(lambda: gen.client_tables(cdb, "1.60.1.70999"))
check("a named build missing a table is an error", partial is not None)
check("  that names the missing table", partial is not None and "tradeskillcategory-1.60.1.70999" in partial
      and "spellreagents" not in partial, repr(partial))
check("a named build with no tables at all is an error", error_of(lambda: gen.client_tables(cdb, "1.60.1.71139")) is not None)
check("load_client passes the named build on",
      gen.load_client(cdb, lambda m: None, "1.60.1.70450")["build"] == "1.60.1.70450")
check("and so does the command line, before any fetch",
      raises(lambda: gen.main(["--check", "--client-db", cdb, "--client-build", "1.60.1.70999", "--reference", ""])))

def season_of(directory):
    return gen.load_client(directory, lambda m: None)["season"]


client = gen.load_client(cdb, lambda m: None)
season = client["season"]
check("load_client names the build it read", client["build"] == "1.60.1.70532", repr(client["build"]))
check("an SoD recipe is in the set", 429348 in season, repr(season))
unc = client["uncategorized"]
check("no trade-skill category on any row: uncategorized (#725)", {818, 13262} <= unc, repr(unc))
check("  one categorised row keeps a spell out", 90004 not in unc and 2329 not in unc, repr(unc))
held_u = {2329: {"skill": [171]}, 818: {"skill": [185]}}
check("the uncategorized drop removes it", gen.drop_season(held_u, None, unc, "uncategorized") == [818]
      and sorted(held_u) == [2329], repr(held_u))
saved_keep = gen.KEEP
gen.KEEP = {818: {"name": "Basic Campfire", "skill": [185], "learn": 25}}
try:
    check("  a KEEP entry the client makes uncategorized is an error",
          "KEEP" in (error_of(lambda: gen.drop_season({818: {}}, None, unc, "uncategorized")) or ""))
finally:
    gen.KEEP = saved_keep
check("KEEP no longer has Smelt Obsidian-Infused Thorium Bar (#725)", 1213638 not in gen.KEEP)
check("a recipe under a child of an SoD category is in the set", 90001 in season, repr(season))
check("a Vanilla and a Forever recipe are not", not ({2329, 1250794} & season), repr(season))
check("a recipe with one ordinary row as well is kept", 90002 not in season, repr(season))
check("a recipe the client does not list is not dropped", 1251750 not in season)

renamed = tempfile.mkdtemp()
write_client_db(renamed, "1.60.1.70532", tsc_rows=['2593,"Season of Mastery",,0,2938,0,0'])
check("no SEASON OF DISCOVERY category is an error, not a filter that drops nothing",
      raises(lambda: season_of(renamed)))
badcol = tempfile.mkdtemp()
write_client_db(badcol, "1.60.1.70532")
with open(os.path.join(badcol, "forever-skilllineability-1.60.1.70532.csv"), "w", encoding="utf-8") as f:
    f.write("ID,Spell\n1,429348\n")
check("a table without the expected column is an error", raises(lambda: season_of(badcol)))

# The ability table must classify something too (Codex review of #274): a header
# alone, or rows none of which is under an SoD category, would drop nothing.
for label, body in (("only its header", ""),
                    ("no row under an SoD category", "\n".join(SLA_ROWS[0:1] + SLA_ROWS[2:3]))):
    d = tempfile.mkdtemp()
    write_client_db(d, "1.60.1.70532")
    with open(os.path.join(d, "forever-skilllineability-1.60.1.70532.csv"), "w", encoding="utf-8") as f:
        f.write(SLA_HEADER + "\n" + (body + "\n" if body else ""))
    check("an ability table with %s is an error" % label, raises(lambda: season_of(d)))

# Reagents: the client's slots in order, empty slots skipped.
check("the client's reagents, in slot order", client["reagents"][2329] == [[2449, 1], [765, 1], [3371, 1]],
      repr(client["reagents"].get(2329)))
check("  with their counts", client["reagents"][1250794] == [[3355, 2], [785, 1], [3371, 1]],
      repr(client["reagents"].get(1250794)))
noreag = tempfile.mkdtemp()
write_client_db(noreag, "1.60.1.70532", sr_rows=[])
check("an empty SpellReagents is an error, not a silent fall back to Wowhead",
      raises(lambda: gen.load_client(noreag, lambda m: None)))
badcount = tempfile.mkdtemp()
write_client_db(badcount, "1.60.1.70532", sr_rows=["1,2329,2449,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0" + ",0" * 16] + SR_ROWS[1:])
bad_client = gen.load_client(badcount, lambda m: None)   # other spells' rows are no reason to stop
check("a reagent with no count is an error for a recipe that uses it",
      raises(lambda: gen.apply_reagents({2329: {"skill": [171]}}, bad_client["reagents"])))
check("  and none for the recipes that do not",
      not raises(lambda: gen.apply_reagents({1250794: {"skill": [171]}}, bad_client["reagents"])))

# Cooldowns (#545): a shared category is one label, a recipe's own hour its own,
# below ten minutes none.
cds = client["cooldowns"]
check("the client's cooldowns: category and recoveries", cds.get(17187) == (310, 169200000, 0), repr(cds.get(17187)))
check("  a spell's own recovery", cds.get(11479) == (0, 0, 3600000), repr(cds.get(11479)))
cdrec = {sid: {"skill": [171]} for sid in (17187, 25146, 11479, 2329, 3170)}
cdrec[18560] = {"skill": [197]}
cdnames = {17187: "Transmute: Arcanite", 25146: "Transmute: Elemental Fire", 11479: "Transmute: Iron to Gold",
           18560: "Mooncloth", 2329: "Elixir of Minor Strength", 3170: "Made Up"}
groups = gen.apply_cooldowns(cdrec, cdnames, cds)
check("the shared category is one label", cdrec[17187].get("cd") == "Transmutes" and cdrec[25146].get("cd") == "Transmutes",
      repr(cdrec))
check("  its ten minutes are enough (Elemental Fire)", 25146 in groups.get("Transmutes", []), repr(groups))
check("an own cooldown takes the name after the colon", cdrec[11479].get("cd") == "Iron to Gold", repr(cdrec[11479]))
check("  or the whole name", cdrec[18560].get("cd") == "Mooncloth", repr(cdrec[18560]))
check("no cooldown, no label", "cd" not in cdrec[2329], repr(cdrec[2329]))
check("  nor below ten minutes", "cd" not in cdrec[3170], repr(cdrec[3170]))
check("groups by label", sorted(groups) == ["Iron to Gold", "Mooncloth", "Transmutes"], repr(groups))
check("a long category with no name in CATEGORY_LABELS is an error",
      raises(lambda: gen.apply_cooldowns({1: {"skill": [171]}}, {1: "X"}, {1: (999, 3600000, 0)})))
check("two own cooldowns on one label are an error",
      raises(lambda: gen.apply_cooldowns({1: {"skill": [171]}, 2: {"skill": [171]}}, {1: "A: Same", 2: "B: Same"},
                                         {1: (0, 0, 3600000), 2: (0, 0, 3600000)})))
check("an own cooldown named like a category is an error",
      raises(lambda: gen.apply_cooldowns({1: {"skill": [171]}, 2: {"skill": [171]}}, {1: "X", 2: "Transmutes"},
                                         {1: (310, 3600000, 0), 2: (0, 0, 3600000)})))
check("a label with a colon left is an error", raises(lambda: gen.cooldown_label("A: B: C")))
check("recipes without a cooldown: nothing marked, no error",
      gen.apply_cooldowns({2329: {"skill": [171]}}, {2329: "E"}, {2329: (0, 0, 0)}) == {})
nocd = tempfile.mkdtemp()
write_client_db(nocd, "1.60.1.70532", scd_rows=["5,0,0,0,1500,0,2329"])
check("a SpellCooldowns with no cooldown at all is an error", raises(lambda: gen.load_client(nocd, lambda m: None)))
# The skill to learn a recipe, and its colours (#632): the client's where it has them.
check("the items that ask a skill rank, and nothing else",
      client["item_ranks"] == {14468: (197, 215), 255723: (2942, 155), 19216: (197, 255), 227896: (197, 290),
                               6345: (333, 90)}, repr(client["item_ranks"]))
check("the items that teach a spell", client["teaches"] == {14468: 18405}, repr(client["teaches"]))
check("a sub-line knows its parent", client["parents"].get(2942) == 129, repr(client["parents"]))
check("the client's colour rows, the 0 rows left out",
      client["trivial"].get(2329) == [(171, 55, 95)] and 90001 not in client["trivial"], repr(client["trivial"]))


def skill_client(trivial):
    return {"item_ranks": client["item_ranks"], "parents": client["parents"], "trivial": trivial}


srec = {
    # Runecloth Bag as Wowhead serves it: Classic's 260 and a 0 placeholder.
    18405: {"skill": [197], "learn": 260, "colors": [260, 0, 260, 260], "items": [14468]},
    # Greater Healing Potion (First Aid): its manual asks the sub-line 2942, at 155.
    1244434: {"skill": [129], "learn": 175, "colors": [0, 175, 195, 215], "items": [255723]},
    # Argent Boots: two patterns, 255 and 290. Either teaches it, so the lower.
    23664: {"skill": [197], "learn": 290, "colors": [290, 0, 290, 300], "items": [19216, 227896]},
    # Coarse Sharpening Stone: a trainer's, learnedat past the client's grey.
    2665: {"skill": [164], "learn": 65, "colors": [0, 0, 0, 65]},
    # A trainer's the client agrees with: untouched.
    2329: {"skill": [171], "learn": 1, "colors": [1, 55, 75, 95]},
    # Unknown to Wowhead, taught by an item: the item says.
    1252982: {"skill": [197], "items": [14468]},
    # The client has no colours for it: Wowhead's stay, orange where it's learned.
    3000: {"skill": [197], "learn": 260, "colors": [260, 270, 280, 290], "items": [14468]},
    # An item that asks another profession's skill teaches nothing here.
    3001: {"skill": [165], "learn": 200, "items": [14468]},
    # A trainer teaches it at 70, an unused formula at 90: the trainer's stays.
    7771: {"skill": [333], "learn": 70, "src": [6], "items": [6345]},
    # A trainer at 260, its item at 215: the item lowers it.
    3002: {"skill": [197], "learn": 260, "src": [5, 6], "items": [14468]},
    # A trainer's 260 past the client's yellow (200), its item at 215: the yellow.
    3003: {"skill": [197], "learn": 260, "src": [6], "items": [14468]},
}
strivial = {18405: [(197, 230, 260)], 1244434: [(129, 175, 215)], 23664: [(197, 270, 300)], 2665: [(164, 40, 55)], 2329: [(171, 55, 95)],
            3001: [(165, 210, 230)], 7771: [(333, 110, 150)], 3003: [(197, 200, 240)]}
done = gen.apply_skill(srec, skill_client(strivial))
check("a recipe item's rank replaces Wowhead's learnedat", srec[18405]["learn"] == 215, repr(srec[18405]))
check("  and the client's colours replace the placeholder, green the midpoint, orange the learn",
      srec[18405]["colors"] == [215, 230, 245, 260], repr(srec[18405]))
check("an item asking a sub-line of the recipe's skill counts", srec[1244434]["learn"] == 155, repr(srec[1244434]))
check("two items teaching one recipe: the lower rank",
      srec[23664]["learn"] == 255 and srec[23664]["colors"] == [255, 270, 285, 300], repr(srec[23664]))
check("an itemless recipe is learned no higher than the client's yellow",
      srec[2665]["learn"] == 40 and srec[2665]["colors"] == [40, 40, 47, 55], repr(srec[2665]))
check("a recipe the client agrees with is untouched",
      srec[2329] == {"skill": [171], "learn": 1, "colors": [1, 55, 75, 95]}, repr(srec[2329]))
check("an unknown requirement is filled from the recipe item", srec[1252982].get("learn") == 215, repr(srec[1252982]))
check("  and no colours are made up for it", "colors" not in srec[1252982], repr(srec[1252982]))
check("no client colours: Wowhead's stay, with orange at the new learn",
      srec[3000]["colors"] == [215, 270, 280, 290], repr(srec[3000]))
check("an item of another skill is not the recipe's requirement",
      srec[3001]["learn"] == 200 and srec[3001]["colors"] == [200, 210, 220, 230], repr(srec[3001]))
check("a trainer's level is never raised by an item",
      srec[7771]["learn"] == 70 and srec[7771]["colors"] == [70, 110, 130, 150], repr(srec[7771]))
check("  but an item may lower it", srec[3002]["learn"] == 215, repr(srec[3002]))
check("  below the item only where the client's yellow caps the trainer's",
      srec[3003]["learn"] == 200 and srec[3003]["colors"] == [200, 200, 220, 240], repr(srec[3003]))
check("an item asking more than the recipe keeps its own rank (Codex review of #634)",
      srec[23664].get("ilearn") == [[227896, 290]] and srec[7771].get("ilearn") == [[6345, 90]]
      and srec[3003].get("ilearn") == [[14468, 215]], repr((srec[23664], srec[7771], srec[3003])))
check("  and none when every item asks the recipe's own",
      "ilearn" not in srec[18405] and "ilearn" not in srec[3002], repr((srec[18405], srec[3002])))
check("  an item of another skill has no rank here", "ilearn" not in srec[3001], repr(srec[3001]))
stale = {5: {"skill": [197], "learn": 215, "items": [14468], "ilearn": [[14468, 260]]}}
gen.apply_skill(stale, skill_client({}))
check("  a rerun drops an ilearn that no longer differs", "ilearn" not in stale[5], repr(stale[5]))
check("  written flat, after the items",
      "items={19216,227896},ilearn={227896,290}}," in gen.render_lua({23664: srec[23664]}, "t"),
      gen.render_lua({23664: srec[23664]}, "t")[-200:])
check("each rule reports what it changed",
      done == {"item": [3000, 3002, 3003, 18405, 23664, 1244434, 1252982], "capped": [2665],
              "colors": [2665, 3000, 3001, 3003, 7771, 18405, 23664, 1244434], "auto": []}, repr(done))

# Codex review of #665: a recipe the character learns by itself (AcquireMethod 1)
# is learned at that rank, whatever Wowhead's learnedat says (Charred Wolf Meat:
# 45 on the 2026-12-10 page, learned at 1).
check("auto_ranks: AcquireMethod 1 rows, with their rank",
      gen.auto_ranks([{"Spell": "2538", "SkillLine": "185", "AcquireMethod": "1", "MinSkillLineRank": "1"},
                      {"Spell": "2539", "SkillLine": "185", "AcquireMethod": "2", "MinSkillLineRank": "1"},
                      {"Spell": "2540", "SkillLine": "185", "AcquireMethod": "1", "MinSkillLineRank": "0"}])
      == {2538: [(185, 1)]})
check("  none at all is an error",
      raises(lambda: gen.auto_ranks([{"Spell": "1", "SkillLine": "185", "AcquireMethod": "0",
                                      "MinSkillLineRank": "1"}])))
arec = {2538: {"skill": [185], "learn": 45, "colors": [45, 45, 65, 85]},
        5: {"skill": [185], "learn": 45, "items": [14468]},
        6: {"skill": [197], "learn": 40}}
aclient = dict(skill_client({2538: [(185, 45, 85)]}), auto={2538: [(185, 1)], 5: [(185, 1)], 6: [(185, 1)]})
adone = gen.apply_skill(arec, aclient)
check("a recipe learned by itself is learned at that rank, orange up to the client's yellow",
      arec[2538]["learn"] == 1 and arec[2538]["colors"] == [1, 45, 65, 85], repr(arec[2538]))
check("  and reported", adone["auto"] == [5, 2538], repr(adone))
check("  with an item too (on another line, so no rank of its own)", arec[5]["learn"] == 1, repr(arec[5]))
check("  a row on another line counts for nothing", arec[6]["learn"] == 40, repr(arec[6]))
check("load_client reads the starter rows", client["auto"].get(3275) == [(129, 1)], repr(client.get("auto")))
check("two different colour rows on the recipe's lines are an error",
      raises(lambda: gen.apply_skill({5: {"skill": [171], "learn": 1}},
                                     skill_client({5: [(171, 10, 20), (171, 15, 25)]}))))
check("  but a row on another line is not one of them",
      not raises(lambda: gen.apply_skill({5: {"skill": [171], "learn": 1}},
                                         skill_client({5: [(171, 10, 20), (164, 15, 25)]}))))
for label, kw in (("an ItemSparse with no skill rank", {"isp_rows": ['2318,"Light Leather",0,0,0']}),
                  ("an empty SkillLine", {"skl_rows": []}),
                  ("an ItemEffect with no learn effect", {"ief_rows": ["99991,0,0,-1,-1,-1,0,402265,0,0"]})):
    d = tempfile.mkdtemp()
    write_client_db(d, "1.60.1.70532", **kw)
    check("%s is an error, not a run on Wowhead's numbers" % label, raises(lambda: gen.load_client(d, lambda m: None)))
check("a SkillLineAbility with no trivial ranks is an error",
      raises(lambda: gen.trivial_ranks([{"Spell": "1", "SkillLine": "171", "TrivialSkillLineRankLow": "0",
                                         "TrivialSkillLineRankHigh": "0"}])))
check("a loop in the parent links ends", gen._on_line(5, {171}, {5: 6, 6: 5}) is False)

lua = gen.render_lua({11479: {"skill": [171], "learn": 225, "cd": "Iron to Gold"}}, "test")
check("the Lua row carries cd, quoted", '[11479]={skill={171},learn=225,cd="Iron to Gold"},' in lua, lua[-200:])

mixed = {
    2329: {"skill": [171], "reagents": [[765, 1], [2449, 1], [3371, 1]]},   # same set, Wowhead's order
    1250794: {"skill": [171], "reagents": [[3355, 1]]},                     # Wowhead disagrees
    7000: {"skill": [171], "reagents": [[2318, 4]]},                        # the client lacks it
    13262: {"skill": [333]},                                                # nobody has any
}
ours, theirs, none, disagree = gen.apply_reagents(mixed, client["reagents"])
check("the client's reagents replace Wowhead's, in the client's order",
      mixed[2329]["reagents"] == [[2449, 1], [765, 1], [3371, 1]], repr(mixed[2329]))
check("  and win a disagreement", mixed[1250794]["reagents"] == [[3355, 2], [785, 1], [3371, 1]], repr(mixed[1250794]))
check("a recipe the client lacks keeps Wowhead's", mixed[7000]["reagents"] == [[2318, 4]], repr(mixed[7000]))
check("a recipe with none gets none", "reagents" not in mixed[13262], repr(mixed[13262]))
check("the counts and the disagreement are reported (an order change is not one)",
      (ours, theirs, none, disagree) == (2, 1, 1, [1250794]), repr((ours, theirs, none, disagree)))

held = {2329: {"skill": [171]}, 429348: {"skill": [164]}}
held_meta = {2329: {"name": "a"}, 429348: {"name": "b"}}
dropped = gen.drop_season(held, held_meta, season)
check("drop_season removes the SoD recipe and reports it", dropped == [429348] and sorted(held) == [2329],
      repr((dropped, held)))
check("...and its reference row", sorted(held_meta) == [2329], repr(held_meta))
saved_overrides = gen.ITEM_OVERRIDES
gen.ITEM_OVERRIDES = {211111: 429348}
try:
    check("a hand-checked override to an SoD recipe is an error",
          raises(lambda: gen.drop_season({429348: {"skill": [164]}}, None, season)))
finally:
    gen.ITEM_OVERRIDES = saved_overrides

# The shipped file: the four SoD recipes looked up on Wowhead for #267 are gone,
# Forever's own are there.
shipped = gen.recipes_in_lua(open(os.path.join(HERE, "..", "Tools", "RecipeData", "RecipeData.lua"),
                                  encoding="utf-8").read())
check("the shipped data has no SoD samples (#267)",
      not ({429348, 430397, 1213481, 1213490} & set(shipped)), repr({429348, 430397, 1213481, 1213490} & set(shipped)))
check("the shipped data keeps Forever's recipes",
      {2329, 1250794} <= set(shipped))
# #664: pages saved on 2026-09-29 missed what Forever added since; the 2026-12-10 ones have it.
check("the shipped data has Enchant Boots - Speed and Centaur Hoofwarmers (#664)",
      {1328948, 1294289} <= set(shipped))
check("  and no never-shipped Classic recipe", not (gen.NEVER_SHIPPED & set(shipped)),
      repr(sorted(gen.NEVER_SHIPPED & set(shipped))))
# Review of #665: characters on Forever know Invoker's Cord and Mantle, which the
# 2026-12-10 pages dropped. They stay, as main had them.
check("the shipped Invoker's Cord is main's row (KEEP)",
      shipped.get(435841) == "{skill={197},learn=150,colors={150,170,185,200},makes=215366,src={5},"
                             "items={215369},reagents={4305,3,1210,1,2321,1,4340,1}}", shipped.get(435841))
check("  and so is the Mantle", "items={215370}" in shipped.get(435848, ""), shipped.get(435848))
check("KEEP and NEVER_SHIPPED never share a spell", not (set(gen.KEEP) & gen.NEVER_SHIPPED))
check("the shipped starter recipes are learned at 1 (Codex review of #665)",
      all(shipped.get(s, "").startswith("{skill={%d},learn=1," % line)
          for s, line in ((2538, 185), (2540, 185), (3275, 129), (12044, 197))),
      repr([shipped.get(s) for s in (2538, 2540, 3275, 12044)]))

# add_kept / link_kept
krec, knames, kmeta = {1: {"skill": [197]}}, {}, {}
kkeep = {7: {"name": "Kept Cord", "status": "unchanged", "skill": [197], "learn": 150, "src": [2, 5]}}
check("add_kept adds a kept recipe the pages lack, names and all",
      gen.add_kept(krec, knames, kmeta, kkeep) == [7] and krec[7] == {"skill": [197], "learn": 150, "src": [2, 5]}
      and knames[7] == "Kept Cord" and kmeta[7] == {"name": "Kept Cord", "profession": "Tailoring",
                                                     "status": "unchanged"}, repr((krec, kmeta)))
krec[7]["src"].append(9)
check("  as a copy (a run can't change KEEP)", kkeep[7]["src"] == [2, 5])
check("a kept recipe the pages list again is an error",
      "7" in (error_of(lambda: gen.add_kept({7: {}}, {}, None, kkeep)) or ""))
lrec = {7: {"skill": [197]}, 8: {"skill": [197], "items": [5]}}
gen.link_kept(lrec, [7, 8], {100: 7, 101: 7, 102: 8, 103: 9})
check("link_kept gives a kept recipe every item the client says teaches it",
      lrec[7].get("items") == [100, 101], repr(lrec))
check("  and leaves one a listing linked alone", lrec[8]["items"] == [5], repr(lrec))
check("the shipped Runecloth Bag is learned at its pattern's 215, not Classic's 260 (#632)",
      shipped.get(18405, "").startswith("{skill={197},learn=215,colors={215,230,245,260},"), shipped.get(18405))
check("the shipped Guardian Belt has its pattern, and its 145 (Codex review of #634)",
      "items={4298}" in shipped.get(3775, "") and "learn=145," in shipped.get(3775, ""), shipped.get(3775))
check("the shipped Guardian Cloak keeps its second pattern's 160 for that pattern",
      "learn=125," in shipped.get(7153, "") and "ilearn={5974,160}" in shipped.get(7153, ""), shipped.get(7153))
check("the shipped Spiritcaller patterns teach what the client says",
      "items={274003}" in shipped.get(1292972, "") and "items={276545}" in shipped.get(1299917, ""),
      repr((shipped.get(1292972), shipped.get(1299917))))

# The fixture client's two crafting spells are recipes here: client_gaps (#664)
# stops a run whose pages miss one.
main_recipes = dict(recipes)
# As the run leaves them: the client's colours and reagents.
main_recipes[2329] = {"skill": [171], "learn": 1, "colors": [1, 55, 75, 95],
                      "reagents": [[2449, 1], [765, 1], [3371, 1]]}
main_recipes[1250794] = {"skill": [171], "learn": 70, "colors": [70, 70, 72, 75],
                         "reagents": [[3355, 2], [785, 1], [3371, 1]]}
# main(): a rerun with unchanged content keeps the old `source` date, so the file
# only changes when the data does; --check says whether it would.
tmp = tempfile.mkdtemp()
out = os.path.join(tmp, "RecipeData.lua")
with open(out, "w", encoding="utf-8", newline="\n") as f:
    f.write(gen.render_lua(main_recipes, "wowhead forever 2026-01-01"))
real_build = gen.build
# The fixture pages carry none of SOURCE_KEEP's real recipes (#666).
real_source_keep, gen.SOURCE_KEEP = gen.SOURCE_KEEP, {}
gen.build = lambda log, meta=None, teaches=None: {k: dict(v) for k, v in main_recipes.items()}
try:
    quiet = open(os.devnull, "w")
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        # RecipeNames.lua (#697) is new beside this fixture: --check counts it, so
        # the first run writes it, and the check then sees nothing to do.
        rc_first = gen.main(["--check", "--out", out, "--reference", tmp, "--client-db", cdb])
        gen.main(["--out", out, "--reference", tmp, "--client-db", cdb])
        rc_check = gen.main(["--check", "--out", out, "--reference", tmp, "--client-db", cdb])
    finally:
        sys.stdout = old_stdout
    check("--check counts a missing RecipeNames.lua as a change", rc_first == 1, str(rc_first))
    check("--check passes on unchanged content", rc_check == 0, str(rc_check))
    check("  the names are written beside --out, never into the plugin's from a test",
          os.path.exists(os.path.join(tmp, "RecipeNames.lua")))
    check("an unchanged rerun keeps the old source date",
          gen.source_line(open(out, encoding="utf-8").read()) == "wowhead forever 2026-01-01")

    grown = {k: dict(v) for k, v in main_recipes.items()}
    grown[99999] = {"skill": [185], "learn": 1}
    gen.build = lambda log, meta=None, teaches=None: grown
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        rc_changed = gen.main(["--check", "--out", out, "--reference", tmp, "--client-db", cdb])
    finally:
        sys.stdout = old_stdout
    check("--check fails when a recipe was added", rc_changed == 1, str(rc_changed))
    check("--check writes nothing", "[99999]" not in open(out, encoding="utf-8").read())

    # --check covers the whole file, not only the rows: a header edited by hand
    # (or a changed row format) is a difference.
    gen.build = lambda log, meta=None, teaches=None: {k: dict(v) for k, v in main_recipes.items()}
    body = open(out, encoding="utf-8").read()
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(body.replace("-- GENERATED", "-- generated", 1))
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        rc_header = gen.main(["--check", "--out", out, "--reference", tmp, "--client-db", cdb])
    finally:
        sys.stdout = old_stdout
    check("--check notices a changed header", rc_header == 1, str(rc_header))

    # A source line that no longer reads back is replaced by today's date, never
    # written as `source = null` (which Lua reads as nil, for ever after).
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(body.replace('source = "wowhead forever 2026-01-01",', "source = 'hand edited',", 1))
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        gen.main(["--out", out, "--reference", tmp, "--client-db", cdb])
    finally:
        sys.stdout = old_stdout
    rewritten = open(out, encoding="utf-8").read()
    check("an unreadable source line becomes a dated one, not null",
          "null" not in rewritten and (gen.source_line(rewritten) or "").startswith("wowhead forever "),
          rewritten.splitlines()[10] if len(rewritten.splitlines()) > 10 else rewritten)

    # An SoD recipe Wowhead lists never reaches the file (#267)...
    with_sod = {k: dict(v) for k, v in main_recipes.items()}
    with_sod[429348] = {"skill": [164], "learn": 175, "colors": [0, 175, 190, 205]}
    gen.build = lambda log, meta=None, teaches=None: with_sod
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        gen.main(["--out", out, "--reference", tmp, "--client-db", cdb])
    finally:
        sys.stdout = old_stdout
    check("main() leaves the SoD recipe out of the file", "[429348]" not in open(out, encoding="utf-8").read())

    # ...and writes the client's skill rank over Wowhead's learnedat (#632).
    with_item = {k: dict(v) for k, v in main_recipes.items()}
    with_item[18405] = {"skill": [197], "learn": 260, "items": [14468]}
    seen_teaches = []
    gen.build = lambda log, meta=None, teaches=None: seen_teaches.append(teaches) or with_item
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        gen.main(["--out", out, "--reference", tmp, "--client-db", cdb])
    finally:
        sys.stdout = old_stdout
    check("main() writes the recipe item's rank, not learnedat",
          "[18405]={skill={197},learn=215,items={14468}}," in open(out, encoding="utf-8").read())
    check("main() hands the client's item links to the build", seen_teaches == [{14468: 18405}], repr(seen_teaches))

    # ...and a crafting spell the client has but the pages don't stops the run (#664).
    missing_one = {k: dict(v) for k, v in main_recipes.items() if k != 1250794}
    gen.build = lambda log, meta=None, teaches=None: missing_one
    before = open(out, encoding="utf-8").read()
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        gap_error = error_of(lambda: gen.main(["--out", out, "--reference", tmp, "--client-db", cdb]))
    finally:
        sys.stdout = old_stdout
    check("main() stops on a client recipe the pages miss, naming it",
          gap_error is not None and "1250794" in gap_error, repr(gap_error))
    check("  and writes nothing", open(out, encoding="utf-8").read() == before)

    # ...and so does a recipe Wowhead stopped giving a source for (#666).
    gen.build = lambda log, meta=None, teaches=None: {k: dict(v) for k, v in main_recipes.items()}
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        gen.main(["--out", out, "--reference", tmp, "--client-db", cdb])
    finally:
        sys.stdout = old_stdout
    sourceless = {k: dict(v) for k, v in main_recipes.items()}
    del sourceless[2333]["src"]
    gen.build = lambda log, meta=None, teaches=None: {k: dict(v) for k, v in sourceless.items()}
    before = open(out, encoding="utf-8").read()
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        lost_error = error_of(lambda: gen.main(["--out", out, "--reference", tmp, "--client-db", cdb]))
    finally:
        sys.stdout = old_stdout
    check("main() stops on a recipe whose source Wowhead dropped, naming it",
          lost_error is not None and "2333" in lost_error and "SOURCE_KEEP" in lost_error, repr(lost_error))
    check("  and writes nothing", open(out, encoding="utf-8").read() == before)
    saved_keep, gen.SOURCE_KEEP = gen.SOURCE_KEEP, {2333: [2, 16]}
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        kept_error = error_of(lambda: gen.main(["--out", out, "--reference", tmp, "--client-db", cdb]))
    finally:
        sys.stdout = old_stdout
        gen.SOURCE_KEEP = saved_keep
    check("  SOURCE_KEEP gives it its source back, and the run goes on",
          kept_error is None and "[2333]={skill={171},learn=140," in open(out, encoding="utf-8").read()
          and "src={2,16}" in [l for l in open(out, encoding="utf-8").read().splitlines()
                               if l.startswith("[2333]=")][0], repr(kept_error))

    # ...and without the client tables nothing is fetched or written at all.
    fetched = []
    gen.build = lambda log, meta=None, teaches=None: fetched.append(1) or {}
    before = open(out, encoding="utf-8").read()
    old_stdout, sys.stdout = sys.stdout, quiet
    try:
        no_tables = raises(lambda: gen.main(["--out", out, "--reference", tmp, "--client-db", empty]))
    finally:
        sys.stdout = old_stdout
    check("main() without the client tables stops before fetching",
          no_tables and not fetched and open(out, encoding="utf-8").read() == before)
finally:
    gen.build = real_build
    gen.SOURCE_KEEP = real_source_keep

# apply_source_keep / lost_sources (#666)
srecs = {1: {"skill": [171]}, 2: {"skill": [171], "src": [5]}}
check("apply_source_keep gives a sourceless recipe its kept source",
      gen.apply_source_keep(srecs, {1: [2]}) == [1] and srecs[1]["src"] == [2], repr(srecs))
kept_list = {1: [2]}
srecs2 = {1: {"skill": [171]}}
gen.apply_source_keep(srecs2, kept_list)
srecs2[1]["src"].append(9)
check("  as a copy", kept_list[1] == [2])
check("an entry whose recipe has a source again is an error",
      "2" in (error_of(lambda: gen.apply_source_keep({2: {"skill": [171], "src": [5]}}, {2: [2]})) or ""))
check("an entry no page lists is an error",
      "77" in (error_of(lambda: gen.apply_source_keep({}, {77: [2]})) or ""))
old_rows_src = {1: "{skill={171},learn=5,src={2}}", 2: "{skill={171},learn=5}", 3: "{skill={171},src={2}}",
                4: "{skill={171},learn=5,src={5},items={9}}"}
check("lost_sources: a recipe the old file gave a source and this run doesn't",
      gen.lost_sources({1: {}, 2: {}, 4: {"src": [5]}}, old_rows_src) == [1],
      repr(gen.lost_sources({1: {}, 2: {}, 4: {"src": [5]}}, old_rows_src)))
check("  a recipe that went away is not one (client_gaps' business)", 3 not in gen.lost_sources({}, old_rows_src))
check("every SOURCE_KEEP recipe is in the shipped data with its kept source",
      all(("src=%s" % gen._lua_list(v)) in shipped.get(k, "") for k, v in gen.SOURCE_KEEP.items()),
      repr([k for k, v in gen.SOURCE_KEEP.items() if ("src=%s" % gen._lua_list(v)) not in shipped.get(k, "")]))

# build() hands the client's links to every item listing and to the Favor page.
saved = (gen.check_page, gen.check_item_page, gen.link_items, gen.apply_favor)
passed_on, asked = [], []
gen.check_page = gen.check_item_page = lambda *a: None
gen.link_items = lambda *a, **kw: passed_on.append(("items", a[-1] if len(a) > 6 else kw.get("teaches"))) or (0, 0, 0)
gen.apply_favor = lambda *a, **kw: passed_on.append(("favor", a[3] if len(a) > 3 else kw.get("teaches"))) or (0, [])
saved_overrides = gen.ITEM_OVERRIDES
gen.ITEM_OVERRIDES = {}
try:
    built = gen.build(lambda m: None, favor=[], teaches={1: 2, 999: 435841},
              page=lambda url, lv: asked.append((url, lv)) or ([], "2026-12-10"))
finally:
    gen.check_page, gen.check_item_page, gen.link_items, gen.apply_favor = saved
    gen.ITEM_OVERRIDES = saved_overrides
check("build() hands the client's links to each listing and the Favor page",
      len(passed_on) == len(gen.RECIPE_ITEM_PAGES) + 1 and all(t == {1: 2, 999: 435841} for _, t in passed_on), repr(passed_on))
# #664: every page comes from the store, under the URL the saved page carries.
check("build() adds the KEEP recipes no page lists, with the client's items",
      set(gen.KEEP) <= set(built) and built[435841].get("items") == [999], repr(built.get(435841)))
check("build() reads each spell listing's spells from the store",
      [(gen.BASE + "/spells/" + p, "spells") for p, _ in gen.PROFESSIONS] == asked[:len(gen.PROFESSIONS)],
      repr(asked[:3]))
check("  and each recipe-item listing's items, at its /items/recipes/ URL",
      asked[len(gen.PROFESSIONS):] == [(gen.BASE + "/items/recipes/" + gen.RECIPE_ITEM_SLUGS[s], "items")
                                       for s, _ in gen.RECIPE_ITEM_PAGES], repr(asked[len(gen.PROFESSIONS):]))
check("  a slug for every listing", sorted(gen.RECIPE_ITEM_SLUGS) == sorted(s for s, _ in gen.RECIPE_ITEM_PAGES))
check("  each the listing's own profession",
      all(gen.RECIPE_ITEM_SLUGS[s].replace("-", " ").title() == gen.PROFESSION_NAMES[line]
          for s, line in gen.RECIPE_ITEM_PAGES),
      repr([(s, gen.RECIPE_ITEM_SLUGS[s], gen.PROFESSION_NAMES[line]) for s, line in gen.RECIPE_ITEM_PAGES]))
check("nothing in the generator reaches the network",
      not any(n in open(os.path.join(HERE, "..", "Tools", "RecipeData", "gen-recipes.py"), encoding="utf-8").read()
              for n in ("urllib", "urlopen", "requests.")))

# store_page: whole rows, the date the page was saved, and a cut-short listing refused.
def store_run(res):
    def run(argv, **kw):
        called.append(argv)
        return Done(json.dumps({"ok": True, "results": [res]}))
    return run
rows_full = [{"id": 1, "envChange": {"status": "new"}}]
got = gen.store_page("https://x/spells/a", "spells", "tool.py",
                     store_run({"rows": rows_full, "observed_at": "2026-12-10T18:05:46Z", "truncated": False}))
check("store_page gives the rows and the day the page was saved", got == (rows_full, "2026-12-10"), repr(got))
check("  asked for whole rows (the change status is in envChange), all of them",
      "--full" in called[-1] and "--limit" in called[-1] and "spells" in called[-1], repr(called[-1]))
check("a page Wowhead says carries only some rows is an error, even unsliced (Codex review of #665)",
      raises(lambda: gen.store_page("https://x/a", "items", "tool.py",
                                    store_run({"rows": rows_full, "completeness": "truncated",
                                               "truncated": False}))))
check("  'unknown' completeness is fine (no total on the page)",
      gen.store_page("https://x/a", "items", "tool.py",
                     store_run({"rows": rows_full, "completeness": "unknown", "truncated": False}))[0] == rows_full)
check("a listing the store cut short is an error",
      raises(lambda: gen.store_page("https://x/a", "spells", "tool.py",
                                    store_run({"rows": rows_full, "truncated": True}))))
check("a page never ingested names its URL",
      "https://x/never" in (error_of(lambda: gen.store_page("https://x/never", "spells", "tool.py",
                                                            store_run({"error": "no ingested listview"}))) or ""))

# client_gaps (#664): the client's crafting spells against the pages.
gclient = {"crafting": {1, 2, 3, 4, 5}, "season": {2}}
check("a crafting spell the pages miss is a gap",
      gen.client_gaps({1: {}}, gclient, never={3}) == ([4, 5], []),
      repr(gen.client_gaps({1: {}}, gclient, never={3})))
check("  Season of Discovery and never-shipped ones are not",
      gen.client_gaps({1: {}, 4: {}, 5: {}}, gclient, never={3}) == ([], []))
check("  nor an uncategorized one (#725: the old Basic Campfire has reagents)",
      gen.client_gaps({1: {}, 4: {}}, dict(gclient, uncategorized={5}), never={3}) == ([], []))
check("a never-shipped entry the pages now list is stale",
      gen.client_gaps({1: {}, 3: {}, 4: {}, 5: {}}, gclient, never={3}) == ([], [3]))
abil = [{"Spell": "10", "SkillLine": "171"}, {"Spell": "11", "SkillLine": "2942"},
        {"Spell": "12", "SkillLine": "755"}, {"Spell": "13", "SkillLine": "171"}]
check("crafting_spells: a profession's spells with reagents, sub-lines included",
      gen.crafting_spells(abil, {2942: 129}, {10: [[1, 1]], 11: [[1, 1]], 12: [[1, 1]]}) == {10, 11})
check("  none at all is an error", raises(lambda: gen.crafting_spells(abil, {}, {})))
check("every NEVER_SHIPPED spell is an int", all(isinstance(s, int) for s in gen.NEVER_SHIPPED))

# ---------------------------------------------------------------------------
# The human-readable reference (C:\Projects\WoW\References\Forever\recipes, like the consumables list)
# ---------------------------------------------------------------------------

meta = {2333: {"name": "Elixir of Lesser Agility", "profession": "Alchemy", "status": "unchanged"},
        13648: {"name": "Enchant Bracer - Stamina", "profession": "Enchanting", "status": "new"},
        3308: {"name": "Smelt Gold", "profession": "Mining", "status": "unchanged"},
        1252982: {"name": "Beastculler's Adaptive Vest | x", "profession": "Leatherworking", "status": "new"}}
rows = gen.reference_rows(recipes, meta)
check("reference rows are sorted by profession", [r["profession"] for r in rows] ==
      ["Alchemy", "Enchanting", "Leatherworking", "Mining"], repr([r["profession"] for r in rows]))
by = {r["id"]: r for r in rows}
check("an unknown requirement shows as ?, not 0", by[1252982]["learn"] == "?")
check("sources are labelled", by[2333]["source"] == "drop, fished", by[2333]["source"])
check("an unknown source code is shown as a code, not guessed",
      gen._sources({"src": [2, 99]}) == "drop, code 99")
tsv = gen.render_reference_tsv(rows)
check("the TSV has a header and one line per recipe", len(tsv.strip().split("\n")) == 5)
md = gen.render_reference_md(rows, "wowhead forever 2026-09-30")
check("the Markdown is titled by the snapshot date", md.startswith("# WoW: Forever recipes - Wowhead snapshot 2026-09-30"))
check("a | in a name cannot break the table", "Beastculler's Adaptive Vest / x" in md)

refdir = tempfile.mkdtemp()
gen.write_reference(refdir, recipes, meta, "wowhead forever 2026-09-30", lambda m: None)
check("write_reference names both files by the snapshot date",
      sorted(os.listdir(refdir)) == ["forever-recipes-2026-09-30.md", "forever-recipes-2026-09-30.tsv"],
      repr(os.listdir(refdir)))
gen.write_reference(os.path.join(refdir, "missing"), recipes, meta, "wowhead forever 2026-09-30", lambda m: None)
check("a missing reference folder is skipped, not created", not os.path.exists(os.path.join(refdir, "missing")))

# ---------------------------------------------------------------------------
# Stations and tools (#642): the client's SpellCastingRequirements and SpellTotems
# ---------------------------------------------------------------------------

check("load_client reads each recipe's station", client["stations"] == {2657: 3, 3955: 1}, repr(client["stations"]))
check("  and its tools, kinds and items apart, in the client's order",
      client["tools"] == {3955: ([162, 14], []), 3956: ([14], []), 818: ([], [4471])}, repr(client["tools"]))
check("  and their names", client["station_names"][3] == "Forge" and client["tool_names"][162] == "Blacksmith Hammer")
for label, kw in (("a SpellCastingRequirements with no station", {"scr_rows": ["3,99999,0,0,0,5,0,0"]}),
                  ("a SpellTotems with no tool", {"sto_rows": ["1,5,0,0,0,0"]}),
                  ("an empty SpellFocusObject", {"sfo_rows": []}),
                  ("an empty TotemCategory", {"tca_rows": []}),
                  ("one spell at two stations", {"scr_rows": SCR_ROWS + ["4,2657,0,0,0,0,0,1"]}),
                  ("two SpellTotems rows for one spell", {"sto_rows": STO_ROWS + ["9,3956,162,0,0,0"]})):
    d = tempfile.mkdtemp()
    write_client_db(d, "1.60.1.70532", **kw)
    check("%s is an error" % label, raises(lambda: gen.load_client(d, lambda m: None)))
check("  but the same station twice is not",
      gen.spell_stations([{"SpellID": "5", "RequiresSpellFocus": "1"},
                          {"SpellID": "5", "RequiresSpellFocus": "1"}]) == {5: 1})

needs = {2657: {"skill": [186]}, 3955: {"skill": [202]}, 818: {"skill": [185]},
         2329: {"skill": [171], "station": 9, "tools": [9], "toolitems": [9]}}   # stale fields
stations, tools = gen.apply_requirements(needs, client)
check("apply_requirements sets the station", needs[2657] == {"skill": [186], "station": 3}, repr(needs[2657]))
check("  and the tools, in the client's order", needs[3955] == {"skill": [202], "station": 1, "tools": [162, 14]},
      repr(needs[3955]))
check("  and a tool item apart", needs[818] == {"skill": [185], "toolitems": [4471]}, repr(needs[818]))
check("  and drops what the client no longer names", needs[2329] == {"skill": [171]}, repr(needs[2329]))
check("  naming only what the recipes use", stations == {1: "Anvil", 3: "Forge"}
      and tools == {14: "Arclight Spanner", 162: "Blacksmith Hammer"}, repr((stations, tools)))
unnamed = dict(client, station_names={1: "Anvil"})
check("a station the client cannot name is an error",
      raises(lambda: gen.apply_requirements({2657: {"skill": [186]}}, unnamed)))
noname = dict(client, tool_names={162: "Blacksmith Hammer", 14: ""})
check("  and so is a tool with an empty name",
      raises(lambda: gen.apply_requirements({3956: {"skill": [202]}}, noname)))

lua = gen.render_lua(needs, "test", stations, tools)
check("the Lua row carries station and tools after the reagents",
      "[3955]={skill={202},station=1,tools={162,14}}," in lua, lua)
check("  and toolitems", "[818]={skill={185},toolitems={4471}}," in lua, lua)
check("the names are tables of their own",
      'stations = {[1]="Anvil",[3]="Forge"},' in lua and 'tools = {[14]="Arclight Spanner",[162]="Blacksmith Hammer"},' in lua,
      lua)
check("  which --check never reads as recipes", sorted(gen.recipes_in_lua(lua)) == sorted(needs))
check("no names still renders both tables", "stations = {}," in gen.render_lua({}, "t") and "tools = {}," in gen.render_lua({}, "t"))
# RecipeNames.lua (#697): the plugin's names, the library giving ids only.
names = gen.render_names(stations, tools)
check("RecipeNames.lua holds both name tables",
      'AltStableRecipeNames = {\nstations = {[1]="Anvil",[3]="Forge"},\ntools = {[14]="Arclight Spanner",[162]="Blacksmith Hammer"},\n}\n' in names, names)
check("  and empty ones when there are none", "stations = {},\ntools = {}," in gen.render_names({}, {}))
check("the default --names-out is the plugin's", os.path.normpath(gen.NAMES_OUT).endswith(os.path.join("Plugins", "Professions", "RecipeNames.lua")))
check("the output still loads: the closing brace after the names", lua.endswith("tools = {[14]=\"Arclight Spanner\",[162]=\"Blacksmith Hammer\"},\n}\n"))

# The TSV LibForeverRecipes reads (its #7): the three headers always, digits and
# single spaces, an empty cell for none - never 0.
nrows = {r["id"]: r for r in gen.reference_rows(needs, {})}
check("the TSV's station is one id", nrows[2657]["station"] == "3" and nrows[2657]["tools"] == "")
check("  its tools space-separated, the client's order", nrows[3955]["tools"] == "162 14")
check("  its tool items too", nrows[818]["toolitems"] == "4471" and nrows[818]["station"] == "")
bare = gen.render_reference_tsv(gen.reference_rows({5: {"skill": [171]}}, {}))
head, row = bare.splitlines()
check("the headers are there with every cell empty",
      head.split("\t")[9:12] == ["station", "tools", "toolitems"], head)
check("  and the cells are empty, not 0", row.split("\t")[9:12] == ["", "", ""], repr(row))
# ilearn and cd (AltStable#697, LibForeverRecipes#20): before `name`, which stays last.
check("ilearn and cd come before the name", head.split("\t")[12:] == ["ilearn", "cd", "name"], head)
check("  empty for none", row.split("\t")[12:14] == ["", ""], repr(row))
lrows = {r["id"]: r for r in gen.reference_rows({
    7: {"skill": [171], "learn": 275, "ilearn": [[13477, 280], [13478, 290]], "cd": "Iron to Gold"},
    8: {"skill": [197], "cd": "Mooncloth"}}, {})}
check("  ilearn as item:rank pairs, the generator's order", lrows[7]["ilearn"] == "13477:280 13478:290", lrows[7]["ilearn"])
check("  cd as its label, spaces kept", lrows[7]["cd"] == "Iron to Gold" and lrows[8]["cd"] == "Mooncloth")
check("  a cooldown with no ilearn", lrows[8]["ilearn"] == "")
lhead, *lbody = gen.render_reference_tsv(list(lrows.values())).splitlines()
check("  and the row keeps one cell per header", all(len(b.split("\t")) == len(lhead.split("\t")) for b in lbody))

# Server hotfixes (#668): the shared tool's answer picks each table's file. On
# 1.60.1.71346 a hotfix cut 217 recipes' reagent counts with no new build; here the
# hotfix file halves 1250794's first reagent and leaves 2329 alone.
hot = tempfile.mkdtemp()
write_client_db(hot, "1.60.1.70532")
hotdir = tempfile.mkdtemp()
hotfile = os.path.join(hotdir, "forever-spellreagents-1.60.1.70532-hotfix-114992.csv")
with open(hotfile, "w", encoding="utf-8") as f:
    f.write("\n".join([SR_HEADER, SR_ROWS[0],
                       "36428,1250794,3355,785,3371,0,0,0,0,0,1,1,1,0,0,0,0,0" + ",0" * 16]) + "\n")


def answers(build="1.60.1.70532", **outcome):
    """A stand-in for wago_hotfix: `outcome` per table, else unchanged."""
    asked = []

    def lookup(table, asked_build=None):
        asked.append(table)
        lookup.builds.append(asked_build)
        o = outcome.get(table, "unchanged")
        return {"table": table, "build": build, "outcome": o, "push": 114992 if o == "changed" else 114294,
                "path": hotfile if o == "changed" else os.path.join(hot, "forever-%s-%s.csv" % (table, build))}
    lookup.asked = asked
    lookup.builds = []
    return lookup


changed = answers(spellreagents="changed")
hclient = gen.load_client(hot, lambda m: None, hotfixes=changed)
check("a changed table is read from its hotfix file",
      hclient["reagents"][1250794] == [[3355, 1], [785, 1], [3371, 1]], repr(hclient["reagents"].get(1250794)))
check("  a row the hotfix leaves alone is as before",
      hclient["reagents"][2329] == [[2449, 1], [765, 1], [3371, 1]], repr(hclient["reagents"].get(2329)))
check("  and the run names the push it read", hclient["hotfixes"] == {"spellreagents": 114992},
      repr(hclient["hotfixes"]))
check("the lookup is asked for the selected build", set(changed.builds) == {"1.60.1.70532"}, repr(set(changed.builds)))
# A store holding both builds' records (Codex on #671): each build gets its own file.
older, newer = os.path.join(hot, "older-sr.csv"), os.path.join(hot, "newer-sr.csv")


def two_builds(table, asked_build):
    store = {"1.60.1.71346": older, "1.60.1.71427": newer}
    if table == "spellreagents":
        return {"table": table, "build": asked_build, "outcome": "changed", "push": 114992,
                "path": store[asked_build], "cacheWritten": "2026-12-14 09:24:32"}
    return {"table": table, "build": asked_build, "outcome": "unchanged"}


for pinned, want in (("1.60.1.71346", older), ("1.60.1.71427", newer)):
    got, _, _ = gen.hotfix_paths(pinned, {"spellreagents": "build.csv"}, two_builds)
    check("a store with 71346 and 71427: a run at %s reads that build's file" % pinned,
          got["spellreagents"] == want, repr(got.get("spellreagents")))
check("every client table is asked about, not only SpellReagents",
      sorted(changed.asked) == sorted(gen.CLIENT_TABLES), repr(changed.asked))
plain = gen.load_client(hot, lambda m: None)
quiet = gen.load_client(hot, lambda m: None, hotfixes=answers())
check("no table changed reads the build files, as without hotfixes",
      quiet["reagents"] == plain["reagents"] and quiet["hotfixes"] == {}, repr(quiet["hotfixes"]))
check("without a lookup nothing is hotfixed", plain["hotfixes"] == {})
unchecked = error_of(lambda: gen.load_client(hot, lambda m: None, hotfixes=answers(itemsparse="unchecked")))
check("a table no hotfix check looked at is an error, not a run that may miss one",
      unchecked is not None and "itemsparse" in unchecked and "hotfixes itemsparse --build 1.60.1.70532" in unchecked,
      repr(unchecked))
other = error_of(lambda: gen.load_client(hot, lambda m: None, hotfixes=answers(build="1.60.1.71427")))
check("an answer for another build is an error, not another build's file",
      other is not None and "1.60.1.71427" in other, repr(other))
check("an outcome the tool doesn't document is an error",
      raises(lambda: gen.load_client(hot, lambda m: None, hotfixes=answers(spellreagents="maybe"))))
# A hotfix that takes a reagent away sets its count to 0 and keeps the item (#668:
# Pristine Circlet, 1257400, lost its Greater Astral Essence on 1.60.1.71346).
zrows = [{"SpellID": "1257400", "Reagent_0": "4305", "ReagentCount_0": "6",
          "Reagent_1": "11082", "ReagentCount_1": "0", "Reagent_2": "2842", "ReagentCount_2": "1"},
         {"SpellID": "403919", "Reagent_0": "6260", "ReagentCount_0": "0"}]
zeroed = set()
zr = gen.spell_reagents(zrows, zeroed)
check("a reagent with no count beside counted ones is left out",
      zr[1257400] == [[4305, 6], [2842, 1]], repr(zr.get(1257400)))
check("  and its spell is named", zeroed == {1257400}, repr(zeroed))
check("a row with no counted reagent at all is still kept as None", 403919 in zr and zr[403919] is None,
      repr(zr.get(403919)))
check("  and is not 'left out'", 403919 not in zeroed)
check("the shared store reads hotfixes", gen.hotfix_lookup(gen.CLIENT_DB) is gen.wago_hotfix)
check("  unless --no-hotfixes", gen.hotfix_lookup(gen.CLIENT_DB, True) is None)
check("another --client-db reads its build files alone", gen.hotfix_lookup(hot) is None)
check("  the error says the tool answered for another build than asked",
      other is not None and "asked for 1.60.1.70532" in other, repr(other))
check("  the unchecked error names --cache for another build's check",
      unchecked is not None and "--cache" in unchecked, repr(unchecked))
class WhereRan:
    def __init__(self, stdout, stderr=""):
        self.stdout, self.stderr = stdout, stderr


def fake_where(results, argv_seen=None):
    def run(argv, **kw):
        if argv_seen is not None:
            argv_seen.append(argv)
        return WhereRan(json.dumps({"ok": True, "results": results}))
    return run


wargs = []
wh = gen.wago_hotfix("spellreagents", "1.60.1.71346", fake_where([{"build": "1.60.1.71346", "outcome": "unchanged"}], wargs))
check("wago_hotfix asks where for the selected build",
      wargs and wargs[0][3:] == ["where", "spellreagents", "--hotfix", "--build", "1.60.1.71346"], repr(wargs))
check("  and gives its first answer", wh == {"build": "1.60.1.71346", "outcome": "unchanged"}, repr(wh))
none = error_of(lambda: gen.wago_hotfix("spellreagents", "1.60.1.1", fake_where([])))
check("  no answer at that build is an error saying so", none is not None and "at that build" in none, repr(none))
check("  no JSON is an error", raises(lambda: gen.wago_hotfix("x", "1.60.1.1", lambda argv, **kw: WhereRan("oops", "trace"))))

# Codex on #671: the hotfix check runs again before `where`, so the index answers
# from the client's cache as it is now. And the header says what was read.
order = []


def refresher(build, log):
    order.append(("refresh", build))


def ordered(table, build):
    order.append(("where", table))
    return answers()(table, build)


rclient = gen.load_client(hot, lambda m: None, hotfixes=ordered, refresh=refresher)
check("the hotfix check runs again before the first where", order[:2] == [("refresh", "1.60.1.70532"),
                                                                       ("where", gen.CLIENT_TABLES[0])], repr(order[:2]))
check("  once", sum(1 for o in order if o[0] == "refresh") == 1)
check("  and the client says hotfixes were read", rclient["hotfixed"] is True)
order[:] = []
check("without a lookup nothing is refreshed, and the client says so",
      gen.load_client(hot, lambda m: None, refresh=refresher)["hotfixed"] is False and order == [], repr(order))


class Ran:
    def __init__(self, stdout, stderr=""):
        self.stdout, self.stderr = stdout, stderr


def fake_run(results, argv_seen=None):
    def run(argv, **kw):
        if argv_seen is not None:
            argv_seen.append(argv)
        return Ran(json.dumps({"ok": True, "results": results}))
    return run


def cache_says(build_number, **outcome):
    return [{"table": t, "cacheBuild": build_number, "cacheWritten": "2026-12-15 00:08:01",
             "outcome": outcome.get(t, "unchanged"), "error": "boom" if outcome.get(t) == "error" else None}
            for t in gen.CLIENT_TABLES]


logged, argvs = [], []
at71427 = lambda: ("71427", "2026-12-15 00:08:01")
gen.refresh_hotfixes("1.60.1.71427", logged.append, fake_run(cache_says(71427, spellreagents="changed"), argvs),
                     cache=at71427)
check("refresh_hotfixes checks every client table, at the selected build only",
      argvs and argvs[0][3:] == ["hotfixes"] + list(gen.CLIENT_TABLES) + ["--build", "1.60.1.71427"],
      repr(argvs[0][3:] if argvs else None))
check("  and logs the cache it read", any("checked again" in m and "2026-12-15 00:08:01" in m for m in logged),
      repr(logged))
logged, argvs = [], []
gen.refresh_hotfixes("1.60.1.71346", logged.append, fake_run(cache_says(71427), argvs), cache=at71427)
check("a cache at another build: the tool is not run at all (it would refresh that build)", argvs == [], repr(argvs))
check("  and the log says the hotfixes are as last checked",
      any("as last checked" in m and "71427" in m for m in logged), repr(logged))
check("no client cache is an error naming --no-hotfixes",
      "--no-hotfixes" in (error_of(lambda: gen.refresh_hotfixes("1.60.1.71427", lambda m: None, fake_run([]),
                                                                  cache=lambda: None)) or ""))
bad = error_of(lambda: gen.refresh_hotfixes("1.60.1.71427", lambda m: None,
                                            fake_run(cache_says(71427, itemsparse="error")), cache=at71427))
check("a check that fails at the selected build is an error", bad is not None and "itemsparse" in bad, repr(bad))
check("no answer from the tool is an error",
      raises(lambda: gen.refresh_hotfixes("1.60.1.71427", lambda m: None, lambda argv, **kw: Ran("not json", "trace"),
                                          cache=at71427)))
check("no result at all is an error",
      raises(lambda: gen.refresh_hotfixes("1.60.1.71427", lambda m: None, fake_run([]), cache=at71427)))

# The cache's header and time, read only.
import re
import struct
cdir = tempfile.mkdtemp()
cfile = os.path.join(cdir, "DBCache.bin")
with open(cfile, "wb") as f:
    f.write(b"XFTH" + struct.pack("<II", 9, 71427) + bytes(40))
st = gen.cache_state(cfile)
check("cache_state reads the build from the header", st is not None and st[0] == "71427", repr(st))
check("  and the write time as wago.py records it",
      st is not None and re.match(r"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$", st[1]) is not None, repr(st))
with open(cfile, "wb") as f:
    f.write(b"NOPE" + bytes(40))
check("  not a DBCache: None", gen.cache_state(cfile) is None)
check("  no file: None", gen.cache_state(os.path.join(cdir, "missing.bin")) is None)

# --check compares instead of refreshing (Codex on #671).
stale = error_of(lambda: gen.hotfixes_fresh("1.60.1.71427", "2026-12-15 00:08:01", lambda m: None,
                                            cache=lambda: ("71427", "2026-12-15 09:00:00")))
check("--check: a cache newer than the last check is an error naming the refresh",
      stale is not None and "hotfixes" in stale and "--build 1.60.1.71427" in stale, repr(stale))
check("  as is a check never recorded",
      raises(lambda: gen.hotfixes_fresh("1.60.1.71427", None, lambda m: None, cache=at71427)))
logged = []
gen.hotfixes_fresh("1.60.1.71427", "2026-12-15 00:08:01", logged.append, cache=at71427)
check("  the cache as last checked passes", any("as it is" in m for m in logged), repr(logged))
logged = []
gen.hotfixes_fresh("1.60.1.71346", "2026-12-14 09:24:32", logged.append, cache=at71427)
check("  a cache at another build: the check stands", any("as last checked" in m for m in logged), repr(logged))
check("  no cache at all: the check stands",
      not raises(lambda: gen.hotfixes_fresh("1.60.1.71427", "2026-12-15 00:08:01", lambda m: None,
                                            cache=lambda: None)))


def stamped(table, build):
    a = answers()(table, build)
    a["cacheWritten"] = "2026-12-15 00:08:01" if table != "itemsparse" else "2026-12-14 09:24:32"
    return a


check("load_client keeps the oldest check's time",
      gen.load_client(hot, lambda m: None, hotfixes=stamped)["hotfixes_checked"] == "2026-12-14 09:24:32")

# main(): --check runs no refresh, only the comparison; a run refreshes.
calls = []
saved = gen.hotfix_lookup, gen.refresh_hotfixes, gen.hotfixes_fresh, gen.build, gen.SOURCE_KEEP
cbuild = gen.client_tables(cdb)[0]
gen.hotfix_lookup = lambda client_db, no=False: (lambda t, b: {"table": t, "build": b, "outcome": "unchanged",
                                                          "cacheWritten": "2026-12-15 00:08:01"})
gen.refresh_hotfixes = lambda build, log: calls.append(("refresh", build))
gen.hotfixes_fresh = lambda build, checked, log: calls.append(("fresh", build, checked))
def main_build(log, meta=None, teaches=None):
    built = {k: dict(v) for k, v in main_recipes.items()}
    built[818] = {"skill": [185], "learn": 25}   # the old Basic Campfire, as Wowhead lists it (#725)
    return built


gen.build = main_build
gen.SOURCE_KEEP = {}
mtmp = tempfile.mkdtemp()
mout = os.path.join(mtmp, "RecipeData.lua")
check_calls = None
try:
    old_stdout, sys.stdout = sys.stdout, open(os.devnull, "w")
    try:
        gen.main(["--check", "--out", mout, "--reference", "", "--client-db", cdb])
        check_calls = list(calls)
        calls[:] = []
        gen.main(["--out", mout, "--reference", "", "--client-db", cdb])
    finally:
        sys.stdout = old_stdout
finally:
    gen.hotfix_lookup, gen.refresh_hotfixes, gen.hotfixes_fresh, gen.build, gen.SOURCE_KEEP = saved
check("main --check: no refresh, the comparison only",
      check_calls == [("fresh", cbuild, "2026-12-15 00:08:01")], repr(check_calls))
check("main without --check: the refresh, no comparison", calls == [("refresh", cbuild)], repr(calls))
with open(mout, encoding="utf-8") as f:
    mtext = f.read()
check("main leaves out a recipe the client files under no category (#725)",
      "[818]=" not in mtext and "[2329]=" in mtext, mtext[-300:])

applied = "with Blizzard's server hotfixes applied (#668)"
check("the header claims the hotfixes only when they were read",
      applied in gen.render_lua({}, "t", hotfixed=True) and applied not in gen.render_lua({}, "t"))
check("  and says when it is the build files alone", "the build files alone: no server hotfixes" in gen.render_lua({}, "t"))

print("test_recipedata: %d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
