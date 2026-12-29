------------------------------------------------------------
-- RealsView.lua - Instances' Daily Reals view (#771): one row per dungeon or
-- wing, one column per alt, what each boss still pays today.
--
-- It only draws. What is known, and what isn't, is Reals.lua's answer: "?"
-- here always means "not known", never "none left".
--
-- Selection and expansion are separate: `sel` is the dungeon and alt the
-- summary talks about, `expanded` the dungeons showing their bosses.
--
-- The preview is the dungeon's own art (Media/Dungeons, by the row's key) or,
-- in its place, the zone's map around the entrance (EntranceMap.lua). No art:
-- a plain band. No map from the client: no button.
------------------------------------------------------------

local SI = AltStable and AltStable.RaidsPlugin
if not SI or not SI.Reals or not SI.Widgets or not SI.EntranceMap then return end

local R, W, E = SI.Reals, SI.Widgets, SI.EntranceMap
local V = {}
SI.RealsView = V

local LAY = SI.LAYOUT
local NAME_COL_W, COL_W, HEADER_H = LAY.NAME_COL_W, LAY.COL_W, LAY.HEADER_H
local ROW_GAP, PAD_X, PAD_Y, TITLE_H = LAY.ROW_GAP, LAY.PAD_X, LAY.PAD_Y, LAY.TITLE_H
local HBAR_H, STATS_H, MAX_COLS, MAX_VIEW_COLS = LAY.HBAR_H, LAY.STATS_H, LAY.MAX_COLS, LAY.MAX_VIEW_COLS
local ROW_H, BOSS_H, VBAR_W = 30, 22, W.VBAR_W
local CARD_H, TOOL_H, LEGEND_H = 66, 28, 24
local PREVIEW_H, PREVIEW_GAP = 136, 8   -- the summary is as tall beside it
local PREVIEW_MAX_W = 600        -- wider, the 3:1 art would be cut to a slit
local PREVIEW_MIN_W = 420        -- narrower, there is only the summary
local NAME_MAX_W, COL_MAX_W = 300, 110  -- the columns take the room few alts leave
local MIN_W = 560                -- the summary and the title line
local MIN_LEVEL = 50             -- the lowest of these dungeons starts about there
local CARD_TOP = PAD_Y + TITLE_H + 2
-- From the panel's top, for a card this tall: the toolbar, the header, the rows.
local function Tops(cardH)
    local tool = CARD_TOP + cardH + 6
    return tool, tool + TOOL_H, tool + TOOL_H + HEADER_H
end

local DASH = "\226\128\148"      -- can't enter
local GREEN, AMBER, GREY = { 0.45, 0.90, 0.45 }, { 1.00, 0.76, 0.15 }, { 0.55, 0.55, 0.55 }

V.FILTERS = {
    { id = "all",      text = "All dungeons" },
    { id = "ek",       text = "Eastern Kingdoms" },
    { id = "kalimdor", text = "Kalimdor" },
    { id = "left",     text = "Reals left" },
    { id = "progress", text = "In progress" },
}
V.state = { sel = nil, expanded = {}, filter = "all" }     -- this session's

------------------------------------------------------------
-- What the grid shows
------------------------------------------------------------

local LEGEND = {
    "|cff73e673" .. "6/6|r Available", "|cffffc226" .. "3/6|r Partial",
    "|cff8c8c8c" .. "0/6|r Done", "|cff8c8c8c?|r Unknown",
}
local LEGEND_LOCKED = "|cff8c8c8c" .. DASH .. "|r Level too low"

local function Me() return UnitGUID and UnitGUID("player") end

local function Claimed(v)
    for _, s in pairs(v and v.state or {}) do if s == "got" then return true end end
    return false
end

-- The columns: each alt of a level these dungeons take, and any that took a
-- Real today. Ranked like the raid grid's.
function V.Columns()
    local cols = {}
    for guid, c in pairs(AltStableDB or {}) do
        if type(c) == "table" and c.name
           and not (AltStable.IsCharacterOnOtherRuleset and AltStable.IsCharacterOnOtherRuleset(guid, c)) then
            local v, level = R.Evidence(guid), tonumber(c.level) or 0
            if level >= MIN_LEVEL or (v and v.today and Claimed(v)) then
                cols[#cols + 1] = { guid = guid, name = c.name, class = c.class, level = level,
                                    ilvl = tonumber(c.ilvl) or 0, v = v }
            end
        end
    end
    table.sort(cols, function(a, b)
        if a.level ~= b.level then return a.level > b.level end
        if a.ilvl ~= b.ilvl then return a.ilvl > b.ilvl end
        if a.name ~= b.name then return a.name < b.name end
        return a.guid < b.guid
    end)
    local eligible = #cols
    while #cols > MAX_COLS do cols[#cols] = nil end
    return cols, eligible
end

