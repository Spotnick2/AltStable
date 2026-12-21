------------------------------------------------------------
-- /fp steps as bosses - the raid bosses' creature displays (#739).
-- The Raids plugin's Performance view draws a skull for every boss. The client
-- draws a round portrait from a creature display ID
-- (SetPortraitTextureFromCreatureDisplayID, measured by TimeIsMoney on 70205),
-- so this reads each boss's display ID and shows the portraits.
--
-- Already measured, not asked again: PlayerModel:SetCreature(npc) then
-- GetDisplayInfo() gives the display, and a creature with several looks can
-- answer another one each time. So each boss is read ROUNDS times, and every
-- answer is kept. `known` is the display Wowhead's page shows (2026-12-21).
-- Results: AltStableProbeDB.bosses.
------------------------------------------------------------

local _, NS = ...
local Probe = NS.Probe

local ROUNDS, POLL, TRIES = 3, 0.1, 30

-- { Warcraft Logs encounter, npc, name, display on Wowhead }
local BOSSES = {
    { 251084, 10184, "Onyxia", 8570 },
    { 3337, 249790, "Bandalar", 136071 },
    { 3338, 250070, "Old Gloomlurker", 140148 },
    { 3339, 250080, "Basaltus", 136166 },
    { 3339, 250081, "Vaelorian" },
    { 3339, 261790, "Astraea", 142976 },
    { 3340, 257638, "Sylvestris Dusksong", 140306 },
    { 3340, 250071, "Stormwraith", 140324 },
    { 3341, 249787, "Anara Chillwind" },
    { 3342, 253861, "Elder Minderel", 138023 },
    { 3343, 250074, "Tracker Stillwind" },
    { 3344, 250076, "Ancient of Decay" },
    { 3345, 250075, "Gharalis", 138177 },
    { 3346, 250077, "Kathris", 136184 },
    { 3347, 250082, "Elder Sendariel" },
    { 3347, 250083, "Lady Starsong", 136169 },
    { 3347, 250084, "Baelin Ashleaf", 136171 },
    { 3347, 250085, "Mave Whisperwind" },
    { 3348, 250078, "Nythus" },
    { 3349, 250079, "Valdrus Blackthorne" },
    { 3349, 256409, "Wild King 256409" },
    { 3349, 256411, "Wild King 256411" },
    { 3349, 256412, "Wild King 256412" },
    { 3349, 256466, "Wild King 256466" },
    { 3483, 259866, "Well of Sorrow", 144287 },
    { 3484, 259907, "Amethrax", 144670 },
    { 3485, 259905, "Ravus", 105317 },
    { 3485, 259906, "Darlissa", 2834 },
    { 3486, 259904, "Elder Tangleclaw", 145087 },
    { 3487, 259911, "Del'lynar Songwood", 142070 },
    { 3488, 259913, "Umbrinoth", 144614 },
    { 3489, 259902, "Khalith", 144154 },
    { 3490, 259912, "Sonya Darkhallow", 142071 },
    { 3491, 259867, "Chillhowl", 141938 },
}

local B = { BOSSES = BOSSES, ROUNDS = ROUNDS }
NS.Bosses = B

local token, reading = 0, nil   -- reading: this run's store, nil until Read starts

