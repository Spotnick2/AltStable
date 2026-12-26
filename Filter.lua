------------------------------------------------------------
-- Filter.lua - narrowing the sheet's characters (#513)
--
-- Which characters a sheet tab lists: by level, by class, and by a few
-- questions a player asks of a roster (who has mail, whose mail is about to
-- expire, who is fully rested, who has Legacy points to spend). Chosen from the
-- title bar's Filter menu, kept between sessions in
-- AltStableConfig.sheetFilter, on this account only: it is what the player is
-- looking for now, not a setting, so the settings sync doesn't carry it.
--
--   sheetFilter = { levels  = { [20] = true, [30] = true },   -- 20-29, 30-39
--                   classes = { MAGE = true },
--                   mail = true, expiring = true, rested = true, legacy = true }
--
-- Within levels and within classes, any one matches; everything else narrows
-- further. nil: no filter.
--
-- A view, like Show hidden: records, syncs and the public API don't know about
-- it. SheetUI.lua asks Matches() for the sheet's own tabs only; a plugin's tab
-- lists who it always did.
------------------------------------------------------------

local F = {}
AltStable.Filter = F

-- The grid with nobody left in it.
F.EMPTY = "No character matches the filter. Clear it with the cross beside Filter, in the title bar."

local QUICK = {
    { id = "mail",     text = "Has mail" },
    { id = "expiring", text = "Mail expiring soon" },
    { id = "rested",   text = "Fully rested" },
    { id = "legacy",   text = "Unspent Legacy points" },
}
local QUICK_TEST = {
    mail = function(c) return (AltStable.MailState(c)) ~= nil end,
    -- What the login alert warns about: a deletion or an expiry due, or one
    -- already past with more mail behind it.
    expiring = function(c)
        local count, state = AltStable.MailState(c)
        return count ~= nil and state ~= nil
    end,
    -- At the level cap nobody accrues rest: 0, so never full.
    rested = function(c) return (AltStable.ComputeLiveRestedPercent(c)) >= AltStable.RestedCap(c) end,
    legacy = function(c)
        return AltStable.LegacyTalents ~= nil and AltStable.LegacyTalents.Unspent(c)
    end,
}

local function Saved()
    local f = type(AltStableConfig) == "table" and AltStableConfig.sheetFilter
    return type(f) == "table" and f or nil
end

local function Set(f, key)
    local t = f and f[key]
    return type(t) == "table" and next(t) ~= nil and t or nil
end

-- Levels in tens, the first 1-9; the cap is its own.
local function Bucket(level)
    level = tonumber(level)
    return level and math.floor(level / 10) * 10 or nil
end

local function BucketRange(from, to)
    local cap = AltStable.API.LevelCap()
    local low, high = math.max(1, from), math.min(to + 9, math.max(cap, from))
    return low == high and tostring(low) or (low .. "-" .. high)
end

function F.On()
    local f = Saved()
    if not f then return false end
    if Set(f, "levels") or Set(f, "classes") then return true end
    for _, q in ipairs(QUICK) do if f[q.id] == true then return true end end
    return false
end

function F.Matches(char)
    local f = Saved()
    if not f then return true end
    local levels, classes = Set(f, "levels"), Set(f, "classes")
    if levels then
        local b = Bucket(char.level)
        if not (b and levels[b]) then return false end
    end
    if classes and not (char.class and classes[char.class]) then return false end
    for _, q in ipairs(QUICK) do
        if f[q.id] == true and not QUICK_TEST[q.id](char) then return false end
    end
    return true
end

