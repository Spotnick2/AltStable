#!/usr/bin/env python
r"""Generate BisData.lua, the best-in-slot lists, from Wowhead's Forever guides (#16).

    python Tools/BisData/gen-bis.py            # write BisData.lua
    python Tools/BisData/gen-bis.py --check    # compare with the committed file, write nothing

The input is the reference TSV in C:\Projects\WoW\References\Forever\bis\
(forever-bis-<date>.tsv, the newest unless --tsv names one). That file is read from
Wowhead's per-spec BiS guides, saved by hand through a browser: its .md says how,
and how to rebuild it. Nothing here touches the network.

Facts only, as RecipeData.lua is: item IDs and the guide's grade for each. No
names: the client resolves them in the player's own language.

Per list (one per guide: 28, Feral has two) and per slot group, each item the
guide names, with its best grade:
  BiS, Ranked BiS, Near BiS, Pre-BiS, Budget, Great, Good, Option, or Listed (in a table
  with no grade). Only BiS gets the sheet's check and counts (GRADES, below).
A grade the guide gives only in a situation ("BiS against Undead", "BiS (when AoE
involved)") is kept as that text with a leading "~", so the sheet can say it
without counting it. Several lists of a guide name the same item: its best general
grade wins, a situational one only when there is no general one.

The pre-raid set (#674), per list where the guide has one (6 guides): its item
IDs per slot group in the guide's order, and `from`, the level it counts from:
the median required level of its items that have one. Many quest rewards and
dungeon drops have no requirement, so no single item can say. A BiS set counts
from the level cap (#673; Codex on #676). A character wearing no piece of the
BiS set outside the pre-raid set counts against this one (Bis.lua).

Faction counterparts (Codex on #676), for every list: `alike` pairs the items a
guide names in one cell with identical stats (the TSV's same_as: Songstone of
Ironforge and Eye of Orgrimmar), so either fills the place; `side` says whose
each is, where SIDES below knows, so the sheet suggests the character's own.

The Feral split (owner, 2026-12-15): a druid with points in Thick Hide is a bear.
The sheet reads that from the talent build string the Roster stores (Blizzard's
loadout format: a 152-bit header, then one record per node of the class tree in
ascending node ID). So the generator also writes where Thick Hide's record is:
the druid tree's node count and the node's position, from the client tables.
"""
import argparse
import csv
import statistics
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "BisData.lua")
REFERENCES = r"C:\Projects\WoW\References\Forever"
BIS_DIR = os.path.join(REFERENCES, "bis")
CLIENT_DB = os.path.join(REFERENCES, "db")

# The druid's Thick Hide (3 ranks, "Requires Druid": seen in game, 2026-12-15):
# TraitNode 104942 in TraitTree 1089, measured on 1.60.1.71427.
DRUID_TREE = "1089"
THICK_HIDE_NODE = 104942
# The druid's spec ID, which a build string's header carries (the Roster's
# stored `spec`, 1.60.1.71427). The priest tree has 52 nodes too, so only this
# tells a druid's string from a priest's.
DRUID_SPEC = 1484

# BiS: in the guide's BiS set (raid, true, alternative), or top of a slot
# ranking in a guide with no set. Ranked BiS: top of a slot ranking in a guide
# whose BiS set picks something else (written before the raids, or without set
# bonuses: Shadow's Arcanoweave Cloak against the set's Astral Veil). Near BiS:
# the guide's own "Near BiS" (Retribution). Pre-BiS and
# Budget: the guide's pre-raid and budget sets. The TSV's extractor decides these.
GRADES = ["BiS", "Ranked BiS", "Near BiS", "Pre-BiS", "Budget", "Great", "Good", "Option", "Listed"]
SLOTS = ["head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist", "legs", "feet",
         "ring", "trinket", "mainhand", "offhand", "twohand", "ranged"]
# A BiS set, and a set whose items have no required level at all, count from
# the level cap.
MAX_LEVEL = 60
# Whose each faction counterpart is: the quest or battleground faction that
# gives it. Every item in a `same_as` pair should be here; a pair without
# sides still counts either item, and suggests the guide's.
SIDES = {
    12543: "Alliance", 12545: "Horde",     # The Princess's Surprise (4363) / The Princess Saved? (4004)
    7673: "Alliance", 7888: "Horde",       # Talvash's / Jarkal's Enhancing Necklace (quest rewards)
    19514: "Alliance", 19510: "Horde",     # Protector's / Legionnaire's Band (Arathi Basin)
    19522: "Alliance", 19518: "Horde",     # Lorekeeper's / Advisor's Ring (Arathi Basin)
}
# The tiers of a guide's pre-raid set table (the extractor's set_tier).
PRERAID_TIER = "Pre-BiS"

