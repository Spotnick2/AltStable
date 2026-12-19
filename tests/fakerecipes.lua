------------------------------------------------------------
-- fakerecipes.lua - a stand-in for LibForeverRecipes-1.0 (#697) over a test's
-- own small catalogue
--
-- The Professions plugin reads its recipes from the library. Its tests keep a
-- small fixed catalogue instead (the numbers must not move when the data
-- does), in the global AltStableRecipeData.recipes, written the way the
-- generated table was ({ skill = {line}, colors = {...}, src = {codes} }).
-- This serves it as the library would: one line, the four colours as
-- fields, the sources as the library's letters (in ITS order, not sorted:
-- the plugin has to sort them), and Recipe() returning a copy.
--
-- A test that changes the catalogue calls RecipesChanged(), as a newer copy
-- of the library would move Revision(): the plugin caches what it adapted.
--
-- The real library against the real data: tests/test_recipelib.lua.
------------------------------------------------------------

local LETTER = { [1] = "c", [2] = "d", [4] = "q", [5] = "v", [6] = "t", [16] = "f", [21] = "p" }
local ORDER = "tvdqfpc"   -- the library's own order of its letters

local lib = LibStub:NewLibrary("LibForeverRecipes-1.0", 1)
lib.rev = 1
lib.asked = 0             -- how many times Recipe() was called (the cache's tests)

local function Copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for i, v in ipairs(t) do out[i] = v end
    return out
end

local function ToLib(spell, r)
    local x = { spell = spell, line = r.skill and r.skill[1], learn = r.learn, makes = r.makes,
                reagents = Copy(r.reagents), items = Copy(r.items), ilearn = Copy(r.ilearn),
                favor = r.favor, cd = r.cd, station = r.station, tools = Copy(r.tools),
                toolitems = Copy(r.toolitems), yield = r.yield, yieldrange = Copy(r.yieldrange) }
    if r.colors then x.orange, x.yellow, x.green, x.grey = r.colors[1], r.colors[2], r.colors[3], r.colors[4] end
    if r.src then
        local has, letters = {}, {}
        for _, c in ipairs(r.src) do has[LETTER[c] or "x"] = true end
        for c in ORDER:gmatch(".") do if has[c] then letters[#letters + 1] = c end end
        if has.x then letters[#letters + 1] = "x" end   -- a letter the plugin doesn't know
        x.src = table.concat(letters)
    end
    return x
end

local function Catalogue() return (AltStableRecipeData and AltStableRecipeData.recipes) or {} end

function lib:Revision() return lib.rev end

function lib:Recipe(spell)
    lib.asked = lib.asked + 1
    local r = Catalogue()[spell]
    if not r then return nil end
    return ToLib(spell, r)
end

function lib:Recipes()
    local spells = {}
    for spell in pairs(Catalogue()) do spells[#spells + 1] = spell end
    table.sort(spells)
    local i = 0
    return function()
        i = i + 1
        local spell = spells[i]
        if spell ~= nil then return spell, ToLib(spell, Catalogue()[spell]) end
    end
end

function RecipesChanged() lib.rev = lib.rev + 1 end
FakeRecipeLib = lib
