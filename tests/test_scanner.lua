------------------------------------------------------------
-- test_scanner.lua — the struct-returning API ports.
--
-- These are the two conversions that fail SILENTLY if they are wrong.
-- `C_SkillInfo.GetSkillLineInfo` and `C_Reputation.GetFactionDataByIndex` each
-- return one struct where the Classic globals returned a tuple, so
-- destructuring positionally records nothing at all — indistinguishable from a
-- character that genuinely has no professions and no faction standings.
--
-- So these assert that data ARRIVES, not merely that nothing threw.
--
--   & 'C:\Program Files (x86)\Lua\5.1\lua.exe' tests\test_scanner.lua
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

WoW.reset()
AltStable = AltStable or {}
dofile("Compat.lua")

-- Scanner.lua and Reputations.lua capture their aliases at load time, so
-- AltStable.API must exist before they are loaded.
dofile("Scanner.lua")
dofile("Reputations.lua")

------------------------------------------------------------
-- Skills: struct fields, headers skipped, dynamic maxRank
------------------------------------------------------------

WoW.skillLines = {
    { name = "Class Skills",  isHeader = true,  rank = 0,   maxRank = 0,   skillID = 7 },
    { name = "Discipline",    isHeader = false, rank = 1,   maxRank = 1,   skillID = 613 },
    { name = "Weapon Skills", isHeader = true,  rank = 0,   maxRank = 0,   skillID = 6 },
    { name = "Defense",       isHeader = false, rank = 8,   maxRank = 15,  skillID = 95 },
    { name = "Fishing",       isHeader = false, rank = 42,  maxRank = 150, skillID = 356 },
    { name = "Cooking",       isHeader = false, rank = 77,  maxRank = 150, skillID = 185 },
    { name = "First Aid",     isHeader = false, rank = 91,  maxRank = 150, skillID = 129 },
    { name = "Riding",        isHeader = false, rank = 75,  maxRank = 75,  skillID = 762 },
    { name = "Herbalism",     isHeader = false, rank = 47,  maxRank = 300, skillID = 182 },
    { name = "Alchemy",       isHeader = false, rank = 120, maxRank = 300, skillID = 171 },
}

local char = {}
AltStable.ScanSkills(char)

eq("fishing rank", char.fishing, 42)
eq("fishing max", char.fishingMax, 150)
eq("cooking rank", char.cooking, 77)
eq("first aid rank", char.firstAid, 91)
eq("riding rank", char.riding, 75)

eq("primary profession 1 name", char.prof1, "Herbalism")
eq("  its rank", char.prof1Skill, 47)
eq("  its max", char.prof1Max, 300)
eq("primary profession 2 name", char.prof2, "Alchemy")
eq("  its rank", char.prof2Skill, 120)

eq("flat prof_ field", char.prof_Herbalism, 47)
eq("flat profmax_ field", char.profmax_Alchemy, 300)

-- Headers carry rank 0 and would overwrite real values if not skipped.
eq("header rows are skipped", char.prof_ClassSkills, nil)
check("no field named for a header", char["prof_Class Skills"] == nil)

-- maxRank is dynamic for weapon/defense skills (5 x level), so it must be read
-- per line rather than assumed to be a cap.
eq("defense maxRank read per line, not assumed", char.prof_Defense, nil,
   "Defense is not a primary profession, so it must not create a prof_ field")

-- The regression this replaces: a positional read yields nil for every field,
-- so nothing is recorded and it looks like a character with no skills.
local char2 = {}
local realGet = C_SkillInfo.GetSkillLineInfo
C_SkillInfo.GetSkillLineInfo = function(i)
    -- Simulate the OLD tuple contract to prove the test would catch a revert.
    local s = WoW.skillLines[i]
    if not s then return end
    return s.name, s.isHeader, nil, s.rank, nil, nil, s.maxRank
end
-- Scanner captured the alias at load, so reload it against the tuple stub.
dofile("Compat.lua"); dofile("Scanner.lua")
AltStable.ScanSkills(char2)
-- Nothing read: the fields hold the reset values (the list was there, so the
-- reset ran), and no profession field at all was written.
check("a tuple-shaped API records nothing (proves the assertions bite)",
      char2.fishing == 0 and char2.prof1 == "" and char2.prof_Alchemy == nil,
      "fishing=" .. tostring(char2.fishing) .. " prof1=" .. tostring(char2.prof1))
C_SkillInfo.GetSkillLineInfo = realGet
dofile("Compat.lua"); dofile("Scanner.lua")

