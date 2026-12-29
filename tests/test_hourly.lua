------------------------------------------------------------
-- test_hourly.lua - the dungeons entered this hour, in the Raids footer (#502)
--
-- What has to hold: a visit is a run unless it can only be the copy left
-- before; a run counts from entering until an hour after leaving; every
-- character of the account and every dungeon count together; five is full, and
-- says when a place comes back; and the footer and its hover show it, on a
-- roster with nothing else to explain too.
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
dofile("Plugins/Instances/Widgets.lua")
dofile("Plugins/Instances/Performance.lua")
WoW.flushTimers()
local SI = AltStable.RaidsPlugin

local RFC, DM = { 389, "Ragefire Chasm" }, { 36, "The Deadmines" }
local H
local function event(name, ...)
    if not H.frame:IsEventRegistered(name) then error("not listening to " .. name) end
    H.frame:GetScript("OnEvent")(H.frame, name, ...)
end
local function pass(sec) WoW.now = WoW.now + sec end
local function go(where, kind)
    WoW.instance, WoW.instanceType = where, where and (kind or "party") or "none"
    event("PLAYER_ENTERING_WORLD", false, false)
end
local function reset(name) event("CHAT_MSG_SYSTEM", INSTANCE_RESET_SUCCESS:format(name or "Ragefire Chasm")) end
local function group(on, leader) WoW.inGroup, WoW.groupLeader = on, leader or false end
-- The file again: a login or a /reload, with the saved tables kept.
local function load(keep)
    if not keep then group(false); WoW.ghost = false; AltStableConfig.dungeonRuns, AltStableConfig.dungeonsFull = nil, nil; WoW.now = 1700000000; WoW.instanceType = "none" end
    WoW.player.guid, WoW.player.name = "Player-1-0000000A", "First Alt"
    WoW.timers = {}      -- the old session's are gone
    dofile("Plugins/Instances/Hourly.lua")
    H = SI.Hourly
end
local function count(where)
    local d = { runs = {} }
    for _, x in ipairs(H.Recent()) do if x.name == where[2] then d.runs[#d.runs + 1] = x end end
    return #d.runs, d
end
local function run(where, sec)      -- a new copy, alone
    reset()
    go(where); pass(sec or 60); go(nil)
end

------------------------------------------------------------
-- What counts
------------------------------------------------------------
load()
eq("nothing entered: nothing to show", H.Text(H.Recent()), nil)
go(RFC)
eq("in a dungeon: a run", count(RFC), 1)
event("PLAYER_ENTERING_WORLD", false, true)
eq("  the world entered again in it: the same run", count(RFC), 1)
pass(7200)
eq("  two hours in, it still counts", count(RFC), 1)
go(nil)
pass(3599)
eq("  and for an hour after leaving", count(RFC), 1)
pass(1)
eq("  then no more", count(RFC), 0)
eq("  and nothing is left saved", #AltStableConfig.dungeonRuns, 0)

-- Alone: a reset is one's own, and announced.
load()
go(RFC); pass(60); go(nil)
pass(100)
go(RFC); pass(60); go(nil)
eq("alone, back in with no reset: one run", count(RFC), 1)
eq("  its hour from the last exit", select(2, count(RFC)).runs[1].ends, 1700000220 + 3600)
event("CHAT_MSG_SYSTEM", "Someone Else has come online.")
event("CHAT_MSG_SYSTEM", WoW.Secret and WoW.Secret("Ragefire Chasm has been reset.") or nil)
event("CHAT_MSG_SYSTEM", " has been reset.")
go(RFC); go(nil)
eq("other lines, one that can't be read, no name: no reset", count(RFC), 1)
reset()
go(RFC); go(nil)
eq("after a reset: a new run", count(RFC), 2)
go(RFC)
eq("  and back into that one: still two", count(RFC), 2)
event("CHAT_MSG_SYSTEM", INSTANCE_RESET_FAILED:format("Ragefire Chasm"))
eq("  a reset asked for while inside changes nothing yet", count(RFC), 2)
go(nil); go(RFC)
eq("  but the next time in is a new run", count(RFC), 3)
go(nil)

load()
go(RFC); go(nil)
ResetInstances()
go(RFC); go(nil)
eq("a reset with no message: a new run", count(RFC), 2)
pass(1799)
go(RFC); go(nil)
eq("just under half an hour outside: the same", count(RFC), 2)
pass(1800)
go(RFC); go(nil)
eq("half an hour outside: the game has dropped it", count(RFC), 3)
load()
go(RFC); pass(1800); go(nil); go(RFC); go(nil)
eq("  half an hour inside hasn't", count(RFC), 1)

load()
go(RFC); go(nil); go(DM); go(nil)
eq("another dungeon is another run", #H.Recent(), 2)
go(RFC); go(DM)
eq("from one straight into the other: both the same as before", #H.Recent(), 2)
check("  the one left is over", select(2, count(RFC)).runs[1].ends ~= nil)
go(nil)
reset("The Deadmines")
go(RFC); go(nil)
eq("a reset is for every dungeon", count(RFC), 2)

-- In a group: only the leader hears of a reset.
load()
group(true, true)
go(RFC); go(nil); go(RFC); go(nil)
eq("the leader, back in with no reset: one run", count(RFC), 1)
group(true, false)
go(RFC); go(nil)
eq("no longer the leader: it may be another copy", count(RFC), 2)
go(RFC); go(nil)
eq("a member, back in: may be another copy each time", count(RFC), 3)
WoW.ghost = false
go(RFC)
WoW.ghost = true
go(nil); go(RFC)
WoW.ghost = false
go(nil)
eq("a member who left as a ghost: back to the same copy", count(RFC), 4)
go(RFC); go(nil)
eq("  once only: the next walk in may be another", count(RFC), 5)
load()
group(true, false)
go(RFC)
WoW.ghost = true
go(nil); go(RFC)
WoW.ghost = false
event("PLAYER_LOGOUT")
load(true)
event("PLAYER_ENTERING_WORLD", true, false)
go(nil)
eq("  nor after logging out inside", count(RFC), 2)
load()
group(true, false)
go(RFC); go(nil)
group(false)
go(RFC); go(nil)
eq("in with a group, then alone: its own copy, another one", count(RFC), 2)
load()
group(true, true)
go(RFC); go(nil)
group(false)
go(RFC); go(nil)
eq("the leader too, once alone", count(RFC), 2)
group(true, true)
go(RFC); go(nil)
eq("  and with a group again", count(RFC), 3)
event("GROUP_LEFT")
go(RFC); go(nil)
eq("disbanded, and another group made: fresh", count(RFC), 4)
load()
group(true, true)
go(DM); go(nil)
go(RFC)
group(false)
event("GROUP_LEFT")
go(nil); go(RFC); go(nil)
eq("the leader disbands inside: still their copy, once alone", count(RFC), 1)
go(DM); go(nil)
eq("  but the one they were outside of is fresh", count(DM), 2)
event("GROUP_LEFT")
go(RFC); go(nil)
eq("  and disbanding outside makes it fresh", count(RFC), 2)
load()
group(true, false)
go(RFC)
group(false)
event("GROUP_LEFT")
go(nil); go(RFC); go(nil)
eq("a member who leaves the group inside: their own copy next", count(RFC), 2)
load()
group(true, false)
go(RFC)
group(false)
event("GROUP_LEFT")
WoW.ghost = true
go(nil); go(RFC)
WoW.ghost = false
eq("  as a ghost too", count(RFC), 2)
go(nil)
load()
group(true, true)
go(RFC)
event("CHAT_MSG_SYSTEM", INSTANCE_RESET_FAILED:format("Ragefire Chasm"))
group(false)
event("GROUP_LEFT")
go(nil); go(RFC); go(nil)
eq("reset asked for inside, then disbanded inside: fresh all the same", count(RFC), 2)

load()
go({ 249, "Onyxia's Lair" }, "raid")
eq("a raid isn't counted", #H.Recent(), 0)
go({ 309, "Zul'Gurub" }, "raid"); go({ 509, "Ruins of Ahn'Qiraj" }, "raid")
eq("  the two small ones are", #H.Recent(), 2)
load()
go({ 489, "Warsong Gulch" }, "pvp")
eq("  nor a battleground", #H.Recent(), 0)

------------------------------------------------------------
-- Another character, a /reload, logging out inside
------------------------------------------------------------
load()
run(RFC)
load(true)
WoW.player.guid, WoW.player.name = "Player-1-0000000B", "Second Alt"
go(RFC); pass(60); go(nil)
local n
n, d = count(RFC)
eq("another character's run counts with the first's", n, 2)
eq("  each under its name", d.runs[1].who .. "," .. d.runs[2].who, "First Alt,Second Alt")
reset()
load(true)
go(RFC)
eq("the second one's reset isn't the first one's", count(RFC), 2)

load()
go(RFC)
pass(1000)
event("PLAYER_LOGOUT")
load(true)
eq("logged out inside: it still counts", count(RFC), 1)
eq("  until an hour after the logout", select(2, count(RFC)).runs[1].ends, 1700001000 + 3600)
go(RFC)
eq("back in it, alone: the same run", count(RFC), 1)
eq("  inside again, so no end", select(2, count(RFC)).runs[1].ends, nil)
load()
group(true, true)
go(RFC)
event("PLAYER_LOGOUT")
load(true)
event("PLAYER_ENTERING_WORLD", true, false)
eq("logged out inside with a group, which may have reset it: a new run (Codex on #769)", count(RFC), 2)
group(false)

-- Leading, with a /reload or a logout between (Codex on #769).
local function closed(login)
    event("PLAYER_LOGOUT")
    load(true)
    event("PLAYER_ENTERING_WORLD", login, not login)
end
for _, inside in ipairs({ true, false }) do
    local where = inside and "inside" or "outside"
    load()
    group(true, true)
    go(RFC)
    if not inside then go(nil) end
    closed(false)
    go(nil); go(RFC); go(nil)
    eq("the leader, a /reload " .. where .. ": back in is the same run", count(RFC), 1)
end
closed(true)
go(RFC); go(nil)
eq("  a logout outside: the group may have reset it", count(RFC), 2)
WoW.ghost = true
go(RFC); go(nil)
closed(true)
go(RFC)
WoW.ghost = false
go(nil)
eq("  as a ghost too", count(RFC), 3)
closed(false); group(false); closed(true); group(true, true)
go(RFC); go(nil)
eq("  a /reload with the group, then a logout alone: not this one", count(RFC), 3)

-- The lead given away and taken back (Codex on #769).
load()
group(true, true)
go(RFC); go(nil)
event("PARTY_LEADER_CHANGED")
go(RFC); go(nil)
eq("the lead changed to this player: the same run", count(RFC), 1)
group(true, false); event("PARTY_LEADER_CHANGED")
group(true, true); event("PARTY_LEADER_CHANGED")
go(RFC); go(nil)
eq("given away and back: the other may have reset it", count(RFC), 2)
go(RFC)
WoW.ghost = true
go(nil)
group(true, false); event("PARTY_LEADER_CHANGED")
group(true, true); event("PARTY_LEADER_CHANGED")
go(RFC)
WoW.ghost = false
eq("  as a ghost too", count(RFC), 3)
group(true, false); event("PARTY_LEADER_CHANGED")
WoW.ghost = true
go(nil); go(RFC)
WoW.ghost = false
eq("given away inside: a ghost's way back is still to it", count(RFC), 3)

load()
group(true, true)
go(RFC)
WoW.ghost = true
go(nil)
WoW.ghost = false
event("PLAYER_UNGHOST")
group(true, false); event("PARTY_LEADER_CHANGED")
go(RFC); go(nil)
eq("a leader's ghost made alive, the lead given away: may be another copy (Codex on #769)", count(RFC), 2)

-- A ghost made alive outside walks in like anyone else.
for _, case in ipairs({ { 29, 1, "just now, as by the way in: the same run" }, { 30, 2, "a while ago: may be another copy" } }) do
    load()
    group(true, false)
    go(RFC)
    WoW.ghost = true
    go(nil)
    WoW.ghost = false
    event("PLAYER_UNGHOST")
    pass(case[1])
    go(RFC); go(nil)
    eq("a member's ghost, alive " .. case[3], count(RFC), case[2])
end

load()
go(RFC)
WoW.ghost = true
go(nil)
WoW.ghost = false
event("PLAYER_UNGHOST")
group(true, false)
go(RFC); go(nil)
eq("alone, a ghost made alive, then in with a group: another copy (Codex on #769)", count(RFC), 2)
group(false)
load()
group(true, true)
go(RFC); go(nil)
event("PLAYER_LOGOUT")
load(true)
go(RFC); go(nil)
eq("turned on after the login, in before the late look: a new run (Codex on #769)", count(RFC), 2)
go(RFC); go(nil)
eq("  the next time in isn't a login", count(RFC), 2)

-- The plugin off at the login and turned on after it (Codex on #769).
load()
group(true, true)
go(RFC); go(nil)
event("PLAYER_LOGOUT")
load(true)
WoW.inWorld = true
WoW.flushTimers()
WoW.inWorld = false
go(RFC); go(nil)
eq("logged out with a group, turned on after the login: a new run", count(RFC), 2)

load()
group(true, true)
go(RFC); go(nil)
event("PLAYER_LOGOUT")
load(true)
WoW.instance, WoW.instanceType, WoW.inWorld = RFC, "party", true
WoW.flushTimers()
WoW.inWorld = false
eq("  turned on inside: a new run too", count(RFC), 2)
go(nil)

-- The late look, around a /reload's event.
for _, first in ipairs({ true, false }) do
    load()
    group(true, true)
    go(RFC); go(nil)
    event("PLAYER_LOGOUT")
    load(true)
    if first then event("PLAYER_ENTERING_WORLD", false, true) end
    WoW.inWorld = first
    WoW.flushTimers()
    WoW.inWorld = false
    if not first then event("PLAYER_ENTERING_WORLD", false, true) end
    go(RFC); go(nil)
    eq("a /reload, the late look " .. (first and "after" or "before") .. " its event: the same run", count(RFC), 1)
end

load()
group(true, true)
go(RFC)
group(true, false); event("PARTY_LEADER_CHANGED")
go(nil)
group(true, true); event("PARTY_LEADER_CHANGED")
go(RFC); go(nil)
eq("the lead given away inside, taken back outside: may be another copy", count(RFC), 2)
load()
group(true, false)
go(RFC); go(nil)
WoW.ghost = true
go(RFC)
WoW.ghost = false
eq("a member who walked out and died outside: may be another copy", count(RFC), 2)
group(false)

local function reload(where)
    event("PLAYER_LOGOUT")
    load(true)
    if where then WoW.instance = where end
    event("PLAYER_ENTERING_WORLD", false, true)
end
load()
group(true, false)
go(RFC)
reload()
eq("a group's member, a /reload inside: the same run", count(RFC), 1)
eq("  with no end", select(2, count(RFC)).runs[1].ends, nil)
WoW.inWorld = true
WoW.flushTimers()
WoW.inWorld = false
eq("  and the late look finds nothing to add", count(RFC), 1)
go(nil)
load(true)
event("PLAYER_ENTERING_WORLD", false, true)
go(RFC)
eq("  a /reload outside doesn't make the next one the same", count(RFC), 2)
event("PLAYER_LOGOUT")
load(true)
WoW.instanceType = "none"
event("PLAYER_ENTERING_WORLD", true, false)
go(RFC)
eq("  nor does a logout inside", count(RFC), 3)
go(nil)
load()
go(RFC)
reload(DM)
eq("a /reload doesn't take one dungeon for another", count(DM), 1)
load()
go(RFC)
event("PLAYER_LOGOUT")
load(true)
WoW.player.guid = "Player-1-0000000B"
go(RFC)
eq("another character logging in there isn't the first one's visit", count(RFC), 2)
load()
WoW.instance, WoW.instanceType, WoW.inWorld = RFC, "party", true
WoW.timers = {}
dofile("Plugins/Instances/Hourly.lua"); H = SI.Hourly
eq("the plugin turned on: nothing at once", count(RFC), 0)
WoW.flushTimers()
WoW.inWorld = false
eq("  inside a dungeon: the run is known", count(RFC), 1)

------------------------------------------------------------
-- Full
------------------------------------------------------------
load()
for i = 1, 3 do run(RFC, 100) end
run(DM, 100)
eq("four, in two dungeons: no time to wait for", H.Text(H.Recent()), "|cffffd100Dungeons this hour:|r 4 of 5")
run(DM, 100)
eq("five in all: full, until the first one's hour is up", H.Recent().free, 1700000100 + 3600)
eq("  the footer says when", H.Text(H.Recent()),
   "|cffffd100Dungeons this hour:|r 5 of 5, next at " .. date("%H:%M", 1700003700))
run(RFC, 100)
eq("six, on a count that was too careful: the second one's hour", H.Recent().free, 1700000200 + 3600)
eq("  the footer says full, not six", H.Text(H.Recent()),
   "|cffffd100Dungeons this hour:|r 5 of 5, next at " .. date("%H:%M", 1700003800))
eq("the timer wakes for the soonest end", H.NextEnd(), 1700000100 + 3600)
load()
go(RFC)
eq("  never for the run being made", H.NextEnd(), nil)

-- Two chat tabs that show system messages, one that doesn't and a whisper's own.
for i, shows in ipairs({ true, false, true, true }) do
    local frame = CreateFrame("Frame", "TestChat" .. i)
    if shows then frame:RegisterEvent("CHAT_MSG_SYSTEM") end
    frame.AddMessage = function(_, m) WoW.chatOut[#WoW.chatOut + 1] = i .. m end
    CHAT_FRAMES[i] = "TestChat" .. i
end
TestChat4.chatType = "WHISPER"

-- The game refusing a new one while fewer were counted.
local NO = TRANSFER_ABORT_TOO_MANY_INSTANCES
load()
event("CHAT_MSG_SYSTEM", "Another line")
event("CHAT_MSG_SYSTEM", WoW.Secret and WoW.Secret(NO) or nil)
eq("other messages, or one that can't be read: nothing", H.Text(H.Recent()), nil)
load()
event("CHAT_MSG_SYSTEM", NO)
eq("refused: full, for an hour at most", H.Text(H.Recent()),
   "|cffffd100Dungeons this hour:|r 5 of 5, next by " .. date("%H:%M", 1700003600))
eq("  the timer wakes for it", H.NextEnd(), 1700003600)
pass(100)
event("CHAT_MSG_SYSTEM", NO)
eq("  refused again: no later", H.Recent().full, 1700003600)
pass(3499)
check("  still, to the last second", H.Recent().full ~= nil)
pass(1)
eq("  then nothing", H.Text(H.Recent()), nil)
load()
run(RFC, 100)
pass(50)
event("CHAT_MSG_SYSTEM", NO)
eq("with one known: free when its hour is up", H.Recent().full, 1700000100 + 3600)
load(true)
eq("  kept over a /reload, for every character", H.Recent().full, 1700000100 + 3600)
reset(); go(RFC)
eq("  until a new one gets in", H.Text(H.Recent()), "|cffffd100Dungeons this hour:|r 2 of 5")
go(nil)
load()
for _ = 1, 5 do run(RFC, 100) end
event("CHAT_MSG_SYSTEM", NO)
WoW.flushTimers()
WoW.chatOut = {}
event("CHAT_MSG_SYSTEM", NO)
eq("five counted: the refusal adds nothing", AltStableConfig.dungeonsFull, nil)
eq("  the chat isn't answered before the game's own line", #WoW.chatOut, 0)
WoW.flushTimers()
eq("  then says when: at the end of the first one's hour, minutes rounded up", table.concat(WoW.chatOut, " / "),
   "1|cff00ccff[AltStable]|r You should be able to enter a new dungeon by " .. date("%H:%M", 1700003700) .. " (in 54 min)."
   .. " / 3|cff00ccff[AltStable]|r You should be able to enter a new dungeon by " .. date("%H:%M", 1700003700) .. " (in 54 min).")
load()
WoW.flushTimers()
WoW.chatOut = {}
event("CHAT_MSG_SYSTEM", "Another line")
WoW.flushTimers()
eq("nothing said for another line", #WoW.chatOut, 0)
event("CHAT_MSG_SYSTEM", NO)
WoW.flushTimers()
eq("refused with none known: within the hour", WoW.chatOut[1],
   "1|cff00ccff[AltStable]|r You should be able to enter a new dungeon by " .. date("%H:%M", 1700003600) .. " (in 60 min).")

------------------------------------------------------------
-- The footer and its hover
------------------------------------------------------------
WoW.flushTimers()
local plugin
for _, p in ipairs(AltStable.plugins or {}) do if p.id == "instances" then plugin = p end end
load()
AltStableDB = { ["Player-1-0000000A"] = { guid = "Player-1-0000000A", name = "First Alt", class = "MAGE", level = 60 } }
local main = CreateFrame("Frame", "AltStableSheet", UIParent)
main:SetSize(900, 600)
plugin.OnActivate(main)
local T = plugin._test
local tip = SI.footerTip
local function hover()
    WoW.tooltipLines = {}
    tip:GetScript("OnEnter")(tip)
    return table.concat(WoW.tooltipLines, " / ")
end
check("no run: the footer says nothing of it", not T.StatsText():find("this hour", 1, true), T.StatsText())
eq("  and has no hover", hover(), "")
tip:GetScript("OnLeave")(tip)
event("CHAT_MSG_SYSTEM", NO)
WoW.flushTimers()
check("refused with none counted: the footer says full", T.StatsText():find("5 of 5, next by", 1, true) ~= nil, T.StatsText())
local said = hover()
check("  the hover says why", said:find("refused a new one: 5 more count", 1, true) ~= nil, said)
tip:GetScript("OnLeave")(tip)
run(RFC)
WoW.flushTimers()
check("a run while the tab is open: the footer shows it",
      T.StatsText():find("Characters tracked:|r 1       |cffffd100Dungeons this hour:|r 1 of 5", 1, true) ~= nil, T.StatsText())
local text = hover()
check("  a hover, with nobody left out to explain", text:find("Dungeons entered this hour", 1, true) ~= nil, text)
check("  no word on who is tracked", not text:find("Characters tracked", 1, true), text)
check("  the dungeon, the character and until when", text:find("Ragefire Chasm  |cffaaaaaaFirst Alt|r", 1, true) ~= nil
      and text:find("until " .. date("%H:%M", 1700000060 + 3600), 1, true) ~= nil, text)
check("  no refusal", not text:find("refused", 1, true), text)
check("  called an estimate", text:find("estimate", 1, true) ~= nil, text)
go(RFC)
WoW.tooltipLines = {}
WoW.flushTimers()
check("back in: still the one run", T.StatsText():find("1 of 5", 1, true) ~= nil, T.StatsText())
check("  redrawn under the resting mouse: inside now",
      table.concat(WoW.tooltipLines, " / "):find("inside now", 1, true) ~= nil, table.concat(WoW.tooltipLines, " / "))
go(nil); reset(); go(RFC)
WoW.flushTimers()
check("a new copy: two", T.StatsText():find("2 of 5", 1, true) ~= nil, T.StatsText())
tip:GetScript("OnLeave")(tip)
AltStableDB["Player-2"] = { guid = "Player-2", name = "Low Alt", class = "MAGE", level = 10 }
T.Refresh()
text = hover()
check("with someone left out: both, in one hover", text:find("at level 60", 1, true) ~= nil
      and text:find("Dungeons entered", 1, true) ~= nil, text)
tip:GetScript("OnLeave")(tip)
SI.SetView("performance")
eq("the Performance view's footer has neither", hover(), "")
tip:GetScript("OnLeave")(tip)
SI.SetView("lockouts")
go(nil)
T.Refresh()
check("a run's end wakes the tab", SI._expiryTimer ~= nil)
pass(3600)
T.Refresh()
check("  and then it is gone", not T.StatsText():find("this hour", 1, true), T.StatsText())

local toc = assert(io.open("Plugins/Instances/AltStableInstances.toc", "rb")):read("*a")
check("the TOC loads it after the plugin", (toc:find("Hourly.lua", 1, true) or 0) > toc:find("AltStableInstances.lua", 1, true))

WoW.finish("test_hourly", passed, failed)
