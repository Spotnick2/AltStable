------------------------------------------------------------
-- test_syncparts.lua - a database too large for one Battle.net message, sent
-- in parts (#789, part 2; the plan agreed with Codex is on the issue, and F1
-- to F11 below are its findings).
--
-- Both ends are the real code in one Lua state: S sends, R receives. Each has
-- its own database and config, swapped in by on(side, fn); to each, the other
-- is the own account "Bee". A fake library carries the messages, so a test can
-- deliver them in any order, or not at all.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
dofile("tests/libaccountsync.lua")
LoadAccountSync("AltStable")
dofile("Libs/LibStub/LibStub.lua")
dofile("Libs/LibDeflate/LibDeflate.lua")

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
dofile("Prompt.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")

local T = AltStable._test
local L = T.LibSync
local LD = LibStub("LibDeflate")
local REQ, DB, MORE = T.MSG_REQUEST_V .. "|", L.MSG_DB .. "|", L.MSG_MORE .. "|"

local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else
        failed = failed + 1
        print("  FAIL: " .. name .. (detail ~= nil and ("  -- " .. tostring(detail)) or ""))
    end
end
local function eq(name, got, want) check(name, got == want, ("got %s, want %s"):format(tostring(got), tostring(want))) end

local BEE, BEE_GUID = "Bee Surname", "Player-1-0000BEE"
local KEY = BEE:lower()
local sides, side, wire, sid, refuse
local SINGLE, PART, CAP = L.SINGLE_RAW, L.PART_RAW, L.MAX_PAYLOAD

-- A plugin that filters by its own stamp, as Warband does (strictly older than
-- the watermark: nothing), with a store per side.
local bags = {
    id = "warband",
    OnSerialize = function(guid, since)
        local e = sides[side].bags[guid]
        if not e or (since and since > 0 and e.stamp < since) then return "" end
        return e.stamp .. "=" .. e.data
    end,
    OnDeserialize = function(guid, blob)
        local stamp, data = blob:match("^(%d+)=(.*)$")
        sides[side].bags[guid] = { stamp = tonumber(stamp), data = data }
        return true
    end,
}

local function on(which, fn, ...)
    local was = side
    if was then sides[was].db, sides[was].config = AltStableDB, AltStableConfig end
    side = which
    AltStableDB, AltStableConfig = sides[which].db, sides[which].config
    local r = { fn(...) }
    sides[which].db, sides[which].config = AltStableDB, AltStableConfig
    side = was
    if was then AltStableDB, AltStableConfig = sides[was].db, sides[was].config end
    return unpack(r)
end

local function give(to, msg, atSid)
    on(to, L.OnMessage, msg, { name = BEE, guid = BEE_GUID, realm = "R", faction = "Horde", proven = "bnet" }, atSid)
