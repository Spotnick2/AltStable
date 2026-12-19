#!/usr/bin/env python
r"""Generate the Professions plugin's recipe data from Wowhead's Forever database (#14).

The client can list a profession's recipes only while that profession's window is
open (measured on 1.60.1.70124, docs/forever-api-notes.md, Professions). It cannot
say which ITEM teaches a recipe, where a recipe comes from, or what the skill
thresholds are for an alt who is not logged in. Wowhead can, and its Forever pages
embed the whole list as JSON. This turns those pages into a Lua table.

Facts only: spell and item IDs and numbers. No names - the client resolves those
at runtime, in the player's own language, and a rename cannot leave them stale.

    python Tools/RecipeData/gen-recipes.py              # write RecipeData.lua and RecipeNames.lua
    python Tools/RecipeData/gen-recipes.py --check      # compare with the committed files, write nothing

Since #697 the addon reads its recipes from LibForeverRecipes-1.0, which is built
from the TSV this writes (below). Tools/RecipeData/RecipeData.lua is no longer
shipped: it is the committed record of the run, which --check and the source-loss
check compare with, and which tests/test_recipelib.lua compares the pinned library
with, field by field. The plugin ships Plugins/Professions/RecipeNames.lua, the
station and tool names (the library keeps their ids only).

A run also writes a human-readable copy - names included, one table per profession -
to C:\Projects\WoW\References\Forever\recipes\forever-recipes-<snapshot date>.md/.tsv, beside the API
dumps and the consumables list (--reference DIR to put it elsewhere, '' to skip).

Run by the owner, never by CI (tests/test_recipedata.py covers the parsing with
fixtures). It reads nothing from the network. The 22 Wowhead pages (PROFESSIONS,
RECIPE_ITEM_PAGES and the Merchant's Favor page) come from the shared Wowhead tool's
store, where a page enters only by being saved from a browser and ingested
(`wowhead.py ingest <file or folder>`): the tool never requests an HTML page, and a
script gets a 403 on them anyway. The run logs the date each page was saved. To
refresh the list, save the pages again and ingest them; the URLs are BASE + each
page's path below. The pages were saved on 2026-09-29, then on 2026-12-10 (#664:
the old copies missed recipes Forever added since, Enchant Boots - Speed).

A new recipe can't go unnoticed until the next save (#664): every run compares
the client's crafting spells with the pages (client_gaps, below) and stops on one
the pages lack that NEVER_SHIPPED doesn't name. The reverse holds too: a recipe
the pages drop is not proof it never shipped (characters on Forever know Invoker's
Cord, which the 2026-12-10 pages left out), so KEEP holds such recipes' old records.

What the pages contain, measured 2026-09-29:
  * /forever/spells/professions/<slug> and /forever/spells/secondary-skills/<slug>
    carry `var listviewspells = [...]`: one record per spell with `id`, `skill`
    (a list of skill lines), `learnedat` (9999 when Wowhead does not know it),
    `colors` (the four difficulty thresholds), `creates` ([item, min, max], absent
    for an enchant), `reagents`, `source` (codes, below), `trainingcost`.
  * The wrong slug does not 404 - it returns a mixed listing capped at 1000 rows
    (cooking under professions/ did exactly that). Every page is therefore checked:
    fewer than 1000 rows, and every row's skill list contains the expected line.

Which ITEM teaches a recipe (for the recipe-item tooltips, #14):
  * The client knows: ItemXItemEffect joins each item to its ItemEffect rows, and
    the one with TriggerType 6 (learn) names the spell the item teaches. Every
    recipe item on the Wowhead listings is matched that way when the client has
    a row for it (Codex review of #634: name matching had left Pattern: Guardian
    Belt out, its name shared with a Season of Discovery spell, and swapped the
    two Spiritcaller patterns). An item whose spell isn't a recipe of the
    listing's profession gets no link, whatever its name says. What follows is
    the fallback, for an item the client has no learn row for.
  * The exact link is only on each spell's own page (/forever/spell=<id>), and
    fetching those one by one - about 2000 pages - got the generator a 403 from
    Wowhead after roughly 110 of them on 2026-09-29. A block is an answer: this
    tool does not retry, rotate or disguise itself around it.
  * So it reads the nine per-profession recipe-item listings instead
    (/forever/items/recipes/<slug>, where /forever/items=9.<subclass> leads) and
    matches each item to a recipe of THAT profession by name: "Recipe: Elixir
    of Lesser Agility" -> "Elixir of Lesser Agility", compared without case or
    punctuation. The item's own `skill` is not the recipe's requirement
    (usually 5 lower), so it does not take part. Measured on Alchemy: 128 of
    139 items match exactly one recipe; the rest are items for recipes Forever
    does not have (TBC leftovers, "UNUSED"), two recipes of one name, or a real
    recipe under a slightly different name - those are in ITEM_OVERRIDES, each
    checked by hand against both pages. An item that matches none or several
    gets NO link - a wrong "Known by" on a recipe someone is about to buy is
    worse than none.

Season of Discovery recipes (#267). Wowhead lists every recipe in the client data,
and the client still carries SoD's - 287 of them, which Forever does not offer
(Shifting Silver Breastplate, Razorspike Battleplate...). Nothing on Wowhead's
pages tells them apart (envChange says "unchanged", like any Vanilla recipe), but
the client does: it files each under a TradeSkillCategory named "SEASON OF
DISCOVERY". So the run also reads client tables from wago.tools, fetched with the
shared tool (the `wago-tools` skill), never by hand:

    python C:\Projects\WoW\References\Tools\Wago\wago.py get SkillLineAbility TradeSkillCategory SpellReagents SpellCooldowns SpellCategories ItemSparse SkillLine ItemEffect ItemXItemEffect SpellCastingRequirements SpellFocusObject SpellTotems TotemCategory

(SpellCooldowns and SpellCategories since #545: which recipes have a cooldown, and
which share one - see CATEGORY_LABELS. ItemSparse and SkillLine since #632: the
skill each recipe is learned at, below. ItemEffect and ItemXItemEffect since #634:
which item teaches which recipe, above. SpellCastingRequirements, SpellFocusObject,
SpellTotems and TotemCategory since #642: the station a recipe is made at (Anvil,
Loom, Alchemy Lab...) and the tools it needs, with their English names.)

It saves them as forever-<table lowercase>-<build>.csv in
C:\Projects\WoW\References\Forever\db (--client-db DIR); the newest build that has
all of them is used, or --client-build's, which must have all of them. After a new client
build, get them again at that build (--build) and rerun with --client-build. A recipe goes when every row the client has for it is in such a
category. One that the client does not list at all stays: no row is no evidence.
The drop comes after the recipe items are linked, so an SoD recipe still makes a
same-named item ambiguous instead of handing it to its namesake.

So does a recipe every row of which has no category at all (TradeSkillCategoryID
0; #725): the profession window never lists it. On 1.60.1.71542 those are the
profession abilities Wowhead files among the recipes (Disenchant, Find Fish, the
Engineering, Mining and Herb Gathering spells) and two the client no longer
teaches: the old Basic Campfire (818; 1229737 is the one taught) and Smelt
Obsidian-Infused Thorium Bar (1213638, learned at 315, past Forever's cap). Of
the client's 2,665 profession spells, 125 have no category, and only those two
have reagents; every other recipe in the TSV has one.

Server hotfixes (#668). Blizzard changes table rows without a new build: on
1.60.1.71346 a hotfix cut 26 Alchemy recipes' reagents (Flask of the Titans 30 + 10
-> 20 + 6) and 191 others', and the build's SpellReagents still had the old ones.
The client keeps the hotfixes in its DBCache.bin, and the shared tool turns them
into a table of their own (wow-dev-tools#157):

    python C:\Projects\WoW\References\Tools\Wago\wago.py hotfixes <the tables above> --build <build>

The run does that itself first, for every table, when the client's cache is at
the selected build (Codex on #671: the last check can be older than the cache);
at another build it doesn't run the tool, and says the hotfixes are as last
checked. --check writes nothing, so it runs no check: it compares the cache's
write time with the last check's and stops, naming the command, when the cache is
newer. Then, for each table,
it asks `wago.py where <table> --hotfix --build <build>` which file to read,
and reads that: the hotfix file where a hotfix changed the table, else the build
file. Never a path of its own making: the hotfix files move with each cache
snapshot. A table no hotfix check has looked at, at this build, or an answer for
another build, is an error, since the run would then quietly miss a server change.
--no-hotfixes reads the build files alone; so does a --client-db other than the
shared store, and the file's header then says so. `where` is asked for the
selected build (--build, wow-dev-tools#159), so --client-build with an older
build reads that build's hotfixes.

Reagents (#268) come from the client's SpellReagents, in its order. Wowhead's
listing carries them too, and is the fallback for a recipe the table lacks (27 on
1.60.1.70532). Where both have a recipe they agreed on every one (2177); a
disagreement is logged, and the client's wins.

The skill to learn a recipe, and its colours (#632). Wowhead's `learnedat` is
Classic's number, and Forever lowered many: Pattern: Runecloth Bag says "Requires
Tailoring (215)", on Wowhead's own tooltip too, while its spell's `learnedat` is
260. On 1.60.1.71309, 1,095 of 1,588 recipe items asked for less than
`learnedat`. So the client's tables win where they have the number:
  * A recipe a character learns by itself (SkillLineAbility AcquireMethod 1:
    Charred Wolf Meat, Linen Bandage) is learned at its MinSkillLineRank, 1 for
    all 63 on 1.60.1.71346, whatever Wowhead says (45 for Charred Wolf Meat on
    the 2026-12-10 pages; Codex review of #665).
  * A recipe an item teaches is learned at the item's ItemSparse
    RequiredSkillRank (the lowest, when two items teach it): the number the game
    checks. The item's RequiredSkill must be the recipe's line or one under it
    (First Aid's items name 2942, a child of 129).
  * The colours come from SkillLineAbility where its row has them (a 0 there is
    "none"): yellow TrivialSkillLineRankLow, grey TrivialSkillLineRankHigh, green
    their midpoint rounded down. On the 1,770 recipes where Wowhead and the
    client agreed on yellow and grey, green was that midpoint every time.
    Orange is where the recipe is learned.
  * A recipe no item teaches (a trainer's, mostly) has no client number: Wowhead's
    stays, but never above the client's yellow. When a trainer teaches it as well
    as an item, it is learned at the lower of the two: Formula: Imbue Cloak -
    Protection teaches Enchant Cloak - Minor Protection (7771) at 90, which the
    trainer teaches at 70. None of those 1,770 was learned
    above its yellow, and 143 itemless recipes had `learnedat` past it (Coarse
    Sharpening Stone: 65, when the client makes it grey at 55).

Merchant's Favor (#270). Forever's profession quartermasters sell recipes for its
currency 3402, and which ones is on Wowhead's currency page alone ("Currency for",
with each item's price): the client's ItemExtendedCost holds the prices but not
which item each belongs to, and the item listings carry no cost. That page is
served only as HTML, so the owner saves it and the shared Wowhead tool ingests it:

    python C:\Projects\WoW\References\Tools\Wowhead\wowhead.py ingest "<saved page>.html"

This reads it from the tool's store (`wowhead.py list`, offline), links its recipe
items to recipes exactly as a listing's (by name, ITEM_OVERRIDES first - which also
picks up an item newer than the listings), and writes each recipe's price as
`favor` (the lowest, when two items teach it). A missing page fails the run: a
rerun must not quietly drop every price.

Wowhead source codes seen on these pages (kept as numbers; the plugin labels the
ones it knows and shows anything else as "other"):
  1 crafted  2 drop  3 pvp  4 quest  5 vendor  6 trainer  7 discovery
  16 fished  21 pickpocketed
"""

