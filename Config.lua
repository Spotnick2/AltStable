------------------------------------------------------------
-- AltStable Config
-- Owns the SavedVariable defaults and exposes the public config API
-- (whitelist mutation, defaults init). The standalone config popup
-- has been removed — all settings now live in the in-window Options
-- section (open via /alts config or the minimap right-click).
--
-- Settings:
--   syncMode   : "guild" | "whisper"
--   whitelist  : { "Name-Realm", ... }  (used in whisper mode)
--   accountNumber : number
------------------------------------------------------------

AltStable      = AltStable or {}
AltStableConfig = AltStableConfig or {}

local CAMERA_PRESENTATION_DEFAULTS_VERSION = 10

------------------------------------------------------------
-- The single write path for AltStableConfig
--
-- AltStableConfig is a SavedVariable, so the client writes it at logout and
-- there is normally nothing to save by hand. Through 1.60.1.69977 it was
-- written and never read back (#23); 1.60.1.70009 fixed that, for this store
-- and for per-character SavedVariables both - measured across a real exit, not
-- a /reload.
--
-- Addon CVars are a separate question and were NOT re-measured on 70009: they
-- were dead across a real exit through 69977, and the SavedVariables fix does
-- not imply anything about them. (#25 used to be cited here as a second case of
-- a CVar write going nowhere. It is not one - the camera did read the value,
-- and another setting undid it - so this rests on the 69977 measurement alone.)
--
-- Every mutation goes through here regardless, so that whatever the fix needs
-- - a migration, a validation pass, a different store - lands in one place
-- instead of in each checkbox handler. OnConfigChanged is empty on purpose.
--
-- The contract, enforced by a source scan in tests/test_scanner.lua:
--
--   * outside this file, assigning a value goes through SetConfigValue;
--   * an in-place edit of a nested table (plugins[k], minimapButton.angle,
--     toastProfessions[p]) is followed by OnConfigChanged(key);
--   * the one exception is an idempotent initialiser, `X = X or {}`.
--
-- This file owns the table and writes its defaults directly. Writes through a
-- local alias (Toasts' toastsShown set) are invisible to the scan and report
-- by hand. OnConfigChanged fires during a minimap drag, once per frame - so
-- whatever fills it later must be cheap, or debounce.
------------------------------------------------------------

function AltStable.OnConfigChanged(key)
end

-- Settings that decide WHICH characters we send. Changing one makes characters
-- newly eligible whose lastUpdate sits below every peer's watermark for us, so
-- they would be filtered out of every delta the peers ask for. Core answers the
-- next request from each peer in full (see OnSyncScopeChanged). Detected here
-- because this is the one path every writer uses: the Options checkbox, the
-- account box and /alts account.
local SYNC_SCOPE_KEYS = { sendAllAccounts = true, accountNumber = true }

-- Stamps a synced setting's group when the player changes it (see "Syncing
-- settings" below, where it is defined).
local NotePrefChange

function AltStable.SetConfigValue(key, value)
    AltStableConfig = AltStableConfig or {}
    local previous = AltStableConfig[key]
    AltStableConfig[key] = value
    AltStable.OnConfigChanged(key)
    if NotePrefChange then NotePrefChange(key, previous, value) end
    -- tostring: accountNumber is a number from the Options box and /alts account
    -- but a string from EnsureDefaults (and older saved configs), so re-entering the same
    -- "1" must not count as a change.
    if SYNC_SCOPE_KEYS[key] and tostring(previous) ~= tostring(value)
       and AltStable.OnSyncScopeChanged then
        AltStable.OnSyncScopeChanged()
    end
end

------------------------------------------------------------
-- Defaults
------------------------------------------------------------

-- The Bags and Hearthstone checkboxes (#346, #371) became hidden columns
-- (#378). Moved as they are, not through SetConfigValue: an upgrade is not
-- the player's edit, so it gets no new stamp. It keeps the old one: the
-- sheet group's stamp is when those choices were last made, so two accounts
-- upgrading from the same synced choices keep the newer one, a choice to show
-- both included (Codex review of #494). Without a sheet stamp, GroupStamp
-- counts a non-empty set as the oldest choice.
local LEGACY_COLUMNS = { sheetBagsColumn = "summary.bags_free", sheetHearthColumn = "summary.bind" }
local function MigrateColumnOptions()
    local moved = false
    for key, col in pairs(LEGACY_COLUMNS) do
        if AltStableConfig[key] ~= nil then
            moved = true
            if type(AltStableConfig.sheetHiddenColumns) ~= "table" then
                AltStableConfig.sheetHiddenColumns = {}
            end
            if AltStableConfig[key] == false then
                AltStableConfig.sheetHiddenColumns[col] = true
            end
            AltStableConfig[key] = nil
        end
    end
    local stamps = AltStableConfig.prefsStamps
    local sheet = type(stamps) == "table" and tonumber(stamps.sheet)
    if moved and sheet and sheet > 0 and not tonumber(stamps.columns) then
        stamps.columns = sheet
    end
end

local function EnsureDefaults()
    MigrateColumnOptions()
    AltStableConfig.syncMode      = AltStableConfig.syncMode      or "whisper"
    AltStableConfig.whitelist     = AltStableConfig.whitelist     or {}
    -- #58: your other accounts sync through Battle.net unless switched off.
    if AltStableConfig.bnetSync == nil then AltStableConfig.bnetSync = true end
    AltStableConfig.syncAuth      = AltStableConfig.syncAuth      or {}   -- #61: answers, by peer key
    AltStableConfig.accountNumber = AltStableConfig.accountNumber or ""
    if AltStableConfig.sendAllAccounts == nil then
        AltStableConfig.sendAllAccounts = false
    end
    -- The Warband tab's view (#153). Its tabs (warbandTabs) are seeded by the
    -- plugin, which owns their defaults, the first time it draws.
    if AltStableConfig.warbandView == nil then AltStableConfig.warbandView = "single" end
    if AltStableConfig.warbandScope == nil then AltStableConfig.warbandScope = "warband" end
    if AltStableConfig.warbandRuleset == nil then AltStableConfig.warbandRuleset = "current" end
    if AltStableConfig.warbandFaction == nil then AltStableConfig.warbandFaction = "current" end   -- #461
    if AltStableConfig.warbandTab == nil then AltStableConfig.warbandTab = 1 end
    -- Pets in the Roster scene (#75): an option, off unless asked for.
    if AltStableConfig.rosterPets == nil then
        AltStableConfig.rosterPets = false
    end
    -- rosterEnchants (#94, the enchant words beside the paper doll's slots) is
    -- no longer read: a mark in the slot's corner replaced them (#534). Kept
    -- in the settings sync's list below, so an older client's line still reads.
    -- Automatic portraits (#124): a toast and a countdown when the look
    -- changes. Off unless asked for.
    if AltStableConfig.portraitAuto == nil then
        AltStableConfig.portraitAuto = false
    end
    -- The main window's glass in the class colour: off unless asked for.
    if AltStableConfig.skinClassTint == nil then
        AltStableConfig.skinClassTint = false
    end
    -- The clean glass look (#230, LibGlass r6): on unless Classic is chosen.
    if AltStableConfig.skinClean == nil then
        AltStableConfig.skinClean = true
    end
    if AltStableConfig.toastsEnabled == nil then
        AltStableConfig.toastsEnabled = true
    end
    if AltStableConfig.mailAlertsEnabled == nil then
        AltStableConfig.mailAlertsEnabled = true
    end
    if not AltStableConfig.toastProfessions then
        AltStableConfig.toastProfessions = {
            Tailoring     = true,
            Alchemy       = true,
        }
    end
    AltStableConfig.toastProfessions.Jewelcrafting = nil   -- not a Vanilla profession (#8)
    -- On-demand plugins (LoadOnDemand addons AltStable loads at login when
    -- enabled here). Default both on so existing users keep both tabs.
    if not AltStableConfig.plugins then
        AltStableConfig.plugins = { professions = true, roster = true, instances = true, warband = true }
    end
    -- Delta-sync watermarks: per peer, the lastUpdate we ask it to send changes
    -- since - the newest stamp received, capped a few minutes below the peer's
    -- own clock (see WatermarkCeiling in Core.lua). Keyed by short name. A peer
    -- that sends no clock has none, and gets full replies.
    --
    -- syncScopeGeneration / peerScopeGeneration: bumped when a setting widens
    -- which characters we send; each peer's next request is answered in full
    -- once per generation (see OnSyncScopeChanged in Core.lua).
    AltStableConfig.peerScopeGeneration = AltStableConfig.peerScopeGeneration or {}
    if not AltStableConfig.peerWatermarks then
        AltStableConfig.peerWatermarks = {}
    end
    -- Retired with the BiS column (#8): nothing reads it any more.
    AltStableConfig.bisTier = nil
    -- Retired with the legacy Battle.net channel (#206). Kept on disk through
    -- v0.12-v0.14 so a downgrade still read them; the library's store
    -- (accountSync) holds the household key now.
    AltStableConfig.bnetKey = nil
    AltStableConfig.bnetTrusted = nil
    AltStableConfig.bnetSelfProject = nil
    AltStableConfig.bnetSelfRegion = nil

    -- Characters hidden from the sheet, keyed by GUID: names are not unique on
    -- Forever (every character has a surname, and two can share a first name).
    --
    -- Per ACCOUNT, deliberately. This lives in AltStableConfig, which is not
    -- synced, so hiding an alt here leaves it visible on the other account. It
    -- is a display preference, not character data - and the record keeps
    -- syncing either way, so unhiding shows current data rather than starting a
    -- re-sync (which would also disturb the delta watermarks).
    -- Same shape as hiddenCharacters, which means the same default. A direct
    -- index - which the #69 menu will want - errors on a fresh profile without
    -- it, and "deliberately the same shape" has to include this.
    if AltStableConfig.favouriteCharacters == nil then
        AltStableConfig.favouriteCharacters = {}
    end
    AltStableConfig.hiddenCharacters = AltStableConfig.hiddenCharacters or {}

    -- Show hidden characters in the SHEET, dimmed, so they can be unhidden from
    -- where they were hidden (#69). Off by default, because on means the sheet
    -- is showing you rows you told it not to.
    --
    -- Named for the sheet on purpose. It is a management view; the Roster's
    -- 3D camp is a showcase and never shows a hidden character whatever this
    -- says. A name like "showHidden" would have invited exactly that.
    -- Additive, absence means off: a profile written before this existed reads
    -- back unchanged.
    if AltStableConfig.sheetShowHidden == nil then
        AltStableConfig.sheetShowHidden = false
    end

    -- Only the characters on the ruleset being played (#680): off unless
    -- turned on. Additive; absence reads as off (AltStable.ShownRuleset).
    if AltStableConfig.showRulesetOnly == nil then
        AltStableConfig.showRulesetOnly = false
    end

    -- Retired with the gem audit. Sockets, gems and meta-gems were introduced in
    -- TBC and do not exist here, so the quality threshold this configured is
    -- meaningless on this client - it is an enchant audit now, and enchants need
    -- no quality threshold: a slot either has one or it does not.
    --
    -- Actively cleared rather than merely no longer defaulted. It has been
    -- written to real profiles on disk, and a key nothing reads is a key the
    -- next reader has to work out the meaning of. Same treatment bisTier got.
    AltStableConfig.minGemQuality = nil

    -- auditMinLevel is NOT retired with it, which is the distinction the first
    -- pass at this got wrong: it was cleared alongside minGemQuality on the
    -- argument that enchants need no threshold, but that argument is about
    -- QUALITY. A level gate is a different setting and enchants still want one -
    -- a level 14 alt in quest greens does not need six amber rows about gear it
    -- will replace this afternoon.
    --
    -- Nor is it hardcoded, which is what replaced it: a floor at the level cap
    -- silently means "no character is audited until it is finished levelling",
    -- and deciding that for the player while deleting the setting they had is
    -- two changes wearing one coat. The default IS the cap; the key is honoured
    -- when it is there.
    if AltStableConfig.auditMinLevel == nil then
        AltStableConfig.auditMinLevel =
            (AltStable.API and AltStable.API.LevelCap and AltStable.API.LevelCap()) or 60
    end

    -- Appearance defaults
    --
    -- `skin` is which MATERIAL the window is made of (#97); `theme` is the
    -- older and much smaller question of whether the accent is gold or your
    -- class colour. They are deliberately separate: one palette, two
    -- independent choices on top of it.
    --
    -- Not defaulted here on purpose. AltStable.SkinName() resolves it at call
    -- time and falls back, so an absent key means "the current default" rather
    -- than freezing today's default onto every profile on disk - which is what
    -- makes changing the default later a change rather than a migration.
    AltStableConfig.theme = AltStableConfig.theme or "dark"
    if AltStableConfig.scale == nil then
        AltStableConfig.scale = 1.0
    end

    -- World camera presentation defaults (live player only). The target is a
    -- portrait-like composition: the camera swings around to the player's
    -- front, pushes the character left of the sheet, and restores everything
    -- on close.
    if AltStableConfig.enableWorldCameraPresentation == nil then
        AltStableConfig.enableWorldCameraPresentation = true
    end
    if AltStableConfig.worldCameraPresentationDebug == nil then
        AltStableConfig.worldCameraPresentationDebug = false
    end
    if AltStableConfig.worldCameraEnterDuration == nil then
        AltStableConfig.worldCameraEnterDuration = 1.50
    end
    if AltStableConfig.worldCameraExitDuration == nil then
        AltStableConfig.worldCameraExitDuration = 0.45
    end
    -- v10 camera migration: mirror Narcissus Classic's eased 1.5s yaw, but
    -- use the leftward direction that keeps AltStable's composition visible.
    -- Because the yaw speed eases down during the move, the configured degree
    -- value needs to be higher than the apparent final rotation. Visual zoom
    -- is closer, while shoulder placement still uses the old 6.2 reference
    -- because the user's ideal state came from zooming in after placement.
    do
        local version = tonumber(AltStableConfig.worldCameraPresentationDefaultsVersion) or 0
        if version < CAMERA_PRESENTATION_DEFAULTS_VERSION then
            local duration = tonumber(AltStableConfig.worldCameraEnterDuration)
            if not duration or duration < 1.0 or math.abs(duration - 0.60) < 0.01 then
                AltStableConfig.worldCameraEnterDuration = 1.50
            end

            AltStableConfig.worldCameraZoomPreset = 2.2
            AltStableConfig.worldCameraShoulderZoomReference = 6.2
            AltStableConfig.worldCameraMountedZoomPreset = 8.0
            AltStableConfig.worldCameraMountedShoulderOffset = 8.0
            AltStableConfig.worldCameraForceMountedPresentation = false
            AltStableConfig.worldCameraYawDegrees = 430
            AltStableConfig.worldCameraYawOffset = -0.22
            AltStableConfig.worldCameraShoulderMult = 1.0

            AltStableConfig.worldCameraContinuousOrbit = true
            AltStableConfig.worldCameraPresentationDefaultsVersion = CAMERA_PRESENTATION_DEFAULTS_VERSION
        end
    end
    if AltStableConfig.worldCameraZoomPreset == nil then
        AltStableConfig.worldCameraZoomPreset = 2.2
    end
    if AltStableConfig.worldCameraShoulderZoomReference == nil then
        AltStableConfig.worldCameraShoulderZoomReference = 6.2
    end
    if AltStableConfig.worldCameraMountedZoomPreset == nil then
        AltStableConfig.worldCameraMountedZoomPreset = 8.0
    end
    if AltStableConfig.worldCameraMountedShoulderOffset == nil then
        AltStableConfig.worldCameraMountedShoulderOffset = 8.0
    end
    if AltStableConfig.worldCameraForceMountedPresentation == nil then
        AltStableConfig.worldCameraForceMountedPresentation = false
    end
    if AltStableConfig.worldCameraYawOffset == nil then
        AltStableConfig.worldCameraYawOffset = -0.22
    end
    if AltStableConfig.worldCameraYawDegrees == nil then
        AltStableConfig.worldCameraYawDegrees = 430
    end
    if AltStableConfig.worldCameraSavedViewSlot == nil then
        AltStableConfig.worldCameraSavedViewSlot = 5
    end
    -- Lateral character placement: multiplier applied on top of Narcissus's
    -- per-race shoulder offset formula (zoom * factor1 + factor2). Higher
    -- pushes the character further LEFT on screen, making more room for
    -- the AltStable window on the right. 1.0 = Narcissus default.
    if AltStableConfig.worldCameraShoulderMult == nil then
        AltStableConfig.worldCameraShoulderMult = 1.0
    end
    -- Continuous slow orbit follows Narcissus's default camera presentation:
    -- after the entry yaw, the world keeps turning slowly around the player.
    if AltStableConfig.worldCameraContinuousOrbit == nil then
        AltStableConfig.worldCameraContinuousOrbit = true
    end
    if AltStableConfig.worldCameraOrbitSpeed == nil then
        -- Matches Narcissus's ZoomFactor.toSpeed; slow enough to be ambient,
        -- fast enough to be visible. Tweak with /run AltStableConfig.worldCameraOrbitSpeed = N
        AltStableConfig.worldCameraOrbitSpeed = 0.005
    end
    if AltStableConfig.enableWorldCameraSalute == nil then
        AltStableConfig.enableWorldCameraSalute = false
    end
    -- The world's name text (players, pets, NPCs) off while presenting
    -- (LibShowcase's hideWorldNames): it read through the window's tables
    -- (owner, 2026-12-18). Put back as it was when the showcase ends.
    if AltStableConfig.hideWorldNamesOnPresentation == nil then
        AltStableConfig.hideWorldNamesOnPresentation = true
    end

    -- Open-window UX defaults
    if AltStableConfig.enableOpenAnimation == nil then
        AltStableConfig.enableOpenAnimation = true
    end
    if AltStableConfig.rememberWindowPosition == nil then
        AltStableConfig.rememberWindowPosition = true
    end
    -- Each sheet tab's sort survives a logout (#160), in sheetSort. Off: every
    -- tab starts on level, highest first, at login, and keeps its own sort only
    -- for the session.
    if AltStableConfig.rememberSortOrder == nil then
        AltStableConfig.rememberSortOrder = true
    end
    -- The sheet's realm groups. Off: one list across every realm, sorted as a
    -- whole.
    if AltStableConfig.sheetGroupByRealm == nil then
        AltStableConfig.sheetGroupByRealm = true
    end
    -- And by faction: off unless turned on. With both, one group per realm
    -- and faction.
    if AltStableConfig.sheetGroupByFaction == nil then
        AltStableConfig.sheetGroupByFaction = false
    end
    if AltStableConfig.sidebarCompact == nil then
        AltStableConfig.sidebarCompact = false
    end
    -- The sidebar's tabs in groups (#633): on unless turned off (the owner,
    -- 2026-12-07: the default, with the old list one tick away on the
    -- Appearance page, which the release notes say); each group open unless
    -- closed. A player who unticked it keeps the flat list (false is saved).
    if AltStableConfig.sidebarGrouped == nil then
        AltStableConfig.sidebarGrouped = true
    end
    if type(AltStableConfig.sidebarGroupClosed) ~= "table" then
        AltStableConfig.sidebarGroupClosed = {}
    end

    -- Minimap button (LibDBIcon-free; angle-around-minimap persistence)
    AltStableConfig.minimapButton = AltStableConfig.minimapButton or {}
    if AltStableConfig.minimapButton.hide == nil then
        AltStableConfig.minimapButton.hide = false
    end
    if AltStableConfig.minimapButton.angle == nil then
        AltStableConfig.minimapButton.angle = 200 -- lower-left default
    end
end

------------------------------------------------------------
-- Helpers
------------------------------------------------------------

local function IsWhitelisted(name)
    for _, n in ipairs(AltStableConfig.whitelist) do
        if n:lower() == name:lower() then return true end
    end
    return false
end

-- The whitelist is mutated in place rather than assigned, so it cannot go
-- through SetConfigValue - but it reports through the same hook.
local function AddToWhitelist(name)
    if name == "" or IsWhitelisted(name) then return false end
    table.insert(AltStableConfig.whitelist, name)
    AltStable.OnConfigChanged("whitelist")
    -- Options may be open: `/alts whitelist` adds through here too (#158 review).
    if AltStable.RefreshOptionsWhitelist then AltStable.RefreshOptionsWhitelist() end
    return true
end

local function RemoveFromWhitelist(name)
    for i, n in ipairs(AltStableConfig.whitelist) do
        if n:lower() == name:lower() then
            table.remove(AltStableConfig.whitelist, i)
            AltStable.OnConfigChanged("whitelist")
            if AltStable.RefreshOptionsWhitelist then AltStable.RefreshOptionsWhitelist() end
            return true
        end
    end
    return false
end

-- Expose so Core.lua can call these
AltStable.IsWhitelisted    = IsWhitelisted
AltStable.AddToWhitelist   = AddToWhitelist
AltStable.RemoveFromWhitelist = RemoveFromWhitelist
AltStable.EnsureConfigDefaults = EnsureDefaults


------------------------------------------------------------
-- Backwards-compat: the standalone config popup has been replaced by
-- the in-window Options section (sidebar -> Options). Keep the public
-- API surface so /alts config and the minimap right-click still work.
-- AltStable.OpenConfig() now opens the AltStable sheet on the Options
-- section directly, instead of building its own popup.
------------------------------------------------------------

------------------------------------------------------------
-- Hidden characters
--
-- Through the config seam like every other setting write, so one place still
-- owns persistence and the change notification.
------------------------------------------------------------

------------------------------------------------------------
-- Forgotten characters (#65)
--
-- A record deleted locally comes straight back: a peer still holds it and
-- re-sends it on the next sync. So forgetting has to be remembered.
--
-- PER ACCOUNT, and deliberately not on the wire. Each account forgets
-- independently, which needs no protocol change and is the honest model given
-- the config is per account anyway - account A deciding that a character is
-- gone is not evidence for account B, which may still be playing it.
--
-- Each entry is { at = <when a peer last offered it>, name = <what it was
-- called>, forgottenAt = <when the player forgot it> }.
--
-- A tombstone is not forever, though: a character played SINCE it was
-- forgotten is not gone, whatever this account once decided. Without that rule
-- a forget left on one account silently ate a living character's every sync
-- there - its portrait included - and logging in on it changed nothing,
-- because the refusal only refreshed the tombstone. See CameBackSince.
--
-- `at` is deliberately not "when it was forgotten". That is what lets the list
-- expire safely: a tombstone has to outlive every peer that still remembers the
-- character, and nothing else knows how long that is. While anyone keeps
-- offering it the stamp keeps moving and the tombstone stays; once they have
-- all forgotten too, it ages out and the list stops growing on an account that
-- reorganises alts often.
--
-- `name` is kept only so the player can read the list and undo by name. The
-- record itself is gone, so without it a mistake could only be undone by
-- copying a GUID out of a chat line.
------------------------------------------------------------

-- Bounded by COUNT, not by age.
--
-- The first version expired a tombstone after a month with nobody offering the
-- record, on the theory that the stamp would keep moving while any peer still
-- held the character. It does not: a dead character's lastUpdate is frozen, so
-- it never passes a delta's filter and rides only FULL replies. In the normal
-- login-delta steady state the stamp never moves at all, the tombstone drops on
-- day 31, and the next full sync - a /alts cleanup, a scope change, or the
-- Warband plugin resetting watermarks at login when it has no inventory -
-- brings the character straight back.
--
-- A count cap gets what the issue actually asked for ("so the list does not
-- grow without bound on an account that reorganises alts often") without a
-- clock that can resurrect a character. An entry is a guid, a name and a
-- number; two hundred of them is nothing, and nobody deletes two hundred
-- characters. When the cap is passed the OLDEST go, which is why the stamp is
-- still refreshed when a peer offers the record: a tombstone anyone is still
-- arguing about should be the last to be evicted.
local TOMBSTONE_CAP = 200

function AltStable.IsCharacterForgotten(guid)
    if not guid then return false end
    local gone = AltStableConfig and AltStableConfig.forgottenCharacters
    return (gone and gone[guid]) and true or false
end

-- When the player forgot it. A tombstone written before forgottenAt existed has
-- only `at`, and `at` moves every time a peer offers the record back - read
-- live, the forget would keep sliding forward past every login and nothing
-- would ever come back. So it is read from `at` once, and RefreshForgotten
-- freezes it there. Since `at` is at least the forget itself, the frozen value
-- errs late: a character played since then returns on its next login.
local function ForgottenAt(e)
    if type(e) ~= "table" then return 0 end
    return tonumber(e.forgottenAt) or tonumber(e.at) or 0
end

-- The player forgot it, now or at `when`: a fresh tombstone. An existing name
-- is never overwritten with nothing - the player is not always naming it.
--
-- `seen` is the lastUpdate of the record being forgotten, and the forget counts
-- from no earlier than it. That stamp is the owner's clock, not ours: with the
-- owner's running ahead it can be later than our time(), and the very record
-- the player just deleted, offered back unchanged, would look played since and
-- undo the forget - every time it was repeated (#226 review).
function AltStable.MarkCharacterForgotten(guid, when, name, seen)
    if not guid then return false end
    AltStableConfig = AltStableConfig or {}
    local current = AltStableConfig.forgottenCharacters or {}
    local copy = {}
    for k, v in pairs(current) do copy[k] = v end
    local prev = current[guid]
    local stamp = tonumber(when) or time()
    copy[guid] = {
        at          = stamp,
        forgottenAt = math.max(stamp, tonumber(seen) or 0),
        name        = name or (type(prev) == "table" and prev.name) or nil,
    }
    AltStable.SetConfigValue("forgottenCharacters", copy)
    -- Its portrait captures too (#343): the player's forget and one received
    -- by sync both come through here, the latter even with no record left.
    if AltStable.DropPortraitRecords then AltStable.DropPortraitRecords(guid) end
    -- And any plugin data still waited for from a peer (#449).
    if AltStable.DropMissedPulls then AltStable.DropMissedPulls(guid) end
    -- Forgotten again: the newer decision is this one.
    if (AltStableConfig.unforgottenCharacters or {})[guid] then
        local back = {}
        for k, v in pairs(AltStableConfig.unforgottenCharacters) do back[k] = v end
        back[guid] = nil
        AltStable.SetConfigValue("unforgottenCharacters", back)
    end
    return true
end

-- A peer offered the record back: move `at`, keep everything else. The peer's
-- copy is not the authority on what the player called it, nor on when they
-- forgot it.
function AltStable.RefreshForgotten(guid, when)
    local prev = guid and ((AltStableConfig or {}).forgottenCharacters or {})[guid]
    if not prev then return false end
    local copy = {}
    for k, v in pairs(AltStableConfig.forgottenCharacters) do copy[k] = v end
    copy[guid] = {
        at          = tonumber(when) or time(),
        forgottenAt = ForgottenAt(prev),
        name        = type(prev) == "table" and prev.name or nil,
    }
    AltStable.SetConfigValue("forgottenCharacters", copy)
    return true
end

-- Has this forgotten character been played since it was forgotten? `lastUpdate`
-- only moves on the client logged in on the character (a received record never
-- touches it - see the Professions plugin's deserializer), so a newer one means
-- somebody logged in on it after the forget: it is not gone.
--
-- Two machines' clocks meet here - the owner's lastUpdate, this account's
-- forget. The forget counts from no earlier than the record it deleted, so a
-- skewed clock cannot undo it with that record. It can with a newer copy this
-- account never held (played, deleted and forgotten before it arrived): that
-- comes back once, and forgetting it again counts from it, for good - a deleted
-- character's lastUpdate never moves again.
function AltStable.CameBackSince(guid, lastUpdate)
    local e = guid and ((AltStableConfig or {}).forgottenCharacters or {})[guid]
    if not e then return false end
    return (tonumber(lastUpdate) or 0) > ForgottenAt(e)
end

-- The GUID we hold for a forgotten character of this name.
--
-- Same rule as ResolveCharacter, and for the same reason: returning the first
-- match let /alts unforget Karvel lift an arbitrary one of two tombstones,
-- letting that character back on the next sync while the one the player meant
-- stayed suppressed. Undo has to be as precise as the thing it undoes.
--
-- Returns guid, name - or nil, message when it cannot tell which.
function AltStable.ForgottenGuidFor(name)
    if not name or name == "" then return nil, "usage: a character name" end
    local want = name:lower()

    local full, partial = {}, {}
    for guid, e in pairs((AltStableConfig or {}).forgottenCharacters or {}) do
        local held = type(e) == "table" and e.name
        if held then
            local n = held:lower()
            if n == want then
                full[#full + 1] = { guid = guid, name = held }
            elseif n:match("^(%S+)") == want then
                partial[#partial + 1] = { guid = guid, name = held }
            end
        end
    end

    local function ambiguous(list)
        table.sort(list, function(a, b)
            if a.name ~= b.name then return a.name < b.name end
            return a.guid < b.guid
        end)
        local shown = {}
        for _, e in ipairs(list) do
            -- The GUID, because two tombstones can hold the same name and the
            -- records they came from are gone - there is no realm left to show.
            shown[#shown + 1] = e.name .. " (" .. e.guid .. ")"
        end
        return nil, "|cffff8800" .. name .. " is ambiguous|r - " .. table.concat(shown, ", ")
            .. ". Use the GUID."
    end

    -- A GUID is always an unambiguous answer, so accept one directly.
    local byGuid = ((AltStableConfig or {}).forgottenCharacters or {})[name]
    if type(byGuid) == "table" then return name, byGuid.name end

    if #full == 1 then return full[1].guid, full[1].name end
    if #full > 1 then return ambiguous(full) end
    if #partial == 1 then return partial[1].guid, partial[1].name end
    if #partial > 1 then return ambiguous(partial) end
    return nil, "|cffff8800Not on the forgotten list:|r " .. name
end

-- An unforget, remembered so the settings sync can tell the other accounts
-- (see "Syncing settings" below). Capped like the tombstones, oldest out.
local function RememberUnforget(guid, at, name)
    local back, all = {}, {}
    for k, v in pairs(AltStableConfig.unforgottenCharacters or {}) do
        if k ~= guid then back[k] = v; all[#all + 1] = k end
    end
    back[guid] = { at = at, name = name }
    all[#all + 1] = guid
    if #all > TOMBSTONE_CAP then
        table.sort(all, function(a, b)
            local x, y = tonumber(back[a].at) or 0, tonumber(back[b].at) or 0
            if x ~= y then return x > y end
            return a < b
        end)
        for i = TOMBSTONE_CAP + 1, #all do back[all[i]] = nil end
    end
    AltStable.SetConfigValue("unforgottenCharacters", back)
end

-- `when` is a synced unforget's own stamp; the player's is now - and never
-- before the forget it undoes, whatever the clocks say, or the forget would
-- read as the newer decision on the next sync.
function AltStable.UnforgetCharacter(guid, when)
    if not guid or not AltStable.IsCharacterForgotten(guid) then return false end
    local copy = {}
    for k, v in pairs(AltStableConfig.forgottenCharacters or {}) do copy[k] = v end
    local e = copy[guid]
    copy[guid] = nil
    AltStable.SetConfigValue("forgottenCharacters", copy)

    RememberUnforget(guid, tonumber(when) or math.max(time(), ForgottenAt(e) + 1),
                     type(e) == "table" and e.name or nil)

    -- Dropping the tombstone is not enough to bring the character back, and
    -- saying it was would be a lie. The record's lastUpdate is frozen at
    -- whenever it was last played, and every peer's watermark for us has long
    -- since passed it - so it fails the delta filter and is never offered
    -- again. Only a full reply carries it, which means asking for one.
    if AltStable.ResetPeerWatermarks then AltStable.ResetPeerWatermarks() end
    return true
end

-- Keep the list under the cap, oldest out first. Returns how many went.
function AltStable.PruneForgotten()
    AltStableConfig = AltStableConfig or {}
    local gone = AltStableConfig.forgottenCharacters
    if not gone then return 0 end

    local all = {}
    for guid, e in pairs(gone) do
        all[#all + 1] = { guid = guid, at = (type(e) == "table" and tonumber(e.at)) or 0 }
    end
    if #all <= TOMBSTONE_CAP then return 0 end

    -- Newest first, then keep the first TOMBSTONE_CAP of them.
    table.sort(all, function(a, b)
        if a.at ~= b.at then return a.at > b.at end
        return a.guid < b.guid     -- deterministic when stamps tie
    end)

    local copy = {}
    for i = 1, TOMBSTONE_CAP do copy[all[i].guid] = gone[all[i].guid] end
    AltStable.SetConfigValue("forgottenCharacters", copy)
    return #all - TOMBSTONE_CAP
end

function AltStable.ForgottenList()
    local out = {}
    for guid, e in pairs((AltStableConfig or {}).forgottenCharacters or {}) do
        out[#out + 1] = {
            guid = guid,
            name = (type(e) == "table" and e.name) or nil,
            lastOffered = (type(e) == "table" and e.at) or nil,
        }
    end
    table.sort(out, function(a, b) return (a.name or a.guid) < (b.name or b.guid) end)
    return out
end

AltStable._TOMBSTONE_CAP = TOMBSTONE_CAP

-- Rulesets
--
-- Forever's realms are its rulesets, and a ruleset can have more than one realm
-- ("Classic Beta PvP" and "Classic Beta PvP 2" are both PvP). The name is all
-- there is to go on. Words, not substrings, so an "rp" inside another word does
-- not make a realm RP. A realm we cannot read is Unknown - never Normal, which
-- would put a character on a ruleset it may not be on.
--
-- RP-PvP is a ruleset of its own (added on live, 2026-11): a realm whose name
-- has both RP and PvP is neither RP nor PvP, and lumping it with either would
-- show the Warband tab items held on realms its characters cannot reach. The
-- name it goes by is not measured yet, so "RP-PvP", "RPPvP", "RP PvP" and
-- "Roleplay PvP" all read as RP-PvP.
--
-- In the core rather than a plugin: the Warband tab filters by it and the
-- Roster's camp list marks each character with it (#170), and either can be
-- loaded without the other.
------------------------------------------------------------

AltStable.RULESETS = { "Normal", "PvP", "RP", "RPPvP", "Hardcore" }

local KNOWN_RULESET = {}
for _, r in ipairs(AltStable.RULESETS) do KNOWN_RULESET[r] = true end

-- `realm` is a realm name, or a character record: its own client's reading of
-- the game's rules (`ruleset`, #412) wins over its realm's name. Since the
-- 2026-11-20 hotfix GetRealmName() returns "" (and GetRealmID() 0) on purpose,
-- so a character first seen after it has no realm to read; older records keep
-- theirs (#408) and still read from it until their next scan stores the rules.
function AltStable.RulesetOf(realm)
    if type(realm) == "table" then
        if KNOWN_RULESET[realm.ruleset] then return realm.ruleset end
        realm = realm.realm
    end
    if type(realm) ~= "string" or not realm:find("%S") then return "Unknown" end
    local words = " " .. (realm:lower():gsub("[^%w]", " ")) .. " "
    if words:find(" hardcore ", 1, true) or words:find(" hc ", 1, true) then return "Hardcore" end
    if words:find(" rppvp ", 1, true) then return "RPPvP" end
    local pvp = words:find("pvp", 1, true) ~= nil
    if words:find(" rp ", 1, true) or words:find(" roleplay ", 1, true) then
        return pvp and "RPPvP" or "RP"
    end
    if pvp then return "PvP" end
    return "Normal"
end

-- The ruleset the game says the logged-in character is on (#412), from its
-- rules: Hardcore, RP and/or PvP, else Normal. nil when this client can't
-- say (no C_GameRules, or a rule name it doesn't know): the names are the
-- ones WoWUIDev uses (2026-11-20), not in the API dump, so each is checked.
local liveRuleset   -- the first reading this session (#435)
function AltStable.LiveRuleset()
    -- The logged-in character's ruleset can't change while it is logged in:
    -- read once (the scan and every Warband rebuild ask). Only a reading is
    -- kept: nil while the rules aren't readable yet at login (#413 review)
    -- would freeze "unknown" for the session.
    if liveRuleset then return liveRuleset end
    liveRuleset = AltStable.ReadLiveRuleset()
    return liveRuleset
end

function AltStable.ReadLiveRuleset()
    local rules = C_GameRules
    local E = Enum and Enum.GameRule
    if not (rules and rules.IsGameRuleActive and E and E.HardcoreRuleset and E.RPRuleset and E.PvPRuleset) then
        return nil
    end
    -- A query that fails, or answers anything but a boolean, says nothing:
    -- reading it as "off" would store Normal over a PvP character's PvP
    -- (#413 review). Any such answer and there is no reading at all.
    local function on(rule)
        local ok, v = pcall(rules.IsGameRuleActive, rule)
        if ok and type(v) == "boolean" then return v end
        return nil
    end
    local hc, rp, pvp = on(E.HardcoreRuleset), on(E.RPRuleset), on(E.PvPRuleset)
    if hc == nil or rp == nil or pvp == nil then return nil end
    if hc then return "Hardcore" end
    if rp and pvp then return "RPPvP" end
    if rp then return "RP" end
    if pvp then return "PvP" end
    return "Normal"
end
-- Test seam: a new session, as far as the ruleset reading goes.
AltStable._test = AltStable._test or {}
AltStable._test.ResetLiveRuleset = function() liveRuleset = nil end

-- Where the player is now: the game's rules, then the realm's name, then -
-- when neither reads - the logged-in character's own record, as the scan kept
-- it (#413 review). "Unknown" only when none of the three says.
function AltStable.CurrentRuleset()
    local r = AltStable.RulesetOf({ ruleset = AltStable.LiveRuleset(), realm = GetRealmName and GetRealmName() })
    if r ~= "Unknown" then return r end
    local guid = UnitGUID and UnitGUID("player")
    local me = guid and AltStableDB and AltStableDB[guid]
    return type(me) == "table" and AltStable.RulesetOf(me) or "Unknown"
end

-- No ruleset art exists in the client (its UI source has the words, not
-- pictures), so a small coloured badge: what kind of realm the character is on.
-- One table for the Roster's camp list (#170) and the sheet's Ruleset column.
-- The third entry is the tooltip's spelled-out name, the fourth the sheet's
-- ruleset group header.
local RULESET_BADGE = {
    Normal   = { "PvE", "|cff8fd18f", "PvE", "Normal" },
    PvP      = { "PvP", "|cffff6b6b", "PvP", "PvP" },
    RP       = { "RP",  "|cffc79bff", "Roleplay", "RP" },
    RPPvP    = { "RP-PvP", "|cffe88ad6", "Roleplay PvP", "RP-PvP" },
    Hardcore = { "HC",  "|cffff9a3c", "Hardcore", "Hardcore" },
}

-- The coloured badge for a realm or a character (RulesetOf), or "" for one we cannot read.
function AltStable.RulesetBadge(realm)
    local b = RULESET_BADGE[AltStable.RulesetOf(realm)]
    return b and (b[2] .. b[1] .. "|r") or ""
end

-- A ruleset group's header (a RulesetOf key): Normal, PvP, RP, RP-PvP,
-- Hardcore, and Unknown for a character with no realm stored.
function AltStable.RulesetGroupName(ruleset)
    local b = RULESET_BADGE[ruleset]
    return b and b[4] or "Unknown"
end

-- The ruleset as a player calls it ("PvE", "Roleplay"), or nil when unknown.
-- A realm or a character, as RulesetOf reads them.
function AltStable.RulesetName(realm)
    local b = RULESET_BADGE[AltStable.RulesetOf(realm)]
    return b and b[3] or nil
end

------------------------------------------------------------
-- Roster camps (#152)
--
-- The Roster scene shows a CAMP: a named group of up to CAMP_SIZE characters
-- in order (order is who stands where), with its own backdrop. Modelled on
-- retail's warband camps. They replace favourites as the scene's cast;
-- favourites order the grid only.
--
--   AltStableConfig.rosterCamps = { { id = 1, name = "Camp 1", backdrop = <scene id>,
--                                      members = { guid, ... } }, ... }   -- in display order
--   AltStableConfig.rosterCamp  = <id of the camp the scene shows>
--
-- Synced to the player's own other accounts (#171, see "Syncing the camps"
-- below): every change the player makes goes through SetCamps, which stamps it.
-- Every write goes through SetCamps, a full copy (the config's copy-on-write
-- rule). A character is in at most ONE camp: adding it elsewhere moves it.
-- nil `rosterCamps` means "never set up"; the Roster seeds the first camp then.
------------------------------------------------------------

-- Four, pets or no pets (owner, in game, #170): a fifth seat appeared and
-- vanished with the pets option, and with it a hint about a seat nobody could
-- see. Retail's camps hold four as well.
local CAMP_SIZE = 4
AltStable.CAMP_SIZE = CAMP_SIZE

function AltStable.GetCamps()
    local camps = AltStableConfig and AltStableConfig.rosterCamps
    return type(camps) == "table" and camps or {}
end

function AltStable.CampsSetUp()
    return type(AltStableConfig and AltStableConfig.rosterCamps) == "table"
end

-- A copy to change: EVERY field of each camp kept, members copied deep. A
-- field this build does not know (a later one's) survives its writes.
local function CopyCamps(camps)
    local out = {}
    for i, c in ipairs(camps) do
        local copy = {}
        for k, v in pairs(c) do copy[k] = v end
        local members = {}
        for j, g in ipairs(c.members or {}) do members[j] = g end
        copy.members = members
        out[i] = copy
    end
    return out
end

-- The camps as they travel in a sync (#171): `id,name,backdrop,guid,...` per
-- camp, `;` between. Names and backdrops are %XX-escaped for the characters
-- the format uses. Also how SetCamps tells a real change from a no-op.
-- `inherit` is the backdrop a camp with none of its own shows (the account's
-- default, which is not synced - see AltStable.DefaultCampBackdrop, in the
-- Roster): sent in
-- its place, so the other account shows the same one rather than its own
-- default, chosen or built in (#172, Codex).
local function Esc(v)
    return (tostring(v or ""):gsub("[%%;,%c]", function(ch) return ("%%%02X"):format(ch:byte()) end))
end
local function CampsWire(camps, inherit)
    local parts = {}
    for _, c in ipairs(camps or {}) do
        local f = { tostring(c.id), Esc(c.name), Esc(c.backdrop or inherit) }
        for _, g in ipairs(c.members or {}) do f[#f + 1] = g end
        parts[#parts + 1] = table.concat(f, ",")
    end
    return table.concat(parts, ";")
end

-- A player's change is stamped with the clock - but never below the stamp it
-- replaces. A list adopted from an account whose clock runs ahead carries ITS
-- time; stamping the next local edit with ours would lose to it, and the edit
-- would be reverted by the next sync (#172 review).
local function NextStamp(current)
    return math.max(time(), (tonumber(current) or 0) + 1)
end

-- Store `camps` (already a copy - every mutator below makes one). `how` says
-- whose change it is (a no-change Apply in the backdrop picker had ended the
-- top-ups, #170 review):
--   nil         the player's, about who is in which camp: ends the first camp's
--               topping-up (SeedCamp)
--   "keepAuto"  the player's, but not about members (a name, a backdrop)
--   "system"    not the player's at all: a top-up, pruning a record that is
--               gone, a synced list arriving
-- A player's change is stamped and offered to the player's other accounts
-- (#171); a system change is neither, so an automatic camp never overrides a
-- chosen one on another account, and a synced list is not sent straight back.
-- Nor is a change to a camp that is still the automatic one (a rename keeps
-- the top-ups going, so it is still not the player's arrangement), nor a
-- "change" that changes nothing (an Apply of the backdrop already there must
-- not make an out-of-date list the newer one - #172 review).
local function SetCamps(camps, how)
    local before = CampsWire(AltStable.GetCamps())
    AltStable.SetConfigValue("rosterCamps", camps)
    if how == nil and AltStableConfig.rosterCampsAuto then
        AltStable.SetConfigValue("rosterCampsAuto", nil)
    end
    if how ~= "system" and not AltStableConfig.rosterCampsAuto and CampsWire(camps) ~= before then
        AltStable.SetConfigValue("rosterCampsStamp", NextStamp(AltStableConfig.rosterCampsStamp))
    end
end

-- A new camp id: from a counter that only goes up, so an id is never reused -
-- a menu or a drag still holding a deleted camp's id must not land in a
-- newer camp that happened to get the same number.
local function NextCampId(camps)
    local n = tonumber(AltStableConfig and AltStableConfig.rosterCampNextId) or 0
    for _, c in ipairs(camps) do
        if (tonumber(c.id) or 0) > n then n = c.id end
    end
    n = n + 1
    AltStable.SetConfigValue("rosterCampNextId", n)
    return n
end

local function FindCamp(camps, id)
    for i, c in ipairs(camps) do
        if c.id == id then return c, i end
    end
end

function AltStable.GetCamp(id)
    return (FindCamp(AltStable.GetCamps(), id))
end

-- The camp the scene shows: the chosen one, else the first.
function AltStable.SelectedCamp()
    local camps = AltStable.GetCamps()
    local want = AltStableConfig and AltStableConfig.rosterCamp
    return (want and FindCamp(camps, want)) or camps[1]
end

function AltStable.SelectCamp(id)
    if not AltStable.GetCamp(id) then return false end
    AltStable.SetConfigValue("rosterCamp", id)
    return true
end

-- The camp a character is in, and its place there.
function AltStable.CampOf(guid)
    if not guid then return nil end
    for _, c in ipairs(AltStable.GetCamps()) do
        for j, g in ipairs(c.members or {}) do
            if g == guid then return c, j end
        end
    end
end

-- The most camps a list may hold (#427): what a sync carries, here and in
-- every older client, which cuts a longer list. So no more are made; a list
-- made longer before this limit is kept as it is, but not synced (see
-- CampSyncLines and ApplyCampSyncLine).
local MAX_CAMPS = 50
AltStable.MAX_CAMPS = MAX_CAMPS
function AltStable.CanCreateCamp()
    return #AltStable.GetCamps() < MAX_CAMPS
end

-- A new camp, last in the list. Returns its id, or nil at the limit (nothing
-- made, no id spent). `members` beyond CAMP_SIZE are dropped, and anyone in
-- another camp leaves it.
function AltStable.CreateCamp(name, members, backdrop)
    if not AltStable.CanCreateCamp() then return nil end
    local camps = CopyCamps(AltStable.GetCamps())
    local nextId = NextCampId(camps)
    local keep, taken = {}, {}
    for _, g in ipairs(members or {}) do
        if #keep < CAMP_SIZE and not taken[g] then keep[#keep + 1] = g; taken[g] = true end
    end
    for _, c in ipairs(camps) do
        for j = #c.members, 1, -1 do
            if taken[c.members[j]] then table.remove(c.members, j) end
        end
    end
    if not name or name == "" then name = "Camp " .. nextId end
    camps[#camps + 1] = { id = nextId, name = name, backdrop = backdrop, members = keep }
    SetCamps(camps)
    return nextId
end

function AltStable.RenameCamp(id, name)
    if not name or name == "" then return false end
    local camps = CopyCamps(AltStable.GetCamps())
    local c = FindCamp(camps, id)
    if not c then return false end
    c.name = name
    SetCamps(camps, "keepAuto")   -- a name is not who is in it: the top-ups go on
    return true
end

-- Deleting the shown camp shows its neighbour. The last camp can go too: the
-- list is then empty, not "never set up", so it is not seeded again.
function AltStable.DeleteCamp(id)
    local camps = CopyCamps(AltStable.GetCamps())
    local _, i = FindCamp(camps, id)
    if not i then return false end
    local shown = AltStable.SelectedCamp()
    table.remove(camps, i)
    SetCamps(camps)
    if shown and shown.id == id then
        local neighbour = camps[i] or camps[i - 1]
        AltStable.SetConfigValue("rosterCamp", neighbour and neighbour.id or nil)
    end
    return true
end

-- Into camp `id`, at `pos` (default: the end). Out of any other camp first. A
-- full camp refuses (false, "full"); a move WITHIN a camp is a reorder.
function AltStable.AddToCamp(guid, id, pos)
    if not guid then return false end
    local camps = CopyCamps(AltStable.GetCamps())
    local target = FindCamp(camps, id)
    if not target then return false end
    local from, at
    for _, c in ipairs(camps) do
        for j, g in ipairs(c.members) do
            if g == guid then from, at = c, j end
        end
    end
    if from ~= target and #target.members >= CAMP_SIZE then return false, "full" end
    if from then table.remove(from.members, at) end
    pos = math.max(1, math.min(tonumber(pos) or (#target.members + 1), #target.members + 1))
    table.insert(target.members, pos, guid)
    SetCamps(camps)
    return true
end

function AltStable.RemoveFromCamp(guid)
    if not guid then return false end
    local camps, found = CopyCamps(AltStable.GetCamps()), false
    for _, c in ipairs(camps) do
        for j = #c.members, 1, -1 do
            if c.members[j] == guid then table.remove(c.members, j); found = true end
        end
    end
    if found then SetCamps(camps) end
    return found
end

-- The first camp, made for the player (#152): the top characters. Marked as
-- made for them, and topped up as more characters arrive (RefreshSeededCamp)
-- until the player changes any camp. A fresh install knows only the character
-- logged in; without this, that one would have stood alone for good.
function AltStable.SeedCamp(members, backdrop)
    local id = AltStable.CreateCamp("Camp 1", members, backdrop)
    AltStable.SetConfigValue("rosterCampsAuto", true)
    -- Not the player's choice, so not stamped: another account's chosen camps
    -- replace this one, and this one never replaces them (#171).
    AltStable.SetConfigValue("rosterCampsStamp", nil)
    AltStable.SelectCamp(id)
    return id
end

function AltStable.CampsAutoSeeded()
    return AltStableConfig and AltStableConfig.rosterCampsAuto == true or false
end

-- The made-for-you camp's members, while it still is one. Writes only on a
-- change, since this runs on every refresh.
function AltStable.RefreshSeededCamp(members)
    if not AltStable.CampsAutoSeeded() then return false end
    local camps = CopyCamps(AltStable.GetCamps())
    local c = camps[1]
    if not c then return false end
    local want = {}
    for i = 1, math.min(#(members or {}), CAMP_SIZE) do want[i] = members[i] end
    if table.concat(want, ",") == table.concat(c.members, ",") then return false end
    c.members = want
    SetCamps(camps, "system")
    return true
end

-- Seats whose character no longer has a record (`/alts cleanup` deletes them
-- without asking the camps) are freed: otherwise the camp counts them as full
-- while the scene shows no one. `store` is AltStableDB. Not the player's
-- change, so a made-for-you camp stays one.
function AltStable.PruneCamps(store)
    if type(store) ~= "table" then return false end
    local camps, changed = CopyCamps(AltStable.GetCamps()), false
    for _, c in ipairs(camps) do
        for j = #c.members, 1, -1 do
            if type(store[c.members[j]]) ~= "table" then table.remove(c.members, j); changed = true end
        end
        -- A camp made when camps held five keeps its first four; the fifth
        -- goes back among the campless.
        while #c.members > CAMP_SIZE do table.remove(c.members); changed = true end
    end
    if changed then SetCamps(camps, "system") end
    return changed
end

-- The order of the characters in no camp, in the Roster's camp list: dragged
-- up and down there, as on retail (#170). A full sequence of guids; anyone not
-- in it lists after, in the usual order. Synced like the camps (#171).
function AltStable.GetListOrder()
    local order = AltStableConfig and AltStableConfig.rosterListOrder
    return type(order) == "table" and order or {}
end

function AltStable.SetListOrder(guids)
    local copy = {}
    for i, g in ipairs(guids or {}) do copy[i] = g end
    local before = table.concat(AltStable.GetListOrder(), ",")
    AltStable.SetConfigValue("rosterListOrder", copy)
    if table.concat(copy, ",") ~= before then
        AltStable.SetConfigValue("rosterListOrderStamp", NextStamp(AltStableConfig.rosterListOrderStamp))
    end
end

------------------------------------------------------------
-- Syncing the camps between the player's own accounts (#171)
--
-- Two lines at the END of a sync payload, after the last character record,
-- like the sender's clock (Core.lua, SEND_TIME): every parser, older ones
-- included, acts on a line only when it reaches a record separator, so an
-- older client reads past them. Core sends them only to, and applies them
-- only from, the player's own accounts - a friend's camps never replace yours.
--
--   ==CAMPS1==:<stamp>;<id>,<name>,<backdrop>,<guid>,<guid>...;<id>,...
--   ==ORDER1==:<stamp>;<guid>,<guid>,...
--
-- The stamp is when the player last changed them; the newer list wins whole.
--
-- No PROTOCOL_VERSION bump: the rule is for a change "that would corrupt an
-- older client's DB", and like ==NOW== these lines are additive - an older
-- client reads past them. Bumping would have cut v0.7.x off from sync for
-- nothing. The lines carry their OWN version instead (the 1), so a later
-- change to their grammar is a new line an older parser ignores (#172 review).
------------------------------------------------------------

AltStable.CAMPS_LINE, AltStable.ORDER_LINE = "==CAMPS1==", "==ORDER1=="
-- MAX_NAME is BYTES: the rename box allows 32 letters, and a letter can be up
-- to four bytes in UTF-8 (#172 review: "été" names were replaced).
local MAX_SYNCED_ORDER, MAX_NAME = 500, 128

local function Unesc(v)
    return (tostring(v or ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end
-- A character's guid, as Core checks one (Player-...): anything else in a
-- seat would only take it until the next prune (#172 review).
local function GoodGuid(g)
    return type(g) == "string" and #g <= 64 and g:match("^Player%-[%w%-]+$") ~= nil
end

-- The stamps as they compare. Camps arranged before stamps existed (a dev
-- build of #152) have none, but they ARE the player's: they count as the
-- oldest possible choice - sent, and beaten by any real edit - rather than as
-- the automatic camp, which is never sent (#172 review).
local function CampsStamp()
    local stamp = tonumber(AltStableConfig and AltStableConfig.rosterCampsStamp)
    if stamp and stamp > 0 then return stamp end
    if AltStable.CampsSetUp() and not AltStableConfig.rosterCampsAuto then return 1 end
    return 0
end
local function OrderStamp()
    local stamp = tonumber(AltStableConfig and AltStableConfig.rosterListOrderStamp)
    if stamp and stamp > 0 then return stamp end
    return #AltStable.GetListOrder() > 0 and 1 or 0
end

-- Every guid a camp holds, for Core: their records go with the camps, so the
-- other account knows each member - one it had no record of would be pruned
-- from its camp there, and that loss sent back here by its next edit (#172).
function AltStable.CampMemberGuids()
    local out = {}
    for _, c in ipairs(AltStable.GetCamps()) do
        for _, g in ipairs(c.members or {}) do out[g] = true end
    end
    return out
end

-- The lines to send: only what the player chose (a stamp), never an automatic
-- first camp nobody touched.
--
-- The camps wait for the Roster (#172, Codex): it is a load-on-demand plugin,
-- and only it can say which backdrop a camp with none of its own shows. With
-- it switched off, a camp would go out with an empty field and show the other
-- account's default; it goes with the next sync made with the Roster on. The
-- campless order holds no backdrop, so it never waits.
-- Nor while the list holds more than MAX_CAMPS (#427): an older receiver would
-- cut it, and the cut copy would come back here as the newer list.
function AltStable.CampSyncLines()
    local out = {}
    local stamp = CampsStamp()
    if stamp > 0 and AltStable.DefaultCampBackdrop and #AltStable.GetCamps() <= MAX_CAMPS then
        out[#out + 1] = AltStable.CAMPS_LINE .. ":" .. stamp .. ";"
            .. CampsWire(AltStable.GetCamps(), AltStable.DefaultCampBackdrop())
    end
    local ostamp = OrderStamp()
    if ostamp > 0 then
        out[#out + 1] = AltStable.ORDER_LINE .. ":" .. ostamp .. ";"
            .. table.concat(AltStable.GetListOrder(), ",")
    end
    return out
end

-- A received ==CAMPS== body: its stamp and the camps, checked - deduplicated,
-- every guid a guid - or nil for anything that does not read. More than
-- MAX_CAMPS is refused whole, never cut (#427): the cut list would replace
-- the sender's own the next time it came back.
local function ParseCamps(body)
    local stampText, rest = body:match("^(%d+);?(.*)$")
    local stamp = tonumber(stampText)
    if not stamp or stamp <= 0 then return nil end
    local n = 0
    for _ in (rest or ""):gmatch("[^;]+") do n = n + 1 end
    if n > MAX_CAMPS then return nil end
    local camps, seenId, seenGuid = {}, {}, {}
    for chunk in (rest or ""):gmatch("[^;]+") do
        local f = {}
        for field in (chunk .. ","):gmatch("([^,]*),") do f[#f + 1] = field end
        local id = tonumber(f[1])
        if id and id > 0 and id == math.floor(id) and not seenId[id] then
            seenId[id] = true
            local name = Unesc(f[2]):gsub("%c", "")
            if name == "" or #name > MAX_NAME then name = "Camp " .. id end
            local backdrop = Unesc(f[3])
            if backdrop == "" or #backdrop > 40 then backdrop = nil end
            local members = {}
            for i = 4, #f do
                local g = f[i]
                if #members < CAMP_SIZE and GoodGuid(g) and not seenGuid[g] then
                    members[#members + 1] = g; seenGuid[g] = true
                end
            end
            camps[#camps + 1] = { id = id, name = name, backdrop = backdrop, members = members }
        end
    end
    return stamp, camps
end

-- An equal stamp with different contents (#428): the synthetic stamp 1 of
-- data from before the stamps, or two edits in the same second. Rejecting
-- every tie left two accounts apart for good, so the greater of the two
-- texts wins - the same answer on every updated client, so they meet in one
-- exchange each way. Both texts are what a receiver would hold (the same
-- parse, caps and all), so a side holding more than the wire carries never
-- disagrees with itself. Equal texts are a no-op. An older client still
-- refuses every tie, which is no worse than before.
local function TieWins(theirs, ours)
    return theirs ~= ours and theirs > ours
end
-- The campless order as a receiver keeps it: guids only, no repeats, the first
-- MAX_SYNCED_ORDER.
local function OrderAsReceived(list)
    local order, seen = {}, {}
    for _, g in ipairs(list) do
        if #order >= MAX_SYNCED_ORDER then break end
        if GoodGuid(g) and not seen[g] then order[#order + 1] = g; seen[g] = true end
    end
    return order
end

-- Apply one synced line from the player's own account. Newer than ours wins
-- (an equal stamp: TieWins); the shown camp stays shown if it is still there
-- (else the first). Returns whether anything changed.
function AltStable.ApplyCampSyncLine(line)
    if type(line) ~= "string" then return false end
    local body = line:match("^" .. AltStable.CAMPS_LINE .. ":(.*)$")
    if body then
        local stamp, camps = ParseCamps(body)
        if not stamp then return false end
        local held = CampsStamp()
        if stamp < held then return false end
        if stamp == held then
            local default = AltStable.DefaultCampBackdrop and AltStable.DefaultCampBackdrop()
            if not default then return false end
            local _, ours = ParseCamps(held .. ";" .. CampsWire(AltStable.GetCamps(), default))
            if not ours or not TieWins(CampsWire(camps, default), CampsWire(ours, default)) then return false end
        end
        -- A list here longer than a sync carries (made before the limit) is
        -- never replaced by one from an account that never saw it (#427).
        -- Declared: until the player brings it back to MAX_CAMPS, the camps
        -- don't sync either way; the campless order still does.
        if #AltStable.GetCamps() > MAX_CAMPS then return false end
        -- A field this build does not send (a later build's) survives on a camp
        -- that is still there, as it does every local write (CopyCamps).
        for _, c in ipairs(camps) do
            local had = FindCamp(AltStable.GetCamps(), c.id)
            if had then
                for k, v in pairs(had) do
                    if k ~= "id" and k ~= "name" and k ~= "backdrop" and k ~= "members" then c[k] = v end
                end
            end
        end
        SetCamps(camps, "system")
        AltStable.SetConfigValue("rosterCampsStamp", stamp)
        AltStable.SetConfigValue("rosterCampsAuto", nil)
        local top = tonumber(AltStableConfig.rosterCampNextId) or 0
        for _, c in ipairs(camps) do if c.id > top then top = c.id end end
        AltStable.SetConfigValue("rosterCampNextId", top)
        return true
    end
    body = line:match("^" .. AltStable.ORDER_LINE .. ":(.*)$")
    if body then
        local stampText, rest = body:match("^(%d+);?(.*)$")
        local stamp = tonumber(stampText)
        if not stamp or stamp <= 0 then return false end
        local held = OrderStamp()
        if stamp < held then return false end
        local list = {}
        for g in (rest or ""):gmatch("[^,]+") do list[#list + 1] = g end
        local order = OrderAsReceived(list)
        if stamp == held and not TieWins(table.concat(order, ","),
                                         table.concat(OrderAsReceived(AltStable.GetListOrder()), ",")) then
            return false
        end
        AltStable.SetConfigValue("rosterListOrder", order)
        AltStable.SetConfigValue("rosterListOrderStamp", stamp)
        return true
    end
    return false
end

------------------------------------------------------------
-- Syncing settings between the player's own accounts
--
-- Opt-in, and off by default (syncSettings): AltStableConfig is per account on
-- purpose, and an account kept looking its own way must stay that way. On, on
-- BOTH accounts, two more lines ride with the camps - to, and only from, the
-- player's own accounts, after the last record, where every parser reads past
-- them. The camps' rules: no PROTOCOL_VERSION bump, the line carries its own.
--
--   ==PREFS1==:<group>:<stamp>;<key>=<value>;<key>=<value>...
--   ==FORGOT1==:<guid>,<f|u>,<stamp>,<name>;...
--
-- Settings travel in groups, each stamped when the player last changed one of
-- them, and the newer group wins whole, as the camps do. Never the sync
-- machinery, the window's place, the camera or the portrait capture: those
-- belong to an account or a machine.
--
-- The forgotten list merges per character instead. Each forget and unforget
-- is stamped, and the newer decision about a character wins - a forget never
-- over a character played since, nor over the one being played.
------------------------------------------------------------

AltStable.PREFS_LINE, AltStable.FORGOT_LINE = "==PREFS1==", "==FORGOT1=="

local function LevelCapDefault()
    return (AltStable.API and AltStable.API.LevelCap and AltStable.API.LevelCap()) or 60
end

-- kind: bool, num (min..max), word (a token, nil allowed when the default is
-- nil), guids (a set of characters), flags (name = true/false), cols (a set
-- of "tab.field" names, only the true ones).
local PREF_GROUPS = {
    { id = "characters", keys = {
        { key = "hiddenCharacters",    kind = "guids", default = {} },
        { key = "favouriteCharacters", kind = "guids", default = {} },
        { key = "sheetShowHidden",     kind = "bool",  default = false },
    } },
    { id = "appearance", keys = {
        { key = "theme",         kind = "word", default = "dark" },
        { key = "skin",          kind = "word" },
        { key = "skinClassTint", kind = "bool", default = false },
        { key = "skinClean",     kind = "bool", default = true },
        { key = "scale",        kind = "num",  default = 1.0, min = 0.75, max = 1.25 },
    } },
    { id = "alerts", keys = {
        { key = "toastsEnabled",     kind = "bool",  default = true },
        { key = "toastProfessions",  kind = "flags", default = { Tailoring = true, Alchemy = true } },
        { key = "mailAlertsEnabled", kind = "bool",  default = true },
    } },
    { id = "sheet", keys = {
        { key = "auditMinLevel",     kind = "num",  default = LevelCapDefault, min = 1, max = 100 },
        { key = "rosterPets",        kind = "bool", default = false },
        { key = "rosterEnchants",    kind = "bool", default = false },
        { key = "sheetGroupByRealm", kind = "bool", default = true },
        { key = "sheetGroupByFaction", kind = "bool", default = false },
    } },
    -- The columns each tab hides (#378): its own group, so a sheet line from
    -- a build without it can't stamp past a column choice it never carried.
    -- The Bags (#346) and Hearthstone (#371) checkboxes it replaced are no
    -- longer synced; their last choice is moved in by EnsureDefaults.
    { id = "columns", keys = {
        { key = "sheetHiddenColumns", kind = "cols", default = {} },
    } },
    -- The world buffs picked (WorldBuffs.lua): only those the player changed,
    -- the others keep their own default. Its own group, as columns is.
    { id = "worldbuffs", keys = {
        { key = "worldBuffs", kind = "flags", default = {} },
    } },
}
local PREF_KEYS, PREF_GROUP = {}, {}
for _, g in ipairs(PREF_GROUPS) do
    PREF_GROUP[g.id] = g
    for _, k in ipairs(g.keys) do k.group = g.id; PREF_KEYS[k.key] = k end
end

local function SortedKeys(t)
    local out = {}
    for k in pairs(t) do if type(k) == "string" then out[#out + 1] = k end end
    table.sort(out)
    return out
end

-- A column as the cols kind names it: the tab's id, a dot, the field.
local function GoodColumnKey(name)
    return type(name) == "string" and #name <= 64 and name:match("^%a+%.[%w_]+$") ~= nil
end
AltStable.GoodColumnKey = GoodColumnKey

local function DefaultOf(k)
    if type(k.default) == "function" then return k.default() end
    return k.default
end

-- A value as it travels. Unset is the default - "" only for a key whose
-- default is unset (the skin), so a newer group can say "the default" too,
-- and an unset flag is not refused as no flag at all (#229 review). Sets go
-- sorted, so the same set is the same text.
local function Encode(k, v)
    if v == nil then v = DefaultOf(k) end
    if v == nil then return "" end
    if k.kind == "bool" then return v and "1" or "0" end
    if k.kind == "num" then return tonumber(v) and tostring(tonumber(v)) or "" end
    if k.kind == "word" then return type(v) == "string" and v:match("^[%w_]+$") and v or "" end
    if type(v) ~= "table" then return "" end
    local parts = {}
    for _, name in ipairs(SortedKeys(v)) do
        if k.kind == "guids" then
            if v[name] and GoodGuid(name) then parts[#parts + 1] = name end
        elseif k.kind == "cols" then
            if v[name] == true and GoodColumnKey(name) then parts[#parts + 1] = name end
        elseif name:match("^%a+$") then
            parts[#parts + 1] = name .. ":" .. (v[name] and "1" or "0")
        end
    end
    return table.concat(parts, k.kind == "guids" and "," or "+")
end

-- A received value: ok, value. Anything that does not read is refused, and
-- the key keeps ours.
local function Decode(k, text)
    if text == "" then
        if k.default == nil then return true, nil end
        if k.kind ~= "guids" and k.kind ~= "flags" and k.kind ~= "cols" then return false end
    end
    if k.kind == "bool" then
        if text == "1" or text == "0" then return true, text == "1" end
        return false
    end
    if k.kind == "num" then
        local n = tonumber(text)
        if not n or n < k.min or n > k.max then return false end
        return true, n
    end
    if k.kind == "word" then
        if #text <= 32 and text:match("^[%w_]+$") then return true, text end
        return false
    end
    local out, count = {}, 0
    for item in text:gmatch(k.kind == "guids" and "[^,]+" or "[^+]+") do
        if count >= MAX_SYNCED_ORDER then break end
        if k.kind == "guids" then
            if GoodGuid(item) then out[item] = true; count = count + 1 end
        elseif k.kind == "cols" then
            if GoodColumnKey(item) then out[item] = true; count = count + 1 end
        else
            local name, on = item:match("^(%a+):([01])$")
            if name and #name <= 32 then out[name] = (on == "1"); count = count + 1 end
        end
    end
    return true, out
end

-- A group's stamp as it compares. Settings changed before there were stamps
-- are the player's too: the oldest possible choice, sent and beaten by any
-- stamped one - the camps' rule. Untouched defaults are nobody's choice.
local function GroupStamp(g)
    local stamp = tonumber((AltStableConfig.prefsStamps or {})[g.id])
    if stamp and stamp > 0 then return stamp end
    for _, k in ipairs(g.keys) do
        local v = AltStableConfig[k.key]
        if v ~= nil and Encode(k, v) ~= Encode(k, DefaultOf(k)) then return 1 end
    end
    return 0
end

local applyingPrefs   -- a synced change is not the player's: never stamped

NotePrefChange = function(key, previous, value)
    local k = PREF_KEYS[key]
    if not k or applyingPrefs then return end
    if Encode(k, previous) == Encode(k, value) then return end
    local stamps = {}
    for g, s in pairs(AltStableConfig.prefsStamps or {}) do stamps[g] = s end
    stamps[k.group] = NextStamp(stamps[k.group])
    AltStable.SetConfigValue("prefsStamps", stamps)
end

-- Run `fn` as the sync, not the player. Protected, so an error cannot leave
-- every later change of the player's unstamped.
local function AsSync(fn)
    applyingPrefs = true
    local ok, err = pcall(fn)
    applyingPrefs = false
    if not ok and geterrorhandler then geterrorhandler()(err) end
end

function AltStable.SettingsSyncOn()
    return (AltStableConfig and AltStableConfig.syncSettings) == true
end

local function UnforgetStamp(e)
    return type(e) == "table" and tonumber(e.at) or 0
end

-- The lines to send to our own other account: nothing while it is off.
function AltStable.PrefsSyncLines()
    local out = {}
    if not AltStable.SettingsSyncOn() then return out end
    for _, g in ipairs(PREF_GROUPS) do
        local stamp = GroupStamp(g)
        if stamp > 0 then
            local parts = { AltStable.PREFS_LINE .. ":" .. g.id .. ":" .. stamp }
            for _, k in ipairs(g.keys) do
                parts[#parts + 1] = k.key .. "=" .. Encode(k, AltStableConfig[k.key])
            end
            out[#out + 1] = table.concat(parts, ";")
        end
    end
    local entries = {}
    for guid, e in pairs(AltStableConfig.forgottenCharacters or {}) do
        local at = ForgottenAt(e)
        if GoodGuid(guid) and at > 0 then
            entries[#entries + 1] = guid .. ",f," .. at .. "," .. Esc(type(e) == "table" and e.name)
        end
    end
    for guid, e in pairs(AltStableConfig.unforgottenCharacters or {}) do
        local at = UnforgetStamp(e)
        if GoodGuid(guid) and at > 0 then
            entries[#entries + 1] = guid .. ",u," .. at .. "," .. Esc(type(e) == "table" and e.name)
        end
    end
    if #entries > 0 then
        table.sort(entries)
        out[#out + 1] = AltStable.FORGOT_LINE .. ":" .. table.concat(entries, ";")
    end
    return out
end

-- One settings group from our own account. Newer than ours wins whole.
-- Returns the group's id when it was taken.
local function ApplyPrefsLine(body)
    local gid, stampText, rest = body:match("^(%w+):(%d+);?(.*)$")
    local g, stamp = PREF_GROUP[gid or ""], tonumber(stampText)
    if not g or not stamp or stamp <= 0 then return nil end
    local held = GroupStamp(g)
    if stamp < held then return nil end
    local values = {}
    for pair in rest:gmatch("[^;]+") do
        local key, text = pair:match("^([%w_]+)=(.*)$")
        local k = key and PREF_KEYS[key]
        if k and k.group == g.id then
            local ok, v = Decode(k, text)
            if ok then values[#values + 1] = { k = k, v = v } end
        end
    end
    if stamp == held then
        -- A tie (TieWins), compared over the keys the line carried - in our
        -- order - so two builds with different keys don't take turns applying
        -- a change that changes nothing. Ours as a receiver would hold it.
        local carried = {}
        for _, e in ipairs(values) do carried[e.k.key] = e end
        local theirs, ours = {}, {}
        for _, k in ipairs(g.keys) do
            local e = carried[k.key]
            if e then
                theirs[#theirs + 1] = k.key .. "=" .. Encode(k, e.v)
                -- An explicit check, not `okO and mine or nil`: that turned a
                -- decoded false into nil, which encodes as a default-on key's 1
                -- (Codex review of #458).
                local okO, mine = Decode(k, Encode(k, AltStableConfig[k.key]))
                if not okO then mine = nil end
                ours[#ours + 1] = k.key .. "=" .. Encode(k, mine)
            end
        end
        if not TieWins(table.concat(theirs, ";"), table.concat(ours, ";")) then return nil end
    end
    AsSync(function()
        for _, e in ipairs(values) do
            -- The scale through its own setter, which also resizes the window.
            if e.k.key == "scale" and AltStable.SetScale then
                AltStable.SetScale(e.v)
            else
                AltStable.SetConfigValue(e.k.key, e.v)
            end
        end
        local stamps = {}
        for id, s in pairs(AltStableConfig.prefsStamps or {}) do stamps[id] = s end
        stamps[g.id] = stamp
        AltStable.SetConfigValue("prefsStamps", stamps)
    end)
    return g.id
end

-- The forgotten list from our own account: per character, the newer decision
-- wins. Returns how many were forgotten here, and how many let back.
local function ApplyForgotLine(body)
    local me = UnitGUID and UnitGUID("player")
    local forgot, back, seen = 0, 0, 0
    AsSync(function()
        for chunk in body:gmatch("[^;]+") do
            seen = seen + 1
            if seen > 2 * TOMBSTONE_CAP then break end
            local guid, state, stampText, nameText = chunk:match("^([^,]+),([fu]),(%d+),?(.*)$")
            local stamp = tonumber(stampText)
            if guid and GoodGuid(guid) and stamp and stamp > 0 then
                local gone = (AltStableConfig.forgottenCharacters or {})[guid]
                local undone = (AltStableConfig.unforgottenCharacters or {})[guid]
                local name = Unesc(nameText):gsub("%c", "")
                if name == "" or #name > MAX_NAME then name = nil end
                if state == "f" and gone then
                    -- Forgotten here too, earlier: the newer forget is the one
                    -- to beat, or an unforget made here after seeing it would
                    -- be stamped below it (#229 review).
                    if stamp > ForgottenAt(gone) then
                        local copy = {}
                        for k, v in pairs(AltStableConfig.forgottenCharacters) do copy[k] = v end
                        copy[guid] = {
                            at          = math.max(type(gone) == "table" and tonumber(gone.at) or 0, stamp),
                            forgottenAt = stamp,
                            name        = (type(gone) == "table" and gone.name) or name,
                        }
                        AltStable.SetConfigValue("forgottenCharacters", copy)
                        -- A newer forget: a plugin record kept past the older
                        -- one may not be newer than this (Codex review of #437).
                        if AltStable.DropForgottenPluginOrphans then AltStable.DropForgottenPluginOrphans() end
                    end
                elseif state == "f" then
                    local rec = AltStableDB and AltStableDB[guid]
                    -- Not over a newer unforget, nor a character played since
                    -- the forget (it would only come back), nor the one we are.
                    if guid ~= me and stamp > UnforgetStamp(undone)
                       and not (type(rec) == "table" and (tonumber(rec.lastUpdate) or 0) > stamp) then
                        if type(rec) == "table" and rec.name and AltStable.ForgetCharacter then
                            AltStable.ForgetCharacter(guid, stamp)
                        else
                            -- No named core record (none, or a nameless row,
                            -- which the plugins treat as an orphan too), but a
                            -- loaded plugin may still hold one (#418): it goes
                            -- now, unless it was read after this forget.
                            if type(rec) == "table" then AltStableDB[guid] = nil end
                            AltStable.MarkCharacterForgotten(guid, stamp, name)
                            if AltStable.DropForgottenPluginOrphans then AltStable.DropForgottenPluginOrphans() end
                        end
                        forgot = forgot + 1
                    end
                elseif gone then
                    if stamp > ForgottenAt(gone) then
                        AltStable.UnforgetCharacter(guid, stamp)
                        back = back + 1
                    end
                elseif stamp > UnforgetStamp(undone) then
                    -- Not forgotten here (yet): kept all the same, so an older
                    -- forget from a third account cannot win later (#229 review).
                    RememberUnforget(guid, stamp, name or (type(undone) == "table" and undone.name) or nil)
                end
            end
        end
    end)
    return forgot, back
end

-- One line from the player's own account (Core checks that). Returns what
-- changed, for SettingsSynced: a group's id, or forgot and back counts.
function AltStable.ApplyPrefsSyncLine(line)
    if type(line) ~= "string" or not AltStable.SettingsSyncOn() then return nil end
    local body = line:match("^" .. AltStable.PREFS_LINE .. ":(.*)$")
    if body then return ApplyPrefsLine(body) end
    body = line:match("^" .. AltStable.FORGOT_LINE .. ":(.*)$")
    if body then return nil, ApplyForgotLine(body) end
    return nil
end

-- After a sync brought settings: show them, and say so once.
function AltStable.SettingsSynced(sender, groups, forgot, back)
    local said = {}
    for _, g in ipairs(PREF_GROUPS) do
        if groups[g.id] then said[#said + 1] = g.id end
    end
    if forgot > 0 then said[#said + 1] = forgot .. " forgotten" end
    if back > 0 then said[#said + 1] = back .. " let back" end
    if #said == 0 then return end

    if groups.appearance and AltStable.ApplyTheme then AltStable.ApplyTheme() end
    -- RefreshSheet also lists an open column chooser again (#378).
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
    if AltStable.RefreshOptions then AltStable.RefreshOptions() end
    local msg = "Settings from " .. tostring(sender) .. ": " .. table.concat(said, ", ") .. "."
    if groups.appearance and AltStable.PendingSkinName and AltStable.SkinName
       and (AltStable.PendingSkinName() ~= AltStable.SkinName()
            or (AltStable.SkinIsGlass and AltStable.SkinIsGlass()
                and (AltStable.PendingSkinClassTint() ~= AltStable.SkinClassTint()
                     or AltStable.PendingSkinClean() ~= AltStable.SkinClean()))) then
        msg = msg .. " The new skin takes effect after a |cffffff00/reload|r."
    end
    if AltStable.Print then AltStable.Print(msg) end
end

AltStable._PREF_GROUPS = PREF_GROUPS

-- A camp moved to place `pos` in the list.
function AltStable.MoveCamp(id, pos)
    local camps = CopyCamps(AltStable.GetCamps())
    local c, i = FindCamp(camps, id)
    if not c then return false end
    table.remove(camps, i)
    pos = math.max(1, math.min(tonumber(pos) or 1, #camps + 1))
    table.insert(camps, pos, c)
    SetCamps(camps)
    return true
end

-- Every camp's backdrop at once (the picker's "Apply for all camps"): one write.
function AltStable.SetAllCampsBackdrop(backdrop)
    local camps = CopyCamps(AltStable.GetCamps())
    if #camps == 0 then return false end
    for _, c in ipairs(camps) do c.backdrop = backdrop end
    SetCamps(camps, "keepAuto")   -- nor is a backdrop
    return true
end

function AltStable.SetCampBackdrop(id, backdrop)
    local camps = CopyCamps(AltStable.GetCamps())
    local c = FindCamp(camps, id)
    if not c then return false end
    c.backdrop = backdrop
    SetCamps(camps, "keepAuto")   -- nor is a backdrop
    return true
end

-- Favourite characters (#66)
--
-- Deliberately the same shape as hidden below, down to the copy-on-write and
-- the "absent means no" rule: they are the same kind of thing - a per-account
-- view preference keyed by GUID, never synced - and a second, subtly different
-- mechanism for the same job is how the two end up disagreeing.
--
-- Three per-character states now, and they have to stay distinct or none of
-- them means anything:
--
--   favourite   show me first          (here)
--   hidden      do not show me at all  (#21)
--   forgotten   this does not exist    (#65 - removes the record entirely)
------------------------------------------------------------

function AltStable.IsCharacterFavourite(guid)
    if not guid then return false end
    local fav = AltStableConfig and AltStableConfig.favouriteCharacters
    return (fav and fav[guid]) and true or false
end

function AltStable.SetCharacterFavourite(guid, favourite)
    if not guid then return end
    AltStableConfig = AltStableConfig or {}
    local current = AltStableConfig.favouriteCharacters or {}
    local copy = {}
    for k, v in pairs(current) do copy[k] = v end
    copy[guid] = favourite and true or nil    -- nil, not false: absent means no
    AltStable.SetConfigValue("favouriteCharacters", copy)
end

function AltStable.ToggleCharacterFavourite(guid)
    if not guid then return false end
    local now = not AltStable.IsCharacterFavourite(guid)
    AltStable.SetCharacterFavourite(guid, now)
    return now
end

-- Favourites first, then whatever order the caller already wanted.
--
-- Returned as a comparator rather than applied, so every view sorts the same
-- way and a test can assert the ORDER rather than a rendered list. `within` is
-- the existing rule - level desc then name, in both views today.
function AltStable.FavouriteFirst(within)
    return function(a, b)
        local fa = AltStable.IsCharacterFavourite(a and a.guid)
        local fb = AltStable.IsCharacterFavourite(b and b.guid)
        if fa ~= fb then return fa end
        return within(a, b)
    end
end
-- Whether the SHEET is currently listing hidden characters (dimmed).
--
-- A separate question from IsCharacterHidden, and they must not be conflated:
-- this changes what the grid LISTS, never whether a character is hidden. The
-- totals still leave hidden characters out and the "(N hidden)" count still
-- counts them, on or off.
function AltStable.IsShowingHidden()
    return (AltStableConfig and AltStableConfig.sheetShowHidden) and true or false
end

function AltStable.SetShowingHidden(show)
    AltStableConfig = AltStableConfig or {}
    AltStable.SetConfigValue("sheetShowHidden", show and true or false)
end

function AltStable.IsCharacterHidden(guid)
    if not guid then return false end
    local hidden = AltStableConfig and AltStableConfig.hiddenCharacters
    return (hidden and hidden[guid]) and true or false
end

-- #680: Options' "Show only this ruleset's characters" (showRulesetOnly, off
-- by default, not synced: it is about where this account is playing). Mail
-- and gold don't cross rulesets, so a player may not want the others at all.
--
-- The ruleset shown, or nil for every character: nil too while the played
-- character's own can't be read (CurrentRuleset says "Unknown"), as the gold
-- scope (Core.lua, GoldScope) does - leaving everyone out on a guess would be
-- worse than leaving no one out.
function AltStable.ShownRuleset()
    if not (type(AltStableConfig) == "table" and AltStableConfig.showRulesetOnly == true) then return nil end
    local r = AltStable.CurrentRuleset and AltStable.CurrentRuleset()
    if r == nil or r == "Unknown" then return nil end
    return r
end

-- Whether the switch leaves a character out: its ruleset is known and isn't
-- the one shown. Never the character being played, never one whose ruleset
-- can't be read (an old record with no realm stored). A different question
-- from IsCharacterHidden, the player's own Hide: the character menu's
-- Hide/Unhide and the hidden list answer that one alone. `rec`: the record to
-- read, AltStableDB's when not given.
function AltStable.IsCharacterOnOtherRuleset(guid, rec)
    local scope = AltStable.ShownRuleset()
    if not scope or not guid then return false end
    if UnitGUID and guid == UnitGUID("player") then return false end
    if rec == nil then rec = type(AltStableDB) == "table" and AltStableDB[guid] or nil end
    if type(rec) ~= "table" then return false end
    local r = AltStable.RulesetOf(rec)
    return r ~= scope and r ~= "Unknown"
end

-- Left out of the lists: hidden by the player, or on another ruleset with the
-- switch on. What every view that leaves hidden characters out asks.
function AltStable.IsCharacterLeftOut(guid)
    return AltStable.IsCharacterHidden(guid) or AltStable.IsCharacterOnOtherRuleset(guid)
end

function AltStable.SetCharacterHidden(guid, hidden)
    if not guid then return end
    AltStableConfig = AltStableConfig or {}
    local current = AltStableConfig.hiddenCharacters or {}
    local copy = {}
    for k, v in pairs(current) do copy[k] = v end
    copy[guid] = hidden and true or nil     -- nil, not false: absent means shown
    AltStable.SetConfigValue("hiddenCharacters", copy)
end

-- The hidden characters that still have a record, sorted by name.
--
-- A guid with no record (deleted character, /alts cleanup, a peer not synced
-- yet) is skipped rather than shown as a bare guid, but the entry is KEPT: the
-- record usually comes back on the next sync, and it should come back hidden
-- rather than silently reappearing in the grid.
function AltStable.HiddenCharacterList()
    local out = {}
    local hidden = AltStableConfig and AltStableConfig.hiddenCharacters or {}
    for guid in pairs(hidden) do
        local c = AltStableDB and AltStableDB[guid]
        if type(c) == "table" and c.name then
            out[#out + 1] = { guid = guid, name = c.name, realm = c.realm, class = c.class,
                              level = c.level }
        end
    end
    table.sort(out, function(a, b) return (a.name or "") < (b.name or "") end)
    return out
end

function AltStable.OpenConfig()
    if AltStable.EnsureSheetVisible then
        AltStable.EnsureSheetVisible()
    elseif AltStable.ShowSheet then
        AltStable.ShowSheet()
    end
    if AltStable._SwitchToOptions then
        AltStable._SwitchToOptions()
    end
end

------------------------------------------------------------
-- Init on login
------------------------------------------------------------

------------------------------------------------------------
-- When was this file last written, and by which build?
--
-- This started as the detector for #23: a marker that could only come back if
-- the client had read the SavedVariables file, announced at login on whichever
-- build fixed it. Build 1.60.1.70009 fixed it, so the announcement is gone -
-- it would now be a green line at every single login, saying what the sheet
-- being full of alts already says.
--
-- The marker itself stays, and only now means anything, because it survives:
-- a stamp and a build number on the last session that wrote this file. That is
-- the first thing worth knowing when a store looks stale or a future build
-- regresses. Measuring persistence per build is still the probe's job
-- (Tools/AltStableProbe/Probe.lua, and docs/RUNBOOK.md).
------------------------------------------------------------

local function CurrentBuild()
    return (type(GetBuildInfo) == "function" and select(2, GetBuildInfo())) or nil
end

-- Written at PLAYER_ENTERING_WORLD, so the stamp is when the session STARTED,
-- not when the file was flushed - the client writes at logout, a play session
-- later. Close enough to answer "which session, on which build, last wrote
-- this store", which is what it is for; wrong if read as a write time.
-- Re-stamped on a /reload too, since that session goes on to write the file.
local function CheckSavedVariablesLoad()
    AltStableConfig.svLoadCheck = {
        stamp = (type(date) == "function" and date("%Y-%m-%d %H:%M:%S")) or "?",
        build = CurrentBuild(),
    }
end

AltStable.CheckSavedVariablesLoad = CheckSavedVariablesLoad

-- PLAYER_ENTERING_WORLD carries (isInitialLogin, isReloadingUi) from
-- 1.60.1.69913 on - checked against the API dump, not assumed; the documented
-- events have not changed since (forever-api-notes, build sections). It
-- also fires on every zone change with both false, and a zone change is not a
-- write worth stamping, so those are ignored entirely.
function AltStable.HandleEnteringWorld(isInitialLogin, isReloadingUi)
    if not (isInitialLogin or isReloadingUi) then return end
    CheckSavedVariablesLoad()
end

------------------------------------------------------------
-- No per-build check (#541): a new client build with the same Interface is
-- dumped and diffed centrally (the root CLAUDE.md, "Forever API reference and
-- new client builds"), and only an Interface bump is a full re-check here
-- (docs/RUNBOOK.md, "When the client updates"). Nothing announces the build
-- at login. svLoadCheck's build, above, is a diagnostic stamp, not a check.
------------------------------------------------------------

local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("PLAYER_LOGIN")
initFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
initFrame:SetScript("OnEvent", function(_, event, isInitialLogin, isReloadingUi)
    if event == "PLAYER_LOGIN" then
        EnsureDefaults()
        -- Glass UI's suite, asked once before any glass is built (#261, Skin.lua).
        if AltStable.SuiteStart then AltStable.SuiteStart() end
        -- Drop tombstones nobody has offered in a month (#65). Once here,
        -- because it only changes on the scale of months and a sweep on every
        -- sync would rewrite the config for nothing.
        AltStable.PruneForgotten()
    elseif event == "PLAYER_ENTERING_WORLD" then
        AltStable.HandleEnteringWorld(isInitialLogin, isReloadingUi)
    end
end)
