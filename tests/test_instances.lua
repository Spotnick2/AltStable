------------------------------------------------------------
-- test_instances.lua — the Raids plugin (#11)
--
-- Forever's launch raids (Barrow Deeps, Hyjal Summit, Onyxia's Lair), with the
-- Vanilla raids kept for their return and shown only when someone is saved.
--
-- BOSS NAMES COME FROM THE LOCKOUT (#17). A static name list would have to
-- match the client's encounter order, which no beta lockout could check, so
-- there is none: the core learns each raid's names from the same API row as
-- the kill flag, and the plugin names bosses only from a list that is stable
-- and as long as the lockout's boss count. Anything else is "X/Y".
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

AltStable = {}
AltStableDB = {}
AltStableConfig = {}
dofile("Compat.lua")
dofile("Theme.lua")   -- the plugin colours headers with AltStable.GetClassRGB
assert(loadfile("Core.lua"))()
dofile("Config.lua")
-- Skin.lua, because this plugin's palette comes from it now - and Glass first,
-- the way the .toc loads them, or SkinIsGlass is false and every colour here
-- would be the flat one.
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("Skin.lua")
dofile("Plugins/Instances/AltStableInstances.lua")
dofile("Plugins/Instances/Widgets.lua")
dofile("Plugins/Instances/Performance.lua")   -- as the .toc loads it (#661)
WoW.flushTimers()

local plugin
for _, p in ipairs(AltStable.plugins or {}) do if p.id == "instances" then plugin = p end end
check("the plugin registers itself with the core", plugin ~= nil)
if not plugin then
    print(("test_instances: %d passed, %d failed"):format(passed, failed + 1))
    os.exit(1)
end
local T = plugin._test

------------------------------------------------------------
-- The catalogue
------------------------------------------------------------

local byName = {}
for _, r in ipairs(T.RAIDS) do byName[r.apiName] = r end
-- The launch raids, in the owner's order, always shown.
do
    local launch = {}
    for _, r in ipairs(T.RAIDS) do if not r.later then launch[#launch + 1] = r.apiName end end
    eq("the launch raids, in order", table.concat(launch, ","), "Barrow Deeps,Hyjal Summit,Onyxia's Lair")
    eq("  and first in the list", T.RAIDS[1].apiName, "Barrow Deeps")
end
-- The Vanilla raids come back later: kept, with their art, until they do.
for _, name in ipairs({ "Molten Core", "Blackwing Lair", "Zul'Gurub",
                        "Ruins of Ahn'Qiraj", "Temple of Ahn'Qiraj", "Naxxramas" }) do
    check(name .. " is kept for later", byName[name] ~= nil and byName[name].later == true)
    check("  with its art", byName[name] ~= nil and byName[name].art ~= nil)
end
eq("nine raids in all", #T.RAIDS, 9)
-- Every raid's art ships: a missing file draws nothing and throws nothing.
for _, r in ipairs(T.RAIDS) do
    local f = r.art and io.open("Media/Raids/scene-raid-" .. r.art .. ".tga", "rb")
    check(r.apiName .. " has its art on disk", f ~= nil, tostring(r.art))
    if f then
        local h = f:read(18); f:close()
        check("  uncompressed, 512x256", h:byte(3) == 2 and h:byte(13) + h:byte(14) * 256 == 512
              and h:byte(15) + h:byte(16) * 256 == 256)
    end
end
for _, name in ipairs({ "Karazhan", "Gruul's Lair", "Serpentshrine Cavern", "Black Temple",
                        "Zul'Aman", "Sunwell Plateau", "Tempest Keep", "Magtheridon's Lair" }) do
    check("no " .. name .. " (Outland)", byName[name] == nil)
end
eq("Barrow Deeps binds with its article", T.matchRaid("the barrow deeps")
   and T.matchRaid("the barrow deeps").apiName, "Barrow Deeps")
-- The achievements' boss lists, for the raid name's tooltip: as many as each
-- "Conqueror" achievement has.
eq("Barrow Deeps lists 8 bosses", byName["Barrow Deeps"] and #byName["Barrow Deeps"].listed, 8)
eq("Hyjal Summit lists 13", byName["Hyjal Summit"] and #byName["Hyjal Summit"].listed, 13)
-- Each listed boss's portrait is its own: the achievement's order has its own ids.
do
    local show = AltStable.RaidsPlugin.Perf.BOSS_DISPLAY
    for _, raid in ipairs(T.RAIDS) do
        if raid.listed then
            eq(raid.apiName .. ": an id per listed boss", #raid.listedIDs, #raid.listed)
            local known, seen = {}, {}
            for _, id in ipairs(raid.encounters) do known[id] = true; check("  " .. id .. " has a portrait", show[id] ~= nil) end
            for _, id in ipairs(raid.listedIDs) do
                check("  listed " .. id .. " is one of the raid's, once", known[id] and not seen[id]); seen[id] = true
            end
            eq("  every one but the secret", #raid.encounters - (raid.secret or 0), #raid.listed)
        end
    end
    eq("Barrow Deeps: the second listed is Khalith", byName["Barrow Deeps"].listedIDs[2], 3489)
    eq("Hyjal Summit: the second listed is the Battalion", byName["Hyjal Summit"].listedIDs[2], 3339)
end
eq("Onyxia's Lair lists Onyxia", byName["Onyxia's Lair"] and byName["Onyxia's Lair"].listed[1], "Onyxia")
-- Those lists are never read against a killmask (#17): see "no learned list:
-- no names, the achievement's list notwithstanding" below, which asserts the
-- behaviour rather than a field name.

------------------------------------------------------------
-- Matching a live lockout name to a row
------------------------------------------------------------

eq("an exact name matches", T.matchRaid("molten core") and T.matchRaid("molten core").apiName, "Molten Core")
eq("a prefixed name still binds", T.matchRaid("blackrock depths: blackwing lair")
   and T.matchRaid("blackrock depths: blackwing lair").apiName, "Blackwing Lair")
eq("an alias binds", T.matchRaid("ahn'qiraj temple") and T.matchRaid("ahn'qiraj temple").apiName,
   "Temple of Ahn'Qiraj")
eq("an unknown raid matches nothing", T.matchRaid("karazhan"), nil)
-- Every name the core stores a known raid under (RAID_BY_MAP, #781) has its row.
do
    local f = assert(io.open("Core.lua", "rb"))
    local list = f:read("*a"):match("local RAID_BY_MAP = (%b{})")
    f:close()
    local n, rows = 0, {}
    for name in list:gmatch('= "([^"]+)"') do
        local r = T.matchRaid(name:lower())
        check("a row for " .. name, r)
        n = n + 1
        if r then rows[r] = true end
    end
    local distinct = 0
    for _ in pairs(rows) do distinct = distinct + 1 end
    eq("each on its own, none left out", n .. " " .. distinct, #T.RAIDS .. " " .. #T.RAIDS)
end

------------------------------------------------------------
-- Parsing what the core stored
------------------------------------------------------------

local lk = T.parseLockout("si_Molten Core@1", "1700086400|7|10|40|Normal")
check("a lockout parses", lk ~= nil)
eq("  name", lk and lk.name, "Molten Core")
eq("  progress", lk and lk.prog, 7)
eq("  total", lk and lk.total, 10)
eq("  raid size", lk and lk.size, 40)
eq("  difficulty name", lk and lk.diffName, "Normal")
eq("a killmask value is not a lockout", T.parseLockout("si_boss_Molten Core@1", "5"), nil)
eq("a non-si_ field is not a lockout", T.parseLockout("prof_Mining", "300|1|2|3|x"), nil)

------------------------------------------------------------
-- Formatting the reset column
------------------------------------------------------------

eq("a lockout already past reads now", T.fmtDur(-5), "now")
eq("minutes", T.fmtDur(90 * 60), "1h 30m")
eq("hours and minutes", T.fmtDur(3600 + 120), "1h 2m")
eq("days and hours", T.fmtDur(2 * 86400 + 4 * 3600), "2d 4h")
eq("a reset moment reads as a weekday and time", T.resetLabel(1700000000), "Tue 22:13")

local function firstOf(...) return (select(1, ...)) end
check("a lockout resetting within 12h is red", firstOf(T.resetColor(3600)) == 1.00)
check("  within two days, amber", select(2, T.resetColor(30 * 3600)) == 0.82)
check("  further out, green", firstOf(T.resetColor(5 * 86400)) == 0.52)

------------------------------------------------------------
-- Names in the column headers
------------------------------------------------------------

-- Forever gives every character a surname, and first names are not unique, so
-- the header shows the first name rather than a byte-truncated full name.
eq("the first name is what fits a 58px column", T.shortName("Kalden Selwyn", 9), "Kalden")
eq("a long first name is cut", T.shortName("Bartholomew Smith", 9), "Bartholom")
eq("a short one is left alone", T.shortName("Ash Grey", 9), "Ash")
eq("a missing name is not an error", T.shortName(nil, 9), "?")

-- First names are not unique here, so two "Kalden" columns would be useless:
-- the surname initial is added only where the shown names would collide.
do
    local names = T.headerNames({ { name = "Kalden Selwyn" }, { name = "Kalden Thorne" },
                                  { name = "Ash Grey" } }, 9)
    eq("a collision gets the surname initial", names[1], "Kalden S")
    eq("  for both of them", names[2], "Kalden T")
    eq("a name that does not collide is left alone", names[3], "Ash")
    local solo = T.headerNames({ { name = "Kalden Selwyn" } }, 9)
    eq("one character needs no initial", solo[1], "Kalden")
    local nosur = T.headerNames({ { name = "Kalden" }, { name = "Kalden" } }, 9)
    eq("two identical names stay identical - nothing distinguishes them", nosur[1], "Kalden")

    -- One initial is not always enough: two surnames starting with the same
    -- letter would both read "Kalden S".
    local same = T.headerNames({ { name = "Kalden Selwyn" }, { name = "Kalden Stone" } }, 9)
    check("colliding initials extend until the labels differ", same[1] ~= same[2],
          tostring(same[1]) .. " / " .. tostring(same[2]))
    eq("  taking more of the surname", same[1], "Kalden Se")

    -- An accented surname: taking the first BYTE renders invalid UTF-8.
    local acute = string.char(0xC3, 0x89)   -- E with an acute accent, 2 bytes
    local accentedPair = T.headerNames({ { name = "Kalden " .. acute .. "toile" },
                                         { name = "Kalden Thorne" } }, 9)
    check("an accented initial is a whole character", accentedPair[1]:find(acute, 1, true) ~= nil,
          accentedPair[1])
    check("  and never a lone lead byte",
          accentedPair[1]:byte(#accentedPair[1]) ~= 0xC3, accentedPair[1])
end

-- Whole characters, not bytes.
eq("one character of an ASCII name", T.firstChars("Selwyn", 1), "S")
eq("two characters", T.firstChars("Selwyn", 2), "Se")
eq("a two-byte character counts as one", T.firstChars(string.char(0xC3, 0x89) .. "toile", 1),
   string.char(0xC3, 0x89))
eq("asking for more than there is returns it all", T.firstChars("Se", 5), "Se")

-- The label is abbreviated to fit 58px, so hovering a header has to give the
-- full name - that is what settles identity when two labels still look alike.
do
    WoW.tooltipLines = {}
    local hdr = T.getHeader(1)
    hdr.fullName, hdr.class, hdr.level = "Kalden Selwyn", "MAGE", 60
    local onEnter = hdr:GetScript("OnEnter")
    check("the header has a hover handler", type(onEnter) == "function")
    if type(onEnter) == "function" then
        onEnter(hdr)
        eq("hovering shows the full name", WoW.tooltipLines[1], "Kalden Selwyn")
        check("  and the level", WoW.tooltipLines[2] == "Level 60", tostring(WoW.tooltipLines[2]))
    end
end
-- "Ceridwen" with an accented e (2 bytes): cutting at 9 bytes would split it.
local accented = "Cerid" .. string.char(0xC3, 0xA9) .. "wen"
local cut = T.shortName(accented, 6)
check("a multibyte character is never cut in half", cut == "Cerid" or cut == "Cerid" .. string.char(0xC3, 0xA9),
      cut)

------------------------------------------------------------
-- The read model
------------------------------------------------------------

WoW.reset()
AltStableDB = {
    ["Player-A-1"] = { guid = "Player-A-1", name = "Raider", class = "WARRIOR", level = 60, ilvl = 66,
                       ["si_Molten Core@1"] = "1700086400|7|10|40|Normal",
                       ["si_boss_Molten Core@1"] = "127",
                       ["si_Onyxia's Lair@1"] = "1700086400|1|1|40|Normal" },
    ["Player-B-1"] = { guid = "Player-B-1", name = "Alt", class = "MAGE", level = 60, ilvl = 60 },
    ["Player-C-1"] = { guid = "Player-C-1", name = "Leveller", class = "ROGUE", level = 22, ilvl = 20 },
    ["Player-D-1"] = { guid = "Player-D-1", name = "Saved Low", class = "PRIEST", level = 30, ilvl = 25,
                       ["si_Zul'Gurub@1"] = "1700086400|2|8|20|Normal" },
}
local allChars, lookup = T.gather()
eq("every character is a candidate column", #allChars, 4)
check("a saved character has its lockouts", lookup["Player-A-1"] ~= nil)
eq("  keyed by the canonical raid name", lookup["Player-A-1"]["molten core"].prog, 7)
eq("  a second lockout too", lookup["Player-A-1"]["onyxia's lair"].total, 1)
check("an unsaved character has none", lookup["Player-B-1"] == nil)
eq("the killmask is read with its lockout (#17)", lookup["Player-A-1"]["molten core"].mask, 127)
eq("  but no names without a learned list", T.bossNames(lookup["Player-A-1"]["molten core"]), nil)

-- #680: Show only this ruleset's characters leaves another ruleset's out.
do
    local realCurrent = AltStable.CurrentRuleset
    AltStable.CurrentRuleset = function() return "Normal" end
    AltStableDB["Player-A-1"].ruleset = "PvP"
    AltStableConfig.showRulesetOnly = true
    local all2, look2 = T.gather()
    eq("#680 on: another ruleset's character is no column", #all2, 3)
    check("  and has no lockouts read", look2["Player-A-1"] == nil)
    AltStableConfig.showRulesetOnly = nil
    eq("  off: back", #(T.gather()), 4)
    AltStableDB["Player-A-1"].ruleset = nil
    AltStable.CurrentRuleset = realCurrent
end

-- Boss names, from the list the core learned off a lockout (#17).
do
    local names8 = { "Chillhowl", "Khalith the Dreadspinner", "Amethrax", "Ravus and Darlissa",
                     "Elder Tangleclaw", "Well of Sorrow", "Del'lynar Songwood", "Sonya Darkhallow" }
    local function deeps(mask, total, prog)
        AltStableDB["Player-Deep-1"] = { guid = "Player-Deep-1", name = "Delver", class = "MAGE", level = 60,
                                         ["si_Barrow Deeps@14"] = "1700086400|" .. (prog or 3) .. "|" .. (total or 8) .. "|20|Normal",
                                         ["si_boss_Barrow Deeps@14"] = mask and tostring(mask) or nil }
        local _, lk = T.gather()
        AltStableDB["Player-Deep-1"] = nil
        return lk["Player-Deep-1"]["barrow deeps"]
    end
    -- The achievement's list is never read against the mask: its order is the
    -- achievement's, not the encounters' (#17).
    AltStableConfig.raidEncounters = nil
    eq("no learned list: no names, the achievement's list notwithstanding", T.bossNames(deeps(7)), nil)
    AltStableConfig.raidEncounters = { ["Barrow Deeps@14"] = { names = names8 } }
    local b = T.bossNames(deeps(1 + 4 + 128))   -- the 1st, 3rd and 8th dead
    check("a learned list names the bosses", b ~= nil and #b == 8, b and #b)
    eq("  in encounter order", b and b[2].name, "Khalith the Dreadspinner")
    eq("  bit 0 is the first boss", b and b[1].killed, true)
    eq("  bit 1 the second", b and b[2].killed, false)
    eq("  bit 2 the third", b and b[3].killed, true)
    eq("  bit 7 the eighth", b and b[8].killed, true)
    -- An absent mask is "nobody killed" only at 0 progress; at 3/8 it is not
    -- known, and so is a mask whose kills do not add up (Codex, #223).
    local none = T.bossNames(deeps(nil, 8, 0))
    eq("no mask at 0/8: nobody killed yet", none and none[1].killed, false)
    eq("no mask at 3/8: not known, so no names", T.bossNames(deeps(nil, 8, 3)), nil)
    eq("a mask that does not add up to the progress: no names", T.bossNames(deeps(1 + 4, 8, 3)), nil)
    eq("a list of another length names nothing", T.bossNames(deeps(7, 9)), nil)
    -- Portraits go by position, the client's own encounter order (#743).
    eq("the first boss's encounter is Chillhowl's", b and b[1].id, 3491)
    eq("  the sixth's is Ravus and Darlissa's", b and b[6].id, 3485)
    -- Umbrinoth, the secret boss, is last: a list with him still names the
    -- lockouts without him, and never the other way round.
    local names9 = {}
    for e, name in ipairs(names8) do names9[e] = name end
    names9[9] = "Umbrinoth"
    AltStableConfig.raidEncounters = { ["Barrow Deeps@14"] = { names = names9 } }
    local eight, nine = T.bossNames(deeps(7)), T.bossNames(deeps(7 + 256, 9, 4))
    check("a list with the secret boss names an 8-boss lockout", eight and #eight == 8 and eight[8].name == names8[8])
    check("  and a 9-boss one, him included", nine and #nine == 9 and nine[9].name == "Umbrinoth"
          and nine[9].killed and nine[9].id == 3488)
    eq("  but not one of 7", T.bossNames(deeps(7, 7)), nil)
    -- Both saves named, whichever was scanned last (#745).
    AltStableConfig.raidEncounters = { ["Barrow Deeps@14"] = { names = names8, longest = names9 } }
    eight, nine = T.bossNames(deeps(7)), T.bossNames(deeps(7 + 256, 9, 4))
    check("an 8-boss save scanned last: the 8-boss lockout named", eight and #eight == 8 and eight[8].name == names8[8])
    check("  and the 9-boss one from the longer list", nine and #nine == 9 and nine[9].name == "Umbrinoth"
          and nine[9].killed and nine[9].id == 3488)
    eq("  a lockout neither list fits: none", T.bossNames(deeps(7, 7)), nil)
    AltStableConfig.raidEncounters["Barrow Deeps@14"].longest = "junk"
    eq("  a longer list not shaped as written is not read", T.bossNames(deeps(7 + 256, 9, 4)), nil)
    -- Shaped as a table, but not as written (Codex, #746): never read.
    local function with(e, v) local l = {}; for i, n in ipairs(names9) do l[i] = n end; l[e] = v; return l end
    for label, bad in pairs({ ["a false name"] = with(9, false), ["an empty name"] = with(9, ""),
                              ["another start"] = with(2, "Other") }) do
        AltStableConfig.raidEncounters = { ["Barrow Deeps@14"] = { names = names8, longest = bad } }
        local ok, got = pcall(T.bossNames, deeps(7 + 256, 9, 4))
        check("  a longer list with " .. label .. " names nothing", ok and got == nil, tostring(got))
        local ok2, list = pcall(T.raidBossList, T.matchRaid("barrow deeps"))
        check("    and the raid's name lists the eight", ok2 and list and #list == 8, tostring(list))
    end
    AltStableConfig.raidEncounters["Barrow Deeps@14"] = { names = names8, longest = names9, unstable = true }
    eq("  an unstable raid names nothing, either list", T.bossNames(deeps(7 + 256, 9, 4)), nil)
    -- The raid's name lists every boss a save has shown.
    AltStableConfig.raidEncounters = { ["Barrow Deeps@14"] = { names = names8, longest = names9 } }
    local list, ids = T.raidBossList(T.matchRaid("barrow deeps"))
    check("the raid's name lists the longer list", list and #list == 9 and list[9] == "Umbrinoth" and ids and ids[9] == 3488)
    AltStableConfig.raidEncounters = { ["Barrow Deeps@14"] = { names = names8 } }
    AltStableConfig.raidEncounters["Barrow Deeps@14"].unstable = true
    eq("an unstable list names nothing", T.bossNames(deeps(7)), nil)
    AltStableConfig.raidEncounters = { ["Barrow Deeps@1"] = { names = names8 } }
    eq("another difficulty's list is not used", T.bossNames(deeps(7)), nil)
    AltStableConfig.raidEncounters = nil
end

-- Two lockouts for the same raid at different difficulties: one row, one rule.
-- Without it, pairs() order decides, and it can change between refreshes.
do
    local a = { expires = 100, prog = 3, diff = 1 }
    local b = { expires = 200, prog = 1, diff = 2 }
    eq("the later reset wins", T.PreferLockout(a, b), b)
    eq("  whichever order they arrive in", T.PreferLockout(b, a), b)
    local c = { expires = 100, prog = 5, diff = 2 }
    eq("same reset: more progress wins", T.PreferLockout(a, c), c)
    local d = { expires = 100, prog = 3, diff = 3 }
    eq("same reset and progress: the lower difficulty", T.PreferLockout(a, d), a)
    eq("nothing to compare against", T.PreferLockout(nil, a), a)
end

-- ...and gather applies it: the core stores one field per difficulty, the grid
-- has one row per raid.
do
    AltStableDB["Player-Two-1"] = { guid = "Player-Two-1", name = "Twice", class = "MAGE", level = 60,
                                    ["si_Naxxramas@1"] = "1700086400|3|15|40|Normal",
                                    ["si_Naxxramas@2"] = "1700172800|1|15|40|Heroic" }
    local _, lk2 = T.gather()
    local kept = lk2["Player-Two-1"]["naxxramas"]
    eq("two difficulties collapse to the later reset", kept.expires, 1700172800)
    eq("  deterministically, not whichever pairs() saw last", kept.prog, 1)
    AltStableDB["Player-Two-1"] = nil
end

-- An expired lockout is not a lockout: left in the model it would keep a
-- low-level character in the columns, and an unknown raid in the Other rows,
-- showing nothing but dashes.
do
    AltStableDB["Player-Old-1"] = { guid = "Player-Old-1", name = "Lapsed", class = "MAGE", level = 30,
                                    ["si_Molten Core@1"] = (WoW.now - 60) .. "|7|10|40|Normal" }
    local chars3, lk4 = T.gather()
    eq("an expired lockout is dropped", lk4["Player-Old-1"], nil)
    local cols3 = T.columnsForView(chars3, lk4)
    local kept3 = false
    for _, c in ipairs(cols3) do if c.guid == "Player-Old-1" then kept3 = true end end
    check("  and stops holding a column open", not kept3)
    AltStableDB["Player-Old-1"] = nil
end

-- An open tab drops a save when it expires, without waiting for a scan.
do
    WoW.timers = {}
    T.ScheduleExpiryRefresh({ a = { mc = { expires = WoW.now + 600 } },
                              b = { zg = { expires = WoW.now + 120 } } })
    eq("a refresh is scheduled", #WoW.timers, 1)
    check("  at the soonest expiry", WoW.timers[1].delay >= 120 and WoW.timers[1].delay <= 122,
          tostring(WoW.timers[1].delay))
    WoW.timers = {}
    T.ScheduleExpiryRefresh({})
    eq("nothing to expire, nothing scheduled", #WoW.timers, 0)
end

-- The footer counts tracked characters, not visible columns (UI code, so this
-- reads the source).
do
    local src = io.open("Plugins/Instances/AltStableInstances.lua"):read("*a")
    -- The call site, not the definition: "ScheduleExpiryRefresh(lookup)" also
    -- matches "local function ScheduleExpiryRefresh(lookup)".
    local refreshBody = src:match("function AT_SI.Refresh%(%)(.-)\nend")
    check("a refresh schedules the next expiry",
          refreshBody ~= nil and refreshBody:find("ScheduleExpiryRefresh(lookup)", 1, true) ~= nil)
    check("the footer frame gets the backdrop template its theming needs",
          src:find('statsBar = CreateFrame("Frame", nil, panel, "BackdropTemplate")', 1, true) ~= nil)
    -- "The footer reports every tracked character" is checked by behaviour
    -- below (three alts, no column: "Characters tracked: 3 (0 shown)").
end

local cols = T.columnsForView(allChars, lookup)
local names = {}
for _, c in ipairs(cols) do names[#names + 1] = c.name end
eq("columns: level 60s plus anyone saved", table.concat(names, ","), "Raider,Alt,Saved Low")
check("a low-level character with no lockout is left out",
      not table.concat(names, ","):find("Leveller", 1, true))

local rows = T.buildDisplayRows(lookup)
local groups, raidRows = 0, 0
for _, r in ipairs(rows) do
    if r.isGroup then groups = groups + 1 else raidRows = raidRows + 1 end
end
eq("one group header", groups, 1)
-- The launch three, plus the returning raids someone is saved to (Molten Core
-- and Zul'Gurub in this fixture) - not the four nobody is.
do
    local shown = {}
    for _, r in ipairs(rows) do if r.raid then shown[#shown + 1] = r.raid.apiName end end
    eq("  the launch raids, then the returning ones someone is saved to", table.concat(shown, ","),
       "Barrow Deeps,Hyjal Summit,Onyxia's Lair,Molten Core,Zul'Gurub")
end

-- The column cap must not drop a saved character: they sort last (low level),
-- so a plain truncation would cut exactly the ones the filter exists to keep.
do
    local many, look = {}, { ["Player-Saved-1"] = { ["zul'gurub"] = { prog = 1 } } }
    many[1] = { guid = "Player-Saved-1", name = "Bank Alt", level = 30, ilvl = 20 }
    for i = 1, 60 do
        many[#many + 1] = { guid = "Player-F-" .. i, name = "Filler" .. i, level = 60, ilvl = 100 }
    end
    local capped = T.columnsForView(many, look)
    eq("columns are capped", #capped, 40)
    local kept = false
    for _, c in ipairs(capped) do if c.guid == "Player-Saved-1" then kept = true end end
    check("the saved low-level character survives the cap", kept)
end

-- A lockout the catalogue doesn't know still shows, under "Other".
AltStableDB["Player-E-1"] = { guid = "Player-E-1", name = "Explorer", class = "DRUID", level = 60,
                              ["si_Some New Raid@1"] = "1700086400|1|5|20|Normal" }
local _, lookup2 = T.gather()
local rows2 = T.buildDisplayRows(lookup2)
local other, otherRow = false, nil
for _, r in ipairs(rows2) do
    if r.isGroup and r.key == "other" then other = true end
    if r.raid and r.raid.isOther then otherRow = r.raid.display end
end
check("an unknown lockout gets an Other group", other)
eq("  and its own row", otherRow, "Some New Raid")

-- Those rows are sorted and bounded: the panel has no vertical scroller, so an
-- unbounded list would run under the stats bar with no way to reach it.
do
    AltStableDB = { ["Player-F-1"] = { guid = "Player-F-1", name = "Finder", class = "MAGE", level = 60 } }
    for i = 1, 14 do
        AltStableDB["Player-F-1"]["si_Zone " .. string.char(90 - i) .. "@1"] = "1700086400|1|5|20|Normal"
    end
    local _, lk3 = T.gather()
    local rows3 = T.buildDisplayRows(lk3)
    local others, label = {}, nil
    for _, r in ipairs(rows3) do
        if r.isGroup and r.key == "other" then label = r.label end
        if r.raid and r.raid.isOther then others[#others + 1] = r.raid.display end
    end
    eq("the Other rows are bounded", #others, 10)
    check("  the header says how many there are", label and label:find("10 of 14", 1, true) ~= nil, label)
    local sorted = true
    for i = 2, #others do if others[i - 1] > others[i] then sorted = false end end
    check("  and they are in a stable, sorted order", sorted, table.concat(others, ","))
end

-- Collapsing hides a group's rows, and the state is remembered.
T.toggleCollapse("vanilla")
check("a collapsed group is remembered", T.isCollapsed("vanilla"))
local collapsed = T.buildDisplayRows(lookup)
local shown = 0
for _, r in ipairs(collapsed) do if not r.isGroup then shown = shown + 1 end end
eq("  and its raids are hidden", shown, 0)
T.toggleCollapse("vanilla")
check("expanding brings them back", not T.isCollapsed("vanilla"))

------------------------------------------------------------
-- The grid's own palette comes from the skin (#97)
------------------------------------------------------------
-- This suite has never built a panel - it is pure logic - so every colour this
-- plugin paints has been unasserted, which is how a column header shipped
-- darker than the rows it labels. A panel is buildable here with a stand-in for
-- the sheet, and that is cheaper than a third PR that names the gap again.
do
    AltStable.LAYOUT = AltStable.LAYOUT or {}
    AltStable.LAYOUT.TITLE_H       = AltStable.LAYOUT.TITLE_H or 30
    AltStable.LAYOUT.SIDEBAR_WIDTH = AltStable.LAYOUT.SIDEBAR_WIDTH or 230
    AltStable.LAYOUT.FOOTER_HEIGHT = AltStable.LAYOUT.FOOTER_HEIGHT or 22

    local main = CreateFrame("Frame", "AltStableSheet", UIParent)
    main:SetSize(1000, 600)
    for _, key in ipairs({ "bodyScroll", "frozenScroll", "headerScroll",
                           "frozenHeader", "hScrollBar", "totalsBar" }) do
        main[key] = CreateFrame("Frame", nil, main)
    end

    -- Anchored beside the sidebar's edge through the sheet's helper (#150), so
    -- it follows a collapse. Declining here keeps the fixed-offset fallback.
    local besideSidebar
    AltStable.AnchorBesideSidebar = function(region) besideSidebar = region; return false end
    local ok, err = pcall(plugin.OnActivate, main)
    check("the Raids panel builds", ok, tostring(err))
    check("the panel anchors beside the sidebar's edge (#150)", besideSidebar ~= nil)
    check("  and re-lays out when the window changes size", type(plugin.OnResize) == "function")
    AltStable.AnchorBesideSidebar = nil
    if ok then
        local hdr = T.HeaderBG and T.HeaderBG()
        check("  and has a column header", hdr ~= nil)
        if hdr and hdr._colorTexture then
            local want = { AltStable.SkinCardColor() }
            local got = hdr._colorTexture
            local same = true
            for i = 1, 4 do if got[i] ~= want[i] then same = false end end
            check("  painted with the skin's card, not a literal", same,
                  table.concat(got, ","))
            -- The failure this closes: a header DARKER than the rows it
            -- labels. Against a band that was actually PAINTED - comparing it
            -- to the same helper that painted the header is equal by
            -- construction and says nothing about the ordering.
            local firstBand
            for _, b in ipairs(T.Bands() or {}) do
                if b.row and b.row._colorTexture then firstBand = b.row; break end
            end
            check("  there is a painted row band to compare against", firstBand ~= nil)
            if firstBand then
                check("  and the header is no darker than one",
                      got[1] >= firstBand._colorTexture[1],
                      ("header %s vs band %s"):format(got[1], firstBand._colorTexture[1]))
            end
        end

        -- The bands and group headers are only painted once there are rows to
        -- paint, which depends on lockout data this suite does not create - so
        -- whichever exist are checked, and the count is reported rather than
        -- assumed.
        local painted = 0
        for _, band in ipairs(T.Bands() or {}) do
            if band.row and band.row._colorTexture then
                painted = painted + 1
                local want = { AltStable.SkinCardColor() }
                check("a row band is the skin's card",
                      band.row._colorTexture[1] == want[1]
                      and band.row._colorTexture[4] == want[4],
                      table.concat(band.row._colorTexture, ","))
            end
        end
        for _, gh in ipairs(T.Groups() or {}) do
            if gh.bg and gh.bg._colorTexture then
                local want = { AltStable.SkinCardGroupColor() }
                check("a group header is the skin's",
                      gh.bg._colorTexture[1] == want[1],
                      table.concat(gh.bg._colorTexture, ","))
            end
        end
        check("at least the header was painted", hdr ~= nil)

        -- Hovering a cell names each boss, killed or not (#17).
        do
            local guid = "Player-Hover-1"
            AltStableDB[guid] = { guid = guid, name = "Delver Hover", class = "MAGE", level = 60, ilvl = 70,
                                  ["si_Onyxia's Lair@1"] = (WoW.now + 86400) .. "|1|1|40|Normal",
                                  ["si_boss_Onyxia's Lair@1"] = "1",
                                  ["si_Hyjal Summit@1"] = (WoW.now + 86400) .. "|0|2|20|Normal" }
            AltStableConfig.raidEncounters = { ["Onyxia's Lair@1"] = { names = { "Onyxia" } } }
            T.Refresh()
            local onyCell, hyjalCell
            for _, col in pairs(T.Cells() or {}) do
                for _, cell in pairs(col) do
                    local d = cell.info
                    if d and d.charName == "Delver Hover" then
                        if d.raidName == "Onyxia's Lair" then onyCell = cell end
                        if d.raidName == "Hyjal Summit" then hyjalCell = cell end
                    end
                end
            end
            check("the saved character has an Onyxia cell", onyCell ~= nil)
            if onyCell then
                WoW.tooltipLines = {}
                onyCell:GetScript("OnEnter")(onyCell)
                local text = table.concat(WoW.tooltipLines, " / ")
                check("  hovering it names the boss as killed", text:find("Onyxia|Killed", 1, true), text)
                eq("  with its portrait", T.TipArt().icons[1]:IsShown() and T.TipArt().icons[1]._portrait, 8570)
                GameTooltip:GetScript("OnTooltipCleared")(GameTooltip)
            end
            if hyjalCell then
                WoW.tooltipLines = {}
                hyjalCell:GetScript("OnEnter")(hyjalCell)
                local text = table.concat(WoW.tooltipLines, " / ")
                check("a raid with no learned names shows progress only",
                      text:find("Progress: 0/2", 1, true) and not text:find("|Killed", 1, true)
                      and not text:find("Not killed", 1, true), text)
            end
            AltStableDB[guid], AltStableConfig.raidEncounters = nil, nil
        end

        -- The footer counts every save, not the rows drawn (#431): folded,
        -- past the columns, past the Other rows.
        do
            local held = AltStableDB
            AltStableDB = { ["Player-Foot-1"] = { guid = "Player-Foot-1", name = "Footer", class = "MAGE", level = 60,
                                                  ["si_Molten Core@1"] = (WoW.now + 86400) .. "|3|10|40|Normal" } }
            local function footer()
                T.Refresh()
                return T.StatsText() or ""
            end
            local open = footer()
            check("#431: one save, 3/10 bosses", open:find("Active saves:|r 1 ", 1, true) ~= nil
                  and open:find("3/10", 1, true) ~= nil, open)
            T.toggleCollapse("vanilla")
            local folded = footer()
            T.toggleCollapse("vanilla")
            check("  the same with its group folded", folded:find("Active saves:|r 1 ", 1, true) ~= nil
                  and folded:find("3/10", 1, true) ~= nil, folded)
            AltStableDB = {}
            for i = 1, 41 do
                local g = ("Player-Foot-%02d"):format(i)
                AltStableDB[g] = { guid = g, name = "Footer" .. i, class = "MAGE", level = 60,
                                   ["si_Molten Core@1"] = (WoW.now + 86400) .. "|1|10|40|Normal" }
            end
            local many = footer()
            -- Codex on #692: a 42nd character, ranked past the 40 columns, is the
            -- only one saved to Onyxia. Its row shows that reset, not a dash; of
            -- two such saves, the earlier one.
            AltStableDB["Player-Foot-42"] = { guid = "Player-Foot-42", name = "Footer42", class = "MAGE", level = 50,
                ["si_Onyxia's Lair@1"] = (WoW.now + 7200) .. "|1|1|40|Normal" }
            AltStableDB["Player-Foot-43"] = { guid = "Player-Foot-43", name = "Footer43", class = "MAGE", level = 49,
                ["si_Onyxia's Lair@1"] = (WoW.now + 3600) .. "|1|1|40|Normal" }
            T.Refresh()
            local onyReset
            for _, rc in ipairs(T.SI.resetCells) do
                if rc:IsShown() and rc.raidName and rc.raidName:find("Onyxia", 1, true) then onyReset = rc end
            end
            check("  a raid saved only past the column cap shows its reset",
                  onyReset and onyReset.expires == WoW.now + 3600, onyReset and tostring(onyReset.expires))
            AltStableDB["Player-Foot-42"], AltStableDB["Player-Foot-43"] = nil, nil
            check("  41 saved characters, more than the columns: 41 saves", many:find("Active saves:|r 41 ", 1, true) ~= nil
                  and many:find("41/410", 1, true) ~= nil, many)
            AltStableDB = { ["Player-Foot-1"] = { guid = "Player-Foot-1", name = "Footer", class = "MAGE", level = 60 } }
            for i = 1, 14 do
                AltStableDB["Player-Foot-1"]["si_Zone " .. string.char(90 - i) .. "@1"] = (WoW.now + 86400) .. "|1|2|20|Normal"
            end
            local others = footer()
            check("  14 Other lockouts, more than its rows: 14 saves", others:find("Active saves:|r 14 ", 1, true) ~= nil
                  and others:find("14/28", 1, true) ~= nil, others)
            AltStableDB["Player-Foot-1"]["si_Molten Core@1"] = (WoW.now - 60) .. "|5|10|40|Normal"
            local expired = footer()
            check("  an expired lockout is not counted", expired:find("Active saves:|r 14 ", 1, true) ~= nil, expired)
            AltStableDB = held
            T.Refresh()
        end

        -- Hovering a raid's name lists its bosses: the achievement's list
        -- until a lockout teaches the client's own.
        do
            local held = AltStableDB
            AltStableDB = {}
            T.Refresh()
            local hyjalHit
            for _, b in ipairs(T.Bands() or {}) do
                if b.hit and b.hit:IsShown() and b.hit.raid and b.hit.raid.apiName == "Hyjal Summit" then
                    hyjalHit = b.hit
                end
            end
            check("each raid's name can be hovered", hyjalHit ~= nil)
            if hyjalHit then
                WoW.tooltipLines = {}
                hyjalHit:GetScript("OnEnter")(hyjalHit)
                eq("  the raid's name first", WoW.tooltipLines[1], "Hyjal Summit")
                eq("  then how many", WoW.tooltipLines[2], "13 bosses")
                eq("  and each of them, after a blank for the portrait",
                   (WoW.tooltipLines[15] or ""):gsub("^|T[^|]*spacer:16:16|t ", "at "), "at Nythus the Dreambound")
                local art, shown = T.TipArt(), 0
                for _, t in ipairs(art.icons) do if t:IsShown() then shown = shown + 1 end end
                eq("  a portrait each", shown, 13)
                eq("  the first is Bandalar's", art.icons[1]._portrait, 136071)
                eq("  the last Nythus's", art.icons[13]._portrait, 137726)
                local _, on = art.icons[13]:GetPoint(1)
                check("  on its own line", on ~= nil and on == GameTooltip:GetLeftLine(15))
                -- The tooltip is everyone's: nothing of ours stays on its next owner.
                GameTooltip:GetScript("OnTooltipCleared")(GameTooltip)
                local left = 0
                for _, t in ipairs(art.icons) do if t:IsShown() or t:GetNumPoints() > 0 then left = left + 1 end end
                eq("  all put away when the tooltip is cleared", left, 0)
                hyjalHit:GetScript("OnEnter")(hyjalHit)
                eq("  and reused by the next hover", #art.icons, 13)
                GameTooltip:GetScript("OnTooltipCleared")(GameTooltip)
            end
            local hyjal = T.RAIDS[2]
            AltStableConfig.raidEncounters = { ["Hyjal Summit@14"] = { names = { "Learned A", "Learned B" } } }
            eq("a learned list wins over the achievement's", T.raidBossList(hyjal)[1], "Learned A")
            eq("  a list of another length gets no portraits", select(2, T.raidBossList(hyjal)), nil)
            AltStableConfig.raidEncounters["Hyjal Summit@14"].unstable = true
            eq("  unless it is unstable", T.raidBossList(hyjal)[1], "Bandalar")
            AltStableConfig.raidEncounters = { ["Barrow Deeps@14"] = { names = { "Elsewhere" } } }
            eq("  and only its own raid's", T.raidBossList(hyjal)[1], "Bandalar")
            AltStableConfig.raidEncounters = { ["Hyjal Summit@14"] = { names = {} } }
            eq("  and never an empty one", T.raidBossList(hyjal)[1], "Bandalar")
            AltStableConfig.raidEncounters = nil
            eq("a raid with no list at all: none", T.raidBossList({ apiName = "Somewhere", isOther = true }), nil)
            -- A returning raid's row comes and goes: its hover area with it.
            local function mc(on)
                AltStableDB = on and { ["Player-MC-1"] = { guid = "Player-MC-1", name = "Firelord", class = "MAGE",
                    level = 60, ["si_Molten Core@1"] = (WoW.now + 86400) .. "|1|10|40|Normal" } } or {}
                T.Refresh()
                local b = (T.Bands() or {})[4]
                return b and b.hit
            end
            local hit4 = mc(true)
            check("a returning raid's row can be hovered", hit4 and hit4:IsShown() and hit4.raid.apiName == "Molten Core")
            hit4 = mc(false)
            check("  its hover area goes with the row", hit4 and not hit4:IsShown())
            hit4 = mc(true)
            check("  and comes back with it", hit4 and hit4:IsShown())
            AltStableDB = held
            T.Refresh()
        end

        -- Nobody level 60 and nobody saved: the raids still show (owner's
        -- call), with a word where the columns will go.
        do
            local held = AltStableDB
            AltStableDB = { ["Player-Low-1"] = { guid = "Player-Low-1", name = "Low Alt", class = "MAGE", level = 18 } }
            T.Refresh()
            local shownBands, withArt = 0, 0
            for _, b in ipairs(T.Bands() or {}) do
                if b.row and b.row:IsShown() then shownBands = shownBands + 1 end
                if b.art and b.art:IsShown() then withArt = withArt + 1 end
            end
            eq("no columns yet: the three launch raids still show", shownBands, 3)
            eq("  each with its art", withArt, 3)
            eq("  and a word where the columns go: why, from the count (#534)", T.EmptyText(),
               "Your tracked character is not level 60 yet.")
            eq("  the footer says nobody is saved", (T.StatsText() or ""):match("^No active raid lockouts%.") ~= nil, true)
            local rc1 = T.SI.resetCells[1]
            check("  a dash where no reset is known", rc1 and rc1:IsShown() and rc1.text:GetText() == "|cff666666\226\128\148|r",
                  rc1 and tostring(rc1.text:GetText()))
            -- ...inside the window: its width counts the word (review of #223).
            local askedW
            local realReq = AltStable.RequestWindowSize
            AltStable.RequestWindowSize = function(w) askedW = w end
            T.Refresh()
            AltStable.RequestWindowSize = realReq
            local need = AltStable.LAYOUT.SIDEBAR_WIDTH + 1 + 12 + 190 + 92 + 40 + 20 + 12   -- stub width 40
            check("  and the window is wide enough for it", askedW and askedW >= need,
                  tostring(askedW) .. " < " .. need)
            AltStableDB = {}
            T.Refresh()
            eq("no characters at all says so", T.EmptyText(), "No characters tracked yet.")
            AltStableDB = {
                ["Player-Low-1"] = { guid = "Player-Low-1", name = "Low Alt", class = "MAGE", level = 18 },
                ["Player-Low-2"] = { guid = "Player-Low-2", name = "Lower Alt", class = "MAGE", level = 9 },
                ["Player-Low-3"] = { guid = "Player-Low-3", name = "Lowest Alt", class = "MAGE", level = 2 },
            }
            T.Refresh()
            eq("three below 60: the count in words", T.EmptyText(), "None of your 3 tracked characters is level 60 yet.")
            check("  the footer counts every tracked character, not the columns",
                  (T.StatsText() or ""):find("Characters tracked:|r 3 (0 eligible)", 1, true) ~= nil, T.StatsText())
            local tip = T.SI.footerTip
            WoW.tooltipLines = {}
            tip:GetScript("OnEnter")(tip)
            check("  and says who gets a column on hover (#702)",
                  table.concat(WoW.tooltipLines, " "):find("at level 60, and for any with a raid lockout", 1, true) ~= nil,
                  table.concat(WoW.tooltipLines, " "))
            tip:GetScript("OnLeave")(tip)
            AltStableDB = { ["Player-Max-1"] = { guid = "Player-Max-1", name = "Max Alt", class = "MAGE", level = 60 } }
            T.Refresh()
            eq("a level-60 column takes the word away", T.EmptyText(), nil)
            check("  a column with no save: the footer says so in words",
                  (T.StatsText() or ""):find("^No active raid lockouts%.%s+|cffffd100Characters tracked:|r 1$") ~= nil, T.StatsText())
            WoW.tooltipLines = {}
            tip:GetScript("OnEnter")(tip)
            eq("  everyone has a column: no rule to explain", #WoW.tooltipLines, 0)
            -- The mouse resting on the footer while a refresh changes it
            -- (Codex on #712).
            local function low(n)
                for i = 1, 3 do
                    AltStableDB["Player-Rest-" .. i] = i <= n
                        and { guid = "Player-Rest-" .. i, name = "Rest " .. i, class = "MAGE", level = 10 } or nil
                end
                WoW.tooltipLines = {}
                T.Refresh()
                return table.concat(WoW.tooltipLines, " ")
            end
            check("  a low alt arrives under the resting mouse: the rule shows",
                  low(1):find("at level 60", 1, true) ~= nil and GameTooltip:IsOwned(tip))
            low(0)
            check("  it goes: the rule's tooltip too", not GameTooltip:IsOwned(tip))
            low(1)
            check("  and back: shown again", GameTooltip:IsOwned(tip))
            tip:GetScript("OnLeave")(tip)
            check("  the mouse gone: no tooltip", not GameTooltip:IsOwned(tip))
            low(2)
            check("  nor from a refresh after that", not GameTooltip:IsOwned(tip))
            tip:GetScript("OnEnter")(tip)
            tip:GetScript("OnHide")(tip)
            check("  hidden under the mouse: no tooltip left", not GameTooltip:IsOwned(tip))
            low(1)
            check("    nor from a refresh while it is hidden", not GameTooltip:IsOwned(tip))
            local other = CreateFrame("Frame")
            GameTooltip:SetOwner(other, "ANCHOR_TOP")
            GameTooltip:Show()
            low(0)
            check("  another frame's tooltip is left alone", GameTooltip:IsOwned(other))
            GameTooltip:Hide()
            -- A link's tooltip put up while the mouse rests here (Codex on #722).
            low(1)
            tip:GetScript("OnEnter")(tip)
            GameTooltip:SetOwner(other, "ANCHOR_TOP")
            GameTooltip:Show()
            low(2)
            check("  also with the mouse here and a rule to show", GameTooltip:IsOwned(other))
            GameTooltip:Hide()
            low(1)
            check("    once that one is gone: the rule again", GameTooltip:IsOwned(tip))
            check("      with its words", low(2):find("at level 60", 1, true) ~= nil)
            low(0)
            GameTooltip:Hide()
            -- Past the 40-column cap: eligible is counted before it.
            local lots = {}
            for i = 1, 42 do
                local g = "Player-Max-" .. i
                lots[g] = { guid = g, name = "Max " .. i, class = "MAGE", level = 60 }
            end
            lots["Player-Low-1"] = { guid = "Player-Low-1", name = "Low Alt", class = "MAGE", level = 18 }
            AltStableDB = lots
            T.Refresh()
            check("  more than the cap: both counts", (T.StatsText() or ""):find(
                  "Characters tracked:|r 43 (42 eligible, 40 shown)", 1, true) ~= nil, T.StatsText())
            AltStableDB = held
            T.Refresh()
        end

        -- Sized through the sheet's request (#150), so a maximized window
        -- stays maximized; and measured from the sidebar as it is now, so a
        -- collapsed one asks for less.
        local asked
        local realReq = AltStable.RequestWindowSize
        AltStable.RequestWindowSize = function(w, h) asked = { w, h } end
        plugin.OnResize()
        check("the Raids tab sizes the window through the request", asked ~= nil)
        check("  and says so, so a geometry animation lays it out before measuring",
              plugin.sizesWindow == true)
        check("  and keeps its own size: fixed-width columns, no resize grip (#222)",
              plugin.fixedSize == true)
        local fullW = asked and asked[1]
        AltStable.LAYOUT.SIDEBAR_WIDTH = 56
        plugin.OnResize()
        eq("  narrower by what a collapsed sidebar gives back, down to its floor",
           asked and asked[1], fullW and math.max(fullW - 174, 560))
        check("  and narrower at all", asked and fullW and asked[1] < fullW)
        AltStable.LAYOUT.SIDEBAR_WIDTH = 230
        AltStable.RequestWindowSize = realReq
    end
end

-- #703: a window the screen clamped shows the columns that fit and scrolls
-- the rest, instead of leaving them past its edge (Raid Performance's rule).
do
    local p = T.Panel()
    check("#703: the Raids panel was built", p ~= nil)
    if p then
        local held = AltStableDB
        local function chars(n)
            local db = {}
            for i = 1, n do
                local g = "Player-Room-" .. i
                db[g] = { guid = g, name = "Room " .. i, class = "MAGE", level = 60 }
            end
            return db
        end
        local asked
        local realReq = AltStable.RequestWindowSize
        AltStable.RequestWindowSize = function(w, h) asked[#asked + 1] = { w, h } end
        local FROZEN = 12 + 190 + 92          -- PAD_X + raid name + reset
        local function room(cols) return FROZEN + cols * 58 + 12 end

        AltStableDB = chars(12)
        p._GetWidth = room(12)
        asked = {}
        T.Refresh()
        eq("room for all twelve: twelve columns", T.ColScroll():GetWidth(), 12 * 58)
        eq("  no sideways bar", T.HBar():IsShown(), false)
        eq("  one request", #asked, 1)
        local want = asked[1]

        p._GetWidth = room(5)
        asked = {}
        T.Refresh()
        eq("a clamped window: the five that fit", T.ColScroll():GetWidth(), 5 * 58)
        check("  inside the panel", FROZEN + T.ColScroll():GetWidth() <= p._GetWidth - 12)
        check("  the rest sideways", T.HBar():IsShown())
        local _, max = T.HBar():GetMinMaxValues()
        eq("  the bar reaches the twelfth column", max, 7 * 58)
        eq("  the same width asked for", asked[1] and asked[1][1], want[1])
        eq("  then again with room for the bar", #asked, 2)
        eq("    at the same width", asked[2] and asked[2][1], want[1])
        eq("    and the bar's height more", asked[2] and asked[2][2], want[2] + 14)
        p._GetWidth = room(5) - 1
        T.Refresh()
        eq("one unit less: four", T.ColScroll():GetWidth(), 4 * 58)

        -- Codex on the plan: scrolled to the end, then room again - the first
        -- columns come back into view.
        -- (The stub's GetHorizontalScroll is always 0: record what is set.)
        local cs, setH = T.ColScroll(), nil
        local realSet = cs.SetHorizontalScroll
        cs.SetHorizontalScroll = function(self, v) setH = v; return realSet(self, v) end
        T.HBar():SetValue(max)
        T.Refresh()
        eq("scrolled to the end", setH, max)
        p._GetWidth = room(12)
        T.Refresh()
        eq("room again: twelve columns", T.ColScroll():GetWidth(), 12 * 58)
        eq("  no bar", T.HBar():IsShown(), false)
        eq("  scrolled back to the first", setH, 0)
        eq("  and the bar with it", T.HBar():GetValue(), 0)
        cs.SetHorizontalScroll = realSet

        -- Past twelve, the request already has the bar: no second one.
        AltStableDB = chars(14)
        p._GetWidth = room(5)
        asked = {}
        T.Refresh()
        eq("fourteen in room for five: five", T.ColScroll():GetWidth(), 5 * 58)
        eq("  one request, the bar already in it", #asked, 1)
        local _, max14 = T.HBar():GetMinMaxValues()
        eq("  the bar reaches the fourteenth", max14, 9 * 58)

        -- Codex on #735: a panel narrower than one column is real (the
        -- Character window's drawer leaves 343): the part that fits, scrolling.
        AltStableDB = chars(12)
        p._GetWidth = 343
        asked = {}
        T.Refresh()
        local part = 343 - FROZEN - 12
        eq("a drawer under one column: the part that fits", T.ColScroll():GetWidth(), part)
        check("  the rest sideways", T.HBar():IsShown())
        local _, maxN = T.HBar():GetMinMaxValues()
        eq("  the bar reaches the twelfth column", maxN, 12 * 58 - part)
        eq("  with room for the bar asked", #asked, 2)
        AltStableDB = chars(1)
        asked = {}
        T.Refresh()
        check("one character in the drawer: its part scrolls too", T.HBar():IsShown())
        eq("  with room for the bar asked", #asked, 2)
        AltStableDB = chars(12)
        p._GetWidth = 0
        T.Refresh()
        eq("a panel with no width yet: no limit", T.ColScroll():GetWidth(), 12 * 58)

        p._GetWidth = nil
        AltStable.RequestWindowSize = realReq
        AltStableDB = held
        T.Refresh()
    end
end

-- #435: redraws asked for by data are coalesced, and none while the sheet is
-- closed (the window hidden, the tab still active); one when it shows again.
do
    local SI, p = T.SI, T.Panel()
    check("#435: the Raids panel was built", p ~= nil)
    if p then
        local win = p:GetParent()
        local realSheet = AltStable.RefreshSheet
        if not SI._refreshHooked then AltStable.RefreshSheet = function() end end
        pcall(plugin.OnActivate, win)
        win:Show()
        local real, n = SI.Refresh, 0
        SI.Refresh = function(...) n = n + 1; return real(...) end
        WoW.flushTimers()
        n = 0
        for _ = 1, 40 do AltStable.RefreshSheet() end
        eq("#435: 40 sheet refreshes in a frame: no redraw yet", n, 0)
        WoW.flushTimers()
        eq("  one Raids redraw on the next frame", n, 1)
        win:Hide()
        n = 0
        for _ = 1, 40 do AltStable.RefreshSheet() end
        WoW.flushTimers()
        eq("  the sheet closed: none", n, 0)
        win:Show()
        eq("  shown again: one", n, 1)
        win:Hide()
        win:Show()
        eq("  closed and opened with nothing new: none", n, 1)
        -- The sheet's refresh finishing a window animation redraws the panel
        -- itself (OnResize): that draw is the one (Codex review of #469).
        local heldSheet = AltStable.RefreshSheet
        SI._refreshHooked = nil
        AltStable.RefreshSheet = function() SI.Refresh() end
        pcall(plugin.OnActivate, win)
        WoW.flushTimers()
        n = 0
        AltStable.RefreshSheet()
        WoW.flushTimers()
        eq("a sheet refresh that redraws on resize: one draw in all", n, 1)
        AltStable.RefreshSheet = heldSheet
        -- A save expiring while the sheet is closed waits for it to show.
        win:Hide()
        n = 0
        T.ScheduleExpiryRefresh({ a = { mc = { expires = WoW.now + 5 } } })
        WoW.now = WoW.now + 10
        WoW.flushTimers()
        eq("a save expiring with the sheet closed: no redraw", n, 0)
        win:Show()
        eq("  one when it shows", n, 1)
        WoW.flushTimers()
        SI.Refresh = real
        pcall(plugin.OnDeactivate, win)
        n = 0
        AltStable.RefreshSheet()
        WoW.flushTimers()
        eq("a closed tab: no redraw", n, 0)
        AltStable.RefreshSheet = realSheet
    end
end

WoW.finish("test_instances", passed, failed)
