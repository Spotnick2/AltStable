------------------------------------------------------------
-- AltStableWarband — consolidated cross-alt bag + bank + mail inventory (P3, #312).
--
-- A single "Warband bank"-style grid of every item across all tracked
-- characters (bags + bank), each unique item shown once as a stack with its
-- total count, grouped by item type, with a search that dims non-matches in
-- place and a per-item tooltip listing which alt holds how many.
--
-- We capture + sync our OWN data (not another addon's SavedVariables) so the
-- other account's characters merge in over AltStable's transport.
--
-- Persistence (plugin-owned; kept out of the core AltStableDB record):
--   AltStableWarbandDB[guid] = {
--       bags = { [itemID] = count },   -- summed across the carried bags + keyring
--       bank = { [itemID] = count },   -- summed across the purchased bank tabs
--       mail = { [itemID] = count },   -- the inbox at the last mailbox visit (#312)
--       mailMore,                      -- mails the game held back (50 shown at a time)
--       outbox = { { to = guid, at = time, items = { [itemID] = count } } },
--                                      -- mail sent/returned to our own characters
--       ah = { { id, item, n, x, r } },  -- its auctions at the last visit (#505)
--       bagsStamp, bankStamp, mailStamp, outboxStamp, ahStamp,  -- when each section last changed
--       stamp = max of those           -- drives the delta watermark
--   }
-- bags and bank are SEPARATE maps: bags refresh live on BAG_UPDATE, but the
-- bank is only readable while its frame is open, so a bag rescan must never
-- clobber the (intentionally stale) bank snapshot.
--
-- What a received blob may and may not do (docs/AUDIT.md):
--   * an older stamp is refused; an equal one applies only when the maps differ;
--   * a bank the owner has never read (kt=0) leaves a held snapshot alone;
--   * the blob is judged by these stamps alone (independentStamp), not by the
--     record carrying it: a newer bank inside an older record still lands;
--   * the bank has its own stamp (kt=): an older bank, or one with no kt=
--     (unknown age, stored as 0), never replaces a dated one, whatever the
--     overall stamp says (#420). Mixed versions: an older client still
--     replaces it, so two clients can hold different banks until the owner
--     publishes a newer kt= that both accept (a bank change, or a visit once
--     visits restamp, #432) - each swap needs more sync traffic, nothing loops;
--   * two moves in one second relayed out of order keep the later-arriving
--     map until the next change: one-second stamps carry no order (declared);
--   * inventory whose character record is gone is kept, invisible, until that
--     character is forgotten or the database cleaned up: the login never
--     deletes it, so a loss of AltStable.lua does not take this file with it.
--     The other plugins follow the same rule (#418, Core.lua "Plugin records
--     whose character the core has no record of").
------------------------------------------------------------

AltStableWarbandDB = AltStableWarbandDB or {}

local ADDON_ID     = "warband"
local BLOB_VERSION = "v1"

local BANK_STALE = 7 * 86400   -- flag a bank snapshot as "may be out of date" past this

------------------------------------------------------------
-- Which containers to read
--
-- Every Classic constant this plugin used is wrong on Forever: -1 is the
-- KEYRING (not the main bank), -2 and -3 are bank-TYPE pseudo-ids that hold
-- nothing, and 5 is the carried reagent bag. Measured ids live in Enum.BagIndex
-- and are read through the adapter (see "Container identity" in Compat.lua).
--
-- The bank is not a fixed range either: tabs are bought one at a time, so the
-- set is whatever C_Bank reports as purchased - Character tabs only. An account
-- bank exists in the API but is not viewable on this build; folding its tabs
-- into each character's map would count the same shared items once per alt.
------------------------------------------------------------

local function CarriedBagIDs()
    local ids = AltStable.API.GetCarriedBagIDs()
    if not ids then return nil end
    -- The keyring rides along with the bags so keys are findable too.
    local keyring = AltStable.API.GetKeyringBagID()
    if keyring then
        local out = { keyring }
        for _, id in ipairs(ids) do out[#out + 1] = id end
        return out
    end
    return ids
end

-- nil (not {}) when the bank tabs can't be enumerated, so a failed read aborts
-- the scan instead of recording an empty bank over a good snapshot.
--
-- Cached: BAG_UPDATE fires several times a second while questing and each one
-- asks whether the bag is a bank tab. The set only changes when a tab is
-- bought, which happens at the bank - so every bank session re-reads it. Only
-- a success is cached ({} included): a failed enumeration is asked again, so
-- the next read in the same visit can recover (#419).
local tabCache
local function BankTabIDs()
    if tabCache == nil then tabCache = AltStable.API.GetCharacterBankTabIDs() end
    return tabCache
end

local function InvalidateTabCache()
    tabCache = nil
end

local function IsBankContainer(bag)
    local tabs = BankTabIDs()
    if not tabs then return false end
    for _, id in ipairs(tabs) do if id == bag then return true end end
    return false
end

local AT_WB = { cells = {}, isActive = false, search = "" }

-- Bank-session state for the transactional bank scan.
local isBankOpen  = false
local bankDirty   = false   -- a bank change (or the open) not yet read (#419)
local bankGen     = 0
local bagsPending = false
local bankPending = false

-- Async item metadata we've asked the client to load (re-render on arrival).
local requestedIDs = {}

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable Warband]|r " .. msg)
end

------------------------------------------------------------
-- Retail-API adapters; see Compat.lua. GetContainerItemInfo returns a STRUCT
-- here, not the old positional tuple - reading `stackCount` off return 2 would
-- store nil counts for every slot.
------------------------------------------------------------

local CGetNumSlots = AltStable.API.GetContainerNumSlots
local CGetItemID   = AltStable.API.GetContainerItemID
local CGetItemLink = AltStable.API.GetContainerItemLink
local CGetItemInfo = AltStable.API.GetContainerItemInfo

local function ItemIDFromLink(link)
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%d+)"))
end

local function mapsEqual(a, b)
    if a == b then return true end
    if not a or not b then return false end
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

-- "key,count;key,count", sorted: the sync's map field (below), and the ID
-- map's fingerprint a section's variants are kept against.
local function EncodeMap(map)
    local ids = {}
    for id in pairs(map or {}) do ids[#ids + 1] = id end
    table.sort(ids)   -- deterministic output for tests/diffs/compression
    local parts = {}
    for _, id in ipairs(ids) do parts[#parts + 1] = id .. "," .. map[id] end
    return table.concat(parts, ";")
end

------------------------------------------------------------
-- Random-suffix variants (#578)
--
-- The maps above count by item ID, and every reader of them (the tooltips,
-- Find an item, reagents, the Bags column) keeps doing so. On Forever a random
-- suffix is a bonus ID in the item string, never the classic suffix field
-- (Scanner.lua's measured note: "Beaded Wraps of the Sorcerer" is
-- item:14094::::::::10:1482:::1:12745). So a section also keeps its suffixed
-- copies by key, "<id>:<bonus>[:<bonus>...]" - the item and its bonus IDs, and
-- nothing that differs between two copies of one suffix (context, modifiers,
-- unique, enchant, gems). A copy with no bonus ID is plain and has no key.
--
-- Per section (bags, bank, mail), `<section>V` = { [key] = count } holds the
-- variant copies only; the plain ones are the ID count minus them. nil is
-- unknown (never read by this version, a read with a link it couldn't read,
-- detail an older client dropped), {} is "read, none". `<section>VOf` is the
-- section's stamp and its ID map's encoding when the detail was written:
-- VariantsOf hands the detail out only while both still match, so any write
-- an older version makes to the section (it keeps the fields it doesn't know)
-- voids it rather than showing a copy that moved (Codex, plan rounds 4-6).
------------------------------------------------------------

local SECTION_STAMP = { bags = "bagsStamp", bank = "bankStamp", mail = "mailStamp" }

local function VariantFingerprint(db, section)
    return (db[SECTION_STAMP[section]] or 0) .. "|" .. EncodeMap(db[section])
end

local function VariantsOf(db, section)
    if type(db) ~= "table" then return nil end
    local v = db[section .. "V"]
    if type(v) ~= "table" or db[section .. "VOf"] ~= VariantFingerprint(db, section) then return nil end
    return v
end

-- After the section's map and stamp are written.
local function SetVariants(db, section, v)
    db[section .. "V"] = v
    db[section .. "VOf"] = v and VariantFingerprint(db, section) or nil
end

-- A link's key: key (nil for a plain item) and whether the link could be read
-- at all. An unreadable link (nil, not a string, secret, malformed) makes the
-- whole read's detail unknown, never "plain".
local function VariantKey(link)
    if type(link) ~= "string" then return nil, false end
    local isSecret = AltStable.API.IsSecretValue
    if isSecret and isSecret(link) then return nil, false end
    local body = link:match("item:([^|]+)")
    if not body then return nil, false end
    local f, n = {}, 0
    for v in (body .. ":"):gmatch("([^:]*):") do n = n + 1; f[n] = v end
    local id = f[1] and f[1]:match("^[1-9]%d*$")
    if not id then return nil, false end
    local count = tonumber(f[13]) or 0
    if count < 1 then return nil, true end
    local parts = { id }
    for i = 14, 13 + count do
        local b = f[i] and f[i]:match("^[1-9]%d*$")
        if not b then return nil, false end
        parts[#parts + 1] = b
    end
    return table.concat(parts, ":"), true
end
AT_WB.VariantKey = VariantKey   -- tests

-- The item string the client resolves for a key: the measured layout with the
-- per-character fields (level, spec) blank, as GearItemString hands the Roster
-- a synced alt's gear (#486, seen in game). Fed to the client's own
-- SetHyperlink / GetItemInfo, never written as a |H link by hand.
local function VariantItemString(key)
    local id, rest = key:match("^(%d+):(.+)$")
    if not id then return "item:" .. key end
    local _, n = rest:gsub("%d+", "")
    return "item:" .. id .. string.rep(":", 12) .. n .. ":" .. rest
end
AT_WB.VariantItemString = VariantItemString   -- tests

-- The id a key belongs to.
local function KeyID(key) return tonumber(key:match("^(%d+)")) end

-- Read one slot. Returns:
--   itemID, count, key, readable   for an occupied, well-formed slot
--   nil                             for an empty slot
--   nil, "bad"                      occupied but the count is unreadable (caller aborts the scan)
local function ReadSlot(bag, slot)
    local itemID
    if CGetItemID then itemID = CGetItemID(bag, slot) end
    local link = CGetItemLink and CGetItemLink(bag, slot)
    if not itemID or itemID == 0 then
        local isSecret = AltStable.API.IsSecretValue
        if not (isSecret and isSecret(link)) then itemID = ItemIDFromLink(link) end
    end
    if not itemID or itemID == 0 then return nil end

    local count
    if CGetItemInfo then
        local info = CGetItemInfo(bag, slot)
        count = type(info) == "table" and info.stackCount or nil
    end
    count = tonumber(count)
    if not count or count < 1 then return nil, "bad" end
    local key, readable = VariantKey(link)
    if key and KeyID(key) ~= itemID then key, readable = nil, false end
    return itemID, count, key, readable
end

-- Sum a set of containers into { [itemID] = count }, and its variants (above).
-- Returns nil if any occupied slot is unreadable, so a mid-transition scan
-- aborts instead of recording garbage. The variants are nil (unknown) when any
-- occupied slot's link couldn't be read: the counts still stand.
-- `slotsOf(bag)`, when given, says how many slots to read, 0 for a container
-- that is legitimately empty, or nil when it isn't loaded yet: then the whole
-- read is nil, and nothing is recorded (#439).
local function ScanContainerSet(ids, slotsOf)
    if not CGetNumSlots or not ids then return nil end
    local map, variants, complete = {}, {}, true
    for _, bag in ipairs(ids) do
        local n
        if slotsOf then
            n = slotsOf(bag)
            if n == nil then return nil end
        else
            n = CGetNumSlots(bag)
        end
        if n and n > 0 then
            for slot = 1, n do
                local id, count, key, readable = ReadSlot(bag, slot)
                if id then
                    map[id] = (map[id] or 0) + count
                    if not readable then
                        complete = false
                    elseif key then
                        variants[key] = (variants[key] or 0) + count
                    end
                elseif count == "bad" then
                    return nil
                end
            end
        end
    end
    return map, complete and variants or nil
end

local function GetDB(guid)
    AltStableWarbandDB[guid] = AltStableWarbandDB[guid] or {}
    return AltStableWarbandDB[guid]
end

-- The record's watermark is the newest of its sections.
-- Every write of a section passes here - bags and bank, inbox, outbox, and
-- what a sync brought - so this is where an open item search hears that what
-- the characters hold has changed (#503). Not RefreshSheet: a scan doesn't end
-- in one, and a received correction under an equal stamp returns false and
-- skips it.
local function Restamp(db)
    db.stamp = math.max(db.bagsStamp or 0, db.bankStamp or 0, db.mailStamp or 0, db.outboxStamp or 0,
                        db.ahStamp or 0)
    if AltStable.NotifyItemDataChanged then AltStable.NotifyItemDataChanged() end
end

-- Commit a freshly-built section map for the current player, but only if it
-- actually changed — otherwise cosmetic BAG_UPDATEs would churn the sync.
-- `confirm`: this read confirms the section (the session's first bag scan, a
-- bank visit's first complete read), so even an unchanged map is restamped:
-- the stamp then says when the map was last seen right, which is what lets it
-- refuse an older reading from another PC (Codex review of #438) and what the
-- freshness label reads (#432). Any other unchanged read is nothing to record,
-- or cosmetic BAG_UPDATEs would churn the sync. A map with no stamp (a bank of
-- unknown age received for our own character, #420) is dated by any read.
-- `variants`: the read's suffixed copies (#578), nil when a link couldn't be
-- read. An unchanged map with unknown detail drops the held detail without a
-- new stamp, so nothing is sent for it; changed detail under an unchanged map
-- (one suffix swapped for another) is a change, and is recorded.
local function ApplyScan(sectionKey, stampKey, newMap, variants, confirm)
    if not newMap then return false end
    local guid = UnitGUID("player")
    if not guid then return false end
    local db = GetDB(guid)
    if mapsEqual(db[sectionKey], newMap) and (db[stampKey] or 0) > 0 and not confirm then
        local held = VariantsOf(db, sectionKey)
        if variants == nil then
            if held ~= nil then
                SetVariants(db, sectionKey, nil)
                if AT_WB.isActive and AT_WB.RequestRefresh then AT_WB.RequestRefresh() end
            end
            return true
        end
        if held ~= nil and mapsEqual(held, variants) then return true end
    end

    db[sectionKey] = newMap
    db[stampKey]   = time()
    SetVariants(db, sectionKey, variants)
    Restamp(db)
    if AltStable.TouchCharacter then AltStable.TouchCharacter(guid) end
    if AT_WB.isActive and AT_WB.RequestRefresh then AT_WB.RequestRefresh() end
    return true
end

local bagsConfirmed = false      -- this session's first bag read has confirmed them
local bankConfirm = false        -- the open bank visit's first complete read is still to come

-- The carried bags by Core's readiness rule (the backpack or a bag at 0 slots
-- is not loaded yet; an empty bag slot is nothing), the keyring as before: it
-- has no bag slot to ask about. Returns whether the bags were read.
local function CarriedSlots(bag)
    if bag == AltStable.API.GetKeyringBagID() then
        return (CGetNumSlots and tonumber(CGetNumSlots(bag))) or 0
    end
    return AltStable.API.CarriedContainerSlots(bag)
end

local function ScanBags()
    -- Both results bound: nested in the call, Lua keeps only the first.
    local map, variants = ScanContainerSet(CarriedBagIDs(), CarriedSlots)
    if ApplyScan("bags", "bagsStamp", map, variants, not bagsConfirmed) then
        bagsConfirmed = true
        return true
    end
    return false
end

-- Transactional bank scan. A genuinely emptied bank MUST be allowed to replace
-- a non-empty snapshot, so we never gate on "candidate is empty". The bank is
-- only readable while open, so we require isBankOpen; a scan whose bank session
-- ended before it ran is blocked at SCHEDULE time via the generation counter
-- (see ScheduleBank), not here — an in-flight synchronous scan can't have its
-- own generation change under it.
--
-- Readiness is now per tab: the purchased list is authoritative, so a character
-- who owns tabs whose slot counts have not arrived yet is not ready, while one
-- who owns none legitimately has an empty bank. (Which is why the old
-- MAIN_BANK slot-count gate is gone along with the constant.)
--
-- A purchased bag slot with no bag reports 0 slots: that is nothing, not "not
-- ready" (#439: it aborted every read of such a bank). The main bank at 0, or a
-- slot holding a bag at 0, is still "not ready" (Compat's BankContainerSlots).
-- Returns whether the bank was read.
local function ScanBank()
    if not isBankOpen then return false end
    local tabs = BankTabIDs()
    if not tabs then return false end             -- can't enumerate: not ready
    local candidate, variants = ScanContainerSet(tabs, AltStable.API.BankContainerSlots)
    if not candidate then return false end        -- not loaded, or malformed mid-transition: abort
    if ApplyScan("bank", "bankStamp", candidate, variants, bankConfirm) then
        bankConfirm, bankDirty = false, false
        return true
    end
    return false
end

local function ScheduleBags()
    if bagsPending then return end
    bagsPending = true
    C_Timer.After(1, function() bagsPending = false; ScanBags() end)
end

-- Debounced, and tied to the CURRENT bank session: a scan is dropped when the
-- bank closed before it fired, but a close-then-reopen inside the window must
-- not lose the new session's scan. So a pending timer is re-pointed at the
-- newest generation rather than the request being dropped.
local pendingBankGen
local function ScheduleBank()
    pendingBankGen = bankGen
    if bankPending then return end
    bankPending = true
    C_Timer.After(1, function()
        bankPending = false
        if pendingBankGen == bankGen and isBankOpen then ScanBank() end
    end)
end

-- Read the bags and the bank together, while the bank is certainly readable
-- (#419): at the end of a batch that changed it (BAG_UPDATE_DELAYED, which the
-- probe measured in the SAME frame as the move's bank update), and inside
-- BANKFRAME_CLOSED (measured still readable; one frame later it reports 0
-- slots everywhere). The bags first, so both sides of a move are published
-- together. Bags that can't be read yet keep the bank read and get the 1 s bag
-- timer, which needs no bank (Codex review).
local function ReadBankPass()
    local bagsRead = ScanBags()
    ScanBank()
    if not bagsRead then ScheduleBags() end
end

------------------------------------------------------------
-- Mail (#312): what waits in each character's mailbox
--
-- The inbox is readable only while a mailbox is open, so a character's mail is
-- as old as its last visit, like its bank. It is read once the inbox arrives
-- (the first MAIL_INBOX_UPDATE after MAIL_SHOW), again whenever it changes
-- while open (an attachment taken: MAIL_INBOX_UPDATE, a bag update), and once
-- at close. Each read replaces the whole map, so what was taken or deleted goes.
-- The close is PLAYER_INTERACTION_MANAGER_FRAME_HIDE with MailInfo (17):
-- MAIL_CLOSED never fired on Forever in about ten closes and a logout at the
-- mailbox (GlassMail docs/FOREVER-PROBE.md, session 2; Codex review of #313).
--
-- Every visit is recorded at least twice, at its first read and at its close,
-- even when the inbox looks the same: the read's time is what tells a send that
-- the recipient has seen it (below), and the send may only reach this account
-- after the read, from another one. Between those, an unchanged read is not
-- recorded, so a visit doesn't churn the sync (Codex review of #313).
--
-- The game shows 50 mails at a time; GetInboxNumItems' second return is how
-- many there are. The rest can't be read until some are cleared, so a read
-- keeps how many it could not see (mailMore) and the tooltip says so.
--
-- The inbox is read through LibMailbox-1.0 (embedded by AltStable, shared with
-- GlassMail; #326), looked up each time, never captured: a newer copy another
-- addon embeds replaces the functions on the same table. A read is taken only
-- when the library is ready and its scan is whole: every header row back,
-- nothing withheld as a secret, every attachment with its link (GlassMail's
-- probe saw a link for every attachment, cached or not). Anything less keeps
-- the last good read. Currency attachments are not items.
--
-- Mail sent or returned to one of your own characters counts as soon as it
-- leaves: players mostly fill an alt's mailbox from another alt, and without
-- this the items would vanish from search until the alt's next visit. It is
-- kept on the SENDER's record (outbox), never written into the recipient's:
-- each character writes only its own record, which sync ownership relies on.
-- An entry counts for its recipient while it is newer than that character's
-- last inbox read (the read sees the mail itself) and less than 30 days old
-- (by then unopened mail has been returned or deleted).
--
-- Measured on Forever (References PORTING-TBC-TO-FOREVER.md, "Mail"): the send
-- draft is still filled at the SendMail post-hook and cleared by
-- MAIL_SEND_SUCCESS, so the attachments are read in the hook and committed on
-- success; a ReturnInboxItem post-hook still finds the mail at its index. A
-- recipient is "First Surname" (a first name alone is refused by the server).
--
-- warbandMail (Options): on unless set to false. Off reads, records, shows and
-- sends no mail; what is held stays, for when it is switched back on.
------------------------------------------------------------

local SEND_ATTACHMENTS  = 12          -- ATTACHMENTS_MAX_SEND
local OUTBOX_TTL        = 30 * 86400

local function MailOn()
    return not (AltStableConfig and AltStableConfig.warbandMail == false)
end

local isMailOpen, inboxReady, mailPending = false, false, false
local visitStamped = false   -- this visit's first read is recorded
local pendingSend   -- { to = guid, items = map }, from the SendMail post-hook

-- The library, or nil when it isn't there or a newer copy failed half-way.
local function Mailbox()
    local stub = rawget(_G, "LibStub")
    local LM = stub and stub("LibMailbox-1.0", true)
    if LM and LM.Ready and LM.Ready() then return LM end
end

-- A scanned mail's attachments, summed by item id into `map`. False when the
-- mail can't be counted: withheld, not read whole, or a count that isn't one.
-- `variants`, when given, gets the suffixed copies by key (#578) from each
-- attachment's link; the second return is false when a link couldn't be read.
local function AddMailItems(m, map, variants)
    if m.secret or not m.resolved then return false end
    local complete = true
    for _, it in ipairs(m.items) do
        local id = tonumber(it.itemID)
        if id and id > 0 and not it.isCurrency then
            local count = tonumber(it.count)
            if not count or count < 1 then return false end
            map[id] = (map[id] or 0) + count
            if variants then
                local key, readable = VariantKey(it.link)
                if not readable or (key and KeyID(key) ~= id) then
                    complete = false
                elseif key then
                    variants[key] = (variants[key] or 0) + count
                end
            end
        end
    end
    return true, complete
end

-- The loaded mails' attachments as { [itemID] = count }, how many mails the
-- game holds back, and the suffixed copies (nil when a link couldn't be read);
-- nil when the inbox can't be read whole (yet).
local function ReadInbox()
    local LM = Mailbox()
    if not LM then return nil end
    local scan = LM.ScanInbox()
    -- resolved: every row back, none withheld, every attachment with its link.
    if not scan.resolved then return nil end
    local map, variants, complete = {}, {}, true
    for _, m in ipairs(scan.mails) do
        local ok, whole = AddMailItems(m, map, variants)
        if not ok then return nil end
        complete = complete and whole
    end
    return map, math.max(0, (tonumber(scan.total) or 0) - (tonumber(scan.loaded) or 0)),
           complete and variants or nil
end

-- One of our characters, from a mail's "First Surname" or "First Surname-Realm".
-- Names are unique region-wide on Forever, so the name decides; the realm only
-- settles a tie a database could still hold. nil when it is no one of ours.
local function OwnCharacterGuid(who)
    if type(who) ~= "string" then return nil end
    local name, realm = who:match("^%s*([^%-]-)%s*%-%s*(.-)%s*$")
    if not name then name, realm = who:match("^%s*(.-)%s*$"), "" end
    if name == "" then return nil end
    name = name:lower()
    local function norm(s) return (tostring(s or ""):gsub("[%s%-']", "")):lower() end
    local found, n = nil, 0
    for guid, c in pairs(AltStableDB or {}) do
        if type(c) == "table" and type(c.name) == "string" and c.name:lower() == name then
            if realm ~= "" and norm(c.realm) == norm(realm) then return guid end
            found, n = guid, n + 1
        end
    end
    return n == 1 and found or nil
end

-- An outbox entry still counts for its recipient: newer than the recipient's
-- last inbox read, and not yet returned or deleted by the game.
local function EntryLive(e, now)
    if type(e) ~= "table" or not e.to or not e.at then return false end
    local to = AltStableWarbandDB[e.to]
    local read = (type(to) == "table" and to.mailStamp) or 0
    return e.at > read and now - e.at <= OUTBOX_TTL
end

-- Items on their way to each character: { [guid] = { [itemID] = count } }.
-- Not from a sender the core has no record of (an orphan, #418): its other
-- sections are invisible, and so is what it sent.
local function Incoming()
    local out, now = {}, time()
    for sender, wb in pairs(AltStableWarbandDB) do
        if type(wb) == "table" and type(wb.outbox) == "table"
           and (not AltStable.HasNamedRecord or AltStable.HasNamedRecord(sender)) then
            for _, e in ipairs(wb.outbox) do
                if EntryLive(e, now) then
                    local m = out[e.to] or {}
                    out[e.to] = m
                    for id, n in pairs(e.items or {}) do m[id] = (m[id] or 0) + n end
                end
            end
        end
    end
    return out
end

local function Touch(guid)
    if AltStable.TouchCharacter then AltStable.TouchCharacter(guid) end
    if AT_WB.isActive and AT_WB.RequestRefresh then AT_WB.RequestRefresh() end
end

-- A read is recorded when it changed something, or when it is the visit's
-- first or its last (`final`, the close): each must stop the sends it has seen
-- counting, or a taken item would count twice, in the bags and still "in the
-- mail". A send taken mid-visit with nothing else changed counts until the close.
local function ScanMail(final)
    if not MailOn() or not isMailOpen or not inboxReady then return end
    local guid = UnitGUID("player")
    if not guid then return end
    local map, more, variants = ReadInbox()
    if not map then return end
    local db = GetDB(guid)
    -- The suffixed copies too (#578), as ApplyScan: one suffix swapped for
    -- another at equal counts is a change; unknown detail drops what was held
    -- without a new stamp.
    if visitStamped and not final and db.mailStamp
       and mapsEqual(db.mail, map) and (db.mailMore or 0) == more then
        local held = VariantsOf(db, "mail")
        if variants == nil then
            if held ~= nil then
                SetVariants(db, "mail", nil)
                if AT_WB.isActive and AT_WB.RequestRefresh then AT_WB.RequestRefresh() end
            end
            return
        end
        if held ~= nil and mapsEqual(held, variants) then return end
    end
    visitStamped = true
    db.mail, db.mailMore, db.mailStamp = map, more, time()
    SetVariants(db, "mail", variants)
    Restamp(db)
    Touch(guid)
end

local function ScheduleMail()
    if mailPending then return end
    mailPending = true
    C_Timer.After(0.5, function() mailPending = false; ScanMail() end)
end

local function OnMailShow()
    isMailOpen, inboxReady, visitStamped = true, false, false
end

local function OnMailInboxUpdate()
    if not isMailOpen then return end
    inboxReady = true
    ScheduleMail()
end

-- Idempotent: a scan queued for this visit finds the mailbox closed and reads
-- nothing.
local function OnMailClosed()
    if isMailOpen and inboxReady then ScanMail(true) end
    isMailOpen, inboxReady = false, false
end

local function OnInteractionHide(kind)
    local mailInfo = (Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.MailInfo) or 17
    if kind == mailInfo then OnMailClosed() end
end

-- Entries the recipient has since read, or the game has since returned or
-- deleted, go when the sender's outbox next changes.
local function PruneOutbox(db, now)
    if type(db.outbox) ~= "table" then return end
    local keep = {}
    for _, e in ipairs(db.outbox) do
        if EntryLive(e, now) and AltStableDB and AltStableDB[e.to] then keep[#keep + 1] = e end
    end
    db.outbox = (#keep > 0) and keep or nil
end

-- Callers have checked the mail setting.
local function RecordOutgoing(to, items)
    if not to or not next(items) then return end
    local guid = UnitGUID("player")
    if not guid or guid == to then return end
    local db, now = GetDB(guid), time()
    PruneOutbox(db, now)
    db.outbox = db.outbox or {}
    db.outbox[#db.outbox + 1] = { to = to, at = now, items = items }
    db.outboxStamp = now
    Restamp(db)
    Touch(guid)
end

local function OnSendMail(recipient)
    pendingSend = nil
    if not MailOn() or not GetSendMailItem then return end
    local to = OwnCharacterGuid(recipient)
    if not to then return end
    local items = {}
    for i = 1, SEND_ATTACHMENTS do
        local _, id, _, count = GetSendMailItem(i)
        id, count = tonumber(id), tonumber(count)
        if id and id > 0 and count and count > 0 then items[id] = (items[id] or 0) + count end
    end
    if next(items) then pendingSend = { to = to, items = items } end
end

local function OnMailSendSuccess()
    local p = pendingSend
    pendingSend = nil
    if p then RecordOutgoing(p.to, p.items) end
end

local function OnMailFailed()
    pendingSend = nil
end

-- Returning a mail sends it back to whoever sent it. The post-hook still finds
-- the mail at its index (measured); the library has no one-mail read, so this
-- scans the inbox, a click at a time.
local function OnReturnInboxItem(index)
    if not MailOn() then return end
    local LM = Mailbox()
    if not LM then return end
    for _, m in ipairs(LM.ScanInbox().mails) do
        if m.index == index then
            local to = OwnCharacterGuid(m.sender)
            local items = {}
            if to and AddMailItems(m, items) then RecordOutgoing(to, items) end
            return
        end
    end
end

local function InstallMailHooks()
    if AT_WB._mailHooked then return end
    AT_WB._mailHooked = true
    -- Post-hooks: an error here must never surface from Blizzard's own send.
    if type(SendMail) == "function" then
        hooksecurefunc("SendMail", function(recipient) pcall(OnSendMail, recipient) end)
    end
    if type(ReturnInboxItem) == "function" then
        hooksecurefunc("ReturnInboxItem", function(index) pcall(OnReturnInboxItem, index) end)
    end
end

------------------------------------------------------------
-- Auctions (#505): what each character has on the auction house
--
-- db.ah = { { id = auctionID, item = itemID, n = quantity, x = expiresAt,
-- r = returnedAt or nil }, ... } by auction ID, db.ahStamp the last read
-- (forever-api-notes.md, "Own auctions", measured on 71309):
--   * The list is read only while the auction house is open: it arrives only
--     after a QueryOwnedAuctions, and reads empty once the window closes. A
--     partial list is never read, and anyone's query answers it.
--   * We ask once a visit, when the window opens. After posts, which
--     Blizzard's window doesn't follow with a query, we ask once more, but
--     only when the auction house has gone quiet (#679). An auction addon
--     hooks every C_AuctionHouse request: TSM cancels whatever it is waiting
--     for when a request it didn't send arrives, so a query between its
--     posts made them fail. The query waits AH_QUIET seconds with no request
--     from anyone (half a second while only Blizzard's window has used the
--     auction house this visit), and is dropped once a complete list holds
--     every auction ID the posts' events named, whoever asked for it (TSM
--     asks when its post run ends).
--   * An entry without `r` counts "on the auction house" until `x`. Past `x`
--     it just stops counting: it may have sold in the meantime, so it is
--     never credited to the mail. The next mailbox visit says what came back.
--   * A cancel is credited to the mail only when AUCTION_CANCELED names the
--     auction: gear does, a commodity sends 114 (measured), which names no
--     auction and leaves its count to the next inbox read. `r` is the event's
--     time, and the return counts as the owner's mail while it is newer than
--     the owner's last inbox read and under 30 days old, as an outbox entry
--     does (EntryLive), and only while the mail setting is on.
--   * A sale sends AUCTION_CANCELED too, with the auction's real ID, right
--     after the notification 4 (AuctionSold) (#741, measured on 23 sales).
--     So a cancel counts only after the notification 1 (AuctionRemoved) for
--     that auction, which a real cancel sends first. A sold single item goes
--     from the count at once; a stack can sell in parts, so it waits for the
--     next list.
--   * Gone from a complete list without a confirmed cancel: sold, expired or
--     cancelled unseen (across a /reload). Dropped.
------------------------------------------------------------

-- One table at the top: the file is near Lua 5.1's 200 locals.
local Auctions = {}
do
    local AH_DEFAULT_LEFT = 48 * 3600   -- a row without its time left: the longest duration

    local isAHOpen, ahVisitStamped, ahQueryTimer = false, false, nil
    -- After a post (#679): a query is owed until a complete list holds the
    -- posted auctions. It goes out once nobody has sent the auction house a
    -- request for AH_QUIET seconds (GetTime), or AH_QUICK when only
    -- Blizzard's window has used it this visit.
    local AH_QUIET, AH_QUICK = 10, 0.5
    local ahPosted, ahPostUnknown, ahHooked = {}, false, false
    local ahLastBusy, ahAddonSeen, ahBlizzardPost, ahOwnCall = 0, false, false, false

    -- A returned auction still counts as its owner's mail.
    local function ReturnLive(e, db, now)
        return e.r ~= nil and e.r > ((db and db.mailStamp) or 0) and now - e.r <= OUTBOX_TTL
    end

    -- What still means something: an auction not yet past its time, a return not
    -- yet read in the inbox. Sorted by ID, one spelling for the wire and compares.
    local function PruneAuctions(list, db, now)
        local keep = {}
        for _, e in ipairs(type(list) == "table" and list or {}) do
            if (e.r and ReturnLive(e, db, now)) or (not e.r and e.x and e.x > now) then keep[#keep + 1] = e end
        end
        table.sort(keep, function(a, b) return a.id < b.id end)
        return keep
    end

    -- "<id>:<item>,<n>,<x>[,<r>]" joined by "/", by ID. The returns ride
    -- whatever the sender's mail setting: a relay with it off would otherwise
    -- send the list without them under the same stamp, and a peer holding a
    -- return would take that for "none" (Codex review of #651). Each reader's
    -- own setting decides whether a return shows.
    local function EncodeAuctions(list)
        local sorted = {}
        for _, e in ipairs(type(list) == "table" and list or {}) do sorted[#sorted + 1] = e end
        table.sort(sorted, function(a, b) return a.id < b.id end)
        local parts = {}
        for _, e in ipairs(sorted) do
            parts[#parts + 1] = e.id .. ":" .. e.item .. "," .. e.n .. "," .. e.x .. (e.r and ("," .. e.r) or "")
        end
        return table.concat(parts, "/")
    end

    -- nil on any malformed entry or an ID twice, as ParseMap.
    local function ParseAuctions(s)
        local list, seen = {}, {}
        if not s or s == "" then return list end
        for entry in (s .. "/"):gmatch("([^/]*)/") do
            local id, item, n, x, r = entry:match("^([1-9]%d*):([1-9]%d*),([1-9]%d*),([1-9]%d*),([1-9]%d*)$")
            if not id then id, item, n, x = entry:match("^([1-9]%d*):([1-9]%d*),([1-9]%d*),([1-9]%d*)$") end
            id = tonumber(id)
            if not id or seen[id] then return nil end
            seen[id] = true
            list[#list + 1] = { id = id, item = tonumber(item), n = tonumber(n), x = tonumber(x), r = tonumber(r) }
        end
        table.sort(list, function(a, b) return a.id < b.id end)
        return list
    end

    -- The complete owned list as { [auctionID] = entry }, Active rows only; nil
    -- while it isn't complete or a row can't be read.
    local function ReadOwned(now)
        local AH = C_AuctionHouse
        if not AH or not AH.HasFullOwnedAuctionResults or not AH.GetOwnedAuctions then return nil end
        local ok, active = pcall(function()
            if not AH.HasFullOwnedAuctionResults() then return nil end
            local ACTIVE = (Enum and Enum.AuctionStatus and Enum.AuctionStatus.Active) or 0
            local out = {}
            for _, a in ipairs(AH.GetOwnedAuctions() or {}) do
                local id, item, n = tonumber(a.auctionID), a.itemKey and tonumber(a.itemKey.itemID), tonumber(a.quantity)
                if not id or not item or id < 1 or item < 1 then return nil end
                -- Not Active (Sold: waiting for its gold) is no longer on sale.
                if a.status == ACTIVE then
                    if not n or n < 1 then return nil end
                    local left = tonumber(a.timeLeftSeconds) or AH_DEFAULT_LEFT
                    out[id] = { id = id, item = item, n = n, x = now + math.max(1, math.floor(left)) }
                end
            end
            return out
        end)
        return ok and active or nil
    end

    -- Two lists hold the same auctions: the time left aside, which wobbles by a
    -- second between two reads of one list.
    local function SameAuctions(a, b)
        a, b = type(a) == "table" and a or {}, type(b) == "table" and b or {}
        if #a ~= #b then return false end
        for i = 1, #a do
            local x, y = a[i], b[i]
            if x.id ~= y.id or x.item ~= y.item or x.n ~= y.n or x.r ~= y.r then return false end
        end
        return true
    end

    -- An open Search or Warband tab drops an auction when its time is up, not
    -- at the next unrelated change (Codex review of #651): one timer at the
    -- soonest end any record holds, armed again after every change.
    local expiryTimer
    local function ArmExpiry()
        if expiryTimer then expiryTimer:Cancel(); expiryTimer = nil end
        local now, soonest = time(), nil
        for _, wb in pairs(AltStableWarbandDB) do
            for _, e in ipairs(type(wb) == "table" and type(wb.ah) == "table" and wb.ah or {}) do
                if not e.r and e.x and e.x > now and (not soonest or e.x < soonest) then soonest = e.x end
            end
        end
        if not soonest then return end
        expiryTimer = C_Timer.NewTimer(soonest - now + 1, function()
            expiryTimer = nil
            if AltStable.NotifyItemDataChanged then AltStable.NotifyItemDataChanged() end
            if AT_WB.isActive and AT_WB.RequestRefresh then AT_WB.RequestRefresh() end
            ArmExpiry()
        end)
    end

    local function CommitAuctions(guid, db, list, now)
        db.ah = (#list > 0) and list or nil
        db.ahStamp = now
        Restamp(db)
        Touch(guid)
        ArmExpiry()
    end

    -- A complete owned list: its rows, plus the returns still to come in the
    -- mail. Each query answers twice; the second, unchanged, writes nothing. The
    -- visit's first read is recorded even unchanged: it confirms the list.
    local function ScanAuctions()
        if not isAHOpen then return end
        local guid = UnitGUID("player")
        if not guid then return end
        local now = time()
        local active = ReadOwned(now)
        if not active then return end
        -- Posts this list holds are confirmed: whoever asked, the query we owe
        -- for them isn't needed (#679).
        for id in pairs(ahPosted) do
            if active[id] then ahPosted[id] = nil end
        end
        local db = GetDB(guid)
        local list = {}
        for _, e in ipairs(db.ah or {}) do
            if e.r and not active[e.id] then list[#list + 1] = e end
        end
        for id, a in pairs(active) do
            -- An unchanged row keeps its expiry: only the read's second differs.
            for _, e in ipairs(db.ah or {}) do
                if e.id == id and not e.r and e.item == a.item and e.n == a.n and (e.x or 0) > now then a.x = e.x end
            end
            list[#list + 1] = a
        end
        list = PruneAuctions(list, db, now)
        if ahVisitStamped and SameAuctions(PruneAuctions(db.ah, db, now), list) then return end
        ahVisitStamped = true
        CommitAuctions(guid, db, list, now)
    end

    local function QueryOwned()
        local AH = C_AuctionHouse
        local order = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Name
        if not isAHOpen or not AH or not AH.QueryOwnedAuctions or order == nil then return end
        ahOwnCall = true
        pcall(AH.QueryOwnedAuctions, { { sortOrder = order, reverseSort = false } })
        ahOwnCall = false
    end

    -- Every request to the auction house, from anyone (Blizzard's window, an
    -- auction addon, us), marks it busy. Hooked at the first visit: a
    -- secure post-hook changes nothing for the caller. Who called it, from
    -- the stack's first addon folder that isn't ours: Blizzard's own UI, or
    -- an addon (an unreadable stack counts as one: the safe side).
    local AH_POSTS = { PostItem = true, PostCommodity = true, ConfirmPostItem = true, ConfirmPostCommodity = true }
    local AH_REQUESTS = {
        "PostItem", "PostCommodity", "ConfirmPostItem", "ConfirmPostCommodity", "QueryOwnedAuctions",
        "SendBrowseQuery", "SendSearchQuery", "SendSellSearchQuery", "SearchForItemKeys",
        "SearchForFavorites", "RequestMoreBrowseResults", "RequestMoreCommoditySearchResults",
        "RequestMoreItemSearchResults", "RefreshCommoditySearchResults", "RefreshItemSearchResults",
        "ReplicateItems", "QueryBids", "RequestOwnedAuctionBidderInfo", "CancelAuction",
        "PlaceBid", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase",
    }
    local function MarkBusy() ahLastBusy = GetTime() end
    local function CalledByBlizzard()
        if type(debugstack) ~= "function" then return false end
        local ok, stack = pcall(debugstack)
        if not ok or type(stack) ~= "string" then return false end
        for folder in stack:gmatch("AddOns[/\\]([^/\\]+)[/\\]") do
            if not folder:find("^AltStable") then return folder:find("^Blizzard_") ~= nil end
        end
        return false
    end
    local function OnRequest(name)
        MarkBusy()
        if ahOwnCall then return end
        if not CalledByBlizzard() then
            ahAddonSeen = true
        elseif AH_POSTS[name] then
            ahBlizzardPost = true
        end
    end
    local function HookRequests()
        local AH = C_AuctionHouse
        if ahHooked or type(AH) ~= "table" or not hooksecurefunc then return end
        ahHooked = true
        for _, name in ipairs(AH_REQUESTS) do
            if type(AH[name]) == "function" then
                hooksecurefunc(AH, name, function() OnRequest(name) end)
            end
        end
    end

    local function ThrottleReady()
        local AH = C_AuctionHouse
        if not AH or not AH.IsThrottledMessageSystemReady then return true end
        local ok, ready = pcall(AH.IsThrottledMessageSystemReady)
        return not ok or ready ~= false
    end

    local function QueryOwed() return ahPostUnknown or next(ahPosted) ~= nil end

    -- How long the auction house must be quiet. Blizzard's window doesn't
    -- mind a query between posts, and a player who posts there and walks off
    -- would miss a 10 s one (Codex review of #681): the short wait, as before
    -- #679, while no addon has used the auction house this visit.
    local function QuietNeeded()
        return (ahBlizzardPost and not ahAddonSeen) and AH_QUICK or AH_QUIET
    end

    -- The query owed after posts: once the auction house has been quiet long
    -- enough and the throttle is ready, unless a list confirmed the posts or
    -- the window closed. One timer at a time, and a visit's own: closing
    -- cancels it, so the next visit's posts get theirs (Codex review of #681).
    -- Once sent, it is the last try: a post its answer lacks (sold at once)
    -- isn't asked about again.
    local function CancelQueryTimer()
        if ahQueryTimer then ahQueryTimer:Cancel(); ahQueryTimer = nil end
    end
    local function QueryWhenQuiet()
        if ahQueryTimer then return end
        local wait = math.max(AH_QUICK, QuietNeeded() - (GetTime() - ahLastBusy))
        ahQueryTimer = C_Timer.NewTimer(wait, function()
            ahQueryTimer = nil
            if not QueryOwed() or not isAHOpen then return end
            if GetTime() - ahLastBusy < QuietNeeded() or not ThrottleReady() then
                return QueryWhenQuiet()
            end
            ahPosted, ahPostUnknown = {}, false
            QueryOwned()
        end)
    end

    -- AUCTION_HOUSE_SHOW and the interaction manager's Auctioneer SHOW come in
    -- one frame: the first opens the visit.
    local function OnAHShow()
        if isAHOpen then return end
        HookRequests()
        isAHOpen, ahVisitStamped = true, false
        ahPosted, ahPostUnknown, ahAddonSeen, ahBlizzardPost = {}, false, false, false
        QueryOwned()
    end

    local function OnAHClosed()
        isAHOpen = false
        CancelQueryTimer()
    end

    -- A post (a multisell posts several), with the ID the owned list shows
    -- (measured, 71309): one query once the auction house has gone quiet,
    -- unless a list holds it first (#679).
    local function OnAuctionCreated(id)
        if not isAHOpen then return end
        MarkBusy()
        id = tonumber(id)
        if id and id > 0 then ahPosted[id] = true else ahPostUnknown = true end
        QueryWhenQuiet()
    end

    -- What the game says became of an auction, right before AUCTION_CANCELED.
    local ahRemovedID
    local function OnAuctionNotification(kind, id)
        local K = Enum and Enum.AuctionHouseNotification
        id = tonumber(id)
        ahRemovedID = (kind == ((K and K.AuctionRemoved) or 1)) and id or nil
        if not id or kind ~= ((K and K.AuctionSold) or 4) then return end
        local guid = UnitGUID("player")
        local db = guid and AltStableWarbandDB[guid]
        if type(db) ~= "table" then return end
        for i, e in ipairs(db.ah or {}) do
            if e.id == id and not e.r and e.n == 1 then
                local now = time()
                table.remove(db.ah, i)
                CommitAuctions(guid, db, PruneAuctions(db.ah, db, now), now)
                return
            end
        end
    end

    -- A confirmed cancel of an auction we hold: on its way to the mailbox now.
    local function OnAuctionCanceled(id)
        id = tonumber(id)
        local removed = ahRemovedID
        ahRemovedID = nil
        local guid = UnitGUID("player")
        local db = guid and AltStableWarbandDB[guid]
        if not id or id ~= removed or type(db) ~= "table" then return end
        local now = time()
        for _, e in ipairs(db.ah or {}) do
            if e.id == id and not e.r then
                e.r = now
                CommitAuctions(guid, db, PruneAuctions(db.ah, db, now), now)
                return
            end
        end
    end

    -- One character's auctions as maps by item: what is on sale now, and what
    -- came back and is still to be read in the mail. The callers count the
    -- second only with the mail setting on, as they count the mail.
    local function AuctionMaps(wb, now)
        if type(wb) ~= "table" or type(wb.ah) ~= "table" then return nil, nil end
        local onSale, back = nil, nil
        for _, e in ipairs(wb.ah) do
            if e.r then
                if ReturnLive(e, wb, now) then
                    back = back or {}
                    back[e.item] = (back[e.item] or 0) + e.n
                end
            elseif e.x and e.x > now then
                onSale = onSale or {}
                onSale[e.item] = (onSale[e.item] or 0) + e.n
            end
        end
        return onSale, back
    end

    Auctions.Encode, Auctions.Parse, Auctions.Maps = EncodeAuctions, ParseAuctions, AuctionMaps
    Auctions.Scan, Auctions.OnShow, Auctions.OnClosed = ScanAuctions, OnAHShow, OnAHClosed
    Auctions.OnCreated, Auctions.OnCanceled = OnAuctionCreated, OnAuctionCanceled
    Auctions.OnNotification = OnAuctionNotification
    Auctions.ArmExpiry = ArmExpiry
end


------------------------------------------------------------
-- Event routing
------------------------------------------------------------

local function OnBagUpdate(bag)
    -- An attachment taken lands in the bags while the mailbox is open.
    if isMailOpen and inboxReady then ScheduleMail() end
    bag = tonumber(bag)
    if bag and IsBankContainer(bag) then
        -- A bank-tab change while open: read at the batch's end (below), with
        -- the 1 s timer as the fallback.
        if isBankOpen then bankDirty = true; ScheduleBank() end
        return
    end
    ScheduleBags()   -- carried bags / keyring (or a nil/unspecified bag)
end

-- The end of a batch of bag updates: the bank read now, if it changed.
local function OnBagUpdateDelayed()
    if isBankOpen and bankDirty then ReadBankPass() end
end

-- The bank's drawer tab (#446) is the core's: Drawers.lua.

local function OnBankOpened()
    isBankOpen = true
    bankConfirm = true
    InvalidateTabCache()   -- a tab may have been bought since the last session
    bankGen = bankGen + 1
    bankDirty = true       -- until a read succeeds, so the next batch's end retries
    ScanBank()          -- immediate...
    ScheduleBank()      -- ...plus a follow-up in case slot counts aren't ready yet
end

-- A tab bought without closing the bank: its BAG_UPDATE would be classified as
-- a carried bag (the cached list predates it) and ScanBank would keep reading
-- the old tabs. BANK_TABS_CHANGED carries the bank type, so only ours counts.
local function OnBankTabsChanged(bankType)
    if Enum and Enum.BankType and bankType ~= nil and bankType ~= Enum.BankType.Character then
        return
    end
    InvalidateTabCache()
    if isBankOpen then bankDirty = true; ScanBank(); ScheduleBank() end
end

-- The last read, inside the close: the bank still reads right here, and not a
-- frame later (#419). The bags too, always: a move's carried update can come
-- in the batch after the bank's. Then the visit ends.
local function OnBankClosed()
    if isBankOpen then ReadBankPass() end
    isBankOpen, bankDirty = false, false
    InvalidateTabCache()
    bankGen = bankGen + 1   -- invalidate any in-flight scheduled scan
end

------------------------------------------------------------
-- Sync — compact, single-line, no "\n". Only integers ride the wire: itemID +
-- count, and a suffixed copy's id and bonus IDs (#578); never a link.
--   v1|s=<stamp>|kt=<bankStamp>|bt=<bagsStamp>|b=id,count;id,count|k=id,count;...
--     [|mt=<mailStamp>|mm=<mails unread>|m=id,count;...|ot=<outboxStamp>|o=<guid>@<at>:id,count;.../...
--      [|mv=key,count;...]]
--     [|bv=key,count;...][|kv=key,count;...]
--
-- The mail fields (#312) come last and only while the sender's mail setting is
-- on. A client without them reads s=, kt=, b= and k= by their first match, all
-- of which sit before them, so it takes the rest of the blob and ignores the
-- mail. The new fields are matched with their leading "|", so "|m=" never
-- matches inside "|mm=" or "|mt=".
--
-- bt= (Codex review of #438) is the bags' own stamp, after kt=. An older
-- client never sees it: its "b=" and "k=" matches find the real fields first
-- ("bt=" holds no "b=" or "k="), so it keeps dating the bags by s=. A blob
-- without it (an older sender) is dated by s= here too.
--
-- The suffixed copies (#578) come last: |bv= and |kv= after everything, |mv=
-- after |o= among the mail fields, each "key,count;..." and only when that
-- section's detail is known (empty for "read, none"). None of them holds an
-- older client's first match ("b=", "k=", "s=", "|m=", "|o=", ...), and a key
-- is digits and ":", so an older client reads the rest as before and drops
-- them. A relay through one therefore arrives without them: unknown, never
-- "none".
--
-- The auctions (#505) come after those: |at=<ahStamp>|a=<id>:<item>,<n>,<x>[,<r>]/...
-- Digits , : / only, and neither holds an older client's first match, which
-- all sit before them. Taken by their own stamp, as the outbox: absent, 0,
-- older than held or malformed, what is held stays; a dated empty |a= is
-- "none on sale". The returns ride whatever the sender's mail setting.
------------------------------------------------------------

-- Parse "id,count;id,count" into { [id]=count }. Returns nil on any malformed
-- entry so a corrupt blob cannot half-replace good data.
local function ParseMap(s)
    local map = {}
    if not s or s == "" then return map end
    for pair in s:gmatch("([^;]+)") do
        local id, count = pair:match("^(%d+),(%d+)$")
        id, count = tonumber(id), tonumber(count)
        if not id or not count or id < 1 or count < 1 then return nil end
        map[id] = count
    end
    return map
end

-- A section's suffixed copies (#578), checked against the ID map they were
-- sent with: "" is {} (read, none); nil on anything off, which is unknown.
-- Each key is "<id>:<bonus>[:<bonus>...]" of positive integers with no leading
-- zero (one item, one spelling); counts positive, no key twice, and no id
-- with more variants than its count. Split, not one pattern: Lua 5.1 can't
-- repeat a capture group (Codex, plan round 2).
local function ParseVariants(s, idMap)
    if s == nil or type(idMap) ~= "table" then return nil end
    local v, sums = {}, {}
    if s == "" then return v end
    -- Every entry, empty ones included: only the empty field itself is
    -- "none", never ";" or a stray separator (Codex review of #583).
    for entry in (s .. ";"):gmatch("([^;]*);") do
        local key, count = entry:match("^([^,]+),([1-9]%d*)$")
        if not key or v[key] then return nil end
        local n = 0
        for part in (key .. ":"):gmatch("([^:]*):") do
            if not part:match("^[1-9]%d*$") then return nil end
            n = n + 1
        end
        if n < 2 then return nil end
        v[key] = tonumber(count)
        local id = KeyID(key)
        sums[id] = (sums[id] or 0) + v[key]
    end
    for id, total in pairs(sums) do
        if total > (idMap[id] or 0) then return nil end
    end
    return v
end

-- The outbox: "<guid>@<at>:<map>" entries joined by "/", oldest first.
local function EncodeOutbox(list)
    local entries = {}
    for _, e in ipairs(type(list) == "table" and list or {}) do
        if e.to and e.at then entries[#entries + 1] = e end
    end
    table.sort(entries, function(a, b)
        if a.at ~= b.at then return a.at < b.at end
        return tostring(a.to) < tostring(b.to)
    end)
    local parts = {}
    for _, e in ipairs(entries) do parts[#parts + 1] = e.to .. "@" .. e.at .. ":" .. EncodeMap(e.items) end
    return table.concat(parts, "/")
end

-- nil on any malformed entry, as ParseMap.
local function ParseOutbox(s)
    local list = {}
    if not s or s == "" then return list end
    for entry in s:gmatch("[^/]+") do
        local to, at, items = entry:match("^([%w%-]+)@(%d+):(.*)$")
        items = items and ParseMap(items)
        if not to or not items or not next(items) then return nil end
        list[#list + 1] = { to = to, at = tonumber(at), items = items }
    end
    return list
end

local function SerializePlayer(guid, sinceTS)
    local db = AltStableWarbandDB[guid]
    if not db then return "" end
    local stamp = db.stamp or 0
    -- Strict "<": the core delta includes a char at lastUpdate >= sinceTS
    -- (resend-on-equality is idempotent), so skipping at equality would drop a
    -- same-second change permanently once the watermark reaches it.
    if sinceTS and sinceTS > 0 and stamp < sinceTS then return "" end
    local blob = BLOB_VERSION
        .. "|s=" .. stamp
        .. "|kt=" .. (db.bankStamp or 0)
        .. "|bt=" .. (db.bagsStamp or 0)
        .. "|b=" .. EncodeMap(db.bags)
        .. "|k=" .. EncodeMap(db.bank)
    if MailOn() then
        blob = blob
            .. "|mt=" .. (db.mailStamp or 0)
            .. "|mm=" .. (db.mailMore or 0)
            .. "|m=" .. EncodeMap(db.mail)
            .. "|ot=" .. (db.outboxStamp or 0)
            .. "|o=" .. EncodeOutbox(db.outbox)
        local mv = VariantsOf(db, "mail")
        if mv then blob = blob .. "|mv=" .. EncodeMap(mv) end
    end
    local bv, kv = VariantsOf(db, "bags"), VariantsOf(db, "bank")
    if bv then blob = blob .. "|bv=" .. EncodeMap(bv) end
    if kv then blob = blob .. "|kv=" .. EncodeMap(kv) end
    if db.ahStamp then
        blob = blob .. "|at=" .. db.ahStamp .. "|a=" .. Auctions.Encode(db.ah)
    end
    return blob
end

local function DeserializePlayer(guid, blob)
    if not guid or not blob or blob == "" then return end
    local ver, rest = blob:match("^(v%d+)|(.+)$")
    if ver ~= BLOB_VERSION then return end   -- unknown version: ignore, don't wipe

    local incomingStamp = tonumber(rest:match("s=(%d+)"))
    if not incomingStamp then return end
    -- Stale-reject, per section: never let an older relayed record roll back
    -- fresher local inventory, and never let one section's age decide
    -- another's (Codex review of #438: held bags at 130 must not keep out a
    -- bank read at 100 when the bank held is from 60). Equality is NOT stale:
    -- stamps come from time(), so two item moves in the same second produce
    -- different maps under one stamp, and the core deliberately re-sends
    -- records at the watermark. So a same-stamp section is applied when its
    -- contents differ (idempotent when they don't), and only an older one is
    -- kept out.
    local existing = AltStableWarbandDB[guid]

    -- The fields must be PRESENT, not merely parseable: ParseMap(nil) is an
    -- empty map, so a truncated blob would silently blank the peer's inventory.
    local bagsStr, bankStr = rest:match("b=([^|]*)"), rest:match("k=([^|]*)")
    if not bagsStr or not bankStr then return end
    local bags, bank = ParseMap(bagsStr), ParseMap(bankStr)
    if not bags or not bank then return end   -- malformed: keep existing good data

    -- The bags, by their own stamp (bt=), else by the overall one: the newest
    -- of the sender's sections, so no older than its bags (declared, for an
    -- older sender: one whose bank or mail is newer than its bags dates its
    -- bags by them). bt= matters because a bank visit's confirming read moves
    -- the overall stamp while the bags are still a cached map (Codex review of
    -- #438). Held bags newer than that stay.
    -- bt=0 is a current sender saying its bags were never read (a fresh or
    -- reset store whose bank was read first): unknown age, like kt=0, so it
    -- never replaces held bags that say anything (Codex review of #438). Only a
    -- blob with no bt= at all (an older sender) falls back to s=.
    local bt = tonumber(("|" .. rest .. "|"):match("|bt=(%d+)|"))
    local bagsStamp = bt or incomingStamp
    local heldMap = existing and existing.bags
    local heldBags = existing and (existing.bagsStamp or existing.stamp) or 0
    if heldMap and ((bagsStamp > 0 and heldBags > bagsStamp)
                    or (bagsStamp == 0 and (heldBags > 0 or next(heldMap)))) then
        bags, bagsStamp = heldMap, heldBags
    end

    -- The bank's own stamp, the whole pipe-delimited field: "xkt=123" or
    -- "kt=123junk" is no stamp. Absent, the bank's age is unknown (0), never
    -- the overall stamp: newer bags must not date a bank of unknown age (#420).
    local kt = tonumber(("|" .. rest .. "|"):match("|kt=(%d+)|"))
    local bankStamp = kt or 0

    -- The bank is kept when a dated one is held and the incoming one is older,
    -- of unknown age (no kt=), or never read (kt=0: the owner has not read this
    -- bank since its data began; a bank read as empty carries its scan time).
    -- The overall stamp moves with the bags, so it says nothing about the bank:
    -- a second PC holding an older bank snapshot scans new bags and sends its
    -- old bank under a newer stamp (#420). Without the kt=0 case, a data reset
    -- on the owning account erased the bank everywhere until its next bank
    -- visit (docs/AUDIT.md, B1). An equal kt with another map is taken: two
    -- moves in one second (B2, declared).
    -- A bank of unknown age (0) is no evidence at all, so it never replaces a
    -- held bank that says anything: a dated one, or an undated one with items
    -- in it (Codex review of #438: a delayed never-read blob emptied one).
    local held = existing and existing.bank
    local heldStamp = existing and existing.bankStamp or 0
    if held and ((heldStamp > 0 and bankStamp < heldStamp) or (bankStamp == 0 and (heldStamp > 0 or next(held)))) then
        bank, bankStamp = held, heldStamp
    end

    -- Mail (#312) and the outbox, each by its own stamp. Absent (an older
    -- client, a relay through one, or the sender's mail switched off), never
    -- read (0), older than what is held, or malformed: what is held stays.
    local mail, mailStamp, mailMore = existing and existing.mail, existing and existing.mailStamp,
                                      existing and existing.mailMore
    local mt, mailStr = tonumber(rest:match("|mt=(%d+)")), rest:match("|m=([^|]*)")
    local mailTaken = false
    if mt and mt > 0 and mailStr and mt >= (mailStamp or 0) then
        local m = ParseMap(mailStr)
        if m then mail, mailStamp, mailMore, mailTaken = m, mt, tonumber(rest:match("|mm=(%d+)")) or 0, true end
    end
    local outbox, outboxStamp = existing and existing.outbox, existing and existing.outboxStamp
    local ot, outStr = tonumber(rest:match("|ot=(%d+)")), rest:match("|o=([^|]*)")
    if ot and ot > 0 and outStr and ot >= (outboxStamp or 0) then
        local o = ParseOutbox(outStr)
        if o then outbox, outboxStamp = (#o > 0) and o or nil, ot end
    end

    -- Each section's suffixed copies (#578) follow its map's decision above:
    --   * the held map kept: the held detail stays;
    --   * the incoming map taken, with its field: that detail ("" is none);
    --   * taken without the field (an older sender, or a relay through one):
    --     the held detail stays only when the stamp and the map are the held
    --     ones - our own record come back unchanged. Anything else is unknown.
    -- The same-second case (an older client swapping a suffix at an equal stamp
    -- and equal counts) can't be told apart; keeping the held detail is the
    -- declared tie-breaker (Codex, plan round 2).
    local wrapped = "|" .. rest .. "|"
    local FIELD = { bags = "bv", bank = "kv", mail = "mv" }
    local function Detail(section, kept, map, stamp, heldStamp)
        local held = existing and VariantsOf(existing, section)
        if kept then return held end
        local s = wrapped:match("|" .. FIELD[section] .. "=([^|]*)|")
        if s ~= nil then return ParseVariants(s, map) end
        if existing and (heldStamp or 0) == (stamp or 0) and mapsEqual(existing[section], map) then return held end
        return nil
    end
    local bagsV = Detail("bags", existing ~= nil and bags == existing.bags, bags, bagsStamp,
                         existing and (existing.bagsStamp or existing.stamp))
    local bankV = Detail("bank", existing ~= nil and bank == existing.bank, bank, bankStamp,
                         existing and existing.bankStamp)
    local mailV = Detail("mail", not mailTaken, mail, mailStamp, existing and existing.mailStamp)

    -- The auctions (#505), by their own whole-field stamp, as the outbox.
    local ah, ahStamp = existing and existing.ah, existing and existing.ahStamp
    local ahTaken = false
    local at, aStr = tonumber(wrapped:match("|at=(%d+)|")), wrapped:match("|a=([^|]*)|")
    if at and at > 0 and aStr and at >= (ahStamp or 0) then
        local a = Auctions.Parse(aStr)
        if a then ah, ahStamp, ahTaken = (#a > 0) and a or nil, at, true end
    end

    -- Nothing new: a full response re-sends every character, and the sheet is
    -- redrawn per character while the panel is open - each redraw rebuilds the
    -- whole aggregate, its buckets and its rows. Compare what we would store,
    -- not just the stamp, so an unchanged record costs nothing.
    local function sameDetail(section, v)
        local held = VariantsOf(existing, section)
        if held == nil or v == nil then return held == v end
        return mapsEqual(held, v)
    end
    if existing and (existing.bagsStamp or existing.stamp or 0) == bagsStamp
       and (existing.bankStamp or 0) == bankStamp
       and mapsEqual(existing.bags, bags) and mapsEqual(existing.bank, bank)
       and existing.mailStamp == mailStamp and existing.mailMore == mailMore
       and mapsEqual(existing.mail, mail)
       and existing.outboxStamp == outboxStamp and EncodeOutbox(existing.outbox) == EncodeOutbox(outbox)
       and sameDetail("bags", bagsV) and sameDetail("bank", bankV) and sameDetail("mail", mailV)
       and existing.ahStamp == ahStamp and Auctions.Encode(existing.ah) == Auctions.Encode(ah) then
        return
    end

    -- A section with a newer stamp than held: what the core marks for the
    -- deltas it sends (#422). Not an equal-stamp swap of contents: two peers
    -- holding different maps under one stamp would mark each other for good.
    local function newer(stamp, heldStamp) return (stamp or 0) > (heldStamp or 0) end
    local advanced = not existing
        or newer(bagsStamp, existing.bagsStamp or existing.stamp)
        or newer(bankStamp, existing.bankStamp)
        or newer(mailStamp, existing.mailStamp)
        or newer(outboxStamp, existing.outboxStamp)
        or newer(ahStamp, existing.ahStamp)

    local db = GetDB(guid)
    db.ah, db.ahStamp = ah, ahStamp
    -- Taken from the blob: the open views wait for its ends. Not by comparing
    -- with `existing`: GetDB hands back that very table (Codex review of #651).
    if ahTaken then Auctions.ArmExpiry() end
    db.bags = bags
    db.bank = bank
    db.bagsStamp = bagsStamp
    db.bankStamp = bankStamp
    db.mail, db.mailStamp, db.mailMore = mail, mailStamp, mailMore
    db.outbox, db.outboxStamp = outbox, outboxStamp
    -- After the maps and stamps: the detail is kept against them.
    SetVariants(db, "bags", bagsV)
    SetVariants(db, "bank", bankV)
    SetVariants(db, "mail", mailV)
    Restamp(db)
    if AT_WB.isActive and AT_WB.RequestRefresh then AT_WB.RequestRefresh() end
    return advanced
end

------------------------------------------------------------
-- Read model for the grid: merge every character's bags+bank by itemID.
--   agg[itemID] = { total, holders = { {name,class,realm,bags,bank,bankStamp} } }
------------------------------------------------------------

-- The core's /alts cleanup wipes AltStableDB down to this character and resets
-- the peer watermarks so everything is re-pulled in full. Our records are keyed
-- by the same guids, and the stale-reject guard below would refuse the re-pull
-- (the peers' stamps have not moved), so they have to go at the same time.
-- This and OnForget are the only deletes: an orphan (a guid no character
-- record mentions) is invisible in the UI and stays, because the login used to
-- prune them and that made a lost AltStable.lua take every bank snapshot with
-- it (docs/AUDIT.md, A4).
local function CleanupWarbandDB(keepGuid)
    for guid in pairs(AltStableWarbandDB) do
        if guid ~= keepGuid then AltStableWarbandDB[guid] = nil end
    end
end

-- Where the player is now, for "current ruleset" (#412): the core's one path
-- (AltStable.CurrentRuleset: the game's rules, the realm, then this
-- character's own record), as a record RulesetOf reads.
local function Here()
    return { ruleset = AltStable.CurrentRuleset and AltStable.CurrentRuleset() }
end

-- filter (optional, #153):
--   only       = guid    one character (Personal), hidden or not
--   ruleset    = "PvP"   characters whose realm is on that ruleset
--   faction    = "Horde" characters of that faction (#461)
--   skipHidden = true    leave hidden characters out, as the sheet's totals do,
--                        and another ruleset's with "Show only this ruleset's
--                        characters" on (#680), whatever `ruleset` says
-- No filter is every character - the tooltips' and the tests' view.
local function Included(guid, c, filter)
    if not filter then return true end
    if filter.personal or filter.only then return filter.only ~= nil and guid == filter.only end
    if filter.skipHidden and AltStable.IsCharacterLeftOut and AltStable.IsCharacterLeftOut(guid) then
        return false
    end
    if filter.ruleset and AltStableWarbandModel.RulesetOf(c) ~= filter.ruleset then
        return false
    end
    -- Only a recorded Alliance or Horde is left out for being the other side;
    -- a faction not recorded ("", "Unknown", nil) stays, as in the tooltip's
    -- filter: no claim from nothing.
    local f = c.faction
    if filter.faction and (f == "Alliance" or f == "Horde") and f ~= filter.faction then
        return false
    end
    return true
end

-- One character's counts by cell: { [itemID or key] = { id, key, bags, bank,
-- mail } }. A suffixed copy is its own cell by key (#578); the plain copies are
-- each section's ID count less that section's variants, so a holder's counts
-- are right in each cell. Mail is its last inbox read plus what is on its way
-- to it (`incoming`, by ID only: the outbox carries no detail), both only
-- while the mail setting is on. Auctions (#505) by ID only too: on sale in
-- `ah`, a confirmed cancel on its way in `mail`.
local function PerItem(guid, wb, incoming, mailOn, now)
    local per = {}
    local function add(k, id, section, n)
        if n <= 0 then return end
        local p = per[k]
        if not p then
            p = { id = id, key = type(k) == "string" and k or nil, bags = 0, bank = 0, mail = 0, ah = 0 }
            per[k] = p
        end
        p[section] = p[section] + n
    end
    local function addSection(section, map, extra)
        local inVariants = {}
        for key, n in pairs((wb and type(map) == "table" and VariantsOf(wb, section)) or {}) do
            local id = KeyID(key)
            add(key, id, section, n)
            inVariants[id] = (inVariants[id] or 0) + n
        end
        if type(map) == "table" then
            for id, n in pairs(map) do add(id, id, section, n - (inVariants[id] or 0)) end
        end
        for id, n in pairs(extra or {}) do add(id, id, section, n) end
    end
    if wb then addSection("bags", wb.bags); addSection("bank", wb.bank) end
    local onSale, back = Auctions.Maps(wb, now or time())
    if mailOn then
        local extra = incoming[guid]
        if back then
            extra = {}
            for id, n in pairs(incoming[guid] or {}) do extra[id] = n end
            for id, n in pairs(back) do extra[id] = (extra[id] or 0) + n end
        end
        addSection("mail", wb and wb.mail, extra)
    end
    for id, n in pairs(onSale or {}) do add(id, id, "ah", n) end
    return per
end

local function gather(filter)
    AltStableDB = AltStableDB or {}
    local mailOn = MailOn()
    local incoming = mailOn and Incoming() or {}
    local agg, now = {}, time()
    for guid, c in pairs(AltStableDB) do
        if type(c) == "table" and c.name and Included(guid, c, filter) then
            local wb = AltStableWarbandDB[guid]
            if type(wb) ~= "table" then wb = nil end
            for k, v in pairs(PerItem(guid, wb, incoming, mailOn, now)) do
                local a = agg[k]
                if not a then a = { id = v.id, key = v.key, total = 0, holders = {} }; agg[k] = a end
                a.total = a.total + v.bags + v.bank + v.mail + v.ah
                a.holders[#a.holders + 1] = {
                    name = c.name, class = c.class, realm = c.realm,
                    bags = v.bags, bank = v.bank, bankStamp = wb and wb.bankStamp,
                    mail = v.mail, mailStamp = wb and wb.mailStamp, mailMore = wb and wb.mailMore,
                    ah = v.ah, ahStamp = wb and wb.ahStamp,
                }
            end
        end
    end
    return agg
end

------------------------------------------------------------
-- Display (#153) - a retail Warband Bank, read-only. User tabs on a rail at
-- the right; one tab at a time (Single) or three side by side (Combined); the
-- logged-in character (Personal) or everyone on a ruleset (Warband). The model
-- - categories, rulesets, which tabs claim what, which are on screen - is in
-- WarbandTabs.lua; this is frames.
--
-- Cells stay DIRECT children of the panel and scrolling stays virtual: a real
-- ScrollFrame swallowed the cells' hover. Combined shares one row offset over
-- its columns, ranged by the longest.
------------------------------------------------------------

local M = AltStableWarbandModel

local PAD       = 12
local ICON      = 34
local STRIDE    = 40     -- icon + gutter
local HEAD_H    = 40     -- the toolbar: views, filters, search (#534)
local TABTITLE_H = 28    -- a tab's name above its grid
local FOOT_H    = 34     -- Personal / Warband and the status line
local RAIL_W    = 58     -- the tab bar at the right
local RAIL_BTN  = 40
local SCROLL_W  = 14
local COL_GAP   = 18     -- between Combined's columns
local ROW_TOP   = HEAD_H + TABTITLE_H   -- first grid row, from the panel's top
local ARROW_W   = 26    -- Combined's paging arrows get their own margin
-- The room the tab asks the window for: the toolbar's controls side by side
-- (~640) plus the rail, and the Configure dialog's height. Inherited from a
-- narrow or short section, the ruleset control ran off the window and the
-- dialog's last icon rows past its own Save (Codex review of #154).
-- With the faction menu and the reset (#461) the closed row is ~714 wide: 740.
-- One toolbar row since #534: the views (164), the filters with the reset
-- (364), the search (160), 16 and 12 between them and 12 each side make 740,
-- so the floor (and the bank drawer's, in Drawers.lua) stays.
local MIN_PANEL_W, MIN_PANEL_H = 740, 470

local panel, emptyFS, searchBox, statusFS
AT_WB.scrollRow = 0
AT_WB.tabBtns, AT_WB.colHeads = {}, {}

local function fmtCount(n)
    if n >= 1000 then return string.format("%.1fk", n / 1000) end
    return tostring(n)
end

local GetItemInfo        = AltStable.API.GetItemInfo
local GetItemInfoInstant = AltStable.API.GetItemInfoInstant
local GetItemIconByID    = AltStable.API.GetItemIconByID

local function RequestMeta(id)
    if requestedIDs[id] then return end
    requestedIDs[id] = true
    if GetItemInfo then GetItemInfo(id) end   -- schedules the async cache load
end


-- Sum one itemID across every tracked character's bags, bank and mail (for the
-- global item-tooltip hook). Returns total + a holders list shaped like
-- gather()'s. Unfiltered on purpose: a tooltip on an item anywhere in the game
-- answers "who has this", whatever the Warband tab happens to be showing. The
-- guid and bankStale ride along for the Professions plugin's reagent counts
-- (#268), which leaves hidden alts out, says when a bank count is old, and
-- counts bags + bank only: an item in the mail can't be crafted with.
--
-- Third, `unseen` (#423): our own characters (scanned here, or our other
-- account's) whose bags were never read or whose bank was never visited, so
-- "nobody has it" can't be said for them. By the section stamps, not the
-- maps: a synced bt=0 or kt=0 is an empty map dated 0, and the overall stamp
-- dates the bags only beside a bags map, as the decoder reads it.
local function CountItem(itemID)
    local total, holders, now, unseen = 0, {}, time(), {}
    local mailOn = MailOn()
    local incoming = mailOn and Incoming() or {}
    for guid, c in pairs(AltStableDB or {}) do
        if type(c) == "table" and c.name then
            local wb = AltStableWarbandDB[guid]
            if type(wb) ~= "table" then wb = nil end
            local bags = (wb and wb.bags and wb.bags[itemID]) or 0
            local bank = (wb and wb.bank and wb.bank[itemID]) or 0
            local mail = 0
            local onSale, back = Auctions.Maps(wb, now)
            if mailOn then
                mail = ((wb and wb.mail and wb.mail[itemID]) or 0)
                     + ((incoming[guid] and incoming[guid][itemID]) or 0)
                     + ((back and back[itemID]) or 0)
            end
            local ah = (onSale and onSale[itemID]) or 0
            if c.scannedHere or c.provKind == "own-account" then
                local bagsSeen = wb and type(wb.bags) == "table" and (tonumber(wb.bagsStamp or wb.stamp) or 0) > 0
                local bankSeen = wb and (tonumber(wb.bankStamp) or 0) > 0
                if not (bagsSeen and bankSeen) then unseen[#unseen + 1] = guid end
            end
            if bags + bank + mail + ah > 0 then
                total = total + bags + bank + mail + ah
                holders[#holders + 1] = {
                    guid = guid, name = c.name, class = c.class, realm = c.realm,
                    bags = bags, bank = bank, bankStamp = wb and wb.bankStamp,
                    bankStale = bank > 0 and wb.bankStamp ~= nil and (now - wb.bankStamp) > BANK_STALE,
                    mail = mail, mailStamp = wb and wb.mailStamp, mailMore = wb and wb.mailMore,
                    ah = ah, ahStamp = wb and wb.ahStamp,
                }
            end
        end
    end
    return total, holders, unseen
end
AT_WB.CountItem = CountItem

-- What a character holds, for the core's Bags tooltip (#346): the stored maps,
-- { [itemID] = count }, read-only. The mail only while the mail option is on,
-- and with what our own characters sent it since its last mailbox visit, as
-- CountItem counts it - also for a character with no inventory recorded yet.
-- `ah` (#505): what it has on the auction house; a confirmed cancel is mail.
local function ItemMapsFor(guid)
    if not guid then return nil end
    local wb = AltStableWarbandDB[guid]
    if type(wb) ~= "table" then wb = nil end
    local mailOn = MailOn()
    local onSale, back = Auctions.Maps(wb, time())
    local mail
    if mailOn then
        local incoming = Incoming()[guid]
        if (wb and wb.mail) or incoming or back then
            mail = {}
            for id, n in pairs(wb and wb.mail or {}) do mail[id] = n end
            for id, n in pairs(incoming or {}) do mail[id] = (mail[id] or 0) + n end
            for id, n in pairs(back or {}) do mail[id] = (mail[id] or 0) + n end
        end
    end
    if not wb and not mail then return nil end
    return { bags = wb and wb.bags, bank = wb and wb.bank, mail = mail, ah = onSale }
end

-- The counts block, the core's (AltStable.AppendItemCounts), shared with the
-- Options preview. Kept by this name for the tests' seam.
local function AppendBreakdown(tt, total, holders, split, now)
    return AltStable.AppendItemCounts(tt, total, holders, split, now)
end

-- One item's breakdown, as the item tooltips' layout asks (#403): every
-- character, grouped by whether they match.
local function ItemBreakdown(tt, id)
    local total, holders = CountItem(id)
    if total <= 0 then return end
    AltStable.AppendItemCountsFor(tt, total, holders)
end

-- A Warband cell's breakdown: the characters the tab shows and nobody else
-- (#579, the owner, 2026-11-28), so the hover and the cell agree. The tab's
-- filters already chose who, so it's one list, in the item tooltips' sort
-- order. Before, a cell followed the item tooltips' layout (#407), and since
-- those layouts (#410) always list or summarize the other characters, a
-- filtered tab's hover still named everyone. The items with no counts and the
-- global opt-in don't apply here: hovering a cell is asking.
--
-- What a cell's tooltip says (#579): its holders and their counts, in a fixed
-- order, and the warnings under them. The warnings, not the stamps, and once
-- for the whole list as the tooltip prints them: a bank confirmed again (a new
-- stamp, the same items) says the same thing (Codex reviews of #580). The
-- rules are AppendItemCounts' NoteFreshness (Core.lua), at `now`.
local function HoverText(e, now)
    local stale = AltStable.ITEM_STALE_AFTER or 7 * 86400
    now = now or time()
    local function old(n, stamp) return (n or 0) > 0 and stamp ~= nil and (now - stamp) > stale end
    local parts, bankOld, mailOld, ahOld = {}, false, false, false
    local mailMore = (e.holders and e.holders.mailMore) or false   -- a limited tab's (#749)
    for _, h in ipairs(e.holders or {}) do
        parts[#parts + 1] = table.concat({ tostring(h.name), tostring(h.realm), h.bags or 0,
                                           h.bank or 0, h.mail or 0, h.ah or 0 }, ",")
        bankOld = bankOld or old(h.bank, h.bankStamp)
        mailOld = mailOld or old(h.mail, h.mailStamp)
        mailMore = mailMore or (h.mailMore or 0) > 0
        ahOld = ahOld or old(h.ah, h.ahStamp)
    end
    table.sort(parts)
    return table.concat({ e.total or 0, tostring(bankOld), tostring(mailOld), tostring(mailMore),
                          tostring(ahOld), table.concat(parts, ";") }, "|")
end

-- Each render (the post-call re-fires on every one) records what it said, so
-- a refresh compares against the tooltip as drawn: a snapshot that turned old
-- since is a new warning to show (Codex review of #580).
local function CellBreakdown(tt, e)
    -- One clock read for the text and its key, so a snapshot can't turn old
    -- between the two (Codex review of #580).
    local now = time()
    AppendBreakdown(tt, e.total, e.holders, nil, now)
    AT_WB.hoverShown = HoverText(e, now)
    -- What a click does (#584): here, in the post-call, so a re-render (the
    -- item's info arriving) draws it again under the counts.
    AltStable.Items.AddHint(tt)
    if tt.Show then tt:Show() end
end

-- A tooltip re-renders itself from the item link when the async item info
-- arrives (and for uncached remote-alt items), wiping anything appended after
-- SetHyperlink — so the breakdown is appended from a post-call that re-fires on
-- every render. Installed once at bootstrap so it also enriches item tooltips
-- everywhere (bags, bank, merchant, links), gated by the warbandItemTooltips
-- setting. hoverEntry routes our own panel cells to their precomputed aggregate.
--
-- GameTooltip:HookScript("OnTooltipSetItem", ...) is gone on Forever: the script
-- type no longer exists and the call THROWS, which used to abort this plugin's
-- registration entirely (#10). TooltipDataProcessor is the replacement, and the
-- item id arrives in the data payload rather than through tt:GetItem().
-- AT_WB._ttHooked: true once installed, nil when this client has no
-- TooltipDataProcessor (CellOnEnter appends the breakdown itself then).
local function EnsureTooltipHook()
    if AT_WB._ttHooked then return end
    -- The post-call and the item lookup are the core's (Core.lua), shared with
    -- the Professions plugin. Without TooltipDataProcessor nothing is hooked;
    -- the panel still works.
    local hooked = AltStable.HookItemTooltip and AltStable.HookItemTooltip(function(tt, id)
        -- Our own panel cell, and only for the item it holds: comparison
        -- tooltips (Shift, or alwaysCompareItems) render the EQUIPPED items
        -- through this same post-call, and would otherwise be labelled with the
        -- hovered item's holders - bypassing the opt-in below as well.
        -- The cell's own tooltip only: a comparison tooltip of the same base
        -- item (another suffix, worn) would get the wrong suffix's holders
        -- (#578, Codex on the plan).
        local e = AT_WB.hoverEntry
        if e and id == e.id and tt == rawget(_G, "GameTooltip") then CellBreakdown(tt, e); return end
        if e then return end
        -- Global enrichment: on unless the player turned it off, or (never
        -- having chosen) another addon already shows counts (#304, Core.lua);
        -- and only while Shift is held, when asked (#493).
        if not (AltStable.ItemTooltipCountsNow and AltStable.ItemTooltipCountsNow()) then return end
        -- Items the player left out, and only the characters they asked for (#403).
        if id and not (AltStable.TooltipIgnored and AltStable.TooltipIgnored(id)) then
            ItemBreakdown(tt, id)
        end
    end)
    if hooked then AT_WB._ttHooked = true end
end

-- The cell's item as every item view hands it over (ItemActions.lua, #584): a
-- suffixed copy by its own item string (#578), so its tooltip, link and menu
-- are the suffix's. Kept on the entry; a refresh builds new entries.
local function SpecOf(e)
    e._spec = e._spec or { itemString = e.itemString, id = e.id, name = e.name }
    return e._spec
end

local function CellOnEnter(self)
    local e = self.entry
    if not e then return end      -- an empty slot
    AT_WB.hoverEntry = e
    AT_WB.hoverCell = self
    AT_WB.hoverFallback, AT_WB.hoverShown = nil, nil
    -- The item's tooltip (pcalled there: a finicky string never aborts the
    -- hover); the post-call then appends the breakdown, and the hint after it
    -- (CellBreakdown), so a re-render keeps both.
    local ok = AltStable.Items.Tooltip(self, SpecOf(e))
    if ok and AT_WB._ttHooked == nil then
        -- No TooltipDataProcessor on this client, so nothing appends for us:
        -- add the breakdown here, where the grid's whole point lives.
        CellBreakdown(GameTooltip, e)
        return
    end
    if not ok then
        -- Fallback: no item tooltip available (uncached, no data yet) — show a
        -- quality-coloured name header and the breakdown directly.
        GameTooltip:ClearLines()
        local r, g, b = 1, 1, 1
        local qc = e.quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.quality]
        if qc then r, g, b = qc.r, qc.g, qc.b end
        GameTooltip:AddLine(e.name or ("Item " .. e.id), r, g, b)
        CellBreakdown(GameTooltip, e)
        -- Drawn again when the item's info arrives (ReconcileHover, #578).
        AT_WB.hoverFallback = true
    end
end

local function CellOnLeave()
    AT_WB.hoverEntry, AT_WB.hoverCell, AT_WB.hoverFallback, AT_WB.hoverShown = nil, nil, nil, nil
    GameTooltip:Hide()
end

-- Every item's clicks (ItemActions.lua, #584; Shift-click since #556): Shift
-- links it in chat (the copy line with the UI hidden), Ctrl opens the dressing
-- room, the right button the menu. A suffixed copy's link is the client's own
-- for its item string (#578), with its suffix; an enchant isn't kept, so an
-- enchanted item links without it. An item not cached yet has no link: it is
-- asked for, and the popup says so. Never a made-up link string, and never the
-- base item's for a suffixed copy (Codex on the plan).
local function CellOnClick(self, button)
    local e = self.entry
    if not e then return end      -- an empty slot
    AltStable.Items.Click(self, button, SpecOf(e))
end

local function ClearHover()
    if AT_WB.hoverEntry then
        AT_WB.hoverEntry, AT_WB.hoverCell, AT_WB.hoverFallback, AT_WB.hoverShown = nil, nil, nil, nil
        if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
    end
end

-- After a layout: the tooltip stays while the cell under the mouse still holds
-- the same item (its entry refreshed), and goes the moment it holds another or
-- nothing. Clearing unconditionally closed it under a resting mouse on every
-- refresh - item info arriving 0.2 s after the hover, a bag update, a sync
-- (review of #154). The same item is the same id and the same suffix (#578).
local function ReconcileHover()
    local e, cell = AT_WB.hoverEntry, AT_WB.hoverCell
    if not e then return end
    local now = cell and cell:IsShown() and cell.entry
    if now and now.id == e.id and now.key == e.key then
        AT_WB.hoverEntry = now
        -- The tooltip is the cell's own holders, counts and warnings (#579):
        -- when they'd say something other than the tooltip as drawn, draw it
        -- again for the same item (#407 review), and only then, so a resting
        -- mouse doesn't flicker on every refresh. A fallback drawn before the
        -- item's info arrived is drawn again too (#578).
        if AT_WB.hoverFallback or HoverText(now) ~= AT_WB.hoverShown then CellOnEnter(cell) end
    else
        ClearHover()
    end
end

-- Shown only when there is something to scroll to, and kept in step with the
-- wheel. _syncing stops the value we set here from re-entering Layout.
function AT_WB.UpdateScrollBar(maxStart, start)
    local scrollBar = AT_WB.scrollBar
    if not scrollBar then return end
    if (maxStart or 0) <= 0 then scrollBar:Hide(); return end
    scrollBar._syncing = true
    scrollBar:SetMinMaxValues(0, maxStart)
    scrollBar:SetValue(start or 0)
    scrollBar._syncing = false
    scrollBar:Show()
end

local function hideFrom(pool, from)
    for k = from, #pool do if pool[k] then pool[k]:Hide() end end
end

-- How much of the grid fits, and where the window starts. Whole rows only:
-- cells are laid out on a fixed stride, so a partial row at the bottom would be
-- a clipped row rather than a scrolled one. The grid sits between the tab
-- titles and the Personal/Warband bar. Returns visible rows, the highest
-- first-row index, and the requested start clamped into range.
local function ScrollBounds(rowCount, panelHeight, requested)
    local ph = (panelHeight and panelHeight >= 50) and panelHeight or 400
    local visible = math.max(1, math.floor((ph - ROW_TOP - FOOT_H - PAD) / STRIDE))
    local maxStart = math.max(0, (rowCount or 0) - visible)
    local start = math.max(0, math.min(requested or 0, maxStart))
    return visible, maxStart, start
end
AT_WB.ScrollBounds = ScrollBounds

local function getCell(i)
    local cell = AT_WB.cells[i]
    if not cell then
        cell = CreateFrame("Button", nil, panel, "BackdropTemplate")
        cell:SetSize(ICON, ICON)
        cell:EnableMouse(true)
        cell:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        cell.icon = cell:CreateTexture(nil, "ARTWORK")
        cell.icon:SetPoint("TOPLEFT", 1, -1)
        cell.icon:SetPoint("BOTTOMRIGHT", -1, 1)
        cell.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        cell.count = cell:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        cell.count:SetPoint("BOTTOMRIGHT", -1, 1)
        cell:SetScript("OnEnter", CellOnEnter)
        cell:SetScript("OnLeave", CellOnLeave)
        -- A Button fires OnClick for the left button only, unless asked.
        cell:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        cell:SetScript("OnClick", CellOnClick)
        AT_WB.cells[i] = cell
    end
    return cell
end

-- One cell, holding an item or (entry nil) an empty slot. An empty slot clears
-- everything an item left on it: the hover, the count and the search name.
local function FillCell(cell, e)
    cell.entry = e
    if e then
        cell.icon:SetTexture(e.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
        cell.icon:SetDesaturated(false)
        cell.count:SetText(e.total > 1 and fmtCount(e.total) or "")
        local qc = e.quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.quality]
        if qc then cell:SetBackdropBorderColor(qc.r, qc.g, qc.b, 1)
        else cell:SetBackdropBorderColor(0.3, 0.3, 0.3, 1) end
        cell.itemName = e.name
        cell:SetAlpha(1)
        -- The item the search opened this view on (#503), lit wherever its
        -- cell lands: cells are pooled, so it is painted when one is filled.
        local lit = AT_WB.focus ~= nil and e.id == AT_WB.focus.itemID
        if lit and not cell.lit then
            cell.lit = cell:CreateTexture(nil, "OVERLAY")
            cell.lit:SetPoint("TOPLEFT", -3, 3)
            cell.lit:SetPoint("BOTTOMRIGHT", 3, -3)
            cell.lit:SetTexture("Interface\\Buttons\\CheckButtonHilight")
            cell.lit:SetBlendMode("ADD")
        end
        if cell.lit then cell.lit:SetShown(lit) end
    else
        if cell.lit then cell.lit:Hide() end
        -- A quiet box, not slot art: these are filters, not storage, and the
        -- textured slots outweighed the items (review, 2026-10-03).
        cell.icon:SetTexture(nil)
        cell.count:SetText("")
        cell:SetBackdropBorderColor(1, 1, 1, 0.07)
        cell.itemName = nil
        cell:SetAlpha(1)        -- faint by its border, not its alpha
    end
end

------------------------------------------------------------
-- The read model, filtered
------------------------------------------------------------

local function Cfg(key, default)
    local v = AltStableConfig and AltStableConfig[key]
    if v == nil then return default end
    return v
end

-- Tabs from config, seeded with the defaults the first time - for an existing
-- profile as well as a new one - and never overwritten once there.
local function Tabs()
    local tabs = AltStableConfig and AltStableConfig.warbandTabs
    if type(tabs) ~= "table" or #tabs == 0 then
        tabs = M.DefaultTabs()
        AltStable.SetConfigValue("warbandTabs", tabs)
    end
    return tabs
end

local function Scope() return Cfg("warbandScope", "warband") end
local function View() return Cfg("warbandView", "single") end

-- The two filters' saved choices, normalized (#461): kept in AltStableConfig,
-- so they last between sessions; "current" by default.
local function RulesetChoice() return M.RulesetChoice(Cfg("warbandRuleset", "current")) end
local function FactionChoice() return M.FactionChoice(Cfg("warbandFaction", "current")) end
local function FiltersAtDefault() return RulesetChoice() == "current" and FactionChoice() == "current" end

-- The played character's faction tag, nil when unreadable.
local function MyFaction()
    local f = UnitFactionGroup and UnitFactionGroup("player")
    if f == "Alliance" or f == "Horde" then return f end
    return nil
end

-- Who the grid is about: Personal is the logged-in character alone, ruleset
-- ignored, hidden or not; Warband is every character not hidden (the sheet's
-- totals leave hidden ones out too) on the chosen ruleset.
local function CurrentFilter()
    -- The item search's one-character view (#503) overrides the saved scope
    -- and filters without changing them.
    if AT_WB.focus then return { only = AT_WB.focus.guid } end
    if Scope() == "personal" then
        -- `personal` is the flag, not the GUID: with no GUID yet this shows
        -- nobody, never everybody (review of #154).
        return { personal = true, only = UnitGUID and UnitGUID("player") }
    end
    return {
        ruleset = M.ResolveRuleset(RulesetChoice(), Here()),
        faction = M.ResolveFaction(FactionChoice(), MyFaction()),
        skipHidden = true,
    }
end

-- Every unique item, resolved to what the view needs. An item whose metadata
-- has not arrived sits in misc until GET_ITEM_INFO_RECEIVED refreshes it.
-- A suffixed copy (#578) is named by its own item string ("Scalping Tomahawk
-- of Healing"); until the client answers for it, by its base item, with the id
-- marked pending so the event still refreshes the tab even when the base name
-- was cached (Codex on the plan).
local function BuildEntries(agg)
    local list = {}
    for _, a in pairs(agg) do
        local id = a.id
        local icon, classID
        if GetItemInfoInstant then
            local _, _, _, _, ic, cid = GetItemInfoInstant(id)
            icon, classID = ic, cid
        end
        local itemString = a.key and VariantItemString(a.key) or nil
        local name, _, quality = nil, nil, nil
        if itemString and GetItemInfo then name, _, quality = GetItemInfo(itemString) end
        if itemString and not name then RequestMeta(id) end
        if not name and GetItemInfo then name, _, quality = GetItemInfo(id) end
        if not name then RequestMeta(id) end
        if not icon and GetItemIconByID then icon = GetItemIconByID(id) end
        list[#list + 1] = {
            id = id, key = a.key, itemString = itemString,
            total = a.total, holders = a.holders, icon = icon, name = name,
            quality = quality, classID = classID, cat = M.CategoryOf(classID),
        }
    end
    -- Grouped by kind inside a tab, then best first, then by name; the id and
    -- the suffix last, so two copies named alike never swap places.
    table.sort(list, function(x, y)
        local cx, cy = x.classID or 99, y.classID or 99
        if cx ~= cy then return cx < cy end
        local qx, qy = x.quality or -1, y.quality or -1
        if qx ~= qy then return qx > qy end
        local nx, ny = x.name or ("zzz" .. x.id), y.name or ("zzz" .. y.id)
        if nx ~= ny then return nx < ny end
        if x.id ~= y.id then return x.id < y.id end
        return (x.key or "") < (y.key or "")
    end)
    return list
end

local RULESET_LABEL = {
    current = "Current ruleset", all = "All rulesets",
    Normal = "Normal", PvP = "PvP", RP = "RP", RPPvP = "RP-PvP", Hardcore = "Hardcore",
}

local function RulesetText(setting)
    setting = setting or RulesetChoice()
    if setting == "current" then
        return "Current ruleset (" .. M.RulesetOf(Here()) .. ")"
    end
    return RULESET_LABEL[setting] or tostring(setting)
end

-- The faction button shows the side in effect (#461); its menu spells out
-- which choice that comes from.
local function FactionText(setting, inMenu)
    setting = setting or FactionChoice()
    if setting == "all" then return "Both factions" end
    if setting == "current" then
        local f = MyFaction()
        if not f then return "Current faction" end
        return inMenu and ("Current faction (" .. f .. ")") or f
    end
    return setting
end

------------------------------------------------------------
-- Small glass widgets
------------------------------------------------------------

local function Accent()
    if AltStable.GetAccentRGB then return AltStable.GetAccentRGB() end
    return 1, 0.82, 0
end

local function StyleButton(btn, active)
    local r, g, b = Accent()
    local glass = AltStable.SkinIsGlass and AltStable.SkinIsGlass()
    if active then
        btn:SetBackdropColor(r, g, b, glass and 0.18 or 0.25)
        btn:SetBackdropBorderColor(r, g, b, 1)
        if btn.label then btn.label:SetTextColor(r, g, b) end
    else
        if glass then
            btn:SetBackdropColor(1, 1, 1, btn._hover and 0.10 or 0.04)
            btn:SetBackdropBorderColor(1, 1, 1, 0.18)
        else
            -- The flat skin's own button fills (Theme.lua), not glass tints.
            local c = btn._hover and AltStable.C.BG_BTN_HOVER or AltStable.C.BG_BTN_ACTIVE
            btn:SetBackdropColor(c[1], c[2], c[3], c[4])
            btn:SetBackdropBorderColor(0, 0, 0, 1)
        end
        if btn.label then btn.label:SetTextColor(unpack(AltStable.C.TEXT_NORM)) end
    end
end

local function MakeButton(parent, w, h, text, onClick)
    local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
    btn:SetSize(w, h)
    btn:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    btn.label:SetPoint("CENTER")
    btn.label:SetText(text or "")
    if AltStable.SkinText then AltStable.SkinText(btn.label) end
    btn:SetScript("OnEnter", function(self) self._hover = true; StyleButton(self, self._active) end)
    btn:SetScript("OnLeave", function(self) self._hover = false; StyleButton(self, self._active) end)
    if onClick then btn:SetScript("OnClick", onClick) end
    StyleButton(btn, false)
    return btn
end

local function SetActive(btn, on)
    btn._active = on and true or false
    StyleButton(btn, btn._active)
end

-- Closes on a click anywhere else in the panel, and on Escape.
local function MakeCatcher(owner, onClose, dim)
    local c = CreateFrame("Button", nil, panel)
    c:SetAllPoints(panel)
    c:SetFrameStrata("FULLSCREEN_DIALOG")
    c:RegisterForClicks("AnyUp")
    c:SetScript("OnClick", onClose)
    if dim then
        -- The bank behind a dialog is dimmed, so it stops competing with it.
        local t = c:CreateTexture(nil, "BACKGROUND")
        t:SetAllPoints()
        t:SetColorTexture(0, 0, 0, dim)
        c.dim = t
    end
    c:Hide()
    return c
end

-- Escape closes it and is swallowed; every other key goes on to the game, so
-- an open menu never eats movement.
--
-- SetPropagateKeyboardInput is restricted in combat (HasRestrictions in the
-- API docs), so this follows CharacterMenu.lua exactly (review of #154): the
-- call is pcall'd and a failure RELEASES the keyboard - a caught error leaves
-- propagation where the last Escape put it, false, and W would be swallowed;
-- the keyboard is not grabbed in combat at all; and combat starting with the
-- frame open releases it before the first key.
local function CloseOnEscape(f, onClose)
    f:SetScript("OnKeyDown", function(self, key)
        local stop = (key == "ESCAPE")
        local handed = true
        if type(self.SetPropagateKeyboardInput) == "function" then
            handed = pcall(self.SetPropagateKeyboardInput, self, not stop)
        end
        if not handed and type(self.EnableKeyboard) == "function" then
            pcall(self.EnableKeyboard, self, false)
        end
        if stop then onClose() end
    end)
    f:RegisterEvent("PLAYER_REGEN_DISABLED")
    f:SetScript("OnEvent", function(self)
        if type(self.EnableKeyboard) == "function" then pcall(self.EnableKeyboard, self, false) end
    end)
end

-- On opening: take the keyboard only out of combat, and reset propagation, which
-- outlives the frame and was left false by the last Escape.
local function GrabKeyboard(f)
    if type(f.EnableKeyboard) ~= "function" then return end
    if InCombatLockdown and InCombatLockdown() then
        pcall(f.EnableKeyboard, f, false)
        return
    end
    f:EnableKeyboard(true)
    if type(f.SetPropagateKeyboardInput) == "function" then
        pcall(f.SetPropagateKeyboardInput, f, true)
    end
end

------------------------------------------------------------
-- The ruleset menu
------------------------------------------------------------

-- The ruleset and faction menus (#461: one helper for both). Each has its own
-- catcher, which covers the panel: with one menu open, a click on the other
-- button closes it, and a second click opens the other (two clicks, declared).
local rulesetBtn, factionBtn, resetBtn
local menus = {}   -- [name] = { frame = ..., catcher = ... }

local function CloseMenus()
    for _, m in pairs(menus) do
        m.frame:Hide()
        m.catcher:Hide()
    end
end

-- spec: name, setting (the config key), keys, choice() (the normalized saved
-- choice), label(key), anchor(frame) (the menu's point, set on every open).
local function OpenMenu(spec)
    if Scope() == "personal" then return end
    CloseMenus()
    local m = menus[spec.name]
    if not m then
        local catcher = MakeCatcher(panel, CloseMenus)
        local f = CreateFrame("Frame", nil, panel, "BackdropTemplate")
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        f:SetFrameLevel(catcher:GetFrameLevel() + 5)
        local g = AltStable.SkinWindow and AltStable.SkinWindow(f, "small")
        if g then
            -- The popup glass alone is see-through, and over the item icons the
            -- rows could not be read (in game, #461): the tooltip's backing,
            -- BACKGROUND -7, over the shadow (-8), under the tint (-6), masked
            -- to the glass's corners. See AltStable.TOOLTIP_BACKING.
            local b = f:CreateTexture(nil, "BACKGROUND", nil, -7)
            b:SetAllPoints(f)
            if g.mask and b.AddMaskTexture then b:AddMaskTexture(g.mask) end
            local c = AltStable.TOOLTIP_BACKING or { 0.04, 0.05, 0.07, 0.93 }
            b:SetColorTexture(c[1], c[2], c[3], c[4])
            f.backing = b
        else
            AltStable.ApplyBackdrop(f, 0.08, 0.08, 0.1, 0.97)
        end
        CloseOnEscape(f, CloseMenus)
        f.rows = {}
        for i, key in ipairs(spec.keys) do
            local row = MakeButton(f, 180, 22, "", function()
                CloseMenus()
                AT_WB.ClearFocus()
                AltStable.SetConfigValue(spec.setting, key)
                AT_WB.scrollRow = 0
                AT_WB.Refresh()
            end)
            row:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -8 - (i - 1) * 24)
            row.key = key
            f.rows[i] = row
        end
        f:SetSize(196, 16 + #spec.keys * 24)
        m = { frame = f, catcher = catcher }
        menus[spec.name] = m
    end
    local current = spec.choice()
    for _, row in ipairs(m.frame.rows) do
        row.label:SetText(spec.label(row.key))
        SetActive(row, row.key == current)
    end
    m.frame:ClearAllPoints()
    spec.anchor(m.frame)
    m.catcher:Show()
    m.frame:Show()
    GrabKeyboard(m.frame)
end

local RULESET_MENU = {
    name = "ruleset", setting = "warbandRuleset",
    keys = { "current", "all", "Normal", "PvP", "RP", "RPPvP", "Hardcore" },
    choice = function() return RulesetChoice() end,
    label = function(key) return key == "current" and RulesetText("current") or RULESET_LABEL[key] end,
    anchor = function(f) f:SetPoint("TOPLEFT", rulesetBtn, "BOTTOMLEFT", 0, -2) end,
}
-- Opens leftwards from the faction button's right edge, so it stays inside the
-- panel at the tab's minimum width (Codex review of the #461 plan).
local FACTION_MENU = {
    name = "faction", setting = "warbandFaction",
    keys = { "current", "all", "Alliance", "Horde" },
    choice = function() return FactionChoice() end,
    label = function(key) return FactionText(key, true) end,
    anchor = function(f) f:SetPoint("TOPRIGHT", factionBtn, "BOTTOMRIGHT", 0, -2) end,
}

local function OpenRulesetMenu() OpenMenu(RULESET_MENU) end
local function OpenFactionMenu() OpenMenu(FACTION_MENU) end

-- Both filters back to their defaults (#461).
local function ResetFilters()
    CloseMenus()
    AT_WB.ClearFocus()
    AltStable.SetConfigValue("warbandRuleset", "current")
    AltStable.SetConfigValue("warbandFaction", "current")
    AT_WB.scrollRow = 0
    AT_WB.Refresh()
end

-- Tests.
AT_WB.OpenRulesetMenu, AT_WB.OpenFactionMenu = OpenRulesetMenu, OpenFactionMenu
AT_WB.Menu = function(name) local m = menus[name]; return m and m.frame, m and m.catcher end
AT_WB.FilterControls = function() return rulesetBtn, factionBtn, resetBtn end

------------------------------------------------------------
-- Configure Tab
------------------------------------------------------------

local dialog, dialogCatcher
local ICON_COLS, ICON_ROWS, ICON_SIZE = 10, 4, 34
local iconList                       -- deduplicated, built once on first open

-- The client's icon lists can run to thousands of entries: read once, kept,
-- and only ICON_COLS x ICON_ROWS cells ever exist.
local function IconList()
    if iconList then return iconList end
    iconList = {}
    local seen = {}
    local function add(v)
        if v and not seen[v] then seen[v] = true; iconList[#iconList + 1] = v end
    end
    for _, t in ipairs(M.DefaultTabs()) do add(t.icon) end
    -- By name: `ipairs({ GetMacroItemIcons, GetMacroIcons })` stops at the first
    -- nil, so a client without the first list would silently lose the second.
    for _, fname in ipairs({ "GetMacroItemIcons", "GetMacroIcons" }) do
        local fn = _G[fname]
        if type(fn) == "function" then
            local out = {}
            local ok, r = pcall(fn, out)
            local src = (ok and type(r) == "table") and r or out
            for _, v in ipairs(src) do add(v) end
        end
    end
    return iconList
end
AT_WB.IconList = IconList
AT_WB.ResetIconList = function() iconList = nil end   -- tests: a different client list

-- Icon rows that fit a dialog of height h: the grid starts GRID_TOP down and
-- must end above the buttons' strip.
local GRID_TOP, BUTTON_STRIP = 224, 46
local function DialogIconRows(h)
    local rows = math.floor((h - BUTTON_STRIP - GRID_TOP - ICON_SIZE) / (ICON_SIZE + 4)) + 1
    return math.max(1, math.min(ICON_ROWS, rows))
end
AT_WB.DialogIconRows = DialogIconRows

local function CloseDialog()
    if dialog then dialog:Hide(); dialog.draft = nil end
    if dialogCatcher then dialogCatcher:Hide() end
end

local function RenderIconGrid()
    local list = IconList()
    local rows = dialog.visRows or ICON_ROWS
    local total = math.ceil(#list / ICON_COLS)
    local maxStart = math.max(0, total - rows)
    dialog.iconRow = math.max(0, math.min(dialog.iconRow or 0, maxStart))
    if dialog.iconBar then
        dialog.iconBar._syncing = true
        dialog.iconBar:SetMinMaxValues(0, maxStart)
        dialog.iconBar:SetValue(dialog.iconRow)
        dialog.iconBar._syncing = false
        dialog.iconBar:SetShown(maxStart > 0)
    end
    if dialog.iconCount then dialog.iconCount:SetText(#list .. " icons - scroll for more") end
    if dialog.iconBar then
        dialog.iconBar:ClearAllPoints()
        dialog.iconBar:SetPoint("TOPLEFT", dialog.iconCells[ICON_COLS], "TOPRIGHT", 6, 0)
        dialog.iconBar:SetPoint("BOTTOMLEFT", dialog.iconCells[rows * ICON_COLS], "BOTTOMRIGHT", 6, 0)
    end
    for r = 0, ICON_ROWS - 1 do
        for c = 1, ICON_COLS do
            local cell = dialog.iconCells[r * ICON_COLS + c]
            local v = (r < rows) and list[(dialog.iconRow + r) * ICON_COLS + c] or nil
            cell.value = v
            if v then
                cell.icon:SetTexture(v)
                local picked = dialog.draft and dialog.draft.icon == v
                local ar, ag, ab = Accent()
                if picked then cell:SetBackdropBorderColor(ar, ag, ab, 1)
                else cell:SetBackdropBorderColor(0.25, 0.25, 0.28, 1) end
                cell:Show()
            else
                cell:Hide()
            end
        end
    end
end

local function SaveDialog()
    local d = dialog.draft
    if not d then return end
    local name = (dialog.nameBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local tabs = M.CopyTabs(Tabs())
    local index = dialog.index
    if name == "" then name = "Tab " .. (index or (#tabs + 1)) end
    d.name = name
    if index then
        tabs[index] = d
    else
        -- The cap is enforced where a new tab is started (OpenDialog).
        tabs[#tabs + 1] = d
        index = #tabs
    end
    AltStable.SetConfigValue("warbandTabs", tabs)
    -- In the search's view the tab shown isn't the player's choice (#503):
    -- the edit is saved, their own tab stays.
    if not AT_WB.focus then AltStable.SetConfigValue("warbandTab", index) end
    CloseDialog()
    AT_WB.scrollRow = 0
    AT_WB.Refresh()        -- SetConfigValue does not refresh anything itself
end

local function DeleteFromDialog()
    local index = dialog.index
    local tabs = M.CopyTabs(Tabs())
    if not index or #tabs <= 1 then return end
    table.remove(tabs, index)
    AltStable.SetConfigValue("warbandTabs", tabs)
    AltStable.SetConfigValue("warbandTab", M.AfterDelete(Cfg("warbandTab", 1), index, #tabs) or 1)
    CloseDialog()
    AT_WB.scrollRow = 0
    AT_WB.Refresh()
end

local function BuildDialog()
    dialogCatcher = MakeCatcher(panel, CloseDialog, 0.55)
    dialog = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    dialog:SetFrameStrata("FULLSCREEN_DIALOG")
    dialog:SetFrameLevel(dialogCatcher:GetFrameLevel() + 5)
    dialog:SetSize(ICON_COLS * (ICON_SIZE + 4) + 40, 420)
    dialog:SetPoint("CENTER", panel, "CENTER", -RAIL_W / 2, 0)
    dialog:EnableMouse(true)
    if not (AltStable.SkinWindow and AltStable.SkinWindow(dialog, "small")) then
        AltStable.ApplyBackdrop(dialog, 0.08, 0.08, 0.1, 0.98)
    end
    -- Glass around the edge, a dark near-opaque body: through the glass alone,
    -- item icons and titles showed straight through the labels (review).
    local body = dialog:CreateTexture(nil, "BACKGROUND", nil, 1)
    body:SetPoint("TOPLEFT", 6, -6)
    body:SetPoint("BOTTOMRIGHT", -6, 6)
    body:SetColorTexture(0.06, 0.065, 0.08, 0.94)
    CloseOnEscape(dialog, CloseDialog)

    -- An upper-right close, as well as Cancel and Escape.
    local close = MakeButton(dialog, 22, 22, "x", CloseDialog)
    close:SetPoint("TOPRIGHT", -12, -12)

    local title = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 18, -14)
    title:SetText("Configure Tab")

    dialog.preview = dialog:CreateTexture(nil, "ARTWORK")
    dialog.preview:SetSize(44, 44)
    dialog.preview:SetPoint("TOPLEFT", 18, -44)
    dialog.preview:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    local nameLbl = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    nameLbl:SetPoint("TOPLEFT", dialog.preview, "TOPRIGHT", 12, 0)
    nameLbl:SetText("Tab Name")
    local box = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
    box:SetSize(230, 22)
    box:SetPoint("TOPLEFT", nameLbl, "BOTTOMLEFT", 4, -4)
    box:SetAutoFocus(false)
    box:SetMaxLetters(32)
    box:SetScript("OnEscapePressed", function() CloseDialog() end)
    box:SetScript("OnEnterPressed", function() SaveDialog() end)
    dialog.nameBox = box
    local note = dialog:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    note:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -4, -2)
    note:SetText("Display filters only - nothing is moved.")

    local catLbl = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    catLbl:SetPoint("TOPLEFT", 18, -108)
    catLbl:SetText("Item Categories")
    dialog.checks = {}
    for i, cat in ipairs(M.CATEGORIES) do
        local cb = CreateFrame("CheckButton", nil, dialog, "UICheckButtonTemplate")
        cb:SetSize(20, 20)
        -- Three across: the row it saves is the places' (#749).
        local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
        cb:SetPoint("TOPLEFT", 16 + col * 125, -126 - row * 24)
        local lbl = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("LEFT", cb, "RIGHT", 2, 0)
        lbl:SetText(M.CATEGORY_LABEL[cat])
        cb:SetScript("OnClick", function(self)
            if dialog.draft then dialog.draft.cats[cat] = self:GetChecked() and true or nil end
        end)
        cb.cat = cat
        dialog.checks[i] = cb
    end

    -- Where (#749): the places the tab lists, all of them until one is unticked.
    local whereLbl = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    whereLbl:SetText("Where")
    dialog.placeChecks = {}
    for i, place in ipairs(M.PLACES) do
        local cb = CreateFrame("CheckButton", nil, dialog, "UICheckButtonTemplate")
        cb:SetSize(20, 20)
        cb:SetPoint("TOPLEFT", 70 + (i - 1) * 84, -178)
        cb.label = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
        cb:SetScript("OnClick", function(self)
            if dialog.draft then M.SetPlace(dialog.draft, place, self:GetChecked()) end
        end)
        cb.place = place
        dialog.placeChecks[i] = cb
    end
    whereLbl:SetPoint("TOPLEFT", 18, -182)

    local iconLbl = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    iconLbl:SetPoint("TOPLEFT", 18, -206)
    iconLbl:SetText("Choose an Icon")
    dialog.iconCells = {}
    for r = 0, ICON_ROWS - 1 do
        for c = 1, ICON_COLS do
            local cell = CreateFrame("Button", nil, dialog, "BackdropTemplate")
            cell:SetSize(ICON_SIZE, ICON_SIZE)
            cell:SetPoint("TOPLEFT", 18 + (c - 1) * (ICON_SIZE + 4), -GRID_TOP - r * (ICON_SIZE + 4))
            cell:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
            cell.icon = cell:CreateTexture(nil, "ARTWORK")
            cell.icon:SetPoint("TOPLEFT", 1, -1)
            cell.icon:SetPoint("BOTTOMRIGHT", -1, 1)
            cell.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
            cell:SetScript("OnClick", function(self)
                if dialog.draft and self.value then
                    dialog.draft.icon = self.value
                    dialog.preview:SetTexture(self.value)
                    RenderIconGrid()
                end
            end)
            dialog.iconCells[r * ICON_COLS + c] = cell
        end
    end
    dialog:EnableMouseWheel(true)
    dialog:SetScript("OnMouseWheel", function(_, delta)
        dialog.iconRow = (dialog.iconRow or 0) - delta * 2
        RenderIconGrid()
    end)
    -- A scrollbar and a count: the lists run to thousands, and they are bare
    -- file ids with no names, so there is nothing a search box could match.
    local bar = CreateFrame("Slider", nil, dialog)
    bar:SetWidth(8)
    bar:SetPoint("TOPLEFT", dialog.iconCells[ICON_COLS], "TOPRIGHT", 6, 0)
    bar:SetPoint("BOTTOMLEFT", dialog.iconCells[ICON_ROWS * ICON_COLS], "BOTTOMRIGHT", 6, 0)
    bar:SetOrientation("VERTICAL")
    bar:SetValueStep(1)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints(); track:SetColorTexture(1, 1, 1, 0.06)
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(1, 1, 1, 0.3); thumb:SetSize(8, 24)
    bar:SetThumbTexture(thumb)
    bar:SetScript("OnValueChanged", function(self, v)
        if self._syncing then return end
        dialog.iconRow = math.floor((v or 0) + 0.5)
        RenderIconGrid()
    end)
    dialog.iconBar = bar
    dialog.iconCount = dialog:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    dialog.iconCount:SetPoint("LEFT", iconLbl, "RIGHT", 10, 0)

    dialog.save = MakeButton(dialog, 90, 24, "Save", SaveDialog)
    dialog.save:SetPoint("BOTTOMRIGHT", -16, 14)
    SetActive(dialog.save, true)             -- the primary action, in gold
    dialog.save:SetScript("OnLeave", function(self) self._hover = false; StyleButton(self, true) end)
    dialog.cancel = MakeButton(dialog, 90, 24, "Cancel", CloseDialog)
    dialog.cancel:SetPoint("RIGHT", dialog.save, "LEFT", -8, 0)
    dialog.delete = MakeButton(dialog, 100, 24, "Delete Tab", DeleteFromDialog)
    dialog.delete:SetPoint("BOTTOMLEFT", 16, 14)
    dialog:Hide()
end

-- index nil = a new tab: nothing is inserted until Save.
local function OpenDialog(index)
    if not dialog then BuildDialog() end
    CloseMenus()
    local tabs = Tabs()
    if not index and #tabs >= M.MAX_TABS then return end
    dialog.index = index
    dialog.draft = index and M.CopyTab(tabs[index])
        or { name = "", icon = M.DefaultTabs()[1].icon, cats = {} }
    dialog.nameBox:SetText(dialog.draft.name or "")
    dialog.preview:SetTexture(dialog.draft.icon)
    for _, cb in ipairs(dialog.checks) do cb:SetChecked(dialog.draft.cats[cb.cat] and true or false) end
    for _, cb in ipairs(dialog.placeChecks) do
        cb:SetChecked(M.InPlace(dialog.draft, cb.place))
        -- With the mail setting off no tab counts mail: say so beside the box.
        cb.label:SetText(M.PLACE_LABEL[cb.place] .. ((cb.place == "mail" and not MailOn()) and " (off)" or ""))
    end
    -- Never taller than the panel it sits on, and its content fits what it
    -- gets: as many icon rows as clear the buttons (the window is asked for
    -- room on activation; a display too small for that still must not put
    -- icons under Save - Codex review of #154). Sized
    -- BEFORE the grid is drawn, which reads visRows.
    local ph = panel:GetHeight()
    local h = 420
    if ph and ph > 100 then h = math.min(420, ph - 8) end
    dialog:SetHeight(h)
    dialog.visRows = DialogIconRows(h)
    dialog.iconRow = 0
    RenderIconGrid()
    -- Delete exists for a saved tab, and never for the last one.
    dialog.delete:SetShown(index ~= nil)
    dialog.delete:SetEnabled(index ~= nil and #tabs > 1)
    dialog.delete:SetAlpha((index ~= nil and #tabs > 1) and 1 or 0.4)
    dialogCatcher:Show()
    dialog:Show()
    GrabKeyboard(dialog)
end
AT_WB.OpenDialog = OpenDialog
AT_WB.SaveDialog = function() return SaveDialog() end
AT_WB.CloseDialog = CloseDialog
AT_WB.DeleteFromDialog = function() return DeleteFromDialog() end
AT_WB.Dialog = function() return dialog end
AT_WB.MIN_PANEL_W, AT_WB.MIN_PANEL_H = MIN_PANEL_W, MIN_PANEL_H

------------------------------------------------------------
-- Tab rail and column heads
------------------------------------------------------------

local function TabMeta(key, tabs)
    if key == "other" then return "Other", M.OTHER_ICON end
    local t = tabs[key]
    return (t and t.name) or ("Tab " .. tostring(key)), (t and t.icon) or M.OTHER_ICON
end

local function Select(key)
    AT_WB.ClearFocus()   -- a tab chosen: the player's own view again (#503)
    AltStable.SetConfigValue("warbandTab", key)
    AT_WB.scrollRow = 0
    AT_WB.Refresh()
end

local function getTabBtn(i)
    local b = AT_WB.tabBtns[i]
    if b then return b end
    b = CreateFrame("Button", nil, panel, "BackdropTemplate")
    b:SetSize(RAIL_BTN, RAIL_BTN)
    b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 2 })
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 3, -3)
    b.icon:SetPoint("BOTTOMRIGHT", -3, 3)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.plus = b:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    b.plus:SetPoint("CENTER", 0, 1)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(self, button)
        if self.isAdd then OpenDialog(nil); return end
        if button == "RightButton" then
            if type(self.key) == "number" then OpenDialog(self.key) end
            return
        end
        Select(self.key)
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(self.tip or "")
        if not self.isAdd then
            if self.where then GameTooltip:AddLine("Only: " .. self.where, 1, 1, 1) end
            if self.shown then
                GameTooltip:AddLine(View() == "combined" and "Shown in the combined view" or "Shown", .6, .9, .6)
            else
                GameTooltip:AddLine("Click to show", .8, .8, .8)
            end
        end
        if type(self.key) == "number" then GameTooltip:AddLine("Right-click to configure", .7, .7, .7) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    AT_WB.tabBtns[i] = b
    return b
end

local function getColHead(i)
    local h = AT_WB.colHeads[i]
    if h then return h end
    h = CreateFrame("Frame", nil, panel)
    h:SetHeight(TABTITLE_H - 4)
    h.icon = h:CreateTexture(nil, "ARTWORK")
    h.icon:SetSize(20, 20)
    h.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    h.name = h:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if AltStable.SkinText then AltStable.SkinText(h.name) end
    h.gear = CreateFrame("Button", nil, h)
    h.gear:SetSize(18, 18)
    h.gear.tex = h.gear:CreateTexture(nil, "ARTWORK")
    h.gear.tex:SetAllPoints()
    h.gear.tex:SetTexture("Interface\\Buttons\\UI-OptionsButton")
    h.gear:SetScript("OnClick", function(self) if type(self.key) == "number" then OpenDialog(self.key) end end)
    AT_WB.colHeads[i] = h
    return h
end

------------------------------------------------------------
-- Layout
------------------------------------------------------------

-- The grid area: everything between the header, the bar, the rail and the
-- scrollbar.
local function GridBox()
    local pw = panel:GetWidth()
    if not pw or pw < 200 then pw = 700 end
    local left = PAD
    local right = pw - RAIL_W - SCROLL_W - PAD
    -- Combined's arrows have a margin of their own at each end; drawn over the
    -- grid, they sat on the first tab's icon and the last one's gear (review).
    if AT_WB._paging then
        left = left + ARROW_W
        right = right - ARROW_W
    end
    return left, math.max(STRIDE, right - left)
end

-- Lay out only the visible window of rows, for one column (Single) or several
-- (Combined), offset by AT_WB.scrollRow.
function AT_WB.Layout()
    if not panel or not panel:IsShown() then return end
    local cols = AT_WB._cols or {}
    if #cols == 0 then
        ClearHover()
        hideFrom(AT_WB.cells, 1)
        hideFrom(AT_WB.colHeads, 1)
        AT_WB.UpdateScrollBar(0, 0)   -- nothing to scroll: no bar
        return
    end

    local left, width = GridBox()
    local n = #cols
    local colW = (width - (n - 1) * COL_GAP) / n
    local perRow = math.max(1, math.floor((colW + (STRIDE - ICON)) / STRIDE))
    local visible = ScrollBounds(0, panel:GetHeight(), 0)

    -- Rows: enough for the longest column, and never fewer than fill the view,
    -- so a tab reads as a bank with empty slots rather than a short list.
    local longest = 0
    for _, col in ipairs(cols) do
        col.rows = math.ceil(#col.entries / perRow)
        if col.rows > longest then longest = col.rows end
    end
    local rowCount = math.max(longest, visible)
    -- The search's item (#503), brought into view from THIS layout's width:
    -- a window animation lays the tab out again at its final size, and that
    -- last layout is the one that counts. Until the player scrolls.
    local f = AT_WB.focus
    if f and f.reveal then
        for _, col in ipairs(cols) do
            if col.key == AT_WB._sel then
                for idx, e in ipairs(col.entries) do
                    if e.id == f.itemID then
                        local row = math.floor((idx - 1) / perRow)
                        AT_WB.scrollRow = math.max(0, row - math.floor((visible - 1) / 2))
                        break
                    end
                end
            end
        end
    end
    local _, maxStart, start = ScrollBounds(rowCount, panel:GetHeight(), AT_WB.scrollRow)
    AT_WB.scrollRow = start
    AT_WB.UpdateScrollBar(maxStart, start)

    local ci = 0
    for c, col in ipairs(cols) do
        local x0 = left + (c - 1) * (colW + COL_GAP)
        local gridW = perRow * STRIDE - (STRIDE - ICON)
        local gx = x0 + math.floor((colW - gridW) / 2)

        local head = getColHead(c)
        head:ClearAllPoints()
        head:SetPoint("TOPLEFT", panel, "TOPLEFT", x0, -HEAD_H)
        head:SetWidth(colW)
        head.name:SetText(col.title)
        head.icon:SetTexture(col.icon)
        head.icon:SetShown(n > 1)
        head.icon:ClearAllPoints()
        head.name:ClearAllPoints()
        if n > 1 then
            head.icon:SetPoint("LEFT", head, "LEFT", 0, 0)
            head.name:SetPoint("LEFT", head.icon, "RIGHT", 6, 0)
        else
            head.name:SetPoint("CENTER", head, "CENTER", 0, 0)
        end
        head.gear.key = col.key
        head.gear:ClearAllPoints()
        if n > 1 then head.gear:SetPoint("RIGHT", head, "RIGHT", 0, 0)
        else head.gear:SetPoint("LEFT", head.name, "RIGHT", 8, 0) end
        head.gear:SetShown(type(col.key) == "number")
        head:Show()

        for slot = 0, visible - 1 do
            local r = start + slot
            if r >= rowCount then break end
            for k = 1, perRow do
                local e = col.entries[r * perRow + k]
                ci = ci + 1
                local cell = getCell(ci)
                cell:ClearAllPoints()
                cell:SetPoint("TOPLEFT", panel, "TOPLEFT", gx + (k - 1) * STRIDE, -(ROW_TOP + slot * STRIDE))
                FillCell(cell, e)
                cell:Show()
            end
        end
    end
    hideFrom(AT_WB.cells, ci + 1)
    hideFrom(AT_WB.colHeads, n + 1)
    ReconcileHover()
    AT_WB.ApplySearchDim()
end

-- Search dims what is on screen, in every column; it does not decide what is
-- shown, and a match in a tab that is off screen stays off screen.
local function ApplySearchDim()
    local q = AT_WB.search or ""
    for i = 1, #AT_WB.cells do
        local cell = AT_WB.cells[i]
        if cell:IsShown() and cell.entry then
            -- The search's lit item is never dimmed (#503).
            local match = (q == "") or (cell.lit ~= nil and cell.lit:IsShown())
            if not match then
                local nm = cell.itemName
                match = nm and nm:lower():find(q, 1, true) and true or false
            end
            cell.icon:SetDesaturated(not match)
            cell:SetAlpha(match and 1 or 0.25)
        end
    end
end
AT_WB.ApplySearchDim = ApplySearchDim

-- The rail's step: as tall as the buttons want, shorter when the panel cannot
-- fit them all - eight tabs, Other and "+" ran off a short window and over the
-- status line (review of #154).
local function RailStep(count, panelH)
    local ph = (panelH and panelH >= 50) and panelH or 400
    local room = ph - HEAD_H - FOOT_H - PAD
    return math.max(24, math.min(RAIL_BTN + 8, math.floor(room / math.max(1, count))))
end
AT_WB.RailStep = RailStep

local function LayoutRail(pages, shown, tabs)
    local pw = panel:GetWidth()
    if not pw or pw < 200 then pw = 700 end
    local step = RailStep(#pages + 1, panel:GetHeight())
    local size = math.min(RAIL_BTN, step - 6)
    local x = pw - RAIL_W + (RAIL_W - size) / 2 - 4
    local ar, ag, ab = Accent()
    local i = 0
    for _, key in ipairs(pages) do
        i = i + 1
        local b = getTabBtn(i)
        b.isAdd, b.key = false, key
        local name, icon = TabMeta(key, tabs)
        b.tip = name
        b.where = type(key) == "number" and M.PlacesText(tabs[key]) or nil
        b.icon:SetTexture(icon)
        b.icon:Show()
        b.plus:SetText("")
        b:SetBackdropColor(0, 0, 0, 0.35)
        b.shown = shown[key] and true or false
        if shown[key] then b:SetBackdropBorderColor(ar, ag, ab, 1)
        else b:SetBackdropBorderColor(1, 1, 1, 0.15) end
        b:SetAlpha(1)
        b:ClearAllPoints()
        b:SetSize(size, size)
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -(HEAD_H + (i - 1) * step))
        b:Show()
    end
    -- "+", disabled at the cap.
    i = i + 1
    local add = getTabBtn(i)
    add.isAdd, add.key = true, nil
    add.tip = (#tabs >= M.MAX_TABS) and ("At most " .. M.MAX_TABS .. " tabs") or "Add a tab"
    add.icon:Hide()
    add.plus:SetText("+")
    add.plus:SetTextColor(ar, ag, ab)
    add:SetBackdropColor(0, 0, 0, 0.35)
    add:SetBackdropBorderColor(1, 1, 1, 0.15)
    add:SetEnabled(#tabs < M.MAX_TABS)
    add:SetAlpha(#tabs < M.MAX_TABS and 1 or 0.35)
    add:ClearAllPoints()
    add:SetSize(size, size)
    add:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -(HEAD_H + (i - 1) * step))
    add:Show()
    hideFrom(AT_WB.tabBtns, i + 1)
end

------------------------------------------------------------
-- Refresh
------------------------------------------------------------

local scopeBtns, viewBtns = {}, {}
AT_WB.viewBtns = viewBtns   -- tests
local prevBtn, nextBtn, backBtn

-- The toolbar row fits the panel (Codex on #690). A window the screen squeezes
-- below the 740 floor (FitToScreen; 610 in a 1.25-scale window) would lay the
-- search over the reset and the faction menu. The search narrows first (160
-- to 60), then the ruleset menu (200 to 140), then the faction's (130 to 100),
-- their labels cut short (the menu spells them out): the row stays clear down
-- to a 550 panel. The reset counts whether it shows
-- or not, so nothing moves when a filter changes.
-- On AT_WB, not locals: this chunk is at Lua 5.1's 200 locals.
AT_WB.SEARCH_MAX, AT_WB.SEARCH_MIN = 160, 60
AT_WB.RULESET_W, AT_WB.RULESET_MIN, AT_WB.FACTION_W, AT_WB.FACTION_MIN = 200, 140, 130, 100
function AT_WB.FitSearch()
    if not (panel and searchBox and resetBtn) then return end
    local fixed = PAD + viewBtns.single:GetWidth() + 2 + viewBtns.combined:GetWidth()
        + 16 + 6 + 6 + resetBtn:GetWidth() + 12 + PAD
    local room = (tonumber(panel:GetWidth()) or MIN_PANEL_W) - fixed   -- the menus and the search
    local short = math.max(0, AT_WB.RULESET_W + AT_WB.FACTION_W + AT_WB.SEARCH_MIN - room)
    local rw = math.max(AT_WB.RULESET_MIN, AT_WB.RULESET_W - short)
    local fw = math.max(AT_WB.FACTION_MIN, AT_WB.FACTION_W - (short - (AT_WB.RULESET_W - rw)))
    rulesetBtn:SetWidth(rw)
    factionBtn:SetWidth(fw)
    searchBox:SetWidth(math.max(AT_WB.SEARCH_MIN, math.min(AT_WB.SEARCH_MAX, room - rw - fw)))
end

local function UpdateControls()
    AT_WB.FitSearch()
    SetActive(viewBtns.single, View() ~= "combined")
    SetActive(viewBtns.combined, View() == "combined")
    SetActive(scopeBtns.personal, Scope() == "personal")
    SetActive(scopeBtns.warband, Scope() ~= "personal")
    local personal = Scope() == "personal"
    rulesetBtn.label:SetText(personal and "This character" or RulesetText())
    rulesetBtn.chevron:SetShown(not personal)
    rulesetBtn:SetEnabled(not personal)
    rulesetBtn:SetAlpha(personal and 0.5 or 1)
    factionBtn.label:SetText(personal and "This character" or FactionText())
    factionBtn.chevron:SetShown(not personal)
    factionBtn:SetEnabled(not personal)
    factionBtn:SetAlpha(personal and 0.5 or 1)
    -- Reset compares the saved CHOICE, not the side it resolves to: "Alliance"
    -- picked while playing Alliance is still not the default.
    resetBtn:SetShown(not personal and not FiltersAtDefault())
end

local function StatusText()
    local w = AT_WB._window
    local paging = (w and #w.pages > M.COMBINED)
        and ("Tabs " .. w.first .. "-" .. (w.first + w.width - 1) .. " of " .. #w.pages .. "  ·  ") or ""
    if AT_WB.focus then
        local c = AltStableDB and AltStableDB[AT_WB.focus.guid]
        return paging .. "Showing " .. ((c and c.name) or "this character")
            .. (MailOn() and "  ·  Bags, bank + mail" or "  ·  Bags + bank") .. "  ·  Read-only"
    end
    if Scope() == "personal" then
        local me = AltStableDB and UnitGUID and AltStableDB[UnitGUID("player")]
        return paging .. ((me and me.name) or "This character")
            .. (MailOn() and "  ·  Bags, bank + mail" or "  ·  Bags + bank") .. "  ·  Read-only"
    end
    local r = M.ResolveRuleset(RulesetChoice(), Here())
    local f = M.ResolveFaction(FactionChoice(), MyFaction())
    return paging .. (MailOn() and "Bags, banks + mail  ·  " or "Bags + banks  ·  ")
        .. (r or "All rulesets") .. "  ·  " .. (f or "Both factions") .. "  ·  Read-only"
end

AT_WB.StatusText = function() return StatusText() end

-- Redraws asked for by data - a scan, a received inventory, the sheet's
-- refresh (#435): at most one per frame, however many records a sync brings,
-- and none while the tab is off screen. Closing the sheet hides the window
-- without OnDeactivate, and IsShown stays true under a hidden parent: the
-- panel is marked dirty instead, and drawn once when it shows again (OnShow).
-- Any draw consumes `dirty`, so a draw made meanwhile (Activate, a click)
-- leaves the queued one nothing to do. Legacy's pattern (L.RequestRefresh).
-- What the player does still redraws at once: the click answers in its frame.
function AT_WB.RequestRefresh()
    if not AT_WB.isActive then return end
    AT_WB.dirty = true
    if AT_WB._pending or not (panel and panel:IsVisible()) then return end
    AT_WB._pending = true
    C_Timer.After(0, function()
        AT_WB._pending = nil
        if AT_WB.isActive and AT_WB.dirty and panel and panel:IsVisible() then AT_WB.Refresh() end
    end)
end

------------------------------------------------------------
-- The item search's view (#503): one character, one item lit
--
-- Temporary: it overrides the filter (CurrentFilter) and the tab shown, and
-- writes no setting, so "Back to previous view" - or any scope, tab or filter
-- click, or leaving the tab - is the saved view again.
------------------------------------------------------------

-- `reveal`: scroll the item into view on every layout until the player
-- scrolls, so the layout a window animation ends with, at the final size,
-- is the one that places it.
function AT_WB.Focus(guid, itemID)
    if not (guid and itemID) then return end
    AT_WB.focus = { guid = guid, itemID = itemID, reveal = true }
    AT_WB.scrollRow = 0
    if AT_WB.isActive then AT_WB.Refresh() end
end

function AT_WB.ClearFocus()
    if not AT_WB.focus then return end
    AT_WB.focus = nil
    AT_WB.scrollRow = 0
end

-- Still a view the search could have opened: a character the sheet lists
-- (`only` would show a hidden one) who still holds the item. Otherwise the
-- saved view comes back.
local function FocusStillValid(agg)
    local f = AT_WB.focus
    if not f then return true end
    if not (AltStable.HasNamedRecord and AltStable.HasNamedRecord(f.guid)) then return false end
    if AltStable.IsCharacterLeftOut and AltStable.IsCharacterLeftOut(f.guid) then return false end
    if agg == nil then return true end
    -- By the base id: a holder of suffixed copies only has no plain cell (#578).
    for _, a in pairs(agg) do
        if a.id == f.itemID then return true end
    end
    return false
end

-- The page the lit item is on, from this refresh's distribution: the one that
-- lists the most copies of it (a tab limited to a place, #749, can hold a few),
-- the first of the player's tabs on a tie, then Other. Derived each time, so
-- editing a tab while the view is up moves the view with the item.
local function FocusPage(perTab, tabs, other)
    local id = AT_WB.focus.itemID
    local best, most = "other", 0
    local function look(key, list)
        local n = 0
        for _, e in ipairs(list or {}) do
            if e.id == id then n = n + (e.total or 0) end
        end
        if n > most then best, most = key, n end
    end
    for i = 1, #tabs do look(i, perTab[i]) end
    look("other", other)
    return best
end

-- Recompute what is shown from current data, then lay out.
function AT_WB.Refresh()
    if not panel or not panel:IsShown() then return end
    AT_WB.dirty = nil
    if not FocusStillValid() then AT_WB.ClearFocus() end
    UpdateControls()

    local filter = CurrentFilter()
    local agg = gather(filter)
    -- Checked before the empty view below: a holder with nothing left is
    -- the same case as one whose last copy went (Codex review of the plan).
    if not FocusStillValid(agg) then
        AT_WB.ClearFocus()
        filter = CurrentFilter()
        agg = gather(filter)
    end
    if backBtn then backBtn:SetShown(AT_WB.focus ~= nil) end
    local tabs = Tabs()
    if not next(agg) then
        AT_WB._cols = {}
        hideFrom(AT_WB.cells, 1)
        hideFrom(AT_WB.colHeads, 1)
        AT_WB.UpdateScrollBar(0, 0)   -- nothing left to scroll
        AT_WB._window, AT_WB._paging = nil, false
        statusFS:SetText(StatusText())
        LayoutRail(M.Pages(#tabs, false), {}, tabs)
        prevBtn:Hide(); nextBtn:Hide()
        local me = UnitGUID and UnitGUID("player")
        emptyFS:SetText((Scope() == "personal" and not (AltStableDB and AltStableDB[me]))
            and "This character has not been scanned yet - open your bags, or your bank."
            or "Nothing here yet. Log in on your alts (and open a bank) to fill it.")
        emptyFS:Show()
        return
    end
    emptyFS:Hide()

    local perTab, other = M.Distribute(BuildEntries(agg), tabs)
    local pages = M.Pages(#tabs, #other > 0)
    local sel
    if AT_WB.focus then
        -- Shown, never saved: the player's own tab is what comes back.
        sel = FocusPage(perTab, tabs, other)
    else
        sel = M.RepairSelection(Cfg("warbandTab", 1), pages)
        if sel ~= Cfg("warbandTab", 1) then AltStable.SetConfigValue("warbandTab", sel) end
    end
    AT_WB._sel = sel

    local keys
    if View() == "combined" then
        local first, width = M.CombinedWindow(pages, sel, AT_WB._first)
        AT_WB._first = first
        keys = {}
        for i = first, first + width - 1 do keys[#keys + 1] = pages[i] end
        AT_WB._paging = #pages > M.COMBINED
        prevBtn:SetShown(AT_WB._paging)
        nextBtn:SetShown(AT_WB._paging)
        prevBtn:SetEnabled(first > 1)
        nextBtn:SetEnabled(first + width - 1 < #pages)
        AT_WB._window = { first = first, width = width, pages = pages }
    else
        keys = { sel }
        prevBtn:Hide(); nextBtn:Hide()
        AT_WB._paging = false
        AT_WB._window = nil
    end

    local cols, shown = {}, {}
    for _, key in ipairs(keys) do
        local title, icon = TabMeta(key, tabs)
        cols[#cols + 1] = {
            key = key, title = title, icon = icon,
            entries = (key == "other") and other or (perTab[key] or {}),
        }
        shown[key] = true
    end
    AT_WB._cols = cols
    statusFS:SetText(StatusText())
    LayoutRail(pages, shown, tabs)
    AT_WB.Layout()
end

-- Combined's arrows: move the window by one page, keeping the selection on the
-- page that enters.
local function StepWindow(delta)
    local w = AT_WB._window
    if not w then return end
    local target = delta < 0 and w.pages[w.first - 1] or w.pages[w.first + w.width]
    if target then Select(target) end
end

------------------------------------------------------------
-- Panel + activation
------------------------------------------------------------

local function BuildPanel(mainFrame)
    if panel then return end
    EnsureTooltipHook()
    local sidebarW = (AltStable.LAYOUT and AltStable.LAYOUT.SIDEBAR_WIDTH) or 230
    local titleH   = (AltStable.LAYOUT and AltStable.LAYOUT.TITLE_H) or 30

    panel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
    -- Beside the sidebar's edge, so it follows when the sidebar collapses (#150).
    if not (AltStable.AnchorBesideSidebar and AltStable.AnchorBesideSidebar(panel, mainFrame)) then
        panel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", sidebarW + 1, -titleH)
    end
    panel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", 0, 1)
    -- What is laid out past the window's edge isn't drawn there (#702): while the
    -- window is dragged smaller, until the layout on release, and for the 0.2 s a
    -- tab grows it. This panel, not the window, whose clipping was dropped (#150).
    panel:SetClipsChildren(true)
    -- Reaches BOTTOMRIGHT (0, 1), so under glass this panel owns the window's
    -- bottom-right corner and its fill has to be clipped to the window outline.
    -- A backdrop cannot be masked; SkinPanelFill paints a texture instead.
    if not AltStable.SkinPanelFill(panel, mainFrame, AltStable.C.BG_MAIN) then
        AltStable.ApplyBGOnly(panel, AltStable.C.BG_MAIN[1], AltStable.C.BG_MAIN[2], AltStable.C.BG_MAIN[3], AltStable.C.BG_MAIN[4])
    end
    panel:Hide()
    -- Anything open goes with the panel: a menu or dialog left up over another
    -- tab would act on a view that is not there.
    panel:SetScript("OnHide", function()
        CloseMenus()
        CloseDialog()
        ClearHover()
    end)
    -- The sheet opened again on this tab: what changed while it was closed (#435).
    panel:SetScript("OnShow", function()
        if AT_WB.isActive and AT_WB.dirty then AT_WB.Refresh() end
    end)

    searchBox = CreateFrame("EditBox", nil, panel, "SearchBoxTemplate")
    searchBox:SetSize(AT_WB.SEARCH_MAX, 20)   -- fitted to the room on every refresh (FitSearch)
    searchBox:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, -PAD + 2)
    searchBox:HookScript("OnTextChanged", function(self)
        AT_WB.search = (self:GetText() or ""):lower()
        ApplySearchDim()
    end)

    -- One toolbar row (#534): Single | Combined, the ruleset and faction
    -- filters together, the search at the right. It was two, under a
    -- "Warband Inventory" heading the title bar already says, and held a
    -- "Counts in tooltips" box too: that's a display preference, and it is
    -- in Options (General, Item tooltips) with its preview.
    viewBtns.single = MakeButton(panel, 76, 22, "Single", function() AT_WB.SetView("single") end)
    viewBtns.single:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -PAD + 3)
    viewBtns.combined = MakeButton(panel, 86, 22, "Combined", function() AT_WB.SetView("combined") end)
    viewBtns.combined:SetPoint("LEFT", viewBtns.single, "RIGHT", 2, 0)

    rulesetBtn = MakeButton(panel, AT_WB.RULESET_W, 22, "", OpenRulesetMenu)
    rulesetBtn:SetPoint("LEFT", viewBtns.combined, "RIGHT", 16, 0)
    rulesetBtn.chevron = rulesetBtn:CreateTexture(nil, "OVERLAY")
    rulesetBtn.chevron:SetSize(12, 12)
    rulesetBtn.chevron:SetPoint("RIGHT", -8, 0)
    rulesetBtn.chevron:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")

    -- The faction filter (#461), then the reset for both.
    factionBtn = MakeButton(panel, AT_WB.FACTION_W, 22, "", OpenFactionMenu)
    factionBtn:SetPoint("LEFT", rulesetBtn, "RIGHT", 6, 0)
    factionBtn.chevron = factionBtn:CreateTexture(nil, "OVERLAY")
    factionBtn.chevron:SetSize(12, 12)
    factionBtn.chevron:SetPoint("RIGHT", -8, 0)
    factionBtn.chevron:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
    -- Both labels held inside their button, clear of the chevron: a narrowed
    -- menu (FitSearch) cuts its label short rather than spilling it.
    for _, b in ipairs({ rulesetBtn, factionBtn }) do
        b.label:ClearAllPoints()
        b.label:SetPoint("LEFT", b, "LEFT", 8, 0)
        b.label:SetPoint("RIGHT", b.chevron, "LEFT", -4, 0)
        b.label:SetWordWrap(false)
    end

    resetBtn = MakeButton(panel, 22, 22, "", ResetFilters)
    resetBtn:SetPoint("LEFT", factionBtn, "RIGHT", 6, 0)
    resetBtn.icon = resetBtn:CreateTexture(nil, "OVERLAY")
    resetBtn.icon:SetSize(14, 14)
    resetBtn.icon:SetPoint("CENTER")
    resetBtn.icon:SetTexture("Interface\\Buttons\\UI-RefreshButton")
    local onEnter, onLeave = resetBtn:GetScript("OnEnter"), resetBtn:GetScript("OnLeave")
    resetBtn:SetScript("OnEnter", function(self)
        onEnter(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Reset filters", 1, 1, 1)
        GameTooltip:AddLine("Back to the current ruleset and the current faction.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    resetBtn:SetScript("OnLeave", function(self)
        onLeave(self)
        GameTooltip:Hide()
    end)
    resetBtn:Hide()

    -- Combined's paging arrows, either side of the column titles.
    prevBtn = MakeButton(panel, 22, 22, "<", function() StepWindow(-1) end)
    prevBtn:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -HEAD_H + 1)
    nextBtn = MakeButton(panel, 22, 22, ">", function() StepWindow(1) end)
    nextBtn:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -(RAIL_W + SCROLL_W + PAD), -HEAD_H + 1)
    prevBtn:Hide(); nextBtn:Hide()

    -- The bottom bar: Personal Bank / Warband, and what is being shown.
    scopeBtns.personal = MakeButton(panel, 110, 24, "Personal Bank", function()
        CloseMenus()
        AT_WB.ClearFocus()
        AltStable.SetConfigValue("warbandScope", "personal"); AT_WB.scrollRow = 0; AT_WB.Refresh()
    end)
    scopeBtns.personal:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", PAD, 6)
    scopeBtns.warband = MakeButton(panel, 110, 24, "Warband", function()
        AT_WB.ClearFocus()
        AltStable.SetConfigValue("warbandScope", "warband"); AT_WB.scrollRow = 0; AT_WB.Refresh()
    end)
    scopeBtns.warband:SetPoint("LEFT", scopeBtns.personal, "RIGHT", 4, 0)
    statusFS = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusFS:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD, 12)
    statusFS:SetTextColor(unpack(AltStable.C.TEXT_DIM))
    -- Out of the item search's view (#503), back to the saved one.
    backBtn = MakeButton(panel, 150, 22, "Back to previous view", function()
        AT_WB.ClearFocus()
        AT_WB.Refresh()
    end)
    backBtn:SetPoint("RIGHT", statusFS, "LEFT", -10, 0)
    backBtn:Hide()
    AT_WB.backBtn = backBtn

    -- Virtual scroll: the wheel shifts which rows are laid out (cells are direct
    -- panel children, so hover works — a real ScrollFrame ate the mouse events).
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, delta)
        if AT_WB.focus then AT_WB.focus.reveal = false end   -- the player scrolls now
        AT_WB.scrollRow = math.max(0, (AT_WB.scrollRow or 0) - delta * 2)
        AT_WB.Layout()
    end)

    emptyFS = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    emptyFS:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -(ROW_TOP + 6))
    emptyFS:SetTextColor(unpack(AltStable.C.TEXT_DIM))
    emptyFS:Hide()

    -- Scrollbar. The wheel already scrolls, but nothing showed there was more
    -- below - and a grid whose last group is off-screen just looks short. Built
    -- from a bare Slider rather than a scroll-frame template: the cells are
    -- direct children of the panel (a ScrollFrame swallowed their hover), and
    -- template names differ across builds.
    --
    -- Built LAST in this function: BuildPanel early-returns once `panel` is
    -- assigned, so a widget call that failed here would leave the panel
    -- half-built for the session - emptyFS nil, and the next data-less Refresh
    -- throwing on it. The bar is the expendable part, so it goes at the end.
    -- SetObeyStepOnDrag is measured on this build (Slider:SetObeyStepOnDrag in
    -- the build-matched API dump); SheetUI omits it because TBC 2.5.x lacked it.
    local scrollBar = CreateFrame("Slider", nil, panel)
    AT_WB.scrollBar = scrollBar
    scrollBar:SetWidth(10)
    scrollBar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -(RAIL_W + 2), -ROW_TOP)
    scrollBar:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -(RAIL_W + 2), FOOT_H + PAD)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetValueStep(1)
    scrollBar:SetObeyStepOnDrag(true)
    local track = scrollBar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(1, 1, 1, 0.05)
    local thumb = scrollBar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(1, 1, 1, 0.28)
    thumb:SetSize(10, 32)
    scrollBar:SetThumbTexture(thumb)
    scrollBar:SetScript("OnValueChanged", function(self, value)
        if self._syncing then return end
        if AT_WB.focus then AT_WB.focus.reveal = false end
        AT_WB.scrollRow = math.floor((value or 0) + 0.5)
        AT_WB.Layout()
    end)
    scrollBar:Hide()
end

local function HookRefresh()
    if AT_WB._refreshHooked or type(AltStable.RefreshSheet) ~= "function" then return end
    local prev = AltStable.RefreshSheet
    AltStable.RefreshSheet = function(...)
        -- Asked for BEFORE the sheet's own refresh (Codex review of #469): that
        -- can finish a window animation, whose settle redraws this panel
        -- through OnResize with the new data, consuming the request. Asked
        -- after, it would rebuild a second time for the same update.
        if AT_WB.isActive then AT_WB.RequestRefresh() end
        prev(...)
    end
    AT_WB._refreshHooked = true
end

-- The panel's floor, as a window size: on activation, and again whenever the
-- window changes under the tab - expanding the sidebar narrows the panel by
-- 174px while the window keeps its width (#157 review).
function AT_WB.HoldMinSize()
    if not AltStable.EnsureWindowMinSize then return end
    local sidebarW = (AltStable.LAYOUT and AltStable.LAYOUT.SIDEBAR_WIDTH) or 230
    local titleH   = (AltStable.LAYOUT and AltStable.LAYOUT.TITLE_H) or 30
    AltStable.EnsureWindowMinSize(sidebarW + 1 + MIN_PANEL_W, titleH + 1 + MIN_PANEL_H)
end

-- The size each view opens at (#150): Single is its floor, a retail-style
-- 14-wide tab; Combined holds three tabs at seven icons each (3 x 274 + the
-- gaps, the rail, the scroll bar and the paging arrows = 1006). The window
-- height is the one every plugin tab shares.
AT_WB.PREFERRED_PANEL_W = { single = MIN_PANEL_W, combined = 1010 }
function AT_WB.RequestPreferredSize()
    if not AltStable.RequestPluginSize then return end
    AltStable.RequestPluginSize(AT_WB.PREFERRED_PANEL_W[View()] or MIN_PANEL_W)
end

-- Single <-> Combined: the view and its size, gliding like a tab switch
-- rather than jumping (#150). The LAYOUT is the animator's to place, through
-- OnResize (the floor, then Refresh): at the end of a trip that grows, so
-- Combined's columns never stand past a window still on its way there, and
-- before one that shrinks. Refreshing here as well laid Combined out at its
-- final width before the trip and gathered every bag twice (#191 review).
function AT_WB.SetView(view)
    if View() == view then return end
    local function apply()
        AltStable.SetConfigValue("warbandView", view)
        AT_WB.scrollRow = 0
        AT_WB.RequestPreferredSize()
    end
    if AltStable.AnimateWindowChange then AltStable.AnimateWindowChange(apply) else apply() end
end

function AT_WB.Activate(mainFrame)
    BuildPanel(mainFrame)
    HookRefresh()
    AT_WB.isActive = true
    AT_WB.RequestPreferredSize()
    AT_WB.HoldMinSize()

    if mainFrame.bodyScroll   then mainFrame.bodyScroll:Hide()   end
    if mainFrame.frozenScroll then mainFrame.frozenScroll:Hide() end
    if mainFrame.headerScroll then mainFrame.headerScroll:Hide() end
    if mainFrame.frozenHeader then mainFrame.frozenHeader:Hide() end
    if mainFrame.hScrollBar   then mainFrame.hScrollBar:Hide()   end
    if mainFrame.totalsBar    then mainFrame.totalsBar:Hide()    end

    panel:Show()
    ScanBags()                     -- freshen our own bags on open
    if isBankOpen then ScanBank() end
    AT_WB.Refresh()
end

function AT_WB.Deactivate(mainFrame)
    AT_WB.isActive = false
    AT_WB.ClearFocus()
    AT_WB.dirty = nil   -- Activate draws afresh
    if panel then panel:Hide() end
    CloseMenus()
    CloseDialog()
    ClearHover()
    if mainFrame.bodyScroll   then mainFrame.bodyScroll:Show()   end
    if mainFrame.frozenScroll then mainFrame.frozenScroll:Show() end
    if mainFrame.headerScroll then mainFrame.headerScroll:Show() end
    if mainFrame.frozenHeader then mainFrame.frozenHeader:Show() end
    if mainFrame.hScrollBar   then mainFrame.hScrollBar:Show()   end
    if mainFrame.totalsBar    then mainFrame.totalsBar:Show()    end
end

------------------------------------------------------------
-- Bootstrap + events
------------------------------------------------------------

local eventFrame   -- the plugin's event frame, for the tests (set below)

local function BootstrapPlugin()
    if not AltStable or not AltStable.RegisterPlugin then
        Print("AltStable not found — make sure it is installed and enabled.")
        return
    end
    EnsureTooltipHook()   -- install now so the global item-tooltip option works pre-panel
    InstallMailHooks()    -- mail sent or returned to your own characters (#312)
    -- Who holds an item, for other plugins (Professions' reagents, #268). Set
    -- only while this plugin is loaded: absent means "not counted", never "none".
    AltStable.ItemHolders = CountItem
    AltStable.ItemMapsFor = ItemMapsFor
    -- Switched on in Options with the item search open (#503): its snapshot
    -- has no bags, bank or mail yet, and the bag scan may read nothing new.
    if AltStable.NotifyItemDataChanged then AltStable.NotifyItemDataChanged() end
    AltStable.RegisterPlugin({
        id            = ADDON_ID,
        label         = "Warband Bank",
        icon          = (AltStable.MEDIA_PATH or "Interface\\AddOns\\AltStable\\Media\\")
                        .. "Icons\\warband.tga",
        _isPlugin     = true,
        OnActivate    = function(mf) AT_WB.Activate(mf) end,
        -- The window changed size under us: maximize, restore, the sidebar (#150).
        OnResize      = function()
            if not AT_WB.isActive then return end
            AT_WB.HoldMinSize()
            AT_WB.Refresh()
        end,
        OnDeactivate  = function(mf) AT_WB.Deactivate(mf) end,
        -- The item search opening this tab on an item (#503, the core's
        -- _OpenPluginTab): called before the activating click, or alone when
        -- the tab is already up.
        -- Switched off or on in Options with the bank open (#440): the
        -- bank's tab (Drawers.lua) follows at once, and an open drawer goes.
        OnEnabledChanged = function()
            if AltStable.Drawers then AltStable.Drawers.Apply("bank") end
        end,
        OnOpen        = function(kind, guid, itemID)
            if kind == "item" then AT_WB.Focus(guid, itemID)
            elseif kind == "bank" then
                -- The bank's drawer (#446): the saved view, not a search's
                -- one-item view left up.
                AT_WB.ClearFocus()
                -- Already up, it isn't activated again: its size is asked
                -- for here, for the sidebar as it is now - the drawer's icons
                -- only, or the full one floating (Codex on #591).
                if AT_WB.isActive then
                    AT_WB.RequestPreferredSize()
                    AT_WB.HoldMinSize()
                    AT_WB.Refresh()
                end
            end
        end,
        OnSerialize   = function(g, s) return SerializePlayer(g, s) end,
        OnDeserialize = function(g, b) return DeserializePlayer(g, b) end,
        -- Our blob is judged by its own stamps (the overall one, then the
        -- bank's), so it is applied even when the record carrying it loses the
        -- core merge (Codex review of #438): PC 1 reads the alt's bank at 100,
        -- PC 2 (Warband off) plays it at 130, and a peer that heard PC 2 first
        -- would otherwise refuse PC 1's bank with PC 1's older record, for good.
        independentStamp = true,
        OnCleanup     = function(keepGuid) CleanupWarbandDB(keepGuid) end,
        DropForgottenOrphans = function()
            return AltStable.DropForgottenOrphans and AltStable.DropForgottenOrphans(AltStableWarbandDB) or 0
        end,
        -- #65: a forgotten character's bags and bank go with its record, or
        -- they sit in SavedVariables for good - for a character nothing shows.
        OnForget      = function(guid)
            if guid and AltStableWarbandDB then AltStableWarbandDB[guid] = nil end
        end,
        _wb           = AT_WB,
        _test = {
            SerializePlayer = SerializePlayer, DeserializePlayer = DeserializePlayer,
            gather = gather, ScanBags = ScanBags, ScanBank = ScanBank, CountItem = CountItem,
            EncodeMap = EncodeMap, ParseMap = ParseMap, mapsEqual = mapsEqual,
            OnBagUpdate = OnBagUpdate, OnBankOpened = OnBankOpened, OnBankClosed = OnBankClosed,
            OnBagUpdateDelayed = OnBagUpdateDelayed, IsBankDirty = function() return bankDirty end,
            EventFrame = function() return eventFrame end,
            NewSession = function() bagsConfirmed = false end,
            CarriedBagIDs = CarriedBagIDs, BankTabIDs = BankTabIDs, IsBankContainer = IsBankContainer,
            CleanupWarbandDB = CleanupWarbandDB,
            InvalidateTabCache = InvalidateTabCache, BootstrapPlugin = BootstrapPlugin,
            OnBankTabsChanged = OnBankTabsChanged,
            ScanContainerSet = ScanContainerSet, EnsureTooltipHook = EnsureTooltipHook,
            ScanMail = ScanMail, OnMailShow = OnMailShow, OnMailInboxUpdate = OnMailInboxUpdate,
            OnMailClosed = OnMailClosed, OnMailSendSuccess = OnMailSendSuccess, OnMailFailed = OnMailFailed,
            OwnCharacterGuid = OwnCharacterGuid, Incoming = Incoming, MailOn = MailOn,
            EncodeOutbox = EncodeOutbox, ParseOutbox = ParseOutbox, AppendBreakdown = AppendBreakdown,
            OpenDialog = OpenDialog, SaveDialog = SaveDialog,
            VariantKey = VariantKey, VariantItemString = VariantItemString, VariantsOf = VariantsOf,
            ParseVariants = ParseVariants, BuildEntries = BuildEntries,
            FocusStillValid = FocusStillValid, ReconcileHover = ReconcileHover,
            Auctions = Auctions, ItemMapsFor = ItemMapsFor, HoverText = HoverText,
        },
    })

    -- Switched on in Options with the bank open (Codex follow-up on #587):
    -- the bank's tab (Drawers.lua) shows now that the module is here.
    if AltStable.Drawers then AltStable.Drawers.Apply("bank") end

    -- Full-baseline pull when we hold no inventory at all: the peer watermark
    -- may already be ahead of data we never received, which a delta pull would
    -- never backfill. Inventory for a guid no character record mentions is
    -- invisible in the UI, so it does not count as "we hold data" (counting it
    -- would skip the pull and leave the real inventory unfetched).
    --
    -- NOT on "loaded on demand": the core loads enabled plugins from its own
    -- PLAYER_LOGIN handler, so IsLoggedIn() is already true and EVERY login
    -- took that branch. That reset every peer watermark about a second before
    -- the login sync, turning every session into a full-database pull (minutes
    -- on a large database). Holding data is the only signal that matters.
    --
    -- First, the orphans of characters forgotten while this plugin was off
    -- (their forget never reached OnForget): the only orphans that go.
    if AltStable.DropForgottenOrphans then AltStable.DropForgottenOrphans(AltStableWarbandDB) end
    if AltStable.ResetPeerWatermarks and AltStable.HoldsAttached then
        local hasData = AltStable.HoldsAttached(AltStableWarbandDB, function(cdb)
            return type(cdb) == "table"
               and ((cdb.bags and next(cdb.bags)) or (cdb.bank and next(cdb.bank))) and true or false
        end)
        if not hasData then AltStable.ResetPeerWatermarks() end
    end

    Auctions.ArmExpiry()         -- the auctions held, for the open views (#505)
    C_Timer.After(3, ScanBags)   -- prime our own bags after the login event storm
end

-- No local of its own: the file is at Lua 5.1's 200 locals.
eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("BAG_UPDATE")
eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")     -- the end of a batch: the bank read (#419)
eventFrame:RegisterEvent("BANKFRAME_OPENED")
eventFrame:RegisterEvent("BANKFRAME_CLOSED")
eventFrame:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
eventFrame:RegisterEvent("BANK_TABS_CHANGED")
eventFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
eventFrame:RegisterEvent("MAIL_SHOW")
eventFrame:RegisterEvent("MAIL_INBOX_UPDATE")
eventFrame:RegisterEvent("MAIL_CLOSED")          -- never seen on Forever; the HIDE below closes
eventFrame:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
eventFrame:RegisterEvent("MAIL_SEND_SUCCESS")
eventFrame:RegisterEvent("MAIL_FAILED")
-- Auctions (#505). The interaction manager's Auctioneer SHOW/HIDE come in the
-- same frame as these (measured), so these alone open and close a visit.
eventFrame:RegisterEvent("AUCTION_HOUSE_SHOW")
eventFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
eventFrame:RegisterEvent("OWNED_AUCTIONS_UPDATED")
eventFrame:RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED")
eventFrame:RegisterEvent("AUCTION_CANCELED")
eventFrame:RegisterEvent("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION")
eventFrame:SetScript("OnEvent", function(self, event, arg1, arg2, arg3)
    if event == "MAIL_SHOW" then
        OnMailShow()
    elseif event == "MAIL_INBOX_UPDATE" then
        OnMailInboxUpdate()
    elseif event == "MAIL_CLOSED" then
        OnMailClosed()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        OnInteractionHide(arg1)
    elseif event == "MAIL_SEND_SUCCESS" then
        OnMailSendSuccess()
    elseif event == "MAIL_FAILED" then
        OnMailFailed()
    elseif event == "AUCTION_HOUSE_SHOW" then
        Auctions.OnShow()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        Auctions.OnClosed()
    elseif event == "OWNED_AUCTIONS_UPDATED" then
        Auctions.Scan()
    elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
        Auctions.OnCreated(arg1)
    elseif event == "AUCTION_CANCELED" then
        Auctions.OnCanceled(arg1)
    elseif event == "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION" then
        Auctions.OnNotification(arg1, arg3)
    elseif event == "PLAYER_LOGIN" then
        C_Timer.After(1, BootstrapPlugin)
    elseif event == "BAG_UPDATE" then
        OnBagUpdate(arg1)
    elseif event == "BANKFRAME_OPENED" then
        OnBankOpened()
    elseif event == "BANKFRAME_CLOSED" then
        OnBankClosed()
    elseif event == "PLAYERBANKSLOTS_CHANGED" then
        if isBankOpen then bankDirty = true; ScheduleBank() end
    elseif event == "BAG_UPDATE_DELAYED" then
        OnBagUpdateDelayed()
    elseif event == "BANK_TABS_CHANGED" then
        OnBankTabsChanged(arg1)
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        local id, success = arg1, arg2
        -- Ours to wait for: an item we asked about, or the one a resting mouse
        -- shows as a fallback, which a cached name never asked about (#578).
        local hovered = AT_WB.hoverFallback and AT_WB.hoverEntry and AT_WB.hoverEntry.id == id
        if id and success and (requestedIDs[id] or hovered) then
            requestedIDs[id] = nil
            if AT_WB.isActive then
                if self._metaTimer then self._metaTimer:Cancel() end
                self._metaTimer = C_Timer.NewTimer(0.2, function()
                    self._metaTimer = nil
                    if AT_WB.isActive and AT_WB.RequestRefresh then AT_WB.RequestRefresh() end
                end)
            end
        end
    end
end)

-- Loaded on demand after login (the usual path: the core loads enabled plugins
-- from its PLAYER_LOGIN handler), so PLAYER_LOGIN will not fire for us again.
if IsLoggedIn() then
    C_Timer.After(1, BootstrapPlugin)
end