import argparse
import csv
import json
import os
import re
import struct
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "RecipeData.lua")
NAMES_OUT = os.path.join(HERE, "..", "..", "Plugins", "Professions", "RecipeNames.lua")
REFERENCES = r"C:\Projects\WoW\References\Forever\recipes"
CLIENT_DB = r"C:\Projects\WoW\References\Forever\db"
WAGO_TOOL = r"C:\Projects\WoW\References\Tools\Wago\wago.py"
# The client's hotfix cache, the one `wago.py hotfixes` reads by default. The
# generator reads only its header (the build) and its write time, never its rows.
CLIENT_CACHE = r"C:\Program Files (x86)\World of Warcraft\_forever_\Cache\ADB\enUS\DBCache.bin"   # wow-dev-tools: where --hotfix for a given build
SEASON_CATEGORY = "SEASON OF DISCOVERY"
WOWHEAD_TOOL = r"C:\Projects\WoW\References\Tools\Wowhead\wowhead.py"
FAVOR_CURRENCY = 3402
FAVOR_URL = "https://www.wowhead.com/forever/currency=3402/merchants-favor"
BASE = "https://www.wowhead.com/forever"
LISTVIEW_CAP = 1000

# (page path, skill line). Jewelcrafting does not exist on Forever. The gathering
# professions are here because Forever gave them recipes (Skinning: Camp Chair).
PROFESSIONS = [
    ("professions/alchemy", 171),
    ("professions/blacksmithing", 164),
    ("professions/enchanting", 333),
    ("professions/engineering", 202),
    ("professions/herbalism", 182),
    ("professions/leatherworking", 165),
    ("professions/mining", 186),
    ("professions/skinning", 393),
    ("professions/tailoring", 197),
    ("secondary-skills/cooking", 185),
    ("secondary-skills/first-aid", 129),
    ("secondary-skills/fishing", 356),
]


PROFESSION_NAMES = {line: path.split("/")[1].replace("-", " ").title() for path, line in PROFESSIONS}

# Recipe items (item class 9) by subclass, and the skill line each belongs to.
# Mining, Herbalism and Skinning have no recipe items.
RECIPE_ITEM_PAGES = [
    (1, 165), (2, 197), (3, 202), (4, 164), (5, 185), (6, 171), (7, 129), (8, 333), (9, 356),
]
# Where /forever/items=9.<subclass> leads: the URL the saved page carries, and so
# the one the Wowhead tool's store files it under.
RECIPE_ITEM_SLUGS = {
    1: "leatherworking", 2: "tailoring", 3: "engineering", 4: "blacksmithing", 5: "cooking",
    6: "alchemy", 7: "first-aid", 8: "enchanting", 9: "fishing",
}
RECIPE_CLASS = 9

# Recipe items whose name is not their recipe's, checked by hand against both
# Wowhead pages (2026-09-30; review of #133). Each must still exist, on the
# right profession's listing, or the run fails - an override that silently
# stopped matching would be a link to nothing.
ITEM_OVERRIDES = {
    20012: 24366,    # Recipe: Greater Dreamless Sleep -> Greater Dreamless Sleep Potion
    17062: 20916,    # Recipe: Mithril Head Trout -> Mithril Headed Trout
    18654: 23096,    # Schematic: Gnomish Alarm-O-Bot -> Alarm-O-Bot
    21737: 26443,    # Schematic: Cluster Launcher -> Firework Cluster Launcher
    19447: 23802,    # Formula: Enchant Bracer - Healing -> Enchant Bracer - Healing Power
    3832: 3453,      # Recipe: Elixir of Detect Lesser Invisibility -> Draught of ...
    6211: 3188,      # Recipe: Elixir of Ogre's Strength -> Elixir of Ogre Strength
    251433: 1252330, # Plans: Officer's Wristguard -> Officer's Wristguards
    251434: 1252331, # Plans: Sentinel's Wristguard -> Sentinel's Wristguards
    251435: 1252332, # Plans: Warder's Wristguard -> Warder's Wristguards
    251436: 1252333, # Plans: Prefect's Wristguard -> Prefect's Wristguards
    # Sold for Merchant's Favor (#270, 2026-11-14): Season of Discovery's Lesser
    # Arcane Elixir (439960, dropped later) shares the name; Forever's is the
    # vendor one at 125.
    250378: 1250791, # Recipe: Lesser Arcane Elixir -> Lesser Arcane Elixir (Forever's)
}
_ITEM_PREFIX = re.compile(r"^(recipe|pattern|plans|schematic|formula|manual|design|blueprint)\s*:\s*", re.I)
SOURCE_LABELS = {1: "crafted", 2: "drop", 3: "pvp", 4: "quest", 5: "vendor", 6: "trainer",
                 7: "discovery", 16: "fished", 21: "pickpocketed"}


class DataError(Exception):
    pass


# ---------------------------------------------------------------------------
# Parsing Wowhead's embedded JavaScript
# ---------------------------------------------------------------------------

def _string_end(text, i):
    """Index just past the string literal that starts at text[i] (a quote)."""
    quote = text[i]
    i += 1
    while i < len(text):
        c = text[i]
        if c == "\\":
            i += 2
            continue
        if c == quote:
            return i + 1
        i += 1
    raise DataError("unterminated string literal")


def extract_array(text, start):
    """The balanced [...] beginning at or after `start`, skipping brackets in strings."""
    i = text.index("[", start)
    begin, depth = i, 0
    while i < len(text):
        c = text[i]
        if c in "\"'":
            i = _string_end(text, i)
            continue
        if c in "[{":
            depth += 1
        elif c in "]}":
            depth -= 1
            if depth == 0:
                return text[begin:i + 1]
        i += 1
    raise DataError("unbalanced array")


_KEY = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
_COLON = re.compile(r"\s*:")


def js_to_json(js):
    """Quote bare object keys, outside strings only. Anything else non-JSON fails in json.loads.

    Wowhead writes most keys quoted and a few bare (`quality:-1`, `firstseenpatch: 0`).
    A regex over the whole text would also rewrite `"a,b:c"` inside a name, which is
    why this walks the text instead.
    """
    out, i, n = [], 0, len(js)
    last = ""  # last non-space character emitted
    while i < n:
        c = js[i]
        if c == '"':
            j = _string_end(js, i)
            out.append(js[i:j])
            last = '"'
            i = j
            continue
        if c == "'":
            raise DataError("single-quoted string in data")
        if c.isspace():
            out.append(c)
            i += 1
            continue
        m = _KEY.match(js, i)
        if m:
            word = m.group(0)
            if last in "{," and _COLON.match(js, m.end()):
                out.append('"%s"' % word)
            else:
                out.append(word)
            last = word[-1]
            i = m.end()
            continue
        out.append(c)
        last = c
        i += 1
    return "".join(out)


def _loads(js, what):
    try:
        return json.loads(js_to_json(js))
    except ValueError as e:
        raise DataError("%s is not plain data: %s" % (what, e))


def parse_listview_var(html, var):
    """`var <var> = [...];` -> list of dicts."""
    m = re.search(r"var %s\s*=\s*\[" % re.escape(var), html)
    if not m:
        raise DataError("no `var %s` on the page" % var)
    return _loads(extract_array(html, m.end() - 1), var)


# ---------------------------------------------------------------------------
# Turning records into the plugin's data
# ---------------------------------------------------------------------------

def is_profession_spell(rec):
    """The profession's own spells, which are not recipes: its ranks (Apprentice ..
    Artisan), specialisations (Dragonscale Leatherworking) and abilities (Find
    Herbs, Smelting, Tanning, Bait and Tackle).

    What they share is making nothing from nothing: no reagents, no product, no
    difficulty thresholds. Every one of the 112 such records on the 12 pages
    (2026-09-29) is one of those, and no recipe is.

    Two tests that look right and are not (reviews of #130):
      * `learnedat == 9999` - it catches Apprentice and the specialisations, but
        also 28 new Forever recipes WITH reagents (the "Adaptive" armour sets,
        Sludge Suppressor, Cleansing Stew) whose requirement is simply unknown;
      * `rank` - Forever's Camping recipes carry "Tier 1".."Tier 3".
    """
    return not rec.get("reagents") and not rec.get("creates") and not rec.get("colors")


def recipe_from_record(rec):
    """One listviewspells record -> the fields the plugin keeps, or None for a profession spell.

    `learn` is left out when Wowhead's value is its 9999 placeholder: the
    requirement is unknown, which is not the same as none.
    """
    if is_profession_spell(rec):
        return None
    skills = rec.get("skill") or []
    if not skills:
        raise DataError("spell %s has no skill line" % rec.get("id"))
    out = {"skill": sorted(skills)}
    learn = int(rec.get("learnedat") or 0)
    if learn != 9999:
        out["learn"] = learn
    colors = rec.get("colors")
    if colors:
        out["colors"] = [int(c) for c in colors]
    creates = rec.get("creates")
    if creates:
        out["makes"] = int(creates[0])
    src = rec.get("source")
    if src:
        out["src"] = sorted(int(s) for s in src)
    # Wowhead's, as served: the fallback for a recipe the client's SpellReagents
    # lacks (apply_reagents replaces it with the client's where it can).
    reagents = rec.get("reagents")
    if reagents:
        out["reagents"] = [[int(item), int(n)] for item, n in reagents]
    return out


def match_name(name):
    """A recipe's or recipe item's name, comparable: no "Recipe:"-style prefix,
    no case, no punctuation. "Transmute: Iron to Gold" and "Recipe: Transmute
    Iron to Gold" meet here."""
    n = _ITEM_PREFIX.sub("", name or "").lower()
    # An apostrophe goes, not becomes a gap: "Enchanter's" is "enchanters".
    n = n.replace("'", "").replace("\u2019", "")
    return re.sub(r"[^a-z0-9]+", " ", n).strip()