-- The rows the filter keeps, by the selected alt for the last two.
function V.Rows(filter, col)
    local out = {}
    for _, row in ipairs(R.ROWS) do
        local r = R.Row(row, col and col.v)
        local keep = filter == "all"
            or filter == "ek" and row.continent == "Eastern Kingdoms"
            or filter == "kalimdor" and row.continent == "Kalimdor"
            or filter == "left" and r.left > 0
            or filter == "progress" and r.left > 0 and r.left + r.unknown < r.max
        if keep then out[#out + 1] = row end
    end
    return out
end

-- A dungeon's cell: the fraction only when every boss of it is known.
function V.RowText(r)
    if r.access == "locked" then return DASH, GREY end
    if r.unknown > 0 then return "?", GREY end
    return r.left .. "/" .. r.max, r.left == 0 and GREY or r.left == r.max and GREEN or AMBER
end

function V.BossText(state, reals)
    if state == "open" then return "+" .. reals, GREEN end
    return state == "got" and "0" or state == "locked" and DASH or "?", GREY
end

-- Why a column has "?" or a dash, in words. Nil when the row is all known.
function V.Why(col, r, row)
    if r.access == "locked" then
        return ("Too low to enter: level %d needed, last seen at %d."):format(row.level, col.level)
    elseif r.access == "unsure" then
        return ("Level %d: the level needed to enter isn't known."):format(col.level)
    end
    if r.unknown == 0 then return nil end
    if col.guid == Me() then
        return "Still loading. This updates in a moment."
    end
    if not col.v then return "No data yet. Log in with this character to update its Daily Reals." end
    if not col.v.trusted then
        return "This character has played since its last update. Log in with it to update its Daily Reals."
    end
    return "This wasn't known when the character logged out. Log in with it to update its Daily Reals."
end

function V.Countdown(left)
    if not left then return nil end
    if left < 60 then return "<1m" end
    local h, m = math.floor(left / 3600), math.floor(left % 3600 / 60)
    return h > 0 and ("%dh %dm"):format(h, m) or m .. "m"
end

local function Plural(n, one, many) return n .. " " .. (n == 1 and one or many or one .. "s") end
local function Hex(class)
    local r, g, b = AltStable.GetClassRGB(class)
    return ("|cff%02x%02x%02x"):format(r * 255, g * 255, b * 255)
end

-- The summary's second line: the one boss left by name, else how many.
function V.Remaining(row, col)
    local r = R.Row(row, col.v)
    if r.access == "locked" then return "Needs level " .. row.level .. " to enter" end
    if r.unknown == r.max then return "No data for today" end
    local open, last, unknown = 0, nil, false
    for _, b in ipairs(row.bosses) do
        local s = R.Boss(row, b, col.v)
        if s == "open" then open, last = open + 1, b
        elseif not s then unknown = true end
    end
    if r.unknown > 0 then
        return open > 0 and Plural(open, "boss", "bosses") .. " remaining, others unknown"
            or "Remaining bosses unknown"
    end
    if r.left == 0 then return "Done for today" end
    if open == 1 and not unknown then return last.name .. "  \194\183  +" .. last.reals end
    -- A group whose bosses can't be told apart still has an exact total.
    if unknown then return Plural(r.left, "Real") .. " left, on bosses AltStable can't tell apart yet" end
    return open .. " bosses remaining"
end

-- The footer's totals for an alt: a "+" where unknown bosses may add to them.
function V.FooterText(col)
    local t = R.Totals(col.v)
    local more = t.unknown > 0
    if t.unknown > 0 and t.left == 0 and not Claimed(col.v) then
        return Hex(col.class) .. col.name .. "|r  |cff888888\194\183|r  no data for today"
    end
    local text
    if t.left == 0 then text = more and "no Reals known to be left" or "done for today"
    else
        text = ("%d%s %s left across %d%s %s"):format(t.left, more and "+" or "", (t.left > 1 or more) and "Reals" or "Real",
            t.rowsLeft, t.rowsUnknown > 0 and "+" or "", (t.rowsLeft > 1 or t.rowsUnknown > 0) and "dungeons" or "dungeon")
    end
    return Hex(col.class) .. col.name .. "|r  |cff888888\194\183|r  " .. text
end

-- The footer's hover: what the totals leave out.
function V.FooterRule(col, eligible, shown)
    local out = { ("A column for each character at level %d or above, and for any that took a Real today.")
        :format(MIN_LEVEL) }
    if shown < eligible then out[#out + 1] = ("%d eligible, %d shown."):format(eligible, shown) end
    if col then
        local names = {}
        for _, row in ipairs(R.ROWS) do
            if R.Row(row, col.v).unknown > 0 then names[#names + 1] = row.name end
        end
        if #names == #R.ROWS then out[#out + 1] = "Not known for " .. col.name .. ": every dungeon."
        elseif #names > 0 then
            out[#out + 1] = "Not known in full for " .. col.name .. ": " .. table.concat(names, ", ") .. "."
        end
    end
    return table.concat(out, " ")
end

------------------------------------------------------------
-- Selection
------------------------------------------------------------

local function ColOf(cols, guid)
    for _, c in ipairs(cols) do if c.guid == guid then return c end end
end

-- The selection: the character playing, else the first column, when it has
-- none on screen; its first dungeon with Reals left, else the first, when none
-- was ever chosen. A dungeon the filter hides stays the one chosen, for when
-- its rows come back; meanwhile the preview and the summary are about the
-- first one listed (`active`). An empty list keeps the chosen one there.
local function Settle(cols)
    local st = V.state
    st.sel = st.sel or {}
    local col = ColOf(cols, st.sel.guid) or ColOf(cols, Me()) or cols[1]
    st.sel.guid = col and col.guid or st.sel.guid
    local first, picked
    for _, r in ipairs(R.ROWS) do
        if r.key == st.sel.row then picked = r end
        if not first and R.Row(r, col and col.v).left > 0 then first = r end
    end
    picked = picked or first or R.ROWS[1]
    st.sel.row = picked.key
    local rows = V.Rows(st.filter, col)
    local active = rows[1] or picked
    for _, r in ipairs(rows) do if r == picked then active = r end end
    st.active = active.key
    return col, active, rows
end

local function Redraw() if SI.Refresh then SI.Refresh() end end

-- The bosses unroll and fold: `t` goes to 1 when opening, to 0 when closing.
-- The rows of a dungeon that closes stay drawn until it has.
local UNROLL = 0.18              -- seconds
local fold                       -- { key, t }
function V.Toggle(key)
    local open = not V.state.expanded[key]
    V.state.expanded[key] = open or nil
    if not (fold and fold.key == key) then fold = { key = key, t = open and 0 or 1 } end
    Redraw()
end
-- Every dungeon closed, a filtered-out one too. Nothing else changes.
function V.CollapseAll()
    fold, V.state.expanded = nil, {}
    Redraw()
end
-- The banner: selects its dungeon and opens or closes it.
function V.PickRow(key)
    V.state.sel = V.state.sel or {}
    V.state.sel.row = key
    V.Toggle(key)
end
function V.PickCell(guid, key)
    V.state.sel = { guid = guid, row = key }
    Redraw()
end
function V.PickAlt(guid)
    V.state.sel = V.state.sel or {}
    V.state.sel.guid = guid
    Redraw()
end
function V.SetFilter(id)
    V.state.filter = id
    Redraw()
end
-- Saved; the map or the art is this session's.
function V.PreviewHidden()
    return AltStableConfig ~= nil and AltStableConfig.realsPreviewHidden == true
end
function V.TogglePreview()
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.realsPreviewHidden = not V.PreviewHidden() or nil
    Redraw()
end
function V.ToggleMap()
    V.state.map = not V.state.map or nil
    Redraw()
end

------------------------------------------------------------
-- Tooltips
------------------------------------------------------------

local function CellTip(self)
    local d = self.info
    if not d then return end
    local col, row, boss = d.col, d.row, d.boss
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(col.name, AltStable.GetClassRGB(col.class))
    GameTooltip:AddLine(boss and boss.name or row.name, 0.6, 0.8, 1)
    local r = R.Row(row, col.v)
    if boss then
        local s = R.Boss(row, boss, col.v)
        if s == "open" then GameTooltip:AddLine("Pays " .. Plural(boss.reals, "Real") .. " today", unpack(GREEN))
        elseif s == "got" then GameTooltip:AddLine("Taken today", unpack(GREY))
        elseif r.unknown == 0 and not s then
            GameTooltip:AddLine("AltStable can't tell this wing's crystal bosses apart yet. The total is exact.",
                0.8, 0.8, 0.8, true)
        end
    else
        for _, b in ipairs(row.bosses) do
            local text, c = V.BossText(R.Boss(row, b, col.v), b.reals)
            GameTooltip:AddDoubleLine(b.name, text, 0.85, 0.85, 0.85, c[1], c[2], c[3])
        end
    end
    local why = V.Why(col, r, row)
    if why then GameTooltip:AddLine(why, 0.8, 0.8, 0.8, true) end
    if col.v and col.guid ~= Me() then
        GameTooltip:AddLine("As of its last session, " .. W.Ago(col.v.stamp), 0.5, 0.5, 0.5)
    end
    GameTooltip:Show()
end

local function RowTip(self)
    local row = self.row
    if not row then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(row.name, 0.6, 0.8, 1)
    GameTooltip:AddLine(row.zone .. ", " .. row.continent, 0.8, 0.8, 0.8)
    if row.level then GameTooltip:AddLine("Level " .. row.level .. " to enter", 0.8, 0.8, 0.8) end
    GameTooltip:AddLine(V.state.expanded[row.key] and "Click to hide its bosses" or "Click to show every boss",
        0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function HeadTip(self)
    local col = self.col
    if not col then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(col.name, AltStable.GetClassRGB(col.class))
    GameTooltip:AddLine("Level " .. col.level, 0.7, 0.7, 0.7)
    local t = R.Totals(col.v)
    if t.unknown > 0 and t.left == 0 and not Claimed(col.v) then
        GameTooltip:AddLine(V.Why(col, { unknown = t.unknown }), 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
end

local function HideTip() GameTooltip:Hide() end

------------------------------------------------------------
-- Building
------------------------------------------------------------

local view, card, filterBtn, resetFS, hdrScroll, hdrChild, body, bodyChild, colScroll, colChild
local preview, hideBtn, collapseBtn, stick
local hbar, vbar, headerBG, headerSep, nameHdr, emptyFS, legend
local pool = { heads = {}, rows = {}, cells = {}, vlines = {} }
local colW = COL_W      -- an alt's column, as last drawn
local flow              -- the rows drawn, for Flow
local dayEnds           -- server time the day drawn ends
local ticking

-- One timer, only while the view is on screen: the countdown each minute, and
-- a redraw when the day drawn is over.
local function Tick()
    local left = R.UntilReset()
    local text = V.Countdown(left)
    resetFS:SetText(text and ("Daily reset in |cff9ad8ff" .. text .. "|r") or "")
    if ticking then return end
    ticking = true
    C_Timer.After(math.min(60, (left or 60) + 1), function()
        ticking = nil
        if not view:IsVisible() then return end
        if dayEnds and GetServerTime() >= dayEnds then Redraw() else Tick() end
    end)
end

local function SetSideways(val)
    colScroll:SetHorizontalScroll(val)
    hdrScroll:SetHorizontalScroll(val)
end

local function Wheel(_, delta)
    if vbar:IsShown() and not (IsShiftKeyDown and IsShiftKeyDown()) then
        vbar:SetValue(vbar:GetValue() - delta * ROW_H * 2)
    elseif hbar:IsShown() then
        hbar:SetValue(hbar:GetValue() - delta * colW)
    end
end

------------------------------------------------------------
-- The preview
------------------------------------------------------------

local MAP_BTN_W, HIDE_BTN_W, FILTER_W, COLLAPSE_W = 96, 100, 170, 90

local function ArtPath(row)
    return (AltStable.MEDIA_PATH or "Interface\\AddOns\\AltStable\\Media\\")
        .. "Dungeons\\scene-dungeon-" .. row.key .. ".tga"
end

local function PreviewTip(self)
    local row = self.row
    if not row then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(row.name, 0.6, 0.8, 1)
    GameTooltip:AddLine(("%s  %.1f, %.1f"):format(row.zone, row.x, row.y), 0.8, 0.8, 0.8)
    if row.way then GameTooltip:AddLine(row.way, 0.8, 0.8, 0.8, true) end
    GameTooltip:Show()
end

local function BuildPreview()
    preview = CreateFrame("Frame", nil, view)
    preview:SetClipsChildren(true)
    preview:EnableMouse(true)
    preview:SetScript("OnEnter", PreviewTip)
    preview:SetScript("OnLeave", HideTip)
    preview.bg = preview:CreateTexture(nil, "BACKGROUND")
    preview.bg:SetAllPoints()
    preview.art = preview:CreateTexture(nil, "BORDER")
    preview.art:SetAllPoints()
    preview.map = E.Build(preview)
    preview.map:SetAllPoints()
    -- The words and the button, over either.
    preview.top = CreateFrame("Frame", nil, preview)
    preview.top:SetAllPoints()
    preview.top:SetFrameLevel(preview.map:GetFrameLevel() + 3)
    preview.shade = preview.top:CreateTexture(nil, "BACKGROUND")
    preview.shade:SetPoint("BOTTOMLEFT")
    preview.shade:SetPoint("BOTTOMRIGHT")
    preview.shade:SetHeight(28)
    preview.shade:SetColorTexture(0, 0, 0, 0.6)
    preview.zone = W.FS(preview.top, "GameFontHighlightSmall")
    preview.zone:SetPoint("LEFT", preview.shade, "LEFT", 10, 0)
    preview.zone:SetWordWrap(false)
    preview.toggle = W.TextButton(preview.top, MAP_BTN_W, V.ToggleMap)
    preview.toggle:SetPoint("RIGHT", preview.shade, "RIGHT", -5, 0)
end

-- "Collapse all", from two open dungeons in the list, where it has the room.
local function DrawCollapse(rows, cardW)
    local open = 0
    for _, r in ipairs(rows) do if V.state.expanded[r.key] then open = open + 1 end end
    collapseBtn:SetShown(open >= 2 and cardW >= FILTER_W + COLLAPSE_W + HIDE_BTN_W + 12)
end

local function DrawPreview(row, w)
    preview:SetShown(w ~= nil)
    if not w then return end
    preview:ClearAllPoints()
    preview:SetPoint("TOPLEFT", SI.Panel(), "TOPLEFT", PAD_X, -CARD_TOP)
    preview:SetSize(w, PREVIEW_H)
    local art = E.Art(row.uiMap)
    local map = art ~= nil and V.state.map == true
    preview.toggle:SetShown(art ~= nil)
    preview.toggle.label:SetText(map and "Dungeon art" or "Entrance map")
    preview.row = row
    preview.zone:SetText(map and ("%s  |cffffffff%.1f, %.1f|r"):format(row.zone, row.x, row.y) or row.zone)
    preview.zone:SetWidth(w - 20 - (art and MAP_BTN_W + 5 or 0))
    preview.map.w, preview.map.h = w, PREVIEW_H
    if map then E.Show(preview.map, { map = row.uiMap, x = row.x / 100, y = row.y / 100 }) end
    preview.map:SetShown(map)
    local scene = not map and SI.LoadTexture(preview.art, ArtPath(row))
    if scene then SI.fitBand(preview.art, w, PREVIEW_H) end
    preview.art:SetShown(scene and true or false)
    AltStable.RefreshHover(preview, PreviewTip, row)
end

local BTN_W, BAR_MAX = 110, 180                -- the button; the bar under the count
local function BuildCard()
    card = CreateFrame("Frame", nil, view)
    card.bg = card:CreateTexture(nil, "BACKGROUND")
    card.bg:SetAllPoints()
    card.name = W.FS(card, "GameFontNormalLarge")
    card.name:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -9)
    card.place = W.FS(card, "GameFontHighlightSmall")
    card.place:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -6)
    card.alt = W.FS(card, "GameFontNormal")
    card.icon = card:CreateTexture(nil, "ARTWORK")
    card.icon:SetSize(14, 14)
    card.icon:SetPoint("TOPLEFT", card.alt, "BOTTOMLEFT", 0, -4)
    card.count = W.FS(card, "GameFontHighlightSmall")
    card.count:SetPoint("LEFT", card.icon, "RIGHT", 5, 0)
    card.track = card:CreateTexture(nil, "BORDER")
    card.track:SetHeight(5)
    card.track:SetPoint("TOPLEFT", card.icon, "BOTTOMLEFT", 0, -3)
    card.track:SetColorTexture(1, 1, 1, 0.12)
    card.fill = card:CreateTexture(nil, "ARTWORK")
    card.fill:SetPoint("LEFT", card.track, "LEFT", 0, 0)
    card.fill:SetHeight(5)
    -- What isn't known: neither left nor taken.
    card.unknown = card:CreateTexture(nil, "ARTWORK")
    card.unknown:SetHeight(5)
    card.unknown:SetPoint("RIGHT", card.track, "RIGHT", 0, 0)
    card.unknown:SetColorTexture(0.45, 0.50, 0.58, 0.55)
    card.left = W.FS(card, "GameFontHighlightSmall")
    card.left:SetPoint("TOPLEFT", card.track, "BOTTOMLEFT", 0, -4)
    card.bosses = W.TextButton(card, BTN_W, function()
        if V.state.active then V.Toggle(V.state.active) end
    end)
    for _, fs in ipairs({ card.name, card.place, card.alt, card.count, card.left }) do fs:SetWordWrap(false) end
end

-- A row of the grid at y: its name's frame and its cells.
local function PutRow(j, y)
    pool.rows[j]:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 0, -y)
    for i = 1, flow.nCols do
        pool.cells[j][i]:SetPoint("TOPLEFT", colChild, "TOPLEFT", (i - 1) * colW, -y)
    end
end

-- Over the rows, or back among them.
local function LiftRow(j, on)
    local r, cells = pool.rows[j], pool.cells[j] or {}
    r:SetFrameLevel(on and colChild:GetFrameLevel() + 12 or bodyChild:GetFrameLevel() + 1)
    r.mark:SetFrameLevel(r:GetFrameLevel() + 1)
    for i = 1, #cells do
        cells[i]:SetFrameLevel(colChild:GetFrameLevel() + (on and 12 or 1))
        cells[i].line:SetShown(on)
    end
end

-- The banner of a dungeon whose bosses run past the top of the view stays at
-- the top, until its last boss pushes it out. It is the banner itself, moved:
-- its clicks, its totals and the sideways scroll are its own.
local stuck

-- The client cuts text a pixel later than art at a scroll frame's edge: the
-- tops of a passing boss's letters showed above the held banner, whatever was
-- behind it (in game, 2026-12-29). So a boss that starts above the view has no
-- words while a banner is held: it is all under it, being the shorter.
local function HideUnder(now, at)
    for j, d in ipairs(flow.display) do
        local under = now and d.boss and flow.top[j] < at or nil
        if under ~= flow.under[j] then
            flow.under[j] = under
            local alpha = under and 0 or flow.alpha[j]
            pool.rows[j]:SetAlpha(alpha)
            for i = 1, flow.nCols do pool.cells[j][i]:SetAlpha(alpha) end
        end
    end
end

local function Stick()
    if not (flow and flow.top) then return end      -- between a drawing and its places
    local at, now, y = vbar:GetValue(), nil, nil
    for j, d in ipairs(flow.display) do
        if not d.boss and flow.top[j] < at and flow.bottom[j] > at and flow.bottom[j] > flow.top[j] + ROW_H then
            now, y = j, math.min(at, flow.bottom[j] - ROW_H)
        end
    end
    if stuck and stuck ~= now then
        LiftRow(stuck, false)
        if flow.top[stuck] then PutRow(stuck, flow.top[stuck]) end
    end
    if now then
        PutRow(now, y)
        LiftRow(now, true)       -- each time: an alt may have joined
        -- Behind the name, behind the totals, and what is left of the row.
        local x = { 0, 0, flow.gridW }
        local w = { flow.nameW, flow.nCols * colW, flow.bodyW - flow.gridW }
        for i, f in ipairs(stick) do
            f:SetFrameLevel(colChild:GetFrameLevel() + 10)
            f:SetPoint("TOPLEFT", f:GetParent(), "TOPLEFT", x[i], -y)
            f:SetSize(math.max(w[i], 0.1), ROW_H)
            f.pick:SetShown(flow.display[now].row.key == V.state.active)
        end
    end
    for _, f in ipairs(stick) do f:SetShown(now ~= nil) end
    HideUnder(now, at)
    stuck = now
end

local function ScrollTo(v)
    vbar:SetValue(v)
    body:SetVerticalScroll(v)
end

-- Puts the rows drawn one under the other, the unrolling ones as far as they are.
local function Flow()
    local y, top, bottom, banner = 0, nil, nil, nil
    flow.top, flow.bottom, flow.alpha, flow.under = {}, {}, {}, {}
    for j, d in ipairs(flow.display) do
        local r, h, alpha = pool.rows[j], d.boss and BOSS_H or ROW_H, 1
        if d.boss and fold and fold.key == d.row.key then
            local e = fold.t * fold.t * (3 - 2 * fold.t)
            h, alpha = h * e, math.max(0, e * 2 - 1)     -- no words over words
        end
        local inside = math.max(0.1, h - ROW_GAP)
        flow.top[j], flow.alpha[j] = y, alpha
        PutRow(j, y)
        r:SetSize(flow.nameW, inside)
        r:SetAlpha(alpha)
        r.band:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 0, -y)
        r.band:SetPoint("BOTTOMRIGHT", bodyChild, "TOPLEFT", flow.bodyW, -(y + inside))
        r.band:SetAlpha(alpha)
        -- The last boss ends the guide, at its own tick.
        local last = d.boss and d.boss == d.row.bosses[#d.row.bosses]
        r.guide:SetHeight(last and math.floor(h / 2) + ROW_GAP or h + 0.1)
        for i = 1, flow.nCols do
            local cell = pool.cells[j][i]
            cell:SetSize(colW, inside)
            cell:SetAlpha(alpha)
        end
        if fold and fold.key == d.row.key then
            top = top or y
            bottom = y + h
        end
        if not d.boss then banner = j end
        y = y + h
        flow.bottom[banner] = y
    end
    -- An opening dungeon scrolls up as its bosses pass the end of the view,
    -- never past its own banner; a closing one leaves no blank under the rows,
    -- and keeps its banner in view if that was held at the top.
    local at = vbar:GetValue()
    if fold and top and V.state.expanded[fold.key] and bottom > at + flow.viewH then
        at = math.min(top, bottom - flow.viewH)
    elseif fold and top and not V.state.expanded[fold.key] and top < at then
        at = math.max(top, math.min(at, bottom - ROW_H))
    end
    at = math.max(0, math.min(at, y - flow.viewH))
    if at ~= vbar:GetValue() then ScrollTo(at) end
    Stick()
    for i = 1, flow.nCols do
        pool.vlines[i]:SetPoint("BOTTOMLEFT", colChild, "TOPLEFT", (i - 1) * colW, -y)
    end
end

local function FoldTick(self, elapsed)
    local open = fold and V.state.expanded[fold.key]
    if fold then
        fold.t = math.max(0, math.min(1, fold.t + (open and 1 or -1) * elapsed / UNROLL))
        Flow()       -- the last step too: it settles the scroll
        if fold.t > 0 and fold.t < 1 then return end
    end
    fold = nil
    self:SetScript("OnUpdate", nil)
    if not open then Redraw() end      -- its rows and their room go
end

local function OpenFilterMenu(btn)
    if not AltStable.ShowMenu then return end
    AltStable.ShowMenu(W.MenuEntries(V.FILTERS, V.state.filter), V.SetFilter, nil, { anchor = btn, fit = true })
end

-- What hides the rows passing under a held banner: part of its width.
local function Backing(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.pick = f:CreateTexture(nil, "BORDER")
    f.pick:SetAllPoints()
    f.edge = f:CreateTexture(nil, "ARTWORK")      -- a shadow on the rows that pass
    f.edge:SetPoint("BOTTOMLEFT")
    f.edge:SetPoint("BOTTOMRIGHT")
    f.edge:SetHeight(1)
    f.edge:SetColorTexture(0, 0, 0, 0.8)
    f:Hide()
    return f
end

local function Build()
    local panel = SI.Panel()
    view = CreateFrame("Frame", nil, panel)
    view:SetAllPoints(panel)
    -- The sheet closed over the reset, or for a while: today's rows, the time.
    view:SetScript("OnShow", function()
        if fold or dayEnds and GetServerTime() >= dayEnds then
            fold = nil
            SI.RequestRefresh()
        end
        Tick()
    end)

    resetFS = W.FS(view, "GameFontHighlightSmall", "RIGHT")
    resetFS:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD_X, -PAD_Y)
    BuildCard()
    BuildPreview()
    hideBtn = W.TextButton(view, HIDE_BTN_W, V.TogglePreview)
    filterBtn = W.DropButton(view, FILTER_W, OpenFilterMenu)
    collapseBtn = W.TextButton(view, COLLAPSE_W, V.CollapseAll)
    collapseBtn.label:SetText("Collapse all")
    collapseBtn:SetPoint("LEFT", filterBtn, "RIGHT", 6, 0)

    hdrScroll = CreateFrame("ScrollFrame", nil, view)
    hdrChild = CreateFrame("Frame", nil, hdrScroll)
    hdrScroll:SetScrollChild(hdrChild)
    body = CreateFrame("ScrollFrame", nil, view)
    bodyChild = CreateFrame("Frame", nil, body)
    body:SetScrollChild(bodyChild)
    colScroll = CreateFrame("ScrollFrame", nil, bodyChild)
    colChild = CreateFrame("Frame", nil, colScroll)
    colScroll:SetScrollChild(colChild)
    for _, s in ipairs({ body, colScroll }) do
        s:EnableMouseWheel(true)
        s:SetScript("OnMouseWheel", Wheel)
    end
    -- On the view, under the body: a sideways bar at the end of the rows would
    -- be out of sight whenever they scroll.
    hbar = W.ScrollBar(view, "HORIZONTAL", 48)
    hbar:SetScript("OnValueChanged", function(_, val) SetSideways(val) end)
    vbar = W.ScrollBar(view, "VERTICAL", 48)
    vbar:SetScript("OnValueChanged", function(_, val) body:SetVerticalScroll(val); Stick() end)

    headerBG = view:CreateTexture(nil, "BACKGROUND", nil, 2)
    headerSep = view:CreateTexture(nil, "ARTWORK")
    headerSep:SetHeight(1)
    nameHdr = W.FS(view, "GameFontNormal")
    nameHdr:SetText("Dungeon")
    -- Three, not one across: the client draws a scroll frame's children as one
    -- group, so a frame over the columns' scroll hid the held banner's totals
    -- whatever their level (in game, 2026-12-29). The columns' is among them.
    stick = { Backing(bodyChild), Backing(colChild), Backing(bodyChild) }
    emptyFS = W.FS(view, "GameFontHighlightSmall")
    legend = W.FS(view, "GameFontHighlightSmall")
    legend:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", PAD_X + 8, STATS_H + 7)
    V.ApplyTheme()
end

function V.ApplyTheme()
    if not view then return end
    local C = AltStable.C
    for _, bar in ipairs({ hbar, vbar }) do
        bar:Paint()
    end
    headerSep:SetColorTexture(unpack(C.ACCENT))
    card.bg:SetColorTexture(AltStable.SkinCardColor())
    local r, g, b = AltStable.SkinCardColor()
    for _, f in ipairs(stick) do
        f.bg:SetColorTexture(r, g, b, 1)       -- opaque, whatever the theme's cards are
        f.pick:SetColorTexture(C.ACCENT[1], C.ACCENT[2], C.ACCENT[3], 0.16)
    end
    card.name:SetTextColor(unpack(C.ACCENT))
    for _, fs in ipairs({ card.place, card.left, emptyFS, legend }) do fs:SetTextColor(unpack(C.TEXT_DIM)) end
    for _, fs in ipairs({ resetFS, nameHdr, card.count, preview.zone }) do fs:SetTextColor(unpack(C.TEXT_BRIGHT)) end
    filterBtn:Paint(false)
    card.bosses:Paint(false)
    hideBtn:Paint(false)
    collapseBtn:Paint(false)
    preview.toggle:Paint(false)
    preview.bg:SetColorTexture(AltStable.SkinCardColor())
    E.Paint(preview.map, C.ACCENT[1], C.ACCENT[2], C.ACCENT[3])
end

function V.Hide()
    if view then view:Hide() end
end

local function GetHead(i)
    local b = pool.heads[i]
    if not b then
        b = CreateFrame("Button", nil, hdrChild)
        b.text = W.FS(b, "GameFontHighlightSmall", "CENTER")
        b.text:SetAllPoints()
        b.line = b:CreateTexture(nil, "OVERLAY")
        b.line:SetHeight(2)
        b.line:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 4, 0)
        b.line:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -4, 0)
        b:SetScript("OnClick", function(self) if self.col then V.PickAlt(self.col.guid) end end)
        b:SetScript("OnEnter", HeadTip)
        b:SetScript("OnLeave", HideTip)
        pool.heads[i] = b
    end
    return b
end

-- The mouse on a boss's row, anywhere along it: lit from end to end.
local hovered
local function Over(j, on)
    if on then
        if hovered and hovered ~= j then pool.rows[hovered].hl:Hide() end
        hovered = j
    elseif hovered == j then hovered = nil end
    local r = pool.rows[j]
    r.hl:SetShown(on and r.boss == true)
end

local function GetRow(j)
    local r = pool.rows[j]
    if not r then
        r = CreateFrame("Button", nil, bodyChild)
        r.band = bodyChild:CreateTexture(nil, "BACKGROUND", nil, 1)
        r.art = r:CreateTexture(nil, "BACKGROUND")
        r.art:SetAllPoints()
        r.shade = r:CreateTexture(nil, "BORDER")
        r.shade:SetAllPoints()
        r.shade:SetColorTexture(0, 0, 0, 0.52)
        r.pick = r:CreateTexture(nil, "ARTWORK")
        r.pick:SetPoint("TOPLEFT")
        r.pick:SetPoint("BOTTOMLEFT")
        r.pick:SetWidth(3)
        r.hl = bodyChild:CreateTexture(nil, "BACKGROUND", nil, 2)
        r.hl:SetAllPoints(r.band)
        r.hl:SetColorTexture(1, 1, 1, 0.07)
        r.hl:Hide()
        r.label = W.FS(r, "GameFontNormal")
        -- + or -, drawn: the theme's accent on a dark square.
        r.mark = CreateFrame("Frame", nil, r)
        r.mark:SetSize(17, 17)
        r.mark:SetPoint("RIGHT", r, "RIGHT", -7, 0)
        r.mark.bg = r.mark:CreateTexture(nil, "BACKGROUND")
        r.mark.bg:SetAllPoints()
        r.mark.edges = W.Border(r.mark, "BORDER")
        r.mark.h = r.mark:CreateTexture(nil, "ARTWORK")
        r.mark.h:SetPoint("CENTER")
        r.mark.h:SetSize(9, 2)
        r.mark.v = r.mark:CreateTexture(nil, "ARTWORK")
        r.mark.v:SetPoint("CENTER")
        r.mark.v:SetSize(2, 9)
        -- The line tying the bosses to their dungeon.
        r.guide = r:CreateTexture(nil, "ARTWORK")
        r.guide:SetWidth(1)
        r.guide:SetPoint("TOPLEFT", r, "TOPLEFT", 14, ROW_GAP)
        r.tick = r:CreateTexture(nil, "ARTWORK")
        r.tick:SetSize(7, 1)
        r.tick:SetPoint("LEFT", r, "LEFT", 14, 0)
        r:SetScript("OnClick", function(self) if self.row then V.PickRow(self.row.key) end end)
        r:SetScript("OnEnter", function(self) Over(j, true); RowTip(self) end)
        r:SetScript("OnLeave", function() Over(j, false); HideTip() end)
        pool.rows[j] = r
    end
    return r
end

local function GetCell(j, i)
    pool.cells[j] = pool.cells[j] or {}
    local cell = pool.cells[j][i]
    if not cell then
        cell = CreateFrame("Button", nil, colChild)
        cell.hl = cell:CreateTexture(nil, "BACKGROUND")
        cell.hl:SetAllPoints()
        cell.hl:SetColorTexture(1, 1, 1, 0.06)
        cell.hl:Hide()
        cell.text = W.FS(cell, "GameFontHighlightSmall", "CENTER")
        cell.text:SetPoint("CENTER")
        cell.edges = W.Border(cell)
        -- The line between two alts, where the row is over the grid's own.
        cell.line = cell:CreateTexture(nil, "ARTWORK")
        cell.line:SetColorTexture(0, 0, 0, 0.40)
        cell.line:SetWidth(1)
        cell.line:SetPoint("TOPLEFT")
        cell.line:SetPoint("BOTTOMLEFT")
        cell.line:Hide()
        cell:SetScript("OnClick", function(self)
            local d = self.info
            if d and not d.boss then V.PickCell(d.col.guid, d.row.key) end
        end)
        cell:SetScript("OnEnter", function(self)
            if self.info and not self.info.boss then self.hl:Show() end
            Over(j, true)
            CellTip(self)
        end)
        cell:SetScript("OnLeave", function(self) self.hl:Hide(); Over(j, false); GameTooltip:Hide() end)
        pool.cells[j][i] = cell
    end
    return cell
end

------------------------------------------------------------
-- Drawing
------------------------------------------------------------

local function RealIcon()
    local ok, info = pcall(AltStable.API.GetCurrencyInfo, R.CURRENCY)
    return ok and type(info) == "table" and AltStable.API.PlainNumber(info.iconFileID) or nil
end

local function DrawCard(col, row, left, width, stacked)
    card:ClearAllPoints()
    card:SetPoint("TOPLEFT", SI.Panel(), "TOPLEFT", PAD_X + left, -CARD_TOP)
    card:SetSize(width, stacked and PREVIEW_H or CARD_H)
    for _, key in ipairs({ "alt", "icon", "count", "track", "fill", "unknown", "left" }) do card[key]:SetShown(col ~= nil) end
    -- Everything from the width it got (Codex on #774): the alt's half starts
    -- further left in a narrow card, the bar shrinks, then the button goes
    -- (the banner does the same).
    -- Beside the preview everything is under the dungeon's name instead.
    local x = stacked and 10 or math.floor(math.min(236, width * 0.42))
    local half = width - x - 10
    local button = stacked or half >= BTN_W + 70
    card.bosses:SetShown(button)
    card.bosses:ClearAllPoints()
    if stacked then card.bosses:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 10, 7)
    else card.bosses:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -6) end
    card.name:SetWidth(stacked and half or x - 16)
    card.place:SetWidth(stacked and half or x - 16)
    card.alt:SetPoint("TOPLEFT", card, "TOPLEFT", x, stacked and -47 or -5)
    card.alt:SetWidth(half - (button and not stacked and BTN_W + 6 or 0))
    card.left:SetWidth(half)
    -- Clear of the button: beside it, the bar read as its underline.
    local bar = math.max(1, math.min(BAR_MAX, half - (button and not stacked and BTN_W + 14 or 0)))
    card.count:SetWidth(half - 19 - (button and not stacked and BTN_W + 6 or 0))
    card.name:SetText(row.name)
    -- The preview names the zone too: only the continent where both don't fit.
    card.place:SetText(row.continent .. "  \194\183  " .. row.zone)
    if stacked and card.place:GetUnboundedStringWidth() > half then card.place:SetText(row.continent) end
    card.bosses.label:SetText(V.state.expanded[row.key] and "Collapse bosses" or "Show bosses")
    if not col then return end
    card.alt:SetText(col.name)
    card.alt:SetTextColor(AltStable.GetClassRGB(col.class))
    local icon = RealIcon()
    if icon then card.icon:SetTexture(icon) end
    card.icon:SetShown(icon ~= nil)
    local r = R.Row(row, col.v)
    if r.access == "locked" then
        card.count:SetText(DASH)
    elseif r.unknown > 0 then
        card.count:SetText(r.left > 0 and ("%d+ / %d Reals left"):format(r.left, r.max) or ("? / %d Reals left"):format(r.max))
    else
        card.count:SetText(("%d / %d Reals left"):format(r.left, r.max))
    end
    card.track:SetWidth(bar)
    card.fill:SetWidth(math.max(1, bar * r.left / r.max))
    card.fill:SetShown(r.left > 0)
    -- The cells' colours.
    local tint = r.left == r.max and GREEN or AMBER
    card.fill:SetColorTexture(tint[1], tint[2], tint[3], 0.9)
    local unknown = r.access ~= "locked" and r.unknown or 0
    card.unknown:SetWidth(math.max(1, bar * unknown / r.max))
    card.unknown:SetShown(unknown > 0)
    card.left:SetText(V.Remaining(row, col))
