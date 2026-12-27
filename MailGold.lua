------------------------------------------------------------
-- MailGold.lua - gold waiting in the mail (#604)
--
-- Gold mailed to one of your own characters leaves the sender at once and
-- reaches the receiver when the mail is collected. Until then it is counted
-- for the receiver, so the totals don't drop and the gold history doesn't show
-- a loss one day and a gain another. Two parts, per receiver:
--   - what its inbox held when last read, auction money and other players'
--     included, each mail's gold until that mail expires;
--   - what your characters mailed, or returned, to it that no read has seen.
--
-- On the character's record, synced with it (^mail_):
--   mail_v      1: scanned by a version that keeps the rest (Scanner.lua)
--   mail_at     when its inbox was last read
--   mail_read   when it was last read WHOLE: ends every send before it
--   mail_golds  "<expires>,<copper>;...", the inbox's gold by mail
--   mail_seen   "<sender>,<read>,<copper>,<expires>[,r];...": gold from our own
--               characters seen in reads that weren't whole (the game shows 100
--               mails), "r" on a returned mail. Each ends one send, also one that syncs later, so it
--               outlives the next whole read by KEEP
--   mail_sent   "<receiver>,<at>,<copper>[,r];...", what it sent, "r" for a
--               mail it returned (its balance never had that gold). On the SENDER's
--               record, never the receiver's: each character writes only its
--               own, which sync ownership rests on
-- A send stops counting after 31 days, when the game has returned it (a letter
-- of 2026-12-27 expired 31 days after its send, to the minute). One that is over
-- stays on the record for KEEP, for the other account's history.
--
-- Money on the draft is readable in the SendMail post-hook and gone by
-- MAIL_SEND_SUCCESS; a ReturnInboxItem post-hook still finds the mail, which
-- leaves the inbox 0.12-0.37 s later (both measured: References
-- PORTING-TBC-TO-FOREVER.md, "Mail"). A COD asks for money and carries none:
-- what is paid for it counts from the seller's next mailbox visit.
------------------------------------------------------------

local M = {}
AltStable.MailGold = M

local TTL = 31 * 86400     -- a player's mail; the Auction House's has 30
M.TTL = TTL
local KEEP = 7 * 86400
local SAME = 120           -- a mail's expiry, read twice, agrees within this
local pending              -- { to, copper }, from the SendMail post-hook
local returning = {}       -- { to, copper, count }: returned, still in the inbox
local newVisit = false     -- a mailbox opened, its inbox not read yet

local function Plain(v) return AltStable.API.PlainNumber(v) end

local function Records()
    return type(AltStableDB) == "table" and AltStableDB or {}
end

