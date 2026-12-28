------------------------------------------------------------
-- WorldBuffs.lua - the world buffs each character holds and how long is left,
-- for the Account Summary's World Buffs column (#764, hidden until chosen).
--
-- What the client gives (PORTING-TBC-TO-FOREVER.md, "Auras go dark"): out of
-- combat the player's own buffs read plain; while auras are secret (combat, a
-- boss) GetPlayerAuraBySpellID quietly answers nil, so a nil is "none" only
-- when auras can be read. So a read is a snapshot of every buff below, or
-- nothing at all.
--
-- The record: char.worldBuffs = "<at>;<spellID>:<left>;...", the seconds left
-- as of `at` (time()). nil is never read; "<at>" alone is read, and none. One
-- field, so a merge takes it whole.
--
-- A buff's time stops while its character is logged out (SpellMisc: none of
-- them has the "expires offline" attribute Deserter has), so time counts only
-- while the character was played: for the one being played, since `at` or this
-- session's load; for any other, from `at` to lastUpdate, which moves only
-- while it is played. A record stamped before this session is moved to its
-- start before anything stamps lastUpdate (Rebase, from TouchCharacter), or
-- the night offline would count as played.
------------------------------------------------------------

AltStable = AltStable or {}
local API = AltStable.API
local WB = {}
AltStable.WorldBuffs = WB

local LOADED = time()        -- this session's start (a login or a /reload)
local READY_AFTER = 3        -- seconds after a loading screen before a nil is believed
local RETRIES, RETRY_AFTER = 3, 2
local DRIFT = 5              -- a steady countdown wobbles by less than this

-- The buffs, in the order Options lists them. `ids`: the one that lands first,
-- then its copies in the client's spell table. `on`: shown unless unticked.
-- `side`: a character holds one of the two, so they share a place in the
-- column's width. A new world buff is a new line; its key is letters only (the
-- settings sync's flags).
WB.LIST = {
    { key = "dragonslayer", name = "Rallying Cry of the Dragonslayer", on = true, ids = { 22888, 355363, 1304452 } },
    { key = "warchief",     name = "Warchief's Blessing",  on = true, side = true, ids = { 16609, 355366, 1304594 } },
    { key = "stormwind",    name = "Might of Stormwind",   on = true, side = true, ids = { 460939, 460940, 1304678 } },
    { key = "zandalar",     name = "Spirit of Zandalar",   ids = { 24425, 355365 } },
    { key = "songflower",   name = "Songflower Serenade",  ids = { 15366, 1304690 } },
    { key = "fengus",       name = "Fengus' Ferocity",     ids = { 22817, 1304759 } },
    { key = "moldar",       name = "Mol'dar's Moxie",      ids = { 22818, 1304753 } },
    { key = "slipkik",      name = "Slip'kik's Savvy",     ids = { 22820, 1304751 } },
    -- One of eight fortunes; `label` is the spell named for them all.
    { key = "sayge",        name = "Sayge's Dark Fortune", label = 353694,
      ids = { 23768, 23736, 23766, 23738, 23737, 23735, 23767, 23769,
              1304769, 1304780, 1304772, 1304775, 1304778, 1304782, 1304771, 1304767 } },
}
local byID = {}
for _, b in ipairs(WB.LIST) do
    for _, id in ipairs(b.ids) do byID[id] = b end
end

local function Spell(fn, id)
    local f = C_Spell and C_Spell[fn]
    local ok, v = pcall(f, id)
    if ok and not API.IsSecretValue(v) then return v end
end

-- A spell's name in the client's language, else `fallback`.
local function SpellName(id, fallback)
    local name = Spell("GetSpellName", id)
    return type(name) == "string" and name ~= "" and name or fallback
end

function WB.Name(b) return SpellName(b.label or b.ids[1], b.name) end

local function Icon(id)
    return ("|T%s:14:14:0:0:64:64:5:59:5:59|t"):format(
        tostring(Spell("GetSpellTexture", id) or "Interface\\Icons\\INV_Misc_QuestionMark"))
end

------------------------------------------------------------
-- The choice: only what the player changed is saved, so a buff added later
-- comes with its own default.
------------------------------------------------------------

function WB.Picked(b)
    local t = AltStableConfig and AltStableConfig.worldBuffs
    local v
    if type(t) == "table" then v = t[b.key] end
    if v == nil then return b.on == true end
    return v == true
end

function WB.SetPicked(b, on)
    -- A copy, through the write path: the settings sync stamps it there.
    local copy, t = {}, AltStableConfig and AltStableConfig.worldBuffs
    for k, v in pairs(type(t) == "table" and t or {}) do copy[k] = v end
    copy[b.key] = on and true or false
    local function Save() AltStable.SetConfigValue("worldBuffs", copy) end
    -- The column widens with the picks: a window that fitted it still does.
    if AltStable.KeepSheetFit then AltStable.KeepSheetFit("summary", Save) else Save() end
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

