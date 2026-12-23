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

WoW.finish("test_toasts", passed, failed)