# The guides' spec names as the sheet shows them, where the URL slug isn't it.
LABELS = {"feral-dps": "Feral (cat)", "feral-tank": "Feral (bear)"}


class DataError(Exception):
    pass


def newest(pattern):
    found = sorted(glob.glob(pattern))
    if not found:
        raise DataError("nothing matches %s" % pattern)
    return found[-1]


def read_tsv(path):
    try:
        with open(path, encoding="utf-8", newline="") as f:
            return list(csv.DictReader(f, delimiter="\t"))
    except OSError as e:
        raise DataError("can't read %s: %s" % (path, e.strerror or e))


def label(spec):
    return LABELS.get(spec) or " ".join(w.capitalize() for w in spec.split("-"))


def grade_of(row):
    """(rank, grade): rank orders grades (lower is better, general before situational)."""
    grade = row["tier"] or "Listed"
    if grade not in GRADES:
        raise DataError("unknown tier %r for item %s in %s/%s" % (row["tier"], row["item_id"], row["class"], row["spec"]))
    if row["situational"]:
        return len(GRADES) + GRADES.index(grade), "~" + row["rank"].strip()
    return GRADES.index(grade), grade


def from_level(levels):
    """The median required level of a set's items that have one (median_low:
    always one of them), or the level cap when none has one."""
    levels = [v for v in levels.values() if v > 0]
    return statistics.median_low(levels) if levels else MAX_LEVEL


def required(row):
    v = row.get("required_level")
    if v is None:
        raise DataError("the TSV has no required_level column (rebuild it with the extractor)")
    if not v.isdigit():
        raise DataError("required level %r for item %s" % (v, row["item_id"]))
    return int(v)


def build(rows):
    """{ "class/spec": { "label", "guide", "slots": { slot: [(item, grade), ...] },
    "from", "preraid" } }, each slot in grade order, then the guide's order;
    preraid None or { "from", "slots": { slot: [item, ...] } }."""
    lists = {}
    for i, r in enumerate(rows):
        key = "%s/%s" % (r["class"], r["spec"])
        if r["slot"] not in SLOTS:
            raise DataError("unknown slot %r in %s" % (r["slot"], key))
        if not r["item_id"].isdigit():
            raise DataError("item id %r in %s" % (r["item_id"], key))
        entry = lists.setdefault(key, {"label": label(r["spec"]), "guide": r["guide"], "slots": {},
                                       "pre": {}, "preReq": {}})
        if entry["guide"] != r["guide"]:
            raise DataError("%s comes from two guides" % key)
        level = required(r)
        if r["list"] == "overview" and r["tier"] == PRERAID_TIER:
            ids = entry["pre"].setdefault(r["slot"], [])
            if int(r["item_id"]) not in ids:
                ids.append(int(r["item_id"]))
            entry["preReq"][int(r["item_id"])] = level
        slot = entry["slots"].setdefault(r["slot"], {})
        item = int(r["item_id"])
        rank, grade = grade_of(r)
        if item not in slot or (rank, i) < slot[item][:2]:
            if item in slot:
                i = min(i, slot[item][1])
            slot[item] = (rank, i, grade)
    out = {}
    for key, entry in lists.items():
        slots = {}
        for slot, items in entry["slots"].items():
            slots[slot] = [(item, g) for item, (_, _, g) in sorted(items.items(), key=lambda kv: kv[1][:2])]
        pre = None
        if entry["pre"]:
            pre = {"from": from_level(entry["preReq"]), "slots": entry["pre"]}
        out[key] = {"label": entry["label"], "guide": entry["guide"], "slots": slots, "preraid": pre}
    return out


def alike(rows):
    """{ item: counterpart } from the TSV's same_as, both ways. An item with two
    counterparts, or a pair one side of which SIDES knows and the other not (or
    the same), stops the run."""
    out = {}
    for r in rows:
        for other in (r.get("same_as") or "").split():
            a, b = int(r["item_id"]), int(other)
            for x, y in ((a, b), (b, a)):
                if out.get(x, y) != y:
                    raise DataError("item %d has two counterparts (%d, %d)" % (x, out[x], y))
                out[x] = y
    for a, b in out.items():
        if (a in SIDES) != (b in SIDES) or (a in SIDES and SIDES[a] == SIDES[b]):
            raise DataError("counterparts %d and %d need opposite sides in SIDES" % (a, b))
    return out