end

-- The room under the frozen lines, as the panel really got it (#703). A panel
-- not laid out yet has no limit.
local function Room(panel, rowTop, legendH)
    local pw, ph = panel:GetWidth() or 0, panel:GetHeight() or 0
    local w = (pw > NAME_COL_W + COL_W + PAD_X) and (pw - PAD_X - 12) or math.huge
    local under = STATS_H + legendH + 4
    local h = (ph > rowTop + under + BOSS_H) and (ph - rowTop - under) or math.huge
    return w, h
end

-- The legend on one line, or on two where the panel is too narrow for it.
-- Returns the height it needs.
local function DrawLegend(panel, locked)
    local parts = {}
    for i, t in ipairs(LEGEND) do parts[i] = t end
    if locked then parts[#parts + 1] = LEGEND_LOCKED end
    legend:SetText(table.concat(parts, "     "))
    local pw = panel:GetWidth() or 0
    if pw <= 0 or (legend:GetUnboundedStringWidth() or 0) <= pw - PAD_X - 20 then return LEGEND_H end
    legend:SetText(table.concat(parts, "     ", 1, 2) .. "\n" .. table.concat(parts, "     ", 3))
    return LEGEND_H + 13
end

-- Whether the panel has the room for a preview and still a few dungeons.
local function PreviewFits(panel)
    local pw, ph = panel:GetWidth() or 0, panel:GetHeight() or 0
    local _, _, rowTop = Tops(PREVIEW_H)
    return (pw <= 0 or pw - PAD_X - 12 >= PREVIEW_MIN_W) and (ph <= 0 or ph >= rowTop + STATS_H + LEGEND_H + 4 + 4 * ROW_H)
end

-- What each row says; Flow puts them in their places.
local function DrawRows(display, cols, col, row, nameW, bodyW, viewH, gridW)
    local st, C, nCols = V.state, AltStable.C, #cols
    for j, d in ipairs(display) do
        local r, h = GetRow(j), d.boss and BOSS_H or ROW_H
        local picked = not d.boss and d.row == row
        local scene = not d.boss and SI.LoadTexture(r.art, ArtPath(d.row)) and true or false
        if scene then SI.fitBand(r.art, nameW, h - ROW_GAP) end
        r.art:SetShown(scene)
        r.shade:SetShown(scene)
        r.pick:SetColorTexture(unpack(C.ACCENT))
        r.pick:SetShown(picked)
        if picked then r.band:SetColorTexture(C.ACCENT[1], C.ACCENT[2], C.ACCENT[3], 0.16)
        elseif d.boss then
            local cr, cg, cb, ca = AltStable.SkinCardColor()
            r.band:SetColorTexture(cr * 0.7, cg * 0.7, cb * 0.7, ca)
        else r.band:SetColorTexture(AltStable.SkinCardColor()) end
        r.band:Show()
        r.label:ClearAllPoints()
        r.label:SetPoint("LEFT", r, "LEFT", d.boss and 26 or 10, 0)
        r.label:SetWidth(nameW - (d.boss and 30 or 40))
        r.label:SetFontObject(d.boss and "GameFontHighlightSmall" or "GameFontNormal")
        r.label:SetText((d.boss or d.row).name)
        r.label:SetTextColor(unpack(d.boss and C.TEXT_NORM or picked and C.ACCENT or C.TEXT_BRIGHT))
        r.mark:SetShown(not d.boss)
        r.mark.bg:SetColorTexture(AltStable.SkinWellColor())
        r.mark.h:SetColorTexture(unpack(C.ACCENT))
        r.mark.v:SetColorTexture(unpack(C.ACCENT))
        r.mark.v:SetShown(not st.expanded[d.row.key])
        W.ShowBorder(r.mark.edges, true, 0.55)
        for _, t in ipairs({ r.guide, r.tick }) do
            t:SetColorTexture(C.TEXT_DIM[1], C.TEXT_DIM[2], C.TEXT_DIM[3], 0.45)
            t:SetShown(d.boss ~= nil)
        end
        r.row = not d.boss and d.row or nil
        r.boss = d.boss ~= nil
        r.hl:SetShown(r.boss and hovered == j)     -- another row's now, or still its own
        r:Show()
        AltStable.RefreshHover(r, RowTip, r.row)

        for i, c in ipairs(cols) do
            local cell = GetCell(j, i)
            local text, tint
            if d.boss then text, tint = V.BossText(R.Boss(d.row, d.boss, c.v), d.boss.reals)
            else text, tint = V.RowText(R.Row(d.row, c.v)) end
            cell.text:SetText(text)
            cell.text:SetTextColor(tint[1], tint[2], tint[3])
            cell.info = { col = c, row = d.row, boss = d.boss }
            W.ShowBorder(cell.edges, picked and c == col)
            cell:Show()
            AltStable.RefreshHover(cell, CellTip, cell.info)
        end
        for i = nCols + 1, #(pool.cells[j] or {}) do pool.cells[j][i].info = nil; pool.cells[j][i]:Hide() end
    end
    for j = #display + 1, #pool.rows do
        pool.rows[j].row, pool.rows[j].boss = nil, nil
        pool.rows[j].hl:Hide()
        pool.rows[j].band:Hide(); pool.rows[j]:Hide()
        for _, cell in ipairs(pool.cells[j] or {}) do cell.info = nil; cell:Hide() end
    end
    for i = 1, math.max(nCols, #pool.vlines) do
        local t = pool.vlines[i]
        if not t then
            t = colChild:CreateTexture(nil, "ARTWORK")
            t:SetColorTexture(0, 0, 0, 0.40)
            t:SetWidth(1)
            pool.vlines[i] = t
        end
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", colChild, "TOPLEFT", (i - 1) * colW, 0)
        t:SetShown(i <= nCols and #display > 0)
    end
    flow = { display = display, nameW = nameW, bodyW = bodyW, nCols = nCols, viewH = viewH, gridW = gridW }
end

function V.Refresh()
    if not view then Build() end
    local left = R.UntilReset()
    dayEnds = left and GetServerTime() + left or nil
    view:Show()
    Tick()

    local panel, st, C = SI.Panel(), V.state, AltStable.C
    local cols, eligible = V.Columns()
    local col, row, rows = Settle(cols)
    local nCols = #cols
    for _, f in ipairs(V.FILTERS) do if f.id == st.filter then filterBtn.label:SetText(f.text) end end

    -- The footer first: the window's width counts it.
    local statsBar, statsFS = SI.Footer()
    statsFS:SetText(col and V.FooterText(col) or "No characters to show")
    SI.SetFooter("Daily Reals", V.FooterRule(col, eligible, nCols))
    statsBar:Show()
    SI.ScheduleExpiryRefresh()       -- a dungeon run leaving the count

    local display, contentH = {}, 0
    for _, r in ipairs(rows) do
        display[#display + 1] = { row = r }
        contentH = contentH + ROW_H
        if st.expanded[r.key] or fold and fold.key == r.key then
            for _, b in ipairs(r.bosses) do display[#display + 1] = { row = r, boss = b } end
            contentH = contentH + #r.bosses * BOSS_H
        end
    end
    -- Nothing to list, or nobody to list it for: say so where it would be.
    local empty
    if nCols == 0 then empty = ("No character at level %d or above yet."):format(MIN_LEVEL)
    elseif #rows == 0 then
        empty = st.filter == "left" and (col.name .. " has no dungeon known to have Reals left today.")
             or col.name .. " has no dungeon partly done today."
    end
    emptyFS:SetText(empty or "")
    emptyFS:SetShown(empty ~= nil)
    if #rows == 0 then contentH = ROW_H end
    local locked
    for _, c in ipairs(cols) do
        for _, r in ipairs(rows) do if R.Access(r, c.v) == "locked" then locked = true end end
    end
    local legendH = DrawLegend(panel, locked)

    -- Ask for the room it all wants, then lay out in what it got.
    local emptyW = nCols == 0 and ((emptyFS:GetStringWidth() or 0) + 20) or 0
    local wantCols = math.min(nCols, MAX_VIEW_COLS)
    local bodyH = contentH
    -- One height, for the preview and every dungeon closed: bosses opening, a
    -- filter or the preview hidden never move the window, the rows scroll
    -- instead. The window it got may be too small for the preview.
    local wanted = not V.PreviewHidden()
    local _, _, askTop = Tops(PREVIEW_H)
    SI.SizeWindow(math.max(NAME_COL_W + math.max(wantCols * COL_W, emptyW), MIN_W),
                  askTop - (PAD_Y + TITLE_H + HEADER_H) + #R.ROWS * ROW_H + legendH + (nCols > wantCols and HBAR_H + 4 or 0))
    local fits = PreviewFits(panel)
    local previewOn = wanted and fits
    local TOOL_TOP, HEAD_TOP, ROW_TOP = Tops(previewOn and PREVIEW_H or CARD_H)
    local roomW, roomH = Room(panel, ROW_TOP, legendH)
    local function Fit(reserve)
        local n = math.min(wantCols, math.max(1, math.floor((roomW - NAME_COL_W - reserve) / COL_W)))
        return n, nCols > n and HBAR_H + 4 or 0
    end
    local viewCols, hbarH = Fit(0)
    local vbarOn = bodyH + hbarH > roomH
    if vbarOn then viewCols, hbarH = Fit(VBAR_W) end
    -- What few alts leave of the width: first to the dungeons' column, then
    -- shared by the alts'. Past both limits the rows' bands alone go on.
    local barW = vbarOn and VBAR_W or 0
    local width = (roomW < math.huge and roomW
        or math.max(NAME_COL_W + math.max(viewCols * COL_W, emptyW), MIN_W) + barW) - barW
    local nameW = NAME_COL_W
    colW = COL_W
    if nCols > 0 then
        nameW = math.max(NAME_COL_W, math.min(NAME_MAX_W, width - viewCols * COL_W))
        colW = math.max(COL_W, math.min(COL_MAX_W, math.floor((width - nameW) / viewCols)))
    end
    local viewportW, fullW = viewCols * colW, nCols * colW
    local gridW = nameW + math.max(viewportW, emptyW)
    local bodyW = math.max(1, width)
    local bodyViewH = math.max(1, math.min(bodyH, roomH - hbarH))

    local cardW = bodyW + barW
    local sceneW = previewOn and math.min(PREVIEW_MAX_W, math.floor((cardW - PREVIEW_GAP) * 0.65)) or nil
    DrawPreview(row, sceneW)
    DrawCard(col, row, sceneW and sceneW + PREVIEW_GAP or 0, cardW - (sceneW and sceneW + PREVIEW_GAP or 0), previewOn)
    filterBtn:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, -TOOL_TOP)
    hideBtn:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X + cardW - HIDE_BTN_W, -TOOL_TOP)
    -- Always there to bring it back: the click asks for the window it needs.
    hideBtn:SetShown((fits or not wanted) and cardW >= 176 + HIDE_BTN_W)
    DrawCollapse(rows, cardW)
    hideBtn.label:SetText(wanted and "Hide preview" or "Show preview")
    nameHdr:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X + 8, -(HEAD_TOP + 5))

    headerBG:ClearAllPoints()
    headerBG:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, -HEAD_TOP)
    headerBG:SetPoint("BOTTOMRIGHT", panel, "TOPLEFT", PAD_X + bodyW, -ROW_TOP)
    headerBG:SetColorTexture(AltStable.SkinCardHeaderColor())
    headerSep:ClearAllPoints()
    headerSep:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, -ROW_TOP)
    headerSep:SetPoint("TOPRIGHT", panel, "TOPLEFT", PAD_X + bodyW, -ROW_TOP)
    emptyFS:ClearAllPoints()
    if nCols == 0 then emptyFS:SetPoint("LEFT", panel, "TOPLEFT", PAD_X + nameW + 10, -(HEAD_TOP + HEADER_H / 2))
    else emptyFS:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X + 8, -(ROW_TOP + 9)) end

    hdrScroll:ClearAllPoints()
    hdrScroll:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X + nameW, -HEAD_TOP)
    hdrScroll:SetSize(math.max(viewportW, 1), HEADER_H)
    hdrChild:SetSize(math.max(fullW, 1), HEADER_H)
    local names = SI.headerNames(cols, math.floor(9 * colW / COL_W))
    for i, c in ipairs(cols) do
        local h = GetHead(i)
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", hdrChild, "TOPLEFT", (i - 1) * colW, 0)
        h:SetSize(colW, HEADER_H)
        h.text:SetText(names[i])
        h.text:SetTextColor(AltStable.GetClassRGB(c.class))
        h.line:SetColorTexture(unpack(C.ACCENT))
        h.line:SetShown(c == col)
        h.col = c
        h:Show()
        AltStable.RefreshHover(h, HeadTip, c)
    end
    for i = nCols + 1, #pool.heads do pool.heads[i].col = nil; pool.heads[i]:Hide() end

    body:ClearAllPoints()
    body:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, -ROW_TOP)
    body:SetSize(bodyW, bodyViewH)
    bodyChild:SetSize(math.max(gridW, bodyW), bodyH)
    colScroll:ClearAllPoints()
    colScroll:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", nameW, 0)
    colScroll:SetSize(math.max(viewportW, 1), contentH)
    colChild:SetSize(math.max(fullW, 1), contentH)

    DrawRows(display, cols, col, row, nameW, bodyW, bodyViewH, gridW)

    -- The scroll positions are kept as far as the new size allows.
    local maxH = math.max(0, fullW - viewportW)
    hbar:SetMinMaxValues(0, maxH)
    if hbar:GetValue() > maxH then hbar:SetValue(maxH) end
    SetSideways(hbar:GetValue())
    hbar:ClearAllPoints()
    hbar:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X + nameW, -(ROW_TOP + bodyViewH + 3))
    hbar:SetWidth(math.max(viewportW, 1))
    hbar:SetShown(maxH > 0)
    local maxV = math.max(0, bodyH - bodyViewH)
    vbar:SetMinMaxValues(0, maxV)
    ScrollTo(math.min(vbar:GetValue(), maxV))
    -- The thumb as long as the part in view.
    vbar.thumb:SetHeight(math.max(24, math.floor(bodyViewH * bodyViewH / math.max(bodyH, 1))))
    Flow()
    view:SetScript("OnUpdate", fold and FoldTick or nil)
    vbar:ClearAllPoints()
    vbar:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X + bodyW + 2, -ROW_TOP)
    vbar:SetHeight(bodyViewH)
    vbar:SetShown(maxV > 0)
end

-- A reading, a Real looted, a reset: drawn once, when the tab can show it.
R.OnChanged = function() SI.RequestRefresh() end

V._test = {
    View = function() return view end, Card = function() return card end, Pool = pool,
    HBar = function() return hbar end, VBar = function() return vbar end,
    Filter = function() return filterBtn end, Reset = function() return resetFS end,
    Preview = function() return preview end, HideButton = function() return hideBtn end,
    CollapseButton = function() return collapseBtn end,
    Legend = function() return legend end,
    Stick = function() return stick end,
    Empty = function() return emptyFS:IsShown() and emptyFS:GetText() or nil end,
    Body = function() return body end, HeaderScroll = function() return hdrScroll end,
}
