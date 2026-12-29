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
for _, f in ipairs({ "AltStableInstances", "Widgets", "Performance", "Hourly", "RealsData", "RealsMaps", "Reals", "EntranceMap", "RealsView" }) do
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
-- Opening and closing take a moment: at their end, unless a test says so.
local function frame(sec) local f = view:GetScript("OnUpdate"); if f then f(view, sec) end end
local Toggle = V.Toggle
V.Toggle = function(key) Toggle(key); frame(1) end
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
eq("  a bar filled by half", card.fill:GetWidth(), card.track:GetWidth() / 2)
eq("  and its button says so", card.bosses.label:GetText(), "Collapse bosses")

do
    local before = R.Totals(R.Evidence(ME))
    check("the footer counts the alt", footer():find("Example Surname  \194\183  88 Reals left across 12 dungeons", 1, true), footer())
    WoW.instance, WoW.instanceType = { 229, "Blackrock Spire" }, "party"
    WoW.questsDone[DRAKK] = true
    R.frame:GetScript("OnEvent")(R.frame, "CURRENCY_DISPLAY_UPDATE", R.CURRENCY, 5, 3)
    SI.Refresh()
    eq("a Real just looted: not known, before the flag is read", text("ubrs", 1), "?")
    eq("  nor its bosses", text("ubrs", 1, "The Beast"), "0")
    eq("  the summary says so", card.left:GetText(), "Remaining bosses unknown")
    local s = tip(find("ubrs", nil, ME))
    check("  the hover: read again in a moment", s:find("This updates in a moment", 1, true) and not s:find("Log in", 1, true), s)
    check("  and the footer has a +", footer():find("75+ Reals left across 10+ dungeons", 1, true), footer())
    WoW.flushTimers(); WoW.flushTimers()
    eq("Drakkisath looted: 0/6", text("ubrs", 1), "0/6")
    check("  drawn by itself", footer():find("\194\183  85 Reals left across 11 dungeons", 1, true), footer())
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
eq("two bosses left are counted", card.left:GetText(), "2 bosses remaining")
V.state.expanded = {}

------------------------------------------------------------
-- Filters
------------------------------------------------------------
V.SetFilter("ek")
local ek = shownRows()
V.SetFilter("kalimdor")
eq("the two continents make twelve", ek + shownRows(), 12)
eq("  Upper Spire hidden, still the one selected", V.state.sel.row, "ubrs")
eq("  the summary is about the first one listed", card.name:GetText(), "Dire Maul (East)")
V.PickAlt(alt(4))
V.SetFilter("left")
eq("Reals left, by the alt selected", shownRows(), 1)
eq("  its Upper Spire", V.state.sel.row, "ubrs")
-- Another alt's rows are others: the dungeon chosen comes back with the first.
V.PickAlt(ME)
V.PickCell(ME, "scholo")
V.PickAlt(alt(4))
eq("an alt whose rows lack it: the dungeon is kept", V.state.sel.row, "scholo")
eq("  the summary on one that is listed", card.name:GetText(), "Upper Blackrock Spire")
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
check("never read", tip(find("ubrs", nil, alt(6))):find("No data yet. Log in with this character to update its Daily Reals.", 1, true))
AltStableDB[alt(2)].lastUpdate = 2000
SI.Refresh()
check("played since", tip(find("ubrs", nil, alt(2))):find("This character has played since its last update", 1, true))
eq("  drawn as not known", text("ubrs", 2), "?")
AltStableDB[alt(2)].lastUpdate = 1000
SI.Refresh()
check("not in what it read", tip(find("brd", nil, alt(2))):find("This wasn't known when the character logged out", 1, true))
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
    check("  the bar under the count, clear of the button", x + card.track:GetWidth() <= limit)
    check("  the count too", x + 19 + card.count:GetWidth() <= limit)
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
check("  the totals leave it out", footer():find("11+ Reals left across 2+ dungeons", 1, true), footer())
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

