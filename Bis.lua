------------------------------------------------------------
-- Bis.lua - best in slot, from Wowhead's Forever guides (#16)
--
-- The lists are BisData.lua (generated, Tools/BisData/gen-bis.py): one per
-- guide, keyed "class/spec" as the guide's URL is, each slot group a flat
-- { itemID, grade, ... } in the guide's order of preference.
--
-- Which list a character uses:
--   * the one chosen for it in its right-click menu (stored per client in
--     AltStableConfig.bisList, not synced), else
--   * its talents: the tree with the most points (the Roster's TalentSpec,
--     #506), by POSITION - the client's tree names are localized and not the
--     guides' ("Shadow Magic", "Elemental Combat", "Feral Combat"). A druid's
--     second tree is a bear with points in Thick Hide, else a cat (owner,
--     2026-12-15), read from the stored talent build string.
-- Which set it counts against (#674): a guide with a pre-raid set (6 of 28)
-- counts a character against that set until it wears a piece of the BiS set
-- that isn't also in the pre-raid set (Eye of the Beast is in both of Shadow's,
-- so it isn't a raid piece), unless its menu picks one. Every other guide has
-- one set. The count starts at the set's level (BisData `from`, #673): below
-- it, a dash. Items are matched by ID, never by name (AltTracker's TBC lists
-- matched English names, which no other client language could).
------------------------------------------------------------

local B = {}
AltStable.Bis = B

-- The tree order the client gives (Talents.lua stores it as is), checked
-- against every class's stored trees on 1.60.1.71427.
local TREES = {
    WARRIOR = { "warrior/arms", "warrior/fury", "warrior/protection" },
    PALADIN = { "paladin/holy", "paladin/protection", "paladin/retribution" },
    HUNTER  = { "hunter/beast-mastery", "hunter/marksmanship", "hunter/survival" },
    ROGUE   = { "rogue/assassination", "rogue/combat", "rogue/subtlety" },
    PRIEST  = { "priest/discipline", "priest/holy", "priest/shadow" },
    SHAMAN  = { "shaman/elemental", "shaman/enhancement", "shaman/restoration" },
    MAGE    = { "mage/arcane", "mage/fire", "mage/frost" },
    WARLOCK = { "warlock/affliction", "warlock/demonology", "warlock/destruction" },
    DRUID   = { "druid/balance", "feral", "druid/restoration" },
}
local FERAL_CAT, FERAL_BEAR = "druid/feral-dps", "druid/feral-tank"

-- The sheet's slots and the guide's slot groups each one looks in, in order.
-- A two-hander is worn in the main hand. The off hand is the guide's off-hand
-- list only: a main-hand BiS isn't an off-hand one (Combat's Persuader is
-- main hand, its off hand Flurry Axe and Felstriker; Codex on #672), and the
-- grade, the count and the suggestions all read the same list.
local GROUPS = {
    head = { "head" }, neck = { "neck" }, shoulder = { "shoulder" }, back = { "back" },
    chest = { "chest" }, wrist = { "wrist" }, hands = { "hands" }, waist = { "waist" },
    legs = { "legs" }, feet = { "feet" },
    ring1 = { "ring" }, ring2 = { "ring" }, trinket1 = { "trinket" }, trinket2 = { "trinket" },
    mainhand = { "mainhand", "twohand" }, offhand = { "offhand" }, ranged = { "ranged" },
}
B.SLOTS = { "head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist", "legs", "feet",
            "ring1", "ring2", "trinket1", "trinket2", "mainhand", "offhand", "ranged" }
local PARTNER = { ring1 = "ring2", ring2 = "ring1", trinket1 = "trinket2", trinket2 = "trinket1" }
B.PARTNER = PARTNER

local function Data() return AltStable.BisData end

-- An item's faction counterpart (BisData `alike`: identical stats, named in
-- one cell of a guide; Codex on #676), or nil.
local function Twin(id)
    local d = Data()
    return id and d and d.alike and d.alike[id] or nil
end

-- Whether two items fill the same place: the same, or counterparts.
local function Same(a, b)
    return a ~= nil and (a == b or Twin(a) == b)
end

local function List(key)
    local d = Data()
    return key and d and d.lists and d.lists[key] or nil
end

------------------------------------------------------------
-- Thick Hide, from a talent build string
------------------------------------------------------------

-- Blizzard's loadout string (Blizzard_ClassTalentImportExport.lua, ExportUtil):
-- base64 ('A'-'Z', 'a'-'z', '0'-'9', '+', '/'), six bits a character, read low
-- bit first. A header of 8 + 16 + 128 bits (version, spec, tree hash), then one
-- record per node of the class tree, ascending node ID: selected (1); if so,
-- purchased (1); if that, partially ranked (1) + its ranks (6), choice (1) +
-- its pick (2).
local B64 = {}
do
    local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    for i = 1, #alphabet do B64[alphabet:byte(i)] = i - 1 end
end

-- true or false, or nil when the string can't be read as the druid tree the
-- data knows (another layout after a client update: then nobody's a bear by
-- mistake, the caller falls back to the cat).
local decoded = {}   -- build string -> true / false / "?" (nil)

local function ReadThickHide(build, feral)
    local pos, used, len = 1, 0, #build
    local function bit1()
        local v = B64[build:byte(pos) or 0]
        if not v then return nil end
        local b = math.floor(v / 2 ^ used) % 2
        used = used + 1
        if used == 6 then used, pos = 0, pos + 1 end
        return b
    end
    local function skip(n)
        for _ = 1, n do if bit1() == nil then return false end end
        return true
    end
    -- The header: a version (8 bits), the spec (16), the tree's hash (128).
    -- Only a druid's string is read as one (the priest tree has 52 nodes too).
    if not skip(8) then return nil end
    local spec = 0
    for i = 0, 15 do
        local b = bit1()
        if b == nil then return nil end
        spec = spec + b * 2 ^ i
    end
    if spec ~= feral.spec or not skip(128) then return nil end
    local found
    for node = 1, feral.nodes do
        local selected = bit1()
        if selected == nil then return nil end
        local purchased = 0
        if selected == 1 then
            purchased = bit1()
            if purchased == nil then return nil end
            if purchased == 1 then
                local partial = bit1()
                if partial == nil or (partial == 1 and not skip(6)) then return nil end
                local choice = bit1()
                if choice == nil or (choice == 1 and not skip(2)) then return nil end
            end
        end
        if node == feral.thickHide then found = (purchased == 1) end
    end
    -- What's left is the last character's padding: fewer than six bits. More
    -- means the tree has more nodes than the data says.
    local left = (len - pos + 1) * 6 - used
    if left < 0 or left >= 6 then return nil end
    return found
end

function B.HasThickHide(build)
    local feral = Data() and Data().feral
    if type(build) ~= "string" or not feral then return nil end
    local known = decoded[build]
    if known == nil then
        known = ReadThickHide(build, feral)
        if known == nil then known = "?" end
        decoded[build] = known
    end
    if known == "?" then return nil end
    return known
end

------------------------------------------------------------
-- Which list
------------------------------------------------------------

-- The lists a class can use, in the game's tree order: { key, label }.
function B.ListsFor(class)
    local out = {}
    for _, key in ipairs(TREES[class] or {}) do
        local keys = key == "feral" and { FERAL_CAT, FERAL_BEAR } or { key }
        for _, k in ipairs(keys) do
            local l = List(k)
            if l then out[#out + 1] = { key = k, label = l.label } end
        end
    end
    return out
end

local function Chosen(char)
    local map = AltStableConfig and AltStableConfig.bisList
    local key = type(map) == "table" and char.guid and map[char.guid]
    if not (key and List(key)) then return nil end
    -- Only one of the character's own class: a class change can't happen,
    -- but a hand-edited or stale entry must not show a mage a warrior's list.
    for _, l in ipairs(B.ListsFor(char.class)) do
        if l.key == key then return key end
    end
    return nil
end

-- key, how. how: "chosen", "talents", "guess" (a druid whose build string
-- couldn't be read: the cat), or for no list the reason: "class" (no lists
-- for it), "unread" (talents never read, or the Roster is off), "none" (no
-- tree leads: none spent, or a tie).
function B.ListFor(char)
    if type(char) ~= "table" then return nil, "class" end
    local chosen = Chosen(char)
    if chosen then return chosen, "chosen" end
    return B.FromTalents(char)
end

-- The list its talents give, whatever was chosen: key, how (as ListFor).
function B.FromTalents(char)
    if type(char) ~= "table" then return nil, "class" end
    local trees = TREES[char.class]
    if not trees then return nil, "class" end
    local s = AltStable.TalentSpec and char.guid and AltStable.TalentSpec(char.guid)
    if not s then return nil, "unread" end
    local key = s.index and trees[s.index]
    if not key then return nil, "none" end
    if key == "feral" then
        local bear = B.HasThickHide(s.build)
        if bear == nil then return FERAL_CAT, "guess" end
        key = bear and FERAL_BEAR or FERAL_CAT
    end
    if not List(key) then return nil, "class" end
    return key, "talents"
end

function B.Label(key)
    local l = List(key)
    return l and l.label or nil
end

function B.Guide(key)
    local l = List(key)
    return l and l.guide or nil
end

-- Explicit setter: nil goes back to the talents.
function B.Choose(guid, key)
    if not guid then return end
    AltStableConfig = AltStableConfig or {}
    local copy = {}
    for k, v in pairs(AltStableConfig.bisList or {}) do copy[k] = v end
    copy[guid] = key
    AltStable.SetConfigValue("bisList", copy)
end

function B.ChosenKey(guid)
    local map = AltStableConfig and AltStableConfig.bisList
    return type(map) == "table" and guid and map[guid] or nil
end

------------------------------------------------------------
-- Grades
------------------------------------------------------------

-- Per list, built on first use: grades[group][itemID] = grade, and best[group]
-- = the BiS item IDs in the guide's order.
local index = setmetatable({}, { __mode = "k" })

local function Index(list)
    local ix = index[list]
    if ix then return ix end
    ix = { grades = {}, best = {} }
    for _, group in ipairs({ "head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist",
                             "legs", "feet", "ring", "trinket", "mainhand", "offhand", "twohand", "ranged" }) do
        local flat = list[group]
        if flat then
            local grades, best = {}, {}
            for i = 1, #flat - 1, 2 do
                local id, grade = flat[i], flat[i + 1]
                if grades[id] == nil then grades[id] = grade end
                if grade == "BiS" then best[#best + 1] = id end
            end
            ix.grades[group], ix.best[group] = grades, best
        end
    end
    index[list] = ix
    return ix
end

-- The guide's grade for an item worn in a sheet slot, or nil when the guide
-- doesn't name it there. "~text" is a situational grade.
function B.Grade(key, slot, itemID)
    local list = List(key)
    itemID = tonumber(itemID)
    if not (list and itemID and itemID > 0 and GROUPS[slot]) then return nil end
    local ix, twin = Index(list), Twin(itemID)
    for _, group in ipairs(GROUPS[slot]) do
        local g = ix.grades[group] and (ix.grades[group][itemID] or (twin and ix.grades[group][twin]))
        if g then return g end
    end
    return nil
end

------------------------------------------------------------
-- The set it counts against (#674) and from which level (#673)
------------------------------------------------------------

-- A list's pre-raid set: pre[group][itemID] = true.
local preIndex = setmetatable({}, { __mode = "k" })

local function PreSet(list)
    if not list.preraid then return nil end
    local ix = preIndex[list]
    if ix then return ix end
    ix = {}
    for group, ids in pairs(list.preraid) do
        if type(ids) == "table" then
            ix[group] = {}
            for _, id in ipairs(ids) do ix[group][id] = true end
        end
    end
    preIndex[list] = ix
    return ix
end

function B.HasPreraid(key)
    local list = List(key)
    return list and list.preraid ~= nil or false
end

-- Whether a worn item fills its slot for the set: the BiS set's own items;
-- for the pre-raid set, its items, and a BiS item too (beyond pre-raid).
function B.InTarget(key, target, slot, itemID)
    itemID = tonumber(itemID)
    if not (itemID and itemID > 0) then return false end
    if B.Grade(key, slot, itemID) == "BiS" then return true end
    if target ~= "preraid" then return false end
    local pre = List(key) and PreSet(List(key))
    if not (pre and GROUPS[slot]) then return false end
    local twin = Twin(itemID)
    for _, group in ipairs(GROUPS[slot]) do
        if pre[group] and (pre[group][itemID] or (twin and pre[group][twin])) then return true end
    end
    return false
end

local function Worn(char, slot)
    local id = tonumber(char["gearid_" .. slot])
    return (id and id > 0) and id or nil
end

-- A raid piece: an item of the BiS set that isn't in the pre-raid set too.
local function WearsRaidPiece(char, key)
    local pre = PreSet(List(key))
    for _, slot in ipairs(B.SLOTS) do
        local id = Worn(char, slot)
        if id and B.Grade(key, slot, id) == "BiS" then
            local shared, twin = false, Twin(id)
            for _, group in ipairs(GROUPS[slot]) do
                if pre and pre[group] and (pre[group][id] or (twin and pre[group][twin])) then shared = true end
            end
            if not shared then return true end
        end
    end
    return false
end

-- target, how: "raid" or "preraid"; how "only" (the guide has one set),
-- "chosen" (its menu), "gear" (wears a raid piece, or none).
function B.TargetFor(char, key)
    if not B.HasPreraid(key) then return "raid", "only" end
    local map = AltStableConfig and AltStableConfig.bisTarget
    local chosen = type(map) == "table" and type(char) == "table" and char.guid and map[char.guid]
    if chosen == "raid" or chosen == "preraid" then return chosen, "chosen" end
    if type(char) == "table" and WearsRaidPiece(char, key) then return "raid", "gear" end
    return "preraid", "gear"
end

-- The level the set counts from (#673): a pre-raid set's own (BisData
-- `from`), a BiS set's the level cap (Codex on #676: a level-59 character in
-- leveling gear reads a dash, whatever the set's required levels say).
function B.From(key, target)
    local list = List(key)
    if target == "preraid" and list and list.preraid then return tonumber(list.preraid.from) or 60 end
    return 60
end

function B.Ready(char, key, target)
    return (tonumber(type(char) == "table" and char.level) or 0) >= B.From(key, target)
end

-- The slot's items to get, in the guide's order: the BiS set's (main hand:
-- one-handers, then two-handers), or the pre-raid set's.
function B.Best(key, slot, target)
    local list = List(key)
    if not (list and GROUPS[slot]) then return {} end
    local out, seen = {}, {}
    for _, group in ipairs(GROUPS[slot]) do
        local ids = Index(list).best[group]
        if target == "preraid" and list.preraid then ids = list.preraid[group] end
        for _, id in ipairs(ids or {}) do
            -- A faction counterpart is the same place (Codex on #676: Destruction
            -- lists both quest rings as BiS): the first named stands for both.
            local twin = Twin(id)
            if not seen[id] and not (twin and seen[twin]) then seen[id] = true; out[#out + 1] = id end
        end
    end
    return out
end

-- The set's items still to get for a slot: for a ring or trinket, one copy of
-- what the other slot wears doesn't count (it already fills the pair's place).
-- A faction counterpart is named as the character's own side's (BisData
-- `side`): a Horde mage is sent after Eye of Orgrimmar, not Songstone of
-- Ironforge.
function B.Missing(char, key, slot, target)
    local out = {}
    local skip = PARTNER[slot] and Worn(char, PARTNER[slot])
    local sides, faction = Data() and Data().side, type(char) == "table" and char.faction
    for _, id in ipairs(B.Best(key, slot, target)) do
        if skip and Same(id, skip) then
            skip = nil
        else
            local twin = Twin(id)
            if twin and sides and faction and sides[id] and sides[id] ~= faction and sides[twin] == faction then
                id = twin
            end
            out[#out + 1] = id
        end
    end
    return out
end

------------------------------------------------------------
-- The count
------------------------------------------------------------

-- A main-hand two-hander leaves no off hand to fill: the guide says so (the
-- item is in its two-handers), or the client does, or, with nothing worn in
-- the off hand and nothing else to go by, it's taken as one.
local function TwoHanded(char, key)
    local mh = Worn(char, "mainhand")
    if not mh or Worn(char, "offhand") then return false end
    local list = List(key)
    local th = list and Index(list).grades.twohand
    if th and th[mh] then return true end
    local instant = AltStable.API and AltStable.API.GetItemInfoInstant
    if instant then
        local ok, _, _, _, loc = pcall(instant, mh)
        if ok and type(loc) == "string" and loc ~= "" then return loc == "INVTYPE_2HWEAPON" end
    end
    return true
end

-- have, slots, missing: how many slots wear a BiS item, of the slots the
-- list has a BiS item for, and those that don't ({ slot, ... }). A ring or
-- trinket pair counts as a set: each BiS entry fills one slot, so two copies
-- of one BiS ring are one, and a list with one BiS ring has one ring slot.
function B.Count(char, key, target)
    local list = List(key)
    if not (list and type(char) == "table") then return 0, 0, {} end
    target = target or B.TargetFor(char, key)
    local have, slots, missing = 0, 0, {}
    local twoHanded = TwoHanded(char, key)
    for _, slot in ipairs(B.SLOTS) do
        if not PARTNER[slot] and not (slot == "offhand" and twoHanded) and #B.Best(key, slot, target) > 0 then
            slots = slots + 1
            if B.InTarget(key, target, slot, Worn(char, slot)) then
                have = have + 1
            else
                missing[#missing + 1] = slot
            end
        end
    end
    for _, pair in ipairs({ { "ring1", "ring2" }, { "trinket1", "trinket2" } }) do
        local pool = B.Best(key, pair[1], target)
        local room = math.min(2, #pool)
        local credited, unmatched = 0, {}
        for _, slot in ipairs(pair) do
            local id, hit = Worn(char, slot), false
            for i, b in ipairs(pool) do
                if id and Same(b, id) and credited < room then
                    table.remove(pool, i)
                    credited, hit = credited + 1, true
                    break
                end
            end
            -- Against the pre-raid set, a BiS ring or trinket fills a place too.
            if not hit and id and target == "preraid" and credited < room
                    and B.Grade(key, slot, id) == "BiS" then
                credited, hit = credited + 1, true
            end
            if not hit then unmatched[#unmatched + 1] = slot end
        end
        -- Only as many slots missing as the pair has room left: a list with
        -- one BiS ring has one ring slot to fill, not two.
        for i = 1, room - credited do missing[#missing + 1] = unmatched[i] end
        slots, have = slots + room, have + credited
    end
    return have, slots, missing
end

------------------------------------------------------------
-- Words for the sheet
------------------------------------------------------------

local SLOT_LABEL = {
    head = "Head", neck = "Neck", shoulder = "Shoulder", back = "Back", chest = "Chest",
    wrist = "Wrist", hands = "Hands", waist = "Waist", legs = "Legs", feet = "Feet",
    ring1 = "Ring 1", ring2 = "Ring 2", trinket1 = "Trinket 1", trinket2 = "Trinket 2",
    mainhand = "Main Hand", offhand = "Off Hand", ranged = "Ranged",
}

-- The client's name for an item, in the player's language. Not cached yet:
-- asked for, and "item <id>" until the next hover.
function B.ItemName(id)
    local C = rawget(_G, "C_Item")
    local byID = type(C) == "table" and rawget(C, "GetItemNameByID")
    local name = byID and select(2, pcall(byID, id))
    if type(name) == "string" and name ~= "" then return name end
    local load = type(C) == "table" and rawget(C, "RequestLoadItemDataByID")
    if load then pcall(load, id) end
    return "item " .. id
end

local function Names(ids, most)
    local out = {}
    for i = 1, math.min(#ids, most) do out[i] = B.ItemName(ids[i]) end
    local text = table.concat(out, ", ")
    if #ids > most then text = text .. (" and %d more"):format(#ids - most) end
    return text
end

local HOW = {
    chosen  = "your choice (right-click the name to change it)",
    talents = "from its talents",
    guess   = "from its talents (cat: its build couldn't be read for Thick Hide)",
}
local WHY = {
    unread = { "No best-in-slot list yet", "Its talents aren't read yet: log in on it once with the Roster enabled, or right-click the name to choose a list." },
    none   = { "No best-in-slot list yet", "No talent tree leads: right-click the name to choose a list." },
    class  = { "No best-in-slot list", nil },
}

local TARGET_HOW = {
    chosen = "your choice",
    gear   = { raid = "wears a raid piece", preraid = "no raid piece worn yet" },
}

-- "Shadow", or with two sets "Shadow pre-raid set (no raid piece worn yet)".
local function SetWords(key, target, how)
    local label = B.Label(key)
    if not B.HasPreraid(key) then return label end
    local why = TARGET_HOW[how]
    if type(why) == "table" then why = why[target] end
    return ("%s %s set%s"):format(label, target == "preraid" and "pre-raid" or "raid",
        why and (" (" .. why .. ")") or "")
end

-- The BiS column's sort value: the share filled, nil for a dash.
function B.SortValue(char)
    local key = B.ListFor(char)
    if not key then return nil end
    local target = B.TargetFor(char, key)
    if not B.Ready(char, key, target) then return nil end
    local have, slots = B.Count(char, key, target)
    return slots > 0 and have / slots or nil
end

-- The BiS column's cell text, for every repaint: no item names, so nothing
-- asks the item cache until a hover does (Codex on #672). Below the set's
-- level, a dash (#673).
function B.CountText(char)
    local key = B.ListFor(char)
    if not key then return "|cff888888\226\128\148|r" end
    local target = B.TargetFor(char, key)
    if not B.Ready(char, key, target) then return "|cff888888\226\128\148|r" end
    local have, slots = B.Count(char, key, target)
    if have == 0 then return ("|cff888888%d/%d|r"):format(have, slots) end
    -- White toward green as the slots fill.
    local fade = math.floor(255 * (1 - (slots > 0 and have / slots or 0)))
    return ("|cff%02xff%02x%d/%d|r"):format(fade, fade, have, slots)
end

-- Its tooltip, built on hover: line1, line2, line3, lines.
function B.CountTip(char)
    local key, how = B.ListFor(char)
    if not key then
        local why = WHY[how] or WHY.class
        return why[1], why[2], nil, nil
    end
    local target, thow = B.TargetFor(char, key)
    local list = ("%s, %s"):format(SetWords(key, target, thow), HOW[how] or "")
    if not B.Ready(char, key, target) then
        return ("Counts from level %d"):format(B.From(key, target)), list,
            "Wowhead's Forever guide, Phase 1", nil
    end
    local have, slots, missing = B.Count(char, key, target)
    local lines
    if #missing > 0 then
        lines = { "Still to get:" }
        for _, slot in ipairs(missing) do
            lines[#lines + 1] = { SLOT_LABEL[slot] or slot, Names(B.Missing(char, key, slot, target), 2) }
        end
    end
    return ("%d of %d slots in %sbest-in-slot items"):format(have, slots, target == "preraid" and "pre-raid " or ""),
        list,
        "Wowhead's Forever guide, Phase 1",
        lines
end

-- How a grade reads, where "<grade> for <list>" doesn't say it.
local GRADE_WORDS = {
    ["Ranked BiS"] = "Top of the %s slot ranking, but not in its BiS set",
    ["Near BiS"]   = "Near best in slot for %s",
    ["Pre-BiS"]    = "Pre-raid best in slot for %s",
    ["Budget"]     = "In the %s budget set",
}

-- A gear cell's lines: what the guide calls the worn item, and the slot's BiS
-- items when it isn't one. { { text, r, g, b }, ... }
function B.SlotLines(char, key, slot, itemID)
    local lines = {}
    if not key then return lines end
    local label = B.Label(key)
    local target = B.TargetFor(char, key)
    local grade = itemID and itemID > 0 and B.Grade(key, slot, itemID)
    if grade == "BiS" then
        lines[#lines + 1] = { ("Best in slot for %s"):format(label), 0.12, 1, 0 }
        return lines
    elseif target == "preraid" and B.InTarget(key, target, slot, itemID) then
        lines[#lines + 1] = { ("In the %s pre-raid set"):format(label), 0.12, 1, 0 }
        return lines
    elseif grade and grade:sub(1, 1) == "~" then
        lines[#lines + 1] = { ("%s for %s"):format(grade:sub(2), label), 1, 0.82, 0 }
    elseif grade then
        local words = GRADE_WORDS[grade]
        lines[#lines + 1] = { words and words:format(label) or ("%s for %s"):format(grade, label), 1, 1, 1 }
    elseif itemID and itemID > 0 then
        lines[#lines + 1] = { ("Not in the %s guide"):format(label), 0.6, 0.6, 0.6 }
    end
    -- An empty off hand beside a two-hander: nothing to put there without
    -- giving up the two-hander, and the count leaves it out too (Codex on #672).
    if slot == "offhand" and not (itemID and itemID > 0) and TwoHanded(char, key) then return lines end
    local ids = B.Missing(char, key, slot, target)
    if #ids > 0 then
        lines[#lines + 1] = { (target == "preraid" and "Pre-raid set: " or "Best in slot: ") .. Names(ids, 3), 0.8, 0.8, 0.8 }
    end
    return lines
end

-- Whether a gear cell gets the check: its item fills the slot for the set
-- the character counts against.
function B.IsCheck(char, key, slot, itemID)
    if not key then return false end
    return B.InTarget(key, (B.TargetFor(char, key)), slot, itemID)
end

------------------------------------------------------------
-- Choosing a character's list (its right-click menu)
------------------------------------------------------------

local CHECK_ON  = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:255:255:255|t "
local CHECK_OFF = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:60:60:60|t "

-- "auto" (its talents decide) and each of the class's lists, the current one
-- checked. Nothing for a class without lists.
function B.ChooserEntries(char)
    if type(char) ~= "table" then return {} end
    local lists = B.ListsFor(char.class)
    if #lists == 0 then return {} end
    local chosen, auto = Chosen(char), B.FromTalents(char)
    local out = { { id = "title", title = true, text = "Best-in-slot list" } }
    out[#out + 1] = { id = "auto", text = (chosen and CHECK_OFF or CHECK_ON)
        .. "From its talents" .. (auto and (" (" .. B.Label(auto) .. ")") or "") }
    for _, l in ipairs(lists) do
        out[#out + 1] = { id = l.key, text = ((chosen == l.key) and CHECK_ON or CHECK_OFF) .. l.label }
    end
    -- Which set, where the character's list has two (#674).
    local key = B.ListFor(char)
    if key and B.HasPreraid(key) then
        local map = AltStableConfig and AltStableConfig.bisTarget
        local pick = type(map) == "table" and char.guid and map[char.guid]
        out[#out + 1] = { id = "settitle", title = true, text = B.Label(key) .. " set" }
        out[#out + 1] = { id = "target:auto", text = ((pick == "raid" or pick == "preraid") and CHECK_OFF or CHECK_ON)
            .. "Pre-raid until it wears a raid piece" }
        out[#out + 1] = { id = "target:raid", text = (pick == "raid" and CHECK_ON or CHECK_OFF) .. "Raid set" }
        out[#out + 1] = { id = "target:preraid", text = (pick == "preraid" and CHECK_ON or CHECK_OFF) .. "Pre-raid set" }
    end
    return out
end

-- Explicit setter for the set: nil goes back to the gear.
function B.ChooseTarget(guid, target)
    if not guid then return end
    AltStableConfig = AltStableConfig or {}
    local copy = {}
    for k, v in pairs(AltStableConfig.bisTarget or {}) do copy[k] = v end
    copy[guid] = target
    AltStable.SetConfigValue("bisTarget", copy)
end

-- What a pick does: "auto" goes back to the talents.
function B.Pick(char, id)
    if type(char) ~= "table" or not char.guid then return false end
    local target = type(id) == "string" and id:match("^target:(.+)$")
    if target then
        if target ~= "auto" and target ~= "raid" and target ~= "preraid" then return false end
        B.ChooseTarget(char.guid, target ~= "auto" and target or nil)
        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        return true
    end
    if id == "auto" then
        B.Choose(char.guid, nil)
    else
        local ok = false
        for _, l in ipairs(B.ListsFor(char.class)) do if l.key == id then ok = true end end
        if not ok then return false end
        B.Choose(char.guid, id)
    end
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
    return true
end

function B.ShowChooser(char)
    if not (AltStable.ShowMenu and type(char) == "table" and char.guid) then return false end
    local entries = B.ChooserEntries(char)
    if #entries == 0 then return false end
    return AltStable.ShowMenu(entries, function(id) B.Pick(char, id) end)
end
