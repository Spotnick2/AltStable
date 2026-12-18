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
-- icons-only sidebar an open group is a small cap over its tabs in one glass
-- container, a closed one a folder showing its first four icons. A closed group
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
            -- `count`: the tabs closing it hides - the open one stays (#633
            -- polish: Core closed on Account Summary is 3, not 4).
            local lit = 0
            for _, e in ipairs(mine) do if e.id == opts.active then lit = 1 end end
            local r = { key = "g:" .. g, group = g, open = open and 1 or 0, count = #mine - lit }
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

-- A closed group's folder (icons only): a square that fits its row and the
-- rail (`maxSide`), four icons two by two inside, padded evenly. At the
-- tightest step (32) a 31px square of 13px icons; with room, as wide as an
-- open group's container (45: 20px icons). Tight padding, so the icons read at
-- play size (#633 polish, round 2). `maxSide` is a hard bound: the rail, or
-- the row while it grows from a cap (Codex on #638). Returns the square's side
-- and an icon's.
S.FOLDER_PAD, S.FOLDER_GAP = 2, 1
function AltStable.SidebarFolderSize(step, maxSide)
    local side = math.max(1, math.min(maxSide or 45, math.max(20, (step or S.MIN_STEP) - 1)))
    return side, math.max(1, math.floor((side - 2 * S.FOLDER_PAD - S.FOLDER_GAP) / 2))
end

-- Where a folder's `n` icons go (top-left offsets in a `side` square, icons
-- `m` wide): laid out by how many it hides, so a part-full folder looks meant
-- (#633 polish) - one centred, two side by side, three as two over one, four
-- two by two. Centred both ways. Returns up to four { x, y }.
function AltStable.SidebarFolderSlots(n, side, m)
    n = math.max(0, math.min(4, n or 0))
    local g = S.FOLDER_GAP
    local rows = { math.min(n, 2), n - 2 }
    if rows[2] <= 0 then rows[2] = nil end
    local y = math.floor((side - (#rows * m + (#rows - 1) * g)) / 2)
    local out = {}
    for _, k in ipairs(rows) do
        local x = math.floor((side - (k * m + (k - 1) * g)) / 2)
        for i = 1, k do out[#out + 1] = { x = x + (i - 1) * (m + g), y = y } end
        y = y + m + g
    end
    return out
end

------------------------------------------------------------
-- The group rows' widgets: one button a group, which is its header, its cap or
-- its folder as the mode wants. Icons only, an open group's tabs sit in one
-- container, a closed group's icons in a folder: both the skin's glass (a
-- LibGlass pill, AltStable.SkinPill), so they wear the preset the player
-- chose, or the theme's own hover tone without glass - no colour of ours.
-- Made on first use, here rather than in SheetUI's window builder (at Lua
-- 5.1's 200 locals). A skin change asks for a reload, so a backing built once
-- stays right.
------------------------------------------------------------

-- The client's own disclosure arrows, the friends list's category headers
-- (#633 polish: the sort arrow read as a sort). Two atlases, cross-faded while
-- a group opens or closes: turning one would stretch it (11x16, not square).
local ARROW_RIGHT = "friendslist-categorybutton-arrow-right"
local ARROW_DOWN  = "friendslist-categorybutton-arrow-down"
local BOX_INSET = 5   -- the container and the folders, in from the rail's sides
local ARROW_IDLE = 0.8   -- the arrows' alpha at rest; full under the mouse

local function GroupColor(b)
    if b._hover then return unpack(AltStable.C.TEXT_BRIGHT) end
    return AltStable.SkinNavDim()
end

-- The glass behind a container or a folder: a pill on `frame` under glass,
-- the full rim and lit from above so it holds its own over a busy scene (its
-- opacity stays the preset's); else the theme's hover tone, on `flatOn` (a
-- region of a frame drawn under the tabs).
local function Backing(frame, flatOn)
    local pill = AltStable.SkinPill
        and AltStable.SkinPill(frame, { size = "small", highlight = false, reflect = true })
    if pill then return pill end
    local t = (flatOn or frame):CreateTexture(nil, "BACKGROUND")
    t:SetColorTexture(unpack(AltStable.C.BG_BTN_HOVER))
    if not flatOn then t:SetAllPoints(frame) end
    return t
end

local DrawGroup   -- below; the button's hover draws it again

-- A sidebar tooltip sits beside its button, to the right (#534).
-- ANCHOR_RIGHT puts its bottom at the button's top, so the top rows' rose
-- into the title bar, over the tab's name. A tab's one-line name is centred
-- on the button; a group's list (`down`) hangs from the button's top, since
-- centred, a folder's four lines at the top row reached the title bar (seen
-- in game) and Plugins' seven would go into it.
function AltStable.SidebarTipOwner(b, down)
    GameTooltip:SetOwner(b, "ANCHOR_NONE")
    GameTooltip:ClearAllPoints()
    if down then
        GameTooltip:SetPoint("TOPLEFT", b, "TOPRIGHT", 6, 0)
    else
        GameTooltip:SetPoint("LEFT", b, "RIGHT", 6, 0)
    end
end

local function Tooltip(b)
    local g = b.group
    local tabs, active = b._tabs or {}, b._active
    local open = (b._open or 0) >= 0.5
    if b._kind == "header" and open then return end   -- an open header says it all
    AltStable.SidebarTipOwner(b, true)
    GameTooltip:SetText(AltStable.SIDEBAR_GROUP_LABEL[g] or g)
    if not open then
        -- What opening it shows: the tabs it hides (the open one is in view).
        for _, t in ipairs(tabs) do
            if t.sectionId ~= active then
                GameTooltip:AddLine(t.lbl and t.lbl:GetText() or t.sectionId, 1, 1, 1)
            end
        end
    end
    local hr, hg, hb = unpack(AltStable.C.TEXT_HELP or { 0.6, 0.6, 0.6 })
    GameTooltip:AddLine(open and "Click to collapse" or "Click to expand", hr, hg, hb)
    GameTooltip:Show()
end

local function MakeGroupButton(sb, g)
    local b = CreateFrame("Button", nil, sb)
    b.group = g
    b.chevR = b:CreateTexture(nil, "OVERLAY")
    b.chevR:SetAtlas(ARROW_RIGHT)
    b.chevR:SetSize(10, 15)   -- the atlas's 11x16, a touch under
    b.chevD = b:CreateTexture(nil, "OVERLAY")
    b.chevD:SetAtlas(ARROW_DOWN)
    b.chevD:SetSize(15, 10)
    for _, c in ipairs({ b.chevR, b.chevD }) do c:SetDesaturated(true) end   -- silver, coloured below
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.label:SetPoint("LEFT", 28, 0)
    b.label:SetJustifyH("LEFT")
    b.label:SetText(string.upper(AltStable.SIDEBAR_GROUP_LABEL[g] or g))
    b.countText = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.countText:SetPoint("RIGHT", -12, 0)
    b.rule = b:CreateTexture(nil, "ARTWORK")
    b.rule:SetHeight(1)
    b.rule:SetPoint("BOTTOMLEFT", 12, 0)
    b.rule:SetPoint("BOTTOMRIGHT", -12, 0)
    b.rule:SetColorTexture(unpack(AltStable.C.SEP))
    -- The folder: a square of its own, its backing and the four icons on it
    -- (a preview: the folder is one control).
    b.tile = CreateFrame("Frame", nil, b)
    b.tileBack = Backing(b.tile)
    b.mini = {}
    for i = 1, 4 do
        b.mini[i] = b.tile:CreateTexture(nil, "ARTWORK")
        b.mini[i]:SetTexCoord(0, 1, 1, 0)   -- as the tabs' icons (SetSidebarIconTexture)
    end
    b.tile:Hide()
    -- An open group's container, icons only: from its first tab to its last,
    -- under them. A frame for the pill (taking no clicks), or a texture of the
    -- sidebar's own without glass, which draws under every tab.
    b.box = CreateFrame("Frame", nil, sb)
    b.box:SetFrameLevel(sb:GetFrameLevel() + 1)   -- its pill goes one under: the sidebar's level
    b.boxBack = Backing(b.box, sb)
    b.box:Hide()
    if b.boxBack.Hide and b.boxBack:GetParent() == sb then b.boxBack:Hide() end
    b:SetScript("OnClick", function() if sb.ToggleGroup then sb.ToggleGroup(g) end end)
    -- The tooltip is DrawGroup's, so it follows a click under a still pointer.
    b:SetScript("OnEnter", function()
        b._hover, b._tipKey = true, nil
        if b._args then DrawGroup(unpack(b._args)) else Tooltip(b) end
    end)
    b:SetScript("OnLeave", function()
        b._hover, b._tipKey = nil, nil
        if GameTooltip:IsOwned(b) then GameTooltip:Hide() end
        if b._args then DrawGroup(unpack(b._args)) end
    end)
    return b
end

-- Draw one group's button for its row `r` at `step`: its `tabs` in order, the
-- lit one's id `active`, the rail `maxSide` wide for a folder.
DrawGroup = function(b, r, step, compact, tabs, active, maxSide)
    b._args = { b, r, step, compact, tabs, active, maxSide }
    b._kind, b._tabs, b._active = r.kind, tabs, active
    local open = r.open or 0
    b._open = open
    local cr, cg, cb = GroupColor(b)
    local lit = b._hover and 1 or ARROW_IDLE
    b.chevR:SetVertexColor(cr, cg, cb)
    b.chevD:SetVertexColor(cr, cg, cb)
    b.chevR:ClearAllPoints()
    b.chevD:ClearAllPoints()
    if compact then
        -- Open, a cap: the down arrow, centred over the container. Closed, the
        -- folder. The two cross-fade while the group opens or closes.
        b.chevD:SetPoint("CENTER", b, "TOP", 0, -S.CAP_H / 2)
        b.chevD:SetAlpha(open * lit)
        b.chevD:Show()
        b.chevR:Hide()
        b.label:Hide(); b.countText:Hide(); b.rule:Hide()
        -- Bound by the row as it is now: growing from a cap, it's short.
        local side, m = AltStable.SidebarFolderSize(step, math.min(maxSide or 45, math.floor(r.h or step) - 1))
        b.tile:ClearAllPoints()
        b.tile:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.tile:SetSize(side, side)
        -- Brighter under the mouse; the icons are the tile's, so they fade with it.
        b.tile:SetAlpha((1 - open) * (b._hover and 1 or 0.85))
        b.tile:SetShown(open < 1)
        -- Its preview: the tabs it hides. The open one is in view below it,
        -- so not shown twice (#633 polish) - unless it's the only one.
        local preview = {}
        for _, tab in ipairs(tabs) do
            if tab.sectionId ~= active then preview[#preview + 1] = tab end
        end
        if #preview == 0 then preview = tabs end
        local withArt = {}
        for _, tab in ipairs(preview) do
            if tab.iconPath then withArt[#withArt + 1] = tab end
        end
        local slots = AltStable.SidebarFolderSlots(#withArt, side, m)
        for i, t in ipairs(b.mini) do
            local tab, at = withArt[i], slots[i]
            if tab and at then
                t:SetTexture(tab.iconPath)
                t:SetSize(m, m)
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", b.tile, "TOPLEFT", at.x, -at.y)
                t:Show()
            else
                t:Hide()
            end
        end
    else
        -- A header: the arrow (right closed, down open), the name, and while
        -- closed how many tabs it hides - none, no number.
        b.chevR:SetPoint("CENTER", b, "LEFT", 17, 0)
        b.chevD:SetPoint("CENTER", b, "LEFT", 17, 0)
        b.chevR:SetAlpha((1 - open) * lit); b.chevR:Show()
        b.chevD:SetAlpha(open * lit); b.chevD:Show()
        b.label:SetTextColor(cr, cg, cb)
        b.label:Show(); b.rule:Show()
        local hidden = r.count or 0
        b.countText:SetText(tostring(hidden))
        b.countText:SetTextColor(cr, cg, cb)
        b.countText:SetAlpha(1 - open)
        b.countText:SetShown(hidden > 0)
        b.tile:Hide()
    end
    -- Hovered, the tooltip redrawn when what it says changes: a click opens
    -- or closes the group under a pointer that doesn't move, so no OnEnter
    -- comes, and a late plugin adds a tab to the list (Codex on #638).
    if b._hover then
        local ids = {}
        for i, tab in ipairs(tabs) do ids[i] = tostring(tab.sectionId) end
        local key = r.kind .. ((open >= 0.5) and "1" or "0") .. tostring(active) .. "|" .. table.concat(ids, ",")
        if key ~= b._tipKey then
            b._tipKey = key
            if GameTooltip:IsOwned(b) then GameTooltip:Hide() end
            Tooltip(b)
        end
    end
end

-- Every group's button and container for the rows shown (`shown`, by key),
-- the sidebar `sb` with its tabs in `sb.order`, the lit tab's id `active`.
function AltStable.SidebarDrawGroups(sb, shown, step, compact, active)
    sb.groupBtns = sb.groupBtns or {}
    local maxSide = math.max(20, (tonumber(sb:GetWidth()) or 55) - 2 * BOX_INSET)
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
            DrawGroup(b, r, step, compact, tabs, active, maxSide)
            -- The container: the group's tabs on screen, leaving ones too, so it
            -- closes up with them as they fold into the cap.
            local top, bottom
            for _, t in ipairs(tabs) do
                local tr = shown[t.sectionId]
                if tr then
                    if not top or tr.y > top then top = tr.y end
                    local tb = tr.y - tr.h
                    if not bottom or tb < bottom then bottom = tb end
                end
            end
            local boxA = compact and (r.open or 0) * r.alpha or 0
            local flat = b.boxBack:GetParent() == sb and b.boxBack or nil
            if boxA > 0 and top then
                local region = flat or b.box
                region:ClearAllPoints()
                region:SetPoint("TOPLEFT", sb, "TOPLEFT", BOX_INSET, top)
                region:SetPoint("BOTTOMRIGHT", sb, "TOPRIGHT", -BOX_INSET, bottom + 1)
                region:SetAlpha(boxA)
                region:Show()
            else
                b.box:Hide()
                if flat then flat:Hide() end
            end
        elseif b then
            b:Hide()
            b.box:Hide()
            if b.boxBack:GetParent() == sb then b.boxBack:Hide() end
        end
    end
end
