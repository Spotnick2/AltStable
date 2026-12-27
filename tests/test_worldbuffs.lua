------------------------------------------------------------
-- test_worldbuffs.lua - the World Buffs column's data (WorldBuffs.lua): when a
-- read counts, whose time runs, the sync, the picks and what the cell says.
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

-- One clock for time() and GetTime(); the PC started 600 s before.
local clock, BOOT = 1800000000, 1800000000 - 600
time = function() return clock end
GetTime = function() return clock - BOOT end

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
dofile("Theme.lua")
assert(loadfile("Core.lua"))()
dofile("Played.lua")
dofile("Reputations.lua")
dofile("Config.lua")
dofile("WorldBuffs.lua")
dofile("Columns.lua")
dofile("RowRenderer.lua")
AltStable.SkinRowStripe = function() end   -- Skin.lua's, tested in test_glass
AltStable.EnsureConfigDefaults()

local T, WB = AltStable._test, AltStable.WorldBuffs
local ME = UnitGUID("player")
local RALLY, CHIEF, SONG = 22888, 16609, 15366
local refreshed = 0
AltStable.RefreshSheet = function() refreshed = refreshed + 1 end

local function fire(event, ...) T.WorldBuffFrame:GetScript("OnEvent")(T.WorldBuffFrame, event, ...) end
local function me() return AltStableDB[ME] end
-- A login (or a /reload): a fresh Lua session, `record` as saved.
local function load(record)
    WoW.timers, WoW.combat, WoW.aurasSecret = {}, false, false
    T.ResetWorldBuffs()
    AltStableDB = { [ME] = { guid = ME, name = "Live", class = "MAGE", level = 30, lastUpdate = clock } }
    for k, v in pairs(record or {}) do me()[k] = v end
end
local function enter() fire("PLAYER_ENTERING_WORLD"); clock = clock + 3; WoW.flushTimers() end
local function logout() fire("PLAYER_LOGOUT"); AltStable.TouchCharacter(ME) end
local function saved() return { worldBuffs = me().worldBuffs, lastUpdate = me().lastUpdate } end
local function left(char, id)
    for _, h in ipairs(WB.Held(char) or {}) do if h.id == id then return h.left end end
end

------------------------------------------------------------
-- Reading
------------------------------------------------------------
WoW.auras = {}
load()
eq("never read: unknown", WB.Held(me()), nil)
fire("UNIT_AURA", "player")
eq("nothing is read before the loading screen has settled", me().worldBuffs, nil)
me().lastUpdate = clock - 500
enter()
eq("read, and none: the stamp alone, not unknown", me().worldBuffs, tostring(clock))
eq("  stamps the record, for the next delta", me().lastUpdate, clock)
me().lastUpdate, refreshed = clock - 1, 0
fire("UNIT_AURA", "player")
check("the same again writes nothing", me().lastUpdate == clock - 1 and refreshed == 0)

-- An unrelated buff, then the world buff, then an instant logout: nothing may
-- wait on a timer (Codex on the plan).
WoW.timers = {}
WoW.auras = { [RALLY] = 7200 }
fire("UNIT_AURA", "player")
eq("a buff is on the record the moment it lands", left(me(), RALLY), 7200)
WoW.auras = { [RALLY] = 7200, [CHIEF] = 3600 }
fire("UNIT_AURA", "player")
logout()
eq("  one more right before logging out too", left(me(), CHIEF), 3600)

-- A steady countdown isn't a change; a refresh is.
load(); WoW.auras = { [RALLY] = 3000 }; enter()
local text = me().worldBuffs
clock = clock + 100; WoW.auras[RALLY] = 2900
fire("UNIT_AURA", "player")
eq("a countdown writes nothing", me().worldBuffs, text)
eq("  yet counts", left(me(), RALLY), 2900)
WoW.auras[RALLY] = 7200
fire("UNIT_AURA", "player")
eq("a refresh is read", left(me(), RALLY), 7200)

