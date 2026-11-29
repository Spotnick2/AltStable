------------------------------------------------------------
-- test_warband_variants.lua - random-suffix copies in the Warband tab (#578)
--
-- The ID maps count every copy of an item and every reader of them stays as
-- it was. Pinned here:
--   * the key: the item ID and its bonus IDs (a Forever suffix is a bonus ID,
--     Scanner.lua's measured note), nothing that differs between copies of one
--     suffix; no bonus ID is plain; an unreadable link is unknown, never plain;
--   * the reads: bags, bank and mail keep `<section>V` beside the ID map, and an
--     incomplete read stores unknown detail without a new stamp;
--   * the detail is handed out only while the section's stamp and ID map are
--     the ones it was read against (an older version's write voids it);
--   * the sync: |bv= |kv= |mv= at the end, sent only when known; an older
--     client's first matches are unchanged; the detail follows its section's
--     decision; a relay through an older client keeps our own detail only when
--     the stamp and map are ours; bad detail is unknown for that section only;
--   * the grid: a cell per suffix with its own name, tooltip string, link and
--     holders; the plain remainder per section; focus by the base id; the
--     variant name arriving after a cache miss; a fallback hover redrawn.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. (detail and ("  -- " .. tostring(detail)) or "")) end
end
local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("Theme.lua")
dofile("Skin.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
dofile("tests/libmailbox.lua")
LoadMailbox()
dofile("Plugins/Warband/WarbandTabs.lua")
dofile("ItemActions.lua")
dofile("Plugins/Warband/AltStableWarband.lua")
WoW.flushTimers()

local plugin
for _, p in ipairs(AltStable.plugins or {}) do if p.id == "warband" then plugin = p end end
assert(plugin, "the Warband plugin registers")
local T, wb = plugin._test, plugin._wb

local ME = UnitGUID("player")
local AXE, LINEN = 1000, 2589
local HEALING, AGILITY = "1000:12745", "1000:12746"
local HEALING_STRING = "item:1000::::::::::::1:12745"
local function link(id, tail, name) return "|cff1eff00|Hitem:" .. id .. (tail or "") .. "|h[" .. (name or "x") .. "]|h|r" end
local PLAIN_AXE   = link(AXE, "::::::::10:1482", "Scalping Tomahawk")
local HEALING_AXE = link(AXE, "::::::::10:1482:::1:12745", "Scalping Tomahawk of Healing")
local AGILITY_AXE = link(AXE, "::::::::10:1482:::1:12746", "Scalping Tomahawk of Agility")
local function slot(id, n, l) return { itemID = id, stackCount = n, hyperlink = l } end
local function count(t) local n = 0; for _ in pairs(t or {}) do n = n + 1 end return n end

local function reset()
    WoW.reset()
    WoW.items[AXE] = { name = "Scalping Tomahawk", classID = 2, quality = 2, icon = 1 }
    WoW.items[LINEN] = { name = "Linen Cloth", classID = 7, quality = 1, icon = 2 }
    AltStableDB = { [ME] = { guid = ME, name = "Kaleid", class = "MAGE", realm = "PvE" } }
    AltStableWarbandDB = {}
    AltStableConfig = { warbandScope = "warband", warbandRuleset = "all", warbandFaction = "both" }
    T.NewSession()
end

------------------------------------------------------------
-- The key
------------------------------------------------------------
reset()
local k, readable = T.VariantKey("|cff1eff00|Hitem:14094::::::::10:1482:::1:12745|h[Beaded Wraps of the Sorcerer]|h|r")
eq("the measured suffixed link's key is its id and bonus", k, "14094:12745")
eq("  and it was readable", readable, true)
k, readable = T.VariantKey(link(LINEN, "::::::::60"))
check("a link with no bonus ID is plain and readable", k == nil and readable == true)
k, readable = T.VariantKey("item:139:::::::::::75")
check("context only is plain", k == nil and readable == true)
eq("two bonuses, in the link's order", (T.VariantKey("item:5::::::::1:2:::2:100:200")), "5:100:200")
eq("modifiers and context are left out", (T.VariantKey("item:14094::::::::10:1482::5:1:12745:1:28:60")), "14094:12745")
k, readable = T.VariantKey(nil)
check("no link is unreadable, not plain", k == nil and readable == false)
k, readable = T.VariantKey("item:5::::::::::::1:abc")
check("a malformed bonus is unreadable", k == nil and readable == false)
do
    local realSecret = AltStable.API.IsSecretValue
    AltStable.API.IsSecretValue = function(v) return v == HEALING_AXE end
    k, readable = T.VariantKey(HEALING_AXE)
    check("a secret link is unreadable", k == nil and readable == false)
    AltStable.API.IsSecretValue = realSecret
end
eq("the item string the client resolves: the measured layout, level and spec blank",
   T.VariantItemString("14094:12745"), "item:14094::::::::::::1:12745")
eq("  two bonuses", T.VariantItemString("5:100:200"), "item:5::::::::::::2:100:200")

------------------------------------------------------------
-- Reading the bags and the bank
------------------------------------------------------------
reset()
WoW.containers = { [0] = { size = 3, slot(AXE, 1, PLAIN_AXE), slot(AXE, 1, HEALING_AXE),
                           slot(LINEN, 5, link(LINEN, "::::::::10:1482")) } }
T.ScanBags()
local db = AltStableWarbandDB[ME]
eq("the ID map counts every copy", db.bags[AXE], 2)
local v = T.VariantsOf(db, "bags")
eq("the suffixed copy is kept by its key", v and v[HEALING], 1)
eq("  and nothing else is", count(v), 1)
local stamp = db.bagsStamp

WoW.now = WoW.now + 10
T.ScanBags()
eq("an unchanged read is not recorded again", db.bagsStamp, stamp)

-- A record from before this version: the same map, no detail. The first read
-- stores the detail (one write).
db.bagsV, db.bagsVOf = nil, nil
WoW.now = WoW.now + 10
T.ScanBags()
check("the first read after the update stores the detail", T.VariantsOf(db, "bags") ~= nil)
eq("  with a write", db.bagsStamp, WoW.now)
stamp = db.bagsStamp

-- A link it can't read: the counts stand, the detail is unknown, no new stamp,
-- and nothing about the suffix is sent.
WoW.containers[0][3].hyperlink = nil
WoW.now = WoW.now + 10
T.ScanBags()
eq("an unreadable link keeps the counts", db.bags[LINEN], 5)
eq("  makes the detail unknown", T.VariantsOf(db, "bags"), nil)
eq("  without a new stamp", db.bagsStamp, stamp)
check("  and sends no |bv=", not T.SerializePlayer(ME):find("|bv=", 1, true))
WoW.containers[0][3].hyperlink = link(LINEN, "::::::::10:1482")
WoW.now = WoW.now + 10
T.ScanBags()
eq("the next complete read stores it again", T.VariantsOf(db, "bags") and T.VariantsOf(db, "bags")[HEALING], 1)
check("  and sends it", T.SerializePlayer(ME):find("|bv=" .. HEALING .. ",1", 1, true) ~= nil)
do
    local realSecret = AltStable.API.IsSecretValue
    AltStable.API.IsSecretValue = function(x) return x == HEALING_AXE end
    WoW.now = WoW.now + 10
    T.ScanBags()
    eq("a secret link makes the detail unknown too", T.VariantsOf(db, "bags"), nil)
    AltStable.API.IsSecretValue = realSecret
    T.ScanBags()
end

-- One suffix swapped for another, the same counts: a change.
WoW.containers[0][2].hyperlink = AGILITY_AXE
WoW.now = WoW.now + 10
T.ScanBags()
v = T.VariantsOf(db, "bags")
check("a suffix swapped at equal counts is recorded", v and v[AGILITY] == 1 and v[HEALING] == nil)
eq("  with a new stamp", db.bagsStamp, WoW.now)
WoW.containers[0][2].hyperlink = HEALING_AXE
T.ScanBags()

-- The bank: both results of the read reach the record.
WoW.bankTabs = { 6 }
WoW.containers[6] = { size = 1, slot(AXE, 1, HEALING_AXE) }
T.OnBankOpened()
eq("the bank keeps its suffixed copy", T.VariantsOf(db, "bank") and T.VariantsOf(db, "bank")[HEALING], 1)
T.OnBankClosed()

------------------------------------------------------------
-- Mail
------------------------------------------------------------
local inbox = {}
GetInboxNumItems = function() return #inbox, #inbox end
GetInboxHeaderInfo = function(i)
    local m = inbox[i]
    if not m then return nil end
    return nil, nil, m.sender, "subject", 0, 0, 30, #m.items
end
GetInboxItem = function(i, a)
    local it = inbox[i] and inbox[i].items[a]
    if not it then return nil end
    return "item " .. it[1], it[1], 134400, it[2], 1, true, false
end
GetInboxItemLink = function(i, a)
    local it = inbox[i] and inbox[i].items[a]
    return it and it[3] or nil
end
inbox = { { sender = "Auction House", items = { { AXE, 1, HEALING_AXE }, { LINEN, 2, link(LINEN) } } } }
-- WoW.reset() cleared the event registry: the handlers, as the events call them.
T.OnMailShow(); T.OnMailInboxUpdate(); WoW.flushTimers()
eq("a mail attachment's suffix is kept", T.VariantsOf(db, "mail") and T.VariantsOf(db, "mail")[HEALING], 1)
check("  and sent with the mail fields", T.SerializePlayer(ME):find("|mv=" .. HEALING .. ",1", 1, true) ~= nil)
inbox[1].items[1][3] = AGILITY_AXE
WoW.now = WoW.now + 10
T.OnMailInboxUpdate(); WoW.flushTimers()
v = T.VariantsOf(db, "mail")
check("a suffix swapped mid-visit at equal counts is recorded", v and v[AGILITY] == 1 and v[HEALING] == nil)
AltStableConfig.warbandMail = false
check("mail off sends no |mv=", not T.SerializePlayer(ME):find("|mv=", 1, true))
AltStableConfig.warbandMail = nil
T.OnMailClosed(); WoW.flushTimers()

------------------------------------------------------------
-- Sync
------------------------------------------------------------
local blob = T.SerializePlayer(ME)
check("|bv= and |kv= come after everything", blob:find("|bv=", 1, true) > blob:find("|o=", 1, true)
      and blob:find("|kv=", 1, true) > blob:find("|bv=", 1, true), blob)

-- An older client reads every field it knows by its first match. Each must
-- read the same with the new fields as without them.
do
    local bare = blob:gsub("|[bkm]v=[^|]*", "")
    local rest, bareRest = blob:match("^v%d+|(.+)$"), bare:match("^v%d+|(.+)$")
    local same = true
    for _, pat in ipairs({ "s=(%d+)", "b=([^|]*)", "k=([^|]*)", "|mt=(%d+)", "|mm=(%d+)", "|m=([^|]*)",
                           "|ot=(%d+)", "|o=([^|]*)" }) do
        if rest:match(pat) ~= bareRest:match(pat) then same = false; print("    differs: " .. pat) end
    end
    for _, pat in ipairs({ "|kt=(%d+)|", "|bt=(%d+)|" }) do
        if ("|" .. rest .. "|"):match(pat) ~= ("|" .. bareRest .. "|"):match(pat) then same = false end
    end
    check("an older client's first matches read the same", same)
end

-- A round trip to another record.
local G = "Player-1-0000000G"
AltStableDB[G] = { guid = G, name = "Elegia", class = "PRIEST", realm = "PvE" }
T.DeserializePlayer(G, blob)
local g = AltStableWarbandDB[G]
eq("a round trip carries the bags' detail", T.VariantsOf(g, "bags") and T.VariantsOf(g, "bags")[HEALING], 1)
eq("  the bank's", T.VariantsOf(g, "bank") and T.VariantsOf(g, "bank")[HEALING], 1)
eq("  and the mail's", T.VariantsOf(g, "mail") and T.VariantsOf(g, "mail")[AGILITY], 1)

-- "Read, none" travels as an empty field.
do
    local saveV, saveOf = db.bankV, db.bankVOf
    db.bankV = {}; db.bankVOf = tostring(db.bankStamp) .. "|" .. T.EncodeMap(db.bank)
    local b2 = T.SerializePlayer(ME)
    check("known-none is an empty |kv=", ("|" .. b2 .. "|"):find("|kv=|", 1, true) ~= nil, b2)
    AltStableWarbandDB[G] = nil
    T.DeserializePlayer(G, b2)
    local gv = T.VariantsOf(AltStableWarbandDB[G], "bank")
    check("  received as none, not unknown", gv ~= nil and next(gv) == nil)
    db.bankV, db.bankVOf = saveV, saveOf
end
check("unknown detail sends no field", (function()
    local saveV = db.bankV; db.bankV = nil
    local b3 = T.SerializePlayer(ME); db.bankV = saveV
    return not b3:find("|kv=", 1, true)
end)())

-- Absent detail (a relay through an older client).
AltStableWarbandDB[G] = nil
T.DeserializePlayer(G, blob)
local bare = blob:gsub("|[bkm]v=[^|]*", "")
T.DeserializePlayer(G, bare)
eq("our own record back unchanged without detail keeps the detail",
   T.VariantsOf(AltStableWarbandDB[G], "bags") and T.VariantsOf(AltStableWarbandDB[G], "bags")[HEALING], 1)
local newer = bare:gsub("|bt=(%d+)", function(n) return "|bt=" .. (tonumber(n) + 50) end)
T.DeserializePlayer(G, newer)
eq("a newer section without detail is unknown", T.VariantsOf(AltStableWarbandDB[G], "bags"), nil)
eq("  the bank's detail unaffected", T.VariantsOf(AltStableWarbandDB[G], "bank")
   and T.VariantsOf(AltStableWarbandDB[G], "bank")[HEALING], 1)

-- A held newer section keeps its detail against an older one's.
AltStableWarbandDB[G] = nil
T.DeserializePlayer(G, blob)
local older = blob:gsub("|bt=(%d+)", function(n) return "|bt=" .. (tonumber(n) - 50) end)
                  :gsub("|bv=[^|]*", "|bv=" .. AGILITY .. ",1")
T.DeserializePlayer(G, older)
v = T.VariantsOf(AltStableWarbandDB[G], "bags")
check("a held newer section keeps its own detail", v and v[HEALING] == 1 and v[AGILITY] == nil)

-- Bad detail drops that section's detail only.
local function withBags(field)
    AltStableWarbandDB[G] = nil
    T.DeserializePlayer(G, (blob:gsub("|bv=[^|]*", "|bv=" .. field)))
    return AltStableWarbandDB[G]
end
for _, bad in ipairs({ "1000:012745,1", HEALING .. ",5", HEALING .. ",1;" .. HEALING .. ",1", "1000,1",
                       "1000:--,1", "1000::12745,1", HEALING .. ",0", HEALING,
                       ";", HEALING .. ",1;", ";" .. HEALING .. ",1", HEALING .. ",1;;" .. AGILITY .. ",1" }) do
    local r = withBags(bad)
    check("bad detail '" .. bad .. "' is unknown", T.VariantsOf(r, "bags") == nil)
    check("  the bags still arrive", r and r.bags and r.bags[AXE] == 2)
    check("  the bank's detail unaffected", T.VariantsOf(r, "bank") ~= nil)
end
eq("the parser takes a valid key", T.ParseVariants("14094:12745,1", { [14094] = 1 })["14094:12745"], 1)

------------------------------------------------------------
-- An older version's writes void the detail
------------------------------------------------------------
do
    local r = { bank = { [AXE] = 1 }, bankStamp = 95, bankV = { [HEALING] = 1 }, bankVOf = "95|" .. AXE .. ",1" }
    check("detail read against this stamp and map is handed out", T.VariantsOf(r, "bank") ~= nil)
    r.bank = {}
    eq("emptied at the same stamp: void", T.VariantsOf(r, "bank"), nil)
    r = { bank = {}, bankStamp = 95, bankV = {}, bankVOf = "95|" }
    r.bank = { [AXE] = 1 }
    eq("an axe added to a known-empty bank at the same stamp: void", T.VariantsOf(r, "bank"), nil)
    r = { bank = { [AXE] = 1 }, bankStamp = 95, bankV = { [HEALING] = 1 }, bankVOf = "95|" .. AXE .. ",1" }
    r.bankStamp = 120
    eq("confirmed at a newer stamp with the same counts: void", T.VariantsOf(r, "bank"), nil)
    AltStableWarbandDB[G] = r
    check("  and not sent", not T.SerializePlayer(G):find("|kv=", 1, true))
end

------------------------------------------------------------
-- The grid
------------------------------------------------------------
reset()
WoW.containers = { [0] = { size = 2, slot(AXE, 1, PLAIN_AXE), slot(AXE, 1, HEALING_AXE) } }
T.ScanBags()
WoW.bankTabs = { 6 }
WoW.containers[6] = { size = 1, slot(AXE, 1, HEALING_AXE) }
T.OnBankOpened(); T.OnBankClosed()
local agg = T.gather()
local plain, healing
for _, a in pairs(agg) do
    if a.id == AXE and a.key == nil then plain = a end
    if a.key == HEALING then healing = a end
end
eq("the plain copy is a cell", plain and plain.total, 1)
eq("  its holder in the bags only", plain and plain.holders[1].bags, 1)
eq("  and none in the bank", plain and plain.holders[1].bank, 0)
eq("the suffixed copies are another cell", healing and healing.total, 2)
check("  one in the bags, one in the bank",
      healing and healing.holders[1].bags == 1 and healing.holders[1].bank == 1)

WoW.itemStrings[HEALING_STRING] = { name = "Scalping Tomahawk of Healing", quality = 2 }
local entries = T.BuildEntries(agg)
eq("the suffixed cell is named by its own item string", entries[2] and entries[2].name, "Scalping Tomahawk of Healing")
eq("  after the plain one", entries[1] and entries[1].name, "Scalping Tomahawk")
eq("  and carries the string", entries[2] and entries[2].itemString, HEALING_STRING)

-- Focus from Find an item: a holder of suffixed copies only still has the item.
reset()
WoW.containers = { [0] = { size = 1, slot(AXE, 1, HEALING_AXE) } }
T.ScanBags()
wb.focus = { guid = ME, itemID = AXE }
check("focus holds for a holder of suffixed copies only", T.FocusStillValid(T.gather({ only = ME })))
wb.focus = { guid = ME, itemID = LINEN }
check("  and not for an item nobody holds", not T.FocusStillValid(T.gather({ only = ME })))
wb.focus = nil

-- The panel: the name arriving late, the hover, the click.
reset()
WoW.containers = { [0] = { size = 2, slot(AXE, 1, PLAIN_AXE), slot(AXE, 1, HEALING_AXE) } }
T.ScanBags()
WoW.itemStrings[HEALING_STRING] = { miss = true }   -- the client hasn't answered for the string
-- One tab holding weapons and cloth, so both cells are on the page shown.
AltStableConfig.warbandTabs = { { name = "All", icon = "x", cats = {
    [AltStableWarbandModel.CategoryOf(2)] = true, [AltStableWarbandModel.CategoryOf(7)] = true } } }
AltStableConfig.warbandTab = 1
local main = CreateFrame("Frame")
wb.Activate(main)
wb.Refresh()
local function itemInfoArrives(id)
    local frame = T.EventFrame()
    frame:GetScript("OnEvent")(frame, "GET_ITEM_INFO_RECEIVED", id, true)
    WoW.flushTimers()   -- the 0.2 s batch, which asks for a redraw...
    WoW.flushTimers()   -- ...on the next frame
end
local function cellFor(key)
    for _, c in ipairs(wb.cells) do
        if c:IsShown() and c.entry and c.entry.id == AXE and c.entry.key == key then return c end
    end
end
local cell = cellFor(HEALING)
check("the suffixed copy has its own cell", cell ~= nil)
check("the plain copy too", cellFor(nil) ~= nil)
eq("  the client hasn't answered for the string yet: the base name meanwhile",
   cell and cell.itemName, "Scalping Tomahawk")
-- The base name is cached, so only the variant's miss asked about the id.
WoW.itemStrings[HEALING_STRING] = { name = "Scalping Tomahawk of Healing" }
itemInfoArrives(AXE)
cell = cellFor(HEALING)
eq("its info arriving names the cell", cell and cell.itemName, "Scalping Tomahawk of Healing")

if cell then
    -- The click (Shift): the client's own link for the string; nothing on a miss.
    local uiHidden = AltStable.IsGameUIHidden
    AltStable.IsGameUIHidden = function() return false end
    WoW.chatBox, WoW.chatActive, WoW.keys = nil, nil, { shift = true }
    cell:GetScript("OnClick")(cell, "LeftButton")
    local handed = WoW.chatBox and WoW.chatBox.inserted or {}
    check("a Shift-click links the suffix", handed[1] ~= nil and handed[1]:find(HEALING_STRING, 1, true) ~= nil,
          tostring(handed[1]))
    WoW.itemStrings[HEALING_STRING] = { miss = true }
    cell:GetScript("OnClick")(cell, "LeftButton")
    eq("  and nothing on a miss, never the base item's", #handed, 1)
    AltStable.Items.Close()
    WoW.itemStrings[HEALING_STRING] = { name = "Scalping Tomahawk of Healing" }
    WoW.keys = {}
    AltStable.IsGameUIHidden = uiHidden

    -- The hover: the suffixed string, and a fallback redrawn when the item's
    -- info arrives, even with nothing pending.
    local drawn = {}
    local realSet = GameTooltip.SetHyperlink
    GameTooltip.SetHyperlink = function(self, l, ...) drawn[#drawn + 1] = l; return realSet(self, l, ...) end
    cell:GetScript("OnEnter")(cell)
    eq("the hover draws the suffixed string", drawn[1], HEALING_STRING)
    check("  the stub draws no lines: the fallback", wb.hoverFallback == true)
    itemInfoArrives(AXE)
    eq("  the item's info arriving draws it again", #drawn, 2)
    GameTooltip.SetHyperlink = realSet
    cell:GetScript("OnLeave")(cell)

    -- A pooled cell that now holds another suffix of the same item is another
    -- item: its tooltip goes.
    cell:GetScript("OnEnter")(cell)
    local healingEntry = cell.entry
    cell.entry = { id = AXE, key = AGILITY, itemString = T.VariantItemString(AGILITY), total = 1, holders = {} }
    T.ReconcileHover()
    eq("another suffix under the mouse drops the tooltip", wb.hoverEntry, nil)
    cell.entry = healingEntry
end
wb.Deactivate(main)

print(("test_warband_variants: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
