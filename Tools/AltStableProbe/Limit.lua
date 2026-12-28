----------------------------------------------------------------------------
-- /fp steps as limit - the hourly dungeon limit (#502)
--
-- The game refuses a dungeon with "You have entered too many instances
-- recently." and no API gives the count. Blizzard's hotfix of 2026-11-20 is
-- quoted as "each dungeon a maximum of 5 times per hour (was 10)". One session
-- measures the rule:
--   * what counts: every entry, or every new copy (two re-entries of copy 2);
--   * per dungeon or all together (dungeon B, right after the refusal);
--   * per account or per character (an alt, dungeon A, right after);
--   * whether the hour runs from entering or from leaving (copy 1 is held 6
--     minutes, so the two times are apart), and whether places come back one
--     by one (a second entry right after the first that works).
-- The plan and its reasons were argued with Codex; the issue has them.
--
-- An attempt ends as "entered" (a copy ID never seen before in that dungeon,
-- read from one of the player's casts: Cast-type-server-map-COPY-spell-n) or
-- "refused" (the client's own string read, or the owner says so). Anything
-- else is "inconclusive" and proves nothing. An attempt made too late to tell
-- two rules apart is inconclusive as well.
--
-- /fp steps as limitbase is for the OTHER account, to settle the limit itself
-- (5 copies and 7 entries fit two rules): new copies with no re-entry, until refused.
--
-- Listens only while a procedure runs. Results: AltStableProbeDB.limit, kept
-- across the change of character. A character is a number there (its GUID is
-- kept beside, to know it again). Only the refusal and reset messages are kept
-- from chat, never another line.
----------------------------------------------------------------------------

local ADDON, NS = ...
local Probe = NS.Probe

local HOUR, MARGIN = 3600, 30      -- MARGIN: loading screens, between their clock and ours
local STAY1, STAY2 = 360, 180      -- copy 1, and copy 2's first visit
local MAX_COPIES = 12
local RESET_HOW = "right-click your portrait, Reset all instances"

local L = {}
NS.Limit = L

------------------------------------------------------------
-- What the log says: functions of the state alone, for the tests
------------------------------------------------------------
-- st.visits   { who, map, name, at, left, copy, fresh }, oldest first
-- st.resets, st.resetFails, st.refusals   times
-- st.attempts[label] = { at, visits and refusals (how many before it), who, map (or notMap), notWho, answer }

function L.New(who)
    return { main = who, visits = {}, resets = {}, resetFails = {}, refusals = {}, attempts = {}, secret = 0 }
end

-- A cast's copy ID, on the visit it was made in; fresh when no earlier visit
-- to that dungeon had it.
function L.SetCopy(st, visit, copy)
    if visit.copy then
        if visit.copy ~= copy then visit.changed = true end
        return
    end
    visit.copy, visit.fresh = copy, true
    for _, v in ipairs(st.visits) do
        if v ~= visit and v.map == visit.map and v.copy == copy then visit.fresh = false end
    end
end

-- Main's visits to dungeon A up to the first refusal, and the refusal's time.
local function FirstRun(st)
    local stop = st.attempts.fill and st.attempts.fill.refusedAt or st.refusals[1]
    local out = {}
    for _, v in ipairs(st.visits) do
        if v.who == st.main and v.map == st.map and (not stop or v.at < stop) then out[#out + 1] = v end
    end
    return out, stop
end

function L.Count(st)
    local copies, entries, unread = 0, 0, 0
    for _, v in ipairs((FirstRun(st))) do
        entries = entries + 1
        if v.fresh then copies = copies + 1 end
        if not v.copy or v.changed then unread = unread + 1 end
    end
    return copies, entries, unread
end

-- What counts, and the limit: "copies", "entries", "ambiguous" or "void".
-- `plain`: the other account's run, with no re-entry to tell apart.
function L.Unit(st, plain)
    local copies, entries, unread = L.Count(st)
    local run, stop = FirstRun(st)
    local said = copies .. " copies, " .. entries .. " entries, " .. #st.resets .. " resets"
    if not stop then return "void", "never refused: " .. said end
    if unread > 0 then return "void", unread .. " visits with no copy ID: " .. said end
    for i, v in ipairs(run) do
        local again = not plain and (i == 3 or i == 4)
        if v.fresh == again or (again and v.copy ~= run[2].copy) then
            return "void", "visit " .. i .. (again and " wasn't copy 2 again: " or " was an old copy: ") .. said
        end
    end
    if plain then return "copies", "refused after " .. said, copies end
    if copies == 5 and entries == 7 then return "copies", "refused after " .. said, 5 end
    if copies == 3 and entries == 5 then return "entries", "refused after " .. said, 5 end
    return "ambiguous", "refused after " .. said
end

-- An attempt's outcome and when: "entered", "refused", or nil while neither.
function L.Outcome(st, label)
    local a = st.attempts[label]
    if not a then return nil end
    if a.answer then return a.answer, a.answeredAt end
    -- By number, not by time: the refusal that ended the step before can share
    -- this one's first second.
    local refused = st.refusals[(a.refusals or 0) + 1]
    -- Visits by number too: an instant cast ends a step in its visit's own second.
    for i = (a.visits or 0) + 1, #st.visits do
        local v = st.visits[i]
        if v.fresh and not v.changed
           and (a.notWho and v.who ~= a.notWho or a.who == v.who)
           and (a.notMap and v.map ~= a.notMap or a.map == v.map) then
            -- Whichever came first: a later attempt's refusal isn't this one's.
            if not refused or v.at <= refused then return "entered", v.at end
            break
        end
    end
    if refused then return "refused", refused end
end

-- The moments that decide: copy 1's entry and exit, copy 2's entry and first exit.
function L.Times(st)
    local run = FirstRun(st)
    local one, two = run[1], run[2]
    return { in1 = one and one.at, out1 = one and one.left, in2 = two and two.at, out2 = two and two.left }
end

-- An outcome that came in time to mean something, else nil and why.
local function InTime(st, label, before, from)
    local what, at = L.Outcome(st, label)
    if not what or what == "inconclusive" then return nil, "inconclusive" end
    if from and at < from then return nil, what .. ", but too early to tell" end
    if not before or at >= before - MARGIN then return nil, what .. ", but too late to tell" end
    return what, what
end

-- The limit this session can't prove. An answer that leans on it says so: each
-- one was once given flatly, and a limit of 3 or 7 made it wrong (Codex, #768).
local LIMIT = 5
local IF_LIMIT = ", if the limit is " .. LIMIT

-- Whether an attempt was refused with fewer visits since the first refusal than
-- a new hour's places: then the limit had not reset in between.
local function StillFull(st, label)
    local what, at = L.Outcome(st, label)
    if what ~= "refused" then return false end
    local _, stop = FirstRun(st)
    local since = 0
    for _, v in ipairs(st.visits) do
        if stop and v.at >= stop and v.at <= at then since = since + 1 end
    end
    return stop ~= nil and since < LIMIT
end

-- Every answer, as { question, answer, why }.
function L.Verdict(st)
    local t, out = L.Times(st), {}
    local function Add(q, a, why) out[#out + 1] = { q, a, why } end
    local unit, why = L.Unit(st)
    -- 5 copies and 7 entries also fit a limit of 7 entries: only the plain
    -- count (limitbase) settles the limit itself.
    if unit == "copies" or unit == "entries" then unit = unit .. IF_LIMIT end
    Add("what counts", unit, why)
    local full = t.in1 and t.in1 + HOUR
    -- Being let in there proves something only if A stayed full meanwhile. A
    -- window that reset in between would have let the timed tries at A in too,
    -- so one of those refused says there was no reset, if the limit is 5.
    local stayedFull = false
    for _, label in ipairs({ "retry1", "retry1b", "retry2", "retry2b" }) do
        if StillFull(st, label) then stayedFull = true end
    end
    local function Compared(label)
        local what, note = InTime(st, label, full)
        if what == "entered" and not stayedFull then
            return nil, "entered, but the limit may have reset before it"
        end
        return what, note
    end
    local b, bWhy = Compared("other")
    Add("scope", b == "entered" and "per dungeon" .. IF_LIMIT or b == "refused" and "all dungeons together" or "unknown", bWhy)
    local c, cWhy = Compared("alt")
    Add("whose", c == "entered" and "per character" .. IF_LIMIT or c == "refused" and "per account" or "unknown", cWhy)

    -- Entered an hour after going IN, before an hour after coming OUT.
    local clock, rolling, note = "unknown", "unknown", nil
    local first, second, nextOne
    local early, eWhy = InTime(st, "retry1", t.out1 and t.out1 + HOUR, full)
    note = eWhy
    if early == "entered" then
        clock, second, nextOne = "from entering", "retry1b", t.in2 and t.in2 + HOUR
    elseif early == "refused" then
        first, note = InTime(st, "retry2", t.out2 and t.out2 + HOUR, t.out1 and t.out1 + HOUR)
        if first == "entered" then
            clock, second, nextOne = "from leaving", "retry2b", t.out2 and t.out2 + HOUR
        end
    end
    local sWhy = "no timed entry"
    if second then
        local s
        s, sWhy = InTime(st, second, nextOne)
        if s == "refused" and not StillFull(st, second) then s, sWhy = nil, "refused, after too many visits to tell" end
        rolling = s == "refused" and "one by one" or s == "entered" and "several at once" or "unknown"
        -- One place back, and only one: an hour of its own. Otherwise every
        -- place may have come back together, whatever the first entry was.
        if rolling ~= "one by one" then
            clock, note = "unknown", "let in when it would run " .. clock .. ", but a fixed window fits too"
        else
            clock, rolling = clock .. IF_LIMIT, rolling .. IF_LIMIT
        end
    end
    Add("the hour runs", clock, note)
    Add("places come back", rolling, sWhy)
    -- When each timed try was let in or refused, in seconds after copy 1's entry.
    for _, label in ipairs({ "retry1", "retry1b", "retry2", "retry2b" }) do
        local what, at = L.Outcome(st, label)
        if what and at and t.in1 then Add(label, what, (at - t.in1) .. " s after the first entry") end
    end
    return out
end

------------------------------------------------------------
-- Listening
------------------------------------------------------------

local db          -- AltStableProbeDB.limit while a procedure runs, else nil
local frame

local function Secret(v) return issecretvalue ~= nil and issecretvalue(v) end

local function Who()
    local guid = UnitGUID("player")
    if not guid or Secret(guid) then return 0 end
    db.whos = db.whos or {}
    if not db.whos[guid] then
        local n = 0
        for _ in pairs(db.whos) do n = n + 1 end
        db.whos[guid] = n + 1
    end
    return db.whos[guid]
end

-- The visit the character is in, or nil.
local function Here()
    local v = db.st.visits[#db.st.visits]
    for i = #db.st.visits, 1, -1 do
        v = db.st.visits[i]
        if v.who == Who() then return not v.left and v or nil end
    end
end

local function Pattern(s)
    return "^" .. s:gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%%%s", ".+") .. "$"
end

local function World(isLogin, isReload)
    local st, now = db.st, time()
    local inside, kind = IsInInstance()
    local name, _, difficulty, _, _, _, _, map = GetInstanceInfo()
    local here = Here()
    if not inside or (kind ~= "party" and kind ~= "raid") then
        if here then here.left = now; Probe:Say("[limit] out of " .. here.name) end
        return
    end
    if here and here.map == map then return end        -- a /reload, a relog inside
    if here then here.left = now end
    st.visits[#st.visits + 1] = { who = Who(), map = map, name = name, at = now, difficulty = difficulty,
        ghost = UnitIsDeadOrGhost("player") or nil, grouped = IsInGroup() or nil,
        login = isLogin or nil, reload = isReload or nil }
    Probe:Say("[limit] into " .. tostring(name) .. " (" .. tostring(map) .. ")")
end

local function Text(event, msg)
    local st = db.st
    if Secret(msg) then
        st.secret = st.secret + 1
        return
    end
    if type(msg) ~= "string" then return end
    local function Is(name)
        local s = rawget(_G, name)
        return type(s) == "string" and msg:find(Pattern(s)) ~= nil
    end
    if Is("TRANSFER_ABORT_TOO_MANY_INSTANCES") then
        -- Both events can carry the one refusal.
        local last = st.refusals[#st.refusals]
        st.refusedBy = st.refusedBy or {}
        st.refusedBy[event] = (st.refusedBy[event] or 0) + 1
        if not last or time() - last > 2 then st.refusals[#st.refusals + 1] = time() end
        Probe:Say("[limit] REFUSED, " .. event)
    elseif Is("INSTANCE_RESET_SUCCESS") then
        st.resets[#st.resets + 1] = time()
        Probe:Say("[limit] reset")
    elseif Is("INSTANCE_RESET_FAILED") or Is("INSTANCE_RESET_FAILED_OFFLINE") or Is("INSTANCE_RESET_FAILED_ZONING") then
        st.resetFails[#st.resetFails + 1] = time()
        Probe:Say("[limit] reset FAILED")
    end
end

local function OnEvent(_, event, a, b)
    if not db then return end
    if event == "PLAYER_ENTERING_WORLD" then World(a, b)
    elseif event == "CHAT_MSG_SYSTEM" then Text(event, a)
    elseif event == "UI_ERROR_MESSAGE" then Text(event, b)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local v = a == "player" and Here()
        if not v then return end
        if Secret(b) or type(b) ~= "string" then v.unreadable = true; return end
        local kind, _, _, map, copy = strsplit("-", b)
        if kind ~= "Cast" or not copy then return end
        v.castMap = tonumber(map)
        local known = v.copy
        L.SetCopy(db.st, v, copy)
        if not known then
            Probe:Say("[limit] copy " .. copy .. (v.fresh and " (new)" or " (seen before)"))
        end
    end
end

local function Listen(on)
    if not frame then
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", OnEvent)
    end
    if on then
        Probe:RegisterEvents(frame, { "PLAYER_ENTERING_WORLD", "CHAT_MSG_SYSTEM", "UI_ERROR_MESSAGE",
                                      "UNIT_SPELLCAST_SUCCEEDED" })
    else
        frame:UnregisterAllEvents()
    end
end

function L.Start(kind)
    if IsInInstance() then return false, "go outside first" end
    db = { kind = kind, active = true, build = (select(2, GetBuildInfo())), at = date("%Y-%m-%d %H:%M:%S") }
    db.st = L.New(Who())
    AltStableProbeDB.limit = db
    Listen(true)
    return true, "listening"
end

function L.Stop()
    if db then db.active = nil end
    db = nil
    if frame then Listen(false) end
end

-- A relog or a /reload in the middle. At our ADDON_LOADED, not at PLAYER_LOGIN:
-- the host resumes the procedure in its own PLAYER_LOGIN, which runs first, and
-- with no state yet every step left would be passed over.
local boot = CreateFrame("Frame")
Probe:RegisterEvents(boot, { "ADDON_LOADED" })
boot:SetScript("OnEvent", function(self, _, name)
    if name ~= ADDON then return end
    self:UnregisterEvent("ADDON_LOADED")
    local saved = AltStableProbeDB and AltStableProbeDB.limit
    if saved and saved.active and saved.st then db = saved; Listen(true) end
end)

L.State = function() return db and db.st end

------------------------------------------------------------
-- The steps
------------------------------------------------------------

local function Clock(sec)
    sec = math.max(0, math.ceil(sec))
    return ("%d:%02d"):format(math.floor(sec / 60), sec % 60)
end

-- What to do next to get into a new copy.
local function NextMove(st)
    local v = Here()
    if v and not v.copy then return "cast any spell in here" end
    if v then return "walk out" end
    local last
    for _, x in ipairs(st.visits) do if x.who == Who() then last = x end end
    local reset = st.resets[#st.resets] or 0
    if last and reset < (last.left or 0) then
        return (st.resetFails[#st.resetFails] or 0) >= last.left and "the reset FAILED: do it again" or RESET_HOW
    end
    return "walk in"
end

-- Copy 1: in, a cast, STAY1 without leaving, out, reset.
local function CopyOne()
    if not db then return false, "not started: go Back" end
    local st = db.st
    local v = st.visits[1]
    if not v then return false, "walk in" end
    st.map = st.map or v.map
    if not v.left then
        if not v.copy then return false, "cast any spell in here" end
        local wait = STAY1 - (time() - v.at)
        if wait > 0 then return false, "DON'T LEAVE for another " .. Clock(wait) end
        return false, "walk out"
    end
    if (st.resets[#st.resets] or 0) < v.left then return false, NextMove(st) end
    return true, "stayed " .. Clock(v.left - v.at)
end

-- Copy 2: in, a cast, STAY2, out; the same copy twice more; reset.
local function CopyTwo()
    if not db then return false, "not started" end
    local st = db.st
    local n, v = #st.visits - 1, st.visits[#st.visits]
    if n < 1 then return false, "walk in" end
    if not v.left then
        if not v.copy then return false, "visit " .. n .. " of 3: cast any spell in here" end
        local wait = n == 1 and STAY2 - (time() - v.at) or 0
        if wait > 0 then return false, "visit 1 of 3: DON'T LEAVE for another " .. Clock(wait) end
        return false, "visit " .. n .. " of 3: walk out" .. (n < 3 and ", then straight back in. NO reset" or "")
    end
    if n < 3 then return false, "walk back in. NO reset" end
    if (st.resets[#st.resets] or 0) < v.left then return false, NextMove(st) end
    return true, n .. " visits"
end

local function Held(i, least)
    local v = db and db.st.visits[i]
    if not (v and v.left) then return false, "no such visit" end
    local stayed = v.left - v.at
    return stayed >= least, "stayed " .. Clock(stayed) .. " of " .. Clock(least)
end

local function Begin(label, what)
    local st = db.st
    if not st.attempts[label] then
        what.at, what.visits, what.refusals = time(), #st.visits, #st.refusals
        st.attempts[label] = what
    end
    return st
end

-- New copies until refused.
local function Fill()
    if not db then return false, "not started" end
    local st = Begin("fill", { who = db.st.main })
    if not st.map and st.visits[1] then st.map = st.visits[1].map end
    if st.refusals[1] then return true, "refused" end
    local copies, entries = L.Count(st)
    if copies >= MAX_COPIES then return true, "not refused after " .. copies .. " copies" end
    return false, copies .. " copies, " .. entries .. " entries. Now: " .. NextMove(st)
end

local function FillRefused()
    if not db then return false end
    local f = db.st.attempts.fill
    return db.st.refusals[1] ~= nil or (f ~= nil and f.refusedAt ~= nil)
end

-- A wait step that ends when the attempt entered a new copy or was refused.
local function Try(label, what, todo)
    return function()
        if not db then return false, "not started" end
        local copyOf = {}
        for k, v in pairs(what(db.st)) do copyOf[k] = v end
        local st = Begin(label, copyOf)
        local out = L.Outcome(st, label)
        if out then return true, out end
        local v = Here()
        if v and v == st.visits[#st.visits] and #st.visits > st.attempts[label].visits then
            if v.copy and not v.fresh then return false, "an old copy: walk out, " .. RESET_HOW .. ", walk in" end
            if not v.copy then return false, "cast any spell in here" end
        end
        return false, todo(st)
    end
end

-- Only when the wait step couldn't tell: the owner says what the game did.
local ASK = "Did the game refuse, saying you entered too many instances? Answer Not sure for any other reason "
    .. "(level, a key, a group)."
local function AskStep(label, when)
    return { text = ASK, ask = true,
        when = function()
            if not (db and when()) then return false, "doesn't apply" end
            if L.Outcome(db.st, label) then return false, "the game's message was read" end
            return true
        end,
        leave = function(outcome)
            local a = db and db.st.attempts[label]
            if not a or outcome == "back" or outcome == "stopped" then return end
            a.answer, a.answeredAt = outcome == "yes" and "refused" or "inconclusive", time()
        end }
end

local function Is(label, what) return db ~= nil and L.Outcome(db.st, label) == what end
local function Main(st) return { who = st.main, map = st.map } end
local function Todo(st)
    if Who() ~= st.main then return "log in on the first character" end
    return NextMove(st)
end

local function WaitUntil(key, add)
    return function()
        if not db then return false, "not started" end
        if Who() ~= db.st.main then return false, "log in on the first character" end
        if Here() then return false, "walk out" end
        local from = L.Times(db.st)[key]
        if not from then return false, "no time for it" end
        local left = from + add - time()
        if left > 0 then return false, "wait " .. Clock(left) .. ", outside every dungeon" end
        return true, "now"
    end
end

local function Report()
    if not db then return false, "not started" end
    db.verdict = L.Verdict(db.st)
    for _, v in ipairs(db.verdict) do Probe:Say("[limit] " .. v[1] .. ": " .. v[2] .. " (" .. tostring(v[3]) .. ")") end
    db.active = nil
    Listen(false)
    return true
end

-- Every step ends the listening when the procedure is stopped on it.
local function Steps(def)
    for _, s in ipairs(def) do
        local own = s.leave
        s.leave = function(outcome)
            if own then own(outcome) end
            if outcome == "stopped" then L.Stop() end
        end
    end
    return def
end

local function Refused() return FillRefused(), "never refused" end

Probe:Steps("limit", Steps({
    title = "The hourly dungeon limit (#502)",
    { text = "About 75 minutes, 25 of them active. Alone, not in a group.\n\n"
          .. "Before you start:\n"
          .. "- Nobody on this account was inside a dungeon in the last hour, not even to leave one.\n"
          .. "- Pick dungeon A, one you can walk in and out of quickly, and stand outside it.\n"
          .. "- Park another character of THIS account outside A too, high enough to enter.\n"
          .. "- Know a second dungeon, B, that this character can reach and enter.\n\n"
          .. "Enter no dungeon or raid but the ones these steps ask for. Then press Start.",
      button = "Start", run = function() return L.Start("main") end,
      check = function() return db ~= nil, "outside, and listening" end },
    { text = "Copy 1. Walk into A, cast any spell, and stay in for 6 minutes. Then walk out and reset ("
          .. RESET_HOW .. ").\n\nThe line below says what to do now.",
      wait = CopyOne, check = function() return Held(1, STAY1) end },
    { text = "Copy 2. Walk in, cast, stay 3 minutes, walk out.\nThen go back in TWICE without a reset, "
          .. "casting a spell each time. Then reset.",
      wait = CopyTwo, check = function() return Held(2, STAY2) end },
    { text = "Now again and again: walk in, cast, walk out, reset. Until the game refuses to let you in.\n\n"
          .. "If it refuses and this doesn't move on by itself, press Done.",
      wait = Fill },
    { text = ASK, ask = true,
      when = function() return db ~= nil and not db.st.refusals[1], "the game's message was read" end,
      leave = function(outcome)
          local f = db and db.st.attempts.fill
          if f and outcome == "yes" then f.refusedAt = time() end
      end },
    { text = "What the first count says.", auto = true,
      run = function() return L.Unit(db.st) end,
      check = function()
          local unit, why = L.Unit(db.st)
          return unit == "copies" or unit == "entries", unit .. ": " .. why
      end },
    { text = "This count alone can't prove the limit is 5. To settle it, run /fp steps as limitbase on your "
          .. "OTHER account: about 10 minutes, now or later. Go on here now.",
      when = function()
          if not db then return false end
          local unit, why = L.Unit(db.st)
          return unit ~= "void", why
      end },
    { text = "Dungeon B. Go there with this character, walk in and cast any spell.\n\n"
          .. "If the game refuses and this doesn't move on, press Done.",
      when = Refused,
      wait = Try("other", function(st) return { who = st.main, notMap = st.map } end,
                 function() return "walk into B" end) },
    AskStep("other", FillRefused),
    { text = "The other character. Walk out if you're inside, then log in on the character parked outside A. "
          .. "Walk in and cast any spell. Then walk out.\n\nIf the game refuses and this doesn't move on, press Done.",
      when = Refused,
      wait = Try("alt", function(st) return { notWho = st.main, map = st.map } end,
                 function(st) return Who() == st.main and "log in on the other character" or "walk into A" end) },
    AskStep("alt", FillRefused),
    { text = "Log back in on the first character and go outside A. You can play, but enter no dungeon. "
          .. "Be there when the time below runs out: there are about 4 minutes to try.",
      when = Refused, wait = WaitUntil("in1", HOUR + 60) },
    { text = "NOW: walk into A and cast any spell.\n\nIf the game refuses and this doesn't move on, press Done.",
      when = Refused, wait = Try("retry1", Main, Todo) },
    AskStep("retry1", FillRefused),
    { text = "It let you in. At once: walk out, reset, walk in, cast.",
      when = function() return Is("retry1", "entered"), "the first try was refused" end,
      wait = Try("retry1b", Main, Todo) },
    AskStep("retry1b", function() return Is("retry1", "entered") end),
    { text = "Still refused: the hour may run from leaving. Stay outside A until the time below runs out. "
          .. "There are about 2 minutes to try.",
      when = function() return Is("retry1", "refused"), "the first try worked" end,
      wait = WaitUntil("out1", HOUR + MARGIN) },
    { text = "NOW: walk into A and cast any spell.\n\nIf the game refuses and this doesn't move on, press Done.",
      when = function() return Is("retry1", "refused"), "the first try worked" end,
      wait = Try("retry2", Main, Todo) },
    AskStep("retry2", function() return Is("retry1", "refused") end),
    { text = "It let you in. At once: walk out, reset, walk in, cast.",
      when = function() return Is("retry2", "entered"), "no second try to make" end,
      wait = Try("retry2b", Main, Todo) },
    AskStep("retry2b", function() return Is("retry2", "entered") end),
    { text = "The answers.", auto = true, run = Report },
    { text = "Done, thank you. /reload so the results are saved.", reload = true },
}))

Probe:Steps("limitbase", Steps({
    title = "The hourly dungeon limit: the plain count (#502)",
    { text = "On your OTHER account, alone, outside a dungeon you can walk in and out of quickly. Nobody on this "
          .. "account was inside a dungeon in the last hour.\n\nPress Start.",
      button = "Start", run = function() return L.Start("base") end,
      check = function() return db ~= nil, "outside, and listening" end },
    { text = "Again and again: walk in, cast any spell, walk out, reset (" .. RESET_HOW .. "). Never go back in "
          .. "without a reset. Until the game refuses to let you in.\n\n"
          .. "If it refuses and this doesn't move on by itself, press Done.",
      wait = Fill },
    { text = ASK, ask = true,
      when = function() return db ~= nil and not db.st.refusals[1], "the game's message was read" end,
      leave = function(outcome)
          local f = db and db.st.attempts.fill
          if f and outcome == "yes" then f.refusedAt = time() end
      end },
    { text = "The count.", auto = true,
      run = function()
          local unit, why, n = L.Unit(db.st, true)
          db.verdict = { { "plain count", unit, why, n } }
          db.active = nil
          Listen(false)
          return unit, why
      end,
      check = function() local v = AltStableProbeDB.limit.verdict[1]; return v[2] == "copies", v[3] end },
    { text = "Done, thank you. /reload so the results are saved.", reload = true },
}))
