------------------------------------------------------------
-- Reals.lua - which bosses still pay each alt a Tarnished Undermine Real
-- today: reading, store and sync (#771). No UI here.
--
-- The game sets a hidden quest flag when a character loots a boss's Real, and
-- clears it at the daily reset (RealsData.lua). Reading the flags is the only
-- source: nothing is inferred from loot or kills, so a boss done before the
-- addon was installed counts, and one killed but not looted doesn't.
--
-- AltStableInstancesDB.reals[guid] = { stamp, reset, got, open, owed }
--   got, open  sets of flag IDs. In neither: not known, shown as "?"
--   reset      server time the day of this evidence ends
--   stamp      the character's Last Online (Core's lastUpdate) this evidence
--              holds for, never a clock of our own
--
--   owed       [map] = { at, need }: a Real gained there whose flag hasn't
--              shown yet. Saved, so a portal or a /reload doesn't lose it;
--              never synced: its bosses are simply not in `open`
--
-- An alt's evidence is trusted only while its record says it hasn't been
-- played since: lastUpdate == stamp. Core moves lastUpdate at every logout,
-- this plugin loaded or not, so a session it didn't see turns "available" into
-- "?". Declared limits: play on a PC that never synced here, or on one whose
-- clock runs so far behind that Core itself drops its later record.
------------------------------------------------------------

local SI = AltStable and AltStable.RaidsPlugin
if not SI or not SI.RealsData then return end

local R = {
    ROWS = SI.RealsData,
    CURRENCY = 3469,
    BLOB_VERSION = "v1",
    -- No reading this long after the reset: when the flags clear against the
    -- countdown isn't measured (/fp as reals), and yesterday's claims read as
    -- today's would hide a whole day's Reals.
    SETTLE = 120,
    -- The flag comes a moment after the currency. After OWED_MAX seconds with
    -- none, the Real wasn't a boss's (a satchel opened in there), and the flags
    -- are right as they read.
    OWED_MAX = 60,
    AFTER_GAIN = { 2, 5, 15, 61 },
    RETRY = { 5, 15, 61 },
}
SI.Reals = R

local DAY, SAME_DAY = 86400, 3600

