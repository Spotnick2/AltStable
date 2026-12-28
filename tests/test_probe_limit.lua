------------------------------------------------------------
-- test_probe_limit.lua - /fp steps as limit, the hourly dungeon limit (#502)
--
-- The procedure takes the owner 75 minutes, so it has to be right the first
-- time. Here a made-up server enforces a rule, a player does what the panel
-- says and nothing else, and the verdict must be the server's rule. Every
-- rule the plan tells apart is played; so are the ones it can't, which must
-- come out as unknown and never as a wrong answer.
-- Local only: ForeverProbe is private, so CI skips this file.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")
dofile("tests/foreverprobe.lua")
loadForeverProbe()

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. (detail and ("  -- " .. detail) or "")) end
end
local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
local ns = loadAltStableProbe(function() AltStableProbeDB = {} end)
local Driver = dofile(CheckoutRoot("FOREVERPROBE", "ForeverProbe", "ForeverProbe.toc") .. "/testing/StepsDriver.lua")

rawset(_G, "TRANSFER_ABORT_TOO_MANY_INSTANCES", "You have entered too many instances recently.")
rawset(_G, "INSTANCE_RESET_SUCCESS", "%s has been reset.")
rawset(_G, "INSTANCE_RESET_FAILED", "Cannot reset %s.  There are players still inside the instance.")

local A, B = { 389, "Dungeon A" }, { 36, "Dungeon B" }
local where                         -- the dungeon the character is in, or nil
function GetInstanceInfo()
    if where then return where[2], "party", 1, "Normal", 5, 0, false, where[1], 1 end
    return "Kalimdor", "none", 0, "", 0, 0, false, 1, 0
end
local ALTS = { "Player-1-0000000A", "Player-1-0000000B" }

