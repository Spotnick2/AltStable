AltStable = AltStable or {}

------------------------------------------------------------
-- Layout constants
-- Tuned for ElvUI-style density: compact rows, tight header,
-- no wasted vertical space.
------------------------------------------------------------

local ROW_HEIGHT    = 22
local HEADER_HEIGHT = 28     -- compact; gear/skills/rep icon sections override to 32
-- The sidebar's width: full (icon + label) or compact (icon only, #150). A
-- variable, not a constant: everything beside the sidebar is anchored to its
-- right EDGE, or re-anchored from this on every layout pass, so collapsing it
-- moves the content with it. LAYOUT.SIDEBAR_WIDTH follows it for the plugins.
local SIDEBAR_FULL_W    = 230   -- the most; sized to the widest name (sidebar.Layout, #528)
local SIDEBAR_COMPACT_W = 56     -- the 36px icon at x=10, and the same on its right
local SIDEBAR_WIDTH = SIDEBAR_FULL_W
local FRAME_W       = 1150   -- default; sections override via preferW
local FRAME_H       = 460    -- default; sections override via preferH
local currentHeaderHeight = HEADER_HEIGHT

-- Title bar occupies the top of the frame; everything sits below it.
local TITLE_H       = 30
-- Column header and body start below the title bar.
local HEADER_TOP_Y  = TITLE_H + 4    -- = 34 (4px gap between title bar and column header)

-- The Skills tab's view strip (#543), between the title bar and the column
-- header while Skills or its Cooldowns view is shown: the grid starts below it.
-- Its frame and functions are filled in by CreateFrameIfNeeded.
local viewStrip = { on = false, H = 32 }

-- Where the column header starts: below the strip when it shows.
local function HeaderTopY()
    return HEADER_TOP_Y + (viewStrip.on and viewStrip.H or 0)
end

-- BODY_TOP_Y depends on the *current* header height, which changes per
-- section (compact 28 for text-heavy sections, 32 for icon-heavy ones).
-- Always call this; never cache the value at file load time.
local function BodyTopY()
    return HeaderTopY() + currentHeaderHeight + 1
end

-- Public layout contract — plugins read these to align their content with the
-- main frame. Single source of truth for the global header height, sidebar
-- width, and row metrics. Plugins MUST anchor their panels at TITLE_H below
-- the main frame top, not at 0, or they'll overlap the AltStable title bar.
AltStable.LAYOUT = AltStable.LAYOUT or {}
AltStable.LAYOUT.TITLE_H        = TITLE_H
AltStable.LAYOUT.SIDEBAR_WIDTH  = SIDEBAR_WIDTH
AltStable.LAYOUT.SIDEBAR_FULL_W = SIDEBAR_FULL_W
AltStable.LAYOUT.HEADER_HEIGHT  = HEADER_HEIGHT
AltStable.LAYOUT.ROW_HEIGHT     = ROW_HEIGHT
AltStable.LAYOUT.FOOTER_HEIGHT  = 22

------------------------------------------------------------
-- Section definitions
-- Each section lists exactly which column fields to show
-- (excluding the frozen Name column which is always shown).
------------------------------------------------------------

-- Central icon path — set after AltStable.MEDIA_PATH is defined in Theme.lua
local function IC(name)
    return (AltStable.MEDIA_PATH or "Interface\\AddOns\\AltStable\\Media\\")
        .. "Icons\\" .. name .. ".tga"
end

local function SetSidebarIconTexture(tex, texturePath, useCrop)
    tex:SetTexture(texturePath)
    if useCrop then
        tex:SetTexCoord(0.08, 0.92, 0.92, 0.08)
    else
        tex:SetTexCoord(0, 1, 1, 0)
    end
end

local SECTIONS = {
    {
        id    = "summary",
        label = "Account Summary",
        icon  = IC("account-summary"),
        preferW = 985,
        preferH = 400,
        fields = {
            "class","race","level","talentSpec","ilvl",
            "guild","guildRank","restPercent","worldBuffs","money","bags_free","mail_count","durMin","bind","zone","lastUpdate","played","taxi",
        },
    },
    {
        id    = "gear",
        label = "Gear Progression",
        icon  = IC("gear-progression"),
        headerHeight = 32,
        preferW = 1350,
        preferH = 420,
        fields = {
            "class","race","level","talentSpec","ilvl","bisCount",
            "gear_head","gear_neck","gear_shoulder","gear_back","gear_chest",
            "gear_wrist","gear_hands","gear_waist","gear_legs","gear_feet",
            "gear_ring1","gear_ring2","gear_trinket1","gear_trinket2",
            "gear_mainhand","gear_offhand","gear_ranged",
        },
    },
    {
        id    = "skills",
        label = "Skills",            -- its views: Skill Levels, Cooldowns (#543)
        viewLabel = "Skill Levels",
        icon  = IC("skills"),
        headerHeight = 32,
        preferW = 1111,
        preferH = 410,
        fields = {
            "class","race","level",
            "prof_Alchemy","prof_Blacksmithing","prof_Enchanting","prof_Engineering",
            "prof_Leatherworking","prof_Tailoring",
            "prof_Herbalism","prof_Mining","prof_Skinning",
            "cooking","fishing","firstAid","riding","lockpicking","comprehension","favor",
        },
    },
    -- The Skills tab's second view (#543): a tab of its own for the sort, the
    -- hidden columns and the rows, with no sidebar button - Skills' button and
    -- the view strip lead here, and the sidebar lights its parent.
    {
        id    = "cooldowns",
        label = "Cooldowns",
        parent = "skills",
        icon  = IC("skills"),
        headerHeight = 32,
        fields = {},
        cdFields = true,             -- the columns are the cooldowns found (EligibleColumns)
        defaultSort = { field = "name", asc = true },
    },
    {
        id    = "rep",
        label = "Reputations",
        icon  = IC("reputations"),
        headerHeight = 32,
        preferW = 999,
        preferH = 410,
        -- Faction columns are added per build: only those some character has
        -- met (AltStable.RepFieldsInUse), in the order of AltStable.REPUTATIONS.
        fields = { "class","race","level" },
        repFields = true,
    },
    -- Reputations, one row per faction (#566): a view of the tab, as Cooldowns
    -- is of Skills, chosen with the Columns menu and kept (repLayout). The rows
    -- are the factions the listed characters hold, the columns the characters.
    -- `fields` empty, so the Columns button and the data refresh treat it as a
    -- grid tab; its columns come from the characters (EligibleColumns).
    {
        id    = "repFactions",
        label = "Reputations",
        parent = "rep",
        icon  = IC("reputations"),
        headerHeight = 32,
        fields = {},
        transposed = true,
        defaultSort = { field = "factionOrder", asc = true },
    },
}

local function SectionWithId(id)
    for _, s in ipairs(SECTIONS) do if s.id == id then return s end end
end

-- The Reputations layout (#566): one row per faction when the player chose it.
-- This computer only: repLayout is not in the settings sync's registry.
local function RepByFaction()
    return AltStableConfig ~= nil and AltStableConfig.repLayout == "factions"
end

-- The sections with a sidebar button: not a view of another (#543).
function viewStrip.NavSections()
    local out = {}
    for _, s in ipairs(SECTIONS) do if not s.parent then out[#out + 1] = s end end
    return out
end

-- The sidebar button a section lights: its parent's, for a view.
function viewStrip.Nav(section)
    return section and (section.parent or section.id)
end

-- The section a sidebar button opens: Skills, the view last shown this
-- session (a Lua value, never saved).
function viewStrip.Entry(section)
    if viewStrip.last and viewStrip.last.parent == section.id then return viewStrip.last end
    -- Reputations opens in the layout the player chose, kept between sessions (#566).
    if section.id == "rep" and RepByFaction() then return SectionWithId("repFactions") or section end
    return section
end

-- Build a lookup: field → column def, used when building section col lists
local function BuildFieldLookup()
    local t = {}
    for _, col in ipairs(AltStable.Columns) do
        t[col.field] = col
    end
    return t
end

-- field -> column definition. Built once: AltStable.Columns is complete when
-- this file loads (Columns.lua appends the factions at load, earlier in the
-- .toc) and nothing changes it afterwards.
-- Reputations, one row per faction (#566). The frozen column is the faction,
-- wider than Name so "Theramore Expeditionary Force" reads whole, sorted in the
-- game's order (the REPUTATIONS index each row carries). The scrolling columns
-- are the characters, made per build like the Cooldowns view's (colsByField).
local repView = {
    colsByField = {},
    FACTION_COL = { label = "Faction", field = "factionOrder", width = 200, align = "LEFT",
                    type = "name", sortFirstAsc = true,
                    orderWords = { "in the game's order", "reversed" } },
}

local columnByField
local function ColumnFor(field)
    columnByField = columnByField or BuildFieldLookup()
    -- A cooldown's column (#543) is made when found, so it isn't in the list,
    -- and neither is a character's column in Reputations by faction (#566).
    return columnByField[field] or AltStable.Cooldowns.ColumnForField(field)
        or repView.colsByField[field]
        or (field == repView.FACTION_COL.field and repView.FACTION_COL or nil)
end

------------------------------------------------------------
-- State
------------------------------------------------------------

local frame
local sidebarBtns    = {}
local activeSection  = SECTIONS[1]
local scrollableCols = {}   -- columns for the current section

local headerButtons  = {}
local frozenHeader
local frozenScroll
local frozenBodyContent
local frozenRows = {}
local headerScroll
local headerContent
local bodyScroll
local bodyContent
local hScrollBar
local totalsBar
local rows = {}

-- Row pools keyed by section id so we reuse without SetParent(nil). A pool is
-- rebuilt when its section's columns change (AltStable.RowPoolFor).
local rowPools         = {}   -- rowPools[sectionId] = { rows={}, frozenRows={}, signature }

-- Only created when devMode is on (see the ROSTER (DEV) block below), so every
-- use must be nil-guarded. Declared here rather than in the block: it was a
-- block-local while the options OnShow handler read it as a global, so with
-- devMode off the panel threw on every open.
local optModelDebugCheck

local displayList = {}
local sortColumn  = "level"
local sortAsc     = false
local collapsed   = {}

local totalChars = 0
local totalLevel = 0
local totalGold  = 0
-- Characters whose money is UNREADABLE (secret, see Compat.lua). File scope,
-- like the totals above: BuildDisplayList counts them and UpdateTotalsBar reads
-- the count, and a local in the first would read as a nil global in the second.
local goldUnknown = 0
local totalPlayed, playedUnknown = 0, 0   -- seconds, and characters not read yet (#378)
-- Characters the user has hidden (#21). Same file scope, same reason: counted
-- in BuildDisplayList, reported by UpdateTotalsBar.
local hiddenCount = 0

local FROZEN_WIDTH
local NAME_COL_WIDTH

local function ComputeFrozenWidth()
    NAME_COL_WIDTH = AltStable.Columns[1].width
    FROZEN_WIDTH   = 10 + NAME_COL_WIDTH + 6
end

------------------------------------------------------------
-- The camera showcase
--
-- LibShowcase-1.0 (..\LibShowcase, embedded like LibGlass: .pkgmeta external,
-- loaded by the TOC right after LibGlass). It is AltStable's own presentation,
-- extracted: the camera swings round to the character's front, pushes it left
-- of the sheet (test_cameraOverShoulder, with CameraKeepCharacterCentered and
-- CameraReduceUnexpectedMovement cleared - #25), optionally orbits, and hides
-- the game UI Alt+Z style with the sheet and GameTooltip lifted above it.
-- Every route out restores everything: close, Escape/Alt+Z, combat, logout,
-- zoning, and a crash (the capture rides in AltStableConfig and is put back at
-- the next login). Its docs/DESIGN.md has the guarantees.
--
-- What stays here is a thin adapter keeping AltStable's names: the options
-- still come from AltStableConfig (read at every open, as before), and the
-- callers - the sheet's OnShow/OnHide, CharacterMenu - are unchanged. The
-- camera is global, so the library has ONE owner at a time: if another addon
-- is presenting, opening the sheet simply shows no showcase.
--
-- r3 (#199): a Blizzard dialog or prompt (an invite, a ready check, a loot
-- roll) brings the game UI back, and the sheet stays open over it. Our own
-- prompts are never StaticPopups (Prompt.lua).
------------------------------------------------------------

local AltStableCameraPresentation = {}
AltStable.AltStableCameraPresentation = AltStableCameraPresentation

-- The window's strata (#658): Blizzard's own windows' (wow-ui-source, forever,
-- Mainline: the merchant, profession, bag and auction house windows are MEDIUM
-- and toplevel). Among them, whichever is clicked comes to the front. It was
-- DIALOG, above all of them whatever was clicked, and a player with a
-- profession window, a vendor and bags open kept moving it out of the way.
-- The character window (HIGH) stays above it, as above the merchant. Its own
-- popups, menus and windows keep their higher strata, so they open over it.
AltStable.WINDOW_STRATA = "MEDIUM"

-- In a block: SheetUI.lua's main chunk is close to Lua 5.1's 200-local limit.
do
    local function CameraDebug(msg)
        if not (AltStableConfig and AltStableConfig.worldCameraPresentationDebug) then return end
        if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
            DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable Camera]|r " .. tostring(msg or ""))
        end
    end

    -- r16 or newer, fully loaded. r3 is the first MINOR that never touches
    -- Blizzard's dialogs (and brings the UI back for them: onGameUIShown); r16
    -- the first with keepLiftedScale, which older MINORs' New rejects as an
    -- unknown option (#595). LibStub hands the newest copy loaded, so an older
    -- one here means a newer never loaded. Anything less: no showcase, never
    -- an error at load (IsSupported false).
    local NEEDS_MINOR = 16
    local lib, minor
    if LibStub then lib, minor = LibStub:GetLibrary("LibShowcase-1.0", true) end
    local Showcase
    if lib and minor and minor >= NEEDS_MINOR and lib.ready == minor then
        local ok, sc = pcall(lib.New, lib, {
            owner = "AltStable",
            -- A function: AltStableConfig is replaced when the SavedVariables load.
            db = function() return AltStableConfig end,
            debug = CameraDebug,
            -- AltStable's scale changed in Options while presented: the sheet
            -- keeps it when the UI comes back, rather than the scale recorded
            -- at the lift. While lifted it sets its scale in lifted terms
            -- (AltStable.RestingScale, #593), which this expects (#595).
            keepLiftedScale = true,
            -- Lifted, the sheet keeps its own strata. The library's default is
            -- DIALOG, the item search's: both toplevel, so a click on the sheet
            -- raised it over the results still open behind it (#702).
            anchorStrata = AltStable.WINDOW_STRATA,
            -- The library has already restored everything: the camera, the UI.
            -- Close the sheet too, whatever the reason - Escape or Alt+Z
            -- ("ui-shown") so one Escape does the whole thing, and combat,
            -- logout or a loading screen, where a sheet left open over a
            -- restored camera is a sheet nobody asked for any more.
            onForcedExit = function()
                local sheet = AltStableCameraPresentation.sheetFrame
                if sheet and sheet:IsShown() then sheet:Hide() end
            end,
            -- The library brought the UI back for a Blizzard dialog or prompt
            -- (an invite, a ready check, a loot roll). The sheet and the camera
            -- stay; the UI stays up until the sheet closes. Nothing to do.
            onGameUIShown = function(reason)
                CameraDebug("game UI shown: " .. tostring(reason))
            end,
        })
        if ok then Showcase = sc else CameraDebug("LibShowcase New failed: " .. tostring(sc)) end
    elseif lib then
        CameraDebug("LibShowcase-1.0 MINOR " .. tostring(minor) .. " is too old or half-loaded; no showcase")
    end
    AltStable.Showcase = Showcase

    -- The player's saved-view slot, before the library's login repair reads it
    -- (LibShowcase r12, #51; Codex review of #475). The repair runs at
    -- PLAYER_LOGIN and moves a player found on the saved view back to a view
    -- that follows; the slot otherwise reached the library only when the sheet
    -- opened, so a player on slot 3 was compared against the default 5, left
    -- stuck, and marked repaired for good. ADDON_LOADED comes after the
    -- SavedVariables load and before PLAYER_LOGIN. Only the slot: the rest of
    -- the options wait for the open, and EnsureConfigDefaults stays Core's.
    if Showcase then
        local slotFrame = CreateFrame("Frame")
        slotFrame:RegisterEvent("ADDON_LOADED")
        slotFrame:SetScript("OnEvent", function(self, _, name)
            if name ~= "AltStable" then return end
            self:UnregisterEvent("ADDON_LOADED")
            Showcase.opts.savedViewSlot = tonumber(AltStableConfig and AltStableConfig.worldCameraSavedViewSlot)
        end)
        AltStable._test = AltStable._test or {}
        AltStable._test.showcaseSlotFrame = slotFrame
    end

    -- AltStableConfig -> the instance's options, at every open. Unset or
    -- non-numeric values fall back exactly as the old _GetConfig did (the library
    -- clamps to the same ranges and falls back to the same defaults; the two that
    -- differ from the library's are given here).
    local function SyncOptions()
        AltStableConfig = AltStableConfig or {}
        if AltStable.EnsureConfigDefaults then AltStable.EnsureConfigDefaults() end
        local c, o = AltStableConfig, Showcase.opts
        o.enterDuration   = tonumber(c.worldCameraEnterDuration)
        o.exitDuration    = tonumber(c.worldCameraExitDuration)
        o.zoom            = tonumber(c.worldCameraZoomPreset)
        o.shoulderRef     = tonumber(c.worldCameraShoulderZoomReference) or 6.2
        o.mountedZoom     = tonumber(c.worldCameraMountedZoomPreset)
        o.mountedShoulder = tonumber(c.worldCameraMountedShoulderOffset) or 8.0
        o.forceMounted    = c.worldCameraForceMountedPresentation == true
        o.yawOffset       = tonumber(c.worldCameraYawOffset)
        o.yawDegrees      = tonumber(c.worldCameraYawDegrees)
        o.savedViewSlot   = tonumber(c.worldCameraSavedViewSlot)
        o.shoulderMult    = tonumber(c.worldCameraShoulderMult) or 1.0
        o.orbit           = c.worldCameraContinuousOrbit == true
        o.orbitSpeed      = tonumber(c.worldCameraOrbitSpeed)
        -- Alt+Z-style clean showcase (default on), unless this open asked to
        -- keep the game UI up: a shortcut on a Blizzard window, which hiding
        -- the UI would close (the bank's OnHide ends the visit, #440).
        o.hideUI          = c.hideGameUIOnPresentation ~= false and not AltStable._keepGameUIOnOpen
        o.salute          = c.enableWorldCameraSalute == true
        -- LibShowcase MINOR 4's hideWorldNames: the "show name" CVars off
        -- while presenting, each put back as it was by every route out
        -- (its docs/DESIGN.md, "World names"; measured 70338). Not nameplates.
        o.hideWorldNames  = c.hideWorldNamesOnPresentation ~= false
        return c.enableWorldCameraPresentation ~= false
    end
    AltStable._test = AltStable._test or {}
    AltStable._test.SyncShowcaseOptions = function() return Showcase and SyncOptions() end

    -- Enter may present with the game UI still UP (r3): a Blizzard dialog or a
    -- prompt was already open, and hiding the UI would have lost it. Nothing
    -- here assumes it is hidden - IsGameUIHidden says.
    function AltStableCameraPresentation:Enter()
        if not Showcase or not SyncOptions() then return end
        return Showcase:Enter(self.sheetFrame)
    end
    function AltStableCameraPresentation:Exit(reason) if Showcase then return Showcase:Exit(reason) end end
    function AltStableCameraPresentation:ForceRestore(reason) if Showcase then return Showcase:ForceRestore(reason) end end
    function AltStableCameraPresentation:HideGameUI() if Showcase then return Showcase:HideGameUI(self.sheetFrame) end end
    function AltStableCameraPresentation:RestoreGameUI() if Showcase then return Showcase:RestoreGameUI() end end
    function AltStableCameraPresentation:IsSupported()
        return Showcase ~= nil
           and type(SaveView) == "function" and type(SetView) == "function" and type(GetCameraZoom) == "function"
           and type(CameraZoomIn) == "function" and type(CameraZoomOut) == "function"
    end

    -- The old fields, read-only, from the library (for /run debugging and tests):
    -- active, mode, capture (this addon's presentation only) and uiHidden.
    setmetatable(AltStableCameraPresentation, { __index = function(_, k)
        if not Showcase then return nil end
        local cam = lib.state.cam
        if k == "active" then return Showcase:IsActive() end
        if k == "uiHidden" then return Showcase:IsGameUIHidden() end
        if k == "mode" then return Showcase:IsActive() and cam.mode or nil end
        if k == "capture" then return Showcase:IsActive() and cam.capture or nil end
    end })

    AltStable._test = AltStable._test or {}
    AltStable._test.CENTRING_CVARS = Showcase and lib.CENTRING_CVARS or {}
    AltStable._test.CameraPresentation = AltStableCameraPresentation

    -- Anything that must stay visible while the game UI is hidden has to be lifted
    -- out from under UIParent - no strata makes a child of a hidden parent draw.
    -- The sheet and GameTooltip are lifted by the showcase; this is the same door
    -- for everything else (the character menu). Idempotent in both directions.
    -- Our prompts (Prompt.lua) need no lift: they are parented to nothing.
    function AltStable.IsGameUIHidden()
        return Showcase ~= nil and Showcase:IsGameUIHidden() == true
    end

    -- `strata`: where it goes, FULLSCREEN_DIALOG unless said. The menus and
    -- prompts are there; a window they open over (the item search, #503) asks
    -- for DIALOG, between the sheet and them, or its menus come up under it.
    function AltStable.LiftAboveHiddenUI(frame, state, strata)
        if not (frame and Showcase) then return end
        if state then Showcase:Lift(frame, strata or "FULLSCREEN_DIALOG") else Showcase:Drop(frame) end
    end

    -- Suppress the "enable this experimental feature?" popup a test_* CVar write
    -- raises. The library does it before each of its own writes. Since r3 it is
    -- never given back (re-registering it was measured to taint): it stays off
    -- until the next /reload.
    AltStable.SuppressExperimentalCVarPopup = Showcase and lib.SuppressExperimentalCVarPopup
        or function() end
end

------------------------------------------------------------
-- Open animation
--
-- Plays a short fade-in + tiny scale-up when the AltStable window
-- becomes visible. Independent of the camera presentation so users can
-- toggle them separately. Self-cleans on completion; final values are
-- forced to (alpha=1, scale=user scale) so an interrupted animation
-- can never leave the frame in a half-transparent / shrunk state.
------------------------------------------------------------

-- The sheet's scale at rest: AltStable's, times UIParent's effective scale
-- while it has no parent. The presentation lifts it out from under UIParent
-- (LibShowcase's Lift) and gives it that effective scale to keep its size, and
-- a fade or an Options change that set AltStable's scale alone dropped the UI
-- scale: 1.55 times bigger at the owner's (#593).
function AltStable.RestingScale(f)
    local s = (AltStableConfig and AltStableConfig.scale) or 1.0
    if f and f.GetParent and f:GetParent() == nil and UIParent then
        s = s * (UIParent:GetEffectiveScale() or 1)
    end
    return s
end

local OpenAnimRunner
local function PlayOpenAnimation(targetFrame)
    if not (AltStableConfig and AltStableConfig.enableOpenAnimation) then
        return
    end
    if not targetFrame then return end

    -- From 96% of the resting scale to all of it, the resting scale read at
    -- each step: the presentation lifting the sheet out from under UIParent,
    -- or dropping it back, mid-fade changes it (#593).
    local START = 0.96
    local duration = 0.22

    OpenAnimRunner = OpenAnimRunner or CreateFrame("Frame")
    OpenAnimRunner:Hide()
    OpenAnimRunner.elapsed = 0
    -- Recorded on the runner so the fade can be COMPLETED from outside, which
    -- is what FinishOpenAnimation below needs. In the closure alone, the only
    -- thing that could end this animation was the animation itself. Before
    -- the first write, which is then a fade's, not a resting scale (#563).
    OpenAnimRunner.target = targetFrame
    OpenAnimRunner.finalScale = AltStable.RestingScale(targetFrame)

    targetFrame:SetAlpha(0)
    targetFrame:SetScale(OpenAnimRunner.finalScale * START)
    OpenAnimRunner:SetScript("OnUpdate", function(self, dt)
        self.elapsed = (self.elapsed or 0) + (dt or 0)
        local p = math.min(1, self.elapsed / duration)
        local eased = p * p * (3 - 2 * p) -- smoothstep
        self.finalScale = AltStable.RestingScale(targetFrame)
        targetFrame:SetAlpha(eased)
        targetFrame:SetScale(self.finalScale * (START + (1 - START) * eased))
        if p >= 1 then
            AltStable.FinishOpenAnimation()
        end
    end)
    OpenAnimRunner:Show()
end
AltStable._PlayOpenAnimation = PlayOpenAnimation

-- Snap the opening fade to its end, now, and return whether there was one.
--
-- This exists because the fade OWNS the sheet's alpha for 0.22 seconds, and
-- something else borrows that alpha: the portrait capture hides the sheet by
-- zeroing it and writes back whatever it found. Start a capture inside the
-- fade and the value it finds is 0, or a third of the way up - the fade then
-- finishes at 1 on its own, and the capture's restore puts the stale number
-- back. A sheet that is shown and completely invisible, with nothing on screen
-- to explain it.
--
-- Two owners of one property need an order, not a race. Anything about to
-- borrow the alpha finishes the fade first, so what it reads is the settled
-- value - which is also what the player would have seen a fifth of a second
-- later anyway.
function AltStable.FinishOpenAnimation()
    -- `target` is the flag, and the only one: it is set when a fade starts and
    -- cleared here when one ends, including when the fade ends by itself. A
    -- second condition on the runner's shown-ness would be a different answer
    -- to the same question, reachable only if the two ever disagreed - which
    -- is a state nothing creates, so no test could pin it.
    local runner = OpenAnimRunner
    if not runner or not runner.target then return false end

    -- Marked over before the last writes, so what they set counts as the
    -- resting scale (the column dividers are sized from it, #563).
    local target = runner.target
    runner.target = nil
    runner:SetScript("OnUpdate", nil)
    runner:Hide()
    target:SetAlpha(1)
    runner.finalScale = AltStable.RestingScale(target)   -- where it is now (#593)
    target:SetScale(runner.finalScale)
    return true
end

------------------------------------------------------------
-- The addon's icon: the group of figures from the client's Who tab.
--
-- A FILE ID, because the client gave no path for it. Found with the probe's
-- /asicon on the LFG frame's side tabs: the tab is the `common-sidetab` atlas
-- and the art inside it is this, set by id with no atlas and no filename.
--
-- IT CANNOT BE VALIDATED. Measured on 1.60.1.70009:
--
--     /run local t=UIParent:CreateTexture() t:SetTexture(999999999)
--          print(t:GetTexture(), t:GetTextureFileID())
--     999999999   999999999
--
-- A file id is stored, not resolved: a nonsense one is echoed straight back. So
-- "set it and check whether it took" is a check that can never fire, and an
-- earlier version of this had a fallback behind exactly such a check - green
-- tests, and a blank minimap button the day the id changes.
--
-- SO THE FALLBACK IS DRAWN, NOT DECIDED. The old icon sits on a lower layer and
-- the file id is drawn over it. The same measurement says an id the client does
-- not have draws NOTHING, which is precisely what makes this work: if 8197123
-- ever stops resolving, the layer beneath shows through and the button is the
-- old icon rather than empty. No check, no branch, nothing to be wrong about.
--
-- This only holds while the Who-tab art is OPAQUE - transparent pixels in it
-- would show the old icon through at all times, which is a present defect
-- traded for a hypothetical one. Checked on the minimap button, 2026-09-26: the
-- art covers the underlay completely, no bleed-through. Worth re-checking if
-- the id is ever changed for a different texture.
--
-- If the icon ever does revert, /asicon on the Who tab gives the new id. (That
-- command arrives with #82 and is not on main yet.)
local ROSTER_ICON_FILE_ID = 8197123
local ROSTER_ICON_UNDERLAY = "Interface\\Icons\\INV_Misc_GroupNeedMore"

-- Draws both layers onto a button. Returns the two textures, so a test can see
-- that the underlay is really there and really underneath.
local function ApplyRosterIcon(btn)
    if not btn or not btn.CreateTexture then return nil end

    -- The underlay is Interface\Icons\ art: 64x64 with a border baked in,
    -- which is why it is trimmed by 8%.
    local under = btn:CreateTexture(nil, "BACKGROUND")
    under:SetTexture(ROSTER_ICON_UNDERLAY)
    if under.SetTexCoord then under:SetTexCoord(0.08, 0.92, 0.08, 0.92) end

    -- The Who tab art is NOT trimmed. It is UI art from inside a sidetab and
    -- has no border margin, so the same 8% would shave the outer figures off
    -- the group.
    local over = btn:CreateTexture(nil, "ARTWORK")
    over:SetTexture(ROSTER_ICON_FILE_ID)
    if over.SetTexCoord then over:SetTexCoord(0, 1, 0, 1) end

    return over, under
end

-- Not on the public namespace: one caller in this file, plus tests. The
-- convention here is _PlayOpenAnimation and the _test seam, not AltStable.Foo
-- for an internal.
AltStable._test = AltStable._test or {}
AltStable._test.ApplyRosterIcon = ApplyRosterIcon
AltStable._test.ROSTER_ICON_FILE_ID = ROSTER_ICON_FILE_ID
AltStable._test.ROSTER_ICON_UNDERLAY = ROSTER_ICON_UNDERLAY

------------------------------------------------------------
-- Minimap button
--
-- Minimal LibDBIcon-style button. No external lib dependency to keep the
-- TOC unchanged. Position is stored as an angle around the minimap, so a
-- single number survives between sessions. Left-click toggles the sheet,
-- right-click opens config, drag repositions around the minimap edge.
------------------------------------------------------------

local minimapBtn

-- How far past the minimap edge the button centre sits, in minimap-frame
-- units. Tuned by eye against a 31px button inside a 54px tracking border:
-- lower it if the button floats, raise it if the ring art clips. No claim
-- here about what any library uses - LibDBIcon is not vendored, so that would
-- be an unverifiable number to tune against.
local MINIMAP_BUTTON_CLEARANCE = 10

-- Half the minimap's width, used only when the frame reports no size yet.
-- Measured on this client (build 1.60.1.69913): Minimap is 198 x 198, so 99.
-- The value this replaces was 70 - half of CLASSIC's 140px minimap - which
-- plus the clearance above reconstructed exactly the 80 radius that put the
-- button inside the ring. A fallback has to fail towards the client we are
-- actually on.
local MINIMAP_FALLBACK_RADIUS = 99

local function PositionMinimapButton()
    if not minimapBtn or not Minimap then return end
    AltStableConfig.minimapButton = AltStableConfig.minimapButton or {}
    local angle = tonumber(AltStableConfig.minimapButton.angle) or 200
    local rads = math.rad(angle)

    -- Measure the ring instead of assuming it. The old hardcoded 80 was a
    -- Classic number: that minimap is 140px across, so 70 + clearance landed
    -- the button just outside the edge. The Mainline minimap this client
    -- ships is bigger, so 80 fell INSIDE the map. Reading the live frame
    -- tracks whatever size the client (or the player's UI scale) gives us.
    --
    -- The button is a child of Minimap, so these are already in the same
    -- coordinate space - no scale conversion needed. Width and height are read
    -- separately so a minimap FRAME that is not square still tracks its own
    -- edge on each axis.
    --
    -- This places on an ellipse, which is the right answer for the round
    -- minimap this client ships and for any rectangular frame. It is NOT a
    -- square-minimap solution: a reskin that makes the map square leaves a
    -- button at 45 degrees short of the corner and therefore inside the map.
    -- LibDBIcon handles that with GetMinimapShape() and a per-quadrant
    -- diagonal clamp; if a square reskin ever matters here, that is the
    -- mechanism to copy rather than widening this.
    local w, h = Minimap:GetWidth() or 0, Minimap:GetHeight() or 0
    local rx = (w > 0 and w / 2 or MINIMAP_FALLBACK_RADIUS) + MINIMAP_BUTTON_CLEARANCE
    local ry = (h > 0 and h / 2 or MINIMAP_FALLBACK_RADIUS) + MINIMAP_BUTTON_CLEARANCE

    minimapBtn:ClearAllPoints()
    minimapBtn:SetPoint("CENTER", Minimap, "CENTER", rx * math.cos(rads), ry * math.sin(rads))
end

local function CreateMinimapButton()
    if minimapBtn or not Minimap then return end
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.minimapButton = AltStableConfig.minimapButton or {}

    local btn = CreateFrame("Button", "AltStableMinimapButton", Minimap)
    btn:SetSize(31, 31)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel((Minimap:GetFrameLevel() or 0) + 8)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")
    btn:SetMovable(true)

    -- Two layers: see ApplyRosterIcon. The lower one is the old icon, showing
    -- through only if the file id above it ever stops resolving.
    local icon, underIcon = ApplyRosterIcon(btn)
    for _, t in ipairs({ icon, underIcon }) do
        t:SetSize(20, 20)
        t:SetPoint("CENTER", btn, "CENTER", 0, 1)
    end

    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(54, 54)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)

    local highlight = btn:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    highlight:SetBlendMode("ADD")
    highlight:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
    highlight:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)

    btn:SetScript("OnDragStart", function(self)
        self.isDragging = true
        self:SetScript("OnUpdate", function(s)
            local mx, my = Minimap:GetCenter()
            if not mx then return end
            local px, py = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            if scale and scale > 0 then
                px, py = px / scale, py / scale
                local angle = math.deg(math.atan2(py - my, px - mx))
                AltStableConfig.minimapButton = AltStableConfig.minimapButton or {}
                AltStableConfig.minimapButton.angle = angle
                -- Fires every frame of a drag. OnConfigChanged is empty today;
                -- whatever fills it later must be cheap or debounce.
                AltStable.OnConfigChanged("minimapButton")
                PositionMinimapButton()
            end
        end)
    end)
    btn:SetScript("OnDragStop", function(self)
        self.isDragging = nil
        self:SetScript("OnUpdate", nil)
    end)

    btn:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            if AltStable.OpenConfig then AltStable.OpenConfig() end
        else
            if AltStable.ShowSheet then AltStable.ShowSheet() end
        end
    end)

    btn:SetScript("OnEnter", function(self)
        if self.isDragging then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("AltStable")
        GameTooltip:AddLine("|cffffffffLeft-click|r toggle window", 1, 1, 1)
        GameTooltip:AddLine("|cffffffffRight-click|r options", 1, 1, 1)
        GameTooltip:AddLine("|cffaaaaaaDrag|r reposition", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    minimapBtn = btn
    AltStable._minimapButton = btn
    PositionMinimapButton()

    -- The minimap can be resized after we place the button (UI scale changes,
    -- another addon reskinning the cluster). Follow it rather than stranding
    -- the button at the old radius.
    --
    -- Recorded rather than silently swallowed: without the flag, a client
    -- where this throws is indistinguishable from one that simply never
    -- resized. `/dump AltStable._minimapButton._followsResize` answers it.
    if type(Minimap.HookScript) == "function" then
        btn._followsResize =
            pcall(Minimap.HookScript, Minimap, "OnSizeChanged", PositionMinimapButton)
    else
        btn._followsResize = false
    end

    if AltStableConfig.minimapButton.hide then
        btn:Hide()
    end
end

function AltStable.SetMinimapButtonShown(show)
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.minimapButton = AltStableConfig.minimapButton or {}
    AltStableConfig.minimapButton.hide = not show
    AltStable.OnConfigChanged("minimapButton")
    if not minimapBtn then
        if show then CreateMinimapButton() end
        return
    end
    if show then minimapBtn:Show() else minimapBtn:Hide() end
end

-- Build on PLAYER_LOGIN (Minimap is guaranteed to exist by then) and again
-- on first sheet creation, in case any addon manager loads us late.
do
    local mmInit = CreateFrame("Frame")
    mmInit:RegisterEvent("PLAYER_LOGIN")
    mmInit:SetScript("OnEvent", function(self)
        self:UnregisterAllEvents()
        if AltStable.EnsureConfigDefaults then AltStable.EnsureConfigDefaults() end
        CreateMinimapButton()
    end)
end

------------------------------------------------------------
-- Helpers
------------------------------------------------------------


-- AltStableDB is flat, keyed by guid: that is what Scanner, Core and Config all
-- write and read. The AltTracker-era "db.characters" sub-table this used to fall
-- back to is written by nothing here, and the branch made the sheet read the
-- store differently from every other file - which would have shown hidden
-- characters filtered out of the grid while the restore list in Options found
-- no records at all.
local function GetCharacterStore()
    if type(AltStableDB)~="table" then return {} end
    return AltStableDB
end

-- The laid-out column widths (#150); see SpreadColumns.
local colWidths, colWidthsKey = {}, ""

local function GetScrollableWidth()
    local padding=6; local total=10
    for _, col in ipairs(scrollableCols) do total=total+col.width+padding end
    return total
end

------------------------------------------------------------
-- Build scrollable column list for a section
------------------------------------------------------------

-- The sheet's groups (Options): by ruleset, i.e. realm - on Forever each realm
-- is a ruleset - on unless turned off; by faction, off unless turned on.
local function GroupsByRealm()
    return not (AltStableConfig and AltStableConfig.sheetGroupByRealm == false)
end
local function GroupsByFaction()
    return (AltStableConfig and AltStableConfig.sheetGroupByFaction) == true
end
-- The columns each tab hides (#378): { ["tab.field"] = true }, chosen with
-- the title bar's Columns button (#523). Hiding only hides: the data is still read and
-- synced, so a column is current when it comes back. Per tab, so Level hidden
-- on Gear stays on Account Summary.
local function HiddenColumns()
    local t = AltStableConfig and AltStableConfig.sheetHiddenColumns
    return type(t) == "table" and t or {}
end
-- A key means "the player reversed this column's default" (#508 part 2): for
-- most columns, hidden; for one hidden by default (col.defaultHidden:
-- Location, Guild Rank), shown. Still a set of true keys, as the column menu
-- and the settings sync (PREFS) store and compare it: a false is dropped by
-- both, so it could never say "shown".
local function ColumnOn(section, col)
    local flipped = HiddenColumns()[section.id .. "." .. col.field] == true
    if col.defaultHidden then return flipped end
    return not flipped
end

-- A character's faction as the groups use it: the scanner's English tag
-- (UnitFactionGroup), or "Unknown" for a record from before it was stored.
local function FactionGroupOf(char)
    local f = char and char.faction
    if f == "Alliance" or f == "Horde" then return f end
    return "Unknown"
end

-- #21. Hiding is filtered HERE, at render time, and nowhere else: the record
-- still syncs, still updates, and still goes out to peers. Config.lua owns the
-- state (per account, keyed by guid).
local function IsHidden(char)
    if not AltStable.IsCharacterHidden then return false end
    return AltStable.IsCharacterHidden(char.guid)
end

-- #69. The "show hidden" toggle changes WHAT THE GRID LISTS and nothing else.
--
-- Two predicates, not one, and the split is the whole point: IsHidden still
-- decides the totals and the "(N hidden)" count, so those mean the same thing
-- whether the toggle is on or off. Folding the toggle into IsHidden would have
-- made switching a view silently change the account's reported gold.
-- Above EligibleColumns, which lists the Cooldowns view's columns by it (#543).
--
-- #680: another ruleset's character, with "Show only this ruleset's
-- characters" on, is never listed. It isn't hidden, so Show hidden doesn't
-- bring it back; the totals leave it out too (CharacterTotals).
local function OnOtherRuleset(char)
    return AltStable.IsCharacterOnOtherRuleset and AltStable.IsCharacterOnOtherRuleset(char.guid, char) or false
end

local function ListedUnfiltered(char)
    if OnOtherRuleset(char) then return false end
    if not IsHidden(char) then return true end
    return AltStable.IsShowingHidden and AltStable.IsShowingHidden() or false
end

-- The filter (#513, Filter.lua), as a function of a character, or nil when it
-- is off or the open tab isn't the sheet's own: a plugin lists who it always
-- did, and the footer under it counts them all.
local function ActiveFilter()
    local F = AltStable.Filter
    if F and activeSection.fields and F.On() then return F.Matches end
    return nil
end

local function ShouldShowInGrid(char)
    if not ListedUnfiltered(char) then return false end
    local matches = ActiveFilter()
    return matches == nil or matches(char)
end

-- The characters the filter lets through, as one string; nil with none on.
-- Has mail and the others change with the clock, so the view strip's tick
-- compares this with what the columns were last built from.
local function FilterMembers()
    if not ActiveFilter() then return nil end
    local guids = {}
    for guid, char in pairs(GetCharacterStore()) do
        if type(char) == "table" and char.name and ShouldShowInGrid(char) then guids[#guids + 1] = tostring(guid) end
    end
    table.sort(guids)
    return table.concat(guids, ",")
end

-- Whether the open tab can list this character at all: the Cooldowns view only
-- lists who has a cooldown, or a profession with one (#543, #545).
local function EligibleForTab(char)
    return not activeSection.cdFields or AltStable.Cooldowns.Listed(char)
end

-- Who a filtered footer totals: the characters listed above it, so on the
-- Cooldowns view not the ones it never lists. nil with no filter: everyone.
local function FooterFilter()
    local matches = ActiveFilter()
    if not matches then return nil end
    return function(char) return matches(char) and EligibleForTab(char) end
end

-- Whether the open tab would list somebody if the filter were cleared: an
-- empty grid is only the filter's doing then.
local function FilterLeavesOut()
    local matches = ActiveFilter()
    if not matches then return false end
    for _, char in pairs(GetCharacterStore()) do
        if type(char) == "table" and char.name and ListedUnfiltered(char)
           and EligibleForTab(char) and not matches(char) then
            return true
        end
    end
    return false
end

-- Reputations by faction (#566): the characters the grid would list (named,
-- not hidden unless Show hidden is on), grouped as the grid groups them, by
-- name within a group. Group collapse is a character-row thing: ignored here,
-- so nobody listed is ever left out.
local function RepViewCharacters()
    local chars = {}
    for _, c in pairs(GetCharacterStore()) do
        if type(c) == "table" and c.name and ShouldShowInGrid(c) then chars[#chars + 1] = c end
    end
    local byRealm, byFaction = GroupsByRealm(), GroupsByFaction()
    -- Ruleset, then faction (the agreed order; Codex review of #574).
    local function Key(c)
        return (byRealm and tostring(AltStable.RulesetOf(c) or "") or "") .. "\031"
            .. (byFaction and FactionGroupOf(c) or "")
    end
    table.sort(chars, function(a, b)
        local ka, kb = Key(a), Key(b)
        if ka ~= kb then return ka < kb end
        if (a.name or "") ~= (b.name or "") then return (a.name or "") < (b.name or "") end
        return tostring(a.guid) < tostring(b.guid)
    end)
    return chars
end
AltStable._test.RepViewCharacters = RepViewCharacters

-- Reputations by faction (#566): the factions some of `chars` hold, in the
-- game's order, BEFORE the hidden ones are taken out (the Columns menu lists
-- them all, so the last hidden one can come back).
local function RepHeldFactions(chars)
    local has = {}
    for _, c in ipairs(chars) do
        for k in pairs(c) do
            if type(k) == "string" and k:find("^rep_%d+$") then has[k] = true end
        end
    end
    local out = {}
    for i, r in ipairs(AltStable.REPUTATIONS) do
        local f = AltStable.RepField(r.id)
        if has[f] then out[#out + 1] = { id = r.id, field = f, label = r.label, order = i } end
    end
    return out
end

-- One character's column: headed by the first name ("Name Surname" on
-- Forever), class-coloured, grey for a hidden one shown by Show hidden; the
-- full name in the header's tooltip, the character itself for its right-click.
local function RepCharColumn(char)
    local name = char.name or ""
    local first = name:match("^(%S+)") or name
    local label = IsHidden(char) and ("|cff808080" .. first .. "|r")
        or (AltStable.ClassColor(char.class) .. first .. "|r")
    local about = {}
    if char.level then about[#about + 1] = "Level " .. char.level end
    local class = AltStable.ClassDisplayName and AltStable.ClassDisplayName(char)
    if class and class ~= "" then about[#about + 1] = class end
    return { label = label, field = "c_" .. tostring(char.guid), width = 60, align = "CENTER",
             type = "rep", char = char,
             headerTip = name .. (#about > 0 and ("  |cffaaaaaa" .. table.concat(about, " ") .. "|r") or "") }
end

-- Every column a tab can show, in order, before the player's choice: the
-- column menu lists these, and the grid shows the ones not hidden.
local function EligibleColumns(section)
    local out = {}
    -- Reputations by faction (#566): a column per listed character, made now.
    if section.transposed then
        wipe(repView.colsByField)
        for _, c in ipairs(RepViewCharacters()) do
            local col = RepCharColumn(c)
            repView.colsByField[col.field] = col
            out[#out + 1] = col
        end
        return out
    end
    -- The Cooldowns view (#543): a column per cooldown a listed character has.
    if section.cdFields then
        for _, key in ipairs(AltStable.Cooldowns.KeysInUse(GetCharacterStore(), ShouldShowInGrid)) do
            out[#out + 1] = AltStable.Cooldowns.Column(key)
        end
        return out
    end
    local fields = section.fields
    if section.repFields then
        fields = {}
        for _, f in ipairs(section.fields) do fields[#fields+1] = f end
        for _, f in ipairs(AltStable.RepFieldsInUse(GetCharacterStore())) do fields[#fields+1] = f end
    end
    -- With the realm groups off, nothing says where a character is: the
    -- Ruleset column goes in after Race, on every tab. Faction groups don't
    -- say it either.
    -- After the Race slot even when Race itself is hidden.
    local ungrouped = not GroupsByRealm()
    -- A skill only some characters have (Lockpicking, Comprehension; #565)
    -- is offered once a character the grid lists has a rank in it.
    local function Recorded(field)
        for _, char in pairs(GetCharacterStore()) do
            -- Named, as the grid lists only named records (Codex review of #570).
            if type(char) == "table" and char.name and (tonumber(char[field]) or 0) > 0
               and ShouldShowInGrid(char) then
                return true
            end
        end
        return false
    end
    for _, field in ipairs(fields) do
        local col = ColumnFor(field)
        -- A column whose data comes from a plugin (Spec, #506) is offered
        -- only while that plugin is loaded.
        if col and col.available and not col.available() then col = nil end
        if col and col.whenRecorded and not Recorded(col.field) then col = nil end
        -- A width that follows a setting (World Buffs).
        if col and col.widthOf then col.width = col.widthOf() end
        if col then out[#out + 1] = col end
        if field == "race" and ungrouped then out[#out + 1] = ColumnFor("ruleset") end
    end
    return out
end

local function BuildScrollableColsForSection(section)
    wipe(scrollableCols)
    viewStrip.builtFor = FilterMembers()
    for _, col in ipairs(EligibleColumns(section)) do
        if ColumnOn(section, col) then scrollableCols[#scrollableCols + 1] = col end
    end
end

function viewStrip.FilterMoved() return viewStrip.builtFor ~= FilterMembers() end

------------------------------------------------------------
-- Choosing the columns (#378): the title bar's Columns button (#523)
------------------------------------------------------------

-- Shows or hides one column of one tab. A fresh table each time, so the
-- change is seen (and, with settings sync on, stamped) as one.
function AltStable.SetColumnShown(sectionId, field, shown)
    local copy = {}
    for k, v in pairs(HiddenColumns()) do if v == true then copy[k] = true end end
    -- The key reverses the default (ColumnOn): shown, for a column hidden by default.
    local col = ColumnFor(field)
    local flipped
    if col and col.defaultHidden then flipped = shown else flipped = not shown end
    copy[sectionId .. "." .. field] = flipped and true or nil
    AltStable.KeepSheetFit(sectionId, function() AltStable.SetConfigValue("sheetHiddenColumns", copy) end)
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

-- Every column of one tab shown again, or of every tab when sectionId is nil.
function AltStable.ShowAllColumns(sectionId)
    local copy = {}
    if sectionId then
        local prefix = sectionId .. "."
        for k, v in pairs(HiddenColumns()) do
            if v == true and k:sub(1, #prefix) ~= prefix then copy[k] = true end
        end
    end
    -- A column hidden by default is shown by its key (ColumnOn).
    for _, section in ipairs(SECTIONS) do
        if (not sectionId or section.id == sectionId) and section.fields then
            for _, field in ipairs(section.fields) do
                local col = ColumnFor(field)
                if col and col.defaultHidden then copy[section.id .. "." .. field] = true end
            end
        end
    end
    AltStable.SetConfigValue("sheetHiddenColumns", copy)
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

-- Every faction shown again (#566), in both Reputations layouts: only the
-- rep.rep_<id> choices are cleared, so the character layout's hidden Class,
-- Race or Level stay hidden.
function AltStable.ShowAllFactions()
    local copy = {}
    for k, v in pairs(HiddenColumns()) do
        if v == true and not k:find("^rep%.rep_%d+$") then copy[k] = true end
    end
    AltStable.SetConfigValue("sheetHiddenColumns", copy)
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

-- A check mark, bright for a shown column and faint for a hidden one: the
-- texture's own vertex colour (the |T escape's last three numbers).
local CHECK_ON  = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:255:255:255|t "
local CHECK_OFF = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:60:60:60|t "
AltStable._test.ColumnChecks = function() return CHECK_ON, CHECK_OFF end

-- The column menu of a tab, frame-free: a title, Name (always shown), each
-- column the tab can show with its mark, then "Show all columns".
local function ColumnMenuEntries(section)
    -- Reputations' layout (#566), first in both of its views.
    local layout = (section.id == "rep" or section.transposed)
        and { id = "__layout", text = (section.transposed and CHECK_ON or CHECK_OFF) .. "One row per faction" }
    -- By faction: the layout, then every faction a listed character holds,
    -- hidden ones included so they can come back, then Show all factions.
    -- No character entries: characters are hidden from their menu, as anywhere.
    if section.transposed then
        local out = { { title = true, text = "Reputations: factions and characters" }, layout,
                      { title = true, text = "Factions" } }
        local hidden, any = HiddenColumns(), false
        for _, h in ipairs(RepHeldFactions(RepViewCharacters())) do
            local on = hidden["rep." .. h.field] ~= true
            out[#out + 1] = { id = h.field, text = (on and CHECK_ON or CHECK_OFF) .. h.label }
        end
        for k, v in pairs(hidden) do
            if v == true and k:find("^rep%.rep_%d+$") then any = true end
        end
        out[#out + 1] = { id = "__allFactions", text = "Show all factions", disabled = not any,
                          why = (not any) and "Every faction is shown." or nil }
        return out
    end
    local out = { { title = true, text = (section.label or section.id) .. " columns" } }
    if layout then out[#out + 1] = layout end
    out[#out + 1] = { id = "__name", text = CHECK_ON .. AltStable.Columns[1].label, disabled = true,
                      why = "Always shown." }
    for _, col in ipairs(EligibleColumns(section)) do
        out[#out + 1] = { id = col.field, text = (ColumnOn(section, col) and CHECK_ON or CHECK_OFF) .. col.label }
    end
    -- From what is saved for the tab, not what the menu lists: a hidden
    -- Ruleset stays saved while the realm groups are on and it isn't listed
    -- (Codex review of #494), and Show all clears it all the same.
    -- A key of a column hidden by default means shown: not a hidden one. And
    -- such a column with no key is hidden, though nothing is saved for it.
    local anyHidden, prefix = false, section.id .. "."
    for k, v in pairs(HiddenColumns()) do
        if v == true and k:sub(1, #prefix) == prefix then
            local col = ColumnFor(k:sub(#prefix + 1))
            if not (col and col.defaultHidden) then anyHidden = true end
        end
    end
    for _, col in ipairs(EligibleColumns(section)) do
        if col.defaultHidden and not ColumnOn(section, col) then anyHidden = true end
    end
    out[#out + 1] = { id = "__all", text = "Show all columns", disabled = not anyHidden,
                      why = (not anyHidden) and "Every column of this tab is shown." or nil }
    return out
end
AltStable._test.ColumnMenuEntries = ColumnMenuEntries

-- The menu stays open while columns are picked, and closes with Escape or a
-- click outside. It belongs to the tab it was opened on: after a tab switch a
-- pick changes nothing and the menu closes. Hung under `anchor` (the Columns
-- button), which hears `onClose` when it goes.
local function OpenColumnMenu(anchor, onClose)
    local section = activeSection
    if not (section and section.fields) or not AltStable.ShowMenu then return false end
    return AltStable.ShowMenu(ColumnMenuEntries(section), function(id)
        if activeSection ~= section then return end
        if id == "__layout" then
            AltStable.SetRepLayout(not section.transposed)
            return
        end
        if id == "__allFactions" then
            AltStable.ShowAllFactions()
            return
        end
        -- By faction, an entry is a faction: the character layout's own choice (#566).
        if section.transposed then
            AltStable.SetColumnShown("rep", id, HiddenColumns()["rep." .. id] == true)
            return
        end
        if id == "__all" then
            AltStable.ShowAllColumns(section.id)
            return
        end
        local col = ColumnFor(id)
        if col then AltStable.SetColumnShown(section.id, id, not ColumnOn(section, col)) end
    end, function()
        if activeSection ~= section then return nil end
        return ColumnMenuEntries(section)
    end, { anchor = anchor, onClose = onClose })
end
AltStable._test.OpenColumnMenu = OpenColumnMenu

-- The Filter button's menu (#513), on the same terms: it stays open while
-- picking, and belongs to a sheet tab.
function AltStable.OpenFilterMenu(anchor, onClose)
    local F = AltStable.Filter
    if not (F and activeSection.fields and AltStable.ShowMenu) then return false end
    local function Entries()
        if not activeSection.fields then return nil end
        local chars = {}
        for _, c in pairs(GetCharacterStore()) do
            if type(c) == "table" and c.name and ListedUnfiltered(c) then chars[#chars + 1] = c end
        end
        return F.MenuEntries(chars, CHECK_ON, CHECK_OFF)
    end
    return AltStable.ShowMenu(Entries(), F.Pick, Entries, { anchor = anchor, onClose = onClose })
end

------------------------------------------------------------
-- Display list
------------------------------------------------------------

-- The distinct accounts a set of characters came from, sorted.
--
-- Its own function so it can be tested as itself: the group header printed
-- "(Account: Default)" for the life of the addon because the item never
-- carried an account at all, and the fix is worth an assertion that does not
-- depend on getting a whole display list to build.
--
-- A SET, because a realm can hold characters from more than one account -
-- which is the entire point of the sync feature - and because the same account
-- appearing on nine characters is one account, not nine.
local function CollectAccounts(chars)
    local seen, out = {}, {}
    for _, c in ipairs(chars or {}) do
        local a = c and c.account
        if a ~= nil and a ~= "" then
            a = tostring(a)
            if not seen[a] then
                seen[a] = true
                out[#out + 1] = a
            end
        end
    end
    -- Sorted NUMERICALLY when they are numbers, which they are: the scanner
    -- writes AltStableConfig.accountNumber, validated as a whole number from a
    -- three-digit box. A plain sort is a string sort, so accounts 2 and 10 read
    -- "(Accounts: 10, 2)" - and the test only ever used 1 and 2, which string
    -- and numeric order agree on.
    --
    -- Falls back to comparing as text when either side is not a number, so a
    -- hand-edited profile holding something odd still sorts predictably rather
    -- than erroring mid-render.
    table.sort(out, function(a, b)
        local na, nb = tonumber(a), tonumber(b)
        if na and nb then return na < nb end
        return a < b
    end)
    return out
end

AltStable._test = AltStable._test or {}
AltStable._test.CollectAccounts = CollectAccounts

------------------------------------------------------------
-- Sorting (#160)
------------------------------------------------------------

local DEFAULT_SORT_FIELD, DEFAULT_SORT_ASC = "level", false


-- What a character is sorted by, for a column - or nil, which always sorts
-- LAST, in both directions: unreadable gold, an unmet faction, no guild. A
-- number column reads a number and a text column a non-empty string, decided
-- per COLUMN: choosing per pair (the old tostring fallback) can form a cycle -
-- 2 < 10 as numbers, "10" < "11" < "2" as text - and table.sort then misorders
-- or raises "invalid order function".
local function SortValue(char, col, now)
    -- The column's own sortValue when it has one (level, rested XP, class and
    -- race: see Columns.lua), else the stored field. `now` is the sort's one
    -- reading of the clock, for a cooldown (#543).
    local v
    if col.sortValue then v = col.sortValue(char, now) else v = char[col.field] end
    if col.sortText then
        if type(v) == "number" then v = tostring(v) end
        if type(v) ~= "string" or v == "" then return nil end
        return v
    end
    return tonumber(v)
end

-- Case-insensitive, three-way: <0, 0, >0. The client's own (SortUtil, Mainline
-- FrameXML) compares UTF-8 by locale; the fallback is for a client without it.
local function CompareText(x, y)
    if SortUtil and SortUtil.CompareUtf8i then return SortUtil.CompareUtf8i(x, y) end
    x, y = x:lower(), y:lower()
    if x < y then return -1 elseif x > y then return 1 end
    return 0
end

-- The order of the rows. Values are read ONCE, up front - the rested estimate
-- reads the clock, and a value that moved during the sort would break it.
-- A three-way result is turned into a boolean explicitly: 0 and -1 are both
-- TRUE in Lua, so returning one would make every pair "less". Equal values go
-- to the old tiebreak: item level, highest first, then name.
local function SortComparator(chars, field, asc, now)
    local col = ColumnFor(field)
    local key = {}
    now = now or time()
    if col then
        for _, c in ipairs(chars) do key[c] = SortValue(c, col, now) end
    end
    local text = col and col.sortText
    return function(a, b)
        local va, vb = key[a], key[b]
        if va ~= nil and vb ~= nil then
            local d
            if text then d = CompareText(va, vb)
            elseif va < vb then d = -1
            elseif va > vb then d = 1
            else d = 0 end
            if d ~= 0 then
                if asc then return d < 0 end
                return d > 0
            end
        elseif va ~= nil then
            return true
        elseif vb ~= nil then
            return false
        end
        local i1, i2 = tonumber(a.ilvl) or 0, tonumber(b.ilvl) or 0
        if i1 ~= i2 then return i1 > i2 end
        return (a.name or "") < (b.name or "")
    end
end
AltStable._test.SortComparator = SortComparator

-- Each tab keeps its own sort. For this session always; across sessions while
-- "Remember sort order" is on (default), in AltStableConfig.sheetSort:
--   { [sectionId] = { field = "money", asc = false } }
local sectionSorts = {}

local function RememberSortOrder()
    return not (AltStableConfig and AltStableConfig.rememberSortOrder == false)
end

local function StoredSort(sectionId)
    if not RememberSortOrder() then return nil end
    local all = AltStableConfig and AltStableConfig.sheetSort
    local s = type(all) == "table" and all[sectionId]
    if type(s) == "table" and type(s.field) == "string" and type(s.asc) == "boolean" then
        return s
    end
end

-- The current sort, as the tab's own. Not for a plugin: it has no columns.
local function SaveSort(section)
    if not section or section._isPlugin then return end
    sectionSorts[section.id] = { field = sortColumn, asc = sortAsc }
    if not RememberSortOrder() then return end
    local copy = {}
    if type(AltStableConfig) == "table" and type(AltStableConfig.sheetSort) == "table" then
        for k, v in pairs(AltStableConfig.sheetSort) do copy[k] = v end
    end
    copy[section.id] = { field = sortColumn, asc = sortAsc }
    AltStable.SetConfigValue("sheetSort", copy)
end

-- Every tab's sort this session, saved: for "Remember" being switched on.
local function SaveSessionSorts()
    local copy = {}
    for id, s in pairs(sectionSorts) do copy[id] = { field = s.field, asc = s.asc } end
    AltStable.SetConfigValue("sheetSort", copy)
end

-- Whether `field` can order the active tab's rows: Name always, otherwise a
-- sortable column the tab is showing. A faction no character has any more is
-- not one, and neither is a column of another tab.
local function SortFieldValid(field)
    if type(field) ~= "string" then return false end
    -- The frozen column: Name, or the faction in Reputations by faction (#566).
    if activeSection and activeSection.transposed then
        if field == repView.FACTION_COL.field then return true end
    elseif field == AltStable.Columns[1].field then return true end
    for _, col in ipairs(scrollableCols) do
        if col.field == field then return col.sortable ~= false end
    end
    return false
end

-- Level, highest first, unless the tab says otherwise: the Cooldowns view has
-- no Level column, and sorts by name (#543).
local function DefaultSort(section)
    local d = section and section.defaultSort
    if d then return d.field, d.asc end
    return DEFAULT_SORT_FIELD, DEFAULT_SORT_ASC
end

local function ResetSortIfInvalid()
    if not SortFieldValid(sortColumn) then
        sortColumn, sortAsc = DefaultSort(activeSection)
    end
end

-- The tab's sort on arrival: this session's, else the saved one, else level,
-- highest first - whichever still names a column it has.
local function LoadSortFor(section)
    local s = sectionSorts[section.id]
    if not s then
        s = StoredSort(section.id)
        -- A sort restored at login is this tab's for the session from here on,
        -- as one made by a click is: turning "Remember" off clears the saved
        -- ones, and the tab must keep it all the same (#162 review).
        if s then sectionSorts[section.id] = { field = s.field, asc = s.asc } end
    end
    if s then sortColumn, sortAsc = s.field, s.asc
    else sortColumn, sortAsc = DefaultSort(section) end
    ResetSortIfInvalid()
end
AltStable._test.SortState = function() return sortColumn, sortAsc end
-- A new login, as far as sorting goes: this session's per-tab sorts forgotten.
AltStable._test.ForgetSessionSorts = function() wipe(sectionSorts) end
AltStable._test.DisplayList = function() return displayList end

-- The rows: a record per faction held by a listed character (the columns' own
-- characters) and not hidden with the character layout's own choice
-- (rep.rep_<id>), carrying each character's standing and progress under that
-- character's column field, so the rep cell reads them as it reads its own.
-- Sorted in the game's order, or by one character's standing (unmet last
-- either way, ties in the game's order). With nothing to show, the reason.
local function BuildFactionRows()
    local chars = {}
    for _, col in ipairs(scrollableCols) do if col.char then chars[#chars + 1] = col.char end end
    local held = RepHeldFactions(chars)
    local hidden = HiddenColumns()
    local rows = {}
    for _, h in ipairs(held) do
        if hidden["rep." .. h.field] ~= true then
            local rec = { isFaction = true, name = h.label, factionOrder = h.order, factionField = h.field }
            local vf, mf = AltStable.RepProgressFields(h.id)
            for _, col in ipairs(scrollableCols) do
                local c = col.char
                if c then
                    rec[col.field], rec[col.field .. "_v"], rec[col.field .. "_max"] = c[h.field], c[vf], c[mf]
                end
            end
            rows[#rows + 1] = rec
        end
    end
    local field, asc, byOrder = sortColumn, sortAsc, sortColumn == repView.FACTION_COL.field
    table.sort(rows, function(a, b)
        if not byOrder then
            local va, vb = tonumber(a[field]), tonumber(b[field])
            if va and vb then
                if va ~= vb then
                    if asc then return va < vb end
                    return va > vb
                end
            elseif va then return true
            elseif vb then return false end
            return a.factionOrder < b.factionOrder
        end
        if asc then return a.factionOrder < b.factionOrder end
        return a.factionOrder > b.factionOrder
    end)
    for _, rec in ipairs(rows) do displayList[#displayList + 1] = { kind = "faction", data = rec } end

    if #chars == 0 and FilterLeavesOut() then
        repView.emptyText = AltStable.Filter.EMPTY
    elseif #chars == 0 then
        repView.emptyText = "No characters are shown."
            .. ((hiddenCount or 0) > 0 and " Show hidden characters from the footer." or "")
    elseif #held == 0 then
        repView.emptyText = "No reputation recorded yet for the characters shown. "
            .. "Log in on a character to record its reputations."
    elseif #rows == 0 then
        repView.emptyText = "Every faction is hidden. Columns > Show all factions."
    else
        repView.emptyText = nil
    end
end
AltStable._test.RepView = repView
AltStable._test.RepHeldFactions = RepHeldFactions

-- What the footer says, into the locals above. Its own function: a plugin tab
-- opening counts everyone again, with no list of ours to build (#513).
local function CountTotals()
    -- Totals reflect every character in the DB EXCEPT the hidden ones. A
    -- hidden character is meant to be gone from the sheet, and a total that
    -- still counted it would be the one place it kept showing up - so the
    -- footer reports how many were left out instead.
    --
    -- Everything else counts, including low-level bank alts: they hold gold,
    -- and the total is expected to match other addons (ElvUI, etc.) that count
    -- them.
    -- A character whose money is UNREADABLE (secret, see Compat.lua) has no
    -- money field at all. Counting it as zero would present the sum as the
    -- whole account's gold while silently leaving one character out, so the
    -- footer says how many are missing instead.
    --
    -- Computed by AltStable.CharacterTotals (Core.lua), which the public
    -- GetTotals() also returns (#123): a bar showing "total gold" and this
    -- footer cannot disagree if there is one piece of arithmetic behind both.
    -- Internal on purpose - the footer must not depend on a function other
    -- addons can see and overwrite.
    --
    -- With the filter on (#513), only who it lets through: the footer is the
    -- total of the rows above it, and says of how many (UpdateTotalsBar).
    local t = AltStable.CharacterTotals(FooterFilter())
    totalChars, totalLevel = t.characters, t.levels
    totalGold = t.money + (t.mail or 0)   -- gold in the mail too (#604): its hover says how much
    goldUnknown, hiddenCount = t.unknown, t.hidden
    totalPlayed, playedUnknown = t.played, t.playedUnknown
    viewStrip.filteredOut = t.others   -- nil with no filter
end

local function BuildDisplayList()
    wipe(displayList)
    local store = GetCharacterStore()
    CountTotals()

    -- Reputations by faction (#566): a row per faction, not per character.
    -- The footer above is the characters' as on every tab.
    if activeSection.transposed then
        BuildFactionRows()
        return
    end

    local allChars = {}
    for _, char in next, store do
        -- ShouldShowInGrid, not IsHidden: this is the LIST. The totals above
        -- and the iLvl average below deliberately still use IsHidden.
        -- The Cooldowns view lists the characters with a cooldown, or with a
        -- profession that has one (#543, #545): AltStable.Cooldowns.Listed.
        if type(char)=="table" and char.name and ShouldShowInGrid(char)
        and EligibleForTab(char) then
            table.insert(allChars, char)
        end
    end
    viewStrip.listed = activeSection.cdFields and #allChars or nil   -- for the footer
    -- One reading of the clock for the sort and the count it is recorded at: a
    -- cooldown coming up between two readings would leave the recorded count
    -- ahead of the order, and the clock would skip the re-sort (Codex review of #544).
    local now = time()
    table.sort(allChars, SortComparator(allChars, sortColumn, sortAsc, now))
    -- The Cooldowns view's clock re-sorts when this count changes (#543):
    -- recorded at every sort, a data refresh's too (Codex review of #544).
    if activeSection.cdFields then
        viewStrip.sortedReady = AltStable.Cooldowns.ReadyCount(store, ShouldShowInGrid, now)
    end

    -- Grouped by realm unless the player turned it off (Options, "Group
    -- characters by realm"), and by faction when they turned that on. Both:
    -- one header per realm and faction. Neither: one list, in the sort order
    -- alone, with no headers - and no collapsed group hiding anyone.
    local byRealm, byFaction = GroupsByRealm(), GroupsByFaction()
    if not byRealm and not byFaction then
        for _, char in ipairs(allChars) do
            table.insert(displayList, { kind = "char", data = char })
        end
        return
    end

    -- Groups come in the order their first character sorts, as the realms
    -- always have. A ruleset group holds every realm of that ruleset; its
    -- realms are named in the header's tooltip.
    local groupOrder, groupChars, groupOf = {}, {}, {}
    for _, char in ipairs(allChars) do
        local ruleset = byRealm and AltStable.RulesetOf(char) or nil
        local faction = byFaction and FactionGroupOf(char) or nil
        local key = ruleset and faction and (faction .. "\031" .. ruleset) or ruleset or faction
        local g = groupOf[key]
        if not g then
            g = { ruleset = ruleset, faction = faction, realms = {}, seen = {} }
            groupOf[key], groupChars[key] = g, {}
            table.insert(groupOrder, key)
        end
        local realm = char.realm
        if ruleset and type(realm) == "string" and realm ~= "" and not g.seen[realm] then
            g.seen[realm] = true
            g.realms[#g.realms + 1] = realm
        end
        table.insert(groupChars[key], char)
    end
    for _, key in ipairs(groupOrder) do
        local chars=groupChars[key]; local sumLvl=0; local sumGold=0
        for _, c in ipairs(chars) do
            sumLvl=sumLvl+(c.level or 0); sumGold=sumGold+(c.money or 0)   -- nil = unreadable; the footer counts those
        end
        -- Which accounts this group's characters came from.
        --
        -- The group header has always printed "(Account: Default)" because the
        -- item never carried an account at all - `item.account` was nil for
        -- every group ever rendered, and "Default" was the fallback rather than
        -- a value. It was a placeholder that shipped.
        --
        -- A SET, not one value: a realm can hold characters from more than one
        -- account, which is the entire point of the sync feature.
        local g = groupOf[key]
        table.sort(g.realms)
        table.insert(displayList,{kind="group",key=key,
            ruleset=g.ruleset,realms=g.ruleset and g.realms or nil,faction=g.faction,count=#chars,
            accounts=CollectAccounts(chars),
            sumLevel=sumLvl,sumGold=sumGold,collapsed=collapsed[key]})
        if not collapsed[key] then
            for _, char in ipairs(chars) do
                table.insert(displayList,{kind="char",data=char})
            end
        end
    end
end

------------------------------------------------------------
-- Row pool management (no SetParent — safe)
------------------------------------------------------------

local function CountVisibleRows()
    return math.max(1, math.floor(bodyScroll:GetHeight()/ROW_HEIGHT)+2)
end

local function EnsureRows(needed)
    local pool = AltStable.RowPoolFor(rowPools, activeSection.id, scrollableCols)
    -- Scrollable rows
    if #pool.rows < needed then
        for i=#pool.rows+1, needed do
            local row = AltStable.CreateRow(bodyContent, ROW_HEIGHT, scrollableCols)
            pool.rows[i]=row
            row:SetPoint("TOPLEFT",bodyContent,"TOPLEFT",0,-((i-1)*ROW_HEIGHT))
            row:SetPoint("RIGHT",bodyContent,"RIGHT",0,0)
        end
    end
    -- Frozen rows
    if #pool.frozenRows < needed then
        for i=#pool.frozenRows+1, needed do
            local frow = AltStable.CreateFrozenRow(frozenBodyContent, ROW_HEIGHT, NAME_COL_WIDTH)
            pool.frozenRows[i]=frow
            frow:SetPoint("TOPLEFT",frozenBodyContent,"TOPLEFT",0,-((i-1)*ROW_HEIGHT))
            frow:SetWidth(FROZEN_WIDTH)
        end
    end
    rows      = pool.rows
    frozenRows= pool.frozenRows
end

local function HideAllRows()
    -- Hide rows from ALL pools so only active section is visible
    for _, pool in pairs(rowPools) do
        for _, row   in ipairs(pool.rows)       do row:Hide()  end
        for _, frow  in ipairs(pool.frozenRows) do frow:Hide() end
    end
end

local function UpdateRows()
    HideAllRows()
    -- The Cooldowns view with nobody to list says how cooldowns get there (#543).
    -- A filter that leaves nobody says so (#513), on any tab of the sheet.
    if viewStrip.SetEmpty and not activeSection.transposed then
        local filtered = #displayList == 0 and FilterLeavesOut()
        viewStrip.SetEmpty(filtered or (activeSection.cdFields and #displayList == 0),
                           filtered and AltStable.Filter.EMPTY or nil)
    end
    -- Reputations by faction with nothing to show says why, and what fixes it (#566).
    if viewStrip.SetEmpty and activeSection.transposed then
        viewStrip.SetEmpty(repView.emptyText ~= nil, repView.emptyText)
    end
    local needed=CountVisibleRows()
    EnsureRows(needed)
    local offset=bodyScroll:GetVerticalScroll()
    local firstIndex=math.floor(offset/ROW_HEIGHT)+1
    for i=1, needed do
        local item=displayList[firstIndex+i-1]
        local row=rows[i]; local frow=frozenRows[i]
        if not row or not frow then break end
        -- Each pooled pair at the place of the entry it shows (#566, Codex):
        -- the scroll frames move the content by the offset, so a row left at
        -- its own slot showed entry firstIndex+i-1 where entry i belongs - one
        -- row skipped per row scrolled, and the bottom blank past the pool.
        -- Unseen while a roster rarely scrolled; the faction view does.
        local y = -((firstIndex + i - 2) * ROW_HEIGHT)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", bodyContent, "TOPLEFT", 0, y)
        row:SetPoint("RIGHT", bodyContent, "RIGHT", 0, 0)
        frow:ClearAllPoints()
        frow:SetPoint("TOPLEFT", frozenBodyContent, "TOPLEFT", 0, y)
        if item then
            if item.kind=="group" then
                AltStable.RenderGroupRow(row,item)
                AltStable.RenderFrozenGroupRow(frow,item)
            elseif item.kind=="faction" then
                AltStable.RenderFactionRow(row,item.data,firstIndex+i-1,scrollableCols)
                AltStable.RenderFrozenFactionRow(frow,item.data,firstIndex+i-1)
            else
                AltStable.RenderRow(row,item.data,firstIndex+i-1,scrollableCols)
                AltStable.RenderFrozenCharRow(frow,item.data,firstIndex+i-1)
            end
        else
            -- Beyond the last data row but still inside the visible body
            -- area. Paint a filler row in the alternating-bg color so the
            -- table reads as continuing past the last alt — instead of
            -- leaving a dead block the user can see through to the world.
            -- index passed to renderer continues the alternating pattern
            -- from the last real row.
            local fillerIndex = firstIndex + i - 1
            AltStable.RenderFillerRow(row, fillerIndex)
            AltStable.RenderFrozenFillerRow(frow, fillerIndex)
        end
    end
end

------------------------------------------------------------
-- Scroll sizing
------------------------------------------------------------

local GOLD_ICON_SM = "|TInterface\\MoneyFrame\\UI-GoldIcon:13:13:2:0|t"

local function UpdateTotalsBar()
    if not totalsBar then return end
    local ar, ag, ab = AltStable.GetAccentRGB()
    local accentHex = string.format("|cff%02x%02x%02x", ar*255, ag*255, ab*255)

    -- The Reputations tab used to replace the totals bar entirely with the
    -- standing legend (E/R/H/F/N/U/X/-), which dropped the char/level/gold
    -- totals shown on every other tab. The footer now stays consistent across
    -- all tabs; the standing key lives in the faction column header tooltips
    -- instead (see REP_STANDING_LEGEND in BuildHeaders). Issue #8.

    -- Compute iLvl average across visible characters
    local totalIlvl, ilvlCount = 0, 0
    local store = GetCharacterStore()
    local matches = FooterFilter()
    for _, char in next, store do
        if type(char)=="table" and char.name and not IsHidden(char) and not OnOtherRuleset(char)
        and (matches == nil or matches(char)) then
            if char.ilvl and char.ilvl > 0 then
                totalIlvl = totalIlvl + char.ilvl
                ilvlCount  = ilvlCount  + 1
            end
        end
    end
    local avgIlvlStr = ""
    if ilvlCount > 0 then
        -- Rounded, like the iLvl column (FormatItemLevel in RowRenderer.lua).
        avgIlvlStr = string.format("|cffaaaaaa%d|r avg iLvl", math.floor(totalIlvl / ilvlCount + 0.5))
    end

    -- The Cooldowns view lists only who has a cooldown or a profession with
    -- one: beside the count of everyone, 5 rows of 13 looked like a fault (#702).
    local listed = viewStrip.on and viewStrip.listed
    local listedStr = (listed and listed ~= totalChars) and ("(" .. listed .. " listed)  ") or ""
    -- Filtered (#513): "Total for 4 of 12 chars", so the sums beside it are
    -- never taken for the whole account's.
    local charsStr = accentHex .. totalChars .. "|r |cffaaaaaa chars  "
    if viewStrip.filteredOut then
        charsStr = "|cffaaaaaaTotal for |r" .. accentHex .. totalChars .. "|r |cffaaaaaaof "
            .. (totalChars + viewStrip.filteredOut) .. " chars  "
    end
    totalsBar.left:SetText(
        charsStr .. listedStr ..
        accentHex .. totalLevel .. "|r |cffaaaaaa total levels|r")
    -- Time played (#378), the characters it knows; like gold, the ones not
    -- read yet are counted, not taken as nothing.
    local playedStr = ""
    if totalPlayed > 0 and AltStable.FormatPlayedShort then
        playedStr = "|cffaaaaaa" .. AltStable.FormatPlayedShort(totalPlayed) .. " played|r"
        if playedUnknown > 0 then
            playedStr = playedStr .. " |cffff8800(" .. playedUnknown .. " unknown)|r"
        end
    end
    if totalsBar.mid then
        totalsBar.mid:SetText(avgIlvlStr .. ((avgIlvlStr ~= "" and playedStr ~= "") and "   " or "") .. playedStr)
    end
    local goldNote = (goldUnknown > 0)
        and ("  |cffff8800(" .. goldUnknown .. " unknown)|r") or ""
    totalsBar.right:SetText(
        "|cffaaaaaa" .. math.floor(totalGold/10000) .. GOLD_ICON_SM .. " total gold|r"
        .. goldNote)

    -- The hidden note, now a button (#69). Dim, and left of the gold: it is not
    -- a warning, it is a reminder that the numbers beside it describe fewer
    -- characters than the database holds.
    --
    -- Shown when there ARE hidden characters OR while the toggle is on. The
    -- second half is not belt and braces: unhide the last hidden character
    -- while listing them and the button would otherwise vanish with the
    -- preference still set, so the next character hidden would silently stay
    -- on screen with no control in sight to explain why.
    local btn = totalsBar.hiddenBtn
    if btn then
        local showing = AltStable.IsShowingHidden and AltStable.IsShowingHidden() or false
        if hiddenCount > 0 or showing then
            btn.label:SetText(showing
                and ("|cffffd100(" .. hiddenCount .. " hidden, listed - not counted)|r")
                or  ("|cff808080(" .. hiddenCount .. " hidden)|r"))
            btn:SetWidth(math.max(1, btn.label:GetStringWidth() or 1))
            btn:Show()
        else
            btn:Hide()
        end
    end
end

-- The footer counted and drawn again on its own, for a plugin tab opening: the
-- filter (#513) isn't about its list.
function AltStable.RefreshFooter()
    CountTotals()
    UpdateTotalsBar()
end

------------------------------------------------------------
-- Layout-aware scrollbar visibility.
--
-- Single source of truth: this function decides BOTH scrollbar visibility
-- and scroll-frame anchors. Frame sizing (ComputeContentSize) reads the
-- same flags via _layoutNeedsHScroll / _layoutNeedsVScroll on the frame.
--
-- Rules (from the spec):
--   - No vertical scrollbar gutter unless content exceeds visible area.
--   - No horizontal scrollbar unless columns exceed visible width.
--   - When a scrollbar is visible, reserve only enough space for it.
------------------------------------------------------------

local SCROLLBAR_GUTTER_W = 18  -- width of vertical scrollbar + a 2px breathing edge
-- The OptionsSliderTemplate slider thumb visually extends ~6px above its
-- nominal frame bounds. A 14px gutter wasn't enough; the thumb peeked into
-- the body area as a dark square (most visible on h-scrollable sections
-- like Gear Progression). 20 puts the thumb cleanly below the body row.
local HSCROLL_GUTTER_H   = 20

local ApplyContentAnchors
AltStable._test.ApplyContentAnchors = function(...) return ApplyContentAnchors(...) end
function ApplyContentAnchors(needsH, needsV)
    -- Single source of truth for content-area anchors. Header, body, and
    -- frozen scrolls all use the SAME right offset, so the column header
    -- never extends beyond the body grid (and vice versa).
    --
    --   needsH: leave room at the bottom for the horizontal scrollbar
    --   needsV: leave room on the right for the vertical scrollbar
    local footerTop  = (AltStable.LAYOUT.FOOTER_HEIGHT or 22) + 1   -- +1 for the totals border line
    local bodyBot    = footerTop + (needsH and HSCROLL_GUTTER_H or 0)
    local rightInset = needsV and SCROLLBAR_GUTTER_W or 2

    -- The left edges hang off the SIDEBAR's edge rather than a fixed offset
    -- from the window (#150), so the grid follows the sidebar while it
    -- animates between full and compact. The sidebar's top-right is the
    -- window's (SIDEBAR_WIDTH, -TITLE_H) and its bottom-right (SIDEBAR_WIDTH,
    -- 1); a frame with no sidebar yet uses those numbers directly.
    local sb = frame.sidebar
    local function Left(region, point, x, yFromTop, yFromBottom)
        if sb then
            if yFromTop then
                region:SetPoint(point, sb, "TOPRIGHT", x, yFromTop + TITLE_H)
            else
                region:SetPoint(point, sb, "BOTTOMRIGHT", x, yFromBottom - 1)
            end
        else
            region:SetPoint(point, frame, point, SIDEBAR_WIDTH + x, yFromTop or yFromBottom)
        end
    end

    bodyScroll:ClearAllPoints()
    Left(bodyScroll, "TOPLEFT", FROZEN_WIDTH, -BodyTopY())
    bodyScroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -rightInset, bodyBot)

    -- The reading surface spans the two viewports, so it is anchored WITH
    -- them. It used to be pinned once at frame creation, 36 from the bottom,
    -- while this bottom moves: 23 with no horizontal scrollbar and 43 with one.
    -- The 13px difference was invisible while every row painted an opaque band
    -- over it, and the moment the rows became lifts it was a strip of moving
    -- world under the last row. The top has the same problem in reverse - it
    -- was frozen at the header height of whichever section built the frame,
    -- and the taller ones poked the surface up into the header.
    -- Down to the FOOTER, not the viewport: the horizontal scrollbar sits on
    -- the backing, one surface from the header to the footer (#534; Codex
    -- review of #685: the 20-unit gutter showed bare glass).
    if AltStable._dataBG then
        AltStable._dataBG:ClearAllPoints()
        Left(AltStable._dataBG, "TOPLEFT", 0, -BodyTopY())
        AltStable._dataBG:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -rightInset, footerTop)
    end

    frozenScroll:ClearAllPoints()
    Left(frozenScroll, "TOPLEFT", 0, -BodyTopY())
    Left(frozenScroll, "BOTTOMLEFT", 0, nil, bodyBot)
    frozenScroll:SetWidth(FROZEN_WIDTH)

    -- Header right edge MUST equal body right edge — same rightInset.
    -- Without this, the last column header is clipped (no v-scroll) or
    -- overflows past the v-scrollbar (with v-scroll).
    -- Both header strips start below the Skills view strip when it shows (#543).
    if headerScroll then
        headerScroll:ClearAllPoints()
        Left(headerScroll, "TOPLEFT", FROZEN_WIDTH, -HeaderTopY())
        headerScroll:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -rightInset, -HeaderTopY())
        headerScroll:SetHeight(currentHeaderHeight)
    end
    if frozenHeader then
        frozenHeader:ClearAllPoints()
        Left(frozenHeader, "TOPLEFT", 0, -HeaderTopY())
    end

    -- Horizontal scrollbar uses the same right inset as the body so it
    -- never extends past the body's visible area (which would let its
    -- backdrop track peek out from under the bodyScroll's clip region).
    -- Y position is footerTop+1 (just above totals bar's top border line)
    -- so the slider's thumb texture, which extends above nominal bounds,
    -- still sits inside HSCROLL_GUTTER_H without intruding on body rows.
    if hScrollBar then
        hScrollBar:ClearAllPoints()
        Left(hScrollBar, "BOTTOMLEFT", 4, nil, footerTop + 1)
        hScrollBar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -rightInset,       footerTop + 1)
    end
end

-- The columns as LAID OUT (#150), which is not always their own widths.
--
-- A sheet tab sizes its window to its columns, so normally the two agree. When
-- the window is wider than that - maximized, or a plugin tab's size kept after
-- the sidebar collapsed - the grid used to stop where its columns did and
-- leave the rest of the window empty. The spare width is now shared out
-- across the columns in proportion to their own widths, so the table fills
-- the window; when the window fits them again they go back to their own.
--
-- Only ever WIDER: a window narrower than its columns scrolls, as before. And
-- the window is still sized from the columns' own widths (GetScrollableWidth),
-- never these, or every resize would grow it by what the last one spread.
local STRETCH_MIN = 8      -- a sliver of spare width is not worth re-placing every cell for

local function SpreadColumns(viewportW)
    local natural = GetScrollableWidth()
    -- Whole pixels: a fractional viewport (any scale but 1) would otherwise put
    -- every cell and divider on a sub-pixel x and blur the 1px lines.
    local extra = math.floor(viewportW or 0) - natural
    if extra < STRETCH_MIN then extra = 0 end
    local sum = 0
    for _, col in ipairs(scrollableCols) do sum = sum + col.width end
    local given = 0
    for i, col in ipairs(scrollableCols) do
        local add = 0
        if extra > 0 and sum > 0 then add = math.floor(extra * col.width / sum) end
        given = given + add
        colWidths[i] = col.width + add
    end
    -- What flooring left - under a pixel per column - goes a pixel at a time
    -- to the first columns, rather than all of it to the last one.
    for i = 1, math.min(extra - given, #scrollableCols) do
        colWidths[i] = colWidths[i] + 1
    end
    for i = #colWidths, #scrollableCols + 1, -1 do colWidths[i] = nil end
    colWidthsKey = table.concat(colWidths, ",")
    return natural + extra
end
AltStable._test.ColumnWidths = function() return colWidths end

-- The scrolling headers in column order (headerButtons, in the state block) and
-- the dividers between them: the ones in use, index for index with
-- scrollableCols. The pools hold every one ever made, reused by slot.
local headerDividers = {}
local headerPool, dividerPool = {}, {}
-- The frozen Name header. Kept OUT of headerButtons: that list must match
-- scrollableCols index for index, and it is wiped on every rebuild - which is
-- how the Name header, once in it, lost its sort indication for good.
local nameHeader

-- Headers and every pooled row of this tab, at the laid-out widths.
-- The header at `widths` (nil: the columns' own), by the same walk as the rows.
local function LayoutHeaders(widths)
    AltStable.WalkColumns(scrollableCols, widths, function(i, x, w, divX)
        local btn = headerButtons[i]
        if not btn then return end
        btn:ClearAllPoints(); btn:SetPoint("LEFT", x, 0); btn:SetWidth(w)
        if headerDividers[i] then
            headerDividers[i]:ClearAllPoints()
            headerDividers[i]:SetPoint("LEFT", divX, 0)
        end
    end)
end

-- Every column divider back to one physical pixel when the scale changed
-- (#563): a WoW UI scale or display change, or the sheet's own scale or
-- parent (AltStable's scale, the presentation's lift and drop). A divider is
-- sized when it's made, and a pooled one is kept for good.
function AltStable.ApplyHairlines()
    local w = AltStable.HairlineWidth()
    for _, div in pairs(dividerPool) do div:SetWidth(w) end
    for _, pool in pairs(rowPools) do
        for _, row in ipairs(pool.rows) do
            for _, div in ipairs(row.dividerPool or {}) do div:SetWidth(w) end
        end
    end
end

-- On every change of the sheet's scale or parent, except while the open fade
-- runs: it sets the scale every frame, and its end (FinishOpenAnimation, the
-- fade marked over first) sets the resting one, which sizes them once.
local function RefreshHairlines()
    if OpenAnimRunner and OpenAnimRunner.target then return end
    AltStable.ApplyHairlines()
end

local function LayoutColumns()
    LayoutHeaders(colWidths)
    local pool = AltStable.RowPoolFor(rowPools, activeSection.id, scrollableCols)
    for _, row in ipairs(pool.rows) do
        AltStable.LayoutRowCells(row, scrollableCols, colWidths, colWidthsKey)
    end
end
-- The tab shown, its frozen rows and its scroll frames, for the tests (#566).
AltStable._test.ActiveSection = function() return activeSection end
AltStable._test.FrozenRows = function() return frozenRows end
AltStable._test.HScrollBar = function() return hScrollBar end
AltStable._test.BodyScroll = function() return bodyScroll end
-- What was laid out, so a test can measure the headers and cells themselves.
AltStable._test.ColumnLayout = function()
    return scrollableCols, headerButtons, headerDividers,
           AltStable.RowPoolFor(rowPools, activeSection.id, scrollableCols).rows,
           bodyContent, headerContent
end

-- The World Buffs column counts down for the character being played, the only
-- one whose time runs: the rows are painted again when what its cell says
-- changes, or each second while that column sorts, by the sheet's own sort
-- (blanks last, collapsed groups counted). Never UpdateScroll, which would put
-- the scrollbars back to the start; but a character the clock takes out of the
-- filter (its mail expired) changes the footer and the length too, so then
-- the whole sheet refreshes, which keeps its place (as viewStrip.Tick).
function viewStrip.BuffTick()
    local shown = false
    if activeSection and activeSection.fields and not activeSection._isPlugin then
        for _, col in ipairs(scrollableCols) do if col.field == "worldBuffs" then shown = true end end
    end
    if not shown then viewStrip.buffText = nil; return end
    if viewStrip.FilterMoved() then AltStable.RefreshSheet(); return end
    local text = AltStable.WorldBuffs.Text(GetCharacterStore()[UnitGUID("player")] or {}) or ""
    local same = text == viewStrip.buffText
    viewStrip.buffText = text
    -- Nothing running, or nothing to see: the same text, and no order to keep.
    if same and (text == "" or sortColumn ~= "worldBuffs") then return end
    if sortColumn == "worldBuffs" then BuildDisplayList() end
    UpdateRows()
end

local function UpdateScroll()
    local totalH   = #displayList * ROW_HEIGHT
    local contentW = GetScrollableWidth()

    -- Two-pass layout. Pass 1 with no scrollbars assumed; if either flag
    -- comes back true, re-anchor with the correct gutters and re-measure.
    -- Two passes is enough: a v-scrollbar appearing makes the viewport
    -- narrower, which can flip h-scroll on, but at most one flip per axis.
    local function measure(needsH, needsV)
        ApplyContentAnchors(needsH, needsV)
        return contentW > bodyScroll:GetWidth(), totalH > bodyScroll:GetHeight()
    end

    local needsH, needsV = measure(false, false)
    if needsH or needsV then
        local h2, v2 = measure(needsH, needsV)
        if h2 ~= needsH or v2 ~= needsV then
            -- Pass 3 only when the second pass changed the answer (rare:
            -- v-scrollbar appearing made h-scroll suddenly necessary, etc.)
            needsH, needsV = h2, v2
            ApplyContentAnchors(needsH, needsV)
        end
    end

    local maxH = math.max(0, contentW - bodyScroll:GetWidth())

    -- Vertical scrollbar (auto-created by UIPanelScrollFrameTemplate)
    local vbar = _G["AltStableBodyScrollScrollBar"]
    if vbar then
        if needsV then vbar:Show() else vbar:Hide() end
    end

    -- Spare width goes to the columns. A grid that scrolls has none.
    contentW = SpreadColumns(bodyScroll:GetWidth())
    LayoutColumns()

    -- Sync content sizes
    bodyContent:SetSize(contentW,            math.max(totalH, bodyScroll:GetHeight()))
    frozenBodyContent:SetSize(FROZEN_WIDTH,  math.max(totalH, frozenScroll:GetHeight()))
    headerContent:SetSize(contentW,          currentHeaderHeight)

    -- Horizontal scrollbar visibility
    hScrollBar:SetMinMaxValues(0, maxH)
    hScrollBar:SetValue(0)
    -- Not while a plugin owns the body: a refresh (a sync, a scan) re-ran
    -- this and showed the grid's scrollbar over the plugin's panel, just above
    -- the footer - Roster's and Legacy's panels stop there (#373).
    if needsH and not activeSection._isPlugin then hScrollBar:Show() else hScrollBar:Hide() end

    -- Reset scroll positions
    headerScroll:SetHorizontalScroll(0)
    bodyScroll:SetHorizontalScroll(0)
    bodyScroll:SetVerticalScroll(0)
    frozenScroll:SetVerticalScroll(0)

    -- Publish flags so ComputeContentSize can size the frame to match
    if frame then
        frame._layoutNeedsHScroll = needsH
        frame._layoutNeedsVScroll = needsV
        -- Kept for the tab, for KeepSheetFit while another one is open.
        if viewStrip.AtOwnSize() then activeSection.vScroll = needsV end
    end
end

-- Put the grid back at a horizontal offset after UpdateScroll reset it,
-- clamped to the room the new layout has. The slider's OnValueChanged moves
-- the header and body with it. A sort or a refresh keeps the faction the
-- player scrolled to in view (Codex on #694: Reputations' text columns
-- scroll sooner since #534).
local function RestoreHorizontal(h)
    if not hScrollBar then return end
    local _, maxH = hScrollBar:GetMinMaxValues()
    hScrollBar:SetValue(math.max(0, math.min(tonumber(h) or 0, tonumber(maxH) or 0)))
end

------------------------------------------------------------
-- Header construction
------------------------------------------------------------

local COL_TOOLTIPS = {
    level="Level", ilvl="Item Level", played="Time played",
    gear_head="Head", gear_neck="Neck", gear_shoulder="Shoulders",
    gear_back="Back", gear_chest="Chest", gear_wrist="Wrists",
    gear_hands="Hands", gear_waist="Waist", gear_legs="Legs",
    gear_feet="Feet", gear_ring1="Ring 1", gear_ring2="Ring 2",
    gear_trinket1="Trinket 1", gear_trinket2="Trinket 2",
    gear_mainhand="Main Hand", gear_offhand="Off Hand", gear_ranged="Ranged",
}

-- Standing key for the reputation columns. Shown in each faction header's
-- hover tooltip (issue #8) so the footer can keep the normal char/level/gold
-- totals like every other tab. {letter, colorHex, name}.
local REP_STANDING_LEGEND = {
    { "E", "00ffff", "Exalted"    },
    { "R", "00ffcc", "Revered"    },
    { "H", "00ff00", "Honored"    },
    { "F", "66ff66", "Friendly"   },
    { "N", "ffffff", "Neutral"    },
    { "U", "ff6600", "Unfriendly" },
    { "X", "cc0000", "Hated"      },
    { "-", "aaaaaa", "Unknown"    },
}
-- Append the standing key to a tooltip that's already SetOwner'd + open.
local function AddRepStandingLegend(tt)
    tt:AddLine(" ", 1, 1, 1)
    for _, s in ipairs(REP_STANDING_LEGEND) do
        tt:AddLine("|cff" .. s[2] .. s[1] .. "|r  |cffcccccc" .. s[3] .. "|r", 1, 1, 1)
    end
end
-- For a faction's row in Reputations by faction (RowRenderer, #566).
AltStable.AddRepStandingLegend = AddRepStandingLegend

------------------------------------------------------------
-- Column headers (#160)
--
-- One builder for every header, the frozen Name one included. Each header is
-- one of three KINDS, which decide only how it looks:
--   text     - a label (Name, Lvl, Guild, Gold...), or a faction with no icon:
--              its short name across, in the small font (#534; it used to be
--              stacked a letter per line)
--   icon     - a gear, profession or faction icon, or the Class/Race glyph
--   iconText - a cooldown's icon and name side by side
-- Every kind shows the same states: hover is a neutral fill; sorted is a faint
-- accent fill, an accent underline and an arrow for the direction. A header
-- that does not sort (gear slots) has neither, only its tooltip.
-- How a header BEHAVES - click to sort, hover, tooltip - is wired once, in
-- WireHeader, and reads the column it was last given.
--
-- The buttons are REUSED by slot, like the rows: a section switch used to make
-- a fresh button per column and only hide the old ones, so they piled up for
-- as long as the UI lived. Every region a kind uses is made once per button and
-- reset by ConfigureHeader, so reuse cannot carry one kind's look into another.
------------------------------------------------------------

-- Class and Race: neutral glyphs that name the COLUMN - crossed weapons, two
-- profiles - shipped in Media\Icons. Not the logged-in character's own class
-- and race icons: those looked like one more row, and changed with the alt.
local MEDIA = AltStable.MEDIA_PATH or "Interface\\AddOns\\AltStable\\Media\\"
local HEADER_GLYPH = {
    classIcon = MEDIA .. "Icons\\header-class.tga",
    raceIcon  = MEDIA .. "Icons\\header-race.tga",
}

-- The texture coordinates (left, right, top, bottom) each source of header
-- icon is drawn with:
--   glyph - our Class/Race glyphs, drawn whole
--   gear  - our gear slot icons (Media\Icons\Gear), whose pictures are stored
--           upside down, like the sidebar's (SetSidebarIconTexture): cropped
--           and flipped back (#641: helmets, boots and bows showed inverted)
--   game  - a game icon, its pixel border cropped
local HEADER_TEXCOORD = {
    glyph = { 0, 1, 0, 1 },
    gear  = { 0.08, 0.92, 0.92, 0.08 },
    game  = { 0.08, 0.92, 0.08, 0.92 },
}

-- The icon a header shows, and its source (a HEADER_TEXCOORD key). nil: no icon.
local function HeaderIcon(col)
    if HEADER_GLYPH[col.type] then return HEADER_GLYPH[col.type], "glyph" end
    -- slotSlug: the faction-aware gear icon, resolved at header-build time.
    local gear = col.slotSlug and AltStable.GetGearIconPath and AltStable.GetGearIconPath(col.slotSlug)
    if gear then return gear, "gear" end
    return col.profIcon or col.slotIcon or col.repIcon, "game"
end

-- The kind, and for an icon header its icon and source (resolved once, here).
local function HeaderKind(col)
    -- A cooldown (#543): its icon and its name, side by side.
    if col.cdIcon then return "iconText", col.cdIcon, "game" end
    local icon, source = HeaderIcon(col)
    if icon then return "icon", icon, source end
    return "text"
end

-- The first click's direction: text A to Z, a cooldown soonest first (#543),
-- any other number highest first.
local function FirstClickAsc(col)
    return col.sortText == true or col.sortFirstAsc == true
end

-- What an order is called, for a column: "highest first", "A to Z".
local function OrderWords(col, asc)
    if col.sortText then return asc and "A to Z" or "Z to A" end
    if col.orderWords then return col.orderWords[asc and 1 or 2] end
    return asc and "lowest first" or "highest first"
end

-- Where the arrow goes. Beside the label on a text header; in the bottom-right
-- corner, just above the underline, on every other kind - a 22px reputation
-- column has no room for an icon and an arrow side by side.
local function PlaceArrow(btn)
    local arrow = btn.arrow
    arrow:ClearAllPoints()
    if btn.kind ~= "text" then
        arrow:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 3)
    elseif (btn.col.align or "LEFT") == "LEFT" then
        local w = btn.label:GetStringWidth()
        arrow:SetPoint("LEFT", btn, "LEFT", 2 + (type(w) == "number" and w or 0) + 3, 0)
    else
        -- A right-aligned label ends 10px from the edge: the arrow sits in that gap.
        arrow:SetPoint("RIGHT", btn, "RIGHT", -1, 0)
    end
end

-- Interface\Buttons\UI-SortArrow points DOWN, and the arrow fills the left
-- 9/16 of the file: Blizzard's realm list draws it 9x8 at (0, 0.5625) as is
-- for its normal order. It was read as pointing up, so a list sorted highest
-- first showed "^" (#534). Up = flipped.
function AltStable.SortArrowTexCoord(tex, up)
    tex:SetTexCoord(0, 0.5625, up and 1 or 0, up and 0 or 1)
end

-- The sorted state on one header: a faint accent fill, a full-strength accent
-- underline, the label in the accent, and the arrow for the direction. Hover
-- is a separate, neutral fill (WireHeader), so the two never look alike.
local function PaintSortState(btn)
    local sorted = btn.sortable and btn.field == sortColumn
    btn.sortFill:SetShown(sorted)
    btn.underline:SetShown(sorted)
    btn.arrow:SetShown(sorted)
    if sorted then
        local ar, ag, ab = AltStable.GetAccentRGB()
        btn.sortFill:SetColorTexture(ar, ag, ab, 0.18)
        btn.underline:SetColorTexture(ar, ag, ab, 1)
        -- Up for ascending (smallest first), down for descending.
        AltStable.SortArrowTexCoord(btn.arrow, sortAsc)
        PlaceArrow(btn)
        btn.label:SetTextColor(ar, ag, ab)
    else
        btn.label:SetTextColor(unpack(AltStable.C.TEXT_NORM))
    end
end

local function UpdateSortArrows()
    if nameHeader then PaintSortState(nameHeader) end
    for _, btn in ipairs(headerButtons) do PaintSortState(btn) end
end

-- The tooltip: what the column is and, on a sortable one, the order it is in
-- and what the next click does.
local function ShowHeaderTooltip(btn)
    local col = btn.col
    GameTooltip:SetOwner(btn, "ANCHOR_BOTTOM"); GameTooltip:ClearLines()
    GameTooltip:AddLine(COL_TOOLTIPS[col.field] or col.headerTip or col.label, 1, 1, 1)
    if btn.sortable then
        if btn.field == sortColumn then
            local now = OrderWords(col, sortAsc)
            GameTooltip:AddLine(now:sub(1, 1):upper() .. now:sub(2), 0.7, 0.7, 0.7)
            GameTooltip:AddLine("Click to sort " .. OrderWords(col, not sortAsc), 0.7, 0.7, 0.7)
        else
            GameTooltip:AddLine("Click to sort " .. OrderWords(col, FirstClickAsc(col)), 0.7, 0.7, 0.7)
        end
    end
    -- The standing key lives in the faction headers, so the footer keeps the
    -- normal char/level/gold totals like every other tab.
    if col.type == "rep" then AddRepStandingLegend(GameTooltip) end
    GameTooltip:Show()
end

-- A click on a sortable header: this column, in its first-click direction (text
-- A to Z, numbers highest first), or the other way if it already is. Kept per
-- tab, and saved while "Remember sort order" is on.
local function SortByHeader(btn)
    if not btn.sortable then return end
    local field = btn.field
    if sortColumn == field then sortAsc = not sortAsc
    else sortColumn = field; sortAsc = FirstClickAsc(btn.col) end
    SaveSort(activeSection)
    local keepH = hScrollBar and hScrollBar:GetValue() or 0
    UpdateSortArrows(); BuildDisplayList(); UpdateScroll(); RestoreHorizontal(keepH)
    UpdateRows(); UpdateTotalsBar()
    -- The tooltip under the mouse described the order before the click.
    if GameTooltip:IsOwned(btn) then ShowHeaderTooltip(btn) end
end

-- A left click sorts. The columns are chosen with the Columns button (#523),
-- no longer by right-clicking a header.
local function WireHeader(btn)
    -- A right-click on a character's header (Reputations by faction, #566)
    -- opens that character's menu, as its Name cell does in the other layout.
    -- Only such a header hears it (ConfigureHeader); every other one, left only.
    btn:RegisterForClicks("LeftButtonUp")
    btn:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            local char = self.col and self.col.char
            if char and AltStable.ShowCharacterMenu then AltStable.ShowCharacterMenu(char) end
            return
        end
        SortByHeader(self)
    end)
    btn:SetScript("OnEnter", function(self)
        -- A header that does not sort does not look like a button.
        if self.sortable then self.hoverFill:Show() end
        ShowHeaderTooltip(self)
    end)
    btn:SetScript("OnLeave", function(self)
        self.hoverFill:Hide()
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
end

local function NewHeaderButton(parent)
    local btn = CreateFrame("Button", nil, parent)
    -- The fills sit under everything else on the button, hover below sorted.
    btn.hoverFill = btn:CreateTexture(nil, "BACKGROUND", nil, 1)
    btn.hoverFill:SetAllPoints(); btn.hoverFill:SetColorTexture(1, 1, 1, 0.06); btn.hoverFill:Hide()
    btn.sortFill = btn:CreateTexture(nil, "BACKGROUND", nil, 2)
    btn.sortFill:SetAllPoints(); btn.sortFill:Hide()
    -- Pinned to the button's bottom edge, so it follows a spread column.
    btn.underline = btn:CreateTexture(nil, "ARTWORK")
    btn.underline:SetHeight(2)
    btn.underline:SetPoint("BOTTOMLEFT"); btn.underline:SetPoint("BOTTOMRIGHT")
    btn.underline:Hide()
    btn.label   = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    btn.iconTex = btn:CreateTexture(nil, "OVERLAY")
    -- A sublevel above the icon, so the corner arrow is never under it.
    local arrow = btn:CreateTexture(nil, "OVERLAY", nil, 2)
    arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
    arrow:SetSize(9, 8); arrow:Hide()
    btn.arrow = arrow
    WireHeader(btn)
    return btn
end

-- Give a (new or reused) header button its column. Sets EVERYTHING a kind
-- uses, and hides what it does not.
local function ConfigureHeader(btn, col)
    local kind, icon, source = HeaderKind(col)
    btn.col, btn.field, btn.kind = col, col.field, kind
    btn.sortable = col.sortable ~= false
    -- A character's header (#566) also hears the right button, for its menu.
    if col.char then btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    else btn:RegisterForClicks("LeftButtonUp") end
    btn:SetSize(col.width, currentHeaderHeight)
    btn.hoverFill:Hide()

    local lbl, tex = btn.label, btn.iconTex
    lbl:ClearAllPoints(); lbl:SetWidth(0)
    lbl:SetWordWrap(true); lbl:SetNonSpaceWrap(false)
    tex:ClearAllPoints()

    if kind == "icon" then
        local sz = math.min(currentHeaderHeight - 4, col.width - 2, col.headerIconSize or math.huge)
        tex:SetSize(sz, sz); tex:SetPoint("CENTER", btn, "CENTER", 0, 0)
        tex:SetTexture(icon)
        tex:SetTexCoord(unpack(HEADER_TEXCOORD[source]))
        tex:Show()
        lbl:SetText(""); lbl:Hide()
        return
    end

    if kind == "iconText" then
        -- The pair centred together: the label's centre shifted right by half
        -- the icon and its gap, the icon just left of it. A name too long
        -- for the column is cut to fit.
        local sz, gap = col.headerIconSize or 20, 6
        lbl:SetFontObject(GameFontHighlight)
        lbl:SetJustifyH("CENTER"); lbl:SetJustifyV("MIDDLE")
        lbl:SetWordWrap(false)
        lbl:SetText(col.label)
        local room = col.width - sz - gap - 12
        local w = tonumber(lbl:GetStringWidth()) or 0
        if w > room then lbl:SetWidth(room); w = room end
        lbl:SetPoint("CENTER", btn, "CENTER", (sz + gap) / 2, 0)
        tex:SetSize(sz, sz)
        tex:SetPoint("RIGHT", lbl, "CENTER", -w / 2 - gap, 0)
        tex:SetTexture(icon)
        tex:SetTexCoord(unpack(HEADER_TEXCOORD[source]))
        tex:Show(); lbl:Show()
        return
    end

    tex:Hide(); lbl:Show()
    lbl:SetFontObject(col.headerText and GameFontHighlightSmall or GameFontHighlight)
    lbl:SetPoint("LEFT", 2, 0); lbl:SetPoint("RIGHT", -10, 0)
    lbl:SetJustifyH(col.align or "LEFT"); lbl:SetJustifyV("MIDDLE")
    lbl:SetText(col.headerText or col.label)
end

local function ClearHeaders()
    wipe(headerButtons)
    wipe(headerDividers)
    for _, btn in ipairs(headerPool) do
        -- A header rebuilt under the mouse may not get its OnLeave, and whether
        -- the client hides a tooltip whose owner is hidden is not measured
        -- here. Closing our own costs nothing either way.
        if GameTooltip:IsOwned(btn) then GameTooltip:Hide() end
        btn:Hide()
    end
    for _, div in ipairs(dividerPool) do div:Hide() end
end

local function BuildHeaders()
    ClearHeaders()
    -- Created or reused here, placed by LayoutHeaders: the rows' walk.
    for i, col in ipairs(scrollableCols) do
        local btn = headerPool[i]
        if not btn then btn = NewHeaderButton(headerContent); headerPool[i] = btn end
        ConfigureHeader(btn, col)
        btn:Show()
        headerButtons[i] = btn
        if i < #scrollableCols then
            local div = dividerPool[i]
            if not div then div = headerContent:CreateTexture(nil, "OVERLAY"); dividerPool[i] = div end
            div:SetSize(AltStable.HairlineWidth(), currentHeaderHeight)
            div:SetColorTexture(unpack(AltStable.C.GRIDLINE))
            div:Show()
            headerDividers[i] = div
        end
    end
    -- Placed by UpdateScroll, which always follows (LayoutColumns).
    UpdateSortArrows()
end
AltStable._test.HeaderPools = function() return headerPool, dividerPool end
AltStable._test.NameHeader  = function() return nameHeader end

------------------------------------------------------------
-- Per-section window resize.
-- SetSize changes only the dimensions, never the anchor points, so the
-- window stays wherever the user left it.  No need to ClearAllPoints.
------------------------------------------------------------

-- The largest window this display can actually show, in the FRAME's own
-- coordinate space (#99).
--
-- Nothing clamped this before, and Options is the one section that asks for a
-- fixed size - ResizeFrame(820, 760) - rather than sizing to its content. On a
-- shorter display, or at scale 1.25 where 760 becomes an effective 950, the
-- window simply ran off the bottom of the screen and the last options went with
-- it. The scroll frame inside it cannot help: the part that is off-screen is the
-- window, not the content.
--
-- Converted through effective scale rather than compared raw. The frame carries
-- the user's scale setting and UIParent carries the client's, so `760` and
-- `UIParent:GetHeight()` are numbers in two different spaces and comparing them
-- directly is wrong by exactly the ratio nobody notices at scale 1.0.
local SCREEN_MARGIN = 40

-- The display's size in the frame's coordinate space, less the margin. Nil
-- when there is nothing to measure against.
local function ScreenLimit()
    if not (frame and UIParent) then return nil end
    local fs = frame:GetEffectiveScale() or 1
    -- The opening fade runs the window at 96% of its scale for a fifth of a
    -- second, and reopening resizes it inside that: measured then, a
    -- maximized window came out 4% larger than the screen once the fade
    -- ended (#157 review). Measure at the scale it is fading TO: the resting
    -- scale as it is now, not the one the fade started for - AltStable's
    -- scale changed mid-fade (Options, a synced setting) refits against the
    -- new one (#593, Codex on #594).
    local fade = OpenAnimRunner
    if fade and fade.target == frame then
        local cur = frame:GetScale() or 0
        if cur > 0 then fs = fs * AltStable.RestingScale(frame) / cur end
    end
    local us = UIParent:GetEffectiveScale() or 1
    if fs <= 0 then return nil end
    return (UIParent:GetWidth()  * us) / fs - SCREEN_MARGIN,
           (UIParent:GetHeight() * us) / fs - SCREEN_MARGIN
end

local function FitToScreen(w, h)
    local maxW, maxH = ScreenLimit()
    if not maxW then return w, h end

    -- The floor is the SIDEBAR's own requirement, not an arbitrary 200.
    --
    -- ComputeContentSize deliberately raises the height to
    -- `TITLE_H + GetSidebarRequiredHeight()` so the last nav button does not
    -- overlap the totals bar. Clamping below that undoes it, and the sidebar has
    -- no scroll of its own - so the bottom sections simply render past the edge
    -- and become unreachable. Trading "the window is off-screen" for "half the
    -- navigation is off-screen" is not a fix.
    --
    -- Below the floor the honest answer is that the display cannot show this
    -- window, and a window that overflows is better than one with no way to
    -- reach Options and turn the scale down.
    local floorH = TITLE_H + (AltStable.GetSidebarRequiredHeight
                              and AltStable.GetSidebarRequiredHeight() or 0)
    if floorH < 200 then floorH = 200 end

    if maxW > 200    and w > maxW then w = maxW end
    if maxH > floorH and h > maxH then h = maxH end
    -- And never shorter than the sidebar: a plugin asking for less (300) would
    -- put the last tabs over Options (Codex on #633). The request itself is
    -- kept, as ever: this is only the size it gets.
    if h < floorH then h = floorH end
    return w, h
end

-- The size last ASKED for, before the screen limit touched it.
--
-- Refitting against the CURRENT size is a one-way ratchet: FitToScreen only
-- ever reduces, so scaling up shrinks the window and scaling back down sees
-- something that already fits and does nothing. The window is left permanently
-- short, and on the Options tab - which is where the scale slider lives, and
-- which is a plugin section, so sizing-to-content early-outs - there is no way
-- back at all without switching sections and returning.
--
-- So the request is remembered and the limit is re-applied to THAT. Scaling up
-- clamps, scaling back down restores.
local wantW, wantH

-- Maximized (#150): the window fills the display, less the margin, centred -
-- and STAYS so across tab switches until restored. Every sizing path below
-- still records what it asked for in wantW/wantH; while maximized that request
-- is simply not applied, so Restore lands on the size the current tab wants,
-- at the place the window was before. Not saved: a /reload opens it normally.
-- One table, so the sizing functions gain a single upvalue between them.
local maxState = { on = false }

-- Docked (#446): the window is a drawer beside another frame - Warband's tab
-- on the bank. Its functions follow ResetWindowPosition; one table, as above.
local dock = { on = false }

-- The window's size by hand (#222) and its corner held (#534). One table, as
-- above. `natural[id]`: what the tab asked for itself, to go back to;
-- `floors[id]`: the tab's floor (EnsureWindowMinSize), the grip's minimum.
-- `laidOut[id]`: the window a plugin tab was last laid out for (CheckLayout).
-- A dragged size is AltStableConfig.windowSizes[id] = { w, h }, in the
-- window's own units, on this computer (not in the settings sync).
local winSize = { natural = {}, floors = {}, laidOut = {} }

-- The geometry animation's state (see AnimateWindowChange), declared here so
-- every sizing path below can end it first.
local windowAnim = {}

-- Snap a running geometry animation to its end, now. Anything else that sizes
-- or re-lays out the window - a tab switch, a tab sizing itself, a scale
-- change - goes through this first: otherwise the trip keeps placing the
-- window frame after frame and then settles it on the size and anchors it
-- measured BEFORE that change, over the top of it (#150: restore, then switch
-- tab inside the fifth of a second, and the window came out the wrong size).
-- `skipRelayout`: the tab is about to be switched (#159), so a layout the trip
-- deferred to its end would be for a tab that is leaving - skip it.
local function FinishWindowAnimation(skipRelayout)
    local runner = windowAnim.runner
    if not (runner and runner:GetScript("OnUpdate")) then return false end
    runner:SetScript("OnUpdate", nil)
    windowAnim.settle(skipRelayout)
    return true
end
AltStable.FinishWindowAnimation = FinishWindowAnimation

local function MaximizedSize()
    local maxW, maxH = ScreenLimit()
    if not maxW then return frame:GetWidth(), frame:GetHeight() end
    -- The sidebar floor still wins over the display, as in FitToScreen.
    local floorH = TITLE_H + (AltStable.GetSidebarRequiredHeight
                              and AltStable.GetSidebarRequiredHeight() or 0)
    return maxW, math.max(maxH, floorH)
end

-- The size the window gets for a request: the request through the screen
-- limit, or the whole screen while maximized.
local function SizeFor(w, h)
    if dock.on then return dock.Size(w) end
    if maxState.on then return MaximizedSize() end
    return FitToScreen(w, h)
end

-- Hold a corner of the window while its size changes (#534): it used to grow
-- and shrink around its centre (the default anchor), so switching from a narrow
-- tab to a wide one moved the sidebar out from under the pointer. The top-left
-- corner held, the sidebar stays put; the screen clamp (SetClampedToScreen)
-- still keeps the rest on the display. Not while maximized (centred) or docked
-- (the dock places it), nor before it has a place on screen.
--
-- A window the player puts against the screen's right edge holds its top-RIGHT
-- corner instead: a narrower tab left a gap there. The anchor is the only
-- record of it, saved with the position. Chosen when the player lets go of the
-- window (ChooseCorner), never from where it stands at a tab switch: the clamp
-- pushes a wide tab to the edge too, and that window wasn't put there.
winSize.EDGE = 40   -- this near the edge, in the window's units, counts as at it
function winSize.PinTo(right)
    local l, t = frame:GetLeft(), frame:GetTop()
    if not l or not t then return end
    frame:ClearAllPoints()
    -- GetLeft/GetTop and SetPoint offsets are both in the window's own scale.
    if right then
        -- To the screen's own right, flush: it stays there at another scale.
        frame:SetPoint("TOPRIGHT", UIParent, "BOTTOMRIGHT", 0, t)
    else
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)
    end
end

function winSize.PinCorner()
    if not frame or maxState.on or dock.on then return end
    local right = false
    if frame:GetNumPoints() == 1 then
        local point, _, relPoint, x = frame:GetPoint(1)
        -- One TOPLEFT anchor already holds the corner, whatever it is to.
        if point == "TOPLEFT" then return end
        if point == "TOPRIGHT" and relPoint == "BOTTOMRIGHT" and x == 0 then return end
        -- A position saved before this: the client's own anchor after a drag,
        -- "RIGHT" and how far from it.
        right = point:find("RIGHT") ~= nil and relPoint:find("RIGHT") ~= nil
            and math.abs(x) <= winSize.EDGE
    end
    winSize.PinTo(right)
end

-- The player let go of the window, moved or resized.
function winSize.ChooseCorner()
    if not frame or maxState.on or dock.on then return end
    local r = frame:GetRight()
    local screen = UIParent:GetWidth() * UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
    winSize.PinTo(r ~= nil and screen - r <= winSize.EDGE)
end

-- A tab that keeps its own size (`fixedSize`): Raids, whose columns are
-- fixed widths, and Options, laid out for one size. No grip there, and no
-- dragged size (Codex review of #684). Not `sizesWindow`: that only asks for
-- the glide's layout-first measuring, and Armory sets it for compact cards.
function winSize.Fixed()
    return activeSection and activeSection.fixedSize and true or false
end

-- The size dragged for the open tab, if any.
function winSize.For()
    if winSize.Fixed() then return nil end
    local id = activeSection and activeSection.id
    local all = AltStableConfig and AltStableConfig.windowSizes
    local s = id and type(all) == "table" and all[id]
    if type(s) ~= "table" then return nil end
    local w, h = tonumber(s[1]), tonumber(s[2])
    if not w or not h or w <= 0 or h <= 0 then return nil end
    return w, h
end

-- A tab's own request (RequestPluginSize, RequestWindowSize): remembered as
-- its natural size, and replaced by the size dragged for it.
function winSize.Request(w, h)
    local id = activeSection and activeSection.id
    if id then winSize.natural[id] = { w, h } end
    local uw, uh = winSize.For()
    if not uw then return w, h end
    -- Never below the tab's floor as it is now (a wider sidebar, a view
    -- needing more): the saved size stays as dragged, for when the floor
    -- drops again (Codex review of #684).
    local fl = winSize.floors[id]
    if fl then uw, uh = math.max(uw, fl[1]), math.max(uh, fl[2]) end
    return uw, uh
end

local function ResizeFrame(w, h)
    if not frame then return end
    FinishWindowAnimation()
    wantW, wantH = w, h
    winSize.PinCorner()
    frame:SetSize(SizeFor(w, h))
end

-- The helper AND the two paths that are supposed to use it. Three times this
-- week a helper has been fully asserted while the line calling it had no
-- coverage, so deleting the call changed nothing the suite could see.
AltStable._test = AltStable._test or {}
AltStable._test.FitToScreen = function(...) return FitToScreen(...) end
AltStable._test.SCREEN_MARGIN = SCREEN_MARGIN
AltStable._test.ResizeFrame = function(...) return ResizeFrame(...) end

-- A plugin tab's floor (#154). A tab that needs room - a toolbar, a dialog -
-- says how much, and the window GROWS to it, through the same clamp. The floor
-- never shrinks a window; a tab's preferred size (RequestPluginSize, #150) is
-- what sets it on opening.
--
-- Decided on the ACTUAL size, not the remembered request (Warband -> Raids ->
-- Warband, Codex review of #154) - but the floor is put on the REQUEST (#150).
-- Floored from the actual size, a window the screen had clamped below the
-- minimum replaced the tab's preferred size with the clamped one, so lowering
-- the scale afterwards could never bring the preferred size back.
function AltStable.EnsureWindowMinSize(w, h)
    if not frame then return end
    -- The tab's floor is also the grip's minimum (#222).
    local id = activeSection and activeSection.id
    if id then
        local fl = winSize.floors[id] or { 0, 0 }
        winSize.floors[id] = { math.max(fl[1], w or 0), math.max(fl[2], h or 0) }
    end
    local cw, ch = frame:GetWidth() or 0, frame:GetHeight() or 0
    -- Docked, the drawer's height is the dock's, and a floor raises it
    -- (Warband's 470 under the title, over the bank's 460).
    if dock.on then
        if w > (dock.minW or 0) then dock.minW = w end
        if h > (dock.minH or 0) then dock.minH = h end
        if h > dock.h then dock.h = h end
        -- A floor the room right of the host can't hold (a tab switched to
        -- in the drawer, Recipe Book's): the sheet leaves the dock and stays
        -- up floating, on that tab, the floor then applied there (Codex on
        -- #591). While docking, _DockWindow checks the floor itself.
        if dock.opening or not dock.Recheck(true) then
            if cw >= w and ch >= dock.h then return end
            ResizeFrame(math.max(wantW or cw, w), dock.h)
            return
        end
        cw, ch = frame:GetWidth() or 0, frame:GetHeight() or 0
    end
    local rw, rh = wantW or cw, wantH or ch
    -- Maximized, the actual size is the screen's, and growing the request to
    -- it would make Restore restore to full screen. The request is what Restore
    -- will apply, so the floor goes on that.
    if maxState.on then cw, ch = rw, rh end
    if cw >= w and ch >= h then return end
    -- The request is only trusted while it still explains the window: through
    -- SizeFor it gives the size the window has (the screen clamped it). A
    -- window that does NOT match was sized directly, and its request is stale
    -- (the #154 case), so the floor starts from the actual size there.
    local ew, eh = SizeFor(rw, rh)
    local stale = math.abs((ew or 0) - cw) > 0.5 or math.abs((eh or 0) - ch) > 0.5
    local bw, bh = rw, rh
    if stale then bw, bh = cw, ch end
    ResizeFrame(math.max(bw, w), math.max(bh, h))
end

-- A plugin that sizes the window to its own content (Raids) asks here rather
-- than calling SetSize: the request is remembered, clamped to the display, and
-- not applied while the window is maximized.
function AltStable.RequestWindowSize(w, h)
    ResizeFrame(winSize.Request(w, h))
end

-- A plugin tab's PREFERRED size (#150), asked for when it opens, so it opens
-- the same whichever tab came before it and whichever account this is. Given as
-- the content panel's width beside the sidebar as it is now. Roster, Warband
-- and Professions share one window height, so moving between them never
-- changes it (Raids and Options size themselves). 660 fits
-- the owner's 3840x2160 with the UI scale off (1365 x 768 units, less the
-- margin) at addon scale 1. Smaller screens and larger scales clamp through
-- SizeFor as everything else does, and the tab's own floor still applies after.
AltStable.PLUGIN_WINDOW_H = 660

-- `windowH`, when given, is the tab's own height instead of the shared one: the
-- Armory's compact cards ask for as tall as their rows (#657).
function AltStable.RequestPluginSize(panelW, windowH)
    ResizeFrame(winSize.Request(SIDEBAR_WIDTH + 1 + panelW, windowH or AltStable.PLUGIN_WINDOW_H))
end
-- Forward-declared, because the hook below is registered before the function is
-- defined and a closure written above the `local` would capture a nil GLOBAL of
-- the same name instead - silently, and only failing when something calls it.
local ResizeFrameToContent
-- Registered HERE, not from inside the function body. It used to be assigned on
-- every call, which made the export depend on something having resized first -
-- so a reordering, or a refactor that made the earlier caller bail, would fail
-- the suite for a reason unrelated to what was being tested. It also rewrote a
-- table field on every roster refresh in game.
AltStable._test.ResizeFrameToContent = function() return ResizeFrameToContent() end

-- The sidebar's floor changed under the window (#633: a group opened or
-- closed, the mode turned on or off, the lit tab in a closed group): the
-- window takes the new floor as each kind of window takes a floor (Codex on
-- #633). A sheet tab sizes to its content, which counts it; maximized, the
-- screen's size again, the request untouched for Restore; docked, the
-- drawer's height raised (or the sheet undocked, #591); a plugin tab only
-- grows, keeping the width it asked for, so a screen that clamped it gives it
-- back later. Out here, not in the window builder: that is at Lua 5.1's 60
-- upvalues, and this needs half the sizing code's.
function AltStable.SidebarFloorChanged()
    if not (frame and frame.bodyScroll and AltStable.GetSidebarFloor) then return end
    local floorH = TITLE_H + AltStable.GetSidebarFloor()
    if dock.on then AltStable.EnsureWindowMinSize(0, floorH); return end
    if maxState.on then frame:SetSize(MaximizedSize()); return end
    if activeSection and not activeSection._isPlugin then ResizeFrameToContent(); return end
    local cw, ch = frame:GetWidth() or 0, frame:GetHeight() or 0
    if ch >= floorH then return end
    local rw, rh = wantW or cw, wantH or ch
    local ew, eh = SizeFor(rw, rh)
    if math.abs((ew or 0) - cw) > 0.5 then rw = cw end   -- sized directly: the request is stale
    if math.abs((eh or 0) - ch) > 0.5 then rh = ch end
    ResizeFrame(rw, math.max(rh, floorH))
end

-- Re-apply the screen limit to the size the window already has. Called after a
-- scale change, which alters how much display the same numbers occupy without
-- going through either resize path.

-- Lay the current tab out again after the window's geometry changed under it -
-- maximize, restore, or the sidebar collapsing. A sheet section re-sizes to its
-- content; a plugin re-lays itself out in the space it now has.
local function RelayoutWindow()
    if not frame then return end
    if activeSection and activeSection._isPlugin then
        local tab = activeSection
        if tab.OnResize then
            tab.OnResize(frame)
            -- After it: a tab's layout may size the window.
            winSize.laidOut[tab.id] = { frame:GetWidth(), frame:GetHeight(),
                                        frame.sidebar and frame.sidebar:GetWidth() or 0 }
        end
    elseif AltStable.RefreshSheet then
        AltStable.RefreshSheet()
    end
end

-- A plugin tab just opened: laid out again on the next frame, once the window
-- has settled, unless it already was at this size (#702).
--
-- A tab lays itself out as it opens, in the same call that sizes the window.
-- In game a panel built in that call still measured the window the last tab
-- left: the Recipe Book's first open after a /reload showed the rows and alt
-- cards that fit a small Warband window, in a big one, until something resized
-- it. Building the panel before sizing the window didn't help (tried in game).
-- Not on every open: the Armory rebuilds its scene for a layout (#164).
function winSize.CheckLayout()
    local tab = activeSection
    if not (frame and tab and tab._isPlugin and tab.OnResize and C_Timer and C_Timer.After) then return end
    local w, h = frame:GetWidth(), frame:GetHeight()
    local s = frame.sidebar and frame.sidebar:GetWidth() or 0
    local last = winSize.laidOut[tab.id]
    if last and math.abs(last[1] - w) < 1 and math.abs(last[2] - h) < 1 and math.abs(last[3] - s) < 1 then return end
    C_Timer.After(0, function()
        -- Left meanwhile: its next open asks again.
        if activeSection ~= tab then return end
        -- Another change is under way: it lays the tab out itself.
        if windowAnim.runner and windowAnim.runner:GetScript("OnUpdate") then return end
        -- The grip is held: a tab's layout may size the window under it. Its
        -- release lays the tab out, or asks again (Codex on #717).
        if winSize.from then return end
        -- So is the title bar: its release asks again (Codex on #720).
        if winSize.moving then return end
        RelayoutWindow()
    end)
end

-- Re-apply the screen limit to the size the window already has. Called after a
-- scale change, which alters how much display the same numbers occupy without
-- going through either resize path.
function AltStable.RefitWindow()
    if not frame then return end
    -- Docked, AltStable's scale changed the drawer's room in its units: with
    -- none left for the tab's floor, it leaves the dock, the sheet staying
    -- up floating (Codex on #591). Finish fits it there.
    if dock.Recheck(true) then return end
    FinishWindowAnimation()
    -- The remembered request, not the current size. See wantW/wantH above.
    frame:SetSize(SizeFor(wantW or frame:GetWidth(), wantH or frame:GetHeight()))
    -- Maximized, the window's size in its own units just changed with the
    -- scale, and the tab - spread columns, a plugin's layout - is still laid
    -- out for the old one.
    if maxState.on then RelayoutWindow() end
end

function AltStable.IsWindowMaximized() return maxState.on end

-- The CLIENT's scale and the display change the room too, and nothing refitted
-- the window for them (#191 review): a window clamped at a high WoW UI scale
-- stayed small after lowering it, and its remembered request then no longer
-- explained it, so the next floor took the clamped size for the request.
do
    local watch = CreateFrame("Frame")
    watch:RegisterEvent("UI_SCALE_CHANGED")
    watch:RegisterEvent("DISPLAY_SIZE_CHANGED")
    -- And the tab laid out again when that changed its size: RefitWindow
    -- does that only while maximized, and a plugin places its contents from
    -- the panel's size (Codex, #191) - Warband's columns and rail, the
    -- Roster's cards and scene would stay where the old size put them.
    watch:SetScript("OnEvent", function()
        RefreshHairlines()                -- a pixel is another size in units now (#563)
        if not frame then return end
        if dock.Recheck() then return end   -- the drawer, out of room: undocked (#446)
        local w0, h0 = frame:GetWidth(), frame:GetHeight()
        AltStable.RefitWindow()
        if not maxState.on and (frame:GetWidth() ~= w0 or frame:GetHeight() ~= h0) then
            RelayoutWindow()
        end
    end)
    AltStable._test = AltStable._test or {}
    AltStable._test.displayWatch = watch
end

-- ANIMATING a change of the window's geometry (#150): maximize, restore, and
-- the sidebar collapsing or expanding.
--
-- The animation system moves, scales and fades; it cannot change a size. So
-- this is an OnUpdate tween, and it tweens only GEOMETRY - the window's rect
-- and the sidebar's width. The change is applied first, its end state
-- measured, the window put back where it started, and then it travels.
--
-- The tab is laid out ONCE, never per frame - the Roster scene rebuilds its
-- models - and WHEN is what keeps it inside the window without clipping:
--   * a sheet tab, first: its layout decides the window's size, and its grid
--     sits in scroll frames that clip themselves;
--   * a plugin tab whose space SHRINKS, first: the smaller layout fits inside
--     the window all the way down;
--   * a plugin tab whose space GROWS, at the end: the old layout fits inside
--     the window all the way up.
-- Clipping the window instead was tried and dropped: the client clipped the
-- children against a stale rect while the frame was being resized, and an
-- interrupted trip could leave it on - the title bar and the sidebar icons
-- came out cut (#150).
--
-- Interrupted - clicked again mid-way - it reverses from where it IS: the
-- running one is settled to its own end state first, so the new change starts
-- from a real anchor, while the new journey starts from the rect on screen.
--
-- Off with the open animation (Options), and whenever the window is not on
-- screen to watch.
local WINDOW_ANIM_TIME = 0.2

local function WindowAnimEnabled()
    return AltStableConfig and AltStableConfig.enableOpenAnimation
        and frame and frame:IsVisible() and frame:GetLeft() ~= nil
        and frame.sidebar ~= nil and UIParent ~= nil
        and not dock.busy   -- the drawer opening or sliding moves the window itself
end

-- `laidOut`: applyGeometry lays the tab out itself - a tab switch (#159): the
-- new tab sizes the window, then lays itself out at that size. It is not laid
-- out again for the trip, and a running trip is settled without the layout it
-- deferred - that was for the tab that is leaving. A plugin tab new to the size
-- it ends at is, once, when the window is there (winSize.CheckLayout).
-- `rows`: `labels` animates something of its own (the sidebar's groups, #633),
-- so its clock runs even when the window doesn't move - and then only it runs:
-- the window's anchors and size are left alone, so a drag started mid-way or
-- the drawer's anchor to the bank is never rewritten (Codex on #633).
local function AnimateWindowChange(applyGeometry, labels, laidOut, rows)
    if not WindowAnimEnabled() then
        FinishWindowAnimation(laidOut)
        applyGeometry()
        if laidOut then winSize.CheckLayout() else RelayoutWindow() end
        if labels then labels(1, true) end
        return
    end
    -- The open fade scales the window. Measured mid-fade, the rect below would
    -- be applied at a scale that is still moving, and the window drifted (#164
    -- review). The fade finishes first, as anything borrowing it does.
    if AltStable.FinishOpenAnimation then AltStable.FinishOpenAnimation() end
    local sb = frame.sidebar
    -- Where it is on screen now, mid-journey or not.
    local l0, b0 = frame:GetLeft(), frame:GetBottom()
    local w0, h0, s0 = frame:GetWidth(), frame:GetHeight(), sb:GetWidth()
    FinishWindowAnimation(laidOut)

    applyGeometry()
    -- A layout that runs before the trip may size the window itself - a sheet
    -- tab always does, Raids sizes to its grid, Warband holds its floor - so
    -- the end state is measured only AFTER it. A tab that sizes the window to
    -- its content is laid out first whichever way it goes, as a sheet tab is.
    local isPlugin = activeSection and activeSection._isPlugin
    local relayoutAtEnd = false
    if laidOut then
        -- Laid out by the switch, at the size it ends at.
    elseif not isPlugin or activeSection.sizesWindow then
        RelayoutWindow()
    else
        local grows = (frame:GetWidth() - sb:GetWidth() >= w0 - s0) and (frame:GetHeight() >= h0)
        if grows then relayoutAtEnd = true else RelayoutWindow() end
    end

    -- The end state, measured and remembered: settling restores these exactly
    -- rather than re-running the change.
    local points = {}
    for i = 1, (frame:GetNumPoints() or 0) do
        points[i] = { n = 5, frame:GetPoint(i) }
    end
    local l1, b1 = frame:GetLeft(), frame:GetBottom()
    local w1, h1, s1 = frame:GetWidth(), frame:GetHeight(), sb:GetWidth()

    -- Nothing moved - a tab switch between two tabs of one size, or any switch
    -- while maximized: no trip. The window already stands where it ends.
    local still = l1 == l0 and b1 == b0 and w1 == w0 and h1 == h0 and s1 == s0
    if still and not (rows and labels) then
        if labels then labels(1, true) end
        if relayoutAtEnd then RelayoutWindow() end
        if laidOut then winSize.CheckLayout() end
        return
    end

    local function Place(e)
        if still then labels(e); return end   -- only the rows travel
        frame:ClearAllPoints()
        -- GetLeft and SetPoint offsets are both in the window's own scale.
        frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", l0 + (l1 - l0) * e, b0 + (b1 - b0) * e)
        frame:SetSize(w0 + (w1 - w0) * e, h0 + (h1 - h0) * e)
        sb:SetWidth(s0 + (s1 - s0) * e)
        if labels then labels(e) end
    end
    windowAnim.settle = function(skipRelayout)
        if not still then
            frame:ClearAllPoints()
            for _, p in ipairs(points) do frame:SetPoint(unpack(p, 1, p.n)) end
            frame:SetSize(w1, h1)
            sb:SetWidth(s1)
        end
        if labels then labels(1, true) end
        if relayoutAtEnd and not skipRelayout then RelayoutWindow() end
        if laidOut then winSize.CheckLayout() end
    end

    Place(0)
    local runner = windowAnim.runner or CreateFrame("Frame")
    windowAnim.runner = runner
    local elapsed = 0
    runner:SetScript("OnUpdate", function(self, dt)
        elapsed = elapsed + (dt or 0)
        local p = math.min(1, elapsed / WINDOW_ANIM_TIME)
        if p >= 1 then
            self:SetScript("OnUpdate", nil)
            windowAnim.settle()
            return
        end
        Place(p * p * (3 - 2 * p))          -- smoothstep, as the open fade
    end)
    runner:Show()
end
AltStable._test.AnimateWindowChange = AnimateWindowChange
-- Public too (#150): Warband's Single/Combined switch resizes the window, and
-- glides there like a tab switch rather than jumping.
AltStable.AnimateWindowChange = AnimateWindowChange
AltStable._test.WindowAnimRunner = function() return windowAnim.runner end

function AltStable.SetWindowMaximized(on)
    if not frame then return end
    on = on and true or false
    if on == maxState.on or dock.on then return end   -- the drawer's size is the dock's
    AnimateWindowChange(function()
    if on then
        -- Where it was, to go back to. Only the first anchor: the window has
        -- one (ApplyWindowPosition, or wherever a drag left it).
        local point, rel, relPoint, x, y = frame:GetPoint(1)
        maxState.point = point and { point, rel, relPoint, x, y } or nil
        wantW = wantW or frame:GetWidth()
        wantH = wantH or frame:GetHeight()
        maxState.on = true
        frame:ClearAllPoints()
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    else
        maxState.on = false
        frame:ClearAllPoints()
        local p = maxState.point
        if p then
            frame:SetPoint(p[1], p[2] or UIParent, p[3] or p[1], p[4] or 0, p[5] or 0)
        else
            frame:SetPoint("CENTER")
        end
        maxState.point = nil
    end
    frame:SetSize(SizeFor(wantW or frame:GetWidth(), wantH or frame:GetHeight()))
    AltStable.UpdateResizeGrip()
    if AltStable.OnWindowMaximizedChanged then AltStable.OnWindowMaximizedChanged(on) end
    end)
end

-- Anchor a panel's top-left beside the sidebar: where every plugin panel and
-- the Options panel starts, 1px past the divider, under the title bar. To the
-- sidebar's EDGE rather than a fixed offset from the window, so the panel
-- follows when the sidebar collapses (#150). Its other anchors stay the
-- caller's. Returns false with nothing to anchor to - a test's bare frame -
-- and the caller falls back to the fixed offset.
function AltStable.AnchorBesideSidebar(region, mainFrame)
    local sb = (mainFrame and mainFrame.sidebar) or (frame and frame.sidebar)
    if not sb then return false end
    region:SetPoint("TOPLEFT", sb, "TOPRIGHT", 1, 0)
    return true
end

local function SaveWindowPosition()
    if not (frame and AltStableConfig and AltStableConfig.rememberWindowPosition) then
        return
    end
    -- Maximized, the window is centred by the maximize, not placed by the
    -- user: the position to remember is the one Restore will go back to.
    -- Docked, the same: the drawer's place is the bank's.
    if maxState.on or dock.on then return end
    local point, _, relativePoint, xOfs, yOfs = frame:GetPoint(1)
    AltStable.SetConfigValue("windowPosition", {
        point = point or "CENTER",
        relativePoint = relativePoint or point or "CENTER",
        x = xOfs or 0,
        y = yOfs or 0,
    })
end

local function ApplyWindowPosition()
    if not frame then return end
    frame:ClearAllPoints()
    local pos = AltStableConfig and AltStableConfig.rememberWindowPosition and AltStableConfig.windowPosition
    if type(pos) == "table" and pos.point then
        frame:SetPoint(pos.point, UIParent, pos.relativePoint or pos.point, tonumber(pos.x) or 0, tonumber(pos.y) or 0)
    else
        frame:SetPoint("CENTER")
    end
end

local function ResetWindowPosition()
    AltStableConfig = AltStableConfig or {}
    AltStable.SetConfigValue("windowPosition", nil)
    -- Maximized, the reset is where Restore goes: centred, not the old spot.
    if maxState.on then maxState.point = nil; return end
    -- Docked, it's where the undock goes back to.
    if dock.on then dock.saved.point = nil; return end
    if frame then
        frame:ClearAllPoints()
        frame:SetPoint("CENTER")
    end
end

AltStable.ResetWindowPosition = ResetWindowPosition

------------------------------------------------------------
-- The resize grip (#222): the window's bottom-right corner, dragged. The
-- size is the open tab's from then on (AltStableConfig.windowSizes), in place
-- of the size the tab picks itself, until a double-click on the grip gives
-- the tab its own size back. Maximize/Restore comes back to it. Not while
-- maximized or docked: the screen or the bank decides the size there.
------------------------------------------------------------

-- The open tab's minimum: its floor, and never shorter than the sidebar.
function winSize.Floor()
    local id = activeSection and activeSection.id
    local fl = (id and winSize.floors[id]) or { 0, 0 }
    local sideH = TITLE_H + (AltStable.GetSidebarRequiredHeight and AltStable.GetSidebarRequiredHeight() or 0)
    return math.max(fl[1], SIDEBAR_WIDTH + 200), math.max(fl[2], sideH, 200)
end

function winSize.Remember(w, h, id)
    id = id or (activeSection and activeSection.id)
    if not id then return end
    local all = {}
    for k, v in pairs((AltStableConfig and type(AltStableConfig.windowSizes) == "table") and AltStableConfig.windowSizes or {}) do
        all[k] = v
    end
    all[id] = (w and h) and { w, h } or nil
    AltStable.SetConfigValue("windowSizes", next(all) and all or nil)
end

-- Whether the window has the open tab's own size, not the screen's or a dock's.
function viewStrip.AtOwnSize() return not maxState.on and not dock.on end

-- Runs `change`, a setting that can widen a sheet tab's columns (one ticked,
-- a world buff picked). A size dragged for the tab that fitted them all grows
-- to fit them still, or the last column is cut off; one that was already
-- scrolling sideways was dragged so, and stays (#764).
function AltStable.KeepSheetFit(sectionId, change)
    local section
    for _, s in ipairs(SECTIONS) do
        if s.id == sectionId and s.fields and not s._isPlugin then section = s end
    end
    local function Needs()
        local w = SIDEBAR_WIDTH + (FROZEN_WIDTH or 156) + 10
        for _, col in ipairs(EligibleColumns(section)) do
            if ColumnOn(section, col) then w = w + col.width + 6 end   -- as GetScrollableWidth
        end
        return w
    end
    local all = AltStableConfig and AltStableConfig.windowSizes
    local size = section and type(all) == "table" and all[sectionId]
    local w, h = nil, nil
    if type(size) == "table" then w, h = tonumber(size[1]), tonumber(size[2]) end
    if not (w and h) then change(); return end
    local before = Needs()
    -- The room beside the columns, as the tab was last laid out at its own
    -- size: the vertical scrollbar's when it showed one.
    local room = section.vScroll and SCROLLBAR_GUTTER_W or 4
    change()
    local after = Needs()
    if after > before and w >= before + room and w < after + room then
        winSize.Remember(after + room, h, sectionId)
    end
end

function winSize.Start()
    if not frame or maxState.on or dock.on or winSize.Fixed() or not frame.StartSizing then return end
    FinishWindowAnimation()
    winSize.PinCorner()
    -- The grip sizes from the top-left, whichever corner is held.
    local anchor = { frame:GetPoint(1) }
    winSize.PinTo(false)
    local minW, minH = winSize.Floor()
    local maxW, maxH = ScreenLimit()
    maxW, maxH = math.max(maxW or minW, minW), math.max(maxH or minH, minH)
    if frame.SetResizable then frame:SetResizable(true) end
    if frame.SetResizeBounds then frame:SetResizeBounds(minW, minH, maxW, maxH) end
    winSize.from = { frame:GetWidth(), frame:GetHeight(), anchor = anchor }
    frame:StartSizing("BOTTOMRIGHT")
end

-- A drag that changed nothing (a click, the first of a double-click) keeps
-- whatever the tab had.
function winSize.Stop()
    local from = winSize.from
    if not (frame and from) then return end
    winSize.from = nil
    frame:StopMovingOrSizing()
    local w, h = frame:GetWidth(), frame:GetHeight()
    if math.abs(w - from[1]) <= winSize.EDGE then
        -- A click, or the height dragged and the width hardly: the right edge
        -- wasn't put anywhere, and may be at the screen's by the clamp alone
        -- (Codex on #720). The anchor it had, offsets too: both corners hold
        -- the top.
        frame:ClearAllPoints()
        frame:SetPoint(unpack(from.anchor, 1, 5))
    else
        winSize.ChooseCorner()
    end
    if math.abs(w - from[1]) < 1 and math.abs(h - from[2]) < 1 then
        winSize.CheckLayout()   -- a first layout the held grip put off
        return
    end
    w, h = math.floor(w + 0.5), math.floor(h + 0.5)   -- as saved
    winSize.Remember(w, h)
    wantW, wantH = w, h
    RelayoutWindow()
    SaveWindowPosition()
end

-- Double-click: the tab's own size again, gliding there as a tab switch does.
function winSize.Reset()
    if not frame or maxState.on or dock.on then return end
    local id = activeSection and activeSection.id
    if not (id and winSize.For()) then return end
    winSize.Remember(nil, nil)
    AnimateWindowChange(winSize.ApplyOwn)
end

-- The open tab at its own size: what it fits (a sheet tab) or asked for
-- (a plugin), at least its floor.
function winSize.ApplyOwn()
    local id = activeSection and activeSection.id
    if not id then return end
    if not activeSection._isPlugin then
        ResizeFrameToContent()
    else
        local nat = winSize.natural[id]
        if nat then ResizeFrame(nat[1], nat[2]) end
        local fl = winSize.floors[id]
        if fl then AltStable.EnsureWindowMinSize(fl[1], fl[2]) end
    end
end

-- Options' "Reset to Default": every tab's own size back, and the window
-- centred (the position reset it replaces). No glide: it lands centred at
-- its new size. Maximized, it stays so, and Restore comes back to the tab's
-- own size (ResizeFrame and ResizeFrameToContent set what Restore reads).
-- Docked, the drawer keeps the dock's size; the next tab opened is its own.
function AltStable.ResetWindow()
    local had = winSize.For() ~= nil
    if AltStable.SetConfigValue then AltStable.SetConfigValue("windowSizes", nil) end
    if had and frame and not dock.on then winSize.ApplyOwn() end
    ResetWindowPosition()
end

-- A tab opening: its floor is what it asks for this time (a view it left
-- may have needed more).
function AltStable.TabActivating(tab)
    if tab and tab.id and tab._isPlugin then winSize.floors[tab.id] = nil end
    AltStable.UpdateResizeGrip()
end

function AltStable.UpdateResizeGrip()
    local g = frame and frame.resizeGrip
    if g then g:SetShown(not maxState.on and not dock.on and not winSize.Fixed()) end
end

function AltStable.BuildResizeGrip(f)
    if not f or f.resizeGrip then return end
    local g = CreateFrame("Button", nil, f)
    g:SetSize(16, 16)
    g:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
    g:SetFrameLevel((f:GetFrameLevel() or 0) + 30)
    g:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    g:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    g:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    g:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" then winSize.Start() end end)
    g:SetScript("OnMouseUp", function() winSize.Stop() end)
    g:SetScript("OnDoubleClick", function() winSize.Reset() end)
    g:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Drag to resize")
        GameTooltip:AddLine("Each tab keeps its own size.", 0.7, 0.7, 0.7)
        if winSize.For() then GameTooltip:AddLine("Double-click: back to this tab's own size", 0.7, 0.7, 0.7) end
        GameTooltip:Show()
    end)
    g:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.resizeGrip = g
    AltStable.UpdateResizeGrip()
end
AltStable._test.WinSize = winSize

------------------------------------------------------------
-- Options > Appearance: Backing opacity (#639). Built here, outside the
-- options builder, which is at Lua 5.1's 200 locals. Returns the next Y.
--
--   Backing     50% ──────────●── 100%     Reset
--
-- Applied as it moves: the backing is a plain colour (Skin.lua's
-- PaintBacking), and unlike Scale the slider doesn't move under the cursor.
-- Under the flat skin there's no glass to see through: greyed out, saying so.
------------------------------------------------------------
function AltStable.BuildBackingOption(page, P, Y)
    local B = AltStable.BACKING
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("TOPLEFT", P, Y)
    label:SetText("Backing")
    label:SetTextColor(unpack(AltStable.C.TEXT_NORM))

    local slider = CreateFrame("Slider", nil, page, "OptionsSliderTemplate")
    slider:SetPoint("TOPLEFT", P + 60, Y + 4)
    slider:SetWidth(280); slider:SetHeight(16)
    slider:SetMinMaxValues(B.min, B.max)
    slider:SetValueStep(B.step)
    if slider.Low  then slider.Low:SetText(("%d%%"):format(B.min * 100 + 0.5)) end
    if slider.High then slider.High:SetText(("%d%%"):format(B.max * 100 + 0.5)) end

    local function Pct(v) return ("Backing opacity: %d%%"):format(v * 100 + 0.5) end
    -- The value beside it, always: it was on hover alone.
    local value = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    value:SetPoint("LEFT", slider, "RIGHT", 10, 0)
    value:SetWidth(42); value:SetJustifyH("LEFT")
    local function ShowValue() value:SetText(("%d%%"):format(AltStable.BackingOpacity() * 100 + 0.5)) end
    local updating = false
    local function Show(self)
        updating = true
        self:SetValue(AltStable.BackingOpacity())
        updating = false
        ShowValue()
    end
    slider:SetScript("OnShow", Show)
    slider:SetScript("OnValueChanged", function(self, to)
        if updating then return end
        local v = AltStable.SetBackingOpacity(to)
        ShowValue()
        if GameTooltip:IsOwned(self) then GameTooltip:SetText(Pct(v), 1, 1, 1) end
    end)
    slider:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(Pct(AltStable.BackingOpacity()), 1, 1, 1)
        GameTooltip:AddLine("How much of the scene shows through the tables. Higher reads "
            .. "better over bright scenery.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    slider:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Show(slider)

    local reset = CreateFrame("Button", nil, page, "BackdropTemplate")
    reset:SetSize(58, 20)
    reset:SetPoint("LEFT", value, "RIGHT", 6, 0)
    AltStable.ApplyBackdrop(reset, 0.12, 0.12, 0.12, 1)
    local resetLbl = reset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    resetLbl:SetAllPoints(); resetLbl:SetJustifyH("CENTER"); resetLbl:SetText("Reset")
    reset:SetScript("OnClick", function()
        AltStable.SetBackingOpacity(B.default)
        Show(slider)
    end)

    local hint = page:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hint:SetPoint("TOPLEFT", P + 60, Y - 22)
    hint:SetPoint("TOPRIGHT", -P, Y - 22)
    hint:SetJustifyH("LEFT"); hint:SetWordWrap(true)
    hint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    if AltStable.SkinIsGlass() then
        hint:SetText("How much of the scene shows through the tables. The lower it is, the harder "
            .. "small text is to read over bright scenery.")
    else
        hint:SetText("For the glass skins: the flat skin has nothing to see through.")
        slider:Disable()
        slider:SetAlpha(0.5)
        reset:Disable()
        reset:SetAlpha(0.5)
        value:SetAlpha(0.5)
    end

    AltStable._test.OptBacking = { slider = slider, reset = reset, hint = hint, value = value }
    return Y - 48
end

------------------------------------------------------------
-- Options > the Armory: from which level gear missing an enchant is marked
-- (#534). auditMinLevel had no control since AltTracker's options went; its
-- default is the level cap (Config.lua). Built outside the options builder,
-- as the Backing slider is. Returns the next Y.
--
--   Enchants    2 ───────────●── 60     Reset
------------------------------------------------------------
function AltStable.AuditLevelCap()
    return (AltStable.API and AltStable.API.LevelCap and AltStable.API.LevelCap()) or 60
end

function AltStable.AuditLevel()
    local cap = AltStable.AuditLevelCap()
    local set = AltStableConfig and tonumber(AltStableConfig.auditMinLevel)
    return set and math.max(2, math.min(cap, math.floor(set + 0.5))) or cap
end

function AltStable.BuildAuditLevelOption(page, P, Y)
    local cap = AltStable.AuditLevelCap()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("TOPLEFT", P, Y)
    label:SetText("Enchants")
    label:SetTextColor(unpack(AltStable.C.TEXT_NORM))

    local slider = CreateFrame("Slider", nil, page, "OptionsSliderTemplate")
    slider:SetPoint("TOPLEFT", P + 70, Y + 4)
    slider:SetWidth(270); slider:SetHeight(16)
    -- From 2, as the audit's floor is (AuditFloor in the Roster plugin).
    slider:SetMinMaxValues(2, cap)
    slider:SetValueStep(1)
    if slider.Low  then slider.Low:SetText("2") end
    if slider.High then slider.High:SetText(tostring(cap)) end

    local function Text(v) return ("Mark missing enchants from level %d"):format(v) end
    local updating = false
    local function Show(self)
        updating = true
        self:SetValue(AltStable.AuditLevel())
        updating = false
    end
    local function Set(v)
        v = math.max(2, math.min(cap, math.floor((tonumber(v) or cap) + 0.5)))
        AltStable.SetConfigValue("auditMinLevel", v)
        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        return v
    end
    slider:SetScript("OnShow", Show)
    slider:SetScript("OnValueChanged", function(self, value)
        if updating then return end
        local v = Set(value)
        if GameTooltip:IsOwned(self) then GameTooltip:SetText(Text(v), 1, 1, 1) end
    end)
    slider:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(Text(AltStable.AuditLevel()), 1, 1, 1)
        GameTooltip:AddLine("Below it, a bare slot on levelling gear is not marked.",
            nil, nil, nil, true)
        GameTooltip:Show()
    end)
    slider:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Show(slider)

    local reset = CreateFrame("Button", nil, page, "BackdropTemplate")
    reset:SetSize(58, 20)
    reset:SetPoint("LEFT", slider, "RIGHT", 16, 0)
    AltStable.ApplyBackdrop(reset, 0.12, 0.12, 0.12, 1)
    local resetLbl = reset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    resetLbl:SetAllPoints(); resetLbl:SetJustifyH("CENTER"); resetLbl:SetText("Reset")
    reset:SetScript("OnClick", function()
        Set(cap)
        Show(slider)
    end)

    local hint = page:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hint:SetPoint("TOPLEFT", P + 70, Y - 22)
    hint:SetPoint("TOPRIGHT", -P, Y - 22)
    hint:SetJustifyH("LEFT"); hint:SetWordWrap(true)
    hint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    hint:SetText("The Armory marks enchanted gear with a green +, and gear missing "
        .. "an enchant with an amber - from this level on (its Audit tab lists them).")
    AltStable._test.OptAuditLevel = { slider = slider, reset = reset, hint = hint }
    return Y - 60
end

------------------------------------------------------------
-- Docked as a drawer (#446): Warband's tab on the bank window.
--
-- The window itself goes in the drawer, not a copy of it: parented to a clip
-- frame whose left edge is the host's right edge, so it slides out from
-- behind the host and nothing shows left of that edge while it moves. The
-- clip frame never resizes (clipping a window being resized was dropped in
-- #150: the client clipped against a stale rect). Placed at the host's top,
-- as tall as the host or the tab's floor, whichever is more; the sidebar
-- shows its icons only, without touching the player's own setting; no
-- showcase and no opening fade. Dragging, maximize and the sidebar's button
-- are off. Undocked - the host's tab, the window's x, the host closing, or
-- the window closed any other way - it goes back where it was, at its size.
-- Internal: the one caller is Drawers.lua, which owns each host's tab.
------------------------------------------------------------
dock.TIME = 0.2   -- the slide, as the window's own trips (WINDOW_ANIM_TIME)
dock.EDGE = 50    -- room kept right of the drawer for the host's side tabs

-- Sidebar mode as shown: compact while docked, else the player's setting.
function dock.compact()
    return (dock.on or (AltStableConfig and AltStableConfig.sidebarCompact)) and true or false
end

-- The host's height and the room right of it, in the window's units: at its
-- resting scale (AltStable's, over UIParent's), not the frame's own, which an
-- opening fade holds at 96% for a moment (Codex on #591).
function dock.Units(v, region)
    local fs = (AltStableConfig and AltStableConfig.scale or 1.0)
             * ((UIParent and UIParent:GetEffectiveScale()) or 1)
    if fs <= 0 then fs = 1 end
    return (v or 0) * ((region and region:GetEffectiveScale()) or 1) / fs
end
-- The room right of the host's edge, less the side tabs' strip. The edge is
-- the host itself, or the panel a skin draws it on, wider than it (#689).
function dock.Room(edge)
    edge = edge or dock.edge or dock.host
    local right = edge and edge:GetRight()
    if not (right and UIParent) then return nil end
    return dock.Units(UIParent:GetWidth(), UIParent) - dock.Units(right, edge) - dock.EDGE
end
-- As tall as the window the player sees, or the highest floor asked since it
-- docked (dock.minH: the sidebar's, a tab's), whichever is more.
function dock.Height()
    local edge = dock.edge or dock.host
    return math.max(dock.Units(edge:GetHeight(), edge), dock.minH or 0)
end
-- Out of this frame's right edge, to the screen's corner.
function dock.Hang(edge)
    local clip = dock.clip
    dock.edge = edge
    clip:ClearAllPoints()
    clip:SetPoint("TOPLEFT", edge, "TOPRIGHT", 0, 0)
    clip:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", 0, 0)
end
-- Room for the tab at its floor, beside the host it's on.
function dock.Fits()
    local room = dock.Room()
    return not room or room >= math.max(dock.minW or 0, dock.MIN_W)
end
-- The display or the UI scale changed under the drawer (Codex on #591): with
-- no room left for its floor, it leaves the dock at once, and the host's
-- tabs go back to its edge (onUndocked). True when it left. `keep`: the
-- player did it from the sheet (AltStable's scale, a tab with a higher
-- floor), so the sheet stays up, floating, where it was before docking.
function dock.Recheck(keep)
    if dock.on and not dock.Fits() then
        dock.Finish(keep)
        return true
    end
    return false
end
-- Narrowed to the room, never under the tab's floor (dock.minW, from
-- EnsureWindowMinSize): a toolbar narrower than its floor loses controls.
-- A host with less room than the floor is refused at docking (Codex on #591).
function dock.Size(w)
    local room = dock.Room()
    if room and w > room then w = math.max(room, dock.minW or 0) end
    return w, dock.h
end
dock.MIN_W = 400   -- the least room a drawer docks in, whatever the tab's floor

-- To the top of its strata, the sheet just above the clip frame. Fresh under
-- UIParent the clip frame sat at the bottom of the strata, and Blizzard's
-- windows sit there too (CharacterFrame at level 1), so every addon frame in
-- it drew over the drawer: RestedXP's arrow at 1, its Active Targets title at
-- 4 (measured, /fp steps as stack, #597). Raised to 50 in game, both went
-- under it, and the sheet's 434 descendants followed its level (3..211 to
-- 52..260). Again whenever the host is raised (Drawers.lua): the panel
-- manager raises it on a relayout, the stats pane's for one (Codex on #598).
function dock.Raise()
    local clip = dock.clip
    if not (dock.on and clip and frame) then return end
    clip:Raise()
    frame:SetFrameLevel(clip:GetFrameLevel() + 1)
end

function dock.Place()
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", dock.clip, "TOPLEFT", dock.x or 0, 0)
end

function dock.StopSlide()
    if dock.runner then dock.runner:SetScript("OnUpdate", nil) end
    dock.done, dock.closing, dock.busy = nil, nil, nil
end

-- Slide to `target` (0 out, minus the width in), easing out, from wherever it
-- is now: a click mid-way turns it round. `done` runs when it gets there.
function dock.Slide(target, done)
    dock.StopSlide()
    dock.closing = target < 0 or nil
    local from = dock.x or target
    if not (AltStableConfig and AltStableConfig.enableOpenAnimation and frame:IsVisible()) then
        dock.x = target
        dock.Place()
        dock.closing = nil
        if done then done() end
        return
    end
    dock.done, dock.busy = done, true
    local runner = dock.runner or CreateFrame("Frame")
    dock.runner = runner
    local elapsed = 0
    runner:SetScript("OnUpdate", function(self, dt)
        elapsed = elapsed + (dt or 0)
        local p = math.min(1, elapsed / dock.TIME)
        -- Going in, to the width it has now: a refit on the way changes it,
        -- and the old width would leave a strip showing (Codex on #737).
        local to = dock.closing and -(frame:GetWidth() or 0) or target
        dock.x = from + (to - from) * (1 - (1 - p) * (1 - p))
        dock.Place()
        if p >= 1 then
            local fin = dock.done
            dock.StopSlide()
            if fin then fin() end
        end
    end)
    runner:Show()
end

-- Back where it was, now, and closed - or left up (`keep`), floating.
function dock.Finish(keep)
    if not dock.on then return end
    dock.StopSlide()
    local s, after = dock.saved or {}, dock.onUndocked
    dock.on, dock.host, dock.saved, dock.onClose, dock.onUndocked = false, nil, nil, nil, nil
    dock.minW, dock.minH, dock.edge = nil, nil, nil
    AltStable.UpdateResizeGrip()
    FinishWindowAnimation()
    if not keep then frame:Hide() end   -- its OnHide finds the dock already gone
    frame:SetParent(UIParent)
    frame:SetFrameStrata(s.strata or AltStable.WINDOW_STRATA)
    if s.level then frame:SetFrameLevel(s.level) end   -- its own again (#597)
    frame:SetScale(AltStableConfig and AltStableConfig.scale or 1.0)
    frame:SetClampedToScreen(true)
    if frame.maxBtn then frame.maxBtn:Show() end
    if frame.navBtn then frame.navBtn:Show() end
    frame:ClearAllPoints()
    local p = s.point
    if p then
        frame:SetPoint(p[1], p[2] or UIParent, p[3] or p[1], p[4] or 0, p[5] or 0)
    else
        ApplyWindowPosition()
    end
    wantW, wantH = s.wantW, s.wantH
    if dock.applySidebar then dock.applySidebar() end
    frame:SetSize(SizeFor(wantW or frame:GetWidth(), wantH or frame:GetHeight()))
    RelayoutWindow()
    if dock.clip then dock.clip:Hide() end
    if after then after() end
end

-- Dock the window beside `host` and slide it out. opts.open() puts the tab
-- up, run once the window is docked and shown, before the slide.
-- opts.edge: the frame whose right edge the drawer comes out of, when it
-- isn't the host's own (a skin's wider panel in it, #689).
-- opts.onClose: the window's x while docked (the host shuts its drawer).
-- opts.onUndocked: the window left the dock, however it happened.
-- Docked already to this host (shutting, say): out again from where it is.
-- Docked to another (the bank's drawer out, then the character window's tab):
-- there is one window, so it leaves that host at once, and that host's
-- onUndocked runs, before it docks here (#445).
function AltStable._DockWindow(host, opts)
    if not (host and UIParent and dock.build) then return false end
    dock.build()
    opts = type(opts) == "table" and opts or {}
    if dock.on and dock.host == host then
        dock.Slide(0)
        return true
    end
    -- No room for the tab's floor (opts.minPanelW, beside the icons-only
    -- sidebar): refused before anything changes, so a sheet up on another
    -- tab stays as it is (Codex on #591).
    local edge = opts.edge or host
    local room = dock.Room(edge)
    local need = math.max(dock.MIN_W, opts.minPanelW and (SIDEBAR_COMPACT_W + 1 + opts.minPanelW) or 0)
    if room and room < need then return false, "room" end
    if dock.on then dock.Finish() end   -- from another host: there only after the room check
    FinishWindowAnimation()
    if AltStable.FinishOpenAnimation then AltStable.FinishOpenAnimation() end
    local cam = AltStableCameraPresentation
    if frame:IsShown() and cam and cam.active and cam.Exit then cam:Exit("dock") end

    local s = { wantW = wantW, wantH = wantH, strata = frame:GetFrameStrata(), level = frame:GetFrameLevel() }
    if maxState.on then
        s.point = maxState.point   -- Restore's place, as a saved position is
        maxState.on, maxState.point = false, nil
        if AltStable.OnWindowMaximizedChanged then AltStable.OnWindowMaximizedChanged(false) end
    else
        local p, rel, rp, x, y = frame:GetPoint(1)
        s.point = p and { p, rel, rp, x, y } or nil
    end
    dock.on, dock.host, dock.saved = true, host, s
    AltStable.UpdateResizeGrip()
    dock.onClose, dock.onUndocked = opts.onClose, opts.onUndocked
    dock.busy, dock.minW = true, nil
    dock.minH = TITLE_H + (AltStable.GetSidebarFloor and AltStable.GetSidebarFloor() or 0)

    local clip = dock.clip or CreateFrame("Frame", nil, UIParent)
    dock.clip = clip
    dock.Hang(edge)
    clip:SetClipsChildren(true)
    local strata = host:GetFrameStrata() or "MEDIUM"
    clip:SetFrameStrata(strata)
    clip:Show()
    frame:SetParent(clip)
    frame:SetFrameStrata(strata)
    dock.Raise()
    frame:SetScale(AltStableConfig and AltStableConfig.scale or 1.0)
    frame:SetClampedToScreen(false)
    if frame.maxBtn then frame.maxBtn:Hide() end
    if frame.navBtn then frame.navBtn:Hide() end
    if dock.applySidebar then dock.applySidebar() end
    dock.h = dock.Height()
    frame:SetSize(SizeFor(wantW or frame:GetWidth(), wantH or frame:GetHeight()))
    dock.x = -(frame:GetWidth() or 0)
    dock.Place()
    AltStable.EnsureSheetVisible()
    dock.opening = true   -- the tab's floor is checked below, not as it's set
    if opts.open then opts.open() end
    FinishWindowAnimation()
    -- The sidebar's floor for the tab the drawer opened on: grouped (#633), a
    -- tab in a closed group adds its row. Raised, never lowered, so a larger
    -- minimum the tab just asked for stays.
    if AltStable.GetSidebarFloor then AltStable.EnsureWindowMinSize(0, TITLE_H + AltStable.GetSidebarFloor()) end
    dock.busy, dock.opening = nil, nil
    -- The tab asked for more than it declared (opts.minPanelW): not docked,
    -- the window put back as it was and closed. The caller opens it floating.
    if not dock.Fits() then
        dock.onUndocked = nil   -- it never docked, as far as the caller knows
        dock.Finish()
        return false, "room"
    end
    -- Measured once the tab has sized it: the slide starts flush behind the host.
    dock.x = -(frame:GetWidth() or 0)
    dock.Place()
    dock.Slide(0)
    return true
end

-- Slide back in and undock (`slide`), or undock at once.
function AltStable._UndockWindow(slide)
    if not dock.on then return false end
    -- A resize on its way (Single to Combined) lands first: the slide measures
    -- the width it ends at, and the trip's settle can't put the anchor it
    -- measured, flush with the host, back mid-slide (Codex on #591). Docking
    -- needs no such step: a slide out runs only from rest or a slide in, and
    -- no trip starts while the drawer moves (WindowAnimEnabled).
    FinishWindowAnimation()
    if slide and frame:IsVisible() then
        dock.Slide(-(frame:GetWidth() or 0), dock.Finish)
    else
        dock.Finish()
    end
    return true
end

-- The window while docked, and whether it is sliding back in.
function AltStable._DockedWindow()
    if not dock.on then return nil end
    return frame, dock.closing == true, dock.host
end
AltStable._test.dock = dock
AltStable._DockRaise = dock.Raise   -- Drawers.lua: the host raised (#597)
-- Drawers.lua: the host resized under the drawer (the character window's
-- stats pane). Out of room for the floor, it leaves the dock; otherwise the
-- sheet is sized again to the room there is now and laid out if that changed
-- it - it follows the host's edge, and kept its old width would run off the
-- screen (Codex on #592). `edge`: the frame whose right edge is the window's
-- now, where a skin just widened its panel or moved to another (#689); its
-- height is followed too. True when it left.
function AltStable._DockRecheck(edge)
    if dock.on and edge and edge ~= dock.edge then dock.Hang(edge) end
    if dock.Recheck() then return true end
    if not (dock.on and frame) then return false end
    FinishWindowAnimation()
    dock.h = dock.Height()
    local w0, h0 = frame:GetWidth(), frame:GetHeight()
    frame:SetSize(SizeFor(wantW or w0, wantH or h0))
    if frame:GetWidth() ~= w0 or frame:GetHeight() ~= h0 then RelayoutWindow() end
    return false
end

------------------------------------------------------------
-- Content-driven frame sizing
--
-- Width  = sidebar + frozen Name col + scrollable cols + vertical scrollbar
-- Height = title bar + column header + (clamped row count × ROW_HEIGHT) + footer
--
-- The section's static preferW/preferH on the SECTIONS table is no longer the
-- source of truth — those left empty borders around the table when the user
-- had fewer alts than the static height assumed, or when the addon was
-- toggled (ShowSheet used to reset to FRAME_W/FRAME_H, blowing away the
-- previous SwitchSection resize). Now the frame snaps tight to whatever's
-- being shown, so the grid feels attached to the frame edges.
------------------------------------------------------------

local MIN_BODY_ROWS = 4   -- minimum row slots so the frame doesn't shrink to a sliver
local MAX_BODY_ROWS = 22  -- cap so users with 50+ alts still get a scrollable view

local function ComputeContentSize()
    local rawRowCount = #displayList
    local rowCount    = rawRowCount
    if rowCount < MIN_BODY_ROWS then rowCount = MIN_BODY_ROWS end
    if rowCount > MAX_BODY_ROWS then rowCount = MAX_BODY_ROWS end

    -- Will the visible row count fit? If we capped rowCount below, that
    -- means the user has more characters than the viewport can show, so
    -- a vertical scrollbar will be needed. This is the single decision
    -- point for v-scrollbar gutter reservation.
    local needsV = rawRowCount > rowCount

    -- Width is determined entirely by columns + sidebar + frozen + maybe
    -- v-scrollbar gutter. There's no horizontal-scrollbar contribution to
    -- width because the h-scrollbar lives below the body, not beside it.
    local w = SIDEBAR_WIDTH + (FROZEN_WIDTH or 156) + GetScrollableWidth()
            + (needsV and SCROLLBAR_GUTTER_W or 4)
    -- Never narrower than the title beside the title bar's buttons: with the
    -- sidebar compact and only Name shown, Columns would cover "AltStable"
    -- (Codex review of #524). The grid fills a wider window.
    local titleMin = AltStable.GetTitleBarRequiredWidth and AltStable.GetTitleBarRequiredWidth() or 0
    if w < titleMin then w = titleMin end
    -- Nor narrower than the Skills view strip's tabs and note (#543), with
    -- no cooldown column at all.
    if viewStrip.on and viewStrip.MinWidth then
        local stripMin = SIDEBAR_WIDTH + viewStrip.MinWidth()
        if w < stripMin then w = stripMin end
    end
    -- Nor than the footer: its left and right texts, and the middle one
    -- centred between them. A tab with almost no column (Cooldowns with none,
    -- or columns hidden, the sidebar compact) ran them into each other.
    if totalsBar then
        local function W(fs) return fs and (tonumber(fs:GetStringWidth()) or 0) or 0 end
        local hb = totalsBar.hiddenBtn
        local right = W(totalsBar.right) + ((hb and hb:IsShown()) and ((tonumber(hb:GetWidth()) or 0) + 4) or 0)
        local footMin = SIDEBAR_WIDTH + 2 * (10 + math.max(W(totalsBar.left), right) + 16) + W(totalsBar.mid)
        if w < footMin then w = footMin end
    end

    -- Whether h-scroll is needed is decided by content width vs the
    -- viewport width AT THIS frame width — which we just computed.
    -- The viewport width = w - SIDEBAR_WIDTH - FROZEN_WIDTH - rightInset.
    local rightInset = needsV and SCROLLBAR_GUTTER_W or 2
    local viewportW  = w - SIDEBAR_WIDTH - FROZEN_WIDTH - rightInset
    local needsH     = GetScrollableWidth() > viewportW

    local h = TITLE_H                                       -- title bar
            + (HeaderTopY() - TITLE_H)                      -- gap title→header, the Skills strip (#543)
            + currentHeaderHeight                           -- column header
            + 1                                             -- separator under header
            + (rowCount * ROW_HEIGHT)                       -- body
            + (needsH and HSCROLL_GUTTER_H or 0)            -- h-scrollbar gutter
            + (AltStable.LAYOUT.FOOTER_HEIGHT or 22)       -- totals bar
            + 2                                             -- breath above frame border

    -- Sidebar height floor.
    --
    -- The sidebar holds N navigation buttons (the collapse chevron that was
    -- pinned beneath them is the title bar's button since #523; the Filter
    -- row and Hide-below checkbox are long gone). Plugins can register
    -- more buttons at runtime, so the required height is queried live, not
    -- hardcoded.
    --
    -- When the data grid is shorter than the sidebar — few alts on a
    -- single realm, realm collapsed, or any plugin section that returns
    -- a small list — the frame must still be tall enough that the last
    -- sidebar button doesn't overlap the totals bar. Force the frame
    -- height up to the sidebar minimum here. The body grid below pads
    -- itself with empty filler rows in UpdateRows() so the table reads
    -- as continuing past the last data row.
    local sidebarMin = TITLE_H + (AltStable.GetSidebarRequiredHeight and AltStable.GetSidebarRequiredHeight() or 0)
    if h < sidebarMin then h = sidebarMin end

    -- How small a dragged size may make this tab (#222): the title, the
    -- Skills strip, the footer and the frozen Name column across; the
    -- headers, two rows and the footer down, or the sidebar if taller.
    local floorW = math.max(titleMin, SIDEBAR_WIDTH + (FROZEN_WIDTH or 156) + 80,
                            (viewStrip.on and viewStrip.MinWidth) and SIDEBAR_WIDTH + viewStrip.MinWidth() or 0)
    if totalsBar then
        local function W(fs) return fs and (tonumber(fs:GetStringWidth()) or 0) or 0 end
        local hb = totalsBar.hiddenBtn
        local right = W(totalsBar.right) + ((hb and hb:IsShown()) and ((tonumber(hb:GetWidth()) or 0) + 4) or 0)
        floorW = math.max(floorW, SIDEBAR_WIDTH + 2 * (10 + math.max(W(totalsBar.left), right) + 16) + W(totalsBar.mid))
    end
    local floorH = math.max(sidebarMin, HeaderTopY() + currentHeaderHeight + 1 + 2 * ROW_HEIGHT
                            + HSCROLL_GUTTER_H + (AltStable.LAYOUT.FOOTER_HEIGHT or 22) + 2)

    return w, h, needsH, needsV, floorW, floorH
end
AltStable._test.ComputeContentSize = function() return ComputeContentSize() end

function ResizeFrameToContent()
    if not frame then return end
    FinishWindowAnimation()
    -- Plugins (Recipes, Options) manage their own sizing — don't fight them.
    if activeSection and activeSection._isPlugin then return end
    local w, h, needsH, needsV, floorW, floorH = ComputeContentSize()
    -- A size dragged for this tab (#222) replaces the fitted one, down to the
    -- tab's floor. The scrollbars follow from the real size (UpdateScroll).
    local id = activeSection and activeSection.id
    if id then
        winSize.natural[id] = { w, h }
        winSize.floors[id] = { floorW, floorH }
    end
    local uw, uh = winSize.For()
    if uw then w, h = math.max(uw, floorW), math.max(uh, floorH) end
    wantW, wantH = w, h
    winSize.PinCorner()
    -- Through the same clamp: a roster long enough to want more height than the
    -- display has is just as reachable as the Options tab asking for a fixed 760.
    -- Or the whole screen, while maximized.
    frame:SetSize(SizeFor(w, h))
    -- ComputeContentSize decides scrollbar visibility from row count and column
    -- width against the size it ASKED for.
    --
    -- That used to be the size the frame got, so the two were self-consistent by
    -- construction. They are not any more: the screen clamp can hand back
    -- something smaller, and then `needsH`/`needsV` describe a window that was
    -- not built. UpdateScroll re-measures from the real bodyScroll and corrects
    -- it - the failure mode is an extra vertical scrollbar appearing, not rows
    -- being stranded - but the guarantee this comment used to claim is gone, and
    -- claiming it anyway is how the next person trusts the wrong number.
    frame._layoutNeedsHScroll = needsH
    frame._layoutNeedsVScroll = needsV
    -- Apply final anchors and sync content sizes / scrollbar visibility.
    UpdateScroll()
end

------------------------------------------------------------
-- Section switching
------------------------------------------------------------

local function AdjustHeaderHeight(h)
    currentHeaderHeight = h
    if frozenHeader then frozenHeader:SetHeight(h) end
    -- The Name header fills its strip like every other header does its slot:
    -- left at the height it was built with, it sat in the middle of a taller
    -- strip, with dead space above and below it (#161 review).
    if nameHeader then nameHeader:SetHeight(h) end
    if headerScroll then headerScroll:SetHeight(h) end
    if headerContent then headerContent:SetHeight(h) end
    -- Body scroll TOPLEFT anchors are handled by ApplyContentAnchors via
    -- BodyTopY(), which reads currentHeaderHeight. UpdateScroll always runs
    -- after this in SwitchSection, so no need to set anchors here.
end

-- The data underlay belongs to the TABLE.
--
-- It spans the body viewports - below the column headers, above the footer -
-- while a plugin panel starts at the title bar and runs down to the footer.
-- Left shown underneath one, the part of the panel that overlapped it was two
-- layers of pane and the part above it was one: a hard horizontal seam about
-- 30px below the title, and another near the bottom. Invisible while those
-- panels were opaque, which is why it has been there since the underlay was.
--
-- Called from BOTH routes, because a plugin button does not go through
-- SwitchSection - it swaps activeSection and calls OnActivate itself, and
-- putting this in one of the two would have covered the way back and not the
-- way in.
local function ShowDataUnderlay(show)
    if AltStable._dataBG then AltStable._dataBG:SetShown(show) end
end

-- The frozen column for a tab (#566): Name (140), or the faction in
-- Reputations by faction, wider so the names read whole. Its width goes to
-- the frozen header, every pooled frozen row and its label; the scroll anchors
-- and the window's size read FROZEN_WIDTH at the next layout. The frozen
-- header is configured for the column, so it sorts by it and says what it is.
local function ApplyFrozenColumn(section)
    local col = (section and section.transposed) and repView.FACTION_COL or AltStable.Columns[1]
    if NAME_COL_WIDTH == col.width and (not nameHeader or nameHeader.col == col) then return end
    NAME_COL_WIDTH = col.width
    FROZEN_WIDTH   = 10 + NAME_COL_WIDTH + 6
    if frozenHeader then frozenHeader:SetWidth(FROZEN_WIDTH) end
    for _, pool in pairs(rowPools) do
        for _, frow in ipairs(pool.frozenRows) do
            frow:SetWidth(FROZEN_WIDTH)
            if frow.nameLabel then frow.nameLabel:SetWidth(NAME_COL_WIDTH) end
        end
    end
    if nameHeader then ConfigureHeader(nameHeader, col) end
end
AltStable._test.FrozenWidth = function() return FROZEN_WIDTH, NAME_COL_WIDTH end

local function SwitchSectionNow(section)
    -- If a plugin is currently active, deactivate it first
    if activeSection._isPlugin and activeSection.OnDeactivate then
        activeSection.OnDeactivate(frame)
    end

    -- If the previous section was a plugin, restore the normal content frames
    if activeSection._isPlugin and frame then
        if frame.bodyScroll   then frame.bodyScroll:Show()   end
        if frame.frozenScroll then frame.frozenScroll:Show() end
        if frame.headerScroll then frame.headerScroll:Show() end
        if frame.frozenHeader then frame.frozenHeader:Show() end
        if frame.hScrollBar   then frame.hScrollBar:Show()  end
        if frame.totalsBar    then frame.totalsBar:Show()   end
    end

    activeSection = section
    AltStable.TabActivating(section)
    if AltStable.UpdateColumnsButton then AltStable.UpdateColumnsButton() end
    -- A closed group (#633) shows the tab that's open: placed again even when
    -- the window keeps its size.
    if frame and frame.sidebar and frame.sidebar.Place then frame.sidebar.Place() end
    -- The Skills view strip (#543): shown for Skills and its views, the view
    -- remembered for the sidebar button. Before the header is placed.
    -- Skills' views only: Reputations' layout is a setting, not the last view
    -- shown, and visiting it must not make Skills forget Cooldowns (#566).
    if section.id == "skills" then viewStrip.last = nil
    elseif section.parent == "skills" then viewStrip.last = section end
    if viewStrip.Set then viewStrip.Set(section) end

    ShowDataUnderlay(not section._isPlugin)

    -- Adjust header height for this section
    AdjustHeaderHeight(section.headerHeight or HEADER_HEIGHT)

    -- Highlight active sidebar button using theme accent
    local ar, ag, ab = AltStable.GetAccentRGB()
    for _, btn in ipairs(sidebarBtns) do
        if btn.sectionId == viewStrip.Nav(section) then
            AltStable.SkinButtonActive(btn)
            btn.lbl:SetTextColor(ar, ag, ab)
            if btn.icon then btn.icon:SetAlpha(1.0) end
            AltStable.SkinStripe(btn.accentStripe, true, ar, ag, ab)
        else
            AltStable.SkinButtonIdle(btn)
            btn.lbl:SetTextColor(AltStable.SkinNavDim())
            if btn.icon then btn.icon:SetAlpha(0.65) end
            AltStable.SkinStripe(btn.accentStripe, false)
        end
    end

    ApplyFrozenColumn(section)
    BuildScrollableColsForSection(section)
    -- This tab's own sort (#160), checked against the columns it now has.
    if not section._isPlugin then LoadSortFor(section) end
    AdjustHeaderHeight(section.headerHeight or HEADER_HEIGHT)
    BuildHeaders()
    UpdateScroll()
    local needed=CountVisibleRows()
    EnsureRows(needed)
    BuildDisplayList()
    UpdateRows()
    UpdateTotalsBar()

    -- Snap the frame to the actual content size for this section.
    -- Plugins (and the built-in Options pseudo-section) manage their own
    -- size in OnActivate, so ResizeFrameToContent early-outs for them.
    ResizeFrameToContent()
end

-- A tab switch glides to the new tab's size, as maximize does (#159). The tab
-- is built at once at its own size; only the window's rect travels, and the
-- grid clips itself in its scroll frames on the way.
local function SwitchSection(section)
    AnimateWindowChange(function() SwitchSectionNow(section) end, nil, true)
end

-- Reputations' layout (#566): saved on this computer (repLayout is not in the
-- settings sync), and the tab switched to it in place when it is the one shown.
-- The Columns menu it was picked from belongs to the view it leaves: closed.
function AltStable.SetRepLayout(byFaction)
    AltStable.SetConfigValue("repLayout", byFaction and "factions" or nil)
    if AltStable.CloseCharacterMenu then AltStable.CloseCharacterMenu() end
    if frame and activeSection and (activeSection.id == "rep" or activeSection.parent == "rep") then
        local target = SectionWithId(byFaction and "repFactions" or "rep")
        if target and activeSection ~= target then SwitchSection(target) end
    end
end

------------------------------------------------------------
-- The title bar's menu buttons: Columns (#523) and Filter (#513)
------------------------------------------------------------
-- Out here: the window's builder is at Lua 5.1's 200 locals.

-- The chevron's three points around its centre: a "v" closed, a "^" open.
local function ChevronPoints(open)
    local d = open and -1 or 1
    return { -3.5, 1.75 * d }, { 0, -1.75 * d }, { 3.5, 1.75 * d }
end
AltStable._test.ChevronPoints = ChevronPoints

-- A word and a chevron, up while its menu is open. open(button, onClose)
-- opens the menu under the button and says whether it did; lines(), optional,
-- adds what is picked to the tooltip.
function AltStable.MakeTitleMenuButton(titleBar, text, tip, open, lines)
    local btn = CreateFrame("Button", nil, titleBar, "BackdropTemplate")
    btn:SetHeight(18)
    btn:SetFrameLevel(titleBar:GetFrameLevel() + 5)
    AltStable.ApplyBackdrop(btn, 0.12, 0.12, 0.12, 1)
    local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lbl:SetPoint("LEFT", btn, "LEFT", 7, 0)
    lbl:SetText(text)
    -- A chevron (the owner's mock-up), down while closed and up while open:
    -- two lines meeting in the middle of this square. Without lines, the
    -- headers' sort arrow stands in.
    local arrow = btn:CreateTexture(nil, "OVERLAY")
    arrow:SetSize(9, 9)
    arrow:SetPoint("LEFT", lbl, "RIGHT", 4, 0)
    arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
    local chevron
    if btn.CreateLine then
        local l1, l2 = btn:CreateLine(nil, "OVERLAY"), btn:CreateLine(nil, "OVERLAY")
        if l1 and l2 and l1.SetStartPoint then
            chevron = { l1, l2 }
            for _, l in ipairs(chevron) do
                l:SetThickness(1.5)
                l:SetColorTexture(1, 0.82, 0, 1)
            end
            arrow:SetAlpha(0)       -- kept as the lines' anchor
        end
    end
    local function Arrow(up)
        if chevron then
            local a, b, c = ChevronPoints(up)
            chevron[1]:SetStartPoint("CENTER", arrow, a[1], a[2])
            chevron[1]:SetEndPoint("CENTER", arrow, b[1], b[2])
            chevron[2]:SetStartPoint("CENTER", arrow, b[1], b[2])
            chevron[2]:SetEndPoint("CENTER", arrow, c[1], c[2])
        else
            -- Down while closed, up while open.
            AltStable.SortArrowTexCoord(arrow, up)
        end
        btn._open = up and true or false
    end
    btn._arrow = arrow
    Arrow(false)
    local lw = lbl.GetStringWidth and tonumber(lbl:GetStringWidth()) or 0
    btn:SetWidth(math.max(lines and 0 or 64, 7 + lw + 4 + 9 + 7))
    btn:SetScript("OnClick", function()
        if GameTooltip:IsOwned(btn) then GameTooltip:Hide() end
        if open(btn, function() Arrow(false) end) then Arrow(true) end
    end)
    btn:SetScript("OnEnter", function()
        btn:SetBackdropColor(0.22, 0.22, 0.22, 1)
        GameTooltip:SetOwner(btn, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText(text)
        GameTooltip:AddLine(tip, 1, 1, 1, true)
        for _, l in ipairs(lines and lines() or {}) do GameTooltip:AddLine(l, 1, 0.82, 0, true) end
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function()
        btn:SetBackdropColor(0.12, 0.12, 0.12, 1)
        if GameTooltip:IsOwned(btn) then GameTooltip:Hide() end
    end)
    return btn
end

-- The cross beside Filter, shown while a filter is on.
function AltStable.MakeFilterClearButton(titleBar)
    local btn = CreateFrame("Button", nil, titleBar, "BackdropTemplate")
    btn:SetSize(18, 18)
    btn:SetFrameLevel(titleBar:GetFrameLevel() + 5)
    AltStable.ApplyBackdrop(btn, 0.12, 0.12, 0.12, 1)
    local x = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    x:SetPoint("CENTER", 0, 0)
    x:SetText("\195\151")   -- U+00D7
    btn:SetScript("OnClick", function()
        if GameTooltip:IsOwned(btn) then GameTooltip:Hide() end
        AltStable.Filter.Clear()
    end)
    btn:SetScript("OnEnter", function()
        btn:SetBackdropColor(0.22, 0.22, 0.22, 1)
        GameTooltip:SetOwner(btn, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("Clear the filter")
        for _, l in ipairs(AltStable.Filter.Lines()) do GameTooltip:AddLine(l, 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function()
        btn:SetBackdropColor(0.12, 0.12, 0.12, 1)
        if GameTooltip:IsOwned(btn) then GameTooltip:Hide() end
    end)
    btn:Hide()
    return btn
end

------------------------------------------------------------
-- Main frame
------------------------------------------------------------

local function CreateFrameIfNeeded()
    if frame then return end

    AltStableConfig = AltStableConfig or {}

    ComputeFrozenWidth()
    BuildScrollableColsForSection(activeSection)

    frame=CreateFrame("Frame","AltStableSheet",UIParent,"BackdropTemplate")
    frame:SetSize(FRAME_W, FRAME_H)
    ApplyWindowPosition()
    frame:SetFrameStrata(AltStable.WINDOW_STRATA); frame:SetToplevel(true)
    -- The window is either a flat backdrop or the glass material, never both:
    -- a backdrop is an opaque square, and inside a rounded body it would draw
    -- the corners straight back on - the same mistake the fills below make.
    -- Tooltips raised from anywhere inside this window are ours; the plugins'
    -- panels are its children, so one mark covers them. See MarkTooltipHost.
    -- (The hooks go in at the END of this function, not here: see below.)
    if AltStable.MarkTooltipHost then AltStable.MarkTooltipHost(frame) end
    AltStable.glass = AltStable.SkinWindow(frame, "large", { header = TITLE_H })
    AltStable.SkinApplyClassTint(AltStable.glass)
    if not AltStable.glass then
        AltStable.ApplyBackdrop(frame,
            AltStable.C.BG_MAIN[1], AltStable.C.BG_MAIN[2],
            AltStable.C.BG_MAIN[3], AltStable.C.BG_MAIN[4])
    end
    frame:SetScale(AltStableConfig.scale or 1.0)
    -- Fitting is not the same as being ON the display. The position is
    -- remembered from whenever it was last dragged, and a window that fits can
    -- still have been saved with its bottom past the edge - which is what the
    -- Options tab did, because growing taller moves the bottom down while the
    -- saved anchor holds the top still.
    frame:SetClampedToScreen(true)
    AltStable._test = AltStable._test or {}
    AltStable._test.frame = frame
    frame:SetMovable(true)
    AltStable.BuildResizeGrip(frame)
    -- THE WINDOW EATS THE MOUSE (#74).
    --
    -- It did not, and the comment here said "drag handled by titleBar" - true,
    -- and it is why nobody noticed the rest. A frame with the mouse disabled is
    -- transparent to it, so the 3D world underneath kept receiving mouseover
    -- through every part of this window that is not a row or a button: the
    -- sidebar, the gaps between rows, the footer, the whole panel on a plugin
    -- tab. In a city that is a unit tooltip following your cursor across the
    -- sheet the entire time, and the glass made it plain because you can see
    -- the player standing behind the window.
    --
    -- Dragging still belongs to the title bar; enabling the mouse here only
    -- stops clicks and hovers falling through to the world behind.
    frame:EnableMouse(true)
    -- Recorded at BUILD, because by the time a test can look, a capture's
    -- blackout may have turned it off and its restore turned it back on - so
    -- "the window takes the mouse" answers yes either way and the decision
    -- made here goes unasserted.
    AltStable._test.frameMouseAtBuild = frame:IsMouseEnabled()

    -- AND THE MOUSE FOLLOWS THE ALPHA, whoever sets it.
    --
    -- An invisible frame that still takes the mouse is a dead zone with nothing
    -- on screen to explain it, and this window is hidden by ALPHA in three
    -- different places - the open fade, its own capture blackout, and the
    -- probe's, which is a separate addon reaching in and knows nothing about
    -- any contract of ours. Pairing EnableMouse with each SetAlpha by hand
    -- covers the ones we can see and misses that third one entirely.
    --
    -- Hooked, so it cannot be missed: invisible means click-through, by
    -- construction, with no timing assumption about when a capture ends. The
    -- hook writes EnableMouse, never SetAlpha, so it cannot call itself.
    if type(hooksecurefunc) == "function" then
        hooksecurefunc(frame, "SetAlpha", function(self, a)
            self:EnableMouse((tonumber(a) or 1) > 0)
        end)
    end
    tinsert(UISpecialFrames,"AltStableSheet")
    -- A PARENT'S HIDE IS NOT A CLOSE. Hiding UIParent - a portrait capture, or
    -- Alt+Z - fires OnHide on every child still shown, this window included
    -- when it sits under UIParent, and showing it again fires OnShow. Neither
    -- is the player closing or opening the sheet, and treating them as such
    -- tore the showcase down mid-capture and replayed the whole opening
    -- afterwards. The window can tell for itself: after a parent's hide its
    -- own shown flag is still set. That replaced a `capturing` flag another
    -- file set for the whole capture, which could not tell a parent's hide
    -- from a REAL close in the middle of one - so Alt+Z mid-capture closed the
    -- sheet and left the camera showcase running with nothing to end it (#89).
    local hiddenByParent = false
    frame:SetScript("OnShow", function()
        if hiddenByParent then
            hiddenByParent = false      -- the parent came back; we never left
            return
        end
        -- Live sync's safety net (#603): an own account not heard from for a
        -- while is asked now, drawer or not.
        if AltStable.LivePullIfStale then AltStable.LivePullIfStale() end
        -- Opened as the bank's drawer (#446): its slide is the opening, with
        -- no showcase and no fade.
        if dock.on then
            if AltStable.AskWhoIsOnline then AltStable.AskWhoIsOnline() end
            return
        end
        -- Camera presentation runs first so the frame-shift it performs
        -- happens before the open-animation alpha fade — otherwise the
        -- frame would fade in at its old position and jump.
        if AltStableCameraPresentation and AltStableCameraPresentation.Enter then
            AltStableCameraPresentation:Enter()
        end
        -- Last Online: who is on our other account, asked now that it shows.
        if AltStable.AskWhoIsOnline then AltStable.AskWhoIsOnline() end
        if AltStable._PlayOpenAnimation then
            AltStable._PlayOpenAnimation(frame)
        end
    end)
    -- The sheet CLOSING, however it happens.
    local function Closed()
        hiddenByParent = false
        winSize.moving = nil   -- closed by a key in the middle of a drag
        -- A trip running - a group opening (#633), a tab's resize - ends with
        -- the window rather than ticking on behind it (Codex on #633).
        FinishWindowAnimation()
        -- The character menu goes with the window that raised it (#69). It is
        -- FULLSCREEN_DIALOG with a full-screen click-catcher under it, so a
        -- menu outliving the sheet is not a stray widget - it is an invisible
        -- sheet of glass over the whole game that eats every click until
        -- something else closes it.
        if AltStable.CloseCharacterMenu then AltStable.CloseCharacterMenu() end
        -- An item's popup (the copy line, a name being typed) and a send the
        -- sheet started go with it too: the popup is parented to nothing, so
        -- it would stay up, with the keyboard, after the game UI comes back
        -- (#584, Codex review of #586).
        if AltStable.Items then AltStable.Items.Release(frame) end
        if AltStableCameraPresentation and AltStableCameraPresentation.Exit then
            AltStableCameraPresentation:Exit("sheet-hide")
        end
        -- Closed while docked (Escape, the minimap button): undocked, so it
        -- opens where it was next time (#446).
        if dock.on then dock.Finish() end
    end
    frame:SetScript("OnHide", function()
        if frame:IsShown() then
            hiddenByParent = true       -- see OnShow: not a close
            return
        end
        Closed()
    end)
    -- Closed while its parent is ALREADY hidden - Escape during a capture with
    -- the sheet under UIParent. The window was not visible, so the client
    -- fires no OnHide: without this nothing ends the showcase, and the stale
    -- `hiddenByParent` swallows the next real open's OnShow.
    if type(hooksecurefunc) == "function" then
        hooksecurefunc(frame, "Hide", function()
            if hiddenByParent then Closed() end
        end)
        -- The sheet's effective scale changes with its own scale: AltStable's
        -- scale, and the presentation's lift and drop, which set the scale
        -- right after the parent (LibShowcase I.Lift, I.DropRecord). The
        -- column dividers follow (#563).
        hooksecurefunc(frame, "SetScale", RefreshHairlines)
    end

    -- The camera presentation reparents this sheet out from under UIParent while
    -- it hides the game UI, so it needs a handle to it.
    if AltStableCameraPresentation then
        AltStableCameraPresentation.sheetFrame = frame
    end

    --------------------------------------------------------
    -- Title bar — full-width, spans the top of the frame.
    -- Owns drag, title text, and close button.
    --------------------------------------------------------

    local titleBar = CreateFrame("Frame", nil, frame)
    titleBar:SetPoint("TOPLEFT",  frame, "TOPLEFT",  0, 0)
    titleBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT",  0, 0)
    titleBar:SetHeight(TITLE_H)
    titleBar:EnableMouse(true)
    titleBar:RegisterForDrag("LeftButton")
    -- A maximized window stays put (and SaveWindowPosition will not record its
    -- centred position: Restore goes back to where it was).
    titleBar:SetScript("OnDragStart", function()
        if maxState.on or dock.on then return end   -- the drawer stays at its bank
        FinishWindowAnimation()                     -- or it goes on placing the window
        winSize.moving = true
        frame:StartMoving()
    end)
    titleBar:SetScript("OnDragStop",  function()
        winSize.moving = nil
        frame:StopMovingOrSizing()
        winSize.ChooseCorner()
        SaveWindowPosition()
        winSize.CheckLayout()   -- a first layout the drag put off
    end)

    -- Title bar background (slightly lighter than main to distinguish)
    local tbBg = titleBar:CreateTexture(nil, "BACKGROUND")
    tbBg:SetAllPoints()
    tbBg:SetColorTexture(0.10, 0.10, 0.10, 1)

    -- Bottom separator on title bar
    local tbSep = titleBar:CreateTexture(nil, "OVERLAY")
    tbSep:SetHeight(1)
    tbSep:SetPoint("BOTTOMLEFT",  titleBar, "BOTTOMLEFT",  0, 0)
    tbSep:SetPoint("BOTTOMRIGHT", titleBar, "BOTTOMRIGHT", 0, 0)
    tbSep:SetColorTexture(0, 0, 0, 1)

    -- Under glass the band is lighter than the body rather than darker, and is
    -- clipped to the window so it stops squaring off the top corners. Called
    -- after both textures exist because it restyles them in place.
    AltStable.SkinTitleBand(titleBar, frame, tbBg, tbSep)
    -- Exposed so a test can prove the CALL happens, not merely that the helper
    -- works when called: the helper had fifteen assertions on it and the line
    -- that invokes it had none, so deleting this line changed nothing the suite
    -- could see.
    AltStable._test = AltStable._test or {}
    AltStable._test.titleBar, AltStable._test.titleBarBG = titleBar, tbBg
    -- The nav buttons, so a test can ask what SwitchSection actually painted.
    -- Twice now a helper has been fully asserted while the line calling it had
    -- no coverage at all, and deleting the call changed nothing the suite saw.
    AltStable._test.sidebarBtns = sidebarBtns

    -- The title (#523, the owner's mock-up): "AltStable" over the sidebar, a
    -- bar in the accent at the sidebar's edge, then the tab's name. Placed by
    -- PlaceTitle, below, once the buttons and the sidebar exist.
    local titleText = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    titleText:SetPoint("LEFT", titleBar, "LEFT", 12, 0)
    titleText:SetText("AltStable")
    -- Over a band the world shows through, so it needs the shadow.
    AltStable.SkinText(titleText)
    local titleSep = titleBar:CreateTexture(nil, "OVERLAY")
    titleSep:SetSize(1, 16)
    local sectionText = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    sectionText:SetJustifyH("LEFT")
    sectionText:SetWordWrap(false)     -- a narrow window cuts it short, never wraps it
    AltStable.SkinText(sectionText)
    AltStable._test.titleText, AltStable._test.titleSep, AltStable._test.sectionText = titleText, titleSep, sectionText
    local function UpdateTitleTextColor()
        titleText:SetTextColor(AltStable.SkinTitleColor())
        sectionText:SetTextColor(AltStable.SkinTitleColor())
        local ar, ag, ab = AltStable.GetAccentRGB()
        titleSep:SetColorTexture(ar, ag, ab, 0.9)
    end
    UpdateTitleTextColor()
    AltStable.RegisterThemeCallback(UpdateTitleTextColor)

    -- Close button inside title bar, far right
    local close = CreateFrame("Button", nil, titleBar, "BackdropTemplate")
    close:SetSize(18, 18)
    close:SetPoint("RIGHT", titleBar, "RIGHT", -6, 0)
    close:SetFrameLevel(titleBar:GetFrameLevel() + 5)
    AltStable.ApplyBackdrop(close, 0.18, 0.05, 0.05, 1)
    local closeX = close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    closeX:SetAllPoints(); closeX:SetJustifyH("CENTER"); closeX:SetText("|cffdddddd×|r")
    -- Docked, the x shuts the drawer, as its tab on the bank does (#446).
    close:SetScript("OnClick",  function()
        if dock.on and dock.onClose then dock.onClose() else frame:Hide() end
    end)
    AltStable._test.closeBtn = close
    close:SetScript("OnEnter",  function() close:SetBackdropColor(0.35, 0.08, 0.08, 1) end)
    close:SetScript("OnLeave",  function() close:SetBackdropColor(0.18, 0.05, 0.05, 1) end)

    -- The portrait capture button (#89). The capture is Capture.lua: it hides
    -- the interface, borrows this window's ALPHA rather than hiding it (OnHide
    -- would tear the camera showcase down; the SetAlpha hook above gives the
    -- mouse back with it) and restores everything on every way out. This
    -- button used to run a second, single-screenshot path of its own for the
    -- retired armory pipeline, which nothing read.
    local function CapturePortraitFromSheet()
        if AltStable.CapturePortrait then AltStable.CapturePortrait() end
    end

    -- Maximize / restore (#150). The glyph is drawn, not typed: one outlined
    -- box to maximize, two overlapping ones to restore, as every OS shows it.
    local maxBtn = CreateFrame("Button", nil, titleBar, "BackdropTemplate")
    maxBtn:SetSize(18, 18)
    maxBtn:SetPoint("RIGHT", close, "LEFT", -6, 0)
    maxBtn:SetFrameLevel(titleBar:GetFrameLevel() + 5)
    AltStable.ApplyBackdrop(maxBtn, 0.12, 0.12, 0.12, 1)
    local function Box(w, h, x, y)
        local box = {}
        local function Edge(p1, p2, ew, eh)
            local t = maxBtn:CreateTexture(nil, "OVERLAY")
            t:SetColorTexture(0.87, 0.87, 0.87, 1)
            if ew then t:SetWidth(ew) else t:SetHeight(eh) end
            t:SetPoint(p1[1], maxBtn, "CENTER", x + p1[2], y + p1[3])
            t:SetPoint(p2[1], maxBtn, "CENTER", x + p2[2], y + p2[3])
            box[#box + 1] = t
        end
        local hw, hh = w / 2, h / 2
        Edge({ "TOPLEFT", -hw, hh },     { "TOPRIGHT", hw, hh },       nil, 2)  -- the title edge
        Edge({ "BOTTOMLEFT", -hw, -hh }, { "BOTTOMRIGHT", hw, -hh },   nil, 1)
        Edge({ "TOPLEFT", -hw, hh },     { "BOTTOMLEFT", -hw, -hh },   1)
        Edge({ "TOPRIGHT", hw, hh },     { "BOTTOMRIGHT", hw, -hh },   1)
        return box
    end
    local glyphMax     = Box(10, 8, 0, 0)
    local glyphRestore = Box(7, 6, 1.5, 1.5)
    for _, t in ipairs(Box(7, 6, -1.5, -1.5)) do glyphRestore[#glyphRestore + 1] = t end
    local function ShowGlyph()
        local on = maxState.on
        for _, t in ipairs(glyphMax)     do if on then t:Hide() else t:Show() end end
        for _, t in ipairs(glyphRestore) do if on then t:Show() else t:Hide() end end
    end
    ShowGlyph()
    local function MaxTip()
        GameTooltip:SetOwner(maxBtn, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText(maxState.on and "Restore size" or "Maximize")
        GameTooltip:Show()
    end
    maxBtn:SetScript("OnClick", function()
        AltStable.SetWindowMaximized(not maxState.on)
        if GameTooltip:IsOwned(maxBtn) then MaxTip() end
    end)
    maxBtn:SetScript("OnEnter", function()
        maxBtn:SetBackdropColor(0.22, 0.22, 0.22, 1)
        MaxTip()
    end)
    maxBtn:SetScript("OnLeave", function()
        maxBtn:SetBackdropColor(0.12, 0.12, 0.12, 1)
        if GameTooltip:IsOwned(maxBtn) then GameTooltip:Hide() end
    end)
    AltStable.OnWindowMaximizedChanged = function() ShowGlyph() end
    AltStable._test.maxBtn = maxBtn
    frame.maxBtn = maxBtn   -- hidden while docked (#446)
    AltStable._test.MaxGlyphs = function() return glyphMax, glyphRestore end

    -- Set in the blocks below, used by the sidebar's mode and the tab switch.
    local ShowNavGlyph, PlaceTitle

    -- Collapse / expand the sidebar (#150), beside Maximize (#523; it was a
    -- chevron at the sidebar's foot). The glyph is drawn: a window with its
    -- left pane, filled while the sidebar is full, empty while it's icons only.
    local navBtn = CreateFrame("Button", nil, titleBar, "BackdropTemplate")
    do   -- its own block: this function is at Lua 5.1's 200 locals
        frame.navBtn = navBtn   -- hidden while docked (#446)
        navBtn:SetSize(18, 18)
        navBtn:SetPoint("RIGHT", maxBtn, "LEFT", -6, 0)
        navBtn:SetFrameLevel(titleBar:GetFrameLevel() + 5)
        AltStable.ApplyBackdrop(navBtn, 0.12, 0.12, 0.12, 1)
        local function NavEdge(x1, y1, x2, y2)
            local t = navBtn:CreateTexture(nil, "OVERLAY")
            t:SetColorTexture(0.87, 0.87, 0.87, 1)
            t:SetPoint("TOPLEFT", navBtn, "CENTER", x1, y1)
            t:SetPoint("BOTTOMRIGHT", navBtn, "CENTER", x2, y2)
            return t
        end
        NavEdge(-6, 5, 6, 4)     -- top
        NavEdge(-6, -4, 6, -5)   -- bottom
        NavEdge(-6, 5, -5, -5)   -- left
        NavEdge(5, 5, 6, -5)     -- right
        NavEdge(-2, 5, -1, -5)   -- the pane's edge
        local navPane = NavEdge(-5, 4, -2, -4)
        navPane:SetColorTexture(0.87, 0.87, 0.87, 0.75)
        -- Set from the sidebar's mode (ApplySidebarMode, below).
        function ShowNavGlyph(compact)
            if compact then navPane:Hide() else navPane:Show() end
        end
        local function NavTipShow()
            GameTooltip:SetOwner(navBtn, "ANCHOR_BOTTOMLEFT")
            GameTooltip:SetText(AltStableConfig.sidebarCompact and "Expand sidebar" or "Collapse sidebar")
            GameTooltip:Show()
        end
        navBtn:SetScript("OnClick", function()
            AltStable.SetSidebarCompact(not AltStableConfig.sidebarCompact)
            if GameTooltip:IsOwned(navBtn) then NavTipShow() end
        end)
        navBtn:SetScript("OnEnter", function()
            navBtn:SetBackdropColor(0.22, 0.22, 0.22, 1)
            NavTipShow()
        end)
        navBtn:SetScript("OnLeave", function()
            navBtn:SetBackdropColor(0.12, 0.12, 0.12, 1)
            if GameTooltip:IsOwned(navBtn) then GameTooltip:Hide() end
        end)
        AltStable._test.navBtn, AltStable._test.navPane = navBtn, navPane
    end

    local refBtn = CreateFrame("Button", nil, titleBar, "BackdropTemplate")
    refBtn:SetSize(18, 18)
    -- A gap between the window's own controls and the sheet's, with a bar in
    -- it (#523, the owner's mock-up).
    refBtn:SetPoint("RIGHT", navBtn, "LEFT", -14, 0)
    do local ctlSep = titleBar:CreateTexture(nil, "OVERLAY")
    ctlSep:SetSize(1, 16)
    ctlSep:SetPoint("CENTER", navBtn, "LEFT", -7, 0)
    ctlSep:SetColorTexture(1, 1, 1, 0.25)
    AltStable._test.ctlSep = ctlSep end
    refBtn:SetFrameLevel(titleBar:GetFrameLevel() + 5)
    AltStable.ApplyBackdrop(refBtn, 0.12, 0.12, 0.12, 1)
    local refIcon = refBtn:CreateTexture(nil, "OVERLAY")
    refIcon:SetPoint("CENTER")
    refIcon:SetSize(13, 13)
    refIcon:SetTexture("Interface\\ICONS\\INV_Misc_Spyglass_02")
    -- Custom richer tooltip, parented to the sheet so it rides along when the
    -- presentation lifts the sheet out from under UIParent. (GameTooltip is also
    -- lifted during the showcase, so it would work too, but this one is a purpose
    -- built multi-line panel.)
    local refTip = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    refTip:SetFrameStrata("TOOLTIP")
    refTip:SetToplevel(true)
    refTip:SetFrameLevel(200)
    refTip:SetPoint("TOPRIGHT", refBtn, "BOTTOMRIGHT", 0, -5)
    refTip:SetSize(258, 62)
    -- A floating surface with its own outline, even though it is parented to
    -- the sheet: TOOLTIP strata, toplevel, its own frame level, and it draws
    -- clear of the window. So it gets the material like the menu and the toast
    -- rather than being left as one flat panel beside them.
    if not AltStable.SkinWindow(refTip, "small") then
        AltStable.ApplyBackdrop(refTip, 0.05, 0.05, 0.05, 0.96)
    end
    local refTipText = refTip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    AltStable.SkinText(refTipText)
    AltStable._test.refTip, AltStable._test.refTipText = refTip, refTipText
    -- The button, so a test can drive the REAL hover rather than calling the
    -- re-levelling helper itself - the bug was the hover not calling it.
    AltStable._test.refBtn = refBtn
    AltStable._test.CapturePortraitFromSheet = CapturePortraitFromSheet
    refTipText:SetPoint("TOPLEFT", 9, -8)
    refTipText:SetPoint("BOTTOMRIGHT", -9, 8)
    refTipText:SetJustifyH("LEFT"); refTipText:SetJustifyV("TOP")
    -- The Companion is said up front (owner's call, #124): without it the two
    -- screenshots never become a portrait, and the button gives no other hint.
    local REF_TIP_BASE = "|cffffffffCapture portrait|r\n|cffbbbbbbHides the interface for about " ..
        "three seconds and takes two screenshots for the Roster lineup. You will be " ..
        "offered a reload afterwards, so the capture is saved.|r\n" ..
        AltStable.COMPANION_NEEDED
    refTipText:SetText(REF_TIP_BASE)
    refTip:Hide()

    -- The "a new capture is due" glow (#128): a soft pulse behind the icon, off
    -- in combat, off with /alts portrait glow off. The tooltip says why.
    local refGlow = refBtn:CreateTexture(nil, "ARTWORK")
    refGlow:SetPoint("CENTER")
    refGlow:SetSize(30, 30)
    refGlow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    refGlow:SetBlendMode("ADD")
    refGlow:SetVertexColor(1, 0.82, 0.25)
    refGlow:Hide()
    local pulse = refGlow:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(0.25)
    fade:SetToAlpha(1)
    fade:SetDuration(0.9)
    local STATUS_LINE = {
        missing = "|cffffd100No portrait for this character yet.|r",
        pending = "|cff88cc88Captured - waiting for AltStable Companion to turn it into a portrait.|r",
    }
    -- inCombat: said by the caller when it knows (Capture's combat events: at
    -- PLAYER_REGEN_DISABLED the lockdown has not started yet), asked otherwise.
    function AltStable.UpdateCaptureGlow(status, inCombat)
        status = status or (AltStable.CurrentPortraitStatus and AltStable.CurrentPortraitStatus())
        if not status then return end
        if inCombat == nil then
            inCombat = (InCombatLockdown and InCombatLockdown())
                or (UnitAffectingCombat and UnitAffectingCombat("player")) or false
        end
        local line = STATUS_LINE[status.reason]
        if status.reason == "changed" then
            line = "|cffffd100Your gear changed since the last portrait (" ..
                table.concat(status.changedSlots, ", ") .. ").|r"
        end
        refTipText:SetText(line and (REF_TIP_BASE .. "\n\n" .. line) or REF_TIP_BASE)
        -- As tall as the text: a "changed" line lists any number of slots, and
        -- a fixed height cut off the reason the tooltip is there to give.
        local textH = refTipText.GetStringHeight and tonumber(refTipText:GetStringHeight())
        refTip:SetHeight(textH and textH > 0 and (textH + 18) or (line and 92 or 62))
        -- Only with the Companion there (#779): no reminder to who doesn't use it.
        local on = status.due and AltStable.CompanionFound() and AltStable.CompanionShown()
            and not (AltStableConfig and AltStableConfig.portraitGlow == false)
            and not inCombat
        refBtn._glowing = on and true or false
        if on then refGlow:Show(); pulse:Play() else pulse:Stop(); refGlow:Hide() end
    end
    AltStable._test.refGlow = refGlow
    -- Built after the status may already be known (the sheet is built lazily).
    AltStable.UpdateCaptureGlow()

    refBtn:SetScript("OnClick", CapturePortraitFromSheet)
    -- The title-bar capture button, reachable from a test. Both it and the
    -- handler are locals in here.
    AltStable._test = AltStable._test or {}
    AltStable._test.ClickCaptureButton = function()
        local fn = refBtn:GetScript("OnClick")
        if fn then fn(refBtn) end
    end
    refBtn:SetScript("OnEnter", function()
        refBtn:SetBackdropColor(0.22, 0.22, 0.22, 1)
        refTip:Show()
        refTip:Raise()
        -- Raise() moves the HOST. The material's rim is a child frame pinned to
        -- host level + 10 when it was applied, so raising the tooltip climbs it
        -- above its own outline and its body then draws over the rim - from the
        -- second hover onwards it would have been a bare panel with no edge.
        AltStable.SkinRelevel(refTip)
    end)
    refBtn:SetScript("OnLeave", function()
        refBtn:SetBackdropColor(0.12, 0.12, 0.12, 1)
        refTip:Hide()
    end)

    -- Finding an item on every character (#503): the search window, from the
    -- title bar, on every tab. Its own block: this function is at Lua 5.1's
    -- 200 locals; kept on the title bar for Columns to sit beside.
    do
        local searchBtn = CreateFrame("Button", nil, titleBar, "BackdropTemplate")
        searchBtn:SetSize(18, 18)
        -- The capture button, and the search button in its place without it (#779).
        function AltStable.ApplyCompanion()
            local on = AltStable.CompanionShown()
            refBtn:SetShown(on)
            if not on then refTip:Hide() end
            searchBtn:ClearAllPoints()
            searchBtn:SetPoint("RIGHT", on and refBtn or navBtn, "LEFT", on and -6 or -14, 0)
            AltStable.UpdateCaptureGlow()
        end
        AltStable.ApplyCompanion()
        searchBtn:SetFrameLevel(titleBar:GetFrameLevel() + 5)
        AltStable.ApplyBackdrop(searchBtn, 0.12, 0.12, 0.12, 1)
        local icon = searchBtn:CreateTexture(nil, "OVERLAY")
        icon:SetPoint("CENTER")
        icon:SetSize(12, 12)
        icon:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
        searchBtn:SetScript("OnClick", function()
            if GameTooltip:IsOwned(searchBtn) then GameTooltip:Hide() end
            if AltStable.ShowSearch then AltStable.ShowSearch() end
        end)
        searchBtn:SetScript("OnEnter", function()
            searchBtn:SetBackdropColor(0.22, 0.22, 0.22, 1)
            GameTooltip:SetOwner(searchBtn, "ANCHOR_BOTTOMLEFT")
            GameTooltip:SetText("Find an item")
            GameTooltip:AddLine("Who holds it, and who can craft it, on every character.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        searchBtn:SetScript("OnLeave", function()
            searchBtn:SetBackdropColor(0.12, 0.12, 0.12, 1)
            if GameTooltip:IsOwned(searchBtn) then GameTooltip:Hide() end
        end)
        titleBar.searchBtn = searchBtn
        AltStable._test.searchBtn = searchBtn
    end

    -- Choosing the columns (#378), from the title bar (#523): the tab's column
    -- menu, hung under the button, its arrow up while it's open. Only on a
    -- sheet tab: a plugin has no columns to choose.
    -- Its own block: this function is at Lua 5.1's 200 locals.
    do
        local colBtn = AltStable.MakeTitleMenuButton(titleBar, "Columns",
            "Choose the columns this tab shows.", OpenColumnMenu)
        colBtn:SetPoint("RIGHT", titleBar.searchBtn, "LEFT", -6, 0)
        -- Which characters (#513), beside which columns; its cross while a
        -- filter is on.
        local filterBtn, clearBtn
        if AltStable.Filter then
            filterBtn = AltStable.MakeTitleMenuButton(titleBar, "Filter",
                "Choose the characters the sheet lists.", AltStable.OpenFilterMenu, AltStable.Filter.Lines)
            filterBtn:SetPoint("RIGHT", colBtn, "LEFT", -6, 0)
            clearBtn = AltStable.MakeFilterClearButton(titleBar)
            clearBtn:SetPoint("RIGHT", filterBtn, "LEFT", -2, 0)
        end
        -- The leftmost button shown, where the tab's name stops.
        local function FirstButton()
            if clearBtn and clearBtn:IsShown() then return clearBtn end
            if filterBtn and filterBtn:IsShown() then return filterBtn end
            return colBtn:IsShown() and colBtn or titleBar.searchBtn
        end
        -- The title's place (#523): with the sidebar full, "AltStable" centred
        -- over it and the bar on its edge, so the tab's name starts over the grid;
        -- compact, the three in a row from the left. The tab's name stops short of
        -- the buttons. And a sheet tab is never narrower than the title beside
        -- them (ComputeContentSize; Codex review of #524).
        local TITLE_PAD, SECTION_GAP = 12, 14
        local function ControlsWidth()
            -- From the right edge: Close's inset and Close, Maximize, the toggle,
            -- the gap, the capture button, search (#503), then Columns when it
            -- shows.
            local w = 6 + 18 + 6 + 18 + 6 + 18 + 14 + 18 + 6 + 18
            if colBtn:IsShown() then w = w + 6 + (colBtn:GetWidth() or 0) end
            if filterBtn and filterBtn:IsShown() then w = w + 6 + (filterBtn:GetWidth() or 0) end
            if clearBtn and clearBtn:IsShown() then w = w + 2 + (clearBtn:GetWidth() or 0) end
            return w
        end
        local function TextWidth(fs) return tonumber(fs:GetStringWidth()) or 0 end
        local function Full() return frame.sidebar ~= nil and not dock.compact() end
        function PlaceTitle()
            titleText:ClearAllPoints(); titleSep:ClearAllPoints(); sectionText:ClearAllPoints()
            if Full() then
                titleText:SetPoint("CENTER", frame.sidebar, "TOP", 0, TITLE_H / 2)
                titleSep:SetPoint("CENTER", frame.sidebar, "TOPRIGHT", 0, TITLE_H / 2)
            else
                titleText:SetPoint("LEFT", titleBar, "LEFT", TITLE_PAD, 0)
                titleSep:SetPoint("LEFT", titleText, "RIGHT", TITLE_PAD, 0)
            end
            sectionText:SetPoint("LEFT", titleSep, "RIGHT", SECTION_GAP, 0)
            sectionText:SetPoint("RIGHT", FirstButton(), "LEFT", -10, 0)
            -- A view (#543) is titled by its tab: "Skills", not "Cooldowns".
            local shown = activeSection
            if shown and shown.parent then
                for _, s in ipairs(SECTIONS) do if s.id == shown.parent then shown = s end end
            end
            -- And what the filter leaves (#513): "Skills   Level 20-39 · Mage".
            local filter = clearBtn and clearBtn:IsShown() and AltStable.Filter.Text() or ""
            if filter ~= "" then filter = "   " .. AltStable.HexColor(AltStable.C.TEXT_DIM) .. filter .. "|r" end
            sectionText:SetText((shown and shown.label or "") .. filter)
            -- Both words' own dark patch, inside the window's rounded corners.
            local function Clip(t) AltStable.SkinClipTexture(titleBar, t, frame) end
            for _, fs in ipairs({ titleText, sectionText }) do
                AltStable.SkinTextScrim(fs, titleBar, TITLE_H, { "BORDER", 0 }, Clip)
            end
        end
        function AltStable.GetTitleBarRequiredWidth()
            local left = Full() and SIDEBAR_WIDTH or (TITLE_PAD + TextWidth(titleText) + TITLE_PAD)
            return left + SECTION_GAP + TextWidth(sectionText) + 10 + ControlsWidth()
        end
        AltStable._test.PlaceTitle = PlaceTitle

        function AltStable.UpdateColumnsButton()
            local sheetTab = activeSection ~= nil and activeSection.fields ~= nil
            colBtn:SetShown(sheetTab)
            if filterBtn then
                filterBtn:SetShown(sheetTab)
                clearBtn:SetShown(sheetTab and AltStable.Filter.On())
            end
            PlaceTitle()
        end
        AltStable.UpdateColumnsButton()
        AltStable._test.colBtn, AltStable._test.colArrow = colBtn, colBtn._arrow
        AltStable._test.filterBtn, AltStable._test.filterClear = filterBtn, clearBtn
    end

    --------------------------------------------------------
    -- Left sidebar
    --------------------------------------------------------

    local sidebar=CreateFrame("Frame",nil,frame,"BackdropTemplate")
    sidebar:SetPoint("TOPLEFT",frame,"TOPLEFT",1,-TITLE_H)
    sidebar:SetPoint("BOTTOMLEFT",frame,"BOTTOMLEFT",1,1)
    -- Fill flush to the SIDEBAR_WIDTH divider line. Was SIDEBAR_WIDTH-8,
    -- which left an 8px dead band between the sidebar's right edge and
    -- the grid's left edge — visible as a vertical strip of empty dark
    -- space in screenshots.
    sidebar:SetWidth(SIDEBAR_WIDTH-1)
    -- What sits beside the sidebar anchors to its right edge, so it follows
    -- when the sidebar collapses (#150). See AltStable.AnchorBesideSidebar.
    frame.sidebar = sidebar
    -- Under glass the sidebar shows the material through instead of covering it
    -- with a panel of its own: it is a region OF the window rather than a card
    -- sitting on one, and its fill is what squares off both left corners.
    if not AltStable.SkinIsGlass() then
        AltStable.ApplyBGOnly(sidebar,
            AltStable.C.BG_SIDEBAR[1], AltStable.C.BG_SIDEBAR[2],
            AltStable.C.BG_SIDEBAR[3], AltStable.C.BG_SIDEBAR[4])
    end

    -- Sidebar right border (1px separator)
    local sbRightLine = sidebar:CreateTexture(nil,"OVERLAY")
    sbRightLine:SetWidth(1)
    sbRightLine:SetPoint("TOPRIGHT",sidebar,"TOPRIGHT",0,0)
    sbRightLine:SetPoint("BOTTOMRIGHT",sidebar,"BOTTOMRIGHT",0,0)
    sbRightLine:SetColorTexture(0, 0, 0, 1)

    -- Thin top divider to visually separate first button from the sidebar top edge
    local sbDivider=sidebar:CreateTexture(nil,"ARTWORK")
    sbDivider:SetHeight(1)
    sbDivider:SetPoint("TOPLEFT",sidebar,"TOPLEFT",0,-4)
    sbDivider:SetPoint("TOPRIGHT",sidebar,"TOPRIGHT",0,-4)
    sbDivider:SetColorTexture(unpack(AltStable.C.SEP))

    -- Compact (#150): the label is the button's tooltip instead, level with it.
    local function NavTip(btn, label)
        if not dock.compact() then return end
        AltStable.SidebarTipOwner(btn)
        GameTooltip:SetText(label or "")
        GameTooltip:Show()
    end
    local function NavTipHide(btn)
        if GameTooltip:IsOwned(btn) then GameTooltip:Hide() end
    end

    -- Section buttons start just below the top divider
    local SIDEBAR_BUTTON_H = 52
    local SIDEBAR_BUTTON_STEP = 53
    local SIDEBAR_BUTTON_ICON = 36
    local btnY = -8
    for _, section in ipairs(viewStrip.NavSections()) do
        local btn=CreateFrame("Button",nil,sidebar,"BackdropTemplate")
        btn:SetHeight(SIDEBAR_BUTTON_H)
        btn:SetPoint("TOPLEFT",sidebar,"TOPLEFT",0,btnY)
        btn:SetPoint("TOPRIGHT",sidebar,"TOPRIGHT",0,btnY)
        AltStable.ApplyBGOnly(btn,
            AltStable.C.BG_BTN_IDLE[1], AltStable.C.BG_BTN_IDLE[2],
            AltStable.C.BG_BTN_IDLE[3], AltStable.C.BG_BTN_IDLE[4])
        btn.sectionId = section.id
        btn.group, btn.iconPath = "core", section.icon   -- grouped mode (#633)

        -- Left accent stripe (shown only when active)
        local stripe=btn:CreateTexture(nil,"OVERLAY")
        stripe:SetWidth(2)
        stripe:SetPoint("TOPLEFT",btn,"TOPLEFT",0,0)
        stripe:SetPoint("BOTTOMLEFT",btn,"BOTTOMLEFT",0,0)
        stripe:Hide()
        btn.accentStripe = stripe

        -- Icon — alpha dims/brightens rather than tinting so artwork colors show
        local icon=btn:CreateTexture(nil,"ARTWORK")
        icon:SetSize(SIDEBAR_BUTTON_ICON, SIDEBAR_BUTTON_ICON); icon:SetPoint("LEFT",10,0)
        SetSidebarIconTexture(icon, section.icon, false)
        icon:SetAlpha(0.78)  -- inactive

        -- Label
        local lbl=btn:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        lbl:SetPoint("LEFT",52,0); lbl:SetPoint("RIGHT",-8,0)
        lbl:SetJustifyH("LEFT"); lbl:SetText(section.label)
        lbl:SetTextColor(AltStable.SkinNavDim())
        btn.lbl=lbl; btn.icon=icon

        -- Skills opens the view last used this session (#543).
        btn:SetScript("OnClick",function() SwitchSection(viewStrip.Entry(section)) end)
        btn:SetScript("OnEnter",function()
            if viewStrip.Nav(activeSection)~=section.id then
                AltStable.SkinButtonHover(btn)
                lbl:SetTextColor(unpack(AltStable.C.TEXT_BRIGHT))
                icon:SetAlpha(0.85)
            end
            NavTip(btn, section.label)
        end)
        btn:SetScript("OnLeave",function()
            if viewStrip.Nav(activeSection)~=section.id then
                AltStable.SkinButtonIdle(btn)
                lbl:SetTextColor(AltStable.SkinNavDim())
                icon:SetAlpha(0.78)
            end
            NavTipHide(btn)
        end)

        table.insert(sidebarBtns,btn)
        btnY = btnY - SIDEBAR_BUTTON_STEP
    end

    --------------------------------------------------------
    -- Plugin buttons (registered via AltStable.RegisterPlugin)
    -- We store the current Y offset on the sidebar so that
    -- AddPluginButton (called live when a plugin registers late)
    -- can append below whatever is already there.
    --------------------------------------------------------

    sidebar._pluginBtnY = btnY  -- tracked so late-registering plugins can append

    -- Returns the vertical space the sidebar needs to display all of its
    -- buttons without the bottom items overlapping the topmost data rows or
    -- the totals bar. At their tightest (#633): every tab and Options at
    -- SidebarLayout's 32px step, so the window can be as short as its rows;
    -- with room, Place spreads them back to 53.
    --
    -- Used by ComputeContentSize so the frame is at least sidebar-tall when
    -- the data grid would otherwise be shorter (few characters, all on one
    -- realm, the realm group collapsed, etc.). Recomputes live whenever
    -- it's called, so plugin-added buttons that grow the sidebar make the
    -- minimum frame height grow automatically.
    --
    -- The arithmetic is SidebarLayout.lua's (#633): an 8px inset, the tabs,
    -- Options at the foot under its separator (#528), 8px of breathing space.
    -- (The collapse chevron that stood there, #150, is the title bar's
    -- button since #523.)
    local SIDEBAR_TOP_INSET     = 8
    AltStable.GetSidebarRequiredHeight = function()
        if not sidebar or not sidebar._pluginBtnY then return 0 end
        local _, units, fixed = sidebar.Model()
        return AltStable.SidebarFloorHeight(units + (sidebar.optBtn and 1 or 0), fixed)
    end
    -- The floor the window holds, docked as the bank's drawer (#446) or not:
    -- the drawer's used to count a tighter step than the window's, and since
    -- #633 both count the tightest.
    AltStable.GetSidebarFloor = function()
        return AltStable.GetSidebarRequiredHeight()
    end

    -- The order (#528, the owner's mock-up), by section id; a tab not listed
    -- goes after, in the order it came. Options stands apart, pinned to the
    -- foot under a separator. Laid out again on every button added: the
    -- plugins arrive one by one, some after the window is built.
    AltStable.NAV_ORDER = { summary = 1, roster = 2, gear = 3, skills = 4, professions = 5,
                            warband = 6, rep = 7, instances = 8, loremaster = 9, legacy = 10 }
    function sidebar.Layout()
        -- As wide as its widest name (#528, the owner's mock-up): the icon's
        -- column, the name and a margin, between 150 and the old 230.
        local widest = 0
        for _, b in ipairs(sidebarBtns) do
            local w = b.lbl and tonumber(b.lbl:GetStringWidth()) or 0
            if w > widest then widest = w end
        end
        local full = math.max(150, math.min(230, math.ceil(52 + widest + 16)))
        if full ~= SIDEBAR_FULL_W then
            SIDEBAR_FULL_W = full
            AltStable.LAYOUT.SIDEBAR_FULL_W = full
            if not dock.compact() then
                SIDEBAR_WIDTH = full
                AltStable.LAYOUT.SIDEBAR_WIDTH = full
                sidebar:SetWidth(full - 1)
            end
        end
        local list = {}
        for i, b in ipairs(sidebarBtns) do
            if b.sectionId == "options" then sidebar.optBtn = b else list[#list + 1] = { b = b, i = i } end
        end
        table.sort(list, function(x, z)
            local a, c = AltStable.NAV_ORDER[x.b.sectionId] or 100, AltStable.NAV_ORDER[z.b.sectionId] or 100
            if a ~= c then return a < c end
            return x.i < z.i
        end)
        sidebar.order = {}
        for k, e in ipairs(list) do sidebar.order[k] = e.b end
        -- Where a late tab is first put, before Place puts it in its place.
        sidebar._pluginBtnY = -SIDEBAR_TOP_INSET - #list * SIDEBAR_BUTTON_STEP
        sidebar.Place()
        -- A tab arriving with the window open makes the list taller, and
        -- Options is pinned below it: the window grows to the sidebar's floor,
        -- or the last tab sits over Options (Codex review of #529). A sheet
        -- tab sizes to its content, which counts the floor; a plugin tab gets
        -- the floor alone.
        if frame and frame:IsShown() and frame.bodyScroll then   -- built
            if activeSection and not activeSection._isPlugin then
                ResizeFrameToContent()
            elseif AltStable.EnsureWindowMinSize then
                AltStable.EnsureWindowMinSize(0, TITLE_H + AltStable.GetSidebarFloor())
            end
            sidebar.Place()   -- at the height the window got
        end
    end
    -- The tabs in their order, and Options at the foot under its separator.
    -- 53 apart with room, closer as the window gets shorter, down to 32 (#633;
    -- 40 before), which is what the floor counts - and the last tab never sits
    -- over Options, even on a screen too short for the floor (Codex review of
    -- #529). Options takes the same step, and every icon shrinks with it, from
    -- 36 to 24, centred on one column. Placed again whenever the window's
    -- height changes.
    --
    -- Grouped (#633), the rows are SidebarModel's: the groups' headers (or
    -- caps and folders, icons only) and the tabs each shows. While a group
    -- opens or closes (sidebar.Transition), the rows are drawn part way from
    -- where they were to where they go: this is the one function that places
    -- them, so the window's resize mid-way draws the same frame (Codex on #633).
    function sidebar.Place()
        local list, o = sidebar.order or {}, sidebar.optBtn
        local rows, units, fixed = sidebar.Model()
        local step = SIDEBAR_BUTTON_STEP
        local h = frame and tonumber(frame:GetHeight()) or 0
        if h > 0 and #list > 0 then
            step = AltStable.SidebarStep(h - TITLE_H, units + (o and 1 or 0), fixed)
        end
        local size = AltStable.SidebarIconSize(step)
        local function Fit(b, bh)
            b:SetHeight(math.max(1, bh - 1))
            if b.icon then
                b.icon:SetSize(size, size)
                b.icon:ClearAllPoints()
                b.icon:SetPoint("LEFT", AltStable.SidebarIconX(size), 0)
            end
        end
        local shown = AltStable.SidebarRowsAt(rows, step, SIDEBAR_TOP_INSET)
        local t = sidebar.trans
        if t then shown = AltStable.SidebarLerpRows(t.from, shown, t.e or 0) end
        sidebar.shown = shown
        for _, b in ipairs(list) do
            local r = shown[b.sectionId]
            if r and r.alpha > 0 then
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 0, r.y)
                b:SetPoint("TOPRIGHT", sidebar, "TOPRIGHT", 0, r.y)
                Fit(b, r.h)
                b:SetAlpha(r.alpha)
                -- Leaving, no clicks at once; arriving, once it's there.
                b:EnableMouse(not (r.leaving or r.arriving))
                b:Show()
            else
                b:Hide()
            end
        end
        AltStable.SidebarDrawGroups(sidebar, shown, step, dock.compact(), activeSection and viewStrip.Nav(activeSection))
        if not o then return end
        Fit(o, step)
        o:ClearAllPoints()
        o:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMLEFT", 0, 4)
        o:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", 0, 4)
        if not sidebar.optSep then
            sidebar.optSep = sidebar:CreateTexture(nil, "ARTWORK")
            sidebar.optSep:SetHeight(1)
            sidebar.optSep:SetColorTexture(unpack(AltStable.C.SEP))
        end
        sidebar.optSep:ClearAllPoints()
        sidebar.optSep:SetPoint("BOTTOMLEFT", o, "TOPLEFT", 12, 6)
        sidebar.optSep:SetPoint("BOTTOMRIGHT", o, "TOPRIGHT", -12, 6)
    end
    -- The rows the sidebar shows now (SidebarLayout.lua): its tabs, flat or in
    -- their groups (#633), as the lit tab and the mode want them.
    function sidebar.Model()
        local entries = {}
        local list = sidebar.order or sidebarBtns
        for _, b in ipairs(list) do
            if b.sectionId ~= "options" then entries[#entries + 1] = { id = b.sectionId, group = b.group } end
        end
        local cfg = AltStableConfig or {}
        return AltStable.SidebarModel(entries, {
            grouped = cfg.sidebarGrouped == true, compact = dock.compact(),
            closed = cfg.sidebarGroupClosed, active = activeSection and viewStrip.Nav(activeSection) })
    end
    -- (Out here it would cost the builder upvalues it hasn't got: see
    -- AltStable.SidebarFloorChanged.)
    sidebar.FloorChanged = AltStable.SidebarFloorChanged
    -- A change to the rows, animated (the owner wanted the groups to open and
    -- close with a motion, #633): `change` makes it, then the window takes the
    -- new floor and the rows travel from where they are on screen - mid-way
    -- through another, a click reverses it - to where they go, with the
    -- window's own trip when it has one, alone when it hasn't. Settled with
    -- the window's trip: a tab switch, a close, the drawer.
    function sidebar.Transition(change)
        local from = sidebar.shown
        AnimateWindowChange(function()
            sidebar.trans = from and { from = from, e = 0 } or nil
            change()
            sidebar.FloorChanged()
            sidebar.Place()
        end, function(e, done)
            if done then sidebar.trans = nil elseif sidebar.trans then sidebar.trans.e = e end
            sidebar.Place()
        end, nil, true)
    end
    -- A click on a group's header, cap or folder: open or close it, saved.
    -- Never switches tab.
    function sidebar.ToggleGroup(g)
        local closed = {}
        for k, v in pairs(AltStableConfig.sidebarGroupClosed or {}) do closed[k] = v end
        closed[g] = (not closed[g]) or nil
        sidebar.Transition(function() AltStable.SetConfigValue("sidebarGroupClosed", closed) end)
    end
    -- Options > Appearance: the tabs in groups, or as they've always been.
    function AltStable.SetSidebarGrouped(on)
        on = on and true or false
        if on == (AltStableConfig.sidebarGrouped == true) then return end
        sidebar.Transition(function() AltStable.SetConfigValue("sidebarGrouped", on) end)
    end
    AltStable._test.sidebar = sidebar
    frame:HookScript("OnSizeChanged", function() sidebar.Place() end)
    -- And when the window opens on a plugin tab: a tab may have arrived while
    -- it was closed, and a plugin tab's reopening doesn't size the window
    -- (Codex review of #529). A sheet tab's Refresh does, floor included.
    frame:HookScript("OnShow", function()
        if frame.bodyScroll and activeSection and activeSection._isPlugin and AltStable.EnsureWindowMinSize then
            AltStable.EnsureWindowMinSize(0, TITLE_H + AltStable.GetSidebarFloor())
        end
    end)

    local function MakePluginButton(plugin)
        local pbtn=CreateFrame("Button",nil,sidebar,"BackdropTemplate")
        pbtn:SetHeight(SIDEBAR_BUTTON_H)
        pbtn:SetPoint("TOPLEFT",sidebar,"TOPLEFT",0,sidebar._pluginBtnY)
        pbtn:SetPoint("TOPRIGHT",sidebar,"TOPRIGHT",0,sidebar._pluginBtnY)
        AltStable.ApplyBGOnly(pbtn,
            AltStable.C.BG_BTN_IDLE[1], AltStable.C.BG_BTN_IDLE[2],
            AltStable.C.BG_BTN_IDLE[3], AltStable.C.BG_BTN_IDLE[4])
        pbtn.sectionId = plugin.id
        pbtn.group, pbtn.iconPath = "plugins", plugin.icon   -- grouped mode (#633)

        local stripe=pbtn:CreateTexture(nil,"OVERLAY")
        stripe:SetWidth(2)
        stripe:SetPoint("TOPLEFT",pbtn,"TOPLEFT",0,0)
        stripe:SetPoint("BOTTOMLEFT",pbtn,"BOTTOMLEFT",0,0)
        stripe:Hide()
        pbtn.accentStripe = stripe

        local icon=pbtn:CreateTexture(nil,"ARTWORK")
        icon:SetSize(SIDEBAR_BUTTON_ICON, SIDEBAR_BUTTON_ICON); icon:SetPoint("LEFT",10,0)
        if plugin.icon then
            SetSidebarIconTexture(icon, plugin.icon, false)
        end
        icon:SetAlpha(0.78)  -- inactive: dim artwork without color-tinting

        local lbl=pbtn:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        lbl:SetPoint("LEFT",52,0); lbl:SetPoint("RIGHT",-8,0)
        lbl:SetJustifyH("LEFT"); lbl:SetText(plugin.label)
        lbl:SetTextColor(AltStable.SkinNavDim())
        pbtn.lbl=lbl; pbtn.icon=icon

        pbtn:SetScript("OnClick",function()
            for _, b in ipairs(sidebarBtns) do
                AltStable.SkinButtonIdle(b)
                if b.lbl then b.lbl:SetTextColor(AltStable.SkinNavDim()) end
                AltStable.SkinStripe(b.accentStripe, false)
                if b.icon then b.icon:SetAlpha(0.78) end
            end
            AltStable.SkinButtonActive(pbtn)
            local ar, ag, ab = AltStable.GetAccentRGB()
            AltStable.SkinStripe(stripe, true, ar, ag, ab)
            lbl:SetTextColor(ar, ag, ab)
            icon:SetAlpha(1.0)
            -- Animated like a sheet tab (#159): every plugin sizes the window in
            -- OnActivate (Raids to its grid, Options, the others to their
            -- preferred size, #150) and glides there. It is laid out at its end
            -- size first, so a growing trip can show it past the window's edge
            -- for the fifth of a second the trip lasts.
            AnimateWindowChange(function()
                if activeSection._isPlugin and activeSection.OnDeactivate then
                    activeSection.OnDeactivate(frame)
                end
                activeSection = plugin
                AltStable.TabActivating(plugin)
                AltStable.UpdateColumnsButton()
                if viewStrip.Set then viewStrip.Set(plugin) end   -- the Skills strip goes (#543)
                ShowDataUnderlay(false)
                AltStable.RefreshFooter()
                plugin.OnActivate(frame)
                -- A closed group (#633) shows the tab that's open, and may
                -- need its row's room.
                sidebar.Place()
                if AltStableConfig.sidebarGrouped then sidebar.FloorChanged() end
            end, nil, true)
        end)
        pbtn:SetScript("OnEnter",function()
            if activeSection.id~=plugin.id then
                AltStable.SkinButtonHover(pbtn)
                lbl:SetTextColor(unpack(AltStable.C.TEXT_BRIGHT))
                icon:SetAlpha(0.85)
            end
            NavTip(pbtn, plugin.label)
        end)
        pbtn:SetScript("OnLeave",function()
            if activeSection.id~=plugin.id then
                AltStable.SkinButtonIdle(pbtn)
                lbl:SetTextColor(AltStable.SkinNavDim())
                icon:SetAlpha(0.78)
            end
            NavTipHide(pbtn)
        end)
        -- A plugin registering late joins a sidebar that may already be compact.
        if dock.compact() then lbl:Hide() end

        table.insert(sidebarBtns,pbtn)
        -- By id, for AltStable._OpenPluginTab (#503). A field, not a local:
        -- this function is at Lua 5.1's 200 locals.
        sidebar._pluginBtns = sidebar._pluginBtns or {}
        sidebar._pluginBtns[plugin.id] = pbtn
        sidebar.Layout()
        return pbtn
    end

    -- Render any plugins already registered before the frame was built
    for _, plugin in ipairs(AltStable.plugins) do
        MakePluginButton(plugin)
    end

    -- Expose so late-registering plugins (loaded after SheetUI) get a button
    AltStable.AddPluginButton = MakePluginButton

    -- Collapse / expand the sidebar (#150), from the title bar's button (#523).
    -- Collapsed, only the icons show and each label is its tooltip. Saved per
    -- account. A sheet tab re-sizes to its content, so its window narrows; a
    -- plugin tab keeps the window and gets the width.
    -- The labels as the mode wants them, settled: shown at full alpha, or gone.
    local function SettleLabels(compact)
        for _, b in ipairs(sidebarBtns) do
            if b.lbl then
                b.lbl:SetAlpha(1)
                if compact then b.lbl:Hide() else b.lbl:Show() end
            end
        end
    end
    local function ApplySidebarMode()
        local compact = dock.compact()   -- icons only while docked (#446)
        SIDEBAR_WIDTH = compact and SIDEBAR_COMPACT_W or SIDEBAR_FULL_W
        AltStable.LAYOUT.SIDEBAR_WIDTH = SIDEBAR_WIDTH
        sidebar:SetWidth(SIDEBAR_WIDTH - 1)
        SettleLabels(compact)
        ShowNavGlyph(compact)
        PlaceTitle()
        sidebar.Place()   -- grouped (#633): headers, or caps and folders
    end
    ApplySidebarMode()
    dock.applySidebar = ApplySidebarMode
    function AltStable.SetSidebarCompact(on)
        if dock.on then return end   -- docked, it's icons only; the setting waits
        on = on and true or false
        if on == (AltStableConfig.sidebarCompact and true or false) then return end
        AltStable.SetConfigValue("sidebarCompact", on)
        -- The labels fade with the travel: out in the first half of a
        -- collapse, in over the second half of an expand, once there is room.
        local function FadeLabels(e, done)
            if done then SettleLabels(on); return end
            for _, b in ipairs(sidebarBtns) do
                if b.lbl then
                    b.lbl:Show()
                    b.lbl:SetAlpha(on and math.max(0, 1 - e * 2) or math.max(0, e * 2 - 1))
                end
            end
        end
        AnimateWindowChange(function()
            ApplySidebarMode()
            -- Caps and folders don't take the headers' room (#633).
            if AltStableConfig.sidebarGrouped then sidebar.FloorChanged() end
        end, FadeLabels)
    end

    --------------------------------------------------------
    -- Built-in Options section
    -- Shown as a plugin-style section in the sidebar.
    -- Fully self-contained — theme/scale callbacks never
    -- call SwitchSection or re-enter ApplyTheme.
    --------------------------------------------------------

    -- Options content: sized to fit inside the content area
    -- optionsPanel is the visible container; optionsFrame is the scrolling content
    -- inside it and stays the parent for every control built below.
    --
    -- The content is taller than the panel at the default window size and grows with
    -- plugin and sync-peer rows, so without a scroll frame the lower controls (Sync
    -- Peers, Toast, Mail) are simply unreachable — there is no way to scroll to them
    -- and the window cannot be made tall enough.
    local optionsPanel = CreateFrame("Frame", nil, frame)
    AltStable.AnchorBesideSidebar(optionsPanel, frame)
    optionsPanel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 1)
    optionsPanel:Hide()

    -- Background
    local optBG = optionsPanel:CreateTexture(nil, "BACKGROUND")
    optBG:SetAllPoints()
    optBG:SetColorTexture(AltStable.SkinTabBG())
    AltStable._test.optBG = optBG
    -- Reaches BOTTOMRIGHT (0, 1), so it owns the window's bottom-right corner on
    -- this tab. Already a texture rather than a backdrop, so it only needs
    -- clipping to the window outline, not replacing.
    AltStable.SkinClipTexture(optionsPanel, optBG, frame)

    -- ── Pages ──────────────────────────────────────────────
    -- A column of page buttons on the left, and beside it one page per
    -- category, each its own scroll frame, so each keeps its own scroll
    -- position. One long page had camera, Roster and portrait settings under
    -- one heading and the sync settings in three places.
    local OPT_PAGES = {
        { id = "general",       label = "General" },
        { id = "appearance",    label = "Appearance" },
        { id = "characters",    label = "Characters" },
        { id = "notifications", label = "Notifications" },
        { id = "sync",          label = "Accounts & sync" },
        { id = "modules",       label = "Modules" },
    }
    local optNav = CreateFrame("Frame", nil, optionsPanel)
    optNav:SetPoint("TOPLEFT", optionsPanel, "TOPLEFT", 0, 0)
    optNav:SetPoint("BOTTOMLEFT", optionsPanel, "BOTTOMLEFT", 0, 0)
    optNav:SetWidth(140)
    do
        local line = optNav:CreateTexture(nil, "ARTWORK")
        line:SetWidth(1)
        line:SetPoint("TOPRIGHT", optNav, "TOPRIGHT", 0, -8)
        line:SetPoint("BOTTOMRIGHT", optNav, "BOTTOMRIGHT", 0, 8)
        line:SetColorTexture(unpack(AltStable.C.SEP))
    end

    -- A reading surface under the pages, on glass: the scene behind - the
    -- city's nameplates above all - read straight through the settings (the
    -- owner's screenshot). The tooltip's answer, Glass UI's backing colour at
    -- the window floor (Skin.lua, TOOLTIP_BACKING), over the material and
    -- under the controls, the page buttons' column included. The sidebar's
    -- icon rail, the title band and the frame keep the glass. Clipped: it
    -- owns the window's bottom-right corner. Not on flat, which is opaque.
    if AltStable.SkinIsGlass() then
        local back = optionsPanel:CreateTexture(nil, "BACKGROUND", nil, 1)
        back:SetPoint("TOPLEFT", optionsPanel, "TOPLEFT", 0, 0)
        back:SetPoint("BOTTOMRIGHT", optionsPanel, "BOTTOMRIGHT", 0, 0)
        -- Opaque, a lighter charcoal (Skin.lua, OPTIONS_BACKING).
        local c = AltStable.OPTIONS_BACKING
        back:SetColorTexture(c[1], c[2], c[3], c[4])
        AltStable.SkinClipTexture(optionsPanel, back, frame)
        AltStable._test.optBacking = back
    end

    local optPages = {}
    for _, def in ipairs(OPT_PAGES) do
        local scroll = CreateFrame("ScrollFrame", nil, optionsPanel, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", optNav, "TOPRIGHT", 0, 0)
        scroll:SetPoint("BOTTOMRIGHT", optionsPanel, "BOTTOMRIGHT", -26, 0)  -- room for the scrollbar
        -- The template's own switch: no scroll bar while the page fits, back
        -- when a list grows or the window shrinks (ScrollFrame_OnScrollRangeChanged,
        -- SecureScrollTemplates.lua). The wheel goes through the bar's value,
        -- clamped to the range, so it does nothing while there is nothing to
        -- scroll. The bar's 26px stay reserved, so nothing moves sideways.
        scroll.scrollBarHideable = true
        -- Set after the template's OnLoad, which already showed the bar's
        -- disabled arrows; and a page that always fits never changes its
        -- range, so the template never looks again. Ask it each time the page
        -- shows: it hides the bar, arrows and thumb at a range of 0.
        scroll:HookScript("OnShow", function(self)
            local check = rawget(_G, "ScrollFrame_OnScrollRangeChanged")
            if check then check(self) end
        end)
        local page = CreateFrame("Frame", nil, scroll)
        page:SetSize(1, 1)
        scroll:SetScrollChild(page)
        -- Keep the content as wide as the viewport so the page reflows on resize.
        scroll:SetScript("OnSizeChanged", function(_, w)
            if w and w > 0 then page:SetWidth(w) end
        end)
        scroll:Hide()
        page.pageId, page.scroll = def.id, scroll
        optPages[def.id] = page
    end

    -- ── Layout ──────────────────────────────────────────────
    -- We build everything at fixed offsets from TOPLEFT so
    -- nothing can overflow or go off-screen.
    local P = 18   -- left/right padding inside the options panel
    local Y = -12  -- current Y cursor (negative = down from top)

    -- The page every control below is built on, and its cursor. OptPage moves
    -- to another page, keeping each page's cursor, so a section can go to its
    -- page wherever it is built. Only for building: nothing that runs later
    -- may read `optionsFrame`, since it names the last page built.
    local optionsFrame = optPages.general
    for _, page in pairs(optPages) do page.y = Y end
    local function OptPage(id)
        optionsFrame.y = Y
        optionsFrame, Y = optPages[id], optPages[id].y
    end

    -- A section's heading on its page: small, dim, capitals, with a faint
    -- rule running on to the page's right edge. Both of the rule's points are
    -- TOP edges at one y (a TOPLEFT + RIGHT pair would pin its middle twice).
    -- `step`: how far the cursor moves past it (20 unless said).
    local function OptSection(text, step)
        local fs = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("TOPLEFT", P, Y)
        fs:SetText(text)
        fs:SetTextColor(unpack(AltStable.C.TEXT_DIM))
        local rule = optionsFrame:CreateTexture(nil, "ARTWORK")
        rule:SetHeight(1)
        rule:SetPoint("TOPLEFT", fs, "TOPRIGHT", 10, -6)
        rule:SetPoint("TOPRIGHT", optionsFrame, "TOPRIGHT", -P, Y - 6)
        rule:SetColorTexture(1, 1, 1, 0.10)
        fs.rule = rule
        Y = Y - (step or 20)
        return fs
    end

    -- EVERY anchor to this page is measured from its TOP (#151, #158 review):
    -- its height changes as the lists below grow and shrink, so an anchor to
    -- its middle or bottom would move on its own. A control that needs the
    -- page's right edge at a row's centre line anchors to an OptRail instead.
    local function OptRail(topY, h)
        local rail = CreateFrame("Frame", nil, optionsFrame)
        rail:SetPoint("TOPLEFT", P, topY)
        rail:SetPoint("TOPRIGHT", -P, topY)
        rail:SetHeight(h)
        return rail
    end

    local function MakeLabel(text, fontObj, yExtra)
        local fs = optionsFrame:CreateFontString(nil, "OVERLAY", fontObj or "GameFontNormal")
        fs:SetPoint("TOPLEFT", P, Y + (yExtra or 0))
        fs:SetText(text)
        return fs
    end

    -- ── Lists that take only the room they use (#151) ─────
    -- (Defined before the pages are built: the Glass UI card on Appearance
    -- uses it too, to close up the rows it replaces.)
    --
    -- The three lists below - sync peers, requests and answers, hidden
    -- characters - each reserve a fixed number of rows, and everything under
    -- them is laid out by the cursor, at a fixed height, once. An empty list
    -- left its whole reserve as a blank gap, and the page read as broken.
    --
    -- So each list notes what exists when it ends (Mark); at the end of the
    -- layout everything created AFTER a list is recorded with its anchors
    -- (Finish); and whenever a list refreshes it says how many rows it is
    -- really using (Use), and everything below moves up by the rest. Only
    -- anchors to the page itself move, and only their TOP edges: what is
    -- anchored to a sibling follows it. Rather than re-anchoring two dozen
    -- controls by hand, which is what the alternative was.
    -- `skip`: what anchors itself again on every refresh, so must not be put
    -- back where it was at Finish.
    -- Per page: a list moves only what is below it on its own page, and sets
    -- only its own page's height.
    local optFlow = { lists = {}, items = nil, heights = nil, skip = {} }
    function optFlow.Mark(reserved, rowH)
        local seen = {}
        for _, o in ipairs({ optionsFrame:GetChildren() }) do seen[o] = true end
        for _, o in ipairs({ optionsFrame:GetRegions() }) do seen[o] = true end
        local list = { seen = seen, reserved = reserved, used = reserved, rowH = rowH or 18, gap = 0,
                       page = optionsFrame }
        optFlow.lists[#optFlow.lists + 1] = list
        return list
    end
    -- order: the pages, in their order; heights: page -> its full height.
    function optFlow.Finish(order, heights)
        optFlow.heights = heights
        optFlow.items = {}
        for _, page in ipairs(order) do
            local all = { page:GetChildren() }
            for _, o in ipairs({ page:GetRegions() }) do all[#all + 1] = o end
            for _, o in ipairs(all) do
                local below = {}
                for _, list in ipairs(optFlow.lists) do
                    if list.page == page and not list.seen[o] then below[#below + 1] = list end
                end
                if #below > 0 and not optFlow.skip[o] then
                    local points = {}
                    for i = 1, (o:GetNumPoints() or 0) do points[i] = { o:GetPoint(i) } end
                    optFlow.items[#optFlow.items + 1] = { o = o, page = page, below = below,
                                                          points = points, applied = 0 }
                end
            end
        end
        optFlow.Apply()
    end
    -- Page anchors are moved by where they are measured FROM - the relative
    -- point - which is always the page's top edge here (see OptRail).
    function optFlow.Apply()
        if not optFlow.items then return end      -- still being laid out
        for _, it in ipairs(optFlow.items) do
            local shift = 0
            for _, list in ipairs(it.below) do shift = shift + list.gap end
            -- Only what actually moves: one list changing leaves everything
            -- above it, and everything whose total did not change, alone.
            if shift ~= it.applied then
                it.applied = shift
                it.o:ClearAllPoints()
                for _, p in ipairs(it.points) do
                    local point, rel, relPoint, x, y = p[1], p[2], p[3], p[4], p[5]
                    if rel == it.page then y = (y or 0) + shift end
                    it.o:SetPoint(point, rel, relPoint, x or 0, y or 0)
                end
            end
        end
        for page, height in pairs(optFlow.heights) do
            local unused = 0
            for _, list in ipairs(optFlow.lists) do
                if list.page == page then unused = unused + list.gap end
            end
            page:SetHeight(height - unused)
        end
    end
    -- How many rows a list is showing - at least one, for its "none" line.
    function optFlow.Use(list, rows)
        rows = math.max(1, math.min(rows, list.reserved))
        if list.used == rows then return end
        list.used = rows
        list.gap = (list.reserved - rows) * list.rowH
        optFlow.Apply()
    end
    AltStable._test.OptFlow = optFlow

    -- Each page's title, in the accent, over a thin divider.
    do
    local optTitles = {}
    for _, def in ipairs(OPT_PAGES) do
        OptPage(def.id)
        optTitles[#optTitles + 1] = MakeLabel(def.label, "GameFontNormal")
        Y = Y - 22
        local div = optionsFrame:CreateTexture(nil, "ARTWORK")
        div:SetHeight(1)
        div:SetPoint("TOPLEFT",  optionsFrame, "TOPLEFT",  0, Y)
        div:SetPoint("TOPRIGHT", optionsFrame, "TOPRIGHT", 0, Y)
        div:SetColorTexture(unpack(AltStable.C.SEP))
        Y = Y - 16
    end
    local function SyncTitleColor()
        local r, g, b = AltStable.GetAccentRGB()
        for _, t in ipairs(optTitles) do t:SetTextColor(r, g, b) end
    end
    SyncTitleColor()
    AltStable.RegisterThemeCallback(SyncTitleColor)
    end

    -- ── Appearance page: the look ─────────────────────────
    OptPage("appearance")
    optionsFrame.lookTop = Y   -- where the Glass UI card goes (below)

    -- The pressed state both choice rows use. Hoisted out of the Theme row so
    -- the Skin row above can wear it too: one selected look, not two that drift.
    -- The selected one gets an accent fill, an accent border and an accent
    -- label - text colour alone was too subtle to read as "active" (#5).
    local function SetChoiceBtnState(btn, lbl, active)
        local ar, ag, ab = AltStable.GetAccentRGB()
        if active then
            btn:SetBackdropColor(
                AltStable.C.BG_BTN_ACTIVE[1], AltStable.C.BG_BTN_ACTIVE[2],
                AltStable.C.BG_BTN_ACTIVE[3], AltStable.C.BG_BTN_ACTIVE[4])
            btn:SetBackdropBorderColor(ar, ag, ab, 1)
            lbl:SetTextColor(ar, ag, ab)
        else
            -- A soft edge for the ones not chosen; the chosen one keeps its
            -- full accent border, so which is chosen still reads at a glance.
            btn:SetBackdropColor(0.12, 0.12, 0.12, 1)
            btn:SetBackdropBorderColor(1, 1, 1, 0.14)
            lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
        end
    end

    -- ── Skin row (#108) ───────────────────────────────────
    -- The material was reachable only from `/alts skin`, so a player who never
    -- read the release notes never knew there was one. Built FROM the table
    -- rather than three hard-coded buttons, so a fourth preset appears here on
    -- its own - with flat first, because it is the unstyled one and the order
    -- should read as "none, then these".
    local optSkinLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    optSkinLabel:SetPoint("TOPLEFT", P, Y)
    optSkinLabel:SetText("Skin")
    optSkinLabel:SetTextColor(unpack(AltStable.C.TEXT_NORM))

    local skinNames = {}
    for name in pairs(AltStable.SKINS or {}) do skinNames[#skinNames + 1] = name end
    table.sort(skinNames, function(a, b)
        if (a == "flat") ~= (b == "flat") then return a == "flat" end
        return a < b
    end)

    local skinBtns = {}
    local RefreshSkinRow
    local prevSkinBtn
    for _, name in ipairs(skinNames) do
        local preset = AltStable.SKINS[name]
        local b = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
        b:SetSize(96, 22)
        if prevSkinBtn then b:SetPoint("LEFT", prevSkinBtn, "RIGHT", 8, 0)
        else b:SetPoint("TOPLEFT", P + 60, Y + 1) end
        AltStable.ApplyBackdrop(b, 0.12, 0.12, 0.12, 1)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetAllPoints(); lbl:SetJustifyH("CENTER")
        lbl:SetText(preset.label or name)
        b.skinName, b.lbl = name, lbl
        b:SetScript("OnClick", function()
            if AltStable.SuiteFollowing() then AltStable.SuiteRefuse() return end
            AltStable.SetConfigValue("skin", name)
            RefreshSkinRow()
        end)
        skinBtns[#skinBtns + 1] = b
        prevSkinBtn = b
    end

    -- ── Glass colour row ──────────────────────────────────
    -- The main window's glass, neutral or in the class colour (owner's call,
    -- after a peek in game). Its own row under the skin, as the accent has
    -- one: a material choice, so it shares the skin's reload line below.
    Y = Y - 30
    local optTintLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    optTintLabel:SetPoint("TOPLEFT", P, Y)
    optTintLabel:SetText("Glass")
    optTintLabel:SetTextColor(unpack(AltStable.C.TEXT_NORM))

    local tintBtns = {}
    for i, choice in ipairs({ { false, "Neutral" }, { true, "Class colour" } }) do
        local b = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
        b:SetSize(96, 22)
        if i == 1 then b:SetPoint("TOPLEFT", P + 60, Y + 1)
        else b:SetPoint("LEFT", tintBtns[i - 1], "RIGHT", 8, 0) end
        AltStable.ApplyBackdrop(b, 0.12, 0.12, 0.12, 1)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetAllPoints(); lbl:SetJustifyH("CENTER")
        lbl:SetText(choice[2])
        b.classTint, b.lbl = choice[1], lbl
        b:SetScript("OnClick", function()
            if AltStable.SuiteFollowing() then AltStable.SuiteRefuse() return end
            AltStable.SetConfigValue("skinClassTint", choice[1])
            RefreshSkinRow()
        end)
        tintBtns[i] = b
    end
    local optTintHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optTintHint:SetPoint("LEFT", tintBtns[2], "RIGHT", 14, 0)
    optTintHint:SetPoint("RIGHT", optionsFrame, "TOPRIGHT", -P, Y - 10)
    -- One line, never wrapped: the reload line sits 24 below, with no room
    -- for a second (review of #220).
    optTintHint:SetJustifyH("LEFT"); optTintHint:SetWordWrap(false)
    optTintHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optTintHint:SetText("On the glass skins.")
    AltStable._test.tintBtns = tintBtns

    -- ── Look row (#230) ───────────────────────────────────
    -- LibGlass r6's clean preset, or the classic glass. A material choice
    -- like the two above, so it shares their reload line.
    Y = Y - 30
    local optLookLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    optLookLabel:SetPoint("TOPLEFT", P, Y)
    optLookLabel:SetText("Look")
    optLookLabel:SetTextColor(unpack(AltStable.C.TEXT_NORM))

    local lookBtns = {}
    for i, choice in ipairs({ { false, "Classic" }, { true, "Clean" } }) do
        local b = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
        b:SetSize(96, 22)
        if i == 1 then b:SetPoint("TOPLEFT", P + 60, Y + 1)
        else b:SetPoint("LEFT", lookBtns[i - 1], "RIGHT", 8, 0) end
        AltStable.ApplyBackdrop(b, 0.12, 0.12, 0.12, 1)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetAllPoints(); lbl:SetJustifyH("CENTER")
        lbl:SetText(choice[2])
        b.clean, b.lbl = choice[1], lbl
        b:SetScript("OnClick", function()
            if AltStable.SuiteFollowing() then AltStable.SuiteRefuse() return end
            AltStable.SetConfigValue("skinClean", choice[1])
            RefreshSkinRow()
        end)
        lookBtns[i] = b
    end
    local optLookHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optLookHint:SetPoint("LEFT", lookBtns[2], "RIGHT", 14, 0)
    optLookHint:SetPoint("RIGHT", optionsFrame, "TOPRIGHT", -P, Y - 10)
    optLookHint:SetJustifyH("LEFT"); optLookHint:SetWordWrap(false)
    optLookHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optLookHint:SetText("Clean: thin rims, no grain.")
    AltStable._test.lookBtns = lookBtns

    -- WHAT IS ON DISK vs WHAT IS ON SCREEN. The material is built when the
    -- window is, so choosing one here changes the next load, not this one -
    -- and saying so only when they disagree keeps a permanent instruction off
    -- a panel where nothing is pending.
    --
    -- ON ITS OWN ROW, and measured rather than guessed.
    --
    -- Beside the buttons is where this was, to avoid holding a line open in the
    -- state where nothing is pending - but the OPTIONS VIEWPORT is not the width
    -- the tab asks for (960 since the pages; 820 then): the sidebar, the page
    -- buttons and the scrollbar take it to about 563, the
    -- three choices already end near 382, and what was left could not hold the
    -- message, let alone the button after it. The Reload button was pushed off
    -- the right edge, in a panel that scrolls vertically only, so the one
    -- action the row exists to offer could not be reached at all.
    --
    -- So: the BUTTON is pinned to the right edge, and the message is bounded
    -- between the choices and the button. Neither can push the other out, at
    -- this width or at a clamped one. Twenty-four quiet pixels on a login where
    -- nothing is pending is a cheaper thing to spend than a Reload nobody can
    -- click.
    Y = Y - 24

    local optSkinReloadBtn = AltStable.MakeButton(optionsFrame, 80, 20, "Reload")
    optSkinReloadBtn:SetPoint("TOPRIGHT", optionsFrame, "TOPRIGHT", -P, Y)

    local optSkinReload = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    -- LEFT/RIGHT, not TOPLEFT/RIGHT: two corners at one y give a font string
    -- no height at all, which is its own bug in this file's history.
    optSkinReload:SetPoint("LEFT", optionsFrame, "TOPLEFT", P + 60, Y - 10)
    optSkinReload:SetPoint("RIGHT", optSkinReloadBtn, "LEFT", -10, 0)
    optSkinReload:SetJustifyH("LEFT")
    optSkinReload:SetWordWrap(false)
    optSkinReload:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    -- Through the secure prompt: ReloadUI() from our own click is blocked on
    -- this client (see AltStable.ShowReloadPrompt).
    optSkinReloadBtn:SetScript("OnClick", function()
        -- Following Glass UI, the row's button opens Glass UI instead (#261).
        if AltStable.SuiteFollowing() then
            if not AltStable.OpenGlassUI() then AltStable.SuiteRefuse() end
            return
        end
        if not AltStable.ShowReloadPrompt("Reload now to put on the new look?") then
            DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable]|r type |cffffff00/reload|r "
                .. "once the fight is over to put on the new look.")
        end
    end)

    AltStable._test.SkinReloadButton = function() return optSkinReloadBtn end
    AltStable._test.SkinReloadText = function() return optSkinReload end

    -- Following Glass UI (#261): the card below says what the window is
    -- wearing, with a button to Glass UI. The saved choices wait, unshown.
    local SUITE_TINT_TEXT = { clear = "clear", smoked = "smoked", class = "class-coloured" }
    -- Following, the rows give way to a card saying so (built under the
    -- accent row, below): none of them is ours to change.
    local function ShowFollowing(look)
        optSkinReload:Hide()
        optSkinReloadBtn:Hide()
        if optionsPanel.setLookCard then optionsPanel.setLookCard(look) end
    end

    RefreshSkinRow = function()
        local look = AltStable.SuiteFollowing() and AltStable.SuiteLook()
        if look then return ShowFollowing(look) end
        if optionsPanel.setLookCard then optionsPanel.setLookCard(nil) end
        optSkinReloadBtn:SetText("Reload")
        local pending = AltStable.PendingSkinName()
        for _, b in ipairs(skinBtns) do
            SetChoiceBtnState(b, b.lbl, b.skinName == pending)
        end
        local tint = AltStable.PendingSkinClassTint()
        for _, b in ipairs(tintBtns) do
            SetChoiceBtnState(b, b.lbl, b.classTint == tint)
        end
        local clean = AltStable.PendingSkinClean()
        for _, b in ipairs(lookBtns) do
            SetChoiceBtnState(b, b.lbl, b.clean == clean)
        end
        -- Against what the WINDOW is wearing, which is resolved once per
        -- session: choosing the one already loaded is not a pending change.
        -- The glass colour and look only count where there is glass: not on
        -- flat, and not without the library (a source install), as SkinIsGlass
        -- asks.
        local skinWaiting = pending ~= AltStable.SkinName()
        local glass = not skinWaiting and AltStable.SkinIsGlass()
        local tintWaiting = glass and tint ~= AltStable.SkinClassTint()
        local lookWaiting = glass and clean ~= AltStable.SkinClean()
        local waiting = skinWaiting or tintWaiting or lookWaiting
        local what = skinWaiting
            and (AltStable.SKINS[pending] and AltStable.SKINS[pending].label or pending)
            or tintWaiting and (tint and "Class-coloured glass" or "Neutral glass")
            or (clean and "Clean glass" or "Classic glass")
        optSkinReload:SetText(waiting
            and ("|cffffcc00" .. what .. "|r takes effect after a reload") or "")
        optSkinReload:SetShown(waiting)
        optSkinReloadBtn:SetShown(waiting)
    end
    RefreshSkinRow()
    AltStable._test.RefreshSkinRow = RefreshSkinRow
    AltStable._test.optionsPanel = optionsPanel
    AltStable._test.skinBtns = skinBtns
    AltStable._test.SkinReloadPrompt = function()
        return optSkinReload:IsShown() and optSkinReload:GetText() or nil
    end

    Y = Y - 30

    -- Accent row
    local optThemeLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    optThemeLabel:SetPoint("TOPLEFT", P, Y)
    -- ACCENT, not "Theme". It changes one colour - the gold highlight - and
    -- nothing else: not a background, not a row, not a border. Calling that
    -- the theme is what made the material above look like it had nowhere to
    -- live. The stored values stay `dark` and `class`, because they are on
    -- disk in everybody's SavedVariables and a label is not worth a migration.
    optThemeLabel:SetText("Accent")
    optThemeLabel:SetTextColor(unpack(AltStable.C.TEXT_NORM))

    local BTNY = Y + 1   -- vertically aligned with label text
    local BTN_W, BTN_H = 72, 22

    local optDarkBtn = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
    optDarkBtn:SetSize(BTN_W, BTN_H)
    optDarkBtn:SetPoint("TOPLEFT", P + 60, BTNY)
    AltStable.ApplyBackdrop(optDarkBtn, 0.12, 0.12, 0.12, 1)
    local optDarkLbl = optDarkBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    optDarkLbl:SetAllPoints(); optDarkLbl:SetJustifyH("CENTER"); optDarkLbl:SetText("Gold")

    local optClassBtn = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
    optClassBtn:SetSize(BTN_W, BTN_H)
    optClassBtn:SetPoint("LEFT", optDarkBtn, "RIGHT", 8, 0)
    AltStable.ApplyBackdrop(optClassBtn, 0.12, 0.12, 0.12, 1)
    local optClassLbl = optClassBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    optClassLbl:SetAllPoints(); optClassLbl:SetJustifyH("CENTER")
    optClassLbl:SetText("Class colour")

    -- Theme hint text (to right of buttons)
    local optThemeHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optThemeHint:SetPoint("LEFT", optClassBtn, "RIGHT", 14, 0)
    optThemeHint:SetPoint("RIGHT", OptRail(BTNY, BTN_H), "RIGHT", 0, 0)
    optThemeHint:SetJustifyH("LEFT"); optThemeHint:SetWordWrap(true)
    optThemeHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optThemeHint:SetText("The highlight colour - the gold in the title, the "
        .. "selected tab and the totals.")

    -- No callbacks, no side effects: must NOT call ApplyTheme or SwitchSection.
    local SetThemeBtnState = SetChoiceBtnState
    local function RefreshThemeBtns()
        local cur = AltStableConfig and AltStableConfig.theme or "dark"
        -- Following Glass UI, the accent is its own (gold or ice): shown on
        -- the skin row's line, and neither of ours is the one in use.
        local suiteLook = AltStable.SuiteFollowing() and AltStable.SuiteLook()
        SetThemeBtnState(optDarkBtn,  optDarkLbl,  not suiteLook and cur == "dark")
        SetThemeBtnState(optClassBtn, optClassLbl, not suiteLook and cur ~= "dark")
        optDarkBtn:SetAlpha(suiteLook and 0.45 or 1)
        optClassBtn:SetAlpha(suiteLook and 0.45 or 1)
    end
    -- Sync when accent changes (sidebar callback won't call SwitchSection)
    AltStable.RegisterThemeCallback(function()
        if optionsPanel:IsShown() then
            RefreshThemeBtns()
            -- The skin row's selected button is painted in the accent too, so
            -- it goes stale on exactly the same event.
            RefreshSkinRow()
        end
    end)

    optDarkBtn:SetScript("OnClick", function()
        if AltStable.SuiteFollowing() then AltStable.SuiteRefuse() return end
        AltStableConfig = AltStableConfig or {}
        AltStable.SetConfigValue("theme", "dark")
        RefreshThemeBtns()
        AltStable.ApplyTheme()
    end)
    optClassBtn:SetScript("OnClick", function()
        if AltStable.SuiteFollowing() then AltStable.SuiteRefuse() return end
        AltStableConfig = AltStableConfig or {}
        AltStable.SetConfigValue("theme", "class")
        RefreshThemeBtns()
        AltStable.ApplyTheme()
    end)

    -- 34, not 30: the hint beside the buttons is centred on them and wraps to
    -- three lines in a narrow window, reaching about 28 below the row.
    Y = Y - 34

    -- The distinction the row's own hint has no room for: the accent is one
    -- colour for the UI, not what colours the character rows. It used to sit
    -- at the very bottom of the page, a long scroll away from the row it
    -- explains (#151).
    local optHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optHint:SetPoint("TOPLEFT", P + 60, Y)
    optHint:SetPoint("TOPRIGHT", -P, Y)
    optHint:SetJustifyH("LEFT"); optHint:SetWordWrap(true)
    optHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optHint:SetText("Character names and rows always use each character's own class "
        .. "colour, whichever accent is chosen.")
    AltStable._test.OptAccentFootnote = optHint
    Y = Y - 30

    -- Following Glass UI (#261), a card stands where the rows above were:
    -- what the window is wearing, a button to Glass UI, and where to change
    -- it. The rows stay built, and come back when AltStable has its own look.
    do
        local rows = { optSkinLabel, optTintLabel, optTintHint, optLookLabel, optLookHint,
                       optThemeLabel, optDarkBtn, optClassBtn, optThemeHint, optHint }
        for _, list in ipairs({ skinBtns, tintBtns, lookBtns }) do
            for _, b in ipairs(list) do rows[#rows + 1] = b end
        end
        local top = optionsFrame.lookTop
        local card = CreateFrame("Frame", nil, optionsFrame, "BackdropTemplate")
        card:SetPoint("TOPLEFT", P, top + 4)
        card:SetPoint("TOPRIGHT", -P, top + 4)
        card:SetHeight(80)
        AltStable.ApplyBackdrop(card, 0.14, 0.16, 0.19, 1)   -- a step up from the page
        card:SetBackdropBorderColor(1, 1, 1, 0.14)
        -- Each line at its own offset from the card's top, the button on the
        -- right. The look and the note need a left and a right edge, both on
        -- the same horizontal: TOPLEFT + RIGHT would pin a middle to the
        -- card's and leave it no height (docs/forever-api-notes.md, "Two
        -- conflicting anchors beat an explicit SetHeight"; Codex on #323).
        local title = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOPLEFT", 14, -12)
        title:SetText("|cff7fd4ffFollows Glass UI|r")
        -- Neutral, as Reset and Add: the stock red button was the loudest
        -- thing on the page.
        local open = CreateFrame("Button", nil, card, "BackdropTemplate")
        open:SetSize(120, 22)
        open:SetPoint("TOPRIGHT", card, "TOPRIGHT", -14, -20)
        AltStable.ApplyBackdrop(open, 0.12, 0.12, 0.12, 1)
        open:SetBackdropBorderColor(1, 1, 1, 0.14)
        local openLbl = open:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        openLbl:SetAllPoints(); openLbl:SetJustifyH("CENTER"); openLbl:SetText("Open Glass UI")
        open.lbl = openLbl
        open:SetScript("OnEnter", function() open:SetBackdropColor(0.18, 0.18, 0.18, 1) end)
        open:SetScript("OnLeave", function() open:SetBackdropColor(0.12, 0.12, 0.12, 1) end)
        open:SetScript("OnClick", function()
            if not AltStable.OpenGlassUI() then AltStable.SuiteRefuse() end
        end)
        local what = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        what:SetPoint("TOPLEFT", card, "TOPLEFT", 14, -30)
        what:SetPoint("TOPRIGHT", card, "TOPRIGHT", -148, -30)   -- clear of the button
        what:SetJustifyH("LEFT"); what:SetWordWrap(false)
        local note = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        note:SetPoint("TOPLEFT", card, "TOPLEFT", 14, -58)
        note:SetPoint("TOPRIGHT", card, "TOPRIGHT", -14, -58)
        note:SetJustifyH("LEFT"); note:SetWordWrap(true)
        note:SetTextColor(unpack(AltStable.C.TEXT_HELP))
        note:SetText("Change your look in Glass UI. To choose one here, turn off its "
            .. "\"Use Glass UI appearance\" for AltStable. Character names and rows keep "
            .. "each character's class colour.")
        card:Hide()

        -- The rows it stands in for are closed up while it shows: what is below
        -- (Scale, the camera) moves up to just under the card. The card is as
        -- tall as its note wraps, measured, so a narrow window's third line
        -- still fits; measured again whenever its width changes.
        local area = top - Y
        local lookFlow = optFlow.Mark(area, 1)
        local function Fit()
            if not card:IsShown() then return end
            local h = 58 + math.max(note:GetStringHeight() or 0, 12) + 12
            card:SetHeight(h)
            optFlow.Use(lookFlow, h + 10)
        end
        card:SetScript("OnSizeChanged", Fit)

        local function Cap(t) t = tostring(t or ""); return (t:gsub("^%l", string.upper)) end
        local NOTE = note:GetText()
        optionsPanel.setLookCard = function(look)
            for _, r in ipairs(rows) do r:SetShown(not look) end
            card:SetShown(look and true or false)
            if look then
                what:SetText(("%s  \194\183  %s glass  \194\183  %s accent"):format(
                    look.preset == "pearl" and "Pearl" or Cap(look.preset),
                    Cap(SUITE_TINT_TEXT[look.tint] or look.tint), Cap(look.accent)))
                -- Picked over there since this window was built: the line above
                -- is what it wears, and looked like the pick had not taken (#702).
                local next = AltStable.SuitePendingLook()
                note:SetText((next and ("|cffffd100Picked in Glass UI: %s glass, %s accent. Reload to see it here.|r "):format(
                    SUITE_TINT_TEXT[next.tint] or next.tint, next.accent) or "") .. NOTE)
                Fit()
            else
                optFlow.Use(lookFlow, area)
            end
        end
        AltStable._test.LookCard = { card = card, what = what, open = open, note = note, rows = rows,
                                     flow = lookFlow, area = area, fit = Fit }
    end
    RefreshSkinRow()

    -- ── Scale row ─────────────────────────────────────────
    -- Layout target:
    --   Scale       0.75 ──────●────── 1.25      Reset
    --                          1.00
    --
    -- The slider's template-provided Low/High font strings are anchored to
    -- the slider's bottom-left / bottom-right corners. We add a matching
    -- "1.00" mid-tick anchored to the bottom-center so all three ticks live
    -- on the same baseline. The current numeric value is shown via tooltip
    -- on the slider, not as a floating label that collides with .Low at
    -- smaller UI scales.
    do -- (scoped: the builder is at Lua 5.1's 200 locals)
        local optScaleLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        optScaleLabel:SetPoint("TOPLEFT", P, Y)
        optScaleLabel:SetText("Scale")
        optScaleLabel:SetTextColor(unpack(AltStable.C.TEXT_NORM))
    end

    local optScaleSlider = CreateFrame("Slider", nil, optionsFrame, "OptionsSliderTemplate")
    optScaleSlider:SetPoint("TOPLEFT", P + 60, Y + 4)
    optScaleSlider:SetWidth(280); optScaleSlider:SetHeight(16)
    optScaleSlider:SetMinMaxValues(0.75, 1.25)
    optScaleSlider:SetValueStep(0.05)
    -- NOTE: SetObeyStepOnDrag does NOT exist in TBC Classic 2.5.x — omitted.

    if optScaleSlider.Low  then optScaleSlider.Low:SetText("0.75")  end
    if optScaleSlider.High then optScaleSlider.High:SetText("1.25") end

    -- 1.00 mid-tick on the same baseline as Low/High
    do -- (scoped: the builder is at Lua 5.1's 200 locals)
        local optScaleMid = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        optScaleMid:SetPoint("TOP", optScaleSlider, "BOTTOM", 0, 2)
        optScaleMid:SetText("1.00")
        optScaleMid:SetTextColor(unpack(AltStable.C.TEXT_DIM))
    end

    local optScaleReset = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
    optScaleReset:SetSize(58, 20)
    optScaleReset:SetPoint("LEFT", optScaleSlider, "RIGHT", 16, 0)
    AltStable.ApplyBackdrop(optScaleReset, 0.12, 0.12, 0.12, 1)
    local optScaleResetLbl = optScaleReset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    optScaleResetLbl:SetAllPoints(); optScaleResetLbl:SetJustifyH("CENTER"); optScaleResetLbl:SetText("Reset")

    -- Tooltip showing the live scale value (replaces the old floating label)
    optScaleSlider:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(string.format("Scale: %.2f", self:GetValue()), 1, 1, 1)
        GameTooltip:Show()
    end)
    optScaleSlider:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Flag to prevent recursive firing when we set value programmatically
    local optSliderUpdating = false
    local function Rounded(value)
        local r = math.floor(value / 0.05 + 0.5) * 0.05
        return math.max(0.75, math.min(1.25, r))
    end
    -- Applied on release, not while dragging: the slider is inside the window
    -- it scales, so each step moved it out from under the cursor, which then
    -- read another value - impossible to drag down (owner, 2026-12-01). The
    -- tooltip follows the drag; a click, the wheel or the keys apply at once.
    local optScaleDragging = false
    optScaleSlider:SetScript("OnValueChanged", function(self, value)
        if optSliderUpdating then return end
        local rounded = Rounded(value)
        if not optScaleDragging then AltStable.SetScale(rounded) end
        if GameTooltip:IsOwned(self) then
            GameTooltip:SetText(string.format("Scale: %.2f", rounded), 1, 1, 1)
        end
    end)
    local function Release(self)
        if not optScaleDragging then return end
        optScaleDragging = false
        AltStable.SetScale(Rounded(self:GetValue()))
    end
    optScaleSlider:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then optScaleDragging = true end
    end)
    -- Only the drag's own button ends it: another button released mid-drag
    -- would apply, and the drag would then resize at each step (Codex on #594).
    optScaleSlider:SetScript("OnMouseUp", function(self, button)
        if button == "LeftButton" then Release(self) end
    end)
    optScaleSlider:SetScript("OnHide", Release)   -- closed mid-drag: kept
    AltStable._test.optScaleSlider = optScaleSlider
    optScaleReset:SetScript("OnClick", function()
        optSliderUpdating = true
        optScaleSlider:SetValue(1.0)
        optSliderUpdating = false
        AltStable.SetScale(1.0)
    end)

    Y = Y - 44   -- a bit more room for the mid-tick baseline below the slider
    Y = AltStable.BuildBackingOption(optionsFrame, P, Y)   -- #639, outside the builder

    -- Shared builder for the checkbox rows on every page. Each one shows its
    -- setting whenever Options opens (OnShow, below): a list of them kept by
    -- hand missed the mail box (#313), which then always opened unticked.
    --
    -- A setting that only matters while another is on (OptDependsOn) sits
    -- indented under it, and is greyed out and cannot be clicked while it is
    -- off: orbit and salute need the camera, each profession needs the toasts.
    -- The saved value is kept, so turning the parent back on brings it back.
    optionsPanel.checkRows, optionsPanel.dependents = {}, {}
    local function OptRefreshDependents()
        for _, child in ipairs(optionsPanel.dependents) do
            local on = child.parentRow:GetChecked() and true or false
            child:SetEnabled(on)
            child.label:SetTextColor(unpack(on and child.labelColor or AltStable.C.TEXT_DIM))
            child.label:SetAlpha(on and 1 or 0.5)
            if child.desc then child.desc:SetAlpha(on and 1 or 0.5) end
        end
    end
    -- And a very faint guide down the left of the indented ones, from under
    -- the parent to the last child (indentation and the greying do the work;
    -- this only ties them together). Both of its points are LEFT edges at one
    -- x, from the two rows' own page offsets.
    local function OptDependsOn(child, parent)
        child.parentRow = parent
        child.labelColor = child.labelColor or AltStable.C.TEXT_NORM
        optionsPanel.dependents[#optionsPanel.dependents + 1] = child
        local _, _, _, px = parent:GetPoint(1)
        local _, _, _, cx = child:GetPoint(1)
        local above = parent.lastChild or parent
        local _, _, _, ax = above:GetPoint(1)
        local guide = optionsFrame:CreateTexture(nil, "ARTWORK")
        guide:SetWidth(1)
        guide:SetPoint("TOPLEFT", above, "BOTTOMLEFT", (cx or 0) - (ax or 0) - 10, -2)
        guide:SetPoint("BOTTOMLEFT", child, "BOTTOMLEFT", -10, child.desc and -16 or 0)
        guide:SetColorTexture(1, 1, 1, 0.07)
        child.guide = guide
        parent.lastChild = child
    end
    -- A line under a setting saying what it does, where the label alone would
    -- not: dim, small, wrapping between the row's indent and the page edge
    -- (TOPLEFT + TOPRIGHT at one y). The caller leaves room for it.
    local function OptDesc(cb, text)
        local _, _, _, x, y = cb:GetPoint(1)
        local d = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        d:SetPoint("TOPLEFT", (x or P) + 22, (y or Y) - 18)
        d:SetPoint("TOPRIGHT", -P, (y or Y) - 18)
        d:SetJustifyH("LEFT"); d:SetWordWrap(true)
        d:SetTextColor(unpack(AltStable.C.TEXT_HELP))
        d:SetText(text)
        cb.desc = d
        return d
    end
    optionsPanel.refreshDependents = OptRefreshDependents
    local function MakeOptCheckRow(savedKey, label, anchorY, onClick, getter, indent)
        local cb = CreateFrame("CheckButton", nil, optionsFrame, "UICheckButtonTemplate")
        optionsPanel.checkRows[#optionsPanel.checkRows + 1] = cb
        cb:SetSize(18, 18)
        cb:SetPoint("TOPLEFT", P - 2 + (indent or 0), anchorY + 2)
        cb._getter = getter or function()
            return AltStableConfig and AltStableConfig[savedKey] ~= false
        end
        cb:SetScript("OnClick", function(self)
            AltStableConfig = AltStableConfig or {}
            local checked = self:GetChecked() and true or false
            if onClick then
                onClick(checked)
            else
                AltStable.SetConfigValue(savedKey, checked)
            end
            OptRefreshDependents()
        end)
        local lbl = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        lbl:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        lbl:SetText(label)
        lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
        cb.label = lbl
        return cb
    end

    -- ── Plugins section ────────────────────────────────────
    -- Plugins are LoadOnDemand addons; toggling one loads it immediately
    -- (enable) or persists the choice (disable, next /reload) via
    -- AltStable.SetPluginEnabled.
    --
    -- The whole section is skipped when no plugins are registered, otherwise
    -- the heading and hint render above empty space. LOD_PLUGINS holds Warband
    -- and Raids; Recipes (#14) and Roster (#15) are still to come.
    OptPage("modules")
    local optPluginChecks = {}
    if #(AltStable.LOD_PLUGINS or {}) > 0 then
        -- Beside each tab, where it stands this session: a box unticked while
        -- the tab is still loaded changes nothing until a /reload, and a
        -- ticked one the game would not load needs its AddOns list. The
        -- checkbox alone said neither.
        local status = {}
        -- The status column starts past the widest name: at a fixed 120,
        -- "Legacy Challenges" ran into its "On" (seen in game after #528's
        -- names). Placed again at each refresh, when the font is final.
        local function PlacePluginStatus()
            local widest = 0
            for key in pairs(status) do
                local w = optPluginChecks[key].label:GetStringWidth() or 0
                if w > widest then widest = w end
            end
            local x = math.max(120, math.ceil(18 + 4 + widest + 14))
            for key, fs in pairs(status) do
                fs:ClearAllPoints()
                fs:SetPoint("LEFT", optPluginChecks[key], "LEFT", x, 0)
            end
            AltStable._test.OptPluginStatusX = x
        end
        local function RefreshPluginStatus()
            PlacePluginStatus()
            for key, fs in pairs(status) do
                local on = AltStable.IsPluginEnabled(key)
                local loaded = AltStable.IsPluginLoaded and AltStable.IsPluginLoaded(key)
                if on and loaded then
                    fs:SetText("|cff66cc66On|r")
                elseif loaded then
                    fs:SetText("|cffffcc00Off after a /reload|r")
                elseif on then
                    -- Disabled in the AddOns list, not installed, or an error
                    -- while loading (Core.lua says which in chat).
                    fs:SetText("|cffff7777Not loaded: check AddOns, or the error in chat|r")
                else
                    fs:SetText("|cff888888Off|r")
                end
            end
        end
        for _, p in ipairs(AltStable.LOD_PLUGINS) do
            local key = p.key
            optPluginChecks[key] = MakeOptCheckRow(nil, p.label, Y,
                function(checked)
                    if AltStable.SetPluginEnabled then
                        AltStable.SetPluginEnabled(key, checked)
                    end
                    RefreshPluginStatus()
                end,
                function()
                    return AltStable.IsPluginEnabled and AltStable.IsPluginEnabled(key)
                end)
            local fs = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            fs:SetJustifyH("LEFT")
            status[key] = fs
            Y = Y - 22
        end
        RefreshPluginStatus()
        optionsPanel.refreshers = optionsPanel.refreshers or {}
        optionsPanel.refreshers[#optionsPanel.refreshers + 1] = RefreshPluginStatus
        AltStable._test.OptPluginStatus = status

        local optPluginsHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        optPluginsHint:SetPoint("TOPLEFT", P, Y - 2)
        optPluginsHint:SetPoint("TOPRIGHT", -P, Y - 2)
        optPluginsHint:SetJustifyH("LEFT")
        optPluginsHint:SetWordWrap(true)
        optPluginsHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
        -- Not "Both": the count is whatever is registered.
        optPluginsHint:SetText("Enabling loads the tab immediately; disabling takes effect after /reload. (They must also stay enabled in the game's AddOns list.)")
        Y = Y - 34
    end
    AltStable._test.OptPluginChecks = optPluginChecks

    -- ── Roster section (developer-only) ─────────────────────
    -- "Preview debug mode" is a developer diagnostic (live model vs static
    -- render vs card, plus the Roster debug text window) that normal users
    -- should never see. Gate the whole block behind a dev flag; enable with
    --   /run AltStableConfig.devMode = true; ReloadUI()
    -- When the flag is off nothing renders and Y is untouched, so the options
    -- below simply move up. Issue #4. On the Modules page, after the modules.
    if AltStableConfig and AltStableConfig.devMode then
        OptSection("ROSTER (DEV)")

        optModelDebugCheck = CreateFrame("CheckButton", nil, optionsFrame, "UICheckButtonTemplate")
        optModelDebugCheck:SetSize(18, 18)
        optModelDebugCheck:SetPoint("TOPLEFT", P - 2, Y + 2)
        optModelDebugCheck:SetChecked(AltStableRosterDB and AltStableRosterDB._debugModelStatus and true or false)
        optModelDebugCheck:SetScript("OnClick", function(self)
            AltStableRosterDB = AltStableRosterDB or AltStableAltsDB or {}
            AltStableAltsDB = AltStableRosterDB
            AltStableRosterDB._debugModelStatus = self:GetChecked() and true or false
            if AltStable.RefreshSheet then
                AltStable.RefreshSheet()
            end
        end)

        local optModelDebugLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        optModelDebugLabel:SetPoint("LEFT", optModelDebugCheck, "RIGHT", 4, 0)
        optModelDebugLabel:SetText("Preview debug mode (AltStable Roster)")
        optModelDebugLabel:SetTextColor(unpack(AltStable.C.TEXT_NORM))

        local optModelDebugHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        optModelDebugHint:SetPoint("TOPLEFT", P, Y - 16)
        optModelDebugHint:SetPoint("TOPRIGHT", -P, Y - 16)
        optModelDebugHint:SetJustifyH("LEFT")
        optModelDebugHint:SetWordWrap(true)
        optModelDebugHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
        optModelDebugHint:SetText("Shows preview mode diagnostics (live model vs static render vs card) and opens the Roster debug text window.")

        Y = Y - 42
    end


    -- ── Appearance page: camera and animation ─────────────
    OptPage("appearance")
    OptSection("CAMERA & ANIMATION")

    -- The Options page is inside the sheet, so this box is only ever clicked
    -- with the sheet open, and the presentation is read only when it opens
    -- (SyncOptions, at Enter). Unticked, it lets go of the camera at once, the
    -- sheet staying open (#564: a player unticked it and the camera kept
    -- orbiting). Ticked again, it starts at the next open, not mid-session.
    local optCameraCheck = MakeOptCheckRow("enableWorldCameraPresentation",
        "World camera presentation", Y,
        function(checked)
            AltStable.SetConfigValue("enableWorldCameraPresentation", checked)
            if not checked and AltStableCameraPresentation and AltStableCameraPresentation.Exit then
                AltStableCameraPresentation:Exit("option-off")
            end
        end)
    OptDesc(optCameraCheck, "Frames your character when AltStable opens.")
    Y = Y - 36

    local optOrbitCheck = MakeOptCheckRow("worldCameraContinuousOrbit",
        "Slowly orbit your character", Y, nil, nil, 22)
    OptDependsOn(optOrbitCheck, optCameraCheck)
    Y = Y - 22

    local optSaluteCheck = MakeOptCheckRow("enableWorldCameraSalute",
        "Salute after the camera settles", Y, nil, nil, 22)
    OptDesc(optSaluteCheck, "Other players see the emote.")
    OptDependsOn(optSaluteCheck, optCameraCheck)
    Y = Y - 36
    AltStable._test.OptCamera = { camera = optCameraCheck, orbit = optOrbitCheck, salute = optSaluteCheck }

    do -- (scoped: the builder is at Lua 5.1's 200 locals)
        local cb = MakeOptCheckRow("hideWorldNamesOnPresentation",
            "Hide names in the world", Y, nil, nil, 22)
        OptDesc(cb, "Player, pet and NPC names, back as they were when AltStable closes.")
        OptDependsOn(cb, optCameraCheck)
        AltStable._test.OptCamera.names = cb
    end
    Y = Y - 36

    local optOpenAnimCheck = MakeOptCheckRow("enableOpenAnimation",
        "Fade in when AltStable opens", Y)
    Y = Y - 22

    OptSection("SIDEBAR")
    -- The sidebar's tabs in two groups (#633), off unless asked for. On the
    -- Appearance page: it's how the window looks (the owner, 2026-12-07).
    do -- (scoped: the builder is at Lua 5.1's 200 locals)
        local cb = MakeOptCheckRow("sidebarGrouped", "Group sidebar tabs", Y,
            function(checked) AltStable.SetSidebarGrouped(checked) end,
            function() return AltStableConfig and AltStableConfig.sidebarGrouped == true end)
        OptDesc(cb, "Organize tabs into collapsible Core and Plugins sections.")
        AltStable._test.OptSidebarGrouped = cb
    end
    Y = Y - 36

    -- ── Characters page: the Roster and portraits ─────────
    OptPage("characters")
    OptSection("ROSTER")

    -- Off unless asked for (#75), so the getter is "== true", not the helper's
    -- "~= false".
    local optPetsCheck = MakeOptCheckRow("rosterPets",
        "Show pets and demons", Y,
        function(checked)
            AltStable.SetConfigValue("rosterPets", checked)
            if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        end,
        function() return AltStableConfig and AltStableConfig.rosterPets == true end)
    OptDesc(optPetsCheck, "Hunter pets and warlock demons, in the Roster scene.")
    Y = Y - 36

    -- From which level a bare slot is a missing enchant (#534): the Armory's
    -- amber mark and its Audit tab. The words beside the slots it replaced
    -- (#94) are the tooltip's now.
    Y = AltStable.BuildAuditLevelOption(optionsFrame, P, Y - 6)

    Y = Y - 8
    -- In a frame of its own, over the page: hidden whole where the Companion has
    -- no version and no files (#779), its room given back below.
    optionsFrame.portraits = CreateFrame("Frame", nil, optionsFrame)
    optionsFrame.portraits:SetAllPoints()
    optionsFrame.portraits.page, optionsFrame.portraits.top = optionsFrame, Y
    optionsFrame = optionsFrame.portraits
    AltStable._test.optPortraits = optionsFrame
    OptSection("PORTRAITS")

    AltStable._test.optCompanion = MakeOptCheckRow("companionShown",
        "Show AltStable Companion features", Y, AltStable.SetCompanionShown)
    OptDesc(AltStable._test.optCompanion, "The capture button, its reminders and the portrait hints. "
        .. "Untick it if you don't use the app.")
    Y = Y - 40

    -- Off unless asked for (#124): it takes a picture on its own.
    local optAutoPortraitCheck = MakeOptCheckRow("portraitAuto",
        "Offer a new portrait when your look changes", Y,
        function(checked)
            AltStable.SetConfigValue("portraitAuto", checked)
            if AltStable.EvaluateAutoCapture then AltStable.EvaluateAutoCapture() end
        end,
        function() return AltStableConfig and AltStableConfig.portraitAuto == true end, 20)
    AltStable._test.optAutoPortrait = optAutoPortraitCheck
    OptDependsOn(optAutoPortraitCheck, AltStable._test.optCompanion)
    Y = Y - 20
    -- Without the Companion this only takes screenshots nothing turns into a
    -- portrait: said under the option (owner's call, #124).
    local optAutoPortraitHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optAutoPortraitHint:SetPoint("TOPLEFT", P + 42, Y)
    optAutoPortraitHint:SetPoint("TOPRIGHT", -P, Y)
    optAutoPortraitHint:SetJustifyH("LEFT")
    optAutoPortraitHint:SetWordWrap(true)
    optAutoPortraitHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optAutoPortraitCheck.desc = optAutoPortraitHint   -- greys with its box
    -- No word of the app while its features are off (Codex on #783).
    function AltStable.PaintPortraitHint()
        optAutoPortraitHint:SetText("A toast above the chat counts down 5 minutes; close it to skip that look."
            .. (AltStable.CompanionShown() and " " .. AltStable.COMPANION_NEEDED_PLAIN or ""))
    end
    AltStable.PaintPortraitHint()
    AltStable._test = AltStable._test or {}
    AltStable._test.optAutoPortraitHint = optAutoPortraitHint
    Y = Y - 30

    -- The portrait capture angle (#149): what `/alts portrait facing` sets, as
    -- a slider. 0, the default, faces you straight on.
    do -- (scoped: the builder is at Lua 5.1's 200 locals)
        local optFacingLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        optFacingLabel:SetPoint("TOPLEFT", P, Y - 6)
        optFacingLabel:SetText("Portrait angle")
        optFacingLabel:SetTextColor(unpack(AltStable.C.TEXT_NORM))
    end
    local optFacingSlider = CreateFrame("Slider", nil, optionsFrame, "OptionsSliderTemplate")
    optFacingSlider:SetPoint("TOPLEFT", P + 120, Y - 2)
    optFacingSlider:SetWidth(220); optFacingSlider:SetHeight(16)
    optFacingSlider:SetMinMaxValues(-45, 45)
    optFacingSlider:SetValueStep(5)
    if optFacingSlider.Low  then optFacingSlider.Low:SetText("-45\194\176")  end
    if optFacingSlider.High then optFacingSlider.High:SetText("45\194\176") end
    do -- (scoped: the builder is at Lua 5.1's 200 locals)
        local optFacingMid = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        optFacingMid:SetPoint("TOP", optFacingSlider, "BOTTOM", 0, 2)
        optFacingMid:SetText("0\194\176")
        optFacingMid:SetTextColor(unpack(AltStable.C.TEXT_DIM))
    end
    local function FacingTip(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(("Portrait angle: %d\194\176"):format(AltStable.GetPortraitFacing and AltStable.GetPortraitFacing() or 0), 1, 1, 1)
        GameTooltip:AddLine("Which way characters turn in /alts portrait captures; 0 faces you. "
            .. "Re-capture your other characters too, so the lineup matches.", .8, .8, .8, true)
        GameTooltip:Show()
    end
    optFacingSlider:SetScript("OnEnter", FacingTip)
    optFacingSlider:SetScript("OnLeave", function() GameTooltip:Hide() end)
    local optFacingUpdating = false
    local function ShowFacing(deg)
        optFacingUpdating = true
        optFacingSlider:SetValue(deg)
        optFacingUpdating = false
    end
    optFacingSlider:SetScript("OnValueChanged", function(self, value)
        if optFacingUpdating then return end
        local deg = math.floor(value / 5 + 0.5) * 5     -- the setter holds it to +-45
        -- A drag fires this on every pixel: write (and re-pose a preview) only
        -- when the rounded angle actually changes.
        if AltStable.GetPortraitFacing and deg == AltStable.GetPortraitFacing() then return end
        if AltStable.SetPortraitFacing and not AltStable.SetPortraitFacing(deg) then
            -- Refused (a newer AltStable's store): say so, as the command does,
            -- and show what is really stored rather than a value never saved.
            DEFAULT_CHAT_FRAME:AddMessage("|cff00ccffAltStable|r a newer AltStable wrote the portrait store - not changing it")
            ShowFacing(AltStable.GetPortraitFacing())
            return
        end
        if GameTooltip:IsOwned(self) then FacingTip(self) end
    end)
    -- The command changing it while Options is open moves the slider too.
    AltStable.OnPortraitFacingChanged = function(deg)
        if optionsPanel and optionsPanel:IsShown() then ShowFacing(deg) end
    end
    local optFacingReset = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
    optFacingReset:SetSize(58, 20)
    optFacingReset:SetPoint("LEFT", optFacingSlider, "RIGHT", 16, 0)
    AltStable.ApplyBackdrop(optFacingReset, 0.12, 0.12, 0.12, 1)
    local optFacingResetLbl = optFacingReset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    optFacingResetLbl:SetAllPoints(); optFacingResetLbl:SetJustifyH("CENTER"); optFacingResetLbl:SetText("Reset")
    optFacingReset:SetScript("OnClick", function()
        local d = AltStable.DEFAULT_PORTRAIT_FACING or 0
        if AltStable.SetPortraitFacing then AltStable.SetPortraitFacing(d) end
        optFacingUpdating = true
        optFacingSlider:SetValue(d)
        optFacingUpdating = false
    end)
    AltStable._test = AltStable._test or {}
    AltStable._test.FacingSlider = optFacingSlider
    AltStable._test.FacingReset = optFacingReset
    Y = Y - 44
    if not (AltStable.CompanionFound() or AltStable.CompanionRunsHere()) then
        optionsFrame:Hide()
        Y = optionsFrame.top
    end
    optionsFrame = optionsFrame.page

    -- ── General page ──────────────────────────────────────
    OptPage("general")
    OptSection("WINDOW")

    local optMinimapCheck = MakeOptCheckRow(nil,
        "Show minimap button", Y,
        function(checked)
            if AltStable.SetMinimapButtonShown then
                AltStable.SetMinimapButtonShown(checked)
            end
        end,
        function()
            return not (AltStableConfig and AltStableConfig.minimapButton
                        and AltStableConfig.minimapButton.hide)
        end)
    OptDesc(optMinimapCheck, "Left-click opens, right-click for options, drag to move.")
    Y = Y - 44

    local optRememberPositionCheck = MakeOptCheckRow("rememberWindowPosition",
        "Remember window position", Y,
        function(checked)
            AltStable.SetConfigValue("rememberWindowPosition", checked)
            if checked then
                SaveWindowPosition()
            else
                AltStable.SetConfigValue("windowPosition", nil)
            end
        end)

    local optResetPosition = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
    optResetPosition:SetSize(112, 20)
    optResetPosition:SetPoint("LEFT", optRememberPositionCheck, "RIGHT", 260, 0)
    AltStable.ApplyBackdrop(optResetPosition, 0.12, 0.12, 0.12, 1)
    do -- (scoped: the builder is at Lua 5.1's 200 locals)
        local optResetPositionLbl = optResetPosition:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        optResetPositionLbl:SetAllPoints()
        optResetPositionLbl:SetJustifyH("CENTER")
        optResetPositionLbl:SetText("Reset to Default")
    end
    -- The position and every tab's dragged size (#222).
    optResetPosition:SetScript("OnClick", function()
        AltStable.ResetWindow()
    end)
    optResetPosition:SetScript("OnEnter", function(self)
        optResetPosition:SetBackdropColor(0.18, 0.18, 0.18, 1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Reset to Default")
        GameTooltip:AddLine("Centres the window, and gives every tab its own size back.", 0.7, 0.7, 0.7, true)
        GameTooltip:AddLine("Double-click the corner grip to reset just the open tab.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    optResetPosition:SetScript("OnLeave", function()
        optResetPosition:SetBackdropColor(0.12, 0.12, 0.12, 1)
        GameTooltip:Hide()
    end)
    AltStable._test.OptResetWindow = optResetPosition
    Y = Y - 22

    Y = Y - 8
    OptSection("CHARACTER LIST")

    -- Each tab's sort, kept across logouts (#160). Turning it off forgets the
    -- saved sorts; the tabs keep theirs for the rest of the session.
    local optRememberSortCheck = MakeOptCheckRow("rememberSortOrder",
        "Remember each tab's sort order", Y,
        function(checked)
            AltStable.SetConfigValue("rememberSortOrder", checked)
            if checked then
                -- The sorts the tabs hold right now are saved at once, like the
                -- window position above: not only from the next click on.
                SaveSessionSorts()
            else
                AltStable.SetConfigValue("sheetSort", nil)
            end
        end)
    AltStable._test.OptRememberSort = optRememberSortCheck
    Y = Y - 22

    -- Which columns each tab shows (#378) is chosen on the sheet, with the
    -- title bar's Columns button (#523). Here: where to find it, and the way back.
    local optColsLbl = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    optColsLbl:SetPoint("TOPLEFT", P, Y)
    optColsLbl:SetText("Columns: use the Columns button at the top")
    optColsLbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
    local optShowAll = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
    optShowAll:SetSize(120, 20)
    optShowAll:SetPoint("LEFT", optColsLbl, "RIGHT", 12, 0)
    AltStable.ApplyBackdrop(optShowAll, 0.12, 0.12, 0.12, 1)
    local optShowAllLbl = optShowAll:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    optShowAllLbl:SetAllPoints(); optShowAllLbl:SetJustifyH("CENTER"); optShowAllLbl:SetText("Show all columns")
    optShowAll:SetScript("OnClick", function() AltStable.ShowAllColumns() end)
    optShowAll:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Show all columns", 1, 1, 1)
        GameTooltip:AddLine("Every tab shows all its columns again.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    optShowAll:SetScript("OnLeave", function() GameTooltip:Hide() end)
    AltStable._test.OptShowAllColumns = optShowAll
    Y = Y - 26

    -- How the sheet groups its characters: one choice of four, over the two
    -- settings it has always been (sheetGroupByRealm, on unless turned off;
    -- sheetGroupByFaction, off unless turned on), so nothing saved or synced
    -- changes shape. A row of choice buttons, as Skin, Glass, Look and Accent.
    do
        local MODES = {
            { id = "none",    label = "None",              realm = false, faction = false, w = 72,
              hint = "One list, in the sort order alone; a Ruleset column says where each character is." },
            { id = "ruleset", label = "Ruleset",           realm = true,  faction = false, w = 72,
              hint = "A header per ruleset (Normal, PvP, RP, RP-PvP, Hardcore); hover it for its servers." },
            { id = "faction", label = "Faction",           realm = false, faction = true,  w = 72,
              hint = "A header per faction, across rulesets; a Ruleset column says where each character is." },
            { id = "both",    label = "Ruleset & faction", realm = true,  faction = true,  w = 120,
              hint = "A header per faction and ruleset, faction first: Alliance \194\183 PvP." },
        }
        local lbl = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        lbl:SetPoint("TOPLEFT", P, Y)
        lbl:SetText("Group")
        lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
        local hint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        hint:SetPoint("TOPLEFT", P + 60, Y - 26)
        hint:SetPoint("TOPRIGHT", -P, Y - 26)
        hint:SetJustifyH("LEFT"); hint:SetWordWrap(true)
        hint:SetTextColor(unpack(AltStable.C.TEXT_HELP))

        local btns = {}
        local function Current()
            local realm, faction = GroupsByRealm(), GroupsByFaction()
            for _, m in ipairs(MODES) do
                if m.realm == realm and m.faction == faction then return m end
            end
        end
        local function RefreshGrouping()
            local cur = Current()
            for _, b in ipairs(btns) do SetChoiceBtnState(b, b.lbl, b.mode == cur) end
            hint:SetText(cur and cur.hint or "")
        end
        for i, m in ipairs(MODES) do
            local b = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
            b:SetSize(m.w, 22)
            if i == 1 then b:SetPoint("TOPLEFT", P + 60, Y + 1)
            else b:SetPoint("LEFT", btns[i - 1], "RIGHT", 8, 0) end
            AltStable.ApplyBackdrop(b, 0.12, 0.12, 0.12, 1)
            local l = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            l:SetAllPoints(); l:SetJustifyH("CENTER")
            l:SetText(m.label)
            b.mode, b.lbl = m, l
            b:SetScript("OnClick", function()
                AltStable.SetConfigValue("sheetGroupByRealm", m.realm)
                AltStable.SetConfigValue("sheetGroupByFaction", m.faction)
                RefreshGrouping()
                AltStable.RefreshSheet()
            end)
            btns[i] = b
        end
        RefreshGrouping()
        -- Options opening, the accent changing (the chosen button wears it),
        -- and a synced setting arriving all repaint it.
        optionsPanel.refreshers = optionsPanel.refreshers or {}
        optionsPanel.refreshers[#optionsPanel.refreshers + 1] = RefreshGrouping
        AltStable.RegisterThemeCallback(RefreshGrouping)
        AltStable._test.OptGroupBtns, AltStable._test.OptGroupHint = btns, hint
        AltStable._test.OptGroupMode = function() local m = Current(); return m and m.id end
    end
    Y = Y - 58

    -- Only the ruleset being played (#680, Config.lua's ShownRuleset): mail and
    -- gold don't cross rulesets, so a player may not want the others at all.
    -- Off by default.
    do
        local only = MakeOptCheckRow("showRulesetOnly", "Show only this ruleset's characters", Y,
            function(checked)
                AltStable.SetConfigValue("showRulesetOnly", checked)
                -- Repaints the grid, its totals and every tab; the data source
                -- repaints on the same notification.
                if AltStable.RefreshSheet then AltStable.RefreshSheet() end
            end,
            function() return type(AltStableConfig) == "table" and AltStableConfig.showRulesetOnly == true end)
        only:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("This ruleset's characters", 1, 1, 1)
            GameTooltip:AddLine("On: characters on another ruleset than the one you're playing (PvE, PvP, RP, ...) "
                .. "are left out everywhere: the sheet and its totals, every tab, the item and gold tooltips "
                .. "and the toasts. Log in on their ruleset to see them.", nil, nil, nil, true)
            GameTooltip:AddLine("A character whose ruleset isn't known yet stays listed. Nothing is deleted "
                .. "and they still sync.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        only:SetScript("OnLeave", function() GameTooltip:Hide() end)
        OptDesc(only, "The others are left out everywhere until you play on their ruleset.")
        AltStable._test.OptRulesetOnly = only
    end
    Y = Y - 44

    -- The buffs the World Buffs column shows (WorldBuffs.lua), in two columns.
    OptSection("WORLD BUFFS")
    do
        local note = MakeLabel("Shown in the Account Summary's World Buffs column, which is off until you "
            .. "tick it with the Columns button.", "GameFontNormalSmall")
        note:SetPoint("TOPRIGHT", -P, Y)
        note:SetJustifyH("LEFT"); note:SetWordWrap(true)
        note:SetTextColor(unpack(AltStable.C.TEXT_HELP))
        Y = Y - 32
        local WB, boxes = AltStable.WorldBuffs, {}
        local half = math.ceil(#WB.LIST / 2)
        for i, b in ipairs(WB.LIST) do
            local second = i > half
            local cb = MakeOptCheckRow("worldBuffs", WB.Name(b), Y - 20 * ((second and i - half or i) - 1),
                function(checked) WB.SetPicked(b, checked) end,
                function() return WB.Picked(b) end, second and 270 or 0)
            boxes[b.key] = cb
        end
        Y = Y - 20 * half - 10
        AltStable._test.OptWorldBuffs = boxes
    end

    -- ── Item tooltips (#304, #403) ─────────────────────────
    -- Who holds an item, in its tooltip everywhere: the main box, the layout,
    -- what "matching" means, and a preview on the right that shows the
    -- result as it is chosen - below the controls when the page is narrow.
    -- The preview is drawn by the same code as the real tooltips
    -- (AltStable.AppendItemCountsFor, Core.lua), from a fixed example, so it
    -- works with an empty roster. (Scoped: the builder is at Lua 5.1's 200 locals.)
    OptSection("ITEM TOOLTIPS")
    do
        local COL_W, PV_W, TIP_W = 380, 290, 280
        local top = Y
        local page = optionsFrame    -- this page, for what runs later (optionsFrame moves on)
        local refreshAll    -- set below; every control repaints through it

        -- The main box: the Warband tab's checkbox too. Shows the setting in
        -- effect; a click makes it the player's own choice (ItemTooltipCountsOn).
        local main = MakeOptCheckRow("warbandItemTooltips",
            "Show who has this item and how many", Y, nil,
            function() return AltStable.ItemTooltipCountsOn and AltStable.ItemTooltipCountsOn() or false end)
        main:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            AltStable.ItemTooltipCountsHelp(GameTooltip)
            GameTooltip:Show()
        end)
        main:SetScript("OnLeave", function() GameTooltip:Hide() end)
        main:HookScript("OnClick", function() refreshAll() end)
        Y = Y - 24

        -- Only while Shift is held (#493): under the main box, greyed while
        -- it is off. Our own Warband cells show their counts either way.
        local shiftOnly = MakeOptCheckRow("tooltipCountsShift",
            "Only while Shift is held", Y, nil,
            function() return AltStable.ItemTooltipCountsShiftOnly and AltStable.ItemTooltipCountsShiftOnly() or false end,
            20)
        shiftOnly:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Only while Shift is held", 1, 1, 1)
            GameTooltip:AddLine("Item tooltips show who has the item only while you hold Shift. "
                .. "An open tooltip updates as you press or release it.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        shiftOnly:SetScript("OnLeave", function() GameTooltip:Hide() end)
        OptDependsOn(shiftOnly, main)
        AltStable._test.OptTooltipShift = shiftOnly
        Y = Y - 30

        local function SubLabel(text, y)
            local fs = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            fs:SetPoint("TOPLEFT", P + 22, y)
            fs:SetText(text)
            return fs
        end

        -- The layout. Stored as tooltipScope: its values are older than these names.
        local LAYOUTS = {
            { id = "all",  label = "One list",
              help = "Every character together, on item counts and recipes." },
            { id = "both", label = "Separate groups",
              help = "Characters matching this one first, then the others, each group with its own count." },
            { id = "side", label = "Summarize other characters",
              help = "Characters matching this one by name; the others only counted." },
        }
        local layoutLbl = SubLabel("Tooltip layout", Y)
        Y = Y - 22
        local radios = {}
        for i, m in ipairs(LAYOUTS) do
            local rb = CreateFrame("CheckButton", nil, optionsFrame, "UIRadioButtonTemplate")
            rb:SetSize(16, 16)
            rb:SetPoint("TOPLEFT", P + 24, Y)
            local lbl = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            lbl:SetPoint("LEFT", rb, "RIGHT", 8, 0)
            lbl:SetText(m.label)
            rb.layout, rb.label = m, lbl
            rb:SetScript("OnClick", function()
                AltStable.SetConfigValue("tooltipScope", m.id)
                refreshAll()
            end)
            rb:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(m.label, 1, 1, 1)
                GameTooltip:AddLine(m.help, nil, nil, nil, true)
                GameTooltip:Show()
            end)
            rb:SetScript("OnLeave", function() GameTooltip:Hide() end)
            radios[i] = rb
            Y = Y - 22
        end
        Y = Y - 8

        -- The order within each group: by name (default) or by count, side by
        -- side on one row. Stored as tooltipSort.
        local SORTS = {
            { id = "name",  label = "By name",  help = "Each group's characters in alphabetical order." },
            { id = "count", label = "By count", help = "Whoever holds the most first; ties by name." },
        }
        local sortLbl = SubLabel("Sort characters", Y)
        Y = Y - 22
        local sortRadios = {}
        for i, m in ipairs(SORTS) do
            local rb = CreateFrame("CheckButton", nil, optionsFrame, "UIRadioButtonTemplate")
            rb:SetSize(16, 16)
            if i == 1 then rb:SetPoint("TOPLEFT", P + 24, Y)
            else rb:SetPoint("LEFT", sortRadios[i - 1].label, "RIGHT", 24, 0) end
            local lbl = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            lbl:SetPoint("LEFT", rb, "RIGHT", 8, 0)
            lbl:SetText(m.label)
            rb.sort, rb.label = m, lbl
            rb:SetScript("OnClick", function()
                AltStable.SetConfigValue("tooltipSort", m.id)
                refreshAll()
            end)
            rb:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(m.label, 1, 1, 1)
                GameTooltip:AddLine(m.help, nil, nil, nil, true)
                GameTooltip:Show()
            end)
            rb:SetScript("OnLeave", function() GameTooltip:Hide() end)
            sortRadios[i] = rb
        end
        Y = Y - 30

        -- What "matching" means. Kept while One list is chosen, which ignores them.
        local matchLbl = SubLabel("Match my current character by", Y)
        Y = Y - 22
        local function own(key) return function() return AltStableConfig and AltStableConfig[key] == true end end
        local faction = MakeOptCheckRow("tooltipSameFaction", "Faction", Y, nil, own("tooltipSameFaction"), 22)
        Y = Y - 22
        local ruleset = MakeOptCheckRow("tooltipSameRuleset", "Ruleset", Y, nil, own("tooltipSameRuleset"), 22)
        Y = Y - 22
        local matchHelp = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        matchHelp:SetPoint("TOPLEFT", P + 22, Y - 2)
        matchHelp:SetWidth(COL_W - 22)
        matchHelp:SetJustifyH("LEFT"); matchHelp:SetWordWrap(true)
        Y = Y - 34
        for _, cb in ipairs({ faction, ruleset }) do
            cb:HookScript("OnClick", function() refreshAll() end)
            cb:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine("Match my current character by " .. self.label:GetText():lower(), 1, 1, 1)
                GameTooltip:AddLine("For item counts and recipe tooltips, with Separate groups or Summarize "
                    .. "other characters. "
                    .. "With both ticked, a character must match both; with neither, everyone is together.",
                    nil, nil, nil, true)
                GameTooltip:Show()
            end)
            cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end

        -- The items left out, read-only here: /alts tooltip changes them. The
        -- rows below sit at fixed offsets, so the line is bounded (#404
        -- review): the first IGNORED_SHOWN names, then "+N more", as the
        -- whitelist does, and never more than two lines.
        local IGNORED_SHOWN = 3
        local ignored = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        ignored:SetPoint("TOPLEFT", P + 22, Y)
        ignored:SetWidth(COL_W - 22)
        ignored:SetJustifyH("LEFT"); ignored:SetWordWrap(true)
        ignored:SetMaxLines(2)
        ignored:SetTextColor(unpack(AltStable.C.TEXT_HELP))
        local function RefreshIgnored()
            local list = AltStable.TooltipIgnoredList and AltStable.TooltipIgnoredList() or {}
            local names = {}
            for i = 1, math.min(#list, IGNORED_SHOWN) do
                local name = AltStable.API.GetItemInfo(list[i])
                names[#names + 1] = name or ("item " .. list[i])
            end
            if #list > IGNORED_SHOWN then names[#names + 1] = "+" .. (#list - IGNORED_SHOWN) .. " more" end
            ignored:SetText(#list == 0
                and "No counts for an item: |cffffff00/alts tooltip ignore|r <item>"
                or ("No counts for: " .. table.concat(names, ", ") .. " - |cffffff00/alts tooltip|r"))
        end
        Y = Y - 34

        -- Recipe tooltips (#542): the Recipe Book's lines on a recipe item; who
        -- wants it (#271) and the layout under it. Only here since #534 (the
        -- tab had a copy of the box among its filters).
        local recipes = MakeOptCheckRow("professionsTooltips", "Show who knows a recipe, and who can learn it", Y)
        recipes:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Recipe tooltips", 1, 1, 1)
            GameTooltip:AddLine("On a recipe's tooltip, the Recipe Book's lines: who knows it, whose skill "
                .. "meets it, whose is too low. On a crafted item, who can craft it (its own box "
                .. "below).",
                nil, nil, nil, true)
            GameTooltip:Show()
        end)
        recipes:SetScript("OnLeave", function() GameTooltip:Hide() end)
        recipes:HookScript("OnClick", function() refreshAll() end)
        AltStable._test.OptRecipeTooltips = recipes
        Y = Y - 24

        -- The Professions tab's wishlist on recipe tooltips (#271): on unless
        -- turned off. The stars themselves stay either way.
        local wish = MakeOptCheckRow("professionsWishTooltip", "Show who wants a recipe on its tooltip", Y,
            nil, nil, 20)
        wish:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Wanted by", 1, 1, 1)
            GameTooltip:AddLine("On a recipe's tooltip, the alts that starred it in the Recipe Book tab, "
                .. "until they learn it.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        wish:SetScript("OnLeave", function() GameTooltip:Hide() end)
        wish:HookScript("OnClick", function() refreshAll() end)
        OptDependsOn(wish, recipes)
        AltStable._test.OptWishTooltip = wish
        Y = Y - 24

        -- Who can craft an item, on its tooltip (#590): on unless turned off.
        -- A trainer's recipe names every alt with the profession, so a cook
        -- may want food tooltips without the list. The item search keeps it.
        local crafters = MakeOptCheckRow("professionsCraftersTooltip", "Show who can craft an item on its tooltip", Y,
            nil, nil, 20)
        crafters:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Can craft", 1, 1, 1)
            GameTooltip:AddLine("On a crafted item's tooltip (food, a potion, a bar), the alts that know a "
                .. "recipe making it. Basic recipes from a trainer list everyone with the "
                .. "profession.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        crafters:SetScript("OnLeave", function() GameTooltip:Hide() end)
        crafters:HookScript("OnClick", function() refreshAll() end)
        OptDependsOn(crafters, recipes)
        AltStable._test.OptCraftersTooltip = crafters
        Y = Y - 24

        -- What a recipe needs (#642), in the Recipe Book's own tooltip and
        -- pane: on unless turned off. Not under the item tooltips' box.
        local needs = MakeOptCheckRow("professionsRecipeNeeds",
            "Show a recipe's station, tools and description in the Recipe Book", Y)
        needs:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Station, tools and description", 1, 1, 1)
            GameTooltip:AddLine("In the Recipe Book tab, on a recipe's tooltip and in its detail pane: the "
                .. "station it is made at (Anvil, Loom, Alchemy Lab...), the tools it needs, and what "
                .. "the spell says it does.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        needs:SetScript("OnLeave", function() GameTooltip:Hide() end)
        needs:HookScript("OnClick", function() refreshAll() end)
        AltStable._test.OptRecipeNeeds = needs
        Y = Y - 28

        -- The layout (#542): one per line (the default) or side by side.
        local RECIPE_LAYOUTS = {
            { id = "lines", label = "One per line",
              help = "Each group's name, then a character per line with its skill, like the item counts." },
            { id = "side", label = "Side by side",
              help = "Each group on one line: four names, then +N." },
        }
        local recipeLbl = SubLabel("Recipe layout", Y)
        Y = Y - 22
        local recipeRadios = {}
        for i, m in ipairs(RECIPE_LAYOUTS) do
            local rb = CreateFrame("CheckButton", nil, optionsFrame, "UIRadioButtonTemplate")
            rb:SetSize(16, 16)
            if i == 1 then rb:SetPoint("TOPLEFT", P + 24, Y)
            else rb:SetPoint("LEFT", recipeRadios[i - 1].label, "RIGHT", 24, 0) end
            local lbl = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            lbl:SetPoint("LEFT", rb, "RIGHT", 8, 0)
            lbl:SetText(m.label)
            rb.recipeLayout, rb.label = m, lbl
            rb:SetScript("OnClick", function()
                AltStable.SetConfigValue("professionsTooltipLayout", m.id)
                refreshAll()
            end)
            rb:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(m.label, 1, 1, 1)
                GameTooltip:AddLine(m.help, nil, nil, nil, true)
                GameTooltip:Show()
            end)
            rb:SetScript("OnLeave", function() GameTooltip:Hide() end)
            recipeRadios[i] = rb
        end
        Y = Y - 22
        local bottom = Y

        -- The preview: a heading, the example character, and a small tooltip
        -- that takes AddLine / AddDoubleLine / Show like the game's, so the
        -- counts are drawn by the real code.
        local pv = CreateFrame("Frame", nil, optionsFrame)
        pv:SetSize(PV_W, 60)
        optFlow.skip[pv] = true      -- it places itself (Layout, below)
        local pvTitle = pv:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        pvTitle:SetPoint("TOPLEFT", 0, 0)
        pvTitle:SetText("Tooltip preview")
        local pvWho = pv:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        pvWho:SetPoint("TOPLEFT", 0, -18)
        pvWho:SetText("Jaina Proudmoore \194\183 Alliance \194\183 PvE")
        pvWho:SetTextColor(unpack(AltStable.C.TEXT_HELP))

        -- Two of them (#542): the item counts' example, and a recipe's under it.
        -- A tooltip grows to its widest line, as the game's does.
        local function MakeTip()
        local tip = CreateFrame("Frame", nil, pv, "BackdropTemplate")
        tip:SetWidth(TIP_W)
        tip:SetBackdrop({
            bgFile   = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        tip:SetBackdropColor(0.09, 0.09, 0.19, 0.95)
        tip:SetBackdropBorderColor(1, 1, 1, 1)
        tip.lines, tip.n = {}, 0
        local function TipRow(i)
            local row = tip.lines[i]
            if not row then
                row = {
                    left  = tip:CreateFontString(nil, "OVERLAY", "GameTooltipText"),
                    right = tip:CreateFontString(nil, "OVERLAY", "GameTooltipText"),
                }
                row.left:SetJustifyH("LEFT"); row.right:SetJustifyH("RIGHT")
                tip.lines[i] = row
            end
            return row
        end
        function tip:ClearLines()
            for _, row in ipairs(self.lines) do row.left:Hide(); row.right:Hide() end
            self.n = 0
        end
        function tip:AddLine(text, r, g, b, wrap, font)
            self.n = self.n + 1
            local row = TipRow(self.n)
            row.left:SetFontObject(font or "GameTooltipText")
            row.left:SetWidth(wrap and (TIP_W - 22) or 0)
            row.left:SetWordWrap(wrap and true or false)
            row.wrap = wrap and true or false
            row.left:SetText(text or "")
            row.left:SetTextColor(r or 1, g or 1, b or 1)
            row.left:Show(); row.right:Hide()
            row.double = false
        end
        function tip:AddDoubleLine(l, rt, lr, lg, lb, rr, rg, rb)
            self:AddLine(l, lr, lg, lb)
            local row = self.lines[self.n]
            row.right:SetText(rt or "")
            row.right:SetTextColor(rr or 1, rg or 1, rb or 1)
            row.right:Show()
            row.double = true
        end
        -- Lays the lines out and sizes the box. Not named Show: the recipe's
        -- tooltip is shown and hidden for real (SetShown), and a Show
        -- overridden in Lua would be what that reaches in the test stubs.
        -- Never wider than the page has room for (pv.maxW, set by Layout): a
        -- right-hand text that would not fit wraps in what is left (Codex
        -- review of #547: side by side ran past a narrow page's edge).
        function tip:Fit()
            -- TIP_W is the width it prefers, not a floor: below it on a page
            -- narrower than that (Codex follow-up review of #547).
            local cap = pv.maxW or math.huge
            local base = math.min(TIP_W, cap)
            local y, widest = -10, base
            for i = 1, self.n do
                local row = self.lines[i]
                row.left:ClearAllPoints(); row.right:ClearAllPoints()
                row.left:SetPoint("TOPLEFT", 11, y)
                if row.wrap then row.left:SetWidth(base - 22) end
                local h = row.left:GetStringHeight() or 0
                row.right:SetWidth(0); row.right:SetWordWrap(false)
                if row.double then
                    row.right:SetPoint("TOPRIGHT", -11, y)
                    local lw = tonumber(row.left:GetStringWidth()) or 0
                    local w = lw + (tonumber(row.right:GetStringWidth()) or 0) + 40
                    if w > cap then
                        row.right:SetWidth(math.max(40, cap - lw - 40))
                        row.right:SetWordWrap(true)
                        w = cap
                        h = math.max(h, row.right:GetStringHeight() or 0)
                    end
                    if w > widest then widest = w end
                end
                y = y - math.max(h, 12) - 2
            end
            self:SetWidth(widest)   -- never past the cap: it starts under it, and wide lines are capped
            self:SetHeight(-y + 8)
            if pv.Stack then pv.Stack() end
        end
        return tip
        end
        local tip = MakeTip()
        tip.Show = tip.Fit   -- AppendItemCountsFor calls tt:Show(), as on the game's tooltip
        tip:SetPoint("TOPLEFT", 0, -38)
        local rtip = MakeTip()
        rtip:SetPoint("TOPLEFT", tip, "BOTTOMLEFT", 0, -8)
        -- The preview's size: both tooltips, the recipe's only while shown.
        function pv.Stack()
            local h = 38 + tip:GetHeight()
            local w = math.max(math.min(PV_W, pv.maxW or PV_W), tip:GetWidth())
            if rtip:IsShown() then
                h = h + 8 + rtip:GetHeight()
                w = math.max(w, rtip:GetWidth())
            end
            pv:SetSize(w, h)
        end

        -- The example, fixed: three PvE characters from Warcraft lore (a PvP one
        -- too on the recipe, for the Ruleset box), Jaina
        -- the current one, so no player's names show in another's Options.
        local ME = "Preview-Jaina"
        local PV_DB = {
            [ME] = { guid = ME, name = "Jaina Proudmoore", class = "MAGE", faction = "Alliance",
                     realm = "Preview PvE" },
            ["Preview-Sylvanas"] = { guid = "Preview-Sylvanas", name = "Sylvanas Windrunner",
                                     class = "HUNTER", faction = "Horde", realm = "Preview PvE" },
            ["Preview-Cairne"] = { guid = "Preview-Cairne", name = "Cairne Bloodhoof", class = "WARRIOR",
                                   faction = "Horde", realm = "Preview PvE" },
            ["Preview-Thrall"] = { guid = "Preview-Thrall", name = "Thrall", class = "SHAMAN",
                                   faction = "Horde", realm = "Preview PvP" },   -- so the Ruleset box shows
        }
        local PV_HOLDERS = {
            { guid = ME, name = "Jaina Proudmoore", class = "MAGE", bags = 21 },
            { guid = "Preview-Sylvanas", name = "Sylvanas Windrunner", class = "HUNTER", bags = 20 },
            { guid = "Preview-Cairne", name = "Cairne Bloodhoof", class = "WARRIOR", bags = 19 },
        }
        local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
        local function RefreshPreview()
            tip:ClearLines()
            tip:AddLine("Ice Cold Milk", 1, 1, 1, false, "GameTooltipHeaderText")
            tip:AddLine("Use: Restores 437 mana over 21 sec. Must remain seated while drinking.", 0, 1, 0, true)
            tip:AddLine("Requires Level 5", 1, 1, 1)
            tip:AddLine("Sell Price: 6" .. COPPER, 1, 1, 1)
            if main:GetChecked() then
                AltStable.AppendItemCountsFor(tip, 60, PV_HOLDERS, ME, PV_DB)
            end
            tip:Show()
            -- A recipe (#542), from the same lore characters and two more.
            rtip:SetShown(recipes:GetChecked() and true or false)
            rtip:ClearLines()
            rtip:AddLine("Pattern: Mooncloth", 1, 1, 1, false, "GameTooltipHeaderText")
            rtip:AddLine("Requires Tailoring (250)", 1, 1, 1)
            local function Who(name, class) return AltStable.ClassColor(class) .. name .. "|r" end
            AltStable.AppendRecipeGroups(rtip, {
                { label = "Known by", names = { { guid = ME, name = Who("Jaina Proudmoore", "MAGE") } } },
                { label = "Meets skill", names = { { guid = "Preview-Sylvanas",
                    name = Who("Sylvanas Windrunner", "HUNTER"), detail = "265" } } },
                { label = "Skill too low", names = {
                    { guid = "Preview-Cairne", name = Who("Cairne Bloodhoof", "WARRIOR"), detail = "210, needs 250" },
                    { guid = "Preview-Thrall", name = Who("Thrall", "SHAMAN"), detail = "235, needs 250" } } },
            }, AltStable.RecipeTooltipLayout(), ME, PV_DB)
            rtip:Fit()
        end

        -- Where the preview goes: right of the controls when the page is wide
        -- enough, below them otherwise. The room below is reserved in the page
        -- flow (#151) and handed back when the preview sits on the right; on
        -- the right it only takes what it hangs below the controls.
        local RESERVE = 700
        local flow = optFlow.Mark(RESERVE, 1)
        Y = Y - RESERVE
        local function Layout()
            local w = page:GetWidth() or 0
            -- The most the preview may take: the page less its margins and the
            -- indent it has below the controls. Fitted again when that moves.
            local maxW = math.max(120, w - 2 * P - 22)
            if pv.maxW ~= maxW then
                pv.maxW = maxW
                tip:Fit(); rtip:Fit()
            end
            local pvW = math.max(PV_W, pv:GetWidth() or PV_W)
            local wide = w >= P + COL_W + 24 + pvW + P
            pv:ClearAllPoints()
            local need
            if wide then
                pv:SetPoint("TOPLEFT", page, "TOPLEFT", w - P - pvW, top)
                need = pv:GetHeight() - (top - bottom) + 10
            else
                pv:SetPoint("TOPLEFT", page, "TOPLEFT", P + 22, bottom - 12)
                need = pv:GetHeight() + 24
            end
            pv.wide = wide
            optFlow.Use(flow, math.floor(math.max(1, need)))
        end
        page:HookScript("OnSizeChanged", Layout)

        -- Every control from the settings: the main box gates its own, and
        -- One list leaves the match boxes unused (kept, greyed).
        refreshAll = function()
            local on = main:GetChecked() and true or false
            local scope = AltStable.TooltipScope()
            local ar, ag, ab = AltStable.GetAccentRGB()
            -- The layout and the match boxes are the recipe lines' too (#780).
            local either = on or (recipes:GetChecked() and true or false)
            layoutLbl:SetTextColor(unpack(either and AltStable.C.TEXT_NORM or AltStable.C.TEXT_DIM))
            for _, rb in ipairs(radios) do
                local chosen = rb.layout.id == scope
                rb:SetChecked(chosen)
                rb:SetEnabled(either)
                if not either then rb.label:SetTextColor(unpack(AltStable.C.TEXT_DIM))
                elseif chosen then rb.label:SetTextColor(ar, ag, ab)
                else rb.label:SetTextColor(unpack(AltStable.C.TEXT_NORM)) end
            end
            local order = AltStable.TooltipSort()
            sortLbl:SetTextColor(unpack(on and AltStable.C.TEXT_NORM or AltStable.C.TEXT_DIM))
            for _, rb in ipairs(sortRadios) do
                local chosen = rb.sort.id == order
                rb:SetChecked(chosen)
                rb:SetEnabled(on)
                if not on then rb.label:SetTextColor(unpack(AltStable.C.TEXT_DIM))
                elseif chosen then rb.label:SetTextColor(ar, ag, ab)
                else rb.label:SetTextColor(unpack(AltStable.C.TEXT_NORM)) end
            end
            -- The recipe layout (#542), with its own box.
            local recipeOn = recipes:GetChecked() and true or false
            local recipeLayout = AltStable.RecipeTooltipLayout()
            recipeLbl:SetTextColor(unpack(recipeOn and AltStable.C.TEXT_NORM or AltStable.C.TEXT_DIM))
            for _, rb in ipairs(recipeRadios) do
                local chosen = rb.recipeLayout.id == recipeLayout
                rb:SetChecked(chosen)
                rb:SetEnabled(recipeOn)
                if not recipeOn then rb.label:SetTextColor(unpack(AltStable.C.TEXT_DIM))
                elseif chosen then rb.label:SetTextColor(ar, ag, ab)
                else rb.label:SetTextColor(unpack(AltStable.C.TEXT_NORM)) end
            end
            local matchOn = either and scope ~= "all"
            matchLbl:SetTextColor(unpack(matchOn and AltStable.C.TEXT_NORM or AltStable.C.TEXT_DIM))
            for _, cb in ipairs({ faction, ruleset }) do
                cb:SetEnabled(matchOn)
                cb.label:SetTextColor(unpack(matchOn and AltStable.C.TEXT_NORM or AltStable.C.TEXT_DIM))
            end
            matchHelp:SetText(scope == "all"
                and "Not used by One list: every character is together."
                or "With both ticked, a character must match both. With neither, everyone is together.")
            matchHelp:SetTextColor(unpack(matchOn and AltStable.C.TEXT_HELP or AltStable.C.TEXT_DIM))
            RefreshIgnored()
            RefreshPreview()
            Layout()
        end
        refreshAll()
        optionsPanel.refreshers = optionsPanel.refreshers or {}
        optionsPanel.refreshers[#optionsPanel.refreshers + 1] = refreshAll
        AltStable.RegisterThemeCallback(refreshAll)
        AltStable._test.OptItemCounts = main
        AltStable._test.OptTooltipFilter = {
            main = main, radios = radios, sortRadios = sortRadios, faction = faction, ruleset = ruleset, matchHelp = matchHelp, who = pvWho,
            ignored = ignored, refresh = refreshAll, preview = pv, tip = tip, layout = Layout, page = page,
            recipes = recipes, recipeRadios = recipeRadios, rtip = rtip,
            rtipText = function()
                local out = {}
                for i = 1, rtip.n do
                    local row = rtip.lines[i]
                    out[#out + 1] = (row.left:GetText() or "") .. (row.double and ("|" .. (row.right:GetText() or "")) or "")
                end
                return table.concat(out, " / ")
            end,
            tipText = function()
                local out = {}
                for i = 1, tip.n do
                    local row = tip.lines[i]
                    out[#out + 1] = (row.left:GetText() or "") .. (row.double and ("|" .. (row.right:GetText() or "")) or "")
                end
                return table.concat(out, " / ")
            end,
        }
    end

    -- ── Mailbox (#312) ─────────────────────────────────────
    -- What AltStable tracks, not how tooltips look: its own heading. On unless
    -- switched off. Off, no mail is read, recorded, shown or synced.
    OptSection("MAILBOX")
    do
        local mail = MakeOptCheckRow("warbandMail",
            "Track mailbox items", Y,
            function(checked)
                AltStable.SetConfigValue("warbandMail", checked)
                if AltStable.RefreshSheet then AltStable.RefreshSheet() end
            end)
        mail:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Mailbox items", 1, 1, 1)
            GameTooltip:AddLine("Each character's mail is read when it opens a mailbox, so it is as recent as its last visit. "
                .. "Mail you send or return to your own characters counts as soon as it leaves.", nil, nil, nil, true)
            GameTooltip:AddLine("Off: no mail is read, shown or synced.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        mail:SetScript("OnLeave", function() GameTooltip:Hide() end)
        OptDesc(mail, "Include items held in each character's mailbox. Off: none is read, shown or synced.")
        AltStable._test.OptWarbandMail = mail
    end
    Y = Y - 44

    -- ── Gold history (#507) ────────────────────────────────
    -- On unless switched off. Off hides it in every gold tooltip; the history
    -- is still kept (GoldHistory.lua), so turning it on again loses nothing.
    OptSection("GOLD")
    do
        local gold = MakeOptCheckRow("goldHistory",
            "Show how your gold moves", Y)
        gold:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Gold history", 1, 1, 1)
            GameTooltip:AddLine("The gold tooltip, on your bags' money, the sheet's gold total and the data source, "
                .. "adds the change this session, today and this week, and a chart of the last 30 days "
                .. "(the last year with Shift held).", nil, nil, nil, true)
            GameTooltip:AddLine("Off: hidden. AltStable still keeps the history, so turning it back on loses nothing.",
                nil, nil, nil, true)
            GameTooltip:Show()
        end)
        gold:SetScript("OnLeave", function() GameTooltip:Hide() end)
        OptDesc(gold, "This session, today, this week and a chart, in the gold tooltip.")
        AltStable._test.OptGoldHistory = gold
    end
    Y = Y - 44

    -- This ruleset's gold only (#600): gold can't move between rulesets, so a
    -- sum across PvE and PvP isn't gold you can spend. Off by default; the
    -- sheet's footer stays account-wide (Core.lua, AltStable.GoldScope).
    do
        local scope = MakeOptCheckRow("goldRulesetOnly", "Count only this ruleset's gold", Y,
            function(checked)
                AltStable.SetConfigValue("goldRulesetOnly", checked)
                -- The data source repaints on the sheet's refresh notification.
                if AltStable.RefreshSheet then AltStable.RefreshSheet() end
            end,
            function() return type(AltStableConfig) == "table" and AltStableConfig.goldRulesetOnly == true end)
        scope:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("This ruleset's gold", 1, 1, 1)
            GameTooltip:AddLine("Gold can't be mailed between rulesets. On: the data source's gold and the gold "
                .. "tooltip (its total, changes and chart) count only the characters on the ruleset of the one "
                .. "you're playing (PvE, PvP, ...), with the others' gold on one line under them.",
                nil, nil, nil, true)
            GameTooltip:AddLine("The sheet's footer still counts every character.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        scope:SetScript("OnLeave", function() GameTooltip:Hide() end)
        OptDesc(scope, "For the data source and the gold tooltip. Off: every character, as the footer.")
        AltStable._test.OptGoldRulesetOnly = scope
    end
    Y = Y - 44

    -- What the data source's tooltip adds to the gold (Broker.lua, #766).
    OptSection("BROKER TOOLTIP")
    do
        local rested = MakeOptCheckRow("brokerRested", "Show rested XP in the broker tooltip", Y, nil,
            function() return type(AltStableConfig) == "table" and AltStableConfig.brokerRested == true end)
        OptDesc(rested, "Each character below the level cap, the most rested first, under the gold. For Titan Panel "
            .. "and other broker displays, and the minimap's addon menu.")
        AltStable._test.OptBrokerRested = rested
    end
    Y = Y - 56

    -- ── Tabs on the game's windows (#446, #445, #442) ──────
    -- A side tab on the bank, the character, profession and Legacy windows
    -- that slides the sheet out beside it (Drawers.lua). Each on unless
    -- switched off, applied at once.
    OptSection("GAME WINDOWS")
    do
        local rows = {}
        for _, r in ipairs({
            { key = "bank", setting = "drawerBank", label = "Warband tab at the bank",
              desc = "A tab under the bank's pages that slides the Warband tab out beside it. Off: no tab and no drawer." },
            { key = "character", setting = "drawerCharacter", label = "Account Summary tab on the character window",
              desc = "A tab under the character window's tabs that slides the Account Summary out beside it. Off: no tab and no drawer." },
            { key = "profession", setting = "drawerProfession", label = "Skills tab on the profession window",
              desc = "A tab under the profession window's tabs that slides the Skills tab out beside it. Off: no tab and no drawer." },
            { key = "legacy", setting = "drawerLegacy", label = "Legacy Challenges tab on the Legacy window",
              desc = "A tab under the Legacy window's tabs that slides the Legacy Challenges tab out beside it. Off: no tab and no drawer." },
        }) do
            local cb = MakeOptCheckRow(r.setting, r.label, Y, function(checked)
                AltStable.SetConfigValue(r.setting, checked)
                if AltStable.Drawers then AltStable.Drawers.Apply(r.key) end
            end)
            OptDesc(cb, r.desc)
            rows[r.key] = cb
            Y = Y - 44
        end
        AltStable._test.OptDrawerTabs = rows
    end

    -- ── What's new (#511) ──────────────────────────────────
    -- The window after an update (WhatsNew.lua): on unless switched off, the
    -- same setting as its "Don't show this again". The button opens it.
    OptSection("WHAT'S NEW")
    do
        local news = MakeOptCheckRow("whatsNew", "Show what's new after an update", Y,
            function(checked)
                if AltStable.WhatsNew then AltStable.WhatsNew.SetEnabled(checked) end
            end)
        OptDesc(news, "A window with the release notes, once, the first time you log in after updating.")
        local open = AltStable.MakeButton(optionsFrame, 120, 22, "What's new")
        open:SetPoint("TOPRIGHT", -P, Y + 4)
        open:SetScript("OnClick", function() if AltStable.WhatsNew then AltStable.WhatsNew.Open() end end)
        AltStable._test.OptWhatsNew, AltStable._test.OptWhatsNewOpen = news, open
    end
    Y = Y - 44

    -- ── Accounts & sync page ──────────────────────────────
    OptPage("sync")

    -- Account number row
    do -- (scoped: the builder is at Lua 5.1's 200 locals)
        local optAcctLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        optAcctLabel:SetPoint("TOPLEFT", P, Y)
        optAcctLabel:SetText("Account #")
        optAcctLabel:SetTextColor(unpack(AltStable.C.TEXT_NORM))
    end

    local optAcctBox = CreateFrame("EditBox", "AltStableOptAcctBox", optionsFrame, "InputBoxTemplate")
    optAcctBox:SetSize(60, 22)
    optAcctBox:SetPoint("TOPLEFT", P + 80, Y + 4)
    optAcctBox:SetAutoFocus(false)
    optAcctBox:SetNumeric(true)
    optAcctBox:SetMaxLetters(3)
    -- Enter commits. Losing focus ALSO commits, because Enter-only is how a
    -- typed value gets silently discarded by clicking somewhere else - which
    -- looks exactly like the setting failing to persist, and this one was
    -- already suspected of that.
    --
    -- But blurring an EMPTY or unparseable box reverts rather than clears. The
    -- box selects all of its text when focused, so backspace-then-click-away is
    -- an ordinary thing to do, and it must not wipe a configured account
    -- number - the more so because accountNumber is a sync-scope key, so
    -- clearing it forces a full re-send to every peer. Clearing is explicit:
    -- /alts account clear.
    local function ShowStoredAccount()
        optAcctBox:SetText(tostring(AltStable.GetAccountNumber() or ""))
    end

    local function CommitAccountNumber(text, fromEnter)
        local typed = tostring(text or ""):match("^%s*(.-)%s*$")
        if typed == "" then
            if fromEnter then
                local _, msg = AltStable.SetAccountNumber("clear")
                AltStable.Print(msg)
            end
            ShowStoredAccount()
            return false
        end

        local ok, msg = AltStable.SetAccountNumber(typed)
        if ok or fromEnter then AltStable.Print(msg) end
        ShowStoredAccount()
        return ok
    end

    AltStable._test = AltStable._test or {}
    AltStable._test.CommitAccountNumber = CommitAccountNumber
    AltStable._test.AccountBox = optAcctBox
    -- So a change made anywhere else (the slash command) does not leave a stale
    -- number in the box, which blurring would then commit back over it.
    AltStable._test.ShowStoredAccount = ShowStoredAccount
    AltStable.RefreshAccountBox = ShowStoredAccount

    optAcctBox:SetScript("OnEnterPressed", function(self)
        CommitAccountNumber(self:GetText(), true)
        self:ClearFocus()
    end)
    optAcctBox:SetScript("OnEditFocusLost", function(self)
        CommitAccountNumber(self:GetText(), false)
        -- InputBoxTemplate's own OnEditFocusLost clears the selection made when
        -- the box was focused; overriding it means doing that here.
        self:HighlightText(0, 0)
    end)
    optAcctBox:SetScript("OnEscapePressed", function(self)
        ShowStoredAccount()
        self:ClearFocus()
    end)

    local optAcctHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optAcctHint:SetPoint("LEFT", optAcctBox, "RIGHT", 12, 0)
    optAcctHint:SetPoint("RIGHT", OptRail(Y + 4, 22), "RIGHT", 0, 0)
    optAcctHint:SetJustifyH("LEFT")
    optAcctHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optAcctHint:SetText("Tags this client's data on next scan/sync.")
    Y = Y - 30

    local optSendAllCheck = MakeOptCheckRow("sendAllAccounts",
        "Share all known accounts", Y, nil,
        function() return AltStableConfig and AltStableConfig.sendAllAccounts == true end)
    OptDesc(optSendAllCheck, "When disabled: only this account's characters are shared.")
    Y = Y - 38

    -- #58: your own other accounts, found and synced through Battle.net -
    -- any ruleset, any faction, nothing to type. Off clears what was found.
    local optBnetCheck = MakeOptCheckRow("bnetSync",
        "Sync with your other accounts through Battle.net", Y,
        function(checked)
            AltStable.SetConfigValue("bnetSync", checked)
            if AltStable.RescanOwnAccounts then AltStable.RescanOwnAccounts() end
        end)
    OptDesc(optBnetCheck, "Any ruleset, any faction; nothing to type.")
    Y = Y - 38

    -- Settings and the forgotten list, to and from your own other accounts.
    -- Off unless asked for: each account keeps its own look until then. They
    -- go only to your own accounts over Battle.net (Core.lua, OwnBNetPeer),
    -- so the box sits under the Battle.net one.
    local optSyncSettingsCheck = MakeOptCheckRow("syncSettings",
        "Sync settings and forgotten characters", Y, nil,
        function() return AltStableConfig and AltStableConfig.syncSettings == true end, 22)
    OptDesc(optSyncSettingsCheck, "Tick it on each account. Appearance, toasts and mail, the sheet "
        .. "options, hidden and favourite characters: the latest change wins.")
    OptDependsOn(optSyncSettingsCheck, optBnetCheck)
    AltStable._test.OptSyncSettings, AltStable._test.OptBnet = optSyncSettingsCheck, optBnetCheck
    -- Room for three lines: two at the usual width, three when the window is
    -- squeezed to fit a narrow screen.
    Y = Y - 58

    -- Live sync (#603): your accounts online at once stay in step during play.
    -- Off unless chosen, and only with Battle.net sync (owner, 2026-12-02).
    -- In a block: this builder is at Lua 5.1's 200 locals.
    do
        local live = MakeOptCheckRow("liveSync",
            "Keep your online accounts in step during play", Y, nil,
            function() return AltStableConfig and AltStableConfig.liveSync == true end, 22)
        OptDesc(live, "Tick it on each account. A change on one (gold, a level, bags) "
            .. "reaches the other within a minute or two, not at its next login.")
        OptDependsOn(live, optBnetCheck)
        AltStable._test.OptLiveSync = live
        Y = Y - 44

        -- The sync's routine lines in chat (#603), off unless chosen; always
        -- kept for /alts synclog.
        local chat = MakeOptCheckRow("syncChat",
            "Show sync activity in chat", Y, nil,
            function() return AltStableConfig and AltStableConfig.syncChat == true end)
        OptDesc(chat, "Requests, replies and accounts found. Questions for you always show; "
            .. "/alts synclog lists the rest.")
        AltStable._test.OptSyncChat = chat
        Y = Y - 44
    end


    -- ── Whitelist (sync peers) ────────────────────────────
    OptSection("SYNC PEERS", 18)

    local optWlHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optWlHint:SetPoint("TOPLEFT", P, Y)
    optWlHint:SetPoint("TOPRIGHT", -P, Y)
    optWlHint:SetJustifyH("LEFT"); optWlHint:SetWordWrap(true)
    optWlHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optWlHint:SetText("Whisper sync targets. Add character names (with realm if needed: Name-Realm).")
    Y = Y - 24

    -- Add box + button
    local optWlAddBox = CreateFrame("EditBox", "AltStableOptWlAddBox", optionsFrame, "InputBoxTemplate")
    optWlAddBox:SetSize(180, 22)
    optWlAddBox:SetPoint("TOPLEFT", P + 4, Y + 4)
    optWlAddBox:SetAutoFocus(false)
    optWlAddBox:SetMaxLetters(48)

    local optWlAddBtn = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
    optWlAddBtn:SetSize(60, 22)
    optWlAddBtn:SetPoint("LEFT", optWlAddBox, "RIGHT", 8, 0)
    AltStable.ApplyBackdrop(optWlAddBtn, 0.12, 0.12, 0.12, 1)
    local optWlAddLbl = optWlAddBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    optWlAddLbl:SetAllPoints(); optWlAddLbl:SetJustifyH("CENTER"); optWlAddLbl:SetText("Add")

    -- List rows (compact). We render one row per slot up to LIST_VISIBLE; a
    -- name list this small almost never needs scrolling.
    local OPT_WL_ROWS = 5
    local optWlRows = {}
    Y = Y - 30
    for i = 1, OPT_WL_ROWS do
        local row = CreateFrame("Frame", nil, optionsFrame)
        row:SetSize(360, 18)
        row:SetPoint("TOPLEFT", P + 4, Y - (i - 1) * 18)

        local lbl = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        lbl:SetPoint("LEFT", 0, 0); lbl:SetJustifyH("LEFT")
        lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
        row.label = lbl

        local rm = CreateFrame("Button", nil, row, "BackdropTemplate")
        rm:SetSize(18, 16)
        rm:SetPoint("LEFT", lbl, "RIGHT", 8, 0)
        AltStable.ApplyBackdrop(rm, 0.18, 0.05, 0.05, 1)
        local rmLbl = rm:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rmLbl:SetAllPoints(); rmLbl:SetJustifyH("CENTER"); rmLbl:SetText("|cffdddddd×|r")
        row.removeBtn = rm
        row:Hide()
        optWlRows[i] = row
    end
    local optWlNone = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optWlNone:SetPoint("TOPLEFT", P + 4, Y)
    optWlNone:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optWlNone:SetText("No sync peers yet.")
    AltStable._test.OptWlNone = optWlNone
    Y = Y - (OPT_WL_ROWS * 18) - 6
    local optWlFlow = optFlow.Mark(OPT_WL_ROWS, 18)
    -- Past the reserve, say so: a list sized to its content otherwise looks
    -- complete. On the last row's own line, so it takes no extra room.
    local optWlMore = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optWlMore:SetPoint("LEFT", optWlRows[OPT_WL_ROWS].removeBtn, "RIGHT", 12, 0)
    optWlMore:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    AltStable._test.OptWlMore = optWlMore

    local function OptRefreshWhitelist()
        AltStableConfig = AltStableConfig or {}
        AltStableConfig.whitelist = AltStableConfig.whitelist or {}
        local wl = AltStableConfig.whitelist
        if #wl == 0 then optWlNone:Show() else optWlNone:Hide() end
        optFlow.Use(optWlFlow, #wl)
        optWlMore:SetText(#wl > OPT_WL_ROWS
            and ("+" .. (#wl - OPT_WL_ROWS) .. " more - |cffffff00/alts whitelist|r") or "")
        for i, row in ipairs(optWlRows) do
            local name = wl[i]
            if name then
                row.label:SetText(name)
                row.removeBtn:SetScript("OnClick", function()
                    if AltStable.RemoveFromWhitelist then
                        AltStable.RemoveFromWhitelist(name)
                        OptRefreshWhitelist()
                    end
                end)
                row:Show()
            else
                row:Hide()
            end
        end
    end

    -- `/alts whitelist` changes the list too, with Options possibly open.
    AltStable.RefreshOptionsWhitelist = function()
        if optionsPanel:IsVisible() then OptRefreshWhitelist() end
    end

    optWlAddBtn:SetScript("OnClick", function()
        local name = (optWlAddBox:GetText() or ""):match("^%s*(.-)%s*$")
        if name and name ~= "" and AltStable.AddToWhitelist then
            if AltStable.AddToWhitelist(name) then
                optWlAddBox:SetText("")
                OptRefreshWhitelist()
            end
        end
    end)
    optWlAddBox:SetScript("OnEnterPressed", function() optWlAddBtn:Click() end)

    -- ── Who may sync with you (#61) ───────────────────────
    -- Everyone who has asked and not been answered, and every stored answer.
    -- The whitelist above is who WE ask; this is who may ask US, and the two
    -- are separate on purpose.
    OptSection("REQUESTS AND ANSWERS", 18)

    local optAuthHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optAuthHint:SetPoint("TOPLEFT", P, Y)
    optAuthHint:SetPoint("TOPRIGHT", -P, Y)
    optAuthHint:SetJustifyH("LEFT"); optAuthHint:SetWordWrap(true)
    optAuthHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optAuthHint:SetText("Who may sync with you. Forget goes back to the whitelist, or to asking. "
        .. "Allowing someone does not add them to the list above.")
    Y = Y - 30

    local function OptAuthButton(parent, anchor, dx)
        local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
        b:SetSize(52, 16)
        b:SetPoint("LEFT", anchor, "RIGHT", dx, 0)
        AltStable.ApplyBackdrop(b, 0.12, 0.12, 0.12, 1)
        local l = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        l:SetAllPoints(); l:SetJustifyH("CENTER")
        b.label = l
        return b
    end

    local OPT_AUTH_ROWS = 6
    local optAuthRows = {}
    for i = 1, OPT_AUTH_ROWS do
        local row = CreateFrame("Frame", nil, optionsFrame)
        row:SetSize(360, 18)
        row:SetPoint("TOPLEFT", P + 4, Y - (i - 1) * 18)
        local lbl = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        lbl:SetPoint("LEFT", 0, 0); lbl:SetWidth(200); lbl:SetJustifyH("LEFT")
        lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
        row.label = lbl
        row.first = OptAuthButton(row, lbl, 8)
        row.second = OptAuthButton(row, row.first, 4)
        row:Hide()
        optAuthRows[i] = row
    end
    local optAuthNone = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optAuthNone:SetPoint("TOPLEFT", P + 4, Y)
    optAuthNone:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optAuthNone:SetText("No requests or answers yet.")
    AltStable._test.OptAuthNone = optAuthNone
    Y = Y - (OPT_AUTH_ROWS * 18)
    local optAuthFlow = optFlow.Mark(OPT_AUTH_ROWS, 18)
    local optAuthMore = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optAuthMore:SetPoint("TOPLEFT", P + 4, Y)
    optAuthMore:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    Y = Y - 20

    local AUTH_STATE = {
        waiting = "|cffffff00waiting|r",
        [AltStable.AUTH_AUTO] = "|cff88ff88allowed|r",
        [AltStable.AUTH_NEVER] = "|cffff8888never|r",
    }
    -- What each state's two buttons do: the first changes the answer, the
    -- second takes it back. A waiting request has nothing to take back, so it
    -- gets Allow and Never.
    local AUTH_ACTIONS = {
        waiting = { { "Allow", "AllowSyncPeer" }, { "Never", "DenySyncPeer" } },
        [AltStable.AUTH_AUTO] = { { "Never", "DenySyncPeer" }, { "Forget", "ForgetSyncPeer" } },
        [AltStable.AUTH_NEVER] = { { "Allow", "AllowSyncPeer" }, { "Forget", "ForgetSyncPeer" } },
    }

    -- Answers first, then who is waiting; one row per peer.
    local function OptSyncAuthEntries()
        local out, seen = {}, {}
        for _, e in ipairs(AltStable.SyncAuthList and AltStable.SyncAuthList() or {}) do
            if AUTH_ACTIONS[e.mode] and not seen[e.name] then
                seen[e.name] = true
                out[#out + 1] = { name = e.name, state = e.mode }
            end
        end
        for _, e in ipairs(AltStable.PendingSyncRequests and AltStable.PendingSyncRequests() or {}) do
            local key = e.key or (AltStable.PeerKey and AltStable.PeerKey(e.name)) or e.name
            if not seen[key] then
                seen[key] = true
                out[#out + 1] = { name = e.name, state = "waiting" }
            end
        end
        return out
    end

    local function OptRefreshSyncAuth()
        local entries = OptSyncAuthEntries()
        if #entries == 0 then optAuthNone:Show() else optAuthNone:Hide() end
        optFlow.Use(optAuthFlow, #entries)
        for i, row in ipairs(optAuthRows) do
            local e = entries[i]
            if e then
                row.label:SetText(e.name .. "  " .. AUTH_STATE[e.state])
                local actions = AUTH_ACTIONS[e.state]
                for n, btn in ipairs({ row.first, row.second }) do
                    local caption, fnName = actions[n][1], actions[n][2]
                    btn.label:SetText(caption)
                    -- Core redraws this list afterwards, through OnSyncAuthChanged.
                    btn:SetScript("OnClick", function() AltStable[fnName](e.name) end)
                end
                row:Show()
            else
                -- Emptied as well as hidden: the label is what a test reads.
                row.label:SetText("")
                row:Hide()
            end
        end
        local extra = #entries - OPT_AUTH_ROWS
        optAuthMore:SetText(extra > 0
            and ("+" .. extra .. " more - |cffffff00/alts auth|r") or "")
    end
    AltStable.RefreshSyncAnswers = function()
        if optionsPanel:IsVisible() then OptRefreshSyncAuth() end
    end
    AltStable._test.SyncAuthRows = optAuthRows

    -- ── Notifications page ────────────────────────────────
    OptPage("notifications")
    OptSection("TOASTS", 22)

    local optToastsCheck = MakeOptCheckRow("toastsEnabled",
        "Show profession toasts", Y)
    AltStable._test.OptToasts = optToastsCheck
    Y = Y - 22

    -- The professions with a cooldown AltStable tracks: Mooncloth, the
    -- transmutes, and the Salt Shaker (#460). One without a box here still
    -- toasts (unset is on), so a new one needs its box.
    local PROFESSION_KEYS = { "Alchemy", "Leatherworking", "Tailoring" }
    local optProfChecks = {}
    for _, profKey in ipairs(PROFESSION_KEYS) do
        local cb = CreateFrame("CheckButton", nil, optionsFrame, "UICheckButtonTemplate")
        cb:SetSize(16, 16)
        cb:SetPoint("TOPLEFT", P + 18, Y + 2)
        cb:SetScript("OnClick", function(self)
            -- A copy, through the write path: the settings sync stamps it there.
            local copy = {}
            for k, v in pairs((AltStableConfig or {}).toastProfessions or {}) do copy[k] = v end
            copy[profKey] = self:GetChecked() and true or false
            AltStable.SetConfigValue("toastProfessions", copy)
        end)
        local lbl = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        lbl:SetText(profKey)
        lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
        cb.label = lbl
        OptDependsOn(cb, optToastsCheck)
        optProfChecks[profKey] = cb
        Y = Y - 18
    end
    AltStable._test.OptProfChecks = optProfChecks

    -- The toast's size, and a reminder before a cooldown is ready (#759).
    do -- (scoped: the builder is at Lua 5.1's 200 locals)
        Y = Y - 8
        local function ToastSlider(label, low, high, step, ticks, key, get, text)
            local lbl = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            lbl:SetPoint("TOPLEFT", P + 18, Y - 6)
            lbl:SetText(label)
            lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
            local s = CreateFrame("Slider", nil, optionsFrame, "OptionsSliderTemplate")
            s:SetPoint("TOPLEFT", P + 120, Y - 2)
            s:SetWidth(220); s:SetHeight(16)
            s:SetMinMaxValues(low, high)
            s:SetValueStep(step)
            if s.Low then s.Low:SetText(ticks[1]) end
            if s.High then s.High:SetText(ticks[2]) end
            local value = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            value:SetPoint("LEFT", s, "RIGHT", 12, 0)
            value:SetTextColor(unpack(AltStable.C.TEXT_DIM))
            s.label, s.value = lbl, value
            local updating = false
            local function ShowSaved()
                updating = true
                s:SetValue(get())
                updating = false
                value:SetText(text(get()))
            end
            s:SetScript("OnValueChanged", function(_, v)
                if updating then return end
                v = math.max(low, math.min(high, math.floor(v / step + 0.5) * step))
                -- A drag fires this on every pixel: only when the step changes.
                if v == get() then return end
                AltStable.SetConfigValue(key[1], v / key[2])
                value:SetText(text(v))
                if key[1] == "toastScale" then AltStable.ShowToastSample() end
            end)
            optionsPanel.refreshers = optionsPanel.refreshers or {}
            optionsPanel.refreshers[#optionsPanel.refreshers + 1] = ShowSaved
            s.parentRow, s.labelColor = optToastsCheck, AltStable.C.TEXT_NORM
            optionsPanel.dependents[#optionsPanel.dependents + 1] = s
            Y = Y - 40
            return s
        end
        local size = ToastSlider("Toast size", 70, 150, 5, { "70%", "150%" }, { "toastScale", 100 },
            function() return math.floor((tonumber(AltStableConfig.toastScale) or 1) * 100 + 0.5) end,
            function(v) return v .. "%" end)
        local remind = ToastSlider("Remind me", 0, 60, 5, { "Off", "60 min" }, { "toastRemindMinutes", 1 },
            function() return tonumber(AltStableConfig.toastRemindMinutes) or 0 end,
            function(v) return v > 0 and v .. " min before" or "Off" end)

        local sample = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
        sample:SetSize(110, 20)
        sample:SetPoint("TOPLEFT", P + 18, Y)
        AltStable.ApplyBackdrop(sample, 0.12, 0.12, 0.12, 1)
        sample.label = sample:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        sample.label:SetAllPoints(); sample.label:SetJustifyH("CENTER")
        sample.label:SetText("Show a sample")
        sample:SetScript("OnClick", function() AltStable.ShowToastSample() end)
        Y = Y - 26

        local hint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        hint:SetPoint("TOPLEFT", P + 18, Y)
        hint:SetPoint("TOPRIGHT", -P, Y)
        hint:SetJustifyH("LEFT"); hint:SetWordWrap(true)
        hint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
        hint:SetText("Alt+drag the toast to move it, Alt+right-click it to put it back above the chat. "
            .. "The new-portrait toast shares its place.")
        Y = Y - 30
        AltStable._test.OptToastExtras = { size = size, remind = remind, sample = sample }
    end

    Y = Y - 12

    -- ── Mail section ──────────────────────────────────────
    OptSection("MAIL", 22)

    local optMailAlertsCheck = MakeOptCheckRow("mailAlertsEnabled",
        "Warn at login about mail expiring soon", Y)
    Y = Y - 22

    Y = Y - 12

    -- ── Characters page: hidden and old characters ────────
    OptPage("characters")
    Y = Y - 8
    OptSection("HIDDEN CHARACTERS", 18)

    local optHideHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optHideHint:SetPoint("TOPLEFT", P, Y)
    optHideHint:SetPoint("TOPRIGHT", -P, Y)
    optHideHint:SetJustifyH("LEFT"); optHideHint:SetWordWrap(true)
    optHideHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optHideHint:SetText("Right-click a name on the sheet to hide it. Hidden characters keep "
        .. "syncing; they are only left out of the grid and the totals.")
    Y = Y - 32

    -- Same compact row list as the sync peers above. This one is per account
    -- and not synced, so it stays short in practice.
    local OPT_HIDDEN_ROWS = 6
    local optHiddenRows = {}
    for i = 1, OPT_HIDDEN_ROWS do
        local row = CreateFrame("Frame", nil, optionsFrame)
        row:SetSize(360, 18)
        row:SetPoint("TOPLEFT", P + 4, Y - (i - 1) * 18)

        local lbl = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        lbl:SetPoint("LEFT", 0, 0); lbl:SetJustifyH("LEFT")
        lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
        row.label = lbl

        local show = CreateFrame("Button", nil, row, "BackdropTemplate")
        show:SetSize(48, 16)
        show:SetPoint("LEFT", lbl, "RIGHT", 8, 0)
        AltStable.ApplyBackdrop(show, 0.12, 0.12, 0.12, 1)
        local showLbl = show:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        showLbl:SetAllPoints(); showLbl:SetJustifyH("CENTER"); showLbl:SetText("|cffddddddShow|r")
        row.showBtn = show
        row:Hide()
        optHiddenRows[i] = row
    end

    local optHiddenNote = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optHiddenNote:SetPoint("TOPLEFT", optHiddenRows[1], "TOPLEFT", 0, 0)
    optHiddenNote:SetJustifyH("LEFT")
    -- Anchored to the list's own rows, which move with the lists above it;
    -- re-anchored on every refresh, so the flow leaves it alone.
    optFlow.skip[optHiddenNote] = true
    optHiddenNote:SetTextColor(unpack(AltStable.C.TEXT_HELP))

    Y = Y - (OPT_HIDDEN_ROWS * 18) - 6
    local optHiddenFlow = optFlow.Mark(OPT_HIDDEN_ROWS, 18)

    local function OptRefreshHidden()
        local list = AltStable.HiddenCharacterList and AltStable.HiddenCharacterList() or {}
        optFlow.Use(optHiddenFlow, #list)
        for i, row in ipairs(optHiddenRows) do
            local entry = list[i]
            if entry then
                local label = AltStable.ClassColor(entry.class) .. entry.name .. "|r"
                if entry.realm and entry.realm ~= "" then
                    label = label .. "  |cff808080" .. entry.realm .. "|r"
                end
                row.label:SetText(label)
                row.showBtn:SetScript("OnClick", function()
                    AltStable.ShowCharacter(entry.guid)
                end)
                row:Show()
            else
                row.label:SetText("")
                row:Hide()
            end
        end
        -- ClearAllPoints first: SetPoint ADDS an anchor, so re-anchoring a
        -- frame that already has one leaves it pinned to both.
        optHiddenNote:ClearAllPoints()
        -- Overflow rather than a scroll frame: six rows cover every case seen,
        -- and the note says plainly what is not on screen instead of pretending
        -- the list is complete.
        if #list == 0 then
            optHiddenNote:SetText("Nothing is hidden.")
            optHiddenNote:SetPoint("TOPLEFT", optHiddenRows[1], "TOPLEFT", 0, 0)
            optHiddenNote:Show()
        elseif #list > OPT_HIDDEN_ROWS then
            optHiddenNote:SetText(("... and %d more (unhide one to see the next)")
                :format(#list - OPT_HIDDEN_ROWS))
            optHiddenNote:SetPoint("TOPLEFT", optHiddenRows[OPT_HIDDEN_ROWS], "BOTTOMLEFT", 0, 0)
            optHiddenNote:Show()
        else
            -- Cleared, not just hidden: the same stale-text trap as the row
            -- labels above, and the note is read back in tests.
            optHiddenNote:SetText("")
            optHiddenNote:Hide()
        end
    end
    -- So HideCharacter/ShowCharacter can repaint this list without the sheet
    -- knowing how it is built.
    AltStable.RefreshOptionsHiddenList = OptRefreshHidden

    -- Test seam: the row labels that carry text, and the note under them. A
    -- stubbed frame answers IsShown() truthily whatever it was told, so the
    -- emptied label is what "this row is not in use" looks like from a test.
    AltStable._test = AltStable._test or {}
    AltStable._test.OptionsHiddenList = function()
        local names = {}
        for _, row in ipairs(optHiddenRows) do
            local t = row.label:GetText()
            if t and t ~= "" then names[#names + 1] = t end
        end
        return names, optHiddenNote:GetText()
    end

    -- ── Old characters (#259) ─────────────────────────────
    -- Forget, for everyone not played in N days at once: deleted characters,
    -- and the record a transfer leaves under its old GUID, which otherwise
    -- count in the totals for good. Each one listed is ticked; untick to keep.
    -- Only the rows on screen are ever forgotten - a tick nobody could see is
    -- not a choice anybody made - so past the reserve the list pages, eight
    -- at a time, and an untick holds on every page.
    OptSection("OLD CHARACTERS", 18)

    local optStaleHint = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optStaleHint:SetPoint("TOPLEFT", P, Y)
    optStaleHint:SetPoint("TOPRIGHT", -P, Y)
    optStaleHint:SetJustifyH("LEFT"); optStaleHint:SetWordWrap(true)
    optStaleHint:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    optStaleHint:SetText("Nobody has played these in that long: deleted, or left behind by a "
        .. "transfer. Untick any to keep. One played again comes back on its own.")
    Y = Y - 32

    local optStaleLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    optStaleLabel:SetPoint("TOPLEFT", P, Y)
    optStaleLabel:SetText("Not played in")
    optStaleLabel:SetTextColor(unpack(AltStable.C.TEXT_NORM))

    local optStaleBox = CreateFrame("EditBox", "AltStableOptStaleBox", optionsFrame, "InputBoxTemplate")
    optStaleBox:SetSize(44, 22)
    optStaleBox:SetPoint("LEFT", optStaleLabel, "RIGHT", 10, 0)
    optStaleBox:SetAutoFocus(false)
    optStaleBox:SetNumeric(true)
    optStaleBox:SetMaxLetters(4)

    local optStaleUnit = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    optStaleUnit:SetPoint("LEFT", optStaleBox, "RIGHT", 6, 0)
    optStaleUnit:SetText("days")
    optStaleUnit:SetTextColor(unpack(AltStable.C.TEXT_NORM))
    Y = Y - 28

    local OPT_STALE_ROWS = 8
    local optStaleRows = {}
    local staleKept = {}       -- guid -> true: unticked, for this session
    local staleShown = {}      -- the entries on the rows now
    -- Where the rows start in the list. Paged, so a run of kept characters at
    -- the top can never wall off the ones below them (Codex, #260).
    local staleOffset = 0
    for i = 1, OPT_STALE_ROWS do
        local row = CreateFrame("Frame", nil, optionsFrame)
        row:SetSize(520, 18)
        row:SetPoint("TOPLEFT", P + 2, Y - (i - 1) * 18)
        local cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
        cb:SetSize(16, 16)
        cb:SetPoint("LEFT", 0, 0)
        row.check = cb
        local lbl = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        lbl:SetPoint("LEFT", cb, "RIGHT", 4, 0); lbl:SetJustifyH("LEFT")
        lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
        row.label = lbl
        row:Hide()
        optStaleRows[i] = row
    end
    local optStaleNone = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optStaleNone:SetPoint("TOPLEFT", P + 4, Y)
    optStaleNone:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    Y = Y - (OPT_STALE_ROWS * 18) - 6
    local optStaleFlow = optFlow.Mark(OPT_STALE_ROWS, 18)

    local optStaleForget = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
    optStaleForget:SetSize(120, 20)
    optStaleForget:SetPoint("TOPLEFT", P + 4, Y)
    AltStable.ApplyBackdrop(optStaleForget, 0.18, 0.05, 0.05, 1)
    local optStaleForgetLbl = optStaleForget:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    optStaleForgetLbl:SetAllPoints(); optStaleForgetLbl:SetJustifyH("CENTER")

    -- Next eight, and from the last page back to the first.
    local optStalePage = CreateFrame("Button", nil, optionsFrame, "BackdropTemplate")
    optStalePage:SetSize(60, 20)
    optStalePage:SetPoint("LEFT", optStaleForget, "RIGHT", 8, 0)
    AltStable.ApplyBackdrop(optStalePage, 0.12, 0.12, 0.12, 1)
    local optStalePageLbl = optStalePage:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    optStalePageLbl:SetAllPoints(); optStalePageLbl:SetJustifyH("CENTER")

    local optStaleMore = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    optStaleMore:SetPoint("LEFT", optStalePage, "RIGHT", 12, 0)
    optStaleMore:SetTextColor(unpack(AltStable.C.TEXT_HELP))
    Y = Y - 30

    local function StaleSelected()
        local out = {}
        for _, e in ipairs(staleShown) do
            if not staleKept[e.guid] then out[#out + 1] = e end
        end
        return out
    end

    local function OptRefreshStale()
        local days = AltStable.GetStaleDays()
        if not optStaleBox:HasFocus() then optStaleBox:SetText(tostring(days)) end
        local list = AltStable.StaleCharacters(days)
        -- Forgetting shrinks the list under the page: back to the last one there is.
        if staleOffset >= #list then
            staleOffset = math.max(0, math.floor((#list - 1) / OPT_STALE_ROWS) * OPT_STALE_ROWS)
        end
        -- The whole reserve once the list pages, so the buttons hold still.
        optFlow.Use(optStaleFlow, #list)
        staleShown = {}
        for i, row in ipairs(optStaleRows) do
            local e = list[staleOffset + i]
            if e then
                staleShown[#staleShown + 1] = e
                local label = AltStable.ClassColor(e.class) .. e.name .. "|r"
                if e.realm and e.realm ~= "" then label = label .. "  |cff808080" .. e.realm .. "|r" end
                label = label .. "  |cffaaaaaa" .. (e.days and (e.days .. " days") or "never seen") .. "|r"
                if e.money and e.money > 0 then label = label .. "  " .. AltStable.FormatMoneyShort(e.money) end
                row.label:SetText(label)
                row.check:SetChecked(not staleKept[e.guid])
                row.check:SetScript("OnClick", function(self)
                    staleKept[e.guid] = (not self:GetChecked()) or nil
                    OptRefreshStale()
                end)
                row:Show()
            else
                row.label:SetText("")
                row:Hide()
            end
        end
        if #list == 0 then
            optStaleNone:SetText(("Everyone was played in the last %d days."):format(days))
            optStaleNone:Show()
        else
            optStaleNone:SetText("")
            optStaleNone:Hide()
        end
        local n = #StaleSelected()
        optStaleForgetLbl:SetText(n > 0 and ("|cffddddddForget " .. n .. "|r") or "|cff666666Forget|r")
        if #list > OPT_STALE_ROWS then
            local last = staleOffset + OPT_STALE_ROWS >= #list
            optStalePageLbl:SetText(last and "|cffddddddFirst|r" or "|cffddddddNext|r")
            optStalePage:Show()
            optStaleMore:SetText(("%d-%d of %d"):format(staleOffset + 1,
                math.min(staleOffset + OPT_STALE_ROWS, #list), #list))
        else
            optStalePage:Hide()
            optStaleMore:SetText("")
        end
    end

    optStalePage:SetScript("OnClick", function()
        local total = #AltStable.StaleCharacters(AltStable.GetStaleDays())
        staleOffset = staleOffset + OPT_STALE_ROWS
        if staleOffset >= total then staleOffset = 0 end
        OptRefreshStale()
    end)

    local function CommitStaleDays(text)
        local n = tonumber(tostring(text or ""):match("^%s*(%d+)%s*$"))
        -- Empty or 0 reverts rather than clears: the box selects all of its
        -- text when focused, the account box's trap.
        if n and n >= 1 and n ~= AltStable.GetStaleDays() then
            AltStable.SetConfigValue("staleDays", n)
            staleOffset = 0                -- a different list: from its top
        end
        optStaleBox:SetText(tostring(AltStable.GetStaleDays()))
        OptRefreshStale()
    end
    optStaleBox:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()          -- first, so the refresh writes the box
        CommitStaleDays(self:GetText())
    end)
    optStaleBox:SetScript("OnEditFocusLost", function(self)
        CommitStaleDays(self:GetText())
        self:HighlightText(0, 0)
    end)
    optStaleBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        self:SetText(tostring(AltStable.GetStaleDays()))
    end)

    local STALE_TEXT = "Forget |cffffffff%d %s|r?\n\n%s\n\nEach is forgotten as Forget on the sheet "
        .. "does: the record is deleted, and a tombstone stops other accounts sending it back. "
        .. "One played again comes back on its own."

    optStaleForget:SetScript("OnClick", function()
        local chosen = StaleSelected()
        if #chosen == 0 or not AltStable.ShowPrompt then return end
        local names, guids, copper = {}, {}, 0
        for _, e in ipairs(chosen) do
            names[#names + 1] = AltStable.ClassColor(e.class) .. e.name .. "|r"
            guids[#guids + 1] = e.guid
            copper = copper + (e.money or 0)
        end
        local body = table.concat(names, ", ")
        if copper > 0 then body = body .. "\n\n" .. AltStable.FormatMoneyShort(copper) .. " leaves the totals." end
        local text = STALE_TEXT:format(#chosen, #chosen == 1 and "character" or "characters", body)
        if AltStableConfig and AltStableConfig.syncSettings == true then
            text = text .. "\n\nSettings sync is on: your other accounts forget them too."
        end
        -- The single Forget's prompt: one forget question at a time, and the
        -- capture already knows to keep it out of a portrait (Capture.lua).
        AltStable.ShowPrompt("Forget", {
            text = text,
            buttons = { ACCEPT or "Forget", CANCEL or "Cancel" },
            onClose = function(choice)
                if choice ~= 1 then return end
                local done, refused = AltStable.ForgetCharacters(guids)
                if #done > 0 then
                    AltStable.Print(("Forgotten %d: %s. |cffffff00/alts unforget <name>|r to undo one.")
                        :format(#done, table.concat(done, ", ")))
                end
                for _, why in ipairs(refused) do
                    AltStable.Print("|cffff8800Cannot forget one:|r " .. tostring(why))
                end
                OptRefreshStale()
            end,
        })
    end)

    AltStable._test.OptStale = {
        rows = optStaleRows, box = optStaleBox, forget = optStaleForget,
        forgetLabel = optStaleForgetLbl, none = optStaleNone, more = optStaleMore,
        page = optStalePage, pageLabel = optStalePageLbl,
        refresh = OptRefreshStale, commit = CommitStaleDays,
        reset = function() staleKept = {}; staleOffset = 0 end,
    }

    -- Each page's height is known once the layout cursor has run; its scroll
    -- range derives from it, less whatever its lists are not using (OptFlow).
    OptPage(optionsFrame.pageId)
    do
    local optOrder, optHeights = {}, {}
    for i, def in ipairs(OPT_PAGES) do
        local page = optPages[def.id]
        optOrder[i], optHeights[page] = page, math.abs(page.y) + 24
    end
    optFlow.Finish(optOrder, optHeights)

    -- The page buttons, down the left. Which page is open lasts the session.
    -- In a block of its own: this function is at Lua 5.1's 200 locals.
    local optNavBtns, optActivePage = {}, "general"
    -- Quiet rows rather than boxed buttons: a thin divider under each, and
    -- the open page marked by a bar on its left, a faint fill and its label,
    -- all in the current accent. Hover: a faint white fill and a white label.
    local function PaintNav(b, hover)
        local on = b.pageId == optActivePage
        local ar, ag, ab = AltStable.GetAccentRGB()
        b.marker:SetShown(on)
        b.marker:SetColorTexture(ar, ag, ab, 1)
        if on then
            b.fill:SetColorTexture(ar, ag, ab, 0.12); b.fill:Show()
            b.lbl:SetTextColor(ar, ag, ab)
        elseif hover then
            b.fill:SetColorTexture(1, 1, 1, 0.06); b.fill:Show()
            b.lbl:SetTextColor(1, 1, 1)
        else
            b.fill:Hide()
            b.lbl:SetTextColor(unpack(AltStable.C.TEXT_NORM))
        end
    end
    local function RefreshOptNav()
        for _, b in ipairs(optNavBtns) do PaintNav(b, false) end
    end
    local function ShowOptPage(id)
        if not optPages[id] then return end
        optActivePage = id
        for pid, page in pairs(optPages) do page.scroll:SetShown(pid == id) end
        RefreshOptNav()
    end
    for i, def in ipairs(OPT_PAGES) do
        local b = CreateFrame("Button", nil, optNav)
        b:SetHeight(28)
        b:SetPoint("TOPLEFT", optNav, "TOPLEFT", 6, -10 - (i - 1) * 30)
        b:SetPoint("TOPRIGHT", optNav, "TOPRIGHT", -6, -10 - (i - 1) * 30)
        local fill = b:CreateTexture(nil, "BACKGROUND")
        fill:SetAllPoints()
        fill:Hide()
        local marker = b:CreateTexture(nil, "ARTWORK")
        marker:SetWidth(3)
        marker:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
        marker:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
        local rule = b:CreateTexture(nil, "ARTWORK")
        rule:SetHeight(1)
        rule:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, -1)
        rule:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, -1)
        rule:SetColorTexture(1, 1, 1, 0.08)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        lbl:SetPoint("LEFT", 12, 0); lbl:SetPoint("RIGHT", -6, 0); lbl:SetJustifyH("LEFT")
        lbl:SetText(def.label)
        b.pageId, b.lbl, b.fill, b.marker = def.id, lbl, fill, marker
        b:SetScript("OnClick", function() ShowOptPage(def.id) end)
        b:SetScript("OnEnter", function() PaintNav(b, true) end)
        b:SetScript("OnLeave", function() PaintNav(b, false) end)
        optNavBtns[i] = b
    end
    ShowOptPage(optActivePage)
    AltStable.RegisterThemeCallback(RefreshOptNav)
    AltStable._test.OptPages, AltStable._test.OptNavBtns = optPages, optNavBtns
    AltStable._test.ShowOptPage = ShowOptPage
    -- The Cooldowns view's toast note opens Notifications (#543), after
    -- AltStable.OpenConfig has shown Options.
    AltStable.ShowOptionsPage = ShowOptPage
    AltStable._test.OptActivePage = function() return optActivePage end
    end

    -- OnShow: safely refresh all controls from saved config.
    -- Bound to the panel, not the content: the scroll child is always shown, so an
    -- OnShow there would never fire when Options is opened.
    optionsPanel:SetScript("OnShow", function()
        AltStableConfig = AltStableConfig or {}
        if AltStable.EnsureConfigDefaults then
            AltStable.EnsureConfigDefaults()
        end
        local scale = AltStableConfig.scale or 1.0
        optSliderUpdating = true
        optScaleSlider:SetValue(scale)
        optSliderUpdating = false
        local rosterDebug = (AltStableRosterDB and AltStableRosterDB._debugModelStatus)
            or (AltStableAltsDB and AltStableAltsDB._debugModelStatus)
        if optModelDebugCheck then
            optModelDebugCheck:SetChecked(rosterDebug and true or false)
        end
        -- Every checkbox row, from its own getter.
        for _, cb in ipairs(optionsPanel.checkRows) do
            cb:SetChecked(cb._getter() and true or false)
        end
        for _, refresh in ipairs(optionsPanel.refreshers or {}) do refresh() end
        optFacingUpdating = true
        optFacingSlider:SetValue(AltStable.GetPortraitFacing and AltStable.GetPortraitFacing() or 0)
        optFacingUpdating = false
        optAcctBox:SetText(tostring(AltStable.GetAccountNumber() or ""))
        AltStableConfig.toastProfessions = AltStableConfig.toastProfessions or {}
        for profKey, cb in pairs(optProfChecks) do
            cb:SetChecked(AltStableConfig.toastProfessions[profKey] ~= false)
        end
        optionsPanel.refreshDependents()
        OptRefreshWhitelist()
        OptRefreshSyncAuth()
        OptRefreshHidden()
        OptRefreshStale()
        RefreshThemeBtns()
        -- And the skin row, which is the ONE control here that can be changed
        -- from outside this panel: `/alts skin` writes the config and says
        -- "reload" in chat. Without this, opening Options after that command
        -- lights the old skin and shows no pending line - contradicting the
        -- message the player has just read, and inviting them to click the
        -- lit button and silently discard the choice they made.
        RefreshSkinRow()
    end)

    -- Settings that arrived from another account (the settings sync).
    AltStable.RefreshOptions = function()
        if optionsPanel:IsShown() then optionsPanel:GetScript("OnShow")(optionsPanel) end
    end

    -- Add the Options sidebar button
    local optSect, optBtn
    do
        optSect = {
            id = "options",
            label = "Options",
            icon  = (AltStable.MEDIA_PATH or "Interface\\AddOns\\AltStable\\Media\\")
                    .. "Icons\\options.tga",
            _isPlugin  = true,
            fixedSize = true,          -- laid out for 960 x 760: no grip (#222)
            preferW = 960,
            preferH = 760,
            OnActivate = function(f)
                f.bodyScroll:Hide(); f.frozenScroll:Hide()
                f.headerScroll:Hide(); f.frozenHeader:Hide()
                f.hScrollBar:Hide(); f.totalsBar:Hide()
                optionsPanel:Show()
                ResizeFrame(960, 760)
            end,
            OnDeactivate = function(f)
                optionsPanel:Hide()
                f.totalsBar:Show()
            end,
        }
        optBtn = MakePluginButton(optSect)
    end
    -- Stored on AltStable so AltStable.OpenConfig() (and the minimap
    -- right-click) can switch to the Options section without re-introducing
    -- the standalone config popup.
    --
    -- Through the Options BUTTON, as a click would: Options is a plugin tab,
    -- and SwitchSection is the sheet tabs' path - handed Options it read the
    -- sheet columns of a section that has none and raised, leaving the tab
    -- half switched (#164 review).
    AltStable._SwitchToOptions = function()
        if optBtn then optBtn:GetScript("OnClick")(optBtn) end
    end

    --------------------------------------------------------
    -- Totals bar
    --------------------------------------------------------

    totalsBar=CreateFrame("Frame",nil,frame,"BackdropTemplate")
    -- CORNER-SAFE. This reaches the bottom-right corner, so under glass its
    -- fill is clipped to the window's outline. See AltStable.SkinPanelFill.
    totalsBar:SetPoint("BOTTOMLEFT",sidebar,"BOTTOMRIGHT",0,0)
    totalsBar:SetPoint("BOTTOMRIGHT",frame,"BOTTOMRIGHT",-1,1)
    totalsBar:SetHeight(22)
    if not AltStable.SkinPanelFill(totalsBar, frame, AltStable.C.BG_FOOTER) then
        AltStable.ApplyBGOnly(totalsBar,
            AltStable.C.BG_FOOTER[1], AltStable.C.BG_FOOTER[2],
            AltStable.C.BG_FOOTER[3], AltStable.C.BG_FOOTER[4])
    end
    -- top border line. The bar's own, so it goes when a tab hides the bar
    -- (Recipe Book, Warband, Raids, Options): on the window it stayed, a
    -- line across the plugin's panes just above the bottom (#723, seen in
    -- game).
    local totLine=totalsBar:CreateTexture(nil,"OVERLAY"); totLine:SetHeight(1)
    totalsBar.line = totLine
    totLine:SetPoint("BOTTOMLEFT",totalsBar,"TOPLEFT",0,0)
    totLine:SetPoint("BOTTOMRIGHT",totalsBar,"TOPRIGHT",0,0)
    totLine:SetColorTexture(unpack(AltStable.C.SEP))
    -- Everything the core shows in the footer hangs off one child (#373), so a
    -- plugin that puts its own content in the footer (Legacy's points bar)
    -- hides this one frame and shows its own sibling, then hands it back in its
    -- OnDeactivate. The bar itself, its fill and its top line stay the core's.
    -- The hidden-characters button goes with the labels: hidden, it takes no
    -- clicks either.
    local totCore = CreateFrame("Frame", nil, totalsBar)
    totCore:SetAllPoints(totalsBar)
    totalsBar.core = totCore
    totalsBar.left=totCore:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    totalsBar.left:SetPoint("LEFT",totCore,"LEFT",10,0)
    totalsBar.left:SetTextColor(unpack(AltStable.C.TEXT_NORM))
    totalsBar.mid=totCore:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    totalsBar.mid:SetPoint("CENTER",totCore,"CENTER",0,0)
    totalsBar.mid:SetJustifyH("CENTER")
    totalsBar.mid:SetTextColor(unpack(AltStable.C.TEXT_DIM))
    totalsBar.right=totCore:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    -- Clear of the resize grip in the corner (16 wide, 2 in: #222; the
    -- owner's screenshot, 2026-12-17, had "total gold" touching it).
    totalsBar.right:SetPoint("RIGHT",totCore,"RIGHT",-24,0); totalsBar.right:SetJustifyH("RIGHT")
    totalsBar.right:SetTextColor(unpack(AltStable.C.TEXT_NORM))

    -- "(N hidden)" is its OWN button rather than a run of text inside
    -- totalsBar.right, because it has to be clickable and the rest of that
    -- string must not be: a click on the gold total silently changing which
    -- characters the grid lists would be indistinguishable from a bug.
    --
    -- It sits in the footer, which every tab shows - including the Roster - so
    -- there is a route back from wherever a character was hidden. That is what
    -- let the hide confirmation go.
    --
    -- "Including the Roster" was an assumption when this was written and was
    -- FALSE: that panel covered the footer and then hid it outright, making the
    -- Roster the one tab where a card could be hidden with no way back on it.
    -- The panel stops above the footer now, and test_roster pins both the gap
    -- and the visibility - being shown underneath an opaque panel looks exactly
    -- like being shown.
    -- The gold total shows the gold tooltip on hover (#507): each character's
    -- gold and, with the gold history on, how the total moved and its chart.
    -- Not a button: a click there does nothing.
    totalsBar.goldHover = CreateFrame("Frame", nil, totCore)
    totalsBar.goldHover:SetAllPoints(totalsBar.right)
    totalsBar.goldHover:EnableMouse(true)
    totalsBar.goldHover:SetScript("OnEnter", function(self)
        if AltStable.ShowGoldTooltip then AltStable.ShowGoldTooltip(self, "ANCHOR_TOP") end
    end)
    totalsBar.goldHover:SetScript("OnLeave", function() GameTooltip:Hide() end)

    totalsBar.hiddenBtn = CreateFrame("Button", nil, totCore)
    totalsBar.hiddenBtn:SetHeight(16)
    totalsBar.hiddenBtn:SetPoint("RIGHT", totalsBar.right, "LEFT", -4, 0)
    totalsBar.hiddenBtn.label = totalsBar.hiddenBtn:CreateFontString(
        nil, "OVERLAY", "GameFontHighlightSmall")
    totalsBar.hiddenBtn.label:SetAllPoints()
    totalsBar.hiddenBtn.label:SetJustifyH("RIGHT")
    totalsBar.hiddenBtn:SetScript("OnClick", function()
        if not AltStable.SetShowingHidden then return end
        AltStable.SetShowingHidden(not AltStable.IsShowingHidden())
        AltStable.RefreshSheet()
    end)
    totalsBar.hiddenBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        if AltStable.IsShowingHidden and AltStable.IsShowingHidden() then
            GameTooltip:AddLine("Hidden characters are listed, dimmed.", 1, 1, 1)
            GameTooltip:AddLine("Right-click one to unhide it. Click here to stop listing them.",
                                0.7, 0.7, 0.7, true)
        else
            GameTooltip:AddLine("Click to list hidden characters, dimmed,", 1, 1, 1)
            GameTooltip:AddLine("so you can right-click one and unhide it.", 1, 1, 1)
        end
        GameTooltip:AddLine("They are left out of the totals either way.", 0.5, 0.5, 0.5, true)
        GameTooltip:Show()
    end)
    totalsBar.hiddenBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    totalsBar.hiddenBtn:Hide()

    --------------------------------------------------------
    -- Frozen header (Name column)
    --------------------------------------------------------

    frozenHeader=CreateFrame("Frame",nil,frame)
    frozenHeader:SetPoint("TOPLEFT",sidebar,"TOPRIGHT",0,TITLE_H-HEADER_TOP_Y)
    frozenHeader:SetSize(FROZEN_WIDTH,HEADER_HEIGHT)
    local fhBg=frozenHeader:CreateTexture(nil,"BACKGROUND")
    fhBg:SetAllPoints()
    AltStable.PaintBacking(fhBg, "header")
    AltStable._test.frozenHeaderBG = fhBg
    local fhLine=frozenHeader:CreateTexture(nil,"OVERLAY")
    fhLine:SetHeight(1); fhLine:SetPoint("BOTTOMLEFT"); fhLine:SetPoint("BOTTOMRIGHT")
    fhLine:SetColorTexture(unpack(AltStable.C.SEP))

    -- Name header button (persistent): the same builder as the scrolling ones,
    -- parented to the frozen strip and never reused for another column.
    nameHeader = NewHeaderButton(frozenHeader)
    nameHeader:SetPoint("LEFT", 10, 0)
    ConfigureHeader(nameHeader, AltStable.Columns[1])

    --------------------------------------------------------
    -- Scrollable header
    --------------------------------------------------------

    headerScroll=CreateFrame("ScrollFrame",nil,frame)
    headerScroll:SetPoint("TOPLEFT",frame,"TOPLEFT",SIDEBAR_WIDTH+FROZEN_WIDTH,-HEADER_TOP_Y)
    headerScroll:SetPoint("TOPRIGHT",frame,"TOPRIGHT",-20,-HEADER_TOP_Y)
    headerScroll:SetHeight(HEADER_HEIGHT)
    headerContent=CreateFrame("Frame",nil,headerScroll)
    headerContent:SetSize(GetScrollableWidth(),HEADER_HEIGHT)
    headerScroll:SetScrollChild(headerContent)
    local hBg=headerContent:CreateTexture(nil,"BACKGROUND")
    hBg:SetAllPoints()
    AltStable.PaintBacking(hBg, "header")
    AltStable._test.headerBG = hBg
    local hLine=headerContent:CreateTexture(nil,"OVERLAY")
    hLine:SetHeight(1); hLine:SetPoint("BOTTOMLEFT"); hLine:SetPoint("BOTTOMRIGHT")
    hLine:SetColorTexture(unpack(AltStable.C.SEP))

    -- 1px vertical separator between frozen name col and scrollable header ONLY.
    -- Anchored to frozenHeader bounds so it never extends into the body area.
    local sep=frame:CreateTexture(nil,"OVERLAY"); sep:SetWidth(1)
    sep:SetPoint("TOPLEFT",   frozenHeader,"TOPLEFT",  0, 0)
    sep:SetPoint("BOTTOMLEFT",frozenHeader,"BOTTOMLEFT",0, 0)
    sep:SetColorTexture(unpack(AltStable.C.SEP))

    -- Sidebar right border (1px full-height, starts below title bar)
    local sbBorder=frame:CreateTexture(nil,"OVERLAY"); sbBorder:SetWidth(1)
    sbBorder:SetPoint("TOPLEFT",sidebar,"TOPRIGHT",0,0)
    sbBorder:SetPoint("BOTTOMLEFT",sidebar,"BOTTOMRIGHT",0,-1)
    sbBorder:SetColorTexture(0, 0, 0, 1)

    --------------------------------------------------------
    -- The data region IS this texture under glass
    --------------------------------------------------------
    -- Not an underlay any more. It began as one - the rows were opaque bands in
    -- the flat theme's charcoal and this sat behind them, doing nothing except
    -- for hidden characters - and it is now the table's actual surface, with
    -- the rows painting lifts on it or nothing at all. See SkinDataColor.
    --
    -- OPAQUE, which is the decision: there is no blur available, so what shows
    -- through a translucent table is the world moving sharp behind small text.
    -- That also settles what used to be the hard case here. DimRow takes a
    -- hidden character's whole row - background, text, tint and highlight - to
    -- HIDDEN_ROW_ALPHA, and when this was a 0.62 pane that meant ~16% of the
    -- world came through a dimmed row under `clear`. Against an opaque surface
    -- a dimmed row reveals the surface and nothing else, which is what "these
    -- rows recede" was always supposed to mean.
    --
    -- One texture behind both viewports rather than a change to row rendering:
    -- dimming, alternating bands, class tint and hover all keep working, and
    -- the space below the last row is the same surface as the rows above it.
    -- Glass is for the chrome; the table is somewhere to read.
    if AltStable.SkinIsGlass() then
        local dataBG = frame:CreateTexture(nil, "BACKGROUND", nil, -3)
        -- Placed properly by ApplyContentAnchors, which knows where the
        -- viewports actually end; these are only so it is never unanchored.
        dataBG:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDEBAR_WIDTH, -BodyTopY())
        dataBG:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 23)
        -- The reading surface, which is a different colour from the panels,
        -- at the player's Backing opacity (#639): see SkinBackingColor. The
        -- rows on top of it are lifts now, so this is what the table actually
        -- IS - not an underlay that twenty-one opaque bands were hiding.
        AltStable.PaintBacking(dataBG)
        -- And clipped, because it runs to the window's right edge.
        AltStable.SkinClipTexture(frame, dataBG, frame)
        AltStable._dataBG = dataBG
    end

    --------------------------------------------------------
    -- Frozen body scroll
    --------------------------------------------------------

    frozenScroll=CreateFrame("ScrollFrame",nil,frame)
    frozenScroll:SetPoint("TOPLEFT",frame,"TOPLEFT",SIDEBAR_WIDTH,-BodyTopY())
    frozenScroll:SetPoint("BOTTOMLEFT",frame,"BOTTOMLEFT",SIDEBAR_WIDTH,36)
    frozenScroll:SetWidth(FROZEN_WIDTH); frozenScroll:SetClipsChildren(true)
    frozenBodyContent=CreateFrame("Frame",nil,frozenScroll)
    frozenBodyContent:SetSize(FROZEN_WIDTH,400)
    frozenScroll:SetScrollChild(frozenBodyContent)

    --------------------------------------------------------
    -- Body scroll
    --------------------------------------------------------

    bodyScroll=CreateFrame("ScrollFrame","AltStableBodyScroll",frame,"UIPanelScrollFrameTemplate")
    bodyScroll:SetPoint("TOPLEFT",frame,"TOPLEFT",SIDEBAR_WIDTH+FROZEN_WIDTH,-BodyTopY())
    bodyScroll:SetPoint("BOTTOMRIGHT",frame,"BOTTOMRIGHT",-10,36)
    bodyScroll:EnableMouseWheel(true); bodyScroll:SetClipsChildren(true)
    bodyContent=CreateFrame("Frame",nil,bodyScroll)
    bodyScroll:SetScrollChild(bodyContent)
    bodyScroll:SetScript("OnVerticalScroll",function(self,offset)
        self:SetVerticalScroll(offset); frozenScroll:SetVerticalScroll(offset); UpdateRows()
    end)

    --------------------------------------------------------
    -- Horizontal scrollbar
    --------------------------------------------------------

    hScrollBar=CreateFrame("Slider","AltStableHorizontalScroll",frame,"OptionsSliderTemplate")
    hScrollBar:SetOrientation("HORIZONTAL")
    hScrollBar:SetPoint("BOTTOMLEFT",frame,"BOTTOMLEFT",SIDEBAR_WIDTH+4,24)
    hScrollBar:SetPoint("BOTTOMRIGHT",frame,"BOTTOMRIGHT",-4,24)
    hScrollBar:SetHeight(10); hScrollBar:SetMinMaxValues(0,0); hScrollBar:SetValueStep(20)
    -- The OptionsSliderTemplate auto-creates "Low"/"High" font strings anchored
    -- to the slider corners. They're meaningless for a horizontal scroll
    -- position (the thumb itself shows where you are), and they were leaking
    -- into the totals bar area at smaller scales / wider sections. Kill them.
    if hScrollBar.Low  then hScrollBar.Low:Hide();  hScrollBar.Low:SetText("")  end
    if hScrollBar.High then hScrollBar.High:Hide(); hScrollBar.High:SetText("") end
    hScrollBar:SetScript("OnValueChanged",function(self,value)
        bodyScroll:SetHorizontalScroll(value); headerScroll:SetHorizontalScroll(value)
    end)

    --------------------------------------------------------
    -- Mouse wheel
    --------------------------------------------------------

    bodyScroll:SetScript("OnMouseWheel",function(self,delta)
        if IsShiftKeyDown() then
            local maxH=math.max(0,GetScrollableWidth()-(self:GetWidth()+20))
            local new=math.max(0,math.min(headerScroll:GetHorizontalScroll()-delta*40,maxH))
            headerScroll:SetHorizontalScroll(new); self:SetHorizontalScroll(new); hScrollBar:SetValue(new)
        else
            local contentH=#displayList*ROW_HEIGHT; local viewH=self:GetHeight()
            local maxScroll=math.max(0,contentH-viewH)
            if maxScroll==0 then return end
            local newOffset=math.max(0,math.min(self:GetVerticalScroll()-delta*40,maxScroll))
            if newOffset==self:GetVerticalScroll() then return end
            self:SetVerticalScroll(newOffset); frozenScroll:SetVerticalScroll(newOffset); UpdateRows()
        end
    end)

    --------------------------------------------------------
    -- The Skills view strip (#543): Skill Levels | Cooldowns · N available,
    -- and the toast note, between the title bar and the header.
    --------------------------------------------------------
    do
        local CD = AltStable.Cooldowns
        local strip = CreateFrame("Frame", nil, frame)
        strip:SetHeight(viewStrip.H)
        -- Beside the sidebar, so it follows a collapse.
        strip:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 0, -2)
        strip:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -TITLE_H - 2)
        local base = strip:CreateTexture(nil, "ARTWORK")
        base:SetHeight(1)
        base:SetPoint("BOTTOMLEFT"); base:SetPoint("BOTTOMRIGHT")
        base:SetColorTexture(unpack(AltStable.C.SEP))
        strip:Hide()
        viewStrip.frame = strip

        local function SectionById(id)
            for _, s in ipairs(SECTIONS) do if s.id == id then return s end end
        end

        -- A tab: a backing that is faint when idle, lighter under the mouse and
        -- accent-tinted when chosen, with an accent underline on the chosen one.
        local tabs = {}
        local function MakeTab(id)
            local b = CreateFrame("Button", nil, strip)
            b:SetHeight(viewStrip.H - 4)
            b.id = id
            b.fill = b:CreateTexture(nil, "BACKGROUND"); b.fill:SetAllPoints()
            b.line = b:CreateTexture(nil, "ARTWORK"); b.line:SetHeight(2)
            b.line:SetPoint("BOTTOMLEFT"); b.line:SetPoint("BOTTOMRIGHT")
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            b.text:SetPoint("CENTER", 0, 1)
            b:SetScript("OnClick", function()
                local s = SectionById(id)
                if s and activeSection ~= s then SwitchSection(s) end
            end)
            b:SetScript("OnEnter", function() b.hover = true; viewStrip.Update() end)
            b:SetScript("OnLeave", function() b.hover = false; viewStrip.Update() end)
            tabs[#tabs + 1] = b
            return b
        end
        local levelsTab = MakeTab("skills")
        levelsTab:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", 8, 1)
        local cdTab = MakeTab("cooldowns")
        cdTab:SetPoint("LEFT", levelsTab, "RIGHT", 4, 0)

        -- The note: whether the cooldown toast is on, for the professions shown.
        local note = CreateFrame("Button", nil, strip)
        note:SetHeight(viewStrip.H - 4)
        note:SetPoint("BOTTOMRIGHT", strip, "BOTTOMRIGHT", -10, 1)
        note.text = note:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        note.text:SetPoint("RIGHT")
        note.text:SetTextColor(unpack(AltStable.C.TEXT_HELP))
        note:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
            GameTooltip:AddLine("Cooldown toasts", 1, 1, 1)
            GameTooltip:AddLine("A toast above the chat says when a cooldown comes up, for every character. At login, it lists "
                .. "the ones that came up while you were away.",
                nil, nil, nil, true)
            if AltStableConfig and AltStableConfig.toastsEnabled == false then
                GameTooltip:AddLine("Turned off for every profession.", 0.6, 0.6, 0.6, true)
            else
                for _, l in ipairs(viewStrip.noteLines or {}) do
                    GameTooltip:AddDoubleLine(l[1], l[2], 1, 0.82, 0)
                end
            end
            GameTooltip:AddLine("Click to change it in Options > Notifications: professions, size, a reminder before.", 0.6, 0.6, 0.6, true)
            GameTooltip:Show()
        end)
        note:SetScript("OnLeave", function(self)
            if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
        end)
        note:SetScript("OnClick", function()
            AltStable.OpenConfig()
            if AltStable.ShowOptionsPage then AltStable.ShowOptionsPage("notifications") end
        end)

        -- With no cooldown recorded anywhere: how they get here.
        -- Across the whole grid, Name column included, wrapping inside it: a
        -- view with no column is as narrow as the strip allows.
        local empty = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        empty:SetPoint("TOPLEFT", frozenScroll, "TOPLEFT", 16, -40)
        empty:SetPoint("TOPRIGHT", bodyScroll, "TOPRIGHT", -16, -40)
        empty:SetJustifyH("CENTER"); empty:SetWordWrap(true)
        empty:SetTextColor(unpack(AltStable.C.TEXT_HELP))
        empty:Hide()
        -- Its words depend on whether the Recipe Book is loaded (#545), or are
        -- given: Reputations by faction says why it is empty (#566).
        function viewStrip.SetEmpty(show, text)
            if show then empty:SetText(text or CD.EmptyText()) end
            empty:SetShown(show and true or false)
        end
        AltStable._test.EmptyText = function() return empty:IsShown() and empty:GetText() or nil end

        -- The professions the shown cooldowns belong to, in order.
        local function ProfsInUse()
            local out, seen = {}, {}
            for _, key in ipairs(CD.KeysInUse(GetCharacterStore(), ShouldShowInGrid)) do
                local prof = CD.Parse(key)
                if prof and not seen[prof] then seen[prof] = true; out[#out + 1] = prof end
            end
            return out
        end

        -- The Cooldowns tab is always as wide as its widest usual text, so a
        -- count appearing on a tick never pushes it into the note: the strip's
        -- width, and so the window's, doesn't change between layouts.
        local function CdText(n)
            return "Cooldowns" .. (n > 0 and ("  |cff1eff00\194\183 " .. n .. " available|r") or "")
        end

        -- Repaint: the count, the tabs' states and widths, the note.
        function viewStrip.Update()
            viewStrip.ready = CD.ReadyCount(GetCharacterStore(), ShouldShowInGrid)
            local n = viewStrip.ready
            levelsTab.text:SetText(SectionById("skills").viewLabel)
            cdTab.text:SetText(CdText(99))
            local reserve = tonumber(cdTab.text:GetStringWidth()) or 0
            cdTab.text:SetText(CdText(n))
            local ar, ag, ab = AltStable.GetAccentRGB()
            for _, b in ipairs(tabs) do
                local chosen = activeSection and activeSection.id == b.id
                local w = tonumber(b.text:GetStringWidth()) or 0
                if b == cdTab and reserve > w then w = reserve end
                b:SetWidth(w + 32)
                if chosen then b.fill:SetColorTexture(ar, ag, ab, 0.16)
                elseif b.hover then b.fill:SetColorTexture(1, 1, 1, 0.08)
                else b.fill:SetColorTexture(1, 1, 1, 0.03) end
                b.line:SetColorTexture(ar, ag, ab, 1)
                b.line:SetShown(chosen and true or false)
                b.text:SetTextColor(unpack((chosen or b.hover) and AltStable.C.TEXT_BRIGHT or AltStable.C.TEXT_DIM))
            end
            local text, lines = CD.ToastNote(ProfsInUse())
            viewStrip.noteLines = lines
            note.text:SetText(text)
            note:SetWidth((tonumber(note.text:GetStringWidth()) or 0) + 4)
        end

        -- The narrowest grid that still holds both tabs and the note.
        function viewStrip.MinWidth()
            local w = 8 + levelsTab:GetWidth() + 4 + cdTab:GetWidth() + 24 + note:GetWidth() + 10
            return math.ceil(w)
        end

        -- Shown for Skills and its views, hidden for every other tab.
        function viewStrip.Set(section)
            local on = section ~= nil and (section.id == "skills" or section.parent == "skills")
            viewStrip.on = on
            strip:SetShown(on)
            if on then viewStrip.Update() end
            if not (section and (section.cdFields or section.transposed)) then empty:Hide() end
        end

        -- The clock: once a second while the strip shows (an OnUpdate does not
        -- run on a hidden frame). Skill Levels only needs the count; Cooldowns
        -- repaints its rows, and when a cooldown comes up re-sorts them -
        -- BuildDisplayList and UpdateRows, never UpdateScroll, which would put
        -- both scrollbars back to the start.
        local elapsed = 0
        function viewStrip.Tick()
            viewStrip.Update()
            -- The clock can take a character out of the filter (its mail
            -- expired) or let one in: then rows, columns and footer all
            -- change, so the whole sheet refreshes, which keeps its place.
            if viewStrip.FilterMoved() then AltStable.RefreshSheet(); return end
            if not (activeSection and activeSection.cdFields) then return end
            -- Against the count of the last sort (BuildDisplayList keeps it),
            -- not the badge's: a hover or a data refresh between ticks must
            -- not make this tick skip the re-sort (Codex reviews of #544).
            if viewStrip.ready ~= viewStrip.sortedReady then BuildDisplayList() end
            UpdateRows()
        end
        strip:SetScript("OnUpdate", function(_, dt)
            elapsed = elapsed + (dt or 0)
            if elapsed < 1 then return end
            elapsed = 0
            viewStrip.Tick()
        end)
        AltStable._test.ViewStrip = viewStrip
        AltStable._test.ViewTabs = function() return levelsTab, cdTab, note, empty end
    end

    -- The World Buffs column's clock, once a second while the sheet shows.
    do
        local elapsed, clock = 0, CreateFrame("Frame", nil, frame)
        clock:SetScript("OnUpdate", function(_, dt)
            elapsed = elapsed + (dt or 0)
            if elapsed < 1 then return end
            elapsed = 0
            viewStrip.BuffTick()
        end)
        AltStable._test.BuffClock = clock
    end

    -- Activate the first section: it builds the headers. Not animated: the
    -- window is still shown here (it is hidden at the end of the build), so an
    -- animated switch would start a trip on a window nobody sees and leave it
    -- on a temporary anchor while it ran (#164 review).
    SwitchSectionNow(SECTIONS[1])

    -- THE TOOLTIP HOOKS GO IN LAST, with the window already built.
    --
    -- They are cosmetic, and they were being installed between this frame's
    -- creation and its skinning - where a raise would leave the sheet
    -- permanently half-built, because this function early-returns on a frame
    -- that exists. No backdrop, no scrolls, no header, and every later /alts
    -- returning to the same wreck. `hooksecurefunc` raises on a target that is
    -- not a function, which is exactly the shape of thing an unfamiliar client
    -- hands you. Guarded there too, and out of the way here.
    if AltStable.InstallTooltipSkin then AltStable.InstallTooltipSkin() end

    -- Re-apply accent colours whenever the user changes theme.
    -- We must NOT call SwitchSection here — if the active section is a
    -- plugin/Options, SwitchSection calls OnDeactivate which hides the
    -- active panel.  Instead, directly update only the accent-sensitive
    -- elements: sidebar button stripe/label colors and sort arrows.
    AltStable.RegisterThemeCallback(function()
        local ar, ag, ab = AltStable.GetAccentRGB()
        for _, btn in ipairs(sidebarBtns) do
            if btn.sectionId == viewStrip.Nav(activeSection) then
                btn.lbl:SetTextColor(ar, ag, ab)
                if btn.accentStripe then
                    btn.accentStripe:SetColorTexture(ar, ag, ab, 1)
                end
                if btn.icon then btn.icon:SetAlpha(1.0) end
            else
                btn.lbl:SetTextColor(unpack(AltStable.C.TEXT_DIM))
                if btn.icon then btn.icon:SetAlpha(0.65) end
            end
        end
        UpdateSortArrows()
        UpdateTotalsBar()
    end)

    --------------------------------------------------------
    -- Expose key sub-frames on the main frame object so that
    -- plugins (e.g. AltStableProfessions) can hide/show the
    -- normal content area when they take over the display.
    --------------------------------------------------------
    frame.bodyScroll   = bodyScroll
    frame.frozenScroll = frozenScroll
    frame.headerScroll = headerScroll
    frame.frozenHeader = frozenHeader
    frame.hScrollBar   = hScrollBar
    frame.totalsBar    = totalsBar

    frame:Hide()
end
dock.build = CreateFrameIfNeeded   -- for _DockWindow, defined above it (#446)

------------------------------------------------------------
-- Public API
------------------------------------------------------------

-- The Reputations tab's columns follow the data - the factions some character
-- has met - so a faction met, or synced in, while the tab is open needs them
-- rebuilt here, not only on a tab switch. Headers are rebuilt only when the
-- set actually changed.
local function ColumnSignature()
    local fields = {}
    for i, col in ipairs(scrollableCols) do fields[i] = col.field end
    return table.concat(fields, ",")
end

-- Every tab, not only Reputations: the realm-grouping option adds or removes
-- the Ruleset column on any of them. Not a tab without columns (Options, the
-- plugins): it has nothing to rebuild, and switching back to a table builds
-- that table's columns afresh.
local function RebuildDataDrivenColumns()
    if not (activeSection and activeSection.fields) then return end
    local before = ColumnSignature()
    BuildScrollableColsForSection(activeSection)
    -- Reputations by faction rebuilds its headers every time: a character's
    -- level, hidden state or record can change with the same columns, and the
    -- header holds its label, tooltip and right-click target (#566).
    if ColumnSignature() ~= before or activeSection.transposed then
        -- The column the rows were sorted by may be the one that went: the
        -- tab's default sort then, and its own again once the column is back.
        LoadSortFor(activeSection)
        AdjustHeaderHeight(activeSection.headerHeight or HEADER_HEIGHT)
        BuildHeaders()
    end
end

local function Refresh()
    -- A refresh (a scan, a sync) keeps the grid's place: the offsets read
    -- now, put back after the last layout pass below, clamped to what is left.
    -- Reputations by faction did first (#566); every grid tab does since a
    -- sort or a sync sent a scrolled Reputations back to its corner (Codex on
    -- #694). A tab switch starts at the corner: it resets before any refresh.
    local keepH, keepV
    if bodyScroll and hScrollBar then
        keepH, keepV = hScrollBar:GetValue() or 0, bodyScroll:GetVerticalScroll() or 0
    end
    RebuildDataDrivenColumns()
    -- An open column chooser, listed again on every refresh: what it lists
    -- and marks (the tab's columns, the saved choices, whether Show all has
    -- anything to clear) can change without the grid changing - a hidden
    -- Ruleset when a sync switches the realm groups (Codex review of #494).
    -- One short menu redrawn, and only while it is open.
    if AltStable.RefreshStayingMenu then AltStable.RefreshStayingMenu() end
    BuildDisplayList()
    local needed=CountVisibleRows()
    EnsureRows(needed)
    UpdateScroll()
    UpdateRows()
    UpdateTotalsBar()
    -- Refresh fires whenever data changes (login, scan finish, alt added).
    -- Snap the frame so it grows/shrinks with the visible row count rather
    -- than leaving leftover dead space below the last row.
    ResizeFrameToContent()
    if keepH then
        RestoreHorizontal(keepH)
        local maxV = math.max(0, #displayList * ROW_HEIGHT - (bodyScroll:GetHeight() or 0))
        local v = math.max(0, math.min(keepV, maxV))
        bodyScroll:SetVerticalScroll(v); frozenScroll:SetVerticalScroll(v)
        UpdateRows()
    end
end

-- The key binding (Bindings.xml, its own "AltStable" section, as Gnomesweeper's)
-- calls this toggle; this is its line in Key Bindings. A global, as the client
-- looks it up by name.
BINDING_NAME_ALTSTABLE_TOGGLE = "Open or close AltStable"

function AltStable.ShowSheet()
    CreateFrameIfNeeded()
    if frame:IsShown() then frame:Hide(); return end
    -- Don't reset to FRAME_W/FRAME_H here — that was the bug that left an
    -- oversized container around the grid. Refresh() calls
    -- ResizeFrameToContent which sizes the frame to match the data exactly.
    frame:Show(); Refresh()
end

function AltStable.RefreshSheet()
    if frame and frame:IsShown() then Refresh() end
    -- The restore list too, and unconditionally. A record can ARRIVE for a
    -- hidden character while Options is open - a peer syncing an alt, or the
    -- re-pull after /alts cleanup - and the list only shows guids that have a
    -- record. Its OnShow does not fire again while the panel stays open, so
    -- that character would be unrestorable until the user left Options and came
    -- back. Six rows; not worth a visibility check that could itself be wrong.
    if AltStable.RefreshOptionsHiddenList then AltStable.RefreshOptionsHiddenList() end
end

------------------------------------------------------------
-- Forgetting a character (#65), confirmed
--
-- Hiding used to be the thing confirmed here, and is not any more (#69). The
-- confirmation existed because the row vanished on a single right-click and
-- the only way back was a list in Options the user had no reason to know
-- about. The menu removed the single right-click and the footer's "(N hidden)"
-- toggle removed the Options trip, so the popup was asking permission for
-- something now visibly reversible from where it happened.
--
-- Forget keeps it, and always will: it deletes the record and writes a
-- tombstone so peers cannot put it back. That is the one action here that is
-- not a view preference.
------------------------------------------------------------

------------------------------------------------------------
-- "Reload now?" - with a button that is ALLOWED to reload
------------------------------------------------------------
-- ReloadUI() from AltStable's own code is blocked on this client, MEASURED on
-- 1.60.1.70009 (#89):
--
--   [ADDON_ACTION_BLOCKED] AddOn 'AltStable' tried to call the protected
--   function 'Reload()'.   ...  AltStable/Capture.lua: in function 'OnAccept'
--
-- Not every time - the same StaticPopup reloaded after `/alts portrait` and was
-- blocked after the sheet's capture button, where the dialog had been lifted
-- out of the hidden interface by our code - which is exactly why a plain call
-- cannot be trusted. Typing /reload always works, because it is Blizzard's own
-- code that runs. So the Reload button here is a SecureActionButton whose
-- action is the macro "/reload": the click runs C_Macro.RunMacroText in the
-- secure template (Blizzard_FrameXML/SecureTemplates.lua), the same path as
-- typing it.
--
-- A frame of its OWN, not a StaticPopup and not a child of the sheet. A secure
-- button is a protected frame, and hiding a protected frame's parent is blocked
-- in combat: inside the sheet it would stop the sheet closing on Escape
-- mid-fight. Parented to nothing, so a hidden interface (the showcase, Alt+Z)
-- cannot hide it either, and dismissed when combat starts - PLAYER_REGEN_DISABLED
-- arrives before the lockdown does.
local reloadPrompt

local function BuildReloadPrompt()
    if reloadPrompt then return reloadPrompt end
    local f = CreateFrame("Frame", "AltStableReloadPrompt", nil, "BackdropTemplate")
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetToplevel(true)
    f:SetSize(320, 104)
    f:SetPoint("TOP", 0, -180)
    f:EnableMouse(true)
    if not (AltStable.SkinWindow and AltStable.SkinWindow(f, "small")) then
        if AltStable.ApplyBackdrop then AltStable.ApplyBackdrop(f, 0.05, 0.05, 0.05, 0.96) end
    end
    f:Hide()

    local text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("TOPLEFT", 14, -14)
    text:SetPoint("TOPRIGHT", -14, -14)
    text:SetJustifyH("CENTER")
    if AltStable.SkinText then AltStable.SkinText(text) end
    f.text = text

    -- The secure one. Its attributes are set once, here, out of combat, and
    -- nothing of ours is ever put on its OnClick: replacing the template's
    -- handler would make the click ours again, and blocked.
    local reload = CreateFrame("Button", "AltStableReloadPromptReload", f,
        "SecureActionButtonTemplate, UIPanelButtonTemplate")
    reload:SetSize(110, 22)
    reload:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -6, 14)
    reload:SetText("Reload")
    reload:SetAttribute("type", "macro")
    reload:SetAttribute("macrotext", "/reload")
    -- Down as well as up: with ActionButtonUseKeyDown on, a secure action
    -- button acts on the press and never sees a click registered for Up only.
    reload:RegisterForClicks("AnyUp", "AnyDown")
    f.reload = reload

    -- The game's button too, not ours (AltStable.MakeButton): the secure one
    -- beside it has to stay the game's, and they are a pair.
    local later = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    later:SetSize(110, 22)
    later:SetPoint("BOTTOMLEFT", f, "BOTTOM", 6, 14)
    later:SetText("Later")
    later:SetScript("OnClick", function() f:Hide() end)
    f.later = later

    f:RegisterEvent("PLAYER_REGEN_DISABLED")
    f:SetScript("OnEvent", function(self) self:Hide() end)

    reloadPrompt = f
    return f
end

-- Offer a reload, saying why. Returns false when it cannot be offered now:
-- in combat the prompt cannot be built or shown, and the caller's chat line
-- has to do.
function AltStable.ShowReloadPrompt(message)
    if InCombatLockdown and InCombatLockdown() then return false end
    local f = BuildReloadPrompt()
    f.text:SetText(message or "Reload now?")
    f:Show()
    f:Raise()
    return true
end

AltStable._test = AltStable._test or {}
AltStable._test.ReloadPrompt = function() return reloadPrompt end

-- The forget confirmation, on our own prompt (Prompt.lua): a StaticPopup taints
-- the client's dialog pool (#199), and it was invisible under the sheet and
-- under the showcase's hidden UIParent anyway.
--
-- The recovery route is NAMED, because there is one and this dialog used to
-- deny it. "There is no undo" was false - /alts unforget lifts the tombstone
-- and re-asks every peer in full - and "it will only reappear by logging into
-- it" was worse than false: logging in on ANOTHER account does not clear THIS
-- account's tombstone, so a player following that instruction leaves the
-- record rejected indefinitely. The slash command has printed the right answer
-- all along; the dialog contradicted it.
local FORGET_TEXT = "Forget |cffffffff%s|r?\n\nThe local record is deleted, and a tombstone stops "
    .. "other accounts sending it back. This is not hiding.\n\n"
    .. "|cffffff00/alts unforget|r lifts the tombstone, and the character can then come "
    .. "back from a peer on the next full sync - not instantly, and not by logging "
    .. "into it."

------------------------------------------------------------
-- "<name> asks to sync with you" (#61)
------------------------------------------------------------
-- The chat line alone was easy to miss, and a request expires in five minutes.
-- Each asker is prompted ONCE per session; after that the Options list
-- ("Requests and answers") is where they wait.
--
-- The queue is not stored: the next peer is worked out from the pending
-- requests every time, so an answer given anywhere else - the slash command,
-- the Options list - just drops out of it, and an expired request is never
-- prompted.
local SYNC_ASK_TEXT = "|cffffffff%s|r asks to sync with you.\n\nThey would receive every character "
    .. "AltStable knows here - gold, bags, mail, lockouts."
local syncPrompted = {}      -- PeerKey -> true: already asked this session
local syncPromptKey          -- the peer on screen now, if any

local function NextSyncAsk()
    local best
    for _, e in ipairs(AltStable.PendingSyncRequests()) do
        local key = e.key or AltStable.PeerKey(e.name)
        if key and not syncPrompted[key]
            and AltStable.SyncAuthFor(e.name) == AltStable.AUTH_ASK
            and (not best or (e.at or 0) < (best.at or 0)) then
            best = e
        end
    end
    return best
end

local ShowNextSyncAsk

-- The prompt is over: free the one-at-a-time slot and look for the next asker
-- on the next frame, not from inside this one - the prompt is still being
-- taken down, and showing it again from its own OnHide is asking for trouble.
local function EndSyncAsk()
    syncPromptKey = nil
    if C_Timer and C_Timer.After then C_Timer.After(0, ShowNextSyncAsk) end
end

function ShowNextSyncAsk()
    -- Not in the middle of a fight: PLAYER_REGEN_ENABLED tries again.
    if InCombatLockdown and InCombatLockdown() then return end
    if not (AltStable.PendingSyncRequests and AltStable.ShowPrompt) then return end
    local e = NextSyncAsk()
    -- One at a time. Checked AFTER NextSyncAsk, not before: it reads the
    -- pending list, which announces an expired entry it drops - and that
    -- announcement can show a prompt from in here (review of #136).
    if not e or syncPromptKey then return end
    local key, name = e.key or AltStable.PeerKey(e.name), e.name
    AltStable.ShowPrompt("SyncAsk", {
        text = SYNC_ASK_TEXT:format(name),
        buttons = { "Allow", "Not now", "Never" },
        -- Every way out comes here, once (Prompt.lua). The answer FIRST, then
        -- the slot: answering announces, the announcement looks for the next
        -- asker, and with the slot still taken it waits for EndSyncAsk's next
        -- frame instead of opening inside this one (Codex, review of #136).
        --
        -- "Not now" (2) and Escape (nil) refuse nobody: the request stays
        -- waiting, in the Options list.
        onClose = function(choice)
            if choice == 1 then
                AltStable.AllowSyncPeer(name)
            elseif choice == 3 then
                AltStable.DenySyncPeer(name)
            end
            EndSyncAsk()
        end,
    })
    syncPrompted[key] = true
    syncPromptKey = key
end

-- Core calls this whenever an answer or a pending request changes.
function AltStable.OnSyncAuthChanged()
    if AltStable.RefreshSyncAnswers then AltStable.RefreshSyncAnswers() end
    -- No longer a question while the prompt was up - answered some other way,
    -- served through /alts sync consent, or expired: take it down, on the next
    -- frame so a button's own handler finishes first.
    local shown = syncPromptKey
    if shown and C_Timer and C_Timer.After then
        C_Timer.After(0, function()
            if syncPromptKey ~= shown then return end
            local waiting = false
            for _, e in ipairs(AltStable.PendingSyncRequests()) do
                if (e.key or AltStable.PeerKey(e.name)) == shown then waiting = true end
            end
            if not waiting or AltStable.SyncAuthFor(shown) ~= AltStable.AUTH_ASK then
                AltStable.HidePrompt("SyncAsk")
            end
        end)
    end
    ShowNextSyncAsk()
end

do
    local regen = CreateFrame("Frame")
    regen:RegisterEvent("PLAYER_REGEN_ENABLED")
    regen:SetScript("OnEvent", function() ShowNextSyncAsk() end)
    AltStable._test.SyncAskRegenFrame = regen
end

AltStable._test.ResetSyncPrompts = function()
    syncPrompted = {}
    syncPromptKey = nil
    if AltStable.HidePrompt then AltStable.HidePrompt("SyncAsk") end
end

function AltStable.HideCharacter(guid)
    if not guid or not AltStable.SetCharacterHidden then return end
    AltStable.SetCharacterHidden(guid, true)
    AltStable.RefreshSheet()   -- repaints the grid, the totals and the restore list
end

function AltStable.ShowCharacter(guid)
    if not guid or not AltStable.SetCharacterHidden then return end
    AltStable.SetCharacterHidden(guid, false)
    AltStable.RefreshSheet()
end

-- Called by the menu's Forget entry. Asks first, always.
function AltStable.RequestForgetCharacter(char)
    if type(char) ~= "table" or not char.guid then return end
    if AltStable.ShowPrompt then
        local guid = char.guid
        AltStable.ShowPrompt("Forget", {
            text = FORGET_TEXT:format(char.name or "?"),
            buttons = { ACCEPT or "Forget", CANCEL or "Cancel" },
            onClose = function(choice)
                if choice ~= 1 then return end
                -- ForgetCharacter re-checks: it refuses the character you are
                -- playing. It is the authority on that, not the menu that
                -- offered the entry - state can change while a prompt sits open.
                local ok, info = AltStable.ForgetCharacter(guid)
                if not ok then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable]|r " .. tostring(info))
                end
            end,
        })
        return
    end
    -- No prompt. Unlike hiding, this is NOT done anyway: forgetting is
    -- irreversible, and doing it unconfirmed because the confirmation was
    -- unavailable is the worst of the three possible behaviours.
    DEFAULT_CHAT_FRAME:AddMessage(
        "|cff00ccff[AltStable]|r cannot confirm here - use |cffffff00/alts forget "
        .. (char.name or "?") .. "|r")
end

-- Test seam (the AltStable._test convention). The sheet loads and builds under
-- tests/wow_stubs.lua, so the footer can be ASSERTED rather than grepped: a
-- count declared in one function and read in another compiled as a nil global
-- and errored on every build, and a source-text check could not see it.
AltStable._test = AltStable._test or {}
-- The character rows the grid would draw, in order. The footer counts are a
-- different code path from the list, and #21 has to be right in both.
AltStable._test.DisplayNames = function()
    local names = {}
    for _, item in ipairs(displayList) do
        if item.kind == "char" then names[#names + 1] = item.data.name end
    end
    return names
end

-- The hidden toggle is its OWN widget, so it gets its own seam rather than
-- being folded into FooterText: a test that could not tell the two apart would
-- not notice the note moving out of the gold string, which is the change.
AltStable._test.HiddenToggleText = function()
    local btn = totalsBar and totalsBar.hiddenBtn
    if not btn or not btn:IsShown() then return nil end
    return btn.label:GetText()
end

AltStable._test.ClickHiddenToggle = function()
    local btn = totalsBar and totalsBar.hiddenBtn
    if not btn or not btn:IsShown() then return false end
    local fn = btn:GetScript("OnClick")
    if not fn then return false end
    fn(btn)
    return true
end

-- The fade's own driver, so a test can advance it rather than wait 0.22s.
AltStable._test.OpenAnimTick = function()
    if not OpenAnimRunner then return nil end
    local fn = OpenAnimRunner:GetScript("OnUpdate")
    if not fn then return nil end
    return function(dt) fn(OpenAnimRunner, dt) end
end

AltStable._test.FooterText = function()
    if not totalsBar then return nil end
    return (totalsBar.left and totalsBar.left:GetText() or "")
        .. " || " .. (totalsBar.mid and totalsBar.mid:GetText() or "")
        .. " || " .. (totalsBar.right and totalsBar.right:GetText() or "")
end

-- Building alone, without opening: what the first build leaves behind.
AltStable._test.BuildSheet = function() CreateFrameIfNeeded() end

function AltStable.EnsureSheetVisible()
    CreateFrameIfNeeded()
    if not frame:IsShown() then frame:Show(); Refresh() end
end

-- Open a plugin's tab from code, on something (#503: the item search opens
-- Warband on an item). Internal: the one caller is in this addon.
--   1. Only a registered plugin: buttons are built lazily, so the registry
--      says, and an unknown id opens nothing.
--   2. The sheet shown in either case: a closed sheet keeps its active tab.
--   3. That tab already up: no re-click (it would deactivate, rescan and
--      rebuild it); a running window trip settled, then OnOpen alone.
--   4. Otherwise OnOpen first, to store what to show, then the same click a
--      player makes: its OnActivate runs synchronously and consumes it.
-- plugin.OnOpen(...) is optional and gets the arguments after the id.
-- Open one of the sheet's own tabs (Account Summary, Skills) from code: the
-- drawers on the character and profession windows (#445, #442). Internal.
-- A tab already up (or one of its views: Skills' Cooldowns) stays, laid out
-- again for the window as it is now - the drawer's icons-only sidebar.
function AltStable._OpenSection(id, opts)
    local target = SectionWithId(id)
    if not target or target.parent then return false end
    -- opts.keepGameUI: a Blizzard window's tab opening it floating keeps the
    -- game UI up, or the presentation would hide that window (Codex on #592).
    AltStable._keepGameUIOnOpen = type(opts) == "table" and opts.keepGameUI == true or nil
    AltStable.EnsureSheetVisible()
    AltStable._keepGameUIOnOpen = nil
    if activeSection == target or (activeSection and activeSection.parent == id) then
        FinishWindowAnimation()
        RelayoutWindow()
        return true
    end
    SwitchSection(target)
    return true
end

function AltStable._OpenPluginTab(id, ...)
    local plugin
    for _, p in ipairs(AltStable.plugins or {}) do
        if p.id == id then plugin = p end
    end
    if not plugin then return false end
    AltStable.EnsureSheetVisible()
    if activeSection == plugin then
        FinishWindowAnimation()
        if plugin.OnOpen then plugin.OnOpen(...) end
        return true
    end
    local btns = frame and frame.sidebar and frame.sidebar._pluginBtns
    local btn = btns and btns[id]
    if not btn then return false end
    if plugin.OnOpen then plugin.OnOpen(...) end
    btn:GetScript("OnClick")(btn)
    return true
end

-- The public door to a plugin's tab (#440), for a shortcut on a Blizzard
-- window or another addon. PublicAPI.lua documents it.
--   - A plugin switched off in Options: said in chat, false + "disabled".
--   - Switched on but not loaded (off at login, or its load failed): loaded
--     now, and opened once it registers (a second later, its bootstrap).
--   - Not a plugin AltStable knows: false + "unknown".
-- opts.keepGameUI: the sheet opens with the game UI up. opts.args: given to
-- the plugin's OnOpen.
-- The newest accepted open wins (Codex follow-up on #587): each one takes a
-- number, and an open waiting on a load runs only if none came after it, and
-- only if its module is still on.
local pendingOpen
local openSeq = 0
local function OpenNow(id, opts)
    AltStable._keepGameUIOnOpen = opts.keepGameUI == true or nil
    local ok = AltStable._OpenPluginTab(id, unpack(opts.args or {}))
    AltStable._keepGameUIOnOpen = nil
    return ok
end

local function Say(msg)
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable]|r " .. msg) end
end

function AltStable.OpenSheetOn(tabId, opts)
    opts = type(opts) == "table" and opts or {}
    local entry
    for _, p in ipairs(AltStable.LOD_PLUGINS or {}) do
        if p.key == tabId then entry = p end
    end
    if not entry then return false, "unknown" end
    if AltStable.IsPluginEnabled and not AltStable.IsPluginEnabled(tabId) then
        Say(entry.label .. " is switched off in AltStable's Options.")
        return false, "disabled"
    end
    if AltStable.HasPlugin and AltStable.HasPlugin(tabId) then
        if OpenNow(tabId, opts) then
            openSeq, pendingOpen = openSeq + 1, nil
            return true
        end
        Say("The " .. entry.label .. " tab isn't available.")
        return false, "unavailable"
    end
    if AltStable.LoadPlugin and AltStable.LoadPlugin(tabId) then
        openSeq = openSeq + 1
        pendingOpen = { id = tabId, opts = opts, seq = openSeq }
        return true, "loading"
    end
    return false, "not loaded"   -- LoadPlugin said why in chat
end

-- A plugin registered (Core's RegisterPlugin): the open that loaded it, now.
-- Next frame, once its sidebar button exists.
function AltStable._PluginRegistered(id)
    local p = pendingOpen
    if not (p and p.id == id) then return end
    pendingOpen = nil
    C_Timer.After(0, function()
        if p.seq ~= openSeq then return end   -- a newer open came after it
        if AltStable.IsPluginEnabled and not AltStable.IsPluginEnabled(p.id) then return end
        if not OpenNow(p.id, p.opts) then Say("The tab isn't available.") end
    end)
end

-- Takes the group's key (the item's `key`): the ruleset ("PvP") or the
-- faction alone, or "<faction>\031<ruleset>" with both.
function AltStable.ToggleGroup(key)
    collapsed[key]=not collapsed[key]
    BuildDisplayList(); UpdateScroll(); UpdateRows(); UpdateTotalsBar()
    ResizeFrameToContent()
end
