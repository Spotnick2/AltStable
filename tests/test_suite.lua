------------------------------------------------------------
-- test_suite.lua — following Glass UI's suite theme and look (#261)
--
-- Glass UI is faked here as its contract says it is (GlassUI.Suite, API 1:
-- Theme, Report, Look, Accent, Open), so what is tested is AltStable's side:
-- when it follows, what it builds, what it reports, and that its own saved
-- appearance is never touched and every write path refuses while it follows.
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
local function near(name, got, want)
    check(name, type(got) == "number" and math.abs(got - want) < 1e-6,
          "got " .. tostring(got) .. ", want " .. tostring(want))
end

AltStable, AltStableDB, AltStableConfig = {}, {}, {}
dofile("Compat.lua")
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("tests/libshowcase.lua"); LoadShowcase("AltStable")
dofile("Theme.lua")
dofile("Skin.lua")
dofile("Prompt.lua")
assert(loadfile("Core.lua"))()
dofile("Scanner.lua")
dofile("Reputations.lua")
dofile("Config.lua")
dofile("WorldBuffs.lua")
dofile("Toasts.lua")
dofile("Columns.lua")
dofile("Cooldowns.lua")
dofile("RowRenderer.lua")
dofile("CharacterMenu.lua")
dofile("ItemActions.lua")
dofile("SidebarLayout.lua"); dofile("Filter.lua"); dofile("SheetUI.lua")
dofile("PublicAPI.lua")

AltStable.EnsureConfigDefaults()

local T = AltStable._test
local ICE = { 0.65, 0.835, 0.905 }

