------------------------------------------------------------
-- AltStable/Skin.lua — which material the window is made of (#97)
--
-- Loads after Glass.lua and Theme.lua: it needs the material and the palette,
-- and nothing needs it until SheetUI builds the window.
--
-- THE FLAT PATH IS THE UNTOUCHED STATUS QUO. `skin = "flat"` does not select a
-- second palette to keep in step with the first - it means "do not apply a
-- material", and every existing ApplyBackdrop/ApplyBGOnly call runs exactly as
-- it did before this file existed. That is what makes the revert cheap, and it
-- is why this is not a theme system: there is one palette, `AltStable.C`, and
-- one question on top of it.
--
-- The presets are PARAMETERS, not palettes. Clear and smoked differ by about
-- six numbers against one code path, which is why having both costs almost
-- nothing. The rim is deliberately NOT among them: GLASS-MATERIAL.md ranks it
-- the single biggest lever for reading as glass rather than as plastic, and
-- darkening it with the body is exactly how a smoked preset turns into a
-- smoked plastic case.
--
-- Applied at LOGIN, not live. Glass.Apply creates regions every time it is
-- called and has no teardown, dedup or update path, so switching in place would
-- mean caching material instances, hiding every region, restoring the old fills
-- and repainting tint/grain/wash - a lot of machinery for a setting changed
-- once. `/alts skin <name>` saves and asks for a /reload.
------------------------------------------------------------

AltStable = AltStable or {}

local Glass = AltStable.Glass

AltStable.SKINS = {
    -- No material. Everything renders the way it did before #97.
    flat = { material = false, label = "Flat" },

    -- The GlassUnitFrames look, unchanged: cool, light, translucent.
    clear = {
        material = true, label = "Clear glass",
        tint = { 0.13, 0.16, 0.22, 0.24 }, grain = 0.45, wash = 0.18,
        -- Panels. See SkinPaneColor.
        pane = { 0.04, 0.05, 0.07, 0.62 },
        -- The TABLE, which is a different job. See SkinDataColor.
        data = { 0.05, 0.06, 0.08, 1.00 },
        -- A floating popup's body. See SkinPopupTint.
        popup = { 0.05, 0.06, 0.09, 0.55 },
        -- The class colour's share when the glass wears it. See SkinApplyClassTint.
        classShade = 0.6,
    },

    -- Darker, for reading. The body is a denser, cooler grey and the top-down
    -- wash is kept rather than cut: on a dark body the wash is most of what
    -- says the surface catches light instead of absorbing it.
    smoked = {
        material = true, label = "Smoked glass",
        tint = { 0.05, 0.06, 0.08, 0.62 }, grain = 0.35, wash = 0.14,
        pane = { 0.03, 0.03, 0.04, 0.80 },
        data = { 0.04, 0.04, 0.05, 1.00 },
        popup = { 0.03, 0.04, 0.05, 0.72 },
        -- Darker than clear's: at smoked's 0.62 opacity a light class (priest
        -- white, rogue yellow) at 60% would be a near-solid light body - the
        -- milky plastic again, and no longer smoked (review of #220).
        classShade = 0.3,
    },

    -- The reflective shell of References\Docs\LIBGLASS-WINDOW-STYLING.md
    -- (GlassRaidFrames' accepted look; LibGlass r9's Glass.Reflect): a smoked
    -- shell lit from above by static gradients, and protected reading regions
    -- for the text. Compared in game over bright Teldrassil grass (2026-10-16):
    -- the most readable sidebar of the four, at the cost of most of the glass
    -- (tint and backing cover ~90%); kept as a choice beside clear and smoked.
    -- The recipe's values, by surface role: the shell is `tint`, the reading
    -- regions are `pane` (0.94) and `data` (opaque, as every skin's table),
    -- small panels and popups are `popup`. The rest is ReflectShell, below.
    reflective = {
        material = true, label = "Reflective", reflective = true,
        tint = { 0.085, 0.095, 0.115, 0.78 }, grain = 0, wash = 0,
        pane = { 0.072, 0.082, 0.10, 0.94 },
        data = { 0.072, 0.082, 0.10, 1.00 },
        popup = { 0.055, 0.07, 0.09, 0.86 },
        classShade = 0.3,
    },
}

local DEFAULT_SKIN = "clear"

-- The choice ON DISK, which may not be the one the window is currently wearing.
local function StoredSkin()
    local name = AltStableConfig and AltStableConfig.skin
    if type(name) == "string" and AltStable.SKINS[name] then return name end
    return DEFAULT_SKIN
end
AltStable.PendingSkinName = StoredSkin

------------------------------------------------------------
-- Following Glass UI (#261)
--
-- Glass UI (..\GlassUI, its docs/SUITE.md and SUITE-LOOK.md) owns the suite's
-- material and look. With it loaded and its "Use Glass UI appearance" on for
-- AltStable, the window is Pearl glass in the suite's tint and accent.
--
-- Asked ONCE per session, before the first glass is built, like the skin:
-- at PLAYER_LOGIN, or at the first skin question if that comes sooner.
-- `## OptionalDeps: GlassUI` has Glass UI ready by then.
--
-- AltStable's own choices (skin, glass colour, look, accent) stay saved and
-- unused while it follows, and come back when it stops. Flat and Reflective
-- are not in the suite's vocabulary: they are what not following is for.
--
-- Not live. The glass is built once (see the header), so a suite change made
-- while playing waits for a reload, and the report says so (`live = false`):
-- Glass UI's page compares the look reported here with its current one.
------------------------------------------------------------

local SUITE_ADDON = "AltStable"
-- The suite's tints, as this file's skins: class is clear in the class colour.
local SUITE_SKINS = { clear = "clear", smoked = "smoked", class = "clear" }

local suite              -- GlassUI.Suite, when it speaks API 1
local suiteStarted = false
local following          -- what this session built from the suite, or nil

-- Glass UI's suite API when it speaks version 1; anything else counts as absent.
local function SuiteAPI()
    local G = rawget(_G, "GlassUI")
    if type(G) ~= "table" then return nil end
    local S = rawget(G, "Suite")
    if type(S) ~= "table" or rawget(S, "API") ~= 1 then return nil end
    if type(rawget(S, "Theme")) ~= "function" or type(rawget(S, "Report")) ~= "function" then
        return nil
    end
    return S
end

-- One of the suite's optional functions, feature-detected on its own.
local function SuiteCall(name, ...)
    local fn = suite and rawget(suite, name)
    if type(fn) ~= "function" then return nil end
    local ok, r = pcall(fn, ...)
    if ok then return r end
end

local function IsRGB(c, n)
    if type(c) ~= "table" then return false end
    for i = 1, n or 3 do
        if type(c[i]) ~= "number" or c[i] < 0 or c[i] > 1 then return false end
    end
    return true
end

-- The body for a suite tint: Glass UI's numbers (Suite.Body, the one owner
-- of them), else our skin's, in the same shape. `wash` is a factor of the
-- material's own; a class body has no tint, only its shade over clear glass.
local function SuiteBody(tint)
    local b = SuiteCall("Body", tint)
    if type(b) == "table" and type(b.wash) == "number"
        and (IsRGB(b.tint, 4) or (b.tint == nil and type(b.classShade) == "number")) then
        return { tint = b.tint and { b.tint[1], b.tint[2], b.tint[3], b.tint[4] },
                 classShade = b.classShade, wash = b.wash }
    end
    local skin = AltStable.SKINS[SUITE_SKINS[tint]]
    return { tint = tint ~= "class" and skin.tint or nil, classShade = skin.classShade,
             wash = skin.wash / AltStable.SKINS.clear.wash }
end

-- Our options, from the Settings button on Glass UI's page. That page is in
-- Blizzard's Settings window (HIGH) and its Reload button is on DIALOG, so the
-- sheet (MEDIUM) opened under both (#702). Settings closes first; closing it
-- hides that button too.
--
-- `true`: not back to the Game Menu, whose reopening from our click the client
-- blocks (measured: PORTING-TBC-TO-FOREVER.md, "Closing the Settings window").
-- With unapplied settings Close() would raise Blizzard's discard prompt, a
-- StaticPopup, from our click: asked for beforehand, and nothing opens.
function AltStable.OpenConfigFromSuite()
    local panel = rawget(_G, "SettingsPanel")
    if panel and panel:IsShown() then
        local why
        if InCombatLockdown() then
            why = "close Game Options first: it can't be closed for you in combat."
        elseif panel:HasUnappliedSettings() then
            why = "Game Options has changes you haven't applied. Apply or undo them, then try again."
        else
            panel:Close(true)
            if panel:IsShown() then why = "close Game Options first." end
        end
        if why then
            if AltStable.Print then AltStable.Print(why) end
            return
        end
    end
    AltStable.OpenConfig()
end

function AltStable.SuiteStart()
    if suiteStarted then return end
    suiteStarted = true
    suite = SuiteAPI()
    if not suite then return end

    local state = { api = 1, live = false, minor = AltStable.GlassMinor and AltStable.GlassMinor(),
                    options = AltStable.OpenConfigFromSuite }
    local ok, answer = pcall(suite.Theme, SUITE_ADDON)
    if ok and type(answer) == "table" and type(answer.preset) == "string" then
        local built, why = false, "build-failed"
        if AltStable.UseGlassPreset then built, why = AltStable.UseGlassPreset(answer.preset) end
        if built then
            local look = SuiteCall("Look")
            local tint = type(look) == "table" and SUITE_SKINS[look.tint] and look.tint or "clear"
            local accent = type(look) == "table" and type(look.accent) == "string" and look.accent or "gold"
            local rgb = SuiteCall("Accent", accent)
            if not IsRGB(rgb) then
                accent, rgb = "gold", AltStable.C.ACCENT
            end
            following = {
                preset = answer.preset, tint = tint, accent = accent,
                accentRGB = { rgb[1], rgb[2], rgb[3] },
                body = SuiteBody(tint),
                -- The preset's own wash, before any skin pushes one: the
                -- body's wash is a factor of it.
                wash = Glass.STYLE.wash,
            }
            state.built = answer.preset
            state.look = { tint = tint, accent = accent }
            -- The body's backing is never painted: our panes keep their own
            -- colours. Not a look key, so no reload is asked for it.
            state.own = { backing = true }
        else
            state.reason = why
        end
    end
    pcall(suite.Report, SUITE_ADDON, state)
    -- The accent's users may have painted already, in our own gold.
    if following and AltStable.ApplyTheme then AltStable.ApplyTheme() end
end

-- Is this session's look Glass UI's?
function AltStable.SuiteFollowing()
    AltStable.SuiteStart()
    return following ~= nil
end

-- What it built from the suite: { preset, tint, accent }, a copy, or nil.
function AltStable.SuiteLook()
    if not following then return nil end
    return { preset = following.preset, tint = following.tint, accent = following.accent }
end

-- The look picked in Glass UI since, as { tint, accent }, or nil when it is the
-- one this session wears.
function AltStable.SuitePendingLook()
    if not following then return nil end
    local look = SuiteCall("Look")
    if type(look) ~= "table" then return nil end
    local tint = SUITE_SKINS[look.tint] and look.tint or following.tint
    local accent = type(look.accent) == "string" and look.accent or following.accent
    if tint == following.tint and accent == following.accent then return nil end
    return { tint = tint, accent = accent }
end

-- The suite's accent while following, else nil. Never starts the session's
-- decision: the accent is read early and often, the decision has its moment.
function AltStable.SuiteAccentRGB()
    local c = following and following.accentRGB
    if c then return c[1], c[2], c[3] end
end

-- Glass UI's own page. True when it opened.
function AltStable.OpenGlassUI()
    AltStable.SuiteStart()
    return SuiteCall("Open") == true
end

-- The answer to every write path while following.
function AltStable.SuiteRefuse()
    if AltStable.Print then
        AltStable.Print("AltStable follows Glass UI's look: set it in Glass UI (|cffffff00/glassui|r), "
            .. "or turn off its \"Use Glass UI appearance\" for AltStable there.")
    end
end

-- The ACTIVE skin: resolved once, then held for the session.
--
-- This used to read the config on every call, which is wrong in both directions
-- at once. It cannot be captured at LOAD, because this file runs before
-- SavedVariables are read and would freeze the default. But reading it live
-- means `/alts skin flat` changes the answer immediately - while the window is
-- still made of glass - so every later hover, tab switch and lazily built panel
-- takes the flat path. A selected button keeps its glass pill, because the flat
-- path paints a backdrop and never hides that texture, and you end up wearing
-- both skins at once until you reload.
--
-- So: resolved on FIRST USE, which is when the window is built and therefore
-- after SavedVariables have loaded, and stable from then on. The command writes
-- the config and says reload; the config is the pending choice, not the live one.
local active
local activeClassTint   -- see SkinClassTint, below
local activeClean       -- see SkinClean, below
function AltStable.SkinName()
    if not active then
        AltStable.SuiteStart()
        active = following and SUITE_SKINS[following.tint] or StoredSkin()
        -- The look picks the material instance, so it is resolved with the
        -- skin: before the first Apply, whichever surface asks first.
        AltStable.SkinClean()
    end
    return active
end

-- For tests, which drive several skins through one Lua state. Nothing in the
-- addon calls this: in game the whole point is that the active skin does not
-- change under the window's feet.
function AltStable._ResetSkinCache()
    active = nil
    activeClassTint = nil
    activeClean = nil
    suite, suiteStarted, following = nil, false, nil
end

-- The clean look (#230, LibGlass r6's preset; the default since the owner saw
-- it in game, Classic only when chosen): held for the session like the skin.
-- LibGlass builds the look into each surface, so a change waits for the reload.
local function StoredClean()
    return not (AltStableConfig ~= nil and AltStableConfig.skinClean == false)
end
AltStable.PendingSkinClean = StoredClean
function AltStable.SkinClean()
    if activeClean == nil then
        AltStable.SuiteStart()
        if following then
            -- Pearl is built on clean (no grain, thin rims), and is in use already.
            activeClean = true
        else
            activeClean = StoredClean()
            if AltStable.UseGlassLook then AltStable.UseGlassLook(activeClean) end
        end
    end
    return activeClean
end

-- The main window's glass in the class colour (an option, off by default):
-- held for the session like the skin, and for the same reason - it is painted
-- when the window is built, so a change waits for the reload.
local function StoredClassTint()
    return AltStableConfig ~= nil and AltStableConfig.skinClassTint == true
end
AltStable.PendingSkinClassTint = StoredClassTint
function AltStable.SkinClassTint()
    if activeClassTint == nil then
        AltStable.SuiteStart()
        if following then activeClassTint = following.tint == "class"
        else activeClassTint = StoredClassTint() end
    end
    return activeClassTint
end

function AltStable.Skin()
    return AltStable.SKINS[AltStable.SkinName()]
end

-- The one question the rest of the addon asks.
function AltStable.SkinIsGlass()
    return AltStable.Skin().material == true and Glass ~= nil
end

------------------------------------------------------------
-- Applying it
------------------------------------------------------------

-- The colour of a READING SURFACE laid on the glass.
--
-- Not the flat palette's value. BG_MAIN and BG_FOOTER are opaque by design -
-- they were painted on an opaque window - and reusing them here puts a solid
-- black slab with hard square edges on top of the material, which is what the
-- first attempt did and what it looked like: a box pasted onto the glass rather
-- than a pane set into it.
--
-- So the panes are translucent and belong to the PRESET, which is also what
-- lets smoked be smoked: the body and the reading surface darken together.
-- Dense enough that small text over a moving world stays readable, light enough
-- that the material is still visible through it.
function AltStable.SkinPaneColor()
    return AltStable.Skin().pane
end

-- The window itself. Returns the material's region table, or nil under flat -
-- so a caller reads `if not g then <keep the old backdrop> end` rather than
-- asking about the skin twice.
-- `size` is "large" (the default) or "small", the material's two texture sets.
--
-- Everything that wants the material goes through HERE rather than calling
-- Glass.Apply directly, because this is also what pushes the preset into the
-- material's STYLE table - this addon's LibGlass instance's own, read at Apply
-- time (#184). A toast
-- that appeared before the sheet was ever built would otherwise get the file's
-- default look rather than the chosen one: clear glass in a smoked window.
-- The preset into the material's STYLE, before an Apply or a Pill: the three
-- body parameters, the tint COPIED (see SkinWindow for why never aliased). One
-- place, so the copy rule cannot drift between two callers (review of #215).
-- Under the clean look the grain stays off, as the preset built it: the
-- skin's grain is the classic frost.
local function PushPreset(preset, body)
    local st = Glass.STYLE
    st.grain = AltStable.SkinClean() and 0 or preset.grain
    -- Following: the suite material's own wash, times the body's factor.
    if following and following.wash then
        st.wash = following.wash * following.body.wash
    else
        st.wash = preset.wash
    end
    st.tint = { body[1], body[2], body[3], body[4] }
end

-- The reflective skin's per-surface treatment (LIBGLASS-WINDOW-STYLING.md),
-- after the Apply: the tint and wash came in through STYLE already. A large
-- surface is the outer shell - the edge off (the top highlight takes its
-- place), a faint base rim, a masked backing under the tint, and Glass.Reflect's
-- lit rim, top highlight and, with `header`, the header reflection fitted to
-- the title bar so it is gone before the content. A small one is an internal
-- panel or popup: restrained edges, no reflection.
-- LibGlass r9's calls; an older library skips them and leaves the plain glass.
local function ReflectShell(frame, g, size, header)
    if type(Glass.SetSurfaceAlpha) ~= "function" or type(Glass.Reflect) ~= "function" then
        return false
    end
    if size == "small" then
        Glass.SetEdge(g, 0.10, 0.015, 0.12, 3)
        Glass.SetSurfaceAlpha(g, "rim", 0.22)
        Glass.SetSurfaceAlpha(g, "dark", 0.35)
        Glass.SetSurfaceAlpha(g, "shadow", 0.05)
        Glass.SetSurfaceAlpha(g, "grain", 0)
        return true
    end
    Glass.SetEdge(g, 0, 0, 0)
    Glass.SetSurfaceAlpha(g, "rim", 0.12)
    Glass.SetSurfaceAlpha(g, "dark", 0.55)
    Glass.SetSurfaceAlpha(g, "shadow", 0.18)
    Glass.SetSurfaceAlpha(g, "grain", 0)
    -- BACKGROUND -7: over the shadow (-8), under the tint (-6).
    local backing = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
    backing:SetAllPoints(frame)
    backing:AddMaskTexture(g.mask)
    backing:SetColorTexture(0.03, 0.03, 0.035, 0.55)
    g.reflectBacking = backing
    Glass.Reflect(g, frame, (header and header > 0) and { header = header } or nil)
    return true
end

-- `opts.header`: the height of the window's header, for the reflective skin's
-- header reflection (the main window's title bar). Ignored by other skins.
function AltStable.SkinWindow(frame, size, opts)
    if not AltStable.SkinIsGlass() then return nil end
    local preset = AltStable.Skin()

    -- Only the three body parameters: see the note above about the rim.
    --
    -- COPIED, never aliased. `st.tint = preset.tint` would make the instance's
    -- STYLE table hold the preset table ITSELF, so an in-place write anywhere -
    -- a debug command, a LibGlass release (its upgrades fill STYLE keys in
    -- place) doing `STYLE.tint[4] = x` - would edit AltStable.SKINS
    -- permanently, for the rest of the session, for every window. The
    -- material is a library this addon does not own (#184), which makes
    -- shared mutable state exactly the wrong thing to hand it.
    -- Following, the window's body is the suite's (a class body has no tint
    -- of its own: clear glass, shaded by SkinApplyClassTint).
    local body = following and following.body.tint or preset.tint
    PushPreset(preset, (size == "small") and AltStable.SkinPopupTint() or body)

    -- Kept on the frame. The rim lives on a CHILD at host level + 10, pinned at
    -- Apply time, so anything that moves the host's level afterwards leaves the
    -- rim behind - and without a handle neither production nor a test can see
    -- that, let alone fix it. See SkinRelevel.
    local g = Glass.Apply(frame, size or "large")
    frame._glass = g
    if preset.reflective then ReflectShell(frame, g, size or "large", opts and opts.header) end
    return g
end

-- The class colour on a window's glass, when the option is on. Darkened by
-- the preset's classShade, at the preset's own opacity: tried in game on a
-- hunter on clear glass, the colour at full strength turned the glass milky -
-- painted plastic - where 60% of it read as a cast on the glass, with the
-- world still showing through.
--
-- The session's choice is read FIRST, whatever else is missing: this runs when
-- the window is built, and that is the moment it is held for (review of #220).
-- RAID_CLASS_COLORS directly, not GetClassRGB: its grey fallback would tint a
-- class with no colour grey, where this leaves the glass alone.
function AltStable.SkinApplyClassTint(g)
    if not (AltStable.SkinClassTint() and g and Glass and Glass.SetSurfaceTint) then return false end
    local _, class = UnitClass("player")
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if not c then return false end
    local S = following and following.body.classShade or AltStable.Skin().classShade or 0.6
    return Glass.SetSurfaceTint(g, c.r * S, c.g * S, c.b * S) ~= false
end

-- A small glass pill behind a button's symbol (LibGlass r5, Glass.Pill):
-- GlassChat's buttons beside the chat, which the portrait toast's toggle sits
-- among (#124). The preset goes into STYLE first, as SkinWindow's does, so the
-- pill is the chosen glass and not the library default. Returns pill, g - or
-- nil when the skin is not glass or the library predates Pill (r4 and older).
-- opts.reflect (ours, not Pill's) lights it from above, LibGlass r9's
-- Glass.Reflect: the lit rim and the top highlight, for a pill that has to
-- hold its own over the scene (the sidebar's groups, #633).
function AltStable.SkinPill(button, opts)
    if not AltStable.SkinIsGlass() or type(Glass.Pill) ~= "function" then return nil end
    local reflect = opts and opts.reflect   -- Pill reads only its own keys
    PushPreset(AltStable.Skin(), AltStable.SkinPopupTint())
    local pill, g = Glass.Pill(button, opts)
    if pill and reflect and type(Glass.Reflect) == "function" then Glass.Reflect(g, pill) end
    return pill, g
end

-- Re-pin the material's rim above its host.
--
-- Raise() and SetFrameLevel() move the HOST, and the rim is a separate child
-- whose level was set once when the material was applied. A frame that raises
-- itself on hover therefore climbs above its own outline and draws its body
-- over it: the reference tooltip does exactly that, so from the second hover it
-- would have rendered as a bare panel with no rim at all.
function AltStable.SkinRelevel(frame)
    local g = frame and frame._glass
    if not (g and g.top and frame.GetFrameLevel) then return false end
    g.top:SetFrameLevel((frame:GetFrameLevel() or 0) + 10)
    return true
end

-- Mask `tex` to the shape of `anchor`, with a mask owned by `frame`.
--
-- The owner and the anchor are separate arguments because that IS the decision:
-- a mask only affects textures of the frame that created it, while what it is
-- anchored to decides what shape gets cut. Anchor it to a window and a fill is
-- trimmed where the two overlap; anchor it to the fill and the fill becomes the
-- shape. Every masking helper here is one of those two.
--
-- The sentinel is set INSIDE the attach, not after it. Setting it regardless
-- meant a region without AddMaskTexture was recorded as done, the caller was
-- told it succeeded, and a later retry short-circuited for ever on a texture
-- that had never been masked at all.
local function MaskTexture(frame, tex, anchor, size)
    if not AltStable.SkinIsGlass() then return false end
    if not frame or not tex or not anchor or not frame.CreateMaskTexture then
        return false
    end
    if tex._skinMasked then return true end
    if not tex.AddMaskTexture then return false end

    local S = Glass.SIZES[size or "large"]
    -- One mask per frame per anchor. The window case reuses `_skinMask`, which
    -- several textures on one panel can share; a texture masked to ITSELF needs
    -- its own, because the shape is different for each.
    local mask
    if anchor == tex then
        mask = Glass.Mask(frame, S.mask, S.maskMargin, 0, tex)
    else
        frame._skinMask = frame._skinMask
            or Glass.Mask(frame, S.mask, S.maskMargin, 0, anchor)
        mask = frame._skinMask
    end
    tex:AddMaskTexture(mask)
    tex._skinMasked = true
    return true
end

-- A background fill for a panel that reaches into the window's rounded corners.
--
-- This is the whole reason phase 1 could not be "the window and nothing else".
-- The title bar, the sidebar, the totals bar and every plugin panel that anchors
-- to BOTTOMRIGHT (0, 1) sits flush to the frame edge, so a rounded body behind
-- them is a rounded body with its corners drawn straight back on.
--
-- Returns true when it painted the fill, false when the caller should use its
-- own ApplyBGOnly as before.
--
-- A BACKDROP CANNOT BE MASKED. ApplyBGOnly paints through SetBackdrop, which is
-- not a texture, so a corner-owning panel cannot simply keep its backdrop and
-- gain a mask - under glass the fill has to BE a texture. That is the whole
-- reason this function exists rather than a mask-only helper.
function AltStable.SkinPanelFill(frame, window, c)
    if not AltStable.SkinIsGlass() then return false end
    if not frame or not window or not frame.CreateTexture then return false end

    local fill = frame._skinFill
    if not fill then
        fill = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
        fill:SetAllPoints(frame)
        frame._skinFill = fill
    end
    -- The caller's colour is the FLAT palette entry, kept for the flat path and
    -- deliberately ignored here: see SkinPaneColor.
    local pane = AltStable.SkinPaneColor()
    fill:SetColorTexture(pane[1], pane[2], pane[3], pane[4])

    local S = Glass.SIZES.large
    -- Masked to the WINDOW's shape, not its own. A mask anchored to the fill
    -- would round that fill into a separate capsule floating inside the glass;
    -- anchored to the window, it clips the fill exactly where the two overlap -
    -- which is what a corner needs and what a border would get wrong.
    --
    -- The mask is owned by `frame`, because a mask only affects textures of the
    -- frame that created it. That is why this cannot be done once on the window
    -- and why every corner-owning panel needs its own call.
    -- Attached ONCE, through the shared helper: AddMaskTexture appends, and the
    -- Raids tab re-paints its fills from ApplyTheme on every theme change, so a
    -- second call is a real path rather than a defensive one.
    MaskTexture(frame, fill, window, "large")
    return true
end

-- The same clipping for a panel that ALREADY paints with a texture rather than
-- a backdrop, so there is nothing to replace - only to clip. Options is the one
-- that does this today.
function AltStable.SkinClipTexture(frame, tex, window)
    return MaskTexture(frame, tex, window, "large")
end

-- The title band.
--
-- Two problems in one, and the first is mine: the bar paints an OPAQUE fill
-- flush to (0, 0), so under glass it owned both top corners and drew them
-- square - listed as a corner owner in the plan and then not wired, which is
-- the bug the plan existed to prevent.
--
-- The second is what it should look like instead. A darker band across the top
-- of a translucent window reads as a lid sitting on the glass; the material's
-- own body already has a top-down wash saying "light falls from above", and the
-- title band wants to agree with it rather than fight it. So it becomes a
-- LIGHTER band, brightest at the top edge, and the world shows through it more
-- than through the body below - which is what makes it read as the same slab of
-- glass, caught by the light, rather than as a separate strip.
--
-- White at low alpha rather than a grey: a grey light enough to brighten the
-- body also greys out whatever is behind it, and the point is that the scene
-- still shows through.
function AltStable.SkinTitleBand(bar, window, bg, sep)
    if not AltStable.SkinIsGlass() then return false end
    if not bar or not window or not bg then return false end

    -- The reflective skin lights the header with the shell's own reflection
    -- (Glass.Reflect, fitted to this bar), so the band steps aside rather than
    -- doubling it, and the divider is fainter: the recipe avoids strong lines
    -- inside the glass.
    if AltStable.Skin().reflective then
        bg:Hide()
        if sep then sep:SetColorTexture(1, 1, 1, 0.08) end
        return true
    end

    -- SetColorTexture then SetGradient: the colour is the canvas the gradient
    -- multiplies, so a gradient on an unpainted texture shows nothing.
    bg:SetColorTexture(1, 1, 1, 1)
    bg:SetGradient("VERTICAL",
        CreateColor(1, 1, 1, 0.05),   -- VERTICAL: min is the BOTTOM
        CreateColor(1, 1, 1, 0.16))   -- and max the top, where the light lands
    AltStable.SkinClipTexture(bar, bg, window)

    -- The divider was pure black, which is a hard line across a light band.
    -- White at low alpha reads as the edge of the slab instead of a gap in it.
    if sep then sep:SetColorTexture(1, 1, 1, 0.14) end
    return true
end

-- A navigation button's state fill.
--
-- ONE function for what used to be four pairs of SetBackdropColor spread over
-- SwitchSection, the button's own hover handlers and the plugin button's copy
-- of both. They have to go through one place, because under glass the fill is
-- not a backdrop any more and any site still calling SetBackdropColor would
-- quietly paint a square that is no longer there - or worse, still there.
--
-- Under flat this IS the old call, so nothing changes.
--
-- Note the mask is anchored to the PILL, the opposite of SkinPanelFill. There
-- the fill had to be trimmed by a shape it overlapped; here the fill IS the
-- shape, and a rounded selection is the point rather than a side effect.
local PILL = { left = 4, right = -6, top = -3, bottom = 3 }

function AltStable.SkinButtonFill(btn, r, g, b, a)
    if not btn then return end
    if not AltStable.SkinIsGlass() then
        if btn.SetBackdropColor then btn:SetBackdropColor(r, g, b, a or 1) end
        return
    end

    local t = btn._skinState
    if not t then
        t = btn:CreateTexture(nil, "BACKGROUND", nil, -2)
        t:SetPoint("TOPLEFT", btn, "TOPLEFT", PILL.left, PILL.top)
        t:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", PILL.right, PILL.bottom)
        -- The SMALL set: these buttons are 52px tall, over the ~40px the
        -- material documents for it, so this is a deliberate tighter radius -
        -- a rounded rectangle rather than a capsule, which is what a nav item
        -- wants anyway.
        local S = Glass.SIZES.small
        btn._skinStateMask = Glass.Mask(btn, S.mask, S.maskMargin, 0, t)
        t:AddMaskTexture(btn._skinStateMask)
        btn._skinState = t
    end
    t:SetColorTexture(r, g, b, a or 1)
    -- Hidden rather than painted transparent, so an idle button costs nothing
    -- and so "is anything selected" is answerable.
    t:SetShown((a or 1) > 0.01)
end

-- The accent-tinted selection, and the hover.
--
-- The accent rather than a fixed colour, so this follows the existing
-- dark/class choice: gold by default, your class colour under the class theme.
-- Low alpha, because a saturated pill on translucent glass reads as a sticker.
function AltStable.SkinButtonActive(btn)
    local r, g, b = AltStable.GetAccentRGB()
    if AltStable.SkinIsGlass() then
        -- 0.15, down a third from the 0.22 first tried in game, where it read
        -- as a flat mustard block rather than a tint: at this strength enough
        -- charcoal shows through that it stays part of the glass.
        --
        -- The label stays GOLD. It was briefly turned white, on the same
        -- argument that made the title white - the pill already carries the
        -- accent - but that was treating the symptom. The label was hard to
        -- read because the pill was too strong, and with the pill corrected the
        -- gold reads fine and the accent keeps meaning one thing throughout.
        -- The title is a different case: nothing sits behind it to say what it
        -- is, so there the accent was competing rather than reinforcing.
        AltStable.SkinButtonFill(btn, r, g, b, 0.15)
    else
        AltStable.SkinButtonFill(btn, unpack(AltStable.C.BG_BTN_ACTIVE))
    end
end

function AltStable.SkinButtonHover(btn)
    if AltStable.SkinIsGlass() then
        AltStable.SkinButtonFill(btn, 1, 1, 1, 0.10)
    else
        AltStable.SkinButtonFill(btn, unpack(AltStable.C.BG_BTN_HOVER))
    end
end

function AltStable.SkinButtonIdle(btn)
    AltStable.SkinButtonFill(btn, unpack(AltStable.C.BG_BTN_IDLE))
end

-- The addon's slim scrollbar, over a list that has more to show: a Slider with
-- a faint track and a light thumb. The caller places it, sets its range and
-- shows it only when there is something to scroll.
function AltStable.MakeScrollBar(parent, width)
    local bar = CreateFrame("Slider", nil, parent)
    width = width or 10
    bar:SetWidth(width)
    bar:SetOrientation("VERTICAL")
    bar:SetValueStep(1)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(1, 1, 1, 0.05)
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(1, 1, 1, 0.28)
    thumb:SetSize(width, 32)
    bar:SetThumbTexture(thumb)
    bar:Hide()
    return bar
end

-- An INACTIVE navigation label.
--
-- TEXT_DIM is 0.50, chosen against a near-black panel. On glass, with the world
-- behind it, 0.50 stops reading as "not selected" and starts reading as
-- "disabled" - which is what an outside eye said about the first screenshots.
-- Brighter under glass, unchanged under flat.
function AltStable.SkinNavDim()
    if AltStable.SkinIsGlass() then return 0.78, 0.78, 0.80 end
    return unpack(AltStable.C.TEXT_DIM)
end

-- The left accent stripe. It runs the full height of the button hard against
-- its left edge, so over a rounded selection it cuts straight across both
-- corners. The pill carries the accent now, so under glass the stripe steps
-- aside rather than being redrawn.
function AltStable.SkinStripe(stripe, show, r, g, b)
    if not stripe then return end
    if AltStable.SkinIsGlass() then stripe:Hide(); return end
    if show then
        stripe:SetColorTexture(r, g, b, 1)
        stripe:Show()
    else
        stripe:Hide()
    end
end

-- The window title.
--
-- White on glass, the accent on flat. The accent title was gold on near-black,
-- where gold is the brightest thing in the window and reads as the heading. On
-- a light translucent band it competes with the sidebar's selected item, which
-- is also the accent - two golds at the top of the window saying different
-- things. White is the quieter of the two and leaves the accent meaning
-- "selected".
function AltStable.SkinTitleColor()
    if AltStable.SkinIsGlass() then return unpack(AltStable.C.TEXT_BRIGHT) end
    return AltStable.GetAccentRGB()
end

-- A floating popup's body, which is DENSER than the window's.
--
-- The window is a big surface you look at; a toast is a small one you have to
-- read, once, while something moves behind it - and it is replacing a backdrop
-- that was 0.95 opaque. Dropping straight to the window's tint would take most
-- of the backing out from under class-coloured names and a grey dismiss hint,
-- and a text shadow does not put that back.
--
-- Still translucent, so it is still glass, and it darkens with the preset.
function AltStable.SkinPopupTint()
    return AltStable.Skin().popup
end

-- The colour of a TAB's background.
--
-- Raids and Warband have had this since the corner work, because their panels
-- reach the window edge and had to be repainted as textures to be clipped -
-- and repainting them meant using the pane colour. The Roster and Options
-- never did, so two tabs showed the material and two were opaque rectangles
-- sitting inside it. Same window, same skin, different answer depending on
-- which tab you were looking at.
--
-- The flat value is returned unchanged under flat, so a caller can use this
-- unconditionally instead of branching at every site.
function AltStable.SkinTabBG()
    if AltStable.SkinIsGlass() then return unpack(AltStable.SkinPaneColor()) end
    return unpack(AltStable.C.BG_MAIN)
end

-- THE READING SURFACE, and the two overlays that mark rows out on it.
--
-- SkinDataColor is the surface's colour, opaque: what a popup over the sheet
-- uses to hide the rows behind it. The backing a tab's table sits on is that
-- colour at the player's Backing opacity (#639, Options > Appearance): see
-- SkinBackingColor, below. What follows is why the base is opaque, and why
-- the slider stops at "slightly" translucent.
--
-- Opaque, on purpose, and that is the decision this whole section exists to
-- make rather than inherit. The window has no blur available to it, so what
-- shows through a translucent table is the world moving SHARP behind twenty-one
-- rows of small text read at a glance. Glass is for the chrome; the table is
-- somewhere to read. If a visibly translucent body is ever wanted, this is the
-- one alpha to lower - 0.92 to 0.96 first, and judged while the camera is
-- MOVING rather than in a still shot, which is the condition it fails in.
--
-- The table was already opaque before any of this, but by accident: the row
-- colours were the flat theme's and nobody had chosen them for a glass window.
-- The difference is that the surface is now ONE texture that belongs to the
-- skin, and the rows are overlays on it rather than twenty-one opaque bands
-- each repainting the whole width in a colour from another palette.
--
-- AND NO SHADOWS OF OURS ON THE TABLE. The cells' font (GameFontHighlightSmall)
-- already carries the client's own 1-pixel shadow. A heavier one (SkinText, for
-- the popups and toasts) doesn't keep small text readable against a scene that
-- moves behind it: the surface does. A low Backing costs that, and its hint in
-- Options says so (#702).
--
-- The lifts are white at low alpha, which is not the same arithmetic as the
-- absolute greys they replace: a white overlay at `s` over a surface at `C`
-- lands at `C + s(1 - C)`, so the step shrinks as the surface brightens. Over
-- these near-black surfaces the values below reproduce the old spacing to
-- within a thousandth, and the test asserts that rather than the alphas.
local STRIPE_LIFT, GROUP_LIFT, HEADER_LIFT = 0.035, 0.075, 0.053

function AltStable.SkinDataColor()
    -- The same question its siblings ask, not "does this preset name a colour".
    -- SkinIsGlass is `material and Glass ~= nil`, so if the material failed to
    -- load every other path falls back to the flat palette while this one would
    -- have gone on handing out a glass surface nothing else agreed with.
    if not AltStable.SkinIsGlass() then return AltStable.C.BG_ROW_ODD end
    return AltStable.Skin().data or AltStable.C.BG_ROW_ODD
end

-- THE BACKING (#639, #534's "one slightly translucent smoked backing beneath
-- the full sheet"): the reading surface at the player's opacity, under every
-- tab's table and its column header. AltStable's own, also while following
-- Glass UI: the suite never paints our backing (state.own.backing).
--
-- No API reads the pixels behind the window, so nothing can pick the value
-- for the scene: the player does. The default, 95%, was picked in game
-- (owner, 2026-12-18, Orgrimmar at 50-100%): below 90% the world's name text
-- reads inside the rows, and the brightest places are worse. Not in the settings sync: an
-- appearance group sent by an older build would stamp it back.
--
-- The floor is 50%: below that the rows' small text is read against the world
-- more than against the surface, and a shadow doesn't make up for it (above).
-- Flat is untouched, as everywhere in this file.
AltStable.BACKING = { default = 0.95, min = 0.5, max = 1.0, step = 0.05 }

function AltStable.BackingOpacity()
    local B = AltStable.BACKING
    local v = AltStableConfig and tonumber(AltStableConfig.backingOpacity)
    if not v then return B.default end
    return math.max(B.min, math.min(B.max, v))
end

function AltStable.SkinBackingColor()
    local d = AltStable.SkinDataColor()
    if not AltStable.SkinIsGlass() then return d end
    return { d[1], d[2], d[3], (d[4] or 1) * AltStable.BackingOpacity() }
end

-- Every texture painted as the backing, so a slider change repaints them all
-- at once. Weak: a texture the client let go of is not kept alive here.
local backed = setmetatable({}, { __mode = "k" })

-- `kind`: "header" for a column header band, else the table's surface.
function AltStable.PaintBacking(tex, kind)
    if not (tex and tex.SetColorTexture) then return end
    backed[tex] = kind or "data"
    if kind == "header" then
        tex:SetColorTexture(AltStable.SkinHeaderBand())
    else
        tex:SetColorTexture(unpack(AltStable.SkinBackingColor()))
    end
end

-- Saved (to the step, within the bounds; the default saves as nothing) and
-- painted at once: the backing is a plain colour, so unlike the skin it
-- needs no reload.
function AltStable.SetBackingOpacity(v)
    local B = AltStable.BACKING
    v = tonumber(v) or B.default
    v = math.floor(v / B.step + 0.5) * B.step
    v = math.floor(v * 100 + 0.5) / 100   -- 0.7, not 0.7000000000000001, on disk
    v = math.max(B.min, math.min(B.max, v))
    if math.abs(v - B.default) < 1e-6 then v = nil end
    if AltStable.SetConfigValue then AltStable.SetConfigValue("backingOpacity", v)
    elseif AltStableConfig then AltStableConfig.backingOpacity = v end
    for tex, kind in pairs(backed) do AltStable.PaintBacking(tex, kind) end
    return AltStable.BackingOpacity()
end

-- The alternating band. Flat keeps its two absolute greys; under glass the odd
-- row is the surface itself, untouched, and only the even one is painted.
function AltStable.SkinRowStripe(index)
    if not AltStable.SkinIsGlass() then
        local c = (index % 2 == 0) and AltStable.C.BG_ROW_EVEN or AltStable.C.BG_ROW_ODD
        return c[1], c[2], c[3], c[4]
    end
    if index % 2 == 0 then return 1, 1, 1, STRIPE_LIFT end
    return 0, 0, 0, 0
end

-- The realm band, which is the same idea one step stronger.
function AltStable.SkinGroupBand()
    if not AltStable.SkinIsGlass() then return unpack(AltStable.C.BG_GROUP) end
    return 1, 1, 1, GROUP_LIFT
end

-- The COLUMN HEADER, which labels the table and therefore belongs to it.
--
-- The last flat-palette colour left inside the reading area: a neutral 0.11
-- chosen against the old charcoal body, sitting between a glass title bar and a
-- table whose surface now comes from the skin, and reading warm against the
-- rows it labels. The same drift as the Roster's hand-rolled 0.05/0.05/0.06,
-- and the last of it.
--
-- Lifted from the reading surface rather than from the pane, even though the
-- window material is what is actually behind it: these are column labels in
-- small text, and they belong to the table. As opaque as the backing (#639):
-- one surface from the header to the footer, as #534 asks.
function AltStable.SkinHeaderBand()
    if not AltStable.SkinIsGlass() then return unpack(AltStable.C.BG_HEADER) end
    local d = AltStable.SkinDataColor()
    local function lift(c) return c + HEADER_LIFT * (1 - c) end
    return lift(d[1]), lift(d[2]), lift(d[3]), AltStable.SkinBackingColor()[4]
end

------------------------------------------------------------
-- The SHARED tooltip, and only while it is ours
------------------------------------------------------------
-- GameTooltip belongs to everybody. Restyling it outright would repaint the
-- game's own tooltips and every other addon's, which is why this was left
-- alone twice while the rest of the window was done - a glass box over a
-- quest reward is not our call to make.
--
-- So the material goes on only while WE own the tooltip, and comes off the
-- moment we do not. Ownership is read from the tooltip itself and walked up
-- the parent chain to a marked root, so no call site changes: the sheet's
-- twenty-two SetOwner sites, the plugins' and the menu's all keep working as
-- they are.
--
-- THE FAILURE THAT MATTERS is not getting the material on - it is failing to
-- take it off. The stock border is hidden by alpha while ours is up, so an
-- error midway, or an owner change without a hide, would leave every tooltip
-- in the game borderless until a reload. Hence:
--
--   * ONE idempotent reconcile, called from OnShow, from a post-hook on
--     SetOwner (a tooltip can change hands while visible, with no hide in
--     between) and from OnHide. Every path asks the same question.
--   * The restore is recorded BEFORE the change that needs restoring, so a
--     failure between them still has a way back.
--   * What we put back is the alpha we found, not an assumed 1, and only if
--     it is still the 0 we set - if another addon has moved it since, it has
--     an opinion and we do not fight over it.
--
-- Comparison tooltips (ShoppingTooltip1/2) are separate frames and stay stock,
-- deliberately: they appear beside an item tooltip that is usually not ours.
--
-- NineSlice is where an 11.x client keeps the tooltip's border. Every access
-- here is guarded, so on a client that does not have it the material simply
-- does not go on rather than erroring on a frame everyone shares.
local tip = { applied = false, saved = nil, hookedLevel = {} }

function AltStable.MarkTooltipHost(frame)
    if frame then frame.__altstableHost = true end
end

local function OwnedByUs(tt)
    local owner = tt.GetOwner and tt:GetOwner()
    local hops = 0
    while owner and hops < 8 do
        if owner.__altstableHost then return true end
        owner = owner.GetParent and owner:GetParent() or nil
        hops = hops + 1
    end
    return false
end

-- A FIXED-LENGTH list walked numerically. `ipairs` stops at the first nil, so
-- a missing region would have hidden the walk itself - leaving g.top, which
-- carries the rim, drawn over somebody else's tooltip. The per-part guards
-- below say nils are expected; ipairs made them unreachable.
local TIP_PART_KEYS = { "shadow", "backing", "tint", "grain", "wash", "top" }

-- THE TOOLTIP'S BACKING. The material alone is the popup body (0.55 on clear),
-- and the stock body it replaces is opaque (SharedTooltip_SetBackdropStyle
-- sets the NineSlice centre to alpha 1). Over the world that reads; over the
-- Warband grid, bright item icons and their counts read straight through the
-- item's name and the per-character lines (the owner's screenshot, 2026-11-12).
-- A tooltip opens over other UI as a rule, so it takes Glass UI's answer for
-- exactly that case: the suite's backing colour (Suite.BACKING) at the window
-- floor (Theme.WINDOW_BACKING, 0.93, set after RestedXP's guide text read
-- through the merchant), under the glass's own tint, wash and rim. Not the
-- quest tracker's 0.35: that one sits over the world, and with the tint it is
-- the ~50% this replaces.
AltStable.TOOLTIP_BACKING = { 0.04, 0.05, 0.07, 0.93 }

-- THE OPTIONS PAGES' SURFACE. Opaque: at the tooltip's 0.93 a city's huge
-- nameplates still read through the settings (#327 screenshots). The
-- tooltip's colour was near black once opaque, so a lighter charcoal of the
-- same cool cast, closer to the Pearl glass around it.
AltStable.OPTIONS_BACKING = { 0.10, 0.11, 0.13, 1 }

local function ForEachTipPart(g, fn)
    if not g then return end
    for i = 1, #TIP_PART_KEYS do
        local part = g[TIP_PART_KEYS[i]]
        if part then fn(part) end
    end
end

local function RestoreTooltip(tt)
    if not tip.applied then return end

    -- THE FRAME WE RECORDED FROM, or nothing. The saved alpha belongs to one
    -- tooltip; writing it onto a different one puts a number back where it was
    -- never taken from AND clears the record, so the frame we actually dimmed
    -- keeps a hidden border with nothing left saying we hid it. That is the
    -- unrecoverable case this whole section is built to avoid, so it refuses
    -- rather than guessing.
    if tip.host and tt ~= tip.host then return end

    -- THE BORDER GOES BACK FIRST, before the flag that guards this and before
    -- our own regions come off. Hiding first and restoring after put the one
    -- irreversible step last: anything throwing in between left the border
    -- hidden AND `applied` false, so every later restore early-returned and
    -- every tooltip in the game - the client's own and every other addon's -
    -- stayed borderless until a reload. That is the exact outcome this section
    -- exists to prevent, and the order defeated it.
    -- TYPE, as the apply side checks it: a frame that answers every unknown
    -- field with something callable makes this truthy and errors on the index.
    local ns = tt and tt.NineSlice
    if type(ns) == "table" and type(ns.SetAlpha) == "function" and tip.saved ~= nil then
        -- Only if it is still ours to give back.
        if type(ns.GetAlpha) ~= "function" or ns:GetAlpha() == 0 then
            ns:SetAlpha(tip.saved)
        end
    end

    ForEachTipPart(tip.g, function(part) if part.Hide then part:Hide() end end)
    tip.applied = false
    tip.saved = nil
end

local function ApplyTooltip(tt)
    if tip.applied then return end

    -- THE BORDER CONTAINER FIRST, before anything is built.
    --
    -- NineSlice is where an 11.x client keeps the tooltip's border, and that is
    -- unverified here. Checking it only at the point of hiding meant the
    -- unsupported client got the WORST of both: the material created and shown,
    -- over a stock border still fully drawn, because only the hide was skipped.
    -- The promise is that an unrecognised tooltip is left alone, so the check
    -- belongs before the material exists rather than after.
    --
    -- Readable as well as writable: a border we cannot read the alpha of is one
    -- we cannot put back, which is the half that can hurt.
    --
    -- A TYPE check, not a truthiness one. A frame that answers every unknown
    -- field with something callable - which the test harness does, and which
    -- is the same shape as the client's "a function in the dump is not a
    -- working function" - makes `if tt.NineSlice then` true for a tooltip that
    -- has no border container at all, and the next index errors on a frame
    -- every addon shares.
    local ns = tt.NineSlice
    if type(ns) ~= "table" then return end
    if type(ns.SetAlpha) ~= "function" or type(ns.GetAlpha) ~= "function" then return end

    if not tip.g then
        local g = AltStable.SkinWindow(tt, "small")
        -- BACKGROUND -7: over the material's shadow (-8), under its tint (-6),
        -- masked to the glass's rounded corners. See TOOLTIP_BACKING.
        if g and type(tt.CreateTexture) == "function" then
            local b = tt:CreateTexture(nil, "BACKGROUND", nil, -7)
            b:SetAllPoints(tt)
            if g.mask and b.AddMaskTexture then b:AddMaskTexture(g.mask) end
            local c = AltStable.TOOLTIP_BACKING
            b:SetColorTexture(c[1], c[2], c[3], c[4])
            g.backing = b
        end
        tip.g = g
    end
    if not tip.g then return end
    -- Recorded FIRST, and the flag with it: everything after this point is
    -- undoable even if it does not finish.
    tip.saved = ns:GetAlpha()
    tip.host = tt
    tip.applied = true
    ns:SetAlpha(0)
    ForEachTipPart(tip.g, function(part) if part.Show then part:Show() end end)
end

function AltStable.ReconcileTooltip()
    local tt = _G.GameTooltip
    if not tt then return end
    local ours = AltStable.SkinIsGlass()
        and (not tt.IsShown or tt:IsShown())
        and OwnedByUs(tt)
    if not ours then return RestoreTooltip(tt) end

    ApplyTooltip(tt)

    -- RE-PINNED HERE, not inside the apply. Glass.Apply sets the rim's frame
    -- level from the host's at creation, and this host is shared: the client
    -- and other addons raise tooltips to keep them above their owner. The case
    -- this exists for is a raise while our material is ALREADY up - and the
    -- apply returns early when it is, so putting the call in there covered only
    -- a fresh hover and left the very scenario it was written for. The test
    -- passed because it hid the tooltip before raising it.
    --
    -- Reconcile runs on every SetOwner in the game, so this is the frequent
    -- path and it is one comparison plus a SetPoint when nothing has moved.
    if tip.applied and AltStable.SkinRelevel then AltStable.SkinRelevel(tt) end
end

function AltStable.InstallTooltipSkin()
    local tt = _G.GameTooltip
    if not tt or tip.hooked then return false end
    if not AltStable.SkinIsGlass() then return false end
    -- The host this is being hooked to, which is what the restore state below
    -- belongs to. See RestoreTooltip.
    tip.host = tt
    -- TWO MECHANISMS, TRACKED APART. A count of both together reported success
    -- when one worked - and the flag is permanent, so a client with HookScript
    -- but no hooksecurefunc would have been left for the session without the
    -- SetOwner hook, which is the one the section says OnShow alone never sees.
    -- Each is installed only if missing, so a retry cannot double-hook.
    if not tip.hookedScripts and type(tt.HookScript) == "function" then
        tt:HookScript("OnShow", AltStable.ReconcileTooltip)
        tt:HookScript("OnHide", function() RestoreTooltip(tt) end)
        tip.hookedScripts = true
    end
    -- A tooltip can change hands WITHOUT hiding - the client reuses one frame,
    -- and the next owner may be a quest giver. That is the state an OnShow hook
    -- alone never sees.
    -- TYPE, not truthiness - the same check the border container gets twenty
    -- lines up. hooksecurefunc RAISES on a target that is not a function, and
    -- this runs in the middle of building the window: an error here left the
    -- sheet half-built for the session, because CreateFrameIfNeeded early-
    -- returns on a frame that exists.
    if not tip.hookedOwner
        and type(hooksecurefunc) == "function"
        and type(tt.SetOwner) == "function" then
        hooksecurefunc(tt, "SetOwner", AltStable.ReconcileTooltip)
        tip.hookedOwner = true
    end

    -- AND THE LEVEL ITSELF, which is the only way the raise scenario is ever
    -- observed. Nothing fires when another addon calls Raise() or
    -- SetFrameLevel() on a tooltip that is already shown: OnShow has run,
    -- OnHide has not, and SetOwner is not involved. Re-levelling from the
    -- reconcile only repaired it on the NEXT hover, which means the hover
    -- somebody is actually looking at keeps a rim underneath its own host.
    --
    -- Safe to re-enter: SkinRelevel writes to the rim's own frame, never to
    -- this one, so the hook cannot call itself.
    for _, method in ipairs({ "SetFrameLevel", "Raise" }) do
        if not tip.hookedLevel[method]
            and type(hooksecurefunc) == "function"
            and type(tt[method]) == "function" then
            hooksecurefunc(tt, method, function()
                if tip.applied and tip.host == tt and AltStable.SkinRelevel then
                    AltStable.SkinRelevel(tt)
                end
            end)
            tip.hookedLevel[method] = true
        end
    end

    tip.hooked = tip.hookedScripts and tip.hookedOwner or false
    return tip.hooked
end

AltStable._test = AltStable._test or {}
AltStable._test.TooltipState = function() return tip end

-- A PLATE on the material, for a panel with no reading surface.
--
-- The Raids grid is not the sheet's table: its rows are separated cards with
-- raid art, laid on the panel with the material showing between them, and a
-- plugin section hides the reading surface along with the viewports. So the
-- lift-on-a-surface pair above has nothing to lift from here, and a card has to
-- be a colour in its own right.
--
-- Opaque, for the same reason the table is: these carry small text over a
-- window with the world moving behind it.
--
-- WHAT "BRIGHTER THAN THE PANEL" CAN AND CANNOT MEAN HERE, because the obvious
-- claim is not deliverable and saying it anyway is how the figure box shipped
-- wrong twice.
--
-- The panel is translucent, so what it reaches depends on the world: its floor,
-- over black scenery, is `alpha x colour`, and its CEILING, over white, is
-- `alpha x colour + (1 - alpha)` - about 0.41 under clear. An opaque card that
-- beat the ceiling would have to be a mid-grey plate, which is not this UI. So:
--
--   * the card is guaranteed brighter than the panel's FLOOR, by a margin, so
--     it never sinks into the panel over dark scenery - which is the common
--     case and the one that would read as broken;
--   * over bright scenery the panel WILL lift past it, and the cards then read
--     as darker plates rather than raised ones. That is accepted, because these
--     carry text and legible text beats a consistent illusion of depth.
--
-- The alternative - a translucent card riding on the panel, always brighter by
-- construction - was considered and dropped: it puts the text on a surface that
-- moves with the world, which is the thing the table's own decision refuses.
local CARD_LIFT, CARD_HEADER_LIFT = 0.075, 0.10

local function PlateOver(base, lift)
    local function up(c) return math.min(1, c + lift * (1 - c)) end
    return up(base[1]), up(base[2]), up(base[3]), 1
end

-- A row card.
function AltStable.SkinCardColor()
    if not AltStable.SkinIsGlass() then return unpack(AltStable.C.BG_RAID_ROW) end
    return PlateOver(AltStable.SkinPaneColor(), CARD_LIFT)
end

-- The column header above them. It matches a card under glass, because that is
-- how this grid has always read - but NOT under flat, where it was an opaque
-- neutral 0.11 and the rows were a translucent 0.11/0.11/0.14. Folding those
-- two into one value turned the flat header 8% translucent and blue-shifted,
-- which is a change to the path that is supposed to be untouched.
function AltStable.SkinCardHeaderColor()
    if not AltStable.SkinIsGlass() then return unpack(AltStable.C.BG_HEADER) end
    return PlateOver(AltStable.SkinPaneColor(), CARD_LIFT)
end

-- The group header that separates them, a step above both.
function AltStable.SkinCardGroupColor()
    if not AltStable.SkinIsGlass() then return unpack(AltStable.C.BG_GROUP) end
    return PlateOver(AltStable.SkinPaneColor(), CARD_HEADER_LIFT)
end

-- A WELL cut into the panel, and the hairline round it.
--
-- The figure box on the character sheet is the one that exists, and it was two
-- absolute numbers: a 0.03/0.03/0.04 fill inside a 0.16/0.16/0.18 border. Under
-- clear that is a well in a 0.04/0.05/0.07 pane. Under smoked it IS the pane -
-- the same three channels - so the inset stopped being an inset and the box was
-- carried entirely by a one-pixel border.
--
-- Two guarantees rather than two numbers:
--
-- The well is OPAQUE, so unlike the pane around it nothing of the world comes
-- through. That matters more than the fill value: the pane is translucent, so
-- over bright scenery it lifts well clear of the well and over dark scenery it
-- drops to meet it. An absolute fill is legible or not depending on where you
-- happen to be standing, which is the failure mode glass invites.
--
-- And the hairline is lifted clear of BOTH, so the box keeps an outline
-- whatever is behind the window. It is one pixel; it has to be bright.
--
-- Both are derived from the pane, so a fourth preset cannot land a well on its
-- own panel colour the way smoked did.
--
-- Derived through the pane's ALPHA, not just its colour. The pane is what you
-- see it over: its floor, over black scenery, is `alpha x colour`, and that is
-- what the well has to beat - comparing against the nominal colour compares
-- against a surface that is never on screen. Scaling the nominal value alone
-- held for the two presets that exist and inverted below alpha 0.5: an opaque
-- well came out BRIGHTER than the translucent panel it was cut into, which is
-- this whole failure class with the sign flipped.
local WELL_DARKEN, HAIRLINE_LIFT = 0.5, 0.22

function AltStable.SkinWellColor()
    if not AltStable.SkinIsGlass() then return 0.03, 0.03, 0.04, 1 end
    local p = AltStable.SkinPaneColor()
    local k = p[4] * WELL_DARKEN
    return p[1] * k, p[2] * k, p[3] * k, 1
end

-- CLAMPED, so the guarantee lives in the code and not only in the suite.
--
-- What the clamp cannot do is invent a dark hairline for a light pane: lifting
-- a 0.85 panel by 0.22 saturates to white and the outline disappears into it.
-- No preset here is light, so this is deliberately not handled - and the test
-- asserts the lift survives, which is what fails the day somebody writes one,
-- rather than a helper quietly shipping a border you cannot see.
function AltStable.SkinWellEdgeColor()
    if not AltStable.SkinIsGlass() then return 0.16, 0.16, 0.18, 1 end
    local p = AltStable.SkinPaneColor()
    local function lift(c) return math.min(1, c + HAIRLINE_LIFT) end
    return lift(p[1]), lift(p[2]), lift(p[3]), 1
end

-- Round a texture that IS the shape - a menu entry's hover fill, say - rather
-- than one trimmed by something else.
--
-- The mask is anchored to the TEXTURE, the opposite of SkinClipTexture's, which
-- anchors to the window so the fill is cut where the two overlap. That one
-- difference is the whole difference, so this shares its implementation rather
-- than being a third near-copy of it: the two used to differ only in the size
-- set, the anchor and the name of the sentinel field - and getting that third
-- difference wrong is what let this one mark a texture as done when the attach
-- had not happened.
--
-- Deliberately not the nav painter: that insets 6px vertically, which on a 17px
-- menu entry leaves an 11px fill floating in the row, and its flat path paints
-- a BACKDROP where a menu entry paints a texture on a plain Button.
--
-- The small set's slice margins are 8px against a 17px entry, so the corners
-- squeeze rather than round fully. GLASS-MATERIAL.md §6 records that as
-- rendering fine, and a tighter radius is what a dense menu wants anyway.
function AltStable.SkinRoundTexture(frame, tex)
    return MaskTexture(frame, tex, tex, "small")
end

-- Text that is now sitting on glass with the world behind it.
-- GLASS-MATERIAL.md §6: a shadow is not decoration here, it is what keeps a
-- label legible when something bright passes behind it.
function AltStable.SkinText(fs)
    if not AltStable.SkinIsGlass() then return end
    if not fs or not fs.SetShadowOffset then return end
    fs:SetShadowOffset(1, -1)
    fs:SetShadowColor(0, 0, 0, 0.9)
end

-- A soft dark patch under a title's words: a bright scene or the glass's own
-- glare runs straight through the title band, and a shadow alone left the words
-- hard to read (#702). Only as wide as the words, fading out at both ends, so
-- the rest of the band stays the light glass it is. `fs` has its LEFT edge where
-- its words start. Called again whenever the words change.
--   height  the patch's, centred on the words
--   layer   the texture's { layer, sublevel } on `parent`
--   clip    called once with each texture, to mask it to the window's corners
local SCRIM = { alpha = 0.5, fadeL = 10, fadeR = 28 }
AltStable.SCRIM = SCRIM
function AltStable.SkinTextScrim(fs, parent, height, layer, clip)
    if not AltStable.SkinIsGlass() then return end
    local s = fs._scrim
    if not s then
        s = {}
        for i, key in ipairs({ "left", "mid", "right" }) do
            local t = parent:CreateTexture(nil, layer[1], nil, layer[2])
            t:SetHeight(height)
            t:SetColorTexture(1, 1, 1, 1)   -- the canvas the gradient multiplies
            local from, to = i == 1 and 0 or SCRIM.alpha, i == 3 and 0 or SCRIM.alpha
            t:SetGradient("HORIZONTAL", CreateColor(0, 0, 0, from), CreateColor(0, 0, 0, to))
            if clip then clip(t) end
            s[key] = t
        end
        s.left:SetWidth(SCRIM.fadeL)
        s.right:SetWidth(SCRIM.fadeR)
        s.mid:SetPoint("LEFT", fs, "LEFT", 0, 0)
        s.left:SetPoint("RIGHT", s.mid, "LEFT", 0, 0)
        s.right:SetPoint("LEFT", s.mid, "RIGHT", 0, 0)
        fs._scrim = s
    end
    local w = (fs:GetText() or "") ~= "" and tonumber(fs:GetStringWidth()) or 0
    s.mid:SetWidth(math.max(1, w))
    for _, t in pairs(s) do t:SetShown(w > 0) end
end
