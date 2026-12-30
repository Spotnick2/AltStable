------------------------------------------------------------
-- test_performance.lua - the Raids tab's Performance view (#661)
--
-- Warcraft Logs rankings from the file AltStable Companion writes
-- (docs/LOGS-CONTRACT.md). Every name, GUID and number here is made up: the
-- Companion's testing override points at another player's character, so real
-- data never goes into a test.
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

AltStable = {}
AltStableDB = {}
AltStableConfig = {}
dofile("Compat.lua")
dofile("Theme.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("Skin.lua")
dofile("Plugins/Instances/AltStableInstances.lua")
dofile("Plugins/Instances/Widgets.lua")
dofile("Plugins/Instances/Performance.lua")
WoW.flushTimers()

local plugin
for _, p in ipairs(AltStable.plugins or {}) do if p.id == "instances" then plugin = p end end
local SI = AltStable.RaidsPlugin
local P = SI and SI.Perf
check("the Performance view loads beside the Raids plugin", plugin ~= nil and P ~= nil)
if not (plugin and P) then
    print(("test_performance: %d passed, %d failed"):format(passed, failed + 1))
    os.exit(1)
end

------------------------------------------------------------
-- A made-up file
------------------------------------------------------------

local ME     = WoW.player.guid
local HEALER = "Player-9999-0000000B"
local TANK   = "Player-9999-0000000C"
local GONE   = "Player-9999-0000000D"   -- in the file, forgotten by AltStable

local function Boss(id, name, best, median, kills, extra)
    local b = { id = id, name = name, best = best, median = median, amount = 1500.4,
                kills = kills, fastest = 114000, spec = "Made Up",
                allStars = { points = 80.5, rank = 900 } }
    for k, v in pairs(extra or {}) do b[k] = v end
    return b
end

local function Fixture()
    return {
        version = 1, written = WoW.now,
        somethingNew = { "ignored" },
        chars = {
            [ME] = { wclID = 101, zones = {
                [3002] = { zone = "Hyjal Summit", difficulty = 3, size = 20, partition = 1, auto = "dps",
                    dps = { fetched = WoW.now - 7200, bestAvg = 80.6, medianAvg = 65.6, kills = 12,
                            allStars = { points = 1020.82, rank = 8015 },
                            bosses = { Boss(90001, "First Made Boss", 85, 70, 5),
                                       Boss(90002, "Second Made Boss", 76.2, 61, 7) } },
                },
                [3001] = { zone = "Onyxia", auto = "dps",
                    dps = { fetched = WoW.now - 3600, bestAvg = 99.4, medianAvg = 90, kills = 3,
                            bosses = { Boss(90010, "Made Dragon", 99.4, 90, 3) } },
                },
            } },
            [HEALER] = { wclID = 102, borrowed = true, zones = {
                [3002] = { zone = "Hyjal Summit", auto = "hps",
                    hps = { fetched = WoW.now - 60, bestAvg = 91.2, medianAvg = 77,
                            bosses = { Boss(90002, "Second Made Boss", 95, 80, 4),
                                       Boss(90003, "Third Made Boss", 99, 88, 2) } },
                    tank = { fetched = WoW.now - 60, bestAvg = 12, kills = 1,
                             bosses = { Boss(90002, "Second Made Boss", 12, 12, 1) } },
                },
            } },
            [TANK] = { wclID = 103, zones = {
                [3002] = { zone = "Hyjal Summit",          -- no auto: a tie
                    dps  = { fetched = WoW.now, bestAvg = 40, kills = 2, bosses = {} },
                    tank = { fetched = WoW.now, bestAvg = 60, kills = 2, bosses = {} },
                },
            } },
            [GONE] = { wclID = 104, zones = {
                [3002] = { zone = "Hyjal Summit", dps = { fetched = WoW.now, bestAvg = 50, bosses = {} } },
            } },
        },
    }
end

AltStableDB[ME]     = { guid = ME, name = "Example Surname", class = "PRIEST", level = 60, ilvl = 60 }
AltStableDB[HEALER] = { guid = HEALER, name = "Mender Madeup", class = "DRUID", level = 60, ilvl = 70 }
AltStableDB[TANK]   = { guid = TANK, name = "Shield Madeup", class = "WARRIOR", level = 60, ilvl = 50 }
AltStableDB["Player-9999-0000000E"] = { name = "No Logs", class = "MAGE", level = 60 }

------------------------------------------------------------
-- Reading the file (contract, section 3)
------------------------------------------------------------

AltStableLogsData = nil
eq("no file: nothing to read", P.Read(), nil)
eq("not a table", P.Read("nope"), nil)
eq("no version", P.Read({ chars = {} }), nil)
eq("a version as a string", P.Read({ version = "1", chars = {} }), nil)
eq("a newer version is not read", P.Read({ version = 2, chars = {} }), nil)
eq("chars not a table", P.Read({ version = 1, chars = 5 }), nil)
check("an empty file reads, with no character", next(P.Read({ version = 1, chars = {} }).chars) == nil)

AltStableLogsData = Fixture()
local model = P.Read()
check("the file reads", model ~= nil)
local me = model.chars[ME]
check("a character's entry", me ~= nil and me.wclID == 101)
check("its raids, by Warcraft Logs zone id", me.raids["Hyjal Summit"] ~= nil
      and me.raids["Hyjal Summit"].zoneID == 3002)
check("Onyxia by its id, whatever Warcraft Logs calls it", me.raids["Onyxia's Lair"] ~= nil)
local hy = me.raids["Hyjal Summit"]
eq("  a role table's best average", hy.dps.bestAvg, 80.6)
eq("  its All Star Points", hy.dps.allStars.points, 1020.82)
eq("  its bosses, in the file's order", hy.dps.bosses[2].name, "Second Made Boss")
eq("  a role it has no table for is nil", hy.hps, nil)
eq("borrowed is read", model.chars[HEALER].borrowed, true)
eq("and false when absent", me.borrowed, false)

-- Wrong types read as missing; unknown fields are ignored.
do
    local m = P.Read({ version = 1, chars = {
        [ME] = { zones = { [3002] = { zone = "Hyjal Summit", auto = "healing", extra = true,
            dps = { fetched = "yesterday", bestAvg = "80", medianAvg = 0 / 0, kills = math.huge,
                    allStars = { points = "many" },
                    bosses = { "not a boss", { kills = 1 }, Boss(1, "Kept", 50, 40, 2),
                               Boss(2, "Bad Numbers", "fifty", 40, 1) } } } } } } })
    local t = m and m.chars[ME] and m.chars[ME].raids["Hyjal Summit"]
    check("a zone with bad fields still reads", t ~= nil)
    if t then
        eq("  an unknown auto is no auto", t.auto, nil)
        eq("  a string number is missing", t.dps.bestAvg, nil)
        eq("  NaN is missing", t.dps.medianAvg, nil)
        eq("  infinity is missing", t.dps.fetched, nil)
        eq("  All Stars with no points is none", t.dps.allStars, nil)
        eq("  a boss that isn't a table, or has no id or name, is dropped", #t.dps.bosses, 2)
        eq("  a boss's bad number is missing", t.dps.bosses[2].best, nil)
        eq("  kills, when absent or bad, is the bosses' sum", t.dps.kills, 3)
    end
end

-- A zone with no role table, and a character with no raid, have no entry.
do
    local m = P.Read({ version = 1, chars = {
        [ME] = { zones = { [3002] = { zone = "Hyjal Summit" } } },
        [TANK] = { zones = { [3002] = { zone = "Hyjal Summit", dps = { bestAvg = 10 } },
                             [3009] = { zone = "Somewhere Else", dps = { bestAvg = 10 } } } } } })
    eq("a character with nothing ranked has no entry", m.chars[ME], nil)
    check("a zone of no raid is left out", m.chars[TANK] ~= nil and m.chars[TANK].raids["Hyjal Summit"] ~= nil)
end

-- By name only when the name is unique in the file (the contract: Forever has
-- older and "Complete Raid" zones with the same names).
do
    local function Zone(name, v) return { zone = name, dps = { bestAvg = v or 50 } } end
    -- The live set, measured on the first night's reports.
    eq("3001 is Onyxia's Lair", P.ZONE_IDS[3001], "Onyxia's Lair")
    eq("3002 is Hyjal Summit", P.ZONE_IDS[3002], "Hyjal Summit")
    eq("3003 is Barrow Deeps", P.ZONE_IDS[3003], "Barrow Deeps")
    eq("3004 (not served) is not in the table", P.ZONE_IDS[3004], nil)
    local m = P.Read({ version = 1, chars = { [ME] = { zones = { [3004] = Zone("Onyxia") } } } })
    check("an unknown id with a unique name matches by name",
          m.chars[ME] and m.chars[ME].raids["Onyxia's Lair"] ~= nil)
    m = P.Read({ version = 1, chars = { [ME] = { zones = { [3005] = Zone("Hyjal Summit") } } } })
    check("  Hyjal's own name too", m.chars[ME] and m.chars[ME].raids["Hyjal Summit"] ~= nil)
    m = P.Read({ version = 1, chars = {
        [ME] = { zones = { [3005] = Zone("Hyjal Summit") } },
        [TANK] = { zones = { [3502] = Zone("Hyjal Summit") } } } })
    eq("a name two unknown zone ids carry matches nothing", m.chars[ME], nil)
    eq("  for anyone", m.chars[TANK], nil)
    -- Codex on #663: one alt's live Hyjal, another alt's older one.
    m = P.Read({ version = 1, chars = {
        [ME] = { zones = { [3002] = Zone("Hyjal Summit", 70) } },
        [TANK] = { zones = { [3005] = Zone("Hyjal Summit", 10) } } } })
    eq("the live id on one alt: its Hyjal", m.chars[ME] and m.chars[ME].raids["Hyjal Summit"].dps.bestAvg, 70)
    eq("  the older id on another alt: no Hyjal, not a guess", m.chars[TANK], nil)
    m = P.Read({ version = 1, chars = { [ME] = { zones = {
        [3002] = Zone("Hyjal Summit", 70), [3005] = Zone("Hyjal Summit", 10) } } } })
    eq("an id match beats a name match", m.chars[ME].raids["Hyjal Summit"].dps.bestAvg, 70)
    m = P.Read({ version = 1, chars = { [ME] = { zones = {
        [3002] = Zone("Hyjal Summit", 70), [3502] = Zone("Hyjal Summit (Complete Raid)", 10) } } } })
    eq("  even when the other name is its own and unique", m.chars[ME].raids["Hyjal Summit"].dps.bestAvg, 70)
    m = P.Read({ version = 1, chars = { [ME] = { zones = {
        [3004] = Zone("Onyxia"), [3500] = Zone("Onyxia's Lair") } } } })
    eq("two names for one raid: the raid stays empty", m.chars[ME], nil)
end

------------------------------------------------------------
-- Roles
------------------------------------------------------------

local healerHy = model.chars[HEALER].raids["Hyjal Summit"]
local tankHy   = model.chars[TANK].raids["Hyjal Summit"]
eq("Automatic: the file's auto", P.RoleFor(healerHy, "auto", HEALER), "hps")
eq("an explicit role wins over auto", P.RoleFor(healerHy, "tank", HEALER), "tank")
eq("Damage on a healer is Damage", P.RoleFor(healerHy, "dps", HEALER), "dps")
do
    local col = { guid = HEALER, entry = model.chars[HEALER] }
    local _, role, t = P.Cell(col, "Hyjal Summit", "dps")
    eq("  shown as Damage", role, "dps")
    eq("  with no table: a dash, never the healing numbers", t, nil)
end
eq("no auto (a tie) and no spec: Damage", P.RoleFor(tankHy, "auto", TANK), "dps")
do
    local specs = {}
    AltStable.TalentSpec = function(guid) return specs[guid] end
    specs[TANK] = { name = "Protection" }
    eq("no auto: the recorded spec's role (Protection: Tank)", P.RoleFor(tankHy, "auto", TANK), "tank")
    specs[TANK] = { name = "Holy" }
    eq("  Holy: Healing", P.RoleFor(tankHy, "auto", TANK), "hps")
    specs[TANK] = { name = "Restoration" }
    eq("  Restoration: Healing", P.RoleFor(tankHy, "auto", TANK), "hps")
    specs[TANK] = { name = "Feral Combat" }
    eq("  Feral Combat: Damage", P.RoleFor(tankHy, "auto", TANK), "dps")
    specs[TANK] = { pts = { 1, 1, 1 } }   -- a tie between trees: no name
    eq("  a spec with no name: Damage", P.RoleFor(tankHy, "auto", TANK), "dps")
    specs[HEALER] = { name = "Protection" }
    eq("the file's auto beats the spec", P.RoleFor(healerHy, "auto", HEALER), "hps")
    AltStable.TalentSpec = function() error("boom") end
    eq("a spec reader that throws: Damage", P.RoleFor(tankHy, "auto", TANK), "dps")
    AltStable.TalentSpec = nil
end
eq("an auto naming a table that isn't there falls back",
   P.RoleFor({ auto = "hps", dps = {} }, "auto", TANK), "dps")

------------------------------------------------------------
-- Scores, colours, words
------------------------------------------------------------

do
    local function hex(pct)
        local r, g, b = P.ParseColor(pct)
        return ("%02x%02x%02x"):format(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5),
                                       math.floor(b * 255 + 0.5))
    end
    local cases = {
        { 100, "e5cc80" }, { 99.9, "e268a8" }, { 99, "e268a8" }, { 98.9, "ff8000" },
        { 95, "ff8000" }, { 94.9, "a335ee" }, { 75, "a335ee" }, { 74.9, "0070ff" },
        { 50, "0070ff" }, { 49.9, "1eff00" }, { 25, "1eff00" }, { 24.9, "666666" }, { 0, "666666" },
    }
    for _, c in ipairs(cases) do eq("the colour of " .. c[1], hex(c[1]), c[2]) end
end
eq("a percentile shows floored", (P.ScoreText(99.6, "best")), "99")
eq("All Star Points show rounded", (P.ScoreText(1020.82, "allstars")), "1021")
eq("no score: no text", P.ScoreText(nil, "best"), nil)
eq("the zone's best average", P.ZoneScore(hy.dps, "best"), 80.6)
eq("its median", P.ZoneScore(hy.dps, "median"), 65.6)
eq("its All Star Points", P.ZoneScore(hy.dps, "allstars"), 1020.82)
eq("a boss's median", P.BossScore(hy.dps.bosses[1], "median"), 70)
eq("Ago: minutes", P.Ago(WoW.now - 300, WoW.now), "5m ago")
eq("Ago: hours", P.Ago(WoW.now - 7300, WoW.now), "2h ago")
eq("Ago: days", P.Ago(WoW.now - 86400 * 3, WoW.now), "3d ago")
eq("Ago: just now", P.Ago(WoW.now, WoW.now), "just now")
eq("Thousands", P.Thousands(1234567.4), "1,234,567")
eq("Thousands, small", P.Thousands(999), "999")
eq("Thousands, rounded", P.Thousands(2130.5), "2,131")
eq("Duration", P.Duration(114000), "1:54")
eq("Highest HPS for a healer", P.AmountLabel("hps"), "Highest HPS")
eq("Highest DPS for a tank", P.AmountLabel("tank"), "Highest DPS")

------------------------------------------------------------
-- What the grid shows
------------------------------------------------------------

local cols = P.Columns(model)
do
    local names = {}
    for _, c in ipairs(cols) do names[#names + 1] = c.name end
    eq("columns: the characters with rankings AltStable knows, by item level",
       table.concat(names, ","), "Mender Madeup,Example Surname,Shield Madeup")
end
-- #680: Show only this ruleset's characters leaves another ruleset's out.
do
    local realCurrent = AltStable.CurrentRuleset
    AltStable.CurrentRuleset = function() return "Normal" end
    local out
    for _, c in ipairs(cols) do if c.name == "Shield Madeup" then out = c.guid end end
    local rec = AltStableDB[out]
    local held = rec.ruleset
    rec.ruleset = "RP"
    AltStableConfig.showRulesetOnly = true
    local names = {}
    for _, c in ipairs(P.Columns(model)) do names[#names + 1] = c.name end
    eq("#680 on: another ruleset's character is no column, the played one is", table.concat(names, ","), "Mender Madeup,Example Surname")
    AltStableConfig.showRulesetOnly = nil
    rec.ruleset = held
    AltStable.CurrentRuleset = realCurrent
end
do
    local bosses = P.BossList(cols, "Hyjal Summit", "auto")
    local names = {}
    for _, b in ipairs(bosses) do names[#names + 1] = b.name end
    eq("a raid's bosses, across the columns, once each",
       table.concat(names, ","), "Second Made Boss,Third Made Boss,First Made Boss")
end
do
    local raids = {}
    for _, r in ipairs(P.Raids(cols)) do raids[#raids + 1] = r.apiName end
    eq("the launch raids are listed", table.concat(raids, ","), "Barrow Deeps,Hyjal Summit,Onyxia's Lair")
end
eq("the newest update among the tables shown", P.NewestFetch(cols, P.Raids(cols), "auto"), WoW.now)
-- Codex on #663: a hidden role's newer answer says nothing about the screen.
eq("  Healing shown: the healing table's age, not the newer damage one",
   P.NewestFetch(cols, P.Raids(cols), "hps"), WoW.now - 60)

do
    local sel = P.DefaultSelection(cols, "auto")
    check("opening: the played character's raid with the most kills",
          sel ~= nil and sel.guid == ME and sel.raid == "Hyjal Summit")
    eq("  no boss marked", sel and sel.boss, nil)
    local others = { cols[1], cols[3] }
    eq("not a character being played: nothing opens", P.DefaultSelection(others, "auto"), nil)
end

------------------------------------------------------------
-- The two modes and the menus
------------------------------------------------------------

P.state.sel, P.state.expanded = nil, {}
P.ToggleRaid("Hyjal Summit")
eq("a raid opens", P.state.expanded["Hyjal Summit"], true)
P.Select(HEALER, "Hyjal Summit", nil)
check("a score opens the pane", P.state.sel ~= nil and P.state.sel.guid == HEALER)
eq("  and closes every raid", next(P.state.expanded), nil)
P.ToggleRaid("Onyxia's Lair")
eq("a raid opened: the pane closes", P.state.sel, nil)
P.Select(ME, "Hyjal Summit", "#90001")
eq("a boss score opens the pane with the boss", P.state.sel and P.state.sel.boss, "#90001")
P.Select(HEALER, "Hyjal Summit", nil)
eq("another score switches the pane", P.state.sel and P.state.sel.guid, HEALER)
P.Select(HEALER, "Hyjal Summit", nil)
eq("the same score again closes it", P.state.sel, nil)

eq("Automatic by default", P.RoleChoice(), "auto")
P.SetRoleChoice("hps")
eq("the role is saved", AltStableConfig.raidsPerfRole, "hps")
eq("  and read back", P.RoleChoice(), "hps")
P.SetRoleChoice("nonsense")
eq("an unknown role is refused", AltStableConfig.raidsPerfRole, "hps")
P.SetRoleChoice("auto")
eq("Automatic is the default: nothing saved", AltStableConfig.raidsPerfRole, nil)
AltStableConfig.raidsPerfRole = "healing"
eq("a saved value that isn't a choice reads as Automatic", P.RoleChoice(), "auto")
AltStableConfig.raidsPerfRole = nil
eq("Best by default", P.MetricChoice(), "best")
P.SetMetricChoice("allstars")
eq("the metric is saved", AltStableConfig.raidsPerfMetric, "allstars")
P.SetMetricChoice("best")
eq("  the default saves nothing", AltStableConfig.raidsPerfMetric, nil)
do
    local e = P.MenuEntries(P.ROLE_CHOICES, "tank", P.ROLE_ICON)
    eq("the role menu has four entries", #e, 4)
    check("  the current one checked", e[4].text:find(":255:255:255|t", 1, true) ~= nil
          and e[1].text:find(":60:60:60|t", 1, true) ~= nil)
    check("  with the role's icon", e[3].text:find("roleicon-tiny-healer", 1, true) ~= nil)
end

------------------------------------------------------------
-- Drawing (a stand-in for the sheet, as test_instances builds one)
------------------------------------------------------------

AltStable.LAYOUT = AltStable.LAYOUT or {}
AltStable.LAYOUT.TITLE_H       = AltStable.LAYOUT.TITLE_H or 30
AltStable.LAYOUT.SIDEBAR_WIDTH = AltStable.LAYOUT.SIDEBAR_WIDTH or 230
local main = CreateFrame("Frame", "AltStableSheet", UIParent)
main:SetSize(1000, 600)
for _, key in ipairs({ "bodyScroll", "frozenScroll", "headerScroll",
                       "frozenHeader", "hScrollBar", "totalsBar" }) do
    main[key] = CreateFrame("Frame", nil, main)
end
local requested
AltStable.RequestWindowSize = function(w, h) requested = { w, h } end

eq("the Lockouts view by default", SI.View(), "lockouts")
P.state.sel, P.state.expanded = nil, {}
local ok, err = pcall(plugin.OnActivate, main)
check("the Raids tab opens", ok, tostring(err))
local T = plugin._test
local switch = T.Switch()
eq("the switch has two words", #switch, 2)
check("  shown", switch[1]:IsShown() and switch[2]:IsShown())
check("the lockouts draw", T.LockView():IsShown())

local function CellsOf(guid)
    local out = {}
    for j, row in pairs(P._W.cells) do
        for _, cell in pairs(row) do
            if cell:IsShown() and cell.info and cell.info.guid == guid then
                out[#out + 1] = { j = j, cell = cell }
            end
        end
    end
    return out
end
local function RaidCell(guid, raid, boss)
    for _, c in ipairs(CellsOf(guid)) do
        local d = c.cell.info
        if d.raid == raid and d.boss == boss then return c.cell end
    end
    return nil
end

switch[2]:GetScript("OnClick")(switch[2])
eq("Performance is chosen", SI.View(), "performance")
eq("  and saved", AltStableConfig.raidsView, "performance")
check("  the lockouts hide", not T.LockView():IsShown())
check("  the Performance view shows", P._test.View():IsShown())
check("opening it opens the played character's raid", P.state.sel ~= nil
      and P.state.sel.guid == ME and P.state.sel.raid == "Hyjal Summit")
check("  so the pane shows", P._test.Pane():IsShown())
do
    local c = RaidCell(ME, "Hyjal Summit")
    check("the played character's Hyjal cell", c ~= nil)
    if c then
        eq("  shows its best average", c.text:GetText(), "80")
        local r, g, b = c.text:GetTextColor()
        check("  in its percentile colour (purple)", r and math.abs(r - 0.639) < 0.01
              and math.abs(g - 0.208) < 0.01 and math.abs(b - 0.933) < 0.01,
              ("%s %s %s"):format(tostring(r), tostring(g), tostring(b)))
        check("  with the gold border, as the one selected", c.selected == true
              and c.edges[1]:IsShown())
    end
    local h = RaidCell(HEALER, "Hyjal Summit")
    eq("Automatic: the healer's Hyjal shows healing", h and h.text:GetText(), "91")
    check("  not selected: no border", h and not h.edges[1]:IsShown())
    local t = RaidCell(TANK, "Hyjal Summit")
    eq("a tie with no spec: Damage", t and t.text:GetText(), "40")
    -- Codex on #663: a raid the character has no entry for still explains
    -- its dash.
    local b = RaidCell(ME, "Barrow Deeps")
    eq("no entry for the raid: a dash", b and b.text:GetText(), "|cff555555\226\128\148|r")
    check("  not clickable", b and not b.info.clickable)
    if b then
        WoW.tooltipLines = {}
        b:GetScript("OnEnter")(b)
        local tip = table.concat(WoW.tooltipLines, " / ")
        check("  'No rankings in this raid.' on hover", tip:find("No rankings in this raid.", 1, true) ~= nil, tip)
        b:GetScript("OnClick")(b)
        check("  a click opens nothing", P.state.sel and P.state.sel.raid == "Hyjal Summit")
    end
end
do
    local pane = P._test.Pane()
    check("the pane names the character", pane.title:GetText():find("Example Surname", 1, true) ~= nil)
    check("  and the role", pane.title:GetText():find("Damage", 1, true) ~= nil)
    local head
    for _, f in ipairs(pane.thead) do if (f:GetText() or ""):find("Highest", 1, true) then head = f:GetText() end end
    eq("  a damage table's Highest DPS", head, "Highest DPS")
    eq("  its Best Avg", pane.stats[1].value:GetText(), "80")
    eq("  its kills", pane.stats[3].value:GetText(), "12")
    eq("  its All Star Points", pane.stats[4].value:GetText(), "1,021")
    eq("  its rank", pane.stats[5].value:GetText(), "8,015")
    local shown = 0
    for _, row in ipairs(P._W.paneRows) do if row:IsShown() then shown = shown + 1 end end
    eq("  one row per boss", shown, 2)
    eq("  the boss's Highest DPS", P._W.paneRows[1].fs[4]:GetText(), "1,500")
    eq("  its fastest kill", P._W.paneRows[1].fs[6]:GetText(), "1:54")
end
do
    local _, fs = SI.Footer()
    local text = fs:GetText() or ""
    check("the footer names Warcraft Logs", text:find("Warcraft Logs", 1, true) ~= nil, text)
    check("  three characters linked", text:find("3 characters linked", 1, true) ~= nil, text)
    check("  and how old the newest update is", text:find("Updated just now", 1, true) ~= nil, text)
end

-- Raid Lockouts' rule for its columns isn't this footer's (#702).
SI.footerRule = "left over"
SI.Refresh()
eq("the footer has no rule of Raid Lockouts'", SI.footerRule, nil)
-- A raid's name clicked: its tooltip says what the next click does (#702).
do
    local hit
    for _, r in ipairs(P._test.Rows()) do
        if r.hit:IsShown() and r.hit.raidName == "Hyjal Summit" then hit = r.hit end
    end
    check("Hyjal's name is on screen", hit ~= nil)
    if hit then
        local function tip() return table.concat(WoW.tooltipLines, " | ") end
        WoW.tooltipLines = {}
        hit:GetScript("OnEnter")(hit)
        check("  closed: a click shows its bosses", tip():find("Click to show every boss", 1, true) ~= nil, tip())
        WoW.tooltipLines = {}
        hit:GetScript("OnClick")(hit)
        check("  clicked: now it hides them", tip():find("Click to hide its bosses", 1, true) ~= nil, tip())
        WoW.tooltipLines = {}
        hit:GetScript("OnClick")(hit)
        check("  and back", tip():find("Click to show every boss", 1, true) ~= nil, tip())
        hit:GetScript("OnLeave")(hit)
        WoW.tooltipLines = {}
        P.ToggleRaid("Hyjal Summit"); P.ToggleRaid("Hyjal Summit")
        eq("  not hovered: no tooltip raised", tip(), "")
    end
end

-- A boss score: the pane opens with that boss marked.
P.ToggleRaid("Hyjal Summit")
check("a raid opened: the pane hides", not P._test.Pane():IsShown())
do
    local bossCell = RaidCell(ME, "Hyjal Summit", "#90001")
    check("the open raid shows a boss cell", bossCell ~= nil)
    eq("  the boss's best %", bossCell and bossCell.text:GetText(), "85")
    if bossCell then
        WoW.tooltipLines = {}
        bossCell:GetScript("OnEnter")(bossCell)
        local tip = table.concat(WoW.tooltipLines, " / ")
        check("  its hover says what Best and Median are (#702)",
              tip:find("Best and Median are Warcraft Logs percentiles", 1, true) ~= nil, tip)
        bossCell:GetScript("OnLeave")(bossCell)
    end
    local dash = RaidCell(ME, "Hyjal Summit", "#90003")
    eq("  a boss the character has no ranking on is a dash", dash and dash.text:GetText(),
       "|cff555555\226\128\148|r")
    check("  and isn't clickable", dash and not dash.info.clickable)
    if bossCell then bossCell:GetScript("OnClick")(bossCell) end
    check("clicking it opens the pane", P._test.Pane():IsShown())
    eq("  and closes the raid", next(P.state.expanded), nil)
    local marked = 0
    for _, row in ipairs(P._W.paneRows) do
        if row:IsShown() and row.marked then marked = marked + 1; eq("  the boss marked", row.fs[1]:GetText(), "First Made Boss") end
    end
    eq("  one row marked", marked, 1)
end

-- Boss portraits (#739): by encounter id, the skull for one it doesn't know,
-- and a row drawn for the one after the other shows no leftover.
do
    local SKULL = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"
    local bosses = AltStableLogsData.chars[ME].zones[3002].dps.bosses
    local icon = P._W.paneRows[1].icon
    P.Select(ME, "Hyjal Summit", nil)
    eq("an unknown boss shows the skull", icon:GetTexture(), SKULL)
    bosses[1].id = 3337
    SI.Refresh(); P.state.sel = nil; P.Select(ME, "Hyjal Summit", nil)
    eq("a known boss shows its portrait", icon._portrait, 136071)
    eq("  the one after it still the skull", P._W.paneRows[2].icon:GetTexture(), SKULL)
    P.ToggleRaid("Hyjal Summit")
    local inGrid = 0
    for _, r in ipairs(P._W.rows) do
        if r.icon:IsShown() and r.icon._portrait == 136071 then inGrid = inGrid + 1 end
    end
    eq("  and in the opened raid's row", inGrid, 1)
    P.ToggleRaid("Hyjal Summit")
    bosses[1].id = 90001
    SI.Refresh(); P.state.sel = nil; P.Select(ME, "Hyjal Summit", nil)
    eq("the row reused for an unknown boss: the skull again", icon:GetTexture(), SKULL)
    eq("  no portrait left on it", icon._portrait, nil)

    -- Every fight the live zones have (docs/LOGS-CONTRACT.md), and no other.
    local want, n = { [251084] = true }, 0
    for id = 3337, 3349 do want[id] = true end
    for id = 3483, 3491 do want[id] = true end
    for id in pairs(want) do check("encounter " .. id .. " has a portrait", P.BOSS_DISPLAY[id] ~= nil) end
    local used = {}
    for id, display in pairs(P.BOSS_DISPLAY) do
        n = n + 1
        check("  " .. id .. " is a live encounter, with its own face", want[id] and not used[display])
        used[display] = true
    end
    eq("  23 of them", n, 23)
end

-- Healing: every column, and the pane follows.
P.Select(HEALER, "Hyjal Summit", nil)
P.SetRoleChoice("hps")
do
    local m = RaidCell(ME, "Hyjal Summit")
    eq("Healing: a character with no healing shows a dash", m and m.text:GetText(),
       "|cff555555\226\128\148|r")
    check("  and says why on hover", m and m.info and m.info.t == nil)
    if m then
        WoW.tooltipLines = {}
        m:GetScript("OnEnter")(m)
        local tip = table.concat(WoW.tooltipLines, " / ")
        check("  'No Healing rankings here.'", tip:find("No Healing rankings here.", 1, true) ~= nil, tip)
        check("    and no word on percentiles it doesn't show", tip:find("percentiles", 1, true) == nil, tip)
    end
    local pane = P._test.Pane()
    local head
    for _, f in ipairs(pane.thead) do if (f:GetText() or ""):find("Highest", 1, true) then head = f:GetText() end end
    eq("the pane follows: Highest HPS", head, "Highest HPS")
end
P.SetRoleChoice("tank")
do
    local h = RaidCell(HEALER, "Hyjal Summit")
    eq("Tank: the healer's tank ranking", h and h.text:GetText(), "12")
    local h2 = RaidCell(HEALER, "Hyjal Summit")
    if h2 then
        WoW.tooltipLines = {}
        h2:GetScript("OnEnter")(h2)
        local tip = table.concat(WoW.tooltipLines, " / ")
        check("  what the two averages are (#702)", tip:find("percentiles averaged over the bosses", 1, true) ~= nil, tip)
        check("  the tooltip says which role", tip:find("roleicon-tiny-tank", 1, true) ~= nil, tip)
        check("  and that the logs are borrowed", tip:find("Borrowed", 1, true) ~= nil, tip)
    end
end
P.SetRoleChoice("auto")
P.SetMetricChoice("allstars")
do
    local c = RaidCell(ME, "Hyjal Summit")
    eq("All Star Points in every cell", c and c.text:GetText(), "1021")
    local h = RaidCell(HEALER, "Hyjal Summit")
    eq("  a table with none is a dash", h and h.text:GetText(), "|cff555555\226\128\148|r")
end
P.SetMetricChoice("best")

-- The pane's role with no table in it.
P.Select(ME, "Hyjal Summit", nil)
P.SetRoleChoice("hps")
do
    local pane = P._test.Pane()
    check("a pane in a role with no table says so",
          pane.message:IsShown() and pane.message:GetText() == "No Healing rankings in this raid.",
          tostring(pane.message:GetText()))
end
P.SetRoleChoice("auto")

-- Codex on #663: a window the screen clamped scrolls instead of running off it.
do
    local panel = SI.Panel()
    P.state.sel, P.state.expanded = nil, {}
    P.ToggleRaid("Hyjal Summit")   -- 3 boss rows under it
    eq("room enough: no sideways bar", P._test.HBar():IsShown(), false)
    eq("  and none up and down", P._test.VBar():IsShown(), false)
    -- Two columns' room and 120 px under the header line.
    panel._GetWidth = 12 + 190 + 2 * 58 + 12 + 12 + 5
    panel._GetHeight = 10 + 22 + 24 + 120 + 30 + 8
    SI.Refresh()
    check("a narrow window: the sideways bar", P._test.HBar():IsShown())
    local hdr = P._test.HeaderScroll()
    check("  the names fit what's left", hdr:GetWidth() <= panel._GetWidth - 12 - 190 - 12)
    local _, max = P._test.HBar():GetMinMaxValues()
    check("  and it reaches the last column", max and max >= 58)
    check("a short window: the bar up and down", P._test.VBar():IsShown())
    local body = P._test.Body()
    check("  the body fits under the header line", body:GetHeight() <= 120)
    local _, vmax = P._test.VBar():GetMinMaxValues()
    check("  and scrolls to the last row", vmax and vmax >= 3 * 40 + 3 * 22 - 120)
    eq("no pane: no pane bar", P._test.PaneBar():IsShown(), false)
    -- Codex on #663: the pane on a 500-unit panel keeps Kills and Fastest
    -- reachable.
    panel._GetWidth = 500
    P.Select(ME, "Hyjal Summit", nil)
    local room = 500 - 12 - 12
    local ps = P._test.PaneScroll()
    check("a narrow pane shows", ps:IsShown() and P._test.Pane():IsShown())
    check("  in what fits", ps:GetWidth() <= room, tostring(ps:GetWidth()))
    check("  its own sideways bar", P._test.PaneBar():IsShown())
    local _, pmax = P._test.PaneBar():GetMinMaxValues()
    check("  reaching the Fastest column's right edge", pmax and ps:GetWidth() + pmax >= 560 + 70,
          tostring(pmax))
    check("  its close button on the visible edge",
          select(2, P._test.Pane().close:GetPoint(1)) == ps)
    panel._GetWidth, panel._GetHeight = nil, nil
    SI.Refresh()
    eq("room again: no pane bar", P._test.PaneBar():IsShown(), false)
    P.CloseDetail()
    eq("  and closing the pane hides its scroll", ps:IsShown(), false)
    P.state.expanded = {}
    SI.Refresh()
    eq("room again: no bar", P._test.VBar():IsShown(), false)
end

-- No file: the raids still list, with a word where the columns go.
AltStableLogsData = nil
SI.Refresh()
do
    local _, fs = SI.Footer()
    check("no file: the footer says no data", (fs:GetText() or ""):find("no data yet", 1, true) ~= nil)
    eq("  no cell", #CellsOf(ME), 0)
    check("  and the pane closes", not P._test.Pane():IsShown())
end
-- Without the data, and without the Companion that fetches it, no such view (#779).
WoW.windows = false
SI.Refresh()
eq("a Mac without the file: the lockouts", SI.View(), "lockouts")
check("  the Performance view hides", not P._test.View():IsShown())
check("  and its name with it", not switch[#switch]:IsShown())
eq("  the choice kept for when it is back", AltStableConfig.raidsView, "performance")
AltStableLogsData = Fixture()
SI.Refresh()
eq("a Mac with the file: the view", SI.View(), "performance")
check("  and its name", switch[#switch]:IsShown())
AltStableConfig.companionShown = false
eq("Companion features off, with the data: still", SI.View(), "performance")
AltStableLogsData = { version = 2, chars = {} }
SI.Refresh()
eq("  with a file it can't read: the lockouts", SI.View(), "lockouts")
check("  and no name to open it by", not switch[#switch]:IsShown())
AltStableConfig.companionShown = nil
WoW.windows = true
AltStableLogsData = { version = 2, chars = {} }
SI.Refresh()
check("a newer file draws as none", (select(2, SI.Footer()):GetText() or ""):find("no data yet", 1, true) ~= nil)
AltStableLogsData = Fixture()

-- Back to the lockouts, and Performance is "opened" again next time.
switch[1]:GetScript("OnClick")(switch[1])
eq("Lockouts chosen", SI.View(), "lockouts")
eq("  nothing saved for the default", AltStableConfig.raidsView, nil)
check("  the lockouts show", T.LockView():IsShown())
check("  the Performance view hides", not P._test.View():IsShown())
check("the window was sized", requested ~= nil)

-- A theme switch repaints without error.
check("a theme switch repaints", pcall(SI.ApplyTheme))

-- The TOC loads the view after the plugin.
do
    local toc = io.open("Plugins/Instances/AltStableInstances.toc"):read("*a")
    local a = toc:find("AltStableInstances.lua", 1, true)
    local b = toc:find("Performance.lua", 1, true)
    check("the TOC loads Performance.lua after the plugin", a ~= nil and b ~= nil and b > a)
end

WoW.finish("test_performance", passed, failed)
