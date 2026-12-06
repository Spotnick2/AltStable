------------------------------------------------------------
-- WhatsNew.lua - the What's new window after an update (#511)
--
-- Taken from ParsePartout's (its #45). The notes are Releases.lua's
-- (AltStable.RELEASES, generated from CHANGELOG.md by Tools/releases.lua).
--
-- It opens by itself once after an update, at a quiet moment: the first
-- login with a newer version, never on a fresh install, a downgrade or a dev
-- build ("dev-<sha>"); a build deployed with a version (deploy.ps1 -Version,
-- "## X-Dev: 1") opens it once per test version, marked in whatsNewTest,
-- never whatsNewSeen, so a test can't hide a release's notes. AltStableConfig.whatsNewSeen is the newest version whose
-- notes this account has had; an account from before this window (none
-- stored) gets the running release's notes only. Every release past it, up to
-- the running one, is shown, newest first. Neither key is synced: each
-- account sees the notes once.
--
-- A quiet moment: WhatsNew.DELAY seconds after the last loading screen ended
-- (a PLAYER_LEAVING_WORLD cancels the wait, the next PLAYER_ENTERING_WORLD
-- starts it again), out of combat. Until then the notes wait, the whole
-- session if need be; whatsNewSeen is written only when the window opens, so
-- a session without one tries again at the next login. With "Never show
-- What's new" (the setting whatsNew off), the update is taken as seen and
-- nothing opens.
--
-- Opened by hand (/alts whatsnew, the Options button) it shows the notes
-- still waiting, else the WhatsNew.BY_HAND newest releases up to the running
-- one.
------------------------------------------------------------

AltStable = AltStable or {}
local WhatsNew = {}
AltStable.WhatsNew = WhatsNew

WhatsNew.DELAY = 5
WhatsNew.BY_HAND = 3
WhatsNew.WIDTH, WhatsNew.HEIGHT = 560, 460
local FRAME_NAME = "AltStableWhatsNew"
local GOLD = "|cffffd100"
local GREY = "|cff888888"

local function releases() return type(AltStable.RELEASES) == "table" and AltStable.RELEASES or {} end

------------------------------------------------------------
-- Versions: "v1.21.0", "1.21.0", "1.22.0-beta1". "dev-<sha>" is none.
------------------------------------------------------------

