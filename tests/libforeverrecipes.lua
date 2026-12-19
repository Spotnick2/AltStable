------------------------------------------------------------
-- libforeverrecipes.lua - load the recipes (#697) the way the client does
--
-- The Professions TOC loads Libs\LibForeverRecipes-1.0\LibForeverRecipes-1.0.xml
-- before its own files. Plugins/Professions/Libs/LibForeverRecipes-1.0 is
-- gitignored (the packager fills it), so the tests read the library from a
-- checkout: $LIBFOREVERRECIPES, else ../LibForeverRecipes - the same rule as
-- tests/libtaxitime.lua. No checkout, or a file its XML lists missing, fails
-- the run LOUDLY: a silently skipped library would test nothing.
--
--   dofile("tests/libforeverrecipes.lua"); LoadForeverRecipes()
--
-- runs every <Script file> of the XML, in order, with the addon's name.
------------------------------------------------------------
function LibForeverRecipesRoot()
    -- $LIBFOREVERRECIPES, else ../LibForeverRecipes, else beside the main checkout (a worktree, #477).
    dofile("tests/checkouts.lua")
    local root = CheckoutRoot("LIBFOREVERRECIPES", "LibForeverRecipes", "LibForeverRecipes-1.0.xml")
    local f = io.open(root .. "/LibForeverRecipes-1.0.xml", "rb")
    if not f then
        error("LibForeverRecipes checkout not found at " .. root .. " (no LibForeverRecipes-1.0.xml): clone "
              .. "github.com/Spotnick2/LibForeverRecipes there or set LIBFOREVERRECIPES", 0)
    end
    f:close()
    return root
end

-- The Lua files the library's XML loads, as paths, in order.
function LibForeverRecipesScripts()
    local root = LibForeverRecipesRoot()
    local f = assert(io.open(root .. "/LibForeverRecipes-1.0.xml", "rb"))
    local xml = f:read("*a"):gsub("<!%-%-.-%-%->", "")   -- listed in a comment is not loaded
    f:close()
    local files = {}
    for file in xml:gmatch('<Script%s+file="([^"]+)"') do
        local path = root .. "/" .. file:gsub("\\", "/")
        local src = io.open(path, "rb")
        if not src then error("LibForeverRecipes checkout at " .. root .. " is missing " .. file, 0) end
        src:close()
        files[#files + 1] = path
    end
    if #files == 0 then error("LibForeverRecipes-1.0.xml at " .. root .. " lists no Script files", 0) end
    return files
end

function LoadForeverRecipes(addon)
    addon = addon or "AltStableProfessions"
    local ns = {}
    for _, path in ipairs(LibForeverRecipesScripts()) do
        assert(loadfile(path))(addon, ns)
    end
    return LibStub("LibForeverRecipes-1.0")
end