local function SortedKeys(t, by)
    local out = {}
    for k in pairs(t or {}) do out[#out + 1] = k end
    table.sort(out, by)
    return out
end

local function ClassName(class) return AltStable.ClassDisplayName({ class = class }) end
local function ByClassName(a, b) return ClassName(a) < ClassName(b) end

-- The filter in words, a part per kind: { "Level 20-39", "Mage, Rogue", "Has mail" }.
-- `short` counts what would run long, for the title bar.
local function Parts(short)
    local f, out = Saved(), {}
    if not f then return out end
    local levels = Set(f, "levels")
    if levels then
        -- Neighbours read as one range: 20-29 and 30-39 are 20-39.
        local runs = {}
        for _, b in ipairs(SortedKeys(levels)) do
            local last = runs[#runs]
            if last and b == last[2] + 10 then last[2] = b else runs[#runs + 1] = { b, b } end
        end
        for i, r in ipairs(runs) do runs[i] = BucketRange(r[1], r[2]) end
        out[#out + 1] = (short and #runs > 2) and (#runs .. " level ranges") or ("Level " .. table.concat(runs, ", "))
    end
    local classes = Set(f, "classes")
    if classes then
        local names = SortedKeys(classes, ByClassName)
        for i, c in ipairs(names) do names[i] = ClassName(c) end
        out[#out + 1] = (short and #names > 2) and (#names .. " classes") or table.concat(names, ", ")
    end
    local quick = {}
    for _, q in ipairs(QUICK) do if f[q.id] == true then quick[#quick + 1] = q.text end end
    if short and #quick > 2 then quick = { #quick .. " quick filters" } end
    for _, t in ipairs(quick) do out[#out + 1] = t end
    return out
end

-- One line for the title bar, "" with no filter; and every part, for tooltips.
function F.Text() return table.concat(Parts(true), " \194\183 ") end
function F.Lines() return Parts(false) end

local function Store(f)
    AltStable.SetConfigValue("sheetFilter", f)
    -- The title bar first: the filter's text is part of the width the window
    -- is fitted to.
    if AltStable.UpdateColumnsButton then AltStable.UpdateColumnsButton() end
    if AltStable.RefreshSheet then AltStable.RefreshSheet() end
end

function F.Clear() Store(nil) end

-- Turns one menu entry on or off: "level:20", "class:MAGE" or a quick filter.
-- A fresh table each time, as the columns' choices are saved.
function F.Toggle(id)
    local f = Saved() or {}
    local copy = { levels = {}, classes = {} }
    for k in pairs(Set(f, "levels") or {}) do copy.levels[k] = true end
    for k in pairs(Set(f, "classes") or {}) do copy.classes[k] = true end
    for _, q in ipairs(QUICK) do copy[q.id] = f[q.id] == true or nil end
    local kind, value = tostring(id):match("^(%a+):(.+)$")
    if kind == "level" then
        local b = tonumber(value)
        copy.levels[b] = not copy.levels[b] or nil
    elseif kind == "class" then
        copy.classes[value] = not copy.classes[value] or nil
    elseif QUICK_TEST[id] then
        copy[id] = not copy[id] or nil
    else
        return
    end
    if next(copy.levels) == nil then copy.levels = nil end
    if next(copy.classes) == nil then copy.classes = nil end
    Store(next(copy) ~= nil and copy or nil)
end

-- The menu, frame-free. `chars`: the characters the tab would list with no
-- filter. Only their levels and classes are offered, and whatever is picked
-- already, so it can always be unpicked.
function F.MenuEntries(chars, on, off)
    local f = Saved()
    local picked = { levels = Set(f, "levels") or {}, classes = Set(f, "classes") or {} }
    local levels, classes, legacy = {}, {}, f ~= nil and f.legacy == true
    for b in pairs(picked.levels) do levels[b] = true end
    for c in pairs(picked.classes) do classes[c] = true end
    for _, c in ipairs(chars) do
        local b = Bucket(c.level)
        if b then levels[b] = true end
        if c.class then classes[c.class] = true end
        if AltStable.LegacyTalents and AltStable.LegacyTalents.Get(c) then legacy = true end
    end
    local out = { { title = true, text = "Show only" } }
    for _, q in ipairs(QUICK) do
        -- Offered once somebody's Legacy talents have been read.
        if q.id ~= "legacy" or legacy then
            out[#out + 1] = { id = q.id, text = ((f and f[q.id] == true) and on or off) .. q.text }
        end
    end
    if next(levels) ~= nil then out[#out + 1] = { title = true, text = "Level" } end
    for _, b in ipairs(SortedKeys(levels)) do
        out[#out + 1] = { id = "level:" .. b, text = (picked.levels[b] and on or off) .. BucketRange(b, b) }
    end
    if next(classes) ~= nil then out[#out + 1] = { title = true, text = "Class" } end
    for _, c in ipairs(SortedKeys(classes, ByClassName)) do
        local colour = AltStable.ClassColor(c)
        out[#out + 1] = { id = "class:" .. c, text = (picked.classes[c] and on or off)
            .. colour .. ClassName(c) .. (colour ~= "" and "|r" or "") }
    end
    local any = F.On()
    out[#out + 1] = { id = "__clear", text = "Clear the filter", disabled = not any,
                      why = (not any) and "Every character is shown." or nil }
    return out
end

function F.Pick(id)
    if id == "__clear" then F.Clear() else F.Toggle(id) end
end