-- Unreadable is never "none".
WoW.auras = {}
WoW.combat = true; fire("UNIT_AURA", "player")
eq("in combat nothing is read", left(me(), RALLY), 7200)
WoW.combat, WoW.aurasSecret = false, true
fire("UNIT_AURA", "player")
eq("  nor while auras are secret (a boss)", left(me(), RALLY), 7200)
local _, lines = WB.Tooltip(me())
check("  the hover says so", lines[#lines]:find("Can't be read right now", 1, true) ~= nil, lines[#lines])
WoW.aurasSecret = false
fire("ADDON_RESTRICTION_STATE_CHANGED")
eq("  read when the restriction ends: gone", left(me(), RALLY), nil)
WoW.auras, WoW.combat = { [CHIEF] = 3600 }, false
fire("PLAYER_REGEN_ENABLED")
eq("one that landed in the fight is read after it", left(me(), CHIEF), 3600)

-- A read that fails part way is dropped whole, and tried again.
WoW.timers = {}
WoW.auras = { [RALLY] = 7200, [CHIEF] = { expirationTime = WoW.secret(50) } }
fire("UNIT_AURA", "player")
eq("a secret time: the whole read is dropped", left(me(), RALLY), nil)
eq("  the last one stands", left(me(), CHIEF), 3600)
eq("  one retry waits", #WoW.timers, 1)
fire("UNIT_AURA", "player")
eq("  only one", #WoW.timers, 1)
WoW.auras[CHIEF] = 3000
WoW.flushTimers()
eq("  the retry reads both", tostring(left(me(), RALLY)) .. " " .. tostring(left(me(), CHIEF)), "7200 3000")
WoW.auras = { [RALLY] = { expirationTime = 0 } }
fire("UNIT_AURA", "player")
local n = 0
while #WoW.timers > 0 and n < 10 do n = n + 1; WoW.flushTimers() end
eq("a read that keeps failing is given up after three", n, 3)
eq("  keeping the last", left(me(), RALLY), 7200)

-- Two loading screens close together: the first one's timer must not read
-- inside the second.
load(); WoW.auras = {}
fire("PLAYER_ENTERING_WORLD"); fire("PLAYER_LEAVING_WORLD")
WoW.flushTimers()
eq("a timer from before a loading screen reads nothing", me().worldBuffs, nil)
fire("PLAYER_ENTERING_WORLD"); WoW.flushTimers()
check("  the last one's does", me().worldBuffs ~= nil)

-- A copy of the buff under its other spell ID is the same buff, once.
load(); WoW.auras = { [1304452] = 5000, [RALLY] = 100 }; enter()
eq("two copies of one buff: the longest, once", #WB.Held(me()), 1)
eq("  its time", WB.Held(me())[1].left, 5000)

------------------------------------------------------------
-- Whose time runs
------------------------------------------------------------
load(); WoW.auras = { [RALLY] = 3000 }; enter()
clock = clock + 600; logout()
eq("logged out: what is left then", left(me(), RALLY), 2400)
local night = saved()
clock = clock + 86400
-- As another character sees it.
local alt = { guid = "Player-1-2", name = "Alt", worldBuffs = night.worldBuffs, lastUpdate = night.lastUpdate }
eq("the time stops while logged out", left(alt, RALLY), 2400)
_, lines = WB.Tooltip(alt)
check("  and the hover says as of when", lines[#lines]:find("last update, 1d 0h ago", 1, true) ~= nil, lines[#lines])

-- Back the next day, in combat at once: never read, still right.
load(night)
WoW.combat = true
eq("logged in: the night didn't count", left(me(), RALLY), 2400)
AltStable.TouchCharacter(ME)          -- anything, before the first read
local peer = T.DeserializeChar(T.SerializeChar(me()))
peer.guid = "Player-1-3"
eq("  nor for a peer sent the record now", left(peer, RALLY), 2400)
clock = clock + 100
eq("  it runs from the login on", left(me(), RALLY), 2300)
AltStable.TouchCharacter(ME)
peer = T.DeserializeChar(T.SerializeChar(me())); peer.guid = "Player-1-3"
eq("  for a peer, as of the last update", left(peer, RALLY), 2300)
clock = clock + 5000
eq("run out: gone, without a read", left(me(), RALLY), nil)

-- Its end, once read, is written: a peer counts to the last update it got.
load(); WoW.auras = { [RALLY] = 100 }; enter()
clock = clock + 200; WoW.auras = {}
fire("UNIT_AURA", "player")
eq("a buff that ran out: its end is written", me().worldBuffs, tostring(clock))
eq("  and stamped, so peers get it", me().lastUpdate, clock)
me().lastUpdate = clock - 1
fire("UNIT_AURA", "player")
eq("  once", me().lastUpdate, clock - 1)

-- A copy a peer got mid-session, resumed on another installation: the ten
-- minutes played after its stamp count, the time offline doesn't.
local function resume()
    load({ worldBuffs = (clock - 5000) .. ";22888:1200", lastUpdate = clock - 4400 })
    WoW.combat = true
end
resume()
eq("resumed from a mid-session copy: the play after its stamp counts", left(me(), RALLY), 600)
clock = clock + 100
eq("  and runs on", left(me(), RALLY), 500)
AltStable.TouchCharacter(ME)
eq("  still, once moved to this session", left(me(), RALLY), 500)

-- The seconds after a loading screen: a buff there counts, one missing doesn't.
load({ worldBuffs = clock .. ";16609:3000" })
WoW.auras = { [RALLY] = 7200 }
fire("PLAYER_ENTERING_WORLD"); fire("UNIT_AURA", "player")
logout()
eq("one that lands right after a loading screen is saved", left(me(), RALLY), 7200)
eq("  one not back yet stays", left(me(), CHIEF), 3000)
local before = me().worldBuffs
WoW.auras = { [SONG] = 3600 }
fire("UNIT_AURA", "player")
eq("nothing is read once logging out", me().worldBuffs, before)
load({ worldBuffs = clock .. ";1304452:3000" })
WoW.auras = { [RALLY] = 7200 }
fire("PLAYER_ENTERING_WORLD"); fire("UNIT_AURA", "player")
eq("  another copy of a buff replaces it", me().worldBuffs, clock .. ";22888:7200")

-- The PC restarted ten minutes ago, the buff an hour old: it started before
-- GetTime()'s zero.
clock = BOOT + 600
load(); WoW.auras = { [RALLY] = 3600 }; enter()
eq("a buff older than the PC's start reads", left(me(), RALLY), 3600)

------------------------------------------------------------
-- The wire
------------------------------------------------------------
local P = "Player-1-4"
local function record(extra)
    local r = { guid = P, name = "Peer", class = "MAGE", level = 30 }
    for k, v in pairs(extra) do r[k] = v end
    return r
end
local back = T.DeserializeChar(T.SerializeChar(record({ worldBuffs = "1800000000", lastUpdate = 5 })))
eq("none travels as text", back.worldBuffs, "1800000000")
eq("  and reads as none", #WB.Held(back), 0)
eq("  relayed as a number by an older build, too", #WB.Held(record({ worldBuffs = 1800000000 })), 0)
eq("a buff this version doesn't know is left out", #WB.Held(record({ worldBuffs = "10;999999:50", lastUpdate = 10 })), 0)
AltStableDB = { [P] = record({ worldBuffs = "100;22888:7200", lastUpdate = 100 }) }
T.DeserializeFullDB(T.SerializeChar(record({ lastUpdate = 200 })) .. "\n" .. T.CHAR_SEP, "Peer")
eq("a newer record without them is accepted", AltStableDB[P].lastUpdate, 200)
eq("  and the old buffs don't linger", AltStableDB[P].worldBuffs, nil)

------------------------------------------------------------
-- The picks, the cell and the sort
------------------------------------------------------------
local function by(key) for _, b in ipairs(WB.LIST) do if b.key == key then return b end end end
local char = record({ worldBuffs = "100;22888:6720;16609:2700;15366:3600", lastUpdate = 100 })
local function ids() local o = {}; for _, h in ipairs(WB.Held(char)) do o[#o + 1] = h.id end; return table.concat(o, " ") end
eq("the three by default, the longest first", ids(), RALLY .. " " .. CHIEF)
local cell = WB.Text(char)
check("the cell: icon and time each", cell:find("|t 1h 52m  |T", 1, true) ~= nil and cell:find("|t 45m$") ~= nil, cell)
eq("sorted by all the time left", WB.SortValue(char), 9420)
WB.SetPicked(by("songflower"), true)
eq("another picked: shown at once, it was recorded", ids(), RALLY .. " " .. SONG .. " " .. CHIEF)
eq("  three places", WB.Width(), 192)
WB.SetPicked(by("warchief"), false); WB.SetPicked(by("stormwind"), false); WB.SetPicked(by("dragonslayer"), false)
eq("one left: the header's own width", WB.Width(), 90)
WB.SetPicked(by("songflower"), false)
eq("none picked: blank", WB.Text(char), "")
eq("  sorted with the blanks", WB.SortValue(char), nil)
AltStableConfig.worldBuffs = nil
for _, b in ipairs(WB.LIST) do WB.SetPicked(b, true) end
eq("all picked: four places at most", WB.Width(), 256)
char.worldBuffs = "100;22888:7000;16609:3000;15366:3100;22817:3200;22818:3300"
check("  five held: three and the count", select(2, WB.Text(char):gsub("|T", "")) == 3 and WB.Text(char):find("  +2", 1, true) ~= nil, WB.Text(char))
local _, all = WB.Tooltip(char)
eq("  the hover lists all five (and a blank and a note)", #all, 7)
AltStableConfig.worldBuffs = nil

for _, b in ipairs(WB.LIST) do
    check("the key " .. b.key .. " can be synced", b.key:match("^%a+$") ~= nil and #b.key <= 32)
end

-- A row, redrawn from a character with buffs to one never read.
local col
for _, c in ipairs(AltStable.Columns) do if c.field == "worldBuffs" then col = c end end
check("the column is hidden until chosen", col ~= nil and col.defaultHidden == true)
local row = AltStable.CreateRow(nil, 20, { col })
AltStable.RenderRow(row, char, 1, { col })
check("a row shows them", (row.cells[1]:GetText() or ""):find("1h 56m", 1, true) ~= nil, row.cells[1]:GetText())
local tip = row.cellTips[1]
tip:GetScript("OnEnter")(tip)
eq("  its hover", tip.line1, "World buffs")
AltStable.RenderRow(row, record({}), 1, { col })
eq("never read: a dash", row.cells[1]:GetText(), "|cff888888\226\128\148|r")
tip:GetScript("OnEnter")(tip)
eq("  and its hover says so", tip.line1, "World buffs: not read yet")

-- The settings sync carries the picks, and an unticked default with them.
AltStableConfig.syncSettings, AltStableConfig.worldBuffs = true, { warchief = false, songflower = true }
AltStableConfig.prefsStamps = { worldbuffs = 50 }
local line
for _, l in ipairs(AltStable.PrefsSyncLines()) do if l:find(":worldbuffs:", 1, true) then line = l end end
eq("the picks as they travel", line, "==PREFS1==:worldbuffs:50;worldBuffs=songflower:1+warchief:0")
AltStableConfig.worldBuffs, AltStableConfig.prefsStamps = nil, nil
AltStable.ApplyPrefsSyncLine(line)
check("  taken by the other account", WB.Picked(by("songflower")) and not WB.Picked(by("warchief"))
    and WB.Picked(by("dragonslayer")))

WoW.secretBlocked = nil
WoW.finish("test_worldbuffs", passed, failed)