-- The displays one boss answered, lowest first.
function B.Ids(npc)
    local ids = {}
    local r = reading and reading.read[npc]
    for id in pairs(r and r.ids or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

-- What to draw: the display Wowhead shows, else the only one the client gave.
-- With several answers and no page to go by, the lowest, marked by the "+".
function B.Display(boss)
    return boss[4] or B.Ids(boss[2])[1]
end

local function Line(boss)
    local ids, r = B.Ids(boss[2]), reading.read[boss[2]]
    local known = boss[4]
    local verdict = ""
    if #ids == 0 then verdict = "  NO ANSWER"
    elseif known then verdict = (r.ids[known] and "  matches " or "  DIFFERS from ") .. "Wowhead's " .. known end
    if #ids > 1 then verdict = verdict .. "  (" .. #ids .. " looks)" end
    return string.format("[bosses] %d  %d  %s: %s%s", boss[1], boss[2], boss[3],
        #ids > 0 and table.concat(ids, ", ") or "-", verdict)
end

local model
function B.Read()
    token = token + 1
    local mine = token
    if not model then
        model = CreateFrame("PlayerModel", nil, UIParent)
        model:SetSize(10, 10)
        model:SetPoint("TOPLEFT")
        model:SetAlpha(0)
    end
    reading = { build = (select(2, GetBuildInfo())), at = date("%Y-%m-%d %H:%M:%S"), read = {} }
    AltStableProbeDB.bosses = reading
    for _, b in ipairs(BOSSES) do
        reading.read[b[2]] = { encounter = b[1], name = b[3], known = b[4], ids = {}, answers = 0 }
    end

    local Next
    local function Poll(i, round, tries)
        if mine ~= token then return end
        local r = reading.read[BOSSES[i][2]]
        local id = model:GetDisplayInfo()
        if id and id > 0 then
            r.ids[id] = (r.ids[id] or 0) + 1
            r.answers = r.answers + 1
        elseif tries > 0 then
            C_Timer.After(POLL, function() Poll(i, round, tries - 1) end)
            return
        end
        Next(i + 1, round)
    end
    -- The model is cleared first and must read 0 before the next creature is
    -- set, or a creature that hasn't loaded would report the one before it.
    local function Clear(i, round, tries)
        if mine ~= token then return end
        model:ClearModel()
        local left = model:GetDisplayInfo()
        if left and left > 0 then
            if tries > 0 then
                C_Timer.After(POLL, function() Clear(i, round, tries - 1) end)
                return
            end
            -- It won't clear: a new model, so nothing of the old one is read.
            model:Hide()
            model = CreateFrame("PlayerModel", nil, UIParent)
            model:SetSize(10, 10)
            model:SetPoint("TOPLEFT")
            model:SetAlpha(0)
            reading.newModels = (reading.newModels or 0) + 1
        end
        model:SetCreature(BOSSES[i][2])
        C_Timer.After(POLL, function() Poll(i, round, TRIES) end)
    end
    function Next(i, round)
        if mine ~= token then return end
        if i > #BOSSES then i, round = 1, round + 1 end
        if round > ROUNDS then
            reading.done = true
            for _, b in ipairs(BOSSES) do Probe:Say(Line(b)) end
            return
        end
        reading.at_boss = (round - 1) * #BOSSES + i
        Clear(i, round, 5)
    end
    Next(1, 1)
    return true, #BOSSES .. " bosses, " .. ROUNDS .. " times each"
end

function B.Done()
    if not reading then return false, "not started" end
    if reading.done then return true end
    return false, (reading.at_boss or 0) .. " of " .. #BOSSES * ROUNDS
end

-- PASS: every boss answered, and each one Wowhead shows gave that display.
function B.Check()
    if not (reading and reading.done) then return false, "the reading didn't finish" end
    local none, differs = {}, {}
    for _, b in ipairs(BOSSES) do
        local r = reading.read[b[2]]
        if r.answers == 0 then none[#none + 1] = b[3]
        elseif b[4] and not r.ids[b[4]] then differs[#differs + 1] = b[3] end
    end
    return #none == 0 and #differs == 0,
        "no answer: " .. (#none > 0 and table.concat(none, ", ") or "none")
        .. "; not Wowhead's: " .. (#differs > 0 and table.concat(differs, ", ") or "none")
end

------------------------------------------------------------
-- The portraits, each large and at about the pane's own icon size
------------------------------------------------------------
local COLS, TILE_W, TILE_H = 9, 112, 104
local grid
local function BuildGrid()
    grid = CreateFrame("Frame", nil, UIParent)
    grid:Hide()
    grid:SetFrameStrata("DIALOG")
    grid:SetSize(COLS * TILE_W + 16, math.ceil(#BOSSES / COLS) * TILE_H + 16)
    grid:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 40)   -- the steps panel sits at the top
    grid:EnableMouse(true)
    grid:SetMovable(true)
    grid:RegisterForDrag("LeftButton")
    grid:SetScript("OnDragStart", grid.StartMoving)
    grid:SetScript("OnDragStop", grid.StopMovingOrSizing)
    local bg = grid:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.05, 0.05, 0.07, 1)
    grid.tiles = {}
    for i, b in ipairs(BOSSES) do
        local x = 8 + ((i - 1) % COLS) * TILE_W
        local y = -8 - math.floor((i - 1) / COLS) * TILE_H
        local t = {}
        t.big = grid:CreateTexture(nil, "ARTWORK")
        t.big:SetSize(60, 60)
        t.big:SetPoint("TOPLEFT", grid, "TOPLEFT", x + 10, y)
        t.small = grid:CreateTexture(nil, "ARTWORK")
        t.small:SetSize(20, 20)
        t.small:SetPoint("LEFT", t.big, "RIGHT", 6, 0)
        t.name = grid:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        t.name:SetPoint("TOPLEFT", grid, "TOPLEFT", x, y - 62)
        t.name:SetWidth(TILE_W - 4)
        t.name:SetText(b[3])
        t.id = grid:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        t.id:SetPoint("BOTTOMLEFT", grid, "TOPLEFT", x, y - TILE_H + 4)
        t.id:SetWidth(TILE_W - 4)
        grid.tiles[i] = t
    end
end

function B.Show()
    if not (reading and reading.done) then return false, "nothing read yet: go Back and read the bosses first" end
    if not grid then BuildGrid() end
    local drawn, failed = 0, {}
    for i, b in ipairs(BOSSES) do
        local t, id = grid.tiles[i], B.Display(b)
        local ok = false
        t.big:SetTexture(nil)
        t.small:SetTexture(nil)
        if id then
            ok = pcall(SetPortraitTextureFromCreatureDisplayID, t.big, id)
                and pcall(SetPortraitTextureFromCreatureDisplayID, t.small, id)
        end
        t.id:SetText(id and (id .. (#B.Ids(b[2]) > 1 and " +" or "")) or "no display")
        if ok then drawn = drawn + 1 else failed[#failed + 1] = b[3] end
    end
    grid:Show()
    return true, drawn .. " drawn; not drawn: " .. (#failed > 0 and table.concat(failed, ", ") or "none")
end

function B.Hide() if grid then grid:Hide() end end
function B.Shown() return grid ~= nil and grid:IsShown() end

Probe:Command("bosses", function(arg)
    if arg == "hide" then return B.Hide() end
    local _, why = B.Show()
    Probe:Say("[bosses] " .. why)
end, "the raid bosses' portraits, once /fp steps as bosses has read them (#739); 'hide' closes them")

Probe:Steps("bosses", {
    title = "Raid boss portraits (#739)",
    { text = "This reads the look of every raid boss from the game, then shows their portraits. "
          .. "Stand anywhere out of combat and press Read bosses.",
      button = "Read bosses", run = B.Read },
    { text = "Reading. It goes on by itself, in about half a minute.",
      wait = B.Done, timeout = 180, check = B.Check },
    { text = "Press Show portraits. They open at the bottom of the screen, and you can drag them.",
      button = "Show portraits", run = B.Show,
      leave = function(outcome) if outcome ~= "done" then B.Hide() end end },
    { text = "Does every portrait show its boss? If one is blank or wrong, type its name in the Note box "
          .. "before you answer. A screenshot is taken when you answer.",
      ask = true, screenshot = "boss portraits",
      leave = function() B.Hide() end },
    { text = "Done. /reload so the results are saved.", reload = true },
})
