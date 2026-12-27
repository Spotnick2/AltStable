--[[
    Compat.lua — the Retail-API adapter layer.

    WoW: Forever runs Vanilla content on Blizzard's Mainline (Retail) codebase,
    so most bare Classic globals are gone. Rather than rewrite every call site,
    each consuming file takes a file-local alias off this table:

        local GetItemInfo = AltStable.API.GetItemInfo

    Deliberately NOT injected into _G. Defining a real global named GetItemInfo
    would change capability detection for every other addon loaded, make us
    load-order dependent, and put an addon-owned global where Blizzard code can
    reach it. Nothing here is worth that.

    This is an adapter for the contracts this addon actually consumes, not a
    historical-API emulator. Every mapping below is measured against a live
    client — see docs/forever-api-notes.md. Two shapes to keep straight:

      * TUPLE-preserving: C_Item.GetItemInfo and GetItemInfoInstant kept the
        Classic return order, so they alias directly.
      * STRUCT-returning: skills, reputation and containers now return ONE
        table. Their old call sites destructure a tuple, so they must be
        rewritten (issue #4) - aliasing alone is not enough, and a shifted
        tuple yields empty data with no error.
]]

AltStable = AltStable or {}

local API = {}
AltStable.API = API

-- Collected rather than thrown: one loud report beats a stack trace per call,
-- and on this client error delivery stops after 100 errors per session.
local missing = {}

local function need(namespace, nsName, fnName)
    local fn = namespace and namespace[fnName]
    if type(fn) ~= "function" then
        missing[#missing + 1] = nsName .. "." .. fnName
        return nil
    end
    return fn
end

local function needGlobal(fnName)
    local fn = _G[fnName]
    if type(fn) ~= "function" then
        missing[#missing + 1] = fnName
        return nil
    end
    return fn
end

----------------------------------------------------------------------------
-- Items
--
-- GetItemInfo / GetItemInfoInstant keep the Classic tuple order (18 and 7
-- returns respectively), so these are honest aliases.
--
-- Cache misses return NO values at all - not nil. Measured: the identical call
-- returned 18 values on one character and zero on another, because the item
-- cache is per client. Aliasing preserves that; callers must handle it, and a
-- gear scan needs the GET_ITEM_INFO_RECEIVED retry path rather than a nil
-- check (issue #5).
----------------------------------------------------------------------------

API.GetItemInfo        = need(C_Item, "C_Item", "GetItemInfo")
API.GetItemInfoInstant = need(C_Item, "C_Item", "GetItemInfoInstant")
API.GetItemCount       = need(C_Item, "C_Item", "GetItemCount")
API.GetItemStats       = need(C_Item, "C_Item", "GetItemStats")
API.GetItemQualityByID = need(C_Item, "C_Item", "GetItemQualityByID")

-- NOT GetItemIcon. C_Item.GetItemIcon exists but takes an ItemLocation, and
-- every call site here passes an item ID - so a same-name alias compiles, runs,
-- and errors at runtime with "bad argument #1 ... Usage: GetItemIcon(itemLocation)".
-- Confirmed in-game. The name is deliberately not carried over so the trap
-- cannot quietly reappear; tests/test_compat.lua asserts API.GetItemIcon is nil.
API.GetItemIconByID    = need(C_Item, "C_Item", "GetItemIconByID")

----------------------------------------------------------------------------
-- Skills  (STRUCT)
--
-- C_SkillInfo.GetSkillLineInfo(i) returns one table:
--   { name, isHeader, rank, maxRank, skillID, skillLineCategoryID,
--     parentSkillLineID, description, modifier, minLevel, isCollapsed, ... }
--
-- The old Scanner.lua:578 read name/isHeader/rank/max from tuple positions
-- 1/2/4/7. maxRank is also dynamic for weapon and defense skills (5 x level:
-- measured 5 at level 1, 15 at level 3), so read it per line rather than
-- assuming a cap.
----------------------------------------------------------------------------

API.GetNumSkillLines = need(C_SkillInfo, "C_SkillInfo", "GetNumSkillLines")
API.GetSkillLineInfo = need(C_SkillInfo, "C_SkillInfo", "GetSkillLineInfo")

----------------------------------------------------------------------------
-- Reputation  (STRUCT)
--
-- C_Reputation.GetFactionDataByIndex(i) returns one table:
--   { name, factionID, reaction, currentStanding, currentReactionThreshold,
--     nextReactionThreshold, isHeader, isCollapsed, isWatched, atWarWith, ... }
-- Standing is `reaction` (4 = Neutral, 5 = Friendly).
--
-- GetFactionDataByID reaches factions that are NOT in the visible indexed list
-- - measured: GetNumFactions() was 5, yet Argent Dawn, Cenarion Circle and
-- Thorium Brotherhood all returned full data. So prefer a static faction-ID map
-- over walking the UI list: no collapsed-header blind spots, no English-name
-- matching. Returns nil for a faction the character cannot have.
----------------------------------------------------------------------------

API.GetNumFactions         = need(C_Reputation, "C_Reputation", "GetNumFactions")
API.GetFactionDataByIndex  = need(C_Reputation, "C_Reputation", "GetFactionDataByIndex")
API.GetFactionDataByID     = need(C_Reputation, "C_Reputation", "GetFactionDataByID")
----------------------------------------------------------------------------
-- Secret values
--
-- This client carries Retail's "secret values": some APIs hand back a value an
-- addon may pass along but must not inspect. Arithmetic on one THROWS -
-- "attempt to perform arithmetic on a secret number value (execution tainted
-- by 'AltStable')" - which aborted a whole character scan mid-way on a PvP
-- realm, where UnitStat, UnitArmor and UnitAttackPower all returned secrets.
--
-- issecretvalue is the client's own predicate (C_Secrets holds the policy
-- queries; this is the value test). It is present on 1.60.1.69977 and is
-- authoritative when present; the arithmetic probe below is only the fallback
-- for a build without it.
local issecretvalue = _G.issecretvalue

function API.IsSecretValue(v)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        if ok then return secret and true or false end
    end
    -- No predicate: ask the arithmetic that would otherwise throw at the call
    -- site. Strings and booleans are excluded FIRST and never called secret:
    -- "Thrall" + 0 throws, and a fallback that called that secret dropped every
    -- name, class and realm from the sync - guid included, which made the whole
    -- record unparseable at the other end. A silent total no-op.
    --
    -- Numbers are probed rather than trusted, because what type() reports for a
    -- secret number is not measured (the name appears only in the error text).
    -- If it says "number", trusting type() would report the one case this
    -- fallback exists for as safe.
    local t = type(v)
    if t == "string" or t == "boolean" then return false end
    local ok = pcall(function() return v + 0 end)
    return not ok
end

-- A number safe to store, compare and serialize, or nil. nil rather than 0: a
-- secret stat is UNKNOWN, and writing 0 would render as a real "0 Strength" and
-- sync that lie to every other account.
function API.PlainNumber(v)
    if v == nil then return nil end
    if API.IsSecretValue(v) then return nil end
    local ok, n = pcall(tonumber, v)
    if not ok then return nil end
    return n
end

-- Seconds left on a cooldown read as a start on the GetTime() clock and a
-- duration (plain numbers), or 0 when it is not running (#644). GetTime()
-- counts from the computer's start, so one started before it (the Salt Shaker
-- used, then the PC restarted) comes back wrapped around a 32-bit millisecond
-- counter: 2^32 / 1000 s (49d 17h) in the future. A running one is at most its
-- duration old, so a start that far ahead is the wrap, taken off here; a start
-- only a little ahead is timing, and the cap below holds it to the duration.
local TIME_WRAP = 2 ^ 32 / 1000

function API.CooldownLeft(start, duration)
    if not start or not duration or start <= 0 or duration <= 0 then return 0 end
    local now = GetTime() or 0
    if start - now > TIME_WRAP / 2 then start = start - TIME_WRAP end
    local left = start + duration - now
    if left <= 0 then return 0 end
    return math.min(left, duration)
end

-- The rested bonus (#425). Measured: GetXPExhaustion is a number while rested
-- and a plain nil when not (docs/forever-api-notes.md), so a plain nil is 0,
-- "not rested", and only a secret is unknown - unlike PlainNumber, whose nil
-- is always unknown. Returns the amount (nil when unknown), and true when it
-- was the client's "not rested".
function API.RestedXP()
    local read = rawget(_G, "GetXPExhaustion")
    if type(read) ~= "function" then return nil end
    local v = read()
    if v == nil then return 0, true end
    return API.PlainNumber(v), false
end

-- Sum of values that may be secret: nil if any part is, since a partial sum is
-- not a smaller number, it is a wrong one. No values at all is also nil, not 0:
-- some APIs here return NOTHING on a miss (see the cache-miss note above), and
-- "the client told us nothing" is as unknown as "we may not look".
function API.PlainSum(...)
    if select("#", ...) == 0 then return nil end
    local total = 0
    for i = 1, select("#", ...) do
        local n = API.PlainNumber((select(i, ...)))
        if n == nil then return nil end
        total = total + n
    end
    return total
end

----------------------------------------------------------------------------
-- Textures
----------------------------------------------------------------------------

-- Whether a texture file exists on this client. GetFileIDFromPath returns nil
-- for a path that doesn't resolve. nil (unknown) if the function is missing or
-- errors, so callers can decide how to fail.
function API.TextureExists(path)
    if type(GetFileIDFromPath) ~= "function" then return nil end
    local ok, id = pcall(GetFileIDFromPath, path)
    if not ok then return nil end
    return id ~= nil and id ~= 0
end

-- The scan expands collapsed headers to see every faction, then restores them.
API.ExpandAllFactionHeaders = need(C_Reputation, "C_Reputation", "ExpandAllFactionHeaders")
API.CollapseFactionHeader   = need(C_Reputation, "C_Reputation", "CollapseFactionHeader")

----------------------------------------------------------------------------
-- Containers  (STRUCT)
--
-- GetContainerItemInfo returns one table:
--   { itemID, itemName, hyperlink, stackCount, quality, iconFileID,
--     isBound, isLocked, isFiltered, isReadable, hasLoot, hasNoValue }
----------------------------------------------------------------------------

API.GetContainerNumSlots  = need(C_Container, "C_Container", "GetContainerNumSlots")
API.GetContainerItemInfo  = need(C_Container, "C_Container", "GetContainerItemInfo")
API.GetContainerItemLink  = need(C_Container, "C_Container", "GetContainerItemLink")
API.GetContainerItemID    = need(C_Container, "C_Container", "GetContainerItemID")
API.GetBagName            = need(C_Container, "C_Container", "GetBagName")
-- Bag space (#346). Both in the 70938 dump: GetContainerNumFreeSlots returns
-- the free slots and the bag's family (0 for a bag that takes anything);
-- ContainerIDToInventoryID the inventory slot a bag sits in, for its item.
API.GetContainerNumFreeSlots = need(C_Container, "C_Container", "GetContainerNumFreeSlots")
API.ContainerIDToInventoryID = need(C_Container, "C_Container", "ContainerIDToInventoryID")

----------------------------------------------------------------------------
-- Container identity
--
-- Every Classic bank constant is wrong here. Measured Enum.BagIndex:
--
--   Keyring          = -1     <- was -2 on Classic
--   Characterbanktab = -2     <- bank-TYPE pseudo-ids, not readable containers
--   Accountbanktab   = -3
--   Backpack         =  0
--   Bag_1 .. Bag_4   =  1 .. 4
--   ReagentBag       =  5
--   CharacterBankTab_1 .. _9 =  6 .. 14
--   AccountBankTab_1   .. _9 = 15 .. 23
--
-- These derive the ids from the enum rather than hardcoding them, so a client
-- update that renumbers containers is picked up rather than silently scanning
-- the wrong bags. What a given plugin chooses to scan stays that plugin's
-- decision (issue #9); this only answers "which id is what".
----------------------------------------------------------------------------

-- Bags the character carries: backpack, the four bag slots, and the reagent
-- bag. The keyring is excluded deliberately - it is a separate concern and
-- callers that want keys should ask for it by name.
--
-- Returns `ids` on success, or `nil, reason` if the enum is unusable. No
-- permissive fallback on purpose: a hardcoded {0,1,2,3,4,5} would be right for
-- today's client but would silently reassert Classic numbering exactly when
-- the enum tells us it changed, and an incomplete list reads to a caller as a
-- successful scan of a smaller inventory. Refusing is recoverable; quietly
-- scanning the wrong bags is not.
function API.GetCarriedBagIDs()
    local E = Enum and Enum.BagIndex
    if type(E) ~= "table" then return nil, "Enum.BagIndex unavailable" end
    local ids = {}
    for _, key in ipairs({ "Backpack", "Bag_1", "Bag_2", "Bag_3", "Bag_4", "ReagentBag" }) do
        local id = E[key]
        if type(id) ~= "number" then return nil, "Enum.BagIndex." .. key .. " missing" end
        ids[#ids + 1] = id
    end
    return ids
end

function API.GetKeyringBagID()
    return Enum and Enum.BagIndex and Enum.BagIndex.Keyring or nil
end

-- Bank tabs are ordinary containers (GetContainerNumSlots(6) -> 48), but they
-- are PURCHASED INDIVIDUALLY, so the set is dynamic and must be queried - a
-- hardcoded range reports phantom empty tabs.
--
-- Filtered to the Character bank on purpose. An account bank exists in the API
-- but is not viewable yet, with capacity already defined at 9 tabs (ids 15-23)
-- and a prompt describing storage "shared with all members in your Account".
-- If those are ever enabled and folded into each character's bank map, shared
-- items get counted once per alt and every cross-alt total inflates.
--
-- Returns `ids` on success — `{}` genuinely meaning "no tabs purchased" — or
-- `nil, reason` on failure. Keeping those distinct matters downstream: Warband
-- must tell "enumeration failed, keep the last good snapshot" apart from
-- "enumeration succeeded, the bank is empty". Collapsing both to `{}` would
-- let a transient failure quietly wipe a character's stored bank contents.
function API.GetCharacterBankTabIDs()
    if not (Enum and Enum.BankType and type(Enum.BankType.Character) == "number") then
        return nil, "Enum.BankType.Character unavailable"
    end
    if type(C_Bank) ~= "table" then return nil, "C_Bank unavailable" end
    local fetch = C_Bank.FetchPurchasedBankTabIDs
    if type(fetch) ~= "function" then return nil, "C_Bank.FetchPurchasedBankTabIDs unavailable" end

    local ok, ids = pcall(fetch, Enum.BankType.Character)
    if not ok then return nil, "FetchPurchasedBankTabIDs errored: " .. tostring(ids) end
    if type(ids) ~= "table" then return nil, "expected a table, got " .. type(ids) end

    local out = {}
    for i, id in ipairs(ids) do
        -- Reject a malformed response whole rather than filtering it into a
        -- plausible-looking partial inventory.
        if type(id) ~= "number" then
            return nil, "malformed tab id at index " .. i .. " (" .. type(id) .. ")"
        end
        out[#out + 1] = id
    end
    return out
end

-- How many slots a purchased bank container has, for a reader that must tell
-- "nothing there" from "not loaded yet" (#439). Returns the count; 0 for a
-- purchased bag slot with no bag in it (legitimately nothing); nil when the
-- read can't be trusted yet, so the caller aborts and keeps what it has.
--
-- Forever's bank is the Camelot frame (wow-ui-source
-- Blizzard_UIPanels_Game/Camelot/BankFrame.lua:150-190, build 71037): the main
-- bank is CharacterBankTab_1 (container 6), and each purchased bag slot n
-- (from 2) is container CharacterBankTab_1 + n - 1, whose bag sits at
-- ItemLocation(Characterbanktab, n). An empty purchased slot reports 0 slots
-- (measured, #439); the main bank never legitimately does.
function API.BankContainerSlots(id)
    local okN, n = pcall(API.GetContainerNumSlots, id)
    n = okN and tonumber(n) or nil
    if n and n > 0 then return n end
    local B = Enum and Enum.BagIndex
    local first, holder = B and B.CharacterBankTab_1, B and B.Characterbanktab
    if type(first) ~= "number" or type(holder) ~= "number" or type(id) ~= "number" then return nil end
    if id == first or n == nil then return nil end           -- the main bank, or no count at all
    local exists = C_Item and C_Item.DoesItemExist
    local make = ItemLocation and ItemLocation.CreateFromBagAndSlot
    if type(exists) ~= "function" or type(make) ~= "function" then return nil end
    local ok, has = pcall(function() return exists(make(ItemLocation, holder, id - first + 1)) end)
    if not ok or type(has) ~= "boolean" then return nil end
    if has then return nil end                                -- a bag whose slots haven't loaded
    return 0
end

-- The item ID of the bag in a purchased bank container, 0 when the client
-- doesn't say. The main bank has none.
function API.BankBagItem(id)
    local B = Enum and Enum.BagIndex
    local first, holder = B and B.CharacterBankTab_1, B and B.Characterbanktab
    if type(first) ~= "number" or type(holder) ~= "number" or type(id) ~= "number" or id <= first then return 0 end
    local ok, item = pcall(function()
        return C_Item.GetItemID(ItemLocation:CreateFromBagAndSlot(holder, id - first + 1))
    end)
    return ok and API.PlainNumber(item) or 0
end

-- The same question for a carried bag (backpack, the four bag slots, the
-- reagent bag; not the keyring, which has no bag slot), by Core's bag-space
-- rule (Scanner.lua BagRead): the backpack at 0 is not loaded yet; a bag slot
-- at 0 holding a bag is not loaded yet; an empty bag slot at 0 is nothing.
function API.CarriedContainerSlots(bag)
    local okN, n = pcall(API.GetContainerNumSlots, bag)
    n = okN and tonumber(n) or nil
    if n and n > 0 then return n end
    if n == nil then return nil end
    local B = Enum and Enum.BagIndex
    if not B or bag == B.Backpack then return nil end
    if type(API.ContainerIDToInventoryID) ~= "function" then return nil end
    local ok, inv = pcall(API.ContainerIDToInventoryID, bag)
    if not ok or not inv then return nil end
    local okItem, item = pcall(GetInventoryItemID, "player", inv)
    if not okItem then return nil end
    if item and item ~= 0 then return nil end                 -- a bag whose slots haven't loaded
    return 0
end

----------------------------------------------------------------------------
-- Currencies
----------------------------------------------------------------------------

-- A STRUCT, not a tuple: C_CurrencyInfo.GetCurrencyInfo(id) returns one table,
-- the amount in `quantity`. Measured on 1.60.1.70938 for Merchant's Favor
-- (3402, #270): { quantity = 0, isAccountWide = false, discovered = false, ... }
-- on a character holding none. nil when the call, the struct or a plain amount
-- is missing - unknown, never 0.
API.GetCurrencyInfo = need(C_CurrencyInfo, "C_CurrencyInfo", "GetCurrencyInfo")

-- Merchant's Favor, spent at the profession quartermasters on Forever-only
-- recipes (#270). Wowhead's currency 3402; the client names it the same. Here,
-- not in Scanner: Core's event handler and the column read it too.
AltStable.FAVOR_CURRENCY = 3402

function API.CurrencyQuantity(id)
    local get = API.GetCurrencyInfo
    if not get then return nil end
    local ok, info = pcall(get, id)
    if not ok or type(info) ~= "table" then return nil end
    return API.PlainNumber(info.quantity)
end

----------------------------------------------------------------------------
-- Hearthstone (#371)
----------------------------------------------------------------------------

-- GetBindLocation() (global, in the 70959 dump) names the inn's subzone in the
-- client's language ("Thunderbrew Distillery"). nil when the client has no
-- answer (empty, secret, or the call failed), so the caller keeps the last one.
function API.BindLocation()
    local ok, v = pcall(GetBindLocation)
    if not ok or type(v) ~= "string" or API.IsSecretValue(v) then return nil end
    v = v:gsub("[\r\n]", " ")   -- one line on the wire
    if v == "" then return nil end
    return v
end

-- The flight master's map (#601): GetAllTaxiNodes for the taxi map open now,
-- or nil (no flight master's map open, or the call failed).
function API.TaxiMapNodes()
    if not (C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and GetTaxiMapID) then return nil end
    local okMap, mapID = pcall(GetTaxiMapID)
    if not okMap or type(mapID) ~= "number" or API.IsSecretValue(mapID) then return nil end
    local ok, nodes = pcall(C_TaxiMap.GetAllTaxiNodes, mapID)
    if not ok or type(nodes) ~= "table" then return nil end
    return nodes
end

----------------------------------------------------------------------------
-- Addon loading
----------------------------------------------------------------------------

API.IsAddOnLoaded    = need(C_AddOns, "C_AddOns", "IsAddOnLoaded")
API.LoadAddOn        = need(C_AddOns, "C_AddOns", "LoadAddOn")
API.GetAddOnMetadata = need(C_AddOns, "C_AddOns", "GetAddOnMetadata")

----------------------------------------------------------------------------
-- Units and world
----------------------------------------------------------------------------

-- UnitDefense is gone; UnitDefenseSkill keeps the same (base, modifier) pair.
-- Vanilla defense skill genuinely exists on this client.
API.UnitDefenseSkill = needGlobal("UnitDefenseSkill")

-- Whether the character has a spell, talents and passives included: the Well
-- Rested Legacy talent (#352). In the dump's _G walk, undocumented.
API.IsPlayerSpell = needGlobal("IsPlayerSpell")

-- MAX_PLAYER_LEVEL is nil here; GetMaxPlayerLevel() returns 60. Reading it
-- rather than hardcoding means the level cap follows the client through
-- content patches instead of needing a code change.
--
-- No MAX_PLAYER_LEVEL fallback: it is measured nil on this client, and a
-- truthy-test on it would happily accept a string or 0 from some future build.
-- Missing is reported through the capability check like any other required API.
local getMaxPlayerLevel = needGlobal("GetMaxPlayerLevel")

function API.GetMaxPlayerLevel()
    if not getMaxPlayerLevel then return nil, "GetMaxPlayerLevel unavailable" end
    local ok, v = pcall(getMaxPlayerLevel)
    if ok and type(v) == "number" and v > 0 then return v end
    return nil, "GetMaxPlayerLevel returned " .. tostring(v)
end

-- Forever surnames, and where the client keeps them.
--
-- Through 1.60.1.69977 UnitName("player") returned "First Surname" as ONE
-- string. On 1.60.1.70009 the surname moved into the SECOND return - the slot
-- documented as unitServer - so code reading only the first return silently
-- started storing half the name. Measured in game on both builds; 70009 also
-- added C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator, which is the same
-- change seen from the client's side.
--
-- "player" only, deliberately. For any other unit that second return really can
-- be a realm, and gluing a realm on with a space would invent a name.
function API.PlayerFullName()
    local name, second = UnitName("player")
    if type(name) ~= "string" or name == "" then return nil end
    -- A first return that already contains a space is a WHOLE name (the 69977
    -- shape), so whatever is in the second slot is not the missing half of it -
    -- on any other unit that slot is a realm, and gluing a realm on with a
    -- space would invent a character who does not exist.
    if name:find(" ") then return name end
    if type(second) == "string" and second ~= "" then
        return name .. " " .. second
    end
    return name
end

-- The level cap every display and rested-XP rule compares against. 60 is the
-- value measured on 1.60.1.69913, used only when the client can't be read -
-- the capability check reports that case separately.
function API.LevelCap()
    return API.GetMaxPlayerLevel() or 60
end

----------------------------------------------------------------------------
-- Frames registered for an event
--
-- GetFramesRegisteredForEvent returns VARARGS - frame1, frame2, ... - not a
-- table. The tempting `local ok, frames = pcall(GetFramesRegisteredForEvent,
-- ev)` binds `frames` to the FIRST frame; a frame is a Lua table, so a
-- type() check passes, but it has no array part, so #frames is 0 and the
-- caller reads "nobody is registered" and silently does nothing. That is a
-- return-shape question, so it belongs here with the other ones - and with a
-- test behind it.
--
-- Read out of _G at call time rather than captured at load: callers degrade
-- when it is absent, so it is not a required contract and has no business in
-- `missing`.
----------------------------------------------------------------------------

function API.FramesRegisteredForEvent(event)
    local fn = _G and _G.GetFramesRegisteredForEvent
    if type(fn) ~= "function" then return {} end
    local function collect(ok, ...)
        if not ok then return {} end
        local frames = {}
        for i = 1, select("#", ...) do
            local f = select(i, ...)
            if f ~= nil then frames[#frames + 1] = f end
        end
        return frames
    end
    return collect(pcall(fn, event))
end

----------------------------------------------------------------------------
-- Capability report
--
-- Fail visibly during development rather than degrading into fabricated
-- zeroes. Absent optional features should read as unavailable; absent REQUIRED
-- ones should be impossible to miss.
----------------------------------------------------------------------------

API.missing = missing

function API.AssertCapabilities()
    if #missing == 0 then return true end
    local msg = "|cffff5555AltStable: " .. #missing
        .. " required API(s) missing on this client:|r " .. table.concat(missing, ", ")
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage(msg) end
    return false, missing
end

return API