------------------------------------------------------------
-- The layout: rosters, sizes, bosses open, the preview (GPT's review)
------------------------------------------------------------
local PAD, STATS = SI.LAYOUT.PAD_X, SI.LAYOUT.STATS_H
local preview, hideBtn, legend = V._test.Preview(), V._test.HideButton(), V._test.Legend()
local function roster(n)
    setup("reals")
    local ids = { alt(1), alt(2), alt(3), alt(4), alt(5), alt(6) }
    for i = n + 1, 6 do AltStableDB[ids[i]] = nil end
    for i = 7, n do
        local g = ("Player-7777-%08d"):format(i)
        AltStableDB[g] = { guid = g, name = "Averyveryverylong Surname" .. i, class = "MAGE", level = 60, ilvl = 5, lastUpdate = 1 }
    end
end
local function px(f, i) local _, _, _, x, y = f:GetPoint(1); return i == "y" and -y or x end
local function layout(w, h)
    panel._GetWidth, panel._GetHeight = w, h
    SI.Refresh()
    local body, heads, bad = V._test.Body(), V._test.HeaderScroll(), nil
    local function must(ok, what) if not ok and not bad then bad = what end end
    local cols = V.Columns()
    local rowW, cw = V._test.Pool.rows[1]:GetWidth(), V._test.Pool.heads[1]:GetWidth()
    must(px(heads) == PAD + rowW, "names start where the dungeons' column ends")
    for j, r in ipairs(V._test.Pool.rows) do
        if r:IsShown() then
            must(r:GetWidth() == rowW, "one width of dungeon cell")
            for i = 1, #cols do
                local c, hd = V._test.Pool.cells[j][i], V._test.Pool.heads[i]
                must(px(c) == px(hd) and c:GetWidth() == cw and hd:GetWidth() == cw, "a cell under its name")
            end
        end
    end
    for i = 1, #cols do must(px(V._test.Pool.vlines[i]) == (i - 1) * cw, "a line between two alts") end
    must(rowW + heads:GetWidth() <= body:GetWidth(), "the grid inside the body")
    local bars = V._test.VBar():IsShown() and SI.Widgets.VBAR_W or 0
    must(PAD + body:GetWidth() + bars <= w - 12, "the body inside the panel")
    local bottom = px(body, "y") + body:GetHeight() + (V._test.HBar():IsShown() and SI.LAYOUT.HBAR_H + 3 or 0)
    local lines = legend:GetText():find("\n", 1, true) and 37 or 24
    must(bottom <= h - STATS - lines, "the rows above the legend")
    if preview:IsShown() then
        must(px(preview) + preview:GetWidth() < px(card), "the preview beside the summary")
        must(px(card, "y") + preview:GetHeight() < px(hideBtn, "y"), "the toolbar under them")
        must(card:GetHeight() == preview:GetHeight(), "both as tall")
    end
    must(px(card) + card:GetWidth() <= w - 12, "the summary inside the panel")
    must(not hideBtn:IsShown() or px(hideBtn) >= PAD + 170, "the preview's button clear of the filter")
    return bad, rowW, cw
end
for _, n in ipairs({ 1, 2, 4, 6, 9, 15 }) do
    for _, size in ipairs({ { 300, 420 }, { 440, 520 }, { 585, 640 }, { 585, 830 }, { 1100, 830 }, { 1900, 1000 } }) do
        for _, open in ipairs({ {}, { "scholo" }, { "ubrs", "scholo", "brd" } }) do
            for _, hidden in ipairs({ false, true }) do
                roster(n)
                for _, key in ipairs(open) do V.state.expanded[key] = true end
                AltStableConfig.realsPreviewHidden = hidden or nil
                local bad = layout(size[1], size[2])
                check(("%d alts, %dx%d, %d open, preview %s"):format(n, size[1], size[2], #open, hidden and "hidden" or "shown"),
                    bad == nil, bad)
            end
        end
    end
end

roster(2)
AltStableDB[ME].name = "Averyverylong Surname"
local _, rowW, cw = layout(585, 830)
eq("two alts: the dungeons' column grows to its limit", rowW, 300)
eq("  the alts' share the rest, to theirs", cw, 110)
eq("  the names get more letters", V._test.Pool.heads[1].text:GetText(), "Averyverylong")
roster(1); _, rowW, cw = layout(1900, 1000)
eq("one alt in a wide panel: no wider", cw, 110)
roster(15); _, rowW, cw = layout(585, 830)
eq("fifteen alts: compact", cw, 58)
check("  sideways", V._test.HBar():IsShown())

roster(6); layout(1100, 830)
eq("the legend, in words", (legend:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")),
   "6/6 Available     3/6 Partial     0/6 Done     ? Unknown")
check("  not in what scrolls", legend:GetParent() == view)
layout(250, 420)
check("  on two lines in a narrow panel", legend:GetText():find("\n", 1, true))

-- An alt nothing is known of says how to fix it, on its name.
roster(6); layout(1100, 830)
local heads6 = V._test.Pool.heads
check("a column of ?: why, on its name", tip(heads6[6]):find("No data yet. Log in with this character to update its Daily Reals.", 1, true))
check("  a known one has no such line", not tip(heads6[2]):find("Log in", 1, true))

-- The bosses' guide and the drawn + and -.
V.state.expanded.ubrs = true; SI.Refresh()
local rows = V._test.Pool.rows
check("an open dungeon: a minus", rows[1].mark:IsShown() and rows[1].mark.h:IsShown() and not rows[1].mark.v:IsShown())
check("  its bosses on a guide", rows[2].guide:IsShown() and rows[2].tick:IsShown() and not rows[2].mark:IsShown())
check("  which ends at the last one", rows[5].guide:GetHeight() < rows[4].guide:GetHeight())
check("  a closed one: a plus, no guide", rows[6].mark.v:IsShown() and not rows[6].guide:IsShown())

-- They unroll and fold (the owner).
V.state.expanded = {}; SI.Refresh()
local function top(j) return px(rows[j], "y") end
local function sums()        -- every row right under the one before
    for j = 2, shownRows() do
        if math.abs(top(j) - top(j - 1) - rows[j - 1]:GetHeight() - 1) > 1.01 then return false end
        if top(j) ~= px(V._test.Pool.cells[j][1], "y") then return false end
    end
    return true
end
Toggle("ubrs")
check("opening: the bosses there, folded, unseen", shownRows() == 16 and top(6) == 30 and rows[2]:GetAlpha() == 0)
frame(0.09)
check("  halfway: half their height", top(6) == 30 + 44 and sums())
frame(0.05)
check("  fading in, the cells too", rows[2]:GetAlpha() > 0 and rows[2]:GetAlpha() < 1
      and V._test.Pool.cells[2][1]:GetAlpha() == rows[2]:GetAlpha())
local mid = top(6)
SI.Refresh()
eq("  a redraw meanwhile doesn't restart it", top(6), mid)
Toggle("ubrs")
check("  closed meanwhile: it turns back from there", top(6) == mid and rows[1].mark.v:IsShown())
frame(0.02)
check("  folding", top(6) < mid and shownRows() == 16)
frame(1)
check("  folded: the rows go, nothing runs", shownRows() == 12 and top(2) == 30 and not view:GetScript("OnUpdate"))
eq("    a row used again is whole", rows[2]:GetAlpha(), 1)
Toggle("ubrs"); frame(0.05); Toggle("scholo"); frame(1)
check("  another opened meanwhile: both end open", shownRows() == 12 + 4 + #row("scholo").bosses and top(6) == 30 + 88 and sums())
check("    and nothing runs", not view:GetScript("OnUpdate"))
Toggle("ubrs"); frame(0.05); view:Hide(); view:Show(); WoW.flushTimers()
check("  the tab closed halfway: finished", shownRows() == 12 + #row("scholo").bosses and not view:GetScript("OnUpdate"))
V.state.expanded = { ubrs = true }; SI.Refresh()

------------------------------------------------------------
-- The preview: art, map, hidden
------------------------------------------------------------
check("the dungeon's art", preview.art:IsShown() and preview.art:GetTexture():find("Dungeons\\scene-dungeon-ubrs.tga", 1, true))
check("  and a strip of it in its cell", rows[1].art:IsShown() and rows[1].shade:IsShown()
      and rows[1].art:GetTexture() == preview.art:GetTexture())
check("  none in a boss's", not rows[2].art:IsShown() and not rows[2].shade:IsShown())
check("  the picked one marked over it", rows[1].pick:IsShown() and not rows[6].pick:IsShown())
eq("  the zone's name", preview.zone:GetText(), "Searing Gorge")
for _, r in ipairs(R.ROWS) do
    local f = io.open("Media/Dungeons/scene-dungeon-" .. r.key .. ".tga", "rb")
    local head = f and f:read(18)
    if f then f:close() end
    check("art on disk: " .. r.key, head and head:byte(3) == 2 and head:byte(17) == 32
          and head:byte(13) + 256 * head:byte(14) == 1024 and head:byte(15) + 256 * head:byte(16) == 512)
end
V.PickRow("scholo")
check("another dungeon, its art", preview.art:GetTexture():find("scene-dungeon-scholo.tga", 1, true))

local savedMap = rawget(_G, "C_Map")
rawset(_G, "C_Map", {}); SI.EntranceMap.Forget(); SI.Refresh()
check("no map from the client: no button, the art stays", not preview.toggle:IsShown() and preview.art:IsShown())
local answer, placed
rawset(_G, "C_Map", {
    GetMapArtLayers = function() return answer and { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 } } end,
    GetMapArtLayerTextures = function(m) local t = {}; for i = 1, 12 do t[i] = m * 100 + i end; return t end,
    GetMapInfo = function(m) return { mapID = m, mapType = m < 1000 and 2 or 3, parentMapID = m < 1000 and 947 or 500 } end,
    GetMapRectOnMap = function(m) if placed then return 0.40, 0.50, 0.70, 0.80 end end,
})
SI.Refresh()
check("  nor from one that answers nothing", not preview.toggle:IsShown())
answer = true; SI.Refresh()
check("  it answers later: the button comes", preview.toggle:IsShown())
eq("  and says what it does", preview.toggle.label:GetText(), "Entrance map")
click(preview.toggle)
check("the map in its place", preview.map:IsShown() and not preview.art:IsShown())
eq("  and back", preview.toggle.label:GetText(), "Dungeon art")
for _, r in ipairs(R.ROWS) do
    V.state.sel.row = r.key; SI.Refresh()
    local x, y, w, h = px(preview.map.halo), px(preview.map.halo, "y"), preview:GetWidth(), preview:GetHeight()
    check("the entrance in sight: " .. r.key, x > 0 and x < w and y > 0 and y < h, x .. "," .. y)
    local left, right, top, bottom = math.huge, 0, math.huge, 0
    for _, t in ipairs(preview.map.tiles) do
        if t:IsShown() then
            left, right = math.min(left, px(t)), math.max(right, px(t) + t:GetWidth())
            top, bottom = math.min(top, px(t, "y")), math.max(bottom, px(t, "y") + t:GetHeight())
        end
    end
    check("  the map covers the panel", left <= 0 and right >= w and top <= 0 and bottom >= h)
end
V.state.sel.row = "ubrs"; SI.Refresh()
local tile = preview.map.tiles[1]
eq("  the pin on the entrance, by the tiles", math.floor((px(preview.map.halo) - px(tile)) / (tile:GetWidth() / 256) + 0.5)
   % 256, math.floor(0.348 * 1002 + 0.5) % 256)
-- The flight (the owner: "zoom animation on load and click like Loremaster").
local E, map = SI.EntranceMap, preview.map
eq("the entrance's coordinates by the zone", (preview.zone:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")), "Searing Gorge  34.8, 85.3")
do  -- The explored art lies on the tiles, at their scale.
    local t1, k = map.tiles[1], nil
    local at = {}
    for _, t in ipairs(map.over) do if t:IsShown() then at[t.file] = t end end
    for _, o in ipairs(SI.RealsMaps[1427]) do k = k or at[o[5]] and o end
    for _, part in ipairs({ "ring", "gap", "pin" }) do
        local _, to = map[part]:GetPoint(1)
        check("the marker's " .. part .. " is on it", to == map.halo and map[part]:GetWidth() < map.halo:GetWidth())
    end
    check("explored art over the parchment", k ~= nil)
    local t, scale = at[k[5]], t1:GetWidth() / 256
    local col, line = (t1.file - 142700 - 1) % 4, math.floor((t1.file - 142700 - 1) / 4)
    check("  in its place", math.abs((px(t) - px(t1)) / scale - (k[3] - col * 256)) < 0.5
          and math.abs((px(t, "y") - px(t1, "y")) / scale - (k[4] - line * 256)) < 0.5)
    -- Every piece shown, the cut ones at the end of a row or a column too.
    local seen, wrong, cut = 0, nil, 0
    for _, o in ipairs(SI.RealsMaps[1427]) do
        local cols = math.ceil(o[1] / 256)
        for i = 5, #o do
            local p = at[o[i]]
            if p then
                local oc, ol = (i - 5) % cols, math.floor((i - 5) / cols)
                local uw, uh = math.min(256, o[1] - oc * 256), math.min(256, o[2] - ol * 256)
                seen = seen + 1
                if uw < 256 or uh < 256 then cut = cut + 1 end
                if math.abs((px(p) - px(t1)) / scale - (o[3] + oc * 256 - col * 256)) > 0.5
                   or math.abs((px(p, "y") - px(t1, "y")) / scale - (o[4] + ol * 256 - line * 256)) > 0.5
                   or math.abs(p:GetWidth() / scale - uw) > 0.01 or math.abs(p:GetHeight() / scale - uh) > 0.01 then
                    wrong = o[i]
                end
            end
        end
    end
    check("  every piece of it, in place and at its size", seen > 6 and cut > 0 and not wrong, wrong or seen)
end
placed = true; E.Forget()
local function step(sec) local f = map:GetScript("OnUpdate"); if f then f(map, sec) end end
local function covers(pool)
    local l, r, t, b = math.huge, 0, math.huge, 0
    for _, x in ipairs(pool) do
        if x:IsShown() then
            l, r = math.min(l, px(x)), math.max(r, px(x) + x:GetWidth())
            t, b = math.min(t, px(x, "y")), math.max(b, px(x, "y") + x:GetHeight())
        end
    end
    return l <= 0.01 and r >= map.w - 0.01 and t <= 0.01 and b >= map.h - 0.01
end
click(preview.toggle); WoW.sounds = {}; click(preview.toggle)
check("the map opens on the whole continent", map.cam.t == 0 and map.cam.zoom.map == 500 and map.zone:GetAlpha() == 0)
eq("  with the map's sound", #WoW.sounds, 1)
check("  the continent over the whole panel", covers(map.back))
local fromX = px(map.halo)
local whole, ends = true, nil
for _ = 1, 40 do
    step(0.0137)
    if map.cam.t < 1 then
        whole = whole and covers(map.back)
        ends = { px(map.halo), px(map.halo, "y") }
    end
end
step(0.01)
check("  no gap on the way", whole)
check("  then the zone, at rest", map.cam.t == 1 and map.zone:GetAlpha() == 1 and covers(map.tiles)
      and map:GetScript("OnUpdate") == nil)
check("  the continent put away", not map.back[1]:IsShown())
check("  no jump at the end", ends and math.abs(ends[1] - px(map.halo)) < 3 and math.abs(ends[2] - px(map.halo, "y")) < 3
      and px(map.halo) ~= fromX)
WoW.sounds = {}
SI.Refresh(); V.PickAlt(alt(2)); V.PickRow("ubrs"); V.PickRow("lbrs")
check("a redraw, an alt, its bosses, another wing: it stays", map.cam.t == 1 and not map:GetScript("OnUpdate") and #WoW.sounds == 0)
V.PickRow("scholo")
check("a dungeon elsewhere: out first", map.cam.next and map.cam.place.map == 1427 and #WoW.sounds == 1)
step(0.2)
check("  drawn from the old zone", map.cam.t < 1 and map.cam.t > 0 and map.cam.place.map == 1427)
V.PickRow("ubrs")
check("  back before it left: it turns round", map.cam.next == nil and map.cam.t < 1 and map.cam.place.map == 1427)
V.PickRow("scholo"); step(0.5)
check("  then in on the new one", map.cam.place.map == 1422 and map.cam.t == 0 and map.cam.next == nil)
step(1)
eq("  and there", map.cam.t, 1)
click(preview.toggle)
check("the art again: nothing runs", map.cam == nil and map:GetScript("OnUpdate") == nil)
click(preview.toggle); step(1)
view:Hide(); view:Show()
check("the tab opened again: it flies in", map.cam and map.cam.t == 0 and map:GetScript("OnUpdate") ~= nil)
step(1)
V.PickRow("dme"); step(1); step(1)
local doorX = px(map.halo)
V.PickRow("dmw")
check("another door of the zone: the camera stays down", map.cam.t == 1 and map.cam.next == nil and map:GetScript("OnUpdate") ~= nil)
step(0.1); step(1)
check("  and slides to it", map.cam.from == nil and not map:GetScript("OnUpdate")
      and math.abs(px(map.halo) - map.w / 2) < 1 and math.abs(doorX - map.w / 2) < 1)
V.PickRow("scholo"); step(1); step(1)
placed = nil; E.Forget(); V.PickRow("dme"); step(1); step(1)
check("a zone with no place on a continent: shown at once", map.cam.place.map == 1444 and map.cam.t == 1 and covers(map.tiles)
      and not map.back[1]:IsShown())
V.state.sel.row = "ubrs"; V.state.expanded = {}; map.cam = nil; SI.Refresh()

-- An entrance by the map's edge: the map stops there, the pin goes on.
local ubrs = row("ubrs")
local ux = ubrs.x
ubrs.x = 5; SI.Refresh(); map:GetScript("OnUpdate")(map, 1)
check("  near the edge: no gap", px(preview.map.tiles[1]) == 0 and px(preview.map.halo) < preview:GetWidth() / 4)
ubrs.x = ux
answer = nil; SI.EntranceMap.Forget(); SI.Refresh()
check("the map lost while it shows: the art", preview.art:IsShown() and not preview.map:IsShown())
answer = true; SI.Refresh()
click(preview.toggle)
check("back to the art", preview.art:IsShown() and not preview.map:IsShown())
rawset(_G, "C_Map", savedMap); SI.EntranceMap.Forget()

local load = SI.LoadTexture
SI.LoadTexture = function(t) t:SetTexture(nil); t._appliedPath = nil; return false end
SI.Refresh()
check("no art: a plain band, no overlay", preview:IsShown() and not preview.art:IsShown() and not rows[1].art:IsShown()
      and not rows[1].shade:IsShown())
SI.LoadTexture = load
V.state.expanded = {}

SI.Refresh()
eq("the button to hide it", hideBtn.label:GetText(), "Hide preview")
local before, tall = px(V._test.Body(), "y"), requested.h
click(hideBtn)
check("hidden: the rows move up", not preview:IsShown() and px(V._test.Body(), "y") == before - 70)
eq("  the window stays as it was", requested.h, tall)
eq("  the summary at the left again", px(card), PAD)
check("  saved", AltStableConfig.realsPreviewHidden == true)
eq("  the button brings it back", hideBtn.label:GetText(), "Show preview")
click(hideBtn)
check("shown again, nothing kept in the settings", preview:IsShown() and AltStableConfig.realsPreviewHidden == nil)
layout(585, 380)
check("a low panel: the rows win", not preview:IsShown() and not hideBtn:IsShown() and AltStableConfig.realsPreviewHidden == nil)
panel._GetWidth, panel._GetHeight = nil, nil
setup("reals"); SI.Refresh()

-- One height: bosses, filters and the preview never move the window.
roster(6); panel._GetWidth, panel._GetHeight = nil, nil; SI.Refresh()
tall = requested.h
V.PickRow("scholo"); V.PickRow("brd"); eq("bosses opened: the window keeps its height", requested.h, tall)
V.SetFilter("kalimdor"); eq("  a filter too", requested.h, tall)
click(card.bosses)
check("the summary's button is about the dungeon it names", V.state.expanded.dme and V.state.expanded.brd)
V.SetFilter("all")
eq("  and leaves the one chosen before the filter (Codex on #777)", card.name:GetText(), "Blackrock Depths")
V.state.expanded = {}; SI.Refresh()
check("  tall enough for every dungeon closed", tall > 12 * 30 + 136)

-- The scroll follows an opening dungeon.
roster(6); layout(585, 640)
local viewH = V._test.Body():GetHeight()
Toggle("shapers"); frame(0.09)
check("opening the last one: it scrolls as they unroll", down > 0)
frame(1)
local r1 = find("shapers")
local lastOne = #R.ROWS + #row("shapers").bosses
check("  to its last boss", math.abs(px(rows[lastOne], "y") + 22 - down - viewH) < 1.5, down)
Toggle("shapers"); frame(0.12)
local bottomOf = px(r1, "y") + 30
for j = #R.ROWS + 1, lastOne do bottomOf = math.max(bottomOf, px(rows[j], "y") + rows[j]:GetHeight() + 1) end
check("  folding: no blank under the rows", down <= math.max(0, bottomOf - viewH) + 1.5, down .. " " .. bottomOf)
frame(1); eq("  and back", down, math.max(0, 12 * 30 - viewH))
V._test.VBar():SetValue(0)
layout(585, 480); viewH = V._test.Body():GetHeight(); V._test.VBar():SetValue(0); SI.Refresh()
Toggle("scholo"); frame(1)
check("  more bosses than fit: its banner stays in view", down <= px(find("scholo"), "y") and down > 0, down)
local thumb = V._test.VBar().thumb
eq("  the thumb is as long as what shows", thumb:GetHeight(),
   math.max(24, math.floor(viewH * viewH / (12 * 30 + 22 * #row("scholo").bosses))))
V.state.expanded = {}; V._test.VBar():SetValue(0)

-- The banner of the bosses in view stays at the top (GPT's third review).
roster(9); V.state.expanded = { lbrs = true, scholo = true }; layout(585, 480)
local backs, vb = V._test.Stick(), V._test.VBar()
local stick = backs[2]                       -- the columns' own
local cells9 = V._test.Pool.cells
local nL, nS = #row("lbrs").bosses, #row("scholo").bosses
local lb, sc = 2, 2 + nL + 2                 -- ubrs, lbrs + bosses, brd, scholo
local lbTop = 30
local lbEnd = lbTop + 30 + nL * 22
local function pinned(j, y)
    return stick:IsShown() and px(rows[j], "y") == y and px(cells9[j][1], "y") == y and px(cells9[j][9], "y") == y
        and px(stick, "y") == y and stick:GetHeight() == 30 and rows[j]:GetFrameLevel() > stick:GetFrameLevel()
        and cells9[j][9]:GetFrameLevel() > stick:GetFrameLevel() and cells9[j][9].line:IsShown()
        and stick:GetFrameLevel() > cells9[j + 1][1]:GetFrameLevel() and stick:GetFrameLevel() > rows[j + 1]:GetFrameLevel()
end
local function loose(j, y)
    return px(rows[j], "y") == y and px(cells9[j][9], "y") == y and rows[j]:GetFrameLevel() < stick:GetFrameLevel()
        and not cells9[j][9].line:IsShown()
end
slide(vb, 0); check("at the top: nothing held", not stick:IsShown() and loose(lb, lbTop))
slide(vb, lbTop); check("  its banner exactly there: still itself", not stick:IsShown() and loose(lb, lbTop))
slide(vb, lbTop + 1); check("  a pixel past: held", pinned(lb, lbTop + 1))
slide(vb, lbTop + 90); check("  among its bosses", pinned(lb, lbTop + 90))
-- A frame outside the columns' scroll is drawn over all of them in game, or
-- under: their backing has to be one of them, and no other may reach them.
check("    the totals' backing is among the totals", stick:GetParent() == cells9[lb][1]:GetParent()
      and px(stick) == 0 and stick:GetWidth() == 9 * cells9[lb][1]:GetWidth())
check("    the name's stops where they start", backs[1]:GetParent() == rows[lb]:GetParent() and px(backs[1]) == 0
      and backs[1]:GetWidth() == rows[lb]:GetWidth() and backs[1]:IsShown() and px(backs[1], "y") == px(rows[lb], "y"))
check("    the last goes on after them, to the end", px(backs[3]) == rows[lb]:GetWidth() + V._test.HeaderScroll():GetWidth()
      and math.abs(px(backs[3]) + backs[3]:GetWidth() - V._test.Body():GetWidth()) < 0.2)
check("    opaque", backs[1].bg._colorTexture[4] == 1 and stick.bg._colorTexture[4] == 1 and backs[3].bg._colorTexture[4] == 1)
eq("    its own totals", cells9[lb][2].info.row.key, "lbrs")
-- Text is cut a pixel late in game: no words of a boss that passes the edge.
local function words(why)
    local at, bad, gone = vb:GetValue(), nil, 0
    for j = lb + 1, lb + nL do
        local y = px(rows[j], "y")
        local want = y < at and 0 or 1
        if want == 0 then
            gone = gone + 1
            if y + 22 > px(rows[lb], "y") + 30 and y + 22 > at then bad = "in sight: " .. j end
        end
        if rows[j]:GetAlpha() ~= want or cells9[j][1]:GetAlpha() ~= want or cells9[j][9]:GetAlpha() ~= want then bad = j end
    end
    check(why, not bad and rows[lb]:GetAlpha() == 1 and cells9[lb][9]:GetAlpha() == 1, bad)
    return gone
end
check("    some bosses above the view", words("    no words of theirs") > 0)
SI.Refresh(); words("    nor after a redraw")
slide(vb, lbEnd - 10); eq("    pushed out: none of them", words("    nor while pushed out"), nL)
slide(vb, 0); eq("    back at the top: all of them", words("    and back"), 0)
slide(vb, lbTop + 90)
SI.Refresh(); check("    through a redraw", pinned(lb, lbTop + 90))
slide(V._test.HBar(), 58); check("    and sideways", pinned(lb, lbTop + 90)); slide(V._test.HBar(), 0)
slide(vb, lbEnd - 10); check("  the next dungeon pushes it out", pinned(lb, lbEnd - 30))
slide(vb, lbEnd); check("  gone with its last boss", not stick:IsShown() and loose(lb, lbTop))
slide(vb, lbEnd + 30 + 60); check("  the next open one takes its place", pinned(sc, lbEnd + 90) and loose(lb, lbTop))
V.PickCell(alt(2), "scholo"); check("  the chosen one, marked as such", stick.pick:IsShown())
V.PickCell(alt(2), "lbrs"); check("    another isn't", not stick.pick:IsShown())
-- Closed from there: it stays in sight.
Toggle("scholo"); frame(0.09)
check("closed while held: at the top as it folds", px(rows[sc], "y") >= down and px(rows[sc], "y") <= down + 0.01)
frame(1)
check("  then in its place, in view", not stick:IsShown() and px(rows[sc], "y") == lbEnd + 30 and down <= lbEnd + 30)
-- The row it used is another's after a filter.
slide(vb, lbTop + 90); V.SetFilter("kalimdor")
check("a filter: nothing left held", not stick:IsShown() and loose(1, 0) and loose(2, 30))
V.SetFilter("all"); V.state.expanded = {}; V._test.VBar():SetValue(0)

-- Collapse all: from two open dungeons, and only that changes.
local all = V._test.CollapseButton()
V.SetFilter("all"); V.PickCell(alt(2), "brd"); V.state.map = true
SI.Refresh(); check("collapse all: nothing open, no button", not all:IsShown())
V.state.expanded = { lbrs = true }; SI.Refresh(); check("  one open: still none", not all:IsShown())
V.state.expanded = { lbrs = true, dme = true }; SI.Refresh(); check("  two: there", all:IsShown())
do
    local flt = V._test.Filter()
    local point, to, side, gap = all:GetPoint(1)
    check("  clear of its neighbours", point == "LEFT" and to == flt and side == "RIGHT" and gap >= 0
          and px(flt) + flt:GetWidth() + gap + all:GetWidth() <= px(V._test.HideButton()))
end
V.SetFilter("kalimdor"); check("  one of them filtered out: none", not all:IsShown()); V.SetFilter("all")
slide(vb, lbTop + 90); check("  from under a held banner", stick:IsShown())
Toggle("scholo"); frame(0.05)                -- and while another still unrolls
click(all)
check("  at once, the unrolling one too", rows[12]:IsShown() and not (rows[13] and rows[13]:IsShown()))
frame(1)
check("  every dungeon closed", next(V.state.expanded) == nil and not stick:IsShown() and not all:IsShown())
check("  in their places", loose(1, 0) and loose(2, 30) and loose(12, 330))
check("  the rest untouched", V.state.sel.guid == alt(2) and V.state.sel.row == "brd" and V.state.filter == "all"
      and V.state.map and not V.PreviewHidden())
V.state.map = nil; SI.Refresh()

-- The scrollbars: muted, bright under the mouse or dragged.
local function strength() return vb.thumb._colorTexture[4] end
eq("the scrollbar rests at half", strength(), 0.5)
vb:GetScript("OnEnter")(vb); eq("  bright under the mouse", strength(), 1)
vb:GetScript("OnMouseDown")(vb); vb:GetScript("OnLeave")(vb); eq("  and while dragged off it", strength(), 1)
vb:GetScript("OnMouseUp")(vb); eq("  then muted", strength(), 0.5)

-- A window too low for the preview still has the way back (Codex on #777).
layout(585, 640); click(hideBtn); layout(585, 380)
check("hidden, in a low panel: Show preview stays", hideBtn:IsShown() and hideBtn.label:GetText() == "Show preview")
click(hideBtn); layout(585, 830)
check("  and works once there is room", preview:IsShown())
roster(1); layout(1900, 1000)
eq("one alt, a wide panel: the bands go across", V._test.Body():GetWidth(), 1900 - 24)
eq("  the preview keeps its shape", preview:GetWidth(), 600)

-- A boss across the alts.
roster(6); V.state.expanded = { ubrs = true }; layout(1100, 830)
local cells = V._test.Pool.cells
cells[3][4]:GetScript("OnEnter")(cells[3][4])
check("a boss's cell lights its whole row", rows[3].hl:IsShown() and not rows[2].hl:IsShown())
rows[2]:GetScript("OnEnter")(rows[2]); cells[3][4]:GetScript("OnLeave")(cells[3][4])
check("  its name too, one at a time", rows[2].hl:IsShown() and not rows[3].hl:IsShown())
SI.Refresh(); check("  a redraw under the mouse keeps it", rows[2].hl:IsShown())
V.state.expanded = {}; SI.Refresh()
check("  the row used for a dungeon: gone", not rows[2].hl:IsShown())
rows[2]:GetScript("OnLeave")(rows[2])
cells[1][1]:GetScript("OnEnter")(cells[1][1]); check("  not a dungeon's", not rows[1].hl:IsShown())
cells[1][1]:GetScript("OnLeave")(cells[1][1])

-- The bar in the cells' colours, what isn't known apart.
local function bar(n, key)
    V.PickCell(alt(n), key)
    local v = card.fill._colorTexture or {}
    return card.fill:IsShown() and (v[1] > 0.9 and "amber" or "green") or "none", card.unknown:IsShown()
end
for n = 3, 4 do AltStableInstancesDB.reals[alt(n)].reset = WoW.now + R.UntilReset() end
local got, unk = bar(2, "ubrs"); check("all left: green", got == "green" and not unk, got)
got, unk = bar(4, "ubrs"); check("some left: amber", got == "amber" and not unk, got)
got, unk = bar(3, "ubrs"); check("done: an empty track", got == "none" and not unk and card.track:IsShown(), got)
got, unk = bar(6, "ubrs"); check("nothing known: neither, marked", got == "none" and unk, got)
eq("  all of it", card.unknown:GetWidth(), card.track:GetWidth())
-- Some known, some not: +1 taken, +1 and +3 left, +1 unknown.
AltStableInstancesDB.reals[alt(5)] = { stamp = 1000, reset = WoW.now + R.UntilReset(), got = { [EMBER] = true },
                                       open = { [REND] = true, [DRAKK] = true } }
got, unk = bar(5, "ubrs")
check("some known, some not: both parts, the taken one empty", got == "amber" and unk
      and math.abs(card.fill:GetWidth() / card.track:GetWidth() - 4 / 6) < 0.01
      and math.abs(card.unknown:GetWidth() / card.track:GetWidth() - 1 / 6) < 0.01)
eq("  the count says so", card.count:GetText(), "4+ / 6 Reals left")
eq("  the cell too", text("ubrs", 5), "?")

-- Every zone has its explored art, whole.
for _, r in ipairs(R.ROWS) do
    local ok = SI.RealsMaps[r.uiMap] and #SI.RealsMaps[r.uiMap] > 5
    for _, o in ipairs(SI.RealsMaps[r.uiMap] or {}) do
        ok = ok and #o - 4 == math.ceil(o[1] / 256) * math.ceil(o[2] / 256)
    end
    check("explored art: " .. r.key, ok)
end
local tipped = tip(preview)
check("the preview's hover: where", tipped:find("Eastern", 1, true) or tipped:find(row("ubrs").zone, 1, true))
V.PickCell(alt(2), "brd")
check("  and what the map can't show", tip(preview):find("go down to the bottom", 1, true))

-- The last checks before #777: a held banner has its own dungeon's totals, not
-- the chosen one's, for nine alts in every state, sideways too.
roster(9)
do
    local ids, day = {}, WoW.now + R.UntilReset()
    for _, col in ipairs((V.Columns())) do ids[#ids + 1] = col.guid end
    eq("nine alts", #ids, 9)
    local reals, lbrs = {}, row("lbrs").bosses
    for i, g in ipairs(ids) do
        -- The i-th has taken i - 1 of Lower Spire's 8 bosses, the 8th alt all of
        -- them; the 9th is unread.
        if i <= 8 then
            local got, open = {}, {}
            for _, r in ipairs(R.ROWS) do
                for k, b in ipairs(r.bosses) do
                    if b.flag then
                        local taken = r.key == "lbrs" and (k < i or i == 8) or r.key == "brd"
                        if taken then got[b.flag] = true else open[b.flag] = true end
                    end
                end
            end
            reals[g] = { stamp = 1000, reset = day, got = got, open = open }
        end
    end
    local me = ids[1]
    WoW.questsDone = {}
    for f in pairs(reals[UnitGUID("player")] and reals[UnitGUID("player")].got or {}) do WoW.questsDone[f] = true end
    AltStableInstancesDB.reals = reals
    V.state.expanded = { lbrs = true, scholo = true }; layout(585, 480)
    slide(V._test.HBar(), 0)
    V.PickCell(ids[2], "brd"); slide(vb, lbTop + 90)
    local wrong
    for i, col in ipairs((V.Columns())) do
        local want = V.RowText(R.Row(row("lbrs"), col.v))
        local cell = cells9[lb][i]
        if cell.text:GetText() ~= want or cell.info.row.key ~= "lbrs" or cell.info.col.guid ~= col.guid then wrong = i end
    end
    local line = {}
    for i = 1, 9 do line[i] = cells9[lb][i].text:GetText() end
    check("held: its own totals, column by column", pinned(lb, lbTop + 90) and not wrong, wrong)
    eq("  all of them, some, none and not known", table.concat(line, " "), "10/10 9/10 8/10 7/10 6/10 5/10 ? 0/10 ?")
    eq("  the summary is the chosen dungeon's", card.name:GetText(), "Blackrock Depths")
    check("    done for the day", card.left:GetText() == "Done for today", card.left:GetText())
    local far = select(2, V._test.HBar():GetMinMaxValues())
    check("  nine don't fit: a sideways bar", far > 0 and V._test.HBar():IsShown())
    across = nil; slide(V._test.HBar(), far)
    check("  to the end: names and totals together", across == far and pinned(lb, lbTop + 90)
          and px(cells9[lb][9]) == px(V._test.Pool.heads[9]))
    click(cells9[lb][9])
    check("  a held total is clicked like any", V.state.sel.guid == ids[9] and V.state.sel.row == "lbrs"
          and card.name:GetText() == "Lower Blackrock Spire")

    -- Every skin the window can wear, and another accent.
    local real, accent = AltStable.SkinName, AltStable.C.ACCENT
    for name in pairs(AltStable.SKINS) do
        AltStable.SkinName = function() return name end
        AltStable.C.ACCENT = { 0.2, 0.7, 0.9, 1 }
        SI.ApplyTheme(); SI.Refresh()
        local t, p, m = vb.thumb._colorTexture, stick.pick._colorTexture, rows[lb].mark.h._colorTexture
        local solid = true
        for _, f in ipairs(backs) do solid = solid and f.bg._colorTexture[4] == 1 end
        check("skin " .. name .. ": an opaque held banner, the accent all over", solid and pinned(lb, lbTop + 90)
              and t[1] == 0.2 and p[1] == 0.2 and m[1] == 0.2)
    end
    AltStable.SkinName, AltStable.C.ACCENT = real, accent
    SI.ApplyTheme()
end

panel._GetWidth, panel._GetHeight = nil, nil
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
        at("Widgets.lua") > 0 and at("Widgets.lua") < at("Performance.lua") and at("RealsView.lua") > at("Reals.lua")
        and at("EntranceMap.lua") > 0 and at("RealsView.lua") > at("EntranceMap.lua"))
end

WoW.finish("test_realsview", passed, failed)
