------------------------------------------------------------
-- test_comm.lua — AltStable sync/communication protocol tests.
--
-- Ported from AltTracker, whose Core.lua this repo imported verbatim
-- (#19). The sync engine is how another ACCOUNT's characters reach the
-- sheet - it was the only path at all while SavedVariables did not load
-- (#23, fixed in 1.60.1.70009) - and this is the harness issue #20 asks
-- for before its fixes.
--
-- Exercises the wire format in Core.lua (protocol versions, checksum,
-- character + full-DB serialization, and the chunk -> reassemble
-- receive path) with no game client, via the tests/wow_stubs.lua mock
-- and the AltStable._test seam.
--
-- Run from the repo root with the Lua 5.1 interpreter:
--   & 'C:\Program Files (x86)\Lua\5.1\lua.exe' tests\test_comm.lua
------------------------------------------------------------

dofile("tests/wow_stubs.lua")

-- LibStub + LibDeflate (Core.lua compresses the sync payload with them).
dofile("Libs/LibStub/LibStub.lua")
dofile("Libs/LibDeflate/LibDeflate.lua")

-- SavedVariables the addon expects to already exist.
AltStable       = {}
AltStableDB     = {}
AltStableConfig = {}

-- Core.lua takes its Retail-API aliases off AltStable.API at file scope, so
-- Compat.lua runs first - and after the tables above, or resetting AltStable
-- would discard AltStable.API. Config.lua owns the config write seam
-- (SetConfigValue / OnConfigChanged) that the merge path calls.
dofile("Compat.lua")
dofile("Theme.lua")    -- the prompts' buttons (MakeButton)
dofile("Prompt.lua")   -- our prompts, before Core (TOC order)
assert(loadfile("Core.lua"))()
dofile("Config.lua")

local T       = AltStable._test

-- WoW.reset() clears the stubs; Core's own module-level sync state needs its
-- seam. Wrapped once here so every section's reset clears both.
local stubReset = WoW.reset
WoW.reset = function() stubReset(); T.ResetSyncState() end
local PREFIX  = T.PREFIX
local onEvent = T.frame:GetScript("OnEvent")


------------------------------------------------------------
-- Tiny assert harness (ParseBuddy style)
------------------------------------------------------------

local testsRun, failures = 0, 0
local function check(cond, msg)
    testsRun = testsRun + 1
    if not cond then
        failures = failures + 1
        print("  FAIL: " .. (msg or "assertion failed"))
    end
end
-- NOTE the argument order: eq(got, want, msg) here, where test_compat and
-- test_scanner use eq(name, got, want). Kept to avoid rewriting 140-odd ported
-- assertions; mind it when moving between files.
local function eq(a, b, msg)
    check(a == b, (msg or "values differ") ..
        " (expected " .. tostring(b) .. ", got " .. tostring(a) .. ")")
end

-- Run timers until none remain: a reply schedules its chunk sends from inside
-- a timer, so one flush is not enough.
local function flushAll() for _ = 1, 10 do if #WoW.timers == 0 then break end WoW.flushTimers() end end

-- Deliver a raw wire message to the receive handler as if from `sender`.
local function receive(message, sender)
    -- Forever reports the sender as "First Surname" - a space, no realm
    -- (docs/forever-api-notes.md). The TBC shape "Name-Realm" was the default
    -- here, so nothing exercised the name this client actually delivers.
    -- Approve the sender first.
    --
    -- Since #61 an unknown character asking for the database is refused and
    -- nothing is sent, which is the point of the feature - so every test in
    -- this file that is about sync MECHANICS would otherwise be testing the
    -- refusal instead. Done here rather than once at the top because several
    -- sections reassign AltStableConfig wholesale and would wipe it.
    --
    -- The gate itself is exercised in its own section, through
    -- receiveUnapproved, which deliberately skips this.
    local who = sender or "Peer Surname"
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.syncAuth = AltStableConfig.syncAuth or {}
    -- Lower-cased, like Core keys it. WoW whisper targets are case-insensitive
    -- and the rest of the addon folds case everywhere; the first version of the
    -- gate did not, which made /alts deny silently no-op on a capitalisation.
    -- Under the key Core itself uses (AltStable.PeerKey): lower-cased, our own
    -- realm dropped, any other realm kept. A realm-stripped key approved
    -- someone else's name and never the sender's (#61 follow-up).
    AltStableConfig.syncAuth[AltStable.PeerKey(who)] = "auto"
    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, message, "WHISPER", who)
end

local function chatHas(substr)
    for _, line in ipairs(WoW.chatOut) do
        if line:find(substr, 1, true) then return true end
    end
    return false
end

-- The sync's routine lines and an automatic sync's problems go to the sync
-- log, and to chat only when Options says so (#603). heard(): said either
-- way. The log is emptied with the rest of the world (WoW.reset).
local function logHas(substr)
    for _, e in ipairs(AltStable.SyncLogLines and AltStable.SyncLogLines() or {}) do
        if e.msg:find(substr, 1, true) then return true end
    end
    return false
end
local function heard(substr) return chatHas(substr) or logHas(substr) end
do
    local reset = WoW.reset
    WoW.reset = function(...)
        local log = AltStable and AltStable.SyncLogLines and AltStable.SyncLogLines()
        if log then for i = #log, 1, -1 do log[i] = nil end end
        return reset(...)
    end
end

local function dbCount()
    local n = 0
    for _ in pairs(AltStableDB) do n = n + 1 end
    return n
end

-- Split captured wire into its CHUNK messages and the DONE message.
local CHUNK_PREFIX = T.MSG_CHUNK_V .. "|"
local function splitWire(messages)
    local chunks, done = {}, nil
    for _, m in ipairs(messages) do
        if m:sub(1, #CHUNK_PREFIX) == CHUNK_PREFIX then chunks[#chunks + 1] = m
        else done = m end
    end
    return chunks, done
end

-- Pull the stream id out of a captured CHUNK message.
local function sidOf(chunkMessage)
    return chunkMessage:match("^" .. T.MSG_CHUNK_V .. "|(%d+)|")
end

-- A REQ is now "REQ<ver>|<watermark>" (bare "REQ<ver>" also accepted).
local function isReq(m)
    return m == T.MSG_REQUEST_V
        or m:sub(1, #T.MSG_REQUEST_V + 1) == T.MSG_REQUEST_V .. "|"
end

-- Populate AltStableDB with n fresh characters using a unique guid prefix.
local function seedDB(prefix, n)
    AltStableDB = {}
    for i = 1, n do
        local g = prefix .. i
        AltStableDB[g] = { guid = g, name = "Char" .. i, class = "WARRIOR",
                            level = 60 + i, ilvl = 100 + i, lastUpdate = 1000 }
    end
end

-- Deterministic high-entropy hex string (defeats DEFLATE so payloads still span
-- multiple chunks after the v7 compression).
local function pseudo(seed)
    local x = seed % 2147483648
    local out = {}
    for _ = 1, 20 do
        x = (x * 1103515245 + 12345) % 2147483648
        out[#out + 1] = ("0123456789abcdef"):sub((x % 16) + 1, (x % 16) + 1)
    end
    return table.concat(out)
end

-- Like seedDB but each character carries a large incompressible `salt`, so even
-- a handful of characters compress to several chunks (for the multi-chunk paths).
local function seedBig(prefix, n)
    AltStableDB = {}
    for i = 1, n do
        local g = prefix .. i
        local salt = {}
        for j = 1, 12 do salt[j] = pseudo(i * 101 + j) end
        AltStableDB[g] = { guid = g, name = "Char" .. i, class = "WARRIOR",
                            level = 60 + i, ilvl = 100 + i, lastUpdate = 1000,
                            salt = table.concat(salt) }
    end
end

------------------------------------------------------------
-- 1. Recognising another protocol version (#37)
------------------------------------------------------------
-- The version rides in the command's numeric suffix. The old code LISTED the
-- versions it knew - and stopped at 6, so a v7 peer's DONE7 matched nothing and
-- was dropped in silence while its chunks sat in a buffer (CHUNK5 is shared by
-- v7 and v8). The user saw a stall, never "outdated addon version".

eq(T.CommandVersion("REQ8", "REQ"), 8, "the suffix is the version")
eq(T.CommandVersion("REQ", "REQ"), 1, "no suffix is v1, the first release")
eq(T.CommandVersion("DONE12", "DONE"), 12, "two digits")
eq(T.CommandVersion("REQUEST", "REQ"), nil, "a longer word is not a versioned command")
eq(T.CommandVersion("CHUNK5X", "CHUNK"), nil, "trailing junk is not a version")
eq(T.CommandVersion(nil, "REQ"), nil, "nothing is not a version")
eq(T.CommandVersion("DONE8", "REQ"), nil, "a different command is not ours")

-- A request from any version but ours is refused, and the message says which
-- side has to update.
local current = tonumber(T.PROTOCOL_VERSION)
WoW.reset()
receive("REQ" .. (current - 1) .. "|0", "Old-Realm")
check(chatHas("outdated addon version"), "the previous version's request is reported as outdated")
WoW.chatOut = {}
receive("REQ7|0", "Old-Realm")
check(chatHas("outdated"), "  v7 too, which the old list never reached")
WoW.chatOut = {}
receive("REQ" .. (current + 1) .. "|0", "New-Realm")
check(chatHas("newer addon version"), "a newer version's request says to update HERE")
WoW.chatOut = {}
receive("REQ|0", "Ancient-Realm")
check(chatHas("outdated"), "the unversioned first release is outdated")

-- A DONE from another version drops what it was assembling AND says so. The
-- old code looked up incomingBuffers[shortName], but buffers are keyed
-- "<peer>#<sid>", so it never matched: the data sat until the 120s sweep.
WoW.reset()
AltStableDB = {}
receive(T.MSG_CHUNK_V .. "|1|1/2|body", "Old-Realm")
WoW.chatOut = {}
receive("DONE7|1|abc", "Old-Realm")
check(chatHas("Discarded data"), "a DONE from another version discards the buffered chunks")
check(chatHas("outdated"), "  and names the reason")
WoW.chatOut = {}
receive("DONE7|1|abc", "Old-Realm")
check(chatHas("Ignoring sync") and not chatHas("Discarded"),
      "  with nothing buffered, it is reported without claiming a discard")

-- Discarding the data ends the watch on that stream. Without this the user got
-- the right reason now and, 45 seconds later, "stalled - try /alts sync <name>"
-- for something that cannot succeed: the contradictory advice this change
-- exists to remove, one function call away from the fix.
WoW.reset(); WoW.now = 1000
AltStableDB = {}
T.WatchSyncPeer("Old-Realm")
receive(T.MSG_CHUNK_V .. "|1|1/2|body", "Old-Realm")   -- NoteSyncActivity: sawData
receive("DONE7|1|abc", "Old-Realm")
WoW.chatOut = {}
WoW.now = 1100
WoW.flushTimers()
check(not chatHas("stalled") and not chatHas("No sync response"),
      "discarding another version's stream also ends the watch on it")

-- The line is said once per session, not once per broadcast: a peer whose chunk
-- framing also differs buffers nothing, so every stream it sends lands here.
WoW.reset()
receive("DONE7|1|abc", "Chatty-Realm")
local firstCount = 0
for _, m in ipairs(WoW.chatOut) do if m:find("Ignoring sync", 1, true) then firstCount = firstCount + 1 end end
receive("DONE7|1|abc", "Chatty-Realm")
receive("DONE7|1|abc", "Chatty-Realm")
local total = 0
for _, m in ipairs(WoW.chatOut) do if m:find("Ignoring sync", 1, true) then total = total + 1 end end
eq(firstCount, 1, "the first mismatched DONE with nothing buffered is reported")
eq(total, 1, "  and repeats are not")

-- A chunk in another FRAMING version cannot be reassembled at all.
WoW.reset()
WoW.chatOut = {}
receive("CHUNK4|1|1/1|body", "Old-Realm")
check(chatHas("outdated addon version"), "an older chunk format is reported as outdated")
WoW.chatOut = {}
receive("CHUNK9|1|1/1|body", "New-Realm")
check(chatHas("newer addon version"), "a newer one says to update here")

-- ...and the current one still works, which is what keeps the above honest.
WoW.reset()
AltStableDB = {}
local liveRec = { guid = "Player-Live-1", name = "Live", class = "MAGE", level = 60, lastUpdate = 1000 }
AltStableDB = { ["Player-Live-1"] = liveRec }
T.ChunkAndSendPayload(T.SerializeFullDB(false, 0), "WHISPER", "x")
WoW.flushTimers()
local wire = WoW.sentMessages()
AltStableDB = {}
WoW.chatOut = {}
for _, m in ipairs(wire) do receive(m, "Live-Realm") end
eq(AltStableDB["Player-Live-1"] and AltStableDB["Player-Live-1"].name, "Live",
   "the current version's stream still reassembles")
check(not chatHas("outdated") and not chatHas("newer"),
      "  and is not mistaken for another version")

------------------------------------------------------------
-- 2. Checksum
------------------------------------------------------------

eq(T.ComputeChecksum("hello"), T.ComputeChecksum("hello"), "checksum is deterministic")
check(T.ComputeChecksum("hello") ~= T.ComputeChecksum("hellp"), "checksum reacts to a 1-byte change")
eq(#T.ComputeChecksum("anything at all"), 8, "checksum is 8 hex chars")

------------------------------------------------------------
-- 3. Character serialize / deserialize round-trip
------------------------------------------------------------

local char = {
    guid = "Player-4-0001", name = "Bob", class = "WARRIOR",
    level = 70, ilvl = 123.6, account = 1, lastUpdate = 1000,
    gearlink_head = "|Hitem:12345|h[Helm]|h",  -- must be excluded (local-only)
    -- gearmod_ is the opposite of gearlink_: it MUST ride the wire. The value
    -- carries colons, which is the interesting case for the "^([^:]+):(.*)$"
    -- split in DeserializeChar.
    gearmod_head  = "2673:0:0:0:0",
    gearmod_chest = "2661:2:24028:35759:0",
    gearmod_wrist = "0:?:0:0:0",                 -- unresolved socket count
    -- The enchant in words (#94) rides the wire too; a colon in it is the same
    -- first-colon-split case, and a number-looking one must survive as text.
    gearench_chest = "Stamina +2",
    gearench_hands = "Crusader: holy",
    gearench_feet  = "",
    specIcon = 98765,                            -- must be excluded (client-specific)
    someTable = { nested = true },               -- must be excluded (table)
}
local s = T.SerializeChar(char)
check(not s:find("gearlink_head", 1, true), "gearlink_ fields excluded from serialization")
check(s:find("gearmod_head", 1, true) ~= nil, "gearmod_ fields ARE included in serialization")
check(not s:find("specIcon", 1, true),      "specIcon excluded from serialization")
check(not s:find("someTable", 1, true),     "table-valued fields excluded from serialization")

local d = T.DeserializeChar(s)
eq(d.guid,  "Player-4-0001", "guid round-trips")
eq(d.name,  "Bob",           "name round-trips")
eq(d.class, "WARRIOR",       "class round-trips")
eq(d.level, 70,              "integer field round-trips as a number")
eq(d.ilvl,  123.6,           "float field round-trips as a number")
eq(d.lastUpdate, 1000,       "lastUpdate round-trips")
eq(d.gearmod_head,  "2673:0:0:0:0",           "packed gearmod_ round-trips intact")
eq(d.gearmod_chest, "2661:2:24028:35759:0",   "colon-bearing gearmod_ survives the first-colon split")
eq(d.gearmod_wrist, "0:?:0:0:0",              "unresolved '?' socket count round-trips")
eq(type(d.gearmod_head), "string",            "gearmod_ stays a string (tonumber must not coerce it)")
eq(d.gearench_chest, "Stamina +2",            "the enchant's words round-trip (#94)")
eq(d.gearench_hands, "Crusader: holy",        "  a colon in them survives the first-colon split")
eq(d.gearench_feet,  "",                      "  and an empty slot's empty words round-trip as empty")
check(T.DeserializeChar("name:NoGuid\nlevel:10") == nil, "record without a guid is rejected")

-- Helm/cloak display toggles. They MUST ride the wire: the render pipeline reads one
-- aggregator account, so an alt's toggle only reaches it via sync. They are 1/0 numbers
-- rather than booleans precisely so the tonumber() coercion in DeserializeChar round-trips
-- them unchanged -- a boolean would arrive as the string "true".
local toggles = T.SerializeChar({
    guid = "Player-4-0002", name = "Hidden", class = "WARLOCK", level = 70, lastUpdate = 1,
    hidehelm = 1, hidecloak = 0,
})
check(toggles:find("hidehelm:1", 1, true) ~= nil,  "hidehelm rides the wire")
check(toggles:find("hidecloak:0", 1, true) ~= nil, "hidecloak rides the wire")

local dt = T.DeserializeChar(toggles)
eq(dt.hidehelm,  1, "hidehelm round-trips as a number")
eq(dt.hidecloak, 0, "hidecloak round-trips as a number")
eq(type(dt.hidehelm), "number", "hidehelm stays a number (a boolean would arrive as a string)")

-- Absent is the back-compat case: a peer on an older build sends no toggle at all, and the
-- reader must treat that as "shown", never as "hidden".
local noToggles = T.DeserializeChar(T.SerializeChar({
    guid = "Player-4-0003", name = "Old", class = "MAGE", level = 70, lastUpdate = 1,
}))
eq(noToggles.hidehelm,  nil, "absent hidehelm stays absent (reader defaults it to shown)")
eq(noToggles.hidecloak, nil, "absent hidecloak stays absent")

-- Mixed-version merge: a peer on a build that predates the toggles sends no hidehelm at all.
-- ClearSyncedStateFields must drop the previously-synced value rather than let it linger, so
-- the record falls back to "shown" instead of trusting a scan that peer can no longer confirm.
AltStableDB = {}
T.DeserializeFullDB(T.SerializeChar({
    guid = "Player-4-0004", name = "Mixed", class = "PRIEST", level = 70,
    lastUpdate = 1000, hidehelm = 1,
}) .. "\n" .. T.CHAR_SEP, "NewPeer")
eq(AltStableDB["Player-4-0004"].hidehelm, 1, "toggle arrives from a current peer")

T.DeserializeFullDB(T.SerializeChar({
    guid = "Player-4-0004", name = "Mixed", class = "PRIEST", level = 70,
    lastUpdate = 2000,          -- newer, and carries no toggle at all
}) .. "\n" .. T.CHAR_SEP, "OldPeer")
eq(AltStableDB["Player-4-0004"].hidehelm, nil,
   "a peer that predates the field clears the stale toggle instead of leaving it set")

-- The pet (#75): flat fields, because SerializeChar drops tables. Numbers come
-- back as numbers, and a peer whose record has no pet clears a stale one.
local petWire = T.SerializeChar({
    guid = "Player-4-0005", name = "Kalden Selwyn", class = "HUNTER", level = 16, lastUpdate = 1,
    pet_display = 143626, pet_npc = 251245, pet_name = "Tarthosuk",
})
check(petWire:find("pet_display:143626", 1, true) ~= nil, "the pet's display id rides the wire")
local dp = T.DeserializeChar(petWire)
eq(dp.pet_display, 143626, "pet_display round-trips as a number")
eq(dp.pet_npc, 251245, "pet_npc round-trips as a number")
eq(dp.pet_name, "Tarthosuk", "pet_name round-trips")

AltStableDB = {}
T.DeserializeFullDB(petWire .. "\n" .. T.CHAR_SEP, "NewPeer")
eq(AltStableDB["Player-4-0005"].pet_display, 143626, "a pet arrives from a current peer")
T.DeserializeFullDB(T.SerializeChar({
    guid = "Player-4-0005", name = "Kalden Selwyn", class = "HUNTER", level = 16,
    lastUpdate = 2000,          -- newer, and no pet
}) .. "\n" .. T.CHAR_SEP, "OldPeer")
eq(AltStableDB["Player-4-0005"].pet_display, nil, "a newer record with no pet clears the old one")
eq(AltStableDB["Player-4-0005"].pet_name, nil, "  and its name")

-- A pet coming out rescans, like a gear change; someone else's pet does not.
do
    local before = AltStable.ScanCharacter
    local scans = 0
    AltStable.ScanCharacter = function() scans = scans + 1 end
    WoW.timers = {}
    onEvent(T.frame, "UNIT_PET", "party1")
    WoW.flushTimers()
    eq(scans, 0, "another unit's pet does not rescan")
    onEvent(T.frame, "UNIT_PET", "player")
    WoW.flushTimers()
    eq(scans, 1, "our pet coming out rescans")
    AltStable.ScanCharacter = before
end

------------------------------------------------------------
-- 4. Full-DB serialize / deserialize round-trip
------------------------------------------------------------

seedDB("Player-DB-", 3)
local payload = T.SerializeFullDB(false)
local _, sepCount = payload:gsub(T.CHAR_SEP, "")
eq(sepCount, 3, "one ==END== separator per character")

AltStableDB = {}
T.DeserializeFullDB(payload, "Peer")
eq(dbCount(), 3, "all characters restored from full-DB payload")
eq(AltStableDB["Player-DB-2"] and AltStableDB["Player-DB-2"].name, "Char2", "a specific char restored")
eq(AltStableDB["Player-DB-1"].level, 61, "numeric field restored as a number")

------------------------------------------------------------
-- 5. Validation: class change for an existing guid is rejected
------------------------------------------------------------

WoW.reset()
AltStableDB = { ["Player-V-1"] = { guid = "Player-V-1", name = "Vee", class = "MAGE", level = 70, lastUpdate = 500 } }
local badPayload = T.SerializeChar(
    { guid = "Player-V-1", name = "Vee", class = "WARRIOR", level = 70, lastUpdate = 600 }
) .. "\n" .. T.CHAR_SEP
T.DeserializeFullDB(badPayload, "Peer")
eq(AltStableDB["Player-V-1"].class, "MAGE", "class change is rejected — original retained")
check(chatHas("Rejected"), "class-change rejection is reported to the user")

------------------------------------------------------------
-- 6. Last-write-wins timestamp merge
------------------------------------------------------------

AltStableDB = { ["Player-T-1"] = { guid = "Player-T-1", name = "Tee", class = "PRIEST", level = 70, ilvl = 200, lastUpdate = 1000 } }
-- Incoming is >60s OLDER than local: keep local.
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-T-1", name = "Tee", class = "PRIEST", level = 70, ilvl = 50, lastUpdate = 900 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-T-1"].ilvl, 200, "older incoming (>60s) does not overwrite newer local")
-- Incoming within 60s older: refused too (#421; it used to be taken).
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-T-1", name = "Tee", class = "PRIEST", level = 70, ilvl = 250, lastUpdate = 970 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-T-1"].ilvl, 200, "older incoming (even by 30s) does not overwrite newer local (#421)")
-- An equal stamp with other contents is taken: the same-stamp gear correction.
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-T-1", name = "Tee", class = "PRIEST", level = 70, ilvl = 250, lastUpdate = 1000 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-T-1"].ilvl, 250, "an equal stamp with other contents overwrites local")

-- #421: newer, then older, then a duplicate, on both receive paths. The newer
-- stays; an equal stamp with a changed gear slot is taken (a path that refused
-- equality would miss the same-stamp correction); a record we scan refuses it.
do
    local function rec(stamp, money, gear)
        return { guid = "Player-T-2", name = "Two", class = "MAGE", level = 60, lastUpdate = stamp,
                 money = money, gear_head = gear }
    end
    local paths = {
        bulk = function(c) T.DeserializeFullDB(T.SerializeChar(c) .. "\n" .. T.CHAR_SEP, "Peer") end,
        single = function(c) T.ReceiveCharacter(T.DeserializeChar(T.SerializeChar(c)), "Peer") end,
    }
    for _, name in ipairs({ "bulk", "single" }) do
        local deliver = paths[name]
        AltStableDB = {}
        deliver(rec(1000, 100, 50))
        deliver(rec(960, 60, 40))
        eq(AltStableDB["Player-T-2"].lastUpdate, 1000, name .. ": newer then older keeps the newer stamp")
        eq(AltStableDB["Player-T-2"].money, 100, name .. ":   and its money")
        deliver(rec(1000, 100, 50))
        eq(AltStableDB["Player-T-2"].money, 100, name .. ": a duplicate changes nothing")
        deliver(rec(1000, 100, 55))
        eq(AltStableDB["Player-T-2"].gear_head, 55, name .. ": an equal stamp with a changed gear slot is taken")
        AltStableDB["Player-T-2"].scannedHere = true
        deliver(rec(1000, 100, 60))
        eq(AltStableDB["Player-T-2"].gear_head, 55, name .. ": a record we scan refuses an equal stamp")
    end
    -- Two clocks (declared in ShouldMerge): A scanned it at 1000; B, whose
    -- clock runs 30 s behind, scans it later at 970. A third client holding
    -- A's copy refuses B's until B's next scan passes 1000.
    AltStableDB = {}
    paths.bulk(rec(1000, 100, 50))
    paths.bulk(rec(970, 120, 50))
    eq(AltStableDB["Player-T-2"].money, 100, "two clocks: a newer scan from a slower clock is refused (declared)")
    paths.bulk(rec(1010, 120, 50))
    eq(AltStableDB["Player-T-2"].money, 120, "  and taken once its stamp passes the one held")
end

------------------------------------------------------------
-- 7. End-to-end wire round-trip: chunk -> reassemble
------------------------------------------------------------

WoW.reset()
seedBig("Player-W-", 6)
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Wire")
WoW.flushTimers()                       -- fire the paced C_Timer.After sends
local wire = WoW.sentMessages()
local chunks, done = splitWire(wire)
check(#chunks >= 2, "a 6-character DB spans multiple chunks")
check(done ~= nil, "a DONE message is sent after the chunks")

AltStableDB = {}
WoW.chatOut = {}
for _, m in ipairs(wire) do receive(m, "Wire-Realm") end
check(not chatHas("mismatch"), "clean round-trip has no checksum mismatch")
check(not chatHas("missing"),  "clean round-trip reports no missing chunks")
eq(dbCount(), 6, "all 6 characters reassembled from the wire")
eq(AltStableDB["Player-W-3"] and AltStableDB["Player-W-3"].name, "Char3", "a specific char survived the wire round-trip")

------------------------------------------------------------
-- 8. Out-of-order chunk delivery still reassembles
------------------------------------------------------------

-- A FRESH stream: the one above is finished, and a late copy of a finished
-- stream is ignored (#58) - which is what a replay of the same wire would be.
seedBig("Player-W-", 6)
WoW.sent = {}
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Wire")
WoW.flushTimers()
chunks, done = splitWire(WoW.sentMessages())
AltStableDB = {}
WoW.chatOut = {}
for i = #chunks, 1, -1 do receive(chunks[i], "Wire-Realm") end  -- reversed
receive(done, "Wire-Realm")
check(not chatHas("mismatch"), "out-of-order delivery still checksums correctly")
eq(dbCount(), 6, "out-of-order chunks reassemble to the full DB")

------------------------------------------------------------
-- 9. Dropped chunk is detected and triggers an auto-resync
------------------------------------------------------------

WoW.reset()
seedBig("Player-D-", 6)
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Drop")
WoW.flushTimers()
local dChunks, dDone = splitWire(WoW.sentMessages())
check(#dChunks >= 2, "need multiple chunks to simulate a drop")

AltStableDB = {}
WoW.chatOut = {}
WoW.sent = {}
for i = 1, #dChunks - 1 do receive(dChunks[i], "Drop-Realm") end  -- drop the last chunk
receive(dDone, "Drop-Realm")
-- DONE defers behind the grace window; nothing is declared missing yet.
eq(dbCount(), 0, "incomplete stream is not applied")
WoW.flushTimers()  -- grace window elapses -> completion check finds it still missing
check(heard("missing") or heard("incomplete"), "a genuinely missing chunk is detected after the grace window")
eq(dbCount(), 0, "DB is not updated when a chunk stays missing")
WoW.flushTimers()  -- run the queued resync request
local reqSent = false
for _, m in ipairs(WoW.sentMessages()) do
    if isReq(m) then reqSent = true end
end
check(reqSent, "receiver auto-requests a resync after a genuine drop")

------------------------------------------------------------
-- 10. Checksum mismatch discards the data AND auto-requests a resync (H2)
------------------------------------------------------------

WoW.reset()
seedDB("Player-C-", 3)
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Corrupt")
WoW.flushTimers()
local cChunks = splitWire(WoW.sentMessages())
local cSid = sidOf(cChunks[1])

AltStableDB = {}
WoW.chatOut = {}
WoW.sent = {}
for _, m in ipairs(cChunks) do receive(m, "Corrupt-Realm") end
receive(T.MSG_DONE_V .. "|" .. cSid .. "|DEADBEEF", "Corrupt-Realm")  -- correct sid, wrong checksum
check(heard("mismatch"), "checksum mismatch is detected")
eq(dbCount(), 0, "data is discarded on checksum mismatch")
WoW.flushTimers()   -- run the queued resync request
local cReq = false
for _, m in ipairs(WoW.sentMessages()) do
    if isReq(m) then cReq = true end
end
check(cReq, "checksum mismatch now auto-requests a resync (H2 fix)")

------------------------------------------------------------
-- 11. Packets from ourselves are ignored
------------------------------------------------------------

-- A real, appliable payload, sent under the player's own Forever-shaped name.
-- The ported version sent a Base64 body with a zero checksum from a leftover
-- AltTracker name: it could never apply by any route, so it passed with the
-- self-check deleted. The control below proves the same wire DOES apply from
-- anyone else, which is what makes the first assertion mean something.
WoW.reset()
seedDB("Player-Self-", 2)
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "x")
WoW.flushTimers()
local selfWire = WoW.sentMessages()
AltStableDB = {}
-- WoW.player.name, not UnitName("player"): since 1.60.1.70009 that call
-- returns TWO values, so as the last argument it expanded to (first, surname)
-- and handed receive() half a name. The wire carries the whole thing - the
-- live client logs "Receiving data from Kalden Selwyn", and peer IS sender.
for _, m in ipairs(selfWire) do receive(m, WoW.player.name) end
eq(dbCount(), 0, "our own packets (sender == player, Forever-shaped) are ignored")

-- The half name is what a client reading only UnitName's first return would
-- put in PLAYER_NAME. It must NOT be treated as us: the sender on the wire has
-- the surname, so a short PLAYER_NAME stops matching and we process our own
-- broadcast back into the database.
AltStableDB = {}
for _, m in ipairs(selfWire) do receive(m, WoW.player.name:match("^(%S+)")) end
check(dbCount() > 0, "a HALF name is a different sender, not us")

-- The login refresh. UnitName("player") can return nil at file load, so Core
-- re-reads our own name at PLAYER_LOGIN; if that path drops the surname, the
-- self-echo check is defeated for the whole session and nothing above notices,
-- because those assertions use the name captured at load.
WoW.reset()
WoW.player.name = "Renamed Person"
onEvent(T.frame, "PLAYER_LOGIN")
WoW.sent = {}
seedDB("Player-Self2-", 2)
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "x")
flushAll()
local renamedWire = WoW.sentMessages()
AltStableDB = {}
for _, m in ipairs(renamedWire) do receive(m, "Renamed Person") end
eq(dbCount(), 0, "the name re-read at login carries the surname too")
-- WoW.reset() puts the stub's character back, but nothing outside Core can
-- reach the PLAYER_NAME it captured at login - so fire the login again. Skip
-- it and every later self-echo assertion is judged against "Renamed Person";
-- prove the restore here, once, rather than trusting it.
WoW.reset()
onEvent(T.frame, "PLAYER_LOGIN")
WoW.sent = {}
seedDB("Player-Self3-", 2)
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "x")
flushAll()
local restoredWire = WoW.sentMessages()
AltStableDB = {}
for _, m in ipairs(restoredWire) do receive(m, WoW.player.name) end
eq(dbCount(), 0, "PLAYER_NAME is back to this character after the rename test")
WoW.reset()
WoW.sent = {}

------------------------------------------------------------
-- The reply stagger uses the WHOLE name
------------------------------------------------------------
-- Two clients answering one broadcast must not pick the same moment. Forever
-- surnames make "two characters, one first name" ordinary, so a seed built
-- from the first name alone reintroduces exactly the collision this avoids.

eq(T.ReplyDelay("Kalden Selwyn", 0) == T.ReplyDelay("Kalden Fox", 0), false,
   "two characters sharing a first name get different delays")
check(T.ReplyDelay("Kalden Selwyn", 0) >= 1 and T.ReplyDelay("Kalden Selwyn", 0) <= 4,
      "the delay stays within 1-4 seconds")
check(T.ReplyDelay(nil, 0) >= 1, "an unreadable name still yields a usable delay")

-- The stub's own promise, since the block above leans on it: a renamed
-- character does not leak into the next test.
WoW.player.name = "Temporary Person"
WoW.reset()
eq(WoW.player.name, "Example Surname", "WoW.reset() puts the character back")

-- ...and the request handler actually uses it, with the full name.
WoW.reset()
AltStableDB = {}
WoW.timers = {}
receive(T.MSG_REQUEST_V .. "|0", "Asker Person")
local scheduled = WoW.timers[1]
check(scheduled ~= nil, "a request schedules a staggered reply")
if scheduled then
    eq(scheduled.delay, T.ReplyDelay(WoW.player.name, WoW.now),
       "the reply delay is seeded from our whole name")
end
WoW.reset()
AltStableDB = {}
for _, m in ipairs(selfWire) do receive(m, "Other Surname") end
eq(dbCount(), 2, "  and the same wire from anyone else applies (control)")

------------------------------------------------------------
-- 11b. Peer keys keep the surname
--
-- PeerShort strips a "-Realm" suffix. On Forever two different characters can
-- share a first name, so splitting on the space would merge "Bob Smith" and
-- "Bob Jones" into one peer - one watermark, one retry budget, one stall watch.
------------------------------------------------------------

eq(T.PeerShort("Bob Smith"), "Bob Smith", "a Forever sender keeps its surname")
check(T.PeerShort("Bob Smith") ~= T.PeerShort("Bob Jones"), "two peers sharing a first name stay distinct")
eq(T.PeerShort("Bob Smith-Realm"), "Bob Smith", "a realm suffix is still stripped")

------------------------------------------------------------
-- 12. Account-only serialization filter
------------------------------------------------------------

WoW.reset()
AltStableConfig = { accountNumber = 2 }
AltStableDB = {
    ["Player-Acct-mine"]  = { guid = "Player-Acct-mine",  name = "Mine",  class = "MAGE",   level = 70, account = 2, lastUpdate = 1 },
    ["Player-Acct-other"] = { guid = "Player-Acct-other", name = "Other", class = "ROGUE",  level = 70, account = 5, lastUpdate = 1 },
    ["Player-Acct-untag"] = { guid = "Player-Acct-untag", name = "Untag", class = "PRIEST", level = 70,              lastUpdate = 1 },
}
local mineOnly = T.SerializeFullDB(true)
check(mineOnly:find("Player-Acct-mine",  1, true), "account filter includes my-account char")
check(mineOnly:find("Player-Acct-untag", 1, true), "account filter includes untagged char")
check(not mineOnly:find("Player-Acct-other", 1, true), "account filter excludes a different account's char")
check(T.SerializeFullDB(false):find("Player-Acct-other", 1, true), "unfiltered serialize includes every account")

------------------------------------------------------------
-- 13. A large field survives compression + multi-chunk reassembly byte-exact
------------------------------------------------------------

WoW.reset()
local bigParts = {}
for i = 1, 60 do bigParts[i] = pseudo(i) end
local bigVal = table.concat(bigParts)   -- ~1200 high-entropy chars
AltStableDB = { ["Player-Big-1"] = { guid = "Player-Big-1", name = "Big", class = "WARRIOR", level = 70, notes = bigVal, lastUpdate = 1000 } }
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Big")
WoW.flushTimers()
local bigChunks = splitWire(WoW.sentMessages())
check(#bigChunks >= 2, "a large field compresses to more than one chunk")
AltStableDB = {}
WoW.chatOut = {}
for _, m in ipairs(WoW.sentMessages()) do receive(m, "Big-Realm") end
check(not chatHas("mismatch"), "large-field stream checksums correctly")
eq(AltStableDB["Player-Big-1"] and AltStableDB["Player-Big-1"].notes, bigVal, "large field value reassembled byte-exact through compression")

------------------------------------------------------------
-- 14. Merge clears stale profession fields when a peer drops a profession
------------------------------------------------------------

WoW.reset()
AltStableDB = { ["Player-Prof-1"] = { guid = "Player-Prof-1", name = "Pro", class = "WARRIOR", level = 70, prof1 = "Mining", prof_Mining = 300, lastUpdate = 1000 } }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Prof-1", name = "Pro", class = "WARRIOR", level = 70, lastUpdate = 1000 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Prof-1"].prof_Mining, nil, "stale prof_ field cleared on merge")
eq(AltStableDB["Player-Prof-1"].prof1, nil, "stale prof1 cleared on merge")

-- Reputations (#8): a standing dropped at the source must not linger here.
-- The incoming record carries the standings it still has; any other rep_
-- field on the stored copy goes.
AltStableDB = { ["Player-Rep-1"] = { guid = "Player-Rep-1", name = "Rep", class = "MAGE", level = 20,
                                      rep_76 = 4, rep_2758 = 5, lastUpdate = 1000 } }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Rep-1", name = "Rep", class = "MAGE", level = 20, rep_76 = 6, lastUpdate = 1000 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Rep-1"].rep_2758, nil, "a standing the peer no longer has is cleared on merge")
eq(AltStableDB["Player-Rep-1"].rep_76, 6, "  and a standing it sent is updated")

-- The progress within a standing (#396) rides with it, as numbers; a peer
-- that sends none (an older version, or Exalted) leaves none behind.
AltStableDB = { ["Player-Rep-1"] = { guid = "Player-Rep-1", name = "Rep", class = "MAGE", level = 20,
                                      rep_76 = 4, rep_76_v = 100, rep_76_max = 3000, lastUpdate = 1000 } }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Rep-1", name = "Rep", class = "MAGE", level = 20,
      rep_76 = 6, rep_76_v = 1234, rep_76_max = 12000, lastUpdate = 1001 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Rep-1"].rep_76_v, 1234, "a standing's progress syncs, as a number")
eq(AltStableDB["Player-Rep-1"].rep_76_max, 12000, "  and its size")
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Rep-1", name = "Rep", class = "MAGE", level = 20, rep_76 = 8, lastUpdate = 1002 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Rep-1"].rep_76_v, nil, "a record with no progress clears ours on merge")
eq(AltStableDB["Player-Rep-1"].rep_76_max, nil, "  both halves")

------------------------------------------------------------
-- 15. Plugin per-character payload round-trips through serialization
------------------------------------------------------------

WoW.reset()
local delivered = {}
AltStable.plugins = {
    { id = "demo",
      OnSerialize   = function(guid) return "blob-for:" .. guid end,
      OnDeserialize = function(guid, blob) delivered[guid] = blob end },
}
local ps = T.SerializeChar({ guid = "Player-Plug-1", name = "Plug", class = "MAGE", level = 70, lastUpdate = 1 })
check(ps:find("plugin_demo:blob-for:Player-Plug-1", 1, true), "plugin data serialized as plugin_<id>:<blob>")
-- Dispatched by the ACCEPT path, not by DeserializeChar: a blob must not be
-- applied for a character whose own record is then rejected.
AltStableDB = {}
T.DeserializeFullDB(ps .. "\n" .. T.CHAR_SEP, "Peer")
eq(delivered["Player-Plug-1"], "blob-for:Player-Plug-1", "plugin OnDeserialize receives its blob for an accepted char")

local parsed = T.DeserializeChar(ps)
eq(parsed._pluginPayloads and parsed._pluginPayloads.demo, "blob-for:Player-Plug-1",
   "  the blob rides on the parsed record until then")
check(not T.SerializeChar(parsed):find("_pluginPayloads", 1, true),
      "  and the carrier field never goes back on the wire")

-- A record rejected by validation (an existing guid under a different name)
-- must not have its inventory applied: the sheet would show one character and
-- the plugin another's items.
delivered = {}
AltStableDB = { ["Player-Plug-1"] = { guid = "Player-Plug-1", name = "Plug", class = "MAGE",
                                      level = 70, lastUpdate = 5 } }
local impostor = T.SerializeChar({ guid = "Player-Plug-1", name = "Impostor", class = "MAGE",
                                   level = 70, lastUpdate = 9 })
T.DeserializeFullDB(impostor .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Plug-1"].name, "Plug", "a conflicting-name record is rejected")
eq(delivered["Player-Plug-1"], nil, "  and its plugin blob is not applied")

-- Same for a record the merge rule declines (well older than what we hold -
-- the rule allows a small window, so this is a minute-plus behind).
delivered = {}
AltStableDB["Player-Plug-1"].lastUpdate = 5000
local older = T.SerializeChar({ guid = "Player-Plug-1", name = "Plug", class = "MAGE",
                                level = 70, lastUpdate = 1 })
T.DeserializeFullDB(older .. "\n" .. T.CHAR_SEP, "Peer")
eq(delivered["Player-Plug-1"], nil, "a record that loses the merge does not apply its blob either")

-- The single-character path (MSG_CHAR) has the same rule; the two receive
-- paths have drifted apart before.
delivered = {}
AltStableDB = {}
T.ReceiveCharacter(T.DeserializeChar(ps), "Peer")
eq(delivered["Player-Plug-1"], "blob-for:Player-Plug-1", "the single-character path dispatches on accept")

delivered = {}
AltStableDB = { ["Player-Plug-1"] = { guid = "Player-Plug-1", name = "Plug", class = "MAGE",
                                      level = 70, lastUpdate = 5000 } }
T.ReceiveCharacter(T.DeserializeChar(impostor), "Peer")
eq(AltStableDB["Player-Plug-1"].name, "Plug", "  a conflicting name is still rejected there")
eq(delivered["Player-Plug-1"], nil, "  and no blob is applied")
AltStable.plugins = {}   -- reset so it doesn't affect other cases

------------------------------------------------------------
-- 16. Name change for an existing guid is rejected
------------------------------------------------------------

WoW.reset()
AltStableDB = { ["Player-Name-1"] = { guid = "Player-Name-1", name = "Alice", class = "MAGE", level = 70, lastUpdate = 500 } }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Name-1", name = "Bob", class = "MAGE", level = 70, lastUpdate = 600 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Name-1"].name, "Alice", "name change rejected — original retained")
check(chatHas("name changed") or chatHas("Rejected"), "name-change rejection reported")

------------------------------------------------------------
-- ...but a SURNAME is not a name change (#56)
------------------------------------------------------------
-- Live rejection on 1.60.1.70009: "Rejected data for GUID Player-4618-006B8614
-- from Kalden Selwyn: name changed (Kalden Selwyn -> Kalden)". The peer had
-- read only UnitName's first return, so it sent the half name for a character
-- this client had on disk, from the previous build, in full. Same GUID, same
-- character - and rejecting it means that character silently stops updating.

WoW.reset()
AltStableDB = { ["Player-Sur-1"] = { guid = "Player-Sur-1", name = "Kalden Selwyn",
                                     class = "MAGE", level = 16, lastUpdate = 500 } }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Sur-1", name = "Kalden", class = "MAGE", level = 17, lastUpdate = 600 }
) .. "\n" .. T.CHAR_SEP, "Kalden Selwyn")
eq(AltStableDB["Player-Sur-1"].level, 17, "a half name from an older client still updates")
eq(AltStableDB["Player-Sur-1"].name, "Kalden Selwyn",
   "  and the surname we already had is kept, not dropped")
