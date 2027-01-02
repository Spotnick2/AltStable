------------------------------------------------------------
-- Drawers.lua - AltStable's window as a drawer beside Blizzard's windows
--
-- A side tab under a Blizzard window's own side tabs pulls the sheet out of
-- that window's right edge, on one of our tabs, and slides it back in (#446):
--   bank              -> Warband Bank     (#446; it replaced #440's button)
--   character window  -> Account Summary  (#445)
--   profession window -> Skills           (#442)
--   Legacy window     -> Legacy Challenges
-- SheetUI does the docking (_DockWindow); this file owns the tabs, Blizzard's
-- side tabs riding the drawer's outer edge, and the memory: out or shut, per
-- window and per character, so a drawer left out comes out with its window
-- at the next visit. There is one sheet, so one drawer at a time: a click on
-- another window's tab moves it there.
--
-- Blizzard's frames are only hooked (OnShow, OnHide, and the method that lays
-- their side tabs out), and only their unprotected side tabs are moved, so a
-- click in combat works. They move only while the drawer is out, and only
-- where they hang off the window's right edge: a skin that lays them out
-- elsewhere keeps its layout (#607). A skin may also draw a window wider than
-- its frame: the tab and the drawer go by the edge the player sees (#689).
-- A bag addon that replaces the bank hides BankFrame,
-- and the tab with it. Each window's tab has its own Options box (on unless
-- switched off); the bank's also needs the Warband module, the Legacy
-- window's the Legacy Challenges one.
------------------------------------------------------------

local D = { hosts = {}, order = {} }
AltStable.Drawers = D

local function Cfg() return AltStableConfig or {} end

-- A host: key, frame() (nil until its window exists: the profession window
-- loads on demand), setting, title, line, icon, open() (puts our tab up),
-- place(host, edge, tab, carry, lowest), hook(host) (re-place after Blizzard
-- lays its tabs out), allowed() (optional), box(host) (the window's first tab,
-- or the frame holding its tabs, which tells D.Edge where a skin put the
-- window's edge).
function D.Define(spec)
    if not D.hosts[spec.key] then D.order[#D.order + 1] = spec.key end
    D.hosts[spec.key] = spec
    return spec
end

-- The window, once it exists.
function D.Host(key)
    local spec = D.hosts[key]
    return spec and spec.frame() or nil
end

-- The sheet docked on this window: the sheet, and whether it is going in.
function D.Docked(key)
    if not AltStable._DockedWindow then return nil end
    local win, closing, host = AltStable._DockedWindow()
    if win and host ~= nil and host == D.Host(key) then return win, closing end
    return nil
end

-- Out or shut, by GUID per window, in the account's config through the seam.
-- Local, not synced: it isn't one of the shared preferences.
function D.Remembered(key)
    local t, g = Cfg().drawerOpen, UnitGUID and UnitGUID("player")
    t = type(t) == "table" and t[key]
    return type(t) == "table" and g ~= nil and t[g] == true
end
function D.Remember(key, open)
    local g = UnitGUID and UnitGUID("player")
    if not (g and AltStable.SetConfigValue) then return end
    local t = {}
    local cur = Cfg().drawerOpen
    for k, v in pairs(type(cur) == "table" and cur or {}) do
        local copy = {}
        for kk, vv in pairs(type(v) == "table" and v or {}) do copy[kk] = vv end
        t[k] = copy
    end
    t[key] = t[key] or {}
    t[key][g] = open and true or nil
    AltStable.SetConfigValue("drawerOpen", t)
end

-- Its Options box on (unless switched off), and whatever else it needs.
function D.Allowed(key)
    local spec = D.hosts[key]
    if not spec or Cfg()[spec.setting] == false then return false end
    return not spec.allowed or spec.allowed() and true or false
end

-- Lit while the drawer is out or coming out.
function D.Paint(key)
    local spec = D.hosts[key]
    local tab = spec and spec.tab
    if not (tab and tab.SetChecked) then return end
    local win, closing = D.Docked(key)
    tab:SetChecked(win ~= nil and not closing)
end

-- One of Blizzard's side tabs (or the box holding them) hung from `edge`,
-- the drawer's outer edge or the window's, where it hangs off the window's
-- right edge or the drawer's (`from`): a point whose own side is LEFT, on that
-- frame's RIGHT, at the same height (TOPLEFT on TOPRIGHT, LEFT on RIGHT,
-- BOTTOMLEFT on BOTTOMRIGHT) - beside the edge, not under the corner, where a
-- right-aligned row below the window hangs from (Codex on #608). Each point
-- keeps its shape and its offsets; only the frame it hangs from changes, so
-- Blizzard's own layout is kept as it is, and so is a skin's. One laid out
-- elsewhere - a row along the window's bottom - is left alone (#607). True
-- when it hangs off that edge: our tab may go under the last of them.
local function Beside(p, rp)
    if type(p) ~= "string" or type(rp) ~= "string" then return false end
    local side, onto = p:match("^(%u-)LEFT$"), rp:match("^(%u-)RIGHT$")
    return side ~= nil and side == onto
end
local function Carry(region, from, edge)
    if not region then return false end
    local pts, onEdge, move = {}, false, false
    for i = 1, region:GetNumPoints() do
        local p, rel, rp, x, y = region:GetPoint(i)
        pts[i] = { p, rel, rp, x, y }
        if from[rel] then
            if Beside(p, rp) then onEdge = true end
            if rel ~= edge then move = true end
        end
    end
    if onEdge and move then
        region:ClearAllPoints()
        for _, pt in ipairs(pts) do
            region:SetPoint(pt[1], from[pt[2]] and edge or pt[2], pt[3], pt[4], pt[5])
        end
    end
    return onEdge
end
D.Carry = Carry

-- The frame whose right edge is the window's, as the player sees it: the
-- window, or a panel in it that a skin draws the window on. Chonky Character
-- Sheet leaves CharacterFrame at Blizzard's width, draws a wider panel in it
-- and hangs the tabs from that panel, along its bottom or down its side; ours,
-- at CharacterFrame's own edge, stood in the middle of the window (#689). So
-- the frame the window's tabs hang from, when it is inside the window and
-- reaches its right edge or past it. While those tabs ride the drawer
-- (`carried`) they hang from it instead, and the edge is the one they left.
local function Inside(region, host)
    local up = region.GetParent and region:GetParent()
    while up do
        if up == host then return true end
        up = up:GetParent()
    end
    return false
end
local function RightOf(region)
    local r = region:GetRight()
    return r and r * region:GetEffectiveScale()
end
function D.Edge(key)
    local spec, host = D.hosts[key], D.Host(key)
    local box = spec and host and spec.box and spec.box(host)
    if not box then return host end
    for i = 1, box:GetNumPoints() do
        local _, rel = box:GetPoint(i)
        if rel and rel == spec.carried then return spec.home or host end
        if rel and rel ~= host and Inside(rel, host) then
            local r, h = RightOf(rel), RightOf(host)
            if r and h and r >= h - 0.5 then return rel end
        end
    end
    return host
end

-- The lowest of the window's own tabs standing beside its right edge, by
-- where they are on the screen: a skin can hang them from anything, and ours
-- at its fixed height would land on one of them (#786). A row along the bottom
-- isn't beside the edge, and a tab a skin keeps at alpha 0 isn't seen.
local function Lowest(tabs, home)
    local r = RightOf(home)
    local last, low
    for _, t in ipairs(r and tabs or {}) do
        local left, right, bottom = t:GetLeft(), t:GetRight(), t:GetBottom()
        if t:IsShown() and t:GetAlpha() > 0 and left and right and bottom then
            local s = t:GetEffectiveScale()
            local beside = (left + right) / 2 * s > r and left * s < r + (right - left) * s
            if beside and (not low or bottom * s < low) then last, low = t, bottom * s end
        end
    end
    return last
end

-- Blizzard's side tabs and ours on the drawer's outer edge, or the window's
-- with the drawer shut. Blizzard's are only moved while the drawer is out,
-- and back once it is in: with it shut, or our tab switched off, they stay
-- where Blizzard or a skin put them (#607).
function D.Place(key)
    local spec = D.hosts[key]
    local host = D.Host(key)
    if not (spec and spec.tab and host) then return end
    local home = D.Edge(key)
    local edge = D.Docked(key) or home
    local from = { [home] = true }
    if spec.carried then from[spec.carried] = true end
    spec.placing = true
    spec.place(host, edge, spec.tab, function(region) return Carry(region, from, edge) end,
        function(tabs) return edge == home and Lowest(tabs, home) or nil end)
    spec.placing = nil
    spec.home, spec.carried = home, edge ~= home and edge or nil
    D.Watch(key, home)
end

-- Placed now, and once more a frame later: a skin that hooked the same layout
-- after us moves the tabs once we are done (#786). The edge it settles on may
-- be another than the one the drawer came out of: refitted then (Codex on
-- #787), and only then, since the bank lays its tabs out at every refresh.
function D.Relaid(key)
    D.Place(key)
    local spec = D.hosts[key]
    if spec.settling or not (C_Timer and C_Timer.After) then return end
    spec.settling = true
    C_Timer.After(0, function()
        spec.settling = nil
        local host = D.Host(key)
        if not (host and host:IsShown()) then return end
        D.Place(key)
        if spec.home ~= spec.fitted then D.Refit(key) end
    end)
end

-- The drawer fitted again to the window as it is now: its edge, its height
-- and the room left. Out of room, it leaves the dock.
function D.Refit(key)
    if not (D.Docked(key) and AltStable._DockRecheck) then return end
    local spec = D.hosts[key]
    spec.fitted = D.Edge(key)   -- the edge the drawer hangs from
    AltStable._DockRecheck(spec.fitted)
end

-- A skin's panel resized without the window (Chonky's padding sliders move
-- only its panel): the drawer refitted, as when the window itself resizes
-- (Codex on #737). Hooked once per panel, and only while it is the edge.
local watched = setmetatable({}, { __mode = "k" })
function D.Watch(key, panel)
    if panel == D.Host(key) or watched[panel] or not panel.HookScript then return end
    watched[panel] = true
    panel:HookScript("OnSizeChanged", function()
        if D.hosts[key].home == panel then D.Refit(key) end
    end)
end

-- Another of these windows up besides this one. The game puts a second one
-- beside the first, where the drawer is (the profession window beside the
-- character window, enchanting gear), so no drawer while two are up.
function D.Others(key)
    for _, k in ipairs(D.order) do
        local h = k ~= key and D.Host(k)
        if h and h:IsShown() then return k end
    end
    return nil
end

-- Out on our tab. No room right of the window for the tab at its floor (a
-- small screen, a large UI scale), or another of these windows up: a click
-- opens the sheet floating instead, as #440's button did, and the window's
-- own visit (`auto`) opens nothing.
function D.Open(key, auto)
    local spec, host = D.hosts[key], D.Host(key)
    if not (spec and host and AltStable._DockWindow) then return false end
    if D.Others(key) then
        if not auto then spec.open() end
        D.Paint(key)
        return false
    end
    -- Docked here already (sliding in, say), the drawer is only turned round,
    -- still hung from the edge it has: that one stays the fitted one, or the
    -- refit still due would be skipped (Codex on #787).
    local edge = D.Edge(key)
    if not D.Docked(key) then spec.fitted = edge end
    local ok = AltStable._DockWindow(host, {
        edge       = edge,             -- the window's right edge, as seen (#689)
        minPanelW  = spec.minPanelW,   -- checked before the sheet changes
        open       = spec.open,
        onClose    = function() D.Shut(key) end,   -- the window's x
        onUndocked = function() D.Place(key); D.Paint(key) end,
    })
    if ok then D.Remember(key, true) elseif not auto then spec.open() end
    D.Place(key)
    D.Paint(key)
    return ok and true or false
end

-- In: it slides back behind the window, and stays shut at the next visit.
function D.Shut(key)
    D.Remember(key, false)
    if D.Docked(key) and AltStable._UndockWindow then AltStable._UndockWindow(true) end
    D.Paint(key)
end

function D.Toggle(key)
    local win, closing = D.Docked(key)
    if win and not closing then D.Shut(key) else D.Open(key) end
end

-- The window showing: the tab placed, and the drawer out if it was left out
-- - unless it is out on another window already: a click moves it, a visit
-- doesn't take it. And a second of these windows coming up closes the
-- drawer on the first, which the game is about to put this one over; the
-- first's memory stays, for when this one goes.
function D.Shown(key)
    local spec, host = D.hosts[key], D.Host(key)
    if not (spec and spec.tab and host and host:IsShown()) then return end
    local allowed = D.Allowed(key)
    spec.tab:SetShown(allowed)
    D.Relaid(key)
    local win = AltStable._DockedWindow and AltStable._DockedWindow()
    if win and not D.Docked(key) and D.Others(key) and AltStable._UndockWindow then
        AltStable._UndockWindow(false)
    elseif allowed and D.Remembered(key) and not win then
        D.Open(key, true)
    end
    D.Paint(key)
end

-- The one of these windows left up, alone, with its drawer left out: out
-- again. Asked a frame later: Blizzard hides the closing window before it
-- moves the one left back to its slot, so the room is measured once it is
-- there (Codex on #592).
function D.Reopen()
    for _, k in ipairs(D.order) do
        local h = D.Host(k)
        if h and h:IsShown() and D.Allowed(k) and D.Remembered(k) then
            D.Open(k, true)   -- only if it's alone (D.Others)
        end
    end
end

-- The window closing takes the drawer with it at once; the memory stays.
-- Hidden only with its parent (Alt+Z hides UIParent), its own flag still set:
-- not a close, and the drawer stays, on the tab it is on (Codex on #592).
function D.Hidden(key)
    local host = D.Host(key)
    if host and host:IsShown() then return end
    if D.Docked(key) and AltStable._UndockWindow then AltStable._UndockWindow(false) end
    if D.Others(key) and C_Timer and C_Timer.After then C_Timer.After(0, D.Reopen) end
end

-- Its Options box or its module changed: the tab follows at once, and a
-- drawer out goes without its slide. Back on with the window open, the tab
-- comes back, and so does a drawer left out.
function D.Apply(key)
    if not key then
        for _, k in ipairs(D.order) do D.Apply(k) end
        return
    end
    local spec, host = D.hosts[key], D.Host(key)
    if not (spec and spec.tab and host) then return end
    if not D.Allowed(key) then
        spec.tab:Hide()
        if D.Docked(key) and AltStable._UndockWindow then AltStable._UndockWindow(false) end
        D.Place(key)
    else
        D.Shown(key)
    end
end

-- Built once the window exists: Blizzard's own side tab (SharedUIPanel
-- Templates.xml), as the windows' own are - its art, size, hover and sound.
function D.Ensure(key)
    local spec, host = D.hosts[key], D.Host(key)
    if not (spec and host) then return nil end
    if not spec.tab then
        local tab = CreateFrame("Frame", nil, host, "LargeSideTabButtonTemplate")
        spec.tab = tab
        tab.fillToInterior = true   -- the icon fills the tab, as the windows' own
        -- Our icons are TGAs stored bottom row first. Drawn through the tab's
        -- mask (common-sidetab-mask), the client ignores that and shows them
        -- upside down (seen 2026-12-01), so the mixin's interior coordinates
        -- are flipped top to bottom here. SetChecked calls this.
        function tab:UpdateIconInterior()
            local e = self.interiorExtent or 50
            self.Icon:SetTexCoord(0.03125, 0.96875, 0.96875, 0.03125)
            self.Icon:SetSize(e, e)
        end
        if tab.Icon then
            tab.Icon:SetTexture(spec.icon)
            tab:UpdateIconInterior()
        end
        tab.tooltipText = spec.title
        function tab.GetTooltipTextSetupFunction()
            return function(tt)
                tt:SetText(spec.title)
                tt:AddLine(spec.line, 1, 1, 1, true)
                return true
            end
        end
        if tab.SetCustomOnMouseUpHandler then
            tab:SetCustomOnMouseUpHandler(function(_, button, upInside)
                if button == "LeftButton" and upInside then D.Toggle(key) end
            end)
        end
        if spec.hook then spec.hook(host) end
        host:HookScript("OnShow", function() D.Shown(key) end)
        host:HookScript("OnHide", function() D.Hidden(key) end)
        -- The window widening under the drawer (the character window's
        -- stats pane): no room left for the tab's floor, it leaves the dock.
        host:HookScript("OnSizeChanged", function()
            D.Refit(key)
        end)
        -- A skin moving the window's tabs with the window open (Chonky's Skin
        -- Character Tabs, side or bottom), which Blizzard's own layout never
        -- hears of: ours placed again, and the drawer (Codex on #737). Not
        -- for the moves D.Place makes itself, nor the bank's tabs, from a pool
        -- and laid out at every refresh, which its own hook hears.
        local box = spec.box and not spec.pooled and spec.box(host)
        if box then
            hooksecurefunc(box, "SetPoint", function()
                if spec.placing then return end
                D.Place(key)
                D.Refit(key)
            end)
        end
        -- The window raised (the panel manager's relayout, the stats pane's
        -- for one): the drawer back to the top with it, over whatever came
        -- up since it docked (Codex on #598).
        if type(host.Raise) == "function" then
            hooksecurefunc(host, "Raise", function()
                if D.Docked(key) and AltStable._DockRaise then AltStable._DockRaise() end
            end)
        end
    end
    if host:IsShown() then D.Shown(key) else spec.tab:SetShown(D.Allowed(key)); D.Place(key) end
    return spec.tab
end

------------------------------------------------------------
-- The hosts
------------------------------------------------------------

local function Icon(name)
    return (AltStable.MEDIA_PATH or "Interface\\AddOns\\AltStable\\Media\\") .. "Icons\\" .. name .. ".tga"
end

-- Ours under the last of Blizzard's tabs, or at the edge where it has none.
local function Under(tab, last, edge, top)
    tab:ClearAllPoints()
    if last then
        tab:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -2)
    else
        tab:SetPoint("TOPLEFT", edge, "TOPRIGHT", 0, top)
    end
end

-- The bank (BankFrame.lua): page tabs from a pool, released and re-anchored by
-- RefreshPageTabs on every show, page change and purchase. The first sits at
-- the corner, the rest hang from it. Only the first is moved; ours goes under
-- the one nothing hangs from.
D.BANK_TOP = -60
local function BankTabs(bf)
    local pool, active, from, isTab = bf.bankPageTabPool, {}, {}, {}
    if pool and pool.EnumerateActive then
        for t in pool:EnumerateActive() do active[#active + 1] = t end
    end
    for _, t in ipairs(active) do isTab[t] = true end
    local first, last
    for _, t in ipairs(active) do
        local _, rel = t:GetPoint(1)
        if isTab[rel] then from[rel] = true else first = t end
    end
    for _, t in ipairs(active) do
        if not from[t] then last = t end
    end
    return first, last, active
end
D.Define({
    key = "bank", setting = "drawerBank",
    frame = function() return rawget(_G, "BankFrame") end,
    title = "AltStable: Warband Bank",
    line  = "Every character's bags, bank and mail.",
    icon  = Icon("warband"),
    minPanelW = 740,   -- Warband's MIN_PANEL_W (its toolbar), checked by test_warband
    box   = function(bf) return (BankTabs(bf)) end,
    pooled = true,
    allowed = function()
        return not AltStable.IsPluginEnabled or AltStable.IsPluginEnabled("warband")
    end,
    open = function()
        if AltStable.OpenSheetOn then
            AltStable.OpenSheetOn("warband", { keepGameUI = true, args = { "bank" } })
        end
    end,
    place = function(bf, edge, tab, carry, lowest)
        local first, last, active = BankTabs(bf)
        Under(tab, carry(first) and last or lowest(active), edge, D.BANK_TOP)
    end,
    hook = function(bf)
        if type(bf.RefreshPageTabs) == "function" then
            hooksecurefunc(bf, "RefreshPageTabs", function() D.Relaid("bank") end)
        end
    end,
})

-- The character window (Camelot CharacterFrame.xml): its mode tabs live in one
-- container, ModeTabs, at its top right; UpdateTabLayout stacks the shown ones
-- inside it. The container rides the drawer; ours goes under the last shown
-- tab. A skin's row along the window's bottom stays there, ours on its own at
-- the right edge (#607), the skin's own where it draws the window wider (#689).
-- A skin that hangs the tabs from the window instead of the container (ElvUI):
-- they ride the drawer too, or it would cover them.
D.CHARACTER_TOP = -30
D.Define({
    key = "character", setting = "drawerCharacter",
    frame = function() return rawget(_G, "CharacterFrame") end,
    title = "AltStable: Account Summary",
    line  = "Every character's level, gold, bags and more, side by side.",
    icon  = Icon("account-summary"),
    box   = function(cf) return cf.ModeTabs end,
    open = function()
        if AltStable._OpenSection then AltStable._OpenSection("summary", { keepGameUI = true }) end
    end,
    place = function(cf, edge, tab, carry, lowest)
        local box = cf.ModeTabs
        local tabs = box and box.Tabs or {}
        local beside = carry(box)
        for _, t in ipairs(tabs) do
            if t:IsShown() and carry(t) then beside = true end
        end
        local last
        for _, t in ipairs(beside and tabs or {}) do
            if t:IsShown() then last = t end
        end
        Under(tab, last or lowest(tabs), edge, D.CHARACTER_TOP)
    end,
    hook = function(cf)
        if type(cf.UpdateTabLayout) == "function" then
            hooksecurefunc(cf, "UpdateTabLayout", function() D.Relaid("character") end)
        end
    end,
})

-- The profession window (Camelot Blizzard_ProfessionsFrame.xml, loaded on
-- demand): its overview tab at the top right, one tab per profession hanging
-- from it, the unused ones hidden by RefreshRightTabs. The overview tab moves;
-- ours goes under the last shown.
D.PROFESSION_TOP = -60
D.Define({
    key = "profession", setting = "drawerProfession",
    frame = function() return rawget(_G, "ProfessionsFrame") end,
    title = "AltStable: Skills",
    line  = "Every character's professions and skill levels, side by side.",
    icon  = Icon("skills"),
    box   = function(pf) return pf.ProfessionsOverviewTab end,
    open = function()
        if AltStable._OpenSection then AltStable._OpenSection("skills", { keepGameUI = true }) end
    end,
    place = function(pf, edge, tab, carry, lowest)
        local overview = pf.ProfessionsOverviewTab
        local tabs = { overview }
        for _, t in ipairs(pf.rightProfessionTabs or {}) do tabs[#tabs + 1] = t end
        local last
        if carry(overview) then
            for _, t in ipairs(tabs) do
                if t:IsShown() then last = t end
            end
        end
        Under(tab, last or lowest(tabs), edge, D.PROFESSION_TOP)
    end,
    hook = function(pf)
        if type(pf.RefreshRightTabs) == "function" then
            hooksecurefunc(pf, "RefreshRightTabs", function() D.Relaid("profession") end)
        end
    end,
})

-- The Legacy window (Camelot Blizzard_LegacySystem.xml, loaded on demand):
-- three side tabs (reward track, challenges, tree), the first at the top
-- right and the others hanging from it, never hidden or laid out again. The
-- first moves; ours goes under the last.
D.LEGACY_TOP = -60
D.Define({
    key = "legacy", setting = "drawerLegacy",
    frame = function() return rawget(_G, "LegacySystemFrame") end,
    title = "AltStable: Legacy Challenges",
    line  = "Every character's Legacy challenges and points, side by side.",
    icon  = Icon("legacy"),
    box   = function(lf) return lf.Tabs and lf.Tabs[1] end,
    minPanelW = 460,   -- the Legacy tab's MIN_PANEL_W, checked by test_legacy
    allowed = function()
        return not AltStable.IsPluginEnabled or AltStable.IsPluginEnabled("legacy")
    end,
    open = function()
        if AltStable.OpenSheetOn then
            AltStable.OpenSheetOn("legacy", { keepGameUI = true, args = { "drawer" } })
        end
    end,
    place = function(lf, edge, tab, carry, lowest)
        local tabs = lf.Tabs or {}
        local last
        if carry(tabs[1]) then
            for _, t in ipairs(tabs) do
                if t:IsShown() then last = t end
            end
        end
        Under(tab, last or lowest(tabs), edge, D.LEGACY_TOP)
    end,
})

------------------------------------------------------------
-- When each window exists: the bank and the character window at login, the
-- profession and Legacy windows when their addon loads (or at login, if it
-- is loaded already). The bank's open is a second chance: a bag addon may
-- make BankFrame late.
------------------------------------------------------------

local function IsLoaded(name)
    local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or rawget(_G, "IsAddOnLoaded")
    return f and f(name) and true or false
end

local events = CreateFrame("Frame")
D.events = events
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("BANKFRAME_OPENED")
events:SetScript("OnEvent", function(_, event, name)
    if event == "PLAYER_LOGIN" then
        D.Ensure("bank")
        D.Ensure("character")
        if IsLoaded("Blizzard_Professions") then D.Ensure("profession") end
        if IsLoaded("Blizzard_LegacySystem") then D.Ensure("legacy") end
    elseif event == "ADDON_LOADED" then
        if name == "Blizzard_Professions" then D.Ensure("profession") end
        if name == "Blizzard_LegacySystem" then D.Ensure("legacy") end
    elseif event == "BANKFRAME_OPENED" then
        D.Ensure("bank")
    end
end)
