AltStable = AltStable or {}

-- Reputation column: the faction's icon when it has one that exists on this
-- client, 22 wide; else its short name read across, in a column wide enough
-- for it (#534: the names used to be stacked a letter per line, which nobody
-- could read). Either way the header's tooltip has the full name.
local ICON_DIR = "Interface\\Icons\\"
-- 80: an 11-letter name ("Wintersaber") on one line in the small font, beside
-- the sort arrow's 10px; a longer pair of words ("Thunder Bluff") takes two.
AltStable.REP_TEXT_W = 80
local function rep(r)
    local icon
    if r.icon then
        local path = ICON_DIR .. r.icon
        -- Unknown (no GetFileIDFromPath) trusts the name; a confirmed miss
        -- keeps the text label rather than drawing a green box.
        if AltStable.API.TextureExists(path) ~= false then icon = path end
    end
    if icon then
        return { label=r.label, field=AltStable.RepField(r.id), width=22, align="RIGHT",
                 type="rep", group="rep", repIcon=icon }
    end
    return { label=r.label, field=AltStable.RepField(r.id), width=AltStable.REP_TEXT_W,
             align="CENTER", type="rep", group="rep", headerText=r.short }
end

-- Header icons: a header icon fills its column less a margin, so the Class and
-- Race icons come out at 20px in their 22px columns. headerIconSize=20 holds
-- the wider gear (32px) and profession (38px) columns' icons to the same size,
-- rather than 28px icons towering over them.

