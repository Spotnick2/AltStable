----------------------------------------------------------------------------
-- /fp as reals - the hidden daily flags of the Tarnished Undermine Real (#771)
--
-- Each boss's Real sets a hidden quest flag on the character, cleared by the
-- daily reset. The flags below are AllTheThings' list (MIT; its 2026-12-18
-- data): 79 bosses one by one, and Shaper's four crystal bosses as a group.
-- Passive: nothing to do but play. To confirm on this client:
--   * the flag comes with looting the Real, not with the kill (wait two
--     seconds before looting a boss, or that kill has no verdict);
--   * it reads inside a dungeon, in and out of combat;
--   * when it clears, against C_DateAndTime.GetSecondsUntilDailyReset;
--   * which crystal boss has which of 100486-100489.
-- The whole completed-quest list is compared each time, so a flag missing
-- from the table shows up too. Saved in AltStableProbeDB.reals.
----------------------------------------------------------------------------

local _, NS = ...
local Probe = NS.Probe

local REAL = 3469               -- the currency
local WATCH_BEFORE, WATCH_AFTER, WATCH_EVERY = 120, 600, 15     -- around the reset, seconds

local FLAGS = {
    [83937] = "Emperor Dagran Thaurissan",
    [83938] = "Magmus",
    [83939] = "Ambassador Flamelash",
    [83940] = "Lord Incendius",
    [83941] = "Phalanx",
    [83942] = "Golem Lord Argelmach",
    [83943] = "General Angerforge",
    [83944] = "Hurley Blackbreath",
    [83945] = "Bael'Gar",
    [83946] = "Fineous Darkvire",
    [83947] = "Highlord Omokk",
    [83948] = "Shadow Hunter Vosh'gajin",
    [83949] = "War Master Voone",
    [83950] = "Mother Smolderweb",
    [83951] = "Urok Doomhowl",
    [83952] = "Gizrul the Slavener",
    [83953] = "Halycon",
    [83954] = "Overlord Wyrmthalak",
    [83955] = "Pyroguard Emberseer",
    [83956] = "Warchief Rend Blackhand",
    [83957] = "The Beast",
    [83958] = "General Drakkisath",
    [83959] = "Pusillin",
    [83960] = "Lethtendris",
    [83961] = "Hydrospawn",
    [83962] = "Zevrim Thornhoof",
    [83963] = "Alzzin the Wildshaper",
    [83964] = "King Gordok",
    [83965] = "Tendris Warpwood",
    [83966] = "Magister Kalendris",
    [83968] = "Illyanna Ravenoak",
    [83969] = "Immol'thar",
    [83970] = "Prince Tortheldrin",
    [83971] = "Kirtonos the Herald",
    [83972] = "Jandice Barov",
    [83973] = "Rattlegore",
    [83974] = "Marduk Blackpool",
    [83975] = "Vectus",
    [83976] = "Ras Frostwhisper",
    [83977] = "Instructor Malicia",
    [83978] = "Doctor Theolen Krastinov",
    [83979] = "Lorekeeper Polkelt",
    [83980] = "The Ravenian",
    [83981] = "Lord Alexei Barov",
    [83982] = "Lady Illucia Barov",
    [83983] = "Darkmaster Gandling",
    [83984] = "Ezra Grimm",
    [83985] = "The Unforgiven",
    [83986] = "Postmaster Malown",
    [83987] = "Timmy the Cruel",
    [83988] = "Malor the Zealous",
    [83990] = "Cannon Master Willey",
    [83991] = "Archivist Galford",
    [83992] = "Balnazzar",
    [83993] = "Magistrate Barthilas",
    [83994] = "Nerub'enkan",
    [83995] = "Maleki the Pallid",
    [83996] = "Baroness Anastari",
    [83997] = "Ramstein the Gorger",
    [83998] = "Baron Rivendare",
    [96185] = "Atal'alarion",
    [96186] = "Jammal'an the Prophet",
    [96187] = "Dreamscythe",
    [96188] = "Morphaz",
    [96189] = "Shade of Eranikus",
    [96190] = "Avatar of Hakkar",
    [96191] = "Bonesnout the Unbroken",
    [96192] = "Impaan the Imprisoner",
    [96193] = "Withermaw",
    [96194] = "Blackmaw Behemoth",
    [96195] = "Elder Shaman Bloodmane",
    [96196] = "Unbound Spirit",
    [96197] = "Varrox Bleakhoof",
    [96198] = "Titanosaur",
    [96199] = "Tor'Rel",
    [96200] = "Venomridge",
    [96201] = "Thunderhoof",
    [96202] = "Direhorn Matriarch",
    [96203] = "Nanaya",
    [100486] = "a crystal boss",
    [100487] = "a crystal boss",
    [100488] = "a crystal boss",
    [100489] = "a crystal boss",
}

