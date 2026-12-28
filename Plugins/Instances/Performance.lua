------------------------------------------------------------
-- Performance.lua - Warcraft Logs rankings in the Raids tab (#661)
--
-- The Raids tab's second view, behind the Lockouts | Performance switch: a
-- raid x character grid of Warcraft Logs scores in their percentile colours.
-- The data is AltStableLogsData, which AltStable Companion writes into its
-- own generated addon (AltStableLogs\LogsData.lua): docs/LOGS-CONTRACT.md is
-- the shape and the reading rules. The addon makes no web request.
--
-- Two modes, never both (owner, 2026-12-09):
--   * a raid's name opens or closes its boss rows, every character's score
--     per boss;
--   * a score opens that character's detail pane under the grid (a boss score
--     opens it with that boss marked). Opening the pane closes every raid;
--     opening a raid closes the pane.
--
-- The role menu (Automatic / Damage / Healing / Tank) picks which of the
-- file's three tables each cell shows. Automatic is per character AND per
-- raid: the file's `auto`, then the spec the Roster recorded, then Damage. An
-- explicit role never shows another role's numbers: a character with none in
-- it is a muted dash. The metric menu picks Best / Median / All Star Points.
-- Both are saved (AltStableConfig.raidsPerfRole, raidsPerfMetric).
--
-- Loaded after AltStableInstances.lua, whose panel, raid list and art it uses
-- (AltStable.RaidsPlugin).
------------------------------------------------------------

local SI = AltStable and AltStable.RaidsPlugin
if not SI then return end

local P = {}
SI.Perf = P

-- The contract version this reader knows. A newer file is not read at all.
P.CONTRACT_VERSION = 1

------------------------------------------------------------
-- Reading the file (docs/LOGS-CONTRACT.md, section 3)
------------------------------------------------------------

-- Warcraft Logs' zone ids for the raids: the live set, measured on the first
-- night's reports (2026-12-09, the contract's "Measured" section). 3004-3006
-- carry the same names and answer "Unable to load rankings data". An id that
-- isn't here is matched by name, when no other id in the file has that name.
P.ZONE_IDS = {
    [3003] = "Barrow Deeps",
    [3002] = "Hyjal Summit",
    [3001] = "Onyxia's Lair",
}
-- Warcraft Logs' names that don't contain the raid's own (lower case).
P.ZONE_NAMES = {
    ["onyxia"] = "Onyxia's Lair",
}

local ROLES = { "dps", "hps", "tank" }
local IS_ROLE = { dps = true, hps = true, tank = true }

-- A number that can be drawn: not NaN, not infinite.
local function Num(v)
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
end
local function Str(v) return type(v) == "string" and v or nil end

local function ReadStars(t)
    if type(t) ~= "table" then return nil end
    local points = Num(t.points)
    if not points then return nil end
    return { points = points, rank = Num(t.rank) }
end

local function ReadBoss(b)
    if type(b) ~= "table" then return nil end
    local id, name = Num(b.id), Str(b.name)
    if not id and not name then return nil end
    return {
        id = id, name = name or "?",
        best = Num(b.best), median = Num(b.median), amount = Num(b.amount),
        kills = Num(b.kills), fastest = Num(b.fastest), spec = Str(b.spec),
        allStars = ReadStars(b.allStars),
    }
end