-- Glass UI as its contract has it. `opts.preset`: the answer to Theme; nil
-- answers "not-following". `opts.throw`: Theme errors.
local reports
local function fakeSuite(opts)
    reports = {}
    local S = { API = opts.api or 1 }
    S.Theme = function(addon)
        S.asked = addon
        if opts.throw then error("boom") end
        if opts.preset then return { name = "pearl", preset = opts.preset } end
        return nil, "not-following"
    end
    S.Report = function(addon, state) reports[#reports + 1] = { addon = addon, state = state } end
    S.Look = function() return opts.look end
    S.Accent = function(name)
        local c = ({ gold = { 1, 0.82, 0 }, ice = ICE })[name]
        return c and { c[1], c[2], c[3] }
    end
    S.Open = function() S.opened = true; return true end
    -- Suite.Body only when asked for: without it, our own copy is the body.
    if opts.body then S.Body = function(tint) return opts.body[tint] end end
    GlassUI = { Suite = S }
    return S
end

-- A new session: nothing decided, the given saved appearance.
local function session(saved)
    AltStableConfig.skin = saved and saved.skin
    AltStableConfig.skinClassTint = saved and saved.classTint or false
    AltStableConfig.skinClean = not (saved and saved.clean == false)
    AltStableConfig.theme = saved and saved.theme or "dark"
    AltStable._ResetSkinCache()
end

local SAVED = { skin = "reflective", classTint = true, clean = false, theme = "class" }
local function savedUntouched(label)
    check(label, AltStableConfig.skin == "reflective" and AltStableConfig.skinClassTint == true
        and AltStableConfig.skinClean == false and AltStableConfig.theme == "class",
        ("%s %s %s %s"):format(tostring(AltStableConfig.skin), tostring(AltStableConfig.skinClassTint),
            tostring(AltStableConfig.skinClean), tostring(AltStableConfig.theme)))
end

------------------------------------------------------------
-- No Glass UI, or one that does not speak API 1: our own look, no report
------------------------------------------------------------
do
    GlassUI = nil
    session(SAVED)
    eq("without Glass UI the saved skin is worn", AltStable.SkinName(), "reflective")
    check("  not following", not AltStable.SuiteFollowing())
    eq("  our accent", select(1, AltStable.GetAccentRGB()), select(1, AltStable.GetClassRGB(select(2, UnitClass("player")))))

    local S = fakeSuite({ api = 2, preset = "pearl" })
    session(SAVED)
    eq("a Glass UI speaking another API counts as absent", AltStable.SkinName(), "reflective")
    eq("  it is not even asked", S.asked, nil)
    eq("  and gets no report", #reports, 0)

    GlassUI = { Suite = "junk" }
    session(SAVED)
    eq("a Suite that is not a table counts as absent", AltStable.SkinName(), "reflective")
end

------------------------------------------------------------
-- Glass UI says follow: Pearl, its tint, its accent
------------------------------------------------------------
do
    local S = fakeSuite({ preset = "pearl", look = { tint = "smoked", accent = "ice" } })
    session(SAVED)
    eq("following, the suite's tint is the skin", AltStable.SkinName(), "smoked")
    eq("  asked as AltStable", S.asked, "AltStable")
    check("  following", AltStable.SuiteFollowing())
    eq("  the material is Pearl", AltStable.Glass.preset, "pearl")
    check("  built clean (no grain)", AltStable.SkinClean() == true)
    eq("  no class-coloured glass on a smoked tint", AltStable.SkinClassTint(), false)
    local r, g, b = AltStable.GetAccentRGB()
    check("  the accent is the suite's", r == ICE[1] and g == ICE[2] and b == ICE[3],
          ("%s %s %s"):format(tostring(r), tostring(g), tostring(b)))
    savedUntouched("  our own appearance is kept, untouched")

    -- The wash: Pearl's own, scaled as smoked scales clear's.
    local pearlWash = AltStable.Glass.STYLE.wash
    local f = CreateFrame("Frame", nil, UIParent)
    f:SetSize(200, 200)
    AltStable.SkinWindow(f, "large")
    near("  the wash is Pearl's, scaled for smoked", AltStable.Glass.STYLE.wash,
         pearlWash * AltStable.SKINS.smoked.wash / AltStable.SKINS.clear.wash)
    eq("  and the grain stays off", AltStable.Glass.STYLE.grain, 0)

    -- The report.
    eq("one report", #reports, 1)
    local st = reports[1] and reports[1].state or {}
    eq("  as AltStable", reports[1] and reports[1].addon, "AltStable")
    eq("  api 1", st.api, 1)
    eq("  built pearl", st.built, "pearl")
    eq("  no reason", st.reason, nil)
    eq("  not live: a suite change waits for a reload", st.live, false)
    check("  the look it built", st.look and st.look.tint == "smoked" and st.look.accent == "ice")
    eq("  a way to our options", type(st.options), "function")

    -- From Glass UI's page, which sits in Blizzard's Settings window: that
    -- closes first, or the sheet opens under it (#702).
    do
        local realOpen, realPrint = AltStable.OpenConfig, AltStable.Print
        local realPanel, realCombat = rawget(_G, "SettingsPanel"), InCombatLockdown
        local log, said, combat = {}, nil, false
        local unapplied, sticks = false, false
        AltStable.OpenConfig = function() log[#log + 1] = "open" end
        AltStable.Print = function(m) said = m end
        InCombatLockdown = function() return combat end
        local shown = true
        SettingsPanel = {
            IsShown = function() return shown end,
            HasUnappliedSettings = function() return unapplied end,
            Close = function(_, skip)
                log[#log + 1] = "close " .. tostring(skip)
                if not sticks then shown = false end
            end,
        }
        local function go() log, said = {}, nil; st.options(); return table.concat(log, ", ") end

        eq("  Settings closes first, not back to the Game Menu", go(), "close true, open")
        eq("    nothing to say", said, nil)
        eq("  Settings not open: just ours", go(), "open")
        shown, unapplied = true, true
        eq("  unapplied settings: nothing closes or opens", go(), "")
        check("    and a line says why", said ~= nil and said:find("applied", 1, true) ~= nil, said)
        unapplied, combat = false, true
        eq("  in combat: nothing closes or opens", go(), "")
        check("    and a line says why", said ~= nil and said:find("combat", 1, true) ~= nil, said)
        combat, sticks = false, true
        eq("  a Settings window that stays: not opened under it", go(), "close true")
        check("    and a line says why", said ~= nil, said)

        AltStable.OpenConfig, AltStable.Print = realOpen, realPrint
        SettingsPanel, InCombatLockdown = realPanel, realCombat
    end
    check("  its own backing, and no look key of its own",
          st.own and st.own.backing == true and st.own.tint == nil and st.own.accent == nil)
    eq("  the MINOR it ran on", st.minor, AltStable.GlassMinor())

    -- Once per session: asking again changes nothing and reports nothing.
    AltStable.SuiteStart()
    AltStable.SkinName()
    eq("decided once per session", #reports, 1)
end

-- Glass UI's body numbers, when it has Suite.Body: its own, not our copy.
do
    fakeSuite({ preset = "pearl", look = { tint = "smoked", accent = "gold" },
                body = { smoked = { tint = { 0.01, 0.02, 0.03, 0.5 }, wash = 0.5,
                                    backing = { 0, 0, 0, 0.9 } },
                         class = { classShade = 0.25, wash = 2, backing = { 0, 0, 0, 0.3 } } } })
    session(SAVED)
    AltStable.SkinName()
    local pearlWash = AltStable.Glass.STYLE.wash
    local f = CreateFrame("Frame", nil, UIParent)
    f:SetSize(200, 200)
    AltStable.SkinWindow(f, "large")
    local t = AltStable.Glass.STYLE.tint
    check("the window's body is Glass UI's", t[1] == 0.01 and t[2] == 0.02 and t[3] == 0.03 and t[4] == 0.5,
          ("%s %s %s %s"):format(tostring(t[1]), tostring(t[2]), tostring(t[3]), tostring(t[4])))
    near("  the wash is Pearl's times its factor", AltStable.Glass.STYLE.wash, pearlWash * 0.5)

    -- A class body: clear glass, shaded by Glass UI's classShade.
    fakeSuite({ preset = "pearl", look = { tint = "class", accent = "gold" },
                body = { class = { classShade = 0.25, wash = 2, backing = { 0, 0, 0, 0.3 } } } })
    session(SAVED)
    AltStable.SkinName()
    local shaded
    local realTint, realColors = AltStable.Glass.SetSurfaceTint, RAID_CLASS_COLORS
    local cr = 0.8
    RAID_CLASS_COLORS = { [select(2, UnitClass("player"))] = { r = cr, g = 0.4, b = 0.2 } }
    AltStable.Glass.SetSurfaceTint = function(_, r) shaded = r end
    AltStable.SkinApplyClassTint({})
    AltStable.Glass.SetSurfaceTint, RAID_CLASS_COLORS = realTint, realColors
    near("a class body uses Glass UI's classShade", shaded, cr * 0.25)
    f = CreateFrame("Frame", nil, UIParent)
    f:SetSize(200, 200)
    AltStable.SkinWindow(f, "large")
    eq("  over clear glass", AltStable.Glass.STYLE.tint[4], AltStable.SKINS.clear.tint[4])

    -- Junk from Body: our copy instead.
    fakeSuite({ preset = "pearl", look = { tint = "smoked", accent = "gold" },
                body = { smoked = { tint = "dark", wash = "lots" } } })
    session(SAVED)
    AltStable.SkinName()
    f = CreateFrame("Frame", nil, UIParent)
    f:SetSize(200, 200)
    AltStable.SkinWindow(f, "large")
    eq("a body Glass UI cannot give is our smoked", AltStable.Glass.STYLE.tint[4], AltStable.SKINS.smoked.tint[4])

    -- A good wash with a junk tint is still junk.
    fakeSuite({ preset = "pearl", look = { tint = "smoked", accent = "gold" },
                body = { smoked = { tint = "dark", wash = 1 } } })
    session(SAVED)
    AltStable.SkinName()
    f = CreateFrame("Frame", nil, UIParent)
    f:SetSize(200, 200)
    AltStable.SkinWindow(f, "large")
    eq("  so is one with a good wash and a junk tint", AltStable.Glass.STYLE.tint[4], AltStable.SKINS.smoked.tint[4])
end

do
    fakeSuite({ preset = "pearl", look = { tint = "class", accent = "gold" } })
    session(SAVED)
    eq("the class tint is clear glass", AltStable.SkinName(), "clear")
    eq("  in the class colour", AltStable.SkinClassTint(), true)
    local r = AltStable.GetAccentRGB()
    eq("  a gold accent is gold, not our class accent", r, 1)

    fakeSuite({ preset = "pearl", look = { tint = "clear", accent = "neon" } })
    session(SAVED)
    -- The accent never starts the decision on its own; the skin does.
    eq("before the decision, the accent is our own", select(1, AltStable.GetAccentRGB()),
       select(1, AltStable.GetClassRGB(select(2, UnitClass("player")))))
    AltStable.SkinName()
    eq("an accent Glass UI cannot name falls back to gold", select(2, AltStable.GetAccentRGB()), 0.82)
    check("  and is reported as gold", reports[1].state.look.accent == "gold")

    fakeSuite({ preset = "pearl", look = { tint = "plaid", accent = "ice" } })
    session(SAVED)
    eq("a tint we do not know is clear", AltStable.SkinName(), "clear")
end

------------------------------------------------------------
-- Not following, Theme failing, Pearl failing: our own look
------------------------------------------------------------
do
    fakeSuite({})
    session(SAVED)
    eq("not following: the saved skin", AltStable.SkinName(), "reflective")
    eq("  the saved look", AltStable.SkinClean(), false)
    eq("  reported, built nothing", reports[1] and reports[1].state.built, nil)
    eq("  and no failure", reports[1] and reports[1].state.reason, nil)

    fakeSuite({ throw = true })
    session(SAVED)
    eq("Theme throwing: our own look", AltStable.SkinName(), "reflective")
    check("  not following", not AltStable.SuiteFollowing())

    -- An older LibGlass won the race: New errors on "pearl".
    local realUse = AltStable.UseGlassPreset
    AltStable.UseGlassPreset = function() return false, "library-too-old" end
    fakeSuite({ preset = "pearl", look = { tint = "smoked", accent = "ice" } })
    session(SAVED)
    eq("Pearl not built: our own look", AltStable.SkinName(), "reflective")
    check("  not following", not AltStable.SuiteFollowing())
    eq("  reported with the reason", reports[1] and reports[1].state.reason, "library-too-old")
    eq("  and built nothing", reports[1] and reports[1].state.built, nil)
    AltStable.UseGlassPreset = realUse

    -- The real one against a library without Pearl: the reason is the MINOR's.
    local realMinor = AltStable.GlassMinor
    AltStable.GlassMinor = function() return 10 end
    local realNew = LibStub("LibGlass-1.0").New
    LibStub("LibGlass-1.0").New = function() error("unknown preset") end
    local ok, why = AltStable.UseGlassPreset("nacre")
    eq("an older library's error is library-too-old", why, "library-too-old")
    check("  and not a success", ok == false)
    AltStable.GlassMinor = function() return 11 end
    ok, why = AltStable.UseGlassPreset("nacre2")
    eq("  a current one failing is build-failed", why, "build-failed")
    LibStub("LibGlass-1.0").New = realNew
    AltStable.GlassMinor = realMinor
end

------------------------------------------------------------
-- Every write path refuses while following
------------------------------------------------------------
do
    local S = fakeSuite({ preset = "pearl", look = { tint = "smoked", accent = "ice" } })
    session(SAVED)
    AltStable.SkinName()
    AltStable.EnsureSheetVisible()

    WoW.chatOut = {}
    SlashCmdList["ALTSTABLE"]("skin clear")
    savedUntouched("/alts skin does not write while following")
    check("  it says where the skin is set", table.concat(WoW.chatOut, "\n"):find("Glass UI", 1, true) ~= nil)

    for _, list in ipairs({ T.skinBtns, T.tintBtns, T.lookBtns }) do
        for _, b in ipairs(list) do b:GetScript("OnClick")(b) end
    end
    savedUntouched("the skin, glass and look buttons do not write while following")

    T.RefreshSkinRow()
    local C = T.LookCard
    check("following, a card says so", C.card:IsShown())
    local what = C.what:GetText() or ""
    check("  naming what the window is wearing", what:find("Pearl", 1, true) and what:find("Smoked", 1, true)
          and what:find("Ice", 1, true), what)
    -- Another look picked in Glass UI since: the card says what it wears and
    -- what a reload brings (#702).
    local plainNote = C.note:GetText() or ""
    check("  nothing picked since: no word of one", plainNote:find("Picked in", 1, true) == nil, plainNote)
    local look = S.Look
    S.Look = function() return { tint = "clear", accent = "gold" } end
    T.RefreshSkinRow()
    check("  another picked since: named, until a reload", (C.note:GetText() or ""):find(
          "Picked in Glass UI: clear glass, gold accent. Reload to see it here.", 1, true) ~= nil, C.note:GetText())
    eq("    beside what it still wears", C.what:GetText(), what)
    S.Look = look
    T.RefreshSkinRow()
    eq("  picked back: the note as it was", C.note:GetText(), plainNote)
    local hiddenRows = 0
    for _, r in ipairs(C.rows) do if not r:IsShown() then hiddenRows = hiddenRows + 1 end end
    eq("  in place of the skin, glass, look and accent rows", hiddenRows, #C.rows)
    check("  the skin buttons among them", not T.skinBtns[1]:IsShown())
    check("  and no reload line", not T.SkinReloadButton():IsShown())
    C.open:GetScript("OnClick")(C.open)
    check("  its button opens Glass UI", S.opened == true)

    -- Compact: the card is as tall as its note wraps, and what is below it
    -- (the camera rows, Scale) moves up into the room the rows left.
    local camY = select(5, T.OptCamera.camera:GetPoint(1))
    local h = C.card:GetHeight()
    check("  the card is compact", h < C.area - 40, h .. " of " .. C.area)
    eq("  the rows below close up to just under it", C.flow.used, h + 10)
    local _, _, _, bx = C.open:GetPoint(1)
    check("  its button on the right", (C.open:GetPoint(1)) == "TOPRIGHT" and bx < 0)
    eq("  a neutral button, as Reset and Add", C.open.lbl and C.open.lbl:GetText(), "Open Glass UI")
    check("  with a soft rim, as is the card's", C.open._backdropBorder and C.open._backdropBorder[4] < 0.3
          and C.card._backdropBorder and C.card._backdropBorder[4] < 0.3)
    local _, _, _, wx = C.what:GetPoint(2)
    check("  the look line stops short of it", wx <= -(14 + 120), tostring(wx))
    -- A narrow window wraps the note onto more lines: the card grows with it.
    local realH = C.note.GetStringHeight
    C.note.GetStringHeight = function() return 40 end
    C.card:GetScript("OnSizeChanged")(C.card)
    eq("  a note on more lines makes the card taller", C.card:GetHeight(), 58 + 40 + 12)
    eq("  and moves the rows below down with it", C.flow.used, 58 + 40 + 12 + 10)
    local camY2 = select(5, T.OptCamera.camera:GetPoint(1))
    eq("  by exactly the difference", camY - camY2, (58 + 40 + 12) - h)
    C.note.GetStringHeight = realH
    C.fit()
    -- The note wraps between a left and a right edge on ONE horizontal: a
    -- RIGHT anchor would pin its middle to the card's and give it no height.
    local p1, r1, rp1, _, y1 = C.note:GetPoint(1)
    local p2, r2, rp2, _, y2 = C.note:GetPoint(2)
    eq("  the note's edges: top-left and top-right", (p1 or "") .. "," .. (p2 or ""), "TOPLEFT,TOPRIGHT")
    check("  on one line, both to the card", r1 == C.card and r2 == C.card and y1 == y2
          and rp1 == "TOPLEFT" and rp2 == "TOPRIGHT", tostring(y1) .. " vs " .. tostring(y2))
    check("  its first line inside the card", -y1 + 12 < C.card:GetHeight(), tostring(y1) .. " in " .. tostring(C.card:GetHeight()))

    -- Back to our own look: the rows are ours again.
    fakeSuite({})
    session(SAVED)
    T.RefreshSkinRow()
    check("not following, no card", not C.card:IsShown())
    eq("  the rows keep their full room", C.flow.used, C.area)
    check("  the rows are back", T.skinBtns[1]:IsShown() and C.rows[1]:IsShown())
    eq("  and the button reloads again", T.SkinReloadButton():GetText(), "Reload")
    local cb = T.lookBtns[2]
    cb:GetScript("OnClick")(cb)
    eq("  and they write", AltStableConfig.skinClean, true)
end

WoW.finish("test_suite", passed, failed)
