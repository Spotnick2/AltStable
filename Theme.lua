------------------------------------------------------------
-- AltStable/Theme.lua
--
-- ElvUI-inspired neutral dark palette and theming system.
-- Loaded before every other UI file (via .toc; only Compat.lua precedes it)
-- so they can all use it.
--
-- Dark theme: pure charcoal/black — NO blue or purple tints.
--   ElvUI defaults: border=0,0,0 | bg=0.10,0.10,0.10
--                   fade-bg=0.06,0.06,0.06 (a=0.80)
-- Class theme: current player class color replaces gold accent.
------------------------------------------------------------

AltStable = AltStable or {}

------------------------------------------------------------
-- Media path (central constant for all addon textures)
------------------------------------------------------------

AltStable.MEDIA_PATH = "Interface\\AddOns\\AltStable\\Media\\"

------------------------------------------------------------
-- Neutral charcoal palette  (R == G == B for all BG values)
-- Keeping equal channels eliminates the blue/purple cast from
-- the previous pass which had higher B values than R/G.
------------------------------------------------------------

AltStable.C = {
    -- Panel backgrounds — pure neutral gray scale
    BG_MAIN      = { 0.06, 0.06, 0.06, 0.96 },  -- main window (charcoal)
    BG_SIDEBAR   = { 0.08, 0.08, 0.08, 1.00 },  -- sidebar panel
    BG_HEADER    = { 0.11, 0.11, 0.11, 1.00 },  -- column header row
    BG_ROW_ODD   = { 0.06, 0.06, 0.06, 1.00 },  -- odd body rows
    BG_ROW_EVEN  = { 0.09, 0.09, 0.09, 1.00 },  -- even body rows
    BG_GROUP     = { 0.13, 0.13, 0.13, 1.00 },  -- realm group header
    BG_RAID_ROW  = { 0.11, 0.11, 0.14, 0.92 },  -- Raids: a row card (see SkinCardColor)
    BG_FOOTER    = { 0.08, 0.08, 0.08, 1.00 },  -- totals bar

    -- Sidebar button states — idle transparent, hover/active neutral gray
    BG_BTN_IDLE  = { 0,    0,    0,    0    },   -- fully transparent
    BG_BTN_HOVER = { 0.16, 0.16, 0.16, 0.60 },  -- neutral subtle tint
    BG_BTN_ACTIVE= { 0.20, 0.20, 0.20, 0.80 },  -- visible active state

    -- Borders and separators
    BORDER       = { 0, 0, 0, 1 },              -- pure black (ElvUI default)
    SEP          = { 0.22, 0.22, 0.22, 1 },     -- neutral mid-tone separator (structural borders)
    GRIDLINE     = { 0.5, 0.5, 0.5, 0.12 },     -- faint neutral vertical column gridline (spreadsheet feel)

    -- Text hierarchy
    TEXT_DIM     = { 0.50, 0.50, 0.50 },        -- secondary, inactive
    TEXT_HELP    = { 0.66, 0.66, 0.66 },        -- helper text that is live (Options); dim = inactive
    TEXT_NORM    = { 0.82, 0.82, 0.82 },        -- body text
    TEXT_BRIGHT  = { 1.00, 1.00, 1.00 },        -- headers, selected

    -- Dark-theme accent defaults
    ACCENT       = { 1.00, 0.82, 0.00 },        -- WoW gold/yellow
    ACCENT2      = { 0.00, 0.80, 1.00 },        -- cyan (intentional, for iLvl/links only)

    -- Structural / semantic tokens. Centralized so a palette re-skin in this
    -- file reaches every tab (incl. the Roster plugin) instead of leaving
    -- hardcoded colors behind. Values match what was previously inlined, so
    -- adding these is a zero-visual-change dedup (issue #18).
    BG_BADGE     = { 0.10, 0.10, 0.10, 0.95 },  -- stat badge / readout backdrops
    TEXT_VALUE   = { 0.95, 0.95, 0.95 },        -- numeric readout values (iLvl, GS)
    TEXT_MUTED   = { 0.667, 0.667, 0.667 },     -- muted grey label runs (== |cffaaaaaa)
    POSITIVE     = { 0.45, 1.00, 0.45 },        -- "good" state (cooldown Ready, etc.)

    -- Class row tint alpha
    CLASS_TINT_ALPHA = 0.08,
}

------------------------------------------------------------
-- Class color helpers
------------------------------------------------------------

function AltStable.GetClassRGB(class)
    if not class then return 0.5, 0.5, 0.5 end
    local info = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class:upper()]
    if info then return info.r, info.g, info.b end
    return 0.5, 0.5, 0.5
