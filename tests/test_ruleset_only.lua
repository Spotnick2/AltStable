------------------------------------------------------------
-- test_ruleset_only.lua - Show only this ruleset's characters (#680)
--
-- Pinned: the option is off unless turned on; on, a character whose ruleset
-- is known and isn't the played one's is left out (IsCharacterOnOtherRuleset),
-- but never the played character, never one whose ruleset can't be read, and
-- nobody while the played one's own can't be read. It is not the player's
-- Hide: IsCharacterHidden doesn't change, IsCharacterLeftOut answers both.
-- The totals (the footer's, GetTotals') and the gold tooltip leave them out.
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
dofile("GoldTooltip.lua")

local ME = UnitGUID("player")
local current = "Normal"
AltStable.CurrentRuleset = function() return current end

AltStableDB = {
    pve  = { guid = "pve",  name = "Aa", class = "MAGE",   level = 60, money = 100, ruleset = "Normal" },
    rp   = { guid = "rp",   name = "Bb", class = "ROGUE",  level = 50, money = 50,  ruleset = "RP" },
    rpr  = { guid = "rpr",  name = "Ee", class = "PRIEST", level = 20, money = 7,   realm = "Forever RP" },
    old  = { guid = "old",  name = "Cc", class = "PRIEST", level = 40, money = 10 },              -- Unknown
    [ME] = { guid = ME,     name = "Dd", class = "DRUID",  level = 30, money = 1,   ruleset = "PvP" },
}

------------------------------------------------------------
-- The option and the predicates
------------------------------------------------------------

AltStable.EnsureConfigDefaults()
eq("off by default", AltStableConfig.showRulesetOnly, false)
eq("  off: no ruleset shown", AltStable.ShownRuleset(), nil)
eq("  nobody is on another ruleset", AltStable.IsCharacterOnOtherRuleset("rp"), false)
eq("  nobody left out", AltStable.IsCharacterLeftOut("rp"), false)

AltStableConfig.showRulesetOnly = true
eq("on: the played character's ruleset", AltStable.ShownRuleset(), "Normal")
eq("  a character on RP is out", AltStable.IsCharacterOnOtherRuleset("rp"), true)
eq("  one read from its realm name too", AltStable.IsCharacterOnOtherRuleset("rpr"), true)
eq("  one on this ruleset stays", AltStable.IsCharacterOnOtherRuleset("pve"), false)
eq("  one whose ruleset can't be read stays", AltStable.IsCharacterOnOtherRuleset("old"), false)
eq("  the played character stays, whatever its record says", AltStable.IsCharacterOnOtherRuleset(ME), false)
eq("  no record: nothing to say", AltStable.IsCharacterOnOtherRuleset("nobody"), false)
eq("  no guid: nothing to say", AltStable.IsCharacterOnOtherRuleset(nil), false)
eq("  a record given is the one read", AltStable.IsCharacterOnOtherRuleset("x", { ruleset = "PvP" }), true)
eq("  it isn't hidden", AltStable.IsCharacterHidden("rp"), false)
eq("  but it is left out", AltStable.IsCharacterLeftOut("rp"), true)
eq("  one on this ruleset isn't", AltStable.IsCharacterLeftOut("pve"), false)
AltStableConfig.hiddenCharacters = { pve = true }
eq("  the player's own Hide still leaves out", AltStable.IsCharacterLeftOut("pve"), true)
AltStableConfig.hiddenCharacters = {}

current = "Unknown"
eq("the played character's ruleset unread: none shown", AltStable.ShownRuleset(), nil)
eq("  so nobody is out", AltStable.IsCharacterOnOtherRuleset("rp"), false)
current = "RP"
eq("on RP: the RP ones stay", AltStable.IsCharacterOnOtherRuleset("rp"), false)
eq("  and the Normal one is out", AltStable.IsCharacterOnOtherRuleset("pve"), true)
current = "Normal"

AltStableConfig.showRulesetOnly = "yes"
eq("only true turns it on", AltStable.ShownRuleset(), nil)
AltStableConfig.showRulesetOnly = true

------------------------------------------------------------
-- The totals: the footer's and GetTotals'
------------------------------------------------------------

local t = AltStable.CharacterTotals()
eq("on: three characters count", t.characters, 3)
eq("  their gold", t.money, 111)
eq("  their levels", t.levels, 130)
eq("  the other two apart", t.otherRuleset, 2)
eq("  not as hidden", t.hidden, 0)
AltStableConfig.hiddenCharacters = { rp = true }
t = AltStable.CharacterTotals()
eq("hidden and on another ruleset: counted hidden, once", t.hidden + t.otherRuleset, 2)
eq("  as hidden", t.hidden, 1)
AltStableConfig.hiddenCharacters = {}
AltStableConfig.showRulesetOnly = false
t = AltStable.CharacterTotals()
eq("off: everyone counts", t.characters, 5)
eq("  nobody apart", t.otherRuleset, 0)
eq("  all the gold", t.money, 168)
AltStableConfig.showRulesetOnly = true

------------------------------------------------------------
-- The gold tooltip's rows
------------------------------------------------------------

local totals, rows = AltStable.GoldTooltipRows()
local names = {}
for _, r in ipairs(rows) do names[#names + 1] = r.name end
eq("the gold tooltip: this ruleset's rows only", table.concat(names, ","), "Aa,Cc,Dd")
eq("  its total theirs", totals.money, 111)

-- With "Count only this ruleset's gold" on as well, nothing is on the
-- other-rulesets line: they aren't shown at all.
-- (The played character's record on its own ruleset here, as in play: the gold
-- scope reads records, not who is playing.)
AltStableDB[ME].ruleset = "Normal"
AltStableConfig.goldRulesetOnly = true
totals, rows = AltStable.GoldTooltipRows()
eq("  with the gold scope too: no one on the others' line", totals.others, 0)
AltStableConfig.goldRulesetOnly = nil

WoW.finish("test_ruleset_only", passed, failed)
