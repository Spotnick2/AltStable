------------------------------------------------------------
-- test_realsview.lua - Instances' Daily Reals view (#771)
--
-- The model is test_reals.lua's. Here: "?" is never drawn as "none left", the
-- dungeon selected and the ones opened are separate, a filter keeps what it
-- hides selected, and going between the three views leaves nothing behind.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")

local passed, failed = 0, 0
local keepChanged
local function check(name, ok, detail)
    if ok then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. (detail and ("  -- " .. detail) or "")) end
end
local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
dofile("Theme.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("Skin.lua")
for _, f in ipairs({ "AltStableInstances", "Widgets", "Performance", "Hourly", "RealsData", "Reals", "RealsView" }) do
    dofile("Plugins/Instances/" .. f .. ".lua")
end
WoW.flushTimers()

local plugin
for _, p in ipairs(AltStable.plugins or {}) do if p.id == "instances" then plugin = p end end
local SI = AltStable.RaidsPlugin
local T, R, V = plugin._test, SI.Reals, SI.RealsView

-- Six alts, the issue's example. All unknown but what is said here.
local DAY, RESET = 86400, WoW.dailyReset
WoW.now = RESET + DAY - 7 * 3600 - 42 * 60
local ME = WoW.player.guid
local function row(key) for _, r in ipairs(R.ROWS) do if r.key == key then return r end end end
local function alt(n) return n == 1 and ME or "Player-9999-0000000" .. n end
local EMBER, REND, BEAST, DRAKK = 83955, 83956, 83957, 83958
local names = { "Example Surname", "Mender Madeup", "Shield Madeup", "Archer Madeup", "Rogue Madeup", "Newest Madeup" }
local CLASS = { "PRIEST", "MAGE", "HUNTER", "PALADIN", "SHAMAN", "WARLOCK" }
-- done: { [n] = { flags taken } }; every other flag of the row keys is open.
local function store(n, taken, keys)
    local e = { stamp = 1000, reset = RESET + DAY, got = {}, open = {} }
    for _, key in ipairs(keys) do for _, f in ipairs(row(key).flags) do e.open[f] = true end end
    for _, f in ipairs(taken) do e.open[f] = nil; e.got[f] = true end
    AltStableInstancesDB.reals[alt(n)] = e
end
local function setup(view)
    AltStableDB, AltStableConfig = {}, { raidsView = view }
    AltStableInstancesDB = { reals = {} }
    for n = 1, 6 do
        AltStableDB[alt(n)] = { guid = alt(n), name = names[n], class = CLASS[n], level = 60,
                                ilvl = 70 - n, lastUpdate = 1000 }
    end
    AltStableDB["Player-9999-000000B"] = { guid = "Player-9999-000000B", name = "Bank Madeup", class = "MAGE",
                                           level = 12, lastUpdate = 1000 }
    WoW.questsDone = { [EMBER] = true, [REND] = true, [BEAST] = true }
    store(2, {}, { "ubrs" })
    store(3, { EMBER, REND, BEAST, DRAKK }, { "ubrs" })
    store(4, { EMBER, REND }, { "ubrs" })
    store(5, { EMBER, REND, BEAST, DRAKK }, { "ubrs" })
    R.Read()
    V.state.sel, V.state.expanded, V.state.filter = nil, {}, "all"
end
setup()

AltStable.LAYOUT = AltStable.LAYOUT or {}
AltStable.LAYOUT.TITLE_H       = AltStable.LAYOUT.TITLE_H or 30
AltStable.LAYOUT.SIDEBAR_WIDTH = AltStable.LAYOUT.SIDEBAR_WIDTH or 230
local main = CreateFrame("Frame", "AltStableSheet", UIParent)
main:SetSize(1000, 600)
for _, key in ipairs({ "bodyScroll", "frozenScroll", "headerScroll", "frozenHeader", "hScrollBar", "totalsBar" }) do
    main[key] = CreateFrame("Frame", nil, main)
end
local requested
AltStable.RequestWindowSize = function(w, h) requested = { w = w, h = h } end

------------------------------------------------------------
-- The three-view switch
------------------------------------------------------------
eq("the tab is called Instances", plugin.label, "Instances")
eq("a fresh install opens on the lockouts", SI.View(), "lockouts")
plugin.OnActivate(main)
local switch = T.Switch()
local words = {}
for i, b in ipairs(switch) do words[i] = b.label:GetText() end
eq("three words", table.concat(words, " | "), "Raid Lockouts | Daily Reals | Performance")
local function click(b) b:GetScript("OnClick")(b, "LeftButton") end
click(switch[2])
eq("Daily Reals chosen", SI.View(), "reals")
eq("  and saved", AltStableConfig.raidsView, "reals")
check("  the lockouts hide", not T.LockView():IsShown())
local view = V._test.View()
check("  the view shows", view:IsShown())

local function find(key, bossName, guid)
    for j, r in ipairs(V._test.Pool.rows) do
        if r:IsShown() then
            local cell = V._test.Pool.cells[j][1]
            local d = cell and cell.info
            if d and d.row.key == key and (d.boss and d.boss.name) == bossName then
                if not guid then return r end
                for _, c in ipairs(V._test.Pool.cells[j]) do
                    if c:IsShown() and c.info.col.guid == guid then return c end
                end
            end
        end
    end
end
local function text(key, n, boss) local c = find(key, boss, alt(n)); return c and c.text:GetText() end
local function colour(key, n, boss)
    local r, g, b = find(key, boss, alt(n)).text:GetTextColor()
    return r > 0.9 and "amber" or g > 0.8 and "green" or "grey"
end
local function line(key, boss)
    local out = {}
    for n = 1, 6 do out[n] = text(key, n, boss) end
    return table.concat(out, " ")
end
local function shownRows()
    local n = 0
    for _, r in ipairs(V._test.Pool.rows) do if r:IsShown() then n = n + 1 end end
    return n
end
local function tip(frame)
    WoW.tooltipLines = {}
    frame:GetScript("OnEnter")(frame)
    local s = table.concat(WoW.tooltipLines, " / ")
    frame:GetScript("OnLeave")(frame)
    return s
end
local card = V._test.Card()
local function footer() local _, fs = SI.Footer(); return (fs:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

------------------------------------------------------------
-- The issue's fixture
------------------------------------------------------------
eq("twelve rows", shownRows(), 12)
eq("Upper Blackrock Spire", line("ubrs"), "3/6 6/6 0/6 4/6 0/6 ?")
eq("  a full run is green", colour("ubrs", 2), "green")
eq("  a partial one amber", colour("ubrs", 1), "amber")
eq("  done is grey", colour("ubrs", 3), "grey")
eq("  and so is not known", colour("ubrs", 6), "grey")
eq("a low-level alt has no column", #V.Columns(), 6)
eq("the character playing is selected", V.state.sel.guid, ME)
eq("  in its first dungeon with Reals left", V.state.sel.row, "ubrs")
eq("  nothing opened", next(V.state.expanded), nil)

click(find("ubrs"))
eq("the banner opens the dungeon: its four bosses", shownRows(), 16)
eq("  Emberseer", line("ubrs", "Pyroguard Emberseer"), "0 +1 0 0 0 ?")
eq("  Rend", line("ubrs", "Warchief Rend Blackhand"), "0 +1 0 0 0 ?")
eq("  The Beast", line("ubrs", "The Beast"), "0 +1 0 +1 0 ?")
eq("  Drakkisath", line("ubrs", "General Drakkisath"), "+3 +3 0 +3 0 ?")
eq("the summary names the dungeon", card.name:GetText(), "Upper Blackrock Spire")
eq("  the alt", card.alt:GetText(), "Example Surname")
eq("  what is left", card.count:GetText(), "3 / 6 Reals left")
eq("  the one boss left", card.left:GetText(), "General Drakkisath  \194\183  +3")
eq("  a bar filled by half", card.fill:GetWidth(), 48)
eq("  and its button says so", card.bosses.label:GetText(), "Collapse bosses")

do
    local before = R.Totals(R.Evidence(ME))
    check("the footer counts the alt", footer():find("Example Surname  \194\183  12/12 dungeons  \194\183  88 Reals left", 1, true), footer())
    WoW.instance, WoW.instanceType = { 229, "Blackrock Spire" }, "party"
    WoW.questsDone[DRAKK] = true
    R.frame:GetScript("OnEvent")(R.frame, "CURRENCY_DISPLAY_UPDATE", R.CURRENCY, 5, 3)
    SI.Refresh()
    eq("a Real just looted: not known, before the flag is read", text("ubrs", 1), "?")
    eq("  nor its bosses", text("ubrs", 1, "The Beast"), "0")
    eq("  the summary says so", card.left:GetText(), "What is left isn't known")
    local s = tip(find("ubrs", nil, ME))
    check("  the hover: read again in a moment", s:find("reads it again in a moment", 1, true) and not s:find("Log in", 1, true), s)
    check("  and the footer has a +", footer():find("+/12 dungeons", 1, true) and footer():find("+ Reals left", 1, true), footer())
    WoW.flushTimers(); WoW.flushTimers()
    eq("Drakkisath looted: 0/6", text("ubrs", 1), "0/6")
    check("  drawn by itself", footer():find("11/12 dungeons  \194\183  85 Reals left", 1, true), footer())
    eq("  the total three fewer", before.left - R.Totals(R.Evidence(ME)).left, 3)
    eq("  done for today", card.left:GetText(), "Done for today")
    check("  an empty bar", not card.fill:IsShown())
    eq("  the others unchanged", line("ubrs"), "0/6 6/6 0/6 4/6 0/6 ?")
    WoW.instance, WoW.instanceType = nil, "none"
end

------------------------------------------------------------
-- Selection against expansion
------------------------------------------------------------
click(find("brd", nil, alt(2)))
eq("a total selects its dungeon", V.state.sel.row, "brd")
eq("  and its alt", V.state.sel.guid, alt(2))
check("  the bosses open stay open", V.state.expanded.ubrs and not V.state.expanded.brd)
check("  the cell is outlined", find("brd", nil, alt(2)).edges[1]:IsShown())
check("  no other", not find("ubrs", nil, alt(1)).edges[1]:IsShown())
check("  not even in its row", not find("brd", nil, alt(1)).edges[1]:IsShown())
eq("  nothing known: the summary says so", card.left:GetText(), "No data for today")
eq("  its button opens this one", card.bosses.label:GetText(), "Show bosses")
click(card.bosses)
check("  and does", V.state.expanded.brd and V.state.expanded.ubrs)
local heads = V._test.Pool.heads
click(heads[4])
eq("a name selects the alt", V.state.sel.guid, alt(4))
eq("  and keeps the dungeon", V.state.sel.row, "brd")
check("  underlined, alone", heads[4].line:IsShown() and not heads[2].line:IsShown())
click(find("ubrs", "The Beast", alt(2)))
eq("a boss's cell selects nothing", V.state.sel.guid, alt(4))
click(find("ubrs"))
check("the banner again closes it", not V.state.expanded.ubrs)
eq("  and selects it", V.state.sel.row, "ubrs")
eq("two bosses left are counted", card.left:GetText(), "2 bosses left")
V.state.expanded = {}

------------------------------------------------------------
-- Filters
------------------------------------------------------------
V.SetFilter("ek")
local ek = shownRows()
V.SetFilter("kalimdor")
eq("the two continents make twelve", ek + shownRows(), 12)
eq("  Upper Spire hidden, still the one selected", V.state.sel.row, "ubrs")
eq("  and the summary's", card.name:GetText(), "Upper Blackrock Spire")
V.PickAlt(alt(4))
V.SetFilter("left")
eq("Reals left, by the alt selected", shownRows(), 1)
eq("  its Upper Spire", V.state.sel.row, "ubrs")
-- Another alt's rows are others: the dungeon chosen comes back with the first.
V.PickAlt(ME)
V.PickCell(ME, "scholo")
V.PickAlt(alt(4))
eq("an alt whose rows lack it: the dungeon is kept", V.state.sel.row, "scholo")
eq("  the summary is on it", card.name:GetText(), "Scholomance")
check("  the grid isn't", find("scholo") == nil and find("ubrs") ~= nil)
V.PickAlt(ME)
check("  back to the first: there again", find("scholo", nil, ME).edges[1]:IsShown())
V.PickCell(alt(4), "ubrs")
V.SetFilter("progress")
eq("In progress: begun, not done", shownRows(), 1)
V.PickAlt(alt(2))
eq("  not a full one", shownRows(), 0)
eq("  in words", V._test.Empty(), "Mender Madeup has no dungeon partly done today.")
eq("  the selection kept", V.state.sel.row, "ubrs")
V.PickAlt(alt(3))
V.SetFilter("left")
eq("nothing known to be left", V._test.Empty(), "Shield Madeup has no dungeon known to have Reals left today.")
V.SetFilter("all")
eq("all again", shownRows(), 12)
eq("  no word", V._test.Empty(), nil)
do
    local picked
    local show = AltStable.ShowMenu
    AltStable.ShowMenu = function(list, onPick, _, opts) picked = { list, onPick, opts } end
    click(V._test.Filter())
    AltStable.ShowMenu = show
    eq("the menu has the five", picked and #picked[1], 5)
    eq("  under its button", picked and picked[3].anchor, V._test.Filter())
    picked[2]("kalimdor")
    eq("  a choice is applied", V._test.Filter().label:GetText(), "Kalimdor")
    V.SetFilter("all")
end

------------------------------------------------------------
-- What "?" says
------------------------------------------------------------
check("never read", tip(find("ubrs", nil, alt(6))):find("Never read. Log in on this character once", 1, true))
AltStableDB[alt(2)].lastUpdate = 2000
SI.Refresh()
check("played since", tip(find("ubrs", nil, alt(2))):find("Played since AltStable last read", 1, true))
eq("  drawn as not known", text("ubrs", 2), "?")
AltStableDB[alt(2)].lastUpdate = 1000
SI.Refresh()
check("not in what it read", tip(find("brd", nil, alt(2))):find("Not known when it logged out", 1, true))
do
    local s = tip(find("ubrs", nil, alt(4)))
    check("a known one lists its bosses", s:find("General Drakkisath", 1, true) and s:find("The Beast", 1, true), s)
    check("  no reason to give", not s:find("isn't known", 1, true) and not s:find("Not known", 1, true), s)
    check("  and says how old it is", s:find("As of its last session", 1, true), s)
    check("a row says where it is", tip(find("ubrs")):find("Eastern Kingdoms", 1, true))
    check("a name gives the level", tip(heads[1]):find("Level 60", 1, true))
end
-- The four crystal bosses: an exact total, names that can't be told apart.
V.PickAlt(ME)
V.PickRow("shapers")
WoW.questsDone[100487] = true
R.Read(); SI.Refresh()
eq("one crystal boss done: the total is exact", text("shapers", 1), "9/10")
eq("  which one isn't known", text("shapers", 1, "Cinder"), "?")
check("  said on it", tip(find("shapers", "Cinder", ME)):find("can't tell this wing's crystal bosses apart", 1, true))
eq("  and in the summary", card.left:GetText(), "9 Reals left, on bosses AltStable can't tell apart yet")
for _, b in ipairs(row("shapers").bosses) do if b.flag then WoW.questsDone[b.flag] = true end end
local kept
for _, b in ipairs(row("shapers").bosses) do if b.flag then kept = b.flag end end
WoW.questsDone[kept] = nil
R.Read(); SI.Refresh()
check("  one boss known and a group: not \"the one left\"", card.left:GetText():find("can't tell apart", 1, true), card.left:GetText())
for _, b in ipairs(row("shapers").bosses) do if b.flag then WoW.questsDone[b.flag] = nil end end
WoW.questsDone[100487] = nil
R.Read()
V.state.expanded = {}
SI.Refresh()

------------------------------------------------------------
-- The countdown and the reset
------------------------------------------------------------
eq("a countdown", V.Countdown(7 * 3600 + 42 * 60 + 5), "7h 42m")
eq("  under an hour", V.Countdown(59 * 60), "59m")
eq("  the last minute", V.Countdown(12), "<1m")
eq("  none known", V.Countdown(nil), nil)
check("  on the title line", V._test.Reset():GetText():find("Daily reset in |cff9ad8ff7h 42m", 1, true), V._test.Reset():GetText())
do
    local n = 0
    for _, t in ipairs(WoW.timers) do if t.delay == 60 then n = n + 1 end end
    eq("  one timer, however often it is drawn", n, 1)
end
eq("before the reset, an alt that is done", text("ubrs", 3), "0/6")
-- The model's own timer aside: the view wakes for the reset by itself.
R.OnChanged, keepChanged = nil, R.OnChanged
V.Hide()
WoW.flushTimers()                       -- hidden: its timer ends
WoW.now = RESET + DAY - 20
V.Refresh()
do
    local soon
    for _, t in ipairs(WoW.timers) do if t.delay and t.delay <= 21 then soon = true end end
    check("the last minute: woken at the reset", soon)
end
WoW.now = RESET + DAY + 1
WoW.flushTimers()
R.OnChanged = keepChanged
eq("over the reset, the sheet open: again to do", text("ubrs", 3), "6/6")
eq("  the character playing not known yet", text("ubrs", 1), "?")
WoW.now = RESET + DAY + R.SETTLE + 5
WoW.questsDone = {}
R.Read(); WoW.flushTimers()
eq("  then read", text("ubrs", 1), "6/6")

------------------------------------------------------------
-- The room it gets, many alts
------------------------------------------------------------
for i = 1, 40 do
    local g = ("Player-8888-%08d"):format(i)
    AltStableDB[g] = { guid = g, name = "Filler Number" .. i, class = "MAGE", level = 60, ilvl = 10, lastUpdate = 1 }
end
local across, down         -- the stub's scroll frames don't keep theirs
V._test.HeaderScroll().SetHorizontalScroll = function(_, v) across = v end
V._test.Body().SetVerticalScroll = function(_, v) down = v end
local function slide(bar, v) bar:SetValue(v); bar:GetScript("OnValueChanged")(bar, v) end
SI.Refresh()
eq("forty columns at most", #V.Columns(), 40)
check("  a sideways bar", V._test.HBar():IsShown())
slide(V._test.HBar(), 116)
eq("  moves the names", across, 116)
across = nil
SI.Refresh()
eq("  names and all", across, 116)
eq("  and is kept by a redraw", V._test.HBar():GetValue(), 116)
local panel = T.Panel()
panel._GetWidth, panel._GetHeight = 420, 300
SI.Refresh()
check("a small panel scrolls up and down", V._test.VBar():IsShown())
check("  its body in what there is", V._test.Body():GetHeight() <= 300 and V._test.Body():GetWidth() <= 420)
check("  the summary too", card:GetWidth() <= 420 - 24)
-- Its contents, not only its frame (Codex on #774).
for _, w in ipairs({ 900, 560, 420, 330, 270 }) do
    panel._GetWidth = w
    SI.Refresh()
    local cw = card:GetWidth()
    local _, _, _, x = card.alt:GetPoint(1)
    local limit = card.bosses:IsShown() and cw - 8 - card.bosses:GetWidth() or cw
    check("summary at " .. w .. ": the dungeon's name stays left of the alt", 10 + card.name:GetWidth() <= x)
    check("  the alt's clear of the button and the edge", x + card.alt:GetWidth() <= limit, x + card.alt:GetWidth() .. " > " .. limit)
    check("  the last line inside", x + card.left:GetWidth() <= cw)
    local _, _, _, bx = card.track:GetPoint(1)
    check("  the bar inside", not card.track:IsShown() or x + 14 + bx + card.track:GetWidth() <= cw)
    check("  the count before the bar", x + 19 + card.count:GetWidth() <= (card.track:IsShown() and x + 14 + bx or cw))
    check("  no bar left behind", card.track:IsShown() or not card.fill:IsShown())
end
check("the narrowest has no button", not card.bosses:IsShown())
panel._GetWidth = 420
SI.Refresh()
check("  at 420 it has one, and a bar", card.bosses:IsShown() and card.track:IsShown())
panel._GetWidth = 12 + 190 + 3 * 58 + 12 + 6          -- three columns, less the bar's room
SI.Refresh()
eq("  the bar takes a column's room, not the edge's", V._test.HeaderScroll():GetWidth(), 2 * 58)
panel._GetWidth = 420
SI.Refresh()
slide(V._test.VBar(), 60)
SI.Refresh()
eq("  and keeps its place", down, 60)
panel._GetWidth, panel._GetHeight = nil, nil
check("the window was asked for", requested and requested.w > 560 and requested.h > 300)

------------------------------------------------------------
-- Nobody, and going away
------------------------------------------------------------
AltStableDB = { ["Player-9999-000000B"] = AltStableDB["Player-9999-000000B"] or
                { guid = "Player-9999-000000B", name = "Bank Madeup", class = "MAGE", level = 12 } }
check("no alt of the level: it still draws", pcall(SI.Refresh))
eq("  and says why", V._test.Empty(), "No character at level 50 or above yet.")
-- A low alt that took a Real today has its column.
AltStableInstancesDB.reals["Player-9999-000000B"] = { stamp = 1, reset = WoW.now + 3600, got = { [EMBER] = true }, open = {} }
SI.Refresh()
eq("a low alt that took a Real today shows", #V.Columns(), 1)
-- Too low for the rest (Codex on #774).
local BANK = "Player-9999-000000B"
AltStableDB[BANK].level, AltStableDB[BANK].lastUpdate = 46, 1
local bank = AltStableInstancesDB.reals[BANK]
for _, r in ipairs(R.ROWS) do for _, f in ipairs(r.flags) do if f ~= EMBER then bank.open[f] = true end end end
SI.Refresh()
local DASH = "\226\128\148"
local function low(key, boss) return find(key, boss, BANK).text:GetText() end
eq("level 46: the Spire it took a Real in", low("ubrs"), "5/6")
eq("  Sunken Temple, from 45", low("sunken-temple"), "6/6")
eq("  Scholomance, from 48: a dash", low("scholo"), DASH)
eq("  Blackmaw Hold, whose entry level isn't known: ?", low("blackmaw"), "?")
V.PickRow("scholo")
eq("  its bosses too", low("scholo", row("scholo").bosses[1].name), DASH)
eq("  the summary says why", card.left:GetText(), "Needs level 48 to enter")
check("  and the hover", tip(find("scholo", nil, BANK)):find("Too low to enter: level 48 needed, last seen at 46.", 1, true))
check("  not known, in words", tip(find("blackmaw", nil, BANK)):find("the level needed to enter isn't known", 1, true))
check("  the row's hover gives the level", tip(find("scholo")):find("Level 48 to enter", 1, true))
check("  the totals leave it out", footer():find("2+/4 dungeons  \194\183  11+ Reals left", 1, true), footer())
V.SetFilter("left")
eq("  and so does the filter", shownRows(), 2)
V.SetFilter("all")
AltStableDB[BANK].level = 48
SI.Refresh()
eq("level 48: in", low("scholo"), "13/13")
-- Opened by one that isn't the first column, its first dungeon done.
setup("reals")
AltStableDB[ME].ilvl = 1
WoW.questsDone[DRAKK] = true
R.Read(); SI.Refresh()
eq("opening: the character playing, wherever it is", V.state.sel.guid, ME)
eq("  on its first dungeon with Reals left", V.state.sel.row, "lbrs")
V.PickAlt(alt(6))
check("  a footer with nothing known", footer():find("Newest Madeup  \194\183  no data for today", 1, true), footer())
setup("reals"); SI.Refresh()

check("a theme switch repaints", pcall(SI.ApplyTheme))
click(switch[3])
check("Performance: this one hides", SI.View() == "performance" and not view:IsShown())
check("  the footer is Performance's", not footer():find("Reals left", 1, true), footer())
click(switch[2])
check("back to the Reals", view:IsShown() and not SI.Perf._test.View():IsShown())
click(switch[1])
eq("back to the lockouts", SI.View(), "lockouts")
eq("  nothing saved for the default", AltStableConfig.raidsView, nil)
check("  the view hides", not view:IsShown() and T.LockView():IsShown())
WoW.flushTimers(); WoW.flushTimers()
do
    local n = 0
    for _, t in ipairs(WoW.timers) do if t.delay == 60 then n = n + 1 end end
    eq("  its timer is over", n, 0)
end
click(switch[2])
plugin.OnDeactivate(main)
check("another tab: the view hides", not view:IsShown())
-- Without its file, a saved "reals" is the lockouts, as in an older version.
local keep = SI.RealsView
SI.RealsView = nil
eq("no view file: the lockouts", SI.View(), "lockouts")
SI.RealsView = keep

do
    local toc = assert(io.open("Plugins/Instances/AltStableInstances.toc", "rb")):read("*a")
    local function at(s) return toc:find("\n" .. s, 1, true) or 0 end
    check("the TOC loads the widgets before the views, the model before its view",
        at("Widgets.lua") > 0 and at("Widgets.lua") < at("Performance.lua") and at("RealsView.lua") > at("Reals.lua"))
end

WoW.finish("test_realsview", passed, failed)
