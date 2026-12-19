------------------------------------------------------------
-- test_whatsnew.lua - the What's new window after an update (#511)
--
-- Pinned: the notes generated from CHANGELOG.md (Tools/releases.lua) and
-- Releases.lua kept in step with it; which releases open after an update
-- (never a fresh install, a downgrade or a dev build), at a quiet moment;
-- "Don't show this again" and its Options box; /alts whatsnew by hand.
-- Taken from ParsePartout's test_whatsnew.
------------------------------------------------------------

dofile("tests/wow_stubs.lua")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then passed = passed + 1
    else failed = failed + 1; print("  FAIL: " .. name .. (detail and ("  -- " .. tostring(detail)) or "")) end
end
local function eq(name, got, want)
    check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end
local function same(a, b, path)
    path = path or "value"
    if type(a) ~= "table" or type(b) ~= "table" then
        if a ~= b then return false, path .. ": " .. tostring(a) .. " vs " .. tostring(b) end
        return true
    end
    for k, v in pairs(a) do
        local ok, why = same(v, b[k], path .. "." .. tostring(k))
        if not ok then return false, why end
    end
    for k in pairs(b) do
        if a[k] == nil then return false, path .. "." .. tostring(k) .. ": missing" end
    end
    return true
end

------------------------------------------------------------
-- The generator
------------------------------------------------------------

local R = dofile("Tools/releases.lua")
local B, SUB, GOLD, CODE = R.BULLET, R.SUB, R.GOLD, R.CODE

