------------------------------------------------------------
-- test_filter.lua - the sheet's filter (#513, Filter.lua), on the built sheet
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
dofile("Played.lua")
dofile("LegacyTalents.lua")
dofile("Reputations.lua")
dofile("Config.lua")
dofile("WorldBuffs.lua")
dofile("Toasts.lua")
dofile("Columns.lua")
dofile("Cooldowns.lua")
dofile("RowRenderer.lua")
dofile("CharacterMenu.lua")
dofile("ItemActions.lua")
dofile("SidebarLayout.lua"); dofile("Filter.lua"); dofile("SheetUI.lua")

local F, T, LT = AltStable.Filter, AltStable._test, AltStable.LegacyTalents
local GOLD, DAY = 10000, 86400
local now = time()
local rep = AltStable.RepField(AltStable.REPUTATIONS[1].id)

local function Legacy(cap, spent)
    local trees = {}
    for i, id in ipairs(LT.TREES) do trees[i] = { tree = id, spent = i == 1 and spent or 0, nodes = {} } end
    return LT.Encode({ cap = cap, trees = trees })
end

AltStableConfig.enableOpenAnimation = false
AltStableConfig.sidebarGrouped = false
AltStableConfig.sheetGroupByRealm = false
AltStableDB = {
    a = { guid = "a", name = "Ann", class = "MAGE", realm = "R", level = 60, ilvl = 60, money = 100 * GOLD,
          lastUpdate = now, mail_count = 2, mail_expiry = now + 20 * DAY, legacyTalents = Legacy(6, 6) },
    b = { guid = "b", name = "Bob", class = "ROGUE", realm = "R", level = 25, ilvl = 20, money = 10 * GOLD,
          lastUpdate = now, mail_count = 1, mail_expiry = now + 2 * DAY, restPercent = 150,
          legacyTalents = Legacy(6, 4), [rep] = 5 },
    c = { guid = "c", name = "Cat", class = "MAGE", realm = "R", level = 31, ilvl = 30, money = 1 * GOLD,
          lastUpdate = now, restPercent = 20 },
    d = { guid = "d", name = "Dan", class = "WARRIOR", realm = "R", level = 9, ilvl = 4, money = 5 * GOLD,
          lastUpdate = now },
}

local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "")) end
local function Footer() return plain(T.FooterText()) end
local function Names()
    local n = T.DisplayNames()
    table.sort(n)
    return table.concat(n, ",")
end
local function With(filter) AltStableConfig.sheetFilter = filter; AltStable.UpdateColumnsButton(); AltStable.RefreshSheet() end

AltStable.EnsureSheetVisible()
AltStable.RefreshSheet()
local btnFor = {}
for _, b in ipairs(T.sidebarBtns) do if b.sectionId then btnFor[b.sectionId] = b end end
local function Open(id) btnFor[id]:GetScript("OnClick")(btnFor[id]) end

------------------------------------------------------------
-- Off, as it starts
------------------------------------------------------------
check("no filter to start with", not F.On())
eq("  everybody listed", Names(), "Ann,Bob,Cat,Dan")
check("  the footer as it always was", Footer():find("4  chars", 1, true) and not Footer():find("Total for", 1, true), Footer())
check("  the button shown, its cross not", T.filterBtn:IsShown() and not T.filterClear:IsShown())
local plainWidth = AltStable.GetTitleBarRequiredWidth()
AltStableConfig.sheetFilter = "junk"
check("a damaged setting filters nobody", not F.On() and F.Matches(AltStableDB.a))
AltStableConfig.sheetFilter = { levels = {}, classes = {}, mail = false }
check("  nor an empty one", not F.On() and F.Matches(AltStableDB.a))

