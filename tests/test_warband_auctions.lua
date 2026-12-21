------------------------------------------------------------
-- test_warband_auctions.lua - each character's auctions in the Warband (#505)
--
-- Pinned (docs/forever-api-notes.md, "Own auctions", measured on 71309):
--   * the owned list is asked for once a visit and again after a post, read
--     only while the auction house is open and only when complete, by auction
--     ID; the second answer to one query, or a second's wobble in the time
--     left, writes nothing; the visit's first read confirms (restamps);
--   * an auction counts on the auction house until its time is up, then not at
--     all: never as mail, since it may have sold;
--   * a cancel AUCTION_CANCELED names (gear) is mail until the owner's next
--     inbox read, 30 days at most, and only with the mail setting on; a
--     commodity's (114) names nothing and its auction is simply dropped, as is
--     one sold or gone unseen; a sale sends AUCTION_CANCELED too, with the
--     real ID, and is never mail (#741);
--   * sync: |at= and |a= come last and hide from an older client's first
--     matches; taken by their own stamp; absent, older, never read or
--     malformed keeps what is held; a dated empty list clears; the returns
--     ride whatever the sender's mail setting; a newer stamp is "advanced";
--   * shown: the item counts, the tooltip (its icon and its stale note), the
--     grid, the hover's key and ItemMapsFor (Search, the Bags tooltip); an
--     open view is told when an auction's time is up.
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

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("Theme.lua")
dofile("Skin.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
dofile("tests/libmailbox.lua")
LoadMailbox()
dofile("Plugins/Warband/WarbandTabs.lua")
dofile("ItemActions.lua")
dofile("Plugins/Warband/AltStableWarband.lua")
WoW.flushTimers()

local plugin
for _, p in ipairs(AltStable.plugins or {}) do if p.id == "warband" then plugin = p end end
assert(plugin, "the Warband plugin registers")
local T = plugin._test

local ME = UnitGUID("player")
local B = "Player-1-0000000B"
local function resetDB()
    AltStableDB = {
        [ME] = { guid = ME, name = "Kalden Selwyn", class = "MAGE",   realm = "PvE" },
        [B]  = { guid = B,  name = "Eldwyn Moon",   class = "PRIEST", realm = "PvE" },
    }
    AltStableWarbandDB = {}
    AltStableConfig.warbandMail = nil
end
resetDB()

-- The auction house, as measured: the list is the query's answer, complete
-- or not; a row as OwnedAuctionInfo.
local owned, full, queries = {}, false, {}
C_AuctionHouse = rawget(_G, "C_AuctionHouse") or {}
C_AuctionHouse.HasFullOwnedAuctionResults = function() return full end
C_AuctionHouse.GetOwnedAuctions = function() return owned end
C_AuctionHouse.QueryOwnedAuctions = function(sorts) queries[#queries + 1] = sorts end
-- Other requests, as an auction addon or Blizzard's window sends them (#679).
local throttleReady = true
C_AuctionHouse.PostItem = function() end
C_AuctionHouse.SendSellSearchQuery = function() end
C_AuctionHouse.IsThrottledMessageSystemReady = function() return throttleReady end
local clock = 100
GetTime = function() return clock end
-- Who called a request: the stack the hooks read. Nothing readable counts
-- as an addon.
local stack = "[C]: ?"
debugstack = function() return stack end
local BLIZZARD = "[Interface/AddOns/AltStableWarband/AltStableWarband.lua]:990\n"
    .. "[Interface/AddOns/Blizzard_AuctionHouseUI/Blizzard_AuctionHouseSellFrame.lua]:600"
local TSM = "[Interface/AddOns/AltStableWarband/AltStableWarband.lua]:990\n"
    .. "[Interface/AddOns/TradeSkillMaster/LibTSMWoW/Source/API/AuctionHouseWrapper.lua]:731"
local OURS = "[Interface/AddOns/AltStableWarband/AltStableWarband.lua]:990\n[C]: ?"
Enum.AuctionStatus = Enum.AuctionStatus or { Active = 0, Sold = 1 }
Enum.AuctionHouseSortOrder = Enum.AuctionHouseSortOrder or { Price = 0, Name = 1 }
local function row(id, item, n, left, status, link)
    return { auctionID = id, itemKey = { itemID = item }, quantity = n, timeLeftSeconds = left,
             status = status or Enum.AuctionStatus.Active, itemLink = link }
end

local CLOTH, SWORD, OTHER = 3356, 5571, 4238
local function mine() return AltStableWarbandDB[ME] or {} end
local function entry(id)
    for _, e in ipairs(mine().ah or {}) do if e.id == id then return e end end
end
local function update() WoW.fire("OWNED_AUCTIONS_UPDATED") end
local function maps(guid) return AltStable.ItemMapsFor(guid or ME) or {} end
local function at(map, id) return map and map[id] end

------------------------------------------------------------
-- Reading the list
------------------------------------------------------------

full, owned = true, { row(1001, CLOTH, 4, 7190) }
update()
eq("a list with the auction house closed is not read", mine().ah, nil)

WoW.fire("AUCTION_HOUSE_SHOW")
eq("opening asks for the list once", #queries, 1)
eq("  sorted as Blizzard's Auctions tab asks", queries[1] and queries[1][1].sortOrder, Enum.AuctionHouseSortOrder.Name)
WoW.fire("AUCTION_HOUSE_SHOW")
eq("  and not again within the visit", #queries, 1)

full = false
update()
eq("a list not complete yet is not read", mine().ah, nil)

full = true
owned = { row(1001, CLOTH, 4, 7190), row(1002, SWORD, 1, 7190, nil, "|Hitem:5571|h[x]|h") }
local t0 = WoW.now
update()
eq("a complete list is read", #(mine().ah or {}), 2)
eq("  by auction", entry(1001) and entry(1001).item, CLOTH)
eq("  with its quantity", entry(1001) and entry(1001).n, 4)
eq("  and when it ends", entry(1001) and entry(1001).x, t0 + 7190)
eq("  stamped with the read", mine().ahStamp, t0)
eq("  which moves the record's watermark", mine().stamp, t0)
eq("on the auction house in the item maps", at(maps().ah, CLOTH), 4)
local armed = false
for _, t in ipairs(WoW.timers) do if t.delay == 7191 then armed = true end end
check("  and a timer waits for its end", armed)

WoW.now = WoW.now + 1
owned = { row(1001, CLOTH, 4, 7188), row(1002, SWORD, 1, 7188, nil, "|Hitem:5571|h[x]|h") }
update()
eq("the query's second answer, a second's wobble apart, writes nothing", mine().ahStamp, t0)
eq("  and keeps the end it had", entry(1001).x, t0 + 7190)

-- A commodity partly sold: fewer left.
WoW.now = WoW.now + 60
owned[1] = row(1001, CLOTH, 2, 7100)
update()
eq("a commodity partly sold: its new quantity", entry(1001).n, 2)
eq("  the unchanged auction keeps the end it had", entry(1002).x, t0 + 7190)
eq("  recorded", mine().ahStamp, WoW.now)

-- A secret or unreadable row: the last good read stays.
local before = mine().ahStamp
WoW.now = WoW.now + 60
owned[1] = row(1001, CLOTH, WoW.secret(1), 7000)
update()
eq("a secret quantity leaves the last read alone", entry(1001).n, 2)
owned[1] = { auctionID = 1001, quantity = 1, status = 0 }
update()
eq("  so does a row without its item", entry(1001).n, 2)
eq("  neither recorded", mine().ahStamp, before)
owned[1] = row(1001, CLOTH, 2, 7100)

-- Posting: Blizzard's window doesn't ask again, so this does, once, when
-- the auction house has gone quiet (#679): a request between an auction
-- addon's posts made them fail.
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1003)
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1004)
eq("a post asks nothing at once", #queries, 1)
local waits = 0
for _, t in ipairs(WoW.timers) do if t.delay == 10 then waits = waits + 1 end end
eq("  one timer for a multisell's posts, waiting the 10 s of quiet", waits, 1)
clock = clock + 9
WoW.flushTimers()
eq("  nothing asked before 10 s of quiet", #queries, 1)
clock = clock + 1
WoW.flushTimers()
eq("  asked once, after 10 s with no request", #queries, 2)
WoW.flushTimers()
eq("  and only once", #queries, 2)

-- Anyone's request in the meantime starts the quiet again.
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1005)
clock = clock + 6
C_AuctionHouse.SendSellSearchQuery()
clock = clock + 6
WoW.flushTimers()
eq("an addon's search 6 s after a post: still waiting", #queries, 2)
clock = clock + 3
WoW.flushTimers()
eq("  not before 10 s after the search", #queries, 2)
clock = clock + 1
WoW.flushTimers()
eq("  then asked", #queries, 3)

-- An addon's own post (the hooked call, before its event) counts too.
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1006)
clock = clock + 8
C_AuctionHouse.PostItem()
clock = clock + 2
WoW.flushTimers()
eq("a post through the API resets the quiet", #queries, 3)
clock = clock + 8
WoW.flushTimers()
eq("  asked 10 s after it", #queries, 4)

-- The throttle not ready: wait for it.
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1007)
throttleReady = false
clock = clock + 10
WoW.flushTimers()
eq("quiet, but the throttle isn't ready: nothing asked", #queries, 4)
throttleReady = true
clock = clock + 1
WoW.flushTimers()
eq("  asked once it is", #queries, 5)

-- Someone else asks (TSM, when its post run ends) and the complete list
-- holds the posted auctions: ours isn't sent.
local listed = owned
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1008)
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1010)
clock = clock + 2
C_AuctionHouse.QueryOwnedAuctions({})
owned = { listed[1], listed[2], row(1008, OTHER, 1, 7190) }
update()
clock = clock + 20
WoW.flushTimers()
eq("a list holding one of two posts: ours still goes", #queries, 7)
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1012)
clock = clock + 2
C_AuctionHouse.QueryOwnedAuctions({})
owned = { listed[1], listed[2], row(1012, OTHER, 1, 7190) }
update()
clock = clock + 20
WoW.flushTimers()
WoW.flushTimers()
eq("a list holding the post: ours is dropped", #queries, 8)

-- An older answer (no request ID on Forever) lacking the post: still owed,
-- whatever query came after it (Codex review of #681).
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1014)
C_AuctionHouse.QueryOwnedAuctions({})
owned = { listed[1], listed[2] }
update()
clock = clock + 10
WoW.flushTimers()
eq("a complete list without the post: ours still goes", #queries, 10)
owned = listed
update()

-- An event without a usable ID: owed until we ask.
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 0)
update()
clock = clock + 10
WoW.flushTimers()
eq("a post without an ID: no list confirms it, ours goes", #queries, 11)

-- The post itself counts, even when no hooked request came before it.
clock = clock + 60
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1011)
clock = clock + 5
WoW.flushTimers()
eq("a post a minute after the last request: still 10 s of quiet", #queries, 11)
clock = clock + 5
WoW.flushTimers()
eq("  then asked", #queries, 12)

-- Posting with Blizzard's window alone: the short wait, as before #679, so
-- a player who posts and walks off is counted (Codex review of #681).
WoW.fire("AUCTION_HOUSE_CLOSED")
stack = OURS
WoW.fire("AUCTION_HOUSE_SHOW")                  -- our own query: not an addon's
eq("a new visit asks once", #queries, 13)
stack = BLIZZARD
C_AuctionHouse.SendSellSearchQuery()
C_AuctionHouse.PostItem()
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1015)
clock = clock + 0.5
WoW.flushTimers()
eq("Blizzard's window posted: asked after half a second", #queries, 14)
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.fire("AUCTION_HOUSE_SHOW")
eq("  (a new visit)", #queries, 15)
C_AuctionHouse.SendSellSearchQuery()           -- Blizzard's window searched, posted nothing
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1016)
clock = clock + 0.5
WoW.flushTimers()
eq("a post seen only as its event (a search isn't a post): the 10 s of quiet", #queries, 15)
clock = clock + 10
WoW.flushTimers()
eq("  then asked", #queries, 16)

-- An addon at the auction house this visit: the long wait, even for posts
-- through Blizzard's window.
stack = TSM
C_AuctionHouse.SendSellSearchQuery()
stack = BLIZZARD
C_AuctionHouse.PostItem()
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1017)
clock = clock + 0.5
WoW.flushTimers()
eq("an addon searched this visit: no quick query", #queries, 16)
clock = clock + 10
WoW.flushTimers()
eq("  asked after the quiet", #queries, 17)

-- A long wait pending when the visit ends: closing cancels it, so a quick
-- reopen gets its own timer (Codex review of #681).
stack = TSM
C_AuctionHouse.PostItem()
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1018)
clock = clock + 2
WoW.fire("AUCTION_HOUSE_CLOSED")
stack = OURS
WoW.fire("AUCTION_HOUSE_SHOW")
eq("closed and reopened with a long wait pending: the visit's query", #queries, 18)
stack = BLIZZARD
C_AuctionHouse.PostItem()
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1019)
local quick, long = 0, 0
for _, t in ipairs(WoW.timers) do
    if t.delay == 0.5 then quick = quick + 1 elseif t.delay == 10 then long = long + 1 end
end
eq("  the new visit's post has its own half-second timer", quick, 1)
eq("  and the old visit's long one is gone", long, 0)
clock = clock + 0.5
WoW.flushTimers()
eq("  a Blizzard post in the new visit: asked after half a second", #queries, 19)
clock = clock + 20
WoW.flushTimers()
eq("  and the old visit's wait asks nothing", #queries, 19)
stack = "[C]: ?"
queries = { queries[1], queries[2] }

WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1009)
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.flushTimers()
eq("  not once the window has closed", #queries, 2)
WoW.fire("AUCTION_HOUSE_SHOW")
queries = { queries[1], queries[2] }
eq("  (opened again: asked again)", #queries, 2)

------------------------------------------------------------
-- Cancelled, sold, expired
------------------------------------------------------------

-- As the client sends them, one after the other (measured): a cancel's
-- notification is 1 (AuctionRemoved), a sale's 4 (AuctionSold).
local function cancel(id)
    WoW.fire("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", 1, "", id)
    WoW.fire("AUCTION_CANCELED", id)
end
local function sell(id, name)
    WoW.fire("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", 4, name or "Made Up", id)
    WoW.fire("AUCTION_CANCELED", id)
end

-- Gear: AUCTION_CANCELED names it. On its way to the mailbox.
WoW.now = WoW.now + 60
local cancelledAt = WoW.now
cancel(1002)
eq("a cancel the game names is returned", entry(1002) and entry(1002).r, cancelledAt)
eq("  recorded at once", mine().ahStamp, cancelledAt)
eq("  no longer on the auction house", at(maps().ah, SWORD), nil)
eq("  but in the mail", at(maps().mail, SWORD), 1)
local _, hs = T.CountItem(SWORD)
eq("  in the item's count too", hs[1] and hs[1].mail, 1)
eq("  not on sale there", hs[1] and hs[1].ah, 0)
owned = { row(1001, CLOTH, 2, 7000) }
WoW.now = WoW.now + 1
update()
eq("  and stays returned once the list no longer has it", entry(1002) and entry(1002).r, cancelledAt)

-- A commodity's cancel names 114 (measured): nothing to tie it to.
cancel(114)
eq("a commodity's cancel (114) changes nothing", entry(1001) and entry(1001).r, nil)
owned = {}
WoW.now = WoW.now + 1
update()
eq("  its auction gone from the list: dropped", entry(1001), nil)
eq("  never counted as mail", at(maps().mail, CLOTH), nil)
eq("  nor on sale", at(maps().ah, CLOTH), nil)

-- Sold: a Sold row, or simply gone.
owned = { row(1005, OTHER, 1, 7000), row(1006, OTHER, 1, 7000) }
WoW.now = WoW.now + 1
update()
owned = { row(1005, OTHER, 1, 6990, Enum.AuctionStatus.Sold) }
WoW.now = WoW.now + 1
update()
eq("a Sold row is no longer on sale", entry(1005), nil)
eq("  nor one gone without a cancel", entry(1006), nil)
eq("  neither in the mail", at(maps().mail, OTHER), nil)

-- Sold while we listen (#741): the game "cancels" it with its real ID.
owned = { row(1020, OTHER, 1, 7000), row(1021, OTHER, 5, 7000) }
WoW.now = WoW.now + 1
update()
WoW.now = WoW.now + 1
sell(1020)
eq("a sold item is not mail", at(maps().mail, OTHER), nil)
eq("  and leaves the auction house at once", entry(1020), nil)
eq("  recorded then", mine().ahStamp, WoW.now)
sell(1021)
eq("a sold stack is not mail either", at(maps().mail, OTHER), nil)
eq("  and stays until the next list: it may have sold in part", at(maps().ah, OTHER), 5)
WoW.fire("AUCTION_CANCELED", 1021)
eq("a cancel with no word that it was removed is not mail", at(maps().mail, OTHER), nil)
WoW.fire("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", 1, "", 1021)
sell(1021)
eq("  nor is a sale after a cancel that never came", at(maps().mail, OTHER), nil)
WoW.fire("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", 1, "", 555)
WoW.fire("AUCTION_CANCELED", 1021)
eq("  nor one when another auction was removed", at(maps().mail, OTHER), nil)
sell(777)
eq("a sale of an auction we never read changes nothing", at(maps().ah, OTHER), 5)
cancel(1021)
eq("a real cancel still is mail", at(maps().mail, OTHER), 5)
AltStableWarbandDB[ME].ah = { entry(1002), { id = 1021, item = OTHER, n = 5, x = WoW.now + 7000 } }
WoW.fire("AUCTION_CANCELED", 1021)
eq("  its notification counts for one cancel only", at(maps().mail, OTHER), nil)
AltStableWarbandDB[ME].ah = { entry(1002) }

-- Past its time: off the count, and not mail either (it may have sold).
owned = { row(1007, OTHER, 3, 100) }
WoW.now = WoW.now + 1
update()
eq("an auction counts while it runs", at(maps().ah, OTHER), 3)
WoW.now = WoW.now + 101
eq("  not past its time", at(maps().ah, OTHER), nil)
eq("  and isn't credited to the mail", at(maps().mail, OTHER), nil)
AltStableWarbandDB[ME].ah[#AltStableWarbandDB[ME].ah + 1] = { id = 1010, item = 9999, n = 1, x = WoW.now + 50 }
cancel(1010)
eq("  and goes from the record at its next write", entry(1007), nil)

-- The return, until the owner's inbox has been read after it.
eq("the return still counts as mail", at(maps().mail, SWORD), 1)
AltStableConfig.warbandMail = false
eq("  not with the mail setting off", at(maps().mail, SWORD), nil)
AltStableConfig.warbandMail = nil
AltStableWarbandDB[ME].mailStamp = cancelledAt + 5
AltStableWarbandDB[ME].mail = { [SWORD] = 1 }
eq("  the inbox read after it counts it instead, once", at(maps().mail, SWORD), 1)
AltStableWarbandDB[ME].mail = {}
eq("  and the return no longer does", at(maps().mail, SWORD), nil)
AltStableWarbandDB[ME].mailStamp, AltStableWarbandDB[ME].mail = nil, nil
WoW.now = cancelledAt + 30 * 86400 + 1
eq("  nor 30 days on", at(maps().mail, SWORD), nil)

-- Closed: nothing read, nothing asked.
WoW.fire("AUCTION_HOUSE_CLOSED")
local n = #queries
owned = {}
local stampBefore = mine().ahStamp
update()
eq("closed: the emptied list isn't read", mine().ahStamp, stampBefore)
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
WoW.flushTimers()
eq("  and nothing is asked", #queries, n)

-- The next visit's first read is recorded even unchanged: it confirms.
WoW.fire("AUCTION_HOUSE_SHOW")
eq("a new visit asks again", #queries, n + 1)
owned = { row(1008, OTHER, 1, 7000) }
update()
local first = mine().ahStamp
WoW.now = WoW.now + 5
update()
eq("  an unchanged second read writes nothing", mine().ahStamp, first)
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.now = WoW.now + 5
update()
eq("  the next visit's first read confirms the same list", mine().ahStamp, WoW.now)
eq("  an expired return was pruned on the way", entry(1002), nil)
WoW.fire("AUCTION_HOUSE_CLOSED")

------------------------------------------------------------
-- Sync
------------------------------------------------------------

resetDB()
local A = T.Auctions
eq("encode: by ID, a return with its time", A.Encode({ { id = 9, item = 2, n = 1, x = 50, r = 40 },
                                                         { id = 3, item = 7, n = 5, x = 60 } }),
   "3:7,5,60/9:2,1,50,40")
eq("parse: back again", A.Encode(A.Parse("9:2,1,50,40/3:7,5,60")), "3:7,5,60/9:2,1,50,40")
eq("  empty is none", #A.Parse(""), 0)
eq("  a zero count is malformed", A.Parse("3:7,0,60"), nil)
eq("  so is an ID twice", A.Parse("3:7,1,60/3:7,1,60"), nil)
eq("  or a stray separator", A.Parse("3:7,1,60/"), nil)
eq("  or a leading zero", A.Parse("03:7,1,60"), nil)
eq("  or six fields", A.Parse("3:7,1,60,40,9"), nil)
eq("  or a zero count beside a return", A.Parse("3:7,0,60,40"), nil)

local NOW = WoW.now
AltStableWarbandDB[ME] = { bags = { [2589] = 4 }, bank = {}, bagsStamp = NOW - 50, bankStamp = NOW - 80,
                           ah = { { id = 11, item = 2589, n = 3, x = NOW + 999 },
                                  { id = 12, item = SWORD, n = 1, x = NOW + 999, r = NOW - 10 } },
                           ahStamp = NOW - 10 }
AltStableWarbandDB[ME].stamp = NOW - 10
local blob = T.SerializePlayer(ME)
check("the auctions ride last", blob:match("|at=" .. (NOW - 10) .. "|a=11:2589,3," .. (NOW + 999)
                                          .. "/12:" .. SWORD .. ",1," .. (NOW + 999) .. "," .. (NOW - 10) .. "$") ~= nil, blob)
-- An older client's first matches still find its own fields.
eq("an older reader's s= is the stamp", tonumber(blob:match("s=(%d+)")), NOW - 10)
eq("  its b= the bags", blob:match("b=([^|]*)"), "2589,4")
eq("  its k= the bank", blob:match("k=([^|]*)"), "")
AltStableConfig.warbandMail = false
check("the returns ride with the sender's mail off too (a relay must not blank them)",
      T.SerializePlayer(ME):find("/12:", 1, true), T.SerializePlayer(ME))
AltStableConfig.warbandMail = nil
AltStableWarbandDB[ME].ah, AltStableWarbandDB[ME].ahStamp = nil, nil
check("never read: no auction fields", not T.SerializePlayer(ME):find("|at=", 1, true))

local function peer(rest) return "v1|s=100|kt=0|bt=100|b=|k=" .. rest end
local function held() return AltStableWarbandDB[B] and AltStableWarbandDB[B].ah end
eq("a blob's auctions are taken", T.DeserializePlayer(B, peer("|at=100|a=5:2589,3," .. (NOW + 999))), true)
eq("  read", held() and held()[1].n, 3)
eq("  with their stamp", AltStableWarbandDB[B].ahStamp, 100)
eq("  which moves the record's", AltStableWarbandDB[B].stamp, 100)
check("the same again is nothing new", not T.DeserializePlayer(B, peer("|at=100|a=5:2589,3," .. (NOW + 999))))
T.DeserializePlayer(B, peer(""))
eq("a blob without them (an older client) keeps them", held() and held()[1].n, 3)
T.DeserializePlayer(B, peer("|at=90|a=5:2589,1," .. (NOW + 999)))
eq("  an older stamp keeps them", held()[1].n, 3)
T.DeserializePlayer(B, peer("|at=0|a="))
eq("  never read (0) keeps them", held()[1].n, 3)
local C = "Player-1-0000000C"
AltStableDB[C] = { guid = C, name = "Kalmor Sun", class = "WARRIOR", realm = "PvP" }
T.DeserializePlayer(C, peer("|at=0|a=5:2589,3," .. (NOW + 999)))
eq("  and a list said never read is not taken", AltStableWarbandDB[C] and AltStableWarbandDB[C].ah, nil)
AltStableDB[C], AltStableWarbandDB[C] = nil, nil
T.DeserializePlayer(B, peer("|at=120"))
eq("  a stamp without its list keeps them", held()[1].n, 3)
T.DeserializePlayer(B, peer("|at=120|a=5:2589,0,9"))
eq("  a malformed list keeps them", held()[1].n, 3)
eq("  and their stamp", AltStableWarbandDB[B].ahStamp, 100)
T.DeserializePlayer(B, peer("|at=100|a=5:2589,2," .. (NOW + 999)))
eq("an equal stamp with other contents is taken (two changes in a second)", held()[1].n, 2)
eq("a newer stamp alone is news for the relay",
   T.DeserializePlayer(B, peer("|at=130|a=5:2589,2," .. (NOW + 999))), true)
T.DeserializePlayer(B, peer("|at=140|a="))
eq("a dated empty list: none on sale", held(), nil)
eq("  dated", AltStableWarbandDB[B].ahStamp, 140)
T.DeserializePlayer(B, peer("|at=150|a=6:2589,2," .. (NOW + 999)))
AltStableWarbandDB[ME] = nil   -- the bags the blob test held

------------------------------------------------------------
-- Shown
------------------------------------------------------------

local total, holders = T.CountItem(2589)
eq("an item's count includes the auction house", total, 2)
eq("  the holder's place", holders[1] and holders[1].ah, 2)
eq("  dated", holders[1] and holders[1].ahStamp, 150)
local agg = T.gather()
eq("the grid's cell counts it", agg[2589] and agg[2589].total, 2)
eq("  by holder", agg[2589] and agg[2589].holders[1].ah, 2)
eq("the item maps say where", at(maps(B).ah, 2589), 2)

local function lines(tt) return table.concat(tt.out, "\n") end
local function Tip()
    local tt = { out = {} }
    function tt:AddLine(t) self.out[#self.out + 1] = tostring(t) end
    function tt:AddDoubleLine(l, r) self.out[#self.out + 1] = tostring(l) .. " => " .. tostring(r) end
    function tt:Show() end
    return tt
end
local tt = Tip()
T.AppendBreakdown(tt, total, holders, nil, 160)
check("the tooltip shows it with the auction icon", lines(tt):find("2|TInterface\\Minimap\\Tracking\\Auctioneer", 1, true),
      lines(tt))
check("  no stale note while fresh", not lines(tt):find("Auction data may be out of date", 1, true))
holders[1].bags = 5
tt = Tip()
T.AppendBreakdown(tt, 7, holders, nil, 160)
check("  summed with the bags", lines(tt):find("=> 7=5", 1, true), lines(tt))
holders[1].bags = 0
tt = Tip()
T.AppendBreakdown(tt, total, holders, nil, 150 + 8 * 86400)
check("  an old read says so", lines(tt):find("Auction data may be out of date", 1, true), lines(tt))

-- The hover's key: a count that moved between places is a new tooltip.
local k1 = T.HoverText({ total = 3, holders = { { name = "A", bags = 1, ah = 2 } } }, 1000)
local k2 = T.HoverText({ total = 3, holders = { { name = "A", bags = 2, ah = 1 } } }, 1000)
local k4 = T.HoverText({ total = 3, holders = { { name = "A", ah = 2 }, { name = "B", ah = 1 } } }, 1000)
local k5 = T.HoverText({ total = 3, holders = { { name = "A", ah = 1 }, { name = "B", ah = 2 } } }, 1000)
check("  and who has what there", k4 ~= k5)
local k3 = T.HoverText({ total = 3, holders = { { name = "A", bags = 2, ah = 1, ahStamp = 1 } } }, 1000 + 8 * 86400)
check("the hover's key tells the auction house apart", k1 ~= k2)
check("  and its stale note", k2 ~= k3)

local split = AltStable.SplitItemHolders({ { guid = B, name = "Eldwyn Moon", ah = 2 } }, ME, AltStableDB)
eq("the tooltip's groups count it", split.sideTotal, 2)

-- A listing received for a character already held arms the timer too, with
-- nothing else calling it (Codex review of #651).
WoW.timers = {}
T.DeserializePlayer(B, peer("|at=160|a=6:2589,2," .. (NOW + 999) .. "/9:2589,1," .. (WoW.now + 60)))
local armedAt
for _, t in ipairs(WoW.timers) do armedAt = t.delay end
eq("a synced listing arms the timer at its end", armedAt, 61)
T.DeserializePlayer(B, peer("|at=170|a=6:2589,2," .. (NOW + 999)))

-- Professions' reagents: an auctioned item can't be crafted with.
local _, hs = T.CountItem(2589)
eq("the holder's bags and bank stay what they are", (hs[1].bags or 0) + (hs[1].bank or 0), 0)

-- An open view hears when an auction's time is up (Codex review of #651).
local notified = 0
local heldNotify = AltStable.NotifyItemDataChanged
AltStable.NotifyItemDataChanged = function() notified = notified + 1 end
WoW.timers = {}
local bah = AltStableWarbandDB[B].ah
bah[#bah + 1] = { id = 7, item = 1, n = 1, x = NOW + 10, r = NOW }   -- a return: nothing to wait for
A.ArmExpiry()
eq("one timer, at the auction's end", #WoW.timers == 1 and WoW.timers[1].delay, NOW + 999 - WoW.now + 1)
A.ArmExpiry()
eq("  armed again, still one", #WoW.timers, 1)
WoW.now = NOW + 1000
WoW.flushTimers()
eq("  the open views told once it has run out", notified, 1)
eq("  and nothing left to wait for", #WoW.timers, 0)
AltStable.NotifyItemDataChanged = heldNotify

WoW.finish("test_warband_auctions", passed, failed)
