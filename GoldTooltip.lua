------------------------------------------------------------
-- GoldTooltip.lua - every character's gold on the bags' money (#305)
--
-- Hovering the gold in Blizzard's bag window shows the total across your
-- characters and how much each one holds, richest first. The sheet's footer
-- already shows the total; this puts it where you see your gold in game.
--
-- The numbers are the footer's: AltStable.CharacterTotals (Core.lua) is the one
-- piece of arithmetic behind the footer, the public GetTotals() and this. So a
-- hidden character is left out here too, and a character whose money is
-- unreadable (secret, see Compat.lua) is listed with "?" and the total says it
-- is partial instead of counting it as zero.
--
-- Where: the coin buttons of ContainerFrame1.MoneyFrame (the backpack) and
-- ContainerFrameCombinedBags.MoneyFrame (combined bags), both
-- ContainerMoneyFrameTemplate (wow-ui-source 70862,
-- Blizzard_UIPanels_Game/Mainline/ContainerFrame.xml). The frame itself takes
-- no mouse; its Gold/Silver/Copper buttons do (MoneyFrameButtonTemplate), and
-- their own OnEnter shows nothing for a bag (no showTooltip). HookScript is a
-- post-hook: Blizzard's click to pick up money still works.
--
-- A bag addon that replaces the bags (Bagnon, Baganator) never shows these
-- frames, and has its own gold tooltip.
------------------------------------------------------------

-- Inline class-icon texture escape for a tooltip line (empty if unknown), as
-- the Warband tab's item counts draw it.
function AltStable.TooltipClassIcon(class)
    local t = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
    if not t then return "" end
    return string.format(
        "|TInterface\\TargetingFrame\\UI-Classes-Circles:14:14:0:0:256:256:%d:%d:%d:%d|t ",
        math.floor(t[1] * 256), math.floor(t[2] * 256),
        math.floor(t[3] * 256), math.floor(t[4] * 256))
end

local ClassIconMarkup = AltStable.TooltipClassIcon
local MAIL_ICON = "|TInterface\\Icons\\INV_Letter_15:14:14:0:0|t "

local function Money(copper)
    if AltStable.FormatMoney then return AltStable.FormatMoney(copper) end
    return tostring(copper)
end

-- The totals (CharacterTotals) and one row per character the totals count:
-- { name, class, money } with money nil when unreadable. Richest first; the
-- unreadable last; ties by name. With the gold scope on (#600, Core.lua), the
-- scope's characters only; the others are counted apart in the totals
-- (`others`, `othersMoney`, `othersUnknown`) and `totals.scope` names it.
function AltStable.GoldTooltipRows()
    local Plain = AltStable.API.PlainNumber
    local filter = AltStable.GoldFilter and AltStable.GoldFilter() or nil
    local rows = {}
    for _, c in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do
        if type(c) == "table" and c.name
           and not (AltStable.IsCharacterLeftOut and AltStable.IsCharacterLeftOut(c.guid))
           and (filter == nil or filter(c)) then
            rows[#rows + 1] = { name = c.name, class = c.class, money = Plain(c.money) }
        end
    end
    table.sort(rows, function(a, b)
        if (a.money == nil) ~= (b.money == nil) then return b.money == nil end
        if a.money ~= b.money then return a.money > b.money end
        return a.name < b.name
    end)
    local totals = AltStable.CharacterTotals(filter)
    totals.scope = filter and AltStable.GoldScope() or nil
    return totals, rows
end

-- Whether GoldTooltipRows() gave anything to show: a row, or the gold scope's
-- other-rulesets line (#600; Codex review of #615: with this ruleset's
-- characters all hidden, the others' gold is still there).
function AltStable.GoldTooltipHasLines(totals, rows)
    return #rows > 0 or ((totals and totals.others) or 0) > 0
end

local function Plural(n, one, many)
    return n .. " " .. (n == 1 and one or many)
end

-- The lines, into whichever tooltip is given: the bag money's (ShowGoldTooltip
-- below, which owns and shows GameTooltip) and the broker's (Broker.lua, whose
-- display owns and shows its own). One renderer, so the two cannot disagree.
-- totals and rows are GoldTooltipRows()'s, with at least one row.
--
-- The total is "?" when no counted character's gold can be read: unknown,
-- never 0 (#466). A real zero still reads as one.
-- A change in copper, signed and coloured: gains green, losses red, none grey.
local function Change(tt, label, copper)
    if copper > 0 then
        tt:AddDoubleLine(label, "+" .. Money(copper), .8, .8, .8, .35, 1, .35)
    elseif copper < 0 then
        tt:AddDoubleLine(label, "\226\136\146" .. Money(-copper), .8, .8, .8, 1, .35, .35)   -- U+2212
    else
        tt:AddDoubleLine(label, "0", .8, .8, .8, .55, .55, .55)
    end
end

------------------------------------------------------------
-- The chart (#507, part 2): the total at the close of each day, the last 30
-- days; with Shift held, the last year, a point a week. A line, not bars: the
-- point is how the total moves, and bars would have to start at zero, where a
-- move of a few percent doesn't show. Its lowest and highest totals are
-- printed under it, so the scale is never a guess.
--
-- Drawn in a frame the tooltip makes room for (GameTooltip_InsertFrame,
-- Blizzard_SharedXML/SharedTooltipTemplates.lua: blank lines, then the frame
-- on them; GameTooltip hides it when it is cleared). A tooltip without that
-- (a display's own, not GameTooltip's kind) gets the caption without the line.
------------------------------------------------------------
local CHART_W, CHART_H, CHART_PAD = 200, 44, 3
local DAYS, WEEKS = 30, 53
local charts = setmetatable({}, { __mode = "k" })   -- [tooltip] = its chart frame

local function ShiftHeld()
    local f = rawget(_G, "IsShiftKeyDown")
    return type(f) == "function" and f() and true or false
end

-- The x and y of each known day in a w x h box, oldest at the left: a day
-- with no total yet leaves its place empty, so the line starts where the
-- history does. A flat series sits in the middle. Kept apart for the tests.
function AltStable.GoldChartPoints(series, w, h, pad)
    local out = {}
    if not series or series.known < 2 then return out end
    local span = series.high - series.low
    for i = 1, series.count do
        local v = series.values[i]
        if v then
            local x = (series.count > 1) and ((i - 1) / (series.count - 1) * w) or 0
            local y = (span > 0) and (pad + (v - series.low) / span * (h - 2 * pad)) or (h / 2)
            out[#out + 1] = { x, y }
        end
    end
    return out
end

local function ChartFrame(tt)
    local f = charts[tt]
    if f then return f end
    f = CreateFrame("Frame", nil, tt)
    f:SetSize(CHART_W, CHART_H)
    -- The floor: recessive, a reference for the line, not a zero.
    f.floor = f:CreateTexture(nil, "BACKGROUND")
    f.floor:SetColorTexture(1, 1, 1, .12)
    f.floor:SetHeight(1)
    f.floor:SetPoint("BOTTOMLEFT", 0, 0)
    f.floor:SetPoint("BOTTOMRIGHT", 0, 0)
    f.dot = f:CreateTexture(nil, "OVERLAY")   -- today
    f.dot:SetColorTexture(1, .82, 0, 1)
    f.dot:SetSize(5, 5)
    f.lines = {}
    -- Its size never changes, so it answers it itself. Blizzard's insert reads
    -- the frame's height before it adds its rows and its width after it has
    -- anchored it to the tooltip (71309), and the client gives both as secret
    -- while the frame's anchoring is secret (the shared GameTooltip, after a
    -- secret on its lines): arithmetic on them threw (#623), or, after the
    -- rows, left them blank (Codex review of #625). Only this frame, and only
    -- for Lua callers: the layout isn't changed by it.
    f.GetWidth = function() return CHART_W end
    f.GetHeight = function() return CHART_H end
    charts[tt] = f
    -- A tooltip that doesn't clear its inserted frames: hidden when cleared.
    if tt.HasScript and tt:HasScript("OnTooltipCleared") and tt.HookScript then
        tt:HookScript("OnTooltipCleared", function() f:Hide() end)
    end
    return f
end

-- Whether the tooltip's values GameTooltip_InsertFrame reads are plain
-- (71309: its line spacing, its line 2's height, its minimum width; the
-- frame's own size it answers itself, ChartFrame). Read here first, since the
-- insert adds its blank rows before it reads the widths: one secret there
-- would leave the rows with no chart on them (Codex review of #624).
local function InsertReadable(tt)
    local secret = AltStable.API.IsSecretValue
    local function plain(obj, method)
        if not (obj and obj[method]) then return true end   -- not read, or read as nil
        local ok, v = pcall(obj[method], obj)
        return ok and not secret(v)
    end
    -- No line 2 (GameTooltip's template always has one): the insert throws
    -- on it before any row, which its pcall catches.
    local okLine, line2 = pcall(tt.GetLeftLine, tt, 2)
    if not okLine then return false end
    return plain(tt, "GetCustomLineSpacing") and plain(line2, "GetLineHeight")
        and plain(tt, "GetMinimumWidth")
end

-- Draws the series in the tooltip's chart frame; false when it can't (no
-- Line objects, no room-making). Its frame is then hidden.
local function DrawChart(tt, series)
    local insert = rawget(_G, "GameTooltip_InsertFrame")
    if type(insert) ~= "function" or not tt.GetLeftLine then return false end
    local f = ChartFrame(tt)
    if not f.CreateLine then f:Hide(); return false end
    local pts = AltStable.GoldChartPoints(series, CHART_W, CHART_H, CHART_PAD)
    for i = 2, #pts do
        local l = f.lines[i - 1]
        if not l then
            l = f:CreateLine(nil, "ARTWORK")
            l:SetThickness(2)
            l:SetColorTexture(1, .82, 0, 1)
            f.lines[i - 1] = l
        end
        l:SetStartPoint("BOTTOMLEFT", f, pts[i - 1][1], pts[i - 1][2])
        l:SetEndPoint("BOTTOMLEFT", f, pts[i][1], pts[i][2])
        l:Show()
    end
    for i = #pts, #f.lines do f.lines[i]:Hide() end
    local last = pts[#pts]
    f.dot:ClearAllPoints()
    f.dot:SetPoint("CENTER", f, "BOTTOMLEFT", last[1], last[2])
    -- GameTooltip is shared. Since its last showing, the chart is still
    -- anchored to one of its lines, and a tooltip with a secret on that line
    -- since (a unit's name) makes the chart's anchoring secret, and so its
    -- size: Blizzard's insert did arithmetic on it and threw "attempt to
    -- perform arithmetic on a secret number value" (SharedTooltipTemplates.lua
    -- :208, a player on CurseForge, 2026-12-06). The frame answers its own
    -- size now (ChartFrame). If a tooltip value the insert reads isn't plain,
    -- or it fails anyway, no line: the caption still says the range.
    if not InsertReadable(tt) then f:Hide(); return false end
    if not pcall(insert, tt, f, 4) then f:Hide(); return false end
    return true
end

-- The chart and its caption, under the change lines. Nothing until two days
-- have a total. shift: the year view (Shift held when it is built).
function AltStable.AddGoldChart(tt, shift)
    local G = AltStable.GoldHistory
    if not G then return false end
    local series = shift and G.Series(WEEKS, 7) or G.Series(DAYS, 1)
    if series.known < 2 then return false end
    DrawChart(tt, series)
    -- To the copper: the line fills its height whatever the range, so a range
    -- under 1g would read "12g - 12g" in whole gold (Codex review of #602).
    tt:AddDoubleLine(shift and "Last year, by week" or "Last 30 days",
        Money(series.low) .. " \226\128\147 " .. Money(series.high), .55, .55, .55, .55, .55, .55)   -- U+2013
    -- A character whose gold can't be read now is in the chart at its last
    -- known gold (so it isn't a fake loss), but not in the total above it.
    local carried = G.Carried()
    if carried > 0 then
        tt:AddLine("The chart counts the last known gold of " .. Plural(carried, "character", "characters")
            .. " whose gold can't be read now.", .55, .55, .55, true)
    end
    if not shift then tt:AddLine("Shift: the last year", .45, .45, .45) end
    return true
end

function AltStable.AddGoldTooltipLines(tt, totals, rows)
    -- No character in the scope at all (only other rulesets', #615 review):
    -- nothing here, 0, not unknown.
    local total = (totals.characters == 0 or totals.characters - totals.unknown > 0)
        and Money(totals.money + (totals.mail or 0)) or "?"
    -- The scope's name as a player says it: "Gold on PvE characters" (#600).
    local scopeName = totals.scope and AltStable.RulesetName({ ruleset = totals.scope })
    tt:AddDoubleLine(scopeName and ("Gold on " .. scopeName .. " characters") or "Gold on all characters",
        total, 1, .82, 0, 1, 1, 1)
    -- How it moved (#507): GoldHistory.lua, nothing until it has a point, and
    -- nothing when Options turns it off.
    local ch = AltStable.GoldHistory and AltStable.GoldHistoryShown() and AltStable.GoldHistory.Changes()
    if ch then
        Change(tt, "This session", ch.session)
        Change(tt, "Today", ch.today)
        Change(tt, ch.weekLabel, ch.week)
        AltStable.AddGoldChart(tt, ShiftHeld())
    end
    tt:AddLine(" ")
    for _, r in ipairs(rows) do
        local cc = (r.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[r.class]) or { r = .9, g = .9, b = .9 }
        local left = ClassIconMarkup(r.class) .. r.name
        if r.money then
            tt:AddDoubleLine(left, Money(r.money), cc.r, cc.g, cc.b, 1, 1, 1)
        else
            tt:AddDoubleLine(left, "?", cc.r, cc.g, cc.b, .55, .55, .55)
        end
    end
    -- In the total above (#604), on nobody's own line: it isn't in their bags.
    if (totals.mail or 0) > 0 then
        tt:AddDoubleLine(MAIL_ICON .. "In the mail", Money(totals.mail), .8, .8, .8, 1, 1, 1)
    end
    -- The rest, in one line, so the scope never hides gold silently (#600).
    if (totals.others or 0) > 0 then
        local known = totals.others - (totals.othersUnknown or 0)
        local amount = (known > 0) and Money((totals.othersMoney or 0) + (totals.othersMail or 0)) or "?"
        if known > 0 and (totals.othersUnknown or 0) > 0 then amount = amount .. " ?" end
        tt:AddDoubleLine("Other rulesets (" .. Plural(totals.others, "character", "characters") .. ")",
            amount, .55, .55, .55, .55, .55, .55)
    end
    if totals.unknown > 0 then
        tt:AddLine(" ")
        tt:AddLine("The total leaves out " .. Plural(totals.unknown, "character", "characters")
            .. " whose gold can't be read (?).", .55, .55, .55, true)
    end
    if totals.hidden > 0 then
        if totals.unknown == 0 then tt:AddLine(" ") end
        tt:AddLine(Plural(totals.hidden, "hidden character", "hidden characters")
            .. " left out.", .55, .55, .55, true)
    end
end

-- The GameTooltip we built and for whom: Shift pressed or released while it
-- shows builds it again, so the chart switches between the month and the
-- year. Only ours: a data display that owns its tooltip reads Shift as it
-- builds it, at the hover.
local built = {}

-- Records that `owner` now has GameTooltip showing the gold, and how to build
-- it again (Broker.lua's compartment hover too).
function AltStable.NoteGoldTooltip(owner, rebuild)
    built.owner, built.rebuild = owner, rebuild
end

function AltStable.RefreshGoldTooltipForShift(key)
    if key ~= "LSHIFT" and key ~= "RSHIFT" then return false end
    local tt = GameTooltip
    if not (tt and built.owner and built.rebuild and tt:IsShown() and tt.GetOwner
            and tt:GetOwner() == built.owner) then
        return false
    end
    built.rebuild()
    return true
end

-- anchor: where the tooltip goes, ANCHOR_TOPRIGHT by default (the bags).
function AltStable.ShowGoldTooltip(owner, anchor)
    local tt = GameTooltip
    if not tt then return end
    local totals, rows = AltStable.GoldTooltipRows()
    -- Before SetOwner: hovering with nothing to show must leave GameTooltip to
    -- whoever has it (review of #466's plan). The gold scope's other rulesets
    -- are something to show too: this one's characters all hidden, theirs
    -- still have their line (Codex review of #615).
    if not AltStable.GoldTooltipHasLines(totals, rows) then return end
    -- The live sync's safety net (#603): an own account not heard from for a
    -- while is asked; the next hover shows its answer.
    if AltStable.LivePullIfStale then AltStable.LivePullIfStale() end
    if anchor then tt:SetOwner(owner, anchor) else tt:SetOwner(owner, "ANCHOR_TOPRIGHT", 20, 2) end
    AltStable.AddGoldTooltipLines(tt, totals, rows)
    tt:Show()
    AltStable.NoteGoldTooltip(owner, function() AltStable.ShowGoldTooltip(owner, anchor) end)
end

local function HookMoneyFrame(mf)
    if type(mf) ~= "table" or mf.altStableGoldTooltip then return false end
    local hooked = false
    for _, key in ipairs({ "GoldButton", "SilverButton", "CopperButton" }) do
        local b = mf[key]
        if type(b) == "table" and b.HookScript then
            b:HookScript("OnEnter", function(self) AltStable.ShowGoldTooltip(self) end)
            b:HookScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
            hooked = true
        end
    end
    mf.altStableGoldTooltip = hooked or nil
    return hooked
end

-- Hooks whichever bag money frames exist. Returns how many it hooked; calling
-- it again never hooks a frame twice.
function AltStable.InstallGoldTooltip()
    local n = 0
    local backpack = ContainerFrame1 and ContainerFrame1.MoneyFrame
    local combined = ContainerFrameCombinedBags and ContainerFrameCombinedBags.MoneyFrame
    if HookMoneyFrame(backpack) then n = n + 1 end
    if HookMoneyFrame(combined) then n = n + 1 end
    return n
end

-- At login: Blizzard's bag frames exist by then whatever the load order.
local loginFrame = CreateFrame("Frame")
loginFrame:RegisterEvent("PLAYER_LOGIN")
loginFrame:RegisterEvent("MODIFIER_STATE_CHANGED")
loginFrame:SetScript("OnEvent", function(self, event, key)
    if event == "MODIFIER_STATE_CHANGED" then
        AltStable.RefreshGoldTooltipForShift(key)
        return
    end
    self:UnregisterEvent("PLAYER_LOGIN")
    AltStable.InstallGoldTooltip()
end)