end

function AltStable.ClassColor(class)
    if not class then return "" end
    local info = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class:upper()]
    if info then
        return string.format("|cff%02x%02x%02x", info.r*255, info.g*255, info.b*255)
    end
    return ""
end

------------------------------------------------------------
-- Accent color (theme-aware)
------------------------------------------------------------

-- Build a "|cffRRGGBB" escape from a {r,g,b} palette entry, so inline colored
-- text runs can reference the palette instead of hardcoding hex (issue #18).
function AltStable.HexColor(c)
    return string.format("|cff%02x%02x%02x", (c[1] or 0) * 255, (c[2] or 0) * 255, (c[3] or 0) * 255)
end

function AltStable.GetAccentRGB()
    -- Glass UI's accent while following it (#261, Skin.lua); ours kept for after.
    if AltStable.SuiteAccentRGB then
        local r, g, b = AltStable.SuiteAccentRGB()
        if r then return r, g, b end
    end
    local theme = AltStableConfig and AltStableConfig.theme or "dark"
    if theme == "class" then
        local _, class = UnitClass("player")
        if class then return AltStable.GetClassRGB(class) end
    end
    local a = AltStable.C.ACCENT
    return a[1], a[2], a[3]
end

function AltStable.GetAccent2RGB()
    local theme = AltStableConfig and AltStableConfig.theme or "dark"
    -- Following Glass UI, the class accent is not the one in use.
    if AltStable.SuiteAccentRGB and AltStable.SuiteAccentRGB() then theme = "dark" end
    if theme == "class" then
        local r, g, b = AltStable.GetAccentRGB()
        return math.min(r + 0.15, 1), math.min(g + 0.15, 1), math.min(b + 0.15, 1)
    end
    local a = AltStable.C.ACCENT2
    return a[1], a[2], a[3]
end

------------------------------------------------------------
-- The addon's button (#702): a dark well, a thin edge in the accent, gold
-- text. The look is the owner's mock-up for Loremaster, which built it first;
-- the game's red panel button stood out of every skin.
--
--   local b = AltStable.MakeButton(parent, w, h, "Close")
--   b:SetText / SetEnabled / SetScript("OnClick")   as on any Button
--   b:SetSelected(on)       lit, for a tab or a choice; a selected one can
--                           stay enabled or be disabled (a tab you are on)
--   b.textColor = { r, g, b }, then b:Paint()       other than gold
--   b:Paint(hover)          for a caller with its own OnEnter: it calls
--                           self:Paint(true) first. OnLeave is ours; hook it.
--
-- The label is the button's own font string, with no font objects set: the
-- client then never swaps its colour, and a |cff...|r run in the text keeps its
-- own in every state.
--
-- NOT for a secure button: these scripts are ours, and would taint its click.
------------------------------------------------------------
local madeButtons = setmetatable({}, { __mode = "k" })
local themeHooked = false

local function PaintButton(self, hover)
    if hover ~= nil then self._hover = hover and true or false end
    local on = self:IsEnabled()
    local lit = self._selected
    local r, g, b, a = 0.03, 0.03, 0.04, 1
    if AltStable.SkinWellColor then r, g, b, a = AltStable.SkinWellColor() end
    local ar, ag, ab = AltStable.GetAccentRGB()
    if lit then
        -- The accent through the well, as the sidebar's selected button.
        local k = 0.18
        r, g, b = r + (ar - r) * k, g + (ag - g) * k, b + (ab - b) * k
    end
    if on and self._down then
        r, g, b = r * 0.5, g * 0.5, b * 0.5
    elseif on and self._hover then
        r, g, b = r + 0.08, g + 0.08, b + 0.08
    end
    self.bg:SetColorTexture(r, g, b, a)
    local edge = lit and 1 or (on and 0.55 or 0.2)
    for _, e in ipairs(self.edges) do e:SetColorTexture(ar, ag, ab, edge) end
    local t = self.textColor or AltStable.C.ACCENT
    if lit then
        self.label:SetTextColor(1, 1, 1)
    elseif on then
        self.label:SetTextColor(t[1], t[2], t[3])
    else
        self.label:SetTextColor(0.45, 0.45, 0.45)
    end
end

function AltStable.MakeButton(parent, w, h, text, font)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.edges = {}
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local e = b:CreateTexture(nil, "BORDER")
        if side == "TOP" or side == "BOTTOM" then
            e:SetHeight(1)
            e:SetPoint(side .. "LEFT", b, side .. "LEFT", 0, 0)
            e:SetPoint(side .. "RIGHT", b, side .. "RIGHT", 0, 0)
        else
            e:SetWidth(1)
            e:SetPoint("TOP" .. side, b, "TOP" .. side, 0, 0)
            e:SetPoint("BOTTOM" .. side, b, "BOTTOM" .. side, 0, 0)
        end
        b.edges[#b.edges + 1] = e
    end
    local fs = b:CreateFontString(nil, "OVERLAY", font or "GameFontNormal")
    fs:SetJustifyH("CENTER")
    fs:SetPoint("CENTER", b, "CENTER", 0, 0)
    b:SetFontString(fs)
    b.label = fs
    b.Paint = PaintButton
    function b:SetSelected(on)
        self._selected = on and true or nil
        self:Paint()
    end
    b:SetScript("OnEnter", function(self) self:Paint(true) end)
    b:SetScript("OnLeave", function(self)
        self:Paint(false)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    b:SetScript("OnMouseDown", function(self) self._down = true; self:Paint() end)
    b:SetScript("OnMouseUp", function(self) self._down = nil; self:Paint() end)
    -- Hidden under the mouse or while pressed, it hears neither of the two.
    b:SetScript("OnHide", function(self) self._down = nil; self:Paint(false) end)
    b:SetScript("OnEnable", function(self) self:Paint() end)
    b:SetScript("OnDisable", function(self) self._down = nil; self:Paint() end)
    if text then b:SetText(text) end
    b:Paint(false)
    madeButtons[b] = true
    if not themeHooked then
        themeHooked = true
        AltStable.RegisterThemeCallback(function() for btn in pairs(madeButtons) do btn:Paint() end end)
    end
    return b
end

------------------------------------------------------------
-- Backdrop helper — 1px solid black border (ElvUI/MRT pattern)
------------------------------------------------------------

function AltStable.ApplyBackdrop(f, r, g, b, a)
    if not f or not f.SetBackdrop then return end
    f:SetBackdrop({
        bgFile   = "Interface/Buttons/WHITE8X8",
        edgeFile = "Interface/Buttons/WHITE8X8",
        tile = true, tileSize = 8, edgeSize = 1,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    f:SetBackdropColor(r or 0, g or 0, b or 0, a or 1)
    f:SetBackdropBorderColor(0, 0, 0, 1)
end

function AltStable.ApplyBGOnly(f, r, g, b, a)
    if not f or not f.SetBackdrop then return end
    f:SetBackdrop({ bgFile = "Interface/Buttons/WHITE8X8", tile = true, tileSize = 8 })
    f:SetBackdropColor(r or 0, g or 0, b or 0, a or 1)
end

------------------------------------------------------------
-- Faction-specific gear slot icons
-- Reads the player's faction at call-time so it works
-- correctly even if called before PLAYER_LOGIN fires.
------------------------------------------------------------

function AltStable.GetGearIconPath(slug)
    local faction = UnitFactionGroup and UnitFactionGroup("player") or "Alliance"
    local folder  = (faction == "Horde") and "Horde" or "Alliance"
    return AltStable.MEDIA_PATH .. "Icons\\Gear\\" .. folder .. "\\" .. slug .. ".tga"
end

------------------------------------------------------------
-- Scale API
------------------------------------------------------------

function AltStable.SetScale(scale)
    scale = math.max(0.75, math.min(1.25, tonumber(scale) or 1.0))
    AltStableConfig      = AltStableConfig or {}
    AltStable.SetConfigValue("scale", scale)
    local f = _G["AltStableSheet"]
    if f then
        -- Lifted out from under UIParent (presentation mode), times its scale (#593).
        f:SetScale(AltStable.RestingScale and AltStable.RestingScale(f) or scale)
        -- REFIT. The screen limit runs when a size is requested, and scaling
        -- does not request one - so a window that fitted a moment ago can stop
        -- fitting without anything asking it to resize. At 900px of screen,
        -- 820x760 fits at scale 1 and is 950 tall at 1.25, which is the exact
        -- scale the limit exists for. SetClampedToScreen can move it back on
        -- screen but cannot make 950 pixels fit in 900.
        if AltStable.RefitWindow then AltStable.RefitWindow() end
    end
end

------------------------------------------------------------
-- Theme change callbacks
------------------------------------------------------------

AltStable._themeCallbacks = AltStable._themeCallbacks or {}

function AltStable.RegisterThemeCallback(fn)
    table.insert(AltStable._themeCallbacks, fn)
end

function AltStable.ApplyTheme()
    for _, fn in ipairs(AltStable._themeCallbacks) do
        pcall(fn)
    end
end

