-- tests/test_sidebarlayout.lua - the sidebar's arithmetic (SidebarLayout.lua, #633).
-- Pure functions: no stubs, no frames.

local passed, failed = 0, 0
local function eq(name, got, want)
    if got == want then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. "  -- got " .. tostring(got) .. ", want " .. tostring(want)) end
end

AltStable = {}
dofile("SidebarLayout.lua")
local S = AltStable.SIDEBAR

-- The floor: 10 tabs and Options, 32 apart (the issue's 414 with the title bar).
eq("10 tabs and Options at their tightest: 384", AltStable.SidebarFloorHeight(11), 384)
eq("  414 with the title bar", 30 + AltStable.SidebarFloorHeight(11), 414)
eq("fixed rows add as they are", AltStable.SidebarFloorHeight(11, 44), 428)
eq("no units: the insets alone", AltStable.SidebarFloorHeight(0), 32)
eq("a negative count is none", AltStable.SidebarFloorHeight(-3), 32)

-- The step for a room (the window less its 30px title bar).
eq("at the floor: 32", AltStable.SidebarStep(384, 11), 32)
eq("Codex's intermediate height (623): 51", AltStable.SidebarStep(623 - 30, 11), 51)
eq("rounded down", AltStable.SidebarStep(32 + 11 * 40 + 10, 11), 40)
eq("with room: never past 53", AltStable.SidebarStep(5000, 11), 53)
eq("short of the floor: closer", AltStable.SidebarStep(384 - 22, 11), 30)
eq("never closer than 26", AltStable.SidebarStep(100, 11), 26)
eq("fixed rows come off the room first", AltStable.SidebarStep(384 + 44, 11, 44), 32)
eq("no units counts as one", AltStable.SidebarStep(32 + 40, 0), 40)
eq("the constants", S.MIN_STEP .. "/" .. S.SQUEEZE .. "/" .. S.MAX_STEP, "32/26/53")

-- The icon follows the step.
eq("icon at 53: 36", AltStable.SidebarIconSize(53), 36)
eq("icon at 32: 24", AltStable.SidebarIconSize(32), 24)
eq("icon in between, in proportion (42: 29.7 -> 30)", AltStable.SidebarIconSize(42), 30)
eq("icon squeezed: still 24", AltStable.SidebarIconSize(26), 24)
eq("icon past 53: still 36", AltStable.SidebarIconSize(80), 36)
eq("full icon at x 10", AltStable.SidebarIconX(36), 10)
eq("a 24px icon on the same centre: x 16", AltStable.SidebarIconX(24), 16)
eq("an odd size rounds left: 29 -> x 13", AltStable.SidebarIconX(29), 13)

print(string.format("test_sidebarlayout: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
