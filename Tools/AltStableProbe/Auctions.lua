----------------------------------------------------------------------------
-- /fp steps as ah - a character's own auctions (#505)
--
-- What the Warband plugin would read is unmeasured on Forever. This records,
-- PASSIVELY (no request of our own: Blizzard's window sends them all), from
-- the moment the probe loads until it is removed:
--   * the window: AUCTION_HOUSE_SHOW / _CLOSED and the interaction manager's
--     Auctioneer SHOW / HIDE, in order;
--   * the owned list at every OWNED_AUCTIONS_UPDATED (Blizzard's Auctions tab
--     sends QueryOwnedAuctions): GetOwnedAuctions() against
--     GetNumOwnedAuctions() / GetOwnedAuctionInfo(i), HasFullOwnedAuctionResults(),
--     and each auction's fields (status, quantity, item, link or none, time
--     left, bid and buyout; the bidder's name is never kept, only whether
--     there is one), every value checked for secrets;
--   * post-hooks on C_AuctionHouse.PostItem / PostCommodity / ConfirmPost* /
--     CancelAuction (their arguments: the item, duration, quantity, prices,
--     the auction ID), and the events that follow: AUCTION_HOUSE_AUCTION_CREATED,
--     AUCTION_CANCELED, AUCTION_HOUSE_AUCTIONS_EXPIRED, _POST_WARNING, _POST_ERROR,
--     AUCTION_MULTISELL_*;
--   * sold and expired auctions wherever they happen:
--     AUCTION_HOUSE_SHOW_NOTIFICATION, _SHOW_FORMATTED_NOTIFICATION, and the
--     system chat lines that match an ERR_AUCTION_* string (other system
--     lines are not kept).
-- Results: the log, and AltStableProbeDB.ah = { events = last 300, lists =
-- last 20 owned-list reads }. `/fp as ah` prints a summary.
----------------------------------------------------------------------------

local _, NS = ...
local Probe = NS.Probe

local function G(name) return rawget(_G, name) end
local Show, Secret = ForeverProbe.Show, ForeverProbe.IsSecret

local KEEP_EVENTS, KEEP_LISTS = 300, 20
local seq = 0

local function DB()
    if type(AltStableProbeDB) ~= "table" then return nil end
    local ah = AltStableProbeDB.ah
    if type(ah) ~= "table" then ah = {}; AltStableProbeDB.ah = ah end
    ah.events = ah.events or {}
    ah.lists = ah.lists or {}
    return ah
end