check(not chatHas("name changed"), "  with nothing rejected")

-- The other direction: we hold the half name, the peer sends it whole.
WoW.reset()
AltStableDB = { ["Player-Sur-2"] = { guid = "Player-Sur-2", name = "Kalden",
                                     class = "MAGE", level = 16, lastUpdate = 500 } }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Sur-2", name = "Kalden Selwyn", class = "MAGE", level = 17, lastUpdate = 600 }
) .. "\n" .. T.CHAR_SEP, "Kalden Selwyn")
eq(AltStableDB["Player-Sur-2"].name, "Kalden Selwyn", "a record missing its surname gains one")
eq(AltStableDB["Player-Sur-2"].level, 17, "  and updates")

-- A REAL rename is not reverted. Keeping "the longer name" would pin this
-- record to the stale surname forever, and we would re-broadcast it.
WoW.reset()
AltStableDB = { ["Player-Sur-4"] = { guid = "Player-Sur-4", name = "Kalden Selwyn",
                                     class = "MAGE", level = 16, lastUpdate = 500 } }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Sur-4", name = "Kalden Fox", class = "MAGE", level = 17, lastUpdate = 600 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Sur-4"].name, "Kalden Fox", "a shorter NEW surname replaces the old one")

-- A DIFFERENT character is still refused: the first name is what cannot change.
WoW.reset()
AltStableDB = { ["Player-Sur-3"] = { guid = "Player-Sur-3", name = "Kalden Selwyn",
                                     class = "MAGE", level = 16, lastUpdate = 500 } }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Sur-3", name = "Zorwen Selwyn", class = "MAGE", level = 17, lastUpdate = 600 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Sur-3"].name, "Kalden Selwyn", "a different first name is still rejected")
eq(AltStableDB["Player-Sur-3"].level, 16, "  and nothing it carried was merged")
check(chatHas("name changed") or chatHas("Rejected"), "  and it is reported")

------------------------------------------------------------
-- 17. Malformed / out-of-range chunks are discarded and reported
------------------------------------------------------------

WoW.reset()
AltStableDB = {}
receive(T.MSG_CHUNK_V .. "|1|not-a-valid-header", "Junk-Realm")
check(chatHas("Malformed"), "malformed chunk header is reported")
WoW.chatOut = {}
receive(T.MSG_CHUNK_V .. "|1|9/3|body", "Junk-Realm")
check(chatHas("Out-of-range"), "out-of-range seq (seq > total) is reported")

------------------------------------------------------------
-- 18. DONE with no received chunks is a safe no-op
------------------------------------------------------------

WoW.reset()
AltStableDB = {}
receive(T.MSG_DONE_V .. "|1|00000000", "Ghost-Realm")
eq(dbCount(), 0, "DONE with no buffered chunks stores nothing and does not error")

------------------------------------------------------------
-- 19. Duplicate chunk delivery is idempotent
------------------------------------------------------------

WoW.reset()
seedBig("Player-Dup-", 4)
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Dup")
WoW.flushTimers()
local dupChunks, dupDone = splitWire(WoW.sentMessages())
AltStableDB = {}
WoW.chatOut = {}
receive(dupChunks[1], "Dup-Realm")
receive(dupChunks[1], "Dup-Realm")   -- same seq delivered twice
for i = 2, #dupChunks do receive(dupChunks[i], "Dup-Realm") end
receive(dupDone, "Dup-Realm")
check(not chatHas("mismatch"), "duplicate chunk does not corrupt reassembly")
eq(dbCount(), 4, "duplicate chunk delivery is idempotent")

------------------------------------------------------------
-- 20. Two interleaved streams from one sender do not clobber (H1)
------------------------------------------------------------

WoW.reset()
-- Stream A: chars IA1..IA3
AltStableDB = {}
for i = 1, 3 do local g = "Player-IA-" .. i; AltStableDB[g] = { guid = g, name = "IA" .. i, class = "MAGE",  level = 60, ilvl = 100, lastUpdate = 1 } end
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Inter")
WoW.flushTimers()
local aChunks, aDone = splitWire(WoW.sentMessages())
-- Stream B: a DIFFERENT set of chars IB1..IB3, same sender
WoW.sent = {}
AltStableDB = {}
for i = 1, 3 do local g = "Player-IB-" .. i; AltStableDB[g] = { guid = g, name = "IB" .. i, class = "ROGUE", level = 60, ilvl = 100, lastUpdate = 1 } end
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Inter")
WoW.flushTimers()
local bChunks, bDone = splitWire(WoW.sentMessages())
check(sidOf(aChunks[1]) ~= sidOf(bChunks[1]), "the two streams carry distinct stream ids")

-- Deliver the two streams' chunks interleaved, then both DONEs.
AltStableDB = {}
WoW.chatOut = {}
local maxc = math.max(#aChunks, #bChunks)
for i = 1, maxc do
    if aChunks[i] then receive(aChunks[i], "Inter-Realm") end
    if bChunks[i] then receive(bChunks[i], "Inter-Realm") end
end
receive(aDone, "Inter-Realm")
receive(bDone, "Inter-Realm")
check(not chatHas("mismatch"), "interleaved streams each checksum correctly (no clobbering)")
local bothOk = true
for i = 1, 3 do
    if not AltStableDB["Player-IA-" .. i] then bothOk = false end
    if not AltStableDB["Player-IB-" .. i] then bothOk = false end
end
check(bothOk, "both interleaved streams reassembled independently")
eq(dbCount(), 6, "all 6 chars from two interleaved streams stored")

------------------------------------------------------------
-- 21. DONE overtaking a late chunk completes within the grace window (M1)
------------------------------------------------------------

WoW.reset()
seedBig("Player-Late-", 6)
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Late")
WoW.flushTimers()
local lChunks, lDone = splitWire(WoW.sentMessages())
check(#lChunks >= 2, "need multiple chunks for the late-chunk scenario")

AltStableDB = {}
WoW.chatOut = {}
-- Deliver all but the last chunk, then let the DONE overtake the straggler.
for i = 1, #lChunks - 1 do receive(lChunks[i], "Late-Realm") end
receive(lDone, "Late-Realm")
eq(dbCount(), 0, "DONE does not finalize while a chunk is still in flight")
check(not chatHas("missing"), "DONE does not immediately declare a missing chunk (grace)")
-- The straggler arrives during the grace window; then the grace timer fires.
receive(lChunks[#lChunks], "Late-Realm")
WoW.flushTimers()
check(not chatHas("missing"), "a late chunk arriving within grace avoids a false 'missing'")
eq(dbCount(), 6, "the stream completes once the late chunk arrives within grace")

------------------------------------------------------------
-- 22. Peer-online re-request matches a realm-qualified whitelist entry (M3)
------------------------------------------------------------

WoW.reset()
AltStableConfig = { whitelist = { "Bob-Realm" } }
AltStableDB = {}
onEvent(T.frame, "CHAT_MSG_SYSTEM", "Bob has come online. |Hplayer:Bob|h[Bob]|h")
WoW.flushTimers()   -- fire the delayed re-request
local reqTarget = nil
for _, s in ipairs(WoW.sent) do
    if isReq(s.text) then reqTarget = s.target end
end
eq(reqTarget, "Bob-Realm", "peer-online whispers the REQ to the full Name-Realm whitelist entry")

------------------------------------------------------------
-- 23. Merge drops stale per-slot gear fields — including a stale local-only
--     gearlink from an old sync — but keeps metadata (M6 + cross-account
--     stale-tooltip fix)
------------------------------------------------------------

WoW.reset()
AltStableDB = { ["Player-Stale-1"] = {
    guid = "Player-Stale-1", name = "Stale", class = "WARRIOR", level = 70,
    gearid_head = 111, gearname_head = "Old Helm", gearq_head = 4,
    -- A stale link left over from an old addon version that synced links; on a
    -- received (remote) record this is never trustworthy and must be cleared.
    gearlink_head = "|Hitem:111|h[Felheart Horns]|h",
    -- Likewise stale: the peer re-enchanted, so the old packed mods must not survive.
    gearmod_head = "2673:0:0:0:0",
    gearench_head = "Arcanum of Focus",
    account = 2,                     -- metadata, must survive when peer omits it
    lastUpdate = 1000,
} }
-- Incoming record has re-geared the head slot (new id/name/ilvl, no link).
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Stale-1", name = "Stale", class = "WARRIOR", level = 70,
      gearid_head = 999, gearname_head = "Hood of the Corruptor", gearq_head = 4, lastUpdate = 1000 }
) .. "\n" .. T.CHAR_SEP, "Peer")
local rec = AltStableDB["Player-Stale-1"]
eq(rec.gearid_head,   999, "synced item id replaces the old one")
eq(rec.gearname_head, "Hood of the Corruptor", "synced item name replaces the old one")
eq(rec.gearlink_head, nil, "stale local-only gearlink_ is cleared on merge (fixes cross-account stale tooltip)")
eq(rec.gearmod_head,  nil, "stale gearmod_ is cleared on merge -- '^gear_' does NOT match 'gearmod_', so it needs its own pattern")
eq(rec.gearench_head, nil, "stale enchant words are cleared on merge -- '^gear_' misses 'gearench_' too (#94)")
eq(rec.account,       2,   "metadata (account) is preserved when the incoming record omits it")

------------------------------------------------------------
-- 24. Single-char (CHAR) receive path respects last-write-wins
------------------------------------------------------------

WoW.reset()
AltStableDB = { ["Player-CH-1"] = { guid = "Player-CH-1", name = "Cee", class = "MAGE", ilvl = 200, lastUpdate = 1000 } }
-- An older single-character update (>60s behind) must NOT clobber newer local.
receive("CHAR|" .. T.SerializeChar(
    { guid = "Player-CH-1", name = "Cee", class = "MAGE", ilvl = 50, lastUpdate = 900 }
), "Peer-Realm")
eq(AltStableDB["Player-CH-1"].ilvl, 200, "stale single-char update does not overwrite newer local data")
-- A newer single-character update is applied.
receive("CHAR|" .. T.SerializeChar(
    { guid = "Player-CH-1", name = "Cee", class = "MAGE", ilvl = 260, lastUpdate = 1000 }
), "Peer-Realm")
eq(AltStableDB["Player-CH-1"].ilvl, 260, "current single-char update is applied")

------------------------------------------------------------
-- 25. Delta sync: SerializeFullDB(sinceTS) only sends changed characters
------------------------------------------------------------

WoW.reset()
AltStableConfig = { peerWatermarks = {} }
AltStableDB = {
    ["Player-DS-old"] = { guid = "Player-DS-old", name = "Old", class = "MAGE",  ilvl = 100, lastUpdate = 500 },
    ["Player-DS-new"] = { guid = "Player-DS-new", name = "New", class = "ROGUE", ilvl = 110, lastUpdate = 900 },
}
local full = T.SerializeFullDB(false, 0)
check(full:find("Player-DS-old", 1, true) and full:find("Player-DS-new", 1, true), "full sync (sinceTS 0) includes every character")
local delta = T.SerializeFullDB(false, 600)
check(not delta:find("Player-DS-old", 1, true), "delta excludes a character not changed since the watermark")
check(delta:find("Player-DS-new", 1, true), "delta includes a character changed since the watermark")

------------------------------------------------------------
-- #20 bug 2: a peer cannot overwrite a character this client scans
--
-- The first fix decided from the data (keep a link while the gearid matched).
-- That still let a peer's slightly OLDER echo - inside the 60-second grace -
-- roll our gear back, and let an old synced link survive on a remote record
-- forever. Ownership decides now: our own characters accept only strictly
-- newer records, on both merge paths.
------------------------------------------------------------

local function ownChar()
    return {
        guid = "Player-Own-1", name = "Mine", class = "PRIEST", level = 60, scannedHere = true,
        gearid_chest = 888, gear_chest = 60, gearlink_chest = "|Hitem:888|h[New Robe]|h",
        gearsubtype_chest = "Cloth", lastUpdate = 1030,
    }
end
local olderEcho = { guid = "Player-Own-1", name = "Mine", class = "PRIEST", level = 60,
                    gearid_chest = 777, gear_chest = 50, lastUpdate = 1000 }

-- The reviewer's scenario: the alt swapped 777 -> 888 thirty seconds ago; a
-- peer echoes back its copy from before the swap.
WoW.reset()
AltStableDB = { ["Player-Own-1"] = ownChar() }
T.DeserializeFullDB(T.SerializeChar(olderEcho) .. "\n" .. T.CHAR_SEP, "Peer")
local own = AltStableDB["Player-Own-1"]
eq(own.gearid_chest, 888, "a slightly older echo cannot roll back our own gear")
eq(own.gearlink_chest, "|Hitem:888|h[New Robe]|h", "  or take our local-only link with it")

-- The same through the per-character path, which the first fix never reached.
WoW.reset()
AltStableDB = { ["Player-Own-1"] = ownChar() }
T.ReceiveCharacter(T.DeserializeChar(T.SerializeChar(olderEcho)), "Peer")
own = AltStableDB["Player-Own-1"]
eq(own.gearid_chest, 888, "the CHAR merge path protects our own characters too")
eq(own.gearlink_chest, "|Hitem:888|h[New Robe]|h", "  including their local-only link")

-- An exact echo of our own record changes nothing either.
WoW.reset()
AltStableDB = { ["Player-Own-1"] = ownChar() }
local sameEcho = ownChar(); sameEcho.scannedHere = nil; sameEcho.gearlink_chest = nil; sameEcho.gearsubtype_chest = nil
T.DeserializeFullDB(T.SerializeChar(sameEcho) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Own-1"].gearsubtype_chest, "Cloth", "an exact echo leaves our local-only fields alone")

-- Played on another machine since: strictly newer wins, and our local-only
-- fields now describe a stale scan, so they go.
WoW.reset()
AltStableDB = { ["Player-Own-1"] = ownChar() }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Own-1", name = "Mine", class = "PRIEST", level = 60,
      gearid_chest = 999, gear_chest = 70, lastUpdate = 2000 }
) .. "\n" .. T.CHAR_SEP, "Peer")
own = AltStableDB["Player-Own-1"]
eq(own.gearid_chest, 999, "a strictly newer record for our character is accepted")
eq(own.gearlink_chest, nil, "  and our stale local-only link is cleared")

-- A REMOTE record never keeps a link, even for the same item - the invariant
-- the data rule broke. RowRenderer's SetHyperlink branch must never see one.
WoW.reset()
AltStableDB = { ["Player-Remote-1"] = {
    guid = "Player-Remote-1", name = "Theirs", class = "MAGE", level = 60,
    gearid_head = 111, gearlink_head = "|Hitem:111:2673|h[Old]|h", lastUpdate = 1000 } }
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Remote-1", name = "Theirs", class = "MAGE", level = 60,
      gearid_head = 111, lastUpdate = 1000 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Remote-1"].gearlink_head, nil, "a remote record never keeps a link, even for the same item")

-- The ownership marker must never ride the wire.
check(not T.SerializeChar(ownChar()):find("scannedHere", 1, true),
      "scannedHere is local-only and never serialized")

------------------------------------------------------------
-- 26. Delta sync: the watermark advances after a successful receive
------------------------------------------------------------

WoW.reset()
AltStableConfig = { peerWatermarks = {} }
AltStableDB = {
    ["Player-WM-1"] = { guid = "Player-WM-1", name = "W1", class = "MAGE",  ilvl = 100, lastUpdate = 700 },
    ["Player-WM-2"] = { guid = "Player-WM-2", name = "W2", class = "ROGUE", ilvl = 110, lastUpdate = 1200 },
}
T.SendFullDatabase("WHISPER", "x")      -- the real reply path, which carries our clock
WoW.flushTimers()
local wmWire = WoW.sentMessages()
AltStableDB = {}
for _, m in ipairs(wmWire) do receive(m, "Wmpeer-Realm") end
eq(AltStableConfig.peerWatermarks["Wmpeer"], 1200, "watermark advances to the newest received lastUpdate")

------------------------------------------------------------
-- #20 bug 1: a fast third-party clock cannot drag the watermark forward
--
-- A peer relays records it received from others, stamped by THEIR clocks. One
-- from a machine an hour fast used to push our watermark an hour past the
-- peer's own clock, so the peer's own changes were silently filtered out.
------------------------------------------------------------

WoW.reset(); WoW.now = 100000
AltStableConfig = { peerWatermarks = {} }
AltStableDB = {
    ["Player-Relay-1"] = { guid = "Player-Relay-1", name = "Relayed", class = "MAGE",
                           ilvl = 1, lastUpdate = 100000 + 3600 },
    ["Player-Peer-1"]  = { guid = "Player-Peer-1", name = "Theirs", class = "MAGE",
                           ilvl = 1, lastUpdate = 99990 },
}
T.SendFullDatabase("WHISPER", "x")
WoW.flushTimers()
local fastWire = WoW.sentMessages()
AltStableDB = {}
for _, m in ipairs(fastWire) do receive(m, "Fastpeer-Realm") end
local fwm = AltStableConfig.peerWatermarks["Fastpeer"]
check(fwm and fwm <= 100000, "a future-dated relayed record cannot push the watermark past our clock (got " .. tostring(fwm) .. ")")
check(fwm and fwm <= 99990, "  and it stays below the peer's own recent change, so that is re-requested")
eq(T.WatermarkCeiling(100000), 99700, "the ceiling sits a few minutes below the given clock")

-- The case the first fix missed: OUR clock ahead of the peer's. The peer
-- relays one of our own characters, stamped by our fast clock. Capping at our
-- clock put the watermark ~55 minutes past the peer's; the replier's own
-- SEND_TIME caps it in the peer's frame.
WoW.reset(); WoW.now = 100000          -- the peer sends at ITS time
AltStableConfig = { peerWatermarks = {} }
AltStableDB = { ["Player-Ours-1"] = { guid = "Player-Ours-1", name = "Ours", class = "MAGE",
                                      ilvl = 1, lastUpdate = 103590 } }
T.SendFullDatabase("WHISPER", "x")
flushAll()
local skewWire = WoW.sentMessages()
WoW.now = 103600                       -- we receive, an hour ahead of the peer
AltStableDB = {}
for _, m in ipairs(skewWire) do receive(m, "Skew Surname") end
local swm = AltStableConfig.peerWatermarks["Skew Surname"]
check(swm and swm <= 100000 - 300, "our fast clock cannot drag the watermark past the peer's (got " .. tostring(swm) .. ")")

-- Mixed versions: a v8 peer from before the trailer is still accepted, but
-- sends no clock. Guessing it from ours rebuilt bug 1 - Codex's repro stored
-- 103300. Such a peer gets no watermark at all, so it is asked for everything.
WoW.reset(); WoW.now = 100000           -- the OLD peer sends, at its time
AltStableConfig = { peerWatermarks = { ["Old Surname"] = 90000 } }
AltStableDB = { ["Player-OldRelay-1"] = { guid = "Player-OldRelay-1", name = "Ours", class = "MAGE",
                                          ilvl = 1, lastUpdate = 103590 } }
T.ChunkAndSendPayload(T.SerializeFullDB(false, 0), "WHISPER", "x")   -- no trailer: pre-fix sender
flushAll()
local oldWire = WoW.sentMessages()
WoW.now = 103600                        -- we receive, an hour ahead
AltStableDB = {}
for _, m in ipairs(oldWire) do receive(m, "Old Surname") end
eq(AltStableConfig.peerWatermarks["Old Surname"], nil,
   "a peer that sends no clock gets no watermark, rather than one guessed from ours")
eq(T.GetPeerWatermark("Old Surname"), 0, "  so its next REQ asks for everything")

-- The replier's time rides after the last separator, where older parsers never look.
WoW.reset(); WoW.now = 100000
AltStableDB = { ["Player-Trail-1"] = { guid = "Player-Trail-1", name = "T", class = "MAGE", ilvl = 1, lastUpdate = 1 } }
local _, trailerNow = T.DeserializeFullDB(T.SerializeFullDB(false) .. "\n==NOW==:100000", "Peer")
eq(trailerNow, 100000, "the sender's clock is read from the payload's last line")

-- A watermark already in the future is pulled back, not only ratcheted up.
WoW.reset(); WoW.now = 100000
AltStableConfig = { peerWatermarks = { ["Poison Surname"] = 103600 } }
check(T.GetPeerWatermark("Poison Surname") <= 99700, "a future watermark is never sent in a REQ")
AltStableDB = { ["Player-Pull-1"] = { guid = "Player-Pull-1", name = "P", class = "MAGE", ilvl = 1, lastUpdate = 99000 } }
T.SendFullDatabase("WHISPER", "x"); flushAll()
local pullWire = WoW.sentMessages()
AltStableDB = {}
for _, m in ipairs(pullWire) do receive(m, "Poison Surname") end
check(AltStableConfig.peerWatermarks["Poison Surname"] <= 99700, "a completed stream pulls a future watermark back")

------------------------------------------------------------
-- #20 bug 3: every REQ goes through ChatThrottleLib at ALERT, never raw
------------------------------------------------------------

