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
G.Note("a", slot + 899)
eq("a change in the same 15-minute slot: the slot's last value", #pts("a"), 1)
eq("  its gold", pts("a")[1][2], 150)
eq("  and its time", pts("a")[1][1], slot + 899)
AltStableDB.a.money = 200
G.Note("a", slot + 900)
eq("the next slot: a point of its own", #pts("a"), 2)
AltStableDB.a.money = 250
G.Note("a", slot)
eq("never dated before the last point (so into its slot)", #pts("a"), 2)
eq("  its time kept", pts("a")[2][1], slot + 900)
eq("  its gold the new", pts("a")[2][2], 250)

-- A point from before this login is never merged into, even in the same slot.
reset()
AltStableDB.a = { guid = "a", name = "Ann", money = 100 }
local start = math.floor(NOW / 900) * 900 + 300
G._test.SetSessionStart(start)
G.Note("a", start - 60)
AltStableDB.a.money = 400
G.Note("a", start + 60)
eq("a change after login, same slot as the last session's point: two points", #pts("a"), 2)
eq("  the session's change is the whole of it", G.Changes(start + 120).session, 300)

-- A synced alt's point is dated by its record.
reset()
AltStableDB.b = { guid = "b", name = "Bob", money = 70, lastUpdate = NOW - 5 * DAY }
G.Note("b")
eq("no time given: the record's lastUpdate", pts("b")[1][1], NOW - 5 * DAY)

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
-- Forgotten (no record): gone from every total.
AltStableDB.n = nil
eq("a forgotten character is in no total", G.TotalAt(NOW), 4200)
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
GetMoney = function() return 0 end

-- A synced record merged in.
T.DeserializeFullDB(T.SerializeChar({
    guid = "Player-9-0009", name = "Synced", class = "MAGE", level = 60,
    lastUpdate = NOW - 3 * DAY, money = 4321,
}) .. "\n" .. T.CHAR_SEP, "Peer")
eq("a merged record writes a point", G.ValueAt("Player-9-0009", NOW), 4321)
eq("  dated by its lastUpdate", pts("Player-9-0009")[1][1], NOW - 3 * DAY)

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

WoW.finish("test_goldhistory", passed, failed)