-- "a,1,2;b,3,4" as { { "a", 1, 2 }, { "b", 3, 4 } }.
local function Rows(s)
    local out = {}
    if type(s) ~= "string" then return out end
    for row in s:gmatch("[^;]+") do
        local r = {}
        for v in row:gmatch("[^,]+") do r[#r + 1] = tonumber(v) or v end
        out[#out + 1] = r
    end
    return out
end

local function Text(rows)
    local out = {}
    for i, r in ipairs(rows) do out[i] = table.concat(r, ",") end
    return #out > 0 and table.concat(out, ";") or nil
end

-- An own account on an AltStable from before #604: it keeps the inbox's sum
-- and never says when it read it.
function M.Legacy(char) return not (char.scannedHere or char.mail_v) end

-- The inbox's gold at `t`, by the last read. A record with only the sum (an
-- older version's, or not visited since) counts it until its soonest mail
-- expires: past that, how much is left isn't known.
function M.HeldAt(char, t)
    if type(char.mail_golds) == "string" then
        local sum = 0
        for _, r in ipairs(Rows(char.mail_golds)) do
            if r[1] > t then sum = sum + r[2] end
        end
        return sum
    end
    local soonest = tonumber(char.mail_expiry)
    return soonest and soonest > t and Plain(char.mail_money) or 0
end

-- The moments after `from`, up to `to`, when some of it expires, in order.
function M.Expiries(char, from, to)
    local out = {}
    for _, r in ipairs(Rows(char.mail_golds)) do
        if r[1] > from and r[1] <= to then out[#out + 1] = r[1] end
    end
    if #out == 0 and type(char.mail_golds) ~= "string" then
        local e = tonumber(char.mail_expiry)
        if e and e > from and e <= to then out[1] = e end
    end
    table.sort(out)
    return out
end

-- When the receiver is known to have read its whole inbox, or nil. A legacy
-- one's gold moving is taken for its mail being collected: the total may then
-- miss gold still waiting, and never counts it twice.
function M.ReadAt(char)
    return tonumber(char.mail_read) or (M.Legacy(char) and tonumber(char.moneyAt)) or nil
end

-- Every send on record: { from, to, at, copper, stop }, stop when it stopped
-- counting, nil while it counts.
function M.Sends(now)
    now = now or time()
    local out = {}
    for from, c in pairs(Records()) do
        if type(c) == "table" and c.name then
            for _, r in ipairs(Rows(c.mail_sent)) do
                local e = { from = from, to = r[1], at = r[2], copper = r[3], returned = r[4] == "r" or nil }
                if now - e.at > TTL then e.stop = e.at + TTL end
                out[#out + 1] = e
            end
        end
    end
    table.sort(out, function(a, b) return a.at < b.at end)
    -- Seen in a read that wasn't whole: each ends one send, the one whose expiry
    -- is nearest its own. Up to an hour later: a mail to another account may be
    -- held that long. No other is taken for it: the right one may not have synced
    -- yet. How long a returned mail lasts isn't measured, so it can be any return.
    local matched = {}
    for guid, c in pairs(Records()) do
        for _, seen in ipairs(type(c) == "table" and Rows(c.mail_seen) or {}) do
            local best, off
            for _, e in ipairs(out) do
                if not matched[e] and e.to == guid and e.returned == (seen[5] == "r" or nil) and e.from == seen[1] and e.copper == seen[3] and e.at <= seen[2] then
                    local held = seen[4] - TTL - e.at
                    local d = math.abs(held)
                    if (e.returned or held >= -SAME and held <= 3600 + SAME) and (not off or d < off) then best, off = e, d end
                end
            end
            if best then
                matched[best] = true
                best.stop = math.min(best.stop or seen[2], seen[2])
            end
        end
    end
    -- Whatever comes first ends it: seen, the inbox read whole, or 31 days.
    for _, e in ipairs(out) do
        local to = Records()[e.to]
        local read = type(to) == "table" and M.ReadAt(to)
        if read and read >= e.at then e.stop = math.min(e.stop or read, read) end
    end
    return out
end

-- { [guid] = copper } for every character with gold in the mail, and the part
-- of it in the inbox as last read.
function M.All(now, sends)
    now = now or time()
    local gold, inbox = {}, {}
    for _, e in ipairs(sends or M.Sends(now)) do
        if not e.stop then gold[e.to] = (gold[e.to] or 0) + e.copper end
    end
    for guid, c in pairs(Records()) do
        if type(c) == "table" and c.name then
            local held = M.HeldAt(c, now)
            -- An inbox with only its sum (an older version's read, before an
            -- upgrade too) may already hold the sends: the larger of the two.
            if type(c.mail_golds) ~= "string" then held = math.max(0, held - (gold[guid] or 0)) end
            if held > 0 then
                inbox[guid] = held
                gold[guid] = (gold[guid] or 0) + held
            end
        end
    end
    return gold, inbox
end

function M.Changed()
    if AltStable.GoldHistory then AltStable.GoldHistory.NoteMail() end
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

-- The played character sent `copper` to `to`. Its sends over for KEEP go at the
-- same time, but not one ended by mail_seen: that would leave the receiver
-- ending another of the same amount.
-- at: when the gold left, now when not given.
local function Record(to, copper, at, returned)
    local me = UnitGUID("player")
    local c = me and Records()[me]
    if type(c) ~= "table" or to == me then return false end
    local now, keep = time(), {}
    for _, r in ipairs(Rows(c.mail_sent)) do
        local rec = Records()[r[1]]
        local read = type(rec) == "table" and M.ReadAt(rec) or 0
        -- When it was over: the first read known, not the latest.
        local over
        if r[2] <= read then
            over = AltStable.GoldHistory and AltStable.GoldHistory.SendStop(me, r[1], r[2], r[3]) or read
            over = math.min(over, r[2] + TTL)
        elseif now - r[2] > TTL then
            over = r[2] + TTL
        end
        if type(rec) == "table" and (not over or now - over <= KEEP) then keep[#keep + 1] = r end
    end
    keep[#keep + 1] = { to, at or now, copper, returned and "r" or nil }
    c.mail_sent = Text(keep)
    AltStable.TouchCharacter(me)
    return true
end

-- The same gold mails, their expiry apart by no more than two readings give.
local function SameGolds(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i][2] ~= b[i][2] or math.abs(a[i][1] - b[i][1]) > SAME then return false end
    end
    return true
end

local function ExpiresAt(m, now)
    return m.daysLeft and LibStub("LibMailbox-1.0", true).Expires(m.daysLeft, now) or 0
end

-- The mails like `r`: its sender, gold and expiry. The expiry tells it from an
-- older one that takes its place among the 100 shown.
local function CountMails(mails, r, now)
    local n = 0
    for _, m in ipairs(mails) do
        if not m.secret and m.sender == r.sender and Plain(m.money) == r.copper
           and math.abs(ExpiresAt(m, now) - r.expires) <= SAME then n = n + 1 end
    end
    return n
end

-- The inbox last read is about to be replaced: the history first takes what has
-- expired in it since, which only this copy still dates.
function M.BeforeReplaced(char, now)
    if AltStable.GoldHistory and #M.Expiries(char, tonumber(char.mail_at) or 0, now) > 0 then
        AltStable.GoldHistory.NoteMail(now)
    end
end

-- ScanMail (Core.lua) read the headers into `char`; `changed`: its summary
-- moved. The read is kept then, at a visit's first read, and when the gold in
-- it moved. True when something was written.
function M.InboxRead(char, scan, changed, now)
    M.BeforeReplaced(char, now)
    local LM = LibStub("LibMailbox-1.0", true)
    local golds, own = {}, {}
    for _, m in ipairs(scan.mails) do
        local copper = not m.secret and Plain(m.money)
        if copper and copper > 0 and m.daysLeft and m.daysLeft > 0 then
            local expires = LM.Expires(m.daysLeft, now)
            golds[#golds + 1] = { expires, copper }
            local from = AltStable.OwnCharacterGuid(m.sender)
            if from then own[#own + 1] = { from, now, copper, expires, m.wasReturned and "r" or nil } end
        end
    end
    if type(char.mail_golds) ~= "string" or not SameGolds(Rows(char.mail_golds), golds) then
        char.mail_golds = Text(golds) or ""
        changed = true
    end
    local whole = (tonumber(scan.loaded) or 0) >= (tonumber(scan.total) or 0)
    local seen = Rows(char.mail_seen)
    if not whole then
        local used = {}
        for _, o in ipairs(own) do
            local known
            for i, s in ipairs(seen) do
                if not used[i] and s[1] == o[1] and s[3] == o[3] and s[5] == o[5] and math.abs(s[4] - o[4]) <= SAME then
                    known = i
                    break
                end
            end
            if not known then
                seen[#seen + 1] = o
                known, changed = #seen, true
            end
            used[known] = true
        end
    end
    for i = #seen, 1, -1 do
        if now - seen[i][2] > (whole and KEEP or TTL) then
            table.remove(seen, i)
            changed = true
        end
    end
    char.mail_seen = Text(seen)
    changed = changed or newVisit
    newVisit = false
    if changed then
        char.mail_at = now
        if whole then char.mail_read = now end
    end
    -- A returned mail counts for its sender once it has left this inbox.
    for i = #returning, 1, -1 do
        local r = returning[i]
        if CountMails(scan.mails, r, now) < r.count then
            table.remove(returning, i)
            if Record(r.to, r.copper, now, true) then changed = true end
        end
    end
    return changed
end

local function OnSend(recipient)
    pending = nil
    local copper = Plain(GetSendMailMoney())
    local to = copper and copper > 0 and AltStable.OwnCharacterGuid(recipient)
    if to then pending = { to = to, copper = copper, money = Plain(GetMoney()), at = time() } end
end

-- Alike mails already on their way out: the next one leaves one fewer.
local function Waiting(new)
    local n = 0
    for _, r in ipairs(returning) do
        if r.sender == new.sender and r.copper == new.copper and math.abs(r.expires - new.expires) <= SAME then n = n + 1 end
    end
    return n
end

local function OnReturn(index)
    local LM = LibStub and LibStub("LibMailbox-1.0", true)
    if not (LM and LM.Ready()) then return end
    local mails = LM.ScanInbox().mails or {}
    for _, m in ipairs(mails) do
        if m.index == index then
            local copper = not m.secret and Plain(m.money)
            local to = copper and copper > 0 and AltStable.OwnCharacterGuid(m.sender)
            if to then
                local now = time()
                local r = { to = to, copper = copper, sender = m.sender, expires = ExpiresAt(m, now) }
                r.count = CountMails(mails, r, now) - Waiting(r)
                returning[#returning + 1] = r
            end
            return
        end
    end
end

-- When the gold left: the balance's own date when it already shows it, so the
-- history finds that balance and never an earlier one.
local function LeftAt(p)
    local c = Records()[UnitGUID("player")]
    local money, at = c and Plain(c.money), c and tonumber(c.moneyAt)
    if money and at and p.money and at >= p.at and money <= p.money - p.copper then return at end
    return time()
end

-- Post-hooks: an error here must never surface from Blizzard's own send.
if type(rawget(_G, "SendMail")) == "function" then
    hooksecurefunc("SendMail", function(recipient) pcall(OnSend, recipient) end)
end
if type(rawget(_G, "ReturnInboxItem")) == "function" then
    hooksecurefunc("ReturnInboxItem", function(index) pcall(OnReturn, index) end)
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("MAIL_SHOW")
frame:RegisterEvent("MAIL_SEND_SUCCESS")
frame:RegisterEvent("MAIL_FAILED")
frame:SetScript("OnEvent", function(_, event)
    if event == "MAIL_SHOW" then
        newVisit, pending = true, nil
        wipe(returning)
    else
        local p = pending
        pending = nil
        if event == "MAIL_FAILED" then wipe(returning) end
        if p and event == "MAIL_SEND_SUCCESS" and Record(p.to, p.copper, LeftAt(p)) then M.Changed() end
    end
end)