local function Out(s) Probe:Say("[reals] " .. tostring(s)) end

local function DB()
    AltStableProbeDB.reals = AltStableProbeDB.reals or {}
    AltStableProbeDB.reals.chars = AltStableProbeDB.reals.chars or {}
    return AltStableProbeDB.reals
end

local function Name(id) return id .. " " .. (FLAGS[id] or "UNKNOWN") end

local function Names(ids)
    table.sort(ids)
    local out = {}
    for i, id in ipairs(ids) do out[i] = Name(id) end
    return table.concat(out, ", ")
end

-- The character's completed quests as a set, or nil and why. A secret or odd
-- answer is a failed read, never an empty list.
local function Completed()
    local ok, set = pcall(function()
        local list = C_QuestLog.GetAllCompletedQuestIDs()
        assert(type(list) == "table", "not a table")
        local s = {}
        for _, id in ipairs(list) do s[id + 0] = true end
        return s
    end)
    if ok then return set end
    return nil, tostring(set)
end

local function UntilReset()
    local ok, left = pcall(function() return C_DateAndTime.GetSecondsUntilDailyReset() + 0 end)
    return ok and left or nil
end

local function Where()
    local inside, kind = IsInInstance()
    return (inside and tostring(kind) or "outside") .. (InCombatLockdown() and ", combat" or "")
end

local last                      -- the set of the last good read

