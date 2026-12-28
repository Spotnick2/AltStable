------------------------------------------------------------
-- Broker.lua - AltStable on Titan Panel and other LibDataBroker displays (#466)
--
-- One LibDataBroker-1.1 "data source" named "AltStable": its text is the gold
-- on all your characters, the sheet footer's figure (CharacterTotals: hidden
-- characters left out, unreadable money counted apart, never as 0); its
-- tooltip is the bag money's gold tooltip (GoldTooltip.lua, the same lines);
-- left-click opens or closes the sheet, right-click opens Options, as the
-- minimap button does. Titan users can hide that button in Options.
--
-- A data source rather than a launcher, so a bar shows the gold as well as
-- the icon, as GlassPanel's [AltStable] block does. A display that lists
-- launchers only may leave it out; one object is enough.
--
-- Repainted on the public "CharactersChanged" notification (PublicAPI.lua):
-- it already covers every change to the characters - RefreshSheet from some
-- twenty places, the login scan, TouchCharacter - once a frame. Only the
-- signal comes from there; the number is CharacterTotals', AltStable's own.
--
-- The display owns the tooltip it hands OnTooltipShow (owner, anchor, Show),
-- so this only adds lines to it.
--
-- The same clicks and tooltip are AltStable's entry in the minimap's AddOn
-- Compartment (#510), for players who hide the minimap button and run no
-- broker display. The TOC names three globals (AddonCompartmentFunc,
-- ...OnEnter, ...OnLeave): Blizzard's compartment calls them by name from
-- _G, so they can't live on the AltStable table. They work whether or not
-- the data object exists.
------------------------------------------------------------

AltStable = AltStable or {}

local NAME = "AltStable"
local ICON = 8197123   -- the TOC's IconTexture, as GlassPanel's block shows

local HINT = { 0.3, 1, 0.3 }

-- The footer's total as text: "?" when no counted character's gold can be
-- read (unknown, never 0), the coins plus " ?" when only some can. With the
-- gold scope on (#600, Core.lua), this ruleset's characters only.
local function GoldText()
    local t = AltStable.CharacterTotals(AltStable.GoldFilter and AltStable.GoldFilter() or nil)
    -- The scope's characters all hidden, others there (#615 review): 0 here.
    if t.characters == 0 and (t.others or 0) > 0 then return AltStable.FormatMoney(0) end
    if t.characters - t.unknown <= 0 then return "?" end
    local text = AltStable.FormatMoney(t.money + (t.mail or 0))
    if t.unknown > 0 then text = text .. " ?" end
    return text
end

local function OnClick(_, button)
    if button == "RightButton" then
        if AltStable.OpenConfig then AltStable.OpenConfig() end
    elseif button == "LeftButton" then
        if AltStable.ShowSheet then AltStable.ShowSheet() end
    end
end

-- Rested XP (#766), when Options turns it on: a line per character below the
-- level cap, the most rested first, with the sheet's own percentage. Hidden
-- characters are left out, as from the gold; the gold's ruleset scope doesn't
-- apply, since it is about gold only.
local function AddRested(tt)
    if not (AltStableConfig and AltStableConfig.brokerRested == true) then return end
    local cap, rows = AltStable.API.LevelCap(), {}
    for _, c in pairs(type(AltStableDB) == "table" and AltStableDB or {}) do
        if type(c) == "table" and c.name and (tonumber(c.level) or cap) < cap
           and not AltStable.IsCharacterLeftOut(c.guid) then
            rows[#rows + 1] = { char = c, percent = (AltStable.ComputeLiveRestedPercent(c)) }
        end
    end
    if #rows == 0 then return end
    table.sort(rows, function(a, b)
        if a.percent ~= b.percent then return a.percent > b.percent end
        return a.char.name < b.char.name
    end)
    tt:AddLine(" ")
    tt:AddLine("Rested XP", 1, .82, 0)
    for _, r in ipairs(rows) do
        local c = r.char
        local cc = (c.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class]) or { r = .9, g = .9, b = .9 }
        tt:AddDoubleLine(AltStable.TooltipClassIcon(c.class) .. c.name .. " |cff888888" .. c.level .. "|r",
            AltStable.RestedText(c, r.percent), cc.r, cc.g, cc.b, 1, 1, 1)
    end
end

local function OnTooltipShow(tt)
    if not tt then return end
    -- The live sync's safety net (#603), as the bags' gold tooltip does.
    if AltStable.LivePullIfStale then AltStable.LivePullIfStale() end
    tt:AddLine("AltStable")
    local totals, rows = AltStable.GoldTooltipRows()
    if AltStable.GoldTooltipHasLines(totals, rows) then
        AltStable.AddGoldTooltipLines(tt, totals, rows)
    else
        tt:AddLine("No visible characters yet.", .55, .55, .55, true)
    end
    AddRested(tt)
    tt:AddLine(" ")
    tt:AddLine("Left-click: open or close AltStable", HINT[1], HINT[2], HINT[3])
    tt:AddLine("Right-click: options", HINT[1], HINT[2], HINT[3])
end

-- The AddOn Compartment (Blizzard_Minimap, AddonCompartment.lua): a click
-- calls the function with (addonName, mouseButton), a hover with
-- (addonName, menuButton). Here we own GameTooltip, as the minimap button does.
function AltStable_OnAddonCompartmentClick(_, button)
    OnClick(nil, button)
end

function AltStable_OnAddonCompartmentEnter(_, menuButton)
    GameTooltip:SetOwner(menuButton, "ANCHOR_LEFT")
    OnTooltipShow(GameTooltip)
    GameTooltip:Show()
    -- Ours, so Shift switches its gold chart (#507).
    if AltStable.NoteGoldTooltip then
        AltStable.NoteGoldTooltip(menuButton, function() AltStable_OnAddonCompartmentEnter(nil, menuButton) end)
    end
end

function AltStable_OnAddonCompartmentLeave()
    GameTooltip:Hide()
end

-- No library (it is bundled, so only a broken install), or another addon
-- already took the name (NewDataObject answers nil): no broker, nothing else
-- breaks.
local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
local obj = LDB and LDB:NewDataObject(NAME, {
    type = "data source",
    label = NAME,
    icon = ICON,
    -- The spec wants a string from the start; the real one comes at login,
    -- when the saved characters are loaded.
    text = "?",
    OnClick = OnClick,
    OnTooltipShow = OnTooltipShow,
})

-- LibDataBroker ignores an unchanged value, so assigning every time is cheap.
local function Update()
    if obj then obj.text = GoldText() end
end

if obj then
    AltStable.RegisterCallback("CharactersChanged", Update)

    -- The saved characters first, at login; the login scan's own
    -- CharactersChanged repaints with this character's current gold. An addon
    -- manager that loads AltStable into a running session (PLAYER_LOGIN long
    -- gone): at our own ADDON_LOADED, once the saved characters are in (Codex
    -- on #482). At a normal login IsLoggedIn() is still false there.
    local login = CreateFrame("Frame")
    login:RegisterEvent("PLAYER_LOGIN")
    login:RegisterEvent("ADDON_LOADED")
    login:SetScript("OnEvent", function(self, event, addon)
        if event == "ADDON_LOADED" and (addon ~= "AltStable" or not (IsLoggedIn and IsLoggedIn())) then
            return
        end
        self:UnregisterAllEvents()
        Update()
    end)
end

AltStable._test = AltStable._test or {}
AltStable._test.broker = { object = obj, update = Update, goldText = GoldText }