WoW.reset()
T.RequestCharacters("WHISPER", "Alertpeer", true)
local areq = WoW.sent[#WoW.sent]
check(areq and isReq(areq.text), "a REQ was sent")
eq(areq and areq.prio, "ALERT", "the REQ is paced by ChatThrottleLib at ALERT priority")

WoW.reset()
T.RequestResync("Retrypeer", "test.")
WoW.flushTimers()
local rreq
for _, s in ipairs(WoW.sent) do if isReq(s.text) then rreq = s end end
eq(rreq and rreq.prio, "ALERT", "a resync REQ is paced at ALERT too")

-- ChatThrottleLib raises on an oversize message; QueueWire's fallback must
-- still send it, raw, and the recorded priority must not leak onto it.
WoW.reset()
T.QueueWire(string.rep("x", 300), "WHISPER", "Big Surname")
local big = WoW.sent[#WoW.sent]
check(big and #big.text == 300, "a message ChatThrottleLib refuses still goes out, raw")
eq(big and big.prio, nil, "  with no priority recorded, so it is distinguishable from a paced send")

------------------------------------------------------------
-- #20 bug 4: after a scope change, each peer's next REQ is answered in full
--
-- Watermarks belong to the requester. The first fix reset OUR watermarks, which
-- did nothing for the peer still filtering out our newly eligible characters -
-- and its test only checked that a table emptied, so it passed while the bug
-- stayed open. This one decodes the actual reply.
------------------------------------------------------------

local function decodeReply(wire)
    local saved = AltStableDB
    AltStableDB = {}
    for _, m in ipairs(wire) do receive(m, "Decoder Surname") end
    local got = AltStableDB
    AltStableDB = saved
    return got
end

WoW.reset(); WoW.now = 100000
AltStableConfig = { peerWatermarks = {}, sendAllAccounts = false, accountNumber = "1" }
AltStableDB = {
    ["Player-Late-1"] = { guid = "Player-Late-1", name = "Late", class = "MAGE", ilvl = 1,
                          lastUpdate = 500, account = "2" },   -- another account, stamped long ago
}
local function askWithWatermark(wm)
    WoW.sent = {}
    receive(T.MSG_REQUEST_V .. "|" .. wm, "Asker Surname")
    flushAll()
    return decodeReply(WoW.sentMessages())
end

check(askWithWatermark(900)["Player-Late-1"] == nil, "before the change, the other account's character is not sent")
AltStableConfig.peerWatermarks["Keeper Surname"] = 777
AltStable.SetConfigValue("sendAllAccounts", true)
check(askWithWatermark(900)["Player-Late-1"] ~= nil,
      "after enabling send-all-accounts, the peer's next REQ is answered in full despite its watermark")
check(askWithWatermark(900)["Player-Late-1"] == nil, "  and the one after that honours its watermark again")
eq(AltStableConfig.peerWatermarks["Keeper Surname"], 777, "our own watermarks are not reset - they were never the problem")

-- A relaunch must not forget it. Change scope, then simulate a new session:
-- Core's module state is rebuilt, AltStableConfig survives (as it will once
-- SavedVariables load). The peer that has not asked yet still gets a full reply.
AltStableConfig.peerScopeGeneration = {}
AltStableConfig.sendAllAccounts = false
AltStable.SetConfigValue("sendAllAccounts", true)
T.ResetSyncState()
check(askWithWatermark(900)["Player-Late-1"] ~= nil,
      "a scope change made before a relaunch is still honoured afterwards")

-- ResetPeerWatermarks: it must CLEAR, and it must survive a config that has
-- not loaded yet.
--
-- The clearing half is the one that matters and the one nothing asserted. It
-- exists for /alts cleanup, which wipes the database down to the current
-- character and then resets watermarks precisely so the follow-up
-- BroadcastRequest pulls a FULL database back. A reset that quietly kept the
-- old stamps leaves every peer answering with a delta above them, and the
-- wiped characters never return - the exact regression the function prevents.
-- A no-op version passed the whole suite.
do
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.peerWatermarks = { ["Someone Surname"] = 4242 }
    AltStable.ResetPeerWatermarks()
    eq(next(AltStableConfig.peerWatermarks or {}), nil,
       "resetting watermarks actually empties them")
end

-- And the nil-config half. Plugin bootstrap reaches it: Core.lua is listed
-- before Config.lua in the TOC, so Core's PLAYER_LOGIN handler loads the
-- plugins before Config's EnsureDefaults runs, and the Warband plugin calls
-- this from its bootstrap. Its two siblings, GetPeerWatermark and
-- AdvancePeerWatermark, both open with `AltStableConfig = AltStableConfig or
-- {}`; this one goes through SetConfigValue, which guards the same way.
do
    local saved = AltStableConfig
    AltStableConfig = nil
    local ok, err = pcall(AltStable.ResetPeerWatermarks)
    check(ok, "resetting watermarks before the config loads does not error: " .. tostring(err))
    check(type(AltStableConfig) == "table",
          "  and it leaves a config behind rather than nothing")
    check(type(AltStableConfig and AltStableConfig.peerWatermarks) == "table",
          "  with a watermark table for the next writer to use")
    AltStableConfig = saved
end

local epoch = T.SyncScopeEpoch()
AltStableConfig.accountNumber = "1"
AltStable.SetConfigValue("accountNumber", 1)
eq(T.SyncScopeEpoch(), epoch, "re-entering the same account number as a number is not a scope change")
AltStable.SetConfigValue("theme", "dark")
eq(T.SyncScopeEpoch(), epoch, "an unrelated setting is not a scope change")

------------------------------------------------------------
-- 27. Delta sync: a REQ carries our watermark for that peer
------------------------------------------------------------

WoW.reset()
AltStableConfig = { peerWatermarks = { Zephyr = 4242 } }
WoW.sent = {}
T.RequestCharacters("WHISPER", "Zephyr-Realm", true)
local reqMsg = nil
for _, sdata in ipairs(WoW.sent) do
    if isReq(sdata.text) then reqMsg = sdata.text end
end
eq(reqMsg, T.MSG_REQUEST_V .. "|4242", "REQ carries our delta watermark for the peer")
eq(T.GetPeerWatermark("Zephyr-Realm"), 4242, "GetPeerWatermark resolves by realm-less short name")

------------------------------------------------------------
-- 28. Compression shrinks the wire vs the raw payload (P0)
------------------------------------------------------------

WoW.reset()
seedDB("Player-Zip-", 20)   -- 20 similar characters => highly compressible
local raw = T.SerializeFullDB(false)
T.ChunkAndSendPayload(raw, "WHISPER", "Zip")
WoW.flushTimers()
local wireBytes = 0
for _, m in ipairs(WoW.sentMessages()) do wireBytes = wireBytes + #m end
check(wireBytes < #raw, "compressed wire (" .. wireBytes .. "B incl. headers) is smaller than the raw payload (" .. #raw .. "B)")

------------------------------------------------------------
-- 29. Delta boundary: a character whose lastUpdate EQUALS the watermark is
--     still sent (>= not >), so a same-second-after-sync change isn't lost.
------------------------------------------------------------

WoW.reset()
AltStableConfig = { peerWatermarks = {} }
AltStableDB = {
    ["Player-B-eq"] = { guid = "Player-B-eq", name = "Eq", class = "MAGE",  ilvl = 100, lastUpdate = 600 },
    ["Player-B-lo"] = { guid = "Player-B-lo", name = "Lo", class = "ROGUE", ilvl = 110, lastUpdate = 500 },
}
local bnd = T.SerializeFullDB(false, 600)
check(bnd:find("Player-B-eq", 1, true), "delta includes a character whose lastUpdate == the watermark (same-second fix)")
check(not bnd:find("Player-B-lo", 1, true), "delta still excludes a character older than the watermark")

------------------------------------------------------------
-- 30. Every wire message stays within the 255-byte addon-channel cap
--     (guards the MAX_CHUNK vs header-size budget).
------------------------------------------------------------

WoW.reset()
seedBig("Player-Len-", 8)   -- high-entropy => multi-chunk, near-full chunks
T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "Len")
WoW.flushTimers()
local oversize = nil
for _, m in ipairs(WoW.sentMessages()) do if #m > 255 then oversize = #m end end
check(oversize == nil, "every wire message stays within the 255-byte addon-channel cap")

------------------------------------------------------------
-- 31. Sync-watch: the user always gets closure after a request.
------------------------------------------------------------

-- 31a: an unanswered peer we CAN'T confirm online (not in guild/friends) stays
-- silent — the common case for your own alts on another account. We auto-re-request
-- when they come online, so a timeout for an unreachable peer is just noise.
WoW.reset(); WoW.now = 1000
T.WatchSyncPeer("Ghost-Realm")
WoW.now = 1100                 -- advance past the 45s stall deadline
WoW.flushTimers()
check(not chatHas("No sync response"), "sync-watch: an unreachable/unknown peer is NOT warned about")

-- 31a2: an unanswered peer we CAN confirm online (in the guild roster, online) IS
-- reported — worth flagging, since they should have replied.
WoW.reset(); WoW.now = 1000
-- Saved and restored, not nil'd afterwards: this stub file defines IsInGuild,
-- and deleting it left later sections calling a nil global.
local stubIsInGuild, stubNumGuild, stubRosterInfo = IsInGuild, GetNumGuildMembers, GetGuildRosterInfo
IsInGuild          = function() return true end
GetNumGuildMembers = function() return 1 end
GetGuildRosterInfo = function(i) if i == 1 then return "Ghost-Realm", nil, nil, nil, nil, nil, nil, nil, true end end
T.WatchSyncPeer("Ghost-Realm")
WoW.now = 1100
WoW.flushTimers()
check(logHas("No sync response from Ghost-Realm"), "sync-watch: an online peer that doesn't reply IS reported")
check(not chatHas("No sync response"), "  an automatic request's, in the sync log only (#603)")
-- A sync the player typed (#603): said in chat - and still, when an automatic
-- request to the same peer replaced the watch meanwhile.
WoW.reset(); WoW.now = 1000
T.WatchSyncPeer("Ghost-Realm", true)
T.WatchSyncPeer("Ghost-Realm")
WoW.now = 1100
WoW.flushTimers()
check(chatHas("No sync response from Ghost-Realm"), "  a typed sync's is said in chat, past a later automatic watch")
IsInGuild, GetNumGuildMembers, GetGuildRosterInfo = stubIsInGuild, stubNumGuild, stubRosterInfo

-- 31b: a completed stream clears the watch, so no stall/no-response line fires.
-- The peer is confirmed ONLINE, so the watch would report it if it were still
-- armed (31a2 is the control). The ported version used a peer the watch ignores
-- anyway, and passed with ClearSyncWatch turned into a no-op.
WoW.reset(); WoW.now = 1000
IsInGuild          = function() return true end
GetNumGuildMembers = function() return 1 end
GetGuildRosterInfo = function(i) if i == 1 then return "Done-Realm", nil, nil, nil, nil, nil, nil, nil, true end end
T.WatchSyncPeer("Done-Realm")
T.ClearSyncWatch("Done-Realm")  -- CompleteStream calls this on a finished stream
WoW.now = 1100
WoW.flushTimers()
check(not chatHas("No sync response") and not chatHas("stalled"), "sync-watch: a completed sync fires no stall/no-response line")
IsInGuild, GetNumGuildMembers, GetGuildRosterInfo = stubIsInGuild, stubNumGuild, stubRosterInfo

-- 31c: partial data that never completes is reported as stalled (not "no response").
WoW.reset(); WoW.now = 1000
T.WatchSyncPeer("Slow-Realm")
T.NoteSyncActivity("Slow-Realm")  -- a chunk arrived: deadline pushed, sawData=true
WoW.now = 1100
WoW.flushTimers()
check(heard("stalled"), "sync-watch: partial data with no completion is reported as stalled")

------------------------------------------------------------
-- 32. Saved raid lockouts: ScanSavedInstances writes syncable si_ fields
------------------------------------------------------------
WoW.reset(); WoW.now = 100000
local sguid = UnitGUID("player")   -- the stub player's GUID (WoW.player.guid)
AltStableDB = { [sguid] = { guid = sguid, name = "Raider", lastUpdate = 0 } }
AltStableConfig = { peerWatermarks = {} }

local savedList = {}
local stubNumSaved, stubSavedInfo = GetNumSavedInstances, GetSavedInstanceInfo
_G.GetNumSavedInstances = function() return #savedList end
_G.GetSavedInstanceInfo = function(i)
    local e = savedList[i]
    if not e then return end
    -- name, id, reset, difficulty, locked, extended, idMostSig, isRaid,
    -- maxPlayers, difficultyName, numEncounters, encounterProgress
    -- extendDisabled, mapID (all 14 measured 2026-12-30, #781)
    return e.name, 1, e.reset, e.diff or 1, e.locked ~= false, false, 0,
           e.isRaid ~= false, e.maxP or 10, "Normal", e.total or 0, e.prog or 0, true, e.map
end

savedList = {
    { name = "Karazhan",       reset = 3600, prog = 7, total = 11, maxP = 10, isRaid = true },
    { name = "Gruul's Lair",   reset = 7200, prog = 2, total = 2,  maxP = 25, isRaid = true },
    { name = "Shattered Halls", reset = 3600, isRaid = false, maxP = 5 },   -- 5-man, must be ignored
}
T.ScanSavedInstances()
local srec = AltStableDB[sguid]
eq(srec["si_Karazhan@1"], "103560|7|11|10|Normal", "raid lockout stored as packed si_<name>@<diff> (expiry rounded to minute)")
check(srec["si_Gruul's Lair@1"] ~= nil, "a second raid lockout is captured (name with an apostrophe)")
check(srec["si_Shattered Halls@1"] == nil, "a 5-man (non-raid) lockout is ignored")

local siPayload = T.SerializeFullDB(false, 0)
check(siPayload:find("si_Karazhan@1:103560|7|11|10|Normal", 1, true), "si_ lockout serializes into the char record for sync")

-- Reconcile on re-scan: a dropped lockout clears, a progress change updates.
savedList = { { name = "Karazhan", reset = 3600, prog = 8, total = 11, maxP = 10, isRaid = true } }
T.ScanSavedInstances()
check(AltStableDB[sguid]["si_Gruul's Lair@1"] == nil, "a lockout no longer saved is cleared on re-scan")
eq(AltStableDB[sguid]["si_Karazhan@1"], "103560|8|11|10|Normal", "boss-progress change is captured (7/11 -> 8/11)")
-- A client in another language (#781): a known raid is stored under its English
-- name, by map ID, with its killmask and boss names; the rest keep their own.
do
    local stubEnc = GetSavedInstanceEncounterInfo
    _G.GetSavedInstanceEncounterInfo = function(i, e) return "보스" .. i .. e, nil, e == 1, false end
    AltStableDB[sguid]["si_하이잘 정상@242"] = "103560|1|13|20|Normal"   -- an older version's
    savedList = {
        { name = "오닉시아의 둥지", map = 249, diff = 9, reset = 3600, prog = 1, total = 1, maxP = 40 },
        { name = "하이잘 정상", map = 2981, diff = 242, reset = 3600, prog = 1, total = 2, maxP = 20 },
        { name = "지하굴", map = 3052, diff = 243, reset = 3600, prog = 1, total = 2, maxP = 10 },
        { name = "새 공격대", map = 9999, reset = 3600, prog = 1, total = 2, maxP = 20 },
        { name = "이름만", reset = 3600, prog = 1, total = 2, maxP = 20 },
    }
    T.ScanSavedInstances()
    local r = AltStableDB[sguid]
    eq(r["si_Onyxia's Lair@9"], "103560|1|1|40|Normal", "koKR: Onyxia's Lair under its English name")
    check(r["si_Hyjal Summit@242"] and r["si_The Barrow Deeps@243"], "  Hyjal Summit and The Barrow Deeps too")
    eq(r["si_boss_Hyjal Summit@242"], "1", "  with the killmask")
    eq(AltStableConfig.raidEncounters["Hyjal Summit@242"].names[2], "보스22", "  and the bosses in the client's language")
    eq(r["si_하이잘 정상@242"], nil, "  the localized entry of an older version goes")
    check(r["si_새 공격대@1"], "  a raid we don't know keeps the client's name")
    check(r["si_이름만@1"], "  so does one with no map ID")
    -- An English client writes the names it always did.
    savedList = { { name = "The Barrow Deeps", map = 3052, diff = 243, reset = 3600, prog = 1, total = 2, maxP = 10 } }
    T.ScanSavedInstances()
    check(r["si_The Barrow Deeps@243"], "an English client's key is unchanged")
    _G.GetSavedInstanceEncounterInfo = stubEnc
    AltStableConfig.raidEncounters = nil
end
-- Boss names from the lockout itself (#17): each name read off the same API
-- row as its kill flag, learned per raid@difficulty, and a list that comes
-- back in another order marked unstable for good.
do
    local stubEnc = GetSavedInstanceEncounterInfo
    local rows = {}   -- [encounter] = { name, killed }
    _G.GetSavedInstanceEncounterInfo = function(_, e)
        local r = rows[e]
        if r then return r[1], 12345, r[2], false end
    end
    local changedKeys = {}
    local realChanged = AltStable.OnConfigChanged
    AltStable.OnConfigChanged = function(key) changedKeys[#changedKeys + 1] = key end
    local function scan(list)
        rows = list
        savedList = { { name = "Barrow Deeps", reset = 3600, prog = 0, total = #list, maxP = 20, isRaid = true } }
        T.ScanSavedInstances()
        return AltStableConfig.raidEncounters and AltStableConfig.raidEncounters["Barrow Deeps@1"]
    end
    local A = { { "Chillhowl", true }, { "Amethrax", false }, { "Sonya Darkhallow", true } }
    local known = scan(A)
    check(known and known.names and table.concat(known.names, ",") == "Chillhowl,Amethrax,Sonya Darkhallow",
          "a lockout teaches its boss names, in encounter order")
    eq(AltStableDB[sguid]["si_boss_Barrow Deeps@1"], "5", "  beside the killmask (1st and 3rd dead)")
    check(changedKeys[#changedKeys] == "raidEncounters", "  reported as a config change")
    local before = #changedKeys
    known = scan({ { "Chillhowl", false }, { "Amethrax", true }, { "Sonya Darkhallow", false } })
    check(known and not known.unstable, "the same order on another scan keeps the list")
    eq(#changedKeys, before, "  and reports nothing")
    known = scan({ { "Amethrax", true }, { "Chillhowl", false }, { "Sonya Darkhallow", false } })
    check(known and known.unstable == true, "another order marks the raid unstable")
    known = scan(A)
    check(known and known.unstable == true, "  for good: the first order again does not undo it")
    before = #changedKeys
    scan({ { "Sonya Darkhallow", true }, { "Amethrax", false }, { "Chillhowl", false } })
    eq(#changedKeys, before, "  and an unstable raid reports nothing more")
    -- Fewer bosses with the same first names is not the same list.
    AltStableConfig.raidEncounters = nil
    scan(A)
    known = scan({ { "Chillhowl", true }, { "Amethrax", false } })
    check(known and #known.names == 2 and not known.unstable,
          "a shorter list is not the same list: it replaces the old one")
    check(known and known.longest and #known.longest == 3, "  the longer one kept beside it (#745)")
    -- A secret boss, last, in one character's save and not another's (#745).
    AltStableConfig.raidEncounters = nil
    local B = { { "Chillhowl", true }, { "Amethrax", false }, { "Sonya Darkhallow", true }, { "Umbrinoth", true } }
    scan(B)
    known = scan(A)
    check(known and #known.names == 3 and known.longest and known.longest[4] == "Umbrinoth" and not known.unstable,
          "a save without the secret boss keeps the list with him")
    before = #changedKeys
    scan(A)
    eq(#changedKeys, before, "  the same save again changes nothing")
    known = scan(B)
    check(known and #known.names == 4 and known.longest == nil, "  his save again: one list, him in it")
    scan(A)
    known = scan({ { "Chillhowl", true }, { "Umbrinoth", false } })
    check(known and known.unstable == true, "a boss moved from the longer list's place is a move: unstable")
    AltStableConfig.raidEncounters = nil
    scan(B); scan(A)
    known = scan({ { "Chillhowl", true }, { "Amethrax, Renamed", false } })
    check(known and #known.names == 2 and known.longest == nil and not known.unstable,
          "a rename in a shorter save replaces both lists")
    AltStableConfig.raidEncounters = { ["Barrow Deeps@1"] = { names = { "Chillhowl" }, longest = "junk" } }
    known = scan(A)
    check(known and #known.names == 3 and known.longest == nil, "a longer list not shaped as written is dropped")
    -- Shaped as a table, but not as written (Codex, #746): dropped by a rescan
    -- of the same save, and never the base a move is checked against.
    local three = { "Chillhowl", "Amethrax", "Sonya Darkhallow" }
    for label, bad in pairs({ ["a false name"] = { "Chillhowl", "Amethrax", "Sonya Darkhallow", false },
                              ["an empty name"] = { "Chillhowl", "Amethrax", "Sonya Darkhallow", "" },
                              ["another start"] = { "Chillhowl", "Other", "Sonya Darkhallow", "Umbrinoth" } }) do
        AltStableConfig.raidEncounters = { ["Barrow Deeps@1"] = { names = three, longest = bad } }
        before = #changedKeys
        known = scan(A)
        check(known and known.longest == nil and #known.names == 3 and not known.unstable,
              "a longer list with " .. label .. " goes at a rescan of the same save")
        eq(#changedKeys, before + 1, "  reported as a change")
        AltStableConfig.raidEncounters = { ["Barrow Deeps@1"] = { names = three, longest = bad } }
        known = scan({ { "Chillhowl", true }, { "Amethrax", false } })
        check(known and #known.names == 2 and known.longest and #known.longest == 3 and known.longest[3] == "Sonya Darkhallow",
              "  nor is it passed on by a shorter save: the good list is")
    end
    AltStableConfig.raidEncounters = { ["Barrow Deeps@1"] = { names = three,
        longest = { "Chillhowl", "Amethrax", "Sonya Darkhallow", "Umbrinoth" } } }
    before = #changedKeys
    scan(A)
    eq(#changedKeys, before, "  a good one stays, and nothing is reported")
    -- A row not shaped as Retail's teaches nothing (but the mask still counts).
    AltStableConfig.raidEncounters = nil
    known = scan({ { "Chillhowl", true }, { nil, false }, { "Sonya Darkhallow", true } })
    check(known == nil, "a row with no name teaches no names")
    known = scan({ { "Chillhowl", 0 }, { "Amethrax", 1 } })
    check(known == nil, "a kill flag that is not true/false teaches no names")
    eq(AltStableDB[sguid]["si_boss_Barrow Deeps@1"], nil, "  nor counts as a kill, 0 or 1 (no mask at all)")
    -- A different SET of bosses is a new list, not an ordering question.
    AltStableConfig.raidEncounters = nil
    scan(A)
    known = scan({ { "Chillhowl", true }, { "Amethrax, Renamed", false }, { "Sonya Darkhallow", true } })
    check(known and not known.unstable and known.names[2] == "Amethrax, Renamed",
          "a boss renamed in its place replaces the list, and does not switch names off")
    -- A rename does not hide a move (Codex, #223): one character's mask was
    -- taken against [Chillhowl, Amethrax]; another character's scan comes back
    -- [Amethrax, Chillhowl (renamed)]. Accepting it would make the first mask
    -- name Amethrax as the kill.
    AltStableConfig.raidEncounters = nil
    scan({ { "Chillhowl", true }, { "Amethrax", false } })
    known = scan({ { "Amethrax", true }, { "Chillhowl (renamed)", false } })
    check(known and known.unstable == true, "a rename together with a move is still a move: unstable")
    -- An entry not shaped as the scan writes it is replaced, not indexed blind.
    AltStableConfig.raidEncounters = { ["Barrow Deeps@1"] = { unstable = false } }
    local ok = pcall(scan, A)
    check(ok, "a malformed stored entry does not break the scan")
    known = AltStableConfig.raidEncounters["Barrow Deeps@1"]
    check(known and known.names and known.names[1] == "Chillhowl", "  and is replaced by the list just read")
    AltStable.OnConfigChanged = realChanged
    _G.GetSavedInstanceEncounterInfo = stubEnc
    AltStableConfig.raidEncounters = nil
end

-- Restored: left installed, these quietly re-enabled the lockout scan in every later section.
GetNumSavedInstances, GetSavedInstanceInfo = stubNumSaved, stubSavedInfo

------------------------------------------------------------
-- 33. Mail with expiry: ScanMail writes syncable mail_ fields
------------------------------------------------------------
WoW.reset(); WoW.now = 100000
local mguid = UnitGUID("player")   -- the stub player's GUID (WoW.player.guid)
AltStableDB = { [mguid] = { guid = mguid, name = "Mailer", lastUpdate = 0 } }
AltStableConfig = { peerWatermarks = {} }

-- ScanMail reads the inbox through the embedded LibMailbox-1.0 (looked up
-- when it runs), which also reads each attachment of a mail with items.
dofile("tests/libmailbox.lua")
local LM = LoadMailbox()
local inbox = {}
local stubInboxNum, stubInboxHeader = GetInboxNumItems, GetInboxHeaderInfo
local stubInboxItem, stubInboxLink = rawget(_G, "GetInboxItem"), rawget(_G, "GetInboxItemLink")
_G.GetInboxNumItems = function() return #inbox end
_G.GetInboxHeaderInfo = function(i)
    local e = inbox[i]
    if not e or e.missing then return end
    -- packageIcon, stationeryIcon, sender, subject, money, CODAmount, daysLeft, itemCount
    return nil, nil, "Sender", "Subj", e.money or 0, 0, e.daysLeft, e.itemCount or 0
end
-- name, itemID, texture, count, quality, canUse, isCurrency: one item per counted slot.
_G.GetInboxItem = function(i, a)
    local e = inbox[i]
    if e and a <= (e.itemCount or 0) then return "Copper Ore", 2770, 134, 1, 1, true, false end
end
_G.GetInboxItemLink = function(i, a)
    local e = inbox[i]
    if e and a <= (e.itemCount or 0) then return "|Hitem:2770::::::::16:1485|h[Copper Ore]|h" end
end

inbox = {
    { daysLeft = 3,  itemCount = 2, money = 0 },      -- items, ~3 days: this is the soonest
    { daysLeft = 10, itemCount = 0, money = 5000 },   -- gold only: still "has stuff"
    { daysLeft = 5,  itemCount = 0, money = 0 },       -- plain letter, nothing to lose: ignored
}
T.ScanMail()
local mrec = AltStableDB[mguid]
eq(mrec.mail_count, 2, "mail: only mails with items or money are counted (plain letter ignored)")
eq(mrec.mail_expiry, math.floor((100000 + 3 * 86400) / 60) * 60, "mail: soonest expiry stored absolute, rounded to the minute")
eq(mrec.mail_money, 5000, "mail: total attached money summed")

eq(mrec.mail_lost, nil, "mail: none deleted at expiry: no mail_lost")

-- Mail that will be DELETED at expiry rather than returned (#517): the
-- client says which (InboxItemCanDelete), counted over the same mails.
WoW.inboxCanDelete = { [2] = true, [3] = true }   -- 2: a returned mail with gold; 3: a plain letter
T.ScanMail()
eq(AltStableDB[mguid].mail_lost, math.floor((100000 + 10 * 86400) / 60) * 60,
   "mail: the soonest mail deleted at expiry, rounded as the soonest expiry is")
eq(AltStableDB[mguid].mail_expiry, math.floor((100000 + 3 * 86400) / 60) * 60,
   "  the soonest of all unchanged")
WoW.inboxCanDelete = { [1] = true, [2] = true }
T.ScanMail()
eq(AltStableDB[mguid].mail_lost, math.floor((100000 + 3 * 86400) / 60) * 60, "  the soonest of those")
WoW.inboxCanDelete = { [3] = true }
T.ScanMail()
eq(AltStableDB[mguid].mail_lost, nil, "  a plain letter deleted at expiry loses nothing: none")
WoW.inboxCanDelete = { [2] = true }
T.ScanMail()
mrec = AltStableDB[mguid]

local mPayload = T.SerializeFullDB(false, 0)
check(mPayload:find("mail_lost:" .. tostring(mrec.mail_lost), 1, true), "mail_lost serializes too")
check(mPayload:find("mail_expiry:" .. tostring(mrec.mail_expiry), 1, true), "mail_ summary serializes into the char record for sync")

-- Reconcile: an emptied mailbox clears the mail_ fields.
inbox = {}
T.ScanMail()
check(AltStableDB[mguid].mail_count == nil and AltStableDB[mguid].mail_expiry == nil,
      "mail: emptying the mailbox clears the mail_ summary")
eq(AltStableDB[mguid].mail_lost, nil, "  mail_lost too")
WoW.inboxCanDelete = {}
-- And with it the "visit the mailbox again" line (#424): two mails, the
-- soonest expired, then a visit that finds the box empty.
do
    local savedCfg = AltStableConfig
    AltStableConfig = { mailAlertsEnabled = true, peerWatermarks = {} }
    AltStableDB[mguid].mail_count, AltStableDB[mguid].mail_expiry = 2, WoW.now - 100
    WoW.chatOut = {}
    T.CheckMailAlerts()
    check(chatHas("Mailer") and chatHas("visit the mailbox again"), "mail (#424): an expired two-mail summary says visit again")
    T.ScanMail()
    WoW.chatOut = {}
    T.CheckMailAlerts()
    check(not chatHas("Mailer"), "  a visit that finds the box empty ends it")
    AltStableConfig = savedCfg
end
-- Mail the game will DELETE at expiry, not return (#517): listed first, in
-- red; checked on its own, so a return already due doesn't hide it; and an
-- alt whose soonest mail is that deletion isn't listed twice.
do
    local savedCfg, savedDB = AltStableConfig, AltStableDB
    AltStableConfig = { mailAlertsEnabled = true, peerWatermarks = {} }
    AltStableDB = {
        a = { guid = "a", name = "Ann", mail_count = 2, mail_expiry = WoW.now + 3 * 86400 + 60,
              mail_lost = WoW.now + 5 * 86400 + 60 },
        b = { guid = "b", name = "Bob", mail_count = 1, mail_expiry = WoW.now + 2 * 86400 + 60,
              mail_lost = WoW.now + 2 * 86400 + 60 },
        c = { guid = "c", name = "Cid", mail_count = 2, mail_expiry = WoW.now - 100,
              mail_lost = WoW.now + 86400 + 60 },
        d = { guid = "d", name = "Dee", mail_count = 1, mail_expiry = WoW.now + 86400 + 60,
              mail_lost = WoW.now + 30 * 86400 },
        -- A return at 12:00:05 and a deletion at 12:00:45, rounded alike.
        f = { guid = "f", name = "Fay", mail_count = 2, mail_expiry = WoW.now + 4 * 86400 + 60,
              mail_lost = WoW.now + 4 * 86400 + 60 },
    }
    local function LineOf(s)
        for i, line in ipairs(WoW.chatOut) do if line:find(s, 1, true) then return i, line end end
    end
    WoW.chatOut = {}
    T.CheckMailAlerts()
    local head, headLine = LineOf("will be deleted")
    local soon = LineOf("Mail expiring soon")
    check(head and soon and head < soon, "mail lost (#517): its heading comes first")
    check(headLine and headLine:find("|cffff2020", 1, true) ~= nil, "  in red")
    local cid, cidLine = LineOf("Cid")
    check(cid and cid < soon and cidLine:find("deleted in 1d", 1, true) ~= nil,
          "  a deletion due tomorrow is listed, though a return is already past due")
    local bob = LineOf("Bob")
    local bobs = 0
    for _, line in ipairs(WoW.chatOut) do if line:find("Bob", 1, true) then bobs = bobs + 1 end end
    check(bob and bob < soon and bobs == 1, "  an alt whose soonest mail is the deletion: once, as deleted")
    local _, bobLine = LineOf("Bob")
    check(bobLine and not bobLine:find("mail", 1, true), "    one mail: no count")
    local _, fayLine = LineOf("Fay")
    local fays = 0
    for _, line in ipairs(WoW.chatOut) do if line:find("Fay", 1, true) then fays = fays + 1 end end
    check(fays == 1 and fayLine:find("deleted in 4d", 1, true) ~= nil,
          "  a return and a deletion due in the same minute: one line (Codex review of #576)")
    check(fayLine and fayLine:find("(the soonest of 2 mail)", 1, true) ~= nil,
          "    with the count, said as the soonest of them all")
    check(fayLine and not fayLine:find("mail, ", 1, true)
          and fayLine:find("deleted in 4d|r", 1, true) ~= nil,
          "    outside the red deletion, not as if every mail were deleted")
    local ann = LineOf("Ann")
    local annLines = 0
    for _, line in ipairs(WoW.chatOut) do if line:find("Ann", 1, true) then annLines = annLines + 1 end end
    eq(annLines, 2, "  an alt with a deletion and an earlier return: both")
    check(chatHas("deleted in 5d") and chatHas("expires in 3d"), "    each with its own time")
    for _, line in ipairs(WoW.chatOut) do
        if line:find("Ann", 1, true) and line:find("deleted", 1, true) then
            check(not line:find("mail", 1, true), "    the count on the return's line alone, not twice")
        end
    end
    local dee, deeLine = LineOf("Dee")
    check(dee and dee > soon and not deeLine:find("deleted", 1, true),
          "  a deletion beyond the alert window: only the return in the window")
    check(chatHas("Cid") and chatHas("visit the mailbox again"), "  and the past-due return still says visit again")

    AltStableDB = { e = { guid = "e", name = "Eve", mail_count = 1, mail_expiry = WoW.now - 100,
                          mail_lost = WoW.now + 86400 + 60 } }
    WoW.chatOut = {}
    T.CheckMailAlerts()
    check(chatHas("Eve") and chatHas("deleted in 1d"), "a deletion alone (nothing else to say) is still said")
    check(not chatHas("Mail expiring soon"), "  with no empty 'expiring soon' heading")
    AltStableConfig, AltStableDB = savedCfg, savedDB
end
-- So does a mailbox of only mail with nothing to lose, or no days left.
inbox = { { daysLeft = 5, itemCount = 2 } }
T.ScanMail()
inbox = { { daysLeft = 5, itemCount = 0, money = 0 }, { daysLeft = 0, itemCount = 1 }, { itemCount = 1 } }
T.ScanMail()
check(AltStableDB[mguid].mail_count == nil and AltStableDB[mguid].mail_money == nil,
      "mail: only a plain letter, zero days, no days: the mail_ summary cleared")
-- One second left still counts, its expiry rounded down (the old rule, exactly).
inbox = { { daysLeft = 1 / 86400, itemCount = 0, money = 7 } }
T.ScanMail()
eq(AltStableDB[mguid].mail_count, 1, "mail: one second left still counts")
eq(AltStableDB[mguid].mail_expiry, math.floor((100000 + 1) / 60) * 60, "  its expiry rounded down to the minute")
eq(AltStableDB[mguid].mail_money, 7, "  and its money")

-- An inbox that can't be read whole writes nothing: not an empty one.
local refreshes, prevRefresh = 0, AltStable.RefreshSheet
AltStable.RefreshSheet = function() refreshes = refreshes + 1 end
inbox = { { daysLeft = 3, itemCount = 1 } }
T.ScanMail()
local held = { AltStableDB[mguid].mail_count, AltStableDB[mguid].mail_expiry, AltStableDB[mguid].mail_money }
local stamp = AltStableDB[mguid].lastUpdate
refreshes = 0
WoW.now = WoW.now + 600
inbox = { { daysLeft = 3, itemCount = 1 }, { missing = true }, { daysLeft = 9, itemCount = 0, money = 1 } }
T.ScanMail()
eq(AltStableDB[mguid].mail_count, held[1], "mail: a header row that didn't come back: the fields stay")
eq(AltStableDB[mguid].mail_expiry, held[2], "  the expiry")
eq(AltStableDB[mguid].mail_money, held[3], "  the money")
eq(AltStableDB[mguid].lastUpdate, stamp, "  lastUpdate untouched")
eq(refreshes, 0, "  no refresh")
-- A newer copy of the library (another addon's) that failed half-way.
local src = assert(io.open(LibMailboxRoot() .. "/LibMailbox.lua", "rb"))
local text = src:read("*a")
src:close()
text = text:gsub('local MAJOR, MINOR = "LibMailbox%-1%.0", (%d+)', function(n)
    return 'local MAJOR, MINOR = "LibMailbox-1.0", ' .. (tonumber(n) + 1)
end):gsub("\nlib%.ready = MINOR", '\nerror("half-loaded")\nlib.ready = MINOR')
check(not pcall(assert(loadstring(text, "=half"))), "mail: a newer LibMailbox copy fails half-way")
check(not LM.Ready(), "  and isn't ready")
inbox = {}
T.ScanMail()
eq(AltStableDB[mguid].mail_count, held[1], "  ScanMail then writes nothing, not even on an empty inbox")
eq(AltStableDB[mguid].lastUpdate, stamp, "  lastUpdate untouched")
eq(refreshes, 0, "  no refresh")
AltStable.RefreshSheet = prevRefresh
GetInboxNumItems, GetInboxHeaderInfo = stubInboxNum, stubInboxHeader
rawset(_G, "GetInboxItem", stubInboxItem)
rawset(_G, "GetInboxItemLink", stubInboxLink)

------------------------------------------------------------
-- 34. Mail alerts: login warning respects window + toggle
------------------------------------------------------------
WoW.reset(); WoW.now = 100000
AltStableDB = {
    ["g-soon"] = { guid = "g-soon", name = "Expiro", class = "MAGE",   mail_expiry = 100000 + 2 * 86400, mail_count = 1 },
    ["g-far"]  = { guid = "g-far",  name = "Patient", class = "PRIEST", mail_expiry = 100000 + 20 * 86400, mail_count = 3 },
    ["g-past"] = { guid = "g-past", name = "Toolate", class = "ROGUE",  mail_expiry = 100000 - 100,          mail_count = 1 },
    ["g-none"] = { guid = "g-none", name = "Empty",   class = "WARLOCK" },
}
AltStableConfig = { mailAlertsEnabled = true }
T.CheckMailAlerts()
check(chatHas("Mail expiring soon"), "mail alerts: header printed when an alt has mail expiring within the window")
check(chatHas("Expiro"), "mail alerts: an alt within the window is listed")
check(not chatHas("Patient"), "mail alerts: an alt outside the window is not listed")
check(not chatHas("Toolate"), "mail alerts: already-expired mail is not listed")

-- Two mails, the soonest past its deadline, the mailbox not visited since
-- (#424): the other may still be waiting, so the alt stays listed - far past
-- the first deadline too (player mail can last 31 days) - until a visit.
WoW.reset(); WoW.now = 100000 + 40 * 86400
local revGuid = UnitGUID("player")
AltStableDB = {
    [revGuid]  = { guid = revGuid, name = "Twomail", class = "MAGE", mail_expiry = 100000 + 86400, mail_count = 2 },
    ["g-soon"] = { guid = "g-soon", name = "Expiro", class = "MAGE", mail_expiry = WoW.now + 86400, mail_count = 1 },
    ["g-past"] = { guid = "g-past", name = "Toolate", class = "ROGUE", mail_expiry = 100000 - 100, mail_count = 1 },
}
AltStableConfig = { mailAlertsEnabled = true }
T.CheckMailAlerts()
check(chatHas("Twomail") and chatHas("visit the mailbox again"),
      "mail alerts (#424): two mails, the soonest expired, no visit since: listed as visit again")
check(not chatHas("Toolate"), "  one mail past its deadline: still not listed")
local revLine, soonLine
for i, l in ipairs(WoW.chatOut) do
    if l:find("Twomail", 1, true) then revLine = i end
    if l:find("Expiro", 1, true) then soonLine = i end
end
check(revLine and soonLine and soonLine < revLine, "  after the dated ones")

-- Same clock and fixture as above, so the only difference is the toggle.
-- Without the pin, every seeded expiry fell outside the window and this passed
-- with the toggle check deleted (again with the #424 fixture's day 40: Codex
-- review of #453).
WoW.reset(); WoW.now = 100000 + 40 * 86400
AltStableConfig = { mailAlertsEnabled = false }
T.CheckMailAlerts()
check(not chatHas("Mail expiring soon"), "mail alerts: disabling the toggle suppresses the warning")

------------------------------------------------------------
-- GET_ITEM_INFO_RECEIVED must reach the Roster audit's pending items
--
-- The handler used to bail on `not AltStable.PendingGearSlots`, a queue that
-- only ever holds LOCAL equipment slots and is nil whenever nothing local is
-- waiting. The audit's own lookups never enter it, so a slot the audit could
-- not read stayed unread and the tab kept its "cannot tell" row all session.
--
-- The queue was the gem audit's, and the gems are gone - which briefly left
-- this branch with no producer at all. Its producer now is the enchant audit's
-- off-hand test: an item id the client has never seen resolves only after the
-- server answers, and this is the event that says it did.
------------------------------------------------------------

local refreshes = 0
local prevRefresh = AltStable.RefreshSheet
AltStable.RefreshSheet = function() refreshes = refreshes + 1 end

AltStable.PendingGearSlots  = nil          -- the case that used to return early
AltStable.PendingAuditItems = { [88888] = true }

onEvent(T.frame, "GET_ITEM_INFO_RECEIVED", 88888, true)
eq(refreshes, 1, "a resolved audit item repaints even with no local gear pending")
eq(AltStable.PendingAuditItems[88888], nil, "the resolved item leaves the pending queue")

-- Unrelated items must not repaint: the queue is the whole point of the filter.
onEvent(T.frame, "GET_ITEM_INFO_RECEIVED", 77777, true)
eq(refreshes, 1, "an item nobody is waiting on triggers no repaint")

-- A failed lookup is not a resolution; the gem stays queued for a later event.
AltStable.PendingAuditItems = { [88888] = true }
onEvent(T.frame, "GET_ITEM_INFO_RECEIVED", 88888, false)
eq(refreshes, 1, "a failed cache event does not repaint")
check(AltStable.PendingAuditItems[88888], "a failed cache event leaves the item queued")

AltStable.RefreshSheet = prevRefresh
AltStable.PendingAuditItems = nil

------------------------------------------------------------
-- The cache retry re-reads the enchant's words (#94)
--
-- The tooltip can come back without its lines while the item is uncached, so
-- the retry that fixes the item level also re-reads the words - but only for
-- the logged-in character, because the read is off "player".
------------------------------------------------------------

do
    local me = UnitGUID("player")
    local link = "|Hitem:88001:41::::::::|h[Gown]|h"
    WoW.items[88001] = { name = "Gown", quality = 2, ilvl = 20, itemType = "Armor", subType = "Cloth" }
    local realReread = AltStable.RereadEnchantText
    local asked = {}
    AltStable.RereadEnchantText = function(key) asked[#asked + 1] = key; return "Stamina +2" end

    AltStableDB = { [me] = { guid = me, gearlink_chest = link, gearid_chest = 88001, gearench_chest = "" } }
    AltStable.PendingGearSlots = { chest = { link = link, guid = me } }
    onEvent(T.frame, "GET_ITEM_INFO_RECEIVED", 88001, true)
    eq(AltStableDB[me].gearench_chest, "Stamina +2", "the retry fills in the words")

    -- Someone else's record: the read is off "player", so it would be the
    -- wrong character's enchant.
    asked = {}
    AltStableDB = { other = { guid = "other", gearlink_chest = link, gearid_chest = 88001, gearench_chest = "" } }
    AltStable.PendingGearSlots = { chest = { link = link, guid = "other" } }
    onEvent(T.frame, "GET_ITEM_INFO_RECEIVED", 88001, true)
    eq(#asked, 0, "  but never for a character who is not logged in")
    eq(AltStableDB.other.gearench_chest, "", "  whose words stay as they were")

    -- Cannot say (nil): the field is left as it was.
    AltStable.RereadEnchantText = function() return nil end
    AltStableDB = { [me] = { guid = me, gearlink_chest = link, gearid_chest = 88001, gearench_chest = "" } }
    AltStable.PendingGearSlots = { chest = { link = link, guid = me } }
    onEvent(T.frame, "GET_ITEM_INFO_RECEIVED", 88001, true)
    eq(AltStableDB[me].gearench_chest, "", "  and a read that cannot say writes nothing")

    AltStable.RereadEnchantText = realReread
    AltStable.PendingGearSlots = nil
    AltStableDB = {}
end

------------------------------------------------------------
-- Summary
------------------------------------------------------------

------------------------------------------------------------
-- A secret value never reaches the wire
------------------------------------------------------------
-- tostring on one throws, so a single secret field would take the whole sync
-- with it. The scanner keeps them out of the database; this is the boundary
-- refusing one that arrived some other way.
WoW.reset()
local secretRec = { guid = "Player-Secret-1", name = "Secretive", class = "WARLOCK",
                    level = 7, lastUpdate = 1, stat_str = WoW.secret(10), stat_hp = 163 }
local okSer, secretWire = pcall(T.SerializeChar, secretRec)
check(okSer, "serializing a record holding a secret does not throw: " .. tostring(secretWire))
if okSer then
    check(not secretWire:find("stat_str"), "  the secret field is left out")
    check(secretWire:find("stat_hp:163", 1, true) ~= nil, "  and the plain fields still go")
end

-- On a build with no issecretvalue, the fallback is arithmetic - and "Thrall"
-- + 0 throws. Calling that secret dropped every name, class and realm from the
-- wire, guid included, so the record arrived unparseable: sync as a silent
-- no-op. The identity fields must survive the fallback.
do
    local realPredicate = issecretvalue
    issecretvalue = nil
    dofile("Compat.lua")
    local rec = { guid = "Player-Str-1", name = "Thrall", class = "SHAMAN",
                  realm = "Classic Beta PvP", level = 7, money = 1234, lastUpdate = 1 }
    local wire = T.SerializeChar(rec)
    for _, field in ipairs({ "guid:Player-Str-1", "name:Thrall", "class:SHAMAN",
                             "realm:Classic Beta PvP", "level:7", "money:1234" }) do
        check(wire:find(field, 1, true) ~= nil, "without the predicate, " .. field .. " still syncs")
    end
    local back = T.DeserializeChar(wire)
    check(back ~= nil and back.guid == "Player-Str-1", "  and the record parses at the other end")
    issecretvalue = realPredicate
    dofile("Compat.lua")
end

-- A value that became UNREADABLE has to propagate. It is stored as nil and
-- omitted from the wire, so a merge that applies "only the keys present" keeps
-- the last number it saw and goes on summing it as current.
WoW.reset()
AltStableDB = { ["Player-Was-1"] = { guid = "Player-Was-1", name = "Rich", class = "ROGUE",
                                      level = 60, money = 12345, stat_str = 50,
                                      stat_hp = 3000, lastUpdate = 100 } }
T.DeserializeFullDB(T.SerializeChar(
    -- The same character, rescanned where money and the stats are unreadable:
    -- the fields are simply absent.
    { guid = "Player-Was-1", name = "Rich", class = "ROGUE", level = 60, lastUpdate = 200 }
) .. "\n" .. T.CHAR_SEP, "Peer")
local was = AltStableDB["Player-Was-1"]
eq(was.lastUpdate, 200, "the newer record is accepted")
eq(was.money, nil, "  money that went unreadable is cleared, not left showing as current")
eq(was.stat_str, nil, "  and so is a stat")
eq(was.stat_hp, nil, "  every stat, not just the one")
eq(was.name, "Rich", "  while identity is untouched")

-- ...and a record that still HAS the values restores them.
T.DeserializeFullDB(T.SerializeChar(
    { guid = "Player-Was-1", name = "Rich", class = "ROGUE", level = 60,
      money = 999, stat_str = 51, lastUpdate = 300 }
) .. "\n" .. T.CHAR_SEP, "Peer")
eq(AltStableDB["Player-Was-1"].money, 999, "a readable amount arrives normally")
eq(AltStableDB["Player-Was-1"].stat_str, 51, "  and so do the stats")

------------------------------------------------------------
-- Secret values in the live event handlers
------------------------------------------------------------
-- PLAYER_MONEY and the XP events fire constantly during play, so a secret read
-- there errors on every loot and every XP tick - and PLAYER_MONEY refreshes the
-- sheet, which sums money across characters.
WoW.reset()
local liveGuid = UnitGUID("player")
AltStableDB = { [liveGuid] = { guid = liveGuid, name = "Live", class = "MAGE", money = 500,
                               restPercent = 40, restTimestamp = WoW.now, lastUpdate = 1 } }
local realMoney = GetMoney
GetMoney = function() return WoW.secret(99) end
local okMoney = pcall(onEvent, T.frame, "PLAYER_MONEY")
check(okMoney, "a secret from GetMoney does not throw on PLAYER_MONEY")
eq(AltStableDB[liveGuid].money, 500, "  and the known amount is kept, not replaced by a secret")
GetMoney = function() return 750 end
onEvent(T.frame, "PLAYER_MONEY")
eq(AltStableDB[liveGuid].money, 750, "  a readable amount still updates")
GetMoney = realMoney

local realExh = GetXPExhaustion
GetXPExhaustion = function() return WoW.secret(120) end
WoW.xpMax, WoW.level = 400, 20
WoW.xp = 100
local okXP = pcall(onEvent, T.frame, "PLAYER_XP_UPDATE")
check(okXP, "a secret from GetXPExhaustion does not throw on an XP tick")
eq(AltStableDB[liveGuid].restPercent, 40, "  and the stored rested % is kept")
eq(AltStableDB[liveGuid].xpPercent, 25, "  but the XP % is written (#425)")
GetXPExhaustion = realExh
WoW.reset()

-- Not rested (a plain nil) on an XP tick is written at once (#425), even
-- right after a 40% snapshot: a logout next must not keep the old bonus.
WoW.reset()
AltStableDB = { [liveGuid] = { guid = liveGuid, name = "Live", class = "MAGE", restPercent = 40, restXP = 160,
                               xpPercent = 5, restTimestamp = WoW.now, lastUpdate = 1 } }
WoW.level, WoW.xp, WoW.xpMax, WoW.restXP = 20, 100, 400, nil
onEvent(T.frame, "PLAYER_XP_UPDATE")
onEvent(T.frame, "PLAYER_LOGOUT")
eq(AltStableDB[liveGuid].restXP, 0, "#425: not rested on an XP tick: the amount is 0 at once")
eq(AltStableDB[liveGuid].restPercent, 0, "  and the %, also with a logout straight after")
eq(AltStableDB[liveGuid].xpPercent, 25, "  and the XP % is written")
WoW.restXP, WoW.xp = 100, 200
onEvent(T.frame, "PLAYER_XP_UPDATE")
eq(AltStableDB[liveGuid].xpPercent, 50, "with a rested bonus, the XP % is written too")
eq(AltStableDB[liveGuid].restPercent, 25, "  and the bonus")

-- A change rides the next delta and redraws the open sheet (Codex review of
-- #456); the same values again do neither.
do
    local c = AltStableDB[liveGuid]
    local refreshes, realRefresh = 0, AltStable.RefreshSheet
    AltStable.RefreshSheet = function() refreshes = refreshes + 1 end
    c.lastUpdate = 1
    local mark = WoW.now
    WoW.now = WoW.now + 10
    check(not T.SerializeFullDB(false, mark):find(liveGuid, 1, true), "  (a delta from before holds no XP change yet)")
    WoW.xp = 300
    onEvent(T.frame, "PLAYER_XP_UPDATE")
    eq(c.xpPercent, 75, "an XP gain on a played character")
    check(c.lastUpdate > mark, "  touches the record")
    check(T.SerializeFullDB(false, mark):find(liveGuid, 1, true) ~= nil, "  so a delta request before logout carries it")
    eq(refreshes, 1, "  and the open sheet is redrawn")
    c.lastUpdate = 1
    onEvent(T.frame, "PLAYER_XP_UPDATE")
    eq(c.lastUpdate, 1, "the same values again touch nothing")
    eq(refreshes, 1, "  and redraw nothing")
    -- Only the rested bonus spent, XP unchanged.
    WoW.restXP = 0
    WoW.now = WoW.now + 10
    onEvent(T.frame, "PLAYER_XP_UPDATE")
    eq(c.restPercent, 0, "the bonus spent")
    check(c.lastUpdate > 1, "  touches the record too")
    eq(refreshes, 2, "  and redraws")
    -- A secret rested read: the XP % alone still counts.
    local realExh2 = GetXPExhaustion
    GetXPExhaustion = function() return WoW.secret(120) end
    c.lastUpdate = 1
    WoW.xp = 340
    onEvent(T.frame, "PLAYER_XP_UPDATE")
    eq(c.xpPercent, 85, "a secret rested read: the XP % still moves")
    check(c.lastUpdate > 1, "  and touches the record")
    eq(refreshes, 3, "  and redraws")
    GetXPExhaustion = realExh2
    AltStable.RefreshSheet = realRefresh
end
WoW.reset()

------------------------------------------------------------
-- Bag space (#346)
------------------------------------------------------------
-- Flat fields: they ride the wire, and an accepted record without them (an
-- older peer's) clears the ones held.
WoW.reset()
do
    local rec = { guid = "Player-Bag-1", name = "Bags", class = "MAGE", level = 30, lastUpdate = 100,
                  bags_slots = 28, bags_free = 20, bag_0 = "0,16,0", bag_1 = "4245,6,0",
                  bank_tabs = 2, bank_slots = 96, bank_free = 95, bank_at = 90, bank_bag_7 = "4245,6,0" }
    local got = T.DeserializeChar(T.SerializeChar(rec))
    eq(got.bags_free, 20, "the free bag slots ride the wire")
    eq(got.bag_1, "4245,6,0", "  each bag as its text")
    eq(got.bank_tabs, 2, "  and the bank")
    eq(got.bank_at, 90, "  with the time it was seen")
    eq(got.bank_bag_7, "4245,6,0", "  and its bags (#758)")

    AltStableDB = { ["Player-Bag-1"] = rec }
    T.DeserializeFullDB(T.SerializeChar(
        { guid = "Player-Bag-1", name = "Bags", class = "MAGE", level = 30, lastUpdate = 200 }
    ) .. "\n" .. T.CHAR_SEP, "Peer")
    local c = AltStableDB["Player-Bag-1"]
    eq(c.lastUpdate, 200, "a newer record without bag space is accepted")
    eq(c.bags_free, nil, "  and the old free slots don't linger")
    eq(c.bag_1, nil, "  nor the bags")
    eq(c.bank_tabs, nil, "  nor the bank")
    eq(c.bank_bag_7, nil, "  nor its bags")
end
WoW.reset()

------------------------------------------------------------
-- Merchant's Favor (#270)
------------------------------------------------------------
-- Read on CURRENCY_DISPLAY_UPDATE like money on PLAYER_MONEY, synced like any
-- field, and cleared when an accepted record no longer carries it.
WoW.reset()
do
    check(T.frame:IsEventRegistered("CURRENCY_DISPLAY_UPDATE"), "the core listens for currency updates")
    local guid = UnitGUID("player")
    AltStableDB = { [guid] = { guid = guid, name = "Live", class = "MAGE", favor = 5, lastUpdate = 1 } }
    WoW.currencies[3402] = 9
    onEvent(T.frame, "CURRENCY_DISPLAY_UPDATE", 3402)
    eq(AltStableDB[guid].favor, 9, "a Favor change is read at once")
    WoW.currencies[3402] = 11
    onEvent(T.frame, "CURRENCY_DISPLAY_UPDATE", 1792)
    eq(AltStableDB[guid].favor, 9, "  another currency's update leaves it alone")
    onEvent(T.frame, "CURRENCY_DISPLAY_UPDATE")
    eq(AltStableDB[guid].favor, 11, "  a full refresh (no currency) reads it")
    WoW.currencies[3402] = WoW.secret(3)
    check(pcall(onEvent, T.frame, "CURRENCY_DISPLAY_UPDATE", 3402), "  a secret amount does not throw")
    eq(AltStableDB[guid].favor, 11, "  and keeps the known amount")

    -- A change reaches a peer through a DELTA reply, which selects characters
    -- by lastUpdate: a peer whose watermark is past this character's last scan
    -- must still get the new balance.
    AltStableDB[guid].lastUpdate = WoW.now - 500
    local watermark = WoW.now - 100
    check(not T.SerializeFullDB(false, watermark):find("favor:", 1, true),
          "a character older than the watermark is not in the delta")
    WoW.currencies[3402] = 4
    onEvent(T.frame, "CURRENCY_DISPLAY_UPDATE", 3402)
    check(T.SerializeFullDB(false, watermark):find("favor:4", 1, true) ~= nil,
          "  until its Favor changes: then the delta carries the new balance")

    local wire = T.SerializeChar({ guid = "Player-Fav-2", name = "Fav", class = "MAGE", level = 30,
                                   favor = 17, lastUpdate = 100 })
    check(wire:find("favor:17", 1, true) ~= nil, "Favor rides the wire")
    eq(T.DeserializeChar(wire).favor, 17, "  and arrives as a number")

    AltStableDB = { ["Player-Fav-2"] = { guid = "Player-Fav-2", name = "Fav", class = "MAGE",
                                         level = 30, favor = 17, lastUpdate = 100 } }
    T.DeserializeFullDB(T.SerializeChar(
        { guid = "Player-Fav-2", name = "Fav", class = "MAGE", level = 30, lastUpdate = 200 }
    ) .. "\n" .. T.CHAR_SEP, "Peer")
    eq(AltStableDB["Player-Fav-2"].lastUpdate, 200, "a newer record without Favor is accepted")
    eq(AltStableDB["Player-Fav-2"].favor, nil, "  and the old amount doesn't linger")
end
WoW.reset()

------------------------------------------------------------
-- Hearthstone (#371)
------------------------------------------------------------
-- Read on HEARTHSTONE_BOUND, stamped so a delta carries it, synced as text,
-- and cleared when an accepted record no longer carries it.
WoW.reset()
do
    check(T.frame:IsEventRegistered("HEARTHSTONE_BOUND"), "the core listens for the hearthstone being set")
    local guid = UnitGUID("player")
    AltStableDB = { [guid] = { guid = guid, name = "Live", class = "MAGE", bind = "Old Inn",
                               lastUpdate = WoW.now - 500 } }
    local watermark = WoW.now - 100
    check(not T.SerializeFullDB(false, watermark):find("bind:", 1, true),
          "a character older than the watermark is not in the delta")
    WoW.bindLocation = "Bloodhoof Village"
    onEvent(T.frame, "HEARTHSTONE_BOUND")
    eq(AltStableDB[guid].bind, "Bloodhoof Village", "a new hearth is read at once")
    check(T.SerializeFullDB(false, watermark):find("bind:Bloodhoof Village", 1, true) ~= nil,
          "  and the delta carries it")
    WoW.bindLocation = nil
    onEvent(T.frame, "HEARTHSTONE_BOUND")
    eq(AltStableDB[guid].bind, "Bloodhoof Village", "  an empty answer keeps the known inn")

    local wire = T.SerializeChar({ guid = "Player-Hs-2", name = "Hs", class = "MAGE", level = 30,
                                   bind = "Gallows' End Tavern", lastUpdate = 100 })
    check(wire:find("bind:Gallows' End Tavern", 1, true) ~= nil, "the inn rides the wire")
    eq(T.DeserializeChar(wire).bind, "Gallows' End Tavern", "  and arrives as text")

    AltStableDB = { ["Player-Hs-2"] = { guid = "Player-Hs-2", name = "Hs", class = "MAGE",
                                        level = 30, bind = "Gallows' End Tavern", lastUpdate = 100 } }
    T.DeserializeFullDB(T.SerializeChar(
        { guid = "Player-Hs-2", name = "Hs", class = "MAGE", level = 30, lastUpdate = 200 }
    ) .. "\n" .. T.CHAR_SEP, "Peer")
    eq(AltStableDB["Player-Hs-2"].lastUpdate, 200, "a newer record without the inn is accepted")
    eq(AltStableDB["Player-Hs-2"].bind, nil, "  and the old inn doesn't linger")
end
WoW.reset()

-- Time played (#378): rides the wire as numbers, and an accepted record
-- without it leaves it unknown, never the last number seen.
do
    local wire = T.SerializeChar({ guid = "Player-Pl-2", name = "Pl", class = "MAGE", level = 30,
                                   played = 90061, playedLevel = 3601, lastUpdate = 100 })
    local back = T.DeserializeChar(wire)
    eq(back.played, 90061, "the time played rides the wire as a number")
    eq(back.playedLevel, 3601, "  and the time at the level")
    AltStableDB = { ["Player-Pl-2"] = { guid = "Player-Pl-2", name = "Pl", class = "MAGE", level = 30,
                                        played = 90061, playedLevel = 3601, lastUpdate = 100 } }
    T.DeserializeFullDB(T.SerializeChar(
        { guid = "Player-Pl-2", name = "Pl", class = "MAGE", level = 30, lastUpdate = 200 }
    ) .. "\n" .. T.CHAR_SEP, "Peer")
    eq(AltStableDB["Player-Pl-2"].lastUpdate, 200, "a newer record without it is accepted")
    eq(AltStableDB["Player-Pl-2"].played, nil, "  and the old time played doesn't linger")
    eq(AltStableDB["Player-Pl-2"].playedLevel, nil, "  nor the level's")
end
WoW.reset()

-- Lockpicking and Comprehension (#565): ride the wire as numbers, zeros
-- included, and a newer record from an older client, which has neither,
-- leaves them unknown rather than the rank held here (Codex review of #570).
do
    local wire = T.SerializeChar({ guid = "Player-Lp-2", name = "Lp", class = "ROGUE", level = 30,
                                   lockpicking = 40, lockpickingMax = 70, comprehension = 0,
                                   comprehensionMax = 0, lastUpdate = 100 })
    local back = T.DeserializeChar(wire)
    eq(back.lockpicking, 40, "Lockpicking rides the wire as a number")
    eq(back.lockpickingMax, 70, "  and its max")
    eq(back.comprehension, 0, "  a zero too")
    AltStableDB = { ["Player-Lp-2"] = { guid = "Player-Lp-2", name = "Lp", class = "ROGUE", level = 30,
                                        lockpicking = 40, lockpickingMax = 70, comprehension = 7,
                                        comprehensionMax = 45, lastUpdate = 100 } }
    T.DeserializeFullDB(T.SerializeChar(
        { guid = "Player-Lp-2", name = "Lp", class = "ROGUE", level = 30, lastUpdate = 200 }
    ) .. "\n" .. T.CHAR_SEP, "Peer")
    local got = AltStableDB["Player-Lp-2"]
    eq(got.lastUpdate, 200, "a newer record without them is accepted")
    eq(got.lockpicking, nil, "  and the old Lockpicking doesn't linger")
    eq(got.lockpickingMax, nil, "  nor its max")
    eq(got.comprehension, nil, "  nor Comprehension")
    eq(got.comprehensionMax, nil, "  nor its max")
end
WoW.reset()

-- Durability, location, guild rank, mail lost (#508, #395, #515, #517): they
-- ride the wire; the names stay text, all digits or not; an accepted record
-- without them leaves them unknown, never the last value seen.
do
    local full = { guid = "Player-Sf-2", name = "Sf", class = "MAGE", level = 30, lastUpdate = 100,
                   durMin = 60, dur_head = 97, dur_chest = 60,
                   zone = "Tirisfal Glades", subzone = "Gallows' End Tavern",
                   guild = "1337", guildRank = "007", guildRankIndex = 3, mail_lost = 999960 }
    local back = T.DeserializeChar(T.SerializeChar(full))
    eq(back.durMin, 60, "the lowest durability rides the wire as a number")
    eq(back.dur_head, 97, "  each slot below 100 too")
    eq(back.zone, "Tirisfal Glades", "the zone arrives")
    eq(back.subzone, "Gallows' End Tavern", "  the subzone, apostrophe and all")
    eq(back.guildRank, "007", "a rank named in digits stays text")
    eq(back.guild, "1337", "  so does a guild named in digits")
    eq(back.guildRankIndex, 3, "the rank's index is a number")
    eq(back.mail_lost, 999960, "the soonest mail lost rides the wire")
    local digits = T.DeserializeChar(T.SerializeChar({ guid = "Player-Sf-3", name = "Sf", class = "MAGE",
                                                       zone = "42", subzone = "7", lastUpdate = 1 }))
    eq(digits.zone, "42", "  zones stay text too")
    eq(digits.subzone, "7", "  and subzones")

    local old = {}
    for k, v in pairs(full) do old[k] = v end
    AltStableDB = { ["Player-Sf-2"] = old }
    T.DeserializeFullDB(T.SerializeChar(
        { guid = "Player-Sf-2", name = "Sf", class = "MAGE", level = 30, lastUpdate = 200 }
    ) .. "\n" .. T.CHAR_SEP, "Peer")
    local now = AltStableDB["Player-Sf-2"]
    eq(now.lastUpdate, 200, "a newer record without them is accepted")
    for _, k in ipairs({ "durMin", "dur_head", "dur_chest", "zone", "subzone",
                         "guildRank", "guildRankIndex", "mail_lost" }) do
        eq(now[k], nil, "  " .. k .. " doesn't linger")
    end
    eq(now.guild, "1337", "  the guild, an identity field, stays until a record says otherwise")
end
WoW.reset()

-- The flight points known (#601): read at a flight master, sticky, synced as
-- text, and cleared when an accepted record no longer carries them.
WoW.reset()
do
    dofile("tests/libtaxitime.lua")
    LoadTaxiTime()
    local S = Enum and Enum.FlightPathState
    local CUR, REACH, UNREACH = S and S.Current or 0, S and S.Reachable or 1, S and S.Unreachable or 2
    check(T.frame:IsEventRegistered("TAXIMAP_OPENED"), "the core listens for a flight master's map")
    local guid = UnitGUID("player")
    AltStableDB = { [guid] = { guid = guid, name = "Live", class = "DRUID", faction = "Alliance",
                               lastUpdate = WoW.now - 500 } }
    local open, mapNodes = 1464, nil
    local saved = { C_TaxiMap = rawget(_G, "C_TaxiMap"), GetTaxiMapID = rawget(_G, "GetTaxiMapID") }
    C_TaxiMap = { GetAllTaxiNodes = function(map) return map == open and mapNodes or {} end }
    GetTaxiMapID = function() return open end

    -- Rut'theran: here, Auberdine reachable, Astranaar not, a zzOLD node here.
    mapNodes = { { nodeID = 27, state = CUR }, { nodeID = 26, state = REACH },
                 { nodeID = 28, state = UNREACH }, { nodeID = 3208, state = REACH } }
    local watermark = WoW.now - 100
    onEvent(T.frame, "TAXIMAP_OPENED")
    local c = AltStableDB[guid]
    eq(c.taxi, "26,27", "at a flight master, the ones here and reachable are known")
    eq(c.taxiRead, "1", "  its continent read")
    check(c.lastUpdate >= watermark, "  stamped")
    check(T.SerializeFullDB(false, watermark):find("taxi:26,27", 1, true) ~= nil, "  and the delta carries it")

    -- Later at Auberdine with Rut'theran unreachable: it stays known.
    c.lastUpdate = WoW.now - 500
    mapNodes = { { nodeID = 26, state = CUR }, { nodeID = 27, state = UNREACH }, { nodeID = 28, state = REACH } }
    onEvent(T.frame, "TAXIMAP_OPENED")
    eq(c.taxi, "26,27,28", "known stays known; Astranaar added")
    -- The same map again: nothing changed, no stamp.
    onEvent(T.frame, "TAXIMAP_OPENED")
    eq(c.lastUpdate, WoW.now, "  (stamped by the change)")
    c.lastUpdate = WoW.now - 500
    onEvent(T.frame, "TAXIMAP_OPENED")
    eq(c.lastUpdate, WoW.now - 500, "the same map again changes nothing, stamps nothing")

    -- The Eastern Kingdoms: Stormwind here.
    open = 1455
    mapNodes = { { nodeID = 2, state = CUR }, { nodeID = 4, state = UNREACH } }
    onEvent(T.frame, "TAXIMAP_OPENED")
    eq(c.taxi, "2,26,27,28", "a second continent adds its own")
    eq(c.taxiRead, "0,1", "  and is read too")

    -- No map open (the call answers nothing): nothing changes.
    mapNodes = nil
    onEvent(T.frame, "TAXIMAP_OPENED")
    eq(c.taxi, "2,26,27,28", "no answer: the known stay")
    GetTaxiMapID = function() error("no map") end
    onEvent(T.frame, "TAXIMAP_OPENED")
    eq(c.taxi, "2,26,27,28", "  nor when the map can't be read")
    rawset(_G, "C_TaxiMap", saved.C_TaxiMap); rawset(_G, "GetTaxiMapID", saved.GetTaxiMapID)

    -- The wire: text, a lone ID included.
    local wire = T.SerializeChar({ guid = "Player-Tx-2", name = "Tx", class = "MAGE", level = 30,
                                   taxi = "2,26", taxiRead = "0", lastUpdate = 100 })
    local back = T.DeserializeChar(wire)
    eq(back.taxi, "2,26", "the known points ride the wire")
    eq(back.taxiRead, "0", "  the continents read arrive as text, a lone one too")
    eq(T.DeserializeChar(T.SerializeChar({ guid = "Player-Tx-3", name = "Tx", taxi = "27", lastUpdate = 1 })).taxi,
       "27", "  a lone known point stays text")

    AltStableDB = { ["Player-Tx-2"] = { guid = "Player-Tx-2", name = "Tx", class = "MAGE", level = 30,
                                        taxi = "2,26", taxiRead = "0", lastUpdate = 100 } }
    T.DeserializeFullDB(T.SerializeChar(
        { guid = "Player-Tx-2", name = "Tx", class = "MAGE", level = 30, lastUpdate = 200 }
    ) .. "\n" .. T.CHAR_SEP, "Peer")
    eq(AltStableDB["Player-Tx-2"].lastUpdate, 200, "a newer record without them is accepted")
    eq(AltStableDB["Player-Tx-2"].taxi, nil, "  and the old points don't linger")
    eq(AltStableDB["Player-Tx-2"].taxiRead, nil, "  nor the continents read")
end
WoW.reset()

------------------------------------------------------------
-- Retired fields (#8)
------------------------------------------------------------
-- Nothing reads them any more. Stored records still hold them, so they must
-- not be sent, must be dropped if an older peer sends them, and are purged
-- from the database at login. Every key in the real list is checked.
WoW.reset()
local function oldRecord()
    -- A pre-upgrade record: what the old scanner wrote, rating-derived stats included.
    local r = { guid = "Player-Ret-1", name = "Old", level = 20, lastUpdate = 1,
                prof_Tailoring = 80, stat_str = 40 }
    for k in pairs(T.RETIRED_FIELDS) do r[k] = 7 end
    return r
end
local retiredCount = 0
for _ in pairs(T.RETIRED_FIELDS) do retiredCount = retiredCount + 1 end
check(retiredCount >= 8, "the retired list is exposed and populated")
for _, k in ipairs({ "stat_haste", "stat_resilience",
                     "prof_Jewelcrafting", "profmax_Jewelcrafting", "spec", "specIcon",
                     -- the armory pipeline's screenshot marker; nothing reads it (#89)
                     "refshot_ts" }) do
    check(T.RETIRED_FIELDS[k], k .. " is retired")
end

-- stat_crit is NOT on the list, and the pair is asserted together because the
-- note on the list itself makes the difference between them the whole point:
-- retire a field until something verified produces it, then release it.
--
-- GetCritChance has a verified producer - observed on 1.60.1.70009 reporting
-- 1.66% for a level 18 gnome warlock - so the field is live and rides the wire.
-- Both are off the list now, and both for the same stated reason: a
-- build-verified producer. GetCritChance reported 1.66% on a level 18 gnome
-- warlock; GetHitModifier printed 0 rather than ABSENT or nil, which is a
-- working function giving a real answer for a character with no +hit gear.
--
-- Asserted as a PAIR because the failure was treating them as interchangeable in
-- the other direction: one was released while the other kept a producer writing
-- a field login purged. The rule is per-field evidence, not a category.
check(not T.RETIRED_FIELDS.stat_crit,
      "stat_crit is NOT retired - it has a verified producer")
check(not T.RETIRED_FIELDS.stat_hitpct,
      "  nor is stat_hitpct, measured at 0 rather than ABSENT")
local liveStats = T.SerializeChar({ guid = "g", name = "n", level = 20,
                                    lastUpdate = 1, stat_crit = 1.66,
                                    stat_hitpct = 2 })
check(liveStats:find("stat_crit:1.66", 1, true) ~= nil, "  so crit rides the wire")
check(liveStats:find("stat_hitpct:2", 1, true) ~= nil, "  and bonus hit does too")
-- The TBC reputation slugs (#8): standings are rep_<factionID> now.
for _, k in ipairs({ "aldor", "scryer", "thrallmar", "honorhold", "violeteye", "shatteredsun" }) do
    check(T.RETIRED_FIELDS[k], "TBC reputation field " .. k .. " is retired")
end

local wire = T.SerializeChar(oldRecord())
local wireLines = {}
for line in (wire .. "\n"):gmatch("([^\n]*)\n") do wireLines[#wireLines + 1] = line end
for k in pairs(T.RETIRED_FIELDS) do
    local sent = false
    for _, line in ipairs(wireLines) do
        if line:sub(1, #k + 1) == k .. ":" then sent = true end
    end
    check(not sent, "retired field " .. k .. " is never sent")
end
check(wire:find("prof_Tailoring:80", 1, true) ~= nil, "  a live profession still is")
check(wire:find("stat_str:40", 1, true) ~= nil, "  and a live stat still is")

local incoming = { "guid:Player-Ret-1", "level:20" }
for k in pairs(T.RETIRED_FIELDS) do incoming[#incoming + 1] = k .. ":7" end
local got = T.DeserializeChar(table.concat(incoming, "\n"))
for k in pairs(T.RETIRED_FIELDS) do
    eq(got and got[k], nil, "retired field " .. k .. " from an older peer is dropped")
end
eq(got and got.level, 20, "  the rest of the record is kept")

-- The purge runs at PLAYER_LOGIN - through the real handler, not just the
-- function. The rest of login needs more client than the stubs model, so it
-- runs under pcall; the purge comes first and is what is checked.
local stored = oldRecord()
AltStableDB = { ["Player-Ret-1"] = stored }
pcall(onEvent, T.frame, "PLAYER_LOGIN")
for k in pairs(T.RETIRED_FIELDS) do
    eq(stored[k], nil, "login purges stored " .. k)
end
eq(stored.prof_Tailoring, 80, "  and leaves the rest")
eq(stored.stat_str, 40, "  including the live stats")
WoW.reset()

------------------------------------------------------------
-- Live rested-XP updates (#6)
------------------------------------------------------------
-- UnitXPMax can be 0 (Retail returns 0 at the cap); `or 1` never caught it.
-- Below the cap that is a bad read: the last snapshot stands, rather than a
-- 1-XP level making it 10000%.
WoW.reset()
local xpGuid = UnitGUID("player")
AltStableDB = { [xpGuid] = { guid = xpGuid, restPercent = 40, xpMax = 400, restTimestamp = 0 } }
WoW.level, WoW.xpMax, WoW.restXP = 59, 0, 100
onEvent(T.frame, "PLAYER_XP_UPDATE")
eq(AltStableDB[xpGuid].restPercent, 40, "below the cap, a zero maximum keeps the last rested %")
eq(AltStableDB[xpGuid].xpMax, 400, "  and the last maximum")
eq(AltStableDB[xpGuid].restTimestamp, 0, "  and the snapshot time")
WoW.level = 60
onEvent(T.frame, "PLAYER_XP_UPDATE")
eq(AltStableDB[xpGuid].restPercent, 0, "at the cap, a zero maximum means no rested XP")

-- The transient-zero guard applies below the cap only. At 60 - the cap here -
-- a zero is real, not a loading-screen read, and must be stored.
WoW.reset()
AltStableDB = { [xpGuid] = { guid = xpGuid, restPercent = 40, restTimestamp = WoW.now } }
WoW.level, WoW.xpMax, WoW.restXP = 60, 0, 0
onEvent(T.frame, "PLAYER_XP_UPDATE")
eq(AltStableDB[xpGuid].restPercent, 0, "at the level cap a zero rested read is stored, not held back")
WoW.level = 59
AltStableDB = { [xpGuid] = { guid = xpGuid, restPercent = 40, restTimestamp = WoW.now } }
WoW.xpMax = 400
onEvent(T.frame, "PLAYER_XP_UPDATE")
eq(AltStableDB[xpGuid].restPercent, 40, "  below it, a sudden zero is still treated as transient")

------------------------------------------------------------
-- Forgetting a character that no longer exists (#65)
------------------------------------------------------------
-- Deleting the record is the easy half and not the useful one: a peer still
-- holds it and re-sends it on the next sync, so without a tombstone the
-- character is back within seconds. Through 1.60.1.69977 this never came up
-- because nothing survived a restart (#23); now records persist and only
-- accumulate.

do
    WoW.reset()
    AltStableConfig = { peerWatermarks = {} }
    AltStableDB = {
        ["Player-Gone-1"] = { guid = "Player-Gone-1", name = "Ghost", class = "PRIEST",
                              level = 12, lastUpdate = 1000 },
        ["Player-Here-1"] = { guid = "Player-Here-1", name = "Present", class = "MAGE",
                              level = 60, lastUpdate = 1000 },
    }

    local ok, name = AltStable.ForgetCharacter("Player-Gone-1")
    check(ok, "forgetting a character reports success")
    eq(name, "Ghost", "  and gives back the name, for the message")
    eq(AltStableDB["Player-Gone-1"], nil, "  the record is gone")
    check(AltStableDB["Player-Here-1"] ~= nil, "  and nobody else is touched")
    check(AltStable.IsCharacterForgotten("Player-Gone-1"), "  a tombstone is left")

    local missing, why = AltStable.ForgetCharacter("Player-Nope-9")
    eq(missing, false, "forgetting a character we do not have fails")
    check(type(why) == "string" and why ~= "", "  with something to print")

    -- Not the one you are standing on. The next scan rewrites the record
    -- seconds later, so it would look broken rather than destructive - and the
    -- tombstone would then be fighting our own scanner.
    local me = WoW.player.guid
    AltStableDB[me] = { guid = me, name = "Myself", class = "DRUID", level = 20,
                        lastUpdate = 1000, scannedHere = true }
    local refused, reason = AltStable.ForgetCharacter(me)
    eq(refused, false, "the character you are playing cannot be forgotten")
    check(type(reason) == "string" and reason:find("playing", 1, true) ~= nil,
          "  and the reason says why: " .. tostring(reason))
    check(AltStableDB[me] ~= nil, "  the record is still there")
    check(not AltStable.IsCharacterForgotten(me), "  and no tombstone was left for it")
end

do
    -- The half that matters: the peer sends it back and we do not take it.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, forgottenCharacters = {} }
    AltStableDB = {}
    AltStable.MarkCharacterForgotten("Player-Gone-1", 1000, "Ghost")

    -- Last played BEFORE it was forgotten: a character that is really gone.
    local blob = T.SerializeChar({ guid = "Player-Gone-1", name = "Ghost", class = "PRIEST",
                                   level = 12, lastUpdate = 500 })
    T.DeserializeFullDB(blob .. "\n" .. T.CHAR_SEP, "Peer Surname")
    eq(AltStableDB["Player-Gone-1"], nil,
       "a forgotten character offered back by a peer is not taken")

    -- And the tombstone's clock moves, because a peer is still offering it.
    local after = AltStable.ForgottenList()[1]
    check(after and (after.lastOffered or 0) > 1000,
          "  and the tombstone is refreshed, so it cannot expire while they still send it")
    eq(after and after.name, "Ghost", "  keeping the name we knew it by")

    -- An unrelated character still arrives.
    local other = T.SerializeChar({ guid = "Player-Fine-1", name = "Fine", class = "MAGE",
                                    level = 60, lastUpdate = 2000 })
    T.DeserializeFullDB(other .. "\n" .. T.CHAR_SEP, "Peer Surname")
    check(AltStableDB["Player-Fine-1"] ~= nil, "anyone else still syncs normally")
end

do
    -- Undo, by name, because the record is gone and the player has only a name.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, forgottenCharacters = {} }
    AltStable.MarkCharacterForgotten("Player-Gone-2", 1000, "Ghost Surname")

    local guid, held = AltStable.ForgottenGuidFor("ghost surname")
    eq(guid, "Player-Gone-2", "a forgotten character is findable by name")
    eq(held, "Ghost Surname", "  with the name as it was")
    eq(AltStable.ForgottenGuidFor("Ghost"), "Player-Gone-2",
       "  and by first name alone, like everywhere else")
    eq(AltStable.ForgottenGuidFor("Nobody"), nil, "  and not by a name we never had")

    -- Two tombstones can hold the same name, and the records they came from are
    -- gone - so there is no realm left to tell them apart. Returning the first
    -- match let /alts unforget lift an arbitrary one, letting that character
    -- back while the one the player meant stayed suppressed.
    AltStable.MarkCharacterForgotten("Player-Dup-A", 1000, "Twin Surname")
    AltStable.MarkCharacterForgotten("Player-Dup-B", 1000, "Twin Surname")
    local dup, why = AltStable.ForgottenGuidFor("Twin Surname")
    eq(dup, nil, "two tombstones with one name resolve to nobody")
    check(why and why:find("Player-Dup-A", 1, true) and why:find("Player-Dup-B", 1, true),
          "  and the message offers the GUIDs, since nothing else distinguishes them: "
          .. tostring(why))
    for _ = 1, 20 do
        eq(AltStable.ForgottenGuidFor("Twin Surname"), nil, "  every time, not by luck")
    end
    eq(AltStable.ForgottenGuidFor("Twin"), nil, "the shared first name is ambiguous too")
    -- The GUID is the way out.
    eq(AltStable.ForgottenGuidFor("Player-Dup-A"), "Player-Dup-A",
       "a GUID resolves to itself, which is the selector the message offers")
    AltStable.UnforgetCharacter("Player-Dup-A")
    eq(AltStable.ForgottenGuidFor("Twin Surname"), "Player-Dup-B",
       "  and with one lifted the other is unambiguous again")
    AltStable.UnforgetCharacter("Player-Dup-B")

    check(AltStable.UnforgetCharacter("Player-Gone-2"), "unforgetting reports success")
    check(not AltStable.IsCharacterForgotten("Player-Gone-2"), "  and drops the tombstone")
    eq(AltStable.UnforgetCharacter("Player-Gone-2"), false,
       "  doing it twice is not success the second time")
end

do
    -- An explicit answer beats the whitelist, in both directions.
    --
    -- Its own block: it resets AltStableConfig wholesale, and sitting inside
    -- the tombstone block above it wiped forgottenCharacters half way through
    -- and took three assertions with it.
    WoW.reset()
    AltStableConfig = { whitelist = { "Mine-Realm" }, peerWatermarks = {} }
    eq(AltStable.SyncAuthFor("Mine-Realm"), AltStable.AUTH_AUTO,
       "a peer we whitelisted is one we already chose to sync with")

    -- One name is one character across the region, whatever the suffix.
    eq(AltStable.SyncAuthFor("Mine"), AltStable.AUTH_AUTO,
       "  and without the realm suffix it is the same character")

    AltStable.DenySyncPeer("Mine-Realm")
    eq(AltStable.SyncAuthFor("Mine-Realm"), AltStable.AUTH_NEVER,
       "  but saying never to someone you whitelisted means never")

    AltStable.ForgetSyncPeer("Mine-Realm")
    eq(AltStable.SyncAuthFor("Mine-Realm"), AltStable.AUTH_AUTO,
       "  and forgetting the answer falls back to the whitelist, not to ask")
end

do
    -- The list is bounded by COUNT, not by age.
    --
    -- Age was the first design and it was wrong: a dead character's lastUpdate
    -- is frozen, so it never passes a delta's filter and rides only full
    -- replies. In the ordinary login-delta steady state the "last offered"
    -- stamp never moves, the tombstone drops on day 31, and the next full sync
    -- brings the character back. A count cap bounds the list without a clock
    -- that can resurrect somebody.
    WoW.reset()
    AltStableConfig = { forgottenCharacters = {} }
    local cap = AltStable._TOMBSTONE_CAP
    check(type(cap) == "number" and cap > 0, "there is a cap")

    for i = 1, cap + 5 do
        AltStable.MarkCharacterForgotten(("Player-Bulk-%d"):format(i), 1000 + i,
                                         ("Bulk %d"):format(i))
    end
    eq(AltStable.PruneForgotten(), 5, "the overflow is evicted")
    eq(#AltStable.ForgottenList(), cap, "  leaving exactly the cap")
    check(not AltStable.IsCharacterForgotten("Player-Bulk-1"), "  the oldest went")
    check(AltStable.IsCharacterForgotten(("Player-Bulk-%d"):format(cap + 5)),
          "  and the newest stayed")

    eq(AltStable.PruneForgotten(), 0, "a second sweep finds nothing to do")

    -- Age alone must never drop one, however long ago it was forgotten.
    WoW.reset()
    AltStableConfig = { forgottenCharacters = {} }
    AltStable.MarkCharacterForgotten("Player-Ancient-1", 1, "Ancient")
    WoW.now = (WoW.now or 0) + 60 * 60 * 24 * 365
    eq(AltStable.PruneForgotten(), 0, "a year-old tombstone is not swept")
    check(AltStable.IsCharacterForgotten("Player-Ancient-1"),
          "  because expiring it would let the next full sync undo the forget")
end


------------------------------------------------------------
-- Forgetting: the paths the first version missed
------------------------------------------------------------

do
    -- BOTH receive paths. ReceiveCharacter is the single-character path, still
    -- used by the chunked stream and by older peers, and its own header warns
    -- that the two "cannot drift - they had". Checking the tombstone in only
    -- the bulk path drifted them again, and this one put the character back.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, forgottenCharacters = {} }
    AltStableDB = {}
    AltStable.MarkCharacterForgotten("Player-Gone-3", 1000, "Ghost")

    T.ReceiveCharacter({ guid = "Player-Gone-3", name = "Ghost", class = "PRIEST",
                         level = 12, lastUpdate = 500 }, "Peer Surname")
    eq(AltStableDB["Player-Gone-3"], nil,
       "the single-character path refuses a forgotten character too")

    T.ReceiveCharacter({ guid = "Player-Fine-3", name = "Fine", class = "MAGE",
                         level = 60, lastUpdate = 2000 }, "Peer Surname")
    check(AltStableDB["Player-Fine-3"] ~= nil, "  and still takes everyone else")
end

do
    -- Unforgetting has to make the record REACHABLE again, not merely allowed.
    -- Its lastUpdate is frozen at whenever it was last played and every peer's
    -- watermark has long passed it, so without resetting them the character is
    -- never offered and the message promising its return is a lie.
    WoW.reset()
    AltStableConfig = { peerWatermarks = { ["Peer Surname"] = 99999 },
                        forgottenCharacters = {} }
    AltStable.MarkCharacterForgotten("Player-Back-1", 1000, "Returning")

    AltStable.UnforgetCharacter("Player-Back-1")
    check(not AltStable.IsCharacterForgotten("Player-Back-1"), "the tombstone is dropped")
    eq(next(AltStableConfig.peerWatermarks or {}), nil,
       "  and every watermark is reset, so the next reply is a full one")
end

do
    -- Forgetting takes the display preferences with it. The hidden list keeps
    -- orphans on purpose - "the record usually comes back on the next sync" -
    -- but here it never will, so the entry would sit in SavedVariables for good
    -- and an unforget would bring the character back invisible.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, forgottenCharacters = {},
                        hiddenCharacters = {}, favouriteCharacters = {} }
    AltStableDB = {
        ["Player-Hid-1"] = { guid = "Player-Hid-1", name = "Hidden One", class = "MAGE",
                             level = 40, lastUpdate = 1000 },
    }
    AltStable.SetCharacterHidden("Player-Hid-1", true)
    check(AltStable.IsCharacterHidden("Player-Hid-1"), "the character starts hidden")

    AltStable.ForgetCharacter("Player-Hid-1")
    check(not AltStable.IsCharacterHidden("Player-Hid-1"),
          "forgetting drops the hidden entry with the record")
end

do
    -- Plugins are actually told, and the bundled one actually listens.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, forgottenCharacters = {} }
    AltStableDB = {
        ["Player-Plug-1"] = { guid = "Player-Plug-1", name = "Plugged", class = "MAGE",
                              level = 40, lastUpdate = 1000 },
    }
    local told
    AltStable.plugins = { { id = "spy", OnForget = function(g) told = g end } }
    AltStable.ForgetCharacter("Player-Plug-1")
    eq(told, "Player-Plug-1", "plugins are told which character was forgotten")
    AltStable.plugins = {}
end


------------------------------------------------------------
-- Forgetting: a character played since is not gone
------------------------------------------------------------
-- A tombstone left on one account silently ate a living character's every sync
-- there, portrait and all, and logging in on it changed nothing - the refusal
-- only refreshed the tombstone. A record stamped after the forget means
-- somebody logged in on it since: it comes back.

do
    -- The bulk path.
    WoW.reset()
    AltStableConfig = { peerWatermarks = { ["Peer Surname"] = 99999 },
                        forgottenCharacters = {} }
    AltStableDB = {}
    AltStable.MarkCharacterForgotten("Player-Alive-1", 1000, "Lazarus")

    WoW.chatOut = {}
    local blob = T.SerializeChar({ guid = "Player-Alive-1", name = "Lazarus", class = "PRIEST",
                                   level = 12, lastUpdate = 2000 })
    local maxTS = T.DeserializeFullDB(blob .. "\n" .. T.CHAR_SEP, "Peer Surname")
    check(AltStableDB["Player-Alive-1"] ~= nil,
          "a forgotten character played since the forget is taken back")
    check(not AltStable.IsCharacterForgotten("Player-Alive-1"), "  and the tombstone is lifted")
    eq(next(AltStableConfig.peerWatermarks or {}), nil,
       "  every watermark is reset, so the rest of it comes in full")
    eq(maxTS, 0, "  and this reply reports nothing to advance the peer's watermark to")
    local said = table.concat(WoW.chatOut, "\n")
    check(said:find("Lazarus", 1, true) and said:find("back", 1, true),
          "  and the player is told it is back: " .. said)
end

do
    -- The single-character path, which has drifted from the bulk one before.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, forgottenCharacters = {} }
    AltStableDB = {}
    AltStable.MarkCharacterForgotten("Player-Alive-2", 1000, "Lazarus")
    T.ReceiveCharacter({ guid = "Player-Alive-2", name = "Lazarus", class = "PRIEST",
                         level = 12, lastUpdate = 2000 }, "Peer Surname")
    check(AltStableDB["Player-Alive-2"] ~= nil,
          "the single-character path takes it back too")
    check(not AltStable.IsCharacterForgotten("Player-Alive-2"), "  and lifts the tombstone")
end

do
    -- A peer offering it back must not move the forget. The refusal refreshes
    -- `at` to now; if that dragged forgottenAt along, every later login would
    -- still look older than the forget and the character would never return.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, forgottenCharacters = {} }
    AltStableDB = {}
    AltStable.MarkCharacterForgotten("Player-Alive-3", 1000, "Lazarus")
    T.ReceiveCharacter({ guid = "Player-Alive-3", name = "Lazarus", class = "PRIEST",
                         level = 12, lastUpdate = 500 }, "Peer Surname")
    check(AltStable.IsCharacterForgotten("Player-Alive-3"), "a stale copy is still refused")
    T.ReceiveCharacter({ guid = "Player-Alive-3", name = "Lazarus", class = "PRIEST",
                         level = 12, lastUpdate = 2000 }, "Peer Surname")
    check(AltStableDB["Player-Alive-3"] ~= nil,
          "  and a login after the forget still brings it back, refresh or not")
end

do
    -- The owner's clock runs ahead of ours, so the record we forget carries a
    -- lastUpdate later than our time(). Offered back unchanged - nobody played
    -- it - it must stay forgotten; counting the forget from our clock alone let
    -- that very record undo it, on every repeat (#226 review).
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, forgottenCharacters = {} }
    local ahead = WoW.now + 3600
    local function copy(ts)
        return { guid = "Player-Skew-1", name = "Skewed", class = "MAGE",
                 level = 30, lastUpdate = ts }
    end
    AltStableDB = { ["Player-Skew-1"] = copy(ahead) }
    check(AltStable.ForgetCharacter("Player-Skew-1"), "a future-stamped record can be forgotten")

    T.DeserializeFullDB(T.SerializeChar(copy(ahead)) .. "\n" .. T.CHAR_SEP, "Peer Surname")
    eq(AltStableDB["Player-Skew-1"], nil, "  and the same record offered back stays out")
    T.ReceiveCharacter(copy(ahead), "Peer Surname")
    eq(AltStableDB["Player-Skew-1"], nil, "  on the single-character path too")
    check(AltStable.IsCharacterForgotten("Player-Skew-1"), "  still forgotten")

    T.ReceiveCharacter(copy(ahead + 1), "Peer Surname")
    check(AltStableDB["Player-Skew-1"] ~= nil, "  while a login after it still brings it back")
end

do
    -- A tombstone from before forgottenAt existed: only `at`, which every offer
    -- moved. Its forget is read from `at` once and frozen there - the case this
    -- was found on, with a living character refused on the other account.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, forgottenCharacters = {
        ["Player-Old-1"] = { at = 5000, name = "Lazarus" },
    } }
    AltStableDB = {}
    T.ReceiveCharacter({ guid = "Player-Old-1", name = "Lazarus", class = "PRIEST",
                         level = 12, lastUpdate = 4000 }, "Peer Surname")
    check(AltStable.IsCharacterForgotten("Player-Old-1"),
          "an old tombstone still refuses what was played before it")
    -- `at` is now WoW.now, far past 6000; the forget is not.
    T.ReceiveCharacter({ guid = "Player-Old-1", name = "Lazarus", class = "PRIEST",
                         level = 12, lastUpdate = 6000 }, "Peer Surname")
    check(AltStableDB["Player-Old-1"] ~= nil,
          "  and lets back what was played after it, though `at` moved past both")
end


------------------------------------------------------------
-- Resolving a character by name, for the slash commands
------------------------------------------------------------
-- The fallback match is on the first name, and this client has four pairs of
-- alts sharing one. Iterating with pairs() picked a different character run to
-- run - silently, for commands that change what the player sees and what gets
-- deleted. Ambiguity is refused rather than guessed.

do
    WoW.reset()
    AltStableDB = {
        ["g-1"] = { guid = "g-1", name = "Karvel Eldwyn", class = "MAGE", level = 60 },
        ["g-2"] = { guid = "g-2", name = "Karvel Maxima", class = "PRIEST", level = 40 },
        ["g-3"] = { guid = "g-3", name = "Solo Surname", class = "ROGUE", level = 20 },
    }

    eq(AltStable.ResolveCharacter("Karvel Eldwyn"), "g-1", "a full name resolves exactly")
    eq(AltStable.ResolveCharacter("karvel eldwyn"), "g-1", "  whatever the case")
    eq(AltStable.ResolveCharacter("Solo"), "g-3", "an unambiguous first name resolves")
    eq(AltStable.ResolveCharacter("solo surname"), "g-3", "  as does its full name")

    local guid, why = AltStable.ResolveCharacter("Karvel")
    eq(guid, nil, "an ambiguous first name resolves to nobody")
    check(why and why:find("Karvel Eldwyn", 1, true) and why:find("Karvel Maxima", 1, true),
          "  and names both candidates: " .. tostring(why))

    -- Stable across runs, which is the whole point - pairs() was not.
    for _ = 1, 20 do
        eq(AltStable.ResolveCharacter("Karvel"), nil, "  every time, not by luck")
    end

    local none, missing = AltStable.ResolveCharacter("Nobody")
    eq(none, nil, "an unknown name resolves to nobody")
    check(missing and missing:find("Nobody", 1, true), "  and says so")
    eq(AltStable.ResolveCharacter(""), nil, "an empty name resolves to nobody")
    eq(AltStable.ResolveCharacter(nil), nil, "and so does no name")

    -- An exact full-name match wins even when it is also somebody's first name.
    AltStableDB["g-4"] = { guid = "g-4", name = "Karvel", class = "WARRIOR", level = 10 }
    eq(AltStable.ResolveCharacter("Karvel"), "g-4",
       "a character actually called Karvel beats the ambiguity")
end

do
    -- THE SAME FULL NAME ON TWO REALMS. This is the case the first fix missed:
    -- `exact = guid` inside a pairs() loop kept whichever was visited last, so a
    -- destructive command picked one at random and the name-only interface gave
    -- no way to ask for the other.
    WoW.reset()
    AltStableDB = {
        ["pve-1"] = { guid = "pve-1", name = "Same Surname", realm = "Pyrewood",
                      class = "MAGE", level = 60 },
        ["pvp-1"] = { guid = "pvp-1", name = "Same Surname", realm = "Nightslayer",
                      class = "ROGUE", level = 60 },
        ["solo-1"] = { guid = "solo-1", name = "Only Surname", realm = "Pyrewood",
                       class = "PRIEST", level = 30 },
    }

    local guid, why = AltStable.ResolveCharacter("Same Surname")
    eq(guid, nil, "a full name held on two realms resolves to nobody")
    check(why and why:find("Pyrewood", 1, true) and why:find("Nightslayer", 1, true),
          "  and names both realms, which is the only way to tell them apart: "
          .. tostring(why))

    -- Stable, because pairs() order was not.
    for _ = 1, 20 do
        eq(AltStable.ResolveCharacter("Same Surname"), nil, "  every time")
    end

    -- The realm is the selector.
    eq(AltStable.ResolveCharacter("Same Surname-Pyrewood"), "pve-1",
       "naming the realm picks one")
    eq(AltStable.ResolveCharacter("same surname-nightslayer"), "pvp-1",
       "  the other, and case does not matter")

    -- A first name shared across realms is ambiguous for the same reason.
    local firstGuid = AltStable.ResolveCharacter("Same")
    eq(firstGuid, nil, "so is the first name they share")

    eq(AltStable.ResolveCharacter("Only Surname"), "solo-1",
       "a name held once still resolves without ceremony")
    eq(AltStable.ResolveCharacter("Only"), "solo-1", "  and so does its first name")
end

------------------------------------------------------------
-- Who may ask us for the database (#61)
------------------------------------------------------------
-- The handler used to answer anyone. The prefix ships on CurseForge, so
-- whispering "REQ8|0" returned every character record held: names, realms,
-- guilds, levels, item levels, gold, mail, lockouts, reputations. On a default
-- install it was not even limited to one account, because the account filter
-- only bites once accountNumber is set and it defaults to "".
--
-- receiveUnapproved is the same path as receive with the approval step left
-- out, which is what an actual stranger looks like.

local function receiveUnapproved(message, sender)
    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, message, "WHISPER", sender)
end

local function askAs(sender)
    WoW.sent = {}
    WoW.chatOut = {}
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", sender)
    flushAll()
    return WoW.sentMessages()
end

do
    WoW.reset()
    AltStableConfig = { peerWatermarks = {} }
    AltStableDB = {
        ["Player-Secret-1"] = { guid = "Player-Secret-1", name = "Hidden", class = "MAGE",
                                level = 60, lastUpdate = 1000, scannedHere = true },
    }

    -- A stranger gets nothing.
    local sent = askAs("Stranger Surname")
    eq(#sent, 0, "a character we have never heard of is sent nothing at all")
    eq(AltStable.SyncAuthFor("Stranger Surname"), AltStable.AUTH_ASK,
       "  and is filed as someone to ask about")

    -- The player is told, by name, that someone asked.
    local told = table.concat(WoW.chatOut or {}, "\n")
    check(told:find("Stranger Surname", 1, true) ~= nil,
          "  the player is told who asked: " .. told)
    check(told:find("/alts allow", 1, true) ~= nil, "  and how to answer")
    -- The promise, not the wording: the player has to know their data stayed
    -- put. Without this the notice could say someone asked and leave them
    -- guessing whether it went out.
    check(told:lower():find("nothing has been sent", 1, true) ~= nil,
          "  and that nothing was sent: " .. told)

    -- Retries must not become a wall of chat.
    WoW.chatOut = {}
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Stranger Surname")
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Stranger Surname")
    eq(#(WoW.chatOut or {}), 0, "  and repeating the question does not repeat the notice")

    -- It is remembered as waiting, so the player can find it later.
    local waiting = AltStable.PendingSyncRequests()
    eq(#waiting, 1, "the unanswered request is remembered")
    -- Nil-safe: when this regresses the list is EMPTY, and indexing it aborts
    -- the file and hides every test below.
    eq(waiting[1] and waiting[1].name, "Stranger Surname", "  under the name that asked")
end

do
    -- Allowing serves the question they already asked, rather than making them
    -- ask again.
    WoW.sent = {}
    AltStable.AllowSyncPeer("Stranger Surname")
    flushAll()
    check(#WoW.sentMessages() > 0, "allowing them answers the request they already sent")
    eq(AltStable.SyncAuthFor("Stranger Surname"), AltStable.AUTH_AUTO,
       "  and the answer is remembered")
    eq(#AltStable.PendingSyncRequests(), 0, "  and they are no longer waiting")

    check(#askAs("Stranger Surname") > 0, "from then on they are served without asking again")
end

do
    -- Denying is silent to them and permanent to us.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {} }
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Nuisance Surname")
    AltStable.DenySyncPeer("Nuisance Surname")
    eq(AltStable.SyncAuthFor("Nuisance Surname"), AltStable.AUTH_NEVER, "denying is remembered")
    eq(#AltStable.PendingSyncRequests(), 0, "  and drops their pending request")

    WoW.chatOut = {}
    eq(#askAs("Nuisance Surname"), 0, "a denied character is sent nothing")
    eq(#(WoW.chatOut or {}), 0, "  and is not announced again - the answer was already given")
end


do
    -- A refused request must not consume the scope change. The handler used to
    -- do its "answered in full at generation N" bookkeeping before deciding
    -- whether to answer, which would mark a peer served by refusing it - and
    -- the newly eligible characters would then be filtered out of every later
    -- delta, permanently.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, peerScopeGeneration = {} }
    AltStableDB = {
        ["Player-Scope-1"] = { guid = "Player-Scope-1", name = "Scoped", class = "MAGE",
                               level = 60, lastUpdate = 1000, scannedHere = true },
    }
    AltStable.SetConfigValue("sendAllAccounts", true)   -- bump the generation

    receiveUnapproved(T.MSG_REQUEST_V .. "|900", "Refused Surname")
    eq(AltStableConfig.peerScopeGeneration["Refused Surname"], nil,
       "refusing a request does not mark that peer as answered in full")

    AltStable.AllowSyncPeer("Refused Surname")
    flushAll()
    check((AltStableConfig.peerScopeGeneration["Refused Surname"] or 0) > 0,
          "  and approving it does")
end

------------------------------------------------------------
-- Authorization, case-folded and mutual
------------------------------------------------------------
-- WoW whisper targets are case-insensitive and the rest of the addon knows it:
-- IsWhitelisted, RemoveFromWhitelist and IsPeerOnline all compare with
-- :lower(). The gate did not. That broke it in both directions - a whitelist
-- entry typed in another case stopped being served, and /alts deny stored an
-- answer under a key the handler never read, so it printed "refusing" and went
-- on serving them. A control that no-ops on a capitalisation while reporting
-- success is worse than no control.

do
    WoW.reset()
    AltStableConfig = { whitelist = { "karvel" }, peerWatermarks = {} }
    eq(AltStable.SyncAuthFor("Karvel"), AltStable.AUTH_AUTO,
       "a whitelist entry matches the character whatever the case")
    eq(AltStable.SyncAuthFor("KARVEL"), AltStable.AUTH_AUTO, "  including shouting")
    -- Names are unique across the region on Forever: a realm suffix is where
    -- they are, not who.
    eq(AltStable.SyncAuthFor("Karvel-OtherRealm"), AltStable.AUTH_AUTO,
       "  and with a realm suffix it is still that character")

    eq(AltStable.SyncAuthFor(""), AltStable.AUTH_NEVER, "a nameless sender is refused outright")
    eq(AltStable.SyncAuthFor(nil), AltStable.AUTH_NEVER, "so is no sender at all")

    AltStable.DenySyncPeer("karvel")
    eq(AltStable.SyncAuthFor("Karvel"), AltStable.AUTH_NEVER,
       "denying in one case denies in every case")

    AltStable.AllowSyncPeer("KARVEL")
    eq(AltStable.SyncAuthFor("karvel"), AltStable.AUTH_AUTO,
       "  and so does allowing")

    -- One entry, not three.
    local list = AltStable.SyncAuthList()
    eq(#list, 1, "the same peer in three cases is one stored answer")
end

do
    -- "Refuse them for good" has to mean both directions. Gating only the
    -- inbound request left a denied peer on the whitelist, so every login still
    -- whispered them a REQ and /alts cleanup still pushed them the database.
    WoW.reset()
    AltStableConfig = { whitelist = { "Friend", "Nuisance" }, peerWatermarks = {} }
    local function targetNames()
        local names = {}
        for _, t in ipairs(T.GetSyncTargets()) do names[#names + 1] = t.target end
        table.sort(names)
        return table.concat(names, ",")
    end
    eq(targetNames(), "Friend,Nuisance", "both whitelisted peers are sync targets")

    AltStable.DenySyncPeer("nuisance")
    eq(targetNames(), "Friend", "a denied peer is no longer pushed to either")
end

do
    -- Forgetting an answer for a WHITELISTED peer falls back to the whitelist,
    -- which is auto - so saying "they will be asked about again" would tell the
    -- player the opposite of the truth. The player most likely to type this is
    -- one who denied someone they had whitelisted.
    WoW.reset()
    AltStableConfig = { whitelist = { "Bob" }, peerWatermarks = {} }
    AltStable.DenySyncPeer("Bob")
    WoW.chatOut = {}
    AltStable.ForgetSyncPeer("Bob")
    local said = table.concat(WoW.chatOut or {}, " ")
    eq(AltStable.SyncAuthFor("Bob"), AltStable.AUTH_AUTO,
       "forgetting falls back to the whitelist")
    check(said:find("whitelist", 1, true) ~= nil,
          "  and the message says so rather than promising a prompt: " .. said)
    check(said:lower():find("asked about again", 1, true) == nil,
          "  it does not claim they will be asked about again")

    -- With no whitelist entry, the plain wording is correct.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {} }
    AltStable.DenySyncPeer("Carol")
    WoW.chatOut = {}
    AltStable.ForgetSyncPeer("Carol")
    eq(AltStable.SyncAuthFor("Carol"), AltStable.AUTH_ASK,
       "without a whitelist entry, forgetting really does mean ask")
    check(table.concat(WoW.chatOut or {}, " "):find("asked about again", 1, true) ~= nil,
          "  and it says so")
end

do
    -- Module state has to be reset between sections like every other piece of
    -- sync state, or a leftover pending request decides a later assertion.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {} }
    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER", "Ghost Surname")
    check(#AltStable.PendingSyncRequests() > 0, "a stranger's request is pending")
    WoW.reset()
    eq(#AltStable.PendingSyncRequests(), 0, "  and a reset clears it, like the rest of the sync state")
end

do
    -- An unanswered request expires rather than accumulating for the session.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {} }
    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER", "Fleeting Surname")
    eq(#AltStable.PendingSyncRequests(), 1, "the request is remembered")
    WoW.now = (WoW.now or 0) + 3600
    eq(#AltStable.PendingSyncRequests(), 0, "  and an hour later it is gone, not merely hidden")
end


------------------------------------------------------------
-- An answer goes to the asker, and only while they are still allowed
------------------------------------------------------------

do
    -- THROUGH THE HANDLER, with a realm in play. The consent decision is by
    -- name (unique across the region), and the reply goes to the sender
    -- exactly as it arrived - the realm is routing, not identity.
    WoW.reset()
    AltStableConfig = { whitelist = { "Trusted Name-OtherRealm" }, peerWatermarks = {},
                        syncAuth = {} }
    AltStableDB = {
        ["Player-Secret-9"] = { guid = "Player-Secret-9", name = "Secret", class = "MAGE",
                                level = 60, money = 999999, lastUpdate = 1000,
                                scannedHere = true },
    }

    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER",
            "Trusted Name-OtherRealm")
    flushAll()
    check(#WoW.sentMessages() > 0, "the whitelisted character is served")
    for _, m in ipairs(WoW.sent) do
        eq(m.target, "Trusted Name-OtherRealm",
           "  and the reply is addressed to the sender as it arrived, realm and all")
    end

    WoW.sent = {}
    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER",
            "Stranger Name-OtherRealm")
    flushAll()
    eq(#WoW.sentMessages(), 0, "  while a different name on that realm is not")
end

do
    -- An unknown CROSS-REALM requester. Everything the player then does has to
    -- be about that person, not about whoever shares their name locally - so
    -- the pending entry keeps the realm, approving by the realm-qualified name
    -- works, and the reply is addressed back across the realm rather than
    -- whispered to a local stranger.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, syncAuth = {} }
    AltStableDB = {
        ["Player-Secret-8"] = { guid = "Player-Secret-8", name = "Secret", class = "MAGE",
                                level = 60, lastUpdate = 1000, scannedHere = true },
    }

    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER",
            "Faraway Name-OtherRealm")
    local waiting = AltStable.PendingSyncRequests()
    eq(#waiting, 1, "the cross-realm request is pending")
    eq(waiting[1] and waiting[1].name, "Faraway Name-OtherRealm",
       "  recorded with the realm, because that is who asked")

    eq(AltStable.SyncAuthFor("Faraway Name"), AltStable.AUTH_ASK,
       "approving the local name would be approving somebody else")

    WoW.sent = {}
    AltStable.AllowSyncPeer("Faraway Name-OtherRealm")
    flushAll()
    check(#WoW.sentMessages() > 0, "approving the one who asked answers them")
    for _, m in ipairs(WoW.sent) do
        eq(m.target, "Faraway Name-OtherRealm",
           "  and the reply goes back across the realm, not to a local stranger")
    end
end


do
    -- A REQUEST ON GUILD USED TO BE ANSWERED ON GUILD. Approving one peer then
    -- broadcast the database to the entire guild - every member, including the
    -- ones never authorized and the ones explicitly denied. Authorizing one
    -- person must not authorize a broadcast.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, syncAuth = {} }
    AltStableDB = {
        ["Player-Priv-1"] = { guid = "Player-Priv-1", name = "Private", class = "MAGE",
                              level = 60, money = 123456, lastUpdate = 1000,
                              scannedHere = true },
    }

    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "GUILD",
            "Guildie Surname")
    eq(#WoW.sentMessages(), 0, "a guild request from a stranger is not answered")

    WoW.sent = {}
    AltStable.AllowSyncPeer("Guildie Surname")
    flushAll()
    local sent = WoW.sent
    check(#sent > 0, "approving them does answer")
    local broadcast = 0
    for _, m in ipairs(sent) do
        if m.channel ~= "WHISPER" then broadcast = broadcast + 1 end
    end
    eq(broadcast, 0, "  but privately - nothing goes to the guild")
    for _, m in ipairs(sent) do
        eq(m.target, "Guildie Surname", "  addressed to the character that asked")
    end
end

do
    -- DENYING DURING THE STAGGER. The reply is delayed a few seconds so peers
    -- do not answer in unison; in that window the player can read the name,
    -- think better of it and type /alts deny - which said "refusing" while the
    -- database went out anyway.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, syncAuth = {} }
    AltStableDB = {
        ["Player-Priv-2"] = { guid = "Player-Priv-2", name = "Private", class = "MAGE",
                              level = 60, lastUpdate = 1000, scannedHere = true },
    }

    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER",
            "Regret Surname")
    AltStable.AllowSyncPeer("Regret Surname")      -- schedules the reply
    WoW.sent = {}
    AltStable.DenySyncPeer("Regret Surname")       -- before it fires
    flushAll()
    eq(#WoW.sentMessages(), 0,
       "an answer withdrawn before the reply goes out means nothing is sent")

    -- And the ordinary case still works.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, syncAuth = {} }
    AltStableDB = {
        ["Player-Priv-3"] = { guid = "Player-Priv-3", name = "Private", class = "MAGE",
                              level = 60, lastUpdate = 1000, scannedHere = true },
    }
    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER",
            "Patient Surname")
    AltStable.AllowSyncPeer("Patient Surname")
    flushAll()
    check(#WoW.sentMessages() > 0, "  while an answer left alone is still honoured")
end


------------------------------------------------------------
-- The prompt's own instruction has to work
------------------------------------------------------------
-- The notice named the requester with the realm stripped and told the player to
-- type "/alts allow Faraway Name" - which authorizes the LOCAL character of
-- that name while the one who actually asked stays pending. A prompt whose
-- instruction grants the wrong person is worse than no prompt.
--
-- So this runs the command the prompt PRINTS, rather than calling the helper
-- with the identity I already know is right. Testing the corrected call was how
-- the bug survived the first round.

do
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, syncAuth = {} }
    AltStableDB = {
        ["Player-Prompt-1"] = { guid = "Player-Prompt-1", name = "Secret", class = "MAGE",
                                level = 60, lastUpdate = 1000, scannedHere = true },
    }
    WoW.chatOut = {}
    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER",
            "Faraway Name-OtherRealm")

    local notice = table.concat(WoW.chatOut or {}, " ")
    check(notice:find("Faraway Name-OtherRealm", 1, true) ~= nil,
          "the prompt names the requester in full: " .. notice)

    -- Pull the command straight out of the message and run exactly that.
    local suggested = notice:match("/alts allow ([^|]+)")
    check(suggested ~= nil, "the prompt suggests an allow command")
    suggested = suggested and suggested:gsub("%s+$", "")
    eq(suggested, "Faraway Name-OtherRealm",
       "and it names the character that actually asked")

    AltStable.AllowSyncPeer(suggested)
    eq(AltStable.SyncAuthFor("Faraway Name-OtherRealm"), AltStable.AUTH_AUTO,
       "following the prompt authorizes the requester")
    eq(AltStable.SyncAuthFor("Faraway Name"), AltStable.AUTH_AUTO,
       "  under their name, whatever realm suffix they next arrive with")
end

------------------------------------------------------------
-- Consent has to be current when the reply goes out
------------------------------------------------------------

do
    -- forget-peer drops the answer back to "ask". Testing only for NEVER let
    -- that through: the stored decision said ask and the database went anyway.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, syncAuth = {} }
    AltStableDB = {
        ["Player-Withdraw-1"] = { guid = "Player-Withdraw-1", name = "Secret", class = "MAGE",
                                  level = 60, lastUpdate = 1000, scannedHere = true },
    }
    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|0", "WHISPER",
            "Waverer Surname")
    AltStable.AllowSyncPeer("Waverer Surname")     -- schedules the reply
    WoW.sent = {}
    AltStable.ForgetSyncPeer("Waverer Surname")    -- back to ask, before it fires
    flushAll()
    eq(#WoW.sentMessages(), 0,
       "withdrawing consent to 'ask' stops the reply, not just denying")
end

do
    -- A cancelled reply must not spend the scope change. Marking the peer
    -- "answered in full at generation N" before knowing whether the answer goes
    -- out meant re-approving them afterwards got a delta - and the newly
    -- eligible records, stamped below every watermark, were never sent at all.
    WoW.reset()
    AltStableConfig = { peerWatermarks = {}, peerScopeGeneration = {}, syncAuth = {},
                        accountNumber = "1" }
    AltStableDB = {
        ["Player-Other-1"] = { guid = "Player-Other-1", name = "Otherling", class = "MAGE",
                               level = 60, lastUpdate = 1000, account = "2" },
    }
    AltStable.SetConfigValue("sendAllAccounts", true)   -- the other account is now eligible

    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|2000", "WHISPER",
            "Fickle Surname")
    AltStable.AllowSyncPeer("Fickle Surname")
    AltStable.DenySyncPeer("Fickle Surname")           -- cancel it
    flushAll()
    eq(AltStableConfig.peerScopeGeneration["Fickle Surname"], nil,
       "a cancelled reply does not consume the scope change")

    -- Re-approve and ask again: the record stamped below the watermark must
    -- still arrive, which only happens if the generation was never spent.
    AltStable.AllowSyncPeer("Fickle Surname")
    WoW.sent = {}
    onEvent(T.frame, "CHAT_MSG_ADDON", PREFIX, T.MSG_REQUEST_V .. "|2000", "WHISPER",
            "Fickle Surname")
    flushAll()
    local reply = decodeReply(WoW.sentMessages())
    check(reply["Player-Other-1"] ~= nil,
          "so re-approving still recovers the newly eligible record")
end

------------------------------------------------------------
-- #61, finished: what we TAKE, and what we send unasked
------------------------------------------------------------
-- The request gate above decides who gets OUR data. Until now nothing decided
-- whose data we took: any character could whisper a stream and it was merged -
-- new characters added, newer copies of ours overwritten, and chunks buffered
-- for anyone. The rules now:
--   * never wins, over everything;
--   * a stream is taken from an approved peer, or from one WE asked in the last
--     ten minutes - and once taken, it runs to the end;
--   * /alts sync <name> is our consent for that one exchange, both ways;
--   * nothing we send - push, request, retry - goes to a never.

-- A real stream, made by our own sender, so the receiver judges it exactly as
-- it would a peer's.
local function streamOf(guidPrefix, n)
    local saved = AltStableDB
    seedBig(guidPrefix, n)
    WoW.sent = {}
    T.ChunkAndSendPayload(T.SerializeFullDB(false), "WHISPER", "x")
    flushAll()
    -- Only this stream: timers flushed here may send other things (a
    -- request's resync, say), which are not part of it.
    local wire = {}
    for _, m in ipairs(WoW.sent) do if m.target == "x" then wire[#wire + 1] = m.text end end
    AltStableDB = saved
    WoW.sent = {}
    return wire
end
local function deliver(wire, sender)
    for _, m in ipairs(wire) do receiveUnapproved(m, sender) end
    flushAll()
end
local function holds(prefix)
    for g in pairs(AltStableDB) do
        if g:sub(1, #prefix) == prefix then return true end
    end
    return false
end
local function requestsTo(target)
    local n = 0
    for _, m in ipairs(WoW.sent) do
        if m.target == target and isReq(m.text) then n = n + 1 end
    end
    return n
end
local function slash(line)
    WoW.chatOut = {}
    SlashCmdList["ALTSTABLE"](line)
end
local function freshAuth(cfg)
    WoW.reset()
    AltStableConfig = cfg or { peerWatermarks = {} }
    AltStableConfig.peerWatermarks = AltStableConfig.peerWatermarks or {}
    AltStableDB = {}
end

do
    -- A stranger's stream: nothing merged, nothing kept, one line said.
    freshAuth()
    local wire = streamOf("Player-Push-", 3)
    check(#wire >= 3, "the pushed stream spans several packets")
    WoW.chatOut = {}
    deliver(wire, "Pusher Surname")
    check(not holds("Player-Push-"), "a stream nobody asked for is not merged")
    eq(T.BufferedStreams(), 0, "  nor kept in a buffer")
    check(chatHas("did not ask for"), "  and the player is told once")
    local lines = #WoW.chatOut
    deliver(streamOf("Player-Push-", 3), "Pusher Surname")
    eq(#WoW.chatOut, lines, "  once per session, not once per push")

    -- An approved peer's stream is taken as before.
    freshAuth({ whitelist = { "Friend Surname" } })
    deliver(streamOf("Player-Fr-", 3), "Friend Surname")
    check(holds("Player-Fr-"), "a whitelisted peer's stream is merged")
end

do
    -- Our own request opens the door for their answer - for ten minutes.
    freshAuth()
    T.RequestCharacters("WHISPER", "Asked Surname", true)
    deliver(streamOf("Player-Ask-", 3), "Asked Surname")
    check(holds("Player-Ask-"), "the answer to a request we sent is merged")

    freshAuth()
    T.RequestCharacters("WHISPER", "Late Surname", true)
    WoW.now = WoW.now + 601
    deliver(streamOf("Player-Late-", 3), "Late Surname")
    check(not holds("Player-Late-"), "  but not when it first arrives after ten minutes")

    -- The window bounds the START. A stream admitted in time finishes, however
    -- slow the rest of it is.
    freshAuth()
    T.RequestCharacters("WHISPER", "Slow Surname", true)
    local wire = streamOf("Player-Slow-", 3)
    receiveUnapproved(wire[1], "Slow Surname")
    WoW.now = WoW.now + 601
    for i = 2, #wire do receiveUnapproved(wire[i], "Slow Surname") end
    flushAll()
    check(holds("Player-Slow-"), "a stream admitted in time finishes after the window closes")

    -- Whichever packet arrives first is judged as the first.
    freshAuth()
    local chunks, done = splitWire(streamOf("Player-Rev-", 3))
    for i = #chunks, 1, -1 do receiveUnapproved(chunks[i], "Stranger Two") end
    receiveUnapproved(done, "Stranger Two"); flushAll()
    check(not holds("Player-Rev-"), "a stranger's stream is refused in any packet order")
    eq(T.BufferedStreams(), 0, "  and nothing of it is kept")
end

do
    -- Never wins: over the whitelist, over our own request, mid-stream.
    freshAuth({ whitelist = { "Turncoat Surname" } })
    AltStable.DenySyncPeer("Turncoat Surname")
    T.RequestCharacters("WHISPER", "Turncoat Surname", true)
    eq(requestsTo("Turncoat Surname"), 0, "we send no request to a peer set to never")
    deliver(streamOf("Player-Turn-", 3), "Turncoat Surname")
    check(not holds("Player-Turn-"), "  and take nothing from them, whitelist or not")

    -- Denied after the chunks, before the DONE.
    freshAuth({ whitelist = { "Mid Surname" } })
    local chunks, done = splitWire(streamOf("Player-Mid-", 3))
    for _, m in ipairs(chunks) do receiveUnapproved(m, "Mid Surname") end
    AltStable.DenySyncPeer("Mid Surname")
    eq(T.BufferedStreams(), 0, "denying drops what they had in flight")
    receiveUnapproved(done, "Mid Surname"); flushAll()
    check(not holds("Player-Mid-"), "  and their DONE merges nothing")

    -- Denied during the DONE's grace window: the deferred completion must look
    -- again, not merge and not ask for a resync.
    freshAuth({ whitelist = { "Grace Surname" } })
    chunks, done = splitWire(streamOf("Player-Grace-", 3))
    -- The deny lands while a chunk is still missing: the last chunk arriving
    -- completes a stream at once now, so the window is BEFORE it.
    for i = 1, #chunks - 1 do receiveUnapproved(chunks[i], "Grace Surname") end
    receiveUnapproved(done, "Grace Surname")          -- a chunk still missing: settle timer
    AltStable.DenySyncPeer("Grace Surname")
    receiveUnapproved(chunks[#chunks], "Grace Surname")
    WoW.sent = {}
    flushAll()
    check(not holds("Player-Grace-"), "a deny during the grace window merges nothing")
    eq(requestsTo("Grace Surname"), 0, "  and asks them for nothing")

    -- Chunks after the deny are not buffered.
    receiveUnapproved(chunks[1], "Grace Surname")
    eq(T.BufferedStreams(), 0, "packets from a never are not kept")
end

do
    -- The legacy one-packet CHAR follows the same rule.
    freshAuth()
    local c = T.SerializeChar({ guid = "Player-Legacy-1", name = "Old", class = "MAGE",
                                level = 60, lastUpdate = 1000 })
    receiveUnapproved("CHAR|" .. c, "Legacy Surname")
    check(AltStableDB["Player-Legacy-1"] == nil, "an unasked legacy CHAR is refused")
    AltStable.AllowSyncPeer("Legacy Surname")
    receiveUnapproved("CHAR|" .. c, "Legacy Surname")
    check(AltStableDB["Player-Legacy-1"] ~= nil, "  and taken once they are allowed")
end

do
    -- /alts sync <name>: typing the name is consent for this exchange, both
    -- ways - and never overrides it.
    freshAuth()
    AltStableDB = { ["Player-Mine-1"] = { guid = "Player-Mine-1", name = "Mine", class = "MAGE",
                                         level = 60, lastUpdate = 1000, scannedHere = true } }
    slash("sync Partner Surname")
    check(#WoW.sentMessages() > 0, "/alts sync pushes to a peer we have not answered")
    -- Their request back is served without a prompt: we named them.
    WoW.sent = {}
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Partner Surname"); flushAll()
    check(#WoW.sentMessages() > 0, "  and their request back is served")
    eq(#AltStable.PendingSyncRequests(), 0, "  without being filed as a question")
    deliver(streamOf("Player-Partner-", 3), "Partner Surname")
    check(holds("Player-Partner-"), "  and their answer is merged")
    eq(AltStable.SyncAuthFor("Partner Surname"), AltStable.AUTH_ASK,
       "  and nothing was stored: it was consent for this exchange only")

    -- Consent is not permanent.
    WoW.now = WoW.now + 601
    WoW.sent = {}
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Partner Surname"); flushAll()
    eq(#WoW.sentMessages(), 0, "ten minutes on, their request is a question again")

    freshAuth()
    AltStable.DenySyncPeer("Blocked Surname")
    slash("sync Blocked Surname")
    eq(#WoW.sentMessages(), 0, "/alts sync sends nothing to a never")
    check(chatHas("set to never"), "  and says why")

    -- Denied in the three seconds before the follow-up request fires.
    freshAuth()
    slash("sync Changed Surname")
    AltStable.DenySyncPeer("Changed Surname")
    WoW.sent = {}
    flushAll()
    eq(requestsTo("Changed Surname"), 0, "a deny before the follow-up request cancels it")
end

do
    -- The clean pair, end to end: neither side approved the other. A types the
    -- name; B is asked and allows; both end up with the other's characters, and
    -- A was never asked anything.
    freshAuth()
    local mine = { ["Player-A-1"] = { guid = "Player-A-1", name = "Alpha", class = "MAGE",
                                      level = 60, lastUpdate = 1000, scannedHere = true } }
    AltStableDB = mine
    -- Side A: /alts sync B. Capture the push.
    slash("sync Bravo Surname")
    flushAll()                                   -- the push follows the request
    local pushAtoB = WoW.sentMessages()
    -- Side B is simulated by running B's receive on a fresh state: B has never
    -- heard of A, so A's push is refused and A's request (the follow-up) is a
    -- question. That is B's half; on A's side what matters is what B then does.
    -- B presses Allow, which serves A and asks A back. A receives both:
    WoW.sent = {}
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Bravo Surname")   -- B's request back
    flushAll()
    check(#WoW.sentMessages() > 0, "clean pair: A serves B's request - A named B")
    deliver(streamOf("Player-B-", 3), "Bravo Surname")             -- B's answer
    check(holds("Player-B-"), "  and A takes B's characters")
    eq(#AltStable.PendingSyncRequests(), 0, "  and A was never asked anything")
    check(#pushAtoB > 0, "  (A's own push went out)")

    -- B's half, on a state that knows nothing of A.
    freshAuth()
    deliver(pushAtoB, "Alpha Surname")
    check(not holds("Player-A-"), "clean pair: B refuses A's unasked push")
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Alpha Surname")
    eq(#AltStable.PendingSyncRequests(), 1, "  and files A's request as a question")
    WoW.sent = {}
    AltStable.AllowSyncPeer("Alpha Surname")
    flushAll()
    check(#WoW.sentMessages() > 1, "  Allow serves A")
    eq(requestsTo("Alpha Surname"), 1, "  and asks A back, so data flows both ways")
    -- A answers B's ask-back with a NEW stream (the refused one stays refused).
    deliver(streamOf("Player-A-", 2), "Alpha Surname")
    check(holds("Player-A-"), "  and A's data is taken from then on")
end

do
    -- An expired request: Allow stores the answer and sends nothing.
    freshAuth()
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Sleepy Surname")
    WoW.now = WoW.now + 301
    WoW.sent = {}
    AltStable.AllowSyncPeer("Sleepy Surname")
    flushAll()
    eq(#WoW.sentMessages(), 0, "allowing an expired request sends nothing")
    eq(AltStable.SyncAuthFor("Sleepy Surname"), AltStable.AUTH_AUTO, "  but keeps the answer")
end

do
    -- A never-set whitelisted peer coming online is not asked.
    freshAuth({ whitelist = { "Bob" } })
    AltStable.DenySyncPeer("Bob")
    WoW.sent = {}
    onEvent(T.frame, "CHAT_MSG_SYSTEM", "Bob has come online. |Hplayer:Bob|h[Bob]|h")
    flushAll()
    eq(requestsTo("Bob"), 0, "a peer set to never coming online is not sent a request")

    -- Nor retried.
    WoW.sent = {}
    T.RequestResync("Bob", "test.")
    flushAll()
    eq(requestsTo("Bob"), 0, "  nor a resync")
end

------------------------------------------------------------
-- One peer, one key: the name
------------------------------------------------------------
-- Character names are unique across the region on Forever (the realms are four
-- rulesets over one region), so every realm form of a name is one peer. Keys
-- that kept the realm made one person several answers - and folding "our"
-- realm in made the account-wide config depend on the realm being played.
do
    freshAuth()
    AltStable.DenySyncPeer("Twin Surname-ClassicBetaPvE")
    eq(AltStable.SyncAuthFor("Twin Surname"), AltStable.AUTH_NEVER,
       "a name with a realm and the bare name are one peer")
    eq(AltStable.SyncAuthFor("Twin Surname-Classic Beta PvE"), AltStable.AUTH_NEVER,
       "  in any realm form")
    eq(AltStable.SyncAuthFor("Twin Surname-OtherRealm"), AltStable.AUTH_NEVER,
       "  on any realm: the name is the character")

    -- The answer does not depend on the realm being played: it lives in the
    -- account-wide config and means the same character everywhere.
    AltStable.AllowSyncPeer("Friend Surname")
    local realm, norm = WoW.player.realm, WoW.player.normalizedRealm
    WoW.player.realm, WoW.player.normalizedRealm = "Hardcore", "Hardcore"
    eq(AltStable.SyncAuthFor("Friend Surname"), AltStable.AUTH_AUTO,
       "  and an answer given on one ruleset holds on another")
    WoW.player.realm, WoW.player.normalizedRealm = realm, norm

    -- Stored before the keys were names: fold, and never wins a clash.
    freshAuth()
    AltStableConfig.syncAuth = {
        ["dup surname"] = "auto",
        ["dup surname-classicbetapve"] = "never",
        ["solo surname-otherrealm"] = "auto",
    }
    AltStable.MigrateSyncAuthKeys()
    eq(AltStableConfig.syncAuth["dup surname"], "never", "migration: never wins a clash")
    eq(AltStableConfig.syncAuth["dup surname-classicbetapve"], nil, "  and the realm form is gone")
    eq(AltStableConfig.syncAuth["solo surname"], "auto", "  a lone realm-form key is folded")
end

do
    -- Our own echo: our name, with any realm suffix, is us.
    freshAuth()
    deliver(streamOf("Player-Echo-", 2), WoW.player.name .. "-OtherRealm")
    check(not holds("Player-Echo-"), "our name with any realm suffix is our own echo")
    check(not chatHas("did not ask for"), "  and is dropped silently, as ours")
end

do
    -- An Allow clicked while an unasked push is still arriving must not start
    -- a buffer from the middle of it: that stream stays refused to its end.
    freshAuth()
    local chunks, done = splitWire(streamOf("Player-Half-", 3))
    local half = math.floor(#chunks / 2)
    for i = 1, half do receiveUnapproved(chunks[i], "Half Surname") end
    AltStable.AllowSyncPeer("Half Surname")
    WoW.sent = {}
    WoW.chatOut = {}
    for i = half + 1, #chunks do receiveUnapproved(chunks[i], "Half Surname") end
    receiveUnapproved(done, "Half Surname")
    flushAll()
    check(not holds("Player-Half-"), "the rest of a refused stream is refused, Allow or not")
    eq(T.BufferedStreams(), 0, "  and none of it is buffered")
    check(not chatHas("incomplete"), "  so no 'chunks missing' for a stream we never took")
    eq(requestsTo("Half Surname"), 0, "  and no resync asked for")
    -- Their next stream is a new one, and allowed.
    deliver(streamOf("Player-Half-", 3), "Half Surname")
    check(holds("Player-Half-"), "  their next stream is taken")

    -- Refused, then denied, then allowed while it is still arriving: denying
    -- must not forget that the stream was refused.
    freshAuth()
    chunks, done = splitWire(streamOf("Player-Flip-", 3))
    receiveUnapproved(chunks[1], "Flip Surname")
    AltStable.DenySyncPeer("Flip Surname")
    AltStable.AllowSyncPeer("Flip Surname")
    WoW.sent = {}
    WoW.chatOut = {}
    for i = 2, #chunks do receiveUnapproved(chunks[i], "Flip Surname") end
    receiveUnapproved(done, "Flip Surname")
    flushAll()
    eq(T.BufferedStreams(), 0, "refused, denied, re-allowed: the rest of that stream is still refused")
    check(not chatHas("incomplete"), "  with no 'chunks missing'")
    eq(requestsTo("Flip Surname"), 0, "  and no resync")

    -- Never BEFORE the stream starts, then allowed while it is still arriving:
    -- no buffer ever existed for the deny to mark, so the refusal of that
    -- first packet has to be recorded by itself.
    freshAuth()
    chunks, done = splitWire(streamOf("Player-Pre-", 3))
    AltStable.DenySyncPeer("Pre Surname")
    receiveUnapproved(chunks[1], "Pre Surname")
    AltStable.AllowSyncPeer("Pre Surname")
    WoW.sent = {}
    WoW.chatOut = {}
    for i = 2, #chunks do receiveUnapproved(chunks[i], "Pre Surname") end
    receiveUnapproved(done, "Pre Surname")
    flushAll()
    eq(T.BufferedStreams(), 0, "never, first packet, re-allowed: the rest of that stream is still refused")
    check(not chatHas("incomplete"), "  with no 'chunks missing'")
    eq(requestsTo("Pre Surname"), 0, "  and no resync")

    -- Admitted, then denied, then allowed while it is still arriving: the
    -- stream the deny dropped stays dropped.
    freshAuth({ whitelist = { "Swing Surname" } })
    chunks, done = splitWire(streamOf("Player-Swing-", 3))
    receiveUnapproved(chunks[1], "Swing Surname")
    AltStable.DenySyncPeer("Swing Surname")
    AltStable.AllowSyncPeer("Swing Surname")
    WoW.sent = {}
    WoW.chatOut = {}
    for i = 2, #chunks do receiveUnapproved(chunks[i], "Swing Surname") end
    receiveUnapproved(done, "Swing Surname")
    flushAll()
    eq(T.BufferedStreams(), 0, "admitted, denied, re-allowed: the dropped stream stays dropped")
    check(not chatHas("incomplete"), "  with no 'chunks missing'")
    eq(requestsTo("Swing Surname"), 0, "  and no resync")

    -- Denying one peer drops THEIR streams only.
    freshAuth({ whitelist = { "Keep Surname", "Drop Surname" } })
    local keepChunks = splitWire(streamOf("Player-K1-", 3))
    local dropChunks = splitWire(streamOf("Player-D1-", 3))
    receiveUnapproved(keepChunks[1], "Keep Surname")
    receiveUnapproved(dropChunks[1], "Drop Surname")
    eq(T.BufferedStreams(), 2, "two peers, a stream each in flight")
    AltStable.DenySyncPeer("Drop Surname")
    eq(T.BufferedStreams(), 1, "  denying one leaves the other's stream alone")

    -- Refusing by the stored, lower-cased key drops what arrived under the
    -- sender's own capitalisation.
    freshAuth({ whitelist = { "Mid Surname" } })
    chunks = splitWire(streamOf("Player-Case-", 3))
    receiveUnapproved(chunks[1], "Mid Surname")
    check(T.BufferedStreams() == 1, "a whitelisted peer's stream is buffered")
    AltStable.DenySyncPeer("mid surname")
    eq(T.BufferedStreams(), 0, "  and denying them in lower case drops it")
end

do
    -- Never is a STORED answer, and it wins however it was stored - not only
    -- when /alts deny ran (which also clears consent and buffers on its own).
    -- storeNever writes it the way any other route would: straight to config.
    local function storeNever(name)
        local copy = {}
        for k, v in pairs(AltStableConfig.syncAuth or {}) do copy[k] = v end
        copy[AltStable.PeerKey(name)] = AltStable.AUTH_NEVER
        AltStable.SetConfigValue("syncAuth", copy)
    end

    -- Over a live receive window, and over a typed /alts sync.
    freshAuth()
    slash("sync Window Surname")
    storeNever("Window Surname")
    deliver(streamOf("Player-Win-", 3), "Window Surname")
    check(not holds("Player-Win-"), "never beats a live receive window")
    WoW.sent = {}
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Window Surname"); flushAll()
    eq(#WoW.sentMessages(), 0, "  and a typed /alts sync's consent to serve them")

    -- Mid-stream: the next packet drops what was in flight.
    freshAuth({ whitelist = { "Stored Surname" } })
    local chunks, done = splitWire(streamOf("Player-Stored-", 3))
    receiveUnapproved(chunks[1], "Stored Surname")
    storeNever("Stored Surname")
    receiveUnapproved(chunks[2], "Stored Surname")
    eq(T.BufferedStreams(), 0, "a never stored mid-stream drops the stream at the next packet")

    -- During the DONE's grace window: the deferred completion looks again.
    freshAuth({ whitelist = { "Late Never" } })
    chunks, done = splitWire(streamOf("Player-LateNever-", 3))
    for i = 1, #chunks - 1 do receiveUnapproved(chunks[i], "Late Never") end
    receiveUnapproved(done, "Late Never")
    storeNever("Late Never")                          -- the last chunk never comes
    WoW.sent = {}
    flushAll()
    check(not holds("Player-LateNever-"), "a never stored in the grace window merges nothing")
    eq(requestsTo("Late Never"), 0, "  and asks for no resync")

    -- A resync already scheduled is not sent once they are never.
    freshAuth({ whitelist = { "Retry Surname" } })
    WoW.sent = {}
    T.RequestResync("Retry Surname", "test.")
    storeNever("Retry Surname")
    flushAll()
    eq(requestsTo("Retry Surname"), 0, "a scheduled resync to a peer now never is not sent")

    -- And one asked for a never is not even announced.
    WoW.chatOut = {}
    T.RequestResync("Retry Surname", "test.")
    check(not chatHas("Auto-requesting"), "  nor is a resync for a never announced")

    -- Deny, then forget: the consent from /alts sync does not come back.
    freshAuth()
    slash("sync Undo Surname")
    AltStable.DenySyncPeer("Undo Surname")
    AltStable.ForgetSyncPeer("Undo Surname")
    WoW.sent = {}
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Undo Surname"); flushAll()
    eq(#WoW.sentMessages(), 0, "deny then forget leaves no leftover consent to serve them")
    deliver(streamOf("Player-Undo-", 2), "Undo Surname")
    check(not holds("Player-Undo-"), "  or to take from them")
end

do
    -- Never stored between their request and our staggered reply, while the
    -- consent from a typed /alts sync is still live: the reply is not sent.
    local function storeNever(name)
        local copy = {}
        for k, v in pairs(AltStableConfig.syncAuth or {}) do copy[k] = v end
        copy[AltStable.PeerKey(name)] = AltStable.AUTH_NEVER
        AltStable.SetConfigValue("syncAuth", copy)
    end
    freshAuth()
    AltStableDB = { ["Player-Mine-2"] = { guid = "Player-Mine-2", name = "Mine", class = "MAGE",
                                         level = 60, lastUpdate = 1000, scannedHere = true } }
    slash("sync Reply Surname")
    flushAll()
    WoW.sent = {}
    receiveUnapproved(T.MSG_REQUEST_V .. "|0", "Reply Surname")   -- reply scheduled
    storeNever("Reply Surname")
    flushAll()
    eq(#WoW.sentMessages(), 0, "a never stored before the staggered reply cancels it, consent or not")

    -- The legacy CHAR, from a peer we asked and have since refused.
    freshAuth()
    T.RequestCharacters("WHISPER", "Legacy Never", true)
    storeNever("Legacy Never")
    receiveUnapproved("CHAR|" .. T.SerializeChar({ guid = "Player-LegacyNever-1", name = "Old",
        class = "MAGE", level = 60, lastUpdate = 1000 }), "Legacy Never")
    check(AltStableDB["Player-LegacyNever-1"] == nil, "a legacy CHAR from a never is refused, asked or not")
end

------------------------------------------------------------
-- Unreachable whisper targets
------------------------------------------------------------
-- Measured on 70124: /alts sync to a character online on the OTHER faction
-- filled the chat with "No player named 'X' is currently playing." - one per
-- chunk. Addon whispers do not cross factions and the server says only "no
-- player named", so: ask first, push only if the ask got through, hide the
-- server's echo of our own traffic, and say it once, naming the faction when
-- we know it.
do
    local function notFound(name)
        local text = ERR_CHAT_PLAYER_NOT_FOUND_S:format(name)
        onEvent(T.frame, "CHAT_MSG_SYSTEM", text)
        return text
    end
    local function chunksTo(target)
        local n = 0
        for _, m in ipairs(WoW.sent) do
            if m.target == target and m.text:sub(1, #T.MSG_CHUNK_V) == T.MSG_CHUNK_V then n = n + 1 end
        end
        return n
    end

    -- Unreachable: the request goes, the push does not, one line is said.
    freshAuth()
    AltStableDB = { ["Player-Mine-3"] = { guid = "Player-Mine-3", name = "Mine", class = "MAGE",
                                         level = 60, lastUpdate = 1000, scannedHere = true } }
    slash("sync Gone Surname")
    eq(requestsTo("Gone Surname"), 1, "/alts sync asks first")
    eq(chunksTo("Gone Surname"), 0, "  and pushes nothing yet")
    local line = notFound("Gone Surname")
    notFound("Gone Surname")
    notFound("Gone Surname")
    flushAll()
    eq(chunksTo("Gone Surname"), 0, "an unreachable target is not pushed the database")
    check(WoW.chatFiltered("CHAT_MSG_SYSTEM", line), "  the server's 'no player named' is hidden")
    local said = 0
    for _, l in ipairs(WoW.chatOut) do if l:find("cannot be reached", 1, true) then said = said + 1 end end
    eq(said, 1, "  and we say so once, not once per line")
    check(chatHas("other faction"), "  naming the faction as a possible reason")

    -- A second /alts sync to the same target is told again, not left silent
    -- after "Requesting...".
    WoW.chatOut = {}
    slash("sync Gone Surname")
    notFound("Gone Surname")
    flushAll()
    check(chatHas("cannot be reached"), "a repeated /alts sync is told again")
    eq(chunksTo("Gone Surname"), 0, "  and still pushes nothing")

    -- Known to be on the other faction: say exactly that. The PLAYER is the
    -- Alliance side here, so the line is read from UnitFactionGroup - the
    -- stub's default is Horde and would pass a hard-coded answer.
    freshAuth()
    WoW.faction = "Alliance"
    AltStableDB = {
        ["Player-Mine-4"] = { guid = "Player-Mine-4", name = "Mine", class = "MAGE",
                              level = 60, lastUpdate = 1000, scannedHere = true },
        ["Player-Horde-1"] = { guid = "Player-Horde-1", name = "Merrowind Morwenna", class = "MAGE",
                               level = 60, lastUpdate = 1000, faction = "Horde" },
    }
    slash("sync Merrowind Morwenna")
    local mm = notFound("Merrowind Morwenna")
    flushAll()
    check(chatHas("Merrowind Morwenna is Horde and you are Alliance"),
          "a target we know is on the other faction is named as such")
    eq(chunksTo("Merrowind Morwenna"), 0, "  and is not pushed the database")
    check(WoW.chatFiltered("CHAT_MSG_SYSTEM", mm), "  and the server's line is hidden")

    -- Same faction, known: offline is the only explanation left.
    AltStableDB["Player-Horde-1"].faction = "Alliance"
    WoW.chatOut = {}
    slash("sync Merrowind Morwenna")
    notFound("Merrowind Morwenna")
    flushAll()
    check(chatHas("they are offline"), "a same-faction target is said to be offline")
    check(not chatHas("other faction"), "  without suggesting the other faction")
    WoW.faction = "Horde"

    -- The wait starts when the request LEAVES. ChatThrottleLib holding the
    -- request (bandwidth, start-up throttle) must not let the push be queued
    -- before the server has had anything to refuse.
    local function donesTo(target)
        local n = 0
        for _, m in ipairs(WoW.sent) do
            if m.target == target and m.text:sub(1, #T.MSG_DONE_V) == T.MSG_DONE_V then n = n + 1 end
        end
        return n
    end
    freshAuth()
    AltStableDB = { ["Player-Mine-6"] = { guid = "Player-Mine-6", name = "Mine", class = "MAGE",
                                         level = 60, lastUpdate = 1000, scannedHere = true } }
    WoW.ctlDefer = true
    slash("sync Held Surname")
    flushAll()                               -- three seconds and more pass
    eq(#WoW.ctlQueue, 1, "a request CTL is still holding: only the request is queued")
    WoW.ctlDrain()                           -- it leaves now
    notFound("Held Surname")                 -- and is refused
    flushAll()
    WoW.ctlDrain()
    eq(chunksTo("Held Surname"), 0, "  so a refused request never had the database queued behind it")
    WoW.ctlDefer = false

    freshAuth()
    AltStableDB = { ["Player-Mine-7"] = { guid = "Player-Mine-7", name = "Mine", class = "MAGE",
                                         level = 60, lastUpdate = 1000, scannedHere = true } }
    WoW.ctlDefer = true
    slash("sync Late Surname")
    flushAll()
    WoW.ctlDrain()                           -- the request leaves late, and nobody refuses it
    WoW.ctlDefer = false
    flushAll()
    eq(donesTo("Late Surname"), 1, "  and a late request that goes through is still followed by the push")

    -- Each /alts sync is its own attempt. A retry does not erase the first
    -- attempt's failure, and the two do not both push.
    freshAuth()
    AltStableDB = { ["Player-Mine-8"] = { guid = "Player-Mine-8", name = "Mine", class = "MAGE",
                                         level = 60, lastUpdate = 1000, scannedHere = true } }
    slash("sync Twice Surname")
    notFound("Twice Surname")                -- the first attempt is refused
    slash("sync Twice Surname")              -- retried before its timer fires
    flushAll()
    eq(donesTo("Twice Surname"), 1, "a retry pushes once, and the refused first attempt not at all")

    freshAuth()
    AltStableDB = { ["Player-Mine-9"] = { guid = "Player-Mine-9", name = "Mine", class = "MAGE",
                                         level = 60, lastUpdate = 1000, scannedHere = true } }
    slash("sync Double Surname")
    slash("sync Double Surname")
    flushAll()
    eq(donesTo("Double Surname"), 1, "two quick /alts sync to a reachable peer push one database")

    -- One ChatThrottleLib queue per destination: v32's default is one per
    -- prefix, which made every peer wait behind a push to any one of them.
    freshAuth()
    T.RequestCharacters("WHISPER", "Qa Surname", true)
    T.RequestCharacters("WHISPER", "Qb Surname", true)
    local qa, qb
    for _, m in ipairs(WoW.sent) do
        if m.target == "Qa Surname" then qa = m.queue end
        if m.target == "Qb Surname" then qb = m.queue end
    end
    check(qa and qb and qa ~= qb, "each destination gets its own send queue: "
          .. tostring(qa) .. " / " .. tostring(qb))

    -- A chunk the server throttles is held and retried, in order - not lost.
    freshAuth()
    AltStableDB = {}
    seedBig("Player-Thr-", 3)
    WoW.sendResults = { 0, 3 }               -- the second message is throttled
    T.SendFullDatabase("WHISPER", "Thr Surname")
    local before = #WoW.sent
    WoW.ctlDrain()
    local wire = {}
    for _, m in ipairs(WoW.sent) do if m.target == "Thr Surname" then wire[#wire + 1] = m.text end end
    check(#wire > before, "a throttled chunk is held, then sent when the queue drains")
    local seqs, inOrder = {}, true
    for _, m in ipairs(wire) do
        local seq = tonumber(m:match("^" .. T.MSG_CHUNK_V .. "|%d+|(%d+)/"))
        if seq then
            if seqs[#seqs] and seq ~= seqs[#seqs] + 1 then inOrder = false end
            seqs[#seqs + 1] = seq
        end
    end
    check(inOrder and seqs[1] == 1, "  and every chunk arrives once, in order: " .. table.concat(seqs, ","))
    AltStableDB = {}
    AltStableConfig.whitelist = { "Thr Surname" }   -- the receiving side approves them
    deliver(wire, "Thr Surname")
    check(holds("Player-Thr-"), "  so the peer reassembles it")

    -- TargetOffline AT SEND TIME: the same as the chat line - no push, one line.
    freshAuth()
    AltStableDB = { ["Player-Mine-10"] = { guid = "Player-Mine-10", name = "Mine", class = "MAGE",
                                          level = 60, lastUpdate = 1000, scannedHere = true } }
    WoW.sendResults = { 12 }
    slash("sync Offline Surname")
    flushAll()
    eq(chunksTo("Offline Surname"), 0, "a TargetOffline result for the request: nothing pushed")
    check(chatHas("cannot be reached"), "  and the player is told")

    -- Refused at send for any other reason: no push, and the player is told
    -- rather than left at "Requesting...".
    freshAuth()
    AltStableDB = { ["Player-Mine-11"] = { guid = "Player-Mine-11", name = "Mine", class = "MAGE",
                                          level = 60, lastUpdate = 1000, scannedHere = true } }
    WoW.sendResults = { 9 }
    slash("sync Failed Surname")
    flushAll()
    eq(chunksTo("Failed Surname"), 0, "a request refused at send: nothing pushed")
    check(chatHas("could not be sent"), "  and the player is told")

    -- A message refused at send is not stamped: no echo will follow it, so a
    -- "no player named" for that character is not taken for ours.
    freshAuth()
    WoW.sendResults = { 9 }
    T.RequestCharacters("WHISPER", "Refused Surname", true)
    check(not WoW.chatFiltered("CHAT_MSG_SYSTEM", ERR_CHAT_PLAYER_NOT_FOUND_S:format("Refused Surname")),
          "a message refused at send leaves the chat line alone")

    -- A name that is not one: said, not "set to never".
    freshAuth()
    slash("sync -Realm")
    check(chatHas("Not a name I can use"), "/alts sync with no name part says so")

    -- Reachable: no answer from the server, so the push follows.
    freshAuth()
    AltStableDB = { ["Player-Mine-5"] = { guid = "Player-Mine-5", name = "Mine", class = "MAGE",
                                         level = 60, lastUpdate = 1000, scannedHere = true } }
    slash("sync Here Surname")
    flushAll()
    check(chunksTo("Here Surname") > 0, "a reachable target is pushed the database after the request")

    -- Not ours: someone we never whispered, or long after we did.
    freshAuth()
    local other = ERR_CHAT_PLAYER_NOT_FOUND_S:format("Random Person")
    check(not WoW.chatFiltered("CHAT_MSG_SYSTEM", other),
          "'no player named' for someone we never messaged is left alone")
    T.RequestCharacters("WHISPER", "Old Surname", true)
    WoW.now = WoW.now + 11
    check(not WoW.chatFiltered("CHAT_MSG_SYSTEM", ERR_CHAT_PLAYER_NOT_FOUND_S:format("Old Surname")),
          "  and so is one long after our last message to them")

    -- Automatic traffic (a login request to an offline peer): hidden, and no
    -- line of ours either - nobody asked.
    freshAuth({ whitelist = { "Asleep Surname" } })
    T.RequestCharacters("WHISPER", "Asleep Surname", true)
    WoW.chatOut = {}
    local auto = notFound("Asleep Surname")
    check(WoW.chatFiltered("CHAT_MSG_SYSTEM", auto), "a login request's 'no player named' is hidden")
    check(not chatHas("cannot be reached"), "  and not replaced by a line of ours")

    -- A SECRET system message (seen on 70790): type() says "string", but any
    -- method call on it throws. The stub's WoW.secret is a coroutine, so this
    -- marks a real string secret and makes indexing it throw, like the client.
    -- It is even our own echo's text: unreadable still means left alone.
    freshAuth({ whitelist = { "Hidden Surname" } })
    T.RequestCharacters("WHISPER", "Hidden Surname", true)
    local secretLine = ERR_CHAT_PLAYER_NOT_FOUND_S:format("Hidden Surname")
        .. " |Hplayer:Hidden Surname|h"
    local stringMeta = getmetatable("")
    local realIndex, realPredicate = stringMeta.__index, issecretvalue
    stringMeta.__index = function(s, k)
        if s == secretLine then
            error("attempt to index local 'text' (a secret string value, while execution tainted by 'AltStable')")
        end
        return realIndex[k]
    end
    issecretvalue = function(v) return v == secretLine or realPredicate(v) end
    dofile("Compat.lua")                                  -- it holds the predicate it loaded with
    local okEvent, errEvent = pcall(onEvent, T.frame, "CHAT_MSG_SYSTEM", secretLine)
    local okFilter, hidden = pcall(WoW.chatFiltered, "CHAT_MSG_SYSTEM", secretLine)
    stringMeta.__index, issecretvalue = realIndex, realPredicate
    dofile("Compat.lua")
    check(okEvent, "a secret system message does not break the event handler: " .. tostring(errEvent))
    check(okFilter, "  nor the chat filter: " .. tostring(hidden))
    check(okFilter and not hidden, "  and the filter leaves it shown")
end

------------------------------------------------------------
-- #58, #198: your own other accounts, and the whisper paths beside them
------------------------------------------------------------
-- The library route itself - the handshake, requests, replies, the gates - is
-- tests/test_accountsync.lua. What stays here goes through this file's whisper
-- helpers: the stream rules the legacy Battle.net channel no longer shares
-- (#206), and the camps, which ride only to and from our own account.
--
-- "Our own account" is a peer on the library: a stand-in instance lists it,
-- and a CAP8 answer from it says it runs AltStable. Its SendTo refuses, so
-- what we send it falls back to whispers, which this file reads.
do
    local L = T.LibSync
    local realInst = L.inst
    local fake = { messages = true, peers = {} }
    function fake.SendTo() return nil end
    function fake.Peers() return fake.peers end
    local function ownOnLibrary(name, guid)
        L.inst = fake
        L.Forget()
        local p = { name = name, guid = guid or ("Player-4613-" .. #fake.peers + 8),
                    realm = "Classic Beta PvP2", faction = "Alliance" }
        fake.peers = { p }
        L.OnMessage(L.MSG_CAP .. "|1", p)
        flushAll()
        return p
    end
    local function offLibrary()
        fake.peers = {}
        L.Forget()
        L.inst = realInst
    end
    local function mine()
        AltStableDB = { ["Player-Mine-58"] = { guid = "Player-Mine-58", name = "Mine", class = "MAGE",
                                              level = 60, lastUpdate = 1000, scannedHere = true } }
    end

    -- One peer, one buffer: a whisper sender with and without its realm, in
    -- different case, is one stream.
    freshAuth({ whitelist = { "Mixed Case" } })
    local chunks, done = splitWire(streamOf("Player-MC-", 3))
    receiveUnapproved(chunks[1], "Mixed Case")
    for i = 2, #chunks do receiveUnapproved(chunks[i], "mixed case-OtherRealm") end
    receiveUnapproved(done, "MIXED CASE")
    flushAll()
    check(holds("Player-MC-"), "Name, name-Realm and NAME are one stream")
    eq(T.BufferedStreams(), 0, "  in one buffer, now finished")

    -- A whisper stream id seen again (a client that restarts its ids on
    -- /reload) is a new stream, not a late one.
    freshAuth({ whitelist = { "Old Client" } })
    local again = streamOf("Player-OC-", 2)
    WoW.chatOut = {}
    deliver(again, "Old Client")
    deliver(again, "Old Client")
    local completes = 0
    for _, e in ipairs(AltStable.SyncLogLines()) do if e.msg:find("Sync with Old Client complete", 1, true) then completes = completes + 1 end end
    eq(completes, 2, "a whisper stream id seen again is taken as a new stream")

    -- A DONE with no stream behind it starts nothing (#206: only Battle.net
    -- delivery could put a DONE first): no buffer, no "no data", no resync.
    freshAuth({ whitelist = { "Lone Done" } })
    chunks, done = splitWire(streamOf("Player-LN-", 2))
    WoW.sent, WoW.chatOut = {}, {}
    receiveUnapproved(done, "Lone Done")
    flushAll()
    eq(T.BufferedStreams(), 0, "a DONE that came alone keeps no buffer")
    check(not chatHas("no data arrived") and not chatHas("incomplete"), "  and is not called incomplete")
    eq(requestsTo("Lone Done"), 0, "  and asks for no resync")
    -- Nor does it wait for the chunks: they arriving after it is a new stream
    -- with no DONE, left to the stall watch.
    deliver(chunks, "Lone Done")
    check(not holds("Player-LN-"), "  chunks after their DONE are not finished by it")
    T.ResetSyncState()                            -- that half stream's buffer

    -- An explicit Battle.net request with no library route sends nothing at all.
    freshAuth()
    WoW.sent = {}
    T.RequestCharacters("BNET", "Nobody Here", true)
    eq(#WoW.sent, 0, "a Battle.net request with no route never falls back to a whisper")

    -- Forgetting an own account says what really keeps it trusted.
    freshAuth()
    ownOnLibrary("Karvel Test")
    AltStable.DenySyncPeer("Karvel Test")
    WoW.chatOut = {}
    AltStable.ForgetSyncPeer("Karvel Test")
    check(chatHas("your own account on") and not chatHas("on your whitelist"),
          "forgetting an own account names Battle.net, not the whitelist")

    -- The Roster, which says what a camp with no backdrop of its own shows, is
    -- not loaded in this file: a stand-in, as it would answer (chosen default,
    -- else the built-in first). Taken away again below, to test without it.
    AltStable.DefaultCampBackdrop = function()
        return (AltStableConfig and AltStableConfig.rosterScene) or "felwood"
    end

    -- Camps and the list order ride to, and only from, our own other account
    -- (#171): after the last record, through the real send and receive paths.
    do
        freshAuth()
        ownOnLibrary("Karvel Test")
        local function senderSide()
            mine()
            -- Another account's characters: one in a camp, one not. Only this
            -- account's are sent - except a camp member's record (#172 review).
            AltStableDB["Player-4613-77"] = { guid = "Player-4613-77", name = "Campmate", class = "MAGE",
                                              level = 60, account = 5, lastUpdate = 1000 }
            AltStableDB["Player-4613-88"] = { guid = "Player-4613-88", name = "Bystander", class = "MAGE",
                                              level = 60, account = 5, lastUpdate = 1000 }
            AltStableConfig.accountNumber = 2
            AltStableConfig.rosterCamps = {
                { id = 3, name = "Raid; night, 100%", backdrop = "Nagrand",
                  members = { "Player-Mine-58", "Player-4613-77" } },
                { id = 7, name = "Bank", members = {} },
            }
            AltStableConfig.rosterCampsStamp = 5000
            AltStableConfig.rosterListOrder = { "Player-4613-90", "Player-4613-91" }
            AltStableConfig.rosterListOrderStamp = 5100
        end
        local function wireTo(target)
            senderSide()
            WoW.sent = {}
            T.SendFullDatabase("WHISPER", target); flushAll()
            return WoW.sentMessages()
        end
        local function receiverSide(cfg)
            AltStableConfig = cfg or {}
            AltStableConfig.peerWatermarks = {}
            AltStableDB = {}
        end
        local seeded = { { id = 1, name = "Camp 1", members = { "Player-Mine-58" } } }

        -- Own account, our automatic first camp: theirs replaces it, whole.
        local wire = wireTo("Karvel Test")
        receiverSide({ rosterCamps = seeded, rosterCampsAuto = true, rosterCamp = 1, rosterCampNextId = 1 })
        for _, m in ipairs(wire) do receive(m, "Karvel Test") end
        flushAll()
        local got = AltStable.GetCamps()
        eq(#got, 2, "own account: its camps arrive")
        eq(got[1].name, "Raid; night, 100%", "  a name with the format's own characters survives")
        eq(got[1].backdrop, "Nagrand", "  with its backdrop")
        eq(table.concat(got[1].members, ","), "Player-Mine-58,Player-4613-77", "  and its members, in order")
        eq(got[2].id, 7, "  ids are kept")
        eq(AltStableConfig.rosterCampsStamp, 5000, "  and the stamp")
        eq(AltStableConfig.rosterCampsAuto, nil, "  the automatic first camp stops topping itself up")
        eq(AltStableConfig.rosterCampNextId, 7, "  a new camp will not reuse a synced id")
        eq(AltStable.SelectedCamp().id, 3, "  a shown camp that is gone falls back to the first")
        eq(table.concat(AltStable.GetListOrder(), ","), "Player-4613-90,Player-4613-91",
           "  the campless order arrives too")
        eq(AltStableConfig.rosterListOrderStamp, 5100, "  with its stamp")
        check(AltStableDB["Player-Mine-58"] ~= nil, "  and the characters still merge")
        check(AltStableDB["Player-4613-77"] ~= nil, "  a camp member from another account comes with it")
        check(AltStableDB["Player-4613-88"] == nil, "  but not the rest of that account")
        AltStable.PruneCamps(AltStableDB)
        eq(#AltStable.GetCamps()[1].members, 2, "  so pruning keeps every member")

        -- Our own newer choice is not overwritten by an older one.
        wire = wireTo("Karvel Test")
        local ours = { { id = 4, name = "Mine", members = {} } }
        receiverSide({ rosterCamps = ours, rosterCampsStamp = 6000,
                       rosterListOrder = { "Player-4613-99" }, rosterListOrderStamp = 6000 })
        for _, m in ipairs(wire) do receive(m, "Karvel Test") end
        flushAll()
        eq(AltStable.GetCamps()[1].name, "Mine", "an older synced camp list loses to ours")
        eq(table.concat(AltStable.GetListOrder(), ","), "Player-4613-99", "  and an older order")

        -- Nothing to send while the camps are only the automatic first one.
        receiverSide({ rosterCamps = seeded, rosterCampsAuto = true })
        eq(#AltStable.CampSyncLines(), 0, "an automatic first camp nobody touched is not sent")

        -- A friend's sync carries none: the sender leaves them out...
        wire = wireTo("Friend Person")
        receiverSide({ rosterCamps = seeded, rosterCampsAuto = true })
        for _, m in ipairs(wire) do receive(m, "Karvel Test") end
        flushAll()
        eq(AltStable.GetCamps()[1].name, "Camp 1", "camps are not sent to someone else's account")
        check(AltStableDB["Player-Mine-58"] ~= nil, "  though the characters are")
        check(AltStableDB["Player-4613-77"] == nil, "  and no other account's camp member")
        -- ...and the receiver ignores them from anyone else.
        wire = wireTo("Karvel Test")
        receiverSide({ rosterCamps = seeded, rosterCampsAuto = true })
        for _, m in ipairs(wire) do receive(m, "Friend Person") end
        flushAll()
        eq(AltStable.GetCamps()[1].name, "Camp 1", "camps from someone else's account are ignored")
        eq(#AltStable.GetListOrder(), 0, "  and so is their order")
        check(AltStableDB["Player-Mine-58"] ~= nil, "  though their characters merge")
    end

    -- 50 camps at most (#427): a sync carries no more, here or in an older
    -- client, which cuts a longer list - and the cut copy came back.
    do
        local function list(n, prefix)
            local t = {}
            for i = 1, n do t[i] = { id = i, name = prefix .. i, members = {} } end
            return t
        end
        local A = { rosterCamps = list(51, "A"), rosterCampsStamp = 8000, rosterCampNextId = 51 }
        local B = { rosterCamps = list(3, "B"), rosterCampsStamp = 7000, rosterCampNextId = 3 }
        local function as(cfg, fn)
            local held = AltStableConfig
            AltStableConfig = cfg
            local r = fn()
            AltStableConfig = held
            return r
        end
        local function campsLine(cfg)
            for _, l in ipairs(as(cfg, AltStable.CampSyncLines)) do
                if l:find("^==CAMPS1==:") then return l end
            end
        end
        check(campsLine(A) == nil, "#427: a list of 51 camps (made before the limit) is not sent")
        WoW.now = 9000
        as(B, function() return AltStable.RenameCamp(1, "Renamed") end)
        local fromB = campsLine(B)
        check(fromB ~= nil and B.rosterCampsStamp == 9000, "  the other account renames one: a newer list")
        check(not as(A, function() return AltStable.ApplyCampSyncLine(fromB) end),
              "  which the account holding 51 refuses")
        eq(#A.rosterCamps, 51, "  so it keeps its 51 camps")
        eq(A.rosterCampsStamp, 8000, "  and its stamp")
        eq(B.rosterCamps[1].name, "Renamed", "  and the other keeps its own")
        WoW.now = 9500
        as(A, function() return AltStable.DeleteCamp(51) end)
        local fromA = campsLine(A)
        check(fromA ~= nil, "  back to 50: the list goes again")
        check(as(B, function() return AltStable.ApplyCampSyncLine(fromA) end), "  and, newer, is taken whole")
        eq(#B.rosterCamps, 50, "  all 50 of them")
        local nextId = A.rosterCampNextId
        eq(as(A, function() return AltStable.CreateCamp("One more", {}) end), nil, "a 51st camp is not made")
        eq(#A.rosterCamps, 50, "  the list is unchanged")
        eq(A.rosterCampNextId, nextId, "  and no id is spent")
        check(not as(A, AltStable.CanCreateCamp), "  CanCreateCamp says so")
        local chunks = {}
        for i = 1, 51 do chunks[i] = i .. ",Far" .. i .. ",," end
        local big = "==CAMPS1==:99999;" .. table.concat(chunks, ";")
        check(not as(B, function() return AltStable.ApplyCampSyncLine(big) end),
              "a received list of 51 is refused whole, not cut")
        eq(#B.rosterCamps, 50, "  the camps here stay")
        eq(B.rosterCampsStamp, A.rosterCampsStamp, "  with their stamp")
        WoW.now = 7000
    end

    -- An equal stamp with different contents (#428): the greater text wins on
    -- both sides, so two accounts meet instead of refusing each other for good.
    do
        local function as(cfg, fn)
            local held = AltStableConfig
            AltStableConfig = cfg
            local r = fn()
            AltStableConfig = held
            return r
        end
        local function lineOf(cfg, prefix)
            for _, l in ipairs(as(cfg, AltStable.CampSyncLines)) do
                if l:sub(1, #prefix) == prefix then return l end
            end
        end
        local function swap(A, B, prefix)
            local fromA, fromB = lineOf(A, prefix), lineOf(B, prefix)
            local tookB = as(B, function() return AltStable.ApplyCampSyncLine(fromA) end)
            local tookA = as(A, function() return AltStable.ApplyCampSyncLine(fromB) end)
            return tookA, tookB
        end
        -- Camps from before the stamps: both at the synthetic 1.
        local A = { rosterCamps = { { id = 1, name = "North", members = {} } } }
        local B = { rosterCamps = { { id = 1, name = "South", members = {} } } }
        eq(lineOf(A, "==CAMPS1=="), "==CAMPS1==:1;1,North,felwood", "#428: the camps line is unchanged on the wire")
        local tookA, tookB = swap(A, B, "==CAMPS1==")
        check(tookA and not tookB, "  North vs South at stamp 1: the greater text is taken, by one side only")
        eq(A.rosterCamps[1].name .. "/" .. B.rosterCamps[1].name, "South/South", "  both end the same")
        tookA, tookB = swap(A, B, "==CAMPS1==")
        check(not tookA and not tookB, "  and the next exchange changes nothing")
        -- The campless order, the same.
        A = { rosterListOrder = { "Player-1-1", "Player-1-2" } }
        B = { rosterListOrder = { "Player-1-2", "Player-1-1" } }
        eq(lineOf(A, "==ORDER1=="), "==ORDER1==:1;Player-1-1,Player-1-2", "  the order line is unchanged on the wire")
        tookA, tookB = swap(A, B, "==ORDER1==")
        check(tookA and not tookB, "  two orders at stamp 1: one side takes the other's")
        eq(table.concat(A.rosterListOrder, ",") .. "/" .. table.concat(B.rosterListOrder, ","),
           "Player-1-2,Player-1-1/Player-1-2,Player-1-1", "  both end the same")
        tookA, tookB = swap(A, B, "==ORDER1==")
        check(not tookA and not tookB, "  and the next exchange changes nothing")
        -- 501 entries against the same first 500: a receiver keeps 500, so
        -- both compare those and agree there is nothing to do.
        local long, short = {}, {}
        for i = 1, 501 do long[i] = "Player-2-" .. i end
        for i = 1, 500 do short[i] = long[i] end
        A = { rosterListOrder = long, rosterListOrderStamp = 5 }
        B = { rosterListOrder = short, rosterListOrderStamp = 5 }
        local _, commas = lineOf(A, "==ORDER1=="):gsub(",", "")
        eq(commas, 500, "  501 entries: all of them still go")
        tookA, tookB = swap(A, B, "==ORDER1==")
        check(not tookA and not tookB, "  against the same first 500: equal, both ways")
        eq(#A.rosterListOrder .. "/" .. #B.rosterListOrder, "501/500", "  and nothing is written")
        -- Ours is compared as a receiver would hold it: a repeat, or a name
        -- the parse cleans, is no difference to act on.
        A = { rosterListOrder = { "Player-3-1", "Player-3-1", "Player-3-3" }, rosterListOrderStamp = 6 }
        B = { rosterListOrder = { "Player-3-1", "Player-3-3" }, rosterListOrderStamp = 6 }
        tookA, tookB = swap(A, B, "==ORDER1==")
        check(not tookA and not tookB, "  a repeated entry here is not a difference")
        A = { rosterCamps = { { id = 1, name = "No	rth", members = {} } }, rosterCampsStamp = 6 }
        B = { rosterCamps = { { id = 1, name = "North", members = {} } }, rosterCampsStamp = 6 }
        tookA, tookB = swap(A, B, "==CAMPS1==")
        check(not tookA and not tookB, "  nor a camp name the parse cleans")
    end

    -- A player's change is stamped; an automatic one is not (#171).
    do
        AltStableConfig = {}
        AltStableDB = {}
        WoW.now = 7000
        AltStable.SeedCamp({ "Player-Mine-58" })
        eq(AltStableConfig.rosterCampsStamp, nil, "the automatic first camp is not stamped")
        AltStable.RefreshSeededCamp({ "Player-Mine-58", "Player-4613-77" })
        eq(AltStableConfig.rosterCampsStamp, nil, "  nor its top-up")
        local id = AltStable.CreateCamp("Two", {})
        eq(AltStableConfig.rosterCampsStamp, 7000, "making a camp is stamped")
        WoW.now = 7100
        AltStable.RenameCamp(id, "Renamed")
        eq(AltStableConfig.rosterCampsStamp, 7100, "  renaming one too")
        AltStable.SetListOrder({ "Player-4613-77" })
        eq(AltStableConfig.rosterListOrderStamp, 7100, "  and reordering the campless")
        WoW.now = 7200
        AltStable.PruneCamps({})
        eq(AltStableConfig.rosterCampsStamp, 7100, "  but pruning gone characters is not")

        -- A change that changes nothing is not stamped (#172 review).
        WoW.now = 7300
        AltStable.SetCampBackdrop(id, AltStable.GetCamp(id).backdrop)
        AltStable.MoveCamp(id, 2)
        eq(AltStableConfig.rosterCampsStamp, 7100, "a no-change Apply or move is not stamped")
        AltStable.SetListOrder({ "Player-4613-77" })
        eq(AltStableConfig.rosterListOrderStamp, 7100, "  nor the same order again")

        -- A stamp adopted from a clock running ahead is never undercut (#172 review).
        AltStableConfig.rosterCampsStamp = 9000
        AltStable.RenameCamp(id, "After a fast clock")
        eq(AltStableConfig.rosterCampsStamp, 9001, "an edit after a fast clock's stamp still beats it")

        -- Renaming the automatic camp does not make it a choice (#172 review).
        AltStableConfig = {}
        local auto = AltStable.SeedCamp({ "Player-Mine-58" })
        AltStable.RenameCamp(auto, "Still automatic")
        eq(AltStableConfig.rosterCampsStamp, nil, "renaming the automatic camp is not stamped")
        eq(#AltStable.CampSyncLines(), 0, "  so it is still not sent")

        -- Camps chosen before stamps existed are the player's: sent, oldest.
        AltStableConfig = { rosterCamps = { { id = 2, name = "Old", members = {} } } }
        local lines = AltStable.CampSyncLines()
        eq(lines[1], "==CAMPS1==:1;2,Old,felwood", "camps chosen before stamps are sent as the oldest choice")
        check(AltStable.ApplyCampSyncLine("==CAMPS1==:2;3,Newer,"), "  and any stamped list beats them")
    end

    -- Garbage on the camp lines is refused or cleaned, never stored raw.
    do
        AltStableConfig = {}
        check(not AltStable.ApplyCampSyncLine("==CAMPS1==:abc;1,x"), "a camp line with no stamp is refused")
        check(AltStable.ApplyCampSyncLine("==CAMPS1==:10;0,zero;2,Ok,,bad guid!,Player-1,Player-1,"
            .. "Player-2,Player-3,Player-4,Player-5;2,dupe"), "a camp line is read")
        local c = AltStable.GetCamps()
        eq(#c, 1, "  a zero id and a repeated id are dropped")
        eq(table.concat(c[1].members, ","), "Player-1,Player-2,Player-3,Player-4",
           "  members: no bad guid, no repeat, four at most")
        check(AltStable.ApplyCampSyncLine("==CAMPS1==:11;5," .. ("x"):rep(200)), "a long name is read")
        eq(AltStable.GetCamps()[1].name, "Camp 5", "  and replaced, not stored")
        local accented = ("\195\169"):rep(30)          -- 30 letters, 60 bytes
        check(AltStable.ApplyCampSyncLine("==CAMPS1==:12;5," .. accented), "a name of accented letters is read")
        eq(AltStable.GetCamps()[1].name, accented, "  and kept: 32 letters is not 32 bytes")
        check(AltStable.ApplyCampSyncLine("==CAMPS1==:13;5,N,,Creature-0-1,123,Player-9"), "a line with odd guids")
        eq(table.concat(AltStable.GetCamps()[1].members, ","), "Player-9", "  only a character's guid takes a seat")
        AltStableConfig.rosterCamps[1].pets = "kept"
        check(AltStable.ApplyCampSyncLine("==CAMPS1==:14;5,N2;6,Other"), "a newer list for the same camp")
        eq(AltStable.GetCamps()[1].pets, "kept", "  keeps a field this build does not send")
        eq(AltStable.GetCamps()[2].pets, nil, "  and does not invent it on another camp")
        check(not AltStable.ApplyCampSyncLine("==CAMPS==:99;5,Unversioned"), "a line without its version is ignored")

        -- A camp with no backdrop of its own shows the account's default, which
        -- is not synced: it travels as the one it shows (#172, Codex).
        AltStableConfig = { rosterScene = "elwynn" }
        local made = AltStable.CreateCamp("Plus button", {})
        AltStable.CreateCamp("Own backdrop", {}, "nagrand")
        check(AltStable.GetCamp(made).backdrop == nil, "the setup: a camp made with + has no backdrop of its own")
        local sent = AltStable.CampSyncLines()
        AltStableConfig = { rosterScene = "felwood" }
        for _, line in ipairs(sent) do AltStable.ApplyCampSyncLine(line) end
        eq(AltStable.GetCamp(made).backdrop, "elwynn", "  it arrives with the sender's default, not ours")
        eq(AltStable.GetCamps()[2].backdrop, "nagrand", "  a camp's own backdrop still wins over the default")
        -- A sender with no default at all: test_roster, where the backdrops are.
    end

    -- The Roster switched off (#172, Codex): nothing can say what a camp with
    -- no backdrop of its own shows, so the camps wait for a sync with it on.
    -- Through the real send path, to our own account.
    do
        local resolver = AltStable.DefaultCampBackdrop
        AltStable.DefaultCampBackdrop = nil
        freshAuth()
        ownOnLibrary("Karvel Test")
        mine()
        AltStableConfig.rosterCamps = { { id = 1, name = "Saved camp", members = { "Player-Mine-58" } } }
        AltStableConfig.rosterCampsStamp = 5000
        AltStableConfig.rosterListOrder = { "Player-4613-90" }
        AltStableConfig.rosterListOrderStamp = 5000
        local lines = AltStable.CampSyncLines()
        eq(#lines, 1, "Roster off: only one line is ready to send")
        check(lines[1] and lines[1]:find(AltStable.ORDER_LINE, 1, true) == 1, "  the campless order, which has no backdrop")
        WoW.sent = {}
        T.SendFullDatabase("WHISPER", "Karvel Test"); flushAll()
        local wire = WoW.sentMessages()
        AltStableConfig = { peerWatermarks = {}, rosterScene = "elwynn" }
        AltStableDB = {}
        for _, m in ipairs(wire) do receive(m, "Karvel Test") end
        flushAll()
        eq(#AltStable.GetCamps(), 0, "  no camp arrives with a backdrop nobody could resolve")
        eq(table.concat(AltStable.GetListOrder(), ","), "Player-4613-90", "  the order does")
        AltStable.DefaultCampBackdrop = resolver
        AltStableConfig = { rosterCamps = { { id = 1, name = "Saved camp", members = {} } }, rosterCampsStamp = 5000 }
        check(AltStable.CampSyncLines()[1]:find(AltStable.CAMPS_LINE, 1, true) == 1,
              "  and the camps go with the next sync made with the Roster on")
    end
    AltStable.DefaultCampBackdrop = nil

    -- Settings and the forgotten list ride to our own other account too, when
    -- the player chose to sync them - through the real send and receive paths.
    do
        local GONE, BACK, KEPT = "Player-4613-95", "Player-4613-96", "Player-4613-97"
        local function senderSide()
            freshAuth()
            ownOnLibrary("Karvel Test")
            mine()
            AltStableConfig.syncSettings = true
            AltStableConfig.theme = "class"
            AltStableConfig.hiddenCharacters = { ["Player-4613-90"] = true }
            AltStableConfig.favouriteCharacters = {}
            AltStableConfig.prefsStamps = { appearance = 5000, characters = 5000 }
            AltStableConfig.forgottenCharacters = {
                [GONE] = { at = 4000, forgottenAt = 4000, name = "Gone, One" },
                [KEPT] = { at = 4000, forgottenAt = 4000, name = "Played Since" },
            }
            AltStableConfig.unforgottenCharacters = { [BACK] = { at = 4500, name = "Back One" } }
        end
        local function wireTo(target)
            senderSide()
            WoW.sent = {}
            T.SendFullDatabase("WHISPER", target); flushAll()
            return WoW.sentMessages()
        end
        local function receiverSide(on)
            AltStableConfig = { syncSettings = on, theme = "dark", peerWatermarks = {},
                                forgottenCharacters = { [BACK] = { at = 4000, forgottenAt = 4000, name = "Back One" } } }
            AltStableDB = {
                [GONE] = { guid = GONE, name = "Gone, One", class = "MAGE", level = 60, lastUpdate = 3000 },
                [KEPT] = { guid = KEPT, name = "Played Since", class = "MAGE", level = 60, lastUpdate = 4200 },
            }
            WoW.chatOut = {}
        end

        local wire = wireTo("Karvel Test")
        receiverSide(true)
        for _, m in ipairs(wire) do receive(m, "Karvel Test") end
        flushAll()
        eq(AltStableConfig.theme, "class", "settings sync: a newer appearance arrives")
        eq(AltStableConfig.prefsStamps.appearance, 5000, "  with its stamp, not a new one")
        check(AltStableConfig.hiddenCharacters["Player-4613-90"], "  the hidden list arrives")
        check(AltStable.IsCharacterForgotten(GONE), "  a forget arrives")
        check(AltStableDB[GONE] == nil, "  and drops the record")
        eq(AltStableConfig.forgottenCharacters[GONE].name, "Gone, One", "  keeping the name")
        eq(AltStableConfig.forgottenCharacters[GONE].forgottenAt, 4000, "  and the forget's own stamp, so it echoes back unchanged")
        check(not AltStable.IsCharacterForgotten(KEPT), "  but not over a character played since")
        check(AltStableDB[KEPT] ~= nil, "  which keeps its record")
        check(not AltStable.IsCharacterForgotten(BACK), "  a newer unforget lets a character back")
        eq(AltStableConfig.unforgottenCharacters[BACK].at, 4500, "  with the unforget's own stamp")
        check(chatHas("Settings from Karvel Test: characters, appearance, 1 forgotten, 1 let back."),
              "  and says so once")
        local mark
        for _, v in pairs(AltStableConfig.peerWatermarks) do mark = v end
        eq(mark, nil, "  a character let back keeps the watermarks reset, for its full record")

        -- A synced forget drops the character from our hidden list, as the
        -- player's does - but that is not the player changing the list.
        wire = wireTo("Karvel Test")
        receiverSide(true)
        AltStableConfig.hiddenCharacters = { [GONE] = true }
        AltStableConfig.prefsStamps = { characters = 9000 }
        for _, m in ipairs(wire) do receive(m, "Karvel Test") end
        flushAll()
        eq(AltStableConfig.hiddenCharacters[GONE], nil, "a synced forget unhides the character")
        eq(AltStableConfig.prefsStamps.characters, 9000, "  without stamping our hidden list")

        -- Off here: nothing taken.
        receiverSide(nil)
        for _, m in ipairs(wire) do receive(m, "Karvel Test") end
        flushAll()
        eq(AltStableConfig.theme, "dark", "settings sync off here: nothing taken")
        check(not AltStable.IsCharacterForgotten(GONE), "  not the forgotten list either")
        check(not chatHas("Settings from"), "  and nothing said")

        -- Off there: nothing sent.
        senderSide()
        AltStableConfig.syncSettings = nil
        eq(#AltStable.PrefsSyncLines(), 0, "settings sync off: nothing to send")

        -- Never someone else's account, either way.
        wire = wireTo("Friend Person")
        receiverSide(true)
        for _, m in ipairs(wire) do receive(m, "Karvel Test") end
        flushAll()
        eq(AltStableConfig.theme, "dark", "settings are not sent to someone else's account")
        wire = wireTo("Karvel Test")
        receiverSide(true)
        for _, m in ipairs(wire) do receive(m, "Friend Person") end
        flushAll()
        eq(AltStableConfig.theme, "dark", "  nor taken from one")
        check(not AltStable.IsCharacterForgotten(GONE), "  nor their forgotten list")
    end
    offLibrary()
end

-- Settings sync: what is stamped, what is taken, what is refused.
do
    local function line(group, stamp, body)
        return AltStable.PREFS_LINE .. ":" .. group .. ":" .. stamp .. ";" .. body
    end

    -- The player's change stamps its group; the same value again does not.
    AltStableConfig = {}
    WoW.now = 8000
    AltStable.SetConfigValue("theme", "class")
    eq((AltStableConfig.prefsStamps or {}).appearance, 8000, "changing a synced setting stamps its group")
    WoW.now = 8100
    AltStable.SetConfigValue("theme", "class")
    eq(AltStableConfig.prefsStamps.appearance, 8000, "  the same value again does not")
    AltStable.SetCharacterHidden("Player-4613-90", true)
    eq(AltStableConfig.prefsStamps.characters, 8100, "  hiding a character stamps the characters")
    AltStable.SetConfigValue("toastProfessions", { Tailoring = false })
    eq(AltStableConfig.prefsStamps.alerts, 8100, "  a toast profession, the alerts")
    AltStable.SetConfigValue("sheetGroupByRealm", false)
    eq(AltStableConfig.prefsStamps.sheet, 8100, "  the realm groups, the sheet")
    AltStableConfig.prefsStamps.sheet = nil
    AltStable.SetConfigValue("sheetGroupByFaction", true)
    eq(AltStableConfig.prefsStamps.sheet, 8100, "  the faction groups too")
    AltStableConfig.prefsStamps.sheet = nil
    AltStable.SetConfigValue("sheetHiddenColumns", { ["summary.bags_free"] = true })
    eq(AltStableConfig.prefsStamps.columns, 8100, "  a hidden column, the columns (#378)")
    eq(AltStableConfig.prefsStamps.sheet, nil, "  not the sheet: its own group")
    AltStable.SetConfigValue("sheetBagsColumn", false)
    AltStable.SetConfigValue("worldCameraEnterDuration", 2)
    AltStable.SetConfigValue("bnetSync", false)
    local groups = 0
    for _ in pairs(AltStableConfig.prefsStamps) do groups = groups + 1 end
    eq(groups, 4, "  the camera, the sync machinery and the old column options are never synced")
    -- A stamp adopted from a clock running ahead is never undercut.
    AltStableConfig.prefsStamps.appearance = 9000
    AltStable.SetConfigValue("theme", "dark")
    eq(AltStableConfig.prefsStamps.appearance, 9001, "  an edit after a fast clock's stamp still beats it")

    -- What goes: only stamped or changed groups; settings changed before
    -- there were stamps go as the oldest choice.
    AltStableConfig = { syncSettings = true, theme = "dark", scale = 1.0, hiddenCharacters = {},
                        toastsEnabled = true, mailAlertsEnabled = true }
    eq(#AltStable.PrefsSyncLines(), 0, "untouched defaults are nobody's choice: nothing sent")
    AltStableConfig.theme = "class"
    local sent = AltStable.PrefsSyncLines()
    eq(#sent, 1, "a setting changed before stamps is sent")
    eq(sent[1], "==PREFS1==:appearance:1;theme=class;skin=;skinClassTint=0;skinClean=1;scale=1",
       "  as the oldest possible choice")

    -- Taking a group.
    AltStableConfig = { syncSettings = true, theme = "dark", scale = 1.1, skin = "flat",
                        prefsStamps = { appearance = 100 } }
    check(not AltStable.ApplyPrefsSyncLine(line("appearance", 100, "theme=class")),
          "a group at our stamp, its text below ours (#428), is refused")
    eq(AltStableConfig.theme, "dark", "  and changes nothing")
    eq(AltStable.ApplyPrefsSyncLine(line("appearance", 200,
        "theme=class;skin=;scale=5;skinClassTint=yes;hiddenCharacters=Player-1;future=1")),
       "appearance", "a newer group is taken")
    eq(AltStableConfig.theme, "class", "  its values")
    eq(AltStableConfig.skin, nil, "  an empty skin is the default skin")
    eq(AltStableConfig.scale, 1.1, "  a scale out of range is refused")
    eq(AltStableConfig.skinClassTint, nil, "  so is a flag that is not one")
    eq(AltStableConfig.hiddenCharacters, nil, "  and another group's key")
    eq(AltStableConfig.prefsStamps.appearance, 200, "  the stamp is the sender's")

    -- An equal stamp with different contents (#428): the greater text wins on
    -- both sides; equal contents are nothing to apply, and say nothing.
    do
        local heldCfg = AltStableConfig
        local function as(cfg, fn)
            AltStableConfig = cfg
            local r = fn()
            AltStableConfig = heldCfg
            return r
        end
        local function prefsLine(cfg, gid)
            for _, l in ipairs(as(cfg, AltStable.PrefsSyncLines)) do
                if l:find("^==PREFS1==:" .. gid .. ":") then return l end
            end
        end
        local A = { syncSettings = true, theme = "class", prefsStamps = { appearance = 7 } }
        local B = { syncSettings = true, theme = "light", prefsStamps = { appearance = 7 } }
        local function swap()
            local fromA, fromB = prefsLine(A, "appearance"), prefsLine(B, "appearance")
            return as(A, function() return AltStable.ApplyPrefsSyncLine(fromB) end),
                   as(B, function() return AltStable.ApplyPrefsSyncLine(fromA) end)
        end
        local tookA, tookB = swap()
        check(tookA == "appearance" and not tookB, "#428: two appearance groups at one stamp: one side takes the other's")
        eq(A.theme .. "/" .. B.theme, "light/light", "  both end the same")
        tookA, tookB = swap()
        check(not tookA and not tookB, "  and the next exchange is nothing, so no \"Settings from\" line")
        -- A default-on preference set to false on both sides (Codex review of
        -- #458): ours compares as the 0 it sends, not as the default's 1, so
        -- the differing scale after it still decides.
        A = { syncSettings = true, skinClean = false, scale = 1,    prefsStamps = { appearance = 9 } }
        B = { syncSettings = true, skinClean = false, scale = 1.25, prefsStamps = { appearance = 9 } }
        tookA, tookB = swap()
        check((tookA == "appearance") ~= (tookB == "appearance"),
              "  skinClean off on both, scales apart: exactly one side takes the other's")
        eq(tostring(A.scale) .. "/" .. tostring(B.scale), "1.25/1.25", "  both end on the same scale")
        eq(tostring(A.skinClean) .. "/" .. tostring(B.skinClean), "false/false", "  and the look stays off")
        tookA, tookB = swap()
        check(not tookA and not tookB, "  then nothing more")
        -- Ours is compared as a receiver would hold it: a theme that doesn't
        -- read (sent as "theme=", refused there) counts as the default, dark,
        -- which is above "class" - not as the empty text, which is below it.
        A = { syncSettings = true, theme = "bad-word", prefsStamps = { appearance = 11 } }
        B = { syncSettings = true, theme = "class",    prefsStamps = { appearance = 11 } }
        local fromB = prefsLine(B, "appearance")
        check(not as(A, function() return AltStable.ApplyPrefsSyncLine(fromB) end),
              "  an unreadable theme here compares as the default, so \"class\" at the same stamp is refused")
    end
    -- The clean look (#230) travels with the appearance. A version from before
    -- it sends no such key, and ours stays.
    AltStableConfig.skinClean = true
    eq(AltStable.ApplyPrefsSyncLine(line("appearance", 250, "theme=class;skin=;skinClassTint=0;scale=1")),
       "appearance", "a group from before the clean look is taken")
    eq(AltStableConfig.skinClean, true, "  and leaves our look alone")
    eq(AltStable.ApplyPrefsSyncLine(line("appearance", 260, "skinClean=0")), "appearance",
       "a group with the look")
    eq(AltStableConfig.skinClean, false, "  sets it")
    check(not AltStable.ApplyPrefsSyncLine("==PREFS==:appearance:300;theme=dark"),
          "a line without its version is ignored")
    check(not AltStable.ApplyPrefsSyncLine(line("camera", 300, "x=1")), "  so is an unknown group")
    eq(AltStable.ApplyPrefsSyncLine(line("characters", 300,
        "hiddenCharacters=Player-1,bad guid!,Creature-0-1;favouriteCharacters=")),
       "characters", "a character list")
    check(AltStableConfig.hiddenCharacters["Player-1"], "  keeps the characters")
    local n = 0
    for _ in pairs(AltStableConfig.hiddenCharacters) do n = n + 1 end
    eq(n, 1, "  and drops what is not one")
    -- An unset flag travels as its default, not as nothing (#229 review):
    -- "show hidden" is unset until the player first touches it.
    AltStableConfig = { syncSettings = true, favouriteCharacters = { ["Player-1"] = true },
                        prefsStamps = { characters = 400 } }
    sent = AltStable.PrefsSyncLines()
    check(sent[1]:find(";sheetShowHidden=0", 1, true) ~= nil, "an unset flag is sent as its default")
    AltStableConfig = { syncSettings = true, sheetShowHidden = true, prefsStamps = { characters = 300 } }
    AltStable.ApplyPrefsSyncLine(sent[1])
    eq(AltStableConfig.sheetShowHidden, false, "  so it turns off what the other account has on")
    AltStableConfig = { sheetShowHidden = false }
    AltStable.SetConfigValue("sheetShowHidden", nil)
    eq(AltStableConfig.prefsStamps, nil, "  and unset is no change from its default")

    -- A column hidden by default (Location, #508 part 2) is shown by its key:
    -- the same true-only set travels, so showing it syncs like hiding another.
    AltStableConfig = { syncSettings = true, prefsStamps = { columns = 800 },
                        sheetHiddenColumns = { ["summary.zone"] = true } }
    local zoneLine = AltStable.PrefsSyncLines()[1]
    eq(zoneLine, "==PREFS1==:columns:800;sheetHiddenColumns=summary.zone",
       "a Location shown goes out as its key")
    AltStableConfig = { syncSettings = true, prefsStamps = { columns = 100 }, sheetHiddenColumns = {} }
    eq(AltStable.ApplyPrefsSyncLine(zoneLine), "columns", "  is taken by the other account")
    eq(AltStableConfig.sheetHiddenColumns["summary.zone"], true, "  which then shows it too")

    -- The hidden columns (#378): their own group, sorted names, only the
    -- hidden ones; junk refused, the empty set a real choice.
    AltStableConfig = { syncSettings = true, prefsStamps = { columns = 500 },
                        sheetHiddenColumns = { ["summary.bind"] = true, ["gear.gear_head"] = true,
                                               ["summary.money"] = false, ["bad key"] = true } }
    sent = AltStable.PrefsSyncLines()
    eq(sent[1], "==PREFS1==:columns:500;sheetHiddenColumns=gear.gear_head+summary.bind",
       "hidden columns go sorted, without the shown ones or junk")
    AltStableConfig = { syncSettings = true, prefsStamps = { columns = 400 },
                        sheetHiddenColumns = { ["rep.rep_59"] = true } }
    eq(AltStable.ApplyPrefsSyncLine(sent[1]), "columns", "  a newer set is taken")
    check(AltStableConfig.sheetHiddenColumns["summary.bind"] and AltStableConfig.sheetHiddenColumns["gear.gear_head"]
          and not AltStableConfig.sheetHiddenColumns["rep.rep_59"], "  whole, replacing ours")
    eq(AltStable.ApplyPrefsSyncLine(line("columns", 600, "sheetHiddenColumns=")), "columns",
       "  an empty set is a choice too")
    eq(next(AltStableConfig.sheetHiddenColumns), nil, "  and shows every column")
    AltStable.ApplyPrefsSyncLine(line("columns", 700, "sheetHiddenColumns=summary.bags_free+x+a.b c+toolong."
        .. string.rep("a", 70)))
    local cols = {}
    for k in pairs(AltStableConfig.sheetHiddenColumns) do cols[#cols + 1] = k end
    eq(table.concat(cols, ","), "summary.bags_free", "  a name that isn't tab.field is dropped")
    -- A sheet line from a build before #378 still carries the old options:
    -- ignored, and the columns keep their own stamp.
    AltStableConfig = { syncSettings = true, prefsStamps = { sheet = 10, columns = 15 },
                        sheetHiddenColumns = { ["summary.bind"] = true } }
    eq(AltStable.ApplyPrefsSyncLine(line("sheet", 20, "sheetGroupByRealm=1;sheetBagsColumn=0;sheetHearthColumn=1")),
       "sheet", "an older build's sheet line is taken")
    eq(AltStableConfig.sheetBagsColumn, nil, "  without the old Bags option")
    eq(AltStableConfig.prefsStamps.columns, 15, "  and the columns' stamp untouched")
    eq(AltStable.ApplyPrefsSyncLine(line("columns", 16, "sheetHiddenColumns=summary.money")), "columns",
       "  so a column choice stamped between the two still lands")

    -- The two old options become hidden columns once, without a stamp.
    AltStableConfig = { sheetBagsColumn = false, sheetHearthColumn = true }
    AltStable.EnsureConfigDefaults()
    eq(AltStableConfig.sheetHiddenColumns and AltStableConfig.sheetHiddenColumns["summary.bags_free"], true,
       "the Bags option turned off becomes a hidden column")
    eq(AltStableConfig.sheetHiddenColumns["summary.bind"], nil, "  the Hearthstone one left on does not")
    check(AltStableConfig.sheetBagsColumn == nil and AltStableConfig.sheetHearthColumn == nil,
          "  both old keys are gone")
    eq(AltStableConfig.prefsStamps and AltStableConfig.prefsStamps.columns, nil, "  and nothing is stamped")
    AltStableConfig = { sheetHearthColumn = false, sheetHiddenColumns = { ["gear.gear_neck"] = true } }
    AltStable.EnsureConfigDefaults()
    check(AltStableConfig.sheetHiddenColumns["summary.bind"] and AltStableConfig.sheetHiddenColumns["gear.gear_neck"],
          "  added to a set already there")
    AltStableConfig = {}
    AltStable.EnsureConfigDefaults()
    eq(AltStableConfig.sheetHiddenColumns, nil, "  and no set made when there was nothing to move")
    -- The order the old choices had travels with them (Codex review of #494):
    -- the sheet group's stamp, never a new one.
    AltStableConfig = { sheetBagsColumn = false, prefsStamps = { sheet = 50 } }
    AltStable.EnsureConfigDefaults()
    eq(AltStableConfig.prefsStamps.columns, 50, "moved, the choice keeps the sheet group's stamp")
    AltStableConfig = { sheetBagsColumn = true, sheetHearthColumn = true, prefsStamps = { sheet = 60 } }
    AltStable.EnsureConfigDefaults()
    check(type(AltStableConfig.sheetHiddenColumns) == "table" and next(AltStableConfig.sheetHiddenColumns) == nil
          and AltStableConfig.prefsStamps.columns == 60, "  both shown is a choice too, with its stamp")
    AltStableConfig = { syncSettings = true, sheetBagsColumn = false, prefsStamps = { sheet = 40 } }
    AltStable.EnsureConfigDefaults()
    eq(AltStable.ApplyPrefsSyncLine(line("columns", 60, "sheetHiddenColumns=")), "columns",
       "  so the other account's newer 'shown' beats an older 'hidden'")
    eq(next(AltStableConfig.sheetHiddenColumns), nil, "  and Bags is shown on both")
    AltStableConfig = { sheetBagsColumn = false, prefsStamps = { sheet = 70, columns = 80 } }
    AltStable.EnsureConfigDefaults()
    eq(AltStableConfig.prefsStamps.columns, 80, "  a columns stamp already there is kept")
    AltStableConfig = { prefsStamps = { sheet = 90 } }
    AltStable.EnsureConfigDefaults()
    eq(AltStableConfig.prefsStamps.columns, nil, "  nothing moved, nothing stamped")

    AltStableConfig.syncSettings = false
    check(not AltStable.ApplyPrefsSyncLine(line("appearance", 999, "theme=dark")), "nothing is taken while it is off")

    -- The forgotten list, per character.
    WoW.reset()
    AltStableConfig = { syncSettings = true, peerWatermarks = {},
                        unforgottenCharacters = { ["Player-4613-1"] = { at = 600 } },
                        forgottenCharacters = { ["Player-4613-3"] = { at = 700, forgottenAt = 700 } } }
    AltStableDB = { [WoW.player.guid] = { guid = WoW.player.guid, name = "Me", lastUpdate = 10 } }
    local function forgot(body) return select(2, AltStable.ApplyPrefsSyncLine(AltStable.FORGOT_LINE .. ":" .. body)) end
    eq(forgot("Player-4613-1,f,500,Old"), 0, "a forget older than our unforget is refused")
    eq(forgot("Player-4613-1,f,650,New"), 1, "  a newer one is taken")
    eq(forgot(WoW.player.guid .. ",f,900,Me"), 0, "the character being played is never forgotten")
    eq(forgot("Player-4613-3,u,650,X"), 0, "an unforget older than our forget is refused")
    check(AltStable.IsCharacterForgotten("Player-4613-3"), "  and leaves it forgotten")
    eq(forgot("bad,f,900,X;Player-4613-4,f,0,X;Player-4613-5,f,900,"), 1,
       "a bad guid and a missing stamp are refused")
    eq(AltStableConfig.forgottenCharacters["Player-4613-5"].name, nil, "  a missing name is no name")

    -- A forget takes the character's portrait captures with it (#343), the
    -- player's and one received by sync - the latter with no record here.
    do
        local dropped = {}
        local realDrop = AltStable.DropPortraitRecords
        AltStable.DropPortraitRecords = function(guid) dropped[#dropped + 1] = guid; return 0 end
        forgot("Player-4613-9,f,900,Nine")
        eq(dropped[1], "Player-4613-9", "a forget received with no record here drops its captures")
        AltStableDB["Player-4613-10"] = { guid = "Player-4613-10", name = "Ten", lastUpdate = 50 }
        check(AltStable.ForgetCharacter("Player-4613-10"), "  the player's forget is taken")
        eq(dropped[2], "Player-4613-10", "  and drops its captures")
        AltStableDB["Player-4613-11"] = { guid = "Player-4613-11", name = "Eleven", lastUpdate = 50 }
        forgot("Player-4613-11,f,900,Eleven")
        eq(dropped[3], "Player-4613-11", "  as does a forget received over a record here")
        local before = #dropped
        forgot(WoW.player.guid .. ",f,950,Me")
        check(not AltStable.ForgetCharacter(WoW.player.guid), "  the character being played is refused")
        eq(#dropped, before, "  and keeps its captures")
        forgot("Player-4613-1,f,400,Old")
        eq(#dropped, before, "  so does a refused forget")
        AltStable.DropPortraitRecords = realDrop
    end

    -- Three accounts (#229 review): an unforget that arrives before its
    -- forget ever did is kept, so the older forget from a third account
    -- cannot win when it comes.
    eq(forgot("Player-4613-7,u,200,Seven"), 0, "an unforget of a character not forgotten here")
    eq(AltStableConfig.unforgottenCharacters["Player-4613-7"].at, 200, "  is kept all the same")
    eq(AltStableConfig.unforgottenCharacters["Player-4613-7"].name, "Seven", "  with its name")
    AltStableDB["Player-4613-7"] = { guid = "Player-4613-7", name = "Seven", lastUpdate = 50 }
    eq(forgot("Player-4613-7,f,100,Seven"), 0, "  so an older forget arriving later is refused")
    check(AltStableDB["Player-4613-7"] ~= nil, "  and the record stays")
    forgot("Player-4613-7,u,150,Seven")
    eq(AltStableConfig.unforgottenCharacters["Player-4613-7"].at, 200, "  an older unforget does not replace it")

    -- Forgotten here and there, at different times: the newer forget is kept,
    -- so an unforget made here afterwards beats both (#229 review).
    AltStableConfig.forgottenCharacters["Player-4613-8"] = { at = 100, forgottenAt = 100, name = "Eight" }
    eq(forgot("Player-4613-8,f,300,Other"), 0, "a newer forget of one forgotten here is not a new forget")
    eq(AltStableConfig.forgottenCharacters["Player-4613-8"].forgottenAt, 300, "  but its stamp is kept")
    eq(AltStableConfig.forgottenCharacters["Player-4613-8"].name, "Eight", "  and our name for it")
    forgot("Player-4613-8,f,200,Eight")
    eq(AltStableConfig.forgottenCharacters["Player-4613-8"].forgottenAt, 300, "  an older one does not lower it")
    WoW.now = 150
    AltStable.UnforgetCharacter("Player-4613-8")
    eq(AltStableConfig.unforgottenCharacters["Player-4613-8"].at, 301,
       "  so unforgetting here beats the newer forget, whatever our clock says")

    -- Unforgetting is remembered, and forgetting again ends that.
    WoW.now = 1000
    AltStable.UnforgetCharacter("Player-4613-5")
    eq(AltStableConfig.unforgottenCharacters["Player-4613-5"].at, 1000, "an unforget is stamped")
    AltStable.MarkCharacterForgotten("Player-4613-5", 1100)
    eq(AltStableConfig.unforgottenCharacters["Player-4613-5"], nil, "  and forgetting again clears it")
    AltStableConfig.forgottenCharacters["Player-4613-6"] = { at = 5000, forgottenAt = 5000 }
    AltStable.UnforgetCharacter("Player-4613-6")
    eq(AltStableConfig.unforgottenCharacters["Player-4613-6"].at, 5001,
       "  an unforget is never older than its forget, whatever the clock says")
    sent = AltStable.PrefsSyncLines()
    check(sent[#sent]:find("Player-4613-6,u,5001,", 1, true) ~= nil, "  and goes with the forgotten list")
    WoW.reset()
end

------------------------------------------------------------
-- /alts help and /alts status (#175)
------------------------------------------------------------
do
    freshAuth()
    local function said(text)
        for _, m in ipairs(WoW.chatOut) do
            if tostring(m):find(text, 1, true) then return true end
        end
        return false
    end
    local opened = 0
    local heldEnsure = AltStable.EnsureSheetVisible
    AltStable.EnsureSheetVisible = function() opened = opened + 1 end

    -- An unknown word used to open the sheet and ping every peer, silently.
    slash("frobnicate")
    check(said("frobnicate|r is not an AltStable command"), "an unknown command says so")
    check(said("/alts status"), "  and lists the commands")
    eq(opened, 0, "  and does not open the sheet")
    eq(#WoW.sent, 0, "  nor ping anyone")

    slash("help")
    check(said("/alts portrait") and not said("is not an AltStable command"), "/alts help lists them, no complaint")
    -- Who is shown the Companion's features (#779).
    check(not AltStable.CompanionFound() and AltStable.CompanionShown(), "Windows, no files: shown, not found")
    WoW.windows = false
    check(not AltStable.CompanionShown(), "a Mac, no files: not shown")
    AltStableLogsData = {}
    check(AltStable.CompanionFound() and AltStable.CompanionShown(), "  its rankings alone: found and shown")
    AltStableLogsData = nil
    AltStableCutoutManifest = {}
    check(AltStable.CompanionFound() and AltStable.CompanionShown(), "  so does a portraits folder with none yet")
    AltStableConfig.companionShown = false
    check(not AltStable.CompanionShown(), "  the player's choice goes first")
    AltStableConfig.companionShown, AltStableCutoutManifest, WoW.windows = nil, nil, true
    check(not said("asprobe") and not said("apidump"), "  and never the developer-only commands")

    slash("")
    eq(opened, 1, "bare /alts still opens the sheet")

    -- #603: its request goes BEFORE the sheet opens, so the sheet's own ask
    -- (the live sync's safety net) can't take its place; and it is a typed
    -- sync, said in chat.
    do
        freshAuth({ whitelist = { "Order Surname" }, peerWatermarks = {} })
        local order = {}
        AltStable.EnsureSheetVisible = function()
            order[#order + 1] = "open:" .. #WoW.sent
            opened = opened + 1
        end
        slash("")
        eq(order[1], "open:1", "bare /alts sends its request before opening the sheet")
        check(said("Requesting data from: Order Surname"), "  and says so in chat")
        AltStable.EnsureSheetVisible = function() opened = opened + 1 end
        freshAuth()   -- no whitelist for what follows
    end

    -- #603: the sync log.
    do
        local log = AltStable.SyncLogLines()
        for i = #log, 1, -1 do log[i] = nil end
        slash("synclog")
        check(said("Nothing in the sync log yet"), "/alts synclog with nothing logged says so")
        AltStable.SyncLog("first routine line")
        AltStable.SyncLog("second routine line")
        slash("synclog")
        check(said("Sync log, oldest first (2)") and said("first routine line") and said("second routine line"),
              "  and lists what was logged")
        local sentBefore = #WoW.sent
        slash("synclog")
        eq(#WoW.sent, sentBefore, "  and syncs with no one")
    end

    -- The status: versions and counts, in chat and as one line to copy.
    AltStableDB = {
        ["Player-1-A"] = { guid = "Player-1-A", name = "Alder Oak" },
        ["Player-1-B"] = { guid = "Player-1-B", name = "Birch Ash" },
        ["Player-1-C"] = { guid = "Player-1-C", name = "Cedar Elm" },
    }
    local heldManifest, heldStore = AltStableCutoutManifest, AltStablePortraits
    AltStableCutoutManifest = {
        ["Player-1-A"] = { file = "a.tga", w = 1, h = 1, texw = 1, texh = 1,
                           enhanced = { file = "Enhanced/a.tga", w = 1, h = 1, texw = 1, texh = 1 } },
        ["Player-1-B"] = { file = "b.tga", w = 1, h = 1, texw = 1, texh = 1 },
    }
    AltStablePortraits = { version = 1, renders = {
        { guid = "Player-1-A", shot = 1 }, { guid = "Player-1-A", shot = 2 },
        { guid = "Player-1-C", shot = 1 }, { guid = "Player-1-C", shot = 2 },
    } }
    local before = #WoW.popups
    slash("status")
    check(said("3 characters tracked; 2 with a portrait (1 enhanced)"), "status counts characters, portraits, enhanced")
    check(said("2 portrait captures on record; AltStable Companion's folder is loaded"), "  captures (pairs, not shots) and the folder")
    check(said("sync protocol " .. T.PROTOCOL_VERSION), "  and the sync protocol")
    -- From the stub, so a client bump does not have to edit this test.
    local version, build = GetBuildInfo()
    check(said("client " .. version .. " (" .. build .. "), enUS"), "  and the client build and locale")
    local P = AltStable._test.Prompt("Copy")
    check(P ~= nil and P:IsShown(), "  and opens the copy box")
    eq(#WoW.popups, before, "  ours, never a StaticPopup (#199)")
    local box = P and P.edit
    local copy = box and box:GetText() or ""
    check(copy:find("chars 3; portraits 2 (enh 1); captures 2; cutouts loaded", 1, true) ~= nil,
          "  with one line to copy: " .. copy)
    check(not copy:find("Alder", 1, true) and not copy:find("Player-1", 1, true),
          "  which names no character and no GUID")
    check(not copy:find("|", 1, true), "  and holds no |, the escape character of WoW text")
    check(box and box:HasFocus() and box._highlighted, "  focused and selected, ready for Ctrl+C")

    -- A box that hands back other text than it was given (an escape it
    -- rewrote) must not make the guard call itself forever.
    local onChanged = box:GetScript("OnTextChanged")
    local realSetText = box.SetText
    local calls = 0
    box.SetText = function(self, t)
        calls = calls + 1
        if calls > 20 then error("the type-over guard loops") end
        self._text = "rewritten"                          -- never what it was given
        onChanged(self, false)                            -- the client fires it on every set
    end
    box._text = "typed over"
    local ok = pcall(onChanged, box, true)
    check(ok and calls == 1, "  the type-over guard resets once, not forever (" .. calls .. " sets)")
    box.SetText = realSetText
    eq(#WoW.sent, 0, "  and pings no one")
    AltStable.HidePrompt("Copy")
    check(not box:HasFocus(), "  and closing it gives the keyboard back")

    AltStableCutoutManifest = nil
    slash("status")
    check(said("folder is not loaded"), "no manifest: the folder is not loaded")

    AltStable.EnsureSheetVisible = heldEnsure
    AltStableCutoutManifest, AltStablePortraits = heldManifest, heldStore
end

do
    -- /alts cleanup names the plugins it couldn't clear (#418): only those the
    -- player switched off that are installed, not a folder left out (Codex
    -- review of #437).
    WoW.reset()
    AltStableDB, AltStableConfig = {}, { peerWatermarks = {}, plugins = { roster = false, legacy = false } }
    local heldInfo = C_AddOns.GetAddOnInfo
    C_AddOns.GetAddOnInfo = function(a) if a ~= "AltStableLegacy" then return a end end
    for _, p in ipairs(AltStable.LOD_PLUGINS) do
        if p.key ~= "roster" and p.key ~= "legacy" then WoW.loaded[p.addon] = true end
    end
    WoW.chatOut = {}
    SlashCmdList.ALTSTABLE("cleanup")
    check(chatHas("Not cleared, switched off: Armory."), "cleanup names the installed plugin switched off")
    check(not chatHas("Legacy"), "  not one whose folder is missing")
    AltStableConfig.plugins = {}
    WoW.chatOut = {}
    SlashCmdList.ALTSTABLE("cleanup")
    check(not chatHas("Not cleared"), "  and says nothing when every plugin is on")
    C_AddOns.GetAddOnInfo = heldInfo
end
------------------------------------------------------------
-- #422: a record changed here without being played rides the next delta
--
-- lastUpdate is the Last Online; changedAt is when the record last changed
-- HERE, by our clock, and only picks what a delta sends. Set by a star on an
-- offline alt (test_professions) and by received data that advances.
------------------------------------------------------------

do
    -- Local only: never sent, never taken from a peer.
    local wire = T.SerializeChar({ guid = "Player-CA-1", name = "Mark", class = "MAGE", lastUpdate = 1000,
                                   changedAt = 5000 })
    check(not wire:find("changedAt", 1, true), "#422: changedAt never goes on the wire")
    local got = T.DeserializeChar("guid:Player-CA-1\nname:Mark\nchangedAt:99999")
    eq(got and got.changedAt, nil, "  and a peer's changedAt is dropped")

    -- Selection, and what the plugins are asked for.
    local seen = {}
    local fake = { id = "fake422", OnSerialize = function(g, since) seen[g] = since; return "x" end }
    local heldPlugins = AltStable.plugins
    AltStable.plugins = { fake }
    WoW.reset(); WoW.now = 6000
    AltStableConfig = { peerWatermarks = {} }
    AltStableDB = {
        ["Player-CA-1"] = { guid = "Player-CA-1", name = "Starred", class = "MAGE", lastUpdate = 1000, changedAt = 5000 },
        ["Player-CA-2"] = { guid = "Player-CA-2", name = "Quiet", class = "MAGE", lastUpdate = 1000 },
        ["Player-CA-3"] = { guid = "Player-CA-3", name = "Played", class = "MAGE", lastUpdate = 4800, changedAt = 100 },
    }
    local d = T.SerializeFullDB(false, 4700)
    check(d:find("Player-CA-1", 1, true), "#422: a record changed here since the watermark is in the delta")
    check(not d:find("Player-CA-2", 1, true), "  one changed neither way is not")
    check(d:find("Player-CA-3", 1, true), "  one played since still is, by its Last Online")
    eq(seen["Player-CA-1"], 0, "  the changed one's plugins send everything (their stamps are the origin's)")
    eq(seen["Player-CA-3"], 4700, "  the played one's get the watermark, as before")
    check(not T.SerializeFullDB(false, 5001):find("Player-CA-1", 1, true), "  and past the change it is left out")
    seen = {}
    T.SerializeFullDB(false, 4700, { ["Player-CA-1"] = true })
    eq(seen["Player-CA-1"], 0, "  a camp member changed here gets the same on the camp branch")
    AltStable.plugins = heldPlugins
end

do
    -- #545: the single-character path redraws the sheet when only a plugin's
    -- own newer snapshot came (a profession gained or lost on the other
    -- account), not only when the core record was taken.
    local fake = { id = "fake545", independentStamp = true,
                   OnDeserialize = function(g, blob) return blob == "newer" end }
    local heldPlugins, heldRefresh = AltStable.plugins, AltStable.RefreshSheet
    AltStable.plugins = { fake }
    local refreshes = 0
    AltStable.RefreshSheet = function() refreshes = refreshes + 1 end
    WoW.reset(); WoW.now = 5000
    AltStableConfig = { peerWatermarks = {} }
    AltStableDB = {}
    local function single(stamp, blob)
        local s = T.SerializeChar({ guid = "Player-RS-1", name = "Snap", class = "MAGE", level = 40,
                                    lastUpdate = stamp })
        T.ReceiveCharacter(T.DeserializeChar(s .. "\nplugin_fake545:" .. blob), "Peer")
    end
    single(1000, "same")
    eq(refreshes, 1, "#545: a record taken redraws the sheet")
    single(999, "same")
    eq(refreshes, 1, "  an older record with nothing new for the plugin does not")
    single(999, "newer")
    eq(refreshes, 2, "  an older record whose plugin snapshot is newer does")
    AltStable.plugins, AltStable.RefreshSheet = heldPlugins, heldRefresh
end

do
    -- What marks a received record: only a strict advance.
    local stored = {}
    local fake = { id = "fake422", independentStamp = true,
                   OnDeserialize = function(g, blob) stored[#stored + 1] = blob; return blob == "newer" end }
    local boom = { id = "boom422", independentStamp = true,
                   OnDeserialize = function() error("boom") end }
    local after = { id = "after422", independentStamp = true,
                    OnDeserialize = function(g, blob) stored.after = blob; return false end }
    local heldPlugins = AltStable.plugins
    AltStable.plugins = { boom, fake, after }
    local function rec(stamp, extra)
        local c = { guid = "Player-RX-1", name = "Relayed", class = "MAGE", level = 40, lastUpdate = stamp }
        for k, v in pairs(extra or {}) do c[k] = v end
        return c
    end
    local function bulk(c, plugin)
        local s = T.SerializeChar(c)
        if plugin then
            s = s .. "\nplugin_boom422:x\nplugin_fake422:" .. plugin .. "\nplugin_after422:" .. plugin
        end
        T.DeserializeFullDB(s .. "\n" .. T.CHAR_SEP, "Peer")
    end

    WoW.reset(); WoW.now = 5000
    AltStableConfig = { peerWatermarks = {} }
    AltStableDB = {}
    bulk(rec(1000))
    eq(AltStableDB["Player-RX-1"].changedAt, 5000, "#422: a record we did not have is marked, at our clock")
    eq(AltStableDB["Player-RX-1"].lastUpdate, 1000, "  its Last Online untouched")
    WoW.now = 6000
    bulk(rec(1000))
    eq(AltStableDB["Player-RX-1"].changedAt, 5000, "  the same record again marks nothing")
    bulk(rec(1000, { level = 41 }))
    eq(AltStableDB["Player-RX-1"].level, 41, "  an equal-stamp correction is merged")
    eq(AltStableDB["Player-RX-1"].changedAt, 5000, "  but not marked (declared: it can't bounce between two peers)")
    bulk(rec(999))
    eq(AltStableDB["Player-RX-1"].changedAt, 5000, "  an older one, refused, marks nothing")
    bulk(rec(999), "same")
    eq(AltStableDB["Player-RX-1"].changedAt, 5000, "  nor its plugin blob when the plugin stored nothing newer")
    eq(stored.after, "same", "  (every plugin gets its blob)")
    stored.after = nil
    WoW.now = 6500
    bulk(rec(999), "newer")
    eq(AltStableDB["Player-RX-1"].changedAt, 6500, "  but a losing record whose plugin stored a newer stamp is marked")
    eq(stored[#stored], "newer", "  every plugin got its blob though one of them failed")
    eq(stored.after, "newer", "  the ones after the one that stored something too")
    WoW.now = 7000
    bulk(rec(2000))
    eq(AltStableDB["Player-RX-1"].changedAt, 7000, "  a newer Last Online is marked")

    -- The single-record path shares the merge.
    WoW.now = 8000
    T.ReceiveCharacter(T.DeserializeChar(T.SerializeChar(rec(2000))), "Peer")
    eq(AltStableDB["Player-RX-1"].changedAt, 7000, "  the CHAR path: the same record marks nothing")
    T.ReceiveCharacter(T.DeserializeChar(T.SerializeChar(rec(3000))), "Peer")
    eq(AltStableDB["Player-RX-1"].changedAt, 8000, "  a newer one is marked")

    -- A first scan still waiting on an item is sent with no lastUpdate: new
    -- to us, it is marked all the same, once (Codex round 8).
    local pending = table.concat({ "guid:Player-RX-2", "name:Pending", "class:MAGE", T.CHAR_SEP }, "\n")
    WoW.now = 9000
    T.DeserializeFullDB(pending, "Peer")
    eq(AltStableDB["Player-RX-2"] and AltStableDB["Player-RX-2"].changedAt, 9000,
       "  a new record with no Last Online is marked")
    WoW.now = 9500
    T.DeserializeFullDB(pending, "Peer")
    eq(AltStableDB["Player-RX-2"].changedAt, 9000, "  and only the first time")

    -- A forgotten character is refused before anything is marked.
    AltStableDB = {}
    AltStableConfig.forgottenCharacters = { ["Player-RX-1"] = { at = 4000, forgottenAt = 4000, name = "Relayed" } }
    bulk(rec(1000), "newer")
    eq(AltStableDB["Player-RX-1"], nil, "  a forgotten character is refused, and nothing is marked")
    AltStableConfig.forgottenCharacters = nil
    AltStable.plugins = heldPlugins
end

do
    -- The relay, through the real watermark: B pulls from us (A). X was played
    -- on a third account long ago and reached us at 5000; B's watermark for us
    -- is 4700.
    local function ask(wm)
        WoW.sent = {}
        receive(T.MSG_REQUEST_V .. "|" .. wm, "Asker Surname")
        flushAll()
        return WoW.sentMessages()
    end
    local function decodeAs(wire, who)
        local saved = AltStableDB
        AltStableDB = {}
        for _, m in ipairs(wire) do receive(m, who) end
        local got = AltStableDB
        AltStableDB = saved
        return got
    end
    local X = { guid = "Player-RL-X", name = "Faraway", class = "MAGE", level = 20, lastUpdate = 1000 }

    WoW.reset(); WoW.now = 5000
    AltStableConfig = { peerWatermarks = {}, sendAllAccounts = true }
    AltStableDB = {}
    T.DeserializeFullDB(T.SerializeChar(X) .. "\n" .. T.CHAR_SEP, "Third Party")
    AltStableDB["Player-RL-Y"] = { guid = "Player-RL-Y", name = "Busy", class = "MAGE", level = 60, lastUpdate = 5101 }

    WoW.now = 5500
    local got = decodeAs(ask(4700), "Pull Surname")
    check(got["Player-RL-X"] ~= nil, "#422: a relayed record older than the puller's watermark reaches it")
    local wm = AltStableConfig.peerWatermarks["Pull Surname"]
    eq(wm, 5101, "  the puller's watermark moves to the newest Last Online it got")
    WoW.now = 6000
    got = decodeAs(ask(wm), "Pull Surname")
    eq(got["Player-RL-X"], nil, "  and its next delta, past our mark, leaves it out")

    -- With nothing newer in the reply, the puller stays where it was, and the
    -- record comes again (the declared overlap).
    AltStableDB["Player-RL-Y"] = nil
    AltStableConfig.peerWatermarks["Lone Surname"] = 4700
    WoW.now = 5500
    got = decodeAs(ask(4700), "Lone Surname")
    check(got["Player-RL-X"] ~= nil, "  alone in its reply,")
    eq(AltStableConfig.peerWatermarks["Lone Surname"], 4700, "  it does not move the puller's watermark")
    check(decodeAs(ask(4700), "Lone Surname")["Player-RL-X"] ~= nil, "  so the next delta carries it again")

    -- A watermark beyond our own clock can't be one we capped: an older
    -- client's, or our clock went back. It is answered in full.
    WoW.now = 100000
    AltStableDB = { ["Player-RL-O"] = { guid = "Player-RL-O", name = "Old", class = "MAGE", level = 1, lastUpdate = 500 } }
    AltStableConfig.peerScopeGeneration = nil
    check(decodeAs(ask(99701), "Pull Surname")["Player-RL-O"] ~= nil,
          "#422: a watermark past our clock less the slack is answered in full")
    eq(decodeAs(ask(99700), "Pull Surname")["Player-RL-O"], nil, "  one at the slack is a delta")
end

------------------------------------------------------------
-- Level, skills and reputation between full scans (#426)
------------------------------------------------------------
do
    WoW.reset()
    -- The reads themselves live in Scanner.lua and Reputations.lua, which
    -- this file doesn't otherwise load (last block: nothing after it sees them).
    dofile("Scanner.lua")
    dofile("Reputations.lua")
    local guid = UnitGUID("player")
    local function fresh()
        AltStableDB = { [guid] = { guid = guid, name = "Lev", class = "MAGE", level = 20, lastUpdate = 1,
                                   prof1 = "Tailoring", prof1Skill = 146, prof1Max = 150,
                                   prof2 = "Mining", prof2Skill = 80, prof2Max = 150,
                                   prof_Tailoring = 146, profmax_Tailoring = 150,
                                   prof_Mining = 80, profmax_Mining = 150,
                                   cooking = 0, cookingMax = 0 } }
        return AltStableDB[guid]
    end
    local function lines(tailoring, mining)
        local t = { { name = "Professions", isHeader = true, rank = 0, maxRank = 0, skillID = 11 } }
        if tailoring then t[#t + 1] = { name = "Tailoring", isHeader = false, rank = tailoring, maxRank = 150, skillID = 197 } end
        if mining then t[#t + 1] = { name = "Mining", isHeader = false, rank = mining, maxRank = 150, skillID = 186 } end
        return t
    end
    check(T.frame._events and T.frame._events.PLAYER_LEVEL_UP and T.frame._events.SKILL_LINES_CHANGED
          and T.frame._events.UPDATE_FACTION, "#426: the core listens for level, skill and reputation changes")

    -- A level-up, no gear change.
    local c = fresh()
    onEvent(T.frame, "PLAYER_LEVEL_UP", 21)
    eq(c.level, 21, "a level-up is stored at once")
    check(c.lastUpdate > 1, "  and touches the record, so the next delta carries it")
    c.lastUpdate = 1
    onEvent(T.frame, "PLAYER_LEVEL_UP", 21)
    eq(c.lastUpdate, 1, "  the same level again touches nothing")

    -- A skill-up: one read for a burst in one frame, on the next frame.
    c = fresh()
    WoW.skillLines = lines(147, 80)
    local scans, realScan = 0, AltStable.ScanSkills
    AltStable.ScanSkills = function(...) scans = scans + 1; return realScan(...) end
    for _ = 1, 5 do onEvent(T.frame, "SKILL_LINES_CHANGED") end
    eq(c.prof_Tailoring, 146, "a skill-up is read on the next frame, not in the event")
    WoW.flushTimers()
    eq(scans, 1, "  five events in one frame are one read")
    eq(c.prof_Tailoring, 147, "  the new rank is stored")
    eq(c.prof1Skill, 147, "  in its slot too")
    check(c.lastUpdate > 1, "  and the record is touched")
    c.lastUpdate = 1
    WoW.skillLines = {}
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    WoW.flushTimers()
    eq(c.prof_Tailoring, 147, "an empty skill list changes nothing")
    eq(c.lastUpdate, 1, "  and touches nothing")

    -- Still pending at logout: read there, before the stamp.
    WoW.skillLines = lines(148, 80)
    scans = 0
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    onEvent(T.frame, "PLAYER_LOGOUT")
    eq(c.prof_Tailoring, 148, "a skill-up pending at logout is stored there")
    eq(c.prof1Skill, 148, "  in its slot too")
    WoW.flushTimers()
    eq(scans, 0, "  by the ranks-only read, and not read again after")
    -- A partial list at logout only moves known ranks, by name.
    c = fresh()
    c.prof_Tailoring, c.prof1Skill = 147, 147
    WoW.skillLines = lines(nil, 81)
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    onEvent(T.frame, "PLAYER_LOGOUT")
    eq(c.prof1 .. " " .. c.prof1Skill .. ", " .. c.prof2 .. " " .. c.prof2Skill, "Tailoring 147, Mining 81",
       "  only Mining listed at logout: Tailoring stays in its slot, Mining moves")
    eq(c.prof_Tailoring .. "/" .. c.prof_Mining, "147/81", "  and the per-profession fields agree")
    WoW.skillLines = lines(nil, nil)
    WoW.skillLines[2] = { name = "Alchemy", isHeader = false, rank = 30, maxRank = 75, skillID = 171 }
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    onEvent(T.frame, "PLAYER_LOGOUT")
    eq(c.prof_Tailoring .. "/" .. c.prof_Mining, "147/81", "  only the header listed: nothing changes")
    eq(c.prof_Alchemy, nil, "  and a skill never recorded is not added at logout")
    WoW.flushTimers()
    AltStable.ScanSkills = realScan

    -- Under a collapsed header, a recorded skill is asked for by its ID.
    c = fresh()
    WoW.skillLines = {
        { name = "Professions", isHeader = true, isCollapsed = true, rank = 0, maxRank = 0, skillID = 11 },
        { name = "Secondary Skills", isHeader = true, isCollapsed = true, rank = 0, maxRank = 0, skillID = 9 },
    }
    local byID = { [197] = { rank = 148, maxRank = 225 }, [185] = { rank = 75, maxRank = 150 },
                   [171] = { rank = 50, maxRank = 75 } }
    C_SkillInfo.GetSkillLineInfoByID = function(id) return byID[id] end
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    WoW.flushTimers()
    eq(c.prof_Tailoring, 148, "Professions collapsed: a recorded skill's new rank comes by its ID")
    eq(c.prof1Skill .. "/" .. c.prof1Max, "148/225", "  in its slot too")
    eq(c.prof_Mining, 80, "  one the ID read doesn't answer keeps its rank")
    eq(c.cooking, 0, "  an unlearned secondary (0) is not added")
    eq(c.prof_Alchemy, nil, "  nor a profession never recorded")
    check(c.lastUpdate > 1, "  and the record is touched")
    c.lastUpdate = 1
    byID = {}
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    WoW.flushTimers()
    eq(c.prof_Tailoring, 148, "  no answer by ID: the saved rank stays")
    eq(c.lastUpdate, 1, "  and nothing is touched")
    byID = { [197] = { rank = 0, maxRank = 0 } }
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    WoW.flushTimers()
    eq(c.prof_Tailoring, 148, "  a rank of 0 by ID is no answer either")
    -- Collapsed AND pending at logout (Codex review of #459): the logout's
    -- ranks-only read asks by ID too.
    byID = { [197] = { rank = 149, maxRank = 225 }, [185] = { rank = 80, maxRank = 150 } }
    c.lastUpdate = 1
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    onEvent(T.frame, "PLAYER_LOGOUT")
    eq(c.prof_Tailoring .. " " .. c.prof1Skill .. "/" .. c.prof1Max, "149 149/225",
       "collapsed and pending at logout: the new rank comes by its ID, in its slot too")
    eq(c.prof_Mining, 80, "  one the ID read doesn't answer keeps its rank")
    eq(c.cooking, 0, "  an unlearned secondary is not added")
    check(c.lastUpdate > 1, "  and the record is stamped with it")
    WoW.flushTimers()
    WoW.skillLines = {}
    byID = { [197] = { rank = 150, maxRank = 225 } }
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    onEvent(T.frame, "PLAYER_LOGOUT")
    eq(c.prof_Tailoring .. " " .. c.prof1Skill, "150 150", "  a list already torn down at logout: asked by ID as well")
    WoW.skillLines = lines(151, 80)
    byID = { [197] = { rank = 140, maxRank = 225 } }
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    onEvent(T.frame, "PLAYER_LOGOUT")
    eq(c.prof_Tailoring, 151, "  a skill the list shows is not asked by ID: the list wins")
    WoW.skillLines = {}
    byID = {}
    onEvent(T.frame, "SKILL_LINES_CHANGED")
    onEvent(T.frame, "PLAYER_LOGOUT")
    eq(c.prof_Tailoring, 151, "  no list and no answer: nothing moves")
    WoW.flushTimers()
    C_SkillInfo.GetSkillLineInfoByID = nil

    -- Reputation: the list as it is, never toggled; a recorded faction hidden
    -- under a collapsed header by its ID; a never-met one stays absent.
    c = fresh()
    local SW, IF, DN = AltStable.RepField(72), AltStable.RepField(47), AltStable.RepField(69)
    c[IF] = 4
    WoW.factions = {
        { name = "Alliance", isHeader = true, isCollapsed = false, factionID = 0 },
        { name = "Stormwind", isHeader = false, factionID = 72, reaction = 5 },
        { name = "Other", isHeader = true, isCollapsed = true, factionID = 0 },
        { name = "Ironforge", isHeader = false, factionID = 47, reaction = 4 },
    }
    WoW.factionByID = { [47] = { factionID = 47, reaction = 6 }, [69] = { factionID = 69, reaction = 4 } }
    local expands, realExpand = 0, C_Reputation.ExpandAllFactionHeaders
    C_Reputation.ExpandAllFactionHeaders = function(...) expands = expands + 1; return realExpand(...) end
    local reads, realReps = 0, AltStable.UpdateReputations
    AltStable.UpdateReputations = function(...) reads = reads + 1; return realReps(...) end
    for _ = 1, 3 do onEvent(T.frame, "UPDATE_FACTION") end
    WoW.flushTimers()
    eq(reads, 1, "reputation: three events in one frame are one read")
    eq(c[SW], 5, "  a visible faction never recorded is stored (met)")
    eq(c[IF], 6, "  a recorded one under a collapsed header comes by its ID")
    eq(c[DN], nil, "  a faction never met stays absent")
    eq(expands, 0, "  no header is expanded")
    check(WoW.factions[3].isCollapsed, "  and the collapsed one stays collapsed")
    check(c.lastUpdate > 1, "  and the record is touched")
    WoW.factions[2].reaction = 6
    onEvent(T.frame, "UPDATE_FACTION")
    onEvent(T.frame, "PLAYER_LOGOUT")
    eq(c[SW], 6, "a gain pending at logout is stored there")
    c.lastUpdate = 1
    WoW.factions = {}
    WoW.factionByID[47] = { factionID = 47, reaction = 7 }
    onEvent(T.frame, "UPDATE_FACTION")
    WoW.flushTimers()
    eq(c[SW] .. "/" .. c[IF], "6/6", "an empty faction list erases nothing")
    eq(c.lastUpdate, 1, "  and touches nothing")
    C_Reputation.ExpandAllFactionHeaders = realExpand
    AltStable.UpdateReputations = realReps
    WoW.reset()
end

------------------------------------------------------------
-- #449: a plugin's data dropped while it was not loaded comes back
------------------------------------------------------------
do
    WoW.reset()
    AltStable.plugins = {}
    local function rec(guid, name, lu)
        return { guid = guid, name = name, class = "MAGE", level = 60, lastUpdate = lu }
    end
    -- A database reply as LibSync.Apply takes it, with the sender's clock.
    local function reply(...)
        local parts = {}
        for _, r in ipairs({ ... }) do
            parts[#parts + 1] = T.SerializeChar(r[1]) .. (r[2] and ("\n" .. r[2]) or "")
            parts[#parts + 1] = T.CHAR_SEP
        end
        parts[#parts + 1] = "==NOW==:" .. time()
        return table.concat(parts, "\n")
    end
    local function entry(id, guid)
        local all = AltStableConfig.missedPluginPulls
        return all and all[id] and all[id][guid]
    end
    local got = {}
    local function plugin(id)
        return { id = id, label = id, OnActivate = function() end,
                 OnDeserialize = function(g, b) got[#got + 1] = id .. ":" .. g .. ":" .. b; return true end }
    end
    -- Every request as it is handed to the transport, sent or not.
    local asked = {}
    local realSendRequest = T.LibSync.SendRequest
    T.LibSync.SendRequest = function(msg, ...)
        asked[#asked + 1] = msg:match("^" .. T.MSG_REQUEST_V .. "|(%d+)")
        return realSendRequest(msg, ...)
    end
    local function requests()
        local out = table.concat(asked, ",")
        asked = {}
        return out
    end
    -- A new session: the session state goes, SavedVariables stay.
    local function session(...)
        WoW.reset()
        AltStable.plugins = {}
        for _, id in ipairs({ ... }) do AltStable.RegisterPlugin(plugin(id)) end
    end
    local A, B, C = "Player-449-A", "Player-449-B", "Player-449-C"

    -- Marking: per character, with the peer it came from.
    AltStableConfig = { peerWatermarks = {}, whitelist = { "karvel" } }
    AltStableDB = {}
    T.LibSync.Apply("Karvel-Realm", reply({ rec(A, "Alpha", WoW.now - 500), "plugin_warband:bags=1" },
                                          { rec(B, "Beta", WoW.now - 500), "plugin_warband:bags=2" },
                                          { rec(C, "Gamma", WoW.now - 500), "plugin_future:x" },
                                          { rec("Player-449-D", "Delta", WoW.now - 500), "plugin_roster:" }))
    local e = entry("warband", A)
    eq(e and (e.peer .. "/" .. e.short .. "/" .. e.tries), "karvel/Karvel/0",
       "#449: a blob for our plugin that isn't loaded marks that character, with its peer")
    check(entry("warband", B) ~= nil, "  each character its own entry")
    eq(AltStableConfig.missedPluginPulls.future, nil, "  a plugin this build doesn't have marks nothing")
    eq(AltStableConfig.missedPluginPulls.roster, nil, "  an empty blob marks nothing")
    AltStable.plugins = { plugin("legacy") }
    T.LibSync.Apply("Karvel-Realm", reply({ rec(C, "Gamma", WoW.now - 400), "plugin_legacy:x" }))
    eq(AltStableConfig.missedPluginPulls.legacy, nil, "  a loaded plugin's blob marks nothing")
    AltStable.plugins = {}
    -- A record that loses the merge still carries a plugin's own data: marked too.
    AltStableDB[C].lastUpdate = WoW.now
    T.LibSync.Apply("Karvel-Realm", reply({ rec(C, "Gamma", WoW.now - 3600), "plugin_loremaster:q" }))
    check(entry("loremaster", C) ~= nil, "  the stale-record path marks as well")
    T.ReceiveCharacter(T.DeserializeChar(T.SerializeChar(rec("Player-449-E", "Eps", WoW.now - 300))
                                         .. "\nplugin_instances:r"), "Other-Realm")
    eq(entry("instances", "Player-449-E") and entry("instances", "Player-449-E").peer, "other",
       "  and the single-character path")
    -- A new miss for the same character replaces its entry.
    AltStableConfig.missedPluginPulls.warband[B].tries = 2
    T.LibSync.Apply("Other", reply({ rec(B, "Beta", WoW.now - 450), "plugin_warband:bags=3" }))
    eq(entry("warband", B).peer .. "/" .. entry("warband", B).tries, "other/0",
       "  a new miss for that character replaces its entry: its peer, tries back to 0")
    AltStableConfig.missedPluginPulls.warband[B] = { peer = "karvel", short = "Karvel", tries = 0 }
    -- legacy: a plugin never loaded below.
    AltStableConfig.missedPluginPulls.legacy = { [A] = { peer = "karvel", short = "Karvel", tries = 0 } }

    -- Registration: ordinary sync untouched.
    local stored = WoW.now - 900
    AltStableConfig.peerWatermarks = { karvel = stored, Other = 777 }   -- as GetPeerWatermark reads "karvel"
    requests()
    session("warband", "loremaster")
    eq(AltStableConfig.peerWatermarks.karvel, stored, "registration keeps the marked peer's watermark")
    eq(AltStableConfig.peerWatermarks.Other, 777, "  and every other's")
    T.RequestCharacters("WHISPER", "karvel")
    eq(requests(), tostring(stored), "the ordinary pull after registration uses the saved watermark")
    -- ~10 s later, one extra request asks for everything, the throttle notwithstanding.
    WoW.flushTimers()
    eq(requests(), "0", "the recovery request asks for everything, the ordinary pull's throttle notwithstanding")
    eq(entry("warband", A).tries .. "/" .. entry("warband", B).tries .. "/" .. entry("loremaster", C).tries, "1/1/1",
       "  leaving, it counts a try on that peer's entries")
    eq(entry("legacy", A).tries, 0, "  not on a plugin still not loaded")
    eq(entry("instances", "Player-449-E").tries, 0, "  nor on another peer's entries")
    AltStable.RegisterPlugin(plugin("instances"))
    WoW.flushTimers()
    eq(requests(), "", "once a session: a later marked registration plans no second one")
    check(T.RequestCharacters("WHISPER", "karvel") == false, "  and it didn't write the throttle: the ordinary pull's still holds")

    -- What clears an entry.
    got = {}
    T.LibSync.Apply("Karvel", reply({ rec("Player-449-F", "Phi", WoW.now - 100), "plugin_warband:other" }))
    check(entry("warband", A) and entry("warband", B), "a delta carrying another character's data clears nothing")
    T.LibSync.Apply("Other", reply({ rec(A, "Alpha", WoW.now - 90), "plugin_warband:fromother" }))
    check(entry("warband", A) ~= nil, "A's data from another peer doesn't clear A (it can be older)")
    T.LibSync.Apply("Karvel", reply({ rec(A, "Alpha", WoW.now - 80) }))
    check(entry("warband", A) ~= nil, "a reply with A but no plugin data for it doesn't clear A")
    T.LibSync.Apply("Karvel", reply({ rec(A, "Alpha", WoW.now - 70), "plugin_warband:" }))
    check(entry("warband", A) ~= nil, "  nor does an empty blob")
    got = {}
    T.LibSync.Apply("Karvel", reply({ rec(A, "Alpha", WoW.now - 60), "plugin_warband:bags=9" }))
    eq(got[1], "warband:" .. A .. ":bags=9", "A's data from its peer is handed over")
    eq(entry("warband", A), nil, "  and clears A (Karvel-Realm, karvel, Karvel: one peer)")
    check(entry("warband", B) ~= nil, "  B's entry stays")
    eq(entry("legacy", A).tries, 0, "  and A's entry of a plugin not loaded")

    -- A recovery request that fails to leave counts nothing; ordinary sync goes on.
    session("warband", "loremaster")
    WoW.sendResults = { 12 }
    WoW.flushTimers()
    eq(requests(), "0", "the next session's recovery request")
    eq(entry("warband", B).tries, 1, "  failing to leave, it counts no try")
    T.RequestCharacters("WHISPER", "karvel")
    eq(requests(), tostring(stored), "  and the ordinary pull still uses the saved watermark")

    -- Sent, with a full reply that never comes (too large): a try a session, then the entry goes.
    session("warband", "loremaster"); WoW.flushTimers()
    eq(entry("warband", B).tries, 2, "a full reply that never comes: a second try")
    T.RequestCharacters("WHISPER", "karvel")
    eq(requests(), "0," .. tostring(stored), "  ordinary sync unaffected")
    session("warband", "loremaster"); WoW.flushTimers()
    eq(entry("warband", B).tries, 3, "  a third")
    requests()
    session("warband", "loremaster")
    eq(entry("warband", B), nil, "after three, the next registration drops the entry")
    eq(entry("loremaster", C), nil, "  each plugin's alike")
    eq(AltStableConfig.missedPluginPulls.loremaster, nil, "  an emptied plugin leaves no table behind")
    WoW.flushTimers()
    eq(requests(), "", "  and no recovery request goes")
    eq(entry("legacy", A).tries, 0, "a plugin never loaded keeps its entry throughout")

    -- An entry of a character the core has no named record of goes at registration.
    AltStableConfig.missedPluginPulls.warband = { ["Player-449-Z"] = { peer = "karvel", short = "Karvel", tries = 0 } }
    session("warband")
    eq(entry("warband", "Player-449-Z"), nil, "an orphan entry is dropped at registration")
    WoW.flushTimers()
    eq(requests(), "", "  and plans no recovery")

    -- Forgetting the character drops its entries, every plugin's.
    AltStableConfig.missedPluginPulls.warband = { [A] = { peer = "karvel", short = "Karvel", tries = 0 } }
    AltStable.ForgetCharacter(A)
    eq(entry("warband", A), nil, "forgetting a character drops its entries")
    eq(entry("legacy", A), nil, "  a plugin not loaded's too")
    AltStableConfig.missedPluginPulls.warband = { [B] = { peer = "karvel", short = "Karvel", tries = 0 } }
    AltStable.MarkCharacterForgotten(B, WoW.now)
    eq(entry("warband", B), nil, "  a received forget (no record here) too")

    -- A marked peer that isn't a sync target gets no request; one only a plugin
    -- not loaded waits for, none either.
    AltStableDB[B] = rec(B, "Beta", WoW.now - 10)
    AltStableConfig.forgottenCharacters = {}
    AltStableConfig.missedPluginPulls = { warband = { [B] = { peer = "stranger", short = "Stranger", tries = 0 } },
                                          legacy = { [B] = { peer = "karvel", short = "Karvel", tries = 0 } } }
    session("warband")
    WoW.flushTimers()
    eq(requests(), "", "a marked peer outside the sync targets, or a plugin not loaded: no recovery request")
    eq(entry("warband", B).tries, 0, "  and no try counted")
    -- A plugin with nothing to receive doesn't act on its entries: no drop,
    -- no recovery, no tries - also when another plugin's recovery goes.
    AltStableConfig.missedPluginPulls = {
        warband = { [B] = { peer = "karvel", short = "Karvel", tries = 0 } },
        legacy = { [B] = { peer = "karvel", short = "Karvel", tries = 0 },
                   ["Player-449-Z"] = { peer = "karvel", short = "Karvel", tries = 3 } } }
    session()
    AltStable.RegisterPlugin({ id = "legacy", label = "L", OnActivate = function() end })
    WoW.flushTimers()
    eq(requests(), "", "a plugin that receives nothing plans no recovery")
    eq(entry("legacy", "Player-449-Z").tries, 3, "  nor drops its entries")
    AltStable.RegisterPlugin(plugin("warband"))
    WoW.flushTimers()
    eq(requests(), "0", "another plugin's recovery goes")
    eq(entry("warband", B).tries .. "/" .. entry("legacy", B).tries, "1/0", "  counting no try for one that receives nothing")
    -- An entry missed again from another peer while the request was on its way
    -- isn't counted against the new peer.
    session("warband")
    WoW.ctlDefer = true
    WoW.flushTimers()
    T.LibSync.Apply("Other", reply({ rec(B, "Beta", WoW.now - 5), "plugin_legacy:x" }))   -- (legacy not loaded)
    AltStableConfig.missedPluginPulls.warband[B] = { peer = "other", short = "Other", tries = 0 }
    WoW.ctlDrain()
    WoW.ctlDefer = false
    eq(entry("warband", B).peer .. "/" .. entry("warband", B).tries, "other/0",
       "an entry re-marked from another peer before the request left gets no try")
    -- A peer reachable after the startup pass gets its own recovery, once
    -- (Codex review of #465).
    do
        local L = T.LibSync
        local realInst = L.inst
        local fake = { messages = true, peers = {} }
        -- Every send is accepted and leaves (a refused one would be retried
        -- when the peer is found again: see the offline tests below).
        function fake.SendTo(_, _, done) if done then done(nil, "sent") end return 1 end
        function fake.Peers() return fake.peers end
        local bee = { name = "Bee", guid = "Player-449-BEE", realm = "R", faction = "Alliance" }
        -- Recovery requests only (watermark 0): the stand-in library's own
        -- discovery ticks re-send ordinary pulls on every flush.
        local function recoveries()
            local n = 0
            for w in requests():gmatch("[^,]+") do if w == "0" then n = n + 1 end end
            return n
        end
        requests()
        local cee = { name = "Cee", guid = "Player-449-CEE", realm = "R", faction = "Alliance" }
        AltStableConfig.whitelist = {}
        AltStableConfig.peerWatermarks = { Bee = stored, Cee = stored, karvel = stored }
        AltStableConfig.missedPluginPulls = { warband = { [B] = { peer = "bee", short = "Bee", tries = 0 },
                                                          [A] = { peer = "karvel", short = "Karvel", tries = 0 } } }
        AltStableDB[A] = rec(A, "Alpha", WoW.now - 10)
        AltStableConfig.forgottenCharacters = {}
        session("warband")
        WoW.flushTimers()
        eq(recoveries(), 0, "the startup pass: neither marked peer is a sync target yet, no recovery")
        L.inst = fake; L.Forget()
        fake.peers = { bee }
        L.OnMessage(L.MSG_CAP .. "|1", bee)
        eq(requests(), tostring(stored), "a Battle.net peer found later: its ordinary pull keeps its watermark")
        WoW.flushTimers()
        eq(recoveries(), 1, "  and ~10 s later its own recovery request asks for everything")
        L.OnMessage(L.MSG_CAP .. "|1", bee)
        WoW.flushTimers()
        eq(recoveries(), 0, "  found again the same session: no second recovery")
        -- A peer with nothing pending gets none.
        fake.peers = { bee, cee }
        L.OnMessage(L.MSG_CAP .. "|1", cee)
        eq(requests(), tostring(stored), "a peer with nothing pending: its ordinary pull")
        WoW.flushTimers()
        eq(recoveries(), 0, "  and no recovery")
        -- Come online (a whitelisted peer): the same, after its ordinary pull.
        AltStableConfig.whitelist = { "karvel" }
        onEvent(T.frame, "CHAT_MSG_SYSTEM", "karvel has come online. |Hplayer:karvel|h[karvel]|h")
        local before = #asked
        WoW.flushTimers()
        eq(asked[before + 1] .. "," .. recoveries(), tostring(stored) .. ",1",
           "a marked peer come online: its ordinary pull keeps its watermark, then one recovery")
        onEvent(T.frame, "CHAT_MSG_SYSTEM", "karvel has come online. |Hplayer:karvel|h[karvel]|h")
        WoW.flushTimers()
        eq(recoveries(), 0, "  come online again: no second recovery")
        fake.peers = {}
        L.inst = realInst
        L.Forget()
    end
    -- A whitelisted peer still offline at the startup pass: that request
    -- doesn't count, and its recovery comes when it comes online (Codex review
    -- of #465). Both signals: refused at send (TargetOffline), and the server's
    -- "No player named" line after it left.
    do
        local online = "karvel has come online. |Hplayer:karvel|h[karvel]|h"
        local function startup()
            AltStableConfig.whitelist = { "karvel" }
            AltStableConfig.peerWatermarks = { karvel = stored }
            AltStableConfig.missedPluginPulls = { warband = { [A] = { peer = "karvel", short = "Karvel", tries = 0 } } }
            AltStableDB[A] = rec(A, "Alpha", WoW.now - 10)
            AltStableConfig.forgottenCharacters = {}
            session("warband")
            requests()
        end
        startup()
        WoW.sendResults = { Enum.SendAddonMessageResult.TargetOffline }
        WoW.flushTimers()
        eq(requests() .. "/" .. entry("warband", A).tries, "0/0",
           "a startup recovery refused as offline counts no try")
        onEvent(T.frame, "CHAT_MSG_SYSTEM", online)
        WoW.flushTimers()
        eq(requests() .. "/" .. entry("warband", A).tries, tostring(stored) .. ",0/1",
           "  and when the peer comes online: its ordinary pull, then its recovery")
        onEvent(T.frame, "CHAT_MSG_SYSTEM", online)
        WoW.flushTimers()
        eq(requests() .. "/" .. entry("warband", A).tries, "/1",
           "  online again after that recovery left: no second one (the pull is throttled)")

        startup()
        WoW.flushTimers()
        eq(requests() .. "/" .. entry("warband", A).tries, "0/1", "a startup recovery that left counts a try")
        onEvent(T.frame, "CHAT_MSG_SYSTEM", ERR_CHAT_PLAYER_NOT_FOUND_S:format("karvel"))
        eq(entry("warband", A).tries, 0, "  the server says the peer is offline: the try is given back")
        onEvent(T.frame, "CHAT_MSG_SYSTEM", online)
        WoW.flushTimers()
        eq(requests() .. "/" .. entry("warband", A).tries, tostring(stored) .. ",0/1",
           "  and when it comes online: its ordinary pull, then its recovery")

        -- A later message refused (the peer logged off since): not the recovery's.
        startup()
        WoW.flushTimers()
        requests()
        WoW.now = WoW.now + 11
        WoW.sendResults = { Enum.SendAddonMessageResult.TargetOffline }
        T.RequestCharacters("WHISPER", "karvel", true)
        eq(requests() .. "/" .. entry("warband", A).tries, tostring(stored) .. "/1",
           "a later request refused as offline: the recovery that left keeps its try")
        onEvent(T.frame, "CHAT_MSG_SYSTEM", online)
        WoW.flushTimers()
        eq(requests(), "", "  and coming online then gets no second recovery (the pull is throttled)")

        -- Given back only to the entries that request counted, never below 0.
        startup()
        AltStableConfig.missedPluginPulls.warband[B] = { peer = "karvel", short = "Karvel", tries = 0 }
        AltStableDB[B] = rec(B, "Beta", WoW.now - 10)
        WoW.flushTimers()
        AltStableConfig.missedPluginPulls.warband[A] = { peer = "other", short = "Other", tries = 1 }
        AltStableConfig.missedPluginPulls.warband[B] = { peer = "karvel", short = "Karvel", tries = 0 }
        onEvent(T.frame, "CHAT_MSG_SYSTEM", ERR_CHAT_PLAYER_NOT_FOUND_S:format("karvel"))
        eq(entry("warband", A).peer .. "/" .. entry("warband", A).tries .. "," .. entry("warband", B).tries,
           "other/1,0", "an entry re-marked since the request left is not given a try back")

        -- Come online before the startup pass: one recovery, from whichever runs first.
        startup()
        onEvent(T.frame, "CHAT_MSG_SYSTEM", online)
        WoW.flushTimers()
        local n = 0
        for w in requests():gmatch("[^,]+") do if w == "0" then n = n + 1 end end
        eq(n .. "/" .. entry("warband", A).tries, "1/1", "online before the startup pass: one recovery in all")
    end
    AltStable.plugins = {}
    T.LibSync.SendRequest = realSendRequest
    WoW.reset()
end

WoW.finish("test_comm", testsRun - failures, failures)
