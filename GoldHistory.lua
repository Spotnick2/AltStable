------------------------------------------------------------
-- GoldHistory.lua - how the gold on all characters moves (#507)
--
-- Each character's gold is kept as points (when, how much), one only when it
-- changed, in AltStableGoldHistory: account-wide and local, never synced. A
-- total at any moment is the sum of each character's gold at that moment, so:
--   - a character seen for the first time (a new alt, an alt from the other
--     account arriving by sync) counts as having had that gold all along: its
--     arrival is never income;
--   - a forgotten character goes from every total, past ones too;
--   - a hidden one is left out, as in the footer and the gold tooltip;
--   - with the gold scope on (#600, AltStable.GoldFilter), another ruleset's
--     characters are left out of the totals, changes and chart; their points
--     are still written, so turning it off loses nothing;
--   - gold that can't be read (a secret) adds no point: the last known stays.
--
-- Gold in the mail (#604, MailGold.lua) is a second series per character,
-- `mail` beside `chars`, added to it in every total: mailing gold to an alt, and
-- the alt collecting it, moves nothing. Its first point too counts as held all
-- along, so the version that began counting it showed no gain.
--
-- The changes shown (Changes): this session (since this login), today (since
-- local midnight) and this week (since the weekly reset; the last 7 days when
-- the client can't say when that was).
--
-- Points: one per 15-minute slot of the clock at most, the slot's last value,
-- never merged across this login. Older than 8 days, one per local day (the
-- day's last); older than 400 days, gone. The chart (#507, part 2) reads days.
--
-- A synced alt's point is dated by when its gold changed there (`moneyAt`,
-- synced with the record), not by when it arrived here: an alt that earned
-- gold yesterday on the other account moved yesterday. From a peer without
-- `moneyAt` (before #507), its lastUpdate, which can be later: a logout
-- stamps it.
------------------------------------------------------------

local G = {}
AltStable.GoldHistory = G

local SESSION_START = time()
local SLOT = 900                  -- 15 minutes
local FINE_DAYS = 8               -- kept to the slot this long
local KEEP_DAYS = 400
local WEEK = 7 * 86400

local function Plain(v)
    return AltStable.API and AltStable.API.PlainNumber and AltStable.API.PlainNumber(v) or nil
end

local function Store()
    -- rawget: unset until the first point (a SavedVariable starts nil).
    if type(rawget(_G, "AltStableGoldHistory")) ~= "table" then AltStableGoldHistory = {} end
    local s = AltStableGoldHistory
    s.version = s.version or 1
    if type(s.chars) ~= "table" then s.chars = {} end
    if type(s.mail) ~= "table" then s.mail = {} end
    return s
end

-- Local midnight before `t`: built from the calendar date, so the offset is
-- the one in force at midnight. Subtracting the clock time from `t` used the
-- offset of `t`, an hour off on the day the clocks change (Codex review of
-- #588). A midnight the clocks skip comes back as the first moment after it.
local function Midnight(t)
    local d = date("*t", t)
    local m = time({ year = d.year, month = d.month, day = d.day, hour = 0, min = 0, sec = 0 })
    if type(m) ~= "number" or m > t then
        return t - ((d.hour or 0) * 3600 + (d.min or 0) * 60 + (d.sec or 0))
    end
    return m
end
G.Midnight = Midnight

local function DayKey(t) return date("%Y%m%d", t) end

-- Whether a character's gold counts in the totals: the footer's set, narrowed
-- by `filter` (the gold scope's, #600) when there is one.
local function Counted(guid, c, filter)
    return type(c) == "table" and c.name
        and not (AltStable.IsCharacterLeftOut and AltStable.IsCharacterLeftOut(guid))
        and (filter == nil or filter(c))
end

-- The gold scope's filter (Core.lua), or nil for every character.
local function Scope()
    return AltStable.GoldFilter and AltStable.GoldFilter() or nil
end

-- A point in `pts`: `value` as of `at`, when it changed since the last one.
local function AddPoint(pts, at, value)
    local last = pts[#pts]
    if last then
        if last[2] == value then return false end
        if at < last[1] then at = last[1] end   -- never before the last point
        -- Never into the first point: it is the balance the character was
        -- first seen with, which every earlier total reads (Codex review of
        -- #588: 10g then 15g in one slot lost the 5g gain).
        if #pts > 1 and math.floor(at / SLOT) == math.floor(last[1] / SLOT) and last[1] >= SESSION_START then
            last[1], last[2] = at, value
            return true
        end
    end
    pts[#pts + 1] = { at, value }
    return true
end

-- Writes a character's current gold, when it changed since its last point.
-- at: when it was so; the record's lastUpdate when not given.
function G.Note(guid, at)
    local c = guid and type(AltStableDB) == "table" and AltStableDB[guid]
    if type(c) ~= "table" then return false end
    local money = Plain(c.money)
    if money == nil then return false end
    at = tonumber(at) or tonumber(c.moneyAt) or tonumber(c.lastUpdate) or time()
    local chars = Store().chars
    local pts = chars[guid]
    if type(pts) ~= "table" then pts = {}; chars[guid] = pts end
    return AddPoint(pts, at, money)
end

-- Every character's gold in the mail, 0 included: a character's first point
-- has to be there before the first mail to it. More of it is dated by the
-- newest send, even one that synced late; less by the receiver's mailbox visit,
-- or now when the mail only ran out of time.
function G.NoteMail(now)
    local MG = AltStable.MailGold
    if not MG then return end
    now = now or time()
    local gold, newest = MG.All(now)
    local series = Store().mail
    for guid, c in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do
        if type(c) == "table" and c.name then
            local value = gold[guid] or 0
            local pts = series[guid]
            if type(pts) ~= "table" then pts = {}; series[guid] = pts end
            local last = pts[#pts]
            local at = math.max(newest[guid] or 0, tonumber(c.mail_read) or 0)
            if at == 0 or (last and value < last[2] and at <= last[1]) then at = now end
            AddPoint(pts, at, value)
        end
    end
end

-- A plain reading of a character's gold, before the record `c` stores it:
-- sets moneyAt, when the gold last changed (synced, so the other account's
-- history dates it). The money event and the scan both come here. A change is
-- against the last readable balance: the record's, or the history's last
-- point once a secret reading has cleared the record's. Then a balance read
-- again unchanged keeps the date it had (Codex follow-up on #588: a gain
-- before midnight, a secret scan, the same gold after midnight isn't today's).
function G.StampMoney(guid, c, money, now)
    money = Plain(money)
    if type(c) ~= "table" or money == nil then return end
    local known, knownAt = Plain(c.money), nil
    if known == nil then
        local s = rawget(_G, "AltStableGoldHistory")
        local pts = type(s) == "table" and type(s.chars) == "table" and s.chars[guid]
        local last = type(pts) == "table" and pts[#pts]
        if last then known, knownAt = last[2], last[1] end
    end
    if money ~= known then
        c.moneyAt = now
    elseif c.moneyAt == nil then
        c.moneyAt = knownAt or now
    end
end

-- Every character's current gold, as Note does for one.
function G.NoteAll()
    for guid in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do G.Note(guid) end
    G.NoteMail()
end

function G.Forget(guid)
    local s = rawget(_G, "AltStableGoldHistory")
    if type(s) == "table" and type(s.chars) == "table" then s.chars[guid] = nil end
    if type(s) == "table" and type(s.mail) == "table" then s.mail[guid] = nil end
end

-- A series' value at `t`: its last point at or before then, else its first
-- (held since before it was first seen). nil with no point.
local function PointAt(series, guid, t)
    local pts = type(series) == "table" and series[guid]
    if type(pts) ~= "table" or #pts == 0 then return nil end
    local v = pts[1][2]
    for i = 1, #pts do
        if pts[i][1] > t then break end
        v = pts[i][2]
    end
    return v
end

-- A character's gold at `t`, what it had in the mail included. nil with no
-- point of the gold it carries.
function G.ValueAt(guid, t)
    local s = rawget(_G, "AltStableGoldHistory")
    if type(s) ~= "table" then return nil end
    local v = PointAt(s.chars, guid, t)
    return v and v + (PointAt(s.mail, guid, t) or 0)
end

-- The total at `t` over the counted characters with a point.
function G.TotalAt(t)
    local total, any, filter = 0, false, Scope()
    for guid, c in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do
        if Counted(guid, c, filter) then
            local v = G.ValueAt(guid, t)
            if v then total, any = total + v, true end
        end
    end
    return any and total or nil
end

-- How many counted characters the totals carry at their last point because
-- their gold can't be read now (a secret): the gold tooltip's headline leaves
-- them out, the history's totals don't (Codex review of #602).
function G.Carried()
    local s = rawget(_G, "AltStableGoldHistory")
    local chars = type(s) == "table" and type(s.chars) == "table" and s.chars or {}
    local n, filter = 0, Scope()
    for guid, c in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do
        local pts = chars[guid]
        if Counted(guid, c, filter) and Plain(c.money) == nil and type(pts) == "table" and pts[1] then n = n + 1 end
    end
    return n
end

-- The weekly reset this week began with, and the label for it. The last 7
-- days when the client gives nothing usable.
function G.WeekStart(now)
    local api = rawget(_G, "C_DateAndTime")
    local left = api and api.GetSecondsUntilWeeklyReset and Plain(api.GetSecondsUntilWeeklyReset())
    if left and left > 0 and left <= WEEK then return now + left - WEEK, "This week" end
    return now - WEEK, "Last 7 days"
end

-- { session, today, week, weekLabel }, each the change in copper; nil with no
-- history at all.
function G.Changes(now)
    now = now or time()
    local current = G.TotalAt(now)
    if current == nil then return nil end
    local weekStart, weekLabel = G.WeekStart(now)
    local function Since(t) return current - (G.TotalAt(t) or current) end
    return {
        session = Since(SESSION_START),
        today = Since(Midnight(now)),
        week = Since(weekStart),
        weekLabel = weekLabel,
    }
end

-- The chart (#507, part 2): the total at the close of each of `count` local
-- days, `step` days apart, the last one today (its total now). Oldest first;
-- nil for a day that closed before the first point of any counted character,
-- since nothing was known then (a character's first point counts as held all
-- along only once it is seen). Days are built from the calendar date, as
-- Midnight is, so a day the clocks change is still one day.
-- Returns { values = {...}, count, low, high, known }: known is how many days
-- have a total; low and high are theirs (nil when none).
function G.Series(count, step, now)
    now = now or time()
    local values, low, high, known = {}, nil, nil, 0
    local first
    local s, filter = rawget(_G, "AltStableGoldHistory"), Scope()
    for guid, c in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do
        local pts = Counted(guid, c, filter) and type(s) == "table" and type(s.chars) == "table" and s.chars[guid]
        if type(pts) == "table" and pts[1] and (first == nil or pts[1][1] < first) then first = pts[1][1] end
    end
    local d = date("*t", now)
    -- Noon of the day `back` days ago, then its midnight: noon is never skipped.
    local function DayStart(back)
        return Midnight(time({ year = d.year, month = d.month, day = d.day - back, hour = 12, min = 0, sec = 0 }))
    end
    for i = 1, count do
        local back = (count - i) * step
        local close = (back == 0) and now or (DayStart(back - 1) - 1)
        local v = (first and close >= first) and G.TotalAt(close) or nil
        values[i] = v
        if v then
            known = known + 1
            if low == nil or v < low then low = v end
            if high == nil or v > high then high = v end
        end
    end
    return { values = values, count = count, low = low, high = high, known = known }
end

-- Whether the gold history shows (Options, "Gold history"): on unless
-- switched off. Off hides the lines and the chart everywhere; the points are
-- still written, so turning it back on loses nothing and starts with no gap.
function AltStable.GoldHistoryShown()
    return not (type(AltStableConfig) == "table" and AltStableConfig.goldHistory == false)
end

-- Older points thinned (one per local day past FINE_DAYS), the oldest dropped,
-- and the characters no longer in AltStableDB (forgotten) dropped.
local function CompactSeries(chars, now)
    local fine, keep = now - FINE_DAYS * 86400, now - KEEP_DAYS * 86400
    for guid, pts in pairs(chars) do
        if type(AltStableDB) == "table" and AltStableDB[guid] == nil or type(pts) ~= "table" then
            chars[guid] = nil
        else
            local out = {}
            for i, p in ipairs(pts) do
                local t = p[1]
                local nextP = pts[i + 1]
                local keepIt
                if t >= fine then
                    keepIt = true
                elseif t >= keep then
                    -- The day's last: the next point is another day, or fine.
                    keepIt = not nextP or nextP[1] >= fine or DayKey(nextP[1]) ~= DayKey(t)
                else
                    -- The last one before the cut stays, so a total then reads it.
                    keepIt = not nextP or nextP[1] >= keep
                end
                if keepIt then out[#out + 1] = p end
            end
            chars[guid] = out
        end
    end
end

function G.Compact(now)
    now = now or time()
    local s = Store()
    CompactSeries(s.chars, now)
    CompactSeries(s.mail, now)
end

G._test = {
    SetSessionStart = function(t) SESSION_START = t end,
    SessionStart = function() return SESSION_START end,
}

-- At login: thinned, then every record's current gold (the character played
-- is noted again by its scan).
local loginFrame = CreateFrame("Frame")
loginFrame:RegisterEvent("PLAYER_LOGIN")
loginFrame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    G.Compact()
    G.NoteAll()
end)
