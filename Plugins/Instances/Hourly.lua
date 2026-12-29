------------------------------------------------------------
-- Hourly.lua - how many dungeons were entered this hour (#502)
--
-- "Players can now reset and enter each dungeon a maximum of 5 times per hour
-- (was 10)": Blizzard's hotfix notes, 2026-11-20. In spite of "each", it is 5
-- for all dungeons together (owner, 2026-12-28). The game has no count to ask
-- for, so this keeps one. What the notes don't say is taken the cautious
-- way, so a mistake says "wait" too long:
--   * the limit is per game account, not per character;
--   * the hour runs from leaving the dungeon, not from entering it (seen in game);
--   * a visit is a new run unless it can only be the copy left before.
-- No ID tells copies apart: a cast GUID's fields differ from cast to cast since
-- the hotfix of that day (measured 2026-12-28, docs/forever-api-notes.md).
-- Raids aren't counted, but for the two of 20 with a short lockout. Runs made on another PC aren't known, and nothing here
-- is synced: the hover calls the count an estimate.
--
-- AltStableConfig.dungeonRuns: { guid, who, map, name, seen, mine, ghost, reset,
-- away }, in the order made. A run counts while the character is in it, then until an
-- hour after `seen`, the last moment it was known to be inside.
--   mine    entered "alone" or as the group's "leader": a reset is this player's
--   ghost   left as a ghost, so the way back in is to the same copy
--   reset   a reset was announced since, or the group left: the next is fresh
--   away    the interface was closed while in a group
-- AltStableConfig.dungeonsFull: the game refused a new one while fewer were
-- counted. Until this time, unless a new one gets in before.
------------------------------------------------------------

local SI = AltStable and AltStable.RaidsPlugin
if not SI then return end

local LIMIT, HOUR = 5, 3600
-- The game drops an empty dungeon after a while: about 30 minutes in Classic, not
-- measured on Forever.
local EMPTY = 1800
local SMALL_RAIDS = { [309] = true, [509] = true }      -- Zul'Gurub, Ruins of Ahn'Qiraj

local H = { LIMIT = LIMIT }
SI.Hourly = H

local current      -- the run the character is in, this session
local started      -- the login's or the /reload's PLAYER_ENTERING_WORLD came
local alive        -- when the character last stopped being a ghost

local function Runs()
    AltStableConfig = AltStableConfig or {}
    local runs = AltStableConfig.dungeonRuns
    if type(runs) ~= "table" then runs = {}; AltStableConfig.dungeonRuns = runs end
    for i = #runs, 1, -1 do
        if runs[i] ~= current and time() >= runs[i].seen + HOUR then table.remove(runs, i) end
    end
    return runs
end

local function Clock(t) return date("%H:%M", t) end

local function Changed()
    if SI.isActive then SI.RequestRefresh() end
end

-- Whose the dungeon's copy is, when a reset would be this player's own and so
-- announced to them. Another one alone than with a group (owner, 2026-12-28).
local function Mine()
    return not IsInGroup() and "alone" or UnitIsGroupLeader("player") and "leader" or nil
end

-- On the way back to one's body, which the way in may just have ended: alive for
-- longer, it's a walk in like any other.
local CORPSE_RUN = 30
local function AsGhost()
    return UnitIsGhost("player") or (alive and time() - alive < CORPSE_RUN)
end

-- Whether going into a dungeon again is going back to run r. A group's member
-- isn't told of the leader's reset, so only a ghost's way back is sure there.
local function Same(r, isReload)
    if isReload then return true end
    if time() - r.seen >= EMPTY then return false end
    if r.reset or r.mine ~= Mine() then return false end      -- another one's copy
    return (r.mine or (r.ghost and AsGhost())) and true or false
end

-- Where the character is now. Right at PLAYER_ENTERING_WORLD, in and out and
-- after a /reload (the porting guide).
function H.World(isReload)
    local _, kind = IsInInstance()
    local name, map
    if kind == "party" or kind == "raid" then
        name, _, _, _, _, _, _, map = GetInstanceInfo()
        if kind == "raid" and not SMALL_RAIDS[map] then map = nil end
    end
    if current and current.map == map then return end
    if current then
        current.seen, current.ghost = time(), UnitIsGhost("player") or nil
        current = nil
        Changed()
    end
    local guid = UnitGUID("player")
    if not (map and name and guid) then return end
    local runs, last = Runs(), nil
    for _, r in ipairs(runs) do
        if r.guid == guid and r.map == map then last = r end
    end
    if last and Same(last, isReload) then
        current = last
    else
        current = { guid = guid, who = AltStable.API.PlayerFullName(), map = map, name = name, seen = time(),
            mine = Mine() }
        runs[#runs + 1] = current
        AltStableConfig.dungeonsFull = nil      -- it let this one in
    end
    Changed()
end

-- This character's next time in any dungeon is a new run.
local function Fresh()
    local guid = UnitGUID("player")
    for _, r in ipairs(Runs()) do
        if r.guid == guid then r.reset = true end
    end
end

-- The group left or disbanded, which no message tells. Outside, the next time in
-- is fresh; inside, the copy its leader is in stays theirs (owner, 2026-12-28).
-- A member's never was, so even a ghost's way back is to another.
function H.GroupLeft()
    local mine = current and current.mine and not current.reset
    Fresh()
    if mine then current.reset, current.mine = nil, "alone" end
end

-- "%s has been reset.", or that it can't be with players still inside, which
-- does reset it for whoever is outside. A reset is for all of them at once.
function H.System(msg)
    if type(msg) ~= "string" or AltStable.API.IsSecretValue(msg) then return end
    for _, said in ipairs({ INSTANCE_RESET_SUCCESS, INSTANCE_RESET_FAILED }) do
        local before, after = said:match("^(.-)%%s(.*)$")
        if before and #msg > #before + #after and msg:sub(1, #before) == before
           and msg:sub(#msg - #after + 1) == after then
            return Fresh()
        end
    end
end

-- "You have entered too many instances recently.": the limit is reached, whatever
-- was counted. A place is free again when the first run known of stops counting,
-- or in an hour at most, all of them having been left by now. The group's own
-- (ERR_LFG_FARM_LIMIT) can be about another member. It comes as a system message
-- in the chat, and only there (seen in game 2026-12-28). A line under it says when
-- to try again.
function H.Refused(msg)
    if type(msg) ~= "string" or AltStable.API.IsSecretValue(msg) then return end
    if msg ~= TRANSFER_ABORT_TOO_MANY_INSTANCES then return end
    local runs = H.Recent()
    local at = runs.free
    if #runs < LIMIT then
        at = math.min(H.NextEnd() or math.huge, time() + HOUR)
        AltStableConfig.dungeonsFull = at
        Changed()
    end
    if not at then return end
    local minutes = math.ceil((at - time()) / 60)
    C_Timer.After(0, function()      -- the chat shows the game's own line first
        local line = ("|cff00ccff[AltStable]|r You should be able to enter a new dungeon by %s (in %d min).")
            :format(Clock(at), minutes)
        -- In each tab that showed it. One of a whisper's own is registered too, but
        -- shows only what's about that player (ChatFrameOverrides.lua).
        for _, name in ipairs(CHAT_FRAMES) do
            local frame = _G[name]
            if frame:IsEventRegistered("CHAT_MSG_SYSTEM") and frame.chatType ~= "WHISPER" then
                frame:AddMessage(line)
            end
        end
    end)
end

-- The lead given away: the new leader's resets aren't announced to this player,
-- even once they lead again. The one they're in, they can still run back to.
function H.LeadChanged()
    if Mine() then return end
    local guid = UnitGUID("player")
    for _, r in ipairs(Runs()) do
        if r.guid == guid and r.mine == "leader" then
            r.mine = nil
            if r ~= current then r.reset = true end
        end
    end
end

-- The interface closing: a /reload or a logout, which only the next start tells
-- apart. A group can reset the dungeon while this character is logged out, so
-- after a login its next time in is a new run. A /reload changes nothing.
function H.Leave()
    if current then current.seen = time() end
    local guid = UnitGUID("player")
    for _, r in ipairs(Runs()) do
        if r.guid == guid then r.away = IsInGroup() or nil end
    end
end

function H.Login()
    for _, r in ipairs(Runs()) do
        if r.away then r.reset = true end
    end
end

------------------------------------------------------------
-- For the footer
------------------------------------------------------------

-- The runs that count, in the order they stop counting: { name, who, ends },
-- `ends` nil for the one the character is in. `free`, at the limit: when a
-- place comes back. `full`, below it: until when the game's refusal holds.
function H.Recent()
    local out = {}
    for i, r in ipairs(Runs()) do
        out[i] = { name = r.name, who = r.who, ends = r ~= current and r.seen + HOUR or nil }
    end
    table.sort(out, function(a, b) return (a.ends or math.huge) < (b.ends or math.huge) end)
    local full = AltStableConfig.dungeonsFull
    if #out >= LIMIT then out.free = out[#out - LIMIT + 1].ends
    elseif full and time() < full then out.full = full end
    return out
end

-- When the next run stops counting, or the refusal, for the tab's timer.
function H.NextEnd()
    local soonest = H.Recent().full
    for _, r in ipairs(Runs()) do
        if r ~= current and (not soonest or r.seen + HOUR < soonest) then soonest = r.seen + HOUR end
    end
    return soonest
end

-- The footer line, or nil with nothing to count. Never "8 of 5": a count that was
-- too careful is full, and the hover lists them all.
function H.Text(runs)
    if runs.full then
        return ("|cffffd100Dungeons this hour:|r %d of %d, next by %s"):format(LIMIT, LIMIT, Clock(runs.full))
    end
    if #runs == 0 then return nil end
    return ("|cffffd100Dungeons this hour:|r %d of %d%s"):format(math.min(#runs, LIMIT), LIMIT,
        runs.free and (", next at " .. Clock(runs.free)) or "")
end

function H.AddTip(tip, runs)
    tip:AddLine("Dungeons entered this hour", 1, 1, 1)
    for _, r in ipairs(runs) do
        tip:AddDoubleLine(r.name .. "  |cffaaaaaa" .. (r.who or "?") .. "|r",
            r.ends and ("until " .. Clock(r.ends)) or "inside now", 1, 0.82, 0, 0.8, 0.8, 0.8)
    end
    if runs.full then
        tip:AddLine(("The game refused a new one: %d more count than are listed here."):format(LIMIT - #runs), 1, 0.82, 0, true)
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
f:RegisterEvent("CHAT_MSG_SYSTEM")
f:RegisterEvent("GROUP_LEFT")
f:RegisterEvent("PARTY_LEADER_CHANGED")
f:RegisterEvent("PLAYER_UNGHOST")
f:SetScript("OnEvent", function(_, event, a, b)
    if event == "PLAYER_ENTERING_WORLD" then
        -- The first with neither: the plugin was turned on after the login.
        if a or not (b or started) then H.Login() end
        started = true
        H.World(b)
    elseif event == "CHAT_MSG_SYSTEM" then H.System(a); H.Refused(a)
    elseif event == "GROUP_LEFT" then H.GroupLeft()
    elseif event == "PARTY_LEADER_CHANGED" then H.LeadChanged()
    elseif event == "PLAYER_UNGHOST" then alive = time()
    else H.Leave() end
end)
H.frame = f   -- tests
-- This player's own reset, from the game's menu or an addon: the message for it
-- could be one that can't be read.
hooksecurefunc("ResetInstances", Fresh)
-- Turned on later than the login, which this then stands for; inside a dungeon,
-- its entry is past too. After a moment, so the event comes first when it's due.
C_Timer.After(1, function()
    if started or not IsPlayerInWorld() then return end
    H.Login()
    H.World()
end)
