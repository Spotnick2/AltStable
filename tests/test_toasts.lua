------------------------------------------------------------
-- test_toasts.lua - the cooldown toast (Toasts.lua): when it comes up, at login
-- and during play (#627), and where it sits, above the chat.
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
dofile("Compat.lua")
assert(loadfile("Core.lua"))()
dofile("Config.lua")
AltStable.SkinText = function() end   -- Skin.lua's, tested in test_glass
dofile("Toasts.lua")
dofile("Cooldowns.lua")
dofile("AutoCapture.lua")
AltStable.EnsureConfigDefaults()

local clock = 1800000000
time = function() return clock end
local T = AltStable._test
local KEY = "cd_Alchemy@Transmutes"

-- What is shown, through the real toast.
local shows = 0
local realShow = AltStable.ShowAggregateToast
AltStable.ShowAggregateToast = function(list) shows = shows + 1; return realShow(list) end
local function up() local f = T.ToastFrame(); return f ~= nil and f:IsShown() end
local function line(i) local fs = T.ToastLine(i); return fs and fs:IsShown() and fs:GetText() or nil end
local function fire(event) T.toastEvents:GetScript("OnEvent")(T.toastEvents, event) end
-- The check's own timer: the one that isn't the toast's 10 s on screen.
local function watch()
    local found
    for _, e in ipairs(WoW.timers) do if e.delay ~= 10 then found = e end end
    return found
end
-- That timer comes due.
local function due()
    local e = watch()
    for i, x in ipairs(WoW.timers) do if x == e then table.remove(WoW.timers, i); break end end
    clock = clock + e.delay
    e.fn()
end
local function login(db)
    AltStable.DismissToast()
    WoW.timers, WoW.combat, shows = {}, false, 0
    UIParent:Show()
    AltStableDB, AltStableConfig.toastsShown = db, {}
    AltStableConfig.toastsEnabled, AltStableConfig.toastProfessions = true, nil
    fire("PLAYER_LOGIN")
end
local function alt(name, expiry) return { name = name, class = "MAGE", [KEY] = expiry } end

------------------------------------------------------------
-- During play
------------------------------------------------------------
login({ a = alt("Ann", clock + 45) })
eq("the first look is 15 s after login", watch().delay, 15)
due()
eq("  nothing is ready", shows, 0)
eq("  the next is when the cooldown comes up", watch().delay, 31)
due()
eq("it comes up during play: one toast", shows, 1)
check("  on screen", up())
eq("  its title", T.ToastFrame().title:GetText(), "Cooldown ready")
check("  naming who and what", (line(1) or ""):find("Ann", 1, true) and line(1):find("Transmutes", 1, true), line(1))
eq("  then a look a minute", watch().delay, 60)
due(); due()
eq("  and no second toast for it", shows, 1)

-- Cast, synced or read since: found by the next look, with nothing telling it.
AltStableDB.b = alt("Bob", clock + 600)
due()
eq("a cooldown recorded since: nothing yet", shows, 1)
for _ = 1, 9 do due() end
eq("  one toast when it comes up", shows, 2)
AltStableDB.c = alt("Cid", clock - 3600)
due()
eq("a synced alt's that came up meanwhile: a toast", shows, 3)

-- The same cooldown, read a few seconds off.
AltStableDB.c[KEY] = AltStableDB.c[KEY] + 3
due()
eq("the same one re-read 3 s later: no toast", shows, 3)
AltStableDB.c[KEY] = clock + 30
due()
eq("a new cast of it: one again", shows, 4)

-- Moved 90 s later by a sync, and still in the week it can toast when the
-- announced record's own week is over (Codex on #753).
do
    local WEEK, E = 7 * 86400, clock
    login({ a = alt("Ann", E) })
    due()
    eq("a week: announced", shows, 1)
    AltStableDB.a[KEY] = E + 90
    clock = E + WEEK + 45
    AltStable.ScanCooldowns()
    eq("  the moved one is not announced a week later", shows, 1)
    clock = E + WEEK + 400
    AltStable.ScanCooldowns()
    eq("  and the record goes once neither can toast", next(AltStableConfig.toastsShown), nil)
end

-- Two cooldowns of one character are two.
login({ a = alt("Ann", clock + 20) })
AltStableDB.a["cd_Tailoring@Mooncloth"] = clock + 20
due(); due()
eq("two of one character: one toast", shows, 1)
check("  with both", T.ToastFrame().title:GetText() == "2 cooldowns ready" and line(2) ~= nil)

------------------------------------------------------------
-- Not while it can't be seen
------------------------------------------------------------
login({ a = alt("Ann", clock + 20) })
due()
WoW.combat = true
due()
eq("in combat: no toast", shows, 0)
eq("  nor announced", next(AltStableConfig.toastsShown), nil)
eq("  nor asked again meanwhile", watch(), nil)
WoW.combat = false
fire("PLAYER_REGEN_ENABLED")
eq("combat over: soon after", watch() and watch().delay, 2)
due()
eq("  the toast", shows, 1)
local held = watch()
fire("PLAYER_REGEN_ENABLED")
check("a fight that held nothing back changes nothing", watch() == held)

login({ a = alt("Ann", clock - 5) })
UIParent:Hide()
due()
eq("interface hidden: no toast", shows, 0)
UIParent:Show()
due()
eq("  shown once it is back", shows, 1)

------------------------------------------------------------
-- The settings
------------------------------------------------------------
login({ a = alt("Ann", clock + 20) })
AltStableConfig.toastsEnabled = false
due(); due()
eq("toasts off: none", shows, 0)
AltStableConfig.toastsEnabled = true
due()
eq("  back on: within a minute", shows, 1)
login({ a = alt("Ann", clock + 20) })
AltStableConfig.toastProfessions = { Alchemy = false }
due()
eq("the profession off: not waited for", watch().delay, 60)
due()
eq("  nor shown", shows, 0)

------------------------------------------------------------
-- The toast
------------------------------------------------------------
login({})
local function item(name, prof) return { charName = name, charClass = "MAGE", cdName = "Transmutes", profKey = prof or "Alchemy" } end
AltStable.ShowAggregateToast({ item("Ann") })
local f = T.ToastFrame()
eq("one line: the portrait toast's height", f:GetHeight(), 52)
eq("  and width", f:GetWidth(), 300)
eq("  the profession's icon", f.icon:GetTexture(), "Interface/Icons/Trade_Alchemy")
AltStable.ShowAggregateToast({ item("Bob", "Tailoring") })
eq("another while it is up joins it", f.title:GetText(), "2 cooldowns ready")
check("  the new one first", (line(1) or ""):find("Bob", 1, true) and (line(2) or ""):find("Ann", 1, true))
eq("  two professions, the watch", f.icon:GetTexture(), "Interface/Icons/INV_Misc_PocketWatch_01")
eq("  a line taller", f:GetHeight(), 66)
AltStable.DismissToast()
AltStable.ShowAggregateToast({ item("Cid") })
eq("after it was closed, a fresh list", f.title:GetText(), "Cooldown ready")
AltStable.DismissToast()
local many = {}
for i = 1, 12 do many[i] = item("Alt" .. i) end
AltStable.ShowAggregateToast(many)
eq("twelve: the title counts all", f.title:GetText(), "12 cooldowns ready")
eq("  eight lines, the last the rest", line(8), "and 5 more")
eq("  and no ninth", line(9), nil)
AltStable.ShowAggregateToast({ item("Zoe") })
check("one more on a full toast is named, at the top", (line(1) or ""):find("Zoe", 1, true) ~= nil, line(1))
eq("  the rest counted", line(8), "and 6 more")
AltStable.DismissToast()

-- Above the chat, by the portrait toast's rule.
local function at() local p, rel, rp, x, y = f:GetPoint(1); return p, rel, rp, x, y end
QuickJoinToastButton = CreateFrame("Button"); QuickJoinToastButton:Show()
AltStable.ShowAggregateToast({ item("Ann") })
local p, rel, rp, x, y = at()
check("it sits on the friends button, growing up", p == "BOTTOMLEFT" and rel == QuickJoinToastButton and rp == "TOPLEFT")
eq("  right of its icon", x, 30)
eq("  its icon where the portrait toast's goes", y + 14, 4)
-- The portrait toast comes up under it, then goes.
local A = T.autoCapture
AltStableConfig.portraitAuto = true
AltStable.PortraitBlockedReason = function() return nil end
A.Evaluate({ due = true, reason = "changed", changedSlots = {}, look = "5:1" })
check("the portrait toast is up", A.toast() and A.toast().toggle:IsShown())
p, rel, rp, x, y = at()
check("  this one moves above it", rel == A.toast().toggle and rp == "TOPLEFT")
-- The portrait's box reaches 14 above its icon, this one's 14 below its own.
check("  clear of its box", y >= 14, tostring(y))
A.Stop()
check("  and back down when it goes", select(2, at()) == QuickJoinToastButton)
AltStable.DismissToast()
QuickJoinToastButton = nil
AltStableConfig.portraitToastPos = { x = 400, y = 300 }
AltStable.ShowAggregateToast({ item("Ann") })
p, rel, rp, x, y = at()
check("where the player moved the portrait toast, this one follows", rel == UIParent and x == 430 and y == 286)
AltStableConfig.portraitToastPos = nil

------------------------------------------------------------
-- Moving it: Alt+drag, Alt+right-click (#759)
------------------------------------------------------------
local altDown = false
IsAltKeyDown = function() return altDown end
local moved = 0
f.StartMoving = function() moved = moved + 1 end
f.StopMovingOrSizing = function() end
local userPlaced
f.SetUserPlaced = function(_, v) userPlaced = v end
local function drag(x, y)
    f:GetScript("OnDragStart")(f)
    f:ClearAllPoints(); f:SetPoint("CENTER", UIParent, "CENTER", 7, 7)   -- where StartMoving has it
    f.badge._GetLeft, f.badge._GetBottom = x, y
    f:GetScript("OnDragStop")(f)
end
local function fades() local n = 0 for _, e in ipairs(WoW.timers) do if e.delay == 10 then n = n + 1 end end return n end
local function icon() local _, r, _, px, py = at(); return r, px * f:GetScale() - 30 * f:GetScale(), py * f:GetScale() + 14 * f:GetScale() end
QuickJoinToastButton = CreateFrame("Button"); QuickJoinToastButton:Show()

AltStable.ShowAggregateToast({ item("Ann") })
drag(500, 200)
eq("a plain drag doesn't move it", moved, 0)
eq("  nor save a place", AltStableConfig.portraitToastPos, nil)
altDown = true
f:GetScript("OnMouseDown")(f, "LeftButton")
check("an Alt press doesn't close it", up())
WoW.timers = {}
f:GetScript("OnDragStart")(f)
eq("an Alt+drag moves it", moved, 1)
f:ClearAllPoints(); f:SetPoint("CENTER", UIParent, "CENTER", 7, 7)
QuickJoinToastButton:Hide()
AltStable.PlaceCooldownToast()
eq("  nothing re-places it meanwhile", (f:GetPoint(1)), "CENTER")
QuickJoinToastButton:Show()
AltStable.ShowAggregateToast({ item("Bob") })
WoW.timers[#WoW.timers].fn()
check("  nor fades it", not f.fadeGroup:IsPlaying())
WoW.timers = {}
f.badge._GetLeft, f.badge._GetBottom = 500.4, 199.6
f:GetScript("OnDragStop")(f)
local pos = AltStableConfig.portraitToastPos
check("  kept where it was dropped", pos and pos.x == 500 and pos.y == 200)
eq("  as ours, not the client's layout cache", userPlaced, false)
local r, ix, iy = icon()
check("  and put there", r == UIParent and ix == 500 and iy == 200, ix .. "," .. iy)
eq("  its time starts over", fades(), 1)
drag(500, 200)
eq("  dropped on the same spot: still put there", (f:GetPoint(1)), "BOTTOMLEFT")
drag(-3, -9)
check("  never saved off the screen", AltStableConfig.portraitToastPos.x == 0 and AltStableConfig.portraitToastPos.y == 0)
f:GetScript("OnMouseDown")(f, "RightButton")
eq("Alt+right-click: back above the chat", AltStableConfig.portraitToastPos, nil)
check("  at once", select(2, at()) == QuickJoinToastButton and up())
f:GetScript("OnDragStart")(f)
f.badge._GetLeft, f.badge._GetBottom = 40, 50
f:Hide(); f:GetScript("OnHide")(f)
check("hidden mid-drag: the drag ends there", AltStableConfig.portraitToastPos and AltStableConfig.portraitToastPos.x == 40)
altDown = false
f:GetScript("OnDragStop")(f)
AltStableConfig.portraitToastPos = nil

-- With the portrait toast under it, both move.
A.Evaluate({ due = true, reason = "changed", changedSlots = {}, look = "5:2" })
AltStable.ShowAggregateToast({ item("Ann") })
altDown = true
drag(600, 344)
altDown = false
local _, _, _, px, py = A.toast().toggle:GetPoint(1)
check("the portrait toast goes along", px == 600 and select(2, A.toast().toggle:GetPoint(1)) == UIParent)
r, ix, iy = icon()
eq("  this one stays where it was dropped", py + 24 + iy, 344)
eq("  over it", r, A.toast().toggle)
A.Stop()
AltStableConfig.portraitToastPos = nil

------------------------------------------------------------
-- Its size
------------------------------------------------------------
for _, s in ipairs({ 0.7, 1.5 }) do
    AltStableConfig.toastScale = s
    AltStableConfig.portraitToastPos = { x = 400, y = 300 }
    AltStable.PlaceCooldownToast()
    eq("size " .. s, f:GetScale(), s)
    r, ix, iy = icon()
    check("  its icon at the same spot", math.abs(ix - 400) < 0.01 and math.abs(iy - 300) < 0.01, ix .. "," .. iy)
    altDown = true
    drag(100 / s, 80 / s)            -- a scaled frame's edges are in its own scale
    altDown = false
    check("  saved in the screen's scale", AltStableConfig.portraitToastPos.x == 100 and AltStableConfig.portraitToastPos.y == 80)
    A.Evaluate({ due = true, reason = "changed", changedSlots = {}, look = "5:" .. s * 100 })
    local _, _, _, _, over = f:GetPoint(1)
    check("  over the portrait toast, its box where it was", math.abs(over * s - 20) < 0.01, tostring(over * s))
    A.Stop()
end
for set, want in pairs({ [9] = 1.5, [0] = 0.7 }) do
    AltStableConfig.toastScale = set
    AltStable.PlaceCooldownToast()
    eq("a size of " .. set .. " is held to", f:GetScale(), want)
end
AltStableConfig.toastScale, AltStableConfig.portraitToastPos = nil, nil
AltStable.DismissToast()

-- The sample.
AltStable.ShowToastSample()
check("a sample", up() and (line(1) or ""):find("sample", 1, true) ~= nil, line(1))
AltStable.ShowToastSample()
eq("  again: still one", line(2), nil)
AltStable.ShowAggregateToast({ item("Ann") })
check("a real one takes its place", (line(1) or ""):find("Ann", 1, true) and line(2) == nil)
WoW.timers = {}
AltStable.ShowToastSample()
check("  and is not replaced by one", (line(1) or ""):find("Ann", 1, true) and line(2) == nil)
eq("    but stays longer", fades(), 1)
AltStable.DismissToast()
QuickJoinToastButton = nil

-- With the game UI hidden (the showcase), the sample is lifted off UIParent, as
-- LibShowcase does it.
do
    local hidden, lifted = true, false
    AltStable.IsGameUIHidden = function() return hidden end
    AltStable.LiftAboveHiddenUI = function(frame, state)
        if state and not lifted then
            local eff = frame:GetEffectiveScale()
            frame:SetParent(nil); frame:SetScale(eff)
        elseif not state and lifted then
            local eff = frame:GetEffectiveScale()
            frame:SetParent(UIParent); frame:SetScale(eff / UIParent:GetEffectiveScale())
        end
        lifted = state
    end
    local ui = UIParent:GetEffectiveScale()
    check("(the interface has a scale of its own)", ui ~= 1)
    AltStableConfig.toastScale, AltStableConfig.portraitToastPos = 1.2, { x = 400, y = 300 }
    AltStable.ShowToastSample()
    eq("UI hidden: the sample is lifted off it", f:GetParent(), nil)
    check("  at the same size", math.abs(f:GetEffectiveScale() - 1.2 * ui) < 0.001, tostring(f:GetEffectiveScale()))
    local function onScreen()       -- its icon, in UIParent's units
        local _, _, _, px, py = at()
        return math.floor((px - 30) * f:GetEffectiveScale() / ui + 0.5), math.floor((py + 14) * f:GetEffectiveScale() / ui + 0.5)
    end
    local x1, y1 = onScreen()
    check("  and place", x1 == 400 and y1 == 300, x1 .. "," .. y1)
    AltStableConfig.toastScale = 1.5
    AltStable.ShowToastSample()
    check("  resized there", math.abs(f:GetEffectiveScale() - 1.5 * ui) < 0.001)
    altDown = true
    drag(200 * ui / f:GetEffectiveScale(), 150 * ui / f:GetEffectiveScale())
    altDown = false
    check("  dragged there: saved in the screen's scale",
          AltStableConfig.portraitToastPos.x == 200 and AltStableConfig.portraitToastPos.y == 150)
    f:Hide(); f:GetScript("OnHide")(f)
    eq("closed: back under it", f:GetParent(), UIParent)
    hidden = false
    AltStable.ShowAggregateToast({ item("Ann") })
    check("  the next toast at its size", math.abs(f:GetScale() - 1.5) < 0.001, tostring(f:GetScale()))
    x1, y1 = onScreen()
    check("  and place", x1 == 200 and y1 == 150, x1 .. "," .. y1)
    AltStable.CloseLiftedToast()
    check("a capture leaves one under the UI alone", up())
    hidden = true
    AltStable.ShowToastSample()
    eq("a real one that is up is lifted too", f:GetParent(), nil)
    AltStable.CloseLiftedToast()
    check("  and closed for a capture", not up())
    AltStable.LiftAboveHiddenUI(f, false)
    -- A size that, lifted, is the very scale it had under the UI, and back.
    hidden, AltStableConfig.toastScale = false, ui
    AltStable.ShowAggregateToast({ item("Ann") })
    hidden, AltStableConfig.toastScale = true, 1
    AltStable.ShowToastSample()
    check("lifted and resized to the same scale: still resized", math.abs(f:GetEffectiveScale() - ui) < 0.001, tostring(f:GetEffectiveScale()))
    AltStable.LiftAboveHiddenUI(f, false)          -- the showcase closes
    hidden, AltStableConfig.toastScale = false, ui
    AltStable.PlaceCooldownToast()
    check("  and dropped", math.abs(f:GetScale() - ui) < 0.001, tostring(f:GetScale()))
    AltStable.DismissToast()
    AltStable.IsGameUIHidden, AltStable.LiftAboveHiddenUI = nil, nil
    AltStableConfig.toastScale, AltStableConfig.portraitToastPos = nil, nil
end

------------------------------------------------------------
-- A reminder before one is ready
------------------------------------------------------------
local function wait(secs)       -- the looks of that long
    local stop = clock + secs
    while clock + watch().delay <= stop do due() end
    clock = stop
end
AltStableConfig.toastRemindMinutes, AltStableConfig.toastsReminded = nil, nil
login({ a = alt("Ann", clock + 3600) })
wait(3500)
eq("no reminder unless asked for", shows, 0)

AltStableConfig.toastRemindMinutes = 15
login({ a = alt("Ann", clock + 3600) })
wait(2690)
eq("not before its time", shows, 0)
wait(70)
eq("15 minutes before: a toast", shows, 1)
eq("  saying so", f.title:GetText(), "Cooldown ready soon")
check("  and when", (line(1) or ""):find("Transmutes, in 15 min", 1, true) ~= nil or (line(1) or ""):find("in 14 min", 1, true) ~= nil, line(1))
wait(600)
eq("  once", shows, 1)
fire("PLAYER_LOGIN"); wait(60)
eq("  not again after a login", shows, 1)
AltStableDB.a[KEY] = AltStableDB.a[KEY] + 3; wait(60)
eq("  nor for the same one re-read 3 s later", shows, 1)
AltStable.DismissToast()
wait(200)
eq("ready: its own toast", shows, 2)
eq("  ", f.title:GetText(), "Cooldown ready")
wait(360)
eq("  and the reminder is forgotten", next(AltStableConfig.toastsReminded), nil)

AltStableConfig.toastsReminded = nil
login({ a = alt("Ann", clock + 300), b = alt("Zed", clock - 5), c = alt("Bob", clock + 320) })
due()
eq("already that close at login: reminded, with the ready ones", f.title:GetText(), "Cooldowns: 1 ready, 2 soon")
check("  the ready first", (line(1) or ""):find("Zed", 1, true) and (line(2) or ""):find("Ann", 1, true), line(1))
AltStable.DismissToast()

-- Ready while its reminder is still up: one line, not two.
AltStableConfig.toastsReminded = nil
login({ a = alt("Ann", clock + 20), b = alt("Bob", clock + 300) })
due(); due()
eq("ready while its reminder is up: the reminder's line goes", f.title:GetText(), "Cooldowns: 1 ready, 1 soon")
check("  another's stays", (line(1) or ""):find("Ann", 1, true) and (line(2) or ""):find("Bob", 1, true) and not line(3))
AltStable.DismissToast()

AltStableConfig.toastsReminded = nil
login({ a = alt("Ann", clock + 90000) })
due()
AltStableDB.a["cd_Alchemy@Elemental Fire"] = clock + 600
wait(120)
eq("a cooldown shorter than the reminder: none as it is cast", shows, 0)
fire("PLAYER_LOGIN"); due()
eq("  after a relog: one", shows, 1)
AltStable.DismissToast()
shows = 0
AltStableDB.a[KEY] = clock + 1000
wait(60)
eq("  one still further off when first seen", shows, 0)
wait(120)
eq("    is reminded of", shows, 1)
AltStable.DismissToast()

AltStableConfig.toastsReminded = nil
login({ a = alt("Ann", clock + 300), b = alt("Bob", clock + 300) })
AltStableConfig.toastProfessions = { Alchemy = false }
due()
eq("the profession off: no reminder", shows, 0)
AltStableConfig.toastProfessions, AltStableConfig.toastRemindMinutes, AltStableConfig.toastsReminded = nil, nil, nil

WoW.finish("test_toasts", passed, failed)