-- rule: unit, scope, whose, clock, limit; opts.silent: no message to read.
local function Play(name, rule, opts)
    opts = opts or {}
    local d = Driver.new({ login = function() fireProbeEvent("PLAYER_LOGIN") end })
    local limit = rule.limit or 5
    local who, inside, units, copies, nextCopy = 1, nil, {}, {}, 100
    local refusals = 0
    WoW.now = 1700000000
    where, WoW.instanceType, WoW.player.guid = nil, "none", ALTS[1]

    local function pass(sec)
        for _ = 1, sec do WoW.now = WoW.now + 1; d:Advance(1) end
    end
    local function world(login) fireProbeEvent("PLAYER_ENTERING_WORLD", login or false, false) end
    local function key(map) return who .. ":" .. map[1] end
    local function used(map)
        local n = 0
        for _, u in ipairs(units) do
            local from = rule.clock == "from entering" and u.at or u.left
            local live = not from or WoW.now < from + 3600
            if rule.window then live = math.floor(u.at / 3600) == math.floor(WoW.now / 3600) end
            if live and (rule.scope ~= "per dungeon" or u.map == map)
               and (rule.whose ~= "per character" or u.who == who) then n = n + 1 end
        end
        return n
    end
    local function leave()
        if not inside then return end
        inside.left = WoW.now
        inside, where, WoW.instanceType = nil, nil, "none"
        pass(opts.load or 5)
        world()
    end
    local function enter(map)
        local copy = copies[key(map)]
        local new = not copy
        if (new or rule.unit == "entries") and used(map) >= limit then
            refusals = refusals + 1
            if not opts.silent then
                fireProbeEvent("UI_ERROR_MESSAGE", 1, TRANSFER_ABORT_TOO_MANY_INSTANCES)
                fireProbeEvent("CHAT_MSG_SYSTEM", TRANSFER_ABORT_TOO_MANY_INSTANCES)
            end
            pass(2)
            return false
        end
        if new then
            nextCopy = nextCopy + 1
            copy = { id = nextCopy }
            copies[key(map)] = copy
        end
        if new or rule.unit == "entries" then
            copy.unit = { at = WoW.now, map = map, who = who }
            units[#units + 1] = copy.unit
        end
        copy.unit.left = nil
        inside, where, WoW.instanceType = copy.unit, map, "party"
        copy.unit.copy = copy.id
        pass(opts.load or 5)
        world()
        return true
    end
    local function reset()
        for k in pairs(copies) do
            if k:match("^" .. who .. ":") then
                copies[k] = nil
                fireProbeEvent("CHAT_MSG_SYSTEM", "A dungeon has been reset.")
            end
        end
        pass(3)
    end
    local function login(as)
        leave()
        who, WoW.player.guid = as, ALTS[as]
        pass(20)
        -- Changing character loads the addons again, with the saved tables.
        local db, host = AltStableProbeDB, ForeverProbeDB
        d:Reload(function()
            dropProbeFrames()
            rawset(_G, "ForeverProbeDB", host)
            loadForeverProbe()
            ns = loadAltStableProbe(function() AltStableProbeDB = db end)
        end)
        world(true)
    end

    d:Start(ForeverProbe.byCmd.as, "limit")
    d:Press("Start")
    local stuck = 0
    for _ = 1, 4000 do
        local i, step = d:At()
        if not i or step.reload then break end
        if step.ask then
            d:Press(opts.answer or "Yes")
        elseif not step.wait then
            d:Press("Next")
        else
            local done, say = step.wait()
            say = tostring(say)
            if done then pass(1)
            elseif say:find("cast any spell", 1, true) then
                if not opts.instant then pass(2) end
                fireProbeEvent("UNIT_SPELLCAST_SUCCEEDED", "player",
                    ("Cast-3-1-%d-%d-6603-0000%06d"):format(where[1], inside.copy, _), 6603)
                if opts.instant then d:Advance(1) else pass(1) end     -- a poll in the same second
            elseif say:find("DON'T LEAVE", 1, true) or say:find("wait ", 1, true) then pass(5)
            elseif say:find("walk out", 1, true) then leave()
            elseif say:find("other character", 1, true) then login(2)
            elseif say:find("first character", 1, true) then login(1)
            elseif say:find("Reset all", 1, true) then reset()
            else
                assert(say:find("walk", 1, true), "what does the owner do with: " .. say)
                if opts.slow and i == opts.slow then pass(opts.slowBy) end
                if not enter(say:find("into B", 1, true) and B or A) and opts.silent then d:Press("Done") end
            end
        end
        stuck = stuck + 1
    end
    check(name .. ": it reaches the end", d:At() ~= nil and select(2, d:At()).reload == true, "at " .. tostring(d:At()))
    local listening = AltStableProbeDB.limit.active       -- before Stop, which ends it anyway
    d:Press("Stop")
    local v = { listening = listening }
    for _, line in ipairs(AltStableProbeDB.limit.verdict or {}) do v[line[1]] = line[2]; v[line[1] .. "?"] = line[3] end
    return v, refusals, AltStableProbeDB.limit
end

------------------------------------------------------------
-- Every rule the plan tells apart
-- (an answer that leans on the limit being 5 says so)
------------------------------------------------------------
local IF5 = ", if the limit is 5"
for _, unit in ipairs({ "copies", "entries" }) do
    for _, scope in ipairs({ "per dungeon", "all dungeons together" }) do
        for _, whose in ipairs({ "per account", "per character" }) do
            for _, clock in ipairs({ "from entering", "from leaving" }) do
                local rule = { unit = unit, scope = scope, whose = whose, clock = clock }
                local name = table.concat({ unit, scope, whose, clock }, ", ")
                local v = Play(name, rule)
                eq(name .. ": what counts", v["what counts"], unit .. IF5)
                eq(name .. ": scope", v.scope, scope == "per dungeon" and scope .. IF5 or scope)
                eq(name .. ": whose", v.whose, whose == "per character" and whose .. IF5 or whose)
                eq(name .. ": the hour", v["the hour runs"], clock .. IF5)
                eq(name .. ": places", v["places come back"], "one by one" .. IF5)
            end
        end
    end
end

------------------------------------------------------------
-- What it can't tell must not come out as an answer
------------------------------------------------------------
local base = { unit = "copies", scope = "per dungeon", whose = "per account", clock = "from entering" }
local function with(over)
    local r = {}
    for k, x in pairs(base) do r[k] = x end
    for k, x in pairs(over) do r[k] = x end
    return r
end
eq("a limit of 4 copies: ambiguous, not a guess", Play("4", with({ limit = 4 }))["what counts"], "ambiguous")
local v = Play("no limit", with({ limit = 100 }), { answer = "No" })
eq("never refused: nothing is claimed", v["what counts"], "void")
eq("  not the scope", v.scope, "unknown")
eq("  not the hour", v["the hour runs"], "unknown")
v = Play("silent", base, { silent = true })
eq("a refusal Lua can't read: the owner's Yes counts", v["what counts"], "copies, if the limit is 5")
eq("  the scope too", v.scope, "per dungeon" .. IF5)
eq("  whose", v.whose, "per account")
eq("  the hour", v["the hour runs"], "from entering" .. IF5)
v = Play("unsure", base, { silent = true, answer = "Not sure" })
eq("Not sure: nothing is claimed", v["what counts"], "void")
eq("  nor whose", v.whose, "unknown")
v = Play("window", with({ window = true }))
eq("a fixed window: the places came back together", v["places come back"], "several at once")
eq("  so where the hour starts isn't claimed", v["the hour runs"], "unknown")
check("  and when each try was let in is kept", v.retry1 == "entered" and v.retry1b == "entered"
    and tostring(v["retry1?"]):find("^%d+ s after") ~= nil, v["retry1?"])
v = Play("instant", base, { instant = true })
eq("an instant cast on arrival: one visit isn't two tries", v["places come back"], "one by one" .. IF5)
eq("  and the hour is still told", v["the hour runs"], "from entering" .. IF5)
v = Play("slow", with({ clock = "from leaving" }), { slow = 13, slowBy = 600 })
check("a first try made too late doesn't say from entering", v["the hour runs"] == "unknown", v["the hour runs"])

v = Play("reset before B", with({ window = true, scope = "all dungeons together" }), { slow = 8, slowBy = 2200 })
eq("a window that reset before dungeon B: one shared limit isn't called per dungeon", v.scope, "unknown")
eq("  nor per character", v.whose, "unknown")
check("  because it let both in", tostring(v["scope?"]):find("may have reset", 1, true) ~= nil
    and tostring(v["whose?"]):find("may have reset", 1, true) ~= nil, v["scope?"])
-- A limit of 3 copies reads like 5 entries. B, the alt and one timed try fill the
-- new window, so the last try is refused with a reset in between.
v = Play("reset, limit 3", with({ window = true, scope = "all dungeons together", limit = 3 }), { slow = 8, slowBy = 2200 })
eq("a limit of 3 copies: the last try is refused after a reset", v.retry1b, "refused")
for _, q in ipairs({ "what counts", "scope", "whose", "the hour runs", "places come back" }) do
    check("  " .. q .. ": never given flatly", v[q] == "unknown" or v[q]:sub(-#IF5) == IF5, v[q])
end
v = Play("late B", with({ scope = "all dungeons together" }), { slow = 8, slowBy = 3120 })
eq("dungeon B tried once one place is back: the scope isn't claimed", v.scope, "unknown")
check("  because it was late, though A was refused after it", tostring(v["scope?"]):find("entered, but too late", 1, true) ~= nil
    and v.retry1 == "refused", v["scope?"])

------------------------------------------------------------
-- What is kept
------------------------------------------------------------
local kept, refusals, saved = Play("kept", base)
eq("a refusal on both events is counted once", #saved.st.refusals, refusals)
eq("  and both events are named", saved.st.refusedBy.UI_ERROR_MESSAGE, saved.st.refusedBy.CHAT_MSG_SYSTEM)
eq("finished: it no longer listens after a relog", kept.listening, nil)
local L = ns.Limit
L.Start("main")
WoW.instanceType, where = "party", A
fireProbeEvent("PLAYER_ENTERING_WORLD", false, false)
fireProbeEvent("PLAYER_ENTERING_WORLD", false, true)
eq("a /reload inside is the same visit", #L.State().visits, 1)
fireProbeEvent("CHAT_MSG_SYSTEM", "Somebody Else has come online.")
fireProbeEvent("CHAT_MSG_SYSTEM", WoW.Secret and WoW.Secret("x") or "x")
eq("another chat line leaves nothing", #L.State().refusals + #L.State().resets + #L.State().resetFails, 0)
fireProbeEvent("CHAT_MSG_SYSTEM", "Cannot reset Dungeon A.  There are players still inside the instance.")
eq("a failed reset is not a reset", #L.State().resetFails * 10 + #L.State().resets, 10)
L.Stop()
where, WoW.instanceType = nil, "none"

-- The other account's plain count.
local st = L.New(1)
st.map = 1
for i = 1, 5 do
    local x = { who = 1, map = 1, at = i * 10, left = i * 10 + 5 }
    st.visits[i] = x
    L.SetCopy(st, x, "c" .. i)
end
st.refusals[1] = 100
eq("the plain count gives the limit in copies", select(3, L.Unit(st, true)), 5)
L.SetCopy(st, st.visits[3], "c2")
eq("  a copy that changed mid-visit voids it", (L.Unit(st, true)), "void")

-- An attempt counts only what it asked for: the character, the dungeon, a new copy.
local function outcome(attempt, visit)
    local s2 = L.New(1)
    attempt.at, attempt.visits, attempt.refusals = 100, visit.before and 1 or 0, 0
    s2.attempts.x = attempt
    visit.at, visit.fresh = visit.at or 110, visit.fresh ~= false
    s2.visits[1] = visit
    return (L.Outcome(s2, "x"))
end
eq("the alt's attempt: the alt", outcome({ notWho = 1, map = 1 }, { who = 2, map = 1 }), "entered")
eq("  not the first character", outcome({ notWho = 1, map = 1 }, { who = 1, map = 1 }), nil)
eq("  not another dungeon", outcome({ notWho = 1, map = 1 }, { who = 2, map = 9 }), nil)
eq("dungeon B's attempt: another dungeon", outcome({ who = 1, notMap = 1 }, { who = 1, map = 9 }), "entered")
eq("  not A", outcome({ who = 1, notMap = 1 }, { who = 1, map = 1 }), nil)
eq("  not an old copy", outcome({ who = 1, notMap = 1 }, { who = 1, map = 9, fresh = false }), nil)
eq("  not a visit from before it", outcome({ who = 1, notMap = 1 }, { who = 1, map = 9, before = true }), nil)

-- The timed try pressed on before the hour is up (Done, by hand).
local function hour(at, second, more)
    local s2 = L.New(1)
    s2.map = 1
    s2.visits = { { who = 1, map = 1, at = 0, left = 400, copy = "a", fresh = true },
                  { who = 1, map = 1, at = 420, left = 620, copy = "b", fresh = true },
                  { who = 1, map = 1, at = at, copy = "c", fresh = true } }
    s2.refusals[1] = 900
    s2.attempts.retry1 = { at = at - 1, visits = 2, refusals = 1, who = 1, map = 1 }
    for _ = 1, more or 0 do s2.visits[#s2.visits + 1] = { who = 1, map = 1, at = at + 10, left = at + 11, copy = "c" } end
    if second then
        s2.refusals[2] = at + 30
        s2.attempts.retry1b = { at = at + 5, visits = 3, refusals = 1, who = 1, map = 1 }
    end
    for _, line in ipairs(L.Verdict(s2)) do if line[1] == "the hour runs" then return line[2] end end
end
eq("let in at 61 minutes: the hour runs from entering", hour(3660, true), "from entering" .. IF5)
eq("  but not after five more visits, a new hour's worth", hour(3660, true, 5), "unknown")
eq("  but not with no second try", hour(3660), "unknown")
eq("  let in at 50 minutes proves something else", hour(3000, true), "unknown")

WoW.finish("test_probe_limit", passed, failed)
