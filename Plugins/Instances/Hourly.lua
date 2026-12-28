------------------------------------------------------------
-- Hourly.lua - how many dungeons were entered this hour (#502)
--
-- "Players can now reset and enter each dungeon a maximum of 5 times per hour
-- (was 10)": Blizzard's hotfix notes, 2026-11-20. In spite of "each", it is 5
-- for all dungeons together (owner, 2026-12-28). The game has no count to ask
-- for, so this keeps one. What the notes don't say is taken the cautious
-- way, so a mistake says "wait" too long:
--   * the limit is per game account, not per character;
--   * the hour runs from leaving the dungeon, not from entering it;
--   * a visit is a new run until its first cast says it's a copy already counted.
-- Raids aren't counted. Runs made on another PC aren't known, and nothing here
-- is synced: the hover calls the count an estimate.
--
-- AltStableConfig.dungeonRuns: { guid, who, map, name, seen, copy, inside }, in
-- the order made. A run counts while the character is in it, then until an
-- hour after `seen`, the last moment it was known to be inside.
------------------------------------------------------------

local SI = AltStable and AltStable.RaidsPlugin
if not SI then return end

local LIMIT, HOUR = 5, 3600
local BACK = 300      -- logged out inside and back within this: the same visit

local H = { LIMIT = LIMIT }
SI.Hourly = H

local current      -- the run the character is in, this session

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

-- This character's newest run in this dungeon that `fits`.
local function Find(guid, map, fits)
    local runs = Runs()
    for i = #runs, 1, -1 do
        local r = runs[i]
        if r.guid == guid and r.map == map and fits(r) then return r, i end
    end
end

-- Where the character is now. Right at PLAYER_ENTERING_WORLD, in and out and
-- after a /reload (the porting guide).
function H.World()
    local _, kind = IsInInstance()
    local name, map
    if kind == "party" then
        name, _, _, _, _, _, _, map = GetInstanceInfo()
    end
    if current and current.map == map then return end
    if current then
        current.seen = time()
        current = nil
        Changed()
    end
    local guid = UnitGUID("player")
    if not guid then return end
    -- After a /reload or a quick relog inside: the visit goes on. Not once the
    -- character was seen anywhere else.
    current = map and Find(guid, map, function(r) return r.inside and time() - r.seen < BACK end)
    for _, r in ipairs(Runs()) do
        if r.guid == guid then r.inside = nil end
    end
    if not (map and name) then return end
    if not current then
        current = { guid = guid, who = AltStable.API.PlayerFullName(), map = map, name = name, seen = time() }
        local runs = Runs()
        runs[#runs + 1] = current
    end
    Changed()
end

-- The copy a cast was made in: Cast-type-server-map-COPY-spell-n. Asked once a
-- run, and only of a cast made in this dungeon, not one begun outside. A copy
-- already counted: back in it, from the graveyard or a step outside, so this
-- visit is no run of its own.
function H.Cast(castGUID)
    if not current or current.copy then return end
    if type(castGUID) ~= "string" or AltStable.API.IsSecretValue(castGUID) then return end
    local kind, _, _, map, copy = strsplit("-", castGUID)
    if kind ~= "Cast" or not copy or tonumber(map) ~= current.map then return end
    local same = Find(current.guid, current.map, function(r) return r.copy == copy end)
    if not same then
        current.copy = copy
        return
    end
    local _, at = Find(current.guid, current.map, function(r) return r == current end)
    table.remove(AltStableConfig.dungeonRuns, at)
    current = same
    Changed()
end

------------------------------------------------------------
-- For the footer
------------------------------------------------------------

-- The runs that count, in the order they stop counting: { name, who, ends },
-- `ends` nil for the one the character is in. `free`, at the limit: when a
-- place comes back.
function H.Recent()
    local out = {}
    for i, r in ipairs(Runs()) do
        out[i] = { name = r.name, who = r.who, ends = r ~= current and r.seen + HOUR or nil }
    end
    table.sort(out, function(a, b) return (a.ends or math.huge) < (b.ends or math.huge) end)
    if #out >= LIMIT then out.free = out[#out - LIMIT + 1].ends end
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

-- The footer line, or nil with nothing to count.
function H.Text(runs)
    if #runs == 0 then return nil end
    return ("|cffffd100Dungeons this hour:|r %d of %d%s"):format(#runs, LIMIT,
        runs.free and (", next at " .. Clock(runs.free)) or "")
end

function H.AddTip(tip, runs)
    tip:AddLine("Dungeons entered this hour", 1, 1, 1)
    for _, r in ipairs(runs) do
        tip:AddDoubleLine(r.name .. "  |cffaaaaaa" .. (r.who or "?") .. "|r",
            r.ends and ("until " .. Clock(r.ends)) or "inside now", 1, 0.82, 0, 0.8, 0.8, 0.8)
    end
    tip:AddLine(("The game allows %d new runs an hour, all dungeons together. This is an estimate, from this "
        .. "account's characters on this PC: an hour from leaving."):format(LIMIT), 0.6, 0.6, 0.6, true)
end

------------------------------------------------------------
-- Listening, whether or not the tab is ever opened
------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("PLAYER_LOGOUT")
f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
f:SetScript("OnEvent", function(_, event, _, castGUID)
    if event == "PLAYER_ENTERING_WORLD" then H.World()
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then H.Cast(castGUID)
    elseif current then current.seen, current.inside = time(), true end        -- a logout or a /reload
end)
H.frame = f   -- tests
-- Turned on inside a dungeon: that entry is past.
if IsPlayerInWorld and IsPlayerInWorld() then H.World() end