local ALL = {}          -- flag -> its row
local FLAG_REALS = {}   -- flag -> how many Reals
for _, row in ipairs(R.ROWS) do
    row.max, row.flags = 0, {}
    local function add(flag, reals)
        row.flags[#row.flags + 1] = flag
        ALL[flag], FLAG_REALS[flag] = row, reals
    end
    for _, b in ipairs(row.bosses) do
        row.max = row.max + b.reals
        if b.flag then add(b.flag, b.reals) end
    end
    for _, flag in ipairs(row.group or {}) do add(flag, 1) end
end

function R.DB()
    if type(AltStableInstancesDB) ~= "table" then AltStableInstancesDB = {} end
    if type(AltStableInstancesDB.reals) ~= "table" then AltStableInstancesDB.reals = {} end
    return AltStableInstancesDB.reals
end

local function Me() return UnitGUID and UnitGUID("player") end

local function LastUpdate(guid)
    local c = AltStableDB and AltStableDB[guid]
    return type(c) == "table" and tonumber(c.lastUpdate) or 0
end

local function Changed()
    if R.OnChanged then R.OnChanged() end
end

------------------------------------------------------------
-- Reading the character playing
------------------------------------------------------------

local baseline      -- a full read succeeded this session: from then on we see everything
local started       -- Start ran

local function UntilReset()
    local get = C_DateAndTime and C_DateAndTime.GetSecondsUntilDailyReset
    if not get then return nil end
    local ok, left = pcall(get)
    left = ok and AltStable.API.PlainNumber(left)
    return left and left > 0 and left <= DAY + SAME_DAY and left or nil
end
R.UntilReset = UntilReset

-- Every flag of the catalogue, or nil when one can't be read: a failed or
-- secret answer is not a "no".
local function ReadFlags()
    local get = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
    if not get then return nil end
    local got, open = {}, {}
    for flag in pairs(ALL) do
        local ok, done = pcall(get, flag)
        if not ok or AltStable.API.IsSecretValue(done) or type(done) ~= "boolean" then return nil end
        if done then got[flag] = true else open[flag] = true end
    end
    return got, open
end

local function SameSet(a, b)
    for k in pairs(a) do if not b[k] then return false end end
    for k in pairs(b) do if not a[k] then return false end end
    return true
end

local function SameDay(a, b) return math.abs(a - b) < SAME_DAY end

-- The evidence holds as of the character's Last Online. Only with a baseline:
-- without one, something may have happened that we didn't see.
local function Cover(guid, e)
    if baseline then e.stamp = math.max(e.stamp or 0, LastUpdate(guid)) end
end

local function GotOn(map, got)
    local n = 0
    for flag in pairs(got) do
        if ALL[flag] and ALL[flag].map == map then n = n + 1 end
    end
    return n
end

-- Reads and keeps. Returns whether it is settled: false asks for another try.
function R.Read()
    local guid, left = Me(), UntilReset()
    if not guid or not left then return false end
    if left > DAY - R.SETTLE then return false end
    local got, open = ReadFlags()
    if not got then return false end
    local db, now = R.DB(), GetServerTime()
    local held = db[guid]
    local reset = now + left
    local today = held and SameDay(held.reset, reset)

    -- The Real just looted isn't in the flags yet: what it left unknown stays
    -- unknown, or a boss just done would read as available.
    local owed
    for map, o in pairs(today and held.owed or {}) do
        local shown = o.need and GotOn(map, got) >= o.need
        if not shown and now - o.at < R.OWED_MAX then
            owed = owed or {}
            owed[map] = o
            for flag in pairs(open) do
                if ALL[flag].map == map then open[flag] = nil end
            end
        end
    end
    -- A newer AltStable's bosses, claimed today: ours can't read them.
    if today then
        for flag in pairs(held.got) do if not ALL[flag] then got[flag] = true end end
    end

    baseline = true
    if today and SameSet(held.got, got) and SameSet(held.open, open) then
        held.reset, held.owed = reset, owed
        Cover(guid, held)
        return not owed
    end
    if AltStable.TouchCharacter then AltStable.TouchCharacter(guid) end
    local e = { stamp = held and held.stamp, reset = reset, got = got, open = open, owed = owed }
    Cover(guid, e)
    db[guid] = e
    Changed()
    return not owed
end

-- One run of reads at a time: a later cause replaces what is left of it.
local timers = {}
local function Cancel()
    for _, t in ipairs(timers) do t:Cancel() end
    timers = {}
end

-- Tries at each delay until one settles.
local function ReadAt(delays)
    Cancel()
    for _, delay in ipairs(delays) do
        timers[#timers + 1] = C_Timer.NewTimer(delay, function()
            if R.Read() then Cancel() end
        end)
    end
end

local function ReadNow()
    if not R.Read() then ReadAt(R.RETRY) end
end

-- The new day's first reading, sheet open or not. A timer that comes early
-- (the countdown moved) reads what it finds and is set again.
local resetTimer
local function ArmReset()
    if resetTimer then resetTimer:Cancel() end
    local left = UntilReset()
    if not left then resetTimer = nil; return end
    -- Inside the settle time, the wait is for the end of it.
    local since = DAY - left
    local wait = since < R.SETTLE and R.SETTLE - since or left + R.SETTLE
    resetTimer = C_Timer.NewTimer(wait + 1, function()
        ReadNow()
        ArmReset()
        Changed()
    end)
end

-- A Real was gained: until the flags say which boss it was, nothing in this
-- dungeon can be called available. Written at once, so a logout in the next
-- second keeps "?".
function R.Gained()
    ReadAt(R.AFTER_GAIN)
    local guid = Me()
    local map = select(8, GetInstanceInfo())
    local listed = false
    for _, row in ipairs(R.ROWS) do listed = listed or row.map == map end
    if not guid or not listed then return end
    local e, now, left = R.DB()[guid], GetServerTime(), UntilReset()
    if not e or now >= e.reset then
        -- Never read, or yesterday's. Emptying yesterday's `open` would leave
        -- it saying "the rest are available again": today starts with nothing
        -- known.
        if not e and not left then return end
        e = { stamp = e and e.stamp or 0, got = {}, open = {},
              reset = left and now + left or e.reset + DAY * math.ceil((now - e.reset + 1) / DAY) }
        R.DB()[guid] = e
    end
    -- How many claims there explain it: one more than before, and one per gain,
    -- so two bosses looted seconds apart aren't settled by the first one's
    -- flag. Without a baseline "before" isn't known, and an older claim would
    -- pass for this one: only the time settles it then.
    e.owed = e.owed or {}
    local o = e.owed[map]
    local before = o and o.need or not o and baseline and GotOn(map, e.got) or nil
    e.owed[map] = { at = now, need = before and before + 1 }
    for flag in pairs(e.open) do
        if ALL[flag] and ALL[flag].map == map then e.open[flag] = nil end
    end
    if AltStable.TouchCharacter then AltStable.TouchCharacter(guid) end
    Cover(guid, e)
    Changed()
end

------------------------------------------------------------
-- What the evidence says
------------------------------------------------------------

function R.Trusted(guid, e)
    if guid == Me() then return baseline == true end
    local c = AltStableDB and AltStableDB[guid]
    if type(c) ~= "table" then return false end
    return tonumber(c.lastUpdate) == e.stamp and (tonumber(c.gearReadAt) or 0) <= e.stamp
end

-- One alt's flags today: { trusted, today, stamp, state = { [flag] = "got"|"open" } },
-- or nil for one never read.
function R.Evidence(guid)
    local e = R.DB()[guid]
    if type(e) ~= "table" then return nil end
    local v = { trusted = R.Trusted(guid, e), today = GetServerTime() < e.reset, stamp = e.stamp, state = {} }
    local c = AltStableDB and AltStableDB[guid]
    v.level = type(c) == "table" and tonumber(c.level) or nil
    if v.today then
        for flag in pairs(e.got) do v.state[flag] = "got" end
        if v.trusted then for flag in pairs(e.open) do v.state[flag] = "open" end end
    elseif guid == Me() then
        -- In game over the reset: whether the old flags are gone yet isn't
        -- known, so nothing is until the day's first reading.
        v.trusted = false
    elseif v.trusted then
        -- Not played since the reset: every boss it knew pays again.
        for flag in pairs(e.got) do v.state[flag] = "open" end
        for flag in pairs(e.open) do v.state[flag] = "open" end
    end
    return v
end

-- Can this alt enter the dungeon? "locked": its level is too low. "unsure":
-- it may be, as the level needed isn't known. nil: yes. A Real taken there
-- today settles it, whatever the level.
function R.Access(row, v)
    local level = v and v.level
    if not level or level >= (row.level or row.finder or 0) then return nil end
    for _, flag in ipairs(row.flags) do if v.state[flag] == "got" then return nil end end
    return row.level and "locked" or "unsure"
end

-- A row for an alt: { left, max, unknown, access }, Reals. `left` counts the
-- bosses known to be available; `unknown` how many Reals nothing is known
-- about. A locked row has neither.
function R.Row(row, v)
    local left, unknown = 0, 0
    local access = R.Access(row, v)
    if access then
        return { left = 0, max = row.max, unknown = access == "unsure" and row.max or 0, access = access }
    end
    for _, flag in ipairs(row.flags) do
        local s = v and v.state[flag]
        if s == "open" then left = left + FLAG_REALS[flag]
        elseif not s then unknown = unknown + FLAG_REALS[flag] end
    end
    return { left = left, max = row.max, unknown = unknown }
end

-- A boss for an alt: "got", "open", "locked" or nil (not known). A boss of the row's
-- group has no flag of its own, so it is known only when all of them agree.
function R.Boss(row, boss, v)
    if not v then return nil end
    local access = R.Access(row, v)
    if access then return access == "locked" and access or nil end
    if boss.flag then return v.state[boss.flag] end
    local all
    for i, flag in ipairs(row.group or {}) do
        local s = v.state[flag]
        if i > 1 and s ~= all then return nil end
        all = s
    end
    return all
end

-- All rows for an alt: { left, unknown, rowsLeft, rowsUnknown, rows }.
-- rowsLeft counts the dungeons with something known to be available;
-- rowsUnknown those that may have something, with nothing known to be; rows
-- leaves out those it can't enter.
function R.Totals(v)
    local t = { left = 0, unknown = 0, rowsLeft = 0, rowsUnknown = 0, rows = 0 }
    for _, row in ipairs(R.ROWS) do
        local r = R.Row(row, v)
        if r.access ~= "locked" then t.rows = t.rows + 1 end
        t.left, t.unknown = t.left + r.left, t.unknown + r.unknown
        if r.left > 0 then t.rowsLeft = t.rowsLeft + 1
        elseif r.unknown > 0 then t.rowsUnknown = t.rowsUnknown + 1 end
    end
    return t
end

------------------------------------------------------------
-- Sync: one line per character, "v1|s=<stamp>|r=<reset>|g=<flags>|o=<flags>"
------------------------------------------------------------

local function List(set)
    local out = {}
    for flag in pairs(set) do out[#out + 1] = flag end
    table.sort(out)
    return table.concat(out, ",")
end

function R.Serialize(guid)
    local e = R.DB()[guid]
    if type(e) ~= "table" then return "" end
    if guid == Me() then Cover(guid, e) end
    if not e.stamp then return "" end
    return ("%s|s=%d|r=%d|g=%s|o=%s"):format(R.BLOB_VERSION, e.stamp, e.reset, List(e.got), List(e.open))
end

local function Set(list, other)
    local set = {}
    if list == "" then return set end
    for id in (list .. ","):gmatch("([^,]*),") do
        local flag = id:match("^%d+$") and tonumber(id)
        if not flag or (other and other[flag]) then return nil end
        set[flag] = true
    end
    return set
end

-- nil for anything malformed: a bad line keeps what we hold.
function R.Parse(blob)
    if type(blob) ~= "string" then return nil end
    local ver, s, r, g, o = blob:match("^(v%d+)|s=(%d+)|r=(%d+)|g=([%d,]*)|o=([%d,]*)$")
    if ver ~= R.BLOB_VERSION then return nil end
    local e = { stamp = tonumber(s), reset = tonumber(r) }
    if e.reset > GetServerTime() + DAY + SAME_DAY then return nil end
    e.got = Set(g)
    e.open = e.got and Set(o, e.got)
    return e.open and e or nil
end

-- What we hold and what came, as one. A later day wins whole. In one day a
-- claim is never lost, whichever side has it; the rest is the newer stamp's,
-- and with equal stamps only what both call available.
function R.Merge(held, e)
    if not held then return e end
    if not SameDay(held.reset, e.reset) then return e.reset > held.reset and e or held end
    local newer = e.stamp > held.stamp and e or held
    local out = { stamp = newer.stamp, reset = newer.reset, got = {}, open = {}, owed = held.owed }
    for flag in pairs(held.got) do out.got[flag] = true end
    for flag in pairs(e.got) do out.got[flag] = true end
    for flag in pairs(newer.open) do
        if not out.got[flag] and (e.stamp ~= held.stamp or (held.open[flag] and e.open[flag])) then
            out.open[flag] = true
        end
    end
    return out
end

-- True only when something we hold changed: the core marks that for the
-- deltas it sends (#422), and an echo must not bounce.
function R.Deserialize(guid, blob)
    if not guid then return end
    -- The character playing reads its own flags; a peer only has older ones.
    if guid == Me() and baseline then return end
    local e = R.Parse(blob)
    if not e then return end
    local db = R.DB()
    local held = type(db[guid]) == "table" and db[guid].stamp and db[guid] or nil
    local out = R.Merge(held, e)
    if held and out.stamp == held.stamp and SameDay(out.reset, held.reset)
        and SameSet(out.got, held.got) and SameSet(out.open, held.open) then return end
    db[guid] = out
    Changed()
    return true
end

function R.Forget(guid)
    if guid then R.DB()[guid] = nil end
end

function R.Cleanup(keepGuid)
    local db = R.DB()
    for guid in pairs(db) do if guid ~= keepGuid then db[guid] = nil end end
end

function R.DropForgottenOrphans()
    return AltStable.DropForgottenOrphans and AltStable.DropForgottenOrphans(R.DB()) or 0
end

-- At bootstrap: as Loremaster's, a full pull once when there is nothing to
-- build on, then the character playing.
function R.Start()
    started = true
    R.DropForgottenOrphans()
    if AltStable.ResetPeerWatermarks and AltStable.HoldsAttached and not AltStable.HoldsAttached(R.DB()) then
        AltStable.ResetPeerWatermarks()
    end
    ReadNow()
    ArmReset()
end

------------------------------------------------------------
-- Events
------------------------------------------------------------

local frame = CreateFrame("Frame")
R.frame = frame
for _, event in ipairs({ "CURRENCY_DISPLAY_UPDATE", "PLAYER_ENTERING_WORLD", "PLAYER_LOGOUT" }) do
    frame:RegisterEvent(event)
end
frame:SetScript("OnEvent", function(_, event, id, _, change)
    if event == "CURRENCY_DISPLAY_UPDATE" then
        if AltStable.API.PlainNumber(id) ~= R.CURRENCY then return end
        change = AltStable.API.PlainNumber(change)
        if change and change <= 0 then return end      -- spent
        R.Gained()
    elseif event == "PLAYER_ENTERING_WORLD" then
        if not started then return end                 -- Start reads first
        ReadAt(R.AFTER_GAIN)
    else
        -- Core's own handler came first (registered at login), so this is the
        -- Last Online that goes to disk. Nothing is read: the game is closing.
        local guid = Me()
        local e = guid and R.DB()[guid]
        if type(e) == "table" then Cover(guid, e) end
    end
end)
