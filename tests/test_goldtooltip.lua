------------------------------------------------------------
-- test_goldtooltip.lua - every character's gold on the bags' money (#305)
--
-- Pinned: the hook lands on the coin buttons of the bag money frames that
-- exist, once, at login; hovering shows the total and one line per character,
-- richest first; the numbers agree with the sheet's footer (CharacterTotals),
-- so hidden characters are left out and unreadable money is "?" with the total
-- saying it is partial; leaving hides it.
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
AltStable.FormatMoney = function(c) return "m" .. tostring(c) end

-- Blizzard's bag money frames, shaped as ContainerMoneyFrameTemplate: the
-- frame and its three coin buttons.
local function moneyFrame()
    local mf = WoW.makeFrame("Frame")
    for _, k in ipairs({ "GoldButton", "SilverButton", "CopperButton" }) do
        mf[k] = WoW.makeFrame("Button", mf)
    end
    return mf
end
ContainerFrame1 = WoW.makeFrame("Frame")
ContainerFrame1.MoneyFrame = moneyFrame()
ContainerFrameCombinedBags = WoW.makeFrame("Frame")
ContainerFrameCombinedBags.MoneyFrame = moneyFrame()

dofile("GoldTooltip.lua")

------------------------------------------------------------
-- The hook
------------------------------------------------------------

local gold = ContainerFrame1.MoneyFrame.GoldButton
check("nothing is hooked before login", gold._hook_OnEnter == nil)
WoW.fire("PLAYER_LOGIN")
check("at login the backpack's gold button is hooked", gold._hook_OnEnter ~= nil)
check("  and its copper button", ContainerFrame1.MoneyFrame.CopperButton._hook_OnEnter ~= nil)
check("  and the combined bags' silver button",
      ContainerFrameCombinedBags.MoneyFrame.SilverButton._hook_OnEnter ~= nil)
check("  with a leave that hides it", gold._hook_OnLeave ~= nil)
eq("installing again hooks nothing twice", AltStable.InstallGoldTooltip(), 0)

-- A client without one of the frames: the other is still hooked, nothing throws.
local held = ContainerFrameCombinedBags
ContainerFrameCombinedBags = nil
ContainerFrame1.MoneyFrame = moneyFrame()
local ok, n = pcall(AltStable.InstallGoldTooltip)
check("a missing frame is skipped, not an error", ok and n == 1, tostring(n))
ContainerFrameCombinedBags = held

------------------------------------------------------------
-- What it shows
------------------------------------------------------------

local function hover(button)
    GameTooltip:ClearLines()
    button:GetScript("OnEnter")(button)
    return WoW.tooltipLines
end

AltStableConfig.hiddenCharacters = {}
AltStableDB = {
    a = { guid = "a", name = "Poor",   class = "MAGE",    money = 50 },
    b = { guid = "b", name = "Rich",   class = "PRIEST",  money = 900000 },
    c = { guid = "c", name = "Middle", class = "WARRIOR", money = 20000 },
    d = { guid = "d", name = "Gone",   class = "ROGUE",   money = 777 },
    e = { guid = "e", name = "Secret", class = "DRUID",   money = WoW.secret(5) },
}
AltStableConfig.hiddenCharacters.d = true

gold = ContainerFrame1.MoneyFrame.GoldButton
local lines = hover(gold)
check("hovering the gold shows the tooltip", WoW.tooltipShown == true)
eq("  owned by the button", WoW.tooltipOwner, gold)
local t = AltStable.CharacterTotals()
eq("the first line is the footer's total", lines[1], "Gold on all characters|m" .. t.money)
eq("  which is the readable, shown characters' sum", t.money, 900000 + 20000 + 50)
local order = {}
for _, l in ipairs(lines) do
    local name = l:match("(%a+)|m%d+$") or l:match("(%a+)|%?$")
    if name and name ~= "characters" then order[#order + 1] = name end
end
eq("one line per character, richest first, unreadable last",
   table.concat(order, ","), "Rich,Middle,Poor,Secret")
local all = table.concat(lines, "\n")
check("  a hidden character is left out", not all:find("Gone", 1, true))
check("  and the tooltip says one was", all:find("1 hidden character left out.", 1, true) ~= nil, all)
check("  unreadable gold is '?', and the total says it is partial",
      all:find("leaves out 1 character whose gold can't be read", 1, true) ~= nil, all)

-- Nothing unreadable, nothing hidden: no notes at all.
AltStableConfig.hiddenCharacters = {}
AltStableDB.e = nil
lines = hover(gold)
all = table.concat(lines, "\n")
check("with nothing left out, no note", not all:find("left out", 1, true) and not all:find("leaves out", 1, true), all)
eq("  and the total counts the formerly hidden one", lines[1], "Gold on all characters|m" .. (900000 + 20000 + 50 + 777))

-- Two characters with the same gold: by name, so the order never jumps.
AltStableDB = {
    x = { guid = "x", name = "Zed", class = "MAGE", money = 10 },
    y = { guid = "y", name = "Abe", class = "MAGE", money = 10 },
}
local _, rows = AltStable.GoldTooltipRows()
eq("equal gold sorts by name", rows[1].name .. "," .. rows[2].name, "Abe,Zed")

-- Nobody's gold readable: the total is unknown, never 0 (#466). A real zero
-- still reads as one.
AltStableDB = { s = { guid = "s", name = "Secret", class = "DRUID", money = WoW.secret(5) } }
lines = hover(gold)
eq("nothing readable: the total is ?", lines[1], "Gold on all characters|?")
AltStableDB = { z = { guid = "z", name = "Broke", class = "MAGE", money = 0 } }
lines = hover(gold)
eq("a known zero total is 0", lines[1], "Gold on all characters|m0")

-- No characters at all (a fresh install before the first scan): no tooltip,
-- and GameTooltip left to whoever has it - not taken and left empty.
AltStableDB = {}
WoW.tooltipShown = false
local other = WoW.makeFrame("Frame")
GameTooltip:SetOwner(other, "ANCHOR_NONE")
hover(gold)
eq("with no characters, nothing is shown", WoW.tooltipShown, false)
eq("  and GameTooltip keeps its owner", WoW.tooltipOwner, other)
-- Every character hidden: the same.
AltStableDB = { h = { guid = "h", name = "Hid", class = "MAGE", money = 10 } }
AltStableConfig.hiddenCharacters = { h = true }
hover(gold)
eq("with every character hidden, nothing is shown", WoW.tooltipShown, false)
eq("  and GameTooltip keeps its owner", WoW.tooltipOwner, other)
AltStableConfig.hiddenCharacters = {}

-- Leaving hides it.
AltStableDB = { x = { guid = "x", name = "Zed", class = "MAGE", money = 10 } }
hover(gold)
gold:GetScript("OnLeave")(gold)
eq("leaving the button hides it", WoW.tooltipShown, false)

-- The live sync's safety net (#603): the bags' gold tooltip asks a stale own
-- account; with no character to show, it asks nothing.
do
    local asked = 0
    local real = AltStable.LivePullIfStale
    AltStable.LivePullIfStale = function() asked = asked + 1; return 0 end
    AltStableDB = { a = { guid = "a", name = "Ann", money = 5 } }
    AltStable.ShowGoldTooltip(gold)
    eq("showing the gold tooltip runs the live sync's safety net", asked, 1)
    AltStableDB = {}
    AltStable.ShowGoldTooltip(gold)
    eq("  not with nothing to show", asked, 1)
    AltStable.LivePullIfStale = real
end

------------------------------------------------------------
-- This ruleset's gold only (#600)
------------------------------------------------------------
do
    local realCurrent = AltStable.CurrentRuleset
    local current = "Normal"
    AltStable.CurrentRuleset = function() return current end
    AltStableConfig.hiddenCharacters = {}
    AltStableDB = {
        a = { guid = "a", name = "Pve",    class = "MAGE",    money = 1000,  ruleset = "Normal" },
        b = { guid = "b", name = "Pvp",    class = "PRIEST",  money = 50000, ruleset = "PvP" },
        c = { guid = "c", name = "Old",    class = "WARRIOR", money = 300 },              -- no ruleset, no realm
        d = { guid = "d", name = "Vault",  class = "ROGUE",   money = WoW.secret(5), ruleset = "PvP" },
    }
    local function text() return table.concat(hover(gold), "\n") end

    eq("off by default: no scope", AltStable.GoldScope(), nil)
    local all = text()
    check("  every character counts", all:find("Gold on all characters|m51300", 1, true) ~= nil, all)
    check("  and no other-rulesets line", not all:find("Other rulesets", 1, true), all)

    AltStableConfig.goldRulesetOnly = true
    eq("on: the logged-in character's ruleset", AltStable.GoldScope(), "Normal")
    all = text()
    check("  the headline names it, the total is its characters'",
          all:find("Gold on PvE characters|m1300", 1, true) ~= nil, all)
    check("  a character on another ruleset has no row", not all:find("Pvp|", 1, true), all)
    check("  one whose ruleset can't be read stays in", all:find("Old|m300", 1, true) ~= nil, all)
    check("  the others on one line, an unreadable one marked",
          all:find("Other rulesets (2 characters)|m50000 ?", 1, true) ~= nil, all)
    check("  the unreadable note counts only this ruleset's", not all:find("leaves out", 1, true), all)

    current = "PvP"
    all = text()
    check("on PvP: its gold, the unreadable one partial",
          all:find("Gold on PvP characters|m50300", 1, true) ~= nil
          and all:find("leaves out 1 character whose gold can't be read", 1, true) ~= nil, all)
    check("  PvE on the other line", all:find("Other rulesets (1 character)|m1000", 1, true) ~= nil, all)

    current = "Unknown"
    eq("the logged-in character's ruleset unread: no scope", AltStable.GoldScope(), nil)
    all = text()
    check("  every character counts", all:find("Gold on all characters|m51300", 1, true) ~= nil, all)

    current = "Normal"
    eq("the footer's totals stay account-wide", AltStable.CharacterTotals().money, 51300)
    eq("  without the other-rulesets fields", AltStable.CharacterTotals().others, nil)

    -- This ruleset's characters all hidden, another's visible (Codex review of
    -- #615): the tooltip still shows, its total 0, the others' line there.
    AltStableConfig.hiddenCharacters = { a = true, c = true }
    WoW.tooltipShown = false
    all = text()
    eq("  with this ruleset's characters all hidden, the tooltip still shows", WoW.tooltipShown, true)
    check("  its total 0, not unknown", all:find("Gold on PvE characters|m0", 1, true) ~= nil, all)
    check("  and the other rulesets' line", all:find("Other rulesets (2 characters)|m50000 ?", 1, true) ~= nil, all)
    -- Everyone hidden: nothing to show, so no tooltip, as before.
    AltStableConfig.hiddenCharacters = { a = true, b = true, c = true, d = true }
    WoW.tooltipShown = false
    text()
    eq("  everyone hidden: no tooltip", WoW.tooltipShown, false)
    AltStableConfig.hiddenCharacters = {}

    AltStableConfig.goldRulesetOnly = nil
    AltStable.CurrentRuleset = realCurrent
    AltStableDB = {}
end

WoW.finish("test_goldtooltip", passed, failed)
