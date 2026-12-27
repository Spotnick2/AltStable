------------------------------------------------------------
-- MailGold.lua - gold waiting in the mail (#604)
--
-- Gold mailed to one of your own characters leaves the sender at once and
-- reaches the receiver when the mail is collected. Until then it is counted
-- for the receiver, so the totals don't drop and the gold history doesn't show
-- a loss one day and a gain another. Two parts, per receiver:
--   - what its inbox held at its last mailbox visit: mail_money (Core.lua's
--     ScanMail), auction money and other players' included, while MailState
--     still believes that mail is there;
--   - what your characters mailed, or returned, to it since that visit.
--
-- A send is kept on the SENDER's record, never written into the receiver's:
-- each character writes only its own, which sync ownership rests on. So
-- mail_sent = "<guid>,<at>,<copper>" joined by ";", and mail_read is when the
-- receiver's inbox was last read: a later read has seen the mail itself. Both
-- sync with the record (^mail_). A send stops counting after 30 days, when the
-- game has returned it.
--
-- Money on the draft is readable in the SendMail post-hook and gone by
-- MAIL_SEND_SUCCESS; a ReturnInboxItem post-hook still finds the mail (both
-- measured: References PORTING-TBC-TO-FOREVER.md, "Mail"). A COD asks for
-- money and carries none: what is paid for it counts from the seller's next
-- mailbox visit.
------------------------------------------------------------

local M = {}
AltStable.MailGold = M

local TTL = 30 * 86400
local pending              -- { to, copper }, from the SendMail post-hook
local newVisit = false     -- a mailbox opened, its inbox not read yet

local function Plain(v) return AltStable.API.PlainNumber(v) end

local function Records()
    return type(AltStableDB) == "table" and AltStableDB or {}
end

-- { { to, at, copper }, ... } from a record's mail_sent.
local function Sends(char)
    local out = {}
    local s = char.mail_sent
    if type(s) ~= "string" then return out end
    for to, at, copper in s:gmatch("([^,;]+),(%d+),(%d+)") do
        out[#out + 1] = { to = to, at = tonumber(at), copper = tonumber(copper) }
    end
    return out
end

local function Live(e, now)
    if now - e.at > TTL then return false end
    local to = Records()[e.to]
    if type(to) ~= "table" then return true end
    local read = tonumber(to.mail_read)
    -- An own account on an AltStable from before #604 never says when it read
    -- its inbox. Its gold moving after the send is taken for the mail being
    -- collected: the total may then miss the gold, but never counts it twice.
    if not read and not to.scannedHere then read = tonumber(to.moneyAt) end
    return e.at > (read or 0)
end

-- { [guid] = copper } for every character with gold in the mail, and
-- { [guid] = when the newest send still counted left }.
function M.All(now)
    now = now or time()
    local gold, newest = {}, {}
    for guid, c in pairs(Records()) do
        if type(c) == "table" and c.name then
            local held = Plain(c.mail_money)
            if held and held > 0 and AltStable.MailState(c, now) then gold[guid] = (gold[guid] or 0) + held end
            for _, e in ipairs(Sends(c)) do
                if Live(e, now) then
                    gold[e.to] = (gold[e.to] or 0) + e.copper
                    newest[e.to] = math.max(newest[e.to] or 0, e.at)
                end
            end
        end
    end
    return gold, newest
end

local function Changed()
    if AltStable.GoldHistory then AltStable.GoldHistory.NoteMail() end
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

-- The played character sent `copper` to `to`. Its sends that no longer count
-- go at the same time.
local function Record(to, copper)
    local me = UnitGUID("player")
    local c = me and Records()[me]
    if type(c) ~= "table" or to == me then return end
    local now, keep = time(), {}
    for _, e in ipairs(Sends(c)) do
        if Live(e, now) and Records()[e.to] then keep[#keep + 1] = e.to .. "," .. e.at .. "," .. e.copper end
    end
    keep[#keep + 1] = string.format("%s,%d,%d", to, now, copper)
    c.mail_sent = table.concat(keep, ";")
    AltStable.TouchCharacter(me)
    Changed()
end

-- ScanMail read the inbox into `char`; `changed`: something in it moved.
-- Stamped then, and at a visit's first read even when nothing did: the read is
-- what stops a send from counting beside the gold it became. True when stamped.
function M.InboxRead(char, changed)
    if not (changed or newVisit) then return false end
    newVisit = false
    char.mail_read = time()
    return true
end
M.Changed = Changed

local function OnSend(recipient)
    pending = nil
    local copper = Plain(GetSendMailMoney())
    local to = copper and copper > 0 and AltStable.OwnCharacterGuid(recipient)
    if to then pending = { to = to, copper = copper } end
end

local function OnReturn(index)
    local LM = LibStub and LibStub("LibMailbox-1.0", true)
    if not (LM and LM.Ready()) then return end
    for _, m in ipairs(LM.ScanInbox().mails or {}) do
        if m.index == index then
            local copper = not m.secret and Plain(m.money)
            local to = copper and copper > 0 and AltStable.OwnCharacterGuid(m.sender)
            if to then Record(to, copper) end
            return
        end
    end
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
    else
        local p = pending
        pending = nil
        if p and event == "MAIL_SEND_SUCCESS" then Record(p.to, p.copper) end
    end
end)
