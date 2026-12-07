------------------------------------------------------------
-- AltStable/SidebarLayout.lua - the sidebar's arithmetic (#633)
--
-- Pure: no frames, no state. SheetUI.lua's sidebar asks it how far apart the
-- tabs go, how big their icons are and how tall the sidebar must be, so the
-- floor (the window's minimum height) and the placement can't disagree. Kept
-- out of SheetUI.lua's window builder, which is at Lua 5.1's 200 locals.
--
-- The sidebar, top to bottom: an 8px inset, the tabs, then Options pinned at
-- the foot under a separator 12px above it, 4px off the bottom, and 8px of
-- breathing space. Options takes the tabs' step like any of them, so it counts
-- as one more unit (Codex on #633). With the title bar (30) the fixed part is
-- 62px: the sidebar ends 1px above the window's bottom edge.
------------------------------------------------------------

AltStable = AltStable or {}

local S = {
    MIN_STEP = 32,     -- the floor counts this (#633, was 40)
    SQUEEZE  = 26,     -- only on a screen shorter than the floor: the last tab still clears Options
    MAX_STEP = 53,     -- with room, as before
    ICON_MIN = 24,
    ICON_MAX = 36,
    ICON_X   = 10,     -- the full-size icon's left edge; a smaller one stays centred on it
    FIXED    = 32,     -- top inset 8, Options' separator gap 12, its inset 4, breath 8
}
AltStable.SIDEBAR = S

-- The step for a sidebar `room` tall (the window less its title bar), with
-- `units` rows that take the step (the tabs and Options) and `fixedRows` px of
-- rows that don't. Rounded down, then held between SQUEEZE and MAX_STEP: the
-- window is never shorter than the floor (MIN_STEP) unless the screen is, and
-- then the tabs close up further rather than run into Options (Codex review
-- of #529).
function AltStable.SidebarStep(room, units, fixedRows)
    units = math.max(1, units or 1)
    local step = math.floor(((room or 0) - S.FIXED - (fixedRows or 0)) / units)
    return math.max(S.SQUEEZE, math.min(S.MAX_STEP, step))
end

-- How tall the sidebar must be at its tightest: the window's floor, less the
-- title bar. 10 tabs and Options: 32 + 11 * 32 = 384.
function AltStable.SidebarFloorHeight(units, fixedRows)
    return S.FIXED + (fixedRows or 0) + math.max(0, units or 0) * S.MIN_STEP
end

-- A tab's icon at a step: 36px at 53 apart, 24px at 32, in proportion between;
-- 24 too when squeezed below 32 (a 25px button still holds it).
function AltStable.SidebarIconSize(step)
    local t = ((step or S.MAX_STEP) - S.MIN_STEP) / (S.MAX_STEP - S.MIN_STEP)
    local size = math.floor(S.ICON_MIN + t * (S.ICON_MAX - S.ICON_MIN) + 0.5)
    return math.max(S.ICON_MIN, math.min(S.ICON_MAX, size))
end

-- Where that icon's left edge goes, so every size shares one centre: the
-- compact rail (56px) stays centred and the labels keep their column.
function AltStable.SidebarIconX(size)
    return S.ICON_X + math.floor((S.ICON_MAX - size) / 2)
end