def thick_hide(client_db):
    """(the druid tree's node count, Thick Hide's 1-based position in it, the build read)."""
    path = newest(os.path.join(client_db, "forever-traitnode-*.csv"))
    build_name = re.search(r"forever-traitnode-(.+)\.csv$", os.path.basename(path)).group(1)
    nodes = sorted(int(r["ID"]) for r in read_tsv_csv(path) if r["TraitTreeID"] == DRUID_TREE)
    if THICK_HIDE_NODE not in nodes:
        raise DataError("Thick Hide's node %d is not in tree %s at %s" % (THICK_HIDE_NODE, DRUID_TREE, build_name))
    return len(nodes), nodes.index(THICK_HIDE_NODE) + 1, build_name


def read_tsv_csv(path):
    with open(path, encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def lua_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def render(lists, source, feral, pairs=None):
    # The build stays out of the file: with it, --check failed at every new
    # build's tables though no data had changed (71427 against 71619).
    count, position, _ = feral
    pairs = pairs or {}
    out = [
        "-- BisData.lua: GENERATED by Tools/BisData/gen-bis.py from %s. Do not edit by hand." % source,
        "-- Best-in-slot lists from Wowhead's Forever class guides (Phase 1), one per guide:",
        "-- per slot group, each item the guide names with its best grade (BiS, Ranked BiS, Near BiS,",
        "-- Pre-BiS, Budget, Great, Good, Option, Listed; \"~text\" when only in a situation). Facts",
        "-- only: the client names the items. The guides will change; so will this file (#16).",
        "-- `preraid`: the guide's pre-raid set, where it has one, with `from`, the level it counts",
        "-- from (#673, #674). A BiS set counts from 60.",
        "AltStable.BisData = {",
        "    source = %s," % lua_string(source),
        "    -- Where Thick Hide's record sits in a druid's talent build string (Bis.lua): the",
        "    -- druid's spec ID (the string's header), the tree's node count and the node's",
        "    -- 1-based position.",
        "    feral = { spec = %d, nodes = %d, thickHide = %d }," % (DRUID_SPEC, count, position),
        "    -- Faction counterparts: either fills the place; side says whose each is (#676).",
        "    alike = { %s }," % ", ".join("[%d] = %d" % (a, pairs[a]) for a in sorted(pairs)),
        "    side = { %s }," % ", ".join("[%d] = %s" % (a, lua_string(SIDES[a])) for a in sorted(pairs) if a in SIDES),
        "    lists = {",
    ]
    for key in sorted(lists):
        entry = lists[key]
        out.append("        [%s] = {" % lua_string(key))
        out.append("            label = %s," % lua_string(entry["label"]))
        out.append("            guide = %s," % lua_string(entry["guide"]))
        for slot in SLOTS:
            items = entry["slots"].get(slot)
            if items:
                parts = ", ".join("%d, %s" % (item, lua_string(g)) for item, g in items)
                out.append("            %s = { %s }," % (slot, parts))
        pre = entry.get("preraid")
        if pre:
            out.append("            preraid = {")
            out.append("                from = %d," % pre["from"])
            for slot in SLOTS:
                ids = pre["slots"].get(slot)
                if ids:
                    out.append("                %s = { %s }," % (slot, ", ".join(str(i) for i in ids)))
            out.append("            },")
        out.append("        },")
    out.append("    },")
    out.append("}")
    return "\n".join(out) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--tsv", help="the BiS TSV (default: the newest in %s)" % BIS_DIR)
    parser.add_argument("--client-db", default=CLIENT_DB, help="the client tables (for Thick Hide)")
    parser.add_argument("--out", default=OUT)
    parser.add_argument("--check", action="store_true", help="compare with --out, write nothing")
    args = parser.parse_args(argv)
    try:
        tsv = args.tsv or newest(os.path.join(BIS_DIR, "forever-bis-*.tsv"))
        rows = read_tsv(tsv)
        lists = build(rows)
        feral = thick_hide(args.client_db)
        text = render(lists, os.path.basename(tsv), feral, alike(rows))
    except DataError as e:
        print("ERROR: %s - nothing written" % e)
        return 2
    # Compared without line endings: git may check the file out with CRLF.
    old = None
    if os.path.exists(args.out):
        with open(args.out, encoding="utf-8", newline="") as f:
            old = f.read().replace("\r\n", "\n")
    print("%d lists, %d entries" % (len(lists), sum(len(v) for l in lists.values() for v in l["slots"].values())))
    print("Thick Hide read at client build %s" % feral[2])
    if args.check:
        print("BisData.lua is %s" % ("up to date" if old == text else "OUT OF DATE"))
        return 0 if old == text else 1
    if old != text:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        print("wrote %s" % args.out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