-- Reads, says what changed since the last good read, and keeps the character's
-- flags for its next login. Returns the IDs added and removed.
local function Read(why)
    local set, err = Completed()
    if not set then Out(("%s (%s): READ FAILED: %s"):format(why, Where(), err)); return end
    local added, removed = {}, {}
    if last then
        for id in pairs(set) do if not last[id] then added[#added + 1] = id end end
        for id in pairs(last) do if not set[id] then removed[#removed + 1] = id end end
        local s = ""
        if #added > 0 then s = s .. " SET " .. Names(added) end
        if #removed > 0 then s = s .. " CLEARED " .. Names(removed) end
        Out(("%s (%s):%s"):format(why, Where(), s ~= "" and s or " no difference"))
    end
    last = set
    local mine, left = {}, UntilReset()
    for id in pairs(FLAGS) do if set[id] then mine[#mine + 1] = id end end
    table.sort(mine)
    DB().chars[UnitGUID("player")] = { at = GetServerTime(), reset = left and GetServerTime() + left, flags = mine }
    return added, removed
end

-- The first read of a session, against what this character had at its last one.
local function Login()
    local before = DB().chars[UnitGUID("player")]
    last = nil
    Read("login")
    if not last then return end
    local held = {}
    for id in pairs(FLAGS) do if last[id] then held[#held + 1] = id end end
    Out(("login: level %s, %s s to the reset, %d flags set%s"):format(Probe.Show(UnitLevel("player")),
        Probe.Show(UntilReset()), #held, #held > 0 and ": " .. Names(held) or ""))
    if not before then return end
    local kept, cleared = {}, {}
    for _, id in ipairs(before.flags) do
        local t = last[id] and kept or cleared
        t[#t + 1] = id
    end
    Out(("login: since the last read here the reset has %s; %d flags kept, %d cleared%s"):format(
        not before.reset and "unknown" or GetServerTime() >= before.reset and "PASSED" or "NOT passed",
        #kept, #cleared, #kept > 0 and "; kept: " .. Names(kept) or ""))
end

local function ReadLater(why, ...)
    for _, delay in ipairs({ ... }) do
        C_Timer.After(delay, function() Read(("%s +%s s"):format(why, delay)) end)
    end
end

-- Only the Real flags of a list: another daily quest expires at the reset too.
local function RealsOf(ids)
    local out = {}
    for _, id in ipairs(ids or {}) do if FLAGS[id] then out[#out + 1] = id end end
    return out
end

-- Around the reset, two things timed on their own, in the same poll or not:
-- the Real flags clearing, and the countdown rolling over. Asked every 15 s,
-- silent the rest of the day.
local deadline, rolledFor
local function Watch()
    local left = UntilReset()
    if not left then return end
    local now = GetServerTime()
    if not deadline or now > deadline + WATCH_AFTER then deadline = now + left end
    if now < deadline - WATCH_BEFORE then return end
    local _, removed = Read("reset watch")
    local cleared = RealsOf(removed)
    if #cleared > 0 then
        Out(("reset watch: %d Real flags cleared, seen %d s after the deadline"):format(#cleared, now - deadline))
    end
    if rolledFor ~= deadline and left > 43200 then
        rolledFor = deadline
        Out(("reset watch: the countdown rolled over to %d s, seen %d s after the deadline"):format(left, now - deadline))
    end
end

-- Kill or loot? Only a read made after the kill (GAP seconds, the flag's own
-- delay) and before the Real can tell, so each Real gets a verdict from the
-- reads before it, or none. Two bosses open at once: no verdict either, and no
-- boss for the flag.
local GAP = 1
local kills = {}                -- the bosses down whose Real hasn't come
local function PreLoot(why)
    local at = GetTime()
    if not Read(why) then return end
    for _, k in ipairs(kills) do
        if at - k.at >= GAP then
            k.before = 0
            for id in pairs(FLAGS) do if last[id] and not k.had[id] then k.before = k.before + 1 end end
        end
    end
end

local function Killed(id, name)
    local k = { name = Probe.Show(id) .. " " .. Probe.Show(name, true), at = GetTime(), had = {} }
    for flag in pairs(last or {}) do k.had[flag] = true end
    if not last then k.had = nil else kills[#kills + 1] = k end
    Out("KILLED " .. k.name)
    Read("at the kill")
    for _, delay in ipairs({ 1, 2, 5 }) do
        C_Timer.After(delay, function()
            for _, open in ipairs(kills) do
                if open == k then PreLoot(("killed, not looted +%s s: %s"):format(delay, k.name)) end
            end
        end)
    end
end

local lastReal
local function Looted(change, total)
    local verdict
    local k = kills[1]
    if #kills == 0 then verdict = "no kill seen"
    elseif #kills > 1 or (lastReal and GetTime() - lastReal < 5) then
        verdict = ("INCONCLUSIVE, %d bosses open or two Reals together: this flag's boss isn't sure"):format(#kills)
    elseif not k.before then verdict = ("INCONCLUSIVE, no read between the kill and the loot (%.1f s)"):format(GetTime() - k.at)
    elseif k.before == 0 then verdict = "no flag before the loot: a flag below is SET BY THE LOOT"
    else verdict = "a flag was there before the loot: SET BY THE KILL" end
    Out(("REAL %s, now %s; %s; %s"):format(Probe.Show(change), Probe.Show(total), k and k.name or "?", verdict))
    kills, lastReal = {}, GetTime()
    ReadLater("Real looted", 0.5, 2, 5)
end

local f = CreateFrame("Frame")
Probe:RegisterEvents(f, { "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "ENCOUNTER_END", "LOOT_READY",
                          "CURRENCY_DISPLAY_UPDATE" })
f:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        C_Timer.After(3, function() Login(); C_Timer.NewTicker(WATCH_EVERY, Watch) end)
    elseif event == "PLAYER_ENTERING_WORLD" then
        kills = {}
        if last then ReadLater("zoning", 3) end
    elseif event == "ENCOUNTER_END" then
        local id, name, _, _, success = ...
        if success == 1 then Killed(id, name) end
    elseif event == "LOOT_READY" then
        -- The window opens before anything is taken, auto loot included.
        if #kills > 0 then PreLoot("loot window open, nothing taken") end
    else
        local id, total, change = ...
        if id == REAL then Looted(change, total) end
    end
end)

Probe:Command("reals", function()
    Read("asked")
    if not last then return end
    local set, n = {}, 0
    for id in pairs(FLAGS) do
        n = n + 1
        if last[id] then set[#set + 1] = id end
    end
    Out(("%d of %d flags set%s"):format(#set, n, #set > 0 and ": " .. Names(set) or ""))
end, "the daily Real flags this character has now")

NS.Reals = { FLAGS = FLAGS, Read = Read, Login = Login, Watch = Watch }
