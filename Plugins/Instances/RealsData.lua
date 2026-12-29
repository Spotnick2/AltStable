------------------------------------------------------------
-- RealsData.lua - which dungeon bosses pay Tarnished Undermine Reals (#771)
--
-- One row per dungeon or wing, 83 bosses, 91 Reals a day. Kept by hand.
--   enc     the client's encounter ID (DungeonEncounter, 1.60.1.71619)
--   reals   how many the boss pays, once per character and day
--   flag    the hidden quest that says it has today: set when the Real is
--           looted, cleared by the daily reset
--   group   flags of the row whose boss isn't known yet: Shaper's Terrace's
--           four crystal bosses, one Real and one flag each
--   level   the level the game lets a character in at (Wowhead's Forever guide,
--           wowhead.com/forever/guide/dungeons-overview-locations-details, 2026-11-26)
--   finder  that level isn't known: the group finder's suggested one instead
--           (GroupFinderActivity.MinLevel, 71619), below which entry is unsure
--   uiMap, x, y  the entrance, in percent of the zone's map: QuestieDB's; a
--           wing with a door of its own has that door. Blackrock's three are
--           inside the mountain, so theirs is the way into it
--   way     what the map can't show, for its tooltip
--   key     also the row's art: Media/Dungeons/scene-dungeon-<key>.tga
-- The flags are AllTheThings' (MIT, github.com/ATTWoWAddon/AllTheThings),
-- cross-checked with the client's tables: docs/forever-api-notes.md.
------------------------------------------------------------

local SI = AltStable and AltStable.RaidsPlugin
if not SI then return end

SI.RealsData = {
    { key = "ubrs", level = 48, name = "Upper Blackrock Spire", map = 229, continent = "Eastern Kingdoms", zone = "Searing Gorge",
      uiMap = 1427, x = 34.8, y = 85.3,
      way = "Enter Blackrock Mountain here and go up. Lower and Upper Blackrock Spire share an entrance.", bosses = {
        { enc = 3062, name = "Pyroguard Emberseer", reals = 1, flag = 83955 },
        { enc = 3063, name = "Warchief Rend Blackhand", reals = 1, flag = 83956 },
        { enc = 3068, name = "The Beast", reals = 1, flag = 83957 },
        { enc = 3069, name = "General Drakkisath", reals = 3, flag = 83958 },
    } },
    { key = "lbrs", level = 48, name = "Lower Blackrock Spire", map = 229, continent = "Eastern Kingdoms", zone = "Searing Gorge",
      uiMap = 1427, x = 34.8, y = 85.3,
      way = "Enter Blackrock Mountain here and go up. Lower and Upper Blackrock Spire share an entrance.", bosses = {
        { enc = 267, name = "Highlord Omokk", reals = 1, flag = 83947 },
        { enc = 268, name = "Shadow Hunter Vosh'gajin", reals = 1, flag = 83948 },
        { enc = 269, name = "War Master Voone", reals = 1, flag = 83949 },
        { enc = 270, name = "Mother Smolderweb", reals = 1, flag = 83950 },
        { enc = 271, name = "Urok Doomhowl", reals = 1, flag = 83951 },
        { enc = 274, name = "Halycon", reals = 1, flag = 83953 },
        { enc = 273, name = "Gizrul the Slavener", reals = 1, flag = 83952 },
        { enc = 275, name = "Overlord Wyrmthalak", reals = 3, flag = 83954 },
    } },
    { key = "brd", level = 48, name = "Blackrock Depths", map = 230, continent = "Eastern Kingdoms", zone = "Searing Gorge",
      uiMap = 1427, x = 34.8, y = 85.3,
      way = "Enter Blackrock Mountain here and go down to the bottom.", bosses = {
        { enc = 235, name = "Bael'Gar", reals = 1, flag = 83945 },
        { enc = 232, name = "Lord Incendius", reals = 1, flag = 83940 },
        { enc = 234, name = "Fineous Darkvire", reals = 1, flag = 83946 },
        { enc = 236, name = "General Angerforge", reals = 1, flag = 83943 },
        { enc = 237, name = "Golem Lord Argelmach", reals = 1, flag = 83942 },
        { enc = 238, name = "Hurley Blackbreath", reals = 1, flag = 83944 },
        { enc = 239, name = "Phalanx", reals = 1, flag = 83941 },
        { enc = 242, name = "Ambassador Flamelash", reals = 1, flag = 83939 },
        { enc = 244, name = "Magmus", reals = 1, flag = 83938 },
        { enc = 2790, name = "Emperor Dagran Thaurissan", reals = 2, flag = 83937 },
    } },
    { key = "scholo", level = 48, name = "Scholomance", map = 289, continent = "Eastern Kingdoms", zone = "Western Plaguelands",
      uiMap = 1422, x = 69.7, y = 73.2, bosses = {
        { enc = 2805, name = "Kirtonos", reals = 1, flag = 83971 },
        { enc = 2804, name = "Jandice Barov", reals = 1, flag = 83972 },
        { enc = 2811, name = "Rattlegore", reals = 1, flag = 83973 },
        { enc = 2809, name = "Marduk Blackpool", reals = 1, flag = 83974 },
        { enc = 2813, name = "Vectus", reals = 1, flag = 83975 },
        { enc = 2810, name = "Ras Frostwhisper", reals = 1, flag = 83976 },
        { enc = 2803, name = "Instructor Malicia", reals = 1, flag = 83977 },
        { enc = 2802, name = "Doctor Theolen Krastinov", reals = 1, flag = 83978 },
        { enc = 2808, name = "Lorekeeper Polkelt", reals = 1, flag = 83979 },
        { enc = 2812, name = "The Ravenian", reals = 1, flag = 83980 },
        { enc = 2807, name = "Lord Alexei Barov", reals = 1, flag = 83981 },
        { enc = 2806, name = "Lady Illucia Barov", reals = 1, flag = 83982 },
        { enc = 2801, name = "Darkmaster Gandling", reals = 1, flag = 83983 },
    } },
    { key = "strat-living", level = 48, name = "Stratholme (Living)", map = 329, continent = "Eastern Kingdoms", zone = "Eastern Plaguelands",
      uiMap = 1423, x = 26.5, y = 10.4,
      way = "Use the main gate of Stratholme.", bosses = {
        { enc = 2797, name = "Ezra Grimm", reals = 1, flag = 83984 },
        { enc = 472, name = "The Unforgiven", reals = 1, flag = 83985 },
        { enc = 2798, name = "Postmaster Malown", reals = 1, flag = 83986 },
        { enc = 474, name = "Timmy the Cruel", reals = 1, flag = 83987 },
        { enc = 476, name = "Malor the Zealous", reals = 1, flag = 83988 },
        { enc = 475, name = "Cannon Master Willey", reals = 1, flag = 83990 },
        { enc = 477, name = "Archivist Galford", reals = 1, flag = 83991 },
        { enc = 478, name = "Balnazzar", reals = 1, flag = 83992 },
    } },
    { key = "strat-undead", level = 48, name = "Stratholme (Undead)", map = 329, continent = "Eastern Kingdoms", zone = "Eastern Plaguelands",
      uiMap = 1423, x = 41.5, y = 17.7,
      way = "Use the service gate, east of the main gate.", bosses = {
        { enc = 480, name = "Nerub'enkan", reals = 1, flag = 83994 },
        { enc = 479, name = "Baroness Anastari", reals = 1, flag = 83996 },
        { enc = 481, name = "Maleki the Pallid", reals = 1, flag = 83995 },
        { enc = 482, name = "Magistrate Barthilas", reals = 1, flag = 83993 },
        { enc = 483, name = "Ramstein the Gorger", reals = 1, flag = 83997 },
        { enc = 484, name = "Baron Rivendare", reals = 2, flag = 83998 },
    } },
    { key = "dme", level = 48, name = "Dire Maul (East)", map = 429, continent = "Kalimdor", zone = "Feralas",
      uiMap = 1444, x = 64.8, y = 30.0,
      way = "Use the eastern entrance to Dire Maul.", bosses = {
        { enc = 2792, name = "Pusillin", reals = 1, flag = 83959 },
        { enc = 343, name = "Zevrim Thornhoof", reals = 1, flag = 83962 },
        { enc = 344, name = "Hydrospawn", reals = 1, flag = 83961 },
        { enc = 345, name = "Lethtendris", reals = 1, flag = 83960 },
        { enc = 346, name = "Alzzin the Wildshaper", reals = 1, flag = 83963 },
    } },
    { key = "dmw", level = 48, name = "Dire Maul (West)", map = 429, continent = "Kalimdor", zone = "Feralas",
      uiMap = 1444, x = 60.3, y = 30.1,
      way = "Use the western entrance to Dire Maul.", bosses = {
        { enc = 350, name = "Tendris Warpwood", reals = 1, flag = 83965 },
        { enc = 347, name = "Illyanna Ravenoak", reals = 1, flag = 83968 },
        { enc = 348, name = "Magister Kalendris", reals = 1, flag = 83966 },
        { enc = 349, name = "Immol'thar", reals = 1, flag = 83969 },
        { enc = 361, name = "Prince Tortheldrin", reals = 1, flag = 83970 },
    } },
    { key = "dmn", level = 48, name = "Dire Maul (North)", map = 429, continent = "Kalimdor", zone = "Feralas",
      uiMap = 1444, x = 62.7, y = 24.9,
      way = "Use the northern entrance to Dire Maul.", bosses = {
        { enc = 368, name = "King Gordok", reals = 3, flag = 83964 },
    } },
    { key = "sunken-temple", level = 45, name = "Sunken Temple", map = 109, continent = "Eastern Kingdoms", zone = "Swamp of Sorrows",
      uiMap = 1435, x = 69.9, y = 53.5, bosses = {
        { enc = 3582, name = "Atal'alarion", reals = 1, flag = 96185 },
        { enc = 3589, name = "Jammal'an the Prophet", reals = 1, flag = 96186 },
        { enc = 3588, name = "Dreamscythe and Weaver", reals = 1, flag = 96187 },
        { enc = 3586, name = "Morphaz and Hazzas", reals = 1, flag = 96188 },
        { enc = 3583, name = "Avatar of Hakkar", reals = 1, flag = 96190 },
        { enc = 3584, name = "Shade of Eranikus", reals = 1, flag = 96189 },
    } },
    { key = "blackmaw", finder = 55, name = "Blackmaw Hold", map = 2974, continent = "Kalimdor", zone = "Azshara",
      uiMap = 1447, x = 39, y = 33, bosses = {
        { enc = 3315, name = "Withermaw", reals = 1, flag = 96193 },
        { enc = 3316, name = "Impaan the Imprisoner", reals = 1, flag = 96192 },
        { enc = 3322, name = "Bonesnout the Unbroken", reals = 1, flag = 96191 },
        { enc = 3323, name = "Blackmaw Behemoth", reals = 1, flag = 96194 },
        { enc = 3327, name = "Elder Shaman Bloodmane", reals = 1, flag = 96195 },
        { enc = 3334, name = "Varrox Bleakhoof", reals = 1, flag = 96197 },
        { enc = 3336, name = "Unbound Spirit", reals = 1, flag = 96196 },
    } },
    { key = "shapers", finder = 58, name = "Shaper's Terrace", map = 3001, continent = "Kalimdor", zone = "Un'Goro Crater",
      uiMap = 1449, x = 48, y = 6, group = { 100486, 100487, 100488, 100489 }, bosses = {
        { enc = 3503, name = "Cinder", reals = 1 },
        { enc = 3597, name = "Snowtalon", reals = 1 },
        { enc = 3505, name = "Bolt", reals = 1 },
        { enc = 3600, name = "Vitrix", reals = 1 },
        { enc = 3498, name = "Titanosaur", reals = 1, flag = 96198 },
        { enc = 3499, name = "Izha'Rel and Tor'Rel", reals = 1, flag = 96199 },
        { enc = 3501, name = "Venomridge", reals = 1, flag = 96200 },
        { enc = 3500, name = "Thunderhoof", reals = 1, flag = 96201 },
        { enc = 3507, name = "Direhorn Matriarch", reals = 1, flag = 96202 },
        { enc = 3502, name = "Nanaya", reals = 1, flag = 96203 },
    } },
}
