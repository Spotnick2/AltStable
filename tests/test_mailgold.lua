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
local draftMoney, inbox = 0, {}
GetSendMailMoney = function() return draftMoney end
ReturnInboxItem = function() end
GetInboxNumItems = function() return #inbox, #inbox end
GetInboxHeaderInfo = function(i)
    local m = inbox[i]
    if not m or m.missing then return nil end
    return nil, nil, m.sender, "subject", m.money or 0, m.cod or 0, m.days or 30, 0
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
    inbox, draftMoney = {}, 0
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
inbox[1].days = 30 - 60 / DAY      -- a minute less, as the client says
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
table.remove(inbox, 2)
WoW.now = NOW + 1
T.ScanMail()
eq("gold returned to an alt is in its mail", In(C), 4 * GOLD)
eq("  the total is the same", Total(), before)
ReturnInboxItem(1)
eq("  to a stranger: nobody's", AltStableDB[ME].mail_sent, C .. "," .. NOW .. "," .. 4 * GOLD)

------------------------------------------------------------
-- 30 days, and what a new send drops
------------------------------------------------------------
reset()
AltStableDB[B].mail_read = NOW - 10     -- an earlier visit doesn't date the loss
Send("Eldwyn Moon", 30 * GOLD)
WoW.now = NOW + 30 * DAY
eq("counted for 30 days", In(B), 30 * GOLD)
WoW.now = NOW + 30 * DAY + 1
eq("  then returned by the game", In(B), 0)
G.NoteMail()
eq("  a loss when it ran out, not when it was sent", G.TotalAt(NOW + 29 * DAY), 111 * GOLD)
eq("    (after)", G.TotalAt(WoW.now), 81 * GOLD)
Send("Kalmor Sun", 2 * GOLD)
eq("  and dropped by the next send", AltStableDB[ME].mail_sent, C .. "," .. WoW.now .. "," .. 2 * GOLD)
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
AltStableDB[B].mail_read, AltStableDB[B].scannedHere = nil, true
eq("  nor for a character of this account", In(B), 30 * GOLD)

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
eq("a synced send: the history doesn't move", G.Changes(WoW.now).session, 0)

------------------------------------------------------------
-- The history before #604, hidden and forgotten characters
------------------------------------------------------------
reset()
AltStableGoldHistory.mail = nil                  -- saved by an older version
AltStableDB[C].mail_count, AltStableDB[C].mail_money, AltStableDB[C].mail_expiry = 2, 50 * GOLD, NOW + DAY
G.NoteAll()
eq("mail counted for the first time is no gain", G.Changes(NOW).week, 0)
eq("  the total has it", G.TotalAt(NOW), 161 * GOLD)
AltStable.SetCharacterHidden(C, true)
eq("a hidden character's mail is in no total", Total(), 110 * GOLD)
eq("  nor the history's", G.TotalAt(NOW), 110 * GOLD)
AltStable.SetCharacterHidden(C, false)
G.Forget(C)
eq("a forgotten one's points go", AltStableGoldHistory.mail[C], nil)
reset()
for i = 1, 20 do AltStableGoldHistory.mail[B][i] = { NOW - 20 * DAY + i, i } end
G.Compact(NOW)
eq("old mail points are thinned, as gold's are", #AltStableGoldHistory.mail[B], 1)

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
