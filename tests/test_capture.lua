------------------------------------------------------------
-- test_capture.lua — the shipped portrait capture (Capture.lua, #89)
--
-- Ported from test_render.lua, which pinned the same code while it lived in the
-- development probe. What is pinned is mostly ABANDONMENT, not the happy path:
-- a capture hides the player's entire interface for three seconds and writes
-- records a separate offline tool later consumes, so every way of giving up
-- half-way has to leave the interface back, the stage gone, the screenshot
-- format restored, and no usable record of a picture nobody wants.
--
-- The happy path is pinned too now, because its records are a CONTRACT
-- (docs/PORTRAIT-CONTRACT.md): the converter parses exactly these fields.
--
-- The image work itself is not testable here and is not pretended to be: it
-- needs a real client to render a model and real screenshots on disk.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. (detail and ("  -- " .. detail) or "")) end
end
local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
AltStablePortraits = nil
dofile("Compat.lua")
assert(loadfile("Core.lua"))()

WoW.timers = {}
dofile("Capture.lua")

local T = AltStable._test and AltStable._test.portrait
check("the capture exposes a test seam", T ~= nil)
if not T then
    print(("test_capture: %d passed, %d failed"):format(passed, failed + 1))
    os.exit(1)
end

------------------------------------------------------------
-- Combat on a fresh login, before anything has been built
------------------------------------------------------------
-- FIRST, deliberately: the stage is built lazily by the first capture or
-- preview, so this is the only point in the file where it genuinely does not
-- exist yet. Every check below constructs it.

WoW.combat = true
local okFresh, freshErr = pcall(function()
    T.events:GetScript("OnEvent")(T.events, "PLAYER_REGEN_DISABLED")
end)
check("combat before the stage exists does not error", okFresh, tostring(freshErr))
check("  and nothing was capturing to abandon", not T.capturing())
WoW.combat = false
eq("an install that never captured writes no store at all", AltStablePortraits, nil)

