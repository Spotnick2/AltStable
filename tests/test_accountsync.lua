------------------------------------------------------------
-- test_accountsync.lua - own-account sync over LibAccountSync-1.0 (#198)
--
-- The real library (r5, the .pkgmeta pin) loads first, as the TOC loads it,
-- and Core.lua builds its instance. Then:
--   * the instance and the key import, against the real library;
--   * the routing, the handshake and the gates, against a fake instance that
--     records SendTo and answers it as scripted - the library's own suite owns
--     the wire; this one owns which stack AltStable picks and what it lets in.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
dofile("tests/libaccountsync.lua")
local LAS = LoadAccountSync("AltStable")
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

local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else
        failed = failed + 1
        print("  FAIL: " .. name .. (detail and ("  -- " .. tostring(detail)) or ""))
    end
end
local function eq(name, got, want) check(name, got == want, ("got %s, want %s"):format(tostring(got), tostring(want))) end

local function flush()
    for _ = 1, 20 do
        if #WoW.timers == 0 then break end
        WoW.flushTimers()
    end
end

------------------------------------------------------------
-- The real instance
------------------------------------------------------------
local real = L.inst
check("Core builds a LibAccountSync instance at load", real ~= nil)
check("  registered under the AltStable tag", LAS.byTag.AltStable == real)
eq("  in independent-message mode (LibAccountSync#18)", real and real.messages, true)
eq("  with SendTo", real and type(real.SendTo), "function")
eq("  and our handler registered right after New", real and real.handler, L.OnMessage)

------------------------------------------------------------
-- The store, and the retired legacy keys (#206)
------------------------------------------------------------
local OWN   = ("a"):rep(32)
local PEER1 = ("b"):rep(32)
do
    -- The legacy channel's keys on disk: no longer imported...
    AltStableConfig = { bnetKey = OWN, bnetTrusted = { [PEER1] = true } }
    local t = L.Store()
    check("the store is built on first use", type(t) == "table" and AltStableConfig.accountSync == t)
    eq("  with no key: the library chooses one", t.key, nil)
    eq("  and nobody trusted from the legacy keys", next(t.trusted), nil)
    check("asked again, the same table (built once)", L.Store() == t)

    -- ...and cleared from disk with the other retired settings.
    AltStableConfig = { bnetKey = OWN, bnetTrusted = { [PEER1] = true },
                        bnetSelfProject = 1, bnetSelfRegion = 1 }
    AltStable.EnsureConfigDefaults()
    eq("the legacy key is cleared", AltStableConfig.bnetKey, nil)
    eq("  and the legacy trusted list", AltStableConfig.bnetTrusted, nil)
    eq("  and bnetSelfProject", AltStableConfig.bnetSelfProject, nil)
    eq("  and bnetSelfRegion", AltStableConfig.bnetSelfRegion, nil)

    AltStableConfig = nil
    eq("before the SavedVariables load, no store", L.Store(), nil)
end

-- The real library's choice: a fresh store of ours joins the household key
-- another addon's store (GlassChat's) already holds, and that store keeps it.
do
    local G = ("e"):rep(32)
    AltStableConfig = { bnetKey = OWN }
    local gc = { key = G, keyAt = 1700000000, trusted = {} }
    local okNew, glass = pcall(LAS.New, LAS, { addon = "GlassChat", store = function() return gc end })
    check("a second addon registers on the same library", okNew and type(glass) == "table", glass)
    local S = LAS.state
    S.key, S.keyAt = nil, nil
    local wasIn = S.loggedIn
    S.loggedIn = true
    local chosen = LAS.impl.OwnKey()
    eq("the household key is GlassChat's, not the legacy one", chosen, G)
    eq("  GlassChat's store keeps its own key", gc.key, G)
    eq("  and ours holds the household key", AltStableConfig.accountSync.key, G)
    -- Back as it was: the rest of this file is not about the real library.
    LAS.byTag.GlassChat = nil
    for i = #LAS.instances, 1, -1 do
        if LAS.instances[i] == glass then table.remove(LAS.instances, i) end
    end
    S.key, S.keyAt, S.loggedIn = nil, nil, wasIn
end

------------------------------------------------------------
-- A fake instance from here on
------------------------------------------------------------
-- SendTo is recorded and answers fake.ret (1 taken, 0 not-ready, nil refused);
-- fake.early, when set, is reported BEFORE SendTo returns, as the library does
-- for a peer without our nonce yet.
local fake
local function freshFake()
    fake = { messages = true, sent = {}, peers = {}, ret = 1, enabled = true }
    function fake.SendTo(guid, msg, onResult)
        fake.sent[#fake.sent + 1] = { guid = guid, msg = msg, onResult = onResult }
        if fake.early then onResult({ guid = guid }, fake.early, "not-ready") end
        if fake.tooLarge and fake.tooLarge(msg) then return nil, "too-large" end
        return fake.ret, fake.why
    end
    function fake.Peers() return fake.peers end
    fake.setCalls = 0
    function fake.SetEnabled(on) fake.enabled = on; fake.setCalls = fake.setCalls + 1 end
    function fake.IsEnabled() return fake.enabled end
    L.inst = fake
    L.Forget()
    return fake
end

local BEE, BEE_GUID = "Bee Surname", "Player-1-0000BEE"
local function listBee() fake.peers = { { name = BEE, guid = BEE_GUID, realm = "R", faction = "Horde" } } end
local function fromBee(payload)
    L.OnMessage(payload, { name = BEE, guid = BEE_GUID, realm = "R", faction = "Horde", proven = "bnet" })
end
local function reset()
    WoW.reset(); T.ResetSyncState()
    AltStableDB = {}
    AltStableConfig = { peerWatermarks = {}, sendAllAccounts = true }
    freshFake()
end
local function wire(kind)
    local out = {}
    for _, m in ipairs(WoW.sent) do
        if not kind or m.text:sub(1, #kind) == kind then out[#out + 1] = m end
    end
    return out
end

------------------------------------------------------------
-- The handshake
------------------------------------------------------------
-- What went to them over the library, by message: the question (CAP8), the
-- answer (CAP8|1), a request (REQ8|...).
local ANSWER = L.MSG_CAP .. "|1"
local function count(msg, prefix)
    local n = 0
    for _, s in ipairs(fake.sent) do
        if (prefix and s.msg:sub(1, #msg) == msg) or s.msg == msg then n = n + 1 end
    end
    return n
end

reset()
listBee()
L.Ping()
eq("a listed own account we have not heard on gets a CAP8 question", count(L.MSG_CAP), 1)
eq("  to its GUID", fake.sent[1] and fake.sent[1].guid, BEE_GUID)
L.Ping()
eq("  not again within 30 s", count(L.MSG_CAP), 1)
for _ = 1, 10 do WoW.now = WoW.now + 31; L.Ping() end
eq("  again every 30 s, five times in all, then no more", count(L.MSG_CAP), 5)
check("not counted as on the library just for being pinged", L.Peer(BEE) == nil)

reset()
listBee()
fromBee(L.MSG_CAP)
check("a CAP8 question from them: on the library", L.Peer(BEE) ~= nil)
eq("  answered with CAP8|1", count(ANSWER), 1)
eq("  and, found only this way, asked for their data", count(T.MSG_REQUEST_V .. "|", true), 1)
fromBee(L.MSG_CAP)
eq("  a second question within 5 s is not answered again", count(ANSWER), 1)
WoW.now = WoW.now + 6
fromBee(L.MSG_CAP)
eq("  but after, it is: they may have reloaded and forgotten us", count(ANSWER), 2)
eq("  and they are not asked for their data twice", count(T.MSG_REQUEST_V .. "|", true), 1)
WoW.now = WoW.now + 6           -- past the rate limit, so only the rule can hold it
fromBee(ANSWER)
eq("an answer is never answered (no ping-pong)", count(ANSWER), 2)
WoW.now = WoW.now + 31
L.Ping()
eq("  and nobody heard on it is pinged", count(L.MSG_CAP), 0)

-- An answer the library refuses (no nonce yet) does not count as given.
reset()
listBee()
fake.ret = 0
fromBee(L.MSG_CAP)
fake.ret = 1
fromBee(L.MSG_CAP)
eq("a refused answer is answered again at the next question", count(ANSWER), 2)

-- A question the library refuses (no nonce yet - it says hello instead) is
-- not counted: asked again at the next tick, not 30 s later (#206: no legacy
-- hello comes first any more, so this is first contact).
reset()
listBee()
fake.ret = 0
L.Ping()
L.Ping()
eq("a refused question is asked again at once", count(L.MSG_CAP), 2)
fake.ret = 1
L.Ping()
eq("  until one is taken", count(L.MSG_CAP), 3)
L.Ping()
eq("  which then waits its 30 s", count(L.MSG_CAP), 3)
for _ = 1, 10 do WoW.now = WoW.now + 31; L.Ping() end
eq("  and refusals did not use up the five tries", count(L.MSG_CAP), 7)

-- An account that never gets a nonce (no addon on the library there at all)
-- is not asked - and so not said hello to by the library - all session.
reset()
listBee()
fake.ret = 0
for _ = 1, 40 do WoW.now = WoW.now + 10; L.Ping() end
eq("refused questions stop after their own budget of 30", count(L.MSG_CAP), 30)

-- First contact is forced past the request throttle: the login whisper to a
-- whitelisted own account sets it, and may have gone nowhere.
reset()
AltStableConfig.whitelist = { BEE }
T.RequestCharacters("WHISPER", BEE)
listBee()
fake.sent = {}
fromBee(L.MSG_CAP)
eq("found on the library moments after a login whisper: still asked", count(T.MSG_REQUEST_V .. "|", true), 1)
T.ResetSyncState()
check("the test seam's reset forgets who is on the library too", next(L.peers) == nil)

-- First contact whose request the library refuses (Codex, #212): their CAP8
-- overtook the library's hello, so we can hear them but not yet send to them.
-- The request stays pending until one goes out.
local REQS = T.MSG_REQUEST_V .. "|"
reset()
listBee()
fake.ret = 0
fromBee(L.MSG_CAP)
eq("first contact, library not ready: the request is tried", count(REQS, true), 1)
fake.ret = 1
WoW.now = WoW.now + 10
L.Ping()
eq("  and tried again at the next tick, once the library is ready", count(REQS, true), 2)
local last = fake.sent[#fake.sent]
L.Ping()
eq("  not again while that one is on its way", count(REQS, true), 2)
last.onResult({ guid = BEE_GUID }, "sent")
WoW.now = WoW.now + 10
L.Ping()
fromBee(L.MSG_CAP)
eq("  and never again once it went out", count(REQS, true), 2)

-- Taken by the library, then failed on the way: asked again too.
reset()
listBee()
fromBee(L.MSG_CAP)
for _, s in ipairs(fake.sent) do
    if s.msg:sub(1, #REQS) == REQS then s.onResult({ guid = BEE_GUID }, "failed", "offline") end
end
local before = count(REQS, true)
L.Ping()
eq("a request that failed on the way is asked again", count(REQS, true), before + 1)

-- Bounded: a library that never becomes ready is not asked all session.
reset()
listBee()
fake.ret = 0
fromBee(L.MSG_CAP)
for _ = 1, 40 do WoW.now = WoW.now + 10; L.Ping() end
eq("a request the library keeps refusing stops after 30 tries", count(REQS, true), 30)
L.Forget()
fake.ret = 1
fromBee(L.MSG_CAP)
eq("  and starts again after Battle.net reconnects (Forget)", count(REQS, true), 31)

-- The fetch state goes with the binding (Codex, #212): a peer asked once,
-- dropped when the library stopped listing it, then found again, is asked
-- again - as on first contact.
reset()
listBee()
fromBee(L.MSG_CAP)
for _, s in ipairs(fake.sent) do
    if s.msg:sub(1, #REQS) == REQS then s.onResult({ guid = BEE_GUID }, "sent") end
end
eq("(asked once, and it went out)", count(REQS, true), 1)
fake.peers = {}
check("(they logged off: the binding is dropped)", L.Peer(BEE) == nil)
listBee()
WoW.now = WoW.now + 6
fromBee(L.MSG_CAP)
eq("found again on the same character: asked for their data again", count(REQS, true), 2)

-- Another character on the same name's binding is a new binding too.
reset()
listBee()
fromBee(L.MSG_CAP)
for _, s in ipairs(fake.sent) do
    if s.msg:sub(1, #REQS) == REQS then s.onResult({ guid = BEE_GUID }, "sent") end
end
local OTHER_GUID = "Player-1-0000B0B"
fake.peers = { { name = BEE, guid = OTHER_GUID, realm = "R", faction = "Horde" } }
WoW.now = WoW.now + 6
L.OnMessage(L.MSG_CAP, { name = BEE, guid = OTHER_GUID, realm = "R", faction = "Horde", proven = "bnet" })
eq("the name on another GUID: asked afresh", count(REQS, true), 2)

-- Refused for good: never asked, however many ticks.
reset()
listBee()
fake.ret = 0
fromBee(L.MSG_CAP)
AltStableConfig.syncAuth = { [BEE:lower()] = "never" }
fake.ret = 1
local n0 = count(REQS, true)
for _ = 1, 5 do WoW.now = WoW.now + 10; L.Ping() end
eq("a peer refused for good after first contact is not asked again", count(REQS, true), n0)

-- Found on the library: said once, with where they are, and trusted like a
-- whitelist entry.
reset()
listBee()
WoW.chatOut = {}
do local log = AltStable.SyncLogLines(); for i = #log, 1, -1 do log[i] = nil end end
fromBee(L.MSG_CAP)
-- The routine sync lines go to the sync log, and to chat only when Options
-- says so (#603): counted in both, cleared together.
local function said(text)
    local n = 0
    for _, l in ipairs(WoW.chatOut) do if l:find(text, 1, true) then n = n + 1 end end
    for _, e in ipairs(AltStable.SyncLogLines()) do if e.msg:find(text, 1, true) then n = n + 1 end end
    return n
end
local function inChat(text)
    for _, l in ipairs(WoW.chatOut) do if l:find(text, 1, true) then return true end end
    return false
end
local function clearSaid()
    WoW.chatOut = {}
    local log = AltStable.SyncLogLines()
    for i = #log, 1, -1 do log[i] = nil end
end
eq("a new own account is announced", said("Found your other account"), 1)
check("  in the sync log, not in chat unless asked for (#603)", not inChat("Found your other account"))
eq("  with its faction and realm", said("(Horde, R)"), 1)
eq("  and is served without asking (#61)", AltStable.SyncAuthFor(BEE), AltStable.AUTH_AUTO)
WoW.now = WoW.now + 6
fromBee(L.MSG_CAP)
eq("  and not announced again", said("Found your other account"), 1)

-- No realm from the library: the database's, for a character synced before.
reset()
fake.peers = { { name = BEE, guid = BEE_GUID, faction = "Horde" } }
AltStableDB[BEE_GUID] = { guid = BEE_GUID, name = BEE, class = "MAGE", level = 1, lastUpdate = 1, realm = "Classic Beta PvE" }
clearSaid()
L.OnMessage(L.MSG_CAP, { name = BEE, guid = BEE_GUID, faction = "Horde", proven = "bnet" })
eq("a record without a realm takes the database's", said("(Horde, Classic Beta PvE)"), 1)

-- Refused for good: noticed, but neither announced nor asked.
reset()
listBee()
AltStableConfig.syncAuth = { [BEE:lower()] = "never" }
clearSaid()
fromBee(L.MSG_CAP)
eq("a refused own account is not announced", said("Found your other account"), 0)
eq("  nor asked for its data", count(T.MSG_REQUEST_V .. "|", true), 0)

-- An own account that never answers is reported by the stall watch: it is
-- online, so silence is worth a line (what the owner saw while #206's switch
-- was off on the other side).
reset()
listBee()
fromBee(L.MSG_CAP)
clearSaid()
WoW.now = WoW.now + 60
flush()
eq("a found account that never answers is reported", said("No sync response from " .. BEE), 1)

-- A character known as our own this session, no longer listed (logged off,
-- another character), is not explained as "factions" when a whisper echoes.
reset()
WoW.faction = "Alliance"
AltStableDB = { [BEE_GUID] = { guid = BEE_GUID, name = BEE, class = "MAGE", level = 60,
                               lastUpdate = 1000, faction = "Horde" } }
listBee()
fromBee(L.MSG_CAP)
fake.peers = {}
WoW.chatOut = {}
SlashCmdList["ALTSTABLE"]("sync " .. BEE)
T.frame:GetScript("OnEvent")(T.frame, "CHAT_MSG_SYSTEM", ERR_CHAT_PLAYER_NOT_FOUND_S:format(BEE))
flush()
check("an own account that just left is not explained as 'factions'",
      said("through Battle.net") == 1 and said("do not cross factions") == 0)
WoW.faction = "Horde"

-- Battle.net game data is nobody's business now (#206): the legacy channel's
-- event is not even registered, and a REQ8 handed to the handler anyway is
-- dropped - not served, not asked about.
check("BN_CHAT_MSG_ADDON is not registered", not T.frame:IsEventRegistered("BN_CHAT_MSG_ADDON"))
check("  while Battle.net's coming and going still is", T.frame:IsEventRegistered("BN_CONNECTED")
      and T.frame:IsEventRegistered("BN_DISCONNECTED") and T.frame:IsEventRegistered("BN_INFO_CHANGED"))
reset()
WoW.bn.accounts[7] = { characterName = BEE, playerGuid = BEE_GUID, isOnline = true,
                       clientProgram = "WoW", wowProjectID = 18, isInCurrentRegion = true, regionID = 90,
                       factionName = "Horde", realmName = "R", bnetAccountID = WoW.bn.me }
T.frame:GetScript("OnEvent")(T.frame, "BN_CHAT_MSG_ADDON", T.PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER", 7)
flush()
eq("a legacy request over Battle.net game data is not answered", #WoW.sent, 0)
eq("  nor asked about", #AltStable.PendingSyncRequests(), 0)
check("  and does not make them our own account", not AltStable.IsOwnBNetPeer(BEE))
WoW.bn.accounts[7] = nil

-- /alts bnet: the switch, the library's own account of itself, and who is on
-- it - nothing from the legacy discovery's id walk (#206).
reset()
listBee()
fromBee(L.MSG_CAP)
fake.Diagnostics = function()
    local lines, k = { "LibAccountSync-1.0 r5, stand-in" }, 0
    return function() k = k + 1; return lines[k] end
end
WoW.chatOut = {}
SlashCmdList["ALTSTABLE"]("bnet")
eq("/alts bnet gives the switch", said("Battle.net sync: setting on"), 1)
eq("  the library's own lines", said("LibAccountSync-1.0 r5, stand-in"), 1)
eq("  and who is on the library", said("on the library: " .. BEE), 1)
eq("  and nothing from the old id walk", said("game account(s) known") + said("id 7:"), 0)

-- The library no longer lists them (logged off, another character): not ours.
reset()
listBee()
fromBee(L.MSG_CAP)
fake.peers = {}
check("a peer the library stops listing is forgotten", L.Peer(BEE) == nil)
check("  and is not our own account any more", not AltStable.IsOwnBNetPeer(BEE))
listBee()
fake.peers[1].name = "Other Name"
fromBee(L.MSG_CAP)
check("a GUID now listed under another name is not ours under the old one", L.Peer(BEE) == nil)

------------------------------------------------------------
-- Requests: which stack
------------------------------------------------------------
local REQ = T.MSG_REQUEST_V .. "|0"

reset()
L.SendRequest(REQ, "WHISPER", BEE, "ALERT")
eq("a peer not heard on the library: the request is whispered", #wire(T.MSG_REQUEST_V), 1)
eq("  and nothing over the library", #fake.sent, 0)

reset()
listBee()
fromBee(L.MSG_CAP)
fake.sent = {}
local sentResults = {}
L.SendRequest(REQ, "BNET", BEE, "ALERT", function(ok) sentResults[#sentResults + 1] = ok end)
eq("on the library: one SendTo", #fake.sent, 1)
eq("  to their GUID", fake.sent[1] and fake.sent[1].guid, BEE_GUID)
eq("  the same number, marked as taking parts (#789)", fake.sent[1] and fake.sent[1].msg, T.MSG_REQUEST_V .. "|+0")
eq("  and no whisper", #wire(), 0)
eq("  onSent waits for the library", #sentResults, 0)
fake.sent[1].onResult({ guid = BEE_GUID }, "sent")
eq("  then runs once", #sentResults, 1)
eq("  with true", sentResults[1], true)

-- A refusal reported before SendTo returns: the fallback's onSent is the only one.
reset()
listBee()
fromBee(L.MSG_CAP)
fake.sent, fake.ret, fake.early = {}, 0, "failed"
sentResults = {}
L.SendRequest(REQ, "WHISPER", BEE, "ALERT", function(ok) sentResults[#sentResults + 1] = ok end)
eq("refused (not-ready): a whispered request falls back to the whisper", #wire(T.MSG_REQUEST_V), 1)
eq("  one SendTo, never a second try or a broadcast", #fake.sent, 1)
eq("  and onSent runs once, the fallback's", #sentResults, 1)
fake.early = nil

-- Taken, then reported failed later (offline, no route): onSent(false), once.
reset()
listBee()
fromBee(L.MSG_CAP)
fake.sent = {}
sentResults = {}
L.SendRequest(REQ, "BNET", BEE, "ALERT", function(ok) sentResults[#sentResults + 1] = ok end)
fake.sent[1].onResult({ guid = BEE_GUID }, "failed", "offline")
eq("a send that fails after starting: onSent(false)", sentResults[1], false)
eq("  once, with no fallback (the library took it)", #sentResults, 1)
eq("  and no whisper", #wire(), 0)

-- Taken, and reported "sent" before SendTo returned (ChatThrottleLib sent at once).
reset()
listBee()
fromBee(L.MSG_CAP)
fake.sent, fake.early = {}, "sent"
sentResults = {}
L.SendRequest(REQ, "BNET", BEE, "ALERT", function(ok) sentResults[#sentResults + 1] = ok end)
eq("a report that comes before the return is held, then given once", #sentResults, 1)
eq("  as true", sentResults[1], true)
fake.early = nil

-- Never the library for an answer to a whisper.
reset()
listBee()
fromBee(L.MSG_CAP)
fake.sent = {}
L.SendRequest(REQ, "WHISPER_DIRECT", BEE, "ALERT")
eq("WHISPER_DIRECT stays a whisper", #wire(T.MSG_REQUEST_V), 1)
eq("  and never the library", #fake.sent, 0)

-- A copy without the #18 delivery, or without SendTo: not the library.
for _, case in ipairs({ { "a snapshot-mode copy (messages ~= true)", function() fake.messages = nil end },
                        { "a copy without SendTo", function() fake.SendTo = nil end } }) do
    reset()
    listBee()
    fromBee(L.MSG_CAP)
    fake.sent = {}
    case[2]()
    L.SendRequest(REQ, "BNET", BEE, "ALERT")
    eq(case[1] .. ": nothing over the library", #fake.sent, 0)
end

-- Checked when used, not cached at load: an instance an older copy made gains
-- SendTo when a newer copy loads.
reset()
listBee()
local gained = fake.SendTo
fake.SendTo = nil
fromBee(L.MSG_CAP)
fake.SendTo = gained
fake.sent = {}
L.SendRequest(REQ, "BNET", BEE, "ALERT")
eq("SendTo gained after load is used", #fake.sent, 1)

------------------------------------------------------------
-- Replies and pushes: the whole payload, deflated, to one peer
------------------------------------------------------------
local function seed()
    AltStableDB = {
        ["Player-1-A"] = { guid = "Player-1-A", name = "Alpha", class = "MAGE", level = 60, lastUpdate = 1000 },
        ["Player-1-B"] = { guid = "Player-1-B", name = "Beta", class = "ROGUE", level = 42, lastUpdate = 1000 },
    }
end
local function dbSent()
    for _, s in ipairs(fake.sent) do
        if s.msg:sub(1, #L.MSG_DB + 1) == L.MSG_DB .. "|" then return s end
    end
end

reset()
seed()
listBee()
fromBee(L.MSG_CAP)
fake.sent = {}
fromBee(REQ)
flush()
local db = dbSent()
check("a request over the library is served over the library", db ~= nil)
eq("  to their GUID", db and db.guid, BEE_GUID)
local raw = db and LD:DecompressDeflate(db.msg:sub(#L.MSG_DB + 2))
check("  one whole deflated payload", type(raw) == "string" and raw:find("Alpha", 1, true) ~= nil, raw)
check("  with our clock at the end, as the whispered stream has", raw and raw:find("\n==NOW==:", 1, true) ~= nil, raw)
eq("  and no whispered chunks", #wire(T.MSG_CHUNK_V), 0)

-- #422: a full reply owed to a peer (the scope generation moved) is spent only
-- when the reply goes. Refused by the library with no other way across, it
-- stays owed, and the next request gets it in full.
do
    reset()
    WoW.now = 100000
    seed()
    listBee()
    fromBee(L.MSG_CAP)
    AltStableConfig.syncScopeGeneration = 1
    local function spent()
        for _, g in pairs(AltStableConfig.peerScopeGeneration or {}) do if g == 1 then return true end end
        return false
    end
    fake.sent, fake.ret = {}, nil
    fromBee(T.MSG_REQUEST_V .. "|2000")
    flush()
    eq("#422: a request over Battle.net, refused by the library: nothing goes", #wire(T.MSG_CHUNK_V), 0)
    check("  and the full reply stays owed", not spent())
    -- Taken by the library, then reported failed (Codex, #450): still owed.
    fake.sent, fake.ret = {}, 1
    fromBee(T.MSG_REQUEST_V .. "|2000")
    flush()
    local taken = dbSent()
    check("  a reply the library takes is not spent before it reports", taken ~= nil and not spent())
    if taken then taken.onResult({ guid = BEE_GUID }, "failed", "offline") end
    check("  nor when it reports the send failed", not spent())
    fake.sent, fake.ret = {}, 1
    fromBee(T.MSG_REQUEST_V .. "|2000")
    flush()
    local again = dbSent()
    local body = again and LD:DecompressDeflate(again.msg:sub(#L.MSG_DB + 2))
    check("  so the next request is answered in full, below its watermark",
          type(body) == "string" and body:find("Alpha", 1, true) ~= nil, body)
    if again then again.onResult({ guid = BEE_GUID }, "sent") end
    check("  and once the library says it went, it is spent", spent())
    -- A report that comes after a newer reply was spent never lowers it.
    for k in pairs(AltStableConfig.peerScopeGeneration) do AltStableConfig.peerScopeGeneration[k] = 5 end
    if again then again.onResult({ guid = BEE_GUID }, "sent") end
    local five = true
    for _, g in pairs(AltStableConfig.peerScopeGeneration) do five = five and g == 5 end
    check("  and a late report never lowers a newer one", five)
    for k in pairs(AltStableConfig.peerScopeGeneration) do AltStableConfig.peerScopeGeneration[k] = 1 end

    -- Too large never gets better by asking again (Codex round 10): spent all
    -- the same, so the next request's delta, which fits, goes.
    AltStableConfig.syncScopeGeneration = 2
    AltStableDB["Player-1-C"] = { guid = "Player-1-C", name = "Gamma", class = "MAGE", level = 10, lastUpdate = 5101 }
    local function spentAt2()
        for _, g in pairs(AltStableConfig.peerScopeGeneration or {}) do if g == 2 then return true end end
        return false
    end
    fake.sent, fake.ret, fake.why = {}, nil, "too-large"
    fromBee(T.MSG_REQUEST_V .. "|4700")
    flush()
    check("  a full reply refused as too large is spent anyway", spentAt2())
    fake.sent, fake.ret, fake.why = {}, 1, nil
    fromBee(T.MSG_REQUEST_V .. "|4700")
    flush()
    local delta = dbSent()
    local dbody = delta and LD:DecompressDeflate(delta.msg:sub(#L.MSG_DB + 2))
    check("  so the next request gets its delta",
          type(dbody) == "string" and dbody:find("Gamma", 1, true) ~= nil and not dbody:find("Alpha", 1, true), dbody)
end

-- A delta too large because of the records we relayed (Codex, #450): it goes
-- without them, so our own changes still reach the peer.
do
    reset()
    WoW.now = 100000
    seed()
    listBee()
    fromBee(L.MSG_CAP)
    AltStableDB["Player-9-R"] = { guid = "Player-9-R", name = "Relayed", class = "MAGE", level = 9,
                                  lastUpdate = 1000, changedAt = 99000 }
    AltStableDB["Player-1-S"] = { guid = "Player-1-S", name = "Starred", class = "MAGE", level = 9,
                                  lastUpdate = 1000, changedAt = 99000, scannedHere = true }
    AltStableDB["Player-9-N"] = { guid = "Player-9-N", name = "Newest", class = "MAGE", level = 9,
                                  lastUpdate = 99500 }
    local function body(s) return s and LD:DecompressDeflate(s.msg:sub(#L.MSG_DB + 2)) end
    local function has(s, text) local b = body(s); return type(b) == "string" and b:find(text, 1, true) ~= nil end
    fake.sent, fake.ret = {}, 1
    fake.tooLarge = function(msg) return has({ msg = msg }, "Relayed") end
    WoW.chatOut = {}
    fromBee(T.MSG_REQUEST_V .. "|98000")
    flush()
    local last = fake.sent[#fake.sent]
    eq("#422: a delta too large with the relayed records is sent again", #fake.sent, 2)
    check("  the first one had them", has(fake.sent[1], "Relayed") and has(fake.sent[1], "Starred"))
    check("  the second goes without them", last and has(last, "Newest") and not has(last, "Relayed"), body(last))
    check("  but keeps our own marked alt", has(last, "Starred"), body(last))
    local told = 0
    for _, l in ipairs(WoW.chatOut) do if l:find("too large", 1, true) then told = told + 1 end end
    eq("  and the player is not told it was too large", told, 0)

    -- A relayed record the narrower delta still sends (by its Last Online
    -- here) sends only its plugin data past the watermark (Codex, #450).
    AltStableDB["Player-9-K"] = { guid = "Player-9-K", name = "Kept", class = "MAGE", level = 9,
                                  lastUpdate = 99500, changedAt = 99000 }
    AltStable.plugins = AltStable.plugins or {}
    local blobs = { id = "blobs", OnSerialize = function(guid, since)
        return (since == 0 and "WHOLE_" or "PART_") .. guid
    end }
    table.insert(AltStable.plugins, blobs)
    fake.sent = {}
    fromBee(T.MSG_REQUEST_V .. "|98000")
    flush()
    last = fake.sent[#fake.sent]
    eq("  with a plugin too: sent again", #fake.sent, 2)
    check("  the first one sends the relayed record's plugin data whole", has(fake.sent[1], "WHOLE_Player-9-K"))
    check("  the second keeps the record", has(last, "Kept"), body(last))
    check("  with only its plugin data past the watermark",
          has(last, "PART_Player-9-K") and not has(last, "WHOLE_Player-9-K"), body(last))
    check("  and our own marked alt's whole", has(last, "WHOLE_Player-1-S"), body(last))
    -- The same for a camp member, and with only our account's records.
    AltStableDB["Player-9-K"].lastUpdate = 1000
    local camp = T.SerializeFullDB(false, 98000, { ["Player-9-K"] = true }, true)
    check("  a relayed camp member in the narrower delta: plugin data past the watermark only",
          camp:find("PART_Player-9-K", 1, true) ~= nil and not camp:find("WHOLE_Player-9-K", 1, true), camp)
    AltStableDB["Player-9-K"].lastUpdate, AltStableDB["Player-9-K"].account = 99500, "1"
    AltStableConfig.accountNumber = "1"
    local mineOnly = T.SerializeFullDB(true, 98000, nil, true)
    check("  and in an account-only one",
          mineOnly:find("PART_Player-9-K", 1, true) ~= nil and not mineOnly:find("WHOLE_Player-9-K", 1, true), mineOnly)
    AltStableConfig.accountNumber = nil
    for i = #AltStable.plugins, 1, -1 do
        if AltStable.plugins[i] == blobs then table.remove(AltStable.plugins, i) end
    end
    AltStableDB["Player-9-K"] = nil

    -- Still too large without them: told once, nothing went.
    fake.sent = {}
    fake.tooLarge = function() return true end
    WoW.chatOut = {}
    eq("  still too large: the narrower one is refused too",
       select(2, T.SendFullDatabase("BNET", BEE, 98000)), "too-large")
    eq("  after two tries", #fake.sent, 2)
    told = 0
    for _, l in ipairs(WoW.chatOut) do if l:find("too large", 1, true) then told = told + 1 end end
    eq("  and the player is told once", told, 1)

    -- A full reply has nothing narrower to try: one refusal.
    fake.sent = {}
    T.SendFullDatabase("BNET", BEE, 0)
    eq("  a full reply too large is tried once", #fake.sent, 1)
    fake.tooLarge = nil

    -- Not ready is not about size: nothing narrower is tried.
    fake.sent, fake.ret, fake.why = {}, nil, "not-ready"
    T.SendFullDatabase("BNET", BEE, 98000)
    eq("  a delta refused as not ready is tried once", #fake.sent, 1)
    fake.ret, fake.why = 1, nil
end

-- A whisper to our own account on the library: the library, not the whisper.
reset()
seed()
listBee()
fromBee(L.MSG_CAP)
fake.sent = {}
T.SendFullDatabase("WHISPER", BEE)
check("a push by whisper to an own account on the library goes over it", dbSent() ~= nil)
eq("  and not also as whispered chunks", #wire(T.MSG_CHUNK_V), 0)

-- Refused (too large, not-ready): a whispered push falls back to whispered
-- chunks for this one send - still to this one peer.
reset()
seed()
listBee()
fromBee(L.MSG_CAP)
fake.sent, fake.ret = {}, nil
T.SendFullDatabase("WHISPER", BEE)
check("a refused push goes out as whispered chunks", #wire(T.MSG_CHUNK_V) > 0)
eq("  after one SendTo", #fake.sent, 1)
for _, m in ipairs(wire()) do
    if m.target ~= BEE then check("  every whisper to them alone", false, m.target) break end
end

-- #669: both sends deflate at level 5. Level 8 ran too long in game on a full
-- database. The same refused push goes through both: the library, then the
-- whispered chunks.
do
    local realCompress, levels = LD.CompressDeflate, {}
    LD.CompressDeflate = function(self, str, configs)
        levels[#levels + 1] = tostring(configs and configs.level)
        return realCompress(self, str, configs)
    end
    reset()
    seed()
    listBee()
    fromBee(L.MSG_CAP)
    fake.sent, fake.ret = {}, nil
    T.SendFullDatabase("WHISPER", BEE)
    LD.CompressDeflate = realCompress
    eq("a sync payload is deflated at level 5, on the library and on the whisper",
       table.concat(levels, ","), "5,5")
end

-- #670 (Codex): level 5's bytes can cross the cap where level 8's did not. A
-- Battle.net payload just over it goes again at level 8, on the next frame.
-- Deflate is stubbed to a size per level; the fake refuses as the library does.
do
    local realCompress, sizes, levels = LD.CompressDeflate, {}, {}
    LD.CompressDeflate = function(_, _, configs)
        levels[#levels + 1] = configs.level
        return string.rep("z", sizes[configs.level])
    end
    local function setup(at5, at8)
        reset()
        seed()
        listBee()
        fromBee(L.MSG_CAP)
        sizes[5], sizes[8], levels = at5, at8, {}
        fake.sent, fake.ret = {}, 1
        fake.tooLarge = function(msg) return #msg > L.MAX_PAYLOAD end
        WoW.chatOut = {}
    end
    local function told()
        local n = 0
        for _, l in ipairs(WoW.chatOut) do if l:find("too large", 1, true) then n = n + 1 end end
        return n
    end
    local results = {}
    local function onDone(ok, why) results[#results + 1] = tostring(ok) .. "/" .. tostring(why) end

    -- Just over at 5, fits at 8: taken, and it goes on the next frame.
    setup(33000, 30000)
    results = {}
    local went = T.ChunkAndSendPayload("payload", "BNET", BEE, onDone)
    eq("#670: just over the cap at level 5: taken", went, true)
    eq("  nothing more in the same frame", #fake.sent, 1)
    flush()
    eq("  then sent again", #fake.sent, 2)
    eq("  at level 8", table.concat(levels, ","), "5,8")
    eq("  and the library has it", fake.sent[2] and #fake.sent[2].msg, #L.MSG_DB + 1 + 30000)
    eq("  the player is not told it was too large", told(), 0)
    if fake.sent[2] then fake.sent[2].onResult({ guid = BEE_GUID }, "sent") end
    eq("  onDone once, when the library says it went", table.concat(results, ","), "true/nil")

    -- Too large at 8 as well: told once, and onDone says why.
    setup(33000, 33500)
    results = {}
    eq("  too large at level 8 too: still taken", T.ChunkAndSendPayload("payload", "BNET", BEE, onDone), true)
    flush()
    eq("  tried at both levels", table.concat(levels, ","), "5,8")
    eq("  the player is told once", told(), 1)
    eq("  onDone gets the refusal", table.concat(results, ","), "false/too-large")

    -- Far over the cap: level 8 is not tried.
    setup(40000, 33500)
    local ok, why = T.ChunkAndSendPayload("payload", "BNET", BEE)
    flush()
    eq("  far over the cap: refused at once", tostring(ok) .. "/" .. tostring(why), "false/too-large")
    eq("  at level 5 only", table.concat(levels, ","), "5")
    eq("  and the player is told once", told(), 1)

    -- Quiet (a delta with a narrower one to try) gets the level-8 try too (Codex,
    -- #670), without telling the player when that is refused as well.
    setup(33000, 33500)
    results = {}
    eq("  quiet, just over: taken for the level-8 try",
       T.ChunkAndSendPayload("payload", "BNET", BEE, onDone, true), true)
    flush()
    eq("  tried at both levels", table.concat(levels, ","), "5,8")
    eq("  the player is not told", told(), 0)
    eq("  onDone gets the refusal", table.concat(results, ","), "false/too-large")

    -- The player refuses the peer between the two frames (Codex, #670).
    setup(33000, 30000)
    results = {}
    T.ChunkAndSendPayload("payload", "BNET", BEE, onDone)
    AltStableConfig.syncAuth = { [BEE:lower()] = "never" }
    flush()
    AltStableConfig.syncAuth = nil
    eq("  refused for good before the retry: nothing more goes", #fake.sent, 1)
    eq("  not even deflated again", table.concat(levels, ","), "5")
    eq("  and onDone says it was cancelled", table.concat(results, ","), "false/cancelled")
    setup(33000, 30000)
    results = {}
    local allow = true
    T.ChunkAndSendPayload("payload", "BNET", BEE, onDone, nil, nil, function() return allow end)
    allow = false
    flush()
    eq("  the caller's own check (a reply's current consent) is asked too", #fake.sent, 1)
    eq("  cancelled as well", table.concat(results, ","), "false/cancelled")
    setup(33000, 30000)
    results = {}
    T.ChunkAndSendPayload("payload", "BNET", BEE, onDone)
    fake.peers = {}
    L.Forget()
    flush()
    eq("  the peer gone from the library before the retry: nothing more goes", #fake.sent, 1)
    eq("  cancelled", table.concat(results, ","), "false/cancelled")

    -- An owed full reply refused at level 8 too is spent, as a refusal at 5 is.
    setup(33000, 33500)
    WoW.now = 100000
    AltStableConfig.syncScopeGeneration = 7
    fromBee(T.MSG_REQUEST_V .. "|2000")
    flush()
    local spent = false
    for _, g in pairs(AltStableConfig.peerScopeGeneration or {}) do spent = spent or g == 7 end
    eq("  an owed reply: tried at both levels", table.concat(levels, ","), "5,8")
    check("  and spent once level 8 is refused too", spent)

    -- An owed reply cancelled between the frames is not spent: it stays owed.
    setup(33000, 30000)
    WoW.now = 100000
    AltStableConfig.syncScopeGeneration = 8
    fromBee(T.MSG_REQUEST_V .. "|2000")
    while #WoW.timers > 0 and #fake.sent == 0 do WoW.flushTimers() end   -- the reply's own delay
    AltStableConfig.syncAuth = { [BEE:lower()] = "never" }
    flush()
    AltStableConfig.syncAuth = nil
    spent = false
    for _, g in pairs(AltStableConfig.peerScopeGeneration or {}) do spent = spent or g == 8 end
    eq("  an owed reply refused for good before the retry: one send only", #fake.sent, 1)
    check("  and not spent", not spent)

    -- A delta just over the cap at 5 that fits at 8 goes whole, relayed records
    -- and all; the narrower one is only for a delta that can't fit at all.
    -- The stub sizes by what the payload holds: the whole delta has "Relayed".
    local realStub = LD.CompressDeflate
    LD.CompressDeflate = function(_, str, configs)
        levels[#levels + 1] = configs.level .. (str:find("Relayed", 1, true) and "w" or "n")
        local whole = str:find("Relayed", 1, true)
        return string.rep("z", whole and (configs.level == 8 and 30000 or 33000) or 1000)
    end
    local function relayed()
        AltStableDB["Player-9-R"] = { guid = "Player-9-R", name = "Relayed", class = "MAGE", level = 9,
                                      lastUpdate = 1000, changedAt = 99000 }
        AltStableDB["Player-9-N"] = { guid = "Player-9-N", name = "Newest", class = "MAGE", level = 9,
                                      lastUpdate = 99500 }
    end
    setup(33000, 30000)
    relayed()
    ok = T.SendFullDatabase("BNET", BEE, 98000)
    flush()
    eq("  a delta just over at 5: taken", ok, true)
    eq("  whole, at 5 then 8, the narrower never built", table.concat(levels, ","), "5w,8w")
    eq("  and it goes", #fake.sent, 2)
    -- Too large at 8 as well: then the narrower one, on a later frame, owns onDone.
    LD.CompressDeflate = function(_, str, configs)
        levels[#levels + 1] = configs.level .. (str:find("Relayed", 1, true) and "w" or "n")
        local whole = str:find("Relayed", 1, true)
        return string.rep("z", whole and (configs.level == 8 and 33500 or 33000) or 1000)
    end
    setup(33000, 30000)
    relayed()
    WoW.chatOut = {}
    ok = T.SendFullDatabase("BNET", BEE, 98000)
    flush()
    eq("  too large at 8 too: the narrower one goes next", table.concat(levels, ","), "5w,8w,5n")
    eq("  sent", #fake.sent, 3)
    eq("  and the player is not told", told(), 0)
    -- Frame by frame: level 8 on the next frame, the narrower one on the one after.
    setup(33000, 30000)
    relayed()
    T.SendFullDatabase("BNET", BEE, 98000)
    WoW.flushTimers()
    eq("  frame 2: level 8 alone", table.concat(levels, ","), "5w,8w")
    WoW.flushTimers()
    eq("  frame 3: then the narrower one", table.concat(levels, ","), "5w,8w,5n")
    -- The narrower one too large as well, past the window: onDone hears it.
    LD.CompressDeflate = function(_, str, configs)
        levels[#levels + 1] = configs.level .. (str:find("Relayed", 1, true) and "w" or "n")
        local whole = str:find("Relayed", 1, true)
        return string.rep("z", whole and (configs.level == 8 and 33500 or 33000) or 40000)
    end
    setup(33000, 30000)
    relayed()
    results = {}
    T.SendFullDatabase("BNET", BEE, 98000, onDone)
    flush()
    eq("  the narrower one refused too: tried once", table.concat(levels, ","), "5w,8w,5n")
    eq("  onDone gets it, once", table.concat(results, ","), "false/too-large")
    eq("  and the player is told once", told(), 1)
    LD.CompressDeflate = realStub

    -- #789: a full database that can't fit is deflated once, not at every
    -- request, and an answer says so once a session.
    LD.CompressDeflate = function(_, _, configs)
        levels[#levels + 1] = configs.level
        return string.rep("z", sizes[configs.level])
    end
    local function serve(raw, typed)
        return select(2, T.ChunkAndSendPayload(string.rep("p", raw), "BNET", BEE, nil, nil, not typed, nil, nil, true))
    end
    setup(40000, 37000)
    eq("#789: a full database far over the cap: refused", serve(90000), "too-large")
    eq("  asked again: refused again", serve(90000), "too-large")
    eq("  grown since: the same", serve(95000), "too-large")
    eq("  a little smaller: the same", serve(89000), "too-large")
    eq("  deflated only the first time", table.concat(levels, ","), "5")
    eq("  sent to the library only the first time", #fake.sent, 1)
    eq("  the player is told once", told(), 1)
    check("  and what to do about it", table.concat(WoW.chatOut, " "):find("Options > Modules", 1, true) ~= nil)
    eq("  a typed sync is refused too", serve(90000, true), "too-large")
    eq("  and always says why", told(), 2)
    eq("  after a real try", table.concat(levels, ","), "5,5")
    levels = {}
    -- 40000 less 2400 is under the margin: level 8 could fit.
    sizes[5], sizes[8] = 33000, 30000
    eq("  shrunk enough: taken", serve(87600), nil)
    flush()
    eq("  deflated again, at both levels", table.concat(levels, ","), "5,8")

    -- The same length, other content that deflates better (Codex, #790): a
    -- typed sync, a scope change and time each get a real try.
    setup(40000, 37000)
    serve(90000)
    sizes[5] = 20000
    eq("  same length, now fits: held for the next answer", serve(90000), "too-large")
    eq("  a typed sync goes", serve(90000, true), nil)
    setup(40000, 37000)
    serve(90000)
    sizes[5] = 20000
    AltStableConfig.syncScopeGeneration = (AltStableConfig.syncScopeGeneration or 0) + 1
    eq("  the scope changed: goes", serve(90000), nil)
    -- Changed between the two levels' frames: the refusal is the old scope's,
    -- and the reply owed for the new one gets its own try (Codex, #790).
    setup(33000, 33500)
    serve(90000)
    AltStableConfig.syncScopeGeneration = (AltStableConfig.syncScopeGeneration or 0) + 1
    flush()
    eq("  refused at level 8 after the scope changed", table.concat(levels, ","), "5,8")
    sizes[5] = 20000
    eq("  the new scope's own reply goes", serve(90000), nil)
    setup(40000, 37000)
    serve(90000)
    sizes[5] = 20000
    WoW.now = WoW.now + L.REFUSED_HOLD - 1
    eq("  just short of ten minutes: held", serve(90000), "too-large")
    WoW.now = WoW.now + 1
    eq("  ten minutes on: goes", serve(90000), nil)

    -- Refused at level 8: held to the cap itself.
    setup(33000, 33500)
    serve(90000)
    flush()
    eq("  refused at level 8 as well", table.concat(levels, ","), "5,8")
    eq("  then refused without deflating", serve(89500), "too-large")
    eq("  neither level again", table.concat(levels, ","), "5,8")
    serve(89200)
    eq("  until it could fit", table.concat(levels, ","), "5,8,5")
    flush()

    -- A delta is another payload: a refused full database says nothing of it.
    setup(40000, 37000)
    serve(90000)
    T.ChunkAndSendPayload(string.rep("p", 90000), "BNET", BEE, nil, nil, true)
    eq("  a delta is always deflated", table.concat(levels, ","), "5,5")

    -- Through the request itself, as an account that never got a first reply
    -- asks: everything, each time.
    setup(40000, 37000)
    AltStableConfig.syncAuth = { [BEE:lower()] = "auto" }
    for _ = 1, 3 do
        fromBee(T.MSG_REQUEST_V .. "|0")
        flush()
        WoW.now = WoW.now + 120
    end
    eq("  three requests for everything: deflated once", table.concat(levels, ","), "5")
    eq("  and told once", told(), 1)

    LD.CompressDeflate = realCompress
    fake.tooLarge = nil
    AltStableConfig.syncScopeGeneration = nil
end

------------------------------------------------------------
-- Inbound: the same gates as the whisper path
------------------------------------------------------------
local function deflated(text) return L.MSG_DB .. "|" .. LD:CompressDeflate(text, { level = 8 }) end
local function payloadOf(db)
    local saved = AltStableDB
    AltStableDB = db
    local p = T.SerializeFullDB(false)
    AltStableDB = saved
    return p
end
local theirs = payloadOf({
    ["Player-9-Z"] = { guid = "Player-9-Z", name = "Zed", class = "DRUID", level = 30, lastUpdate = 2000 },
})

reset()
listBee()
fromBee(deflated(theirs))
check("a database from our own account over the library is merged", AltStableDB["Player-9-Z"] ~= nil)
check("  and counts as on the library", L.Peer(BEE) ~= nil)

reset()
listBee()
AltStableConfig.syncAuth = { [T.AuthKey and T.AuthKey(BEE) or BEE:lower()] = "never" }
fromBee(deflated(theirs))
check("refused for good: a database is dropped unread", AltStableDB["Player-9-Z"] == nil)
fromBee(REQ)
flush()
check("  and a request is not served", dbSent() == nil and #wire(T.MSG_CHUNK_V) == 0)

-- Not (or no longer) listed by the library as ours: not trusted as ours.
reset()
fromBee(deflated(theirs))
check("from a GUID the library does not list: not admitted", AltStableDB["Player-9-Z"] == nil)

reset()
listBee()
fromBee(L.MSG_DB .. "|not deflate at all")
check("undecodable: nothing merged", next(AltStableDB) == nil)

reset()
listBee()
fromBee("WHAT9|something")
fromBee("")
check("an unknown command or an empty payload is ignored",
      next(AltStableDB) == nil and count(ANSWER) == 0 and count(L.MSG_DB .. "|", true) == 0)

-- Battle.net gone, or the switch off: nobody is on the library any more.
reset()
listBee()
fromBee(L.MSG_CAP)
T.frame:GetScript("OnEvent")(T.frame, "BN_DISCONNECTED")
check("BN_DISCONNECTED forgets who runs the library", next(L.peers) == nil)

reset()
listBee()
fromBee(L.MSG_CAP)
AltStableConfig.bnetSync = false
AltStable.RescanOwnAccounts()
eq("switching Battle.net sync off switches the library off", fake.enabled, false)
check("  and forgets who runs it", next(L.peers) == nil)
AltStableConfig.bnetSync = nil
AltStable.RescanOwnAccounts()
eq("  and on again", fake.enabled, true)
local calls = fake.setCalls
AltStable.RescanOwnAccounts()
AltStable.RescanOwnAccounts()
eq("  told only when the switch changes, not on every scan", fake.setCalls, calls)

-- The library refuses a database (too large, not-ready) sent as "BNET": there
-- is no other way across, so it goes nowhere, and no whisper reaches anyone.
reset()
seed()
listBee()
fromBee(L.MSG_CAP)
fake.sent, fake.ret = {}, nil
T.SendFullDatabase("BNET", BEE)
eq("a refused database over \"BNET\": no whisper to anyone", #wire(), 0)
eq("  after its one SendTo", count(L.MSG_DB .. "|", true), 1)

-- Refused as too large: that never gets better by asking again, so the player
-- is told - once per send, naming who and the limit. Any other refusal is the
-- requester's stall watch to report.
local function saidHere(text)
    for _, l in ipairs(WoW.chatOut) do if l:find(text, 1, true) then return true end end
    return false
end
reset()
seed()
listBee()
fromBee(L.MSG_CAP)
fake.sent, fake.ret, fake.why = {}, nil, "too-large"
WoW.chatOut = {}
T.SendFullDatabase("BNET", BEE)
check("a database the library finds too large is reported", saidHere("too large to send to " .. BEE))
check("  with the limit", saidHere("the limit is 32 KB"))
fake.why = "not-ready"
WoW.chatOut = {}
T.SendFullDatabase("BNET", BEE)
check("  a not-ready refusal is not called too large", not saidHere("too large"))
fake.why = nil

------------------------------------------------------------
-- A peer only the library proved ours is a sync target (Codex, #204)
------------------------------------------------------------
local function targetsFor(name)
    local out = {}
    for _, t in ipairs(T.GetSyncTargets()) do
        if t.target == name then out[#out + 1] = t end
    end
    return out
end

reset()
listBee()
fromBee(L.MSG_CAP)
local tb = targetsFor(BEE)
eq("a library-only peer is a sync target", #tb, 1)
eq("  over \"BNET\", the library route", tb[1] and tb[1].channel, "BNET")
AltStableConfig.whitelist = { BEE }
eq("  once, whitelisted as well", #targetsFor(BEE), 1)
eq("  over \"WHISPER\" then: the library still, with the whisper to fall back on",
   targetsFor(BEE)[1] and targetsFor(BEE)[1].channel, "WHISPER")
eq("  the route /alts sync <name> takes too", AltStable.SyncChannelFor(BEE), "WHISPER")
AltStableConfig.whitelist = nil
AltStableConfig.syncAuth = { [BEE:lower()] = "never" }
eq("  never, when refused for good", #targetsFor(BEE), 0)
AltStableConfig.syncAuth = nil
fake.peers = {}
eq("  and not once the library stops listing it", #targetsFor(BEE), 0)

-- /alts cleanup wipes the database, then pushes and asks every target: a
-- library-only peer is how the data comes back.
reset()
seed()
listBee()
fromBee(L.MSG_CAP)
fake.sent = {}
local realRefresh = AltStable.RefreshSheet
AltStable.RefreshSheet = nil
SlashCmdList["ALTSTABLE"]("cleanup")
for _ = 1, 5 do WoW.now = WoW.now + 5; flush() end
AltStable.RefreshSheet = realRefresh
check("/alts cleanup pushes to a library-only peer", count(L.MSG_DB .. "|", true) >= 1)
check("  and asks it for its data back", count(T.MSG_REQUEST_V .. "|", true) >= 1)

------------------------------------------------------------
-- Last Online: who is online now
------------------------------------------------------------
-- The character played here always. Our other account's character while it
-- has lately said so ITSELF - asked only while the sheet is shown, answered
-- whether or not theirs is. Never because the library lists a binding or
-- names it as a message's sender: both lag a character switch.
reset()
do
    local me = UnitGUID("player")
    local DRUID = "Player-1-0000D0D"
    AltStableDB = {
        [me]       = { guid = me, name = "Me", lastUpdate = WoW.now - 900 },
        [BEE_GUID] = { guid = BEE_GUID, name = BEE, lastUpdate = WoW.now - 900 },
        [DRUID]    = { guid = DRUID, name = "Druid", lastUpdate = WoW.now - 900 },
    }
    local function here(kind, who) fromBee(L.MSG_HERE .. "|" .. kind .. "|" .. who) end
    local ASK, ANSWER = L.MSG_HERE .. "|?|" .. me, L.MSG_HERE .. "|!|" .. me

    eq("the character played here is last online now, however old its stamp",
       AltStable.LastOnline(AltStableDB[me]), WoW.now)
    check("  and is online", AltStable.IsCharacterOnline(me))

    listBee()
    AltStable.RescanOwnAccounts()
    check("listed by the library but silent: not online", not AltStable.IsCharacterOnline(BEE_GUID))
    eq("  and reads its own stamp", AltStable.LastOnline(AltStableDB[BEE_GUID]), WoW.now - 900)
    fromBee(L.MSG_CAP)
    check("  a handshake from it is not 'here' either", not AltStable.IsCharacterOnline(BEE_GUID))

    local realRefresh, redraws = AltStable.RefreshSheet, 0
    AltStable.RefreshSheet = function() redraws = redraws + 1 end
    local realEvery = L.REDRAW_EVERY
    L.REDRAW_EVERY = math.huge  -- the minute's redraw has its own check, below
    local t0 = WoW.now
    here("!", BEE_GUID)
    check("it says it is here: online", AltStable.IsCharacterOnline(BEE_GUID))
    eq("  last online now", AltStable.LastOnline(AltStableDB[BEE_GUID]), t0)
    eq("  and the sheet is redrawn for it", redraws, 1)

    -- Asked only while the sheet is shown.
    local sheet = CreateFrame("Frame")
    rawset(_G, "AltStableSheet", sheet)
    sheet:Hide()
    fake.sent = {}
    AltStable.AskWhoIsOnline()
    L.OnlineTick()
    eq("the sheet closed: nobody is asked", count(ASK), 0)
    sheet:Show()
    AltStable.AskWhoIsOnline()
    eq("the sheet opening asks our other account, naming us", count(ASK), 1)
    eq("  to its GUID", fake.sent[#fake.sent].guid, BEE_GUID)
    AltStable.AskWhoIsOnline()
    eq("  not again at once", count(ASK), 1)
    WoW.now = t0 + 10; L.OnlineTick()
    eq("  nor on the tick before HERE_EVERY", count(ASK), 1)
    -- Through Core's own 10 s ticker, the one the handshake runs on.
    local ticks = 0
    WoW.now = t0 + 20
    for _, e in ipairs(WoW.tickers) do
        if e.delay == 10 then e.fn(); ticks = ticks + 1 end
    end
    check("  Core runs a 10 s ticker", ticks >= 1, tostring(ticks))
    eq("  then every HERE_EVERY while it shows", count(ASK), 2)

    -- Its answer keeps it online; silence ends it.
    WoW.now = t0 + 30
    here("!", BEE_GUID)
    eq("an answer is not answered", count(ANSWER), 0)
    eq("  and redraws nothing while nothing changed", redraws, 1)
    WoW.now = t0 + 30 + L.HERE_TIMEOUT
    L.OnlineTick()
    check("still online HERE_TIMEOUT after the last answer", AltStable.IsCharacterOnline(BEE_GUID))
    WoW.now = t0 + 31 + L.HERE_TIMEOUT
    L.OnlineTick()
    check("  not a second later", not AltStable.IsCharacterOnline(BEE_GUID))
    eq("  last online when last heard, not its older stamp",
       AltStable.LastOnline(AltStableDB[BEE_GUID]), t0 + 30)
    eq("  and the tick redraws it", redraws, 2)

    -- The owner's switch: Bee logs off to a druid on the same account, and the
    -- library goes on naming Bee as the sender. The druid's answers are the
    -- druid's; Bee's last word stands.
    local t1 = WoW.now
    here("!", BEE_GUID)
    WoW.now = t1 + 20; here("!", DRUID)
    WoW.now = t1 + 40; here("!", DRUID)
    WoW.now = t1 + 60; here("!", DRUID)
    L.OnlineTick()
    check("after a switch, the character the answers name is online", AltStable.IsCharacterOnline(DRUID))
    check("  not the one the library still names", not AltStable.IsCharacterOnline(BEE_GUID))
    eq("  which was last online when it last spoke for itself",
       AltStable.LastOnline(AltStableDB[BEE_GUID]), t1)
    WoW.now = t1 + 70
    fromBee(L.MSG_HERE .. "|!|")
    fromBee(L.MSG_HERE .. "|!|not-a-guid")
    fromBee(L.MSG_HERE .. "|1")
    check("a message naming no character counts for nobody", not AltStable.IsCharacterOnline(BEE_GUID)
          and AltStable.LastOnline(AltStableDB[BEE_GUID]) == t1
          and not AltStable.IsCharacterOnline("not-a-guid"))

    -- Its question is answered, sheet open or not, at most every 5 s.
    sheet:Hide()
    fake.sent = {}
    here("?", BEE_GUID)
    eq("asked by it: answered with the sheet closed, naming us", count(ANSWER), 1)
    check("  and it is online (its sheet is open)", AltStable.IsCharacterOnline(BEE_GUID))
    here("?", BEE_GUID)
    eq("  not answered twice within 5 s", count(ANSWER), 1)
    WoW.now = WoW.now + 5
    here("?", BEE_GUID)
    eq("  answered again after", count(ANSWER), 2)
    WoW.now = WoW.now + 5
    fromBee(L.MSG_HERE .. "|?|")
    eq("  a question naming nobody is not answered", count(ANSWER), 2)

    -- A bye ends it at once; its next word starts again.
    local before = redraws
    WoW.now = WoW.now + 3
    local byeAt = WoW.now
    fromBee(L.MSG_BYE .. "|" .. DRUID)
    check("a bye ends only the character it names", AltStable.IsCharacterOnline(BEE_GUID))
    fromBee(L.MSG_BYE)
    check("  a bye naming nobody ends nothing", AltStable.IsCharacterOnline(BEE_GUID))
    fromBee(L.MSG_BYE .. "|" .. BEE_GUID)
    check("a bye: offline at once", not AltStable.IsCharacterOnline(BEE_GUID))
    eq("  last online when it said bye", AltStable.LastOnline(AltStableDB[BEE_GUID]), byeAt)
    check("  redrawn", redraws > before)
    WoW.now = WoW.now + 30
    here("!", BEE_GUID)
    check("  back online with its next answer", AltStable.IsCharacterOnline(BEE_GUID))
    AltStableDB[BEE_GUID].lastUpdate = WoW.now + 5      -- a later stamp, arrived by sync
    WoW.now = WoW.now + 3600
    eq("a later stamp from its own account wins over when last heard",
       AltStable.LastOnline(AltStableDB[BEE_GUID]), AltStableDB[BEE_GUID].lastUpdate)

    here("!", BEE_GUID)
    AltStableConfig.bnetSync = false
    check("with Battle.net sync off, nobody else is online", not AltStable.IsCharacterOnline(BEE_GUID))
    AltStableConfig.bnetSync = nil

    -- A bye forgets the handshake: back from a /reload, it has forgotten us
    -- and may not find us by itself, so we ask it afresh.
    listBee()
    fromBee(L.MSG_CAP)
    check("before a bye, it is known on the library", L.Peer(BEE) ~= nil)
    L.pinged[BEE_GUID] = { at = WoW.now, n = L.PING_TRIES }   -- its handshake tries all spent
    fromBee(L.MSG_BYE .. "|" .. BEE_GUID)
    check("a bye forgets the handshake", L.Peer(BEE) == nil)
    fake.sent = {}
    L.Ping()
    eq("  and the next ping asks it again", count(L.MSG_CAP), 1)
    fromBee(L.MSG_CAP)

    -- Logging out: the stamp, and a bye naming us to our other account.
    fake.sent = {}
    AltStableDB[me].lastUpdate = WoW.now - 900
    check("PLAYER_LOGOUT is registered", T.frame:IsEventRegistered("PLAYER_LOGOUT"))
    T.frame:GetScript("OnEvent")(T.frame, "PLAYER_LOGOUT")
    eq("  and logging out stamps the character's Last Online", AltStableDB[me].lastUpdate, WoW.now)
    eq("  says bye, naming us, to our other account", count(L.MSG_BYE .. "|" .. me), 1)
    eq("  only the stamp: nothing else is read at logout", AltStableDB[me].money, nil)

    -- "Xm ago" counts on: a redraw once a minute while the sheet shows.
    L.REDRAW_EVERY = realEvery
    redraws = 0
    sheet:Hide()
    for _ = 1, 12 do WoW.now = WoW.now + 10; L.OnlineTick() end
    eq("the sheet closed: no minute redraws", redraws, 0)
    sheet:Show()
    L.OnlineTick()
    local first = redraws
    for _ = 1, 5 do WoW.now = WoW.now + 10; L.OnlineTick() end
    eq("the sheet open: not again within the minute", redraws, first)
    WoW.now = WoW.now + 10; L.OnlineTick()
    eq("  then once a minute", redraws, first + 1)

    rawset(_G, "AltStableSheet", nil)
    AltStable.RefreshSheet = realRefresh
    fake.peers = {}
end

------------------------------------------------------------
-- Live sync (#603): two own accounts online at once stay in step
------------------------------------------------------------
do
    local LV = AltStable._live
    local ME = WoW.player.guid
    local CHG = L.MSG_CHG .. "|" .. ME
    local function chgs() return count(L.MSG_CHG .. "|", true) end
    local function reqs() return count(REQS, true) end
    local function fromBeeSid(payload, sid)
        L.OnMessage(payload, { name = BEE, guid = BEE_GUID, realm = "R", faction = "Horde", proven = "bnet" }, sid)
    end
    local beeChar = function(money)
        return payloadOf({ [BEE_GUID] = { guid = BEE_GUID, name = BEE, class = "MAGE", level = 20,
                                          lastUpdate = WoW.now, money = money } })
    end
    local function tick(dt) WoW.now = WoW.now + (dt or 10); L.LiveTick() end
    local function live()
        reset()
        listBee()
        fromBee(L.MSG_CAP)                -- on the library, and its login pull asked
        AltStableConfig.liveSync = true
        AltStableDB[ME] = { guid = ME, name = "Me", class = "PRIEST", level = 10, lastUpdate = 1, money = 100 }
        fake.sent = {}
        fake.early = "sent"               -- each send reported on the wire at once
    end

    ---------------- the change counter ----------------
    live()
    local s0 = LV.seq
    AltStable.TouchCharacter(ME)
    eq("a local stamp counts as a change", LV.seq, s0 + 1)
    AltStable.MarkChanged(ME)
    eq("  plain MarkChanged (the merge's) doesn't", LV.seq, s0 + 1)
    AltStable.MarkLocalChange(ME)
    eq("  MarkLocalChange (a wishlist star here) does", LV.seq, s0 + 2)
    fromBeeSid(deflated(beeChar(500)), 50)
    eq("  a merged database doesn't", LV.seq, s0 + 2)
    check("    (it was merged)", AltStableDB[BEE_GUID] and AltStableDB[BEE_GUID].money == 500)

    -- Every local stamp goes through TouchCharacter: none written directly in
    -- the shipped Lua, so none can slip past the count.
    do
        local files = {}
        local function fromToc(toc, dir)
            local f = io.open(toc, "r")
            if not f then return end
            for line in f:lines() do
                local lua = line:match("^%s*([^#;][^%s]-%.lua)%s*$")
                if lua then files[#files + 1] = dir .. lua:gsub("\\", "/") end
            end
            f:close()
        end
        fromToc("AltStable.toc", "")
        for _, p in ipairs({ "Instances", "Legacy", "Loremaster", "Professions", "Roster", "Warband" }) do
            fromToc("Plugins/" .. p .. "/AltStable" .. p .. ".toc", "Plugins/" .. p .. "/")
        end
        check("(the shipped Lua files are found)", #files > 20, #files)
        local direct = {}
        for _, path in ipairs(files) do
            local f = io.open(path, "r")
            if f then
                local n = 0
                for line in f:lines() do
                    n = n + 1
                    local code = line:gsub("%-%-.*$", "")
                    if code:find("lastUpdate%s*=%s*time%(%)") and not (path == "Core.lua" and code:find("AltStableDB%[guid%]%.lastUpdate")) then
                        direct[#direct + 1] = path .. ":" .. n
                    end
                end
                f:close()
            end
        end
        eq("no `lastUpdate = time()` outside TouchCharacter", table.concat(direct, ", "), "")
    end

    ---------------- gold is stamped ----------------
    live()
    GetMoney = function() return 100 end
    AltStableDB[ME].lastUpdate = 1
    T.frame:GetScript("OnEvent")(T.frame, "PLAYER_MONEY")
    eq("the same gold again stamps nothing", AltStableDB[ME].lastUpdate, 1)
    GetMoney = function() return 90 end
    T.frame:GetScript("OnEvent")(T.frame, "PLAYER_MONEY")
    eq("a gold change stamps the played record", AltStableDB[ME].lastUpdate, WoW.now)
    AltStableDB[ME].lastUpdate = 1
    GetMoney = function() return WoW.secret(5) end
    T.frame:GetScript("OnEvent")(T.frame, "PLAYER_MONEY")
    eq("  a secret reading stamps nothing", AltStableDB[ME].lastUpdate, 1)
    -- So a delta whose watermark has passed the last scan carries the gold.
    GetMoney = function() return 70 end
    T.frame:GetScript("OnEvent")(T.frame, "PLAYER_MONEY")
    local delta = T.SerializeFullDB(false, WoW.now - 60)
    check("  and a delta past the last scan carries it", delta:find(ME, 1, true) ~= nil)
    GetMoney = function() return 0 end

    ---------------- the sender ----------------
    live()
    AltStableConfig.liveSync = nil
    AltStable.TouchCharacter(ME)
    tick(40)
    eq("off unless chosen: no notice", chgs(), 0)
    AltStableConfig.liveSync = true
    AltStableConfig.bnetSync = false
    tick(40)
    eq("  nor with Battle.net sync off", chgs(), 0)
    AltStableConfig.bnetSync = nil

    live()
    AltStable.TouchCharacter(ME)
    tick(10)
    eq("a change: no notice while it isn't quiet", chgs(), 0)
    tick(21)
    eq("  one once quiet for 30 s", chgs(), 1)
    eq("    to the own account, naming the played character", fake.sent[#fake.sent].msg, CHG)
    eq("    to its GUID", fake.sent[#fake.sent].guid, BEE_GUID)
    tick(40)
    eq("  not again with nothing new", chgs(), 1)
    -- Continuous changes: one by the 2-minute cap.
    live()
    for _ = 1, 13 do AltStable.TouchCharacter(ME); tick(10) end
    eq("changes every 10 s: one notice by 2 minutes", chgs(), 1)
    -- Never two within 30 s.
    live()
    AltStable.TouchCharacter(ME); tick(31)
    eq("(the first notice)", chgs(), 1)
    AltStable.TouchCharacter(ME)
    LV.movedAt = WoW.now - 40           -- already quiet, as far as the count goes
    tick(10)
    eq("never two notices within 30 s", chgs(), 1)
    tick(21)
    eq("  then the next", chgs(), 2)
    -- Combat holds it.
    live()
    local realCombat = InCombatLockdown
    InCombatLockdown = function() return true end
    AltStable.TouchCharacter(ME); tick(40)
    eq("in combat: no notice", chgs(), 0)
    InCombatLockdown = realCombat
    tick(10)
    eq("  after it", chgs(), 1)
    -- No peers: nothing.
    live()
    fake.peers = {}
    AltStable.TouchCharacter(ME); tick(40)
    eq("no own account listed: no notice", chgs(), 0)
    -- A refusal isn't credited: tried again after the gap.
    live()
    fake.ret = 0
    AltStable.TouchCharacter(ME); tick(31)
    eq("a refused notice", chgs(), 1)
    fake.ret = 1
    tick(10)
    eq("  isn't tried again within 30 s", chgs(), 1)
    tick(21)
    eq("  then is", chgs(), 2)
    tick(40)
    eq("  and once taken, done", chgs(), 2)
    -- Taken, then reported failed: not credited either.
    live()
    fake.early = "failed"
    AltStable.TouchCharacter(ME); tick(31)
    eq("a notice reported failed", chgs(), 1)
    fake.early = "sent"
    tick(31)
    eq("  is sent again", chgs(), 2)
    tick(40)
    eq("  and once on the wire, done", chgs(), 2)
    -- A report that never comes: held, never doubled; a late one credits.
    live()
    fake.ret = 1
    local realSend = fake.SendTo
    local held
    fake.SendTo = function(guid, msg, onResult)
        fake.sent[#fake.sent + 1] = { guid = guid, msg = msg, onResult = onResult }
        if msg:sub(1, #L.MSG_CHG) == L.MSG_CHG then held = onResult end
        return 1
    end
    AltStable.TouchCharacter(ME); tick(31); tick(31)
    eq("an unreported notice isn't sent again while held", chgs(), 1)
    held({ guid = BEE_GUID }, "sent")
    tick(31)
    eq("  a late report credits it: nothing more to say", chgs(), 1)
    -- A change while a notice waits for its report: still owed after it.
    AltStable.TouchCharacter(ME); tick(31)
    eq("(a second notice, waiting for its report)", chgs(), 2)
    AltStable.TouchCharacter(ME)
    held({ guid = BEE_GUID }, "sent")
    tick(31)
    eq("a change made while a notice was out is announced too", chgs(), 3)
    held({ guid = BEE_GUID }, "sent")
    -- Dropped after LIVE_SEND_HOLD; its late report then changes nothing.
    AltStable.TouchCharacter(ME); tick(31)
    local first = held
    tick(61); tick(31)
    eq("a notice never reported is dropped and sent again", chgs(), 5)
    local seqAt = LV.send[T.AuthKey and T.AuthKey(BEE) or BEE:lower()]
    first({ guid = BEE_GUID }, "failed")
    check("  the dropped one's late report changes nothing", seqAt and seqAt.sending ~= nil)
    fake.SendTo = realSend
    -- Partial fan-out: only the one that failed is tried again.
    live()
    local CEE, CEE_GUID = "Cee Surname", "Player-1-0000CEE"
    fake.peers = { { name = BEE, guid = BEE_GUID, realm = "R", faction = "Horde" },
                   { name = CEE, guid = CEE_GUID, realm = "R", faction = "Horde" } }
    L.OnMessage(L.MSG_CAP, { name = CEE, guid = CEE_GUID, realm = "R", faction = "Horde", proven = "bnet" })
    fake.sent = {}
    fake.SendTo = function(guid, msg, onResult)
        fake.sent[#fake.sent + 1] = { guid = guid, msg = msg, onResult = onResult }
        return guid == BEE_GUID and 1 or 0
    end
    AltStable.TouchCharacter(ME); tick(31)
    local function to(g) local n = 0; for _, x in ipairs(fake.sent) do if x.guid == g and x.msg == CHG then n = n + 1 end end; return n end
    fake.sent[1].onResult({ guid = BEE_GUID }, "sent")
    tick(31)
    eq("partial fan-out: the one taken isn't sent again", to(BEE_GUID), 1)
    eq("  the refused one is", to(CEE_GUID), 2)
    fake.SendTo = realSend

    ---------------- the receiver ----------------
    live()
    fromBeeSid(CHG:gsub(ME, BEE_GUID), 100)
    tick(1)
    eq("a CHG from our own account: one pull", reqs(), 1)
    tick(10); tick(10)
    eq("  not doubled while it is out", reqs(), 1)
    fromBeeSid(deflated(beeChar(700)), 105)
    eq("  its answer merged", AltStableDB[BEE_GUID].money, 700)
    tick(100)
    eq("  and with a newer database applied, nothing owed", reqs(), 1)
    -- Off: ignored.
    live()
    AltStableConfig.liveSync = nil
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    AltStableConfig.liveSync = true
    tick(1)
    eq("a CHG while live sync is off is ignored", reqs(), 0)
    -- Refused for good, or no longer listed: nothing.
    live()
    local bk = T.AuthKey and T.AuthKey(BEE) or BEE:lower()
    AltStableConfig.syncAuth = { [bk] = "never" }
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    eq("from an account refused for good: nothing owed", LV.recv[bk] and LV.recv[bk].owed, nil)
    tick(1)
    eq("  nor pulled", reqs(), 0)
    live()
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    AltStableConfig.syncAuth = { [bk] = "never" }
    tick(1)
    eq("refused for good after its CHG: the debt is dropped", LV.recv[bk], nil)
    live()
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    fake.peers = { { name = BEE, guid = "Player-1-0000NEW", realm = "R", faction = "Horde" } }
    L.peers[T.AuthKey and T.AuthKey(BEE) or BEE:lower()].guid = "Player-1-0000NEW"
    tick(1)
    eq("a debt from before a rebind is dropped", reqs(), 0)
    -- Overtaken: the database came first.
    live()
    fromBeeSid(deflated(beeChar(700)), 105)
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 103)
    tick(1)
    eq("a CHG older than a database already applied: nothing owed", reqs(), 0)
    -- A database built before the CHG doesn't clear it.
    live()
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    tick(1)
    fromBeeSid(deflated(beeChar(600)), 99)
    tick(100); tick(31)
    eq("a database built before the CHG doesn't clear it: pulled again", reqs(), 2)
    -- Reverse delivery: the newer database lands first, then an older one puts
    -- an older balance back. One more pull, and its answer is the final one.
    live()
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 103)
    tick(1)
    fromBeeSid(deflated(beeChar(900)), 105)
    fromBeeSid(deflated(beeChar(800)), 100)
    eq("(an older database put the older balance back)", AltStableDB[BEE_GUID].money, 800)
    tick(1)
    eq("reverse delivery: one more pull", reqs(), 2)
    tick(10)
    eq("  just one", reqs(), 2)
    fromBeeSid(deflated(beeChar(900)), 106)
    eq("  whose answer is the final balance", AltStableDB[BEE_GUID].money, 900)
    tick(100)
    eq("  and then nothing owed", reqs(), 2)
    -- Two corrections in a row: one debt.
    live()
    fromBeeSid(deflated(beeChar(900)), 105)
    fromBeeSid(deflated(beeChar(800)), 100)
    fromBeeSid(deflated(beeChar(700)), 99)
    tick(1); tick(10)
    eq("two corrections in a row: one pull", reqs(), 1)
    fromBeeSid(deflated(beeChar(900)), 106)
    tick(100)
    eq("  cleared by the first newer database", reqs(), 1)
    -- A whispered database records nothing for the library's account.
    live()
    L.Apply(BEE, beeChar(500))
    local rk = T.AuthKey and T.AuthKey(BEE) or BEE:lower()
    eq("a whispered database leaves the live state alone", LV.recv[rk], nil)
    -- Refused at once: retried with a growing wait, then left for the next CHG.
    live()
    fake.ret = 0
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    tick(1)
    eq("a refused pull", reqs(), 1)
    tick(20)
    eq("  isn't retried before 30 s", reqs(), 1)
    tick(11)
    eq("  then is", reqs(), 2)
    tick(31)
    eq("  then waits longer: not after 30 s", reqs(), 2)
    tick(30)
    eq("  but after 60 s", reqs(), 3)
    tick(120); tick(240)
    eq("  then 120, 240", reqs(), 5)
    tick(600); tick(600)
    eq("  and after 5, no more", reqs(), 5)
    local logged = false
    for _, e in ipairs(AltStable.SyncLogLines()) do if e.msg:find("after 5 tries", 1, true) then logged = true end end
    check("  which the sync log says", logged)
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 200)
    fake.ret = 1
    tick(1)
    eq("  a new CHG starts them again", reqs(), 6)
    -- A pull with no answer times out; a late report from it changes nothing.
    live()
    local sends = {}
    fake.SendTo = function(guid, msg, onResult)
        fake.sent[#fake.sent + 1] = { guid = guid, msg = msg, onResult = onResult }
        if msg:sub(1, #REQS) == REQS then sends[#sends + 1] = onResult end
        return 1
    end
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    tick(1)
    eq("a pull goes", reqs(), 1)
    tick(91)
    tick(31)
    eq("  unanswered for 90 s: tried again after the wait", reqs(), 2)
    local r = LV.recv[rk]
    local second = r and r.req
    sends[1]({ guid = BEE_GUID }, "failed")
    check("  the first one's late failure leaves the second alone", r and r.req == second and second ~= nil)
    fake.SendTo = realSend
    -- In combat it waits.
    live()
    InCombatLockdown = function() return true end
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    tick(1)
    eq("in combat: no pull", reqs(), 0)
    InCombatLockdown = realCombat
    tick(1)
    eq("  after it", reqs(), 1)

    ---------------- an automatic failure isn't the typed sync's ----------------
    live()
    local targets = {}
    local realSG = L.SendGuid
    L.SendGuid = function(guid, msg, onDone, target)
        targets[#targets + 1] = { msg = msg, target = target }
        return realSG(guid, msg, onDone, target)
    end
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    tick(1)
    local live1 = targets[#targets]
    check("a live pull names no target to blame its failure on", live1 and live1.msg:sub(1, #REQS) == REQS and live1.target == nil)
    T.RequestCharacters("BNET", BEE, true)
    check("  an ordinary request still does", targets[#targets].target == BEE)
    fromBee(REQ)
    flush()
    local reply
    for _, x in ipairs(targets) do if x.msg:sub(1, #L.MSG_DB) == L.MSG_DB then reply = x end end
    check("a reply to a request names no target either", reply and reply.target == nil)
    L.SendGuid = realSG
    -- Nor a recovery request's: a live pull's reply that can't be decompressed
    -- is asked for again, and that request failing leaves alone the push of an
    -- /alts sync typed meanwhile (Codex, review of #605).
    live()
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    tick(1)
    fromBeeSid(L.MSG_DB .. "|not deflate at all", 101)
    SlashCmdList["ALTSTABLE"]("sync " .. BEE)
    local pushes = count(L.MSG_DB .. "|", true)
    fake.early = "failed"                -- the recovery request is reported failed
    flush()
    eq("a failed recovery request leaves the typed sync's push", count(L.MSG_DB .. "|", true), pushes + 1)
    fake.early = "sent"

    ---------------- a typed sync is told it finished ----------------
    live()
    clearSaid()
    SlashCmdList["ALTSTABLE"]("sync " .. BEE)
    fromBeeSid(deflated(beeChar(500)), 60)
    check("/alts sync <name>: its completion shows in chat", inChat("Sync with " .. BEE .. " complete"))
    eq("  and is logged once", #AltStable.SyncLogLines() > 0
       and AltStable.SyncLogLines()[#AltStable.SyncLogLines()].msg:find("Sync with " .. BEE .. " complete", 1, true) ~= nil, true)
    live()
    clearSaid()
    WoW.now = WoW.now + 301              -- past the login pull's throttle
    SlashCmdList["ALTSTABLE"]("sync")
    fromBeeSid(deflated(beeChar(500)), 60)
    check("/alts sync: so does each reply's", inChat("Sync with " .. BEE .. " complete"))
    live()
    clearSaid()
    fromBeeSid(L.MSG_CHG .. "|" .. BEE_GUID, 100)
    tick(1)
    fromBeeSid(deflated(beeChar(600)), 101)
    check("a live pull's completion is only logged", not inChat("complete")
          and said("Sync with " .. BEE .. " complete") == 1)

    ---------------- the safety net ----------------
    live()
    WoW.now = WoW.now + 301              -- past the login pull's throttle
    eq("opening the sheet asks a stale own account", AltStable.LivePullIfStale(), 1)
    eq("  and not again at once (the request throttle)", AltStable.LivePullIfStale(), 0)
    live()
    WoW.now = WoW.now + 301
    fromBeeSid(deflated(beeChar(500)), 50)
    eq("  an account heard from recently isn't asked", AltStable.LivePullIfStale(), 0)
    WoW.now = WoW.now + 301
    eq("  once it is 5 minutes stale, it is", AltStable.LivePullIfStale(), 1)
    AltStableConfig.liveSync = nil
    WoW.now = WoW.now + 400
    eq("  nor with live sync off", AltStable.LivePullIfStale(), 0)

    ---------------- the chat ----------------
    live()
    local log = AltStable.SyncLogLines()
    for i = #log, 1, -1 do log[i] = nil end
    WoW.chatOut = {}
    fromBee(REQ)
    flush()
    local inLog = false
    for _, e in ipairs(log) do if e.msg:find("requested sync", 1, true) then inLog = true end end
    check("a routine line goes to the sync log", inLog)
    local inChat = false
    for _, l in ipairs(WoW.chatOut) do if l:find("requested sync", 1, true) then inChat = true end end
    check("  not to chat unless asked for", not inChat)
    AltStableConfig.syncChat = true
    WoW.now = WoW.now + 400
    fromBee(REQ)
    flush()
    inChat = false
    for _, l in ipairs(WoW.chatOut) do if l:find("requested sync", 1, true) then inChat = true end end
    check("  and to chat with the option on", inChat)
    for i = 1, 60 do AltStable.SyncLog("line " .. i) end
    eq("the log keeps the last 50", #log, 50)
    eq("  dropping the oldest", log[50].msg, "line 60")
end

------------------------------------------------------------
-- The saved off switch holds from the start (Codex, #204)
------------------------------------------------------------
-- r5 reads store.enabled whenever nothing set it this session, and absent
-- means on: an upgrade with Battle.net sync off must not let the library
-- start before the first rescan turns it off.
L.inst = real
LAS.state.enabled = nil
real.enabled = nil
AltStableConfig = { bnetSync = false }
local st = L.Store()
eq("a store built with Battle.net sync off is switched off", st.enabled, false)
eq("  and the real library reads it so", real.IsEnabled(), false)
AltStableConfig.bnetSync = nil
L.Store()
eq("  and follows the setting back on", st.enabled, true)
eq("  as the library reads it", real.IsEnabled(), true)

WoW.finish("test_accountsync", passed, failed)
