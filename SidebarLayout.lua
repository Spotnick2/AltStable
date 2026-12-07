------------------------------------------------------------
-- AltStable/SidebarLayout.lua - the sidebar's arithmetic (#633)
--
-- Pure: no frames, no state. SheetUI.lua's sidebar asks it how far apart the
-- tabs go, how big their icons are and how tall the sidebar must be, so the
-- floor (the window's minimum height) and the placement can't disagree. Kept
-- out of SheetUI.lua's window builder, which is at Lua 5.1's 200 locals.
--
-- The sidebar, top to bottom: an 8px inset, the tabs, then Options pinned at
-- the foot under a separator 12px above it, 4px off the bottom, and 8px of
-- breathing space. Options takes the tabs' step like any of them, so it counts
-- as one more unit (Codex on #633). With the title bar (30) the fixed part is
-- 62px: the sidebar ends 1px above the window's bottom edge.
------------------------------------------------------------

AltStable = AltStable or {}

local S = {
    MIN_STEP = 32,     -- the floor counts this (#633, was 40)
    SQUEEZE  = 26,     -- only on a screen shorter than the floor: the last tab still clears Options
    MAX_STEP = 53,     -- with room, as before
    ICON_MIN = 24,
    ICON_MAX = 36,
    ICON_X   = 10,     -- the full-size icon's left edge; a smaller one stays centred on it
    FIXED    = 32,     -- top inset 8, Options' separator gap 12, its inset 4, breath 8
}
AltStable.SIDEBAR = S

-- The step for a sidebar `room` tall (the window less its title bar), with
-- `units` rows that take the step (the tabs and Options) and `fixedRows` px of
-- rows that don't. Rounded down, then held between SQUEEZE and MAX_STEP: the
-- window is never shorter than the floor (MIN_STEP) unless the screen is, and
-- then the tabs close up further rather than run into Options (Codex review
-- of #529).
function AltStable.SidebarStep(room, units, fixedRows)
    units = math.max(1, units or 1)
    local step = math.floor(((room or 0) - S.FIXED - (fixedRows or 0)) / units)
    return math.max(S.SQUEEZE, math.min(S.MAX_STEP, step))
end

-- How tall the sidebar must be at its tightest: the window's floor, less the
-- title bar. 10 tabs and Options: 32 + 11 * 32 = 384.
function AltStable.SidebarFloorHeight(units, fixedRows)
    return S.FIXED + (fixedRows or 0) + math.max(0, units or 0) * S.MIN_STEP
end

-- A tab's icon at a step: 36px at 53 apart, 24px at 32, in proportion between;
-- 24 too when squeezed below 32 (a 25px button still holds it).
function AltStable.SidebarIconSize(step)
    local t = ((step or S.MAX_STEP) - S.MIN_STEP) / (S.MAX_STEP - S.MIN_STEP)
    local size = math.floor(S.ICON_MIN + t * (S.ICON_MAX - S.ICON_MIN) + 0.5)
    return math.max(S.ICON_MIN, math.min(S.ICON_MAX, size))
end

-- Where that icon's left edge goes, so every size shares one centre: the
-- compact rail (56px) stays centred and the labels keep their column.
function AltStable.SidebarIconX(size)
    return S.ICON_X + math.floor((S.ICON_MAX - size) / 2)
end

------------------------------------------------------------
-- Grouped mode (#633, opt-in): the tabs under two headers, Core and Plugins,
-- each opened or closed with a click, as Discord's channel categories. In the
-- icons-only sidebar an open group is a small cap over its tabs on a tinted
-- band, a closed one a folder showing its first four icons. A closed group
-- still shows the tab that's open, and toggling a group never switches tab.
------------------------------------------------------------

S.HEADER_H = 22   -- an expanded sidebar's group header
S.CAP_H    = 16   -- an icons-only sidebar's open group: its chevron
AltStable.SIDEBAR_GROUPS = { "core", "plugins" }
AltStable.SIDEBAR_GROUP_LABEL = { core = "Core", plugins = "Plugins" }

-- The rows the sidebar shows, top to bottom, Options apart. `entries` are the
-- tabs in their order, { id, group }; `opts` the mode: grouped, compact,
-- closed (a set of group ids) and active (the lit tab's id). Returns the rows
-- ({ key, kind, group, unit, h, open, count }), how many take the step
-- (`units`: tabs and folders) and the fixed rows' height (headers, caps).
-- Geometry only: where things go is SidebarRowsAt's, how they fade the
-- transition's.
function AltStable.SidebarModel(entries, opts)
    opts = opts or {}
    local rows, units, fixed = {}, 0, 0
    local function Tab(e)
        rows[#rows + 1] = { key = e.id, kind = "tab", group = e.group, unit = true }
        units = units + 1
    end
    if not opts.grouped then
        for _, e in ipairs(entries or {}) do Tab(e) end
        return rows, units, fixed
    end
    local closed = opts.closed or {}
    for _, g in ipairs(AltStable.SIDEBAR_GROUPS) do
        local mine = {}
        for _, e in ipairs(entries or {}) do
            -- Anything that isn't core is a plugin's tab.
            if (e.group == "core" and "core" or "plugins") == g then
                mine[#mine + 1] = { id = e.id, group = g }
            end
        end
        if #mine > 0 then   -- a group with no tab isn't drawn
            local open = not closed[g]
            local r = { key = "g:" .. g, group = g, open = open and 1 or 0, count = #mine }
            if not opts.compact then
                r.kind, r.h = "header", S.HEADER_H
                fixed = fixed + r.h
            elseif open then
                r.kind, r.h = "cap", S.CAP_H
                fixed = fixed + r.h
            else
                r.kind, r.unit = "folder", true
                units = units + 1
            end
            rows[#rows + 1] = r
            for _, e in ipairs(mine) do
                if open or e.id == opts.active then Tab(e) end
            end
        end
    end
    return rows, units, fixed
end

-- Each row's place at a step, by key: y (from the sidebar's top, negative, as
-- SetPoint takes it) and h, below a `top` inset.
function AltStable.SidebarRowsAt(rows, step, top)
    local out, y = {}, -(top or 8)
    for _, r in ipairs(rows or {}) do
        local h = r.unit and step or r.h
        out[r.key] = { y = y, h = h, kind = r.kind, group = r.group, open = r.open, count = r.count, alpha = 1 }
        y = y - h
    end
    return out
end

-- The rows shown `e` (0..1, eased) of the way from one placing to another: a
-- row in both slides and takes its new height; a tab leaving folds up into its
-- group's row while fading out over the first half, and a tab arriving unfolds
-- from it, fading in over the second half. `from` may itself be a mid-way
-- placing (a click reversing a transition), alphas and all. Marks rows
-- `leaving`/`arriving`, which take no clicks - and a row caught moving in
-- `from` stays `arriving` on its way back: reopened in the second half of a
-- close, the tabs pass under the pointer still overlapping (Codex on #637).
function AltStable.SidebarLerpRows(from, to, e)
    from, to, e = from or {}, to or {}, math.max(0, math.min(1, e or 0))
    local function L(a, b) return a + (b - a) * e end
    local out = {}
    for k, t in pairs(to) do
        local f = from[k]
        if f then
            out[k] = { y = L(f.y, t.y), h = L(f.h, t.h), kind = t.kind, group = t.group, count = t.count,
                       open = L(f.open or t.open or 0, t.open or 0), alpha = L(f.alpha or 1, 1),
                       arriving = (f.leaving or f.arriving) or nil }
        else
            local g = t.kind == "tab" and t.group and from["g:" .. t.group]
            out[k] = { y = L(g and g.y or t.y, t.y), h = t.h, kind = t.kind, group = t.group, count = t.count,
                       open = t.open, alpha = math.max(0, 2 * e - 1), arriving = true }
        end
    end
    for k, f in pairs(from) do
        if not to[k] then
            local g = f.kind == "tab" and f.group and to["g:" .. f.group]
            out[k] = { y = L(f.y, g and g.y or f.y), h = f.h, kind = f.kind, group = f.group, count = f.count,
                       open = f.open, alpha = (f.alpha or 1) * math.max(0, 1 - 2 * e), leaving = true }
        end
    end
    return out
end

-- The chevron's angle for a group `open` (0..1). The arrow file points up
-- (the sheet's sort arrows use it as is for ascending): turned half a turn it
-- points down, for an open group, and a quarter turn clockwise it points
-- right, for a closed one (Codex on #637). SetRotation turns counter-clockwise;
-- opening turns it the short way, clockwise from right to down.
function AltStable.SidebarChevronRotation(open)
    return -math.pi / 2 * (1 + math.max(0, math.min(1, open or 0)))
end

-- A folder's four icons: 13px at the tightest step, up to 18 with room.
function AltStable.SidebarMiniIconSize(step)
    local size = math.floor(13 + ((step or S.MIN_STEP) - S.MIN_STEP) * 5 / (S.MAX_STEP - S.MIN_STEP) + 0.5)
    return math.max(13, math.min(18, size))
end

------------------------------------------------------------
-- The group rows' widgets: one button a group, which is its header, its cap or
-- its folder as the mode wants, and one band texture behind an open group's
-- tabs in the icons-only sidebar. Made on first use, here rather than in
-- SheetUI's window builder (at Lua 5.1's 200 locals).
------------------------------------------------------------

local CHEVRON = "Interface\\Buttons\\UI-SortArrow"

local function GroupColor(b)
    if b._hover then return unpack(AltStable.C.TEXT_BRIGHT) end
    return AltStable.SkinNavDim()
end

local function MakeGroupButton(sb, g)
    local b = CreateFrame("Button", nil, sb)
    b.group = g
    -- The header: chevron, name, and the count of its tabs while closed.
    b.chev = b:CreateTexture(nil, "OVERLAY")
    b.chev:SetSize(9, 9)
    b.chev:SetTexture(CHEVRON)
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.label:SetPoint("LEFT", 26, 0)
    b.label:SetJustifyH("LEFT")
    b.label:SetText(string.upper(AltStable.SIDEBAR_GROUP_LABEL[g] or g))
    b.countText = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.countText:SetPoint("RIGHT", -12, 0)
    b.rule = b:CreateTexture(nil, "ARTWORK")
    b.rule:SetHeight(1)
    b.rule:SetPoint("BOTTOMLEFT", 12, 0)
    b.rule:SetPoint("BOTTOMRIGHT", -12, 0)
    b.rule:SetColorTexture(unpack(AltStable.C.SEP))
    -- The folder: a tinted tile and its first four tabs' icons, two by two.
    b.tile = b:CreateTexture(nil, "BACKGROUND")
    b.tile:SetColorTexture(1, 1, 1, 0.07)
    b.mini = {}
    for i = 1, 4 do
        b.mini[i] = b:CreateTexture(nil, "ARTWORK")
        b.mini[i]:SetTexCoord(0, 1, 1, 0)   -- as the tabs' icons (SetSidebarIconTexture)
    end
    -- Behind an open group's tabs, icons only: not part of the button, so it
    -- takes no clicks.
    b.band = sb:CreateTexture(nil, "BACKGROUND")
    b.band:SetColorTexture(1, 1, 1, 0.05)
    b.band:Hide()
    b:SetScript("OnClick", function() if sb.ToggleGroup then sb.ToggleGroup(g) end end)
    b:SetScript("OnEnter", function()
        b._hover = true
        b.label:SetTextColor(GroupColor(b))
        if b._kind == "header" then return end
        GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
        GameTooltip:SetText(AltStable.SIDEBAR_GROUP_LABEL[g] or g)
        if b._kind == "folder" then
            for _, t in ipairs(b._tabs or {}) do
                GameTooltip:AddLine(t.lbl and t.lbl:GetText() or t.sectionId, 1, 1, 1)
            end
        end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        b._hover = nil
        b.label:SetTextColor(GroupColor(b))
        if GameTooltip:IsOwned(b) then GameTooltip:Hide() end
    end)
    return b
end

-- Draw one group's button for its row `r` at `step`, its `tabs` in order.
local function DrawGroup(b, r, step, compact, tabs)
    b._kind, b._tabs = r.kind, tabs
    local open = r.open or 0
    b._open = open
    -- Down when open, right when closed, turning between.
    b._rotation = AltStable.SidebarChevronRotation(open)
    b.chev:SetRotation(b._rotation)
    b.chev:ClearAllPoints()
    if compact then
        -- A cap over the open group's tabs; a folder for a closed one. The two
        -- cross-fade while the group opens or closes.
        b.chev:SetPoint("TOP", b, "TOP", 0, -3)
        b.chev:SetAlpha(open)
        b.label:Hide(); b.countText:Hide(); b.rule:Hide()
        local m = AltStable.SidebarMiniIconSize(step)
        local side = 2 * m + 3
        b.tile:ClearAllPoints()
        b.tile:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.tile:SetSize(side + 8, side + 8)
        b.tile:SetAlpha(1 - open)
        b.tile:Show()
        for i, t in ipairs(b.mini) do
            local tab = tabs[i]
            if tab and tab.iconPath then
                t:SetTexture(tab.iconPath)
                t:SetSize(m, m)
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", b.tile, "TOPLEFT", 4 + ((i - 1) % 2) * (m + 3), -4 - math.floor((i - 1) / 2) * (m + 3))
                t:SetAlpha(1 - open)
                t:Show()
            else
                t:Hide()
            end
        end
    else
        b.chev:SetPoint("LEFT", b, "LEFT", 12, 0)
        b.chev:SetAlpha(1)
        b.label:SetTextColor(GroupColor(b))
        b.label:Show(); b.rule:Show()
        b.countText:SetText(tostring(r.count or #tabs))
        b.countText:SetTextColor(AltStable.SkinNavDim())
        b.countText:SetAlpha(1 - open)
        b.countText:Show()
        b.tile:Hide()
        for _, t in ipairs(b.mini) do t:Hide() end
    end
end

-- Every group's button and band for the rows shown (`shown`, by key), the
-- sidebar `sb` with its tabs in `sb.order`.
function AltStable.SidebarDrawGroups(sb, shown, step, compact)
    sb.groupBtns = sb.groupBtns or {}
    for _, g in ipairs(AltStable.SIDEBAR_GROUPS) do
        local r = shown and shown["g:" .. g]
        local b = sb.groupBtns[g]
        if r and r.alpha > 0 then
            if not b then b = MakeGroupButton(sb, g); sb.groupBtns[g] = b end
            local tabs = {}
            for _, t in ipairs(sb.order or {}) do
                if (t.group == "core" and "core" or "plugins") == g then tabs[#tabs + 1] = t end
            end
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", sb, "TOPLEFT", 0, r.y)
            b:SetPoint("TOPRIGHT", sb, "TOPRIGHT", 0, r.y)
            b:SetHeight(math.max(1, r.h - 1))
            b:SetAlpha(r.alpha)
            b:EnableMouse(not r.leaving)
            b:Show()
            DrawGroup(b, r, step, compact, tabs)
            -- The band: from the cap's top to the group's last tab shown.
            local bottom
            for _, t in ipairs(tabs) do
                local tr = shown[t.sectionId]
                if tr and tr.alpha > 0 then
                    local tb = tr.y - tr.h
                    if not bottom or tb < bottom then bottom = tb end
                end
            end
            local bandA = compact and (r.open or 0) * r.alpha or 0
            if bandA > 0 and bottom then
                b.band:ClearAllPoints()
                b.band:SetPoint("TOPLEFT", sb, "TOPLEFT", 5, r.y)
                b.band:SetPoint("BOTTOMRIGHT", sb, "TOPRIGHT", -5, bottom)
                b.band:SetAlpha(bandA)
                b.band:Show()
            else
                b.band:Hide()
            end
        elseif b then
            b:Hide()
            b.band:Hide()
        end
    end
end