local fixture = table.concat({
    "# Changelog", "",
    "## Unreleased", "", "- not yet", "",
    "## v2.0.0 - 2026-12-01", "",
    "**Big news**: a thing. Built for client 1.60.1.71309, the live build. v2.0.0 syncs with",
    "everything v1.9.0 does.", "",
    "**Updating with the game running?** This version adds files to the addon, so restart the game",
    "rather than `/reload`.", "",
    "### AltStable Companion", "", "The same words every time.", "- even a bullet", "",
    "### New", "",
    "- **Two", "  lines** ([#12](https://github.com/x/y/issues/12)): `/alts whatsnew`, a | bar.",
    "  - a sub-bullet", "    wrapped", "- second, in **Options** > **General**", "",
    "  - **Options** > **General** starts this sub-bullet", "",
    "### For addon authors", "", "- never shown", "",
    "### Fixed", "", "- a fix", "",
    "## v1.9.0", "", "A `/reload` is enough after updating with the game running.", "",
    "One line.", "",
}, "\r\n")
local parsed = R.parse(fixture)
eq("parse: the versioned sections only", #parsed, 2)
eq("  the heading's version, without its v", parsed[1].version, "2.0.0")
eq("  and its date", parsed[1].date, "2026-12-01")
check("  the summary without its build and sync lines, nor the restart paragraph; its bold plain",
      same(parsed[1].summary, { "Big news: a thing." }), parsed[1].summary[1])
eq("  sections: New and Fixed (Companion and addon authors skipped)", #parsed[1].sections, 2)
eq("  New first", parsed[1].sections[1].title, "New")
eq("  a bullet: lines joined, its lead gold across lines, the link's text, code, a bar doubled",
   parsed[1].sections[1].items[1], B .. GOLD .. "Two lines|r (#12): " .. CODE .. "/alts whatsnew|r, a || bar.")
eq("  a sub-bullet, its wrapped line joined", parsed[1].sections[1].items[2], SUB .. "a sub-bullet wrapped")
eq("  the next bullet: a bold not leading it is plain (owner, 2026-12-06)",
   parsed[1].sections[1].items[3], B .. "second, in Options > General")
eq("a sub-bullet's leading bold (a menu path) is plain too (Codex review of #628)",
   parsed[1].sections[1].items[4], SUB .. "Options > General starts this sub-bullet")
eq("a lead with code in it: gold, no code colour inside (colours don't nest)",
   R.inline("**`/alts x` now** works", true), GOLD .. "/alts x now|r works")
eq("  not a bullet: no gold at all", R.inline("**Bold** start"), "Bold start")
eq("  Fixed", parsed[1].sections[2].title, "Fixed")
check("  v1.9.0: its prose without the /reload line, no sections",
      same(parsed[2].summary, { "One line." }) and #parsed[2].sections == 0, parsed[2].summary[1])
eq("a heading with a date", (R.heading("## v1.2.0 - 2026-10-11")), "1.2.0")
eq("Unreleased isn't a release", R.heading("## Unreleased"), nil)
local many = {}
for i = 15, 1, -1 do many[#many + 1] = "## v1." .. i .. ".0\n\nNotes.\n" end
local kept = R.parse(table.concat(many, "\n"))
eq("only the newest KEEP releases", #kept, R.KEEP)
eq("  the newest first", kept[1].version, "1.15.0")

-- Releases.lua is the generator's output on CHANGELOG.md: run
-- `lua Tools\releases.lua` after a change to the changelog.
local f = assert(io.open("CHANGELOG.md", "rb"))
local fromChangelog = R.parse(f:read("*a"))
f:close()

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
AltStable.SetConfigValue = function(k, v) AltStableConfig[k] = v end
local printed = {}
AltStable.Print = function(m) printed[#printed + 1] = m end
local meta = { Version = "dev-abc1234" }
AltStable.API = { GetAddOnMetadata = function(_, field) return meta[field] end }
dofile("Releases.lua")
-- The packager substitutes its keywords in every shipped file, this one
-- included: a changelog that quotes one would ship changed.
check("Releases.lua quotes no packager keyword",
      not io.open("Releases.lua"):read("*a"):find("@[%w%-]+@"))
local ok, why = same(AltStable.RELEASES, fromChangelog)
check("Releases.lua matches CHANGELOG.md (run lua Tools\\releases.lua)", ok, why)
check("every release has a summary or a section", (function()
    for _, r in ipairs(AltStable.RELEASES) do
        if #r.summary == 0 and #r.sections == 0 then return false end
    end
    return #AltStable.RELEASES > 0
end)())
dofile("Theme.lua")   -- ApplyBackdrop, loaded before us in the TOC
dofile("WhatsNew.lua")
local W, T = AltStable.WhatsNew, AltStable.WhatsNew._test

------------------------------------------------------------
-- Versions and the rule
------------------------------------------------------------

eq("v1.21.0 before v1.22.0", W.Compare("v1.21.0", "1.22.0"), -1)
eq("  1.10.0 after 1.9.0 (numbers, not text)", W.Compare("1.10.0", "1.9.0"), 1)
eq("  the same with or without v", W.Compare("v1.2.0", "1.2.0"), 0)
eq("  a pre-release before its release", W.Compare("1.2.0-beta1", "1.2.0"), -1)
eq("  a dev build is no version", W.Compare("dev-abc1234", "1.2.0"), nil)

local REL = { { version = "1.3.0" }, { version = "1.2.0" }, { version = "1.1.0" }, { version = "1.0.0" } }
local function versions(list)
    local out = {}
    for _, r in ipairs(list) do out[#out + 1] = r.version end
    return table.concat(out, ",")
end
local function pending(seen, cur, hadData, list)
    local shown, mark = W.Pending(seen, cur, list or REL, hadData ~= false)
    return versions(shown), mark
end
local s, m = pending(nil, "dev-abc1234")
check("dev: nothing, nothing written", s == "" and m == nil)
s, m = pending(nil, "v1.2.0", false)
check("a fresh install: nothing shown, the version taken as seen", s == "" and m == "v1.2.0")
s, m = pending(nil, "v1.2.0")
check("an account from before the window: the running release's notes", s == "1.2.0" and m == "v1.2.0")
s, m = pending(nil, "v1.2.5")
check("  a version without notes: nothing shown, taken as seen", s == "" and m == "v1.2.5")
s, m = pending("v1.2.0", "v1.2.0")
check("the same version: nothing, nothing written", s == "" and m == nil)
s, m = pending("v1.3.0", "v1.2.0")
check("a downgrade: nothing, whatsNewSeen kept", s == "" and m == nil)
s, m = pending("v1.1.0", "v1.2.0")
check("one update", s == "1.2.0" and m == "v1.2.0")
s, m = pending("v1.0.0", "v1.2.0")
check("two skipped: both, newest first, none newer than the running one", s == "1.2.0,1.1.0" and m == "v1.2.0", s)
eq("by hand: the three newest up to the running one", versions(W.Latest("v1.2.0", REL)), "1.2.0,1.1.0,1.0.0")
eq("  in a dev build, the three newest", versions(W.Latest("dev-abc1234", REL)), "1.3.0,1.2.0,1.1.0")

eq("the window's bullet marks are the generator's", W.BULLET .. "|" .. W.SUB, B .. "|" .. SUB)
local ONE = { version = "1.2.0", date = "2026-12-01", summary = { "Sum." },
              sections = { { title = "New", items = { B .. "a", SUB .. "a's detail", B .. "b" } } } }
local L = W.Lines({ ONE, { version = "1.1.0", summary = { "Older." }, sections = {} } })
local kinds = {}
for _, l in ipairs(L) do kinds[#kinds + 1] = l.kind end
eq("the lines: a release's heading, its summary, a section's title, bullets and sub-bullets",
   table.concat(kinds, ","), "release,para,title,item,sub,item,release,para")
eq("  the heading: version and date", L[1].text, "|cffffd100AltStable 1.2.0|r|cff888888  2026-12-01|r")
eq("  a bullet's text without its mark", L[4].text, "a")
eq("  its mark apart", L[4].mark, "\226\128\162")
eq("  a sub-bullet's", L[5].text .. "|" .. L[5].mark, "a's detail|\226\128\147")
check("  no mark on a paragraph or a title", L[2].mark == nil and L[3].mark == nil)
eq("  nothing above the first line", L[1].gap, 0)
check("  more space above the next release than above a bullet", L[7].gap > L[4].gap and L[4].gap > 0)
eq("the text: each line, its mark before it",
   W.Text({ ONE }), "|cffffd100AltStable 1.2.0|r|cff888888  2026-12-01|r\nSum.\n|cffffd100New|r\n"
   .. "\226\128\162 a\n\226\128\147 a's detail\n\226\128\162 b")

------------------------------------------------------------
-- In the client
------------------------------------------------------------

local events = T.events
local function fire(event, ...) events:GetScript("OnEvent")(events, event, ...) end
local function login(saved, version, dev)
    WoW.reset()
    T.reset()
    AltStableDB, AltStableConfig = saved.db or {}, saved.config or {}
    meta = { Version = version, ["X-Dev"] = dev and "1" or nil }
    events:RegisterEvent("ADDON_LOADED")
    fire("ADDON_LOADED", "Other")
    fire("ADDON_LOADED", "AltStable")
    fire("PLAYER_ENTERING_WORLD")
end
local CUR = "v" .. AltStable.RELEASES[1].version
local PREV = "v" .. AltStable.RELEASES[2].version
local ALT = { ["Player-1"] = { name = "Alt" } }

-- Another addon's ADDON_LOADED: ours isn't in yet, nothing decided.
WoW.reset(); T.reset()
AltStableDB, AltStableConfig = {}, {}
meta = { Version = CUR }
events:RegisterEvent("ADDON_LOADED")
fire("ADDON_LOADED", "Other")
eq("another addon loading decides nothing", AltStableConfig.whatsNewSeen, nil)
check("  and leaves ours to come", events:IsEventRegistered("ADDON_LOADED"))

login({}, CUR)
eq("a fresh install: the running version is seen", AltStableConfig.whatsNewSeen, CUR)
check("  nothing waits", T.pending() == nil)
WoW.flushTimers()
check("  and nothing opens", not W.IsShown())

login({ db = ALT, config = { whatsNewSeen = PREV } }, CUR)
eq("an update: the new release's notes wait", versions(T.pending() and T.pending().list or {}), AltStable.RELEASES[1].version)
check("  not before the delay", not W.IsShown())
eq("  the delay", WoW.timers[#WoW.timers] and WoW.timers[#WoW.timers].delay, W.DELAY)
eq("  nothing written yet", AltStableConfig.whatsNewSeen, PREV)
WoW.flushTimers()
check("  then they open", W.IsShown())
eq("  and count as seen", AltStableConfig.whatsNewSeen, CUR)
local frame = T.frame()
check("  the notes in the window", frame.rows[1] and frame.rows[1].text:GetText():find("AltStable " .. AltStable.RELEASES[1].version, 1, true) ~= nil)
check("  Never show What's new, unticked", frame.dontShowLabel:GetText() == "Never show What's new" and not frame.dontShow:GetChecked())
WoW.tooltipLines = {}
frame.dontShow:GetScript("OnEnter")(frame.dontShow)
check("  its hover says it means never, and where to turn it back on",
      GameTooltip:IsShown() and table.concat(WoW.tooltipLines, " "):find("Options > General > What's new", 1, true) ~= nil)
frame.dontShow:GetScript("OnLeave")(frame.dontShow)
check("  closed by Escape", (function()
    for _, n in ipairs(UISpecialFrames) do if n == T.FRAME_NAME then return true end end
end)())

login({ db = ALT, config = { whatsNewSeen = CUR } }, CUR)
WoW.flushTimers()
check("the next login: nothing", not W.IsShown() and T.pending() == nil)

login({ db = ALT }, CUR)
WoW.flushTimers()
check("an account from before the window: the running release", W.IsShown()
      and versions(T.showing()) == AltStable.RELEASES[1].version, versions(T.showing()))

login({ db = ALT, config = { whatsNewSeen = PREV } }, "dev-abc1234")
WoW.flushTimers()
check("a dev build: nothing", not W.IsShown() and AltStableConfig.whatsNewSeen == PREV)

login({ db = ALT, config = { whatsNewSeen = PREV } }, CUR, true)
WoW.flushTimers()
check("a test deploy (-Version, X-Dev): it opens", W.IsShown())
eq("  the notes since the release's last seen", versions(T.showing()), AltStable.RELEASES[1].version)
eq("  the release's mark untouched", AltStableConfig.whatsNewSeen, PREV)
eq("  its own mark written", AltStableConfig.whatsNewTest, CUR)
local cfg = AltStableConfig
login({ db = ALT, config = cfg }, CUR, true)
WoW.flushTimers()
check("  the next login (or /reload) on it: shut (owner, 2026-12-06)", not W.IsShown() and T.pending() == nil)
login({ db = ALT, config = cfg }, CUR)
WoW.flushTimers()
check("  the release itself, after it: still opens its notes", W.IsShown())
eq("    and marks them seen", AltStableConfig.whatsNewSeen, CUR)
login({ db = ALT, config = { whatsNewSeen = "v" .. AltStable.RELEASES[3].version } }, CUR, true)
WoW.flushTimers()
eq("  a first test copy: the notes since the release's last seen, two skipped", versions(T.showing()),
   AltStable.RELEASES[1].version .. "," .. AltStable.RELEASES[2].version)
-- A test version deployed before its notes are generated: nothing to show,
-- and no mark, so redeployed with its notes it opens them (Codex review of #631).
do
    local NEXT = "v99.0.0"
    login({ db = ALT, config = { whatsNewSeen = CUR } }, NEXT, true)
    WoW.flushTimers()
    check("a test version with no notes yet: nothing opens", not W.IsShown())
    eq("  and no test mark", AltStableConfig.whatsNewTest, nil)
    local cfg2 = AltStableConfig
    table.insert(AltStable.RELEASES, 1, { version = "99.0.0", summary = { "Next." }, sections = {} })
    login({ db = ALT, config = cfg2 }, NEXT, true)
    WoW.flushTimers()
    check("  redeployed with its notes: they open", W.IsShown() and versions(T.showing()) == "99.0.0")
    eq("  and now it's marked", AltStableConfig.whatsNewTest, NEXT)
    table.remove(AltStable.RELEASES, 1)
    T.frame():Hide()
    -- Its own notes not yet there, but an older release's are: those show,
    -- marked as what was shown, not as the test version.
    login({ db = ALT, config = { whatsNewSeen = PREV } }, NEXT, true)
    WoW.flushTimers()
    check("a test version with only older notes: they open", W.IsShown()
          and versions(T.showing()) == AltStable.RELEASES[1].version)
    eq("  marked as the newest shown, not the test version", AltStableConfig.whatsNewTest, CUR)
    -- A release in the same case (its own notes missing) marks itself: only
    -- a test copy holds back.
    local saveCfg = AltStableConfig
    login({ db = ALT, config = { whatsNewSeen = PREV } }, NEXT)
    WoW.flushTimers()
    eq("  a release without its own notes still marks itself", AltStableConfig.whatsNewSeen, NEXT)
    T.frame():Hide()
    AltStableConfig = saveCfg
    local cfg3 = AltStableConfig
    login({ db = ALT, config = cfg3 }, NEXT, true)
    WoW.flushTimers()
    check("  the next login: shut", not W.IsShown())
    table.insert(AltStable.RELEASES, 1, { version = "99.0.0", summary = { "Next." }, sections = {} })
    login({ db = ALT, config = cfg3 }, NEXT, true)
    WoW.flushTimers()
    check("  redeployed with its own notes: they open", W.IsShown() and versions(T.showing()) == "99.0.0")
    eq("  and now it's marked", AltStableConfig.whatsNewTest, NEXT)
    table.remove(AltStable.RELEASES, 1)
    T.frame():Hide()
end
login({ db = ALT, config = { whatsNewSeen = PREV, whatsNewTest = PREV } }, CUR, true)
WoW.flushTimers()
check("  a newer test version than its mark: opens again", W.IsShown())

login({ db = ALT, config = { whatsNewSeen = "v" .. AltStable.RELEASES[3].version } }, CUR)
WoW.flushTimers()
eq("two releases skipped: both, newest first", versions(T.showing()),
   AltStable.RELEASES[1].version .. "," .. AltStable.RELEASES[2].version)

-- A loading screen starts the wait again; combat holds it.
login({ db = ALT, config = { whatsNewSeen = PREV } }, CUR)
local first = WoW.timers[#WoW.timers]
fire("PLAYER_LEAVING_WORLD")
first.fn()
check("a loading screen cancels the wait", not W.IsShown())
WoW.timers = {}
fire("PLAYER_ENTERING_WORLD")
WoW.combat = true
WoW.flushTimers()
check("  in combat: not yet", not W.IsShown() and T.pending() ~= nil)
WoW.combat = false
fire("PLAYER_REGEN_ENABLED")
check("  out of combat: it opens", W.IsShown())

-- Don't show this again.
login({ db = ALT, config = { whatsNewSeen = PREV } }, CUR)
WoW.flushTimers()
T.frame().dontShow:SetChecked(true)
T.frame().dontShow:GetScript("OnClick")(T.frame().dontShow)
eq("ticking Don't show this again turns the setting off", AltStableConfig.whatsNew, false)
login({ db = ALT, config = { whatsNewSeen = "v" .. AltStable.RELEASES[3].version, whatsNew = false } }, CUR)
WoW.flushTimers()
check("  then an update opens nothing", not W.IsShown())
eq("  and counts as seen", AltStableConfig.whatsNewSeen, CUR)
W.SetEnabled(true)
eq("the Options box turns it back on (nil, the default)", AltStableConfig.whatsNew, nil)
W.Open()
check("  and by hand it opens", W.IsShown())
eq("  the three newest", #T.showing(), 3)
check("  ticked off again in the window", not T.frame().dontShow:GetChecked())

-- Notes waiting, then the setting turned off: taken as seen.
login({ db = ALT, config = { whatsNewSeen = PREV } }, CUR)
W.SetEnabled(false)
check("turned off while notes wait: they count as seen", T.pending() == nil and AltStableConfig.whatsNewSeen == CUR)
WoW.flushTimers()
check("  and never open", not W.IsShown())

-- By hand with notes waiting: they open, and count as seen.
login({ db = ALT, config = { whatsNewSeen = PREV } }, CUR)
W.Open()
check("by hand with notes waiting: those", W.IsShown() and versions(T.showing()) == AltStable.RELEASES[1].version)
eq("  seen", AltStableConfig.whatsNewSeen, CUR)

-- The game UI hidden (the sheet's camera presentation hides UIParent): the
-- window is lifted out from under it, by hand and after an update, and goes
-- back under it once closed (Codex review of #621).
do
    local lifted = {}
    AltStable.IsGameUIHidden = function() return true end
    AltStable.LiftAboveHiddenUI = function(f, state, strata)
        lifted[#lifted + 1] = { state = state, strata = strata }
        if state then f:SetParent(nil) else f:SetParent(UIParent) end
    end
    login({ db = ALT, config = { whatsNewSeen = PREV } }, CUR)
    UIParent:Hide()
    WoW.flushTimers()
    check("UI hidden, after an update: the window is visible", T.frame():IsVisible())
    eq("  lifted to DIALOG", lifted[#lifted] and lifted[#lifted].strata, "DIALOG")
    eq("  and counted as seen", AltStableConfig.whatsNewSeen, CUR)
    T.frame():Hide()
    check("  closed: back under UIParent", lifted[#lifted].state == false and T.frame():GetParent() == UIParent)
    W.Open()
    check("UI hidden, by hand: visible too", T.frame():IsVisible())
    T.frame():Hide()
    AltStable.IsGameUIHidden = function() return false end
    W.Open()
    check("UI shown: not lifted", lifted[#lifted].state == false and T.frame():GetParent() == UIParent)
    UIParent:Show()
    check("  and visible with it", T.frame():IsVisible())
    T.frame():Hide()
    AltStable.IsGameUIHidden, AltStable.LiftAboveHiddenUI = nil, nil
end

-- No notes at all (an empty table): by hand says so.
local saved = AltStable.RELEASES
AltStable.RELEASES = {}
T.reset()
W.Open()
check("no notes: a line, no window", not W.IsShown() and printed[#printed] == "No release notes in this build.")
AltStable.RELEASES = saved

-- The wiring: the slash command, the help line, the Options box and button,
-- and the TOC's order.
local core = io.open("Core.lua"):read("*a")
check("/alts whatsnew opens it", core:find('cmd == "whatsnew"', 1, true) ~= nil
      and core:find("AltStable.WhatsNew.Open()", 1, true) ~= nil)
check("  in /alts help", core:find("/alts whatsnew|r", 1, true) ~= nil)
local ui = io.open("SheetUI.lua"):read("*a")
check("Options: the box and the button", ui:find('MakeOptCheckRow("whatsNew", "Show what\'s new after an update"', 1, true) ~= nil
      and ui:find("AltStable.WhatsNew.SetEnabled(checked)", 1, true) ~= nil
      and ui:find('AltStable.MakeButton(optionsFrame, 120, 22, "What\'s new")', 1, true) ~= nil)
local toc = io.open("AltStable.toc"):read("*a")
check("the TOC loads Releases.lua, then WhatsNew.lua", toc:find("Releases.lua\r?\nWhatsNew.lua") ~= nil)

------------------------------------------------------------
-- The layout: one line per paragraph, heading and bullet, a bullet's text
-- hanging beside its mark (owner, 2026-12-06)
------------------------------------------------------------
do
    -- The repo's stub gives every string 10; here, a wrap at the width set
    -- (6 per character, 14 a line), as the kit's core counts it.
    local baseHeight = WoW.Methods.GetStringHeight
    WoW.Methods.GetStringHeight = function(fs)
        local t, w = fs._text or "", fs:GetWidth() or 0
        if t == "" then return 0 end
        return (w > 0 and math.max(1, math.ceil(#t * 6 / w)) or 1) * 14
    end
    local wrap = string.rep("word ", 200)   -- wraps over several lines
    W.Show({ { version = "1.2.0", summary = { wrap }, sections = { { title = "New",
             items = { B .. wrap, SUB .. wrap, B .. "short" } } } } })
    local rows = T.frame().rows
    local function x(fs) local _, _, _, px = fs:GetPoint(1); return px end
    local function y(fs) local _, _, _, _, py = fs:GetPoint(1); return py end
    eq("a paragraph from the left edge", x(rows[2].text), 0)
    eq("a bullet's mark at the left edge", x(rows[4].mark), 0)
    eq("  its text beside it", x(rows[4].text), 14)
    eq("  as wide as what's left, so its wrapped lines hang beside the mark",
       rows[4].text:GetWidth(), W.WIDTH - 64 - 14)
    check("a sub-bullet's mark one step in", x(rows[5].mark) > x(rows[4].mark))
    eq("  its text further in", x(rows[5].text), 32)
    check("no mark on a paragraph", not rows[2].mark:IsShown())
    check("  (a wrapped bullet is taller than a short one)",
          rows[4].text:GetStringHeight() > rows[6].text:GetStringHeight())
    check("each line under the one before, past its wrapped lines and a gap",
          y(rows[5].text) < y(rows[4].text) - rows[4].text:GetStringHeight())
    eq("  the scroll area holds them all", T.frame().child:GetHeight(),
       -y(rows[6].text) + rows[6].text:GetStringHeight())
    -- Other notes the next time: a bullet's row now a paragraph's, fewer lines.
    W.Show({ { version = "1.0.0", summary = { "One.", "Two.", "Three." }, sections = {} } })
    check("a bullet's row reused for a paragraph: no mark", rows[4].text:IsShown() and not rows[4].mark:IsShown())
    check("fewer lines: the extra ones hidden", not rows[5].text:IsShown() and not rows[5].mark:IsShown())
    T.frame():Hide()
    WoW.Methods.GetStringHeight = baseHeight
end

------------------------------------------------------------
-- The theme picked in Options, as the item search has it (owner, 2026-12-06)
------------------------------------------------------------
-- The glass skin off (no SkinWindow here): the flat dark backdrop.
eq("glass off: the flat backdrop", T.frame():GetBackdrop() and T.frame():GetBackdrop().bgFile,
   "Interface/Buttons/WHITE8X8")
check("  no reading surface", T.frame().surface == nil)
-- The glass skin on: its small window, the notes on the sheet's opaque
-- reading surface inside its corners, the text shadowed. The module is loaded
-- again, so the window is built with it.
do
    local skinned, texts = {}, {}
    local mask = T.frame():CreateTexture()
    AltStable.SkinIsGlass = function() return true end
    AltStable.SkinWindow = function(f, size)
        skinned[#skinned + 1] = size
        f._glass = { mask = mask }
        return f._glass
    end
    AltStable.SkinDataColor = function() return { 0.11, 0.12, 0.13, 1 } end
    AltStable.SkinText = function(fs) texts[fs] = true end
    T.frame():Hide()
    dofile("WhatsNew.lua")
    local W2, T2 = AltStable.WhatsNew, AltStable.WhatsNew._test
    W2.Open()
    local f = T2.frame()
    check("glass on: the window opens", f:IsShown())
    eq("  as the glass skin's small window", skinned[1], "small")
    check("  no flat backdrop over it", f:GetBackdrop() == nil)
    local surface = f.surface
    check("  the notes on a reading surface", surface ~= nil)
    local c = surface and (surface._color or surface._colorTexture) or {}
    eq("  the sheet's own colour", c[1], 0.11)
    eq("  opaque", c[4], 1)
    eq("  inside the window's corners", surface and surface:GetMaskTexture(1), mask)
    check("  the title's text skinned", texts[f.title] == true)
    check("  and the tick's label", texts[f.dontShowLabel] == true)
    f:Hide()
    AltStable.SkinIsGlass, AltStable.SkinWindow, AltStable.SkinDataColor, AltStable.SkinText = nil, nil, nil, nil
end

WoW.finish("test_whatsnew", passed, failed)
