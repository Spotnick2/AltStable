------------------------------------------------------------
-- AltStableProfessions - who knows which recipe, across every alt (#14)
--
-- What the client can tell us, measured on 1.60.1.70124 (forever-api-notes.md,
-- Professions) - and the design follows it rather than the other way round:
--
--   * A profession's recipes are readable ONLY while its window is open, and
--     after the window closes the client still answers for the profession it
--     last showed. So a scan runs strictly between TRADE_SKILL_SHOW and
--     TRADE_SKILL_CLOSE, re-checks everything when it actually runs, and never
--     opens a window itself.
--   * GetAllRecipeIDs() lists learned AND unlearned recipes; recipe IDs are
--     spell IDs and match Wowhead's, which is what RecipeData.lua is keyed by.
--   * GetAllProfessionTradeSkillLines() lists every line whether the character
--     has it or not. Ownership comes from GetProfessions() instead.
--
-- What we store is only ever claimed as far as it was seen:
--   AltStableProfessionsDB[guid] = {
--     stamp = owner's time, strictly increasing (so two snapshots never share one),
--     profs = { [skillLine] = { rank, max, known = { [spellID] = true },
--                               full = time of the last COMPLETE scan, or nil } },
--     wish  = { [spellID] = true } or nil: the recipes it wants (#271), starred
--             on the account that plays it, cleared as it learns them
--   }
--   no entry for a guid        -> never scanned: nothing is claimed about it
--   profs[line], known empty   -> owned, window never opened ("not scanned")
--   profs[line], full = nil    -> partial: only NEW_RECIPE_LEARNED seen
--   profs = {}                 -> scanned, has no professions
-- A snapshot is written by the client playing the character and adopted by
-- everyone else as sent; a stamp that only ever goes up per character is what
-- orders them - also for our own alts played on another PC.
--
-- Craft cooldowns go on the CORE record as cd_<Profession>@<label>, the field
-- the grid's profession tooltip and the login toast already read, so the core
-- syncs and clears them like any other field.
--
-- Reagents the open window disagrees with (#348), account-wide and never synced:
--   AltStableProfessionsReagents[spellID] = { reagents = { item, count, ... },
--                                            at = time(), build = "70959" }
-- An entry exists only while the window's amounts differ from RecipeData's.
------------------------------------------------------------

AltStableProfessionsDB = AltStableProfessionsDB or {}
AltStableProfessionsReagents = AltStableProfessionsReagents or {}

local ADDON_ID     = "professions"
local BLOB_VERSION = "v1"
local TRAINER      = 6
-- An answer that says a profession is gone is believed only when a second read
-- at least this long after the first still says so (see RefreshOwnership).
local LOSS_CONFIRM = 5

-- The twelve lines Forever gives recipes to (Camping reached even Fishing and
-- First Aid), by the grid column's label. The label, the core's skill field and
-- the icon are taken FROM the column (Columns.lua), not repeated here: the
-- cd_<label>@ prefix only shows up in the grid when it matches the column's
-- label exactly.
-- noun: the characters pane's heading, "Your cooks (8)" (#723); none is
-- "Your characters".
local LINES = {
    { line = 171, label = "Alchemy", noun = "alchemists" },
    { line = 164, label = "Blacksmithing", noun = "blacksmiths" },
    { line = 333, label = "Enchanting", noun = "enchanters" },
    { line = 202, label = "Engineering", noun = "engineers" },
    { line = 165, label = "Leatherworking", noun = "leatherworkers" },
    { line = 197, label = "Tailoring", noun = "tailors" },
    { line = 186, label = "Mining", noun = "miners" },
    { line = 182, label = "Herbalism", noun = "herbalists" },
    { line = 393, label = "Skinning", noun = "skinners" },
    { line = 185, label = "Cooking", noun = "cooks", secondary = true },
    { line = 129, label = "First Aid", secondary = true },
    { line = 356, label = "Fishing", noun = "anglers", secondary = true },
}

local PROFESSIONS, BY_LINE = {}, {}
local function BuildProfessions()
    local columns = {}
    for _, col in ipairs(AltStable.Columns or {}) do
        if col.type == "profSkill" then columns[col.label] = col end
    end
    for i, l in ipairs(LINES) do
        local col = columns[l.label]
        PROFESSIONS[i] = { line = l.line, label = l.label, noun = l.noun, secondary = l.secondary,
                           field = col and col.field, icon = col and col.profIcon
                                   or "Interface\\Icons\\INV_Misc_QuestionMark" }
        BY_LINE[l.line] = PROFESSIONS[i]
    end
end
BuildProfessions()

-- The core's skill field, for alts this plugin has never scanned: they still
-- show up as "has it, not scanned" rather than not at all.
local function CoreSkill(char, line)
    local p = BY_LINE[line]
    if not p or not p.field or type(char) ~= "table" then return nil end
    local v = tonumber(char[p.field])
    return (v and v > 0) and v or nil
end

local AT = { isActive = false, search = "", filter = "all", onlyDrops = false, onlyFavor = false,
             rowsPool = {}, charRows = {} }

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable Professions]|r " .. msg)
end

local function TS() return C_TradeSkillUI or {} end

local function Try(fn, ...)
    if type(fn) ~= "function" then return false, "absent" end
    return pcall(fn, ...)
end

------------------------------------------------------------
-- Recipe data: LibForeverRecipes-1.0 (#697), embedded in Libs/
------------------------------------------------------------
-- The library ships the recipes ParsePartout reads too, so with both loaded
-- LibStub keeps one copy. It was RecipeData.lua, generated here; the generator
-- (Tools/RecipeData/gen-recipes.py) still writes the TSV the library is built
-- from, and RecipeNames.lua (station and tool names).
--
-- A record is adapted to the shape this file reads, once per spell and only
-- when asked for: { skill = {line}, learn, colors = {orange, yellow, green,
-- grey} or nil, makes, src = Wowhead source codes (sorted) or nil, items,
-- ilearn = {item, rank, ...}, favor, reagents = {item, count, ...}, station,
-- tools, toolitems, cd }. A full adapted copy of all of them would be a second
-- catalogue (about 2 MiB, Codex on #697), which is what the move is for.

-- The library's source letters as the Wowhead codes SOURCE_LABELS knows.
-- A letter it adds later reads 0: "Other", and not a trainer.
local SRC_CODE = { c = 1, d = 2, q = 4, v = 5, t = 6, f = 16, p = 21 }

-- One table, not more locals: BootstrapPlugin is at Lua 5.1's 60 upvalues.
-- cache[spell] = adapted record, or false (the library has none);
-- rev = the library's Revision() it was built from; cdSpells = the spells
-- with a cooldown, from the index walk.
-- cache holds at most CAP adapted recipes, then starts over (Codex on #721:
-- browsing every profession would otherwise rebuild a second catalogue). CAP
-- is above the largest profession (Tailoring, 512 at r10; test_recipelib
-- checks it), so one profession's list never thrashes it.
local RD = { cache = {}, count = 0, CAP = 600 }

-- The indexes over the recipes, built together in one walk the first time any
-- is asked for: per-line recipes with a known requirement (the tab asks for a
-- line's catalogue on every redraw), recipe item -> recipes, crafted item ->
-- recipes (the tooltips).
-- itemNeed[item]: the rank a recipe item asks when it isn't its recipe's
-- `learn` (another item or a trainer teaches it for less; Codex review of #634).
local lineIndex, byTeach, byOutput, itemNeed

local function RecipeLib()
    return LibStub and LibStub("LibForeverRecipes-1.0", true) or nil
end

-- Another addon loading a newer copy of the library refills its data in place
-- (its upgrade contract): everything built from the old goes, together.
local function Fresh(lib)
    local ok, rev = pcall(lib.Revision, lib)
    rev = ok and rev or nil
    if rev ~= RD.rev then
        RD.rev, RD.cache, RD.count, RD.cdSpells = rev, {}, 0, nil
        lineIndex, byTeach, byOutput, itemNeed = nil, nil, nil, nil
        AT.cdCatalogue = nil
    end
end

local function Adapt(x)
    local r = { skill = { x.line }, learn = x.learn, makes = x.makes, reagents = x.reagents,
                items = x.items, ilearn = x.ilearn, favor = x.favor, cd = x.cd,
                station = x.station, tools = x.tools, toolitems = x.toolitems,
                yield = x.yield, yieldrange = x.yieldrange }
    if x.orange then r.colors = { x.orange, x.yellow, x.green, x.grey } end
    if x.src then
        local src = {}
        for c in x.src:gmatch(".") do src[#src + 1] = SRC_CODE[c] or 0 end
        -- In code order, as the generated table had them: the library keeps
        -- its own letter order, which put Trainer before Vendor on 112
        -- recipes (Codex on #697).
        table.sort(src)
        r.src = src
    end
    return r
end

-- One recipe, adapted, or nil.
local function Recipe(id)
    local lib = id and RecipeLib()
    if not lib then return nil end
    Fresh(lib)
    local r = RD.cache[id]
    if r == nil then
        local ok, x = pcall(lib.Recipe, lib, id)
        r = (ok and type(x) == "table") and Adapt(x) or false
        if RD.count >= RD.CAP then RD.cache, RD.count = {}, 0 end
        RD.cache[id], RD.count = r, RD.count + 1
    end
    return r or nil
end
RD.Recipe, RD.Adapt = Recipe, Adapt   -- the tests' seams, without more upvalues
-- Everything built from the recipes, forgotten (the tests' ResetState).
function RD.Reset()
    lineIndex, byTeach, byOutput, itemNeed = nil, nil, nil, nil
    RD.cache, RD.count, RD.rev, RD.cdSpells = {}, 0, nil, nil
end

local function BuildIndexes()
    local lib = RecipeLib()
    if lib then Fresh(lib) end
    if lineIndex then return end
    lineIndex, byTeach, byOutput, itemNeed = {}, {}, {}, {}
    RD.cdSpells = {}
    local ok, each = false, nil
    if lib then ok, each = pcall(lib.Recipes, lib) end
    if not ok then return end
    -- The library's own records: nothing here is kept but the indexes.
    for id, x in each do
        local line = x.line
        if x.learn and line then
            lineIndex[line] = lineIndex[line] or {}
            table.insert(lineIndex[line], id)
        end
        for _, item in ipairs(x.items or {}) do
            byTeach[item] = byTeach[item] or {}
            table.insert(byTeach[item], id)
        end
        local il = x.ilearn or {}
        for i = 1, #il - 1, 2 do itemNeed[il[i]] = il[i + 1] end
        if x.makes then
            byOutput[x.makes] = byOutput[x.makes] or {}
            table.insert(byOutput[x.makes], id)
        end
        if x.cd then RD.cdSpells[#RD.cdSpells + 1] = id end
    end
end

local function LineRecipes(line)
    BuildIndexes()
    return lineIndex[line] or {}
end

------------------------------------------------------------
-- Reagents: the profession window's where it disagrees (#348), else RecipeData's
--
-- RecipeData's reagents come from the client's SpellReagents table, but the
-- server decides what a craft takes. At 70938 five Tailoring recipes went up by
-- a cloth in the table, and a change on the server alone would never reach it.
-- So the open window is read too, and where it differs, it wins.
------------------------------------------------------------

local function Overrides()
    if type(AltStableProfessionsReagents) ~= "table" then AltStableProfessionsReagents = {} end
    return AltStableProfessionsReagents
end

-- One craft's reagents, flat { item, count, ... }, and true when they are the
-- window's rather than the generated data's. nil when neither has any.
local function Reagents(id)
    local o = Overrides()[id]
    if type(o) == "table" and type(o.reagents) == "table" and o.reagents[1] then return o.reagents, true end
    local r = Recipe(id)
    if r and type(r.reagents) == "table" and r.reagents[1] then return r.reagents, false end
    return nil
end

-- The window's reagents for one recipe, flat, from GetRecipeSchematic. Measured
-- on 70959 (Elixir of Lion's Strength): one slot per reagent, reagentType 1
-- (Basic), required = true, one item each, quantityRequired the count. Only
-- required Basic slots are what one craft takes. nil when the answer cannot be
-- read that way: a slot of alternatives or a currency has no place in a flat
-- list, and an empty answer is not trusted to mean "takes nothing".
local BASIC_REAGENT = 1
local function SchematicReagents(id)
    local ok, s = Try(TS().GetRecipeSchematic, id, false)
    if not ok or type(s) ~= "table" or type(s.reagentSlotSchematics) ~= "table" then return nil end
    local out = {}
    for _, slot in ipairs(s.reagentSlotSchematics) do
        if type(slot) ~= "table" then return nil end
        if slot.reagentType == BASIC_REAGENT and slot.required == true then
            local items, n = slot.reagents, tonumber(slot.quantityRequired)
            if type(items) ~= "table" or #items ~= 1 or type(items[1]) ~= "table" then return nil end
            local item = tonumber(items[1].itemID)
            if not item or not n or n <= 0 then return nil end
            out[#out + 1] = item
            out[#out + 1] = n
        end
    end
    return out[1] and out or nil
end

-- Same items in the same amounts, in any order (the window's order need not be
-- the table's).
local function SameReagents(a, b)
    local function tally(t)
        local m = {}
        if type(t) == "table" then
            for i = 1, #t - 1, 2 do m[t[i]] = (m[t[i]] or 0) + t[i + 1] end
        end
        return m
    end
    local ma, mb = tally(a), tally(b)
    for k, v in pairs(ma) do if mb[k] ~= v then return false end end
    for k in pairs(mb) do if ma[k] == nil then return false end end
    return true
end

-- seen = { [spellID] = flat reagents } from one window. Keeps an entry for each
-- recipe the window disagrees on and drops one it agrees on again (RecipeData
-- regenerated, or the server changed back). Returns true if anything changed.
local function ApplyWindowReagents(seen)
    local store, changed = Overrides(), false
    local okb, _, build = pcall(GetBuildInfo)
    build = okb and build or nil
    for id, w in pairs(seen) do
        local r = Recipe(id)
        if SameReagents(w, r and r.reagents) then
            if store[id] ~= nil then store[id] = nil; changed = true end
        else
            local held = store[id]
            if not (type(held) == "table" and SameReagents(held.reagents, w)) then
                store[id] = { reagents = w, at = time(), build = build }
                changed = true
            end
        end
    end
    return changed
end

------------------------------------------------------------
-- The store
------------------------------------------------------------

local function Entry(guid)
    AltStableProfessionsDB[guid] = AltStableProfessionsDB[guid] or { profs = {} }
    local e = AltStableProfessionsDB[guid]
    e.profs = e.profs or {}
    return e
end

-- Strictly increasing per character: two changes in one second would otherwise
-- produce two different snapshots under one stamp, and peers holding one each
-- could never tell which is newer.
local function Bump(e)
    e.stamp = math.max(time(), (e.stamp or 0) + 1)
end

-- Every change to a character's snapshot or cooldowns ends here, and each can
-- change the sheet's Cooldowns view (#543, #545): a profession gained or lost
-- adds or drops a row, a recipe learned changes a cell, a cooldown a column.
-- RefreshSheet does nothing while the sheet isn't built.
local function Changed(guid)
    if AltStable.TouchCharacter then AltStable.TouchCharacter(guid) end
    -- Who can craft what may have changed: an open item search hears it (#503).
    if AltStable.NotifyItemDataChanged then AltStable.NotifyItemDataChanged() end
    if AT.isActive and AT.RequestRefresh then AT.RequestRefresh() end
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

local function setsEqual(a, b)
    for k in pairs(a or {}) do if not (b and b[k]) then return false end end
    for k in pairs(b or {}) do if not (a and a[k]) then return false end end
    return true
end

------------------------------------------------------------
-- The wishlist (#271): the recipes an alt wants, on its own snapshot, so it
-- syncs with the alt. Only the account that plays the alt writes it
-- (scannedHere): every other client adopts that account's snapshots whole, so
-- a star set there would be overwritten, and the core does not send another
-- account's characters anyway.
------------------------------------------------------------

local function KnowsAnywhere(e, id)
    for _, p in pairs(e.profs or {}) do
        if type(p) == "table" and p.known and p.known[id] then return true end
    end
    return false
end

-- Wants it and does not know it yet: a snapshot from before the alt learned it
-- (or from a client that does not clear) never shows a star on a known recipe.
local function Wants(guid, id)
    local e = AltStableProfessionsDB[guid]
    return type(e) == "table" and type(e.wish) == "table" and e.wish[id] == true
        and not KnowsAnywhere(e, id) or false
end

-- A snapshot of our own to write to: never one the plugin has not made yet,
-- since an entry is a claim about the alt's professions (an empty one says
-- "has none").
local function CanWish(guid)
    local c = AltStableDB and AltStableDB[guid]
    local e = AltStableProfessionsDB[guid]
    return type(c) == "table" and c.scannedHere and type(e) == "table" and e.stamp and true or false
end

-- Drops the stars of recipes the alt knows now. Whether any went.
local function ClearLearnedWishes(e)
    if type(e.wish) ~= "table" then e.wish = nil; return false end
    local changed = false
    for id in pairs(e.wish) do
        if KnowsAnywhere(e, id) then e.wish[id] = nil; changed = true end
    end
    if not next(e.wish) then e.wish = nil end
    return changed
end

-- Star (on) or unstar a recipe for an alt. Whether anything changed.
local function SetWish(guid, id, on)
    id = tonumber(id)
    if not id or not CanWish(guid) then return false end
    local e = AltStableProfessionsDB[guid]
    on = on and true or nil
    if on and KnowsAnywhere(e, id) then return false end
    if type(e.wish) ~= "table" then e.wish = nil end
    if (e.wish and e.wish[id] or nil) == on then return false end
    e.wish = e.wish or {}
    e.wish[id] = on
    if not next(e.wish) then e.wish = nil end
    Bump(e)
    -- Only the character being played is touched: lastUpdate is its Last
    -- Online, and an alt starred from another one has not been online. That
    -- one is marked changed instead (#422), so the next delta carries it -
    -- as a change made here, which the live sync announces (#603).
    if guid == (UnitGUID and UnitGUID("player")) then
        Changed(guid)
    else
        local mark = AltStable.MarkLocalChange or AltStable.MarkChanged
        if mark then mark(guid) end
        if AT.isActive and AT.RequestRefresh then AT.RequestRefresh() end
    end
    return true
end

------------------------------------------------------------
-- Cooldowns: cd_<Profession>@<label> on the core record
------------------------------------------------------------

-- The label a recipe's cooldown is filed under: the text before the first
-- ":", so "Transmute: Arcanite" and every other transmute share "Transmute" -
-- one cooldown in game, one field here. Stripping the colon matters beyond
-- tidiness: the core sends every field as a "key:value" line, and a colon in
-- the key cut it in the wrong place on every peer (review of #132).
local function CooldownLabel(name)
    if type(name) ~= "string" or name == "" then return nil end
    local label = name:match("^([^:]+):") or name
    label = label:gsub("[:\n|]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    return label ~= "" and label or nil
end

-- Cooldowns that belong to an ITEM, not a recipe (#460): the Salt Shaker turns
-- Deeprock Salt into Refined Deeprock Salt every 2 days 23 hours, and is used
-- from the bags, so the profession window never lists it. Filed under the
-- profession that can use it, so the sheet, the sync and the toast read it like
-- any cd_<Profession>@<label> field.
local ITEM_COOLDOWNS = {
    -- learn: the skill the item asks ("Requires Leatherworking (250)", Wowhead
    -- Forever item 15846, 2026-11-27), for the Cooldowns view (#545).
    -- length: the cooldown, 2.958 days, 71 h (Wowhead Forever spell 19566, 2026-12-08), for #653.
    { item = 15846, spell = 19566, prof = "Leatherworking", line = 165, label = "Salt Shaker", learn = 250,
      length = 255600 },
}
local ITEM_LABELS, ITEM_SPELLS = {}, {}   -- [prof][label] = true; [spellID] = true
for _, ic in ipairs(ITEM_COOLDOWNS) do
    ITEM_LABELS[ic.prof] = ITEM_LABELS[ic.prof] or {}
    ITEM_LABELS[ic.prof][ic.label] = true
    ITEM_SPELLS[ic.spell] = true
end

-- How long each recipe's cooldown runs, in seconds (#748): SpellCooldowns,
-- 1.60.1.71619. Transmutes share one cooldown but not its length. A recipe the
-- library gives a `cd` and this lacks fails test_recipelib.
-- On AT, with what uses it: BootstrapPlugin is at Lua 5.1's 60 upvalues.
AT.CRAFT_LENGTH = {
    [11479] = 3600, [11480] = 3600,             -- Iron to Gold, Mithril to Truesilver
    [17187] = 169200, [1317279] = 169200,       -- 47 h: Arcanite, Legionite
    [17559] = 82800, [17560] = 82800, [17561] = 82800, [17562] = 82800,   -- 23 h
    [17563] = 82800, [17564] = 82800, [17565] = 82800, [17566] = 82800,
    [25146] = 600,                              -- Elemental Fire
    [18560] = 342000,                           -- Mooncloth, 95 h
}

-- The longest a label's cooldown can run, or nil for one not in the data.
function AT.LabelLength(label)
    local longest
    for id, length in pairs(AT.CRAFT_LENGTH) do
        local r = Recipe(id)
        if r and r.cd == label and length > (longest or 0) then longest = length end
    end
    return longest
end

-- cds = { [label] = seconds remaining } for the learned recipes whose cooldown
-- is RUNNING; knownLabels = every label a learned recipe files under. A ready
-- cooldown may come back as nil or as 0 (Retail returns nil; Forever is not
-- measured), so "known but not running" is what means ready. Returns true if
-- anything changed.
--   * a running cooldown is written as an absolute expiry; a shift under 60 s
--     is timing jitter between two reads and is not a change;
--   * one that has come back up keeps a past expiry, so the grid says "Ready!";
--   * an empty reading never ends an expiry the cooldown could still have
--     (CD.ZeroEnds, #748): it runs out on its own. A label whose length isn't
--     known has no such check, and is set ready;
--   * a label no learned recipe files under any more takes its field with it.
--   * a catalogued one (RecipeData's `cd`, #545) learned and ready with no field
--     yet is written as 0: seen ready, so the Cooldowns view can say Available
--     for one never cast. 0 is ready everywhere, and the login toast skips it
--     (it wants a positive expiry), so nothing toasts for it.
local function ApplyCooldowns(char, label, cds, knownLabels, catalogued)
    if type(char) ~= "table" then return false end
    local prefix, now, changed = "cd_" .. label .. "@", time(), false
    -- First, so a running one (cds) overwrites it just below: a 0 is a past
    -- expiry there, like any other. `catalogued` holds learned labels only
    -- (Candidate fills it beside knownLabels).
    for name in pairs(catalogued or {}) do
        local key = prefix .. name
        if char[key] == nil then
            char[key] = 0; changed = true
        end
    end
    for name, left in pairs(cds) do
        if left and left > 0 then
            local key = prefix .. name
            local held = tonumber(char[key])
            local expiry = now + left
            if not held or held <= now or math.abs(held - expiry) > 60 then
                char[key] = expiry; changed = true
            end
        end
    end
    local items = ITEM_LABELS[label]
    for key, v in pairs(char) do
        if type(key) == "string" and key:sub(1, #prefix) == prefix then
            local name = key:sub(#prefix + 1)
            if items and items[name] then
                -- An item's cooldown (#460): no recipe files under it, and the
                -- window can't say whether it runs. Left whole: not removed,
                -- not set ready. ReadItemCooldowns keeps it.
            elseif not knownLabels[name] then
                char[key] = nil; changed = true
            elseif not (cds[name] and cds[name] > 0) and (tonumber(v) or 0) > now then
                local length = AT.LabelLength(name)
                if not length or AltStable.Cooldowns.ZeroEnds(tonumber(v), now, length) then
                    char[key] = now; changed = true    -- ready again: a transition, never jitter
                end
            end
        end
    end
    return changed
end

-- A craft with a cooldown, recorded at the cast (#748): the scan after it waits
-- half a second, and closing the window cancels that scan. The full length is
-- the time left at that moment; a scan that does run corrects it.
function AT.RecordCraft(spell)
    spell = AltStable.API.PlainNumber(spell)
    local length = spell and AT.CRAFT_LENGTH[spell]
    local r = length and Recipe(spell)
    local prof = r and r.cd and r.skill and BY_LINE[r.skill[1] or -1]
    local guid = UnitGUID and UnitGUID("player")
    local char = guid and AltStableDB and AltStableDB[guid]
    if not prof or type(char) ~= "table" then return false end
    local key, now = "cd_" .. prof.label .. "@" .. r.cd, time()
    local held, expiry = tonumber(char[key]), now + length
    if held and held > now and math.abs(held - expiry) <= 60 then return false end
    char[key] = expiry
    Changed(guid)
    return true
end

local function ClearCooldowns(char, label)
    if type(char) ~= "table" then return false end
    local prefix, changed = "cd_" .. label .. "@", false
    for key in pairs(char) do
        if type(key) == "string" and key:sub(1, #prefix) == prefix then char[key] = nil; changed = true end
    end
    return changed
end

------------------------------------------------------------
-- Item cooldowns (#460): the Salt Shaker
------------------------------------------------------------

-- Who can use it, by Owners' rule: this plugin's own snapshot decides once it
-- has one (a confirmed loss must not bring the field back from a stale core
-- rank); the core's skill field only stands in before that.
-- Its skill in that line, or nil when it doesn't own it (#545: the Shaker
-- needs Leatherworking 250).
local function LineRank(guid, char, line)
    local e = AltStableProfessionsDB and AltStableProfessionsDB[guid]
    local p = type(e) == "table" and e.profs and e.profs[line]
    if p then return tonumber(p.rank) or 0 end
    if type(e) == "table" and e.stamp then return nil end
    return CoreSkill(char, line)
end

local function PlainTime(v)
    local n = AltStable.API.PlainNumber(v)
    return (n and n >= 0) and n or nil
end

-- The three readers the 71037 dump declares, in order; unmeasured on Forever
-- which of them answers for an item, so the first that gives two plain
-- numbers wins. Start is on the GetTime() clock; 0, 0 is "not running".
local ITEM_CD_READERS = {
    function(id)
        local c = rawget(_G, "C_Container")
        local f = type(c) == "table" and c.GetItemCooldown
        if type(f) == "function" then return f(id) end
    end,
    function(id)
        local c = rawget(_G, "C_Item")
        local f = type(c) == "table" and c.GetItemCooldown
        if type(f) == "function" then return f(id) end
    end,
    function(id)
        local c = rawget(_G, "C_Spell")
        local f = type(c) == "table" and c.GetItemCooldown
        local info = type(f) == "function" and f(id)
        if type(info) == "table" then return info.startTime, info.duration end
    end,
}

local function ItemCooldown(id)
    for _, read in ipairs(ITEM_CD_READERS) do
        local ok, s, d = pcall(read, id)
        if ok then
            s, d = PlainTime(s), PlainTime(d)
            if s and d then return s, d end
        end
    end
    return nil
end

-- The played character's item cooldowns, on the recipe cooldowns' rules (a
-- running one is an absolute expiry, a shift under 60 s is not a change, a
-- ready one keeps a past expiry). Additionally:
--   * first seen and not running: written as now, so the grid says Ready and
--     the login toast can say it once;
--   * an expiry already past is kept as it is (the toast's de-duplication keys
--     on it);
--   * the item not in the bags (sold, banked): a running cooldown stays, one
--     that is over goes, so nothing lists a Shaker that is gone;
--   * a running one read as not running is kept, unless it is further ahead
--     than the Shaker can run (CD.ZeroEnds, #653).
-- A read that fails, a secret, or a count that can't be read changes nothing.
local function ReadItemCooldowns()
    local guid = UnitGUID and UnitGUID("player")
    local char = guid and AltStableDB and AltStableDB[guid]
    if type(char) ~= "table" then return false end
    local now, changed = time(), false
    for _, ic in ipairs(ITEM_COOLDOWNS) do
        local key = "cd_" .. ic.prof .. "@" .. ic.label
        local rank = LineRank(guid, char, ic.line)
        if rank and rank < (ic.learn or 0) then
            -- An owner who can't use it yet (the Shaker under Leatherworking
            -- 250, Codex review of #546): carrying one records nothing, and a
            -- record held from before goes.
            if char[key] ~= nil then char[key] = nil; changed = true end
        elseif rank then
            local held = tonumber(char[key])
            local okc, count = pcall(AltStable.API.GetItemCount, ic.item)
            count = okc and AltStable.API.PlainNumber(count) or nil
            if count and count > 0 then
                local s, d = ItemCooldown(ic.item)
                if s then
                    local left = AltStable.API.CooldownLeft(s, d)   -- the clock's wrap (#644)
                    if left > 0 then
                        local expiry = math.floor(now + left + 0.5)
                        if not held or held <= now or math.abs(held - expiry) > 60 then
                            char[key] = expiry; changed = true
                        end
                    elseif not held or AltStable.Cooldowns.ZeroEnds(held, now, ic.length) then
                        char[key] = now; changed = true
                    end
                end
            elseif count and held and held <= now then
                char[key] = nil; changed = true
            end
        end
    end
    if changed then
        -- Changed redraws the sheet too: its Leatherworking tooltip is built
        -- when the row renders, and this read comes a frame after the event, so
        -- nothing else would redraw it (Codex review of #464).
        Changed(guid)
    end
    return changed
end

-- Bag cooldown events and the Shaker's own cast come in bursts: one read on
-- the next frame for all of them. The flag is on AT, so a test's reset can
-- clear a read its dropped timer never ran (BootstrapPlugin, which builds the
-- reset, is at Lua 5.1's 60 upvalues).
local function QueueItemRead()
    if AT.itemReadPending then return end
    AT.itemReadPending = true
    C_Timer.After(0, function()
        AT.itemReadPending = false
        ReadItemCooldowns()
    end)
end

------------------------------------------------------------
-- Ownership: GetProfessions() for the character being played
------------------------------------------------------------

-- { [skillLine] = { rank, max } }, or nil when the API is missing or broken.
-- All of GetProfessions' returns are read: Forever returns seven (measured,
-- "nil x 7"), and a fixed five would drop whatever sits in the last two.
local function ReadOwned()
    if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then return nil end
    local res = { pcall(GetProfessions) }
    if not res[1] then return nil end
    local owned = {}
    for i = 2, table.maxn(res) do
        local idx = res[i]
        if idx then
            local ok2, _, _, rank, maxRank, _, _, line = pcall(GetProfessionInfo, idx)
            if not ok2 then return nil end
            line = tonumber(line)
            if line and BY_LINE[line] then owned[line] = { rank = tonumber(rank) or 0, max = tonumber(maxRank) or 0 } end
        end
    end
    return owned
end

local pendingLoss   -- { lines = "171,393", at = time() } awaiting confirmation

-- Reconcile the store with what the character has now.
--
-- LOSING a profession is believed only when two reads at least LOSS_CONFIRM
-- seconds apart agree on exactly which lines are gone. At login GetProfessions
-- can answer before the skill lines have loaded - empty, or with lines missing -
-- and the login timer and the SKILL_LINES_CHANGED debounce can land two reads
-- in the same second. Believing that would delete complete scans and sync the
-- loss (review of #132). Gains and skill changes apply at once.
local function RefreshOwnership()
    local guid = UnitGUID and UnitGUID("player")
    if not guid then return end
    local owned = ReadOwned()
    if not owned then return end
    local e = Entry(guid)

    local lost = {}
    for line in pairs(e.profs) do if not owned[line] then lost[#lost + 1] = line end end
    table.sort(lost)
    local lostKey = table.concat(lost, ",")
    local confirmedLoss = false
    if #lost > 0 then
        if pendingLoss and pendingLoss.lines == lostKey and time() - pendingLoss.at >= LOSS_CONFIRM then
            confirmedLoss = true
            pendingLoss = nil
        else
            if not (pendingLoss and pendingLoss.lines == lostKey) then
                pendingLoss = { lines = lostKey, at = time() }
            end
            C_Timer.After(LOSS_CONFIRM + 1, RefreshOwnership)
        end
    else
        pendingLoss = nil
    end

    local changed, char = false, AltStableDB and AltStableDB[guid]
    if confirmedLoss then
        for _, line in ipairs(lost) do
            e.profs[line] = nil
            -- The cooldowns go with it (Changed, below, redraws the sheet).
            if BY_LINE[line] then ClearCooldowns(char, BY_LINE[line].label) end
            changed = true
        end
    end
    for line, s in pairs(owned) do
        local p = e.profs[line]
        if not p then
            e.profs[line] = { rank = s.rank, max = s.max, known = {} }
            changed = true
        elseif p.rank ~= s.rank or p.max ~= s.max then
            p.rank, p.max = s.rank, s.max
            changed = true
        end
    end
    -- A character seen with no professions at all is a snapshot too ("has none"),
    -- so the first read always stamps.
    -- A rank moved: the Salt Shaker's skill (#545) may have been reached after
    -- the bag read that skipped it (Codex review of #546). One read, next frame.
    if changed or not e.stamp then Bump(e); Changed(guid); QueueItemRead() end
end

------------------------------------------------------------
-- The scan: only while a window is open, only of our own profession
------------------------------------------------------------

local scan = { open = false, gen = 0, retries = 0 }
local MAX_RETRIES = 3

-- A candidate snapshot of the open window, or nil and why not. Nothing here
-- writes: a candidate is committed whole or not at all.
local function Candidate()
    local t = TS()
    if not scan.open then return nil, "closed" end
    local ok, v
    ok, v = Try(t.IsTradeSkillReady);     if ok and v == false then return nil, "not ready" end
    ok, v = Try(t.IsDataSourceChanging);  if ok and v then return nil, "changing" end
    ok, v = Try(t.IsTradeSkillLinked);    if ok and v then return nil, "linked" end
    ok, v = Try(t.IsTradeSkillGuild);     if ok and v then return nil, "guild" end
    ok, v = Try(t.IsNPCCrafting);         if ok and v then return nil, "npc" end
    local okb, base = Try(t.GetBaseProfessionInfo)
    local line = okb and type(base) == "table" and tonumber(base.professionID)
    if not line or not BY_LINE[line] then return nil, "no profession" end
    -- Only a profession this character has. A window can show one it does not
    -- (Forever's overview has a tab per profession; unmeasured) and filing that
    -- as a complete scan would make the alt an owner who knows nothing.
    local owned = ReadOwned()
    if not (owned and owned[line]) then return nil, "not owned" end
    local okr, ids = Try(t.GetAllRecipeIDs)
    if not okr or type(ids) ~= "table" or #ids == 0 then return nil, "no recipes" end

    -- cdOk: every cooldown read answered. A read that FAILED (absent or
    -- throwing) says nothing about readiness - folding it into "nil" turned a
    -- running cooldown into "ready" and synced that (Codex review of #132) - so
    -- one failure leaves the whole profession's cooldown fields as they are.
    local known, cds, labels, cdOk = {}, {}, {}, true
    local catalogued = {}   -- labels from RecipeData's `cd` (#545)
    for _, id in ipairs(ids) do
        local oki, info = Try(t.GetRecipeInfo, id)
        -- Never measured to happen (727 IDs, no nil), but a half-read list
        -- would read as "unlearned" for everything missing: abandon instead.
        if not oki or type(info) ~= "table" then return nil, "incomplete" end
        if info.learned then
            known[id] = true
            -- The cooldown it files under: RecipeData's `cd` for a recipe it has
            -- (#545) - the shared Transmute, Iron to Gold's own hour, nothing for
            -- a recipe without one - in English on every client. The localized
            -- name only for a recipe newer than the data.
            local r = Recipe(id)
            local label
            if r then label = r.cd else label = CooldownLabel(info.name) end
            if label then
                labels[label] = true
                if r then catalogued[label] = true end
                local okc, left = Try(t.GetRecipeCooldown, id)
                if not okc then
                    cdOk = false
                else
                    left = tonumber(left)
                    if left and left > 0 then cds[label] = math.max(cds[label] or 0, left) end
                end
            end
        end
    end
    -- The learned recipes' reagents (#348), once per profession per opening:
    -- a scan re-runs after every craft, and the amounts don't change between.
    -- A recipe whose answer can't be read is left out, keeping what we hold.
    local reagents
    if scan.reagentsLine ~= line then
        reagents = {}
        for id in pairs(known) do reagents[id] = SchematicReagents(id) end
    end
    return { line = line, rank = tonumber(base.skillLevel) or 0, max = tonumber(base.maxSkillLevel) or 0,
             known = known, cds = cds, labels = labels, catalogued = catalogued, cdOk = cdOk,
             reagents = reagents }
end

local function Commit(c)
    local guid = UnitGUID and UnitGUID("player")
    if not guid then return end
    local e = Entry(guid)
    local p = e.profs[c.line]
    local changed = false
    if not p then
        p = { known = {} }; e.profs[c.line] = p; changed = true
    end
    if not setsEqual(p.known, c.known) or p.rank ~= c.rank or p.max ~= c.max or not p.full then
        p.known, p.rank, p.max = c.known, c.rank, c.max
        changed = true
    end
    if ClearLearnedWishes(e) then changed = true end
    p.full = time()   -- "last verified", whether or not anything moved
    if changed then Bump(e) end
    local cdChanged = c.cdOk
        and ApplyCooldowns(AltStableDB and AltStableDB[guid], BY_LINE[c.line].label, c.cds, c.labels, c.catalogued)
        or false
    -- A cooldown alone must reach peers too: the core only sends a character
    -- whose lastUpdate moved, and no recipe changed.
    -- Changed also redraws the sheet's Cooldowns view (#543, #545).
    if changed or cdChanged then Changed(guid) end
    if changed then QueueItemRead() end   -- a rank moved: the Shaker's skill (as RefreshOwnership)
    -- Not a change of the character's: the store is account-wide and never
    -- synced, so only the tab redraws.
    if c.reagents then
        scan.reagentsLine = c.line
        if ApplyWindowReagents(c.reagents) and AT.isActive and AT.RequestRefresh then AT.RequestRefresh() end
    end
end

local function RunScan(gen)
    if gen ~= scan.gen then return end
    local c, why = Candidate()
    if c then scan.retries = 0; Commit(c); return end
    if why == "incomplete" or why == "not ready" or why == "no recipes" then
        if scan.retries < MAX_RETRIES then
            scan.retries = scan.retries + 1
            C_Timer.After(1, function() RunScan(gen) end)
        end
    end
end

local function ScheduleScan()
    scan.gen = scan.gen + 1
    scan.retries = 0
    local gen = scan.gen
    C_Timer.After(0.5, function() RunScan(gen) end)
end

local function OnShow()   scan.open = true; scan.reagentsLine = nil; ScheduleScan() end
local function OnClose()  scan.open = false; scan.gen = scan.gen + 1 end
local function OnChanging() scan.gen = scan.gen + 1 end

-- Learned with the window shut (a trainer, a recipe item): add it at once,
-- as a positive fact. It does not make the profession's list complete.
local function OnRecipeLearned(recipeID)
    recipeID = tonumber(recipeID)
    local guid = UnitGUID and UnitGUID("player")
    if not recipeID or not guid then return end
    local line
    local ok, info = Try(TS().GetProfessionInfoByRecipeID, recipeID)
    if ok and type(info) == "table" then
        -- The CHILD line comes back (2937 for Alchemy); its parent is the one we key by.
        line = tonumber(info.parentProfessionID)
        if not BY_LINE[line or -1] then line = tonumber(info.professionID) end
    end
    if not BY_LINE[line or -1] then
        local r = Recipe(recipeID)
        line = r and r.skill and r.skill[1]
    end
    if not BY_LINE[line or -1] then return end   -- the next full scan will have it
    local e = Entry(guid)
    local p = e.profs[line]
    if not p then p = { known = {} }; e.profs[line] = p end
    if p.known[recipeID] then return end
    p.known[recipeID] = true
    ClearLearnedWishes(e)
    Bump(e)
    Changed(guid)
end

------------------------------------------------------------
-- Sync
--   v1|s=<stamp>[|w=<id,id,...>]|p=<line>:<rank>:<max>:<full or ->:<id,id,...>;...
-- `p=` present and empty = "no professions". Missing = malformed.
-- `w=` is the wishlist (#271), only when there is one. Still v1: every parser
-- reads s= at the start and p= at the end, so an older one skips w= and keeps
-- the rest. No w= = no wishes.
------------------------------------------------------------

local function SerializePlayer(guid)
    local e = AltStableProfessionsDB[guid]
    if type(e) ~= "table" or not e.stamp then return "" end
    -- Always the whole snapshot when the core sends this character: a filter on
    -- our own stamp could hold back a snapshot the peer never received (the
    -- core's lastUpdate moves for many reasons; Codex review of the plan).
    local lines = {}
    for line in pairs(e.profs or {}) do lines[#lines + 1] = line end
    table.sort(lines)
    local parts = {}
    for _, line in ipairs(lines) do
        local p = e.profs[line]
        local ids = {}
        for id in pairs(p.known or {}) do ids[#ids + 1] = id end
        table.sort(ids)
        parts[#parts + 1] = string.format("%d:%d:%d:%s:%s", line, p.rank or 0, p.max or 0,
            p.full and tostring(p.full) or "-", table.concat(ids, ","))
    end
    local wish = {}
    for id in pairs(type(e.wish) == "table" and e.wish or {}) do
        if tonumber(id) then wish[#wish + 1] = id end
    end
    table.sort(wish)
    local w = #wish > 0 and ("|w=" .. table.concat(wish, ",")) or ""
    return BLOB_VERSION .. "|s=" .. e.stamp .. w .. "|p=" .. table.concat(parts, ";")
end

-- The w= field, or nil for none; false when malformed.
local function ParseWish(rest)
    local s = rest:match("|w=([^|]*)|")
    if not s then return nil end
    if not s:match("^[%d,]*$") then return false end
    local wish = {}
    for id in s:gmatch("%d+") do wish[tonumber(id)] = true end
    return next(wish) and wish or nil
end

-- Lines this build does not know (a newer peer's) are skipped, not stored: a
-- stored line with no entry in BY_LINE has no label, and everything that files
-- or clears a cooldown under it would fail.
local function ParseProfs(s)
    local profs = {}
    if s == "" then return profs end
    for seg in s:gmatch("[^;]+") do
        local line, rank, max, full, ids = seg:match("^(%d+):(%d+):(%d+):([%d%-]+):([%d,]*)$")
        line = tonumber(line)
        if not line then return nil end
        if full ~= "-" and not tonumber(full) then return nil end
        local known = {}
        for id in ids:gmatch("[^,]+") do
            local n = tonumber(id)
            if not n then return nil end
            known[n] = true
        end
        if BY_LINE[line] then
            profs[line] = { rank = tonumber(rank), max = tonumber(max), full = tonumber(full), known = known }
        end
    end
    return profs
end

local function DeserializePlayer(guid, blob)
    if not guid or type(blob) ~= "string" or blob == "" then return end
    local ver, rest = blob:match("^(v%d+)|(.*)$")
    if ver ~= BLOB_VERSION then return end              -- a newer format: ignore, never wipe
    local stamp = tonumber(rest:match("^s=(%d+)"))
    local profStr = rest:match("|p=([^|]*)$")
    if not stamp or not profStr then return end
    -- Strictly newer only. Stamps go up per character wherever it is played, so
    -- this also takes one of our own alts played on another PC - the core takes
    -- its record then, and refusing the snapshot left the two apart for good
    -- (review of #132) - while our own echoes come back equal and are ignored.
    local held = AltStableProfessionsDB[guid]
    if type(held) == "table" and (held.stamp or 0) >= stamp then return end
    local profs = ParseProfs(profStr)
    if not profs then return end                        -- malformed: keep what we have
    local wish = ParseWish(rest)
    if wish == false then return end
    AltStableProfessionsDB[guid] = { stamp = stamp, profs = profs, wish = wish }
    -- No TouchCharacter: receiving is not a change of ours, and a relay that
    -- moved lastUpdate would make every peer re-send it forever. The core marks
    -- the record changed instead, on this true (#422): a newer stamp stored.
    if AT.isActive and AT.RequestRefresh then AT.RequestRefresh() end
    if AltStable.NotifyItemDataChanged then AltStable.NotifyItemDataChanged() end   -- #503
    return true
end

------------------------------------------------------------
-- Housekeeping
------------------------------------------------------------

-- A snapshot whose character the core has no record of is kept, invisible
-- (every read goes through AltStableDB), until a forget or a cleanup (#418):
-- its wishlist exists nowhere else.
local function DropForgottenOrphans()
    return AltStable.DropForgottenOrphans and AltStable.DropForgottenOrphans(AltStableProfessionsDB) or 0
end

local function Cleanup(keepGuid)
    for guid in pairs(AltStableProfessionsDB) do
        if guid ~= keepGuid then AltStableProfessionsDB[guid] = nil end
    end
end

------------------------------------------------------------
-- Read model
------------------------------------------------------------

-- Hidden, or on another ruleset with "Show only this ruleset's characters" on
-- (#680): out of the lists, still counted where "nobody" is decided.

-- What a row with no owner says of the characters left out (Codex on #695):
-- they may know it, and nothing else on the row would say why it is listed.
local function LeftOutNote(n)
    if (n or 0) <= 0 then return nil end
    return (n == 1 and "1 character not shown" or (n .. " characters not shown"))
        .. " (hidden, or on another ruleset) may know it."
end
AT.LeftOutNote = LeftOutNote
local function IsHidden(guid)
    return AltStable.IsCharacterLeftOut and AltStable.IsCharacterLeftOut(guid) or false
end

-- Everyone who has this profession, as far as anything says so:
--   "full"      - a complete scan to go on
--   "partial"   - only learned-recipe events
--   "unscanned" - owns it (GetProfessions, or the core's skill field for an alt
--                 the plugin never saw), but no window was ever read
-- Hidden characters are left out of the list, and counted: they still decide
-- whether "nobody" can be said at all.
-- One character as an owner of a line, or nil: this plugin's snapshot once it
-- has one (a confirmed loss must not come back from a stale core rank), the
-- core's skill field only before that. Owners' rule, and the Cooldowns view's (#545).
local function OwnerOf(guid, c, line)
    local e = AltStableProfessionsDB[guid]
    local p = type(e) == "table" and e.profs and e.profs[line]
    if p then
        local state = p.full and "full" or (next(p.known or {}) and "partial" or "unscanned")
        return { guid = guid, name = c.name, class = c.class, realm = c.realm,
                 rank = p.rank or 0, max = p.max or 0, known = p.known or {},
                 full = p.full, state = state }
    elseif not (type(e) == "table" and e.stamp) and CoreSkill(c, line) then
        return { guid = guid, name = c.name, class = c.class, realm = c.realm,
                 rank = CoreSkill(c, line), max = 0, known = {}, state = "unscanned" }
    end
end

local function Owners(line)
    local out, hidden = {}, 0
    for guid, c in pairs(AltStableDB or {}) do
        if type(c) == "table" and c.name then
            local o = OwnerOf(guid, c, line)
            if o then
                if IsHidden(guid) then hidden = hidden + 1 else out[#out + 1] = o end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.rank ~= b.rank then return a.rank > b.rank end
        return (a.name or "") < (b.name or "")
    end)
    return out, hidden
end

-- The recipes of a line: the generated catalogue, less those whose requirement
-- Wowhead does not know (quite possibly not learnable yet), plus anything an
-- alt actually knows that the catalogue lacks (a newer patch).
local function Catalogue(line, owners)
    local set = {}
    for _, id in ipairs(LineRecipes(line)) do set[id] = true end
    for _, o in ipairs(owners) do for id in pairs(o.known) do set[id] = true end end
    return set
end

-- Names come from the client. One the client does not have yet is asked for
-- ONCE; SPELL_DATA_LOAD_RESULT redraws only for an ID we asked about that did
-- load. Asking again on every redraw, and redrawing on every answer, turned an
-- ID the client lacks into a redraw every frame (review of #132).
local names, requested = {}, {}
local function RecipeName(id)
    if names[id] then return names[id] end
    local n
    if C_Spell and C_Spell.GetSpellName then
        local ok, v = pcall(C_Spell.GetSpellName, id); if ok then n = v end
    end
    if n and n ~= "" then names[id] = n; return n end
    if not requested[id] then
        requested[id] = true
        if C_Spell and C_Spell.RequestLoadSpellData then pcall(C_Spell.RequestLoadSpellData, id) end
    end
    return nil
end

local function OnSpellData(id, success)
    id = tonumber(id)
    if not id or not requested[id] then return false end
    requested[id] = nil
    if not success then
        requested[id] = "failed"   -- never asked again this session
        return false
    end
    if AT.isActive then AT.RequestRefresh() end
    -- A recipe's name is an item search alias (#503), whichever tab is open.
    if AltStable.NotifyItemDataChanged then AltStable.NotifyItemDataChanged() end
    return true
end

local function RecipeIcon(id)
    local r = Recipe(id)
    if r and r.makes and C_Item and C_Item.GetItemIconByID then
        local ok, icon = pcall(C_Item.GetItemIconByID, r.makes)
        if ok and icon then return icon end
    end
    if C_Spell and C_Spell.GetSpellTexture then
        local ok, icon = pcall(C_Spell.GetSpellTexture, id)
        if ok and icon then return icon end
    end
    return "Interface\\Icons\\INV_Misc_QuestionMark"
end

local SOURCE_LABELS = { [1] = "Crafted", [2] = "Drop", [3] = "PvP", [4] = "Quest", [5] = "Vendor",
                        [6] = "Trainer", [7] = "Discovery", [16] = "Fished", [21] = "Pickpocket" }

-- A recipe a quartermaster sells for Merchant's Favor (#270) says its price
-- where "Vendor" would be: the price is what an alt has to save up.
local function SourceText(r)
    if not r then return "?" end
    local favor = r.favor and (r.favor .. " Favor")
    if not r.src then return favor or "?" end
    local t = {}
    for _, c in ipairs(r.src) do
        if c == 5 and favor then
            t[#t + 1] = favor
            favor = nil
        else
            t[#t + 1] = SOURCE_LABELS[c] or "Other"
        end
    end
    if favor then table.insert(t, 1, favor) end
    return table.concat(t, ", ")
end

-- Any source a player can go and get it from, other than a trainer.
local function HasNonTrainerSource(r)
    for _, c in ipairs((r and r.src) or {}) do if c ~= TRAINER then return true end end
    return false
end

-- What can be said about one owner and one recipe - the ONE rule the tab and
-- the item tooltips share (they had a copy each, and the copies drifted;
-- review of #133):
--   "known"     the owner knows it
--   "unscanned" no complete scan: nothing negative can be said
--   "unknown"   complete scan, not known, and Wowhead does not know the requirement
--   "meets"     complete scan, not known, meets the SKILL requirement - only that:
--               specialisations, reputation and quests are not in the data
--   "low"       complete scan, not known, under the requirement
-- `need`, when given, is the requirement instead of the recipe's `learn`: a
-- recipe item's own rank (its tooltip).
local function Verdict(o, id, need)
    if o.known[id] then return "known" end
    if o.state ~= "full" then return "unscanned" end
    -- No skill read (0 or less): not "too low", unknown (#723).
    if (tonumber(o.rank) or 0) <= 0 then return "unknown" end
    local r = Recipe(id)
    need = need or (r and r.learn)
    if not need then return "unknown" end
    return o.rank >= need and "meets" or "low"
end

-- Who can craft what, for the core's item search (#503), in one pass:
--   { [itemID] = { crafters = { { guid, name, class, line } }, aliases = { name } } }
-- A crafter is a character the sheet lists (named, not hidden) who KNOWS a
-- recipe making the item - Verdict's "known", the "Can craft" tooltip's
-- rule; a partial scan's learned recipe is known too. One entry per
-- character however many of its recipes make it, `line` the profession's name.
-- `aliases`: the recipes' own names, so "Transmute" finds Arcanite Bar. A name
-- the client hasn't loaded yet is asked for (RecipeName), and its arrival
-- tells the search (OnSpellData).
local function ItemCrafters()
    local out = {}
    for guid, c in pairs(AltStableDB or {}) do
        if type(c) == "table" and c.name and not IsHidden(guid) then
            for _, l in ipairs(LINES) do
                local o = OwnerOf(guid, c, l.line)
                if o then
                    for id in pairs(o.known) do
                        local r = Recipe(id)
                        if r and r.makes then
                            local e = out[r.makes]
                            if not e then e = { crafters = {}, aliases = {}, by = {}, named = {} }; out[r.makes] = e end
                            if not e.by[guid] then
                                e.by[guid] = true
                                e.crafters[#e.crafters + 1] = { guid = guid, name = c.name, class = c.class, line = l.label }
                            end
                            local n = RecipeName(id)
                            if n and not e.named[n] then
                                e.named[n] = true
                                e.aliases[#e.aliases + 1] = n
                            end
                        end
                    end
                end
            end
        end
    end
    for _, e in pairs(out) do
        e.by, e.named = nil, nil
        table.sort(e.crafters, function(a, b) return (a.name or "") < (b.name or "") end)
    end
    return out
end

local function MeetsSkill(o, id)
    return Verdict(o, id) == "meets"
end

-- What "nobody" may honestly be called for a line's owners: "Nobody knows" only
-- when every owner - hidden ones too, who are not in the list and may know it -
-- has a complete scan. Otherwise no owner is RECORDED (#534's wording); the
-- row's tooltip names the alts not scanned yet.
local function NobodyText(owners, hidden)
    local all = #owners > 0 and (hidden or 0) == 0
    for _, o in ipairs(owners) do if o.state ~= "full" then all = false end end
    return all and "Nobody knows" or "No known owner recorded"
end

-- A class-coloured name, and a list of them capped at four and "+N": a line on
-- a tooltip does not wrap, and ten alts with First Aid would run off the screen.
local function ColorName(o)
    local esc = AltStable.ClassColor and AltStable.ClassColor(o.class) or ""
    return (esc ~= "" and esc or "|cffe6e6e6") .. (o.name or "?") .. "|r"
end

local NAMES_SHOWN = 4
local function NameList(list, fmt)
    local parts = {}
    for i, o in ipairs(list) do
        if i > NAMES_SHOWN then parts[#parts + 1] = "+" .. (#list - NAMES_SHOWN); break end
        parts[#parts + 1] = ColorName(o) .. (fmt and fmt(o) or "")
    end
    return table.concat(parts, ", ")
end

-- The same colours the game uses, for the focused alt's skill.
-- The fourth return names it, for the detail pane (#269); nil when unknown.
local function DifficultyColor(r, rank)
    if not r or not rank or rank <= 0 then return 1, 1, 1 end
    if r.learn and rank < r.learn then return 0.9, 0.2, 0.2, "too low" end
    local c = r.colors
    if not c then return 1, 1, 1 end
    if rank < c[2] then return 1, 0.5, 0.25, "orange" end
    if rank < c[3] then return 1, 1, 0, "yellow" end
    if rank < c[4] then return 0.25, 0.75, 0.25, "green" end
    -- Lighter than the game's 0.5 grey: a max-level alt's list is nearly all
    -- grey, and at 0.5 it read as disabled (GPT on #727).
    return 0.68, 0.68, 0.68, "grey"
end

-- Owners of every line, computed once per redraw and shared by the picker, the
-- cards and the rows.
local function AllOwners()
    local by = {}
    for _, p in ipairs(PROFESSIONS) do
        local list, hidden = Owners(p.line)
        by[p.line] = { list = list, hidden = hidden }
    end
    return by
end

------------------------------------------------------------
-- Reagents across the stable (#268)
--
-- RecipeData carries each recipe's reagents (the client's SpellReagents), flat:
-- { item, count, item, count... }. The counts are the Warband plugin's: it
-- publishes AltStable.ItemHolders while it is loaded - every alt's bags and
-- bank. Without it nothing is claimed about who holds what: "not counted" is
-- not "nobody has any".
------------------------------------------------------------

local function ReagentsCounted()
    return type(AltStable.ItemHolders) == "function"
end

-- One item's holders, hidden alts left out, most first, or nil when Warband's
-- answer could not be read (it threw, or gave no list): unknown, which is not
-- zero (Codex review of #277). `cache` (optional) is one per redraw: a list
-- asks for the same Empty Vial a hundred times.
local function Holders(item, cache)
    if cache and cache[item] then return cache[item] end
    local ok, _, list, unseen = pcall(AltStable.ItemHolders, item)
    if not ok or type(list) ~= "table" then return nil end
    -- Our own alts whose bags or bank were never read (#423), hidden ones left
    -- out as everywhere here: "nobody has it" can't be said while there are any.
    local notRead, unseenSet = 0, {}
    for _, g in ipairs(type(unseen) == "table" and unseen or {}) do
        if not IsHidden(g) then notRead = notRead + 1; unseenSet[g] = true end
    end
    local total, out = 0, {}
    for _, h in ipairs(list) do
        -- Bags and bank only: an item in the mail can't be crafted with until it
        -- is taken (#312), so a holder with nothing else is no holder here.
        local n = (h.bags or 0) + (h.bank or 0)
        if not IsHidden(h.guid) and n > 0 then
            total = total + n
            out[#out + 1] = { guid = h.guid, name = h.name, class = h.class, n = n, bankStale = h.bankStale }
        end
    end
    table.sort(out, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return (a.name or "") < (b.name or "")
    end)
    local res = { total = total, list = out, unseen = notRead, unseenSet = unseenSet }
    if cache then cache[item] = res end
    return res
end

-- What stops one alt mailing another (#386): "faction", "ruleset", or nil when
-- nothing does. The rule is the core's (AltStable.Barriers), shared with the
-- item tooltips' faction and ruleset options (#403).
local function Barrier(fromGuid, toGuid)
    local otherFaction, otherRuleset = AltStable.Barriers(fromGuid, toGuid)
    if otherFaction then return "faction" end
    if otherRuleset then return "ruleset" end
    return nil
end

-- What the stable can do about one recipe, or nil and why when nothing can be
-- said: "none" (no reagent data), "absent" (no Warband to count with), "failed"
-- (a count could not be read - nothing is claimed then either). Pure over the stores:
--   reagents = { { item, need, total, holders, reach } } for one craft; `reach`
--              the most any one crafter can gather of it (its own and what can
--              be mailed to it), nil without crafters
--   enough   = every reagent's total across the stable covers one craft
--   ready    = one of the crafters can gather every reagent (#386)
--   crafters = for each of `knowers`: { owner, ready, short = { { item, need, have, from,
--              away, wall } } }, `from` the alt holding the most that can mail it;
--              when what can be mailed falls short, `away` the one holding the most
--              that can't, `wall` why ("faction" or "ruleset"). An empty `short` is
--              "has it all"
local function ReagentPlan(id, knowers, cache)
    local list = Reagents(id)
    if not list then return nil, "none" end
    if not ReagentsCounted() then return nil, "absent" end
    local plan = { reagents = {}, enough = true, ready = false, crafters = {} }
    for i = 1, #list - 1, 2 do
        local item, need = list[i], list[i + 1]
        local h = Holders(item, cache)
        if not h then return nil, "failed" end
        plan.reagents[#plan.reagents + 1] = { item = item, need = need, total = h.total, holders = h.list,
                                              unseen = h.unseen or 0, unseenSet = h.unseenSet or {} }
        if h.total < need then plan.enough = false end
    end
    for _, o in ipairs(knowers or {}) do
        local short, ready = {}, true
        for _, g in ipairs(plan.reagents) do
            local have, reach, from, away, wall = 0, 0, nil, nil, nil
            for _, h in ipairs(g.holders) do
                if h.guid == o.guid then
                    have = h.n
                    reach = reach + h.n
                else
                    local w = Barrier(h.guid, o.guid)
                    if not w then
                        reach = reach + h.n
                        from = from or h
                    elseif not away then
                        away, wall = h, w
                    end
                end
            end
            g.reach = math.max(g.reach or 0, reach)
            if reach < g.need then ready = false end
            if have < g.need then
                -- The blocked holder is named whenever what can be mailed
                -- falls short, even beside one who can (Codex review of #388).
                local blocked = reach < g.need
                short[#short + 1] = { item = g.item, need = g.need, have = have, from = from,
                                      away = blocked and away or nil, wall = blocked and wall or nil,
                                      unseen = g.unseen }
            end
        end
        if ready then plan.ready = true end
        plan.crafters[#plan.crafters + 1] = { owner = o, short = short, ready = ready }
    end
    return plan
end

-- Item names from the client, asked for once when not cached yet (the next
-- hover has them); "item 2840" until then.
local itemRequested = {}
local function ItemName(item)
    local n
    if C_Item and C_Item.GetItemNameByID then
        local ok, v = pcall(C_Item.GetItemNameByID, item); if ok then n = v end
    end
    if n and n ~= "" then return n end
    if not itemRequested[item] and C_Item and C_Item.RequestLoadItemDataByID then
        itemRequested[item] = true
        pcall(C_Item.RequestLoadItemDataByID, item)
    end
    return "item " .. item
end

-- The station, tools and description option (#642): on unless turned off.
local function NeedsOn()
    return not (AltStableConfig and AltStableConfig.professionsRecipeNeeds == false)
end

-- What a recipe needs besides its reagents (#642): the station it is made at
-- (a name, or nil) and its tools (a list of names, maybe empty), from
-- the library's ids and the client's English names (RecipeNames.lua, written
-- by the generator: the library keeps ids only). Nothing with the option off.
local function Needs(r)
    if not NeedsOn() then return nil, {} end
    local d = AltStableRecipeNames or {}
    local station = r and r.station and ((d.stations or {})[r.station] or ("station " .. r.station))
    local tools = {}
    for _, c in ipairs(r and r.tools or {}) do tools[#tools + 1] = (d.tools or {})[c] or ("tool " .. c) end
    for _, i in ipairs(r and r.toolitems or {}) do tools[#tools + 1] = ItemName(i) end
    return station, tools
end

-- The spell's own description, in the player's language, or nil (most
-- recipes that make an item have none: the item's tooltip is its description).
-- "" is also the answer while the spell's data is not loaded (the API's own
-- documentation), even with its name known (Codex review of #643): then the
-- load is asked for once, like a name's, and OnSpellData or OnSpellText
-- redraws the open pane.
local function SpellDescription(id)
    if not (NeedsOn() and C_Spell and C_Spell.GetSpellDescription) then return nil end
    local ok, text = pcall(function()
        local t = C_Spell.GetSpellDescription(id)
        if type(t) == "string" and t ~= "" then return t end
    end)
    if ok and text then return text end
    if requested[id] or not C_Spell.IsSpellDataCached then return nil end
    local okc, cached = pcall(C_Spell.IsSpellDataCached, id)
    if okc and cached == false then
        requested[id] = true
        if C_Spell.RequestLoadSpellData then pcall(C_Spell.RequestLoadSpellData, id) end
    end
    return nil
end

-- SPELL_TEXT_UPDATE: a spell's text came in. Redraws only for the recipe the
-- pane has open (#642). True when it asked for a redraw.
local function OnSpellText(id)
    id = tonumber(id)
    if not (id and AT.isActive and AT.selected and AT.selected.id == id) then return false end
    AT.RequestRefresh()
    return true
end
AT.OnSpellText = OnSpellText   -- on AT, not _test: that table's builder is at Lua 5.1's 60 upvalues

-- True when the game's own lines on GameTooltip already name every one of
-- `names` (#642): its spell tooltip may say "Requires Anvil" itself, and the
-- same line twice is noise. Read before our lines go on.
local function TooltipNames(names)
    local n = GameTooltip:NumLines() or 0
    for _, want in ipairs(names) do
        local found = false
        for i = 1, n do
            local fs = rawget(_G, "GameTooltipTextLeft" .. i)   -- the client makes them as lines are added
            local ok, hit = pcall(function()
                local text = fs and fs:GetText()
                return type(text) == "string" and text:find(want, 1, true) ~= nil
            end)
            if ok and hit then found = true; break end
        end
        if not found then return false end
    end
    return true
end

local CRAFTERS_SHOWN = 4

-- The reagent block of a recipe row's tooltip, as { left, right, lr, lg, lb, rr, rg, rb }
-- lines (a nil right is a single line). Pure, so tests read it.
local function ReagentLines(id, knowers)
    local list, fromWindow = Reagents(id)
    if not list then return {} end
    -- Flagged (#348): these amounts are the profession window's, because
    -- AltStable's own data says otherwise.
    local out = { fromWindow and { "Reagents", "as the profession window showed", 1, 0.82, 0, 0.6, 0.6, 0.6 }
                  or { "Reagents", nil, 1, 0.82, 0 } }
    local plan, why = ReagentPlan(id, knowers)
    if not plan then
        for i = 1, #list - 1, 2 do
            out[#out + 1] = { list[i + 1] .. " x " .. ItemName(list[i]), nil, 1, 1, 1 }
        end
        out[#out + 1] = { why == "failed" and "The counts across your alts could not be read."
                          or "Turn on the Warband Bank tab to count them across your alts.", nil, 0.6, 0.6, 0.6 }
        return out
    end
    local stale, unread = false, false
    for _, g in ipairs(plan.reagents) do
        local parts = {}
        for i, h in ipairs(g.holders) do
            -- Every holder counts toward the total, so every one's bank age
            -- does - not only the three named (Codex review of #277).
            if h.bankStale then stale = true end
            if i <= 3 then
                parts[#parts + 1] = ColorName(h) .. " " .. h.n
            elseif i == 4 then
                parts[#parts + 1] = "+" .. (#g.holders - 3)
            end
        end
        -- With crafters, what one of them can gather (#386), and the stable's
        -- total beside it when that is more: enough held only on the other
        -- faction is not enough. Without crafters, the stable's total.
        local shown, ofTotal = g.total, ""
        if #plan.crafters > 0 then
            shown = g.reach or 0
            if shown < g.total then ofTotal = " |cff999999of " .. g.total .. "|r" end
        end
        local ok = shown >= g.need
        -- Short, with some of our alts unread: maybe not short at all (#423).
        if not ok and (g.unseen or 0) > 0 then unread = true end
        out[#out + 1] = { g.need .. " x " .. ItemName(g.item),
                          (ok and "|cff40ff40" or "|cffff4040") .. shown .. "|r" .. ofTotal ..
                          (#parts > 0 and ("  " .. table.concat(parts, ", ")) or ""),
                          1, 1, 1, 1, 1, 1 }
    end
    if stale then out[#out + 1] = { "Some bank counts are over a week old.", nil, 0.6, 0.6, 0.6 } end
    if unread then
        out[#out + 1] = { "Some of your alts' bags or bank aren't recorded yet.", nil, 0.6, 0.6, 0.6 }
    end
    for i, c in ipairs(plan.crafters) do
        if i > CRAFTERS_SHOWN then
            out[#out + 1] = { "+" .. (#plan.crafters - CRAFTERS_SHOWN) .. " more who know it", nil, 0.6, 0.6, 0.6 }
            break
        end
        local right
        if #c.short == 0 then
            right = "|cff40ff40has the reagents|r"
        else
            local s = c.short[1]
            -- Who can mail it, and who holds it but can't (#386).
            local whoParts = {}
            if s.from then whoParts[#whoParts + 1] = ColorName(s.from) .. " has " .. s.from.n end
            if s.away then
                whoParts[#whoParts + 1] = ColorName(s.away) .. " has " .. s.away.n .. ", other " .. s.wall
            end
            -- Nobody named: "nobody (else) has it" only when every one of our
            -- alts' bags and bank was read; otherwise none is recorded (#423).
            local who
            if #whoParts > 0 then
                who = " (" .. table.concat(whoParts, "; ") .. ")"
            elseif (s.unseen or 0) > 0 then
                who = s.have > 0 and " (none recorded elsewhere)" or " (none recorded)"
            else
                who = s.have > 0 and " (nobody else has it)" or " (nobody has it)"
            end
            right = "needs " .. (s.need - s.have) .. " " .. ItemName(s.item) .. who ..
                (#c.short > 1 and (" +" .. (#c.short - 1)) or "")
        end
        out[#out + 1] = { ColorName(c.owner), right, 1, 1, 1, 1, 1, 1 }
    end
    return out
end

-- The list's order (#723, PR 2). By default profession, skill, name. A
-- heading's click sorts by its column, in the column's first direction
-- (Recipe A-Z, Skill low to high, Source A-Z by what the cell says, Known by
-- most first); the same heading again reverses it. The default order breaks
-- every tie, and a recipe with no skill or source known stays last either
-- way. For the session only: AT.sort. Source too, at the owner's ask.
AT.SORTS = { recipe = "asc", skill = "asc", source = "asc", known = "desc" }
-- Text compares as the character sheet's does (Codex on #726): the client's
-- SortUtil.CompareUtf8i, by locale and case ignored, so an accented name sorts
-- where it should; Lua's byte order is the fallback. Three-way: <0, 0, >0.
function AT.CompareText(x, y)
    local su = rawget(_G, "SortUtil")
    if type(su) == "table" and su.CompareUtf8i then return su.CompareUtf8i(x, y) end
    x, y = x:lower(), y:lower()
    if x < y then return -1 elseif x > y then return 1 end
    return 0
end

function AT.SortRows(rows, sort)
    local key, desc = sort and AT.SORTS[sort.key] and sort.key, sort and sort.desc
    local function Name(r) return r.name or ("~" .. r.id) end
    -- Each row's value read once, before the sort.
    local vals = {}
    if key then
        for _, r in ipairs(rows) do
            local v
            if key == "recipe" then v = Name(r)
            elseif key == "skill" then v = r.recipe and r.recipe.learn
            elseif key == "source" then
                v = SourceText(r.recipe)
                if v == "?" then v = nil end
            elseif key == "known" then v = #(r.knownBy or {}) end
            vals[r] = v
        end
    end
    table.sort(rows, function(a, b)
        if key then
            local va, vb = vals[a], vals[b]
            if (va == nil) ~= (vb == nil) then return vb == nil end
            if va ~= nil then
                local c
                if type(va) == "string" then c = AT.CompareText(va, vb)
                else c = (va < vb and -1) or (va > vb and 1) or 0 end
                -- Booleans from the three-way result: 0 and -1 are both true in Lua.
                if c ~= 0 then
                    if desc then return c > 0 end
                    return c < 0
                end
            end
        end
        if a.line ~= b.line then return a.line < b.line end
        local la, lb = (a.recipe and a.recipe.learn) or 9999, (b.recipe and b.recipe.learn) or 9999
        if la ~= lb then return la < lb end
        if Name(a) ~= Name(b) then return Name(a) < Name(b) end
        return a.id < b.id
    end)
    return rows
end

-- A heading's click: its column, or the same one reversed.
function AT.SortBy(key)
    if not AT.SORTS[key] then return end
    if AT.sort and AT.sort.key == key then
        AT.sort = { key = key, desc = not AT.sort.desc }
    else
        AT.sort = { key = key, desc = AT.SORTS[key] == "desc" }
    end
    AT.scrollRow = 0
    AT.Refresh()
end

-- Builds the list the panel shows. Pure: state in, rows out, so tests drive it.
--   state = { line, search, filter ("all"|"known"|"missing"|"nobody"|"craftable"|"wishlist"),
--             onlyDrops, onlyFavor,
--             focus (guid), owners (from AllOwners, optional), sort (AT.sort) }
local function BuildRows(state)
    local lines = {}
    local search = (state.search or ""):lower()
    if search ~= "" then
        for _, p in ipairs(PROFESSIONS) do lines[#lines + 1] = p.line end   -- search spans them all
    else
        lines[1] = state.line
    end
    local ownersBy = state.owners or AllOwners()
    local reagentCache = {}
    local rows = {}
    for _, line in ipairs(lines) do
        local entry = ownersBy[line] or { list = {}, hidden = 0 }
        local owners = entry.list
        local focus
        for _, o in ipairs(owners) do if o.guid == state.focus then focus = o end end
        local nobodyText = NobodyText(owners, entry.hidden)
        for id in pairs(Catalogue(line, owners)) do
            local name = RecipeName(id)
            local keep = search == "" or (name and name:lower():find(search, 1, true))
            -- After the name: a search must not adapt every recipe it passes over.
            local r = keep and Recipe(id) or nil
            if keep and state.onlyDrops and not HasNonTrainerSource(r) then keep = false end
            if keep and state.onlyFavor and not (r and r.favor) then keep = false end
            if keep then
                local knownBy, wantedBy = {}, {}
                for _, o in ipairs(owners) do
                    if o.known[id] then knownBy[#knownBy + 1] = o end
                    if Wants(o.guid, id) then wantedBy[#wantedBy + 1] = o end
                end
                local f = state.filter or "all"
                -- A card is selected, but its alt has no `line`: a search spans
                -- every line. It is still the one asked about, never everyone,
                -- so this line has nothing of its (#363). A recipe on two lines
                -- shows on the alt's own one.
                local elsewhere = state.focus and not focus
                if f == "known" then
                    if focus then keep = focus.known[id] and true or false
                    elseif elsewhere then keep = false
                    else keep = #knownBy > 0 end
                elseif f == "missing" then
                    -- Missing is a claim about what someone does NOT know: only
                    -- ever made for an alt with a complete scan - and never for
                    -- a profession it does not have.
                    if focus then
                        keep = focus.state == "full" and not focus.known[id]
                    elseif elsewhere then
                        keep = false
                    else
                        keep = false
                        for _, o in ipairs(owners) do
                            if o.state == "full" and not o.known[id] then keep = true; break end
                        end
                    end
                elseif f == "nobody" then
                    keep = #knownBy == 0
                elseif f == "craftable" then
                    -- Someone (the focused alt, if one is) knows it, and can
                    -- gather every reagent for one craft: its own, and what its
                    -- other alts can mail it - not the other faction's (#386).
                    -- Not counted (no Warband) keeps nothing: it is not a yes.
                    local crafters
                    if focus then crafters = focus.known[id] and { focus } or nil
                    elseif not elsewhere and #knownBy > 0 then crafters = knownBy end
                    local plan = crafters and ReagentPlan(id, crafters, reagentCache)
                    keep = plan and plan.ready or false
                elseif f == "wishlist" then
                    -- The focused alt's stars, or everyone's. By the selected
                    -- card, not this line's owner: a search spans lines the
                    -- alt does not have, and there "no focus" is not "nobody
                    -- selected" (Codex review of #362).
                    if state.focus then keep = Wants(state.focus, id) else keep = #wantedBy > 0 end
                end
                if keep then
                    rows[#rows + 1] = { id = id, line = line, name = name, recipe = r, knownBy = knownBy,
                                        wantedBy = wantedBy, owners = owners, focus = focus,
                                        selected = state.focus,
                                        nobody = #knownBy == 0 and nobodyText or nil,
                                        leftOut = entry.hidden or 0 }
                end
            end
        end
    end
    return AT.SortRows(rows, state.sort)
end

-- One card per owner: skill, known count against the catalogue, cooldowns.
local function Cards(line, owners)
    owners = owners or Owners(line)
    local total = 0
    for _ in pairs(Catalogue(line, owners)) do total = total + 1 end
    local cards = {}
    local prefix = "cd_" .. BY_LINE[line].label .. "@"
    for _, o in ipairs(owners) do
        local n = 0
        for _ in pairs(o.known) do n = n + 1 end
        local cd
        local char = AltStableDB and AltStableDB[o.guid]
        for k, v in pairs(char or {}) do
            local expiry = type(k) == "string" and k:sub(1, #prefix) == prefix and tonumber(v)
            if expiry then
                local left = expiry - time()
                if not cd or left < cd.left then cd = { label = k:sub(#prefix + 1), left = left } end
            end
        end
        cards[#cards + 1] = { owner = o, known = n, total = total, cooldown = cd }
    end
    return cards
end

------------------------------------------------------------
-- Item tooltips: who wants this recipe, who can craft this
--
-- On a recipe item (RecipeData's `items`, matched by name - an item that
-- matched no recipe or several has no line at all):
--   Wanted by      alts that starred it (#271), unless turned off
--   Known by       alts that know it
--   Meets skill    complete scan, the skill, not known - skill ONLY
--   Skill too low  complete scan, not known, under the requirement
--   Not scanned    owners of the profession we cannot speak for
-- On a crafted item: Can craft, across every recipe that makes it, unless
-- turned off (#590). Not "Crafted by": that reads as the one who made this
-- copy, and a trainer's recipe names every alt with the profession.
-- Hidden characters are left out, as everywhere in the tab.
------------------------------------------------------------

-- How good a verdict is, for an owner of a recipe on several lines: judged by
-- the best of them - knowing it through Tailoring is knowing it, whatever the
-- Leatherworking skill (review of #133).
local VERDICT_RANK = { known = 5, meets = 4, low = 3, unknown = 2, unscanned = 1 }

-- The "Wanted by" line, on unless turned off in Options (#271).
local function WishTooltipOn()
    return not (AltStableConfig and AltStableConfig.professionsWishTooltip == false)
end

-- The "Can craft" line on a crafted item, on unless turned off in Options (#590).
local function CraftersTooltipOn()
    return not (AltStableConfig and AltStableConfig.professionsCraftersTooltip == false)
end

-- A group of characters for the tooltip (#542): { label, names = { { name,
-- detail } } }, a class-coloured name and its detail ("150, needs 225") or
-- nil. The core draws it, one per line or side by side (AppendRecipeGroups).
local function Group(label, list, detail)
    local names = {}
    for i, o in ipairs(list) do
        names[i] = { name = ColorName(o), detail = detail and detail(o) or nil, guid = o.guid }
    end
    return { label = label, names = names }
end

-- The groups for one item. Pure, so tests read it.
local function TooltipGroups(itemID)
    itemID = tonumber(itemID)
    if not itemID then return {} end
    BuildIndexes()
    -- Owners once per line for this whole tooltip, however many recipes ask.
    local ownersCache = {}
    local function OwnersOf(line)
        if not ownersCache[line] then
            local list, hidden = Owners(line)
            ownersCache[line] = { list = list, hidden = hidden }
        end
        return ownersCache[line]
    end

    local out = {}
    for _, id in ipairs(byTeach[itemID] or {}) do
        local r = Recipe(id)
        local need = itemNeed[itemID] or r.learn   -- this item's, when it asks more
        local best, order, hidden = {}, {}, 0
        for _, line in ipairs(r.skill or {}) do
            if BY_LINE[line] then
                local o = OwnersOf(line)
                hidden = hidden + o.hidden
                for _, owner in ipairs(o.list) do
                    local v = Verdict(owner, id, need)
                    local held = best[owner.guid]
                    if not held then order[#order + 1] = owner.guid end
                    if not held or VERDICT_RANK[v] > VERDICT_RANK[held.v] then
                        best[owner.guid] = { v = v, o = owner }
                    end
                end
            end
        end
        local groups = { known = {}, meets = {}, low = {}, unknown = {}, unscanned = {} }
        for _, guid in ipairs(order) do
            local b = best[guid]
            table.insert(groups[b.v], b.o)
        end
        if #order == 0 and hidden == 0 then
            -- Only when nobody at all has it: a hidden alt may.
            local names = {}
            for _, line in ipairs(r.skill or {}) do if BY_LINE[line] then names[#names + 1] = BY_LINE[line].label end end
            out[#out + 1] = { label = "|cff888888AltStable|r", text = "|cff888888No alt has " ..
                (#names > 0 and table.concat(names, " or ") or "this profession") .. "|r" }
        end
        if WishTooltipOn() then
            local wanted = {}
            for _, guid in ipairs(order) do
                if Wants(guid, id) then wanted[#wanted + 1] = best[guid].o end
            end
            if #wanted > 0 then out[#out + 1] = Group("Wanted by", wanted) end
        end
        if #groups.known > 0 then out[#out + 1] = Group("Known by", groups.known) end
        if #groups.meets > 0 then
            out[#out + 1] = Group("Meets skill", groups.meets, function(o) return tostring(o.rank) end)
        end
        if #groups.low > 0 then
            out[#out + 1] = Group("Skill too low", groups.low, function(o)
                return o.rank .. ", needs " .. need end)
        end
        if #groups.unknown > 0 then out[#out + 1] = Group("Skill or requirement unknown", groups.unknown) end
        if #groups.unscanned > 0 then out[#out + 1] = Group("Not scanned", groups.unscanned) end
    end

    if not CraftersTooltipOn() then return out end
    local crafters, seen = {}, {}
    for _, id in ipairs(byOutput[itemID] or {}) do
        local r = Recipe(id)
        for _, line in ipairs(r.skill or {}) do
            if BY_LINE[line] then
                for _, o in ipairs(OwnersOf(line).list) do
                    if Verdict(o, id) == "known" and not seen[o.guid] then
                        seen[o.guid] = true
                        crafters[#crafters + 1] = o
                    end
                end
            end
        end
    end
    if #crafters > 0 then out[#out + 1] = Group("Can craft", crafters) end
    return out
end

-- For tests, through the plugin's _at: BootstrapPlugin, which builds _test,
-- is at Lua 5.1's 60 upvalues.
AT.TooltipGroups = TooltipGroups

-- The same as { { label, text }, ... }, side by side as before #542: what the
-- tests read.
local function TooltipLines(itemID)
    local out = {}
    for _, g in ipairs(TooltipGroups(itemID)) do
        out[#out + 1] = { g.label, g.text or AltStable.RecipeSideText(g.names) }
    end
    return out
end

------------------------------------------------------------
-- The Cooldowns view (#545): every cooldown, and where each character stands
--
-- The core's view (Cooldowns.lua, SheetUI) asks these while this plugin is
-- loaded, and falls back to the recorded cooldowns alone when it isn't.
------------------------------------------------------------

-- Every cooldown: RecipeData's `cd` labels, grouped by label and line, plus the
-- item cooldowns. { key, prof, line, label, learn (the lowest of its recipes),
-- spells (by learn, then ID), item }, by profession, then label. Built once,
-- kept on AT (BootstrapPlugin is at Lua 5.1's 60 upvalues: no new local for it).
local function CooldownCatalogue()
    -- A newer library copy drops the kept one first (Codex on #721).
    local lib = RecipeLib()
    if lib then Fresh(lib) end
    if AT.cdCatalogue then return AT.cdCatalogue end
    local byKey, list = {}, {}
    local function Add(line, label, learn, spell, item)
        local p = BY_LINE[line]
        if not p then return end
        local key = "cd_" .. p.label .. "@" .. label
        local e = byKey[key]
        if not e then
            e = { key = key, prof = p.label, line = line, label = label, spells = {}, item = item }
            byKey[key] = e
            list[#list + 1] = e
        end
        if spell then e.spells[#e.spells + 1] = spell end
        if learn and (not e.learn or learn < e.learn) then e.learn = learn end
    end
    BuildIndexes()
    for _, id in ipairs(RD.cdSpells or {}) do
        local r = Recipe(id)
        if r and r.cd then
            for _, line in ipairs(r.skill or {}) do Add(line, r.cd, r.learn, id) end
        end
    end
    for _, ic in ipairs(ITEM_COOLDOWNS) do Add(ic.line, ic.label, ic.learn, nil, ic.item) end
    for _, e in ipairs(list) do
        table.sort(e.spells, function(a, b)
            local la, lb = (Recipe(a) or {}).learn or 9999, (Recipe(b) or {}).learn or 9999
            if la ~= lb then return la < lb end
            return a < b
        end)
    end
    table.sort(list, function(a, b)
        if a.prof ~= b.prof then return a.prof < b.prof end
        return a.label < b.label
    end)
    -- Its icon: the item it is used from, or what its lowest recipe makes
    -- (Arcanite Bar for the transmutes, Gold Bar, Mooncloth).
    for _, e in ipairs(list) do
        local first = e.spells[1] and Recipe(e.spells[1])
        e.iconItem = e.item or (first and first.makes)
    end
    AT.cdCatalogue = list
    return list
end

-- Where a character stands on one cooldown, and its skill:
--   "known"      a recipe of it is in the snapshot (a partial one too)
--   "unscanned"  owns the line, no complete scan to say more
--   "learnable"  complete scan, none known, skill high enough
--   "low"        skill under the lowest recipe's
--   "usable"     an item's: skill high enough (whether it is carried, nobody knows)
--   nil          doesn't have the profession
-- The Recipe Book's evidence order (Verdict), by OwnerOf's ownership rule.
local function CooldownStanding(char, entry)
    local guid = type(char) == "table" and char.guid
    local o = guid and entry and OwnerOf(guid, char, entry.line)
    if not o then return nil end
    if entry.item then
        return (o.rank >= (entry.learn or 0)) and "usable" or "low", o.rank
    end
    for _, id in ipairs(entry.spells) do
        if o.known[id] then return "known", o.rank end
    end
    if o.state ~= "full" then return "unscanned", o.rank end
    if entry.learn and o.rank >= entry.learn then return "learnable", o.rank end
    return "low", o.rank
end

-- Where a recipe is learned. A recipe item with no source code on Wowhead
-- (Legionite) is still a recipe item.
local function CooldownSourceText(r)
    if r and not r.src and r.items then return "Recipe item" end
    return SourceText(r)
end

-- The tooltip's recipe lines for one character, { left, right }: the recipes
-- of the cooldown it knows, then those its skill meets with where each is
-- learned; with none of either, the lowest one, what it needs and where.
local function CooldownRecipeLines(char, entry)
    local guid = type(char) == "table" and char.guid
    local o = guid and entry and not entry.item and OwnerOf(guid, char, entry.line)
    if not o then return {} end
    local known, meets, lowest = {}, {}, nil
    for _, id in ipairs(entry.spells) do
        local v = Verdict(o, id)
        local name = RecipeName(id) or ("Recipe " .. id)
        if v == "known" then known[#known + 1] = { name, "|cff1eff00Known|r" }
        elseif v == "meets" then meets[#meets + 1] = { name, CooldownSourceText(Recipe(id)) }
        elseif not lowest then lowest = id end
    end
    for _, l in ipairs(meets) do known[#known + 1] = l end
    if #known == 0 and lowest then
        -- {} for a recipe a newer library dropped, under an entry made before.
        local r = Recipe(lowest) or {}
        known[1] = { RecipeName(lowest) or ("Recipe " .. lowest),
                     (r.learn and ("needs " .. r.learn .. ", ") or "") .. CooldownSourceText(r) }
    end
    return known
end

-- The item search's crafters (#503): set only while this plugin is loaded, so
-- absent means "not known", never "nobody".
AltStable.ItemCrafters = ItemCrafters
AltStable.CooldownCatalogue = CooldownCatalogue
AltStable.CooldownStanding = CooldownStanding
AltStable.CooldownRecipeLines = CooldownRecipeLines

local function TooltipsOn()
    return not (AltStableConfig and AltStableConfig.professionsTooltips == false)
end

-- Installed at bootstrap, so it works before the tab is ever opened. A post-call
-- re-fires on every render of the tooltip (an async item load re-renders it
-- from scratch), so lines are added once per render, never twice.
-- OnTooltipSetItem throws on Forever; TooltipDataProcessor is the replacement
-- (Warband, #10).
local ttHooked = false
local function EnsureTooltipHook()
    if ttHooked or not AltStable.HookItemTooltip then return end
    ttHooked = AltStable.HookItemTooltip(function(tt, id)
        if not TooltipsOn() then return end
        local groups = TooltipGroups(id)
        if #groups == 0 then return end
        -- One per line or side by side, as Options says (#542).
        AltStable.AppendRecipeGroups(tt, groups)
        if tt.Show then tt:Show() end
    end)
end

------------------------------------------------------------
-- The panel
------------------------------------------------------------

local panel, emptyFS, statusFS, searchBox, chars
local PAD, ROW_H, ICON, STAR = 10, 20, 16, 14
local PICK = 26
local TOP_PICK = 8
local TOP_FILTER = TOP_PICK + PICK + 8
-- The three panes (#723) start under the tab row: the characters, the table
-- (its headings, then its rows) and the open recipe's details.
local TOP_HEAD = TOP_FILTER + 26
local HEAD_H = 16
local TOP_ROWS = TOP_HEAD + HEAD_H
-- The layout's measures (#723, agreed with Codex), in one table: the file is
-- near Lua 5.1's 200 locals. The table's columns at their least: the star and
-- icon (LEAD, 38), Recipe 150, Skill 34, Source 84, Known by 50, and the gaps:
-- 6, 12 after Skill (it read as one heading with Source), 6: 380. WIDE_W (set
-- beside PANE_W) is the least panel width that holds the characters pane,
-- that table, the list's scroll bar (BAR_ROOM) and an open recipe side by side.
-- EDGE: the side panes' border, Pearl silver; gold is for what is selected.
-- DIM2: secondary text, lighter than the game's disabled grey (GPT on #724).
local LAY = { CHARS_W = 220, CHAR_H = 34, CHARS_HEAD = 24, GAP = 8, SCROLL_W = 12, BAR_ROOM = 18,
              LEAD = STAR + 2 + ICON + 6, SKILL_W = 34, KNOWN_W = 50, COL_GAP = 6, SKILL_GAP = 12,
              EDGE = { 0.78, 0.80, 0.85, 0.28 }, DIM2 = { 0.74, 0.74, 0.74 },
              ALL_ATLAS = "socialqueuing-icon-group", SORT_ATLAS = "auctionhouse-ui-sortarrow",
              RECIPE_MIN = 150, SOURCE_MAX = 200, TABLE_MIN = 380, FILTERS_W = 84, SEL_W = 170,
              ALL_ICON = "Interface\\AddOns\\AltStable\\Media\\Icons\\roster.tga",
              ARROW = " |TInterface\\Buttons\\Arrow-Down-Up:12:12:0:-3|t",
              CHECK_ON  = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:255:255:255|t ",
              CHECK_OFF = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:60:60:60|t " }
AT.LAY = LAY
-- The header (#728): the profession strip, framed, with a divider before the
-- secondary professions. Its spacing (AT.StripGeometry): 7 inside, 4 between,
-- 8 for the divider, 378 in all (GPT: room to breathe); compact, 3, 2 and 4,
-- 344, where the search box would be left under 60 (a panel clamped to a
-- small screen; Codex on #729). STRIP_VPAD above and below. The name and the
-- count: NAME_GAP between them (a dot), the name gone under NAME_MIN.
LAY.STRIP_VPAD, LAY.NAME_GAP, LAY.NAME_MIN, LAY.SEARCH_MIN, LAY.IDLE = 6, 14, 60, 60, 0.82

function AT.StripGeometry(compact)
    local pad, gap, div = 7, 4, 8
    if compact then pad, gap, div = 3, 2, 4 end
    return { pad = pad, gap = gap, div = div,
             width = 2 * pad + #PROFESSIONS * PICK + (#PROFESSIONS - 1) * gap + div }
end

local function C(key, fallback) return (AltStable.C and AltStable.C[key]) or fallback end

-- The shared class colours (Theme.lua), with a neutral fallback.
local function ClassRGB(class)
    if AltStable.GetClassRGB then return AltStable.GetClassRGB(class) end
    return 0.9, 0.9, 0.9
end

-- The Known by cell (#723): how many of the profession's shown characters
-- know it, of how many, "2/8" - the details pane counts the same row.owners.
-- Green when all of them do; "-" when nobody shown has the profession (never
-- green); a "?" after it while one whose scan is incomplete may know it too
-- (Verdict's "unscanned" for this recipe, Codex on #723). The row's tooltip
-- names them.
local function KnownByText(row)
    local owners = row.owners or {}
    local n, k = #owners, #(row.knownBy or {})
    if n == 0 then return "|cff888888-|r" end
    local maybe = false
    for _, o in ipairs(owners) do
        if Verdict(o, row.id) == "unscanned" then maybe = true; break end
    end
    local color = (k == n) and "|cff40ff40" or (k == 0 and "|cff888888" or "|cffffffff")
    return color .. k .. "/" .. n .. "|r" .. (maybe and " |cff888888?|r" or "")
end
AT.KnownByText = KnownByText   -- on AT, not _test: see OnSpellText

local function Countdown(left)
    if left <= 0 then return "ready" end
    local d, h, m = math.floor(left / 86400), math.floor(left % 86400 / 3600), math.floor(left % 3600 / 60)
    if d > 0 then return d .. "d " .. h .. "h" end
    if h > 0 then return h .. "h " .. m .. "m" end
    return m .. "m"
end

local function RowOnEnter(self)
    local row = self.row
    if not row then return end
    -- By the recipe's name and skill, level with them. ANCHOR_RIGHT is the row's
    -- end, the far side of a wide window (#702). What it covers, the source and
    -- who knows it, is in it.
    GameTooltip:SetOwner(self, "ANCHOR_NONE")
    GameTooltip:ClearAllPoints()
    GameTooltip:SetPoint("TOPLEFT", self.skill, "TOPRIGHT", 8, 2)
    local ok = pcall(function() GameTooltip:SetHyperlink("spell:" .. row.id) end)
    if not ok or GameTooltip:NumLines() == 0 then
        GameTooltip:ClearLines()
        GameTooltip:AddLine(row.name or ("Recipe " .. row.id), 1, 1, 1)
    end
    local r = row.recipe
    -- The station and tools (#642), unless the game's lines above name them.
    local station, tools = Needs(r)
    if station and TooltipNames({ station }) then station = nil end
    if #tools > 0 and TooltipNames(tools) then tools = {} end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Requires", r and r.learn and tostring(r.learn) or "unknown", 1, 0.82, 0, 1, 1, 1)
    if station then GameTooltip:AddDoubleLine("Station", station, 1, 0.82, 0, 1, 1, 1) end
    if #tools > 0 then GameTooltip:AddDoubleLine("Tools", table.concat(tools, ", "), 1, 0.82, 0, 1, 1, 1) end
    GameTooltip:AddDoubleLine("Source", SourceText(r), 1, 0.82, 0, 1, 1, 1)
    if #(row.wantedBy or {}) > 0 then
        GameTooltip:AddDoubleLine("Wanted by", NameList(row.wantedBy), 1, 0.82, 0, 1, 1, 1)
    end
    if #row.knownBy > 0 then
        GameTooltip:AddLine("Known by", 1, 0.82, 0)
        for _, o in ipairs(row.knownBy) do
            local cr, cg, cb = ClassRGB(o.class)
            GameTooltip:AddDoubleLine(o.name, o.rank .. (o.max > 0 and ("/" .. o.max) or ""), cr, cg, cb, 1, 1, 1)
        end
    else
        GameTooltip:AddLine(row.nobody, 0.6, 0.6, 0.6)
        local left = LeftOutNote(row.leftOut)
        if left then GameTooltip:AddLine(left, 0.6, 0.6, 0.6, true) end
    end
    local meets = {}
    for _, o in ipairs(row.owners) do if MeetsSkill(o, row.id) then meets[#meets + 1] = o end end
    if #meets > 0 then
        GameTooltip:AddLine("Meets the skill requirement", 0.25, 1, 0.25)
        for _, o in ipairs(meets) do
            local cr, cg, cb = ClassRGB(o.class)
            GameTooltip:AddDoubleLine(o.name, o.rank .. "/" .. o.max, cr, cg, cb, 1, 1, 1)
        end
        GameTooltip:AddLine("Specialisation, reputation and quest requirements are not checked.", 0.6, 0.6, 0.6, true)
    end
    local unknown = {}
    for _, o in ipairs(row.owners) do if Verdict(o, row.id) == "unscanned" then unknown[#unknown + 1] = o.name end end
    if #unknown > 0 then
        GameTooltip:AddLine("Not scanned yet: " .. table.concat(unknown, ", "), 0.6, 0.6, 0.6, true)
    end
    local reagents = ReagentLines(row.id, row.knownBy)
    if #reagents > 0 then GameTooltip:AddLine(" ") end
    for _, l in ipairs(reagents) do
        if l[2] then GameTooltip:AddDoubleLine(l[1], l[2], l[3], l[4], l[5], l[6], l[7], l[8])
        else GameTooltip:AddLine(l[1], l[3], l[4], l[5], true) end
    end
    self.tipID, self.tipLine = row.id, row.line
    GameTooltip:Show()
end

local function RowOnLeave() GameTooltip:Hide() end

-- A row's star (#271): what it shows, and whether a click stars or unstars.
--   "on"   wanted - by the alt in focus, or (no focus) by anyone
--   "off"  the alt in focus could star it: our own, and it does not know it
--   nil    nothing to show
-- Without an alt in focus, nobody is the one wanting it: nothing to click.
-- Whom a row's star is for: the alt in focus, or with no card selected, the
-- character being played where it has the row's profession (#365). Nil when a
-- card is selected whose alt lacks this profession (a search spans them all).
local function StarTarget(row)
    if row.focus then return row.focus end
    if row.selected then return nil end
    local me = UnitGUID and UnitGUID("player")
    for _, o in ipairs(row.owners or {}) do
        if o.guid == me then return o end
    end
end

local function StarState(row)
    local t = StarTarget(row)
    if t then
        local can = CanWish(t.guid) and not t.known[row.id]
        if Wants(t.guid, row.id) then return "on", can end
        if can then return "off", true end
    end
    -- A selected card speaks for its alt alone. Only with none does a star
    -- the played character can't use still show that someone wants it.
    if row.selected then return nil, false end
    return #(row.wantedBy or {}) > 0 and "on" or nil, false
end

-- SetWish refuses what may not be starred: another account's alt, a known recipe.
local function StarOnClick(self)
    local row = self:GetParent().row
    local t = row and StarTarget(row)
    if not t then return end
    if SetWish(t.guid, row.id, not Wants(t.guid, row.id)) then AT.Refresh() end
end

local function StarOnEnter(self)
    local row = self:GetParent().row
    if not row then return end
    local state, can = StarState(row)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Wishlist", 1, 1, 1)
    if #(row.wantedBy or {}) > 0 then
        GameTooltip:AddDoubleLine("Wanted by", NameList(row.wantedBy), 1, 0.82, 0, 1, 1, 1)
    end
    local f = StarTarget(row)
    if not f then
        GameTooltip:AddLine("Pick a character to star recipes for it.", 0.7, 0.7, 0.7, true)
    elseif can then
        GameTooltip:AddLine((state == "on" and "Click: no longer wanted by " or "Click: wanted by ") .. ColorName(f),
            0.7, 0.7, 0.7, true)
    elseif f.known[row.id] then
        GameTooltip:AddLine(ColorName(f) .. " knows it.", 0.7, 0.7, 0.7, true)
    else
        GameTooltip:AddLine(ColorName(f) .. " is played on another account: star it there.", 0.7, 0.7, 0.7, true)
    end
    GameTooltip:Show()
end

------------------------------------------------------------
-- The detail pane (#269): a recipe's whole story beside the list, open while
-- a row is selected (a click on it; again, or the pane's close, shuts it).
-- The table keeps its four columns beside it: it narrows (#723).
------------------------------------------------------------

local PANE_W, PANE_LABEL_W, PANE_HEAD = 330, 84, 8 + 28 + 10
LAY.WIDE_W = 2 * PAD + LAY.CHARS_W + LAY.GAP + LAY.TABLE_MIN + LAY.BAR_ROOM + PANE_W
local QUALITY_HEX = { [0] = "9d9d9d", [1] = "ffffff", [2] = "1eff00", [3] = "0070dd", [4] = "a335ee",
                      [5] = "ff8000", [6] = "e6cc80", [7] = "00ccff" }

local function Hex(r, g, b)
    return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5),
                         math.floor(b * 255 + 0.5))
end

-- What the client holds about an item, or nil until it has it. A cache miss
-- returns nothing at all (forever-api-notes, "Items"), so the load is asked for
-- once and GET_ITEM_INFO_RECEIVED redraws.
local itemInfoAsked = {}
local function ItemInfo(item)
    item = tonumber(item)
    if not item then return nil end
    local ok, name, link, quality, _, minLevel, _, _, _, _, icon = pcall(AltStable.API.GetItemInfo, item)
    if ok and name then
        return { name = name, link = link, quality = quality, minLevel = tonumber(minLevel) or 0, icon = icon }
    end
    if not itemInfoAsked[item] and C_Item and C_Item.RequestLoadItemDataByID then
        itemInfoAsked[item] = true
        pcall(C_Item.RequestLoadItemDataByID, item)
    end
end

local function QualityName(info, fallback)
    local hex = info and QUALITY_HEX[info.quality]
    local name = info and info.name or fallback
    return hex and ("|cff" .. hex .. name .. "|r") or name
end

local function Names(list, fmt)
    local parts = {}
    for _, o in ipairs(list) do parts[#parts + 1] = ColorName(o) .. (fmt and fmt(o) or "") end
    return table.concat(parts, ", ")
end

-- A class's round icon, or a question mark (the characters pane, the details).
local function SetClassIcon(tex, class)
    local coords = rawget(_G, "CLASS_ICON_TCOORDS")
    local t = type(coords) == "table" and coords[class]
    if t then
        tex:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
        tex:SetTexCoord(t[1], t[2], t[3], t[4])
    else
        tex:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        tex:SetTexCoord(0, 1, 0, 1)
    end
end

-- The pane's character groups (#723), in the Verdict's order. Only the last
-- three fold, and they start folded past LAY.FOLD names. In LAY: the file is
-- near Lua 5.1's 200 locals.
LAY.GROUPS = {
    { key = "known", title = "Known by" },
    { key = "meets", title = "Can learn" },
    { key = "low", title = "Skill too low", fold = true },
    { key = "unknown", title = "Skill or requirement unknown", fold = true },
    { key = "unscanned", title = "Not scanned", fold = true },
}
LAY.FOLD = 6
-- What a difficulty colour means for the selected alt (the pane's "Your skill").
LAY.GAINS = { orange = "always a skill-up", yellow = "usually a skill-up", green = "rarely a skill-up",
              grey = "no skill-ups", ["too low"] = "too low to learn" }
AT.paneOpen = {}   -- [group key] = true/false once clicked, for the session

-- One crafter's standing for the recipe (#723): "has all" when it holds every
-- reagent, "needs mail" when its other alts can send the rest, "short" when
-- they can't - "short?" in grey while some alt's bags aren't recorded, which
-- may be all it lacks. The tooltip says who can mail what (#386).
local function CrafterStatus(c)
    if #c.short == 0 then return "|cff40ff40has all|r", nil end
    local tip = {}
    local unread = false
    for _, s in ipairs(c.short) do
        local who = {}
        if s.from then who[#who + 1] = ColorName(s.from) .. " has " .. s.from.n end
        if s.away then who[#who + 1] = ColorName(s.away) .. " has " .. s.away.n .. ", other " .. s.wall end
        if (s.unseen or 0) > 0 then unread = true end
        local why
        if #who > 0 then why = " (" .. table.concat(who, "; ") .. ")"
        elseif (s.unseen or 0) > 0 then why = s.have > 0 and " (none recorded elsewhere)" or " (none recorded)"
        else why = s.have > 0 and " (nobody else has it)" or " (nobody has it)" end
        tip[#tip + 1] = "Needs " .. (s.need - s.have) .. " " .. ItemName(s.item) .. why
    end
    if c.ready then return "|cffffb000needs mail|r", tip end
    if unread then return "|cff999999short?|r", tip end
    return "|cffff4040short|r", tip
end

-- Materials (#723): have / need for each reagent, coloured enough / some /
-- none. With an alt selected, its own bags and bank; with All characters, the
-- alts' combined stock. A shortfall while some alt's bags aren't recorded is
-- grey, not red: it may not be one (GPT on #724). The four outcomes stay:
-- no reagent data (no section), no Warband, a count not read, counted.
local function MaterialLines(row, lines, plan, why)
    local list, fromWindow = Reagents(row.id)
    if not list then return end
    -- "Materials · All characters", or the selected alt's name: whose stock
    -- the counts are (GPT on #727). The alt selected, not this line's owner: a
    -- search reaches professions it lacks, and it is still the one asked
    -- about there (Codex on #727, as #363 for the filters).
    local f = row.focus
    if not f and row.selected then
        local c = AltStableDB and AltStableDB[row.selected]
        if type(c) == "table" then f = { guid = row.selected, name = c.name, class = c.class } end
    end
    lines[#lines + 1] = { "Materials · " .. (f and ColorName(f) or "All characters"), nil, 1, 0.82, 0,
                          kind = "section", cols = { right = plan and "Have / Need" or "Need" } }
    if fromWindow then
        lines[#lines + 1] = { "Amounts as the profession window showed.", nil, 0.6, 0.6, 0.6 }
    end
    if not plan then
        for i = 1, #list - 1, 2 do
            lines[#lines + 1] = { ItemName(list[i]), "|cffffffff" .. list[i + 1] .. "|r", 1, 1, 1, 1, 1, 1,
                                  kind = "mat", item = list[i] }
        end
        lines[#lines + 1] = { why == "failed" and "The counts across your alts could not be read."
                              or "Turn on the Warband Bank tab to count them across your alts.", nil, 0.6, 0.6, 0.6 }
        return
    end
    local crafts, stale, unread = math.huge, false, false
    local short = {}   -- { item, missing, other, unknown } for each reagent short of one craft
    for _, g in ipairs(plan.reagents) do
        local have, unknown, other, otherUnread = 0, false, 0, false
        -- Every holder's bank age counts: the statuses and the hover cite
        -- the others' stock even with one alt selected (Codex on #727).
        for _, h in ipairs(g.holders) do stale = stale or h.bankStale end
        if f then
            for _, h in ipairs(g.holders) do
                if h.guid == f.guid then have = h.n
                elseif not Barrier(h.guid, f.guid) then other = other + h.n end
            end
            unknown = g.unseenSet[f.guid] and true or false
            -- An alt that could mail it, whose bags aren't recorded: what
            -- the others hold is then only what is recorded (Codex on #727).
            for guid in pairs(g.unseenSet) do
                if guid ~= f.guid and not Barrier(guid, f.guid) then otherUnread = true end
            end
        else
            have = g.total
            unknown = (g.unseen or 0) > 0
        end
        crafts = math.min(crafts, math.floor(have / g.need))
        if have < g.need then
            short[#short + 1] = { item = g.item, missing = g.need - have, other = other, unknown = unknown,
                                  otherUnread = otherUnread }
        end
        local color
        if have >= g.need then color = "|cff40ff40"
        elseif unknown then color = "|cff999999"; unread = true
        elseif have > 0 then color = "|cffffb000"
        else color = "|cffff4040" end
        lines[#lines + 1] = { ItemName(g.item), color .. have .. " / " .. g.need .. "|r", 1, 1, 1, 1, 1, 1,
                              kind = "mat", item = g.item, holders = g.holders }
    end
    if crafts == math.huge then crafts = 0 end
    if crafts > 0 then
        lines[#lines + 1] = { "Materials for " .. crafts .. (crafts == 1 and " craft" or " crafts"), nil, 0.25, 1, 0.25 }
    else
        -- Not one craft: what is missing, and how much the alt's other
        -- characters who can mail it hold (GPT on #727, in place of
        -- "Materials for 0 crafts"). Grey where its bags aren't recorded.
        for _, s in ipairs(short) do
            local r, g, b = 1, 0.25, 0.25
            if s.unknown then r, g, b = 0.6, 0.6, 0.6 end
            lines[#lines + 1] = { "Missing " .. s.missing .. " " .. ItemName(s.item)
                                  .. (s.unknown and " (bags not recorded)" or ""), nil, r, g, b }
            if s.other > 0 then
                if s.other >= s.missing then
                    lines[#lines + 1] = { s.other .. " on your other characters", nil, 1, 0.69, 0 }
                elseif s.otherUnread then
                    -- Short of it only as far as is recorded: grey, not "not enough".
                    lines[#lines + 1] = { s.other .. " recorded on your other characters; some aren't recorded yet",
                                          nil, 0.6, 0.6, 0.6 }
                else
                    lines[#lines + 1] = { s.other .. " on your other characters, not enough", nil, 1, 0.45, 0.25 }
                end
            end
        end
    end
    -- Enough between them, and nobody who knows it can gather it all: the
    -- rest is on another faction or ruleset (#386).
    if plan.enough and #plan.crafters > 0 and not plan.ready then
        lines[#lines + 1] = { "Enough between your alts, but no one who knows it can gather it all: "
                              .. "some is on another faction or ruleset.", nil, 1, 0.69, 0 }
    end
    if stale then lines[#lines + 1] = { "Some bank counts are over a week old.", nil, 0.6, 0.6, 0.6 } end
    if unread then
        lines[#lines + 1] = { "Some of your alts' bags or bank aren't recorded yet.", nil, 0.6, 0.6, 0.6 }
    end
end

-- What the pane shows for a row: { icon, title, sub, link, lines }. A line is
-- { left, right, lr, lg, lb, rr, rg, rb } (no right = one line across), and a
-- `kind` for the others: "section" (a heading; `key` when it folds), "char"
-- (`owner`, `tip`), "mat" (`item`, `holders`). Pure, so tests read it.
local function DetailLines(row)
    local id, r, f = row.id, row.recipe, row.focus
    local info = r and r.makes and ItemInfo(r.makes)
    local prof = BY_LINE[row.line]
    -- The recipe's name over the item it makes (GPT on #727: Dust to Motes
    -- makes Mote of Magic, three of them).
    local d = { icon = info and info.icon or RecipeIcon(id), link = info and info.link,
                title = row.name or RecipeName(id) or ("Recipe " .. id), lines = {},
                -- "Cooking 10 · Trainer" (#723): the skill and source the list shows.
                sub = (prof and (prof.label .. " ") or "") .. (r and r.learn and tostring(r.learn) or "?")
                      .. " · " .. SourceText(r) }
    local lines = d.lines
    local function add(left, right) lines[#lines + 1] = { left, right, 1, 0.82, 0, 1, 1, 1 } end
    local function note(text) lines[#lines + 1] = { text, nil, 0.6, 0.6, 0.6 } end

    -- What it does, when the spell says (#642): an enchant's or a smelt's.
    local desc = SpellDescription(id)
    if desc then
        lines[#lines + 1] = { desc, nil, 1, 1, 1 }
        lines[#lines + 1] = { " " }
    end

    -- What it makes, and how many when more than one.
    if r and r.makes then
        local n = ""
        if r.yieldrange and r.yieldrange[1] then
            n = "  ×" .. r.yieldrange[1] .. "–" .. (r.yieldrange[2] or r.yieldrange[1])
        elseif (r.yield or 1) > 1 then
            n = "  ×" .. r.yield
        end
        add("Makes", QualityName(info, "item " .. r.makes) .. n)
    end

    -- The level to use what it makes, against the alt in focus.
    if info and info.minLevel > 1 then
        local c = f and AltStableDB and AltStableDB[f.guid]
        local lvl = c and tonumber(c.level)
        if lvl and lvl < info.minLevel then
            add("Use", "|cffff4040level " .. info.minLevel .. "|r  (" .. ColorName(f) .. " is " .. lvl .. ")")
        else
            add("Use", "level " .. info.minLevel)
        end
    elseif r and r.makes and not info then
        add("Use", "|cff888888loading...|r")
    end

    -- The colour thresholds, and where the focused alt is (the skill to learn
    -- it is in the head, #723).
    if r and r.colors then
        local c = r.colors
        add("Difficulty", Hex(1, 0.5, 0.25) .. c[1] .. "|r  " .. Hex(1, 1, 0) .. c[2] .. "|r  "
            .. Hex(0.25, 0.75, 0.25) .. c[3] .. "|r  " .. Hex(0.5, 0.5, 0.5) .. c[4] .. "|r")
    end
    -- The selected alt's skill against it, on one line: the alt is the one
    -- selected on the left (GPT on #727: its name wrapped beside "120, grey").
    if f then
        local cr, cg, cb, word = DifficultyColor(r, f.rank)
        local gains = word and LAY.GAINS[word]
        -- At its rank's cap (75/75) no recipe gives a point until the next
        -- rank is trained, whatever its colour (Codex on #727).
        local max = tonumber(f.max) or 0
        if word and word ~= "too low" and max > 0 and (f.rank or 0) >= max then
            cr, cg, cb = 0.68, 0.68, 0.68
            -- Not "until the next rank": 300 is the last (Codex on #727).
            gains = "no skill-ups (cap " .. max .. ")"
        end
        add("Your skill", Hex(cr, cg, cb) .. ((f.rank or 0) > 0 and f.rank or "?")
            .. (gains and (" · " .. gains) or "") .. "|r")
    end

    -- Where it is made, and with what (#642).
    local station, tools = Needs(r)
    if station then add("Station", station) end
    if #tools > 0 then add("Tools", table.concat(tools, ", ")) end

    -- The recipe items that teach it (the source is in the head).
    for _, item in ipairs(r and r.items or {}) do
        add("Recipe", QualityName(ItemInfo(item), "item " .. item))
    end
    if #(row.wantedBy or {}) > 0 then add("Wanted by", Names(row.wantedBy)) end

    -- Materials, then the characters (#723).
    local plan, why = ReagentPlan(id, row.knownBy or {})
    MaterialLines(row, lines, plan, why)
    local byGuid = {}
    for _, c in ipairs(plan and plan.crafters or {}) do byGuid[c.owner.guid] = c end

    local groups = { known = {}, meets = {}, low = {}, unknown = {}, unscanned = {} }
    for _, o in ipairs(row.owners or {}) do table.insert(groups[Verdict(o, id)], o) end
    for _, g in ipairs(LAY.GROUPS) do
        local members = groups[g.key]
        if #members > 0 then
            local folded = false
            if g.fold then
                local open = AT.paneOpen[g.key]
                if open == nil then folded = #members > LAY.FOLD else folded = not open end
            end
            -- Skill and Materials in columns of their own, headed (GPT on #727:
            -- the skill moved with the status's length).
            local withStatus = g.key == "known" and plan ~= nil
            lines[#lines + 1] = { g.title .. " (" .. #members .. ")", nil, 1, 0.82, 0, kind = "section",
                                  key = g.fold and g.key or nil, folded = folded,
                                  cols = not folded and { rank = "Skill", status = withStatus and "Materials" or nil } or nil }
            if not folded then
                for _, o in ipairs(members) do
                    local rank = (o.rank or 0) > 0 and tostring(o.rank) or "?"
                    local status, tip
                    local c = byGuid[o.guid]
                    if g.key == "known" and c then status, tip = CrafterStatus(c) end
                    lines[#lines + 1] = { ColorName(o), rank, 1, 1, 1, 0.74, 0.74, 0.74, kind = "char", owner = o,
                                          tip = tip, status = status }
                end
            end
            if g.key == "meets" then note("Specialisation, reputation and quest requirements are not checked.") end
        end
    end
    if #groups.known == 0 and row.nobody then
        note(row.nobody)
        local left = LeftOutNote(row.leftOut)
        if left then note(left) end
    end
    return d
end

local pane
local function PaneOnLeave() GameTooltip:Hide() end

local function BuildPane()
    pane = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    pane:SetWidth(PANE_W)
    -- At the panel's edge: the list's scroll bar is on its left, by the list (#723).
    pane:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, -TOP_HEAD)
    pane:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD, PAD)
    pane:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    pane:SetBackdropColor(1, 1, 1, 0.04)
    pane:SetBackdropBorderColor(unpack(LAY.EDGE))
    if pane.SetClipsChildren then pane:SetClipsChildren(true) end

    -- Icon and name: hover for the item, shift-click to link it.
    pane.head = CreateFrame("Button", nil, pane)
    pane.head:SetPoint("TOPLEFT", pane, "TOPLEFT", 8, -8)
    pane.head:SetPoint("RIGHT", pane, "RIGHT", -48, 0)
    pane.head:SetHeight(28)
    pane.icon = pane.head:CreateTexture(nil, "ARTWORK")
    pane.icon:SetSize(28, 28)
    pane.icon:SetPoint("LEFT", pane.head, "LEFT", 0, 0)
    pane.title = pane.head:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    pane.title:SetPoint("TOPLEFT", pane.icon, "TOPRIGHT", 6, 0)
    pane.title:SetPoint("RIGHT", pane.head, "RIGHT", 0, 0)
    pane.title:SetJustifyH("LEFT")
    pane.title:SetWordWrap(false)
    -- "Cooking 10 · Trainer" under the name (#723).
    pane.sub = pane.head:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pane.sub:SetPoint("BOTTOMLEFT", pane.icon, "BOTTOMRIGHT", 6, 0)
    pane.sub:SetPoint("RIGHT", pane.head, "RIGHT", 0, 0)
    pane.sub:SetJustifyH("LEFT")
    pane.sub:SetWordWrap(false)
    pane.sub:SetTextColor(unpack(LAY.DIM2))
    -- The made item's hover and clicks are every item's (ItemActions.lua,
    -- #584): Shift links it, Ctrl the dressing room, the right button the menu.
    pane.head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    pane.head:SetScript("OnClick", function(self, button)
        if pane.link then AltStable.Items.Click(self, button, { link = pane.link }) end
    end)
    pane.head:SetScript("OnEnter", function(self)
        if not pane.link then return end
        AltStable.Items.ShowTooltip(self, { link = pane.link }, "ANCHOR_LEFT")
    end)
    pane.head:SetScript("OnLeave", PaneOnLeave)

    -- The wishlist star (#271): the same as the row's, reading pane.row.
    pane.star = CreateFrame("Button", nil, pane)
    pane.star:SetSize(STAR + 2, STAR + 2)
    pane.star:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -28, -14)
    pane.star.tex = pane.star:CreateTexture(nil, "ARTWORK")
    pane.star.tex:SetAllPoints()
    pane.star:SetScript("OnClick", StarOnClick)
    pane.star:SetScript("OnEnter", StarOnEnter)
    pane.star:SetScript("OnLeave", PaneOnLeave)

    pane.close = CreateFrame("Button", nil, pane)
    pane.close:SetSize(16, 16)
    pane.close:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -6, -14)
    pane.close.text = pane.close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    pane.close.text:SetAllPoints()
    pane.close.text:SetText("x")
    pane.close:SetScript("OnClick", function() AT.CloseRecipe() end)

    -- The body under the header scrolls on its own (the wheel over the pane):
    -- at the tab's 400 px floor it has about 200 px, and a recipe's lines,
    -- names in full and reagents run well past that (Codex review of #367).
    -- A slim bar on its right says where it is, when there is more to see.
    pane.body = CreateFrame("Frame", nil, pane)
    pane.body:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, -PANE_HEAD)
    pane.body:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", 0, 4)
    if pane.body.SetClipsChildren then pane.body:SetClipsChildren(true) end
    pane.thumb = pane.body:CreateTexture(nil, "OVERLAY")
    pane.thumb:SetWidth(3)
    pane.thumb:SetColorTexture(1, 1, 1, 0.28)
    pane.thumb:Hide()
    pane.lines = {}
    pane:Hide()
end

-- One body row of the pane (#723): a button, so a character says who can mail
-- what, a material shows the item, and a folding heading folds.
local function PaneLineOnEnter(self)
    local l = self.line
    if not l then return end
    if l.kind == "mat" and l.item then
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        local ok = pcall(GameTooltip.SetItemByID, GameTooltip, l.item)
        if not ok or (GameTooltip:NumLines() or 0) == 0 then GameTooltip:AddLine(ItemName(l.item), 1, 1, 1) end
        for i, h in ipairs(l.holders or {}) do
            if i > 8 then GameTooltip:AddLine("+" .. (#l.holders - 8) .. " more", 0.6, 0.6, 0.6); break end
            GameTooltip:AddDoubleLine(ColorName(h), tostring(h.n), 1, 1, 1, 1, 1, 1)
        end
        GameTooltip:Show()
    elseif l.kind == "char" and l.tip then
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(l[1], 1, 1, 1)
        for _, t in ipairs(l.tip) do GameTooltip:AddLine(t, 0.9, 0.9, 0.9, true) end
        GameTooltip:Show()
    elseif l.kind == "section" and l.key then
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(l.folded and "Click to show them." or "Click to fold.", 1, 1, 1)
        GameTooltip:Show()
    end
end

-- A folding heading's click: open what was folded, fold what was open. For
-- the session, whichever recipe is open.
function AT.ToggleGroup(line)
    if not (line and line.key) then return end
    AT.paneOpen[line.key] = line.folded and true or false
    AT.Refresh()
end

-- Whether a pane line has a tooltip (and so takes the mouse).
function AT.PaneLineHovers(l)
    return l.kind == "mat" or (l.kind == "char" and l.tip ~= nil) or (l.kind == "section" and l.key ~= nil)
end

local function PaneLine(i)
    local p = pane.lines[i]
    if p then return p end
    p = CreateFrame("Button", nil, pane.body)
    p.icon = p:CreateTexture(nil, "ARTWORK")
    p.icon:SetSize(14, 14)
    p.l = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    p.r = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.l:SetJustifyH("LEFT"); p.r:SetJustifyH("LEFT")
    p.l:SetWordWrap(true); p.r:SetWordWrap(true)
    p.s = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.s:SetJustifyH("LEFT")
    p.c1 = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    p.c1:SetJustifyH("RIGHT")
    p.c2 = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    -- A thin silver line above a heading (GPT on #727, Pearl's EDGE).
    p.sep = p:CreateTexture(nil, "ARTWORK")
    p.sep:SetHeight(1)
    p.sep:SetColorTexture(unpack(LAY.EDGE))
    p:SetScript("OnEnter", PaneLineOnEnter)
    p:SetScript("OnLeave", PaneOnLeave)
    p:SetScript("OnClick", function(self)
        if self.line and self.line.kind == "section" then AT.ToggleGroup(self.line) end
    end)
    pane.lines[i] = p
    return p
end

-- The same star a row draws, on a texture.
local function DrawStar(tex, row)
    local star, can = StarState(row)
    if star then
        tex:SetAtlas(star == "on" and "auctionhouse-icon-favorite" or "auctionhouse-icon-favorite-off")
        -- An empty star at 0.65: at 0.45 it was nearly invisible on the
        -- banded rows (GPT on #724).
        tex:SetAlpha((star == "on" and can) and 1 or (star == "on" and 0.7 or 0.65))
        tex:Show()
    else
        tex:Hide()
    end
end

local function LayoutPane(row)
    pane.row = row
    local d = DetailLines(row)
    pane.icon:SetTexture(d.icon)
    pane.title:SetText(d.title)
    pane.sub:SetText(d.sub or "")
    pane.link = d.link
    pane.shown = d.lines
    DrawStar(pane.star.tex, row)
    AltStable.RefreshHover(pane.star, StarOnEnter, row)
    -- Text and widths first, to measure the wrapped heights; then the rows
    -- from the scroll offset, whole rows only (#723): the offset counts rows,
    -- and a row that would not fit is left for the next notch.
    local inner, heights, gaps = PANE_W - 20, {}, {}
    -- The columns of a character or material row, from the right: Materials
    -- (the status) or Have / Need, then Skill (#727).
    local CHAR_X, STATUS_W, RANK_W, GAP = 28, 74, 34, 8
    local rankRight = -(STATUS_W + GAP)
    for i, l in ipairs(d.lines) do
        local p = PaneLine(i)
        p.line = l
        p.l:SetText(l[1] or "")
        p.l:SetTextColor(l[3] or 1, l[4] or 0.82, l[5] or 0)
        p.l:ClearAllPoints(); p.r:ClearAllPoints(); p.icon:ClearAllPoints()
        local row = l.kind == "char" or l.kind == "mat"
        p.icon:SetShown(row)
        p.s:ClearAllPoints(); p.c1:ClearAllPoints(); p.c2:ClearAllPoints()
        p.s:Hide(); p.c1:Hide(); p.c2:Hide(); p.sep:Hide()
        if l.kind == "char" then
            SetClassIcon(p.icon, l.owner and l.owner.class)
        elseif l.kind == "mat" then
            local info = ItemInfo(l.item)
            p.icon:SetTexCoord(0, 1, 0, 1)
            p.icon:SetTexture(info and info.icon or 134400)
        end
        local h
        if row then
            p.icon:SetPoint("LEFT", p, "LEFT", 10, 0)
            p.l:SetPoint("LEFT", p, "LEFT", CHAR_X, 0)
            p.r:SetJustifyH("RIGHT")
            p.r:SetText(l[2] or "")
            if l.kind == "char" then
                -- Name | Skill | Materials: the skill in one place whatever follows.
                p.l:SetWidth(inner - CHAR_X - STATUS_W - GAP - RANK_W - GAP)
                p.r:SetPoint("RIGHT", p, "RIGHT", rankRight, 0)
                p.r:SetWidth(RANK_W)
                p.s:SetPoint("LEFT", p, "RIGHT", -STATUS_W, 0)
                p.s:SetWidth(STATUS_W)
                p.s:SetText(l.status or "")
                p.s:SetShown(l.status ~= nil)
            else
                p.l:SetWidth(inner - CHAR_X - STATUS_W - GAP)
                p.r:SetPoint("RIGHT", p, "RIGHT", 0, 0)
                p.r:SetWidth(STATUS_W)
            end
            p.r:Show()
            h = math.max(16, tonumber(p.l:GetStringHeight()) or 12)
        elseif l[2] then
            p.l:SetPoint("TOPLEFT", p, "TOPLEFT", 0, 0)
            p.l:SetWidth(PANE_LABEL_W)
            p.r:SetPoint("TOPLEFT", p, "TOPLEFT", PANE_LABEL_W + 6, 0)
            p.r:SetWidth(inner - PANE_LABEL_W - 6)
            p.r:SetJustifyH("LEFT")
            p.r:SetText(l[2])
            p.r:Show()
            h = math.max(tonumber(p.l:GetStringHeight()) or 12, tonumber(p.r:GetStringHeight()) or 12)
        else
            p.l:SetPoint("TOPLEFT", p, "TOPLEFT", 0, 0)
            p.l:SetWidth(inner)
            p.r:Hide()
            h = tonumber(p.l:GetStringHeight()) or 12
        end
        p.r:SetTextColor(l[6] or 1, l[7] or 1, l[8] or 1)
        -- A heading's column titles over the rows' columns.
        if l.kind == "section" and l.cols then
            if l.cols.rank then
                p.c1:SetPoint("TOPRIGHT", p, "TOPRIGHT", rankRight, 0)
                p.c1:SetWidth(RANK_W + 10)
                p.c1:SetText(l.cols.rank)
                p.c1:Show()
            end
            local c2 = l.cols.status or l.cols.right
            if c2 then
                p.c2:SetPoint("TOPLEFT", p, "TOPRIGHT", -STATUS_W, 0)
                p.c2:SetWidth(STATUS_W)
                p.c2:SetJustifyH(l.cols.right and "RIGHT" or "LEFT")
                p.c2:SetText(c2)
                p.c2:Show()
            end
            -- The heading's own text stops short of them.
            p.l:SetWidth(inner - STATUS_W - GAP - (l.cols.rank and (RANK_W + GAP) or 0))
        end
        -- A heading after something gets room above it, unless it is the
        -- first row drawn.
        heights[i] = h + 3
        gaps[i] = (l.kind == "section" and i > 1) and 8 or 0
        p:SetSize(inner, h)
        p:EnableMouse(AT.PaneLineHovers(l))
    end
    for i = #d.lines + 1, #pane.lines do pane.lines[i]:Hide() end

    local view = tonumber(pane.body:GetHeight()) or 0
    -- The rows drawn from `start`: one after another until the first that
    -- doesn't fit, and none after it (Codex on #727: a short row after a
    -- heading that didn't fit was drawn under the group before). Returns the
    -- last one drawn.
    local function Last(start)
        local y, last = 0, start - 1
        for i = start, #d.lines do
            local top = (i > start) and gaps[i] or 0
            if y + top + heights[i] - 3 > view then break end
            y = y + top + heights[i]
            last = i
        end
        return last
    end
    -- The last offset: the first row from which every row to the end is drawn.
    local maxOff = 0
    for start = #d.lines, 1, -1 do
        if Last(start) < #d.lines then break end
        maxOff = start - 1
    end
    if #d.lines > 0 and Last(1) == #d.lines then maxOff = 0 end
    AT.paneMax = maxOff
    AT.paneOffset = math.max(0, math.min(math.floor(AT.paneOffset or 0), maxOff))
    local off = AT.paneOffset
    local last = Last(off + 1)
    local y = 0
    for i, l in ipairs(d.lines) do
        local p = pane.lines[i]
        if i <= off or i > last then
            p:Hide()
        else
            local top = (i > off + 1) and gaps[i] or 0
            p:ClearAllPoints()
            p:SetPoint("TOPLEFT", pane.body, "TOPLEFT", 8, -(y + top))
            p:Show()
            if top > 0 then
                p.sep:ClearAllPoints()
                p.sep:SetPoint("BOTTOMLEFT", p, "TOPLEFT", 0, 4)
                p.sep:SetPoint("BOTTOMRIGHT", p, "TOPRIGHT", 0, 4)
                p.sep:Show()
            end
            y = y + top + heights[i]
        end
    end
    local shown = math.max(0, last - off)
    AT.paneShown = shown
    -- A row bound to another line under a resting mouse redraws its tooltip,
    -- and a hidden one's goes (Codex on #727: "Click to show them" stayed
    -- after the group opened).
    for i, p in ipairs(pane.lines) do
        -- Nothing to say now ("needs mail" became "has all"): its tooltip goes
        -- too (Codex on #727).
        local l = d.lines[i]
        if p:IsShown() and l and AT.PaneLineHovers(l) then AltStable.RefreshHover(p, PaneLineOnEnter, l)
        else AltStable.RefreshHover(p) end
    end
    if maxOff > 0 and view > 0 then
        local th = math.max(12, view * shown / #d.lines)
        pane.thumb:ClearAllPoints()
        pane.thumb:SetHeight(th)
        pane.thumb:SetPoint("TOPRIGHT", pane.body, "TOPRIGHT", -3, -((view - th) * off / maxOff))
        pane.thumb:Show()
    else
        pane.thumb:Hide()
    end
    pane:Show()
end

-- The wheel over the open pane scrolls its body, two whole rows a notch.
function AT.ScrollPane(delta)
    if not (pane and pane:IsShown() and pane.row) then return end
    AT.paneOffset = (AT.paneOffset or 0) - delta * 2
    LayoutPane(pane.row)
end

-- A click on a row opens it; on the open one, closes it.
function AT.ToggleRecipe(row)
    if not row then return end
    local sel = AT.selected
    if sel and sel.id == row.id and sel.line == row.line then
        AT.selected = nil
    else
        AT.selected = { id = row.id, line = row.line }
    end
    AT.paneOffset = 0   -- another recipe starts at its top
    AT.Refresh()
end

function AT.CloseRecipe()
    AT.selected = nil
    AT.Refresh()
end

local function RowOnClick(self) AT.ToggleRecipe(self.row) end

local function GetRow(i)
    local row = AT.rowsPool[i]
    if row then return row end
    row = CreateFrame("Button", nil, panel)
    row:SetHeight(ROW_H)
    -- The alternating band of the sheet's rows (Skin.lua), under the selection.
    row.stripe = row:CreateTexture(nil, "BACKGROUND", nil, -1)
    row.stripe:SetAllPoints()
    row.sel = row:CreateTexture(nil, "BACKGROUND")
    row.sel:SetAllPoints()
    row.sel:SetColorTexture(1, 0.82, 0, 0.12)
    row.sel:Hide()
    row.star = CreateFrame("Button", nil, row)
    row.star:SetSize(STAR, STAR)
    row.star:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.star.tex = row.star:CreateTexture(nil, "ARTWORK")
    row.star.tex:SetAllPoints()
    row.star:SetScript("OnClick", StarOnClick)
    row.star:SetScript("OnEnter", StarOnEnter)
    row.star:SetScript("OnLeave", RowOnLeave)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ICON, ICON)
    row.icon:SetPoint("LEFT", row, "LEFT", STAR + 2, 0)
    -- The cells' places and widths are the table's (AT.Layout, #723).
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.skill = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.skill:SetWidth(LAY.SKILL_W)
    row.skill:SetJustifyH("RIGHT")
    row.source = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.source:SetTextColor(unpack(LAY.DIM2))
    row.source:SetJustifyH("LEFT")
    row.source:SetWordWrap(false)
    row.known = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.known:SetWidth(LAY.KNOWN_W)
    row.known:SetJustifyH("LEFT")
    row:SetScript("OnEnter", RowOnEnter)
    row:SetScript("OnLeave", RowOnLeave)
    row:SetScript("OnClick", RowOnClick)
    AT.rowsPool[i] = row
    return row
end

local function VisibleRows()
    local h = panel and panel:GetHeight() or 0
    if not h or h < 100 then h = 400 end
    return math.max(1, math.floor((h - TOP_ROWS - PAD) / ROW_H))
end

-- The panel's width, or the preferred one before it has a size (a test stub).
local function PanelWidth()
    local w = panel and tonumber(panel:GetWidth()) or 0
    if w < 200 then w = AT.PREFERRED_PANEL_W or 1060 end
    return w
end

-- The stage (#723): the characters as a pane from WIDE_W, as a menu under it.
-- By the panel's width alone, so opening a recipe never moves the left side.
function AT.Wide(width)
    return (tonumber(width) or 0) >= LAY.WIDE_W
end

function AT.ApplyStage()
    AT.wide = AT.Wide(PanelWidth())
    if chars then chars:SetShown(AT.wide) end
    if AT.charSel then AT.charSel:SetShown(not AT.wide) end
end

-- The table's left edge: beside the characters pane, or the panel's.
function AT.TableLeft()
    return PAD + (AT.wide and (LAY.CHARS_W + LAY.GAP) or 0)
end

-- The columns for a table `tw` wide (#723): Skill and Known by fixed, Source
-- up to 200, Recipe the rest (150 at least), so Skill, Source and Known by
-- stay together on the right as in the mockup: Source taking the room set
-- Known by far from it, seen in game. x from the row's left.
function AT.Columns(tw)
    tw = tonumber(tw) or 0
    -- Under its least (a screen too small for the 802 floor, FitToScreen; Codex
    -- on #724): Recipe and Skill alone, as before #723 - Source and Known by
    -- step aside, and an open recipe's details say both in full.
    if tw < LAY.TABLE_MIN then
        local recipeW = math.max(0, tw - LAY.LEAD - LAY.COL_GAP - LAY.SKILL_W)
        return { compact = true, recipeW = recipeW, skillX = LAY.LEAD + recipeW + LAY.COL_GAP,
                 sourceX = 0, sourceW = 0, knownX = 0 }
    end
    local rest = math.max(0, tw - LAY.LEAD - LAY.SKILL_W - LAY.KNOWN_W - 2 * LAY.COL_GAP - LAY.SKILL_GAP)
    local recipeW = math.max(LAY.RECIPE_MIN, rest - LAY.SOURCE_MAX)
    local sourceW = math.max(0, rest - recipeW)
    local skillX = LAY.LEAD + recipeW + LAY.COL_GAP
    local sourceX = skillX + LAY.SKILL_W + LAY.SKILL_GAP
    return { recipeW = recipeW, skillX = skillX, sourceX = sourceX, sourceW = sourceW,
             knownX = sourceX + sourceW + LAY.COL_GAP }
end

------------------------------------------------------------
-- The characters pane (#723): "All characters", then each character with the
-- profession, a row each, scrolled by the wheel over it. A row: the class
-- icon, the name, and under it the skill and what it knows. A click shows
-- that character's recipes (the focus); "All characters" everyone's. Under
-- WIDE_W the same list is a menu (AT.charSel).
------------------------------------------------------------

local function CharEntries()
    local list = { { all = true } }
    for _, c in ipairs(AT.cardData or {}) do list[#list + 1] = c end
    return list
end

local function CharsVisible()
    local h = chars and tonumber(chars:GetHeight()) or 0
    if h < 100 then h = 400 end
    return math.max(1, math.floor((h - LAY.CHARS_HEAD - 4) / LAY.CHAR_H))
end

-- Clamped only while the pane shows: under the menu it keeps its place for
-- when the window widens again (Codex on #723).
local function ScrollChars(delta)
    if not AT.wide then return end
    local maxStart = math.max(0, #CharEntries() - CharsVisible())
    AT.charStart = math.max(0, math.min((AT.charStart or 0) - delta, maxStart))
end

-- A character's skill and what it knows: the rank whatever its scan, "?"
-- when none is recorded (a learned profession is 1 at least; Codex on #723).
function AT.CharLine(data)
    local o = data.owner
    local rank, max = tonumber(o.rank) or 0, tonumber(o.max) or 0
    local skill = rank > 0 and (rank .. (max > 0 and ("/" .. max) or "")) or "?"
    local what
    if o.state == "unscanned" then what = "not scanned"
    elseif o.state == "partial" then what = "partial, " .. data.known .. " known"
    else what = data.known .. " known" end
    return skill .. " · " .. what
end

function AT.CharHeading()
    local p = BY_LINE[AT.line]
    return "Your " .. (p and p.noun or "characters") .. " (" .. #(AT.cardData or {}) .. ")"
end

-- A click on a character (or "All characters", no owner): its recipes.
-- The selected one stays selected; "All characters" is the way back.
function AT.PickCharacter(data)
    AT.focus = (type(data) == "table" and data.owner) and data.owner.guid or nil
    AT.Refresh()
end

local function CharOnEnter(self)
    local data = self.data
    if not data then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if data.all then
        GameTooltip:AddLine("All characters", 1, 1, 1)
        GameTooltip:AddLine("Every character's recipes. Pick one to see its own.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
        return
    end
    local o = data.owner
    GameTooltip:AddLine(ColorName(o))
    GameTooltip:AddLine(AT.CharLine(data), 1, 1, 1)
    if o.state == "unscanned" then
        GameTooltip:AddLine("Not scanned: open its profession window on it.", 0.7, 0.7, 0.7, true)
    elseif o.state == "partial" then
        GameTooltip:AddLine("Partial: not every recipe of it is recorded yet.", 0.7, 0.7, 0.7, true)
    end
    if data.cooldown then
        local cd = data.cooldown
        GameTooltip:AddDoubleLine(cd.label, cd.left <= 0 and "|cff1eff00ready|r" or Countdown(cd.left), 1, 0.82, 0, 1, 1, 1)
    end
    -- Played on another account: its stars are set there, and a row shows
    -- none to click (#365).
    local char = AltStableDB and AltStableDB[o.guid]
    if not (type(char) == "table" and char.scannedHere) then
        GameTooltip:AddLine("Stars: on its own account", 0.7, 0.7, 0.7, true)
    end
    GameTooltip:Show()
end

local function CharRow(slot)
    local b = AT.charRows[slot]
    if b then return b end
    b = CreateFrame("Button", nil, chars)
    b:SetHeight(LAY.CHAR_H)
    b:SetPoint("TOPLEFT", chars, "TOPLEFT", 4, -(LAY.CHARS_HEAD + (slot - 1) * LAY.CHAR_H))
    b:SetPoint("RIGHT", chars, "RIGHT", -4, 0)
    b.sel = b:CreateTexture(nil, "BACKGROUND")
    b.sel:SetAllPoints()
    b.sel:SetColorTexture(1, 0.82, 0, 0.16)
    b.sel:Hide()
    b.hl = b:CreateTexture(nil, "HIGHLIGHT")
    b.hl:SetAllPoints()
    b.hl:SetColorTexture(1, 1, 1, 0.06)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(24, 24)
    b.icon:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.cd = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.cd:SetTextColor(unpack(LAY.DIM2))
    b.cd:SetPoint("TOPRIGHT", b, "TOPRIGHT", -4, -4)
    b.cd:SetJustifyH("RIGHT")
    b.name = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.name:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 6, -1)
    b.name:SetPoint("RIGHT", b.cd, "LEFT", -4, 0)
    b.name:SetJustifyH("LEFT")
    b.name:SetWordWrap(false)
    b.sub = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.sub:SetTextColor(unpack(LAY.DIM2))
    b.sub:SetPoint("BOTTOMLEFT", b.icon, "BOTTOMRIGHT", 6, 1)
    b.sub:SetPoint("RIGHT", b, "RIGHT", -4, 0)
    b.sub:SetJustifyH("LEFT")
    b.sub:SetWordWrap(false)
    b:SetScript("OnClick", function(self) AT.PickCharacter(self.data) end)
    b:SetScript("OnEnter", CharOnEnter)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    AT.charRows[slot] = b
    return b
end

local function LayoutChars()
    if not chars then return end
    chars.title:SetText(AT.CharHeading())
    if not AT.wide then return end
    local list = CharEntries()
    ScrollChars(0)
    local visible, n = CharsVisible(), #(AT.cardData or {})
    local shown = 0
    for slot = 1, visible do
        local data = list[(AT.charStart or 0) + slot]
        if not data then break end
        shown = slot
        local b = CharRow(slot)
        b.data = data
        if data.all then
            local ct = rawget(_G, "C_Texture")
            b.icon:SetTexCoord(0, 1, 0, 1)
            if type(ct) == "table" and ct.GetAtlasInfo and ct.GetAtlasInfo(LAY.ALL_ATLAS) then
                b.icon:SetAtlas(LAY.ALL_ATLAS)
            else
                b.icon:SetTexture(LAY.ALL_ICON)
            end
            -- One line, centred on the icon: the heading already counts them
            -- ("Your cooks (8)", GPT on #724).
            b.name:SetText("All characters")
            b.name:ClearAllPoints()
            b.name:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
            b.name:SetPoint("RIGHT", b.cd, "LEFT", -4, 0)
            b.sub:SetText("")
            b.cd:SetText("")
            b.sel:SetShown(AT.focus == nil)
        else
            local o = data.owner
            SetClassIcon(b.icon, o.class)
            b.name:ClearAllPoints()
            b.name:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 6, -1)
            b.name:SetPoint("RIGHT", b.cd, "LEFT", -4, 0)
            b.name:SetText(ColorName(o))
            b.sub:SetText(AT.CharLine(data))
            local cd = data.cooldown
            b.cd:SetText(cd and (cd.left <= 0 and "|cff1eff00ready|r" or Countdown(cd.left)) or "")
            b.sel:SetShown(AT.focus == o.guid)
        end
        b:Show()
        AltStable.RefreshHover(b, CharOnEnter, data)
    end
    for i = shown + 1, #AT.charRows do
        local b = AT.charRows[i]
        b:Hide()
        b.data = nil
        AltStable.RefreshHover(b)
    end
end

-- The menu the pane becomes under WIDE_W: the same entries, the picked one ticked.
function AT.CharMenuEntries()
    local out = { { title = true, text = AT.CharHeading() } }
    out[#out + 1] = { id = "__all", text = (AT.focus == nil and LAY.CHECK_ON or LAY.CHECK_OFF) .. "All characters" }
    for _, c in ipairs(AT.cardData or {}) do
        local g = c.owner.guid
        -- With its running cooldown, as its row has it (Codex on #724).
        local cd = c.cooldown
        out[#out + 1] = { id = g, text = (AT.focus == g and LAY.CHECK_ON or LAY.CHECK_OFF) .. ColorName(c.owner)
                          .. "  |cff888888" .. AT.CharLine(c) .. "|r"
                          .. (cd and ("  |cffffd100" .. cd.label .. "|r " .. (cd.left <= 0 and "|cff1eff00ready|r" or Countdown(cd.left))) or "") }
    end
    return out
end

function AT.PickFromMenu(id)
    if id == "__all" then return AT.PickCharacter(nil) end
    for _, c in ipairs(AT.cardData or {}) do
        if c.owner.guid == id then return AT.PickCharacter(c) end
    end
end

-- The header over the panes (#728). Wide: the profession's name and count
-- over the characters pane, the strip centred over the table's column as if a
-- recipe were open (so it stays put when one opens), search and Filters over
-- the details. Narrow: the strip from the left, the name and count at the end
-- of the tab row, after the characters menu (menuRight). The search box takes
-- what the strip leaves, 200 at most: a screen too small for the 802 floor put
-- it over the strip (Codex on #724). The name gives way first (cut, then gone
-- under NAME_MIN), then the count, cut to the room. x from the panel's left.
function AT.HeaderFit(width, wide, menuRight, nameTextW, statusTextW)
    local fit = { row = wide and 1 or 2 }
    local searchRight = width - PAD - LAY.FILTERS_W - 10
    local geo = AT.StripGeometry(false)
    if wide then
        local left = PAD + LAY.CHARS_W + LAY.GAP
        local right = width - PAD - PANE_W - LAY.BAR_ROOM
        fit.stripLeft = math.max(left, math.floor(left + (right - left - geo.width) / 2))
    else
        fit.stripLeft = PAD
        -- Too narrow for a 60 search box: the strip tightens (Codex on #729).
        if searchRight - (PAD + geo.width) - 8 < 60 then geo = AT.StripGeometry(true) end
    end
    fit.geo, fit.compact = geo, geo.pad < 7
    fit.stripEnd = fit.stripLeft + geo.width
    -- Never over the strip: what is left, 200 at most; under SEARCH_MIN, none:
    -- the template keeps 16 on the left and 20 on the right, and a narrower
    -- box had no room for the words (Codex on #729).
    fit.searchW = math.min(200, searchRight - fit.stripEnd - 8)
    if fit.searchW < LAY.SEARCH_MIN then fit.searchW = 0 end
    fit.searchLeft = searchRight - fit.searchW
    local roomLeft, roomRight = PAD, PAD + LAY.CHARS_W
    if not wide then roomLeft, roomRight = (menuRight or PAD) + 8, width - PAD end
    local room = math.max(0, roomRight - roomLeft)
    local sw = math.min(statusTextW or 0, room)
    local nw = math.min(nameTextW or 0, room - sw - LAY.NAME_GAP)
    -- A name that fits whole shows however short; a cut one keeps NAME_MIN.
    if nw <= 0 or nw < math.min(nameTextW or 0, LAY.NAME_MIN) then nw = 0 end
    fit.nameW, fit.statusW = nw, sw
    local nameRoom = nw > 0 and (nw + LAY.NAME_GAP) or 0
    fit.nameLeft = wide and roomLeft or (roomRight - sw - nameRoom)
    fit.statusLeft = fit.nameLeft + nameRoom
    return fit
end

-- The name, its dot and the count where HeaderFit put them: row 1 over the
-- characters pane, or row 2 against the right edge. No SetWidth(0): a
-- FontString takes that as "as wide as its text".
function AT.LayoutName(fit)
    local name, dot = AT.profLabel, AT.profDot
    local y = fit.row == 1 and -(TOP_PICK + PICK / 2) or -(TOP_FILTER + 9)
    name:ClearAllPoints(); dot:ClearAllPoints(); statusFS:ClearAllPoints()
    name:SetShown(fit.nameW > 0)
    if fit.nameW > 0 then name:SetWidth(fit.nameW) end
    name:SetPoint("LEFT", panel, "TOPLEFT", fit.nameLeft, y)
    dot:SetShown(fit.nameW > 0 and fit.statusW > 0)
    dot:SetPoint("CENTER", panel, "TOPLEFT", fit.nameLeft + fit.nameW + LAY.NAME_GAP / 2, y - 1)
    statusFS:SetShown(fit.statusW > 0)
    if fit.statusW > 0 then statusFS:SetWidth(fit.statusW) end
    statusFS:SetPoint("LEFT", panel, "TOPLEFT", fit.statusLeft, y - 1)
end

function AT.Layout()
    if not panel or not panel:IsShown() then return end
    AT.ApplyStage()
    if searchBox and AT.profLabel then
        -- +2: a FontString exactly as wide as its text may cut the last letter.
        local fit = AT.HeaderFit(PanelWidth(), AT.wide, AT.charSelRight,
                                 math.ceil(AT.profLabel:GetUnboundedStringWidth() or 0) + 2,
                                 math.ceil(statusFS:GetUnboundedStringWidth() or 0) + 2)
        searchBox:SetShown(fit.searchW > 0)
        if fit.searchW > 0 then searchBox:SetWidth(fit.searchW)
        elseif (AT.search or "") ~= "" then
            -- No box to clear it with: the search goes too, or it would keep
            -- filtering out of sight (Codex on #729). Redrawn next frame.
            AT.search, AT.scrollRow = "", 0
            searchBox:SetText("")
            AT.RequestRefresh()
        end
        AT.strip:ClearAllPoints()
        AT.strip:SetPoint("TOPLEFT", panel, "TOPLEFT", fit.stripLeft, -(TOP_PICK - LAY.STRIP_VPAD))
        AT.PlaceIcons(fit.geo)
        AT.LayoutName(fit)
        AT.toolbar = fit
    end
    LayoutChars()
    local rows = AT.rows or {}
    local visible = VisibleRows()
    local maxStart = math.max(0, #rows - visible)
    AT.scrollRow = math.max(0, math.min(AT.scrollRow or 0, maxStart))
    if AT.scrollBar then
        if maxStart > 0 then
            AT.scrollBar._syncing = true
            AT.scrollBar:SetMinMaxValues(0, maxStart)
            AT.scrollBar:SetValue(AT.scrollRow)
            AT.scrollBar._syncing = false
            AT.scrollBar:Show()
        else
            AT.scrollBar:Hide()
        end
    end
    local n = 0
    local open = pane and pane:IsShown() and AT.selected
    -- The table: from its left edge to the pane, or to the scroll bar's room.
    local left = AT.TableLeft()
    local width = PanelWidth()
    local col = AT.Columns(open and (width - left - PAD - PANE_W - LAY.BAR_ROOM) or (width - left - PAD - LAY.SCROLL_W))
    AT.cols = col
    -- The list's scroll bar beside the list: between it and an open recipe,
    -- not past the recipe, where it read as the details' own (GPT on #724).
    if AT.scrollBar then
        local right = open and -(PAD + PANE_W + 4) or -4
        AT.scrollBar:ClearAllPoints()
        AT.scrollBar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", right, -TOP_ROWS)
        AT.scrollBar:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", right, PAD)
    end
    for slot = 1, visible do
        local r = rows[AT.scrollRow + slot]
        if not r then break end
        n = n + 1
        local w = GetRow(n)
        w:ClearAllPoints()
        w:SetPoint("TOPLEFT", panel, "TOPLEFT", left, -(TOP_ROWS + (slot - 1) * ROW_H))
        if open then
            w:SetPoint("RIGHT", pane, "LEFT", -LAY.BAR_ROOM, 0)
        else
            w:SetPoint("RIGHT", panel, "RIGHT", -PAD - LAY.SCROLL_W, 0)
        end
        w.name:SetWidth(col.recipeW)
        w.skill:ClearAllPoints()
        w.skill:SetPoint("LEFT", w, "LEFT", col.skillX, 0)
        w.source:ClearAllPoints()
        w.source:SetPoint("LEFT", w, "LEFT", col.sourceX, 0)
        w.source:SetWidth(col.sourceW)
        w.known:ClearAllPoints()
        w.known:SetPoint("LEFT", w, "LEFT", col.knownX, 0)
        w.source:SetShown(not col.compact)
        w.known:SetShown(not col.compact)
        local sr, sg, sb, sa = 1, 1, 1, ((AT.scrollRow + slot) % 2 == 0) and 0.035 or 0
        if AltStable.SkinRowStripe then sr, sg, sb, sa = AltStable.SkinRowStripe(AT.scrollRow + slot) end
        w.stripe:SetColorTexture(sr, sg, sb, sa or 1)
        w.row = r
        -- With no star, the button stays to hover: its tooltip says how to star.
        DrawStar(w.star.tex, r)
        w.sel:SetShown(open and open.id == r.id and open.line == r.line or false)
        w.icon:SetTexture(RecipeIcon(r.id))
        local label = r.name or ("#" .. r.id)
        if (AT.search or "") ~= "" then label = label .. "  |cff888888" .. BY_LINE[r.line].label .. "|r" end
        w.name:SetText(label)
        local fr, fg, fb = 1, 1, 1
        if r.focus then fr, fg, fb = DifficultyColor(r.recipe, r.focus.rank) end
        w.name:SetTextColor(fr, fg, fb)
        w.skill:SetText(r.recipe and r.recipe.learn and tostring(r.recipe.learn) or "?")
        w.source:SetText(SourceText(r.recipe))
        w.known:SetText(KnownByText(r))
        w:Show()
        -- The recipe's own tooltip only when the row holds another recipe: the
        -- list is laid out again each time an item's data arrives, and this
        -- one asks for item data itself. The star's is short, and its words
        -- change with a click.
        if w.tipID ~= r.id or w.tipLine ~= r.line then AltStable.RefreshHover(w, RowOnEnter, r) end
        AltStable.RefreshHover(w.star, StarOnEnter, r)
    end
    for i = n + 1, #AT.rowsPool do
        local w = AT.rowsPool[i]
        w:Hide()
        AltStable.RefreshHover(w); AltStable.RefreshHover(w.star)
    end
    -- The headings over a list that has rows, at its cells' places.
    if AT.heads then
        local x = { recipe = LAY.LEAD, skill = col.skillX, source = col.sourceX, known = col.knownX }
        local w = { recipe = col.recipeW, skill = LAY.SKILL_W, source = col.sourceW, known = LAY.KNOWN_W }
        for key, fs in pairs(AT.heads) do
            fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", panel, "TOPLEFT", left + x[key], -TOP_HEAD - 2)
            fs:SetShown(n > 0 and not (col.compact and (key == "source" or key == "known")))
            -- The sortable ones answer a click over their column (PR 2), with
            -- the arrow beside the text: after it, or before Skill's, which is
            -- right-aligned against Source.
            local b = AT.headBtn and AT.headBtn[key]
            if b then
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", fs, "TOPLEFT", -2, 3)
                b:SetSize(w[key] + 4, 18)
                b:SetShown(fs:IsShown())
                local sorted = AT.sort and AT.sort.key == key
                b.arrow:ClearAllPoints()
                local tw = fs:GetStringWidth() or 0
                if key == "skill" then
                    b.arrow:SetPoint("RIGHT", fs, "RIGHT", -tw - 3, 0)
                else
                    b.arrow:SetPoint("LEFT", fs, "LEFT", tw + 3, 0)
                end
                -- Blizzard's tables: the atlas points down as drawn (descending),
                -- flipped for ascending (AuctionHouseTableHeaderStringMixin).
                if sorted and AT.sort.desc then b.arrow:SetTexCoord(0, 1, 0, 1)
                elseif sorted then b.arrow:SetTexCoord(0, 1, 1, 0) end
                b.arrow:SetShown(sorted and true or false)
            end
        end
    end
    if emptyFS then
        emptyFS:ClearAllPoints()
        emptyFS:SetPoint("TOPLEFT", panel, "TOPLEFT", left, -TOP_ROWS)
        emptyFS:SetPoint("RIGHT", panel, "RIGHT", -PAD - LAY.SCROLL_W, 0)
    end
end

-- The icons in the strip, at its spacing; the divider in the gap before the
-- first secondary profession.
function AT.PlaceIcons(geo)
    local strip = AT.strip
    strip:SetSize(geo.width, PICK + 2 * LAY.STRIP_VPAD)
    local x = geo.pad
    for i, p in ipairs(PROFESSIONS) do
        if p.secondary and i > 1 and not PROFESSIONS[i - 1].secondary then
            strip.div:ClearAllPoints()
            strip.div:SetPoint("TOP", strip, "TOPLEFT", x + (geo.div - geo.gap) / 2, -LAY.STRIP_VPAD - 3)
            x = x + geo.div
        end
        local b = AT.pick[i]
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", strip, "TOPLEFT", x, -LAY.STRIP_VPAD)
        x = x + PICK + geo.gap
    end
end

local function LayoutPicker(ownersBy)
    for i, p in ipairs(PROFESSIONS) do
        local b = AT.pick[i]
        local n = #ownersBy[p.line].list
        local on = AT.line == p.line and (AT.search or "") == ""
        b.icon:SetDesaturated(n == 0)
        b.icon:SetAlpha(n == 0 and 0.45 or 1)
        -- The others a little dimmer, so the selected one stands out (GPT on #729).
        local v = on and 1 or LAY.IDLE
        b.icon:SetVertexColor(v, v, v)
        b.sel:SetShown(on)
    end
end

function AT.Refresh()
    if not panel or not panel:IsShown() then return end
    local ownersBy = AllOwners()
    AT._owners = ownersBy
    if not AT.line then
        -- The profession last picked (#728), per account and not synced, like
        -- the filter: any the game has, owned or not (a choice, not a guess).
        local saved = AltStableConfig and AltStableConfig.professionsLine
        if BY_LINE[saved] then AT.line = saved end
    end
    if not AT.line then
        -- Else the profession most alts have.
        local best, bestN = PROFESSIONS[1].line, -1
        for _, p in ipairs(PROFESSIONS) do
            local n = #ownersBy[p.line].list
            if n > bestN then best, bestN = p.line, n end
        end
        AT.line = best
    end
    -- A focus on someone without this profession is dropped, not carried over.
    AT.cardData = Cards(AT.line, ownersBy[AT.line].list)
    local stillThere = false
    for _, c in ipairs(AT.cardData) do if c.owner.guid == AT.focus then stillThere = true end end
    if not stillThere then AT.focus = nil end
    AT.rows = BuildRows({ line = AT.line, search = AT.search, filter = AT.filter,
                          onlyDrops = AT.onlyDrops, onlyFavor = AT.onlyFavor, focus = AT.focus,
                          owners = ownersBy, sort = AT.sort })
    -- The open recipe, if it is still listed; a filter or another profession
    -- that drops it closes the pane.
    local selRow
    if AT.selected then
        for _, r in ipairs(AT.rows) do
            if r.id == AT.selected.id and r.line == AT.selected.line then selRow = r; break end
        end
        if not selRow then AT.selected = nil end
    end
    if pane then
        if selRow then LayoutPane(selRow) else pane:Hide() end
    end
    LayoutPicker(ownersBy)
    -- The active tab: underlined, its words gold (#723).
    for key, b in pairs(AT.filterButtons) do
        local on = AT.filter == key
        b.sel:SetShown(on)
        b.text:SetTextColor(1, on and 0.82 or 1, on and 0 or 1)
    end
    local p = BY_LINE[AT.line]
    -- The profession shown, or all of them while a search runs (#723).
    if AT.profLabel then
        AT.profLabel:SetText((AT.search or "") ~= "" and "All professions" or p.label)
    end
    if AT.filtersButton then
        local on = (AT.onlyDrops and 1 or 0) + (AT.onlyFavor and 1 or 0)
        AT.filtersButton:SetText((on > 0 and ("Filters (" .. on .. ")") or "Filters") .. LAY.ARROW)
    end
    if AT.charSel then
        local f
        for _, c in ipairs(AT.cardData) do if c.owner.guid == AT.focus then f = c.owner end end
        AT.charSel:SetText((f and ColorName(f) or "All characters") .. LAY.ARROW)
    end
    if #AT.cardData == 0 and #AT.rows == 0 and (AT.search or "") == "" then
        emptyFS:SetText("Nobody has " .. p.label .. " - or they have not opened its window yet.")
        emptyFS:Show()
    else
        emptyFS:Hide()
    end
    -- Craftable counts with Warband's bags and banks: without it, say why it is empty.
    if AT.filter == "craftable" and not ReagentsCounted() then
        statusFS:SetText("Needs the Warband Bank tab")
    else
        statusFS:SetText(#AT.rows .. " recipes")
    end
    AT.Layout()
end

-- Many characters arrive in one sync; redraw once, on the next frame.
function AT.RequestRefresh()
    if AT._pending then return end
    AT._pending = true
    C_Timer.After(0, function() AT._pending = false; if AT.isActive then AT.Refresh() end end)
end

-- One wheel handler for the whole panel: over the characters pane it scrolls
-- them (#723), over the open recipe its details, anywhere else the list. (A
-- second wheel-enabled frame sat under the panel and never got the wheel;
-- review of #132.)
function AT.OnWheel(delta, overChars, overPane)
    if overChars then
        ScrollChars(delta)
        AT.Layout()
    elseif overPane then
        AT.ScrollPane(delta)
    else
        AT.scrollRow = math.max(0, (AT.scrollRow or 0) - delta * 3)
        AT.Layout()
    end
end

-- Each with its hover text: Missing and Unknown to all sound alike and are
-- not (#534). Missing is about one alt's scanned profession; Unknown to all is
-- about the whole account, where an alt not scanned yet may still know it.
local FILTERS = {
    { "all", "All recipes", "Every recipe of this profession." },
    { "known", "Known", "Recipes your alts know; the selected alt's alone when one is picked." },
    { "missing", "Missing", "Recipes an alt does not know, among those with this profession scanned; "
        .. "the selected alt's when one is picked. Not the same as Unknown to all." },
    { "nobody", "Unknown to all", "Recipes none of the characters shown is recorded as knowing. "
        .. "An alt whose profession is not scanned yet, or one not shown (hidden, or on another "
        .. "ruleset), may still know one: the row's tooltip says so." },
    { "craftable", "Craftable", "Recipes an alt knows and has the reagents for, counting what your "
        .. "other alts can mail it." },
    { "wishlist", "Wishlist", "Recipes starred for an alt." },
}

-- The filter last picked (#385), so a player who only wants what their alts
-- know picks Known once. Per account and not synced, like the tooltip
-- switches: an unknown or missing value is All.
local function SavedFilter()
    local f = AltStableConfig and AltStableConfig.professionsFilter
    for _, def in ipairs(FILTERS) do
        if def[1] == f then return f end
    end
    return "all"
end

-- A filter button: as wide as its words, 58 at least ("Unknown to all", #534).
function AT.FilterButtonWidth(textW)
    return math.max(58, math.ceil((tonumber(textW) or 0) + 12))
end

-- The Filters menu's entries and picks (#723): what the two checkboxes were.
-- Not from a trainer: a recipe with another source too. Favor: bought with
-- Merchant's Favor (#270), with Missing and an alt picked what it could buy.
function AT.FilterOptionEntries()
    return { { title = true, text = "Filters" },
             { id = "drops", text = (AT.onlyDrops and LAY.CHECK_ON or LAY.CHECK_OFF) .. "Not from a trainer" },
             { id = "favor", text = (AT.onlyFavor and LAY.CHECK_ON or LAY.CHECK_OFF) .. "Bought with Merchant's Favor" } }
end

function AT.PickOption(id)
    if id == "drops" then AT.onlyDrops = not AT.onlyDrops
    elseif id == "favor" then AT.onlyFavor = not AT.onlyFavor
    else return end
    AT.scrollRow = 0
    AT.Refresh()
end

local function PickFilter(key)
    AT.filter, AT.scrollRow = key, 0
    if AltStable.SetConfigValue then AltStable.SetConfigValue("professionsFilter", key) end
    AT.Refresh()
end

local function BuildPanel(mainFrame)
    if panel then return end
    AT.filter = SavedFilter()
    local sidebarW = (AltStable.LAYOUT and AltStable.LAYOUT.SIDEBAR_WIDTH) or 230
    local titleH   = (AltStable.LAYOUT and AltStable.LAYOUT.TITLE_H) or 30
    panel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
    -- Beside the sidebar's edge, so it follows when the sidebar collapses (#150).
    if not (AltStable.AnchorBesideSidebar and AltStable.AnchorBesideSidebar(panel, mainFrame)) then
        panel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", sidebarW + 1, -titleH)
    end
    panel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", 0, 1)
    -- What is laid out past the window's edge isn't drawn there (#702): while the
    -- window is dragged smaller, until the layout on release, and for the 0.2 s a
    -- tab grows it. This panel, not the window, whose clipping was dropped (#150).
    panel:SetClipsChildren(true)
    local bg = C("BG_MAIN", { 0.05, 0.05, 0.05, 0.95 })
    if not (AltStable.SkinPanelFill and AltStable.SkinPanelFill(panel, mainFrame, bg)) and AltStable.ApplyBGOnly then
        AltStable.ApplyBGOnly(panel, bg[1], bg[2], bg[3], bg[4])
    end
    panel:Hide()

    -- Profession picker
    -- The professions in one framed strip, placed by Layout (#728): the
    -- primary ones, a divider, the secondary ones. No counts on the icons:
    -- the tooltip says how many alts have it.
    local strip = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    strip:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -(TOP_PICK - LAY.STRIP_VPAD))
    strip:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    strip:SetBackdropColor(1, 1, 1, 0.04)
    strip:SetBackdropBorderColor(unpack(LAY.EDGE))
    AT.strip = strip
    AT.pick = {}
    strip.div = strip:CreateTexture(nil, "ARTWORK")
    strip.div:SetColorTexture(unpack(LAY.EDGE))
    strip.div:SetSize(1, PICK - 6)
    for i, p in ipairs(PROFESSIONS) do
        local b = CreateFrame("Button", nil, strip)
        b:SetSize(PICK, PICK)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetAllPoints()
        b.icon:SetTexture(p.icon)
        -- The selected one: a gold frame and a soft gold glow (#728).
        b.sel = CreateFrame("Frame", nil, b, "BackdropTemplate")
        b.sel:SetPoint("TOPLEFT", b, "TOPLEFT", -2, 2)
        b.sel:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 2, -2)
        b.sel:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 2 })
        b.sel:SetBackdropBorderColor(1, 0.82, 0, 1)
        b.sel.glow = b.sel:CreateTexture(nil, "ARTWORK")
        b.sel.glow:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
        b.sel.glow:SetBlendMode("ADD")
        b.sel.glow:SetVertexColor(1, 0.82, 0, 0.45)
        b.sel.glow:SetAllPoints(b)
        b.sel:Hide()
        b:SetScript("OnClick", function()
            -- The search cleared here too: SetText's OnTextChanged is the
            -- client's, not the tests' (Codex on #728).
            AT.line, AT.focus, AT.scrollRow, AT.charStart, AT.search = p.line, nil, 0, 0, ""
            if AltStable.SetConfigValue then AltStable.SetConfigValue("professionsLine", p.line) end
            if searchBox then searchBox:SetText("") end
            AT.Refresh()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:AddLine(p.label, 1, 1, 1)
            local n = AT._owners and AT._owners[p.line] and #AT._owners[p.line].list or 0
            GameTooltip:AddLine(n == 1 and "1 alt" or (n .. " alts"), 0.7, 0.7, 0.7)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", RowOnLeave)
        AT.pick[i] = b
    end
    AT.PlaceIcons(AT.StripGeometry(false))

    -- The addon's own buttons (Theme.lua), or plain ones where it isn't loaded.
    local function MakeButton(w, h)
        local b = AltStable.MakeButton and AltStable.MakeButton(panel, w, h, "", "GameFontHighlightSmall")
        if not b then
            b = CreateFrame("Button", nil, panel)
            b:SetSize(w, h)
            b:SetNormalFontObject("GameFontHighlightSmall")
        end
        if b.Paint then b:Paint() end
        return b
    end

    -- The secondary options (#723): under Filters, a menu that stays open
    -- while they are ticked. The count on the button says how many are on.
    local filters = MakeButton(LAY.FILTERS_W, 22)
    filters:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, -TOP_PICK - 2)
    filters:SetText("Filters" .. LAY.ARROW)
    filters:SetScript("OnClick", function(self)
        if AltStable.ShowMenu then
            AltStable.ShowMenu(AT.FilterOptionEntries(), AT.PickOption, AT.FilterOptionEntries, { anchor = self })
        end
    end)
    AT.filtersButton = filters

    searchBox = CreateFrame("EditBox", nil, panel, "SearchBoxTemplate")
    searchBox:SetSize(200, 20)
    searchBox:SetPoint("RIGHT", filters, "LEFT", -10, 0)
    -- It spans every profession: its hint says so (#723).
    if searchBox.Instructions then searchBox.Instructions:SetText("Search all professions") end
    AT.searchBox = searchBox
    searchBox:HookScript("OnTextChanged", function(self)
        AT.search = self:GetText() or ""
        AT.scrollRow = 0
        AT.Refresh()
    end)

    -- The profession shown and its count (statusFS), placed by Layout (#728).
    AT.profLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    AT.profLabel:SetJustifyH("LEFT")
    AT.profLabel:SetWordWrap(false)
    AT.profDot = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    AT.profDot:SetText("·")
    AT.profDot:SetTextColor(unpack(LAY.DIM2))

    -- Filters
    AT.filterButtons = {}
    local x = PAD
    for _, f in ipairs(FILTERS) do
        local key, label, tip = f[1], f[2], f[3]
        local b = CreateFrame("Button", nil, panel)
        b:SetHeight(18)
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.text:SetPoint("CENTER")
        b.text:SetText(label)
        -- As wide as its word, 58 at least: "Unknown to all" is longer.
        b:SetWidth(AT.FilterButtonWidth(b.text:GetStringWidth()))
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -TOP_FILTER)
        -- The active tab's underline (#723).
        b.sel = b:CreateTexture(nil, "ARTWORK")
        b.sel:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 4, -1)
        b.sel:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -4, -1)
        b.sel:SetHeight(2)
        b.sel:SetColorTexture(1, 0.82, 0, 1)
        b:SetScript("OnClick", function() PickFilter(key) end)
        b.tip = tip
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:AddLine(label, 1, 1, 1)
            GameTooltip:AddLine(tip, nil, nil, nil, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", RowOnLeave)
        AT.filterButtons[key] = b
        x = x + b:GetWidth() + 4
    end
    -- Under WIDE_W the characters pane is this menu, after the tabs (#723).
    local sel = MakeButton(LAY.SEL_W, 20)
    sel:SetPoint("TOPLEFT", panel, "TOPLEFT", x + 10, -TOP_FILTER + 1)
    sel:SetScript("OnClick", function(self)
        if AltStable.ShowMenu then AltStable.ShowMenu(AT.CharMenuEntries(), AT.PickFromMenu, nil, { anchor = self }) end
    end)
    sel:Hide()
    AT.charSel = sel
    AT.charSelRight = x + 10 + LAY.SEL_W

    -- The item-tooltip lines are a lasting preference, not a way to browse:
    -- they live in Options > General > Item tooltips alone (#534; this panel
    -- had a copy of the box among its filters, #542).

    -- The column headings (#534), at the rows' own columns (GetRow).
    AT.heads = {}
    local function Head(key, text, x, w, justify)
        local fs = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + x, -TOP_HEAD - 2)
        if w then fs:SetWidth(w) end
        fs:SetJustifyH(justify or "LEFT")
        fs:SetText(text)
        fs:Hide()
        AT.heads[key] = fs
    end
    -- Placed by AT.Layout, over the cells (#723).
    Head("recipe", "Recipe", LAY.LEAD)
    Head("skill", "Skill", 0, LAY.SKILL_W, "RIGHT")
    Head("source", "Source", 0)
    Head("known", "Known by", 0)
    -- Every heading sorts the list (#723, PR 2); placed by Layout.
    AT.headBtn = {}
    local TIPS = { recipe = "Sort by name", skill = "Sort by skill", source = "Sort by source",
                   known = "Sort by how many know it" }
    for key in pairs(AT.SORTS) do
        local b = CreateFrame("Button", nil, panel)
        b.key, b.fs = key, AT.heads[key]
        b.arrow = b:CreateTexture(nil, "OVERLAY")
        b.arrow:SetAtlas(LAY.SORT_ATLAS, true)
        b.arrow:Hide()
        b:SetScript("OnClick", function(self) AT.SortBy(self.key) end)
        b:SetScript("OnEnter", function(self)
            self.fs:SetTextColor(1, 1, 1)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(TIPS[self.key], 1, 1, 1)
            GameTooltip:AddLine("Click again to reverse.", 0.8, 0.8, 0.8)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self.fs:SetTextColor(1, 0.82, 0)
            GameTooltip:Hide()
        end)
        b:Hide()
        AT.headBtn[key] = b
    end

    statusFS = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    statusFS:SetTextColor(unpack(LAY.DIM2))
    statusFS:SetJustifyH("LEFT")
    statusFS:SetWordWrap(false)
    AT.countFS = statusFS

    emptyFS = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    emptyFS:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -TOP_ROWS)
    emptyFS:SetJustifyH("LEFT")
    emptyFS:SetTextColor(unpack(C("TEXT_DIM", { 0.7, 0.7, 0.7 })))
    emptyFS:Hide()
    AT.emptyFS = emptyFS

    -- The characters pane (#723), shown from WIDE_W (AT.ApplyStage).
    chars = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    chars:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -TOP_HEAD)
    chars:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", PAD, PAD)
    chars:SetWidth(LAY.CHARS_W)
    chars:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    chars:SetBackdropColor(1, 1, 1, 0.04)
    chars:SetBackdropBorderColor(unpack(LAY.EDGE))
    if chars.SetClipsChildren then chars:SetClipsChildren(true) end
    chars.title = chars:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    chars.title:SetPoint("TOPLEFT", chars, "TOPLEFT", 8, -6)
    chars.title:SetPoint("RIGHT", chars, "RIGHT", -8, 0)
    chars.title:SetJustifyH("LEFT")
    chars.title:SetWordWrap(false)
    AT.charsPane = chars

    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, delta)
        AT.OnWheel(delta, chars:IsShown() and chars:IsMouseOver(), pane and pane:IsShown() and pane:IsMouseOver())
    end)

    -- Built last, as in Warband: the expendable part goes at the end.
    local bar = CreateFrame("Slider", nil, panel)
    AT.scrollBar = bar
    bar:SetWidth(10)
    bar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -TOP_ROWS)  -- the list's own, right of everything
    bar:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, PAD)
    bar:SetOrientation("VERTICAL")
    bar:SetValueStep(1)
    bar:SetObeyStepOnDrag(true)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(1, 1, 1, 0.05)
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(1, 1, 1, 0.28)
    thumb:SetSize(10, 32)
    bar:SetThumbTexture(thumb)
    bar:SetScript("OnValueChanged", function(self, value)
        if self._syncing then return end
        AT.scrollRow = math.floor((value or 0) + 0.5)
        AT.Layout()
    end)
    bar:Hide()
    BuildPane()
end

local function HookRefresh()
    if AT._refreshHooked or type(AltStable.RefreshSheet) ~= "function" then return end
    local prev = AltStable.RefreshSheet
    AltStable.RefreshSheet = function(...)
        prev(...)
        if AT.isActive then AT.RequestRefresh() end
    end
    AT._refreshHooked = true
end

local GRID_PARTS = { "bodyScroll", "frozenScroll", "headerScroll", "frozenHeader", "hScrollBar", "totalsBar" }

-- The size the tab opens at, and the least it works in (#150). It had no floor
-- at all, so it took whatever the tab before it left. The recipe row needs
-- about 700 (name 210, skill, source, then the "known by" names from 400 on),
-- and the toolbar - twelve profession buttons and the search box - about 570.
-- The filter row needs about 700 since Craftable made it five buttons (#268),
-- and 740 since the Favor checkbox (#270): the three checkboxes and the status
-- text on its right would overlap below that. Wishlist made it six (#271),
-- 62 more.
-- Below the floor's height there is no room for rows under the cards.
-- #723: the three panes need WIDE_W (976) side by side, so the tab opens at
-- 1060; under 976 the characters are a menu, and at the 802 floor the table
-- beside an open recipe still has 434 of its 380.
local PREFERRED_PANEL_W = 1060
local MIN_PANEL_W, MIN_PANEL_H = 802, 400
AT.PREFERRED_PANEL_W, AT.MIN_PANEL_W, AT.MIN_PANEL_H = PREFERRED_PANEL_W, MIN_PANEL_W, MIN_PANEL_H

-- The floor as a window size: the panel sits beside the sidebar, under the
-- title, 1 above the window's bottom (BuildPanel).
function AT.HoldMinSize()
    if not AltStable.EnsureWindowMinSize then return end
    local sidebarW = (AltStable.LAYOUT and AltStable.LAYOUT.SIDEBAR_WIDTH) or 230
    local titleH   = (AltStable.LAYOUT and AltStable.LAYOUT.TITLE_H) or 30
    AltStable.EnsureWindowMinSize(sidebarW + 1 + MIN_PANEL_W, titleH + 1 + MIN_PANEL_H)
end

function AT.Activate(mainFrame)
    if AltStable.RequestPluginSize then AltStable.RequestPluginSize(PREFERRED_PANEL_W) end
    AT.HoldMinSize()
    BuildPanel(mainFrame)
    HookRefresh()
    AT.isActive = true
    for _, k in ipairs(GRID_PARTS) do if mainFrame[k] then mainFrame[k]:Hide() end end
    panel:Show()
    AT.Refresh()
end

function AT.Deactivate(mainFrame)
    AT.isActive = false
    if panel then panel:Hide() end
    for _, k in ipairs(GRID_PARTS) do if mainFrame[k] then mainFrame[k]:Show() end end
end

------------------------------------------------------------
-- Bootstrap + events
------------------------------------------------------------

-- The wishlist's test exports (#271), added here: BootstrapPlugin is at Lua
-- 5.1's 60 upvalues.
local function WishExports(t)
    t.Wants, t.CanWish, t.SetWish, t.ClearLearnedWishes = Wants, CanWish, SetWish, ClearLearnedWishes
    t.ParseWish, t.StarState, t.StarOnClick, t.StarOnEnter = ParseWish, StarState, StarOnClick, StarOnEnter
    t.WishTooltipOn, t.CraftersTooltipOn, t.FILTERS = WishTooltipOn, CraftersTooltipOn, FILTERS
    t.DetailLines, t.ItemInfo, t.itemInfoAsked = DetailLines, ItemInfo, itemInfoAsked
    t.Pane = function() return pane end
    return t
end

local function BootstrapPlugin()
    if not AltStable or not AltStable.RegisterPlugin then
        Print("AltStable not found - make sure it is installed and enabled.")
        return
    end
    AltStable.RegisterPlugin({
        id            = ADDON_ID,
        label         = "Recipe Book",
        icon          = (AltStable.MEDIA_PATH or "Interface\\AddOns\\AltStable\\Media\\") .. "Icons\\recipes.tga",
        _isPlugin     = true,
        -- Our snapshots carry their own stamp, so the core hands them over even
        -- when it keeps its own copy of the character record.
        independentStamp = true,
        OnActivate    = function(mf) AT.Activate(mf) end,
        -- The window changed size under us: maximize, restore, the sidebar (#150).
        OnResize      = function()
            if not AT.isActive then return end
            -- Expanding the sidebar narrows the panel while the window keeps
            -- its width (#157): the floor again, as Warband does.
            AT.HoldMinSize()
            AT.Refresh()
        end,
        OnDeactivate  = function(mf) AT.Deactivate(mf) end,
        OnSerialize   = function(g) return SerializePlayer(g) end,
        OnDeserialize = function(g, b) return DeserializePlayer(g, b) end,
        OnCleanup     = function(keepGuid) Cleanup(keepGuid) end,
        DropForgottenOrphans = function() return DropForgottenOrphans() end,
        OnForget      = function(guid) if guid then AltStableProfessionsDB[guid] = nil end end,
        _at           = AT,
        _test = WishExports({
            SerializePlayer = SerializePlayer, DeserializePlayer = DeserializePlayer, ParseProfs = ParseProfs,
            Candidate = Candidate, Commit = Commit, RunScan = RunScan, ScheduleScan = ScheduleScan,
            OnShow = OnShow, OnClose = OnClose, OnChanging = OnChanging, OnRecipeLearned = OnRecipeLearned,
            RefreshOwnership = RefreshOwnership, ReadOwned = ReadOwned, ApplyCooldowns = ApplyCooldowns,
            CooldownLabel = CooldownLabel,
            ReadItemCooldowns = ReadItemCooldowns, QueueItemRead = QueueItemRead, ClearCooldowns = ClearCooldowns,
            Owners = Owners, AllOwners = AllOwners, Catalogue = Catalogue, BuildRows = BuildRows, Cards = Cards,
            MeetsSkill = MeetsSkill, DifficultyColor = DifficultyColor, HasNonTrainerSource = HasNonTrainerSource,
            SourceText = SourceText, RD = RD,   -- RD.Recipe, RD.Adapt: one upvalue (the limit)
            RecipeName = RecipeName, OnSpellData = OnSpellData,
            TooltipLines = TooltipLines, EnsureTooltipHook = EnsureTooltipHook,
            DropForgottenOrphans = DropForgottenOrphans, Cleanup = Cleanup, BootstrapPlugin = BootstrapPlugin,
            PROFESSIONS = PROFESSIONS, scan = scan, names = names, requested = requested,
            ResetState = function()
                pendingLoss = nil; RD.Reset()
                AT.cdCatalogue, AT.itemReadPending = nil, false
            end,
            Verdict = Verdict, NobodyText = NobodyText, NameList = NameList,
            ReagentPlan = ReagentPlan, ReagentLines = ReagentLines, ReagentsCounted = ReagentsCounted,
            Barrier = Barrier,
            Reagents = Reagents, SchematicReagents = SchematicReagents, SameReagents = SameReagents,
            ApplyWindowReagents = ApplyWindowReagents,
            ItemName = ItemName, itemRequested = itemRequested,
            SavedFilter = SavedFilter,
        }),
    })

    EnsureTooltipHook()
    DropForgottenOrphans()
    -- A full pull from every peer when there is nothing to build on: no
    -- snapshot of a character the core knows (orphans don't count). Switching
    -- the plugin on from Options is covered by the core (SetPluginEnabled resets
    -- the watermarks for any plugin it loads). NOT on "loaded on demand" - that
    -- is every login (see Warband's bootstrap).
    if AltStable.ResetPeerWatermarks and AltStable.HoldsAttached
       and not AltStable.HoldsAttached(AltStableProfessionsDB) then
        AltStable.ResetPeerWatermarks()
    end
    -- Once (#422): a star made on an offline alt before deltas could carry it
    -- is below every peer's watermark, with nothing to mark it. One full reply
    -- to each peer, now that this plugin can send it. The core clears the key
    -- again if a full reply goes out without this plugin registered.
    if AltStable.OnSyncScopeChanged and AltStable.SetConfigValue
       and not (AltStableConfig and AltStableConfig.wishDeltaRepair) then
        AltStable.OnSyncScopeChanged()
        AltStable.SetConfigValue("wishDeltaRepair", true)
    end
    -- The Shaker's cooldown (#460) after ownership: who is a leatherworker.
    C_Timer.After(4, function() RefreshOwnership(); ReadItemCooldowns() end)
end

local frame = CreateFrame("Frame")
local ownershipTimer
frame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
    if event == "PLAYER_LOGIN" then
        C_Timer.After(1, BootstrapPlugin)
    elseif event == "TRADE_SKILL_SHOW" then
        OnShow()
    elseif event == "TRADE_SKILL_LIST_UPDATE" or event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
        if scan.open then ScheduleScan() end
    elseif event == "TRADE_SKILL_DATA_SOURCE_CHANGING" then
        OnChanging()
    elseif event == "TRADE_SKILL_CLOSE" then
        OnClose()
    elseif event == "NEW_RECIPE_LEARNED" then
        OnRecipeLearned(arg1)
    elseif event == "SKILL_LINES_CHANGED" then
        -- Also fires on every weapon skill-up: debounced, and cheap when nothing moved.
        if ownershipTimer then ownershipTimer:Cancel() end
        ownershipTimer = C_Timer.NewTimer(2, function() ownershipTimer = nil; RefreshOwnership() end)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if arg1 == "player" then AT.RecordCraft(arg3) end
        -- A craft with the window open may have started a cooldown.
        if arg1 == "player" and scan.open then ScheduleScan() end
        -- The Salt Shaker used (#460): its spell is the third argument.
        if arg1 == "player" and ITEM_SPELLS[tonumber(arg3) or 0] then QueueItemRead() end
    elseif event == "BAG_UPDATE_COOLDOWN" or event == "BAG_UPDATE_DELAYED" then
        -- A cooldown started or ended, or the Shaker moved in or out (#460).
        QueueItemRead()
    elseif event == "SPELL_DATA_LOAD_RESULT" then
        OnSpellData(arg1, arg2)
    elseif event == "SPELL_TEXT_UPDATE" then
        OnSpellText(arg1)
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- An item the open pane asked for (its own, or a reagent's name).
        local id = tonumber(arg1)
        if id and AT.isActive and AT.selected and (itemInfoAsked[id] or itemRequested[id]) then
            AT.RequestRefresh()
        end
    end
end)
for _, ev in ipairs({ "PLAYER_LOGIN", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE",
                      "TRADE_SKILL_DATA_SOURCE_CHANGED", "TRADE_SKILL_DATA_SOURCE_CHANGING",
                      "TRADE_SKILL_CLOSE", "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED",
                      "SPELL_DATA_LOAD_RESULT", "SPELL_TEXT_UPDATE", "GET_ITEM_INFO_RECEIVED",
                      "BAG_UPDATE_COOLDOWN", "BAG_UPDATE_DELAYED" }) do
    frame:RegisterEvent(ev)
end
-- The player's casts only: registered for every unit, each party, raid and
-- nameplate cast would wake this in combat.
if frame.RegisterUnitEvent then
    frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
else
    frame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
end

-- Loaded on demand from the core's PLAYER_LOGIN handler, so PLAYER_LOGIN will
-- not fire for us again.
if IsLoggedIn() then
    C_Timer.After(1, BootstrapPlugin)
end