local function Push(list, entry, keep)
    list[#list + 1] = entry
    while #list > keep do table.remove(list, 1) end
end

local function Now()
    local t = G("GetTime")
    return t and t() or 0
end

-- One recorded event: { n = seq, t = GetTime, at = time(), name, detail }.
local function Record(name, detail)
    seq = seq + 1
    local e = { n = seq, t = Now(), at = time(), name = name, detail = detail }
    local db = DB()
    if db then Push(db.events, e, KEEP_EVENTS) end
    Probe:Say(("[ah] #%d %s %s"):format(seq, name, detail or ""))
    return e
end

local function AH() return G("C_AuctionHouse") end

-- An item location as text: its item ID and link's presence, never throwing.
local function ItemText(loc)
    local ok, s = pcall(function()
        local item = G("C_Item")
        if not (item and loc) then return "no item" end
        if not item.DoesItemExist(loc) then return "item gone" end
        local id = item.GetItemID(loc)
        local link = item.GetItemLink(loc)
        return ("item %s link=%s"):format(Show(id), link and (Secret(link) and "<secret>" or "yes") or "no")
    end)
    return ok and s or ("item error " .. tostring(s))
end

-- One OwnedAuctionInfo as text. The bidder: only whether there is one.
local function InfoText(info)
    if type(info) ~= "table" then return Show(info) end
    local key = info.itemKey
    local parts = {
        "id=" .. Show(info.auctionID),
        "status=" .. Show(info.status),
        "qty=" .. Show(info.quantity),
        "item=" .. (type(key) == "table" and Show(key.itemID) or Show(key)),
        "pet=" .. (type(key) == "table" and Show(key.battlePetSpeciesID) or "?"),
        "link=" .. (info.itemLink == nil and "nil" or (Secret(info.itemLink) and "<secret>" or "yes")),
        "secs=" .. Show(info.timeLeftSeconds),
        "band=" .. Show(info.timeLeft),
        "bid=" .. Show(info.bidAmount),
        "buyout=" .. Show(info.buyoutAmount),
        "bidder=" .. (info.bidder == nil and "none" or "yes"),
    }
    return table.concat(parts, " ")
end

-- The owned list both ways, and whether the client says it's complete.
local function ReadOwned(why)
    local api = AH()
    local r = { why = why, at = time(), t = Now() }
    local ok, err = pcall(function()
        if not api then error("no C_AuctionHouse", 0) end
        local list = api.GetOwnedAuctions()
        r.tableCount = type(list) == "table" and #list or Show(list)
        r.num = Show(api.GetNumOwnedAuctions())
        r.full = Show(api.HasFullOwnedAuctionResults())
        r.types = Show(api.GetNumOwnedAuctionTypes and api.GetNumOwnedAuctionTypes())
        r.rows = {}
        if type(list) == "table" then
            for i = 1, math.min(#list, 50) do r.rows[#r.rows + 1] = "T " .. InfoText(list[i]) end
        end
        local n = api.GetNumOwnedAuctions()
        if type(n) == "number" and not Secret(n) then
            for i = 1, math.min(n, 50) do r.rows[#r.rows + 1] = "I " .. InfoText(api.GetOwnedAuctionInfo(i)) end
        end
    end)
    if not ok then r.err = tostring(err) end
    local db = DB()
    if db then Push(db.lists, r, KEEP_LISTS) end
    Probe:Say(("[ah] owned list (%s): table=%s num=%s full=%s types=%s%s"):format(why, tostring(r.tableCount),
        tostring(r.num), tostring(r.full), tostring(r.types), r.err and (" ERROR " .. r.err) or ""))
    for _, row in ipairs(r.rows or {}) do Probe:Say("[ah]   " .. row) end
    return r
end

------------------------------------------------------------
-- Events, from load
------------------------------------------------------------

local AUCTIONEER
do
    local enum = G("Enum")
    AUCTIONEER = enum and enum.PlayerInteractionType and enum.PlayerInteractionType.Auctioneer
end

-- ERR_AUCTION_* strings as patterns, for the system chat lines worth keeping.
local chatPatterns
local function ChatPatterns()
    if chatPatterns then return chatPatterns end
    chatPatterns = {}
    for _, name in ipairs({ "ERR_AUCTION_SOLD_S", "ERR_AUCTION_EXPIRED_S", "ERR_AUCTION_REMOVED_S",
                            "ERR_AUCTION_STARTED", "ERR_AUCTION_REMOVED", "ERR_AUCTION_OUTBID_S",
                            "ERR_AUCTION_WON_S" }) do
        local s = G(name)
        if type(s) == "string" then
            local pat = "^" .. s:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", ".+"):gsub("%%d", "%%d+") .. "$"
            chatPatterns[#chatPatterns + 1] = { name = name, pat = pat }
        end
    end
    return chatPatterns
end

local lastList   -- the newest owned-list read, for the steps
local lastCancel, lastCreated, lastCanceledEvent   -- what the steps wait on, by sequence number

local f = CreateFrame("Frame")
Probe:RegisterEvents(f, {
    "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
    "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_AUCTION_CREATED",
    "AUCTION_CANCELED", "AUCTION_HOUSE_AUCTIONS_EXPIRED", "AUCTION_HOUSE_POST_WARNING",
    "AUCTION_HOUSE_POST_ERROR", "AUCTION_MULTISELL_START", "AUCTION_MULTISELL_UPDATE",
    "AUCTION_MULTISELL_FAILURE", "AUCTION_HOUSE_SHOW_NOTIFICATION",
    "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", "CHAT_MSG_SYSTEM",
})
f:SetScript("OnEvent", function(_, event, a1, a2, a3)
    if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        if a1 ~= AUCTIONEER then return end
        Record(event, "Auctioneer")
    elseif event == "CHAT_MSG_SYSTEM" then
        if type(a1) ~= "string" or Secret(a1) then return end
        for _, p in ipairs(ChatPatterns()) do
            if a1:match(p.pat) then Record(event, p.name .. " " .. Show(a1)); return end
        end
    elseif event == "OWNED_AUCTIONS_UPDATED" then
        Record(event, "")
        lastList = ReadOwned("OWNED_AUCTIONS_UPDATED")
    elseif event == "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION" then
        Record(event, ("notification=%s text=%s auctionID=%s"):format(Show(a1), Show(a2), Show(a3)))
    else
        Record(event, ("args %s %s %s"):format(Show(a1), Show(a2), Show(a3)))
        if event == "AUCTION_HOUSE_SHOW" then lastList = ReadOwned("at the open") end
        if event == "AUCTION_HOUSE_CLOSED" then lastList = ReadOwned("at the close") end
        if event == "AUCTION_HOUSE_AUCTION_CREATED" then lastCreated = { id = a1, n = seq } end
        if event == "AUCTION_CANCELED" then lastCanceledEvent = { arg = a1, n = seq } end
    end
end)

------------------------------------------------------------
-- Post-hooks (they run after Blizzard's call, never instead of it)
------------------------------------------------------------

local hooked = {}
local function Hook(name, fmt)
    local api = AH()
    if hooked[name] or not (api and type(api[name]) == "function") then return end
    hooked[name] = true
    hooksecurefunc(api, name, function(...)
        local ok, text = pcall(fmt, ...)
        local e = Record("hook " .. name, ok and text or ("format error " .. tostring(text)))
        if name == "CancelAuction" then lastCancel = { id = (...), e = e } end
    end)
end
local function PriceArgs(loc, duration, quantity, a, b)
    return ("%s duration=%s qty=%s %s %s"):format(ItemText(loc), Show(duration), Show(quantity), Show(a), Show(b))
end
Hook("PostItem", PriceArgs)
Hook("PostCommodity", PriceArgs)
Hook("ConfirmPostItem", PriceArgs)
Hook("ConfirmPostCommodity", PriceArgs)
Hook("CancelAuction", function(id) return "auctionID=" .. Show(id) end)

------------------------------------------------------------
-- The command and the procedure
------------------------------------------------------------

local function Summary()
    local db = DB()
    if not db then return "no saved table" end
    local counts = {}
    for _, e in ipairs(db.events) do counts[e.name] = (counts[e.name] or 0) + 1 end
    local names = {}
    for k, v in pairs(counts) do names[#names + 1] = k .. "=" .. v end
    table.sort(names)
    return ("%d events kept, %d owned-list reads: %s"):format(#db.events, #db.lists, table.concat(names, ", "))
end

Probe:Command("ah", function(arg)
    if arg == "read" then ReadOwned("by hand") else Probe:Say("[ah] " .. Summary()) end
end, "own auctions (#505): what was recorded; 'ah read' reads the owned list now (no request)")

-- Each wait step compares against a mark set as the step before it is left,
-- so Back + Done can't pass on an older observation (PROBES.md pitfalls).
local mark = {}
local function Mark(key) return function() mark[key] = seq; mark[key .. "T"] = Now() end end

local function WaitCreated(key)
    return function()
        if lastCreated and lastCreated.n > (mark[key] or math.huge) then
            return true, "auctionID " .. Show(lastCreated.id)
        end
        return false, "no new auction yet"
    end
end

local function WaitCanceled(key)
    return function()
        if lastCanceledEvent and lastCanceledEvent.n > (mark[key] or math.huge) then
            return true, ("AUCTION_CANCELED arg %s; CancelAuction was called with %s"):format(
                Show(lastCanceledEvent.arg), Show(lastCancel and lastCancel.id))
        end
        return false, "not cancelled yet"
    end
end

local function OwnedNow()
    local api = AH()
    if not api then return "no C_AuctionHouse" end
    return ("num=%s full=%s"):format(Show(api.GetNumOwnedAuctions()), Show(api.HasFullOwnedAuctionResults()))
end

Probe:Steps("ah", {
    title = "Own auctions (#505)",
    rev = 2,
    { text = "Stand next to an auctioneer, but don't open the Auction House yet.\n"
          .. "In your bags you need two cheap items: one STACKABLE (cloth, herbs) and one NOT "
          .. "stackable (a grey or green piece of gear). Both are posted, then cancelled: only the "
          .. "deposits are lost.\nPress Next." },
    { text = "Open the Auction House. Don't click any tab.", event = "AUCTION_HOUSE_SHOW",
      leave = Mark("open") },
    { text = "Don't click anything for 5 seconds: does the owned list arrive by itself?",
      wait = function()
          if Now() - (mark.openT or 0) < 5 then return false, "waiting 5 s" end
          return true, ("owned-list events since the open: %s; %s"):format(
              tostring(lastList and lastList.why == "OWNED_AUCTIONS_UPDATED" and lastList.t >= (mark.openT or 0)),
              OwnedNow())
      end, timeout = 30 },
    -- Each action step watches from the moment it is entered (its mark is set
    -- as the step before it is left) and moves on by itself when the event
    -- comes: the owner acts, never presses Next first.
    { text = "Click the Auctions tab (your own auctions).", event = "OWNED_AUCTIONS_UPDATED",
      screenshot = "Auctions tab", leave = Mark("post1") },
    { text = "Sell the STACKABLE item: put it in the sell frame, any price, the shortest duration, "
          .. "and click Post (confirm if a warning asks). The panel moves on by itself once the "
          .. "auction is created.",
      wait = WaitCreated("post1"), timeout = 300, leave = Mark("post2") },
    { text = "Now sell the NOT stackable item the same way. The panel moves on by itself.",
      wait = WaitCreated("post2"), timeout = 300 },
    { text = "Click the Auctions tab again so the list refreshes.", event = "OWNED_AUCTIONS_UPDATED",
      screenshot = "Auctions tab after posting", leave = Mark("cancel1") },
    { text = "Cancel the STACKABLE auction: select it in the Auctions tab, click Cancel Auction "
          .. "and confirm. The panel moves on by itself.",
      wait = WaitCanceled("cancel1"), timeout = 300, leave = Mark("cancel2") },
    { text = "Cancel the NOT stackable auction the same way. The panel moves on by itself.",
      wait = WaitCanceled("cancel2"), timeout = 300 },
    { text = "Close the Auction House.", event = "AUCTION_HOUSE_CLOSED" },
    { text = "Reading the owned list with the window closed (no request is sent).", auto = true,
      run = function() local r = ReadOwned("after the close"); return true, r.num, r.full, r.tableCount end },
    { text = "Done. The probe keeps listening for sold and expired auctions until it's removed, "
          .. "so leave it in for a day or two if you have real auctions up.\n/reload so the results "
          .. "are saved.", reload = true },
})
