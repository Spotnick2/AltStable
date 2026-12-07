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

-- Grouped mode (#633): the model.
local function E(list)
    local out = {}
    for _, s in ipairs(list) do local id, g = s:match("(%w+):(%w+)"); out[#out + 1] = { id = id, group = g } end
    return out
end
local TEN = E({ "summary:core", "roster:plugins", "gear:core", "skills:core", "professions:plugins",
                "warband:plugins", "rep:core", "instances:plugins", "loremaster:plugins", "legacy:plugins" })
local function Keys(rows) local k = {}; for _, r in ipairs(rows) do k[#k + 1] = r.key end; return table.concat(k, ",") end
local function Floor(units, fixed) return 30 + AltStable.SidebarFloorHeight(units + 1, fixed) end

local rows, u, f = AltStable.SidebarModel(TEN, {})
eq("flat: the tabs as they come", Keys(rows), "summary,roster,gear,skills,professions,warband,rep,instances,loremaster,legacy")
eq("flat: 10 units, no fixed rows", u .. "/" .. f, "10/0")
eq("flat floor 414", Floor(u, f), 414)

rows, u, f = AltStable.SidebarModel(TEN, { grouped = true })
eq("grouped: Core's header, its tabs, then Plugins'", Keys(rows),
   "g:core,summary,gear,skills,rep,g:plugins,roster,professions,warband,instances,loremaster,legacy")
eq("  two 22px headers", u .. "/" .. f, "10/44")
eq("  both open: floor 458", Floor(u, f), 458)
eq("  a header's count", rows[6].count, 6)
eq("  open", rows[6].open, 1)
eq("  a header is a header", rows[1].kind, "header")

rows, u, f = AltStable.SidebarModel(TEN, { grouped = true, closed = { plugins = true } })
eq("Plugins closed: its header only", Keys(rows), "g:core,summary,gear,skills,rep,g:plugins")
eq("  floor 266", Floor(u, f), 266)
eq("  closed", rows[6].open, 0)
rows, u, f = AltStable.SidebarModel(TEN, { grouped = true, closed = { plugins = true }, active = "warband" })
eq("  the open tab stays in a closed group", Keys(rows), "g:core,summary,gear,skills,rep,g:plugins,warband")
eq("  floor 298", Floor(u, f), 298)
rows = AltStable.SidebarModel(TEN, { grouped = true, closed = { plugins = true }, active = "gear" })
eq("  a Core tab open: Plugins still shows none", Keys(rows), "g:core,summary,gear,skills,rep,g:plugins")

rows, u, f = AltStable.SidebarModel(TEN, { grouped = true, compact = true })
eq("icons only, both open: two caps", rows[1].kind .. "/" .. rows[6].kind, "cap/cap")
eq("  16px each", u .. "/" .. f, "10/32")
rows, u, f = AltStable.SidebarModel(TEN, { grouped = true, compact = true, closed = { plugins = true } })
eq("icons only, Plugins closed: a folder", rows[6].kind, "folder")
eq("  which takes the step", rows[6].unit, true)
eq("  floor 270", Floor(u, f), 270)
_, u, f = AltStable.SidebarModel(TEN, { grouped = true, compact = true, closed = { plugins = true }, active = "legacy" })
eq("  the open tab under the folder: 302", Floor(u, f), 302)
rows = AltStable.SidebarModel(TEN, { grouped = true, closed = { core = true, plugins = true } })
eq("both closed: two headers", Keys(rows), "g:core,g:plugins")

rows = AltStable.SidebarModel(E({ "summary:core", "gear:core" }), { grouped = true })
eq("no plugin tab: no Plugins header", Keys(rows), "g:core,summary,gear")
rows = AltStable.SidebarModel({ { id = "test150" }, { id = "summary", group = "core" } }, { grouped = true })
eq("a tab with no group is a plugin's", Keys(rows), "g:core,summary,g:plugins,test150")
rows = AltStable.SidebarModel({}, { grouped = true })
eq("no tabs: no rows", #rows, 0)

-- Where the rows go.
rows = AltStable.SidebarModel(E({ "summary:core", "roster:plugins" }), { grouped = true })
local at = AltStable.SidebarRowsAt(rows, 40, 8)
eq("the first header under the inset", at["g:core"].y .. "/" .. at["g:core"].h, "-8/22")
eq("  its tab under it, a step tall", at.summary.y .. "/" .. at.summary.h, "-30/40")
eq("  the next header", at["g:plugins"].y, -70)
eq("  and its tab", at.roster.y, -92)
eq("  the group carried", at.roster.group, "plugins")

-- The transition: Plugins closing (roster leaves).
local open = AltStable.SidebarRowsAt(AltStable.SidebarModel(E({ "summary:core", "roster:plugins", "warband:plugins" }), { grouped = true }), 40, 8)
local shut = AltStable.SidebarRowsAt(AltStable.SidebarModel(E({ "summary:core", "roster:plugins", "warband:plugins" }),
                                     { grouped = true, closed = { plugins = true } }), 40, 8)
local mid = AltStable.SidebarLerpRows(open, shut, 0.25)
eq("a tab leaving: marked", mid.roster.leaving, true)
eq("  folding up into its header", mid.roster.y, -92 + (-70 + 92) * 0.25)
eq("  half faded at a quarter", mid.roster.alpha, 0.5)
eq("  gone at half way", AltStable.SidebarLerpRows(open, shut, 0.5).roster.alpha, 0)
eq("  the header's chevron turning", mid["g:plugins"].open, 0.75)
eq("  a row in both isn't marked", mid.summary.leaving or mid.summary.arriving, nil)
mid = AltStable.SidebarLerpRows(shut, open, 0.25)
eq("a tab arriving: marked", mid.warband.arriving, true)
eq("  from its header", mid.warband.y, -70 + (-132 + 70) * 0.25)
eq("  not yet showing at a quarter", mid.warband.alpha, 0)
eq("  half in at three quarters", AltStable.SidebarLerpRows(shut, open, 0.75).warband.alpha, 0.5)
local back = AltStable.SidebarLerpRows(AltStable.SidebarLerpRows(open, shut, 0.25), open, 0)
eq("reversed mid-way: it starts where it was", back.roster.y, -92 + (-70 + 92) * 0.25)
eq("  at the alpha it had", back.roster.alpha, 0.5)
eq("  and ends where it began", AltStable.SidebarLerpRows(back, open, 1).roster.y, -92)
eq("  fully shown", AltStable.SidebarLerpRows(back, open, 1).roster.alpha, 1)
eq("e past 1 is 1", AltStable.SidebarLerpRows(open, shut, 3).roster.alpha, 0)
local flat = AltStable.SidebarRowsAt(AltStable.SidebarModel(E({ "summary:core" }), {}), 40, 8)
local grp = AltStable.SidebarRowsAt(AltStable.SidebarModel(E({ "summary:core" }), { grouped = true }), 40, 8)
mid = AltStable.SidebarLerpRows(flat, grp, 0.75)
eq("turned on: the header where it goes", mid["g:core"].y, -8)
eq("  fading in", mid["g:core"].alpha, 0.5)
eq("  the tab slides down under it", mid.summary.y, -8 + (-30 + 8) * 0.75)

-- Codex on #637: Plugins reopened in the second half of its close. Its tabs
-- were leaving, at alpha 0; on their way back they take no clicks until they
-- are there.
local late = AltStable.SidebarLerpRows(open, shut, 0.75)
eq("a close past half way: the tab out of sight", late.roster.alpha, 0)
local again = AltStable.SidebarLerpRows(late, open, 0.1)
eq("  reopened: a row caught leaving comes back arriving", again.roster.arriving, true)
eq("  fading back in from where it was", again.roster.alpha, 0.1)
eq("  so does one caught arriving", AltStable.SidebarLerpRows(again, open, 0.5).roster.arriving, true)
eq("  a row that wasn't moving isn't marked", again.summary.arriving, nil)

-- A folder: a square that fits its row and the rail, padded evenly.
local side, m = AltStable.SidebarFolderSize(32, 45)
eq("the folder at 32: 31 square", side, 31)
eq("  13px icons", m, 13)
eq("  padding even: 2 icons, the gap, 2 a side", 2 * m + 1 + 2 * 2 <= side, true)
side, m = AltStable.SidebarFolderSize(53, 45)
eq("with room: as wide as the rail allows", side, 45)
eq("  20px icons (17 before round 2: +18%)", m, 20)
eq("squeezed (26): 25 square", (AltStable.SidebarFolderSize(26, 45)), 25)
eq("never under 20", (AltStable.SidebarFolderSize(10, 45)), 20)
-- Codex on #638: growing from a 16px cap, the row bounds it.
side, m = AltStable.SidebarFolderSize(53, 15)
eq("bound by a short row: 15", side, 15)
eq("  its icons shrink with it", m, 5)
eq("  never nothing", select(2, AltStable.SidebarFolderSize(53, 0)), 1)

-- The folder's layout by how many icons it holds (45 square, 20px icons: a
-- row of two is 41 wide, 2 in from each side).
local function Slots(n) local s = {}
    for _, p in ipairs(AltStable.SidebarFolderSlots(n, 45, 20)) do s[#s + 1] = p.x .. "," .. p.y end
    return table.concat(s, " ")
end
eq("one: centred both ways", Slots(1), "12,12")
eq("two: side by side, centred", Slots(2), "2,12 23,12")
eq("three: two over one, the one centred", Slots(3), "2,2 23,2 12,23")
eq("four: two by two", Slots(4), "2,2 23,2 2,23 23,23")
eq("more: still four", Slots(6), Slots(4))
eq("none: nothing", Slots(0), "")

-- The count: what closing a group hides (#633 polish), the open tab staying.
local function CountOf(closed, active, g)
    for _, r in ipairs((AltStable.SidebarModel(TEN, { grouped = true, closed = closed, active = active }))) do
        if r.key == "g:" .. g then return r.count end
    end
end
eq("Core closed on Account Summary: 3", CountOf({ core = true }, "summary", "core"), 3)
eq("Core closed on a plugin's tab: 4", CountOf({ core = true }, "warband", "core"), 4)
eq("Plugins closed on Account Summary: 6", CountOf({ plugins = true }, "summary", "plugins"), 6)
eq("Plugins closed on the Armory: 5", CountOf({ plugins = true }, "roster", "plugins"), 5)
eq("a group of one, its tab open: 0", (function()
    local rows = AltStable.SidebarModel(E({ "summary:core", "roster:plugins" }), { grouped = true, closed = { plugins = true }, active = "roster" })
    return rows[3].count
end)(), 0)

print(string.format("test_sidebarlayout: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