-- One role table, or nil when it isn't one. Fields of the wrong type read as
-- missing; unknown ones are ignored.
local function ReadRole(t)
    if type(t) ~= "table" then return nil end
    local out = {
        fetched = Num(t.fetched), bestAvg = Num(t.bestAvg), medianAvg = Num(t.medianAvg),
        kills = Num(t.kills), allStars = ReadStars(t.allStars), bosses = {},
    }
    if type(t.bosses) == "table" then
        for _, b in ipairs(t.bosses) do
            local boss = ReadBoss(b)
            if boss then out.bosses[#out.bosses + 1] = boss end
        end
    end
    -- The contract's zone-level kills is the sum of the bosses' (to confirm):
    -- the same sum here when the file leaves it out.
    if not out.kills then
        local sum, any = 0, false
        for _, b in ipairs(out.bosses) do
            if b.kills then sum, any = sum + b.kills, true end
        end
        if any then out.kills = sum end
    end
    return out
end

local function ReadZone(zid, z)
    local zone = {
        zoneID = zid, name = Str(z.zone), size = Num(z.size),
        auto = IS_ROLE[z.auto] and z.auto or nil,
    }
    local any = false
    for _, role in ipairs(ROLES) do
        zone[role] = ReadRole(z[role])
        if zone[role] then any = true end
    end
    return any and zone or nil
end

-- The raid a zone stands for, by name: only when no other zone id in the
-- file carries that name (Forever has an older set and "Complete Raid" zones
-- with the same names), else nil.
local function RaidByName(name, nameIDs)
    local key = name:lower()
    local ids = nameIDs[key]
    local n = 0
    for _ in pairs(ids or {}) do n = n + 1 end
    if n ~= 1 then return nil end
    if P.ZONE_NAMES[key] then return P.ZONE_NAMES[key] end
    local r = SI.matchRaid and SI.matchRaid(key)
    return r and r.apiName or nil
end

-- The whole file as the view uses it, or nil when there is none it can read:
--   { written, chars = { [guid] = { wclID, borrowed, raids = { [apiName] = zone } } } }
-- zone = { zoneID, name, size, auto, dps, hps, tank }, a role table nil when absent.
function P.Read(data)
    local d = data
    if d == nil then d = rawget(_G, "AltStableLogsData") end
    if type(d) ~= "table" or not Num(d.version) or d.version > P.CONTRACT_VERSION
       or type(d.chars) ~= "table" then
        return nil
    end

    -- Every zone name in the file and which ids carry it, the known ids
    -- included: an older zone's name is not unique when another alt has the
    -- live one (Codex on #663).
    local nameIDs = {}
    for _, c in pairs(d.chars) do
        if type(c) == "table" and type(c.zones) == "table" then
            for zid, z in pairs(c.zones) do
                if type(zid) == "number" and type(z) == "table" and type(z.zone) == "string" then
                    local key = z.zone:lower()
                    nameIDs[key] = nameIDs[key] or {}
                    nameIDs[key][zid] = true
                end
            end
        end
    end

    local out = { written = Num(d.written), chars = {} }
    for guid, c in pairs(d.chars) do
        if type(guid) == "string" and type(c) == "table" and type(c.zones) == "table" then
            local entry = { wclID = Num(c.wclID), borrowed = (c.borrowed == true), raids = {} }
            -- By id first. A name match never takes a raid an id already has,
            -- and two name matches for one raid leave it empty, not a guess.
            local byName = {}
            for zid, z in pairs(c.zones) do
                if type(zid) == "number" and type(z) == "table" then
                    local raid, viaName = P.ZONE_IDS[zid], false
                    if not raid and type(z.zone) == "string" then
                        raid, viaName = RaidByName(z.zone, nameIDs), true
                    end
                    local zone = raid and ReadZone(zid, z)
                    if zone and viaName then
                        byName[raid] = (byName[raid] == nil) and zone or false
                    elseif zone then
                        entry.raids[raid] = zone
                    end
                end
            end
            for raid, zone in pairs(byName) do
                if zone and not entry.raids[raid] then entry.raids[raid] = zone end
            end
            if next(entry.raids) then out.chars[guid] = entry end
        end
    end
    return out
end

------------------------------------------------------------
-- Roles, metrics, colours
------------------------------------------------------------

P.ROLE_CHOICES = {
    { id = "auto", text = "Automatic" },
    { id = "dps",  text = "Damage" },
    { id = "hps",  text = "Healing" },
    { id = "tank", text = "Tank" },
}
P.METRIC_CHOICES = {
    { id = "best",     text = "Best Performance Average",   short = "Best Perf. Avg" },
    { id = "median",   text = "Median Performance Average", short = "Median Perf. Avg" },
    { id = "allstars", text = "All Star Points",            short = "All Star Points" },
}
local ROLE_TEXT = { dps = "Damage", hps = "Healing", tank = "Tank" }
local ROLE_ICON = {
    dps  = "|A:roleicon-tiny-dps:14:14|a",
    hps  = "|A:roleicon-tiny-healer:14:14|a",
    tank = "|A:roleicon-tiny-tank:14:14|a",
}
P.ROLE_TEXT, P.ROLE_ICON = ROLE_TEXT, ROLE_ICON

-- "Highest DPS" or "Highest HPS": a tank's ranking is its damage.
function P.AmountLabel(role) return role == "hps" and "Highest HPS" or "Highest DPS" end

local function Choice(key, list, default)
    local v = AltStableConfig and AltStableConfig[key]
    for _, c in ipairs(list) do if c.id == v then return v end end
    return default
end
function P.RoleChoice()   return Choice("raidsPerfRole", P.ROLE_CHOICES, "auto") end
function P.MetricChoice() return Choice("raidsPerfMetric", P.METRIC_CHOICES, "best") end

local function SetChoice(key, list, id, default)
    local ok = false
    for _, c in ipairs(list) do if c.id == id then ok = true end end
    if not ok then return end
    AltStableConfig = AltStableConfig or {}
    AltStableConfig[key] = (id ~= default) and id or nil
    if SI.Refresh then SI.Refresh() end
end
function P.SetRoleChoice(id)   SetChoice("raidsPerfRole", P.ROLE_CHOICES, id, "auto") end
function P.SetMetricChoice(id) SetChoice("raidsPerfMetric", P.METRIC_CHOICES, id, "best") end

-- The role of the spec the Roster recorded (the tree with the most points),
-- or nil. Forever's trees are the classic ones, so the healing and tanking
-- trees are known by name; Feral Combat does both and counts as damage.
local HEAL_TREES = { holy = true, discipline = true, restoration = true }
local TANK_TREES = { protection = true }
function P.SpecRole(guid)
    local f = AltStable.TalentSpec
    if type(f) ~= "function" then return nil end
    local ok, s = pcall(f, guid)
    local name = ok and type(s) == "table" and type(s.name) == "string" and s.name:lower()
    if not name then return nil end
    if HEAL_TREES[name] then return "hps" end
    if TANK_TREES[name] then return "tank" end
    return "dps"
end

-- The table a cell shows: the role chosen, or for Automatic the file's `auto`
-- for that raid, then the recorded spec's role, then Damage.
function P.RoleFor(zone, choice, guid)
    if IS_ROLE[choice] then return choice end
    if zone and zone.auto and zone[zone.auto] then return zone.auto end
    return P.SpecRole(guid) or "dps"
end

function P.ZoneScore(t, metric)
    if not t then return nil end
    if metric == "median" then return t.medianAvg end
    if metric == "allstars" then return t.allStars and t.allStars.points end
    return t.bestAvg
end

function P.BossScore(b, metric)
    if not b then return nil end
    if metric == "median" then return b.median end
    if metric == "allstars" then return b.allStars and b.allStars.points end
    return b.best
end

-- Warcraft Logs' percentile colours, on the whole number it shows.
function P.ParseColor(pct)
    local p = math.floor(pct or 0)
    if p >= 100 then return 0.898, 0.800, 0.502 end   -- #e5cc80
    if p >= 99  then return 0.886, 0.408, 0.659 end   -- #e268a8
    if p >= 95  then return 1.000, 0.502, 0.000 end   -- #ff8000
    if p >= 75  then return 0.639, 0.208, 0.933 end   -- #a335ee
    if p >= 50  then return 0.000, 0.439, 1.000 end   -- #0070ff
    if p >= 25  then return 0.118, 1.000, 0.000 end   -- #1eff00
    return 0.400, 0.400, 0.400                        -- #666666
end

-- The number as a cell shows it, and its colour: a percentile floored and
-- coloured, All Star Points rounded in the plain value colour.
function P.ScoreText(v, metric)
    if not v then return nil end
    if metric == "allstars" then
        local c = AltStable.C and AltStable.C.TEXT_VALUE or { 0.95, 0.95, 0.95 }
        return tostring(math.floor(v + 0.5)), c[1], c[2], c[3]
    end
    return tostring(math.floor(v)), P.ParseColor(v)
end

function P.Ago(ts, now)
    if not ts then return nil end
    local d = math.max(0, (now or time()) - ts)
    if d < 60 then return "just now" end
    if d < 3600 then return math.floor(d / 60) .. "m ago" end
    if d < 86400 then return math.floor(d / 3600) .. "h ago" end
    return math.floor(d / 86400) .. "d ago"
end

function P.Thousands(n)
    if not n then return nil end
    local s = tostring(math.floor(n + 0.5))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

function P.Duration(ms)
    if not ms then return nil end
    local s = math.floor(ms / 1000 + 0.5)
    return ("%d:%02d"):format(math.floor(s / 60), s % 60)
end

local DASH = "|cff555555\226\128\148|r"   -- the muted em dash

------------------------------------------------------------
-- What the grid shows
------------------------------------------------------------

-- The characters with rankings that AltStable knows, ranked as the lockouts
-- rank theirs: level, item level, name.
function P.Columns(model)
    local cols = {}
    if not model then return cols end
    for guid, entry in pairs(model.chars) do
        local c = AltStableDB and AltStableDB[guid]
        -- #680: another ruleset's character is left out with the switch on.
        if type(c) == "table" and c.name
           and not (AltStable.IsCharacterOnOtherRuleset and AltStable.IsCharacterOnOtherRuleset(guid, c)) then
            cols[#cols + 1] = { guid = guid, name = c.name, class = c.class,
                                level = tonumber(c.level) or 0, ilvl = tonumber(c.ilvl) or 0,
                                entry = entry }
        end
    end
    table.sort(cols, function(a, b)
        if a.level ~= b.level then return a.level > b.level end
        if a.ilvl ~= b.ilvl then return a.ilvl > b.ilvl end
        if a.name ~= b.name then return a.name < b.name end
        return a.guid < b.guid
    end)
    local max = SI.LAYOUT and SI.LAYOUT.MAX_COLS or 40
    while #cols > max do cols[#cols] = nil end
    return cols
end

-- One column's raid: the zone, the role shown, and that role's table (nil:
-- a dash).
function P.Cell(col, raidName, choice)
    local zone = col.entry and col.entry.raids[raidName]
    local role = P.RoleFor(zone, choice, col.guid)
    return zone, role, zone and zone[role] or nil
end

local function BossKey(b)
    return b.id and ("#" .. b.id) or ("n:" .. (b.name or "?"):lower())
end
P.BossKey = BossKey

function P.FindBoss(t, key)
    if not t then return nil end
    for _, b in ipairs(t.bosses) do if BossKey(b) == key then return b end end
    return nil
end

-- A raid's bosses across the columns, in Warcraft Logs' order as the first
-- column that has them gives it: { key, name, id }.
function P.BossList(cols, raidName, choice)
    local out, seen = {}, {}
    for _, col in ipairs(cols) do
        local _, _, t = P.Cell(col, raidName, choice)
        for _, b in ipairs(t and t.bosses or {}) do
            local key = BossKey(b)
            if not seen[key] then
                seen[key] = true
                out[#out + 1] = { key = key, name = b.name, id = b.id }
            end
        end
    end
    return out
end

-- The raids the grid lists: the launch raids, and a returning one once a
-- column has rankings there.
function P.Raids(cols)
    local out = {}
    for _, r in ipairs(SI.RAIDS or {}) do
        local any = not r.later
        for _, col in ipairs(cols) do
            if any then break end
            if col.entry.raids[r.apiName] then any = true end
        end
        if any then out[#out + 1] = r end
    end
    return out
end

-- The newest `fetched` among the tables the grid shows, each column's role
-- resolved per raid as its cells resolve it: the footer's age. A hidden
-- role's newer answer says nothing about what is on screen (Codex on #663).
function P.NewestFetch(cols, raids, choice)
    local newest
    for _, col in ipairs(cols) do
        for _, r in ipairs(raids) do
            local _, _, t = P.Cell(col, r.apiName, choice)
            local f = t and t.fetched
            if f and (not newest or f > newest) then newest = f end
        end
    end
    return newest
end

------------------------------------------------------------
-- The two modes (session state)
------------------------------------------------------------

-- sel = { guid, raid, boss } (boss: a BossKey or nil): the detail pane.
-- expanded[raid apiName] = true: raids showing their bosses.
P.state = { sel = nil, expanded = {} }

function P.ToggleRaid(raidName)
    local st = P.state
    if st.expanded[raidName] then
        st.expanded[raidName] = nil
    else
        st.expanded[raidName] = true
        st.sel = nil                         -- a raid opened: the pane closes
    end
    if SI.Refresh then SI.Refresh() end
end

-- A score clicked. The same score again closes the pane.
function P.Select(guid, raidName, bossKey)
    local st, cur = P.state, P.state.sel
    if cur and cur.guid == guid and cur.raid == raidName and cur.boss == bossKey then
        st.sel = nil
    else
        st.sel = { guid = guid, raid = raidName, boss = bossKey }
        st.expanded = {}                     -- the pane opened: every raid closes
    end
    if SI.Refresh then SI.Refresh() end
end

function P.CloseDetail()
    P.state.sel = nil
    if SI.Refresh then SI.Refresh() end
end

-- On opening the view with nothing open: the character being played, in the
-- raid it has the most kills logged in for the role shown. The file has no
-- date for a log, so "most kills" stands in for "most recently logged".
function P.DefaultSelection(cols, choice)
    local me = UnitGUID and UnitGUID("player")
    for _, col in ipairs(cols) do
        if col.guid == me then
            local bestRaid, bestKills
            for _, r in ipairs(P.Raids(cols)) do
                local _, _, t = P.Cell(col, r.apiName, choice)
                if t then
                    local k = t.kills or 0
                    if not bestKills or k > bestKills then bestRaid, bestKills = r.apiName, k end
                end
            end
            return bestRaid and { guid = me, raid = bestRaid } or nil
        end
    end
    return nil
end

------------------------------------------------------------
-- Widgets
------------------------------------------------------------

local LAY = SI.LAYOUT
local NAME_COL_W, COL_W, HEADER_H = LAY.NAME_COL_W, LAY.COL_W, LAY.HEADER_H
local ROW_H, ROW_GAP, PAD_X, PAD_Y = LAY.ROW_H, LAY.ROW_GAP, LAY.PAD_X, LAY.PAD_Y
local TITLE_H, HBAR_H, MAX_VIEW_COLS = LAY.TITLE_H, LAY.HBAR_H, LAY.MAX_VIEW_COLS
local STATS_H = LAY.STATS_H or 30
local BOSS_H = 22
local VBAR_W = 12
local TOOLBAR_W = 560            -- the switch and both menus on the title line
local PANE_W = 640
local PANE_HEAD_H, PANE_STATS_H, PANE_THEAD_H, PANE_ROW_H = 28, 40, 20, 20
local ARROW = "Interface\\ChatFrame\\ChatFrameExpandArrow"
-- A boss's portrait: the client draws it from a creature display id, as its
-- own Encounter Journal does, so no image ships (#739). By Warcraft Logs
-- encounter id, never by name: the client names some of these fights
-- differently. Every id was read in the client and its portrait looked at
-- (/fp steps as bosses, 71542; docs/forever-api-notes.md). A fight with
-- several bosses shows one of them, named here.
P.BOSS_DISPLAY = {
    [251084] = 8570,     -- Onyxia
    -- Hyjal Summit
    [3337] = 136071,     -- Bandalar, Summit Guardian
    [3338] = 140148,     -- Old Gloomlurker
    [3339] = 136166,     -- Time-Lost Battalion: Basaltus
    [3340] = 140306,     -- Sylvestris Dusksong
    [3341] = 136065,     -- Anara Chillwind
    [3342] = 138023,     -- Elder Minderel
    [3343] = 136167,     -- Tracker Stillwind
    [3344] = 137771,     -- Ancient of Decay
    [3345] = 138177,     -- Gharalis the Abyssal
    [3346] = 136184,     -- Kathris the Haunted
    [3347] = 136169,     -- Council of Thorns: Lady Starsong
    [3348] = 137726,     -- Nythus the Dreambound
    [3349] = 136172,     -- The Wild King: Valdrus Blackthorne
    -- Barrow Deeps
    [3483] = 144287,     -- Well of Sorrow
    [3484] = 144670,     -- Amethrax
    [3485] = 105317,     -- Ravus and Darlissa: Ravus
    [3486] = 145087,     -- Elder Tangleclaw
    [3487] = 142070,     -- Del'lynar Songwood
    [3488] = 144614,     -- Umbrinoth
    [3489] = 144154,     -- Khalith the Dreadspinner
    [3490] = 142071,     -- Sonya Darkhallow
    [3491] = 141938,     -- Chillhowl
}
-- A boss with no display id here.
P.BOSS_FALLBACK = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"
local BOSS_ICON = 18     -- its size, in the grid's rows and the pane's

-- The frozen header line (the Raid label, the column names scrolling
-- sideways in hdrScroll) stays put; everything under it is in `body`, which
-- scrolls up and down when the window can't show it all: the raid rows (their
-- names in bodyChild, their scores in colScroll, sideways), the sideways bar
-- and the detail pane.
local view, hdrScroll, hdrChild, body, bodyChild, vbar
local colScroll, colChild, hbar, headerBG, headerSep, raidHdr, emptyFS
-- The pane keeps its own width (its table's columns are fixed) and scrolls
-- sideways in paneScroll when the window is narrower; its close button and
-- age sit on paneHead, over the visible right edge (Codex on #663).
local roleBtn, metricBtn, pane, paneScroll, paneBar, paneHead
local W = { headers = {}, rows = {}, cells = {}, cvlines = {}, hlines = {}, paneRows = {} }
P._W = W

local function C() return AltStable.C end

local function FS(parent, template, justify)
    local f = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
    f:SetJustifyH(justify or "LEFT")
    return f
end

-- Four 1px edges: the gold selection border (the cell keeps its colour).
local function Border(frame, layer)
    local edges = {}
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local e = frame:CreateTexture(nil, layer or "OVERLAY")
        if side == "TOP" or side == "BOTTOM" then
            e:SetHeight(1)
            e:SetPoint(side .. "LEFT", frame, side .. "LEFT", 0, 0)
            e:SetPoint(side .. "RIGHT", frame, side .. "RIGHT", 0, 0)
        else
            e:SetWidth(1)
            e:SetPoint("TOP" .. side, frame, "TOP" .. side, 0, 0)
            e:SetPoint("BOTTOM" .. side, frame, "BOTTOM" .. side, 0, 0)
        end
        edges[#edges + 1] = e
    end
    return edges
end

local function ShowBorder(edges, on, alpha)
    local a = C().ACCENT
    for _, e in ipairs(edges) do
        e:SetColorTexture(a[1], a[2], a[3], alpha or 0.85)
        if on then e:Show() else e:Hide() end
    end
end

-- The menus' buttons: a dark well, a thin accent edge, the choice and an arrow.
local function DropButton(parent, w, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, 20)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.edges = Border(b, "BORDER")
    b.label = FS(b, "GameFontHighlightSmall")
    b.label:SetPoint("LEFT", b, "LEFT", 8, 0)
    b.label:SetPoint("RIGHT", b, "RIGHT", -20, 0)
    b.arrow = b:CreateTexture(nil, "OVERLAY")
    b.arrow:SetSize(12, 12)
    b.arrow:SetTexture(ARROW)
    if b.arrow.SetRotation then b.arrow:SetRotation(-math.pi / 2) end
    b.arrow:SetPoint("RIGHT", b, "RIGHT", -6, 0)
    function b.Paint(self, hover)
        local r, g, bl, a = 0.03, 0.03, 0.04, 1
        if AltStable.SkinWellColor then r, g, bl, a = AltStable.SkinWellColor() end
        if hover then r, g, bl = r + 0.08, g + 0.08, bl + 0.08 end
        self.bg:SetColorTexture(r, g, bl, a)
        local ac = C().ACCENT
        for _, e in ipairs(self.edges) do e:SetColorTexture(ac[1], ac[2], ac[3], 0.55) end
        self.arrow:SetVertexColor(ac[1], ac[2], ac[3], 1)
        local t = C().TEXT_NORM
        self.label:SetTextColor(t[1], t[2], t[3])
    end
    b:SetScript("OnEnter", function(self) self:Paint(true) end)
    b:SetScript("OnLeave", function(self) self:Paint(false) end)
    b:SetScript("OnClick", onClick)
    b:Paint(false)
    return b
end

-- A thin bar: the thumb in the accent colour on a dark track.
local function ScrollBar(parent, orientation, length)
    local bar = CreateFrame("Slider", nil, parent)
    bar:SetOrientation(orientation)
    if orientation == "HORIZONTAL" then bar:SetHeight(HBAR_H) else bar:SetWidth(VBAR_W - 2) end
    bar:SetValueStep(1)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints(bar)
    track:SetColorTexture(0, 0, 0, 0.40)
    bar.thumb = bar:CreateTexture(nil, "OVERLAY")
    if orientation == "HORIZONTAL" then bar.thumb:SetSize(length, HBAR_H)
    else bar.thumb:SetSize(VBAR_W - 2, length) end
    bar:SetThumbTexture(bar.thumb)
    bar:Hide()
    return bar
end

local CHECK_ON  = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:255:255:255|t "
local CHECK_OFF = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14:0:0:32:32:0:32:0:32:60:60:60|t "

-- The entries of a menu, the current choice checked.
function P.MenuEntries(list, current, icons)
    local out = {}
    for _, c in ipairs(list) do
        local icon = icons and icons[c.id] and (icons[c.id] .. " ") or ""
        out[#out + 1] = { id = c.id, text = ((c.id == current) and CHECK_ON or CHECK_OFF) .. icon .. c.text }
    end
    return out
end

local function OpenRoleMenu(btn)
    if not AltStable.ShowMenu then return end
    AltStable.ShowMenu(P.MenuEntries(P.ROLE_CHOICES, P.RoleChoice(), ROLE_ICON),
                       function(id) P.SetRoleChoice(id) end, nil, { anchor = btn })
end

local function OpenMetricMenu(btn)
    if not AltStable.ShowMenu then return end
    AltStable.ShowMenu(P.MenuEntries(P.METRIC_CHOICES, P.MetricChoice()),
                       function(id) P.SetMetricChoice(id) end, nil, { anchor = btn })
end

------------------------------------------------------------
-- Tooltips
------------------------------------------------------------

local function RoleLine(role, choice)
    local text = (ROLE_ICON[role] or "") .. " " .. (ROLE_TEXT[role] or role)
          .. (role == "hps" and " (HPS)" or " (DPS)")
    if choice == "auto" then text = text .. "  |cff888888Automatic|r" end
    return text
end

local function TipLine(label, value)
    if value == nil then return end
    GameTooltip:AddDoubleLine(label, value, 0.75, 0.75, 0.75, 1, 1, 1)
end

local function CellTooltip(self)
    local d = self.info
    if not d then return end
    local choice = P.RoleChoice()
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    if d.boss then
        GameTooltip:AddLine(d.bossName or "?", 0.6, 0.8, 1)
        GameTooltip:AddLine(d.raidName, 0.7, 0.7, 0.7)
    else
        GameTooltip:AddLine(d.raidName, 0.6, 0.8, 1)
    end
    GameTooltip:AddLine(d.charName, AltStable.GetClassRGB(d.class))
    local t = d.t
    local what   -- what Best and Median are, where the tooltip shows them
    if d.noZone then
        GameTooltip:AddLine("No rankings in this raid.", 0.6, 0.6, 0.6)
    else
        GameTooltip:AddLine(RoleLine(d.role, choice), 0.9, 0.9, 0.9)
    end
    if d.noZone then
        -- said above
    elseif not t then
        GameTooltip:AddLine("No " .. (ROLE_TEXT[d.role] or d.role) .. " rankings here.", 0.6, 0.6, 0.6)
    elseif d.boss then
        local b = d.b
        if b then
            what = "Best and Median are Warcraft Logs percentiles: of the best kill, and of the middle one."
            TipLine("Best %", b.best and math.floor(b.best))
            TipLine("Median %", b.median and math.floor(b.median))
            TipLine(P.AmountLabel(d.role), P.Thousands(b.amount))
            TipLine("Kills", b.kills)
            TipLine("Fastest", P.Duration(b.fastest))
            TipLine("All Star Points", b.allStars and P.Thousands(b.allStars.points))
            TipLine("Spec", b.spec)
        else
            GameTooltip:AddLine("Not ranked on this boss.", 0.6, 0.6, 0.6)
        end
    else
        what = "Warcraft Logs percentiles averaged over the bosses: of the best kill on each, and of the middle one."
        TipLine("Best Perf. Avg", t.bestAvg and math.floor(t.bestAvg))
        TipLine("Median Perf. Avg", t.medianAvg and math.floor(t.medianAvg))
        TipLine("Kills", t.kills)
        if t.allStars then
            TipLine("All Star Points", P.Thousands(t.allStars.points)
                    .. (t.allStars.rank and ("  (rank " .. P.Thousands(t.allStars.rank) .. ")") or ""))
        end
    end
    if what then GameTooltip:AddLine(what, 0.6, 0.6, 0.6, true) end
    if t and t.fetched then GameTooltip:AddLine("Updated " .. P.Ago(t.fetched), 0.6, 0.85, 1) end
    if d.borrowed then
        GameTooltip:AddLine("Borrowed: another player's logs (for testing)", 1, 0.5, 0.3)
    end
    if d.clickable then GameTooltip:AddLine("Click for details", 0.5, 0.5, 0.5) end
    GameTooltip:Show()
end

------------------------------------------------------------
-- Pools
------------------------------------------------------------

local function GetHeader(i)
    local btn = W.headers[i]
    if not btn then
        btn = CreateFrame("Button", nil, hdrChild)
        btn:SetSize(COL_W, HEADER_H)
        btn.text = FS(btn, "GameFontHighlightSmall", "CENTER")
        btn.text:SetAllPoints()
        btn:SetScript("OnEnter", function(self)
            if not self.fullName then return end
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(self.fullName, AltStable.GetClassRGB(self.class))
            if self.borrowed then
                GameTooltip:AddLine("Borrowed: another player's logs (for testing)", 1, 0.5, 0.3)
            end
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        W.headers[i] = btn
    end
    return btn
end

local function RaidTooltip(self)
    if not self.raidName then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine(self.display or self.raidName, 0.6, 0.8, 1)
    GameTooltip:AddLine(P.state.expanded[self.raidName] and "Click to hide its bosses"
                        or "Click to show every boss", 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

-- A grid row's frozen part: the band, the raid's art or the boss's icon, the
-- name, and the open/close mark. The name is a button: a raid's opens it.
local function GetRow(j)
    local r = W.rows[j]
    if not r then
        r = {}
        r.band  = bodyChild:CreateTexture(nil, "BACKGROUND", nil, 1)
        r.art   = bodyChild:CreateTexture(nil, "BORDER", nil, 0)
        r.shade = bodyChild:CreateTexture(nil, "BORDER", nil, 1)
        r.hit = CreateFrame("Button", nil, bodyChild)
        r.icon = r.hit:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(BOSS_ICON, BOSS_ICON)
        r.label = FS(r.hit, "GameFontNormal")
        r.mark = r.hit:CreateTexture(nil, "ARTWORK")
        r.mark:SetSize(14, 14)
        r.mark:SetPoint("RIGHT", r.hit, "RIGHT", -6, 0)
        r.hit:SetScript("OnClick", function(self)
            if self.raidName then P.ToggleRaid(self.raidName) end
        end)
        r.hit:SetScript("OnEnter", RaidTooltip)
        r.hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
        W.rows[j] = r
    end
    return r
end

local function HideRow(r)
    r.band:Hide(); r.art:Hide(); r.shade:Hide(); r.hit:Hide()
end

local function GetCell(j, i)
    W.cells[j] = W.cells[j] or {}
    local cell = W.cells[j][i]
    if not cell then
        cell = CreateFrame("Button", nil, colChild)
        cell.hl = cell:CreateTexture(nil, "BACKGROUND")
        cell.hl:SetAllPoints()
        cell.hl:SetColorTexture(1, 1, 1, 0.06)
        cell.hl:Hide()
        cell.text = FS(cell, "GameFontHighlightSmall", "CENTER")
        cell.text:SetPoint("CENTER")
        cell.edges = Border(cell)
        cell:SetScript("OnClick", function(self)
            local d = self.info
            if d and d.clickable then P.Select(d.guid, d.raid, d.boss) end
        end)
        cell:SetScript("OnEnter", function(self)
            if self.info and self.info.clickable then self.hl:Show() end
            CellTooltip(self)
        end)
        cell:SetScript("OnLeave", function(self) self.hl:Hide(); GameTooltip:Hide() end)
        W.cells[j][i] = cell
    end
    return cell
end

local function GetLine(pool, i, parent, vertical)
    local t = pool[i]
    if not t then
        t = parent:CreateTexture(nil, "ARTWORK")
        t:SetColorTexture(0, 0, 0, 0.40)
        if vertical then t:SetWidth(1) else t:SetHeight(1) end
        pool[i] = t
    end
    return t
end

local function HideFrom(pool, from)
    for k = from, #pool do if pool[k] then pool[k]:Hide() end end
end

------------------------------------------------------------
-- The detail pane
------------------------------------------------------------

-- Boss | Best % | Median % | Highest DPS/HPS | Kills | Fastest
local PANE_COLS = {
    { key = "boss",    x = 34,  w = 210, justify = "LEFT" },
    { key = "best",    x = 250, w = 60,  justify = "CENTER", head = "Best %" },
    { key = "median",  x = 315, w = 70,  justify = "CENTER", head = "Median %" },
    { key = "amount",  x = 390, w = 110, justify = "CENTER" },
    { key = "kills",   x = 505, w = 50,  justify = "CENTER", head = "Kills" },
    { key = "fastest", x = 560, w = 70,  justify = "CENTER", head = "Fastest" },
}
local STAT_LABELS = { "Best Avg", "Median Avg", "Kills Logged", "All Star Points", "Rank" }
local PANE_TABLE_TOP = PANE_HEAD_H + PANE_STATS_H + PANE_THEAD_H + 4

-- The pane's height for a table (nil: the one-line "no rankings" pane).
function P.PaneHeight(t)
    if not t then return PANE_HEAD_H + 30 end
    return PANE_TABLE_TOP + #t.bosses * PANE_ROW_H + 8
end

local function BuildPane()
    paneScroll = CreateFrame("ScrollFrame", nil, bodyChild)
    pane = CreateFrame("Frame", nil, paneScroll)
    pane:SetSize(PANE_W, 1)
    paneScroll:SetScrollChild(pane)
    paneScroll:Hide()
    paneBar = ScrollBar(bodyChild, "HORIZONTAL", 48)
    paneBar:SetScript("OnValueChanged", function(_, val) paneScroll:SetHorizontalScroll(val) end)
    paneHead = CreateFrame("Frame", nil, bodyChild)
    paneHead:SetSize(1, 1)
    paneHead:Hide()
    pane.bg = pane:CreateTexture(nil, "BACKGROUND")
    pane.bg:SetAllPoints()
    pane.top = pane:CreateTexture(nil, "ARTWORK")
    pane.top:SetHeight(1)
    pane.top:SetPoint("TOPLEFT"); pane.top:SetPoint("TOPRIGHT")
    pane.title = FS(pane, "GameFontNormal")
    pane.title:SetPoint("TOPLEFT", pane, "TOPLEFT", 10, -8)
    pane.age = FS(paneHead, "GameFontHighlightSmall", "RIGHT")
    pane.close = CreateFrame("Button", nil, paneHead)
    pane.close:SetSize(18, 18)
    pane.close:SetPoint("TOPRIGHT", paneScroll, "TOPRIGHT", -6, -5)
    pane.close.x = FS(pane.close, "GameFontNormal", "CENTER")
    pane.close.x:SetAllPoints()
    pane.close.x:SetText("\195\151")   -- multiplication sign
    pane.close:SetScript("OnClick", function() P.CloseDetail() end)
    pane.close:SetScript("OnEnter", function(self) self.x:SetTextColor(1, 1, 1) end)
    pane.close:SetScript("OnLeave", function(self) self.x:SetTextColor(0.7, 0.7, 0.7) end)
    pane.age:SetPoint("RIGHT", pane.close, "LEFT", -8, 0)
    pane.stats = {}
    for i, label in ipairs(STAT_LABELS) do
        local s = {}
        s.label = FS(pane, "GameFontDisableSmall")
        s.label:SetPoint("TOPLEFT", pane, "TOPLEFT", 10 + (i - 1) * 124, -(PANE_HEAD_H + 2))
        s.label:SetText(label)
        s.value = FS(pane, "GameFontHighlight")
        s.value:SetPoint("TOPLEFT", s.label, "BOTTOMLEFT", 0, -3)
        pane.stats[i] = s
    end
    pane.thead = {}
    for i, col in ipairs(PANE_COLS) do
        local f = FS(pane, "GameFontDisableSmall", col.justify)
        f:SetWidth(col.w)
        f:SetPoint("TOPLEFT", pane, "TOPLEFT", (col.key == "boss") and 10 or col.x,
                   -(PANE_HEAD_H + PANE_STATS_H + 4))
        f:SetText(col.head or (col.key == "boss" and "Boss" or ""))
        pane.thead[i] = f
    end
    pane.message = FS(pane, "GameFontDisableSmall")
    pane.message:SetPoint("TOPLEFT", pane, "TOPLEFT", 10, -(PANE_HEAD_H + 4))
    pane:Hide()
end

local function GetPaneRow(k)
    local row = W.paneRows[k]
    if not row then
        row = CreateFrame("Frame", nil, pane)
        row:SetHeight(PANE_ROW_H)
        row.tint = row:CreateTexture(nil, "BACKGROUND")
        row.tint:SetAllPoints()
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(BOSS_ICON, BOSS_ICON)
        row.icon:SetPoint("LEFT", row, "LEFT", 10, 0)
        row.fs = {}
        for i, col in ipairs(PANE_COLS) do
            local f = FS(row, "GameFontHighlightSmall", col.justify)
            f:SetWidth(col.w)
            f:SetPoint("LEFT", row, "LEFT", col.x, 0)
            row.fs[i] = f
        end
        row.edges = Border(row)
        W.paneRows[k] = row
    end
    return row
end

local function SetBossIcon(tex, id)
    local display = id and P.BOSS_DISPLAY[id]
    if display then
        -- The rows are reused, and LoadTexture skips a path it applied last:
        -- forget it, or this row's next unknown boss would keep the portrait.
        tex._appliedPath = nil
        SetPortraitTextureFromCreatureDisplayID(tex, display)
    else
        SI.LoadTexture(tex, P.BOSS_FALLBACK)
    end
    tex:Show()
end

P.SetBossIcon = SetBossIcon     -- the lockouts' tooltips draw them too

local function SetPct(fs, v)
    if v then
        fs:SetText(tostring(math.floor(v)))
        fs:SetTextColor(P.ParseColor(v))
    else
        fs:SetText(DASH)
    end
end

-- The selected column and raid, and the table the pane shows.
local function PaneSubject(cols, choice)
    local sel = P.state.sel
    local col
    for _, c in ipairs(cols) do if c.guid == sel.guid then col = c end end
    local zone, role, t
    if col then zone, role, t = P.Cell(col, sel.raid, choice) end
    return col, zone, role or (IS_ROLE[choice] and choice) or "dps", t
end

local function HidePane()
    pane:Hide(); paneScroll:Hide(); paneBar:Hide(); paneHead:Hide()
end

-- Draws the pane for the selection at y (down from bodyChild's top): `width`
-- wide, shown `viewW` wide with a sideways bar under it when that is less.
-- Returns its height, the bar included.
local function DrawPane(cols, choice, y, width, viewW)
    local sel = P.state.sel
    local col, zone, role, t = PaneSubject(cols, choice)
    local raid
    for _, r in ipairs(SI.RAIDS or {}) do if r.apiName == sel.raid then raid = r end end

    local h = P.PaneHeight(t)
    paneScroll:ClearAllPoints()
    paneScroll:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 0, -y)
    paneScroll:SetSize(viewW, h)
    paneScroll:Show()
    paneHead:Show()
    pane:SetWidth(width)
    local over = math.max(0, width - viewW)
    if over > 0 then
        paneBar:SetMinMaxValues(0, over)
        if paneBar:GetValue() > over then paneBar:SetValue(over) end
        paneScroll:SetHorizontalScroll(paneBar:GetValue())
        paneBar:ClearAllPoints()
        paneBar:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 0, -(y + h + 3))
        paneBar:SetWidth(viewW)
        paneBar:Show()
    else
        paneBar:SetValue(0)
        paneScroll:SetHorizontalScroll(0)
        paneBar:Hide()
    end
    local total = h + ((over > 0) and (HBAR_H + 4) or 0)
    pane.bg:SetColorTexture(AltStable.SkinCardColor())
    local ac = C().ACCENT
    pane.top:SetColorTexture(ac[1], ac[2], ac[3], 0.6)

    local name = col and col.name or "?"
    local cr, cg, cb = AltStable.GetClassRGB(col and col.class)
    local hex = ("%02x%02x%02x"):format(math.floor(cr * 255), math.floor(cg * 255), math.floor(cb * 255))
    pane.title:SetText(("|cff%s%s|r  |cff888888\194\183|r  %s   %s"):format(hex, name,
        raid and raid.display or sel.raid, RoleLine(role, choice)))
    pane.age:SetText(t and t.fetched and ("|cff7fbfffUpdated " .. P.Ago(t.fetched) .. "|r") or "")
    pane.close.x:SetTextColor(0.7, 0.7, 0.7)

    for k = 1, #W.paneRows do W.paneRows[k]:Hide() end
    pane:SetHeight(h)
    if not t then
        for _, s in ipairs(pane.stats) do s.label:Hide(); s.value:Hide() end
        for _, f in ipairs(pane.thead) do f:Hide() end
        pane.message:SetText(zone and ("No " .. ROLE_TEXT[role] .. " rankings in this raid.")
                             or "No rankings in this raid.")
        pane.message:Show()
        pane:Show()
        return total
    end
    pane.message:Hide()

    local s = pane.stats
    for _, st in ipairs(s) do st.label:Show(); st.value:Show() end
    SetPct(s[1].value, t.bestAvg)
    SetPct(s[2].value, t.medianAvg)
    local v = C().TEXT_VALUE
    s[3].value:SetText(t.kills and tostring(t.kills) or DASH)
    s[4].value:SetText(t.allStars and P.Thousands(t.allStars.points) or DASH)
    s[5].value:SetText(t.allStars and t.allStars.rank and P.Thousands(t.allStars.rank) or DASH)
    for k = 3, 5 do s[k].value:SetTextColor(v[1], v[2], v[3]) end

    for i, f in ipairs(pane.thead) do
        if PANE_COLS[i].key == "amount" then f:SetText(P.AmountLabel(role)) end
        f:Show()
    end

    for k, b in ipairs(t.bosses) do
        local row = GetPaneRow(k)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, -(PANE_TABLE_TOP + (k - 1) * PANE_ROW_H))
        row:SetPoint("TOPRIGHT", pane, "TOPRIGHT", 0, -(PANE_TABLE_TOP + (k - 1) * PANE_ROW_H))
        SetBossIcon(row.icon, b.id)
        local f = row.fs
        f[1]:SetText(b.name)
        f[1]:SetTextColor(0.9, 0.9, 0.9)
        SetPct(f[2], b.best)
        SetPct(f[3], b.median)
        f[4]:SetText(P.Thousands(b.amount) or DASH)
        f[5]:SetText(b.kills and tostring(b.kills) or DASH)
        f[6]:SetText(P.Duration(b.fastest) or DASH)
        for n = 4, 6 do f[n]:SetTextColor(v[1], v[2], v[3]) end
        local marked = (sel.boss ~= nil and BossKey(b) == sel.boss)
        row.tint:SetColorTexture(ac[1], ac[2], ac[3], marked and 0.08 or 0)
        ShowBorder(row.edges, marked, 0.7)
        row.marked = marked
        row:Show()
    end
    pane:Show()
    return total
end

------------------------------------------------------------
-- Building and drawing
------------------------------------------------------------

local function SetSideways(val)
    colScroll:SetHorizontalScroll(val)
    hdrScroll:SetHorizontalScroll(val)
end

-- The wheel scrolls up and down when there is more below, else sideways;
-- Shift makes it sideways.
local function Wheel(_, delta)
    local sideways = IsShiftKeyDown and IsShiftKeyDown()
    if vbar:IsShown() and not sideways then
        vbar:SetValue(vbar:GetValue() - delta * BOSS_H * 2)
    elseif hbar:IsShown() then
        hbar:SetValue(hbar:GetValue() - delta * COL_W)
    end
end

local function Build()
    local panel = SI.Panel()
    view = CreateFrame("Frame", nil, panel)
    view:SetAllPoints(panel)

    hdrScroll = CreateFrame("ScrollFrame", nil, view)
    hdrChild = CreateFrame("Frame", nil, hdrScroll)
    hdrChild:SetSize(1, 1)
    hdrScroll:SetScrollChild(hdrChild)

    body = CreateFrame("ScrollFrame", nil, view)
    bodyChild = CreateFrame("Frame", nil, body)
    bodyChild:SetSize(1, 1)
    body:SetScrollChild(bodyChild)
    body:EnableMouseWheel(true)
    body:SetScript("OnMouseWheel", Wheel)

    colScroll = CreateFrame("ScrollFrame", nil, bodyChild)
    colChild = CreateFrame("Frame", nil, colScroll)
    colChild:SetSize(1, 1)
    colScroll:SetScrollChild(colChild)
    colScroll:EnableMouseWheel(true)
    colScroll:SetScript("OnMouseWheel", Wheel)

    hbar = ScrollBar(bodyChild, "HORIZONTAL", 48)
    hbar:SetScript("OnValueChanged", function(_, val) SetSideways(val) end)
    vbar = ScrollBar(view, "VERTICAL", 48)
    vbar:SetScript("OnValueChanged", function(_, val) body:SetVerticalScroll(val) end)

    headerBG = view:CreateTexture(nil, "BACKGROUND", nil, 2)
    headerSep = view:CreateTexture(nil, "ARTWORK")
    headerSep:SetHeight(1)
    raidHdr = FS(view, "GameFontNormal")
    raidHdr:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X + 8, -(PAD_Y + TITLE_H + 5))
    raidHdr:SetText("Raid")
    emptyFS = FS(view, "GameFontHighlightSmall")

    metricBtn = DropButton(view, 170, function(self) OpenMetricMenu(self) end)
    metricBtn:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD_X, -PAD_Y + 6)
    roleBtn = DropButton(view, 120, function(self) OpenRoleMenu(self) end)
    roleBtn:SetPoint("RIGHT", metricBtn, "LEFT", -8, 0)

    BuildPane()
    -- Over the pane, Shift and the wheel move the pane's own columns.
    paneScroll:EnableMouseWheel(true)
    paneScroll:SetScript("OnMouseWheel", function(self, delta)
        if IsShiftKeyDown and IsShiftKeyDown() and paneBar:IsShown() then
            paneBar:SetValue(paneBar:GetValue() - delta * COL_W)
        else
            Wheel(self, delta)
        end
    end)
    P.ApplyTheme()
end

function P.ApplyTheme()
    if not view then return end
    local c = C()
    for _, bar in ipairs({ hbar, vbar, paneBar }) do
        bar.thumb:SetColorTexture(c.ACCENT[1], c.ACCENT[2], c.ACCENT[3], 0.85)
    end
    headerSep:SetColorTexture(unpack(c.ACCENT))
    raidHdr:SetTextColor(unpack(c.TEXT_BRIGHT))
    emptyFS:SetTextColor(unpack(c.TEXT_DIM))
    roleBtn:Paint(false)
    metricBtn:Paint(false)
end

function P.Hide()
    P._open = nil
    if view then view:Hide() end
end

-- How much room the window really gave, beside and under the frozen header
-- line: a request the screen clamped scrolls rather than running off it
-- (Codex on #663). Unknown (a panel not laid out yet): no limit.
local function Room(panel)
    local pw, ph = panel:GetWidth() or 0, panel:GetHeight() or 0
    local rowTop = PAD_Y + TITLE_H + HEADER_H
    local w = (pw > NAME_COL_W + COL_W + PAD_X) and (pw - PAD_X - 12) or math.huge
    local h = (ph > rowTop + STATS_H + BOSS_H) and (ph - rowTop - STATS_H - 8) or math.huge
    return w, h
end
P.Room = Room

-- The view's whole draw, called by the panel's Refresh in Performance view.
function P.Refresh()
    if not view then Build() end
    view:Show()
    local panel = SI.Panel()
    local model = P.Read()
    local cols = P.Columns(model)
    local choice, metric = P.RoleChoice(), P.MetricChoice()
    local st = P.state

    -- Opening the view with nothing open: the played character's raid.
    if not P._open then
        P._open = true
        if not st.sel and not next(st.expanded) then st.sel = P.DefaultSelection(cols, choice) end
    end
    -- A selection whose character left the file closes.
    if st.sel then
        local found = false
        for _, col in ipairs(cols) do if col.guid == st.sel.guid then found = true end end
        if not found then st.sel = nil end
    end

    for _, c in ipairs(P.ROLE_CHOICES) do if c.id == choice then roleBtn.label:SetText(c.text) end end
    for _, c in ipairs(P.METRIC_CHOICES) do if c.id == metric then metricBtn.label:SetText(c.short) end end

    local nCols = #cols
    local colX0 = PAD_X + NAME_COL_W
    local hdrTop = -(PAD_Y + TITLE_H)
    local rowTop = PAD_Y + TITLE_H + HEADER_H

    -- The display rows: each raid, and its bosses when it is open.
    local raids = P.Raids(cols)
    local display = {}
    for _, r in ipairs(raids) do
        display[#display + 1] = { raid = r }
        if st.expanded[r.apiName] then
            local bosses = P.BossList(cols, r.apiName, choice)
            for _, b in ipairs(bosses) do display[#display + 1] = { raid = r, boss = b } end
            if #bosses == 0 then display[#display + 1] = { raid = r, none = true } end
        end
    end
    local contentH = 0
    for _, d in ipairs(display) do contentH = contentH + ((d.boss or d.none) and BOSS_H or ROW_H) end

    -- The footer: "Warcraft Logs . N characters linked . Updated X ago",
    -- first, because the window's width counts it.
    local statsBar, statsFS = SI.Footer()
    local dot = "  |cff888888\194\183|r  "
    local text = "|cffffd100Warcraft Logs|r"
    if not model then
        text = text .. dot .. "no data yet"
    else
        text = text .. dot .. nCols .. (nCols == 1 and " character linked" or " characters linked")
        local newest = P.NewestFetch(cols, raids, choice)
        if newest then text = text .. dot .. "Updated " .. P.Ago(newest) end
    end
    statsFS:SetText(text)
    SI.footerRule, SI.footerRuns = nil, nil   -- Raid Lockouts' own
    statsBar:Show()

    if nCols == 0 then
        emptyFS:ClearAllPoints()
        emptyFS:SetPoint("LEFT", panel, "TOPLEFT", colX0 + 10, hdrTop - HEADER_H / 2)
        emptyFS:SetText(model and "No character here has Warcraft Logs rankings yet."
                        or "No Warcraft Logs data yet: AltStable Companion fetches it.")
        emptyFS:Show()
    else
        emptyFS:Hide()
    end
    local emptyW = emptyFS:IsShown() and ((emptyFS:GetStringWidth() or 0) + 20) or 0

    -- Ask for the room the whole grid wants...
    local paneH = 0
    if st.sel then paneH = 10 + P.PaneHeight(select(4, PaneSubject(cols, choice))) end
    local wantCols = math.min(nCols, MAX_VIEW_COLS)
    local wantGridW = NAME_COL_W + math.max(wantCols * COL_W, emptyW)
    local wantBodyH = contentH + ((nCols > wantCols) and (HBAR_H + 4) or 0) + paneH
    SI.SizeWindow(math.max(wantGridW, st.sel and PANE_W or 0, TOOLBAR_W), wantBodyH)

    -- ...then lay out in what it got: fewer columns, the rest sideways, the
    -- pane sideways in its own bar, and the body scrolling up and down when
    -- it doesn't fit.
    local roomW, roomH = Room(panel)
    local function Fit(reserve)
        local fit = math.max(1, math.floor((roomW - NAME_COL_W - reserve) / COL_W))
        local n = math.min(wantCols, fit)
        local hb = (nCols > n) and (HBAR_H + 4) or 0
        local gw = NAME_COL_W + math.max(n * COL_W, emptyW)
        local pw = math.max(gw, PANE_W)
        local pv = math.min(pw, roomW - reserve)
        local pb = (st.sel and pw > pv) and (HBAR_H + 4) or 0
        return n, hb, contentH + hb + paneH + pb, pw, pv
    end
    local viewCols, hbarH, bodyH, paneW, paneViewW = Fit(0)
    local vbarOn = bodyH > roomH
    if vbarOn then viewCols, hbarH, bodyH, paneW, paneViewW = Fit(VBAR_W) end

    local viewportW = viewCols * COL_W
    local fullColsW = nCols * COL_W
    local maxScroll = math.max(0, fullColsW - viewportW)
    local gridW = NAME_COL_W + math.max(viewportW, emptyW)
    local innerW = math.max(gridW, st.sel and paneViewW or 0)
    local bodyViewW = math.min(innerW, roomW - (vbarOn and VBAR_W or 0))
    local bodyViewH = math.min(bodyH, roomH)

    -- The frozen header line.
    headerBG:ClearAllPoints()
    headerBG:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, hdrTop)
    headerBG:SetPoint("BOTTOMRIGHT", panel, "TOPLEFT", PAD_X + gridW, hdrTop - HEADER_H)
    headerBG:SetColorTexture(AltStable.SkinCardHeaderColor())
    headerBG:Show()
    headerSep:ClearAllPoints()
    headerSep:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, hdrTop - HEADER_H)
    headerSep:SetPoint("TOPRIGHT", panel, "TOPLEFT", PAD_X + gridW, hdrTop - HEADER_H)
    headerSep:Show()
    raidHdr:Show()

    hdrScroll:ClearAllPoints()
    hdrScroll:SetPoint("TOPLEFT", panel, "TOPLEFT", colX0, hdrTop)
    hdrScroll:SetSize(math.max(viewportW, 1), HEADER_H)
    hdrChild:SetSize(math.max(fullColsW, viewportW, 1), HEADER_H)
    hdrScroll:Show()
    local names = SI.headerNames(cols, 9)
    for i, col in ipairs(cols) do
        local hdr = GetHeader(i)
        hdr:ClearAllPoints()
        hdr:SetPoint("TOPLEFT", hdrChild, "TOPLEFT", (i - 1) * COL_W, 0)
        hdr.text:SetText(names[i])
        hdr.text:SetTextColor(AltStable.GetClassRGB(col.class))
        hdr.fullName, hdr.class, hdr.borrowed = col.name, col.class, col.entry.borrowed
        hdr:Show()
    end
    HideFrom(W.headers, nCols + 1)

    -- The scrolling body.
    body:ClearAllPoints()
    body:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, -rowTop)
    body:SetSize(math.max(bodyViewW, 1), math.max(bodyViewH, 1))
    bodyChild:SetSize(math.max(innerW, 1), math.max(bodyH, 1))
    body:Show()

    colScroll:ClearAllPoints()
    colScroll:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", NAME_COL_W, 0)
    colScroll:SetSize(math.max(viewportW, 1), math.max(contentH, 1))
    colChild:SetSize(math.max(fullColsW, viewportW, 1), math.max(contentH, 1))
    colScroll:Show()

    local sel = st.sel
    local by, hl = 0, 0           -- down from bodyChild's top
    local function HLine()
        hl = hl + 1
        local t = GetLine(W.hlines, hl, bodyChild)
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 0, -by)
        t:SetPoint("TOPRIGHT", bodyChild, "TOPLEFT", gridW, -by)
        t:Show()
    end

    for j, d in ipairs(display) do
        local isBoss = (d.boss ~= nil) or d.none
        local h = (isBoss and BOSS_H or ROW_H) - ROW_GAP
        local y = -by
        local r = GetRow(j)
        r.band:ClearAllPoints()
        r.band:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 0, y)
        r.band:SetPoint("BOTTOMRIGHT", bodyChild, "TOPLEFT", gridW, y - h)
        if isBoss then
            r.band:SetColorTexture(AltStable.SkinCardGroupColor())
        else
            r.band:SetColorTexture(AltStable.SkinCardColor())
        end
        r.band:Show()

        r.hit:ClearAllPoints()
        r.hit:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 0, y)
        r.hit:SetSize(NAME_COL_W, h)
        r.label:ClearAllPoints()
        r.icon:ClearAllPoints()
        if isBoss then
            r.art:Hide(); r.shade:Hide(); r.mark:Hide()
            r.hit.raidName, r.hit.display = nil, nil
            r.hit:EnableMouse(false)
            if d.none then
                r.icon:Hide()
                r.label:SetPoint("LEFT", r.hit, "LEFT", 26, 0)
                r.label:SetText("No boss ranked yet")
                r.label:SetTextColor(unpack(C().TEXT_DIM))
            else
                r.icon:SetPoint("LEFT", r.hit, "LEFT", 18, 0)
                SetBossIcon(r.icon, d.boss.id)
                r.label:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
                r.label:SetText(d.boss.name)
                r.label:SetTextColor(unpack(C().TEXT_NORM))
            end
            r.label:SetFontObject("GameFontHighlightSmall")
            r.label:SetWidth(NAME_COL_W - 30 - BOSS_ICON)
        else
            local raid = d.raid
            local artPath = raid.art and ((AltStable.MEDIA_PATH or "Interface\\AddOns\\AltStable\\Media\\")
                            .. "Raids\\scene-raid-" .. raid.art .. ".tga")
            if artPath and SI.LoadTexture(r.art, artPath) then
                r.art:ClearAllPoints()
                r.art:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", 0, y)
                r.art:SetPoint("BOTTOMRIGHT", bodyChild, "TOPLEFT", NAME_COL_W, y - h)
                SI.fitBand(r.art, NAME_COL_W, h)
                r.art:Show()
                r.shade:ClearAllPoints()
                r.shade:SetAllPoints(r.art)
                r.shade:SetColorTexture(0, 0, 0, 0.42)
                r.shade:Show()
            else
                r.art:Hide(); r.shade:Hide()
            end
            r.icon:Hide()
            r.label:SetFontObject("GameFontNormal")
            r.label:SetPoint("LEFT", r.hit, "LEFT", 8, 0)
            r.label:SetWidth(NAME_COL_W - 34)
            r.label:SetText(raid.display)
            r.label:SetTextColor(unpack(C().TEXT_BRIGHT))
            r.mark:SetTexture(st.expanded[raid.apiName] and "Interface\\Buttons\\UI-MinusButton-Up"
                              or "Interface\\Buttons\\UI-PlusButton-Up")
            r.mark:Show()
            r.hit.raidName, r.hit.display = raid.apiName, raid.display
            r.hit:EnableMouse(true)
        end
        r.hit:Show()
        AltStable.RefreshHover(r.hit, RaidTooltip, r.hit.raidName)

        for i, col in ipairs(cols) do
            local cell = GetCell(j, i)
            cell:ClearAllPoints()
            cell:SetPoint("TOPLEFT", colChild, "TOPLEFT", (i - 1) * COL_W, y)
            cell:SetSize(COL_W, h)
            local zone, role, t = P.Cell(col, d.raid.apiName, choice)
            local info = {
                guid = col.guid, raid = d.raid.apiName, raidName = d.raid.display,
                charName = col.name, class = col.class, role = role, t = t,
                borrowed = col.entry.borrowed, noZone = (zone == nil) or nil,
            }
            local value
            if d.none then
                info = nil
            elseif d.boss then
                info.boss, info.bossName = d.boss.key, d.boss.name
                info.b = P.FindBoss(t, d.boss.key)
                value = P.BossScore(info.b, metric)
            else
                value = P.ZoneScore(t, metric)
            end
            local text, cr, cg, cb = P.ScoreText(value, metric)
            if text then
                cell.text:SetText(text)
                cell.text:SetTextColor(cr, cg, cb)
                info.clickable = true
            else
                -- A dash still explains itself on hover (Codex on #663),
                -- and opens nothing.
                cell.text:SetText(d.none and "" or DASH)
            end
            cell.info = info
            local selected = sel and info and sel.guid == col.guid and sel.raid == info.raid
                             and sel.boss == info.boss
            ShowBorder(cell.edges, selected and true or false)
            cell.selected = selected and true or nil
            cell.hl:Hide()
            cell:Show()
        end
        for i = nCols + 1, #(W.cells[j] or {}) do W.cells[j][i]:Hide() end
        by = by + (isBoss and BOSS_H or ROW_H)
        HLine()
    end
    for j = #display + 1, #W.rows do HideRow(W.rows[j]) end
    for j = #display + 1, #W.cells do for _, c in ipairs(W.cells[j]) do c:Hide() end end
    HideFrom(W.hlines, hl + 1)

    for i = 1, nCols do
        local t = GetLine(W.cvlines, i, colChild, true)
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", colChild, "TOPLEFT", i * COL_W, 0)
        t:SetPoint("BOTTOMLEFT", colChild, "TOPLEFT", i * COL_W, -contentH)
        t:Show()
    end
    HideFrom(W.cvlines, nCols + 1)
    W.vline = W.vline or GetLine({}, 1, bodyChild, true)
    W.vline:ClearAllPoints()
    W.vline:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", NAME_COL_W, 0)
    W.vline:SetPoint("BOTTOMLEFT", bodyChild, "TOPLEFT", NAME_COL_W, -contentH)
    W.vline:Show()

    -- Sideways: the columns past what fits.
    if maxScroll > 0 then
        hbar:SetMinMaxValues(0, maxScroll)
        if hbar:GetValue() > maxScroll then hbar:SetValue(maxScroll) end
        SetSideways(hbar:GetValue())
        hbar:ClearAllPoints()
        hbar:SetPoint("TOPLEFT", bodyChild, "TOPLEFT", NAME_COL_W, -(contentH + 3))
        hbar:SetWidth(viewportW)
        hbar:Show()
    else
        hbar:SetValue(0)
        SetSideways(0)
        hbar:Hide()
    end

    if st.sel then
        DrawPane(cols, choice, contentH + hbarH + 10, paneW, paneViewW)
    else
        HidePane()
    end

    -- Up and down: what the window couldn't show.
    local maxV = math.max(0, bodyH - bodyViewH)
    if maxV > 0 then
        vbar:SetMinMaxValues(0, maxV)
        if vbar:GetValue() > maxV then vbar:SetValue(maxV) end
        body:SetVerticalScroll(vbar:GetValue())
        vbar:ClearAllPoints()
        vbar:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X + bodyViewW + 2, -rowTop)
        vbar:SetHeight(bodyViewH)
        vbar:Show()
    else
        vbar:SetValue(0)
        body:SetVerticalScroll(0)
        vbar:Hide()
    end
end

P._test = {
    Pane = function() return pane end,
    PaneScroll = function() return paneScroll end,
    PaneBar = function() return paneBar end,
    View = function() return view end,
    Rows = function() return W.rows end,
    RoleButton = function() return roleBtn end,
    MetricButton = function() return metricBtn end,
    HBar = function() return hbar end,
    VBar = function() return vbar end,
    Body = function() return body end,
    HeaderScroll = function() return hdrScroll end,
}