------------------------------------------------------------
-- Skills by ID (#177): twin lines, other clients' names
------------------------------------------------------------
-- Measured on 1.60.1.70205 (owner, three characters): every profession is listed
-- TWICE under one name - its base line and a 29xx line - in either order, with
-- the same rank and max. By name, prof1 and prof2 were one profession and the
-- second was lost; on a French client nothing matched at all.
local function line(name, id, rank, max)
    return { name = name, isHeader = false, rank = rank, maxRank = max, skillID = id }
end
-- Headers carry a skillID on Forever too (Class Skills is 7, measured above).
local function header(name, id) return { name = name, isHeader = true, rank = 0, maxRank = 0, skillID = id } end

-- The first character, as measured.
WoW.skillLines = {
    header("Class Skills", 7), line("Discipline", 613, 1, 1),
    header("Professions", 11),
    line("Enchanting", 333, 3, 75), line("Enchanting", 2940, 3, 75),
    line("Tailoring", 2948, 32, 75), line("Tailoring", 197, 32, 75),
    header("Secondary Skills", 9),
    line("Cooking", 2939, 3, 75), line("Cooking", 185, 3, 75),
    line("First Aid", 129, 1, 75), line("First Aid", 2942, 1, 75),
    line("Fishing", 356, 1, 75), line("Fishing", 2943, 1, 75),
    header("Weapon Skills", 6), line("Defense", 95, 33, 45),
}
local twins = {}
AltStable.ScanSkills(twins)
eq("twin lines: the first profession", twins.prof1, "Enchanting")
eq("  and the SECOND is the other one, not its twin", twins.prof2, "Tailoring")
eq("  with its rank", twins.prof2Skill, 32)
eq("  both flat fields", tostring(twins.prof_Enchanting) .. "/" .. tostring(twins.prof_Tailoring), "3/32")
eq("  the secondaries", twins.cooking .. "/" .. twins.firstAid .. "/" .. twins.fishing, "3/1/1")

-- A French client: the same IDs, other names - and the 29xx twin first, as on
-- the second character. The fields stay keyed by the English names.
WoW.skillLines = {
    header("Métiers", 11),
    line("Enchantement", 2940, 5, 75), line("Enchantement", 333, 5, 75),
    line("Herboristerie", 182, 27, 75), line("Herboristerie", 2944, 27, 75),
    line("Compréhension", 3012, 7, 45),
    header("Compétences secondaires", 9),
    line("Cuisine", 2939, 6, 75), line("Cuisine", 185, 6, 75),
    line("Secourisme", 129, 1, 75), line("Pêche", 356, 1, 75),
    line("Monte", 762, 75, 75),
}
local fr = {}
AltStable.ScanSkills(fr)
eq("frFR: professions by ID, under the English names", tostring(fr.prof1) .. "+" .. tostring(fr.prof2), "Enchanting+Herbalism")
eq("  flat fields", tostring(fr.prof_Enchanting) .. "/" .. tostring(fr.prof_Herbalism), "5/27")
eq("  secondaries and riding", tostring(fr.cooking) .. "/" .. tostring(fr.firstAid) .. "/"
   .. tostring(fr.fishing) .. "/" .. tostring(fr.riding), "6/1/1/75")
check("  a line that is no profession makes no field", fr["prof_Compréhension"] == nil and fr.prof_Comprehension == nil)

-- Not every ID was measured on this list (Alchemy, Blacksmithing, Engineering,
-- Mining, Riding). On an English client a line whose ID is not in the table
-- still counts by its name, as it did before (#181 review), and its 29xx twin
-- is not counted again. A header named like a skill marks nothing as seen.
WoW.skillLines = {
    header("Riding", 9),                                      -- a header, not the skill
    line("Riding", 9999, 75, 75),
    line("Mining", 8888, 10, 75), line("Mining", 2950, 10, 75),
    line("Alchemy", 7777, 20, 75),
}
local odd = {}
AltStable.ScanSkills(odd)
eq("Riding under an unexpected ID is still Riding, past a header of that name", odd.riding, 75)
eq("an English profession under an unexpected ID still counts", odd.prof1, "Mining")
eq("  its twin is not counted again", odd.prof2, "Alchemy")
eq("  and the next profession is the second", odd.prof_Alchemy, 20)

-- A collapsed header hides its lines from the list (Codex on #383). The
-- record scanned above as "twins" (Enchanting 3, Tailoring 32, Cooking 3)
-- is rescanned with Professions collapsed: the professions stay, and the
-- lines still listed update.
local function collapsed(h) h.isCollapsed = true return h end
WoW.skillLines = {
    header("Class Skills", 7), line("Discipline", 613, 1, 1),
    collapsed(header("Professions", 11)),
    header("Secondary Skills", 9),
    line("Cooking", 185, 9, 75), line("First Aid", 129, 1, 75), line("Fishing", 356, 1, 75),
}
AltStable.ScanSkills(twins)
eq("collapsed Professions: the professions stay", tostring(twins.prof_Enchanting) .. "/" .. tostring(twins.prof_Tailoring), "3/32")
eq("  their maxima", twins.profmax_Tailoring, 75)
eq("  and the two slots", tostring(twins.prof1) .. "+" .. tostring(twins.prof2) .. " " .. twins.prof2Skill, "Enchanting+Tailoring 32")
eq("  a listed line still updates", twins.cooking, 9)
-- Secondary Skills collapsed instead: the secondaries stay, a profession updates.
WoW.skillLines = {
    header("Professions", 11), line("Enchanting", 333, 4, 75), line("Tailoring", 197, 33, 75),
    collapsed(header("Secondary Skills", 9)),
}
AltStable.ScanSkills(twins)
eq("collapsed Secondary Skills: the secondaries stay",
   twins.cooking .. "/" .. twins.firstAid .. "/" .. twins.fishing .. "/" .. twins.cookingMax, "9/1/1/75")
eq("  the professions update", tostring(twins.prof_Enchanting) .. "/" .. tostring(twins.prof_Tailoring), "4/33")
-- Still Secondary Skills collapsed, Tailoring unlearned for Alchemy (Codex on
-- #383): the expanded Professions header is read as it is.
WoW.skillLines = {
    header("Professions", 11), line("Enchanting", 333, 4, 75), line("Alchemy", 171, 1, 75),
    collapsed(header("Secondary Skills", 9)),
}
AltStable.ScanSkills(twins)
check("an unlearned profession under an expanded header clears",
      twins.prof_Tailoring == nil and twins.profmax_Tailoring == nil)
eq("  the slots are the two listed", twins.prof1 .. "+" .. twins.prof2, "Enchanting+Alchemy")
eq("  the hidden secondaries still stay", twins.cooking .. "/" .. twins.fishing, "9/1")
-- A collapsed header that holds none of these (Weapon Skills) restores nothing.
WoW.skillLines = { header("Professions", 11), line("Enchanting", 333, 4, 75),
                   collapsed(header("Weapon Skills", 6)) }
AltStable.ScanSkills(twins)
check("a collapsed Weapon Skills header: Alchemy, gone, clears", twins.prof_Alchemy == nil and twins.prof2 == "")
eq("  and the secondaries, unlisted, reset as before", twins.cooking, 0)
-- Nothing collapsed: a profession that is gone is cleared, as before.
WoW.skillLines = { header("Professions", 11), line("Enchanting", 333, 4, 75) }
AltStable.ScanSkills(twins)
check("nothing collapsed: an unlearned profession is cleared", twins.prof_Tailoring == nil and twins.prof2 == "")

------------------------------------------------------------
-- Lockpicking and Comprehension (#565)
------------------------------------------------------------
-- Comprehension 3012 is on the measured list, rank 7 of 45 (forever-api-notes);
-- which header holds it, or Lockpicking 633, wasn't seen. Here Comprehension
-- sits under Professions and Lockpicking under Secondary Skills, and the other
-- way round further down.
do
    local rogue = {}
    WoW.skillLines = {
        header("Professions", 11), line("Herbalism", 182, 27, 75),
        line("Compréhension", 3012, 7, 45),
        header("Secondary Skills", 9), line("Cooking", 185, 6, 75),
        line("Lockpicking", 633, 40, 70),
    }
    AltStable.ScanSkills(rogue)
    eq("Lockpicking is recorded, by ID", tostring(rogue.lockpicking) .. "/" .. tostring(rogue.lockpickingMax), "40/70")
    eq("Comprehension too, on a French client", tostring(rogue.comprehension) .. "/" .. tostring(rogue.comprehensionMax), "7/45")
    eq("  and it isn't a profession: the second slot stays empty", rogue.prof2, "")
    eq("  nor does it touch the secondaries", rogue.cooking, 6)

    local mage = {}
    WoW.skillLines = { header("Secondary Skills", 9), line("Cooking", 185, 6, 75) }
    AltStable.ScanSkills(mage)
    eq("a character without them records 0", tostring(mage.lockpicking) .. "/" .. tostring(mage.comprehension), "0/0")

    -- Under a collapsed header they keep their saved values, whichever header
    -- it is: Professions collapsed hides Comprehension here...
    WoW.skillLines = {
        collapsed(header("Professions", 11)),
        header("Secondary Skills", 9), line("Cooking", 185, 7, 75), line("Lockpicking", 633, 41, 70),
    }
    AltStable.ScanSkills(rogue)
    eq("Professions collapsed: Comprehension, unlisted, stays", tostring(rogue.comprehension) .. "/" .. tostring(rogue.comprehensionMax), "7/45")
    eq("  Lockpicking, listed, updates", rogue.lockpicking, 41)
    -- ...and Secondary Skills collapsed hides Lockpicking.
    WoW.skillLines = {
        header("Professions", 11), line("Herbalism", 182, 28, 75), line("Comprehension", 3012, 8, 45),
        collapsed(header("Secondary Skills", 9)),
    }
    AltStable.ScanSkills(rogue)
    eq("Secondary Skills collapsed: Lockpicking, unlisted, stays", tostring(rogue.lockpicking) .. "/" .. tostring(rogue.lockpickingMax), "41/70")
    eq("  Comprehension, listed, updates", rogue.comprehension, 8)
    -- Under another header collapsed (Class Skills), the same.
    WoW.skillLines = {
        collapsed(header("Class Skills", 7)),
        header("Professions", 11), line("Herbalism", 182, 28, 75), line("Comprehension", 3012, 8, 45),
        header("Secondary Skills", 9), line("Cooking", 185, 7, 75),
    }
    AltStable.ScanSkills(rogue)
    eq("Class Skills collapsed: Lockpicking, unlisted, stays", rogue.lockpicking, 41)
    eq("  the known secondaries are read as listed", rogue.cooking, 7)
    -- A hidden one is asked for by its ID, so a skill-up still lands (#426).
    local realByID = rawget(C_SkillInfo, "GetSkillLineInfoByID")
    C_SkillInfo.GetSkillLineInfoByID = function(id)
        if id == 633 then return { rank = 45, maxRank = 70 } end
    end
    AltStable.ScanSkills(rogue)
    eq("  and a hidden one is read by its ID", tostring(rogue.lockpicking) .. "/" .. tostring(rogue.lockpickingMax), "45/70")
    -- A rank that moved since: the logout's update must read it, not keep
    -- the scan's (Codex review of #570).
    C_SkillInfo.GetSkillLineInfoByID = function(id)
        if id == 633 then return { rank = 46, maxRank = 70 } end
    end
    AltStable.UpdateSkillRanks(rogue)
    eq("the logout's rank update reads it too", rogue.lockpicking, 46)
    C_SkillInfo.GetSkillLineInfoByID = realByID

    -- The first scan after the upgrade: an existing record with no rank saved
    -- for either, and a collapsed header hiding them. They are asked for by ID
    -- all the same (review of #570); no answer leaves them at 0.
    local upgraded = { cooking = 7, cookingMax = 75 }
    WoW.skillLines = {
        collapsed(header("Professions", 11)),
        collapsed(header("Secondary Skills", 9)),
    }
    C_SkillInfo.GetSkillLineInfoByID = function(id)
        if id == 633 then return { rank = 12, maxRank = 70 } end
    end
    AltStable.ScanSkills(upgraded)
    eq("first scan, collapsed: Lockpicking read by its ID though nothing was saved",
       tostring(upgraded.lockpicking) .. "/" .. tostring(upgraded.lockpickingMax), "12/70")
    eq("  Comprehension, no answer: 0, as it was", tostring(upgraded.comprehension) .. "/" .. tostring(upgraded.comprehensionMax), "0/0")
    eq("  and a known secondary under the collapsed header keeps its value", upgraded.cooking, 7)
    C_SkillInfo.GetSkillLineInfoByID = realByID

    -- Nothing collapsed: one not listed is gone, and clears.
    WoW.skillLines = { header("Secondary Skills", 9), line("Cooking", 185, 7, 75) }
    AltStable.ScanSkills(rogue)
    eq("nothing collapsed: an unlisted one clears", tostring(rogue.lockpicking) .. "/" .. tostring(rogue.comprehension), "0/0")
end

------------------------------------------------------------
-- Reputations (#8): keyed by faction ID, "met" = in the character's list
------------------------------------------------------------

-- The table: IDs unique, labels short enough to stack in a 64px header.
do
    local seen, dup, long = {}, nil, nil
    for _, r in ipairs(AltStable.REPUTATIONS or {}) do
        if seen[r.id] then dup = r.id end
        seen[r.id] = true
        -- Read across (#534): at most two words, none past 11 letters, so each
        -- line fits the column (Columns.lua's REP_TEXT_W).
        local words, longest = 0, 0
        for w in r.short:gmatch("%S+") do words = words + 1; longest = math.max(longest, #w) end
        if #r.short > 13 or words > 2 or longest > 11 then long = r.label end
    end
    check("the reputation table is populated", #(AltStable.REPUTATIONS or {}) >= 40)
    check("faction IDs are unique", dup == nil, tostring(dup))
    check("every header label fits its column", long == nil, tostring(long))
    check("all 16 Forever factions are tracked",
          seen[2719] and seen[2740] and seen[2747] and seen[2758] and seen[2765] and seen[2778]
          and seen[2779] and seen[2782] and seen[2787] and seen[2798] and seen[2799] and seen[2819]
          and seen[2826] and seen[2827] and seen[2586] and seen[2587])
end

-- Header icons: a faction's tabard icon is used only when the texture exists on
-- this client; otherwise its short name, read across.
do
    local byID = {}
    for _, r in ipairs(AltStable.REPUTATIONS) do byID[r.id] = r end
    eq("Earthen Ring has its tabard icon", byID[2787].icon, "inv_misc_tabard_earthenring")
    eq("a battleground faction has none (its tabard icon is the generic one)", byID[730].icon, nil)

    local dir = "Interface" .. string.char(92) .. "Icons" .. string.char(92)
    WoW.textures = { [dir .. "inv_misc_tabard_earthenring"] = true }
    dofile("Columns.lua")
    local colByField = {}
    for _, c in ipairs(AltStable.Columns) do colByField[c.field] = c end
    eq("an icon that exists is drawn", colByField.rep_2787.repIcon, dir .. "inv_misc_tabard_earthenring")
    eq("an icon the client lacks falls back to the text label", colByField.rep_72.repIcon, nil)
    eq("  which shows its short name", colByField.rep_72.headerText, "Stormwind")
    eq("  in a column wide enough for it (#534)", colByField.rep_72.width, AltStable.REP_TEXT_W)
    eq("  centred like its letter", colByField.rep_72.align, "CENTER")
    eq("a faction with no icon keeps the text label", colByField.rep_730.repIcon, nil)
    eq("  Stormpike, read across", colByField.rep_730.headerText, "Stormpike")
    eq("an icon column stays narrow", colByField.rep_2787.width, 22)
    eq("  with no text of its own", colByField.rep_2787.headerText, nil)

    WoW.textures = nil   -- every path resolves
    dofile("Columns.lua")
    colByField = {}
    for _, c in ipairs(AltStable.Columns) do colByField[c.field] = c end
    eq("with the texture present, Stormwind gets its tabard", colByField.rep_72.repIcon,
       dir .. "inv_misc_tournaments_tabard_human")
end

-- Measured on Kalden (Horde, level 14): a "Horde" header that is a faction in
-- its own right, an "Other" grouping header with factionID 0, and two Forever
-- factions under it.
local function kaldenList()
    return {
        { name = "Horde", factionID = 67, reaction = 5, isHeader = true, isHeaderWithRep = true },
        { name = "Darkspear Trolls", factionID = 530, reaction = 4, isHeader = false },
        { name = "Orgrimmar", factionID = 76, reaction = 4, isHeader = false },
        { name = "Thunder Bluff", factionID = 81, reaction = 5, isHeader = false },
        { name = "Other", factionID = 0, reaction = 2, isHeader = true },
        { name = "Nightclaw Druids", factionID = 2758, reaction = 5, isHeader = false },
        { name = "Windshapers", factionID = 2778, reaction = 5, isHeader = false },
        { name = "Unlisted Co", factionID = 999, reaction = 7, isHeader = false },
    }
end

WoW.reset()
WoW.factions = kaldenList()
-- GetFactionDataByID answers for factions never met, at a starting standing.
WoW.factionByID = { [2740] = { name = "Kirin Tor", factionID = 2740, reaction = 1 } }
local rep = {}
AltStable.ScanReputations(rep)
eq("a met faction records its reaction", rep.rep_76, 4)
eq("a Forever faction under a grouping header", rep.rep_2758, 5)
eq("an untracked faction is ignored", rep.rep_999, nil)
eq("a header that is not a faction records nothing", rep.rep_0, nil)
eq("a faction known only by ID (never met) is not recorded", rep.rep_2740, nil)

-- A collapsed header hides its factions from the list; the scan must still
-- see them, and leave the header collapsed as the player had it.
WoW.factions = kaldenList()
WoW.factions[5].isCollapsed = true
rep = {}
AltStable.ScanReputations(rep)
eq("a faction under a collapsed header is still recorded", rep.rep_2778, 5)
check("the collapsed header is collapsed again afterwards", WoW.factions[5].isCollapsed == true)
check("  and an expanded one stays expanded", not WoW.factions[1].isCollapsed)

-- A standing that disappears from the list is cleared, but an empty list (not
-- loaded yet) must not wipe everything.
rep = { rep_76 = 4, rep_530 = 8 }
WoW.factions = { kaldenList()[1], kaldenList()[3] }
AltStable.ScanReputations(rep)
eq("a faction no longer listed is cleared", rep.rep_530, nil)
eq("  one still listed is kept", rep.rep_76, 4)
WoW.factions = {}
AltStable.ScanReputations(rep)
eq("an empty list leaves the stored standings alone", rep.rep_76, 4)

-- A faction can also be a header with a standing of its own (the Retail list
-- nests some that way); that row is the faction, not a grouping.
WoW.factions = { { name = "Argent Dawn", factionID = 529, reaction = 6, isHeader = true,
                   isHeaderWithRep = true },
                 { name = "Group", factionID = 0, isHeader = true } }
rep = {}
AltStable.ScanReputations(rep)
eq("a tracked faction listed as a header-with-rep is recorded", rep.rep_529, 6)

-- Old TBC slug fields are not written any more.
WoW.factions = kaldenList()
rep = {}
AltStable.ScanReputations(rep)
check("no TBC slug fields are written", rep.aldor == nil and rep.thrallmar == nil)

-- A tuple-shaped API (the old GetFactionInfo) records no standing.
WoW.factions = { { name = "Orgrimmar", factionID = 76, reaction = 4, isHeader = false } }
local rep2 = {}
local realFac = C_Reputation.GetFactionDataByIndex
C_Reputation.GetFactionDataByIndex = function(i)
    local f = WoW.factions[i]
    if not f then return end
    return f.name, f.description, f.reaction   -- the OLD tuple
end
dofile("Compat.lua"); dofile("Reputations.lua")
AltStable.ScanReputations(rep2)
eq("a tuple-shaped API records no standing", rep2.rep_76, nil)
C_Reputation.GetFactionDataByIndex = realFac
dofile("Compat.lua"); dofile("Reputations.lua")

-- The progress within the standing (#396), from the struct's thresholds
-- (measured: Neutral Orgrimmar, 2000 between 0 and 3000).
do
    local function fac(id, reaction, cur, lo, hi)
        return { name = "F" .. id, factionID = id, reaction = reaction, isHeader = false,
                 currentStanding = cur, currentReactionThreshold = lo, nextReactionThreshold = hi }
    end
    WoW.factions = { fac(76, 4, 2000, 0, 3000), fac(81, 6, 10234, 9000, 21000),
                     fac(530, 8, 42500, 42000, 42999), fac(2758, 5, 3000, 3000, 9000),
                     fac(2778, 5, WoW.secret(4000), 3000, 9000), fac(68, 4, 100, 3000, 3000) }
    local r = { rep_72_v = 9, rep_72_max = 9 }   -- left from a faction no longer listed
    AltStable.ScanReputations(r)
    eq("progress: the value within the standing", r.rep_76_v, 2000)
    eq("  and its size", r.rep_76_max, 3000)
    eq("  measured from the standing's own threshold (Honored)", r.rep_81_v .. "/" .. r.rep_81_max, "1234/12000")
    eq("  a standing just reached is 0, not unknown", r.rep_2758_v, 0)
    check("Exalted: the standing, no progress", r.rep_530 == 8 and r.rep_530_v == nil and r.rep_530_max == nil)
    check("an unreadable value: the standing, no progress", r.rep_2778 == 5 and r.rep_2778_v == nil
          and r.rep_2778_max == nil)
    WoW.secretBlocked = nil
    check("thresholds with no range: no progress", r.rep_68 == 4 and r.rep_68_v == nil)
    check("a faction no longer listed takes its progress with it", r.rep_72_v == nil and r.rep_72_max == nil)
    local inUse = table.concat(AltStable.RepFieldsInUse({ a = r }), ",")
    check("the progress fields are never taken for factions", not inUse:find("_v", 1, true)
          and not inUse:find("_max", 1, true), inUse)
    eq("RepProgressFields names them", table.concat({ AltStable.RepProgressFields(76) }, ","), "rep_76_v,rep_76_max")

    -- Between full scans (UpdateReputations): the same, and a progress that
    -- can't be read any more goes rather than staying beside a new standing.
    r = { rep_76 = 4, rep_76_v = 2000, rep_76_max = 3000, rep_47 = 4, rep_47_v = 5, rep_47_max = 3000 }
    WoW.factions = { fac(76, 5, 3500, 3000, 9000), { name = "Other", isHeader = true, isCollapsed = true,
                                                     factionID = 0 },
                     fac(47, 5, 3000, 3000, 9000) }
    WoW.factionByID = { [47] = { factionID = 47, reaction = 5, currentStanding = 3600,
                                 currentReactionThreshold = 3000, nextReactionThreshold = 9000 } }
    AltStable.UpdateReputations(r)
    eq("an update writes the new progress", r.rep_76_v .. "/" .. r.rep_76_max, "500/6000")
    eq("  and by ID under a collapsed header", r.rep_47_v .. "/" .. r.rep_47_max, "600/6000")
    WoW.factions[1].currentStanding = nil
    AltStable.UpdateReputations(r)
    check("  an unreadable one is cleared, the standing kept", r.rep_76 == 5 and r.rep_76_v == nil
          and r.rep_76_max == nil)
    WoW.factions, WoW.factionByID = {}, {}
end

-- The sheet shows only factions some character has met, in table order.
local inUse = AltStable.RepFieldsInUse({
    a = { rep_2758 = 5, rep_76 = 4 },
    b = { rep_72 = 5, name = "x" },
    c = "not a record",
})
eq("factions in use: count", #inUse, 3)
eq("  in table order (Stormwind first)", inUse[1], "rep_72")
eq("  then Orgrimmar", inUse[2], "rep_76")
eq("  then the Forever faction", inUse[3], "rep_2758")
WoW.reset()

------------------------------------------------------------
-- Race icons must not be an allowlist
--
-- Forever added Skyborne, and the old RACE_ATLAS table returned "" for any
-- race it did not list - so a new race rendered no icon at all, silently.
------------------------------------------------------------

-- RowRenderer needs the palette from Theme.lua at load.
-- The material and the skin seam, in .toc order: CharacterMenu below asks the
-- skin whether it is glass, so a harness without them is a load order that
-- cannot happen in game.
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("Theme.lua")
dofile("Skin.lua")
dofile("RowRenderer.lua")
dofile("CharacterMenu.lua")
dofile("ItemActions.lua")
local iconOf = AltStable._test and AltStable._test.RaceIconText

if iconOf then
    check("a Classic race renders", iconOf("Human", "Male"):find("raceicon%-human%-male") ~= nil,
          iconOf("Human", "Male"))
    check("Scourge maps to the undead atlas", iconOf("Scourge", "Female"):find("raceicon%-undead%-female") ~= nil,
          iconOf("Scourge", "Female"))
    check("Skyborne renders without being in any table",
          iconOf("Skyborne", "Female"):find("raceicon%-skyborne%-female") ~= nil,
          iconOf("Skyborne", "Female"))
    check("a race invented tomorrow still renders",
          iconOf("Furbolg", "Male"):find("raceicon%-furbolg%-male") ~= nil,
          iconOf("Furbolg", "Male"))
    eq("an empty race renders nothing", iconOf("", "Male"), "")
    eq("a nil race renders nothing", iconOf(nil, "Male"), "")
else
    check("RaceIconText is exposed for testing", false,
          "add it to the AltStable._test seam")
end

------------------------------------------------------------
-- A secret rested value must not be stored as zero
------------------------------------------------------------
-- The scan has no suspicious-zero guard (the live event path does), so a 0
-- written here overwrites a good snapshot and syncs that zero to the peer.
do
    WoW.reset()
    local realExh = GetXPExhaustion
    GetXPExhaustion = function() return WoW.secret(120) end
    WoW.xpMax = 400
    AltStableDB = { [UnitGUID("player")] = { guid = UnitGUID("player"), restPercent = 40,
                                             restXP = 160, restTimestamp = 111 } }
    pcall(AltStable.ScanCharacter)
    local c = AltStableDB[UnitGUID("player")]
    eq("an unreadable rested value leaves the stored %", c.restPercent, 40)
    eq("  and the stored amount", c.restXP, 160)
    eq("  and the snapshot time it extrapolates from", c.restTimestamp, 111)
    GetXPExhaustion = realExh
    WoW.reset()
end

-- "Not rested" is the client's plain nil, and is 0, not unknown (#425); the
-- XP % is written whatever the rested read.
do
    local function scanWith(restXP, secret)
        WoW.reset()
        local realExh = GetXPExhaustion
        if secret then GetXPExhaustion = function() return WoW.secret(120) end end
        WoW.level, WoW.xp, WoW.xpMax, WoW.restXP = 20, 100, 400, restXP
        AltStableDB = { [UnitGUID("player")] = { guid = UnitGUID("player"), restPercent = 40, restXP = 160,
                                                 xpPercent = 5, restTimestamp = 111 } }
        pcall(AltStable.ScanCharacter)
        GetXPExhaustion = realExh
        return AltStableDB[UnitGUID("player")]
    end
    local c = scanWith(nil)
    eq("#425: not rested (a plain nil): the rested % goes to 0", c.restPercent, 0)
    eq("  and the amount", c.restXP, 0)
    eq("  and the XP % is written", c.xpPercent, 25)
    check("  with a new snapshot time", c.restTimestamp ~= 111)
    c = scanWith(200)
    eq("a rested bonus: its %", c.restPercent, 50)
    eq("  and the XP %", c.xpPercent, 25)
    c = scanWith(nil, true)
    eq("a secret: the rested % kept", c.restPercent, 40)
    eq("  but the XP % still written", c.xpPercent, 25)
    local realExh = GetXPExhaustion
    GetXPExhaustion = nil
    local okR, r = pcall(AltStable.API.RestedXP)
    check("  no GetXPExhaustion at all: unknown, not 0", okR and r == nil, tostring(r))
    GetXPExhaustion = realExh
    WoW.reset()
end

------------------------------------------------------------
-- A realm the client could not give keeps the stored one (live, 2026-11-20:
-- GetRealmName() returned "" and the character fell under "Unknown").
------------------------------------------------------------
do
    WoW.reset()
    local me = UnitGUID("player")
    AltStableDB = { [me] = { guid = me, realm = "CAMWOW US2 Realm 7 PvE" } }
    local realRealm = GetRealmName
    GetRealmName = function() return "" end
    pcall(AltStable.ScanCharacter)
    eq("an empty realm keeps the stored one", AltStableDB[me].realm, "CAMWOW US2 Realm 7 PvE")
    GetRealmName = function() return nil end
    pcall(AltStable.ScanCharacter)
    eq("  so does none at all", AltStableDB[me].realm, "CAMWOW US2 Realm 7 PvE")
    GetRealmName = realRealm
    pcall(AltStable.ScanCharacter)
    eq("a real one is stored", AltStableDB[me].realm, WoW.player.realm)

    -- #412: the ruleset, from the game's rules, stored with the record (and so
    -- synced); a client that can't read them keeps what is stored. The rules
    -- are read by Config.lua's LiveRuleset, loaded before any scan in game.
    dofile("Config.lua")
    WoW.gameRules = { [Enum.GameRule.PvPRuleset] = true, [Enum.GameRule.RPRuleset] = true }
    GetRealmName = function() return "" end
    pcall(AltStable.ScanCharacter)
    eq("the scan stores the ruleset the game says", AltStableDB[me].ruleset, "RPPvP")
    eq("  which is the record's ruleset, its realm hidden", AltStable.RulesetOf(AltStableDB[me]), "RPPvP")
    local realRules = Enum.GameRule
    Enum.GameRule = nil
    AltStable._test.ResetLiveRuleset()   -- a new session: the reading is kept (#435)
    pcall(AltStable.ScanCharacter)
    eq("  a client that can't read the rules keeps it", AltStableDB[me].ruleset, "RPPvP")
    Enum.GameRule = realRules
    -- #413 review: a query that throws keeps it too, never stores Normal.
    local realActive = C_GameRules.IsGameRuleActive
    C_GameRules.IsGameRuleActive = function() error("not ready") end
    AltStable._test.ResetLiveRuleset()
    pcall(AltStable.ScanCharacter)
    eq("  a rule query that throws keeps it", AltStableDB[me].ruleset, "RPPvP")
    C_GameRules.IsGameRuleActive = realActive
    GetRealmName = realRealm
    WoW.gameRules = {}
    WoW.reset()
end

------------------------------------------------------------
-- The scan stores the WHOLE name, surname included (#56)
--
-- Live symptom on 1.60.1.70009: the sheet listed "Kalden" where every other
-- client, the whitelist and the sync sender all say "Kalden Selwyn", because
-- the surname arrives in UnitName's second return now and the scan read only
-- the first. The stub models the split, so this fails without the fix.
------------------------------------------------------------

do
    WoW.reset()
    AltStableDB = {}
    pcall(AltStable.ScanCharacter)
    local c = AltStableDB[UnitGUID("player")]
    eq("the scan keeps the surname", c and c.name, WoW.player.name)
    check("  which is more than the first name",
          c and c.name and c.name:find(" ") ~= nil, tostring(c and c.name))

    -- A character with no surname stores exactly its name.
    WoW.player.name = "Solo"
    AltStableDB = {}
    pcall(AltStable.ScanCharacter)
    c = AltStableDB[UnitGUID("player")]
    eq("a character without a surname is stored as-is", c and c.name, "Solo")
    WoW.reset()
end

------------------------------------------------------------
-- Secret unit stats must not abort the scan
--
-- Live error: "Scanner.lua:596: attempt to perform arithmetic on a secret
-- number value (execution tainted by 'AltStable')" - UnitAttackPower returned
-- secrets on a PvP realm, the sum threw, and ScanCharacter died half-way
-- through, leaving the character record incomplete.
------------------------------------------------------------

do
    WoW.reset()
    local realStat, realArmor, realAP = UnitStat, UnitArmor, UnitAttackPower
    local realHealth, realMoney = UnitHealthMax, GetMoney
    UnitStat = function() return WoW.secret(10), WoW.secret(10) end
    UnitArmor = function() return WoW.secret(1), WoW.secret(29) end
    UnitAttackPower = function() return WoW.secret(9), WoW.secret(0), WoW.secret(0) end
    UnitHealthMax = function() return WoW.secret(163) end
    GetMoney = function() return WoW.secret(67) end
    -- Spell power COMPARES the values, which throws on a secret just as the sum did.
    local realBonus = GetSpellBonusDamage
    GetSpellBonusDamage = function() return WoW.secret(12) end

    -- The scan runs until a stub gap stops it, as elsewhere in this file; what
    -- matters is that a SECRET value is no longer what stops it. The stub models
    -- secrets as coroutines (see wow_stubs.lua), so its errors say "thread"
    -- where the client says "secret number" - both count as this failure.
    AltStableDB = {}
    local ok, err = pcall(AltStable.ScanCharacter)
    local msg = tostring(err)
    check("no secret value aborts the scan",
          ok or not (msg:find("secret", 1, true) or msg:find("thread", 1, true)), msg)
    local c = AltStableDB[UnitGUID("player")]
    check("  and still writes the character", c ~= nil)
    if c then
        -- Every sanitized field, not a sample: a raw store doesn't throw, it
        -- just puts a value in the database that can never be read back.
        for _, field in ipairs({ "stat_str", "stat_agi", "stat_sta", "stat_int", "stat_spi",
                                 "stat_hp", "stat_armor", "stat_ap", "stat_sp", "money" }) do
            eq("  " .. field .. " is stored as nil, not a value nothing can read", c[field], nil)
        end
        -- The point of not aborting: the fields written AFTER the stats are
        -- reached. Defense comes after the attack-power sum that threw in game.
        check("  the scan reaches the fields that follow the stats",
              c.stat_defense ~= nil or c.prof1 ~= nil, tostring(c.stat_defense))
        check("  including the reputations, near the end of the scan",
              c.rep_76 ~= nil or c.rep_72 ~= nil or next(WoW.factions or {}) == nil)
    end

    UnitStat, UnitArmor, UnitAttackPower = realStat, realArmor, realAP
    UnitHealthMax, GetMoney, GetSpellBonusDamage = realHealth, realMoney, realBonus
    WoW.reset()
end

------------------------------------------------------------
-- Vanilla display (#7, #6)
--
-- Gear cells take the item's own quality colour: the old ramp coloured by
-- item level against TBC raid tiers, so every Vanilla epic rendered grey or
-- white. The average is shown plain and rounded. The level cap comes from
-- the client, not a TBC 70. restedArea arrives from sync as a STRING.
------------------------------------------------------------

local TT = AltStable._test
local gear, avg, rested = TT.FormatGearIlvl, TT.FormatItemLevel, TT.ComputeLiveRestedPercent
check("render helpers are exposed for testing", gear and avg and rested)
if gear and avg and rested then
    eq("a level-40 epic is purple, whatever its item level", gear(40, 4), "|cffa335ee40|r")
    eq("an uncommon is green", gear(66, 2), "|cff1eff0066|r")
    eq("a legendary stays orange", gear(80, 5), "|cffff800080|r")
    eq("an unknown quality falls back to white", gear(50, 99), "|cffffffff50|r")
    eq("an empty slot is a dim dash", gear(0, 4), "|cff444444--|r")
    eq("the average is rounded and uncoloured", avg(57.6), "58")
    eq("  and rounds down below the half", avg(57.4), "57")

    WoW.reset()
    local now = WoW.now
    local function alt(level, area)
        return { guid = "Player-Alt-1", level = level, restPercent = 0,
                 restTimestamp = now - 8 * 3600, restedArea = area }
    end
    -- 8h: 5% in a rested area, 1.25% (rounds to 1) in the open world.
    eq("a level-60 character is at the cap: no rested XP", (rested(alt(60, true))), 0)
    WoW.maxLevel = 70
    eq("  and the cap follows the client", (rested(alt(60, true))), 5)
    WoW.maxLevel = 60
    eq("rested area, as scanned (boolean)", (rested(alt(59, true))), 5)
    eq("rested area, as synced (string)", (rested(alt(59, "true"))), 5)
    eq("open world, as synced: the string \"false\" is not rested", (rested(alt(59, "false"))), 1)
    eq("open world, as scanned", (rested(alt(59, false))), 1)

    -- Well Rested (#352): 20% faster, and a cap of 180% (assumed) instead of 150%.
    -- 80h in an inn: 50% base, 60% with the talent.
    local function wr(pct, talent, hours)
        return { guid = "Player-Alt-1", level = 30, restPercent = pct, wellRested = talent,
                 restTimestamp = now - hours * 3600, restedArea = true }
    end
    eq("without the talent, 80h in an inn adds 50%", (rested(wr(0, 0, 80))), 50)
    eq("with it, 20% faster: 60%", (rested(wr(0, 1, 80))), 60)
    eq("  also as synced (the string \"1\")", (rested(wr(0, "1", 80))), 60)
    eq("without it, the cap is 150%", (rested(wr(140, 0, 400))), 150)
    eq("with it, the cap is 180%", (rested(wr(140, 1, 400))), 180)
    -- #526: the game reported 221% on an alt without the talent. Held at the
    -- cap, and not taken for Well Rested.
    eq("a stored value above 150% without the talent: held at 150%", (rested(wr(221, 0, 0))), 150)
    eq("  nor does it make the talent", AltStable.RestedCap(wr(221, 0, 0)), 150)
    eq("  accruing at the base rate", (rested(wr(0, 0, 80))), 50)
    eq("a value above 180% with it: held at 180%", (rested(wr(221, 1, 0))), 180)
    eq("RestedCap: 150 without the talent", AltStable.RestedCap(wr(0, 0, 0)), 150)
    eq("RestedCap: 180 with it", AltStable.RestedCap(wr(0, 1, 0)), 180)
    -- The rank read from the alt's Legacy talents (#500), node 110301: 4% a
    -- rank (unmeasured below 5/5; GlassPanel's reading of the 5/5 text).
    if not AltStable.LegacyTalents then dofile("LegacyTalents.lua") end
    if AltStable.LegacyTalents then
        local withLT = wr(0, 1, 80)   -- the scan's flag says yes, the reading says rank 1
        withLT.legacyTalents = "v1;c4;1187:0:;1188:1:110301.1.5.136855.1.1225478;1189:0:"
        eq("Well Rested 1/5 in the alt's Legacy talents: the cap is 156%, not 180%", AltStable.RestedCap(withLT), 156)
        eq("  and it accrues 4% faster: 52%", (rested(withLT)), 52)
        withLT.legacyTalents = "v1;c4;1187:0:;1188:5:110301.5.5.136855.5.1225478;1189:0:"
        eq("  at 5/5: 180%", AltStable.RestedCap(withLT), 180)
        eq("  and 20% faster", (rested(withLT)), 60)
        withLT.legacyTalents = "v1;c4;1187:3:110291.3.5.136848.3.1225435;1188:0:;1189:0:"
        eq("  a reading without it: 150%, whatever the flag", AltStable.RestedCap(withLT), 150)
        eq("  at the base rate", (rested(withLT)), 50)
        withLT.legacyTalents = "v1;c4;1187:0:;1188:0:110301.0.5.136855.0.1225478;1189:0:"
        eq("  Well Rested at rank 0: 150%", AltStable.RestedCap(withLT), 150)
        withLT.legacyTalents = "v1;c4;1187:0:;1188:9:110301.9.5.136855.9.1225478;1189:0:"
        eq("  a rank past 5 counts as 5", AltStable.RestedCap(withLT), 180)
    else
        check("LegacyTalents is loaded for the rested tests", false)
    end

    -- The played character: the live bonus (100 of 400 is 25%), and not rested
    -- (a plain nil) is 0% rather than the stored 40% (#425); a secret falls
    -- back to the stored value.
    WoW.level, WoW.xpMax, WoW.restXP = 20, 400, 100
    local me = { guid = UnitGUID("player"), level = 20, restPercent = 40, restTimestamp = WoW.now }
    eq("#425: the played character's live bonus", (rested(me)), 25)
    WoW.restXP = 884   -- 221% of 400, as the game reported on an alt (#526)
    eq("#526: the played character's live value above the cap: held at it", (rested(me)), 150)
    WoW.restXP = 100
    WoW.restXP = nil
    eq("  not rested: 0%, not the stored 40%", (rested(me)), 0)
    local realExh = GetXPExhaustion
    GetXPExhaustion = function() return WoW.secret(120) end
    eq("  a secret: the stored value", (rested(me)), 40)
    GetXPExhaustion = realExh

    -- The current character reads the live API; UnitXPMax 0 must not divide.
    WoW.xpMax, WoW.restXP = 0, 100
    local live = rested({ guid = UnitGUID("player"), level = 59 })
    check("a zero UnitXPMax gives a finite rested %", live == live and live ~= math.huge, tostring(live))
    WoW.reset()
end


-- The footer's totals (gold, the unknown-money marker, the rounded average) are
-- covered by tests/test_sheetui.lua, which BUILDS the sheet and reads the text
-- it sets. Source greps for those were deleted: one of them could not see a
-- variable scoped to the wrong function, which errored on every sheet build.

-- #8: TBC leftovers removed. Source checks - SheetUI doesn't load under the
-- stubs, and these are absences. A missing file fails a check, not the run.
do
    local function src(f)
        local h = io.open(f, "r")
        if not h then check(f .. " is readable", false); return "" end
        local s = h:read("*a"); h:close(); return s
    end
    for _, f in ipairs({ "Scanner.lua", "Columns.lua", "SheetUI.lua", "Config.lua",
                         "Export.lua", "Toasts.lua", "RowRenderer.lua" }) do
        local s = src(f)
        check(f .. " no longer uses Jewelcrafting",
              not s:find('"Jewelcrafting"', 1, true) and not s:find("prof_Jewelcrafting", 1, true))
    end
    local export = src("Export.lua")
    check("Export keeps a blank column where Jewelcrafting was, so the sheet doesn't shift",
          export:find('"Engineering",%s*"",') ~= nil)
    check("the scanner captures no combat ratings",
          not src("Scanner.lua"):find("CombatRating", 1, true))
    check("the scanner no longer runs the dead talent-tab scan",
          not src("Scanner.lua"):find("GetTalentTabInfo(", 1, true))
    check("no Spec column", not src("Columns.lua"):find("specIcon", 1, true))
end

-- A row is built with one cell per column. The Reputations columns follow the
-- data, and any column can be hidden (#378), so when they change the pool sets
-- its rows up again for the new columns: rendering a row against columns it
-- wasn't set up for indexes a cell that doesn't exist. The widgets are reused,
-- since frames are never freed.
do
    local colsA = { { label = "Orgrimmar", field = "rep_76", type = "rep", width = 22 },
                    { label = "Thunder Bluff", field = "rep_81", type = "rep", width = 22 } }
    local colsB = { colsA[1], colsA[2],
                    { label = "Timbermaw Hold", field = "rep_576", type = "rep", width = 22 } }
    local char = { guid = "Player-Rows-1", name = "Kalden", rep_76 = 4, rep_81 = 5, rep_576 = 3 }
    local pools = {}

    local pool = AltStable.RowPoolFor(pools, "rep", colsA)
    local oldRow = AltStable.CreateRow(nil, 20, colsA)
    pool.rows[1] = oldRow
    check("a row renders against the columns it was built for",
          pcall(AltStable.RenderRow, oldRow, char, 1, colsA))
    check("  (the hazard: an old row rendered against more columns errors)",
          not pcall(AltStable.RenderRow, oldRow, char, 1, colsB))

    eq("the same columns keep the pool's rows", #AltStable.RowPoolFor(pools, "rep", colsA).rows, 1)
    local thunderCell = oldRow.byField.rep_81.cell
    local frames = 0
    local realCF = CreateFrame
    CreateFrame = function(...) frames = frames + 1; return realCF(...) end
    pool = AltStable.RowPoolFor(pools, "rep", colsB)
    eq("new columns: the pool keeps its rows (#378: frames are never freed)", pool.rows[1], oldRow)
    local ok, err = pcall(AltStable.RenderRow, oldRow, char, 1, colsB)
    check("  set up again, the row renders the new faction", ok, tostring(err))
    eq("  in a cell of its own", oldRow.cells[3], oldRow.byField.rep_576.cell)
    eq("  the columns it had keep their cells", oldRow.cells[2], thunderCell)
    eq("  two dividers for three columns", #oldRow.dividers, 2)
    local timberCell = oldRow.byField.rep_576.cell
    local made = frames
    pool = AltStable.RowPoolFor(pools, "rep", colsA)
    check("back to the old columns: the one it no longer shows is hidden and blank",
          not timberCell:IsShown() and (timberCell:GetText() or "") == "")
    eq("  one divider again", #oldRow.dividers, 1)
    AltStable.RowPoolFor(pools, "rep", colsB)
    eq("  and shown again, the same cell", oldRow.cells[3], timberCell)
    check("  shown", timberCell:IsShown())
    for _ = 1, 5 do
        AltStable.RowPoolFor(pools, "rep", colsB)
        AltStable.RowPoolFor(pools, "rep", colsA)
    end
    eq("  toggling again and again makes no new frame", frames, made)
    CreateFrame = realCF
    AltStable.RowPoolFor(pools, "rep", { colsA[1] })
    eq("one column: no divider in use", #oldRow.dividers, 0)
    check("  the pool's are hidden", not oldRow.dividerPool[1]:IsShown())

    -- Hover buttons only on a character's row, once it is rendered (Codex
    -- review of #494): a pooled row turned filler or group band must not
    -- keep the last character's under a blank cell.
    AltStable.RowPoolFor(pools, "rep", colsB)
    local tip = oldRow.repTips[3]
    check("set up for new columns, a hover button waits for the render", tip and not tip:IsShown())
    check("  a column it already showed too", oldRow.repTips[1] and not oldRow.repTips[1]:IsShown())
    AltStable.RenderRow(oldRow, char, 1, colsB)
    check("  rendered for a character, it is on", tip:IsShown())
    AltStable.RenderFillerRow(oldRow, 2)
    check("  a filler row's are off", not tip:IsShown())
    AltStable.RenderRow(oldRow, char, 1, colsB)
    AltStable.RenderGroupRow(oldRow, { kind = "group", realm = "R", count = 1 })
    check("  and a group row's", not tip:IsShown())
    AltStable.RenderRow(oldRow, char, 1, colsB)
    check("  back to a character, on again", tip:IsShown())
    check("another section's pool is untouched",
          AltStable.RowPoolFor(pools, "gear", colsA) ~= pool)
end

-- A reputation cell's tooltip (#396): the standing, then the progress within
-- it when the record has it.
do
    local col = { label = "Orgrimmar", field = "rep_76", type = "rep", width = 22 }
    local row = AltStable.CreateRow(nil, 20, { col })
    local tip = row.repTips[1]
    local function Hover(char)
        AltStable.RenderRow(row, char, 1, { col })
        WoW.tooltipLines = {}
        tip:GetScript("OnEnter")(tip)
        return table.concat(WoW.tooltipLines, "|")
    end
    eq("the tooltip gives the progress within the standing",
       Hover({ guid = "g", name = "N", rep_76 = 6, rep_76_v = 1234, rep_76_max = 12000 }),
       "Orgrimmar|Honored  1234 / 12000")
    eq("  the standing alone without it (an older peer, Exalted)",
       Hover({ guid = "g", name = "N", rep_76 = 8 }), "Orgrimmar|Exalted")
    eq("  nor half of it", Hover({ guid = "g", name = "N", rep_76 = 4, rep_76_v = 5 }), "Orgrimmar|Neutral")
    GameTooltip:Hide()
end

-- SheetUI doesn't load under the stubs: check that a data refresh rebuilds the
-- Reputations columns, so a faction met or synced while the tab is open shows,
-- and that rows come from the column-aware pool.
do
    local h = io.open("SheetUI.lua", "r")
    local sheet = h and h:read("*a") or ""
    if h then h:close() end
    local refreshBody = sheet:match("local function Refresh%(%)(.-)\nend")
    check("a sheet refresh rebuilds the data-driven Reputations columns",
          refreshBody ~= nil and refreshBody:find("RebuildDataDrivenColumns()", 1, true) ~= nil)
    -- "An icon header keeps the sort tint when the cursor leaves" was a text
    -- search here; it is a behaviour test in test_sheetui.lua now (#160).
    check("the sheet takes its rows from the column-aware pool",
          sheet:find("AltStable.RowPoolFor(rowPools, activeSection.id, scrollableCols)", 1, true) ~= nil)
end

-- Faction comes from the client, not from the race (#22). Forever's Skyborne is
-- ONE race key on both sides, so a race-to-faction table gets one of them wrong
-- - silently, in a file the user pastes into a spreadsheet.
do
    WoW.reset()
    WoW.faction = "Alliance"
    AltStableDB = {}
    pcall(AltStable.ScanCharacter)
    local c = AltStableDB[UnitGUID("player")]
    eq("the scan records the faction the client reports", c and c.faction, "Alliance")
    WoW.faction = "Horde"
    pcall(AltStable.ScanCharacter)
    eq("  and follows it on the other side", AltStableDB[UnitGUID("player")].faction, "Horde")
    WoW.reset()
end

-- Export: one column per tracked faction, all of them, in table order - the
-- layout can't depend on which factions anyone has met.
AltStable.CompanionShown = AltStable.CompanionShown or function() return true end   -- Core's (#779)
dofile("Export.lua")

-- The export window comes up ABOVE the sheet. Both were DIALOG and toplevel, so
-- whichever was raised last won, and clicking the sheet raised it - survivable
-- while the sheet let clicks through to what was under it, dead in the overlap
-- since it takes the mouse (#74). The sheet is MEDIUM since #658.
do
    local raised = 0
    local held = AltStable._test and AltStable._test.ExportFrame
    AltStableDB = AltStableDB or {}
    -- Built with the glass skin off (the flat skin): the flat dark backdrop,
    -- as the item search has it (owner, 2026-12-06; glass is test_sheetui's).
    local realGlass = AltStable.SkinIsGlass
    AltStable.SkinIsGlass = function() return false end
    local ok = pcall(AltStable.ShowExport)
    AltStable.SkinIsGlass = realGlass
    check("the export window opens", ok == true)
    local f = _G["AltStableExport"]
    check("  and is a real frame", f ~= nil)
    eq("  the flat skin: the flat backdrop", f and f:GetBackdrop() and f:GetBackdrop().bgFile,
       "Interface/Buttons/WHITE8X8")
    check("  no reading surface", f and f.surface == nil)
    if f then
        f.Raise = function(self) raised = raised + 1; return self end
        pcall(AltStable.ShowExport)
        check("  raised above whatever was over it", raised > 0, tostring(raised))
        f:Hide()
    end
end

-- #470: the window draws no raw text - the game's fonts draw a tab, which
-- makes Sheets split a paste into columns, as a box. The TSV sits in an
-- invisible box, selected and focused, for the player's Ctrl+C (addons can't
-- write the clipboard on Forever).
do
    local held = AltStableDB
    AltStableDB = {
        a = { name = "Ann", realm = "R", class = "MAGE", race = "Human", level = 60 },
        b = { name = "Bob", realm = "R", class = "MAGE", race = "Orc", level = 50 },
    }
    AltStable.ShowExport()
    local f = _G["AltStableExport"]
    local box = f.editBox
    local text = box:GetText() or ""
    check("#470: the box holds the TSV, tabs and all", text:find("\t", 1, true) ~= nil, text:sub(1, 40))
    eq("  the header and a line per character", select(2, text:gsub("\n", "")) + 1, 3)
    eq("  and is never drawn", box:GetAlpha(), 0)
    -- Alpha didn't hide the selection in game: grey bars up the screen.
    eq("  its selection is transparent", box._highlightColor and box._highlightColor[4], 0)
    eq("  so is its text", box:GetTextColor() and select(4, box:GetTextColor()), 0)
    check("  and it sits in a frame that clips it", box:GetParent():DoesClipChildren())
    local hw, hh = box:GetParent():GetWidth(), box:GetParent():GetHeight()
    check("  one pixel at most", hw <= 1 and hh <= 1, hw .. "x" .. hh)
    check("  nor takes the mouse", not box:IsMouseEnabled())
    check("  selected", box._highlighted == true)
    check("  and focused, for Ctrl+C", box:HasFocus())
    local cols = 1
    for _ in AltStable._test.ExportHeader():gmatch("\t") do cols = cols + 1 end
    eq("the window says what is ready", f.status:GetText(),
       ("Ready to copy: 2 characters, %d columns."):format(cols))
    check("  and what to do", (f.how:GetText() or ""):find("Ctrl+C", 1, true) ~= nil, f.how:GetText())
    -- Typing can't change it.
    box:SetText("x")
    box:GetScript("OnTextChanged")(box, true)
    eq("typing doesn't change the text", box:GetText(), text)
    box:SetText(text)
    box:GetScript("OnTextChanged")(box, false)
    eq("  our own SetText stands", box:GetText(), text)
    -- Focus lost, then Select again.
    box:ClearFocus()
    box:GetScript("OnEditFocusLost")(box)
    check("losing the selection says so", (f.how:GetText() or ""):find("Select again", 1, true) ~= nil, f.how:GetText())
    box._highlighted = nil
    f.again:GetScript("OnClick")(f.again)
    check("Select again selects it", box._highlighted == true)
    check("  and focuses it", box:HasFocus())
    -- A caret key collapses the selection with the box still focused: the
    -- key's release selects it all again, and the line still holds.
    box._highlighted = nil
    box:GetScript("OnKeyUp")(box, "END")
    check("a caret key's release selects the whole text again", box._highlighted == true)
    check("  and the line says it is selected", (f.how:GetText() or ""):find("Ctrl+C now", 1, true) ~= nil, f.how:GetText())
    box._highlighted = nil
    box:GetScript("OnEditFocusGained")(box)
    check("focus regained selects all", box._highlighted == true)
    check("  and says so", (f.how:GetText() or ""):find("Ctrl+C now", 1, true) ~= nil, f.how:GetText())
    -- The companion's Google Sheet, beside the close button.
    WoW.tooltipLines = {}
    f.info:GetScript("OnEnter")(f.info)
    local tip = table.concat(WoW.tooltipLines, "|")
    check("the info icon names the companion", tip:find("AltStable Companion", 1, true) ~= nil, tip)
    check("  and the Google Sheet", tip:find("Google", 1, true) ~= nil, tip)
    local copied
    local realCopy, realURL = AltStable.ShowCopyText, AltStable.COMPANION_URL
    AltStable.COMPANION_URL = realURL or "https://example.invalid/releases"
    AltStable.ShowCopyText = function(_, t) copied = t end
    f.info:GetScript("OnClick")(f.info)
    eq("  a click offers the download link", copied, AltStable.COMPANION_URL)
    AltStable.ShowCopyText, AltStable.COMPANION_URL = realCopy, realURL
    check("  the icon is there", f.info:IsShown())
    local realShown = AltStable.CompanionShown
    AltStable.CompanionShown = function() return false end
    f:GetScript("OnShow")(f)
    check("  not where the Companion isn't shown (#779)", not f.info:IsShown())
    AltStable.CompanionShown = realShown
    f:GetScript("OnShow")(f)
    -- Only what the fonts draw: no tab, no arrow, in anything on screen.
    for _, s in ipairs({ f.status:GetText() or "", f.how:GetText() or "", tip, "Select again" }) do
        check("no tab or arrow on screen: " .. s:sub(1, 30),
              not s:find("\t", 1, true) and not s:find("\226\134\146", 1, true))
    end
    box:GetScript("OnEditFocusLost")(box)
    check("  nor in the lost-selection line", not (f.how:GetText() or ""):find("\226\134\146", 1, true))
    f:Hide()
    AltStableDB = { a = { name = "Solo", realm = "R", class = "MAGE", race = "Human", level = 1 } }
    AltStable.ShowExport()
    eq("one character is one character", f.status:GetText(), ("Ready to copy: 1 character, %d columns."):format(cols))
    f:Hide()
    AltStableDB = held
end

do
    local row = AltStable._test.ExportRow
    local function firstCols(line)
        local out = {}
        for field in (line .. "	"):gmatch("([^	]*)	") do out[#out + 1] = field end
        return out
    end
    -- Column 5 is Faction (Name, Realm, Class, Race, Faction, ...).
    local horde = firstCols(row({ name = "A", realm = "R", class = "MAGE", race = "Skyborne",
                                  faction = "Horde", level = 60 }))
    local ally  = firstCols(row({ name = "B", realm = "R", class = "MAGE", race = "Skyborne",
                                  faction = "Alliance", level = 60 }))
    eq("a Horde Skyborne exports as H", horde[5], "H")
    eq("  and an Alliance one as A - the same race key", ally[5], "A")
    local old = firstCols(row({ name = "C", realm = "R", class = "WARRIOR", race = "Orc", level = 60 }))
    eq("a record with no faction falls back to the race guess", old[5], "H")
    -- Skyborne is on both sides: no stored faction, no guess (#433).
    local sky = firstCols(row({ name = "D", realm = "R", class = "MAGE", race = "Skyborne", level = 60 }))
    eq("a Skyborne record with no faction exports a blank faction", sky[5], "")
    eq("  in its own column: the race is still the fourth", sky[4], "Skyborne")
    local human = firstCols(row({ name = "E", realm = "R", class = "MAGE", race = "Human", level = 60 }))
    eq("a Human with no faction is still Alliance", human[5], "A")
    local none = firstCols(row({ name = "F", realm = "R", class = "MAGE", level = 60 }))
    eq("a record with neither faction nor race exports a blank faction", none[5], "")
    local unknown = firstCols(row({ name = "G", realm = "R", class = "MAGE", race = "Pandaren", level = 60 }))
    eq("  as does a race the export doesn't know", unknown[5], "")
end
-- A record scanned before #177, or synced from a peer still on that build,
-- holds ONE profession in both prof1 and prof2. The export reads each
-- profession's own field, so the second is not lost.
do
    local header, row = AltStable._test.ExportHeader, AltStable._test.ExportRow
    local function cols(line)
        local out = {}
        for field in (line .. "\t"):gmatch("([^\t]*)\t") do out[#out + 1] = field end
        return out
    end
    local names = cols(header())
    local function at(label)
        for i, n in ipairs(names) do if n == label then return i end end
    end
    local stale = cols(row({ name = "D", realm = "R", class = "MAGE", race = "Human", level = 20,
        prof1 = "Enchanting", prof1Skill = 3, prof2 = "Enchanting", prof2Skill = 3,
        prof_Enchanting = 3, prof_Tailoring = 32, cooking = 3 }))
    check("the export has a Tailoring column", at("Tailoring") ~= nil)
    eq("a stale prof1 = prof2 record still exports its second profession", stale[at("Tailoring") or 0], "32")
    eq("  and the first", stale[at("Enchanting") or 0], "3")
    eq("  a profession it does not have stays blank", stale[at("Alchemy") or 0], "")
    eq("  secondaries as before", stale[at("Cooking") or 0], "3")
end
do
    local header, row = AltStable._test.ExportHeader, AltStable._test.ExportRow
    local function cols(line)
        local out = {}
        for c in (line .. "\t"):gmatch("([^\t]*)\t") do out[#out + 1] = c end
        return out
    end
    local h = cols(header())
    local nReps = #AltStable.REPUTATIONS
    eq("the last export column is the last tracked faction", h[#h], AltStable.REPUTATIONS[nReps].label)
    local orgCol
    for i, c in ipairs(h) do if c == "Orgrimmar" then orgCol = i end end
    check("Orgrimmar has an export column", orgCol ~= nil)
    local r = cols(row({ name = "Kalden", realm = "Eldwyn", class = "MAGE", level = 14,
                         rep_76 = 4, rep_2778 = 5 }))
    eq("a row has a cell for every header column", #r, #h)
    eq("  and the standing lands in its faction's column", orgCol and r[orgCol], "N")
    check("no TBC reputation columns remain",
          not header():find("Aldor", 1, true) and not header():find("Thrallmar", 1, true))
end

-- The renderer reads the live rested values for the player's own row and
-- DIVIDES them: a secret there would throw while drawing, taking out the row.
do
    local realExh, realMax = GetXPExhaustion, UnitXPMax
    GetXPExhaustion = function() return WoW.secret(120) end
    UnitXPMax = function() return 400 end
    local me = { guid = UnitGUID("player"), level = 20, restPercent = 40,
                 restTimestamp = WoW.now, restedArea = false }
    local ok, pct = pcall(rested, me)
    check("a secret rested value does not throw while rendering", ok, tostring(pct))
    eq("  and the row falls back to the stored snapshot", ok and pct, 40)
    GetXPExhaustion, UnitXPMax = realExh, realMax
end

-- No TBC level cap left in the code: the cap is AltStable.API.LevelCap().
for _, f in ipairs({ "RowRenderer.lua", "Core.lua", "Scanner.lua", "Config.lua",
                     "Plugins/Warband/AltStableWarband.lua" }) do
    local src = io.open(f):read("*a")
    check(f .. " has no hard-coded level cap",
          not src:find("%f[%w_]lvl%s*[<>]=?%s*[1-9]") and not src:find("char%.level,%s*%d")
          and not src:find("[cC]ap%s*=%s*%d") and not src:find("Level%s*=%s*[1-9]%d"))
end

------------------------------------------------------------
-- Slash arguments: names contain a space now
------------------------------------------------------------

dofile("Core.lua")

local cmd, target = AltStable.ParseSlashArgs("sync Karvel Eldwyn")
eq("two-word name: command parses", cmd, "sync")
eq("  and the whole name survives", target, "Karvel Eldwyn")

cmd, target = AltStable.ParseSlashArgs("sync Karvel")
eq("one-word name still works", cmd, "sync")
eq("  target", target, "Karvel")

cmd, target = AltStable.ParseSlashArgs("sync")
eq("bare command", cmd, "sync")
eq("  no target", target, nil)

cmd, target = AltStable.ParseSlashArgs("")
eq("empty input yields empty command", cmd, "")
eq("  and no target", target, nil)

cmd, target = AltStable.ParseSlashArgs("  SYNC   Karvel Eldwyn  ")
eq("command is lowercased", cmd, "sync")
eq("  surrounding space is trimmed", target, "Karvel Eldwyn")

cmd, target = AltStable.ParseSlashArgs("whitelist Second Surname-RealmName")
eq("cross-realm target keeps its realm suffix", target, "Second Surname-RealmName")

-- The exact regression: the old pattern was anchored at both ends with a
-- single-token target, so three tokens matched neither it nor the fallback.
local function oldParse(args)
    local c, t = args:match("^(%S+)%s+(%S+)$")
    if not c then c = args:match("^(%S+)$") end
    return c and c:lower() or "", t
end
eq("the old pattern returned an empty command (silent no-op)",
   (oldParse("sync Karvel Eldwyn")), "")

------------------------------------------------------------
-- /alts whitelist
--
-- "No whitelisted peers configured. Add some with /alts whitelist <name>."
-- pointed at a branch that did not exist: the command fell through to the
-- bare-/alts default and silently opened the sheet instead. These assert the
-- branch exists and mutates the list GetSyncTargets actually whispers.
------------------------------------------------------------

dofile("Config.lua")

AltStableConfig = { whitelist = {} }

local function Slash(args)
    SlashCmdList["ALTSTABLE"](args)
    return WoW.chatOut[#WoW.chatOut] or ""
end

------------------------------------------------------------
-- /alts account
------------------------------------------------------------

AltStableConfig = { whitelist = {} }
AltStableDB = {}

local acct = Slash("account")
check("bare /alts account reports that none is set",
      acct:find("No account number set", 1, true) ~= nil, acct)

acct = Slash("account 2")
eq("setting one stores it", AltStableConfig.accountNumber, 2)
check("  and confirms", acct:find("set to 2", 1, true) ~= nil, acct)

acct = Slash("account")
check("bare /alts account now reports the value",
      acct:find("is 2", 1, true) ~= nil, acct)

-- A typo must not read as success. This printed a cheerful status line once.
acct = Slash("account one")
eq("a non-number leaves the value alone", AltStableConfig.accountNumber, 2)
check("  and says what it wants", acct:find("whole number", 1, true) ~= nil, acct)

for _, bad in ipairs({ "2.5", "-3", "0" }) do
    acct = Slash("account " .. bad)
    eq("'" .. bad .. "' is refused", AltStableConfig.accountNumber, 2)
end
-- Compared as a STRING on the wire, so hex would be stored as 16 and mean
-- nothing to a peer that wrote "0x10".
acct = Slash("account 0x10")
eq("hex is refused too", AltStableConfig.accountNumber, 2)

-- Characters scanned on THIS client carry the number; without re-tagging they
-- keep the old one and drop out of account-scoped syncs until each is played.
AltStableDB = {
    mine  = { guid = "mine",  name = "Mine",  scannedHere = true,  account = 2 },
    also  = { guid = "also",  name = "Also",  scannedHere = true,  account = 2 },
    peers = { guid = "peers", name = "Peer",  account = 7 },
}
acct = Slash("account 3")
eq("our own characters are re-tagged", AltStableDB.mine.account, 3)
eq("  all of them", AltStableDB.also.account, 3)
eq("  but never a peer's", AltStableDB.peers.account, 7)
check("  and it says how many", acct:find("re-tagged", 1, true) ~= nil, acct)

acct = Slash("account clear")
eq("clearing empties it", AltStableConfig.accountNumber, "")
check("  and says so", acct:find("cleared", 1, true) ~= nil, acct)
-- Clearing must untag our own records too, or this client presents MIXED
-- identities: alts scanned earlier still claim account 3 and are still sent to
-- peers under it, while the next one scanned carries none.
eq("  and untags our characters", AltStableDB.mine.account, "")
eq("  all of them", AltStableDB.also.account, "")
eq("  but still never a peer's", AltStableDB.peers.account, 7)
check("  and says how many", acct:find("untagged", 1, true) ~= nil, acct)
acct = Slash("account clear")
check("clearing twice is not an error", acct:find("was set", 1, true) ~= nil, acct)

AltStableConfig = { whitelist = {} }
AltStableDB = {}

local msg = Slash("whitelist Karvel Eldwyn")
eq("whitelist add stores the two-word name", AltStableConfig.whitelist[1], "Karvel Eldwyn")
check("  and says so", msg:find("Added", 1, true) ~= nil, msg)

msg = Slash("whitelist Karvel Eldwyn")
eq("a duplicate does not grow the list", #AltStableConfig.whitelist, 1)
check("  and says it is already there", msg:find("already", 1, true) ~= nil, msg)

Slash("whitelist Second Surname-RealmName")
eq("a cross-realm peer keeps its realm suffix",
   AltStableConfig.whitelist[2], "Second Surname-RealmName")

msg = Slash("whitelist")
check("bare whitelist lists every peer",
      msg:find("Karvel Eldwyn", 1, true) ~= nil
      and msg:find("Second Surname-RealmName", 1, true) ~= nil, msg)

msg = Slash("whitelist remove")
eq("a nameless remove does not add \"remove\" as a peer", #AltStableConfig.whitelist, 2)
check("  and prints usage", msg:find("Usage", 1, true) ~= nil, msg)

msg = Slash("whitelist remove Karvel Eldwyn")
eq("remove drops the named entry", #AltStableConfig.whitelist, 1)
eq("  and leaves the other one", AltStableConfig.whitelist[1], "Second Surname-RealmName")

msg = Slash("whitelist remove Nobody Here")
check("removing an absent peer says so",
      msg:find("not on the whitelist", 1, true) ~= nil, msg)

Slash("whitelist remove Second Surname-RealmName")
msg = Slash("whitelist")
check("an empty whitelist points at the add form",
      msg:find("/alts whitelist <name>", 1, true) ~= nil, msg)

------------------------------------------------------------
-- Adapted APIs must be taken as file-locals
--
-- Compat.lua deliberately does not inject into _G, so a call site that kept
-- the bare global name throws only when that exact path runs - RowRenderer's
-- BiS comparison shipped that way and blew up on a tooltip hover, long after
-- the two obvious crashes were fixed. Scan the shipped files instead of
-- waiting for the hover.
--
-- Nil-guarded calls (`X and X(...)`) are exempt: they cannot throw, and the
-- LOD-plugin wrappers in Core.lua use that form deliberately.
------------------------------------------------------------

local function ReadFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

-- Line comments go first, so prose naming an API cannot trip the scan.
local function CodeLines(src)
    local out = {}
    for line in (src .. "\n"):gmatch("([^\n]*)\n") do
        out[#out + 1] = line:match("^(.-)%-%-") or line
    end
    return out
end

local function BareCall(code, name)
    local init = 1
    while true do
        local a, b = code:find(name .. "%s*%(", init)
        if not a then return false end
        local prev = (a > 1) and code:sub(a - 1, a - 1) or " "
        if not prev:find("[%w_.:]") then return true end
        init = b + 1
    end
end

local compatSrc = ReadFile("Compat.lua")
check("Compat.lua is readable from the test cwd", compatSrc ~= nil)

local adapted = {}
for name in (compatSrc or ""):gmatch("API%.([%w_]+)%s*=") do
    if name ~= "missing" then adapted[#adapted + 1] = name end
end
check("the adapter exposes functions to scan for", #adapted > 5, tostring(#adapted))

local scanned = 0
for line in ((ReadFile("AltStable.toc") or "") .. "\n"):gmatch("([^\r\n]*)[\r\n]") do
    local fname = line:match("^%s*(%S+%.lua)%s*$")
    if fname and not fname:find("Libs") and fname ~= "Compat.lua" then
        local src = ReadFile(fname)
        if not src then
            check(fname .. " (listed in the .toc) is readable", false)
        else
            scanned = scanned + 1
            local lines = CodeLines(src)
            local whole = table.concat(lines, "\n")
            for _, name in ipairs(adapted) do
                local offender
                for i, code in ipairs(lines) do
                    if BareCall(code, name)
                       and not code:find(name .. "%s+and%s+" .. name .. "%s*%(") then
                        offender = i
                        break
                    end
                end
                if offender then
                    local bound = whole:find("local%s+" .. name .. "%s*=")
                        or whole:find("local%s+function%s+" .. name .. "%s*%(")
                    check(fname .. " takes a file-local alias for " .. name,
                          bound ~= nil,
                          "line " .. offender .. " calls bare " .. name
                          .. "() - Compat.lua does not inject globals")
                end
            end
        end
    end
end
check("the .toc scan reached the shipped files", scanned >= 8, tostring(scanned))

------------------------------------------------------------
-- One write path for AltStableConfig
--
-- What is worth pinning is that every mutation converges on one seam. That
-- mattered doubly while nothing survived a restart (#23); now that it does,
-- the seam is what makes a write reach disk at all.
------------------------------------------------------------

local changed = {}
local realOnChanged = AltStable.OnConfigChanged
AltStable.OnConfigChanged = function(key) changed[#changed + 1] = key end

AltStableConfig = { whitelist = {} }
AltStable.SetConfigValue("toastsEnabled", false)
eq("SetConfigValue assigns", AltStableConfig.toastsEnabled, false)
-- First: a synced setting's change also stamps its group (prefsStamps).
eq("  and reports the key", changed[1], "toastsEnabled")

changed = {}
Slash("whitelist Hook Target")
eq("adding a peer reports through the same hook", changed[#changed], "whitelist")
changed = {}
Slash("whitelist remove Hook Target")
eq("  and so does removing one", changed[#changed], "whitelist")

AltStable.OnConfigChanged = realOnChanged

-- SheetUI.lua is not loadable under wow_stubs.lua, so no behavioural test can
-- reach its handlers - reverting the checkbox to a bare assignment passes
-- every test above. Scan the source for the wiring instead, the same way the
-- adapted globals are scanned.
local function SourceHas(path, needle)
    local src = ReadFile(path)
    if not src then return false end
    for _, line in ipairs(CodeLines(src)) do
        if line:find(needle, 1, true) then return true end
    end
    return false
end

check("the Options checkboxes write through SetConfigValue",
      SourceHas("SheetUI.lua", "AltStable.SetConfigValue(savedKey"),
      "MakeOptCheckRow must not assign AltStableConfig[savedKey] directly")
-- The box no longer writes the config itself: both it and /alts account go
-- through AltStable.SetAccountNumber, which is the one place that writes. A
-- grep for the old call site would now fail while the behaviour is correct,
-- which is the trouble with grepping for implementations.
check("one seam owns the account number", type(AltStable.SetAccountNumber) == "function")
check("/alts account writes through SetConfigValue",
      SourceHas("Core.lua", 'SetConfigValue("accountNumber"'))

-- The whole seam, not a sample. Every file that ships is scanned for writes to
-- AltStableConfig; Config.lua is exempt because it owns the table. An
-- assignment must go through SetConfigValue, an in-place edit of a nested
-- table must be followed by OnConfigChanged within a few lines, and the only
-- exception is an idempotent `X = X or {}` initialiser. The first version of
-- this seam routed four writes and claimed to route all of them.
local function ConfigWriteViolations(path)
    local src = ReadFile(path)
    if not src then return { path .. " unreadable" } end
    local lines = CodeLines(src)
    local bad = {}
    -- Every assignment on the line, wherever it sits: the first version was
    -- anchored at line start, so `if x then AltStableConfig.theme = "dark" end`
    -- passed, and it skipped any line containing `==`, so
    -- `AltStableConfig.foo = (a == b)` passed too. `=[^=]` after the target
    -- rejects comparisons without discarding the rest of the line, and the
    -- target cannot contain `~ < >`, so `~=` `<=` `>=` never match.
    for i, code in ipairs(lines) do
        for lhs in code:gmatch("(AltStableConfig[%.%[][%w_%.%[%]\"']*)%s*=[^=]") do
            -- Initialisers are written `X = X or {}` throughout; anything else is
            -- a real write.
            if not code:find(lhs .. " = " .. lhs .. " or {}", 1, true) then
                local nested = lhs:find("^AltStableConfig%.[%w_]+[%.%[]")
                if nested then
                    local reported = false
                    for j = i, math.min(i + 3, #lines) do
                        if lines[j]:find("OnConfigChanged(", 1, true) then reported = true; break end
                    end
                    if not reported then bad[#bad + 1] = path .. ":" .. i .. "  " .. code end
                else
                    bad[#bad + 1] = path .. ":" .. i .. "  " .. code
                end
            end
        end
    end
    return bad
end

-- The lint must see writes it used to miss. Checked against synthetic lines
-- rather than by mutating a shipped file.
do
    local realRead = ReadFile
    local cases = {
        { src = 'if x then AltStableConfig.theme = "dark" end', want = 1,
          name = "an inline write mid-line" },
        { src = 'AltStableConfig.flag = (a == b)', want = 1,
          name = "a write whose value contains ==" },
        { src = 'if AltStableConfig.theme == "dark" then end', want = 0,
          name = "a comparison, which is not a write" },
        { src = 'if AltStableConfig.scale ~= 1 then end', want = 0,
          name = "a ~= comparison" },
        { src = 'AltStableConfig.plugins = AltStableConfig.plugins or {}', want = 0,
          name = "an idempotent initialiser" },
    }
    for _, c in ipairs(cases) do
        ReadFile = function() return c.src end
        local got = #ConfigWriteViolations("synthetic.lua")
        eq("the config lint flags " .. c.name, got, c.want)
    end
    ReadFile = realRead
end

for _, path in ipairs({ "Core.lua", "SheetUI.lua", "Theme.lua", "Toasts.lua",
                        "Scanner.lua", "Reputations.lua", "Columns.lua",
                        "RowRenderer.lua", "Export.lua", "Capture.lua", "AutoCapture.lua",
                        "Plugins/Warband/AltStableWarband.lua" }) do
    local bad = ConfigWriteViolations(path)
    check(path .. " writes AltStableConfig only through the seam", #bad == 0,
          table.concat(bad, " | "))
end

------------------------------------------------------------
-- The write stamp
--
-- Since 1.60.1.70009 this file comes back, so the marker records when it was
-- last written and by which build - the first thing worth knowing when a store
-- looks stale. It never announces anything: the sheet being full of alts is
-- the user-visible proof that the load worked.
------------------------------------------------------------

AltStableConfig = {}
WoW.chatOut = {}
AltStable.CheckSavedVariablesLoad()
check("stamping says nothing in chat", #WoW.chatOut == 0, WoW.chatOut[1] or "")
check("  and leaves a stamp", type(AltStableConfig.svLoadCheck) == "table"
      and AltStableConfig.svLoadCheck.stamp ~= nil)
check("  naming the build that wrote it", AltStableConfig.svLoadCheck.build == select(2, GetBuildInfo()),
      tostring(AltStableConfig.svLoadCheck.build))

-- Identity, not type: svLoadCheck is already a table from the call above, so
-- "it is a table" passes whether or not the reload branch ran at all.
local beforeReload = AltStableConfig.svLoadCheck
WoW.chatOut = {}
AltStable.HandleEnteringWorld(false, true)
check("a /reload is a write, so it re-stamps",
      AltStableConfig.svLoadCheck ~= beforeReload)
check("  still silently", #WoW.chatOut == 0, WoW.chatOut[1] or "")

-- Zoning fires the same event with both flags false: ignore it entirely.
local markerBefore = AltStableConfig.svLoadCheck
WoW.chatOut = {}
AltStable.HandleEnteringWorld(false, false)
check("a zone change says nothing", #WoW.chatOut == 0, WoW.chatOut[1] or "")
check("  and does not rewrite the marker", AltStableConfig.svLoadCheck == markerBefore)

-- A real login re-stamps, and still says nothing. The #23 announcement lived
-- here until 1.60.1.70009 fixed the client; a green line at every login saying
-- the file loaded would now be noise beside a sheet full of alts.
WoW.chatOut = {}
AltStable.HandleEnteringWorld(true, false)
check("a real login re-stamps", AltStableConfig.svLoadCheck ~= markerBefore)
check("  and announces nothing", #WoW.chatOut == 0, WoW.chatOut[1] or "")

------------------------------------------------------------
-- No build is announced at login (#541)
--
-- A new build with the same Interface is a diff, checked centrally; only an
-- Interface bump is a re-check here. So a login on a build other than the
-- last one measured, on a development copy, prints nothing about it.
------------------------------------------------------------

do
    local realBuildInfo, realMeta = GetBuildInfo, AltStable.API.GetAddOnMetadata
    GetBuildInfo = function() return "1.60.2", "70001", "Oct 01 2026", 16001 end
    AltStable.API.GetAddOnMetadata = function(_, field) return field == "Version" and "dev-9ea1f00" or nil end
    WoW.chatOut = {}
    WoW.fire("PLAYER_LOGIN")
    local said = table.concat(WoW.chatOut, " / ")
    check("a login on another build, on a dev copy, says nothing about the build",
          not said:find("70001", 1, true) and not said:lower():find("build", 1, true), said)
    check("  and there is no build constant or check left",
          AltStable.MEASURED_ON_BUILD == nil and AltStable.CheckClientBuild == nil and AltStable.IsDevBuild == nil)
    GetBuildInfo, AltStable.API.GetAddOnMetadata = realBuildInfo, realMeta
end

------------------------------------------------------------
-- A scan marks the character as this client's own
--
-- scannedHere is what stops a peer's echo of our character from being merged
-- over our own scan (#20). The merge tests seed it by hand, so without this a
-- scanner that stopped setting it would leave ownership silently dead in game
-- while every merge test still passed. Only the marker is under test: it is set
-- as the scan starts, before the stat reads a later stub gap stops, so the
-- partial scan still proves it - and moving it to the end would fail here.
------------------------------------------------------------

AltStableDB = AltStableDB or {}
pcall(AltStable.ScanCharacter)
local scanned = AltStableDB[UnitGUID("player")]
check("scanning a character marks it as ours", scanned ~= nil and scanned.scannedHere == true)
-- And stamps its provenance (#281): "self", with the time it was established.
check("  with provenance self", scanned ~= nil and scanned.provKind == "self")
check("  stamped with a time", scanned ~= nil and type(scanned.provAt) == "number")
do
    -- A record a peer had marked as its own account's: our scan is the truth.
    AltStableDB[UnitGUID("player")] = { guid = UnitGUID("player"), name = "Was",
        provKind = "own-account", provAt = 5, provVia = "Bee Surname" }
    pcall(AltStable.ScanCharacter)
    local again = AltStableDB[UnitGUID("player")]
    check("  a scan turns an own-account mark into self", again.provKind == "self" and again.provVia == nil)
end

-- UnitXPMax 0 (Retail's value at the cap; unmeasured on Forever). At the cap the
-- zero is real; below it the read is bad, and must not become a 1-XP level
-- (10000% rested) that displays, sorts and syncs.
local function scanXP(level, xpMax, prior)
    WoW.reset()
    WoW.level, WoW.xpMax, WoW.restXP, WoW.xp = level, xpMax, 100, 50
    AltStableDB = { [UnitGUID("player")] = prior }
    pcall(AltStable.ScanCharacter)
    return AltStableDB[UnitGUID("player")]
end
local c = scanXP(60, 0, nil)
eq("at the cap, a zero maximum scans as no rested XP", c and c.restPercent, 0)
eq("  and no XP progress", c and c.xpPercent, 0)
c = scanXP(59, 0, { guid = UnitGUID("player"), restPercent = 40, xpPercent = 25, xpMax = 400, restTimestamp = 123 })
eq("below the cap, a zero maximum keeps the last rested %", c and c.restPercent, 40)
eq("  and XP %", c and c.xpPercent, 25)
eq("  and the snapshot time it extrapolates from", c and c.restTimestamp, 123)
c = scanXP(59, 400, nil)
eq("a real maximum still scans: 100 of 400 rested", c and c.restPercent, 25)
eq("  and 50 of 400 through the level", c and c.xpPercent, 12)
-- The Well Rested Legacy talent (#352) is recorded as a number, so it syncs as one.
eq("no Well Rested talent scans as 0", c and c.wellRested, 0)
do
    WoW.reset()
    WoW.playerSpells[1225478] = true
    AltStableDB = {}
    pcall(AltStable.ScanCharacter)
    local w = AltStableDB[UnitGUID("player")]
    eq("the Well Rested talent (spell 1225478) scans as 1", w and w.wellRested, 1)
    WoW.playerSpells[1225478] = nil
    w.wellRested = 1
    pcall(AltStable.ScanCharacter)
    eq("  and unlearning it scans back to 0", w.wellRested, 0)
end
WoW.reset()

-- The gem audit's quality setting is RETIRED, and a profile that already has it
-- must come back without it. It was written to real profiles on disk, and a key
-- nothing reads is one the next reader has to work out the meaning of - so it is
-- cleared rather than merely no longer defaulted.
--
-- auditMinLevel is the one that must NOT go with it. Both were cleared at first,
-- on the argument that enchants need no threshold - but that argument is about
-- QUALITY, and a level gate is a different setting. The pair is asserted
-- together because that is the mistake: they look alike and are not.
if AltStable.EnsureConfigDefaults then
    AltStableConfig = {}
    AltStable.EnsureConfigDefaults()
    eq("a fresh profile has no gem-quality setting", AltStableConfig.minGemQuality, nil)
    local cap = AltStable.API.LevelCap()
    eq("  but it does have an audit level, defaulted to the cap",
       AltStableConfig.auditMinLevel, cap)

    -- The case that matters: an existing profile carrying both.
    AltStableConfig = { minGemQuality = 3, auditMinLevel = 42 }
    AltStable.EnsureConfigDefaults()
    eq("an existing profile has the gem setting cleared", AltStableConfig.minGemQuality, nil)
    eq("  and its audit level left alone, not overwritten with the default",
       AltStableConfig.auditMinLevel, 42)

    -- And nothing else went with them.
    check("the settings around them survive",
          AltStableConfig.syncMode ~= nil and AltStableConfig.hiddenCharacters ~= nil)
else
    check("EnsureConfigDefaults is exposed", false)
end

------------------------------------------------------------
-- Melee crit, for the detail pane's Combat section (#91)
------------------------------------------------------------
-- Both exist in Vanilla and are read straight off the player. The two stats
-- beside them in AltTracker's table are deliberately NOT collected: there is
-- no haste rating pre-TBC and resilience is a TBC PvP stat, so scanning them
-- as zero would have the pane report a real 0% for something the game does
-- not have.

do
    WoW.critChance, WoW.hitModifier = 17.25, 4
    WoW.items[5001] = { name = "A Shield", quality = 2, ilvl = 40,
                        itemType = "Armor", subType = "Shields",
                        equipLoc = "INVTYPE_SHIELD" }
    WoW.equipped[17] = "|Hitem:5001|h[A Shield]|h"
    AltStableDB = {}
    AltStable.ScanCharacter()

    local me = AltStableDB[UnitGUID("player")]
    check("the scan stored a character", type(me) == "table")
    if me then
        eq("melee crit is scanned", me.stat_crit, 17.25)
        eq("haste is not scanned", me.stat_haste, nil)
        eq("  nor resilience", me.stat_resilience, nil)

        -- Bonus hit IS scanned now. MEASURED on 1.60.1.70009: GetHitModifier
        -- printed 0, not ABSENT and not nil, so the function works and Core has
        -- taken stat_hitpct off RETIRED_FIELDS.
        --
        -- Asserted as the stubbed VALUE, not merely non-nil: the field reads
        -- non-nil from a producer that wrote a constant, and the point is that it
        -- carries what the client answered.
        eq("bonus hit is scanned", me.stat_hitpct, 4)

        check("the stats around them are still there",
              me.stat_ap ~= nil and me.stat_defense ~= nil and me.stat_armor ~= nil)

        -- The equip location is NOT stored. It is resolved on demand from
        -- gearid_, which is synced, so storing it would be seventeen keys per
        -- character carrying a fact already on the wire - and one that the
        -- sync boundary then had to strip, leaving every remote character
        -- unable to answer it at all.
        eq("the equip location is not stored", me.gearloc_offhand, nil)
        check("  because the id it is derived from is",
              (tonumber(me.gearid_offhand) or 0) == 5001, tostring(me.gearid_offhand))
    end

    -- A client without them must not crash the scan. Neither is guaranteed on
    -- every build, and the scan runs on login before anything else works - so an
    -- unguarded call there takes the whole login path down, not one stat.
    --
    -- Both are cleared, and each is cleared ALONE as well: a single test with
    -- both missing passes for a scanner that guards one of them and calls the
    -- other, because the first guard returns before the second line runs.
    local realCrit, realHit = GetCritChance, GetHitModifier
    for _, case in ipairs({ { crit = false, hit = false, what = "neither" },
                            { crit = true,  hit = false, what = "no GetHitModifier" },
                            { crit = false, hit = true,  what = "no GetCritChance" } }) do
        GetCritChance = case.crit and realCrit or nil
        GetHitModifier = case.hit and realHit or nil
        AltStableDB = {}
        check(("a client with %s still scans"):format(case.what),
              pcall(AltStable.ScanCharacter))
        local bare = AltStableDB[UnitGUID("player")]
        if not case.crit then
            check("  and simply has no crit", bare == nil or bare.stat_crit == nil)
        end
        if not case.hit then
            check("  nor bonus hit", bare == nil or bare.stat_hitpct == nil)
        end
    end
    GetCritChance, GetHitModifier = realCrit, realHit
    WoW.critChance, WoW.hitModifier = 12.5, 3
end

------------------------------------------------------------
-- The enchant in words (#94), off the typed tooltip lines
------------------------------------------------------------
-- Measured on 1.60.1.70291: the permanent enchant is line type 15, and an
-- ordinary green "Equip:" line is type 0 - so the type is the discriminator,
-- and a green Equip line must never be read as an enchant.
do
    local LT = Enum.TooltipDataLineType
    local function L(t, text) return { type = t, leftText = text } end
    WoW.reset()
    WoW.items[5101] = { name = "Gown", quality = 2, ilvl = 20, itemType = "Armor", subType = "Cloth" }
    WoW.items[5102] = { name = "Bracers", quality = 1, ilvl = 15, itemType = "Armor", subType = "Cloth" }
    WoW.items[5103] = { name = "Gloves", quality = 2, ilvl = 12, itemType = "Armor", subType = "Cloth" }
    WoW.equipped[5]  = "|Hitem:5101:41::::::::|h[Gown]|h"
    WoW.equipped[9]  = "|Hitem:5102:41::::::::|h[Bracers]|h"
    WoW.equipped[10] = "|Hitem:5103|h[Gloves]|h"
    WoW.slotTooltip[5] = {
        L(LT.ItemName, "Gown"),
        L(LT.None, "Equip: Increases damage and healing done by magical spells and effects by up to 2."),
        L(LT.ItemEnchantmentPermanent, "Enchanted: Stamina +2"),
        L(LT.SellPrice, ""),
    }
    -- Colour codes and a line break: the field rides the wire as one line.
    WoW.slotTooltip[9] = { L(LT.ItemEnchantmentPermanent, "Enchanted: |cff00ff00Minor\nStamina|r") }
    WoW.slotTooltip[10] = {
        L(LT.ItemName, "Gloves"),
        L(LT.None, "Equip: Increases damage and healing done by magical spells and effects by up to 1."),
    }
    AltStableDB = {}
    AltStable.ScanCharacter()
    local me = AltStableDB[UnitGUID("player")] or {}
    eq("an enchant is stored in words, without the client's label", me.gearench_chest, "Stamina +2")
    eq("  colour codes and line breaks are stripped", me.gearench_wrist, "Minor Stamina")
    eq("a green Equip line is not an enchant", AltStable._testScanner.EnchantText(10), nil)
    eq("  an unenchanted slot stores nothing", me.gearench_hands, nil)
    eq("an empty slot has none", me.gearench_feet, nil)
    -- Only read when the link carries an enchant id: a tooltip per slot per
    -- scan is waste for the many slots that have none.
    do
        local realTip, reads = C_TooltipInfo, {}
        C_TooltipInfo = { GetInventoryItem = function(u, slot)
            reads[#reads + 1] = slot; return realTip.GetInventoryItem(u, slot) end }
        AltStable.ScanCharacter()
        table.sort(reads)
        eq("  the tooltip is read only for slots whose link has an enchant",
           table.concat(reads, ","), "5,9")
        C_TooltipInfo = realTip
    end
    -- A label with nothing after it is no words.
    WoW.slotTooltip[10] = { L(LT.ItemEnchantmentPermanent, "Enchanted: ") }
    eq("  an enchant line with no words reads as none", AltStable._testScanner.EnchantText(10), nil)
    WoW.slotTooltip[10] = nil

    -- Taking the item OFF clears its words: the scan resets the field, and an
    -- emptied slot is never read, so nothing else would.
    do
        local chest = WoW.equipped[5]
        WoW.equipped[5] = nil
        AltStable.ScanCharacter()
        eq("an item taken off takes its enchant's words with it",
           (AltStableDB[UnitGUID("player")] or {}).gearench_chest, nil)
        WoW.equipped[5] = chest
        AltStable.ScanCharacter()
        me = AltStableDB[UnitGUID("player")] or {}
    end

    -- The client's label is the localised global, not an English literal.
    local realLabel = ENCHANTED_TOOLTIP_LINE
    ENCHANTED_TOOLTIP_LINE = "Verzaubert: %s"
    WoW.slotTooltip[5] = { L(LT.ItemEnchantmentPermanent, "Verzaubert: Ausdauer +2") }
    eq("  the label is read from the client's own string",
       AltStable._testScanner.EnchantText(5), "Ausdauer +2")
    ENCHANTED_TOOLTIP_LINE = nil
    WoW.slotTooltip[5] = { L(LT.ItemEnchantmentPermanent, "Enchanted: Stamina +2") }
    eq("  and falls back to the English one", AltStable._testScanner.EnchantText(5), "Stamina +2")
    ENCHANTED_TOOLTIP_LINE = realLabel

    -- No API (or a tooltip with no lines yet): the scan does not die, and the
    -- words go rather than outliving the item they described - the Roster
    -- says "enchanted" off gearmod_ instead.
    local realTip = C_TooltipInfo
    C_TooltipInfo = nil
    check("a client without C_TooltipInfo still scans", pcall(AltStable.ScanCharacter))
    me = AltStableDB[UnitGUID("player")] or {}
    eq("  and stores no words", me.gearench_chest, nil)
    check("  while the enchant id is still there", (me.gearmod_chest or ""):find("^41:") ~= nil,
          tostring(me.gearmod_chest))
    C_TooltipInfo = realTip
    WoW.slotTooltip[5] = {}
    eq("a tooltip with no lines yet says nothing", AltStable._testScanner.EnchantText(5), nil)
    WoW.slotTooltip[5] = nil
    eq("an empty slot's tooltip says nothing", AltStable._testScanner.EnchantText(3), nil)
    C_TooltipInfo = { GetInventoryItem = function() error("boom") end }
    eq("  nor does one whose tooltip read throws", AltStable._testScanner.EnchantText(5), nil)
    C_TooltipInfo = realTip

    -- A cached-late item: the retry re-reads the words for the logged-in character.
    WoW.slotTooltip[9] = { L(LT.ItemEnchantmentPermanent, "Enchanted: Stamina +3") }
    eq("the cache retry re-reads a slot by key", AltStable.RereadEnchantText("wrist"), "Stamina +3")
    eq("  and an unknown key reads nothing", AltStable.RereadEnchantText("nope"), nil)
    eq("  nor a slot whose link has no enchant", AltStable.RereadEnchantText("hands"), nil)
    WoW.reset()
end

------------------------------------------------------------
-- The pet (#75), in the shapes measured on 70124
------------------------------------------------------------
do
    local guid = UnitGUID("player")
    local function scanAs(class)
        WoW.player.class = class
        pcall(AltStable.ScanCharacter)
        return AltStableDB[guid]
    end
    local CAT  = { slotID = 2, name = "Tarthosuk", familyName = "Cat",  displayID = 143626,
                   creatureID = 251245, petNumber = 1976870 }
    local BEAR = { slotID = 1, name = "Tarthosuk", familyName = "Bear", displayID = 136605,
                   creatureID = 250927, petNumber = 1806743 }
    local savedClass = WoW.player.class

    -- The owner's two pets SHARE A NAME. The cat is out, in slot 2; its GUID's
    -- last six hex digits are its petNumber (0x1E2A26 = 1976870).
    WoW.reset()
    AltStableDB = {}
    WoW.stable = { BEAR, CAT }
    WoW.pet = { guid = "Pet-0-4615-1-86241-165189-02001E2A26", name = "Tarthosuk" }
    local c = scanAs("HUNTER")
    eq("a hunter's pet is found by its petNumber", c.pet_display, 143626)
    eq("  its creature", c.pet_npc, 251245)
    eq("  its name", c.pet_name, "Tarthosuk")

    -- No petNumber match: the current Call Pet spell is the second witness.
    WoW.pet = { guid = "Pet-0-4615-1-86241-165189-zz", name = "Tarthosuk" }
    WoW.currentSpells = { [83242] = true }          -- Call Pet 2
    AltStableDB = {}
    c = scanAs("HUNTER")
    eq("without a petNumber, the Call Pet spell picks the slot", c.pet_display, 143626)

    -- Neither: NOT the name, which would pick whichever Tarthosuk came first.
    WoW.currentSpells = {}
    AltStableDB = {}
    c = scanAs("HUNTER")
    eq("with neither witness nothing is recorded, not a namesake", c.pet_display, nil)

    -- A demon: the GUID's npc, resolved to its display id.
    WoW.reset()
    AltStableDB = {}
    WoW.pet = { guid = "Pet-0-4621-0-208652-1860-010023C79D", name = "Hathnos" }
    WoW.creatureDisplays = { [1860] = 1132 }
    c = scanAs("WARLOCK")
    eq("a warlock's demon is its npc's display", c.pet_display, 1132)
    eq("  and its npc", c.pet_npc, 1860)

    -- Dismissed: the last pet seen stays. Everyone the Roster draws is logged
    -- out, often with the pet put away.
    WoW.pet = nil
    c = scanAs("WARLOCK")
    eq("a dismissed pet is remembered", c.pet_display, 1132)

    -- Another class with a pet out (a priest's mind control, say) records none.
    WoW.reset()
    AltStableDB = {}
    WoW.pet = { guid = "Creature-0-1-0-1-1860-0", name = "Thrall" }
    WoW.creatureDisplays = { [1860] = 1132 }
    c = scanAs("PRIEST")
    eq("only hunters and warlocks have a pet", c.pet_display, nil)

    WoW.player.class = savedClass
    WoW.reset()
    AltStableDB = {}
end

------------------------------------------------------------
-- A1 (docs/AUDIT.md): an uncached slot keeps the previous scan's values
------------------------------------------------------------
-- ResetCharacter zeroes every gear field before the gear loop, so an uncached
-- slot used to "keep" those zeros, and a Warband bag update stamped them as
-- fact a second later. The previous scan's level, quality, name and subtype
-- stay while the same item is in the slot; a different uncached item is
-- unknown and reads 0/"" until the cache answers (declared).
do
    WoW.reset()
    WoW.items[5002] = { name = "A Helm", quality = 3, ilvl = 55,
                        itemType = "Armor", subType = "Mail", equipLoc = "INVTYPE_HEAD" }
    WoW.equipped[1] = "|Hitem:5002|h[A Helm]|h"
    AltStableDB = {}
    AltStable.PendingGearSlots = nil
    AltStable.ScanCharacter()
    local me = AltStableDB[UnitGUID("player")] or {}
    eq("a cached helm scans its level", me.gear_head, 55)
    local stamped = me.lastUpdate

    -- A fresh login: the link is known, the item is not in the cache yet.
    WoW.items[5002] = nil
    AltStable.ScanCharacter()
    me = AltStableDB[UnitGUID("player")] or {}
    eq("A1: an uncached slot keeps the previous scan's level", me.gear_head, 55)
    eq("  its quality", me.gearq_head, 3)
    eq("  its name", me.gearname_head, "A Helm")
    eq("  and its subtype", me.gearsubtype_head, "Mail")
    eq("  the id is still written", me.gearid_head, 5002)
    check("  and the slot waits for the cache event",
          AltStable.PendingGearSlots ~= nil and AltStable.PendingGearSlots.head ~= nil)
    eq("  lastUpdate is withheld while a slot is pending", me.lastUpdate, stamped)

    -- The same item id under another link (a suffixed variant has another
    -- name): not the same item, so nothing is kept (Codex, PR #280).
    WoW.equipped[1] = "|Hitem:5002:0:0:0:0:0:123|h[A Helm of the Monkey]|h"
    AltStable.ScanCharacter()
    me = AltStableDB[UnitGUID("player")] or {}
    eq("  the same id under another link is unknown: no level", me.gear_head, 0)
    eq("  and no name", me.gearname_head, "")
    eq("  with the id still written", me.gearid_head, 5002)

    -- A different item, also uncached: unknown, not the old item's values.
    WoW.equipped[1] = "|Hitem:5003|h[Other Helm]|h"
    AltStable.ScanCharacter()
    me = AltStableDB[UnitGUID("player")] or {}
    eq("  a different uncached item reads 0 until the cache answers", me.gear_head, 0)
    eq("  and no name", me.gearname_head, "")
    eq("  with the new id", me.gearid_head, 5003)

    WoW.equipped[1] = nil
    AltStable.PendingGearSlots = nil
    WoW.reset()
    AltStableDB = {}
end

------------------------------------------------------------
-- A2 (docs/AUDIT.md): an empty skill list leaves the stored professions
------------------------------------------------------------
-- A character always has header lines, so zero lines is "not readable", not
-- "no skills": the stored values stay, as reputations already do. A list
-- that is there still clears a profession it no longer lists.
do
    local savedLines = WoW.skillLines
    local c = { prof1 = "Alchemy", prof1Skill = 120, prof1Max = 300, prof_Alchemy = 120, profmax_Alchemy = 300,
                prof2 = "Herbalism", prof_Herbalism = 47, fishing = 42, fishingMax = 150, cooking = 77 }
    WoW.skillLines = {}
    AltStable.ScanSkills(c)
    eq("A2: an empty skill list leaves the stored professions alone", c.prof1, "Alchemy")
    eq("  and their ranks", c.prof_Alchemy, 120)
    eq("  and the secondaries", c.fishing, 42)
    WoW.skillLines = {
        { name = "Class Skills", isHeader = true,  rank = 0,   maxRank = 0,   skillID = 7 },
        { name = "Alchemy",      isHeader = false, rank = 125, maxRank = 300, skillID = 171 },
    }
    AltStable.ScanSkills(c)
    eq("  a list that is there clears a profession it no longer lists", c.prof_Herbalism, nil)
    eq("  and prof2 with it", c.prof2, "")
    eq("  while the listed one updates", c.prof_Alchemy, 125)
    eq("  and a secondary no longer listed reads 0", c.fishing, 0)

    -- The real path: a login whose skill list is empty keeps the professions
    -- the last scan stored (the reset used to run before the list was read).
    AltStableDB = {}
    AltStable.ScanCharacter()
    local me = AltStableDB[UnitGUID("player")] or {}
    eq("a full scan records the profession", me.prof_Alchemy, 125)
    WoW.skillLines = {}
    AltStable.ScanCharacter()
    me = AltStableDB[UnitGUID("player")] or {}
    eq("  and a rescan with an empty list keeps it", me.prof_Alchemy, 125)
    eq("  and prof1", me.prof1, "Alchemy")

    WoW.skillLines = savedLines
    WoW.reset()
    AltStableDB = {}
end

------------------------------------------------------------
-- A3 (docs/AUDIT.md): a failed identity read keeps the stored value
------------------------------------------------------------
-- The name and the display id are the two reads with a known failure value
-- (nil and 0). A record that loses its name is an orphan to the Warband
-- store, and a 0 display id syncs as fact. Both keep the old value, as the
-- faction already does.
do
    WoW.reset()
    AltStableDB = {}
    AltStable.ScanCharacter()
    local me = AltStableDB[UnitGUID("player")] or {}
    eq("a scan stores the name", me.name, "Example Surname")
    eq("  and the display id", me.displayid, 56658)

    local savedName, savedDisplay = WoW.player.name, WoW.displayID
    WoW.player.name = ""          -- UnitName gives nothing: PlayerFullName is nil
    WoW.displayID = nil           -- no display id from the client: the read is 0
    AltStable.ScanCharacter()
    me = AltStableDB[UnitGUID("player")] or {}
    eq("A3: a scan that cannot read the name keeps the stored one", me.name, "Example Surname")
    eq("  and one that cannot read the display id keeps the stored one", me.displayid, 56658)

    WoW.player.name, WoW.displayID = savedName, savedDisplay
    AltStable.ScanCharacter()
    me = AltStableDB[UnitGUID("player")] or {}
    eq("  a readable name is written", me.name, "Example Surname")
    WoW.reset()
    AltStableDB = {}
end


------------------------------------------------------------
-- Helm and cloak (#485): never from ShowingHelm, never reset by a scan; the
-- scan hands the record to Drawn.lua for a reading that came before it.
do
    WoW.reset()
    AltStableDB = {}
    local realDrawn, handed = AltStable.Drawn, nil
    AltStable.Drawn = { OnScanned = function(char) handed = char end }
    local realHelm, realCloak = ShowingHelm, ShowingCloak
    ShowingHelm = function() return false end
    ShowingCloak = function() return false end
    pcall(AltStable.ScanCharacter)
    local me = AltStableDB[UnitGUID("player")]
    check("a scan hands its record to the drawn reader", me ~= nil and handed == me)
    eq("  and writes no helm flag of its own (ShowingHelm says hidden for everything)", me and me.hidehelm, nil)
    eq("  nor a cloak flag", me and me.hidecloak, nil)
    me.hidehelm, me.hidecloak, me.drawnAt = 1, 0, 5
    pcall(AltStable.ScanCharacter)
    check("  a flag the reader wrote survives the next scan", me.hidehelm == 1 and me.hidecloak == 0)
    ShowingHelm, ShowingCloak = realHelm, realCloak
    AltStable.Drawn = realDrawn
    AltStableDB = {}
    WoW.reset()
end
-- The Legacy talents (#500): the scan hands its record over the same way, for
-- a reading that came before the record existed.
do
    WoW.reset()
    AltStableDB = {}
    local realLegacy, handed = AltStable.LegacyTalents, nil
    AltStable.LegacyTalents = { OnScanned = function(char) handed = char end }
    pcall(AltStable.ScanCharacter)
    local me = AltStableDB[UnitGUID("player")]
    check("a scan hands its record to the Legacy talents reader", me ~= nil and handed == me)
    AltStable.LegacyTalents = realLegacy
    AltStableDB = {}
    WoW.reset()
end

------------------------------------------------------------
-- Hearthstone (#371)
------------------------------------------------------------
-- GetBindLocation() names the inn. The scan stores it as `bind`, and keeps
-- the last one while the client has no answer (early login).
do
    WoW.reset()
    WoW.bindLocation = "Thunderbrew Distillery"
    local API = AltStable.API
    eq("the inn is read", API.BindLocation(), "Thunderbrew Distillery")
    WoW.bindLocation = nil
    eq("  an empty answer is unknown", API.BindLocation(), nil)
    WoW.bindLocation = WoW.secret("Somewhere")
    eq("  so is a secret one", API.BindLocation(), nil)
    WoW.bindLocation = "Two\nLines"
    eq("  a line break can't split the wire line", API.BindLocation(), "Two Lines")
    local real = GetBindLocation
    GetBindLocation = function() error("boom") end
    eq("  a call that throws is unknown", API.BindLocation(), nil)
    GetBindLocation = real

    AltStableDB = {}
    WoW.bindLocation = "Gallows' End Tavern"
    pcall(AltStable.ScanCharacter)
    local c = AltStableDB[UnitGUID("player")]
    eq("the scan stores the inn", c and c.bind, "Gallows' End Tavern")
    WoW.bindLocation = nil
    pcall(AltStable.ScanCharacter)
    eq("  and keeps it when the client has no answer yet", c and c.bind, "Gallows' End Tavern")

    -- The column: on Account Summary, before Last Online, sorted as text.
    local col
    for _, x in ipairs(AltStable.Columns) do if x.field == "bind" then col = x end end
    check("a Hearthstone column exists", col ~= nil)
    check("  sorted as text", col and col.sortText)
    check("  on Account Summary, after Bags and Durability",
          io.open("SheetUI.lua"):read("*a"):find('"bags_free","mail_count","durMin","bind","zone","lastUpdate"', 1, true) ~= nil)
    if col then
        local row = AltStable.CreateRow(nil, 20, { col })
        AltStable.RenderRow(row, { guid = "Player-Hs-1", name = "H", bind = "The Crossroads" }, 1, { col })
        eq("  it shows the inn", row.cells[1]:GetText(), "The Crossroads")
        AltStable.RenderRow(row, { guid = "Player-Hs-1", name = "H" }, 1, { col })
        eq("  and is blank before the first read", row.cells[1]:GetText(), "")
    end
    AltStableDB = {}
    WoW.reset()
end

------------------------------------------------------------
-- Time played (#378): the column and its cell
------------------------------------------------------------
do
    dofile("Played.lua")
    AltStable._test.ResetPlayed()
    -- A reply before the first scan made the record: the scan writes it
    -- (Codex review of #496).
    WoW.reset()
    AltStableDB = {}
    AltStable.Played.OnReply(500, 50)
    pcall(AltStable.ScanCharacter)
    local me = AltStableDB[UnitGUID("player")]
    eq("a reply before the record is written by the first scan", me and me.played, 500)
    eq("  with the level's time", me and me.playedLevel, 50)
    AltStable._test.ResetPlayed()
    AltStableDB = {}
    local col
    for _, x in ipairs(AltStable.Columns) do if x.field == "played" then col = x end end
    check("a Played column exists", col ~= nil)
    check("  on Account Summary, after Last Online",
          io.open("SheetUI.lua"):read("*a"):find('"zone","lastUpdate","played"', 1, true) ~= nil)
    if col then
        eq("  sorted by the time played", col.sortValue({ played = 50 }), 50)
        eq("  unknown sorts as nothing (last)", col.sortValue({}), nil)
        local row = AltStable.CreateRow(nil, 20, { col })
        local char = { guid = "Player-Pl-1", name = "P", played = 212 * 86400 + 4 * 3600, playedLevel = 3600 }
        AltStable.RenderRow(row, char, 1, { col })
        eq("  the cell is compact", row.cells[1]:GetText(), "212d 4h")
        local tip = row.cellTips[1]
        check("  it has a tooltip", tip ~= nil)
        eq("  in words", tip and tip.line1, "Played: 7 months, 2 days, 4 hours")
        eq("  with the time at this level", tip and tip.line2, "At this level: 1 hour")
        eq("  as of the last time played, months explained", tip and tip.line3,
           "As of when it was last played (a month is 30 days, a year 365)")
        char.played = 5 * 3600
        AltStable.RenderRow(row, char, 1, { col })
        eq("  no months, nothing to explain", tip and tip.line3, "As of when it was last played")
        AltStable.RenderRow(row, { guid = "Player-Pl-2", name = "Q" }, 1, { col })
        eq("  unknown: a dim dash, not a 0", row.cells[1]:GetText(), "|cff888888\226\128\148|r")
        eq("  and the tooltip says so", tip and tip.line1, "Played: not known yet")
        eq("  and when it will be", tip and tip.line2, "Read the next time this character logs in.")
    end
    AltStableDB = {}
    WoW.reset()
end

------------------------------------------------------------
-- Merchant's Favor (#270)
------------------------------------------------------------
-- C_CurrencyInfo.GetCurrencyInfo returns a struct, the amount in `quantity`
-- (measured on 70938). Per character: the scan stores it as `favor`.
do
    WoW.reset()
    local API = AltStable.API
    eq("the currency is Wowhead's 3402", AltStable.FAVOR_CURRENCY, 3402)
    WoW.currencies[3402] = 12
    eq("the quantity is read from the struct", API.CurrencyQuantity(3402), 12)
    eq("  a currency the character never earned reads as 0", API.CurrencyQuantity(9999), 0)
    WoW.currencies[3402] = WoW.secret(7)
    eq("  a secret quantity reads as unknown, not as a number", API.CurrencyQuantity(3402), nil)
    local realGet = API.GetCurrencyInfo
    API.GetCurrencyInfo = function() error("boom") end
    eq("  a call that throws reads as unknown", API.CurrencyQuantity(3402), nil)
    API.GetCurrencyInfo = function() return nil end
    eq("  and so does no struct", API.CurrencyQuantity(3402), nil)
    API.GetCurrencyInfo = nil
    eq("  and a client without the call", API.CurrencyQuantity(3402), nil)
    API.GetCurrencyInfo = realGet

    WoW.currencies[3402] = 40
    AltStableDB = {}
    pcall(AltStable.ScanCharacter)
    local c = AltStableDB[UnitGUID("player")]
    eq("the scan stores the character's Favor", c and c.favor, 40)

    -- The column: on the Skills tab, after Riding, blank at none.
    local col
    for _, x in ipairs(AltStable.Columns) do if x.field == "favor" then col = x end end
    check("a Merchant's Favor column exists", col ~= nil)
    check("  in the professions' group, with the currency's icon",
          col and col.group == "prof" and col.profIcon == 135725)
    check("  on the Skills tab, after Riding, Lockpicking and Comprehension (#565)",
          io.open("SheetUI.lua"):read("*a"):find('"riding","lockpicking","comprehension","favor"', 1, true) ~= nil)
    if col then
        local row = AltStable.CreateRow(nil, 20, { col })
        AltStable.RenderRow(row, { guid = "Player-Fav-1", name = "F", favor = 25 }, 1, { col })
        eq("  a character with Favor shows the amount", row.cells[1]:GetText(), "25")
        AltStable.RenderRow(row, { guid = "Player-Fav-1", name = "F", favor = 0 }, 1, { col })
        eq("  none is blank, not a column of zeros", row.cells[1]:GetText(), "")
        AltStable.RenderRow(row, { guid = "Player-Fav-1", name = "F" }, 1, { col })
        eq("  and so is never read", row.cells[1]:GetText(), "")
    end
    AltStableDB = {}
    WoW.reset()
end


------------------------------------------------------------
-- Bag space (#346)
------------------------------------------------------------
-- The carried bags (backpack + the four slots) that take anything are counted;
-- a special bag (a family, or the reagent bag) is listed but not counted. The
-- bank is read only while it is open. Every field is flat, so it syncs.
do
    WoW.reset()
    local function full(n) local b = { size = n }; for i = 1, n do b[i] = { itemID = 1 } end; return b end
    local function setBags()
        WoW.containers = {
            [0] = { size = 16, [1] = { itemID = 1 }, [2] = { itemID = 2 } },   -- 14 free
            [1] = { size = 6 },                                                -- Linen Bag, 6 free
            [3] = { size = 8, family = 1 },                                    -- a quiver: not counted
            [4] = full(6),                                                     -- Linen Bag, full
        }
        WoW.equipped[31] = "item:4245"; WoW.equipped[33] = "item:2101"; WoW.equipped[34] = "item:4245"
        WoW.equipped[32] = nil; WoW.equipped[35] = nil
    end
    setBags()
    local s = AltStable.ReadBagSpace()
    check("the bags are read", s ~= nil)
    if s then
        eq("  the counted slots: backpack and the ordinary bags", s.slots, 28)
        eq("  and their free slots", s.free, 20)
        eq("  the backpack has no item", s.bags[0], "0,16,0")
        eq("  a bag: its item, slots and family", s.bags[1], "4245,6,0")
        eq("  an empty bag slot", s.bags[2], "0,0,0")
        eq("  a special bag keeps its family", s.bags[3], "2101,8,1")
        eq("  no reagent bag: nothing for it", s.bags[5], nil)
    end
    WoW.containers[5] = { size = 12, family = 0 }; WoW.equipped[35] = "item:9000"
    s = AltStable.ReadBagSpace()
    eq("a reagent bag is listed", s and s.bags[5], "9000,12,0")
    eq("  and not counted", s and s.slots, 28)
    WoW.containers[5] = nil; WoW.equipped[35] = nil

    WoW.containers[1] = nil
    eq("a bag whose size has not arrived: the read is unknown", AltStable.ReadBagSpace(), nil)
    setBags(); WoW.containers[0].size = 0
    eq("  and so is a backpack of no slots", AltStable.ReadBagSpace(), nil)
    setBags()

    local char = { bag_5 = "9000,12,0" }
    check("a first read changes the record", AltStable.ScanBagSpace(char))
    eq("  the counted slots", char.bags_slots, 28)
    eq("  the free ones", char.bags_free, 20)
    eq("  each bag", char.bag_1, "4245,6,0")
    eq("  a bag taken off goes", char.bag_5, nil)
    check("  a second read of the same bags changes nothing", not AltStable.ScanBagSpace(char))
    WoW.containers[1][1] = { itemID = 7 }
    check("  a looted item changes it", AltStable.ScanBagSpace(char))
    eq("  one free slot fewer", char.bags_free, 19)
    WoW.containers[1] = nil
    check("an unknown read writes nothing", not AltStable.ScanBagSpace(char))
    eq("  and keeps the last", char.bags_free, 19)
    setBags()

    -- The bank: its purchased tabs, each with its slots.
    WoW.bankTabs = { 6, 7 }
    WoW.containers[6] = { size = 48, [1] = { itemID = 1 } }
    WoW.containers[7] = { size = 48 }
    local b = {}
    check("the bank is read", AltStable.ScanBankSpace(b))
    eq("  its tabs", b.bank_tabs, 2)
    eq("  their slots", b.bank_slots, 96)
    eq("  and the free ones", b.bank_free, 95)
    eq("  as of now", b.bank_at, time())
    -- Container 7 is purchased bag slot 2 (#439): with a bag in it, 0 slots
    -- means its slots haven't arrived.
    WoW.containers[7] = { size = 0 }
    WoW.bankBags = { [2] = true }
    local b2 = {}
    check("a tab whose slots have not arrived: nothing is written", not AltStable.ScanBankSpace(b2))
    eq("  no tabs", b2.bank_tabs, nil)
    -- With no bag in it, 0 slots is an empty bag slot: the bank reads (#439).
    WoW.bankBags = {}
    local b3 = {}
    check("#439: an empty purchased bag slot doesn't stop the read", AltStable.ScanBankSpace(b3))
    eq("  its tabs are still both purchased ones", b3.bank_tabs, 2)
    eq("  its slots are the main bank's", b3.bank_slots, 48)
    eq("  and the free ones", b3.bank_free, 47)
    -- The main bank at 0 is never "empty": not loaded yet.
    WoW.containers[6] = { size = 0 }
    check("  the main bank at 0 slots: nothing is written", not AltStable.ScanBankSpace({}))
    WoW.containers[6] = { size = 48, [1] = { itemID = 1 } }
    -- Without the API to tell, a 0 is not trusted.
    local realExists = C_Item.DoesItemExist
    C_Item.DoesItemExist = nil
    check("  no C_Item.DoesItemExist: a 0 aborts", not AltStable.ScanBankSpace({}))
    C_Item.DoesItemExist = realExists
    -- Each bag slot's bag and size (#758), by container; not the main bank.
    WoW.bankTabs = { 6, 7, 8, 9, 10 }
    WoW.containers[7] = { size = 14 }
    WoW.containers[8] = { size = 8, family = 1 }
    WoW.containers[9] = { size = 0 }
    WoW.containers[10] = { size = 6 }
    WoW.bankBags = { [2] = 4245, [3] = 2101, [5] = true }
    local b4 = { bank_bag_12 = "4245,6,0" }
    check("#758: a bank with bags is read", AltStable.ScanBankSpace(b4))
    eq("  a bag: its item, slots and family", b4.bank_bag_7, "4245,14,0")
    eq("  a special bag keeps its family", b4.bank_bag_8, "2101,8,1")
    eq("  an empty bag slot", b4.bank_bag_9, "0,0,0")
    eq("  a bag whose item isn't told still has its size", b4.bank_bag_10, "0,6,0")
    eq("  nothing for the main bank", b4.bank_bag_6, nil)
    eq("  a slot no longer there goes", b4.bank_bag_12, nil)
    eq("  the totals count them all", b4.bank_slots .. "," .. b4.bank_free, "76,75")
    local realID = C_Item.GetItemID
    C_Item.GetItemID = nil
    check("  no C_Item.GetItemID: the bank still reads", AltStable.ScanBankSpace(b4))
    eq("    with the sizes", b4.bank_bag_7, "0,14,0")
    C_Item.GetItemID = realID
    AltStable.ScanBankSpace(b4)
    WoW.containers[10] = { size = 0 }
    check("  a bag whose slots haven't arrived: nothing is written", not AltStable.ScanBankSpace(b4))
    eq("    and the last read stays", b4.bank_bag_10, "0,6,0")
    WoW.bankTabs, WoW.bankBags = { 6, 7 }, {}
    WoW.containers[7], WoW.containers[8], WoW.containers[9], WoW.containers[10] = { size = 48 }, nil, nil, nil

    -- The scan writes the bags (not the bank: it waits for a visit).
    AltStableDB = {}
    pcall(AltStable.ScanCharacter)
    local c = AltStableDB[UnitGUID("player")]
    eq("the scan stores the bag space", c and c.bags_free, 20)
    eq("  not the bank", c and c.bank_tabs, nil)

    -- The column: on the Account Summary tab, after Gold.
    local col
    for _, x in ipairs(AltStable.Columns) do if x.field == "bags_free" then col = x end end
    check("a Bags column exists", col ~= nil and col.type == "bags")
    check("  on the Account Summary tab, after Gold",
          io.open("SheetUI.lua"):read("*a"):find('"money","bags_free",', 1, true) ~= nil)
    eq("the cell: free of total", AltStable.FormatBagSpace({ bags_slots = 72, bags_free = 14 }), "14/72")
    eq("  orange with a tenth or less left", AltStable.FormatBagSpace({ bags_slots = 72, bags_free = 7 }),
       "|cffff88007/72|r")
    eq("  red when full", AltStable.FormatBagSpace({ bags_slots = 72, bags_free = 0 }), "|cffff20200/72|r")
    eq("  blank before it is read", AltStable.FormatBagSpace({}), "")
    if col then
        local row = AltStable.CreateRow(nil, 20, { col })
        AltStable.RenderRow(row, c, 1, { col })
        eq("  a row shows it", row.cells[1]:GetText(), "20/28")
        local t = row.cellTips[1]
        if t then t:GetScript("OnEnter")(t) end
        check("  with a tooltip", t ~= nil and t.line1 == "Bags: 20 free of 28")
    end

    -- The tooltip: the bags in slot order, the bank, the spare bags.
    WoW.items[4245] = { name = "Linen Bag", classID = 1, subType = "Bag" }
    WoW.items[2101] = { name = "Light Quiver", classID = 11, subType = "Quiver" }
    WoW.items[2589] = { name = "Linen Cloth", classID = 7, subType = "Cloth" }
    WoW.items[856]  = { classID = 1, subType = "Bag" }   -- known class, name not cached
    c.bank_tabs, c.bank_slots, c.bank_free, c.bank_at = 2, 96, 95, time() - 120
    local heldMaps = AltStable.ItemMapsFor
    AltStable.ItemMapsFor = function(guid)
        if guid ~= c.guid then return nil end
        return { bags = { [4245] = 2, [2589] = 5 }, bank = { [4245] = 1, [856] = 1 } }
    end
    WoW.itemLoadRequests = {}
    local title, lines = AltStable.BagSpaceTooltip(c)
    eq("the tooltip's title", title, "Bags: 20 free of 28")
    local text = table.concat(lines, "|")
    eq("  the bags in slot order", table.concat({ lines[1], lines[2], lines[3], lines[4], lines[5] }, "|"),
       "Backpack: 16 slots|Linen Bag: 6 slots||cff888888Empty bag slot|r"
       .. "|Light Quiver: 8 slots |cff888888(Quiver, not counted)|r|Linen Bag: 6 slots")
    check("  the bank: free of its slots", text:find("|Bank: 95 free of 96|", 1, true) ~= nil, text)
    check("  read by an older version: its bags at the next visit",
          text:find("|  |cff888888Its bags show after the next bank visit|r|", 1, true) ~= nil, text)
    check("  the bag slots not bought", text:find("|  |cff8888887 bag slots not bought yet|r|", 1, true) ~= nil, text)
    check("  never called tabs", not text:find("tab", 1, true), text)
    check("  and when it was seen", text:find("Last visit:|r |cff88ff882m ago|r", 1, true) ~= nil, text)
    check("  the spare bags, carried", text:find("  Linen Bag x2 |cff888888(carried)|r", 1, true) ~= nil, text)
    check("  and in the bank", text:find("  Linen Bag |cff888888(in the bank)|r", 1, true) ~= nil, text)
    check("  a bag not cached yet by its id", text:find("  item 856 |cff888888(in the bank)|r", 1, true) ~= nil, text)
    eq("  whose name is asked for", WoW.itemLoadRequests[1], 856)
    check("  cloth is not a bag", not text:find("Linen Cloth", 1, true))
    -- Built on hover, from the data as it is then (Codex review of #347): the
    -- plugin's map and a bag's name can arrive after the row was drawn.
    local bcol
    for _, x in ipairs(AltStable.Columns) do if x.field == "bags_free" then bcol = x end end
    local brow = AltStable.CreateRow(nil, 20, { bcol })
    AltStable.RenderRow(brow, c, 1, { bcol })
    local btip = brow.cellTips[1]
    local function Hover()
        btip:GetScript("OnEnter")(btip)
        return table.concat(btip.cdLines or {}, "|")
    end
    check("a hover shows the spare bags", Hover():find("  item 856 |cff888888(in the bank)|r", 1, true) ~= nil)
    WoW.items[856].name = "Small Brown Pouch"
    AltStable.ItemMapsFor = function() return { bags = { [4245] = 3 } } end
    local after = Hover()
    check("  a name loaded since is shown at the next hover", not after:find("item 856", 1, true), after)
    check("  and the plugin's newer map", after:find("  Linen Bag x3 |cff888888(carried)|r", 1, true) ~= nil, after)
    c.bags_free = 5
    btip:GetScript("OnEnter")(btip)
    eq("  and the record as it is", btip.line1, "Bags: 5 free of 28")
    c.bags_free = 20

    AltStable.ItemMapsFor = nil
    -- The bank's bags, in slot order (#758).
    local function Bank(char)
        local _, l = AltStable.BagSpaceTooltip(char)
        return table.concat(l, "|")
    end
    b4.bank_at = time() - 120
    WoW.itemLoadRequests = {}
    eq("#758: the bank's bags in slot order", Bank(b4),
       " |Bank: 75 free of 76|  Main bank: 48 slots|  Linen Bag: 14 slots"
       .. "|  Light Quiver: 8 slots |cff888888(Quiver)|r|  |cff888888Empty bag slot|r|  6-slot bag: 6 slots"
       .. "|  |cff8888884 bag slots not bought yet|r||cff888888Last visit:|r |cff88ff882m ago|r")
    eq("  an unknown bag's name isn't asked for", #WoW.itemLoadRequests, 0)
    local order = { bank_tabs = 9, bank_slots = 84, bank_free = 1, bank_at = time() }
    for i = 7, 14 do order["bank_bag_" .. i] = "0," .. (i - 5) .. ",0" end
    text = Bank(order)
    check("  container 10 after 9", text:find("4-slot bag: 4 slots|  5-slot bag: 5 slots", 1, true) ~= nil, text)
    check("  every slot bought: nothing about it", not text:find("not bought", 1, true), text)
    text = Bank({ bank_tabs = 1, bank_slots = 48, bank_free = 4, bank_at = time() })
    check("  no bag slot bought: the main bank", text:find("  Main bank: 48 slots|  |cff8888888 bag slots not bought yet", 1, true) ~= nil, text)
    order.bank_tabs = 8
    check("  one left, in the singular", Bank(order):find("1 bag slot not bought yet", 1, true) ~= nil)
    _, lines = AltStable.BagSpaceTooltip(c)
    check("without the Warband plugin, no spare bags", not table.concat(lines, "|"):find("Spare", 1, true))
    _, lines = AltStable.BagSpaceTooltip({ bags_slots = 20, bags_free = 3 })
    check("a bank never visited says so",
          table.concat(lines, "|"):find("Bank: not visited with this version yet", 1, true) ~= nil)
    AltStable.ItemMapsFor = heldMaps

    -- A profession's cooldowns show on its column's tooltip also when the core
    -- has no rank for it (#460): the Professions plugin can know a leatherworker,
    -- and its Salt Shaker, before the core's scan does.
    do
        local lcol
        for _, x in ipairs(AltStable.Columns) do
            if x.type == "profSkill" and x.label == "Leatherworking" then lcol = x end
        end
        local lw = { guid = "Player-LW-1", name = "Tanner", class = "ROGUE",
                     ["cd_Leatherworking@Salt Shaker"] = time() + 2 * 86400 + 3 * 3600 }
        local lrow = AltStable.CreateRow(nil, 20, { lcol })
        AltStable.RenderRow(lrow, lw, 1, { lcol })
        local ltip = lrow.cellTips[1]
        local text = table.concat(ltip and ltip.cdLines or {}, "|")
        check("#460: the Leatherworking tooltip lists the Shaker with no rank recorded",
              text:find("Salt Shaker: 2d 3h", 1, true) ~= nil, text)
        lw["cd_Leatherworking@Salt Shaker"] = time() - 60
        AltStable.RenderRow(lrow, lw, 1, { lcol })
        text = table.concat(ltip and ltip.cdLines or {}, "|")
        check("  and Ready! once it is over", text:find("Salt Shaker: Ready!", 1, true) ~= nil, text)
    end

    -- Live: after each batch of bag updates, and the bank while it is open.
    local frame = AltStable._test.frame
    local onEvent = frame:GetScript("OnEvent")
    for _, e in ipairs({ "BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "BANK_TABS_CHANGED" }) do
        check("the core listens for " .. e, frame:IsEventRegistered(e))
    end
    c.lastUpdate = 1
    WoW.containers[0][3] = { itemID = 3 }
    onEvent(frame, "BAG_UPDATE_DELAYED")
    eq("a bag update is read at once", c.bags_free, 19)
    check("  and stamps the record", c.lastUpdate > 1)
    c.lastUpdate = 1
    onEvent(frame, "BAG_UPDATE_DELAYED")
    eq("  nothing changed: no stamp", c.lastUpdate, 1)
    c.bank_tabs, c.bank_at = nil, nil
    onEvent(frame, "BAG_UPDATE_DELAYED")
    eq("  the bank shut: it is not read", c.bank_tabs, nil)
    onEvent(frame, "BANKFRAME_OPENED")
    eq("opening the bank reads it", c.bank_tabs, 2)
    WoW.bankTabs = { 6, 7, 8 }; WoW.containers[8] = { size = 48 }
    onEvent(frame, "BANK_TABS_CHANGED", Enum.BankType.Account)
    eq("  the account bank's tabs are not ours", c.bank_tabs, 2)
    onEvent(frame, "BANK_TABS_CHANGED", Enum.BankType.Character)
    eq("  a tab bought is", c.bank_tabs, 3)
    WoW.containers[6][2] = { itemID = 2 }
    onEvent(frame, "BAG_UPDATE_DELAYED")
    eq("  an item put in the bank", c.bank_free, 142)
    onEvent(frame, "BANKFRAME_CLOSED")
    WoW.containers[6][3] = { itemID = 3 }
    onEvent(frame, "BAG_UPDATE_DELAYED")
    eq("  shut again, it keeps the last visit", c.bank_free, 142)

    AltStableDB = {}
    WoW.reset()
end

------------------------------------------------------------
-- Durability, location, guild rank in the scan (#508, #395, #515)
------------------------------------------------------------
-- The reads themselves are test_readings.lua's. Here: the scan makes them,
-- tells durability whether the gear changed, and keeps what the client
-- can't say yet at login.
dofile("Readings.lua")
do
    WoW.reset()
    AltStableDB = {}
    WoW.items[2302] = { name = "Handstitched Leather Boots", quality = 1, ilvl = 8 }
    WoW.items[2303] = { name = "Rough Boots", quality = 1, ilvl = 6 }
    WoW.equipped[8] = "|cffffffff|Hitem:2302::::::::16:1485::::::|h[Handstitched Leather Boots]|h|r"
    WoW.durability = { [8] = { 17, 30 } }
    WoW.zone, WoW.subzone = "Orgrimmar", "The Drag"
    WoW.inGuild, WoW.guildInfo = true, { "Parse Partout", "Member", 5 }
    pcall(AltStable.ScanCharacter)
    local c = AltStableDB[UnitGUID("player")]
    check("after the scan the worn items match the record's (Codex review of #573)",
          c and AltStable.Readings.GearMatches(c))
    eq("the scan reads durability", c and c.durMin, 56)
    eq("  per slot below 100", c and c.dur_feet, 56)
    eq("the scan reads the zone", c and c.zone, "Orgrimmar")
    eq("  and subzone", c and c.subzone, "The Drag")
    eq("the scan reads the guild", c and c.guild, "Parse Partout")
    eq("  its rank", c and c.guildRank, "Member")
    eq("  and the rank's index", c and c.guildRankIndex, 5)

    -- At login the zone isn't known yet, nor the guild's details (measured).
    WoW.zone, WoW.subzone, WoW.guildInfo = nil, "", nil
    pcall(AltStable.ScanCharacter)
    eq("a scan with no zone yet keeps the stored one", c and c.zone, "Orgrimmar")
    eq("a scan in a guild with no name yet keeps it", c and c.guild, "Parse Partout")
    eq("  and its rank", c and c.guildRank, "Member")

    -- Unreadable durability: kept while the gear is the same, dropped after a swap.
    WoW.durability = { [8] = { WoW.secret(5), 30 } }
    pcall(AltStable.ScanCharacter)
    eq("unreadable, the same boots: the snapshot stands", c and c.durMin, 56)
    WoW.equipped[8] = "|cffffffff|Hitem:2303::::::::16:1485::::::|h[Rough Boots]|h|r"
    pcall(AltStable.ScanCharacter)
    eq("unreadable after a swap: unknown", c and c.durMin, nil)
    eq("  the old boots' reading gone", c and c.dur_feet, nil)

    WoW.inGuild = false
    pcall(AltStable.ScanCharacter)
    eq("not in a guild: no guild", c and c.guild, "")
    eq("  and no rank", c and c.guildRank, nil)
    AltStableDB = {}
    WoW.reset()
end

------------------------------------------------------------
-- The display (#508 part 2): the cells, their hovers, the sort, the name's hover
------------------------------------------------------------
do
    local function Col(field) for _, x in ipairs(AltStable.Columns) do if x.field == field then return x end end end
    local dcol, lcol, gcol, rcol = Col("durMin"), Col("zone"), Col("guild"), Col("guildRank")
    check("a Durability column, shown by default", dcol ~= nil and not dcol.defaultHidden)
    check("a Location column, hidden by default", lcol ~= nil and lcol.defaultHidden == true)
    check("a Guild Rank column, hidden by default", rcol ~= nil and rcol.defaultHidden == true)
    local cols = { dcol, lcol, gcol, rcol }
    local row = AltStable.CreateRow(nil, 20, cols)
    local function Render(char) AltStable.RenderRow(row, char, 1, cols) end
    local function Hover(i)
        WoW.tooltipLines = {}
        local t = row.cellTips[i]
        t:GetScript("OnEnter")(t)
        return table.concat(WoW.tooltipLines, "|")
    end
    local function strip(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local DASH = "|cff888888\226\128\148|r"

    Render({ guid = "g", name = "N", durMin = 20, dur_hands = 20, dur_head = 60,
             zone = "Tirisfal Glades", subzone = "Gallows' End Tavern",
             guild = "Parse Partout", guildRank = "Officer", guildRankIndex = 1 })
    eq("durability: the lowest, red below 25", row.cells[1]:GetText(), "|cffff202020%|r")
    eq("  its hover: the lowest, then each slot below 100, lowest first", strip(Hover(1)),
       "Lowest durability: 20%| |Hands: 20%|Head: 60%")
    eq("location: subzone, zone", row.cells[2]:GetText(), "Gallows' End Tavern, Tirisfal Glades")
    eq("the guild cell: the guild", row.cells[3]:GetText(), "Parse Partout")
    eq("  its hover names the rank (#515)", Hover(3), "Guild: Parse Partout \194\183 Officer")
    eq("the rank cell", row.cells[4]:GetText(), "Officer")

    Render({ guid = "g", name = "N", durMin = 40, zone = "Orgrimmar", guild = "Parse Partout" })
    eq("durability below 50: orange", row.cells[1]:GetText(), "|cffff800040%|r")
    eq("location: the zone alone", row.cells[2]:GetText(), "Orgrimmar")
    eq("the guild hover with no rank known: the guild alone", Hover(3), "Guild: Parse Partout")
    Render({ guid = "g", name = "N", durMin = 100 })
    eq("whole: white", row.cells[1]:GetText(), "|cffffffff100%|r")
    eq("  its hover: the headline alone", strip(Hover(1)), "Lowest durability: 100%")
    Render({ guid = "g", name = "N", guild = "" })
    eq("unknown durability: a dim dash, never 100", row.cells[1]:GetText(), DASH)
    eq("  its hover says so", Hover(1), "Durability: not read yet")
    eq("unknown location: the dash", row.cells[2]:GetText(), DASH)
    GameTooltip:Hide()
    eq("no guild: no hover", Hover(3), "")
    check("  not even an empty box", not GameTooltip:IsOwned(row.cellTips[3]))

    check("the rank sorts by guild, then the guild's own order",
          rcol.sortValue({ guild = "G", guildRank = "Officer", guildRankIndex = 1 })
          < rcol.sortValue({ guild = "G", guildRank = "Member", guildRankIndex = 5 }))
    check("  guild first", rcol.sortValue({ guild = "A", guildRank = "Member", guildRankIndex = 9 })
          < rcol.sortValue({ guild = "B", guildRank = "GM", guildRankIndex = 0 }))
    eq("  no rank: last (nil)", rcol.sortValue({ guild = "G" }), nil)
    eq("the location sorts by what it shows", lcol.sortValue({ zone = "Orgrimmar", subzone = "The Drag" }),
       "The Drag, Orgrimmar")

    local nrow = AltStable.CreateFrozenRow(WoW.makeFrame(), 18, 100)
    AltStable.RenderFrozenCharRow(nrow, { guid = "g", name = "N", class = "MAGE", durMin = 30,
                                         zone = "Orgrimmar", subzone = "The Drag" }, 1)
    WoW.tooltipLines = {}
    nrow.nameTipBtn:GetScript("OnEnter")(nrow.nameTipBtn)
    local nt = strip(table.concat(WoW.tooltipLines, "|"))
    check("the name's hover gives the lowest durability", nt:find("Lowest durability: 30%", 1, true) ~= nil, nt)
    check("  and where the character was left", nt:find("Left in: The Drag, Orgrimmar", 1, true) ~= nil, nt)
    AltStable.RenderFrozenCharRow(nrow, { guid = "g", name = "N", class = "MAGE" }, 1)
    WoW.tooltipLines = {}
    nrow.nameTipBtn:GetScript("OnEnter")(nrow.nameTipBtn)
    nt = table.concat(WoW.tooltipLines, "|")
    check("  neither when unknown", not nt:find("durability", 1, true) and not nt:find("Left in", 1, true), nt)
end

------------------------------------------------------------
-- A gear cell: every item's hover and clicks (ItemActions.lua, #584). The
-- stored link whole: cut down to item:<id> it dropped a Forever suffix (#578).
------------------------------------------------------------
do
    local col
    for _, x in ipairs(AltStable.Columns) do if x.field == "gear_wrist" then col = x end end
    check("a wrist column", col ~= nil and col.type == "gearSlot")
    if col then
        local LINK = "|cff1eff00|Hitem:9846:851:::::::42:1487:::1:12761|h[Conjurer's Bracers of Shadow Wrath]|h|r"
        local STR = "item:9846::::::::::::1:12761"
        local row = AltStable.CreateRow(nil, 20, { col })
        local alt = { guid = "Player-Gc-1", name = "G", gear_wrist = 30, gearq_wrist = 2, gearid_wrist = 9846,
                      gearname_wrist = "Conjurer's Bracers of Shadow Wrath", gearlink_wrist = LINK }
        local drawn
        local realSet, realInv = GameTooltip.SetHyperlink, GameTooltip.SetInventoryItem
        GameTooltip.SetHyperlink = function(_, s) drawn = s; GameTooltip:AddLine("drawn") end
        GameTooltip.SetInventoryItem = function(_, u, s) drawn = u .. ":" .. s; GameTooltip:AddLine("worn") end
        local function hover()
            local tip = row.gearTips[1]
            drawn, WoW.tooltipLines = nil, {}
            tip:GetScript("OnEnter")(tip)
            local lines = WoW.tooltipLines
            tip:GetScript("OnLeave")(tip)
            return drawn, lines
        end
        AltStable.RenderRow(row, alt, 1, { col })
        local d, lines = hover()
        eq("an alt's cell: the stored link whole, suffix and all", d, LINK)
        eq("  with what a click does", lines[#lines], AltStable.Items.HINT)
        alt.gearlink_wrist, alt.gearstr_wrist = nil, STR
        AltStable.RenderRow(row, alt, 1, { col })
        eq("a synced alt (no link): its item string", (hover()), STR)
        alt.gearstr_wrist = "item:99"
        AltStable.RenderRow(row, alt, 1, { col })
        eq("  a string for another item isn't trusted: the id", (hover()), "item:9846")
        local me = { guid = UnitGUID("player"), name = "Me", gear_wrist = 30, gearid_wrist = 9846, gearlink_wrist = LINK }
        AltStable.RenderRow(row, me, 1, { col })
        eq("the character you're on: the slot as worn", (hover()), "player:" .. col.slotID)
        local empty = { guid = "Player-Gc-2", name = "E" }
        AltStable.RenderRow(row, empty, 1, { col })
        d, lines = hover()
        check("an empty slot: no tooltip", d == nil and #lines == 0)
        check("  and nothing to click", row.gearTips[1].itemSpec == nil)

        -- The clicks, on an alt's cell.
        alt.gearlink_wrist, alt.gearstr_wrist = LINK, nil
        AltStable.RenderRow(row, alt, 1, { col })
        local tip = row.gearTips[1]
        local uiHidden = AltStable.IsGameUIHidden
        AltStable.IsGameUIHidden = function() return false end
        local realShowMenu, menu = AltStable.ShowMenu, nil
        AltStable.ShowMenu = function(list) menu = list; return true end
        WoW.chatBox, WoW.chatActive, WoW.keys = nil, nil, {}
        local clicks = table.concat(tip._clicks or {}, ",")
        check("a gear cell hears both buttons", clicks:find("LeftButtonUp", 1, true) ~= nil
              and clicks:find("RightButtonUp", 1, true) ~= nil)
        tip:GetScript("OnClick")(tip, "LeftButton")
        check("  a plain click does nothing", WoW.chatBox == nil and menu == nil)
        WoW.keys.shift = true
        tip:GetScript("OnClick")(tip, "LeftButton")
        eq("  Shift-click: the stored link in chat", WoW.chatBox and WoW.chatBox.inserted[1], LINK)
        WoW.keys = {}
        tip:GetScript("OnClick")(tip, "RightButton")
        eq("  right-click: its menu, by the stored name", menu and menu[1].text, "Conjurer's Bracers of Shadow Wrath")
        AltStable.RenderRow(row, empty, 1, { col })
        menu = nil
        tip:GetScript("OnClick")(tip, "RightButton")
        check("  an empty slot's: none", menu == nil)
        AltStable.ShowMenu, AltStable.IsGameUIHidden = realShowMenu, uiHidden
        GameTooltip.SetHyperlink, GameTooltip.SetInventoryItem = realSet, realInv
    end
end

-- Gold history (#507): the scan notes the gold it just read, dated now.
do
    local noted
    local savedHistory = rawget(_G, "AltStableGoldHistory")
    AltStableGoldHistory = nil
    dofile("GoldHistory.lua")   -- the real one: its StampMoney sets moneyAt
    local realNote = AltStable.GoldHistory.Note
    AltStable.GoldHistory.Note = function(guid, at)
        noted = { guid, at, AltStableDB[guid].money }
        return realNote(guid, at)
    end
    AltStableDB = {}
    AltStable.ScanCharacter()
    check("the scan notes its gold in the history", noted and noted[1] == UnitGUID("player"))
    eq("  dated now", noted and noted[2], time())
    check("  after the gold is stored", noted and noted[3] ~= nil)
    -- moneyAt: when the gold changed, synced for the other account's history.
    local me, t0 = AltStableDB[UnitGUID("player")], time()
    eq("  a first scan stamps moneyAt", me.moneyAt, t0)
    WoW.now = WoW.now + 50
    AltStable.ScanCharacter()
    eq("  the same gold: the stamp stays", me.moneyAt, t0)
    local realMoney = GetMoney
    GetMoney = function() return 777 end
    AltStable.ScanCharacter()
    eq("  new gold: stamped now", me.moneyAt, t0 + 50)
    -- A secret reading clears the gold; the same balance read again after
    -- midnight is no change, so its date stays (Codex follow-up on #588).
    GetMoney = function() return WoW.secret(777) end
    WoW.now = t0 + 100
    AltStable.ScanCharacter()
    eq("  a secret reading: no gold", me.money, nil)
    eq("    and the stamp stays", me.moneyAt, t0 + 50)
    GetMoney = function() return 777 end
    WoW.now = t0 + 86400
    AltStable.ScanCharacter()
    eq("  the same gold readable again: the stamp stays", me.moneyAt, t0 + 50)
    GetMoney = function() return WoW.secret(800) end
    AltStable.ScanCharacter()
    me.moneyAt = nil            -- a record from before #507
    GetMoney = function() return 777 end
    AltStable.ScanCharacter()
    eq("  no stamp yet: the history's date for that balance", me.moneyAt, t0 + 50)
    GetMoney = function() return 900 end
    WoW.now = t0 + 86500
    AltStable.ScanCharacter()
    eq("  readable again and changed: stamped now", me.moneyAt, t0 + 86500)
    GetMoney = realMoney
    WoW.now = t0
    AltStable.GoldHistory = nil
    AltStableGoldHistory = savedHistory
end

------------------------------------------------------------
-- The Mail column (#617): ScanMail's summary, coloured as the login alert warns
------------------------------------------------------------
do
    local col
    for _, x in ipairs(AltStable.Columns) do if x.field == "mail_count" then col = x end end
    check("a Mail column exists", col ~= nil and col.type == "mail")
    check("  hidden until chosen", col and col.defaultHidden == true)
    check("  on Account Summary, after Bags",
          io.open("SheetUI.lua"):read("*a"):find('"bags_free","mail_count",', 1, true) ~= nil)

    local NOW, DAY = 1700000000, 86400
    local function M(t) t.guid = t.guid or "Player-Mail-1"; t.name = t.name or "M"; return t end
    eq("none: blank", AltStable.MailText(M({}), NOW), "")
    eq("  zero: blank", AltStable.MailText(M({ mail_count = 0 }), NOW), "")
    eq("a count, nothing due: plain", AltStable.MailText(M({ mail_count = 3, mail_expiry = NOW + 20 * DAY }), NOW), "3")
    eq("  one expiring within 7 days: yellow",
       AltStable.MailText(M({ mail_count = 3, mail_expiry = NOW + 6 * DAY }), NOW), "|cffffcc003|r")
    eq("  just past 7 days: plain",
       AltStable.MailText(M({ mail_count = 3, mail_expiry = NOW + 7 * DAY + 60 }), NOW), "3")
    eq("  a deletion within 7 days: red, over the yellow",
       AltStable.MailText(M({ mail_count = 2, mail_expiry = NOW + DAY, mail_lost = NOW + 2 * DAY }), NOW),
       "|cffff20202|r")
    eq("  a deletion further off: the expiry's yellow",
       AltStable.MailText(M({ mail_count = 2, mail_expiry = NOW + DAY, mail_lost = NOW + 9 * DAY }), NOW),
       "|cffffcc002|r")
    eq("the soonest expired, more waiting: dim",
       AltStable.MailText(M({ mail_count = 4, mail_expiry = NOW - 60 }), NOW), "|cff8888884|r")
    -- An earlier mail past its date, another to be deleted tomorrow: the
    -- deletion still warns (Codex review of #618), as the login alert does.
    local both = M({ mail_count = 2, mail_expiry = NOW - 60, mail_lost = NOW + DAY })
    eq("past and a deletion due: red, not dim", AltStable.MailText(both, NOW), "|cffff20202|r")
    local _, bothLines = AltStable.MailTooltip(both, NOW)
    local bothText = table.concat(bothLines, "|")
    check("  the hover still says the soonest has expired",
          bothText:find("The soonest has expired: visit the mailbox again", 1, true) ~= nil, bothText)
    check("  never 'expires in' for a date gone", not bothText:find("Soonest expires in", 1, true), bothText)
    check("  and names the deletion", bothText:find("One will be deleted, not returned, in 1d", 1, true) ~= nil, bothText)
    eq("  past and a deletion beyond the window: dim",
       AltStable.MailText(M({ mail_count = 2, mail_expiry = NOW - 60, mail_lost = NOW + 9 * DAY }), NOW),
       "|cff8888882|r")
    eq("  one mail past its date is gone: blank",
       AltStable.MailText(M({ mail_count = 1, mail_expiry = NOW - 60 }), NOW), "")
    eq("the sort: the count", AltStable.MailSortValue(M({ mail_count = 5, mail_expiry = NOW + 20 * DAY }), NOW), 5)
    eq("  the gone one sorts with the blanks", AltStable.MailSortValue(M({ mail_count = 1, mail_expiry = NOW - 1 }), NOW), nil)
    eq("  and the column sorts by it",
       col and col.sortValue(M({ mail_count = 1, mail_expiry = NOW - 1 }), NOW), nil)

    -- The hover.
    local title, lines = AltStable.MailTooltip(M({ mail_count = 3, mail_expiry = NOW + 2 * DAY,
        mail_lost = NOW + 5 * 3600, mail_money = 12345 }), NOW)
    local text = table.concat(lines, "|")
    eq("the hover's title", title, "Mail: 3 with items or gold")
    check("  when the soonest expires, in yellow", text:find("Soonest expires in |cffffcc002d|r", 1, true) ~= nil, text)
    check("  the deletion, in red", text:find("|cffff2020One will be deleted, not returned, in 5h|r", 1, true) ~= nil, text)
    check("  the gold", text:find("Gold in it: ", 1, true) ~= nil, text)
    check("  and that it is as of the last visit", text:find("last mailbox visit", 1, true) ~= nil, text)
    _, lines = AltStable.MailTooltip(M({ mail_count = 3, mail_expiry = NOW + 20 * DAY }), NOW)
    check("an expiry beyond the window: uncoloured",
          table.concat(lines, "|"):find("Soonest expires in 20d|", 1, true) ~= nil, table.concat(lines, "|"))
    title, lines = AltStable.MailTooltip(M({ mail_count = 4, mail_expiry = NOW - 60 }), NOW)
    check("past: visit the mailbox again", table.concat(lines, "|"):find("visit the mailbox again", 1, true) ~= nil)
    title, lines = AltStable.MailTooltip(M({}), NOW)
    eq("none: its title", title, "Mail: none with items or gold")
    eq("  and only the note", #lines, 1)

    -- A row.
    if col then
        local row = AltStable.CreateRow(nil, 20, { col })
        AltStable.RenderRow(row, M({ mail_count = 2, mail_expiry = time() + 20 * DAY }), 1, { col })
        eq("a row shows the count", row.cells[1]:GetText(), "2")
        local t = row.cellTips[1]
        if t then t:GetScript("OnEnter")(t) end
        check("  with its hover", t ~= nil and t.line1 == "Mail: 2 with items or gold")
    end
end

------------------------------------------------------------
-- The Flight Paths column (#601): known of usable, from LibTaxiTime's list
------------------------------------------------------------
do
    dofile("tests/libtaxitime.lua")
    local LTT = LoadTaxiTime()
    local nodes = LTT:Nodes()
    local col
    for _, x in ipairs(AltStable.Columns) do if x.field == "taxi" then col = x end end
    check("a Flight Paths column exists", col ~= nil and col.type == "taxi" and col.label == "Flight Paths")
    check("  hidden until chosen", col and col.defaultHidden == true)
    check("  on Account Summary, last, after Played",
          io.open("SheetUI.lua"):read("*a"):find('"lastUpdate","played","taxi",', 1, true) ~= nil)
    check("the library's list is the one read", AltStable.TaxiNodes() == nodes)

    -- What the faction can use, counted from the library on its own.
    local usable = { Alliance = 0, Horde = 0 }
    for _, n in pairs(nodes) do
        if n.faction == "Neutral" then usable.Alliance = usable.Alliance + 1; usable.Horde = usable.Horde + 1
        else usable[n.faction] = usable[n.faction] + 1 end
    end
    check("  each faction can use fewer than the 71", usable.Alliance < 71 and usable.Horde < 71,
          usable.Alliance .. "/" .. usable.Horde)

    local function C(t) t.guid = t.guid or "Player-Taxi-1"; t.name = t.name or "T"; t.faction = t.faction or "Alliance"; return t end
    eq("never at a flight master: no count", AltStable.TaxiCount(C({})), nil)
    eq("  a dash in the cell (nil here)", AltStable.TaxiText(C({})), nil)
    eq("  known points but no continent read: still none", AltStable.TaxiCount(C({ taxi = "27" })), nil)
    local have, total = AltStable.TaxiCount(C({ taxi = "26,27", taxiRead = "1" }))
    eq("two known, Kalimdor read: 2", have, 2)
    eq("  of the Alliance's own and the neutral ones", total, usable.Alliance)
    eq("  the cell", AltStable.TaxiText(C({ taxi = "26,27", taxiRead = "1" })), "2/" .. usable.Alliance)
    have, total = AltStable.TaxiCount(C({ faction = "Horde", taxi = "26,27,23", taxiRead = "1" }))
    eq("a Horde character: the Alliance's points don't count", have, 1)
    eq("  its total is the Horde's", total, usable.Horde)
    eq("a lone ID relayed as a number still reads", (AltStable.TaxiCount(C({ taxi = 27, taxiRead = 1 }))), 1)
    local all = {}
    for id, n in pairs(nodes) do if n.faction ~= "Horde" then all[#all + 1] = id end end
    eq("every one known: green", AltStable.TaxiText(C({ taxi = table.concat(all, ","), taxiRead = "0,1" })),
       "|cff20ff20" .. usable.Alliance .. "/" .. usable.Alliance .. "|r")
    eq("sorted by the count", AltStable.TaxiSortValue(C({ taxi = "26,27", taxiRead = "1" })), 2)
    eq("  none read: with the blanks", AltStable.TaxiSortValue(C({})), nil)

    -- The hover: two continents side by side, north to south.
    local title, lines = AltStable.TaxiTooltip(C({ taxi = "26,27", taxiRead = "1" }))
    eq("the hover's title", title, "Flight points: 2 of " .. usable.Alliance .. " known")
    check("  a pair per row", type(lines[1]) == "table" and #lines[1] == 2)
    eq("  Eastern Kingdoms on the left, not read yet", lines[1][1], "Eastern Kingdoms|cff888888 (not read yet)|r")
    eq("  Kalimdor on the right, read", lines[1][2], "Kalimdor")
    local right, left = {}, {}
    for i = 2, #lines do
        if type(lines[i]) == "table" then
            if lines[i][2] ~= " " then right[#right + 1] = lines[i][2] end
            if lines[i][1] ~= " " then left[#left + 1] = lines[i][1] end
        end
    end
    local function At(list, text)
        for i, v in ipairs(list) do if v:find(text, 1, true) then return i, v end end
    end
    local iR, rut = At(right, "Rut'theran Village")
    local iA, aub = At(right, "Auberdine")
    local iS, ast = At(right, "Astranaar")
    eq("  known: green", rut, "|cff20ff20Rut'theran Village, Teldrassil|r")
    eq("  Auberdine too", aub, "|cff20ff20Auberdine, Darkshore|r")
    eq("  missing on a continent read: red", ast, "|cffff4040Astranaar, Ashenvale|r")
    check("  north to south", iR and iA and iS and iR < iA and iA < iS)
    local _, sw = At(left, "Stormwind")
    eq("  a continent not read: grey", sw, "|cff888888Stormwind, Elwynn|r")
    check("  the Horde's points left out", At(right, "Orgrimmar") == nil and At(left, "Undercity") == nil)
    check("  the neutral ones in", At(right, "Gadgetzan") ~= nil)
    check("  no zzOLD node", At(right, "zzOLD") == nil and At(left, "zzOLD") == nil)
    eq("  every usable point listed once", #right + #left, usable.Alliance)
    check("  and how it is read", lines[#lines]:find("opens a flight master's map", 1, true) ~= nil)
    title = AltStable.TaxiTooltip(C({}))
    eq("none read: its title", title, "Flight points: no flight master's map opened yet")

    -- A row.
    if col then
        local row = AltStable.CreateRow(nil, 20, { col })
        AltStable.RenderRow(row, C({}), 1, { col })
        eq("a row never at a flight master shows a dash", row.cells[1]:GetText(), "|cff888888\226\128\148|r")
        AltStable.RenderRow(row, C({ taxi = "26,27", taxiRead = "1" }), 1, { col })
        eq("a row shows known of usable", row.cells[1]:GetText(), "2/" .. usable.Alliance)
        local t = row.cellTips[1]
        if t then t:GetScript("OnEnter")(t) end
        check("  with its hover", t ~= nil and t.line1 == "Flight points: 2 of " .. usable.Alliance .. " known")
        local drawn = table.concat(WoW.tooltipLines or {}, "\n")
        check("  drawn as two columns", drawn:find("Eastern Kingdoms|cff888888 (not read yet)|r|Kalimdor", 1, true) ~= nil, drawn)
    end
end

WoW.finish("test_scanner", passed, failed)
