------------------------------------------------------------
-- test_bis.lua - best in slot from Wowhead's Forever guides (#16)
--
-- Bis.lua over the real BisData.lua: which list a character gets (a choice,
-- else its talents, Thick Hide for a druid's second tree), the guide's grade
-- of a worn item, the count with ring and trinket pairs, and the words.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. (detail and ("  -- " .. detail) or "")) end
end
local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("tests/libshowcase.lua"); LoadShowcase("AltStable")
dofile("Theme.lua")
dofile("Skin.lua")
dofile("Prompt.lua")
assert(loadfile("Core.lua"))()
dofile("Scanner.lua")
dofile("Reputations.lua")
dofile("Config.lua")
dofile("Toasts.lua")
dofile("Columns.lua")
dofile("Cooldowns.lua")
dofile("BisData.lua")
dofile("Bis.lua")
dofile("RowRenderer.lua")
dofile("CharacterMenu.lua")
AltStable.EnsureConfigDefaults()

local B = AltStable.Bis
local D = AltStable.BisData

------------------------------------------------------------
-- A talent build string, written as Blizzard's exporter writes one
------------------------------------------------------------

local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
-- records: { [node] = "full" | "partial" | "granted" }, every other node unselected.
local function Encode(records, nodes, spec)
    local bits = {}
    local function put(value, width)
        for i = 0, width - 1 do bits[#bits + 1] = math.floor(value / 2 ^ i) % 2 end
    end
    put(2, 8); put(spec or 1484, 16)
    for _ = 1, 16 do put(0, 8) end
    for n = 1, nodes or D.feral.nodes do
        local r = records[n]
        if not r then put(0, 1)
        elseif r == "granted" then put(1, 1); put(0, 1)
        else
            put(1, 1); put(1, 1)
            if r == "partial" then put(1, 1); put(1, 6) else put(0, 1) end
            put(0, 1)
        end
    end
    local out = {}
    for i = 1, #bits, 6 do
        local v = 0
        for j = 0, 5 do v = v + (bits[i + j] or 0) * 2 ^ j end
        out[#out + 1] = ALPHA:sub(v + 1, v + 1)
    end
    return table.concat(out)
end

local TH = D.feral.thickHide
eq("the data places Thick Hide in the druid tree", TH > 0 and TH <= D.feral.nodes, true)

-- Real strings, as the Roster stored them on 1.60.1.71427.
local DRUID_5PTS = "CwcBpUhv2/yOLN4UI7kXaviD2CAAAAGAAAA"           -- 0/5/0, no Thick Hide
local PRIESTS = { "C8cBMtYhZ1uWZE1uIY8C7kB1vDAAMwMDGzMzMGDj5CgB",   -- 17/34/0
                  "C8cBMtYhZ1uWZE1uIY8C7kB1vPzMzMzYmTAcBgZYGAAYGA", -- 14/3/34
                  "C8cBW/5+8qz+X5Bg1Lu0M/5ueCAAAAMAAAA" }           -- 2/0/0

eq("a real druid build without Thick Hide", B.HasThickHide(DRUID_5PTS), false)
for i, p in ipairs(PRIESTS) do
    eq("a priest's build is not read as a druid's (" .. i .. ")", B.HasThickHide(p), nil)
end
eq("Thick Hide taken in full", B.HasThickHide(Encode({ [TH] = "full" })), true)
eq("Thick Hide at one rank of three", B.HasThickHide(Encode({ [TH] = "partial" })), true)
eq("Thick Hide granted, not bought, isn't a choice", B.HasThickHide(Encode({ [TH] = "granted" })), false)
eq("other talents around it, not Thick Hide",
   B.HasThickHide(Encode({ [1] = "full", [TH - 1] = "partial", [TH + 1] = "full", [D.feral.nodes] = "full" })), false)
eq("Thick Hide among others",
   B.HasThickHide(Encode({ [1] = "partial", [TH - 1] = "full", [TH] = "full", [D.feral.nodes] = "partial" })), true)
eq("a tree with one more node than the data says", B.HasThickHide(Encode({ [TH] = "full" }, D.feral.nodes + 6)), nil)
eq("a druid layout under another spec's ID", B.HasThickHide(Encode({ [TH] = "full" }, nil, 1487)), nil)
eq("a cut-off string", B.HasThickHide(Encode({ [TH] = "full" }):sub(1, 20)), nil)
eq("a character outside the alphabet", B.HasThickHide("C" .. ("!"):rep(40)), nil)
eq("no string", B.HasThickHide(nil), nil)
eq("  asked again, the same answer (memo)", B.HasThickHide(Encode({ [TH] = "full" })), true)

------------------------------------------------------------
-- Which list
------------------------------------------------------------

local talents = {}
AltStable.TalentSpec = function(guid) return talents[guid] end
local function char(guid, class, gear)
    local c = { guid = guid, class = class, name = guid }
    for slot, id in pairs(gear or {}) do c["gearid_" .. slot] = id end
    return c
end

local ORDER = {
    WARRIOR = { "warrior/arms", "warrior/fury", "warrior/protection" },
    PALADIN = { "paladin/holy", "paladin/protection", "paladin/retribution" },
    HUNTER  = { "hunter/beast-mastery", "hunter/marksmanship", "hunter/survival" },
    ROGUE   = { "rogue/assassination", "rogue/combat", "rogue/subtlety" },
    PRIEST  = { "priest/discipline", "priest/holy", "priest/shadow" },
    SHAMAN  = { "shaman/elemental", "shaman/enhancement", "shaman/restoration" },
    MAGE    = { "mage/arcane", "mage/fire", "mage/frost" },
    WARLOCK = { "warlock/affliction", "warlock/demonology", "warlock/destruction" },
    DRUID   = { "druid/balance", "druid/feral-dps", "druid/restoration" },
}
for class, keys in pairs(ORDER) do
    for i, want in ipairs(keys) do
        talents[class .. i] = { index = i, name = "localized" }
        eq(class .. " tree " .. i, (B.ListFor(char(class .. i, class))), want)
    end
end

talents.bear = { index = 2, build = Encode({ [TH] = "full" }) }
talents.cat = { index = 2, build = DRUID_5PTS }
talents.odd = { index = 2, build = PRIESTS[1] }
local key, how = B.ListFor(char("bear", "DRUID"))
eq("a druid with Thick Hide is a bear", key, "druid/feral-tank"); eq("  from its talents", how, "talents")
eq("a druid without it is a cat", (B.ListFor(char("cat", "DRUID"))), "druid/feral-dps")
key, how = B.ListFor(char("odd", "DRUID"))
eq("an unreadable build: the cat", key, "druid/feral-dps"); eq("  said to be a guess", how, "guess")
talents.tie = { name = nil, index = nil }
key, how = B.ListFor(char("tie", "MAGE"))
eq("no tree leads: no list", key, nil); eq("  and why", how, "none")
key, how = B.ListFor(char("never", "MAGE"))
eq("talents never read: no list", key, nil); eq("  and why", how, "unread")
key, how = B.ListFor(char("x", "MONK"))
eq("a class with no lists", key, nil); eq("  and why", how, "class")

B.Choose("cat", "druid/feral-tank")
key, how = B.ListFor(char("cat", "DRUID"))
eq("a chosen list beats the talents", key, "druid/feral-tank"); eq("  said to be chosen", how, "chosen")
eq("  stored per character", AltStableConfig.bisList.cat, "druid/feral-tank")
B.Choose("MAGE1", "warrior/arms")
eq("another class's list is ignored", (B.ListFor(char("MAGE1", "MAGE"))), "mage/arcane")
B.Choose("MAGE1", "nonsense/list")
eq("an unknown list is ignored", (B.ListFor(char("MAGE1", "MAGE"))), "mage/arcane")
B.Choose("cat", nil); B.Choose("MAGE1", nil)
eq("back to the talents", (B.ListFor(char("cat", "DRUID"))), "druid/feral-dps")

local reachable = {}
for class in pairs(ORDER) do for _, l in ipairs(B.ListsFor(class)) do reachable[l.key] = l.label end end
local all, missing = 0, {}
for k in pairs(D.lists) do all = all + 1; if not reachable[k] then missing[#missing + 1] = k end end
eq("every list in the data is some class's", #missing, 0)
eq("  28 lists", all, 28)
eq("the druid has four lists", #B.ListsFor("DRUID"), 4)
eq("  the bear labelled", reachable["druid/feral-tank"], "Feral (bear)")

------------------------------------------------------------
-- Grades
------------------------------------------------------------

local function first(key, group, grade)
    local flat = D.lists[key][group]
    for i = 1, #flat - 1, 2 do if flat[i + 1] == grade then return flat[i] end end
end
local function anyGrade(key, group, test)
    local flat = D.lists[key][group]
    for i = 1, #flat - 1, 2 do if test(flat[i + 1]) then return flat[i], flat[i + 1] end end
end

for k, l in pairs(D.lists) do
    for group, flat in pairs(l) do
        if type(flat) == "table" then
            check(k .. " " .. group .. " pairs up", #flat % 2 == 0)
        end
    end
end

-- Discipline's Wowhead list has a BiS one-hander, off hand and staff alike,
-- so it carries every weapon case below.
local ARCANE = "priest/discipline"
local staff = first(ARCANE, "twohand", "BiS")
eq("a BiS two-hander is BiS in the main hand", B.Grade(ARCANE, "mainhand", staff), "BiS")
eq("  not in the off hand", B.Grade(ARCANE, "offhand", staff), nil)
local ring = first(ARCANE, "ring", "BiS")
eq("ring 1 looks in the rings", B.Grade(ARCANE, "ring1", ring), "BiS")
eq("ring 2 too", B.Grade(ARCANE, "ring2", ring), "BiS")
eq("an item the guide doesn't name", B.Grade(ARCANE, "head", 1), nil)
eq("no item", B.Grade(ARCANE, "head", 0), nil)
local function lesser(key, group)
    local flat = D.lists[key][group]
    for i = 1, #flat - 1, 2 do
        if flat[i + 1] ~= "BiS" and flat[i + 1]:sub(1, 1) ~= "~" then return flat[i] end
    end
end
local great = lesser(ARCANE, "head")
check("a lesser grade as the guide gives it", B.Grade(ARCANE, "head", great) ~= "BiS"
      and B.Grade(ARCANE, "head", great) ~= nil, tostring(great))
local sitKey, sitItem, sitGrade
for k, l in pairs(D.lists) do
    for _, group in ipairs({ "mainhand", "twohand", "trinket", "ring", "offhand" }) do
        if l[group] and not sitItem then
            local id, g = anyGrade(k, group, function(g) return g:sub(1, 1) == "~" end)
            if id then sitKey, sitItem, sitGrade = k, id, g end
        end
    end
end
check("the data has a situational grade", sitItem ~= nil)
local ROGUE = "rogue/combat"
local mh = B.Best(ROGUE, "mainhand")[1]
-- The off hand is the guide's off-hand list only (Codex on #672): Combat's
-- main-hand BiS isn't its off-hand BiS.
check("a main-hand BiS is not off-hand BiS", B.Grade(ROGUE, "offhand", mh) ~= "BiS", tostring(mh))
eq("  it is in the main hand", B.Grade(ROGUE, "mainhand", mh), "BiS")
local ohBest = B.Best(ROGUE, "offhand")
check("the off hand's suggestions are what it grades BiS", #ohBest > 0)
for _, id in ipairs(ohBest) do eq("  " .. id, B.Grade(ROGUE, "offhand", id), "BiS") end

------------------------------------------------------------
-- The count
------------------------------------------------------------

-- A full BiS set for a list, from its own data.
local function fullSet(key)
    local g = {}
    for _, slot in ipairs(B.SLOTS) do
        if not B.PARTNER[slot] then
            local best = B.Best(key, slot)
            if best[1] then g[slot] = best[1] end
        end
    end
    local rings, trinkets = B.Best(key, "ring1"), B.Best(key, "trinket1")
    g.ring1, g.ring2 = rings[1], rings[2]
    g.trinket1, g.trinket2 = trinkets[1], trinkets[2]
    return g
end

local rset = fullSet(ROGUE)
rset.offhand = mh
local rhave, rslots, rmiss = B.Count(char("r", "ROGUE", rset), ROGUE)
eq("a main-hand BiS in the off hand leaves the off hand to fill", rhave, rslots - 1)
eq("  the off hand is missing", rmiss[1], "offhand")

local FROST = "priest/discipline"
local set = fullSet(FROST)
set.mainhand, set.offhand = first(FROST, "mainhand", "BiS"), first(FROST, "offhand", "BiS")
local have, slots, miss = B.Count(char("f", "PRIEST", set), FROST)
eq("a full set: every slot", have, slots)
eq("  17 slots (one-hander and off hand)", slots, 17)
eq("  nothing missing", #miss, 0)

local less = {}
for k, v in pairs(set) do less[k] = v end
less.head = great
have, slots, miss = B.Count(char("f", "PRIEST", less), FROST)
eq("a lesser head: one fewer", have, slots - 1)
eq("  the head is missing", miss[1], "head")

local swapped = {}
for k, v in pairs(set) do swapped[k] = v end
swapped.ring1, swapped.ring2 = set.ring2, set.ring1
eq("rings either way round count", (B.Count(char("f", "PRIEST", swapped), FROST)), have + 1)

local twin = {}
for k, v in pairs(set) do twin[k] = v end
twin.ring2 = set.ring1
have, slots, miss = B.Count(char("f", "PRIEST", twin), FROST)
eq("two copies of one BiS ring fill one ring slot", have, slots - 1)
eq("  the other ring slot is missing", miss[#miss], "ring2")

local staffed = {}
for k, v in pairs(set) do staffed[k] = v end
staffed.mainhand, staffed.offhand = first(FROST, "twohand", "BiS"), nil
have, slots = B.Count(char("f", "PRIEST", staffed), FROST)
eq("a BiS staff: no off hand to fill", slots, 16)
eq("  all filled", have, 16)

-- A one-hander with nothing in the off hand: the client says it's one-handed.
local realInstant = AltStable.API.GetItemInfoInstant
local oneHand = first(FROST, "mainhand", "BiS")
AltStable.API.GetItemInfoInstant = function(id) return id, "Weapon", "Sword", "INVTYPE_WEAPON" end
local bare = {}
for k, v in pairs(set) do bare[k] = v end
bare.mainhand, bare.offhand = oneHand, nil
have, slots, miss = B.Count(char("f", "PRIEST", bare), FROST)
eq("a one-hander alone: the off hand still counts", slots, 17)
eq("  and is missing", miss[1], "offhand")
AltStable.API.GetItemInfoInstant = function() return nil end
eq("  the client can't say: taken as a two-hander", select(2, B.Count(char("f", "PRIEST", bare), FROST)), 16)
AltStable.API.GetItemInfoInstant = function(id) return id, "Weapon", "Staff", "INVTYPE_WEAPON" end
eq("the guide's two-hander list decides first", select(2, B.Count(char("f", "PRIEST", staffed), FROST)), 16)
AltStable.API.GetItemInfoInstant = realInstant

-- A list with one BiS ring has one ring slot.
local oneRing
for k, l in pairs(D.lists) do
    if #B.Best(k, "ring1") == 1 and not oneRing then oneRing = k end
end
check("some list has a single BiS ring", oneRing ~= nil)
if oneRing then
    local _, s1, m1 = B.Count(char("r", "X", {}), oneRing)
    local rings = 0
    for _, s in ipairs(m1) do if s == "ring1" or s == "ring2" then rings = rings + 1 end end
    eq("  only one ring slot is missing", rings, 1)
end

local wears = char("w", "PRIEST", { ring1 = set.ring1 })
local still = B.Missing(wears, FROST, "ring2")
check("the other ring slot doesn't suggest the ring worn in this one",
      still[1] ~= set.ring1, tostring(still[1]))

-- The owner's Shadow priest, 2026-12-15: four checks where Wowhead's Raid set
-- has one. The cloak, boots and ring were in the guide's Pre-Raid and Budget
-- sets, and every set read as BiS. Only the set in the Raid BiS tab is BiS now.
local SHADOW = "priest/shadow"
local priest = char("p", "PRIEST", {
    head = 276877, neck = 279833, shoulder = 11624, back = 272411, chest = 1716, wrist = 13958,
    hands = 18387, waist = 12589, legs = 13170, feet = 11822, ring1 = 12545, ring2 = 275043,
    trinket1 = 13968, trinket2 = 270225, mainhand = 18534, ranged = 20082 })
local ph, ps = B.Count(priest, SHADOW)
eq("the owner's priest: one BiS (Eye of the Beast)", ph, 1)
eq("  Eye of the Beast is BiS", B.Grade(SHADOW, "trinket1", 13968), "BiS")
eq("  the cloak a slot ranking calls BiS is Ranked BiS", B.Grade(SHADOW, "back", 272411), "Ranked BiS")
local cloak = B.SlotLines(priest, SHADOW, "back", 272411)
eq("  and says so", cloak[1] and cloak[1][1], "Top of the Shadow slot ranking, but not in its BiS set")
-- Codex on #672: Retribution's "Near BiS" is its own grade, not pre-raid.
local RET = "paladin/retribution"
eq("Near BiS stays Near BiS", B.Grade(RET, "back", 272414), "Near BiS")
local furs = B.SlotLines(char("r", "PALADIN", {}), RET, "back", 272414)
eq("  and says so", furs[1] and furs[1][1], "Near best in slot for Retribution")
local boots = B.SlotLines(priest, SHADOW, "feet", 11822)
eq("  the boots say budget", boots[1] and boots[1][1], "In the Shadow budget set")
eq("  the boots are budget", B.Grade(SHADOW, "feet", 11822), "Budget")
eq("  the Raid set's cloak is BiS", B.Best(SHADOW, "back")[1] ~= 272411, true)
for _, slot in ipairs(B.SLOTS) do
    local g = B.Grade(SHADOW, slot, priest["gearid_" .. slot])
    check("  no other check (" .. slot .. ")", slot == "trinket1" or g ~= "BiS", tostring(g))
end

------------------------------------------------------------
-- Words
------------------------------------------------------------

local names, asked = {}, {}
C_Item = C_Item or {}
C_Item.GetItemNameByID = function(id) return names[id] end
C_Item.RequestLoadItemDataByID = function(id) asked[#asked + 1] = id end
names[set.head] = "Frosty Hat"

talents.cellmage = { index = 1 }
local mageChar = char("cellmage", "PRIEST", less)
asked = {}
local text = B.CountText(mageChar)
eq("the cell text asks the item cache nothing (Codex on #672)", #asked, 0)
local l1, l2, l3, lines = B.CountTip(mageChar)
check("the cell reads have/slots", text:find("16/17", 1, true) ~= nil, text)
check("  the tooltip says so", l1:find("16 of 17", 1, true) ~= nil, l1)
check("  names the list and where it came from", l2:find("Discipline", 1, true) and l2:find("talents", 1, true), l2)
check("  credits the guide", l3:find("Wowhead", 1, true) ~= nil, l3)
eq("  lists what's still to get", lines and lines[2] and lines[2][1], "Head")
check("  by name", lines[2][2]:find("Frosty Hat", 1, true) ~= nil, lines[2][2])
text = B.CountText(char("never", "MAGE"))
l1 = B.CountTip(char("never", "MAGE"))
check("no list: a dash", text:find("\226\128\148", 1, true) ~= nil, text)
check("  and why", l1 and l1:find("No best-in-slot", 1, true) ~= nil, l1)

local sl = B.SlotLines(mageChar, FROST, "head", great)
check("a lesser item: its grade", sl[1] and sl[1][1]:find("Discipline", 1, true) ~= nil, sl[1] and sl[1][1])
check("  and the BiS to get", sl[2] and sl[2][1]:find("Frosty Hat", 1, true) ~= nil, sl[2] and sl[2][1])
sl = B.SlotLines(mageChar, FROST, "head", set.head)
eq("a BiS item: one line", #sl, 1)
check("  saying so", sl[1][1]:find("Best in slot", 1, true) ~= nil, sl[1][1])
asked = {}
sl = B.SlotLines(mageChar, FROST, "neck", nil)
check("an empty slot: what to put there", sl[1] and sl[1][1]:find("Best in slot: item ", 1, true) ~= nil, sl[1] and sl[1][1])
check("  an uncached name is asked for", #asked > 0)
sl = B.SlotLines(mageChar, FROST, "head", 1)
check("an item the guide doesn't name", sl[1] and sl[1][1]:find("Not in the Discipline guide", 1, true) ~= nil, sl[1] and sl[1][1])
if sitItem then
    local sitSlot = sitGrade and (D.lists[sitKey].trinket and "trinket1") or "mainhand"
    for _, s in ipairs({ "mainhand", "offhand", "trinket1", "ring1" }) do
        if B.Grade(sitKey, s, sitItem) == sitGrade then sitSlot = s end
    end
    sl = B.SlotLines(char("s", "X"), sitKey, sitSlot, sitItem)
    eq("a situational grade says the situation", sl[1] and sl[1][1], sitGrade:sub(2) .. " for " .. D.lists[sitKey].label)
end
eq("no list: no lines", #B.SlotLines(mageChar, nil, "head", set.head), 0)

-- An empty off hand beside a two-hander suggests nothing (Codex on #672).
local staffMage = char("cellmage", "PRIEST", staffed)
eq("a staff worn: the empty off hand suggests nothing", #B.SlotLines(staffMage, FROST, "offhand", nil), 0)
AltStable.API.GetItemInfoInstant = function(id) return id, "Weapon", "Sword", "INVTYPE_WEAPON" end
local oneMage = char("cellmage", "PRIEST", bare)
check("a one-hander alone: the empty off hand suggests its BiS",
      #B.SlotLines(oneMage, FROST, "offhand", nil) == 1)
AltStable.API.GetItemInfoInstant = realInstant

------------------------------------------------------------
-- Choosing
------------------------------------------------------------

talents.menudruid = { index = 2, build = Encode({ [TH] = "full" }) }
local druid = char("menudruid", "DRUID")
local e = B.ChooserEntries(druid)
eq("the chooser: a title, the talents' choice, four lists", #e, 6)
check("  the talents' entry names their list", e[2].text:find("Feral (bear)", 1, true) ~= nil, e[2].text)
check("  and is checked", e[2].text:find("255:255:255", 1, true) ~= nil, e[2].text)
eq("  the lists by key", e[4].id, "druid/feral-dps")
check("pick a list", B.Pick(druid, "druid/balance"))
eq("  stored", AltStableConfig.bisList.menudruid, "druid/balance")
e = B.ChooserEntries(druid)
check("  now checked", e[3].text:find("255:255:255", 1, true) and e[2].text:find("60:60:60", 1, true), e[3].text)
check("another class's list is refused", not B.Pick(druid, "mage/frost"))
eq("  nothing changed", AltStableConfig.bisList.menudruid, "druid/balance")
check("back to the talents", B.Pick(druid, "auto"))
eq("  cleared", AltStableConfig.bisList.menudruid, nil)
eq("no chooser for a class without lists", #B.ChooserEntries(char("m", "MONK")), 0)

local function hasEntry(c, id)
    for _, x in ipairs(AltStable.CharacterMenuEntries(c)) do if x.id == id then return true end end
    return false
end
check("the character menu offers the chooser", hasEntry(druid, "bis"))
check("  not for a class without lists", not hasEntry(char("m", "MONK"), "bis"))

------------------------------------------------------------
-- The generated file is the generator's
------------------------------------------------------------

local src = io.open("BisData.lua"):read("*a")
check("BisData.lua says it's generated", src:find("GENERATED by Tools/BisData/gen-bis.py", 1, true) ~= nil)
check("  and names no items (facts only)", not src:find("name%s*="))

print(("test_bis: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