------------------------------------------------------------
-- The record
------------------------------------------------------------

-- at, { [spellID] = seconds left as of at }; nil when never read. tostring: an
-- older build may have relayed a lone stamp as a number.
local function Decode(char)
    local v = type(char) == "table" and char.worldBuffs
    if not v or API.IsSecretValue(v) then return nil end
    local text = tostring(v)
    local at = tonumber(text:match("^%d+"))
    if not at then return nil end
    local left = {}
    for id, s in text:gmatch(";(%d+):(%d+)") do left[tonumber(id)] = tonumber(s) end
    return at, left
end

local function Encode(at, left)
    local ids = {}
    for id in pairs(left) do ids[#ids + 1] = id end
    table.sort(ids)
    local parts = { ("%d"):format(at) }
    for _, id in ipairs(ids) do parts[#parts + 1] = ("%d:%d"):format(id, left[id]) end
    return table.concat(parts, ";")
end

local function IsPlayer(char) return char.guid ~= nil and char.guid == UnitGUID("player") end

-- Seconds played from the stamp to the character's last update. For the one
-- being played, with a stamp from before this session, that is what an earlier
-- session played after it: a copy synced mid-session, resumed elsewhere.
local function PlayedToUpdate(char, at)
    return math.max(0, (tonumber(char.lastUpdate) or at) - at)
end

local function After(left, played)
    local out = {}
    for id, s in pairs(left) do
        if s > played then out[id] = s - played end
    end
    return out
end

-- { [spellID] = seconds left now }, gone ones left out; nil when never read.
local function LeftNow(char)
    local at, left = Decode(char)
    if not at then return nil end
    if not IsPlayer(char) then return After(left, PlayedToUpdate(char, at)) end
    if at >= LOADED then return After(left, math.max(0, time() - at)) end
    return After(left, PlayedToUpdate(char, at) + math.max(0, time() - LOADED))
end

-- Before lastUpdate moves for the character being played (TouchCharacter).
function WB.Rebase(char)
    local at, left = Decode(char)
    if at and at < LOADED then
        char.worldBuffs = Encode(LOADED, After(left, PlayedToUpdate(char, at)))
    end
end

------------------------------------------------------------
-- Reading
------------------------------------------------------------

local ready, world, retrying, closing = false, 0, false, false

-- Whether a nil answer means "doesn't have it".
local function Readable()
    if InCombatLockdown and InCombatLockdown() then return false end
    local ask = C_Secrets and C_Secrets.ShouldAurasBeSecret
    if not ask then return true end
    local ok, secret = pcall(ask)
    return ok and not API.IsSecretValue(secret) and not secret
end

-- { [spellID] = seconds left }, the longest of each buff's copies. Throws on
-- anything it can't read: its caller drops the whole read.
local function Snapshot()
    local found, now = {}, GetTime()
    for _, b in ipairs(WB.LIST) do
        local best, bestLeft
        for _, id in ipairs(b.ids) do
            local aura = C_UnitAuras.GetPlayerAuraBySpellID(id)
            if API.IsSecretValue(aura) then error("secret aura") end
            if aura then
                -- Not API.CooldownLeft: a buff resumed after the PC restarted
                -- started before GetTime()'s zero, which it calls not running.
                local ends = API.PlainNumber(aura.expirationTime)
                local left = ends and math.floor(ends - now + 0.5)
                if not left or left <= 0 then error("no time left to read") end
                if not best or left > bestLeft then best, bestLeft = id, left end
            end
        end
        if best then found[best] = bestLeft end
    end
    return found
end

-- `stored`: what the record lists, run out or not. One that ran out here is
-- still counted by a peer, from the last update it got, until its end is written.
local function Same(expected, found, stored)
    if not expected then return false end
    for id, left in pairs(found) do
        if not expected[id] or math.abs(expected[id] - left) > DRIFT then return false end
    end
    for id in pairs(stored) do if not found[id] then return false end end
    return true
end

-- What is expected, with what was found in place of it. For the seconds after
-- a loading screen, when a buff found is held but a missing one may only not
-- have loaded yet.
local function Merge(expected, found)
    local out, seen = {}, {}
    for id, left in pairs(found) do out[id] = left; seen[byID[id]] = true end
    for id, left in pairs(expected or {}) do
        if not (byID[id] and seen[byID[id]]) then out[id] = left end
    end
    return out
end

-- Reads now. At once on every UNIT_AURA, never on a timer: a buff picked up
-- right before logging out to keep it must already be on the record.
function WB.Read(tries)
    local guid = UnitGUID("player")
    local char = guid and AltStableDB and AltStableDB[guid]
    if closing or not char or not Readable() then return false end
    local ok, found = pcall(Snapshot)
    if not ready then
        if not ok or not next(found) then return false end
        found = Merge(LeftNow(char), found)
    end
    if not ok then
        tries = tries or RETRIES
        if tries > 0 and not retrying then
            retrying = true
            C_Timer.After(RETRY_AFTER, function() retrying = false; WB.Read(tries - 1) end)
        end
        return false
    end
    local _, stored = Decode(char)
    if Same(LeftNow(char), found, stored) then return true end
    char.worldBuffs = Encode(time(), found)
    AltStable.TouchCharacter(guid)
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
    return true
end

local events = CreateFrame("Frame")
events:RegisterUnitEvent("UNIT_AURA", "player")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LEAVING_WORLD")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
events:RegisterEvent("PLAYER_LOGOUT")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGOUT" then
        -- Aura reads aren't trusted this late. Core stamps lastUpdate now,
        -- which is what the record's time counts to.
        closing = true
    elseif event == "PLAYER_LEAVING_WORLD" then
        ready, world = false, world + 1
    elseif event == "PLAYER_ENTERING_WORLD" then
        world = world + 1
        local this = world
        C_Timer.After(READY_AFTER, function()
            if world ~= this then return end
            ready = true
            WB.Read()
        end)
    else
        WB.Read()
    end
end)

------------------------------------------------------------
-- The column
------------------------------------------------------------

local SLOT_W, MAX_SLOTS, MIN_W = 64, 4, 90   -- MIN_W: the header on one line

-- The buffs one character could hold of those picked, up to MAX_SLOTS.
function WB.Slots()
    local n, side = 0, false
    for _, b in ipairs(WB.LIST) do
        if WB.Picked(b) then
            if not b.side then n = n + 1
            elseif not side then n, side = n + 1, true end
        end
    end
    return math.max(1, math.min(MAX_SLOTS, n))
end

function WB.Width() return math.max(MIN_W, WB.Slots() * SLOT_W) end

-- The picked buffs a character holds, longest first: { id, left }; nil when
-- never read. A spell ID from a newer version isn't listed.
function WB.Held(char)
    local left = LeftNow(char)
    if not left then return nil end
    local out = {}
    for id, s in pairs(left) do
        if byID[id] and WB.Picked(byID[id]) then out[#out + 1] = { id = id, left = s } end
    end
    table.sort(out, function(a, b)
        if a.left ~= b.left then return a.left > b.left end
        return a.id < b.id
    end)
    return out
end

-- An icon and its time per buff, "+n" for those past the width. Blank with
-- none, nil when never read.
function WB.Text(char)
    local held = WB.Held(char)
    if not held then return nil end
    local slots, parts = WB.Slots(), {}
    local shown = #held > slots and slots - 1 or #held
    for i = 1, shown do
        parts[i] = Icon(held[i].id) .. " " .. AltStable.FormatPlayedShort(held[i].left)
    end
    if #held > shown then parts[#parts + 1] = "+" .. (#held - shown) end
    return table.concat(parts, "  ")
end

-- All the time left, so two buffs come before one; none with the blanks.
function WB.SortValue(char)
    local sum = 0
    for _, h in ipairs(WB.Held(char) or {}) do sum = sum + h.left end
    return sum > 0 and sum or nil
end

-- The hover: a title and ready-coloured lines.
function WB.Tooltip(char)
    local held = WB.Held(char)
    if not held then
        return "World buffs: not read yet", { "|cff888888Read the next time this character is played.|r" }
    end
    local lines = {}
    for _, h in ipairs(held) do
        lines[#lines + 1] = { Icon(h.id) .. " " .. SpellName(h.id, byID[h.id].name),
                              AltStable.FormatPlayedShort(h.left) }
    end
    if #held > 0 then lines[#lines + 1] = " " end
    local note
    if not IsPlayer(char) then
        local ago = AltStable.FormatPlayedShort(time() - (tonumber(char.lastUpdate) or time()))
        note = "As of this character's last update" .. (ago and (", " .. ago .. " ago") or "")
            .. ". The time stops while logged out."
    elseif Readable() then
        note = "Counting down while you play."
    else
        note = "Can't be read right now: counted on from the last reading."
    end
    lines[#lines + 1] = "|cff888888" .. note .. "|r"
    return #held > 0 and "World buffs" or "World buffs: none", lines
end

-- Test seam: the event frame, and back to a fresh load.
AltStable._test = AltStable._test or {}
AltStable._test.WorldBuffFrame = events
AltStable._test.ResetWorldBuffs = function()
    LOADED, ready, world, retrying, closing = time(), false, 0, false, false
end
