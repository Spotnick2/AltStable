------------------------------------------------------------
-- test_recipelib.lua - the Professions plugin's recipes, from LibForeverRecipes-1.0
-- at its pin, against the generator's own table (#697)
--
-- The plugin read Plugins/Professions/RecipeData.lua until #697, and now reads
-- the library. The generator still writes that table, now in Tools/RecipeData
-- (not shipped), from the same run that writes the TSV the library is built
-- from. So the two must agree, recipe by recipe and field by field, through
-- the plugin's own adapter: what a player sees is what the table says.
--
-- A regenerated table goes with a library release built from its TSV and the
-- pin bump in the same PR: until then this fails, which is the point. A
-- difference the library makes on purpose is named below, never silently
-- allowed.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
dofile("Libs/LibStub/LibStub.lua")
dofile("Libs/LibDeflate/LibDeflate.lua")
dofile("tests/libforeverrecipes.lua")
local lib = LoadForeverRecipes("AltStableProfessions")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. (detail and ("  -- " .. detail) or "")) end
end
local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

-- The generator's table, then the names the plugin ships (both set globals).
dofile("Tools/RecipeData/RecipeData.lua")
local want = AltStableRecipeData
dofile("Plugins/Professions/RecipeNames.lua")

AltStable = {}
AltStableDB = {}
AltStableConfig = {}
dofile("Compat.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
dofile("Reputations.lua")
dofile("Columns.lua")
dofile("Cooldowns.lua")
AltStable.plugins = {}
dofile("ItemActions.lua")
dofile("Plugins/Professions/AltStableProfessions.lua")
WoW.flushTimers()

local plugin
for _, p in ipairs(AltStable.plugins or {}) do if p.id == "professions" then plugin = p end end
check("the plugin registers itself", plugin ~= nil)
if not plugin then WoW.finish("test_recipelib", passed, failed) return end
local RD = plugin._test.RD

-- The same spells.
local libSpells, wantSpells = {}, {}
for spell in lib:Recipes() do libSpells[spell] = true end
for spell in pairs(want.recipes) do wantSpells[spell] = true end
local missing, extra, n = {}, {}, 0
for spell in pairs(wantSpells) do n = n + 1; if not libSpells[spell] then missing[#missing + 1] = spell end end
for spell in pairs(libSpells) do if not wantSpells[spell] then extra[#extra + 1] = spell end end
table.sort(missing); table.sort(extra)
check("the generator's table has its recipes (" .. n .. ")", n > 2000, tostring(n))
eq("every one of them is in the library", table.concat(missing, ","), "")
eq("  and the library has no other", table.concat(extra, ","), "")

-- Every field the plugin reads, through its adapter: lists in order, nil as nil.
local FIELDS = { "skill", "learn", "colors", "makes", "src", "items", "ilearn", "favor", "reagents",
                 "station", "tools", "toolitems", "cd" }
local function Show(v)
    if type(v) ~= "table" then return tostring(v) end
    local t = {}
    for i, x in ipairs(v) do t[i] = tostring(x) end
    return "{" .. table.concat(t, ",") .. "}"
end
local spells = {}
for spell in pairs(wantSpells) do if libSpells[spell] then spells[#spells + 1] = spell end end
table.sort(spells)
local differ, shown = 0, 0
for _, spell in ipairs(spells) do
    local got, w = RD.Recipe(spell), want.recipes[spell]
    for _, f in ipairs(FIELDS) do
        local a, b = Show(got and got[f]), Show(w[f])
        if a ~= b then
            differ = differ + 1
            if shown < 15 then
                shown = shown + 1
                print(("  %d %s: library %s, table %s"):format(spell, f, a, b))
            end
        end
    end
end
eq("every field of every recipe agrees", differ, 0)

-- One profession's list fits the plugin's cache, so it never starts over
-- in the middle of one (Codex on #721).
local perLine, most = {}, 0
for _, w in pairs(want.recipes) do
    local line = w.skill and w.skill[1]
    if line then perLine[line] = (perLine[line] or 0) + 1; most = math.max(most, perLine[line]) end
end
check("the largest profession (" .. most .. ") fits the cache (" .. RD.CAP .. ")", most > 0 and most < RD.CAP)

-- Every recipe with a cooldown has its length in the plugin (#748), and no
-- length is left for one without.
local lengths, noLength, stray = plugin._at.CRAFT_LENGTH, {}, {}
for id, w in pairs(want.recipes) do
    if w.cd and not lengths[id] then noLength[#noLength + 1] = id end
end
for id in pairs(lengths) do
    if not (want.recipes[id] and want.recipes[id].cd) then stray[#stray + 1] = id end
end
eq("every recipe with a cooldown has a length", table.concat(noLength, ","), "")
eq("  and every length a recipe with a cooldown", table.concat(stray, ","), "")

-- The station and tool names the plugin ships are the table's.
local function Names(t)
    local keys, out = {}, {}
    for k in pairs(t or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do out[#out + 1] = k .. "=" .. t[k] end
    return table.concat(out, ";")
end
eq("RecipeNames.lua's stations are the table's", Names(AltStableRecipeNames.stations), Names(want.stations))
eq("  and its tools", Names(AltStableRecipeNames.tools), Names(want.tools))
check("  neither is empty", Names(want.stations) ~= "" and Names(want.tools) ~= "")

WoW.finish("test_recipelib", passed, failed)