function WhatsNew.Parse(v)
    if type(v) ~= "string" then return nil end
    local nums, pre = v:match("^[vV]?(%d+[%d%.]*)(.*)$")
    if not nums or nums:find("%.%.") or nums:find("%.$") then return nil end
    if pre ~= "" and not pre:match("^%-%w+$") then return nil end
    local parts = {}
    for n in nums:gmatch("%d+") do parts[#parts + 1] = tonumber(n) end
    return { parts = parts, pre = pre ~= "" and pre:sub(2) or nil }
end

-- -1, 0 or 1; nil when either isn't a version. A pre-release comes before
-- its release.
function WhatsNew.Compare(a, b)
    local x, y = WhatsNew.Parse(a), WhatsNew.Parse(b)
    if not (x and y) then return nil end
    for i = 1, math.max(#x.parts, #y.parts) do
        local p, q = x.parts[i] or 0, y.parts[i] or 0
        if p ~= q then return p < q and -1 or 1 end
    end
    if x.pre == y.pre then return 0 end
    if not x.pre then return 1 end
    if not y.pre then return -1 end
    return x.pre < y.pre and -1 or 1
end

------------------------------------------------------------
-- Which releases
------------------------------------------------------------

-- The update's notes, decided once at login. `seen` is whatsNewSeen, `cur`
-- the running version, `hadData` whether this account had AltStable before
-- (characters saved). Returns the releases to show (newest first) and the
-- whatsNewSeen to write once they're shown; a nil mark writes nothing.
function WhatsNew.Pending(seen, cur, list, hadData)
    local shown = {}
    if not WhatsNew.Parse(cur) then return shown, nil end   -- "dev-<sha>", unreadable
    if not hadData then return shown, cur end               -- a fresh install
    local C = WhatsNew.Compare
    if not WhatsNew.Parse(seen) then
        for _, r in ipairs(list) do
            if C(r.version, cur) == 0 then shown[#shown + 1] = r end
        end
        return shown, cur
    end
    if C(seen, cur) ~= -1 then return shown, nil end         -- the same, or a downgrade
    for _, r in ipairs(list) do
        local upTo = C(r.version, cur)
        if (upTo == -1 or upTo == 0) and C(seen, r.version) == -1 then shown[#shown + 1] = r end
    end
    return shown, cur
end

-- By hand: the BY_HAND newest releases up to the running version (the
-- newest ones in a dev build).
function WhatsNew.Latest(cur, list)
    local out, parsed = {}, WhatsNew.Parse(cur)
    for _, r in ipairs(list) do
        if #out >= WhatsNew.BY_HAND then break end
        local upTo = parsed and WhatsNew.Compare(r.version, cur)
        if not parsed or upTo == -1 or upTo == 0 then out[#out + 1] = r end
    end
    return out
end

-- The window's lines for these releases, top to bottom: { kind, text,
-- mark, gap }. kind: release (its version and date), para (the summary),
-- title (a section's), item (a bullet), sub (a sub-bullet). An item's mark
-- (its bullet) gets a column of its own, so its wrapped lines hang beside it
-- (owner, 2026-12-06); gap: the space above it, in pixels.
WhatsNew.BULLET = "\226\128\162 "    -- as Tools/releases.lua writes them
WhatsNew.SUB = "    \226\128\147 "
local GAP = { release = 22, para = 8, title = 12, item = 5, sub = 3 }
function WhatsNew.Lines(list)
    local out = {}
    local function add(kind, text, mark)
        out[#out + 1] = { kind = kind, text = text, mark = mark, gap = (#out > 0) and GAP[kind] or 0 }
    end
    for _, r in ipairs(list) do
        add("release", GOLD .. "AltStable " .. r.version .. "|r"
            .. (r.date and (GREY .. "  " .. r.date .. "|r") or ""))
        for _, p in ipairs(r.summary or {}) do add("para", p) end
        for _, sec in ipairs(r.sections or {}) do
            add("title", GOLD .. sec.title .. "|r")
            for _, it in ipairs(sec.items or {}) do
                if it:sub(1, #WhatsNew.SUB) == WhatsNew.SUB then
                    add("sub", it:sub(#WhatsNew.SUB + 1), "\226\128\147")
                elseif it:sub(1, #WhatsNew.BULLET) == WhatsNew.BULLET then
                    add("item", it:sub(#WhatsNew.BULLET + 1), "\226\128\162")
                else
                    add("item", it)
                end
            end
        end
    end
    return out
end

-- The same as one text (a test's view, and a fallback): each line's mark
-- before its text.
function WhatsNew.Text(list)
    local parts = {}
    for _, l in ipairs(WhatsNew.Lines(list)) do
        parts[#parts + 1] = (l.mark and (l.mark .. " ") or "") .. l.text
    end
    return table.concat(parts, "\n")
end

-- The running version and whether it's a deployed test copy.
function WhatsNew.RunningVersion()
    local get = AltStable.API and AltStable.API.GetAddOnMetadata
    local ok, v = pcall(function() return get and get("AltStable", "Version") end)
    local okDev, dev = pcall(function() return get and get("AltStable", "X-Dev") end)
    return (ok and type(v) == "string") and v or nil, okDev and dev == "1"
end

local function SettingOn()
    return not (type(AltStableConfig) == "table" and AltStableConfig.whatsNew == false)
end

local function SetSetting(on)
    -- nil is on, the default. (Not "(not on) and false or nil": that is
    -- always nil.)
    if on then AltStable.SetConfigValue("whatsNew", nil)
    else AltStable.SetConfigValue("whatsNew", false) end
end
WhatsNew.SetSetting = SetSetting

------------------------------------------------------------
-- The window, built as the export window is (Export.lua)
------------------------------------------------------------

local frame
local showing = {}

local function Build()
    local f = CreateFrame("Frame", FRAME_NAME, UIParent, "BackdropTemplate")
    f:SetSize(WhatsNew.WIDTH, WhatsNew.HEIGHT)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    -- The theme picked in Options, as the item search window has it: the
    -- glass skin's small window, else the flat dark backdrop. Read when the
    -- window is built, as every window's is (a change shows after /reload).
    if not (AltStable.SkinWindow and AltStable.SkinWindow(f, "small")) then
        AltStable.ApplyBackdrop(f, 0.05, 0.05, 0.08, 0.97)
    end
    -- Glass: the notes on the sheet's reading surface, opaque, inside the
    -- window's corners (the item search's, #503): glass alone lets whatever
    -- is behind show through the text.
    if AltStable.SkinIsGlass and AltStable.SkinIsGlass() and AltStable.SkinDataColor then
        local surface = f:CreateTexture(nil, "BACKGROUND", nil, -3)
        surface:SetPoint("TOPLEFT", f, "TOPLEFT", 6, -38)
        surface:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 40)
        surface:SetColorTexture(unpack(AltStable.SkinDataColor()))
        local g = f._glass
        if g and g.mask and surface.AddMaskTexture then surface:AddMaskTexture(g.mask) end
        f.surface = surface
    end
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:Hide()
    tinsert(UISpecialFrames, FRAME_NAME)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    title:SetPoint("TOP", 0, -16)
    title:SetText("AltStable \226\128\148 What's new")
    if AltStable.SkinText then AltStable.SkinText(title) end
    f.title = title

    local x = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    x:SetPoint("TOPRIGHT", -5, -5)

    local scroll = CreateFrame("ScrollFrame", FRAME_NAME .. "Scroll", f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -44)
    scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -36, 46)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(WhatsNew.WIDTH - 64, 1)
    scroll:SetScrollChild(child)
    f.scroll, f.child = scroll, child
    f.rows = {}   -- { mark, text } font strings, one per line (Refresh)

    -- The footer: "Never show What's new" (the setting whatsNew, the other
    -- way round) and Close.
    local box = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    box:SetSize(22, 22)
    box:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 14)
    box:SetScript("OnClick", function(self) SetSetting(self:GetChecked() ~= true) end)
    -- It means never, not "not this release": closing already does that.
    box:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Never show What's new", 1, 1, 1)
        GameTooltip:AddLine("Not after any update. Closing the window already keeps it shut until the next one.", nil, nil, nil, true)
        GameTooltip:AddLine("Turn it back on in Options > General > What's new, where its button opens it any time.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    box:SetScript("OnLeave", function() GameTooltip:Hide() end)
    local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", box, "RIGHT", 4, 0)
    label:SetText("Never show What's new")
    if AltStable.SkinText then AltStable.SkinText(label) end
    f.dontShow, f.dontShowLabel = box, label

    local close = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    close:SetSize(110, 22)
    close:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 16)
    close:SetText("Close")
    close:SetScript("OnClick", function() f:Hide() end)
    f.close = close

    -- The tick is read again on every show: Options can change it meanwhile.
    f:SetScript("OnShow", function() WhatsNew.Refresh() end)
    -- Back under UIParent once closed, as the export window does (#434).
    f:SetScript("OnHide", function(self)
        if AltStable.LiftAboveHiddenUI then AltStable.LiftAboveHiddenUI(self, false) end
    end)
    return f
end

-- Where a line's text starts, and its mark: a bullet's text hangs beside
-- its mark, a sub-bullet's one step further in.
local TEXT_X = { item = 14, sub = 32 }
local MARK_X = { item = 0, sub = 18 }

local function Row(i)
    local r = frame.rows[i]
    if r then return r end
    r = {}
    r.mark = frame.child:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    r.mark:SetJustifyH("LEFT")
    r.text = frame.child:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    r.text:SetJustifyH("LEFT")
    r.text:SetJustifyV("TOP")
    r.text:SetWordWrap(true)
    frame.rows[i] = r
    return r
end

function WhatsNew.Refresh()
    if not frame then return end
    local width = WhatsNew.WIDTH - 64
    local lines, y = WhatsNew.Lines(showing), 0
    for i, l in ipairs(lines) do
        local r = Row(i)
        y = y + l.gap
        local x = TEXT_X[l.kind] or 0
        r.text:ClearAllPoints()
        r.text:SetPoint("TOPLEFT", frame.child, "TOPLEFT", x, -y)
        r.text:SetWidth(width - x)
        r.text:SetText(l.text)
        r.text:Show()
        r.mark:ClearAllPoints()
        if l.mark then
            r.mark:SetPoint("TOPLEFT", frame.child, "TOPLEFT", MARK_X[l.kind] or 0, -y)
            r.mark:SetText(l.mark)
            r.mark:Show()
        else
            r.mark:Hide()
        end
        y = y + (r.text:GetStringHeight() or 0)
    end
    for i = #lines + 1, #frame.rows do
        frame.rows[i].text:Hide(); frame.rows[i].mark:Hide()
    end
    frame.child:SetHeight(math.max(1, y))
    frame.dontShow:SetChecked(not SettingOn())
end

-- Shows these releases' notes, from the top.
function WhatsNew.Show(list)
    if not frame then frame = Build() end
    showing = list
    -- With the game UI hidden (the sheet's camera presentation), a child of
    -- UIParent is invisible whatever its strata: lifted out first, to DIALOG
    -- as the item search is, the sheet's (Codex review of #621).
    if AltStable.LiftAboveHiddenUI and AltStable.IsGameUIHidden then
        AltStable.LiftAboveHiddenUI(frame, AltStable.IsGameUIHidden(), "DIALOG")
    end
    if frame:IsShown() then WhatsNew.Refresh() else frame:Show() end
    -- Above the sheet: both are DIALOG and toplevel, the last raised wins.
    if frame.Raise then frame:Raise() end
    frame.scroll:SetVerticalScroll(0)
end

function WhatsNew.IsShown() return frame ~= nil and frame:IsShown() end

function WhatsNew.Hide() if frame then frame:Hide() end end

------------------------------------------------------------
-- After an update
------------------------------------------------------------

local pending          -- { list, mark }: notes waiting for a quiet moment
local wait = 0         -- bumped by each loading screen: an older timer does nothing
local settled = false  -- this world entry's delay has passed

local function Consume()
    local p = pending
    pending = nil
    if p.mark then AltStable.SetConfigValue(p.key, p.mark) end
    return p
end

-- Every way in (the timer, the end of combat, the setting) comes here.
local function Attempt()
    if not pending then return end
    if not SettingOn() then Consume(); return end
    if not settled or (InCombatLockdown and InCombatLockdown()) then return end
    WhatsNew.Show(Consume().list)
end

-- At our ADDON_LOADED, once: the saved variables are in.
-- A copy deployed with -Version (X-Dev) keeps its own mark, whatsNewTest:
-- once its notes are shown it stays shut until another test version (the
-- owner, 2026-12-06: not at every login), and whatsNewSeen, the release's,
-- is never written by it, so the release still opens its notes.
function WhatsNew.Start(hadData)
    local cur, isDev = WhatsNew.RunningVersion()
    local cfg = type(AltStableConfig) == "table" and AltStableConfig or {}
    local key = isDev and "whatsNewTest" or "whatsNewSeen"
    local seen = cfg[key]
    if isDev and seen == nil then seen = cfg.whatsNewSeen end   -- the release's, read only
    local list, mark = WhatsNew.Pending(seen, cur, releases(), hadData)
    if not mark then return end
    if #list == 0 then
        -- Nothing to show. A release takes it as seen; a test copy leaves its
        -- mark alone, so the same version, redeployed once its notes are
        -- generated, still opens them (Codex review of #631).
        if not isDev then AltStable.SetConfigValue(key, mark) end
        return
    end
    -- A test copy whose own notes aren't bundled yet (older ones are): it
    -- marks the newest it shows, so its own still open once generated
    -- (Codex review of #631).
    if isDev and WhatsNew.Compare(list[1].version, cur) ~= 0 then mark = "v" .. list[1].version end
    pending = { list = list, mark = mark, key = key }
    Attempt()
end

-- By hand: the notes still waiting if any (they then count as seen), else
-- the latest releases.
function WhatsNew.Open()
    if pending then return WhatsNew.Show(Consume().list) end
    local list = WhatsNew.Latest((WhatsNew.RunningVersion()), releases())
    if #list == 0 then
        if AltStable.Print then AltStable.Print("No release notes in this build.") end
        return
    end
    WhatsNew.Show(list)
end

-- The Options box: turned off, the notes waiting are taken as seen.
function WhatsNew.SetEnabled(on)
    SetSetting(on)
    Attempt()
    WhatsNew.Refresh()
end
WhatsNew.Enabled = SettingOn

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LEAVING_WORLD")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= "AltStable" then return end
        self:UnregisterEvent("ADDON_LOADED")
        -- An account that had AltStable has characters saved; a fresh
        -- install has none yet (the login scan comes later).
        WhatsNew.Start(type(AltStableDB) == "table" and next(AltStableDB) ~= nil)
    elseif event == "PLAYER_ENTERING_WORLD" then
        wait, settled = wait + 1, false
        local mine = wait
        C_Timer.After(WhatsNew.DELAY, function()
            if mine ~= wait then return end
            settled = true
            Attempt()
        end)
    elseif event == "PLAYER_LEAVING_WORLD" then
        wait, settled = wait + 1, false
    else   -- PLAYER_REGEN_ENABLED
        Attempt()
    end
end)

WhatsNew._test = {
    FRAME_NAME = FRAME_NAME,
    events = events,
    frame = function() return frame end,
    pending = function() return pending end,
    showing = function() return showing end,
    reset = function()
        pending, settled, showing, wait = nil, false, {}, 0
        if frame then frame:Hide() end
    end,
}