-- The reload prompt lives in SheetUI (a secure button; pinned in test_sheetui).
-- Here it is a spy: the question is only WHETHER the capture offers it.
prompts = {}
AltStable.ShowReloadPrompt = function(msg) prompts[#prompts + 1] = msg; return true end

local function renders() return (AltStablePortraits and AltStablePortraits.renders) or {} end
local function resetCapture()
    -- Module state too: a block that leaves a capture RUNNING makes the next
    -- Capture() a silent no-op, so the block after it tests nothing.
    T.AbandonCapture(nil, true)
    WoW.dead = false
    WoW.instanceType, WoW.speed, WoW.falling = "none", 0, false
    AltStablePortraits = nil
    WoW.combat, WoW.uiVisible, WoW.screenshots = false, true, 0
    UIParent:Show()
    WoW.timers = {}
    WoW.chatOut = {}
    WoW.popups = {}
    WoW.reloaded = 0
    prompts = {}
    WoW.sounds = {}
    -- The client always has a format set; JPEG is its default. An empty
    -- stub CVar would make "put the player's format back" untestable.
    WoW.cvars = { screenshotFormat = "jpeg" }
end

-- Walk the timer chain on a virtual clock, IN TIME ORDER, and record when each
-- shutter fires.
--
-- NOT WoW.flushTimers(): that runs whatever is queued in insertion order with
-- no regard for the delay, and does not run what those callbacks queue. The
-- first thing a capture queues is its 12-second watchdog, so a flush fires the
-- watchdog first and abandons the capture before a single shot - a test of the
-- happy path through flushTimers passes against a capture that never happens.
--
-- `stopAfter` lets a test step in between links: it is called after each
-- callback with the clock, and returning true stops the walk there.
local function runChain(stopAfter)
    local clock, shots = 0, {}
    for _ = 1, 40 do
        local nextTimer, at
        for _, t in ipairs(WoW.timers) do
            local due = (t.due or (clock + t.delay))
            t.due = due
            if not at or due < at then nextTimer, at = t, due end
        end
        if not nextTimer then break end
        for i, t in ipairs(WoW.timers) do
            if t == nextTimer then table.remove(WoW.timers, i); break end
        end
        WoW.now = WoW.now + (at - clock)
        clock = at
        local before = WoW.screenshots
        nextTimer.fn()
        if WoW.screenshots > before then shots[#shots + 1] = clock end
        if stopAfter and stopAfter(clock, shots) then break end
    end
    return shots
end

------------------------------------------------------------
-- Never in combat, from any entry point
------------------------------------------------------------

resetCapture()
WoW.combat = true
T.Capture()
check("a capture is refused in combat", not T.capturing())
eq("  and nothing was photographed", WoW.screenshots, 0)
eq("  and the interface was never touched", WoW.uiVisible, true)
eq("  and no record was written", #renders(), 0)

------------------------------------------------------------
-- A forgotten character's captures go with it (#343)
------------------------------------------------------------
-- Every record with its GUID, both shots of each pair; everyone else's stay,
-- in order.
do
    local X, Y = "Player-1-0000AAAA", "Player-1-0000BBBB"
    local function rec(guid, shot, epoch) return { guid = guid, shot = shot, epoch = epoch } end
    AltStablePortraits = { version = 1, renders = {
        rec(X, 1, 10), rec(X, 2, 11), rec(Y, 1, 20), rec(Y, 2, 21), rec(X, 1, 30), rec(X, 2, 31), rec(Y, 1, 40),
    } }
    eq("forgetting a character drops every record naming it", AltStable.DropPortraitRecords(X), 4)
    local left = {}
    for _, r in ipairs(renders()) do left[#left + 1] = r.guid == Y and (r.shot .. "@" .. r.epoch) or "X" end
    eq("  and keeps everyone else's, in order", table.concat(left, ","), "1@20,2@21,1@40")
    eq("  a character with none: nothing goes", AltStable.DropPortraitRecords(X), 0)
    eq("  nor without a GUID", AltStable.DropPortraitRecords(nil), 0)
    AltStablePortraits = nil
    eq("  nor with no store at all", AltStable.DropPortraitRecords(Y), 0)

    -- A newer AltStable's store (a downgrade) is not ours to edit (Codex, #344).
    AltStablePortraits = { version = T.STORE_VERSION + 1, renders = { rec(X, 1, 10), rec(X, 2, 11) } }
    eq("a newer version's store: nothing is dropped", AltStable.DropPortraitRecords(X), 0)
    eq("  and its records stay", #renders(), 2)
    AltStablePortraits = nil
end

-- And the leftovers of forgets from before #343, swept at the first loading
-- screen: every character forgotten now, never the one being played.
do
    local X, me = "Player-1-0000AAAA", WoW.player.guid
    AltStablePortraits = { version = 1, renders = {
        { guid = X, shot = 1, epoch = 10 }, { guid = X, shot = 2, epoch = 11 },
        { guid = me, shot = 1, epoch = 20 }, { guid = me, shot = 2, epoch = 21 },
        { guid = "Player-1-0000CCCC", shot = 1, epoch = 30 }, { guid = "Player-1-0000CCCC", shot = 2, epoch = 31 },
    } }
    local heldConfig = AltStableConfig
    AltStableConfig = { forgottenCharacters = { [X] = { at = 1 }, [me] = { at = 1 },
                                                ["Player-1-0000CCCC"] = { at = 1 } } }
    local heldIs = AltStable.IsCharacterForgotten
    AltStable.IsCharacterForgotten = function(guid) return guid ~= "Player-1-0000CCCC" end   -- C unforgotten since
    T.events:GetScript("OnEvent")(T.events, "PLAYER_ENTERING_WORLD")
    local guids = {}
    for _, r in ipairs(renders()) do guids[#guids + 1] = r.guid == me and "me" or r.guid:sub(-4) end
    eq("the first loading screen sweeps a forgotten character's captures", table.concat(guids, ","),
       "me,me,CCCC,CCCC")
    AltStablePortraits.renders[#AltStablePortraits.renders + 1] = { guid = X, shot = 1, epoch = 40 }
    T.events:GetScript("OnEvent")(T.events, "PLAYER_ENTERING_WORLD")
    eq("  once a session, not at every loading screen", #renders(), 5)
    eq("  and with nothing forgotten, nothing goes", (function()
        AltStableConfig = {}; return AltStable.PruneForgottenPortraits() end)(), 0)
    -- Nor from a newer version's store (Codex, #344).
    AltStableConfig = { forgottenCharacters = { [X] = { at = 1 } } }
    AltStablePortraits = { version = T.STORE_VERSION + 1, renders = { { guid = X, shot = 1, epoch = 50 },
                                                                    { guid = X, shot = 2, epoch = 51 } } }
    eq("  the sweep leaves a newer version's store as it is", AltStable.PruneForgottenPortraits(), 0)
    eq("  records and all", #renders(), 2)
    AltStableConfig, AltStable.IsCharacterForgotten = heldConfig, heldIs
    WoW.timers = {}
end

-- A forget can arrive by sync while a capture runs. The abort truncates back
-- to the count from before the capture, so that count moves down with what
-- went before it: the pair being taken still goes, and nobody else's does.
do
    local X = "Player-1-0000AAAA"
    resetCapture()
    AltStablePortraits = { version = 1, renders = {
        { guid = X, shot = 1, epoch = 10 }, { guid = X, shot = 2, epoch = 11 },
        { guid = "Player-1-0000BBBB", shot = 1, epoch = 20 }, { guid = "Player-1-0000BBBB", shot = 2, epoch = 21 },
    } }
    T.Capture()
    check("a capture starts over four records", T.capturing() and T.renderMark() == 4, tostring(T.renderMark()))
    runChain(function(_, shots) return #shots >= 1 end)   -- the first shot is on record
    eq("  its first shot is written", #renders(), 5)
    AltStable.DropPortraitRecords(X)
    eq("  a forget mid-capture moves the mark down with what went", T.renderMark(), 2)
    T.AbandonCapture(nil, true)
    local guids = {}
    for _, r in ipairs(renders()) do guids[#guids + 1] = r.guid end
    eq("  abandoned, it takes only its own record", table.concat(guids, ","),
       "Player-1-0000BBBB,Player-1-0000BBBB")
    resetCapture()
end

------------------------------------------------------------
-- The whole capture, start to finish
------------------------------------------------------------
-- The records are what a converter reads to know WHOSE screenshots these are,
-- so their shape is pinned field by field.

resetCapture()
T.Capture()
check("out of combat, the capture starts", T.capturing())
eq("  and the interface goes away", WoW.uiVisible, false)
eq("  and screenshots are switched to TGA", WoW.cvars.screenshotFormat, "tga")

local shots = runChain()
eq("a capture takes exactly two shots", #shots, 2)
eq("  each with a shutter sound", #WoW.sounds, 2)
eq("  the camera one", WoW.sounds[1], SOUNDKIT.REPORT_SCREENSHOT_CAMERA)
check("  and finishes", not T.capturing())
eq("  giving the interface back", WoW.uiVisible, true)
eq("  and taking the stage down", T.stage():IsShown(), false)

eq("the store says which contract it follows", AltStablePortraits and AltStablePortraits.version,
   T.STORE_VERSION)
eq("  version 1", T.STORE_VERSION, 1)
eq("one record per shot", #renders(), 2)
local r1, r2 = renders()[1] or {}, renders()[2] or {}
eq("  shot 1 is the black one", r1.shot, 1)
eq("  shot 2 the white one", r2.shot, 2)
eq("  the whole name, surname included", r1.name, "Example Surname")
eq("  the GUID, which is the identity", r1.guid, WoW.player.guid)
eq("  race token", r1.race, WoW.player.race)
eq("  localised race", r1.raceLoc, "Undead")
eq("  class token", r1.class, WoW.player.class)
eq("  sex", r1.sex, 3)
eq("  level", r1.level, WoW.level)
check("  a local-time stamp in the filename's format",
      type(r1.stamp) == "string" and r1.stamp:match("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d$") ~= nil,
      tostring(r1.stamp))
eq("  and an epoch to order by", type(r1.epoch), "number")
check("  which moves on between the two shots",
      r2.epoch and r1.epoch and r2.epoch > r1.epoch,
      ("%s -> %s"):format(tostring(r1.epoch), tostring(r2.epoch)))
check("  as the stamps do, a second apart at least", r1.stamp ~= r2.stamp,
      tostring(r1.stamp) .. " / " .. tostring(r2.stamp))
-- PHYSICAL pixels, which is what a screenshot measures. The stub keeps
-- GetScreenWidth at half, so a record from the wrong source is caught.
eq("  screen width in physical pixels", r1.screenW, WoW.screenW)
eq("  screen height in physical pixels", r1.screenH, WoW.screenH)
eq("  the UI scale", type(r1.uiScale), "number")

-- The flush gap: SavedVariables reach disk on reload or logout only.
eq("the capture offers a reload", #prompts, 1)
check("  saying why, naming the app (#176)", tostring(prompts[1]):find("AltStable Companion", 1, true) ~= nil, tostring(prompts[1]))
local told = false
for _, line in ipairs(WoW.chatOut) do
    if tostring(line):find("reload", 1, true) then told = true end
end
check("  and says so in chat too", told)
eq("  and reloads nothing by itself - the click does that", WoW.reloaded, 0)
eq("the screenshot format is put back", WoW.cvars.screenshotFormat, "jpeg")

-- A capture that STARTED and was given up tells the auto-capture, so it can
-- offer it again (review of #215); nothing running, nothing to tell.
do
    resetCapture()
    local told = 0
    AltStable.OnPortraitCaptureAbandoned = function() told = told + 1 end
    T.AbandonCapture("x", true)
    eq("abandoning nothing tells no one", told, 0)
    T.Capture()
    T.AbandonCapture("combat", true)
    eq("abandoning a running capture tells the auto-capture", told, 1)
    AltStable.OnPortraitCaptureAbandoned = function() error("boom") end
    T.Capture()
    check("  and a listener that fails does not stop the abandon",
          pcall(T.AbandonCapture, "combat", true) and not T.capturing())
    AltStable.OnPortraitCaptureAbandoned = nil
end

-- An AUTOMATIC capture (#124) asks nothing afterwards: the countdown took it,
-- not a click, and the reload dialog would interrupt someone who did not just
-- ask for a picture. The chat line still says to reload.
do
    resetCapture()
    check("no capture is running before", AltStable.PortraitCapturing() == false)
    T.Capture({ auto = true })
    check("  one is while it runs", AltStable.PortraitCapturing() == true)
    eq("  marked automatic", T.autoRun(), true)
    runChain()
    eq("an automatic capture finishes", #renders(), 2)
    eq("  and offers no reload", #prompts, 0)
    local told = false
    for _, line in ipairs(WoW.chatOut) do
        if tostring(line):find("reload", 1, true) then told = true end
    end
    check("  though chat still says to", told)
    eq("  and the mark does not outlive it", T.autoRun(), nil)
    -- The NEXT capture, by hand, is not automatic because the last one was.
    resetCapture()
    AltStable.CapturePortrait()
    runChain()
    eq("a manual capture after it offers the reload again", #prompts, 1)
end

------------------------------------------------------------
-- TGA or nothing
------------------------------------------------------------
-- JPEG makes the matte read compression noise as coverage, and the converter
-- cannot tell that from a real portrait. The probe warned and carried on; a
-- capture that cannot switch the format now does not happen.

do
    resetCapture()
    local realSet = SetCVar
    SetCVar = function(name, value)
        if name == "screenshotFormat" and value == "tga" then return false end
        return realSet(name, value)
    end
    T.Capture()
    check("a client that refuses TGA gets no capture", not T.capturing())
    eq("  no picture", WoW.screenshots, 0)
    eq("  no record", #renders(), 0)
    eq("  the interface untouched", WoW.uiVisible, true)
    eq("  and the player's format left as it was", WoW.cvars.screenshotFormat, "jpeg")
    SetCVar = realSet
end

------------------------------------------------------------
-- Combat, mid-capture
------------------------------------------------------------

resetCapture()
T.Capture()
local before = T.token()
WoW.combat = true
T.events:GetScript("OnEvent")(T.events, "PLAYER_REGEN_DISABLED")

check("combat abandons the capture", not T.capturing())
check("  and voids every pending callback", T.token() ~= before)
eq("  and the stage is gone at once", T.stage():IsShown(), false)
eq("  and the interface is back", WoW.uiVisible, true)

local shotsBefore = WoW.screenshots
runChain()
eq("  and the abandoned chain takes no pictures", WoW.screenshots, shotsBefore)
eq("  and makes no shutter sound", #WoW.sounds, 0)
eq("  and writes no records", #renders(), 0)
eq("  and offers no reload", #prompts, 0)
WoW.combat = false

------------------------------------------------------------
-- The player takes their interface back
------------------------------------------------------------
-- Alt+Z and Escape both call SetUIVisibility(true). Only setting a flag let the
-- chain run on and photograph the restored interface - and the converter pairs
-- from the records, so the ruined pair stayed eligible.

resetCapture()
T.Capture()
local tokenBefore = T.token()
eq("the interface is hidden while shooting", WoW.uiVisible, false)

SetUIVisibility(true)          -- the player presses Alt+Z

check("restoring the interface abandons the capture", not T.capturing())
check("  and voids every pending callback", T.token() ~= tokenBefore)
eq("  and dismisses the stage immediately", T.stage():IsShown(), false)
eq("  and leaves the interface the player asked for", WoW.uiVisible, true)

local shotsNow = WoW.screenshots
runChain()
eq("  the abandoned chain takes no further pictures", WoW.screenshots, shotsNow)
eq("  and leaves NO record for the converter to find", #renders(), 0)

------------------------------------------------------------
-- Records already written are taken back - driven through the real chain
------------------------------------------------------------
-- A lone shot-1 record is harmless, because a converter only pairs a 1 with a
-- 2; a chain that is abandoned after BOTH shots leaves a complete pair from a
-- capture nobody trusts. An earlier, good capture must survive either way.

local function seedGoodPair()
    AltStablePortraits = { version = 1, renders = {
        { name = "Old Alt", guid = "g0", shot = 1 },
        { name = "Old Alt", guid = "g0", shot = 2 },
    } }
end

for _, case in ipairs({
    { label = "after shot 1", shots = 1 },
    { label = "after shot 2, before it finishes", shots = 2 },
}) do
    resetCapture()
    seedGoodPair()
    T.Capture()
    eq("[" .. case.label .. "] the mark is taken at the start", T.renderMark(), 2)
    runChain(function(_, taken) return #taken >= case.shots end)
    eq("[" .. case.label .. "] this capture has written its records", #renders(), 2 + case.shots)

    T.events:GetScript("OnEvent")(T.events, "PLAYER_DEAD")   -- any way of giving up
    runChain()                                               -- the rest of the chain
    eq("[" .. case.label .. "] abandoning takes back what it wrote", #renders(), 2)
    eq("  and keeps the earlier capture intact", renders()[1] and renders()[1].name, "Old Alt")
    eq("  including its second shot", renders()[2] and renders()[2].shot, 2)
    eq("  and offers no reload for a capture that was thrown away", #prompts, 0)
end

------------------------------------------------------------
-- Abandoning twice is harmless
------------------------------------------------------------
-- Combat and Alt+Z can land in either order, and the watchdog fires regardless.

resetCapture()
T.Capture()
table.insert(AltStablePortraits.renders, { name = "Half", guid = "g2", shot = 1 })
T.AbandonCapture(nil, true)
local after = T.token()
table.insert(AltStablePortraits.renders, { name = "Later", guid = "g3", shot = 1 })
T.AbandonCapture(nil, true)
eq("a second abandon changes nothing", T.token(), after)
check("  and does not eat a record it never wrote",
      #renders() == 1 and renders()[1].name == "Later",
      ("%d record(s)"):format(#renders()))

------------------------------------------------------------
-- The watchdog
------------------------------------------------------------
-- A chain that stops half way - a callback that errors, a timer the client
-- drops - would leave the interface hidden for good. The watchdog is what
-- brings it back, and it has to outlast a capture that goes RIGHT.

do
    resetCapture()
    T.Capture()
    -- Drop every link of the chain except the watchdog, as a hung chain would.
    local wd
    for _, t in ipairs(WoW.timers) do
        if t.delay == T.WATCHDOG then wd = t end
    end
    check("a capture arms a watchdog", wd ~= nil)
    WoW.timers = { wd }
    runChain()
    check("  which abandons a chain that hung", not T.capturing())
    eq("  and gives the interface back", WoW.uiVisible, true)
end

------------------------------------------------------------
-- The stage always goes, even if nothing is in flight
------------------------------------------------------------

resetCapture()
T.Build()
T.stage():Show()
check("the stage can be up with no capture running", not T.capturing())
T.AbandonCapture(nil, false)
eq("  and abandoning still takes it down", T.stage():IsShown(), false)

------------------------------------------------------------
-- The two shots must not share a filename
------------------------------------------------------------
-- The client names screenshots to the second - WoWScrnShot_MMDDYY_HHMMSS.tga -
-- so two shots inside one second are ONE filename and the second overwrites the
-- first. At the original 0.9s gap that happened whenever the clock ticked
-- unkindly: Morvellan Redwater recorded both shots at 02:14:44.

local shutterGap = T.SHOT_DELAY + T.SWAP_DELAY
check("the gap between shutters exceeds one second", shutterGap > 1.0,
      ("%.2fs - two shots can share a filename"):format(shutterGap))
check("  and is not so long the pose can drift", shutterGap < 2.5,
      ("%.2fs"):format(shutterGap))
local worst = 0.999 + shutterGap
check("  so the second shot always lands in a later second",
      math.floor(worst) > math.floor(0.999),
      ("%.3f"):format(worst))

-- The constants agreeing proves nothing if the chain schedules something else.
resetCapture()
T.Capture()
local times = runChain()
check("the first shot waits for the model to stream in",
      times[1] and times[1] >= T.KEY_DELAY - 0.001, tostring(times[1]))
check("the SCHEDULED gap between shutters exceeds one second",
      times[2] and times[1] and (times[2] - times[1]) > 1.0,
      times[2] and ("%.2fs as scheduled"):format(times[2] - times[1]) or "no second shot")
check("  and matches the constants it is built from",
      times[2] and math.abs((times[2] - times[1]) - shutterGap) < 0.001,
      times[2] and ("%.3f vs %.3f"):format(times[2] - times[1], shutterGap) or "-")
check("the watchdog outlasts the whole sequence", T.WATCHDOG > (times[2] or 0) + T.SHOT_DELAY,
      ("%.1f vs %.2f"):format(T.WATCHDOG, times[2] or 0))

------------------------------------------------------------
-- The sheet's camera showcase is not told anything
------------------------------------------------------------
-- It used to be, through a `capturing` flag that made the showcase ignore
-- every hide of the sheet for the whole capture - including a real close, which
-- left the camera showcase running with no window (#89 review). The sheet now
-- tells its parent's hide from a close by itself; that is pinned in
-- test_sheetui against the REAL showcase, which this file does not load.

------------------------------------------------------------
-- The blackout has to cover what somebody lifted out of UIParent
------------------------------------------------------------
-- The showcase reparents the sheet and GameTooltip out from under UIParent so
-- hiding the game UI does not take them with it. Every portrait taken with the
-- sheet's capture button was once a picture of the sheet, tooltip included.

do
    local sheet = CreateFrame("Frame", "AltStableSheet", UIParent)
    check("a named frame is reachable by that name", _G["AltStableSheet"] == sheet)
    sheet:SetParent(nil)
    sheet:Show()
    sheet:SetAlpha(1)

    GameTooltip:SetParent(nil)
    GameTooltip:Show()
    GameTooltip:SetAlpha(1)

    resetCapture()
    T.ShowUI()
    UIParent:Show()
    check("the interface starts up", UIParent:IsShown())

    local toastClosed
    AltStable.CloseLiftedToast = function() toastClosed = true end
    check("the blackout reports success", T.HideUI())
    AltStable.CloseLiftedToast = nil
    check("  a lifted toast is closed", toastClosed)
    check("  UIParent is down", UIParent:IsShown() == false)
    eq("  and the lifted sheet is invisible too", sheet:GetAlpha(), 0)
    eq("  as is the lifted tooltip", GameTooltip:GetAlpha(), 0)

    T.ShowUI()
    eq("restoring brings the sheet back", sheet:GetAlpha(), 1)
    eq("  and the tooltip", GameTooltip:GetAlpha(), 1)
    check("  and the interface", UIParent:IsShown())

    -- The alpha that was THERE, not a hardcoded 1.
    sheet:SetAlpha(0.6)
    T.HideUI()
    eq("a translucent sheet still goes fully invisible", sheet:GetAlpha(), 0)
    T.ShowUI()
    eq("  and comes back at the alpha it had", sheet:GetAlpha(), 0.6)
    sheet:SetAlpha(1)

    T.HideUI()
    T.ShowUI()
    T.ShowUI()                       -- again, as an abandoned capture would
    eq("a second restore is harmless", sheet:GetAlpha(), 1)

    -- A sheet still under UIParent is already covered, and left alone.
    sheet:SetParent(UIParent)
    T.HideUI()
    check("a sheet still under UIParent is not collected", (function()
        for _, e in ipairs(T.strays() or {}) do
            if e.frame == sheet then return false end
        end
        return true
    end)())
    eq("  and its alpha is left alone", sheet:GetAlpha(), 1)
    T.ShowUI()
    sheet:SetParent(nil)

    -- Alt+Z mid-capture, through a REAL capture: the hook clears uiHidden on
    -- the spot, so a restore keyed off uiHidden would leave the sheet at 0.
    resetCapture()
    T.Capture()
    check("a capture is running", T.capturing())
    eq("  and the sheet went invisible with the interface", sheet:GetAlpha(), 0)
    SetUIVisibility(true)
    check("  which Alt+Z abandons", not T.capturing())
    eq("Alt+Z mid-capture still gives the sheet back", sheet:GetAlpha(), 1)

    -- The fallback blackout, on a client with no SetUIVisibility.
    do
        local realSetUIVisibility = SetUIVisibility
        SetUIVisibility = nil
        UIParent:Show()
        check("the fallback blackout reports success", T.HideUI())
        check("  UIParent is down", UIParent:IsShown() == false)
        eq("  and it covers the lifted sheet too", sheet:GetAlpha(), 0)
        T.ShowUI()
        eq("  restoring brings it back", sheet:GetAlpha(), 1)
        SetUIVisibility = realSetUIVisibility
    end

    -- The tooltip, HIDDEN when the capture starts - which is how the capture
    -- leaves it - and then shown by the cursor resting on the invisible sheet.
    -- It draws above the stage, so it must be neither visible nor opaque.
    resetCapture()
    GameTooltip:SetAlpha(1)
    GameTooltip:Show()
    T.Capture()
    eq("the lifted tooltip is dimmed even though the capture hid it first",
       GameTooltip:GetAlpha(), 0)
    GameTooltip:Show()                     -- a row hovered mid-capture
    check("  and a tooltip raised mid-capture is taken straight down",
          not GameTooltip:IsShown())
    runChain()
    eq("  and its alpha is given back afterwards", GameTooltip:GetAlpha(), 1)
    GameTooltip:Show()
    check("  after which it shows normally", GameTooltip:IsShown())

    -- A CLOSED sheet is not collected.
    sheet:Hide()
    T.HideUI()
    check("a closed sheet is not collected", (function()
        for _, e in ipairs(T.strays() or {}) do
            if e.frame == sheet then return false end
        end
        return true
    end)())
    T.ShowUI()

    GameTooltip:SetParent(UIParent)
end

------------------------------------------------------------
-- The interface stays off if that is how we found it
------------------------------------------------------------
-- With the sheet open, the showcase has already hidden the game UI; so has a
-- player who pressed Alt+Z first. Neither wants a capture to bring it back.

do
    resetCapture()
    SetUIVisibility(false)
    T.Capture()
    check("a capture starts with the interface already hidden", T.capturing())
    runChain()
    eq("  and leaves it hidden afterwards", WoW.uiVisible, false)
    SetUIVisibility(true)
end

------------------------------------------------------------
-- Never borrow an alpha somebody else is still animating
------------------------------------------------------------
-- The sheet's opening fade owns its alpha for 0.22 seconds. A capture starting
-- inside the fade saved the mid-fade value and wrote it back afterwards over a
-- sheet the fade had finished - shown, and completely invisible.

do
    resetCapture()
    local sheet = _G["AltStableSheet"]
    sheet:SetParent(nil)
    sheet:Show()
    sheet:SetAlpha(0)
    local finished = false
    local realFinish = AltStable.FinishOpenAnimation
    AltStable.FinishOpenAnimation = function()
        finished = true
        sheet:SetAlpha(1)
        return true
    end

    T.HideUI()
    check("the capture asks for the fade to be settled first", finished)
    eq("  and the sheet is blacked out for the shot", sheet:GetAlpha(), 0)
    T.ShowUI()
    eq("  and comes back at the alpha the fade settled on", sheet:GetAlpha(), 1)

    AltStable.FinishOpenAnimation = nil
    sheet:SetAlpha(1)
    check("without the function it still works", pcall(function() T.HideUI() end))
    T.ShowUI()
    eq("  and the alpha round-trips", sheet:GetAlpha(), 1)

    AltStable.FinishOpenAnimation = realFinish
    sheet:Hide()
end

------------------------------------------------------------
-- Our own prompts are out from under UIParent too (#199)
------------------------------------------------------------
-- A copy box or a sync question left open must not be matted into the shot,
-- and must not be HIDDEN either: its OnHide answers the prompt.
do
    resetCapture()
    for _, name in ipairs({ "AltStableCopyPrompt", "AltStableForgetPrompt", "AltStableSyncAskPrompt" }) do
        local f = _G[name] or CreateFrame("Frame", name, nil)
        f:Show()
        f:SetAlpha(1)
        T.HideUI()
        eq(name .. " is blacked out for the shot", f:GetAlpha(), 0)
        check("  without being hidden", f:IsShown())
        T.ShowUI()
        eq("  and comes back afterwards", f:GetAlpha(), 1)
        f:Hide()
    end
end

------------------------------------------------------------
-- Dead, in a dungeon, or moving: refused from every entry point
------------------------------------------------------------

do
    resetCapture()
    WoW.dead = true
    T.Capture()
    check("a capture is refused while dead", not T.capturing())
    eq("  and nothing was photographed", WoW.screenshots, 0)
    check("  and the reason is available to ask for", AltStable.PortraitBlockedReason() ~= nil)
    WoW.dead = false
    eq("alive and standing still, nothing blocks it", AltStable.PortraitBlockedReason(), nil)

    for _, kind in ipairs({ "party", "raid", "pvp", "arena", "scenario", "something-new" }) do
        WoW.instanceType = kind
        T.Capture()
        check("refused inside a " .. kind, not T.capturing())
    end
    WoW.instanceType = "none"

    WoW.speed = 7
    T.Capture()
    check("refused while running", not T.capturing())
    WoW.speed, WoW.falling = 0, true
    T.Capture()
    check("  and while falling", not T.capturing())
    WoW.falling = false
    eq("none of them took a picture", WoW.screenshots, 0)
end

------------------------------------------------------------
-- /alts portrait, through Core's dispatcher
------------------------------------------------------------
-- The dispatcher splits "<cmd> <target>" with ParseSlashArgs, so the
-- subcommand arrives as `target` - "facing 25" is one argument, not two.

do
    resetCapture()
    SlashCmdList["ALTSTABLE"]("portrait")
    check("/alts portrait starts a capture", T.capturing())
    SlashCmdList["ALTSTABLE"]("portrait cancel")
    check("/alts portrait cancel abandons it", not T.capturing())
    eq("  giving the interface back", WoW.uiVisible, true)

    WoW.chatOut = {}
    SlashCmdList["ALTSTABLE"]("portrait cancel")
    check("cancel with nothing running says so",
          tostring(WoW.chatOut[#WoW.chatOut]):find("nothing to cancel", 1, true) ~= nil,
          tostring(WoW.chatOut[#WoW.chatOut]))

    SlashCmdList["ALTSTABLE"]("portrait facing 25")
    eq("/alts portrait facing 25 turns the character", AltStablePortraits.facing, 25)
    eq("  and makes a store that says its version", AltStablePortraits.version, 1)
    SlashCmdList["ALTSTABLE"]("portrait FACING -10")
    eq("  any case, either way round", AltStablePortraits.facing, -10)

    SlashCmdList["ALTSTABLE"]("portrait preview")
    check("/alts portrait preview shows the stage", T.stage():IsShown())
    check("  without capturing", not T.capturing())
    eq("  or touching the interface", WoW.uiVisible, true)
    T.AbandonCapture(nil, false)

    WoW.chatOut = {}
    SlashCmdList["ALTSTABLE"]("portrait nonsense")
    check("anything else prints the usage",
          tostring(WoW.chatOut[#WoW.chatOut]):find("usage", 1, true) ~= nil,
          tostring(WoW.chatOut[#WoW.chatOut]))

    WoW.chatOut = {}
    SlashCmdList["ALTSTABLE"]("update-reference")
    eq("the retired update-reference takes no picture", WoW.screenshots, 0)
    check("  and does not start a capture", not T.capturing())

    resetCapture()
    eq("AltStable.CapturePortrait answers for the capture", AltStable.CapturePortrait(), true)
    check("  and starts it", T.capturing())
    T.AbandonCapture(nil, true)
end

------------------------------------------------------------
-- Review round on #125
------------------------------------------------------------

-- A reload or logout inside the three seconds: screenshotFormat is a SAVED
-- CVar, and the timer chain that puts it back dies with the Lua state.
do
    resetCapture()
    T.Capture()
    eq("mid-capture, screenshots are TGA", WoW.cvars.screenshotFormat, "tga")
    T.events:GetScript("OnEvent")(T.events, "PLAYER_LOGOUT")
    eq("a reload or logout puts the player's format back", WoW.cvars.screenshotFormat, "jpeg")
    check("  the capture listens for it at all", T.events:IsEventRegistered("PLAYER_LOGOUT"))
    T.AbandonCapture(nil, true)
end

-- No preview over a capture: re-posing unfreezes the model and repaints the
-- backdrop between the two shots, and the pair would still be recorded.
do
    resetCapture()
    T.Capture()
    T.Preview()
    check("a preview asked for mid-capture is refused", not T.previewing())
    local times = runChain()
    eq("  and the capture still takes its two shots", #times, 2)

    WoW.combat = true
    T.Preview()
    check("no preview in combat", not T.previewing())
    WoW.combat = false
end

-- A preview closed by combat stays closed: `facing` used to bring it back.
do
    resetCapture()
    T.Preview()
    check("a preview is up", T.previewing() and T.stage():IsShown())
    T.events:GetScript("OnEvent")(T.events, "PLAYER_REGEN_DISABLED")
    check("  combat takes it down", not T.stage():IsShown())
    check("  and ends it", not T.previewing())
    SlashCmdList["ALTSTABLE"]("portrait facing 30")
    check("  so turning the character does not bring it back", not T.stage():IsShown())
    check("  nor leaves the stage taking the mouse", not T.stage():IsMouseEnabled())
end

-- Unit numbers can be secret on this client, and a comparison on one throws.
do
    resetCapture()
    local realSpeed, realSex, realLevel = GetUnitSpeed, UnitSex, UnitLevel
    GetUnitSpeed = function() return WoW.secret(7) end
    UnitSex = function() return WoW.secret(3) end
    UnitLevel = function() return WoW.secret(60) end
    local ok, err = pcall(T.Capture)
    check("a secret speed does not break the capture", ok, tostring(err))
    check("  and unknown speed is not treated as moving", T.capturing())
    runChain()
    local r = renders()[1] or {}
    eq("a secret sex is stored as unknown, not as a secret", r.sex, nil)
    eq("  and so is a secret level", r.level, nil)
    GetUnitSpeed, UnitSex, UnitLevel = realSpeed, realSex, realLevel
end

-- A store written by a NEWER AltStable is neither relabelled nor added to.
do
    resetCapture()
    AltStablePortraits = { version = 2, renders = { { shot = 1, future = true } } }
    T.Capture()
    check("a capture into a newer store is refused", not T.capturing())
    eq("  the store keeps its version", AltStablePortraits.version, 2)
    eq("  and its records", #AltStablePortraits.renders, 1)
    SlashCmdList["ALTSTABLE"]("portrait facing 10")
    eq("  and setting the facing does not relabel it either", AltStablePortraits.version, 2)
end

-- The retired command says where it went instead of opening the sheet.
do
    resetCapture()
    local opened = 0
    local realOpen = AltStable.EnsureSheetVisible
    AltStable.EnsureSheetVisible = function() opened = opened + 1 end
    SlashCmdList["ALTSTABLE"]("update-reference")
    AltStable.EnsureSheetVisible = realOpen
    check("/alts update-reference names its replacement",
          tostring(WoW.chatOut[#WoW.chatOut]):find("/alts portrait", 1, true) ~= nil,
          tostring(WoW.chatOut[#WoW.chatOut]))
    eq("  and does not fall through to opening the sheet", opened, 0)
end

------------------------------------------------------------
-- The stubs have to model the thing being fixed
------------------------------------------------------------

do
    -- MEASURED on 1.60.1.70009: 56658 alive and 56658 as a ghost.
    WoW.dead = false
    local alive = C_PlayerInfo.GetDisplayID()
    WoW.dead = true
    local ghost = C_PlayerInfo.GetDisplayID()
    WoW.dead = false
    eq("dying does not change the display id", ghost, alive)

    -- Screen size: physical and UI units are different numbers on purpose.
    local pw = GetPhysicalScreenSize()
    check("physical and UI screen widths differ in the stubs", pw ~= GetScreenWidth())
end

------------------------------------------------------------
-- Is a new capture due? (#128)
------------------------------------------------------------

local GUID = WoW.player.guid
local function wear(slots)
    WoW.equipped = {}
    for slot, id in pairs(slots) do WoW.equipped[slot] = "|Hitem:" .. id .. "::|h[x]|h" end
end
local function pair(look, guid)
    AltStablePortraits = { version = 1, renders = {
        { guid = guid or GUID, shot = 1, epoch = 100, look = look },
        { guid = guid or GUID, shot = 2, epoch = 101, look = look },
    } }
end

resetCapture()
AltStableCutoutManifest = nil
T.ResetStatus()
wear({ [5] = 100, [7] = 200, [2] = 300 })
local look = T.CurrentLook()
check("the look covers the shown slots", look and look:find("5:100", 1, true) and look:find("7:200", 1, true), look)
check("  and not the neck (invisible in a portrait)", look and not look:find("2:300", 1, true), look)
check("  an empty slot reads as 0", look and look:find("1:0", 1, true), look)
check("  and never a comma - the converter's reader stops at one", look and not look:find(",", 1, true))
wear({ [5] = 100, [7] = 200, [2] = 999, [11] = 5, [18] = 77 })
eq("a new ring, neck or ranged-slot relic does not change the look", T.CurrentLook(), look)
wear({})
eq("nothing readable at all (inventory not loaded yet) is 'cannot tell', not 'naked'", T.CurrentLook(), nil)
wear({ [1] = 10, [5] = 100 })
-- Hidden or shown comes from the record, as Drawn.lua read it (#485), not
-- from ShowingHelm(), which says hidden for everything on Forever.
AltStableDB = type(AltStableDB) == "table" and AltStableDB or {}
AltStableDB[GUID] = AltStableDB[GUID] or { guid = GUID }
local realShowingHelm = ShowingHelm
ShowingHelm = function() return false end
check("ShowingHelm saying hidden no longer hides the helm", (T.CurrentLook() or ""):find("1:10", 1, true), T.CurrentLook())
AltStableDB[GUID].hidehelm = 1
check("a hidden helm is marked hidden, not its item", (T.CurrentLook() or ""):find("1:h", 1, true), T.CurrentLook())
AltStableDB[GUID].hidehelm = 0
check("  0 is shown", (T.CurrentLook() or ""):find("1:10", 1, true), T.CurrentLook())
AltStableDB[GUID].hidecloak = 1
wear({ [1] = 10, [5] = 100, [15] = 20 })
check("  the cloak the same way", (T.CurrentLook() or ""):find("15:h", 1, true), T.CurrentLook())
wear({ [1] = 10, [5] = 100 })
check("  but an empty back stays empty, hidden or not", (T.CurrentLook() or ""):find("15:0", 1, true), T.CurrentLook())
AltStableDB[GUID].hidehelm, AltStableDB[GUID].hidecloak = nil, nil
ShowingHelm = realShowingHelm
-- At a shutter the posed stage says it (Codex review of #498): what is in the
-- picture, even while the record has no reading yet.
local realDrawn = AltStable.Drawn
AltStable.Drawn = { SlotHidden = function(m, slot) return m.hidden[slot] end }
wear({ [1] = 10, [5] = 100, [15] = 20 })
local stage = { hidden = { [1] = true, [15] = false } }
local staged = T.CurrentLook(stage) or ""
check("the stage's hidden helm is in the capture's look", staged:find("1:h", 1, true), staged)
check("  its shown cloak too", staged:find("15:20", 1, true), staged)
AltStableDB[GUID].hidecloak = 1
staged = T.CurrentLook(stage) or ""
check("  the stage wins over the record", staged:find("15:20", 1, true), staged)
staged = T.CurrentLook({ hidden = {} }) or ""
check("  a stage that can't say falls back to the record", staged:find("15:h", 1, true), staged)
AltStableDB[GUID].hidecloak = nil
AltStable.Drawn = realDrawn
wear({ [1] = 10, [5] = 100 })
local realInv = GetInventoryItemID
GetInventoryItemID = function() error("boom") end
eq("a failing inventory read is 'cannot tell', never an error", T.CurrentLook(), nil)
GetInventoryItemID = realInv
wear({ [5] = 100, [7] = 200, [2] = 300 })

local st = T.PortraitStatus()
eq("no portrait and no capture: missing", st.reason, "missing")
eq("  which is due", st.due, true)
eq("  and carries what is worn, for the auto-capture's skip (#124)", st.look, T.CurrentLook())

pair(look)
st = T.PortraitStatus()
eq("captured, not converted: pending", st.reason, "pending")
eq("  which is NOT due - it is done, and waits for the converter", st.due, false)

AltStableCutoutManifest = { [GUID] = { file = "x.tga", w = 1, h = 1, texw = 1, texh = 1 } }
st = T.PortraitStatus()
eq("a portrait and the same gear: nothing to do", st.reason, "none")
eq("  not due", st.due, false)

wear({ [5] = 101, [7] = 200 })
st = T.PortraitStatus()
eq("the chest changed since the capture: changed", st.reason, "changed")
eq("  due", st.due, true)
eq("  naming the slot", table.concat(st.changedSlots, ","), "Chest")

-- The companion keeps this portrait from the armory (#301): the render shows the
-- new look on its own, so a gear change asks for no capture.
AltStableCutoutManifest[GUID].armory = true
local levelBefore = WoW.level
WoW.level = 9
eq("below level 10 (no armory render) the flag is not believed: changed", T.PortraitStatus().reason, "changed")
WoW.level = WoW.secret(60)
eq("  nor with the level unreadable", T.PortraitStatus().reason, "changed")
WoW.level = 10
st = T.PortraitStatus()
eq("the same change at level 10, with the armory keeping the portrait: nothing to do", st.reason, "none")
eq("  not due (no glow, no auto-capture toast)", st.due, false)
AltStableCutoutManifest[GUID].armory = "yes"
eq("  only a real true counts (a malformed field still asks)", T.PortraitStatus().reason, "changed")
AltStableCutoutManifest[GUID].armory = true
-- The newer capture shows the old look too: the look check is what is skipped,
-- not the converter's.
AltStablePortraits.renders[#AltStablePortraits.renders + 1] = { guid = GUID, shot = 1, epoch = 900, look = look }
AltStablePortraits.renders[#AltStablePortraits.renders + 1] = { guid = GUID, shot = 2, epoch = 901, look = look }
AltStableCutoutManifest[GUID].epoch = 10
eq("  a newer capture waiting for the converter is still pending", T.PortraitStatus().reason, "pending")
AltStableCutoutManifest[GUID].armory = nil
eq("  and without the armory, that same state asks for a capture", T.PortraitStatus().reason, "changed")
WoW.level = levelBefore
AltStableCutoutManifest = { [GUID] = { file = "x.tga", w = 1, h = 1, texw = 1, texh = 1 } }
pair(look)

-- A capture from before looks were recorded never reads as changed.
pair(nil)
st = T.PortraitStatus()
eq("a capture with no look is never 'changed'", st.reason, "none")

-- "Changed" is a SLOT that differs, not two strings: a look stored by another
-- version of this code (a different slot list) is not a change in itself.
pair("1:0;3:0;4:0;5:101;6:0;7:200;8:0;9:0;10:0;15:0;16:0;17:0;18:555;19:0")
eq("a stored look with an extra slot, same gear, is not 'changed'", T.PortraitStatus().reason, "none")

-- Showing or hiding the helm is a change the portrait would show.
wear({ [1] = 10, [5] = 101, [7] = 200 })
pair(T.CurrentLook())
AltStableDB[GUID].hidehelm = 1
st = T.PortraitStatus()
eq("hiding the helm since the capture: changed", st.reason, "changed")
eq("  on the Head", table.concat(st.changedSlots, ","), "Head")
wear({ [1] = 11, [5] = 101, [7] = 200 })
pair(T.CurrentLook())
wear({ [1] = 12, [5] = 101, [7] = 200 })
eq("swapping a helm that stays hidden is not a change", T.PortraitStatus().reason, "none")
AltStableDB[GUID].hidehelm = nil

-- A capture from before #485 (no drawnLook) says `h` for every worn helm and
-- cloak: that `h` against an item worn now meant nothing (#575).
wear({ [1] = 10, [5] = 101, [7] = 200, [15] = 20 })
pair("1:h;5:101;7:200;15:h")
eq("a pre-#485 capture's h on a helm and cloak shown now: not a change (#575)", T.PortraitStatus().reason, "none")
wear({ [1] = 11, [5] = 101, [7] = 200, [15] = 20 })
eq("  nor with another helm worn under it", T.PortraitStatus().reason, "none")
-- The rule turns on the missing drawnLook: a real h without one (a dev build
-- between #485 and #497, a drawn look nobody could read) reads the same way,
-- and a helm shown since goes unseen. The accepted cost (Codex review of #581).
AltStablePortraits.renders[1].epoch, AltStablePortraits.renders[2].epoch = os.time(), os.time() + 1
st = T.PortraitStatus()
check("  a capture with a real h and no drawnLook, taken after #485: the helm shown since goes unseen",
      st.due == false and #st.changedSlots == 0, st.reason)
pair("1:h;5:101;7:200;15:h")
wear({ [5] = 101, [7] = 200, [15] = 20 })
st = T.PortraitStatus()
eq("  the helm taken off since: changed", st.reason, "changed")
eq("    on the Head", table.concat(st.changedSlots, ","), "Head")
wear({ [1] = 10, [5] = 101, [7] = 200 })
st = T.PortraitStatus()
eq("  the cloak taken off since: changed", st.reason, "changed")
eq("    on the Back", table.concat(st.changedSlots, ","), "Back")
wear({ [1] = 10, [5] = 102, [7] = 200, [15] = 20 })
st = T.PortraitStatus()
eq("  another slot still counts", table.concat(st.changedSlots, ","), "Chest")
pair("1:10;5:101;7:200;15:20")
wear({ [1] = 10, [5] = 101, [7] = 200, [15] = 20 })
AltStableDB[GUID].hidecloak = 1
st = T.PortraitStatus()
eq("  an item in the capture, hidden since: still changed", table.concat(st.changedSlots, ","), "Back")
AltStableDB[GUID].hidecloak = nil

-- Inventory not readable yet: no verdict about the look.
wear({})
eq("with the look unreadable, an existing capture is not 'changed'", T.PortraitStatus().reason, "none")
wear({ [5] = 101, [7] = 200 })

-- A capture taken THIS session cannot be in the manifest loaded at startup,
-- whatever older portrait the character has.
T.SetSessionStart(50)
AltStablePortraits = { version = 1, renders = {
    { guid = GUID, shot = 1, epoch = 100, look = T.CurrentLook() },
    { guid = GUID, shot = 2, epoch = 101, look = T.CurrentLook() } } }
eq("a fresh capture with an older portrait on file is pending", T.PortraitStatus().reason, "pending")

-- Across the reload the capture asks for (Codex review of #134): the capture
-- is no longer "this session", and the old portrait is still in the manifest.
-- The entry says which capture it was made from, so it stays pending...
T.SetSessionStart(200)
AltStableCutoutManifest = { [GUID] = { file = "x.tga", w = 1, h = 1, texw = 1, texh = 1, epoch = 40 } }
eq("after a reload, a replacement not yet converted is still pending", T.PortraitStatus().reason, "pending")
-- ...until the converter's entry names this capture (its first shot).
AltStableCutoutManifest[GUID].epoch = 100
eq("once converted from this capture, nothing is pending", T.PortraitStatus().reason, "none")
AltStableCutoutManifest[GUID].epoch = 101
eq("  also when a converter recorded the second shot's epoch", T.PortraitStatus().reason, "none")
-- An entry from before `epoch` can only be judged by the session, as before.
AltStableCutoutManifest[GUID].epoch = nil
eq("an entry without an epoch, after a reload: the old reading (none)", T.PortraitStatus().reason, "none")
T.SetSessionStart(50)
eq("  and within the session: pending", T.PortraitStatus().reason, "pending")
AltStableCutoutManifest = { [GUID] = { file = "x.tga", w = 1, h = 1, texw = 1, texh = 1 } }
T.SetSessionStart(1700000000)

-- An abandoned half says nothing: only a complete pair counts.
AltStableCutoutManifest = nil
AltStablePortraits = { version = 1, renders = { { guid = GUID, shot = 1, epoch = 5, look = "x" } } }
eq("a lone first shot is not a capture", T.PortraitStatus().reason, "missing")
AltStablePortraits = { version = 1, renders = {
    { guid = GUID, shot = 1, epoch = 5, look = "x" }, { guid = GUID, shot = 1, epoch = 9, look = "x" } } }
eq("  nor are two first shots in a row (two abandoned captures)", T.PortraitStatus().reason, "missing")
-- Someone else's capture is not ours.
pair(look, "Player-other")
eq("another character's capture does not count", T.PortraitStatus().reason, "missing")

-- The Roster's identity rules (Core's CutoutFor): GUID first, then the name,
-- refused when the name's entry names another GUID.
local slugged = AltStable.CutoutSlug("Example Surname")
AltStablePortraits = nil
AltStableCutoutManifest = { [slugged] = { file = "x.tga" } }
eq("a legacy name-keyed portrait counts", T.PortraitStatus().reason, "none")
AltStableCutoutManifest = { [slugged] = { file = "x.tga", guid = "Player-someone-else" } }
eq("  unless it names another character", T.PortraitStatus().reason, "missing")
AltStableCutoutManifest = { [GUID] = { file = "" } }
eq("an entry with no file is no portrait", T.PortraitStatus().reason, "missing")


-- Notified on a change, once.
AltStableCutoutManifest = nil
AltStablePortraits = nil
T.ResetStatus()
local seen = {}
local realUpdated = AltStable.PortraitStatusUpdated
AltStable.PortraitStatusUpdated = function(s) seen[#seen + 1] = s.reason end
AltStable.RefreshPortraitStatus()
AltStable.RefreshPortraitStatus()
eq("a refresh with nothing new notifies once", table.concat(seen, ","), "missing")
pair(T.CurrentLook())
AltStable.RefreshPortraitStatus()
eq("  and again when the answer changes", table.concat(seen, ","), "missing,pending")
-- A different item in the SAME changed slot is a different answer: the
-- auto-capture skips a look, so chest C after a skipped chest B must be heard.
do
    local base = {}
    for slot, id in pairs({ [5] = 100, [7] = 200 }) do base[slot] = id end
    wear(base)
    pair(T.CurrentLook())
    AltStableCutoutManifest = { [GUID] = { file = "x.tga", w = 1, h = 1, texw = 1, texh = 1, epoch = 1 } }
    seen = {}
    local looks = {}
    local realLook = AltStable.PortraitLookChanged
    AltStable.PortraitLookChanged = function(s) looks[#looks + 1] = s.look end
    T.ResetStatus()
    AltStable.RefreshPortraitStatus()
    wear({ [5] = 101, [7] = 200 })
    AltStable.RefreshPortraitStatus()
    wear({ [5] = 102, [7] = 200 })
    AltStable.RefreshPortraitStatus()
    AltStable.RefreshPortraitStatus()
    -- The PUBLIC signal does not fire for it: GetPortraitStatus() answers the
    -- same, and PortraitStatusChanged is documented as firing only when it
    -- would answer differently (review of #215).
    eq("  a second item in the same changed slot is not a public change",
       table.concat(seen, ","), table.concat({ seen[1], "changed" }, ","))
    -- But the auto-capture hears it, once: it skips a LOOK (#124).
    eq("  the look hook hears it, once", #looks, 1)
    check("  with the new look", (looks[1] or ""):find("5:102", 1, true) ~= nil, tostring(looks[1]))
    AltStable.PortraitLookChanged = realLook
    AltStableCutoutManifest = nil
end
AltStable.PortraitStatusUpdated = realUpdated

-- Gear changes are coalesced, then re-evaluated.
seen = {}
AltStable.PortraitStatusUpdated = function(s) seen[#seen + 1] = s.reason end
T.ResetStatus()
WoW.timers = {}
local onEvent = T.events:GetScript("OnEvent")
onEvent(T.events, "PLAYER_EQUIPMENT_CHANGED")
onEvent(T.events, "PLAYER_EQUIPMENT_CHANGED")
eq("a burst of gear changes schedules one look", #WoW.timers, 1)
WoW.flushTimers()
eq("  which re-evaluates", #seen, 1)
AltStable.PortraitStatusUpdated = realUpdated

-- A real capture records the look it photographed.
resetCapture()
wear({ [5] = 4242 })
local realRefreshStatus = AltStable.RefreshPortraitStatus
AltStable.RefreshPortraitStatus = function() end   -- Finish calls it; not under test here
T.Capture()
runChain()
local newest = renders()[#renders()]
check("a capture records the look it photographed", newest and newest.look and newest.look:find("5:4242", 1, true),
      newest and tostring(newest.look))

-- Hidden or shown at the shutter comes from the posed stage (#485, Codex
-- review of #498), even with the record saying otherwise.
resetCapture()
wear({ [1] = 10, [5] = 4242 })
AltStableDB = type(AltStableDB) == "table" and AltStableDB or {}
AltStableDB[GUID] = AltStableDB[GUID] or { guid = GUID }
AltStableDB[GUID].hidehelm = 0
local realDrawnStage, asked = AltStable.Drawn, nil
AltStable.Drawn = { SlotHidden = function(m, slot) asked = m; return slot == 1 end }
T.Capture()
runChain()
newest = renders()[#renders()]
check("the shutter reads the helm from the stage", newest and newest.look and newest.look:find("1:h", 1, true),
      newest and tostring(newest.look))
check("  the stage's model, not some other", asked ~= nil and asked.GetObjectType ~= nil)
AltStable.Drawn = realDrawnStage
AltStableDB[GUID].hidehelm = nil

-- #497: the capture also records what it DREW and in which saved outfit, and
-- the status compares that, within one outfit.
do
    local outfitNow, nowLook = 2, { [3] = 271754, [5] = 4242, [9] = "h", [4] = 16060 }
    AltStable.Drawn = {
        SlotValue = function(m, slot) return m.drawn and m.drawn[slot] end,
        SlotHidden = function() return nil end,
        Current = function() return { look = nowLook, outfit = outfitNow } end,
        ActiveOutfit = function() return outfitNow end,
    }
    resetCapture()
    wear({ [3] = 4197, [5] = 4242, [9] = 300 })
    T.Capture()
    runChain()
    local shot = renders()[#renders()]
    check("a capture records the drawn look", shot and shot.drawnLook
          and shot.drawnLook:find("3:271754", 1, true) and shot.drawnLook:find("9:h", 1, true),
          shot and tostring(shot.drawnLook))
    check("  the shirt too", shot and shot.drawnLook and shot.drawnLook:find("4:16060", 1, true))
    eq("  and the outfit", shot and shot.outfit, 2)
    check("  the equipped look stays as it was, for an older Companion",
          shot and shot.look and shot.look:find("3:4197", 1, true), shot and tostring(shot.look))
    local d = T.CurrentDrawnLook({ drawn = { [3] = 111 } }) or ""
    check("the stage's value wins at the shutter", d:find("3:111", 1, true) and d:find("5:4242", 1, true), d)

    AltStableCutoutManifest = { [GUID] = { file = "x.tga", w = 1, h = 1, texw = 1, texh = 1 } }
    pair("3:4197;5:4242")
    local function withDrawn(drawnLook, outfitThen)
        for _, r in ipairs(AltStablePortraits.renders) do r.drawnLook, r.outfit = drawnLook, outfitThen end
    end
    withDrawn("3:271754;5:4242;9:h", 2)
    eq("the same drawn look in the same outfit: nothing to do", T.PortraitStatus().reason, "none")
    nowLook[3] = 999
    local st = T.PortraitStatus()
    eq("a transmog changed in the same outfit: changed", st.reason, "changed")
    eq("  on the shoulders", table.concat(st.changedSlots, ","), "Shoulder")
    outfitNow = 1
    eq("another outfit (a situational switch): no verdict", T.PortraitStatus().reason, "none")
    outfitNow = 2
    local due1 = T.PortraitStatus().dueLook
    nowLook[3] = 888
    local due2 = T.PortraitStatus().dueLook
    check("a due drawn look names the outfit and the look", due1 and due1:find("^o2|") and due1:find("3:999", 1, true),
          tostring(due1))
    check("  a second transmog of the same slot is another due look", due2 and due2 ~= due1, tostring(due2))
    local heard, realHook = 0, AltStable.PortraitLookChanged
    AltStable.PortraitLookChanged = function() heard = heard + 1 end
    realRefreshStatus()
    local before = heard
    nowLook[3] = 777
    realRefreshStatus()
    check("  and the auto-capture hears it (same slots changed)", heard > before)
    AltStable.PortraitLookChanged = realHook
    nowLook[3] = 888
    nowLook[3] = 999
    outfitNow = 1
    outfitNow = 2
    nowLook[3] = 271754
    wear({ [3] = 5555, [5] = 4242, [9] = 300 })
    eq("new shoulders under the same transmog: still current", T.PortraitStatus().reason, "none")
    withDrawn("1:h;3:271754;5:4242;9:h", 2)
    nowLook[1] = 5050
    st = T.PortraitStatus()
    eq("an h in a drawnLook is compared: a helm shown since is a change (#575)", st.reason, "changed")
    eq("  on the Head", table.concat(st.changedSlots, ","), "Head")
    nowLook[1] = nil
    withDrawn(nil, nil)
    eq("a capture without a drawn look: the equipped compare, as before", T.PortraitStatus().reason, "changed")
    AltStable.Drawn = realDrawnStage
end

-- Capture's helpers are locals: a missing forward declaration would either
-- throw (a nil global at the call) or leak a global. Neither may happen.
check("Capture leaks no global PortraitStatus or GlowForCombat",
      rawget(_G, "PortraitStatus") == nil and rawget(_G, "GlowForCombat") == nil)

-- The combat events, with the sheet's glow in place: they must run (an
-- undeclared helper threw at every pull), and must SAY combat rather than ask -
-- InCombatLockdown() is still false at PLAYER_REGEN_DISABLED.
local glowCalls = {}
local realGlow = AltStable.UpdateCaptureGlow
AltStable.UpdateCaptureGlow = function(status, inCombat) glowCalls[#glowCalls + 1] = { status = status, inCombat = inCombat } end
WoW.combat = false
local okDis, errDis = pcall(onEvent, T.events, "PLAYER_REGEN_DISABLED")
check("combat starting with the glow in place raises nothing", okDis, tostring(errDis))
eq("  and tells the glow it is combat, though the lockdown has not begun", glowCalls[1] and glowCalls[1].inCombat, true)
local okEn, errEn = pcall(onEvent, T.events, "PLAYER_REGEN_ENABLED")
check("combat ending raises nothing", okEn, tostring(errEn))
eq("  and tells the glow combat is over", glowCalls[2] and glowCalls[2].inCombat, false)
AltStable.UpdateCaptureGlow = realGlow

-- One pending look per loading screen burst, not one per zone.
WoW.timers = {}
onEvent(T.events, "PLAYER_ENTERING_WORLD")
onEvent(T.events, "PLAYER_ENTERING_WORLD")
eq("two loading screens schedule one look", #WoW.timers, 1)
WoW.timers = {}

-- /alts portrait glow off|on
AltStable.SetConfigValue = AltStable.SetConfigValue or function(k, v) AltStableConfig[k] = v end
AltStable.PortraitCommand("glow off")
eq("/alts portrait glow off turns it off", AltStableConfig.portraitGlow, false)
AltStable.PortraitCommand("glow on")
eq("  and on", AltStableConfig.portraitGlow, true)

-- /alts portrait auto on|off (#124), saying the Companion is needed.
WoW.chatOut = {}
AltStable.PortraitCommand("auto on")
eq("/alts portrait auto on turns it on", AltStableConfig.portraitAuto, true)
check("  saying the Companion is needed",
      (WoW.chatOut[#WoW.chatOut] or ""):find("Needs AltStable Companion", 1, true), tostring(WoW.chatOut[#WoW.chatOut]))
AltStable.PortraitCommand("auto off")
eq("  and off", AltStableConfig.portraitAuto, false)
-- Where the Companion can't be used (#779): refused, saying why.
do
    local function said() return WoW.chatOut[#WoW.chatOut] or "" end
    local held = AltStableCutoutManifest
    AltStableCutoutManifest = nil
    WoW.windows = false
    AltStable.PortraitCommand("auto on")
    eq("a Mac: not turned on", AltStableConfig.portraitAuto, false)
    check("  no version for this system", said():find("no version for this system", 1, true), said())
    WoW.windows = true
    AltStableConfig.companionShown = false
    AltStable.PortraitCommand("auto on")
    check("features off: where to turn them on", said():find("off in Options", 1, true), said())
    AltStableConfig.companionShown, AltStableCutoutManifest = nil, held
end

-- The angle as a setting (#149): one setter behind the slider and the command,
-- straight on by default, and never written into a newer AltStable's store.
do
    AltStablePortraits = nil
    eq("captures face straight on by default", AltStable.GetPortraitFacing(), 0)
    check("the setting is accepted", AltStable.SetPortraitFacing(-15))
    eq("  and is what the capture uses", AltStable.GetPortraitFacing(), -15)
    eq("  stored in the contract's field", AltStablePortraits.facing, -15)
    -- What the stage actually turns the model by - in radians.
    T.Build()
    local turned
    local m = T.model()
    local realFacing = m.SetFacing
    m.SetFacing = function(_, r) turned = r end
    T.Preview()
    check("  which the stage turns the model by, in radians",
          turned ~= nil and math.abs(turned - math.rad(-15)) < 1e-9, tostring(turned))
    m.SetFacing = realFacing
    if T.previewing() then T.Preview() end          -- toggles it closed
    check("nonsense is refused", not AltStable.SetPortraitFacing("left"))
    eq("  and changes nothing", AltStablePortraits.facing, -15)
    AltStablePortraits = { version = 99, renders = {} }
    check("a newer store is not written by the setting", not AltStable.SetPortraitFacing(10))
    eq("  its facing untouched", AltStablePortraits.facing, nil)
    T.MigrateFacing()
    eq("  not even by the migration", AltStablePortraits.facing, nil)

    -- The range is the setter's, so the command and the slider agree.
    AltStablePortraits = nil
    AltStable.SetPortraitFacing(90)
    eq("the angle is held to 45", AltStable.GetPortraitFacing(), 45)
    AltStable.SetPortraitFacing(-90)
    eq("  either way", AltStable.GetPortraitFacing(), -45)

    -- A store from before #149: captures, no angle - they were shot at 20, and
    -- it says so once, so the next capture matches them.
    AltStablePortraits = { version = 1, renders = { { guid = "g", shot = 1 } } }
    eq("an older store's captures keep their 20", AltStable.GetPortraitFacing(), 20)
    eq("  written into it", AltStablePortraits.facing, 20)
    -- A store this version creates records its angle at once, so its first
    -- capture is not later mistaken for a pre-#149 one.
    AltStablePortraits = nil
    T.Store()
    eq("a new store records its angle", AltStablePortraits.facing, 0)
    table.insert(AltStablePortraits.renders, { guid = "g", shot = 1 })
    eq("  and its first capture keeps it", AltStable.GetPortraitFacing(), 0)
    AltStablePortraits = { version = 1, renders = {} }
    eq("one with no captures takes the new default", AltStable.GetPortraitFacing(), 0)
    eq("  written too, so absent never means two things", AltStablePortraits.facing, 0)
    AltStablePortraits = nil
end

WoW.finish("test_capture", passed, failed)
