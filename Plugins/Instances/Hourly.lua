------------------------------------------------------------
-- Hourly.lua - how many times each dungeon was entered this hour (#502)
--
-- "Players can now reset and enter each dungeon a maximum of 5 times per hour
-- (was 10)": Blizzard's hotfix notes, 2026-11-20. The game has no count to
-- ask for, so this keeps one. What the notes don't say is taken the cautious
-- way, so a mistake says "wait" too long:
--   * the limit is per game account, not per character;
--   * the hour runs from leaving the dungeon, not from entering it.
-- Raids aren't counted. Runs made on another PC aren't known, and nothing here
-- is synced: the hover calls the count an estimate.
--
-- AltStableConfig.dungeonRuns: { guid, who, map, name, seen, copy, reset }, in
-- the order made. A run counts while the character is in it, then until an
-- hour after `seen`, the last moment it was known to be inside.
------------------------------------------------------------

local SI = AltStable and AltStable.RaidsPlugin
if not SI then return end

local LIMIT, HOUR = 5, 3600

local H = { LIMIT = LIMIT }
SI.Hourly = H

-- This session's: the run the character is in, when this visit to it began,
-- and whether a cast has said which copy it is.
local current, began, settled

local function Runs()
    AltStableConfig = AltStableConfig or {}
    local runs = AltStableConfig.dungeonRuns
    if type(runs) ~= "table" then runs = {}; AltStableConfig.dungeonRuns = runs end
    for i = #runs, 1, -1 do
        if runs[i] ~= current and time() >= runs[i].seen + HOUR then table.remove(runs, i) end
    end
    return runs
end

local function Changed()
    if SI.isActive then SI.RequestRefresh() end
end

local function NewRun(guid, map, name, seen)
    local runs = Runs()
    current = { guid = guid, who = AltStable.API.PlayerFullName(), map = map, name = name, seen = seen }
    runs[#runs + 1] = current
end

-- The newest run of this character in this dungeon it could still be in.
local function Find(guid, map, copy)
    local runs = Runs()
    for i = #runs, 1, -1 do
        local r = runs[i]
        if r.guid == guid and r.map == map and not r.reset and (copy == nil or r.copy == copy) then return r end
    end
end

-- Where the character is now. Right at PLAYER_ENTERING_WORLD, in and out and
-- after a /reload (the porting guide).
function H.World()
    local _, kind = IsInInstance()
    local name, map
    if kind == "party" then
        local _
        name, _, _, _, _, _, _, map = GetInstanceInfo()
    end
    if current and current.map == map then return end
    if current then
        current.seen = time()
        current = nil
        Changed()
    end
    local guid = UnitGUID("player")
    if not (map and name and guid) then return end
    began, settled = time(), false
    -- Back into the same copy, as far as anyone can tell yet: a run back from
    -- the graveyard, a step outside. Its first cast says so if it isn't.
    current = Find(guid, map)
    if not current then NewRun(guid, map, name, began) end
    Changed()
end

-- The copy a cast was made in: Cast-type-server-map-COPY-spell-n. Asked once a
-- visit, and only of a cast made in this dungeon, not one begun outside.
-- Another copy than the run's: the leader reset it, or it's another group's.
function H.Cast(castGUID)
    if not current or settled then return end
    if type(castGUID) ~= "string" or AltStable.API.IsSecretValue(castGUID) then return end
    local kind, _, _, map, copy = strsplit("-", castGUID)
    if kind ~= "Cast" or not copy or tonumber(map) ~= current.map then return end
    settled = true
    if not current.copy then current.copy = copy end
    if current.copy == copy then return end
    local was = current
    current = Find(was.guid, was.map, copy)
    if not current then
        NewRun(was.guid, was.map, was.name, began)
        current.copy = copy
    end
    Changed()
end

-- "%s has been reset.": the next time in is a new copy, cast or no cast.
function H.System(msg)
    local said = _G.INSTANCE_RESET_SUCCESS
    if type(said) ~= "string" or type(msg) ~= "string" or AltStable.API.IsSecretValue(msg) then return end
    local guid = UnitGUID("player")
    for _, r in ipairs(Runs()) do
        if r ~= current and r.guid == guid and msg == said:gsub("%%s", function() return r.name end) then
            r.reset = true
        end
    end
end

------------------------------------------------------------
-- For the footer
------------------------------------------------------------

-- Each dungeon with a run that counts, the fullest first, then by name:
-- { name, n, free = when one of a full dungeon's places comes back, runs = {
-- { who, ends } } }, the runs in the order they stop counting. `ends` is nil
-- for the one the character is in.
function H.Dungeons()
    local byMap, out = {}, {}
    for _, r in ipairs(Runs()) do
        local d = byMap[r.map]
        if not d then
            d = { name = r.name, n = 0, runs = {} }
            byMap[r.map], out[#out + 1] = d, d
        end
        d.n = d.n + 1
        d.runs[d.n] = { who = r.who, ends = r ~= current and r.seen + HOUR or nil }
    end
    for _, d in ipairs(out) do
        table.sort(d.runs, function(a, b) return (a.ends or math.huge) < (b.ends or math.huge) end)
        if d.n >= LIMIT then d.free = d.runs[d.n - LIMIT + 1].ends end
    end
    table.sort(out, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return a.name < b.name
    end)
    return out
end

-- When the next run stops counting, for the tab's timer.
function H.NextEnd()
    local soonest
    for _, r in ipairs(Runs()) do
        if r ~= current and (not soonest or r.seen + HOUR < soonest) then soonest = r.seen + HOUR end
    end
    return soonest
end

local function Clock(t) return date("%H:%M", t) end

-- The fullest dungeon, for the footer line, or nil.
function H.Text(dungeons)
    local d = dungeons[1]
    if not d then return nil end
    return ("|cffffd100%s:|r %d of %d this hour%s"):format(d.name, d.n, LIMIT,
        d.free and (", next at " .. Clock(d.free)) or "")
end

function H.AddTip(tip, dungeons)
    tip:AddLine("Dungeons entered this hour", 1, 1, 1)
    for _, d in ipairs(dungeons) do
        tip:AddDoubleLine(d.name, d.n .. " of " .. LIMIT, 1, 0.82, 0, 1, 0.82, 0)
        for _, r in ipairs(d.runs) do
            tip:AddDoubleLine("  " .. (r.who or "?"), r.ends and ("until " .. Clock(r.ends)) or "inside now",
                0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
        end
    end
    tip:AddLine(("The game allows %d new runs of each dungeon an hour. This is an estimate, from this account's "
        .. "characters on this PC: an hour from leaving."):format(LIMIT), 0.6, 0.6, 0.6, true)
end

------------------------------------------------------------
-- Listening, whether or not the tab is ever opened
------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("PLAYER_LOGOUT")
f:RegisterEvent("CHAT_MSG_SYSTEM")
f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
f:SetScript("OnEvent", function(_, event, a, b)
    if event == "PLAYER_ENTERING_WORLD" then H.World()
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then H.Cast(b)
    elseif event == "CHAT_MSG_SYSTEM" then H.System(a)
    elseif current then current.seen = time() end        -- a logout or a /reload inside
end)
H.frame = f   -- tests
-- Turned on inside a dungeon: that entry is past.
if IsPlayerInWorld and IsPlayerInWorld() then H.World() end
