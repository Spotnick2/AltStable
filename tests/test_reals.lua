------------------------------------------------------------
-- test_reals.lua - the daily Reals: catalogue, reading, store, sync (#771)
--
-- What has to hold: a boss is only ever "available" when that is known. A
-- session this plugin didn't see, a Real whose flag hasn't come yet, a read
-- that failed and a reset just crossed all give "?", never a false
-- "available"; a claim is never lost within its day; and an echo of our own
-- data is not a change.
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
dofile("Theme.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("Skin.lua")
dofile("Plugins/Instances/AltStableInstances.lua")
local SI = AltStable.RaidsPlugin

local ME, ALT = "Player-1-0000000A", "Player-1-0000000B"
local DAY = 86400
local RESET = 1700000000            -- a daily reset; WoW.now moves around it
local DRAKK, BEAST, REND, EMBER = 83958, 83957, 83956, 83955
local UBRS = { 229, "Blackrock Spire" }

local flags, fail = {}, nil         -- the game's: what is set, how a read fails
C_QuestLog.IsQuestFlaggedCompleted = function(id)
    if fail == "error" then error("not now") end
    if fail == "nil" then return nil end
    if fail == "secret" then return WoW.Secret(true) end
    return flags[id] or false
end
local noReset
C_DateAndTime.GetSecondsUntilDailyReset = function()
    if noReset then return nil end
    return DAY - (WoW.now - RESET) % DAY
end

local R
local function event(name, ...)
    if not R.frame:IsEventRegistered(name) then error("not listening to " .. name) end
    R.frame:GetScript("OnEvent")(R.frame, name, ...)
end
-- The files again: a login or a /reload on whoever WoW.player is.
local function session(start)
    WoW.timers = {}
    dofile("Plugins/Instances/RealsData.lua")
    dofile("Plugins/Instances/Reals.lua")
    R = SI.Reals
    if start ~= false then R.Start() end
end
-- The pending timers set for exactly `delay` seconds, fired once.
local function fire(delay)
    local due = {}
    for _, t in ipairs(WoW.timers) do if t.delay == delay then due[#due + 1] = t end end
    for _, t in ipairs(due) do
        for i, x in ipairs(WoW.timers) do if x == t then table.remove(WoW.timers, i); break end end
        t.fn()
    end
    return #due
end
local function pass(sec) WoW.now = WoW.now + sec end
local function play(guid) WoW.player.guid = guid end
local function record(guid, t)
    AltStableDB[guid] = AltStableDB[guid] or { guid = guid, name = guid, level = 60 }
    AltStableDB[guid].lastUpdate = t or WoW.now
end
-- The logout as the client runs it: Core's stamp, then ours.
local function logout(withPlugin)
    AltStable.TouchCharacter(WoW.player.guid)
    if withPlugin ~= false then event("PLAYER_LOGOUT") end
end
local function gain(n) event("CURRENCY_DISPLAY_UPDATE", 3469, 50, n or 1) end
local function go(where) WoW.instance, WoW.instanceType = where, where and "party" or "none" end
local function state(guid, flag)
    local v = R.Evidence(guid)
    return v and v.state[flag]
end
local function rowOf(key) for _, r in ipairs(R.ROWS) do if r.key == key then return r end end end
local function row(guid, key) return R.Row(rowOf(key), R.Evidence(guid)) end
local function fresh()
    AltStableInstancesDB, AltStableDB = nil, {}
    flags, fail, noReset = {}, nil, nil
    WoW.now = RESET + 3600
    go(nil); play(ME); record(ME)
    session()
end

------------------------------------------------------------
-- The catalogue
------------------------------------------------------------
fresh()
do
    local want = { ubrs = 6, lbrs = 10, brd = 11, scholo = 13, ["strat-living"] = 8, ["strat-undead"] = 7,
                   dme = 5, dmw = 5, dmn = 3, ["sunken-temple"] = 6, blackmaw = 7, shapers = 10 }
    local bosses, reals, seen, encs, dup, nflags = 0, 0, {}, {}, nil, 0
    for _, r in ipairs(R.ROWS) do
        eq("row total: " .. r.key, r.max, want[r.key])
        reals = reals + r.max
        for _, f in ipairs(r.flags) do
            nflags = nflags + 1
            if seen[f] then dup = f end
            seen[f] = true
        end
        local own = 0
        for _, b in ipairs(r.bosses) do
            bosses = bosses + 1
            if encs[b.enc] then dup = b.enc end
            encs[b.enc] = true
            if not b.flag then own = own + 1 end
        end
        eq("  every boss has a flag, its own or the group's", own, #(r.group or {}))
    end
    eq("12 rows", #R.ROWS, 12)
    eq("83 bosses", bosses, 83)
    eq("91 Reals", reals, 91)
    eq("83 flags", nflags, 83)
    eq("  none twice", dup, nil)
end

------------------------------------------------------------
-- The character playing
------------------------------------------------------------
do
    local t = R.Totals(R.Evidence(ME))
    eq("nothing done: every Real is left", t.left, 91)
    eq("  in every dungeon", t.rowsLeft, 12)
    eq("  and nothing is unknown", t.unknown + t.rowsUnknown, 0)

    -- Done before the addon was there: the flag says it all the same.
    flags[DRAKK] = true
    session()
    eq("a boss done before the login is known", state(ME, DRAKK), "got")
    eq("  Upper Spire 6 -> 3", row(ME, "ubrs").left, 3)

    -- Money moved Core's stamp on: the character playing stays known.
    pass(600)
    AltStable.TouchCharacter(ME)
    eq("a newer Last Online doesn't unsettle the character playing", state(ME, BEAST), "open")
end

-- The loot. The currency comes first, the flag a moment later.
fresh()
do
    go(UBRS)
    gain()
    eq("a Real looted: Upper Spire is unknown at once", state(ME, BEAST), nil)
    eq("  Lower Spire too, the same map", row(ME, "lbrs").unknown, 10)
    eq("  no other dungeon", row(ME, "brd").left, 11)
    eq("a read before the flag comes", fire(2), 1)
    eq("  calls nothing available", state(ME, BEAST), nil)
    flags[BEAST] = true
    eq("the next one, with the flag", fire(5), 1)
    eq("  names the boss", state(ME, BEAST), "got")
    eq("  and brings the others back", state(ME, REND), "open")
    eq("  Upper Spire 5 of 6", row(ME, "ubrs").left, 5)
    eq("  the last try is off", fire(15), 0)

    -- Two bosses looted seconds apart, the second flag late.
    gain(); gain()
    flags[REND] = true
    fire(2)
    eq("two Reals, one flag so far: still unknown", state(ME, EMBER), nil)
    flags[EMBER] = true
    fire(5)
    eq("  both flags: known", state(ME, DRAKK), "open")
    eq("  and both claimed", row(ME, "ubrs").left, 3)

    gain(-20)
    eq("Reals spent change nothing", state(ME, DRAKK), "open")
    event("CURRENCY_DISPLAY_UPDATE", 3402, 5, 5)
    event("CURRENCY_DISPLAY_UPDATE", WoW.Secret(3469), 5, 5)
    eq("  nor another currency, nor one that can't be read", state(ME, DRAKK), "open")

    -- The flag never comes: "?" until the character leaves the dungeon.
    gain(); fire(2); fire(5); fire(15)
    eq("a Real with no flag: unknown", state(ME, DRAKK), nil)
    go(nil)
    event("PLAYER_ENTERING_WORLD", false, false)
    fire(2)
    eq("  out of the dungeon too", state(ME, DRAKK), nil)
    session()
    eq("  and after a /reload", state(ME, DRAKK), nil)
    eq("  the other dungeons are known", row(ME, "brd").left, 11)
    pass(R.OWED_MAX)
    eq("  a minute on, it wasn't a boss's", fire(61), 1)
    eq("  and the flags are taken as they read", state(ME, DRAKK), "open")
    check("  nothing is left pending", not AltStableInstancesDB.reals[ME].owed)

    -- Out at once, the flag late: it settles there.
    go(UBRS); gain(); go(nil)
    event("PLAYER_ENTERING_WORLD", false, false)
    fire(2)
    eq("portalled out at once: unknown", state(ME, DRAKK), nil)
    flags[DRAKK] = true
    fire(5)
    eq("  then claimed, once the flag shows", state(ME, DRAKK), "got")
end

-- The first scan failed with a boss already done: its flag isn't the new one.
fresh()
AltStableInstancesDB = nil
flags[BEAST] = true
fail = "error"
session()
fail = nil
do
    go(UBRS); gain()                       -- Rend, whose flag is late
    fire(2)
    eq("an older claim doesn't settle a gain with no baseline", state(ME, REND), nil)
    eq("  the claim itself shows", state(ME, BEAST), "got")
    gain()
    fire(2)
    eq("  nor two gains", state(ME, REND), nil)
    flags[REND], flags[EMBER] = true, true
    pass(R.OWED_MAX)
    fire(61)
    eq("  the time does", state(ME, DRAKK), "open")
    eq("  with the flags as they are", state(ME, REND), "got")
end

-- What a pending gain has to outlive.
fresh()
do
    go(UBRS); gain(); gain()
    flags[REND] = true
    fire(2); fire(5)
    eq("one flag of two: pending through the change it brought", state(ME, DRAKK), nil)
    -- A /reload: a peer's line comes before the first read.
    session(false)
    R.Deserialize(ME, ("v1|s=%d|r=%d|g=83956,83957|o=83955,83958"):format(WoW.now + 50, RESET + DAY))
    R.Start()
    eq("  a peer's line doesn't settle it: the game's own flags do", state(ME, EMBER), nil)
    gain()
    session(false)
    R.Deserialize(ME, ("v1|s=%d|r=%d|g=83956|o=83955,83957,83958"):format(WoW.now + 60, RESET + DAY))
    flags = { [REND] = true }
    R.Start()
    eq("  nor loses it", state(ME, DRAKK), nil)
end
fresh()
do
    WoW.now = RESET + DAY - 5
    R.Read()
    go(UBRS); gain()
    R.OWED_MAX = 1e6                        -- only the reset ends it here
    WoW.now = RESET + DAY + R.SETTLE + 1
    R.Read()
    eq("a gain of the day before says nothing about the new day", state(ME, DRAKK), "open")
end

-- Logged out in the second after the loot.
fresh()
do
    go(UBRS)
    gain()
    flags[DRAKK] = true
    logout()
    play(ALT); record(ALT); session()
    eq("looted, then logged out at once: unknown, not available", state(ME, DRAKK), nil)
    eq("  the other dungeons still known", row(ME, "brd").left, 11)
end

-- Reads that fail.
for _, how in ipairs({ "error", "nil", "secret" }) do
    fresh()
    flags[DRAKK] = true
    fail = how
    check("a read that fails (" .. how .. ") is not settled", R.Read() == false)
    eq("  and what was known stays", state(ME, DRAKK), "open")
    session()
    eq("  a login where it fails has nothing to trust", state(ME, BEAST), nil)
    fail = nil
    check("  it is tried again", fire(5) >= 1)
    eq("  and then known", state(ME, DRAKK), "got")
end
fresh()
fail = "error"
session()
fire(5); fire(15); fire(61)
fail = nil
event("PLAYER_ENTERING_WORLD", false, false)
fire(2)
eq("a login whose tries all failed: read at the next loading screen", state(ME, DRAKK), "open")
session(false)
event("PLAYER_ENTERING_WORLD", true, false)
eq("  the login's own loading screen reads nothing yet", #WoW.timers, 0)

------------------------------------------------------------
-- The reset
------------------------------------------------------------
fresh()
do
    flags[DRAKK] = true
    R.Read()
    -- The last second of the day.
    WoW.now = RESET + DAY - 1
    R.Read()
    eq("a read in the day's last second is still that day's", state(ME, DRAKK), "got")

    -- The countdown has rolled over, the old flags are still set.
    WoW.now = RESET + DAY + 1
    check("just after the reset nothing is read", R.Read() == false)
    eq("  the character playing is unknown", state(ME, DRAKK), nil)
    eq("  every boss, not only the claimed one", R.Totals(R.Evidence(ME)).left, 0)
    flags = {}
    WoW.now = RESET + DAY + R.SETTLE + 1
    check("  after the settle time it is", R.Read())
    eq("  and a claim of yesterday isn't one of today", state(ME, DRAKK), "open")
end

-- Online over the reset, the sheet closed: the model's own timer.
fresh()
do
    flags[DRAKK] = true
    session()
    local wait = DAY - 3600 + R.SETTLE + 1
    flags = { [BEAST] = true }
    pass(wait)
    eq("one timer waits for the reset", fire(wait), 1)
    eq("  it reads the new day", state(ME, BEAST), "got")
    eq("  the old claim is gone", state(ME, DRAKK), "open")
    local held = AltStableInstancesDB.reals[ME]
    check("  as evidence of the new day", held.reset > RESET + DAY * 2 - 5)
    eq("  and is set for the next", fire(DAY), 1)
end

-- A login inside the settle time.
fresh()
do
    WoW.now = RESET + DAY + 20
    session()
    eq("a login just after the reset: nothing to trust yet", state(ME, DRAKK), nil)
    eq("  read at the end of the settle time", fire(R.SETTLE - 20 + 1), 1)
    pass(R.SETTLE)
    R.Read()
    eq("  and then known", state(ME, DRAKK), "open")
end

-- A gain after the reset and before the day's first read, then a logout.
fresh()
do
    go(UBRS)
    WoW.now = RESET + DAY + 30
    gain()
    flags[DRAKK] = true
    logout()
    play(ALT); record(ALT); session()
    eq("looted just after the reset, logged out: unknown", state(ME, DRAKK), nil)
    eq("  the day before's evidence is not read as today's", row(ME, "brd").left, 0)
    eq("  whose Reals are unknown", row(ME, "brd").unknown, 11)
end

-- A session that never managed to read has nothing to vouch for.
fresh()
do
    pass(60); logout()
    fail = "error"
    session()
    pass(600)
    flags[DRAKK] = true                -- done, and never seen
    logout()
    check("a session with no read doesn't extend the evidence", AltStableInstancesDB.reals[ME].stamp < WoW.now)
    fail = nil
    play(ALT); record(ALT); session()
    eq("  so the alt is unknown after it", state(ME, DRAKK), nil)
end

noReset = true
check("no countdown: nothing is read", R.Read() == false)
noReset = nil

------------------------------------------------------------
-- Alts: trusted only while not played since
------------------------------------------------------------
local function altLeft(extra)
    fresh()
    flags[DRAKK] = true
    R.Read()
    pass(60)
    logout()
    if extra then extra() end
    play(ALT); record(ALT); flags = {}; session()
end

altLeft()
eq("an alt logged out: its claim shows", state(ME, DRAKK), "got")
eq("  and the rest is available", row(ME, "ubrs").left, 3)
WoW.now = RESET + DAY + 3600
eq("the next day, not played since: all of it again", row(ME, "ubrs").left, 6)
check("  said to be from the day before", not R.Evidence(ME).today and R.Evidence(ME).trusted)

altLeft(function() pass(600); logout(false) end)
eq("played since with the plugin off: its claim still shows", state(ME, DRAKK), "got")
eq("  but nothing is called available", row(ME, "ubrs").left, 0)
eq("  it is unknown", row(ME, "ubrs").unknown, 3)
WoW.now = RESET + DAY + 3600
eq("  the next day, all of it is", row(ME, "ubrs").unknown, 6)

altLeft(function() WoW.now = WoW.now - 600; logout(false); WoW.now = WoW.now + 600 end)
eq("the same with the clock set back in between", row(ME, "ubrs").unknown, 3)
altLeft(function() AltStableDB[ME].gearReadAt = WoW.now + 5 end)
eq("a later gear reading alone is a sign of play", row(ME, "ubrs").unknown, 3)
altLeft(function() AltStableDB[ME] = nil end)
eq("no core record: nothing to trust it by", row(ME, "ubrs").unknown, 3)
eq("an alt never read has no evidence", R.Evidence("Player-1-NEVER"), nil)
do
    local t = R.Totals(nil)
    eq("  and its totals are all unknown", t.unknown, 91)
    eq("  in all 12 rows", t.rowsUnknown, 12)
end

------------------------------------------------------------
-- The issue's example, on this catalogue's bosses
------------------------------------------------------------
fresh()
do
    flags = { [EMBER] = true, [REND] = true, [BEAST] = true }     -- 3 left of 6
    for _, key in ipairs({ "lbrs", "brd", "scholo", "strat-living", "strat-undead", "dme", "dmw", "dmn" }) do
        for _, f in ipairs(rowOf(key).flags) do flags[f] = true end
    end
    session()
    local before = R.Totals(R.Evidence(ME))
    eq("Upper Spire 3 of 6", row(ME, "ubrs").left, 3)
    eq("  Drakkisath pays them", R.Boss(rowOf("ubrs"), rowOf("ubrs").bosses[4], R.Evidence(ME)), "open")
    go(UBRS); gain(3); flags[DRAKK] = true; fire(2)
    local after = R.Totals(R.Evidence(ME))
    eq("Drakkisath looted: 0 of 6", row(ME, "ubrs").left, 0)
    eq("  three Reals fewer", before.left - after.left, 3)
    eq("  one dungeon fewer", before.rowsLeft - after.rowsLeft, 1)
    R.Read()
    eq("  counted once", R.Totals(R.Evidence(ME)).left, after.left)
end

-- Shaper's crystal bosses: a group until their order is known.
fresh()
do
    local shapers = rowOf("shapers")
    local cinder = shapers.bosses[1]
    eq("none of the four done: each is available", R.Boss(shapers, cinder, R.Evidence(ME)), "open")
    flags[100487] = true
    R.Read()
    eq("one done: which one isn't known", R.Boss(shapers, cinder, R.Evidence(ME)), nil)
    eq("  but the total is", row(ME, "shapers").left, 9)
    eq("  with nothing unknown in it", row(ME, "shapers").unknown, 0)
    for _, f in ipairs(shapers.group) do flags[f] = true end
    R.Read()
    eq("all four done: each is", R.Boss(shapers, cinder, R.Evidence(ME)), "got")
    eq("a boss of an alt never read", R.Boss(shapers, cinder, nil), nil)
end

-- Something left and something unknown in one dungeon.
do
    local v = { state = { [EMBER] = "open", [REND] = "got" } }
    local t = R.Totals(v)
    eq("one boss available is a dungeon with Reals left", t.rowsLeft, 1)
    eq("  the 11 others may have some", t.rowsUnknown, 11)
    v = { state = { [EMBER] = "got", [REND] = "got" } }
    eq("claimed and unknown bosses only: not a dungeon that is done", R.Totals(v).rowsUnknown, 12)
end

------------------------------------------------------------
-- Sync
------------------------------------------------------------
fresh()
flags[DRAKK] = true
R.Read()
local blob = R.Serialize(ME)
do
    local e = R.Parse(blob)
    check("the line reads back", e ~= nil and e.got[DRAKK] and e.open[BEAST])
    eq("  stamped with the Last Online it is sent with", e.stamp, AltStableDB[ME].lastUpdate)
    check("  and fits its line", not blob:find("\n") and #blob < 700, #blob)
    eq("nothing for one never read", R.Serialize("Player-1-NEVER"), "")

    -- Idle time is not covered: only Core's stamp moves ours.
    pass(1200)
    eq("sent again after idling: the same line", R.Serialize(ME), blob)
    AltStable.TouchCharacter(ME)
    eq("  after a change, with the new stamp", R.Parse(R.Serialize(ME)).stamp, WoW.now)
end

local function line(stamp, day, got, open)
    return ("v1|s=%d|r=%d|g=%s|o=%s"):format(stamp, RESET + DAY * (day or 1), got or "", open or "")
end
for name, bad in pairs({
    ["not a string"] = 5, ["empty"] = "", ["another version"] = (line(5):gsub("^v1", "v2")),
    ["no reset"] = "v1|s=5|g=|o=", ["an ID in both"] = line(5, 1, "7", "7"),
    ["an empty item"] = line(5, 1, "7,,8", ""), ["letters"] = line(5, 1, "a", ""),
    ["a reset days ahead"] = line(5, 3, "", "7"), ["cut short"] = blob:sub(1, 30) }) do
    WoW.now = RESET + 3600
    eq("a bad line is refused: " .. name, R.Parse(bad), nil)
end

local function got(guid) local e = AltStableInstancesDB.reals[guid]; return e and e.got or {} end
local function open(guid) local e = AltStableInstancesDB.reals[guid]; return e and e.open or {} end

-- Two PCs' partial readings, in either order.
local A = line(1000, 1, "83958", "83955,83956")     -- Drakkisath done
local B = line(2000, 1, "83957", "83955")           -- The Beast done, Rend not known
local results = {}
for i, order in ipairs({ { A, B }, { B, A } }) do
    fresh()
    eq("the first is news", R.Deserialize(ALT, order[1]), true)
    R.Deserialize(ALT, order[2])
    check("both claims are kept, order " .. i, got(ALT)[DRAKK] and got(ALT)[BEAST])
    check("  the newer one says what is open", open(ALT)[EMBER] and not open(ALT)[REND])
    eq("  repeated: no news", R.Deserialize(ALT, order[1]), nil)
    eq("  nor the other", R.Deserialize(ALT, order[2]), nil)
    results[i] = R.Serialize(ALT)
end
eq("the order makes no difference", results[1], results[2])
fresh()
R.Deserialize(ALT, line(1000, 1, "83958", ""))
R.Deserialize(ALT, line(2000, 1, "", "83955,83958"))
check("a newer line that calls a claimed boss available doesn't reopen it", got(ALT)[DRAKK] and not open(ALT)[DRAKK])
do
    fresh()
    R.Deserialize(ALT, line(1000, 1, "", "83955,83956"))
    eq("a later stamp alone is news", R.Deserialize(ALT, line(1500, 1, "", "83955,83956")), true)
    eq("  the earlier one again isn't", R.Deserialize(ALT, line(1000, 1, "", "83955,83956")), nil)
    eq("  and takes nothing back", AltStableInstancesDB.reals[ALT].stamp, 1500)
    R.Deserialize(ALT, line(1500, 1, "", "83955"))
    check("the same stamp, less known: only what both call open", open(ALT)[EMBER] and not open(ALT)[REND])
    eq("  and the fuller one doesn't bring it back", R.Deserialize(ALT, line(1500, 1, "", "83955,83956")), nil)

    WoW.now = RESET + DAY + 60
    eq("the next day's wins whole", R.Deserialize(ALT, line(1600, 2, "", "83956")), true)
    check("  old claims with it", next(got(ALT)) == nil)
    eq("  and the day before's is refused, claims too", R.Deserialize(ALT, line(9000, 1, "83958", "")), nil)
    check("  nothing of it is left", not got(ALT)[DRAKK])
end

-- An alt on another PC that synced: trusted there too, until it plays unseen.
fresh()
do
    AltStableDB[ALT] = { guid = ALT, name = "Alt", lastUpdate = 1000 }
    R.Deserialize(ALT, line(1000, 1, "83958", "83955"))
    eq("a peer's alt: available where its record matches", state(ALT, EMBER), "open")
    AltStableDB[ALT].lastUpdate = 1200         -- a later record came without our line
    eq("  a later record with no line: unknown", state(ALT, EMBER), nil)
    eq("  its claim stays", state(ALT, DRAKK), "got")
    R.Deserialize(ALT, line(1200, 1, "83958", "83955"))
    eq("  and known again once it comes", state(ALT, EMBER), "open")
    -- Fast clock, idle, sent; then another PC plays it unseen (Codex, plan round 3).
    AltStableDB[ALT].lastUpdate, AltStableDB[ALT].gearReadAt = 1900, 1800
    eq("  an unseen session by a slower clock: unknown", state(ALT, EMBER), nil)
end

-- The character playing knows better than any peer.
fresh()
eq("a line about the character playing is ignored", R.Deserialize(ME, line(WoW.now + 50, 1, "83958", "")), nil)
eq("  nothing claimed by it", state(ME, DRAKK), "open")
-- A newer AltStable's boss, claimed on the other PC today.
fresh()
AltStableInstancesDB.reals[ME].got[99999] = true
flags[DRAKK] = true
R.Read()
check("a claim this version doesn't know survives a read", got(ME)[99999] and got(ME)[DRAKK])
eq("  and is not counted", row(ME, "ubrs").left, 3)

------------------------------------------------------------
-- The plugin's hooks, through Core
------------------------------------------------------------
fresh()
do
    AltStable.plugins = {}
    SI._Bootstrap()
    local p
    for _, x in ipairs(AltStable.plugins) do if x.id == "instances" then p = x end end
    check("registered with its own stamp", p and p.independentStamp == true)
    check("  sends the character's line", p.OnSerialize(ME):find("^v1|s="))
    eq("  takes one", p.OnDeserialize(ALT, A), true)
    p.OnForget(ALT)
    eq("  forgets one", AltStableInstancesDB.reals[ALT], nil)
    p.OnDeserialize(ALT, A)
    p.OnCleanup(ME)
    check("  a cleanup keeps only the one asked", AltStableInstancesDB.reals[ME] and not AltStableInstancesDB.reals[ALT])

    -- Forgotten while the plugin was off.
    p.OnDeserialize(ALT, A)
    AltStableDB[ALT] = nil
    p.DropForgottenOrphans()
    check("an orphan is kept", AltStableInstancesDB.reals[ALT] ~= nil)
    AltStableConfig.forgottenCharacters = { [ALT] = { at = 5000, forgottenAt = 5000, name = "Alt" } }
    p.DropForgottenOrphans()
    eq("  a forgotten character's goes", AltStableInstancesDB.reals[ALT], nil)
    AltStableConfig.forgottenCharacters = { [ALT] = { at = 500, forgottenAt = 500, name = "Alt" } }
    p.OnDeserialize(ALT, A)
    p.DropForgottenOrphans()
    check("  but not one read after the forget", AltStableInstancesDB.reals[ALT] ~= nil)
    AltStableConfig.forgottenCharacters = nil

    AltStableConfig.forgottenCharacters = { [ALT] = { at = 5000, forgottenAt = 5000, name = "Alt" } }
    R.Start()
    eq("  the bootstrap drops a forgotten one too", AltStableInstancesDB.reals[ALT], nil)
    AltStableConfig.forgottenCharacters = nil

    local resets, real = 0, AltStable.ResetPeerWatermarks
    AltStable.ResetPeerWatermarks = function() resets = resets + 1 end
    AltStableInstancesDB = nil
    R.Start()
    eq("nothing held yet: everything is asked for once", resets, 1)
    R.Start()
    eq("  and not again", resets, 1)
    AltStable.ResetPeerWatermarks = real
end

------------------------------------------------------------
-- The TOC
------------------------------------------------------------
do
    local toc = assert(io.open("Plugins/Instances/AltStableInstances.toc", "rb")):read("*a")
    local function at(s) return toc:find(s, 1, true) or 0 end
    check("the TOC loads the data, then the model, after the plugin",
        at("AltStableInstances.lua") > 0 and at("RealsData.lua") > at("AltStableInstances.lua")
        and at("\nReals.lua") > at("RealsData.lua"))
    check("  and saves its table", at("## SavedVariables: AltStableInstancesDB") > 0)
end

WoW.finish("test_reals", passed, failed)
