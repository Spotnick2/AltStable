------------------------------------------------------------
-- test_mailgold.lua - gold waiting in the mail (#604, MailGold.lua)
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

-- The send draft and the inbox, as the client reads them.
local draftMoney, inbox, total = 0, {}, nil     -- total: more than the game shows
GetSendMailMoney = function() return draftMoney end
ReturnInboxItem = function() end
GetInboxNumItems = function() return #inbox, total or #inbox end
GetInboxHeaderInfo = function(i)
    local m = inbox[i]
    if not m or m.missing then return nil end
    return nil, nil, m.sender, "subject", m.money or 0, m.cod or 0, m.days or 31, 0, true, m.returned
end
GetInboxItem = function() return nil end
GetInboxItemLink = function() return nil end

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("tests/libshowcase.lua"); LoadShowcase("AltStable")
dofile("Theme.lua")
dofile("Skin.lua")
dofile("Prompt.lua")
assert(loadfile("Core.lua"))()
dofile("tests/libmailbox.lua"); LoadMailbox()
dofile("Scanner.lua")
dofile("Played.lua")
dofile("LegacyTalents.lua")
dofile("Reputations.lua")
dofile("Config.lua")
dofile("WorldBuffs.lua")
dofile("Toasts.lua")
dofile("Columns.lua")
dofile("Cooldowns.lua")
dofile("RowRenderer.lua")
dofile("CharacterMenu.lua")
dofile("ItemActions.lua")
dofile("SidebarLayout.lua"); dofile("Filter.lua"); dofile("SheetUI.lua")
dofile("MailGold.lua")
dofile("GoldHistory.lua")
dofile("GoldTooltip.lua")
AltStable.FormatMoney = function(c) return "m" .. tostring(c) end

local M, G, T = AltStable.MailGold, AltStable.GoldHistory, AltStable._test
local ME, B, C = UnitGUID("player"), "Player-1-0000000B", "Player-1-0000000C"
local GOLD, DAY, NOW = 10000, 86400, WoW.now

AltStableConfig.enableOpenAnimation = false
AltStableConfig.sheetGroupByRealm = false

local function In(guid) return (M.All())[guid] or 0 end
local function Total() local t = AltStable.CharacterTotals(); return t.money + t.mail end
local function reset()
    WoW.now = NOW
    WoW.fire("MAIL_SHOW")          -- forgets a pending send
    AltStableGoldHistory = nil
    AltStableConfig.hiddenCharacters = {}
    AltStableDB = {
        [ME] = { guid = ME, name = "Kalden Selwyn", class = "MAGE",  level = 60, money = 100 * GOLD,
                 lastUpdate = NOW - DAY, scannedHere = true },
        [B]  = { guid = B, name = "Eldwyn Moon", class = "PRIEST",   level = 60, money = 10 * GOLD,
                 lastUpdate = NOW - DAY, moneyAt = NOW - DAY, scannedHere = true },
        [C]  = { guid = C, name = "Kalmor Sun", class = "WARRIOR",   level = 60, money = 1 * GOLD,
                 lastUpdate = NOW - DAY, scannedHere = true },
    }
    inbox, draftMoney, total = {}, 0, nil
    G._test.SetSessionStart(NOW - 60)
    G.NoteAll()
end
local function Send(to, copper, result)
    draftMoney = copper
    SendMail(to, "subject", "")
    draftMoney = 0
    if result ~= "MAIL_FAILED" then
        AltStableDB[ME].money = AltStableDB[ME].money - copper
        G.Note(ME, WoW.now)
    end
    WoW.fire(result or "MAIL_SEND_SUCCESS")
end

------------------------------------------------------------
-- A send counts for its receiver at once
------------------------------------------------------------
reset()
WoW.now = NOW + 100
Send("Eldwyn Moon", 30 * GOLD)
eq("gold mailed to an alt is in its mail", In(B), 30 * GOLD)
eq("  the total doesn't move", Total(), 111 * GOLD)
eq("  apart from the gold carried", AltStable.CharacterTotals().mail, 30 * GOLD)
eq("  the receiver's own record isn't touched", AltStableDB[B].lastUpdate, NOW - DAY)
eq("  the sender's is, for the sync", AltStableDB[ME].lastUpdate, NOW + 100)
eq("  the history shows no change", G.Changes(NOW + 101).session, 0)
eq("  nor today", G.Changes(NOW + 101).today, 0)
Send("eldwyn moon-Somewhere", 5 * GOLD)
eq("a second one adds up, whatever the case and realm", In(B), 35 * GOLD)
Send("Total Stranger", 7 * GOLD)
eq("a stranger is nobody of ours: the gold is gone", Total(), 104 * GOLD)
eq("  the history says so", G.Changes(NOW + 101).session, -7 * GOLD)
Send("Kalden Selwyn", 1 * GOLD)
eq("nothing to oneself", In(ME), 0)

reset()
Send("Eldwyn Moon", 30 * GOLD, "MAIL_FAILED")
WoW.fire("MAIL_SEND_SUCCESS")
eq("a send that failed isn't counted, nor by the next success", In(B), 0)
Send("Eldwyn Moon", 0)
eq("no gold on it (items, or a COD): nothing", AltStableDB[ME].mail_sent, nil)
draftMoney = WoW.secret(5)
SendMail("Eldwyn Moon", "subject", "")
WoW.fire("MAIL_SEND_SUCCESS")
eq("an amount the client withholds: nothing", AltStableDB[ME].mail_sent, nil)

------------------------------------------------------------
-- The receiver's mailbox: read, then collected
------------------------------------------------------------
reset()
WoW.now = NOW + 100
AltStableDB[B].mail_sent = ME .. "," .. (NOW + 100) .. "," .. 20 * GOLD   -- B mailed us 20g
AltStableDB[B].money, AltStableDB[B].moneyAt = 0, NOW + 100
G.Note(B); G.NoteMail()
eq("(20g on its way to us)", In(ME), 20 * GOLD)
local before = Total()
WoW.now = NOW + 200
inbox = { { sender = "Eldwyn Moon", money = 20 * GOLD } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
eq("the mailbox read: the inbox's gold, not the send as well", In(ME), 20 * GOLD)
eq("  the total is the same", Total(), before)
eq("  stamped", AltStableDB[ME].mail_read, NOW + 200)
WoW.now = NOW + 260
inbox[1].days = 31 - 60 / DAY      -- a minute less, as the client says
T.ScanMail()
eq("  not again while nothing changes", AltStableDB[ME].mail_read, NOW + 200)
inbox = {}
AltStableDB[ME].money = 120 * GOLD
G.Note(ME, WoW.now); T.ScanMail()
eq("collected: nothing in the mail", In(ME), 0)
eq("  the total is still the same", Total(), before)
eq("  and so is the history's", G.TotalAt(NOW + 261), before)

-- Collected between two reads: the visit's first read finds an empty inbox.
reset()
AltStableDB[B].mail_sent = ME .. "," .. (NOW - 50) .. "," .. 20 * GOLD
WoW.fire("MAIL_SHOW")
T.ScanMail()
eq("a first read that finds nothing still ends the send", In(ME), 0)
inbox = { { sender = "x", missing = true } }
AltStableDB[B].mail_sent = ME .. "," .. (NOW + 5) .. "," .. 20 * GOLD
WoW.now = NOW + 10
WoW.fire("MAIL_SHOW"); T.ScanMail()
eq("an inbox that can't be read ends nothing", In(ME), 20 * GOLD)

-- Money from others, and mail that is gone.
reset()
AltStableDB[C].mail_count, AltStableDB[C].mail_money, AltStableDB[C].mail_expiry = 1, 9 * GOLD, NOW + DAY
eq("auction money waiting counts too", In(C), 9 * GOLD)
WoW.now = NOW + 2 * DAY
eq("  until its mail has expired", In(C), 0)

------------------------------------------------------------
-- A return goes back to its sender
------------------------------------------------------------
reset()
inbox = { { sender = "Someone Else", money = 3 }, { sender = "Kalmor Sun", money = 4 * GOLD } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
before = Total()
ReturnInboxItem(2)
eq("a return counts for nobody else while it's still in this inbox", Total(), before)
T.ScanMail()
eq("  nor when an update comes before it has left", Total(), before)
table.remove(inbox, 2)
WoW.now = NOW + 1
T.ScanMail()
eq("gold returned to an alt is in its mail", In(C), 4 * GOLD)
eq("  the total is the same", Total(), before)
ReturnInboxItem(1)
eq("  to a stranger: nobody's", AltStableDB[ME].mail_sent, C .. "," .. (NOW + 1) .. "," .. 4 * GOLD .. ",r")

for _, days in ipairs({ 31, 9 }) do     -- the same expiry, or another
    reset()
    inbox = { { sender = "Kalmor Sun", money = GOLD }, { sender = "Kalmor Sun", money = GOLD, days = days } }
    WoW.fire("MAIL_SHOW"); T.ScanMail()
    ReturnInboxItem(2); ReturnInboxItem(1)
    table.remove(inbox, 2); T.ScanMail()
    eq("two alike returned, one gone: one counted", In(C), GOLD)
    table.remove(inbox, 1); T.ScanMail()
    eq("  then both", In(C), 2 * GOLD)
end
inbox = { { sender = "Kalmor Sun", money = GOLD } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
ReturnInboxItem(1)
WoW.fire("MAIL_FAILED")
inbox = {}; T.ScanMail()
eq("a refused return, then collected: not returned", In(C), 2 * GOLD)

------------------------------------------------------------
-- Each mail's gold has its own expiry
------------------------------------------------------------
reset()
inbox = { { sender = "Auction House", money = 20 * GOLD, days = 2 }, { sender = "Auction House", money = 5 * GOLD, days = 9 } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
eq("two mails with gold", In(ME), 25 * GOLD)
WoW.now = NOW + 3 * DAY
eq("  one expired: the other's still counts", In(ME), 5 * GOLD)
WoW.now = NOW + 12 * DAY
eq("  both expired: nothing, whatever the mail count says", In(ME), 0)
G.NoteMail()
eq("  the history drops each when it expired", G.TotalAt(NOW + DAY) - G.TotalAt(NOW + 5 * DAY), 20 * GOLD)
eq("    and the other", G.TotalAt(NOW + 5 * DAY) - G.TotalAt(NOW + 10 * DAY), 5 * GOLD)

------------------------------------------------------------
-- More mail than the game shows
------------------------------------------------------------
reset()
AltStableDB[B].mail_sent = ME .. "," .. (NOW - 90) .. "," .. 20 * GOLD .. ";" .. ME .. "," .. (NOW - 80) .. "," .. 3 * GOLD
total = 60
inbox = { { sender = "Eldwyn Moon", money = 3 * GOLD }, { sender = "Auction House", money = 7 * GOLD } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
eq("a read that isn't whole keeps the send it didn't show, once each", In(ME), 30 * GOLD)
eq("  it isn't a whole read", AltStableDB[ME].mail_read, nil)
local seen = AltStableDB[ME].mail_seen
WoW.now = NOW + 60
inbox[1].days = 31 - 60 / DAY; inbox[2].days = 31 - 60 / DAY
T.ScanMail()
eq("  the same mail seen again is one mail", AltStableDB[ME].mail_seen, seen)
table.remove(inbox, 1); T.ScanMail()
eq("  collected: gone, the hidden one still counted", In(ME), 27 * GOLD)
AltStableDB[C].mail_sent = ME .. "," .. (NOW - 70) .. "," .. 7 * GOLD
eq("  (one from another character isn't taken for a mail seen)", In(ME), 34 * GOLD)
AltStableDB[C].mail_sent = nil
AltStableDB[B].mail_sent = AltStableDB[B].mail_sent .. ";" .. ME .. "," .. (NOW + 70) .. "," .. 3 * GOLD
eq("  nor a send later than the read", In(ME), 30 * GOLD)
WoW.now = NOW + 80
total, inbox = nil, { { sender = "Eldwyn Moon", money = 20 * GOLD } }
T.ScanMail()
eq("the whole inbox read: what it holds, nothing else", In(ME), 20 * GOLD)
check("  what was seen is kept a week, for sends that sync late", AltStableDB[ME].mail_seen ~= nil)
WoW.now = NOW + 8 * DAY
T.ScanMail()
eq("  then goes", AltStableDB[ME].mail_seen, nil)

-- What a partial read saw ends one send: that sender's, that amount, sent by then.
reset()
local function SentBy(guid, copper, ...)
    local out = {}
    for i, at in ipairs({ ... }) do out[i] = ME .. "," .. at .. "," .. copper end
    AltStableDB[guid].mail_sent = table.concat(out, ";")
end
total, inbox = 60, { { sender = "Eldwyn Moon", money = 3 * GOLD } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
eq("(3g seen, its send not synced yet)", In(ME), 3 * GOLD)
SentBy(B, 3 * GOLD, NOW - 50)
eq("the send syncs: still once", In(ME), 3 * GOLD)
SentBy(B, 3 * GOLD, NOW - 50, NOW - 40)
eq("  a second alike is another mail", In(ME), 6 * GOLD)
SentBy(B, 3 * GOLD, NOW + 5)
eq("  one sent after the read wasn't the one seen", In(ME), 6 * GOLD)
SentBy(B, 3 * GOLD)
SentBy(C, 3 * GOLD, NOW - 50)
eq("  nor one from somebody else", In(ME), 6 * GOLD)
-- In the history a send ends when it was seen, not at the whole read later.
reset()
SentBy(B, 3 * GOLD, NOW - 50)
total, inbox = 60, { { sender = "Eldwyn Moon", money = 3 * GOLD } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
WoW.now = NOW + 1000
total, inbox = nil, {}
T.ScanMail()
eq("seen, then the whole inbox read: counted once in between", G.TotalAt(NOW + 500), 114 * GOLD)

-- A partial read's mail is the send its expiry says, not the oldest alike one.
reset()
AltStableDB[ME].mail_read = NOW - 2 * DAY
SentBy(B, 5 * GOLD, NOW - 3 * DAY, NOW - DAY)
total, inbox = 120, { { sender = "Eldwyn Moon", money = 5 * GOLD, days = 30 } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
eq("two alike, the first settled: the second is the one seen", In(ME), 5 * GOLD)
AltStableDB[ME].mail_read = nil
eq("  nor the first, still waiting", In(ME), 10 * GOLD)
AltStableDB[ME].mail_seen = B .. "," .. NOW .. "," .. 5 * GOLD .. "," .. (NOW + 31 * DAY + 3600 - DAY)
eq("  one held an hour on its way", In(ME), 10 * GOLD)
SentBy(B, 5 * GOLD, NOW - 3 * DAY)
eq("  the right one not synced yet: no other is taken for it", In(ME), 10 * GOLD)
SentBy(B, 5 * GOLD, NOW - DAY - 4 * 3600)
eq("  not even one sent four hours before it", In(ME), 10 * GOLD)
SentBy(B, 5 * GOLD, NOW - DAY + 4 * 3600)
eq("    or after", In(ME), 10 * GOLD)
AltStableDB[B].mail_sent = AltStableDB[B].mail_sent .. ",r"
eq("  nor a return, for a mail that isn't one", In(ME), 10 * GOLD)
inbox[1].returned, AltStableDB[ME].mail_seen = true, nil
WoW.fire("MAIL_SHOW"); T.ScanMail()
eq("  a returned mail seen: the return, whatever its expiry", In(ME), 5 * GOLD)
SentBy(B, 5 * GOLD, NOW - DAY)
eq("    and never a send", In(ME), 10 * GOLD)
inbox[1].returned = nil; T.ScanMail()
eq("  alike but for that: another mail", select(2, AltStableDB[ME].mail_seen:gsub(";", "")), 1)
SentBy(B, 5 * GOLD, NOW - 40 * DAY)
AltStableDB[ME].mail_seen = B .. "," .. NOW .. "," .. 5 * GOLD .. "," .. (NOW - 9 * DAY)
eq("  one seen past its expiry ended then", M.Sends()[1].stop, NOW - 9 * DAY)

reset()
SentBy(B, 5 * GOLD, NOW - 1800, NOW - 60)
AltStableDB[ME].mail_seen = B .. "," .. NOW .. "," .. 5 * GOLD .. "," .. (NOW - 60 + 31 * DAY)
local list = M.Sends()
check("two alike within the hour: the nearest in time is the one seen", list[1].stop == nil and list[2].stop == NOW)
SentBy(B, 6 * GOLD, NOW - 60)
eq("  another amount isn't it", M.Sends()[1].stop, nil)

-- A send is kept a week from when it was over, not from when it left.
reset()
WoW.now = NOW + 1
Send("Eldwyn Moon", 5 * GOLD)
for _, d in ipairs({ 9, 14 }) do      -- collected on day 9, another visit on day 14
    WoW.now = NOW + d * DAY
    AltStableDB[B].mail_read = WoW.now
    G.NoteMail()
end
WoW.now = NOW + 15 * DAY
Send("Kalmor Sun", GOLD)
check("over on day 9: still on the record on day 15", AltStableDB[ME].mail_sent:find(B, 1, true) ~= nil)
WoW.now = NOW + 17 * DAY
Send("Kalmor Sun", GOLD)
check("  gone on day 17, whatever the later visits", not AltStableDB[ME].mail_sent:find(B, 1, true))
reset()
AltStableDB[ME].mail_sent = B .. "," .. (NOW - 40 * DAY) .. "," .. GOLD
AltStableDB[B].mail_read = NOW - 10
Send("Kalmor Sun", GOLD)
check("  and never past its 31 days and a week", not AltStableDB[ME].mail_sent:find(B, 1, true))

-- A gain seconds before the send isn't the balance that shows it.
reset()
AltStableDB[B].scannedHere = nil
WoW.now = NOW + DAY
AltStableDB[B].money, AltStableDB[B].moneyAt = 15 * GOLD, NOW + DAY
G.Note(B); G.NoteMail()
WoW.now = NOW + 3 * DAY
AltStableDB[B].money, AltStableDB[B].moneyAt = 6 * GOLD, NOW + 2 * DAY
AltStableDB[B].mail_sent = C .. "," .. (NOW + DAY + 3) .. "," .. 5 * GOLD .. ";" .. C .. "," .. (NOW + 2 * DAY) .. "," .. 4 * GOLD
G.Note(B); G.NoteMail()
eq("a gain 3 s before the first of two sends", G.TotalAt(NOW + 1.5 * DAY), 116 * GOLD)
eq("  after both", G.TotalAt(NOW + 2.5 * DAY), 116 * GOLD)
-- So a send is dated by the balance that lost the gold, when it's there already.
reset()
local before = GetMoney
GetMoney = function() return AltStableDB[ME].money end
local function SendAt(took, successAt)
    draftMoney = 5 * GOLD
    SendMail("Eldwyn Moon", "subject", "")
    AltStableDB[ME].money, AltStableDB[ME].moneyAt = AltStableDB[ME].money - took, WoW.now
    WoW.now = successAt
    WoW.fire("MAIL_SEND_SUCCESS")
    return M.Sends()[1].at
end
eq("dated by the balance that lost the gold", SendAt(5 * GOLD + 30, NOW + 2), NOW)
reset()
eq("  not by one that hasn't yet", SendAt(-3, NOW + 2), NOW + 2)
GetMoney = before

-- A mail returned: the gold left this inbox, not this character's purse.
reset()
AltStableDB[B].scannedHere, AltStableDB[B].mail_v = nil, 1
AltStableDB[B].mail_golds, AltStableDB[B].mail_at, AltStableDB[B].mail_read = (NOW + 9 * DAY) .. "," .. 6 * GOLD, NOW + 10, NOW + 10
WoW.now = NOW + 20
AltStableGoldHistory = nil
G.NoteAll()
WoW.now = NOW + 4 * DAY
AltStableDB[B].money, AltStableDB[B].moneyAt = 12 * GOLD, NOW + 3 * DAY
AltStableDB[B].mail_golds, AltStableDB[B].mail_at, AltStableDB[B].mail_read = "", NOW + 2 * DAY, NOW + 2 * DAY
AltStableDB[B].mail_sent = C .. "," .. (NOW + DAY) .. "," .. 6 * GOLD .. ",r"
G.Note(B); G.NoteMail()
for d, want in pairs({ [0.5] = 117, [1.5] = 117, [2.5] = 117, [3.5] = 119 }) do
    eq("a return synced late, day " .. d, G.TotalAt(NOW + d * DAY), want * GOLD)
end

-- An expiry the history hadn't taken, then a new read of the inbox.
reset()
inbox = { { sender = "Someone Else", money = 20 * GOLD, days = 2 } }
WoW.now = NOW + 60
WoW.fire("MAIL_SHOW"); T.ScanMail()
WoW.now = NOW + 4 * DAY
inbox = {}
WoW.fire("MAIL_SHOW"); T.ScanMail()
eq("expired, then the mailbox read: lost at the expiry", G.TotalAt(NOW + 3 * DAY), 111 * GOLD)
eq("  not before", G.TotalAt(NOW + DAY), 131 * GOLD)
reset()
AltStableDB[B].scannedHere, AltStableDB[B].mail_v = nil, 1
AltStableDB[B].mail_golds, AltStableDB[B].mail_at, AltStableDB[B].mail_read = (NOW + 2 * DAY) .. "," .. 6 * GOLD, NOW + 60, NOW + 60
WoW.now = NOW + 70
G.NoteMail()
WoW.now = NOW + 4 * DAY
local rec = {}
for k, v in pairs(AltStableDB[B]) do rec[k] = v end
rec.mail_golds, rec.mail_at, rec.mail_read, rec.lastUpdate = "", WoW.now - 10, WoW.now - 10, WoW.now - 10
T.ReceiveCharacter(T.DeserializeChar(T.SerializeChar(rec)), "Friend")
eq("  read on the other account: the same", G.TotalAt(NOW + 3 * DAY), 111 * GOLD)

-- A first read, from before this account began counting mail, is no gain.
reset()
AltStableDB[B].scannedHere, AltStableDB[B].mail_v = nil, 1
AltStableDB[B].mail_golds, AltStableDB[B].mail_at, AltStableDB[B].mail_read = (NOW + 3 * DAY) .. "," .. 6 * GOLD, NOW - DAY, NOW - DAY
WoW.now = NOW + 60
eq("an inbox read before the first point, synced after it: held all along", G.Changes(WoW.now).session, 0)
eq("  and in the total", G.TotalAt(WoW.now), 117 * GOLD)

-- Collected before its expiry, heard of after it: the read's time counts.
for _, noted in ipairs({ false, true }) do
    reset()
    AltStableDB[B].scannedHere, AltStableDB[B].mail_v = nil, 1
    AltStableDB[B].mail_golds, AltStableDB[B].mail_at, AltStableDB[B].mail_read = (NOW + 3 * DAY) .. "," .. 6 * GOLD, NOW + 60, NOW + 60
    WoW.now = NOW + 70
    G.NoteMail()
    WoW.now = NOW + 4 * DAY
    if noted then G.NoteMail() end          -- the expiry already in the history
    rec = {}
    for k, v in pairs(AltStableDB[B]) do rec[k] = v end
    rec.mail_golds, rec.mail_at, rec.mail_read, rec.lastUpdate = "", NOW + 2 * DAY, NOW + 2 * DAY, NOW + 2 * DAY
    rec.money, rec.moneyAt = 16 * GOLD, NOW + 2 * DAY
    T.ReceiveCharacter(T.DeserializeChar(T.SerializeChar(rec)), "Friend")
    for _, d in ipairs({ 1, 2.5, 3.5, 4 }) do
        eq("collected before the expiry, synced after it, day " .. d, G.TotalAt(NOW + d * DAY), 117 * GOLD)
    end
end

-- Only while a mailbox is open: the inbox update at login reads as empty.
reset()
WoW.now = NOW + 100
SentBy(B, 5 * GOLD, NOW + 50)
AltStableDB[B].money, AltStableDB[B].moneyAt = 5 * GOLD, NOW + 50
G.Note(B); G.NoteMail()
AltStableDB[ME].mail_count, AltStableDB[ME].mail_expiry = 3, NOW + DAY
WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
WoW.fire("MAIL_INBOX_UPDATE")
eq("the inbox update at login ends no send", In(ME), 5 * GOLD)
eq("  nor the mail summary", AltStableDB[ME].mail_count, 3)
eq("  and isn't a read", AltStableDB[ME].mail_read, nil)
inbox = { { sender = "Eldwyn Moon", money = 5 * GOLD } }
WoW.fire("MAIL_SHOW")
WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 8)
WoW.fire("MAIL_INBOX_UPDATE")
eq("a mailbox open: read (another window's close is no close)", AltStableDB[ME].mail_count, 1)
eq("  the gold once", In(ME), 5 * GOLD)
eq("  no gain in the history", G.Changes(WoW.now).session, 0)
WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
inbox = {}
WoW.fire("MAIL_INBOX_UPDATE")
eq("  closed again: not read", In(ME), 5 * GOLD)

-- A visit where nothing changed still ends what was sent before it.
reset()
WoW.fire("MAIL_SHOW"); T.ScanMail()
SentBy(B, 3 * GOLD, NOW + 10)
WoW.now = NOW + 20
WoW.fire("MAIL_SHOW"); T.ScanMail()
eq("a second visit to an empty mailbox ends a send already collected", In(ME), 0)

------------------------------------------------------------
-- 30 days, and what a new send drops
------------------------------------------------------------
reset()
AltStableDB[B].mail_read = NOW - 10     -- an earlier visit doesn't date the loss
Send("Eldwyn Moon", 30 * GOLD)
WoW.now = NOW + 31 * DAY
eq("counted for 31 days", In(B), 30 * GOLD)
WoW.now = NOW + 31 * DAY + 1
eq("  then returned by the game", In(B), 0)
G.NoteMail()
eq("  a loss when it ran out, not when it was sent", G.TotalAt(NOW + 29 * DAY), 111 * GOLD)
eq("    (after)", G.TotalAt(WoW.now), 81 * GOLD)
WoW.now = NOW + 39 * DAY
Send("Kalmor Sun", 2 * GOLD)
eq("  and dropped by a send a week later", AltStableDB[ME].mail_sent, C .. "," .. WoW.now .. "," .. 2 * GOLD)
local keep = AltStableDB[C]
AltStableDB[C] = nil
Send("Eldwyn Moon", 1 * GOLD)
eq("  so is one to a forgotten character", AltStableDB[ME].mail_sent, B .. "," .. WoW.now .. "," .. 1 * GOLD)
AltStableDB[C] = keep

------------------------------------------------------------
-- The other account
------------------------------------------------------------
reset()
AltStableDB[B].scannedHere = nil
Send("Eldwyn Moon", 30 * GOLD)
eq("an alt on the other account", In(B), 30 * GOLD)
AltStableDB[B].moneyAt = NOW + 500
eq("on an older AltStable (never says when it read): its gold moving ends it", In(B), 0)
AltStableDB[B].mail_read = NOW - 10
eq("  on this one, only its mailbox does", In(B), 30 * GOLD)
AltStableDB[B].mail_read, AltStableDB[B].mail_v = nil, 1
eq("  even before its first visit", In(B), 30 * GOLD)
AltStableDB[B].mail_v, AltStableDB[B].scannedHere = nil, true
eq("  nor for a character of this account", In(B), 30 * GOLD)

-- An older AltStable's inbox has only a sum, and may already hold the send.
reset()
AltStableDB[B].scannedHere = nil
Send("Eldwyn Moon", 20 * GOLD)
AltStableDB[B].mail_count, AltStableDB[B].mail_money, AltStableDB[B].mail_expiry = 1, 20 * GOLD, NOW + 29 * DAY
eq("on an older AltStable, mailbox opened, nothing taken: once", In(B), 20 * GOLD)
eq("  in the history too", (G.NoteMail() or G.TotalAt(NOW)), 111 * GOLD)
AltStableDB[B].mail_money = 26 * GOLD
eq("  with more in it: the larger", In(B), 26 * GOLD)

-- The scan says this version keeps the rest.
reset()
AltStableDB[ME].mail_v = nil
AltStable.ScanCharacter()
eq("a scan marks the character's version", AltStableDB[ME].mail_v, 1)

-- The days between a send and its collection are right whichever record
-- arrives first (Codex review of #757): B mails C 20g on day 1, C collects it
-- on day 2, and this account hears of it on day 4.
for _, order in ipairs({ { B, C }, { C, B } }) do
    reset()
    AltStableDB[B].scannedHere, AltStableDB[C].scannedHere = nil, nil
    AltStableDB[B].money = 30 * GOLD
    AltStableDB[B].mail_v, AltStableDB[C].mail_v = 1, 1
    AltStableGoldHistory = nil
    G.NoteAll()
    WoW.now = NOW + 4 * DAY
    for _, guid in ipairs(order) do
        local c = AltStableDB[guid]
        if guid == B then
            c.money, c.moneyAt = 10 * GOLD, NOW + DAY
            c.mail_sent = C .. "," .. (NOW + DAY) .. "," .. 20 * GOLD
        else
            c.money, c.moneyAt, c.mail_read, c.mail_at, c.mail_golds = 21 * GOLD, NOW + 2 * DAY, NOW + 2 * DAY, NOW + 2 * DAY, ""
        end
        G.Note(guid); G.NoteMail()
    end
    local who = order[1] == B and "the sender" or "the receiver"
    eq(who .. " synced first: in the mail", G.TotalAt(NOW + 1.5 * DAY), 131 * GOLD)
    eq("  collected", G.TotalAt(NOW + 3 * DAY), 131 * GOLD)
    eq("  now", G.TotalAt(WoW.now), 131 * GOLD)
    -- A later visit, and the sender dropping it, don't move its end.
    WoW.now = NOW + 6 * DAY
    AltStableDB[C].mail_read, AltStableDB[C].mail_at = NOW + 5 * DAY, NOW + 5 * DAY
    G.NoteMail()
    eq("  still, after another visit", G.TotalAt(NOW + 3 * DAY), 131 * GOLD)
    AltStableDB[B].mail_sent = nil
    G.NoteMail()
    eq("  and once the sender drops it", G.TotalAt(NOW + 3 * DAY) + G.TotalAt(NOW + 1.5 * DAY), 262 * GOLD)
end

-- Two visits heard of before the send: the first after it ended it.
reset()
AltStableDB[C].mail_v = 1
for _, day in ipairs({ 1, 3 }) do
    WoW.now = NOW + day * DAY
    AltStableDB[C].mail_read, AltStableDB[C].mail_at = WoW.now, WoW.now
    G.NoteMail()
end
AltStableDB[B].mail_sent = C .. "," .. (NOW + 100) .. "," .. 6 * GOLD
AltStableDB[B].money, AltStableDB[B].moneyAt = 4 * GOLD, NOW + 100
G.Note(B); G.NoteMail()
eq("a late send ends at the first visit after it", G.TotalAt(NOW + 2 * DAY), 105 * GOLD)
eq("  and counts until then", G.TotalAt(NOW + 200), 111 * GOLD)

-- The sender drops a send before the receiver's visit syncs here.
reset()
AltStableDB[C].scannedHere, AltStableDB[C].mail_v = nil, 1
AltStableDB[B].mail_sent = C .. "," .. (NOW + 100) .. "," .. 6 * GOLD
WoW.now = NOW + DAY
G.NoteMail()
AltStableDB[B].mail_sent = nil
WoW.now = NOW + 3 * DAY
G.NoteMail()
eq("a send its sender dropped no longer counts", G.TotalAt(WoW.now), 111 * GOLD)
AltStableDB[C].mail_read, AltStableDB[C].mail_at = NOW + 2 * DAY, NOW + 2 * DAY
G.NoteMail()
AltStableGoldHistory.sends.old = { from = B, to = C, at = NOW - 40 * DAY, copper = 1 }
G.NoteMail()
eq("  (one dropped after its 31 days ended with them)", AltStableGoldHistory.sends.old.stop, NOW - 9 * DAY)
eq("  then ends at the visit that ended it", G.TotalAt(NOW + 2.5 * DAY), 111 * GOLD)
eq("    not before", G.TotalAt(NOW + 1.5 * DAY), 117 * GOLD)

-- A character first seen after its send: that gold was never in a total here.
reset()
AltStableDB[B] = nil
AltStableGoldHistory = nil
G.NoteAll()
WoW.now = NOW + DAY
AltStableDB[B] = { guid = B, name = "Eldwyn Moon", money = GOLD, moneyAt = NOW + 100, lastUpdate = NOW + 100, mail_v = 1,
                   mail_sent = C .. "," .. (NOW + 100) .. "," .. 6 * GOLD }
G.Note(B); G.NoteMail()
eq("a sender first seen after its send is no gain", G.Changes(WoW.now).session, 0)

-- A send that syncs late is dated by when it left, beside the gold it took.
reset()
WoW.now = NOW + 5 * DAY
AltStableDB[B].money, AltStableDB[B].moneyAt = 2 * GOLD, NOW + DAY
AltStableDB[B].mail_sent = C .. "," .. (NOW + DAY) .. "," .. 8 * GOLD
G.Note(B); G.NoteMail()
eq("a send synced days later: no dip before it arrived", G.TotalAt(NOW + 2 * DAY), 111 * GOLD)
eq("  nor after", G.TotalAt(WoW.now), 111 * GOLD)
local wire = T.SerializeChar(AltStableDB[B])
local back = T.DeserializeChar(wire)
eq("it crosses the sync as it is", back.mail_sent, AltStableDB[B].mail_sent)

-- And through the merge itself: the sender's record, newer, arrives.
reset()
WoW.now = NOW + 60
local newer = {}
for k, v in pairs(AltStableDB[B]) do newer[k] = v end
AltStableDB[B].scannedHere, newer.scannedHere = nil, nil
newer.money, newer.moneyAt, newer.lastUpdate = 2 * GOLD, NOW + 30, NOW + 30
newer.mail_sent = C .. "," .. (NOW + 30) .. "," .. 8 * GOLD
T.ReceiveCharacter(T.DeserializeChar(T.SerializeChar(newer)), "Friend")
eq("(the record merged)", AltStableDB[B].money, 2 * GOLD)
eq("a synced send: the merge notes it", G.TotalAt(WoW.now), 111 * GOLD)
eq("  the history doesn't move", G.Changes(WoW.now).session, 0)

------------------------------------------------------------
-- Codex's follow-up review of #757
------------------------------------------------------------
-- Upgraded with the mailbox last read by the older version.
reset()
AltStableDB[B].scannedHere = nil
Send("Eldwyn Moon", 20 * GOLD)
AltStableDB[B].mail_count, AltStableDB[B].mail_money, AltStableDB[B].mail_expiry = 1, 20 * GOLD, NOW + 29 * DAY
AltStableDB[B].mail_v = 1
eq("upgraded since its last mailbox visit: still once", In(B), 20 * GOLD)
AltStableDB[B].scannedHere = true
eq("  on this account too", In(B), 20 * GOLD)
AltStableDB[B].mail_golds, AltStableDB[B].mail_read = (NOW + 29 * DAY) .. "," .. 4 * GOLD, NOW - 10
eq("  once read by this version, the send is apart", In(B), 24 * GOLD)

-- Two sends in one record: its one balance is dated at the last of them.
reset()
AltStableDB[B].scannedHere = nil
WoW.now = NOW + 3 * DAY
AltStableDB[B].money, AltStableDB[B].moneyAt = 1 * GOLD, NOW + 2 * DAY
AltStableDB[B].mail_sent = C .. "," .. (NOW + DAY) .. "," .. 5 * GOLD .. ";" .. C .. "," .. (NOW + 2 * DAY) .. "," .. 4 * GOLD
G.Note(B); G.NoteMail()
for _, d in ipairs({ 0.5, 1.5, 2.5, 3 }) do
    eq("two sends synced at once, day " .. d, G.TotalAt(NOW + d * DAY), 111 * GOLD)
end
eq("  by character: the first had left", G.ValueAt(B, NOW + 1.5 * DAY), 5 * GOLD)

-- A send that is over stays for the other account a week.
reset()
Send("Eldwyn Moon", 3 * GOLD)
AltStableDB[B].mail_read = NOW + 50
WoW.now = NOW + 6 * DAY
Send("Kalmor Sun", 1 * GOLD)
check("a send that is over stays a week", AltStableDB[ME].mail_sent:find(B, 1, true) ~= nil)
WoW.now = NOW + 8 * DAY
Send("Kalmor Sun", 1 * GOLD)
check("  then the next send drops it", not AltStableDB[ME].mail_sent:find(B, 1, true))
check("  not one still waiting", AltStableDB[ME].mail_sent:find(C .. "," .. (NOW + 6 * DAY), 1, true) ~= nil)

-- Seen in a partial read, then the whole inbox read, then the send syncs.
reset()
total, inbox = 60, { { sender = "Eldwyn Moon", money = 3 * GOLD, days = 30 } }
WoW.now = NOW + DAY
WoW.fire("MAIL_SHOW"); T.ScanMail()
WoW.now = NOW + 2 * DAY
total, inbox = nil, {}
AltStableDB[ME].money = 103 * GOLD
G.Note(ME, WoW.now); T.ScanMail()
AltStableDB[B].money, AltStableDB[B].moneyAt = 7 * GOLD, NOW + 50
SentBy(B, 3 * GOLD, NOW + 50)
G.Note(B); G.NoteMail()
for _, d in ipairs({ 0, 0.5, 1.5, 2 }) do
    eq("seen in part, read whole, then its send synced, day " .. d, G.TotalAt(NOW + d * DAY), 111 * GOLD)
end

-- (still, once the partial read is forgotten)
WoW.now = NOW + 10 * DAY
WoW.fire("MAIL_SHOW"); T.ScanMail(); G.NoteMail()
eq("  the partial read gone from the record", AltStableDB[ME].mail_seen, nil)
eq("    its send still ended then", G.TotalAt(NOW + 1.5 * DAY), 111 * GOLD)

-- Two alike seen in part end two sends.
reset()
total, inbox = 60, { { sender = "Eldwyn Moon", money = 3 * GOLD }, { sender = "Eldwyn Moon", money = 3 * GOLD } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
SentBy(B, 3 * GOLD, NOW - 50, NOW - 40)
eq("two alike seen in part: two sends ended", In(ME), 6 * GOLD)

-- Both ends first seen here after two sends, one still in the mail.
reset()
AltStableDB[B], AltStableDB[C] = nil, nil
AltStableGoldHistory = nil
G.NoteAll()
WoW.now = NOW + 4 * DAY
AltStableDB[B] = { guid = B, name = "Eldwyn Moon", money = GOLD, moneyAt = NOW + 3 * DAY, lastUpdate = NOW + 3 * DAY, mail_v = 1,
                   mail_sent = C .. "," .. (NOW + DAY) .. "," .. 6 * GOLD .. ";" .. C .. "," .. (NOW + 3 * DAY) .. "," .. 2 * GOLD }
AltStableDB[C] = { guid = C, name = "Kalmor Sun", money = 7 * GOLD, moneyAt = NOW + 2 * DAY, lastUpdate = NOW + 2 * DAY, mail_v = 1,
                   mail_at = NOW + 2 * DAY, mail_read = NOW + 2 * DAY, mail_golds = "" }
G.Note(B); G.Note(C); G.NoteMail()
for _, d in ipairs({ 0.5, 1.5, 2.5, 3.5, 4 }) do
    eq("both first seen after their sends, day " .. d, G.TotalAt(NOW + d * DAY), 110 * GOLD)
end

-- A receiver first seen after a send to it expired never had that gold.
reset()
WoW.now = NOW + 40 * DAY
AltStableGoldHistory.inbox[C], AltStableGoldHistory.chars[C] = nil, nil
AltStableDB[C].mail_v, AltStableDB[C].mail_at, AltStableDB[C].mail_read = 1, NOW + 39 * DAY, NOW + 39 * DAY
AltStableDB[B].money, AltStableDB[B].moneyAt = 4 * GOLD, NOW + DAY
AltStableDB[B].mail_sent = C .. "," .. (NOW + DAY) .. "," .. 6 * GOLD
G.Note(B); G.Note(C); G.NoteMail()
eq("a receiver first seen after the expiry: before the send", G.TotalAt(NOW + 0.5 * DAY), 111 * GOLD)
eq("  the loss at the expiry", G.TotalAt(NOW + 35 * DAY), 105 * GOLD)

-- The receiver first seen here with the gold already in its inbox.
for _, collected in ipairs({ false, true }) do
    reset()
    AltStableDB[B].scannedHere = nil
    AltStableDB[C] = nil
    AltStableGoldHistory = nil
    G.NoteAll()
    WoW.now = NOW + 3 * DAY
    AltStableDB[B].money, AltStableDB[B].moneyAt = 4 * GOLD, NOW + DAY
    AltStableDB[B].mail_sent = C .. "," .. (NOW + DAY) .. "," .. 6 * GOLD
    local r = NOW + 2 * DAY
    AltStableDB[C] = { guid = C, name = "Kalmor Sun", money = (collected and 7 or 1) * GOLD, moneyAt = collected and r or NOW - DAY,
                       lastUpdate = r, mail_v = 1, mail_at = r, mail_read = r,
                       mail_golds = collected and "" or (NOW + 31 * DAY) .. "," .. 6 * GOLD }
    G.Note(B); G.Note(C); G.NoteMail()
    for _, d in ipairs({ 0.5, 1.5, 2.5, 3 }) do
        eq("first seen with the gold " .. (collected and "collected" or "in its inbox") .. ", day " .. d,
           G.TotalAt(NOW + d * DAY), 111 * GOLD)
    end
end

-- Expired before the receiver's first visit, both heard of later.
reset()
AltStableDB[C].mail_v = 1
WoW.now = NOW + 41 * DAY
AltStableDB[B].money, AltStableDB[B].moneyAt = 4 * GOLD, NOW + DAY
AltStableDB[B].mail_sent = C .. "," .. (NOW + DAY) .. "," .. 6 * GOLD
AltStableDB[C].mail_read, AltStableDB[C].mail_at = NOW + 40 * DAY, NOW + 40 * DAY
G.Note(B); G.NoteMail()
eq("a send ends at its expiry, not at a later visit", G.TotalAt(NOW + 35 * DAY), 105 * GOLD)
eq("  (counted until then)", G.TotalAt(NOW + 31 * DAY), 111 * GOLD)
reset()
Send("Eldwyn Moon", 30 * GOLD)
WoW.now = NOW + 32 * DAY
local week = G.Changes(WoW.now)
eq("an expiry with no mail event since: the tooltip's history has it", G.TotalAt(WoW.now), 81 * GOLD)
eq("  as this week's loss", week.week, -30 * GOLD)
reset()
Send("Eldwyn Moon", 30 * GOLD)
WoW.now = NOW + 32 * DAY
local chart = G.Series(3, 1, WoW.now)
eq("  and the chart", chart.values[3], 81 * GOLD)

-- A returned mail whose place an alike one takes.
reset()
total, inbox = 51, { { sender = "Kalmor Sun", money = 4 * GOLD, days = 9 } }
WoW.fire("MAIL_SHOW"); T.ScanMail()
ReturnInboxItem(1)
total, inbox = nil, { { sender = "Kalmor Sun", money = 4 * GOLD, days = 5 } }
WoW.now = NOW + 1
T.ScanMail()
eq("returned, an alike older mail in its place: counted", In(C), 4 * GOLD)

------------------------------------------------------------
-- The history before #604, hidden and forgotten characters
------------------------------------------------------------
reset()
AltStableGoldHistory.inbox = nil                 -- saved by an older version
AltStableDB[C].mail_count, AltStableDB[C].mail_money, AltStableDB[C].mail_expiry = 2, 50 * GOLD, NOW + DAY
G.NoteAll()
eq("mail counted for the first time is no gain", G.Changes(NOW).week, 0)
eq("  the total has it", G.TotalAt(NOW), 161 * GOLD)
AltStable.SetCharacterHidden(C, true)
eq("a hidden character's mail is in no total", Total(), 110 * GOLD)
eq("  nor the history's", G.TotalAt(NOW), 110 * GOLD)
AltStable.SetCharacterHidden(C, false)
G.Forget(C)
eq("a forgotten one's points go", AltStableGoldHistory.inbox[C], nil)
reset()
local s = AltStableGoldHistory
s.sends = { day = { from = ME, to = B, at = NOW - 20 * DAY, stop = NOW - 20 * DAY + 5, copper = 1 },
            days = { from = ME, to = B, at = NOW - 20 * DAY, stop = NOW - 18 * DAY, copper = 1 },
            debited = { from = ME, to = B, at = NOW - 20 * DAY, stop = NOW - 20 * DAY + 5, debit = NOW - 18 * DAY, copper = 1 },
            open = { from = ME, to = B, at = NOW - 20 * DAY, copper = 1 },
            ancient = { from = ME, to = B, at = NOW - 420 * DAY, stop = NOW - 401 * DAY, copper = 1 } }
s.reads[B] = { NOW - 70 * DAY, NOW - 9 * DAY }
for i = 1, 20 do AltStableGoldHistory.inbox[B][i] = { NOW - 20 * DAY + i, i } end
G.Compact(NOW)
eq("old mail points are thinned, as gold's are", #AltStableGoldHistory.inbox[B], 1)
check("  a send that ended the day it left goes, one over a day's close stays",
      not s.sends.day and s.sends.days and s.sends.debited and s.sends.open and not s.sends.ancient)
eq("  old reads go", #s.reads[B], 1)
G.Forget(B)
eq("  a forgotten character's sends go", next(s.sends), nil)

------------------------------------------------------------
-- What the player reads
------------------------------------------------------------
reset()
Send("Eldwyn Moon", 30 * GOLD)
local lines = {}
local tt = { AddDoubleLine = function(_, l, r) lines[#lines + 1] = (l:gsub("|T.-|t ?", "")) .. "|" .. r end,
             AddLine = function(_, l) lines[#lines + 1] = l end }
AltStableConfig.goldHistory = false
local function Lines() lines = {}; AltStable.AddGoldTooltipLines(tt, AltStable.GoldTooltipRows()); return table.concat(lines, "/") end
eq("the gold tooltip: the total has it, a line says how much", Lines(),
   "Gold on all characters|m1110000/ /Kalden Selwyn|m700000/Eldwyn Moon|m100000/Kalmor Sun|m10000/In the mail|m300000")
AltStable.EnsureSheetVisible(); AltStable.RefreshSheet()
check("the footer's total has it", T.FooterText():find("111", 1, true) ~= nil, T.FooterText())
Send("Total Stranger", 11 * GOLD)
AltStable.RefreshSheet()
check("  (and still falls for gold that left)", T.FooterText():find("100", 1, true) ~= nil, T.FooterText())
reset()
check("no line with none in the mail", not Lines():find("In the mail", 1, true))
Send("Eldwyn Moon", 30 * GOLD)
local others = AltStable.CharacterTotals(function(c) return c.guid ~= B end)
eq("a scope counts its own characters' mail", others.mail, 0)
eq("  and the others' apart", others.othersMail, 30 * GOLD)
others.scope = nil
lines = {}
AltStable.AddGoldTooltipLines(tt, others, {})
check("  on the other rulesets' line", table.concat(lines, "/"):find("Other rulesets (1 character)|m400000", 1, true) ~= nil,
      table.concat(lines, "/"))

WoW.finish("test_mailgold", passed, failed)
