------------------------------------------------------------
-- test_broker.lua - AltStable as a LibDataBroker data source (#466)
--
-- Pinned, against the REAL CallbackHandler-1.0 and LibDataBroker-1.1 files
-- bundled under Libs/: one "data source" named AltStable; its text is the
-- sheet footer's gold (hidden left out, unreadable never counted as 0), "?"
-- before login and when nothing is readable; it follows a refresh and a coin
-- looted on the next frame, as LibDataBroker's change event shows a display;
-- the clicks are the minimap button's; the tooltip is written into the one the
-- display hands over, never owned or shown here; a taken name or a missing
-- library leaves no broker and no error.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. (detail and ("  -- " .. detail) or "")) end
end
local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
dofile("Theme.lua")
dofile("RowRenderer.lua")   -- the rested XP (#766)
AltStable.FormatMoney = function(c) return "m" .. tostring(c) end

-- The sheet, reduced: PublicAPI.lua wraps RefreshSheet and ScanCharacter at
-- load, so they exist first, as in the TOC.
local toggles, configs = 0, 0
AltStable.RefreshSheet = function() end
AltStable.ScanCharacter = function() end
AltStable.ShowSheet = function() toggles = toggles + 1 end
AltStable.OpenConfig = function() configs = configs + 1 end

-- The TOC's order: the libraries, then GoldTooltip, PublicAPI, Broker.
dofile("Libs/LibStub/LibStub.lua")
dofile("Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua")
dofile("Libs/LibDataBroker-1.1/LibDataBroker-1.1.lua")
dofile("GoldTooltip.lua")
dofile("PublicAPI.lua")
dofile("Broker.lua")

local LDB = LibStub("LibDataBroker-1.1")
local obj = LDB:GetDataObjectByName("AltStable")

-- What a display hears: LibDataBroker's own change event for the text.
local heard = {}
local display = {}
LDB.RegisterCallback(display, "LibDataBroker_AttributeChanged_AltStable_text",
    function(_, _, _, value) heard[#heard + 1] = value end)

------------------------------------------------------------
-- The object
------------------------------------------------------------

check("a data object named AltStable exists", obj ~= nil)
eq("  it is the one Broker.lua made", obj, AltStable._test.broker.object)
eq("  a data source", obj.type, "data source")
eq("  labelled AltStable", obj.label, "AltStable")
eq("  with the TOC's icon", obj.icon, 8197123)
eq("  and a text from the start", obj.text, "?")

------------------------------------------------------------
-- The text
------------------------------------------------------------

-- Gold in the mail counts (#604), as in the footer.
do
    local db = AltStableDB
    AltStableDB = { m = { guid = "m", name = "Mia", class = "MAGE", money = 1000 } }
    AltStable.MailGold = { All = function() return { m = 234 } end }
    AltStable._test.broker.update()
    eq("the text has the gold in the mail", obj.text, "m1234")
    AltStable.MailGold = nil
    AltStableDB = db
    AltStable._test.broker.update()
    heard = {}
end

local ME = UnitGUID("player")
AltStableConfig.hiddenCharacters = {}
AltStableDB = {
    [ME] = { guid = ME, name = "Me",   class = "PRIEST", money = 1000 },
    b    = { guid = "b", name = "Rich", class = "MAGE",   money = 500000 },
    c    = { guid = "c", name = "Gone", class = "ROGUE",  money = 777 },
}
AltStableConfig.hiddenCharacters.c = true

eq("before login it is still the placeholder", obj.text, "?")
WoW.fire("PLAYER_LOGIN")
eq("at login: the saved characters' gold, the hidden one left out", obj.text, "m501000")
eq("  the footer's own figure", obj.text, "m" .. AltStable.CharacterTotals().money)
eq("  and a display heard it", heard[#heard], "m501000")

-- A refresh (a sync landing, forgetting, ...): repainted on the next frame.
AltStableDB.b.money = 600000
AltStable.RefreshSheet()
eq("a refresh does not repaint in the same frame", obj.text, "m501000")
WoW.flushTimers()
eq("  but on the next one", obj.text, "m601000")
eq("  and a display heard it", heard[#heard], "m601000")

-- A coin looted: Core's PLAYER_MONEY writes the money and refreshes.
local realGetMoney = GetMoney
GetMoney = function() return 2500 end
WoW.fire("PLAYER_MONEY")
WoW.flushTimers()
GetMoney = realGetMoney
eq("a coin looted moves the text", obj.text, "m602500")

-- Nothing changed: LibDataBroker keeps quiet.
local before = #heard
AltStable._test.broker.update()
eq("an unchanged total fires no change", #heard, before)

-- Some gold unreadable (a secret value): the readable sum, marked partial.
AltStableDB.b.money = WoW.secret(5)
AltStable._test.broker.update()
eq("partly unreadable: the readable sum and a ?", obj.text, "m2500 ?")

-- Nothing readable: unknown, never 0.
AltStableDB[ME].money = nil
AltStable._test.broker.update()
eq("nothing readable is ?", obj.text, "?")

-- A real zero reads as one.
AltStableDB = { [ME] = { guid = ME, name = "Me", class = "PRIEST", money = 0 } }
AltStable._test.broker.update()
eq("a known zero is 0, not ?", obj.text, "m0")

-- Everyone hidden: nothing counted.
AltStableConfig.hiddenCharacters[ME] = true
AltStable._test.broker.update()
eq("everyone hidden is ?", obj.text, "?")
AltStableConfig.hiddenCharacters = {}

------------------------------------------------------------
-- The clicks
------------------------------------------------------------

obj.OnClick(nil, "LeftButton")
eq("left-click toggles the sheet", toggles, 1)
obj.OnClick(nil, "RightButton")
eq("right-click opens Options", configs, 1)
obj.OnClick(nil, "MiddleButton")
check("another button does nothing", toggles == 1 and configs == 1)

------------------------------------------------------------
-- The tooltip
------------------------------------------------------------

-- The display's tooltip: it owns and shows it, so neither may happen here.
local function displayTooltip()
    local tt = { lines = {}, owned = false, shown = false }
    function tt:AddLine(text) self.lines[#self.lines + 1] = tostring(text) end
    function tt:AddDoubleLine(l, r) self.lines[#self.lines + 1] = tostring(l) .. "|" .. tostring(r) end
    function tt:SetOwner() self.owned = true end
    function tt:Show() self.shown = true end
    return tt
end

AltStableDB = {
    [ME] = { guid = ME, name = "Me",   class = "PRIEST", money = 1000 },
    b    = { guid = "b", name = "Rich", class = "MAGE",   money = 500000 },
}
local tt = displayTooltip()
WoW.tooltipLines = {}
obj.OnTooltipShow(tt)
local all = table.concat(tt.lines, "\n")
eq("the tooltip opens with the addon's name", tt.lines[1], "AltStable")
eq("  then the bag tooltip's total", tt.lines[2], "Gold on all characters|m501000")
check("  one line per character, richest first",
      all:find("Rich|m500000", 1, true) and all:find("Me|m1000", 1, true)
      and all:find("Rich", 1, true) < all:find("Me|", 1, true), all)
check("  the left-click hint", all:find("Left-click: open or close AltStable", 1, true) ~= nil, all)
check("  the right-click hint", all:find("Right-click: options", 1, true) ~= nil, all)
check("  never owned here", not tt.owned)
check("  never shown here", not tt.shown)
eq("  and GameTooltip untouched", #WoW.tooltipLines, 0)

-- Rested XP (#766): off by default, under the gold when on.
do
    local held, heldHidden = AltStableDB, AltStableConfig.hiddenCharacters
    local cap = AltStable.API.LevelCap()
    local now = time()
    local function char(guid, name, level, rest, class)
        return { guid = guid, name = name, class = class or "MAGE", level = level, money = 1,
                 restPercent = rest, restTimestamp = now, lastUpdate = now }
    end
    AltStableDB = {
        a = char("a", "Low", 20, 30), b = char("b", "Zed", 20, 150), c = char("c", "Abe", 12, 150),
        d = char("d", "Capped", cap, 0), e = char("e", "Hid", 20, 90),
        f = { guid = "f", name = "Unknown", money = 1 },
    }
    AltStableConfig.hiddenCharacters = { e = true }
    local function Rested()
        local t, on, out = displayTooltip(), false, {}
        obj.OnTooltipShow(t)
        for _, l in ipairs(t.lines) do
            if l == "Rested XP" then on = true
            elseif on and l == " " then break
            elseif on then out[#out + 1] = l:gsub("|T.-|t ?", "") end
        end
        return table.concat(out, "\n"), t.lines
    end
    eq("rested XP is off by default", (Rested()), "")
    AltStableConfig.brokerRested = true
    local text, lines = Rested()
    eq("on: below the cap, not hidden, the most rested first, then by name", text,
        "Abe |cff88888812|r||cff00ff00150%|r\nZed |cff88888820|r||cff00ff00150%|r\nLow |cff88888820|r||cffff660030%|r")
    check("  the gold still first", lines[2]:find("Gold on all characters", 1, true) ~= nil, lines[2])
    eq("  the hints still last", lines[#lines], "Right-click: options")
    WoW.tooltipLines = {}
    AltStable.AddGoldTooltipLines(GameTooltip, AltStable.GoldTooltipRows())
    check("  not in the bags' gold tooltip", not table.concat(WoW.tooltipLines, "\n"):find("Rested XP", 1, true))
    -- An alt logged out in an inn went on resting: the sheet's live figure.
    AltStableDB = { a = char("a", "Low", 20, 30) }
    AltStableDB.a.restTimestamp = now - 48 * 3600
    eq("  with the rest gained since", (Rested()):match("|cff%x%x%x%x%x%x(%d+)%%"),
        tostring((AltStable.ComputeLiveRestedPercent(AltStableDB.a))))
    check("    more than was saved", tonumber((Rested()):match("|cff%x%x%x%x%x%x(%d+)%%")) > 30, (Rested()))
    AltStableDB = { d = char("d", "Capped", cap, 0) }
    local _, only = Rested()
    check("  everyone at the cap: no section", not table.concat(only, "\n"):find("Rested XP", 1, true))
    AltStableConfig.brokerRested = nil
    AltStableDB, AltStableConfig.hiddenCharacters = held, heldHidden
    WoW.tooltipLines = {}
end

AltStableDB = {}
tt = displayTooltip()
obj.OnTooltipShow(tt)
all = table.concat(tt.lines, "\n")
check("no characters: one grey line instead", all:find("No visible characters yet.", 1, true) ~= nil, all)
check("  and no total", not all:find("Gold on all characters", 1, true), all)
check("  the hints still there", all:find("Right-click: options", 1, true) ~= nil, all)
check("a nil tooltip is no error", pcall(obj.OnTooltipShow, nil))

-- The live sync's safety net (#603): showing the tooltip asks a stale own account.
do
    local asked = 0
    local real = AltStable.LivePullIfStale
    AltStable.LivePullIfStale = function() asked = asked + 1; return 0 end
    obj.OnTooltipShow(displayTooltip())
    eq("showing the data source's tooltip runs the live sync's safety net", asked, 1)
    AltStable.LivePullIfStale = real
end

------------------------------------------------------------
-- No broker
------------------------------------------------------------

-- The name taken (another addon, or a second load): no object, no listener.
local registered = 0
local realRegister = AltStable.RegisterCallback
AltStable.RegisterCallback = function(...) registered = registered + 1; return realRegister(...) end
local ok, err = pcall(dofile, "Broker.lua")
check("a taken name is no error", ok, tostring(err))
eq("  and leaves no object", AltStable._test.broker.object, nil)
eq("  and no listener", registered, 0)
eq("  the first object stays", LDB:GetDataObjectByName("AltStable"), obj)

-- No library at all.
local realLibStub = LibStub
LibStub = setmetatable({}, { __call = function() return nil end })
ok, err = pcall(dofile, "Broker.lua")
check("a missing library is no error", ok, tostring(err))
eq("  and leaves no object", AltStable._test.broker.object, nil)
eq("  and no listener", registered, 0)
LibStub = realLibStub
AltStable.RegisterCallback = realRegister

------------------------------------------------------------
-- The AddOn Compartment (#510), with no broker object left: the entry works
-- without one.
------------------------------------------------------------

-- The TOC names the three globals, and each is a function Broker.lua made.
local toc = assert(io.open("AltStable.toc")):read("*a")
for _, field in ipairs({ "AddonCompartmentFunc", "AddonCompartmentFuncOnEnter",
                         "AddonCompartmentFuncOnLeave" }) do
    local name = toc:match("\n## " .. field .. ": ([%w_]+)")
    check("the TOC names " .. field, name ~= nil)
    eq("  and it is a global function", type(name and _G[name]), "function")
end

toggles, configs = 0, 0
AltStable_OnAddonCompartmentClick("AltStable", "LeftButton")
eq("compartment left-click toggles the sheet", toggles, 1)
AltStable_OnAddonCompartmentClick("AltStable", "RightButton")
eq("compartment right-click opens Options", configs, 1)

AltStableDB = { [ME] = { guid = ME, name = "Me", class = "PRIEST", money = 1000 } }
local menuButton = CreateFrame("Button")
WoW.tooltipLines = {}
AltStable_OnAddonCompartmentEnter("AltStable", menuButton)
all = table.concat(WoW.tooltipLines, "\n")
eq("compartment hover: GameTooltip owned by the menu entry", GameTooltip:GetOwner(), menuButton)
check("  and shown", GameTooltip:IsShown())
eq("  the broker's tooltip: the name first", WoW.tooltipLines[1], "AltStable")
check("  the gold", all:find("Gold on all characters|m1000", 1, true) ~= nil, all)
check("  the hints", all:find("Right-click: options", 1, true) ~= nil, all)
-- Ours, so Shift builds it again for the gold chart's year (#507).
WoW.tooltipLines = {}
check("  Shift builds it again", AltStable.RefreshGoldTooltipForShift("LSHIFT"))
eq("    the same tooltip", WoW.tooltipLines[1], "AltStable")
eq("    still the menu entry's", GameTooltip:GetOwner(), menuButton)
AltStable_OnAddonCompartmentLeave("AltStable", menuButton)
check("compartment leave hides it", not GameTooltip:IsShown())
eq("  and lets it go", GameTooltip:GetOwner(), nil)

------------------------------------------------------------
-- When the first paint comes
------------------------------------------------------------

-- A fresh LibDataBroker (the first one already holds the name), and Broker.lua
-- loaded again into it.
local function freshBroker()
    LibStub = nil
    dofile("Libs/LibStub/LibStub.lua")
    dofile("Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua")
    dofile("Libs/LibDataBroker-1.1/LibDataBroker-1.1.lua")
    dofile("Broker.lua")
    return AltStable._test.broker.object
end
AltStableDB = { [ME] = { guid = ME, name = "Me", class = "PRIEST", money = 4200 } }

-- A normal login: ADDON_LOADED comes before the client counts as logged in,
-- and the paint waits for PLAYER_LOGIN.
WoW.loggedIn = false
local o = freshBroker()
WoW.fire("ADDON_LOADED", "AltStable")
eq("a normal login: nothing painted at ADDON_LOADED", o.text, "?")
WoW.loggedIn = nil
WoW.fire("PLAYER_LOGIN")
eq("  but at PLAYER_LOGIN", o.text, "m4200")

-- Loaded into a running session by an addon manager (Codex on #482):
-- PLAYER_LOGIN is long gone, so the paint is at AltStable's own ADDON_LOADED.
o = freshBroker()
WoW.fire("ADDON_LOADED", "SomeOtherAddon")
eq("loaded late: another addon's ADDON_LOADED paints nothing", o.text, "?")
WoW.fire("ADDON_LOADED", "AltStable")
eq("  AltStable's own paints the saved gold", o.text, "m4200")

-- This ruleset's gold only (#600): the text follows the scope.
do
    local realCurrent = AltStable.CurrentRuleset
    AltStable.CurrentRuleset = function() return "PvP" end
    AltStableConfig.hiddenCharacters = {}
    AltStableDB = {
        a = { guid = "a", name = "Pve", money = 1000, ruleset = "Normal" },
        b = { guid = "b", name = "Pvp", money = 2000, ruleset = "PvP" },
    }
    eq("the text counts every ruleset by default", AltStable._test.broker.goldText(), "m3000")
    AltStableConfig.goldRulesetOnly = true
    eq("  on: this ruleset's only", AltStable._test.broker.goldText(), "m2000")
    -- This ruleset's characters all hidden, another's visible (Codex review of
    -- #615): 0, and the tooltip still has the others' line.
    AltStableConfig.hiddenCharacters = { b = true }
    eq("  this ruleset's all hidden: 0, not unknown", AltStable._test.broker.goldText(), "m0")
    local stt = displayTooltip()
    obj.OnTooltipShow(stt)
    local sall = table.concat(stt.lines, "\n")
    check("  the tooltip keeps the total and the others' line",
          sall:find("Gold on PvP characters|m0", 1, true) ~= nil
          and sall:find("Other rulesets (1 character)|m1000", 1, true) ~= nil, sall)
    check("  not 'no visible characters'", not sall:find("No visible characters yet.", 1, true), sall)
    AltStableConfig.hiddenCharacters = {}
    AltStableConfig.goldRulesetOnly = nil
    AltStable.CurrentRuleset = realCurrent
end

WoW.finish("test_broker", passed, failed)
