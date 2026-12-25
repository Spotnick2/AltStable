------------------------------------------------------------
-- WarbandTabs.lua - the Warband tab's model (#153): categories, rulesets,
-- user tabs, and which tabs are on screen. No frames here, so every rule the
-- view depends on is a plain function a test can call.
--
-- The view is a retail Warband Bank without deposit or withdraw: user tabs that
-- classify items by category, shown one at a time (Single) or three side by
-- side (Combined), over either the logged-in character (Personal) or every
-- character (Warband) on a chosen ruleset.
--
-- Tabs are DISPLAY FILTERS: an item claimed by two tabs shows in both, and one
-- no tab claims lands in "Other", which exists only while it has something.
-- A tab can also be limited to some places - bags, bank, mail, auctions (#749):
-- it lists what is there, with the count for those places, and copies no tab
-- covers go to "Other".
-- They are local config, never synced: each account classifies what it sees
-- with its own tabs.
------------------------------------------------------------

AltStableWarbandModel = AltStableWarbandModel or {}
local M = AltStableWarbandModel

-- The six categories a tab can claim, in the order the dialog lists them.
M.CATEGORIES = { "equipment", "consumables", "tradegoods", "reagents", "recipes", "misc" }
M.CATEGORY_LABEL = {
    equipment = "Equipment", consumables = "Consumables", tradegoods = "Trade Goods",
    reagents = "Reagents", recipes = "Recipes", misc = "Miscellaneous",
}

-- Item classID -> category. Gems sit with trade goods and ammunition with
-- consumables, as a player sorts them; everything unlisted (containers,
-- quivers, quest items, keys, miscellaneous, an unknown class) is misc.
local CLASS_CATEGORY = {
    [2] = "equipment", [4] = "equipment",
    [0] = "consumables", [6] = "consumables",
    [7] = "tradegoods", [3] = "tradegoods",
    [5] = "reagents",
    [9] = "recipes",
}

function M.CategoryOf(classID)
    return CLASS_CATEGORY[classID] or "misc"
end

-- Where a copy can be (#749), as a holder's fields name it, in the dialog's order.
M.PLACES = { "bags", "bank", "mail", "ah" }
M.PLACE_LABEL = { bags = "Bags", bank = "Bank", mail = "Mail", ah = "Auctions" }

M.MAX_TABS = 8          -- user tabs; "Other" is not one of them
M.COMBINED = 3          -- tabs side by side in Combined

-- What a profile that has never configured a tab starts with.
function M.DefaultTabs()
    return {
        { name = "Trade Goods", icon = "Interface\\Icons\\INV_Fabric_Linen_01",
          cats = { tradegoods = true, reagents = true } },
        { name = "Consumables", icon = "Interface\\Icons\\INV_Potion_51",
          cats = { consumables = true } },
        { name = "Equipment",   icon = "Interface\\Icons\\INV_Chest_Plate06",
          cats = { equipment = true } },
        { name = "Recipes",     icon = "Interface\\Icons\\INV_Scroll_03",
          cats = { recipes = true } },
    }
end

M.OTHER_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

-- A tab the dialog may edit freely: Cancel must leave the saved one untouched,
-- and `cats` is a nested table, so a shallow copy would share it.
function M.CopyTab(tab)
    local out = { name = tab and tab.name, icon = tab and tab.icon, cats = {} }
    for k, v in pairs((tab and tab.cats) or {}) do out.cats[k] = v and true or nil end
    if tab and type(tab.places) == "table" then
        out.places = {}
        for k, v in pairs(tab.places) do out.places[k] = v and true or nil end
    end
    return out
end

-- `tab.places` = { [place] = true }, or nil for everywhere (every tab from
-- before #749, and one with all four ticked).
function M.InPlace(tab, place)
    return type(tab.places) ~= "table" or tab.places[place] == true
end

-- Ticks or unticks one place, back to nil once all are.
function M.SetPlace(tab, place, on)
    local places, all = {}, true
    for _, p in ipairs(M.PLACES) do
        local has = M.InPlace(tab, p)
        if p == place then has = on and true or false end
        places[p] = has or nil
        all = all and has
    end
    tab.places = not all and places or nil
end

-- "Mail, Auctions" for a limited tab, "nowhere" with none ticked, nil without
-- a limit.
function M.PlacesText(tab)
    if type(tab and tab.places) ~= "table" then return nil end
    local out = {}
    for _, p in ipairs(M.PLACES) do
        if M.InPlace(tab, p) then out[#out + 1] = M.PLACE_LABEL[p] end
    end
    return #out > 0 and table.concat(out, ", ") or "nowhere"
end

function M.CopyTabs(tabs)
    local out = {}
    for i, t in ipairs(tabs or {}) do out[i] = M.CopyTab(t) end
    return out
end

------------------------------------------------------------
-- Rulesets
------------------------------------------------------------
-- Forever's realms are its rulesets: the rule lives in the core now
-- (AltStable.RulesetOf, Config.lua), shared with the Roster's camp list (#170).
M.RULESETS = AltStable.RULESETS
M.RulesetOf = AltStable.RulesetOf

-- The setting is "current", "all" or a ruleset; "current" is resolved here, at
-- use, against wherever the player is now - never saved resolved. nil means no
-- filter. `current`: a realm name, or { ruleset, realm } (RulesetOf reads both, #412).
function M.ResolveRuleset(setting, current)
    setting = M.RulesetChoice(setting)
    if setting == "all" then return nil end
    if setting == "current" then return M.RulesetOf(current) end
    return setting
end

-- The saved choice as the controls show it (#461): "current", "all" or one of
-- M.RULESETS' values; anything else (a hand edit, a future key) is "current",
-- for the filter, the label, the highlighted row and the reset alike.
function M.RulesetChoice(setting)
    if setting == "all" then return "all" end
    for _, r in ipairs(M.RULESETS or {}) do
        if setting == r then return r end
    end
    return "current"
end

-- Factions (#461): the same three kinds of choice. "current" is the played
-- character's UnitFactionGroup tag, passed in, resolved at use and never saved
-- resolved; unreadable, it filters nothing.
M.FACTIONS = { "Alliance", "Horde" }

function M.FactionChoice(setting)
    if setting == "all" or setting == "Alliance" or setting == "Horde" then return setting end
    return "current"
end

function M.ResolveFaction(setting, current)
    setting = M.FactionChoice(setting)
    if setting == "all" then return nil end
    if setting == "current" then
        return (current == "Alliance" or current == "Horde") and current or nil
    end
    return setting
end

------------------------------------------------------------
-- Tabs
------------------------------------------------------------

-- An entry's copies in `places` alone: the same item with the total and the
-- holders of those places, so the cell and its hover agree; nil with none there.
-- A copy, since another tab may show the whole entry. `holders.mailMore`: a
-- holder left out has mail not read yet, so copies may be missing here; the
-- hover still says so (Codex on #755).
function M.EntryIn(e, places)
    local out = {}
    for k, v in pairs(e) do out[k] = v end
    out.total, out.holders = 0, {}
    for _, h in ipairs(e.holders or {}) do
        local held, n = {}, 0
        for k, v in pairs(h) do held[k] = v end
        for _, p in ipairs(M.PLACES) do
            if not places[p] then held[p] = 0 end
            n = n + (held[p] or 0)
        end
        -- "Some mail not read yet" is said whatever the mail count is.
        if not places.mail then held.mailMore = nil end
        if n > 0 then
            out.total = out.total + n
            out.holders[#out.holders + 1] = held
        elseif (held.mailMore or 0) > 0 then
            out.holders.mailMore = true
        end
    end
    return out.total > 0 and out or nil
end

-- entries: { { cat = ..., total = ..., holders = ... }, ... }. Returns one list
-- per tab, in tab order, and what no tab claimed: whole entries, or for an
-- item whose tabs are all limited (#749), its copies in the other places.
function M.Distribute(entries, tabs)
    local perTab, other = {}, {}
    for i = 1, #(tabs or {}) do perTab[i] = {} end
    for _, e in ipairs(entries or {}) do
        local left = { bags = true, bank = true, mail = true, ah = true }
        local claimed = false
        for i, t in ipairs(tabs or {}) do
            if t.cats and t.cats[e.cat] then
                local list = perTab[i]
                local limited = type(t.places) == "table"
                local shown = e
                if limited then shown = M.EntryIn(e, t.places) end
                if shown then list[#list + 1] = shown end
                claimed = true
                for _, p in ipairs(M.PLACES) do
                    if M.InPlace(t, p) then left[p] = nil end
                end
            end
        end
        local rest = e
        if claimed then rest = next(left) and M.EntryIn(e, left) or nil end
        if rest then other[#other + 1] = rest end
    end
    return perTab, other
end

-- The pages the tab bar shows: each tab by index, then "other" while it has
-- anything.
function M.Pages(tabCount, hasOther)
    local pages = {}
    for i = 1, tabCount or 0 do pages[#pages + 1] = i end
    if hasOther then pages[#pages + 1] = "other" end
    return pages
end

local function IndexOf(pages, key)
    for i, k in ipairs(pages) do if k == key then return i end end
end

-- A selection that still exists is kept. "Other" vanishing falls back to the
-- last tab; an index past the end (a tab deleted elsewhere) to the last tab too.
function M.RepairSelection(sel, pages)
    if #pages == 0 then return nil end
    if IndexOf(pages, sel) then return sel end
    local lastTab
    for _, k in ipairs(pages) do if type(k) == "number" then lastTab = k end end
    if type(sel) == "number" and lastTab then return math.min(math.max(1, sel), lastTab) end
    return lastTab or pages[1]
end

-- Combined: which pages are on screen. The window always holds the selected
-- page, and is clamped BACKWARD at the end so it never shows blanks: with
-- tabs 1..4, choosing 4 shows 2, 3, 4. It is STICKY: given where it was, it
-- only moves when the selection leaves it, and then by just enough - clicking a
-- tab already on screen must not scroll it away, and the arrows step one page
-- (review of #154). Returns the first index and the count.
function M.CombinedWindow(pages, sel, prevFirst)
    local n = #pages
    if n == 0 then return 1, 0 end
    local width = math.min(M.COMBINED, n)
    local at = IndexOf(pages, sel) or 1
    local first = prevFirst or at
    if at < first then first = at end
    if at > first + width - 1 then first = at - width + 1 end
    first = math.max(1, math.min(first, n - width + 1))
    return first, width
end

-- Where the selection goes when tab `deleted` is removed. "Other" stays; a later
-- tab shifts down one; the deleted one hands over to its neighbour.
function M.AfterDelete(sel, deleted, tabsLeft)
    if sel == "other" then return sel end
    if type(sel) ~= "number" then return 1 end
    if sel > deleted then return sel - 1 end
    if sel == deleted then
        if tabsLeft <= 0 then return nil end
        return math.min(deleted, tabsLeft)
    end
    return sel
end