------------------------------------------------------------
-- Each kind
------------------------------------------------------------
With({ levels = { [20] = true } })
eq("a level range", Names(), "Bob")
With({ levels = { [0] = true, [30] = true } })
eq("  two of them: either", Names(), "Cat,Dan")
With({ levels = { [60] = true } })
eq("  the cap", Names(), "Ann")
With({ classes = { MAGE = true } })
eq("a class", Names(), "Ann,Cat")
With({ classes = { MAGE = true, ROGUE = true } })
eq("  two of them: either", Names(), "Ann,Bob,Cat")
With({ classes = { MAGE = true }, levels = { [30] = true } })
eq("a class and a level: both", Names(), "Cat")
With({ mail = true })
eq("has mail", Names(), "Ann,Bob")
With({ expiring = true })
eq("mail expiring soon", Names(), "Bob")
AltStableDB.a.mail_expiry = now - DAY
AltStable.RefreshSheet()
eq("  one past its date with more behind it is as pressing", Names(), "Ann,Bob")
AltStableDB.a.mail_expiry = now + 20 * DAY
With({ rested = true })
eq("fully rested, never at the cap", Names(), "Bob")
With({ legacy = true })
eq("unspent Legacy points", Names(), "Bob")
With({ mail = true, classes = { MAGE = true } })
eq("a quick filter narrows the rest", Names(), "Ann")
AltStableDB.x = { guid = "x", name = "Xed", realm = "R", lastUpdate = now }
With({ levels = { [0] = true } })
eq("a record with no level or class: in no range", Names(), "Dan")
With({ classes = { MAGE = true } })
eq("  and of no class", Names(), "Ann,Cat")
AltStableDB.x = nil

------------------------------------------------------------
-- The footer totals who is shown, and says of how many
------------------------------------------------------------
With({ classes = { MAGE = true } })
check("the footer says how many of how many", Footer():find("Total for 2 of 4 chars", 1, true), Footer())
check("  their levels", Footer():find("91  total levels", 1, true), Footer())
check("  their gold", Footer():find("101 total gold", 1, true), Footer())
check("  their item level", Footer():find("45 avg iLvl", 1, true), Footer())
local all = AltStable.CharacterTotals()
eq("the account's own totals don't change", all.characters .. "/" .. all.money, "4/" .. 116 * GOLD)
AltStable.SetCharacterHidden("c", true)
AltStable.RefreshSheet()
eq("hidden is still hidden", Names(), "Ann")
check("  and out of both numbers", Footer():find("Total for 1 of 3 chars", 1, true), Footer())
AltStable.SetCharacterHidden("c", false)

------------------------------------------------------------
-- The title bar
------------------------------------------------------------
With({ levels = { [20] = true, [30] = true }, classes = { MAGE = true }, mail = true })
eq("the filter in words, neighbouring ranges as one", F.Text(), "Level 20-39 \194\183 Mage \194\183 Has mail")
check("  beside the tab's name", plain(T.sectionText:GetText()):find("Level 20-39", 1, true), T.sectionText:GetText())
check("  the cross shown", T.filterClear:IsShown())
local _, stop = T.sectionText:GetPoint(2)
check("  the text stops short of it", stop == T.filterClear)
check("  and the window has room for it", AltStable.GetTitleBarRequiredWidth() > plainWidth
      and T.frame:GetWidth() >= AltStable.GetTitleBarRequiredWidth())
With({ levels = { [0] = true, [30] = true, [50] = true, [60] = true },
       classes = { MAGE = true, ROGUE = true, WARRIOR = true }, mail = true, expiring = true, rested = true })
eq("a long one is counted", F.Text(), "3 level ranges \194\183 3 classes \194\183 3 quick filters")
eq("  its tooltip has it all", table.concat(F.Lines(), "/"),
   "Level 1-9, 30-39, 50-60/Mage, Rogue, Warrior/Has mail/Mail expiring soon/Fully rested")

