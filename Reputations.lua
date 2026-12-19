-- Retail-API adapters; see Compat.lua.
local API = AltStable.API
local GetNumFactions        = API.GetNumFactions
local GetFactionDataByIndex = API.GetFactionDataByIndex

------------------------------------------------------------
-- The reputations AltStable tracks - one table, and every consumer (the sheet's
-- columns, the Reputations section, Export, sync clearing) derives from it.
--
-- Keyed by faction ID, never by name. A standing is stored on the character as
-- rep_<factionID> = reaction (1 Hated .. 4 Neutral .. 8 Exalted), and beside it
-- the progress within that standing, rep_<factionID>_v of rep_<factionID>_max
-- (#396; none at Exalted).
--
-- IDs: the Vanilla set from warcraft.wiki.gg's FactionID table; the Forever-only
-- set measured with GetFactionDataByID on 1.60.1.69913 from both sides. Hidden
-- from Alliance (nil there): Windshapers, Bolder'ok Clan, Earthen Ring, Durotar
-- Supply and Logistics. Hidden from Horde: High Order, Brotherhood of the Horse,
-- Azeroth Commerce Authority.
--
-- `short` is the header label, read across (#534: it used to be stacked a letter
-- per line); at most 13 characters, so it fits its column. The full name is in
-- the header's tooltip.
-- `icon` (optional) is a Blizzard icon texture name, usually the faction's
-- tabard, drawn in the header instead of the label. It is used only when the
-- texture resolves on this client (see Columns.lua), so a wrong or missing name
-- falls back to the text label. Where every tabard shares the generic guild
-- tabard icon (the battleground factions, Argent Dawn, Kirin Tor) there is none:
-- it would not tell the columns apart.
------------------------------------------------------------

AltStable.REPUTATIONS = {
    -- Capitals (and Forever's Skyborne, one faction per side)
    { id = 72,   label = "Stormwind",            short = "Stormwind",
      icon = "inv_misc_tournaments_tabard_human" },
    { id = 47,   label = "Ironforge",            short = "Ironforge",
      icon = "inv_misc_tournaments_tabard_dwarf" },
    { id = 69,   label = "Darnassus",            short = "Darnassus",
      icon = "inv_misc_tournaments_tabard_nightelf" },
    { id = 54,   label = "Gnomeregan Exiles",    short = "Gnomeregan",
      icon = "inv_misc_tournaments_tabard_gnome" },
    { id = 2779, label = "High Order",           short = "High Order" },
    { id = 76,   label = "Orgrimmar",            short = "Orgrimmar",
      icon = "inv_misc_tournaments_tabard_orc" },
    { id = 81,   label = "Thunder Bluff",        short = "Thunder Bluff",
      icon = "inv_misc_tournaments_tabard_tauren" },
    { id = 68,   label = "Undercity",            short = "Undercity",
      icon = "inv_misc_tournaments_tabard_scourge" },
    { id = 530,  label = "Darkspear Trolls",     short = "Darkspear",
      icon = "inv_misc_tournaments_tabard_troll" },
    { id = 2778, label = "Windshapers",          short = "Windshapers" },

    -- Azeroth
    { id = 529,  label = "Argent Dawn",          short = "Argent Dawn" },
    { id = 609,  label = "Cenarion Circle",      short = "Cenarion" },
    { id = 59,   label = "Thorium Brotherhood",  short = "Thorium" },
    { id = 576,  label = "Timbermaw Hold",       short = "Timbermaw" },
    { id = 749,  label = "Hydraxian Waterlords", short = "Hydraxian" },
    { id = 270,  label = "Zandalar Tribe",       short = "Zandalar" },
    { id = 910,  label = "Brood of Nozdormu",    short = "Nozdormu" },
    { id = 589,  label = "Wintersaber Trainers", short = "Wintersaber" },
    { id = 21,   label = "Booty Bay",            short = "Booty Bay" },
    { id = 369,  label = "Gadgetzan",            short = "Gadgetzan" },
    { id = 470,  label = "Ratchet",              short = "Ratchet" },
    { id = 577,  label = "Everlook",             short = "Everlook"  },
    { id = 87,   label = "Bloodsail Buccaneers", short = "Bloodsail"  },
    { id = 349,  label = "Ravenholdt",           short = "Ravenholdt" },
    { id = 809,  label = "Shen'dralar",          short = "Shen'dralar" },
    { id = 909,  label = "Darkmoon Faire",       short = "Darkmoon" },
    { id = 92,   label = "Gelkis Clan Centaur",  short = "Gelkis" },
    { id = 93,   label = "Magram Clan Centaur",  short = "Magram" },

    -- Battlegrounds (and Forever's Darkspear Islands pair)
    { id = 730,  label = "Stormpike Guard",      short = "Stormpike" },
    { id = 729,  label = "Frostwolf Clan",       short = "Frostwolf" },
    { id = 890,  label = "Silverwing Sentinels", short = "Silverwing" },
    { id = 889,  label = "Warsong Outriders",    short = "Warsong" },
    { id = 509,  label = "League of Arathor",    short = "Arathor" },
    { id = 510,  label = "The Defilers",         short = "Defilers" },
    { id = 2799, label = "Theramore Expeditionary Force", short = "Theramore",
      icon = "inv_tabard_theramorec60" },
    { id = 2798, label = "Darkspear Raiders",    short = "DS Raiders",
      icon = "inv_tabard_darkspearc60" },

    -- Forever
    { id = 2719, label = "Cenarion Scouts",      short = "Cen. Scouts" },
    { id = 2740, label = "Kirin Tor",            short = "Kirin Tor" },
    { id = 2747, label = "Barkskin Burrow",      short = "Barkskin" },
    { id = 2758, label = "Nightclaw Druids",     short = "Nightclaw" },
    { id = 2765, label = "Guardians of Hyjal",   short = "Hyjal",
      icon = "inv_tabard_raidhyjalc60_b_01_green" },
    { id = 2782, label = "Bolder'ok Clan",       short = "Bolder'ok" },
    { id = 2787, label = "Earthen Ring",         short = "Earthen Ring",
      icon = "inv_misc_tabard_earthenring" },
    { id = 2819, label = "The Watchers",         short = "Watchers" },
    { id = 2826, label = "Brotherhood of the Horse", short = "The Horse" },
    { id = 2827, label = "Powderfuse",           short = "Powderfuse" },
    { id = 2586, label = "Azeroth Commerce Authority", short = "Commerce",
      icon = "inv_tabard_merchantalliancec60" },
    { id = 2587, label = "Durotar Supply and Logistics", short = "Durotar",
      icon = "inv_tabard_merchanthordec60" },
}

function AltStable.RepField(id)
    return "rep_" .. id
end

-- The progress within the standing (#396): rep_<id>_v of rep_<id>_max, e.g.
-- 1234 of 6000 into Honored. Under the rep_ prefix so the scan's and the
-- sync's "^rep_" clearing takes them with the standing; RepFieldsInUse's
-- "^rep_%d+$" never takes them for a faction.
function AltStable.RepProgressFields(id)
    local f = "rep_" .. id
    return f .. "_v", f .. "_max"
end

-- From the faction's struct (measured on 1.60.1.69913: Neutral Orgrimmar,
-- currentStanding 2000 between thresholds 0 and 3000): the value within the
-- standing and its size, or nil. Nil at Exalted (nothing further to gain),
-- when the thresholds don't make a range, or when any of the three is
-- unreadable (a secret value): unknown, never 0.
local function Progress(d, reaction)
    if type(d) ~= "table" or not reaction or reaction >= 8 then return nil end
    local cur = API.PlainNumber(d.currentStanding)
    local lo = API.PlainNumber(d.currentReactionThreshold)
    local hi = API.PlainNumber(d.nextReactionThreshold)
    if not (cur and lo and hi) or hi <= lo then return nil end
    return cur - lo, hi - lo
end

-- Writes the standing and its progress together; the progress goes when it
-- can't be read, so an old number never sits beside a new standing.
local function SetStanding(char, id, reaction, d)
    char[AltStable.RepField(id)] = reaction
    local vf, mf = AltStable.RepProgressFields(id)
    char[vf], char[mf] = Progress(d, reaction)
end

-- The rep fields at least one character holds, in table order. The sheet shows
-- only these: a fresh alt has met four or five factions, not forty-eight, and a
-- column no character has would only ever be blank.
function AltStable.RepFieldsInUse(db)
    local used = {}
    for _, c in pairs(db or {}) do
        if type(c) == "table" then
            for k in pairs(c) do
                if type(k) == "string" and k:find("^rep_%d+$") then used[k] = true end
            end
        end
    end
    local out = {}
    for _, r in ipairs(AltStable.REPUTATIONS) do
        local f = AltStable.RepField(r.id)
        if used[f] then out[#out + 1] = f end
    end
    return out
end

------------------------------------------------------------
-- Scan
--
-- "Met" means present in the character's reputation list. GetFactionDataByID
-- cannot answer that: it returns factions the character has never seen, at a
-- starting standing - a fresh Alliance character reads Kirin Tor and Darkspear
-- Raiders as Hated - while its list holds only the Alliance header and the four
-- capitals.
--
-- The list hides the children of collapsed headers, so the scan expands them
-- all and afterwards re-collapses the ones that were collapsed, walking back to
-- front so earlier indices stay valid. A header nested inside a collapsed
-- header isn't visible to record and comes back expanded; that only changes how
-- the player's reputation window looks.
--
-- Nothing on the character changes unless the list read succeeds: an empty
-- list (not loaded yet) would otherwise erase every standing.
------------------------------------------------------------

local tracked
local function TrackedIDs()
    if not tracked then
        tracked = {}
        for _, r in ipairs(AltStable.REPUTATIONS) do tracked[r.id] = true end
    end
    return tracked
end

-- Plain grouping headers have factionID 0 (measured: "Other"), and 0 is truthy
-- in Lua - so headers are remembered by name when they have no ID.
local function HeaderKey(d)
    return (d.factionID and d.factionID ~= 0) and d.factionID or d.name
end

local function ReadReputationList()
    local collapsed = {}
    for i = 1, GetNumFactions() do
        local d = GetFactionDataByIndex(i)
        if d and d.isHeader and d.isCollapsed then
            collapsed[HeaderKey(d)] = true
        end
    end
    if next(collapsed) then API.ExpandAllFactionHeaders() end

    local met, rows = {}, GetNumFactions()
    for i = 1, rows do
        local d = GetFactionDataByIndex(i)
        -- A header carries a standing only when it is a faction in its own
        -- right (isHeaderWithRep); a plain grouping header is not one.
        if d and (d.factionID or 0) > 0 and (not d.isHeader or d.isHeaderWithRep) then
            met[d.factionID] = d
        end
    end

    if next(collapsed) then
        for i = GetNumFactions(), 1, -1 do
            local d = GetFactionDataByIndex(i)
            if d and d.isHeader and collapsed[HeaderKey(d)] then
                API.CollapseFactionHeader(i)
            end
        end
    end
    return met, rows
end

-- Between full scans (#426): on UPDATE_FACTION, without the full read's
-- expanding and re-collapsing (which fires UPDATE_FACTION itself, and would
-- make the player's reputation window jump on every gain). The list as it is:
-- a visible tracked faction is met, so its standing is written, new or not.
-- A recorded one hidden under a collapsed header is read by its ID. Nothing is
-- ever removed here, and an empty list writes nothing. Declared: a faction met
-- for the first time under a collapsed header waits for the next full scan (an
-- ID read can't say "met").
function AltStable.UpdateReputations(char)
    local n = GetNumFactions()
    if not n or n == 0 then return end
    local ids, visible = TrackedIDs(), {}
    for i = 1, n do
        local d = GetFactionDataByIndex(i)
        if d and (d.factionID or 0) > 0 and (not d.isHeader or d.isHeaderWithRep) then
            visible[d.factionID] = true
            local reaction = API.PlainNumber(d.reaction)
            if ids[d.factionID] and reaction then SetStanding(char, d.factionID, reaction, d) end
        end
    end
    for id in pairs(ids) do
        local field = AltStable.RepField(id)
        if char[field] ~= nil and not visible[id] and API.GetFactionDataByID then
            local d = API.GetFactionDataByID(id)
            local reaction = type(d) == "table" and API.PlainNumber(d.reaction)
            if reaction then SetStanding(char, id, reaction, d) end
        end
    end
end

function AltStable.ScanReputations(char)
    local met, rows = ReadReputationList()
    if rows == 0 then return end

    for k in pairs(char) do
        if type(k) == "string" and k:find("^rep_") then char[k] = nil end
    end
    local ids = TrackedIDs()
    for id, d in pairs(met) do
        local reaction = d.reaction
        if ids[id] and type(reaction) == "number" then
            SetStanding(char, id, reaction, d)
        end
    end
end
