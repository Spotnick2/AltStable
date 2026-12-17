------------------------------------------------------------
-- test_goldhistory.lua - how the gold on all characters moves (#507)
--
-- Pinned: a point only when a character's gold changed, one per 15-minute slot
-- within this login; a total at any moment sums each character's gold then,
-- so a character first seen (a new alt, a synced one) is never income, and a
-- forgotten or hidden one is in no total; the session, today and week changes
-- (the week from the weekly reset, else the last 7 days); old points thinned
-- to one a day and dropped after 400 days; the hooks (money, scan, merge,
-- forget, login); the tooltip lines.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
dofile("Libs/LibStub/LibStub.lua")
dofile("Libs/LibDeflate/LibDeflate.lua")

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
dofile("Prompt.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
AltStable.FormatMoney = function(c) return "m" .. tostring(c) end
dofile("GoldHistory.lua")
dofile("GoldTooltip.lua")
local G = AltStable.GoldHistory
local T = AltStable._test

local NOW = WoW.now                    -- 2023-11-14 22:13:20 UTC (the stubs' date is UTC)
local MIDNIGHT = NOW - (22 * 3600 + 13 * 60 + 20)
local DAY = 86400
local function pts(guid) return AltStableGoldHistory and AltStableGoldHistory.chars[guid] or {} end
local function reset()
    AltStableGoldHistory = nil
    AltStableDB = {}
    AltStableConfig.hiddenCharacters = {}
    WoW.now = NOW
    G._test.SetSessionStart(NOW - 3600)
end

------------------------------------------------------------
-- Points
------------------------------------------------------------
reset()
eq("no record: nothing noted", G.Note("x"), false)
AltStableDB.a = { guid = "a", name = "Ann", money = WoW.secret(100), lastUpdate = NOW }
eq("gold that can't be read: no point", G.Note("a"), false)
AltStableDB.a.money = 100
eq("a first point", G.Note("a", NOW - 1800), true)
eq("  saved under the character", pts("a")[1] and pts("a")[1][2], 100)
check("  account-wide, versioned", AltStableGoldHistory.version == 1)
eq("the same gold again: no point", G.Note("a", NOW - 1700), false)
local slot = math.floor((NOW - 1800) / 900) * 900
AltStableDB.a.money = 150
G.Note("a", slot + 600)
eq("a change in the first point's slot: a point of its own (the balance first seen stays)", #pts("a"), 2)
eq("  the first point keeps it", pts("a")[1][2], 100)
eq("  the gain stays a gain (Codex review of #588)", G.Changes(NOW).session, 50)
AltStableDB.a.money = 175
G.Note("a", slot + 899)
eq("a later change in the same 15-minute slot: the slot's last value", #pts("a"), 2)
eq("  its gold", pts("a")[2][2], 175)
eq("  and its time", pts("a")[2][1], slot + 899)
AltStableDB.a.money = 200
G.Note("a", slot + 900)
eq("the next slot: a point of its own", #pts("a"), 3)
AltStableDB.a.money = 250
G.Note("a", slot)
eq("never dated before the last point (so into its slot)", #pts("a"), 3)
eq("  its time kept", pts("a")[3][1], slot + 900)
eq("  its gold the new", pts("a")[3][2], 250)

-- A point from before this login is never merged into, even in the same slot.
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 100 }
local start = math.floor(NOW / 900) * 900 + 300
G._test.SetSessionStart(start)
G.Note("a", start - 2000)
AltStableDB.a.money = 150
G.Note("a", start - 60)
AltStableDB.a.money = 400
G.Note("a", start + 60)
eq("a change after login, same slot as the last session's point: a point of its own", #pts("a"), 3)
eq("  the session's change is the whole of it", G.Changes(start + 120).session, 250)

-- A synced alt's point is dated by when its gold changed (moneyAt), else by
-- its record.
reset()
AltStableDB.b = { guid = "b", name = "Bob", money = 70, lastUpdate = NOW - 5 * DAY }
G.Note("b")
eq("no time given, no moneyAt: the record's lastUpdate", pts("b")[1][1], NOW - 5 * DAY)
AltStableDB.b.money, AltStableDB.b.moneyAt, AltStableDB.b.lastUpdate = 90, NOW - 4 * DAY, NOW - DAY
G.Note("b")
eq("  with moneyAt: when the gold changed", pts("b")[2][1], NOW - 4 * DAY)

------------------------------------------------------------
-- Totals and changes
------------------------------------------------------------
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 1000 }
eq("no point at all: no total", G.TotalAt(NOW), nil)
eq("  and no changes", G.Changes(NOW), nil)
G.Note("a", NOW - 10 * DAY)                       -- 1000 ten days ago
AltStableDB.a.money = 3000; G.Note("a", MIDNIGHT - 3600)   -- 3000 last night
AltStableDB.a.money = 3500; G.Note("a", NOW - 7200)        -- 3500 before this login
AltStableDB.a.money = 4200; G.Note("a", NOW - 60)          -- 4200 now
eq("the value at a moment: the last point then", G.ValueAt("a", NOW - 5000), 3500)
eq("  before the first point: the first (held before it was seen)", G.ValueAt("a", NOW - 20 * DAY), 1000)
local ch = G.Changes(NOW)
eq("this session: since this login", ch.session, 700)
eq("today: since local midnight", ch.today, 1200)
eq("no weekly reset from the client: the last 7 days", ch.weekLabel, "Last 7 days")
eq("  against 7 days ago", ch.week, 3200)
C_DateAndTime = { GetSecondsUntilWeeklyReset = function() return 7 * DAY - 2 * 3600 end }
ch = G.Changes(NOW)
eq("the weekly reset 2 hours ago: this week", ch.weekLabel, "This week")
eq("  since it", ch.week, 700)
for label, bad in pairs({ zero = 0, ["over a week"] = 7 * DAY + 1, secret = WoW.secret(5) }) do
    C_DateAndTime.GetSecondsUntilWeeklyReset = function() return bad end
    eq("  a reset the client can't give (" .. label .. "): the last 7 days", G.Changes(NOW).weekLabel,
       "Last 7 days")
end
C_DateAndTime = nil

-- A character first seen now (a new alt, an alt synced from the other
-- account) holds its gold since before: no change.
AltStableDB.n = { guid = "n", name = "Newcomer", money = 500000, lastUpdate = NOW }
G.Note("n")
ch = G.Changes(NOW)
eq("an alt first seen now isn't income: session", ch.session, 700)
eq("  today", ch.today, 1200)
eq("  but it is in the total", G.TotalAt(NOW), 504200)
-- Hidden: in no total, past or present.
AltStableConfig.hiddenCharacters = { n = true }
eq("a hidden character is in no total", G.TotalAt(NOW), 4200)
AltStableConfig.hiddenCharacters = {}
-- #680: nor one on another ruleset, with Show only this ruleset's characters on.
do
    local realCurrent = AltStable.CurrentRuleset
    AltStable.CurrentRuleset = function() return "Normal" end
    AltStableDB.n.ruleset = "PvP"
    AltStableConfig.showRulesetOnly = true
    eq("#680 on: another ruleset's character is in no total", G.TotalAt(NOW), 4200)
    AltStableConfig.showRulesetOnly = nil
    AltStableDB.n.ruleset = nil
    AltStable.CurrentRuleset = realCurrent
end
AltStableConfig.hiddenCharacters = {}
-- Forgotten (no record): gone from every total.
AltStableDB.n = nil
eq("a forgotten character is in no total", G.TotalAt(NOW), 4200)
-- This ruleset's gold only (#600): another ruleset's character is in no total,
-- and its points are still written.
do
    local realCurrent = AltStable.CurrentRuleset
    AltStable.CurrentRuleset = function() return "Normal" end
    AltStableDB.p = { guid = "p", name = "Pvp", money = 90000, lastUpdate = NOW, ruleset = "PvP" }
    eq("another ruleset's character is noted", G.Note("p", NOW - 7200), true)
    eq("  and counted while the scope is off", G.TotalAt(NOW), 94200)
    AltStableConfig.goldRulesetOnly = true
    eq("  in no total with it on", G.TotalAt(NOW), 4200)
    AltStableDB.p.money = 95000
    eq("  its change still makes a point", G.Note("p", NOW), true)
    eq("  and isn't this session's change", G.Changes(NOW).session, ch.session)
    AltStableConfig.goldRulesetOnly = nil
    eq("  off again: back in, with its history", G.TotalAt(NOW), 99200)
    AltStableDB.p = nil
    AltStable.CurrentRuleset = realCurrent
end
-- A loss reads as negative.
AltStableDB.a.money = 3000; G.Note("a", NOW)
eq("a loss this session: negative", G.Changes(NOW).session, -500)

------------------------------------------------------------
-- Thinning
------------------------------------------------------------
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 0 }
local function at(t, m) AltStableDB.a.money = m; G.Note("a", t) end
local old = MIDNIGHT - 20 * DAY
at(MIDNIGHT - 500 * DAY, 1)                         -- before the 400-day cut
at(MIDNIGHT - 450 * DAY, 2)                         -- the last before the cut
at(old + 3600, 10); at(old + 7200, 11); at(old + 10800, 12)   -- one old day, three points
at(old + DAY + 3600, 20)                            -- the next day, one point
at(NOW - 2 * DAY, 30); at(NOW - 2 * DAY + 3600, 31) -- recent: kept as they are
AltStableDB.gone = nil
AltStableGoldHistory.chars.gone = { { NOW, 5 } }
G.Compact(NOW)
local values = {}
for _, p in ipairs(pts("a")) do values[#values + 1] = tostring(p[2]) end
eq("thinned: the last before 400 days, each old day's last, every recent point",
   table.concat(values, ","), "2,12,20,30,31")
eq("a forgotten character's points go", AltStableGoldHistory.chars.gone, nil)
eq("  that day's evening reads its last value", G.ValueAt("a", old + 20 * 3600), 12)

------------------------------------------------------------
-- The hooks
------------------------------------------------------------
reset()
local ME = WoW.player.guid
AltStableDB[ME] = { guid = ME, name = "Me", money = 10, lastUpdate = NOW - 100 }
GetMoney = function() return 990 end
WoW.fire("PLAYER_MONEY")
eq("the money event writes a point", G.ValueAt(ME, NOW), 990)
eq("  dated now, not by the record", pts(ME)[#pts(ME)][1], NOW)
eq("  and stamps when it changed, for the other account", AltStableDB[ME].moneyAt, NOW)
WoW.now = NOW + 50
WoW.fire("PLAYER_MONEY")
eq("  the same gold again: the stamp stays", AltStableDB[ME].moneyAt, NOW)
-- A secret scan cleared the record's gold; the same balance by the event the
-- next day is no change (Codex follow-up on #588).
AltStableDB[ME].money = nil
local nPts = #pts(ME)
WoW.now = NOW + DAY
WoW.fire("PLAYER_MONEY")
eq("  after a secret reading, the same gold: the stamp stays", AltStableDB[ME].moneyAt, NOW)
eq("    and no point", #pts(ME), nPts)
AltStableDB[ME].money = nil
GetMoney = function() return 991 end
WoW.fire("PLAYER_MONEY")
eq("  after a secret reading, new gold: stamped now", AltStableDB[ME].moneyAt, NOW + DAY)
-- The record's own gold, when readable, is what a reading is compared with.
local rec = { money = 5, moneyAt = 77 }
G.StampMoney(ME, rec, 5, NOW + 2 * DAY)
eq("  the record's gold first, not the history's last point", rec.moneyAt, 77)
GetMoney = function() return 990 end
WoW.now = NOW
GetMoney = function() return 0 end

-- A synced record merged in: dated by when its gold changed there, though a
-- logout after midnight stamped the record itself (Codex review of #588).
T.DeserializeFullDB(T.SerializeChar({
    guid = "Player-9-0009", name = "Synced", class = "MAGE", level = 60,
    lastUpdate = MIDNIGHT + 600, moneyAt = MIDNIGHT - 600, money = 4321,
}) .. "\n" .. T.CHAR_SEP, "Peer")
eq("a merged record writes a point", G.ValueAt("Player-9-0009", NOW), 4321)
eq("  dated by its moneyAt, before midnight", pts("Player-9-0009")[1][1], MIDNIGHT - 600)
-- From a peer before #507: no moneyAt, so the one held goes and lastUpdate dates it.
T.DeserializeFullDB(T.SerializeChar({
    guid = "Player-9-0009", name = "Synced", class = "MAGE", level = 60,
    lastUpdate = NOW - 100, money = 5000,
}) .. "\n" .. T.CHAR_SEP, "OldPeer")
eq("  an older peer's record keeps no stale moneyAt", AltStableDB["Player-9-0009"].moneyAt, nil)
eq("  and is dated by its lastUpdate", pts("Player-9-0009")[2][1], NOW - 100)

-- Forgotten.
AltStable.ForgetCharacter("Player-9-0009")
eq("forgetting a character drops its points", AltStableGoldHistory.chars["Player-9-0009"], nil)

-- Login: thinned, then every record noted.
reset()
AltStableDB.z = { guid = "z", name = "Zed", money = 77, lastUpdate = NOW - DAY }
AltStableGoldHistory = { version = 1, chars = { dropped = { { NOW, 1 } } } }
WoW.fire("PLAYER_LOGIN")
eq("at login, every record's gold is noted", G.ValueAt("z", NOW), 77)
eq("  and forgotten characters' points dropped", AltStableGoldHistory.chars.dropped, nil)

------------------------------------------------------------
-- Midnight on the days the clocks change (Codex review of #588)
------------------------------------------------------------
-- A local clock with Toronto's two changes in it (UTC-4 in summer, UTC-5 in
-- winter): date() reads it, time(table) builds it back, as the game's do.
do
    local function timegm(y, m, d, H, M, S)
        y = (m <= 2) and (y - 1) or y
        local era = math.floor(y / 400)
        local yoe = y - era * 400
        local mp = (m + 9) % 12
        local doy = math.floor((153 * mp + 2) / 5) + d - 1
        local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
        return ((era * 146097 + doe - 719468) * 86400) + H * 3600 + M * 60 + S
    end
    local FALL = timegm(2023, 11, 5, 6, 0, 0)     -- 02:00 EDT -> 01:00 EST
    local SPRING = timegm(2024, 3, 10, 7, 0, 0)   -- 02:00 EST -> 03:00 EDT
    local function offset(u) return (u >= FALL and u < SPRING) and -5 * 3600 or -4 * 3600 end
    local realDate, realTime = date, time
    date = function(fmt, t) t = t or WoW.now; return os.date("!" .. (fmt or "%c"), t + offset(t)) end
    time = function(tb)
        if type(tb) ~= "table" then return WoW.now end
        local wall = timegm(tb.year, tb.month, tb.day, tb.hour or 12, tb.min or 0, tb.sec or 0)
        local u = wall - offset(wall)
        return wall - offset(u)
    end

    local t = timegm(2023, 11, 5, 17, 0, 0)        -- 12:00 EST, the day the clocks fell back
    eq("fall back: midnight is 00:00 EDT (04:00 UTC)", G.Midnight(t), timegm(2023, 11, 5, 4, 0, 0))
    t = timegm(2024, 3, 10, 16, 0, 0)              -- 12:00 EDT, the day they sprang forward
    eq("spring forward: midnight is 00:00 EST (05:00 UTC)", G.Midnight(t), timegm(2024, 3, 10, 5, 0, 0))
    t = timegm(2024, 3, 11, 16, 0, 0)
    eq("an ordinary day: 00:00 EDT (04:00 UTC)", G.Midnight(t), timegm(2024, 3, 11, 4, 0, 0))
    -- A gain at 00:30 EDT on the fall day counts as today.
    reset()
    WoW.now = timegm(2023, 11, 5, 17, 0, 0)
    G._test.SetSessionStart(WoW.now - 60)
    AltStableDB.a = { guid = "a", name = "Ann", money = 100 }
    G.Note("a", timegm(2023, 11, 4, 20, 0, 0))     -- the evening before
    AltStableDB.a.money = 600
    G.Note("a", timegm(2023, 11, 5, 4, 30, 0))     -- 00:30 EDT
    eq("  a gain at 00:30 on that day is today's", G.Changes(WoW.now).today, 500)
    -- A midnight the clocks skip comes back after `t` (time() normalises it
    -- forward): the clock reading is used instead, as is a time() with no answer.
    t = timegm(2023, 11, 6, 5, 30, 0)              -- 00:30 EST
    time = function(tb) if type(tb) == "table" then return t + 1800 end return WoW.now end
    eq("a midnight after the moment itself: from the clock reading", G.Midnight(t), t - 1800)
    time = function(tb) if type(tb) == "table" then return nil end return WoW.now end
    eq("  and with no answer", G.Midnight(t), t - 1800)
    date, time = realDate, realTime
    WoW.now = NOW
end

------------------------------------------------------------
-- The tooltip lines
------------------------------------------------------------
local function lines()
    local out = {}
    local tt = {
        AddLine = function(_, t) out[#out + 1] = { t } end,
        AddDoubleLine = function(_, l, r, lr, lg, lb, rr, rg, rb) out[#out + 1] = { l, r, rr, rg, rb } end,
    }
    local totals, rows = AltStable.GoldTooltipRows()
    AltStable.AddGoldTooltipLines(tt, totals, rows)
    return out
end
local function find(out, label)
    for _, l in ipairs(out) do if l[1] == label then return l end end
end
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 100 }
check("no history: no change lines", find(lines(), "This session") == nil)
G.Note("a", NOW - 7200)
AltStableDB.a.money = 350; G.Note("a", NOW - 60)
local out = lines()
eq("the total first", out[1][1], "Gold on all characters")
eq("then this session", out[2][1], "This session")
eq("  a gain, signed", out[2][2], "+m250")
check("  in green", out[2][4] == 1 and out[2][3] < 1)
eq("today", out[3][1], "Today")
eq("the week, labelled as it was measured", out[4][1], "Last 7 days")
AltStableDB.a.money = 50; G.Note("a", NOW)
out = lines()
eq("a loss: minus sign", out[2][2], "\226\136\146m50")
check("  in red", out[2][3] == 1 and out[2][4] < 1)
G._test.SetSessionStart(NOW + 1)
eq("no change: 0", lines()[2][2], "0")

-- Off (Options, Gold history): no change lines, no chart; still recorded.
AltStableConfig.goldHistory = false
check("off: no change lines", find(lines(), "This session") == nil)
check("  the total still shows", find(lines(), "Gold on all characters") ~= nil)
AltStableDB.a.money = 75
check("  and the history is still written", G.Note("a", NOW + 5))
AltStableConfig.goldHistory = nil
check("unset is on", AltStable.GoldHistoryShown())
AltStableConfig.goldHistory = true
check("  and so is true", AltStable.GoldHistoryShown())
AltStableConfig.goldHistory = nil

------------------------------------------------------------
-- The chart's days (#507, part 2)
------------------------------------------------------------
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 100 }
G.Note("a", MIDNIGHT - 5 * DAY + 3600)             -- 100, five days ago
AltStableDB.a.money = 300; G.Note("a", MIDNIGHT - 2 * DAY + 3600)
AltStableDB.a.money = 280; G.Note("a", MIDNIGHT - 2 * DAY + 7200)   -- that day's last
AltStableDB.a.money = 250; G.Note("a", NOW - 60)
local s = G.Series(30, 1, NOW)
eq("30 days", s.count, 30)
eq("  today's is the total now", s.values[30], 250)
eq("  yesterday's is its close", s.values[29], 280)
eq("  two days ago: that day's last point", s.values[28], 280)
eq("  three days ago: before the gain", s.values[27], 100)
eq("  five days ago, the first point's day: known", s.values[25], 100)
eq("  six days ago, before any point: none", s.values[24], nil)
eq("  how many days are known", s.known, 6)
eq("  the lowest", s.low, 100)
eq("  the highest", s.high, 280)
-- The lowest needn't be the oldest.
AltStableDB.a.money = 40; G.Note("a", NOW - 30)
eq("a fall today: the lowest", G.Series(30, 1, NOW).low, 40)
AltStableDB.a.money = 250; G.Note("a", NOW - 20)
-- A character the totals don't count doesn't start the chart earlier.
AltStableDB.h = { guid = "h", name = "Hid", money = 9 }
G.Note("h", MIDNIGHT - 20 * DAY)
AltStableConfig.hiddenCharacters = { h = true }
eq("a hidden character's older point starts nothing", G.Series(30, 1, NOW).values[24], nil)
AltStableConfig.hiddenCharacters = {}
eq("  counted, it starts the chart", G.Series(30, 1, NOW).values[11], 109)
AltStableDB.h = nil
-- The year: a point every 7 days, the last today.
s = G.Series(53, 7, NOW)
eq("the year: 53 weeks", s.count, 53)
eq("  the last is today", s.values[53], 250)
eq("  a week ago, before the history: none", s.values[52], nil)
eq("  known", s.known, 1)
s = G.Series(3, 2, NOW)
eq("a step of 2: four days ago", s.values[1], 100)
eq("  two days ago", s.values[2], 280)
-- No history at all.
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 100 }
eq("no history: nothing known", G.Series(30, 1, NOW).known, 0)

------------------------------------------------------------
-- The chart's geometry
------------------------------------------------------------
local P = AltStable.GoldChartPoints
local g = P({ count = 3, values = { nil, 10, 20 }, low = 10, high = 20, known = 2 }, 200, 44, 3)
eq("a day not known leaves its place: two points", #g, 2)
eq("  the middle day at the middle", g[1][1], 100)
eq("  the lowest on the floor's padding", g[1][2], 3)
eq("  today at the right edge", g[2][1], 200)
eq("  the highest under the top's padding", g[2][2], 41)
g = P({ count = 2, values = { 5, 5 }, low = 5, high = 5, known = 2 }, 200, 44, 3)
eq("flat: in the middle", g[1][2], 22)
eq("one day known: no line", #P({ count = 2, values = { nil, 5 }, low = 5, high = 5, known = 1 }, 200, 44, 3), 0)

------------------------------------------------------------
-- The chart in a tooltip
------------------------------------------------------------
WoW.Methods.CreateLine = function(w, name)
    local l = WoW.addRegion(w, WoW.newWidget("Line", w, name))
    l.SetStartPoint = function(self, _, _, x, y) self._from = { x, y } end
    l.SetEndPoint = function(self, _, _, x, y) self._to = { x, y } end
    return l
end
local inserted = {}
GameTooltip_InsertFrame = function(tt, f, pad)
    inserted[#inserted + 1] = { tt = tt, f = f, pad = pad }
    tt:AddLine(" ")
    f:Show()
end
local function chartTip(shift)
    local tt = WoW.makeFrame("GameTooltip")
    WoW.keys.shift = shift
    local totals, rows = AltStable.GoldTooltipRows()
    AltStable.AddGoldTooltipLines(tt, totals, rows)
    WoW.keys.shift = nil
    return tt
end
local function lineIndex(tt, text)
    for i, l in ipairs(tt._lines or {}) do if l == text then return i end end
end
-- The whole-gold formatter, as RowRenderer's: the caption must not use it.
AltStable.FormatMoneyShort = function(c) return "s" .. math.floor(c / 10000) end
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 100 }
G.Note("a", MIDNIGHT - 3 * DAY)
AltStableDB.a.money = 400; G.Note("a", NOW - 60)
local tt = chartTip(false)
eq("the chart goes in the tooltip", #inserted, 1)
eq("  in a frame of that tooltip", inserted[1].f:GetParent(), tt)
check("  shown", inserted[1].f:IsShown())
local cap = lineIndex(tt, "Last 30 days")
check("its caption: the last 30 days", cap ~= nil)
check("  after the change lines", cap and cap > lineIndex(tt, "Last 7 days"))
eq("  with the lowest and highest, to the copper", tt._linesRight[cap], "m100 \226\128\147 m400")
check("  and the Shift hint", lineIndex(tt, "Shift: the last year") ~= nil)
check("  every gold readable: no last-known note",
      not table.concat(tt._lines, "\n"):find("last known", 1, true))
local f = inserted[1].f
local shown = 0
for _, l in ipairs(f.lines) do if l:IsShown() then shown = shown + 1 end end
eq("  4 days known: 3 segments", shown, 3)
eq("  the last ends at today, the right edge", f.lines[3]._to[1], 200)
eq("    at the top", f.lines[3]._to[2], 41)
eq("  the first starts on the floor", f.lines[1]._from[2], 3)
eq("    at the first known day, 3 days ago", f.lines[1]._from[1], 26 / 29 * 200)
check("  each starts where the one before ends", f.lines[2]._from[1] == f.lines[1]._to[1]
      and f.lines[2]._from[2] == f.lines[1]._to[2])
-- Shift: the year.
tt = chartTip(true)
check("with Shift, one week known: no year caption", lineIndex(tt, "Last year, by week") == nil)
eq("  and no chart", #inserted, 1)
AltStableDB.a.money = 50; G.Note("a", MIDNIGHT - 9 * DAY)
AltStableGoldHistory.chars.a = { { MIDNIGHT - 9 * DAY, 50 }, { MIDNIGHT - 3 * DAY, 100 }, { NOW - 60, 400 } }
AltStableDB.a.money = 400
tt = chartTip(true)
check("  two weeks known: the year's caption", lineIndex(tt, "Last year, by week") ~= nil)
check("  no Shift hint", lineIndex(tt, "Shift: the last year") == nil)
eq("  and its chart", #inserted, 2)
-- Fewer lines the next time: the extra ones hide.
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 100 }
AltStableGoldHistory = { version = 1, chars = { a = { { MIDNIGHT - DAY, 100 }, { NOW - 60, 400 } } } }
AltStableDB.a.money = 400
local tt2 = WoW.makeFrame("GameTooltip")
AltStable.AddGoldChart(tt2, false)
AltStable.AddGoldChart(tt2, false)   -- the same frame again
local cf = inserted[#inserted].f
AltStableGoldHistory.chars.a = { { MIDNIGHT - 3 * DAY, 100 }, { NOW - 60, 400 } }
AltStable.AddGoldChart(tt2, false)
eq("one frame per tooltip", inserted[#inserted].f, cf)
shown = 0
for _, l in ipairs(cf.lines) do if l:IsShown() then shown = shown + 1 end end
eq("  3 segments", shown, 3)
AltStableGoldHistory.chars.a = { { MIDNIGHT - DAY, 100 }, { NOW - 60, 400 } }
AltStable.AddGoldChart(tt2, false)
shown = 0
for _, l in ipairs(cf.lines) do if l:IsShown() then shown = shown + 1 end end
eq("  then 1: the others hide", shown, 1)
-- A tooltip that can't make room: the caption, no frame.
local n = #inserted
local plain = WoW.makeFrame("GameTooltip"); plain.GetLeftLine = false   -- the kit gives every tooltip one
check("a tooltip without room-making: still captioned", AltStable.AddGoldChart(plain, false))
eq("  and no frame inserted", #inserted, n)
-- Off: no chart either.
AltStableConfig.goldHistory = false
n = #inserted
tt = chartTip(false)
eq("off: no chart", #inserted, n)
check("  no caption", lineIndex(tt, "Last 30 days") == nil)
AltStableConfig.goldHistory = nil
-- A character whose gold can't be read now: in the chart at its last known
-- gold, not in the headline, and the chart says so (Codex review of #602).
local NOTE1 = "The chart counts the last known gold of 1 character whose gold can't be read now."
AltStableDB.b = { guid = "b", name = "Bea", money = 2000 }
G.Note("b", MIDNIGHT - 3 * DAY)
eq("gold readable: nothing carried", G.Carried(), 0)
AltStableDB.b.money = nil
eq("a secret reading: carried", G.Carried(), 1)
tt = WoW.makeFrame("GameTooltip")
AltStable.AddGoldChart(tt, false)
check("  the chart says so", lineIndex(tt, NOTE1) ~= nil)
AltStableConfig.hiddenCharacters = { b = true }
eq("  hidden: not counted, not carried", G.Carried(), 0)
AltStableConfig.hiddenCharacters = {}
AltStableDB.c = { guid = "c", name = "Cy" }
eq("  unreadable with no history: not carried", G.Carried(), 1)
AltStableDB.b, AltStableDB.c = nil, nil
-- GameTooltip is shared: since the chart was last anchored to one of its
-- lines, the tooltip showed a secret there, and the client gives the chart's
-- size as secret while its anchoring is. Blizzard's insert reads the height
-- before adding its rows (line 208: it threw, CurseForge, 2026-12-06) and the
-- width after anchoring it (Codex review of #625). The insert below does
-- what Blizzard's does, in its order.
do
    local secretTip = WoW.makeFrame("GameTooltip")
    AltStable.AddGoldChart(secretTip, false)
    local sf = inserted[#inserted].f
    local realInsert = GameTooltip_InsertFrame
    GameTooltip_InsertFrame = function(t, fr, pad)
        local needed = fr:GetHeight() + pad          -- line 208
        t:AddLine(" ")                               -- the blank rows
        fr:SetParent(t); fr:ClearAllPoints(); fr:SetPoint("TOPLEFT", t, "TOPLEFT", 0, 0)
        if (t:GetMinimumWidth() or 0) < fr:GetWidth() then end   -- after anchoring; the kit's minimum is nil
        return realInsert(t, fr, pad), needed
    end
    local function captionFollows(t)
        local i = lineIndex(t, "Last 30 days")
        return i ~= nil and t._lines[i - 1] ~= " "
    end
    -- The frame's geometry secret, before anchoring and after: the kit's
    -- GetWidth and GetHeight give secrets for it.
    local M = WoW.Methods
    local baseW, baseH = M.GetWidth, M.GetHeight
    M.GetWidth = function(w) if w == sf then return WoW.secret(200) end return baseW(w) end
    M.GetHeight = function(w) if w == sf then return WoW.secret(44) end return baseH(w) end
    secretTip:ClearLines()
    local before = #inserted
    local ok, err = pcall(AltStable.AddGoldChart, secretTip, false)
    check("the chart's size secret, before and after anchoring: no error", ok, tostring(err))
    eq("  the chart drawn", #inserted, before + 1)
    check("  shown", sf:IsShown())
    M.GetWidth, M.GetHeight = baseW, baseH
    -- The insert failing anyway: no line, the caption, no error.
    GameTooltip_InsertFrame = function(_, fr)
        fr:Show()   -- shown from the last tooltip, or by the insert before it threw
        error("attempt to perform arithmetic on a secret number value")
    end
    secretTip:ClearLines()
    ok, err = pcall(AltStable.AddGoldChart, secretTip, false)
    check("the insert failing: no error", ok, tostring(err))
    check("  its frame hidden", not sf:IsShown())
    check("  the caption still there", lineIndex(secretTip, "Last 30 days") ~= nil)
    -- The tooltip's own values the insert reads (its minimum width after the
    -- rows, a line's height): read first, so a secret there stops it before
    -- any row; the caption follows the lines before it (Codex review of #624).
    GameTooltip_InsertFrame = function(t, fr, pad)
        local _ = (t:GetLeftLine(2) and t:GetLeftLine(2):GetLineHeight() or 0) + fr:GetHeight()
        t:AddLine(" ")
        local _ = (t:GetMinimumWidth() or 0) + fr:GetWidth()
        return realInsert(t, fr, pad)
    end
    local baseMin = secretTip.GetMinimumWidth
    secretTip.GetMinimumWidth = function() return WoW.secret(200) end
    secretTip:ClearLines()
    ok, err = pcall(AltStable.AddGoldChart, secretTip, false)
    check("the tooltip's minimum width secret: no error", ok, tostring(err))
    check("  no blank rows: the caption follows the line before", captionFollows(secretTip))
    check("  its frame hidden", not sf:IsShown())
    secretTip.GetMinimumWidth = baseMin
    local baseLeft = secretTip.GetLeftLine
    -- The kit's tooltip has no line 2; GameTooltip's template always has.
    secretTip.GetLeftLine = function(t, i)
        if i == 2 then return { GetLineHeight = function() return WoW.secret(12) end } end
        return baseLeft(t, i)
    end
    secretTip:ClearLines()
    ok, err = pcall(AltStable.AddGoldChart, secretTip, false)
    check("line 2's height secret: no error", ok, tostring(err))
    check("  no blank rows either", captionFollows(secretTip))
    secretTip.GetLeftLine = baseLeft
    secretTip:ClearLines()
    before = #inserted
    AltStable.AddGoldChart(secretTip, false)
    eq("all plain again: the chart drawn", #inserted, before + 1)
end
GameTooltip_InsertFrame = nil

------------------------------------------------------------
-- Shift with our gold tooltip open: built again (#507)
------------------------------------------------------------
local owner, other = WoW.makeFrame("Button"), WoW.makeFrame("Button")
local rebuilt = 0
GameTooltip:SetOwner(owner, "ANCHOR_TOP"); GameTooltip:Show()
AltStable.NoteGoldTooltip(owner, function() rebuilt = rebuilt + 1 end)
WoW.fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
eq("Shift down over ours: built again", rebuilt, 1)
WoW.fire("MODIFIER_STATE_CHANGED", "RSHIFT", 0)
eq("  and up", rebuilt, 2)
WoW.fire("MODIFIER_STATE_CHANGED", "LCTRL", 1)
eq("  not for Ctrl", rebuilt, 2)
GameTooltip:SetOwner(other, "ANCHOR_TOP")
WoW.fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
eq("  not once the tooltip is someone else's", rebuilt, 2)
GameTooltip:SetOwner(owner, "ANCHOR_TOP")
WoW.tooltipShown = false   -- hidden, the owner still set
WoW.fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
eq("  not once it hides", rebuilt, 2)
GameTooltip:Hide()
-- ShowGoldTooltip notes itself, with its anchor.
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 100 }
local anchorAt
local realSetOwner = GameTooltip.SetOwner
GameTooltip.SetOwner = function(self, o, anchor, ...) anchorAt = anchor; return realSetOwner(self, o, anchor, ...) end
AltStable.ShowGoldTooltip(owner, "ANCHOR_TOP")
eq("the gold tooltip is shown for its owner", GameTooltip:GetOwner(), owner)
eq("  where it was asked", anchorAt, "ANCHOR_TOP")
AltStable.ShowGoldTooltip(owner)
eq("  by default above-right, as on the bags", anchorAt, "ANCHOR_TOPRIGHT")
AltStable.ShowGoldTooltip(owner, "ANCHOR_TOP")
GameTooltip.SetOwner = realSetOwner
WoW.tooltipLines = {}
WoW.fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
eq("  and Shift builds it again", WoW.tooltipLines[1], "Gold on all characters|m100")
GameTooltip:Hide()

WoW.finish("test_goldhistory", passed, failed)
