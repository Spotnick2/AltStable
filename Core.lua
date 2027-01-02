AltStable = AltStable or {}

-- Retail-API adapter; see Compat.lua.
local GetItemInfo = AltStable.API.GetItemInfo
AltStableDB = AltStableDB or {}

-- What every way to take a portrait says about the Companion: the screenshots
-- become a portrait only through it, so without it a capture is two screenshots
-- and nothing more (owner's call, #124). One wording, used by the sheet's
-- capture button, the auto-capture option, its toggle and its slash reply.
-- Here because SheetUI loads before Capture.lua.
AltStable.COMPANION_NEEDED_PLAIN = "Needs AltStable Companion, the free Windows app that turns "
    .. "the screenshots into portraits - without it, these are only screenshots."
AltStable.COMPANION_NEEDED = "|cffffd100" .. AltStable.COMPANION_NEEDED_PLAIN .. "|r"

-- Who is shown the Companion's features at all (#779): players who can't run it
-- (a Mac), or don't want it, were still reminded of it.
--
-- Found: the client loaded a folder the Companion writes. Read when asked, not at
-- load: both folders load after this addon. Never a mark in our SavedVariables:
-- the client writes that file over at logout.
function AltStable.CompanionFound()
    return rawget(_G, "AltStableCutoutManifest") ~= nil or rawget(_G, "AltStableLogsData") ~= nil
end

-- Whether it has a version for this system. The one place to add a system
-- (IsMacClient, once AltStableCompanion#115 ships).
function AltStable.CompanionRunsHere()
    return not IsWindowsClient or IsWindowsClient() == true
end

-- The capture button, the hints and mentions, automatic captures and an empty
-- Performance view: all or none. The player's choice first (Options, on unless
-- unticked), then its files, which count on any system: they may be a copy.
function AltStable.CompanionShown()
    if AltStableConfig and AltStableConfig.companionShown == false then return false end
    return AltStable.CompanionFound() or AltStable.CompanionRunsHere()
end

function AltStable.SetCompanionShown(on)
    AltStable.SetConfigValue("companionShown", on and true or false)
    if AltStable.ApplyCompanion then AltStable.ApplyCompanion() end
    if AltStable.PaintPortraitHint then AltStable.PaintPortraitHint() end
    if AltStable.EvaluateAutoCapture then AltStable.EvaluateAutoCapture() end
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

------------------------------------------------------------
-- DB cleanup — wipes all entries except the current character,
-- then rescans and requests fresh data from all peers.
-- This is the nuclear option for clearing corruption.
------------------------------------------------------------

local function CleanupDB()
    local guid = UnitGUID("player")

    -- Keep only the current character's entry
    local kept = 0
    for k in pairs(AltStableDB) do
        if k ~= guid then
            AltStableDB[k] = nil
        else
            kept = 1
        end
    end

    -- Rescan current character to make sure we have fresh data
    if AltStable.ScanCharacter then
        AltStable.ScanCharacter()
    end

    -- Plugins keep their own per-character stores keyed by the same guids, and
    -- their own stale-reject guards would refuse the re-pull below, so they get
    -- cleared with us.
    for _, plugin in ipairs(AltStable.plugins or {}) do
        if plugin.OnCleanup then pcall(plugin.OnCleanup, guid) end
    end

    -- We just wiped the DB, so forget every peer's delta watermark — the next
    -- request must pull a FULL database again, not just deltas.
    if AltStable.ResetPeerWatermarks then AltStable.ResetPeerWatermarks() end

    return kept
end

------------------------------------------------------------
-- Constants
------------------------------------------------------------

local PREFIX = "ALTSTABLE"
local MSG_CHAR = "CHAR"
local MSG_REQUEST = "REQ"
local MSG_CHUNK = "CHUNK"
local MSG_DONE = "DONE"

-- Protocol version — bump this whenever the serialization format or
-- field set changes in a way that would corrupt an older client's DB.
-- Both sides must match to exchange data. Old clients see an unknown
-- command string and silently drop the packet.
--
-- v3 → v4: chunked transmission now embeds a sequence number and total
--          chunk count in each CHUNK message, so the receiver can
--          reassemble in order and detect dropped packets.
-- v4 → v5: chunk bodies are now base64-encoded.  This eliminates
--          deterministic byte-mangling we were seeing on the addon
--          channel (most likely whitespace-/control-char normalization
--          somewhere in the chat pipeline) — encoding to base64 means
--          the wire bytes are pure printable ASCII from the
--          [A-Za-z0-9+/=] alphabet, none of which any sane chat
--          pipeline rewrites.  Receiver decodes back to bytes before
--          checksum validation.
-- v5 → v6: each CHUNK/DONE carries a per-stream id (sid) so the receiver keeps
--          concurrent / retried streams from the same sender in separate
--          reassembly buffers instead of clobbering one shared buffer.
-- v6 → v7: the whole payload is now deflate-compressed (LibDeflate) and
--          WoW-addon-channel encoded, replacing the hand-rolled base64. Chunks
--          carry opaque encoded bytes (byte-split, not line-aligned). The
--          checksum is computed over the encoded stream. Huge size win on the
--          repetitive recipe payload.
local PROTOCOL_VERSION = "8"
local MSG_REQUEST_V = MSG_REQUEST .. PROTOCOL_VERSION   -- "REQ8"
local MSG_DONE_V    = MSG_DONE    .. PROTOCOL_VERSION   -- "DONE8"
-- The chunk format's own version, which moves independently of
-- PROTOCOL_VERSION: v7 and v8 both use CHUNK5, because the payload changed
-- while the framing did not.
local CHUNK_VERSION = "5"
local MSG_CHUNK_V   = MSG_CHUNK   .. CHUNK_VERSION     -- "CHUNK5"

-- Compression codec (loaded before Core.lua in the .toc).
local LibDeflate = LibStub and LibStub:GetLibrary("LibDeflate", true)
-- The level a sync payload is deflated at, all in one frame (#669). Level 8,
-- AltTracker's, ran too long in game on a full database: measured offline,
-- 0.76 s for 170 KB at 8 and 0.13 s at 5, for about 8% more bytes. A receiver
-- inflates any level, so this changes nothing on the wire.
local SYNC_DEFLATE = { level = 5 }
-- Level 5's bytes can cross Battle.net's cap where level 8's did not (Codex,
-- #670). A full database refused as too large by at most this much is deflated
-- again at 8 on the next frame: what fitted before still goes, and only those
-- databases pay level 8's time, as every one did before.
local SYNC_DEFLATE_TIGHT = { level = 8 }
local SYNC_TIGHT_MARGIN  = 1.15

-- WoW addon messages are capped at 255 bytes.
-- Wire packet format: "CHUNK5|<sid>|<seq>/<total>|<encoded-bytes>"
--   The body is opaque compressed+encoded bytes (no base64 expansion). The
--   header "CHUNK5|<sid>|<seq>/<total>|" is NOT fixed — sid grows with the
--   session's stream count and seq/total grow with the payload's chunk count,
--   so a naive 23-byte assumption underestimates it. Reserve a generous 35
--   bytes (covers e.g. "CHUNK5|99999999|99999/99999|" = 28) so header+body can
--   never exceed 255. That matters because ChatThrottleLib *errors* on an
--   oversize message (C_ChatInfo.SendAddonMessage returns a result code
--   instead), which would abort the whole send. 255 - 35 = 220.
local MAX_CHUNK = 220

-- Stream id, one per ChunkAndSendPayload call. Seeded from the clock, not 0,
-- so ids stay distinct across a /reload: a counter that restarted at 1 handed
-- a peer "stream 1" again within seconds (#58). Up to 8 digits; MAX_CHUNK's
-- header budget allows "CHUNK5|99999999|99999/99999|". Receivers parse any
-- %d+, so nothing on the wire changes.
local streamCounter = (time() % 1000000) * 100
-- When a DONE arrives but the buffer isn't complete, wait this long for
-- late/reordered chunks before declaring the stream incomplete. Prevents a
-- DONE that overtook an in-flight chunk from triggering a needless resync.
local CHUNK_DONE_GRACE      = 2     -- seconds

-- incomingBuffers[senderShort] = {
--   chunks = { [seq] = chunkBody, ... },   -- sparse; receiver fills as packets arrive
--   total  = N,                            -- total chunks announced (latest seen)
-- }
-- A sequenced reassembly buffer.  Replaces the previous single-string
-- buffer because chunks can arrive out of order on the addon channel
-- and silent reordering was producing checksum mismatches.
local incomingBuffers = {}
-- Streams refused at their first packet, by buffer key (#61): the rest of the
-- stream stays refused even if consent arrives half way - an Allow clicked
-- while a push is still arriving must not start a buffer from its middle.
local refusedStreams = {}

-- Which protocol a command string belongs to, and whether we can speak it.
--
-- The version rides in the command's numeric suffix (REQ8, DONE8, CHUNK5), and
-- an unversioned command is v1 - the first release. Parsing it beats listing
-- every old string: the lists stopped at REQ6 and DONE6, so a v7 peer's DONE
-- matched nothing and was dropped in SILENCE. Its chunks had already been
-- buffered (CHUNK5 is shared by v7 and v8), so the user saw a stalled sync or
-- nothing at all, never "outdated addon version" - and v8 would have needed the
-- same fix again when v9 ships.
--
-- Returns the version, or nil when the command is not one of ours.
local function CommandVersion(cmd, base)
    if type(cmd) ~= "string" then return nil end
    local suffix = cmd:match("^" .. base .. "(%d*)$")
    if not suffix then return nil end
    return tonumber(suffix) or 1
end

-- Set of senders we've already nagged about being on an outdated
-- protocol version, to avoid spamming the chat frame on every chunk.
local outdatedSenders = {}

-- Per-sender count of how many times we've auto-requested a resync
-- after detecting missing chunks.  Capped at 2 to prevent loops if
-- a peer is fundamentally broken.  Reset to nil after a successful
-- DONE.
local autoRetryCounts = {}

-- Per-peer time of the last sync request we sent.  Used to throttle
-- duplicate requests — if /alts is run again before the first sync
-- completes, or two events fire close together (PLAYER_LOGIN +
-- CHAT_MSG_SYSTEM peer-online), we don't want to spam REQ messages.
-- Keyed by peer name (no realm suffix).
local lastRequestedAt = {}
local REQUEST_THROTTLE = 300  -- 5 minutes between automatic re-requests

-- A plugin's data dropped while the plugin was not loaded (#449): switched off
-- through WoW's AddOns list, a reply still carried its blob, nobody took it,
-- and the reply still advanced our watermark past it. The saved mark,
-- AltStableConfig.missedPluginPulls = { [pluginId] = { [guid] = { peer = AuthKey,
-- short = PeerShort, tries = n } } }, says whose data, from whom. A new miss
-- for the same character replaces its entry (tries back to 0).
--
-- Recovery is best-effort and never touches ordinary sync: no watermark is
-- lowered, deleted or held, and the login pull and every later request use the
-- saved watermark as before (Codex reviews of #465: a full reply over the
-- library's 32 KB never comes, and must not stall the deltas that fit). Once a
-- session, ~10 s after the first marked plugin registers (after the login
-- pull), each current sync target with entries of a loaded plugin gets ONE
-- extra request with watermark 0, outside the throttle (neither checked nor
-- written, so a failed one never suppresses an ordinary pull). Leaving, it
-- counts a try on those entries. An entry clears only when a loaded plugin
-- receives a non-empty blob for that character from the entry's own peer (a
-- blob from another peer can be older). It is dropped after MAX_RECOVERY_TRIES
-- requests left without it clearing (that peer no longer has that data: its
-- plugin is off there, say) at the next registration, when the character is
-- forgotten, and at registration when the core has no named record of it.
-- A peer that becomes reachable later in the session - found on Battle.net,
-- or come online - gets its own recovery request ~10 s after its ordinary
-- pull (Codex review of #465). At most one per peer per session
-- (recoveryDone, by AuthKey; recoveryPlanned keeps one timer per peer).
-- A request that could not reach the peer doesn't count (Codex review of
-- #465): the startup pass can ask a whitelisted peer that is still offline. A
-- refusal at send, or the unreachable signal within UNREACHABLE_ECHO of it
-- leaving, marks the peer "unreachable" and gives back the try it counted
-- (recoveryCounted: what each request that left counted). Such a peer gets
-- its recovery once it shows it is reachable - come online, or found on
-- Battle.net - not from another startup pass.
-- Declared: a marked peer that isn't a sync target when its turn comes gets no
-- recovery request - its entries wait for it to be one, bounded by the drop
-- rules.
local recoveryDone, recoveryPlanned, recoveryCounted = {}, {}, {}
local ScheduleRecoveryFor   -- defined with RecoverMissedPulls; called from discovery
local MAX_RECOVERY_TRIES = 3
local RECOVERY_DELAY = 10

-- Sync-scope epoch. Watermarks belong to the REQUESTER: a peer asks us for
-- changes since its own watermark for us. So when a setting widens WHICH
-- characters we send (sendAllAccounts, accountNumber), the newly eligible ones
-- - stamped long before that watermark - would be filtered out of every delta
-- the peer asks for. The fix has to be here, on the reply side: the first reply
-- to each peer after a scope change ignores its watermark and sends everything.
-- (Resetting our OWN watermarks, the first attempt, fixed nothing for anyone and
-- forced a pointless full pull from every peer.)
--
-- Persisted, not session state: a scope change made while a peer is offline,
-- followed by a quit before that peer asks, must still be honoured next
-- session - otherwise the newly eligible characters stay filtered indefinitely.
-- So the generation and each peer's "answered in full at generation N" live in
-- AltStableConfig. (Which persisted nothing through 1.60.1.69977 (#23) - but the
-- logic is correct, and becomes durable the moment SavedVariables load.)
--
-- Limit, stated rather than solved: a peer is marked served when its full reply
-- goes out: over Battle.net, when the library reports it sent (refused, or
-- failed on the way, it stays owed, #422), unless it was too large: that one is
-- spent, so the deltas that fit still go. A whispered stream counts once its
-- last message leaves; if it is then lost, the next request gets a delta again.
-- `/alts sync <name>` always sends in full and recovers it.
local function ScopeGeneration()
    AltStableConfig = AltStableConfig or {}
    return tonumber(AltStableConfig.syncScopeGeneration) or 0
end
function AltStable.OnSyncScopeChanged()
    AltStable.SetConfigValue("syncScopeGeneration", ScopeGeneration() + 1)
end

-- Answer a request. Everything that MUTATES on behalf of a peer lives here
-- rather than in the handler, because the handler now has paths that do not
-- serve: marking a peer "answered in full at generation N" for a request we
-- then refused would consume the scope change and silently drop the newly
-- eligible characters from every later delta.
local ServeSyncRequest       -- forward: defined once SendFullDatabase exists
local RememberPendingRequest

-- Stale-buffer cleanup.  If a sender's stream gets cut off mid-flight
-- (DC, /reload on their end, sender ran out of credits to keep sending,
-- etc.) we'd otherwise hold onto a partial buffer forever.  Every 60s
-- we sweep buffers whose lastTouched is older than 120s and drop them.
-- The threshold is generous because the rate-limited sender now paces
-- at ~1 chunk/sec, so a 100-character DB takes ~2 minutes legitimately.
C_Timer.NewTicker(60, function()
    local now = time()
    for key, buf in pairs(incomingBuffers) do
        if buf.lastTouched and (now - buf.lastTouched) > 120 then
            incomingBuffers[key] = nil
        end
    end
    for key, at in pairs(refusedStreams) do
        if (now - at) > 120 then refusedStreams[key] = nil end
    end
end)

------------------------------------------------------------
-- Checksum — simple additive hash over payload bytes.
-- Returns a hex string. Computed over the full reassembled
-- buffer so the receiver can detect corruption or truncation.
------------------------------------------------------------

local function ComputeChecksum(str)
    local h = 0
    for i = 1, #str do
        h = (h * 31 + string.byte(str, i)) % 0xFFFFFFFF
    end
    return string.format("%08X", h)
end

------------------------------------------------------------
-- Chat output  (declared before ValidateIncoming, which calls it)
------------------------------------------------------------

-- Exposed as AltStable.Print below: the UI and the plugins need the same
-- prefix, and a guarded "if AltStable.Print then" that is never true prints
-- nothing while looking like it works.
local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable]|r " .. msg)
end
AltStable.Print = Print

-- A row bound to something else under a resting mouse (the list scrolled, its
-- state changed) gets no OnEnter, so its tooltip kept the old lines (#702).
-- Called once the row is bound: `draw` is its OnEnter, `data` what it now shows
-- (nil: nothing left to say, and the tooltip goes).
function AltStable.RefreshHover(frame, draw, data)
    if not GameTooltip:IsOwned(frame) then return end
    if data and frame:IsShown() then draw(frame) else GameTooltip:Hide() end
end

-- The sync's routine lines (#603): kept, the last SYNC_LOG_MAX with their
-- time, for /alts synclog, and printed only when Options says so ("Show sync
-- activity in chat", off unless chosen). What needs the player - a question,
-- a version to update, a sync they typed - still goes through Print.
local SYNC_LOG_MAX = 50
local syncLog = {}
-- typed: the line answers a sync the player typed, so it shows in chat too.
local function SyncLog(msg, typed)
    syncLog[#syncLog + 1] = { at = time(), msg = msg }
    if #syncLog > SYNC_LOG_MAX then table.remove(syncLog, 1) end
    if typed or (AltStableConfig and AltStableConfig.syncChat == true) then Print(msg) end
end
AltStable.SyncLog = SyncLog
function AltStable.SyncLogLines() return syncLog end

-- Live sync (#603): two of the player's own accounts online at once stay in
-- step. The state the sender and the receiver keep, here because the stamping
-- below (TouchCharacter) feeds it. See LibSync.LiveTick for the whole story.
--   seq      - a count of this session's local writes (TouchCharacter,
--              MarkLocalChange); never an incoming record's
--   movedAt  - when seq last moved
--   send[k]  - per own account: { guid, sentSeq, pendingSince, triedAt, sending }
--   recv[k]  - per own account: { guid, name, owed, served, freshAt, req, tries, nextAt }
local Live = { seq = 0, movedAt = 0, send = {}, recv = {} }
AltStable._live = Live
local function LiveBump()
    Live.seq = Live.seq + 1
    Live.movedAt = time()
end

-- Whether live sync is on: Options, under the Battle.net box, off unless
-- chosen (owner, 2026-12-02), and only with Battle.net sync on.
function AltStable.LiveSyncOn()
    local cfg = AltStableConfig or {}
    return cfg.liveSync == true and cfg.bnetSync ~= false
end

------------------------------------------------------------
-- Character totals: what the sheet's footer shows (#123)
------------------------------------------------------------
-- One piece of arithmetic behind both the footer and the public GetTotals()
-- (PublicAPI.lua), so a bar showing "total gold" and the sheet cannot disagree.
-- It lives HERE, internal, rather than in PublicAPI: the footer must not depend
-- on a function other addons can see and overwrite, nor on a later file loading.
--
-- Which characters count is the GRID's rule - any record with a name - with
-- hidden ones left out and counted separately. A forgotten character normally
-- has no record at all; one that has a record again (the player logged into it
-- after forgetting it, and the scan rewrote it) is listed by the grid, so it is
-- counted here too, or the footer and the rows above it would disagree.
--
-- Low-level bank alts count: they hold gold, and the total is expected to match
-- other addons (ElvUI, etc.) that count them. A character whose money is
-- UNREADABLE (a secret value, see Compat.lua) is counted as unknown, not as 0:
-- counting it as zero would present the sum as the whole account's gold while
-- silently leaving one character out.
--
-- `mail` is the gold those characters have in the mail (#604, MailGold.lua),
-- apart from `money`, the gold they carry. The footer, the gold tooltip and the
-- broker show the two together.
--
-- `filter` (optional, the gold scope's, #600): a character it refuses is left
-- out of every number and counted apart, as `others` characters holding
-- `othersMoney` (known amounts) with `othersUnknown` unreadable. Without one,
-- the table is the footer's and GetTotals()'s, those fields absent.
--
-- "Show only this ruleset's characters" (#680, Config.lua): the grid doesn't
-- list the other rulesets' characters, so nothing here counts them either; they
-- are counted in `otherRuleset` alone (0 with the switch off). Not `hidden`,
-- which is the player's own Hide.
function AltStable.CharacterTotals(filter)
    local Plain = AltStable.API.PlainNumber
    local mail = AltStable.MailGold and AltStable.MailGold.All() or {}
    local t = { money = 0, mail = 0, unknown = 0, characters = 0, hidden = 0, otherRuleset = 0, levels = 0,
                played = 0, playedUnknown = 0 }
    if filter then t.others, t.othersMoney, t.othersMail, t.othersUnknown = 0, 0, 0, 0 end
    for guid, char in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do
        if type(char) == "table" and char.name then
            if AltStable.IsCharacterHidden and AltStable.IsCharacterHidden(char.guid) then
                t.hidden = t.hidden + 1
            elseif AltStable.IsCharacterOnOtherRuleset and AltStable.IsCharacterOnOtherRuleset(char.guid, char) then
                t.otherRuleset = t.otherRuleset + 1
            elseif filter and not filter(char) then
                t.others = t.others + 1
                t.othersMail = t.othersMail + (mail[guid] or 0)
                local m = Plain(char.money)
                if m == nil then t.othersUnknown = t.othersUnknown + 1 else t.othersMoney = t.othersMoney + m end
            else
                t.characters = t.characters + 1
                t.mail = t.mail + (mail[guid] or 0)
                t.levels = t.levels + (Plain(char.level) or 0)
                local m = Plain(char.money)
                if m == nil then t.unknown = t.unknown + 1 else t.money = t.money + m end
                -- Time played (#378): live for the one being played.
                local p = AltStable.PlayedNow and (AltStable.PlayedNow(char)) or nil
                if p == nil then t.playedUnknown = t.playedUnknown + 1 else t.played = t.played + p end
            end
        end
    end
    return t
end

-- The gold scope (#600): gold can't move between rulesets (mail doesn't cross
-- them), so a player may want the gold they can spend here, not a sum across
-- PvE and PvP. Options' "Count only this ruleset's gold" (goldRulesetOnly,
-- off by default, not synced) narrows the data source's text and every gold
-- tooltip, with its changes and chart. The sheet's footer and GetTotals()
-- stay account-wide.
--
-- The ruleset to count, or nil for all: nil too while the logged-in
-- character's own can't be read (CurrentRuleset says "Unknown").
function AltStable.GoldScope()
    if not (type(AltStableConfig) == "table" and AltStableConfig.goldRulesetOnly == true) then return nil end
    local r = AltStable.CurrentRuleset and AltStable.CurrentRuleset()
    if r == nil or r == "Unknown" then return nil end
    return r
end

-- The scope as a filter for CharacterTotals and the gold history, or nil for
-- all. A character whose ruleset can't be read (an old record, no realm
-- stored) stays in: leaving its gold out would be a guess too, and a silent one.
function AltStable.GoldFilter()
    local scope = AltStable.GoldScope()
    if not scope then return nil end
    return function(c)
        local r = AltStable.RulesetOf(c)
        return r == scope or r == "Unknown"
    end
end

------------------------------------------------------------
-- The account number
--
-- ONE place that coerces, validates, stores and reports. The Options box and
-- /alts account both go through it: two implementations of one setting drift,
-- and only one of them ever has a test.
--
-- Validated as a positive whole number because the value is compared as a
-- STRING on the wire (SerializeFullDB filters on tostring(charAcct) ~=
-- tostring(myAccount)), so "2.5", "0x10" and "-3" are all storable and none of
-- them mean anything to a peer.
------------------------------------------------------------

-- Re-tag the characters THIS client scanned. char.account is written at scan
-- time, so a change that did not do this would leave every alt on the old value
-- until it was next played: filtered out of account-scoped syncs, while the
-- setting claims to have changed. Peers' records are never touched - they carry
-- their owner's account, not ours.
local function RetagScannedHere(value)
    if type(AltStableDB) ~= "table" then return 0 end
    local n = 0
    for _, c in pairs(AltStableDB) do
        if type(c) == "table" and c.scannedHere
            and tostring(c.account or "") ~= tostring(value) then
            c.account = value
            n = n + 1
        end
    end
    return n
end

-- nil when unset, so callers do not have to know whether "unset" is nil or "".
function AltStable.GetAccountNumber()
    local v = AltStableConfig and AltStableConfig.accountNumber
    if v == nil or v == "" then return nil end
    return v
end

-- Returns ok, message. `text` may be a number, a numeric string, or the word
-- "clear" - clearing is EXPLICIT, never a side effect of an empty box.
function AltStable.SetAccountNumber(text)
    AltStableConfig = AltStableConfig or {}
    local before = AltStable.GetAccountNumber()

    if type(text) == "string" and text:lower():match("^%s*clear%s*$") then
        if before == nil then return false, "No account number was set." end
        AltStable.SetConfigValue("accountNumber", "")
        -- Untag our own records too. Setting a number re-tags them, so clearing
        -- without doing the same leaves this client presenting MIXED
        -- identities: the alts scanned earlier still claim the old account and
        -- are still sent to peers under it, while the next one scanned carries
        -- no account at all - all while the setting reports itself as cleared.
        local cleared = RetagScannedHere("")
        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        if AltStable.RefreshAccountBox then AltStable.RefreshAccountBox() end
        local msg = "Account number cleared."
        if cleared > 0 then
            msg = msg .. " (" .. cleared .. " character(s) on this client untagged.)"
        end
        return true, msg
    end

    -- Validated by SHAPE, not by value: tonumber("0x10") is 16, a perfectly
    -- good positive whole number that nobody typed. Digits only.
    local digits = tostring(text or ""):match("^%s*(%d+)%s*$")
    local num = digits and tonumber(digits)
    if not num or num < 1 then
        return false, "Account number must be a whole number, 1 or more. "
            .. "Usage: |cffffff00/alts account 1|r (or |cffffff00clear|r)."
    end

    if before ~= nil and tostring(before) == tostring(num) then
        return false, "Account number is already " .. num .. "."
    end

    AltStable.SetConfigValue("accountNumber", num)

    local retagged = RetagScannedHere(num)
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
    -- The Options box only reads the stored value when the panel is SHOWN, so a
    -- change made from chat while it is already open leaves a stale number in
    -- it - which blurring the box would then commit straight back over this.
    if AltStable.RefreshAccountBox then AltStable.RefreshAccountBox() end

    local msg = "Account number set to " .. num .. ". It will be included on next scan/sync."
    if retagged > 0 then
        msg = msg .. " (" .. retagged .. " character(s) on this client re-tagged.)"
    end
    return true, msg
end

------------------------------------------------------------
-- Validation — reject incoming records whose immutable
-- fields (class, name) have changed for an existing GUID.
-- Returns true if the record is safe to accept.
------------------------------------------------------------

-- The part of a name no client version disagrees about.
local function FirstName(n)
    return (type(n) == "string" and n:match("^(%S+)")) or n
end
-- Keep our surname when the incoming name is BARE - a peer still reading only
-- UnitName's first return sends "Kalden" for a character we hold as "Kalden
-- Selwyn". That is the half their client dropped, not a change they made.
--
-- Deliberately not "keep the longer one": a genuine rename to a shorter
-- surname ("Kalden Selwyn" -> "Kalden Fox") would then be reverted forever,
-- and we would re-broadcast the stale name. Only the exactly-bare case is
-- treated as a client artefact; every other difference is the peer's to tell
-- us about.
local function KeepFullerName(existing, priorName)
    if not priorName or not existing.name then return end
    local first = FirstName(existing.name)
    if FirstName(priorName) ~= first then return end
    if existing.name ~= first then return end      -- incoming carries a surname: theirs wins
    if priorName == first then return end          -- we had no surname either
    existing.name = priorName
end

local function ValidateIncoming(c, sender)
    if not c or not c.guid then return false end

    local existing = AltStableDB[c.guid]
    if not existing then return true end  -- new character, nothing to conflict

    -- Class should never change for a given GUID
    if existing.class and c.class and existing.class ~= c.class then
        Print("|cffff0000Rejected|r data for " .. (c.name or c.guid) ..
              " from " .. (sender or "unknown") ..
              ": class changed (" .. tostring(existing.class) ..
              " -> " .. tostring(c.class) .. ").")
        return false
    end

    -- The FIRST name should never change for a given GUID. Not the whole
    -- string: 1.60.1.70009 moved the surname into UnitName's second return, so
    -- a client reading only the first sends "Kalden" for the character this
    -- one has on disk as "Kalden Selwyn" - and rejecting that means a
    -- character stops updating until every client has the same addon build.
    -- A genuine mismatch (Kalden -> Zorwen) still fails.
    if existing.name and c.name and FirstName(existing.name) ~= FirstName(c.name) then
        Print("|cffff0000Rejected|r data for GUID " .. c.guid ..
              " from " .. (sender or "unknown") ..
              ": name changed (" .. tostring(existing.name) ..
              " -> " .. tostring(c.name) .. ").")
        return false
    end

    return true
end

-- Our own character name, used to suppress our own broadcast echoes. May be
-- nil this early (file load runs before PLAYER_LOGIN); refreshed in the login
-- handler below so self-suppression is reliable for the session.
-- The full name, surname included: the sender on an addon message carries it,
-- so a half name here stops us recognising our own packets (see below).
local PLAYER_NAME = AltStable.API.PlayerFullName()

------------------------------------------------------------
-- Sync routing — whisper-only to whitelisted characters
-- A peer's name without its realm suffix. Keyed on throughout - watermarks,
-- authorization, buffers - so it sits above all of them rather than beside
-- whichever one happened to need it first.
local function PeerShort(name)
    return (name and name:match("^([^%-]+)")) or name
end

------------------------------------------------------------
-- Sync authorization (#61)
--
-- The request handler used to answer ANY player who sent a REQ. The prefix is
-- public - the addon ships on CurseForge - so it took no discovery: whisper
-- "REQ8|0" and receive every character record we hold. Names, realms, guilds,
-- levels, item levels, gold, mail, lockouts, reputations.
--
-- The whitelist is not a defence and never was. It gates GetSyncTargets, which
-- is whom WE choose to whisper first, and nothing on the request path.
--
-- Nor is the account filter: `accountOnly` only bites when accountNumber is
-- set, and it defaults to "". Until someone runs /alts account <n>, a default
-- install answers a stranger with everything it holds, including characters
-- synced in from the other account. A scope limit, never an authorization.
--
-- So: three answers per peer, following Altoholic's model.
--
--   auto   serve them, no questions
--   never  ignore them
--   ask    the default for someone we have never heard of - tell the player
--          who is asking and serve nobody until they say so
--
-- "ask" is what keeps the ONE-SIDED setup working. Today A whitelists B, A
-- asks, and B answers without ever having heard of A; requiring B to whitelist
-- A first would mean nothing syncs until both sides are configured, which is
-- the friction #58 exists to remove. Asking once preserves the flow and closes
-- the hole.
------------------------------------------------------------

local AUTH_AUTO, AUTH_ASK, AUTH_NEVER = "auto", "ask", "never"
AltStable.AUTH_AUTO, AltStable.AUTH_ASK, AltStable.AUTH_NEVER = AUTH_AUTO, AUTH_ASK, AUTH_NEVER

-- What we will do for this peer, without doing it.
--
-- An explicit answer always wins, including over the whitelist: saying "never"
-- to someone you also whitelisted has to mean never.
--
-- Otherwise our own whitelist counts as consent. Those are the peers the player
-- named as their own, and prompting for characters you configured yourself
-- would be a prompt with one sensible answer. It also means an existing install
-- sees no new prompts for the peers it already syncs with.
-- One key for a peer: the character NAME, case-folded, with any realm suffix
-- dropped.
--
-- Case: WoW whisper targets are case-insensitive, and the rest of the addon
-- (IsWhitelisted, RemoveFromWhitelist, IsPeerOnline) compares with :lower().
-- A gate that did not once stored `/alts deny karvel` under a key the handler
-- never read: it printed "refusing" and went on serving them.
--
-- Realm: on Forever the realms are its rulesets (PvE, PvP, RP, RP-PvP, Hardcore) over
-- one region, and character names - guild names too - are unique across the
-- whole region. A realm suffix says where a character is, never who; "Bob" and
-- "Bob-OtherRealm" cannot be two people. An earlier version kept the realm as
-- part of the identity, which made one person several keys, and folding "our"
-- realm back in made the account-wide AltStableConfig depend on which realm
-- was being played (review of #136). The raw sender is still what we whisper.
local function AuthKey(peer)
    if type(peer) ~= "string" then return nil end
    local name = peer:match("^%s*([^%-]*)")
    name = name and name:match("^(.-)%s*$"):lower()
    if not name or name == "" then return nil end
    return name
end

------------------------------------------------------------
-- Your own other accounts, through Battle.net (#58, #198)
------------------------------------------------------------
-- Whispers stop at the ruleset and the faction (measured, 70124). Battle.net
-- game data between the owner's OWN accounts crosses both (measured: PvP2<->PvE,
-- Horde<->Alliance, both directions). So the owner's other accounts are found
-- through Battle.net and synced over it, with no whitelist and nothing typed.
--
-- LibAccountSync-1.0 does the finding and the proving (docs/SYNC-DISCOVERY.md
-- has the measurements it rests on); "Own accounts through LibAccountSync"
-- below is what AltStable does with it. The legacy channel that did this here
-- (HI8 hellos, CHUNK5/DONE8 over BNSendGameData) is gone (#206).
--
-- Session state only: nothing here is written to SavedVariables.

-- The switch, and Battle.net up. Which C_BattleNet calls exist is the
-- library's business now: it checks its own, and /alts bnet shows them.
local function BNetEnabled()
    AltStableConfig = AltStableConfig or {}
    if AltStableConfig.bnetSync == false then return false end
    if BNFeaturesEnabledAndConnected and not BNFeaturesEnabledAndConnected() then return false end
    return true
end

-- The same accounts through LibAccountSync-1.0 (#198); the rest is in "Own
-- accounts through LibAccountSync" below. One local table: this file's main
-- chunk is close to Lua 5.1's 200-local limit.
--   inst       the library instance, or nil (no library, or a broken one)
--   peers      AuthKey -> { name, guid, realm, faction }: an AltStable message
--              came from them over the library this session - the only thing
--              that says they run it (the library also lists accounts that run
--              only GlassChat, say)
--   seen       AuthKey -> true: known as our own account this session, even
--              after the library stopped listing them
--   announced  AuthKey -> true: "found your other account" said once
--   asked      AuthKey -> true once a request for their data went out over
--              the library, "pending" while one is on its way, else the count
--              of failed tries (LibSync.Fetch). Cleared with the binding.
local LibSync = { peers = {}, seen = {}, announced = {}, asked = {} }

-- A peer heard over the library, while the library still lists that GUID
-- under that name. Stale either way (the account logged off, another
-- character): forgotten, and never trusted as ours again on the old word.
function LibSync.Peer(name)
    local key = AuthKey(name)
    local p = key and LibSync.peers[key]
    if not p or not LibSync.inst or not BNetEnabled() then return nil end
    local ok, listed = pcall(LibSync.inst.Peers)
    if ok and type(listed) == "table" then
        for _, q in ipairs(listed) do
            if q.guid == p.guid and AuthKey(q.name) == key then return p end
        end
    end
    -- The fetch state goes with the binding (Codex, #212): rediscovered, they
    -- are asked for their data again, with a fresh budget.
    LibSync.peers[key], LibSync.asked[key] = nil, nil
    LibSync.PeersChanged()
    return nil
end

-- PublicAPI.lua defines it, as the "OwnAccountPeersChanged" callback (#281):
-- an own account came onto the library, or left it.
function LibSync.PeersChanged()
    if AltStable.OwnAccountPeersUpdated then AltStable.OwnAccountPeersUpdated() end
end

-- Ours: an AltStable message the library proved came from our own account.
local OwnBNetPeer = LibSync.Peer

local function SyncAuthFor(peer)
    AltStableConfig = AltStableConfig or {}
    local key = AuthKey(peer)
    if not key then return AUTH_NEVER end

    local stored = (AltStableConfig.syncAuth or {})[key]
    if stored == AUTH_AUTO or stored == AUTH_NEVER then return stored end

    for _, name in ipairs(AltStableConfig.whitelist or {}) do
        if AuthKey(name) == key then return AUTH_AUTO end
    end
    -- Your own other account, proven by the library this session: trusted like
    -- a whitelist entry. A stored answer - never in particular - came first.
    if OwnBNetPeer(peer) then return AUTH_AUTO end
    return AUTH_ASK
end

-- Told whenever an answer or a pending request changes: the Options list and
-- the prompt queue live in SheetUI and redraw from it. A no-op until then.
local function SyncAuthChanged()
    if AltStable.OnSyncAuthChanged then AltStable.OnSyncAuthChanged() end
end

local function SetSyncAuth(peer, mode)
    local key = AuthKey(peer)
    if not key then return false end
    if mode ~= AUTH_AUTO and mode ~= AUTH_NEVER and mode ~= nil then return false end

    AltStableConfig = AltStableConfig or {}
    local current = AltStableConfig.syncAuth or {}
    local copy = {}
    for k, v in pairs(current) do copy[k] = v end
    local wasNever = copy[key] == AUTH_NEVER
    copy[key] = mode          -- nil clears it, back to whitelist-or-ask
    AltStable.SetConfigValue("syncAuth", copy)
    -- Not announced here: the callers (allow, deny, forget) announce once,
    -- when everything that goes with the answer is done.
    -- Except to other addons (Codex, #282): refusing an own account on the
    -- library, or taking the refusal back, changes whom the own-account
    -- channel reaches, and nothing else would say so - the binding is the
    -- same, so no later message from them does. Coalesced, so it is one call.
    if wasNever ~= (mode == AUTH_NEVER) and LibSync.peers[key] then LibSync.PeersChanged() end
    return true
end

-- Answers stored under a realm-qualified key ("name-realm") are folded into the
-- name. Where two forms land on one key and disagree, NEVER wins: a refusal
-- must not be undone by a tidy-up.
local function MigrateSyncAuthKeys()
    AltStableConfig = AltStableConfig or {}
    local current = AltStableConfig.syncAuth
    if type(current) ~= "table" then return false end
    local merged, changed = {}, false
    for k, v in pairs(current) do
        local nk = AuthKey(k) or k
        if nk ~= k then changed = true end
        if merged[nk] == nil or v == AUTH_NEVER then merged[nk] = v end
    end
    if changed then AltStable.SetConfigValue("syncAuth", merged) end
    return changed
end
AltStable.MigrateSyncAuthKeys = MigrateSyncAuthKeys
AltStable.PeerKey = AuthKey

-- Requests we have not answered yet, keyed by peer: what they asked for, and
-- when. Session state on purpose - an approval given tomorrow should serve
-- tomorrow's request, not replay one from before a relaunch.
local pendingAuth = {}
local PENDING_TTL = 300     -- after this, approving just waits for their next REQ
local NOTICE_EVERY = 60     -- do not narrate every retry of the same request

AltStable.SyncAuthFor = SyncAuthFor

-- Temporary consent (#61): an exchange WE started, with someone we have not
-- answered for good. Session state, keyed by AuthKey.
--
--   receiveUntil  take a stream from them if it STARTS before this - set when we
--                 send them a request (RequestCharacters) or name them in
--                 /alts sync. A stream admitted in time finishes however long
--                 it takes; this bounds the start, not the length.
--   sendUntil     answer their request before this - set ONLY by /alts sync
--                 <name>: typing the name is the consent. A request we merely
--                 sent does not make us serve them.
--
-- NEVER beats all of it (MayServe / MayAdmit check it first).
local consent = {}
local CONSENT_TTL = 600
-- Defined further down (with the streams, and the request sender), used by
-- allow/deny above them.
local DropPeerStreams, NoteRefusedStream, RequestCharacters
local refusedNotified = {}

local function GrantConsent(peer, send, receive)
    local key = AuthKey(peer)
    if not key then return end
    local c = consent[key] or {}
    local untilTime = time() + CONSENT_TTL
    if send then c.sendUntil = math.max(c.sendUntil or 0, untilTime) end
    if receive then c.receiveUntil = math.max(c.receiveUntil or 0, untilTime) end
    consent[key] = c
end

local function ClearConsent(peer)
    local key = AuthKey(peer)
    if key then consent[key] = nil end
end

-- May we answer this peer's request right now?
local function MayServe(peer)
    local mode = SyncAuthFor(peer)
    if mode == AUTH_NEVER then return false end
    if mode == AUTH_AUTO then return true end
    local c = consent[AuthKey(peer) or ""]
    return c ~= nil and (c.sendUntil or 0) >= time()
end

-- May a NEW stream from this peer start now? (A stream already admitted is
-- only ended by NEVER.)
local function MayAdmit(peer)
    local mode = SyncAuthFor(peer)
    if mode == AUTH_NEVER then return false end
    if mode == AUTH_AUTO then return true end
    local c = consent[AuthKey(peer) or ""]
    return c ~= nil and (c.receiveUntil or 0) >= time()
end

AltStable.MayServeSyncPeer = MayServe
AltStable.MayAdmitSyncPeer = MayAdmit
AltStable.GrantSyncConsent = GrantConsent

-- Every peer we hold an explicit answer for, sorted, for Options and /alts auth.
function AltStable.SyncAuthList()
    AltStableConfig = AltStableConfig or {}
    local out = {}
    for key, mode in pairs(AltStableConfig.syncAuth or {}) do
        out[#out + 1] = { name = key, key = key, mode = mode }
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- Peers who have asked and are still waiting on an answer.
--
-- Expired entries are DROPPED here rather than merely skipped: nothing else
-- removes one that is never allowed or denied, so every stranger who ever asks
-- would otherwise leave a permanent entry behind for the session. Same reason
-- the stale-buffer sweeper exists.
function AltStable.PendingSyncRequests()
    local out = {}
    local now = time()
    local dropped = false
    for key, req in pairs(pendingAuth) do
        if now - (req.at or 0) > PENDING_TTL then
            pendingAuth[key] = nil
            dropped = true
        else
            out[#out + 1] = { name = req.name or key, key = key, at = req.at }
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    if dropped then SyncAuthChanged() end
    return out
end

------------------------------------------------------------

-- Returns a list of {channel, target} pairs to send to.
-- Only contacts whitelisted characters via whisper.
-- Guild broadcast is disabled for now (alt tracker, not guild tracker).
local function GetSyncTargets()
    AltStableConfig = AltStableConfig or {}

    local whitelist = AltStableConfig.whitelist or {}
    local targets, seen = {}, {}
    -- Your own other accounts on the library (#58, #198) count too, so the
    -- login sync, a bare /alts sync and /alts cleanup reach them with no
    -- whitelist: "BNET", the library route to them - or, whitelisted,
    -- "WHISPER", which still takes the library and keeps the whisper the
    -- player configured for when the library refuses (as SyncChannelFor).
    -- One entry per peer: whitelisted AND found is one target.
    if BNetEnabled() then
        local listed = {}
        for _, name in ipairs(whitelist) do listed[AuthKey(name) or ""] = true end
        for key, p in pairs(LibSync.peers) do
            if not seen[key] and LibSync.Peer(p.name) and SyncAuthFor(p.name) ~= AUTH_NEVER then
                seen[key] = true
                table.insert(targets, { channel = listed[key] and "WHISPER" or "BNET", target = p.name })
            end
        end
    end
    -- "Refuse them for good" has to mean both directions. Gating only the
    -- inbound request left a denied peer on the whitelist, so every login
    -- still whispered them a REQ and /alts cleanup still pushed them the
    -- whole database - which is the thing the player just refused.
    for _, name in ipairs(whitelist) do
        if not seen[AuthKey(name) or ""] and SyncAuthFor(name) ~= AUTH_NEVER then
            table.insert(targets, { channel = "WHISPER", target = name })
        end
    end

    return targets
end

------------------------------------------------------------
-- Retired fields
--
-- Character fields a previous build wrote that nothing reads any more. Removing
-- the producer is not enough: stored records keep them, and sync would carry
-- them between accounts indefinitely. So they are purged from the database at
-- login, never sent, and dropped on receipt from a peer that still has them.
------------------------------------------------------------

local RETIRED_FIELDS = {
    prof_Jewelcrafting = true, profmax_Jewelcrafting = true,   -- not a Vanilla profession
    stat_haste = true, stat_resilience = true,                 -- no Vanilla equivalent
    -- stat_crit is OFF this list now, which is what the note here asked for:
    -- "when the Roster port adds a build-verified producer, take these two off
    -- the list". GetCritChance has a verified producer - observed live on
    -- 1.60.1.70009 reporting 1.66% for a level 18 gnome warlock, which is a
    -- real value and not a rating-derived zero.
    --
    -- stat_hitpct is OFF this list too, now, and the measurement is what did it.
    --
    --     /run print(GetHitModifier and GetHitModifier() or "ABSENT")
    --     0
    --
    -- MEASURED on 1.60.1.70009. Not "ABSENT" and not nil: the function exists,
    -- is callable, and returns a number. That resolves the ambiguity this note
    -- used to hedge on - "the row did not render" was equally consistent with a
    -- missing function and a genuine zero, and it was the zero.
    --
    -- So there is a build-verified producer, which is exactly the condition this
    -- note set. What is STILL unobserved is a NONZERO reading: it reports the
    -- bonus hit from gear, and the character measured had none. That is handled
    -- in the display rather than here - the Roster row has no allowZero, so it
    -- appears only for a character that actually has some - and it is not a
    -- reason to keep purging a field the client will answer for.
    spec = true, specIcon = true,   -- the talent-tab API is gone on Forever; always ""
    -- The reference-screenshot marker. It told the retired armory pipeline which
    -- screenshot was fresh; the two-shot capture (#89) records to its own
    -- store, so nothing has read this since, and it only rode the wire.
    refshot_ts = true,
}
-- The TBC reputation slugs. Standings are rep_<factionID> now (Reputations.lua).
for _, slug in ipairs({ "aldor", "scryer", "shatar", "lowercity", "cenarion", "consortium",
                        "keepers", "sporeggar", "honorhold", "thrallmar", "kurenai", "maghar",
                        "ogrila", "skyguard", "netherwing", "ashtongue", "scaleofsands",
                        "shatteredsun", "violeteye" }) do
    RETIRED_FIELDS[slug] = true
end

local function PurgeRetiredFields()
    for _, c in pairs(AltStableDB or {}) do
        if type(c) == "table" then
            for k in pairs(RETIRED_FIELDS) do c[k] = nil end
        end
    end
end

------------------------------------------------------------
-- Ownership provenance (#281)
--
-- Whose character a record is, for other addons (docs/PUBLIC-API.md):
--   self         this client scans it (scannedHere)
--   own-account  our own other account, proven by LibAccountSync, said it
--                scans it there - first-hand, in the ==MINE1== line below
--   third-party  anything else: a whitelisted friend's, a record relayed by
--                anyone (our own account included), an unknown sender's
-- The `account` label, a field on a received record and roster membership
-- are never ownership: a peer can type or send any of them.
--
-- Stored on the record as provKind / provAt (when it was established) /
-- provVia (the own account that said so). It only ever moves up: a later
-- sync from a third party says nothing about who owns the character.
--
-- One table, not several locals: this file's main chunk is close to Lua
-- 5.1's 200-local limit.
------------------------------------------------------------
local Provenance = {
    -- After the last record, like ==CAMPS1== and ==NOW==: an older parser
    -- collects it into a record block that never closes, and drops it. So it
    -- is additive, with no PROTOCOL_VERSION bump.
    LINE = "==MINE1==",
    -- What THIS client knows about a record, never a peer's to tell: never
    -- sent, and dropped on receipt. Before #281 a peer sending
    -- "scannedHere:1" had it merged, and ShouldMerge then guarded that
    -- peer's record as our own scan.
    -- changedAt (#422) is when the record last changed HERE, by our clock:
    -- it only picks what a delta sends (SerializeFullDB).
    LOCAL_ONLY = { scannedHere = true, provKind = true, provAt = true, provVia = true,
                   changedAt = true },
}

-- The line our own other account gets: every character this client scans.
-- All of them, not only the records in this reply, so a delta that carries
-- none of them still establishes the ones the peer already holds.
function Provenance.Line()
    local guids = {}
    for guid, c in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do
        if type(c) == "table" and c.scannedHere and type(guid) == "string"
            and not guid:find("[,\n]") then
            guids[#guids + 1] = guid
        end
    end
    if #guids == 0 then return nil end
    table.sort(guids)
    return Provenance.LINE .. table.concat(guids, ",")
end

-- The line from `sender`, ALREADY proven our own account by the caller.
-- Marks the records we hold that it scans; one we do not hold is skipped
-- (the next sync brings it), and our own scan stays "self". Returns how many
-- changed.
function Provenance.Apply(line, sender)
    local n = 0
    for guid in line:sub(#Provenance.LINE + 1):gmatch("[^,]+") do
        local c = AltStableDB[guid]
        if type(c) == "table" and not c.scannedHere and c.provKind ~= "own-account" then
            c.provKind, c.provAt, c.provVia = "own-account", time(), sender
            n = n + 1
        end
    end
    return n
end

-- Whether a slot's item string (gearstr_, #281) describes the item the record
-- says is worn: the same item id, and when the record has its enchant and gems
-- (gearmod_), the same ones. An older client relays a string it cannot clear
-- on a later merge, so a string that disagrees is stale and never trusted.
-- GetCharacterGear (PublicAPI.lua) and the Roster's hover (#486) both ask.
function AltStable.GearStringMatches(str, id, mod)
    if type(str) ~= "string" or str == "" or not id then return false end
    local f = {}
    for v in (str:gsub("^item:", "") .. ":"):gmatch("([^:]*):") do f[#f + 1] = v end
    if tonumber(f[1]) ~= id then return false end
    if type(mod) == "string" and mod ~= "" then
        local ench, _, g1, g2, g3 = mod:match("^(%d+):([^:]*):(%d+):(%d+):(%d+)$")
        if ench and (tonumber(f[2]) or 0) ~= tonumber(ench) then return false end
        if g1 and ((tonumber(f[3]) or 0) ~= tonumber(g1) or (tonumber(f[4]) or 0) ~= tonumber(g2)
                   or (tonumber(f[5]) or 0) ~= tonumber(g3)) then return false end
    end
    return true
end

-- What a record says is worn (#281, AS-003): the item ids, item strings and
-- enchant/gem fields, slot by slot - everything GetCharacterGear's slot state
-- reads (a new enchant under a stale string turns the slot unknown; Codex,
-- PR #283). A merge that changes it is a gear change other addons hear about
-- ("GearChanged", PublicAPI.lua); the scanner reports its own.
function Provenance.GearSig(c)
    local parts = {}
    for i, slot in ipairs(AltStable.GEAR_SLOTS or {}) do
        parts[i] = tostring(c["gearid_" .. slot.key]) .. "=" .. tostring(c["gearstr_" .. slot.key])
                   .. "/" .. tostring(c["gearmod_" .. slot.key])
    end
    return table.concat(parts, ",")
end

function Provenance.GearMerged(guid, before, c)
    if Provenance.GearSig(c) ~= before and AltStable.GearUpdated then AltStable.GearUpdated(guid) end
end

-- PublicAPI.lua defines it, as the "ProvenanceChanged" callback. Scanner.lua
-- calls it too, for a character marked "self".
function Provenance.Changed()
    if AltStable.ProvenanceUpdated then AltStable.ProvenanceUpdated() end
end

-- Hand each plugin its own blob for an ACCEPTED character, then drop the
-- carrier field so it never reaches the database or the wire.
-- independentOnly: the record itself lost the merge (ShouldMerge), so only a
-- plugin that versions its own data (plugin.independentStamp) gets its blob -
-- its own stamp decides, and the core record is still not touched. That is how
-- a store switched on after the fact, on a PC whose own alts' core records are
-- already current, can still receive their plugin data (Codex review of #132).
-- Validation and the forgotten check have run before either call.
-- Returns whether any plugin stored something newer: its OnDeserialize returns
-- true only for a strictly newer stamp of its own (#422). Every plugin still
-- gets its blob after the first one says so.
-- The missed-pull entries (#449, see recoveryDone), copied on write.
local function MissedPulls()
    local all = AltStableConfig and AltStableConfig.missedPluginPulls
    return type(all) == "table" and all or {}
end
local function SetMissedPull(id, guid, value)
    local copy = {}
    for pid, entries in pairs(MissedPulls()) do
        local kept = {}
        for g, e in pairs(type(entries) == "table" and entries or {}) do kept[g] = e end
        copy[pid] = kept
    end
    copy[id] = copy[id] or {}
    copy[id][guid] = value
    if not next(copy[id]) then copy[id] = nil end
    AltStable.SetConfigValue("missedPluginPulls", next(copy) and copy or nil)
end

-- A character forgotten (#449): its entries go from every plugin's marks,
-- loaded or not. Called by MarkCharacterForgotten, so the player's forget and
-- a received one alike.
function AltStable.DropMissedPulls(guid)
    if not guid then return end
    for id, entries in pairs(MissedPulls()) do
        if type(entries) == "table" and entries[guid] then SetMissedPull(id, guid, nil) end
    end
end

-- A blob for one of our own plugins that is not loaded (#449): remember whose
-- and from whom. An id that is not ours - a newer build's plugin - is ignored,
-- so the marks cannot grow without bound.
local function NoteMissedPull(id, guid, sender)
    local key = AuthKey(sender)
    if not key or not guid then return end
    local ours = false
    for _, p in ipairs(AltStable.LOD_PLUGINS or {}) do
        if p.key == id then ours = true; break end
    end
    if not ours then return end
    local entries = MissedPulls()[id]
    local e = type(entries) == "table" and entries[guid]
    if type(e) == "table" and e.peer == key and e.tries == 0 then return end
    SetMissedPull(id, guid, { peer = key, short = PeerShort(sender), tries = 0 })
end

local function DispatchPluginPayloads(c, independentOnly, sender)
    local payloads = c and c._pluginPayloads
    c._pluginPayloads = nil
    if not payloads then return false end
    local advanced, registered = false, {}
    local key = AuthKey(sender)
    for _, plugin in ipairs(AltStable.plugins or {}) do
        registered[plugin.id] = true
        local blob = payloads[plugin.id]
        if blob and plugin.OnDeserialize and (not independentOnly or plugin.independentStamp) then
            local ok, newer = pcall(plugin.OnDeserialize, c.guid, blob)
            if ok and newer == true then advanced = true end
            -- This character's data, from the peer it was missed from (#449):
            -- its entry is spent. Another character's stays.
            local entries = MissedPulls()[plugin.id]
            local e = type(entries) == "table" and entries[c.guid]
            if ok and blob ~= "" and key and type(e) == "table" and e.peer == key then
                SetMissedPull(plugin.id, c.guid, nil)
            end
        end
    end
    -- Both paths (#449): a stale core record can carry a plugin's own newer data.
    for id, blob in pairs(payloads) do
        if not registered[id] and blob ~= "" then NoteMissedPull(id, c.guid, sender) end
    end
    return advanced
end

------------------------------------------------------------
-- Serialize character
------------------------------------------------------------

local function SerializeChar(c, sinceTS, ownMarksOnly)

    local parts = {}

    for k,v in pairs(c) do
        -- A secret value (see Compat.lua) would throw on the tostring below and
        -- take the whole sync with it. The scanner already keeps them out of the
        -- database; this is the wire boundary refusing to carry one that got in
        -- some other way - a record from an older build, or a plugin's field.
        if type(v) ~= "table"
        and not AltStable.API.IsSecretValue(v)
        and not RETIRED_FIELDS[k]
        and not k:find("^gearlink_")   -- item links are local-only (too large for sync)
                                      -- gearid_* stays included (compact + sync-safe)
        and not k:find("^gearsubtype_") -- local-only: only used by the local render pipeline;
                                      -- synced alts fall back to keyword inference on gearname_
        and not Provenance.LOCAL_ONLY[k] -- scannedHere and the provenance (#281): on the
                                      -- wire they would tell every peer the character was ITS own
        -- NOTE: hidehelm / hidecloak ride sync on purpose — a portrait pipeline has to know
        -- the player hid a slot, since the equipped item list alone can't tell it. Read from
        -- what the game draws (Drawn.lua, #485), with drawnAt beside them. They are
        -- plain 1/0 numbers, so the tonumber() coercion below round-trips them unchanged.
        -- They must NOT become booleans: tostring(false) sends "false", which tonumber() leaves
        -- as the STRING "false" — and a non-empty string is truthy in Lua, so a hidden-cloak
        -- flag would read as shown and vice versa.
        then
            parts[#parts+1] = k .. ":" .. tostring(v)
        end
    end

    -- Plugin extensions: each registered plugin may contribute one line of
    -- opaque per-character data that will round-trip through sync.  The
    -- plugin is responsible for encoding its own data into a string with
    -- no newline characters.  Lines are stored as "plugin_<id>:<blob>".
    -- sinceTS (the requester's delta watermark) is passed through so a plugin
    -- can skip re-sending data the peer already has (returning "").
    -- Except for a record that changed here since then (#422): a relayed
    -- record's plugin stamps are its origin's, so comparing them with this
    -- watermark would drop exactly what changed. It goes whole. Not in the
    -- narrower delta (ownMarksOnly, see SendFullDatabase): there a relayed
    -- record's mark counts for nothing, its plugin data included (Codex, #450).
    if sinceTS and sinceTS > 0 and (tonumber(c.changedAt) or 0) >= sinceTS
       and (c.scannedHere or not ownMarksOnly) then sinceTS = 0 end
    if AltStable.plugins then
        for _, plugin in ipairs(AltStable.plugins) do
            if plugin.OnSerialize and c.guid then
                local ok, blob = pcall(plugin.OnSerialize, c.guid, sinceTS)
                if ok and type(blob) == "string" and blob ~= "" and not blob:find("\n") then
                    parts[#parts+1] = "plugin_" .. plugin.id .. ":" .. blob
                end
            end
        end
    end

    return table.concat(parts, "\n")

end

------------------------------------------------------------
-- Deserialize character
------------------------------------------------------------

-- Fields kept as the text that came, never turned into a number: names a
-- player or the game chooses, which may be all digits (#515; zones for the
-- same reason, #395). An older build still turns them into numbers when it
-- relays them; accepted.
-- The flight points (#601) too: a lone node ID or continent ("2", "0") would
-- otherwise turn into a number.
local TEXT_FIELDS = { guild = true, guildRank = true, zone = true, subzone = true,
                      taxi = true, taxiRead = true, worldBuffs = true }

local function DeserializeChar(msg)

    local c = {}
    local pluginPayloads = nil  -- lazy-init

    for line in string.gmatch(msg, "([^\n]+)") do

        local k, v = line:match("^([^:]+):(.*)$")  -- (.*) so empty values round-trip

        if k then
            local pid = k:match("^plugin_(.+)$")
            if pid then
                pluginPayloads = pluginPayloads or {}
                pluginPayloads[pid] = v
            else
                -- Coerce numeric-looking values back to numbers so the UI can
                -- sort/compare them (level, ilvl, money, skills, timestamps).
                -- Intentional and safe for this schema: identity/string fields
                -- (guid, name, realm, class, guild) are never bare numbers, so
                -- none of them get mis-coerced. Don't "fix" this without a
                -- per-field type marker — a blanket string keep would break
                -- numeric sorting.
                -- Local-only fields are ours alone (#281): a peer cannot
                -- make a record our own scan, or our own account's.
                if not RETIRED_FIELDS[k] and not Provenance.LOCAL_ONLY[k] then
                    -- Except the names a player chooses, which can be all
                    -- digits: a guild "1337", a rank "007" (#515).
                    local num = not TEXT_FIELDS[k] and tonumber(v)
                    c[k] = num or v
                end
            end
        end

    end

    if not c.guid then
        return
    end

    -- Plugin payloads ride along on the record and are dispatched by the
    -- caller, once the record has passed ValidateIncoming and ShouldMerge.
    -- Dispatching here applied a peer's inventory for a character whose own
    -- record was then REJECTED - a conflicting name, or an older record losing
    -- to ours - so the sheet showed one character and the plugin another's
    -- items. The field is local-only; DispatchPluginPayloads strips it.
    c._pluginPayloads = pluginPayloads

    return c

end

------------------------------------------------------------
-- Serialize full DB
------------------------------------------------------------

-- "==END==" on its own line is the character record separator.
-- It cannot appear in any field value, and because we chunk at
-- line boundaries (not arbitrary byte offsets) it always arrives
-- intact — never split across two packets.
local CHAR_SEP = "==END=="

-- The replier's time(), as the payload's last line. It sits AFTER the final
-- CHAR_SEP, and every parser - including every older version's - only acts on
-- a line when it hits CHAR_SEP, so an older client accumulates it and discards
-- it with no effect. Additive, which is why there is no PROTOCOL_VERSION bump.
local SEND_TIME = "==NOW=="

-- Per-peer delta-sync watermark: the lastUpdate value we ask a peer to send
-- changes since. Persisted in AltStableConfig.peerWatermarks, keyed by the
-- realm-less short name so a REQ target and its reply sender map to one entry.
--
-- This comment used to claim the watermark is the peer's OWN timestamp, so no
-- two machine clocks are ever compared. It never was: a peer relays every
-- record it holds, including characters it received from third parties, whose
-- lastUpdate came from THEIR clocks. One relayed record from a machine running
-- an hour fast pushed the watermark an hour past the peer's own clock, and every
-- change the peer then made to its own characters fell below the delta filter
-- until real time caught up - silent, and self-healing, so it looked like flaky
-- sync. See ClampWatermark.
-- The delta filter runs on the PEER, comparing stamps against the peer's own
-- clock - so the ceiling has to be the peer's clock, not ours. A reply now ends
-- with the replier's time() (see SEND_TIME), and the watermark is capped a few
-- minutes below it. Clamping against OUR clock, the first attempt, just swapped
-- the roles: with our clock ahead of the peer's, our own characters relayed back
-- still pushed the watermark past the peer's clock.
--
-- The slack is re-sent overlap - a few minutes of records on each delta, which
-- the last-write-wins merge absorbs.
--
-- A peer that sends no clock gets NO delta at all: its watermark is reset to 0,
-- so we ask it for everything. That is the only safe reading, because the
-- protocol version did not change for this - an older v8 peer is accepted, it
-- just predates the trailer - and guessing its clock from ours is exactly bug 1
-- again: with ours an hour ahead, one of our own characters relayed back pushed
-- the watermark 55 minutes past the peer's. Full replies are how sync worked
-- before deltas existed; slower, never wrong.
local WATERMARK_SLACK = 300
local function WatermarkCeiling(peerNow)
    return (tonumber(peerNow) or time()) - WATERMARK_SLACK
end

local function GetPeerWatermark(name)
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.peerWatermarks = AltStableConfig.peerWatermarks or {}
    local wm = AltStableConfig.peerWatermarks[PeerShort(name)] or 0
    -- Never ask from beyond our own clock, whatever is stored: covers a value
    -- written before this rule existed, and one persisted by an older build -
    -- which, since SavedVariables load again (#23), is no longer hypothetical.
    return math.min(wm, time() - WATERMARK_SLACK)
end

-- Raise to the newest stamp received, then cap at the ceiling - applied to the
-- stored value too, so a watermark already in the future is pulled back rather
-- than only ever ratcheting upward.
local function AdvancePeerWatermark(name, ts, peerNow)
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.peerWatermarks = AltStableConfig.peerWatermarks or {}
    local short = PeerShort(name)
    local current = AltStableConfig.peerWatermarks[short] or 0
    if not tonumber(peerNow) then
        -- No clock from this peer: never delta against it (see above).
        if current ~= 0 then
            AltStableConfig.peerWatermarks[short] = nil
            AltStable.OnConfigChanged("peerWatermarks")
        end
        return
    end
    local new = math.min(math.max(current, tonumber(ts) or 0), WatermarkCeiling(peerNow))
    if new > 0 and new ~= current then
        AltStableConfig.peerWatermarks[short] = new
        AltStable.OnConfigChanged("peerWatermarks")
    end
end
AltStable.ResetPeerWatermarks = function() AltStable.SetConfigValue("peerWatermarks", {}) end

-- The entries missed from this peer key that a loaded plugin (one that
-- receives data) waits for (#449, see recoveryDone), as { id, guid }
-- pairs. A plugin still not loaded waits on its own.
local function PendingEntries(key)
    local out = {}
    if not key then return out end
    local all = MissedPulls()
    for _, p in ipairs(AltStable.plugins or {}) do
        local entries = all[p.id]
        if p.OnDeserialize and type(entries) == "table" then
            for guid, e in pairs(entries) do
                if type(e) == "table" and e.peer == key then out[#out + 1] = { p.id, guid } end
            end
        end
    end
    return out
end

-- Forget a character: the record goes, and a tombstone stops peers putting it
-- back. Returns false with a reason the caller can print.
--
-- Not the character being played. Its record would be rewritten by the next
-- scan seconds later, so "forgetting" it would look broken rather than
-- destructive - and the honest answer is that you cannot forget somebody you
-- are standing on.
-- `when` is a synced forget's own stamp (the settings sync); the player's is now.
function AltStable.ForgetCharacter(guid, when)
    if not guid or not AltStableDB or not AltStableDB[guid] then
        return false, "no such character"
    end
    if guid == (UnitGUID and UnitGUID("player")) then
        return false, "that is the character you are playing - log in as someone else first"
    end

    local name = AltStableDB[guid].name or guid
    local seen = AltStableDB[guid].lastUpdate
    AltStableDB[guid] = nil
    AltStable.MarkCharacterForgotten(guid, when or time(), name, seen)
    if AltStable.GoldHistory then AltStable.GoldHistory.Forget(guid) end   -- #507: past totals too

    -- Drop the display preferences with the record. The hidden list keeps
    -- orphans on purpose, because "the record usually comes back on the next
    -- sync" - here it never will, so the entry would sit in SavedVariables for
    -- good, and an unforget would silently bring the character back invisible.
    if AltStable.SetCharacterHidden then AltStable.SetCharacterHidden(guid, false) end
    if AltStable.SetCharacterFavourite then AltStable.SetCharacterFavourite(guid, false) end
    -- And its seat in a Roster camp (#152): a forgotten character leaves it.
    if AltStable.RemoveFromCamp then AltStable.RemoveFromCamp(guid) end

    AltStable.ForgetPluginRecords(guid)

    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
    return true, name
end

-- The plugins hold their own per-character tables and would otherwise keep
-- the inventory, recipes and lockouts of a character nothing shows. Only the
-- loaded ones can be told: a plugin switched off drops a forgotten
-- character's records at its next bootstrap (DropForgottenOrphans).
function AltStable.ForgetPluginRecords(guid)
    if not guid then return end
    for _, plugin in ipairs(AltStable.plugins or {}) do
        if plugin.OnForget then pcall(plugin.OnForget, guid) end
    end
end

------------------------------------------------------------
-- Plugin records whose character the core has no record of (#418)
--
-- Each plugin keeps its own SavedVariables file, keyed by the same GUIDs as
-- AltStableDB. An older or lost AltStable.lua next to intact plugin files
-- leaves plugin records with no named core record: orphans. They are KEPT,
-- invisible (every read model goes through the named core record), and come
-- back when a sync restores the record. A wishlist star exists nowhere else,
-- so deleting orphans at login (as every plugin but Warband once did) lost it
-- for good. Only these delete them: a forget (OnForget, or a tombstone found
-- at bootstrap by DropForgottenOrphans) and /alts cleanup (OnCleanup).
------------------------------------------------------------

-- The core holds a named record for this character.
function AltStable.HasNamedRecord(guid)
    local c = guid and AltStableDB and AltStableDB[guid]
    return type(c) == "table" and c.name ~= nil
end

-- Drop the orphans of forgotten characters from a plugin store: a forget made
-- while the plugin was switched off never reached its OnForget. A tombstone
-- lifted before then (an unforget, an eviction) lets the records re-attach,
-- which is what an unforget asks for. Never the character being played: its
-- core record comes back with the scan a second later, and a tombstone of a
-- character played since is lifted only on receive. Never a record made after
-- the forget either (CameBackSince on the record's own stamp, every plugin
-- record has one): the character was played since, and that reading may be
-- the only one there is (Codex review of #437). Returns how many went.
function AltStable.DropForgottenOrphans(store)
    if type(store) ~= "table" or not AltStable.IsCharacterForgotten then return 0 end
    local me = UnitGUID and UnitGUID("player")
    local gone = {}
    for guid, entry in pairs(store) do
        local stamp = type(entry) == "table" and tonumber(entry.stamp) or 0
        if guid ~= me and not AltStable.HasNamedRecord(guid) and AltStable.IsCharacterForgotten(guid)
           and not (AltStable.CameBackSince and AltStable.CameBackSince(guid, stamp)) then
            gone[#gone + 1] = guid
        end
    end
    for _, guid in ipairs(gone) do store[guid] = nil end
    return #gone
end

-- Every loaded plugin's sweep of forgotten orphans (its DropForgottenOrphans
-- hook), for a forget received with no core record to hand ForgetCharacter.
function AltStable.DropForgottenPluginOrphans()
    for _, plugin in ipairs(AltStable.plugins or {}) do
        if plugin.DropForgottenOrphans then pcall(plugin.DropForgottenOrphans) end
    end
end

-- Whether a plugin store holds anything to build on: a record of a character
-- the core has a named record of (and that `pred` accepts, when given). An
-- orphan doesn't count, so a store of orphans still asks for a full pull.
function AltStable.HoldsAttached(store, pred)
    if type(store) ~= "table" then return false end
    for guid, entry in pairs(store) do
        if AltStable.HasNamedRecord(guid) and (not pred or pred(entry)) then return true end
    end
    return false
end

-- Characters nobody has played for `days` days (#259): the deleted, and the
-- record a transfer leaves behind under its old GUID. Oldest first.
--
-- lastUpdate is the signal. Every complete login scan stamps it, and only the
-- client playing the character does (a received record keeps the owner's), so
-- it reads as "last seen played" on every account that synced it. A record
-- with no stamp at all counts as the oldest there is.
--
-- Never the character being played: ForgetCharacter would refuse it anyway,
-- and listing it would offer what cannot be done.
local DAY = 86400
AltStable.STALE_DAYS = 90

-- The age Options was last set to, else the default. Per account, not synced.
function AltStable.GetStaleDays()
    local d = tonumber(AltStableConfig and AltStableConfig.staleDays)
    return (d and d >= 1) and math.floor(d) or AltStable.STALE_DAYS
end

function AltStable.StaleCharacters(days, now)
    days = tonumber(days)
    if not days or days < 1 then return {} end
    now = now or time()
    local cutoff = now - days * DAY
    local me = UnitGUID and UnitGUID("player")
    local out = {}
    for guid, c in pairs(AltStableDB or {}) do
        if type(c) == "table" and guid ~= me then
            local seen = tonumber(c.lastUpdate) or 0
            if seen < cutoff then
                out[#out + 1] = {
                    guid = guid, name = c.name or guid, realm = c.realm, class = c.class,
                    level = c.level, money = tonumber(c.money), lastUpdate = seen,
                    days = seen > 0 and math.floor((now - seen) / DAY) or nil,
                }
            end
        end
    end
    -- The guid breaks ties, so the list reads the same every time it is drawn.
    table.sort(out, function(a, b)
        if a.lastUpdate ~= b.lastUpdate then return a.lastUpdate < b.lastUpdate end
        return tostring(a.guid) < tostring(b.guid)
    end)
    return out
end

-- Forget several at once, each the ordinary way. Returns the names forgotten
-- and the reasons for any that were refused.
function AltStable.ForgetCharacters(guids)
    local done, refused = {}, {}
    for _, guid in ipairs(guids or {}) do
        local ok, info = AltStable.ForgetCharacter(guid)
        if ok then done[#done + 1] = info else refused[#refused + 1] = info end
    end
    return done, refused
end

-- A character by name, for the slash commands. Returns the GUID, or nil and a
-- message to print.
--
-- Ambiguity is refused rather than guessed. The fallback match is on the first
-- name, and this client has four pairs of alts sharing one - so iterating with
-- pairs() deleted a different character run to run, silently, on a command
-- whose whole job is to delete something. Naming the candidates costs one line
-- and is the only answer that is not a coin toss.
function AltStable.ResolveCharacter(name)
    if not name or name == "" then return nil, "usage: a character name" end
    local want = name:lower()

    -- Three ways to name someone, narrowing as they go: "Name-Realm" is
    -- unambiguous, a full name usually is, a first name often is not.
    local exact, full, partial = {}, {}, {}
    for guid, c in pairs(AltStableDB or {}) do
        if type(c) == "table" and c.name then
            local n = c.name:lower()
            local qualified = c.realm and (n .. "-" .. tostring(c.realm):lower()) or nil
            if qualified == want then
                exact[#exact + 1] = { guid = guid, name = c.name, realm = c.realm }
            elseif n == want then
                full[#full + 1] = { guid = guid, name = c.name, realm = c.realm }
            elseif n:match("^(%S+)") == want then
                partial[#partial + 1] = { guid = guid, name = c.name, realm = c.realm }
            end
        end
    end

    -- A realm-qualified name is the selector, so it wins outright.
    if #exact == 1 then return exact[1].guid end

    local function ambiguous(list)
        table.sort(list, function(a, b)
            if a.name ~= b.name then return a.name < b.name end
            return tostring(a.realm) < tostring(b.realm)
        end)
        local shown = {}
        for _, e in ipairs(list) do
            shown[#shown + 1] = e.realm and (e.name .. "-" .. e.realm) or e.name
        end
        return nil, "|cffff8800" .. name .. " is ambiguous|r - did you mean "
            .. table.concat(shown, ", ") .. "? Name the realm too."
    end

    if #exact > 1 then return ambiguous(exact) end

    -- A full name matching more than once is the case that was missed: the same
    -- character name exists on a PvE and a PvP realm, and `exact = guid` in a
    -- pairs() loop simply kept the last one seen.
    if #full == 1 then return full[1].guid end
    if #full > 1 then return ambiguous(full) end

    if #partial == 1 then return partial[1].guid end
    if #partial > 1 then return ambiguous(partial) end

    return nil, "|cffff8800No character called|r " .. name
end

-- Mark a character dirty so the next delta sync includes it. Plugins call this
-- when their own per-character data changes (e.g. a recipe learned) so the
-- change actually rides a delta — otherwise the character would be filtered out
-- because its core lastUpdate didn't move.
--
-- The one place a local write stamps lastUpdate (#603): every scan, event and
-- plugin comes through here, and so does the live sync's count of local
-- writes (LiveBump). A merge never does - it replaces records - so incoming
-- data can't make us announce a change. test_comm fails on a direct
-- `lastUpdate = time()` anywhere else.
------------------------------------------------------------
-- The flight points a character knows (#601, the Flight Paths column)
--
-- Read at a flight master only. Away from one, the world map's
-- C_TaxiMap.GetTaxiNodesForMap lists every node with isUndiscovered=false,
-- known or not (probe, 1.60.1.71309). At one, GetAllTaxiNodes lists the
-- faction's whole continent: Current (this one) and Reachable are known;
-- Unreachable is not discovered, or known with no route from here, and no
-- call tells those apart (TaxiNodeGetType says DISTANT for both). So known is
-- sticky: flight points are never unlearned, and a point is learned at its
-- own flight master, where it reads Current.
--
-- char.taxi: the known node IDs, ascending, comma-separated. char.taxiRead:
-- the continents (LibTaxiTime's: 0 Eastern Kingdoms, 1 Kalimdor) whose
-- flight map the character has opened. Both synced, as text (TEXT_FIELDS).
------------------------------------------------------------

-- "2,4,6" (or a number, from an older build's relay) as a set of numbers.
function AltStable.TaxiIdSet(s)
    local set = {}
    if type(s) == "number" or type(s) == "string" then
        for id in tostring(s):gmatch("%d+") do set[tonumber(id)] = true end
    end
    return set
end

local function TaxiIdList(set)
    local ids = {}
    for id in pairs(set) do ids[#ids + 1] = id end
    if #ids == 0 then return nil end
    table.sort(ids)
    return table.concat(ids, ",")
end

-- LibTaxiTime's flight points (r3), keyed by node ID; nil without the library
-- (a broken install), or a copy too old to have them.
function AltStable.TaxiNodes()
    local LTT = LibStub and LibStub("LibTaxiTime-1.0", true)
    if not (LTT and type(LTT.Nodes) == "function") then return nil end
    local ok, nodes = pcall(LTT.Nodes, LTT)
    return ok and type(nodes) == "table" and next(nodes) ~= nil and nodes or nil
end

-- nodes: GetAllTaxiNodes' list at a flight master; libNodes: TaxiNodes().
-- Adds the known ones to the character's and marks the flight master's
-- continent read. Returns true when the record changed.
function AltStable.ReadTaxiMap(char, nodes, libNodes)
    if type(char) ~= "table" or type(nodes) ~= "table" or type(libNodes) ~= "table" then return false end
    local S = Enum and Enum.FlightPathState
    local current = S and S.Current or 0
    local reachable = S and S.Reachable or 1
    local known, read = AltStable.TaxiIdSet(char.taxi), AltStable.TaxiIdSet(char.taxiRead)
    for _, node in ipairs(nodes) do
        local id = type(node) == "table" and tonumber(node.nodeID)
        local n = id and libNodes[id]
        if n and node.state == current then
            known[id] = true
            -- The continent read: the one this flight master stands on.
            if tonumber(n.continent) then read[tonumber(n.continent)] = true end
        elseif n and node.state == reachable then
            known[id] = true
        end
    end
    local taxi, taxiRead = TaxiIdList(known), TaxiIdList(read)
    if taxi == char.taxi and taxiRead == char.taxiRead then return false end
    char.taxi, char.taxiRead = taxi, taxiRead
    return true
end

function AltStable.TouchCharacter(guid)
    if guid and AltStableDB[guid] then
        -- The world buffs' time counts from their stamp to lastUpdate: a stamp
        -- from before this session moves first, or time offline counts as played.
        if AltStable.WorldBuffs and guid == UnitGUID("player") then
            AltStable.WorldBuffs.Rebase(AltStableDB[guid])
        end
        AltStableDB[guid].lastUpdate = time()
        LiveBump()
    end
end

-- A record changed HERE without being played (#422): a star on an offline alt,
-- or newer data received for it that our peers may not have (a relay). Not
-- lastUpdate - that is the Last Online, the merge authority and the forget
-- check - but changedAt, local-only, which only picks what a delta sends.
--
-- Why our own clock is enough: a requester's watermark for us is capped below
-- our clock at our last reply (WatermarkCeiling, against our SEND_TIME), so
-- anything marked after a reply is above the requester's next watermark. A
-- watermark from beyond our clock is answered in full (ServeSyncRequest).
-- Declared: a clock rollback that has recovered by the next request (they hold
-- 5200, our clock goes back to 4900, the star, then 5500 again) misses it.
function AltStable.MarkChanged(guid)
    local c = guid and AltStableDB[guid]
    if type(c) == "table" then c.changedAt = time() end
end

-- A change the player made here to a record (#603): a wishlist star on an
-- offline alt. MarkChanged, and counted for the live sync. The merge keeps
-- calling plain MarkChanged, so received data is never announced back.
function AltStable.MarkLocalChange(guid)
    local c = guid and AltStableDB[guid]
    if type(c) ~= "table" then return end
    AltStable.MarkChanged(guid)
    LiveBump()
end

-- sinceTS > 0 => delta: send only characters changed since the requester last
-- heard from us. sinceTS <= 0 => full DB (first sync / forced resync).
-- A character is "changed since" by its Last Online or by changedAt (#422).
-- `also` (a set of guids) is sent whatever the account and the delta say:
-- the members of the camps going to our own other account (#171), so it knows
-- every one of them rather than pruning the ones it has no record of.
-- `ownMarksOnly`: changedAt counts only for a character we scan (a star on an
-- offline alt), not for one we relayed, neither to pick it nor to send its
-- plugin data whole - the narrower delta SendFullDatabase falls back to when
-- the whole one is too large for Battle.net.
local function SerializeFullDB(accountOnly, sinceTS, also, ownMarksOnly)

    local entries = {}
    sinceTS = sinceTS or 0

    -- When accountOnly is true, only send characters whose account field
    -- matches this client's configured account number.  Characters with
    -- no account set are always included (they haven't been tagged yet).
    AltStableConfig = AltStableConfig or {}
    local myAccount = AltStableConfig.accountNumber

    for _, c in pairs(AltStableDB) do
        -- `>=` (not `>`): time() is 1-second resolution, so a character changed
        -- in the same second the watermark was set to must still be sent. The
        -- cost is re-sending characters that share the newest timestamp (usually
        -- just the currently-played one) — negligible under compression, and the
        -- merge is idempotent (last-write-wins accepts an equal timestamp).
        if type(c) == "table" and c.guid and also and also[c.guid] then
            entries[#entries + 1] = SerializeChar(c, sinceTS, ownMarksOnly)
        elseif type(c) == "table" and c.guid
        and (sinceTS <= 0 or (c.lastUpdate or 0) >= sinceTS
             or ((tonumber(c.changedAt) or 0) >= sinceTS and (c.scannedHere or not ownMarksOnly))) then
            if accountOnly and myAccount and myAccount ~= "" then
                local charAcct = c.account
                if charAcct and charAcct ~= "" and tostring(charAcct) ~= tostring(myAccount) then
                    -- Skip — belongs to a different account
                else
                    entries[#entries + 1] = SerializeChar(c, sinceTS, ownMarksOnly)
                end
            else
                entries[#entries + 1] = SerializeChar(c, sinceTS, ownMarksOnly)
            end
        end
    end

    -- Each entry is followed by a separator line.
    local lines = {}
    for _, entry in ipairs(entries) do
        lines[#lines + 1] = entry
        lines[#lines + 1] = CHAR_SEP
    end

    return table.concat(lines, "\n"), entries

end

------------------------------------------------------------
-- Deserialize full DB
------------------------------------------------------------

-- Wipe the per-slot gear and per-profession "current state" fields from a
-- record before merging incoming data. Without this, a slot the source
-- unequipped or a profession it dropped would retain its stale field, because
-- the merge only writes keys that ARE present in the new data.
--
-- gearlink_ and gearsubtype_ are cleared too: they are local-only, never on the
-- wire, so on any record the merge touches they describe a scan that is no
-- longer the newest - and a REMOTE record must never carry a link at all (one
-- left by an old addon version that synced links would show gear no longer
-- worn). Our OWN characters are protected before this runs, by ShouldMerge,
-- which keeps a peer's echo from being merged over them in the first place.
--
-- Preserves metadata (account, guild, money, name, class, …): the incoming
-- record overwrites those when present, and a peer that hasn't tagged a
-- character shouldn't wipe our local account assignment.
local function ClearSyncedStateFields(t)
    t.prof1 = nil; t.prof2 = nil
    -- Money and the stat snapshot: a value that became UNREADABLE (secret, see
    -- Compat.lua) is written as nil locally and simply omitted from the wire -
    -- so without clearing first, the receiving account keeps showing and
    -- summing the last number it saw, as though it were current. Same rule as
    -- the prefixes below: an accepted record is the whole truth about these.
    t.money = nil
    -- When it last changed (#507, the gold history's date): from a peer before
    -- #507 there is none, and the history falls back to lastUpdate.
    t.moneyAt = nil
    t.prof1Skill = nil; t.prof2Skill = nil
    t.prof1Max   = nil; t.prof2Max   = nil
    -- Helm/cloak display toggles. A current peer always sends both (the scanner writes 1 or 0
    -- every scan), so the merge below restores them immediately. Clearing them first only
    -- matters for a MIXED-VERSION peer whose build predates the fields: without this, a
    -- previously-synced hidehelm=1 would linger and keep rendering that character bare-headed
    -- on the word of a scan that peer can no longer confirm. Absent means "shown", which is
    -- the safe direction to fail.
    t.hidehelm = nil; t.hidecloak = nil
    -- And their stamp (#485): the incoming record's flags are judged by the
    -- incoming record's stamp alone. Ours left in place would vouch for an
    -- older build's flags that happen to match it (Codex review of #498).
    t.drawn = nil; t.drawnAt = nil
    -- The drawn look of every slot (#497): its stamp and outfit, and (with the
    -- prefixes below) the gearlook_ fields themselves. A newer record that
    -- dropped one override and kept another must not meet ours: the incoming
    -- record is judged by its own stamp alone (Codex review of #501).
    t.drawnOutfit = nil; t.drawnLookAt = nil; t.gearlookSig = nil; t.drawnEff = nil
    -- Merchant's Favor (#270): an older peer's record has none, and a scan that
    -- couldn't read it sends none. Either way, the last number must not linger.
    t.favor = nil
    -- Hearthstone (#371): absent from an older peer's record = unknown.
    t.bind = nil
    -- The flight points known (#601): the same.
    t.taxi = nil; t.taxiRead = nil
    -- World buffs (WorldBuffs.lua): the same.
    t.worldBuffs = nil
    -- Time played (#378): the same.
    t.played = nil; t.playedLevel = nil
    -- The Legacy talents (#500): the same.
    t.legacyTalents = nil; t.legacyAt = nil
    -- Lockpicking and Comprehension (#565): an older peer's record has
    -- neither, and the rank held here must not ride on its newer stamp
    -- (Codex review of #570).
    t.lockpicking = nil; t.lockpickingMax = nil
    t.comprehension = nil; t.comprehensionMax = nil
    -- Durability, location and guild rank (#508, #395, #515): the same. Not
    -- the guild itself, an identity field the record overwrites when it has
    -- it (with ^dur_ below).
    t.durMin = nil
    t.zone = nil; t.subzone = nil
    t.guildRank = nil; t.guildRankIndex = nil
    -- When the gear last changed (#281): an older peer's record has none, and
    -- the stamp of a gear set no longer on the record must not linger. Nor
    -- the time it was read.
    t.gearAt = nil
    t.gearReadAt = nil
    for k in pairs(t) do
        if k:find("^prof_") or k:find("^profmax_")
        or k:find("^gear_") or k:find("^gearq_")
        or k:find("^gearname_") or k:find("^gearid_")
        or k:find("^gearmod_")   -- NOTE: "^gear_" does NOT match "gearmod_"
        or k:find("^gearench_")  -- the enchant in words (#94); "^gear_" misses it too
        or k:find("^gearstr_")   -- the item string (#281): absent from an older peer = unknown
        or k:find("^gearlink_") or k:find("^gearsubtype_")  -- both local-only (see note above)
        or k:find("^cd_") or k:find("^known_")   -- craft cooldowns (dynamic cd_<prof>@<label>) + legacy known_ flags
        or k:find("^si_")                        -- saved raid lockouts (si_<name>@<diff>)
        or k:find("^mail_")                      -- mail summary (mail_count / mail_expiry / mail_money / mail_lost)
        or k:find("^dur_")                       -- durability below 100, per slot (#508)
        or k:find("^stat_")                      -- the stat snapshot: a stat that went unreadable must not linger
        or k:find("^rep_")                       -- reputations: a standing dropped at the source goes here too
        or k:find("^pet_")                       -- the pet (#75): the owner's scan keeps the last one seen, so absent means none
        or k:find("^gearlook_")                  -- the drawn look (#497): ours never mixes with the incoming record's
        or k:find("^bag_") or k:find("^bags_") or k:find("^bank_") then   -- bag space (#346): absent from an older peer = unknown
            t[k] = nil
        end
    end
end

-- Whether an incoming record may overwrite what we hold.
--
-- A character this client scans (scannedHere) is OURS, and our scan is the
-- authority. With the default config a peer relays every record it holds,
-- including ours, so most of what arrives for our own characters is our own
-- record echoed back. It is accepted only if strictly newer - meaning the
-- character was genuinely played somewhere else since.
--
-- Everything else is accepted when it is at least as new as what we hold. An
-- EQUAL stamp still merges: a remote record sent with incomplete gear
-- (GetItemInfo cache miss) is often corrected moments later with the same
-- stamp, and a delta deliberately re-sends the records at its watermark.
--
-- An older one never does (#421). This used to allow up to 60 seconds older,
-- for that same-stamp correction, and the grace let an out-of-order relay roll
-- a character back: stamp 1000 then stamp 960 left 960, its money and gear
-- with it. Applied to our own characters, the grace had already let a peer's
-- slightly older copy roll back gear we had just scanned.
--
-- Declared: the grace also let through a genuinely newer scan from a PC whose
-- clock runs behind (A scans at 1000, the owner then plays on B, whose clock
-- says 970). That is now refused until the character's next scan on B passes
-- the stamp held. Clocks kept by NTP differ by seconds; the out-of-order relay
-- is the case that was reproduced.
local function ShouldMerge(existing, incoming)
    local existingTime = existing.lastUpdate or 0
    local incomingTime = incoming.lastUpdate or 0
    if existing.scannedHere then
        return incomingTime > existingTime
    end
    return incomingTime >= existingTime
end

-- Forgotten here (#65): the peer still holds this character and always will
-- until they forget it too, so dropping it once locally is not enough - it
-- arrives again every sync.
--
-- Shared, and called from BOTH receive paths. ReceiveCharacter's own header
-- warns that the two "cannot drift - they had", and putting this check in only
-- the bulk path drifted them again: the single-character path, still used by
-- the chunked stream and by older peers, put the character straight back.
--
-- Refreshing the stamp keeps a contested tombstone at the front of the eviction
-- queue.
--
-- Unless it has been played since it was forgotten (CameBackSince): then it is
-- not gone, and it is let back in - this record included - rather than eaten
-- silently every sync. UnforgetCharacter resets the watermarks, because a delta
-- carries only what changed since the last one and the rest of this character
-- (Warband's older sections) has to come in full. Returns refused, lifted.
local function RefuseIfForgotten(c)
    if not c or not c.guid then return false end
    if not (AltStable.IsCharacterForgotten and AltStable.IsCharacterForgotten(c.guid)) then
        return false
    end
    if AltStable.CameBackSince(c.guid, c.lastUpdate) then
        local e = AltStableConfig.forgottenCharacters[c.guid]
        local name = (type(e) == "table" and e.name) or c.name or c.guid
        AltStable.UnforgetCharacter(c.guid)
        Print("|cff88ff88" .. name .. "|r is back: played since you forgot it. "
            .. "|cffffff00/alts forget " .. name .. "|r if it should stay gone.")
        return false, true
    end
    AltStable.RefreshForgotten(c.guid, time())
    return true
end

-- Merge one received record that passed the forgotten check and validation,
-- by either receive path. Returns whether the core record was merged (the
-- independent plugin blobs are dispatched either way).
--
-- It is marked changed here (#422) only on a strict advance: a record we did
-- not have, a newer Last Online, or a plugin storing a newer stamp of its own.
-- Then a peer that pulls from us gets it even when its Last Online is older
-- than that peer's watermark - a record relayed from a third account. An echo
-- or a replay never advances, so nothing bounces between two peers.
-- Declared: an equal-stamp correction (a second bag move or a gear fix in the
-- origin's same second) that reaches us late through a relay is merged but not
-- marked; it travels on with the record's next change, or a full pull.
local function MergeIncoming(c, sender)
    local held = AltStableDB[c.guid]
    local existing = held or {}
    local advanced
    local merged = ShouldMerge(existing, c)
    if merged then
        local priorStamp = tonumber(existing.lastUpdate) or 0
        local priorName = existing.name
        local gearBefore = Provenance.GearSig(existing)
        if held and AltStable.MailGold then AltStable.MailGold.BeforeReplaced(held, time()) end
        advanced = DispatchPluginPayloads(c, false, sender)
        ClearSyncedStateFields(existing)
        for k,v in pairs(c) do
            existing[k] = v
        end
        -- Helm/cloak flags from a peer on a build before #485 are the broken
        -- ones (ShowingHelm said hidden for everything): dropped, absent = shown.
        if AltStable.DropUndrawnFlags then AltStable.DropUndrawnFlags(existing) end
        KeepFullerName(existing, priorName)
        AltStableDB[c.guid] = existing
        Provenance.GearMerged(c.guid, gearBefore, existing)
        -- Gold history (#507): dated by the record's moneyAt (else lastUpdate).
        if AltStable.GoldHistory then AltStable.GoldHistory.Note(c.guid); AltStable.GoldHistory.NoteMail() end
        -- A record we did not have counts whatever its stamp: a first scan
        -- still waiting on an item is sent with no lastUpdate at all.
        if not held or (tonumber(existing.lastUpdate) or 0) > priorStamp then advanced = true end
    else
        advanced = DispatchPluginPayloads(c, true, sender)   -- see DispatchPluginPayloads
    end
    if advanced then AltStable.MarkChanged(c.guid) end
    -- And whether anything moved: a plugin's newer snapshot alone (a profession
    -- gained or lost on the other account) changes the sheet's Cooldowns view
    -- too (#545).
    return merged, advanced
end

local function DeserializeFullDB(payload, sender)

    local current = {}
    local rejected = 0
    local maxTS = 0   -- newest lastUpdate seen; the caller advances the peer watermark to it
    local peerNow     -- the sender's clock, when it sent one (SEND_TIME)
    local lifted      -- a forgotten character came back in this reply
    -- What the settings sync changed (own account, setting on): groups taken,
    -- characters forgotten here and let back.
    local prefGroups, prefForgot, prefBack = {}, 0, 0
    local mine        -- the sender's ==MINE1== line, from our own account only (#281)

    for line in (payload .. "\n"):gmatch("([^\n]*)\n") do

        local stamped = line:match("^" .. SEND_TIME .. ":(%d+)$")
        if stamped then
            peerNow = tonumber(stamped)
        elseif AltStable.CAMPS_LINE and (line:find(AltStable.CAMPS_LINE, 1, true) == 1
                or line:find(AltStable.ORDER_LINE, 1, true) == 1) then
            -- Camps and the list order (#171), only from the player's own other
            -- account: a friend's sync never rearranges your Roster.
            if OwnBNetPeer(sender) then AltStable.ApplyCampSyncLine(line) end
        elseif AltStable.PREFS_LINE and (line:find(AltStable.PREFS_LINE, 1, true) == 1
                or line:find(AltStable.FORGOT_LINE, 1, true) == 1) then
            -- Settings and the forgotten list, the same way: own account only.
            if OwnBNetPeer(sender) then
                local group, forgot, back = AltStable.ApplyPrefsSyncLine(line)
                if group then prefGroups[group] = true end
                prefForgot = prefForgot + (forgot or 0)
                prefBack = prefBack + (back or 0)
                -- Let back: the watermarks were reset for its full record.
                if (back or 0) > 0 then lifted = true end
            end
        elseif line:find(Provenance.LINE, 1, true) == 1 then
            -- The characters the sender scans itself: believed from our own
            -- other account only, and applied after the loop, once every
            -- record in this reply is in.
            if OwnBNetPeer(sender) then mine = line end
        elseif line == CHAR_SEP then
            -- End of a character block — deserialize what we have.
            local msg = table.concat(current, "\n")
            current = {}

            local c = DeserializeChar(msg)

            if c and c.guid then

                -- Track the newest timestamp across everything the peer sent
                -- (even rejected/skipped records) so the watermark advances past
                -- them and they aren't re-requested next delta.
                if (c.lastUpdate or 0) > maxTS then maxTS = c.lastUpdate end

                local refused, back = RefuseIfForgotten(c)
                if refused then c = nil end
                if back then lifted = true end
            end

            if c and c.guid then

                -- Validate immutable fields before merging
                if not ValidateIncoming(c, sender) then
                    rejected = rejected + 1
                else
                    MergeIncoming(c, sender)
                end

            end

        else
            current[#current + 1] = line
        end

    end

    if rejected > 0 then
        Print("|cffff8800Warning:|r " .. rejected .. " character(s) rejected due to validation failures.")
    end

    if mine and Provenance.Apply(mine, sender) > 0 then Provenance.Changed() end

    if AltStable.RefreshSheet then
        AltStable.RefreshSheet()
    end
    if AltStable.SettingsSynced then
        AltStable.SettingsSynced(PeerShort(sender), prefGroups, prefForgot, prefBack)
    end

    -- A character let back in reset every watermark, so the next reply brings
    -- the rest of it in full. Advancing this peer's to this reply's newest stamp
    -- would undo that for the very peer that has it: report nothing to advance.
    if lifted then maxTS = 0 end

    return maxTS, peerNow

end

------------------------------------------------------------
-- Send character  (line-aligned chunks — single messages cap at 255 bytes)
------------------------------------------------------------

-- Send one wire message, paced by ChatThrottleLib when present (it queues +
-- rate-limits), falling back to a direct send if CTL somehow isn't loaded.
-- CTL (v32) raises only on its argument checks - an unknown priority, or an
-- oversize (>255) message - so the call is wrapped: a pathological over-budget
-- packet degrades to a direct send (which returns a refusal code) instead of
-- aborting the whole ChunkAndSendPayload loop. With MAX_CHUNK=220 this is
-- belt-and-suspenders - it should never fire. An error INSIDE the send, v32
-- catches and reports as GeneralError; it never reaches this pcall.
--
-- One CTL queue per destination (queueName). v32's default is one per PREFIX,
-- so a full push to one peer made every other peer's reply wait behind it, and
-- a throttle on one blocked both; v24 queued per destination and round-robined
-- between them, which is what this keeps (review of #138). Order within a
-- destination is still FIFO, so a DONE still follows its chunks.
-- `prio` defaults to BULK, which is right for chunks. A REQ goes at ALERT:
-- it is one small message that must not queue behind - or be sent raw on top
-- of - a large outgoing burst.
--
-- Each whisper stamps WHEN it actually left (ChatThrottleLib's per-message
-- callback: a whole database is queued at once and drains for many seconds),
-- so a "No player named X" arriving from the server can be told apart as the
-- answer to OUR traffic - see the unreachable-target handling below.
local lastWhisperAt = {}          -- AuthKey -> when addon traffic last went to them
local function StampWhisper(key) lastWhisperAt[key] = time() end

-- The server's answer to a send, when it has one: C_ChatInfo.SendAddonMessage
-- returns an Enum.SendAddonMessageResult on this client. CTL v32 retries only
-- AddonMessageThrottle and reports the rest through the callback as
-- (arg, didSend, result). TargetOffline says, at send time, what the chat line
-- "No player named X" says later: they cannot be reached. Whether this client
-- actually returns it for an offline or other-faction whisper is unmeasured
-- (forever-api-notes); acting on it costs nothing if it never comes.
local SEND_OK = 0
local SEND_TARGET_OFFLINE = (Enum and Enum.SendAddonMessageResult
    and Enum.SendAddonMessageResult.TargetOffline) or 12
local NoteUnreachable            -- defined with the unreachable-target handling below

local function SendSucceeded(result)
    return result == nil or result == true or result == SEND_OK
end

-- onSent(didSend), optional, runs when the message actually leaves - which
-- under ChatThrottleLib can be well after this call returns.
--
-- Addon whispers only. Our own other accounts go over the library, which
-- callers try first (LibSync.SendRequest, ChunkAndSendPayload); what reaches
-- here as "BNET" is a library send that was refused, and there is no other
-- way across: nothing is sent, never a whisper that cannot cross.
local function QueueWire(msg, channel, target, prio, onSent)
    if channel == "BNET" then
        if onSent then onSent(false) end
        return
    end
    -- "WHISPER_DIRECT": a plain whisper - the answer to a request that came BY
    -- whisper goes back the same way (Codex, #142), never over the library.
    if channel == "WHISPER_DIRECT" then
        channel = "WHISPER"
    end
    local key = channel == "WHISPER" and AuthKey(target) or nil
    local function sent(_, didSend, result)
        -- Only a message that went out is stamped: a refused one draws no
        -- "No player named" echo to recognize.
        if didSend ~= false and key then StampWhisper(key) end
        if key and result == SEND_TARGET_OFFLINE and NoteUnreachable then
            NoteUnreachable(target, key)
        end
        if onSent then onSent(didSend ~= false) end
    end
    local function raw()
        local result = C_ChatInfo.SendAddonMessage(PREFIX, msg, channel, target)
        sent(key, SendSucceeded(result), result)
    end
    if ChatThrottleLib then
        -- Stamped by CTL's callback, when the message actually leaves.
        local ok = pcall(ChatThrottleLib.SendAddonMessage, ChatThrottleLib, prio or "BULK", PREFIX, msg,
                         channel, target, PREFIX .. channel .. (target or ""),
                         (key or onSent) and sent or nil, key)
        if not ok then raw() end
    else
        raw()
    end
end

------------------------------------------------------------
-- Unreachable whisper targets
------------------------------------------------------------
-- Every addon whisper to someone who is offline - or on the OTHER FACTION,
-- since the server delivers no whisper across factions, addon messages
-- included - comes back as one "No player named 'X' is currently playing."
-- A manual /alts sync pushes the database as dozens of whispers, so the chat
-- filled with dozens of those lines (measured on 70124: a character online on
-- the other faction). The server says nothing about WHY; mail is told "wrong
-- faction", whispers are not.
--
-- So: the server's line is hidden while it is the echo of our own traffic (a
-- few seconds after our last whisper to them - the player's own whisper to
-- the same person inside that window loses its line too, which is the usual
-- trade for addons that do this), a push is only sent once a single request
-- has gone through without that answer, and a sync the player typed gets one
-- line of ours - naming the faction when we know theirs from the database.
local UNREACHABLE_ECHO = 10       -- seconds after our last whisper to them
--
-- Each /alts sync is an ATTEMPT with its own result: a retry must not erase
-- an earlier attempt's failure (whose delayed push would then go out), and
-- two attempts must not both push (Codex, review of #137). Only the current
-- attempt for a peer may push. unreachableToldAt is cleared per attempt: one
-- line per /alts sync, not per minute.
local syncAttempt = {}            -- AuthKey -> the current manual attempt
local manualSyncAt = {}           -- AuthKey -> when the player typed /alts sync <them>
local unreachableToldAt = {}      -- AuthKey -> when we said so for this attempt

-- Built once from the client's format string: this runs for every system
-- message, in every chat frame's filter.
--
-- A system message can arrive as a SECRET string (see "Secret values" in
-- Compat.lua): type() still says "string", but :match on it throws
-- "attempt to index local 'text' (a secret string value, while execution
-- tainted by 'AltStable')" (seen on 1.60.1.70790). A secret line is not one we
-- can read, so it is not our echo: left alone, shown as the client sends it.
local notFoundPattern, notFoundFormat
local function NotFoundName(text)
    local fmt = ERR_CHAT_PLAYER_NOT_FOUND_S
    if type(fmt) ~= "string" or type(text) ~= "string" then return nil end
    if AltStable.API.IsSecretValue(text) then return nil end
    if fmt ~= notFoundFormat then
        local pattern = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0")
        notFoundPattern = "^" .. pattern:gsub("%%s", "(.+)", 1) .. "$"
        notFoundFormat = fmt
    end
    return text:match(notFoundPattern)
end

-- The echo of our own addon traffic, or someone else's business?
local function OurEcho(text)
    local name = NotFoundName(text)
    local key = name and AuthKey(name)
    if key and lastWhisperAt[key] and (time() - lastWhisperAt[key]) <= UNREACHABLE_ECHO then
        return name, key
    end
end

local function KnownFaction(key)
    for _, c in pairs(AltStableDB or {}) do
        if type(c) == "table" and c.name and AuthKey(c.name) == key then return c.faction end
    end
end

-- "This sync cannot go through" rather than "nothing more was sent": the echo
-- can come from a push already under way (they logged off during it), whose
-- queued remainder still drains - hidden, but sent.
local function SayUnreachable(name, key, transport)
    if unreachableToldAt[key] then return end
    unreachableToldAt[key] = time()
    -- Over Battle.net, faction is no obstacle: say what IS known. That holds for
    -- a character known as our own this session even when this attempt fell
    -- back to a whisper (the library stopped listing it): it logged off or
    -- switched.
    if transport == "BNET" or LibSync.seen[key] then
        Print("|cffff8800" .. name .. " cannot be reached through Battle.net|r - they logged "
            .. "off or switched character, so this sync cannot go through.")
        return
    end
    local mine = UnitFactionGroup and UnitFactionGroup("player")
    local theirs = KnownFaction(key)
    if mine and theirs and theirs ~= mine then
        Print("|cffff8800" .. name .. " is " .. theirs .. " and you are " .. mine .. "|r - addon "
            .. "messages do not cross factions, so this sync cannot go through.")
    elseif mine and theirs then
        Print("|cffff8800" .. name .. " cannot be reached|r - they are offline, so this sync "
            .. "cannot go through.")
    else
        Print("|cffff8800" .. name .. " cannot be reached|r - offline, or on the other faction "
            .. "(addon messages do not cross factions), so this sync cannot go through.")
    end
end

-- The recovery request that just left (#449) did not reach this peer: it
-- stays eligible this session, and its tries are given back. A signal well
-- after it left is about a later message, not the request.
local function RecoveryUnreachable(key)
    local c = key and recoveryCounted[key]
    if not c or (time() - c.at) > UNREACHABLE_ECHO then return end
    recoveryDone[key], recoveryCounted[key] = "unreachable", nil
    for _, p in ipairs(c.entries) do
        local entries = MissedPulls()[p[1]]
        local e = type(entries) == "table" and entries[p[2]]
        if type(e) == "table" and e.peer == key and (tonumber(e.tries) or 0) > 0 then
            SetMissedPull(p[1], p[2], { peer = e.peer, short = e.short, tries = tonumber(e.tries) - 1 })
        end
    end
end

-- Unreachable, from either signal - the chat line or TargetOffline at send
-- time: the current manual attempt must not push, a sync the player typed
-- is told once, and a recovery request just sent doesn't count (#449).
function NoteUnreachable(name, key, transport)
    RecoveryUnreachable(key)
    if syncAttempt[key] then syncAttempt[key].unreachable = true end
    if manualSyncAt[key] and (time() - manualSyncAt[key]) <= 30 then
        SayUnreachable(name, key, transport)
    end
end

do
    local addFilter = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
        or ChatFrame_AddMessageEventFilter
    if addFilter then
        addFilter("CHAT_MSG_SYSTEM", function(_, _, text)
            return OurEcho(text) ~= nil
        end)
    end
end

------------------------------------------------------------
-- Own accounts through LibAccountSync (#198)
------------------------------------------------------------
-- The library carries one whole message to ONE own account (SendTo), proven
-- ours, and delivers what our accounts send us (OnMessage). AltStable keeps
-- everything else: what to send, when, the gates, the merge.
--
-- Three messages, each a library payload (opaque bytes, binary-safe):
--   REQ8|<watermark>    a request, exactly the whisper command
--   DB8|<deflated>      a reply or a push: the payload ChunkAndSendPayload
--                       would chunk, deflated (no addon-channel encoding)
--   CAP8, CAP8|1       "do you run AltStable on the library?" and "yes": the handshake
-- and, for a database too large for one (#789, below): REQ8|+<watermark>, DB8 in
-- parts, MORE8.
-- An unknown command is dropped: a newer AltStable's, or nonsense.
--
-- A peer is on the library once an AltStable message came from it that way
-- (LibSync.peers), and that starts with CAP8. The library lists every own
-- account that runs ANY addon on it - GlassChat alone, say - so CAP8 is how we
-- learn which of them run AltStable. Nothing else reaches our own accounts
-- across factions and rulesets since the legacy channel went (#206): a v0.10
-- AltStable, which only spoke that, no longer syncs with us over Battle.net.
--
-- Only with a copy that delivers INDEPENDENT messages (inst.messages, r5+).
-- r4's delivery is a snapshot floor: a database overtaken by a later request
-- or ping was dropped silently (LibAccountSync#18). Checked when used, like
-- SendTo: an instance made by an older copy gains functions when a newer copy
-- loads, which can be after this file.
--
-- CAP8 is a question, CAP8|1 its answer. A question is always answered (a
-- peer that reloaded has forgotten us and asks again), at most every few
-- seconds; an answer is never answered, so two accounts cannot ping-pong.
LibSync.MSG_DB  = "DB"  .. PROTOCOL_VERSION
LibSync.MSG_CAP = "CAP" .. PROTOCOL_VERSION
LibSync.PING_EVERY, LibSync.PING_TRIES = 30, 5
-- A full database refused this session as too large (#789), by guid:
-- { raw, bytes, cap, scope, at }, its size before and after deflate, the cap it
-- missed, and the sync scope and time it was refused at. And whether a refused
-- answer was already said in chat.
LibSync.refusedFull = {}
LibSync.REFUSED_HOLD = 600   -- seconds a refusal stands for the next answers

-- A database too large for one message goes in parts (#789; the plan, agreed
-- with Codex, is on the issue). The sender builds it once (a list of records,
-- then the trailing lines) and sends the first part; the receiver merges each
-- part as it lands and asks for the next:
--   REQ8|+<watermark>   a request from a client that takes parts. An older one
--                       reads the same number: tonumber("+5000") is 5000.
--   DB8|<deflated>      a part, ending with ==PART==:<id>:<k>:<next>: the list,
--                       this part's first entry, and the next one's (0: none).
--   MORE8|<id>|<next>   the receiver's: send on; 0, all of it is here. An older
--                       AltStable drops it.
-- The watermark, the live sync's credit and "complete" wait for the last part,
-- so a broken transfer starts over from where the last whole one ended.
-- Resuming it instead lost data: a plugin's stamp can be older than its
-- record's, and a moved watermark then filtered it out for good.
LibSync.MSG_MORE   = "MORE" .. PROTOCOL_VERSION
LibSync.PART       = "==PART=="
-- The watermark a database was built from, said in the last part, and in a
-- single message to an account that takes parts. See LibSync.Covers.
LibSync.SINCE      = "==SINCE=="
LibSync.SINGLE_RAW = 110 * 1024   -- over this, not even tried as one message
LibSync.PART_RAW   = 64 * 1024    -- a part's size before deflate: 10 to 20 KB on
                                  -- the wire, well inside the 45 s stall watch
LibSync.LIST_HOLD  = 300          -- seconds a list waits for its next MORE8
LibSync.CHAIN_HOLD = 120          -- a transfer with no part for this long is over
LibSync.takesParts = {}   -- guid -> true: its last request said so
LibSync.out        = {}   -- guid -> the list being sent to it
LibSync.chain      = {}   -- AuthKey -> the transfer coming from it
LibSync.starts     = {}   -- guid -> the sid of the last first part taken from it
LibSync.pinged = {}      -- guid -> { at, n }: our CAP8 questions to them
LibSync.answered = {}    -- guid -> when our CAP8|1 last went, taken by the library

function LibSync.Usable()
    local inst = LibSync.inst
    return inst ~= nil and inst.messages == true and type(inst.SendTo) == "function"
        and BNetEnabled()
end

-- Forget who runs it: Battle.net went away, or the switch went off.
function LibSync.Forget()
    local had = next(LibSync.peers) ~= nil
    LibSync.peers, LibSync.pinged, LibSync.answered, LibSync.asked = {}, {}, {}, {}
    LibSync.takesParts, LibSync.out, LibSync.chain = {}, {}, {}
    if had then LibSync.PeersChanged() end
end

-- Ask an own account on the library for its data - until one request has
-- actually gone out (Codex, #212). The first one can be refused (the library
-- has no nonce of theirs yet) or fail on the way, and a peer marked found
-- after it was never asked again: their data stayed stale all session while
-- they had ours. So a request counts only once the library reports it sent;
-- until then each message from them, and each ping tick, asks again. Forced
-- past the request throttle: the login whisper to a whitelisted own account
-- sets it, and may have gone nowhere (the other faction, or not online yet).
-- Bounded: FETCH_TRIES failed requests, then it waits for LibSync.Forget (a
-- Battle.net reconnect, the switch turned back on). A peer refused for good is
-- never asked (the callers check; RequestCharacters checks again), and one the
-- library stops listing has no route, so its tries fail and run out.
LibSync.FETCH_TRIES = 30
function LibSync.Fetch(name)
    local key = AuthKey(name)
    local state = key and LibSync.asked[key]
    if not key or state == true or state == "pending" or not RequestCharacters then return end
    local failed = state or 0
    if failed >= LibSync.FETCH_TRIES then return end
    LibSync.asked[key] = "pending"
    local function done(ok)
        if LibSync.asked[key] == "pending" then LibSync.asked[key] = ok and true or failed + 1 end
    end
    if not RequestCharacters("BNET", name, true, done) then done(false) end
end

-- One message to one GUID. True when the library took it: onDone(ok) then
-- runs exactly once, when it is on the wire or has failed. False when it was
-- refused: nothing was sent, and onDone never runs.
--
-- The library can report BEFORE SendTo returns (a peer without our nonce yet
-- is "failed"/"not-ready" at once, and ChatThrottleLib can send at once), so
-- its report is held until the return value says which case this is.
function LibSync.SendGuid(guid, msg, onDone, target)
    if not LibSync.Usable() or type(guid) ~= "string" then return false end
    local accepted, early
    local function report(ok)
        if not ok and target and NoteUnreachable then NoteUnreachable(target, AuthKey(target), "BNET") end
        if onDone then onDone(ok) end
    end
    local function result(_, status)
        if accepted == nil then
            early = status
        elseif accepted then
            report(status == "sent")
        end
    end
    local okCall, r, why = pcall(LibSync.inst.SendTo, guid, msg, result)
    accepted = okCall and r == 1
    if accepted and early ~= nil then report(early == "sent") end
    -- Refused: the library's reason ("too-large", "not-ready", ...), when it gave one.
    return accepted, (not accepted and okCall) and why or nil
end

-- The library route: "BNET", or a whisper to our own account on it. Never a
-- WHISPER_DIRECT (an answer to a whisper goes back the way it came) and never
-- a group channel.
function LibSync.RouteFor(channel, target)
    if channel ~= "BNET" and channel ~= "WHISPER" then return nil end
    if not LibSync.Usable() then return nil end
    return LibSync.Peer(target)
end

-- A request: over the library to a peer that runs it, else the whisper wire.
-- A refusal falls back for this one message - still to this one peer, never a
-- broadcast: a whisper if it was one, and for "BNET" nothing at all
-- (onSent(false), as for any unreachable peer).
-- `prio` is the whisper wire's: the library has no priorities, so a request can
-- wait behind a database still draining to the same account (a few seconds).
-- `quiet` (#603): an automatic request (live sync, its safety net) whose send
-- fails is not the manual attempt's - the library's failure does not reach
-- NoteUnreachable, which would mark the current /alts sync as unreachable and
-- skip its push. The caller's own onSent handles it.
function LibSync.SendRequest(msg, channel, target, prio, onSent, quiet)
    local p = LibSync.RouteFor(channel, target)
    -- Over the library it says that we take parts (#789); whispered, it doesn't.
    local wm = p and msg:match("^" .. MSG_REQUEST_V .. "|(%d+)$")
    local libMsg = wm and (MSG_REQUEST_V .. "|+" .. wm) or msg
    if p and LibSync.SendGuid(p.guid, libMsg, onSent, not quiet and target or nil) then return end
    QueueWire(msg, channel, target, prio, onSent)
end

-- The handshake. Each of our own accounts the library lists and we have not
-- heard on it yet gets a CAP8 question, every 30 s at most, five times. SendTo
-- to a peer whose nonce we lack is refused - and makes the library say hello
-- (at most every 5 s, its own limit) - so a refused question is not counted
-- as a try: it is asked again at the next tick, which is what makes first
-- contact quick now that no legacy hello comes first. Refusals have their own
-- budget, 30 (5 minutes of ticks): an account that runs no addon on the
-- library at all never gets a nonce, and must not be said hello to all
-- session. Five unanswered questions, or the refusals spent, mean it runs no
-- AltStable on the library (GlassChat alone, or a v0.10 AltStable): asked
-- again only after Battle.net reconnects or the switch is turned back on
-- (LibSync.Forget), and it can always ask us.
LibSync.PING_REFUSALS = 30
function LibSync.Ping()
    if not LibSync.Usable() then return end
    local ok, listed = pcall(LibSync.inst.Peers)
    if not ok or type(listed) ~= "table" then return end
    local now = time()
    for _, q in ipairs(listed) do
        local key = AuthKey(q.name)
        local known = key and LibSync.peers[key]
        -- Heard on the library, but our request for their data has not gone
        -- out yet (refused at first contact, say): ask again (LibSync.Fetch).
        if known and known.guid == q.guid and SyncAuthFor(q.name) ~= AUTH_NEVER then
            LibSync.Fetch(q.name)
        end
        local asked = type(q.guid) == "string" and (LibSync.pinged[q.guid] or { at = 0, n = 0 })
        if asked and not (known and known.guid == q.guid) and asked.n < LibSync.PING_TRIES
            and (asked.r or 0) < LibSync.PING_REFUSALS and (now - asked.at) >= LibSync.PING_EVERY then
            if LibSync.SendGuid(q.guid, LibSync.MSG_CAP) then
                LibSync.pinged[q.guid] = { at = now, n = asked.n + 1, r = asked.r }
            else
                LibSync.pinged[q.guid] = { at = asked.at, n = asked.n, r = (asked.r or 0) + 1 }
            end
        end
    end
end

function LibSync.TellTooLarge(target, bytes, noAttribution)
    if noAttribution and LibSync.toldTooLarge then return end
    LibSync.toldTooLarge = true
    Print(("|cffff8800Your character database is too large to send to %s over Battle.net|r "
        .. "(%d KB compressed; the limit is 32 KB). If that account runs an older AltStable, update it: "
        .. "newer versions send it in parts. Or shrink it: turn off the modules you don't use "
        .. "(Options > Modules, then /reload) or forget characters you don't need "
        .. "(right-click one > Forget). Hiding a character doesn't shrink it.")
        :format(tostring(target), math.ceil(bytes / 1024)))
end

-- True when the payload was taken: onDone(ok), optional, then runs once, when
-- it has gone (over the library: the library's report; whispered: the last
-- message, the DONE) or has failed. False, with the library's reason, when
-- nothing went over Battle.net: onDone never runs. `quiet`: the caller has a
-- smaller payload to try, so a too-large refusal is not reported yet.
-- `noAttribution` (#603): a reply to a request; a failure is not the current
-- /alts sync's (NoteUnreachable), which would cancel the push the player typed.
-- A Battle.net payload just over the cap is taken and tried again at level 8
-- on the next frame (#670): its onDone then gets (false, "too-large") when that
-- is refused too, or (false, "cancelled") when `allowed()` (default: the peer
-- not refused for good) no longer holds then, or it left the library. `narrower`,
-- given for a delta, is called instead when level 8 is refused as too large: the
-- caller's smaller payload, which then owns onDone.
-- `full`: the whole database. As an answer to a request, one just refused is
-- refused again without deflating it (#789).
local function ChunkAndSendPayload(payload, channel, target, onDone, quiet, noAttribution, allowed, narrower, full)

    -- Our own account on the library: the whole payload as one message. A
    -- refusal (no nonce yet, too large, switched off) falls through to the
    -- chunks below, still to this one peer, when it was a whisper. Over
    -- "BNET" there is no other way: nothing goes, as to any unreachable peer,
    -- and the requester's stall watch says so.
    local libPeer = LibSync.RouteFor(channel, target)
    -- The scope this payload was built under, in this same frame: a refusal at
    -- level 8 comes a frame later, and the scope may have changed by then
    -- (Codex, #790).
    local scope = ScopeGeneration()
    local why
    if libPeer and LibDeflate then
        -- Too large never gets better by asking again, and nothing else
        -- carries it over Battle.net: say so, here, rather than leave the
        -- other side's stall watch to guess. Mostly a full database gets this
        -- big - about 9 KB deflated per 28 characters.
        -- Once a session for an answer to a request: a peer that never got a
        -- first reply asks for everything at each sync (#789). A sync the
        -- player typed always gets its answer.
        -- Only an older AltStable gets here: a current one takes parts.
        local function tooLarge(bytes) LibSync.TellTooLarge(target, bytes, noAttribution) end
        -- Answering requests, one just refused is refused again as it is, until
        -- it has shrunk enough that it could fit (n bytes less take about n
        -- off the deflated size at most). Its size is only an estimate: other
        -- content can deflate better (Codex, #790), so this holds for a few
        -- minutes, never for a sync the player typed, and never across a
        -- scope change, whose owed reply a refusal spends.
        local held = full and noAttribution and channel == "BNET" and LibSync.refusedFull[libPeer.guid]
        local since = held and time() - held.at
        if held and held.scope == scope and since >= 0 and since < LibSync.REFUSED_HOLD
           and held.bytes - math.max(0, held.raw - #(payload or "")) > held.cap then
            if not quiet then tooLarge(held.bytes) end
            return false, "too-large"
        end
        local function noteRefused(bytes, cap)
            if not full then return end
            LibSync.refusedFull[libPeer.guid] = { raw = #(payload or ""), bytes = bytes, cap = cap,
                                                  scope = scope, at = time() }
        end
        local msg = LibSync.MSG_DB .. "|" .. LibDeflate:CompressDeflate(payload or "", SYNC_DEFLATE)
        local sent
        sent, why = LibSync.SendGuid(libPeer.guid, msg, onDone, not noAttribution and target or nil)
        if sent then return true end
        if why == "too-large" and channel == "BNET" then
            -- Just over at level 5: level 8 may fit, as it did before #669 -
            -- a delta too, before its narrower form drops relayed records.
            -- Taken, then: onDone runs once, from the next frame.
            if #msg > LibSync.MAX_PAYLOAD and #msg <= LibSync.MAX_PAYLOAD * SYNC_TIGHT_MARGIN then
                C_Timer.After(0, function()
                    -- The player may have refused the peer since (Codex, #670).
                    local still = LibSync.RouteFor(channel, target)
                    local ok = still and still.guid == libPeer.guid
                    if ok then
                        if allowed then ok = allowed() else ok = SyncAuthFor(target) ~= AUTH_NEVER end
                    end
                    if not ok then
                        if onDone then onDone(false, "cancelled") end
                        return
                    end
                    local tight = LibSync.MSG_DB .. "|" .. LibDeflate:CompressDeflate(payload or "", SYNC_DEFLATE_TIGHT)
                    local sent8, again = LibSync.SendGuid(libPeer.guid, tight, onDone, not noAttribution and target or nil)
                    if sent8 then return end
                    if again == "too-large" then noteRefused(#tight, LibSync.MAX_PAYLOAD) end
                    if again == "too-large" and narrower then return narrower() end
                    if again == "too-large" and not quiet then tooLarge(#tight) end
                    if onDone then onDone(false, again) end
                end)
                return true
            end
            -- Held to the margin, not the cap: under it, level 8 gets its try.
            noteRefused(#msg, LibSync.MAX_PAYLOAD * SYNC_TIGHT_MARGIN)
            if not quiet then tooLarge(#msg) end
        end
    end
    -- false: nothing went (#422), so a reply owed in full stays owed - unless
    -- it was too large, which asking again never fixes: then the deltas that
    -- still fit must not wait behind it.
    if channel == "BNET" then return false, why end

    -- Compress the whole payload once (DEFLATE crushes the repetitive recipe
    -- data), then make it addon-channel safe. The body is opaque bytes chunked
    -- at byte boundaries; the receiver reassembles, checksums, decodes, and
    -- decompresses.
    local encoded
    if LibDeflate then
        encoded = LibDeflate:EncodeForWoWAddonChannel(
            LibDeflate:CompressDeflate(payload or "", SYNC_DEFLATE))
    else
        encoded = payload or ""   -- defensive; LibDeflate ships in the .toc
    end

    local chunks = {}
    for pos = 1, #encoded, MAX_CHUNK do
        chunks[#chunks + 1] = encoded:sub(pos, pos + MAX_CHUNK - 1)
    end
    if #chunks == 0 then chunks[1] = "" end   -- empty payload => one empty chunk

    local total    = #chunks
    local checksum = ComputeChecksum(encoded)

    -- One stream id per send, echoed in every CHUNK and the DONE, so the
    -- receiver never mixes this stream with a concurrent/retried one.
    streamCounter = streamCounter + 1
    local sid = streamCounter

    -- Hand every chunk (then the DONE) to ChatThrottleLib at BULK priority. CTL
    -- paces them at the game's real outbound rate — far faster than the old
    -- 1s/chunk sleep and without over-sending — and preserves FIFO order per
    -- destination, so the DONE reliably lands after the last chunk. No manual
    -- C_Timer pacing needed.
    for idx, chunk in ipairs(chunks) do
        local header = MSG_CHUNK_V .. "|" .. sid .. "|" .. idx .. "/" .. total .. "|"
        QueueWire(header .. chunk, channel, target)
    end
    QueueWire(MSG_DONE_V .. "|" .. sid .. "|" .. checksum, channel, target, nil, onDone)
    return true

end

------------------------------------------------------------
-- Send full DB  (line-aligned chunks, throttled to avoid packet loss)
-- channel: "GUILD", "WHISPER", "PARTY", etc.
-- target:  required for WHISPER, nil otherwise
------------------------------------------------------------

-- sinceTS: when replying to a delta REQ, only the characters changed since the
-- requester's watermark are sent. Omitted (nil) => full DB (a manual push, where
-- we don't know what the target already has).
-- Stagger replies with entropy from OUR OWN name plus the clock, so two
-- clients answering the same broadcast do not pick the same moment
-- (math.random alone is seeded identically right after launch). Deterministic,
-- and distinct per character: between 1.0 and 4.0 seconds.
--
-- The whole name, surname included. Two characters sharing a first name is
-- exactly what Forever surnames produce, so seeding from "Kalden" alone hands
-- both clients the same delay - the collision this exists to prevent.
local function ReplyDelay(name, now)
    local seed = 0
    name = tostring(name or "")
    for i = 1, #name do seed = seed + string.byte(name, i) end
    return 1 + ((seed + ((now or 0) % 1000)) % 30) / 10
end

-- The list being sent to this account, unless its MORE8 stopped coming.
function LibSync.ListFor(guid)
    local list = LibSync.out[guid]
    if list and time() - list.at > LibSync.LIST_HOLD then
        LibSync.out[guid] = nil
        return nil
    end
    return list
end

-- The list's next part, sent. True when the library took it. Else false and:
-- "smaller" (over the cap: the list's budget is cut, try again on a later
-- frame), "too-large" with the bytes (one entry alone is over it: nothing to
-- cut), or the library's reason.
function LibSync.SendPart(guid, list)
    local first, last, size = list.next, list.next, #list.entries[list.next]
    while list.entries[last + 1] and size + 1 + #list.entries[last + 1] <= list.budget do
        last = last + 1
        size = size + 1 + #list.entries[last]
    end
    local nxt = list.entries[last + 1] and last + 1 or 0
    local text = table.concat(list.entries, "\n", first, last)
        .. (nxt == 0 and "\n" .. LibSync.SINCE .. ":" .. list.since or "")
        .. "\n" .. LibSync.PART .. ":" .. list.id .. ":" .. first .. ":" .. nxt
    -- The list's own time, and only once everything is in (the watermark).
    if nxt == 0 then text = text .. "\n" .. SEND_TIME .. ":" .. list.now end
    local msg = LibSync.MSG_DB .. "|" .. LibDeflate:CompressDeflate(text, SYNC_DEFLATE)
    -- Gone isn't received (Codex, #791): what the list settles waits for the
    -- receiver's own word, a MORE8 for 0 (SendMore).
    local function report(ok)
        if ok then return end
        if LibSync.out[guid] == list then LibSync.out[guid] = nil end
        for _, f in ipairs(list.done) do f(ok) end
    end
    local sent, why
    if #msg > LibSync.MAX_PAYLOAD then
        why = "too-large"
    else
        sent, why = LibSync.SendGuid(guid, msg, report, list.target)
    end
    if sent then
        list.next, list.at = nxt, time()
        if nxt == 0 then list.entries = nil end   -- kept for the receiver's word only
        return true
    end
    if why ~= "too-large" then return false, why end
    if first == last then return false, why, #msg end
    -- Under what this one held, so it always holds less.
    list.budget = math.min(size - 1, math.floor(size * LibSync.MAX_PAYLOAD / #msg * 0.9))
    return false, "smaller"
end

-- A database to an account that takes parts: in one message when it fits, else
-- the first part, and the list kept for its MORE8. build(sinceTS) gives the
-- list's entries. Returns as ChunkAndSendPayload does; `whisper()` is the way
-- left when the library refuses a push that came as a whisper.
function LibSync.SendInParts(peer, target, sinceTS, build, onDone, noAttribution, allowed, whisper)
    local guid = peer.guid
    sinceTS = math.max(0, math.floor(tonumber(sinceTS) or 0))
    local attribute = not noAttribution and target or nil
    local attempt

    -- Cutting smaller costs another deflate: on the next frame, if this may
    -- still go then.
    local function later(budget)
        C_Timer.After(0, function()
            local still, ok = LibSync.Peer(target), nil
            if still and still.guid == guid then
                if allowed then ok = allowed() else ok = SyncAuthFor(target) ~= AUTH_NEVER end
            end
            if not ok then
                if onDone then onDone(false, "cancelled") end
                return
            end
            local went, why = attempt(budget)
            if not went and onDone then onDone(false, why) end
        end)
        return true
    end

    -- Each try builds the list afresh: the database and the message's sid must
    -- be of the same frame, or a change announced between the two would count
    -- as sent (Codex, #789).
    function attempt(budget)
        local entries = build(sinceTS)
        if not budget then
            local text = table.concat(entries, "\n") .. "\n" .. LibSync.SINCE .. ":" .. sinceTS
                .. "\n" .. SEND_TIME .. ":" .. time()
            if #text <= LibSync.SINGLE_RAW then
                local msg = LibSync.MSG_DB .. "|" .. LibDeflate:CompressDeflate(text, SYNC_DEFLATE)
                local sent, why = nil, "too-large"
                if #msg <= LibSync.MAX_PAYLOAD then
                    sent, why = LibSync.SendGuid(guid, msg, onDone, attribute)
                end
                if sent then return true end
                if why ~= "too-large" then
                    if whisper then return whisper() end
                    return false, why
                end
                return later(LibSync.PART_RAW)
            end
            budget = LibSync.PART_RAW
        end
        -- Over a whole database still on its way, a delta would leave out what
        -- had not arrived yet (Codex, #789): the new list is whole as well, and
        -- settles what the old one owed.
        local held = LibSync.ListFor(guid)
        local full = sinceTS == 0
        local done = { onDone }
        if held and held.full then
            if not full then entries, full = build(0), true end
            for _, f in ipairs(held.done) do done[#done + 1] = f end
        end
        -- Never an id used before, a /reload included: a late MORE8 must not
        -- fit a newer list.
        LibSync.lastListId = math.max(time(), (LibSync.lastListId or 0) + 1)
        local list = { id = LibSync.lastListId, entries = entries, next = 1, budget = budget, now = time(),
                       at = time(), full = full, since = full and 0 or sinceTS, done = done, scope = ScopeGeneration(), target = attribute,
                       noAttribution = noAttribution }
        LibSync.out[guid] = list   -- before the send: its report can come at once
        local sent, why, bytes = LibSync.SendPart(guid, list)
        if sent then return true end
        LibSync.out[guid] = held
        if why == "smaller" then return later(list.budget) end
        if why == "too-large" then
            LibSync.TellTooLarge(target, bytes, noAttribution)
        elseif whisper then
            return whisper()
        end
        return false, why
    end
    return attempt()
end

-- A MORE8: the next part of the list it names, and only that. Anything else (a
-- list replaced, a part asked twice, one built before the scope changed) is
-- dropped; the next request starts over.
function LibSync.SendMore(name, guid, body)
    local id, k = body:match("^(%d+)|(%d+)$")
    local list = LibSync.ListFor(guid)
    if not id or not list or list.busy or tonumber(id) ~= list.id or tonumber(k) ~= list.next then return end
    local function go()
        if LibSync.out[guid] ~= list then return end
        if list.next == 0 then   -- all of it is there
            LibSync.out[guid] = nil
            for _, f in ipairs(list.done) do f(true) end
            return
        end
        local p = LibSync.Peer(name)
        if not (p and p.guid == guid and MayServe(name)) or list.scope ~= ScopeGeneration() then
            LibSync.out[guid] = nil
            return
        end
        local sent, why, bytes = LibSync.SendPart(guid, list)
        list.busy = (why == "smaller") or nil
        if list.busy then C_Timer.After(0, go); return end
        if sent then return end
        LibSync.out[guid] = nil
        if why == "too-large" then LibSync.TellTooLarge(name, bytes, list.noAttribution) end
        for _, f in ipairs(list.done) do f(false, why) end
    end
    go()
end

-- onDone(ok) and the returns: ChunkAndSendPayload's. noAttribution: a reply
-- to a request (ServeSyncRequest), see ChunkAndSendPayload. allowed: whether a
-- send deferred to a later frame (#670) may still go, see ChunkAndSendPayload.
local function SendFullDatabase(channel, target, sinceTS, onDone, noAttribution, allowed)

    channel = channel or "GUILD"

    -- By default only send characters from the current account.
    -- If sendAllAccounts is enabled in config, send everything.
    AltStableConfig = AltStableConfig or {}
    -- Read at each build: one deferred to a later frame must not use the
    -- setting of before (Codex, #791).
    local function accountOnly() return not AltStableConfig.sendAllAccounts end

    -- A reply without Professions can't carry a star (#422), and the peer's
    -- watermark moves past it anyway: the one-time full reply its bootstrap
    -- gives every peer (wishDeltaRepair) is owed again, for when it is back.
    if AltStableConfig.wishDeltaRepair and not AltStable.HasPlugin("professions") then
        AltStable.SetConfigValue("wishDeltaRepair", nil)
    end

    -- The camps and the list order (#171), to the player's own other account
    -- only - after the last record, where every parser reads past them - with
    -- the records of everyone in a camp.
    local own = target and OwnBNetPeer(target)
    local toOwn = own and AltStable.CampSyncLines
    local function trailing()
        local lines = {}
        if toOwn then
            for _, line in ipairs(AltStable.CampSyncLines()) do lines[#lines + 1] = line end
            -- And the settings, when the player chose to sync them.
            for _, line in ipairs(AltStable.PrefsSyncLines and AltStable.PrefsSyncLines() or {}) do
                lines[#lines + 1] = line
            end
        end
        -- Which characters we scan (#281), to our own account only: a friend
        -- has no use for it, and it is the word our own account trusts.
        local mine = own and Provenance.Line()
        if mine then lines[#lines + 1] = mine end
        return lines
    end
    local function members() return toOwn and AltStable.CampMemberGuids() or nil end
    local function build(ownMarksOnly)
        local lines = trailing()
        table.insert(lines, 1, (SerializeFullDB(accountOnly(), sinceTS, members(), ownMarksOnly)))
        -- Our clock, so the requester can keep its watermark in OUR frame.
        lines[#lines + 1] = SEND_TIME .. ":" .. time()
        return table.concat(lines, "\n")
    end

    -- To an account that takes parts (#789): the same records and lines, as a
    -- list. The lines are its last entry, so they land once every record has:
    -- a camp loses the members the receiver has no record of.
    local libPeer = LibDeflate and LibSync.RouteFor(channel, target)
    if libPeer and LibSync.takesParts[libPeer.guid] then
        return LibSync.SendInParts(libPeer, target, sinceTS, function(since)
            local _, entries = SerializeFullDB(accountOnly(), since, members())
            for i, e in ipairs(entries) do entries[i] = e .. "\n" .. CHAR_SEP end
            local lines = table.concat(trailing(), "\n")
            if lines ~= "" or #entries == 0 then entries[#entries + 1] = lines end
            return entries
        end, onDone, noAttribution, allowed, channel == "WHISPER" and function()
            return ChunkAndSendPayload(build(false), channel, target, onDone, nil, noAttribution, allowed)
        end or nil)
    end

    -- A delta too large for Battle.net (Codex, #450): the records we relayed
    -- (changedAt on a character we don't scan) can add up - a whole account
    -- received at once marks every record - and the requester's watermark
    -- only moves on a reply, so every later delta would carry them and be
    -- refused too, our own changes with them. Then the delta goes without
    -- them: what this delta would have been before #422, plus our own marks.
    -- Declared: the relayed records it leaves out reach that peer with their
    -- next change, or a full sync.
    -- The whole delta goes first, at level 8 too when just over the cap at 5
    -- (Codex, #670); only when it cannot fit at all does the narrower one go.
    -- After a level-8 refusal that is on a later frame, so it takes onDone over.
    local delta = (tonumber(sinceTS) or 0) > 0
    local function narrowerLater()
        C_Timer.After(0, function()
            local ok
            if allowed then ok = allowed() else ok = SyncAuthFor(target) ~= AUTH_NEVER end
            if not ok then
                if onDone then onDone(false, "cancelled") end
                return
            end
            local went, why = ChunkAndSendPayload(build(true), channel, target, onDone, nil, noAttribution, allowed)
            if not went and onDone then onDone(false, why) end
        end)
    end
    local went, why = ChunkAndSendPayload(build(false), channel, target, onDone, delta, noAttribution, allowed,
                                          delta and narrowerLater or nil, not delta)
    if went == false and why == "too-large" and delta then
        went, why = ChunkAndSendPayload(build(true), channel, target, onDone, nil, noAttribution, allowed)
    end
    return went, why

end


-- Defined here because it needs SendFullDatabase, and declared far above
-- because the message handler needs it. See the note by the forward
-- declaration for why the scope bookkeeping lives in here.
local function DefineSyncServing()
    function ServeSyncRequest(peer, sinceTS, channel)
        AltStableConfig = AltStableConfig or {}
        -- Scope and watermark keys stay as PeerShort, matching what is already
        -- persisted under them; only the authorization side is case-folded.
        local owedShort = PeerShort(peer)

        -- Served a peer who was waiting (through /alts sync consent, say):
        -- the prompt and the Options list must stop showing the question.
        local pk = AuthKey(peer) or owedShort
        if pendingAuth[pk] then
            pendingAuth[pk] = nil
            SyncAuthChanged()
        end

        -- ALWAYS a whisper, to the character that asked.
        --
        -- A request arriving on GUILD used to be answered on GUILD, so every
        -- guild member received the database - including the ones who had not
        -- been authorized and the ones explicitly denied. Authorizing one peer
        -- must not authorize a broadcast, and there is no reason for an answer
        -- to a question to reach anyone but the asker. BroadcastDB is a
        -- separate, deliberate act.
        -- And on the transport the question came in on (Codex, #142): a
        -- Battle.net request gets a Battle.net answer, a whisper a whisper.
        local replyChannel = (channel == "BNET") and "BNET" or "WHISPER_DIRECT"
        local replyTarget = peer
        if not peer or peer == "" then return end
        SyncLog(peer .. " requested sync — sending data.")
        local delay = ReplyDelay(AltStable.API.PlayerFullName(), time())
        C_Timer.After(delay, function()
            -- Consent has to be CURRENT, not merely not-revoked. The reply is
            -- staggered by a few seconds, and in that window the player can
            -- read the name and change their mind - by denying, or by typing
            -- /alts forget-peer, which drops the answer back to "ask". Testing
            -- only for NEVER let the second one through: the stored decision
            -- said ask and the database went out anyway.
            -- MayServe: approved for good, or named by us in /alts sync
            -- moments ago - and never a NEVER.
            if not MayServe(peer) then
                Print("|cffff8800" .. peer
                    .. " is no longer approved - nothing was sent.|r")
                return
            end

            -- The scope generation is spent HERE, not when the reply was
            -- scheduled. Marking a peer "answered in full at generation N"
            -- before knowing whether the answer goes out meant a cancelled
            -- reply consumed the scope change: re-approving them afterwards
            -- got a delta again, and the newly eligible records - stamped
            -- below every watermark - were never sent at all.
            local generation = ScopeGeneration()
            AltStableConfig.peerScopeGeneration = AltStableConfig.peerScopeGeneration or {}
            local owed = (AltStableConfig.peerScopeGeneration[owedShort] or 0) < generation
            if owed then
                sinceTS = 0   -- our scope changed since this peer last heard from us
            end
            -- A watermark from beyond our own clock: a current requester caps
            -- it below our clock at our last reply, so this one is an older
            -- client's (which kept a fast third party's stamp) or our clock
            -- went back. Either way changedAt can't be trusted against it.
            if (tonumber(sinceTS) or 0) > WatermarkCeiling(time()) then sinceTS = 0 end

            -- Spent only when the reply went (#422): Battle.net refusing it
            -- (not ready yet), or the library taking it and then reporting it
            -- failed (Codex, #450), leaves it owed for the next request. Too
            -- large is spent all the same, so the next request gets a delta.
            local function spend()
                local held = AltStableConfig.peerScopeGeneration or {}
                if (held[owedShort] or 0) < generation then
                    held[owedShort] = generation
                    AltStable.SetConfigValue("peerScopeGeneration", held)
                end
            end
            -- why: a level-8 retry refused as too large too (#670), which is
            -- spent like a refusal here.
            local went, why = SendFullDatabase(replyChannel, replyTarget, sinceTS,
                                               owed and function(ok, late)
                                                   if ok or late == "too-large" then spend() end
                                               end or nil, true,
                                               function() return MayServe(peer) end)
            if owed and went == false and why == "too-large" then spend() end
        end)
    end

    function RememberPendingRequest(peer, sinceTS, channel)
        local key = AuthKey(peer)
        if not key then return end
        local now = time()
        local prev = pendingAuth[key]
        pendingAuth[key] = { name = peer, since = sinceTS, channel = channel, at = now,
                             told = prev and prev.told or nil }
        SyncAuthChanged()   -- the prompt and the Options list

        -- Say it once per minute per peer. A client that retries - and ours
        -- does, on every login and every resync - must not turn a single
        -- unanswered question into a wall of chat.
        if prev and prev.told and (now - prev.told) < NOTICE_EVERY then return end
        pendingAuth[key].told = now

        -- The FULL identity, realm and all, in the text and in both commands.
        --
        -- Showing PeerShort meant the prompt said "Faraway Name is asking" and
        -- told the player to type /alts allow Faraway Name - which grants the
        -- LOCAL character of that name while the cross-realm requester stays
        -- pending. A prompt whose own instruction authorizes the wrong person
        -- is worse than no prompt.
        local shown = peer
        Print("|cffff8800" .. shown .. " is asking for your character database.|r "
            .. "Nothing has been sent. "
            .. "|cffffff00/alts allow " .. shown .. "|r to share with them from now on, "
            .. "|cffffff00/alts deny " .. shown .. "|r to refuse them for good.")
    end
end

-- Answer on the player's behalf, and remember the answer. Returns whether the
-- name was usable, so the slash command can tell the difference between "done"
-- and "I do not know what you mean".
function AltStable.AllowSyncPeer(peer)
    if not SetSyncAuth(peer, AUTH_AUTO) then return false end
    local key = AuthKey(peer)
    local req = pendingAuth[key]
    Print("Sharing with |cff88ff88" .. key .. "|r from now on.")
    -- Serve what they already asked for, if it is still their question. Beyond
    -- the TTL, wait for them to ask again rather than replying to something
    -- from another session.
    -- Cleared before serving, so the serve does not announce a half-done
    -- answer; announced once below.
    pendingAuth[key] = nil
    if req and (time() - (req.at or 0)) <= PENDING_TTL then
        ServeSyncRequest(req.name or key, req.since or 0, req.channel)
        -- And ask them back, so the exchange goes both ways: they asked
        -- because they want ours; we were never sent theirs (or refused it,
        -- unasked). Only when they are there to ask - a pending request says so.
        RequestCharacters(req.channel == "BNET" and "BNET" or "WHISPER_DIRECT", req.name or key, true)
    end
    refusedNotified[key] = nil
    SyncAuthChanged()
    return true
end

function AltStable.DenySyncPeer(peer)
    if not SetSyncAuth(peer, AUTH_NEVER) then return false end
    local key = AuthKey(peer)
    pendingAuth[key] = nil
    -- Any consent from /alts sync is left: a never overrides it everywhere,
    -- and forgetting them clears it.
    DropPeerStreams(peer)
    SyncAuthChanged()
    Print("Refusing |cffff8888" .. (PeerShort(peer) or key)
        .. "|r. They will not be told, will not be asked about again, "
        .. "and we will not push to them either.")
    return true
end

-- Drop the stored answer. Says what will ACTUALLY happen next rather than
-- assuming: clearing an answer for a whitelisted peer falls back to the
-- whitelist, which means auto, not ask. Printing "they will be asked about
-- again" there would tell the player the opposite of the truth - and the
-- player most likely to type this is one who denied someone they had
-- whitelisted and now wants to reconsider.
function AltStable.ForgetSyncPeer(peer)
    if not SetSyncAuth(peer, nil) then return false end
    ClearConsent(peer)
    SyncAuthChanged()
    local shown = PeerShort(peer) or AuthKey(peer)
    local whitelisted = false
    for _, w in ipairs((AltStableConfig or {}).whitelist or {}) do
        if AuthKey(w) == AuthKey(peer) then whitelisted = true end
    end
    if SyncAuthFor(peer) == AUTH_AUTO and not whitelisted then
        Print("Forgotten |cffffff00" .. shown .. "|r - but they are your own account on "
            .. "Battle.net, so they are served again. Switch off \"Sync with your other "
            .. "accounts through Battle.net\" in Options to stop that too.")
    elseif SyncAuthFor(peer) == AUTH_AUTO then
        Print("Forgotten |cffffff00" .. shown .. "|r - but they are on your whitelist, "
            .. "so they are served again. |cffffff00/alts whitelist remove " .. shown
            .. "|r to stop that too.")
    else
        Print("Forgotten |cffffff00" .. shown .. "|r - they will be asked about again.")
    end
    return true
end

DefineSyncServing()

------------------------------------------------------------
-- Request sync
--
-- RequestCharacters fires a REQ to a single target.  It throttles
-- duplicate requests to the same peer within REQUEST_THROTTLE seconds
-- so /alts followed quickly by another /alts (or PLAYER_LOGIN +
-- CHAT_MSG_SYSTEM peer-online firing close together) doesn't double
-- up.  `force=true` bypasses the throttle for explicit user actions
-- like /alts sync.  Returns true if a REQ was actually sent.
------------------------------------------------------------

-- Sync-watch: after we ask a peer for data, watch for it to arrive so the user
-- always gets closure — a "complete" line, a "stalled" line, or a "no response"
-- line — instead of silence when a peer is offline or still loading addons.
-- Keyed by realm-less short name (same as the delta watermark). The deadline is
-- pushed out on every chunk received, so an actively-transferring large sync is
-- never falsely reported; the check only fires after SYNC_WATCH_TIMEOUT of quiet.
local SYNC_WATCH_TIMEOUT = 45      -- seconds of silence before we report a stall
local syncWatch = {}              -- [peerShort] = { name, deadline, sawData }

-- Best-effort online check for a sync peer: true/false when we can find them in
-- the guild roster or friends list, nil when we can't tell. Used to avoid the
-- pointless "no sync response" warning for a peer that's simply offline — we
-- auto-re-request when they come online (CHAT_MSG_SYSTEM), so silence is correct.
local function IsPeerOnline(name)
    if not name then return nil end
    -- Your own other account found through Battle.net is online by definition.
    if OwnBNetPeer(name) then return true end
    local short = PeerShort(name):lower()

    if IsInGuild and IsInGuild() and GetNumGuildMembers and GetGuildRosterInfo then
        for i = 1, (GetNumGuildMembers() or 0) do
            local gname, _, _, _, _, _, _, _, online = GetGuildRosterInfo(i)
            if gname and PeerShort(gname):lower() == short then
                return online and true or false
            end
        end
    end

    if C_FriendList and C_FriendList.GetNumFriends and C_FriendList.GetFriendInfoByIndex then
        for i = 1, (C_FriendList.GetNumFriends() or 0) do
            local info = C_FriendList.GetFriendInfoByIndex(i)
            if info and info.name and PeerShort(info.name):lower() == short then
                return info.connected and true or false
            end
        end
    end

    return nil
end

local function CheckSyncWatch(short)
    local w = syncWatch[short]
    if not w then return end       -- cleared by CompleteStream => sync finished OK
    local now = time()
    if now >= w.deadline then
        local say = w.manual and Print or SyncLog
        if w.sawData then
            say("|cffff8800Sync from " .. w.name .. " stalled|r — partial data, no completion. Try |cffffff00/alts sync " .. w.name .. "|r.")
        else
            -- Only warn when the peer is CONFIRMED online (worth flagging: still
            -- loading, or an older AltStable that isn't answering). If they're
            -- confirmed offline, OR we can't tell — which is the norm for your own
            -- alts on another account, since they aren't in your guild/friends list
            -- — stay silent. We re-request automatically when they come online
            -- (CHAT_MSG_SYSTEM peer-online handler), so a timeout for an unreachable
            -- peer is just noise.
            if IsPeerOnline(w.name) == true then
                say("|cff888888No sync response from " .. w.name .. "|r — they're online but didn't reply (they may not have allowed you yet, or are still loading addons, or are on an older AltStable).")
            end
        end
        syncWatch[short] = nil
    else
        -- Activity pushed the deadline out; re-check when it next expires.
        C_Timer.After((w.deadline - now) + 1, function() CheckSyncWatch(short) end)
    end
end

-- Begin (or restart) watching for a response from `target`.
-- manual (#603): a sync the player typed. Its stall is said in chat; an
-- automatic one's goes to the sync log. Kept when a later automatic request
-- replaces the watch, so the player still hears about theirs.
local function WatchSyncPeer(target, manual)
    if not target then return end
    local short = PeerShort(target)
    local held = syncWatch[short]
    local fresh = not held
    syncWatch[short] = { name = target, deadline = time() + SYNC_WATCH_TIMEOUT, sawData = false,
                         manual = (manual or (held and held.manual)) and true or nil }
    if fresh then
        C_Timer.After(SYNC_WATCH_TIMEOUT + 1, function() CheckSyncWatch(short) end)
    end
end

-- Called on each chunk received from a peer: push the stall deadline out and
-- record that data is flowing, and when a stream completes: stop watching.
local function NoteSyncActivity(peer)
    local w = syncWatch[PeerShort(peer)]
    if w then w.deadline = time() + SYNC_WATCH_TIMEOUT; w.sawData = true end
end
local function ClearSyncWatch(peer)
    syncWatch[PeerShort(peer)] = nil
end
-- How to say a problem with a sync from `peer` (#603): in chat when the player
-- typed that sync (its watch is manual), else in the sync log - the next pull
-- retries an automatic one, and nothing in it is the player's to act on.
local function SaySyncProblem(peer)
    local w = peer and syncWatch[PeerShort(peer)]
    return (w and w.manual) and Print or SyncLog
end

-- wmOverride (#449): the watermark to ask with instead of the saved one - the
-- missed-pull recovery's 0. Such a request is outside the throttle: neither
-- checked nor recorded, so it never suppresses an ordinary pull.
-- manual (#603): the player typed it (its stall is said in chat). quiet: an
-- automatic request whose send failure is its own (LibSync.SendRequest).
function RequestCharacters(channel, target, force, onSent, wmOverride, manual, quiet)

    channel = channel or "GUILD"

    if target then
        -- Never a request to a peer refused for good: whoever calls - a login
        -- broadcast, the came-online notice, /alts sync - the answer is read
        -- when the request goes out.
        if SyncAuthFor(target) == AUTH_NEVER then return false end
        local now = time()
        if not force and not wmOverride then
            if LibSync.Receiving(target) then return false end   -- its parts are coming (#789)
            local last = lastRequestedAt[AuthKey(target) or target]
            if last and (now - last) < REQUEST_THROTTLE then
                return false
            end
        end
        -- By peer key: "Name" and "Name-Realm" are one peer (#58).
        if not wmOverride then lastRequestedAt[AuthKey(target) or target] = now end
    end

    -- Carry our delta watermark for this peer so they can send only what
    -- changed since we last heard from them. A peer on older code ignores the
    -- extra payload and replies with a full DB (correct, just unoptimized).
    local wm = wmOverride or (target and GetPeerWatermark(target)) or 0
    -- Through ChatThrottleLib at ALERT, not raw: a request can go out while
    -- CTL is still draining BULK chunks (a reply, a broadcast), and a raw send
    -- then lands with the outbound budget already spent and risks a silent
    -- server-side drop. ALERT also puts it ahead of that queue - which
    -- /alts sync relies on, since its request is the reachability check that
    -- decides whether the push goes out at all.
    LibSync.SendRequest(MSG_REQUEST_V .. "|" .. wm, channel, target, "ALERT", onSent, quiet)
    WatchSyncPeer(target, manual)
    -- We asked, so their answer may come in (#61) - if it starts in time.
    if target then GrantConsent(target, false, true) end
    return true

end

------------------------------------------------------------
-- Fan-out helpers — send to all configured targets
------------------------------------------------------------

local function BroadcastDB()
    local targets = GetSyncTargets()
    for _, t in ipairs(targets) do
        SendFullDatabase(t.channel, t.target)
    end
end

------------------------------------------------------------
-- BroadcastRequest fires a REQ at every whitelisted peer.  Each
-- per-peer call goes through the throttle, so a peer we just talked
-- to gets skipped.  Returns the list of peers we actually pinged so
-- the caller can give meaningful user feedback.
------------------------------------------------------------

local function BroadcastRequest(force, manual)
    local targets = GetSyncTargets()
    local pinged, skipped = {}, {}
    for _, t in ipairs(targets) do
        local ok = RequestCharacters(t.channel, t.target, force, nil, nil, manual)
        if ok then
            pinged[#pinged + 1] = t.target
        else
            skipped[#skipped + 1] = t.target
        end
    end
    return pinged, skipped
end

------------------------------------------------------------
-- Battle.net discovery (#58, #198)
------------------------------------------------------------
-- The library finds our own accounts and proves them ours. A scan here keeps
-- it in step with the Battle.net sync switch and asks each account it lists
-- whether it runs AltStable (LibSync.Ping); an answer is handled in
-- LibSync.OnMessage, which announces the account and asks for its data.

function AltStable.IsOwnBNetPeer(name) return OwnBNetPeer(name) ~= nil end

-- The route a sync the player types takes: over the library to an own account
-- on it (BNET - the only way across factions and rulesets), unless it is
-- whitelisted, whose whisper is the route the player configured (a whisper to
-- an own account on the library still goes over it, and falls back to the
-- whisper when refused); otherwise the whisper.
function AltStable.SyncChannelFor(name)
    local key = AuthKey(name)
    if not key or not OwnBNetPeer(name) then return "WHISPER" end
    for _, w in ipairs((AltStableConfig or {}).whitelist or {}) do
        if AuthKey(w) == key then return "WHISPER" end
    end
    return "BNET"
end

------------------------------------------------------------
-- Who is online now (Last Online)
--
-- lastUpdate moves when a scan changes something, not while a character is
-- played, so on its own it said "9m ago" about the character being played and
-- "15m ago" about one logged off two minutes before.
--
-- Online is the character played here, and a character on our other account
-- that we have HEARD from lately. Asked only while it can be seen: while the
-- sheet is shown (its grid, row tooltips and the Roster pane are all in it),
-- "HERE8|?|<guid>" goes to our own accounts that run AltStable when it opens
-- and every HERE_EVERY after; each answers "HERE8|!|<guid>", sheet open or
-- not, and "BYE8|<guid>" at logout ends it at once (best effort - a crash says
-- nothing, so the silence does; measured on 70938, a /reload's bye arrives
-- and a logout's to the character list does not).
-- The character is the one the message NAMES. The library proves the account
-- ours, but its idea of which character sent it lags a character switch:
-- Battle.net goes on showing the old character for a while, so a druid's
-- answers were credited to the Draveka just logged off, who read Online and
-- then "0m ago" long after leaving. For the same reason no other message
-- counts, and neither does the library's peer list (where a message can go:
-- for an account Battle.net shows blank it keeps the last binding while the
-- account is online at all).
--
-- When last heard is kept for the session; the character's own logout stamp
-- (PLAYER_LOGOUT, below) arrives with that account's next sync.
-- HERE8 and BYE8 are new commands: an older AltStable drops them unread
-- (LibSync.OnMessage ignores what it does not know).
------------------------------------------------------------
LibSync.MSG_HERE = "HERE" .. PROTOCOL_VERSION   -- "|?|<guid>" asks, "|!|<guid>" answers
LibSync.MSG_BYE  = "BYE"  .. PROTOCOL_VERSION   -- "|<guid>"
LibSync.MSG_CHG  = "CHG"  .. PROTOCOL_VERSION   -- "|<guid>": something changed here, ask (#603)
LibSync.HERE_EVERY, LibSync.HERE_TIMEOUT = 20, 50   -- one lost answer is not a logoff
local heardAt, leftAt, onlineNow, answeredHere = {}, {}, {}, {}   -- [guid]
local askedHereAt, redrawnAt = 0, 0
LibSync.REDRAW_EVERY = 60   -- "3m ago" counts on while the sheet stays open

local function SheetShown()
    local f = rawget(_G, "AltStableSheet")
    return f ~= nil and f:IsShown() and true or false
end

function AltStable.IsCharacterOnline(guid)
    if not guid then return false end
    if guid == UnitGUID("player") then return true end
    local at = heardAt[guid]
    return at ~= nil and not leftAt[guid] and (time() - at) <= LibSync.HERE_TIMEOUT
        and BNetEnabled()
end

-- What Last Online shows and sorts by: now while online, else the later of the
-- record's own stamp and the last time this session heard from it.
function AltStable.LastOnline(char)
    if type(char) ~= "table" then return nil end
    if AltStable.IsCharacterOnline(char.guid) then return time() end
    local stamp, heard = tonumber(char.lastUpdate), char.guid and heardAt[char.guid]
    if heard and (not stamp or heard > stamp) then return heard end
    return stamp
end

-- Who is online as of now, and a redraw when that changed: an account that
-- stopped answering is noticed here, on the ticker.
function LibSync.NoteOnline()
    local set, changed = {}, false
    for guid in pairs(heardAt) do
        if AltStable.IsCharacterOnline(guid) then
            set[guid] = true
            if not onlineNow[guid] then changed = true end
        end
    end
    for guid in pairs(onlineNow) do
        if not set[guid] then changed = true end
    end
    onlineNow = set
    if changed and AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

-- The character a message names: a character GUID, or nil.
function LibSync.NamedGuid(text)
    return type(text) == "string" and text:match("^(Player%-[%w%-]+)$") or nil
end

-- What we say: kind "?" (a question) or "!" (an answer), as the character played.
function LibSync.HereMessage(kind)
    return LibSync.MSG_HERE .. "|" .. kind .. "|" .. tostring(UnitGUID("player"))
end

-- A character named by our own account (the library proved it ours): alive, or leaving.
function LibSync.Heard(guid, leaving)
    heardAt[guid] = time()
    leftAt[guid] = leaving or nil
    LibSync.NoteOnline()
end

-- `msg` to the own accounts that run AltStable, less any refused for good
-- (LibSync.ExtPeers, the set the sync and the public channel use).
function LibSync.SendToPeers(msg)
    for _, p in ipairs(LibSync.ExtPeers()) do LibSync.SendGuid(p.guid, msg) end
end

-- The question, while the sheet is shown: at most every `gap` seconds (the
-- ticker passes HERE_EVERY; the sheet opening asks again after a few).
function AltStable.AskWhoIsOnline(gap)
    if not SheetShown() then return end
    local now = time()
    if now - askedHereAt < (gap or 5) then return end
    askedHereAt = now
    LibSync.SendToPeers(LibSync.HereMessage("?"))
end

-- Every 10 s (the handshake's ticker): ask, notice who went quiet, and redraw
-- once a minute so "Xm ago" does not stand still while the sheet stays open
-- (the owner, watching it). Nothing while the sheet is closed.
function LibSync.OnlineTick()
    if not SheetShown() then return end
    AltStable.AskWhoIsOnline(LibSync.HERE_EVERY)
    LibSync.NoteOnline()
    local now = time()
    if now - redrawnAt >= LibSync.REDRAW_EVERY then
        redrawnAt = now
        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
    end
end

local function ScanOwnAccounts()
    AltStable._bnetLastScan = time()
    -- The library follows the same switch (the Options toggle rescans) - told
    -- only when it differs: each SetEnabled writes the store and starts a
    -- library scan, and this runs on every Battle.net event.
    local inst, on = LibSync.inst, (AltStableConfig or {}).bnetSync ~= false
    if inst and type(inst.SetEnabled) == "function" and type(inst.IsEnabled) == "function" then
        local okE, now = pcall(inst.IsEnabled)
        if not okE or now ~= on then pcall(inst.SetEnabled, on) end
    end
    if not BNetEnabled() then
        LibSync.Forget()
        return
    end
    LibSync.Ping()
end
AltStable.RescanOwnAccounts = ScanOwnAccounts

-- Coalesced: Battle.net events can come many times a second.
local bnetScanPending = false
local function RequestBNetScan()
    if bnetScanPending then return end
    bnetScanPending = true
    C_Timer.After(2, function()
        bnetScanPending = false
        ScanOwnAccounts()
    end)
end

-- For /alts auth and Options: who was found this session.
function AltStable.OwnBNetPeers()
    local out = {}
    if not BNetEnabled() then return out end
    for key in pairs(LibSync.peers) do
        local p = LibSync.Peer(key)
        if p then out[#out + 1] = p end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

local function ReceiveCharacter(c, sender)

    if not c or not c.guid then
        return
    end

    if RefuseIfForgotten(c) then return end

    -- Validate immutable fields before merging
    if not ValidateIncoming(c, sender) then
        return
    end

    -- The same merge as DeserializeFullDB, shared so the two paths cannot
    -- drift - they had: this one never got the first ownership fix.
    -- The record taken, or only a plugin's snapshot (#545): either redraws.
    local merged, advanced = MergeIncoming(c, sender)
    if not (merged or advanced) then return end

    if AltStable.RefreshSheet then
        AltStable.RefreshSheet()
    end

end

------------------------------------------------------------
-- Bounded auto-resync
--
-- Shared by both failure paths on the receiver — missing chunks AND a
-- checksum mismatch. Asks the peer for a fresh stream up to twice, then
-- gives up and resets the counter. `peer` is the full Name-Realm sender,
-- which is also a valid whisper target.
------------------------------------------------------------

-- Everything in flight from one peer: its buffers, its watch, its retries.
-- Called when a peer is refused mid-stream.
--
-- Matched by KEY, not by the text: the Options list passes the stored,
-- lower-cased key, and a player may type any case or form, while the buffers,
-- the watch and the retries are filed under the sender exactly as it arrived.
-- A text match left all three behind for "mid surname" vs "Mid Surname"
-- (review of #136).
function DropPeerStreams(peer)
    local key = AuthKey(peer)
    if not key then return end
    local function same(name) return name and AuthKey(name) == key end
    -- A dropped stream is REFUSED, not forgotten: if the peer is allowed again
    -- while it is still arriving, its remaining packets must not start a
    -- buffer from the middle - "1/2 chunks missing" and a resync. And the
    -- streams already refused stay refused, for the same reason (Codex, review
    -- of #136). The sweep clears both markers once the stream has gone quiet.
    local now = time()
    for bkey in pairs(incomingBuffers) do
        if same(bkey:match("^(.*)#%d+$")) then
            incomingBuffers[bkey] = nil
            refusedStreams[bkey] = now
        end
    end
    for short, w in pairs(syncWatch) do
        if same(w.name or short) then syncWatch[short] = nil end
    end
    for name in pairs(autoRetryCounts or {}) do
        if same(name) then autoRetryCounts[name] = nil end
    end
end

-- A stream we did not ask for, from someone we have not approved: said once
-- per peer per session, and not at all for a NEVER - they were answered.
function NoteRefusedStream(peer)
    if SyncAuthFor(peer) == AUTH_NEVER then return end
    local key = AuthKey(peer)
    if not key or refusedNotified[key] then return end
    refusedNotified[key] = true
    -- Allowing does not fetch what was refused - say how to get it.
    Print("|cffff8800" .. peer .. " sent character data you did not ask for|r - nothing was "
        .. "taken. |cffffff00/alts allow " .. peer .. "|r to accept theirs from now on, then "
        .. "|cffffff00/alts sync " .. peer .. "|r to exchange.")
end

local function RequestResync(peer, reason, transport)
    -- Recovery continues a stream already admitted; it never starts one with a
    -- peer refused for good.
    if SyncAuthFor(peer) == AUTH_NEVER then
        DropPeerStreams(peer)
        return
    end
    autoRetryCounts = autoRetryCounts or {}
    -- By peer key, like the buffers: one peer, one budget (#58).
    local rkey = AuthKey(peer) or peer
    autoRetryCounts[rkey] = (autoRetryCounts[rkey] or 0) + 1
    if autoRetryCounts[rkey] <= 2 then
        SaySyncProblem(peer)("|cffff8800Sync incomplete|r from " .. peer .. " — " .. reason ..
              " Auto-requesting resync (attempt " .. autoRetryCounts[rkey] .. "/2).")
        C_Timer.After(2, function()
            if SyncAuthFor(peer) == AUTH_NEVER then return end
            -- The way the failed stream came (Codex, #142). Quiet: its failure
            -- is not the current /alts sync's, which a live or safety-net
            -- pull's recovery could otherwise mark unreachable, skipping the
            -- push the player typed (Codex, review of #605). Its own watch
            -- (below) says a stall.
            LibSync.SendRequest(MSG_REQUEST_V .. "|" .. GetPeerWatermark(peer),
                              transport == "BNET" and "BNET" or "WHISPER_DIRECT", peer, "ALERT", nil, true)
        end)
        -- The retry's answer is a NEW stream: let it start, as the original
        -- was let in. This continues an admitted exchange; RequestResync is
        -- only ever reached from one (CompleteStream).
        GrantConsent(peer, false, true)
        WatchSyncPeer(peer)   -- give the retry its own fresh stall window
    else
        SaySyncProblem(peer)("|cffff0000Sync failed|r from " .. peer .. " — " .. reason ..
              " after 2 auto-retries. Try /alts sync " .. peer .. " manually.")
        autoRetryCounts[rkey] = nil
        ClearSyncWatch(peer)  -- already reported failure; don't also fire the watch
    end
end

------------------------------------------------------------
-- Finalize a received stream: verify completeness + checksum, then merge.
-- Called either immediately (buffer already complete on DONE) or after the
-- grace window (DONE arrived before a late/reordered chunk). Reads the
-- DONE's checksum stashed on the buffer as `buf.checksum`.
------------------------------------------------------------

-- Parts are still coming from this account (#789).
function LibSync.Receiving(name)
    local c = LibSync.chain[AuthKey(name) or ""]
    return c ~= nil and time() - c.at < LibSync.CHAIN_HOLD
end

-- The transfer this part belongs to, started by its first part; nil for a part
-- of a list that was replaced, which is merged and no more.
-- A first part counts only with a sid above the last one's: messages can land
-- out of order, and the older list is gone on the sender's side.
-- marks: the watermarks' own table as the transfer began. Whatever asks for
-- everything again (a forgotten character back, /alts cleanup, a module
-- switched on) replaces that table, and the transfer then moves no watermark:
-- what its first parts brought may be gone again.
function LibSync.ChainFor(peer, guid, sid, id, k)
    local key = AuthKey(peer)
    local c = key and LibSync.chain[key]
    if c and c.guid ~= guid then c = nil end
    if k ~= 1 then return c and c.id == id and c.want == k and c or nil end
    if not key or sid <= (LibSync.starts[guid] or 0) then return nil end
    LibSync.starts[guid] = sid
    AltStableConfig.peerWatermarks = AltStableConfig.peerWatermarks or {}
    c = { guid = guid, id = id, firstSid = sid, maxTS = 0, at = time(),
          marks = AltStableConfig.peerWatermarks }
    LibSync.chain[key] = c
    return c
end

-- Whether a database holds everything changed since our watermark for its
-- sender, so the watermark may move to its end. One built from a later one
-- doesn't: ours was reset since that request, and moving it would skip for good
-- what the reset was to bring back (Codex, #791). Nothing said: an older
-- AltStable, or a whisper, trusted as ever.
function LibSync.Covers(peer, buffer)
    local since = buffer:match("\n" .. LibSync.SINCE .. ":(%d+)\n" .. SEND_TIME .. ":%d+$")
        or buffer:match("\n" .. LibSync.SINCE .. ":(%d+)\n" .. LibSync.PART .. ":[^\n]*\n" .. SEND_TIME .. ":%d+$")
    local marks = AltStableConfig and AltStableConfig.peerWatermarks or {}
    return not since or tonumber(since) <= (marks[PeerShort(peer)] or 0)
end

-- The next part, asked for; the stall watch waits for it, longer than for a
-- first answer.
function LibSync.AskMore(peer, c)
    if not LibSync.Peer(peer) or SyncAuthFor(peer) == AUTH_NEVER then return end
    GrantConsent(peer, false, true)
    WatchSyncPeer(peer)   -- a typed sync's stays one
    NoteSyncActivity(peer)
    syncWatch[PeerShort(peer)].deadline = time() + LibSync.CHAIN_HOLD
    LibSync.SendGuid(c.guid, LibSync.MSG_MORE .. "|" .. c.id .. "|" .. c.want)
end

-- A part (#789), merged. Nothing but the last one's end counts as a sync.
function LibSync.ApplyPart(peer, buffer, guid, sid, id, k, nxt)
    local typed = SaySyncProblem(peer) == Print
    local c = LibSync.ChainFor(peer, guid, sid, id, k)
    local maxTS, peerNow = DeserializeFullDB(buffer, peer)
    if not c then
        if LibSync.LiveApplied then LibSync.LiveApplied(peer, guid, sid, true) end
        return
    end
    c.maxTS, c.at = math.max(c.maxTS, maxTS), time()
    if nxt ~= 0 then
        c.want = nxt
        local known = 0
        for _ in pairs(AltStableDB) do known = known + 1 end
        SyncLog("Part of " .. peer .. "'s data received. " .. known .. " characters known so far.")
        if LibSync.LiveApplied then LibSync.LiveApplied(peer, guid, c.firstSid, true, true) end
        LibSync.AskMore(peer, c)
        return
    end
    LibSync.chain[AuthKey(peer)] = nil
    ClearSyncWatch(peer)
    LibSync.SendGuid(guid, LibSync.MSG_MORE .. "|" .. id .. "|0")
    if AltStableConfig.peerWatermarks == c.marks and LibSync.Covers(peer, buffer) then
        AdvancePeerWatermark(peer, c.maxTS, peerNow)
    end
    local known = 0
    for _ in pairs(AltStableDB) do known = known + 1 end
    SyncLog("Sync with " .. peer .. " complete. " .. known .. " characters known.", typed)
    -- Only what changed before the list was built is in it: the first sid's.
    if LibSync.LiveApplied then LibSync.LiveApplied(peer, guid, c.firstSid, false, true) end
    if autoRetryCounts then autoRetryCounts[AuthKey(peer) or peer] = nil end
end

-- A complete, decoded payload from a peer, by either transport: a character
-- record or a whole (delta) database. The chunked stream's end (CompleteStream)
-- and a library message (LibSync.Receive) both land here. guid and sid (#603):
-- the library's sender and stream id, for the live sync's bookkeeping; a
-- whispered stream has neither.
function LibSync.Apply(peer, buffer, guid, sid)
    if guid and sid then
        local tail = buffer:match("\n(" .. LibSync.PART .. ":[^\n]*)$")
            or buffer:match("\n(" .. LibSync.PART .. ":[^\n]*)\n" .. SEND_TIME .. ":%d+$")
        local id, k, nxt = (tail or ""):match(":(%d+):(%d+):(%d+)$")
        if id then
            return LibSync.ApplyPart(peer, buffer, guid, sid, tonumber(id), tonumber(k), tonumber(nxt))
        end
    end
    -- A sync the player typed is told it finished, in chat (Codex, review of
    -- #605): its watch says so, read before it is cleared.
    local typed = SaySyncProblem(peer) == Print
    -- A complete, decodable payload arrived — stop the stall-watch for this peer.
    ClearSyncWatch(peer)

    -- Dispatch
    if buffer:sub(1, 5) == MSG_CHAR .. "\n" then
        local charPayload = buffer:sub(6)
        local c = DeserializeChar(charPayload)
        if c then
            Print(peer .. " sent character data for " .. (c.name or "unknown") .. ".")
            ReceiveCharacter(c, peer)
        end
    else
        SyncLog("Receiving data from " .. peer .. "...")
        local before = 0
        for _ in pairs(AltStableDB) do before = before + 1 end
        local maxTS, peerNow = DeserializeFullDB(buffer, peer)
        -- Advance our delta watermark for this peer so the next request only
        -- pulls what changes after this point.
        if LibSync.Covers(peer, buffer) then AdvancePeerWatermark(peer, maxTS, peerNow) end
        local after = 0
        for _ in pairs(AltStableDB) do after = after + 1 end
        local newChars = after - before
        if newChars > 0 then
            SyncLog("Sync with " .. peer .. " complete. " .. after .. " characters known (" .. newChars .. " new).", typed)
        else
            SyncLog("Sync with " .. peer .. " complete. " .. after .. " characters known.", typed)
        end
        if guid and sid and LibSync.LiveApplied then LibSync.LiveApplied(peer, guid, sid) end
    end

    -- Success — clear the retry budget.
    if autoRetryCounts then autoRetryCounts[AuthKey(peer) or peer] = nil end
end

local function CompleteStream(peer, bkey)
    local buf = incomingBuffers[bkey]
    if not buf then return end
    -- Over, whichever way this ends. Its id is not remembered: a whisper
    -- stream is ordered, so there are no stragglers to drop - and a client
    -- that restarts its stream ids on /reload would have a new stream taken
    -- for a late one (review of #142).
    local function finish()
        incomingBuffers[bkey] = nil
    end

    -- No never check here (#58): every way in has just made one - the last
    -- chunk and a complete DONE in the handler; a settle can only end in
    -- RequestResync, which refuses a never itself and merges nothing.

    -- Completeness
    local missing = {}
    for i = 1, buf.total do
        if buf.chunks[i] == nil then missing[#missing + 1] = i end
    end
    if #missing > 0 then
        local detail
        if #missing <= 8 then
            detail = table.concat(missing, ",")
        else
            local head = {}
            for i = 1, 8 do head[i] = missing[i] end
            detail = table.concat(head, ",") .. ",… (+" .. (#missing - 8) .. " more)"
        end
        finish()
        RequestResync(peer, #missing .. "/" .. buf.total .. " chunks missing (" .. detail .. ").", buf.transport)
        return
    end

    -- Reassemble in order, verify the checksum over the encoded stream, then
    -- decode + decompress back into the original payload.
    local ordered = {}
    for i = 1, buf.total do ordered[i] = buf.chunks[i] end
    local encoded = table.concat(ordered)

    local remoteChecksum = buf.checksum
    if remoteChecksum and remoteChecksum ~= "" then
        local localChecksum = ComputeChecksum(encoded)
        if localChecksum ~= remoteChecksum then
            SaySyncProblem(peer)("|cffff0000Checksum mismatch|r from " .. peer ..
                  " (expected " .. remoteChecksum .. ", got " .. localChecksum .. ").")
            finish()
            RequestResync(peer, "checksum mismatch.", buf.transport)
            return
        end
    end

    local buffer
    if LibDeflate then
        local decoded = LibDeflate:DecodeForWoWAddonChannel(encoded)
        buffer = decoded and LibDeflate:DecompressDeflate(decoded)
    else
        buffer = encoded
    end
    if not buffer then
        SaySyncProblem(peer)("|cffff0000Sync data from " .. peer .. " could not be decompressed|r; discarded.")
        finish()
        RequestResync(peer, "undecodable data.", buf.transport)
        return
    end

    LibSync.Apply(peer, buffer)
    finish()
end

-- A DB8 from our own account over the library: one whole payload, admitted
-- the way a whisper stream's first packet is - refused for good, or not
-- approved and not asked for, and it is dropped unread (MayAdmit refuses a
-- never; NoteRefusedStream says nothing to one). One difference: a stream
-- admitted at its first packet may finish after the consent window closes;
-- this payload is judged once, as it arrives, whole.
function LibSync.Receive(peer, deflated, guid, sid)
    if not MayAdmit(peer) then
        NoteRefusedStream(peer)
        return
    end
    NoteSyncActivity(peer)
    local buffer = LibDeflate and LibDeflate:DecompressDeflate(deflated or "")
    if not buffer then
        SaySyncProblem(peer)("|cffff0000Sync data from " .. peer .. " could not be decompressed|r; discarded.")
        RequestResync(peer, "undecodable data.", "BNET")
        return
    end
    LibSync.Apply(peer, buffer, guid, sid)
end

-- Every chunk present, with the DONE seen?
local function StreamReady(buf)
    if not buf.doneSeen or not buf.total or buf.total <= 0 then return false end
    for i = 1, buf.total do
        if buf.chunks[i] == nil then return false end
    end
    return true
end

-- A DONE arrived with chunks still missing: finalize once the stream goes
-- QUIET, not at a fixed moment. Each check compares the buffer's packet count
-- with the one it was scheduled at - any arrival since means "still coming",
-- so it waits again - and only acts on the very buffer it was made for, so a
-- replaced stream is never finalized by an old timer (#58, Codex).
local function ScheduleSettle(peer, bkey, buf)
    if buf.settling then return end
    buf.settling = true
    local wait = CHUNK_DONE_GRACE
    -- The count is taken when the check is SCHEDULED: read when it fires, it
    -- always matched, and a stream still arriving was finalized as missing.
    local check
    local function later()
        local seen = buf.touches
        C_Timer.After(wait, function() check(seen) end)
    end
    function check(seen)
        if incomingBuffers[bkey] ~= buf then return end
        if buf.touches ~= seen then later(); return end
        CompleteStream(peer, bkey)
    end
    later()
end

------------------------------------------------------------
-- Frame
------------------------------------------------------------

------------------------------------------------------------
-- Saved raid lockouts (P2)
--
-- Snapshot weekly raid saved-instances into flat, syncable
-- si_<name>@<difficulty> fields on the character record, so the Instances
-- plugin can render a cross-alt matrix. Value is a packed
-- "expiresAt|progress|total|maxPlayers|difficultyName" string. Absolute
-- expiry (rounded to the minute) means every client computes "resets in …"
-- locally and re-scans don't churn the delta sync. Raids only — the 5/hour
-- dungeon cap is deferred (see issue #20).
------------------------------------------------------------
-- The boss names of each raid, by "<name>@<difficulty>" (the key the lockout
-- and its killmask use), in the client's encounter order: what the Raids
-- plugin needs to turn a killmask into named bosses (#17). Account-wide and
-- kept on this machine, not synced: the names are the same for every
-- character, and the masks they read already sync.
--
-- Bit e-1 of ANOTHER character's mask is read against this list, which holds
-- only if the client lists a raid's encounters in a fixed order. So the list
-- is checked against every later scan:
--   * the same list: nothing to do;
--   * any boss in both lists at ANOTHER index: the order is not fixed, and a
--     mask taken against the old list would now name the wrong boss - so the
--     raid is marked `unstable` for good: "X/Y", never a name that might
--     belong to another boss. A rename does not hide a move (Codex, #223);
--   * the learned list minus bosses at its end, all in place: kept as `names`,
--     with the longer list beside it as `longest` (#745). A secret boss
--     (Umbrinoth) is in some saves of a raid and not in others, and each save's
--     names must last whichever is scanned last. Moves are checked against
--     `longest` too;
--   * otherwise (a boss renamed in its place, bosses added at the end): every
--     kept name is where it was, so the new list replaces the old one - a
--     hotfix rename must not switch the names off for good.
-- An entry not shaped as this writes it is replaced, never indexed blind: this
-- runs inside the lockout scan, and an error here would lose the whole scan.
-- The Raids plugin reads `longest` by the same rule (longestList).
-- `longest` when it is shaped as written: more names than `names`, each a
-- non-empty string, `names` its exact start. Anything else is never read: a
-- false or a hole among nine "names" is still length 9 in Lua 5.1 (Codex, #746).
local function LongerBossList(known)
    local list = known.longest
    if type(list) ~= "table" or type(known.names) ~= "table" or #list <= #known.names then return nil end
    for e = 1, #list do
        local n = list[e]
        if type(n) ~= "string" or n == "" or (e <= #known.names and known.names[e] ~= n) then return nil end
    end
    return list
end

function AltStable.LearnRaidEncounters(key, names)
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.raidEncounters = AltStableConfig.raidEncounters or {}
    local store = AltStableConfig.raidEncounters
    local known = store[key]
    if type(known) == "table" and type(known.names) == "table" then
        if known.unstable then return end
        -- `names` is always the start of `longest`, so `longest` holds both.
        local longest = LongerBossList(known)
        local base = longest or known.names
        local same, moved, shorter = #known.names == #names, false, #names < #base
        local was = {}
        for e, n in ipairs(base) do was[n] = e end
        for e = 1, #names do
            if known.names[e] ~= names[e] then same = false end
            if base[e] ~= names[e] then shorter = false end
            if was[names[e]] and was[names[e]] ~= e then moved = true end
        end
        if same then
            -- One not shaped as written goes, or it would outlast every rescan.
            if known.longest == nil or longest then return end
            known.longest = nil
        elseif moved then
            known.unstable = true
        elseif shorter then
            store[key] = { names = names, longest = base }
        else
            store[key] = { names = names }
        end
    else
        store[key] = { names = names }
    end
    AltStable.OnConfigChanged("raidEncounters")
end

-- The raids we know, by map ID, under the client's own English names (its Map
-- table, 1.60.1.71619). GetSavedInstanceInfo's name is in the client's language,
-- so a Korean lockout matched no row and never met an English one (#781). Stored
-- under these, it does, on older versions too; an English client's keys are the
-- names it always wrote. Anything else keeps the name the client gave.
local RAID_BY_MAP = {
    [3052] = "The Barrow Deeps", [2981] = "Hyjal Summit", [249] = "Onyxia's Lair",
    [409] = "Molten Core", [469] = "Blackwing Lair", [309] = "Zul'Gurub",
    [509] = "Ruins of Ahn'Qiraj", [531] = "Ahn'Qiraj Temple", [533] = "Naxxramas",
}

local function ScanSavedInstances()
    local guid = UnitGUID("player")
    local char = guid and AltStableDB and AltStableDB[guid]
    if not char or not GetNumSavedInstances or not GetSavedInstanceInfo then return end

    local now = time()
    local newSet = {}
    for i = 1, GetNumSavedInstances() do
        local name, _, reset, difficulty, locked, extended, _, isRaid,
              maxPlayers, difficultyName, numEncounters, encounterProgress, _, mapID = GetSavedInstanceInfo(i)
        name = mapID and RAID_BY_MAP[mapID] or name
        -- Raids only. isRaid isn't always reliable on 2.5.5, so also accept any
        -- lockout with more than 5 max players (excludes 5-man heroics either way).
        local raidish = isRaid or (maxPlayers and maxPlayers > 5)
        if name and raidish and (locked or extended) and reset and reset > 0 then
            -- Round to the minute: a later re-scan reports the same reset moment
            -- via a smaller `reset`, so now+reset is stable and won't re-bump.
            local expiresAt = math.floor((now + reset) / 60) * 60
            local diff = tostring(difficulty or 0)
            local key = "si_" .. name .. "@" .. diff
            newSet[key] = expiresAt .. "|" .. (encounterProgress or 0) .. "|"
                       .. (numEncounters or 0) .. "|" .. (maxPlayers or 0) .. "|" .. (difficultyName or "")

            -- Per-boss kill state as a positional bitmask (bit e-1 set = encounter e
            -- dead). The Raids plugin reads it against the names learned below
            -- (#17): each name from the same API row as its kill flag, so no
            -- static list has to match the client's encounter order.
            -- Stored as a SEPARATE si_boss_<name>@<diff> field, NOT appended to the
            -- si_ value: the "si_boss_" prefix still matches the existing "^si_"
            -- serialize / clear / orphan-drop rules, so it syncs, gets cleaned up on
            -- expiry, and old clients can't resurrect a stale mask — while
            -- parseLockout rejects it (the value has no pipes), so no protocol bump is
            -- needed. Boss NAMES are not synced either way. Routed through newSet like
            -- every other field so the diff below flags `changed` and the delta sync
            -- picks it up.
            if type(GetSavedInstanceEncounterInfo) == "function"
               and numEncounters and numEncounters > 0 then
                local mask, names = 0, {}
                for e = 1, numEncounters do
                    local bossName, _, isKilled = GetSavedInstanceEncounterInfo(i, e)
                    -- `== true`, not truthiness: a numeric flag (0 for alive)
                    -- must not count every boss dead (review of #223).
                    if isKilled == true then mask = mask + 2 ^ (e - 1) end
                    -- The name from the SAME row as its kill flag (#17), so no
                    -- static list has to agree with the client's order. Only a
                    -- row shaped as Retail's (a name, then a true/false flag)
                    -- counts; one that is not leaves the raid without names.
                    if names and type(bossName) == "string" and bossName ~= ""
                       and type(isKilled) == "boolean" then
                        names[e] = bossName
                    else
                        names = nil
                    end
                end
                if mask > 0 then
                    newSet["si_boss_" .. name .. "@" .. diff] = tostring(mask)
                end
                if names then AltStable.LearnRaidEncounters(name .. "@" .. diff, names) end
            end
        end
    end

    local changed = false
    for k in pairs(char) do
        if type(k) == "string" and k:find("^si_") and newSet[k] == nil then
            char[k] = nil; changed = true            -- lockout expired / no longer saved
        end
    end
    for k, v in pairs(newSet) do
        if char[k] ~= v then char[k] = v; changed = true end
    end
    if changed then
        AltStable.TouchCharacter(guid)
        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
    end
end
AltStable.ScanSavedInstances = ScanSavedInstances
-- Ask the server to (re)populate saved-instance info; the reply fires
-- UPDATE_INSTANCE_INFO, which runs ScanSavedInstances. Cheap to call on login
-- and when the sheet opens.
AltStable.RequestLockouts = function() if RequestRaidInfo then RequestRaidInfo() end end

------------------------------------------------------------
-- Mail with expiry (P2)
--
-- Mail is only readable while a mailbox is open, so we scan on
-- MAIL_INBOX_UPDATE then, and only then: one also comes at login, with an inbox
-- not loaded yet that reads as empty (seen in game 2026-12-27: it cleared the
-- summary, and ended the gold on its way there, #604). We snapshot a tiny synced summary onto the character
-- record: how many mails carry something to lose (items or money), the
-- soonest expiry, and the total money. `daysLeft` from GetInboxHeaderInfo
-- gives the client's own remaining lifetime, so we don't have to model the
-- 30-day / 3-day (returned/COD) rules ourselves. Expiry is stored absolute
-- and rounded to the minute — same trick as lockouts: a later re-scan reports
-- the same moment via a smaller daysLeft, so now+daysLeft is stable and won't
-- churn the delta sync every time a mailbox is opened.
--
-- Caveat: data is only as fresh as each alt's last mailbox visit — inherent
-- to the API (there's no background mail poll). CheckMailAlerts is login-only.
--
-- The inbox is read through the embedded LibMailbox-1.0 (shared with
-- GlassMail, GlassMail docs/PLAN.md "M3"), whose Summary over a live scan is
-- the rule above exactly. Looked up when the scan runs, never captured: a
-- newer copy another addon embeds replaces the functions on the same table.
-- Nothing is written when the library isn't ready (a newer copy failed
-- half-way) or the scan couldn't read every header (secret counts, a withheld
-- header, a missing row): an unreadable inbox is not an empty one, so the
-- fields, lastUpdate and the sheet stay as they were.
------------------------------------------------------------
-- One of our characters, from a mail's "First Surname" or "First Surname-Realm".
-- Names are unique region-wide on Forever, so the name decides; the realm only
-- settles a tie a database could still hold. nil when it is no one of ours.
function AltStable.OwnCharacterGuid(who)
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

local MAIL_ALERT_DAYS = 7   -- warn on login about mail expiring within this window
AltStable.MAIL_ALERT_DAYS = MAIL_ALERT_DAYS   -- the Mail column's colours (#617) warn alike

local function ScanMail()
    local guid = UnitGUID("player")
    local char = guid and AltStableDB and AltStableDB[guid]
    if not char or not GetInboxNumItems or not GetInboxHeaderInfo then return end
    local LM = LibStub and LibStub("LibMailbox-1.0", true)
    if not (LM and LM.Ready()) then return end
    local scan = LM.ScanInbox()
    if not scan.headers then return end

    -- Only mail with something to lose (attachments or gold) and days left:
    -- { count, money, soonest } (soonest absolute, rounded to the minute), or nil.
    local now = time()
    local sum = LM.Summary(scan.mails, now)
    local count, money, soonest = 0, 0, nil
    if sum then count, money, soonest = sum.count, sum.money, sum.soonest end

    -- Of those, the soonest that will be DELETED rather than returned to its
    -- sender (#517): the client says which, as Blizzard's inbox does
    -- (InboxItemCanDelete: a returned mail, the Auction House's, the game's).
    -- The same mails as Summary counts, the same clock.
    local lost
    for _, m in ipairs(scan.mails or {}) do
        local holds = type(m) == "table" and not m.secret
            and ((m.itemCount and m.itemCount > 0) or (m.money and m.money > 0))
            and m.daysLeft and m.daysLeft > 0
        if holds and InboxItemCanDelete(m.index) == true then
            local at = LM.Expires(m.daysLeft, now)
            if not lost or at < lost then lost = at end
        end
    end

    local changed = false
    local function set(k, v)
        if char[k] ~= v then char[k] = v; changed = true end
    end
    if count > 0 then
        set("mail_count",  count)
        set("mail_expiry", soonest)
        set("mail_money",  money)
        set("mail_lost",   lost)
    else
        for _, k in ipairs({ "mail_count", "mail_expiry", "mail_money", "mail_lost" }) do
            if char[k] ~= nil then char[k] = nil; changed = true end
        end
    end
    -- When the inbox was read, for the gold mailed to this character (#604).
    local MG = AltStable.MailGold
    if MG then changed = MG.InboxRead(char, scan, changed, now) end
    if changed then
        AltStable.TouchCharacter(guid)
        if MG then MG.Changed() elseif AltStable.RefreshSheet then AltStable.RefreshSheet() end
    end
end
AltStable.ScanMail = ScanMail

-- Login notification: one line per alt whose mail expires within
-- MAIL_ALERT_DAYS, soonest first. Reads persisted/synced data (no mailbox
-- needed) and is gated by AltStableConfig.mailAlertsEnabled.
--
-- Only the soonest deadline is kept (#424). Once it has passed, an alt that
-- had more than one such mail may still have some waiting, due any time up to
-- 31 days after the visit (player mail), so it stays listed, after the dated
-- ones, as "visit the mailbox again" - until a visit rescans the box, which
-- replaces or clears the summary. One mail past its deadline is gone.
local function CheckMailAlerts()
    if not AltStableConfig or AltStableConfig.mailAlertsEnabled == false then return end
    if not AltStableDB then return end

    local now = time()
    local threshold = now + MAIL_ALERT_DAYS * 86400
    local alerts, revisit, lost = {}, {}, {}
    for _, c in pairs(AltStableDB) do
        local exp = tonumber(c.mail_expiry)
        local count = tonumber(c.mail_count) or 0
        -- Mail the game will DELETE at expiry, not return (#517): checked on
        -- its own, so a return already due can't hide a deletion due tomorrow.
        local del = tonumber(c.mail_lost)
        local deleting = del and del > now and del <= threshold
        if deleting then
            -- Said once when the soonest of all is that deletion: then this
            -- line carries the count the other would have (expiries are
            -- rounded to the minute, so a return and a deletion due in the
            -- same minute match; Codex review of #576).
            lost[#lost + 1] = { name = c.name or "?", class = c.class, exp = del,
                                count = (exp == del) and count or nil }
        end
        -- The soonest of all, unless it is that same deletion, said above.
        if exp and exp > now and exp <= threshold and not (deleting and exp == del) then
            alerts[#alerts + 1] = { name = c.name or "?", class = c.class, exp = exp, count = count }
        elseif exp and exp <= now and count > 1 then
            revisit[#revisit + 1] = { name = c.name or "?", class = c.class, count = count }
        end
    end
    if #alerts == 0 and #revisit == 0 and #lost == 0 then return end
    table.sort(lost, function(a, b) return a.exp < b.exp end)
    table.sort(alerts, function(a, b) return a.exp < b.exp end)
    table.sort(revisit, function(a, b) return a.name < b.name end)

    local function In(at)
        local left = at - now
        if left >= 86400 then return math.floor(left / 86400) .. "d" end
        if left >= 3600 then return math.floor(left / 3600) .. "h" end
        return math.max(1, math.floor(left / 60)) .. "m"
    end
    local function Who(a)
        return ((AltStable.ClassColor and AltStable.ClassColor(a.class)) or "|cffffffff") .. a.name .. "|r"
    end

    if #lost > 0 then
        Print("|cffff2020Mail that will be deleted, not returned:|r")
        for _, a in ipairs(lost) do
            -- The count covers every mail, returned ones too: said apart from
            -- the deletion, so it doesn't read as "all of them are deleted"
            -- (Codex review of #576).
            local many = (a.count and a.count > 1) and (" (the soonest of " .. a.count .. " mail)") or ""
            Print(string.format("  %s — |cffff2020deleted in %s|r, items and gold with it%s",
                Who(a), In(a.exp), many))
        end
    end
    if #alerts == 0 and #revisit == 0 then return end
    Print("|cffffcc00Mail expiring soon:|r")
    for _, a in ipairs(alerts) do
        Print(string.format("  %s — %d mail, expires in %s", Who(a), a.count, In(a.exp)))
    end
    for _, a in ipairs(revisit) do
        Print(string.format("  %s — %d mail, the soonest has expired: visit the mailbox again",
            Who(a), a.count))
    end
end
AltStable.CheckMailAlerts = CheckMailAlerts

-- Skills and reputation between full scans (#426), read on the next frame
-- after their event: every event in one frame (a login burst, a header
-- refresh) is one read, and a read that is cheap - one pass over the skill
-- lines, one over the visible factions - runs again for a later change, so
-- the last one is kept. A read still pending at logout runs there, before the
-- stamp: the skills then only move known ranks (UpdateSkillRanks), since a
-- list torn down at logout may be partial. A change touches the record, so
-- the next delta carries it.
local LightReads = { pending = {} }
function LightReads.Run(kind, atLogout)
    local guid = UnitGUID("player")
    local char = guid and AltStableDB and AltStableDB[guid]
    if not char then return end
    local fn
    if kind == "skills" then
        fn = atLogout and AltStable.UpdateSkillRanks or AltStable.ScanSkills
    else
        fn = AltStable.UpdateReputations
    end
    if not fn then return end
    local before = {}
    for k, v in pairs(char) do before[k] = v end
    fn(char)
    local changed = false
    for k, v in pairs(char) do if before[k] ~= v then changed = true; break end end
    if not changed then
        for k in pairs(before) do if char[k] == nil then changed = true; break end end
    end
    if changed then
        AltStable.TouchCharacter(guid)
        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
    end
end
function LightReads.Queue(kind)
    if LightReads.pending[kind] then return end
    LightReads.pending[kind] = true
    C_Timer.After(0, function()
        if not LightReads.pending[kind] then return end   -- the logout ran it
        LightReads.pending[kind] = nil
        LightReads.Run(kind)
    end)
end
function LightReads.Flush()
    for _, kind in ipairs({ "skills", "reps" }) do
        if LightReads.pending[kind] then
            LightReads.pending[kind] = nil
            LightReads.Run(kind, true)
        end
    end
end

local frame = CreateFrame("Frame")

frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
frame:RegisterEvent("UNIT_PET")               -- a pet came out: record it for the Roster scene (#75)
frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
frame:RegisterEvent("PLAYER_MONEY")
frame:RegisterEvent("CURRENCY_DISPLAY_UPDATE")   -- Merchant's Favor (#270)
frame:RegisterEvent("BAG_UPDATE_DELAYED")        -- bag space (#346)
frame:RegisterEvent("HEARTHSTONE_BOUND")         -- the hearthstone was set (#371)
frame:RegisterEvent("TAXIMAP_OPENED")            -- a flight master's map: the flight points known (#601)
frame:RegisterEvent("BANKFRAME_OPENED")
frame:RegisterEvent("BANKFRAME_CLOSED")
frame:RegisterEvent("BANK_TABS_CHANGED")
frame:RegisterEvent("PLAYER_LOGOUT")             -- Last Online is when you left
frame:RegisterEvent("PLAYER_UPDATE_RESTING")
frame:RegisterEvent("PLAYER_XP_UPDATE")
frame:RegisterEvent("UPDATE_INSTANCE_INFO")   -- saved raid lockouts
frame:RegisterEvent("MAIL_INBOX_UPDATE")      -- mail with expiry
frame:RegisterEvent("MAIL_SHOW")
frame:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")   -- a mailbox's close: MAIL_CLOSED never fires on Forever
frame:RegisterEvent("CHAT_MSG_SYSTEM")    -- detect peer "X has come online" notifications
frame:RegisterEvent("PLAYER_LEVEL_UP")        -- level, skills, reputation between scans (#426)
frame:RegisterEvent("SKILL_LINES_CHANGED")
frame:RegisterEvent("UPDATE_FACTION")
-- Battle.net presence changes that may mean our own other account came or
-- went (#58): the library carries the data, these only trigger a rescan.
-- Registered through pcall: an event this client does not know must not stop
-- the addon loading.
-- (Not BN_FRIEND_INFO_CHANGED: every friend's status change fires it, and none
-- of them changes which of OUR accounts are online.)
for _, ev in ipairs({ "BN_CONNECTED", "BN_DISCONNECTED", "BN_INFO_CHANGED" }) do
    pcall(frame.RegisterEvent, frame, ev)
end

C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
------------------------------------------------------------
-- One addon message, from whichever transport carried it (#58). The whisper
-- path calls this from CHAT_MSG_ADDON; a request from our own other account
-- over the library calls it from LibSync.OnMessage, with the sender's
-- character name, so authorization and replies treat both alike.
--   transport  "WHISPER" (a real addon whisper) or "BNET" (the library)
------------------------------------------------------------
local function HandleAddonMessage(prefix, message, channel, sender, transport)
    transport = transport or "WHISPER"

    if prefix ~= PREFIX then
        return
    end

    ----------------------------------------------------
    -- Ignore our own packets
    ----------------------------------------------------

    -- The sender arrives as "First Surname", and cross-realm as
    -- "First Surname-Realm"; strip the realm suffix before comparing.
    -- PLAYER_NAME has to carry the surname for this to match - while it
    -- did not, we accepted and processed our own broadcasts.
    --
    -- Names are unique across the region on Forever, so our name with any
    -- realm suffix is us.
    local senderName = sender and sender:match("^([^%-]+)") or ""
    if senderName == PLAYER_NAME then
        return
    end
    -- The name as it arrived, realm and all. senderName is the realm-less
    -- form the routing and buffer keys have always used; authorization
    -- needs the full identity, because two realms can hold the same name
    -- and only one of them may have been approved (#61).
    local senderFull = sender or senderName

    local cmd, payload = strsplit("|", message, 2)

    -- Versioned request — only reply to clients running the same protocol
    if cmd == MSG_REQUEST_V then
        -- payload is the requester's delta watermark (0 / absent => full DB).
        local sinceTS = tonumber(payload) or 0
        local mode = SyncAuthFor(senderFull)

        if mode == AUTH_NEVER then
            -- Silently. They were told once, when the answer was given.
            return
        end

        -- Approved for good, or named by us in /alts sync moments ago.
        if MayServe(senderFull) then
            ServeSyncRequest(senderFull, sinceTS, transport)
            return
        end

        RememberPendingRequest(senderFull, sinceTS, transport)
        return
    end

    -- A request we cannot serve: any version but ours. Older and newer are
    -- reported differently, because only one of them is the user's to fix
    -- on the other machine.
    local reqVersion = CommandVersion(cmd, MSG_REQUEST)
    if reqVersion then
        if reqVersion < tonumber(PROTOCOL_VERSION) then
            Print("|cffff8800[AltStable]|r Ignoring sync request from "..senderName..
                  " (outdated addon version — update AltStable there).")
        else
            Print("|cffff8800[AltStable]|r Ignoring sync request from "..senderName..
                  " (newer addon version — update AltStable here).")
        end
        return
    end

    if cmd == MSG_CHAR and payload then

        -- MSG_CHAR is now sent as a chunked stream; this path is kept
        -- only for backward compatibility with older addon versions.
        -- The same admission as a stream: approved, or asked by us.
        if not MayAdmit(senderFull) then
            NoteRefusedStream(senderFull)
            return
        end

        local c = DeserializeChar(payload)

        if c then
            local senderShort = sender and sender:match("^([^%-]+)") or sender
            Print(senderShort .. " sent character data for " .. (c.name or "unknown") .. ".")
            ReceiveCharacter(c, senderShort)
        end

        return
    end

    -- Old chunk from a peer running an earlier protocol — discard.
    -- We can't safely reassemble a v3 (no seq) or v4 (raw bytes)
    -- chunk under the v5 codec, so we tell the user to update both
    -- ends and move on.  Logged once per sender per session to
    -- avoid spamming the chat frame on multi-chunk streams.
    local chunkVersion = CommandVersion(cmd, MSG_CHUNK)
    if chunkVersion and cmd ~= MSG_CHUNK_V then
        local key = sender and sender:match("^([^%-]+)") or sender
        outdatedSenders = outdatedSenders or {}
        if not outdatedSenders[key] then
            outdatedSenders[key] = true
            local which = (chunkVersion < tonumber(CHUNK_VERSION))
                and "outdated addon version" or "newer addon version"
            Print("|cffff8800[AltStable]|r Ignoring chunked sync from " .. key ..
                  " (" .. which .. " — please update AltStable on both ends).")
        end
        return
    end

    -- v7 sequenced chunk: "CHUNK5|<sid>|<seq>/<total>|<encoded-bytes>"
    -- The body is opaque compressed + addon-channel-encoded bytes; store it
    -- as-is and concatenate on completion (then checksum + decode +
    -- decompress). Out-of-order and repeated arrivals within a stream are
    -- handled (a repeat overwrites its slot; an out-of-order arrival lands
    -- at its real index); buffers are keyed per (sender, sid) so two
    -- concurrent or retried streams never clobber.
    if cmd == MSG_CHUNK_V then

        local peer = sender or "?"

        if not payload then return end
        local sidStr, seqStr, totalStr, body = payload:match("^(%d+)|(%d+)/(%d+)|(.*)$")
        if not sidStr then
            -- Malformed header — treat as drop, log and discard.
            Print("|cffff8800[AltStable]|r Malformed chunk from "..peer..", discarded.")
            return
        end
        local seq   = tonumber(seqStr)
        local total = tonumber(totalStr)
        if not seq or not total or seq < 1 or seq > total then
            Print("|cffff8800[AltStable]|r Out-of-range chunk seq from "..peer..", discarded.")
            return
        end

        -- Authorization (#61), BEFORE anything is stored or counted as
        -- activity. A peer refused for good loses whatever it had in
        -- flight. A new stream - the first packet seen for this sid, in
        -- whatever order the packets come - starts only if we approved
        -- the peer or asked it ourselves; once admitted, only a NEVER ends
        -- it.
        -- By peer KEY: "Name#3" and "Name-Realm#3" are one stream (#58).
        local bkey = (AuthKey(peer) or peer) .. "#" .. sidStr
        if SyncAuthFor(peer) == AUTH_NEVER then
            DropPeerStreams(peer)
            -- THIS stream too, which may have no buffer for the drop to
            -- mark: refused at its first packet by a never, it must stay
            -- refused if the peer is allowed while it is still arriving
            -- (Codex, review of #136).
            refusedStreams[bkey] = time()
            return
        end
        local buf = incomingBuffers[bkey]
        if not buf and (refusedStreams[bkey] or not MayAdmit(peer)) then
            refusedStreams[bkey] = time()
            NoteRefusedStream(peer)
            return
        end
        if not buf then
            -- total is fixed for the life of a stream (same sid), so it
            -- is only set at creation — never blindly overwritten by a
            -- later/stale packet.
            buf = { chunks = {}, total = total, lastTouched = time(),
                    transport = transport, touches = 0 }
            incomingBuffers[bkey] = buf
        else
            buf.lastTouched = time()
        end
        buf.chunks[seq] = body or ""
        buf.touches = (buf.touches or 0) + 1
        NoteSyncActivity(peer)   -- keep the sync-watch stall timer alive

        -- The DONE already came and this was the last missing piece.
        if StreamReady(buf) then CompleteStream(peer, bkey) end
        return
    end

    -- Versioned DONE — reassemble the buffer in seq order, verify
    -- completeness, then run the checksum.  Missing chunks are
    -- reported by index so the user / sender knows what got dropped.
    if cmd == MSG_DONE_V then

        local peer = sender or "?"
        local sidStr, remoteChecksum = (payload or ""):match("^(%d+)|(.*)$")
        if not sidStr then
            -- Malformed DONE (no stream id) — nothing to complete.
            return
        end
        local bkey = (AuthKey(peer) or peer) .. "#" .. sidStr
        if SyncAuthFor(peer) == AUTH_NEVER then
            DropPeerStreams(peer)
            refusedStreams[bkey] = time()
            return
        end
        local buf = incomingBuffers[bkey]

        -- No buffer: a stream that was refused, or is already over. A whisper
        -- stream is ordered, so its DONE never comes before its first chunk.
        if not buf then return end

        -- Stash the checksum so a deferred completion can still verify it.
        buf.checksum = remoteChecksum
        buf.doneSeen = true
        buf.touches = (buf.touches or 0) + 1

        if StreamReady(buf) then
            CompleteStream(peer, bkey)
        else
            -- A DONE can overtake in-flight chunks: finalize once the
            -- stream has gone quiet, not on a fixed clock.
            ScheduleSettle(peer, bkey, buf)
        end
        return
    end

    -- A DONE from any other version: drop whatever it was assembling and
    -- SAY so. Buffers are keyed "<peer>#<sid>", so the old code's
    -- incomingBuffers[shortName] never matched anything - the buffer was
    -- left to the 120-second sweep and the user got a "stalled" line, or
    -- silence, instead of a reason.
    local doneVersion = CommandVersion(cmd, MSG_DONE)
    if doneVersion then
        -- Buffers are keyed by the FULL sender plus the stream id
        -- ("Name-Realm#sid"); the chat line names the character. The old
        -- code looked up incomingBuffers[shortName], which never matched -
        -- so the data was left to the 120-second sweep in silence.
        local key = sender and sender:match("^([^%-]+)") or sender
        local dropped = false
        local skey = AuthKey(sender)
        for bkey in pairs(incomingBuffers) do
            if skey and bkey:match("^(.*)#%d+$") == skey then
                incomingBuffers[bkey] = nil
                dropped = true
            end
        end

        -- This stream is over, so end the watch on it. Without this the
        -- user got the right reason now and, 45 seconds later, "sync
        -- stalled - try /alts sync <name>" for something that cannot
        -- succeed: the contradictory advice this whole change exists to
        -- remove, one function call away from the fix.
        if sender then
            ClearSyncWatch(sender)
            autoRetryCounts = autoRetryCounts or {}
            autoRetryCounts[AuthKey(sender) or sender] = nil
        end

        local which = (doneVersion < tonumber(PROTOCOL_VERSION))
            and "outdated addon version" or "newer addon version"
        if dropped then
            Print("|cffff8800Warning:|r Discarded data from "..key.." ("..which..
                  " — please update AltStable).")
        else
            -- Nothing buffered: this peer's chunks were refused too, so it
            -- broadcasts one of these per update. Say it once per session,
            -- like the chunk path - the old code was silent here.
            outdatedSenders = outdatedSenders or {}
            if not outdatedSenders[key] then
                outdatedSenders[key] = true
                Print("|cffff8800[AltStable]|r Ignoring sync from "..key.." ("..which..").")
            end
        end
        return
    end

end

------------------------------------------------------------
-- The LibAccountSync instance (#198)
------------------------------------------------------------
-- The store is account-wide (AltStableConfig; Export.lua never touches it) and
-- holds the household key, which the library chooses and fills in. Built empty
-- on first use: the legacy channel's keys it once imported are retired (see
-- EnsureDefaults in Config.lua).
function LibSync.Store()
    if type(AltStableConfig) ~= "table" then return nil end
    -- The library's own switch is store.enabled, read whenever nothing set it
    -- this session - and absent means ON. So it follows Battle.net sync from
    -- the moment the store exists, not from the first rescan after login:
    -- with sync off, the library never says a hello or scans at all.
    local on = AltStableConfig.bnetSync ~= false
    local t = AltStableConfig.accountSync
    if type(t) == "table" then
        if t.enabled ~= on then t.enabled = on end
        return t
    end
    -- Through the config seam; not loaded yet (Config.lua) means not yet.
    if not AltStable.SetConfigValue then return nil end
    t = { trusted = {}, enabled = on }
    AltStable.SetConfigValue("accountSync", t)
    return t
end

-- What came from our own account over the library. The sender is the
-- library's word (Blizzard's sender id, proven ours), never the message's.
-- sid: the library's stream id (LibAccountSync r8 passes it third), the
-- order the live sync goes by (#603).
function LibSync.OnMessage(payload, sender, sid)
    if type(payload) ~= "string" or type(sender) ~= "table" then return end
    local name, guid = sender.name, sender.guid
    local key = AuthKey(name)
    if not key or type(guid) ~= "string" or not BNetEnabled() then return end
    -- A bye says the character it names left (Last Online), and no more: not
    -- a peer to ask for data on its way out.
    local first, rest = payload:match("^([^|]*)|?(.*)$")
    if first == LibSync.MSG_BYE then
        local who = LibSync.NamedGuid(rest)
        if who then LibSync.Heard(who, true) end
        -- The handshake goes too. A /reload's bye arrives (a logout's does not:
        -- measured on 70938), and the client comes back having forgotten us -
        -- while its library may never find this account by itself (one Battle.net
        -- shows blank is learned only when it speaks). Still "known" here, we
        -- would never speak first, and it heard nothing from us until our own
        -- next reload. Forgotten, LibSync.Ping asks it afresh once it is back.
        local was = LibSync.peers[key]
        local removed = was ~= nil and was.guid == guid
        if removed then LibSync.peers[key] = nil end
        LibSync.pinged[guid], LibSync.asked[key] = nil, nil
        -- Its parts end here (#789), both ways. The transfer is kept, over:
        -- one that replaces it still needs its marks.
        LibSync.takesParts[guid], LibSync.out[guid] = nil, nil
        if LibSync.chain[key] then LibSync.chain[key].at = 0 end
        -- Off the own-account list: said, as any departure is (Codex, #338).
        -- LibSync.Peer cannot say it later - the entry is already gone.
        if removed then LibSync.PeersChanged() end
        return
    end
    -- An AltStable message, so they run it: from now on, the library to them.
    -- The realm name, when the library has none, is the database's for a
    -- character synced before.
    local before = LibSync.peers[key]
    -- Another character on that name's binding: a new binding, asked afresh.
    if before and before.guid ~= guid then LibSync.asked[key] = nil end
    local known = (AltStableDB or {})[guid]
    local realm = sender.realm or (type(known) == "table" and known.realm) or nil
    LibSync.peers[key] = { name = name, guid = guid, realm = realm, faction = sender.faction }
    -- Newly on the library: said once. Asked for their data until a request
    -- has gone out (LibSync.Fetch) - only while the library lists them as ours
    -- (a request opens our consent window for the reply). Refused for good:
    -- noticed, but neither announced nor asked.
    if LibSync.Peer(name) then
        if not (before and before.guid == guid) then
            LibSync.seen[key] = true
            LibSync.PeersChanged()
        end
        if SyncAuthFor(name) ~= AUTH_NEVER then
            if not LibSync.announced[key] then
                LibSync.announced[key] = true
                SyncLog("Found your other account: |cff88ff88" .. name .. "|r ("
                    .. tostring(sender.faction or "?") .. ", " .. tostring(realm or "?") .. ") - syncing.")
            end
            LibSync.Fetch(name)
            -- Its own recovery for missed plugin data, after that pull (#449).
            ScheduleRecoveryFor(name)
        end
    end
    local cmd, body = payload:match("^([^|]*)|?(.*)$")
    if cmd == LibSync.MSG_CAP then
        -- A question is answered, every time it comes (they may have reloaded
        -- and forgotten us), but not more than every 5 s; only an answer the
        -- library took counts. An answer (CAP8|1) is not answered.
        local last = LibSync.answered[guid]
        if body == "" and (not last or (time() - last) >= 5)
            and LibSync.SendGuid(guid, LibSync.MSG_CAP .. "|1") then
            LibSync.answered[guid] = time()
        end
    elseif cmd == LibSync.MSG_HERE then
        -- The character it names is in game (Last Online). A question (their
        -- sheet is open) is answered, ours open or not, at most every 5 s; an
        -- answer is not answered.
        local kind, named = body:match("^([?!])|(.*)$")
        local who = LibSync.NamedGuid(named)
        if who then LibSync.Heard(who) end
        local last = answeredHere[guid]
        if who and kind == "?" and (not last or (time() - last) >= 5)
            and LibSync.SendGuid(guid, LibSync.HereMessage("!")) then
            answeredHere[guid] = time()
        end
    elseif cmd == MSG_REQUEST_V then
        -- Every gate of the whisper path (never, consent, a pending request);
        -- the reply goes back as "BNET", which is the library to them now.
        -- "+": it takes parts (#789).
        LibSync.takesParts[guid] = body:sub(1, 1) == "+" or nil
        HandleAddonMessage(PREFIX, payload, "WHISPER", name, "BNET")
    elseif cmd == LibSync.MSG_MORE then
        LibSync.SendMore(name, guid, body)
    elseif cmd == LibSync.MSG_DB then
        LibSync.Receive(name, body, guid, tonumber(sid))
    elseif cmd == LibSync.MSG_CHG then
        -- Something changed on that account (#603): owed a pull, if live sync
        -- is on, and from an account listed as ours now and not refused.
        if LibSync.Peer(name) and SyncAuthFor(name) ~= AUTH_NEVER and LibSync.LiveNoted then
            LibSync.LiveNoted(name, guid, tonumber(sid))
        end
    elseif cmd == LibSync.MSG_EXT then
        -- Another addon's message (#281). The library proved the sender our
        -- own account; it must also be listed as ours NOW, and not refused
        -- for good - both checked here, before any consumer code runs.
        local ns, data = body:match("^([^|]+)|(.*)$")
        if ns and LibSync.Peer(name) and SyncAuthFor(name) ~= AUTH_NEVER
            and AltStable.OwnAccountDeliver then
            AltStable.OwnAccountDeliver(ns, data, { name = name, guid = guid, realm = realm,
                                                    faction = sender.faction })
        end
    end
end

------------------------------------------------------------
-- The own-account channel for other addons (#281, docs/PUBLIC-API.md)
------------------------------------------------------------
-- "EXT1|<namespace>|<payload>" over the library, to our own accounts only.
-- Its own version, not PROTOCOL_VERSION's: a sync-format bump must not cut
-- every consumer off. An AltStable without it drops the command unread
-- (LibSync.OnMessage ignores what it does not know).
LibSync.MSG_EXT = "EXT1"
-- The library's cap on one message, ours included (it hashes the whole of it).
LibSync.MAX_PAYLOAD = 32768

-- Whom it goes to: the own accounts the library lists now and that run
-- AltStable on it (an AltStable message from them this session), less any
-- the player refused for good - the same set GetSyncTargets syncs with.
function LibSync.ExtPeers()
    local out = {}
    for _, p in ipairs(AltStable.OwnBNetPeers()) do
        if SyncAuthFor(p.name) ~= AUTH_NEVER then out[#out + 1] = p end
    end
    return out
end

-- To every one of them, or only `guid` when given (and one of them).
-- Returns how many the library took, and why none did when that is 0.
function LibSync.SendExt(namespace, payload, guid)
    local msg = LibSync.MSG_EXT .. "|" .. namespace .. "|" .. payload
    if #msg > LibSync.MAX_PAYLOAD then return 0, "too-large" end
    if not LibSync.Usable() then return 0, "unavailable" end
    local n, why = 0, nil
    for _, p in ipairs(LibSync.ExtPeers()) do
        if not guid or p.guid == guid then
            local ok, w = LibSync.SendGuid(p.guid, msg)
            if ok then n = n + 1 else why = why or w or "not-ready" end
        end
    end
    if n > 0 then return n end
    return 0, why or "no-peers"
end
AltStable.OwnAccountSend = LibSync.SendExt

------------------------------------------------------------
-- Live sync (#603)
------------------------------------------------------------
-- Two of the player's own accounts online at once: a change on one reaches the
-- other within a minute or two, not at its next login. Over the library only
-- (LibSync.ExtPeers: the accounts it lists as ours now, running AltStable, not
-- refused), and only with Options' "Keep your online accounts in step" on.
--
-- The sender announces, the receiver pulls - the pull-only model kept: a CHG8
-- carries no data, only "ask me", and the answer is the delta request we
-- already make. An older AltStable drops a CHG8 unread.
--
-- Order is the library's stream id (sid), never a clock: each message it
-- sends gets one, from the Battle.net server time and never going back (kept
-- in its store across /reload). A database is built and handed to the library
-- in one call, so a database with a greater sid than a CHG was built after
-- the CHG was queued, and carries the change it announced. Six rounds of
-- review on clock stamps (same second, a clock set back, a delayed reply)
-- ended there. The plan, agreed with Codex: #603.
LibSync.LIVE_QUIET     = 30    -- a notice once the local writes are this quiet...
LibSync.LIVE_CAP       = 120   -- ...or once the first unannounced one is this old
LibSync.LIVE_GAP       = 30    -- at most one notice per account per this long
LibSync.LIVE_SEND_HOLD = 60    -- a notice whose send never reported is dropped after
LibSync.LIVE_REPLY     = 90    -- a pull with no covering database by then failed
LibSync.LIVE_TRIES     = 5     -- failed pulls, then wait for the next notice
LibSync.LIVE_STALE     = 300   -- the safety net asks an account this long unheard

local function InCombat()
    return InCombatLockdown and InCombatLockdown() and true or false
end

-- An account's receive state, for the binding it has now: another GUID behind
-- the name (another character, a rebind) starts it afresh.
local function LiveRecv(name, guid)
    local key = AuthKey(name)
    if not key then return nil end
    local r = Live.recv[key]
    if not r or r.guid ~= guid then
        r = { guid = guid, name = name, tries = 0 }
        Live.recv[key] = r
    end
    r.name = name
    return r
end

local function LiveFailed(r)
    r.req = nil
    r.tries = (r.tries or 0) + 1
    r.nextAt = time() + LibSync.LIVE_GAP * 2 ^ (r.tries - 1)
    if r.tries >= LibSync.LIVE_TRIES then
        SyncLog("Live sync: no answer from " .. tostring(r.name) .. " after " .. r.tries
            .. " tries - waiting for its next change.")
    end
end

-- A CHG8 from `name` (OnMessage checked it is ours and allowed). Owed a pull
-- until a database with a greater sid is applied - unless one already was:
-- then the notice was overtaken by its own answer.
function LibSync.LiveNoted(name, guid, sid)
    if not sid or not AltStable.LiveSyncOn() then return end
    local r = LiveRecv(name, guid)
    if not r then return end
    if r.served and r.served > sid then return end
    if not r.owed or sid > r.owed then
        r.owed = sid
        r.tries, r.nextAt = 0, nil   -- a new change: retries start again
    end
    SyncLog("Live sync: " .. tostring(name) .. " changed - asking for it.")
end

-- A database from `peer` was applied, by the library, with this sid. A newer
-- one clears what is owed; an older one landing after a newer one may have
-- put an older record back (the merge takes an equal stamp), so it is owed
-- once more, until a database newer than every one seen.
-- partial (#789): a part that isn't the last brings only some of the records,
-- so it credits nothing. inChain: of the transfer coming in now, whose sid is
-- its first part's; anything else is also older than that transfer's parts.
function LibSync.LiveApplied(peer, guid, sid, partial, inChain)
    local r = LiveRecv(peer, guid)
    if not r then return end
    r.freshAt = time()
    local newest = r.served or 0
    local c = not inChain and LibSync.chain[AuthKey(peer)]
    if c and c.guid == guid then newest = math.max(newest, c.firstSid) end
    if sid < newest then
        r.owed = math.max(r.owed or 0, newest)
        r.tries, r.nextAt = 0, nil
        return
    end
    if partial then
        -- The pull is being answered: its time runs from this part, so one that
        -- stops halfway is a failed try (Codex, #791).
        if inChain and r.req then r.req.at = time() end
        return
    end
    r.served = math.max(r.served or 0, sid)
    if r.owed and sid > r.owed then
        r.owed, r.req, r.tries, r.nextAt = nil, nil, 0, nil
    elseif inChain then
        r.req = nil   -- answered, by a list older than the change: ask again
    end
end

-- The sender's half: a CHG8 to each own account that hasn't heard of our
-- latest local writes, once they have been quiet for LIVE_QUIET (or the first
-- unannounced one is LIVE_CAP old), at most one per LIVE_GAP. Credited only
-- when the library reports it on the wire; a callback from an attempt that
-- was dropped does nothing.
local function LiveSend(now)
    local me = UnitGUID and UnitGUID("player")
    if not me then return end
    for _, p in ipairs(LibSync.ExtPeers()) do
        local key = AuthKey(p.name)
        local s = key and Live.send[key]
        if key and (not s or s.guid ~= p.guid) then
            s = { guid = p.guid }
            Live.send[key] = s
        end
        if s and s.sentSeq ~= Live.seq then
            s.pendingSince = s.pendingSince or now
            if s.sending and now - s.sending.at > LibSync.LIVE_SEND_HOLD then s.sending = nil end
            local settled = (now - Live.movedAt) >= LibSync.LIVE_QUIET
                or (now - s.pendingSince) >= LibSync.LIVE_CAP
            if not s.sending and settled and (now - (s.triedAt or 0)) >= LibSync.LIVE_GAP then
                local snap, res = Live.seq, { at = now }
                s.sending, s.triedAt = res, now
                local took = LibSync.SendGuid(p.guid, LibSync.MSG_CHG .. "|" .. me, function(ok)
                    if s.sending ~= res then return end
                    s.sending = nil
                    if ok then
                        s.sentSeq = snap
                        s.pendingSince = (snap ~= Live.seq) and time() or nil
                        SyncLog("Live sync: told " .. tostring(p.name) .. " something changed.")
                    end
                end)
                if not took and s.sending == res then s.sending = nil end
            end
        end
    end
end

-- The receiver's half: a pull for each account owed one, while it is still
-- listed on the same character and allowed. Reserved before the request goes
-- (its report can come before RequestCharacters returns); a report for a
-- reservation since dropped does nothing.
local function LivePull(now)
    for key, r in pairs(Live.recv) do
        if r.owed then
            local p = LibSync.Peer(r.name)
            if not p or p.guid ~= r.guid or SyncAuthFor(r.name) == AUTH_NEVER then
                Live.recv[key] = nil
            elseif not LibSync.Receiving(r.name) then
                -- (Not while its parts are coming, #789: asking would start them
                -- over. Still owed when the last one is in and doesn't cover it.)
                if r.req and now - r.req.at > LibSync.LIVE_REPLY then LiveFailed(r) end
                if not r.req and (r.tries or 0) < LibSync.LIVE_TRIES and now >= (r.nextAt or 0) then
                    local res = { at = now }
                    r.req = res
                    local function onSent(ok)
                        if r.req == res and not ok then LiveFailed(r) end
                    end
                    local went = RequestCharacters("BNET", r.name, true, onSent, nil, false, true)
                    if not went and r.req == res then LiveFailed(r) end
                end
            end
        end
    end
end

-- Every 10 s, the sheet shown or not. Nothing new goes in combat: a notice or
-- a pull waits for it to end.
function LibSync.LiveTick()
    if not AltStable.LiveSyncOn() or InCombat() then return end
    local now = time()
    LiveSend(now)
    LivePull(now)
end

-- The safety net: a notice can be lost. Opening the sheet or a gold tooltip
-- asks each own account not heard from for LIVE_STALE, through the usual
-- 5-minute throttle - which also keeps it from doubling a request just made.
function AltStable.LivePullIfStale()
    if not AltStable.LiveSyncOn() or InCombat() then return 0 end
    local now, n = time(), 0
    for _, p in ipairs(LibSync.ExtPeers()) do
        local key = AuthKey(p.name)
        local r = key and Live.recv[key]
        local fresh = r and r.guid == p.guid and r.freshAt
        if not fresh or now - fresh > LibSync.LIVE_STALE then
            if RequestCharacters("BNET", p.name, false, nil, nil, false, true) then n = n + 1 end
        end
    end
    return n
end

function AltStable.OwnAccountPeerList()
    local out = {}
    for _, p in ipairs(LibSync.ExtPeers()) do
        out[#out + 1] = { name = p.name, guid = p.guid, realm = p.realm, faction = p.faction }
    end
    return out
end

do
    local lib, minor
    if LibStub then lib, minor = LibStub:GetLibrary("LibAccountSync-1.0", true) end
    if lib and type(lib.New) == "function" then
        local ok, inst = pcall(lib.New, lib, {
            addon = "AltStable",
            store = LibSync.Store,
            -- Independent messages, not snapshots (LibAccountSync#18).
            messages = true,
            -- A whole database, deflated, is about 9 KB for 28 characters
            -- (measured, #198); the cap leaves room to grow.
            maxPayload = LibSync.MAX_PAYLOAD,
            report = function(text, kind)
                if kind == "error" or kind == "warning" then Print(tostring(text)) end
            end,
        })
        if ok and type(inst) == "table" then
            LibSync.inst = inst
            -- Right after New: a message that completes with no handler is
            -- used up.
            if type(inst.OnMessage) == "function" then inst.OnMessage(LibSync.OnMessage) end
        end
    end
    LibSync.minor = minor
    -- The handshake again while someone is still unanswered: the library can
    -- prove an account at any moment, with no event of ours to notice it.
    -- Every 10 s, so a question it refused (no nonce yet) is asked again soon;
    -- one it took waits PING_EVERY.
    -- The same tick asks who is online, while the sheet is shown.
    if C_Timer and C_Timer.NewTicker then
        C_Timer.NewTicker(10, function()
            LibSync.Ping()
            LibSync.OnlineTick()
            LibSync.LiveTick()   -- #603
        end)
    end
end

------------------------------------------------------------
-- Event handler
------------------------------------------------------------

frame:SetScript("OnEvent", function(self, event, ...)

    -- Last Online: the moment the character was left, written with the
    -- SavedVariables and carried by the next sync. Only the stamp - the
    -- rested-XP note below says why nothing is READ here.
    if event == "PLAYER_LOGOUT" then
        LightReads.Flush()   -- before the stamp: a skill-up or a gain still pending (#426)
        AltStable.TouchCharacter(UnitGUID("player"))
        -- May not leave in time; the silence will do.
        LibSync.SendToPeers(LibSync.MSG_BYE .. "|" .. tostring(UnitGUID("player")))
        return
    end

    if event == "UPDATE_INSTANCE_INFO" then
        ScanSavedInstances()
        return
    end

    if event == "MAIL_INBOX_UPDATE" then
        if frame._mailOpen then ScanMail() end
        return
    end
    if event == "MAIL_SHOW" then
        frame._mailOpen = true
        return
    end
    if event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        local kind = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.MailInfo or 17
        if ... == kind then frame._mailOpen = nil end
        return
    end

    if event == "CHAT_MSG_ADDON" then
        -- Not (...): the event's 5th argument is the recipient's name, which
        -- would land in `transport` (review of #142).
        local prefix, message, channel, sender = ...
        HandleAddonMessage(prefix, message, channel, sender, "WHISPER")
        return
    end

    if event == "BN_DISCONNECTED" then
        LibSync.Forget()
        return
    end
    if event == "BN_CONNECTED" or event == "BN_INFO_CHANGED" then
        RequestBNetScan()
        return
    end

    --------------------------------------------------------
    -- Login sync
    --------------------------------------------------------

    if event == "PLAYER_LOGIN" then

        -- Report any adapter contract this client does not satisfy. Compat.lua
        -- collects them instead of throwing, so without this call a missing
        -- API surfaces as "attempt to call a nil value" from inside the scan -
        -- after the character is half-written, with nothing naming the
        -- contract that went missing. Nobody was calling it but the tests.
        if AltStable.API and AltStable.API.AssertCapabilities then
            AltStable.API.AssertCapabilities()
        end

        PurgeRetiredFields()
        -- The helm/cloak flags written before #485 (always "hidden"): dropped
        -- once, on every record without the drawn reading's stamp.
        if AltStable.DropUndrawnFlags then
            for _, c in pairs(AltStableDB or {}) do AltStable.DropUndrawnFlags(c) end
        end

        -- Re-register the prefix on login.  Calling it at file load
        -- time isn't always sufficient — same-machine dual-boxing has
        -- racy behaviour where the prefix isn't actually registered
        -- with the server until the client is in-world, so until we
        -- get this call to succeed at login time some early CHAT_MSG_ADDON
        -- traffic was being silently dropped on the receiver side.
        C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)

        -- Refresh our own name now that we're in-world; UnitName("player") can
        -- return nil at file-load, and a nil PLAYER_NAME would silently defeat
        -- the self-echo suppression check for the whole session.
        PLAYER_NAME = AltStable.API.PlayerFullName() or PLAYER_NAME

        -- Stored sync answers keyed with our realm fold into the bare key, now
        -- that the realm is known (#61; never wins a clash).
        MigrateSyncAuthKeys()

        -- Look for our other accounts on Battle.net once the client has
        -- settled, then every minute (#58).
        C_Timer.After(5, ScanOwnAccounts)
        if not AltStable._bnetTicker and C_Timer.NewTicker then
            AltStable._bnetTicker = C_Timer.NewTicker(60, ScanOwnAccounts)
        end

        -- Load the on-demand plugins the user has enabled. Done early (not
        -- inside the 2s sync timer) so the Recipes/Roster tabs appear as
        -- soon as the sheet is built. Each plugin's BootstrapPlugin sees
        -- IsLoggedIn()==true and registers itself immediately.
        if AltStable.LoadEnabledPlugins then
            AltStable.LoadEnabledPlugins()
        end

        C_Timer.After(2, function()

            if AltStable.ScanCharacter then
                AltStable.ScanCharacter()
            end

            -- Populate weekly raid lockouts (reply fires UPDATE_INSTANCE_INFO).
            if RequestRaidInfo then RequestRaidInfo() end

            local targets = GetSyncTargets()
            if #targets > 0 then
                -- Pull-only model: ASK peers for their data rather than
                -- blindly pushing.  Pushing on login created a same-machine
                -- race where two clients started transmitting before
                -- either receiver was primed; the requester-initiated
                -- model guarantees the requester is listening when the
                -- response arrives.
                --
                -- Caveat: this only works when the peer is online at the
                -- moment we request.  If they aren't, our REQ goes
                -- nowhere — that's why CHAT_MSG_SYSTEM also fires a
                -- re-request when a peer comes online later.
                local pinged = BroadcastRequest()
                if #pinged > 0 then
                    SyncLog("Requesting data from: " .. table.concat(pinged, ", "))
                    SyncLog("|cff888888Data may lag while other addons finish loading — you'll get a line per peer as each completes.|r")
                end
            end

        end)

        -- Mail-expiry warnings, a beat after the sync banner so they land
        -- below the login noise. Reads persisted/synced data — no mailbox needed.
        C_Timer.After(4, function()
            if AltStable.CheckMailAlerts then AltStable.CheckMailAlerts() end
        end)

    end

    --------------------------------------------------------
    -- Peer-online re-request
    --
    -- Fixes the worst failure mode of pull-only login sync:
    -- if Merrowind logs in before Draveko, Merrowind's REQ at
    -- PLAYER_LOGIN goes nowhere (Draveko isn't listening yet),
    -- and Merrowind would never re-attempt — leaving Merrowind
    -- with stale data forever.
    --
    -- When the server tells us a friend/guildie has come online,
    -- we check if they're in our whitelist and, if so, fire a
    -- fresh REQ at them.  The throttle in RequestCharacters
    -- prevents this from double-firing if PLAYER_LOGIN's REQ
    -- happens to also be in flight.
    --
    -- Player-name extraction works off the |Hplayer:NAME|h
    -- hyperlink embedded in the system message, which is
    -- locale-independent.  We don't try to match the English
    -- "has come online" text — that breaks on non-English
    -- clients.
    --------------------------------------------------------

    if event == "CHAT_MSG_SYSTEM" then
        local text = ...
        if not text or type(text) ~= "string" then return end
        -- A secret string reports type "string" and throws on every match
        -- below (see NotFoundName). Unreadable, so nothing to act on.
        if AltStable.API.IsSecretValue(text) then return end

        -- "No player named X" answering our own whisper: remember it, and say
        -- so once if the player asked for this sync by hand. The chat filter
        -- has hidden the server's own copies.
        local lostName, lostKey = OurEcho(text)
        if lostName then
            NoteUnreachable(lostName, lostKey)
            return
        end

        -- "X has come online" notifications carry a player link.
        -- "X has gone offline" also carries one — guard against the
        -- gone-offline case so we don't fire a REQ at someone who
        -- just left.  Both messages are sourced from
        -- ERR_FRIEND_ONLINE_SS / ERR_FRIEND_OFFLINE_S in the WoW
        -- globals; the offline string contains "offline" in every
        -- locale (Blizzard reuses the English root in localized
        -- forms in most locales — but as a safety net we also check
        -- ERR_FRIEND_OFFLINE_S literal substring presence).
        local offlineFmt = ERR_FRIEND_OFFLINE_S or ""
        local offlineMarker = offlineFmt:gsub("%%s", ""):gsub("[%[%]%(%)%.%%%+%-%*%?%^%$]", ""):match("(%S[%S%s]*%S)") or "offline"
        if offlineMarker ~= "" and text:find(offlineMarker, 1, true) then
            return
        end

        local peerName = text:match("|Hplayer:([^:|]+)")
        if not peerName then return end

        AltStableConfig = AltStableConfig or {}
        local whitelist = AltStableConfig.whitelist or {}
        -- The system message only carries the realm-less name, but whitelist
        -- entries may be "Name-Realm". Match on the realm-less part, and
        -- whisper the FULL whitelist entry so cross-realm routing works.
        local matched = nil
        for _, w in ipairs(whitelist) do
            local wShort = w:match("^([^%-]+)") or w
            if w == peerName or wShort == peerName then matched = w; break end
        end
        if not matched then return end

        -- Slight delay so the peer's CHAT_MSG_ADDON handler is fully
        -- primed before we fire — same reasoning as the 2s delay at
        -- PLAYER_LOGIN.
        C_Timer.After(3, function()
            local sent = RequestCharacters("WHISPER", matched)
            if sent then
                SyncLog(matched .. " came online — requesting data.")
            end
        end)
        -- Its own recovery for missed plugin data, after that pull (#449).
        ScheduleRecoveryFor(matched)
        return
    end
    -- (e.g. looting, selling, buying, mailing).  A full ScanCharacter
    -- is not needed — just overwrite the money field directly.
    --------------------------------------------------------

    -- The hearthstone was set at an inn (#371). Stamped like Favor, so a
    -- delta reply carries it.
    if event == "HEARTHSTONE_BOUND" then
        local guid = UnitGUID("player")
        local char = guid and AltStableDB[guid]
        local bind = char and AltStable.API.BindLocation()
        if bind and bind ~= char.bind then
            char.bind = bind
            if AltStable.TouchCharacter then AltStable.TouchCharacter(guid) end
            if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        end
        return
    end

    -- A flight master's map (#601): the flight points this character knows.
    if event == "TAXIMAP_OPENED" then
        local guid = UnitGUID("player")
        local char = guid and AltStableDB[guid]
        if char and AltStable.ReadTaxiMap(char, AltStable.API.TaxiMapNodes(), AltStable.TaxiNodes()) then
            if AltStable.TouchCharacter then AltStable.TouchCharacter(guid) end
            if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        end
        return
    end

    -- Level, skills and reputation between full scans (#426).
    if event == "PLAYER_LEVEL_UP" then
        local guid = UnitGUID("player")
        local char = guid and AltStableDB[guid]
        local level = AltStable.API.PlainNumber((...))
        if char and level and level > 0 and char.level ~= level then
            char.level = level
            AltStable.TouchCharacter(guid)
            if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        end
        return
    end
    if event == "SKILL_LINES_CHANGED" then LightReads.Queue("skills"); return end
    if event == "UPDATE_FACTION" then LightReads.Queue("reps"); return end

    -- Merchant's Favor changed (or any currency: the event's first argument is
    -- the currency, but nil on a full refresh). Read it like money, in place.
    if event == "CURRENCY_DISPLAY_UPDATE" then
        local id = ...
        local guid = UnitGUID("player")
        if (id == nil or id == AltStable.FAVOR_CURRENCY) and guid and AltStableDB[guid] then
            local favor = AltStable.API.CurrencyQuantity(AltStable.FAVOR_CURRENCY)
            if favor ~= nil and favor ~= AltStableDB[guid].favor then
                AltStableDB[guid].favor = favor
                -- Stamped, as money is since #603: a delta reply selects
                -- characters by lastUpdate, so a peer whose watermark is
                -- already past this character's last scan would keep the old
                -- balance (Codex review of #335).
                if AltStable.TouchCharacter then AltStable.TouchCharacter(guid) end
                if AltStable.RefreshSheet then AltStable.RefreshSheet() end
            end
        end
        return
    end

    -- Bag space (#346): the bags after each batch of bag updates, and the bank
    -- while it is open - on opening, again a second later (its tabs' slots may
    -- not have arrived yet), and after every change made in it.
    if event == "BAG_UPDATE_DELAYED" or event == "BANKFRAME_OPENED"
    or event == "BANKFRAME_CLOSED" or event == "BANK_TABS_CHANGED" then
        if event == "BANKFRAME_CLOSED" then frame._bankOpen = false; return end
        if event == "BANK_TABS_CHANGED" then
            local bankType = ...
            if Enum and Enum.BankType and bankType ~= nil and bankType ~= Enum.BankType.Character then return end
        end
        local function update()
            local guid = UnitGUID("player")
            local char = guid and AltStableDB[guid]
            if not char or not AltStable.ScanBagSpace then return end
            local changed = AltStable.ScanBagSpace(char)
            if frame._bankOpen and AltStable.ScanBankSpace(char) then changed = true end
            if changed then
                if AltStable.TouchCharacter then AltStable.TouchCharacter(guid) end
                if AltStable.RefreshSheet then AltStable.RefreshSheet() end
            end
        end
        if event == "BANKFRAME_OPENED" then
            frame._bankOpen = true
            C_Timer.After(1, function() if frame._bankOpen then update() end end)
        end
        update()
        return
    end

    if event == "PLAYER_MONEY" then
        local guid = UnitGUID("player")
        if guid and AltStableDB[guid] then
            -- Through the adapter: GetMoney is one of the APIs measured
            -- returning a secret value, and the refresh below adds money up
            -- across characters - arithmetic that would throw and take the
            -- whole sheet build with it (see "Secret values" in Compat.lua).
            local money = AltStable.API.PlainNumber(GetMoney())
            if money ~= nil then
                -- Read before it is replaced: a change stamps the record (#603).
                local changed = money ~= AltStable.API.PlainNumber(AltStableDB[guid].money)
                -- moneyAt: when it changed, synced, so the other account's
                -- gold history dates it right (#507, Codex review of #588).
                if AltStable.GoldHistory then AltStable.GoldHistory.StampMoney(guid, AltStableDB[guid], money, time()) end
                AltStableDB[guid].money = money
                -- Stamped, as Favor and bag space are (#603). A delta picks a
                -- character by lastUpdate, so gold that moved after the last
                -- scan never reached a peer whose watermark had passed it. The
                -- old "money never stops" was about traffic, and a stamp sends
                -- nothing: the live sync batches what it announces.
                if changed then AltStable.TouchCharacter(guid) end
                if AltStable.GoldHistory then AltStable.GoldHistory.Note(guid, time()) end   -- #507
                if AltStable.RefreshSheet then AltStable.RefreshSheet() end
            end
        end
        return
    end

    --------------------------------------------------------
    -- Rested-XP snapshot refresh
    --
    -- We re-snapshot whenever the player enters or leaves a rested
    -- (inn/city) area, and whenever XP changes (which catches rested
    -- being consumed during play).  We deliberately DO NOT refresh on
    -- PLAYER_LOGOUT — by the time it fires the player frame is being
    -- torn down and GetXPExhaustion() / IsResting() frequently return
    -- bogus zero values, which was previously overwriting good data
    -- with garbage just before SavedVariables were written.
    --
    -- Guarded reads: if GetXPExhaustion returns 0 while the player is
    -- below cap AND the stored snapshot was non-zero AND very recent
    -- (<5s ago), we treat the 0 as transient (likely fired during a
    -- loading transition) and skip the write.
    --------------------------------------------------------

    if event == "PLAYER_UPDATE_RESTING" or event == "PLAYER_XP_UPDATE" then
        local guid = UnitGUID("player")
        local char = guid and AltStableDB[guid]
        if char then
            -- Same adapter as the scan: these fire on every XP tick, so a
            -- secret here would error constantly rather than once.
            -- The client's plain nil is "not rested" (0, notRested), a secret
            -- is unknown (nil): API.RestedXP (#425).
            local liveRest, notRested = AltStable.API.RestedXP()
            local liveMax  = AltStable.API.PlainNumber(UnitXPMax("player")) or 0
            local lvl      = AltStable.API.PlainNumber(UnitLevel("player")) or 0
            local liveXP   = AltStable.API.PlainNumber(UnitXP("player"))
            -- What a peer and the sheet read: a change touches the record, so
            -- the next delta carries it, and redraws the sheet (Codex review of
            -- #456). restTimestamp alone is not a change: it moves every event.
            local before = { char.xpMax, char.xpPercent, char.restXP, char.restPercent, char.restedArea }
            local function settle()
                local after = { char.xpMax, char.xpPercent, char.restXP, char.restPercent, char.restedArea }
                for i = 1, 5 do
                    if before[i] ~= after[i] then
                        AltStable.TouchCharacter(guid)
                        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
                        return
                    end
                end
            end
            -- The XP %, whatever the rested read: this handler never wrote it,
            -- so it went stale between scans (#425).
            if liveMax > 0 and liveXP then
                char.xpMax     = liveMax
                char.xpPercent = math.floor((liveXP / liveMax) * 100)
            end
            if liveRest == nil then settle(); return end   -- a secret: keep the rested snapshot
            local atCap    = lvl >= AltStable.API.LevelCap()

            -- Suspicious-zero guard.  Only accept a zero read if we have
            -- a prior non-zero snapshot that is very recent; a fresh zero
            -- between resting-state flips is legit, but a zero right on
            -- PLAYER_XP_UPDATE when rested was previously e.g. 40% is
            -- almost certainly a transient loading-screen read. A literal 0
            -- only: the plain nil is the client saying "not rested", and is
            -- written at once (#425) - a logout right after must not keep
            -- the old bonus.
            local prevPct  = char.restPercent or 0
            local prevTime = char.restTimestamp or 0
            local elapsed  = time() - prevTime
            local suspicious = (liveRest == 0) and not notRested and (prevPct > 5) and (elapsed < 5) and not atCap

            -- A zero maximum (0 is truthy, so `or 1` never caught it): at the cap
            -- there is no next level and the snapshot is zero; below it the read
            -- is bad and the last good snapshot stands. Same rule as the scan.
            if liveMax <= 0 then
                if atCap then
                    char.restXP, char.xpMax, char.restPercent = 0, 0, 0
                    char.restedArea    = IsResting and IsResting() or false
                    char.restTimestamp = time()
                end
            elseif not suspicious then
                char.restXP        = liveRest
                char.xpMax         = liveMax
                char.restPercent   = math.floor((liveRest / liveMax) * 100)
                char.restedArea    = IsResting and IsResting() or false
                char.restTimestamp = time()
            end
            settle()
        end
        return
    end

    --------------------------------------------------------
    -- Rescan + resend when gear changes in-session
    --------------------------------------------------------

    -- UNIT_PET fires for every pet owner nearby; only our own matters.
    if event == "UNIT_PET" and (...) ~= "player" then return end

    -- A summoned pet (#75) rides the same debounced rescan as gear: the scan
    -- records it and stamps lastUpdate, so the next sync carries it. Dismissal
    -- fires this too and simply changes nothing - the last pet seen stays.
    if event == "PLAYER_EQUIPMENT_CHANGED" or event == "UNIT_PET" then
        -- Debounce: PLAYER_EQUIPMENT_CHANGED fires once per slot changed.
        -- Swapping weapons can fire it multiple times in quick succession.
        -- Cancel any pending scan/broadcast and restart the timer.
        if frame._equipTimer then
            frame._equipTimer:Cancel()
        end
        frame._equipTimer = C_Timer.NewTimer(3, function()
            frame._equipTimer = nil
            if AltStable.ScanCharacter then
                AltStable.ScanCharacter()
            end
            -- Refresh sheet locally but don't broadcast — gear data will
            -- sync on the next natural login or /alts command.
            if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        end)
    end

    --------------------------------------------------------
    -- Retry pending gear slots when item cache is populated
    --------------------------------------------------------

    if event == "GET_ITEM_INFO_RECEIVED" then
        local itemID, success = ...
        if not success then return end

        -- Item lookups the Roster audit could not resolve - an id the client has
        -- never seen, which is what a peer syncs from a character whose gear we
        -- have never met. Checked BEFORE the gear-slot queue below, which is
        -- local-equipment-only and is nil entirely when nothing local is pending
        -- -- the early return on it used to drop these events on the floor, so a
        -- slot the audit could not read stayed unread until something else
        -- repainted the tab.
        -- RefreshSheet is enough: the Roster plugin hooks it and already
        -- coalesces bursts into one deferred repaint.
        local pendingAudit = AltStable.PendingAuditItems
        if pendingAudit and itemID and pendingAudit[itemID] then
            pendingAudit[itemID] = nil
            if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        end

        if not AltStable.PendingGearSlots then return end

        local anyResolved = false
        for slotKey, info in pairs(AltStable.PendingGearSlots) do
            local itemName, _, quality, ilvl, _, _, itemSubType = GetItemInfo(info.link)
            if ilvl then
                local char = AltStableDB[info.guid]
                -- The slot may have changed since the retry was queued; only write
                -- if it still holds the item we were waiting on.
                if char and char["gearlink_"..slotKey] == info.link then
                    char["gear_"..slotKey]  = ilvl
                    char["gearq_"..slotKey] = quality or 0
                    if itemName and itemName ~= "" then char["gearname_"..slotKey] = itemName end
                    char["gearsubtype_"..slotKey] = itemSubType or ""
                    -- Re-pack now that the item is cached: this is what turns an
                    -- unresolved "?" socket count into a real one.
                    if AltStable.RepackGearMod then
                        char["gearmod_"..slotKey] =
                            AltStable.RepackGearMod(info.link, char["gearid_"..slotKey])
                    end
                    -- And the enchant's words (#94): the tooltip can come back
                    -- without its lines while the item is uncached. nil is
                    -- "none, or still cannot say" - either way, nothing to add.
                    -- Read off the logged-in character, so only for that one.
                    if AltStable.RereadEnchantText and info.guid == UnitGUID("player") then
                        local words = AltStable.RereadEnchantText(slotKey)
                        if words then char["gearench_"..slotKey] = words end
                    end
                    anyResolved = true
                end
                AltStable.PendingGearSlots[slotKey] = nil
            end
        end

        -- Stamp lastUpdate once all pending slots resolve, but don't broadcast.
        -- The updated gear will go out on the next login sync.
        if anyResolved and not next(AltStable.PendingGearSlots) then
            local guid = UnitGUID("player")
            local char = guid and AltStableDB[guid]
            if char then AltStable.TouchCharacter(guid) end
            if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        end
    end

end)

------------------------------------------------------------
-- Slash commands
------------------------------------------------------------

------------------------------------------------------------
-- Plugin registration API
-- Other addons can register themselves as AltStable plugins.
-- Each plugin is a table with the following fields:
--   id         (string)   unique identifier, used as the sidebar button key
--   label      (string)   sidebar button label
--   icon       (string)   path to a texture shown on the sidebar button
--   OnActivate (function) called when the user clicks this plugin's sidebar button;
--                         receives the AltStable main frame as the first argument
--   OnDeactivate (function, optional) called when another section/plugin is selected
------------------------------------------------------------

AltStable.plugins = AltStable.plugins or {}

------------------------------------------------------------
-- On-demand plugin loading
--
-- Recipes and Roster ship as LoadOnDemand addons (they don't auto-load
-- at startup). AltStable loads the ones the user enabled, and the
-- Options panel toggles them. Enabling loads immediately; disabling
-- only persists (WoW can't unload an addon until the next /reload).
------------------------------------------------------------

-- Each ported plugin adds its entry. Listing an addon that does not exist
-- means a failed LoadAddOn at every login, which would bury the real errors
-- this build exists to surface.
AltStable.LOD_PLUGINS = {
    { key = "warband", addon = "AltStableWarband", label = "Warband Bank" },
    { key = "instances", addon = "AltStableInstances", label = "Instances" },
    { key = "roster", addon = "AltStableRoster", label = "Armory" },
    { key = "professions", addon = "AltStableProfessions", label = "Recipe Book" },
    { key = "legacy", addon = "AltStableLegacy", label = "Legacy Challenges" },
    { key = "loremaster", addon = "AltStableLoremaster", label = "Loremaster" },
}

-- Client-compat wrappers: the classic globals exist in 2.5.5, but fall
-- back to the C_AddOns namespace if a future client drops them.
local function IsPluginLoaded(addon)
    if C_AddOns and C_AddOns.IsAddOnLoaded then return C_AddOns.IsAddOnLoaded(addon) end
    return IsAddOnLoaded and IsAddOnLoaded(addon)
end

local function LoadPluginAddon(addon)
    local loader = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
    if not loader then return false, "no loader" end
    -- Skip an addon the client has never heard of, and pcall the rest. This
    -- runs from the PLAYER_LOGIN handler, and on Retail LoadAddOn can raise
    -- rather than return nil for an unknown name - which would abort login
    -- before the scan and sync are ever scheduled.
    if C_AddOns and C_AddOns.GetAddOnInfo and not C_AddOns.GetAddOnInfo(addon) then
        return false, "not installed"
    end
    local ok, a, b = pcall(loader, addon)
    if not ok then return false, tostring(a) end
    return a, b
end

function AltStable.IsPluginEnabled(key)
    return not (AltStableConfig and AltStableConfig.plugins
                and AltStableConfig.plugins[key] == false)
end

-- Whether a plugin's addon is loaded this session, by its key: Options says
-- which tabs are on now and which change only after a /reload.
function AltStable.IsPluginLoaded(key)
    for _, p in ipairs(AltStable.LOD_PLUGINS) do
        if p.key == key then return IsPluginLoaded(p.addon) and true or false end
    end
    return false
end

-- Load every enabled plugin that isn't already loaded. Called at login.
function AltStable.LoadEnabledPlugins()
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.plugins = AltStableConfig.plugins or {}
    for _, p in ipairs(AltStable.LOD_PLUGINS) do
        if AltStable.IsPluginEnabled(p.key) and not IsPluginLoaded(p.addon) then
            local ok, err = LoadPluginAddon(p.addon)
            if not ok then
                DEFAULT_CHAT_FRAME:AddMessage(
                    "|cff00ccff[AltStable]|r could not load "..p.label.." ("..p.addon.."): "..tostring(err))
            end
        end
    end
end

-- Load one enabled plugin's addon now (OpenSheetOn, #440). True when it is
-- loaded; a failure is said in chat, as at login.
function AltStable.LoadPlugin(key)
    for _, p in ipairs(AltStable.LOD_PLUGINS) do
        if p.key == key then
            if IsPluginLoaded(p.addon) then return true end
            local ok, err = LoadPluginAddon(p.addon)
            if not ok then
                DEFAULT_CHAT_FRAME:AddMessage(
                    "|cff00ccff[AltStable]|r could not load "..p.label.." ("..p.addon.."): "..tostring(err))
                return false
            end
            return true
        end
    end
    return false
end

-- Toggle a plugin from the Options panel. Persists the choice; enabling
-- loads the addon on the spot (its BootstrapPlugin registers the tab live).
-- A loaded plugin hears it (OnEnabledChanged): switched off, it stays loaded
-- until a /reload, and what it put on Blizzard's windows goes now (#440).
function AltStable.SetPluginEnabled(key, enabled)
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.plugins = AltStableConfig.plugins or {}
    AltStableConfig.plugins[key] = enabled and true or false
    AltStable.OnConfigChanged("plugins")
    for _, p in ipairs(AltStable.plugins or {}) do
        if p.id == key and p.OnEnabledChanged then p.OnEnabledChanged(enabled and true or false) end
    end
    if enabled then
        for _, p in ipairs(AltStable.LOD_PLUGINS) do
            if p.key == key and not IsPluginLoaded(p.addon) then
                local ok, err = LoadPluginAddon(p.addon)
                if not ok then
                    DEFAULT_CHAT_FRAME:AddMessage(
                        "|cff00ccff[AltStable]|r could not load "..p.label.." ("..p.addon.."): "..tostring(err))
                elseif AltStable.ResetPeerWatermarks then
                    -- Switched on after sessions without it: its store may hold
                    -- old data, and the peers' watermarks are ahead of what it
                    -- never received, so a delta would never backfill it. One
                    -- full pull, for any plugin that syncs (review of #132).
                    AltStable.ResetPeerWatermarks()
                    -- And the other way (#422): our peers' watermarks for us
                    -- went past what we couldn't send while it was off - a
                    -- star on an offline alt, say. Sending more is what the
                    -- scope generation is for: one full reply to each peer,
                    -- once it has registered (a second later), or a reply
                    -- already due would spend it without the plugin's data.
                    -- Saved, so a /reload in that second keeps it.
                    local pending = {}
                    for k, v in pairs(AltStableConfig.widenOnRegister or {}) do pending[k] = v end
                    pending[p.key] = true
                    AltStable.SetConfigValue("widenOnRegister", pending)
                end
                -- An open item search (#503) built its snapshot without this
                -- plugin's data: Warband's bags or the Recipe Book's crafters.
                if ok and AltStable.NotifyItemDataChanged then AltStable.NotifyItemDataChanged() end
            end
        end
    end
end

-- Whether a plugin with this id has registered (so its data can be sent).
function AltStable.HasPlugin(id)
    for _, p in ipairs(AltStable.plugins or {}) do
        if p.id == id then return true end
    end
    return false
end

-- One sync target's recovery request for missed plugin data (#449, see
-- recoveryDone): when entries a loaded plugin waits for came from it and it
-- has had none this session. Asks for everything, outside the throttle, with
-- the target's own spelling and route as GetSyncTargets gives them. Leaving,
-- it counts a try on those entries. `reachable`: the peer has just shown it
-- is (come online, found), so a request that could not reach it earlier this
-- session is tried again.
local RecoverPeer
function RecoverPeer(t, reachable)
    local key = AuthKey(t.target)
    if not key then return end
    if recoveryDone[key] and not (reachable and recoveryDone[key] == "unreachable") then return end
    local pending = PendingEntries(key)
    if #pending == 0 then return end
    -- After the parts already coming from it (#789), which may bring them.
    if LibSync.Receiving(t.target) then
        C_Timer.After(RECOVERY_DELAY, function() RecoverPeer(t, reachable) end)
        return
    end
    recoveryDone[key] = true
    RequestCharacters(t.channel, t.target, true, function(didSend)
        -- Refused at send: it never left, so the peer stays eligible.
        if not didSend then recoveryDone[key] = "unreachable"; return end
        local counted = {}
        for _, p in ipairs(pending) do
            local entries = MissedPulls()[p[1]]
            local e = type(entries) == "table" and entries[p[2]]
            if type(e) == "table" and e.peer == key then
                SetMissedPull(p[1], p[2], { peer = e.peer, short = e.short,
                                            tries = (tonumber(e.tries) or 0) + 1 })
                counted[#counted + 1] = p
            end
        end
        recoveryCounted[key] = { at = time(), entries = counted }
    end, 0)
end

-- Every current sync target's (the startup pass, after the login pull).
local function RecoverMissedPulls()
    for _, t in ipairs(GetSyncTargets()) do RecoverPeer(t) end
end

-- A peer reachable later (#449): its own pass, RECOVERY_DELAY after its
-- ordinary pull, if it is still a sync target then.
ScheduleRecoveryFor = function(name)
    local key = AuthKey(name)
    if not key or recoveryDone[key] == true or recoveryPlanned[key] or #PendingEntries(key) == 0 then return end
    if not (C_Timer and C_Timer.After) then return end
    recoveryPlanned[key] = true
    C_Timer.After(RECOVERY_DELAY, function()
        recoveryPlanned[key] = nil
        for _, t in ipairs(GetSyncTargets()) do
            if AuthKey(t.target) == key then RecoverPeer(t, true) end
        end
    end)
end

function AltStable.RegisterPlugin(plugin)
    if not plugin or not plugin.id or not plugin.label or not plugin.OnActivate then
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable]|r RegisterPlugin: missing required fields (id, label, OnActivate).")
        return
    end
    -- Prevent duplicate registration across reloads
    for _, p in ipairs(AltStable.plugins) do
        if p.id == plugin.id then return end
    end
    table.insert(AltStable.plugins, plugin)
    -- Its data dropped by a reply while it was not loaded (#449), however it was
    -- switched back on. An entry whose recovery request has left
    -- MAX_RECOVERY_TRIES times without it clearing goes (that peer no longer
    -- has the data), and so does one of a character the core has no named
    -- record of. If any are left, a recovery pass is planned after the login
    -- pull; each peer gets one request a session whatever the passes (see
    -- recoveryDone).
    local entries = plugin.OnDeserialize and MissedPulls()[plugin.id]
    if type(entries) == "table" then
        local waiting = false
        for guid, e in pairs(entries) do
            local tries = type(e) == "table" and tonumber(e.tries) or MAX_RECOVERY_TRIES
            if tries >= MAX_RECOVERY_TRIES or not AltStable.HasNamedRecord(guid) then
                SetMissedPull(plugin.id, guid, nil)
            else
                waiting = true
            end
        end
        if waiting and C_Timer and C_Timer.After then
            C_Timer.After(RECOVERY_DELAY, RecoverMissedPulls)
        end
    end
    -- Switched on from Options (#422): one full reply to each peer, if it
    -- sends anything at all (a plugin that only shows data doesn't).
    local pending = AltStableConfig and AltStableConfig.widenOnRegister
    if type(pending) == "table" and pending[plugin.id] then
        local rest = {}
        for k, v in pairs(pending) do if k ~= plugin.id then rest[k] = v end end
        AltStable.SetConfigValue("widenOnRegister", next(rest) and rest or nil)
        if plugin.OnSerialize then AltStable.OnSyncScopeChanged() end
    end
    -- If the sheet is already built, notify it so it can add the button live
    if AltStable.AddPluginButton then
        AltStable.AddPluginButton(plugin)
    end
    -- An OpenSheetOn that loaded it (#440) opens its tab now.
    if AltStable._PluginRegistered then AltStable._PluginRegistered(plugin.id) end
end

------------------------------------------------------------
-- Slash commands
------------------------------------------------------------

-- Where Roster portraits come from, in the one phrase every hint uses: both
-- Roster hints and the sheet's capture button used to word it themselves, and
-- drifted (#89). The capture itself is Capture.lua; the matte that turns a
-- capture into a portrait happens outside the game, because an addon can
-- neither write an image nor read the Screenshots folder.
--
-- It names the app (#176): "the converter on the project page" sent players
-- looking for something with no name.
--
-- Short in the hint itself (#534): the whole how-to ran across the top of the
-- grid. Every hint that uses it is clickable, opens ShowCompanionLink, and
-- shows PortraitHowTo's lines on hover; each card without a portrait also
-- says /alts portrait.
function AltStable.PortraitSourceText()
    return "|cffffff00how to add one|r"
end

-- The how-to, as tooltip lines: { text, r, g, b }.
function AltStable.PortraitHowTo()
    return {
        { "Capture one with |cffffff00/alts portrait|r while playing the character.", 1, 1, 1 },
        { "The free |cffffff00AltStable Companion|r app for Windows turns captures into portraits.", 1, 1, 1 },
        { "Click for its download link.", 0.7, 0.7, 0.7 },
    }
end

-- /releases, not /releases/latest: the Companion has only pre-releases, and
-- GitHub's "latest" skips those.
AltStable.COMPANION_URL = "https://github.com/Spotnick2/AltStableCompanion/releases"

-- The one thing the addon can tell about the Companion's folder (#176): its
-- manifest is a global the AltStableCutouts addon defines when the client
-- LOADED it. Captures on record with no manifest means either the Companion
-- has not run yet or it has and WoW has not been restarted since - a new addon
-- folder is only found at startup. The addon cannot tell which, so the line
-- is a condition, never a statement that the Companion ran.
function AltStable.PortraitRestartText()
    if not AltStable.CompanionShown() then return nil end
    if AltStableCutoutManifest ~= nil then return nil end
    local renders = type(AltStablePortraits) == "table" and AltStablePortraits.renders
    if type(renders) ~= "table" or #renders == 0 then return nil end
    return "If AltStable Companion has made a portrait since your capture, quit and restart the game once: "
        .. "WoW only finds the Companion's new folder at startup."
end

-- A copyable download link. Addons cannot open a browser; a box with the text
-- selected is the usual way to hand one over. One line of text to copy: the
-- Companion's link (#176) and the /alts status line (#175). Our own prompt
-- (Prompt.lua), never the client's StaticPopup: showing one from addon code
-- taints the shared dialog pool (#199).
function AltStable.ShowCopyText(prompt, text)
    return AltStable.ShowPrompt("Copy", { text = prompt, copy = text or "" })
end

-- /alts status (#175): what a bug report needs, without asking. Read lines for
-- the chat and one line to copy. No account names, no character names: the
-- counts say enough, and the line ends up pasted in public.
--
-- "Portraits" are manifest entries for a tracked character, not verified
-- pictures: whether a file loads is not something the addon checks (Roster).
function AltStable.StatusLines()
    local get = AltStable.API and AltStable.API.GetAddOnMetadata
    local okV, version = pcall(function() return get and get("AltStable", "Version") end)
    version = (okV and type(version) == "string" and version ~= "") and version or "?"
    local clientVersion, build = "?", "?"
    if GetBuildInfo then clientVersion, build = GetBuildInfo() end
    local locale = GetLocale and GetLocale() or "?"

    local chars, withPortrait, enhanced = 0, 0, 0
    for _, c in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do
        if type(c) == "table" and c.name then
            chars = chars + 1
            local entry = AltStable.CutoutFor and AltStable.CutoutFor(c)
            if entry then
                withPortrait = withPortrait + 1
                if type(entry.enhanced) == "table" then enhanced = enhanced + 1 end
            end
        end
    end
    local captures = 0
    local renders = type(AltStablePortraits) == "table" and AltStablePortraits.renders
    for _, r in ipairs(type(renders) == "table" and renders or {}) do
        if type(r) == "table" and r.shot == 1 then captures = captures + 1 end
    end
    local cutouts = AltStableCutoutManifest ~= nil

    local lines = {
        ("AltStable %s, client %s (%s), %s"):format(version, tostring(clientVersion), tostring(build), locale),
        ("%d characters tracked; %d with a portrait (%d enhanced)"):format(chars, withPortrait, enhanced),
        ("%d portrait captures on record; AltStable Companion's folder %s"):format(
            captures, cutouts and "is loaded" or "is not loaded"),
        ("sync protocol %s"):format(PROTOCOL_VERSION),
    }
    -- Semicolons, not "|": that is the escape character of WoW text.
    local copy = ("AltStable %s; client %s.%s %s; chars %d; portraits %d (enh %d); captures %d; cutouts %s; proto %s")
        :format(version, tostring(clientVersion), tostring(build), locale, chars, withPortrait, enhanced,
                captures, cutouts and "loaded" or "absent", PROTOCOL_VERSION)
    return lines, copy
end

-- The player's commands, for /alts help and for anything /alts does not know.
-- The developer-only ones (the probe's /fp as, /apidump) are left out: they do not ship.
AltStable.HELP_LINES = {
    "|cffffff00/alts|r - open the sheet (and ask your other accounts for news)",
    "|cffffff00/alts portrait|r - capture this character for the Roster's portraits",
    "|cffffff00/alts status|r - versions and counts, to paste into a bug report",
    "|cffffff00/alts sync|r [name] - sync now, with everyone or one character",
    "|cffffff00/alts synclog|r - what the sync did lately (quiet in chat unless Options says so)",
    "|cffffff00/alts whitelist|r [remove] [name] - who you sync with",
    "|cffffff00/alts auth|r, |cffffff00allow|r / |cffffff00deny|r <name> - who may ask for your data",
    "|cffffff00/alts favourite|r / |cffffff00unfavourite|r <name> - pin to the top of the Roster grid",
    "|cffffff00/alts forget|r / |cffffff00unforget|r <name>, |cffffff00/alts forgotten|r - characters that no longer exist",
    "|cffffff00/alts stale|r [days] - characters not played in that long (90 unless set in Options)",
    "|cffffff00/alts tooltip|r [ignore / unignore <item>] - items whose tooltips get no character counts",
    "|cffffff00/alts account|r <n> - this account's number in the sheet",
    "|cffffff00/alts search|r [words] - find an item on every character",
    "|cffffff00/alts export|r - every character as a spreadsheet",
    "|cffffff00/alts whatsnew|r - what changed in the latest versions",
    "|cffffff00/alts config|r - options",
}

function AltStable.ShowCompanionLink()
    return AltStable.ShowCopyText(
        "AltStable Companion turns your portrait captures into the Roster's portraits. "
            .. "Copy the link (Ctrl+C) and open it in your browser:",
        AltStable.COMPANION_URL)
end

-- Split "<cmd> <target>" where the target may contain spaces.
--
-- Forever characters have a surname, so a name is two words: "Karvel Eldwyn".
-- The old pattern captured the target as a single %S+ token and was anchored
-- at both ends, so a three-token line matched NEITHER that nor the one-token
-- fallback - cmd came back empty and the command silently did nothing.
function AltStable.ParseSlashArgs(args)
    args = tostring(args or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, target = args:match("^(%S+)%s+(.+)$")
    if not cmd then
        cmd = args:match("^(%S+)$")
    end
    if target then
        target = target:gsub("^%s+", ""):gsub("%s+$", "")
        if target == "" then target = nil end
    end
    return (cmd and cmd:lower() or ""), target
end

SLASH_ALTSTABLE1 = "/alts"
SLASH_ALTSTABLE2 = "/altstable"

SlashCmdList["ALTSTABLE"] = function(args)

    local cmd, target = AltStable.ParseSlashArgs(args)

    ----------------------------------------------------
    -- /alts sync [PlayerName]
    --
    -- With a target: send our data to them AND request theirs back.
    -- Both directions, useful for forcing a fresh exchange.
    --
    -- Without a target: fire a REQ to every whitelisted peer.  This
    -- is the manual equivalent of what PLAYER_LOGIN does at startup
    -- and what CHAT_MSG_SYSTEM does on peer-online; we use `force`
    -- so the throttle doesn't suppress an explicit user-initiated
    -- request.
    ----------------------------------------------------

    ----------------------------------------------------
    -- /alts skin [flat|clear|reflective|smoked]
    --
    -- Applied on the NEXT LOAD, not now. Glass.Apply creates its regions every
    -- time it is called and has no teardown or update path, so switching in
    -- place would mean caching material instances, hiding every region,
    -- restoring the old fills and repainting the body - a lot of machinery for
    -- a setting changed once. Saying "reload" is the honest version.
    ----------------------------------------------------

    if cmd == "skin" then
        local names = {}
        for k in pairs(AltStable.SKINS or {}) do names[#names + 1] = k end
        table.sort(names)
        if not target or target == "" or not (AltStable.SKINS or {})[target] then
            Print("Skin is |cffffff00" .. AltStable.SkinName() .. "|r. Choose one of: "
                  .. table.concat(names, ", "))
            return
        end
        -- Following Glass UI, the skin is set there (#261), and ours waits.
        if AltStable.SuiteFollowing and AltStable.SuiteFollowing() then
            AltStable.SuiteRefuse()
            return
        end
        AltStable.SetConfigValue("skin", target)
        Print("Skin set to |cffffff00" .. target .. "|r - |cffffff00/reload|r to see it.")
        return
    end

    -- The sync's routine lines, kept whether or not they were shown (#603).
    if cmd == "synclog" then
        if #syncLog == 0 then
            Print("Nothing in the sync log yet this session.")
            return
        end
        Print("Sync log, oldest first (" .. #syncLog .. "):")
        for _, e in ipairs(syncLog) do
            DEFAULT_CHAT_FRAME:AddMessage("|cff888888" .. date("%H:%M:%S", e.at) .. "|r " .. e.msg)
        end
        return
    end

    if cmd == "sync" then
        if not target or target == "" then
            local pinged, skipped = BroadcastRequest(true, true)
            if #pinged == 0 and #skipped == 0 then
                Print("Nobody to sync with: no other account of yours is online on Battle.net, "
                    .. "and nobody is whitelisted (|cffffff00/alts whitelist <name>|r for someone else).")
            elseif #pinged == 0 then
                Print("No requests sent (all whitelisted peers throttled).")
            else
                Print("Requesting data from: " .. table.concat(pinged, ", "))
            end
            return
        end
        if not AltStable.PeerKey(target) then
            Print("|cffff8800Not a name I can use:|r " .. tostring(target))
            return
        end
        -- Never to a peer refused for good (#61) - the push used to go out
        -- regardless of the answer.
        if AltStable.SyncAuthFor(target) == AltStable.AUTH_NEVER then
            Print("|cffff8800" .. target .. " is set to never|r - nothing was sent. "
                .. "|cffffff00/alts allow " .. target .. "|r first.")
            return
        end
        -- Typing the name is the consent, for this exchange: their answer may
        -- come in, and their own request back may be served, for ten minutes.
        -- Nothing is stored.
        AltStable.GrantSyncConsent(target, true, true)
        local key = AltStable.PeerKey(target)
        local attempt = {}
        syncAttempt[key] = attempt
        manualSyncAt[key] = time()
        unreachableToldAt[key] = nil
        Print("Requesting " .. target .. "'s data and sending yours...")
        -- The request FIRST: one small whisper, which tells us whether they can
        -- be reached at all. The push - dozens of whispers - follows only if the
        -- server did not answer "no player named" to it. Pushing first put one
        -- of those lines in chat per chunk for an offline or other-faction
        -- target.
        --
        -- The three seconds start when the request LEAVES, not when it is
        -- queued: ChatThrottleLib can hold even an ALERT (bandwidth, start-up
        -- or zoning throttle), and a window counted from the queueing could
        -- close before the server had anything to refuse - queueing the whole
        -- database behind a request that then fails (Codex, review of #137).
        -- A character found as our own account goes over Battle.net - the
        -- only way across factions and rulesets.
        local via = AltStable.SyncChannelFor and AltStable.SyncChannelFor(target) or "WHISPER"
        RequestCharacters(via, target, true, function(didSend)
            if not didSend then
                -- Refused at send (TargetOffline has said why already):
                -- the push is not queued behind a request that never went.
                if not attempt.unreachable then
                    Print("|cffff8800The request to " .. target .. " could not be sent|r - "
                        .. "nothing was pushed. Try again in a moment.")
                end
                return
            end
            C_Timer.After(3, function()
                -- A newer /alts sync to them owns the push now.
                if syncAttempt[key] ~= attempt or attempt.unreachable then return end
                syncAttempt[key] = nil
                -- Only while the exchange the player started is still on: a
                -- deny, or a deny and then a forget, in these seconds ends it.
                if not AltStable.MayServeSyncPeer(target) then return end
                SendFullDatabase(via, target)
            end)
        end, nil, true)   -- manual: its stall is said in chat (#603)
        return
    end

    ----------------------------------------------------
    -- /alts whitelist                 — list the configured peers
    -- /alts whitelist <name>          — add one
    -- /alts whitelist remove <name>   — drop one
    --
    -- The Options panel has an editor too, but it draws a fixed five rows
    -- (OPT_WL_ROWS), so a sixth peer is only visible - and only removable -
    -- from here. This also exists because the "no whitelisted peers
    -- configured" message above tells people to use it.
    --
    -- "remove" is matched before the add branch, so a peer literally named
    -- Remove has to be added from the Options panel. Documenting that costs
    -- one line; a second keyword to disambiguate it would cost more.
    --
    -- Names go in exactly as typed: a Forever character is two words
    -- ("Karvel Eldwyn") and a cross-realm peer keeps its "-Realm" suffix.
    -- ParseSlashArgs preserves both, and GetSyncTargets whispers the entry
    -- verbatim, so anything else would break routing.
    ----------------------------------------------------

    if cmd == "whitelist" then
        AltStableConfig = AltStableConfig or {}
        AltStableConfig.whitelist = AltStableConfig.whitelist or {}

        local rest = target and target:match("^[Rr][Ee][Mm][Oo][Vv][Ee]%s+(.+)$")
        if rest then
            if AltStable.RemoveFromWhitelist and AltStable.RemoveFromWhitelist(rest) then
                Print("Removed " .. rest .. " from the whitelist.")
            else
                Print(rest .. " is not on the whitelist.")
            end
        elseif target and target:lower() == "remove" then
            Print("Usage: /alts whitelist remove <name>")
        elseif target then
            if AltStable.AddToWhitelist and AltStable.AddToWhitelist(target) then
                Print("Added " .. target .. " to the whitelist.")
            else
                Print(target .. " is already on the whitelist.")
            end
        elseif #AltStableConfig.whitelist == 0 then
            Print("Whitelist is empty. Add a peer with /alts whitelist <name>.")
        else
            Print("Whitelisted peers: " .. table.concat(AltStableConfig.whitelist, ", "))
        end
        -- The Options panel rebuilds its rows on show, so an open panel is
        -- refreshed the next time it is opened; nothing to invalidate here.
        return
    end

    ----------------------------------------------------
    -- /alts account N  — set this client's account number
    ----------------------------------------------------

    -- Who may ask us for the database (#61).
    if cmd == "allow" or cmd == "deny" or cmd == "forget-peer" then
        if target == nil or target == "" then
            Print("usage: |cffffff00/alts " .. cmd .. " <character>|r")
            return
        end
        local fn = (cmd == "allow" and AltStable.AllowSyncPeer)
                or (cmd == "deny" and AltStable.DenySyncPeer)
                or AltStable.ForgetSyncPeer
        if not fn(target) then
            Print("|cffff8800Not a name I can use:|r " .. tostring(target))
        end
        return
    end

    -- What own-account sync sees, step by step (#58, #198): the switch, then
    -- the library's own account of itself and who answered on it. Script
    -- errors are off by default on this client, so this is how "nothing was
    -- found" gets explained in game.
    if cmd == "bnet" then
        Print(("Battle.net sync: setting %s, connected %s; last scan: %s"):format(
            AltStableConfig.bnetSync == false and "OFF" or "on",
            tostring(BNFeaturesEnabledAndConnected and BNFeaturesEnabledAndConnected()),
            AltStable._bnetLastScan and (time() - AltStable._bnetLastScan) .. " s ago" or "never"))
        local inst = LibSync.inst
        if not inst then
            Print("  LibAccountSync: not loaded - own-account sync is off; whitelisted characters still sync by whisper")
            return
        end
        Print(("  LibAccountSync MINOR %s, independent messages %s, SendTo %s"):format(
            tostring(LibSync.minor), inst.messages == true and "yes" or "NO (cannot sync)",
            type(inst.SendTo) == "function" and "yes" or "NO (cannot sync)"))
        local okD, iter = pcall(inst.Diagnostics)
        if okD and type(iter) == "function" then
            for line in iter do Print("    " .. tostring(line)) end
        end
        local on = {}
        for _, p in ipairs(AltStable.OwnBNetPeers()) do on[#on + 1] = p.name end
        Print("  on the library: " .. (#on > 0 and table.concat(on, ", ") or "nobody yet"))
        return
    end

    if cmd == "auth" then
        local list = AltStable.SyncAuthList()
        local waiting = AltStable.PendingSyncRequests()
        local own = {}
        for _, p in ipairs(AltStable.OwnBNetPeers()) do
            if AltStable.SyncAuthFor(p.name) ~= AltStable.AUTH_NEVER then own[#own + 1] = p end
        end
        for _, p in ipairs(own) do
            Print(("  %s  |cff88ff88your account (Battle.net)|r - %s, %s"):format(p.name,
                tostring(p.faction or "?"), tostring(p.realm or "?")))
        end
        if #list == 0 and #waiting == 0 and #own == 0 then
            Print("Nobody has asked yet, and no answers are stored. "
                .. "An unknown character asking for your database will be refused until you "
                .. "|cffffff00/alts allow|r them.")
            return
        end
        for _, e in ipairs(list) do
            Print(("  %s  |cff%s%s|r"):format(e.name,
                  e.mode == AltStable.AUTH_AUTO and "88ff88" or "ff8888", e.mode))
        end
        for _, e in ipairs(waiting) do
            Print(("  %s  |cffffff00waiting on you|r - /alts allow %s"):format(e.name, e.name))
        end
        return
    end

    -- Forget a character that no longer exists (#65).
    if cmd == "forget" or cmd == "unforget" then
        if target == nil or target == "" then
            Print("usage: |cffffff00/alts " .. cmd .. " <character>|r")
            return
        end

        if cmd == "unforget" then
            local guid, held = AltStable.ForgottenGuidFor(target)
            if not guid then
                Print(held or ("|cffff8800Not on the forgotten list:|r " .. target))
                return
            end
            AltStable.UnforgetCharacter(guid)
            Print("|cff88ff88" .. (held or target) .. "|r will be accepted from peers again, "
                .. "and every peer will be asked in full so it can actually come back. "
                .. "That takes one sync, not immediately.")
            return
        end

        local match, why = AltStable.ResolveCharacter(target)
        if not match then
            Print(why)
            return
        end

        local ok, info = AltStable.ForgetCharacter(match)
        if ok then
            Print("Forgotten |cffff8888" .. info .. "|r. The record is gone and peers offering "
                .. "it back will be ignored. |cffffff00/alts unforget " .. info .. "|r to undo.")
        else
            Print("|cffff8800Cannot forget that:|r " .. tostring(info))
        end
        return
    end

    if cmd == "forgotten" then
        local list = AltStable.ForgottenList()
        if #list == 0 then
            Print("Nothing forgotten. |cffffff00/alts forget <character>|r removes one for good.")
            return
        end
        for _, e in ipairs(list) do
            Print(("  %s  |cff888888(%s)|r"):format(e.name or "?", e.guid))
        end
        return
    end

    -- Who has not been played in a while (#259). Only a list: forgetting them
    -- is done from Options, where each one can be unticked first.
    if cmd == "stale" then
        local days = tonumber(target) or AltStable.GetStaleDays()
        local list = AltStable.StaleCharacters(days)
        if #list == 0 then
            Print(("Every character was played in the last %d days."):format(days))
            return
        end
        Print(("Not played in %d days (Options > Old characters to forget them):"):format(days))
        for _, e in ipairs(list) do
            Print(("  %s%s  |cff888888%s|r"):format(e.name, e.realm and (" - " .. e.realm) or "",
                e.days and (e.days .. " days") or "never seen"))
        end
        return
    end

    -- Pin a character to the top of the Roster grid (#66). Since #152 the scene
    -- shows camps, and favourites no longer seat it.
    if cmd == "favourite" or cmd == "favorite" or cmd == "unfavourite" or cmd == "unfavorite" then
        local on = (cmd == "favourite" or cmd == "favorite")

        if target == nil or target == "" then
            if not on then
                -- The verb that was typed, not the other one. The shared branch
                -- used to answer "unfavourite" with the help for adding.
                Print("usage: |cffffff00/alts " .. cmd .. " <character>|r")
                return
            end
            -- Listed from the CONFIG, not the database. A favourite whose
            -- record is gone - after /alts cleanup, or a peer not yet synced -
            -- is still pinned and comes back pinned, so reporting "no
            -- favourites" would hide the one entry the player cannot otherwise
            -- reach.
            local named = {}
            for guid in pairs((AltStableConfig or {}).favouriteCharacters or {}) do
                local c = (AltStableDB or {})[guid]
                named[#named + 1] = (type(c) == "table" and c.name)
                    or (guid .. " |cff888888(no record here)|r")
            end
            table.sort(named)
            if #named == 0 then
                Print("No favourites. |cffffff00/alts favourite <character>|r pins one to the "
                    .. "top of the Roster grid.")
            else
                Print("Favourites: |cff88ff88" .. table.concat(named, "|r, |cff88ff88") .. "|r")
            end
            return
        end

        local match, why = AltStable.ResolveCharacter(target)
        if not match then
            Print(why)
            return
        end

        AltStable.SetCharacterFavourite(match, on)
        local name = (AltStableDB[match] or {}).name or target
        if on then
            -- Hidden beats favourite, so saying "pinned to the top" of a list
            -- it does not appear in would be plainly untrue.
            if AltStable.IsCharacterHidden and AltStable.IsCharacterHidden(match) then
                Print("|cff88ff88Pinned|r " .. name .. ", but it is hidden, so it still shows "
                    .. "nowhere. Unhide it in Options to see it.")
            else
                Print("|cff88ff88Pinned|r " .. name .. " to the top of the Roster.")
            end
        else
            Print("Unpinned " .. name .. ".")
        end
        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        return
    end
    -- Items whose tooltips get no character counts (#403): shift-click the
    -- item into the line, or type its ID. Bare, it lists them.
    if cmd == "tooltip" then
        local sub, rest = AltStable.ParseSlashArgs(target)
        local function label(id)
            local name, link = GetItemInfo(id)
            return (link or name or ("item " .. id)) .. " |cff888888(" .. id .. ")|r"
        end
        if sub == "ignore" or sub == "unignore" then
            local id = AltStable.ItemIDFromArg(rest)
            if not id then
                Print("Usage: |cffffff00/alts tooltip " .. sub .. " <item>|r (shift-click the item, or type its ID)")
                return
            end
            AltStable.SetTooltipIgnored(id, sub == "ignore")
            if sub == "ignore" then
                Print("Item tooltips no longer show character counts for " .. label(id) .. ".")
            else
                Print("Item tooltips show character counts for " .. label(id) .. " again.")
            end
            return
        end
        local list = AltStable.TooltipIgnoredList()
        if #list == 0 then
            Print("Every item tooltip shows character counts. "
                .. "|cffffff00/alts tooltip ignore <item>|r leaves one out.")
            return
        end
        Print("Item tooltips with no character counts (|cffffff00/alts tooltip unignore <item>|r):")
        for _, id in ipairs(list) do Print("  " .. label(id)) end
        return
    end
    if cmd == "account" then
        if target == nil or target == "" then
            -- Bare "/alts account" answers the question people actually have,
            -- which is what it is set to now - not how to type it.
            local current = AltStable.GetAccountNumber()
            if current == nil then
                Print("No account number set. Set one with |cffffff00/alts account 1|r.")
            else
                Print("Account number is " .. tostring(current)
                      .. ". Change it with |cffffff00/alts account <n>|r, "
                      .. "or |cffffff00/alts account clear|r.")
            end
            return
        end

        local ok, msg = AltStable.SetAccountNumber(target)
        Print(msg)
        return
    end

    ----------------------------------------------------
    -- /alts export
    ----------------------------------------------------

    -- /alts search [words]: find an item on every character (#503). The rest of
    -- the line is the query, spaces and all.
    if cmd == "search" or cmd == "find" then
        if AltStable.ShowSearch then AltStable.ShowSearch(target) end
        return
    end

    if cmd == "export" then
        if AltStable.ShowExport then
            AltStable.ShowExport()
        end
        return
    end

    ----------------------------------------------------
    -- /alts cleanup  — manually remove duplicate/corrupt DB entries
    ----------------------------------------------------

    if cmd == "cleanup" then
        CleanupDB()
        Print("DB wiped — kept only your current character. Requesting fresh data from peers...")
        -- A plugin switched off isn't loaded, so its store couldn't be cleared
        -- (#418): say so, with the way to repair it. Only one the player
        -- switched off and that is installed: a plugin folder left out has
        -- nothing to repair (Codex review of #437).
        local off = {}
        for _, p in ipairs(AltStable.LOD_PLUGINS) do
            local installed = not (C_AddOns and C_AddOns.GetAddOnInfo) or C_AddOns.GetAddOnInfo(p.addon) ~= nil
            if not AltStable.IsPluginEnabled(p.key) and not AltStable.IsPluginLoaded(p.key) and installed then
                off[#off + 1] = p.label
            end
        end
        if #off > 0 then
            Print("Not cleared, switched off: " .. table.concat(off, ", ")
                  .. ". To repair their data, switch them on, /reload, then run /alts cleanup again.")
        end
        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        -- Give the rescan a moment to complete before broadcasting
        C_Timer.After(1, function()
            BroadcastDB()
            C_Timer.After(3, function()
                BroadcastRequest(true)   -- force: user just wiped DB, bypass throttle
            end)
        end)
        return
    end

    ----------------------------------------------------
    -- /alts config  — open the settings panel
    ----------------------------------------------------

    if cmd == "config" then
        if AltStable.OpenConfig then
            AltStable.OpenConfig()
        end
        return
    end

    ----------------------------------------------------
    -- /alts portrait [preview | facing <deg> | cancel]
    --
    -- The two-shot capture the Roster's portraits are matted from
    -- (Capture.lua). Replaces /alts update-reference, whose single plain
    -- screenshot fed the retired armory pipeline and nothing reads.
    ----------------------------------------------------

    if cmd == "portrait" then
        if AltStable.PortraitCommand then AltStable.PortraitCommand(target) end
        return
    end
    -- The retired name says where it went, rather than falling through to the
    -- bare /alts below, which opens the sheet and pings every peer for a sync.
    if cmd == "update-reference" or cmd == "updateref" then
        Print("|cffffff00/alts update-reference|r is now |cffffff00/alts portrait|r.")
        return
    end

    ----------------------------------------------------
    -- /alts help, /alts status (#175)
    --
    -- An unknown word used to fall through to the bare /alts below: it
    -- opened the sheet and pinged every peer, and never said the word meant
    -- nothing. Now it says so and lists what does.
    ----------------------------------------------------

    -- The What's new window (#511), whenever the player wants it.
    if cmd == "whatsnew" or cmd == "news" then
        if AltStable.WhatsNew then AltStable.WhatsNew.Open() end
        return
    end

    if cmd == "status" then
        local lines, copy = AltStable.StatusLines()
        for _, l in ipairs(lines) do Print(l) end
        AltStable.ShowCopyText("AltStable status - copy it (Ctrl+C) into your bug report:", copy)
        return
    end

    if cmd ~= "" then
        if cmd ~= "help" and cmd ~= "?" then
            Print(("|cffffff00%s|r is not an AltStable command. These are:"):format(cmd))
        end
        for _, l in ipairs(AltStable.HELP_LINES) do
            if AltStable.CompanionShown() or not l:find("/alts portrait", 1, true) then Print(l) end
        end
        return
    end

    ----------------------------------------------------
    -- /alts  (open sheet + sync via configured mode)
    --
    -- Bare /alts opens the AltStable window and pings whitelisted
    -- peers for a fresh sync — but goes through the same throttle
    -- machinery, so spamming /alts won't carpet-bomb the network.
    -- Throttled peers get silently skipped here (no message), since
    -- the user just opened the UI and doesn't necessarily care that
    -- a recent sync is still being respected.
    ----------------------------------------------------

    -- The request FIRST (#603): opening the sheet asks a stale own account
    -- for its data too (the live sync's safety net), and going first it
    -- would take this request's place - no line, no manual watch, and a
    -- whitelisted account's whisper route skipped. Sent first, it sets the
    -- throttle the sheet's ask then respects.
    local pinged = BroadcastRequest(nil, true)
    if #pinged > 0 then
        Print("Requesting data from: " .. table.concat(pinged, ", "))
    end

    if AltStable.EnsureSheetVisible then
        AltStable.EnsureSheetVisible()
    end

end

------------------------------------------------------------
-- Test seam
--
-- Exposes the otherwise file-local sync/serialization internals so the
-- Lua unit tests in tests/ can exercise the wire protocol without a game
-- client. Harmless in-game — just a table of references to existing
-- functions/values. Not part of the public plugin API.
------------------------------------------------------------

-- Test-only. Core keeps sync state at file scope - stream counter, reassembly
-- buffers, retry budgets, throttle stamps, the stall watch - and none of it can
-- be reached from outside, so test sections used to inherit each other's. A
-- section that reused a sender found its retry budget already spent by an
-- earlier one and failed far from the cause. Harmless in game: nothing calls it.
local function ResetSyncState()
    pendingAuth = {}
    LibSync.Forget()
    LibSync.seen, LibSync.announced = {}, {}
    LibSync.refusedFull, LibSync.toldTooLarge, LibSync.starts = {}, nil, {}   -- #789
    bnetScanPending = false
    lastWhisperAt, syncAttempt, manualSyncAt, unreachableToldAt = {}, {}, {}, {}
    refusedStreams = {}
    consent = {}
    refusedNotified = {}
    streamCounter   = 0
    incomingBuffers = {}
    outdatedSenders = {}
    autoRetryCounts = {}
    lastRequestedAt = {}
    recoveryDone, recoveryPlanned, recoveryCounted = {}, {}, {}   -- #449: session-local, the saved marks stay
    syncWatch       = {}
    heardAt, leftAt, onlineNow, answeredHere, askedHereAt, redrawnAt = {}, {}, {}, {}, 0, 0
    Live.seq, Live.movedAt, Live.send, Live.recv = 0, 0, {}, {}   -- #603
end

------------------------------------------------------------
-- Which cutout belongs to which character (#89), for everything that asks:
-- the Roster draws them, the capture button's "due" check looks them up
-- (#128). One copy, here, rather than one per file that can drift.
------------------------------------------------------------

-- The converter names each file after the character it photographed, lowercased
-- with every run of non-alphanumerics collapsed to a dash. This has to agree
-- with Tools/RenderCutout/make-cutout.py EXACTLY or every portrait silently
-- falls back to a card, so it is one function with one test.
function AltStable.CutoutSlug(name)
    if type(name) ~= "string" then return nil end
    local s = name:lower():gsub("[^a-z0-9]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
    return (s ~= "") and s or nil
end

-- An entry only counts when it can actually be DRAWN. The renderer requires
-- entry.file, so a counter asking a weaker question would hide the "N of M have
-- a portrait" hint at exactly the moment every card is a fallback.
function AltStable.CutoutDrawable(entry)
    return type(entry) == "table" and type(entry.file) == "string" and entry.file ~= ""
end

-- By GUID first, then by name.
--
-- A name is not an identity: two characters on different realms or accounts
-- can share one, and punctuation or accents can fold two different names into
-- one slug. A manifest keyed by name alone would hang one character's portrait
-- on both. So an entry is looked up by the character's GUID, and the name key
-- is the legacy fallback for manifests written before entries carried one - and
-- even then an entry that NAMES a different GUID is refused rather than shown
-- on the wrong character.
function AltStable.CutoutFor(char)
    local manifest = AltStableCutoutManifest
    if type(manifest) ~= "table" or type(char) ~= "table" then return nil end
    local drawable = AltStable.CutoutDrawable
    if type(char.guid) == "string" and drawable(manifest[char.guid]) then
        return manifest[char.guid]
    end
    local slug = AltStable.CutoutSlug(char.name)
    local entry = slug and manifest[slug] or nil
    if not drawable(entry) then return nil end
    if entry.guid ~= nil and entry.guid ~= char.guid then return nil end
    return entry
end

------------------------------------------------------------
-- Item tooltips, for every plugin that adds lines to them (Warband's counts,
-- Professions' recipes). GameTooltip:HookScript("OnTooltipSetItem") THROWS on
-- Forever (#10); TooltipDataProcessor is the replacement, and the item arrives
-- in the data payload rather than through tt:GetItem().
------------------------------------------------------------

-- The item a tooltip is showing: the payload's id, or the link's as a fallback.
function AltStable.TooltipItemID(tt, data)
    local id = data and data.id
    if not id and tt and tt.GetItem then
        local _, link = tt:GetItem()
        id = link and tonumber(link:match("item:(%d+)"))
    end
    return tonumber(id)
end

-- Registers fn(tooltip, itemID) as an item post-call. False when this client
-- has no TooltipDataProcessor - the caller's panel still works without it.
function AltStable.HookItemTooltip(fn)
    if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
            and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item) then
        return false
    end
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
        fn(tt, AltStable.TooltipItemID(tt, data))
    end)
    return true
end

-- Addons that put their own per-character counts in item tooltips. Bagnon's
-- come from BagBrother, Baganator's from Syndicator; Altoholic's from itself.
-- `label` is what the player installed.
AltStable.ITEM_COUNT_ADDONS = {
    { addon = "BagBrother", label = "Bagnon" },
    { addon = "Bagnon",     label = "Bagnon" },
    { addon = "Syndicator", label = "Syndicator (Baganator)" },
    { addon = "Altoholic",  label = "Altoholic" },
}

-- The label of the first of those that is loaded, or nil.
function AltStable.OtherItemCountsAddon()
    local loaded = AltStable.API and AltStable.API.IsAddOnLoaded
    if not loaded then return nil end
    for _, a in ipairs(AltStable.ITEM_COUNT_ADDONS) do
        if loaded(a.addon) then return a.label end
    end
    return nil
end

-- Character counts in item tooltips (#304). The player's own choice when they
-- made one (`warbandItemTooltips` true or false); unset, they are on unless
-- another addon already shows counts, so nobody gets them twice.
function AltStable.ItemTooltipCountsOn()
    local v = AltStableConfig and AltStableConfig.warbandItemTooltips
    if v ~= nil then return v == true end
    return AltStable.OtherItemCountsAddon() == nil
end

-- Only while Shift is held (#493, a CurseForge request): an option under the
-- counts, off unless chosen.
function AltStable.ItemTooltipCountsShiftOnly()
    return (AltStableConfig and AltStableConfig.tooltipCountsShift) == true
end

-- Whether the item tooltip being built now gets the counts: they are on, and
-- Shift is held when the player asked for that. Read as the tooltip is built;
-- RefreshTooltipsForShift below rebuilds an open one when Shift changes.
function AltStable.ItemTooltipCountsNow()
    if not AltStable.ItemTooltipCountsOn() then return false end
    if not AltStable.ItemTooltipCountsShiftOnly() then return true end
    local shift = rawget(_G, "IsShiftKeyDown")
    return type(shift) == "function" and shift() and true or false
end

-- Shift pressed or released with an item tooltip open (#493): rebuilt, so the
-- counts come and go with the key. Not every hover rebuilds its own tooltip
-- (the character bank's slots and a chat link's popup don't; Codex review of
-- #499), so the tooltip is asked to: RefreshData (GameTooltipDataMixin) runs
-- its data call again, and with it our post-call. Only while Shift-only is
-- on, only for an item tooltip, never in combat. Returns how many it rebuilt.
local SHIFT_TOOLTIPS = { "GameTooltip", "ItemRefTooltip" }
function AltStable.RefreshTooltipsForShift(key)
    if key ~= "LSHIFT" and key ~= "RSHIFT" then return 0 end
    if not (AltStable.ItemTooltipCountsShiftOnly() and AltStable.ItemTooltipCountsOn()) then return 0 end
    if InCombatLockdown and InCombatLockdown() then return 0 end
    local itemType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
    if not itemType then return 0 end
    local n = 0
    for _, name in ipairs(SHIFT_TOOLTIPS) do
        local tt = rawget(_G, name)
        if type(tt) == "table" and tt.IsShown and tt:IsShown()
                and type(tt.RefreshData) == "function" and type(tt.IsTooltipType) == "function"
                and tt:IsTooltipType(itemType) then
            if pcall(tt.RefreshData, tt) then n = n + 1 end
        end
    end
    return n
end
do
    local f = CreateFrame("Frame")
    f:RegisterEvent("MODIFIER_STATE_CHANGED")
    f:SetScript("OnEvent", function(_, _, key) AltStable.RefreshTooltipsForShift(key) end)
    AltStable._shiftTooltipFrame = f
end

-- The checkbox's help, shared by the Warband tab and Options.
function AltStable.ItemTooltipCountsHelp(tt)
    tt:AddLine("Show character counts in tooltips")
    tt:AddLine("Adds who holds how many to item tooltips everywhere - bags, "
        .. "merchants, links - not only in AltStable. Needs the Warband Bank tab.", .8, .8, .8, true)
    local other = AltStable.OtherItemCountsAddon()
    local v = AltStableConfig and AltStableConfig.warbandItemTooltips
    if other and v == nil then
        tt:AddLine(other .. " already shows its own counts, so this starts off.", 1, .82, 0, true)
    end
    tt:AddLine("Layout, matching characters and items with no counts: Options, Item tooltips.", .6, .6, .6, true)
end

-- What stands between two characters (#386, #403): whether they are on
-- different factions, and on different rulesets - each a boolean. Mail crosses
-- neither: to the other faction it fails ("Target is unfriendly.", measured,
-- PORTING-TBC-TO-FOREVER.md), and it doesn't cross rulesets (the owner, from
-- play, 2026-11-19). What isn't known (a record from before the faction was
-- stored, a realm name that can't be read) stops nothing: no claim is made
-- from nothing. The Professions reagent counts and the item tooltips share it.
-- `db`: the records to read, AltStableDB unless given (the Options preview).
function AltStable.Barriers(fromGuid, toGuid, db)
    if fromGuid == nil or fromGuid == toGuid then return false, false end
    db = db or AltStableDB
    local a, b = db and db[fromGuid], db and db[toGuid]
    if type(a) ~= "table" or type(b) ~= "table" then return false, false end
    local function faction(c) return (c.faction == "Alliance" or c.faction == "Horde") and c.faction or nil end
    local fa, fb = faction(a), faction(b)
    local otherFaction = (fa and fb and fa ~= fb) and true or false
    local otherRuleset = false
    local rulesetOf = AltStable.RulesetOf
    if rulesetOf then
        local ra, rb = rulesetOf(a), rulesetOf(b)
        otherRuleset = (ra ~= "Unknown" and rb ~= "Unknown" and ra ~= rb) and true or false
    end
    return otherFaction, otherRuleset
end

-- Which characters the item tooltips list (#403), and how. "Matching" is the
-- current character's faction (`tooltipSameFaction`) and/or ruleset
-- (`tooltipSameRuleset`): two boxes, both off unless chosen, a character
-- matching every box ticked; with neither ticked, everyone matches.
-- `tooltipScope` is the layout, its stored values older than its names:
--   "all"  One list: every character together, whatever the boxes say
--   "both" Separate groups (default): the matching ones, then the others
--   "side" Summarize other characters: the matching ones by name, the rest
--          as one line
-- Every layout's Total is everyone's.
AltStable.TOOLTIP_SCOPES = { both = true, side = true, all = true }
function AltStable.TooltipScope()
    local v = AltStableConfig and AltStableConfig.tooltipScope
    return AltStable.TOOLTIP_SCOPES[v] and v or "both"
end

-- How each group's characters are ordered: "name" (default) or "count".
function AltStable.TooltipSort()
    return (AltStableConfig and AltStableConfig.tooltipSort == "count") and "count" or "name"
end

------------------------------------------------------------
-- Recipe tooltips (#542): the Recipe Book's lines on a recipe item
--
-- The plugin hands over groups, { label, names = { { name, detail, guid } } } (a
-- class-coloured name, and "150, needs 225" or nil), or { label, text } for a
-- line of its own. Drawn here, so the Options preview and the real tooltip
-- are one piece of code. Like the other item tooltip settings, the layout is
-- not synced.
------------------------------------------------------------

local RECIPE_SIDE_NAMES = 4    -- side by side: then "+N"
local RECIPE_LINE_NAMES = 8    -- one per line: then "and N more"

-- "lines" (one character per line, the default) or "side" (the names on the
-- group's own line, as before #542).
function AltStable.RecipeTooltipLayout()
    return (AltStableConfig and AltStableConfig.professionsTooltipLayout == "side") and "side" or "lines"
end

-- A group's names side by side: four, then "+N"; a detail in brackets.
function AltStable.RecipeSideText(names)
    local parts = {}
    for i, e in ipairs(names or {}) do
        if i > RECIPE_SIDE_NAMES then parts[#parts + 1] = "+" .. (#names - RECIPE_SIDE_NAMES); break end
        parts[#parts + 1] = e.name .. (e.detail and (" (" .. e.detail .. ")") or "")
    end
    return table.concat(parts, ", ")
end

-- Which characters, and how, as the item counts (#780): the Faction and Ruleset
-- boxes and the layout chosen with them. A name with no `guid` matches. `playerGuid`
-- and `db` as in SplitItemHolders.
local function RecipeNameLines(tt, names, why)
    for i, e in ipairs(names) do
        if i > RECIPE_LINE_NAMES then
            tt:AddLine("  and " .. (#names - RECIPE_LINE_NAMES) .. " more", 0.6, 0.6, 0.6)
            break
        end
        local tag = why and why[e] and why[e] ~= "" and (" |cff888888(" .. why[e] .. ")|r") or ""
        tt:AddDoubleLine("  " .. e.name .. tag, e.detail or "", 1, 1, 1, 0.8, 0.8, 0.8)
    end
end

function AltStable.AppendRecipeGroups(tt, groups, layout, playerGuid, db)
    if not groups or #groups == 0 then return end
    layout = layout or AltStable.RecipeTooltipLayout()
    local scope = AltStable.TooltipScope()
    tt:AddLine(" ")
    for _, g in ipairs(groups) do
        if g.text then
            tt:AddDoubleLine(g.label, g.text, 1, 0.82, 0, 1, 1, 1)
        else
            local split = scope ~= "all" and AltStable.SplitItemHolders(g.names, playerGuid, db) or nil
            local side, away = split and split.side or g.names or {}, split and split.away or {}
            local rest = #away > 0 and scope == "side"
                and ("+%d %s character%s"):format(#away, split.awayWho, #away == 1 and "" or "s") or nil
            if layout == "side" then
                local text = AltStable.RecipeSideText(side)
                if rest then text = text .. (text ~= "" and ", " or "") .. rest end
                -- Nobody matching: the others beside the group's own name.
                if text ~= "" or #away == 0 then tt:AddDoubleLine(g.label, text, 1, 0.82, 0, 1, 1, 1) end
                if #away > 0 and not rest then
                    if text == "" then tt:AddLine(g.label, 1, 0.82, 0) end
                    tt:AddDoubleLine("  " .. split.awayLabel, AltStable.RecipeSideText(away), .55, .55, .55, 1, 1, 1)
                end
            else
                -- The group's name in gold, then a character per line, its detail
                -- on the right: as the item counts.
                tt:AddLine(g.label, 1, 0.82, 0)
                RecipeNameLines(tt, side)
                if rest then
                    tt:AddLine("  " .. rest, .55, .55, .55)
                elseif #away > 0 then
                    tt:AddLine("  " .. split.awayLabel, .55, .55, .55)
                    RecipeNameLines(tt, away, split.why)
                end
            end
        end
    end
end

local MIDDOT = " \194\183 "

-- Splits CountItem's holders (Warband: { guid, name, class, realm, bags, bank,
-- mail, ... }) for the layouts. `playerGuid` and `db` default to the logged-in
-- character and AltStableDB; the Options preview gives its sample. Returns
--   side, sideTotal   the matching characters
--   away, awayTotal   the others
--   sideLabel         what the matching ones share: "Alliance \194\183 PvE"
--   awayLabel         the others' header: their faction or ruleset when that
--                     is the whole reason ("Other faction \194\183 Horde"), else
--                     "Other characters"
--   awaySummary       the others as one line: "+39 on Horde characters"
--   awayWho           the word in it: "Horde", "Horde PvP" or "other"
--   why               per other character, its reason ("Horde"), only when
--                     the header can't name one for all of them
-- A record whose faction or ruleset can't be read matches: no claim from nothing.
-- The ruleset is the record's own (RulesetName reads its stored `ruleset`,
-- then its realm: Forever hides the realm since 2026-11-20, #412).
function AltStable.SplitItemHolders(holders, playerGuid, db)
    local cfg = AltStableConfig or {}
    local sameFaction, sameRuleset = cfg.tooltipSameFaction == true, cfg.tooltipSameRuleset == true
    db = db or AltStableDB or {}
    playerGuid = playerGuid or (UnitGUID and UnitGUID("player"))
    local r = { side = {}, away = {}, why = {}, sideTotal = 0, awayTotal = 0 }
    local rulesetName = AltStable.RulesetName or function() return nil end
    local function factionOf(c) return (c.faction == "Alliance" or c.faction == "Horde") and c.faction or nil end
    local reasons, uniform, first, unverified = {}, true, nil, false
    for _, h in ipairs(holders or {}) do
        local n = (h.bags or 0) + (h.bank or 0) + (h.mail or 0) + (h.ah or 0)
        local otherFaction, otherRuleset = false, false
        if sameFaction or sameRuleset then
            otherFaction, otherRuleset = AltStable.Barriers(h.guid, playerGuid, db)
        end
        otherFaction, otherRuleset = sameFaction and otherFaction, sameRuleset and otherRuleset
        if otherFaction or otherRuleset then
            r.away[#r.away + 1] = h
            r.awayTotal = r.awayTotal + n
            local c = db[h.guid] or {}
            local f = otherFaction and factionOf(c) or nil
            local rs = otherRuleset and rulesetName(c) or nil
            reasons[h] = { f = f, r = rs }
            local key = (f or "") .. "|" .. (rs or "")
            if first == nil then first = key elseif first ~= key then uniform = false end
        else
            r.side[#r.side + 1] = h
            r.sideTotal = r.sideTotal + n
            -- Kept with the matching ones when its faction or realm can't be
            -- read - but then nothing confirms the heading's name for them.
            local c = db[h.guid] or {}
            if (sameFaction and not factionOf(c)) or (sameRuleset and not rulesetName(c)) then
                unverified = true
            end
        end
    end

    -- What the matching ones share, from the current character's record - named
    -- only when every one of them is known to share it (#410 review): one whose
    -- faction or realm can't be read stays in the group and the Total, under a
    -- neutral heading. So does a current character that can't be read itself.
    local me = db[playerGuid] or {}
    local parts = {}
    if sameFaction then
        if factionOf(me) then parts[#parts + 1] = factionOf(me) else unverified = true end
    end
    if sameRuleset then
        if rulesetName(me) then parts[#parts + 1] = rulesetName(me) else unverified = true end
    end
    if unverified then
        r.sideLabel = "Matching characters"
    else
        r.sideLabel = #parts > 0 and table.concat(parts, MIDDOT) or "Everyone"
    end

    local one = r.away[1] and reasons[r.away[1]]
    if uniform and one and (one.f or one.r) then
        if one.f and one.r then
            r.awayLabel = one.f .. MIDDOT .. one.r
            r.awayWho = one.f .. " " .. one.r
        elseif one.f then
            r.awayLabel = "Other faction" .. MIDDOT .. one.f
            r.awayWho = one.f
        else
            r.awayLabel = "Other ruleset" .. MIDDOT .. one.r
            r.awayWho = one.r
        end
    else
        r.awayLabel = "Other characters"
        r.awayWho = "other"
        for h, why in pairs(reasons) do
            local tags = {}
            if why.f then tags[#tags + 1] = why.f end
            if why.r then tags[#tags + 1] = why.r end
            r.why[h] = table.concat(tags, ", ")
        end
    end
    r.awaySummary = ("+%d on %s characters"):format(r.awayTotal, r.awayWho)
    return r
end

-- How the counts look in a tooltip: one line per character, the icons for
-- where its count is.
AltStable.ITEM_STALE_AFTER = 7 * 86400   -- a bank or mail snapshot "may be out of date" past this
local BAG_ICON  = "|TInterface\\Icons\\INV_Misc_Bag_08:12:12:0:0|t"
local BANK_ICON = "|TInterface\\Minimap\\Tracking\\Banker:13:13:0:0|t"
local MAIL_ICON = "|TInterface\\Icons\\INV_Letter_15:12:12:0:0|t"
local AH_ICON   = "|TInterface\\Minimap\\Tracking\\Auctioneer:13:13:0:0|t"   -- on the auction house (#505)

-- Inline class-icon texture escape for a tooltip line (empty if unknown).
local function ClassIconMarkup(class)
    local t = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
    if not t then return "" end
    return string.format(
        "|TInterface\\TargetingFrame\\UI-Classes-Circles:14:14:0:0:256:256:%d:%d:%d:%d|t ",
        math.floor(t[1] * 256), math.floor(t[2] * 256),
        math.floor(t[3] * 256), math.floor(t[4] * 256))
end

local function DupName(holders, name)
    local c = 0
    for _, h in ipairs(holders) do if h.name == name then c = c + 1 end end
    return c > 1
end

-- What a holder's counts say about their freshness, into `notes`: an old bank,
-- mail or auction snapshot, a mailbox not read to the end.
local function NoteFreshness(h, notes, now)
    local stale = AltStable.ITEM_STALE_AFTER
    if (h.bank or 0) > 0 and h.bankStamp and (now - h.bankStamp) > stale then notes.stale = true end
    if (h.mail or 0) > 0 and h.mailStamp and (now - h.mailStamp) > stale then notes.mailStale = true end
    if (h.mailMore or 0) > 0 then notes.mailMore = true end
    if (h.ah or 0) > 0 and h.ahStamp and (now - h.ahStamp) > stale then notes.ahStale = true end
end

-- One line per character, sorted by name: class icon + class-coloured name on
-- the left, the per-location counts with inline bag/bank icons on the right
-- (e.g. "17[bag]"). `why[h]`, when there, follows the name in grey. `all` is
-- every holder, for telling apart two characters of one name.
local function HolderLines(tt, holders, all, why, notes, now)
    local list = {}
    for _, h in ipairs(holders) do list[#list + 1] = h end
    -- By name unless the player chose by count (`tooltipSort`): then whoever
    -- holds the most first, ties by name.
    local byCount = AltStable.TooltipSort() == "count"
    local function n(h) return (h.bags or 0) + (h.bank or 0) + (h.mail or 0) + (h.ah or 0) end
    table.sort(list, function(a, b)
        if byCount and n(a) ~= n(b) then return n(a) > n(b) end
        return (a.name or "") < (b.name or "")
    end)
    for _, h in ipairs(list) do
        NoteFreshness(h, notes, now)
        local cc = (h.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[h.class]) or { r = .9, g = .9, b = .9 }
        local nm = ClassIconMarkup(h.class) .. (h.name or "?")
        if h.realm and DupName(all, h.name) then nm = nm .. "-" .. h.realm end
        if why and why[h] and why[h] ~= "" then nm = nm .. " |cff888888(" .. why[h] .. ")|r" end
        local parts = {}
        if (h.bags or 0) > 0 then parts[#parts + 1] = h.bags .. BAG_ICON end
        if (h.bank or 0) > 0 then parts[#parts + 1] = h.bank .. BANK_ICON end
        if (h.mail or 0) > 0 then parts[#parts + 1] = h.mail .. MAIL_ICON end
        if (h.ah or 0) > 0 then parts[#parts + 1] = h.ah .. AH_ICON end
        -- Bagnon-style right cell: single location shows just "N[icon]"; a split
        -- shows the per-character total then the breakdown, e.g. "63=17[bag]+46[bank]".
        local right = parts[1] or ""
        if #parts > 1 then
            right = n(h) .. "=" .. table.concat(parts, "+")
        end
        tt:AddDoubleLine(nm, right, cc.r, cc.g, cc.b, 1, 1, 1)
    end
end

local function Header(tt, label, n)
    tt:AddDoubleLine(label, tostring(n), 1, 0.82, 0, 1, 1, 1)
end

-- The counts block AltStable adds to an item tooltip, for the real tooltips
-- (Warband) and the Options preview alike. `split` from SplitItemHolders, with
-- `scope` (TooltipScope) added; nil is One list (a Warband cell's, #579).
-- `now`: time(), unless given.
--   One list, or nobody apart:  Total: N, then everyone
--   Separate groups:            the matching ones under what they share, the
--                               others under their header, then the Total
--   Summarize:                  Total: N, the matching ones, then one grey
--                               line for the others ("+39 on Horde characters")
function AltStable.AppendItemCounts(tt, total, holders, split, now)
    if not total or total <= 0 or not holders or #holders == 0 then return end
    now = now or time()
    -- `holders.mailMore`: said of a holder the list leaves out (a Warband tab
    -- limited to the mail, #749).
    local notes = { mailMore = holders.mailMore }
    local apart = split and split.awayTotal > 0 and split.scope ~= "all"
    tt:AddLine(" ")
    if apart and split.scope == "side" then
        Header(tt, "Total:", total)
        HolderLines(tt, split.side, holders, nil, notes, now)
        tt:AddLine(split.awaySummary, .55, .55, .55)
        -- The summarized count is theirs too, so are its warnings (#404 review).
        for _, h in ipairs(split.away) do NoteFreshness(h, notes, now) end
    elseif apart then
        if split.sideTotal > 0 then
            Header(tt, split.sideLabel, split.sideTotal)
            HolderLines(tt, split.side, holders, nil, notes, now)
        end
        Header(tt, split.awayLabel, split.awayTotal)
        HolderLines(tt, split.away, holders, split.why, notes, now)
        Header(tt, "Total", total)
    else
        Header(tt, "Total:", total)
        HolderLines(tt, holders, holders, nil, notes, now)
    end
    if notes.stale then tt:AddLine("Bank data may be out of date", .55, .55, .55) end
    if notes.mailStale then tt:AddLine("Mail data may be out of date", .55, .55, .55) end
    if notes.mailMore then tt:AddLine("Some mail not read yet: a mailbox shows 100 at a time", .55, .55, .55) end
    if notes.ahStale then tt:AddLine("Auction data may be out of date", .55, .55, .55) end
    tt:Show()
end

-- The whole block for one set of holders, as the settings ask.
--
-- "Show only this ruleset's characters" (#680): another ruleset's holders are
-- left out before anything is grouped or summed, so neither their lines nor
-- their count shows. The other options (#403) then sort out the rest. Not in
-- the Options preview (`db` given): its sample is made up, the player isn't
-- in it, and it is there to show those options' layouts.
function AltStable.AppendItemCountsFor(tt, total, holders, playerGuid, db, now)
    if db == nil and AltStable.ShownRuleset and AltStable.ShownRuleset() then
        local src = type(AltStableDB) == "table" and AltStableDB or {}
        local kept, sum = {}, 0
        for _, h in ipairs(holders or {}) do
            if not AltStable.IsCharacterOnOtherRuleset(h.guid, src[h.guid] or h) then
                kept[#kept + 1] = h
                sum = sum + (h.bags or 0) + (h.bank or 0) + (h.mail or 0) + (h.ah or 0)
            end
        end
        if #kept < #(holders or {}) then holders, total = kept, sum end
    end
    local split = AltStable.SplitItemHolders(holders, playerGuid, db)
    split.scope = AltStable.TooltipScope()
    AltStable.AppendItemCounts(tt, total, holders, split, now)
end

-- Items whose tooltips get no character counts at all (#403), e.g. the
-- Hearthstone every character carries: `tooltipIgnore` = { [itemID] = true },
-- per account, not synced. Only the counts added to tooltips everywhere: the
-- Warband tab's own cells still show who holds what.
function AltStable.TooltipIgnored(itemID)
    local t = AltStableConfig and AltStableConfig.tooltipIgnore
    return type(t) == "table" and itemID ~= nil and t[tonumber(itemID)] == true
end

-- Adds (on) or removes an item; through the config seam like every write.
function AltStable.SetTooltipIgnored(itemID, on)
    itemID = tonumber(itemID)
    if not itemID then return false end
    local t = {}
    for id, v in pairs((AltStableConfig and AltStableConfig.tooltipIgnore) or {}) do
        if v == true then t[id] = true end
    end
    t[itemID] = on and true or nil
    AltStable.SetConfigValue("tooltipIgnore", t)
    return true
end

-- The ignored item IDs, sorted.
function AltStable.TooltipIgnoredList()
    local out = {}
    for id, v in pairs((AltStableConfig and AltStableConfig.tooltipIgnore) or {}) do
        if v == true and tonumber(id) then out[#out + 1] = tonumber(id) end
    end
    table.sort(out)
    return out
end

-- An item from a slash argument: a link (shift-clicked into chat) or an ID.
function AltStable.ItemIDFromArg(arg)
    if not arg then return nil end
    return tonumber(arg:match("item:(%d+)") or arg:match("^%s*(%d+)%s*$"))
end

local _seam = {
    ReplyDelay          = ReplyDelay,
    ComputeChecksum     = ComputeChecksum,
    SerializeChar       = SerializeChar,
    CleanupDB           = CleanupDB,
    DispatchPluginPayloads = DispatchPluginPayloads,
    PurgeRetiredFields  = PurgeRetiredFields,
    RETIRED_FIELDS      = RETIRED_FIELDS,
    DeserializeChar     = DeserializeChar,
    SerializeFullDB     = SerializeFullDB,
    DeserializeFullDB   = DeserializeFullDB,
    ChunkAndSendPayload = ChunkAndSendPayload,
    RequestCharacters   = RequestCharacters,
    RequestResync       = RequestResync,
    WatermarkCeiling    = WatermarkCeiling,
    ReceiveCharacter    = ReceiveCharacter,
    SendFullDatabase    = SendFullDatabase,
    QueueWire           = QueueWire,
    SyncScopeEpoch      = ScopeGeneration,
    GetPeerWatermark    = GetPeerWatermark,
    ScanSavedInstances  = ScanSavedInstances,
    ScanMail            = ScanMail,
    CheckMailAlerts     = CheckMailAlerts,
    WatchSyncPeer       = WatchSyncPeer,
    CheckSyncWatch      = CheckSyncWatch,
    NoteSyncActivity    = NoteSyncActivity,
    ClearSyncWatch      = ClearSyncWatch,
    PeerShort           = PeerShort,
    GetSyncTargets      = GetSyncTargets,
    CHAR_SEP            = CHAR_SEP,
    MAX_CHUNK           = MAX_CHUNK,
    PROTOCOL_VERSION    = PROTOCOL_VERSION,
    PREFIX             = PREFIX,
    MSG_CHUNK_V        = MSG_CHUNK_V,
    MSG_DONE_V         = MSG_DONE_V,
    MSG_REQUEST_V      = MSG_REQUEST_V,
    LibSync            = LibSync,
    Provenance         = Provenance,
    CommandVersion     = CommandVersion,
    CHUNK_VERSION      = CHUNK_VERSION,
    frame              = frame,   -- drive CHAT_MSG_ADDON in receive-side tests
    CoreFrame          = frame,   -- the same, under a name SheetUI does not reuse for the sheet
    ResetSyncState     = ResetSyncState,
    RecoverMissedPulls = RecoverMissedPulls,                  -- #449
    BufferedStreams    = function() local n = 0; for _ in pairs(incomingBuffers) do n = n + 1 end; return n end,
}

AltStable._test = AltStable._test or {}
for k, v in pairs(_seam) do AltStable._test[k] = v end