end
local function inflate(msg) return LD:DecompressDeflate(msg:sub(#DB + 1)) end
local function kind(msg) return msg:match("^[^|]*|?") end

local function reset(n)
    WoW.reset(); T.ResetSyncState()
    WoW.now = 100000
    sides = { S = { db = {}, config = { peerWatermarks = {}, sendAllAccounts = true }, bags = {} },
              R = { db = {}, config = { peerWatermarks = {}, sendAllAccounts = true }, bags = {} } }
    side, wire, sid, refuse = nil, {}, 1000, nil
    AltStable.plugins = { bags }
    local fake = { messages = true }
    function fake.SendTo(guid, msg, onResult)
        sid = sid + 1
        if refuse then
            local why = refuse(msg)
            if why then return nil, why end
        end
        wire[#wire + 1] = { from = side, msg = msg, sid = sid, report = onResult }
        return 1
    end
    function fake.Peers() return { { name = BEE, guid = BEE_GUID, realm = "R", faction = "Horde" } } end
    function fake.SetEnabled() end
    function fake.IsEnabled() return true end
    L.inst = fake
    L.Forget()
    L.SINGLE_RAW, L.PART_RAW, L.MAX_PAYLOAD = 600, 400, CAP
    L.peers[KEY] = { name = BEE, guid = BEE_GUID, realm = "R", faction = "Horde" }
    L.asked[KEY], L.announced[KEY] = true, true
    for i = 1, n or 8 do
        local g = ("Player-1-%04d"):format(i)
        sides.S.db[g] = { guid = g, name = ("Char%d Surname"):format(i), class = "MAGE", level = 10 + i,
                          money = i * 100, lastUpdate = 50000 + i * 100, scannedHere = true }
        sides.S.bags[g] = { stamp = 50000 + i * 100, data = ("bag%d;"):format(i):rep(12) }
    end
end

-- The next message of a kind on the wire, taken off it.
local function take(prefix)
    for i, m in ipairs(wire) do
        if m.msg:sub(1, #prefix) == prefix then return table.remove(wire, i) end
    end
end
local function sent(m, status) if m.report then on(m.from, m.report, { guid = BEE_GUID }, status or "sent") end end
local function other(s) return s == "S" and "R" or "S" end
-- Timers run as the sender: a reply's delay, a part cut smaller. Not the
-- tickers: live sync's state is one for both ends here, and a test drives it.
local function tickOnce()
    local t = WoW.timers
    WoW.timers = {}
    for _, e in ipairs(t) do on("S", e.fn) end
end
local function settle() for _ = 1, 12 do tickOnce() end end
local function carry(m) sent(m); give(other(m.from), m.msg, m.sid); settle() end

local function ask(since)
    on("R", T.RequestCharacters, "BNET", BEE, true, nil, since)
    carry(take(REQ))
end
-- Everything until nothing of the sync is left, or `limit` databases; returns
-- how many. What the last one asked for is left on the wire.
local function run(limit)
    local n = 0
    while true do
        local m = take(MORE)
        if m then carry(m) end
        m = take(DB)
        if not m then return n end
        n = n + 1
        carry(m)
        if n == limit then return n end
    end
end
local function W() return sides.R.config.peerWatermarks[BEE] end
local function same(a, b)
    for g, c in pairs(a) do
        local d = b[g]
        if not d or d.name ~= c.name or d.money ~= c.money or d.lastUpdate ~= c.lastUpdate then return false, g end
    end
    return true
end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end
local function logged(text)
    for _, e in ipairs(AltStable.SyncLogLines()) do if e.msg:find(text, 1, true) then return true end end
    return false
end
local function told(text)
    local n = 0
    for _, l in ipairs(WoW.chatOut) do if l:find(text, 1, true) then n = n + 1 end end
    return n
end

-- Who goes in the first part and who in the last: the order the sender's table
-- is read in, the same after every reset.
reset()
local FIRST, LAST
for g in pairs(sides.S.db) do FIRST = FIRST or g; LAST = g end
local FIRST_TS = sides.S.db[FIRST].lastUpdate

------------------------------------------------------------
-- The whole way
------------------------------------------------------------
check("the sizes the addon ships", SINGLE == 110 * 1024 and PART == 64 * 1024 and CAP == 32768)

reset()
on("R", T.RequestCharacters, "BNET", BEE, true)
eq("our request says we take parts", wire[1] and wire[1].msg, REQ .. "+0")
eq("  which an older AltStable reads as the same number", tonumber("+5000"), 5000)
carry(take(REQ))
local first = wire[1]
check("the first part went", first and first.msg:sub(1, #DB) == DB)
local body = inflate(first.msg)
check("  it ends by saying where the next begins", body:match("\n==PART==:%d+:1:%d+$") ~= nil, body:sub(-60))
check("  and gives no clock yet", not body:find("==NOW==", 1, true))
check("  the sender keeps the list", L.out[BEE_GUID] ~= nil)
carry(take(DB))
check("merged as it lands", count(sides.R.db) > 0 and count(sides.R.db) < 8, count(sides.R.db))
eq("  the watermark has not moved", W(), nil)
check("  nor is it said to be complete", not logged("complete"))
check("  but the log says a part came", logged("Part of " .. BEE))
local more = take(MORE)
check("the receiver asks for the next one", more and more.msg:match("^MORE8|%d+|%d+$") ~= nil, more and more.msg)
check("  whoever asks it meanwhile: it is receiving", L.Receiving(BEE))
carry(more)
local n = 1 + run()
check("three parts or more", n >= 3, n)
local ok, which = same(sides.S.db, sides.R.db)
check("every character arrived, as it was", ok and count(sides.R.db) == 8, which)
check("  with its bags", sides.R.bags["Player-1-0001"] and sides.R.bags["Player-1-0008"]
      and sides.R.bags["Player-1-0008"].data == sides.S.bags["Player-1-0008"].data)
eq("the watermark moves at the end, to the newest record", W(), 50800)
check("  complete, said", logged("complete. 8 characters known"))
eq("  the sender's list is gone", L.out[BEE_GUID], nil)
check("  and nothing more is coming", not L.Receiving(BEE) and #wire == 0)
eq("no warning about the size", told("too large"), 0)

-- The next request is an ordinary delta, in one message.
sides.S.db["Player-1-0002"].money, sides.S.db["Player-1-0002"].lastUpdate = 999, 99000
ask()
local m = take(DB)
check("the next sync: one message, no part line", m and not inflate(m.msg):find("==PART==", 1, true))
carry(m)
eq("  merged", sides.R.db["Player-1-0002"].money, 999)
eq("  nothing else asked", #wire, 0)

-- A database that fits goes as before.
reset(2)
ask(0)
m = take(DB)
check("a small database: one message, as before", m and not inflate(m.msg):find("==PART==", 1, true)
      and inflate(m.msg):find("\n==NOW==:%d+$") ~= nil)

-- Small raw, over the cap deflated: cut, on a later frame.
reset()
L.SINGLE_RAW = 1e6
refuse = function(msg) return msg:sub(1, #DB) == DB and #inflate(msg) > 900 and "too-large" or nil end
ask(0)
run()
check("under the raw limit but over the cap: in parts all the same", same(sides.S.db, sides.R.db))

-- A part over the cap is cut smaller, and nothing is lost.
reset()
L.PART_RAW = 1500
refuse = function(msg) return msg:sub(1, #DB) == DB and #inflate(msg) > 500 and "too-large" or nil end
ask(0)
n = run()
check("parts over the cap are cut smaller", n >= 3 and same(sides.S.db, sides.R.db) and W() == 50800, n)
eq("  without a word to the player", told("too large"), 0)

------------------------------------------------------------
-- An older AltStable, and whispers
------------------------------------------------------------
reset()
refuse = function(msg) return msg:sub(1, #DB) == DB and #inflate(msg) > 900 and "too-large" or nil end
give("S", REQ .. "0")
settle()
eq("a request without the +: no parts", take(DB), nil)
eq("  refused and told, as before", told("too large to send to " .. BEE), 1)
check("  with the update that fixes it", told("update it") == 1)
give("S", REQ .. "+0")
settle()
check("the same account updated: parts", take(DB) ~= nil)
give("S", REQ .. "0")
eq("  and back on the older one: noted", L.takesParts[BEE_GUID], nil)

reset()
L.peers = {}
on("R", L.SendRequest, REQ .. "5000", "WHISPER", "Friend Surname", "ALERT")
local whispered
for _, w in ipairs(WoW.sent) do if w.text:sub(1, #REQ) == REQ then whispered = w.text end end
eq("a whispered request is the plain one", whispered, REQ .. "5000")

-- A push that came as a whisper, refused by the library: still whispered.
for _, size in ipairs({ 8, 2 }) do
    reset(size)
    L.takesParts[BEE_GUID] = true
    refuse = function() return "not-ready" end
    on("S", T.SendFullDatabase, "WHISPER", BEE)
    local chunks = 0
    for _, w in ipairs(WoW.sent) do
        if w.text:sub(1, #T.MSG_CHUNK_V) == T.MSG_CHUNK_V then chunks = chunks + 1 end
    end
    check(size .. " characters, by whisper, the library refusing: whispered chunks", chunks > 0)
    eq("  and no list left behind", L.out[BEE_GUID], nil)
end

------------------------------------------------------------
-- F1: broken off after any part, nothing is lost
------------------------------------------------------------
for cut = 1, 2 do
    reset()
    -- The last character's bags are older than every record: a watermark moved
    -- by the first parts would filter them out.
    sides.S.bags[LAST].stamp = 3000
    ask()
    run(cut)
    wire = {}
    eq(("broken off after part %d: the watermark hasn't moved"):format(cut), W(), nil)
    WoW.now = WoW.now + 1000
    ask()
    run()
    check("  the next sync brings every character", same(sides.S.db, sides.R.db))
    check("  and the bags older than the parts received",
sides.R.bags[LAST] ~= nil)
    eq("  then the watermark moves", W(), 50800)
end

------------------------------------------------------------
-- F2, F10, F11: whatever asks for everything again still does
------------------------------------------------------------
local function forget(guid, at)
    on("R", AltStable.MarkCharacterForgotten, guid, at, "Char", at - 100)
end
reset()
forget(FIRST, FIRST_TS - 50)
ask(1)
run()
check("a forgotten character played since comes back in the first part", sides.R.db[FIRST] ~= nil)
eq("  and the last part doesn't undo the full sync that asks for", W(), nil)

reset()
ask(1)
run(1)
on("R", AltStable.ResetPeerWatermarks)   -- what /alts cleanup does, midway
run()
eq("the watermarks reset midway: the end moves none", W(), nil)

-- Replies on their way when they were reset (Codex, #791). The requester holds
-- 50750, and one character older than that is missing: forgotten, and now back.
local function pull(single)
    L.SINGLE_RAW = single and 1e6 or 600
    on("R", T.RequestCharacters, "BNET", BEE, true)
    sent(wire[#wire])
    give("S", table.remove(wire).msg)
    settle()
    return take(DB)
end
for _, parts in ipairs({ false, true }) do
    local what = parts and "in parts" or "in one message"
    local function start()
        reset()
        sides.R.config.peerWatermarks[BEE] = 50750
        for i = 1, 8 do sides.S.db[("Player-1-%04d"):format(i)].lastUpdate = 50760 + i end
        sides.S.db[LAST].lastUpdate = 50100
    end
    -- Reset before any of it lands.
    start()
    local d = pull(not parts)
    on("R", AltStable.ResetPeerWatermarks)
    carry(d)
    run()
    eq("reset before a delta " .. what .. " lands: no watermark", W(), nil)
    check("  its records are in, and the older one isn't", count(sides.R.db) == 7 and not sides.R.db[LAST])
    -- The same, landing after a fresh request, whose answer is then lost.
    start()
    d = pull(not parts)
    on("R", AltStable.ResetPeerWatermarks)
    local lost = pull(true)
    carry(d)
    run()
    check("  nor after a fresh request", lost ~= nil and W() == nil, W())
    carry(pull(true))
    check("  the next answer brings it, and moves the watermark", sides.R.db[LAST] ~= nil and W() ~= nil)
    -- An ordinary delta does.
    start()
    carry(pull(not parts))
    run()
    check("  (never reset: the delta moves it)", (W() or 0) > 50750, W())
end
-- One message landing in the middle of a transfer, after a reset.
reset()
sides.R.config.peerWatermarks[BEE] = 50050
local d1 = pull(true)
L.SINGLE_RAW = 600
ask(0)
run(1)
on("R", AltStable.ResetPeerWatermarks)
carry(d1)
eq("reset midway, then an older delta in one message: no watermark", W(), nil)
run()
eq("  nor at the end", W(), nil)
-- An account that says nothing of it (older): as ever.
reset()
give("R", DB .. LD:CompressDeflate(T.SerializeChar({ guid = "Player-1-0042", name = "Old Surname", class = "MAGE",
    level = 9, lastUpdate = 50790 }) .. "\n" .. T.CHAR_SEP .. "\n==NOW==:" .. WoW.now), 5)
eq("a reply from an older AltStable moves it as before", W(), 50790)

reset()
forget(FIRST, FIRST_TS - 50)
ask(1)
carry(take(DB))                          -- part 1: it lifts the tombstone
wire = {}
ask(1)                                   -- a second transfer, before the end
run()
eq("a transfer replacing one that reset them: still none", W(), nil)
ask()
run()
eq("  the one after that moves it", W(), 50800)

------------------------------------------------------------
-- F3: live sync's credit
------------------------------------------------------------
local function recv() return AltStable._live.recv[KEY] end
local function liveReset()
    reset()
    sides.S.config.liveSync, sides.R.config.liveSync = true, true
end
liveReset()
ask(0)
carry(take(DB))
-- Changed after the list was built, and announced.
sides.S.db[FIRST].money, sides.S.db[FIRST].lastUpdate = 7777, WoW.now
local before = sides.R.db[FIRST].money
sid = sid + 1
give("R", L.MSG_CHG .. "|" .. BEE_GUID, sid)
run()
check("a change made during a transfer is not in it", sides.R.db[FIRST].money == before)
check("  and stays owed", recv() and recv().owed ~= nil)
on("R", L.LiveTick)
m = take(REQ)
check("  pulled once the transfer is over", m ~= nil)
if m then carry(m); run() end
eq("  and then right", sides.R.db[FIRST].money, 7777)
eq("  nothing owed", recv().owed, nil)

-- Owed from before, and the transfer broken off: the first part settles nothing.
liveReset()
give("R", L.MSG_CHG .. "|" .. BEE_GUID, sid + 1)
sid = sid + 1
ask(0)
carry(take(DB))
check("a change owed stays so until the last part", recv().owed ~= nil)
run()
eq("  which settles it", recv().owed, nil)

-- While it runs, nothing is asked and nothing charged.
liveReset()
ask(0)
carry(take(DB))
give("R", L.MSG_CHG .. "|" .. BEE_GUID, sid + 1)
WoW.now = WoW.now + 100
on("R", L.LiveTick)
eq("a live pull waits for the transfer", take(REQ), nil)
check("  and no try is counted", recv().owed ~= nil and (recv().tries or 0) == 0)
eq("  an automatic request waits too", on("R", T.RequestCharacters, "BNET", BEE), false)
WoW.now = WoW.now + 30
on("R", L.LiveTick)
check("  two minutes without a part: over, and asked", take(REQ) ~= nil)

-- Changed again while a pull is being answered: asked again as soon as it ends.
liveReset()
give("R", L.MSG_CHG .. "|" .. BEE_GUID, sid + 1)
sid = sid + 1
on("R", L.LiveTick)
carry(take(REQ))
carry(take(DB))
give("R", L.MSG_CHG .. "|" .. BEE_GUID, sid + 1)
sid = sid + 1
run()
on("R", L.LiveTick)
check("a change during a pull's answer is pulled right after it", take(REQ) ~= nil)
eq("  no try counted", recv().tries, 0)

-- A pull whose answer always stops after its first part: a failed try each time,
-- and no more after five (Codex, #791).
liveReset()
give("R", L.MSG_CHG .. "|" .. BEE_GUID, sid + 1)
sid = sid + 1
local pulls = 0
for _ = 1, 400 do
    on("R", L.LiveTick)
    local q = take(REQ)
    if q then
        pulls = pulls + 1
        carry(q)
        carry(take(DB))
        wire = {}
    end
    WoW.now = WoW.now + 10
end
eq("a transfer that always stops halfway: five pulls, then it waits", pulls, 5)
eq("  each counted once", recv().tries, 5)

-- An older database after a newer first part: its balance may have gone back.
liveReset()
ask(0)
m = take(DB)
carry(m)
local old = T.SerializeChar({ guid = FIRST, name = sides.S.db[FIRST].name, class = "MAGE",
                              level = sides.S.db[FIRST].level, money = 1, lastUpdate = FIRST_TS }) .. "\n" .. T.CHAR_SEP .. "\n==NOW==:" .. WoW.now
give("R", DB .. LD:CompressDeflate(old), m.sid - 50)
eq("(an older database landed after the first part)", sides.R.db[FIRST].money, 1)
run()
check("  asked once more, though the transfer ended since", recv().owed ~= nil)
on("R", L.LiveTick)
m = take(REQ)
check("  and it is", m ~= nil)

-- The list and the first part's sid are of one frame: cut smaller on a later
-- one, the database is read again.
reset()
L.PART_RAW = 1500
refuse = function(msg) return msg:sub(1, #DB) == DB and #inflate(msg) > 500 and "too-large" or nil end
on("R", T.RequestCharacters, "BNET", BEE, true, nil, 0)
m = take(REQ)
give("S", m.msg, m.sid)
tickOnce()                               -- the reply's delay: refused once
eq("(the first try was too large)", take(DB), nil)
sides.S.db[FIRST].money = 4321
settle()
run()
eq("a change between two tries of the first part is in it", sides.R.db[FIRST].money, 4321)

-- "Send all accounts" switched off between the two (Codex, #791).
reset()
L.PART_RAW = 1500
sides.S.config.accountNumber = "1"
for g, c in pairs(sides.S.db) do c.account = (g == FIRST) and "2" or "1" end
refuse = function(msg) return msg:sub(1, #DB) == DB and #inflate(msg) > 500 and "too-large" or nil end
on("R", T.RequestCharacters, "BNET", BEE, true, nil, 0)
m = take(REQ)
give("S", m.msg, m.sid)
tickOnce()
eq("(the first try was too large)", take(DB), nil)
sides.S.config.sendAllAccounts = false
sides.S.config.syncScopeGeneration = (sides.S.config.syncScopeGeneration or 0) + 1
settle()
run()
check("the account filter switched on between two tries holds", sides.R.db[FIRST] == nil and count(sides.R.db) == 7,
      count(sides.R.db))

------------------------------------------------------------
-- F5: overlaps and order
------------------------------------------------------------
reset()
ask(0)
local a1 = take(DB)
ask(0)
local b1 = take(DB)
check("(two lists, two first parts)", a1 and b1 and a1.sid < b1.sid)
carry(b1)
local b2 = take(MORE)
carry(a1)
eq("an older first part after the newer one doesn't take over", take(MORE), nil)
carry(b2)
run()
check("  the newer transfer ends", same(sides.S.db, sides.R.db) and W() == 50800)
give("R", a1.msg, a1.sid)
eq("  and a late one after that starts nothing", take(MORE), nil)
check("    nor holds anything up", not L.Receiving(BEE))

-- In order: the older one's MORE8 is dropped, the newer one goes on.
reset()
ask(0)
a1 = take(DB)
ask(0)
b1 = take(DB)
carry(a1)
carry(take(MORE))
eq("the replaced list sends nothing more", take(DB), nil)
carry(b1)
carry(take(MORE))
run()
check("  the newer one arrives whole", same(sides.S.db, sides.R.db) and W() == 50800)

-- A delta over an unfinished whole database: whole as well.
reset()
ask(0)
run(1)
wire = {}
sides.S.bags[LAST].stamp = 3000
ask(50050)
run()
check("a delta in parts replacing a whole database still brings all of it",
      same(sides.S.db, sides.R.db) and sides.R.bags[LAST] ~= nil)
eq("  and says it is whole: the watermark moves", W(), 50800)

-- The recovery of missed plugin data (#449) waits its turn, uncounted.
reset()
sides.R.config.missedPluginPulls = { warband = { [LAST] = { peer = KEY, short = BEE, tries = 0 } } }
ask(50050)
carry(take(DB))
on("R", T.RecoverMissedPulls)
eq("a recovery waits for the transfer", take(REQ), nil)
local e = (sides.R.config.missedPluginPulls.warband or {})[LAST]
check("  no try counted", not e or e.tries == 0)

------------------------------------------------------------
-- The owed full reply, F7 and F8
------------------------------------------------------------
local function spent()
    for _, g in pairs(sides.S.config.peerScopeGeneration or {}) do if g == 2 then return true end end
    return false
end
local function owed()
    reset()
    sides.S.config.syncScopeGeneration = 2
    sides.R.config.peerWatermarks[BEE] = 50750
end
owed()
ask()
carry(take(DB))
check("a full reply owed: not settled by the first part", not spent())
run()
check("  settled by the last, with what the watermark had passed", spent() and same(sides.S.db, sides.R.db))

owed()
ask()
carry(take(DB))
wire = {}
WoW.now = WoW.now + 400
ask()
check("broken off: still owed, and whole again", not spent())
run()
check("  then settled", spent() and same(sides.S.db, sides.R.db))

-- Replaced by a push, which alone settles nothing: it is as whole, so it does.
owed()
ask()
carry(take(DB))
wire = {}
on("S", T.SendFullDatabase, "BNET", BEE)
run()
check("a push replacing an owed reply settles it at its end", spent())

owed()
ask()
carry(take(DB))
m = take(MORE)
carry(m)
while true do
    local d = take(DB)
    if not d then break end
    local last = inflate(d.msg):find(":0\n==NOW==", 1, true)
    if last then sent(d, "failed"); break end
    carry(d)
    carry(take(MORE))
end
check("the last part failing on the way settles nothing", not spent())

-- The last part on the wire, and lost there (Codex, #791).
owed()
ask()
while true do
    local d = take(DB)
    if inflate(d.msg):find(":0\n==NOW==", 1, true) then sent(d); break end
    carry(d)
    carry(take(MORE))
end
check("the last part lost on the way settles nothing", not spent())
WoW.now = WoW.now + 400
ask()
run()
check("  the next sync is whole again, and settles it", spent() and same(sides.S.db, sides.R.db))
eq("  the list is gone", L.out[BEE_GUID], nil)

owed()
ask()
carry(take(DB))
sides.S.config.syncScopeGeneration = 3
carry(take(MORE))
eq("the scope changed midway: that list sends no more", take(DB), nil)
check("  and settles nothing", not spent())

-- One character alone over the cap.
owed()
sides.S.db["Player-1-0005"].name = "Huge"
refuse = function(msg)
    return msg:sub(1, #DB) == DB and inflate(msg):find("name:Huge", 1, true) and "too-large" or nil
end
ask()
run()
check("one character too large alone: told, once", told("too large to send to " .. BEE) == 1)
check("  settled, or no later change would ever go", spent())
eq("  the list is dropped", L.out[BEE_GUID], nil)
-- The delta that fits goes.
sides.S.db["Player-1-0006"].lastUpdate, sides.S.db["Player-1-0006"].money = 99000, 606
WoW.now = WoW.now + 400
ask(98000)
run()
eq("  and a delta that fits still goes", sides.R.db["Player-1-0006"] and sides.R.db["Player-1-0006"].money, 606)

-- A MORE8 that isn't the next part's.
reset()
ask(0)
carry(take(DB))
m = take(MORE)
local id, k = m.msg:match("|(%d+)|(%d+)$")
for name, bad in pairs({ ["another list"] = (id + 1) .. "|" .. k, ["another entry"] = id .. "|" .. (k + 1),
                         ["the first again"] = id .. "|1", nonsense = "x|y", ["the end"] = id .. "|0" }) do
    give("S", MORE .. bad)
    settle()
    eq("a MORE8 for " .. name .. " sends nothing", take(DB), nil)
end
give("S", m.msg); give("S", m.msg)
settle()
check("  the right one, twice: one part", take(DB) ~= nil and take(DB) == nil)
-- Asked twice while that part is being cut smaller.
reset()
ask(0)
carry(take(DB))
m = take(MORE)
L.out[BEE_GUID].budget = 1500
refuse = function(msg) return msg:sub(1, #DB) == DB and #inflate(msg) > 500 and "too-large" or nil end
give("S", m.msg); give("S", m.msg)
settle()
check("  twice while it is cut smaller: still one", take(DB) ~= nil and take(DB) == nil)
-- Refused for good midway.
reset()
ask(0)
carry(take(DB))
sides.S.config.syncAuth = { [KEY] = "never" }
carry(take(MORE))
eq("refused for good midway: nothing more goes", take(DB), nil)
eq("  the list is dropped", L.out[BEE_GUID], nil)
-- A list nobody continues.
reset()
ask(0)
carry(take(DB))
WoW.now = WoW.now + L.LIST_HOLD + 1
carry(take(MORE))
eq("a list waiting for 5 minutes is gone", take(DB), nil)
-- They left.
reset()
ask(0)
carry(take(DB))
give("S", L.MSG_BYE .. "|" .. BEE_GUID)
check("a goodbye ends both halves", L.out[BEE_GUID] == nil and not L.Receiving(BEE) and not L.takesParts[BEE_GUID])

------------------------------------------------------------
-- F6: the camps, with every record in
------------------------------------------------------------
reset()
local keep = { AltStable.CampSyncLines, AltStable.CampMemberGuids, AltStable.ApplyCampSyncLine }
local member = { [FIRST] = true }
sides.S.db[FIRST].lastUpdate = 50001
AltStable.CampMemberGuids = function() return member end
AltStable.CampSyncLines = function() return { AltStable.CAMPS_LINE .. ":" .. next(member) } end
local applied
AltStable.ApplyCampSyncLine = function(line)
    applied = { line = line, known = AltStableDB[line:match(":([^:]*)$")] ~= nil, n = count(AltStableDB) }
end
ask(50050)                              -- the member is older than the watermark
carry(take(DB))
member = { ["Player-1-0099"] = true }   -- edited midway
check("the camps don't come with the first part", applied == nil)
run()
check("  but with the last, the member included", applied and applied.known, applied and applied.line)
eq("  as they were when the list was built", applied and applied.line:match(":([^:]*)$"), FIRST)
AltStable.CampSyncLines, AltStable.CampMemberGuids, AltStable.ApplyCampSyncLine = unpack(keep)

------------------------------------------------------------
-- F9: a part that never inflates
------------------------------------------------------------
reset()
ask(0)
local tries = 0
for _ = 1, 8 do
    local d = take(DB)
    if not d then break end
    carry(d)
    local mm = take(MORE)
    if not mm then break end
    carry(mm)
    local bad = take(DB)
    if not bad then break end
    tries = tries + 1
    give("R", DB .. "\1garbage", bad.sid)
    settle()
    local again = take(REQ)
    if not again then break end
    carry(again)
end
eq("a second part that never inflates: asked again twice, then no more", tries, 3)

------------------------------------------------------------
-- A typed sync
------------------------------------------------------------
reset()
on("R", T.RequestCharacters, "BNET", BEE, true, nil, 0, true)
carry(take(REQ))
carry(take(DB))
eq("a typed sync isn't said done at the first part", told("complete"), 0)
run()
eq("  but at the last", told("complete"), 1)

-- Typed the other way: a push, whose parts the receiver pulls.
reset()
L.takesParts[BEE_GUID] = true
on("S", T.SendFullDatabase, "BNET", BEE)
check("a push in parts is pulled whole", run() >= 3 and same(sides.S.db, sides.R.db))

L.SINGLE_RAW, L.PART_RAW, L.MAX_PAYLOAD = SINGLE, PART, CAP
WoW.finish("test_syncparts", passed, failed)
