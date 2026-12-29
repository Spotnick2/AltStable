------------------------------------------------------------
-- Widgets.lua - what Instances' views share: text, borders, the drop button,
-- the thin scroll bar, a menu's entries (from Performance.lua, #771).
------------------------------------------------------------

local SI = AltStable and AltStable.RaidsPlugin
if not SI then return end

local W = { VBAR_W = 12 }
SI.Widgets = W
local HBAR_H, VBAR_W = SI.LAYOUT.HBAR_H, W.VBAR_W
local ARROW = "Interface\\ChatFrame\\ChatFrameExpandArrow"

function W.FS(parent, template, justify)
    local f = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
    f:SetJustifyH(justify or "LEFT")
    return f
end

-- Four 1px edges: the gold selection border (the cell keeps its colour).
function W.Border(frame, layer)
    local edges = {}
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local e = frame:CreateTexture(nil, layer or "OVERLAY")
        if side == "TOP" or side == "BOTTOM" then
            e:SetHeight(1)
            e:SetPoint(side .. "LEFT", frame, side .. "LEFT", 0, 0)
            e:SetPoint(side .. "RIGHT", frame, side .. "RIGHT", 0, 0)
        else
            e:SetWidth(1)
            e:SetPoint("TOP" .. side, frame, "TOP" .. side, 0, 0)
            e:SetPoint("BOTTOM" .. side, frame, "BOTTOM" .. side, 0, 0)
        end
        edges[#edges + 1] = e
    end
    return edges
end

function W.ShowBorder(edges, on, alpha)
    local a = AltStable.C.ACCENT
    for _, e in ipairs(edges) do
        e:SetColorTexture(a[1], a[2], a[3], alpha or 0.85)
        if on then e:Show() else e:Hide() end
    end
end

-- The menus' buttons: a dark well, a thin accent edge, the choice and an arrow.
function W.DropButton(parent, w, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, 20)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.edges = W.Border(b, "BORDER")
    b.label = W.FS(b, "GameFontHighlightSmall")
    b.label:SetPoint("LEFT", b, "LEFT", 8, 0)
    b.label:SetPoint("RIGHT", b, "RIGHT", -20, 0)
    b.arrow = b:CreateTexture(nil, "OVERLAY")
    b.arrow:SetSize(12, 12)
    b.arrow:SetTexture(ARROW)
    if b.arrow.SetRotation then b.arrow:SetRotation(-math.pi / 2) end
    b.arrow:SetPoint("RIGHT", b, "RIGHT", -6, 0)
    function b.Paint(self, hover)
        local r, g, bl, a = 0.03, 0.03, 0.04, 1
        if AltStable.SkinWellColor then r, g, bl, a = AltStable.SkinWellColor() end
        if hover then r, g, bl = r + 0.08, g + 0.08, bl + 0.08 end
        self.bg:SetColorTexture(r, g, bl, a)
        local ac = AltStable.C.ACCENT
        for _, e in ipairs(self.edges) do e:SetColorTexture(ac[1], ac[2], ac[3], 0.55) end
        self.arrow:SetVertexColor(ac[1], ac[2], ac[3], 1)
        local t = AltStable.C.TEXT_NORM
        self.label:SetTextColor(t[1], t[2], t[3])
    end
    b:SetScript("OnEnter", function(self) self:Paint(true) end)
    b:SetScript("OnLeave", function(self) self:Paint(false) end)
    b:SetScript("OnClick", onClick)
    b:Paint(false)
    return b
end

-- A thin bar: the thumb in the accent colour on a dark track.
function W.ScrollBar(parent, orientation, length)
    local bar = CreateFrame("Slider", nil, parent)
    bar:SetOrientation(orientation)
    if orientation == "HORIZONTAL" then bar:SetHeight(HBAR_H) else bar:SetWidth(VBAR_W - 2) end
    bar:SetValueStep(1)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints(bar)
    track:SetColorTexture(0, 0, 0, 0.40)
    bar.thumb = bar:CreateTexture(nil, "OVERLAY")
    if orientation == "HORIZONTAL" then bar.thumb:SetSize(length, HBAR_H)
    else bar.thumb:SetSize(VBAR_W - 2, length) end
    -- Painted before the slider takes it, and the slider given a value: a bar
    -- never scrolled showed its track without a thumb (in game, 2026-12-29).
    -- Muted at rest, the full accent under the mouse or while dragged.
    function bar.Paint(self)
        local a = AltStable.C.ACCENT
        self.thumb:SetColorTexture(a[1], a[2], a[3], (self.over or self.held) and 1 or 0.5)
    end
    bar:Paint()
    bar:SetThumbTexture(bar.thumb)
    bar:SetMinMaxValues(0, 0)
    bar:SetValue(0)
    for script, set in pairs({
        OnEnter = function(b) b.over = true end, OnLeave = function(b) b.over = nil end,
        OnMouseDown = function(b) b.held = true end, OnMouseUp = function(b) b.held = nil end,
        OnHide = function(b) b.over, b.held = nil, nil end,
    }) do
        bar:SetScript(script, function(self) set(self); self:Paint() end)
    end
    bar:Hide()
    return bar
end

local CHECK_ON  = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:255:255:255|t "
local CHECK_OFF = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:60:60:60|t "

-- The entries of a menu, the current choice checked.
function W.MenuEntries(list, current, icons)
    local out = {}
    for _, c in ipairs(list) do
        local icon = icons and icons[c.id] and (icons[c.id] .. " ") or ""
        out[#out + 1] = { id = c.id, text = ((c.id == current) and CHECK_ON or CHECK_OFF) .. icon .. c.text }
    end
    return out
end

-- The drop button without its arrow: a plain word to click.
function W.TextButton(parent, w, onClick)
    local b = W.DropButton(parent, w, onClick)
    b.arrow:Hide()
    b.label:ClearAllPoints()
    b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
    return b
end

-- "2h ago".
function W.Ago(ts, now)
    if not ts then return nil end
    local d = math.max(0, (now or time()) - ts)
    if d < 60 then return "just now" end
    if d < 3600 then return math.floor(d / 60) .. "m ago" end
    if d < 86400 then return math.floor(d / 3600) .. "h ago" end
    return math.floor(d / 86400) .. "d ago"
end
