------------------------------------------------------------
-- libtaxitime.lua - load the flight points (#601) the way the client does
--
-- The TOC loads Libs\LibTaxiTime-1.0\LibTaxiTime-1.0.xml right after
-- LibMailbox's. Libs/LibTaxiTime-1.0 is gitignored (the packager fills it), so
-- the tests read the library from a checkout: $LIBTAXITIME, else
-- ../LibTaxiTime - the same rule as tests/libglass.lua. No checkout, or a file
-- its XML lists missing, fails the run LOUDLY: a silently skipped library
-- would test nothing.
--
--   dofile("tests/libtaxitime.lua"); LoadTaxiTime()
--
-- runs every <Script file> of the XML, in order, with the addon's name.
-- Core.lua and RowRenderer.lua look the library up when they read a flight
-- map or draw the Flight Paths column, so a test of either loads it first; the
-- others needn't (no library: nothing is read, the cell is a dash).
------------------------------------------------------------

function LibTaxiTimeRoot()
    -- $LIBTAXITIME, else ../LibTaxiTime, else beside the main checkout (a worktree, #477).
    dofile("tests/checkouts.lua")
    local root = CheckoutRoot("LIBTAXITIME", "LibTaxiTime", "LibTaxiTime-1.0.xml")
    local f = io.open(root .. "/LibTaxiTime-1.0.xml", "rb")
    if not f then
        error("LibTaxiTime checkout not found at " .. root .. " (no LibTaxiTime-1.0.xml): clone "
              .. "github.com/Spotnick2/LibTaxiTime there or set LIBTAXITIME", 0)
    end
    f:close()
    return root
end

-- The Lua files the library's XML loads, as paths, in order.
function LibTaxiTimeScripts()
    local root = LibTaxiTimeRoot()
    local f = assert(io.open(root .. "/LibTaxiTime-1.0.xml", "rb"))
    local xml = f:read("*a"):gsub("<!%-%-.-%-%->", "")   -- listed in a comment is not loaded
    f:close()
    local files = {}
    for file in xml:gmatch('<Script%s+file="([^"]+)"') do
        local path = root .. "/" .. file:gsub("\\", "/")
        local src = io.open(path, "rb")
        if not src then error("LibTaxiTime checkout at " .. root .. " is missing " .. file, 0) end
        src:close()
        files[#files + 1] = path
    end
    if #files == 0 then error("LibTaxiTime-1.0.xml at " .. root .. " lists no Script files", 0) end
    return files
end

function LoadTaxiTime(addon)
    addon = addon or "AltStable"
    local ns = {}
    for _, path in ipairs(LibTaxiTimeScripts()) do
        assert(loadfile(path))(addon, ns)
    end
    return LibStub("LibTaxiTime-1.0")
end