-- Profession skill column
-- whenRecorded (#565): the column is offered only once a listed character has
-- a rank in it (SheetUI's EligibleColumns).
local function prof(label, skillField, maxField, icon, whenRecorded)
    return { label=label, field=skillField, maxField=maxField, width=38,
             align="RIGHT", type="profSkill", profIcon=icon, group="prof",
             headerIconSize=20, whenRecorded=whenRecorded or nil }
end

-- Sorting (#160):
--   sortText=true   compared as text, case-insensitive, and A to Z on the first
--                   click. Every other column is a number, highest first.
--   sortable=false  the header does not sort. The gear slots: an item level per
--                   slot is not an order anyone reads the list in.
--   sortValue(char) what the column sorts by, when it is not the stored field:
--                   what the cell SHOWS. nil sorts last, in both directions.
--   orderWords      { ascending, descending } for the header tooltip, when
--                   "lowest first" / "highest first" would read wrong.
--
-- Showing (#508 part 2):
--   defaultHidden=true  off until chosen in the Columns menu. Its key in
--                   sheetHiddenColumns then means SHOWN (SheetUI's ColumnOn):
--                   a key always reverses the column's default.

-- Fractional, so 61.78 sorts above 61.50: what the level tooltip shows.
local function LevelSortValue(char)
    local lvl = tonumber(char.level)
    if not lvl then return nil end
    return lvl + (tonumber(char.xpPercent) or 0) / 100
end

-- The live estimate the cell shows, not the stored snapshot. At the level cap
-- the cell is a dash - not a value, so nil.
local function RestedSortValue(char)
    if (tonumber(char.level) or 0) >= AltStable.API.LevelCap() then return nil end
    return (AltStable.ComputeLiveRestedPercent(char))
end

AltStable.Columns = {
    -- Frozen (col 1 = Name)
    { label="Name",  field="name",  width=140, align="LEFT", type="name", group="always", sortText=true },

    -- Always-visible identity. Sorted by the names their tooltips show: the
    -- stored tokens sort wrong ("Scourge" is Undead).
    { label="Class", field="class", width=22, align="CENTER", type="classIcon", group="always", sortText=true,
      sortValue=function(c) return AltStable.ClassDisplayName(c) end },
    { label="Race",  field="race",  width=22, align="CENTER", type="raceIcon",  group="always", sortText=true,
      sortValue=function(c) return AltStable.RaceDisplayName(c) end },
    -- Only while the realm groups are off (Options): the sheet adds it after
    -- Race then, since a realm header no longer says where anyone is. The
    -- ruleset, not the realm - Forever's realms are its rulesets to a player.
    { label="Ruleset", field="ruleset", width=50, align="CENTER", type="ruleset", group="always",
      sortText=true, sortValue=function(c) return AltStable.RulesetName(c) end },
    { label="Lvl",   field="level", width=35, align="RIGHT",  type="number",    group="always",
      sortValue=LevelSortValue },
    { label="iLvl",  field="ilvl",  width=45, align="RIGHT",  type="number",    group="always" },

    -- Gear slots — slotSlug drives icon resolution via AltStable.GetGearIconPath()
    -- at header-build time so Alliance/Horde icons update based on logged-in character.
    -- slotID matches the WoW inventory slot number for SetInventoryItem live tooltips.
    { label="Head",      field="gear_head",     slotSlug="head",      slotID=1,  width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Neck",      field="gear_neck",     slotSlug="neck",      slotID=2,  width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Shoulder",  field="gear_shoulder", slotSlug="shoulders", slotID=3,  width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Back",      field="gear_back",     slotSlug="back",      slotID=15, width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Chest",     field="gear_chest",    slotSlug="chest",     slotID=5,  width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Wrist",     field="gear_wrist",    slotSlug="wrists",    slotID=9,  width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Hands",     field="gear_hands",    slotSlug="hands",     slotID=10, width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Waist",     field="gear_waist",    slotSlug="waist",     slotID=6,  width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Legs",      field="gear_legs",     slotSlug="legs",      slotID=7,  width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Feet",      field="gear_feet",     slotSlug="feet",      slotID=8,  width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Ring 1",    field="gear_ring1",    slotSlug="ring1",     slotID=11, width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Ring 2",    field="gear_ring2",    slotSlug="ring2",     slotID=12, width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Trinket 1", field="gear_trinket1", slotSlug="trinket1",  slotID=13, width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Trinket 2", field="gear_trinket2", slotSlug="trinket2",  slotID=14, width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Main Hand", field="gear_mainhand", slotSlug="mainhand",  slotID=16, width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Off Hand",  field="gear_offhand",  slotSlug="offhand",   slotID=17, width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },
    { label="Ranged",    field="gear_ranged",   slotSlug="ranged",    slotID=18, width=32, align="RIGHT", type="gearSlot", group="gear", sortable=false, headerIconSize=20 },

    -- Spec (#506): the talent tree with the most points, from the Roster
    -- plugin's talents (synced there). Offered only while that plugin is
    -- loaded, since nothing else reads talents (`available`, SheetUI's
    -- EligibleColumns).
    { label="Spec",        field="talentSpec",  width=90,  align="LEFT",  type="spec",       group="always",
      sortText=true, available=function() return AltStable.TalentSpec ~= nil end,
      sortValue=function(c)
          local s = AltStable.TalentSpec and AltStable.TalentSpec(c.guid)
          return s and s.name or nil
      end },

    -- Best in slot (#16): how many slots wear an item Wowhead's Forever guide
    -- calls BiS, of the slots the character's list has one for (Bis.lua).
    -- Sorted by the share; no list, or below the set's level (#673), sorts
    -- with the blanks.
    { label="BiS",         field="bisCount",    width=45,  align="RIGHT", type="bisCount",   group="always",
      orderWords={ "fewest first", "most first" },
      sortValue=function(c)
          return AltStable.Bis and AltStable.Bis.SortValue(c) or nil
      end },

    -- Info (always visible — shown in name tooltip but kept as columns too)
    -- Its hover names the rank too (#515).
    { label="Guild",       field="guild",       width=110, align="LEFT",  type="guild",      group="always", sortText=true },
    -- Guild rank (#515), hidden until chosen: by guild, then the guild's own
    -- order of ranks (0 = the guild master).
    { label="Guild Rank",  field="guildRank",   width=80,  align="LEFT",  type="text",       group="always",
      sortText=true, defaultHidden=true,
      sortValue=function(c)
          if not c.guildRank then return nil end
          return (c.guild or "") .. "\031" .. string.format("%03d", tonumber(c.guildRankIndex) or 999)
      end },
    -- 80 (#534): at 70 the label had 58px beside the sort arrow's room and
    -- wrapped onto two lines whenever the columns sat at their own widths.
    { label="Rested XP",   field="restPercent", width=80,  align="RIGHT", type="restXP",     group="always",
      sortValue=RestedSortValue },
    -- World Buffs (#764): the picked ones held and the time left (WorldBuffs.lua).
    -- Hidden until chosen. As wide as the picked buffs one character can hold.
    { label="World Buffs", field="worldBuffs",  width=128, align="LEFT",  type="worldBuffs", group="always",
      defaultHidden=true, orderWords={ "least time first", "most time first" },
      widthOf=function() return AltStable.WorldBuffs.Width() end,
      sortValue=function(c) return AltStable.WorldBuffs.SortValue(c) end },
    { label="Gold",        field="money",       width=150, align="RIGHT", type="money",      group="always" },
    -- Bag space (#346): free / total in the bags that take anything. Sorted by
    -- the free slots, so the fullest bags come first or last.
    { label="Bags",        field="bags_free",   width=55,  align="RIGHT", type="bags",       group="always" },
    -- Mail (#617): how many mails hold items or gold, at the character's last
    -- mailbox visit (Core's ScanMail), coloured as the login alert warns.
    -- Hidden until chosen. None sorts with the blanks.
    { label="Mail",        field="mail_count",  width=40,  align="RIGHT", type="mail",       group="always",
      defaultHidden=true, orderWords={ "fewest first", "most first" },
      sortValue=function(c, now) return AltStable.MailSortValue and AltStable.MailSortValue(c, now) or nil end },
    -- Flight Paths (#601): the flight points known, of those the faction can
    -- use, read at a flight master (Core's ReadTaxiMap). Hidden until chosen.
    -- A dash before the first flight master sorts with the blanks.
    { label="Flight Paths", field="taxi",   width=60,  align="RIGHT", type="taxi",       group="always",
      defaultHidden=true, orderWords={ "fewest first", "most first" },
      sortValue=function(c) return AltStable.TaxiSortValue and AltStable.TaxiSortValue(c) or nil end },
    -- Durability (#508): the lowest worn item, red below 25 %, orange below
    -- 50 %. Unknown (nothing read yet) sorts last.
    { label="Durability",  field="durMin",      width=70,  align="RIGHT", type="durability", group="always",
      orderWords={ "most worn first", "least worn first" } },
    -- Hearthstone (#371): the inn the character is bound to, as the client
    -- names it (GetBindLocation, in the client's language).
    { label="Hearthstone", field="bind",        width=130, align="LEFT",  type="text",       group="always",
      sortText=true },
    -- Location (#395): where the character was last played, "Subzone, Zone",
    -- in the client's language. Hidden until chosen.
    { label="Location",    field="zone",        width=150, align="LEFT",  type="location",   group="always",
      sortText=true, defaultHidden=true,
      sortValue=function(c) return AltStable.LocationText and AltStable.LocationText(c) or nil end },
    { label="Last Online", field="lastUpdate",  width=85,  align="RIGHT", type="lastOnline", group="always",
      orderWords={ "oldest first", "most recent first" },
      -- What it shows: online counts as now, a logoff seen this session as then.
      sortValue=function(c) return AltStable.LastOnline and AltStable.LastOnline(c) or c.lastUpdate end },
    -- Time played (#378): live for the character being played (Played.lua).
    -- Unknown until the character's first reading, and sorted last.
    { label="Played",      field="played",      width=70,  align="RIGHT", type="played",     group="always",
      orderWords={ "least first", "most first" },
      sortValue=function(c) return AltStable.PlayedNow and (AltStable.PlayedNow(c)) or nil end },

    -- Professions
    prof("Alchemy",       "prof_Alchemy",        "profmax_Alchemy",        "Interface\\Icons\\Trade_Alchemy"),
    prof("Blacksmithing", "prof_Blacksmithing",  "profmax_Blacksmithing",  "Interface\\Icons\\Trade_BlackSmithing"),
    prof("Enchanting",    "prof_Enchanting",     "profmax_Enchanting",     "Interface\\Icons\\Trade_Engraving"),
    prof("Engineering",   "prof_Engineering",    "profmax_Engineering",    "Interface\\Icons\\Trade_Engineering"),
    prof("Leatherworking","prof_Leatherworking", "profmax_Leatherworking", "Interface\\Icons\\Trade_LeatherWorking"),
    prof("Tailoring",     "prof_Tailoring",      "profmax_Tailoring",      "Interface\\Icons\\Trade_Tailoring"),
    prof("Herbalism",     "prof_Herbalism",      "profmax_Herbalism",      "Interface\\Icons\\Trade_Herbalism"),
    prof("Mining",        "prof_Mining",         "profmax_Mining",         "Interface\\Icons\\Trade_Mining"),
    prof("Skinning",      "prof_Skinning",       "profmax_Skinning",       "Interface\\Icons\\INV_Misc_Pelt_Wolf_01"),
    prof("Cooking",       "cooking",             "cookingMax",             "Interface\\Icons\\INV_Misc_Food_15"),
    prof("Fishing",       "fishing",             "fishingMax",             "Interface\\Icons\\Trade_Fishing"),
    prof("First Aid",     "firstAid",            "firstAidMax",            "Interface\\Icons\\Spell_Holy_SealOfSacrifice"),
    prof("Riding",        "riding",              "ridingMax",              "Interface\\Icons\\Ability_Mount_RidingHorse"),
    -- Lockpicking and Comprehension (#565): offered only once a character the
    -- grid lists has recorded one (`whenRecorded`, SheetUI's EligibleColumns),
    -- since Lockpicking is a rogue's alone. Their headers are the skills' own
    -- icons (SkillLine SpellIconFileID, 70938).
    prof("Lockpicking",   "lockpicking",         "lockpickingMax",         136058, true),
    prof("Comprehension", "comprehension",       "comprehensionMax",       135933, true),
    -- Merchant's Favor (#270), beside the professions it buys recipes for. Its
    -- header is the currency's own icon (iconFileID, measured on 70938).
    { label="Merchant's Favor", field="favor", width=38, align="RIGHT", type="favor",
      profIcon=135725, group="prof", headerIconSize=20 },

    -- Reputations: appended below from AltStable.REPUTATIONS
}

for _, r in ipairs(AltStable.REPUTATIONS) do
    AltStable.Columns[#AltStable.Columns + 1] = rep(r)
end

function AltStable.GetTotalColumnWidth()
    local total = 20
    for _, col in ipairs(AltStable.Columns) do
        total = total + col.width
    end
    return total
end