------------------------------------------------------------
-- Nobody left
------------------------------------------------------------
eq("nobody matches", Names(), "")
eq("  and the grid says so", T.EmptyText(), F.EMPTY)
check("  the footer too", Footer():find("Total for 0 of 4 chars", 1, true), Footer())
T.filterClear:GetScript("OnClick")(T.filterClear)
eq("the cross clears it", AltStableConfig.sheetFilter, nil)
eq("  everybody back", Names(), "Ann,Bob,Cat,Dan")
eq("  the message gone", T.EmptyText(), nil)
check("  the cross too", not T.filterClear:IsShown())
eq("  the title as it was", AltStable.GetTitleBarRequiredWidth(), plainWidth)

------------------------------------------------------------
-- The menu
------------------------------------------------------------
local function Labels()
    local out = {}
    for _, l in ipairs(T.MenuLabels()) do out[#out + 1] = plain(l):match("^%s*(.-)%s*$") end
    return table.concat(out, "|")
end
T.filterBtn:GetScript("OnClick")(T.filterBtn)
check("Filter opens its menu", T.MenuIsShown() and T.filterBtn._open == true)
eq("  the levels and classes there are, in order", Labels(),
   "Show only|Has mail|Mail expiring soon|Fully rested|Unspent Legacy points|"
   .. "Level|1-9|20-29|30-39|60|Class|Mage|Rogue|Warrior|Clear the filter")
check("  nothing to clear yet", T.MenuEntry("__clear")._disabled)
T.MenuClick("class:ROGUE")
eq("picking a class filters at once", Names(), "Bob")
check("  the menu stays, its cross and Clear usable", T.MenuIsShown() and T.filterClear:IsShown()
      and not T.MenuEntry("__clear")._disabled)
check("  the other classes are still offered", T.MenuEntry("class:MAGE") ~= nil)
T.MenuClick("level:20")
T.MenuClick("mail")
eq("  picks add up", F.Text(), "Level 20-29 \194\183 Rogue \194\183 Has mail")
T.MenuClick("level:20")
T.MenuClick("mail")
T.MenuClick("class:ROGUE")
eq("all unpicked: no filter is saved", AltStableConfig.sheetFilter, nil)
T.MenuClick("class:ROGUE")
AltStableDB.b.class = "PRIEST"
AltStable.RefreshSheet()
check("a class nobody has any more can be unpicked", T.MenuEntry("class:ROGUE") ~= nil)
AltStableDB.b.class = "ROGUE"
T.MenuClick("__clear")
check("Clear the filter clears it", not F.On() and T.MenuIsShown())
AltStableDB.b.legacyTalents, AltStableDB.a.legacyTalents = nil, nil
AltStable.RefreshSheet()
check("Legacy points aren't offered with nobody's read", T.MenuEntry("legacy") == nil)
T.MenuEscape()
check("Escape closes it", not T.MenuIsShown() and T.filterBtn._open == false)

------------------------------------------------------------
-- The other tabs
------------------------------------------------------------
With({ classes = { MAGE = true } })
Open("gear")
eq("every tab of the sheet is filtered", Names(), "Ann,Cat")
AltStableConfig.repLayout = nil
AltStable.SetRepLayout(true)
Open("rep")
local cols = T.ColumnLayout()
eq("Reputations by faction: a column per character shown", #cols, 2)
With({ classes = { PRIEST = true } })
eq("  nobody: why", T.EmptyText(), F.EMPTY)
AltStable.SetRepLayout(false)

local during
AltStable.RegisterPlugin({ id = "test513", label = "Test 513", _isPlugin = true,
                           OnActivate = function() during = Footer() end })
for _, b in ipairs(T.sidebarBtns) do if b.lbl and b.lbl:GetText() == "Test 513" then btnFor.plugin = b end end
Open("summary")
check("(filtered on the sheet)", Footer():find("0 of 4", 1, true), Footer())
Open("plugin")
check("a plugin's tab counts everyone, from its first draw", during and during:find("4  chars", 1, true)
      and during:find("116 total gold", 1, true), tostring(during))
AltStable.RefreshSheet()
check("  and after a refresh", Footer():find("4  chars", 1, true), Footer())
check("  no Filter button, no cross", not T.filterBtn:IsShown() and not T.filterClear:IsShown())
check("  no filter in the title", not T.sectionText:GetText():find("Priest", 1, true), T.sectionText:GetText())
eq("  no message over it", T.EmptyText(), nil)
Open("summary")
check("back on the sheet, still filtered", Footer():find("0 of 4", 1, true) and T.filterClear:IsShown(), Footer())

------------------------------------------------------------
-- Fully rested is the cap itself, not a percent that rounds to it (Codex, #756)
------------------------------------------------------------
With(nil)
local function Alt(pct) return { guid = "z", name = "Zed", level = 30, restPercent = pct, restTimestamp = time() } end
check("149.6% isn't fully rested", not AltStable.IsFullyRested(Alt(149.6)))
eq("  though it shows as 150", (AltStable.ComputeLiveRestedPercent(Alt(149.6))), 150)
check("  150% is", AltStable.IsFullyRested(Alt(150)))
-- An alt as the scanner saves it: 1499 of 1000 is 149, rounded down, beside
-- the raw XP. An inn adds 0.625% an hour: the last 0.1% takes 10 minutes.
local function Saved(xp, max, pct, minutes)
    return { guid = "z", name = "Zed", level = 30, restXP = xp, xpMax = max, restPercent = pct,
             restedArea = true, restTimestamp = time() - minutes * 60 }
end
check("an alt saved at 149.9%, 5 minutes in an inn: not yet", not AltStable.IsFullyRested(Saved(1499, 1000, 149, 5)))
check("  10 minutes: fully rested", AltStable.IsFullyRested(Saved(1499, 1000, 149, 10)))
check("  no raw XP: from the percent, so 96 minutes", not AltStable.IsFullyRested(Saved(nil, nil, 149, 90))
      and AltStable.IsFullyRested(Saved(nil, nil, 149, 97)))
check("  raw XP that disagrees with the percent isn't used", not AltStable.IsFullyRested(Saved(1500, 1000, 40, 10)))
check("  nor with no maximum", not AltStable.IsFullyRested(Saved(1500, 0, 40, 10)))
local oldLevel, oldMax, oldRest = WoW.level, WoW.xpMax, WoW.restXP
local me = { guid = UnitGUID("player"), name = "Me", level = 20 }
WoW.level, WoW.xpMax, WoW.restXP = 20, 1000, 1496
check("the played character: 149.6% isn't either", not AltStable.IsFullyRested(me))
eq("  shown as 150 too", (AltStable.ComputeLiveRestedPercent(me)), 150)
WoW.restXP = 1500
check("  the cap is", AltStable.IsFullyRested(me))
me.level = 60
check("  never at the level cap", not AltStable.IsFullyRested(me))
WoW.level, WoW.xpMax, WoW.restXP = oldLevel, oldMax, oldRest

------------------------------------------------------------
-- The World Buffs column's clock, with a character leaving the filter
------------------------------------------------------------
do
    local heldNow, heldCols = WoW.now, AltStableConfig.sheetHiddenColumns
    local heldMail, heldExpiry = AltStableDB.d.mail_count, AltStableDB.d.mail_expiry
    Open("summary")
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    AltStableDB.d.mail_count, AltStableDB.d.mail_expiry = 1, now + 100
    With({ mail = true })
    local function Tick() T.BuffClock:GetScript("OnUpdate")(T.BuffClock, 1) end
    Tick()
    check("one with mail is listed", ("," .. Names() .. ","):find(",Dan,", 1, true), Names())
    local footer = Footer()
    WoW.now = now + 101
    Tick()
    check("its mail expired: gone on the buffs' tick", not ("," .. Names() .. ","):find(",Dan,", 1, true), Names())
    check("  the footer with it", Footer() ~= footer, Footer())
    WoW.now, AltStableConfig.sheetHiddenColumns = heldNow, heldCols
    AltStableDB.d.mail_count, AltStableDB.d.mail_expiry = heldMail, heldExpiry
    With({})
end

------------------------------------------------------------
-- The Cooldowns view: its own characters (Codex, #756)
------------------------------------------------------------
local VS, realNow = T.ViewStrip, WoW.now
local MOON, SALT = "cd_Tailoring@Mooncloth", "cd_Leatherworking@Salt Shaker"
AltStableDB.b[MOON] = now + 5 * DAY
AltStableDB.d[SALT] = now - 10
Open("skills")
local _, cdTab = T.ViewTabs()
cdTab:GetScript("OnClick")(cdTab)
eq("(on the Cooldowns view)", T.ActiveSection().id, "cooldowns")
eq("Cooldowns lists who has one", Names(), "Bob,Dan")
check("  no filter: the footer counts everyone, and says how many are listed",
      Footer():find("4  chars  (2 listed)", 1, true), Footer())
With({ classes = { MAGE = true, ROGUE = true } })
eq("filtered", Names(), "Bob")
check("  the footer counts the one listed, not the mages", Footer():find("Total for 1 of 4 chars  25  total levels", 1, true), Footer())
check("  their gold", Footer():find("10 total gold", 1, true), Footer())
check("  their item level", Footer():find("20 avg iLvl", 1, true), Footer())
With({ classes = { MAGE = true } })
eq("nobody left", Names(), "")
check("  and nobody counted", Footer():find("Total for 0 of 4 chars", 1, true), Footer())
eq("  the filter is why", T.EmptyText(), F.EMPTY)
AltStableDB.b[MOON], AltStableDB.d[SALT] = nil, nil
AltStable.RefreshSheet()
check("nobody has a cooldown at all: the view's own guidance, not the filter's",
      T.EmptyText() ~= nil and T.EmptyText() ~= F.EMPTY, tostring(T.EmptyText()))

-- The clock takes the only mail away: rows, columns and footer together.
AltStableDB.b[MOON], AltStableDB.d[SALT] = now + 5 * DAY, now - 10
AltStableDB.d.mail_count, AltStableDB.d.mail_expiry = 1, now + 100
With({ mail = true })
eq("two with mail and a cooldown", Names(), "Bob,Dan")
local columns = #T.ColumnLayout()
local refreshes, realRefresh = 0, AltStable.RefreshSheet
AltStable.RefreshSheet = function() refreshes = refreshes + 1; realRefresh() end
VS.Tick()
eq("  a tick with nothing changed refreshes nothing", refreshes, 0)
WoW.now = now + 101
VS.Tick()
eq("a mail expiring: the row goes on the next tick", Names(), "Bob")
check("  the footer with it", Footer():find("Total for 1 of 4 chars", 1, true), Footer())
eq("  and the column only they had", #T.ColumnLayout(), columns - 1)
VS.Tick()
eq("  one refresh for it", refreshes, 1)
AltStable.RefreshSheet = realRefresh
WoW.now = realNow
AltStableDB.d.mail_count, AltStableDB.d.mail_expiry = nil, nil
AltStableDB.b[MOON], AltStableDB.d[SALT] = nil, nil
With(nil)

------------------------------------------------------------
-- A sort comes back with its column (Codex, #756)
------------------------------------------------------------
AltStable.SetRepLayout(true)
Open("rep")
local function SortBy(field)
    local _, headers = T.ColumnLayout()
    for _, b in ipairs(headers) do
        if b.field == field then b:GetScript("OnClick")(b, "LeftButton"); return true end
    end
end
check("(sorted by Bob's standing)", SortBy("c_b") and (T.SortState()) == "c_b", tostring((T.SortState())))
local _, dir = T.SortState()
With({ classes = { MAGE = true } })
eq("their column filtered out: the faction order", (T.SortState()), "factionOrder")
With(nil)
local field, asc = T.SortState()
check("  back with the column", field == "c_b" and asc == dir, tostring(field))
AltStable.SetRepLayout(false)

WoW.finish("test_filter", passed, failed)
