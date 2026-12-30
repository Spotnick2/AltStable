------------------------------------------------------------
-- test_professions.lua - the Professions plugin (#14)
--
-- The stubs model what 1.60.1.70124 measured: C_TradeSkillUI answers for the
-- LAST profession shown, also after its window closed, so a scan that reads
-- after TRADE_SKILL_CLOSE files the wrong list - and nothing here would notice
-- unless the stub kept answering. GetAllProfessionTradeSkillLines lists every
-- line; ownership is GetProfessions, which returns seven values. A ready
-- cooldown comes back nil, and a spell the client lacks has no name.
--
-- The sync cases go through Core's real SerializeFullDB / DeserializeFullDB /
-- ReceiveCharacter, not the plugin's helpers alone: the AltTracker plugin's two
-- sync bugs (a watermark reset on every login, and recipes lost after one relay
-- hop) lived in how the plugin met the core, which helper-level tests bypass -
-- and so did the colon in a cooldown key that cut Core's key:value lines.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
dofile("Libs/LibStub/LibStub.lua")
dofile("tests/fakerecipes.lua")   -- the recipes, as LibForeverRecipes-1.0 serves them (#697)
dofile("Libs/LibDeflate/LibDeflate.lua")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. (detail and ("  -- " .. detail) or "")) end
end
local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

AltStable = {}
AltStableDB = {}
AltStableConfig = {}
dofile("Compat.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
-- The grid's columns: the plugin takes its labels and skill fields from them.
dofile("Reputations.lua")
dofile("Columns.lua")
-- The core's cooldown rules, which the item read leans on (#653), as the TOC
-- loads them before any plugin.
dofile("Cooldowns.lua")
local Core = AltStable._test

-- A small, fixed catalogue instead of the generated file, so the numbers here
-- do not move when Wowhead does. Shapes as RecipeData.lua writes them.
AltStableRecipeData = { source = "test", recipes = {
    [2329] = { skill = { 171 }, learn = 1,   colors = { 1, 55, 75, 95 }, makes = 2454, src = { 6 },
               reagents = { 2449, 1, 765, 1, 3371, 1 } },
    [2330] = { skill = { 171 }, learn = 15,  colors = { 15, 60, 80, 100 }, makes = 118, src = { 6 } },
    [2331] = { skill = { 171 }, learn = 50,  colors = { 50, 80, 100, 120 }, makes = 2455, src = { 2 },
               reagents = { 785, 2, 3371, 1 } },
    [2332] = { skill = { 171 }, learn = 125, colors = { 125, 150, 170, 190 }, makes = 2456, src = { 5, 6 },
               favor = 90 },                                     -- a quartermaster's, for Favor (#270)
    [2333] = { skill = { 171 } },                                -- requirement unknown (9999 on Wowhead)
    [3100] = { skill = { 164 }, learn = 1,   makes = 2862, src = { 6 } },
    [3101] = { skill = { 164 }, learn = 30,  makes = 2863 },     -- source unknown
    [7000] = { skill = { 165, 197 }, learn = 40, makes = 5000, src = { 4 } },
} }
-- The station and tool names the generator writes (RecipeNames.lua): none here.
AltStableRecipeNames = { stations = {}, tools = {} }

AltStable.plugins = {}
dofile("ItemActions.lua")
dofile("Plugins/Professions/AltStableProfessions.lua")
WoW.flushTimers()

local plugin
for _, p in ipairs(AltStable.plugins or {}) do if p.id == "professions" then plugin = p end end
check("the plugin registers itself with the core", plugin ~= nil)
if not plugin then
    print(("test_professions: %d passed, %d failed"):format(passed, failed + 1)); os.exit(1)
end
local T = plugin._test
local AT = plugin._at
-- Captured now: WoW.reset() between sections clears the registry, and the hook
-- is installed once, at bootstrap - before the tab is ever opened.
local ttCalls = WoW.tooltipPostCalls[Enum.TooltipDataType.Item]
check("the item-tooltip hook is installed at bootstrap", ttCalls ~= nil and #ttCalls == 1)
-- The plugin's event frame, captured now for the same reason (#269 calls it
-- with GET_ITEM_INFO_RECEIVED).
local eventFrame
for _, w in ipairs(WoW.frames) do
    if w._events and w._events.GET_ITEM_INFO_RECEIVED and w._events.TRADE_SKILL_SHOW then eventFrame = w end
end
check("the plugin listens for items it asked the client to load (#269)", eventFrame ~= nil)

local listed = false
for _, p in ipairs(AltStable.LOD_PLUGINS) do if p.key == "professions" and p.addon == "AltStableProfessions" then listed = true end end
check("the core lists it among the load-on-demand plugins", listed)

-- Every profession is tied to a grid column: its label is the cd_ prefix the
-- grid tooltip reads, and its field is the skill the unscanned alts show with.
for _, p in ipairs(T.PROFESSIONS) do
    check(p.label .. " has a grid column to take its skill field from", p.field ~= nil)
end

local ME = WoW.player.guid
local function fresh()
    WoW.reset()
    WoW.now = 1700000000
    AltStableDB = { [ME] = { guid = ME, name = "Me", class = "MAGE", level = 60, lastUpdate = 1, scannedHere = true } }
    AltStableProfessionsDB = {}
    AltStableProfessionsReagents = {}
    T.ResetState()
    T.scan.open, T.scan.gen, T.scan.retries = false, T.scan.gen + 1, 0
    T.scan.reagentsLine = nil
    for k in pairs(T.names) do T.names[k] = nil end
    for k in pairs(T.requested) do T.requested[k] = nil end
end
local function setAlchemy(recipes, rank)
    WoW.professions = { { name = "Alchemy", rank = rank or 60, max = 75, line = 171 } }
    WoW.tradeSkill.line, WoW.tradeSkill.rank, WoW.tradeSkill.max = 171, rank or 60, 75
    WoW.tradeSkill.recipes = recipes
end
local function count(set) local n = 0 for _ in pairs(set or {}) do n = n + 1 end return n end

------------------------------------------------------------
-- Ownership: GetProfessions, not the everything-list
------------------------------------------------------------

fresh()
WoW.professions = { { name = "Alchemy", rank = 60, max = 75, line = 171 } }
T.RefreshOwnership()
local e = AltStableProfessionsDB[ME]
check("an owned profession gets an entry", e and e.profs[171] ~= nil)
eq("  with its skill", e and e.profs[171] and e.profs[171].rank, 60)
eq("  and nothing claimed about its recipes yet", e and e.profs[171] and e.profs[171].full, nil)
check("the every-line list is NOT ownership (no Blacksmithing entry)", e and e.profs[164] == nil)
eq("an owner whose window was never opened reads as unscanned", T.Owners(171)[1] and T.Owners(171)[1].state, "unscanned")
check("the first read stamps a snapshot", e and e.stamp ~= nil)

-- All seven returns are read: a profession in the seventh slot is still seen.
fresh()
WoW.professions = { false, false, false, false, false, false, { name = "Cooking", rank = 10, max = 75, line = 185 } }
T.RefreshOwnership()
check("a profession in GetProfessions' seventh return is seen",
      AltStableProfessionsDB[ME] and AltStableProfessionsDB[ME].profs[185] ~= nil)

-- Losing one: two reads in the same second do not confirm it (login can land
-- the timer and the SKILL_LINES_CHANGED debounce together); a read LOSS_CONFIRM
-- seconds later that agrees does.
fresh()
WoW.professions = { { name = "Alchemy", rank = 60, max = 75, line = 171 }, { name = "Cooking", rank = 20, max = 75, line = 185 } }
T.RefreshOwnership()
AltStableProfessionsDB[ME].profs[171].known = { [2329] = true }
AltStableProfessionsDB[ME].profs[171].full = 1
AltStableDB[ME]["cd_Alchemy@Transmute"] = WoW.now + 3600
WoW.professions = {}
T.RefreshOwnership()
T.RefreshOwnership()
check("two empty answers in the same second prune nothing", AltStableProfessionsDB[ME].profs[171] ~= nil)
WoW.now = WoW.now + 6
local heldRefresh, sheetRefreshes = AltStable.RefreshSheet, 0
AltStable.RefreshSheet = function() sheetRefreshes = sheetRefreshes + 1 end
T.RefreshOwnership()
AltStable.RefreshSheet = heldRefresh
check("an empty answer confirmed seconds later prunes", AltStableProfessionsDB[ME].profs[171] == nil)
eq("  and takes the cooldowns with it", AltStableDB[ME]["cd_Alchemy@Transmute"], nil)
check("  redrawing the sheet's Cooldowns view (#543)", sheetRefreshes >= 1, tostring(sheetRefreshes))
check("  leaving an explicit 'has none' snapshot", next(AltStableProfessionsDB[ME].profs) == nil)

-- A PARTIAL answer (one line missing) is held back the same way.
fresh()
WoW.professions = { { name = "Alchemy", rank = 60, max = 75, line = 171 }, { name = "Cooking", rank = 20, max = 75, line = 185 } }
T.RefreshOwnership()
WoW.professions = { { name = "Cooking", rank = 20, max = 75, line = 185 } }
T.RefreshOwnership()
check("a line missing from one answer is not pruned at once", AltStableProfessionsDB[ME].profs[171] ~= nil)
WoW.professions = { { name = "Alchemy", rank = 60, max = 75, line = 171 }, { name = "Cooking", rank = 20, max = 75, line = 185 } }
WoW.now = WoW.now + 6
T.RefreshOwnership()
check("  and survives when the next answer has it again", AltStableProfessionsDB[ME].profs[171] ~= nil)

------------------------------------------------------------
-- The scan: bounded by SHOW ... CLOSE
------------------------------------------------------------

fresh()
setAlchemy({ [2329] = { name = "Elixir of Minor Strength", learned = true },
             -- 99030: not in RecipeData (a recipe newer than the data) files under its name (#545).
             [99030] = { name = "Minor Healing Potion", learned = true, cooldown = 7200 },
             [2331] = { name = "Elixir of Lesser Agility", learned = false } })
local heldRefresh2, scanRefreshes = AltStable.RefreshSheet, 0
AltStable.RefreshSheet = function() scanRefreshes = scanRefreshes + 1 end
T.OnShow()
WoW.flushTimers()
AltStable.RefreshSheet = heldRefresh2
check("a cooldown found by a scan redraws the sheet's Cooldowns view (#543)", scanRefreshes >= 1)
e = AltStableProfessionsDB[ME]
check("an open window is scanned", e and e.profs[171] ~= nil)
eq("  learned recipes are recorded", e and count(e.profs[171].known), 2)
check("  unlearned ones are not", e and not e.profs[171].known[2331])
check("  and the list is marked complete", e and e.profs[171].full ~= nil)
eq("  skill comes from the open window", e and e.profs[171].rank, 60)
eq("the character is touched so it syncs", AltStableDB[ME].lastUpdate, WoW.now)
eq("a cooldown lands on the core record as cd_<Profession>@<label>",
   AltStableDB[ME]["cd_Alchemy@Minor Healing Potion"], WoW.now + 7200)

-- A window showing a profession this character does not have.
fresh()
setAlchemy({ [2329] = { name = "A", learned = false } })
WoW.professions = {}
T.OnShow()
WoW.flushTimers()
check("a profession the character does not own is never filed as a scan",
      AltStableProfessionsDB[ME] == nil or AltStableProfessionsDB[ME].profs[171] == nil)

-- Closing before the delayed scan runs: the client still answers for Alchemy,
-- but whatever it says now is not a window we are looking at.
fresh()
setAlchemy({ [2329] = { name = "A", learned = true } })
T.OnShow()
T.OnClose()
WoW.flushTimers()
check("a scan scheduled before CLOSE does not run after it", AltStableProfessionsDB[ME] == nil
      or AltStableProfessionsDB[ME].profs[171] == nil)
local _, why = T.Candidate()
eq("  and a candidate read with the window shut is refused", why, "closed")

fresh()
setAlchemy({ [2329] = { name = "A", learned = true } })
T.OnShow()
T.OnChanging()
WoW.flushTimers()
check("a source change cancels the pending scan", AltStableProfessionsDB[ME] == nil
      or AltStableProfessionsDB[ME].profs[171] == nil)

-- A recipe whose info does not come back abandons the whole candidate.
fresh()
AltStableProfessionsDB[ME] = { stamp = 5, profs = { [171] = { rank = 60, max = 75, full = 4, known = { [2329] = true, [2330] = true } } } }
setAlchemy({ [2329] = { name = "A", learned = true }, [2330] = { name = "B", learned = true },
             [2331] = { name = "C", learned = false } })
WoW.tradeSkill.nilInfo[2330] = true
T.OnShow()
for _ = 1, 6 do WoW.flushTimers() end
check("an incomplete read leaves the stored list untouched",
      AltStableProfessionsDB[ME].profs[171].known[2330] == true)
eq("  and the stamp does not move", AltStableProfessionsDB[ME].stamp, 5)
eq("  it retries a bounded number of times", T.scan.retries, 3)

fresh()
setAlchemy({ [2329] = { name = "A", learned = true } })
WoW.tradeSkill.linked = true
T.OnShow()
WoW.flushTimers()
check("a linked profession is not scanned", AltStableProfessionsDB[ME] == nil
      or AltStableProfessionsDB[ME].profs[171] == nil)

fresh()
setAlchemy({ [2329] = { name = "A", learned = true } })
T.OnShow(); WoW.flushTimers()
local s1 = AltStableProfessionsDB[ME].stamp
WoW.now = WoW.now + 100
T.OnShow(); WoW.flushTimers()
eq("an unchanged rescan keeps the stamp", AltStableProfessionsDB[ME].stamp, s1)
eq("  but records that it verified again", AltStableProfessionsDB[ME].profs[171].full, WoW.now)

------------------------------------------------------------
-- NEW_RECIPE_LEARNED: a positive fact, not a complete list
------------------------------------------------------------

fresh()
-- 8800001 is in no data file: only the client can place it, and the client
-- names the CHILD line (2938), with Blacksmithing (164) as its parent.
WoW.recipeLines = { [8800001] = 164 }
T.OnRecipeLearned(8800001)
e = AltStableProfessionsDB[ME]
check("a recipe learned with the window shut is recorded", e and e.profs[164] and e.profs[164].known[8800001])
check("  resolved through the PARENT line (the client names the child)", e and e.profs[2938] == nil)
eq("  and the profession is partial, not complete", e and e.profs[164] and e.profs[164].full, nil)
eq("  which the read model calls partial", T.Owners(164)[1] and T.Owners(164)[1].state, "partial")
T.OnRecipeLearned(3101)
check("the data places a recipe the client does not", e.profs[164].known[3101])
T.OnRecipeLearned(999999)
check("an unresolvable recipe is not filed anywhere", e.profs[999999] == nil)

------------------------------------------------------------
-- Stamps: strictly increasing per character
------------------------------------------------------------

fresh()
setAlchemy({ [2329] = { name = "A", learned = true } })
T.OnShow(); WoW.flushTimers()
local first = AltStableProfessionsDB[ME].stamp
T.OnRecipeLearned(2330)   -- same second
check("two changes in one second get two stamps", AltStableProfessionsDB[ME].stamp > first,
      tostring(AltStableProfessionsDB[ME].stamp) .. " vs " .. tostring(first))

------------------------------------------------------------
-- Cooldowns: labels, grouping, readiness
------------------------------------------------------------

eq("a transmute files under 'Transmute'", T.CooldownLabel("Transmute: Arcanite"), "Transmute")
eq("a plain name files under itself", T.CooldownLabel("Mooncloth"), "Mooncloth")
check("no label carries a colon", not (T.CooldownLabel("A: B: C") or ""):find(":", 1, true))

-- Transmutes share one cooldown in game: one field here, not one per recipe.
fresh()
setAlchemy({ [11479] = { name = "Transmute: Iron to Gold", learned = true, cooldown = 7200 },
             [17187] = { name = "Transmute: Arcanite", learned = true, cooldown = 7200 } })
T.OnShow(); WoW.flushTimers()
local cdKeys = {}
for k in pairs(AltStableDB[ME]) do if k:find("^cd_") then cdKeys[#cdKeys + 1] = k end end
eq("two transmutes on one cooldown make one field", #cdKeys, 1)
eq("  named for the shared cooldown", cdKeys[1], "cd_Alchemy@Transmute")

-- And it survives the wire: Core sends key:value lines.
local line = Core.SerializeChar(AltStableDB[ME])
local parsed = Core.DeserializeChar(line)
eq("the cooldown reads back as a number on a peer", parsed and tonumber(parsed["cd_Alchemy@Transmute"]), WoW.now + 7200)

-- Ready again: the client says nil (not 0) - the field keeps a past expiry.
WoW.now = WoW.now + 100
WoW.tradeSkill.recipes[11479].cooldown = nil
WoW.tradeSkill.recipes[17187].cooldown = nil
T.OnShow(); WoW.flushTimers()
eq("a cooldown the client reports as nil is ready: expiry set to now", AltStableDB[ME]["cd_Alchemy@Transmute"], WoW.now)

WoW.now = 5000
local char = {}
check("a new cooldown is a change", T.ApplyCooldowns(char, "Alchemy", { Transmute = 3600 }, { Transmute = true }))
eq("  written as an absolute expiry", char["cd_Alchemy@Transmute"], 8600)
check("a shift under a minute is jitter, not a change",
      not T.ApplyCooldowns(char, "Alchemy", { Transmute = 3570 }, { Transmute = true }))
check("known and not running is a change back to ready", T.ApplyCooldowns(char, "Alchemy", {}, { Transmute = true }))
eq("  keeping a past expiry so the grid says Ready", char["cd_Alchemy@Transmute"], 5000)
check("ready staying ready is no change", not T.ApplyCooldowns(char, "Alchemy", {}, { Transmute = true }))
check("a label no learned recipe files under any more is removed", T.ApplyCooldowns(char, "Alchemy", {}, {}))
eq("  gone", char["cd_Alchemy@Transmute"], nil)

-- A cooldown read that FAILS is not "ready": the field stays as it was, and
-- nothing is synced for it. The recipes still commit.
fresh()
setAlchemy({ [11479] = { name = "Transmute: Iron to Gold", learned = true, cooldown = 7200 } })
T.OnShow(); WoW.flushTimers()
local expiryBefore = AltStableDB[ME]["cd_Alchemy@Transmute"]
local realCooldown = C_TradeSkillUI.GetRecipeCooldown
C_TradeSkillUI.GetRecipeCooldown = function() error("boom") end
WoW.now = WoW.now + 60
AltStableDB[ME].lastUpdate = 1
WoW.tradeSkill.recipes[11480] = { name = "Transmute: Mithril to Truesilver", learned = true }
T.OnShow(); WoW.flushTimers()
eq("a failing cooldown read leaves the running cooldown alone", AltStableDB[ME]["cd_Alchemy@Transmute"], expiryBefore)
check("  while the recipes still commit", AltStableProfessionsDB[ME].profs[171].known[11480])
C_TradeSkillUI.GetRecipeCooldown = nil
WoW.tradeSkill.recipes[11481] = { name = "Transmute: Earth to Water", learned = true }
T.OnShow(); WoW.flushTimers()
eq("with no cooldown API at all, cooldowns are left alone", AltStableDB[ME]["cd_Alchemy@Transmute"], expiryBefore)
check("  and scanning still works", AltStableProfessionsDB[ME].profs[171].known[11481])
C_TradeSkillUI.GetRecipeCooldown = realCooldown

-- A cooldown alone reaches peers: the character is touched.
fresh()
setAlchemy({ [99030] = { name = "Minor Healing Potion", learned = true } })
T.OnShow(); WoW.flushTimers()
AltStableDB[ME].lastUpdate = 1
WoW.tradeSkill.recipes[99030].cooldown = 600
T.OnShow(); WoW.flushTimers()
eq("a cooldown-only change touches the character", AltStableDB[ME].lastUpdate, WoW.now)

-- The login toast: once for a cooldown that came up, not again weeks later.
dofile("Toasts.lua")
local toasted
AltStable.ShowAggregateToast = function(list) toasted = list end
AltStableConfig.toastsShown = {}
WoW.now = 1800000000
AltStableDB = { [ME] = { guid = ME, name = "Me", class = "MAGE",
                         ["cd_Alchemy@Transmute"] = WoW.now - 3600,
                         ["cd_Tailoring@Mooncloth"] = WoW.now - 8 * 86400 } }
toasted = nil
AltStable.ScanCooldowns()
eq("a cooldown ready an hour ago is toasted", toasted and #toasted, 1)
eq("  and only that one", toasted and toasted[1] and toasted[1].cdName, "Transmute")
toasted = nil
AltStable.ScanCooldowns()
eq("  once", toasted, nil)
WoW.now = WoW.now + 10 * 86400
AltStableConfig.toastsShown = {}   -- what the week-long shown-set has forgotten by then
toasted = nil
AltStable.ScanCooldowns()
eq("a cooldown that came up weeks ago is not toasted again at every login", toasted, nil)

------------------------------------------------------------
-- The Salt Shaker (#460): an item's cooldown, read from the bags
------------------------------------------------------------
do
    local KEY = "cd_Leatherworking@Salt Shaker"
    local realGetTime = GetTime
    local gt = 1000
    GetTime = function() return gt end
    -- A leatherworker by the plugin's own snapshot (line 165), no core rank.
    local function lw(count)
        fresh()
        gt = 1000
        WoW.professions = { { name = "Leatherworking", rank = 260, max = 300, line = 165 } }
        T.RefreshOwnership()
        WoW.items[15846] = { name = "Salt Shaker", count = count == nil and 1 or count }
    end

    -- Running: an absolute expiry, from the GetTime() clock.
    lw()
    AltStableDB[ME].lastUpdate = 1
    WoW.itemCooldowns[15846] = { 900, 400 }
    -- The sheet's tooltip is built at render: a changed read redraws it (Codex
    -- review of #464), an unchanged one doesn't.
    local sheetRedraws, realRefreshSheet = 0, AltStable.RefreshSheet
    AltStable.RefreshSheet = function(...)
        sheetRedraws = sheetRedraws + 1
        if realRefreshSheet then return realRefreshSheet(...) end
    end
    check("#460: a running Shaker is a change", T.ReadItemCooldowns())
    eq("  stored as an expiry: start + duration - GetTime()", AltStableDB[ME][KEY], WoW.now + 300)
    eq("  for a leatherworker known only to this plugin (no core rank)", AltStableDB[ME].prof_Leatherworking, nil)
    eq("  and the character is touched, so it syncs", AltStableDB[ME].lastUpdate, WoW.now)
    eq("  and the open sheet is redrawn, so its tooltip shows it", sheetRedraws, 1)
    gt = 1030
    check("a shift under a minute is no change", not T.ReadItemCooldowns())
    eq("  the expiry stays", AltStableDB[ME][KEY], WoW.now + 300)
    eq("  and the sheet is not redrawn", sheetRedraws, 1)
    AltStable.RefreshSheet = realRefreshSheet
    gt = 1000

    -- A Leatherworking window scan neither removes it nor calls it ready.
    WoW.tradeSkill.line, WoW.tradeSkill.rank, WoW.tradeSkill.max = 165, 260, 300
    WoW.tradeSkill.recipes = { [7000] = { name = "Rugged Leather Pants", learned = true } }
    T.OnShow(); WoW.flushTimers(); T.OnClose()
    check("  (the window was read)", AltStableProfessionsDB[ME].profs[165].known[7000])
    eq("a Leatherworking scan keeps the Shaker's exact expiry", AltStableDB[ME][KEY], WoW.now + 300)
    check("  ApplyCooldowns leaves it whole", not T.ApplyCooldowns(AltStableDB[ME], "Leatherworking", {}, {}))
    eq("  still", AltStableDB[ME][KEY], WoW.now + 300)
    check("the profession lost: ClearCooldowns takes it", T.ClearCooldowns(AltStableDB[ME], "Leatherworking"))
    eq("  gone", AltStableDB[ME][KEY], nil)

    -- Not running.
    lw()
    check("first seen and ready: a change", T.ReadItemCooldowns())
    eq("  written as now, so the grid says Ready", AltStableDB[ME][KEY], WoW.now)
    check("  ready again: no change", not T.ReadItemCooldowns())
    WoW.now = WoW.now + 100
    check("an expiry already past is kept as it is", not T.ReadItemCooldowns())
    eq("  (the toast keys on it)", AltStableDB[ME][KEY], WoW.now - 100)
    -- Read as not running while a held expiry is ahead (#653): kept, since at
    -- login the client can answer before it has loaded the cooldown.
    AltStableDB[ME][KEY] = WoW.now + 5000
    check("#653: a future expiry read as not running: kept", not T.ReadItemCooldowns())
    check("  read so again: still kept", not T.ReadItemCooldowns() and AltStableDB[ME][KEY] == WoW.now + 5000)
    AltStableDB[ME][KEY] = WoW.now + 255600 + 60
    check("  as far ahead as the Shaker's 71 h can run: kept", not T.ReadItemCooldowns())
    AltStableDB[ME][KEY] = WoW.now + 255600 + 61
    check("  further (the clock's wrap, #644): cut short", T.ReadItemCooldowns())
    eq("  to now", AltStableDB[ME][KEY], WoW.now)
    WoW.itemCooldowns[15846] = { 900, 400 }
    check("running again after a past expiry", T.ReadItemCooldowns())
    eq("  a new expiry", AltStableDB[ME][KEY], WoW.now + 300)
    AltStableDB[ME][KEY] = WoW.now - 30
    WoW.itemCooldowns[15846] = { gt - 380, 400 }
    check("running again within a minute of a past expiry is still a change", T.ReadItemCooldowns())
    eq("  (a past expiry is never jitter)", AltStableDB[ME][KEY], WoW.now + 20)

    -- Used before the PC restarted (#644): the start comes back wrapped, 2^32 ms
    -- ahead. The player's sheet said 50d 13h.
    lw()
    WoW.itemCooldowns[15846] = { gt - 2000 + 2 ^ 32 / 1000, 255600 }
    check("#644: a wrapped start is a change", T.ReadItemCooldowns())
    eq("  stored as the real expiry, not 49d 17h later", AltStableDB[ME][KEY], WoW.now + 253600)
    AltStableDB[ME][KEY] = WoW.now + 253600 + 2 ^ 32 / 1000
    check("  an expiry saved wrong is set right at the next read", T.ReadItemCooldowns())
    eq("  the real expiry", AltStableDB[ME][KEY], WoW.now + 253600)

    -- The readers: first that answers with plain numbers wins.
    local realC, realI, realS = C_Container.GetItemCooldown, C_Item.GetItemCooldown, C_Spell.GetItemCooldown
    lw()
    WoW.itemCooldowns[15846] = { 900, 400 }
    C_Container.GetItemCooldown = function() error("boom") end
    T.ReadItemCooldowns()
    eq("the first reader throws: the second answers", AltStableDB[ME][KEY], WoW.now + 300)
    lw()
    WoW.itemCooldowns[15846] = { 900, 400 }
    C_Container.GetItemCooldown = function() return nil end
    C_Item.GetItemCooldown = function() return WoW.secret(900), WoW.secret(400), true end
    T.ReadItemCooldowns()
    eq("nothing, then a secret: the struct reader answers", AltStableDB[ME][KEY], WoW.now + 300)
    lw()
    WoW.itemCooldowns[15846] = { 900, 400 }
    C_Container.GetItemCooldown = function() return -1, 400, 1 end
    C_Item.GetItemCooldown = nil
    T.ReadItemCooldowns()
    eq("a negative start is no answer; a missing reader is skipped", AltStableDB[ME][KEY], WoW.now + 300)
    AltStableDB[ME][KEY] = WoW.now + 77
    C_Spell.GetItemCooldown = function() error("x") end
    check("every reader failing changes nothing", not T.ReadItemCooldowns())
    eq("  the stored expiry stays", AltStableDB[ME][KEY], WoW.now + 77)
    C_Spell.GetItemCooldown = function() return { startTime = WoW.secret(1), duration = WoW.secret(2) } end
    check("  nor secrets", not T.ReadItemCooldowns())
    eq("  still", AltStableDB[ME][KEY], WoW.now + 77)
    C_Container.GetItemCooldown, C_Item.GetItemCooldown, C_Spell.GetItemCooldown = realC, realI, realS

    -- The bag count.
    local realCount = AltStable.API.GetItemCount
    lw()
    AltStableDB[ME][KEY] = WoW.now - 10
    AltStable.API.GetItemCount = function() return WoW.secret(1) end
    check("a count that can't be read changes nothing", not T.ReadItemCooldowns())
    eq("  not even an expired field", AltStableDB[ME][KEY], WoW.now - 10)
    AltStable.API.GetItemCount = function() error("no") end
    check("  nor a count read that fails", not T.ReadItemCooldowns())
    AltStable.API.GetItemCount = realCount
    lw(0)
    AltStableDB[ME][KEY] = WoW.now - 10
    check("the Shaker gone from the bags, its cooldown over: removed", T.ReadItemCooldowns())
    eq("  gone", AltStableDB[ME][KEY], nil)
    check("  and nothing is written while it is gone", not T.ReadItemCooldowns() and AltStableDB[ME][KEY] == nil)
    AltStableDB[ME][KEY] = WoW.now + 1000
    check("gone while still running: kept", not T.ReadItemCooldowns())
    eq("  the expiry stays", AltStableDB[ME][KEY], WoW.now + 1000)

    -- Who is a leatherworker.
    fresh()
    WoW.professions = { { name = "Alchemy", rank = 60, max = 75, line = 171 } }
    T.RefreshOwnership()
    WoW.items[15846] = { name = "Salt Shaker", count = 1 }
    check("not a leatherworker: nothing", not T.ReadItemCooldowns() and AltStableDB[ME][KEY] == nil)
    fresh()
    WoW.items[15846] = { name = "Salt Shaker", count = 1 }
    AltStableDB[ME].prof_Leatherworking = 260
    check("no snapshot yet: the core's rank counts", T.ReadItemCooldowns() and AltStableDB[ME][KEY] == WoW.now)
    -- A confirmed loss, the core's rank still there: nothing comes back.
    lw()
    AltStableDB[ME].prof_Leatherworking = 260
    T.ReadItemCooldowns()
    WoW.professions = {}
    T.RefreshOwnership()
    WoW.now = WoW.now + 6
    T.RefreshOwnership()
    eq("  (the loss confirmed took the field)", AltStableDB[ME][KEY], nil)
    check("after a confirmed loss a stale core rank recreates nothing",
          not T.ReadItemCooldowns() and AltStableDB[ME][KEY] == nil)

    -- The events: one read on the next frame for a burst.
    lw()
    local reads = 0
    AltStable.API.GetItemCount = function(...) reads = reads + 1; return realCount(...) end
    local fire = eventFrame:GetScript("OnEvent")
    for _ = 1, 3 do fire(eventFrame, "BAG_UPDATE_COOLDOWN") end
    fire(eventFrame, "BAG_UPDATE_DELAYED")
    fire(eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", 19566)
    eq("a burst of bag events and the Shaker's cast: nothing in the event", reads, 0)
    WoW.flushTimers()
    eq("  one read on the next frame", reads, 1)
    eq("  which stored it", AltStableDB[ME][KEY], WoW.now)
    check("the plugin listens for bag cooldowns and bag moves",
          eventFrame._events.BAG_UPDATE_COOLDOWN and eventFrame._events.BAG_UPDATE_DELAYED)
    reads = 0
    fire(eventFrame, "BAG_UPDATE_COOLDOWN"); WoW.flushTimers()
    eq("a bag cooldown alone reads, also after an earlier burst", reads, 1)
    fire(eventFrame, "BAG_UPDATE_DELAYED"); WoW.flushTimers()
    eq("  so does a bag move alone", reads, 2)
    fire(eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-4", 19566); WoW.flushTimers()
    eq("  and the Shaker's cast alone", reads, 3)
    reads = 0
    T.BootstrapPlugin(); WoW.flushTimers()
    check("the bootstrap reads it after ownership", reads >= 1)
    reads = 0
    T.scan.open = true
    local gen = T.scan.gen
    fire(eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-2", 12345)
    WoW.flushTimers()
    eq("another spell: no Shaker read", reads, 0)
    check("  while the open window is still rescanned", T.scan.gen > gen)
    fire(eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "party1", "Cast-3", 19566)
    WoW.flushTimers()
    eq("someone else's cast reads nothing", reads, 0)
    T.scan.open = false
    AltStable.API.GetItemCount = realCount

    -- The login toast lists it, once.
    lw()
    AltStableDB[ME][KEY] = WoW.now - 60
    AltStableConfig.toastsShown = {}
    toasted = nil
    AltStable.ScanCooldowns()
    eq("the toast lists a ready Shaker", toasted and toasted[1] and toasted[1].cdName, "Salt Shaker")
    eq("  under Leatherworking", toasted and toasted[1] and toasted[1].profKey, "Leatherworking")
    toasted = nil
    AltStable.ScanCooldowns()
    eq("  once", toasted, nil)
    -- Its Options box (Leatherworking unticked) holds it back.
    AltStableConfig.toastsShown = {}
    AltStableConfig.toastProfessions = { Leatherworking = false }
    toasted = nil
    AltStable.ScanCooldowns()
    eq("  not with Leatherworking's toasts off", toasted, nil)
    AltStableConfig.toastProfessions = nil

    -- Carried under Leatherworking 250 (Codex review of #546): it can't be
    -- used, so nothing is recorded, and a record held from before goes.
    fresh()
    gt = 1000
    WoW.professions = { { name = "Leatherworking", rank = 200, max = 225, line = 165 } }
    T.RefreshOwnership()
    WoW.items[15846] = { name = "Salt Shaker", count = 1 }
    WoW.itemCooldowns[15846] = { 0, 0 }
    T.ReadItemCooldowns()
    eq("#546: a Shaker carried at Leatherworking 200 records nothing", AltStableDB[ME][KEY], nil)
    AltStableDB[ME][KEY] = WoW.now - 10
    check("  a record held from before is a change", T.ReadItemCooldowns())
    eq("  and goes", AltStableDB[ME][KEY], nil)
    -- Reaching 250 with the Shaker in the bags, in the order the client may
    -- send it (Codex review of #546): the bag read first, at 249, then the
    -- skill. The ownership refresh queues a read of its own.
    WoW.professions = { { name = "Leatherworking", rank = 249, max = 300, line = 165 } }
    T.RefreshOwnership(); WoW.flushTimers()
    T.ReadItemCooldowns()
    eq("  at 249, the bag read records nothing", AltStableDB[ME][KEY], nil)
    WoW.professions = { { name = "Leatherworking", rank = 250, max = 300, line = 165 } }
    T.RefreshOwnership()
    WoW.flushTimers()
    eq("  reaching 250 reads the bags again: recorded ready", AltStableDB[ME][KEY], WoW.now)
    -- The same through a window scan's commit.
    AltStableDB[ME][KEY] = nil
    AltStableProfessionsDB[ME].profs[165].rank = 249
    WoW.tradeSkill.line, WoW.tradeSkill.rank, WoW.tradeSkill.max = 165, 250, 300
    WoW.tradeSkill.recipes = { [7000] = { name = "Rugged Leather Pants", learned = true } }
    T.OnShow(); WoW.flushTimers()
    WoW.flushTimers()   -- the read the scan's commit queued
    eq("  and so does a window scan that moves the rank to 250", AltStableDB[ME][KEY], WoW.now)

    GetTime = realGetTime
end

------------------------------------------------------------
-- Sync, through the core
------------------------------------------------------------

local ALT = "Player-4618-ALT0001"
local function ownerState(stamp, lastUpdate, known)
    AltStableDB = { [ALT] = { guid = ALT, name = "Brewer", class = "PRIEST", level = 40,
                              realm = "Classic Beta PvE", lastUpdate = lastUpdate, scannedHere = true } }
    AltStableProfessionsDB = { [ALT] = { stamp = stamp, profs = {
        [171] = { rank = 120, max = 150, full = stamp, known = known } } } }
end
local function send(sinceTS) return Core.SerializeFullDB(false, sinceTS or 0) end
local function receive(payload, db, pdb)
    AltStableDB, AltStableProfessionsDB = db, pdb
    Core.DeserializeFullDB(payload, "Peer")
end

fresh()
ownerState(100, 1000, { [2329] = true, [2330] = true })
local fromA = send(0)
local bDB, bPDB = {}, {}
receive(fromA, bDB, bPDB)
check("B holds the alt's recipes", bPDB[ALT] and bPDB[ALT].profs[171] and bPDB[ALT].profs[171].known[2330])
eq("  under the owner's stamp", bPDB[ALT] and bPDB[ALT].stamp, 100)
eq("  complete, as the owner scanned it", bPDB[ALT] and bPDB[ALT].profs[171].full, 100)
AltStableDB, AltStableProfessionsDB = bDB, bPDB
local fromB = send(500)   -- C's watermark for B: after the recipe stamp, before the core change
local cDB, cPDB = {}, {}
receive(fromB, cDB, cPDB)
check("C gets the recipes one relay hop later, with a non-zero watermark",
      cPDB[ALT] and cPDB[ALT].profs[171] and cPDB[ALT].profs[171].known[2329])

AltStableDB, AltStableProfessionsDB = bDB, bPDB
local charLine = Core.SerializeChar(bDB[ALT])
local dDB, dPDB = {}, {}
AltStableDB, AltStableProfessionsDB = dDB, dPDB
Core.ReceiveCharacter(Core.DeserializeChar(charLine), "Peer")
check("the single-character path applies the snapshot too", dPDB[ALT] and dPDB[ALT].profs[171] ~= nil)

-- Receiving never moves lastUpdate: a relay that did would re-send it forever.
-- (Through the core the incoming record's own lastUpdate is merged right after,
-- which would hide it; so the plugin is asked directly.)
eq("a relay keeps the owner's lastUpdate", bDB[ALT].lastUpdate, 1000)
AltStableDB = { [ALT] = { guid = ALT, name = "Brewer", lastUpdate = 1000 } }
AltStableProfessionsDB = {}
WoW.now = 1700009999
T.DeserializePlayer(ALT, "v1|s=300|p=171:60:75:300:2329")
check("applying a snapshot does not touch the character",
      AltStableProfessionsDB[ALT] and AltStableDB[ALT].lastUpdate == 1000)

local function blob(stamp, ids)
    return "v1|s=" .. stamp .. "|p=171:60:75:" .. stamp .. ":" .. table.concat(ids, ",")
end
AltStableDB = { [ALT] = { guid = ALT, name = "Brewer", class = "PRIEST" } }
AltStableProfessionsDB = {}
T.DeserializePlayer(ALT, blob(201, { 2329, 2330 }))
T.DeserializePlayer(ALT, blob(200, { 2329 }))
check("newer then older: the newer stays", AltStableProfessionsDB[ALT].profs[171].known[2330])
AltStableProfessionsDB = {}
eq("a first snapshot says it stored something newer (#422)", T.DeserializePlayer(ALT, blob(200, { 2329 })), true)
eq("  and so does a newer one", T.DeserializePlayer(ALT, blob(201, { 2329, 2330 })), true)
check("older then newer: the newer wins", AltStableProfessionsDB[ALT].profs[171].known[2330])
local held = AltStableProfessionsDB[ALT]
check("an equal stamp says nothing new", not T.DeserializePlayer(ALT, blob(201, { 2329 })))
check("an equal stamp is not applied (one owner never reuses a stamp)",
      AltStableProfessionsDB[ALT].profs[171].known[2330] and AltStableProfessionsDB[ALT] == held)
check("  nor an older one", not T.DeserializePlayer(ALT, blob(199, { 2329 })))
eq("the plugin hands the core that answer", plugin.OnDeserialize(ALT, blob(202, { 2329 })), true)

-- One of our own alts, played on another PC: the core takes the newer record,
-- and the snapshot has to come with it. Our own echo (equal or older) does not.
AltStableDB = { [ME] = { guid = ME, name = "Me", scannedHere = true } }
AltStableProfessionsDB = { [ME] = { stamp = 5, profs = { [171] = { known = { [2329] = true }, full = 5 } } } }
T.DeserializePlayer(ME, blob(5, { 2331 }))
check("our own snapshot echoed back is ignored", AltStableProfessionsDB[ME].profs[171].known[2329])
T.DeserializePlayer(ME, blob(999, { 2331 }))
check("a strictly newer snapshot of our own alt, from another PC, is taken",
      AltStableProfessionsDB[ME].stamp == 999 and AltStableProfessionsDB[ME].profs[171].known[2331])

-- The same, through the core: a PC whose own alt's core record is as new as
-- the peer's (so the core keeps its copy) still takes the newer snapshot -
-- the plugin was just switched on there, or reinstalled. Both receive paths.
local function ownAltPayload(pstamp, coreTS)
    AltStableDB = { [ALT] = { guid = ALT, name = "Brewer", class = "PRIEST", level = 40, lastUpdate = coreTS } }
    AltStableProfessionsDB = { [ALT] = { stamp = pstamp, profs = { [171] = { rank = 90, max = 150, full = pstamp, known = { [2331] = true } } } } }
    return Core.SerializeFullDB(false, 0), Core.SerializeChar(AltStableDB[ALT])
end
for _, coreTS in ipairs({ 1000, 900 }) do
    local bulk, single = ownAltPayload(1001, coreTS)
    local mine = { [ALT] = { guid = ALT, name = "Brewer", class = "PRIEST", level = 40, lastUpdate = 1000,
                             scannedHere = true, prof_Alchemy = 95 } }
    AltStableDB, AltStableProfessionsDB = mine, {}
    Core.DeserializeFullDB(bulk, "Peer")
    check("bulk path, peer's core record " .. (coreTS == 1000 and "equal" or "older") .. ": the snapshot arrives",
          AltStableProfessionsDB[ALT] and AltStableProfessionsDB[ALT].profs[171] and AltStableProfessionsDB[ALT].profs[171].known[2331])
    eq("  and our own core record is untouched", mine[ALT].prof_Alchemy, 95)
    eq("  its lastUpdate too", mine[ALT].lastUpdate, 1000)
    mine[ALT].prof_Alchemy = 95
    AltStableDB, AltStableProfessionsDB = mine, {}
    Core.ReceiveCharacter(Core.DeserializeChar(single), "Peer")
    check("single path, peer's core record " .. (coreTS == 1000 and "equal" or "older") .. ": the snapshot arrives",
          AltStableProfessionsDB[ALT] and AltStableProfessionsDB[ALT].profs[171] ~= nil)
    eq("  and our own core record is untouched", mine[ALT].prof_Alchemy, 95)
end
-- Its own stamp still decides: an older snapshot does not replace a newer one.
local bulkOld = ownAltPayload(500, 1000)
AltStableDB = { [ALT] = { guid = ALT, name = "Brewer", class = "PRIEST", level = 40, lastUpdate = 1000, scannedHere = true } }
AltStableProfessionsDB = { [ALT] = { stamp = 700, profs = { [171] = { rank = 90, max = 150, full = 700, known = { [2329] = true } } } } }
Core.DeserializeFullDB(bulkOld, "Peer")
eq("through the core, an older snapshot still loses", AltStableProfessionsDB[ALT].stamp, 700)
-- Identity checks still come first: a record under another name hands over nothing.
local impostor = Core.SerializeChar({ guid = ALT, name = "Impostor", class = "PRIEST", level = 40, lastUpdate = 1000 })
    .. "\nplugin_professions:v1|s=5000|p=171:1:1:-:2332\n" .. Core.CHAR_SEP
AltStableDB = { [ALT] = { guid = ALT, name = "Brewer", class = "PRIEST", level = 40, lastUpdate = 1000 } }
AltStableProfessionsDB = {}
Core.DeserializeFullDB(impostor, "Peer")
eq("a record that fails validation hands its snapshot to nobody", AltStableProfessionsDB[ALT], nil)

-- Empty, malformed, unknown.
AltStableDB = { [ALT] = { guid = ALT, name = "Brewer" } }
AltStableProfessionsDB = { [ALT] = { stamp = 10, profs = { [171] = { known = { [2329] = true } } } } }
T.DeserializePlayer(ALT, "v1|s=11|p=")
check("an explicit empty snapshot means 'no professions now'",
      AltStableProfessionsDB[ALT].stamp == 11 and next(AltStableProfessionsDB[ALT].profs) == nil)
AltStableProfessionsDB = { [ALT] = { stamp = 10, profs = { [171] = { known = { [2329] = true } } } } }
T.DeserializePlayer(ALT, "v1|s=12")
check("a missing p= is malformed, not empty", AltStableProfessionsDB[ALT].stamp == 10)
T.DeserializePlayer(ALT, "v1|s=12|p=171:60:75:-:2329,abc")
check("a malformed id keeps the good data", AltStableProfessionsDB[ALT].stamp == 10)
T.DeserializePlayer(ALT, "v1|s=12|p=171:x:75:-:2329")
check("a malformed field keeps the good data", AltStableProfessionsDB[ALT].stamp == 10)
T.DeserializePlayer(ALT, "v2|s=99|p=")
check("an unknown version is ignored, not applied", AltStableProfessionsDB[ALT].stamp == 10)
T.DeserializePlayer(ALT, "v1|s=12|p=171:60:75:-:2329")
eq("a partial snapshot arrives as partial", AltStableProfessionsDB[ALT].profs[171].full, nil)

-- A line this build does not know (a newer peer's) is skipped, not stored -
-- and the character can then be played here without an error.
AltStableDB = { [ME] = { guid = ME, name = "Me" } }
AltStableProfessionsDB = {}
T.DeserializePlayer(ME, "v1|s=20|p=2937:1:1:-:1;171:60:75:20:2329")
check("an unknown line is skipped", AltStableProfessionsDB[ME].profs[2937] == nil)
check("  the known one kept", AltStableProfessionsDB[ME].profs[171] ~= nil)
T.ResetState()
WoW.professions = {}
local okOwn = pcall(T.RefreshOwnership)
WoW.now = WoW.now + 6
okOwn = okOwn and pcall(T.RefreshOwnership)
check("  and reconciling ownership afterwards raises nothing", okOwn)

AltStableProfessionsDB = {}
eq("no snapshot, nothing sent", T.SerializePlayer(ALT), "")
AltStableProfessionsDB = { [ALT] = { stamp = 3, profs = {} } }
eq("a 'has none' snapshot is sent as an empty p=", T.SerializePlayer(ALT), "v1|s=3|p=")

------------------------------------------------------------
-- Full pulls: an empty store, or a plugin switched on from Options
------------------------------------------------------------

local resets = 0
local realReset = AltStable.ResetPeerWatermarks
AltStable.ResetPeerWatermarks = function() resets = resets + 1 end
AltStableDB = { [ALT] = { guid = ALT, name = "Brewer" } }
AltStableProfessionsDB = { [ALT] = { stamp = 3, profs = {} } }
T.BootstrapPlugin()
eq("an ordinary login with snapshots held does not reset the watermarks", resets, 0)
AltStableProfessionsDB = {}
T.BootstrapPlugin()
eq("an empty store asks for a full pull", resets, 1)
AltStableProfessionsDB = { ["Player-gone"] = { stamp = 3, profs = {} } }
T.BootstrapPlugin()
eq("a store of orphans asks for a full pull: they do not count as data", resets, 2)
check("  and the orphan is kept (#418)", AltStableProfessionsDB["Player-gone"] ~= nil)
AltStableProfessionsDB = { ["Player-gone"] = { stamp = 3, profs = {} }, [ALT] = { stamp = 3, profs = {} } }
T.BootstrapPlugin()
eq("  an orphan next to an attached snapshot: no full pull", resets, 2)

-- #418: an older AltStable.lua (the alt's record missing) next to an intact
-- AltStableProfessions.lua. The login keeps the alt's snapshot and its stars;
-- the record coming back by sync shows them again.
do
    local OLD = "Player-4618-OLD0001"
    local rec = { guid = OLD, name = "Oldie", class = "MAGE", level = 30, realm = "Classic Beta PvE",
                  lastUpdate = 500 }
    AltStableDB = { [ALT] = { guid = ALT, name = "Brewer" } }
    AltStableProfessionsDB = { [ALT] = { stamp = 3, profs = {} },
        [OLD] = { stamp = 7, wish = { [2330] = true },
                  profs = { [171] = { rank = 10, max = 75, full = 7, known = { [2329] = true } } } } }
    T.BootstrapPlugin()
    check("an older core save: the alt's snapshot survives the login", AltStableProfessionsDB[OLD] ~= nil)
    check("  with its wishlist star", T.Wants(OLD, 2330))
    local function owns(guid)
        for _, o in ipairs((T.Owners(171))) do if o.guid == guid then return true end end
        return false
    end
    check("  invisible while its record is missing", not owns(OLD))
    -- The record arrives from a peer, as a sync would deliver it, with no plugin line.
    Core.DeserializeFullDB(Core.SerializeChar(rec) .. "\n" .. Core.CHAR_SEP, "Peer")
    check("  the record arrives by sync", AltStableDB[OLD] and AltStableDB[OLD].name == "Oldie")
    check("  and the alt is an owner again", owns(OLD))
    check("  still wishing for it", T.Wants(OLD, 2330))

    -- Forgotten while the plugin was off: its next bootstrap drops it.
    AltStableDB[OLD] = nil
    AltStableConfig.forgottenCharacters = { [OLD] = { at = 1000, forgottenAt = 1000, name = "Oldie" } }
    T.BootstrapPlugin()
    eq("a forgotten character's orphan goes at the bootstrap", AltStableProfessionsDB[OLD], nil)
    check("  the others stay", AltStableProfessionsDB[ALT] ~= nil)

    -- A forget received for a character with no core record reaches a loaded plugin.
    AltStableConfig.forgottenCharacters = nil
    AltStableProfessionsDB[OLD] = { stamp = 7, profs = {} }
    local wasOn = AltStableConfig.syncSettings
    AltStableConfig.syncSettings = true
    AltStable.ApplyPrefsSyncLine(AltStable.FORGOT_LINE .. ":" .. OLD .. ",f,10,Oldie")
    AltStableConfig.syncSettings = wasOn
    check("a synced forget for a character with no core record is recorded",
          AltStable.IsCharacterForgotten(OLD))
    eq("  and drops the loaded plugin's orphan at once", AltStableProfessionsDB[OLD], nil)
    AltStableConfig.forgottenCharacters = nil

    -- Codex review of #437: forgotten at 100 on another account, then played
    -- here at 200 (its snapshot read then), then an older core save loaded.
    -- The tombstone, kept or received again, must not delete that reading.
    AltStableProfessionsDB[OLD] = { stamp = 200, wish = { [2330] = true }, profs = {} }
    AltStableConfig.forgottenCharacters = { [OLD] = { at = 100, forgottenAt = 100, name = "Oldie" } }
    T.BootstrapPlugin()
    check("a reading made after the forget survives the bootstrap sweep", AltStableProfessionsDB[OLD] ~= nil)
    AltStableConfig.forgottenCharacters = nil
    AltStableConfig.syncSettings = true
    AltStable.ApplyPrefsSyncLine(AltStable.FORGOT_LINE .. ":" .. OLD .. ",f,100,Oldie")
    AltStableConfig.syncSettings = wasOn
    check("  and a synced forget older than it", AltStableProfessionsDB[OLD] ~= nil)
    -- The core record played since comes back: the forget is lifted, and the
    -- star is there again.
    local played = { guid = OLD, name = "Oldie", class = "MAGE", level = 30, realm = "Classic Beta PvE",
                     lastUpdate = 200 }
    local resetsBefore = resets
    Core.DeserializeFullDB(Core.SerializeChar(played) .. "\n" .. Core.CHAR_SEP, "Peer")
    check("  the record played since comes back", AltStableDB[OLD] and AltStableDB[OLD].name == "Oldie")
    check("  with its star", T.Wants(OLD, 2330))
    eq("  and lifting the forget asks for a full pull", resets, resetsBefore + 1)
    resets = resetsBefore

    -- Codex follow-up on #437: the same with a NAMELESS core row (at 80): it
    -- is an orphan too, so the forget at 100 goes through the sweep, not the
    -- plugins' unconditional OnForget, and the reading at 200 stays.
    AltStableDB[OLD] = { guid = OLD, class = "MAGE", lastUpdate = 80 }
    AltStableProfessionsDB[OLD] = { stamp = 200, wish = { [2330] = true }, profs = {} }
    AltStableConfig.forgottenCharacters, AltStableConfig.unforgottenCharacters = nil, nil
    AltStableConfig.syncSettings = true
    AltStable.ApplyPrefsSyncLine(AltStable.FORGOT_LINE .. ":" .. OLD .. ",f,100,Oldie")
    check("a synced forget over a nameless row keeps a later reading", AltStableProfessionsDB[OLD] ~= nil)
    check("  and is recorded", AltStable.IsCharacterForgotten(OLD))
    -- A newer forget (at 300) advances the tombstone: that reading is older
    -- than it, so it goes now.
    AltStable.ApplyPrefsSyncLine(AltStable.FORGOT_LINE .. ":" .. OLD .. ",f,300,Oldie")
    AltStableConfig.syncSettings = wasOn
    eq("  a newer forget sweeps it", AltStableProfessionsDB[OLD], nil)
    AltStableConfig.forgottenCharacters, AltStableConfig.unforgottenCharacters = nil, nil
    AltStableDB[OLD] = nil

    -- And the name coming back after the forget at 100: the row played at
    -- 200 arrives, the forget is lifted, the star shows.
    AltStableDB[OLD] = { guid = OLD, class = "MAGE", lastUpdate = 80 }
    AltStableProfessionsDB[OLD] = { stamp = 200, wish = { [2330] = true }, profs = {} }
    AltStableConfig.syncSettings = true
    AltStable.ApplyPrefsSyncLine(AltStable.FORGOT_LINE .. ":" .. OLD .. ",f,100,Oldie")
    AltStableConfig.syncSettings = wasOn
    resetsBefore = resets
    Core.DeserializeFullDB(Core.SerializeChar(played) .. "\n" .. Core.CHAR_SEP, "Peer")
    check("  the named row played since restores it", AltStableDB[OLD] and AltStableDB[OLD].name == "Oldie"
          and T.Wants(OLD, 2330))
    resets = resetsBefore
    AltStableConfig.forgottenCharacters, AltStableConfig.unforgottenCharacters = nil, nil
    AltStableConfig.forgottenCharacters = nil
end

-- The core does it for any plugin it loads from Options: switched on after
-- sessions without it, the peers' watermarks are ahead of what it never got.
WoW.loaded = {}
AltStable.SetPluginEnabled("warband", true)
eq("enabling a plugin that was off asks for a full pull", resets, 3)
AltStable.SetPluginEnabled("warband", true)
eq("  but not when it is already loaded", resets, 3)
AltStable.SetPluginEnabled("warband", false)
eq("  nor when switching one off", resets, 3)

-- #422: switched on, it also gives every peer one full reply - their
-- watermarks for us went past what we could not send while it was off.
do
    local gen = Core.SyncScopeEpoch()
    WoW.loaded = {}
    AltStable.SetPluginEnabled("warband", true)
    eq("enabling a plugin that was off: nothing yet, a reply due now could not carry it", Core.SyncScopeEpoch(), gen)
    eq("  it is remembered across a /reload", AltStableConfig.widenOnRegister and AltStableConfig.widenOnRegister.warband, true)
    local stub = { id = "warband", label = "Warband", OnActivate = function() end, OnSerialize = function() return "" end }
    AltStable.RegisterPlugin(stub)
    eq("  once it registers, every peer gets one full reply", Core.SyncScopeEpoch(), gen + 1)
    eq("  and it is spent", AltStableConfig.widenOnRegister, nil)
    for i, p in ipairs(AltStable.plugins) do if p == stub then table.remove(AltStable.plugins, i) break end end
    AltStable.RegisterPlugin(stub)
    eq("  a later registration of it gives none", Core.SyncScopeEpoch(), gen + 1)
    for i, p in ipairs(AltStable.plugins) do if p == stub then table.remove(AltStable.plugins, i) break end end
    AltStable.SetPluginEnabled("warband", true)
    AltStable.RegisterPlugin(stub)
    eq("  nor does enabling it when it is already loaded", Core.SyncScopeEpoch(), gen + 1)
    for i, p in ipairs(AltStable.plugins) do if p == stub then table.remove(AltStable.plugins, i) break end end
    -- A plugin that only shows data sends nothing more: no full replies.
    WoW.loaded = {}
    AltStable.SetPluginEnabled("legacy", true)
    local shows = { id = "legacy", label = "Legacy", OnActivate = function() end }
    AltStable.RegisterPlugin(shows)
    eq("a plugin with nothing to send gives no full reply", Core.SyncScopeEpoch(), gen + 1)
    eq("  and its pending mark is spent all the same", AltStableConfig.widenOnRegister, nil)
    for i, p in ipairs(AltStable.plugins) do if p == shows then table.remove(AltStable.plugins, i) break end end
end

-- #422: stars made on offline alts before deltas could carry them are owed
-- one full reply, given by the bootstrap once.
do
    AltStableProfessionsDB = { [ALT] = { stamp = 3, profs = {} } }
    AltStableConfig.wishDeltaRepair = nil
    local gen = Core.SyncScopeEpoch()
    T.BootstrapPlugin()
    eq("the first bootstrap gives every peer one full reply", Core.SyncScopeEpoch(), gen + 1)
    eq("  and remembers it", AltStableConfig.wishDeltaRepair, true)
    T.BootstrapPlugin()
    eq("  once", Core.SyncScopeEpoch(), gen + 1)

    -- A reply that goes out without this plugin (switched off, or not
    -- registered yet) can't carry a star, so the repair is owed again.
    local held = AltStable.plugins
    local without = {}
    for _, p in ipairs(held) do if p.id ~= "professions" then without[#without + 1] = p end end
    -- Codex round 5: the peer already served at this generation, and an
    -- ordinary delta (not a full reply) goes out while the plugin is off.
    AltStableConfig.peerScopeGeneration = { Peer = Core.SyncScopeEpoch() }
    AltStable.plugins = without
    Core.SendFullDatabase("WHISPER", "Peer", 4700)
    AltStable.plugins = held
    eq("a delta sent without the plugin owes the repair again", AltStableConfig.wishDeltaRepair, nil)
    T.BootstrapPlugin()
    eq("  which its next bootstrap gives", Core.SyncScopeEpoch(), gen + 2)
    check("  so the peer already served is owed a full reply again",
          AltStableConfig.peerScopeGeneration.Peer < Core.SyncScopeEpoch())
    Core.SendFullDatabase("WHISPER", "Peer")
    eq("a reply sent with it keeps the repair done", AltStableConfig.wishDeltaRepair, true)
    WoW.flushTimers()
end
AltStable.ResetPeerWatermarks = realReset
WoW.flushTimers()

------------------------------------------------------------
-- Read model
------------------------------------------------------------

local A, B, U = "Player-A", "Player-B", "Player-U"
local function readModelState()
    AltStableDB = {
        [A] = { guid = A, name = "Alder", class = "MAGE", prof_Alchemy = 120 },
        [B] = { guid = B, name = "Birch", class = "PRIEST", prof_Alchemy = 60 },
        [U] = { guid = U, name = "Umber", class = "ROGUE", prof_Alchemy = 30 },   -- never scanned
    }
    AltStableProfessionsDB = {
        [A] = { stamp = 1, profs = { [171] = { rank = 120, max = 150, full = 1, known = { [2329] = true, [2330] = true, [2331] = true } } } },
        [B] = { stamp = 1, profs = { [171] = { rank = 60, max = 75, full = 1, known = { [2329] = true } } } },
    }
end
readModelState()
local o = T.Owners(171)
eq("owners are listed by skill", o[1] and o[1].name, "Alder")
eq("a character the plugin never saw, with the skill field, is unscanned", o[3] and o[3].state, "unscanned")

local cat = T.Catalogue(171, o)
check("the catalogue leaves out an unknown requirement", not cat[2333])
eq("  and holds the rest of the line", count(cat), 4)
AltStableProfessionsDB[A].profs[171].known[2333] = true
check("  unless an alt actually knows it", T.Catalogue(171, T.Owners(171))[2333])
AltStableProfessionsDB[A].profs[171].known[2333] = nil

local function ids(rows) local t = {} for _, r in ipairs(rows) do t[#t + 1] = r.id end return table.concat(t, ",") end
eq("All, sorted by required skill", ids(T.BuildRows({ line = 171 })), "2329,2330,2331,2332")
eq("Known", ids(T.BuildRows({ line = 171, filter = "known" })), "2329,2330,2331")
eq("Nobody", ids(T.BuildRows({ line = 171, filter = "nobody" })), "2332")
eq("Missing: some complete owner lacks it", ids(T.BuildRows({ line = 171, filter = "missing" })), "2330,2331,2332")

-- The list's order (#723, PR 2): by a heading's column, the default order
-- breaking ties, an unknown skill last either way.
do
    local function R(id, line, name, learn, k, src)
        local kb = {}
        for i = 1, k do kb[i] = {} end
        return { id = id, line = line, name = name, recipe = learn and { learn = learn, src = src } or nil, knownBy = kb }
    end
    local function Sorted(sort)
        local rows = { R(1, 185, "Basic Campfire", 25, 0), R(2, 185, "basic campfire", 1, 8, { 6 }),
                       R(3, 185, "Egg Nog", 35, 2, { 5 }), R(4, 171, "Zesty Potion", 10, 2, { 2 }),
                       R(5, 185, "Mystery", nil, 1), R(6, 185, "Apple Pie", 35, 8, { 4, 5 }) }
        return ids(AT.SortRows(rows, sort))
    end
    eq("by default: profession, then skill, then name", Sorted(nil), "4,2,1,6,3,5")
    eq("Recipe: A-Z across professions, ties by the default order", Sorted({ key = "recipe" }), "6,2,1,3,5,4")
    eq("  reversed", Sorted({ key = "recipe", desc = true }), "4,5,3,2,1,6")
    eq("Skill: low to high, no skill last", Sorted({ key = "skill" }), "2,4,1,6,3,5")
    eq("  reversed, no skill still last", Sorted({ key = "skill", desc = true }), "6,3,1,4,2,5")
    eq("Known by: most first", Sorted({ key = "known", desc = true }), "2,6,4,3,5,1")
    eq("Source: A-Z by what the cell says, no source last", Sorted({ key = "source" }), "4,6,2,3,1,5")
    eq("  reversed, no source still last", Sorted({ key = "source", desc = true }), "3,2,6,4,1,5")
    eq("a key that is not a column is the default", Sorted({ key = "station" }), "4,2,1,6,3,5")
    -- Names compare by the client's UTF-8 comparator (Codex on #726): one
    -- that folds the accent puts Élixir among the E's, where byte order put
    -- it after Z.
    local realSU = SortUtil
    SortUtil = { CompareUtf8i = function(x, y)
        x, y = x:gsub("\195\137", "e"):gsub("\195\169", "e"):lower(), y:gsub("\195\137", "e"):gsub("\195\169", "e"):lower()
        if x < y then return -1 elseif x > y then return 1 end
        return 0
    end }
    local acc = { R(1, 185, "Zest", 1, 0), R(2, 185, "\195\137lixir", 1, 0), R(3, 185, "Eagle", 1, 0), R(4, 185, "Fig", 1, 0) }
    eq("Recipe: by the client's comparator", ids(AT.SortRows(acc, { key = "recipe" })), "3,2,4,1")
    SortUtil = nil
    acc = { R(1, 185, "Zest", 1, 0), R(2, 185, "\195\137lixir", 1, 0), R(3, 185, "Eagle", 1, 0) }
    eq("  without it, byte order", ids(AT.SortRows(acc, { key = "recipe" })), "3,1,2")
    SortUtil = realSU
    eq("BuildRows takes the sort", ids(T.BuildRows({ line = 171, sort = { key = "skill", desc = true } })), "2332,2331,2330,2329")
end
eq("Missing, focused on Birch", ids(T.BuildRows({ line = 171, filter = "missing", focus = B })), "2330,2331,2332")
eq("Known, focused on Birch", ids(T.BuildRows({ line = 171, filter = "known", focus = B })), "2329")
eq("Missing, focused on an unscanned alt: nothing is claimed",
   ids(T.BuildRows({ line = 171, filter = "missing", focus = U })), "")
eq("Not from a trainer: anything with another source", ids(T.BuildRows({ line = 171, onlyDrops = true })), "2331,2332")

-- Merchant's Favor (#270): the price where "Vendor" would be, and a filter.
eq("Favor: only what a quartermaster sells for it", ids(T.BuildRows({ line = 171, onlyFavor = true })), "2332")
eq("  with Missing and an alt in focus: what that alt could buy",
   ids(T.BuildRows({ line = 171, onlyFavor = true, filter = "missing", focus = B })), "2332")
eq("  and with Known, what it already has", ids(T.BuildRows({ line = 171, onlyFavor = true, filter = "known", focus = B })), "")
eq("a Favor recipe's source says its price", T.SourceText(AltStableRecipeData.recipes[2332]), "90 Favor, Trainer")
eq("  another vendor's says Vendor", T.SourceText({ src = { 5 } }), "Vendor")
eq("  a price with no other source is still said", T.SourceText({ favor = 30 }), "30 Favor")
eq("  so is one whose sources lack a vendor", T.SourceText({ src = { 2 }, favor = 30 }), "30 Favor, Drop")
eq("  and unknown is still unknown", T.SourceText({}), "?")

local rows = T.BuildRows({ line = 171, filter = "nobody" })
eq("with an unscanned owner, nobody-knows is only 'recorded'", rows[1] and rows[1].nobody, "No known owner recorded")
AltStableDB[U] = nil
rows = T.BuildRows({ line = 171, filter = "nobody" })
eq("with every owner complete, it can say 'Nobody knows'", rows[1] and rows[1].nobody, "Nobody knows")

-- A hidden alt is out of the list but still counts: it may know the recipe.
local realHidden = AltStable.IsCharacterHidden
AltStable.IsCharacterHidden = function(guid) return guid == B end
local visibleOwners, hiddenOwners = T.Owners(171)
eq("a hidden owner is left out of the list", #visibleOwners, 1)
eq("  and counted", hiddenOwners, 1)
rows = T.BuildRows({ line = 171, filter = "nobody" })
eq("with a hidden owner, nobody-knows is only 'recorded'", rows[1] and rows[1].nobody, "No known owner recorded")
-- Codex on #695: a recipe only the hidden owner knows is listed under Unknown
-- to all; its row says a character not shown may know it.
local onlyHidden
local bKnown = AltStableProfessionsDB[B].profs[171].known
local soleId = rows[1] and rows[1].id
bKnown[soleId] = true                      -- B alone knows it now
for _, r in ipairs(T.BuildRows({ line = 171, filter = "nobody" })) do
    if r.id == soleId then onlyHidden = r end
end
bKnown[soleId] = nil
check("a recipe only the hidden owner knows is under Unknown to all", onlyHidden ~= nil)
eq("  the row counts the character left out", onlyHidden and onlyHidden.leftOut, 1)
eq("  and says so", AT.LeftOutNote(onlyHidden and onlyHidden.leftOut),
   "1 character not shown (hidden, or on another ruleset) may know it.")
eq("  two left out", AT.LeftOutNote(2), "2 characters not shown (hidden, or on another ruleset) may know it.")
eq("  none: no note", AT.LeftOutNote(0), nil)
do
    local pane = T.DetailLines(onlyHidden)
    local said = false
    for _, l in ipairs(pane.lines) do
        if tostring(l[1]):find("1 character not shown", 1, true) then said = true end
    end
    check("  the detail pane says it too", said)
end
AltStable.IsCharacterHidden = realHidden
-- #680: an owner on another ruleset, with Show only this ruleset's
-- characters on, is left out the same way: out of the list, still counted.
do
    local realCurrent = AltStable.CurrentRuleset
    AltStable.CurrentRuleset = function() return "Normal" end
    local held = AltStableDB[B].ruleset
    AltStableDB[B].ruleset = "PvP"
    AltStableConfig.showRulesetOnly = true
    local vis, hid = T.Owners(171)
    eq("#680 on: an owner on another ruleset is left out of the list", #vis, 1)
    eq("  and counted with the left-out ones", hid, 1)
    AltStableConfig.showRulesetOnly = nil
    AltStableDB[B].ruleset = held
    AltStable.CurrentRuleset = realCurrent
end

readModelState()
WoW.spellNames = { [2331] = "Elixir of Lesser Agility", [3101] = "Rough Copper Vest" }
rows = T.BuildRows({ line = 171, search = "copper" })
eq("search spans every profession", rows[1] and rows[1].id, 3101)
eq("  and only matches", #rows, 1)

------------------------------------------------------------
-- Reagents across the stable (#268)
------------------------------------------------------------

-- Warband's AltStable.ItemHolders, shaped as its CountItem returns: total, then
-- { guid, name, class, bags, bank, bankStale } per holder (test_warband checks
-- the real one has that shape).
local held = {}
local unseenStub   -- CountItem's third answer (#423): our alts never read
local function holdersStub(item)
    local total, out = 0, {}
    for guid, items in pairs(held) do
        local h = items[item]
        if h then
            total = total + (h.bags or 0) + (h.bank or 0) + (h.mail or 0)
            out[#out + 1] = { guid = guid, name = AltStableDB[guid] and AltStableDB[guid].name,
                              class = AltStableDB[guid] and AltStableDB[guid].class,
                              bags = h.bags or 0, bank = h.bank or 0, bankStale = h.bankStale,
                              mail = h.mail or 0 }
        end
    end
    return total, out, unseenStub
end
local function owner(guid) for _, x in ipairs(T.Owners(171)) do if x.guid == guid then return x end end end

readModelState()
AltStable.ItemHolders = nil
check("without Warband nothing is counted", not T.ReagentsCounted())
eq("  so no plan", T.ReagentPlan(2329, { owner(A) }), nil)
eq("  and Craftable keeps nothing, known or not", ids(T.BuildRows({ line = 171, filter = "craftable" })), "")
local lines = T.ReagentLines(2329, { owner(A) })
eq("the tooltip still lists what one craft needs", lines[2] and lines[2][1], "1 x item 2449")
check("  and says how to get the counts", lines[#lines][1]:find("Warband", 1, true) ~= nil, lines[#lines][1])
eq("a recipe without reagents has no block", #T.ReagentLines(2330, {}), 0)

AltStable.ItemHolders = holdersStub
held = {
    [A] = { [2449] = { bags = 3 }, [3371] = { bags = 1 } },          -- Alder: no Silverleaf (765)
    [B] = { [765] = { bags = 2, bank = 3 }, [785] = { bags = 1 } },  -- Birch holds it
}
local plan = T.ReagentPlan(2329, { owner(A), owner(B) })
check("with Warband, a plan", plan ~= nil)
eq("  totals per reagent, bags and bank", plan and plan.reagents[2].total, 5)
check("  the stable has enough for one craft", plan and plan.enough)
local alder, birch = plan.crafters[1], plan.crafters[2]
eq("  Alder lacks one reagent", alder and #alder.short, 1)
eq("    Silverleaf", alder and alder.short[1] and alder.short[1].item, 765)
eq("    and Birch, who has 5, is who to ask", alder and alder.short[1].from and alder.short[1].from.name, "Birch")
eq("  Birch lacks two (Earthroot and the vial)", birch and #birch.short, 2)
eq("Craftable: known, and the stable holds every reagent", ids(T.BuildRows({ line = 171, filter = "craftable" })), "2329")

-- The details pane's Materials and Known by (#723, PR 3).
do
    local plain = function(x) return (tostring(x):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local function pane(focus)
        for _, r in ipairs(T.BuildRows({ line = 171, focus = focus })) do
            if r.id == 2329 then return T.DetailLines(r) end
        end
    end
    local function kind(d, k)
        local out = {}
        for _, l in ipairs(d.lines) do
            if l.kind == k then out[#out + 1] = plain(l[1]) .. "=" .. plain(l[2] or "") .. (l.status and (" " .. plain(l.status)) or "") end
        end
        return table.concat(out, "; ")
    end
    local function has(d, text)
        for _, l in ipairs(d.lines) do if plain(l[1]):find(text, 1, true) then return l end end
    end
    local function colorOf(d, name)
        for _, l in ipairs(d.lines) do
            if l.kind == "mat" and plain(l[1]) == name then return l[2]:match("^|c(%x%x%x%x%x%x%x%x)") end
        end
    end
    local d = pane(nil)
    eq("All characters: the combined stock, have / need",
       kind(d, "mat"), "item 2449=3 / 1; item 765=5 / 1; item 3371=1 / 1")
    check("  headed All characters, Have / Need over the counts", has(d, "Materials · All characters")
          and has(d, "Materials · All characters").cols.right == "Have / Need")
    local sum = has(d, "Materials for 1 craft")
    check("  and what it makes, in green", sum and sum[3] < 0.5 and sum[4] == 1)
    eq("  enough is green", colorOf(d, "item 3371"), "ff40ff40")
    check("  no warning: one who knows it can gather it all", not has(d, "Enough between your alts"))
    eq("Known by: each with its rank and standing",
       kind(d, "char"), "Alder=120 needs mail; Birch=60 needs mail; Umber=30")
    local alder
    for _, l in ipairs(d.lines) do if l.kind == "char" and plain(l[1]) == "Alder" then alder = l end end
    check("  the tooltip says who can mail what", alder and alder.tip and plain(alder.tip[1]):find("Birch has 5", 1, true),
          alder and alder.tip and alder.tip[1])
    d = pane(A)
    eq("Alder selected: Alder's own bags and bank", kind(d, "mat"), "item 2449=3 / 1; item 765=0 / 1; item 3371=1 / 1")
    check("  headed with Alder", has(d, "Materials · Alder"))
    -- Two needed, one with Birch, Birch's bags unread: not "not enough", only
    -- what is recorded (Codex on #727).
    do
        AltStableRecipeData.recipes[2329].reagents = { 2449, 1, 765, 7, 3371, 1 }
        RecipesChanged()
        check("  others short, all read: not enough", has(pane(A), "5 on your other characters, not enough"))
        unseenStub = { B }
        check("  others short, one unread: only what is recorded",
              has(pane(A), "5 recorded on your other characters; some aren't recorded yet")
              and not has(pane(A), "not enough"))
        unseenStub = { A }
        check("  only her own bags unread: the others' count still stands",
              has(pane(A), "5 on your other characters, not enough"))
        unseenStub = nil
        AltStableRecipeData.recipes[2329].reagents = { 2449, 1, 765, 1, 3371, 1 }
        RecipesChanged()
    end
    -- No counts (Warband off): still Alder's heading, over "Need" (Codex on #727).
    AltStable.ItemHolders = nil
    local noCount = has(pane(A), "Materials · Alder")
    check("  with no counts, still headed with Alder, over Need", noCount and noCount.cols.right == "Need")
    AltStable.ItemHolders = holdersStub
    -- Birch's old bank is what Alder's "needs mail" leans on: still said
    -- (Codex on #727).
    held[B][765].bankStale = true
    check("  another alt's stale bank, which a status cites, is still said", has(pane(A), "over a week old"))
    held[B][765].bankStale = nil
    check("  not one craft: what is missing, not \"0 crafts\"", has(d, "Missing 1 item 765") and not has(d, "0 crafts"))
    local other = has(d, "5 on your other characters")
    check("  and what the others hold, amber when it covers it", other and other[3] == 1 and other[4] > 0.6,
          other and table.concat({ other[3], other[4], other[5] }, ","))
    eq("  none is red", colorOf(d, "item 765"), "ffff4040")
    -- Birch's 2 in the bags and 3 in the bank: one short of 6 is "some".
    held[A][765] = { bags = 1 }
    d = pane(A)
    eq("  one of one is enough", colorOf(d, "item 765"), "ff40ff40")
    check("  now one craft", has(d, "Materials for 1 craft"))
    held[A][765] = nil
    held[A][2449] = { bags = 1 }
    AltStableRecipeData.recipes[2329].reagents = { 2449, 2, 765, 1, 3371, 1 }
    RecipesChanged()
    d = pane(A)
    eq("  some, not enough: amber", colorOf(d, "item 2449"), "ffffb000")
    AltStableRecipeData.recipes[2329].reagents = { 2449, 1, 765, 1, 3371, 1 }
    RecipesChanged()
    held[A][2449] = { bags = 3 }
    -- Alder unread: Alder's shortfall may not be one (GPT on #724).
    unseenStub = { A }
    d = pane(A)
    eq("an unread alt's shortfall is grey, not red", colorOf(d, "item 765"), "ff999999")
    local unrec = has(d, "Missing 1 item 765 (bags not recorded)")
    check("  said to be unrecorded, in grey", unrec and unrec[3] == 0.6 and unrec[4] == 0.6)
    check("  and why", has(d, "aren't recorded yet"))
    unseenStub = nil
    -- Enough between them, and nobody who knows it can gather it all.
    local heldBarriers = AltStable.Barriers
    AltStable.Barriers = function(from, to) return from ~= to, false end
    d = pane(nil)
    check("enough between the alts, nobody can gather it: a warning", has(d, "Enough between your alts"))
    eq("  each crafter short", kind(d, "char"), "Alder=120 short; Birch=60 short; Umber=30")
    check("  and with Alder selected, what is across a barrier is not \"on your other characters\"",
          has(pane(A), "Missing 1 item 765") and not has(pane(A), "on your other characters"))
    AltStable.Barriers = heldBarriers
end
-- 2331 is known by Alder, but the stable has 1 Mageroyal of the 2 it needs.
check("  short of one reagent: not craftable", not T.ReagentPlan(2331, {}).enough)
eq("Craftable, focused on Birch: she knows 2329", ids(T.BuildRows({ line = 171, filter = "craftable", focus = B })), "2329")
AltStableProfessionsDB[B].profs[171].known[2329] = nil
eq("  and once she doesn't, nothing for her", ids(T.BuildRows({ line = 171, filter = "craftable", focus = B })), "")
AltStableProfessionsDB[B].profs[171].known[2329] = true

-- A search spans every profession, and the selected alt stays the one asked
-- about on those it does not have (#363): Birch has no Blacksmithing, Smith
-- knows the recipe and holds what it takes.
do
    local SMITH = "Player-Smith"
    AltStableDB[SMITH] = { guid = SMITH, name = "Smith", class = "WARRIOR" }
    AltStableProfessionsDB[SMITH] = { stamp = 1,
        profs = { [164] = { rank = 40, max = 75, full = 1, known = { [3100] = true } } } }
    local heldNames, heldRecipe = WoW.spellNames, AltStableRecipeData.recipes[3100].reagents
    AltStableRecipeData.recipes[3100].reagents = { 2449, 1 }
    RecipesChanged()
    WoW.spellNames = { [2329] = "Copper Tonic", [2331] = "Copper Elixir", [3100] = "Copper Bracers",
                       [3101] = "Rough Copper Vest" }
    for k in pairs(T.names) do T.names[k] = nil end
    local function search(filter, focus)
        return ids(T.BuildRows({ line = 171, search = "copper", filter = filter, focus = focus }))
    end
    eq("searching with Birch selected, Known is Birch's only", search("known", B), "2329")
    eq("  with nobody selected, everyone's", search("known"), "3100,2329,2331")
    eq("  Missing: only in her own professions", search("missing", B), "2331")
    eq("    with nobody selected, any full owner's", search("missing"), "3101,2331")
    eq("  Craftable: what she knows and has the reagents for", search("craftable", B), "2329")
    eq("    with nobody selected, anyone's", search("craftable"), "3100,2329")
    -- The pane keeps to her stock there too (Codex on #727): Birch lacks
    -- Blacksmithing, and holds no Copper Bar however many Alder has.
    do
        local bracers
        for _, r in ipairs(T.BuildRows({ line = 171, search = "copper", focus = B })) do
            if r.id == 3100 then bracers = r end
        end
        local d = bracers and T.DetailLines(bracers)
        local mat, head
        for _, l in ipairs(d and d.lines or {}) do
            if l.kind == "mat" and l.item == 2449 then mat = l[2] end
            if l.kind == "section" and tostring(l[1]):find("Materials", 1, true) then head = l[1] end
        end
        check("a search into a profession she lacks: still Birch's stock",
              head and head:find("Birch", 1, true) and mat and mat:find("0 / 1", 1, true),
              tostring(head) .. " " .. tostring(mat))
    end
    -- A recipe on two lines (Leatherworking and Tailoring): Birch knows it as a
    -- Tailor, so it shows once, on her Tailoring row.
    WoW.spellNames[7000] = "Copper Belt"
    for k in pairs(T.names) do T.names[k] = nil end
    AltStableProfessionsDB[B].profs[197] = { rank = 60, max = 75, full = 1, known = { [7000] = true } }
    local rows2 = T.BuildRows({ line = 171, search = "copper", filter = "known", focus = B })
    local where = {}
    for _, r in ipairs(rows2) do if r.id == 7000 then where[#where + 1] = r.line end end
    eq("  a two-line recipe she knows shows once, on her own line", table.concat(where, ","), "197")
    AltStableProfessionsDB[B].profs[197] = nil
    WoW.spellNames, AltStableRecipeData.recipes[3100].reagents = heldNames, heldRecipe
    RecipesChanged()
    for k in pairs(T.names) do T.names[k] = nil end
    AltStableDB[SMITH], AltStableProfessionsDB[SMITH] = nil, nil
end

-- Hidden alts: their bags are out of the counts, as they are out of the list.
AltStable.IsCharacterHidden = function(guid) return guid == B end
plan = T.ReagentPlan(2329, { owner(A) })
eq("a hidden alt's bags do not count", plan.reagents[2].total, 0)
check("  so the stable is short", not plan.enough)
eq("  and Alder has nobody to ask", plan.crafters[1].short[1].from, nil)
AltStable.IsCharacterHidden = realHidden

-- Most first: the alt to ask for a reagent is the one holding the most.
held[U] = { [765] = { bags = 9 } }
AltStableDB[U] = { guid = U, name = "Umber", class = "ROGUE" }
plan = T.ReagentPlan(2329, { owner(A) })
eq("holders are sorted most first", plan.reagents[2].holders[1].name, "Umber")
eq("  and the one to ask is the one with the most", plan.crafters[1].short[1].from.name, "Umber")
held[U] = nil

-- Mail (#312): Warband counts it, but a reagent in the mail can't be crafted
-- with, so a holder with nothing else is no holder here.
held[U] = { [765] = { mail = 9 } }
plan = T.ReagentPlan(2329, { owner(A) })
eq("a reagent only in the mail does not count", plan.reagents[2].total, 5)
check("  and its holder is not listed", plan.reagents[2].holders[1].name ~= "Umber"
      and #plan.reagents[2].holders == 1, tostring(#plan.reagents[2].holders))
held[U] = nil

-- Faction and ruleset (#386): a reagent only counts for a crafter who can be
-- mailed it. Alder (Alliance) lacks the Silverleaf Birch holds.
do
    WoW.items[765] = { name = "Silverleaf" }
    local function text(ls)
        local t = {}
        for _, l in ipairs(ls) do t[#t + 1] = l[1] .. "|" .. tostring(l[2]) end
        return table.concat(t, "\n")
    end
    AltStableDB[A].faction, AltStableDB[A].realm = "Alliance", "Forever PvE"
    AltStableDB[B].faction, AltStableDB[B].realm = "Alliance", "Forever PvE"
    eq("the same faction and ruleset: nothing in the way", T.Barrier(B, A), nil)
    plan = T.ReagentPlan(2329, { owner(A) })
    check("  so Alder can gather it all", plan.ready and plan.crafters[1].ready)
    eq("Craftable, focused on Alder: Birch can mail him the rest",
       ids(T.BuildRows({ line = 171, filter = "craftable", focus = A })), "2329")

    AltStableDB[B].faction = "Horde"
    eq("the other faction is in the way", T.Barrier(B, A), "faction")
    plan = T.ReagentPlan(2329, { owner(A) })
    eq("  the stable's total still counts Birch", plan.reagents[2].total, 5)
    eq("  but not what Alder can gather", plan.reagents[2].reach, 0)
    check("  so Alder is not ready", not plan.ready and not plan.crafters[1].ready)
    eq("  nobody he can ask", plan.crafters[1].short[1].from, nil)
    eq("  and Birch named apart", plan.crafters[1].short[1].away and plan.crafters[1].short[1].away.name, "Birch")
    eq("  for her faction", plan.crafters[1].short[1].wall, "faction")
    eq("Craftable, focused on Alder: not with Birch's Silverleaf",
       ids(T.BuildRows({ line = 171, filter = "craftable", focus = A })), "")
    eq("  Birch knows it too, but lacks what Alder holds: nobody is ready",
       ids(T.BuildRows({ line = 171, filter = "craftable" })), "")
    local t = text(T.ReagentLines(2329, { owner(A) }))
    check("the tooltip shows what Alder can gather, in red, and the stable's total",
          t:find("|cffff40400|r |cff999999of 5|r", 1, true) ~= nil, t)
    check("  and says Birch has it on the other faction", t:find(" has 5, other faction)", 1, true) ~= nil, t)
    check("  never that nobody has it", not t:find("nobody has it", 1, true), t)
    -- A third alt on Alder's side with Silverleaf: she is the one to ask.
    AltStableDB[U] = { guid = U, name = "Umber", class = "ROGUE", faction = "Alliance", realm = "Forever PvE" }
    held[U] = { [765] = { bags = 1 } }
    plan = T.ReagentPlan(2329, { owner(A) })
    eq("an alt on his side is asked, though Birch holds more", plan.crafters[1].short[1].from.name, "Umber")
    eq("  and no one is named apart then", plan.crafters[1].short[1].away, nil)
    check("  so he is ready", plan.ready)
    -- Mixed, and still short (Codex review of #388): 2 Mageroyal needed,
    -- Umber can mail 1, Birch holds 10 across the line.
    WoW.items[785] = { name = "Mageroyal" }
    held[U] = { [785] = { bags = 1 } }
    local heldBirch = held[B][785]
    held[B][785] = { bags = 10 }
    plan = T.ReagentPlan(2331, { owner(A) })
    local s = plan.crafters[1].short[1]
    eq("  1 reachable of the 2 needed: Alder can gather 1", plan.reagents[1].reach, 1)
    eq("    Umber is the one to ask", s.from and s.from.name, "Umber")
    eq("    and Birch is named beside her, out of reach", s.away and s.away.name, "Birch")
    t = text(T.ReagentLines(2331, { owner(A) }))
    check("    the tooltip: 1 in red, of the stable's 11", t:find("|cffff40401|r |cff999999of 11|r", 1, true) ~= nil, t)
    check("    and both holders on Alder's line",
          t:find("Umber|r has 1; ", 1, true) ~= nil and t:find(" has 10, other faction)", 1, true) ~= nil, t)
    held[U][785].bags = 2
    plan = T.ReagentPlan(2331, { owner(A) })
    check("  with a second one on his side, he is ready", plan.ready)
    eq("    and Birch is no longer named", plan.crafters[1].short[1].away, nil)
    t = text(T.ReagentLines(2331, { owner(A) }))
    check("    the tooltip: 2 in green, of 12", t:find("|cff40ff402|r |cff999999of 12|r", 1, true) ~= nil, t)
    held[B][785], WoW.items[785] = heldBirch, nil
    held[U], AltStableDB[U] = nil, nil

    AltStableDB[B].faction, AltStableDB[B].realm = "Alliance", "Forever PvP"
    eq("another ruleset is in the way", T.Barrier(B, A), "ruleset")
    t = text(T.ReagentLines(2329, { owner(A) }))
    check("  and the tooltip says so", t:find(" has 5, other ruleset)", 1, true) ~= nil, t)

    AltStableDB[B].faction, AltStableDB[B].realm = nil, nil
    eq("a record with no faction or realm stops nothing", T.Barrier(B, A), nil)
    AltStableDB[B].faction, AltStableDB[B].realm = "Horde", "Forever PvP"
    eq("an alt's own reagents are never out of reach", T.Barrier(A, A), nil)
    plan = T.ReagentPlan(2329, {})
    check("without crafters, enough is still the stable's total", plan.enough and not plan.ready)
    AltStableDB[A].faction, AltStableDB[A].realm = nil, nil
    AltStableDB[B].faction, AltStableDB[B].realm = nil, nil
    WoW.items[765] = nil
end

-- The tooltip lines.
WoW.items[765] = { name = "Silverleaf" }
lines = T.ReagentLines(2329, { owner(A), owner(B) })
local text = {}
for _, l in ipairs(lines) do text[#text + 1] = l[1] .. "|" .. tostring(l[2]) end
text = table.concat(text, "\n")
check("a reagent's line names it and the count needed", text:find("1 x Silverleaf|", 1, true) ~= nil, text)
check("  with the stable's total in green when enough", text:find("|cff40ff405|r", 1, true) ~= nil, text)
check("  and who holds it", text:find("Birch|r 5", 1, true) ~= nil, text)
check("a knower who is short says what and from whom",
      text:find("needs 1 Silverleaf (", 1, true) ~= nil and text:find(" has 5)", 1, true) ~= nil, text)
check("  and how many more reagents are short", text:find("needs 1 item 2449 (", 1, true) ~= nil
      and text:find(" +1", 1, true) ~= nil, text)
check("no stale-bank note while the banks are fresh", not text:find("over a week old", 1, true), text)
held[B][765].bankStale = true
lines = T.ReagentLines(2329, { owner(A) })
check("an old bank count is flagged", lines[#lines - 1][1]:find("over a week old", 1, true) ~= nil,
      tostring(lines[#lines - 1][1]))
held[A] = { [2449] = { bags = 1 }, [765] = { bags = 1 }, [3371] = { bags = 1 } }
held[B] = nil
check("exactly what one craft needs is enough", T.ReagentPlan(2329, {}).enough)
lines = T.ReagentLines(2329, { owner(A) })
check("a knower with everything on them has the reagents",
      lines[#lines][2] and lines[#lines][2]:find("has the reagents", 1, true) ~= nil, tostring(lines[#lines][2]))
held[A][3371] = nil
lines = T.ReagentLines(2329, { owner(A) })
check("a reagent nobody holds says so", lines[#lines][2]:find("nobody has it", 1, true) ~= nil, lines[#lines][2])
check("  and its total is red", table.concat({ lines[4][2] or "" }):find("|cffff40400|r", 1, true) ~= nil,
      tostring(lines[4][2]))
local function said(ls)
    local t = {}
    for _, l in ipairs(ls) do t[#t + 1] = tostring(l[1]) .. " | " .. tostring(l[2]) end
    return table.concat(t, " / ")
end
check("  and no note about unread alts when every one was read",
      not said(lines):find("aren't recorded yet", 1, true), said(lines))
-- One of our alts' bags or bank never read (#423): nobody can't be said.
unseenStub = { B }
lines = T.ReagentLines(2329, { owner(A) })
check("#423: an alt never read: none recorded, not nobody", lines[#lines][2]:find("(none recorded)", 1, true) ~= nil
      and not lines[#lines][2]:find("nobody", 1, true), lines[#lines][2])
check("  and the block says some alts aren't recorded", said(lines):find("aren't recorded yet", 1, true) ~= nil, said(lines))
local heldHidden = AltStable.IsCharacterHidden
AltStable.IsCharacterHidden = function(g) return g == B end
lines = T.ReagentLines(2329, { owner(A) })
check("  a hidden alt never read doesn't count", lines[#lines][2]:find("(nobody has it)", 1, true) ~= nil, lines[#lines][2])
AltStable.IsCharacterHidden = heldHidden
-- The crafter holds some, nobody else any (2331 needs 2 of 785).
held[A][785], held[A][3371] = { bags = 1 }, { bags = 1 }
unseenStub = nil
lines = T.ReagentLines(2331, { owner(A) })
check("  the crafter holds some, every alt read: nobody else has it",
      lines[#lines][2]:find("needs 1 item 785 (nobody else has it)", 1, true) ~= nil, lines[#lines][2])
unseenStub = { B }
lines = T.ReagentLines(2331, { owner(A) })
check("  and with an alt unread: none recorded elsewhere",
      lines[#lines][2]:find("(none recorded elsewhere)", 1, true) ~= nil, lines[#lines][2])
held[A][3371] = { bags = 1 }
lines = T.ReagentLines(2329, { owner(A) })
check("  enough of everything: no note, unread alts or not", not said(lines):find("aren't recorded yet", 1, true), said(lines))
unseenStub = nil
held[A][785], held[A][3371] = nil, nil

-- Names: cached ones are used, a miss is asked for once.
WoW.itemLoadRequests = {}
for k in pairs(T.itemRequested) do T.itemRequested[k] = nil end
eq("a cached name", T.ItemName(765), "Silverleaf")
eq("an uncached one is a placeholder", T.ItemName(3371), "item 3371")
T.ItemName(3371)
eq("  asked for once, not on every hover", #WoW.itemLoadRequests, 1)

-- A Warband that throws, or answers with no list, is an UNKNOWN count - never
-- zero, never an error in the tab (Codex review of #277).
for label, fn in pairs({ throws = function() error("boom") end, ["gives no list"] = function() return 0 end }) do
    AltStable.ItemHolders = fn
    local p, why = T.ReagentPlan(2329, { owner(A) })
    check("a count that " .. label .. " gives no plan", p == nil and why == "failed", tostring(why))
    eq("  so Craftable does not claim it", ids(T.BuildRows({ line = 171, filter = "craftable" })), "")
    lines = T.ReagentLines(2329, { owner(A) })
    local all = {}
    for _, l in ipairs(lines) do all[#all + 1] = l[1] .. "|" .. tostring(l[2]) end
    all = table.concat(all, "\n")
    check("  and the tooltip says the counts could not be read", all:find("could not be read", 1, true) ~= nil, all)
    check("  never that nobody has a reagent, or a red zero",
          not all:find("nobody has it", 1, true) and not all:find("|cffff40400|r", 1, true), all)
    check("  nor to turn on a Warband that is on", not all:find("Turn on", 1, true), all)
end
AltStable.ItemHolders = holdersStub

-- The stale-bank note looks at every holder, not only the three named: a
-- fourth one's bank is in the total too (Codex review of #277).
for i, g in ipairs({ "Player-C", "Player-D", "Player-E", "Player-F" }) do
    AltStableDB[g] = { guid = g, name = "Holder" .. i, class = "MAGE" }
    held[g] = { [765] = { bags = 10 - i, bank = i == 4 and 1 or 0, bankStale = i == 4 } }
end
lines = T.ReagentLines(2329, { owner(A) })
local seen = false
for _, l in ipairs(lines) do if l[1]:find("over a week old", 1, true) then seen = true end end
check("an old bank on the fourth holder is still flagged", seen)
for _, g in ipairs({ "Player-C", "Player-D", "Player-E", "Player-F" }) do AltStableDB[g], held[g] = nil, nil end
AltStable.ItemHolders = nil
held = {}
WoW.items[765] = nil
readModelState()   -- the sections below expect the shared fixture as it was

------------------------------------------------------------
-- The window's reagents win where they differ (#348)
------------------------------------------------------------

local function flat(t) return t and table.concat(t, ",") or "nil" end

-- Reading one schematic, in the shape measured on 70959.
fresh()
setAlchemy({ [2329] = { name = "Elixir of Lion's Strength", learned = true, reagents = { 2449, 1, 765, 1, 3371, 1 } } })
eq("the window's reagents read as a flat list", flat(T.SchematicReagents(2329)), "2449,1,765,1,3371,1")
local function slot(items, n, kind, required)
    local r = {}
    for i, it in ipairs(items) do r[i] = it end
    return { reagents = r, quantityRequired = n, reagentType = kind or 1, required = required ~= false }
end
WoW.tradeSkill.recipes[2329].slots = { slot({ { itemID = 2449 } }, 2), slot({ { itemID = 9999 } }, 1, 1, false),
                                       slot({ { itemID = 8888 } }, 1, 2) }
eq("  only required Basic slots count (optional and finishing are left out)", flat(T.SchematicReagents(2329)), "2449,2")
WoW.tradeSkill.recipes[2329].slots = { slot({ { itemID = 2449 }, { itemID = 2450 } }, 1) }
eq("  a slot of alternatives can't be read as one list", T.SchematicReagents(2329), nil)
WoW.tradeSkill.recipes[2329].slots = { slot({ { currencyID = 3402 } }, 5) }
eq("  nor a currency", T.SchematicReagents(2329), nil)
WoW.tradeSkill.recipes[2329].slots = {}
eq("  and an empty answer is not taken as 'takes nothing'", T.SchematicReagents(2329), nil)
WoW.tradeSkill.recipes[2329].slots = nil
WoW.tradeSkill.recipes[2329].schematicError = true
eq("  a call that throws reads as nothing", T.SchematicReagents(2329), nil)

check("same items and amounts in another order are the same", T.SameReagents({ 1, 2, 3, 4 }, { 3, 4, 1, 2 }))
check("  one more reagent in the window is a difference", not T.SameReagents({ 1, 2, 3, 4 }, { 1, 2 }))
check("  and one more in the data is too", not T.SameReagents({ 1, 2 }, { 1, 2, 3, 4 }))
check("  another amount is", not T.SameReagents({ 1, 2 }, { 1, 3 }))
check("  and so is a list against none", not T.SameReagents({ 1, 2 }, nil))

-- A scan: the window agrees on 2329, takes one more of 785 for 2331, and has
-- reagents for 2333, which RecipeData has none for.
fresh()
setAlchemy({ [2329] = { name = "Elixir of Lion's Strength", learned = true, reagents = { 765, 1, 2449, 1, 3371, 1 } },
             [2331] = { name = "Elixir of Lesser Agility", learned = true, reagents = { 785, 3, 3371, 1 } },
             [2333] = { name = "Unknown", learned = true, reagents = { 3356, 1 } },
             [2332] = { name = "Not learned", learned = false, reagents = { 1, 1 } } })
T.OnShow()
WoW.flushTimers()
local store = AltStableProfessionsReagents
eq("a recipe the window agrees on keeps no entry (order aside)", store[2329], nil)
eq("one it disagrees on is kept, with the window's amounts", store[2331] and flat(store[2331].reagents), "785,3,3371,1")
eq("  stamped with the build", store[2331] and store[2331].build, select(2, GetBuildInfo()))
eq("  and the time", store[2331] and store[2331].at, WoW.now)
eq("one RecipeData has no reagents for takes the window's", store[2333] and flat(store[2333].reagents), "3356,1")
eq("an unlearned recipe is not read", store[2332], nil)
local list, fromWindow = T.Reagents(2331)
eq("the window's list is the one used", flat(list), "785,3,3371,1")
check("  and says so", fromWindow == true)
list, fromWindow = T.Reagents(2329)
eq("elsewhere RecipeData's", flat(list), "2449,1,765,1,3371,1")
check("  and says so", fromWindow == false)
AltStable.ItemHolders = holdersStub
held = { [ME] = { [785] = { bags = 2 }, [3371] = { bags = 1 } } }
plan = T.ReagentPlan(2331, {})
eq("the plan needs the window's amount", plan and plan.reagents[1].need, 3)
check("  so two in the bags is no longer enough", plan and not plan.enough)
lines = T.ReagentLines(2331, {})
check("the tooltip flags the window's amounts", lines[1] and lines[1][2] ~= nil
      and lines[1][2]:find("profession window", 1, true) ~= nil, lines[1] and tostring(lines[1][2]))
eq("  under the usual heading", lines[1] and lines[1][1], "Reagents")
eq("  in the window's amount", lines[2] and lines[2][1], "3 x item 785")
lines = T.ReagentLines(2329, {})
eq("a recipe the window agreed on has no flag", lines[1] and lines[1][2], nil)
AltStable.ItemHolders, held = nil, {}

-- Once per opening: a re-scan after a craft does not read them again.
WoW.tradeSkill.recipes[2331].reagents = { 785, 4, 3371, 1 }
T.ScheduleScan()
WoW.flushTimers()
eq("a re-scan in the same opening keeps what it read", flat(store[2331].reagents), "785,3,3371,1")
T.OnClose()
T.OnShow()
WoW.flushTimers()
eq("the next opening reads them again", flat(store[2331].reagents), "785,4,3371,1")

-- A read that fails keeps what is held; agreement drops it.
WoW.tradeSkill.recipes[2331].schematicError = true
T.OnClose(); T.OnShow(); WoW.flushTimers()
eq("a read that throws keeps the entry", store[2331] and flat(store[2331].reagents), "785,4,3371,1")
WoW.tradeSkill.recipes[2331].schematicError = nil
WoW.tradeSkill.recipes[2331].reagents = { 3371, 1, 785, 2 }
T.OnClose(); T.OnShow(); WoW.flushTimers()
eq("once the window agrees with RecipeData again, the entry goes", store[2331], nil)
eq("  and the data's amounts are back", flat((T.Reagents(2331))), "785,2,3371,1")

-- Account-wide and never synced: the character's snapshot and its stamp don't move.
fresh()
setAlchemy({ [2331] = { name = "Elixir of Lesser Agility", learned = true } })
T.OnShow(); WoW.flushTimers()
local blob, stampBefore, touchedBefore = T.SerializePlayer(ME), AltStableProfessionsDB[ME].stamp, AltStableDB[ME].lastUpdate
WoW.now = WoW.now + 10
WoW.tradeSkill.recipes[2331].reagents = { 785, 3, 3371, 1 }
T.OnClose(); T.OnShow(); WoW.flushTimers()
check("a reagent difference is kept", AltStableProfessionsReagents[2331] ~= nil)
eq("  without a new snapshot stamp", AltStableProfessionsDB[ME].stamp, stampBefore)
eq("  or a touch of the character (which would sync it)", AltStableDB[ME].lastUpdate, touchedBefore)
-- The blob's `full` is the scan's time and moves on every scan; nothing else may.
local function noFull(b) return (b:gsub(":%d+:([%d,]*)$", ":-:%1")) end
eq("  or anything new in the synced blob", noFull(T.SerializePlayer(ME)), noFull(blob))

local tocText = io.open("Plugins/Professions/AltStableProfessions.toc"):read("*a")
check("the TOC saves the reagents store", tocText:match("## SavedVariables:[^\n]*AltStableProfessionsReagents") ~= nil)
readModelState()   -- the shared fixture again, for the sections below

-- A spell the client does not have: asked for once, and a failed answer does
-- not come back as a redraw.
WoW.unknownSpells = { [2332] = true }
T.names[2332] = nil
WoW.spellRequests = {}
T.BuildRows({ line = 171 })
T.BuildRows({ line = 171 })
local asked = 0
for _, id in ipairs(WoW.spellRequests) do if id == 2332 then asked = asked + 1 end end
eq("a name the client lacks is requested once, not per redraw", asked, 1)
AT.isActive = true
eq("a failed load does not redraw", T.OnSpellData(2332, false), false)
WoW.spellRequests = {}
T.BuildRows({ line = 171 })
eq("  and is not asked for again", #WoW.spellRequests, 0)
eq("an answer for an ID never asked about does not redraw", T.OnSpellData(424242, true), false)
T.names[2330] = nil
WoW.unknownSpells = { [2330] = true }
T.BuildRows({ line = 171 })
eq("a successful load for a requested ID redraws", T.OnSpellData(2330, true), true)
AT.isActive = false
WoW.unknownSpells = {}
WoW.flushTimers()

-- One verdict per owner and recipe, for the tab and the tooltips alike.
local vOwners = T.Owners(171)
local vBy = {}
for _, x in ipairs(vOwners) do vBy[x.name] = x end
eq("Alder knows Minor Healing", T.Verdict(vBy.Alder, 2330), "known")
eq("Birch meets Lesser Agility", T.Verdict(vBy.Birch, 2331), "meets")
eq("Birch is too low for 2332", T.Verdict(vBy.Birch, 2332), "low")
eq("an unscanned owner gets no verdict", T.Verdict(vBy.Umber, 2331), "unscanned")
eq("nobody-text with a hidden owner", T.NobodyText({ vBy.Alder }, 1), "No known owner recorded")
eq("nobody-text with every owner complete", T.NobodyText({ vBy.Alder, vBy.Birch }, 0), "Nobody knows")

-- Meets the skill: only for a complete scan, only when not known.
local birch
for _, x in ipairs(T.Owners(171)) do if x.guid == B then birch = x end end
check("Birch (60) meets Lesser Agility (50), which she lacks", T.MeetsSkill(birch, 2331))
check("  not Elixir 2332 (125)", not T.MeetsSkill(birch, 2332))
check("  and nothing she already knows", not T.MeetsSkill(birch, 2329))
AltStableProfessionsDB[B].profs[171].full = nil
for _, x in ipairs(T.Owners(171)) do if x.guid == B then birch = x end end
check("a partial alt is never offered 'meets skill'", not T.MeetsSkill(birch, 2331))

local r = AltStableRecipeData.recipes[2331]
local cr, cg, cb = T.DifficultyColor(r, 40)
check("below the requirement: red", cr > 0.8 and cg < 0.3, cr .. "," .. cg)
cr, cg = T.DifficultyColor(r, 60)
check("under yellow: orange", cr == 1 and cg == 0.5)
cr, cg, cb = T.DifficultyColor(r, 130)
check("at grey: a lighter grey than the game's, still readable (GPT on #727)", cr == 0.68 and cg == 0.68 and cb == 0.68)

readModelState()
AltStableDB[A]["cd_Alchemy@Transmute"] = 1000000
WoW.now = 999000
local cards = T.Cards(171)
eq("one card per owner", #cards, 3)
eq("  known against the catalogue", cards[1].known .. "/" .. cards[1].total, "3/4")
eq("  with the soonest cooldown", cards[1].cooldown and cards[1].cooldown.label, "Transmute")

------------------------------------------------------------
-- Item tooltips
------------------------------------------------------------

local savedData = AltStableRecipeData
AltStableRecipeData = { source = "tooltip test", recipes = {
    [2331] = { skill = { 171 }, learn = 50, makes = 2455, items = { 3396 } },
    [2333] = { skill = { 171 }, makes = 2456, items = { 9001 } },           -- requirement unknown
    [2334] = { skill = { 171 }, learn = 1, makes = 118 },                    -- two recipes make 118
    [2335] = { skill = { 171 }, learn = 5, makes = 118 },
    [3100] = { skill = { 164 }, learn = 1, makes = 2862, items = { 5555 } }, -- nobody has Blacksmithing
} }
RecipesChanged()
T.ResetState()
local C1, H = "Player-C", "Player-H"
AltStableDB = {
    [A]  = { guid = A,  name = "Alder", class = "MAGE" },
    [B]  = { guid = B,  name = "Birch", class = "PRIEST" },
    [C1] = { guid = C1, name = "Cedar", class = "ROGUE" },
    [U]  = { guid = U,  name = "Umber", class = "ROGUE", prof_Alchemy = 30 },   -- never scanned
    [H]  = { guid = H,  name = "Hazel", class = "DRUID" },                      -- hidden
}
AltStableProfessionsDB = {
    [A]  = { stamp = 1, profs = { [171] = { rank = 120, max = 150, full = 1, known = { [2331] = true, [2334] = true, [2335] = true } } } },
    [B]  = { stamp = 1, profs = { [171] = { rank = 60, max = 75, full = 1, known = { [2335] = true } } } },
    [C1] = { stamp = 1, profs = { [171] = { rank = 20, max = 75, full = 1, known = {} } } },
    [H]  = { stamp = 1, profs = { [171] = { rank = 150, max = 150, full = 1, known = { [2331] = true } } } },
}
local realHidden2 = AltStable.IsCharacterHidden
AltStable.IsCharacterHidden = function(guid) return guid == H end

local function tipFor(itemID)
    local out = {}
    local function plain(x) return (x:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    for _, l in ipairs(T.TooltipLines(itemID)) do out[plain(l[1])] = plain(l[2]) end
    return out
end
local tip = tipFor(3396)
eq("a recipe item says who knows it", tip["Known by"], "Alder")
eq("  who meets the skill (skill only)", tip["Meets skill"], "Birch (60)")
eq("  whose skill is too low, and by how much", tip["Skill too low"], "Cedar (20, needs 50)")
eq("  and whom it cannot speak for", tip["Not scanned"], "Umber")
check("  never naming a hidden character", not (tip["Known by"] or ""):find("Hazel", 1, true))

tip = tipFor(9001)
eq("with the requirement unknown, no skill verdict is given", tip["Skill or requirement unknown"], "Alder, Birch, Cedar")
check("  neither 'meets' nor 'too low'", tip["Meets skill"] == nil and tip["Skill too low"] == nil)

tip = tipFor(5555)
check("a recipe for a profession nobody has says so", (tip["AltStable"] or ""):find("No alt has Blacksmithing", 1, true))
eq("an item that teaches nothing gets no lines", #T.TooltipLines(424242), 0)

-- The only Blacksmith is hidden: "No alt has Blacksmithing" would be false.
AltStableProfessionsDB[H].profs[164] = { rank = 50, max = 75, full = 1, known = { [3100] = true } }
tip = tipFor(5555)
check("a profession only a hidden alt has is not 'nobody has'", tip["AltStable"] == nil, tostring(tip["AltStable"]))
AltStableProfessionsDB[H].profs[164] = nil

tip = tipFor(118)
eq("a crafted item lists who can craft it across every recipe, once each", tip["Can craft"], "Alder, Birch")
eq("  under 'Can craft', never 'Crafted by' (#590: that reads as this copy's maker)", tip["Crafted by"], nil)
eq("a crafted item nobody can make gets no line", tipFor(2456)["Can craft"], nil)
check("the crafters line is on by default", T.CraftersTooltipOn())
AltStable.SetConfigValue("professionsCraftersTooltip", false)
eq("turned off, a crafted item gets no line (#590)", tipFor(118)["Can craft"], nil)
check("  and a recipe item keeps its lines", next(tipFor(5555)) ~= nil)
AltStable.SetConfigValue("professionsCraftersTooltip", nil)
eq("back on, the line is back", tipFor(118)["Can craft"], "Alder, Birch")

-- A recipe on two lines was judged on each of them (an alt knowing it through
-- the second was "Known"). LibForeverRecipes keeps one line per recipe, and no
-- recipe had two (Codex checked all 2191 for #697): the plugin reads the one.
AltStableRecipeData.recipes[7000] = { skill = { 165, 197 }, learn = 40, makes = 5000, items = { 7777 } }
RecipesChanged()
T.ResetState()
eq("a recipe is on the library's one line", table.concat(T.RD.Recipe(7000).skill, ","), "165")
local ASH = "Player-Ash"
AltStableDB[ASH] = { guid = ASH, name = "Ash", class = "WARRIOR" }
AltStableProfessionsDB[ASH] = { stamp = 1, profs = {
    [165] = { rank = 60, max = 75, full = 1, known = { [7000] = true } } } }
tip = tipFor(7777)
eq("  known on it is known", tip["Known by"], "Ash")
AltStableDB[ASH], AltStableProfessionsDB[ASH] = nil, nil

-- Two patterns teach one recipe at different ranks (Guardian Cloak: 125 and 160;
-- Codex review of #634): each pattern's tooltip judges by its own rank.
AltStableRecipeData.recipes[7153] = { skill = { 171 }, learn = 50, makes = 5966, items = { 4295, 5974 },
                                      ilearn = { 5974, 100 } }
RecipesChanged()
T.ResetState()
tip = tipFor(5974)
eq("the pattern that asks more: an alt under its rank is too low", tip["Skill too low"], "Birch (60, needs 100), Cedar (20, needs 100)")
eq("  and only those at it meet the skill", tip["Meets skill"], "Alder (120)")
tip = tipFor(4295)
eq("the other pattern: the recipe's own requirement", tip["Meets skill"], "Alder (120), Birch (60)")
eq("  and its 'needs'", tip["Skill too low"], "Cedar (20, needs 50)")
AltStableRecipeData.recipes[7153] = nil
RecipesChanged()
T.ResetState()

-- Name lists stop at four: a tooltip line does not wrap.
local many = {}
for i = 1, 6 do many[i] = { name = "Alt" .. i, class = "MAGE" } end
local listed = T.NameList(many):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
eq("six names show as four and '+2'", listed, "Alt1, Alt2, Alt3, Alt4, +2")

-- Through the hook, the way the client calls it - including a tooltip whose
-- payload carries no id (the item comes from the tooltip's link).
local lines = {}
local tt = WoW.makeFrame()
tt.AddLine = function(_, text) lines[#lines + 1] = tostring(text) end
tt.AddDoubleLine = function(_, l, r) lines[#lines + 1] = tostring(l) .. "|" .. tostring(r) end
for _, fn in ipairs(ttCalls) do fn(tt, { id = 3396 }) end
local firstCount = #lines
check("the hook appends the lines", firstCount >= 5, table.concat(lines, " / "))
lines = {}
tt.GetItem = function() return "Recipe", "|cff1eff00|Hitem:3396::::::::60:::::|h[Recipe]|h|r" end
for _, fn in ipairs(ttCalls) do fn(tt, {}) end
eq("with no id in the payload, the item comes from the tooltip's link", #lines, firstCount)
tt.GetItem = nil
lines = {}
AltStable.SetConfigValue("professionsTooltips", false)
for _, fn in ipairs(ttCalls) do fn(tt, { id = 3396 }) end
eq("with the option off, nothing is appended", #lines, 0)
AltStable.SetConfigValue("professionsTooltips", nil)
lines = {}
for _, fn in ipairs(ttCalls) do fn(tt, { id = 424242 }) end
eq("an unrelated item gets nothing, not even a blank line", #lines, 0)

-- The layout (#542): one per line unless Options says side by side.
local function plainLines() local out = {} for i, l in ipairs(lines) do out[i] = l:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end return out end
local groups = AT.TooltipGroups(3396)
check("the recipe's groups carry names, not text", groups[1] and groups[1].names and #groups[1].names > 0)
lines = {}
for _, fn in ipairs(ttCalls) do fn(tt, { id = 3396 }) end
local pl = plainLines()
eq("unset, one per line: the group's name on a line of its own", pl[2], groups[1].label)
check("  then a character per line, indented", (pl[3] or ""):find("^  ") ~= nil, pl[3])
local sideLine = false
for _, l in ipairs(pl) do if l:find("^" .. groups[1].label .. "|") then sideLine = true end end
check("  never the group and its names on one line", not sideLine)
AltStable.SetConfigValue("professionsTooltipLayout", "side")
lines = {}
for _, fn in ipairs(ttCalls) do fn(tt, { id = 3396 }) end
pl = plainLines()
check("side by side: the group and its names on one line, as before",
      (pl[2] or ""):find("^" .. groups[1].label .. "|") ~= nil, pl[2])
AltStable.SetConfigValue("professionsTooltipLayout", nil)

-- The renderer itself (Core), with a fixed list: one per line caps at eight,
-- side by side at four; a detail goes right, or in brackets.
do
    local out = {}
    local fake = {
        AddLine = function(_, t) out[#out + 1] = tostring(t) end,
        AddDoubleLine = function(_, l, r) out[#out + 1] = tostring(l) .. "|" .. tostring(r) end,
    }
    local names = {}
    for i = 1, 10 do names[i] = { name = "Alt" .. i, detail = (i == 1) and "150, needs 225" or nil } end
    AltStable.AppendRecipeGroups(fake, { { label = "Skill too low", names = names },
                                          { label = "AltStable", text = "No alt has Alchemy" } }, "lines")
    eq("one per line: a blank line first", out[1], " ")
    eq("  the group's name", out[2], "Skill too low")
    eq("  a character, its detail on the right", out[3], "  Alt1|150, needs 225")
    eq("  no detail: nothing on the right", out[4], "  Alt2|")
    eq("  eight, then how many more", out[11], "  and 2 more")
    eq("  a line of its own stays one", out[12], "AltStable|No alt has Alchemy")
    out = {}
    AltStable.AppendRecipeGroups(fake, { { label = "Skill too low", names = names } }, "side")
    eq("side by side: four, the detail in brackets, then +N", out[2],
       "Skill too low|Alt1 (150, needs 225), Alt2, Alt3, Alt4, +6")
    out = {}
    AltStable.AppendRecipeGroups(fake, {}, "lines")
    eq("no group: nothing, not even the blank line", #out, 0)
    local exactly = {}
    for i = 1, 8 do exactly[i] = { name = "B" .. i } end
    out = {}
    AltStable.AppendRecipeGroups(fake, { { label = "Known by", names = exactly } }, "lines")
    eq("exactly eight: all of them, no 'more'", #out, 10)
    eq("the layout: one per line unless set to side", AltStable.RecipeTooltipLayout(), "lines")

    -- The item counts' Faction and Ruleset boxes and their layout (#780).
    local db = { me = { faction = "Alliance" }, ally = { faction = "Alliance" }, odd = {},
                 orc = { faction = "Horde" }, troll = { faction = "Horde" } }
    local who = { { name = "Ally", guid = "ally", detail = "150" }, { name = "Orc", guid = "orc", detail = "200" },
                  { name = "Troll", guid = "troll" }, { name = "Odd", guid = "odd" } }
    local held = { AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipScope }
    local function drawn(list, layout)
        out = {}
        AltStable.AppendRecipeGroups(fake, { { label = "Meets skill", names = list } }, layout, "me", db)
        return (table.concat(out, " / ", 2):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    end
    local function set(same, scope) AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipScope = same, scope end
    local horde = { who[2], who[3] }
    set(nil, "side")
    eq("no box ticked: everyone, as before", drawn(who, "side"), "Meets skill|Ally (150), Orc (200), Troll, Odd")
    set(true, "all")
    eq("One list: everyone, whatever the boxes", drawn(who, "side"), "Meets skill|Ally (150), Orc (200), Troll, Odd")
    set(true, "side")
    eq("Summarize: ours by name (one not known is kept), the rest counted", drawn(who, "lines"),
       "Meets skill /   Ally|150 /   Odd| /   +2 Horde characters")
    eq("  side by side", drawn(who, "side"), "Meets skill|Ally (150), Odd, +2 Horde characters")
    eq("  one", drawn({ who[2] }, "side"), "Meets skill|+1 Horde character")
    eq("  nobody of ours: the group still says who", drawn(horde, "lines"), "Meets skill /   +2 Horde characters")
    set(true, "both")
    local label = "Other faction \194\183 Horde"
    eq("Separate groups: ours, then the others under their name", drawn(who, "lines"),
       "Meets skill /   Ally|150 /   Odd| /   " .. label .. " /   Orc|200 /   Troll|")
    eq("  side by side", drawn(who, "side"), "Meets skill|Ally (150), Odd /   " .. label .. "|Orc (200), Troll")
    eq("  nobody of ours, side by side", drawn(horde, "side"), "Meets skill /   " .. label .. "|Orc (200), Troll")
    set(held[1], held[2])

    -- What the plugin hands over says whose each name is.
    local all = true
    for _, g in ipairs(AT.TooltipGroups(3396)) do
        for _, e in ipairs(g.names or {}) do if not e.guid then all = false end end
    end
    check("every name in the plugin's groups has its character", all)
end

AltStable.IsCharacterHidden = realHidden2
AltStableRecipeData = savedData
RecipesChanged()
T.ResetState()

------------------------------------------------------------
-- The panel builds and fills, and the wheel goes where the pointer is
------------------------------------------------------------

-- Anchored beside the sidebar's edge through the sheet's helper (#150), so
-- it follows a collapse. Declining here keeps the fixed-offset fallback.
local besideSidebar
AltStable.AnchorBesideSidebar = function(region) besideSidebar = region; return false end
readModelState()
-- The filter last picked comes back when the tab is built (#385).
eq("no saved filter is All", T.SavedFilter(), "all")
AltStableConfig.professionsFilter = "nonsense"
eq("  nor is one the tab doesn't have", T.SavedFilter(), "all")
AltStableConfig.professionsFilter = "known"
local main = CreateFrame("Frame", nil, UIParent)
local ok, err = pcall(function() plugin.OnActivate(main) end)
-- The item-tooltip box is a lasting preference: Options > Item tooltips has
-- it, the tab's filters no longer do (#534).
check("the tab has no item-tooltip box of its own", AT.tipsCheck == nil)
-- The filters say what they list: Missing and Unknown to all apart (#534).
eq("the Nobody filter reads Unknown to all", AT.filterButtons.nobody.text:GetText(), "Unknown to all")
check("  its button is as wide as its words", AT.filterButtons.nobody:GetWidth()
      >= AT.filterButtons.nobody.text:GetStringWidth() + 12)
eq("  a short one keeps 58", AT.filterButtons.all:GetWidth(), 58)
local _, _, _, nx = AT.filterButtons.nobody:GetPoint(1)
local _, _, _, mx = AT.filterButtons.missing:GetPoint(1)
eq("  the next starts after it", select(4, AT.filterButtons.craftable:GetPoint(1)),
   nx + AT.filterButtons.nobody:GetWidth() + 4)
eq("  and Unknown to all after Missing", nx, mx + AT.filterButtons.missing:GetWidth() + 4)
AT.filterButtons.missing:GetScript("OnEnter")(AT.filterButtons.missing)
check("  Missing's hover tells it from Unknown to all",
      (WoW.tooltipText and WoW.tooltipText() or AT.filterButtons.missing.tip):find("Not the same as Unknown to all", 1, true) ~= nil)
AT.filterButtons.missing:GetScript("OnLeave")(AT.filterButtons.missing)
check("  Unknown to all's says an unscanned alt may still know one",
      AT.filterButtons.nobody.tip:find("not scanned yet, or one not shown (hidden, or on another ruleset), may still know", 1, true) ~= nil
      and AT.filterButtons.nobody.tip:find("none of the characters shown", 1, true) ~= nil)
eq("a saved Known opens the tab on Known (#385)", AT.filter, "known")
eq("  and lists only what the alts know", ids(AT.rows or {}), "2329,2330,2331")
AT.filterButtons.all:GetScript("OnClick")(AT.filterButtons.all)
eq("picking All saves it", AltStableConfig.professionsFilter, "all")
eq("  and shows it", AT.filter, "all")
AT.filterButtons.missing:GetScript("OnClick")(AT.filterButtons.missing)
eq("picking another filter saves that one", AltStableConfig.professionsFilter, "missing")
AT.filterButtons.all:GetScript("OnClick")(AT.filterButtons.all)
AltStableConfig.professionsFilter = nil
check("the panel anchors beside the sidebar's edge (#150)", besideSidebar ~= nil)
check("  and re-lays out when the window changes size", type(plugin.OnResize) == "function")
AltStable.AnchorBesideSidebar = nil
check("the tab activates without an error", ok, tostring(err))
check("  and shows rows", AT.rows and #AT.rows > 0)
AT.cardData = {}
for i = 1, 8 do AT.cardData[i] = cards[1] end
-- Room for 5 of its 9 rows (All characters and 8): (200 - 24 - 4) / 34.
AT.charsPane._GetHeight = 200
AT.charStart, AT.scrollRow = 0, 0
AT.OnWheel(-1, true)
eq("the wheel over the characters scrolls them (#723)", AT.charStart, 1)
eq("  and not the list", AT.scrollRow, 0)
for _ = 1, 10 do AT.OnWheel(-1, true) end
eq("  to the last of them, no further", AT.charStart, 4)
AT.OnWheel(-1, false)
eq("the wheel elsewhere scrolls the list", AT.charStart, 4)
AT.charsPane._GetHeight = nil
AT.charStart = 0
ok, err = pcall(function() plugin.OnDeactivate(main) end)
check("  and deactivates", ok, tostring(err))

-- Its size (#150): a preferred width asked for on opening, then a floor it
-- never had - so it opens the same whichever tab came before - and the floor
-- again when the window changes under it (the sidebar expanding).
do
    local calls = {}
    local heldReq, heldMin = AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize
    AltStable.RequestPluginSize = function(w) calls[#calls + 1] = "pref " .. w end
    AltStable.EnsureWindowMinSize = function(w, h) calls[#calls + 1] = "floor " .. w .. "x" .. h end
    local sidebarW = (AltStable.LAYOUT and AltStable.LAYOUT.SIDEBAR_WIDTH) or 230
    local titleH = (AltStable.LAYOUT and AltStable.LAYOUT.TITLE_H) or 30
    plugin.OnActivate(main)
    eq("opening asks for the preferred width, then the floor",
       calls[1] .. "," .. tostring(calls[2]),
       "pref " .. AT.PREFERRED_PANEL_W .. ",floor " .. (sidebarW + 1 + AT.MIN_PANEL_W) .. "x" .. (titleH + 1 + AT.MIN_PANEL_H))
    check("  the preferred width holds a recipe row with its four names", AT.PREFERRED_PANEL_W >= 700)
    calls = {}
    plugin.OnResize()
    eq("a resize asks for the floor again", calls[1] and calls[1]:sub(1, 5), "floor")
    -- Favor (#270), now under Filters (#723), drives the same filter BuildRows takes.
    check("the Filters button is built", AT.filtersButton ~= nil)
    local function menuText(list, id)
        for _, e in ipairs(list) do if e.id == id then return e.text end end
    end
    local entries = AT.FilterOptionEntries()
    check("  its menu has Not from a trainer and Favor, both off",
          menuText(entries, "drops"):find("Not from a trainer", 1, true) and menuText(entries, "favor"):find("Favor", 1, true)
          and menuText(entries, "drops"):find(":60:60:60|t", 1, true) and menuText(entries, "favor"):find(":60:60:60|t", 1, true))
    local shownMenu
    local realShow = AltStable.ShowMenu
    AltStable.ShowMenu = function(list, onPick, again, opts) shownMenu = { list = list, pick = onPick, again = again, opts = opts }; return true end
    AT.filtersButton:GetScript("OnClick")(AT.filtersButton)
    check("  a click opens it under the button, staying open while options are ticked",
          shownMenu and shownMenu.opts.anchor == AT.filtersButton and type(shownMenu.again) == "function")
    AltStable.ShowMenu = realShow
    local heldLine = AT.line
    AT.line = 171
    shownMenu.pick("favor")
    check("  ticking Favor filters on Favor", AT.onlyFavor == true)
    eq("  and the tab shows only what Favor buys", ids(AT.rows or {}), "2332")
    check("  its tick shown when the menu is shown again", menuText(shownMenu.again(), "favor"):find(":255:255:255|t", 1, true))
    check("  the button counts it", (AT.filtersButton:GetText() or ""):find("Filters (1)", 1, true), AT.filtersButton:GetText())
    shownMenu.pick("drops")
    check("  and both", (AT.filtersButton:GetText() or ""):find("Filters (2)", 1, true) and AT.onlyDrops == true)
    shownMenu.pick("drops"); shownMenu.pick("favor")
    check("  unticking them lets everything back", AT.onlyFavor == false and AT.onlyDrops == false
          and not (AT.filtersButton:GetText() or ""):find("(", 1, true))
    AT.line = heldLine
    AT.Refresh()
    plugin.OnDeactivate(main)
    AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize = heldReq, heldMin
end

------------------------------------------------------------
-- The wishlist (#271): a star per alt, on its own snapshot
------------------------------------------------------------

-- Alder is ours (scanned here), Birch is played on another account, Umber
-- was never scanned by the plugin.
local function wishState()
    readModelState()
    AltStableDB[A].scannedHere, AltStableDB[A].lastUpdate = true, 50
    AltStableDB[U].scannedHere = true
    AltStableProfessionsDB[A].stamp = 10
    AltStableProfessionsDB[A].profs[171].known = { [2329] = true }
end
local function wishes(guid)
    local e = AltStableProfessionsDB[guid]
    local t = {}
    for id in pairs(e and e.wish or {}) do t[#t + 1] = id end
    table.sort(t)
    return table.concat(t, ",")
end

wishState()
WoW.now = 1700000000
check("our own alt can be starred for", T.CanWish(A))
check("  not one played on another account", not T.CanWish(B))
check("  nor one the plugin has no snapshot of (an entry would say 'has no professions')", not T.CanWish(U))
local seqBefore = AltStable._live and AltStable._live.seq
check("starring a recipe it lacks", T.SetWish(A, 2332, true))
eq("  a change made here, counted for the live sync (#603)", AltStable._live and AltStable._live.seq, (seqBefore or 0) + 1)
eq("  stores it on its snapshot", wishes(A), "2332")
eq("  under a new stamp, so peers take it", AltStableProfessionsDB[A].stamp, 1700000000)
check("  and it wants it", T.Wants(A, 2332))
eq("  without touching its Last Online: Alder is not the one being played", AltStableDB[A].lastUpdate, 50)
eq("  but marked changed, so the next delta carries it (#422)", AltStableDB[A].changedAt, 1700000000)
WoW.now = 1700000001
check("starring it again changes nothing", not T.SetWish(A, 2332, true))
eq("  not even the stamp", AltStableProfessionsDB[A].stamp, 1700000000)
eq("  nor the change mark", AltStableDB[A].changedAt, 1700000000)
WoW.now = 1700000000
check("a recipe it knows cannot be starred", not T.SetWish(A, 2329, true))
eq("  and is not stored", wishes(A), "2332")
check("a recipe on another account's alt cannot be starred here", not T.SetWish(B, 2332, true))
eq("  so its snapshot is untouched", AltStableProfessionsDB[B].wish, nil)
eq("  stamp included", AltStableProfessionsDB[B].stamp, 1)
check("nor one for an alt with no snapshot", not T.SetWish(U, 2332, true))
eq("  which gets none", AltStableProfessionsDB[U], nil)
AltStableProfessionsDB[U] = { profs = {} }   -- an entry not yet stamped is not a snapshot
check("  nor an entry without a stamp (stamping it would say 'has no professions')",
      not T.CanWish(U) and not T.SetWish(U, 2332, true))
eq("  which stays unstamped", AltStableProfessionsDB[U].stamp, nil)
AltStableProfessionsDB[U] = nil
check("a bad id is refused", not T.SetWish(A, "x", true))
WoW.now = 1700000005
check("unstarring", T.SetWish(A, 2332, false))
eq("  leaves no empty list behind", AltStableProfessionsDB[A].wish, nil)
eq("  and moves the stamp too", AltStableProfessionsDB[A].stamp, 1700000005)
eq("  and the change mark", AltStableDB[A].changedAt, 1700000005)
check("unstarring what is not starred changes nothing", not T.SetWish(A, 2332, false))
eq("  not even the stamp", AltStableProfessionsDB[A].stamp, 1700000005)
T.SetWish(A, 2331, false)
eq("  with others starred neither", wishes(A), "")

-- The character being played: its record has to move, or the star never
-- rides a delta.
AltStableDB[ME] = { guid = ME, name = "Me", class = "MAGE", lastUpdate = 7, scannedHere = true }
AltStableProfessionsDB[ME] = { stamp = 3, profs = { [171] = { rank = 60, max = 75, full = 3, known = {} } } }
WoW.now = 1700000100
T.SetWish(ME, 2330, true)
eq("starring for the character being played marks it for the next sync", AltStableDB[ME].lastUpdate, 1700000100)
eq("  through its Last Online, not the change mark", AltStableDB[ME].changedAt, nil)

-- #422: an offline alt's star reaches a peer whose watermark is past the
-- alt's Last Online, and only once that peer has moved past the star.
do
    local saved = AltStableConfig.sendAllAccounts
    AltStableConfig.sendAllAccounts = true
    AltStableDB[A].lastUpdate = 1000
    WoW.now = 1700000300
    check("starring the offline alt", T.SetWish(A, 2332, true))
    local function sent(since)
        local payload = Core.SerializeFullDB(false, since)
        return payload:find("guid:" .. A, 1, true) ~= nil, payload
    end
    local inDelta, payload = sent(1700000200)
    check("a delta from below the star carries the starred alt", inDelta)
    check("  with its snapshot, wish included", payload:find("plugin_professions:", 1, true) ~= nil
          and payload:find("w=2332", 1, true) ~= nil)
    check("a delta from past the star leaves it out", not (sent(1700000301)))
    AltStableConfig.sendAllAccounts = saved
end

-- A snapshot that still holds a star on a known recipe (one from before it
-- was learned) shows no star.
AltStableProfessionsDB[B].wish = { [2329] = true, [2330] = true }
check("a starred recipe the alt knows is not wanted", not T.Wants(B, 2329))
check("  one it does not know is", T.Wants(B, 2330))
check("  one not starred is not", not T.Wants(B, 2331))
check("  nor anything for an alt with no snapshot", not T.Wants(U, 2330))
AltStableProfessionsDB[B].wish = { [7000] = true }
AltStableProfessionsDB[B].profs[197] = { rank = 50, max = 75, full = 1, known = { [7000] = true } }
check("  known through another of its professions counts too", not T.Wants(B, 7000))
AltStableProfessionsDB[B].profs[197] = nil

-- Cleared once learned: by a scan and by NEW_RECIPE_LEARNED.
fresh()
setAlchemy({ [2329] = { name = "A", learned = true }, [2330] = { name = "B", learned = false },
             [2331] = { name = "C", learned = false } })
T.RefreshOwnership()
T.OnShow(); WoW.flushTimers()
local mine = AltStableProfessionsDB[ME]
WoW.now = WoW.now + 10
check("a recipe it does not know yet is starred", T.SetWish(ME, 2330, true) and T.SetWish(ME, 2331, true))
WoW.tradeSkill.recipes[2330].learned = true
WoW.now = WoW.now + 10
local before = mine.stamp
T.ScheduleScan(); WoW.flushTimers()
eq("a scan that finds it learned clears its star", wishes(ME), "2331")
check("  under a new stamp", mine.stamp > before)
-- A star on a known recipe the store holds (an older client's snapshot of our
-- own alt): the next scan clears it, and that alone is a change.
mine.wish[2329] = true
WoW.now = WoW.now + 10
before = mine.stamp
T.ScheduleScan(); WoW.flushTimers()
eq("a scan with nothing new still clears a star on a known recipe", wishes(ME), "2331")
check("  and stamps it, so peers drop it too", mine.stamp > before)
T.OnClose()
T.OnRecipeLearned(2331)
eq("learning it with the window shut clears it too", mine.wish, nil)
check("  and it is known", mine.profs[171].known[2331])
mine.wish = { [2330] = true }
T.OnRecipeLearned(2331)
eq("a learned event for a recipe already known changes nothing", wishes(ME), "2330")

-- Sync: w= sits before p=, which every parser reads from the end.
fresh()
AltStableDB = { [ALT] = { guid = ALT, name = "Brewer" } }
AltStableProfessionsDB = { [ALT] = { stamp = 40, wish = { [2331] = true, [2330] = true },
    profs = { [171] = { rank = 60, max = 75, full = 40, known = { [2329] = true } } } } }
local wblob = T.SerializePlayer(ALT)
eq("the wishlist goes out, sorted, before p=", wblob, "v1|s=40|w=2330,2331|p=171:60:75:40:2329")
AltStableProfessionsDB[ALT].wish = {}
eq("an empty one is not sent at all", T.SerializePlayer(ALT), "v1|s=40|p=171:60:75:40:2329")
-- What a build before #271 makes of it: the same patterns its DeserializePlayer
-- and ParseProfs used. It reads the stamp and the recipes, and skips w=.
do
    local rest = wblob:match("^v1|(.*)$")
    eq("an older parser still reads the stamp", tonumber(rest:match("^s=(%d+)")), 40)
    local profStr = rest:match("|p=([^|]*)$")
    eq("  and the recipes", profStr, "171:60:75:40:2329")
    check("  which parse as before", T.ParseProfs(profStr) and T.ParseProfs(profStr)[171].known[2329])
end
AltStableProfessionsDB = {}
T.DeserializePlayer(ALT, wblob)
eq("received, the wishlist is stored", wishes(ALT), "2330,2331")
check("  with the recipes", AltStableProfessionsDB[ALT].profs[171].known[2329])
T.DeserializePlayer(ALT, "v1|s=41|p=171:60:75:41:2329")
eq("a newer snapshot without w= has no wishes: the owner unstarred them", AltStableProfessionsDB[ALT].wish, nil)
T.DeserializePlayer(ALT, "v1|s=42|w=|p=171:60:75:42:2329")
eq("an empty w= is no wishes", AltStableProfessionsDB[ALT].wish, nil)
eq("  and the snapshot is taken", AltStableProfessionsDB[ALT].stamp, 42)
T.DeserializePlayer(ALT, "v1|s=43|w=2330,x|p=171:60:75:43:2329")
eq("a malformed w= keeps what we have", AltStableProfessionsDB[ALT].stamp, 42)
T.DeserializePlayer(ALT, "v1|s=44|w=0x10|p=171:60:75:44:2329")
eq("  hex included", AltStableProfessionsDB[ALT].stamp, 42)
T.DeserializePlayer(ALT, "v1|s=45|w=2332|p=171:60:75:45:2329")
eq("a valid one after it is taken", wishes(ALT), "2332")
eq("ParseWish: none", T.ParseWish("s=1|p="), nil)

-- Through the core, both ways, and a relay hop.
ownerState(100, 1000, { [2329] = true })
AltStableProfessionsDB[ALT].wish = { [2331] = true }
local wA = send(0)
local wbDB, wbPDB = {}, {}
receive(wA, wbDB, wbPDB)
eq("through the core, the alt's wishlist arrives", wbPDB[ALT] and wbPDB[ALT].wish and wbPDB[ALT].wish[2331], true)
AltStableDB, AltStableProfessionsDB = wbDB, wbPDB
local wB = send(500)
local wcDB, wcPDB = {}, {}
receive(wB, wcDB, wcPDB)
eq("  and one relay hop later", wcPDB[ALT] and wcPDB[ALT].wish and wcPDB[ALT].wish[2331], true)

-- The rows: who wants each, the Wishlist filter, the star.
wishState()
AltStableProfessionsDB[A].wish = { [2332] = true }
AltStableProfessionsDB[B].wish = { [2331] = true, [2332] = true }
eq("Wishlist: what anyone wants", ids(T.BuildRows({ line = 171, filter = "wishlist" })), "2331,2332")
eq("  focused on Alder, only Alder's", ids(T.BuildRows({ line = 171, filter = "wishlist", focus = A })), "2332")
eq("  focused on Umber, nothing", ids(T.BuildRows({ line = 171, filter = "wishlist", focus = U })), "")
-- A search spans every profession, also ones the selected alt does not have:
-- there the selected alt is still the one whose stars are listed.
do
    local SMITH = "Player-Smith"
    AltStableDB[SMITH] = { guid = SMITH, name = "Smith", class = "WARRIOR" }
    AltStableProfessionsDB[SMITH] = { stamp = 1, wish = { [3101] = true },
        profs = { [164] = { rank = 40, max = 75, full = 1, known = { [3100] = true } } } }
    local heldNames = WoW.spellNames
    WoW.spellNames = { [2332] = "Copper Elixir", [3101] = "Rough Copper Vest" }
    for k in pairs(T.names) do T.names[k] = nil end
    eq("a search with Alder selected lists Alder's stars only, across professions",
       ids(T.BuildRows({ line = 171, search = "copper", filter = "wishlist", focus = A })), "2332")
    eq("  with nobody selected, everyone's", ids(T.BuildRows({ line = 171, search = "copper", filter = "wishlist" })),
       "3101,2332")
    WoW.spellNames = heldNames
    for k in pairs(T.names) do T.names[k] = nil end
    AltStableDB[SMITH], AltStableProfessionsDB[SMITH] = nil, nil
end
local wrows = {}
for _, r in ipairs(T.BuildRows({ line = 171 })) do wrows[r.id] = r end
local function names(list) local t = {} for _, o in ipairs(list or {}) do t[#t + 1] = o.name end return table.concat(t, ",") end
eq("each row says who wants it", names(wrows[2332].wantedBy), "Alder,Birch")
eq("  one nobody wants, nobody", names(wrows[2330].wantedBy), "")
local fr = {}
for _, r in ipairs(T.BuildRows({ line = 171, focus = A })) do fr[r.id] = r end
local function star(r) local s, c = T.StarState(r); return tostring(s) .. "/" .. tostring(c) end
eq("Alder in focus, a recipe it wants: a lit star it can clear", star(fr[2332]), "on/true")
eq("  one it lacks: an unlit star to click", star(fr[2330]), "off/true")
eq("  one it knows: no star", star(fr[2329]), "nil/false")
local br = {}
for _, r in ipairs(T.BuildRows({ line = 171, focus = B })) do br[r.id] = r end
eq("Birch (another account) in focus, a recipe it wants: lit, not clickable", star(br[2331]), "on/false")
eq("  one it lacks: nothing to click here", star(br[2330]), "nil/false")
eq("no focus, a recipe someone wants: lit, not clickable", star(wrows[2331]), "on/false")
eq("  one nobody wants: no star", star(wrows[2330]), "nil/false")

-- Clicking: through the button's script, as the client calls it.
local function starButton(r) return { GetParent = function() return { row = r } end } end
T.StarOnClick(starButton(fr[2330]))
eq("a click on an unlit star stars it for the alt in focus", wishes(A), "2330,2332")
T.StarOnClick(starButton(fr[2332]))
eq("a click on a lit one clears it", wishes(A), "2330")
T.StarOnClick(starButton(br[2331]))
eq("a click on another account's alt's star does nothing", wishes(B), "2331,2332")
T.StarOnClick(starButton(wrows[2331]))
eq("  nor one with nobody in focus", wishes(A) .. ";" .. wishes(B), "2330;2331,2332")
T.StarOnClick(starButton(fr[2329]))
eq("  nor one on a known recipe", wishes(A), "2330")
local okNil = pcall(T.StarOnClick, starButton(nil))
check("  nor a button with no row", okNil)

local function hover(r)
    WoW.tooltipLines = {}
    T.StarOnEnter(starButton(r))
    return (table.concat(WoW.tooltipLines, " / "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
check("the star's tooltip says who wants it", hover(wrows[2332]):find("Wanted by|Alder, Birch", 1, true), hover(wrows[2332]))
check("  and, with nobody in focus, how to star", hover(wrows[2330]):find("Pick a character to star", 1, true))
check("  with an alt of ours in focus, what a click does", hover(fr[2332]):find("Click: wanted by Alder", 1, true),
      hover(fr[2332]))
check("  and on one it starred, that a click clears it",
      hover(fr[2330]):find("Click: no longer wanted by Alder", 1, true), hover(fr[2330]))
check("  on another account's alt, where to star it", hover(br[2330]):find("another account", 1, true))
check("  on a known recipe, that it is known", hover(fr[2329]):find("Alder knows it", 1, true))

-- With no card selected, the star is the played character's where it has the
-- profession (#365); elsewhere it only shows that someone wants the recipe.
do
    local heldDB, heldPDB = {}, {}
    for k, v in pairs(AltStableDB) do heldDB[k] = v end
    for k, v in pairs(AltStableProfessionsDB) do heldPDB[k] = v end
    AltStableDB[ME] = { guid = ME, name = "Mira", class = "MAGE", scannedHere = true, lastUpdate = 1 }
    AltStableProfessionsDB[ME] = { stamp = 5, profs = { [171] = { rank = 30, max = 75, full = 5,
        known = { [2329] = true, [2331] = true } } } }
    AltStableProfessionsDB[A].wish = { [2331] = true }
    local mr = {}
    for _, r in ipairs(T.BuildRows({ line = 171 })) do mr[r.id] = r end
    eq("no card selected: a recipe the played character lacks has a star to click", star(mr[2330]), "off/true")
    T.StarOnClick(starButton(mr[2330]))
    eq("  and the click stars it for that character", wishes(ME), "2330")
    eq("  which lights it", star(mr[2330]), "on/true")
    check("  its tooltip says for whom", hover(mr[2330]):find("Click: no longer wanted by Mira", 1, true), hover(mr[2330]))
    eq("  one it knows that someone else wants still shows lit, not clickable", star(mr[2331]), "on/false")
    eq("  one it knows that nobody wants, no star", star(mr[2329]), "nil/false")
    local sr = {}
    for _, r in ipairs(T.BuildRows({ line = 171, search = "", focus = B })) do sr[r.id] = r end
    eq("a card selected: its alt's star, not the played character's", star(sr[2330]), "nil/false")
    -- A search with a card selected reaches lines its alt lacks: no star there,
    -- not the played character's, not anyone's.
    local other = { id = 3101, owners = { { guid = ME, known = {} } }, wantedBy = { { name = "X" } }, selected = B }
    eq("  on a line its alt lacks, nothing", star(other), "nil/false")
    T.StarOnClick(starButton(other))
    eq("  and a click there stars nothing", wishes(ME), "2330")
    AltStableDB, AltStableProfessionsDB = heldDB, heldPDB
end

-- The item tooltip: Wanted by, above Known by.
do
    local savedData2 = AltStableRecipeData
    AltStableRecipeData = { source = "wish tooltip test", recipes = {
        [2331] = { skill = { 171 }, learn = 50, makes = 2455, items = { 3396 } },
    } }
    RecipesChanged()
    T.ResetState()
    wishState()
    AltStableProfessionsDB[A].profs[171].known[2331] = nil
    AltStableProfessionsDB[A].wish = { [2331] = true }
    AltStableProfessionsDB[B].wish = { [2331] = true }
    local plain = function(x) return (x:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local function labels()
        local t = {}
        for _, l in ipairs(T.TooltipLines(3396)) do t[#t + 1] = plain(l[1]) .. "=" .. plain(l[2]) end
        return table.concat(t, "; ")
    end
    check("a recipe item says who wants it", labels():find("Wanted by=Alder, Birch", 1, true), labels())
    check("  above Known by and the skill lines", labels():find("^Wanted by="), labels())
    AltStableProfessionsDB[B].profs[171].known[2331] = true
    check("  never naming an alt that knows it", labels():find("Wanted by=Alder;", 1, true), labels())
    local realHidden3 = AltStable.IsCharacterHidden
    AltStable.IsCharacterHidden = function(guid) return guid == A end
    check("  nor a hidden one", not labels():find("Wanted by", 1, true), labels())
    AltStable.IsCharacterHidden = realHidden3
    check("the option is on by default", T.WishTooltipOn())
    AltStable.SetConfigValue("professionsWishTooltip", false)
    check("turned off, the line goes", not labels():find("Wanted by", 1, true), labels())
    check("  and the rest stays", labels():find("Known by=Birch", 1, true), labels())
    AltStable.SetConfigValue("professionsWishTooltip", nil)
    AltStableRecipeData = savedData2
    RecipesChanged()
    T.ResetState()
end

-- In the tab: the Wishlist button, the stars drawn, and the row's tooltip.
do
    wishState()
    AltStableProfessionsDB[A].wish = { [2332] = true }
    local hasWish = false
    for _, f in ipairs(T.FILTERS) do if f[1] == "wishlist" then hasWish = f[2] == "Wishlist" end end
    check("there is a Wishlist filter", hasWish)
    local heldReq, heldMin = AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize
    AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize = nil, nil
    plugin.OnActivate(main)
    AT.line, AT.focus, AT.search, AT.filter, AT.onlyDrops, AT.onlyFavor = 171, A, "", "all", false, false
    AT.Refresh()
    local b = AT.filterButtons.wishlist
    check("  as a button in the tab", b ~= nil)
    if b then
        b:GetScript("OnClick")(b)
        eq("  which filters on it", ids(AT.rows or {}), "2332")
    end
    local w = AT.rowsPool[1]
    check("the panel draws nothing past its edge (#702)", w:GetParent()._clipsChildren == true)
    check("the row draws a lit star", w and w.star and w.star.tex:IsShown()
          and w.star.tex._atlas == "auctionhouse-icon-favorite", w and w.star and tostring(w.star.tex._atlas))
    eq("  at full strength, since a click clears it", w and w.star.tex:GetAlpha(), 1)
    AT.filter = "all"; AT.Refresh()
    local drawn = {}
    for _, row in ipairs(AT.rowsPool) do
        if row:IsShown() and row.row then drawn[row.row.id] = row end
    end
    check("an unlit star where one could be clicked", drawn[2330] and drawn[2330].star.tex:IsShown()
          and drawn[2330].star.tex._atlas == "auctionhouse-icon-favorite-off")
    check("  none on a known recipe", drawn[2329] and not drawn[2329].star.tex:IsShown())
    if drawn[2330] then
        drawn[2330].star:GetScript("OnClick")(drawn[2330].star)
        eq("clicking the drawn star stars it", wishes(A), "2330,2332")
        local again = {}
        for _, row in ipairs(AT.rowsPool) do if row:IsShown() and row.row then again[row.row.id] = row end end
        check("  and the tab redraws it lit", again[2330] and again[2330].star.tex._atlas == "auctionhouse-icon-favorite")
    end
    -- The mouse rests on a row or a star while the list changes under it (#702).
    do
        local function tip() return table.concat(WoW.tooltipLines, " / ") end
        local heldRows, heldScroll = AT.rows, AT.scrollRow
        local w = AT.rowsPool[1]
        local first, second = AT.rows[1], AT.rows[2]
        check("two recipes to swap", w.row == first and second ~= nil and second.id ~= first.id)
        w:GetScript("OnEnter")(w)
        WoW.tooltipLines = {}
        AT.Layout()
        eq("the same recipe laid out again: its tooltip is left alone", tip(), "")
        check("  and stays", GameTooltip:IsOwned(w))
        AT.rows = { second, first }
        AT.Layout()
        check("another recipe in the row: the tooltip is drawn again", tip() ~= "" and w.tipID == second.id, tip())
        AT.rows = {}
        AT.Layout()
        check("no recipe left in the row: no tooltip", not GameTooltip:IsOwned(w))
        AT.rows, AT.scrollRow = heldRows, heldScroll
        AT.Layout()

        -- A star's words change with its own click, the recipe staying.
        local lit
        for _, row in ipairs(AT.rowsPool) do
            if row:IsShown() and row.row and row.row.id == 2330 then lit = row end
        end
        check("a star to click", lit ~= nil)
        if lit then
            lit.star:GetScript("OnEnter")(lit.star)
            local before = tip()
            WoW.tooltipLines = {}
            lit.star:GetScript("OnClick")(lit.star)
            check("a star clicked: its tooltip follows", tip():find("Click: ", 1, true) ~= nil and tip() ~= before, tip())
            lit.star:GetScript("OnClick")(lit.star)

            AT.ToggleRecipe(lit.row)
            local star = T.Pane().star
            WoW.tooltipLines = {}
            star:GetScript("OnEnter")(star)
            before = tip()
            WoW.tooltipLines = {}
            star:GetScript("OnClick")(star)
            check("  the detail pane's too", tip():find("Click: ", 1, true) ~= nil and tip() ~= before, tip())
            star:GetScript("OnClick")(star)
            star:GetScript("OnLeave")(star)
            AT.CloseRecipe()
        end
    end
    if drawn[2332] then
        WoW.tooltipLines = {}
        drawn[2332]:GetScript("OnEnter")(drawn[2332])
        local text = (table.concat(WoW.tooltipLines, " / "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        -- By the name and skill, not at the far end of a wide row (#702).
        local pt, rel, relPt = GameTooltip:GetPoint(1)
        check("the row's tooltip opens beside its skill", pt == "TOPLEFT" and rel == drawn[2332].skill
              and relPt == "TOPRIGHT", tostring(pt) .. " " .. tostring(relPt))
        check("the row's tooltip says who wants it", text:find("Wanted by|Alder", 1, true), text)
    end
    -- Codex on #695: under Unknown to all, a recipe only a hidden alt knows
    -- says on its tooltip that a character not shown may know it.
    do
        local realHid = AltStable.IsCharacterHidden
        AltStable.IsCharacterHidden = function(guid) return guid == B end
        local bk = AltStableProfessionsDB[B].profs[171].known
        bk[2332] = true
        local heldF, heldFocus = AT.filter, AT.focus
        AT.filter, AT.focus = "nobody", nil
        AT.Refresh()
        local w
        for _, row in ipairs(AT.rowsPool) do
            if row:IsShown() and row.row and row.row.id == 2332 then w = row end
        end
        check("a recipe only a hidden alt knows is drawn under Unknown to all", w ~= nil)
        if w then
            WoW.tooltipLines = {}
            w:GetScript("OnEnter")(w)
            local text = table.concat(WoW.tooltipLines, " / ")
            check("  its tooltip says a character not shown may know it",
                  text:find("1 character not shown (hidden, or on another ruleset) may know it.", 1, true), text)
        end
        bk[2332] = nil
        AltStable.IsCharacterHidden = realHid
        AT.filter, AT.focus = heldF, heldFocus
        AT.Refresh()
    end
    -- A character's row says, on hover, where another account's alt is
    -- starred (#365; a card's third line before #723).
    local function charTip(guid)
        for _, b in ipairs(AT.charRows) do
            if b:IsShown() and b.data and b.data.owner and b.data.owner.guid == guid then
                WoW.tooltipLines = {}
                b:GetScript("OnEnter")(b)
                return table.concat(WoW.tooltipLines, " / ")
            end
        end
    end
    AT.focus = nil; AT.Refresh()
    check("another account's alt: its row's tooltip says stars are set there",
          (charTip(B) or ""):find("Stars: on its own account", 1, true), tostring(charTip(B)))
    check("  ours says nothing of the sort", charTip(A) and not charTip(A):find("Stars", 1, true), tostring(charTip(A)))
    AT.focus = nil
    plugin.OnDeactivate(main)
    AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize = heldReq, heldMin
end

------------------------------------------------------------
-- The detail pane (#269)
------------------------------------------------------------

do
    readModelState()
    AltStableDB[A].level, AltStableDB[B].level = 40, 10
    local savedRecipe = AltStableRecipeData.recipes[2331]
    AltStableRecipeData.recipes[2331] = { skill = { 171 }, learn = 50, colors = { 50, 80, 100, 120 }, makes = 2455,
                                          src = { 2 }, items = { 3396 }, reagents = { 785, 2, 3371, 1 } }
    RecipesChanged()
    WoW.items[2455] = { name = "Elixir of Lesser Agility", quality = 2, minLevel = 15, icon = 134830 }
    WoW.items[3396] = { name = "Recipe: Elixir of Lesser Agility", quality = 2 }
    WoW.spellNames = { [2331] = "Elixir of Lesser Agility" }
    for k in pairs(T.names) do T.names[k] = nil end
    local plain = function(x) return (tostring(x):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local function detail(focus, id)
        for _, r in ipairs(T.BuildRows({ line = 171, focus = focus })) do
            if r.id == (id or 2331) then return T.DetailLines(r), r end
        end
    end
    local function field(d, label)
        for _, l in ipairs(d.lines) do
            if not l.kind and plain(l[1]) == label then return l[2] and plain(l[2]) or "" end
        end
    end
    -- A group's heading, then its names and ranks (#723).
    local function group(d, title)
        local out, on = {}, false
        for _, l in ipairs(d.lines) do
            if l.kind == "section" then on = plain(l[1]):find(title, 1, true) == 1
            elseif on and l.kind == "char" then out[#out + 1] = plain(l[1]) .. " " .. plain(l[2]) end
        end
        return #out > 0 and table.concat(out, ", ") or nil
    end
    local function has(d, text)
        for _, l in ipairs(d.lines) do
            if plain(l[1]):find(text, 1, true) or (l[2] and plain(l[2]):find(text, 1, true)) then return true end
        end
        return false
    end

    local d = detail(B)
    eq("the pane is headed by the recipe's name (GPT on #727)", d.title, "Elixir of Lesser Agility")
    local makes
    for _, l in ipairs(d.lines) do if l[1] == "Makes" then makes = l[2] end end
    eq("  what it makes, in its quality's colour", makes, "|cff1eff00Elixir of Lesser Agility|r")
    -- How many a craft makes (GPT on #727).
    do
        local rec = AltStableRecipeData.recipes[2331]
        rec.yield = 3
        RecipesChanged()
        local m3
        for _, l in ipairs(detail(B).lines) do if l[1] == "Makes" then m3 = plain(l[2]) end end
        eq("  three a craft: x3", m3, "Elixir of Lesser Agility  ×3")
        rec.yield, rec.yieldrange = nil, { 1, 3 }
        RecipesChanged()
        for _, l in ipairs(detail(B).lines) do if l[1] == "Makes" then m3 = plain(l[2]) end end
        eq("  one to three: the range", m3, "Elixir of Lesser Agility  ×1–3")
        rec.yieldrange = nil
        RecipesChanged()
    end
    check("  with its link, to shift-click into chat", d.link and d.link:find("item:2455", 1, true))
    eq("  and its icon", d.icon, 134830)
    eq("the level to use it, against the alt in focus: Birch is below it", field(d, "Use"), "level 15  (Birch is 10)")
    local useLine
    for _, l in ipairs(d.lines) do if l[1] == "Use" then useLine = l end end
    check("  in red", useLine and (useLine[2] or ""):find("|cffff4040", 1, true))
    eq("  Alder is not: just the level", field(detail(A), "Use"), "level 15")
    eq("  with nobody in focus: just the level", field(detail(nil), "Use"), "level 15")
    eq("the head: profession, the skill to learn it, its source", d.sub, "Alchemy 50 · Drop")
    eq("the colour thresholds", field(d, "Difficulty"), "50  80  100  120")
    eq("where the selected alt stands, on one line", field(d, "Your skill"), "60 · always a skill-up")
    eq("  Alder", field(detail(A), "Your skill"), "120 · no skill-ups")
    -- At its rank's cap no colour gives a point (Codex on #727).
    do
        local ob
        for _, o in ipairs(T.Owners(171)) do if o.guid == B then ob = o end end
        local row
        for _, r in ipairs(T.BuildRows({ line = 171, focus = B })) do if r.id == 2331 then row = r end end
        local wasRank, wasMax = row.focus.rank, row.focus.max
        row.focus.rank, row.focus.max = 75, 75
        eq("at 75/75: no skill-ups at the cap", field(T.DetailLines(row), "Your skill"), "75 · no skill-ups (cap 75)")
        row.focus.rank, row.focus.max = 40, 40
        eq("  capped under the recipe's skill: still too low to learn", field(T.DetailLines(row), "Your skill"),
           "40 · too low to learn")
        row.focus.rank, row.focus.max = wasRank, wasMax
    end
    eq("  nothing without a focus", field(detail(nil), "Your skill"), nil)
    eq("the recipe item that teaches it", field(d, "Recipe"), "Recipe: Elixir of Lesser Agility")
    eq("who knows it, with the rank", group(d, "Known by (1)"), "Alder 120")
    eq("who can learn it", group(d, "Can learn (1)"), "Birch 60")
    eq("whom it cannot speak for", group(d, "Not scanned (1)"), "Umber 30")
    check("  and that only the skill is checked", has(d, "Specialisation, reputation and quest"))
    check("its materials", has(d, "Materials"))
    check("  before the characters", (function()
        local m, k
        for i, l in ipairs(d.lines) do
            if plain(l[1]):find("Materials", 1, true) == 1 then m = i end
            if plain(l[1]):find("Known by", 1, true) then k = i end
        end
        return m and k and m < k
    end)())

    -- A rank of 0: unknown, not too low (#723).
    do
        local ob
        for _, o in ipairs(T.Owners(171)) do if o.guid == B then ob = o end end
        local was = ob.rank
        ob.rank = 0
        eq("a rank of 0 is unknown, not too low", T.Verdict(ob, 2331), "unknown")
        local cr, cg, cb, word = T.DifficultyColor({ learn = 50, colors = { 50, 80, 100, 120 } }, 0)
        check("  no difficulty colour for it", cr == 1 and cg == 1 and cb == 1 and word == nil)
        ob.rank = was
    end

    -- Folding: the last three groups fold past six names, and a click turns it.
    do
        local row
        for _, r in ipairs(T.BuildRows({ line = 171 })) do if r.id == 2331 then row = r end end
        local many = {}
        for i = 1, 7 do
            many[i] = { guid = "Player-Fold" .. i, name = "Fold" .. i, class = "MAGE", state = "unscanned",
                        known = {}, rank = 10 }
        end
        local fake = {}
        for k, v in pairs(row) do fake[k] = v end
        fake.owners = many
        fake.knownBy = {}
        local d7 = T.DetailLines(fake)
        local head
        for _, l in ipairs(d7.lines) do if l.kind == "section" and plain(l[1]) == "Not scanned (7)" then head = l end end
        check("seven not scanned: folded, the heading says how many", head and head.folded and head.key == "unscanned")
        eq("  no names under it", group(d7, "Not scanned"), nil)
        AT.paneOpen.unscanned = true
        eq("  opened, all of them", select(2, (group(T.DetailLines(fake), "Not scanned") or ""):gsub(",", ",")), 6)
        AT.paneOpen.unscanned = nil
        many[7] = nil
        check("six: open", not (function()
            for _, l in ipairs(T.DetailLines(fake).lines) do if l.kind == "section" and l.folded then return true end end
        end)())
        -- Seven who know it: Known by stays open.
        local knowers = {}
        for i = 1, 7 do
            knowers[i] = { guid = "Player-Know" .. i, name = "Know" .. i, class = "MAGE", state = "full",
                           known = { [2331] = true }, rank = 100 }
        end
        fake.owners, fake.knownBy = knowers, knowers
        local kh
        for _, l in ipairs(T.DetailLines(fake).lines) do
            if l.kind == "section" and plain(l[1]) == "Known by (7)" then kh = l end
        end
        check("Known by never folds, even with seven", kh and not kh.folded and kh.key == nil)
        eq("  all seven under it", select(2, (group(T.DetailLines(fake), "Known by") or ""):gsub(",", ",")), 6)
        -- The click on a folding heading (#723).
        local heldRefresh = AT.Refresh
        AT.Refresh = function() end
        AT.ToggleGroup({ kind = "section", key = "low", folded = true })
        eq("a click on a folded heading opens it", AT.paneOpen.low, true)
        AT.ToggleGroup({ kind = "section", key = "low", folded = false })
        eq("  and on an open one folds it", AT.paneOpen.low, false)
        AT.ToggleGroup({ kind = "section", folded = true })
        eq("  a heading that does not fold: nothing", AT.paneOpen[""], nil)
        AT.Refresh = heldRefresh
        AT.paneOpen.low = nil
    end
    eq("nobody wants it: no line", field(d, "Wanted by"), nil)
    AltStableProfessionsDB[B].wish = { [2331] = true }
    eq("who wants it (#271)", field(detail(B), "Wanted by"), "Birch")
    AltStableProfessionsDB[B].wish = nil
    local low = detail(U)
    check("an unscanned focus gets no verdict of its own", low ~= nil)
    WoW.items[2455].minLevel = 1
    eq("an item anyone can use has no level line", field(detail(B), "Use"), nil)
    WoW.items[2455].minLevel = 15
    local d2 = detail(nil, 2332)
    eq("a recipe nobody knows says so", has(d2, "No known owner recorded"), true)

    -- Not in the client's cache yet: asked for once, and said to be loading.
    WoW.items[2455] = nil
    WoW.itemLoadRequests = {}
    for k in pairs(T.itemInfoAsked) do T.itemInfoAsked[k] = nil end
    d = detail(B)
    eq("an item the client has not loaded: loading", field(d, "Use"), "loading...")
    eq("  the name falls back to the recipe's", plain(d.title), "Elixir of Lesser Agility")
    eq("  no link to offer", d.link, nil)
    detail(B)
    local asked = 0
    for _, id in ipairs(WoW.itemLoadRequests) do if id == 2455 then asked = asked + 1 end end
    eq("  its load asked for once, not on every redraw", asked, 1)
    WoW.items[2455] = { name = "Elixir of Lesser Agility", quality = 2, minLevel = 15, icon = 134830 }

    -- In the tab: a click opens it, the list gives up its last two columns.
    local heldReq, heldMin = AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize
    AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize = nil, nil
    plugin.OnActivate(main)
    AT.line, AT.focus, AT.search, AT.filter, AT.onlyDrops, AT.onlyFavor = 171, B, "", "all", false, false
    AT.selected = nil
    AT.Refresh()
    local pane = T.Pane()
    check("the pane is built, closed", pane ~= nil and not pane:IsShown())
    local function shownRow(id)
        for _, w in ipairs(AT.rowsPool) do if w:IsShown() and w.row and w.row.id == id then return w end end
    end
    local w = shownRow(2331)
    check("  the list has its Source and Known-by columns", w and w.source:IsShown() and w.known:IsShown())
    -- Headings over the columns (#534), at the cells' own places.
    local H = AT.heads
    eq("headings: Recipe, Skill, Source, Known by",
       H.recipe:GetText() .. "," .. H.skill:GetText() .. "," .. H.source:GetText() .. "," .. H.known:GetText(),
       "Recipe,Skill,Source,Known by")
    check("  all shown over a list", H.recipe:IsShown() and H.skill:IsShown() and H.source:IsShown() and H.known:IsShown())
    local function hx(fs) return select(4, fs:GetPoint(1)) end
    local function cx(fs) return select(4, fs:GetPoint(1)) end
    local L = AT.TableLeft()
    eq("  Skill over its cells", hx(H.skill) - L, cx(w.skill))
    eq("  Source over its cells", hx(H.source) - L, cx(w.source))
    eq("  Known by over its cells", hx(H.known) - L, cx(w.known))
    eq("  Skill right-aligned like its numbers", H.skill:GetJustifyH(), "RIGHT")
    local _, _, _, _, hy = H.recipe:GetPoint(1)
    local top = -math.huge
    for _, r in ipairs(AT.rowsPool) do
        if r:IsShown() then top = math.max(top, select(5, r:GetPoint(1))) end
    end
    check("  above the first row, within a row's height of it", hy > top and hy - top <= 20, hy .. " vs " .. top)
    w:GetScript("OnClick")(w)
    check("a click on a row opens the pane", pane:IsShown())
    eq("  on that recipe", plain(pane.title:GetText()), "Elixir of Lesser Agility")
    w = shownRow(2331)
    check("  the row is marked", w and w.sel:IsShown())
    check("  another is not", shownRow(2329) and not shownRow(2329).sel:IsShown())
    check("  the list keeps Source and Known by: it narrows (#723)", w and w.source:IsShown() and w.known:IsShown())
    check("  and their headings", AT.heads.source:IsShown() and AT.heads.known:IsShown()
          and AT.heads.recipe:IsShown() and AT.heads.skill:IsShown())
    local _, rel = w:GetPoint(2)
    eq("  and ends where the pane starts", rel, pane)
    local lineTexts = {}
    pane.body.GetHeight = function() return 1000 end   -- tall enough for every row
    rawset(_G, "CLASS_ICON_TCOORDS", setmetatable({}, { __index = function() return { 0, 0.25, 0, 0.25 } end }))
    AT.Refresh()
    for _, p in ipairs(pane.lines) do if p:IsShown() then lineTexts[#lineTexts + 1] = plain(p.l:GetText()) end end
    check("  its lines are drawn", table.concat(lineTexts, ","):find("Difficulty", 1, true) ~= nil, table.concat(lineTexts, ","))
    eq("  the head's second line", plain(pane.sub:GetText()), "Alchemy 50 · Drop")
    local charLine
    for _, p in ipairs(pane.lines) do if p:IsShown() and p.line and p.line.kind == "char" then charLine = p end end
    check("  a character's row has its class icon", charLine and charLine.icon:IsShown()
          and tostring(charLine.icon:GetTexture()):find("UI-Classes-Circles", 1, true),
          charLine and tostring(charLine.icon:GetTexture()))
    -- A crafter row with a tooltip takes the mouse (Codex on #727: the tip
    -- table itself was handed to EnableMouse).
    do
        local heldIH, heldHeld = AltStable.ItemHolders, held
        AltStable.ItemHolders = holdersStub
        for k in pairs(held) do held[k] = nil end
        AT.Refresh()
        local crafter
        for _, p in ipairs(pane.lines) do
            if p:IsShown() and p.line and p.line.kind == "char" and p.line.tip then crafter = p end
        end
        check("a crafter row with a tooltip takes the mouse", crafter and crafter:IsMouseEnabled())
        -- A material's tooltip redraws when its counts change under the mouse.
        local mat
        for _, p in ipairs(pane.lines) do if p:IsShown() and p.line and p.line.kind == "mat" then mat = p end end
        WoW.tooltipLines = {}
        mat:GetScript("OnEnter")(mat)
        local before = plain(table.concat(WoW.tooltipLines, " / "))
        held[A] = { [mat.line.item] = { bags = 7 } }
        WoW.tooltipLines = {}
        AT.Refresh()
        local after = plain(table.concat(WoW.tooltipLines, " / "))
        check("  a material's tooltip redraws with the new counts", not before:find("Alder", 1, true)
              and after:find("Alder", 1, true), before .. " -> " .. after)
        -- A crafter whose "needs" tooltip has nothing left to say: it goes.
        local crow
        for _, p in ipairs(pane.lines) do
            if p:IsShown() and p.line and p.line.kind == "char" and p.line.tip then crow = p end
        end
        crow:GetScript("OnEnter")(crow)
        check("  (a crafter's tooltip is up)", GameTooltip:IsOwned(crow) and GameTooltip:IsShown())
        local guid = crow.line.owner.guid
        held[guid] = { [785] = { bags = 9 }, [3371] = { bags = 9 }, [2449] = { bags = 9 }, [765] = { bags = 9 } }
        AT.Refresh()
        check("  it has all now: its tooltip goes", not (GameTooltip:IsOwned(crow) and GameTooltip:IsShown()))
        GameTooltip:Hide()
        held[A] = nil
        held[guid] = nil
        AltStable.ItemHolders = heldIH
    end
    pane.body.GetHeight = nil
    rawset(_G, "CLASS_ICON_TCOORDS", nil)
    AT.Refresh()

    -- The station, tools and description (#642).
    do
        local rec = AltStableRecipeData.recipes[2331]
        local heldStations, heldTools = AltStableRecipeNames.stations, AltStableRecipeNames.tools
        eq("a recipe with no station or tools: no lines", field(detail(B), "Station") or field(detail(B), "Tools"), nil)
        AltStableRecipeNames.stations = { [1] = "Anvil", [3] = "Forge" }
        AltStableRecipeNames.tools = { [14] = "Arclight Spanner", [162] = "Blacksmith Hammer" }
        rec.station, rec.tools, rec.toolitems = 1, { 162, 14 }, { 4471 }
        RecipesChanged()
        WoW.items[4471] = { name = "Flint and Tinder", quality = 1 }
        d = detail(B)
        eq("the pane names the station", field(d, "Station"), "Anvil")
        eq("  and the tools, in the client's order, the tool item last", field(d, "Tools"),
           "Blacksmith Hammer, Arclight Spanner, Flint and Tinder")
        rec.station = 2
        RecipesChanged()
        eq("a station with no name says its id, not nothing", field(detail(B), "Station"), "station 2")
        rec.station = 1
        RecipesChanged()
        eq("no description: no line before the level", field(detail(B), "Use"), "level 15  (Birch is 10)")
        check("  what it makes still first", plain(detail(B).lines[1][1]) == "Makes")
        WoW.spellDescriptions = { [2331] = "Makes an elixir that raises Agility." }
        d = detail(B)
        eq("the spell's description comes first", plain(d.lines[1][1]), "Makes an elixir that raises Agility.")
        eq("  one line across", d.lines[1][2], nil)
        eq("  then a gap", d.lines[2][1], " ")

        -- Its name known, its data not loaded: "" at first, the text later,
        -- with the pane open on it all along (Codex review of #643).
        WoW.spellDescriptions, WoW.uncachedSpells, WoW.spellRequests = nil, { [2331] = true }, {}
        AT.Refresh()
        check("  (the pane is open on it)", pane:IsShown() and AT.selected and AT.selected.id == 2331)
        eq("not loaded: no description yet", plain(pane.lines[1].l:GetText()), "Makes")
        AT.Refresh()
        local loads = 0
        for _, id in ipairs(WoW.spellRequests) do if id == 2331 then loads = loads + 1 end end
        eq("  its data asked for once, not per redraw", loads, 1)
        WoW.flushTimers()   -- nothing queued from before: only the event may redraw now
        WoW.spellDescriptions, WoW.uncachedSpells = { [2331] = "Makes an elixir that raises Agility." }, nil
        WoW.flushTimers()
        eq("  (no redraw yet: still without it)", plain(pane.lines[1].l:GetText()), "Makes")
        eq("its text for another recipe: no redraw", AT.OnSpellText(2330), false)
        eq("its text in: the open pane redraws", AT.OnSpellText(2331), true)
        WoW.flushTimers()
        eq("  with the description", plain(pane.lines[1].l:GetText()), "Makes an elixir that raises Agility.")
        eq("its data loaded answers as a requested spell's", T.OnSpellData(2331, true), true)
        WoW.spellDescriptions, WoW.spellRequests = nil, {}
        AT.Refresh()
        eq("loaded with no description: nothing asked", #WoW.spellRequests, 0)
        WoW.spellDescriptions = { [2331] = "Makes an elixir that raises Agility." }

        local function hoverRow()
            WoW.tooltipLines = {}
            local r = shownRow(2331)
            r:GetScript("OnEnter")(r)
            return (table.concat(WoW.tooltipLines, " / "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
        local text = hoverRow()
        check("the row's tooltip names the station", text:find("Station|Anvil", 1, true), text)
        check("  and the tools", text:find("Tools|Blacksmith Hammer, Arclight Spanner, Flint and Tinder", 1, true), text)
        -- The game's own spell tooltip may say it already: not twice.
        GameTooltipTextLeft1 = { GetText = function() return "Requires Anvil" end }
        text = hoverRow()
        check("a station the game's lines name is not added again", not text:find("Station|", 1, true), text)
        check("  the tools still are", text:find("Tools|", 1, true), text)
        GameTooltipTextLeft1 = { GetText = function() return "Tools: Blacksmith Hammer, Arclight Spanner" end }
        text = hoverRow()
        check("tools the game names only in part are added", text:find("Tools|", 1, true), text)
        GameTooltipTextLeft1 = { GetText = function() return "Tools: Blacksmith Hammer, Arclight Spanner, Flint and Tinder" end }
        text = hoverRow()
        check("  all of them: not again", not text:find("Tools|", 1, true), text)
        check("  the station then is", text:find("Station|Anvil", 1, true), text)
        GameTooltipTextLeft1 = { GetText = function() error("secret") end }
        text = hoverRow()
        check("a line that cannot be read counts as not naming it", text:find("Station|Anvil", 1, true), text)
        GameTooltipTextLeft1 = nil

        -- The option (on unless turned off).
        AltStable.SetConfigValue("professionsRecipeNeeds", false)
        d = detail(B)
        eq("turned off: no station in the pane", field(d, "Station"), nil)
        eq("  no tools", field(d, "Tools"), nil)
        eq("  no description: what it makes is first again", plain(d.lines[1][1]), "Makes")
        text = hoverRow()
        check("  none on the row's tooltip", not text:find("Station|", 1, true) and not text:find("Tools|", 1, true), text)
        AltStable.SetConfigValue("professionsRecipeNeeds", nil)
        eq("back on by default", field(detail(B), "Station"), "Anvil")

        rec.station, rec.tools, rec.toolitems = nil, nil, nil
        RecipesChanged()
        AltStableRecipeNames.stations, AltStableRecipeNames.tools = heldStations, heldTools
        WoW.spellDescriptions = nil
        AT.Refresh()
    end

    -- Longer than the pane: at the tab's 400 px floor its body is 272 px
    -- (400 - 68 above the pane since #723 - 10 below - 46 header - 4), and every
    -- line of a recipe longer than that must still be reachable, by the wheel
    -- over the pane (Codex review of #367). This recipe is shorter, so the body
    -- here is cut to 150.
    do
        eq("  (the floor's body)", AT.MIN_PANEL_H - 68 - 10 - 46 - 4, 272)
        -- At any height, the rows drawn are one run with nothing skipped
        -- (Codex on #727: a heading that didn't fit, a row after it that did).
        do
            local gapAt
            for v = 20, 260 do
                pane.body.GetHeight = function() return v end
                AT.paneOffset = 0
                AT.Refresh()
                local seenHidden, first = false, nil
                for i = 1, #pane.shown do
                    local s = pane.lines[i]:IsShown()
                    if s and seenHidden and first then gapAt = gapAt or v end
                    if s then first = first or i elseif first then seenHidden = true end
                end
            end
            eq("the rows drawn are one run at every height", gapAt, nil)
        end
        local VIEW = 150
        local body = pane.body
        body.GetHeight = function() return VIEW end
        AT.paneOffset = 0
        AT.Refresh()
        local function topOf(p) local _, _, _, _, y = p:GetPoint(1); return -y end
        -- Whole rows only (#723): every row drawn ends inside the body.
        local function whole()
            for _, p in ipairs(pane.lines) do
                if p:IsShown() and topOf(p) + p:GetHeight() > VIEW then return false end
            end
            return true
        end
        local function firstShown() for i, p in ipairs(pane.lines) do if p:IsShown() then return i end end end
        local n = #pane.shown
        check("a long recipe at the floor runs past the pane", AT.paneMax and AT.paneMax > 0, tostring(AT.paneMax))
        check("  its last row is not drawn", not pane.lines[n]:IsShown())
        check("  every row drawn is whole", whole())
        check("  and a bar says there is more", pane.thumb:IsShown())
        local wheel = pane:GetParent():GetScript("OnMouseWheel")
        local heldOver = pane.IsMouseOver
        pane.IsMouseOver = function() return true end
        AT.scrollRow = 0
        wheel(pane:GetParent(), -1)
        eq("the wheel over the pane scrolls it two rows", AT.paneOffset, 2)
        eq("  the third row at the top", firstShown(), 3)
        eq("  right at the top", topOf(pane.lines[3]), 0)
        eq("  not the list", AT.scrollRow, 0)
        for _ = 1, 50 do wheel(pane:GetParent(), -1) end
        eq("  as far as there is, no further", AT.paneOffset, AT.paneMax)
        check("  where its last row is in view, whole", pane.lines[n]:IsShown() and whole())
        local _, _, _, _, ty = pane.thumb:GetPoint(1)
        check("  the bar at the bottom", ty < 0)
        AT.Refresh()
        eq("a redraw keeps the place", AT.paneOffset, AT.paneMax)
        for _ = 1, 50 do wheel(pane:GetParent(), 1) end
        eq("back up, to the top and no further", AT.paneOffset, 0)
        eq("  the first row at the top", topOf(pane.lines[1]), 0)
        pane.IsMouseOver = function() return false end
        wheel(pane:GetParent(), -1)
        eq("the wheel elsewhere scrolls the list, not the pane", AT.paneOffset, 0)
        pane.IsMouseOver = heldOver
        body.GetHeight = function() return 40 end   -- so short that any recipe overflows
        AT.paneOffset = 3
        AT.Refresh()
        eq("  (scrolled down)", AT.paneOffset, 3)
        local other = shownRow(2329)
        other:GetScript("OnClick")(other)
        check("  (the other one overflows too)", AT.paneMax > 3, tostring(AT.paneMax))
        eq("another recipe opens at its top", AT.paneOffset, 0)
        shownRow(2331):GetScript("OnClick")(shownRow(2331))
        body.GetHeight = function() return 5000 end
        AT.Refresh()
        check("one that fits: no bar", not pane.thumb:IsShown() and AT.paneMax == 0)
        body.GetHeight = nil
    end

    -- The name's clicks are every item's (ItemActions.lua, #584).
    local uiHidden = AltStable.IsGameUIHidden
    AltStable.IsGameUIHidden = function() return false end
    local realShowMenu, menu = AltStable.ShowMenu, nil
    AltStable.ShowMenu = function(list, onPick) menu = { list = list, pick = onPick }; return true end
    WoW.chatBox, WoW.chatActive, WoW.keys, WoW.dressedUp = nil, nil, {}, {}
    local clicks = table.concat(pane.head._clicks or {}, ",")
    check("the name hears the right button too", clicks:find("RightButtonUp", 1, true) ~= nil)
    pane.head:GetScript("OnClick")(pane.head, "LeftButton")
    check("a plain click on the name does nothing", WoW.chatBox == nil and menu == nil)
    WoW.keys.shift = true
    pane.head:GetScript("OnClick")(pane.head, "LeftButton")
    local linked = WoW.chatBox and WoW.chatBox.inserted[1]
    check("Shift-click on the name links the made item",
          linked and linked:find("item:2455", 1, true), tostring(linked))
    WoW.keys.shift = nil
    pane.head:GetScript("OnClick")(pane.head, "RightButton")
    check("right-click: its menu", menu ~= nil and menu.list[1].title)
    AltStable.ShowMenu, AltStable.IsGameUIHidden = realShowMenu, uiHidden
    WoW.tooltipLines = {}
    pane.head:GetScript("OnEnter")(pane.head)
    check("hovering it shows the item", WoW.tooltipShown)
    eq("  with what a click does", WoW.tooltipLines[#WoW.tooltipLines], AltStable.Items.HINT)

    -- The pane's star stars it for the alt in focus, as the row's does.
    AltStableDB[A].scannedHere = true
    AT.focus = A; AT.Refresh()
    AltStableProfessionsDB[A].profs[171].known[2331] = nil
    AT.Refresh()
    check("the pane's star can be clicked for Alder", pane.star.tex:IsShown()
          and pane.star.tex._atlas == "auctionhouse-icon-favorite-off", tostring(pane.star.tex._atlas))
    pane.star:GetScript("OnClick")(pane.star)
    check("  and stars it", AltStableProfessionsDB[A].wish and AltStableProfessionsDB[A].wish[2331])
    eq("  lit", pane.star.tex._atlas, "auctionhouse-icon-favorite")
    check("  and the pane stays open on it", pane:IsShown() and AT.selected and AT.selected.id == 2331)

    -- An item the pane asked for arrives: it redraws. One it never asked for does not.
    local refreshes = 0
    local heldRR = AT.RequestRefresh
    AT.RequestRefresh = function() refreshes = refreshes + 1 end
    T.itemInfoAsked[777001] = true
    eventFrame._scripts.OnEvent(eventFrame, "GET_ITEM_INFO_RECEIVED", 777001, true)
    eq("an item the pane asked for redraws it", refreshes, 1)
    eventFrame._scripts.OnEvent(eventFrame, "GET_ITEM_INFO_RECEIVED", 777002, true)
    eq("  one it did not, nothing", refreshes, 1)
    AT.selected = nil
    eventFrame._scripts.OnEvent(eventFrame, "GET_ITEM_INFO_RECEIVED", 777001, true)
    eq("  nor with the pane closed", refreshes, 1)
    AT.selected = { id = 2331, line = 171 }
    AT.RequestRefresh = heldRR
    T.itemInfoAsked[777001] = nil
    AT.Refresh()

    -- Closing: the same row again, the close button, or a filter that drops it.
    w = shownRow(2331)
    w:GetScript("OnClick")(w)
    check("a second click on the row closes it", not pane:IsShown() and AT.selected == nil)
    w = shownRow(2331)
    check("  and the columns come back", w and w.source:IsShown() and w.known:IsShown() and not w.sel:IsShown())
    w:GetScript("OnClick")(w)
    pane.close:GetScript("OnClick")(pane.close)
    check("the close button closes it", not pane:IsShown() and AT.selected == nil)
    w = shownRow(2331)
    w:GetScript("OnClick")(w)
    shownRow(2329):GetScript("OnClick")(shownRow(2329))
    eq("a click on another row moves it there", AT.selected and AT.selected.id, 2329)
    AT.filter = "nobody"; AT.Refresh()
    check("a filter that drops the open recipe closes it", not pane:IsShown() and AT.selected == nil)
    AT.filter = "all"
    AT.focus = nil
    plugin.OnDeactivate(main)
    AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize = heldReq, heldMin
    AltStableRecipeData.recipes[2331] = savedRecipe
    RecipesChanged()
    WoW.items[2455], WoW.items[3396] = nil, nil
    for k in pairs(T.names) do T.names[k] = nil end
end

------------------------------------------------------------
-- Forget / cleanup
------------------------------------------------------------

AltStableProfessionsDB = { [A] = { stamp = 1, profs = {} }, [B] = { stamp = 1, profs = {} } }
plugin.OnForget(A)
eq("forgetting a character drops its recipes", AltStableProfessionsDB[A], nil)
plugin.OnCleanup(B)
check("cleanup keeps only the named character", AltStableProfessionsDB[B] ~= nil and next(AltStableProfessionsDB, nil) == B)

------------------------------------------------------------
-- The Cooldowns view's data (#545): the catalogue, filing by RecipeData's
-- `cd`, the 0 for a cooldown seen ready, where each character stands
------------------------------------------------------------
do
    local R = AltStableRecipeData.recipes
    -- As the generator marks them (1.60.1.71139): the shared category is
    -- "Transmutes", Iron to Gold has its own hour, Mooncloth its own.
    local added = {
        [17187] = { skill = { 171 }, learn = 275, src = { 5 }, makes = 12360, cd = "Transmutes" },
        [17559] = { skill = { 171 }, learn = 275, src = { 2 }, items = { 13482 }, cd = "Transmutes" },
        [25146] = { skill = { 171 }, learn = 300, src = { 5 }, cd = "Transmutes" },
        [1317279] = { skill = { 171 }, learn = 275, items = { 284871 }, cd = "Transmutes" },  -- no src, a recipe item
        [11479] = { skill = { 171 }, learn = 225, src = { 5, 6 }, makes = 3577, cd = "Iron to Gold" },
        [18560] = { skill = { 197 }, learn = 250, src = { 5 }, cd = "Mooncloth" },
    }
    for id, r in pairs(added) do R[id] = r end
    RecipesChanged()
    T.names[17187], T.names[17559], T.names[25146] = "Transmute: Arcanite", "Transmute: Air to Fire", "Transmute: Elemental Fire"
    T.names[1317279], T.names[11479] = "Transmute: Legionite", "Transmute: Iron to Gold"

    -- The catalogue.
    fresh()
    local cat = AltStable.CooldownCatalogue()
    local keys = {}
    for i, e in ipairs(cat) do keys[i] = e.key end
    eq("the catalogue: every cooldown, by profession then label", table.concat(keys, ","),
       "cd_Alchemy@Iron to Gold,cd_Alchemy@Transmutes,cd_Leatherworking@Salt Shaker,cd_Tailoring@Mooncloth")
    local byKey = {}
    for _, e in ipairs(cat) do byKey[e.key] = e end
    local TR, IG = byKey["cd_Alchemy@Transmutes"], byKey["cd_Alchemy@Iron to Gold"]
    local SH, MC = byKey["cd_Leatherworking@Salt Shaker"], byKey["cd_Tailoring@Mooncloth"]
    eq("  Transmutes needs its lowest recipe's skill", TR.learn, 275)
    eq("  its recipes by skill, then ID", table.concat(TR.spells, ","), "17187,17559,1317279,25146")
    eq("  Iron to Gold its own", IG.learn, 225)
    check("  the Salt Shaker, an item, needs Leatherworking 250", SH.item == 15846 and SH.learn == 250)
    eq("  made once", AltStable.CooldownCatalogue(), cat)
    eq("  its icon: what the lowest recipe makes (Arcanite Bar)", TR.iconItem, 12360)
    eq("  Iron to Gold's, the Gold Bar", IG.iconItem, 3577)
    eq("  an item's, the item", SH.iconItem, 15846)

    -- A scan files by the data's label: Arcanite and Iron to Gold known, only
    -- Iron to Gold running, an older version's "Transmute" field held.
    setAlchemy({ [17187] = { name = "Transmute: Arcanite", learned = true },
                 [11479] = { name = "Transmute: Iron to Gold", learned = true, cooldown = 3600 },
                 [2329] = { name = "A", learned = true } }, 280)
    AltStableDB[ME]["cd_Alchemy@Transmute"] = WoW.now + 1800
    T.OnShow(); WoW.flushTimers()
    local me = AltStableDB[ME]
    eq("Iron to Gold runs under its own label", me["cd_Alchemy@Iron to Gold"], WoW.now + 3600)
    eq("the shared one, learned and ready, is recorded as 0 (seen ready, never cast)", me["cd_Alchemy@Transmutes"], 0)
    eq("the older version's ambiguous field goes", me["cd_Alchemy@Transmute"], nil)
    local cdCount = 0
    for k in pairs(me) do if k:find("^cd_") then cdCount = cdCount + 1 end end
    eq("  and a recipe without a cooldown files nothing", cdCount, 2)
    -- Again, still ready: the 0 stays as it is.
    me.lastUpdate = 1
    T.OnShow(); WoW.flushTimers()
    eq("seen ready again: still 0", me["cd_Alchemy@Transmutes"], 0)
    eq("  and nothing changed", me.lastUpdate, 1)
    -- Cast: it runs; up again: the moment it came up, as before.
    WoW.tradeSkill.recipes[17187].cooldown = 7200
    T.OnShow(); WoW.flushTimers()
    eq("cast: the shared one runs", me["cd_Alchemy@Transmutes"], WoW.now + 7200)
    local castExpiry = me["cd_Alchemy@Transmutes"]
    WoW.now = WoW.now + 7300
    WoW.tradeSkill.recipes[17187].cooldown = nil
    WoW.tradeSkill.recipes[11479].cooldown = nil
    T.OnShow(); WoW.flushTimers()
    eq("  up again: it keeps the past expiry, as every cooldown does", me["cd_Alchemy@Transmutes"], castExpiry)

    -- A failing read leaves Iron to Gold's running timer as it was (round-2 review).
    WoW.tradeSkill.recipes[11479].cooldown = 3600
    T.OnShow(); WoW.flushTimers()
    local ig = me["cd_Alchemy@Iron to Gold"]
    check("Iron to Gold runs before the failing read", (tonumber(ig) or 0) > WoW.now, tostring(ig))
    local realCooldown = C_TradeSkillUI.GetRecipeCooldown
    C_TradeSkillUI.GetRecipeCooldown = function() error("boom") end
    WoW.now = WoW.now + 60
    T.OnShow(); WoW.flushTimers()
    eq("  and after it, the same", me["cd_Alchemy@Iron to Gold"], ig)
    C_TradeSkillUI.GetRecipeCooldown = realCooldown

    -- An empty reading never ends a cooldown that can still be running (#748).
    local held = WoW.now + 169200
    me["cd_Alchemy@Transmutes"] = held
    WoW.tradeSkill.recipes[17187].cooldown = nil
    WoW.now = WoW.now + 3600
    T.OnShow(); WoW.flushTimers()
    eq("an empty reading leaves a running transmute alone", me["cd_Alchemy@Transmutes"], held)
    WoW.tradeSkill.recipes[17187].cooldown = 0
    T.OnShow(); WoW.flushTimers()
    eq("  so does a 0", me["cd_Alchemy@Transmutes"], held)
    WoW.tradeSkill.recipes[17187].cooldown = 82800
    T.OnShow(); WoW.flushTimers()
    eq("  a real reading replaces it", me["cd_Alchemy@Transmutes"], WoW.now + 82800)
    WoW.tradeSkill.recipes[17187].cooldown = nil
    me["cd_Alchemy@Transmutes"] = WoW.now + 169200 + 61
    T.OnShow(); WoW.flushTimers()
    eq("  one further ahead than it can run is ended", me["cd_Alchemy@Transmutes"], WoW.now)

    -- A craft is recorded at the cast, the window closed at once (#748).
    local fire = eventFrame:GetScript("OnEvent")
    me["cd_Alchemy@Transmutes"], me.lastUpdate = 0, 1
    T.OnShow()
    fire(eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-5", 17187)
    T.OnClose(); WoW.flushTimers()
    eq("a transmute, then a quick close: recorded", me["cd_Alchemy@Transmutes"], WoW.now + 169200)
    check("  and it reaches the other account", me.lastUpdate ~= 1)
    me["cd_Alchemy@Transmutes"] = 0
    fire(eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-6", 17559)
    eq("  with that recipe's own length", me["cd_Alchemy@Transmutes"], WoW.now + 82800)
    T.OnShow(); WoW.flushTimers()
    eq("  a scan that reads nothing right after keeps it", me["cd_Alchemy@Transmutes"], WoW.now + 82800)
    me["cd_Alchemy@Transmutes"] = 0
    fire(eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "party1", "Cast-7", 17187)
    fire(eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-8", 2329)
    fire(eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-9", nil)
    eq("  not someone else's cast, nor a recipe without a cooldown", me["cd_Alchemy@Transmutes"], 0)
    T.OnClose(); WoW.flushTimers()

    -- The login toast never fires for a 0.
    local heldShow, toastedList = AltStable.ShowAggregateToast, nil
    AltStable.ShowAggregateToast = function(list) toastedList = list end
    AltStableConfig.toastsShown = {}
    AltStableDB = { [ME] = { guid = ME, name = "Me", class = "MAGE", ["cd_Alchemy@Transmutes"] = 0 } }
    AltStable.ScanCooldowns()
    eq("a 0 (seen ready, never cast) is never toasted", toastedList, nil)
    AltStable.ShowAggregateToast = heldShow

    -- Where each character stands.
    fresh()
    local function rec(guid, name, extra)
        local c = { guid = guid, name = name, class = "MAGE", level = 60, lastUpdate = 1 }
        for k, v in pairs(extra or {}) do c[k] = v end
        AltStableDB[guid] = c
        return c
    end
    local kim = rec("Kim-1", "Kim"); local pat = rec("Pat-1", "Pat"); local lee = rec("Lee-1", "Lee")
    local low = rec("Low-1", "Low"); local new = rec("New-1", "New", { prof_Alchemy = 250 })
    local tan = rec("Tan-1", "Tan"); local raw = rec("Raw-1", "Raw"); local none = rec("None-1", "None")
    AltStableProfessionsDB = {
        ["Kim-1"] = { stamp = 1, profs = { [171] = { rank = 290, max = 300, full = 1, known = { [17187] = true } } } },
        ["Pat-1"] = { stamp = 1, profs = { [171] = { rank = 150, max = 300, known = { [17559] = true } } } },   -- partial
        ["Lee-1"] = { stamp = 1, profs = { [171] = { rank = 280, max = 300, full = 1, known = {} } } },
        ["Low-1"] = { stamp = 1, profs = { [171] = { rank = 230, max = 300, full = 1, known = {} } } },
        ["Tan-1"] = { stamp = 1, profs = { [165] = { rank = 260, max = 300, full = 1, known = {} } } },
        ["Raw-1"] = { stamp = 1, profs = { [165] = { rank = 200, max = 225, full = 1, known = {} } } },
        ["None-1"] = { stamp = 1, profs = {} },
    }
    local S = AltStable.CooldownStanding
    eq("a recipe of it known: known", (S(kim, TR)), "known")
    eq("  on a partial snapshot too", (S(pat, TR)), "known")
    local st, rank = S(lee, TR)
    eq("complete scan, none known, skill enough: learnable", st, "learnable")
    eq("  with the skill", rank, 280)
    eq("under the lowest recipe's skill: low", (S(low, TR)), "low")
    AltStableProfessionsDB["Low-1"].profs[171].rank = 275
    eq("  at exactly its skill: learnable", (S(low, TR)), "learnable")
    AltStableProfessionsDB["Low-1"].profs[171].rank = 230
    eq("  while its own hour's 225 is learnable", (S(low, IG)), "learnable")
    eq("an owner the core alone knows of: not scanned", (S(new, TR)), "unscanned")
    eq("the Shaker with Leatherworking 260: usable", (S(tan, SH)), "usable")
    eq("  with 200: low", (S(raw, SH)), "low")
    eq("no such profession: nothing", S(none, TR), nil)
    eq("  nor for a record without a guid", S({ name = "X" }, TR), nil)

    -- The tooltip's recipe lines, the names as the client gives them.
    T.names[17187], T.names[17559], T.names[25146] = "Transmute: Arcanite", "Transmute: Air to Fire", "Transmute: Elemental Fire"
    T.names[1317279] = "Transmute: Legionite"
    local function Lines(char, entry)
        local out = {}
        for _, l in ipairs(AltStable.CooldownRecipeLines(char, entry)) do
            out[#out + 1] = l[1] .. "=" .. (l[2]:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
        return table.concat(out, "; ")
    end
    eq("learnable: what the skill meets and where each is learned", Lines(lee, TR),
       "Transmute: Arcanite=Vendor; Transmute: Air to Fire=Drop; Transmute: Legionite=Recipe item")
    eq("known first, then what it could learn (not Elemental Fire's 300 at 290)", Lines(kim, TR),
       "Transmute: Arcanite=Known; Transmute: Air to Fire=Drop; Transmute: Legionite=Recipe item")
    eq("too low: the lowest, what it needs, where", Lines(low, TR), "Transmute: Arcanite=needs 275, Vendor")
    eq("an item: no recipe lines", Lines(tan, SH), "")
    eq("no profession: none", Lines(none, TR), "")
    -- An entry kept from before a newer library dropped its recipe (Codex on #721).
    check("a recipe the library no longer has: no error", (pcall(Lines, low, { line = TR.line, label = TR.label, spells = { 999999 } })))

    for id in pairs(added) do R[id] = nil end
    T.ResetState()
end

------------------------------------------------------------
-- The frame and the characters pane (#723, PR 1)
------------------------------------------------------------

do
    local function plain(t) return ((t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "")) end
    local L = AT.LAY
    -- The measures agreed with Codex: the least table is 380, the three panes 948.
    eq("the three panes need 976", L.WIDE_W, 976)
    check("  under it, the menu; from it, the pane", not AT.Wide(975) and AT.Wide(976))
    check("  the tab opens wide", AT.PREFERRED_PANEL_W >= L.WIDE_W)
    local c = AT.Columns(L.TABLE_MIN)
    eq("at its least the table's columns fit it: Recipe 150, Source 84",
       c.recipeW .. "," .. c.sourceW .. "," .. (c.knownX + L.KNOWN_W), "150,84,380")
    eq("  12 between Skill and Source, 6 elsewhere", (c.sourceX - c.skillX - L.SKILL_W) .. "," .. (c.knownX - c.sourceX - c.sourceW), "12,6")
    local mid = AT.Columns(450)
    eq("  a little wider, Source grows first", mid.recipeW .. "," .. mid.sourceW, "150,154")
    local wide = AT.Columns(700)
    check("  wider still, Source stops at 200 and Recipe takes the rest (seen in game)",
          wide.sourceW == 200 and wide.recipeW == 700 - 38 - 34 - 50 - 24 - 200 and wide.knownX + L.KNOWN_W == 700,
          wide.recipeW .. "," .. wide.sourceW)

    readModelState()
    -- The names the redraws below cache ("Spell N" from the stub) go with them.
    local heldNames = {}
    for k, v in pairs(T.names) do heldNames[k] = v end
    local heldReq, heldMin = AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize
    AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize = nil, nil
    plugin.OnActivate(main)
    local panel = AT.charsPane:GetParent()
    AT.line, AT.focus, AT.search, AT.filter, AT.onlyDrops, AT.onlyFavor, AT.selected = 171, nil, "", "all", false, false, nil
    panel._GetWidth = 1060
    AT.Refresh()
    check("at 1060: the characters pane, no menu", AT.charsPane:IsShown() and not AT.charSel:IsShown())
    eq("  the table beside it", AT.TableLeft(), 10 + 220 + 8)
    eq("  its heading names the profession's people", AT.charsPane.title:GetText(), "Your alchemists (3)")
    eq("  the profession beside the strip", AT.profLabel:GetText(), "Alchemy")

    local function rowsShown()
        local out = {}
        for _, b in ipairs(AT.charRows) do
            if b:IsShown() and b.data then
                out[#out + 1] = plain(b.name:GetText()) .. "=" .. plain(b.sub:GetText()) .. (b.sel:IsShown() and "*" or "")
            end
        end
        return table.concat(out, "; ")
    end
    eq("All characters first, selected, then each one: the skill whatever its scan",
       rowsShown(), "All characters=*; Alder=120/150 · 3 known; Birch=60/75 · 1 known; Umber=30 · not scanned")
    local function rowOf(name)
        for _, b in ipairs(AT.charRows) do
            if b:IsShown() and b.data and plain(b.name:GetText()) == name then return b end
        end
    end
    rowOf("Birch"):GetScript("OnClick")(rowOf("Birch"))
    eq("a click picks that character", AT.focus, B)
    check("  its row marked, not All", rowsShown():find("Birch=60/75 · 1 known*", 1, true)
          and not rowsShown():find("characters*", 1, true), rowsShown())
    rowOf("Birch"):GetScript("OnClick")(rowOf("Birch"))
    eq("  a second click keeps it", AT.focus, B)
    rowOf("All characters"):GetScript("OnClick")(rowOf("All characters"))
    eq("All characters is the way back", AT.focus, nil)

    -- A partial scan, and a rank nobody recorded: "?", never a made-up 0.
    eq("a partial scan says so", AT.CharLine({ owner = { state = "partial", rank = 40, max = 75 }, known = 2 }),
       "40/75 · partial, 2 known")
    eq("no rank recorded: ?", AT.CharLine({ owner = { state = "full", rank = 0, max = 0 }, known = 5 }), "? · 5 known")
    local heldLine = AT.line
    AT.line = 129
    eq("a profession with no noun: Your characters", AT.CharHeading():match("^Your %a+"), "Your characters")
    AT.line = heldLine

    -- Under 948: the same list as a menu after the tabs, the table at the panel's edge.
    AT.focus, AT.filter, AT.selected, AT.scrollRow = B, "known", { id = 2329, line = 171 }, 0
    AT.Refresh()
    panel._GetWidth = 975
    AT.Refresh()
    check("at 975: the menu, no pane", AT.charSel:IsShown() and not AT.charsPane:IsShown())
    eq("  the table from the panel's edge", AT.TableLeft(), 10)
    check("  what was picked is kept: the character, the tab, the open recipe",
          AT.focus == B and AT.filter == "known" and AT.selected and AT.selected.id == 2329)
    check("  the menu's button names the character", plain(AT.charSel:GetText()):find("Birch", 1, true), AT.charSel:GetText())
    local menu
    local realShow = AltStable.ShowMenu
    AltStable.ShowMenu = function(list, onPick, again, opts) menu = { list = list, pick = onPick, opts = opts }; return true end
    AT.charSel:GetScript("OnClick")(AT.charSel)
    AltStable.ShowMenu = realShow
    check("  a click opens the list under it", menu and menu.opts.anchor == AT.charSel)
    local texts = {}
    for _, e in ipairs(menu.list) do texts[#texts + 1] = (plain(e.text):gsub("^%s+", "")) end
    eq("  the heading, All characters, then each one with its line",
       table.concat(texts, "; "),
       "Your alchemists (3); All characters; Alder  120/150 · 3 known; Birch  60/75 · 1 known; Umber  30 · not scanned")
    check("  Birch ticked", menu.list[4].text:find(":255:255:255|t", 1, true) and menu.list[2].text:find(":60:60:60|t", 1, true))
    menu.pick(A)
    eq("  a pick picks", AT.focus, A)
    menu.pick("__all")
    eq("  All characters too", AT.focus, nil)

    -- At the 802 floor, with a recipe open: the four columns still fit.
    AT.selected = { id = 2329, line = 171 }
    panel._GetWidth = 802
    AT.Refresh()
    check("at 802 with a recipe open the table keeps its least",
          AT.cols.sourceW >= 84 and AT.cols.knownX + L.KNOWN_W <= 802 - 10 - 10 - 330 - 18,
          AT.cols.sourceW .. " " .. AT.cols.knownX)

    -- A screen too small for the floor (Codex on #724): at 600 with a recipe
    -- open the table has 232, under its least: Recipe and Skill alone.
    panel._GetWidth = 600
    AT.Refresh()
    local w
    for _, r in ipairs(AT.rowsPool) do if r:IsShown() then w = r; break end end
    check("under the least: Source and Known by step aside, their headings too",
          AT.cols.compact and w and not w.source:IsShown() and not w.known:IsShown()
          and not AT.heads.source:IsShown() and not AT.heads.known:IsShown() and AT.heads.skill:IsShown())
    check("  Recipe and Skill within the table", AT.cols.skillX + L.SKILL_W <= 600 - 10 - 10 - 330 - 18, AT.cols.skillX)
    local _, _, _, bx = AT.scrollBar:GetPoint(1)
    eq("  the list's scroll bar between it and the open recipe", bx, -(10 + 330 + 4))
    AT.selected = nil
    AT.Refresh()
    for _, r in ipairs(AT.rowsPool) do if r:IsShown() then w = r; break end end
    check("  closed, they come back", not AT.cols.compact and w.source:IsShown() and w.known:IsShown())
    bx = select(4, AT.scrollBar:GetPoint(1))
    eq("  and the bar goes back to the edge", bx, -4)

    -- The header's places (#728), at the widths Codex worked out: 802 and 975
    -- narrow, 976 and 1400 wide.
    do
        local HF = AT.HeaderFit
        local f = HF(802, false, 562, 100, 60)
        check("802 narrow: strip 10-388, search 498-698", f.stripLeft == 10 and f.stripEnd == 388
              and f.searchLeft == 498 and f.searchW == 200 and not f.compact, f.stripEnd .. " " .. f.searchLeft)
        eq("  name and count against the right edge", f.nameLeft .. " " .. f.statusLeft, (792 - 174) .. " " .. (792 - 60))
        f = HF(975, false, 562, 100, 60)
        check("975 narrow: search 671", f.stripLeft == 10 and f.searchLeft == 671)
        f = HF(976, true, 562, 100, 60)
        check("976 wide: strip 239-617, inside the table's 238-618", f.stripLeft == 239 and f.stripEnd == 617
              and f.searchLeft == 672 and f.searchW == 200, f.stripLeft .. " " .. f.searchLeft)
        check("  name over the characters pane, row 1", f.row == 1 and f.nameLeft == 10 and f.statusLeft == 10 + 100 + 14)
        f = HF(1400, true, 562, 100, 60)
        check("1400 wide: strip 451-829, search 1096", f.stripLeft == 451 and f.searchLeft == 1096)
        -- Clamped to a small screen (Codex on #729): the strip tightens, and
        -- the search box never runs over it.
        f = HF(535, false, 562, 100, 60)
        check("535: the strip compact, the search box after it", f.compact and f.stripEnd == 10 + 344
              and f.searchLeft >= f.stripEnd + 8 and f.searchW >= 60, f.stripEnd .. " " .. f.searchLeft .. " " .. f.searchW)
        for w = 400, 1500 do
            local g = HF(w, w >= 976, 562, 100, 60)
            if g.searchW > 0 and g.searchLeft < g.stripEnd + 8 then
                check("never over the strip, at " .. w, false); break
            end
        end
        f = HF(470, false, 562, 100, 60)
        eq("  no room at all: no search box", f.searchW, 0)
        f = HF(500, false, 562, 100, 60)
        eq("  500: too narrow to type in (template insets 16 + 20): none", f.searchW, 0)
        for w = 400, 1500 do
            local g = HF(w, w >= 976, 562, 100, 60)
            if g.searchW > 0 and g.searchW < 60 then check("a search box shown is 60 or wider, at " .. w, false); break end
        end
        f = HF(802, false, 562, 200, 60)
        eq("  a long name is cut to the room", f.nameW, 222 - 60 - 14)
        f = HF(802, false, 562, 100, 300)
        check("  a long count: the name goes, the count is cut", f.nameW == 0 and f.statusW == 222
              and f.statusLeft == 570, f.nameW .. " " .. f.statusW)
        f = HF(802, false, 562, 40, 160)
        eq("  a short name that fits whole stays", f.nameW, 40)
        f = HF(802, false, 562, 100, 160)
        eq("  a cut one under 60 goes", f.nameW, 0)
    end

    -- The header at 600: the search box clear of the profession strip, the
    -- profession's name gone for want of room (Codex on #724, #728).
    local tb = AT.toolbar
    check("at 600 the search box starts after the strip", tb and tb.searchLeft >= tb.stripEnd + 8
          and AT.profLabel and not AT.profLabel:IsShown(), tb and (tb.searchLeft .. " " .. tb.stripEnd))
    eq("  and is as wide as the room left", AT.searchBox:GetWidth(), 600 - 10 - 84 - 10 - 388 - 8)
    check("  the count stays, cut to the room after the menu", AT.countFS:IsShown()
          and AT.countFS:GetWidth() == 600 - 10 - (AT.charSelRight + 8))
    panel._GetWidth = 1060
    AT.Refresh()
    check("at 1060 it is 200 and the name shows", AT.toolbar.searchW == 200 and AT.profLabel:IsShown())
    -- Wide (#728): the name over the characters pane, in the strip's row; the
    -- strip over the table's column.
    local _, _, _, nx, ny = AT.profLabel:GetPoint(1)
    check("  over the characters pane, in the strip's row", nx == 10 and ny == -(8 + 13), nx .. " " .. ny)
    local _, _, _, stx = AT.strip:GetPoint(1)
    eq("  the strip centred over the table's column", stx, 238 + math.floor((1060 - 10 - 330 - 18 - 238 - 378) / 2))
    AT.selected = { id = AT.rows[1].id, line = AT.rows[1].line }
    AT.Refresh()
    eq("  and stays put when a recipe opens", select(4, AT.strip:GetPoint(1)), stx)
    AT.selected = nil
    -- Narrow again by Layout alone (a resize): the strip back at the left, the
    -- name in the tab row.
    panel._GetWidth = 900
    AT.Layout()
    eq("narrow by a resize: the strip from the left", select(4, AT.strip:GetPoint(1)), 10)
    eq("  the name in the tab row", select(5, AT.profLabel:GetPoint(1)), -(8 + 26 + 8 + 9))
    panel._GetWidth = 1060
    AT.Layout()
    eq("  wide again: the name back over the pane", select(5, AT.profLabel:GetPoint(1)), -(8 + 13))
    -- Clamped small (Codex on #729): the icons close up, then the search box goes.
    panel._GetWidth = 535
    AT.Layout()
    eq("535: Cooking closer in the compact strip", select(4, AT.pick[10]:GetPoint(1)), 3 + 9 * 28 + 4)
    check("  the search box still there", AT.searchBox:IsShown())
    do
        local heldFilter = AT.filter
        AT.filter, AT.search = "all", ""
        AT.Refresh()
        local all = #AT.rows
        AT.search = (AT.rows[1] and AT.rows[1].name or "x"):lower()
        AT.Refresh()
        local searched = #AT.rows
        check("  (a search that narrows the list)", searched > 0 and searched < all, searched .. " of " .. all)
        AT._pending = false   -- an earlier test's request, its timer dropped
        panel._GetWidth = 470
        AT.Layout()
        check("470: no room for the search box: hidden, not over the strip", not AT.searchBox:IsShown())
        WoW.flushTimers()
        check("  the search it held is cleared, the list redrawn", AT.search == "" and #AT.rows ~= searched,
              AT.search .. " " .. #AT.rows .. " " .. searched)
        AT.filter = heldFilter
        AT.Refresh()
    end
    panel._GetWidth = 1060
    AT.Layout()
    eq("  back: the icons spaced again", select(4, AT.pick[10]:GetPoint(1)), 7 + 9 * 30 + 8)
    check("  the search box back", AT.searchBox:IsShown())
    panel._GetWidth = 600
    AT.Refresh()

    -- GPT on #724: banded rows, silver pane borders.
    local shown = {}
    for _, r in ipairs(AT.rowsPool) do if r:IsShown() then shown[#shown + 1] = r end end
    local a1, a2 = shown[1].stripe._colorTexture[4], shown[2].stripe._colorTexture[4]
    check("the rows alternate their band", a1 ~= a2, tostring(a1) .. " " .. tostring(a2))
    local edge = AT.charsPane._backdropBorder
    check("  the side panes' border is silver, not gold", edge and edge[3] > edge[2] - 0.1 and edge[2] > 0.7 and edge[1] < 0.9,
          edge and table.concat(edge, ","))

    -- An empty star stays visible on the bands (GPT on #724).
    local heldFocus = AT.focus
    AT.PickCharacter(AT.cardData[1])
    local starTex
    for _, r in ipairs(AT.rowsPool) do
        local t = r:IsShown() and r.star and r.star:IsShown() and r.star.tex
        if t and t._atlas == "auctionhouse-icon-favorite-off" then starTex = t; break end
    end
    check("an empty star at 0.65", starTex and math.abs(starTex:GetAlpha() - 0.65) < 1e-6, starTex and starTex:GetAlpha())
    AT.focus = heldFocus
    AT.Refresh()
    local allRow = AT.charRows[1]
    local p1 = { allRow.name:GetPoint(1) }
    check("All characters: one line, centred on its icon", p1[1] == "LEFT" and (allRow.sub:GetText() or "") == "", tostring(p1[1]))

    -- The headings sort (#723, PR 2): Recipe, Skill and Known by, not Source.
    panel._GetWidth = 1060
    AT.selected = nil
    AT.Refresh()
    local HB = AT.headBtn
    check("every heading answers a click, Source too", HB.recipe and HB.skill and HB.known and HB.source
          and HB.recipe:IsShown() and HB.source:IsShown())
    check("  no arrow before a click", not HB.recipe.arrow:IsShown() and not HB.skill.arrow:IsShown())
    local firstVisible = function()
        for _, r in ipairs(AT.rowsPool) do if r:IsShown() then return r.row.id end end
    end
    AT.scrollRow = 2
    HB.known:GetScript("OnClick")(HB.known)
    check("Known by: most first, the arrow on it, from the top",
          AT.sort.key == "known" and AT.sort.desc and HB.known.arrow:IsShown()
          and not HB.recipe.arrow:IsShown() and AT.scrollRow == 0)
    local kFirst = #AT.rows[1].knownBy
    local most = true
    for _, r in ipairs(AT.rows) do if #r.knownBy > kFirst then most = false end end
    check("  the first row is one most know", most and firstVisible() == AT.rows[1].id)
    eq("  pointing down", table.concat(HB.known.arrow._texCoord or {}, ","), "0,1,0,1")
    HB.known:GetScript("OnClick")(HB.known)
    check("  again: reversed", AT.sort.key == "known" and not AT.sort.desc)
    eq("  pointing up", table.concat(HB.known.arrow._texCoord or {}, ","), "0,1,1,0")
    HB.recipe:GetScript("OnClick")(HB.recipe)
    check("another heading: its own first direction", AT.sort.key == "recipe" and not AT.sort.desc)
    HB.source:GetScript("OnClick")(HB.source)
    check("Source: A-Z first, its arrow up", AT.sort.key == "source" and not AT.sort.desc and HB.source.arrow:IsShown()
          and table.concat(HB.source.arrow._texCoord or {}, ",") == "0,1,1,0")
    HB.recipe:GetScript("OnClick")(HB.recipe)
    local inOrder = true
    for i = 2, #AT.rows do
        if (AT.rows[i - 1].name or ""):lower() > (AT.rows[i].name or ""):lower() then inOrder = false end
    end
    check("  the rows A-Z", inOrder)
    -- Skill twice: high to low, which the default order never is.
    HB.skill:GetScript("OnClick")(HB.skill)
    HB.skill:GetScript("OnClick")(HB.skill)
    local lf, ll = AT.rows[1].recipe.learn, AT.rows[#AT.rows].recipe.learn
    check("Skill twice: the list high to low", AT.sort.desc and lf > ll, lf .. " " .. ll)
    -- A new order starts at the top (the fixture is too short to stay scrolled).
    local realRefresh = AT.Refresh
    AT.Refresh = function() end
    AT.scrollRow = 5
    AT.SortBy("recipe")
    AT.Refresh = realRefresh
    eq("  a new order starts from the top", AT.scrollRow, 0)
    AT.Refresh()
    -- Another profession, by its button (Codex on #726: the line set by hand
    -- was the one already shown).
    local held = AT.line
    local other
    for i, p in ipairs(T.PROFESSIONS) do if p.line ~= held then other = i; break end end
    AT.pick[other]:GetScript("OnClick")(AT.pick[other])
    check("another profession keeps the sort", AT.line == T.PROFESSIONS[other].line and AT.line ~= held
          and AT.sort and AT.sort.key == "recipe" and HB.recipe.arrow:IsShown(), tostring(AT.line))
    AT.line = held
    AT.sort = nil
    AT.Refresh()

    -- The strip (#728): no counts, a gold frame on the selected one, a
    -- divider before Cooking, the unowned dimmed in their icon alone.
    do
        local selIdx, unowned
        for i, p in ipairs(T.PROFESSIONS) do
            if p.line == AT.line then selIdx = i end
            if #AT._owners[p.line].list == 0 then unowned = unowned or i end
        end
        check("no counts on the icons", AT.pick[1].count == nil)
        check("the selected profession framed, the others not", AT.pick[selIdx].sel:IsShown()
              and not AT.pick[selIdx == 1 and 2 or 1].sel:IsShown())
        check("  in gold", AT.pick[selIdx].sel._backdropBorder and AT.pick[selIdx].sel._backdropBorder[2] == 0.82)
        eq("Cooking after the divider", select(4, AT.pick[10]:GetPoint(1)), 7 + 9 * 30 + 8)
        check("  the selected icon at full brightness", (AT.pick[selIdx].icon:GetVertexColor()) == 1)
        local other = AT.pick[selIdx == 1 and 2 or 1].icon
        eq("  an idle one at 82% (GPT on #729)", (other:GetVertexColor()), 0.82)
        check("  the divider there", AT.strip.div ~= nil)
        check("an unowned profession: its icon dimmed, the button not", unowned
              and AT.pick[unowned].icon:GetAlpha() == 0.45 and AT.pick[unowned]:GetAlpha() == 1)

        -- A click: saved, the search and the selected alt cleared.
        AT.search, AT.focus = "elixir", AT.cardData[1] and AT.cardData[1].owner.guid
        AT.pick[unowned]:GetScript("OnClick")(AT.pick[unowned])
        local ul = T.PROFESSIONS[unowned].line
        check("a click saves the profession", AltStableConfig.professionsLine == ul)
        check("  and clears the search and the selected alt", AT.search == "" and AT.focus == nil)
        check("  nobody has it, Known: nothing, the empty text says why", #AT.rows == 0 and AT.emptyFS:IsShown())
        local heldFilter = AT.filter
        AT.filter = "all"
        AT.Refresh()
        check("  All recipes: its catalogue, without the empty text over it",
              #AT.rows > 0 and not AT.emptyFS:IsShown(), #AT.rows)
        AT.filter = heldFilter
        -- Reopened: the saved one, owned or not.
        AT.line = nil
        AT.Refresh()
        eq("reopened: the saved profession, though nobody has it", AT.line, ul)
        AltStableConfig.professionsLine = 99999
        AT.line = nil
        AT.Refresh()
        eq("  one the game doesn't have: the most-alts default", AT.line, held)
        AltStableConfig.professionsLine = nil
        AT.line = held
        AT.Refresh()
    end

    -- The menu keeps a running cooldown (Codex on #724).
    AT.cardData[1].cooldown = { label = "Transmute", left = 3 * 3600 + 20 * 60 }
    local entries = AT.CharMenuEntries()
    check("the menu's entry has its running cooldown", plain(entries[3].text):find("Transmute 3h 20m", 1, true), plain(entries[3].text))
    AT.cardData[1].cooldown = { label = "Transmute", left = 0 }
    check("  or that it is ready", plain(AT.CharMenuEntries()[3].text):find("Transmute ready", 1, true))
    AT.cardData[1].cooldown = nil

    -- A search spans every profession: the label says so.
    AT.selected = nil
    AT.search = "elixir"
    AT.Refresh()
    eq("searching: All professions", AT.profLabel:GetText(), "All professions")
    AT.search = ""
    panel._GetWidth = nil
    plugin.OnDeactivate(main)
    AltStable.RequestPluginSize, AltStable.EnsureWindowMinSize = heldReq, heldMin
    for k in pairs(T.names) do T.names[k] = nil end
    for k, v in pairs(heldNames) do T.names[k] = v end
    T.ResetState()
end

-- The Known by cell (#723): k of the n shown owners, "?" while one not fully
-- scanned may know it too; the row's tooltip names them.
do
    local K = AT.KnownByText
    local function plainK(t) return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local function full(known) return { state = "full", known = known or {}, rank = 100, max = 150 } end
    local o1, o2 = full({ [2329] = true }), full()
    eq("k of n", plainK(K({ id = 2329, owners = { o1, o2 }, knownBy = { o1 } })), "1/2")
    check("  white when some do", K({ id = 2329, owners = { o1, o2 }, knownBy = { o1 } }):find("|cffffffff", 1, true))
    eq("all of them: green", K({ id = 2329, owners = { o1 }, knownBy = { o1 } }), "|cff40ff401/1|r")
    eq("none of them: grey", K({ id = 2329, owners = { o2 }, knownBy = {} }), "|cff8888880/1|r")
    eq("nobody shown has the profession: a dash, never green", K({ id = 2329, owners = {}, knownBy = {} }), "|cff888888-|r")
    local u = { state = "unscanned", known = {}, rank = 50, max = 75 }
    eq("one not scanned may know it: a ?", plainK(K({ id = 2329, owners = { o1, u }, knownBy = { o1 } })), "1/2 ?")
    local p = { state = "partial", known = { [2329] = true }, rank = 50, max = 75 }
    eq("  not for a partial one known to know it (Codex on #723)",
       plainK(K({ id = 2329, owners = { o1, p }, knownBy = { o1, p } })), "2/2")
end

-- A filter button is as wide as its words, 58 at least (#534: "Unknown to all").
eq("a filter button fits its words", AT.FilterButtonWidth(77), 89)
eq("  58 at least", AT.FilterButtonWidth(40), 58)

------------------------------------------------------------
-- The recipes come from LibForeverRecipes-1.0 (#697)
------------------------------------------------------------
do
    local RD = T.RD
    local itg = RD.Adapt({ line = 171, learn = 225, orange = 225, yellow = 250, green = 262, grey = 275,
                           makes = 3577, src = "tv", cd = "Iron to Gold", items = { 1 }, ilearn = { 1, 230 } })
    eq("the library's record: its one line", table.concat(itg.skill, ","), "171")
    eq("  the colours as one list", table.concat(itg.colors, ","), "225,250,262,275")
    eq("  the sources in code order, as the generated table had them (Codex on #697)", table.concat(itg.src, ","), "5,6")
    eq("  so Iron to Gold still says Vendor first", T.SourceText(itg), "Vendor, Trainer")
    eq("  cd, items and ilearn as they are", itg.cd .. "|" .. itg.items[1] .. "|" .. table.concat(itg.ilearn, ","),
       "Iron to Gold|1|1,230")
    local bare = RD.Adapt({ line = 164 })
    check("  no colours and no sources stay nil", bare.colors == nil and bare.src == nil)
    eq("a letter the plugin doesn't know reads Other", T.SourceText(RD.Adapt({ line = 164, src = "zt" })), "Other, Trainer")
    check("  and isn't a trainer", T.HasNonTrainerSource(RD.Adapt({ line = 164, src = "z" })))

    T.ResetState()
    local asked = FakeRecipeLib.asked
    local r1 = RD.Recipe(2329)
    check("a recipe is adapted once, then kept", r1 ~= nil and RD.Recipe(2329) == r1 and FakeRecipeLib.asked == asked + 1)
    check("  one the library lacks is nil, and asked once", RD.Recipe(999999) == nil and RD.Recipe(999999) == nil
          and FakeRecipeLib.asked == asked + 2)
    AltStable.CooldownCatalogue()
    check("  (the cooldown catalogue is built)", AT.cdCatalogue ~= nil)
    RecipesChanged()
    local r2 = RD.Recipe(2329)
    check("a newer library (Revision moved) drops what was built from the old",
          r2 ~= nil and r2 ~= r1 and AT.cdCatalogue == nil)
    -- The catalogue itself asks first, so a kept one never outlives its library.
    local cat1 = AltStable.CooldownCatalogue()
    RecipesChanged()
    check("the cooldown catalogue is rebuilt after a newer library (Codex on #721)", AltStable.CooldownCatalogue() ~= cat1)

    -- The cache is bounded: past CAP it starts over (Codex on #721).
    T.ResetState()
    local cap = RD.CAP
    RD.CAP = 2
    RD.Recipe(2329); RD.Recipe(2331)
    local r3 = RD.Recipe(2332)
    local held = 0
    for _ in pairs(RD.cache) do held = held + 1 end
    check("the cache holds at most CAP recipes", held <= 2 and RD.count <= 2, tostring(held))
    check("  and the one past it is still served", r3 ~= nil and RD.Recipe(2332) == r3)
    RD.CAP = cap

    -- A search adapts the recipes whose name matches, not every one it passes.
    T.ResetState()
    local heldNames = WoW.spellNames
    WoW.spellNames = { [2331] = "Elixir of Lesser Agility" }
    asked = FakeRecipeLib.asked
    T.BuildRows({ search = "agility" })
    eq("a search adapts only what its name matches", FakeRecipeLib.asked - asked, 1)
    WoW.spellNames = heldNames

    -- No library at all (it failed to load): nothing, and no error.
    local held = LibStub.libs["LibForeverRecipes-1.0"]
    LibStub.libs["LibForeverRecipes-1.0"] = nil
    T.ResetState()
    check("no library: no recipe", RD.Recipe(2329) == nil)
    eq("  and an empty catalogue", count(T.Catalogue(171, {})), 0)
    LibStub.libs["LibForeverRecipes-1.0"] = held
    T.ResetState()
end

WoW.finish("test_professions", passed, failed)