def check_item_page(records, subclass, path):
    """A recipe-item listing must be recipe items of the expected profession."""
    if not records:
        raise DataError("%s: no rows" % path)
    if len(records) >= LISTVIEW_CAP:
        raise DataError("%s: %d rows - Wowhead's cap" % (path, len(records)))
    foreign = [r.get("id") for r in records
               if r.get("classs") != RECIPE_CLASS or r.get("subclass") != subclass]
    # The spell pages' rule: a couple of strays, never half the page - however
    # small (the Fishing listing has three rows).
    if len(foreign) > max(2, len(records) // 20) or len(foreign) * 2 >= len(records):
        raise DataError("%s: %d of %d rows are not class 9.%d - wrong page?"
                        % (path, len(foreign), len(records), subclass))


def _link(r, item):
    r["items"] = sorted(set(r.get("items", [])) | {item})


def link_items(recipes, names, items, skill_line, subclass=None, overrides=None, teaches=None):
    """Attach each recipe item of one profession to the one recipe of that
    profession it teaches. Returns (linked, unmatched, ambiguous). `teaches`
    (item -> spell, the client's) decides first: its spell, when that is a recipe
    of this profession, else no link - an override that disagrees with it is an
    error. Without a client row, `overrides` (item -> recipe) and then the name
    decide. An item that matches none or several is left out: no link beats a
    wrong one. Only items of this profession's subclass are considered - a stray
    from another profession's listing must not link to a same-named recipe here
    (review of #133)."""
    by_name = {}
    for sid, r in recipes.items():
        if skill_line in r["skill"] and names.get(sid):
            by_name.setdefault(match_name(names[sid]), []).append(sid)
    linked = unmatched = ambiguous = 0
    for it in items:
        if it.get("classs") != RECIPE_CLASS:
            continue
        if subclass is not None and it.get("subclass") != subclass:
            continue
        taught = (teaches or {}).get(int(it["id"]))
        if taught is not None:
            forced = (overrides or {}).get(int(it["id"]))
            if forced is not None and forced != taught:
                raise DataError("override %d -> %d: the client says it teaches %d" % (it["id"], forced, taught))
            r = recipes.get(taught)
            if r is not None and skill_line in r["skill"]:
                _link(r, int(it["id"]))
                linked += 1
            else:
                unmatched += 1
            continue
        forced = (overrides or {}).get(int(it["id"]))
        if forced is not None:
            r = recipes.get(forced)
            if r is None or skill_line not in r["skill"]:
                raise DataError("override %d -> %d: no such recipe on skill %d" % (it["id"], forced, skill_line))
            _link(r, int(it["id"]))
            linked += 1
            continue
        cands = by_name.get(match_name(it.get("name")), [])
        if len(cands) == 1:
            _link(recipes[cands[0]], int(it["id"]))
            linked += 1
        elif cands:
            ambiguous += 1
        else:
            unmatched += 1
    return linked, unmatched, ambiguous


def favor_cost(row):
    """An item row's price in Merchant's Favor, or None. Wowhead's `cost` is a
    list of [money, [[currency, count], ...], [[item, count], ...]]."""
    for entry in row.get("cost") or []:
        currencies = entry[1] if isinstance(entry, list) and len(entry) > 1 else []
        for pair in currencies or []:
            if len(pair) == 2 and int(pair[0]) == FAVOR_CURRENCY:
                return int(pair[1])
    return None


def apply_favor(recipes, names, rows, teaches=None):
    """Price the recipes the Merchant's Favor page sells (#270). Its recipe items
    are linked as a listing's (one profession at a time, overrides first), then
    each recipe an item teaches gets `favor`, the lowest price when several do.
    Returns (priced items, unlinked item IDs)."""
    for subclass, skill_line in RECIPE_ITEM_PAGES:
        link_items(recipes, names, rows, skill_line, subclass, ITEM_OVERRIDES, teaches)
    by_item = {}
    for sid, r in recipes.items():
        for item in r.get("items", []):
            by_item.setdefault(item, []).append(sid)
    priced, unlinked = 0, []
    for row in rows:
        cost = favor_cost(row)
        if row.get("classs") != RECIPE_CLASS or cost is None:
            continue
        sids = by_item.get(int(row["id"]))
        if not sids:
            unlinked.append(int(row["id"]))
            continue
        for sid in sids:
            recipes[sid]["favor"] = min(recipes[sid].get("favor", cost), cost)
        priced += 1
    return priced, sorted(unlinked)


def store_page(url, listview, tool=WOWHEAD_TOOL, run=subprocess.run):
    """(rows, the date the page was saved) of one listview of a page in the shared
    Wowhead tool's store, whole rows (`--full`: the reference's change status is in
    `envChange`). A page never ingested fails the run: a missing page would drop
    its recipes, items or prices, quietly."""
    proc = run([sys.executable, "-I", tool, "list", url, "--listview", listview, "--limit", "100000", "--full"],
               capture_output=True, text=True, encoding="utf-8")
    try:
        doc = json.loads(proc.stdout)
    except ValueError:
        raise DataError("wowhead.py list gave no JSON (exit %s): %s" % (proc.returncode, (proc.stderr or "")[-300:]))
    results = doc.get("results") or []
    res = results[0] if results else {}
    rows = res.get("rows")
    if not rows:
        why = res.get("error") if results else doc.get("error")
        raise DataError("%s is not in the Wowhead store (%s): save it from a browser and run "
                        "wowhead.py ingest on it" % (url, why))
    # Two signals (Codex review of #665): `completeness` "truncated" is Wowhead's
    # (the page says it has more rows than it carried, or hit its cap), `truncated`
    # the tool's own --limit slicing.
    if res.get("completeness") == "truncated":
        raise DataError("%s: Wowhead's page carries only some of its rows" % url)
    if res.get("truncated"):
        raise DataError("%s: the store's listing was cut short" % url)
    return rows, (res.get("observed_at") or "?")[:10]


def favor_rows(tool=WOWHEAD_TOOL, run=subprocess.run):
    """The Merchant's Favor page's items, from the shared Wowhead tool's store.
    Fails when the page was never ingested: without it every price would go."""
    return store_page(FAVOR_URL, "items", tool, run)[0]


def check_page(records, skill_line, path):
    if not records:
        raise DataError("%s: no rows" % path)
    if len(records) >= LISTVIEW_CAP:
        raise DataError("%s: %d rows - Wowhead's cap, so this is a truncated or wrong listing"
                        % (path, len(records)))
    foreign = [r["id"] for r in records if skill_line not in (r.get("skill") or [])]
    # A page may carry the odd spell of a neighbouring line (tailoring lists one
    # leatherworking spell). More than that - or a page that is half someone
    # else's, however small - means the slug is wrong.
    if len(foreign) > max(2, len(records) // 20) or len(foreign) * 2 >= len(records):
        raise DataError("%s: %d of %d rows are not skill %d - wrong page?"
                        % (path, len(foreign), len(records), skill_line))


# ---------------------------------------------------------------------------
# The client's own tables: Season of Discovery leftovers (#267), reagents (#268)
# ---------------------------------------------------------------------------

CLIENT_TABLES = ("skilllineability", "tradeskillcategory", "spellreagents",
                 "spellcooldowns", "spellcategories", "itemsparse", "skillline", "itemeffect", "itemxitemeffect",
                 "spellcastingrequirements", "spellfocusobject", "spelltotems", "totemcategory")
_DB_FILE = re.compile(r"^forever-(%s)-(\d+(?:\.\d+)+)\.csv$" % "|".join(CLIENT_TABLES))


def client_tables(directory, want=None):
    """(build, {table: path}) for the newest build that has every one of
    CLIENT_TABLES. Missing is an error: without them the SoD recipes come back.

    `want` (--client-build) names the build instead: all of its tables, or an
    error naming the missing ones. The per-build check needs it (review of #553):
    a table wago.tools hasn't published yet would otherwise leave the previous
    build's set the newest complete one, and --check would pass on old inputs."""
    found = {}
    if directory and os.path.isdir(directory):
        for name in os.listdir(directory):
            m = _DB_FILE.match(name)
            if m:
                found.setdefault(m.group(2), {})[m.group(1)] = os.path.join(directory, name)
    if want:
        missing = [t for t in CLIENT_TABLES if t not in found.get(want, {})]
        if missing:
            raise DataError("build %s lacks %s in %r (get them with wago.py get ... --build %s)"
                            % (want, ", ".join("forever-%s-%s.csv" % (t, want) for t in missing),
                               directory, want))
        return want, found[want]
    builds = [b for b, t in found.items() if len(t) == len(CLIENT_TABLES)]
    if not builds:
        raise DataError("no build in %r has all of %s (see the docstring for where to get them)"
                        % (directory, ", ".join("forever-%s-<build>.csv" % t for t in CLIENT_TABLES)))
    build = max(builds, key=lambda b: tuple(int(p) for p in b.split(".")))
    return build, found[build]


def wago_hotfix(table, build, run=subprocess.run):
    """The shared tool's answer for one table at the selected build (wow-dev-tools#157,
    #159): `wago.py where <table> --hotfix --build <build>`'s first result,
    {"build", "outcome", "path", "push", "cacheWritten", ...}."""
    proc = run([sys.executable, "-I", WAGO_TOOL, "where", table, "--hotfix", "--build", build],
               capture_output=True, text=True, encoding="utf-8")
    try:
        results = json.loads(proc.stdout)["results"]
    except (ValueError, KeyError, TypeError):
        raise DataError("wago.py where %s --hotfix --build %s gave no answer: %s"
                        % (table, build, (proc.stderr or proc.stdout).strip()[:300]))
    if not results:
        raise DataError("wago.py where %s --hotfix --build %s: the shared store has no such table at that build"
                        % (table, build))
    return results[0]


def hotfix_lookup(client_db, no_hotfixes=False):
    """wago_hotfix, or None to read the build files alone: with --no-hotfixes, and
    for a --client-db other than the shared store (a test's, an old copy), whose
    build files the shared tool's hotfix files don't belong to."""
    shared = os.path.normcase(os.path.abspath(client_db)) == os.path.normcase(os.path.abspath(CLIENT_DB))
    return wago_hotfix if shared and not no_hotfixes else None


def cache_state(path=CLIENT_CACHE):
    """(build number, write time "YYYY-MM-DD HH:MM:SS") of the client's DBCache.bin,
    from its header and its file time, read only; None when there is none. The time
    is written as `wago.py` records a check's `cacheWritten`, so the two compare."""
    try:
        with open(path, "rb") as f:
            head = f.read(12)
        mtime = os.stat(path).st_mtime
    except OSError:
        return None
    if len(head) < 12 or head[:4] != b"XFTH":
        return None
    return str(struct.unpack_from("<I", head, 8)[0]), time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(mtime))


def refresh_hotfixes(build, log, run=subprocess.run, cache=cache_state):
    """Checks the client's cache again for every client table (`wago.py hotfixes
    --build`), so `where` answers from the cache as it is now, not as it was at the
    last check (Codex on #671: a SpellCategories push the index had not seen). The
    cache is the client's, at the client's build: when that is another build than
    `build` the tool is not run at all (Codex: it would refresh that build's
    records), and the log says the hotfixes are as last checked. A write step: never
    in --check, which compares instead (hotfixes_fresh)."""
    number = build.rsplit(".", 1)[-1]
    state = cache()
    if state is None:
        raise DataError("no client hotfix cache at %s to check (or pass --no-hotfixes)" % CLIENT_CACHE)
    if state[0] != number:
        log("hotfixes: the client's cache is build %s, not %s: its hotfixes as last checked" % (state[0], build))
        return
    proc = run([sys.executable, "-I", WAGO_TOOL, "hotfixes"] + list(CLIENT_TABLES) + ["--build", build],
               capture_output=True, text=True, encoding="utf-8")
    try:
        results = json.loads(proc.stdout)["results"]
    except (ValueError, KeyError, TypeError):
        raise DataError("wago.py hotfixes gave no answer: %s" % (proc.stderr or proc.stdout).strip()[:300])
    failed = [r for r in results if r.get("outcome") not in ("changed", "unchanged")]
    if failed or not results:
        raise DataError("wago.py hotfixes could not check the client's cache: %s (or pass --no-hotfixes)"
                        % "; ".join("%s %s: %s" % (r.get("table"), r.get("outcome"), r.get("error") or r.get("note"))
                                    for r in failed) or "no result")
    log("hotfixes: checked again in the client's cache (build %s, written %s)"
        % (number, results[0].get("cacheWritten")))


def hotfixes_fresh(build, checked, log, cache=cache_state):
    """--check's read-only stand-in for refresh_hotfixes (Codex on #671): the client's
    cache at `build` written after the oldest recorded check means a hotfix the
    index has not seen may be there, which is an error naming the refresh. At another
    build, or with no cache, the check stands as recorded."""
    number = build.rsplit(".", 1)[-1]
    state = cache()
    if state is None or state[0] != number:
        log("hotfixes: as last checked (%s); the client's cache is %s"
            % (checked, "not there" if state is None else "build %s" % state[0]))
        return
    if checked is None or state[1] > checked:
        raise DataError("the client's hotfix cache (written %s) is newer than the last hotfix check (%s): "
                        "run the generator without --check, which checks again, or python %s hotfixes %s --build %s"
                        % (state[1], checked, WAGO_TOOL, " ".join(CLIENT_TABLES), build))
    log("hotfixes: the last check (%s) has the client's cache as it is" % checked)


def hotfix_paths(build, paths, lookup):
    """`paths` with each table's hotfix file where a server hotfix changed it (#668).
    `lookup(table, build)` is wago_hotfix, or a test's stand-in. Returns (paths,
    {table: push}, the oldest check's cache write time among the answers, or None).

    The shared tool is asked for the selected build (wow-dev-tools#159), so an
    answer for another one is an error, and so is a table no hotfix check has looked
    at, at that build: either way the build file could be missing a change Blizzard
    already made."""
    out = dict(paths)
    pushes, unchecked, elsewhere, checked = {}, [], [], []
    for table in CLIENT_TABLES:
        answer = lookup(table, build)
        if answer.get("cacheWritten"):
            checked.append(answer["cacheWritten"])
        if answer.get("build") != build:
            elsewhere.append("%s (%s)" % (table, answer.get("build")))
        elif answer.get("outcome") == "changed":
            out[table] = answer["path"]
            pushes[table] = answer.get("push")
        elif answer.get("outcome") == "unchecked":
            unchecked.append(table)
        elif answer.get("outcome") != "unchanged":
            raise DataError("wago.py where %s --hotfix: outcome %r" % (table, answer.get("outcome")))
    if elsewhere:
        raise DataError("the shared tool, asked for %s, answered for another build for %s"
                        % (build, ", ".join(elsewhere)))
    if unchecked:
        raise DataError("no hotfix check at %s for %s: run python %s hotfixes %s --build %s, with "
                        "--cache <a copy of that build's DBCache.bin> when the client is at another build "
                        "(--no-hotfixes would leave out the server's changes)"
                        % (build, ", ".join(unchecked), WAGO_TOOL, " ".join(unchecked), build))
    return out, pushes, (min(checked) if checked else None)


def _read_csv(path, columns):
    with open(path, encoding="utf-8", newline="") as f:
        reader = csv.DictReader(f)
        missing = [c for c in columns if c not in (reader.fieldnames or [])]
        if missing:
            raise DataError("%s: no column %s" % (os.path.basename(path), ", ".join(missing)))
        return list(reader)


def season_spells(abilities, categories):
    """Spells every SkillLineAbility row of which sits in a SEASON OF DISCOVERY
    category (or under one). `abilities` and `categories` are CSV rows. No such
    category at all is an error: a renamed category would otherwise drop nothing,
    quietly."""
    parent = {int(c["ID"]): int(c["ParentTradeSkillCategoryID"] or 0) for c in categories}
    season = {int(c["ID"]) for c in categories if (c["Name_lang"] or "").strip().upper() == SEASON_CATEGORY}
    if not season:
        raise DataError("TradeSkillCategory has no %r category any more" % SEASON_CATEGORY)

    def in_season(cat):
        for _ in range(20):   # a loop in the parent links must not hang the run
            if not cat:
                return False
            if cat in season:
                return True
            cat = parent.get(cat, 0)
        return False

    rows = {}
    for a in abilities:
        rows.setdefault(int(a["Spell"]), []).append(in_season(int(a["TradeSkillCategoryID"] or 0)))
    spells = {spell for spell, flags in rows.items() if all(flags)}
    # The same for the other table: an export with no rows, or none under those
    # categories, would drop nothing and write every SoD recipe back (Codex review of #274).
    if not spells:
        raise DataError("SkillLineAbility files no spell under %r" % SEASON_CATEGORY)
    return spells


def uncategorized_spells(abilities):
    """Spells every SkillLineAbility row of which has no trade-skill category (0):
    what the profession window never lists (#725). A spell with one categorised
    row anywhere stays."""
    rows = {}
    for a in abilities:
        rows.setdefault(int(a["Spell"]), []).append(int(a["TradeSkillCategoryID"] or 0) == 0)
    return {spell for spell, flags in rows.items() if all(flags)}


def spell_reagents(rows, zeroed=None):
    """{spell: [[item, count], ...]} from SpellReagents rows, in the client's slot
    order (Reagent_0..7; an empty slot is item 0). A row whose every item has no
    count is kept as None: 120 such rows on 1.60.1.70532, none a recipe we ship,
    so it is an error only for a recipe that uses it (apply_reagents). An item
    with no count beside counted ones is left out, its spell added to `zeroed`:
    that is how a server hotfix took a reagent away (#668: on 1.60.1.71346, push
    114720 set Greater Astral or Nether Essence to 0 on 30 Tailoring recipes and
    kept the item). An empty table is an error: every recipe would quietly fall
    back to Wowhead's."""
    out = {}
    for r in rows:
        pairs, dropped = [], False
        for i in range(8):
            item, n = int(r.get("Reagent_%d" % i) or 0), int(r.get("ReagentCount_%d" % i) or 0)
            if item:
                if n <= 0:
                    dropped = True
                else:
                    pairs.append([item, n])
        sid = int(r["SpellID"])
        if dropped and not pairs:
            out[sid] = None
        elif pairs:
            out[sid] = pairs
            if dropped and zeroed is not None:
                zeroed.add(sid)
    if not any(out.values()):
        raise DataError("SpellReagents has no reagents")
    return out


def spell_cooldowns(cd_rows, cat_rows):
    """{spell: (category, category recovery ms, own recovery ms)} from SpellCooldowns
    and SpellCategories, their default-difficulty rows. A table with no cooldown at
    all is an error: every cooldown column would go, quietly."""
    out = {}
    for r in cd_rows:
        if int(r.get("DifficultyID") or 0) == 0:
            v = out.setdefault(int(r["SpellID"]), [0, 0, 0])
            v[1], v[2] = int(r["CategoryRecoveryTime"] or 0), int(r["RecoveryTime"] or 0)
    for r in cat_rows:
        if int(r.get("DifficultyID") or 0) == 0:
            out.setdefault(int(r["SpellID"]), [0, 0, 0])[0] = int(r["Category"] or 0)
    if not any(v[1] or v[2] for v in out.values()):
        raise DataError("SpellCooldowns has no cooldowns")
    return {s: tuple(v) for s, v in out.items()}


def item_skill_ranks(rows):
    """{item: (skill line, rank)} from ItemSparse rows, for the items that require a
    skill rank. None at all is an error: every recipe would quietly keep Wowhead's
    `learnedat`."""
    out = {}
    for r in rows:
        rank = int(r["RequiredSkillRank"] or 0)
        if rank > 0:
            out[int(r["ID"])] = (int(r["RequiredSkill"] or 0), rank)
    if not out:
        raise DataError("ItemSparse has no item with a RequiredSkillRank")
    return out


def skill_parents(rows):
    """{skill line: its parent line, or 0} from SkillLine rows. An empty table is an
    error: no sub-line would be recognised."""
    out = {int(r["ID"]): int(r["ParentSkillLineID"] or 0) for r in rows}
    if not out:
        raise DataError("SkillLine has no rows")
    return out


def trivial_ranks(abilities):
    """{spell: [(skill line, low, high), ...]} from SkillLineAbility rows that carry
    both thresholds (a 0 is the client's "none": 30 Forever recipes on 1.60.1.71309).
    None at all is an error: every colour would quietly stay Wowhead's."""
    out = {}
    for a in abilities:
        lo, hi = int(a["TrivialSkillLineRankLow"] or 0), int(a["TrivialSkillLineRankHigh"] or 0)
        if lo > 0 and hi > 0:
            out.setdefault(int(a["Spell"]), []).append((int(a["SkillLine"] or 0), lo, hi))
    if not out:
        raise DataError("SkillLineAbility has no trivial ranks")
    return out


AUTO_ACQUIRE = 1   # SkillLineAbility.AcquireMethod: learned by itself at MinSkillLineRank


def auto_ranks(abilities):
    """{spell: [(skill line, rank), ...]} from the SkillLineAbility rows a character
    learns by itself at that rank (AcquireMethod 1: Charred Wolf Meat, Linen Bandage,
    at 1; 63 rows on 1.60.1.71346). Wowhead's `learnedat` is wrong for them (45 for
    Charred Wolf Meat on the 2026-12-10 pages; Codex review of #665). None at all is
    an error: every starter recipe would quietly keep Wowhead's number."""
    out = {}
    for a in abilities:
        if int(a["AcquireMethod"] or 0) == AUTO_ACQUIRE and int(a["MinSkillLineRank"] or 0) > 0:
            out.setdefault(int(a["Spell"]), []).append((int(a["SkillLine"] or 0), int(a["MinSkillLineRank"])))
    if not out:
        raise DataError("SkillLineAbility has no recipe learned by itself (AcquireMethod %d)" % AUTO_ACQUIRE)
    return out


LEARN_TRIGGER = 6   # ItemEffect.TriggerType: the item teaches its spell


def item_teaches(effects, links):
    """{item: spell it teaches} from ItemEffect and ItemXItemEffect rows (the effect
    with TriggerType 6). An item with two such spells is left out: the name decides
    for it (none on 1.60.1.71309). None at all is an error: every item would quietly
    go back to name matching."""
    spell = {int(e["ID"]): int(e["SpellID"] or 0) for e in effects
             if int(e["TriggerType"] or -1) == LEARN_TRIGGER}
    found = {}
    for x in links:
        s = spell.get(int(x["ItemEffectID"] or 0))
        if s:
            found.setdefault(int(x["ItemID"]), set()).add(s)
    out = {item: s.pop() for item, s in found.items() if len(s) == 1}
    if not out:
        raise DataError("ItemEffect/ItemXItemEffect teach no spell")
    return out


def _names(rows, table):
    """{id: English name} from a table's ID and Name_lang. An empty table is an error."""
    out = {int(r["ID"]): (r["Name_lang"] or "").strip() for r in rows}
    if not out:
        raise DataError("%s has no rows" % table)
    return out


def spell_stations(rows):
    """{spell: spell focus id} from SpellCastingRequirements' RequiresSpellFocus: the
    station a recipe is made at (Anvil, Loom, Alchemy Lab...; #642). Two rows naming
    two stations for one spell is an error (none on 1.60.1.71309). None at all is an
    error: every station would go, quietly."""
    out = {}
    for r in rows:
        focus = int(r["RequiresSpellFocus"] or 0)
        if focus:
            sid = int(r["SpellID"])
            if out.setdefault(sid, focus) != focus:
                raise DataError("SpellCastingRequirements: spell %d needs both station %d and %d"
                                % (sid, out[sid], focus))
    if not out:
        raise DataError("SpellCastingRequirements names no station")
    return out


def spell_tools(rows):
    """{spell: ([totem category ids], [item ids])} from SpellTotems: the tools a recipe
    needs (Blacksmith Hammer, the Runed rods...; #642). A category is a kind of tool,
    any of which does; an item (Totem_0/1) is that item, Flint and Tinder the only one
    on 1.60.1.71309. Two rows for one spell is an error (none on 1.60.1.71309), and so
    is no tool at all."""
    out = {}
    for r in rows:
        cats = [int(r["RequiredTotemCategoryID_%d" % i] or 0) for i in range(2)]
        items = [int(r["Totem_%d" % i] or 0) for i in range(2)]
        cats, items = [c for c in cats if c], [i for i in items if i]
        if cats or items:
            sid = int(r["SpellID"])
            if sid in out:
                raise DataError("SpellTotems: spell %d has two rows" % sid)
            out[sid] = (cats, items)
    if not out:
        raise DataError("SpellTotems names no tool")
    return out


def load_client(directory, log, want=None, hotfixes=None, refresh=None):
    """The client tables' answers: {"build", "season" (spell IDs), "uncategorized" (spell
    IDs with no trade-skill category, #725), "reagents", "cooldowns",
    "item_ranks", "parents", "trivial", "teaches", "stations", "station_names", "tools",
    "tool_names", "hotfixes" ({table: push} read), "hotfixed" (whether they were
    read)}. `hotfixes` is the lookup hotfix_paths uses (wago_hotfix), or None to read
    the build files alone; `refresh(build, log)` (refresh_hotfixes) runs before it."""
    build, paths = client_tables(directory, want)
    pushes, checked = {}, None
    if hotfixes:
        if refresh:
            refresh(build, log)
        paths, pushes, checked = hotfix_paths(build, paths, hotfixes)
        log("hotfixes at %s: %s" % (build, ", ".join("%s push %s (%s)" % (t, pushes[t], paths[t])
                                                     for t in sorted(pushes))
                                    if pushes else "none change these tables"))
    else:
        log("hotfixes: not read, the build files alone")
    abilities = _read_csv(paths["skilllineability"], ["Spell", "TradeSkillCategoryID", "SkillLine",
                                                      "TrivialSkillLineRankLow", "TrivialSkillLineRankHigh",
                                                      "AcquireMethod", "MinSkillLineRank"])
    season = season_spells(abilities,
                           _read_csv(paths["tradeskillcategory"], ["ID", "Name_lang", "ParentTradeSkillCategoryID"]))
    uncategorized = uncategorized_spells(abilities)
    zeroed = set()
    reagents = spell_reagents(_read_csv(paths["spellreagents"],
                                        ["SpellID"] + ["Reagent_%d" % i for i in range(8)]
                                        + ["ReagentCount_%d" % i for i in range(8)]), zeroed)
    if zeroed:
        log("reagents: a reagent with no count left out of %d spells: %s"
            % (len(zeroed), ", ".join(map(str, sorted(zeroed)))))
    cooldowns = spell_cooldowns(
        _read_csv(paths["spellcooldowns"], ["SpellID", "CategoryRecoveryTime", "RecoveryTime"]),
        _read_csv(paths["spellcategories"], ["SpellID", "Category"]))
    item_ranks = item_skill_ranks(_read_csv(paths["itemsparse"], ["ID", "RequiredSkill", "RequiredSkillRank"]))
    parents = skill_parents(_read_csv(paths["skillline"], ["ID", "ParentSkillLineID"]))
    trivial = trivial_ranks(abilities)
    auto = auto_ranks(abilities)
    teaches =item_teaches(_read_csv(paths["itemeffect"], ["ID", "TriggerType", "SpellID"]),
                           _read_csv(paths["itemxitemeffect"], ["ItemEffectID", "ItemID"]))
    stations = spell_stations(_read_csv(paths["spellcastingrequirements"], ["SpellID", "RequiresSpellFocus"]))
    station_names = _names(_read_csv(paths["spellfocusobject"], ["ID", "Name_lang"]), "SpellFocusObject")
    tools = spell_tools(_read_csv(paths["spelltotems"], ["SpellID"]
                                  + ["RequiredTotemCategoryID_%d" % i for i in range(2)]
                                  + ["Totem_%d" % i for i in range(2)]))
    tool_names = _names(_read_csv(paths["totemcategory"], ["ID", "Name_lang"]), "TotemCategory")
    crafting = crafting_spells(abilities, parents, reagents)
    log("client tables %s: %d Season of Discovery spells, reagents for %d spells, %d spells with cooldown rows, "
        "%d items with a skill rank, %d spells with colours, %d items that teach a spell, "
        "%d spells with a station, %d with tools, %d crafting spells with reagents"
        % (build, len(season), len(reagents), len(cooldowns), len(item_ranks), len(trivial), len(teaches),
           len(stations), len(tools), len(crafting)))
    return {"build": build, "season": season, "uncategorized": uncategorized,
            "reagents": reagents, "cooldowns": cooldowns,
            "item_ranks": item_ranks, "parents": parents, "trivial": trivial, "auto": auto, "teaches": teaches,
            "stations": stations, "station_names": station_names, "tools": tools, "tool_names": tool_names,
            "crafting": crafting, "hotfixes": pushes, "hotfixed": bool(hotfixes), "hotfixes_checked": checked, "zeroed": zeroed}


def crafting_spells(abilities, parents, reagents):
    """Spells SkillLineAbility files under one of PROFESSIONS' lines (or a line under
    one) that SpellReagents gives reagents: what the client could teach as a
    recipe. None at all is an error: client_gaps would find nothing, quietly."""
    lines = {line for _, line in PROFESSIONS}
    out = {int(a["Spell"]) for a in abilities
           if int(a["Spell"]) in reagents and _on_line(int(a["SkillLine"] or 0), lines, parents)}
    if not out:
        raise DataError("SkillLineAbility files no spell with reagents under a profession")
    return out


# The client's crafting spells that Wowhead's pages leave out on purpose: Classic
# recipes that never shipped (Stormcloth, Ironforge Chain, Goblin Radio...), which
# the client still carries. Every id here was checked on 2026-12-10 against the
# pages saved that day (#664). A spell the client adds at a later build is in
# neither: client_gaps stops the run on it, to be read on Wowhead and then either
# found on re-saved pages or added here.
NEVER_SHIPPED = frozenset([
    # Classic's unreleased recipes
    2671,       # Rough Bronze Bracers
    7636,       # Green Woolen Robe
    8366,       # Ironforge Chain
    8368,       # Ironforge Gauntlets
    8778,       # Boots of Darkness
    9942,       # Mithril Plate Gloves
    10550,      # Nightscape Cloak
    11447,      # Draught of Water Walking
    12062, 12063, 12068, 12083, 12087, 12090,   # the Stormcloth set
    12719,      # Explosive Arrow
    12720,      # Goblin "Boom" Box
    12722,      # Goblin Radio
    12900,      # Mobile Alarm
    12904,      # Gnomish Ham Radio
    16960,      # Thorium Greatsword
    16965,      # Bleakwood Hew
    16967,      # Inlaid Thorium Hammer
    16980,      # Rune Edge
    16986,      # Blood Talon
    16987,      # Darkspear
    17579,      # Greater Holy Protection Potion
    19106,      # Onyxia Scale Breastplate
    22430,      # Refined Scale of Onyxia
    30021,      # Crystal Infused Bandage (TBC)
])

# Recipes Forever has that Wowhead's pages dropped (#665 review): the 2026-12-10
# pages left out five Season of Discovery recipes the 2026-09-29 ones listed, and
# two of them are known by characters on Forever (Battle.net's known_recipes:
# Invoker's Cord, Invoker's Mantle). So a missing page row is no evidence: these
# keep their 2026-09-29 record (line, product, Wowhead source codes, learnedat,
# Wowhead's change status),
# and the client's tables fill in the rest as for any recipe. The other two
# have no evidence either way and stay as they were. One the pages list again is
# an error: take it out. Smelt Obsidian-Infused Thorium Bar (1213638) left on
# 2026-12-19 (#725): the client files it under no category, learned at 315, and
# Wowhead's Forever search doesn't find it (its tooltip's icon is "temp").
KEEP = {
    428424: {"name": "Phoenix Bindings", "status": "unchanged", "skill": [197], "learn": 125, "makes": 210781, "src": [5]},
    435841: {"name": "Invoker's Cord", "status": "unchanged", "skill": [197], "learn": 150, "makes": 215366, "src": [5]},
    435848: {"name": "Invoker's Mantle", "status": "unchanged", "skill": [197], "learn": 150, "makes": 215365, "src": [2, 5]},
    470349: {"name": "Dense Runecloth Bandage", "status": "unchanged", "skill": [129], "learn": 300, "makes": 232433, "src": [5]},
}


def add_kept(recipes, names, meta, keep=KEEP):
    """Adds each KEEP recipe the pages don't list, in place; returns their IDs."""
    back = sorted(set(keep) & set(recipes))
    if back:
        raise DataError("KEEP names %s, which the pages list again: take them out" % back)
    for sid in sorted(keep):
        rec = keep[sid]
        recipes[sid] = {k: (list(v) if isinstance(v, list) else v) for k, v in rec.items() if k not in ("name", "status")}
        names[sid] = rec["name"]
        if meta is not None:
            meta[sid] = {"name": rec["name"], "profession": PROFESSION_NAMES[rec["skill"][0]], "status": rec.get("status", "")}
    return sorted(keep)


def link_kept(recipes, kept, teaches):
    """A kept recipe no listing linked an item to gets the client's: every item
    that teaches it (ItemEffect's learn trigger)."""
    for sid in kept:
        r = recipes.get(sid)
        if r is not None and not r.get("items"):
            items = sorted(item for item, spell in (teaches or {}).items() if spell == sid)
            if items:
                r["items"] = items


# Recipes whose source Wowhead stopped giving (#666). The 2026-09-29 pages gave
# these 20 "drop" (code 2); the 2026-12-10 ones give no source at all, on the
# spell, the recipe-item listing and the item's own XML alike (checked
# 2026-12-10). Wowhead not knowing is not a change in the game, so they keep the
# last source it gave. One Wowhead gives a source for again is an error: take it out
# (the 2026-12-15 pages gave one again for 22749, 22797 and 24912, #668).
SOURCE_KEEP = {
    3174: [2],      # Potion of Poison Cleansing (Recipe 3394)
    15295: [2],     # Dark Iron Shoulders (Plans 11615)
    17572: [2],     # Purification Potion (Recipe 13492)
    21913: [2],     # Edge of Winter (Plans 17706)
    21923: [2],     # Elixir of Frost Power (Recipe 17709)
    21931: [2],     # Enchant Weapon - Winter's Might (Formula 17725)
    21940: [2],     # Snowmaster 9000 (Schematic 17720)
    21943: [2],     # Gloves of the Greatfather (Pattern 17722)
    21945: [2],     # Green Holiday Shirt (Pattern 17724)
    22759: [2],     # Flarecore Wraps (Pattern 18265)
    22793: [2],     # Biznicks 247x128 Accurascope (Schematic 18290)
    22795: [2],     # Core Marksman Rifle (Schematic 18292)
    25072: [2],     # Enchant Gloves - Threat (Formula 20726)
    25084: [2],     # Enchant Cloak - Subtlety (Formula 20735)
    26087: [2],     # Core Felcloth Bag (Pattern 21371)
    27829: [2],     # Titanic Leggings (Plans 22388)
    424641: [2],    # Shredder Autosalvage Unit (Schematic 210178)
}


def apply_source_keep(recipes, keep=SOURCE_KEEP):
    """Gives each SOURCE_KEEP recipe its kept source, in place; returns their IDs.
    An entry whose recipe Wowhead gives a source for again, or that no page lists
    any more, is an error: the list must not outlive its reason."""
    back = sorted(sid for sid in keep if sid in recipes and recipes[sid].get("src"))
    gone = sorted(sid for sid in keep if sid not in recipes)
    if back or gone:
        raise DataError("SOURCE_KEEP names %s: take them out"
                        % "; ".join(s for s in (
                            ("%s, whose source Wowhead gives again" % back) if back else "",
                            ("%s, which no page lists" % gone) if gone else "") if s))
    for sid in sorted(keep):
        recipes[sid]["src"] = list(keep[sid])
    return sorted(keep)


_SRC = re.compile(r"[{,]src=\{[\d,]+\}")


def lost_sources(recipes, old_rows):
    """The recipes the committed file gives a source and this run gives none (#666:
    20 "drop" recipes lost theirs on the 2026-12-10 pages, unnoticed)."""
    return sorted(sid for sid, row in old_rows.items()
                  if sid in recipes and _SRC.search(row) and not recipes[sid].get("src"))


def client_gaps(recipes, client, never=NEVER_SHIPPED):
    """(the client's crafting spells that are neither recipes, Season of Discovery,
    uncategorized (#725) nor in `never`; the spells `never` names that ARE recipes now). Both lists
    must be empty: the first is a recipe the pages miss (#664: Enchant Boots -
    Speed, missing for months because the saved pages were old), the second an
    entry the pages have since gained."""
    gaps = sorted(client["crafting"] - client["season"] - client.get("uncategorized", set())
                  - set(recipes) - set(never))
    stale = sorted(set(never) & set(recipes))
    return gaps, stale


# ---------------------------------------------------------------------------
# The skill to learn a recipe, and its colours (#632): the client's, where it has them
# ---------------------------------------------------------------------------

def _on_line(line, lines, parents):
    """True when `line` is one of `lines` or sits under one (First Aid's 2942 under 129)."""
    for _ in range(5):   # a loop in the parent links must not hang the run
        if not line:
            return False
        if line in lines:
            return True
        line = parents.get(line, 0)
    return False


TRAINER = 6   # a Wowhead source code (SOURCE_LABELS)


def apply_skill(recipes, client):
    """The client's numbers replace Wowhead's in place (see the docstring, #632):
    `learn` from the rank a character learns it at by itself (SkillLineAbility's
    AcquireMethod 1, or an item's lower rank), else the recipe items'
    RequiredSkillRank (never above a trainer's, when one teaches it too), the
    colours from SkillLineAbility, an itemless `learn` no higher than the
    client's yellow.
    An item asking another rank than the recipe's `learn` is kept in `ilearn`,
    [[item, rank], ...], for that item's tooltip (Codex review of #634).
    Returns {"auto": [...], "item": [...], "capped": [...], "colors": [...]}, the spell IDs each
    rule changed. A recipe with two different client colour rows on its lines is
    an error: which one the player sees is not known."""
    item_ranks, parents, trivial = client["item_ranks"], client["parents"], client["trivial"]
    auto = client.get("auto", {})
    changed = {"item": [], "capped": [], "colors": [], "auto": []}
    for sid in sorted(recipes):
        r = recipes[sid]
        lines = set(r["skill"])
        own = [(i, item_ranks[i][1]) for i in r.get("items", [])
               if i in item_ranks and _on_line(item_ranks[i][0], lines, parents)]
        ranks = [rank for _, rank in own]
        # A recipe the character learns by itself at a rank (Codex review of #665).
        by_itself = [rank for line, rank in auto.get(sid, []) if line in lines]
        rows = {(lo, hi) for line, lo, hi in trivial.get(sid, []) if line in lines}
        if len(rows) > 1:
            raise DataError("recipe %d has %d different colour rows in SkillLineAbility: %s"
                            % (sid, len(rows), sorted(rows)))
        lo_hi = rows.pop() if rows else None
        # Wowhead's number, no higher than the client's yellow: a trainer's.
        capped = r.get("learn")
        if capped is not None and lo_hi and capped > lo_hi[0]:
            capped = lo_hi[0]
        if by_itself:
            # Learned at that rank, unless an item teaches it for less.
            want = min(by_itself + ranks)
            if r.get("learn") != want:
                r["learn"] = want
                changed["auto"].append(sid)
        elif ranks:
            want = min(ranks)
            # A trainer teaches it too: the item may only lower that (7771's
            # unused formula asks 90, the trainer 70).
            if TRAINER in r.get("src", []) and capped is not None:
                want = min(want, capped)
            if r.get("learn") != want:
                r["learn"] = want
                changed["item"].append(sid)
        elif capped is not None and capped != r["learn"]:
            r["learn"] = capped
            changed["capped"].append(sid)
        # An item that asks more than the recipe's `learn` (another item, or a
        # trainer, teaches it for less): the item's tooltip judges by its own.
        ilearn = [[i, rank] for i, rank in own if rank != r.get("learn")]
        if ilearn:
            r["ilearn"] = ilearn
        else:
            r.pop("ilearn", None)
        if lo_hi:
            lo, hi = lo_hi
            colors = [r.get("learn", (r.get("colors") or [0])[0]), lo, (lo + hi) // 2, hi]
            if r.get("colors") != colors:
                r["colors"] = colors
                changed["colors"].append(sid)
        elif r.get("colors") and r.get("learn") is not None and r["colors"][0] not in (0, r["learn"]):
            # Wowhead's colours stay, their orange where the recipe is now learned.
            r["colors"] = [r["learn"]] + r["colors"][1:]
            changed["colors"].append(sid)
    return changed


# ---------------------------------------------------------------------------
# Cooldowns (#545): which recipes have one, and the label they are filed under
# ---------------------------------------------------------------------------

# Tracked from ten minutes up: every profession cooldown Forever has (measured on
# 1.60.1.71139: the shared transmute, Iron to Gold and Mithril to Truesilver at
# one hour, Mooncloth). Below that a "cooldown" is a cast-time detail.
COOLDOWN_MIN_MS = 600000

# A shared cooldown category is one cooldown, whichever recipe started it: its
# label here. A recipe in a long category this table doesn't name is an error -
# a new shared cooldown needs a name chosen, not one made up from a recipe.
#
# 310 is "Transmutes", not "Transmute": older versions filed EVERY transmute's
# timer as "Transmute", Iron to Gold's own hour included, so that field can't be
# told apart (Codex review of the #545 plan). A new key leaves the old one to be
# cleared by the character's next scan. Not "Transmutation": that is the French
# client's old localized label.
CATEGORY_LABELS = {
    310: "Transmutes",  # "Transmute - Alchemy": the elemental transmutes, Arcanite, Legionite, Elemental Fire
}


def cooldown_label(name):
    """A recipe's own cooldown label: its English name after "Transmute: " and the
    like ("Transmute: Iron to Gold" -> "Iron to Gold"). No ":" (the sync splits a
    field at the first one), "@" (it ends the profession) or "|" may stay."""
    label = (name.split(": ", 1)[1] if ": " in name else name).strip()
    if not label or any(c in label for c in ":@|"):
        raise DataError("no usable cooldown label in %r" % name)
    return label


def apply_cooldowns(recipes, names, cooldowns):
    """Marks every recipe with a cooldown of at least COOLDOWN_MIN_MS with cd = its
    label, in place. Returns {label: [spell IDs]}. Two recipes with their own
    cooldowns may not share a label, nor take a category's: one field would hold two
    timers."""
    groups, kinds = {}, {}
    for sid in sorted(recipes):
        cat, cat_ms, own_ms = cooldowns.get(sid, (0, 0, 0))
        if cat and cat_ms >= COOLDOWN_MIN_MS:
            if cat not in CATEGORY_LABELS:
                raise DataError("recipe %d shares cooldown category %d, which CATEGORY_LABELS does not name"
                                % (sid, cat))
            label, kind = CATEGORY_LABELS[cat], "category %d" % cat
        elif own_ms >= COOLDOWN_MIN_MS:
            label, kind = cooldown_label(names.get(sid) or ""), "spell %d" % sid
        else:
            continue
        if kinds.setdefault(label, kind) != kind:
            raise DataError("cooldown label %r is both %s and %s" % (label, kinds[label], kind))
        recipes[sid]["cd"] = label
        groups.setdefault(label, []).append(sid)
    return groups


def apply_reagents(recipes, client):
    """The client's reagents replace Wowhead's in place. Returns (from the client,
    from Wowhead only, none, [spell IDs where the two disagreed])."""
    ours = theirs = none = 0
    disagree = []
    for sid, r in recipes.items():
        c = client.get(sid)
        if sid in client and c is None:
            raise DataError("SpellReagents: recipe %d names a reagent with no count" % sid)
        if c:
            if r.get("reagents") and sorted(r["reagents"]) != sorted(c):
                disagree.append(sid)
            r["reagents"] = [list(p) for p in c]
            ours += 1
        elif r.get("reagents"):
            theirs += 1
        else:
            none += 1
    return ours, theirs, none, sorted(disagree)


def apply_requirements(recipes, client):
    """Each recipe's station, tools and tool items from the client (#642), in place:
    `station` (a spell focus id), `tools` (totem category ids, the client's order) and
    `toolitems` (item ids), each left out when the client names none. Returns
    ({station id: name}, {category id: name}) for the ids the recipes use; one the
    client cannot name is an error, not a blank line in game."""
    stations, tools = {}, {}
    for sid, r in recipes.items():
        for key in ("station", "tools", "toolitems"):
            r.pop(key, None)
        focus = client["stations"].get(sid)
        if focus:
            r["station"] = focus
            stations[focus] = client["station_names"].get(focus)
        cats, items = client["tools"].get(sid, ([], []))
        if cats:
            r["tools"] = list(cats)
            for c in cats:
                tools[c] = client["tool_names"].get(c)
        if items:
            r["toolitems"] = list(items)
    unnamed = sorted("station %d" % i for i, n in stations.items() if not n) + \
        sorted("tool %d" % i for i, n in tools.items() if not n)
    if unnamed:
        raise DataError("the client has no name for %s" % ", ".join(unnamed))
    return stations, tools


def drop_season(recipes, meta, season, what="Season of Discovery"):
    """Removes the SoD recipes in place (or, with `what`, another set the client
    rules out: the uncategorized, #725); returns their IDs. A hand-checked item
    override or KEEP entry pointing at one is a contradiction, not something to
    drop quietly."""
    dropped = sorted(set(recipes) & season)
    bad = sorted(item for item, sid in ITEM_OVERRIDES.items() if sid in season)
    if bad:
        raise DataError("ITEM_OVERRIDES link items %s to %s recipes" % (bad, what))
    kept = sorted(set(KEEP) & season)
    if kept:
        raise DataError("KEEP names %s, which the client makes %s: take them out" % (kept, what))
    for sid in dropped:
        del recipes[sid]
        if meta is not None:
            meta.pop(sid, None)
    return dropped


def merge(recipes, spell_id, recipe, path):
    held = recipes.get(spell_id)
    if held is None:
        recipes[spell_id] = recipe
    elif held != recipe:
        raise DataError("spell %d differs between pages (%s): %r vs %r" % (spell_id, path, held, recipe))


# ---------------------------------------------------------------------------
# Lua output
# ---------------------------------------------------------------------------

def _lua_list(values):
    return "{" + ",".join(str(v) for v in values) + "}"


def _lua_names(names):
    return "{" + ",".join("[%d]=%s" % (i, json.dumps(names[i])) for i in sorted(names)) + "}"


def render_lua(recipes, source, stations=None, tools=None, hotfixed=False):
    """`hotfixed`: the client tables were read with Blizzard's server hotfixes (#668);
    the header says which, so a build-files-only file never claims them (Codex, #671)."""
    lines = [
        "-- GENERATED by Tools/RecipeData/gen-recipes.py from Wowhead's Forever database and the",
        "-- client's own tables (wago.tools), with Blizzard's server hotfixes applied (#668)." if hotfixed else
        "-- client's own tables (wago.tools), the build files alone: no server hotfixes (#668).",
        "-- Do not edit by hand: rerun the generator (it says how) and commit the result.",
        "--",
        "-- recipes[spellID] = { skill = {skill lines}, learn = required skill or nil (unknown),",
        "--                      colors = {orange, yellow, green, grey} or nil,",
        "-- (learn: the recipe item's own requirement, else Wowhead's no higher than the client's",
        "--  yellow; colours: the client's SkillLineAbility where it has them, orange = learn)",
        "--                      makes = crafted item or nil (enchants make none),",
        "--                      src = Wowhead source codes or nil (unknown),",
        "--                      items = recipe items that teach it, or nil (the client's link, else by name),",
        "--                      ilearn = {item, rank, ...}: an item that asks another rank than learn, or nil,",
        "--                      favor = its price in Merchant's Favor (currency 3402), or nil,",
        "--                      reagents = {item, count, item, count, ...} for one craft, or nil,",
        "--                      station = the place it is made at (a key of stations), or nil,",
        "--                      tools = {tool kinds} it needs (keys of tools), or nil,",
        "--                      toolitems = {items} it needs as tools, or nil,",
        "--                      cd = the cooldown it is filed under (cd_<Profession>@<cd>), or nil }",
        "-- A shared cooldown (every transmute) has one label; a recipe with its own has its own.",
        "-- stations / tools: the client's English names (SpellFocusObject, TotemCategory).",
        "-- Source codes: 1 crafted 2 drop 3 pvp 4 quest 5 vendor 6 trainer 7 discovery",
        "--               16 fished 21 pickpocketed; anything else is shown as \"other\".",
        "-- Season of Discovery recipes are left out: the client files them under their own",
        "-- TradeSkillCategory, and Forever does not offer them.",
        "AltStableRecipeData = {",
        "source = %s," % json.dumps(source),
        "recipes = {",
    ]
    for spell_id in sorted(recipes):
        r = recipes[spell_id]
        fields = ["skill=%s" % _lua_list(r["skill"])]
        if "learn" in r:
            fields.append("learn=%d" % r["learn"])
        if "colors" in r:
            fields.append("colors=%s" % _lua_list(r["colors"]))
        if "makes" in r:
            fields.append("makes=%d" % r["makes"])
        if "src" in r:
            fields.append("src=%s" % _lua_list(r["src"]))
        if r.get("items"):
            fields.append("items=%s" % _lua_list(r["items"]))
        if r.get("ilearn"):
            fields.append("ilearn=%s" % _lua_list(v for p in r["ilearn"] for v in p))
        if "favor" in r:
            fields.append("favor=%d" % r["favor"])
        if r.get("reagents"):
            # Flat (item, count, item, count...): a table per pair cost the client
            # 670 KB more than the file without reagents, flat 330 KB.
            fields.append("reagents=%s" % _lua_list(v for p in r["reagents"] for v in p))
        if r.get("station"):
            fields.append("station=%d" % r["station"])
        if r.get("tools"):
            fields.append("tools=%s" % _lua_list(r["tools"]))
        if r.get("toolitems"):
            fields.append("toolitems=%s" % _lua_list(r["toolitems"]))
        if r.get("cd"):
            fields.append("cd=%s" % json.dumps(r["cd"]))
        lines.append("[%d]={%s}," % (spell_id, ",".join(fields)))
    lines.append("},")
    # One line each, so recipes_in_lua (rows start with "[") never reads them as recipes.
    lines.append("stations = %s," % _lua_names(stations or {}))
    lines.append("tools = %s," % _lua_names(tools or {}))
    lines += ["}", ""]
    return "\n".join(lines)


def render_names(stations, tools):
    """Plugins/Professions/RecipeNames.lua: the names of the stations and tools the
    library's ids stand for (#697). Facts the client also has, in English: the
    plugin shows them as they are."""
    return "\n".join([
        "-- GENERATED by Tools/RecipeData/gen-recipes.py: the names of the stations and tools",
        "-- LibForeverRecipes-1.0 gives as ids (the client's SpellFocusObject and TotemCategory,",
        "-- English). Do not edit by hand: rerun the generator and commit the result.",
        "AltStableRecipeNames = {",
        "stations = %s," % _lua_names(stations or {}),
        "tools = %s," % _lua_names(tools or {}),
        "}",
        ""])


_ROW = re.compile(r"^\[(\d+)\]=(\{.*\}),$")


def recipes_in_lua(text):
    """The committed file's recipe rows, as {spellID: row text} - for --check."""
    return {int(m.group(1)): m.group(2) for m in map(_ROW.match, text.splitlines()) if m}


def source_line(text):
    m = re.search(r'^source = (".*"),$', text, re.M)
    return json.loads(m.group(1)) if m else None


# ---------------------------------------------------------------------------
# The human-readable reference, in C:\Projects\WoW\References\Forever\recipes (the API dumps are in Forever\api)
# and the consumables list: for people and other projects, not for the addon
# ---------------------------------------------------------------------------

def _sources(recipe):
    out = ", ".join(SOURCE_LABELS.get(c, "code %d" % c) for c in recipe.get("src", []))
    if "favor" in recipe:
        out += "%s%d Merchant's Favor" % (", " if out else "", recipe["favor"])
    return out


def reference_rows(recipes, meta):
    """One row per recipe, sorted by profession, required skill (unknown last), name."""
    rows = []
    for sid, r in recipes.items():
        m = meta.get(sid, {})
        rows.append({
            "id": sid, "name": m.get("name", ""), "profession": m.get("profession", ""),
            "learn": str(r["learn"]) if "learn" in r else "?",
            "colors": "/".join(str(c) for c in r.get("colors", [])),
            "makes": str(r.get("makes", "")), "source": _sources(r), "status": m.get("status", ""),
            "items": ",".join(str(i) for i in r.get("items", [])),
            "reagents": " ".join("%dx%d" % (item, n) for item, n in r.get("reagents", [])),
            # Ids for LibForeverRecipes (#642, its #7): digits, single spaces, empty for none.
            "station": str(r["station"]) if r.get("station") else "",
            "tools": " ".join(str(c) for c in r.get("tools", [])),
            "toolitems": " ".join(str(i) for i in r.get("toolitems", [])),
            # For LibForeverRecipes too (AltStable#697, its #20): an item whose own
            # required skill is not `learn`, as "item:rank" pairs, and the cooldown
            # label the recipe is filed under, exactly as written (synced: its
            # spelling is an id). Empty for none.
            "ilearn": " ".join("%d:%d" % (item, rank) for item, rank in r.get("ilearn", [])),
            "cd": r.get("cd", ""),
        })
    rows.sort(key=lambda x: (x["profession"], int(x["learn"]) if x["learn"] != "?" else 99999,
                             x["name"], x["id"]))
    return rows


REFERENCE_COLUMNS = ["id", "profession", "learn", "colors", "makes", "source", "status", "items", "reagents",
                     "station", "tools", "toolitems", "ilearn", "cd", "name"]


def render_reference_tsv(rows):
    out = ["\t".join(REFERENCE_COLUMNS)]
    for r in rows:
        out.append("\t".join(str(r[c]).replace("\t", " ") for c in REFERENCE_COLUMNS))
    return "\n".join(out) + "\n"


def render_reference_md(rows, source):
    date = source.rsplit(" ", 1)[-1]
    lines = [
        "# WoW: Forever recipes - Wowhead snapshot %s" % date,
        "",
        "Every recipe on Wowhead's Forever profession pages, as turned into the Professions",
        "plugin's data by `AltStable/Tools/RecipeData/gen-recipes.py`. %d recipes; the raw TSV" % len(rows),
        "is next to this file.",
        "",
        "**Wowhead's list, the client's numbers where it has them.** The client lists a profession's",
        "recipes only while its window is open, and that list is the authority for what a character",
        "can see. Where the two disagree the client wins. Every crafting spell the client's tables",
        "have is either here, a Season of Discovery recipe, or one of Classic's never-shipped",
        "recipes the generator names (NEVER_SHIPPED); a run stops on any other.",
        "The required skill is the recipe item's own (ItemSparse), else Wowhead's no higher than the",
        "client's yellow; the colours are the client's (SkillLineAbility) where it has them (#632).",
        "",
        "Columns: spell ID (= the client's recipe ID), required skill (`?` = unknown - not 0),",
        "difficulty thresholds (orange/yellow/green/grey), crafted item ID (empty",
        "for enchants), the recipe items that teach it (the client's link, else by name),",
        "sources, and Wowhead's change flag against Vanilla (`new` = Forever-only).",
        "Profession spells (ranks, specialisations, Find Herbs, Smelting...) are not recipes and",
        "are left out, and so are Season of Discovery recipes (the client files them under a",
        "\"SEASON OF DISCOVERY\" trade skill category; Forever does not offer them).",
        "",
        "**Diffing:** rerun the generator after a patch. The file is named by the snapshot date,",
        "which only moves when a recipe changed.",
    ]
    current = None
    for r in rows:
        if r["profession"] != current:
            current = r["profession"]
            n = sum(1 for x in rows if x["profession"] == current)
            lines += ["", "## %s (%d)" % (current, n), "",
                      "| ID | Name | Skill | Colours | Makes | Taught by | Source | Status |",
                      "|---:|---|---:|---|---:|---|---|---|"]
        lines.append("| %d | %s | %s | %s | %s | %s | %s | %s |" % (
            r["id"], r["name"].replace("|", "/"), r["learn"], r["colors"], r["makes"],
            r["items"], r["source"], r["status"]))
    return "\n".join(lines) + "\n"


def write_reference(directory, recipes, meta, source, log):
    if not directory or not os.path.isdir(directory):
        log("reference: %r not found - skipped" % directory)
        return
    rows = reference_rows(recipes, meta)
    stem = os.path.join(directory, "forever-recipes-%s" % source.rsplit(" ", 1)[-1])
    with open(stem + ".md", "w", encoding="utf-8", newline="\n") as f:
        f.write(render_reference_md(rows, source))
    with open(stem + ".tsv", "w", encoding="utf-8", newline="\n") as f:
        f.write(render_reference_tsv(rows))
    log("wrote %s.md / .tsv" % stem)


# ---------------------------------------------------------------------------
# The pages, from the shared Wowhead tool's store
# ---------------------------------------------------------------------------

def build(log, meta=None, favor=None, teaches=None, page=store_page):
    """All recipes, merged across pages, with the recipe items that teach them.
    `meta`, when given, collects each kept recipe's name, profession and Wowhead
    change status for the reference. `teaches` is the client's item -> spell.
    `page(url, listview)` -> (rows, date saved)."""
    recipes, names = {}, {}
    for path, skill_line in PROFESSIONS:
        url = "%s/spells/%s" % (BASE, path)
        records, saved = page(url, "spells")
        check_page(records, skill_line, path)
        kept = 0
        for rec in records:
            recipe = recipe_from_record(rec)
            if recipe is not None:
                merge(recipes, int(rec["id"]), recipe, path)
                kept += 1
                names.setdefault(int(rec["id"]), rec.get("name") or "")
                if meta is not None:
                    meta.setdefault(int(rec["id"]), {
                        "name": rec.get("name") or "",
                        # The spell's own line: a page can carry a neighbour's spell.
                        "profession": PROFESSION_NAMES.get(
                            skill_line if skill_line in recipe["skill"] else recipe["skill"][0],
                            str(recipe["skill"][0])),
                        "status": (rec.get("envChange") or {}).get("status") or "",
                    })
        log("%-30s %4d rows, %4d recipes (saved %s)" % (path, len(records), kept, saved))
    kept_ids = add_kept(recipes, names, meta, KEEP)
    log("%-30s %4d recipes no page lists: %s" % ("KEEP", len(kept_ids), ", ".join(map(str, kept_ids))))

    seen_items = set()
    for subclass, skill_line in RECIPE_ITEM_PAGES:
        url = "%s/items/recipes/%s" % (BASE, RECIPE_ITEM_SLUGS[subclass])
        items, saved = page(url, "items")
        check_item_page(items, subclass, "items=9.%d" % subclass)
        linked, unmatched, ambiguous = link_items(recipes, names, items, skill_line, subclass, ITEM_OVERRIDES,
                                                  teaches)
        seen_items.update(int(i["id"]) for i in items if i.get("subclass") == subclass)
        log("%-30s %4d items, %4d linked, %3d unmatched, %2d ambiguous (saved %s)"
            % ("items=9.%d (%s)" % (subclass, PROFESSION_NAMES[skill_line]), len(items),
               linked, unmatched, ambiguous, saved))
    rows = favor if favor is not None else favor_rows()
    priced, unlinked = apply_favor(recipes, names, rows, teaches)
    log("%-30s %4d items, %4d recipe items priced, %d unlinked%s"
        % ("currency=3402 (Favor)", len(rows), priced, len(unlinked),
           (": %s" % unlinked) if unlinked else ""))
    # An override may name an item only the Favor page lists (newer than the listings).
    seen_items.update(int(r["id"]) for r in rows if r.get("classs") == RECIPE_CLASS)
    stale = sorted(set(ITEM_OVERRIDES) - seen_items)
    if stale:
        raise DataError("ITEM_OVERRIDES names items no listing has any more: %s" % stale)
    link_kept(recipes, kept_ids, teaches)
    return recipes


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--check", action="store_true", help="compare with the committed file; write nothing")
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--names-out", default=None,
                    help="RecipeNames.lua (default: the plugin's with the default --out, else beside --out)")
    ap.add_argument("--reference", default=REFERENCES,
                    help="folder for the human-readable .md/.tsv reference ('' to skip)")
    ap.add_argument("--client-db", default=CLIENT_DB,
                    help="folder with the client's SkillLineAbility / TradeSkillCategory CSVs")
    ap.add_argument("--client-build", default=None,
                    help="use this build's client tables (e.g. 1.60.1.71139), all of them, or fail")
    ap.add_argument("--no-hotfixes", action="store_true",
                    help="read the build files alone, without Blizzard's server hotfixes (#668)")
    args = ap.parse_args(argv)

    def log(msg):
        print(msg, flush=True)

    lookup = hotfix_lookup(args.client_db, args.no_hotfixes)
    # --check writes nothing, the shared store included: it compares instead.
    client = load_client(args.client_db, log, args.client_build, lookup,
                         refresh_hotfixes if lookup and not args.check else None)
    if lookup and args.check:
        hotfixes_fresh(client["build"], client["hotfixes_checked"], log)   # before the pages: a missing table fails fast
    meta = {}
    recipes = build(log, meta, teaches=client["teaches"])
    dropped = drop_season(recipes, meta, client["season"])
    log("left out %d Season of Discovery recipes" % len(dropped))
    if dropped:
        log("  %s%s" % (", ".join(map(str, dropped[:40])), " ..." if len(dropped) > 40 else ""))
    dropped = drop_season(recipes, meta, client["uncategorized"], "uncategorized")
    log("left out %d with no trade-skill category (#725)%s"
        % (len(dropped), (": " + ", ".join(map(str, dropped))) if dropped else ""))
    gaps, stale = client_gaps(recipes, client)
    if gaps or stale:
        raise DataError(
            "%s%s" % (
                ("the client (%s) has crafting spells no saved page lists: %s. Look each one up "
                 "on Wowhead: a real recipe means the pages are out of date (save them again and "
                 "ingest them), a Classic recipe that never shipped goes into NEVER_SHIPPED. "
                 % (client["build"], ", ".join(map(str, gaps)))) if gaps else "",
                ("NEVER_SHIPPED names recipes the pages now list: %s. Take them out."
                 % ", ".join(map(str, stale))) if stale else ""))
    log("client check: every crafting spell is a recipe, Season of Discovery, or one of %d never shipped"
        % len(NEVER_SHIPPED))
    kept_src = apply_source_keep(recipes, SOURCE_KEEP)
    log("sources: %d kept from before Wowhead dropped them (SOURCE_KEEP)" % len(kept_src))
    old_text = ""
    if os.path.exists(args.out):
        with open(args.out, encoding="utf-8") as f:
            old_text = f.read()
    old_rows = recipes_in_lua(old_text)
    lost = lost_sources(recipes, old_rows)
    if lost:
        raise DataError("Wowhead gives no source any more for %s, which %s had one for. Check each on "
                        "Wowhead; if the source is still right, add it to SOURCE_KEEP."
                        % (", ".join(map(str, lost)), os.path.basename(args.out)))
    ours, theirs, none, disagree = apply_reagents(recipes, client["reagents"])
    log("reagents: %d from the client, %d from Wowhead only, %d with none" % (ours, theirs, none))
    if disagree:
        log("  Wowhead disagreed on %d (the client's kept): %s%s"
            % (len(disagree), ", ".join(map(str, disagree[:40])), " ..." if len(disagree) > 40 else ""))
    skill = apply_skill(recipes, client)
    for key, what in (("auto", "learned by themselves at the client's rank"),
                      ("item", "learned at their recipe item's skill rank"),
                      ("capped", "learned no higher than the client's yellow"),
                      ("colors", "with the client's colours")):
        ids = skill[key]
        log("skill: %d %s%s" % (len(ids), what,
                                (": %s%s" % (", ".join(map(str, ids[:40])), " ..." if len(ids) > 40 else ""))
                                if ids else ""))
    stations, tools = apply_requirements(recipes, client)
    log("needs: %d recipes made at a station (%d kinds), %d with tools (%d kinds), %d with a tool item"
        % (sum(1 for r in recipes.values() if r.get("station")), len(stations),
           sum(1 for r in recipes.values() if r.get("tools")), len(tools),
           sum(1 for r in recipes.values() if r.get("toolitems"))))
    groups = apply_cooldowns(recipes, {sid: m.get("name") or "" for sid, m in meta.items()}, client["cooldowns"])
    for label in sorted(groups):
        log("cooldown %-22s %s" % (label, ", ".join(map(str, groups[label]))))

    # `source` names the snapshot the content came from. It changes only when the
    # content does, so a rerun that finds nothing new writes the same bytes.
    probe = recipes_in_lua(render_lua(recipes, ""))
    # A committed file whose source line no longer reads back gets today's date,
    # not `source = null` for ever after (review of #130).
    source = (probe == old_rows and source_line(old_text)) or \
        "wowhead forever %s" % time.strftime("%Y-%m-%d")
    text = render_lua(recipes, source, stations, tools, client["hotfixed"])
    # The names the plugin ships: the plugin's file only with the default --out,
    # so a test's run elsewhere never writes into the plugin.
    names_out = args.names_out or (NAMES_OUT if os.path.abspath(args.out) == os.path.abspath(OUT)
                                   else os.path.join(os.path.dirname(args.out), "RecipeNames.lua"))
    names_text = render_names(stations, tools)
    old_names = ""
    if os.path.exists(names_out):
        with open(names_out, encoding="utf-8") as f:
            old_names = f.read()
    # --check compares the WHOLE files: a change to the header or the row format
    # is a change too, not only a changed recipe.
    unchanged = text == old_text and names_text == old_names

    added = sorted(set(probe) - set(old_rows))
    removed = sorted(set(old_rows) - set(probe))
    changed = sorted(k for k in set(probe) & set(old_rows) if probe[k] != old_rows[k])
    log("%d recipes: %d added, %d removed, %d changed" % (len(probe), len(added), len(removed), len(changed)))
    for label, ids in (("added", added), ("removed", removed), ("changed", changed)):
        if ids:
            log("  %s: %s%s" % (label, ", ".join(map(str, ids[:40])), " ..." if len(ids) > 40 else ""))

    if args.check:
        return 0 if unchanged else 1
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    log("wrote %s" % args.out)
    with open(names_out, "w", encoding="utf-8", newline="\n") as f:
        f.write(names_text)
    log("wrote %s" % names_out)
    write_reference(args.reference, recipes, meta, source, log)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except DataError as e:
        print("ERROR: %s - nothing written" % e, file=sys.stderr)
        sys.exit(2)
