------------------------------------------------------------
-- test_sheetui.lua — the sheet, executed
--
-- SheetUI.lua now BUILDS under tests/wow_stubs.lua: ShowSheet creates its
-- frames and Refresh draws a pass. That matters because the alternative was
-- grepping the source, and a source check cannot see the failure this file
-- exists to catch - a count declared local in one function and read in another
-- compiles as a nil global and errors on every single sheet build, while the
-- text of both lines looks exactly right.
--
-- What the stubs give up, stated plainly: every frame is a table that accepts
-- any call, geometry getters return fixed numbers, and nothing is drawn. So
-- this file asserts VALUES the sheet computes and text it sets, never layout.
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
-- The library and Glass.lua are loaded with the addon NAME, the way the client
-- passes it: LibGlass derives its media path from the host addon's name.
dofile("tests/libglass.lua"); LoadGlass("AltStable")
-- The camera showcase (LibShowcase-1.0), next in the TOC.
dofile("tests/libshowcase.lua"); LoadShowcase("AltStable")
dofile("Theme.lua")
dofile("Skin.lua")
dofile("Prompt.lua")   -- our prompts, before Core (TOC order)
assert(loadfile("Core.lua"))()
dofile("Scanner.lua")
dofile("Played.lua")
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
-- Capture.lua follows SheetUI in the .toc; the title-bar button hands off to it.
dofile("Capture.lua")
dofile("PublicAPI.lua")
dofile("Export.lua")

-- LibShowcase r12's login repair (#51) reads the saved-view slot at
-- PLAYER_LOGIN: AltStable hands its slot over at ADDON_LOADED, before that,
-- not only when the sheet opens (Codex review of #475).
do
    local f = AltStable._test.showcaseSlotFrame
    local lib = LibStub("LibShowcase-1.0")
    check("#475: the showcase slot is handed over at ADDON_LOADED", f ~= nil)
    if f and lib.VIEW_REPAIR_DB_KEY then
        local held = AltStable.Showcase.opts.savedViewSlot
        AltStableConfig.worldCameraSavedViewSlot = 3
        AltStableConfig[lib.VIEW_REPAIR_DB_KEY] = nil
        WoW.cvars.cameraSmoothStyle = "1"     -- a style that follows
        WoW.cvars.cameraView = "3"            -- left on the saved view by an older exit
        WoW.camera.view = 3
        f:GetScript("OnEvent")(f, "ADDON_LOADED", "SomeOtherAddon")
        eq("  not for another addon's load", AltStable.Showcase.opts.savedViewSlot, held)
        f:GetScript("OnEvent")(f, "ADDON_LOADED", "AltStable")
        eq("  ours: the configured slot", AltStable.Showcase.opts.savedViewSlot, 3)
        lib.eventFrame:GetScript("OnEvent")(lib.eventFrame, "PLAYER_LOGIN")
        eq("a player stuck on saved slot 3 is moved back to view 2 at login", WoW.camera.view, 2)
        eq("  and the repair is recorded once", AltStableConfig[lib.VIEW_REPAIR_DB_KEY], true)
        AltStableConfig.worldCameraSavedViewSlot = nil
        AltStable.Showcase.opts.savedViewSlot = held
        WoW.cvars.cameraView, WoW.cvars.cameraSmoothStyle = nil, nil
    end
end

-- The sidebar groups its tabs by default (#633, the owner 2026-12-07); a
-- player who unticks it keeps the flat list. Most of this file measures the
-- flat sidebar, so it's pinned flat here; the grouped block turns it on.
AltStable.EnsureConfigDefaults()
eq("the sidebar's tabs grouped by default", AltStableConfig.sidebarGrouped, true)
do
    local saved = AltStableConfig.sidebarGrouped
    AltStableConfig.sidebarGrouped = false
    AltStable.EnsureConfigDefaults()
    eq("  unticked, it stays the flat list", AltStableConfig.sidebarGrouped, false)
    AltStableConfig.sidebarGrouped = saved
end
AltStableConfig.sidebarGrouped = false

-- /alts export while the game UI is hidden (#434): a child of UIParent can't
-- be seen then, whatever its strata. It is lifted out, and closing it puts it
-- back under UIParent.
do
    local realHidden = AltStable.IsGameUIHidden
    AltStable.IsGameUIHidden = function() return true end
    UIParent:Hide()
    AltStable.ShowExport()
    local ex = _G["AltStableExport"]
    check("the export opened with the game UI hidden is lifted out from under UIParent",
          ex:GetParent() ~= UIParent, tostring(ex:GetParent()))
    check("  so it can be seen", ex:IsVisible() == true)
    ex:Hide()
    eq("closing it parents it back", ex:GetParent(), UIParent)
    UIParent:Show()
    AltStable.IsGameUIHidden = realHidden

    AltStable.ShowExport()
    eq("with the game UI shown it stays under UIParent", ex:GetParent(), UIParent)
    check("  and is seen", ex:IsVisible() == true)
    ex:Hide()

    -- Lifted, then opened again with the UI back (the sheet closed while it
    -- stayed open): it goes back under UIParent.
    AltStable.IsGameUIHidden = function() return true end
    UIParent:Hide()
    AltStable.ShowExport()
    UIParent:Show()
    AltStable.IsGameUIHidden = realHidden
    AltStable.ShowExport()
    eq("opened again with the UI shown, a lifted export goes back under UIParent", ex:GetParent(), UIParent)
    ex:Hide()
end

-- The export window follows the theme picked in Options, as the item search
-- has it (owner, 2026-12-06): built here with the glass skin on.
do
    local ex = _G["AltStableExport"]
    check("(the glass skin is on)", AltStable.SkinIsGlass())
    check("the export window wears the glass skin", ex._glass ~= nil)
    check("  not the old dialog border", not (ex:GetBackdrop() and ex:GetBackdrop().edgeFile
          == "Interface/DialogFrame/UI-DialogBox-Border"))
    local surface = ex.surface
    check("  its text on a reading surface", surface ~= nil)
    local col = surface and (surface._color or surface._colorTexture) or {}
    eq("  the sheet's own colour", col[1], AltStable.SkinDataColor()[1])
    eq("  opaque", col[4], 1)
    eq("  inside the window's corners", surface and surface:GetMaskTexture(1), ex._glass and ex._glass.mask)
    local sx, sy = ex.title:GetShadowOffset()
    check("  its title shadowed, as the skin's text is", sx == 1 and sy == -1)
    sx, sy = ex.how:GetShadowOffset()
    check("  and its instructions", sx == 1 and sy == -1)
end

local GOLD = 10000   -- copper per gold

-- Footer text carries colour codes between the numbers and their labels, so
-- "5 avg iLvl" is really "|cffaaaaaa5|r avg iLvl". Strip the markup before
-- asserting, or every check has to know the colours.
local function plain(s)
    if not s then return nil end
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""))
end

-- EnsureSheetVisible, not ShowSheet: ShowSheet TOGGLES, so calling it on an
-- already-open sheet closes it - and a closed sheet does not refresh, leaving
-- every later assertion reading a stale footer. That went unnoticed while the
-- stub's Hide() was a no-op; now that frames model shown-ness it matters.
local function build(db)
    AltStableDB = db
    local ok, err = pcall(AltStable.EnsureSheetVisible)
    check("the sheet builds", ok, tostring(err))
    if ok then
        local ok2, err2 = pcall(AltStable.RefreshSheet)
        check("  and refreshes", ok2, tostring(err2))
    end
    return plain(AltStable._test.FooterText())
end

------------------------------------------------------------
-- The footer totals
------------------------------------------------------------

local footer = build({
    a = { guid = "a", name = "Rich", class = "MAGE", realm = "R", level = 60,
          ilvl = 66, money = 123 * GOLD, lastUpdate = 1 },
    b = { guid = "b", name = "Poor", class = "ROGUE", realm = "R", level = 40,
          ilvl = 40, money = 7 * GOLD, lastUpdate = 1 },
})
check("the footer says something", footer ~= nil and #footer > 0, tostring(footer))
if footer then
    check("it counts the characters", footer:find("2", 1, true) ~= nil, footer)
    check("it totals the levels", footer:find("100", 1, true) ~= nil, footer)
    check("it totals the gold", footer:find("130", 1, true) ~= nil, footer)
    check("  with no unknown marker when every character has money",
          footer:find("unknown", 1, true) == nil, footer)
end

------------------------------------------------------------
-- Money that cannot be read (#49)
------------------------------------------------------------
-- On the measured PvP realm GetMoney returns a secret value, so the scan stores
-- nothing and the field is absent. Counting that as zero would present the sum
-- as the whole account's gold while quietly leaving a character out.

footer = build({
    a = { guid = "a", name = "Rich", class = "MAGE", realm = "R", level = 60,
          ilvl = 66, money = 123 * GOLD, lastUpdate = 1 },
    b = { guid = "b", name = "Secretive", class = "ROGUE", realm = "R", level = 40,
          ilvl = 40, lastUpdate = 1 },   -- no money field at all
})
if footer then
    check("the total still shows the gold it does know", footer:find("123", 1, true) ~= nil, footer)
    check("  and says one character is unknown", footer:find("(1 unknown)", 1, true) ~= nil, footer)
end

footer = build({
    a = { guid = "a", name = "One", class = "MAGE", realm = "R", level = 1, lastUpdate = 1 },
    b = { guid = "b", name = "Two", class = "ROGUE", realm = "R", level = 1, lastUpdate = 1 },
})
if footer then
    check("two unknown characters are both counted", footer:find("(2 unknown)", 1, true) ~= nil, footer)
end

------------------------------------------------------------
-- The average item level is rounded, like the column (#39)
------------------------------------------------------------

footer = build({
    a = { guid = "a", name = "A", class = "MAGE", realm = "R", level = 60, ilvl = 4.5,
          money = 0, lastUpdate = 1 },
    b = { guid = "b", name = "B", class = "ROGUE", realm = "R", level = 60, ilvl = 4.5,
          money = 0, lastUpdate = 1 },
})
if footer then
    check("the footer average is a whole number", footer:find("5 avg iLvl", 1, true) ~= nil, footer)
    check("  not one decimal place", footer:find("4.5 avg", 1, true) == nil, footer)
end

------------------------------------------------------------
-- Hidden characters (#21)
--
-- Hiding is a VIEW filter: the record stays in the database, keeps syncing and
-- keeps updating. So these checks watch the grid, the totals and the restore
-- list, and never the store.
------------------------------------------------------------

-- Refresh without re-running ShowSheet (which toggles).
local function refresh()
    local ok, err = pcall(AltStable.RefreshSheet)
    check("the sheet refreshes", ok, tostring(err))
    return plain(AltStable._test.FooterText())
end

local function joined(list) return table.concat(list, ",") end

AltStableConfig.hiddenCharacters = {}
footer = build({
    keep = { guid = "keep", name = "Keeper", class = "MAGE", realm = "R", level = 60,
             ilvl = 60, money = 100 * GOLD, lastUpdate = 1 },
    gone = { guid = "gone", name = "Goner", class = "ROGUE", realm = "R", level = 40,
             ilvl = 20, money = 50 * GOLD, lastUpdate = 1 },
})
eq("both characters start visible", joined(AltStable._test.DisplayNames()), "Keeper,Goner")

-- A right-click opens the MENU (#69). It used to raise "hide this character?"
-- directly, which spent the only right-click there is on one of the four things
-- that want it.
WoW.popups = {}
AltStable.ShowCharacterMenu(AltStableDB.gone)
check("a right-click opens the menu", AltStable._test.MenuIsShown())
eq("  and asks nothing yet", #WoW.popups, 0)

do
    local labels = table.concat(AltStable._test.MenuLabels(), "|")
    check("  the menu is titled with the character", labels:find("Goner", 1, true) ~= nil, labels)
    check("  and offers to hide it", labels:find("Hide", 1, true) ~= nil, labels)
end

-- Hiding is immediate and unconfirmed now. The confirmation existed because
-- the way back was a list in Options the user had no reason to have seen; the
-- footer toggle below is that way back, and it is on screen.
AltStable._test.MenuClick("hide")
eq("choosing Hide asks nothing", #WoW.popups, 0)
eq("  and hides the character there and then", AltStable.IsCharacterHidden("gone"), true)
eq("  the grid drops the row", joined(AltStable._test.DisplayNames()), "Keeper")
check("  and the menu closes behind it", AltStable._test.MenuIsShown() == false)

-- Reversed from the menu, which is the point of dropping the confirmation.
AltStable.ShowCharacterMenu(AltStableDB.gone)
do
    local labels = table.concat(AltStable._test.MenuLabels(), "|")
    check("a hidden character is offered Unhide, not Hide",
          labels:find("Unhide", 1, true) ~= nil, labels)
end
AltStable._test.MenuClick("unhide")
eq("  which puts it back", AltStable.IsCharacterHidden("gone"), false)
eq("  and the row returns", joined(AltStable._test.DisplayNames()), "Keeper,Goner")

-- Back to hidden for the footer checks below.
AltStable.ShowCharacterMenu(AltStableDB.gone)
AltStable._test.MenuClick("hide")
eq("hidden again for the totals checks", AltStable.IsCharacterHidden("gone"), true)

footer = refresh()
if footer then
    check("the footer counts only the visible characters",
          footer:find("1%s+chars") ~= nil, footer)
    check("  levels exclude the hidden one", footer:find("60%s+total levels") ~= nil, footer)
    check("  gold excludes the hidden one", footer:find("100", 1, true) ~= nil, footer)
    check("  and does not total all of it", footer:find("150", 1, true) == nil, footer)
    check("  the average iLvl excludes it too", footer:find("60 avg iLvl", 1, true) ~= nil, footer)
end

-- The marker moved OUT of the gold string into its own button, so that a click
-- on it can toggle the view without a click on the gold total doing the same.
-- Asserted on the button, not on the footer text, or the move would look like
-- the marker disappearing.
check("the gold string no longer carries the hidden marker",
      (footer or ""):find("hidden", 1, true) == nil, footer)
eq("a marker says how many were left out", AltStable._test.HiddenToggleText(),
   "|cff808080(1 hidden)|r")

-- The record itself is untouched: hiding is not deleting.
check("the character is still in the database",
      type(AltStableDB.gone) == "table" and AltStableDB.gone.name == "Goner")

-- The footer counts what the GRID lists (review of #126). Forget a character
-- while playing another, then log into it: the scan rewrites its record, and
-- nothing clears the tombstone. The grid shows it - so the footer must count
-- it, or the totals quietly disagree with the rows right above them.
AltStableConfig.hiddenCharacters = {}
AltStableConfig.forgottenCharacters = { gone = { stamp = 1, name = "Goner" } }
footer = refresh()
eq("a forgotten character with a record again is listed", joined(AltStable._test.DisplayNames()), "Keeper,Goner")
if footer then
    check("  and the footer counts it as the grid does", footer:find("2%s+chars") ~= nil, footer)
    check("  gold included", footer:find("150", 1, true) ~= nil, footer)
end
-- And through AltStable's OWN arithmetic, not the public GetTotals: another
-- addon wrapping that (it is a writable field on a global) must not be able to
-- change what AltStable's footer says.
local realGetTotals = AltStable.GetTotals
AltStable.GetTotals = function() return { money = 0, unknown = 0, characters = 0, hidden = 0, levels = 0 } end
footer = refresh()
AltStable.GetTotals = realGetTotals
if footer then
    check("another addon wrapping GetTotals does not change the footer",
          footer:find("2%s+chars") ~= nil, footer)
end
AltStableConfig.forgottenCharacters = nil
AltStableConfig.hiddenCharacters = { gone = true }

------------------------------------------------------------
-- The opening fade can be finished from outside
------------------------------------------------------------
-- It owns the sheet's alpha for 0.22 seconds, and the portrait capture
-- borrows that alpha to hide the sheet for the shot. A capture starting
-- inside the fade read 0 - or a third of the way up - while the fade carried
-- on to 1 under its own timer, and the restore afterwards wrote the stale
-- number back. A sheet shown and completely invisible, with nothing on screen
-- to explain it.

do
    AltStableConfig.enableOpenAnimation = true
    -- A scale that is NOT the fallback, or the settled-scale check below
    -- compares 1.0 against 1.0 and a hardcoded SetScale(1) passes it.
    AltStableConfig.scale = 1.4
    local sheet = CreateFrame("Frame", nil, UIParent)   -- floating, as the sheet is (#593)
    sheet:SetAlpha(1)

    AltStable._PlayOpenAnimation(sheet)
    eq("the fade starts the sheet invisible", sheet:GetAlpha(), 0)

    check("the fade reports that it finished something",
          AltStable.FinishOpenAnimation() == true)
    eq("  and leaves the sheet at its settled alpha", sheet:GetAlpha(), 1)
    eq("  and its settled scale", sheet:GetScale(), 1.4)

    -- Idempotent, and honest about it: anything about to borrow the alpha
    -- calls this whether or not a fade is running, so "nothing to finish" has
    -- to be a normal answer rather than a second write.
    sheet:SetAlpha(0.5)
    check("finishing again reports there was nothing to do",
          AltStable.FinishOpenAnimation() == false)
    eq("  and touches nothing", sheet:GetAlpha(), 0.5)

    -- Mid-fade, not only at the start: the capture can land anywhere in the
    -- 0.22 seconds.
    sheet:SetAlpha(1)
    AltStable._PlayOpenAnimation(sheet)
    local tick = AltStable._test.OpenAnimTick()
    if tick then tick(0.1) end
    check("part way through, the sheet is part way faded",
          sheet:GetAlpha() > 0 and sheet:GetAlpha() < 1, tostring(sheet:GetAlpha()))
    AltStable.FinishOpenAnimation()
    eq("  and finishing still lands on 1", sheet:GetAlpha(), 1)

    -- It still has to END BY ITSELF.
    --
    -- FinishOpenAnimation is now the only thing that stops the runner, and it
    -- bails when `target` is nil - so a terminal condition that never fires
    -- leaves a shown runner writing alpha and scale every frame for the rest
    -- of the session, holding a live reference to the sheet. Nothing here
    -- noticed: changing `p >= 1` to `p >= 99` left every check passing.
    sheet:SetAlpha(1)
    AltStable._PlayOpenAnimation(sheet)
    local run = AltStable._test.OpenAnimTick()
    run(0.3)                                    -- past the 0.22s duration
    eq("the fade ends on its own", sheet:GetAlpha(), 1)
    eq("  at the settled scale", sheet:GetScale(), 1.4)
    check("  and really has stopped, not merely arrived",
          AltStable.FinishOpenAnimation() == false,
          "a runner still holding the sheet would report there was work to do")

    -- Lifted out from under UIParent (presentation mode), with a UI scale:
    -- the lift gave it UIParent's effective scale to keep its size, and the
    -- fade keeps it - it used to end at AltStable's alone, 1.55 times bigger
    -- at the owner's UI scale (#593).
    do
        local heldUI = UIParent:GetScale()
        UIParent:SetScale(0.64)
        local parented = CreateFrame("Frame", nil, UIParent)
        AltStable._PlayOpenAnimation(parented)
        AltStable.FinishOpenAnimation()
        eq("under UIParent: the fade ends at AltStable's scale", parented:GetScale(), 1.4)
        local lifted = CreateFrame("Frame", nil, UIParent)
        lifted:SetParent(nil)
        AltStable._PlayOpenAnimation(lifted)
        check("lifted: the fade starts under its resting scale", lifted:GetScale() < 1.4 * 0.64,
              tostring(lifted:GetScale()))
        AltStable.FinishOpenAnimation()
        check("  and ends at AltStable's scale times the UI's", math.abs(lifted:GetScale() - 1.4 * 0.64) < 1e-9,
              tostring(lifted:GetScale()))
        check("  the same size on screen as under UIParent",
              math.abs(lifted:GetEffectiveScale() - parented:GetEffectiveScale()) < 1e-9,
              lifted:GetEffectiveScale() .. " vs " .. parented:GetEffectiveScale())
        -- Put back under UIParent mid-fade (the presentation ending): the fade
        -- lands where it is then, not where it started.
        AltStable._PlayOpenAnimation(lifted)
        AltStable._test.OpenAnimTick()(0.1)
        lifted:SetParent(UIParent)
        AltStable._test.OpenAnimTick()(0.05)
        check("dropped mid-fade: on its way to AltStable's scale alone", lifted:GetScale() < 1.4
              and lifted:GetScale() > 1.4 * 0.96, tostring(lifted:GetScale()))
        AltStable._test.OpenAnimTick()(0.3)
        eq("  and ends there by itself", lifted:GetScale(), 1.4)
        lifted:SetParent(nil)
        AltStable._PlayOpenAnimation(lifted)
        lifted:SetParent(UIParent)
        AltStable.FinishOpenAnimation()
        eq("  or finished from outside", lifted:GetScale(), 1.4)
        UIParent:SetScale(heldUI)
    end

    -- The title-bar button is the capture (#89): one path, Capture.lua's, which
    -- settles this fade before borrowing the alpha (pinned in test_capture).
    -- It used to run a second, single-shot path of its own that raced the
    -- fade; that path is gone, and the button must not grow another.
    do
        local asked = 0
        local realPortrait = AltStable.CapturePortrait
        AltStable.CapturePortrait = function() asked = asked + 1; return true end
        local shotsBefore = WoW.screenshots
        AltStable._test.ClickCaptureButton()
        eq("the capture button hands the capture to Capture.lua", asked, 1)
        eq("  and takes no picture of its own", WoW.screenshots, shotsBefore)
        AltStable.CapturePortrait = realPortrait
    end

    AltStableConfig.enableOpenAnimation = nil
    AltStableConfig.scale = nil
end

------------------------------------------------------------
-- An item's popup goes with the sheet (#584, Codex review of #586): it is
-- parented to nothing, so a copy line opened in presentation mode would stay
-- up, with the keyboard, once the sheet closed and the game UI came back.
------------------------------------------------------------
do
    local Items = AltStable.Items
    AltStable.EnsureSheetVisible()
    local pane = CreateFrame("Frame", nil, AltStableSheet)
    local cell = CreateFrame("Button", nil, pane)
    local uiHidden = AltStable.IsGameUIHidden
    AltStable.IsGameUIHidden = function() return true end
    WoW.keys = { shift = true }
    Items.Click(cell, "LeftButton", { link = "|Hitem:2589|h[Linen Cloth]|h" })
    WoW.keys = {}
    AltStable.IsGameUIHidden = uiHidden
    local pop = Items._test.Popup()
    check("(Shift-click in a sheet pane, the UI hidden: the copy line)",
          pop ~= nil and pop:IsShown() and pop.mode == "copy")
    AltStable.ShowSheet()
    check("  the sheet did close", AltStableSheet:IsShown() == false)
    check("closing the sheet takes an item's popup with it", pop ~= nil and not pop:IsShown())
    check("  and the keyboard", pop ~= nil and not pop.box:HasFocus())
end

------------------------------------------------------------
-- The menu does not outlive the window that raised it (#69)
------------------------------------------------------------

do
    AltStableDB.keep = AltStableDB.keep
        or { guid = "keep", name = "Keeper", class = "MAGE", realm = "R", level = 60,
             ilvl = 60, money = 100 * GOLD, lastUpdate = 1 }
    AltStable.EnsureSheetVisible()
    AltStable.ShowCharacterMenu(AltStableDB.keep)
    check("a menu is open over the sheet", AltStable._test.MenuIsShown())

    -- Not a stray widget. The menu is FULLSCREEN_DIALOG with a full-screen
    -- click-catcher under it, so one that outlives the sheet is an invisible
    -- sheet of glass over the whole game that eats every click.
    -- Through the real gesture: ShowSheet toggles, and the stub fires OnHide
    -- the way the client does. Calling CloseCharacterMenu directly would
    -- assert the function exists, not that anything calls it.
    AltStable.ShowSheet()
    check("  the sheet did close", AltStableSheet:IsShown() == false)
    check("closing the sheet takes the menu with it",
          AltStable._test.MenuIsShown() == false,
          "a full-screen click-catcher would be left over the game")
    check("  and the catcher is not left parented outside UIParent",
          AltStable._test.MenuRoot():GetParent() == UIParent)
end

------------------------------------------------------------
-- "Show hidden" (#69)
--
-- The toggle changes WHAT THE GRID LISTS and nothing else. The totals and the
-- "(N hidden)" count deliberately still leave hidden characters out, on or off,
-- so switching a view can never change the account's reported gold.
------------------------------------------------------------

do
    AltStableConfig.hiddenCharacters = {}
    AltStable.SetShowingHidden(false)
    footer = build({
        keep = { guid = "keep", name = "Keeper", class = "MAGE", realm = "R", level = 60,
                 ilvl = 60, money = 100 * GOLD, lastUpdate = 1 },
        gone = { guid = "gone", name = "Goner", class = "ROGUE", realm = "R", level = 40,
                 ilvl = 20, money = 50 * GOLD, lastUpdate = 1 },
    })

    eq("nothing is hidden, so there is no toggle to press",
       AltStable._test.HiddenToggleText(), nil)

    AltStable.HideCharacter("gone")
    footer = refresh()
    eq("hiding one puts the toggle on the footer",
       AltStable._test.HiddenToggleText(), "|cff808080(1 hidden)|r")
    eq("  and the grid leaves it out", joined(AltStable._test.DisplayNames()), "Keeper")

    -- The totals BEFORE, so the comparison below is against a measured value
    -- rather than a guess at what they should be.
    local totalsWhileOff = footer

    check("pressing it works", AltStable._test.ClickHiddenToggle())
    eq("  the preference is set", AltStable.IsShowingHidden(), true)
    footer = refresh()
    eq("  and the grid lists the hidden character again",
       joined(AltStable._test.DisplayNames()), "Keeper,Goner")

    -- The half that could quietly lie.
    eq("the totals do NOT change when hidden rows are listed", footer, totalsWhileOff)
    check("  so the gold total still excludes it",
          footer:find("100", 1, true) ~= nil and footer:find("150", 1, true) == nil, footer)
    check("  and the iLvl average too", footer:find("60 avg iLvl", 1, true) ~= nil, footer)
    check("  the label says as much, since the rows are visible",
          (AltStable._test.HiddenToggleText() or ""):find("not counted", 1, true) ~= nil,
          tostring(AltStable._test.HiddenToggleText()))

    -- The row is listed, but marked. Otherwise it is indistinguishable from a
    -- character that was never hidden, and unhiding becomes guesswork.
    do
        local row = AltStable.CreateFrozenRow(WoW.makeFrame(), 18, 100)
        AltStable.RenderFrozenCharRow(row, AltStableDB.gone, 1)
        eq("a hidden row is dimmed", row:GetAlpha(), AltStable._test.HIDDEN_ROW_ALPHA)

        -- Rows come from a POOL. The one that drew the dimmed character draws a
        -- normal one next, and a one-way "dim it if hidden" leaves a perfectly
        -- visible character greyed out for no reason the user can see.
        AltStable.RenderFrozenCharRow(row, AltStableDB.keep, 2)
        eq("  and the next character in that pooled row is not",
           row:GetAlpha(), 1)

        AltStable.RenderFrozenCharRow(row, AltStableDB.gone, 1)
        AltStable.RenderFrozenGroupRow(row, { kind = "group", realm = "R", count = 1 })
        eq("  nor is a realm header drawn in it", row:GetAlpha(), 1)
        AltStable.RenderFrozenCharRow(row, AltStableDB.gone, 1)
        AltStable.RenderFrozenFillerRow(row, 1)
        eq("  nor a filler", row:GetAlpha(), 1)

        -- The scrollable half of the same row, which is a SECOND renderer.
        -- Dimming only the name column would leave a half-faded row.
        local cols = { { key = "level", label = "Level", width = 60 } }
        local wide = AltStable.CreateRow(WoW.makeFrame(), 18, cols)
        AltStable.RenderRow(wide, AltStableDB.gone, 1, cols)
        eq("the scrollable half of a hidden row is dimmed too",
           wide:GetAlpha(), AltStable._test.HIDDEN_ROW_ALPHA)
        AltStable.RenderRow(wide, AltStableDB.keep, 2, cols)
        eq("  and undimmed for the next one", wide:GetAlpha(), 1)
        AltStable.RenderRow(wide, AltStableDB.gone, 1, cols)
        AltStable.RenderFillerRow(wide, 1)
        eq("  and for a filler", wide:GetAlpha(), 1)
        AltStable.RenderRow(wide, AltStableDB.gone, 1, cols)
        AltStable.RenderGroupRow(wide, { kind = "group", realm = "R", count = 1 })
        eq("  and for a group row", wide:GetAlpha(), 1)
    end

    -- Unhide the last hidden character WHILE listing them. The button must not
    -- vanish with the preference still set, or the next character hidden stays
    -- on screen with no control in sight to explain why.
    AltStable.ShowCharacter("gone")
    footer = refresh()
    eq("nothing is hidden any more", AltStable.IsCharacterHidden("gone"), false)
    check("the toggle stays while it is switched on",
          AltStable._test.HiddenToggleText() ~= nil,
          "with none hidden and the toggle on, there would be no way to turn it off")
    check("  reading zero", (AltStable._test.HiddenToggleText() or ""):find("(0 hidden", 1, true) ~= nil,
          tostring(AltStable._test.HiddenToggleText()))

    check("pressing it again turns it off", AltStable._test.ClickHiddenToggle())
    eq("  the preference clears", AltStable.IsShowingHidden(), false)
    footer = refresh()
    eq("  and now it goes away", AltStable._test.HiddenToggleText(), nil)
end

------------------------------------------------------------
-- Forgetting a character, confirmed (#65 via the #69 menu)
--
-- The confirmation that used to guard HIDING now guards forgetting, and it
-- inherits the whole problem that made it worth testing: a StaticPopup raised
-- while the sheet is open is invisible, so the click reads as doing nothing.
-- These checks are on the forget path because that is where the popup went -
-- dropping them with the hide confirmation would have retired the coverage
-- along with the feature, and the bug is still live.
------------------------------------------------------------

do
    AltStableConfig.hiddenCharacters = {}
    build({
        keep = { guid = "keep", name = "Keeper", class = "MAGE", realm = "R", level = 60,
                 ilvl = 60, money = 100 * GOLD, lastUpdate = 1 },
        gone = { guid = "gone", name = "Goner", class = "ROGUE", realm = "R", level = 40,
                 ilvl = 20, money = 50 * GOLD, lastUpdate = 1 },
    })

    WoW.popups = {}
    AltStable.ShowCharacterMenu(AltStableDB.gone)
    AltStable._test.MenuClick("forget")
    local P = AltStable._test.Prompt("Forget")
    check("choosing Forget raises one confirmation", P ~= nil and P:IsShown())
    eq("  ours, never a StaticPopup: one taints the dialog pool (#199)", #WoW.popups, 0)
    check("  and closes the menu first, so it cannot swallow the prompt's click",
          AltStable._test.MenuIsShown() == false)

    if P then
        local text = P.text:GetText() or ""
        check("  naming the character", text:find("Goner", 1, true) ~= nil, text)

        -- The sheet was DIALOG strata and toplevel: a confirmation at DIALOG
        -- opened BEHIND the window (MEDIUM since #658; the dialog stays above).
        eq("it is above the sheet", P:GetFrameStrata(), "FULLSCREEN_DIALOG")
        check("  and is actually visible", P:IsVisible() == true)
        P:Hide()

        -- The showcase has hidden the whole UI. Parented to nothing, the
        -- prompt does not care: no lift, nothing to put back.
        local realHidden = AltStable.IsGameUIHidden
        AltStable.IsGameUIHidden = function() return true end
        UIParent:Hide()

        AltStable.ShowCharacterMenu(AltStableDB.gone)
        AltStable._test.MenuClick("forget")
        check("a confirmation is still raised with the UI hidden", P:IsShown())
        eq("  parented to nothing", P:GetParent(), nil)
        check("  so the player can actually see the question", P:IsVisible() == true)
        P:Hide()

        -- The menu itself has to survive the same thing: it is a frame of ours,
        -- raised while UIParent is hidden.
        AltStable.ShowCharacterMenu(AltStableDB.gone)
        local menuRoot = AltStable._test.MenuRoot()
        check("the menu is lifted out from under the hidden UIParent too",
              menuRoot and menuRoot:GetParent() ~= UIParent, tostring(menuRoot))
        check("  so it can be seen at all", menuRoot and menuRoot:IsVisible() == true)
        AltStable.CloseCharacterMenu()
        eq("  and is parented back when it closes", menuRoot:GetParent(), UIParent)

        UIParent:Show()
        AltStable.IsGameUIHidden = realHidden
    end

    -- Nothing happens until it is accepted: not by Escape, not by Cancel.
    AltStable.ShowCharacterMenu(AltStableDB.gone)
    AltStable._test.MenuClick("forget")
    P:GetScript("OnKeyDown")(P, "ESCAPE")
    check("Escape closes the confirmation", not P:IsShown())
    check("  and the record survives it", AltStableDB.gone ~= nil)
    AltStable.ShowCharacterMenu(AltStableDB.gone)
    AltStable._test.MenuClick("forget")
    P.buttons[2]:GetScript("OnClick")(P.buttons[2])
    check("the record survives Cancel", AltStableDB.gone ~= nil)

    AltStable.ShowCharacterMenu(AltStableDB.gone)
    AltStable._test.MenuClick("forget")
    eq("  its accept button is not a yes/no", P.buttons[1]:GetText(), ACCEPT)

    -- The text has to match what the addon can actually do. It used to say
    -- "there is no undo" and that the character "will only reappear by
    -- logging into it" - and BOTH were wrong: /alts unforget lifts the
    -- tombstone, while logging in on another account does not clear THIS
    -- account's, so a player following that sentence leaves the record
    -- rejected for good. The slash command printed the right answer all
    -- along, which is what makes this a contradiction rather than a gap.
    local text = P.text:GetText() or ""
    check("  the recovery route it names really exists",
          type(AltStable.UnforgetCharacter) == "function")
    check("  and the prompt names it", text:find("/alts unforget", 1, true) ~= nil, text)
    check("  without claiming there is no undo", text:find("no undo", 1, true) == nil, text)
    check("  and without sending the player to log into it instead",
          text:find("only reappear by logging", 1, true) == nil, text)
    check("  while still saying it is not instant", text:find("not instantly", 1, true) ~= nil, text)

    P.buttons[1]:GetScript("OnClick")(P.buttons[1])
    eq("accepting forgets the character", AltStableDB.gone, nil)
    check("  and the grid drops the row",
          joined(AltStable._test.DisplayNames()):find("Goner") == nil,
          joined(AltStable._test.DisplayNames()))

    -- Put the world back the way the next section expects to find it: Goner
    -- present and hidden. This block deletes a character, and leaving that
    -- deletion lying around would make the Options restore list below fail for
    -- a reason that has nothing to do with the Options restore list.
    build({
        keep = { guid = "keep", name = "Keeper", class = "MAGE", realm = "R", level = 60,
                 ilvl = 60, money = 100 * GOLD, lastUpdate = 1 },
        gone = { guid = "gone", name = "Goner", class = "ROGUE", realm = "R", level = 40,
                 ilvl = 20, money = 50 * GOLD, lastUpdate = 1 },
    })
    AltStable.SetCharacterHidden("gone", true)
    AltStable.RefreshSheet()
end

------------------------------------------------------------
-- The restore list in Options
------------------------------------------------------------

check("Options exposes a hidden list", type(AltStable._test.OptionsHiddenList) == "function")
if AltStable._test.OptionsHiddenList then
    AltStable.RefreshOptionsHiddenList()
    local rows, note = AltStable._test.OptionsHiddenList()
    eq("the hidden character is listed once", #rows, 1)
    check("  by name", (rows[1] or ""):find("Goner", 1, true) ~= nil, tostring(rows[1]))
    eq("  and no empty-list note is left behind", note, "")

    AltStable.ShowCharacter("gone")
    eq("restoring it unhides the character", AltStable.IsCharacterHidden("gone"), false)
    rows, note = AltStable._test.OptionsHiddenList()
    eq("  the list empties", #rows, 0)
    eq("  and says so", note, "Nothing is hidden.")
    footer = refresh()
    if footer then
        check("  the footer marker goes away", footer:find("hidden", 1, true) == nil, footer)
        check("  and the row is back", joined(AltStable._test.DisplayNames()) == "Keeper,Goner",
              joined(AltStable._test.DisplayNames()))
    end
end

-- More hidden characters than rows: say so rather than pretend the list is
-- complete.
local many = {}
for i = 1, 8 do
    many["g" .. i] = { guid = "g" .. i, name = "Alt" .. i, class = "MAGE", realm = "R",
                       level = 10, money = 0, lastUpdate = 1 }
end
build(many)
for i = 1, 8 do AltStable.SetCharacterHidden("g" .. i, true) end
AltStable.RefreshOptionsHiddenList()
local rows, note = AltStable._test.OptionsHiddenList()
eq("the list shows a full page", #rows, 6)
check("  and counts the rest", (note or ""):find("2 more", 1, true) ~= nil, tostring(note))
footer = refresh()
if footer then
    check("  leaving an empty grid, not an error", #AltStable._test.DisplayNames() == 0)
end
check("every character can be hidden",
      (AltStable._test.HiddenToggleText() or ""):find("(8 hidden)", 1, true) ~= nil,
      tostring(AltStable._test.HiddenToggleText()))

------------------------------------------------------------
-- Keyed by guid, because names are not unique
------------------------------------------------------------
-- Every Forever character has a surname, and two characters can share a first
-- name across realms or accounts. Hiding one must not hide the other.

AltStableConfig.hiddenCharacters = {}
build({
    t1 = { guid = "t1", name = "Twin", class = "MAGE", realm = "R", level = 20,
           money = 0, lastUpdate = 1 },
    t2 = { guid = "t2", name = "Twin", class = "ROGUE", realm = "R", level = 20,
           money = 0, lastUpdate = 1 },
})
AltStable.SetCharacterHidden("t1", true)
refresh()
eq("hiding one namesake leaves the other", joined(AltStable._test.DisplayNames()), "Twin")
eq("  by guid", AltStable.IsCharacterHidden("t2"), false)

------------------------------------------------------------
-- A hidden character with no record yet
------------------------------------------------------------
-- /alts cleanup wipes the store and re-pulls it. The entry is kept so the
-- character comes back hidden, but it is not listed as a row it cannot fill.

AltStableConfig.hiddenCharacters = {}
build({
    here = { guid = "here", name = "Here", class = "MAGE", realm = "R", level = 20,
             money = 0, lastUpdate = 1 },
})
AltStable.SetCharacterHidden("vanished", true)
local list = AltStable.HiddenCharacterList()
eq("a hidden guid with no record is not listed", #list, 0)
eq("  but stays hidden for when it syncs back", AltStable.IsCharacterHidden("vanished"), true)

-- ...and when it does syncs back with Options already open, the restore list
-- has to notice. Its OnShow does not fire again while the panel stays open, so
-- without this the character is unrestorable until the user leaves Options and
-- comes back.
AltStable.RefreshOptionsHiddenList()
eq("the restore list starts empty", #(select(1, AltStable._test.OptionsHiddenList())), 0)
AltStableDB.vanished = { guid = "vanished", name = "Returned", class = "WARRIOR",
                         realm = "R", level = 30, money = 0, lastUpdate = 1 }
AltStable.RefreshSheet()
local backRows = AltStable._test.OptionsHiddenList()
eq("a record arriving for a hidden character reaches the restore list", #backRows, 1)
check("  by name", (backRows[1] or ""):find("Returned", 1, true) ~= nil, tostring(backRows[1]))
eq("  and it is still hidden from the grid", joined(AltStable._test.DisplayNames()), "Here")

------------------------------------------------------------
-- The row wiring
------------------------------------------------------------

WoW.popups = {}
local row = AltStable.CreateFrozenRow(WoW.makeFrame(), 18, 100)
AltStable.RenderFrozenCharRow(row, AltStableDB.here, 1)
local onClick = row.nameTipBtn:GetScript("OnClick")
check("the name row handles clicks", type(onClick) == "function")

-- The registration, not just the handler.
--
-- A Button fires OnClick for the LEFT button only until RegisterForClicks says
-- otherwise. Every check below calls the handler directly with "RightButton",
-- which the client would never do on an unregistered button - so without this
-- one assertion the whole section can pass against a menu that cannot be
-- opened in game.
check("the row listens for right-clicks at all",
      WoW.handlesClick(row.nameTipBtn, "RightButton"),
      table.concat(WoW.registeredClicks(row.nameTipBtn), ","))

if onClick then
    AltStable.CloseCharacterMenu()
    onClick(row.nameTipBtn, "LeftButton")
    check("a left-click opens no menu", AltStable._test.MenuIsShown() == false)

    onClick(row.nameTipBtn, "RightButton")
    check("a right-click opens the menu", AltStable._test.MenuIsShown())
    check("  about the character under the cursor",
          table.concat(AltStable._test.MenuLabels(), "|"):find("Here", 1, true) ~= nil,
          table.concat(AltStable._test.MenuLabels(), "|"))
    eq("  and still asks nothing", #WoW.popups, 0)

    -- The dots at a hovered name's end: the same menu, on the left button
    -- (#702). Drawn only: the name's button answers for them.
    do
        local btn, dots = row.nameTipBtn, row.menuDots
        AltStable.CloseCharacterMenu()
        check("no dots on a row that isn't hovered", dots and not dots:IsShown())
        dots._mouseOver = true
        onClick(btn, "LeftButton")
        check("  and a left click where they would be opens nothing", AltStable._test.MenuIsShown() == false)
        btn:GetScript("OnEnter")(btn)
        check("hovered, the dots show", dots:IsShown())
        check("  and take no mouse of their own", not dots:IsMouseEnabled())
        dots._mouseOver = false
        onClick(btn, "LeftButton")
        check("  a left click on the name itself still opens nothing", AltStable._test.MenuIsShown() == false)
        dots._mouseOver = true
        onClick(btn, "LeftButton")
        check("  on the dots, the menu", AltStable._test.MenuIsShown())
        AltStable.CloseCharacterMenu()
        -- The row becomes a header under the resting mouse: no OnLeave comes.
        AltStable.RenderFrozenGroupRow(row, { kind = "group", realm = "R", count = 1 })
        check("  a header drawn in that row has none", not dots:IsShown())
        onClick(btn, "LeftButton")
        check("    and a left click there opens nothing", AltStable._test.MenuIsShown() == false)
        AltStable.RenderFrozenCharRow(row, AltStableDB.here, 1)
        btn:GetScript("OnEnter")(btn)
        btn:GetScript("OnLeave")(btn)
        check("  left, they go", not dots:IsShown())
        dots._mouseOver = nil
    end

    -- A recycled row carries no character. Group rows and fillers go through
    -- the same pool, and a right-click there must not offer to act on whatever
    -- was drawn in that row last.
    AltStable.CloseCharacterMenu()
    AltStable.HideFrozenRow(row)
    onClick(row.nameTipBtn, "RightButton")
    check("a right-click on an empty row opens nothing",
          AltStable._test.MenuIsShown() == false)

    -- The realm header is the one that actually happens: collapse a realm and
    -- the row that drew a character now draws its header, at the same index.
    AltStable.RenderFrozenCharRow(row, AltStableDB.here, 1)
    AltStable.RenderFrozenGroupRow(row, { kind = "group", realm = "R", count = 1 })
    onClick(row.nameTipBtn, "RightButton")
    check("a right-click on a realm header opens nothing",
          AltStable._test.MenuIsShown() == false)

    WoW.tooltipLines = {}
    row.nameTipBtn:GetScript("OnEnter")()
    eq("  and it shows no leftover tooltip", #WoW.tooltipLines, 0)

    -- Same for a filler row.
    AltStable.RenderFrozenCharRow(row, AltStableDB.here, 1)
    AltStable.RenderFrozenFillerRow(row, 1)
    onClick(row.nameTipBtn, "RightButton")
    check("a right-click on a filler row opens nothing",
          AltStable._test.MenuIsShown() == false)
end

-- The same guard, asked directly: the row is not the only caller (the Roster
-- card raises the same menu), so the entry point has to hold it too.
AltStable.CloseCharacterMenu()
local okNil = pcall(AltStable.ShowCharacterMenu, nil)
check("asking for a menu on nothing is not an error", okNil)
AltStable.ShowCharacterMenu({ name = "No guid" })
check("  and opens nothing", AltStable._test.MenuIsShown() == false)

AltStable.RenderFrozenCharRow(row, AltStableDB.here, 1)
local onEnter = row.nameTipBtn:GetScript("OnEnter")
if onEnter then
    WoW.tooltipLines = {}
    onEnter()
    check("the tooltip says the right-click does more than hide",
          joined(WoW.tooltipLines):find("favourite") ~= nil,
          joined(WoW.tooltipLines))
end

------------------------------------------------------------
-- The account number box
------------------------------------------------------------
-- Reported as "it doesn't persist". It had never been SAVED: the box committed
-- only on Enter, so typing a number and clicking away discarded it silently.
--
-- The first fix over-corrected and introduced a worse bug: committing an EMPTY
-- box on blur wiped a configured number. The box selects all of its text when
-- focused, so backspace-then-click-elsewhere is ordinary - and accountNumber is
-- a sync-scope key, so clearing it forces a full re-send to every peer.

AltStableConfig = { sidebarGrouped = false }   -- the flat sidebar this file measures (see the top)
AltStableDB = {}
local commit = AltStable._test.CommitAccountNumber
local box = AltStable._test.AccountBox
check("the commit seam exists", type(commit) == "function")

if commit then
    WoW.chatOut = {}
    check("typing a number and clicking away stores it", commit("2", false))
    eq("  really stores it", AltStableConfig.accountNumber, 2)
    check("  and says so", #WoW.chatOut > 0, "nothing printed")

    -- The regression, pinned.
    WoW.chatOut = {}
    eq("blurring an EMPTY box does not clear the setting", commit("", false), false)
    eq("  the value survives", AltStableConfig.accountNumber, 2)
    eq("  and the box is put back", box:GetText(), "2")

    eq("blurring an unparseable box does not clear it either", commit("abc", false), false)
    eq("  the value still survives", AltStableConfig.accountNumber, 2)

    -- Clearing is explicit.
    WoW.chatOut = {}
    commit("", true)
    eq("pressing Enter on an empty box clears it", AltStableConfig.accountNumber, "")
    check("  and says so", #WoW.chatOut > 0)

    -- Validation lives in the shared seam, so the box inherits it.
    commit("2", true)
    eq("a whole number is accepted", AltStableConfig.accountNumber, 2)
    eq("a fraction is refused", commit("2.5", true), false)
    eq("  leaving the value", AltStableConfig.accountNumber, 2)
    eq("a negative is refused", commit("-3", true), false)
    eq("hex is refused", commit("0x10", true), false)
    eq("  still leaving the value", AltStableConfig.accountNumber, 2)

    check("the box commits on Enter", type(box:GetScript("OnEnterPressed")) == "function")
    check("  and on losing focus, which is how a typed value used to vanish",
          type(box:GetScript("OnEditFocusLost")) == "function")
    check("  while Escape reverts", type(box:GetScript("OnEscapePressed")) == "function")

    -- Invoke the handlers themselves: type-checking them let a gutted body pass.
    AltStable.SetAccountNumber("clear")
    box:SetText("4")
    box:GetScript("OnEnterPressed")(box)
    eq("the Enter handler actually commits", AltStableConfig.accountNumber, 4)

    box:SetText("5")
    box:GetScript("OnEditFocusLost")(box)
    eq("the focus-lost handler actually commits", AltStableConfig.accountNumber, 5)

    box:SetText("9")
    box:GetScript("OnEscapePressed")(box)
    eq("the Escape handler reverts instead", AltStableConfig.accountNumber, 5)
    eq("  and puts the stored value back in the box", box:GetText(), "5")

    -- A change from chat must not leave a stale number in an open box, or
    -- blurring it commits the old value straight back over the new one.
    AltStable.SetAccountNumber("6")
    eq("a change elsewhere refreshes the box", box:GetText(), "6")
end

------------------------------------------------------------
-- The camera presentation must beat CameraKeepCharacterCentered (#25)
------------------------------------------------------------
-- The offset was written and then quietly cancelled: an 11.0.x client - which
-- this codebase is - added CameraKeepCharacterCentered, which re-centres the
-- character regardless. So the source looked right and the screen did not.
-- DialogueUI, which works on Forever, sets the same pair and comments them
-- "11.0.2 Fix".
--
-- The other half is putting them back. A presentation that leaves a player's
-- camera CVars changed after the window closes is worse than one that never
-- moved the camera.

local Cam = AltStable._test.CameraPresentation
check("the presentation is reachable", Cam ~= nil)

if Cam then
    local CENTRING = AltStable._test.CENTRING_CVARS
    check("the centring CVars are named", type(CENTRING) == "table" and #CENTRING >= 1)

    -- The key _GetConfig actually reads. An earlier version set
    -- `worldCameraPresentation`, which nothing reads at all: the block passed
    -- only because the feature defaults to on, and would have failed with a
    -- confusing "Enter() did not activate" the moment that default changed.
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.enableWorldCameraPresentation = true

    -- The player's own settings, as they were before we touched anything.
    WoW.cvars["CameraKeepCharacterCentered"] = "1"
    WoW.cvars["CameraReduceUnexpectedMovement"] = "1"
    WoW.cvars["test_cameraOverShoulder"] = "0"
    WoW.cvars["cameraDistanceMaxZoomFactor"] = "1.0"

    pcall(Cam.ForceRestore, Cam, "test")   -- a clean slate (the fields are read-only now)
    local entered = pcall(Cam.Enter, Cam)
    check("entering does not error", entered)

    if entered and Cam.active then
        eq("the character stops being centred", WoW.cvars["CameraKeepCharacterCentered"], "0")
        eq("  and the movement damping is off", WoW.cvars["CameraReduceUnexpectedMovement"], "0")
        check("  while the shoulder offset is still written",
              tonumber(WoW.cvars["test_cameraOverShoulder"]) ~= 0,
              tostring(WoW.cvars["test_cameraOverShoulder"]))

        pcall(Cam.ForceRestore, Cam, "test")
        eq("leaving puts centring back exactly as found",
           WoW.cvars["CameraKeepCharacterCentered"], "1")
        eq("  and the damping", WoW.cvars["CameraReduceUnexpectedMovement"], "1")
        eq("  and the shoulder offset", tonumber(WoW.cvars["test_cameraOverShoulder"]), 0)
    else
        check("the presentation entered", false, "Enter() did not activate")
    end

    -- A CVar this client does not have must not be INVENTED - on the way in or
    -- the way out. Asserting Cam.active matters: without it an Enter() that
    -- threw or bailed early would leave the CVar absent and this would pass for
    -- the wrong reason, proving nothing about the guard.
    WoW.cvars["CameraKeepCharacterCentered"] = nil
    WoW.cvars["CameraReduceUnexpectedMovement"] = nil
    pcall(Cam.ForceRestore, Cam, "test")
    local ok2 = pcall(Cam.Enter, Cam)
    check("it still enters on a client without those CVars", ok2 and Cam.active == true)
    eq("  and does not create the one it lacks",
       WoW.cvars["CameraKeepCharacterCentered"], nil)
    eq("  nor the other", WoW.cvars["CameraReduceUnexpectedMovement"], nil)
    pcall(Cam.ForceRestore, Cam, "test")
    eq("  nor invent one on the way out",
       WoW.cvars["CameraKeepCharacterCentered"], nil)

    -- Reopening the sheet DURING the exit animation must cancel the pending
    -- restore. Otherwise it fires with the sheet open and re-centres the
    -- character - the very bug this feature exists to prevent, arriving half a
    -- second late.
    WoW.cvars["CameraKeepCharacterCentered"] = "1"
    pcall(Cam.ForceRestore, Cam, "test")
    pcall(Cam.Enter, Cam)
    eq("centring is off while shown", WoW.cvars["CameraKeepCharacterCentered"], "0")
    pcall(Cam.Exit, Cam, "test")
    pcall(Cam.Enter, Cam)                       -- reopened mid-exit
    eq("re-entering during the exit animation restarts the presentation",
       Cam.mode, "enter")
    eq("  and leaves centring off", WoW.cvars["CameraKeepCharacterCentered"], "0")
    -- Exit() had already put the saved view back and stopped the yaw, so merely
    -- flipping the mode would leave a sheet open with no showcase at all. The
    -- entry must be a REAL one: SetView(2) is the first thing Enter does.
    eq("  and really re-enters, rather than resuming a half-undone one",
       WoW.camera.view, 2)
    check("  with a fresh capture to restore from", Cam.capture ~= nil)
    pcall(Cam.ForceRestore, Cam, "test")

    AltStableConfig.enableWorldCameraPresentation = nil
    WoW.reset()
end

------------------------------------------------------------
-- The addon's icon
------------------------------------------------------------
-- The group-of-figures art from the client's Who tab, found with the probe's
-- /asicon. The client gave no path for it - the tab is the `common-sidetab`
-- atlas and the art inside is set by FILE ID with no atlas and no filename - so
-- an id is the only thing there is to write.
--
-- Measured on 1.60.1.70009 (see docs/forever-api-notes.md): SetTexture with a
-- nonsense file id echoes it straight back from both getters. A file id is
-- stored, not resolved, so no check on the texture can tell you the art is
-- missing. An earlier version had a fallback behind exactly such a check: it
-- could never fire, and it claimed the case was handled.
--
-- The fallback is DRAWN instead. The old icon sits on a lower layer with the
-- file id over it, so if the id ever stops resolving - which the same
-- measurement says draws nothing - the layer beneath shows through.

do
    local T = AltStable._test

    -- The title band, through the BUILT sheet rather than the helper. The helper
    -- has its own tests in test_glass; what those cannot say is whether SheetUI
    -- actually calls it, and the title bar was listed as a corner owner in the
    -- plan and then not wired at all.
    do
        local bg = T.titleBarBG
        check("the title bar is restyled when the sheet is built", bg ~= nil)
        if bg then
            local c = bg._colorTexture
            check("  painted light rather than the old opaque dark",
                  c and c[1] > 0.5, tostring(c and c[1]))
            check("  and graded", bg._gradient ~= nil)
            -- The corner fix: it spans (0, 0) to the top corners, so without a
            -- mask it draws them square.
            check("  and clipped, so it stops squaring the top corners",
                  bg:GetNumMaskTextures() > 0)
        end
        -- The nav buttons as SwitchSection left them: exactly one selected, in
        -- the accent colour, and the rest showing nothing.
        local btns = T.sidebarBtns or {}
        check("the sidebar has buttons", #btns > 1, tostring(#btns))
        local lit, litBtn = 0, nil
        for _, b in ipairs(btns) do
            if b._skinState and b._skinState:IsShown() then
                lit = lit + 1; litBtn = b
            end
        end
        eq("exactly one nav button is selected", lit, 1)
        if litBtn then
            local accent = { AltStable.GetAccentRGB() }
            local c = litBtn._skinState._colorTexture
            check("  and it is painted in the accent colour",
                  c and c[1] == accent[1], tostring(c and c[1]))
        end
        -- And an unselected label is the brighter glass value, not the 0.50
        -- that reads as disabled over a translucent panel.
        for _, b in ipairs(btns) do
            if b ~= litBtn and b.lbl then
                local lr = b.lbl:GetTextColor()
                check("  unselected labels are not the disabled-looking dim",
                      lr and lr > AltStable.C.TEXT_DIM[1], tostring(lr))
                break
            end
        end

        -- The reference tooltip's CALL SITE. Replacing it with `if true then` -
        -- shipping the old flat backdrop and no material - left every suite
        -- green, which is how the PR came to claim coverage it did not have.
        do
            local tip = T.refTip
            check("the reference tooltip is built", tip ~= nil)
            if tip then
                check("  and wears the material", tip._glass ~= nil)
                if tip._glass and tip._glass.top then
                    -- It raises itself on hover, and the rim is a CHILD pinned
                    -- at Apply time - so without re-levelling the tooltip climbs
                    -- above its own outline and draws its body over it.
                    -- Driven through the REAL hover handler, not by calling the
                    -- helper: the bug was that the hover raised the tooltip and
                    -- did not re-level the rim, so a test that calls
                    -- SkinRelevel itself proves only that the helper works.
                    local before = tip._glass.top:GetFrameLevel()
                    tip:SetFrameLevel((tip:GetFrameLevel() or 0) + 50)
                    local onEnter = T.refBtn and T.refBtn:GetScript("OnEnter")
                    check("the reference button has a hover handler", onEnter ~= nil)
                    if onEnter then onEnter(T.refBtn) end
                    check("  and its rim follows when the tooltip is raised",
                          tip._glass.top:GetFrameLevel() > before,
                          ("%s -> %s"):format(tostring(before),
                              tostring(tip._glass.top:GetFrameLevel())))
                    check("    staying above it",
                          tip._glass.top:GetFrameLevel() > tip:GetFrameLevel())
                end
            end
            local txt = T.refTipText
            check("the reference tooltip's text is reachable", txt ~= nil)
            if txt then
                local sx, sy = txt:GetShadowOffset()
                check("  and has a shadow", sx ~= 0 or sy ~= 0,
                      ("%s,%s"):format(tostring(sx), tostring(sy)))
            end

            -- What it promises is what the button does now (#89): the two-shot
            -- capture, and the reload that saves it. Not the retired "AI
            -- portrait", and not the "not in this download" of the release
            -- before capture shipped.
            local onEnter = T.refBtn and T.refBtn:GetScript("OnEnter")
            if txt and onEnter then
                onEnter(T.refBtn)
                local tip = txt:GetText() or ""
                check("the capture tooltip describes the two-shot capture",
                      tip:find("two screenshots", 1, true) ~= nil, tip)
                check("  and the reload that follows it",
                      tip:find("reload", 1, true) ~= nil, tip)
                check("  and no longer promises an AI portrait",
                      tip:find("AI", 1, true) == nil, tip)
                check("  nor says capture is not in the download",
                      tip:find("Not in this download", 1, true) == nil, tip)
            end
        end

        -- The SHEET's own capture path closes the menu. The fix first went into
        -- the probe's SuppressStrays, which is the wrong altitude twice over:
        -- the probe is a dev-only addon that may not be installed, and an
        -- alpha-0 sheet still takes the mouse - so a right-click during the
        -- settle opened a menu that landed in the portrait and left a
        -- full-screen catcher eating every click.
        do
            local closed = 0
            local realClose = AltStable.CloseCharacterMenu
            AltStable.CloseCharacterMenu = function() closed = closed + 1 end
            check("the sheet's capture handler is reachable",
                  T.CapturePortraitFromSheet ~= nil)
            if T.CapturePortraitFromSheet then
                pcall(T.CapturePortraitFromSheet)
            end
            AltStable.CloseCharacterMenu = realClose
            check("the sheet's own capture closes the character menu first",
                  closed > 0, tostring(closed))
            -- Leave nothing running for the blocks below.
            AltStable._test.portrait.AbandonCapture(nil, true)
        end

        local tt = T.titleText
        if tt then
            local tr, tg, tb = tt:GetTextColor()
            check("the title is white, not competing with the accent selection",
                  tr == tg and tg == tb and tr > 0.9,
                  ("%s,%s,%s"):format(tostring(tr), tostring(tg), tostring(tb)))
        end
        check("the title text has a shadow over the glass", tt ~= nil)
        if tt then
            local x, y = tt:GetShadowOffset()
            check("  a real one", x ~= 0 or y ~= 0,
                  ("%s,%s"):format(tostring(x), tostring(y)))
        end
    end

    ------------------------------------------------------------
    -- The window fits the display (#99)
    ------------------------------------------------------------
    -- Options is the only section that asks for a FIXED size rather than
    -- sizing to its content - ResizeFrame(820, 760) - and nothing clamped it,
    -- so on a shorter display, or at scale 1.25 where 760 is an effective 950,
    -- the bottom of the window ran off the screen and took the last options
    -- with it. The scroll frame inside cannot help: what is off-screen is the
    -- window, not the content.
    do
        local f = T.frame
        check("the sheet frame is reachable", f ~= nil)
        local screenH = UIParent:GetHeight()
        check("the stubs model a display-sized UIParent", screenH > 500,
              tostring(screenH))

        -- 600, not 760. On a default 1080p UI the screen is 768 units at an
        -- effective scale of ~1.4, so the limit is ~728 - and the Options tab's
        -- fixed 760 is ABOVE it. That is not a quirk of the fixture, it is the
        -- reported bug: at default scale that tab asks for more height than the
        -- display has, before any scaling makes it worse.
        local w, h = T.FitToScreen(820, 600)
        eq("a window that fits is left alone", w, 820)
        eq("  in both directions", h, 600)

        -- The reported case, stated as itself.
        local _, opts = T.FitToScreen(820, 760)
        check("the Options tab's fixed 760 does not fit a default 1080p UI",
              opts < 760, tostring(opts))

        local _, tall = T.FitToScreen(820, 5000)
        check("a window taller than the display is clamped", tall < 5000)
        check("  to inside it, with a margin", tall <= screenH - T.SCREEN_MARGIN,
              ("%s vs %s"):format(tostring(tall), tostring(screenH)))

        local wide = T.FitToScreen(9000, 760)
        check("and the same for width", wide <= UIParent:GetWidth() - T.SCREEN_MARGIN)

        -- SCALE. The frame carries the user's scale and UIParent the client's,
        -- so the two heights are numbers in different spaces - comparing them
        -- raw is wrong by exactly the ratio nobody notices at 1.0, which is the
        -- scale everything gets tested at.
        -- GetScale, not GetEffectiveScale. Restoring an EFFECTIVE scale as if
        -- it were a scale multiplies the parent's in a second time and leaves
        -- the frame at the wrong size for everything downstream - which is only
        -- invisible while UIParent's scale is 1.
        local prev = f:GetScale()
        f:SetScale(1.25)
        local _, scaled = T.FitToScreen(820, 5000)
        f:SetScale(prev)
        local _, unscaled = T.FitToScreen(820, 5000)
        check("a scaled-up window is clamped sooner, in its own units",
              scaled < unscaled,
              ("1.25 gives %s, 1.0 gives %s"):format(tostring(scaled), tostring(unscaled)))

        -- A floor, or a bad read during load leaves a window with no room for
        -- anything and no way to get it back.
        local savedH = UIParent:GetHeight()
        UIParent:SetHeight(10)
        local _, floored = T.FitToScreen(820, 760)
        UIParent:SetHeight(savedH)
        eq("an implausible screen does not shrink the window to nothing", floored, 760)

        -- Fitting is not the same as being ON the display: the position is
        -- remembered, and growing taller moves the bottom down while the saved
        -- anchor holds the top still.
        check("the window is kept on the screen", f:IsClampedToScreen())

        -- Through the real resize, not just the helper. This is the half that
        -- was missing: FitToScreen had eight assertions and the two lines that
        -- call it had none, so removing them changed nothing the suite saw.
        local maxH = (UIParent:GetHeight() * UIParent:GetEffectiveScale())
                     / (f:GetEffectiveScale() or 1) - T.SCREEN_MARGIN
        T.ResizeFrame(820, 5000)
        check("asking the window for more height than the display has is refused",
              f:GetHeight() <= maxH,
              ("%s vs max %s"):format(tostring(f:GetHeight()), tostring(maxH)))
        T.ResizeFrame(9000, 760)
        check("  and more width", f:GetWidth() <= (UIParent:GetWidth()
              * UIParent:GetEffectiveScale()) / (f:GetEffectiveScale() or 1)
              - T.SCREEN_MARGIN)
        -- And a reasonable request still goes through untouched, or "clamped"
        -- would be satisfied by a window that is always the same size.
        T.ResizeFrame(820, 600)
        eq("a window that fits is sized exactly as asked", f:GetHeight(), 600)

        -- A plugin tab's floor (#154): grows a window it finds too small - the
        -- Reputations section computed 497 wide for one tracked character -
        -- and never shrinks one that is larger.
        T.ResizeFrame(497, 364)
        AltStable.EnsureWindowMinSize(951, 501)
        check("a plugin's floor grows a narrow, short window",
              f:GetWidth() == 951 and f:GetHeight() == 501, f:GetWidth() .. "x" .. f:GetHeight())
        T.ResizeFrame(1200, 700)
        AltStable.EnsureWindowMinSize(951, 501)
        check("  and leaves a larger one alone",
              f:GetWidth() == 1200 and f:GetHeight() == 700, f:GetWidth() .. "x" .. f:GetHeight())
        -- A plugin that sizes the frame DIRECTLY (Raids does) leaves the
        -- remembered request behind: Warband -> Raids -> Warband must still
        -- grow it, from the size the window actually has.
        AltStable.EnsureWindowMinSize(951, 501)
        f:SetSize(595, 430)                 -- Raids, around ResizeFrame
        AltStable.EnsureWindowMinSize(951, 501)
        check("  and grows one a plugin shrank directly",
              f:GetWidth() == 951 and f:GetHeight() == 501,
              f:GetWidth() .. "x" .. f:GetHeight())
        T.ResizeFrame(820, 600)

        -- SCALING is a third way to stop fitting, and it goes through neither
        -- resize path: the numbers stay the same and the display they occupy
        -- changes. Driven through the real AltStable.SetScale rather than by
        -- setting the scale and calling the clamp by hand, because the bug was
        -- precisely that SetScale did not call it.
        do
            local savedH = UIParent:GetHeight()
            -- GetScale, not GetEffectiveScale: restoring an effective scale as
            -- if it were a scale multiplies the parent's in a second time.
            local savedScale = f:GetScale()
            UIParent:SetHeight(900)
            T.ResizeFrame(820, 760)
            eq("a window that fits at scale 1 is left alone", f:GetHeight(), 760)
            AltStable.SetScale(1.25)
            local lim = (900 * UIParent:GetEffectiveScale())
                        / (f:GetEffectiveScale() or 1) - T.SCREEN_MARGIN
            check("and scaling it up refits it rather than leaving it oversized",
                  f:GetHeight() <= lim,
                  ("%s vs max %s"):format(tostring(f:GetHeight()), tostring(lim)))
            -- And BACK. FitToScreen only ever reduces, so refitting against the
            -- current size is a one-way ratchet: scaling up shrinks the window,
            -- scaling back down sees something that already fits and does
            -- nothing, and it stays short for ever. On the Options tab - the one
            -- place the scale slider lives, and a plugin section, so
            -- sizing-to-content early-outs - there is no way back at all.
            AltStable.SetScale(1.0)
            eq("and scaling back down restores the size that was asked for",
               f:GetHeight(), 760)

            -- Changed in presentation mode, lifted out from under UIParent:
            -- the UI scale kept, as the lift gave it (#593).
            do
                local heldUI, heldParent = UIParent:GetScale(), f:GetParent()
                UIParent:SetScale(0.64)
                f:SetParent(nil)
                AltStable.SetScale(1.25)
                check("scaled while lifted: AltStable's scale times the UI's",
                      math.abs(f:GetScale() - 1.25 * 0.64) < 1e-9, tostring(f:GetScale()))
                f:SetParent(heldParent)
                AltStable.SetScale(1.0)
                eq("  under UIParent again: AltStable's alone", f:GetScale(), 1.0)
                UIParent:SetScale(heldUI)
                T.ResizeFrame(820, 760)
            end

            -- And the CONTENT path remembers its own request too. Without that,
            -- a refit after sizing-to-content restores whatever the last
            -- explicit ResizeFrame asked for - a stale number from another tab.
            T.ResizeFrameToContent()
            local contentH = f:GetHeight()
            AltStable.SetScale(1.25)
            AltStable.SetScale(1.0)
            eq("a content-sized window comes back to its own size, not another tab's",
               f:GetHeight(), contentH)

            AltStable.SetScale(savedScale)
            UIParent:SetHeight(savedH)
        end

        -- A plugin tab's PREFERRED size (#150): the same whichever tab came
        -- before it, on the owner's screen (3840x2160, UI scale off: 1365 x 768
        -- units), clamped on a smaller one - and the preference survives the
        -- clamp AND the tab's floor, so scaling back down brings it back.
        do
            local savedW, savedH = UIParent:GetWidth(), UIParent:GetHeight()
            local savedScale = f:GetScale()
            UIParent:SetWidth(1365); UIParent:SetHeight(768)
            AltStable.SetScale(1.0)
            local sidebar = AltStable.LAYOUT.SIDEBAR_WIDTH
            local wantW, wantH = sidebar + 1 + 1040, AltStable.PLUGIN_WINDOW_H

            T.ResizeFrame(600, 400)                 -- a narrow sheet tab before it
            AltStable.RequestPluginSize(1040)
            local afterNarrow = f:GetWidth() .. "x" .. f:GetHeight()
            T.ResizeFrame(1280, 700)                -- a wide one
            AltStable.RequestPluginSize(1040)
            eq("a plugin tab opens at the same size after a narrow tab and a wide one",
               f:GetWidth() .. "x" .. f:GetHeight(), afterNarrow)
            eq("  its preferred size, on the owner's screen",
               afterNarrow, wantW .. "x" .. wantH)
            check("  which fits that screen with the margin",
                  wantW <= 1365 - T.SCREEN_MARGIN and wantH <= 768 - T.SCREEN_MARGIN)

            -- A smaller screen in its own units: the addon scaled to 1.25.
            AltStable.SetScale(1.25)
            local limH = (768 * UIParent:GetEffectiveScale()) / (f:GetEffectiveScale() or 1)
                         - T.SCREEN_MARGIN
            check("scaled up, the preferred size is clamped to the screen",
                  f:GetHeight() <= limH + 0.5, f:GetHeight() .. " vs " .. limH)
            AltStable.SetScale(1.0)
            eq("scaling back down restores it",
               f:GetWidth() .. "x" .. f:GetHeight(), wantW .. "x" .. wantH)

            -- A screen too small for even the tab's floor (the Roster's 796
            -- panel): the floor runs while clamped, and must floor the REQUEST,
            -- not replace it with the clamped size (Codex, #150).
            UIParent:SetWidth(sidebar + 796 - 30)
            AltStable.RefitWindow()
            check("a narrow screen clamps the window below the floor",
                  f:GetWidth() < sidebar + 1 + 796, tostring(f:GetWidth()))
            AltStable.EnsureWindowMinSize(sidebar + 1 + 796, 30 + 400 + 22 + 2)
            UIParent:SetWidth(1365)
            AltStable.RefitWindow()
            eq("back on the full screen, the preferred size returns, floor and all",
               f:GetWidth() .. "x" .. f:GetHeight(), wantW .. "x" .. wantH)

            AltStable.SetScale(savedScale)
            UIParent:SetWidth(savedW); UIParent:SetHeight(savedH)
            T.ResizeFrame(820, 600)
        end

        -- The OTHER path. ResizeFrameToContent sets the size directly rather
        -- than going through ResizeFrame, so it needed the clamp of its own.
        -- Exercised on WIDTH, because height has a floor it cannot go below -
        -- see just after.
        if T.ResizeFrameToContent then
            local savedW = UIParent:GetWidth()
            UIParent:SetWidth(400)
            T.ResizeFrameToContent()
            local lim = (400 * UIParent:GetEffectiveScale())
                        / (f:GetEffectiveScale() or 1) - T.SCREEN_MARGIN
            -- EQUAL to the limit, not merely under it. A one-sided check
            -- passes for any mutation that clamps too hard, and one that drops
            -- the scale conversion does exactly that.
            check("sizing to content is clamped to the display too",
                  math.abs(f:GetWidth() - lim) < 1,
                  ("%s vs max %s"):format(tostring(f:GetWidth()), tostring(lim)))
            UIParent:SetWidth(savedW)
        else
            check("the content-sizing path is reachable from a test", false)
        end

        -- LIFTED OUT of UIParent, which is what the capture pipeline does.
        --
        -- This is the only case where the UIParent factor in the conversion
        -- does any work: for an ordinary child, `fs` already contains `us` and
        -- the two cancel. Reparented, they do not - and dropping the factor
        -- would then size the window against a screen measured in the wrong
        -- units. A mutation removing it survives every other assertion here.
        do
            local savedParent = f:GetParent()
            f:SetParent(WorldFrame or UIParent)
            local us = UIParent:GetEffectiveScale()
            local fs = f:GetEffectiveScale()
            local lim = (UIParent:GetHeight() * us) / fs - T.SCREEN_MARGIN
            local _, got = T.FitToScreen(820, 99999)
            check("a window lifted out of UIParent is still measured against the screen",
                  math.abs(got - lim) < 1,
                  ("%s vs %s"):format(tostring(got), tostring(lim)))
            check("  which is a different limit from the parented case",
                  math.abs(fs - us) > 0.01,
                  ("frame %s vs UIParent %s"):format(tostring(fs), tostring(us)))
            f:SetParent(savedParent)
        end

        -- The HEIGHT floor, which is the sidebar's own requirement rather than
        -- an arbitrary number.
        --
        -- ComputeContentSize raises the height so the last nav button clears the
        -- totals bar, and the sidebar has no scroll of its own - so clamping
        -- below that trades "the window is off-screen" for "half the navigation
        -- is off-screen", which is not a fix. Below the floor the honest answer
        -- is that the display cannot show this window, and an overflowing window
        -- beats one with no way to reach Options and turn the scale down.
        do
            local savedH2 = UIParent:GetHeight()
            UIParent:SetHeight(250)
            T.ResizeFrameToContent()
            local tooSmall = (250 * UIParent:GetEffectiveScale())
                             / (f:GetEffectiveScale() or 1) - T.SCREEN_MARGIN
            check("a display too short for the sidebar is not clamped into it",
                  f:GetHeight() > tooSmall,
                  ("%s vs the would-be limit %s"):format(
                      tostring(f:GetHeight()), tostring(tooSmall)))
            UIParent:SetHeight(savedH2)
        end
    end
    local btn = CreateFrame("Frame")
    local over, under = T.ApplyRosterIcon(btn)

    eq("the Who tab's icon is drawn", over:GetTextureFileID(), T.ROSTER_ICON_FILE_ID)
    eq("  and the old icon underneath it", under:GetTexture(), T.ROSTER_ICON_UNDERLAY)

    -- Order matters: BACKGROUND is beneath ARTWORK. The wrong way round and the
    -- old icon covers the new one on every client that HAS the file.
    eq("the old icon is on the lower layer", under:GetDrawLayer(), "BACKGROUND")
    eq("  and the new one above it", over:GetDrawLayer(), "ARTWORK")

    -- The Who tab art is not trimmed; the icon beneath it is.
    check("the Who tab art is drawn whole",
          over._texCoord and over._texCoord[1] == 0 and over._texCoord[2] == 1,
          tostring(over._texCoord and over._texCoord[1]))
    check("  while the Icons file under it is trimmed, as such art needs",
          under._texCoord and under._texCoord[1] > 0,
          tostring(under._texCoord and under._texCoord[1]))

    -- The measurement itself, pinned: if a future client ever DOES reject a bad
    -- id, this fails and a check becomes worth writing again.
    local bogus = CreateFrame("Frame"):CreateTexture()
    bogus:SetTexture(999999999)
    eq("a file id the client does not have is echoed back, not rejected",
       bogus:GetTextureFileID(), 999999999)

    check("nothing to draw on is not a crash", T.ApplyRosterIcon(nil) == nil)
end

------------------------------------------------------------
-- Which row a right-click will act on
------------------------------------------------------------
-- The menu opens UNDER THE CURSOR, so the moment it appears the pointer is
-- over the menu and not over the row it belongs to. A hover highlight goes out
-- exactly when you need to know which character you are about to forget.

do
    local T = AltStable._test
    check("the renderer takes a menu subject", T.SetMenuSubject ~= nil)

    if T.SetMenuSubject then
        T.SetMenuSubject("Player-1-AAAA")
        eq("the subject is remembered", T.MarkedGuid(), "Player-1-AAAA")

        -- A GUID, not a row. Rows come from a POOL and are re-rendered by
        -- index, so the row that held a character when the menu opened can be
        -- showing somebody else by the time it closes - marking the row object
        -- would light the wrong name.
        T.SetMenuSubject(nil)
        eq("and closing the menu clears it", T.MarkedGuid(), nil)
    end

    -- The PAINTING, not just the state. The mark is what the player sees, and
    -- asserting the remembered guid says nothing about whether a texture
    -- lit - a mutation that never showed it passed all of the above.
    do
        -- BOTH halves of a row. The name is in the frozen column and the data
        -- in the scrollable one; they are separate frames, and a highlight on
        -- one of them lights half a row. The first attempt put the mark on one
        -- and the registration on the other, and this test skipped silently
        -- because of its own `and row.nameTipBtn` guard.
        local scroll = AltStable.CreateRow(UIParent, 18, {})
        local frozen = AltStable.CreateFrozenRow(UIParent, 18, 120)
        check("the scrollable half has a mark", scroll.mark ~= nil)
        check("the frozen half has one too", frozen.mark ~= nil)
        check("and the frozen half owns the right-click button",
              frozen.nameTipBtn ~= nil)

        local row = frozen
        if true then
            scroll.markGuid = "Player-1-CCCC"
            frozen.markGuid = "Player-1-CCCC"
            row.nameTipBtn.charData = { guid = "Player-1-CCCC", name = "C", class = "MAGE" }

            T.SetMenuSubject("Player-1-CCCC")
            check("the subject's row lights up", row.mark:IsShown())
            check("  and so does its other half", scroll.mark:IsShown())
            local c = row.mark._colorTexture
            check("  at the menu strength",
                  c and math.abs(c[4] - T.MARK_MENU) < 0.001, tostring(c and c[4]))

            -- Brighter than hover, or the two states are one state: the menu
            -- mark has to survive the pointer moving onto the menu.
            check("  which is brighter than hover", T.MARK_MENU > T.MARK_HOVER,
                  ("%s vs %s"):format(tostring(T.MARK_MENU), tostring(T.MARK_HOVER)))

            -- Somebody else's menu does not light this row.
            T.SetMenuSubject("Player-1-DDDD")
            check("another character's menu leaves it dark", not row.mark:IsShown())

            T.SetMenuSubject(nil)
            check("  and closing clears it", not row.mark:IsShown())

            -- A POOLED RE-RENDER. Rows are reused by index, so a sync record
            -- landing while the menu is open re-renders the row under it as
            -- somebody else. Setting markGuid was not enough: the texture kept
            -- whatever state the previous occupant left it in, so the addon
            -- pointed at the wrong character as "the row this right-click acts
            -- on" while the menu still belonged to the old one.
            T.SetMenuSubject("Player-1-CCCC")
            check("the subject's row is lit before the refresh", frozen.mark:IsShown())
            AltStable.RenderFrozenCharRow(frozen,
                { guid = "Player-1-EEEE", name = "E", class = "MAGE" }, 1)
            check("  and a re-render as somebody else puts it out",
                  not frozen.mark:IsShown())
            AltStable.RenderFrozenCharRow(frozen,
                { guid = "Player-1-CCCC", name = "C", class = "MAGE" }, 1)
            check("  while re-rendering the subject lights it again",
                  frozen.mark:IsShown())
            T.SetMenuSubject(nil)

            -- Every render path clears it, including the frozen filler - which
            -- was the one that did not, so a hovered name left a lit band in an
            -- empty name column when the list shortened under it.
            frozen.nameTipBtn:GetScript("OnEnter")(frozen.nameTipBtn)
            AltStable.RenderFrozenCharRow(frozen,
                { guid = "Player-1-CCCC", name = "C", class = "MAGE" }, 1)
            frozen.nameTipBtn.charData = { guid = "Player-1-CCCC" }
            frozen.nameTipBtn:GetScript("OnEnter")(frozen.nameTipBtn)
            check("a hovered row is lit", frozen.mark:IsShown())
            AltStable.RenderFrozenFillerRow(frozen, 1)
            check("  and becoming a filler row puts it out",
                  not frozen.mark:IsShown())

            -- The scrollable half's filler too. Found by a mutation aimed at
            -- the frozen one that matched this instead, which is the more
            -- useful kind of accident.
            scroll.nameTipBtn = scroll.nameTipBtn or frozen.nameTipBtn
            AltStable.RenderRow(scroll,
                { guid = "Player-1-CCCC", name = "C", class = "MAGE" }, 1, {})
            T.SetMenuSubject("Player-1-CCCC")
            check("the scrollable half lights for the menu", scroll.mark:IsShown())
            AltStable.RenderFillerRow(scroll, 1)
            check("  and its filler row puts it out", not scroll.mark:IsShown())
            T.SetMenuSubject(nil)

            -- A STALE HOVER. The cursor does not move when the list refreshes
            -- under it, so OnLeave never fires - and without dropping the
            -- hovered guid when its row becomes somebody else, it survives and
            -- later lights whichever row happens to be given that character.
            AltStable.RenderFrozenCharRow(frozen,
                { guid = "Player-1-FFFF", name = "F", class = "MAGE" }, 1)
            frozen.nameTipBtn.charData = { guid = "Player-1-FFFF", name = "F",
                                           class = "MAGE", money = 1 }
            frozen.nameTipBtn:GetScript("OnEnter")(frozen.nameTipBtn)
            check("a hovered row is lit before the refresh", frozen.mark:IsShown())
            -- The list refreshes and this row now holds somebody else.
            AltStable.RenderFrozenCharRow(frozen,
                { guid = "Player-1-GGGG", name = "G", class = "MAGE" }, 1)
            check("  and it goes dark", not frozen.mark:IsShown())
            -- The character that WAS hovered turns up on another row. Nothing
            -- is under the cursor there, so it must not light.
            AltStable.RenderRow(scroll,
                { guid = "Player-1-FFFF", name = "F", class = "MAGE" }, 1, {})
            check("  and the character it belonged to does not light elsewhere",
                  not scroll.mark:IsShown())
            frozen.nameTipBtn:GetScript("OnLeave")(frozen.nameTipBtn)
            frozen.nameTipBtn:GetScript("OnLeave")(frozen.nameTipBtn)
            -- Put the row back to a character, or the hover assertions further
            -- down have a filler row to light and nothing to light it with.
            AltStable.RenderFrozenCharRow(frozen,
                { guid = "Player-1-CCCC", name = "C", class = "MAGE" }, 1)
            frozen.nameTipBtn.charData = { guid = "Player-1-CCCC", name = "C",
                                           class = "MAGE", money = 1 }

            -- The two halves light EQUALLY. Within one draw layer order is
            -- creation order, and the frozen half created its mark before the
            -- class tint while the scrollable half created it after - so one
            -- painted under the tint and the other over it, and the halves of
            -- one row lit at different strengths.
            -- `_created` is the stub's record of texture creation order,
            -- which is what the client uses to break a tie within one draw
            -- layer at the same sublevel.
            local fm, ft = frozen.mark._created, frozen.classTint._created
            local sm, st = scroll.mark._created, scroll.classTint._created
            check("the frozen half paints its mark above the class tint",
                  (fm or 0) > (ft or 0), ("%s vs %s"):format(tostring(fm), tostring(ft)))
            check("  as the scrollable half does",
                  (sm or 0) > (st or 0), ("%s vs %s"):format(tostring(sm), tostring(st)))

            -- Hover, through the real handler.
            row.nameTipBtn:GetScript("OnEnter")(row.nameTipBtn)
            check("hovering the name lights the row", row.mark:IsShown())
            local h = row.mark._colorTexture
            check("  at the fainter hover strength",
                  h and math.abs(h[4] - T.MARK_HOVER) < 0.001, tostring(h and h[4]))
            row.nameTipBtn:GetScript("OnLeave")(row.nameTipBtn)
            check("  and leaving puts it out", not row.mark:IsShown())
        end
    end

    -- Through the real menu, not just the setter: opening marks, closing
    -- unmarks, and a menu that never opens marks nothing.
    if AltStable.ShowCharacterMenu then
        local char = { guid = "Player-1-BBBB", name = "Somebody", class = "MAGE" }
        AltStable.ShowCharacterMenu(char)
        eq("opening the menu marks its character", T.MarkedGuid(), "Player-1-BBBB")
        AltStable.CloseCharacterMenu()
        eq("  and closing it unmarks", T.MarkedGuid(), nil)

        -- An entryless menu never opens, so it must not leave a row lit with
        -- nothing on screen to explain it.
        local realEntries = AltStable.CharacterMenuEntries
        AltStable.CharacterMenuEntries = function() return {} end
        AltStable.ShowCharacterMenu(char)
        eq("a menu that never opens marks nothing", T.MarkedGuid(), nil)
        AltStable.CharacterMenuEntries = realEntries
    end
end

------------------------------------------------------------
-- The account label on a group header
------------------------------------------------------------
-- It read "(Account: Default)" on every group for everybody, because the group
-- item never carried an account at all: `item.account` was nil and "Default"
-- was the fallback for nil, not a value anybody had.

do
    local T = AltStable._test
    check("the account collection is reachable", T.CollectAccounts ~= nil)

    local function acc(...)
        local chars = {}
        for _, a in ipairs({ ... }) do chars[#chars + 1] = { account = a } end
        return T.CollectAccounts(chars)
    end

    eq("no accounts at all gives an empty list", #acc(), 0)
    eq("  as does a character that never got one", #acc(nil), 0)
    eq("  or an empty string, which is what the scanner writes when unset",
       #acc(""), 0)

    -- A SET: the same account on nine characters is one account, not nine.
    eq("one account on many characters is one account", #acc(1, 1, 1), 1)

    -- Two accounts on one realm is the entire point of the sync feature, and
    -- the only case where naming them distinguishes anything.
    local two = acc(2, 1, 2)
    eq("two accounts are both listed", #two, 2)
    eq("  in a stable order", two[1] .. "," .. two[2], "1,2")

    -- NUMERIC order, not text. 1 and 2 sort the same either way, which is why
    -- the check above could not see that a plain table.sort put account 10
    -- before account 2.
    local many = acc(10, 2, 1)
    eq("ten accounts sort after two, not before",
       table.concat(many, ","), "1,2,10")

    -- Numbers and strings are the same account: the scanner writes
    -- AltStableConfig.accountNumber, and a profile edited by hand can hold
    -- either.
    eq("1 and \"1\" are one account", #acc(1, "1"), 1)

    -- The RENDERING, on a real row rather than a bare frame.
    local grow = AltStable.CreateRow(UIParent, 18, {})
    AltStable.RenderGroupRow(grow, { kind = "group", realm = "R", count = 2,
                                     accounts = { "1" }, sumLevel = 2, sumGold = 0 })
    check("a single-account group shows no account label",
          grow.groupLabel and not grow.groupLabel:IsShown())
    AltStable.RenderGroupRow(grow, { kind = "group", realm = "R", count = 2,
                                     accounts = { "1", "2" }, sumLevel = 2, sumGold = 0 })
    check("  while a mixed one names them", grow.groupLabel:IsShown())
    local txt = grow.groupLabel:GetText() or ""
    -- It read "(Account: Default)" on every group for everybody, because the
    -- item never carried an account and "Default" was the fallback for nil.
    check("  and never says Default", txt:find("Default", 1, true) == nil, txt)
    check("  listing the accounts it found",
          txt:find("1", 1, true) and txt:find("2", 1, true), txt)
end

------------------------------------------------------------
-- The row tooltip opens beside the window, not on it
------------------------------------------------------------
-- ANCHOR_RIGHT put it immediately right of the NAME cell - the leftmost column
-- - so it covered the table it describes, and for rows near the top it covered
-- the column headers and the title bar as well.

do
    local T = AltStable._test
    local frozen = AltStable.CreateFrozenRow(UIParent, 18, 120)
    local btn = frozen.nameTipBtn
    check("the frozen row has a name button", btn ~= nil)
    if btn then
        btn.charData = { guid = "g", name = "N", class = "MAGE", money = 1 }
        -- With room beside it: boxed in, it opens by the name (below).
        local pinned = _G["AltStableSheet"]
        local wasL, wasR, wasUL, wasUR = pinned._GetLeft, pinned._GetRight, UIParent._GetLeft, UIParent._GetRight
        UIParent._GetLeft, UIParent._GetRight = 0, 1000
        pinned._GetLeft, pinned._GetRight = 10, 400
        btn:GetScript("OnEnter")(btn)
        pinned._GetLeft, pinned._GetRight, UIParent._GetLeft, UIParent._GetRight = wasL, wasR, wasUL, wasUR

        -- The owner is recorded too: "which widget is this tooltip about" is
        -- what the client uses to close it, and the stub answered it with the
        -- tooltip itself until this test needed it.
        eq("the tooltip knows which cell it is about", GameTooltip:GetOwner(), btn)

        local point, rel, relPoint = GameTooltip:GetPoint(1)
        check("the tooltip is anchored to the sheet, not the cell",
              rel == _G["AltStableSheet"], tostring(rel))
        check("  off its right edge", relPoint == "TOPRIGHT", tostring(relPoint))

        -- ...unless there is no ROOM there, which is what moving it off the
        -- table bought at first: the sheet usually sits near the right edge of
        -- the display, so "just outside its right edge" was just outside the
        -- display, and the tooltip was clipped instead of covering anything.
        --
        -- The side is chosen from the room beside the window, before the
        -- tooltip is populated. Measuring it afterwards and flipping looked
        -- more precise and did not work: a tooltip's size is not final in the
        -- frame it is shown, so the check read the layout it had before its
        -- lines went in, agreed with itself, and still opened half off screen.
        local sheet = _G["AltStableSheet"]
        local savedL, savedR = sheet._GetLeft, sheet._GetRight
        local savedUL, savedUR = UIParent._GetLeft, UIParent._GetRight
        local savedSS, savedUS = sheet._scale, UIParent._scale
        UIParent._GetLeft, UIParent._GetRight = 0, 1000

        -- DIFFERING SCALES, or the conversion is untestable: with both at 1,
        -- every `* ss` and `* us` in SideRoomPx can be deleted and the suite
        -- stays green. That is the exact mutation this work re-earned from the
        -- Options tab, and it was unguarded here.
        --
        -- The sheet is a CHILD of UIParent, so its effective scale already
        -- includes UIParent's: setting the two to different numbers does not
        -- make their effective scales differ. Its OWN scale has to be the
        -- inverse. At 0.5 under a UIParent of 2 the sheet's effective scale is
        -- 1 against the screen's 2, so its raw coordinates are half the size
        -- they look - a window that appears hard against the right edge is
        -- really mid-display with room to spare.
        sheet._scale, UIParent._scale = 0.5, 2
        sheet._GetLeft, sheet._GetRight = 400, 995
        btn:GetScript("OnEnter")(btn)
        local _, _, scaledPoint = GameTooltip:GetPoint(1)
        check("the room beside the window is measured in one coordinate space",
              scaledPoint == "TOPRIGHT", tostring(scaledPoint))
        sheet._scale, UIParent._scale = savedSS, savedUS

        -- The WIDTH is in the tooltip's own units while the room is in physical
        -- pixels, so the comparison needs the tooltip's scale too - the same
        -- unit mixing, one layer up and in the one place it is not obvious.
        -- With every scale at 1 that conversion is a no-op and can be deleted
        -- with the suite green, which is exactly what it was.
        local savedTS = GameTooltip._scale
        GameTooltip._scale = 4          -- a 320-unit tooltip is 1280px wide
        -- 400 on the right: enough for an UNCONVERTED 320, not for the 1280 it
        -- really needs. The left has that.
        UIParent._GetRight = 3000
        sheet._GetLeft, sheet._GetRight = 1400, 2600
        btn:GetScript("OnEnter")(btn)
        local _, _, bigPoint = GameTooltip:GetPoint(1)
        check("a tooltip wider than the room beside the window opens on the left",
              bigPoint == "TOPLEFT", tostring(bigPoint))
        GameTooltip._scale = savedTS
        UIParent._GetRight = 1000

        -- Window hard against the right edge: no room there, plenty on the left.
        sheet._GetLeft, sheet._GetRight = 400, 995
        btn:GetScript("OnEnter")(btn)
        local _, rel2, relPoint2 = GameTooltip:GetPoint(1)
        check("with no room on the right the tooltip opens on the left",
              relPoint2 == "TOPLEFT", tostring(relPoint2))
        eq("  still anchored to the sheet", rel2, sheet)

        -- Window on the left with room to spare: it stays on the right, or
        -- "flips" quietly becomes "always on the left".
        sheet._GetLeft, sheet._GetRight = 10, 400
        btn:GetScript("OnEnter")(btn)
        local _, _, relPoint3 = GameTooltip:GetPoint(1)
        check("  while a window with room keeps it on the right",
              relPoint3 == "TOPRIGHT", tostring(relPoint3))

        -- LEVEL WITH THE ROW (#702), through the same physical pixels.
        do
            local topS, topB, sc = sheet._GetTop, btn._GetTop, btn._scale
            sheet._GetTop, btn._GetTop = 900, 300
            sheet._scale, btn._scale, GameTooltip._scale = 0.5, 2, 3
            btn:GetScript("OnEnter")(btn)
            local _, _, _, _, y2 = GameTooltip:GetPoint(1)
            local want = (300 * btn:GetEffectiveScale() - 900 * sheet:GetEffectiveScale())
                         / GameTooltip:GetEffectiveScale()
            check("it opens level with its row, whatever the window's, the row's and its own scales", math.abs(y2 - want) < 1e-6,
                  tostring(y2) .. " want " .. tostring(want))
            check("  (and the three differ, or this proves nothing)",
                  btn:GetEffectiveScale() ~= sheet:GetEffectiveScale()
                  and GameTooltip:GetEffectiveScale() ~= 1 and want ~= -600, tostring(want))
            sheet._scale, btn._scale, GameTooltip._scale = savedSS, sc, savedTS
            sheet._GetTop, btn._GetTop = topS, topB
        end

        -- Boxed in on both sides, as maximized: by the name then. Beside the
        -- window, the client pushed it back over the table's far end.
        sheet._GetLeft, sheet._GetRight = 50, 990
        btn:GetScript("OnEnter")(btn)
        eq("  and with room on neither side it opens by the name",
           GameTooltip:GetAnchorType(), "ANCHOR_RIGHT")

        sheet._GetLeft, sheet._GetRight = savedL, savedR
        UIParent._GetLeft, UIParent._GetRight = savedUL, savedUR
        sheet._scale, UIParent._scale = savedSS, savedUS

        -- The fallback matters: the Roster raises this same tooltip from a
        -- card, where there is no sheet frame to hang off.
        local saved = _G["AltStableSheet"]
        _G["AltStableSheet"] = nil
        btn:GetScript("OnEnter")(btn)
        -- The ANCHOR TYPE, not the owner. The owner is already this button from
        -- the anchored call above, so `GetOwner() == btn` passes whether the
        -- fallback ran or not - which is exactly what it did.
        check("  and falls back to the cell when there is no sheet",
              GameTooltip:GetAnchorType() == "ANCHOR_RIGHT",
              tostring(GameTooltip:GetAnchorType()))
        _G["AltStableSheet"] = saved
    end
end

-- The Options tab's background is the material too (#97 phase 3).
--
-- This one was already a clipped texture rather than a backdrop - it owns the
-- window's bottom-right corner - so it was rounded correctly and still opaque,
-- a slab with a neatly trimmed corner.
do
    local optBG = AltStable._test.optBG
    check("the Options tab has a background", optBG ~= nil)
    if optBG then
        local pane = AltStable.SkinPaneColor()
        local c = optBG._colorTexture
        check("  and it is the material, not a slab",
              c and c[1] == pane[1] and c[4] == pane[4],
              c and ("%s a=%s"):format(c[1], c[4]) or "nil")
    end
end

-- And the data underlay gets out from under it.
--
-- That underlay spans the body viewports - below the column headers, above the
-- footer - while a plugin panel runs from the title bar to the footer. Left
-- shown underneath a translucent one, the overlapping part was two layers of
-- pane and the rest was one: a hard horizontal seam about 30px below the title
-- and another near the bottom. It has been there since the underlay was added
-- and could not be seen while those panels were opaque.
do
    local dataBG = AltStable._dataBG
    check("the data underlay exists under glass", dataBG ~= nil)
    local btns = AltStable._test.sidebarBtns or {}
    local optBtn, tableBtn
    for _, b in ipairs(btns) do
        if b.sectionId == "options" then optBtn = b
        elseif not optBtn and not tableBtn then tableBtn = b end
    end
    if dataBG and optBtn and tableBtn then
        optBtn:GetScript("OnClick")(optBtn)
        check("a panel tab puts it away", not dataBG:IsShown())
        tableBtn:GetScript("OnClick")(tableBtn)
        check("  and a table tab brings it back", dataBG:IsShown())
    else
        check("there is a panel tab and a table tab to switch between",
              false, "no nav buttons to drive")
    end
end

-- The rows ask the skin for their band (#97), and the underlay is the surface
-- they sit on.
--
-- The arithmetic is asserted in test_glass; what cannot be asserted there is
-- whether a rendered row actually uses it. Twenty-one opaque bands in the flat
-- theme's charcoal is what the table WAS inside a glass window, and every one
-- of them came through this one call.
do
    local row = AltStable.CreateRow(UIParent, 18, {})
    local char = { guid = "Player-1-ROWBG", name = "R", class = "MAGE" }
    local function same(got, want)
        if not got then return false end
        for i = 1, 4 do if got[i] ~= want[i] then return false end end
        return true
    end

    AltStable.RenderRow(row, char, 2, {})
    check("an even row is painted with the skin's band",
          same(row.bg._colorTexture, { AltStable.SkinRowStripe(2) }),
          table.concat(row.bg._colorTexture or {}, ","))
    AltStable.RenderRow(row, char, 3, {})
    check("  and an odd row with the odd one",
          same(row.bg._colorTexture, { AltStable.SkinRowStripe(3) }),
          table.concat(row.bg._colorTexture or {}, ","))

    -- PARITY FOLLOWS THE DISPLAY INDEX, not the pooled row. Rows are reused as
    -- the list scrolls, so parity read off the slot would make a row change
    -- shade as it travelled rather than staying with the character in it.
    local a = { unpack(row.bg._colorTexture) }
    AltStable.RenderRow(row, char, 4, {})
    check("  and the same row at the next index changes band",
          not same(row.bg._colorTexture, a),
          table.concat(row.bg._colorTexture or {}, ","))

    -- The empty space below the last character is the same table, not a
    -- different material: the fillers carry the striping to the bottom.
    -- At the OPPOSITE parity to the row above, or the check passes on the
    -- colour the previous render happened to leave behind - which is exactly
    -- what it did, and a mutation deleting the paint survived it.
    AltStable.RenderFillerRow(row, 3)
    check("a filler row keeps the striping going",
          same(row.bg._colorTexture, { AltStable.SkinRowStripe(3) }),
          table.concat(row.bg._colorTexture or {}, ","))

    AltStable.RenderGroupRow(row, { kind = "group", realm = "R", count = 1 })
    check("and a realm band is the skin's band",
          same(row.bg._colorTexture, { AltStable.SkinGroupBand() }),
          table.concat(row.bg._colorTexture or {}, ","))

    -- BOTH HALVES. The name lives in the frozen column and the data in the
    -- scrollable one, side by side and separate - so a band asserted on one of
    -- them is half a row. Found by a mutation that blanked the frozen filler
    -- and passed everything above it.
    local frozen = AltStable.CreateFrozenRow(UIParent, 18, 120)
    AltStable.RenderFrozenCharRow(frozen, char, 3)
    check("the frozen half is painted from the skin too",
          same(frozen.bg._colorTexture, { AltStable.SkinRowStripe(3) }),
          table.concat(frozen.bg._colorTexture or {}, ","))
    -- The filler at the EVEN index, and the row above it odd. An odd row under
    -- glass paints nothing at all, so checking a filler there cannot tell a
    -- painted row from an unpainted one - which is how the first version of
    -- this passed a mutation that blanked it.
    AltStable.RenderFrozenFillerRow(frozen, 2)
    check("  and keeps striping past the last character",
          same(frozen.bg._colorTexture, { AltStable.SkinRowStripe(2) }),
          table.concat(frozen.bg._colorTexture or {}, ","))
    AltStable.RenderFrozenGroupRow(frozen, { kind = "group", realm = "R", count = 1 })
    check("  and carries the realm band with the other half",
          same(frozen.bg._colorTexture, { AltStable.SkinGroupBand() }),
          table.concat(frozen.bg._colorTexture or {}, ","))

    -- BOTH column headers, which are two frames for the same reason the rows
    -- are: the name column is frozen and the rest scrolls under it. One of them
    -- left behind is a header that changes colour halfway across the table.
    for _, key in ipairs({ "headerBG", "frozenHeaderBG" }) do
        local bg = AltStable._test[key]
        check(key .. " exists", bg ~= nil)
        if bg then
            check("  and is painted with the skin's header band",
                  same(bg._colorTexture, { AltStable.SkinHeaderBand() }),
                  table.concat(bg._colorTexture or {}, ","))
        end
    end

    -- AND IT ENDS WHERE THE TABLE ENDS.
    --
    -- The surface was pinned once at frame creation, 36 from the bottom, while
    -- the viewport's bottom MOVES: 23 with no horizontal scrollbar and 43 with
    -- one. Thirteen pixels of difference, invisible while every row painted an
    -- opaque band over it - and the moment the rows became lifts, a strip of
    -- moving world under the last row. The top was frozen the same way, at the
    -- header height of whichever section happened to build the frame.
    do
        local sheet = _G["AltStableSheet"]
        local dataBG = AltStable._dataBG
        local body = sheet and sheet.bodyScroll
        local function edge(region, want)
            for i = 1, (region:GetNumPoints() or 0) do
                local point, _, _, x, y = region:GetPoint(i)
                if point == want then return x, y end
            end
        end
        check("there is a surface and a viewport to compare", dataBG and body)
        if dataBG and body then
            local heldX, heldY = edge(body, "BOTTOMRIGHT")
            AltStable._test.ApplyContentAnchors(false, false)
            local _, surfaceBot = edge(dataBG, "BOTTOMRIGHT")
            local _, viewBot    = edge(body,   "BOTTOMRIGHT")
            eq("the surface ends where the table ends", surfaceBot, viewBot)
            -- With a horizontal scrollbar the table ends above it, and the
            -- surface still runs to the footer (Codex review of #685).
            AltStable._test.ApplyContentAnchors(true, false)
            local _, sBotH = edge(dataBG, "BOTTOMRIGHT")
            local _, vBotH = edge(body,   "BOTTOMRIGHT")
            check("  scrolling sideways: the table ends above the scrollbar", vBotH > viewBot, tostring(vBotH))
            eq("  the surface still at the footer", sBotH, surfaceBot)
            AltStable._test.ApplyContentAnchors(heldY ~= viewBot, heldX ~= -2)
            local _, surfaceTop = edge(dataBG, "TOPLEFT")
            local _, viewTop    = edge(body,   "TOPLEFT")
            eq("  and starts where it starts", surfaceTop, viewTop)

            -- ON EVERY SECTION, not just the one that built the frame. The
            -- header is 28 tall here and 64 on others, so a top frozen at
            -- creation is right exactly once - and a test that only ever looks
            -- at the default section cannot tell a tracked edge from a frozen
            -- one that happens to match.
            local moved = false
            for _, b in ipairs(AltStable._test.sidebarBtns or {}) do
                -- The TABLE sections. Options is a panel: it hides the body and
                -- the surface with it, so there is nothing to line up there.
                if b.sectionId and b.sectionId ~= "options" then
                    b:GetScript("OnClick")(b)
                    local _, t2 = edge(dataBG, "TOPLEFT")
                    local _, v2 = edge(body,   "TOPLEFT")
                    eq("  on every section's header height", t2, v2)
                    if t2 ~= surfaceTop then moved = true end
                end
            end
            check("  and at least one section moved that edge", moved,
                  "otherwise this proves nothing")
        end
    end

    -- The surface itself, which had been painted with the PANE - a translucent
    -- panel colour - while twenty-one opaque rows sat on top hiding it.
    local dataBG = AltStable._dataBG
    if dataBG then
        local d = AltStable.SkinBackingColor()
        check("the underlay is the reading surface",
              same(dataBG._colorTexture, { d[1], d[2], d[3], d[4] }),
              table.concat(dataBG._colorTexture or {}, ","))
        eq("  at the player's backing opacity (#639)", dataBG._colorTexture[4], AltStable.BackingOpacity())
    end
end

------------------------------------------------------------
-- The skin picker in Options (#108)
------------------------------------------------------------
-- The material shipped reachable only from `/alts skin`, so a player who never
-- read the release notes never knew there was one.
do
    local btns = AltStable._test.skinBtns or {}
    local skins = 0
    for _ in pairs(AltStable.SKINS) do skins = skins + 1 end
    eq("there is a button per skin", #btns, skins)
    -- BUILT FROM THE TABLE, so a fourth preset arrives on its own rather than
    -- being a fourth place to remember.
    local labels = {}
    for i, b in ipairs(btns) do labels[i] = b.lbl:GetText() end
    eq("flat comes first, because it is the unstyled one", btns[1].skinName, "flat")
    for _, b in ipairs(btns) do
        eq("  " .. b.skinName .. " wears its own label",
           b.lbl:GetText(), AltStable.SKINS[b.skinName].label or b.skinName)
    end

    local held = AltStableConfig.skin
    -- CHOOSING ONE WRITES IT AND SAYS SO. The material is built when the window
    -- is, so this changes the next load - and a picker that looked like it had
    -- done nothing is why the command version says "reload" in chat.
    local loaded = AltStable.SkinName()
    local other
    for _, b in ipairs(btns) do if b.skinName ~= loaded then other = b end end
    other:GetScript("OnClick")(other)
    eq("clicking a skin stores it", AltStableConfig.skin, other.skinName)
    local prompt = AltStable._test.SkinReloadPrompt()
    check("  and the panel says it needs a reload", prompt ~= nil, tostring(prompt))
    check("  naming the one you picked",
          prompt and prompt:find(AltStable.SKINS[other.skinName].label, 1, true) ~= nil,
          tostring(prompt))

    -- And NOT while the choice matches what the window is already wearing:
    -- a permanent "reload" on a panel with nothing pending is noise.
    local current
    for _, b in ipairs(btns) do if b.skinName == loaded then current = b end end
    current:GetScript("OnClick")(current)
    eq("choosing the loaded skin is not a pending change",
       AltStable._test.SkinReloadPrompt(), nil)

    -- The selected button is the one ON DISK, not the one loaded - that is the
    -- whole point of showing a pending state at all.
    other:GetScript("OnClick")(other)
    -- ALL THREE CHANNELS. The accent is gold, {1.00, 0.82, 0.00}, so checking
    -- red alone is satisfied by plain white - and the painter is SHARED with
    -- the accent row now, so one slip there would drop the selection colour
    -- from both rows at once with the suite green.
    local function isAccent(fs)
        local ar, ag, ab = AltStable.GetAccentRGB()
        local r, g, b = fs:GetTextColor()
        return r == ar and g == ag and b == ab
    end
    local lit, litName = 0, nil
    for _, b in ipairs(btns) do
        if isAccent(b.lbl) then lit = lit + 1; litName = b.skinName end
    end
    eq("exactly one skin button reads as chosen", lit, 1)
    -- And it is the one ON DISK. Lighting the LOADED one instead passes a
    -- count and shows the player their choice did not take.
    eq("  and it is the one just chosen, not the one loaded",
       litName, other.skinName)
    check("  which is not the loaded one", other.skinName ~= loaded)

    -- CHANGING THE ACCENT REPAINTS THIS ROW. Its selected button is painted in
    -- the accent, so it goes stale on exactly the same event the accent row
    -- does - and that row has always refreshed itself.
    do
        local heldTheme = AltStableConfig.theme
        -- OPEN, because the callback is guarded on the panel being shown - a
        -- repaint of a hidden panel is work nobody sees, and OnShow covers the
        -- other direction. Driving this with the panel hidden tests neither.
        local panel = AltStable._test.optionsPanel
        local wasShown = panel:IsShown()
        panel:Show()
        local before = { AltStable.GetAccentRGB() }
        AltStable.SetConfigValue("theme", AltStableConfig.theme == "class" and "dark" or "class")
        AltStable.ApplyTheme()
        local after = { AltStable.GetAccentRGB() }
        if after[1] ~= before[1] or after[2] ~= before[2] or after[3] ~= before[3] then
            local stale = 0
            for _, b in ipairs(btns) do
                if b.skinName == AltStable.PendingSkinName() and not isAccent(b.lbl) then
                    stale = stale + 1
                end
            end
            eq("the chosen skin is repainted when the accent changes", stale, 0)
        else
            check("the accent actually changed, or this proves nothing", false,
                  "class colour matched gold")
        end
        AltStable.SetConfigValue("theme", heldTheme)
        AltStable.ApplyTheme()
        if not wasShown then panel:Hide() end
    end

    -- AND THE PANEL RE-SYNCS IT ON OPEN. `/alts skin` writes the config from
    -- outside this panel and says "reload" in chat; opening Options after that
    -- and seeing the OLD skin lit, with no pending line, contradicts the
    -- message the player just read - and invites them to click the lit button
    -- and discard the choice they made.
    do
        local other2
        for _, b in ipairs(btns) do
            if b.skinName ~= AltStable.SkinName() then other2 = b end
        end
        AltStable.SetConfigValue("skin", AltStable.SkinName())   -- nothing pending
        AltStable._test.RefreshSkinRow()
        eq("nothing pending to start with", AltStable._test.SkinReloadPrompt(), nil)
        AltStable.SetConfigValue("skin", other2.skinName)        -- as /alts skin does
        -- THROUGH THE PANEL'S OWN OnShow, not by calling the refresher: the
        -- bug was that OnShow re-synced every other control and not this one,
        -- and a test that refreshes it itself cannot see that.
        local optPanel = AltStable._test.optionsPanel
        optPanel:GetScript("OnShow")(optPanel)
        check("a skin chosen from the command line shows as pending on open",
              AltStable._test.SkinReloadPrompt() ~= nil)
        local chosen
        for _, b in ipairs(btns) do if isAccent(b.lbl) then chosen = b.skinName end end
        eq("  and the row lights the one that was chosen", chosen, other2.skinName)
    end

    -- THE RELOAD BUTTON IS REACHABLE. It sat beside the skin buttons first,
    -- and the Options viewport is not the 820 the tab asks for - the sidebar
    -- and the scrollbar take it to about 563, the three choices already end
    -- near 382, and the button was pushed off the right edge. The panel
    -- scrolls vertically only, so the one action this row exists to offer
    -- could not be reached at all.
    do
        local btn = AltStable._test.SkinReloadButton()
        local VIEWPORT = 820 - (AltStable.LAYOUT.SIDEBAR_WIDTH or 230) - 26
        local right
        for i = 1, btn:GetNumPoints() do
            local point, _, relPoint, x = btn:GetPoint(i)
            if point == "TOPRIGHT" and relPoint == "TOPRIGHT" then right = x end
        end
        check("the Reload button hangs off the panel's own right edge",
              right ~= nil and right < 0, tostring(right))
        -- Pinned to the right means its LEFT is viewport - padding - width, and
        -- it cannot be pushed anywhere by a longer message.
        local leftEdge = VIEWPORT + (right or 0) - btn:GetWidth()
        check("  so it sits inside the viewport whatever the message says",
              leftEdge > 0 and leftEdge < VIEWPORT,
              ("left %s of %s"):format(tostring(leftEdge), VIEWPORT))
        -- And the message is bounded by it rather than running under it.
        local bounded = false
        local fs = AltStable._test.SkinReloadText and AltStable._test.SkinReloadText()
        if fs then
            for i = 1, fs:GetNumPoints() do
                local point, rel = fs:GetPoint(i)
                if point == "RIGHT" and rel == btn then bounded = true end
            end
            check("  with the message stopping where the button starts", bounded)
        end
    end

    AltStableConfig.skin = held
end

------------------------------------------------------------
-- The window eats the mouse (#74)
------------------------------------------------------------
-- A frame with the mouse disabled is transparent to it, so the 3D world
-- underneath kept getting mouseover through every part of this window that is
-- not a row or a button - the sidebar, the gaps between rows, the footer, a
-- whole plugin panel. In a city that is a unit tooltip following the cursor
-- across the sheet the whole time it is open.
do
    local sheet = AltStable._test.frame
    -- Any capture left pending by an earlier test gets to finish first: its
    -- restore is a timer, and asserting before it runs is asserting mid-shot.
    WoW.flushTimers()
    check("the window takes the mouse itself", sheet:IsMouseEnabled())
    -- As built, not as left by whatever ran before: a capture's restore turns
    -- it back on, so the state now answers yes even if the window was created
    -- click-through.
    check("  and was built that way", AltStable._test.frameMouseAtBuild == true)

    -- THE HARNESS AGREES WITH THE CLIENT about a nil. EnableMouse(nil) is a
    -- disable there; reading it as an enable here would put the wrong default
    -- back by another door, for any call site that ever passes a config value.
    do
        local probe = CreateFrame("Frame", nil, UIParent)
        check("a fresh frame does not take the mouse", not probe:IsMouseEnabled())
        probe:EnableMouse(nil)
        check("  and EnableMouse(nil) does not give it one",
              not probe:IsMouseEnabled())
        local btn = CreateFrame("Button", nil, UIParent)
        check("  while a button has it from the start", btn:IsMouseEnabled())
    end

    -- AND IT LETS GO WHEN IT IS INVISIBLE, then takes the mouse back. An
    -- alpha-0 frame still takes the mouse, and the capture hides this window by
    -- alpha (Capture.lua), so without this a capture would leave an invisible
    -- full-size dead zone for its three seconds.
    -- ANY alpha-0 counts: the hook is on SetAlpha itself, so whoever zeroes it.
    sheet:SetAlpha(1)
    check("visible means clickable", sheet:IsMouseEnabled())
    sheet:SetAlpha(0)
    check("  and hiding it by alpha releases the mouse",
          not sheet:IsMouseEnabled())
    sheet:SetAlpha(1)
    check("  and showing it takes the mouse back", sheet:IsMouseEnabled())

    -- It is still DRAGGABLE, which is what the old comment was protecting:
    -- the title bar owns the drag, and enabling the mouse here does not touch
    -- that.
    check("  and is still movable", sheet:IsMovable())
    -- NOT behind `if bar then`: a guard around the only assertion protecting
    -- "dragging still works" means renaming the seam deletes the guarantee
    -- without anything going red.
    local bar = AltStable._test.titleBar
    check("the title bar seam is exported", bar ~= nil)
    check("  and the title bar still holds the drag",
          bar and bar:IsMouseEnabled() and bar:GetScript("OnDragStart") ~= nil)
end

------------------------------------------------------------
-- Our own prompts (Prompt.lua, #199)
------------------------------------------------------------
-- A StaticPopup from addon code taints Blizzard's dialog pool (measured on
-- 70205: the player's Quit then failed). Ours are frames of our own: visible
-- over a hidden interface, one exit for every way out, and the keyboard always
-- given back.
do
    local closes = {}
    local function show(kind, opts)
        opts.onClose = function(choice) closes[#closes + 1] = choice or "none" end
        return AltStable.ShowPrompt(kind, opts)
    end

    -- Alt+Z, no showcase: still seen. Nothing was lifted, so nothing to drop.
    SetUIVisibility(false)
    local P = show("Test", { text = "Sure?", buttons = { "Yes", "No" } })
    check("with the interface hidden by Alt+Z a prompt is seen", P:IsVisible())
    SetUIVisibility(true)

    P.buttons[1]:GetScript("OnClick")(P.buttons[1])
    eq("a button closes it with its index", closes[1], 1)
    eq("  once", #closes, 1)
    check("  and the keyboard is given back", not P:IsKeyboardEnabled())

    -- Shown again while up: the first showing ends as a dismissal, before the
    -- second one's handlers are installed.
    closes = {}
    show("Test", { text = "First?", buttons = { "Yes", "No" } })
    show("Test", { text = "Second?", buttons = { "Yes", "No" } })
    eq("a prompt replaced while up ends the first as a dismissal", closes[1], "none")
    P:GetScript("OnKeyDown")(P, "ESCAPE")
    eq("  and the second still answers, once", #closes, 2)

    -- Any other key passes through: the player can still walk.
    show("Test", { text = "Walk?", buttons = { "Yes", "No" } })
    P:GetScript("OnKeyDown")(P, "W")
    check("a movement key is handed on", P._propagate == true and P:IsShown())
    -- A restricted propagation call (unmeasured in combat): the keyboard goes
    -- back rather than staying grabbed.
    P.SetPropagateKeyboardInput = function() error("restricted") end
    P:GetScript("OnKeyDown")(P, "W")
    check("  a failing propagation call releases the keyboard", not P:IsKeyboardEnabled())
    P.SetPropagateKeyboardInput = nil
    P:Hide()

    -- In combat it does not take the keyboard at all.
    WoW.combat = true
    show("Test", { text = "Fight?", buttons = { "Yes", "No" } })
    check("shown in combat it leaves the keyboard alone", not P:IsKeyboardEnabled())
    P:Hide()
    WoW.combat = false

    -- The copy box: focused and selected; Enter and Escape close it, and the
    -- focus goes with it.
    local C = AltStable.ShowCopyText("Copy:", "abc")
    check("the copy box is focused", C.edit:HasFocus())
    C.edit:GetScript("OnEnterPressed")(C.edit)
    check("  Enter closes it", not C:IsShown())
    check("  and lets go of the focus", not C.edit:HasFocus())
    C = AltStable.ShowCopyText("Copy:", "abc")
    C.edit:GetScript("OnEscapePressed")(C.edit)
    check("  so does Escape", not C:IsShown() and not C.edit:HasFocus())
end

------------------------------------------------------------
-- The world's names off while presenting (LibShowcase's hideWorldNames;
-- owner, 2026-12-18): on by default, the box hands it to the showcase
------------------------------------------------------------
do
    local opts = AltStable.Showcase and AltStable.Showcase.opts
    if opts then
        local held = AltStableConfig.hideWorldNamesOnPresentation
        AltStableConfig.hideWorldNamesOnPresentation = nil
        AltStable._test.SyncShowcaseOptions()
        eq("on by default", AltStableConfig.hideWorldNamesOnPresentation, true)
        eq("  handed to the showcase", opts.hideWorldNames, true)
        AltStableConfig.hideWorldNamesOnPresentation = false
        AltStable._test.SyncShowcaseOptions()
        eq("unticked: the names stay", opts.hideWorldNames, false)
        local cb = AltStable._test.OptCamera.names
        cb:SetChecked(true); cb:GetScript("OnClick")(cb)
        eq("the box saves it", AltStableConfig.hideWorldNamesOnPresentation, true)
        AltStable._test.SyncShowcaseOptions()
        eq("  and the next open hides them", opts.hideWorldNames, true)
        AltStableConfig.hideWorldNamesOnPresentation = held
    end
end

------------------------------------------------------------
-- The showcase's callbacks (LibShowcase r3)
------------------------------------------------------------
do
    local opts = AltStable.Showcase and AltStable.Showcase.opts
    check("the showcase instance exists against r3", opts ~= nil)
    local sheet = AltStable.EnsureSheetVisible and AltStable.EnsureSheetVisible()
    sheet = AltStable._test.CameraPresentation.sheetFrame or sheet
    if opts and sheet then
        -- Every forced exit closes the sheet: the library has already put the
        -- camera and the UI back.
        for _, reason in ipairs({ "ui-shown", "combat", "logout", "loading" }) do
            sheet:Show()
            opts.onForcedExit(reason)
            check("a forced exit (" .. reason .. ") closes the sheet", not sheet:IsShown())
        end
        -- A dialog bringing the UI back mid-showcase: the sheet stays.
        sheet:Show()
        opts.onGameUIShown("dialog")
        check("the UI shown for a dialog leaves the sheet open", sheet:IsShown())
        sheet:Hide()
    end
end

------------------------------------------------------------
-- "Reload now?" - with a button that is ALLOWED to reload (#89)
------------------------------------------------------------
-- ReloadUI() from our code is blocked on this client (measured). The prompt's
-- Reload button is a secure /reload macro, so the click is Blizzard's code.
do
    WoW.reloaded = 0
    check("a reload can be offered", AltStable.ShowReloadPrompt("Reload now?") == true)
    local f = AltStable._test.ReloadPrompt()
    check("  and the prompt is up", f and f:IsShown())
    check("  saying what it was asked to", f and f.text:GetText() == "Reload now?")
    local r = f.reload
    eq("its Reload button runs a macro", r:GetAttribute("type"), "macro")
    eq("  the /reload macro", r:GetAttribute("macrotext"), "/reload")
    -- Its OnClick is the template's secure action (the kit's, as on the
    -- client); a script of ours around it would make the click ours.
    check("  and has no click script of ours, which would make the click ours",
          r:GetScript("PreClick") == nil and r:GetScript("PostClick") == nil)
    WoW.secureActions = {}
    WoW.click(r, "LeftButton", true); WoW.click(r, "LeftButton", false)
    eq("  a click (press and release) runs the macro once", #WoW.secureActions, 1)
    eq("  the /reload macro", WoW.secureActions[1] and WoW.secureActions[1].macrotext, "/reload")
    check("  and answers the press as well as the release",
          (function()
              local up, down = false, false
              for _, c in ipairs(WoW.registeredClicks(r)) do
                  if c == "AnyUp" then up = true end
                  if c == "AnyDown" then down = true end
              end
              return up and down
          end)())
    eq("nothing of ours called ReloadUI to get here", WoW.reloaded, 0)

    -- Not a child of the sheet: a protected frame's parent cannot be hidden in
    -- combat, and the sheet has to close on Escape mid-fight.
    local p, inSheet = f:GetParent(), false
    while p do
        if p == AltStable._test.frame then inSheet = true end
        p = p.GetParent and p:GetParent()
    end
    check("the prompt is not inside the sheet", not inSheet)
    eq("  it hangs from nothing, so a hidden interface does not hide it", f:GetParent(), nil)
    SetUIVisibility(false)
    check("  and stays visible with the interface hidden", f:IsVisible())
    SetUIVisibility(true)

    f.later:GetScript("OnClick")(f.later)
    check("Later puts it away", not f:IsShown())

    AltStable.ShowReloadPrompt("again")
    f:GetScript("OnEvent")(f, "PLAYER_REGEN_DISABLED")
    check("combat puts it away before the lockdown", not f:IsShown())

    WoW.combat = true
    check("in combat it is not offered at all", AltStable.ShowReloadPrompt("x") == false)
    check("  and does not appear", not f:IsShown())
    WoW.combat = false

    -- The Options skin row's Reload offers the same prompt.
    local btn = AltStable._test.SkinReloadButton()
    btn:GetScript("OnClick")(btn)
    check("the skin row's Reload offers the prompt", f:IsShown())
    check("  saying why", tostring(f.text:GetText()):find("new look", 1, true) ~= nil,
          tostring(f.text:GetText()))
    eq("  without reloading by itself", WoW.reloaded, 0)
    f:Hide()
end

------------------------------------------------------------
-- A capture through the REAL camera showcase (#89 review)
------------------------------------------------------------
-- The showcase hides the game UI and lifts the sheet out of it. A capture
-- then hides UIParent itself - and hiding a parent fires OnHide on the
-- children still shown, the sheet included when it is under UIParent. The
-- sheet has to tell that apart from being CLOSED: the first must leave the
-- showcase alone, the second must end it. A flag set for the whole capture
-- could not: Alt+Z mid-capture closed the sheet and the showcase stayed on,
-- camera and all, with no window to close it from.
do
    local P = AltStable._test.portrait
    local Cam = AltStable._test.CameraPresentation
    local sheet = AltStable._test.frame
    AltStableConfig.enableWorldCameraPresentation = true
    WoW.cvars["test_cameraOverShoulder"] = "0"

    local function openSheet()
        sheet:Hide()
        pcall(Cam.ForceRestore, Cam, "test")
        check("  (the restore left nothing running)", not Cam.active)
        SetUIVisibility(true)
        AltStable.EnsureSheetVisible()
    end

    -- Alt+Z mid-capture, showcase on.
    openSheet()
    check("the sheet is open with the showcase running", sheet:IsShown() and Cam.active)
    P.Capture()
    check("a capture starts from the open sheet", P.capturing())
    SetUIVisibility(true)                       -- the player presses Alt+Z
    check("  Alt+Z abandons it", not P.capturing())
    check("  and closes the sheet, as Alt+Z does with the showcase up", not sheet:IsShown())
    eq("  and the showcase gives the interface back", Cam.uiHidden, false)
    eq("  and is on its way out, not left running", Cam.mode, "exit")
    eq("  with the sheet back under UIParent", sheet:GetParent(), UIParent)

    -- Showcase NOT hiding the UI: the sheet stays under UIParent, so the
    -- capture's own hide reaches it as a parent hide. That must not end the
    -- showcase, and the interface coming back must not replay the open.
    AltStableConfig.hideGameUIOnPresentation = false
    openSheet()
    check("with the UI left up, the sheet is under UIParent", sheet:GetParent() == UIParent)
    local enters = 0
    local realEnter = Cam.Enter
    Cam.Enter = function(self, ...) enters = enters + 1; return realEnter(self, ...) end
    P.Capture()
    check("  a capture hides the interface", not UIParent:IsShown())
    check("  and the showcase survives the sheet losing its parent", Cam.active and Cam.mode ~= "exit")
    P.AbandonCapture(nil, true)                 -- cancel, the watchdog, death
    check("  the interface is back", UIParent:IsShown())
    eq("  and coming back did not re-enter the showcase", enters, 0)
    check("  the sheet is still open", sheet:IsShown())

    -- CLOSED while the capture has UIParent down: the sheet was not visible,
    -- so the client fires no OnHide at all. The close still has to end the
    -- showcase, and must not leave the next open swallowed.
    P.Capture()
    check("  a second capture has the interface down", not UIParent:IsShown())
    local realOnHide = sheet:GetScript("OnHide")
    sheet:SetScript("OnHide", nil)              -- what the client does here
    sheet:Hide()
    sheet:SetScript("OnHide", realOnHide)
    eq("closing it mid-capture still ends the showcase", Cam.mode, "exit")
    P.AbandonCapture(nil, true)
    pcall(Cam.ForceRestore, Cam, "test")
    check("  (the restore left nothing running)", not Cam.active)
    enters = 0
    AltStable.EnsureSheetVisible()
    eq("  and the next open is a real one", enters, 1)
    Cam.Enter = realEnter

    -- An open that keeps the game UI up (OpenSheetOn's keepGameUI, #440):
    -- hiding it would hide the bank, whose OnHide ends the visit (Codex
    -- review of #587). Only that open: the setting is the setting.
    AltStableConfig.hideGameUIOnPresentation = nil
    sheet:Hide(); pcall(Cam.ForceRestore, Cam, "test"); SetUIVisibility(true)
    AltStable._keepGameUIOnOpen = true
    AltStable.EnsureSheetVisible()
    AltStable._keepGameUIOnOpen = nil
    check("an open that keeps the game UI: the showcase runs", Cam.active)
    check("  with the game UI up", not Cam.uiHidden and UIParent:IsShown())
    sheet:Hide(); pcall(Cam.ForceRestore, Cam, "test"); SetUIVisibility(true)
    AltStable.EnsureSheetVisible()
    check("  the next plain open hides it, as the setting says", Cam.uiHidden == true)

    AltStableConfig.hideGameUIOnPresentation = nil
    sheet:Hide()
    pcall(Cam.ForceRestore, Cam, "test")
    AltStableConfig.enableWorldCameraPresentation = nil
end

------------------------------------------------------------
-- Column dividers are one physical pixel wide (#563)
------------------------------------------------------------
-- A 1-unit divider is under a pixel wide where the sheet's scale is low, and
-- both of its edges can snap to one pixel: the line vanished between some
-- columns. One pixel = 768 / screen height / the sheet's effective scale,
-- measured here against the sheet itself, lifted or not (Codex, #569).
do
    local T = AltStable._test
    local sheet = T.frame
    local Cam = T.CameraPresentation
    local heldScale, heldUI = AltStableConfig.scale, UIParent:GetScale()
    local heldW, heldH = WoW.screenW, WoW.screenH
    local heldAnim, heldCam = AltStableConfig.enableOpenAnimation, AltStableConfig.enableWorldCameraPresentation
    local function near(a, b) return math.abs(a - b) < 1e-9 end
    local function pixel() return 768 / WoW.screenH / sheet:GetEffectiveScale() end
    -- Every divider in use, header and rows, has the given width.
    local function allAt(w)
        local _, _, hdrDivs, rows = T.ColumnLayout()
        local n, bad = 0, nil
        for _, d in ipairs(hdrDivs) do n = n + 1; if not near(d:GetWidth(), w) then bad = d:GetWidth() end end
        for _, row in ipairs(rows) do
            for _, d in ipairs(row.dividers or {}) do n = n + 1; if not near(d:GetWidth(), w) then bad = d:GetWidth() end end
        end
        return n > 0 and bad == nil, tostring(n) .. " dividers, one at " .. tostring(bad) .. ", want " .. w
    end

    AltStableConfig.enableOpenAnimation = false
    AltStableConfig.enableWorldCameraPresentation = false
    AltStable.FinishOpenAnimation()   -- an earlier block's fade, never ticked to its end
    sheet:Hide()
    pcall(Cam.ForceRestore, Cam, "test")
    WoW.screenW, WoW.screenH = 1920, 1080
    UIParent:SetScale(0.64)
    AltStable.SetScale(1)
    AltStable.EnsureSheetVisible()
    WoW.flushTimers()
    eq("one pixel in the sheet's units", AltStable.HairlineWidth(), 768 / 1080 / 0.64)
    local ok, why = allAt(pixel())
    check("the header's and the rows' dividers are one pixel wide", ok, why)
    check("  which is more than a unit at this scale", pixel() > 1)

    AltStable.SetScale(0.8)
    WoW.flushTimers()
    ok, why = allAt(pixel())
    check("AltStable's own scale changed: every divider follows", ok, why)
    eq("  at the new pixel", AltStable.HairlineWidth(), 768 / 1080 / (0.64 * 0.8))

    UIParent:SetScale(1.0)
    local watch = T.displayWatch
    watch:GetScript("OnEvent")(watch, "UI_SCALE_CHANGED")
    WoW.flushTimers()
    ok, why = allAt(pixel())
    check("the WoW UI scale changed: every divider follows", ok, why)

    WoW.screenW, WoW.screenH = 3840, 2160
    watch:GetScript("OnEvent")(watch, "DISPLAY_SIZE_CHANGED")
    WoW.flushTimers()
    ok, why = allAt(pixel())
    check("the display changed: every divider follows", ok, why)
    check("  which is under a unit on a 4K screen", pixel() < 1)

    -- Dividers made now get the pixel at once: a new row's, and the header's,
    -- which every change of tab builds again.
    local cols = T.ColumnLayout()
    local row = AltStable.CreateRow(sheet, 20, cols)
    check("a new row has dividers", row.dividers[1] ~= nil)
    check("  one pixel wide", near(row.dividers[1]:GetWidth(), pixel()), tostring(row.dividers[1]:GetWidth()))
    local btnFor = {}
    for _, b in ipairs(T.sidebarBtns) do if b.sectionId then btnFor[b.sectionId] = b end end
    for _, d in pairs(select(2, T.HeaderPools())) do d:SetWidth(5) end
    btnFor.gear:GetScript("OnClick")(btnFor.gear)
    local _, _, hdrDivs = T.ColumnLayout()
    check("the Gear tab's header has dividers", hdrDivs[1] ~= nil)
    check("  built one pixel wide", near(hdrDivs[1]:GetWidth(), pixel()), tostring(hdrDivs[1]:GetWidth()))
    btnFor.summary:GetScript("OnClick")(btnFor.summary)

    -- THE PRESENTATION LIFTS THE SHEET out of UIParent, keeping its effective
    -- scale as its own (LibShowcase I.Lift), and the open fade runs after it,
    -- ending on the setting's scale: lifted, the sheet's effective scale is
    -- then not UIParent's times the setting (Codex, #569). The dividers follow
    -- the sheet as it is, and are left alone while the fade runs.
    sheet:Hide()
    pcall(Cam.ForceRestore, Cam, "test")
    WoW.screenW, WoW.screenH = 1920, 1080
    UIParent:SetScale(0.64)
    AltStable.SetScale(1)
    AltStableConfig.enableOpenAnimation = true
    AltStableConfig.enableWorldCameraPresentation = true
    SetUIVisibility(true)
    AltStable.EnsureSheetVisible()
    check("presented, the sheet is lifted out of UIParent", Cam.uiHidden == true and sheet:GetParent() ~= UIParent,
          tostring(Cam.uiHidden) .. " " .. tostring(Cam.active) .. " " .. tostring(sheet:GetParent() == UIParent))
    -- At its own strata, under the item search's DIALOG: lifted to DIALOG
    -- itself, a click on Maximize raised it over the open results (#702).
    eq("  at its own strata, below our DIALOG windows", sheet:GetFrameStrata(), "MEDIUM")
    local widthAtStart = select(3, T.ColumnLayout())[1]:GetWidth()
    local tick = T.OpenAnimTick()
    check("  the fade is running", tick ~= nil)
    if tick then tick(0.1) end
    eq("  not resized while the fade runs", select(3, T.ColumnLayout())[1]:GetWidth(), widthAtStart)
    AltStable.FinishOpenAnimation()
    -- It used to be not UIParent's times the setting: the fade ended on the
    -- setting alone, which is #593. Lifted, it keeps its size on screen.
    check("  and lifted, the sheet's scale is UIParent's times the setting (#593)",
          near(sheet:GetEffectiveScale(), 0.64), tostring(sheet:GetEffectiveScale()))
    WoW.flushTimers()
    ok, why = allAt(pixel())
    check("  and every divider is one pixel of the lifted sheet", ok, why)

    -- The scale changed while lifted, then the UI comes back: the drop puts
    -- the parent back and, with keepLiftedScale (LibShowcase r16, #595), the
    -- scale chosen while presented, not the one at the lift. The dividers
    -- follow that.
    eq("the showcase keeps a scale changed while lifted (keepLiftedScale)",
       AltStable.Showcase and AltStable.Showcase.opts.keepLiftedScale, true)
    AltStable.SetScale(1.25)
    check("  set while lifted, in lifted terms", near(sheet:GetScale(), 1.25 * 0.64), tostring(sheet:GetScale()))
    WoW.flushTimers()
    ok, why = allAt(pixel())
    check("AltStable's scale changed while lifted: the dividers follow", ok, why)
    pcall(Cam.ForceRestore, Cam, "test")
    check("the UI back, the sheet is under UIParent again", sheet:GetParent() == UIParent)
    eq("  at the same strata", sheet:GetFrameStrata(), "MEDIUM")
    check("  at the scale chosen while presented, not the lift's (#595)", near(sheet:GetScale(), 1.25),
          tostring(sheet:GetScale()))
    WoW.flushTimers()
    ok, why = allAt(pixel())
    check("  and its dividers are one pixel of the scale it has now", ok, why)

    sheet:Hide()
    pcall(Cam.ForceRestore, Cam, "test")
    WoW.screenH = nil
    eq("no screen size read: a unit, as before", AltStable.HairlineWidth(), 1)

    WoW.screenW, WoW.screenH = heldW, heldH
    UIParent:SetScale(heldUI)
    AltStable.SetScale(heldScale or 1)
    AltStableConfig.scale = heldScale
    AltStableConfig.enableOpenAnimation, AltStableConfig.enableWorldCameraPresentation = heldAnim, heldCam
    WoW.flushTimers()
end


------------------------------------------------------------
-- Unticking World camera presentation lets go of the camera at once (#564)
------------------------------------------------------------
-- The Options page is inside the sheet, so the box is only clicked with the
-- sheet open and the presentation running. It used to save the setting and
-- nothing else: the camera kept orbiting until the sheet closed.
do
    local Cam = AltStable._test.CameraPresentation
    local sheet = AltStable._test.frame
    local box = AltStable._test.OptCamera.camera
    local panel = AltStable._test.optionsPanel
    local function click(on) box:SetChecked(on); box:GetScript("OnClick")(box) end

    AltStableConfig.enableWorldCameraPresentation = true
    sheet:Hide()
    pcall(Cam.ForceRestore, Cam, "test")
    SetUIVisibility(true)
    WoW.cvars["cameraView"] = "1"
    AltStable.EnsureSheetVisible()
    panel:GetScript("OnShow")(panel)
    check("the sheet is open with the presentation running",
          sheet:IsShown() and Cam.active and Cam.mode ~= "exit")
    check("  hiding the game UI", Cam.uiHidden == true)
    check("  and the box ticked", box:GetChecked() == true)

    click(false)
    eq("unticking it saves the setting", AltStableConfig.enableWorldCameraPresentation, false)
    eq("  and ends the presentation now", Cam.mode, "exit")
    eq("  giving the game UI back", Cam.uiHidden, false)
    check("  and the interface shows", UIParent:IsShown())
    eq("  the camera back on the player's own view", WoW.camera.view, 1)
    check("  while the sheet stays open", sheet:IsShown())
    eq("  back under UIParent", sheet:GetParent(), UIParent)

    pcall(Cam.ForceRestore, Cam, "test")
    click(false)
    check("unticked with nothing running, it starts nothing", not Cam.active)

    click(true)
    eq("ticking it again saves the setting", AltStableConfig.enableWorldCameraPresentation, true)
    check("  but doesn't start a presentation with the sheet already open", not Cam.active)
    sheet:Hide()
    AltStable.EnsureSheetVisible()
    check("  the next open does", Cam.active and Cam.mode ~= "exit")

    click(false)
    sheet:Hide()
    pcall(Cam.ForceRestore, Cam, "test")
    AltStable.EnsureSheetVisible()
    check("unticked, the next open presents nothing", not Cam.active)

    sheet:Hide()
    pcall(Cam.ForceRestore, Cam, "test")
    AltStableConfig.enableWorldCameraPresentation = nil
    WoW.cvars["cameraView"] = nil
end

------------------------------------------------------------
-- The capture button glows when a new portrait is due (#128)
------------------------------------------------------------

do
    local btn, glow, txt = AltStable._test.refBtn, AltStable._test.refGlow, AltStable._test.refTipText
    check("the capture button and its glow exist", btn ~= nil and glow ~= nil and AltStable.UpdateCaptureGlow ~= nil)
    if btn and glow and AltStable.UpdateCaptureGlow then
        local function tipText() return txt and txt:GetText() or "" end
        WoW.combat = false
        AltStableConfig.portraitGlow = nil
        local due = { due = true, reason = "missing", changedSlots = {} }
        AltStable.UpdateCaptureGlow(due)
        check("no Companion found: no glow (#779)", btn._glowing == false and not glow:IsShown())
        check("  the button stays, on Windows", btn:IsShown())
        AltStableCutoutManifest = {}
        AltStable.UpdateCaptureGlow(due)
        check("a due capture makes the button glow", btn._glowing == true and glow:IsShown())
        -- The option takes the button away, and the search button moves up.
        local function nextTo() return select(2, AltStable._test.searchBtn:GetPoint(1)) end
        AltStable.SetCompanionShown(false)
        check("Companion features off: no button, no glow", not btn:IsShown() and btn._glowing == false)
        eq("  the search button in its place", nextTo(), AltStable._test.navBtn)
        AltStable.SetCompanionShown(true)
        check("  on again: it is back", btn:IsShown())
        eq("  beside the search button", nextTo(), btn)
        -- A Mac: nothing without the Companion's files, everything with them.
        WoW.windows, AltStableCutoutManifest = false, nil
        AltStable.ApplyCompanion()
        check("a Mac without its files: no button", not btn:IsShown())
        AltStableCutoutManifest = {}
        AltStable.ApplyCompanion()
        check("  with them: the button", btn:IsShown())
        WoW.windows = true
        AltStable.UpdateCaptureGlow(due)
        -- Without the Companion a capture is two screenshots and nothing more,
        -- and the button gave no hint of it (owner's call, #124).
        check("the capture button says the Companion is needed",
              tipText():find("Needs AltStable Companion", 1, true), tipText())
        check("  and the tooltip says why", tipText():find("No portrait", 1, true), tipText())

        AltStable.UpdateCaptureGlow({ due = true, reason = "changed", changedSlots = { "Chest", "Legs" } })
        check("changed gear names the slots in the tooltip", tipText():find("Chest, Legs", 1, true), tipText())

        AltStable.UpdateCaptureGlow({ due = false, reason = "pending", changedSlots = {} })
        check("a capture waiting for the converter does not glow", btn._glowing == false and not glow:IsShown())
        check("  but the tooltip says it is waiting", tipText():find("waiting for AltStable Companion", 1, true), tipText())

        AltStable.UpdateCaptureGlow({ due = false, reason = "none", changedSlots = {} })
        check("with nothing to say, the tooltip is the plain one", not tipText():find("\n\n", 1, true))

        WoW.combat = true
        AltStable.UpdateCaptureGlow({ due = true, reason = "missing", changedSlots = {} })
        check("no glow in combat", btn._glowing == false and not glow:IsShown())
        WoW.combat = false
        AltStable.UpdateCaptureGlow({ due = true, reason = "missing", changedSlots = {} }, true)
        check("no glow when the caller says combat, before the lockdown has begun",
              btn._glowing == false and not glow:IsShown())
        AltStable.UpdateCaptureGlow({ due = true, reason = "missing", changedSlots = {} }, false)
        check("  and glowing again when it says combat is over", btn._glowing == true)

        -- The tooltip grows with its text: a long slot list is not cut off.
        local tip = AltStable._test.refTip
        local realH = txt.GetStringHeight
        txt.GetStringHeight = function() return 140 end
        AltStable.UpdateCaptureGlow({ due = true, reason = "changed",
            changedSlots = { "Head", "Shoulder", "Chest", "Waist", "Legs", "Feet", "Wrist", "Hands" } })
        check("the tooltip is as tall as its text", tip:GetHeight() >= 140, tostring(tip:GetHeight()))
        txt.GetStringHeight = realH

        AltStableConfig.portraitGlow = false
        AltStable.UpdateCaptureGlow({ due = true, reason = "missing", changedSlots = {} })
        check("no glow when switched off", btn._glowing == false and not glow:IsShown())
        check("  the tooltip still says a capture is due", tipText():find("No portrait", 1, true))
        AltStableConfig.portraitGlow = nil
        AltStable.UpdateCaptureGlow({ due = false, reason = "none", changedSlots = {} })
        AltStableCutoutManifest = nil
    end
end

------------------------------------------------------------
-- "<name> asks to sync with you" (#61)
------------------------------------------------------------
do
    local core = AltStable._test.CoreFrame
    local onCoreEvent = core:GetScript("OnEvent")
    local function ask(who)
        onCoreEvent(core, "CHAT_MSG_ADDON", AltStable._test.PREFIX,
                    AltStable._test.MSG_REQUEST_V .. "|0", "WHISPER", who)
    end
    local function flush()
        for _ = 1, 10 do if #WoW.timers == 0 then break end WoW.flushTimers() end
    end
    -- Our own prompt (Prompt.lua), one frame per kind: a list of at most one,
    -- carrying the name it shows.
    local function asks()
        local P = AltStable._test.Prompt("SyncAsk")
        if not (P and P:IsShown()) then return {} end
        return { { dialog = P, arg1 = (P.text:GetText() or ""):match("^|cffffffff(.-)|r") } }
    end
    -- A button by its index (1 Allow, 2 Not now, 3 Never), or the Escape key.
    local function press(p, which)
        local P = p.dialog
        if which == "ESCAPE" then
            P:GetScript("OnKeyDown")(P, "ESCAPE")
        else
            P.buttons[which]:GetScript("OnClick")(P.buttons[which])
        end
        flush()
    end
    local function fresh()
        WoW.reset(); AltStable._test.ResetSyncState(); AltStable._test.ResetSyncPrompts()
        AltStableConfig = { peerWatermarks = {}, sidebarGrouped = false }
        AltStable.EnsureSheetVisible()
    end

    fresh()
    WoW.popups = {}
    ask("Asker Surname")
    local shown = asks()
    eq("a stranger asking raises the prompt", #shown, 1)
    eq("  ours, never a StaticPopup (#199)", #WoW.popups, 0)
    local p = shown[1]
    if p then
        eq("  naming them", p.arg1, "Asker Surname")
        eq("  with three answers", p.dialog.buttons[3]:GetText(), "Never")
        check("  parented to nothing, so a hidden UI cannot hide it", p.dialog:GetParent() == nil)
        check("  above the sheet", p.dialog:GetFrameStrata() == "FULLSCREEN_DIALOG")
        ask("Asker Surname")
        eq("  and asking again does not raise a second one", #asks(), 1)

        -- Escape is "Not now": nothing refused, still waiting - and the key
        -- stops at the prompt, so the sheet (in UISpecialFrames) stays open.
        press(p, "ESCAPE")
        eq("Escape refuses nobody", AltStable.SyncAuthFor("Asker Surname"), AltStable.AUTH_ASK)
        eq("  the request is still waiting", #AltStable.PendingSyncRequests(), 1)
        eq("  the key is not passed on to close the sheet", p.dialog._propagate, false)
        check("  and the prompt gives the keyboard back", not p.dialog:IsKeyboardEnabled())
        ask("Asker Surname")
        eq("  and they are not prompted again this session", #asks(), 0)
    end

    -- Not now, the middle button: the same as Escape.
    fresh()
    ask("Later Surname")
    p = asks()[1]
    if p then
        press(p, 2)
        eq("Not now refuses nobody", AltStable.SyncAuthFor("Later Surname"), AltStable.AUTH_ASK)
    end

    -- Never, from the third button.
    fresh()
    ask("Rude Surname")
    p = asks()[1]
    if p then
        press(p, 3)
        eq("Never refuses them for good", AltStable.SyncAuthFor("Rude Surname"), AltStable.AUTH_NEVER)
    end

    -- Allow serves them.
    fresh()
    ask("Kind Surname")
    p = asks()[1]
    if p then
        WoW.sent = {}
        press(p, 1)
        eq("Allow approves them", AltStable.SyncAuthFor("Kind Surname"), AltStable.AUTH_AUTO)
        -- DATA, not just traffic: the request Allow sends back is traffic too.
        local chunks = 0
        for _, m in ipairs(WoW.sent) do
            if m.target == "Kind Surname"
                and m.text:sub(1, #AltStable._test.MSG_CHUNK_V) == AltStable._test.MSG_CHUNK_V then
                chunks = chunks + 1
            end
        end
        check("  and serves what they asked", chunks > 0)
    end

    -- One at a time, the next after the first is answered.
    fresh()
    ask("First Surname")
    WoW.now = WoW.now + 1
    ask("Second Surname")
    eq("two askers: one prompt at a time", #asks(), 1)
    p = asks()[1]
    eq("  the first to ask first", p and p.arg1, "First Surname")
    if p then
        press(p, 2)
        local nxt = asks()[1]
        eq("  then the next", nxt and nxt.arg1, "Second Surname")
    end

    -- Answering announces, and the announcement looks for the next asker: that
    -- must not open the next prompt inside the click, where the click's own
    -- hide would dismiss it and that asker would never be asked (review of
    -- #136). With the UI hidden too: the prompt must not care.
    for _, button in ipairs({ 1, 3 }) do
        fresh()
        SetUIVisibility(false)
        ask("Front Surname")
        WoW.now = WoW.now + 1
        ask("Queued Surname")
        p = asks()[1]
        check("button " .. button .. " with the UI hidden: the prompt can be seen",
              p and p.dialog:IsVisible())
        if p then
            press(p, button)
            local nxt = asks()[1]
            eq("  and the next asker is still asked", nxt and nxt.arg1, "Queued Surname")
        end
        SetUIVisibility(true)
    end

    -- Answered elsewhere while the prompt is up: the stale question goes.
    fresh()
    ask("Slash Surname")
    check("a prompt is up", #asks() == 1)
    AltStable.AllowSyncPeer("Slash Surname")
    flush()
    eq("  answering by /alts allow takes it down", #asks(), 0)

    -- Taken down by code, not a button: the slot still comes free.
    fresh()
    ask("Hidden Surname")
    AltStable.HidePrompt("SyncAsk")
    flush()
    ask("After Surname")
    local nxt = asks()[1]
    eq("a prompt taken down by code still frees the slot", nxt and nxt.arg1, "After Surname")

    -- A waiting request expiring as the next one arrives shows ONE prompt.
    fresh()
    ask("Expiring Surname")
    p = asks()[1]
    if p then press(p, 2) end
    WoW.now = WoW.now + 301
    ask("Fresh Surname")
    eq("an expiry while choosing the next asker shows one prompt, not two", #asks(), 1)

    -- Served through /alts sync consent while the prompt is up: the question
    -- is answered, so it goes.
    fresh()
    ask("Consent Surname")
    check("a prompt is up for them", #asks() == 1)
    SlashCmdList["ALTSTABLE"]("sync Consent Surname")
    ask("Consent Surname")                    -- served now: we named them
    flush()
    eq("  serving them through /alts sync takes the stale prompt down", #asks(), 0)

    -- Not in combat; after it.
    fresh()
    WoW.combat = true
    ask("Combat Surname")
    eq("no prompt in combat", #asks(), 0)
    WoW.combat = false
    local regen = AltStable._test.SyncAskRegenFrame
    regen:GetScript("OnEvent")(regen, "PLAYER_REGEN_ENABLED")
    eq("  it comes when combat ends", #asks(), 1)

    -- Combat starting with the prompt up: it stays (closing it would count as
    -- asked), and the keyboard goes back before the lockdown.
    p = asks()[1]
    if p then
        check("  it holds the keyboard out of combat", p.dialog:IsKeyboardEnabled())
        p.dialog:GetScript("OnEvent")(p.dialog, "PLAYER_REGEN_DISABLED")
        check("combat starting with it up: it stays", p.dialog:IsShown())
        check("  and lets go of the keyboard", not p.dialog:IsKeyboardEnabled())
        p.dialog:GetScript("OnEvent")(p.dialog, "PLAYER_REGEN_ENABLED")
        check("  and takes it back when combat ends, so Escape stops at it again",
              p.dialog:IsKeyboardEnabled())
    end

    -- The consent lifecycle across prompts (#199): a sync question, then a
    -- copy box and a forget confirmation beside it, then the question
    -- answered elsewhere. Each prompt is its own frame, so the others stay,
    -- and the next asker is still asked.
    fresh()
    ask("Beside Surname")
    WoW.now = WoW.now + 1
    ask("Then Surname")
    AltStable.ShowCopyText("Copy this", "some text")
    AltStable.RequestForgetCharacter({ guid = "nobody", name = "Nobody" })
    local copyP, forgetP = AltStable._test.Prompt("Copy"), AltStable._test.Prompt("Forget")
    check("a copy box and a confirmation open beside the question",
          #asks() == 1 and copyP:IsShown() and forgetP:IsShown())
    -- Beside, not on top: no two prompts up share any vertical extent - checked
    -- now, and again after the question is replaced below (Codex, #201: a
    -- closed prompt left a gap, and the next question landed on the
    -- confirmation).
    local function disjoint()
        local spans = {}
        for _, kind in ipairs({ "SyncAsk", "Copy", "Forget" }) do
            local f = AltStable._test.Prompt(kind)
            if f and f:IsShown() then
                local _, _, _, _, y = f:GetPoint(1)
                spans[#spans + 1] = { top = y, bottom = y - f:GetHeight(), kind = kind }
            end
        end
        for i = 1, #spans do
            for j = i + 1, #spans do
                local a, b = spans[i], spans[j]
                if a.bottom < b.top and b.bottom < a.top then
                    return false, a.kind .. " overlaps " .. b.kind
                end
            end
        end
        return #spans, "ok"
    end
    local n, why = disjoint()
    check("  three prompts up, none covering another", n == 3, why)
    eq("  the question is unchanged", asks()[1] and asks()[1].arg1, "Beside Surname")
    AltStable.AllowSyncPeer("Beside Surname")
    flush()
    nxt = asks()[1]
    eq("answered elsewhere: the next asker is asked", nxt and nxt.arg1, "Then Surname")
    check("  and the copy box and the confirmation are untouched",
          copyP:IsShown() and forgetP:IsShown())
    n, why = disjoint()
    check("  the next question covers neither of them", n == 3, why)
    AltStable.HidePrompt("Copy")
    AltStable.ShowCopyText("Again", "text")
    n, why = disjoint()
    check("  nor does a prompt reopened after another closed", n == 3, why)
    AltStable.HidePrompt("Copy"); AltStable.HidePrompt("Forget")
    flush()
    eq("  closing them leaves the question up", #asks(), 1)

    ------------------------------------------------------------
    -- Options: requests and answers
    ------------------------------------------------------------
    fresh()
    -- Open, so the list redraws itself on each change as it would on screen:
    -- the point is that a request arriving with Options open shows up.
    local panel = AltStable._test.optionsPanel
    panel:Show()
    AltStable.DenySyncPeer("Foe Surname")
    AltStable.AllowSyncPeer("Pal Surname")
    ask("Waiter Surname")
    local rows = AltStable._test.SyncAuthRows
    check("Options has the requests-and-answers rows", type(rows) == "table")
    if rows then
        local function rowFor(name)
            for _, r in ipairs(rows) do
                if (r.label:GetText() or ""):find(name, 1, true) then return r end
            end
        end
        local foe, pal, waiter = rowFor("foe surname"), rowFor("pal surname"), rowFor("Waiter Surname")
        check("  a refused peer is listed", foe and foe.label:GetText():find("never", 1, true))
        check("  an allowed peer is listed", pal and pal.label:GetText():find("allowed", 1, true))
        check("  a waiting request is listed, without a restart",
              waiter and waiter.label:GetText():find("waiting", 1, true))
        if waiter then
            eq("  waiting: Allow / Never", waiter.first.label:GetText() .. "/"
               .. waiter.second.label:GetText(), "Allow/Never")
            waiter.second:GetScript("OnClick")()
            eq("  Never from the list refuses them",
               AltStable.SyncAuthFor("Waiter Surname"), AltStable.AUTH_NEVER)
        end
        if pal then
            eq("  allowed: Never / Forget", pal.first.label:GetText() .. "/"
               .. pal.second.label:GetText(), "Never/Forget")
            pal.second:GetScript("OnClick")()
            eq("  Forget from the list clears the answer",
               AltStable.SyncAuthFor("Pal Surname"), AltStable.AUTH_ASK)
            check("  and the list redraws without it", rowFor("pal surname") == nil)
        end
    end
    panel:Hide()
end

-- The cooldown toast's size and reminder (#759).
do
    local x = AltStable._test.OptToastExtras
    local samples, real = 0, AltStable.ShowToastSample
    AltStable.ShowToastSample = function() samples = samples + 1 end
    AltStableConfig.toastScale, AltStableConfig.toastRemindMinutes = nil, nil
    local panel = AltStable._test.optionsPanel
    panel:GetScript("OnShow")(panel)
    eq("the toast is at full size", x.size.value:GetText(), "100%")
    eq("  with no reminder", x.remind.value:GetText(), "Off")
    check("  and opening Options writes neither", AltStableConfig.toastScale == nil and AltStableConfig.toastRemindMinutes == nil and samples == 0)
    x.size:GetScript("OnValueChanged")(x.size, 122.4)
    eq("the size, in steps of 5", AltStableConfig.toastScale, 1.2)
    eq("  said beside it", x.size.value:GetText(), "120%")
    eq("  and shown", samples, 1)
    x.size:GetScript("OnValueChanged")(x.size, 121)
    eq("  not again within a step", samples, 1)
    x.remind:GetScript("OnValueChanged")(x.remind, 14)
    eq("the reminder, in minutes", AltStableConfig.toastRemindMinutes, 15)
    eq("  said beside it", x.remind.value:GetText(), "15 min before")
    eq("  with no sample", samples, 1)
    x.sample:GetScript("OnClick")(x.sample)
    eq("Show a sample", samples, 2)
    x.size.value:SetText("")
    panel:GetScript("OnShow")(panel)
    eq("opening Options shows what is saved", x.size.value:GetText(), "120%")
    AltStableConfig.toastScale = 1.23
    panel:GetScript("OnShow")(panel)
    check("  and doesn't round it", AltStableConfig.toastScale == 1.23 and samples == 2)
    AltStableConfig.toastsEnabled = false
    panel:GetScript("OnShow")(panel)
    check("toasts off: both greyed", not x.size:IsEnabled() and not x.remind:IsEnabled())
    AltStableConfig.toastsEnabled = true
    panel:GetScript("OnShow")(panel)
    check("  and back", x.size:IsEnabled() and x.remind:IsEnabled())
    AltStable.ShowToastSample = real
    AltStableConfig.toastScale, AltStableConfig.toastRemindMinutes = nil, nil
end

-- The Portrait angle slider (#149): 5-degree steps, through the shared setter,
-- Reset to the default, and Options shows what is saved.
do
    local slider, reset = AltStable._test.FacingSlider, AltStable._test.FacingReset
    check("Options has the Portrait angle slider", slider ~= nil and reset ~= nil)
    if slider and reset then
        local savedP = AltStablePortraits
        AltStablePortraits = nil
        slider:GetScript("OnValueChanged")(slider, 12.4)
        eq("the slider stores the angle, to 5 degrees", AltStable.GetPortraitFacing(), 10)
        slider:GetScript("OnValueChanged")(slider, -80)
        eq("  within -45..45", AltStable.GetPortraitFacing(), -45)
        reset:GetScript("OnClick")(reset)
        eq("Reset goes back to straight on", AltStable.GetPortraitFacing(), 0)
        AltStable.SetPortraitFacing(25)              -- as /alts portrait facing 25 does
        -- A slider that behaves like the client's: SetValue fires OnValueChanged.
        local shownValue
        local realSet = slider.SetValue
        slider.SetValue = function(self, v)
            shownValue = v
            self:GetScript("OnValueChanged")(self, v)
            return self
        end
        local optPanel = AltStable._test.optionsPanel
        optPanel:GetScript("OnShow")(optPanel)
        eq("opening Options shows the saved angle", shownValue, 25)

        -- Opening Options writes nothing: no store appears for an account that
        -- never captured.
        AltStablePortraits = nil
        optPanel:GetScript("OnShow")(optPanel)
        eq("opening Options creates no portrait store", AltStablePortraits, nil)
        -- Nor rounds an angle the command set between steps.
        AltStablePortraits = { version = 1, renders = {}, facing = 12 }
        optPanel:GetScript("OnShow")(optPanel)
        eq("  nor rewrites an off-step angle", AltStablePortraits.facing, 12)

        -- A drag writes only when the rounded angle changes.
        local writes = 0
        local realSetF = AltStable.SetPortraitFacing
        AltStable.SetPortraitFacing = function(...) writes = writes + 1; return realSetF(...) end
        slider:GetScript("OnValueChanged")(slider, 10.2)
        slider:GetScript("OnValueChanged")(slider, 11.4)
        slider:GetScript("OnValueChanged")(slider, 9.1)
        eq("a drag inside one step writes once", writes, 1)
        AltStable.SetPortraitFacing = realSetF

        -- Refused (a newer AltStable's store): the slider shows what is stored.
        AltStablePortraits = { version = 99, renders = {}, facing = 5 }
        shownValue = nil
        slider:GetScript("OnValueChanged")(slider, 30)
        eq("a refused write snaps the slider back", shownValue, 5)
        eq("  and the store is untouched", AltStablePortraits.facing, 5)

        -- The command, with Options open, moves the slider.
        AltStablePortraits = nil
        optPanel:Show()
        shownValue = nil
        AltStable.SetPortraitFacing(15)
        eq("the slider follows the command while Options is open", shownValue, 15)
        slider.SetValue = realSet
        AltStablePortraits = savedP
    end
end

------------------------------------------------------------
-- Compact sidebar and maximize (#150)
------------------------------------------------------------

do
    local T = AltStable._test
    local f = T.frame
    if not AltStableSheet:IsShown() then AltStable.ShowSheet() end
    -- The opening fade owns the scale for its length; measure at the real one.
    AltStable.FinishOpenAnimation()
    local sidebar = f.sidebar
    check("the sidebar is reachable from the window", sidebar ~= nil)

    -- A plugin tab that counts its re-layouts.
    local resized, activated = 0, 0
    AltStable.RegisterPlugin({
        id = "test150", label = "Test 150", _isPlugin = true,
        OnActivate = function() activated = activated + 1 end,
        OnResize = function() resized = resized + 1 end,
    })
    local pbtn, sheetBtn
    for _, b in ipairs(T.sidebarBtns) do
        if b.sectionId == "test150" then pbtn = b end
        if not sheetBtn and b.sectionId ~= "options" and b.sectionId ~= "test150" then sheetBtn = b end
    end
    check("the test plugin got a sidebar button", pbtn ~= nil)

    -- Instant first: the animation has its own block at the end.
    local savedAnim = AltStableConfig.enableOpenAnimation
    AltStableConfig.enableOpenAnimation = false

    -- The grid's horizontal scrollbar stays hidden under a plugin tab, even
    -- when a refresh finds the grid too wide (#373: it showed over Legacy's
    -- panel, which stops above the footer, as Roster's does).
    do
        local body = f.bodyScroll
        local realW = body.GetWidth
        body.GetWidth = function() return 10 end      -- every grid is too wide now
        sheetBtn:GetScript("OnClick")(sheetBtn)
        AltStable.RefreshSheet()
        check("a grid too wide shows its scrollbar on a sheet tab", f.hScrollBar:IsShown())
        pbtn:GetScript("OnClick")(pbtn)
        AltStable.RefreshSheet()
        check("  but not under a plugin tab, refresh or not", not f.hScrollBar:IsShown())
        -- The Columns button (#523) is the sheet's: a plugin has no columns.
        check("a plugin tab hides the Columns button", not T.colBtn:IsShown())
        sheetBtn:GetScript("OnClick")(sheetBtn)
        check("  a sheet tab shows it again", T.colBtn:IsShown())
        pbtn:GetScript("OnClick")(pbtn)
        sheetBtn:GetScript("OnClick")(sheetBtn)
        AltStable.RefreshSheet()
        check("  and it is back on the sheet tab", f.hScrollBar:IsShown())
        body.GetWidth = realW
        AltStable.RefreshSheet()
    end

    -- A display change that resizes the window re-lays the open plugin tab out
    -- (Codex, #191): it places its contents from the panel's size, and the
    -- refit alone re-laid out only a maximized window.
    do
        pbtn:GetScript("OnClick")(pbtn)
        AltStable.RequestPluginSize(1040)
        local watch = AltStable._test.displayWatch
        local savedW = UIParent:GetWidth()
        UIParent:SetWidth(1365)
        watch:GetScript("OnEvent")(watch, "DISPLAY_SIZE_CHANGED")
        local wide = f:GetWidth()
        resized = 0
        -- 700 wide: UIParent's effective scale is not 1 here, so the screen in
        -- the window's own units is 700 x that, still too narrow for 1271.
        UIParent:SetWidth(700)
        watch:GetScript("OnEvent")(watch, "DISPLAY_SIZE_CHANGED")
        check("a smaller display narrows the window", f:GetWidth() < wide, f:GetWidth() .. " vs " .. wide)
        eq("  and re-lays the open plugin tab out", resized, 1)
        UIParent:SetWidth(1365)
        watch:GetScript("OnEvent")(watch, "UI_SCALE_CHANGED")
        eq("back to the larger one: the preferred size again", f:GetWidth(), wide)
        eq("  laid out once more", resized, 2)
        watch:GetScript("OnEvent")(watch, "UI_SCALE_CHANGED")
        eq("an event that changes nothing re-lays nothing out", resized, 2)
        -- A tab's own height (#657: the Armory's compact cards), the shared
        -- one when it gives none.
        AltStable.RequestPluginSize(1040, 480)
        eq("a tab's own height", f:GetHeight(), 480)
        AltStable.RequestPluginSize(1040)
        eq("  none given: the shared one", f:GetHeight(), AltStable.PLUGIN_WINDOW_H)
        UIParent:SetWidth(savedW)
        watch:GetScript("OnEvent")(watch, "DISPLAY_SIZE_CHANGED")
        sheetBtn:GetScript("OnClick")(sheetBtn)
        resized, activated = 0, 0
    end

    -- Starts full, from the default.
    AltStableConfig.sidebarCompact = false
    -- Full is as wide as the widest name (#528): the icon's 52px, the name, 16px;
    -- here the stubs' 40px names, so the 150 floor.
    local FULL = AltStable.LAYOUT.SIDEBAR_FULL_W
    eq("the sidebar starts full width, sized to its names", AltStable.LAYOUT.SIDEBAR_WIDTH, 150)
    eq("  which is the full width", FULL, 150)
    do
        local lbl = T.sidebarBtns[1].lbl
        lbl._GetStringWidth = 120
        sidebar.Layout()
        eq("  a longer name widens it: 52 + 120 + 16", AltStable.LAYOUT.SIDEBAR_WIDTH, 188)
        eq("  the frame too", sidebar:GetWidth(), 187)
        lbl._GetStringWidth = 400
        sidebar.Layout()
        eq("  never past 230", AltStable.LAYOUT.SIDEBAR_WIDTH, 230)
        lbl._GetStringWidth = nil
        sidebar.Layout()
        eq("  and back", AltStable.LAYOUT.SIDEBAR_WIDTH, FULL)
    end
    -- Set at build from the saved setting, not only on a click.
    -- The toggle is the title bar's (#523), beside Maximize: its glyph's pane
    -- filled while the sidebar is full.
    check("  with the title bar's toggle showing the pane", T.navPane:IsShown())
    -- Nothing is pinned under the buttons now: the floor is the buttons and 8px.
    -- The buttons and 8px, then Options at the foot (#528): its separator's
    -- gap, the button and its inset.
    -- At its tightest (#633): every tab and Options 32 apart, the 8px insets,
    -- Options' separator gap and its inset.
    eq("  the sidebar needs every tab and Options at 32, its insets and Options' gap",
       AltStable.GetSidebarRequiredHeight(), 8 + (#sidebar.order + 1) * 32 + 12 + 4 + 8)
    -- The order of the owner's mock-up (#528), whatever order the tabs came in,
    -- and Options apart at the foot.
    do
        local want = { "summary", "roster", "gear", "skills", "professions", "warband", "rep",
                       "instances", "loremaster", "legacy" }
        local ys = {}
        for _, b in ipairs(T.sidebarBtns) do
            local p, _, _, _, y = b:GetPoint(1)
            ys[b.sectionId] = { p = p, y = y, b = b }
        end
        local got, prevY, ordered = {}, 1, true
        for _, id in ipairs(want) do
            local e = ys[id]
            if e then
                got[#got + 1] = id
                if not (e.p == "TOPLEFT" and e.y < prevY) then ordered = false end
                prevY = e.y
            end
        end
        check("  the tabs in the mock-up's order", ordered and #got >= 4, table.concat(got, ","))
        eq("  Account Summary first", ys.summary and ys.summary.y, -8)
        local o = ys.options
        local op, orel, orp, _, oy = o.b:GetPoint(1)
        check("  Options pinned to the foot", op == "BOTTOMLEFT" and orel == sidebar and orp == "BOTTOMLEFT" and oy == 4)
        local sp, srel, srp, _, sy = sidebar.optSep:GetPoint(1)
        check("  under a separator", sp == "BOTTOMLEFT" and srel == o.b and srp == "TOPLEFT" and sy == 6)
        local labels = {}
        for _, b in ipairs(T.sidebarBtns) do labels[b.sectionId] = b.lbl:GetText() end
        eq("  Skills is Skills, its views in the strip (#543)", labels.skills, "Skills")
        eq("  the Cooldowns view has no button of its own", labels.cooldowns, nil)
    end
    -- Plugins arriving late, in another order, still take their places.
    do
        AltStable.RegisterPlugin({ id = "legacy", label = "Legacy Challenges", _isPlugin = true, OnActivate = function() end })
        AltStable.RegisterPlugin({ id = "roster", label = "Armory", _isPlugin = true, OnActivate = function() end })
        local y = {}
        for _, b in ipairs(T.sidebarBtns) do y[b.sectionId] = select(5, b:GetPoint(1)) end
        local st = AltStable.SidebarStep(f:GetHeight() - 30, #sidebar.order + 1)
        eq("  a late Armory goes second", y.roster, -8 - st)
        check("  Gear Progression moves down for it", y.gear == -8 - 2 * st, tostring(y.gear))
        check("  a late Legacy Challenges goes after Reputations", y.legacy < y.rep, tostring(y.legacy))
        check("  and a tab not in the order after every listed one", y.test150 < y.legacy, tostring(y.test150))
        eq("  Options stays at the foot", (select(3, T.sidebarBtns[1]:GetParent().optBtn:GetPoint(1))), "BOTTOMLEFT")
        -- The window open and too short for one more tab: it grows to the
        -- sidebar's floor, so the new tab doesn't sit over Options (Codex
        -- review of #529). On a plugin tab, and on a sheet tab.
        pbtn:GetScript("OnClick")(pbtn)
        f:SetHeight(200)
        AltStable.RegisterPlugin({ id = "late529a", label = "Late A", _isPlugin = true, OnActivate = function() end })
        check("  a late tab on a plugin tab: the window grows to the sidebar's floor",
              f:GetHeight() >= 30 + AltStable.GetSidebarRequiredHeight(), tostring(f:GetHeight()))
        sheetBtn:GetScript("OnClick")(sheetBtn)
        f:SetHeight(200)
        AltStable.RegisterPlugin({ id = "late529b", label = "Late B", _isPlugin = true, OnActivate = function() end })
        check("  and on a sheet tab", f:GetHeight() >= 30 + AltStable.GetSidebarRequiredHeight(), tostring(f:GetHeight()))
        -- The tabs and Options at any height (#633): 53 apart with room, closer
        -- as the window shortens, 32 at the floor, and below it - a screen too
        -- short for the floor, maximized or not (Codex review of #529) - down to
        -- 26. The last tab never reaches Options' separator, and every icon
        -- follows the step, centred on one column.
        do
            local savedH = f:GetHeight()
            local order, o = sidebar.order, sidebar.optBtn
            local units = #order + 1
            local function At(h)
                f:SetHeight(h)
                f:GetScript("OnSizeChanged")(f)
                local last = order[#order]
                local _, _, _, _, ly = last:GetPoint(1)
                local _, _, _, _, y2 = order[2]:GetPoint(1)
                return { step = -8 - y2, lastBottom = -ly + last:GetHeight(),
                         sepTop = (h - 30 - 1) - 4 - o:GetHeight() - 6 - 1 }
            end
            local floorH = 30 + AltStable.GetSidebarRequiredHeight()
            eq("  the floor: 62 and 32 a unit", floorH, 62 + units * 32)
            local r = At(floorH)
            eq("  at the floor: 32 apart", r.step, 32)
            check("  the last tab clear of Options' separator", r.lastBottom <= r.sepTop, r.lastBottom .. " vs " .. r.sepTop)
            eq("  each as tall as its step, less 1", order[1]:GetHeight(), 31)
            eq("  Options too", o:GetHeight(), 31)
            eq("  the icons at 24", order[1].icon:GetWidth(), 24)
            eq("  centred on the full icon's column", select(4, order[1].icon:GetPoint(1)), 16)
            r = At(62 + units * 45)
            eq("  between (Codex on #633): 45 apart", r.step, 45)
            check("  the last tab clear of Options", r.lastBottom <= r.sepTop, r.lastBottom .. " vs " .. r.sepTop)
            eq("  Options takes the step", o:GetHeight(), 44)
            r = At(62 + units * 45 + units - 1)
            eq("  one pixel short of the next step: still 45", r.step, 45)
            r = At(floorH - 40)
            check("  short of the floor: closer than 32", r.step < 32 and r.step >= 26, tostring(r.step))
            check("  the last tab still clear of Options", r.lastBottom <= r.sepTop, r.lastBottom .. " vs " .. r.sepTop)
            r = At(200)
            eq("  never closer than 26, however short", r.step, 26)
            r = At(floorH + units * 30)
            eq("  a tall window: 53 apart again", r.step, 53)
            eq("  and 52 tall", order[1]:GetHeight(), 52)
            eq("  Options too", o:GetHeight(), 52)
            eq("  the icons back at 36", order[1].icon:GetWidth(), 36)
            eq("  at x 10, as before", select(4, order[1].icon:GetPoint(1)), 10)
            eq("  the floor counts 32 whatever the height", 30 + AltStable.GetSidebarRequiredHeight(), floorH)
            f:SetHeight(savedH)
            f:GetScript("OnSizeChanged")(f)
        end
        -- A tab arriving while the window is closed, reopened on a plugin tab:
        -- the floor applies on opening (Codex review of #529).
        pbtn:GetScript("OnClick")(pbtn)
        f:SetHeight(200)
        -- Opening applies the saved scale, which the blocks after this one
        -- don't expect: kept as it was.
        local scale = f:GetScale()
        f:Hide()
        AltStable.RegisterPlugin({ id = "late529c", label = "Late C", _isPlugin = true, OnActivate = function() end })
        eq("  closed, the window is left alone", f:GetHeight(), 200)
        f:Show()
        f:SetScale(scale)
        check("  reopened on a plugin tab, it grows to the floor", f:GetHeight() >= 30 + AltStable.GetSidebarRequiredHeight(),
              tostring(f:GetHeight()))
        sheetBtn:GetScript("OnClick")(sheetBtn)
    end
    -- The title (#523, the owner's mock-up): "AltStable" over the sidebar, a
    -- bar in the accent on its edge, then the tab's name, which stops short of
    -- the buttons. A sheet tab is never narrower than all of it (Codex review
    -- of #524).
    do
        local tt, sep, st = T.titleText, T.titleSep, T.sectionText
        sheetBtn:GetScript("OnClick")(sheetBtn)
        local p1, r1, rp1 = tt:GetPoint(1)
        check("  the sidebar full: AltStable centred over it", p1 == "CENTER" and r1 == sidebar and rp1 == "TOP",
              tostring(p1) .. " " .. tostring(rp1))
        local p2, r2, rp2 = sep:GetPoint(1)
        check("  the bar on the sidebar's edge", p2 == "CENTER" and r2 == sidebar and rp2 == "TOPRIGHT")
        local ar, ag, ab = AltStable.GetAccentRGB()
        local c = sep._colorTexture or {}
        check("  in the accent", c[1] == ar and c[2] == ag and c[3] == ab)
        local p3, r3 = st:GetPoint(1)
        check("  the tab's name after it", p3 == "LEFT" and r3 == sep)
        eq("  saying which tab", st:GetText(), sheetBtn.lbl:GetText())
        local _, rr = st:GetPoint(2)
        check("  and stopping short of Filter (#513)", rr == T.filterBtn)
        check("  cut short, never wrapped", st._wordWrap == false)
        check("  each word on its own dark patch under glass (#702)",
              not AltStable.SkinIsGlass() or (tt._scrim and st._scrim and st._scrim.mid:IsShown()))
        st._GetStringWidth = 77
        pbtn:GetScript("OnClick")(pbtn)
        check("    sized again for the next tab's", not AltStable.SkinIsGlass() or st._scrim.mid:GetWidth() == 77)
        st._GetStringWidth = nil
        eq("  a plugin tab: its name", st:GetText(), "Test 150")
        _, rr = st:GetPoint(2)
        check("  stopping short of the search button, Columns hidden (#503)", rr == T.searchBtn)
        sheetBtn:GetScript("OnClick")(sheetBtn)
        local need = AltStable.GetTitleBarRequiredWidth()
        eq("  the title bar's floor: the sidebar, the name and every button, Columns and Filter included", need,
           AltStable.LAYOUT.SIDEBAR_FULL_W + 14 + st:GetStringWidth() + 10 + 6 + 18 + 6 + 18 + 6 + 18 + 14 + 18 + 6 + 18 + 6 + T.colBtn:GetWidth()
           + 6 + T.filterBtn:GetWidth())
        -- A name wider than the columns: the window grows to the floor.
        -- Within the display: 1365 units less the margin, at any scale the
        -- sheet really has (#593; 1200 only fitted a lifted sheet undersized).
        st._GetStringWidth = 860
        need = AltStable.GetTitleBarRequiredWidth()
        check("  (wider than the window was)", need > f:GetWidth(), need .. " vs " .. f:GetWidth())
        AltStable.RefreshSheet()
        check("  a sheet tab's window is at least that wide", f:GetWidth() >= need,
              tostring(f:GetWidth()) .. " vs " .. tostring(need))
        st._GetStringWidth = nil
        AltStable.RefreshSheet()
    end
    -- The bar between the sheet's buttons and the window's.
    local sp, srel, srp, sx = T.ctlSep:GetPoint(1)
    check("  a bar between the capture button and the toggle", sp == "CENTER" and srel == T.navBtn
          and srp == "LEFT" and sx == -7)
    -- The chevron on Columns: a "v" closed, a "^" open.
    local a, b, c = T.ChevronPoints(false)
    check("  the Columns chevron points down while closed", b[2] < a[2] and b[2] < c[2] and a[1] < b[1] and b[1] < c[1])
    a, b, c = T.ChevronPoints(true)
    check("  and up while open", b[2] > a[2] and b[2] > c[2])
    local _, navRel = T.navBtn:GetPoint(1)
    check("  the toggle beside Maximize", navRel == T.maxBtn)
    local _, capRel = T.refBtn:GetPoint(1)
    check("  the capture button left of the toggle", capRel == T.navBtn)
    local _, colRel = T.colBtn:GetPoint(1)
    local _, findRel = T.searchBtn:GetPoint(1)
    check("  the search button left of the capture button (#503)", findRel == T.refBtn)
    check("  and Columns left of the search button", colRel == T.searchBtn)
    T.searchBtn:GetScript("OnEnter")(T.searchBtn)
    eq("  the search button says what it does", GameTooltip:IsOwned(T.searchBtn) and GameTooltip._text, "Find an item")
    T.searchBtn:GetScript("OnLeave")(T.searchBtn)
    local opened
    local realShow = AltStable.ShowSearch
    AltStable.ShowSearch = function(q) opened = { q = q } end
    T.searchBtn:GetScript("OnClick")(T.searchBtn)
    check("  and opens the search, with no query", opened ~= nil and opened.q == nil)
    AltStable.ShowSearch = realShow
    T.navBtn:GetScript("OnEnter")(T.navBtn)
    eq("  its tooltip offers to collapse", GameTooltip:IsOwned(T.navBtn) and GameTooltip._text, "Collapse sidebar")
    T.navBtn:GetScript("OnLeave")(T.navBtn)

    -- What sits beside the sidebar is anchored to its edge, not the window.
    local probe = CreateFrame("Frame", nil, f)
    check("a panel can anchor beside the sidebar", AltStable.AnchorBesideSidebar(probe, f))
    local pt, rel, relPt, x, y = probe:GetPoint(1)
    check("  to the sidebar's top-right, 1px past it",
          pt == "TOPLEFT" and rel == sidebar and relPt == "TOPRIGHT" and x == 1 and y == 0,
          table.concat({ tostring(pt), tostring(relPt), tostring(x), tostring(y) }, " "))
    local optPt, optRel = T.optionsPanel:GetPoint(1)
    check("the Options panel follows the sidebar", optRel == sidebar, tostring(optPt))
    local _, totRel = f.totalsBar:GetPoint(1)
    check("so does the totals bar", totRel == sidebar)
    -- The footer's content is one child (#373): a plugin hides it and shows its
    -- own, and the hidden-characters button must go with the labels, or it
    -- would take clicks under the plugin's footer.
    local core = f.totalsBar.core
    check("the totals bar's content hangs off one child", core ~= nil and core:GetParent() == f.totalsBar)
    -- Its top line is the bar's: a tab that hides the bar hides it too (#723).
    check("the totals bar's top line is its own", f.totalsBar.line and f.totalsBar.line:GetParent() == f.totalsBar)
    if f.totalsBar.line then
        local was = f.totalsBar:IsShown()
        f.totalsBar:Hide()
        check("  hidden with it", not f.totalsBar.line:IsVisible())
        if was then f.totalsBar:Show() end
    end
    if core then
        check("  the labels are on it", f.totalsBar.left:GetParent() == core
            and f.totalsBar.mid:GetParent() == core and f.totalsBar.right:GetParent() == core)
        check("  and so is the hidden-characters button", f.totalsBar.hiddenBtn:GetParent() == core)
    end
    local _, fhRel, _, _, fhY = f.frozenHeader:GetPoint(1)
    check("and the Name column header, at the same height as before",
          fhRel == sidebar and fhY == -4, tostring(fhY))

    -- Collapse, from a sheet tab: the labels go, the window narrows by the
    -- width given back, and the setting is saved.
    sheetBtn:GetScript("OnClick")(sheetBtn)
    local fullW = f:GetWidth()
    T.navBtn:GetScript("OnClick")(T.navBtn)
    eq("the toggle collapses the sidebar", AltStableConfig.sidebarCompact, true)
    -- Compact, the title runs from the left: AltStable, the bar, the tab's name.
    local cp1, cr1, crp1 = T.titleText:GetPoint(1)
    check("  the title moves to the left edge", cp1 == "LEFT" and cr1 == T.titleBar and crp1 == "LEFT")
    local cp2, cr2 = T.titleSep:GetPoint(1)
    check("  with the bar right after it", cp2 == "LEFT" and cr2 == T.titleText)
    eq("  to icons only", AltStable.LAYOUT.SIDEBAR_WIDTH, 56)
    eq("  the frame itself", sidebar:GetWidth(), 55)
    check("  with every label hidden", (function()
        for _, b in ipairs(T.sidebarBtns) do if b.lbl:IsShown() then return false end end
        return true end)())
    eq("a sheet tab's window narrows by what the sidebar gave back", f:GetWidth(), fullW - (FULL - 56))
    -- The grid hangs off the sidebar's edge, so it slides while the sidebar animates.
    local _, bodyRel = f.bodyScroll:GetPoint(1)
    check("the grid is anchored to the sidebar's edge", bodyRel == sidebar)
    local _, hdrRel = f.headerScroll:GetPoint(1)
    check("  and so are its column headers", hdrRel == sidebar)
    check("a compact sidebar's toggle shows an empty pane", not T.navPane:IsShown())
    T.navBtn:GetScript("OnEnter")(T.navBtn)
    eq("  its tooltip offers to expand", GameTooltip._text, "Expand sidebar")
    T.navBtn:GetScript("OnLeave")(T.navBtn)

    -- Compact, each label is its button's tooltip.
    sheetBtn:GetScript("OnEnter")(sheetBtn)
    check("a compact button's label shows as its tooltip", GameTooltip:IsOwned(sheetBtn))
    -- Level with the button, not above it: ANCHOR_RIGHT rose into the title
    -- bar from the top rows (#534).
    do
        local p, rel, rp, x, y = GameTooltip:GetPoint(1)
        eq("  its tooltip's anchor", GameTooltip._ownerAnchor, "ANCHOR_NONE")
        eq("  its tooltip sits level, to the right",
           table.concat({ tostring(p), tostring(rel == sheetBtn), tostring(rp), tostring(x), tostring(y) }, " "),
           "LEFT true RIGHT 6 0")
        eq("  with one point", GameTooltip:GetNumPoints(), 1)
    end
    sheetBtn:GetScript("OnLeave")(sheetBtn)
    check("  and goes with the mouse", not GameTooltip:IsOwned(sheetBtn))

    -- A plugin arriving late joins a compact sidebar compact.
    AltStable.RegisterPlugin({ id = "test150late", label = "Late", _isPlugin = true,
                               OnActivate = function() end })
    local late = T.sidebarBtns[#T.sidebarBtns]
    check("a late plugin's label is hidden in a compact sidebar", not late.lbl:IsShown())
    -- A longer name arriving while compact sizes the full width for later,
    -- and leaves the compact sidebar as it is (#528).
    late.lbl._GetStringWidth = 120
    sidebar.Layout()
    eq("  a longer name while compact: still icons only", AltStable.LAYOUT.SIDEBAR_WIDTH, 56)
    eq("  the full width noted for later", AltStable.LAYOUT.SIDEBAR_FULL_W, 188)
    late.lbl._GetStringWidth = nil
    sidebar.Layout()

    -- On a plugin tab the window keeps its size and the plugin re-lays out.
    pbtn:GetScript("OnClick")(pbtn)
    local plugW = f:GetWidth()
    resized = 0
    AltStable.SetSidebarCompact(false)
    eq("expanding re-lays out the plugin tab", resized, 1)
    eq("  in a window that kept its size", f:GetWidth(), plugW)
    check("  with the labels back", pbtn.lbl:IsShown())
    AltStable.SetSidebarCompact(false)
    eq("setting what is already set does nothing", resized, 1)
    sheetBtn:GetScript("OnEnter")(sheetBtn)
    check("a full sidebar shows no tooltip - the label is right there",
          not GameTooltip:IsOwned(sheetBtn))
    sheetBtn:GetScript("OnLeave")(sheetBtn)

    -- MAXIMIZE. The whole display less the margin, centred.
    local limW = (UIParent:GetWidth() * UIParent:GetEffectiveScale()) / f:GetEffectiveScale() - T.SCREEN_MARGIN
    local limH = (UIParent:GetHeight() * UIParent:GetEffectiveScale()) / f:GetEffectiveScale() - T.SCREEN_MARGIN
    sheetBtn:GetScript("OnClick")(sheetBtn)
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 50, -60)
    local beforeW, beforeH = f:GetWidth(), f:GetHeight()
    local glyphMax, glyphRestore = T.MaxGlyphs()
    check("the button shows maximize", glyphMax[1]:IsShown() and not glyphRestore[1]:IsShown())
    T.maxBtn:GetScript("OnClick")(T.maxBtn)
    check("the button maximizes", AltStable.IsWindowMaximized())
    eq("  to the display's width", f:GetWidth(), limW)
    eq("  and height", f:GetHeight(), limH)
    local mp, mrel, mrp, mx, my = f:GetPoint(1)
    check("  centred", mp == "CENTER" and mrp == "CENTER" and mx == 0 and my == 0)
    check("  and the button now shows restore", glyphRestore[1]:IsShown() and not glyphMax[1]:IsShown())

    -- Sticky: switching tabs keeps it maximized, sheet or plugin.
    pbtn:GetScript("OnClick")(pbtn)
    eq("a plugin tab stays maximized", f:GetWidth(), limW)
    T.ResizeFrame(820, 760)                      -- what Options asks for
    eq("  a fixed request does not un-maximize it", f:GetHeight(), limH)
    AltStable.RequestWindowSize(600, 400)        -- what Raids asks for
    eq("  nor does a plugin sizing to its content", f:GetWidth(), limW)
    sheetBtn:GetScript("OnClick")(sheetBtn)
    eq("a sheet tab stays maximized", f:GetHeight(), limH)
    -- Collapsing the sidebar while maximized keeps it maximized.
    AltStable.SetSidebarCompact(true)
    eq("  through a collapse", f:GetWidth(), limW)
    AltStable.SetSidebarCompact(false)

    -- Not draggable while maximized: the position Restore goes back to is the
    -- one it had, and a drag would save the centred one over it.
    local moved = false
    local realMove = f.StartMoving
    f.StartMoving = function() moved = true end
    local savedPos = AltStableConfig.windowPosition
    T.titleBar:GetScript("OnDragStart")(T.titleBar)
    T.titleBar:GetScript("OnDragStop")(T.titleBar)
    check("a maximized window does not drag", not moved)
    eq("  nor saves its centred position", AltStableConfig.windowPosition, savedPos)
    f.StartMoving = realMove

    -- RESTORE: the size the current tab wants, where it was.
    pbtn:GetScript("OnClick")(pbtn)
    AltStable.RequestWindowSize(600, 400)
    -- A floor asked for while maximized goes on the REQUEST, or Restore would
    -- restore to full screen.
    AltStable.EnsureWindowMinSize(700, 450)
    eq("a floor while maximized leaves it maximized", f:GetWidth(), limW)
    resized = 0
    T.maxBtn:GetScript("OnClick")(T.maxBtn)
    check("the button restores", not AltStable.IsWindowMaximized())
    eq("  re-laying out the plugin tab", resized, 1)
    local rp, rrel, rrp, rx, ry = f:GetPoint(1)
    check("  back where it was", rp == "TOPLEFT" and rx == 50 and ry == -60,
          tostring(rp) .. " " .. tostring(rx) .. " " .. tostring(ry))
    check("  at the size last asked for, raised to the floor, not the screen's",
          f:GetWidth() == 700 and f:GetHeight() == 450, f:GetWidth() .. "x" .. f:GetHeight())
    sheetBtn:GetScript("OnClick")(sheetBtn)
    eq("a sheet tab is back to its own width", f:GetWidth(), beforeW)
    eq("  and height", f:GetHeight(), beforeH)
    AltStable.SetWindowMaximized(false)
    check("restoring a restored window changes nothing", f:GetPoint(1) == "TOPLEFT")

    -- Scale while maximized re-maximizes in the new units.
    AltStable.SetWindowMaximized(true)
    AltStable.SetScale(1.25)
    local limW2 = (UIParent:GetWidth() * UIParent:GetEffectiveScale()) / f:GetEffectiveScale() - T.SCREEN_MARGIN
    eq("scaling a maximized window keeps it filling the display", f:GetWidth(), limW2)
    AltStable.SetScale(1.0)
    AltStable.SetWindowMaximized(false)

    -- ...and re-lays the tab out in its new size (#157 review): a plugin tab.
    pbtn:GetScript("OnClick")(pbtn)
    AltStable.SetWindowMaximized(true)
    resized = 0
    AltStable.SetScale(1.25)
    eq("a scale change while maximized re-lays out the tab", resized, 1)
    AltStable.SetScale(1.0)
    AltStable.SetWindowMaximized(false)
    resized = 0
    AltStable.SetScale(1.25)
    eq("  but not when the window is not maximized", resized, 0)
    AltStable.SetScale(1.0)

    -- The maximized position is never saved, and a reset while maximized is
    -- where Restore goes (#157 review).
    AltStableConfig.rememberWindowPosition = true
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 50, -60)
    AltStable.SetConfigValue("windowPosition", { point = "TOPLEFT", relativePoint = "TOPLEFT", x = 50, y = -60 })
    AltStable.SetWindowMaximized(true)
    T.titleBar:GetScript("OnDragStop")(T.titleBar)
    eq("a maximized window does not save its centred position", AltStableConfig.windowPosition.x, 50)
    AltStable.ResetWindowPosition()
    eq("  a reset while maximized clears the saved one", AltStableConfig.windowPosition, nil)
    eq("  and leaves the window maximized and centred", (f:GetPoint(1)), "CENTER")
    AltStable.SetWindowMaximized(false)
    eq("  so Restore goes to the reset position, centred", (f:GetPoint(1)), "CENTER")
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 50, -60)

    -- Measured at the scale the window settles at, not the open fade's 96%:
    -- reopening a maximized window used to come out 4% larger than the screen.
    AltStable.SetWindowMaximized(true)
    local settledW = f:GetWidth()
    AltStableConfig.enableOpenAnimation = true
    AltStable._PlayOpenAnimation(f)
    AltStable.RefitWindow()
    eq("a maximized window refitted during the open fade keeps the settled size", f:GetWidth(), settledW)
    AltStable.FinishOpenAnimation()
    -- AltStable's scale changed DURING the fade (Options, a synced setting):
    -- refitted against the new scale, not the one the fade started for, so
    -- the settled window is the screen's at 1.25 (#593, Codex on #594).
    AltStable.SetScale(1.25)
    local settled125 = f:GetWidth()
    AltStable.SetScale(1.0)
    check("  (1.25 fits fewer units)", settled125 < settledW, settled125 .. " vs " .. settledW)
    AltStable._PlayOpenAnimation(f)
    AltStable.SetScale(1.25)
    AltStable.FinishOpenAnimation()
    eq("scale changed mid-fade, maximized: the screen's size at the new scale", f:GetWidth(), settled125)
    AltStable.SetScale(1.0)
    AltStableConfig.enableOpenAnimation = false
    AltStable.SetWindowMaximized(false)

    -- A plugin that sizes the window in its re-layout: that size is the one
    -- the window ends at, animated or not, and laid out before the trip.
    local sizer = { asked = nil }
    local sizerPlugin = {
        id = "test150sizer", label = "Sizer", _isPlugin = true, sizesWindow = true,
        OnActivate = function() end,
        OnResize = function()
            sizer.calls = (sizer.calls or 0) + 1
            AltStable.RequestWindowSize(sizer.w, 500)
        end,
    }
    AltStable.RegisterPlugin(sizerPlugin)
    local sizerBtn = T.sidebarBtns[#T.sidebarBtns]
    sizerBtn:GetScript("OnClick")(sizerBtn)
    sizer.w = 640
    AltStable.SetSidebarCompact(true)
    sizer.calls = 0
    AltStableConfig.enableOpenAnimation = true
    AltStable.SetSidebarCompact(false)          -- its space shrinks: the plugin asks for more
    local r = T.WindowAnimRunner()
    eq("a self-sizing plugin is laid out before the trip", sizer.calls, 1)
    sizer.w = 820
    AltStable.SetSidebarCompact(true)           -- grows: laid out first all the same
    eq("  whichever way it goes", sizer.calls, 2)
    local fn = r:GetScript("OnUpdate"); if fn then fn(r, 0.3) end
    eq("  and the window ends at the size it asked for", f:GetWidth(), 820)
    -- A plugin that only HOLDS a floor (Warband) is laid out before a trip
    -- that shrinks its space, and the window ends at what that asked for.
    sizerPlugin.sizesWindow = nil
    sizer.w = 900
    AltStable.SetSidebarCompact(false)          -- shrinks its space: laid out first
    fn = r:GetScript("OnUpdate"); if fn then fn(r, 0.3) end
    eq("a floor asked for before a shrinking trip is where it ends", f:GetWidth(), 900)
    AltStableConfig.enableOpenAnimation = false
    AltStable.SetSidebarCompact(false)

    -- THE GRID FILLS A WIDER WINDOW: spare width is shared out across the
    -- columns, in proportion to their own widths. The stub's viewport does not
    -- follow anchors, so it is set to the width the window would give it.
    sheetBtn:GetScript("OnClick")(sheetBtn)
    local cols, hdrs, hdrDivs, rows = T.ColumnLayout()
    local own, ownSum = {}, 0
    for i, c in ipairs(cols) do own[i] = c.width; ownSum = ownSum + c.width end
    local natural = 10 + ownSum + 6 * #cols
    local body = f.bodyScroll
    local realBodyW = body.GetWidth
    body.GetWidth = function() return natural + 300 end
    AltStable.RefreshSheet()
    local widths = T.ColumnWidths()
    local spread = 0
    for i = 1, #cols do spread = spread + widths[i] - own[i] end
    eq("a wider window's spare width all goes to the columns", spread, 300)
    check("  shared in proportion: the widest column gains the most", (function()
        local wi, ni = 1, 1
        for i = 1, #cols do
            if own[i] > own[wi] then wi = i end
            if own[i] < own[ni] then ni = i end
        end
        return widths[wi] - own[wi] > widths[ni] - own[ni]
    end)())
    check("  never narrower than its own", (function()
        for i = 1, #cols do if widths[i] < own[i] then return false end end
        return true end)())
    -- The headers and the cells are where those widths put them.
    local x2 = 10 + widths[1] + 6
    local _, _, _, hx = hdrs[2]:GetPoint(1)
    eq("the second header starts after the first's spread width", hx, x2)
    eq("  and is as wide as its column now is", hdrs[2]:GetWidth(), widths[2])
    local _, _, _, dx = hdrDivs[1]:GetPoint(1)
    eq("  with the divider in the gap", dx, 10 + widths[1] + 3)
    check("there are rows to measure", rows[1] ~= nil)
    local _, _, _, cx = rows[1].cells[2]:GetPoint(1)
    eq("a row's second cell lines up with its header", cx, x2)
    eq("  as wide", rows[1].cells[2]:GetWidth(), widths[2])
    local _, _, _, rdx = rows[1].dividers[1]:GetPoint(1)
    eq("  and its divider with the header's", rdx, 10 + widths[1] + 3)
    local _, _, _, _, bodyC, hdrC = T.ColumnLayout()
    eq("the rows' surface spans the spread columns", bodyC:GetWidth(), natural + 300)
    eq("  as does the header's", hdrC:GetWidth(), natural + 300)
    -- A row already at these widths is left alone: a refresh with nothing
    -- changed re-places nothing.
    local placed = 0
    local cell = rows[1].cells[2]
    local realClear = cell.ClearAllPoints
    cell.ClearAllPoints = function(self) placed = placed + 1; return realClear(self) end
    AltStable.RefreshSheet()
    eq("an unchanged layout re-places no cell", placed, 0)
    cell.ClearAllPoints = realClear
    -- Whole pixels, the rounding shared a pixel at a time (#157 review).
    body.GetWidth = function() return natural + 300.5 end
    AltStable.RefreshSheet()
    widths = T.ColumnWidths()
    local total, whole, fair = 0, true, true
    for i = 1, #cols do
        local add = widths[i] - own[i]
        total = total + add
        if add ~= math.floor(add) then whole = false end
        local share = math.floor(300 * own[i] / ownSum)
        if add < share or add > share + 1 then fair = false end
    end
    eq("a fractional viewport spreads whole pixels only", total, 300)
    local _, _, _, _, bodyF = T.ColumnLayout()
    eq("  and the grid's width is whole too", bodyF:GetWidth(), natural + 300)
    -- A new row places its own cells, at the columns' own widths.
    local fresh = AltStable.CreateRow(CreateFrame("Frame"), 22, cols)
    local _, _, _, fx = fresh.cells[2]:GetPoint(1)
    eq("a new row places its own cells", fx, 10 + own[1] + 6)
    check("  each column a whole number", whole)
    check("  and no column more than a pixel over its share", fair)
    -- When the window fits the columns again, they go back to their own.
    body.GetWidth = function() return natural + 2 end
    AltStable.RefreshSheet()
    widths = T.ColumnWidths()
    check("a window that fits its columns lays them at their own widths", (function()
        for i = 1, #cols do if widths[i] ~= own[i] then return false end end
        return true end)())
    local _, _, _, cx2 = rows[1].cells[2]:GetPoint(1)
    eq("  cells too", cx2, 10 + own[1] + 6)
    -- And a grid that scrolls is never stretched.
    body.GetWidth = function() return natural - 100 end
    AltStable.RefreshSheet()
    eq("a scrolling grid keeps its own widths", T.ColumnWidths()[1], own[1])
    body.GetWidth = realBodyW
    AltStable.RefreshSheet()

    -- ANIMATED: the change lands at once (state, setting, layout), the
    -- window travels there, and settles exactly on the end state.
    AltStableConfig.enableOpenAnimation = true
    sheetBtn:GetScript("OnClick")(sheetBtn)
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 50, -60)
    local startW = f:GetWidth()
    AltStable.SetSidebarCompact(true)
    local runner = T.WindowAnimRunner()
    local tick = function(dt) local fn = runner:GetScript("OnUpdate"); if fn then fn(runner, dt) end end
    check("collapsing animates", runner and runner:GetScript("OnUpdate") ~= nil)
    eq("  the setting is saved at once", AltStableConfig.sidebarCompact, true)
    eq("  and the sidebar starts from where it was", sidebar:GetWidth(), FULL - 1)
    eq("  as does the window", f:GetWidth(), startW)
    check("  without clipping its children", not f:DoesClipChildren())
    tick(0.1)
    check("half way, the sidebar is between", sidebar:GetWidth() < 229 and sidebar:GetWidth() > 55,
          tostring(sidebar:GetWidth()))
    check("  and so is the window", f:GetWidth() < startW and f:GetWidth() > startW - 174,
          tostring(f:GetWidth()))
    check("  the labels fading", sheetBtn.lbl:IsShown() and sheetBtn.lbl:GetAlpha() < 1,
          tostring(sheetBtn.lbl:GetAlpha()))
    tick(0.2)
    check("then it stops", runner:GetScript("OnUpdate") == nil)
    eq("  on the compact sidebar", sidebar:GetWidth(), 55)
    eq("  in the narrowed window", f:GetWidth(), startW - (FULL - 56))
    check("  with the labels gone, at full alpha for next time",
          not sheetBtn.lbl:IsShown() and sheetBtn.lbl:GetAlpha() == 1)
    local ep, _, _, ex, ey = f:GetPoint(1)
    check("  anchored where it really is, not at the travelling anchor",
          ep == "TOPLEFT" and ex == 50 and ey == -60, tostring(ep))
    check("  and never clips its children: the client clips against a stale rect mid-resize", not f:DoesClipChildren())

    -- Clicked again half way: it goes back from where it is.
    AltStable.SetSidebarCompact(false)
    tick(0.05)
    AltStable.SetSidebarCompact(true)
    check("a reversal travels from mid-way", sidebar:GetWidth() > 55 and sidebar:GetWidth() < 229,
          tostring(sidebar:GetWidth()))
    tick(0.3)
    eq("  and lands on the latest choice", sidebar:GetWidth(), 55)
    eq("  in the window that choice wants", f:GetWidth(), startW - (FULL - 56))

    -- Maximize travels too, and lands maximized, centred.
    AltStable.SetWindowMaximized(true)
    check("maximizing animates", runner:GetScript("OnUpdate") ~= nil)
    check("  from the window's size", f:GetWidth() == startW - (FULL - 56))
    tick(0.3)
    eq("  to the display's", f:GetWidth(), limW)
    local cp = f:GetPoint(1)
    eq("  centred", cp, "CENTER")
    AltStable.SetWindowMaximized(false)
    tick(0.3)
    local bp, _, _, bx = f:GetPoint(1)
    check("and restoring lands back where it was", bp == "TOPLEFT" and bx == 50)

    -- A PLUGIN tab is laid out once, at the moment its layout fits inside
    -- the travelling window: at the end when its space grows, at the start
    -- when it shrinks. Nothing clips it in between.
    pbtn:GetScript("OnClick")(pbtn)
    resized = 0
    AltStable.SetWindowMaximized(true)
    eq("growing: the plugin keeps its old layout on the way", resized, 0)
    tick(0.1)
    eq("  still", resized, 0)
    tick(0.2)
    eq("  and lays out once it has arrived", resized, 1)
    resized = 0
    AltStable.SetWindowMaximized(false)
    eq("shrinking: the plugin lays out before the trip", resized, 1)
    tick(0.3)
    eq("  and not again at the end", resized, 1)
    -- Interrupted while growing: the deferred layout still happens, once.
    resized = 0
    AltStable.SetWindowMaximized(true)
    tick(0.05)
    AltStable.SetWindowMaximized(false)
    tick(0.3)
    eq("an interrupted grow still lays out, and the shrink once more", resized, 2)
    check("the window never clipped through any of it", not f:DoesClipChildren())
    sheetBtn:GetScript("OnClick")(sheetBtn)

    -- THE REPORTED CASE: restore, then switch tab inside the trip. The tab's
    -- own size must win - the trip used to settle on the size and anchors it
    -- measured before the switch, over the top of it.
    local sheetW = f:GetWidth()
    pbtn:GetScript("OnClick")(pbtn)
    AltStable.RequestWindowSize(640, 480)        -- a plugin's own size
    AltStable.SetWindowMaximized(true)
    tick(0.3)
    AltStable.SetWindowMaximized(false)
    tick(0.05)                                   -- mid-way back
    local midW = f:GetWidth()
    sheetBtn:GetScript("OnClick")(sheetBtn)      -- switch, mid-trip
    -- Since #159 a tab switch glides too: the old trip is settled and a new
    -- one starts from where the window IS, heading for the new tab's size.
    check("switching tab mid-trip travels on", runner:GetScript("OnUpdate") ~= nil)
    eq("  from where the window is", f:GetWidth(), midW)
    tick(0.3)
    eq("  and the new tab's size stands", f:GetWidth(), sheetW)
    local sp, _, _, sx = f:GetPoint(1)
    check("  where the window really is", sp == "TOPLEFT" and sx == 50, tostring(sp))
    -- And a tab sizing itself mid-trip ends it the same way.
    pbtn:GetScript("OnClick")(pbtn)
    AltStable.SetSidebarCompact(false)
    tick(0.05)
    AltStable.RequestWindowSize(700, 500)
    check("a tab sizing itself ends the trip", runner:GetScript("OnUpdate") == nil)
    tick(0.3)
    eq("  and its size stands", f:GetWidth(), 700)
    -- Switching TO a plugin tab mid-trip ends it too.
    AltStable.SetSidebarCompact(true)
    tick(0.05)
    local compactW = f:GetWidth()
    pbtn:GetScript("OnClick")(pbtn)
    check("switching to a plugin tab mid-trip travels on from where it is",
          runner:GetScript("OnUpdate") ~= nil and f:GetWidth() == compactW)
    tick(0.3)
    -- And data arriving mid-trip on a sheet tab: its re-sizing ends it.
    sheetBtn:GetScript("OnClick")(sheetBtn)
    AltStable.SetSidebarCompact(false)
    tick(0.05)
    AltStable.RefreshSheet()
    check("a refresh mid-trip ends it", runner:GetScript("OnUpdate") == nil)
    AltStable.SetSidebarCompact(true)
    tick(0.3)
    -- Starts where it was, not already at the end.
    local beforeTrip = f:GetWidth()
    AltStable.SetWindowMaximized(true)
    eq("a trip starts from the window as it was", f:GetWidth(), beforeTrip)
    tick(0.3)
    AltStable.SetWindowMaximized(false)
    tick(0.3)

    -- Turned off mid-way: the next change settles the running one and is instant.
    AltStable.SetSidebarCompact(false)
    AltStableConfig.enableOpenAnimation = false
    AltStable.SetSidebarCompact(true)
    eq("with animation off, a change is instant", sidebar:GetWidth(), 55)
    check("  and nothing is left running", runner:GetScript("OnUpdate") == nil)

    AltStableConfig.enableOpenAnimation = savedAnim
    AltStable.SetSidebarCompact(false)
    AltStableConfig.sidebarCompact = false
end

------------------------------------------------------------
-- Options: the lists take only the room they use (#151)
------------------------------------------------------------

do
    local T = AltStable._test
    local flow = T.OptFlow
    local optPanel = T.optionsPanel
    check("the Options page records what sits below its lists", flow.items and #flow.items > 0)
    eq("six lists flow: the Glass UI card, the tooltip preview, peers, requests, hidden, old characters", #flow.lists, 6)

    local saved = { AltStableConfig.whitelist, AltStable.SyncAuthList,
                    AltStable.PendingSyncRequests, AltStable.HiddenCharacterList,
                    AltStable.StaleCharacters }
    local auth, hidden = {}, {}
    AltStable.SyncAuthList = function() return auth end
    AltStable.PendingSyncRequests = function() return {} end
    AltStable.HiddenCharacterList = function() return hidden end
    AltStable.StaleCharacters = function() return {} end

    -- Where an item is now, against where the layout put it.
    local function ShiftOf(it)
        local _, _, _, _, y = it.o:GetPoint(1)
        return (y or 0) - (it.points[1][5] or 0)
    end
    local function Expected(it)
        local s = 0
        for _, list in ipairs(it.below) do s = s + (list.reserved - list.used) * list.rowH end
        return s
    end
    -- Every recorded anchor: a TOP edge on the page itself moves by the gaps
    -- above it; any other edge, or an anchor to a sibling, stays exactly as
    -- laid out (the sibling moves, and it follows).
    local function AllWhereExpected()
        for _, it in ipairs(flow.items) do
            for i, p in ipairs(it.points) do
                local point, rel, _, _, y0 = p[1], p[2], p[3], p[4], p[5]
                local _, nowRel, _, _, y = it.o:GetPoint(i)
                local onPage = (rel == nil or rel == it.o:GetParent())
                local want = (y0 or 0) + ((onPage and point:find("^TOP")) and Expected(it) or 0)
                if (y or 0) ~= want then
                    return false, ("%s %s: %s vs %s"):format(point, tostring(onPage), tostring(y), tostring(want))
                end
                if not onPage and nowRel ~= rel then return false, "sibling anchor changed" end
            end
        end
        return true
    end

    -- Everything empty: each list keeps one row, for its "none" line.
    AltStableConfig.whitelist = {}
    optPanel:GetScript("OnShow")(optPanel)
    local wl, au, hd = flow.lists[3], flow.lists[4], flow.lists[5]
    eq("an empty peer list uses one row", wl.used, 1)
    eq("  and so do the answers", au.used, 1)
    eq("  and the hidden list", hd.used, 1)
    check("  each saying so", T.OptWlNone:IsShown() and T.OptAuthNone:IsShown())
    check("everything below moved up by the rows not used", AllWhereExpected())
    -- Below BOTH sync lists (the answers' overflow line): up by both gaps.
    local deepest
    for _, it in ipairs(flow.items) do
        if #it.below == 2 and it.below[1] == wl and it.points[1] and it.points[1][2] == it.o:GetParent() then
            deepest = it; break
        end
    end
    check("there is something below both sync lists", deepest ~= nil)
    if deepest then
        eq("  and it moved up by both gaps", ShiftOf(deepest), (4 + 5) * 18)
    end
    -- Each list is on its page, and moves only that page: the sync lists the
    -- Accounts & sync page, the hidden and old characters the Characters page.
    local child, chars = wl.page, hd.page
    eq("the sync lists share a page", au.page, child)
    check("  the character lists another", chars ~= child and flow.lists[6].page == chars)
    for _, it in ipairs(flow.items) do
        for _, l in ipairs(it.below) do
            if l.page ~= it.o:GetParent() then check("a list moves only its own page", false); break end
        end
    end
    local shown = flow.heights[child] - (4 + 5) * 18
    eq("  the sync page's height drops by the rows not used", child:GetHeight(), shown)
    -- The old-characters list is empty too: seven of its eight rows unused.
    eq("  and the Characters page's by its own", chars:GetHeight(), flow.heights[chars] - (5 + 7) * 18)

    -- Three peers: three rows, the note goes, and the rest moves back down.
    AltStableConfig.whitelist = { "A", "B", "C" }
    optPanel:GetScript("OnShow")(optPanel)
    eq("three peers use three rows", wl.used, 3)
    check("  the none line goes", not T.OptWlNone:IsShown())
    check("  and what is below sits where that leaves it", AllWhereExpected())
    eq("  the page grows back by two rows", child:GetHeight(), shown + 2 * 18)

    -- A TOP anchor to a SIBLING is left alone: the sibling moves, and it follows.
    -- (Nothing below the lists is built that way today; the rule is pinned so
    -- the first thing that is does not move twice.)
    local sib = CreateFrame("Frame", nil, child)
    local follower = CreateFrame("Frame", nil, child)
    follower:SetPoint("TOPLEFT", sib, "BOTTOMLEFT", 0, -4)
    flow.items[#flow.items + 1] = { o = follower, below = { wl }, points = { { follower:GetPoint(1) } } }
    flow.Apply()
    local _, fRel, _, _, fy = follower:GetPoint(1)
    check("a top anchor to a sibling is not moved by the flow", fRel == sib and fy == -4, tostring(fy))
    flow.items[#flow.items] = nil

    -- More than the list holds: no more than its reserve, and it says so.
    AltStableConfig.whitelist = { "A", "B", "C", "D", "E", "F", "G" }
    optPanel:GetScript("OnShow")(optPanel)
    eq("a full list uses its whole reserve, never more", wl.used, 5)
    check("  and says what it is not showing", (T.OptWlMore:GetText() or ""):find("+2 more") ~= nil,
          tostring(T.OptWlMore:GetText()))
    AltStableConfig.whitelist = { "A" }
    optPanel:GetScript("OnShow")(optPanel)
    eq("  and stops saying it when everything fits", T.OptWlMore:GetText(), "")

    -- `/alts whitelist` with Options open moves the page too (#158 review).
    AltStableConfig.whitelist = {}
    optPanel:GetScript("OnShow")(optPanel)
    optPanel:Show()
    AltStable.AddToWhitelist("Zed")
    eq("a peer added by command shows at once", wl.used, 1)
    check("  the none line goes", not T.OptWlNone:IsShown())
    AltStable.AddToWhitelist("Ann"); AltStable.AddToWhitelist("Bo")
    eq("  and the list grows with it", wl.used, 3)
    AltStable.RemoveFromWhitelist("Ann")
    eq("removing by command shrinks it", wl.used, 2)
    check("  with everything below where it should be", AllWhereExpected())

    -- Only what moves is re-anchored: a hidden-list change leaves what sits
    -- above that list alone.
    local above
    for _, it in ipairs(flow.items) do
        local underHidden = false
        for _, l in ipairs(it.below) do if l == hd then underHidden = true end end
        if not underHidden then above = it; break end
    end
    check("there is something between the sync lists and the hidden one", above ~= nil)
    if above then
        local moved = 0
        local realClear = above.o.ClearAllPoints
        above.o.ClearAllPoints = function(self) moved = moved + 1; return realClear(self) end
        hidden[1] = { guid = "h1", name = "Hid", class = "MAGE" }
        hidden[2] = { guid = "h2", name = "Den", class = "MAGE" }
        AltStable.RefreshOptionsHiddenList()
        eq("  the hidden list changing does not re-anchor it", moved, 0)
        eq("  while the hidden list did change", hd.used, 2)
        above.o.ClearAllPoints = realClear
        hidden[1], hidden[2] = nil, nil
        AltStable.RefreshOptionsHiddenList()
    end

    -- THE RULE the flow rests on: every anchor to the page is measured from
    -- its TOP edge. Its height moves; an anchor to its middle or bottom would
    -- move on its own (#158 review).
    local page = child
    local all = { page:GetChildren() }
    for _, r in ipairs({ page:GetRegions() }) do all[#all + 1] = r end
    local offenders = {}
    for _, o in ipairs(all) do
        for i = 1, (o:GetNumPoints() or 0) do
            local point, rel, relPoint = o:GetPoint(i)
            if rel == page and not tostring(relPoint):find("^TOP") then
                offenders[#offenders + 1] = point .. "->" .. tostring(relPoint)
            end
        end
    end
    eq("every anchor to the Options page is measured from its top", #offenders, 0)
    -- The auto-capture option says the Companion is needed, under it (#124).
    local hint = AltStable._test.optAutoPortraitHint
    check("the auto-portrait option says the Companion is needed",
          hint and (hint:GetText() or ""):find("Needs AltStable Companion", 1, true),
          hint and hint:GetText() or "no hint")
    -- The Companion's features unticked (#779): the box under it can't be
    -- chosen, and its text no longer names the app.
    do
        local box, auto = AltStable._test.optCompanion, AltStable._test.optAutoPortrait
        local function click(on) box:SetChecked(on); box:GetScript("OnClick")(box) end
        click(false)
        eq("unticking the Companion's features saves it", AltStableConfig.companionShown, false)
        check("  automatic portraits greyed", not auto:IsEnabled())
        check("  the text without the app", hint:GetText():find("5 minutes", 1, true)
              and not hint:GetText():find("Companion", 1, true), hint:GetText())
        click(true)
        check("  back on: both as before", auto:IsEnabled() and hint:GetText():find("Needs AltStable Companion", 1, true))
        AltStableConfig.companionShown = nil
    end
    if #offenders > 0 then print("    " .. table.concat(offenders, ", ")) end

    -- Answers arriving while Options is open move the page too.
    auth[1] = { name = "Friend", mode = AltStable.AUTH_AUTO }
    auth[2] = { name = "Other", mode = AltStable.AUTH_NEVER }
    AltStable.RefreshSyncAnswers()
    eq("answers arriving reflow the page", au.used, 2)
    check("  the none line goes", not T.OptAuthNone:IsShown())
    check("  and everything below follows", AllWhereExpected())

    -- The hidden list's note rides on its own rows, which move with the lists,
    -- and the flow leaves it to that rather than putting it back.
    hidden[1] = nil
    AltStable.RefreshOptionsHiddenList()
    local skipped = 0
    for o in pairs(flow.skip) do
      if o ~= T.OptTooltipFilter.preview then   -- it places itself, beside or below (#403)
        skipped = skipped + 1
        local _, rel = o:GetPoint(1)
        check("the hidden list's note is anchored to the list's own rows", rel ~= nil and rel ~= child)
        for _, it in ipairs(flow.items) do
            if it.o == o then check("  and the flow does not re-anchor it", false) end
        end
      end
    end
    eq("one note is left to its own anchoring", skipped, 1)
    eq("  and the tooltip preview places itself", flow.skip[T.OptTooltipFilter.preview], true)

    -- The accent footnote sits under the Accent row, above every list.
    local note = T.OptAccentFootnote
    local _, _, _, nx, ny = note:GetPoint(1)
    local highest = -math.huge
    for _, it in ipairs(flow.items) do
        local y = it.points[1] and it.points[1][5]
        if y and it.points[1][2] == it.o:GetParent() and y > highest then highest = y end
    end
    check("the accent footnote is above every list, not at the bottom of the page", ny > highest,
          tostring(ny) .. " vs " .. tostring(highest))
    for _, it in ipairs(flow.items) do
        if it.o == note then check("  and does not move with them", false) end
    end
    check("  and explains the class colours, not the accent's own job",
          note:GetText():find("class colour") ~= nil)

    AltStableConfig.whitelist, AltStable.SyncAuthList, AltStable.PendingSyncRequests,
        AltStable.HiddenCharacterList = saved[1], saved[2], saved[3], saved[4]
    AltStable.StaleCharacters = saved[5]
end

------------------------------------------------------------
-- Column headers: one builder, reused buttons (#160)
------------------------------------------------------------

do
    local T = AltStable._test
    AltStable.EnsureSheetVisible()
    local btnFor = {}
    for _, b in ipairs(T.sidebarBtns) do
        if b.sectionId then btnFor[b.sectionId] = b end
    end
    local function Open(id) btnFor[id]:GetScript("OnClick")(btnFor[id]) end
    local function Headers()
        local cols, hdrs = T.ColumnLayout()
        local copy = {}                     -- the seam returns LIVE tables
        for i = 1, #hdrs do copy[i] = hdrs[i] end
        return cols, copy
    end
    local function SameColour(r1, g1, b1, r2, g2, b2)
        return math.abs(r1 - r2) < 1e-6 and math.abs(g1 - g2) < 1e-6 and math.abs(b1 - b2) < 1e-6
    end
    local ar, ag, ab = AltStable.GetAccentRGB()

    -- Reuse. Summary has 8 columns and Gear 21; a round trip and a second one
    -- must use the very same buttons, not make new ones each switch.
    Open("summary"); Open("gear")
    local _, gearFirst = Headers()
    Open("summary"); Open("gear")
    local gearCols, gearAgain = Headers()
    local same = #gearFirst == #gearAgain and #gearAgain == #gearCols
    for i = 1, #gearAgain do if gearAgain[i] ~= gearFirst[i] then same = false end end
    check("a section switch reuses the header buttons, not makes new ones", same)
    local pool, divs = T.HeaderPools()
    -- At least: the pool never shrinks, and an earlier test may have opened a
    -- wider tab. Unused slots are checked hidden below.
    check("  the pool holds at least this section's worth", #pool >= #gearCols)
    check("  and its dividers too", #divs >= #gearCols - 1)

    -- A reused button takes its new column's look. Head's slot is an icon in
    -- Gear and a text header in Summary (whichever: Rested XP since BiS joined
    -- Gear, #16).
    local hs
    for i, c in ipairs(gearCols) do if c.field == "gear_head" then hs = i end end
    check("Gear's Head header is an icon", hs and gearAgain[hs].iconTex:IsShown())
    Open("summary")
    local sumCols, sum = Headers()
    check("Summary's column in that slot is a text one", sumCols[hs].slotSlug == nil and not sumCols[hs].profIcon,
          sumCols[hs].field)
    check("  a reused icon button shows no icon as a text header", not sum[hs].iconTex:IsShown())
    check("  its label is back", sum[hs].label:IsShown())
    eq("  and reads its new column", sum[hs].label:GetText(), sumCols[hs].label)
    for i = #sumCols + 1, #pool do
        if pool[i]:IsShown() then check("a header past the section's columns is hidden", false) end
    end

    -- A faction header with no icon (its short name across, #534) reused for
    -- a text column. Cenarion Scouts has no icon, and a short name that isn't
    -- its full one; on Reputations it is the fourth column, and Summary's
    -- fourth is iLvl. The kit's font objects (WowTestKit #152) tell the two
    -- fonts apart.
    check("the kit's two fonts are distinct objects", GameFontHighlight ~= nil and GameFontHighlightSmall ~= nil
          and GameFontHighlight ~= GameFontHighlightSmall)
    local savedDB = AltStableDB
    local textField = AltStable.RepField(2719)
    AltStableDB = { s = { guid = "s", name = "Stack Test", realm = "R", level = 10, [textField] = 5 } }
    Open("rep")
    local repCols, rep = Headers()
    eq("Reputations' fourth column is the faction with no icon", repCols[4].field, textField)
    eq("  its header reads its short name across", rep[4].label:GetText(), "Cen. Scouts")
    check("  not a letter per line", not rep[4].label:CanNonSpaceWrap()
          and not (rep[4].label:GetText() or ""):find("\n", 1, true))
    eq("  in the small font", rep[4].label:GetFontObject(), GameFontHighlightSmall)
    eq("  its column as wide as the name needs", rep[4]:GetWidth(), AltStable.REP_TEXT_W)
    eq("  the header strip stays its usual height", select(6, T.ColumnLayout()):GetHeight(), 32)
    eq("the Name header matches it", T.NameHeader():GetHeight(), 32)
    Open("summary")
    local _, sum2 = Headers()
    eq("  the same slot is reused for iLvl", sum2[4], rep[4])
    eq("  back in the normal font", sum2[4].label:GetFontObject(), GameFontHighlight)
    eq("  and reads its own label", sum2[4].label:GetText(), "iLvl")
    eq("the Name header shrinks back with the strip", T.NameHeader():GetHeight(),
       select(6, T.ColumnLayout()):GetHeight())
    AltStableDB = savedDB

    -- Codex on #694: the wider faction columns scroll sooner, and a sort or a
    -- refresh kept sending the grid back to the left, taking the faction just
    -- sorted out of view. Both keep the place now, the slider, header and body
    -- together, clamped when the grid narrows.
    do
        local wide = { guid = "w", name = "Wide Test", realm = "R", level = 10 }
        for _, id in ipairs({ 2719, 2740, 2747, 2758, 2782, 2819, 2826, 2827, 529, 609, 59, 576 }) do
            wide[AltStable.RepField(id)] = 5
        end
        AltStableDB = { w = wide }
        local hs, body, head = T.HScrollBar(), T.BodyScroll(), T.frame.headerScroll
        local realW = body.GetWidth
        body.GetWidth = function() return 300 end
        local at = {}
        local function track(sf, key)
            local real = sf.SetHorizontalScroll
            sf.SetHorizontalScroll = function(self, v) at[key] = v; return real(self, v) end
            return real
        end
        local realB, realH = track(body, "body"), track(head, "head")
        Open("rep")
        local _, maxH = hs:GetMinMaxValues()
        check("twelve text factions scroll sideways", (tonumber(maxH) or 0) > 200, tostring(maxH))
        hs:SetValue(200); body:SetHorizontalScroll(200); head:SetHorizontalScroll(200)
        local cols, btns = Headers()
        local last = btns[#cols]
        last:GetScript("OnClick")(last, "LeftButton")
        eq("  a sort keeps the place", hs:GetValue(), 200)
        eq("    the body with it", at.body, 200)
        eq("    and the header", at.head, 200)
        AltStable.RefreshSheet()
        eq("  so does a refresh", hs:GetValue(), 200)
        eq("    the body and header with it", (at.body or -1) + (at.head or -1), 400)
        body.GetWidth = function() return 900 end
        AltStable.RefreshSheet()
        local _, maxH2 = hs:GetMinMaxValues()
        eq("  clamped when the grid has less room to scroll", hs:GetValue(), math.max(0, math.min(200, maxH2)))
        eq("    the body too", at.body, math.max(0, math.min(200, maxH2)))
        -- Down too, on a character tab: a sync no longer sends a long roster
        -- back to its first row.
        for i = 1, 30 do
            local g = "v" .. i
            AltStableDB[g] = { guid = g, name = "Down" .. i, realm = "R", level = 10, [AltStable.RepField(2719)] = 5 }
        end
        local realHt, realSetV = body.GetHeight, body.SetVerticalScroll
        body.GetHeight = function() return 100 end
        -- The stub's scroll frame remembers no offset: it does here (as #566's test).
        body.SetVerticalScroll = function(self, v) self._GetVerticalScroll = v; return realSetV(self, v) end
        AltStable.RefreshSheet()
        body:SetVerticalScroll(5 * AltStable.LAYOUT.ROW_HEIGHT)
        AltStable.RefreshSheet()
        eq("  a refresh keeps the vertical place on a character tab", body:GetVerticalScroll(),
           5 * AltStable.LAYOUT.ROW_HEIGHT)
        body.GetHeight = realHt
        body.GetWidth = realW
        body.SetHorizontalScroll, head.SetHorizontalScroll = realB, realH
        Open("summary")
        eq("a tab switch starts at the left", hs:GetValue(), 0)
        eq("  and at the top", body:GetVerticalScroll(), 0)
        body.SetVerticalScroll = realSetV; body._GetVerticalScroll = nil
        AltStableDB = savedDB
    end
    AltStable.RefreshSheet()

    -- The Name header shows that the rows are sorted by it. It used to fall out
    -- of the sort painter on the first build and never show anything.
    local name = T.NameHeader()
    check("the frozen Name header exists", name ~= nil)
    name:GetScript("OnClick")(name)
    check("sorting by Name shows its arrow", name.arrow:IsShown())
    -- The path, exactly: with single backslashes Lua 5.1 reads it as
    -- "InterfaceButtonsUI-SortArrow" without a word, and the arrow is shown
    -- and draws nothing. That shipped to a test build of #160.
    eq("  drawn from the sort-arrow file", name.arrow:GetTexture(), "Interface\\Buttons\\UI-SortArrow")
    check("  and tints its label", SameColour(ar, ag, ab, name.label:GetTextColor()))
    local lvl
    for i, c in ipairs(sumCols) do if c.field == "level" then lvl = sum[i] end end
    lvl:GetScript("OnClick")(lvl)
    check("sorting by another column takes the arrow off Name", not name.arrow:IsShown())
    check("  and its tint", not SameColour(ar, ag, ab, name.label:GetTextColor()))
    check("  and puts it on that column", lvl.arrow:IsShown())
    -- The file points down and fills the left 9/16 (Blizzard's realm list):
    -- up means flipped (#534: levels highest first showed "^").
    local function Points(tex)
        local c = tex._texCoord or {}
        eq("  the arrow uses the drawn part of the file", c[2], 0.5625)
        return (c[3] == 1 and c[4] == 0) and "up" or ((c[3] == 0 and c[4] == 1) and "down" or "?")
    end
    local _, asc = T.SortState()
    eq("levels highest first: the arrow points down", Points(lvl.arrow), asc and "up" or "down")
    check("  (a first click on a number sorts highest first)", not asc)
    lvl:GetScript("OnClick")(lvl)
    _, asc = T.SortState()
    check("  a second click: lowest first", asc)
    eq("  and the arrow points up", Points(lvl.arrow), "up")
    eq("  drawn 9x8, as the file's arrow is", lvl.arrow:GetWidth() .. "x" .. lvl.arrow:GetHeight(), "9x8")
    lvl:GetScript("OnClick")(lvl)

    local function ButtonFor(cols, hdrs, field)
        for i, c in ipairs(cols) do if c.field == field then return hdrs[i] end end
    end
    local function Tip() return table.concat(WoW.tooltipLines, " / ") end

    -- First clicks: text A to Z, numbers highest first. A second click flips.
    name:GetScript("OnClick")(name)
    local f, asc = T.SortState()
    check("a first click on Name sorts A to Z", f == "name" and asc == true)
    local gold = ButtonFor(sumCols, sum, "money")
    gold:GetScript("OnClick")(gold)
    f, asc = T.SortState()
    check("a first click on Gold sorts highest first", f == "money" and asc == false)
    gold:GetScript("OnClick")(gold)
    f, asc = T.SortState()
    check("  a second click flips it", f == "money" and asc == true)

    -- Sorted: a faint fill, an underline and the arrow. Nowhere else.
    check("the sorted header shows its fill", gold.sortFill:IsShown())
    check("  its underline", gold.underline:IsShown())
    check("  and the arrow", gold.arrow:IsShown())
    check("an unsorted header shows none of them",
          not lvl.sortFill:IsShown() and not lvl.underline:IsShown() and not lvl.arrow:IsShown())
    local p, rel = gold.arrow:GetPoint(1)
    check("a right-aligned label's arrow sits at the header's right edge", p == "RIGHT" and rel == gold)
    name:GetScript("OnClick")(name)
    p = name.arrow:GetPoint(1)
    eq("a left-aligned label's arrow follows the text", p, "LEFT")

    -- The tooltip says the order, and what the next click does.
    name:GetScript("OnEnter")(name)
    check("a sorted header's tooltip says the order", Tip():find("A to Z", 1, true) ~= nil, Tip())
    check("  and what a click does", Tip():find("Click to sort Z to A", 1, true) ~= nil, Tip())
    name:GetScript("OnClick")(name)
    check("  and is redrawn by a click under the mouse", Tip():find("Click to sort A to Z", 1, true) ~= nil, Tip())
    name:GetScript("OnLeave")(name)
    lvl:GetScript("OnEnter")(lvl)
    check("an unsorted number column offers highest first",
          Tip():find("Click to sort highest first", 1, true) ~= nil, Tip())
    local last = ButtonFor(sumCols, sum, "lastUpdate")
    last:GetScript("OnEnter")(last)
    check("Last Online speaks in time, not size",
          Tip():find("Click to sort most recent first", 1, true) ~= nil, Tip())
    last:GetScript("OnLeave")(last)
    lvl:GetScript("OnEnter")(lvl)

    -- Hover is a neutral fill, apart from the sorted look.
    check("hovering a sortable header shows the hover fill", lvl.hoverFill:IsShown())
    check("  not the sorted look", not lvl.sortFill:IsShown())
    lvl:GetScript("OnLeave")(lvl)
    check("  leaving takes it away", not lvl.hoverFill:IsShown())
    check("  and the tooltip", not GameTooltip:IsOwned(lvl))

    -- Class and Race headers are the addon's own glyphs, drawn whole - not the
    -- logged-in character's icons, which read as one more row.
    local class, race = sum[1], sum[2]
    check("the Class header is an icon", class.iconTex:IsShown() and not class.label:IsShown())
    eq("  the class glyph", class.iconTex:GetTexture(), "Interface\\AddOns\\AltStable\\Media\\Icons\\header-class.tga")
    eq("the Race header is the race glyph", race.iconTex:GetTexture(), "Interface\\AddOns\\AltStable\\Media\\Icons\\header-race.tga")
    -- GetTexCoord gives the corners: upper-left x,y, lower-left, upper-right...
    local ulx, uly, _, lly, urx = class.iconTex:GetTexCoord()
    check("  drawn whole, not cropped like a game icon", ulx == 0 and uly == 0 and lly == 1 and urx == 1,
          table.concat({ tostring(ulx), tostring(uly), tostring(lly), tostring(urx) }, ","))
    check("the glyphs ship with the addon",
          io.open("Media/Icons/header-class.tga", "rb") ~= nil and io.open("Media/Icons/header-race.tga", "rb") ~= nil)
    class:GetScript("OnClick")(class)
    f, asc = T.SortState()
    check("Class sorts, A to Z first", f == "class" and asc == true)
    eq("  an icon header's arrow sits in its corner", (class.arrow:GetPoint(1)), "BOTTOMRIGHT")

    -- The Skills tab's profession icons match the Class and Race icons beside
    -- them, though their columns are wider.
    Open("skills")
    local skillCols, skills = Headers()
    local classW = skills[1].iconTex:GetWidth()
    local profBtn
    for i, c in ipairs(skillCols) do if c.profIcon then profBtn = skills[i]; break end end
    check("the Skills tab has a profession header", profBtn ~= nil)
    eq("  its icon is the Class icon's size", profBtn.iconTex:GetWidth(), classW)
    eq("  and square", profBtn.iconTex:GetHeight(), classW)
    Open("gear")
    local gearSizeCols, gearSize = Headers()
    local slotBtn
    for i, c in ipairs(gearSizeCols) do if c.slotSlug then slotBtn = gearSize[i]; break end end
    check("the Gear tab has a slot header", slotBtn ~= nil)
    eq("  its icon is the Class icon's size too", slotBtn.iconTex:GetWidth(), gearSize[1].iconTex:GetWidth())

    -- Gear slots do not sort: no click, no hover, no order in the tooltip.
    Open("gear")
    local gearCols2, gear = Headers()
    local headAt
    for i, c in ipairs(gearCols2) do if c.field == "gear_head" then headAt = i end end
    local head = gear[headAt]
    eq("Gear lists Head after BiS", gearCols2[headAt - 1].field, "bisCount")
    local before, beforeAsc = T.SortState()
    head:GetScript("OnClick")(head)
    local after, afterAsc = T.SortState()
    check("clicking a gear slot changes nothing", before == after and beforeAsc == afterAsc)
    check("  and shows no sorted look", not head.sortFill:IsShown() and not head.arrow:IsShown())
    head:GetScript("OnEnter")(head)
    check("  hovering one shows no fill", not head.hoverFill:IsShown())
    check("  its tooltip names it", Tip():find("Head", 1, true) ~= nil, Tip())
    check("  and offers no sort", Tip():lower():find("sort", 1, true) == nil, Tip())
    check("an icon header is never tinted", SameColour(1, 1, 1, head.iconTex:GetVertexColor()))

    -- #641: our gear slot pictures are stored upside down (as the sidebar's
    -- are), so their headers draw them flipped back: top below bottom, and
    -- still cropped like a game icon.
    eq("  the Head header shows our gear icon", head.iconTex:GetTexture(),
       "Interface\\AddOns\\AltStable\\Media\\Icons\\Gear\\Horde\\head.tga")
    local hulx, huly, _, hlly, hurx = head.iconTex:GetTexCoord()
    check("  drawn flipped, cropped", hulx == 0.08 and hurx == 0.92 and huly == 0.92 and hlly == 0.08,
          table.concat({ tostring(hulx), tostring(huly), tostring(hlly), tostring(hurx) }, ","))
    Open("skills")
    local profCols2, profHdrs = Headers()
    local profHdr
    for i, c in ipairs(profCols2) do if c.profIcon then profHdr = profHdrs[i]; break end end
    local pulx, puly, _, plly = profHdr.iconTex:GetTexCoord()
    check("a game icon's header is cropped, not flipped", pulx == 0.08 and puly == 0.08 and plly == 0.92,
          table.concat({ tostring(pulx), tostring(puly), tostring(plly) }, ","))
    Open("gear")

    -- A header rebuilt under the mouse never gets its OnLeave: the rebuild
    -- itself must take down a tooltip it owned.
    Open("summary")
    check("a header's tooltip goes when the headers are rebuilt", not GameTooltip:IsOwned(head))
end

------------------------------------------------------------
-- Sorting: the comparator (#160)
------------------------------------------------------------

do
    local T = AltStable._test
    local function Sorted(chars, field, asc)
        local list = {}
        for i, c in ipairs(chars) do list[i] = c end
        table.sort(list, T.SortComparator(list, field, asc))
        local out = {}
        for i, c in ipairs(list) do out[i] = c.id end
        return table.concat(out, ",")
    end
    local chars = {
        { id = "a", name = "Alpha One",   money = 500, level = 10, ilvl = 5 },
        { id = "b", name = "beta Two",    money = nil, level = 10, ilvl = 9 },
        { id = "c", name = "Gamma Three", money = 900, level = 10, ilvl = 7 },
    }
    eq("gold, highest first, unknown last", Sorted(chars, "money", false), "c,a,b")
    eq("gold, lowest first, unknown STILL last", Sorted(chars, "money", true), "a,c,b")
    -- Byte order would put "Gamma" before "beta".
    eq("names, A to Z, ignoring case", Sorted(chars, "name", true), "a,b,c")
    -- The three-way compare is turned into a boolean: returned as is, 0 and -1
    -- are both true and the order comes out scrambled.
    eq("names, Z to A", Sorted(chars, "name", false), "c,b,a")
    eq("equal values fall to item level, highest first", Sorted(chars, "level", false), "b,c,a")
    -- A number stored as text is still a number: as text, "10" < "9".
    eq("numbers compare as numbers whatever they are stored as",
       Sorted({ { id = "x", money = "10" }, { id = "y", money = 9 } }, "money", false), "x,y")
    -- By the name the tooltip shows: Undead is stored as "Scourge", which as
    -- a token sorts between Orc and Tauren.
    eq("race sorts by its shown name, A to Z",
       Sorted({ { id = "u", race = "Scourge" }, { id = "o", race = "Orc" }, { id = "t", race = "Tauren" } },
              "race", true), "o,t,u")
    eq("level counts the progress into it",
       Sorted({ { id = "x", level = 5, xpPercent = 10 }, { id = "y", level = 5, xpPercent = 60 } }, "level", false),
       "y,x")
    eq("rested XP at the level cap is a dash, so last",
       Sorted({ { id = "cap", level = AltStable.API.LevelCap(), restPercent = 150 },
                { id = "low", level = 5, restPercent = 10, lastUpdate = time() } }, "restPercent", false),
       "low,cap")
    eq("  in both directions",
       Sorted({ { id = "cap", level = AltStable.API.LevelCap(), restPercent = 150 },
                { id = "low", level = 5, restPercent = 10, lastUpdate = time() } }, "restPercent", true),
       "low,cap")
    -- What the cell shows: 10% stored 64 hours ago in the open world is 20%
    -- now, above a fresh 12%. By the stored number it would be the other way.
    eq("rested XP sorts by the live estimate the cell shows, not the stored snapshot",
       Sorted({ { id = "fresh", level = 5, restPercent = 12, restTimestamp = time() },
                { id = "old",   level = 5, restPercent = 10, restTimestamp = time() - 64 * 3600 } },
              "restPercent", false),
       "old,fresh")

    -- "Rested XP" on one line (#534): at 70 it wrapped in game. The kit's
    -- text widths are an approximation, so the width itself is the check.
    do
        local w
        for _, x in ipairs(AltStable.Columns) do if x.field == "restPercent" then w = x.width end end
        eq("the Rested XP column's width", w, 80)
    end

    -- The rested cell's tooltip says that 150% is the cap. "~9d 23h offline
    -- to reach 150%" alone made a user ask why 150.
    do
        local cols = { { label = "Rested XP", field = "restPercent", width = 70, type = "restXP" } }
        local row = AltStable.CreateRow(WoW.makeFrame(), 18, cols)
        local function tipFor(char)
            AltStable.RenderRow(row, char, 1, cols)
            local t = row.cellTips[1]
            return (t.line1 or "") .. " / " .. (t.line2 or "")
        end
        local now = time()
        local low = tipFor({ name = "Low", level = 5, restPercent = 1, restedArea = true, restTimestamp = now })
        check("a rested tooltip names the 150% as the most", low:find("max 150%", 1, true) ~= nil, low)
        check("  and the wait is to fill it, from an inn: 149% at 0.625%/h = 9d 23h",
              low:find("~9d 23h offline to fill it (in inn/city)", 1, true) ~= nil, low)
        local out = tipFor({ name = "Out", level = 5, restPercent = 1, restedArea = "false", restTimestamp = now })
        check("  or from the open world", out:find("offline to fill it (open world)", 1, true) ~= nil, out)
        local none = tipFor({ name = "None", level = 5, restPercent = 0, restTimestamp = now })
        check("  at 0% too", none:find("max 150%", 1, true) ~= nil, none)
        local full = tipFor({ name = "Full", level = 5, restPercent = 150, restTimestamp = now })
        check("  and when full, why it stops there", full:find("(full)", 1, true) ~= nil
              and full:find("1.5 levels", 1, true) ~= nil, full)
        check("no wording says 'to reach 150%' any more", not (low .. out .. none .. full):find("reach 150", 1, true))

        -- Well Rested (#352): the cap is 180% and it fills 20% faster.
        -- 179% at 0.625 x 1.2 = 0.75%/h = 239h = 9d 23h.
        local wlow = tipFor({ name = "WLow", level = 5, restPercent = 1, wellRested = 1,
                              restedArea = true, restTimestamp = now })
        check("with Well Rested the tooltip says max 180%", wlow:find("max 180%", 1, true) ~= nil, wlow)
        check("  and the wait is at the faster rate: 9d 23h",
              wlow:find("~9d 23h offline to fill it", 1, true) ~= nil, wlow)
        local wnone = tipFor({ name = "WNone", level = 5, restPercent = 0, wellRested = 1, restTimestamp = now })
        check("  at 0% too", wnone:find("max 180%", 1, true) ~= nil, wnone)
        local w150 = tipFor({ name = "W150", level = 5, restPercent = 150, wellRested = 1, restTimestamp = now })
        check("  150% with the talent is not full", w150:find("(full)", 1, true) == nil
              and w150:find("max 180%", 1, true) ~= nil, w150)
        local wfull = tipFor({ name = "WFull", level = 5, restPercent = 180, wellRested = 1, restTimestamp = now })
        check("  full at 180%, and says why", wfull:find("(full)", 1, true) ~= nil
              and wfull:find("180% is the most with Well Rested: 1.8 levels", 1, true) ~= nil, wfull)
        check("  without it, the full line does not name the talent",
              not full:find("Well Rested", 1, true) and full:find("150% is the most: 1.5 levels", 1, true), full)
        -- #526: the game reported 221% on an alt without the talent. Held at
        -- 150%, and not called Well Rested.
        local over = tipFor({ name = "Over", level = 11, restPercent = 221, wellRested = 0, restTimestamp = now })
        check("  221% without the talent: 150%, full, and no talent named", over:find("150% (full)", 1, true) ~= nil
              and not over:find("Well Rested", 1, true), over)

        -- The cell's colour: the live value can pass the cap we assume, and a
        -- negative red printed as ffffffff and broke the colour code.
        local function cellFor(char)
            AltStable.RenderRow(row, char, 1, cols)
            return row.cells[1]:GetText() or ""
        end
        WoW.level, WoW.xpMax, WoW.restXP = 5, 1000, 2000
        local over = cellFor({ guid = UnitGUID("player"), name = "Me", level = 5, restPercent = 40 })
        eq("a live 200% is held at the cap (#526), green, not a broken colour code", over, "|cff00ff00150%|r")
        WoW.level, WoW.xpMax, WoW.restXP = 1, 400, nil
        eq("150% without the talent is green", cellFor({ name = "F", level = 5, restPercent = 150,
            restTimestamp = now }), "|cff00ff00150%|r")
        eq("150% with it is not green yet", cellFor({ name = "W", level = 5, restPercent = 150,
            wellRested = 1, restTimestamp = now }), "|cff55ff00150%|r")
        eq("half the cap is yellow", cellFor({ name = "H", level = 5, restPercent = 90,
            wellRested = 1, restTimestamp = now }), "|cffffff0090%|r")
    end

    -- Many rows with gaps, both ways: table.sort raises "invalid order
    -- function" on a comparator that is not a strict weak order.
    local many = {}
    for i = 1, 60 do
        many[i] = { id = tostring(i), name = (i % 3 == 0) and nil or ("N" .. (i % 7)),
                    money = (i % 4 == 0) and nil or (i % 5) * 100, ilvl = i % 3 }
    end
    for _, field in ipairs({ "money", "name" }) do
        for _, asc in ipairs({ true, false }) do
            local ok, err = pcall(Sorted, many, field, asc)
            check(("%s %s sorts without error"):format(field, asc and "asc" or "desc"), ok, tostring(err))
        end
    end
end

------------------------------------------------------------
-- Sorting: per tab, remembered, and the rows follow (#160)
------------------------------------------------------------

do
    local T = AltStable._test
    AltStable.EnsureSheetVisible()
    local btnFor = {}
    for _, b in ipairs(T.sidebarBtns) do
        if b.sectionId then btnFor[b.sectionId] = b end
    end
    local function Open(id) btnFor[id]:GetScript("OnClick")(btnFor[id]) end
    local function Click(field)
        if field == "name" then local n = T.NameHeader(); n:GetScript("OnClick")(n); return end
        local cols, hdrs = T.ColumnLayout()
        for i, c in ipairs(cols) do
            if c.field == field then hdrs[i]:GetScript("OnClick")(hdrs[i]); return end
        end
        check("a header for " .. field .. " to click", false)
    end
    local function Order()
        local out = {}
        for _, it in ipairs(T.DisplayList()) do
            if it.kind == "char" then out[#out + 1] = it.data.guid end
        end
        return table.concat(out, ",")
    end

    local repField = AltStable.RepField(AltStable.REPUTATIONS[1].id)
    local savedDB = AltStableDB
    AltStableDB = {
        a = { guid = "a", name = "Alpha One",   realm = "R", level = 10, money = 500, [repField] = 5 },
        b = { guid = "b", name = "beta Two",    realm = "R", level = 20 },
        c = { guid = "c", name = "Gamma Three", realm = "R", level = 5,  money = 900 },
    }
    AltStableConfig.rememberSortOrder, AltStableConfig.sheetSort = true, nil
    T.ForgetSessionSorts()

    Open("summary")
    eq("a tab with no sort of its own starts on level, highest first", Order(), "b,a,c")
    Click("money")
    eq("the rows follow a click: gold, highest first, unknown last", Order(), "c,a,b")
    Click("name")
    eq("names A to Z, case ignored", Order(), "a,b,c")
    Click("money")

    -- Each tab its own.
    Open("gear")
    local f, asc = T.SortState()
    check("another tab keeps its own sort (level, highest first)", f == "level" and asc == false)
    Open("summary")
    f, asc = T.SortState()
    check("coming back restores this tab's", f == "money" and asc == false)

    -- Remembered across a login.
    local saved = AltStableConfig.sheetSort and AltStableConfig.sheetSort.summary
    check("the tab's sort is saved", saved and saved.field == "money" and saved.asc == false)
    T.ForgetSessionSorts()
    Open("gear"); Open("summary")
    f, asc = T.SortState()
    check("after a login the saved sort comes back", f == "money" and asc == false)
    -- Restored, then Remember switched off before any click: the tab keeps it
    -- for the session (Codex review of #162). Back on, so the tests below
    -- start from the default.
    local cbr = T.OptRememberSort
    cbr:SetChecked(false); cbr:GetScript("OnClick")(cbr)
    Open("gear"); Open("summary")
    f, asc = T.SortState()
    check("a restored sort survives Remember being switched off", f == "money" and asc == false)
    cbr:SetChecked(true); cbr:GetScript("OnClick")(cbr)
    AltStableConfig.sheetSort = { summary = { field = "money", asc = false } }
    -- A saved sort naming a column the tab does not have falls back.
    AltStableConfig.sheetSort = { summary = { field = "gear_head", asc = true } }
    T.ForgetSessionSorts()
    Open("gear"); Open("summary")
    f = T.SortState()
    eq("a saved sort on a column the tab lacks falls back to level", f, "level")

    -- Off: the saved sorts are forgotten, nothing new is saved, and a saved
    -- one is ignored at login.
    local cb = T.OptRememberSort
    cb:SetChecked(false); cb:GetScript("OnClick")(cb)
    eq("turning Remember off forgets the saved sorts", AltStableConfig.sheetSort, nil)
    Click("name")
    eq("  and a sort made while off is not saved", AltStableConfig.sheetSort, nil)
    Open("gear"); Open("summary")
    f = T.SortState()
    eq("  but the tab still keeps it for the session", f, "name")
    AltStableConfig.sheetSort = { summary = { field = "money", asc = true } }
    T.ForgetSessionSorts()
    Open("gear"); Open("summary")
    f = T.SortState()
    eq("  and a saved one is ignored at login", f, "level")
    Click("name")                       -- a sort made this session, while off
    cb:SetChecked(true); cb:GetScript("OnClick")(cb)
    check("turning it back on is saved as on", AltStableConfig.rememberSortOrder == true)
    local back = AltStableConfig.sheetSort and AltStableConfig.sheetSort.summary
    check("  and saves the tabs' current sorts at once, not from the next click",
          back and back.field == "name" and back.asc == true)

    -- A faction column that goes away while it is the sort: back to level.
    Open("rep")
    Click(repField)
    f = T.SortState()
    eq("a faction column sorts", f, repField)
    AltStableDB.a[repField] = nil
    AltStable.RefreshSheet()
    f = T.SortState()
    eq("its column gone, the sort falls back to level", f, "level")

    -- Choosing the columns (#378): right-click any header. Bags (#346) and
    -- Hearthstone (#371) had their own options before; now every column
    -- but Name can be hidden, per tab.
    local function HasColumn(field)
        local cols = T.ColumnLayout()
        for _, c in ipairs(cols) do if c.field == field then return true end end
        return false
    end
    -- Opened from the title bar's Columns button (#523).
    local function OpenColumns()
        T.colBtn:GetScript("OnClick")(T.colBtn)
    end
    local function MenuHas(text)
        for _, l in ipairs(T.MenuLabels()) do if l:find(text, 1, true) then return l end end
        return nil
    end
    local ON, OFF = T.ColumnChecks()
    -- The saved keys, sorted: after a Show all, only those of the columns
    -- hidden by default, which their keys show (#508 part 2).
    local function ShownKeys()
        local keys = {}
        for k, v in pairs(AltStableConfig.sheetHiddenColumns or {}) do
            if v == true then keys[#keys + 1] = k end
        end
        table.sort(keys)
        return table.concat(keys, ",")
    end
    AltStableConfig.sheetHiddenColumns = nil
    AltStableDB.a.bags_slots, AltStableDB.a.bags_free = 28, 20
    AltStableDB.a.bind = "The Crossroads"
    Open("summary")
    check("the Bags column shows by default", HasColumn("bags_free"))
    check("  and the Hearthstone column", HasColumn("bind"))
    Click("bags_free")
    eq("  Bags sorts", (T.SortState()), "bags_free")
    eq("a left-click still sorts, it opens no menu", T.MenuIsShown(), false)

    check("a sheet tab shows the Columns button", T.colBtn:IsShown())
    local cols0, hdrs0 = T.ColumnLayout()
    -- A right-click never reaches a header now: it is not registered for one.
    check("headers hear only the left button", not WoW.handlesClick(hdrs0[1], "RightButton")
          and not WoW.handlesClick(T.NameHeader(), "RightButton") and WoW.handlesClick(hdrs0[1], "LeftButton"))
    T.colBtn._GetRight, T.colBtn._GetBottom = 900, 700
    T.MenuRoot():SetSize(1920, 1080)
    OpenColumns()
    check("the Columns button opens the column menu", T.MenuIsShown())
    check("  titled with the tab", MenuHas("Account Summary columns") ~= nil)
    -- Under the button, right-aligned with it, clamped to the screen
    -- (test_charactermenu has the clamp's cases).
    local mp, mrel, _, mx, my = T.MenuPanel():GetPoint(1)
    -- The button's edges are in the sheet's scale, the menu's offsets in its own.
    local k = T.colBtn:GetEffectiveScale() / T.MenuPanel():GetEffectiveScale()
    check("  hung under the button, right-aligned", mp == "TOPLEFT" and mrel == T.MenuRoot()
          and math.abs(mx - (900 * k - T.MenuPanel():GetWidth())) < 0.01 and math.abs(my - (700 * k - 4)) < 0.01,
          tostring(mp) .. " " .. tostring(mx) .. "," .. tostring(my))
    check("  its arrow up while open", T.colBtn._open == true)
    eq("  Name is listed, checked", MenuHas("Name"), ON .. "Name")
    local nameEntry = T.MenuEntry("__name")
    check("  and can't be picked", nameEntry and nameEntry._disabled)
    eq("  Bags checked", MenuHas("Bags"), ON .. "Bags")
    -- Location and Guild Rank start hidden (#508 part 2): Show all is open.
    eq("  Location listed, unticked: hidden by default", MenuHas("Location"), OFF .. "Location")
    eq("  Guild Rank too", MenuHas("Guild Rank"), OFF .. "Guild Rank")
    eq("  Durability ticked: shown", MenuHas("Durability"), ON .. "Durability")
    check("  Show all open while a column is hidden by default", not T.MenuEntry("__all")._disabled)
    check("  (Location not in the grid)", not HasColumn("zone"))
    T.MenuClick("zone")
    eq("  picking Location shows it", MenuHas("Location"), ON .. "Location")
    check("    in the grid", HasColumn("zone"))
    eq("    stored as its key: the default reversed", AltStableConfig.sheetHiddenColumns["summary.zone"], true)
    T.MenuClick("bags_free")
    check("  hiding another column leaves it shown",
          AltStableConfig.sheetHiddenColumns["summary.zone"] == true and HasColumn("zone") and not HasColumn("bags_free"))
    T.MenuClick("bags_free")
    T.MenuClick("zone")
    eq("  picked again, hidden again", MenuHas("Location"), OFF .. "Location")
    eq("    its key gone", AltStableConfig.sheetHiddenColumns["summary.zone"], nil)
    check("    out of the grid", not HasColumn("zone"))
    local labels = T.MenuLabels()
    -- Flight Paths (#601) after Played: hidden by default, so unticked.
    check("  the columns in the tab's order: Class first, Played then Flight Paths last before Show all",
          labels[3] == ON .. "Class" and labels[#labels - 2] == ON .. "Played"
          and labels[#labels - 1] == OFF .. "Flight Paths", labels[3])

    T.MenuClick("bags_free")
    eq("unticking Bags hides it on this tab", AltStableConfig.sheetHiddenColumns["summary.bags_free"], true)
    check("  the column goes at once", not HasColumn("bags_free"))
    eq("  and its sort falls back to level", (T.SortState()), "level")
    check("  the other columns stay", HasColumn("money") and HasColumn("lastUpdate") and HasColumn("bind"))
    check("  the menu stays open", T.MenuIsShown())
    eq("  and shows Bags unticked", MenuHas("Bags"), OFF .. "Bags")
    check("  Show all can be picked now", not T.MenuEntry("__all")._disabled)

    T.MenuClick("level")
    check("Level can be hidden too", not HasColumn("level"))
    T.MenuClick("level")
    check("  and ticked back", HasColumn("level") and not HasColumn("bags_free"))
    T.MenuClick("level")
    check("  the arrow stays up while picking", T.colBtn._open == true)
    T.MenuEscape()
    eq("Escape closes the menu", T.MenuIsShown(), false)
    check("  and the arrow points down again", T.colBtn._open == false)
    -- The next menu, a character's, opens at the cursor, not under the button.
    AltStable.ShowCharacterMenu(AltStableDB.a)
    local _, _, _, cx = T.MenuPanel():GetPoint(1)
    check("a character menu after it opens at the cursor, not under the button",
          T.MenuIsShown() and math.abs(cx - (900 * k - T.MenuPanel():GetWidth())) > 1, tostring(cx))
    T.MenuEscape()

    Open("gear")
    check("another tab keeps its own Level", HasColumn("level"))
    OpenColumns()
    check("the button opens the menu on another tab too", T.MenuIsShown())
    check("  with this tab's columns", MenuHas("Gear Progression columns") ~= nil and MenuHas("Head") ~= nil
          and MenuHas("Bags") == nil)
    T.MenuClick("gear_head")
    check("a gear slot hides on its own", not HasColumn("gear_head") and HasColumn("gear_neck"))
    -- Toggling builds no new frames after the first time (Codex review of
    -- #494): the rows keep each column's widgets.
    T.MenuClick("gear_head")
    local frames, realCF = 0, CreateFrame
    CreateFrame = function(...) frames = frames + 1; return realCF(...) end
    for _ = 1, 5 do T.MenuClick("gear_head"); T.MenuClick("gear_head") end
    CreateFrame = realCF
    eq("  toggling it again and again makes no new frame", frames, 0)
    check("  and it is back", HasColumn("gear_head"))
    T.MenuClick("gear_head")
    T.MenuClickOutside()
    eq("a click outside closes it", T.MenuIsShown(), false)

    OpenColumns()
    check("opened again on the gear tab", T.MenuIsShown())
    T.MenuClick("__all")
    check("Show all brings this tab's columns back", HasColumn("gear_head"))
    eq("  and leaves the other tab's choice alone", AltStableConfig.sheetHiddenColumns["summary.bags_free"], true)
    T.MenuEscape()

    -- The Ruleset column, while the realm groups are off: listed after Race,
    -- hidden through the same set, still after Race's slot when Race is hidden.
    AltStableConfig.sheetGroupByRealm = false
    Open("summary")
    check("ungrouped, the Ruleset column shows", HasColumn("ruleset"))
    OpenColumns()
    local l = T.MenuLabels()
    eq("  listed right after Race", l[5], ON .. "Ruleset")
    T.MenuClick("race")
    local cols = T.ColumnLayout()
    eq("  Race hidden, Ruleset keeps Race's place", cols[2] and cols[2].field, "ruleset")
    T.MenuClick("ruleset")
    check("  and it hides like any other", not HasColumn("ruleset"))
    T.MenuClick("race")
    T.MenuEscape()
    AltStableConfig.sheetGroupByRealm = nil
    AltStableConfig.sheetHiddenColumns = { ["summary.ruleset"] = true }   -- the only one hidden
    AltStable.RefreshSheet()
    OpenColumns()
    check("grouped again, the hidden Ruleset isn't listed", MenuHas("Ruleset") == nil)
    check("  but Show all can still clear it", not T.MenuEntry("__all")._disabled)
    T.MenuClick("__all")
    eq("  and does", AltStableConfig.sheetHiddenColumns["summary.ruleset"], nil)
    T.MenuEscape()

    -- The tab's columns change while the chooser is open (the realm groups
    -- switched by a sync, a faction met): it lists them as they now are.
    OpenColumns()
    check("grouped, the chooser has no Ruleset", MenuHas("Ruleset") == nil)
    AltStableConfig.sheetGroupByRealm = false
    AltStable.RefreshSheet()
    check("  the groups off, Ruleset appears in the open chooser", MenuHas("Ruleset") ~= nil)
    AltStableConfig.sheetGroupByRealm = nil
    AltStable.RefreshSheet()
    check("  and goes with them", MenuHas("Ruleset") == nil and T.MenuIsShown())
    T.MenuEscape()
    -- The same when the grid doesn't change: Ruleset hidden, the groups on,
    -- then a sync turns them off (Codex review of #494).
    AltStableConfig.sheetHiddenColumns = { ["summary.ruleset"] = true }
    AltStable.RefreshSheet()
    OpenColumns()
    AltStableConfig.sheetGroupByRealm = false
    AltStable.RefreshSheet()
    eq("  a hidden Ruleset is listed unticked when the groups go off", MenuHas("Ruleset"), OFF .. "Ruleset")
    AltStableConfig.sheetGroupByRealm = nil
    AltStable.RefreshSheet()
    -- Everything shown: no hidden one saved, and the five hidden by default
    -- turned on (their keys say shown; Mail since #617, Flight Paths #601).
    AltStableConfig.sheetHiddenColumns = { ["summary.zone"] = true, ["summary.guildRank"] = true,
                                           ["summary.mail_count"] = true, ["summary.taxi"] = true,
                                           ["summary.worldBuffs"] = true }
    AltStable.RefreshSheet()
    check("  a sync clearing the only saved one greys out Show all", T.MenuEntry("__all")._disabled)
    T.MenuEscape()

    -- A synced change while the chooser is open: its marks follow.
    AltStable.SetColumnShown("summary", "bags_free", false)
    OpenColumns()
    eq("the chooser shows Bags hidden", MenuHas("Bags"), OFF .. "Bags")
    AltStableConfig.sheetHiddenColumns = {}
    AltStable.SettingsSynced("Other", { columns = true }, 0, 0)
    eq("  a synced 'shown' ticks it in the open menu", MenuHas("Bags"), ON .. "Bags")
    T.MenuEscape()
    AltStableConfig.sheetHiddenColumns = { ["summary.bags_free"] = true }
    AltStable.RefreshSheet()

    -- Every column hidden: Name alone, and the menu still opens from it.
    AltStable.ShowAllColumns()
    eq("Options' Show all clears every tab: only the shown-by-key ones left", ShownKeys(), "summary.guildRank,summary.mail_count,summary.taxi,summary.worldBuffs,summary.zone")
    Open("summary")
    check("  and Bags is back", HasColumn("bags_free") and HasColumn("level"))
    local all = {}
    for _, c in ipairs((T.ColumnLayout())) do all[#all + 1] = c.field end
    for _, f in ipairs(all) do AltStable.SetColumnShown("summary", f, false) end
    eq("every column but Name can go", #(T.ColumnLayout()), 0)
    OpenColumns()
    check("  the Name header still opens the menu", T.MenuIsShown())
    T.MenuClick("__all")
    check("  and Show all brings them back", HasColumn("money"))
    T.MenuEscape()

    -- The Spec column (#506): from the Roster's talents, so offered only
    -- while the plugin gives AltStable.TalentSpec; after Level on Account
    -- Summary and Gear Progression; sorted by the spec's name.
    check("no Roster talents: no Spec column", not HasColumn("talentSpec"))
    OpenColumns()
    check("  nor in the chooser", MenuHas("Spec") == nil)
    T.MenuEscape()
    local specs = { a = "Arcane", b = "Frost" }
    AltStable.TalentSpec = function(guid)
        return specs[guid] and { name = specs[guid], pts = { 0, 0, 0 }, trees = { "x", "y", "z" } } or nil
    end
    AltStable.RefreshSheet()
    check("the plugin loaded: the Spec column shows at once", HasColumn("talentSpec"))
    local function FieldAt(i) local c = T.ColumnLayout(); return c[i] and c[i].field end
    local lvlAt
    for i, c in ipairs((T.ColumnLayout())) do if c.field == "level" then lvlAt = i end end
    eq("  right after Level", FieldAt((lvlAt or 0) + 1), "talentSpec")
    Open("gear")
    check("  on Gear Progression too", HasColumn("talentSpec"))
    Open("summary")
    Click("talentSpec")
    eq("  it sorts", (T.SortState()), "talentSpec")
    eq("  by the spec's name, A to Z, never read last", Order(), "a,b,c")
    AltStable.TalentSpec = nil
    AltStable.RefreshSheet()
    check("the plugin gone: the column goes", not HasColumn("talentSpec"))
    eq("  and the sort falls back to level", (T.SortState()), "level")

    -- The Played column (#378) in the footer: the known added, the rest
    -- counted, never as 0.
    AltStable._test.ResetPlayed()
    local savedDB = AltStableDB
    AltStableDB = { a = { guid = "a", name = "A", level = 60, played = 3 * 86400 },
                    b = { guid = "b", name = "B", level = 10, played = 4 * 3600 },
                    c = { guid = "c", name = "C", level = 1 } }
    AltStable.RefreshSheet()
    local mid = AltStableSheet.totalsBar.mid:GetText() or ""
    check("the footer adds the time played", mid:find("3d 4h played", 1, true) ~= nil, mid)
    check("  and counts the unknown", mid:find("(1 unknown)", 1, true) ~= nil, mid)
    AltStableDB = { c = { guid = "c", name = "C", level = 1 } }
    AltStable.RefreshSheet()
    mid = AltStableSheet.totalsBar.mid:GetText() or ""
    check("  nothing known: no played total at all", mid:find("played", 1, true) == nil, mid)
    AltStableDB = savedDB
    AltStable.RefreshSheet()

    -- The Options button.
    AltStable.SetColumnShown("gear", "gear_head", false)
    local sa = T.OptShowAllColumns
    sa:GetScript("OnClick")(sa)
    eq("Options' Show all columns clears the set but for the shown-by-key ones", ShownKeys(), "summary.guildRank,summary.mail_count,summary.taxi,summary.worldBuffs,summary.zone")

    -- A tab switch with the menu open: a pick there changes nothing and closes it.
    Open("summary")
    OpenColumns()
    Open("gear")
    T.MenuClick("money")
    eq("a pick after a tab switch changes nothing", ShownKeys(), "summary.guildRank,summary.mail_count,summary.taxi,summary.worldBuffs,summary.zone")
    eq("  and the menu closes", T.MenuIsShown(), false)
    AltStableConfig.sheetHiddenColumns = nil

    -- Who wants a recipe, on its tooltip (#271): on unless turned off.
    local ow = T.OptWishTooltip
    check("the wishlist tooltip option shows checked by default", ow and ow:GetChecked())
    if ow then
        ow:SetChecked(false); ow:GetScript("OnClick")(ow)
        eq("  turned off, it is saved off", AltStableConfig.professionsWishTooltip, false)
        ow:SetChecked(true); ow:GetScript("OnClick")(ow)
        eq("  and back on", AltStableConfig.professionsWishTooltip, true)
    end
    AltStableConfig.professionsWishTooltip = nil

    -- Who can craft an item, on its tooltip (#590): on unless turned off.
    local oc = T.OptCraftersTooltip
    check("the crafters tooltip option shows checked by default", oc and oc:GetChecked())
    if oc then
        oc:SetChecked(false); oc:GetScript("OnClick")(oc)
        eq("  turned off, it is saved off", AltStableConfig.professionsCraftersTooltip, false)
        oc:SetChecked(true); oc:GetScript("OnClick")(oc)
        eq("  and back on", AltStableConfig.professionsCraftersTooltip, true)
    end
    AltStableConfig.professionsCraftersTooltip = nil

    -- A recipe's station, tools and description in the Recipe Book (#642): on unless turned off.
    local on = T.OptRecipeNeeds
    check("the recipe needs option shows checked by default", on and on:GetChecked())
    if on then
        on:SetChecked(false); on:GetScript("OnClick")(on)
        eq("  turned off, it is saved off", AltStableConfig.professionsRecipeNeeds, false)
        on:SetChecked(true); on:GetScript("OnClick")(on)
        eq("  and back on", AltStableConfig.professionsRecipeNeeds, true)
    end
    AltStableConfig.professionsRecipeNeeds = nil

    AltStableDB = savedDB
    AltStableConfig.sheetSort = nil
    T.ForgetSessionSorts()
    Open("summary")
    AltStable.RefreshSheet()
end

------------------------------------------------------------
-- Realm groups can be switched off: one list, sorted as a whole
------------------------------------------------------------

do
    local T = AltStable._test
    AltStable.EnsureSheetVisible()
    local savedDB = AltStableDB
    AltStableDB = {
        a = { guid = "a", name = "Alpha", realm = "Forever Hardcore", level = 10 },
        b = { guid = "b", name = "Beta",  realm = "Forever PvP",      level = 30 },
        c = { guid = "c", name = "Gamma", realm = "Forever Hardcore", level = 20 },
    }
    AltStableConfig.sheetSort = nil
    T.ForgetSessionSorts()
    AltStable.RefreshSheet()

    local function Shape()
        local out = {}
        for _, it in ipairs(T.DisplayList()) do
            out[#out + 1] = it.kind == "group" and ("[" .. it.ruleset .. "]") or it.data.guid
        end
        return table.concat(out, ",")
    end

    local function Fields()
        local cols = T.ColumnLayout()
        local out = {}
        for i = 1, math.min(4, #cols) do out[i] = cols[i].field end
        return table.concat(out, ",")
    end
    local function RulesetCells()
        local cols, _, _, rows = T.ColumnLayout()
        local at
        for i, c in ipairs(cols) do if c.field == "ruleset" then at = i end end
        local out = {}
        for r = 1, 2 do   -- the stub body has no height: two rows render
            local text = rows[r] and rows[r].cells[at] and rows[r].cells[at]:GetText() or ""
            out[#out + 1] = (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        end
        return table.concat(out, ",")
    end

    eq("grouped by default: each ruleset under its header", Shape(), "[PvP],b,[Hardcore],c,a")
    eq("  and no Ruleset column: the header says where they are", Fields(), "class,race,level,ilvl")

    -- The General page's grouping selector: a click on one of its four.
    local function Pick(id)
        for _, b in ipairs(T.OptGroupBtns) do
            if b.mode.id == id then return b:GetScript("OnClick")(b) end
        end
        error("no grouping button " .. id)
    end
    eq("the selector shows Ruleset by default", T.OptGroupMode(), "ruleset")
    Pick("none")
    eq("None saves the ruleset groups off", AltStableConfig.sheetGroupByRealm, false)
    eq("  and the faction groups off", AltStableConfig.sheetGroupByFaction, false)
    eq("  and the sheet is one list in level order, realms interleaved", Shape(), "b,c,a")
    eq("  with a Ruleset column after Race instead", Fields(), "class,race,ruleset,level")
    eq("  showing each character's ruleset", RulesetCells(), "PvP,HC")
    eq("  named in full for the tooltip", AltStable.RulesetName("Forever Hardcore"), "Hardcore")

    -- A collapsed realm hides nobody once the groups are gone.
    AltStableConfig.sheetGroupByRealm = true
    AltStable.RefreshSheet()
    AltStable.ToggleGroup("Hardcore")
    eq("a collapsed ruleset keeps only its header", Shape(), "[PvP],b,[Hardcore]")
    Pick("none")
    eq("off, every character is listed", Shape(), "b,c,a")

    Pick("ruleset")
    eq("back on, the groups return, the collapse kept", Shape(), "[PvP],b,[Hardcore]")
    eq("  and the Ruleset column goes", Fields(), "class,race,level,ilvl")
    AltStable.ToggleGroup("Hardcore")

    -- Switched FROM the Options tab, which has no columns: a refresh there
    -- threw (ipairs on its nil fields) on every Options checkbox that
    -- refreshes the sheet - this one, the Roster's pets and enchants.
    local nav = {}
    for _, b in ipairs(T.sidebarBtns or {}) do nav[b.sectionId] = b end
    nav.options:GetScript("OnClick")(nav.options)
    local ok, err = pcall(Pick, "none")
    check("a refresh on the Options tab is no error", ok, tostring(err))
    nav.summary:GetScript("OnClick")(nav.summary)
    eq("  and back on the table, the Ruleset column is there", Fields(), "class,race,ruleset,level")
    AltStableConfig.sheetGroupByRealm = true

    AltStableDB = savedDB
    AltStable.RefreshSheet()
end

------------------------------------------------------------
-- Faction groups: alone, or one group per ruleset and faction
------------------------------------------------------------

do
    local T = AltStable._test
    AltStable.EnsureSheetVisible()
    local savedDB = AltStableDB
    AltStableDB = {
        a = { guid = "a", name = "Alpha", realm = "Forever Hardcore", level = 10, faction = "Alliance" },
        b = { guid = "b", name = "Beta",  realm = "Forever PvP",      level = 30, faction = "Horde" },
        c = { guid = "c", name = "Gamma", realm = "Forever Hardcore", level = 20, faction = "Horde" },
        d = { guid = "d", name = "Delta", realm = "Forever PvP",      level = 5 },   -- before factions were stored
    }
    AltStableConfig.sheetSort = nil
    AltStableConfig.sheetGroupByRealm = true
    AltStableConfig.sheetGroupByFaction = nil
    T.ForgetSessionSorts()
    AltStable.RefreshSheet()

    local function Shape()
        local out = {}
        for _, it in ipairs(T.DisplayList()) do
            if it.kind == "group" then
                out[#out + 1] = "[" .. (it.ruleset or "") .. "/" .. (it.faction or "") .. "]"
            else
                out[#out + 1] = it.data.guid
            end
        end
        return table.concat(out, ",")
    end
    local function Fields()
        local cols = T.ColumnLayout()
        local out = {}
        for i = 1, math.min(4, #cols) do out[i] = cols[i].field end
        return table.concat(out, ",")
    end
    local function Plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

    -- The General page's grouping selector: a click on one of its four.
    local function Pick(id)
        for _, b in ipairs(T.OptGroupBtns) do
            if b.mode.id == id then return b:GetScript("OnClick")(b) end
        end
        error("no grouping button " .. id)
    end
    check("Options has the grouping selector", T.OptGroupBtns ~= nil)
    eq("  on Ruleset when faction grouping was never set", T.OptGroupMode(), "ruleset")
    eq("by ruleset only, as before", Shape(), "[PvP/],b,d,[Hardcore/],c,a")
    eq("  each group keyed by its ruleset", T.DisplayList()[1].key, "PvP")

    Pick("both")
    eq("Ruleset & faction saves faction grouping", AltStableConfig.sheetGroupByFaction, true)
    eq("  and keeps the ruleset groups", AltStableConfig.sheetGroupByRealm, true)
    eq("  and both: one group per ruleset and faction, in sort order", Shape(),
       "[PvP/Horde],b,[Hardcore/Horde],c,[Hardcore/Alliance],a,[PvP/Unknown],d")
    eq("  the ruleset groups still say where: no Ruleset column", Fields(), "class,race,level,ilvl")

    Pick("faction")
    eq("by faction alone: across rulesets", Shape(), "[/Horde],b,c,[/Alliance],a,[/Unknown],d")
    eq("  with the Ruleset column, since no header names it", Fields(), "class,race,ruleset,level")

    -- A collapse is the group's own.
    AltStable.ToggleGroup("Horde")
    eq("a collapsed faction keeps only its header", Shape(), "[/Horde],[/Alliance],a,[/Unknown],d")
    Pick("both")
    eq("  and is not a ruleset and faction group's", Shape(),
       "[PvP/Horde],b,[Hardcore/Horde],c,[Hardcore/Alliance],a,[PvP/Unknown],d")
    AltStable.ToggleGroup("Horde")

    -- The header: faction, then ruleset, the faction in the client's own words.
    local row = AltStable.CreateFrozenRow(UIParent, 20, 160)
    local item = T.DisplayList()[1]
    AltStable.RenderFrozenGroupRow(row, item)
    eq("the header names both, faction first", Plain(row.nameLabel:GetText()), "Horde · PvP")
    WoW.tooltipLines = {}
    row.nameTipBtn:GetScript("OnEnter")()
    eq("  its tooltip names the server", Plain(WoW.tooltipLines[2] or ""), "Server: Forever PvP")
    row.collapseBtn:GetScript("OnClick")()
    eq("  and its button collapses that group", Shape(),
       "[PvP/Horde],[Hardcore/Horde],c,[Hardcore/Alliance],a,[PvP/Unknown],d")
    row.collapseBtn:GetScript("OnClick")()
    _G.FACTION_ALLIANCE = "Allianz"
    eq("the client's localized faction name", Plain(AltStable.GroupLabel({ faction = "Alliance" })), "Allianz")
    _G.FACTION_ALLIANCE = nil
    eq("  else the tag", Plain(AltStable.GroupLabel({ faction = "Alliance" })), "Alliance")
    _G.FACTION_ALLIANCE = "Alliance"
    local names = {}
    for _, r in ipairs({ "Normal", "PvP", "RP", "RPPvP", "Hardcore", "Unknown" }) do
        names[#names + 1] = Plain(AltStable.GroupLabel({ ruleset = r }))
    end
    eq("the ruleset headers", table.concat(names, ","), "Normal,PvP,RP,RP-PvP,Hardcore,Unknown")

    -- A ruleset group holds all its realms, and the tooltip names them.
    Pick("ruleset")
    AltStableDB.e = { guid = "e", name = "Echo", realm = "Another PvP", level = 1 }
    AltStable.RefreshSheet()
    eq("two PvP realms are one PvP group", Shape(), "[PvP/],b,d,e,[Hardcore/],c,a")
    AltStable.RenderFrozenGroupRow(row, T.DisplayList()[1])
    WoW.tooltipLines = {}
    row.nameTipBtn:GetScript("OnEnter")()
    eq("  its tooltip names both servers", Plain(WoW.tooltipLines[2] or ""), "Servers: Another PvP, Forever PvP")
    AltStableDB.e = nil
    AltStable.RefreshSheet()

    -- A faction header names no server; a character row on the same pooled row
    -- shows the character again.
    AltStable.RenderFrozenGroupRow(row, { kind = "group", key = "Horde", faction = "Horde", count = 1 })
    WoW.tooltipLines = {}
    row.nameTipBtn:GetScript("OnEnter")()
    eq("a faction header has no tooltip", #WoW.tooltipLines, 0)
    AltStable.RenderFrozenGroupRow(row, T.DisplayList()[1])
    AltStable.RenderFrozenCharRow(row, AltStableDB.b, 1)
    WoW.tooltipLines = {}
    row.nameTipBtn:GetScript("OnEnter")()
    eq("  a character row after a header shows the character", Plain(WoW.tooltipLines[1] or ""), "Beta")
    row.nameTipBtn:GetScript("OnLeave")()
    AltStable.RenderFrozenGroupRow(row, T.DisplayList()[1])
    AltStable.RenderFrozenFillerRow(row, 2)
    WoW.tooltipLines = {}
    row.nameTipBtn:GetScript("OnEnter")()
    eq("  and a filler row after a header shows nothing", #WoW.tooltipLines, 0)

    Pick("ruleset")
    eq("back to Ruleset: by ruleset only", Shape(), "[PvP/],b,d,[Hardcore/],c,a")

    -- The selector itself: four choices, the chosen one lit, a line saying
    -- what it does, and a setting changed elsewhere shown when Options opens.
    local labels = {}
    for i, b in ipairs(T.OptGroupBtns) do labels[i] = b.lbl:GetText() end
    eq("four choices, in order", table.concat(labels, ","), "None,Ruleset,Faction,Ruleset & faction")
    eq("the grouping selector is on General", T.OptGroupBtns[1]:GetParent(), T.OptPages.general)
    local ar, ag, ab = AltStable.GetAccentRGB()
    local function Lit()
        local out = {}
        for _, b in ipairs(T.OptGroupBtns) do
            local c = b.lbl._textColor
            if c and c[1] == ar and c[2] == ag and c[3] == ab then out[#out + 1] = b.mode.id end
        end
        return table.concat(out, ",")
    end
    for _, id in ipairs({ "none", "ruleset", "faction", "both" }) do
        Pick(id)
        eq("  " .. id .. ": that one lit, alone", Lit(), id)
    end
    Pick("none")
    check("  None's line names the Ruleset column", (T.OptGroupHint:GetText() or ""):find("Ruleset column") ~= nil)
    Pick("ruleset")
    check("  Ruleset's says to hover for servers", (T.OptGroupHint:GetText() or ""):find("hover") ~= nil)
    AltStableConfig.sheetGroupByRealm, AltStableConfig.sheetGroupByFaction = false, true
    T.optionsPanel:GetScript("OnShow")(T.optionsPanel)
    eq("  a setting changed elsewhere shows when Options opens", T.OptGroupMode(), "faction")
    eq("  lit as well", Lit(), "faction")
    AltStableConfig.sheetGroupByRealm = true

    AltStableConfig.sheetGroupByFaction = nil
    AltStableDB = savedDB
    AltStable.RefreshSheet()
end

------------------------------------------------------------
-- Syncing settings with your other accounts: off unless ticked
------------------------------------------------------------
-- #403: the Item tooltips settings - main box, layout, what matches - and the
-- preview beside them, drawn by the real tooltip code from a fixed example.
do
    local F = AltStable._test.OptTooltipFilter
    check("Options has the item tooltip controls", F ~= nil and F.faction ~= nil and F.ruleset ~= nil
          and F.radios ~= nil and F.tip ~= nil)
    if F then
        local held = { AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipSameRuleset,
                       AltStableConfig.tooltipIgnore, AltStableConfig.tooltipScope,
                       AltStableConfig.warbandItemTooltips }
        local D = " \194\183 "
        local function has(t, s) return t:find(s, 1, true) ~= nil end
        local function pick(i) F.radios[i]:GetScript("OnClick")(F.radios[i]); return F.tipText() end

        AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipSameRuleset = nil, nil
        AltStableConfig.tooltipScope, AltStableConfig.warbandItemTooltips = nil, true
        F.main:SetChecked(true)
        F.refresh()
        check("  both match boxes off unless chosen", F.faction._getter() == false and F.ruleset._getter() == false)
        eq("  three layouts", #F.radios, 3)
        check("  Separate groups is the default", F.radios[2]:GetChecked() and not F.radios[1]:GetChecked())
        F.faction:SetChecked(true); F.faction:GetScript("OnClick")(F.faction)
        eq("  ticking Faction saves it", AltStableConfig.tooltipSameFaction, true)
        eq("    and leaves Ruleset alone", AltStableConfig.tooltipSameRuleset, nil)
        F.ruleset:SetChecked(true); F.ruleset:GetScript("OnClick")(F.ruleset)
        eq("  Ruleset is its own box", AltStableConfig.tooltipSameRuleset, true)

        -- The owner's acceptance check: Faction and Ruleset ticked, each layout.
        local t = pick(1)
        eq("One list saves \"all\"", AltStableConfig.tooltipScope, "all")
        check("  the preview lists all three together, Total 60",
              has(t, "Jaina Proudmoore|21") and has(t, "Sylvanas Windrunner|20") and has(t, "Cairne Bloodhoof|19")
              and has(t, "Total:|60") and not has(t, "Other faction"), t)
        check("  the match boxes are kept but unused",
              AltStableConfig.tooltipSameFaction == true and not F.faction:IsEnabled() and not F.ruleset:IsEnabled())
        check("    and the help says so", has(F.matchHelp:GetText() or "", "Not used by One list"), F.matchHelp:GetText())

        t = pick(2)
        eq("Separate groups saves \"both\"", AltStableConfig.tooltipScope, "both")
        check("  Alliance" .. D .. "PvE with Jaina's 21", has(t, "Alliance" .. D .. "PvE|21") and has(t, "Jaina Proudmoore|21"), t)
        check("  then Other faction" .. D .. "Horde with 39: 20 and 19",
              has(t, "Other faction" .. D .. "Horde|39") and has(t, "Sylvanas Windrunner|20") and has(t, "Cairne Bloodhoof|19"), t)
        check("  untagged, the heading says why", not has(t, "(Horde)"), t)
        check("  lore names, not a player's characters", not has(t, "Karvel") and not has(t, "Kaldenira"), t)
        eq("  the example character's line", F.who:GetText(), "Jaina Proudmoore \194\183 Alliance \194\183 PvE")
        check("  and the Total last, 60", has(t, "Total|60") and t:find("Total|60", 1, true) > t:find("Horde|39", 1, true), t)
        check("  the boxes are back in use", F.faction:IsEnabled() and F.ruleset:IsEnabled())
        check("    still ticked", F.faction:GetChecked() and F.ruleset:GetChecked())

        t = pick(3)
        eq("Summarize saves \"side\"", AltStableConfig.tooltipScope, "side")
        check("  Jaina's 21 and one muted line for the rest, Total 60",
              has(t, "Jaina Proudmoore|21") and has(t, "+39 on Horde characters") and has(t, "Total:|60")
              and not has(t, "Sylvanas"), t)

        -- Sort characters: by name unless chosen (Cairne 19 before Sylvanas 20),
        -- by count puts whoever holds the most first.
        pick(2)
        local heldSort = AltStableConfig.tooltipSort
        AltStableConfig.tooltipSort = nil
        F.refresh()
        t = F.tipText()
        eq("two sort choices", #F.sortRadios, 2)
        check("  by name unless chosen", F.sortRadios[1]:GetChecked() and not F.sortRadios[2]:GetChecked())
        check("    Cairne before Sylvanas", t:find("Cairne", 1, true) < t:find("Sylvanas", 1, true), t)
        F.sortRadios[2]:GetScript("OnClick")(F.sortRadios[2])
        eq("  By count saves \"count\"", AltStableConfig.tooltipSort, "count")
        t = F.tipText()
        check("    Sylvanas' 20 before Cairne's 19", t:find("Sylvanas", 1, true) < t:find("Cairne", 1, true), t)
        F.sortRadios[1]:GetScript("OnClick")(F.sortRadios[1])
        eq("  By name saves \"name\"", AltStableConfig.tooltipSort, "name")
        AltStableConfig.tooltipSort = heldSort
        F.refresh()

        -- The main box off: the ordinary tooltip only, so the player sees what
        -- AltStable adds; the order greys out (the layout is the recipes' too, #780).
        F.main:SetChecked(false); F.main:GetScript("OnClick")(F.main)
        t = F.tipText()
        check("main box off: the item's own lines, no counts",
              has(t, "Ice Cold Milk") and has(t, "Sell Price") and not has(t, "Total") and not has(t, "Jaina"), t)
        check("  the order can't be chosen: it is the counts' alone", not F.sortRadios[1]:IsEnabled())
        F.main:SetChecked(true); F.main:GetScript("OnClick")(F.main)

        -- Beside the controls when the page is wide, below them when narrow.
        F.page:SetWidth(900); F.layout()
        eq("a wide page: the preview on the right", F.preview.wide, true)
        F.page:SetWidth(480); F.layout()
        eq("a narrow one: below the controls", F.preview.wide, false)

        -- The items with no counts.
        AltStableConfig.tooltipIgnore = nil
        F.refresh()
        check("no items left out: the line says how",
              has(F.ignored:GetText() or "", "/alts tooltip ignore"), F.ignored:GetText())
        AltStableConfig.tooltipIgnore = { [6948] = true }
        F.refresh()
        check("  an item left out is named", has(F.ignored:GetText() or "", "No counts for: "), F.ignored:GetText())
        -- #404 review: the rows below sit at fixed offsets, so a long list is cut.
        AltStableConfig.tooltipIgnore = {}
        for id = 1, 9 do AltStableConfig.tooltipIgnore[id] = true end
        F.refresh()
        local txt = F.ignored:GetText() or ""
        check("  a long list shows three and \"+6 more\"", has(txt, "+6 more") and select(2, txt:gsub(", ", "")) == 3, txt)

        AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipSameRuleset, AltStableConfig.tooltipIgnore,
            AltStableConfig.tooltipScope, AltStableConfig.warbandItemTooltips = held[1], held[2], held[3], held[4], held[5]
        F.refresh()
    end
end

-- #304: the item-tooltip counts box in Options shows the setting in effect.
do
    local T = AltStable._test
    local cb = T.OptItemCounts
    check("Options has the item-tooltip counts box", cb ~= nil)
    if cb then
        local held = AltStableConfig.warbandItemTooltips
        WoW.loaded = WoW.loaded or {}
        AltStableConfig.warbandItemTooltips = nil
        check("  never chosen and nothing else loaded: shown on", cb._getter() == true)
        WoW.loaded.Syndicator = true
        check("  never chosen with Syndicator loaded: shown off", cb._getter() == false)
        cb:SetChecked(true); cb:GetScript("OnClick")(cb)
        eq("  ticking it saves the player's own choice", AltStableConfig.warbandItemTooltips, true)
        check("  which wins over Syndicator", cb._getter() == true)
        cb:SetChecked(false); cb:GetScript("OnClick")(cb)
        eq("  unticking saves false", AltStableConfig.warbandItemTooltips, false)
        WoW.loaded.Syndicator = nil
        check("  and false stays off with nothing else loaded", cb._getter() == false)
        AltStableConfig.warbandItemTooltips = held
    end
    -- #493: "Only while Shift is held", under it.
    local sh = T.OptTooltipShift
    check("Options has the Shift-only box", sh ~= nil)
    if sh then
        local heldShift = AltStableConfig.tooltipCountsShift
        AltStableConfig.tooltipCountsShift = nil
        check("  off by default", sh._getter() == false)
        sh:SetChecked(true); sh:GetScript("OnClick")(sh)
        eq("  ticking it saves it", AltStableConfig.tooltipCountsShift, true)
        check("  and shows it ticked", sh._getter() == true)
        sh:SetChecked(false); sh:GetScript("OnClick")(sh)
        eq("  unticking saves false", AltStableConfig.tooltipCountsShift, false)
        eq("  it hangs under the counts box", sh.parentRow, cb)
        AltStableConfig.tooltipCountsShift = heldShift
    end
end

-- The drawers' door to the sheet's own tabs (#445, #442).
do
    local T = AltStable._test
    local f = T.frame
    if f:IsShown() then f:Hide() end
    eq("an unknown tab: nothing", AltStable._OpenSection("nope"), false)
    eq("a view of a tab (Cooldowns): not a door", AltStable._OpenSection("cooldowns"), false)
    check("  the sheet left shut", not f:IsShown())
    eq("Skills: opened", AltStable._OpenSection("skills"), true)
    AltStable.FinishOpenAnimation()
    check("  the sheet up", f:IsShown())
    eq("  on Skills", T.ActiveSection().id, "skills")
    eq("Account Summary: switched to", AltStable._OpenSection("summary"), true)
    AltStable.FinishWindowAnimation()
    eq("  on it", T.ActiveSection().id, "summary")
    local w0 = f:GetWidth()
    f:SetSize(300, 300)   -- the window changed under it (the drawer's sidebar)
    eq("  again, already up: stays", AltStable._OpenSection("summary"), true)
    eq("  still on it", T.ActiveSection().id, "summary")
    eq("  laid out again for the window as it is", f:GetWidth(), w0)
    f:Hide()
    -- From a Blizzard window's tab, floating: the game UI kept up while the
    -- sheet shows, or the presentation hides that window (Codex on #592).
    local seen
    local heldEnsure = AltStable.EnsureSheetVisible
    AltStable.EnsureSheetVisible = function() seen = AltStable._keepGameUIOnOpen; return heldEnsure() end
    AltStable._OpenSection("summary", { keepGameUI = true })
    eq("opened with keepGameUI: the game UI kept while it shows", seen, true)
    eq("  the flag cleared after", AltStable._keepGameUIOnOpen, nil)
    f:Hide()
    AltStable._OpenSection("summary")
    eq("  without it: not kept", seen, nil)
    AltStable.EnsureSheetVisible = heldEnsure
    f:Hide()
end

-- #446, #445, #442: a tab on each game window, each on unless switched off,
-- applied at once to that window.
do
    local rows = AltStable._test.OptDrawerTabs or {}
    local want = {
        { key = "bank", setting = "drawerBank", label = "Warband tab at the bank" },
        { key = "character", setting = "drawerCharacter", label = "Account Summary tab on the character window" },
        { key = "profession", setting = "drawerProfession", label = "Skills tab on the profession window" },
        { key = "legacy", setting = "drawerLegacy", label = "Legacy Challenges tab on the Legacy window" },
    }
    local settingOf = {}
    for _, w in ipairs(want) do settingOf[w.key] = w.setting end
    local heldDrawers = AltStable.Drawers
    local applied = {}
    AltStable.Drawers = { Apply = function(k) applied[#applied + 1] = k .. "=" .. tostring(AltStableConfig[settingOf[k]]) end }
    local prevY
    for _, w in ipairs(want) do
        local cb = rows[w.key]
        check("Options has the " .. w.key .. " window's tab box", cb ~= nil)
        if cb then
            local held = AltStableConfig[w.setting]
            AltStableConfig[w.setting] = nil
            check("  never chosen: on", cb._getter() == true)
            eq("  its label", cb.label:GetText(), w.label)
            check("  says what off does", (cb.desc and cb.desc:GetText() or ""):find("Off: no tab and no drawer%.$") ~= nil)
            applied = {}
            cb:SetChecked(false); cb:GetScript("OnClick")(cb)
            eq("  unticking saves false", AltStableConfig[w.setting], false)
            eq("  and applies it to its window, at once", applied[1], w.key .. "=false")
            cb:SetChecked(true); cb:GetScript("OnClick")(cb)
            eq("  ticking saves true", AltStableConfig[w.setting], true)
            eq("  and applies it", applied[2], w.key .. "=true")
            local _, _, _, _, cy = cb:GetPoint(1)
            if prevY then check("  under the one before", cy < prevY, tostring(cy)) end
            prevY = cy
            AltStableConfig[w.setting] = held
        end
    end
    AltStable.Drawers = nil
    local cb = rows.bank
    if cb then
        cb:SetChecked(false); cb:GetScript("OnClick")(cb)
        eq("the drawers not loaded: saved all the same", AltStableConfig.drawerBank, false)
        AltStableConfig.drawerBank = nil
    end
    AltStable.Drawers = heldDrawers
end

-- The missing-enchant level (#534): auditMinLevel, which had no control
-- since AltTracker's options went. The Armory's gold "-" and its Audit tab
-- start from it; the default is the level cap.
do
    local oa = AltStable._test.OptAuditLevel
    check("Options has the missing-enchant level slider", oa ~= nil)
    if oa then
        local sl = oa.slider
        local cap = AltStable.AuditLevelCap()
        local lo, hi = sl:GetMinMaxValues()
        eq("  from 2, as the audit's floor is", lo, 2)
        eq("  to the level cap", hi, cap)
        local held = AltStableConfig.auditMinLevel
        AltStableConfig.auditMinLevel = nil
        sl:GetScript("OnShow")(sl)
        eq("  unset, it shows the cap", sl:GetValue(), cap)
        local heldRefresh, refreshed = AltStable.RefreshSheet, 0
        AltStable.RefreshSheet = function() refreshed = refreshed + 1 end
        sl:SetValue(20.4)
        eq("moved: saved at once, whole", AltStableConfig.auditMinLevel, 20)
        check("  and the open tab redrawn", refreshed > 0)
        eq("  which the Armory reads", AltStable.AuditLevel(), 20)
        AltStableConfig.auditMinLevel = 1
        eq("a saved 1 reads as 2, the audit's floor", AltStable.AuditLevel(), 2)
        oa.reset:GetScript("OnClick")(oa.reset)
        eq("Reset: the level cap", AltStableConfig.auditMinLevel, cap)
        eq("  the slider back at it", sl:GetValue(), cap)
        AltStable.RefreshSheet = heldRefresh
        AltStableConfig.auditMinLevel = held
        check("  its line says what it does", (oa.hint:GetText() or ""):find("Audit", 1, true) ~= nil,
              oa.hint:GetText())
    end
end

-- The Backing slider (#639): applied as it moves, repainting the sheet's
-- backing and header bands at once; not in the settings sync.
do
    local ob = AltStable._test.OptBacking
    check("Options has the Backing slider", ob ~= nil)
    if ob then
        local sl = ob.slider
        AltStableConfig.backingOpacity = nil
        sl:GetScript("OnShow")(sl)
        check("  it shows the default", math.abs(sl:GetValue() - 0.95) < 1e-9, tostring(sl:GetValue()))
        eq("  in figures too, with no hover (#702)", ob.value:GetText(), "95%")
        check("  its hint says what a low value costs", (ob.hint:GetText() or ""):find("harder", 1, true) ~= nil)
        sl:SetValue(0.6)
        eq("  the figure follows", ob.value:GetText(), "60%")
        check("moved: saved at once", math.abs((AltStableConfig.backingOpacity or 0) - 0.6) < 1e-9)
        check("  the sheet's backing repainted", math.abs(AltStable._dataBG._colorTexture[4] - 0.6) < 1e-9)
        check("  its header bands too", math.abs(AltStable._test.headerBG._colorTexture[4] - 0.6) < 1e-9
              and math.abs(AltStable._test.frozenHeaderBG._colorTexture[4] - 0.6) < 1e-9)
        AltStableConfig.backingOpacity = 0.75
        local heldSet, writes = AltStable.SetConfigValue, 0
        AltStable.SetConfigValue = function(...) writes = writes + 1; return heldSet(...) end
        sl:GetScript("OnShow")(sl)
        AltStable.SetConfigValue = heldSet
        check("shown again: the saved value", math.abs(sl:GetValue() - 0.75) < 1e-9)
        eq("  and showing it writes nothing", writes, 0)
        ob.reset:GetScript("OnClick")(ob.reset)
        eq("Reset: the default, saved as nothing", AltStableConfig.backingOpacity, nil)
        check("  the slider back at it", math.abs(sl:GetValue() - 0.95) < 1e-9)
        eq("  and the figure", ob.value:GetText(), "95%")
        check("  the backing too", math.abs(AltStable._dataBG._colorTexture[4] - 0.95) < 1e-9)
        check("a glass skin: the slider can be used", sl._enabled ~= false)
        -- The footer's right-hand total clears the resize grip (#222).
        local tb = AltStable._test.frame.totalsBar
        local _, _, _, rx = tb.right:GetPoint(1)
        local grip = AltStable._test.frame.resizeGrip
        local gw = grip and grip:GetWidth() or 0
        local _, _, _, gx = grip:GetPoint(1)
        check("the footer's total clears the grip", rx and gx and -rx >= gw - gx + 4,
              tostring(rx) .. " vs grip " .. tostring(gw) .. " at " .. tostring(gx))
        -- Under the flat skin: greyed out, saying why.
        local heldGlass, heldOB = AltStable.SkinIsGlass, AltStable._test.OptBacking
        AltStable.SkinIsGlass = function() return false end
        local y = AltStable.BuildBackingOption(CreateFrame("Frame", nil, UIParent), 10, -100)
        local flat = AltStable._test.OptBacking
        AltStable.SkinIsGlass, AltStable._test.OptBacking = heldGlass, heldOB
        eq("the row takes its room", y, -148)
        check("flat: the slider can't be used", flat.slider._enabled == false)
        check("  nor Reset", flat.reset._enabled == false)
        check("  and the hint says why", (flat.hint:GetText() or ""):find("flat skin", 1, true) ~= nil)
    end
end

-- The scale slider applies on release, not while dragged: it sits inside the
-- window it scales, and each step moved it out from under the cursor
-- (owner, 2026-12-01).
do
    local sl = AltStable._test.optScaleSlider
    check("Options has the scale slider", sl ~= nil)
    if sl then
        local held = AltStableConfig.scale
        local applied = {}
        local heldSet = AltStable.SetScale
        AltStable.SetScale = function(v) applied[#applied + 1] = v; AltStableConfig.scale = v end
        AltStableConfig.scale = 1.0
        sl:GetScript("OnMouseDown")(sl, "LeftButton")
        sl:SetValue(0.95); sl:SetValue(0.9)
        sl:GetScript("OnMouseUp")(sl, "RightButton")   -- another button mid-drag (Codex on #594)
        eq("dragged: nothing applied while it moves", #applied, 0)
        sl:SetValue(0.87)   -- a drag lands between steps
        eq("  nor after another button's release: still the drag", #applied, 0)
        sl:GetScript("OnMouseUp")(sl, "LeftButton")
        eq("  released: applied once", #applied, 1)
        check("  at the value it was let go on, to the step", math.abs((applied[1] or 0) - 0.85) < 1e-9, tostring(applied[1]))
        sl:GetScript("OnMouseUp")(sl, "LeftButton")
        eq("  a second release: nothing more", #applied, 1)
        sl:SetValue(1.1)
        eq("the wheel or the keys (no drag): applied at once", #applied, 2)
        check("  rounded to the step", math.abs(applied[2] - 1.1) < 1e-9, tostring(applied[2]))
        sl:GetScript("OnMouseDown")(sl, "RightButton")
        sl:SetValue(1.0)
        eq("  a right button isn't a drag", #applied, 3)
        sl:GetScript("OnMouseDown")(sl, "LeftButton")
        sl:SetValue(0.8)
        sl:GetScript("OnHide")(sl)
        eq("closed mid-drag: the value kept", #applied, 4)
        check("  that value", math.abs(applied[4] - 0.8) < 1e-9, tostring(applied[4]))
        sl:GetScript("OnHide")(sl)
        eq("  hidden again: nothing", #applied, 4)
        AltStable.SetScale = heldSet
        AltStableConfig.scale = held
    end
end

-- #507: the gold history, on unless switched off; the footer's gold total
-- shows the gold tooltip.
do
    local cb = AltStable._test.OptGoldHistory
    check("Options has the gold history box", cb ~= nil)
    if cb then
        eq("  its label", cb.label:GetText(), "Show how your gold moves")
        local held = AltStableConfig.goldHistory
        AltStableConfig.goldHistory = nil
        check("  never chosen: on", cb._getter() == true)
        cb:SetChecked(false); cb:GetScript("OnClick")(cb)
        eq("  unticking saves false", AltStableConfig.goldHistory, false)
        cb:SetChecked(true); cb:GetScript("OnClick")(cb)
        eq("  ticking saves true", AltStableConfig.goldHistory, true)
        AltStableConfig.goldHistory = held
    end
    -- #600: this ruleset's gold only, off unless ticked; a tick repaints the
    -- data source (through the sheet's refresh).
    local br = AltStable._test.OptBrokerRested
    local heldRested = AltStableConfig.brokerRested
    AltStableConfig.brokerRested = nil
    eq("Options: rested XP in the broker tooltip is off by default", br._getter(), false)
    br:SetChecked(true); br:GetScript("OnClick")(br)
    eq("  ticked: saved", AltStableConfig.brokerRested, true)
    eq("  and shown ticked", br._getter(), true)
    AltStableConfig.brokerRested = heldRested
    local rs = AltStable._test.OptGoldRulesetOnly
    check("Options has the ruleset gold box", rs ~= nil)
    if rs then
        eq("  its label", rs.label:GetText(), "Count only this ruleset's gold")
        local held, realRefresh = AltStableConfig.goldRulesetOnly, AltStable.RefreshSheet
        AltStableConfig.goldRulesetOnly = nil
        check("  never chosen: off", rs._getter() == false)
        local refreshed = 0
        AltStable.RefreshSheet = function() refreshed = refreshed + 1 end
        rs:SetChecked(true); rs:GetScript("OnClick")(rs)
        eq("  ticking saves true", AltStableConfig.goldRulesetOnly, true)
        eq("  and refreshes, so the data source repaints", refreshed, 1)
        rs:SetChecked(false); rs:GetScript("OnClick")(rs)
        eq("  unticking saves false", AltStableConfig.goldRulesetOnly, false)
        AltStable.RefreshSheet = realRefresh
        AltStableConfig.goldRulesetOnly = held
    end
    local T = AltStable._test
    local hover = T.frame.totalsBar.goldHover
    check("the footer's gold total takes the hover", hover ~= nil and hover:IsMouseEnabled())
    if hover then
        check("  over the gold total", hover._allPoints == T.frame.totalsBar.right)
        check("  on the footer's content, which a plugin hides", hover:GetParent() == T.frame.totalsBar.core)
        local shown
        local real = AltStable.ShowGoldTooltip
        AltStable.ShowGoldTooltip = function(owner, anchor) shown = { owner = owner, anchor = anchor } end
        hover:GetScript("OnEnter")(hover)
        check("  hovering shows the gold tooltip, above it", shown and shown.owner == hover and shown.anchor == "ANCHOR_TOP")
        GameTooltip:SetOwner(hover); GameTooltip:Show()
        hover:GetScript("OnLeave")(hover)
        check("  leaving hides it", not GameTooltip:IsShown())
        AltStable.ShowGoldTooltip = real
    end
end

-- #603: live sync, off unless chosen and only with Battle.net sync; the sync's
-- chat lines, off unless chosen. Opening the sheet asks a stale own account.
do
    local T = AltStable._test
    local live, chat = T.OptLiveSync, T.OptSyncChat
    check("Options has the live sync box", live ~= nil)
    check("  and the sync chat box", chat ~= nil)
    if live and chat then
        eq("  live sync's label", live.label:GetText(), "Keep your online accounts in step during play")
        local held, heldBnet, heldChat = AltStableConfig.liveSync, AltStableConfig.bnetSync, AltStableConfig.syncChat
        AltStableConfig.liveSync, AltStableConfig.syncChat = nil, nil
        check("  live sync never chosen: off", live._getter() == false)
        check("  sync chat never chosen: off", chat._getter() == false)
        live:SetChecked(true); live:GetScript("OnClick")(live)
        eq("  ticking saves true", AltStableConfig.liveSync, true)
        check("  and the core reads it on", AltStable.LiveSyncOn())
        eq("  it hangs under the Battle.net box", live.parentRow, T.OptBnet)
        AltStableConfig.bnetSync = false
        T.OptBnet:SetChecked(false)
        T.optionsPanel.refreshDependents()
        check("  greyed out with Battle.net sync off", not live:IsEnabled())
        check("  and off then, whatever it says", not AltStable.LiveSyncOn())
        AltStableConfig.bnetSync = true
        T.OptBnet:SetChecked(true)
        T.optionsPanel.refreshDependents()
        check("  usable again with it on", live:IsEnabled())
        chat:SetChecked(true); chat:GetScript("OnClick")(chat)
        eq("  ticking sync chat saves true", AltStableConfig.syncChat, true)
        AltStableConfig.liveSync, AltStableConfig.bnetSync, AltStableConfig.syncChat = held, heldBnet, heldChat
        T.optionsPanel.refreshDependents()
    end
    local asked = 0
    local real = AltStable.LivePullIfStale
    AltStable.LivePullIfStale = function() asked = asked + 1; return 0 end
    T.frame:GetScript("OnShow")(T.frame)
    eq("opening the sheet runs the live sync's safety net", asked, 1)
    AltStable.LivePullIfStale = real
end

-- #312: mailbox items, on unless switched off.
do
    local cb = AltStable._test.OptWarbandMail
    check("Options has the mailbox items box", cb ~= nil)
    if cb then
        local held = AltStableConfig.warbandMail
        AltStableConfig.warbandMail = nil
        check("  never chosen: on", cb._getter() == true)
        cb:SetChecked(false); cb:GetScript("OnClick")(cb)
        eq("  unticking saves false", AltStableConfig.warbandMail, false)
        check("  and shows off", cb._getter() == false)
        cb:SetChecked(true); cb:GetScript("OnClick")(cb)
        eq("  ticking saves true", AltStableConfig.warbandMail, true)

        -- Opening Options shows it: it always opened unticked, the setting on.
        local panel = AltStable._test.optionsPanel
        AltStableConfig.warbandMail = nil
        cb:SetChecked(false)
        panel:GetScript("OnShow")(panel)
        check("  opening Options shows it ticked when on", cb:GetChecked() == true)
        AltStableConfig.warbandMail = false
        panel:GetScript("OnShow")(panel)
        check("  and unticked when off", not cb:GetChecked())
        AltStableConfig.warbandMail = held

        -- Every checkbox row shows its own setting on open, both ways.
        local rows = panel.checkRows or {}
        check("  every checkbox row is listed", #rows >= 20, tostring(#rows))
        for _, want in ipairs({ true, false }) do
            local wrong = 0
            for _, row in ipairs(rows) do
                row._realGetter = row._realGetter or row._getter
                row._getter = function() return want end
                row:SetChecked(not want)
            end
            panel:GetScript("OnShow")(panel)
            for _, row in ipairs(rows) do
                if (row:GetChecked() and true or false) ~= want then wrong = wrong + 1 end
            end
            eq("  every box opens " .. (want and "ticked" or "unticked") .. " from its setting", wrong, 0)
        end
        for _, row in ipairs(rows) do row._getter, row._realGetter = row._realGetter, nil end
        panel:GetScript("OnShow")(panel)
    end
end

do
    local T = AltStable._test
    local cb = T.OptSyncSettings
    local held = AltStableConfig.syncSettings
    AltStableConfig.syncSettings = nil
    check("settings sync shows off on a profile that never chose", cb._getter() == false)
    cb:SetChecked(true); cb:GetScript("OnClick")(cb)
    eq("ticking it saves it", AltStableConfig.syncSettings, true)
    check("  and it is on", AltStable.SettingsSyncOn())
    cb:SetChecked(false); cb:GetScript("OnClick")(cb)
    check("unticking it turns it off", not AltStable.SettingsSyncOn())
    -- Settings that arrive while Options is open show there at once.
    local wasShown = T.optionsPanel:IsShown()
    T.optionsPanel:Show()
    AltStableConfig.syncSettings = true
    AltStable.RefreshOptions()
    check("open Options shows what changed underneath it", cb:GetChecked() and true or false)
    if not wasShown then T.optionsPanel:Hide() end
    AltStableConfig.syncSettings = held

    -- A toast profession's box goes through the write path, where the sync
    -- stamps it - and as a copy, never an edit of the table it replaces.
    AltStableConfig.prefsStamps = nil
    local before = { Tailoring = true, Alchemy = true }
    AltStableConfig.toastProfessions = before
    local box = T.OptProfChecks.Tailoring
    box:SetChecked(false); box:GetScript("OnClick")(box)
    eq("unticking a toast profession saves it", AltStableConfig.toastProfessions.Tailoring, false)
    eq("  keeping the others", AltStableConfig.toastProfessions.Alchemy, true)
    check("  as a new table", AltStableConfig.toastProfessions ~= before and before.Tailoring == true)
    check("  and stamps the alerts", (AltStableConfig.prefsStamps or {}).alerts ~= nil)
    AltStableConfig.toastProfessions = before
end

------------------------------------------------------------
-- The World Buffs column and its picker (WorldBuffs.lua)
------------------------------------------------------------

do
    local T = AltStable._test
    local heldHidden, heldBuffs, heldStamps =
        AltStableConfig.sheetHiddenColumns, AltStableConfig.worldBuffs, AltStableConfig.prefsStamps
    AltStableConfig.sheetHiddenColumns, AltStableConfig.worldBuffs = {}, nil
    AltStable.EnsureSheetVisible()
    for _, b in ipairs(T.sidebarBtns) do
        if b.sectionId == "summary" then b:GetScript("OnClick")(b) end
    end
    local function Col()
        for _, c in ipairs((T.ColumnLayout())) do if c.field == "worldBuffs" then return c end end
    end
    check("World Buffs is off until chosen", Col() == nil)
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    check("  shown once ticked in Columns", Col() ~= nil)
    eq("  two buffs wide: Rallying Cry and the faction's own", Col() and Col().width, 128)
    local boxes = T.OptWorldBuffs
    check("Options has a box per buff", boxes and boxes.dragonslayer and boxes.sayge and true or false)
    eq("  the three asked for ticked", tostring(boxes.dragonslayer._getter()) .. tostring(boxes.warchief._getter())
        .. tostring(boxes.stormwind._getter()), "truetruetrue")
    check("  the others not", not boxes.songflower._getter() and not boxes.zandalar._getter())
    boxes.songflower:SetChecked(true); boxes.songflower:GetScript("OnClick")(boxes.songflower)
    eq("ticking one saves only it", AltStableConfig.worldBuffs.songflower, true)
    eq("  the untouched ones keep their default", AltStableConfig.worldBuffs.dragonslayer, nil)
    eq("  and the shown column widens at once", Col() and Col().width, 192)
    check("  stamped for the settings sync", (AltStableConfig.prefsStamps or {}).worldbuffs ~= nil)
    -- The countdown while the sheet is open: the played character's row is
    -- painted again when its cell changes, and moves when the column sorts.
    do
        local ME, store = UnitGUID("player"), AltStableDB
        local now = 1800000000
        local realTime = time
        time = function() return now end
        T.ResetWorldBuffs()
        AltStableDB = {
            [ME] = { guid = ME, name = "Runner", class = "MAGE", level = 9, lastUpdate = now,
                     worldBuffs = now .. ";22888:3000" },
            ["Player-9-1"] = { guid = "Player-9-1", name = "Still", class = "MAGE", level = 9, lastUpdate = now,
                               worldBuffs = now .. ";22888:2900" },
        }
        local function Cells()
            local out = {}
            local cols, _, _, rows = T.ColumnLayout()
            for _, row in ipairs(rows) do
                if row:IsShown() then
                    for i, c in ipairs(cols) do
                        local t = c.field == "worldBuffs" and row.cells[i]:GetText() or nil
                        t = t and t:match("|t (%d+m)")
                        if t then out[#out + 1] = t end
                    end
                end
            end
            return table.concat(out, " ")
        end
        local function Tick() T.BuffClock:GetScript("OnUpdate")(T.BuffClock, 1) end
        AltStable.RefreshSheet()
        for _, b in ipairs((select(2, T.ColumnLayout()))) do
            if b.col and b.col.field == "worldBuffs" then b:GetScript("OnClick")(b) end
        end
        -- The stub's viewport draws one character: the top one.
        eq("sorted by World Buffs, the longest on top", Cells(), "50m")
        Tick(); now = now + 60; Tick()
        eq("a minute on, the open sheet counted down", Cells(), "49m")
        now = now + 540; Tick()
        eq("  and past the other one, it moved below it", Cells(), "48m")

        -- Passing it by a second, with the same minutes on both.
        AltStableDB[ME].worldBuffs = now .. ";22888:2910"
        AltStable.RefreshSheet(); Tick()
        local function Top()
            local cols, _, _, rows = T.ColumnLayout()
            for _, row in ipairs(rows) do
                for i, c in ipairs(cols) do
                    local tip = c.field == "worldBuffs" and row:IsShown() and row.cellTips[i]
                    if tip and (row.cells[i]:GetText() or ""):find("|t 48m", 1, true) then return tip.buffsChar.name end
                end
            end
        end
        eq("ten seconds ahead: on top", Top(), "Runner")
        now = now + 11; Tick()
        eq("  a second behind, both at 48m: below", Top(), "Still")

        -- The order itself, as T.DisplayList has it (the characters' names, or
        -- the groups' keys).
        local function Order(kind)
            local out = {}
            for _, it in ipairs(T.DisplayList()) do
                if it.kind == kind then out[#out + 1] = kind == "group" and it.key or it.data.name end
            end
            return table.concat(out, ",")
        end
        local function ClickHeader()
            for _, b in ipairs((select(2, T.ColumnLayout()))) do
                if b.col and b.col.field == "worldBuffs" then b:GetScript("OnClick")(b) end
            end
        end
        -- Shortest first, and the shortest runs out: blanks go last.
        AltStableDB[ME].worldBuffs = now .. ";22888:100"
        ClickHeader(); Tick()
        eq("ascending: the shortest first", Order("char"), "Runner,Still")
        now = now + 101; Tick()
        eq("  run out, with no read: last", Order("char"), "Still,Runner")
        ClickHeader()

        -- A collapsed group still places its header by its first character.
        local heldRealm, heldFaction = AltStableConfig.sheetGroupByRealm, AltStableConfig.sheetGroupByFaction
        AltStableConfig.sheetGroupByRealm, AltStableConfig.sheetGroupByFaction = false, true
        AltStableDB[ME].faction, AltStableDB["Player-9-1"].faction = "Horde", "Alliance"
        AltStableDB[ME].worldBuffs = now .. ";22888:2910"
        AltStable.RefreshSheet()
        AltStable.ToggleGroup("Alliance"); Tick()
        eq("a group ahead of a collapsed one", Order("group"), "Horde,Alliance")
        now = now + 11; Tick()
        eq("  moves below it once passed", Order("group"), "Alliance,Horde")
        AltStable.ToggleGroup("Alliance")
        AltStableConfig.sheetGroupByRealm, AltStableConfig.sheetGroupByFaction = heldRealm, heldFaction

        time, AltStableDB = realTime, store
        T.ResetWorldBuffs()
        AltStable.RefreshSheet()
    end

    -- A dragged window that fitted the columns grows with them (#764); one
    -- that already scrolled sideways, or has room to spare, stays as dragged.
    local heldSizes = AltStableConfig.windowSizes
    -- `scrolls`: whether rows overflow, set by hand (the stub's scroll frame
    -- has one fixed size).
    local summary = T.ActiveSection()
    local function Fit(w, scrolls)
        AltStableConfig.sheetHiddenColumns, AltStableConfig.worldBuffs = {}, nil
        AltStableConfig.windowSizes = nil
        AltStable.RefreshSheet()
        local own = (T.ComputeContentSize())
        AltStableConfig.windowSizes = { summary = { own + w, 700 } }
        AltStable.RefreshSheet()
        summary.vScroll = scrolls or false
        return own
    end
    local function Dragged() return AltStableConfig.windowSizes.summary[1] end
    local own = Fit(20)
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    eq("a dragged window grows to fit a column ticked", Dragged(), own + 134)
    eq("  its height as dragged", AltStableConfig.windowSizes.summary[2], 700)
    eq("  exactly what the tab needs", Dragged(), (T.ComputeContentSize()))
    summary.vScroll = false
    boxes.songflower:SetChecked(true); boxes.songflower:GetScript("OnClick")(boxes.songflower)
    eq("  and to fit one more buff picked", Dragged(), own + 134 + 64)
    AltStable.SetColumnShown("summary", "worldBuffs", false)
    eq("  hiding the column keeps the size", Dragged(), own + 134 + 64)
    own = Fit(20, true)
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    eq("  with the vertical scrollbar's room when it shows", Dragged(), own + 134 + 14)
    own = Fit(10, true)
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    eq("  which counts in whether it fitted", Dragged(), own + 10)
    summary.vScroll = nil
    AltStable.RefreshSheet()
    eq("  as the tab was last laid out", summary.vScroll, _G.AltStableSheet._layoutNeedsVScroll)
    summary.vScroll = nil
    AltStable.SetWindowMaximized(true); AltStable.RefreshSheet()
    eq("  at its own size, not maximized", summary.vScroll, nil)
    AltStable.SetWindowMaximized(false)
    -- From another tab (the picks are in Options), by how it was last laid out.
    for _, b in ipairs(T.sidebarBtns) do
        if b.sectionId == "gear" then b:GetScript("OnClick")(b) end
    end
    local function Pick(on)
        boxes.songflower:SetChecked(on); boxes.songflower:GetScript("OnClick")(boxes.songflower)
    end
    summary.vScroll = false
    AltStableConfig.worldBuffs = nil
    AltStableConfig.windowSizes = { summary = { own, 700 } }
    AltStableConfig.sheetHiddenColumns = {}
    Pick(true)
    eq("a pick with the column hidden leaves the size alone", Dragged(), own)
    Pick(false)
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    eq("a tab that isn't open grows by the column", Dragged(), own + 134)
    Pick(true)
    eq("  and by the pick", Dragged(), own + 134 + 64)
    Pick(false)
    AltStableConfig.sheetHiddenColumns = {}
    AltStableConfig.windowSizes = { summary = { own + 100, 700 } }
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    eq("  spare width is used first", Dragged(), own + 134)
    AltStableConfig.sheetHiddenColumns, summary.vScroll = {}, true
    AltStableConfig.windowSizes = { summary = { own + 6, 700 } }
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    eq("  one its scrollbar already made scroll sideways stays", Dragged(), own + 6)
    for _, b in ipairs(T.sidebarBtns) do
        if b.sectionId == "summary" then b:GetScript("OnClick")(b) end
    end
    own = Fit(-30)
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    eq("one dragged narrower than its columns stays", Dragged(), own - 30)
    own = Fit(300)
    AltStable.SetColumnShown("summary", "worldBuffs", true)
    eq("one with room to spare stays", Dragged(), own + 300)
    AltStableConfig.windowSizes = heldSizes
    AltStableConfig.sheetHiddenColumns, AltStableConfig.worldBuffs, AltStableConfig.prefsStamps =
        heldHidden, heldBuffs, heldStamps
    AltStable.RefreshSheet()
end

------------------------------------------------------------
-- A tab switch glides to the new tab's size (#159)
------------------------------------------------------------

do
    local T = AltStable._test
    AltStable.EnsureSheetVisible()
    local f = T.frame
    local btnFor = {}
    for _, b in ipairs(T.sidebarBtns) do
        if b.sectionId then btnFor[b.sectionId] = b end
    end
    local function Open(id) btnFor[id]:GetScript("OnClick")(btnFor[id]) end
    local runner
    local function Running() runner = T.WindowAnimRunner(); return runner ~= nil and runner:GetScript("OnUpdate") ~= nil end
    local function Tick(dt) local fn = runner and runner:GetScript("OnUpdate"); if fn then fn(runner, dt) end end

    AltStableConfig.enableOpenAnimation = false
    local offRefreshes, offReal = 0, AltStable.RefreshSheet
    AltStable.RefreshSheet = function(...) offRefreshes = offRefreshes + 1; return offReal(...) end
    Open("gear"); local gearW = f:GetWidth()
    AltStable.RefreshSheet = offReal
    eq("with the animation off a switch is laid out once too", offRefreshes, 0)
    Open("summary"); local sumW = f:GetWidth()
    check("Summary and Gear are different widths (the case this is about)", gearW ~= sumW,
          tostring(sumW) .. " vs " .. tostring(gearW))
    check("with the animation off a switch makes no trip", not Running())

    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 50, -60)
    AltStableConfig.enableOpenAnimation = true
    -- The tab is built once, by the switch: not laid out again for the trip.
    local refreshes, realRefresh = 0, AltStable.RefreshSheet
    AltStable.RefreshSheet = function(...) refreshes = refreshes + 1; return realRefresh(...) end
    Open("gear")
    AltStable.RefreshSheet = realRefresh
    check("switching to a wider tab glides", Running())
    eq("  starting from the old width", f:GetWidth(), sumW)
    eq("  the tab laid out once, by the switch", refreshes, 0)
    Tick(0.1)
    check("  half way, between the two", f:GetWidth() > math.min(sumW, gearW) and f:GetWidth() < math.max(sumW, gearW),
          tostring(f:GetWidth()))
    Tick(0.2)
    check("  then it stops", not Running())
    eq("  at the new tab's width", f:GetWidth(), gearW)
    local p, _, _, x, y = f:GetPoint(1)
    check("  anchored where the window really is", p == "TOPLEFT" and x == 50 and y == -60, tostring(p))

    -- A plugin that keeps the window's size: nothing to travel, and laid out
    -- once - by its own OnActivate - not again through OnResize (#164 review:
    -- the Roster rebuilt its scene twice per click).
    local kept = { activated = 0, resized = 0 }
    local keeps = { id = "test159keeps", label = "Keeps", _isPlugin = true,
                    OnActivate = function() kept.activated = kept.activated + 1 end,
                    OnResize = function() kept.resized = kept.resized + 1 end,
                    OnDeactivate = function() end }
    AltStable.RegisterPlugin(keeps)
    local keepBtn = T.sidebarBtns[#T.sidebarBtns]
    keepBtn:GetScript("OnClick")(keepBtn)
    check("a plugin that keeps the size makes no trip", not Running())
    eq("  it is laid out once, by its OnActivate", kept.activated, 1)
    eq("  and not again through OnResize", kept.resized, 0)
    keepBtn:GetScript("OnClick")(keepBtn)
    check("  nor does clicking it again", not Running())
    eq("  which lays it out no second time either", kept.resized, 0)

    -- A plugin that GROWS the window as it opens (Warband's floor): it glides,
    -- and is laid out once, by OnActivate, at the size it ends at.
    Open("summary"); Tick(1)
    local grew = { resized = 0 }
    local grows = { id = "test159grows", label = "Grows", _isPlugin = true,
                    OnActivate = function() AltStable.EnsureWindowMinSize(f:GetWidth() + 50, f:GetHeight()) end,   -- within the display (#593)
                    OnResize = function() grew.resized = grew.resized + 1 end,
                    OnDeactivate = function() end }
    AltStable.RegisterPlugin(grows)
    local growBtn = T.sidebarBtns[#T.sidebarBtns]
    local beforeW = f:GetWidth()
    growBtn:GetScript("OnClick")(growBtn)
    check("a plugin that grows the window glides", Running())
    Tick(1)
    eq("  to the size it asked for", f:GetWidth(), beforeW + 50)
    eq("  laid out once, not again at the end", grew.resized, 0)

    -- Switching away mid-glide: the trip's deferred layout was for the tab
    -- that is leaving, so it is dropped, not run.
    AltStable.SetSidebarCompact(true)           -- its space grows: layout deferred to the end
    check("a growing trip on the plugin", Running())
    Tick(0.05)
    grew.resized = 0
    Open("summary")
    eq("switching away mid-glide does not lay out the leaving plugin", grew.resized, 0)
    Tick(1)
    AltStableConfig.enableOpenAnimation = false
    AltStable.SetSidebarCompact(false)
    AltStableConfig.enableOpenAnimation = true

    -- A tab click during the open fade finishes the fade first: the trip is
    -- measured at the window's settled scale, not one still moving.
    AltStable._PlayOpenAnimation(f)
    Open("gear")
    check("a tab click during the open fade finishes the fade", not AltStable.FinishOpenAnimation())
    Tick(1)

    -- /alts config and the minimap right-click open Options through its button.
    local ok, err = pcall(AltStable.OpenConfig)
    check("opening Options from outside the sidebar raises nothing", ok, tostring(err))
    Tick(1)
    check("  the Options page is shown", T.optionsPanel:IsShown())
    check("  and the grid is not", not f.bodyScroll:IsShown())
    Open("gear"); Tick(1)

    -- A plugin that sizes the window when it opens glides there, laid out once.
    local sizer = { resized = 0 }
    local sizes = { id = "test159sizes", label = "Sizes", _isPlugin = true, sizesWindow = true,
                    OnActivate = function() AltStable.RequestWindowSize(700, 520) end,
                    OnResize = function() sizer.resized = sizer.resized + 1 end,
                    OnDeactivate = function() end }
    AltStable.RegisterPlugin(sizes)
    local sizeBtn = T.sidebarBtns[#T.sidebarBtns]
    sizeBtn:GetScript("OnClick")(sizeBtn)
    check("a plugin that sizes the window glides there", Running())
    eq("  from the old width", f:GetWidth(), gearW)
    eq("  not laid out a second time for the trip", sizer.resized, 0)
    Tick(0.3)
    eq("  and ends at the size it asked for", f:GetWidth(), 700)

    -- Maximized, every tab is the whole display: no trip.
    AltStableConfig.enableOpenAnimation = false
    AltStable.SetWindowMaximized(true)
    AltStableConfig.enableOpenAnimation = true
    Open("summary")
    check("a switch while maximized makes no trip", not Running())
    AltStableConfig.enableOpenAnimation = false
    AltStable.SetWindowMaximized(false)
    Open("summary")
end

------------------------------------------------------------
-- The key binding: Bindings.xml's code, and its name in Key Bindings
------------------------------------------------------------
do
    local fh = assert(io.open("Bindings.xml", "r"))
    local xml = fh:read("*a"); fh:close()
    local bindings = {}
    for attrs, body in xml:gmatch("<Binding%s+(.-)>%s*(.-)%s*</Binding>") do
        bindings[#bindings + 1] = { name = attrs:match('name%s*=%s*"([^"]+)"'),
                                    category = attrs:match('category%s*=%s*"([^"]+)"'),
                                    header = attrs:match("header%s*="), body = body }
    end
    eq("Bindings.xml has one binding", #bindings, 1)
    local b = bindings[1] or {}
    eq("  the toggle", b.name, "ALTSTABLE_TOGGLE")
    -- Measured in Gnomesweeper: with no category it lands in "Other", and a
    -- header there shows as a raw HEADER_ row.
    eq("  in an AltStable section of its own", b.category, "AltStable")
    check("  with no header", not b.header)
    eq("  its line in Key Bindings", rawget(_G, "BINDING_NAME_ALTSTABLE_TOGGLE"), "Open or close AltStable")
    local run = loadstring(b.body or "")
    check("  its code compiles", run ~= nil)
    if run then
        local sheet = AltStable._test.frame   -- built by the blocks above
        if sheet:IsShown() then sheet:Hide() end
        run()
        check("the key opens the sheet", sheet:IsShown())
        run()
        check("  and closes it", not sheet:IsShown())
    end
end

------------------------------------------------------------
-- Glass in the class colour: the Options row
------------------------------------------------------------
do
    local tb = AltStable._test.tintBtns
    eq("the glass row has two choices", tb and #tb, 2)
    eq("  neutral first", tb[1].lbl:GetText(), "Neutral")
    eq("  then the class colour", tb[2].lbl:GetText(), "Class colour")
    AltStable.EnsureConfigDefaults()
    eq("off by default", AltStableConfig.skinClassTint, false)

    -- On a glass skin, with the skin itself not pending.
    local heldSkin = AltStableConfig.skin
    AltStableConfig.skin, AltStableConfig.skinClassTint = "clear", false
    AltStable._ResetSkinCache()
    AltStable._test.RefreshSkinRow()
    eq("nothing pending on the loaded choice", AltStable._test.SkinReloadPrompt(), nil)
    tb[2]:GetScript("OnClick")(tb[2])
    eq("clicking Class colour stores it", AltStableConfig.skinClassTint, true)
    local prompt = AltStable._test.SkinReloadPrompt()
    check("  and says it waits for a reload",
          prompt and prompt:find("Class-coloured glass|r takes effect after a reload", 1, true), tostring(prompt))
    tb[1]:GetScript("OnClick")(tb[1])
    eq("back to Neutral: nothing pending", AltStable._test.SkinReloadPrompt(), nil)
    eq("  and stored", AltStableConfig.skinClassTint, false)

    -- On flat there is no glass to colour: nothing waits.
    AltStableConfig.skin = "flat"
    AltStable._ResetSkinCache()
    AltStable.SkinName(); AltStable.SkinClassTint()   -- the window built: flat, neutral
    tb[2]:GetScript("OnClick")(tb[2])
    eq("on flat, the glass colour waits for nothing", AltStable._test.SkinReloadPrompt(), nil)
    -- A skin change pending still names the skin.
    AltStableConfig.skin = "clear"
    AltStable._test.RefreshSkinRow()
    check("a pending skin is still named first",
          (AltStable._test.SkinReloadPrompt() or ""):find("Clear glass", 1, true), AltStable._test.SkinReloadPrompt())

    -- The window built with it on wears the class colour, darkened.
    AltStableConfig.skin, AltStableConfig.skinClassTint = "clear", true
    AltStable._ResetSkinCache()
    RAID_CLASS_COLORS = RAID_CLASS_COLORS or {}
    local heldColour = RAID_CLASS_COLORS.PRIEST
    RAID_CLASS_COLORS.PRIEST = { r = 0.5, g = 1, b = 0.25 }
    local heldClass = WoW.player.class
    WoW.player.class = "PRIEST"
    dofile("SidebarLayout.lua"); dofile("Filter.lua"); dofile("SheetUI.lua")
    AltStable.ShowSheet()
    local c = AltStable.glass and AltStable.glass.tint and AltStable.glass.tint._colorTexture
    check("the window is built in the class colour",
          c and math.abs(c[1] - 0.3) < 1e-6 and math.abs(c[2] - 0.6) < 1e-6 and math.abs(c[3] - 0.15) < 1e-6,
          c and table.concat(c, ",") or "no tint")
    eq("  at the preset's own opacity", c and c[4], AltStable.SKINS.clear.tint[4])
    if AltStable._test.frame:IsShown() then AltStable._test.frame:Hide() end
    RAID_CLASS_COLORS.PRIEST, WoW.player.class = heldColour, heldClass
    AltStableConfig.skin, AltStableConfig.skinClassTint = heldSkin, false
    AltStable._ResetSkinCache()
end

------------------------------------------------------------
-- The reflective skin on the real sheet
------------------------------------------------------------
-- Skin.lua's own tests call SkinWindow with a header; this is the sheet
-- actually passing its title bar's, and the band stepping aside for it. A
-- helper tested and its call untested is how the title band once went unwired.
do
    local heldSkin = AltStableConfig.skin
    AltStableConfig.skin, AltStableConfig.skinClassTint = "reflective", false
    AltStable._ResetSkinCache()
    dofile("SidebarLayout.lua"); dofile("Filter.lua"); dofile("SheetUI.lua")
    AltStable.ShowSheet()
    local rf = AltStable.glass and AltStable.glass.reflect
    check("the sheet's shell is lit (Glass.Reflect)", rf ~= nil)
    eq("  its header reflection fitted to the title bar",
       rf and rf.header and rf.header:GetHeight(), AltStable.LAYOUT.TITLE_H)
    check("  and the white title band steps aside for it",
          AltStable._test.titleBarBG and not AltStable._test.titleBarBG:IsShown())
    if AltStable._test.frame:IsShown() then AltStable._test.frame:Hide() end
    AltStableConfig.skin = heldSkin
    AltStable._ResetSkinCache()
end

------------------------------------------------------------
-- The clean look (#230): the Options row
------------------------------------------------------------
do
    local lb = AltStable._test.lookBtns
    eq("the look row has two choices", lb and #lb, 2)
    eq("  classic first", lb[1].lbl:GetText(), "Classic")
    eq("  then clean", lb[2].lbl:GetText(), "Clean")
    AltStable.EnsureConfigDefaults()
    eq("on by default", AltStableConfig.skinClean, true)

    local heldSkin = AltStableConfig.skin
    AltStableConfig.skin, AltStableConfig.skinClean = "clear", false
    AltStable._ResetSkinCache()
    AltStable._test.RefreshSkinRow()
    eq("nothing pending on the loaded look", AltStable._test.SkinReloadPrompt(), nil)
    lb[2]:GetScript("OnClick")(lb[2])
    eq("clicking Clean stores it", AltStableConfig.skinClean, true)
    -- The one ON DISK reads as chosen, in all three channels of the accent.
    local function isAccent(fs)
        local ar, ag, ab = AltStable.GetAccentRGB()
        local r, g, b = fs:GetTextColor()
        return r == ar and g == ag and b == ab
    end
    check("  Clean reads as chosen", isAccent(lb[2].lbl))
    check("  Classic does not", not isAccent(lb[1].lbl))
    local prompt = AltStable._test.SkinReloadPrompt()
    check("  and says it waits for a reload",
          prompt and prompt:find("Clean glass|r takes effect after a reload", 1, true), tostring(prompt))
    lb[1]:GetScript("OnClick")(lb[1])
    eq("back to Classic: nothing pending", AltStable._test.SkinReloadPrompt(), nil)
    eq("  and stored", AltStableConfig.skinClean, false)

    -- On flat there is no glass to make clean: nothing waits.
    AltStableConfig.skin = "flat"
    AltStable._ResetSkinCache()
    AltStable.SkinName()
    lb[2]:GetScript("OnClick")(lb[2])
    eq("on flat, the look waits for nothing", AltStable._test.SkinReloadPrompt(), nil)

    -- A look that came by settings sync says it waits for the reload too.
    AltStableConfig.skin, AltStableConfig.skinClean = "clear", false
    AltStable._ResetSkinCache()
    AltStable.SkinName()
    AltStableConfig.skinClean = true
    local said
    local heldPrint = AltStable.Print
    AltStable.Print = function(m) said = m end
    AltStable.SettingsSynced("Other", { appearance = true }, 0, 0)
    AltStable.Print = heldPrint
    check("a synced look says it waits for a reload",
          said and said:find("takes effect after a", 1, true), tostring(said))

    -- The window built with it on is the clean glass.
    AltStableConfig.skin = "clear"
    AltStable._ResetSkinCache()
    dofile("SidebarLayout.lua"); dofile("Filter.lua"); dofile("SheetUI.lua")
    AltStable.ShowSheet()
    eq("the window is built with thin rims", AltStable.glass and AltStable.glass.size, "thin")
    if AltStable._test.frame:IsShown() then AltStable._test.frame:Hide() end
    AltStableConfig.skin, AltStableConfig.skinClean = heldSkin, false
    AltStable._ResetSkinCache()
end

------------------------------------------------------------
-- No usable LibShowcase: no showcase, never an error (#199)
------------------------------------------------------------
-- Last in the file: it loads SheetUI.lua again, over everything above.
do
    local major = "LibShowcase-1.0"
    local lib, minor = LibStub.libs[major], LibStub.minors[major]
    local cases = {
        { "half-loaded (ready ~= minor)", function() lib.ready = nil end },
        { "older than r3", function() LibStub.minors[major] = 2; lib.ready = 2 end },
        { "missing", function() LibStub.libs[major], LibStub.minors[major] = nil, nil end },
    }
    for _, case in ipairs(cases) do
        local ready = lib.ready
        case[2]()
        local ok, err = pcall(dofile, "SheetUI.lua")
        check("a showcase " .. case[1] .. " loads the sheet without an error", ok, tostring(err))
        local Cam = AltStable._test.CameraPresentation
        eq("  with no instance", AltStable.Showcase, nil)
        check("  the showcase reports unsupported", Cam and Cam:IsSupported() == false)
        check("  entering does nothing, quietly", Cam and pcall(Cam.Enter, Cam))
        check("  nor do the other calls",
              pcall(Cam.Exit, Cam, "x") and pcall(Cam.HideGameUI, Cam) and pcall(Cam.RestoreGameUI, Cam)
              and pcall(Cam.ForceRestore, Cam, "x"))
        eq("  its fields read nil", Cam and Cam.active, nil)
        eq("  the UI is never reported hidden", AltStable.IsGameUIHidden(), false)
        check("  and a lift is a no-op", pcall(AltStable.LiftAboveHiddenUI, CreateFrame("Frame"), true))
        check("  the CVar popup suppressor is still callable", pcall(AltStable.SuppressExperimentalCVarPopup))
        LibStub.libs[major], LibStub.minors[major], lib.ready = lib, minor, ready
    end
end

------------------------------------------------------------
-- Options pages: a button per page, each setting on its page
------------------------------------------------------------

do
    local T = AltStable._test
    local pages, btns = T.OptPages, T.OptNavBtns
    local order = {}
    for i, b in ipairs(btns or {}) do order[i] = b.lbl:GetText() end
    eq("Options has six page buttons, in order", table.concat(order, ","),
       "General,Appearance,Characters,Notifications,Accounts & sync,Modules")

    local function Visible()
        local out = {}
        for id, page in pairs(pages) do if page.scroll:IsShown() then out[#out + 1] = id end end
        table.sort(out)
        return table.concat(out, ",")
    end
    T.ShowOptPage("general")
    eq("one page at a time: General", Visible(), "general")
    btns[5]:GetScript("OnClick")(btns[5])
    eq("a page button opens its page, and only it", Visible(), "sync")
    eq("  and is the active one", T.OptActivePage(), "sync")
    -- The template hides the bar on a range change; set after its OnLoad, and
    -- with a page whose range never changes, it has to be asked on show.
    local asked = {}
    local realCheck = rawget(_G, "ScrollFrame_OnScrollRangeChanged")
    _G.ScrollFrame_OnScrollRangeChanged = function(sf) asked[sf] = true end
    for id, page in pairs(pages) do
        check("the " .. id .. " page's scroll bar hides while it fits", page.scroll.scrollBarHideable == true)
        T.ShowOptPage(id)
        check("  showing " .. id .. " asks the template to check its bar", asked[page.scroll] == true)
    end
    _G.ScrollFrame_OnScrollRangeChanged = realCheck
    T.ShowOptPage("sync")
    T.ShowOptPage("nowhere")
    eq("an unknown page changes nothing", Visible(), "sync")
    T.ShowOptPage("general")

    -- Quiet rows: the open page has the accent bar, fill and label; the rest
    -- none, until the mouse is over one.
    local ar, ag, ab = AltStable.GetAccentRGB()
    local function Rgb(c) return c and table.concat({ c[1], c[2], c[3] }, ",") or "nil" end
    local accent = Rgb({ ar, ag, ab })
    local b1, b2 = btns[1], btns[2]
    check("the open page's button has its bar", b1.marker:IsShown())
    eq("  in the accent", Rgb(b1.marker._colorTexture), accent)
    eq("  its label in the accent", Rgb(b1.lbl._textColor), accent)
    check("  and a fill", b1.fill:IsShown())
    check("another page's button: no bar", not b2.marker:IsShown())
    check("  no fill", not b2.fill:IsShown())
    b2:GetScript("OnEnter")(b2)
    check("hovering it fills it", b2.fill:IsShown())
    eq("  with a white label", Rgb(b2.lbl._textColor), "1,1,1")
    b2:GetScript("OnLeave")(b2)
    check("  and leaving clears it", not b2.fill:IsShown())
    b1:GetScript("OnEnter")(b1)
    eq("the open page's button keeps its accent on hover", Rgb(b1.lbl._textColor), accent)
    b1:GetScript("OnLeave")(b1)
    T.ShowOptPage("sync")
    check("opening another page moves the bar", btns[5].marker:IsShown() and not b1.marker:IsShown())
    T.ShowOptPage("general")

    -- The accent, whichever it is: with the class-colour accent, the class colour.
    local heldTheme = AltStableConfig.theme
    AltStable.SetConfigValue("theme", "class")
    AltStable.ApplyTheme()
    local cr, cg, cb = AltStable.GetAccentRGB()
    check("  (the class accent differs from gold here)", Rgb({ cr, cg, cb }) ~= accent)
    eq("with the class accent, the bar and label follow it", Rgb(b1.lbl._textColor), Rgb({ cr, cg, cb }))
    eq("  the bar too", Rgb(b1.marker._colorTexture), Rgb({ cr, cg, cb }))
    AltStable.SetConfigValue("theme", heldTheme or "dark")
    AltStable.ApplyTheme()

    -- On glass, the pages and their buttons sit on a near-opaque backing.
    local back = T.optBacking
    check("on glass the pages have a backing", back ~= nil)
    if back then
        local c, want = back._colorTexture, AltStable.OPTIONS_BACKING
        check("  an opaque charcoal", c and c[1] == want[1] and c[2] == want[2]
              and c[3] == want[3] and c[4] == 1, c and tostring(c[4]) or "nil")
        check("  lighter than the tooltip's near black", want[1] > AltStable.TOOLTIP_BACKING[1])
        local _, rel, relPoint = back:GetPoint(1)
        check("  under the page buttons' column too", rel == T.optionsPanel and relPoint == "TOPLEFT")
    end

    -- Where each setting went.
    local function On(o) return o and o:GetParent() end
    eq("grouping is on General", On(T.OptGroupBtns[1]), pages.general)
    eq("  with the sort order", On(T.OptRememberSort), pages.general)
    eq("  Show all columns", On(T.OptShowAllColumns), pages.general)
    eq("  the item counts", On(T.OptItemCounts), pages.general)
    eq("  with their faction and ruleset options", On(T.OptTooltipFilter.faction), pages.general)
    eq("  the wishlist on recipe tooltips", On(T.OptWishTooltip), pages.general)
    eq("  who can craft an item", On(T.OptCraftersTooltip), pages.general)
    eq("  and mail tracking", On(T.OptWarbandMail), pages.general)
    eq("  and the game windows' tabs", On(T.OptDrawerTabs and T.OptDrawerTabs.character), pages.general)
    eq("the skin is on Appearance", On(T.skinBtns[1]), pages.appearance)
    eq("  with the accent's note", On(T.OptAccentFootnote), pages.appearance)
    -- The portraits' settings are in a frame of their own on the page (#779).
    eq("the portraits are on Characters", On(T.optPortraits), pages.characters)
    check("  shown, on Windows", T.optPortraits:IsShown())
    eq("  with the portrait angle", On(T.FacingSlider), T.optPortraits)
    eq("  the portrait note", On(T.optAutoPortraitHint), T.optPortraits)
    eq("  and the Companion's box", On(T.optCompanion), T.optPortraits)
    eq("  and old characters", On(T.OptStale.box), pages.characters)
    eq("profession toasts are on Notifications", On(T.OptProfChecks.Tailoring), pages.notifications)
    eq("settings sync is on Accounts & sync", On(T.OptSyncSettings), pages.sync)
    eq("  with the sync peers", On(T.OptWlNone), pages.sync)
    eq("  and the account number", On(T.AccountBox), pages.sync)
    eq("the modules are on Modules", On(T.OptPluginChecks.warband), pages.modules)

    -- Each page has its own cursor: nothing on a page is laid out at the
    -- same spot as something else (the "none" lines sit on their list's first
    -- row by design), and nothing below the page's height.
    for id, page in pairs(pages) do
        local all = { page:GetChildren() }
        for _, r in ipairs({ page:GetRegions() }) do all[#all + 1] = r end
        local seen, clash, below = {}, nil, nil
        for _, o in ipairs(all) do
            local point, rel, _, x, y = o:GetPoint(1)
            if point == "TOPLEFT" and rel == page and o ~= T.OptWlNone and o ~= T.OptAuthNone then
                local key = tostring(x) .. "," .. tostring(y)
                if seen[key] then clash = key end
                seen[key] = true
                if (y or 0) < -page:GetHeight() then below = y end
            end
        end
        -- The first thing under the title sits at the page's top, not where
        -- the page built before it ended.
        local top = -math.huge
        for key in pairs(seen) do
            local y = tonumber(key:match(",(.+)$"))
            if y and y < -30 and y > top then top = y end
        end
        check("the page starts at its top: " .. id, top > -80, tostring(top))
        check("nothing overlaps on " .. id, clash == nil, tostring(clash))
        check("  nor sits below its height", below == nil, tostring(below))
    end
end

------------------------------------------------------------
-- Options: settings that need another one sit under it, greyed while it is off
------------------------------------------------------------

do
    local T = AltStable._test
    local panel = T.optionsPanel
    local cam, toasts, profs = T.OptCamera, T.OptToasts, T.OptProfChecks
    local held = { AltStableConfig.enableWorldCameraPresentation, AltStableConfig.worldCameraContinuousOrbit,
                   AltStableConfig.enableWorldCameraSalute, AltStableConfig.toastsEnabled }
    local function X(o) local _, _, _, x = o:GetPoint(1); return x or 0 end
    local function Live(o) return o:IsEnabled() and (o.label:GetAlpha() or 1) == 1 end

    check("orbit sits indented under the camera", X(cam.orbit) > X(cam.camera))
    check("  and the salute", X(cam.salute) > X(cam.camera))
    check("  and hiding the world's names", cam.names and X(cam.names) > X(cam.camera))
    check("each profession sits indented under the toasts", X(profs.Tailoring) > X(toasts))

    AltStableConfig.enableWorldCameraPresentation = true
    AltStableConfig.worldCameraContinuousOrbit = true
    AltStableConfig.enableWorldCameraSalute = false
    panel:GetScript("OnShow")(panel)
    check("camera on: orbit can be changed", Live(cam.orbit))
    check("  and the salute", Live(cam.salute))

    cam.camera:SetChecked(false); cam.camera:GetScript("OnClick")(cam.camera)
    check("camera off: orbit is greyed and cannot be clicked", not cam.orbit:IsEnabled())
    check("  its label dimmed", cam.orbit.label:GetAlpha() < 1)
    check("  the salute too", not cam.salute:IsEnabled())
    eq("  orbit keeps its own setting", AltStableConfig.worldCameraContinuousOrbit, true)
    check("  and still shows it", cam.orbit:GetChecked() == true)
    check("  hiding names too: it only applies while presenting", not cam.names:IsEnabled())
    cam.camera:SetChecked(true); cam.camera:GetScript("OnClick")(cam.camera)
    check("camera back on: orbit is live again", Live(cam.orbit) and Live(cam.salute))
    check("  and hiding names", Live(cam.names))

    AltStableConfig.enableWorldCameraPresentation = false
    panel:GetScript("OnShow")(panel)
    check("opening Options with the camera off greys them", not cam.orbit:IsEnabled())
    AltStableConfig.enableWorldCameraPresentation = true
    panel:GetScript("OnShow")(panel)

    AltStableConfig.toastsEnabled = true
    panel:GetScript("OnShow")(panel)
    check("toasts on: each profession can be changed", Live(profs.Tailoring) and Live(profs.Alchemy))
    toasts:SetChecked(false); toasts:GetScript("OnClick")(toasts)
    check("toasts off: the professions are greyed", not profs.Tailoring:IsEnabled() and not profs.Alchemy:IsEnabled())
    toasts:SetChecked(true); toasts:GetScript("OnClick")(toasts)
    check("  and back", Live(profs.Tailoring))

    -- Leatherworking's Salt Shaker (#460) has its box, in order: Alchemy,
    -- Leatherworking, Tailoring.
    local lw = profs.Leatherworking
    check("Leatherworking has a toast box", lw ~= nil)
    if lw then
        eq("  named", lw.label:GetText(), "Leatherworking")
        local function TopY(o) local _, _, _, _, y = o:GetPoint(1); return y or 0 end
        check("  between Alchemy and Tailoring",
            TopY(profs.Alchemy) > TopY(lw) and TopY(lw) > TopY(profs.Tailoring))
        check("  indented under the toasts", X(lw) > X(toasts))
        local heldProfs = AltStableConfig.toastProfessions
        AltStableConfig.toastProfessions = { Tailoring = true, Alchemy = true }
        panel:GetScript("OnShow")(panel)
        check("  ticked when never set (unset toasts)", lw:GetChecked() == true)
        lw:SetChecked(false); lw:GetScript("OnClick")(lw)
        eq("  unticking turns it off", AltStableConfig.toastProfessions.Leatherworking, false)
        eq("  and leaves the others", AltStableConfig.toastProfessions.Tailoring, true)
        panel:GetScript("OnShow")(panel)
        check("  and reopening shows it off", lw:GetChecked() == false)
        toasts:SetChecked(false); toasts:GetScript("OnClick")(toasts)
        check("  greyed with the toasts", not lw:IsEnabled())
        toasts:SetChecked(true); toasts:GetScript("OnClick")(toasts)
        AltStableConfig.toastProfessions = heldProfs
    end

    -- Settings sync rides the Battle.net channel to your own accounts.
    local bnet, ss = T.OptBnet, T.OptSyncSettings
    local heldB = AltStableConfig.bnetSync
    check("settings sync sits indented under Battle.net", X(ss) > X(bnet))
    bnet:SetChecked(false); bnet:GetScript("OnClick")(bnet)
    check("Battle.net off: settings sync is greyed", not ss:IsEnabled())
    bnet:SetChecked(true); bnet:GetScript("OnClick")(bnet)
    check("  and back", Live(ss))
    AltStableConfig.bnetSync = heldB

    -- Only children are greyed: an unrelated box is never disabled by this.
    check("a box with no parent stays live", T.OptItemCounts:IsEnabled())

    AltStableConfig.enableWorldCameraPresentation, AltStableConfig.worldCameraContinuousOrbit,
        AltStableConfig.enableWorldCameraSalute, AltStableConfig.toastsEnabled = held[1], held[2], held[3], held[4]
    panel:GetScript("OnShow")(panel)
end

------------------------------------------------------------
-- Options, Modules: beside each tab, where it stands this session
------------------------------------------------------------

do
    local T = AltStable._test
    local panel, st, box = T.optionsPanel, T.OptPluginStatus, T.OptPluginChecks.warband
    local function Plain(s) return ((s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local heldPlugins = AltStableConfig.plugins
    local heldLoaded = WoW.loaded.AltStableWarband
    AltStableConfig.plugins = {}
    WoW.loaded.AltStableWarband = true
    panel:GetScript("OnShow")(panel)
    eq("a loaded, ticked tab reads On", Plain(st.warband:GetText()), "On")
    box:SetChecked(false); box:GetScript("OnClick")(box)
    eq("unticked while loaded: off after a reload", Plain(st.warband:GetText()), "Off after a /reload")
    WoW.loaded.AltStableWarband = false
    panel:GetScript("OnShow")(panel)
    eq("unticked and not loaded: Off", Plain(st.warband:GetText()), "Off")
    AltStableConfig.plugins.warband = true
    panel:GetScript("OnShow")(panel)
    eq("ticked but not loaded: says where to look", Plain(st.warband:GetText()),
       "Not loaded: check AddOns, or the error in chat")
    box:SetChecked(true); box:GetScript("OnClick")(box)
    eq("ticking loads it, and it reads On", Plain(st.warband:GetText()), "On")
    eq("the status is on the Modules page", st.warband:GetParent(), T.OptPages.modules)

    -- The status column clears the widest name ("Legacy Challenges" ran into
    -- its "On" at a fixed 120).
    local checks = T.OptPluginChecks
    local function StatusX(key) local _, _, _, x = st[key]:GetPoint(1); return x end
    local legacyKey
    for key, cb in pairs(checks) do
        if cb.label:GetText() == "Legacy Challenges" then legacyKey = key end
    end
    check("Legacy Challenges is a module", legacyKey ~= nil)
    if legacyKey then
        checks[legacyKey].label._GetStringWidth = 150
        panel:GetScript("OnShow")(panel)
        check("a wide name pushes the status past it", StatusX(legacyKey) >= 18 + 4 + 150 + 8, tostring(StatusX(legacyKey)))
        local _, rel = st[legacyKey]:GetPoint(1)
        eq("  beside its own box", rel, checks[legacyKey])
        local same = true
        for key in pairs(st) do if StatusX(key) ~= StatusX(legacyKey) then same = false end end
        check("  every status in one column", same)
        checks[legacyKey].label._GetStringWidth = nil
        panel:GetScript("OnShow")(panel)
        eq("short names keep the 120 column", StatusX(legacyKey), 120)
    end
    AltStableConfig.plugins, WoW.loaded.AltStableWarband = heldPlugins, heldLoaded
    panel:GetScript("OnShow")(panel)
end

------------------------------------------------------------
-- Options polish: helper lines, faint guides, heading rules, soft borders
------------------------------------------------------------

do
    local T = AltStable._test
    local cam = T.OptCamera
    local function Plain(s) return ((s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

    -- Short labels, with a line underneath where it explains a consequence.
    eq("the camera's label is short", cam.camera.label:GetText(), "World camera presentation")
    check("  with a line under it", cam.camera.desc and (cam.camera.desc:GetText() or ""):find("Frames") ~= nil)
    local _, _, _, cx, cy = cam.camera:GetPoint(1)
    local _, _, _, dx, dy = cam.camera.desc:GetPoint(1)
    check("  the line sits under the label", dy < cy and dx > cx, ("%s,%s vs %s,%s"):format(cx, cy, dx, dy))
    local p1, _, _, _, y1 = cam.camera.desc:GetPoint(1)
    local p2, _, _, _, y2 = cam.camera.desc:GetPoint(2)
    check("  and wraps between two top edges on one line", p1 == "TOPLEFT" and p2 == "TOPRIGHT" and y1 == y2)
    eq("orbit needs no line", cam.orbit.desc, nil)
    check("sharing keeps its meaning under the short label",
          (T.OptSyncSettings.desc and T.OptSyncSettings.desc:GetText() or ""):find("latest change wins") ~= nil)
    eq("mailbox tracking's label", T.OptWarbandMail.label:GetText(), "Track mailbox items")
    check("  says what turning it off does", (T.OptWarbandMail.desc:GetText() or ""):find("^Include items held in each character's mailbox%. Off: none is read") ~= nil,
          T.OptWarbandMail.desc:GetText())
    for _, row in ipairs(T.optionsPanel.checkRows) do
        local d = row.desc and row.desc:GetText() or ""
        check("no helper line starts with a bare \"Off:\" (it reads as the state): " .. d, not d:find("^Off:"))
    end

    -- Live helper text is a step brighter than the dim kept for what is off.
    local function Tone(fs) local c = fs._textColor; return c and table.concat({ c[1], c[2], c[3] }, ",") end
    local help, dim = table.concat(AltStable.C.TEXT_HELP, ","), table.concat(AltStable.C.TEXT_DIM, ",")
    check("(helper text is brighter than dim)", AltStable.C.TEXT_HELP[1] > AltStable.C.TEXT_DIM[1])
    eq("a helper line is in the helper tone", Tone(cam.camera.desc), help)
    eq("  the grouping line too", Tone(T.OptGroupHint), help)
    eq("  and a list's empty line", Tone(T.OptWlNone), help)
    eq("the Glass UI card's note too", Tone(T.LookCard.note), help)

    -- Helper lines grey with their setting.
    local panel = T.optionsPanel
    local held = AltStableConfig.enableWorldCameraPresentation
    AltStableConfig.enableWorldCameraPresentation = false
    panel:GetScript("OnShow")(panel)
    check("a greyed setting's line greys too", cam.salute.desc:GetAlpha() < 1)
    AltStableConfig.enableWorldCameraPresentation = held
    panel:GetScript("OnShow")(panel)

    -- A very faint guide down the left of each indented setting.
    for name, child in pairs({ orbit = cam.orbit, salute = cam.salute, sync = T.OptSyncSettings,
                               tailoring = T.OptProfChecks.Tailoring }) do
        local g = child.guide
        check(name .. " has a guide", g ~= nil)
        if g then
            local c = g._colorTexture
            check("  very faint", c and c[4] <= 0.1, c and tostring(c[4]) or "nil")
            local _, _, _, gx = g:GetPoint(2)
            check("  left of the box", gx < 0, tostring(gx))
        end
    end
    check("a box with no parent has no guide", T.OptItemCounts.guide == nil)

    -- Section headings carry a rule on to the page's right edge.
    local rules = 0
    for _, r in ipairs({ T.OptPages.appearance:GetRegions() }) do
        if r.rule then
            rules = rules + 1
            local a = r.rule:GetPoint(1)
            local b = r.rule:GetPoint(2)
            check("a heading's rule: two top edges", a == "TOPLEFT" and b == "TOPRIGHT")
        end
    end
    check("Appearance's headings have rules", rules >= 1, tostring(rules))
    -- Every heading on every page, not only the ones built first.
    local want = { general = 3, appearance = 1, characters = 4, notifications = 2, sync = 2 }
    for id, n in pairs(want) do
        local got = 0
        for _, r in ipairs({ T.OptPages[id]:GetRegions() }) do if r.rule then got = got + 1 end end
        if id == "characters" then
            for _, r in ipairs({ T.optPortraits:GetRegions() }) do if r.rule then got = got + 1 end end
        end
        check("every heading on " .. id .. " has its rule", got >= n, got .. " of " .. n)
    end

    -- Choice buttons: the chosen one keeps a full accent border; the others a soft one.
    local chosen, other
    for _, b in ipairs(T.OptGroupBtns) do
        if T.OptGroupMode() == b.mode.id then chosen = b else other = other or b end
    end
    eq("the chosen button's border is solid", chosen._backdropBorder[4], 1)
    check("  the others' soft", other._backdropBorder[4] < 0.3, tostring(other._backdropBorder[4]))
end

-- Last Online in the grid: Online is the character played here whatever its
-- stamp says, and the column sorts by what it shows (online = now).
do
    local col
    for _, x in ipairs(AltStable.Columns) do if x.field == "lastUpdate" then col = x end end
    local me = UnitGUID("player")
    local mine  = { guid = me, name = "Me", lastUpdate = time() - 540 }
    local other = { guid = "Player-Off-1", name = "Off", lastUpdate = time() - 900 }
    WoW.now = WoW.now + 3600       -- past any sighting earlier in this file
    mine.lastUpdate, other.lastUpdate = time() - 540, time() - 900
    eq("the column sorts the played character as now, asked before it is drawn",
       col.sortValue(mine), time())
    local row = AltStable.CreateRow(nil, 20, { col })
    AltStable.RenderRow(row, mine, 1, { col })
    eq("the character played here reads Online with a nine-minute-old stamp",
       row.cells[1]:GetText(), "|cff00ff00Online|r")
    AltStable.RenderRow(row, other, 1, { col })
    check("  another character reads its stamp", row.cells[1]:GetText():find("15m ago", 1, true) ~= nil,
          row.cells[1]:GetText())
    eq("the column sorts the played character as now", col.sortValue(mine), time())
    eq("  and another by its stamp", col.sortValue(other), time() - 900)
    eq("FormatLastSeen: online reads Online whatever the stamp",
       AltStable.FormatLastSeen(time() - 540, true), "|cff00ff00Online|r")
end

-- Opening the sheet asks our other account who is online (Core: only while shown).
do
    local sheet = rawget(_G, "AltStableSheet")
    local real, asked = AltStable.AskWhoIsOnline, 0
    AltStable.AskWhoIsOnline = function() asked = asked + 1 end
    if sheet and sheet:IsShown() then sheet:Hide() end
    AltStable.ShowSheet()
    check("opening the sheet asks who is online", asked == 1, tostring(asked))
    AltStable.AskWhoIsOnline = real
    if sheet and sheet:IsShown() then sheet:Hide() end
end

------------------------------------------------------------
-- The Skills tab's Cooldowns view (#543)
------------------------------------------------------------

do
    local T = AltStable._test
    local NOW = WoW.now
    local heldGroup, heldHidden = AltStableConfig.sheetGroupByRealm, AltStableConfig.hiddenCharacters
    AltStableConfig.sheetGroupByRealm = false
    AltStableConfig.hiddenCharacters = { hid = true }
    AltStableConfig.sheetHiddenColumns, AltStableConfig.toastProfessions = nil, nil
    T.ForgetSessionSorts()
    build({
        ann = { guid = "ann", name = "Ann", class = "MAGE", level = 60, ilvl = 10, lastUpdate = 1,
                ["cd_Tailoring@Mooncloth"] = NOW + 10, ["cd_Alchemy@Transmute"] = NOW - 10 },
        bob = { guid = "bob", name = "Bob", class = "ROGUE", level = 50, ilvl = 50, lastUpdate = 1,
                ["cd_Tailoring@Mooncloth"] = NOW + 20, ["cd_Leatherworking@Salt Shaker"] = NOW + 3600 },
        cy  = { guid = "cy", name = "Cy", class = "WARRIOR", level = 40, lastUpdate = 1 },
        hid = { guid = "hid", name = "Hid", class = "MAGE", level = 10, lastUpdate = 1,
                ["cd_Engineering@Gizmo"] = NOW + 99 },
        nameless = { guid = "nameless", ["cd_Enchanting@Orphan"] = NOW - 1 },
    })
    local btnFor = {}
    for _, b in ipairs(T.sidebarBtns) do if b.sectionId then btnFor[b.sectionId] = b end end
    local function Open(id) btnFor[id]:GetScript("OnClick")(btnFor[id]) end
    local function Click(b) b:GetScript("OnClick")(b) end
    local levelsTab, cdTab, note, empty = T.ViewTabs()
    local VS = T.ViewStrip
    local function Names()
        local out = {}
        for _, it in ipairs(T.DisplayList()) do if it.kind == "char" then out[#out + 1] = it.data.name end end
        return table.concat(out, ",")
    end
    local function Labels()
        local cols, out = T.ColumnLayout(), {}
        for i, c in ipairs(cols) do out[i] = c.label end
        return table.concat(out, ",")
    end
    local function Cell(r, c)
        local _, _, _, rows = T.ColumnLayout()
        return plain(rows[r].cells[c]:GetText() or "")
    end
    local function HeaderY() return select(5, T.frame.frozenHeader:GetPoint(1)) end

    -- Another tab: no strip, the header where it always was.
    Open("summary")
    check("the strip is hidden on another tab", not VS.frame:IsShown())
    local usualY = HeaderY()
    eq("  the header under the title bar", usualY, -4)

    -- Skills: the strip, the header below it, Skill Levels chosen.
    Open("skills")
    check("Skills shows the view strip", VS.frame:IsShown())
    eq("  the header moves down by the strip", HeaderY(), usualY - VS.H)
    eq("  the title says Skills", T.sectionText:GetText(), "Skills")
    eq("  the first tab is Skill Levels", levelsTab.text:GetText(), "Skill Levels")
    eq("  the second counts what is up (Ann's transmute)", plain(cdTab.text:GetText()),
       "Cooldowns  \194\183 1 available")
    check("  Skill Levels is the chosen one", levelsTab.line:IsShown() and not cdTab.line:IsShown())
    check("  Skill Levels has its own columns", Labels():find("Alchemy", 1, true) ~= nil, Labels())

    -- Cooldowns.
    Click(cdTab)
    check("the Cooldowns tab is chosen", cdTab.line:IsShown() and not levelsTab.line:IsShown())
    eq("  the title still says Skills", T.sectionText:GetText(), "Skills")
    local ar, ag, ab = AltStable.GetAccentRGB()
    local lr, lg, lb = btnFor.skills.lbl:GetTextColor()
    check("  the sidebar lights Skills", lr == ar and lg == ag and lb == ab)
    eq("  a column per cooldown found, by profession", Labels(), "Transmute,Salt Shaker,Mooncloth")
    eq("  only the characters with one, by name; not hidden, not nameless", Names(), "Ann,Bob")
    -- The footer says why 2 rows and 3 characters (#702), collapsed groups or not.
    local function Left() return plain(T.frame.totalsBar.left:GetText() or "") end
    check("  the footer says how many are listed, beside everyone", Left():find("^3%s+chars%s+%(2 listed%)") ~= nil, Left())
    AltStableConfig.sheetGroupByRealm = true
    AltStable.RefreshSheet()
    for _, it in ipairs(T.DisplayList()) do if it.kind == "group" then AltStable.ToggleGroup(it.key) break end end
    eq("    (the group collapsed)", Names(), "")
    check("    the same count with its group collapsed", Left():find("(2 listed)", 1, true) ~= nil, Left())
    for _, it in ipairs(T.DisplayList()) do if it.kind == "group" then AltStable.ToggleGroup(it.key) break end end
    AltStableConfig.sheetGroupByRealm = false
    AltStable.RefreshSheet()
    Click(levelsTab)
    check("    Skill Levels lists everyone: nothing to say", Left():find("listed", 1, true) == nil, Left())
    Click(cdTab)
    eq("  the strip stays", VS.frame:IsShown(), true)
    eq("  the header below it", HeaderY(), usualY - VS.H)
    check("  Ann's transmute is up", Cell(1, 1):find("Available", 1, true) ~= nil, Cell(1, 1))
    eq("  Ann has no Shaker", Cell(1, 2), "\226\128\148")
    eq("  her Mooncloth counts down", Cell(1, 3), "10s")
    eq("  Bob's Shaker", Cell(2, 2), "1h 0m")
    local _, hdrs, _, rows = T.ColumnLayout()
    -- Built on hover (#545): the tip's refresh, as OnEnter runs it.
    rows[2].cellTips[2].refresh(rows[2].cellTips[2]); rows[1].cellTips[2].refresh(rows[1].cellTips[2])
    eq("  a cell's tooltip says when", rows[2].cellTips[2].line2, "Ready " .. date("%a %H:%M", NOW + 3600))
    eq("  and what", rows[2].cellTips[2].line1, "Salt Shaker (Leatherworking)")
    eq("  a dash says there is none", rows[1].cellTips[2].line2, "No recorded cooldown")
    check("  a header has the icon and the name", hdrs[3].iconTex:IsShown() and hdrs[3].label:IsShown())
    eq("  named", hdrs[3].label:GetText(), "Mooncloth")
    local sf, sa = T.SortState()
    check("  sorted by name, A to Z (no Level column here)", sf == "name" and sa == true, tostring(sf))

    -- Sorting a cooldown: the soonest first.
    Click(hdrs[3])
    sf, sa = T.SortState()
    check("a cooldown sorts soonest first on a first click", sf == hdrs[3].field and sa == true)
    eq("  Ann's 10s before Bob's 20s", Names(), "Ann,Bob")

    -- The clock. Once a second, not every frame.
    local ticks, realTick = 0, VS.Tick
    VS.Tick = function() ticks = ticks + 1 end
    local onUpdate = VS.frame:GetScript("OnUpdate")
    onUpdate(VS.frame, 0.5)
    eq("the clock waits for a second", ticks, 0)
    onUpdate(VS.frame, 0.6)
    eq("  then ticks", ticks, 1)
    VS.Tick = realTick

    -- An expiry: the rows repaint and re-sort, the scroll stays put.
    local body = T.frame.bodyScroll
    local moved = 0
    local rv, rh = body.SetVerticalScroll, body.SetHorizontalScroll
    body.SetVerticalScroll = function(self, ...) moved = moved + 1; return rv(self, ...) end
    body.SetHorizontalScroll = function(self, ...) moved = moved + 1; return rh(self, ...) end
    WoW.now = NOW + 5
    VS.Tick()
    eq("a tick repaints the countdown", Cell(1, 3), "5s")
    eq("  same order while nothing came up", Names(), "Ann,Bob")
    WoW.now = NOW + 25
    -- A hover between the expiry and the tick repaints the badge first; the
    -- tick must still re-sort (Codex review of #544).
    cdTab:GetScript("OnEnter")(cdTab); cdTab:GetScript("OnLeave")(cdTab)
    eq("a hover repaints the badge", plain(cdTab.text:GetText()), "Cooldowns  \194\183 3 available")
    eq("  without re-sorting", Names(), "Ann,Bob")
    VS.Tick()
    eq("both Mooncloths up: the count follows", plain(cdTab.text:GetText()), "Cooldowns  \194\183 3 available")
    eq("  re-sorted at the tick, after the hover: the higher item level first", Names(), "Bob,Ann")
    check("  Bob's Mooncloth shows Available", Cell(1, 3):find("Available", 1, true) ~= nil, Cell(1, 3))
    eq("  neither scrollbar was moved", moved, 0)
    body.SetVerticalScroll, body.SetHorizontalScroll = rv, rh

    -- A data refresh between ticks sorts too, and the clock must count from
    -- that sort (Codex follow-up review of #544): a ready Shaker and Mooncloth
    -- (2 up), the Shaker used (a refresh at 1 up), then a second Mooncloth
    -- comes up (2 again) - the tick must still re-sort.
    do
        local db1 = AltStableDB
        local T0 = NOW + 1000
        WoW.now = T0
        build({
            ann = { guid = "ann", name = "Ann", class = "MAGE", level = 60, ilvl = 50, lastUpdate = 1,
                    ["cd_Leatherworking@Salt Shaker"] = T0 - 1, ["cd_Tailoring@Mooncloth"] = T0 + 10 },
            bob = { guid = "bob", name = "Bob", class = "ROGUE", level = 50, ilvl = 10, lastUpdate = 1,
                    ["cd_Tailoring@Mooncloth"] = T0 - 1 },
        })
        VS.Tick()
        eq("sorted by Mooncloth: Bob's is up, Ann's soon", Names(), "Bob,Ann")
        AltStableDB.ann["cd_Leatherworking@Salt Shaker"] = T0 + 3600     -- the Shaker used
        refresh()
        eq("  a refresh records the count it sorted at", VS.sortedReady, 1)
        WoW.now = T0 + 11                                                  -- Ann's Mooncloth up
        VS.Tick()
        eq("  the tick re-sorts: both up, the higher item level first", Names(), "Ann,Bob")

        -- A cooldown coming up DURING a rebuild: the sort and the count it
        -- records read the clock once, together (Codex review of c4d18a6).
        -- Here the clock moves after its first reading.
        AltStableDB.ann["cd_Tailoring@Mooncloth"] = T0 + 30
        WoW.now = T0 + 20
        local realTime, reads = time, 0
        time = function() reads = reads + 1; return reads == 1 and T0 + 20 or T0 + 31 end
        refresh()
        time = realTime
        eq("  a rebuild sorts at its one reading: Bob's up, Ann's 10 s off", Names(), "Bob,Ann")
        eq("  and records the count at that same reading", VS.sortedReady, 1)
        WoW.now = T0 + 31
        VS.Tick()
        eq("  so the tick after re-sorts", Names(), "Ann,Bob")
        WoW.now = NOW
        build(db1)
    end

    -- The badge appearing never widens the strip: text measured by its
    -- length here, the tab keeps room for "· 99 available" (Codex review of #544).
    local realSW = cdTab.text.GetStringWidth
    cdTab.text.GetStringWidth = function(self) return #plain(self._text or "") * 6 end
    WoW.now = NOW - 100                        -- nothing up
    VS.Update()
    local noBadge = VS.MinWidth()
    eq("  no badge with nothing up", plain(cdTab.text:GetText()), "Cooldowns")
    WoW.now = NOW + 25                         -- three up
    VS.Update()
    eq("the strip is as wide with a badge as without", VS.MinWidth(), noBadge)
    cdTab.text.GetStringWidth = realSW
    WoW.now = NOW

    -- Hiding a cooldown's column keeps its characters (the Columns menu
    -- chooses columns, not people), and the choice can sync.
    local shaker = AltStable.Cooldowns.Column("cd_Leatherworking@Salt Shaker").field
    AltStable.SetColumnShown("cooldowns", shaker, false)
    eq("a hidden cooldown column goes", Labels(), "Transmute,Mooncloth")
    eq("  its owner stays", Names(), "Ann,Bob")
    check("  saved under a name the settings sync takes",
          AltStableConfig.sheetHiddenColumns["cooldowns." .. shaker] == true
          and AltStable.GoodColumnKey("cooldowns." .. shaker))
    local entries = T.ColumnMenuEntries({ id = "cooldowns", label = "Cooldowns", cdFields = true, fields = {} })
    local listed = {}
    for _, e in ipairs(entries) do if e.id then listed[e.id] = true end end
    check("  the Columns menu lists it to bring back", listed[shaker] == true)
    AltStable.ShowAllColumns("cooldowns")
    eq("  Show all brings it back", Labels(), "Transmute,Salt Shaker,Mooncloth")

    -- The note: the cooldown toast's rule; a click opens Notifications.
    VS.Update()
    eq("the note: toasts on", plain(note.text:GetText()), "Toasts: on")
    AltStableConfig.toastProfessions = { Leatherworking = false }
    VS.Update()
    eq("  one profession off", plain(note.text:GetText()), "Toasts: some professions")
    AltStableConfig.toastProfessions = nil
    Click(note)
    check("  a click opens Options on Notifications",
          T.optionsPanel:IsShown() and T.OptPages.notifications.scroll:IsShown())
    check("  and the strip goes with the grid", not VS.frame:IsShown())

    -- The sidebar's Skills opens the view last used.
    Open("skills")
    eq("Skills reopens on Cooldowns", Labels(), "Transmute,Salt Shaker,Mooncloth")
    Click(levelsTab)
    Open("summary"); Open("skills")
    check("  and on Skill Levels after that was chosen", levelsTab.line:IsShown()
          and Labels():find("Alchemy", 1, true) ~= nil)

    -- Nobody with a cooldown: how they get there.
    Click(cdTab)
    check("the empty note is hidden while there are cooldowns", not empty:IsShown())
    build({ cy = { guid = "cy", name = "Cy", class = "WARRIOR", level = 40, lastUpdate = 1 } })
    eq("no cooldown anywhere: no columns", Labels(), "")
    check("  the empty note says how they appear (no Recipe Book here: enable it, or sync)", empty:IsShown()
          and (empty:GetText() or ""):find("Enable the Recipe Book", 1, true) ~= nil, empty:GetText())
    -- With no column at all, a long note: the window still holds the strip.
    note.text._GetStringWidth = 600
    VS.Update()
    T.ResizeFrameToContent()
    local need = AltStable.LAYOUT.SIDEBAR_WIDTH + VS.MinWidth()
    check("  the window is at least as wide as the strip needs", T.frame:GetWidth() >= need,
          T.frame:GetWidth() .. " < " .. need)
    note.text._GetStringWidth = nil
    VS.Update()
    -- The empty note spans the whole grid and wraps in it, not a fixed width
    -- centred on the body that ran past a narrow window's edge.
    local p1, r1 = empty:GetPoint(1)
    local p2, r2 = empty:GetPoint(2)
    check("  the empty note runs from the Name column", p1 == "TOPLEFT" and r1 == T.frame.frozenScroll)
    check("  to the grid's right edge", p2 == "TOPRIGHT" and r2 == T.frame.bodyScroll)
    -- The footer: its three texts never overlap, however few columns.
    local bar = T.frame.totalsBar
    bar.left._GetStringWidth = 500
    T.ResizeFrameToContent()
    local footNeed = AltStable.LAYOUT.SIDEBAR_WIDTH + 2 * (10 + 500 + 16) + bar.mid:GetStringWidth()
    check("the window is at least as wide as the footer needs", T.frame:GetWidth() >= footNeed,
          T.frame:GetWidth() .. " < " .. footNeed)
    bar.left._GetStringWidth = nil
    T.ResizeFrameToContent()
    Click(levelsTab)
    check("  gone on Skill Levels", not empty:IsShown())

    -- With the Recipe Book (#545, stubbed: its rules are tested in
    -- test_professions): an owner with nothing recorded is a row, its cell
    -- where it stands, and the catalogue's cooldowns are columns.
    do
        local MOON = { key = "cd_Tailoring@Mooncloth", prof = "Tailoring", line = 197, label = "Mooncloth",
                       learn = 250, spells = { 18560 } }
        AltStable.CooldownCatalogue = function() return { MOON } end
        AltStable.CooldownStanding = function(char, entry)
            if char.name == "Tai" and entry == MOON then return "learnable", 260 end
        end
        build({ tai = { guid = "tai", name = "Tai", class = "MAGE", level = 60, lastUpdate = 1 },
                cy = { guid = "cy", name = "Cy", class = "WARRIOR", level = 40, lastUpdate = 1 } })
        Click(cdTab)
        eq("the Recipe Book's cooldowns are columns, none recorded", Labels(), "Mooncloth")
        eq("  an owner with nothing recorded is a row; no owner, none", Names(), "Tai")
        eq("  its cell says where it stands", Cell(1, 1), "Learnable")
        check("  no empty note", not empty:IsShown())
        AltStable.CooldownCatalogue, AltStable.CooldownStanding = nil, nil
    end

    Open("summary")
    AltStableConfig.sheetGroupByRealm, AltStableConfig.hiddenCharacters = heldGroup, heldHidden
end

------------------------------------------------------------
-- Recipe tooltips in Options (#542): the Recipe Book's box, who wants it
-- under it, the layout, and a recipe in the preview
------------------------------------------------------------
do
    local F = AltStable._test.OptTooltipFilter
    local function P(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local held = { AltStableConfig.professionsTooltips, AltStableConfig.professionsTooltipLayout }
    AltStableConfig.professionsTooltips, AltStableConfig.professionsTooltipLayout = nil, nil
    F.recipes:SetChecked(F.recipes._getter())
    F.refresh()
    check("the recipe box shows on, unset", F.recipes:GetChecked())
    eq("  who wants a recipe hangs under it", AltStable._test.OptWishTooltip.parentRow, F.recipes)
    eq("  and who can craft an item (#590)", AltStable._test.OptCraftersTooltip.parentRow, F.recipes)
    check("one per line is chosen, unset", F.recipeRadios[1]:GetChecked() and not F.recipeRadios[2]:GetChecked())
    local t = P(F.rtipText())
    check("the preview has a recipe", F.rtip:IsShown() and t:find("Pattern: Mooncloth", 1, true) ~= nil, t)
    check("  one per line: the group alone, then a character and its skill",
          t:find("/ Skill too low /", 1, true) ~= nil and t:find("  Cairne Bloodhoof|210, needs 250", 1, true) ~= nil, t)
    -- The Faction box is the recipes' too (#780), item counts on or off.
    do
        local was = { AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipScope, F.main:GetChecked() }
        AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipScope = true, "side"
        F.main:SetChecked(false)
        F.refresh()
        local s = P(F.rtipText())
        check("Faction ticked: the preview counts the Horde", s:find("+2 Horde characters", 1, true)
              and s:find("Jaina", 1, true) and not s:find("Thrall", 1, true), s)
        -- Ruleset alone: Thrall is on another one.
        AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipSameRuleset = nil, true
        F.refresh()
        s = P(F.rtipText())
        check("Ruleset ticked: the preview counts the PvP one", s:find("+1 PvP character", 1, true)
              and s:find("Cairne", 1, true) and not s:find("Thrall", 1, true), s)
        AltStableConfig.tooltipScope = "both"
        F.refresh()
        s = P(F.rtipText())
        check("  in a group of his own", s:find("Other ruleset \194\183 PvP", 1, true) and s:find("Thrall", 1, true), s)
        AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipSameRuleset = true, nil
        AltStableConfig.tooltipScope = "side"
        F.refresh()
        check("  the box stays usable with item counts off", F.faction:IsEnabled() and F.radios[1]:IsEnabled())
        F.recipes:SetChecked(false)
        F.refresh()
        check("  both off: greyed", not F.faction:IsEnabled() and not F.radios[1]:IsEnabled())
        F.recipes:SetChecked(true)
        AltStableConfig.tooltipSameFaction, AltStableConfig.tooltipScope = was[1], was[2]
        F.main:SetChecked(was[3])
        F.refresh()
    end
    F.recipeRadios[2]:GetScript("OnClick")(F.recipeRadios[2])
    eq("side by side saves 'side'", AltStableConfig.professionsTooltipLayout, "side")
    t = P(F.rtipText())
    check("  and the preview follows: the group and its names on one line",
          t:find("Skill too low|Cairne Bloodhoof (210, needs 250), Thrall (235, needs 250)", 1, true) ~= nil, t)
    -- A narrow page (a clamped window): the preview below the controls stays
    -- inside it, the long side-by-side text wrapping (Codex review of #547).
    for _, row in ipairs(F.rtip.lines) do row.right._GetStringWidth = 600 end
    F.page._GetWidth = 400
    F.refresh()
    local _, _, _, px = F.preview:GetPoint(1)
    check("narrow page: the preview sits below the controls", not F.preview.wide)
    check("  its right edge inside the page", px + F.preview:GetWidth() <= 400,
          px .. " + " .. F.preview:GetWidth())
    local wrapped = false
    for i = 1, F.rtip.n do
        local r = F.rtip.lines[i].right
        if r:IsShown() and r:CanWordWrap() and (r:GetWidth() or 0) > 0 then wrapped = true end
    end
    check("  the right-hand text wraps in what is left", wrapped)
    -- The page shrinking under an open preview (its OnSizeChanged runs Layout
    -- alone): fitted again to the new width.
    F.page._GetWidth = 2000
    F.refresh()
    check("on a wide page the long text fits unwrapped", F.preview:GetWidth() > 600)
    F.page._GetWidth = 400
    F.layout()
    _, _, _, px = F.preview:GetPoint(1)
    check("  the page shrinks: fitted again, inside it", px + F.preview:GetWidth() <= 400,
          px .. " + " .. F.preview:GetWidth())
    -- Narrower than the tooltip's preferred 280 plus its indent (Codex
    -- follow-up review of #547): below its preferred width, still inside.
    F.page._GetWidth = 300
    F.layout()
    _, _, _, px = F.preview:GetPoint(1)
    check("a 300-wide page: the preview narrower than its usual 280, inside the page",
          px + F.preview:GetWidth() <= 300 and F.rtip:GetWidth() < 280 and F.tip:GetWidth() < 280,
          px .. " + " .. F.preview:GetWidth() .. " (tips " .. F.tip:GetWidth() .. ", " .. F.rtip:GetWidth() .. ")")
    local wrapLine
    for i = 1, F.tip.n do if F.tip.lines[i].wrap then wrapLine = F.tip.lines[i] end end
    check("  a wrapped line narrows with it", wrapLine and wrapLine.left:GetWidth() <= F.tip:GetWidth() - 22)
    for _, row in ipairs(F.rtip.lines) do row.right._GetStringWidth = nil end
    F.page._GetWidth = nil
    F.refresh()
    F.recipeRadios[1]:GetScript("OnClick")(F.recipeRadios[1])
    eq("one per line saves 'lines'", AltStableConfig.professionsTooltipLayout, "lines")
    F.recipes:SetChecked(false); F.recipes:GetScript("OnClick")(F.recipes)
    eq("the recipe box off saves false (the tab's setting)", AltStableConfig.professionsTooltips, false)
    check("  the recipe preview goes", not F.rtip:IsShown())
    check("  and the layout greys", not F.recipeRadios[1]:IsEnabled() and not F.recipeRadios[2]:IsEnabled())
    F.recipes:SetChecked(true); F.recipes:GetScript("OnClick")(F.recipes)
    check("back on, the preview is back", F.rtip:IsShown())
    AltStableConfig.professionsTooltips, AltStableConfig.professionsTooltipLayout = held[1], held[2]
    F.refresh()
end

------------------------------------------------------------
-- Lockpicking and Comprehension columns, once someone has them (#565)
------------------------------------------------------------
do
    local T = AltStable._test
    local savedDB = AltStableDB
    local btnFor = {}
    for _, b in ipairs(T.sidebarBtns) do if b.sectionId then btnFor[b.sectionId] = b end end
    -- Skills' button opens the view last shown (Cooldowns, after earlier
    -- blocks): forgotten, so it opens Skill Levels.
    local function Open(id) T.ViewStrip.last = nil; btnFor[id]:GetScript("OnClick")(btnFor[id]) end
    local function Fields()
        local cols, out = T.ColumnLayout(), {}
        for i, c in ipairs(cols) do out[c.field] = i end
        return out
    end
    AltStable.EnsureSheetVisible()

    AltStableDB = {
        m = { guid = "m", name = "Mage Test", realm = "R", level = 20, riding = 0, lockpicking = 0, comprehension = 0 },
    }
    Open("summary"); Open("skills")
    local f = Fields()
    check("nobody has them: no Lockpicking column", f.lockpicking == nil)
    check("  nor Comprehension", f.comprehension == nil)
    check("  Riding is always offered", f.riding ~= nil)

    -- A record with no name yet (a first scan) isn't listed, so it brings
    -- no column with every cell blank (Codex review of #570).
    AltStableDB.u = { guid = "u", realm = "R", level = 20, lockpicking = 40, lockpickingMax = 100 }
    Open("summary"); Open("skills")
    check("an unnamed record with Lockpicking: no column", Fields().lockpicking == nil)
    AltStableDB.u = nil

    AltStableDB.r = { guid = "r", name = "Rogue Test", realm = "R", level = 20, lockpicking = 40, lockpickingMax = 100 }
    Open("summary"); Open("skills")
    f = Fields()
    check("a rogue with Lockpicking: its column", f.lockpicking ~= nil)
    check("  after Riding", f.lockpicking and f.riding and f.lockpicking > f.riding)
    check("  and still no Comprehension", f.comprehension == nil)

    AltStable.SetCharacterHidden("r", true)
    Open("summary"); Open("skills")
    check("the rogue hidden: no Lockpicking column", Fields().lockpicking == nil)
    AltStable.SetShowingHidden(true)
    Open("summary"); Open("skills")
    check("  shown again with Show hidden: back", Fields().lockpicking ~= nil)
    AltStable.SetShowingHidden(false)
    AltStable.SetCharacterHidden("r", false)

    AltStableDB.m.comprehension, AltStableDB.m.comprehensionMax = 7, 45
    Open("summary"); Open("skills")
    f = Fields()
    check("Comprehension recorded: its column, after Lockpicking",
          f.comprehension ~= nil and f.lockpicking ~= nil and f.comprehension > f.lockpicking)
    AltStable.SetColumnShown("skills", "comprehension", false)
    check("  which the Columns menu can hide", Fields().comprehension == nil)
    AltStable.SetColumnShown("skills", "comprehension", true)

    AltStableDB = savedDB
    Open("summary")
end

------------------------------------------------------------
-- Reputations, one row per faction (#566)
------------------------------------------------------------
-- A view of the Reputations tab, as Cooldowns is of Skills: the rows are the
-- factions the listed characters hold, the columns the characters, chosen with
-- the Columns menu and kept on this computer (repLayout).
do
    local T = AltStable._test
    local savedDB, savedLayout = AltStableDB, AltStableConfig.repLayout
    local savedHidden = AltStableConfig.sheetHiddenColumns
    local btnFor = {}
    for _, b in ipairs(T.sidebarBtns) do if b.sectionId then btnFor[b.sectionId] = b end end
    local function Open(id) T.ViewStrip.last = nil; btnFor[id]:GetScript("OnClick")(btnFor[id]) end
    local function Active() local cols = T.ColumnLayout(); return cols end
    local function Rows()
        local out = {}
        for _, item in ipairs(T.DisplayList()) do out[#out + 1] = item end
        return out
    end
    local function Names()
        local out = {}
        for _, item in ipairs(T.DisplayList()) do out[#out + 1] = item.data and item.data.name or "?" end
        return table.concat(out, ",")
    end
    local function ColNames()
        local out = {}
        for _, c in ipairs(T.ColumnLayout()) do out[#out + 1] = c.char and c.char.name or c.field end
        return table.concat(out, ",")
    end
    local function MenuHas(id)
        for _, e in ipairs(T.ColumnMenuEntries(T.ActiveSection())) do if e.id == id then return e end end
    end

    AltStable.EnsureSheetVisible()
    AltStableConfig.repLayout = nil
    AltStableConfig.sheetHiddenColumns = nil
    AltStableDB = {
        a = { guid = "a", name = "Aa Surname", class = "MAGE", level = 60, realm = "R",
              rep_72 = 6, rep_72_v = 100, rep_72_max = 12000, rep_47 = 5 },
        b = { guid = "b", name = "Bb Other", class = "ROGUE", level = 20, realm = "R",
              rep_72 = 8, rep_2779 = 4, rep_2779_v = 0, rep_2779_max = 3000 },
        h = { guid = "h", name = "Hh Hidden", class = "WARRIOR", level = 30, realm = "R", rep_76 = 5 },
        u = { guid = "u", realm = "R", rep_81 = 5 },            -- no name yet: not listed
    }
    AltStable.SetCharacterHidden("h", true)

    -- The switch, from the character layout.
    Open("rep")
    eq("Reputations opens one row per character", T.ActiveSection().id, "rep")
    local entry = MenuHas("__layout")
    check("its Columns menu offers One row per faction", entry ~= nil and entry.text:find("One row per faction", 1, true) ~= nil)
    check("  unchecked", entry and entry.text:find("60:60:60", 1, true) ~= nil)
    check("  second, under the title", T.ColumnMenuEntries(T.ActiveSection())[2].id == "__layout")
    T.colBtn._GetRight, T.colBtn._GetBottom = 900, 700
    T.OpenColumnMenu(T.colBtn)
    T.MenuClick("__layout")
    eq("picking it saves the layout", AltStableConfig.repLayout, "factions")
    eq("  and switches to the faction view", T.ActiveSection().id, "repFactions")
    check("  the menu it came from closes", not T.MenuIsShown())
    check("  the Columns button stays", T.colBtn:IsShown())
    local lit
    for _, b in ipairs(T.sidebarBtns) do if b.sectionId == "rep" then lit = b end end
    local ar, ag, ab = AltStable.GetAccentRGB()
    local lr, lg, lb = lit.lbl:GetTextColor()
    check("  the sidebar still lights Reputations", lr == ar and lg == ag and lb == ab)

    -- Columns: the listed characters, first names, class colour; rows: their factions.
    eq("a column per listed character, by name", ColNames(), "Aa Surname,Bb Other")
    local cols = T.ColumnLayout()
    check("  headed by the first name", cols[1].label:find("Aa", 1, true) ~= nil and not cols[1].label:find("Surname", 1, true))
    check("  class-coloured", cols[1].label:find(AltStable.ClassColor("MAGE"), 1, true) == 1)
    check("  the full name and level in the header's tooltip",
          cols[1].headerTip:find("Aa Surname", 1, true) == 1 and cols[1].headerTip:find("Level 60", 1, true) ~= nil)
    eq("rows: the factions they hold, in the game's order", Names(), "Stormwind,Ironforge,High Order")
    check("  not the hidden character's, nor the unnamed record's",
          not Names():find("Orgrimmar", 1, true) and not Names():find("Thunder", 1, true))
    eq("the frozen column is the faction, wider than Name", select(2, T.FrozenWidth()), 200)
    eq("  its header says so", T.NameHeader().label:GetText(), "Faction")
    -- The longest name fits its label (the stub's text width, 5 per letter:
    -- MODELLED; the PR asks for a look in game).
    local probe = T.frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    probe:SetText("Theramore Expeditionary Force")
    check("  \"Theramore Expeditionary Force\" fits the faction column",
          probe:GetUnboundedStringWidth() <= select(2, T.FrozenWidth())
          and T.FrozenRows()[1].nameLabel:GetWidth() == select(2, T.FrozenWidth()))

    -- The rows drawn: the cells, their hover, the frozen half.
    local _, _, _, rows = T.ColumnLayout()
    local first = rows[1]
    eq("Stormwind for the mage: Honored", first.cells[1]:GetText(), AltStable._test.FormatReputation(6))
    eq("  for the rogue: Exalted", first.cells[2]:GetText(), AltStable._test.FormatReputation(8))
    local tip = first.repTips[1]
    check("  its hover names the faction and the character",
          tip.factionLabel:find("Stormwind", 1, true) == 1 and tip.factionLabel:find("Aa Surname", 1, true) ~= nil)
    eq("  with the standing", tip.standing, "Honored")
    eq("  and the progress", tip.progress, "100 / 12000")
    eq("Ironforge for the rogue: nothing met, an empty cell", rows[2].cells[2]:GetText(), "")
    check("  and no hover", rows[2].repTips[2].standing == nil)
    local ho = T.DisplayList()[3].data
    eq("High Order's real 0 progress is kept on its row", tostring(ho.c_b_v) .. "/" .. tostring(ho.c_b_max), "0/3000")
    local frows = T.FrozenRows()
    eq("the frozen half shows the faction", frows[1].nameLabel:GetText(), "|cffffffffStormwind|r")
    check("  is no character: no menu on right-click", frows[1].nameTipBtn.charData == nil
          and frows[1].nameTipBtn.factionData ~= nil)
    check("  nor lights a character", frows[1].markGuid == nil and first.markGuid == nil)

    -- Reuse within the view's own pool: a pooled row shows another faction.
    AltStable.SetColumnShown("rep", "rep_72", false)
    _, _, _, rows = T.ColumnLayout()
    eq("hiding Stormwind (the character layout's own choice) drops its row", Names(), "Ironforge,High Order")
    check("  the same pooled row now reads Ironforge's hover",
          rows[1].repTips[1].factionLabel:find("Ironforge", 1, true) == 1 and rows[1].repTips[1].standing == "Friendly")
    check("  the cell that showed Exalted for the rogue is empty now, with no hover",
          rows[1].cells[2]:GetText() == "" and rows[1].repTips[2].standing == nil)
    AltStable.SetColumnShown("rep", "rep_2779", false)
    _, _, _, rows = T.ColumnLayout()
    check("  one row left: the next pooled row is a filler, its hovers off",
          #T.DisplayList() == 1 and not rows[2].repTips[2]:IsShown())
    AltStable.SetColumnShown("rep", "rep_2779", true)
    entry = MenuHas("rep_72")
    check("  and the menu still lists it, unchecked, to bring it back",
          entry ~= nil and entry.text:find("60:60:60", 1, true) ~= nil)
    T.OpenColumnMenu(T.colBtn)
    T.MenuClick("rep_72")
    eq("  picking it brings it back", Names(), "Stormwind,Ironforge,High Order")
    AltStable.CloseCharacterMenu()

    -- Show all factions clears only the faction choices.
    AltStableConfig.sheetHiddenColumns = { ["rep.rep_72"] = true, ["rep.rep_47"] = true, ["rep.rep_2779"] = true,
                                            ["rep.level"] = true }
    AltStable.RefreshSheet()
    eq("every faction hidden: no rows", #Rows(), 0)
    eq("  and why, with the way back", T.EmptyText(), "Every faction is hidden. Columns > Show all factions.")
    check("  Show all factions is offered", MenuHas("__allFactions") and not MenuHas("__allFactions").disabled)
    T.OpenColumnMenu(T.colBtn)
    T.MenuClick("__allFactions")
    AltStable.CloseCharacterMenu()
    eq("Show all factions (from the menu) brings them all", Names(), "Stormwind,Ironforge,High Order")
    eq("  and keeps the character layout's hidden Level", AltStableConfig.sheetHiddenColumns["rep.level"], true)
    check("  the empty text goes", T.EmptyText() == nil)
    AltStableConfig.sheetHiddenColumns = nil

    -- Sorting: by a character's standing, unmet last, ties in the game's order.
    local hdrs = select(2, T.ColumnLayout())
    hdrs[2]:GetScript("OnClick")(hdrs[2], "LeftButton")
    eq("a character's header sorts by its standing, highest first", Names(), "Stormwind,High Order,Ironforge")
    hdrs = select(2, T.ColumnLayout())
    hdrs[2]:GetScript("OnClick")(hdrs[2], "LeftButton")
    eq("  then lowest first, unmet still last", Names(), "High Order,Stormwind,Ironforge")
    -- A tie in standing goes in the game's order, whichever the direction.
    AltStableDB.b.rep_47 = 8
    AltStable.RefreshSheet()
    eq("  lowest first, a tie at Exalted in the game's order: Stormwind, Ironforge", Names(), "High Order,Stormwind,Ironforge")
    hdrs = select(2, T.ColumnLayout())
    hdrs[2]:GetScript("OnClick")(hdrs[2], "LeftButton")
    eq("  highest first: the tie still in the game's order", Names(), "Stormwind,Ironforge,High Order")
    AltStableDB.b.rep_47 = nil
    AltStable.RefreshSheet()
    T.NameHeader():GetScript("OnClick")(T.NameHeader(), "LeftButton")
    eq("the Faction header: the game's order", Names(), "Stormwind,Ironforge,High Order")
    T.NameHeader():GetScript("OnClick")(T.NameHeader(), "LeftButton")
    eq("  then reversed", Names(), "High Order,Ironforge,Stormwind")
    T.NameHeader():GetScript("OnClick")(T.NameHeader(), "LeftButton")

    -- A character's header: its right-click opens that character's menu.
    hdrs = select(2, T.ColumnLayout())
    check("a character's header hears the right button", WoW.handlesClick(hdrs[1], "RightButton"))
    hdrs[1]:GetScript("OnClick")(hdrs[1], "RightButton")
    check("  which opens the character's menu", T.MenuIsShown())
    check("  that character's", table.concat(T.MenuLabels(), "|"):find("Aa Surname", 1, true) ~= nil,
          table.concat(T.MenuLabels(), "|"))
    AltStable.CloseCharacterMenu()
    check("  sorting is unchanged by it", (T.SortState()) == "factionOrder")

    -- Refreshed with the same columns, the headers follow the characters.
    AltStableDB.a.level = 61
    AltStable.RefreshSheet()
    hdrs = select(2, T.ColumnLayout())
    check("a refresh rebinds a header to the current record", hdrs[1].col.headerTip:find("Level 61", 1, true) ~= nil)
    AltStable.SetShowingHidden(true)
    AltStable.RefreshSheet()
    eq("Show hidden: the hidden character's column comes", ColNames(), "Aa Surname,Bb Other,Hh Hidden")
    check("  greyed", T.ColumnLayout()[3].label:find("|cff808080", 1, true) == 1)
    check("  with its faction", Names():find("Orgrimmar", 1, true) ~= nil)
    AltStable.SetShowingHidden(false)
    AltStable.RefreshSheet()

    -- A refresh keeps the place it was scrolled to.
    for i = 1, 12 do
        local g = "s" .. i
        AltStableDB[g] = { guid = g, name = "Scroll" .. string.char(64 + i) .. " X", class = "PRIEST", level = 10,
                           realm = "R", rep_72 = 5, rep_69 = 5, rep_54 = 5, rep_76 = 5, rep_81 = 5, rep_68 = 5,
                           rep_530 = 5, rep_529 = 5, rep_609 = 5, rep_59 = 5, rep_576 = 5, rep_749 = 5,
                           rep_270 = 5, rep_910 = 5, rep_589 = 5, rep_21 = 5, rep_369 = 5, rep_470 = 5,
                           rep_577 = 5, rep_87 = 5, rep_349 = 5, rep_809 = 5, rep_909 = 5, rep_92 = 5, rep_93 = 5 }
    end
    AltStable.RefreshSheet()
    local hs = T.HScrollBar()
    local _, maxH = hs:GetMinMaxValues()
    check("a wide roster scrolls sideways", (tonumber(maxH) or 0) > 0)
    local body = T.BodyScroll()
    -- The stub's scroll frame remembers nothing: it does here, for the test.
    local realSetV = body.SetVerticalScroll
    body.SetVerticalScroll = function(self, v) self._GetVerticalScroll = v; return realSetV(self, v) end
    hs:SetValue(math.min(120, maxH))
    body:SetVerticalScroll(40)
    AltStable.RefreshSheet()
    eq("a refresh keeps the horizontal place", hs:GetValue(), math.min(120, maxH))
    eq("  and the vertical one", body:GetVerticalScroll(), 40)
    -- Drawn where it is: at 40 the first row in view is the second faction,
    -- and the pooled pair showing it sits at that faction's place (Codex review of #574).
    local firstShown = T.DisplayList()[2].data.name
    local _, _, _, prow = T.ColumnLayout()
    local _, _, _, _, py = prow[1]:GetPoint(1)
    eq("  the first pooled row shows the second faction", T.FrozenRows()[1].nameLabel:GetText(), "|cffffffff" .. firstShown .. "|r")
    eq("  at the second faction's place", py, -AltStable.LAYOUT.ROW_HEIGHT)
    local _, _, _, _, fy = T.FrozenRows()[1]:GetPoint(1)
    eq("  its frozen half too", fy, -AltStable.LAYOUT.ROW_HEIGHT)
    body:GetScript("OnVerticalScroll")(body, 5 * AltStable.LAYOUT.ROW_HEIGHT)
    _, _, _, _, py = prow[1]:GetPoint(1)
    eq("scrolled five rows: the first pooled row at the sixth faction's place", py, -5 * AltStable.LAYOUT.ROW_HEIGHT)
    eq("  showing it", T.FrozenRows()[1].nameLabel:GetText(), "|cffffffff" .. T.DisplayList()[6].data.name .. "|r")
    body.SetVerticalScroll(body, 9999)
    AltStable.RefreshSheet()
    eq("  a vertical place past the end is clamped to the last row", body:GetVerticalScroll(), #T.DisplayList() * AltStable.LAYOUT.ROW_HEIGHT - body:GetHeight())
    for i = 1, 12 do AltStableDB["s" .. i] = nil end
    AltStable.RefreshSheet()
    eq("  clamped when the roster shrinks", hs:GetValue(), math.min(120, select(2, hs:GetMinMaxValues())))
    body.SetVerticalScroll = realSetV; body._GetVerticalScroll = nil

    -- Grouped as the grid groups them: ruleset, then faction, then name.
    local heldDB, heldFaction = AltStableDB, AltStableConfig.sheetGroupByFaction
    AltStableConfig.sheetGroupByFaction = true
    AltStableDB = {
        p1 = { guid = "p1", name = "Apvp Al", faction = "Alliance", ruleset = "PvP", class = "MAGE", rep_72 = 5 },
        p2 = { guid = "p2", name = "Bpvp Ho", faction = "Horde", ruleset = "PvP", class = "MAGE", rep_76 = 5 },
        n1 = { guid = "n1", name = "Cnor Ho", faction = "Horde", ruleset = "Normal", class = "MAGE", rep_76 = 5 },
        n2 = { guid = "n2", name = "Dnor Al", faction = "Alliance", ruleset = "Normal", class = "MAGE", rep_72 = 5 },
    }
    AltStable.RefreshSheet()
    eq("characters by ruleset, then faction, then name", ColNames(), "Dnor Al,Cnor Ho,Apvp Al,Bpvp Ho")
    AltStableDB, AltStableConfig.sheetGroupByFaction = heldDB, heldFaction
    AltStable.RefreshSheet()
    -- Empty states.
    AltStableDB = { h = AltStableDB.h }
    AltStable.RefreshSheet()
    eq("no character shown: says so, and where the hidden ones are", T.EmptyText(),
       "No characters are shown. Show hidden characters from the footer.")
    AltStableDB = { n = { guid = "n", name = "New One", class = "MAGE", level = 1, realm = "R" } }
    AltStable.RefreshSheet()
    eq("no reputation recorded: says how they come", T.EmptyText(),
       "No reputation recorded yet for the characters shown. Log in on a character to record its reputations.")

    -- Round trips: a plugin and Skills, and back.
    AltStableDB = savedDB
    AltStable.RefreshSheet()
    local plugin
    for _, b in ipairs(T.sidebarBtns) do if b.sectionId == nil and b ~= btnFor.options then plugin = plugin or b end end
    T.ViewStrip.last = nil
    Open("skills")
    check("leaving for Skills puts Name back", T.NameHeader().label:GetText() == "Name" and select(2, T.FrozenWidth()) == 140)
    check("  and hides the empty text", T.EmptyText() == nil)
    Open("rep")
    eq("the sidebar's Reputations reopens the faction view", T.ActiveSection().id, "repFactions")
    eq("  with the faction column", select(2, T.FrozenWidth()), 200)
    -- Skills keeps Cooldowns through a visit to Reputations.
    local _, cdTab = T.ViewTabs()
    btnFor.skills:GetScript("OnClick")(btnFor.skills)
    cdTab:GetScript("OnClick")(cdTab)
    btnFor.rep:GetScript("OnClick")(btnFor.rep)
    btnFor.skills:GetScript("OnClick")(btnFor.skills)
    eq("Skills still reopens Cooldowns after Reputations", T.ActiveSection().id, "cooldowns")
    -- A plugin tab and back.
    local pbtn
    for _, b in ipairs(T.sidebarBtns) do
        if b.sectionId and not btnFor[b.sectionId] then pbtn = b end
    end
    for id, b in pairs(btnFor) do
        if id ~= "summary" and id ~= "gear" and id ~= "skills" and id ~= "rep" and id ~= "options" then pbtn = pbtn or b end
    end
    btnFor.rep:GetScript("OnClick")(btnFor.rep)
    if pbtn then
        pbtn:GetScript("OnClick")(pbtn)
        check("  a plugin tab takes over: no empty text, no faction grid",
              T.EmptyText() == nil and T.ActiveSection()._isPlugin and not AltStable._dataBG:IsShown())
        btnFor.rep:GetScript("OnClick")(btnFor.rep)
        eq("  and back, the faction view again", T.ActiveSection().id, "repFactions")
        check("  with its rows, or the reason it has none", #Rows() > 0 or T.EmptyText() ~= nil)
    end

    -- Back to one row per character.
    T.OpenColumnMenu(T.colBtn)
    T.MenuClick("__layout")
    eq("picking it again goes back to one row per character", T.ActiveSection().id, "rep")
    eq("  saved", AltStableConfig.repLayout, nil)
    eq("  Name is back", select(2, T.FrozenWidth()), 140)
    Open("rep")
    eq("  and Reputations opens that way", T.ActiveSection().id, "rep")

    AltStable.SetCharacterHidden("h", false)
    AltStableDB, AltStableConfig.repLayout, AltStableConfig.sheetHiddenColumns = savedDB, savedLayout, savedHidden
    Open("summary")
end

------------------------------------------------------------
-- OpenSheetOn (#440): the public door to a module's tab
------------------------------------------------------------
do
    local function chat(s)
        for _, l in ipairs(WoW.chatOut) do if tostring(l):find(s, 1, true) then return true end end
        return false
    end
    local savedPlugins = AltStableConfig.plugins
    local ok, why = AltStable.OpenSheetOn("nope")
    check("a key AltStable doesn't know: false, unknown", ok == false and why == "unknown")

    AltStableConfig.plugins = { loremaster = false }
    WoW.chatOut = {}
    ok, why = AltStable.OpenSheetOn("loremaster")
    check("a module switched off: false, disabled", ok == false and why == "disabled", tostring(why))
    check("  said in chat, by its name", chat("Loremaster is switched off"))

    -- Switched on, not loaded: loaded now, opened once it registers.
    AltStableConfig.plugins = { loremaster = true }
    WoW.loaded.AltStableLoremaster, WoW.loadCalls = nil, {}
    ok, why = AltStable.OpenSheetOn("loremaster", { args = { "quest", 42 } })
    check("not loaded: loading", ok == true and why == "loading", tostring(why))
    eq("  its addon loaded", WoW.loadCalls[1], "AltStableLoremaster")
    local opened, keptUp, activated = nil, nil, 0
    AltStable.RegisterPlugin({
        id = "loremaster", label = "Loremaster", _isPlugin = true,
        OnActivate = function() activated = activated + 1 end,
        OnOpen = function(...) opened = { ... }; keptUp = AltStable._keepGameUIOnOpen end,
    })
    eq("  nothing opens in the registering frame", activated, 0)
    WoW.flushTimers()
    check("  its tab opens once it registered", activated == 1 and opened and opened[1] == "quest" and opened[2] == 42)
    check("  the sheet shown", AltStable._test.frame:IsShown())
    opened = nil
    WoW.flushTimers()
    check("  once", opened == nil)

    -- Registered: opened at once; keepGameUI only for that open.
    ok, why = AltStable.OpenSheetOn("loremaster", { keepGameUI = true, args = { "again" } })
    check("registered: opened at once", ok == true and why == nil and opened and opened[1] == "again")
    eq("  keepGameUI is up during that open", keptUp, true)
    eq("  and gone after it", AltStable._keepGameUIOnOpen, nil)
    AltStable.OpenSheetOn("loremaster")
    eq("  an open without it doesn't keep the UI", keptUp, nil)

    -- (What the showcase does with keepGameUI: tested with the showcase's
    -- own block, where it still runs.)
    local sheet = AltStable._test.frame

    -- A load that fails: false, said in chat.
    WoW.loaded.AltStableInstances = nil
    local realLoad = C_AddOns.LoadAddOn
    C_AddOns.LoadAddOn = function() return false, "DISABLED" end
    WoW.chatOut = {}
    AltStableConfig.plugins = { instances = true }
    ok, why = AltStable.OpenSheetOn("instances")
    check("a load that fails: false, not loaded", ok == false and why == "not loaded", tostring(why))
    check("  said in chat", chat("could not load Instances"))
    C_AddOns.LoadAddOn = realLoad

    -- An open waiting on a load is checked again when it runs (Codex
    -- follow-up on #587). Stand-in modules, so no real one's state changes.
    local lod = AltStable.LOD_PLUGINS
    local nLod = #lod
    for _, k in ipairs({ "late1", "late2", "late3" }) do
        lod[#lod + 1] = { key = k, addon = "AltStableTest_" .. k, label = "Late " .. k }
    end
    local lateOpened = {}
    local function RegisterLate(k)
        AltStable.RegisterPlugin({ id = k, label = "Late " .. k, _isPlugin = true, OnActivate = function() end,
            OnOpen = function() lateOpened[k] = (lateOpened[k] or 0) + 1 end })
    end
    AltStableConfig.plugins = {}

    -- Switched off between the call and the register: not opened.
    ok, why = AltStable.OpenSheetOn("late1")
    check("switched off while loading: the call was accepted", ok == true and why == "loading", tostring(why))
    AltStableConfig.plugins = { late1 = false }
    RegisterLate("late1")
    WoW.flushTimers()
    eq("  switched off before it registered: not opened", lateOpened.late1, nil)
    AltStableConfig.plugins = {}

    -- A later open of a registered tab wins over one still loading.
    AltStable.OpenSheetOn("late2")
    opened = nil
    ok = AltStable.OpenSheetOn("loremaster", { args = { "newer" } })
    check("a newer open of a loaded tab: opened", ok == true and opened and opened[1] == "newer")
    RegisterLate("late2")
    WoW.flushTimers()
    eq("  the older one, loaded after it, doesn't open", lateOpened.late2, nil)

    -- Even when the older one's open is already set for the next frame.
    AltStable.OpenSheetOn("late3")
    RegisterLate("late3")          -- its open is scheduled now
    opened = nil
    AltStable.OpenSheetOn("loremaster", { args = { "newest" } })
    WoW.flushTimers()
    eq("  scheduled before the newer open: still dropped", lateOpened.late3, nil)
    check("  the newer tab stays", opened and opened[1] == "newest")

    -- A later load wins over an earlier load too.
    lod[#lod + 1] = { key = "late4", addon = "AltStableTest_late4", label = "Late late4" }
    lod[#lod + 1] = { key = "late5", addon = "AltStableTest_late5", label = "Late late5" }
    AltStable.OpenSheetOn("late4")
    AltStable.OpenSheetOn("late5")
    RegisterLate("late4"); RegisterLate("late5")
    WoW.flushTimers()
    check("two loads: only the newer opens", lateOpened.late4 == nil and lateOpened.late5 == 1)
    lod[#lod + 1] = { key = "late6", addon = "AltStableTest_late6", label = "Late late6" }
    lod[#lod + 1] = { key = "late7", addon = "AltStableTest_late7", label = "Late late7" }
    AltStable.OpenSheetOn("late6")
    RegisterLate("late6")          -- scheduled
    AltStable.OpenSheetOn("late7") -- a newer load, before that frame
    WoW.flushTimers()
    eq("  a newer load drops one already scheduled", lateOpened.late6, nil)
    for i = #lod, nLod + 1, -1 do lod[i] = nil end

    -- A loaded module hears its toggle (the bank's tab, #440, #446).
    local heard = {}
    AltStable.RegisterPlugin({ id = "toggle440", label = "T", _isPlugin = true, OnActivate = function() end,
        OnEnabledChanged = function(on) heard[#heard + 1] = on end })
    AltStable.SetPluginEnabled("toggle440", false)
    AltStable.SetPluginEnabled("toggle440", true)
    check("a plugin hears it switched off, then on", heard[1] == false and heard[2] == true)

    AltStableConfig.plugins = savedPlugins
    sheet:Hide()
end

------------------------------------------------------------
-- Docked as the bank's drawer (#446)
------------------------------------------------------------
do
    local T = AltStable._test
    local f = T.frame
    local dock = T.dock
    if f:IsShown() then f:Hide() end
    local savedAnim, savedCompact = AltStableConfig.enableOpenAnimation, AltStableConfig.sidebarCompact
    AltStableConfig.enableOpenAnimation = true
    AltStableConfig.sidebarCompact = false
    -- The window where the player left it, at a size it asked for.
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 120, -80)
    AltStable.RequestWindowSize(900, 600)
    local fullSidebar = f.sidebar:GetWidth()

    -- A tab like Warband: its preferred size, then its floor under the title.
    -- Already up, it sizes itself again from OnOpen, as Warband does.
    local acts, isUp = 0, false
    local function Size446()
        AltStable.RequestPluginSize(740)
        AltStable.EnsureWindowMinSize(AltStable.LAYOUT.SIDEBAR_WIDTH + 1 + 740, 30 + 1 + 470)
    end
    AltStable.RegisterPlugin({ id = "dock446", label = "Dock 446", _isPlugin = true,
        OnActivate = function() acts = acts + 1; isUp = true; Size446() end,
        OnDeactivate = function() isUp = false end,
        OnOpen = function() if isUp then Size446() end end })
    local bank = CreateFrame("Frame", "TestBank446", UIParent)
    bank:SetSize(560, 460)
    bank:SetFrameStrata("HIGH")
    bank:SetFrameLevel(40)
    local closes, undocks = 0, 0
    local opts = {
        open = function() AltStable._OpenPluginTab("dock446") end,
        onClose = function() closes = closes + 1 end,
        onUndocked = function() undocks = undocks + 1 end,
    }

    eq("no host: no dock", AltStable._DockWindow(nil, opts), false)
    -- Blizzard's windows' strata (#658): the merchant, profession and bag
    -- windows come in front of it when clicked, and it in front of them.
    eq("the window is MEDIUM, as Blizzard's windows are", f:GetFrameStrata(), "MEDIUM")
    local levelBefore = f:GetFrameLevel()
    check("  (the sheet's own level isn't the drawer's)", levelBefore ~= 41, tostring(levelBefore))
    eq("docks beside the bank", AltStable._DockWindow(bank, opts), true)
    local clip = dock.clip
    check("  the window is shown", f:IsShown())
    eq("  on its tab", acts, 1)
    check("  in a frame that clips it", f:GetParent() == clip and clip:DoesClipChildren())
    local p, rel, rp = clip:GetPoint(1)
    check("  whose left edge is the bank's right one", p == "TOPLEFT" and rel == bank and rp == "TOPRIGHT")
    eq("  the clip frame never resizes: to the screen's corner", select(2, clip:GetPoint(2)), UIParent)
    eq("  in the bank's strata", f:GetFrameStrata(), "HIGH")
    eq("  the clip frame too", clip:GetFrameStrata(), "HIGH")
    -- Raised to the top of its strata, the sheet just above the clip frame:
    -- addon frames there (RestedXP's arrow, at the bottom with Blizzard's
    -- windows) go under the drawer (#597).
    local raisedTo = clip:GetFrameLevel()
    check("  the clip frame raised (the stub's Raise moves its level)", raisedTo > 1, tostring(raisedTo))
    eq("  the sheet just above it", f:GetFrameLevel(), raisedTo + 1)
    AltStable._DockRaise()
    check("  raised again (the host raised): higher", clip:GetFrameLevel() > raisedTo, tostring(clip:GetFrameLevel()))
    eq("  the sheet still just above", f:GetFrameLevel(), clip:GetFrameLevel() + 1)
    check("  not clamped (it starts off its own left edge)", not f:IsClampedToScreen())
    check("  maximize and the sidebar button hidden", not f.maxBtn:IsShown() and not f.navBtn:IsShown())
    eq("  the sidebar shows icons only", f.sidebar:GetWidth(), 55)
    eq("  the player's setting untouched", AltStableConfig.sidebarCompact, false)
    local wantH = math.max(460, 501, 30 + AltStable.GetSidebarFloor())
    eq("  as tall as the bank, or its floors", f:GetHeight(), wantH)
    check("  the tab's floor counts", f:GetHeight() >= 501)
    eq("  the drawer's floor is the window's (#633: both at the tightest step)",
       AltStable.GetSidebarFloor(), AltStable.GetSidebarRequiredHeight())
    eq("  the tab's width", f:GetWidth(), AltStable.LAYOUT.SIDEBAR_WIDTH + 1 + 740)
    eq("  no opening fade", T.OpenAnimTick(), nil)
    eq("  at full alpha", f:GetAlpha(), 1)
    local x0
    p, rel, rp, x0 = f:GetPoint(1)
    check("  starting flush behind the bank", rel == clip and p == "TOPLEFT" and x0 == -f:GetWidth(), tostring(x0))
    local win, closing = AltStable._DockedWindow()
    check("  docked, coming out", win == f and closing == false)

    local function tick(dt) local fn = dock.runner:GetScript("OnUpdate"); if fn then fn(dock.runner, dt) end end
    local function X() return select(4, f:GetPoint(1)) end
    tick(0.1)
    check("half way: sliding", X() > x0 and X() < 0, tostring(X()))
    check("  eased out: past half way at half the time", X() > x0 / 2, tostring(X()))
    -- A change of size mid-slide (Warband's view switch) lands at once: two
    -- runners placing the window would fight over its anchor.
    local slideX, w0 = X(), f:GetWidth()
    AltStable.AnimateWindowChange(function() AltStable.RequestWindowSize(w0 + 100, 300) end)
    local wr = T.WindowAnimRunner()
    check("  a resize mid-slide isn't a trip of its own", not (wr and wr:GetScript("OnUpdate")))
    eq("  it lands at once", f:GetWidth(), w0 + 100)
    eq("  the slide keeps its place", X(), slideX)
    AltStable.RequestWindowSize(w0, 300)
    tick(0.15)
    eq("then it stops, flush with the bank", X(), 0)
    check("  the runner off", dock.runner:GetScript("OnUpdate") == nil)

    -- Docked, the window stays the drawer.
    AltStable.SetWindowMaximized(true)
    check("maximize does nothing", not AltStable.IsWindowMaximized())
    AltStable.SetSidebarCompact(true)
    eq("  nor the sidebar button", AltStableConfig.sidebarCompact, false)
    local pos = AltStableConfig.windowPosition
    f._moving = nil
    T.titleBar:GetScript("OnDragStart")(T.titleBar)
    check("  nor a drag", not f._moving)
    T.titleBar:GetScript("OnDragStop")(T.titleBar)
    check("  and its place isn't saved as the player's", AltStableConfig.windowPosition == pos)
    local tall = f:GetHeight() + 100
    AltStable.EnsureWindowMinSize(0, tall)
    eq("a taller floor raises the drawer", f:GetHeight(), tall)
    AltStable.RequestWindowSize(1000, 300)
    eq("  and holds it: the height is the dock's", f:GetHeight(), tall)
    eq("  the width is the request's", f:GetWidth(), 1000)
    -- Short of room right of the bank, it narrows, keeping room for the tabs.
    -- (The stub works the bank's edge out from its anchors: given here.)
    local floorW = AltStable.LAYOUT.SIDEBAR_WIDTH + 1 + 740
    eq("the tab's floor is the dock's", dock.minW, floorW)
    bank.GetRight = function() return UIParent:GetWidth() - 1000 end
    AltStable.RequestWindowSize(5000, 300)
    local roomW = 1000 * UIParent:GetEffectiveScale() / f:GetEffectiveScale() - dock.EDGE
    check("the screen's right edge narrows it", math.abs(f:GetWidth() - roomW) < 0.01, tostring(f:GetWidth()))
    -- Less room than the tab's floor: the floor holds, or its toolbar loses
    -- controls (Codex on #591).
    bank.GetRight = function() return UIParent:GetWidth() - 300 end
    AltStable.RequestWindowSize(5000, 300)
    eq("  never under the tab's floor", f:GetWidth(), floorW)
    bank.GetRight = nil
    AltStable.RequestWindowSize(796, 300)

    -- A resize on its way when the drawer shuts (Single to Combined, then the
    -- tab at once): it lands first, and the slide measures its end width.
    AltStable.AnimateWindowChange(function() AltStable.RequestWindowSize(1000, 300) end)
    local trip = T.WindowAnimRunner()
    check("a resize while out is a trip", trip and trip:GetScript("OnUpdate") ~= nil)
    AltStable._UndockWindow(true)
    check("  shutting lands it first", trip:GetScript("OnUpdate") == nil)
    eq("  at its end width", f:GetWidth(), 1000)
    tick(0.1)
    check("  the slide measured from that width", math.abs(X() + 1000 * (1 - 0.5 * 0.5)) < 0.5, tostring(X()))
    AltStable._DockWindow(bank, opts)
    tick(0.3)

    -- Refitted while it goes in (a skin's panel narrowing gives it more room,
    -- Codex on #737): it goes all the way in at the width it has by then.
    bank.GetRight = function() return UIParent:GetWidth() - 1000 end
    AltStable.RequestWindowSize(1100, 300)
    local before = f:GetWidth()
    AltStable._UndockWindow(true)
    tick(0.1)
    bank.GetRight = nil
    AltStable._DockRecheck()
    local after = f:GetWidth()
    check("refitted mid-slide: wider", after == 1100 and before < after - 50, before .. " -> " .. after)
    check("  still going in", select(2, AltStable._DockedWindow()) == true)
    tick(0.0999)
    check("  to its new width: nothing left showing", math.abs(X() + after) < 0.01, tostring(X()))
    AltStable._DockWindow(bank, opts)
    tick(0.1)
    check("  turned round: coming out", X() > -after and X() < 0, tostring(X()))
    tick(0.2)
    eq("  and out, flush with the bank", X(), 0)
    AltStable.RequestWindowSize(1000, 300)
    eq("  out again", X(), 0)
    AltStable.RequestWindowSize(796, 300)

    -- The x: the bank's tab shuts it.
    T.closeBtn:GetScript("OnClick")(T.closeBtn)
    eq("the window's x asks the bank's side", closes, 1)
    check("  the window still up", f:IsShown())

    -- In, and turned round half way.
    AltStable._UndockWindow(true)
    win, closing = AltStable._DockedWindow()
    check("sliding in", win == f and closing == true)
    tick(0.1)
    local mid = X()
    check("  half way in", mid < 0 and mid > -f:GetWidth(), tostring(mid))
    AltStable._DockWindow(bank, opts)
    win, closing = AltStable._DockedWindow()
    check("a click mid-way turns it round", closing == false)
    eq("  from where it was", X(), mid)
    eq("  the tab not opened again", acts, 1)
    tick(0.3)
    eq("  out again", X(), 0)
    eq("  still docked", undocks, 0)

    -- In, to the end: undocked, back where it was.
    AltStable._UndockWindow(true)
    tick(0.3)
    eq("in: undocked once", undocks, 1)
    eq("  not docked", AltStable._DockedWindow(), nil)
    check("  closed", not f:IsShown())
    check("  under UIParent again", f:GetParent() == UIParent)
    eq("  in its own strata (#658)", f:GetFrameStrata(), "MEDIUM")
    eq("  at its own level", f:GetFrameLevel(), levelBefore)
    AltStable._DockRaise()
    eq("  a host raised after: the floating sheet's level untouched", f:GetFrameLevel(), levelBefore)
    check("  clamped", f:IsClampedToScreen())
    p, rel, rp, x0 = f:GetPoint(1)
    check("  where the player left it", p == "TOPLEFT" and rel == UIParent and x0 == 120, tostring(x0))
    eq("  at its size", f:GetWidth(), 900)
    -- Never below the sidebar's floor (#633), which this run's many tabs
    -- put above 600.
    eq("  its height", f:GetHeight(), math.max(600, 30 + AltStable.GetSidebarRequiredHeight()))
    eq("  its sidebar", f.sidebar:GetWidth(), fullSidebar)
    check("  maximize and the sidebar button back", f.maxBtn:IsShown() and f.navBtn:IsShown())
    check("  the clip frame gone", not clip:IsShown())
    eq("  a second undock: nothing", AltStable._UndockWindow(true), false)

    -- Closed any other way while docked (Escape): undocked at once.
    AltStable._DockWindow(bank, opts)
    f:Hide()
    eq("closed while docked: undocked", undocks, 2)
    check("  back under UIParent", f:GetParent() == UIParent and f:IsClampedToScreen())
    -- The bank closing: at once, no slide.
    AltStable._DockWindow(bank, opts)
    AltStable._UndockWindow(false)
    eq("an undock without the slide", undocks, 3)
    check("  closed at once", not f:IsShown())

    -- Maximized before: undocked to where Restore would have gone.
    AltStable.ShowSheet()
    AltStable.FinishOpenAnimation()
    AltStableConfig.enableOpenAnimation = false
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -40)
    AltStable.SetWindowMaximized(true)
    AltStable._DockWindow(bank, opts)
    check("docking ends the maximize", not AltStable.IsWindowMaximized())
    eq("  without the slide when animations are off: out at once", X(), 0)
    AltStable._UndockWindow(true)
    eq("  and in at once", undocks, 4)
    p, rel, rp, x0 = f:GetPoint(1)
    check("  back where Restore would go", rel == UIParent and x0 == 40, tostring(x0))
    check("  not maximized", not AltStable.IsWindowMaximized())

    -- A bank taller than every floor: the drawer is its height.
    local tallBank = CreateFrame("Frame", nil, UIParent)
    tallBank:SetSize(560, 2000)
    AltStable._DockWindow(tallBank, opts)
    eq("a tall bank: the drawer as tall", f:GetHeight(), 2000 * tallBank:GetEffectiveScale() / f:GetEffectiveScale())
    AltStable._UndockWindow(false)

    -- Another host while docked (the character window's tab, the bank's
    -- drawer out): one window, so it moves there, the first host told (#445).
    AltStable._DockWindow(bank, opts)
    local other = CreateFrame("Frame", nil, UIParent)
    other:SetSize(560, 460)
    local otherUndocks, uMove = 0, undocks
    local otherOpts = { open = opts.open, onUndocked = function() otherUndocks = otherUndocks + 1 end }
    -- With no room for its declared floor there, it stays where it is.
    other.GetRight = function() return UIParent:GetWidth() - 300 end
    eq("another host without room: refused", AltStable._DockWindow(other, { minPanelW = 740, open = opts.open }), false)
    check("  still on the first", select(3, AltStable._DockedWindow()) == bank and undocks == uMove)
    other.GetRight = nil
    eq("another host while docked: moves there", AltStable._DockWindow(other, otherOpts), true)
    eq("  the first host told it left", undocks, uMove + 1)
    eq("  docked on the other", select(3, AltStable._DockedWindow()), other)
    eq("  its clip frame at the other's edge", select(2, dock.clip:GetPoint(1)), other)
    check("  shown, in it", f:IsShown() and f:GetParent() == dock.clip)
    AltStable._UndockWindow(false)
    eq("  undocked: the other host told", otherUndocks, 1)
    check("  back under UIParent", f:GetParent() == UIParent)

    -- The host drawn wider than its frame, on a panel in it (a skin's, #689):
    -- the drawer comes out of the panel's edge, as tall as the panel, in the
    -- room right of the panel - and the next one out of its host's again.
    do
        local panel = CreateFrame("Frame", nil, other)
        panel:SetSize(840, 2100)
        local edged = { edge = panel, open = opts.open, onUndocked = otherOpts.onUndocked }
        panel.GetRight = function() return UIParent:GetWidth() - 300 end
        eq("no room right of the panel, though there is right of the host: refused",
           AltStable._DockWindow(other, edged), false)
        panel.GetRight = nil
        panel._GetRight = 240
        eq("room there: docks", AltStable._DockWindow(other, edged), true)
        eq("  on the host", select(3, AltStable._DockedWindow()), other)
        eq("  its clip frame at the panel's edge", select(2, dock.clip:GetPoint(1)), panel)
        eq("  as tall as the panel", f:GetHeight(), 2100 * panel:GetEffectiveScale() / f:GetEffectiveScale())
        eq("  the room is the panel's", dock.Room(), dock.Room(panel))
        check("  (not the host's)", dock.Room() ~= dock.Room(other))
        -- The panel resized alone, the host's size held (Codex on #737): the
        -- drawer follows its height both ways, down to the tab's floor, and
        -- the room there is; without room for the floor, it leaves.
        local function H(v) return v * panel:GetEffectiveScale() / f:GetEffectiveScale() end
        panel:SetSize(840, 2300)
        eq("the panel taller: still docked", AltStable._DockRecheck(panel), false)
        eq("  the drawer as tall", f:GetHeight(), H(2300))
        panel:SetSize(840, 1900)
        AltStable._DockRecheck(panel)
        eq("  shorter: shorter with it", f:GetHeight(), H(1900))
        panel:SetSize(840, 10)
        AltStable._DockRecheck(panel)
        check("  shorter than the tab's floor: the floor", f:GetHeight() == dock.minH and dock.minH >= 501,
              f:GetHeight() .. ", floor " .. tostring(dock.minH))
        local sidebarH = dock.minH
        AltStable.EnsureWindowMinSize(0, sidebarH + 100)
        panel:SetSize(840, 1900)
        AltStable._DockRecheck(panel)
        panel:SetSize(840, 10)
        AltStable._DockRecheck(panel)
        eq("  a tab's own higher floor: kept too", f:GetHeight(), sidebarH + 100)
        AltStable.RequestWindowSize(1100, 300)
        local floorW = math.max(dock.minW or 0, dock.MIN_W)
        panel._GetRight = UIParent:GetWidth() - (floorW + dock.EDGE + 40) * f:GetEffectiveScale() / UIParent:GetEffectiveScale()
        eq("the panel wider, the floor still fits: docked", AltStable._DockRecheck(panel), false)
        check("  narrowed to the room", math.abs(f:GetWidth() - dock.Room()) < 0.01, f:GetWidth() .. " vs " .. dock.Room())
        -- The skin moved to another panel, then back.
        local panel2 = CreateFrame("Frame", nil, other)
        panel2:SetSize(700, 2000)
        AltStable._DockRecheck(panel2)
        eq("another panel the edge now: out of that one", select(2, dock.clip:GetPoint(1)), panel2)
        eq("  the clip frame still to the screen's corner", select(2, dock.clip:GetPoint(2)), UIParent)
        eq("  as tall as it", f:GetHeight(), H(2000))
        local left = otherUndocks
        panel._GetRight = UIParent:GetWidth() - 300
        eq("the panel too wide for the floor: it leaves the dock", AltStable._DockRecheck(panel), true)
        eq("  the host told", otherUndocks, left + 1)
        eq("  the floors forgotten", dock.minH, nil)
        panel._GetRight = 240
        AltStable._DockWindow(other, edged)
        AltStable._UndockWindow(false)
        eq("  undocked: the edge forgotten", dock.edge, nil)
        AltStable._DockWindow(other, otherOpts)
        eq("  the next without one: the host's edge", select(2, dock.clip:GetPoint(1)), other)
        AltStable._UndockWindow(false)
    end

    -- No room right of the bank for the tab's floor: not docked at all, and
    -- the window back as it was, for the caller to open floating.
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 70, -50)
    local narrow = CreateFrame("Frame", nil, UIParent)
    narrow:SetSize(560, 460)
    -- Room for a drawer (over dock.MIN_W), not for this tab's floor.
    narrow.GetRight = function() return UIParent:GetWidth() - 600 end
    check("  (a room between the two)", (function()
        local h = dock.host; dock.host = narrow
        local r = dock.Room(); dock.host = h
        return r > dock.MIN_W and r < AltStable.LAYOUT.SIDEBAR_WIDTH + 1 + 740
    end)())
    local u0 = undocks
    local ok, why = AltStable._DockWindow(narrow, opts)
    eq("no room for the floor: refused", ok, false)
    eq("  saying why", why, "room")
    eq("  not docked", AltStable._DockedWindow(), nil)
    check("  closed", not f:IsShown())
    check("  under UIParent", f:GetParent() == UIParent and f:IsClampedToScreen())
    p, rel, rp, x0 = f:GetPoint(1)
    check("  where it was", rel == UIParent and x0 == 70, tostring(x0))
    eq("  never docked, so no undock callback", undocks, u0)
    eq("  the floor forgotten", dock.minW, nil)
    narrow.GetRight = function() return UIParent:GetWidth() - 2000 end
    eq("  room enough later: docks", AltStable._DockWindow(narrow, opts), true)
    AltStable._UndockWindow(false)

    -- The tab's floor declared (Warband's): refused before anything changes,
    -- so the sheet up on another tab stays up, where it was (Codex on #591).
    narrow.GetRight = function() return UIParent:GetWidth() - 600 end
    AltStable.ShowSheet()
    AltStable.FinishOpenAnimation()
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 90, -60)
    local opened, a0, u1 = false, acts, undocks
    local declared = { minPanelW = 740, open = function() opened = true end,
                       onUndocked = function() undocks = undocks + 1 end }
    ok, why = AltStable._DockWindow(narrow, declared)
    eq("a declared floor with no room: refused", ok, false)
    eq("  saying why", why, "room")
    check("  the tab not opened", not opened and acts == a0)
    check("  the sheet still up", f:IsShown())
    check("  where it was, under UIParent", f:GetParent() == UIParent and select(4, f:GetPoint(1)) == 90)
    eq("  nothing undocked", undocks, u1)
    -- Room for the floor beside the icons-only sidebar, not the full one.
    narrow.GetRight = function() return UIParent:GetWidth() - 900 end
    eq("  measured beside the icons-only sidebar: docks", AltStable._DockWindow(narrow, declared), true)
    AltStable._UndockWindow(false)
    u1 = undocks
    eq("  room for the declared floor: docks",
       AltStable._DockWindow(bank, { minPanelW = 740, open = opts.open, onUndocked = declared.onUndocked }), true)

    -- The host widening under it with room still left (the character window's
    -- stats pane, Codex on #592): the sheet is sized again to the room, and
    -- back to its request when the host narrows.
    do
        AltStable.RequestWindowSize(1100, 300)
        eq("(the drawer at its request)", f:GetWidth(), 1100)
        local floor = math.max(dock.minW or 0, dock.MIN_W)
        local relaid = 0
        local plug = T.ActiveSection()
        local heldResize = plug.OnResize
        plug.OnResize = function() relaid = relaid + 1 end
        bank.GetRight = function() return UIParent:GetWidth() - (floor + dock.EDGE + 40) * f:GetEffectiveScale() / UIParent:GetEffectiveScale() end
        eq("the host widened, the floor still fits: stays docked", AltStable._DockRecheck(), false)
        check("  sized to the room there is now", math.abs(f:GetWidth() - dock.Room()) < 0.01,
              f:GetWidth() .. " vs " .. dock.Room())
        eq("  and laid out again", relaid, 1)
        bank.GetRight = nil
        AltStable._DockRecheck()
        eq("the host narrowed again: back to its request", f:GetWidth(), 1100)
        eq("  laid out again", relaid, 2)
        AltStable._DockRecheck()
        eq("  nothing changed: not laid out", relaid, 2)
        -- A resize on its way lands first: sizing under a trip would fight it.
        local heldAnim = AltStableConfig.enableOpenAnimation
        AltStableConfig.enableOpenAnimation = true
        AltStable.AnimateWindowChange(function() AltStable.RequestWindowSize(1000, 300) end)
        AltStableConfig.enableOpenAnimation = heldAnim
        local trip = T.WindowAnimRunner()
        check("  (a trip running)", trip and trip:GetScript("OnUpdate") ~= nil)
        AltStable._DockRecheck()
        check("  a trip running when rechecked: landed first", trip:GetScript("OnUpdate") == nil)
        eq("  at its end width", f:GetWidth(), 1000)
        plug.OnResize = heldResize
        AltStable.RequestWindowSize(796, 300)
    end

    -- The display shrinks under the drawer (Codex on #591): no room left for
    -- the floor, it leaves the dock at once and the host's tabs go home.
    local watch = T.displayWatch
    watch:GetScript("OnEvent")(watch, "DISPLAY_SIZE_CHANGED")
    check("a display change with room: still docked", AltStable._DockedWindow() == f)
    bank.GetRight = function() return UIParent:GetWidth() - 600 end
    watch:GetScript("OnEvent")(watch, "DISPLAY_SIZE_CHANGED")
    eq("  without room: undocked", AltStable._DockedWindow(), nil)
    eq("  the host told", undocks, u1 + 1)
    check("  closed, under UIParent", not f:IsShown() and f:GetParent() == UIParent)
    bank.GetRight = nil

    -- AltStable's scale raised from the drawer's Options (Codex on #591):
    -- the room in the window's units shrinks; with none left for the floor,
    -- it leaves the dock and the sheet stays up, floating.
    local hold = AltStableConfig.enableOpenAnimation
    AltStableConfig.enableOpenAnimation = false
    eq("docked again", AltStable._DockWindow(bank, opts), true)
    local need = math.max(dock.minW or 0, dock.MIN_W)
    local gap = (need + dock.EDGE) * 1.1   -- room at scale 1, none at 1.25
    bank.GetRight = function() return UIParent:GetWidth() - gap end
    AltStable.SetScale(1.1)
    check("a larger scale with room left: still docked", AltStable._DockedWindow() == f)
    local u2 = undocks
    AltStable.SetScale(1.25)
    eq("  past the room: undocked", AltStable._DockedWindow(), nil)
    eq("  the host told", undocks, u2 + 1)
    check("  the sheet still up", f:IsShown())
    check("  floating, under UIParent, clamped", f:GetParent() == UIParent and f:IsClampedToScreen())
    check("  maximize and the sidebar button back", f.maxBtn:IsShown() and f.navBtn:IsShown())
    AltStable.SetScale(1.0)
    f:Hide()

    -- A tab with a higher floor switched to in the drawer (Recipe Book's):
    -- the same, the floor then applied floating.
    bank.GetRight = function() return UIParent:GetWidth() - 1200 end
    -- Floating taller than the drawer will be, so the two heights differ.
    AltStable.RequestWindowSize(f:GetWidth(), 30 + AltStable.GetSidebarRequiredHeight() + 40)
    local hFloat = f:GetHeight()
    eq("docked again", AltStable._DockWindow(bank, opts), true)
    check("  (the drawer another height)", math.abs(f:GetHeight() - hFloat) > 1, tostring(hFloat))
    AltStable.EnsureWindowMinSize(dock.Room() - 10, 0)
    check("  a floor within the room: still docked", AltStable._DockedWindow() == f)
    local big = dock.Room() + 20
    u2 = undocks
    AltStable.EnsureWindowMinSize(big, 0)
    eq("  a floor past the room: undocked", AltStable._DockedWindow(), nil)
    eq("  the host told", undocks, u2 + 1)
    check("  the sheet still up, floating", f:IsShown() and f:GetParent() == UIParent)
    check("  at the floor", f:GetWidth() >= big, tostring(f:GetWidth()))
    eq("  at its own height, not the drawer's", f:GetHeight(), hFloat)
    f:Hide()
    AltStableConfig.enableOpenAnimation = hold

    -- Measured at the sheet's resting scale, not an opening fade's 96%
    -- (Codex on #591): room enough mid-fade, not once settled, is refused
    -- before anything changes.
    AltStableConfig.enableOpenAnimation = true
    AltStable.ShowSheet()
    check("  (fading in)", f:GetScale() < (AltStableConfig.scale or 1))
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 90, -60)
    need = 56 + 1 + 740   -- SheetUI's SIDEBAR_COMPACT_W beside the declared floor
    gap = (need + dock.EDGE) * 0.98       -- enough at 96%, short at 100%
    bank.GetRight = function() return UIParent:GetWidth() - gap end
    local opened, u3 = false, undocks
    local ok3, why3 = AltStable._DockWindow(bank, { minPanelW = 740, open = function() opened = true end,
        onUndocked = function() undocks = undocks + 1 end })
    eq("a fade's scale short of the room: refused", ok3, false)
    eq("  saying why", why3, "room")
    check("  the tab not opened", not opened)
    check("  the sheet still up, where it was", f:IsShown() and f:GetParent() == UIParent
          and select(4, f:GetPoint(1)) == 90)
    eq("  nothing undocked", undocks, u3)
    AltStable.FinishOpenAnimation()
    f:Hide()
    bank.GetRight = nil

    AltStableConfig.enableOpenAnimation, AltStableConfig.sidebarCompact = savedAnim, savedCompact
end

-- The grouped sidebar (#633): opt-in; Core and Plugins under headers, each
-- opened or closed with a click, the rows travelling; a closed group shows the
-- open tab; the window takes each new floor as its kind of window does.
do
    local T = AltStable._test
    local f = T.frame
    local sidebar = f.sidebar
    local savedAnim, savedCompact = AltStableConfig.enableOpenAnimation, AltStableConfig.sidebarCompact
    local savedScale = f:GetScale()
    AltStableConfig.enableOpenAnimation = false
    AltStableConfig.sidebarCompact = false
    AltStableConfig.sidebarGroupClosed = {}
    if not f:IsShown() then AltStable.ShowSheet() end
    if AltStable.FinishOpenAnimation then AltStable.FinishOpenAnimation() end
    f:SetScale(1.0)
    local function Btn(id) for _, b in ipairs(sidebar.order) do if b.sectionId == id then return b end end end
    local function Y(b) return select(5, b:GetPoint(1)) end
    local function Runner() return T.WindowAnimRunner() end
    local function Running() local r = Runner(); return r ~= nil and r:GetScript("OnUpdate") ~= nil end
    local function tick(dt) local r = Runner(); local fn = r and r:GetScript("OnUpdate"); if fn then fn(r, dt) end end
    local function Click(b) b:GetScript("OnClick")(b) end
    local coreN, plugs = 0, {}
    for _, b in ipairs(sidebar.order) do
        if b.group == "core" then coreN = coreN + 1 else plugs[#plugs + 1] = b end
    end
    local pb, pb2 = plugs[1], plugs[2]
    local summary = Btn("summary")
    Click(summary)
    -- The containers and folders ask the skin for glass (a LibGlass pill);
    -- without it, the theme's hover tone. Recorded, and refused, so the flat
    -- path is the one drawn here.
    local pillAsks, savedPill = {}, AltStable.SkinPill
    AltStable.SkinPill = function(frame, opts) pillAsks[#pillAsks + 1] = opts; return nil end

    local cb = T.OptSidebarGrouped
    check("grouped (#633): an option", cb ~= nil)
    eq("  on the Appearance page (the owner: it's how the window looks)", cb:GetParent(), T.OptPages.appearance)
    check("  off unless asked for", not cb._getter())
    check("  flat: no group rows", not (sidebar.groupBtns and sidebar.groupBtns.core and sidebar.groupBtns.core:IsShown()))
    local flatFloor = AltStable.GetSidebarRequiredHeight()
    eq("  (Core's four tabs)", coreN, 4)

    cb:SetChecked(true); Click(cb)
    eq("turned on: saved", AltStableConfig.sidebarGrouped, true)
    local core, plugins = sidebar.groupBtns.core, sidebar.groupBtns.plugins
    check("  Core's header", core ~= nil and core:IsShown())
    eq("  at the top", Y(core), -8)
    eq("  in capitals", core.label:GetText(), "CORE")
    eq("  Plugins' too", plugins and plugins.label:GetText(), "PLUGINS")
    eq("  Account Summary under Core's header", Y(summary), -8 - 22)
    eq("  the plugin tabs after Plugins' header", Y(pb), Y(plugins) - 22)
    eq("  open: no count", plugins.countText:GetAlpha(), 0)
    eq("  the chevron down", plugins._open, 1)
    eq("  the client's disclosure arrows", plugins.chevD._atlas .. "/" .. plugins.chevR._atlas,
       "friendslist-categorybutton-arrow-down/friendslist-categorybutton-arrow-right")
    eq("  open: the down one", plugins.chevD:GetAlpha() .. "/" .. plugins.chevR:GetAlpha(), "0.8/0")
    check("  silver: desaturated, in the dim nav colour", plugins.chevD._desaturated == true
          and plugins.chevD:GetVertexColor() == (AltStable.SkinNavDim()))
    plugins:GetScript("OnEnter")(plugins)
    check("  brighter under the mouse", plugins.chevD:GetVertexColor() == AltStable.C.TEXT_BRIGHT[1])
    eq("  and fully lit", plugins.chevD:GetAlpha(), 1)
    check("  an open header: no tooltip", not GameTooltip:IsOwned(plugins))
    plugins:GetScript("OnLeave")(plugins)
    eq("  the floor counts both headers", AltStable.GetSidebarRequiredHeight(), flatFloor + 44)
    check("  the window holds it", f:GetHeight() >= 30 + AltStable.GetSidebarRequiredHeight(), tostring(f:GetHeight()))
    do  -- at the floor: 32 apart, the headers' room counted, Options clear
        local savedH = f:GetHeight()
        f:SetHeight(30 + AltStable.GetSidebarRequiredHeight()); f:GetScript("OnSizeChanged")(f)
        local last, o = sidebar.order[#sidebar.order], sidebar.optBtn
        local lastBottom = -Y(last) + last:GetHeight()
        local sepTop = (f:GetHeight() - 30 - 1) - 4 - o:GetHeight() - 6 - 1
        eq("  at the floor: 32 apart", Y(summary) - Y(Btn("gear")), 32)
        check("  the last tab clear of Options", lastBottom <= sepTop, lastBottom .. " vs " .. sepTop)
        f:SetHeight(savedH); f:GetScript("OnSizeChanged")(f)
    end

    -- Closing Plugins, animated.
    AltStableConfig.enableOpenAnimation = true
    local title, pbY = T.sectionText:GetText(), Y(pb)
    Click(plugins)
    eq("closing Plugins: saved", AltStableConfig.sidebarGroupClosed.plugins, true)
    check("  animated", Running())
    check("  its tabs take no clicks at once", not pb:IsMouseEnabled())
    tick(0.05)
    check("  a quarter of the way: fading", pb:IsShown() and pb:GetAlpha() > 0 and pb:GetAlpha() < 1, tostring(pb:GetAlpha()))
    local midY = Y(pb)
    f:GetScript("OnSizeChanged")(f)
    eq("  the window's resize mid-way draws the same frame (Codex on #633)", Y(pb), midY)
    tick(0.3)
    check("  done: no trip", not Running())
    -- Mid-way it was moving, into its header where that is at the window's
    -- height of the moment (the fold itself: test_sidebarlayout.lua).
    check("  it was moving", midY ~= pbY, tostring(midY))
    check("  its tabs gone", not pb:IsShown() and not pb2:IsShown())
    eq("  the chevron turned", plugins._open, 0)
    eq("  the right arrow", plugins.chevD:GetAlpha() .. "/" .. plugins.chevR:GetAlpha(), "0/0.8")
    eq("  the count of the tabs it hides", plugins.countText:GetText(), tostring(#plugs))
    eq("  the count shown", plugins.countText:GetAlpha(), 1)
    plugins:GetScript("OnEnter")(plugins)
    check("  hovered: its tooltip", GameTooltip:IsOwned(plugins))
    -- Clicked under a pointer that stays put (Codex on #638): no OnEnter
    -- comes, and the tooltip follows anyway.
    Click(plugins)
    tick(0.3)
    check("  opened under the pointer: the expand tooltip gone",
          not (GameTooltip:IsOwned(plugins) and GameTooltip:IsShown()))
    Click(plugins)
    tick(0.3)
    check("  closed again under it: back", GameTooltip:IsOwned(plugins) and GameTooltip:IsShown())
    -- A plugin that registers while it's hovered joins the list (Codex on #638).
    WoW.tooltipLines = {}
    AltStable.RegisterPlugin({ id = "late638", label = "Late 638", _isPlugin = true, OnActivate = function() end })
    tick(0.3)
    check("  a late plugin joins the hovered tooltip",
          table.concat(WoW.tooltipLines, "|"):find("Late 638", 1, true) ~= nil, table.concat(WoW.tooltipLines, "|"))
    plugins:GetScript("OnLeave")(plugins)
    Click(core)   -- closed too, on Account Summary
    eq("Core closed on Account Summary: 3 hidden", core.countText:GetText(), tostring(coreN - 1))
    tick(0.3)   -- closed (mid-way it still reads as open)
    do
        local saved, title = GameTooltip.SetText, nil
        GameTooltip.SetText = function(self, text, ...) title = text; return saved(self, text, ...) end
        WoW.tooltipLines = {}
        core:GetScript("OnEnter")(core)
        local tip = tostring(title) .. "|" .. table.concat(WoW.tooltipLines, "|")
        check("  its tooltip lists what's hidden", tip:find(Btn("gear").lbl:GetText(), 1, true) ~= nil, tip)
        check("  not the open tab, which stays in view", tip:find(summary.lbl:GetText(), 1, true) == nil, tip)
        core:GetScript("OnLeave")(core)
        GameTooltip.SetText = saved
    end
    -- A closed group hiding nothing (its only tab the open one): no number.
    AltStable.SidebarDrawGroups(f.sidebar, { ["g:core"] = { y = -8, h = 22, kind = "header", group = "core",
        open = 0, count = 0, alpha = 1 } }, 40, false, "summary")
    check("  hiding nothing: no count", not core.countText:IsShown())
    f.sidebar.Place()
    Click(core)
    tick(0.3)   -- open again, settled
    eq("  never switches tab", T.sectionText:GetText(), title)
    local closedFloor = 32 + 44 + (coreN + 1) * 32
    eq("  the floor without its tabs", AltStable.GetSidebarRequiredHeight(), closedFloor)
    eq("  a sheet tab sizes to its content, floor included",
       f:GetHeight() >= 30 + closedFloor, true)

    -- Reopened, and reversed mid-way.
    Click(plugins)
    tick(0.15)
    check("opening: arriving", pb:IsShown() and pb:GetAlpha() > 0 and pb:GetAlpha() < 1, tostring(pb:GetAlpha()))
    check("  not clickable until there", not pb:IsMouseEnabled())
    local y1, a1 = Y(pb), pb:GetAlpha()
    Click(plugins)
    eq("reversed mid-way: from where it was", Y(pb), y1)
    eq("  at the alpha it had", pb:GetAlpha(), a1)
    check("  the header still clickable", plugins:IsMouseEnabled())
    tick(0.3)
    check("  closed again", not pb:IsShown() and AltStableConfig.sidebarGroupClosed.plugins == true)

    -- Reopened in the second half of the close (Codex on #637): the tabs
    -- coming back still overlap, so they take no clicks until they're there.
    Click(plugins)   -- open
    tick(0.3)
    Click(plugins)   -- closing
    tick(0.15)
    check("  (past half way: out of sight)", not pb:IsShown())
    Click(plugins)   -- reopened
    tick(0.05)
    check("reopened late in a close: coming back", pb:IsShown() and pb:GetAlpha() > 0, tostring(pb:GetAlpha()))
    check("  taking no clicks yet", not pb:IsMouseEnabled())
    tick(0.3)
    check("  there: clickable", pb:IsMouseEnabled() and pb:GetAlpha() == 1)
    Click(plugins)   -- closed, as the steps below expect
    tick(0.3)

    -- A tab switch mid-way settles the rows at their end.
    Click(plugins)
    tick(0.05)
    Click(Btn("gear"))
    eq("a tab switch mid-way: the rows settled", sidebar.trans, nil)
    check("  every plugin tab back, at full alpha, clickable",
          pb:IsShown() and pb:GetAlpha() == 1 and pb:IsMouseEnabled() and pb2:IsShown() and pb2:GetAlpha() == 1)
    AltStable.FinishWindowAnimation()

    -- Closed mid-way: the trip ends with the window (Codex on #633).
    Click(plugins)
    tick(0.05)
    f:Hide()
    check("closed mid-way: the trip ends", not Running())
    eq("  the rows settled", sidebar.trans, nil)
    AltStableConfig.enableOpenAnimation = false
    AltStable.ShowSheet()
    if AltStable.FinishOpenAnimation then AltStable.FinishOpenAnimation() end
    f:SetScale(1.0)
    eq("  (Plugins closed)", AltStableConfig.sidebarGroupClosed.plugins, true)

    -- A tab in the closed group, opened another way (item search's
    -- _OpenPluginTab clicks it): shown under the header, the group closed.
    Click(pb)
    check("a closed group's open tab: shown", pb:IsShown() and pb:GetAlpha() == 1)
    eq("  under its header", Y(pb), Y(plugins) - 22)
    check("  the others not", not pb2:IsShown())
    eq("  the group still closed", AltStableConfig.sidebarGroupClosed.plugins, true)
    eq("  the floor counts its row", AltStable.GetSidebarRequiredHeight(), closedFloor + 32)
    check("  the window holds it", f:GetHeight() >= 30 + closedFloor + 32, tostring(f:GetHeight()))
    Click(summary)
    check("  another tab opened: it goes", not pb:IsShown())
    Click(pb)

    -- On a plugin tab with room, the window doesn't move: the rows travel
    -- alone, and the window's anchors are left to whoever moves it.
    AltStable.RequestWindowSize(f:GetWidth(), 30 + flatFloor + 100)
    local h0 = f:GetHeight()
    AltStableConfig.enableOpenAnimation = true
    Click(core)
    check("a plugin tab, the window still: the rows travel", Running())
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 333, -44)   -- dragged mid-way
    tick(0.05)
    eq("  a drag mid-way isn't undone", select(4, f:GetPoint(1)), 333)
    tick(0.3)
    eq("  nor at the end", select(4, f:GetPoint(1)), 333)
    eq("  a plugin tab keeps its height (it never shrinks)", f:GetHeight(), h0)
    check("  Core's tabs gone", not summary:IsShown())
    AltStableConfig.enableOpenAnimation = false

    -- A floating plugin tab the screen narrowed: the floor rising keeps the
    -- width it asked for, so a wider screen gives it back (Codex on #633).
    AltStable.SetScale(1.25)
    -- Above Core-closed's floor, under Core-open's.
    AltStable.RequestWindowSize(1200, 30 + AltStable.GetSidebarRequiredHeight() + 10)
    local clampedW = f:GetWidth()
    check("(1200 clamped by the screen at 1.25)", clampedW < 1200, tostring(clampedW))
    Click(core)   -- opened: the floor rises
    check("(the request under the new floor)", 30 + AltStable.GetSidebarRequiredHeight() > 30 + 32 + 44 + 2 * 32 + 10)
    check("the floor rising on a plugin tab: the window grows to it",
          f:GetHeight() >= 30 + AltStable.GetSidebarRequiredHeight(), tostring(f:GetHeight()))
    AltStable.SetScale(1.0)
    eq("  the screen wider again: back to the width it asked for", f:GetWidth(), 1200)
    f:SetScale(1.0)

    -- Icons only: an open group is a cap over its tabs on a band, a closed
    -- one a folder showing its first icons.
    -- Maximized: the screen's size, whatever the floor did, and the request
    -- left for Restore.
    do
        local maxH0
        Click(plugins)   -- open: the floor past the screen with this run's tabs
        AltStable.SetWindowMaximized(true)
        local openH = f:GetHeight()
        Click(plugins)   -- closed
        maxH0 = f:GetHeight()
        check("maximized, a group closed: the screen's height", maxH0 < openH, maxH0 .. " vs " .. openH)
        Click(plugins)
        eq("  opened: the floor's again", f:GetHeight(), openH)
        Click(plugins)
        eq("  closed: back to the screen's", f:GetHeight(), maxH0)
        AltStable.SetWindowMaximized(false)
    end
    -- At the expanded floor, icons only needs 4 more (a folder's step over a
    -- header): the plugin tab's window grows to it.
    AltStable.RequestWindowSize(f:GetWidth(), 30 + AltStable.GetSidebarRequiredHeight())
    local savedIcon = pb.iconPath
    pb.iconPath = "test-icon-633"   -- the test's plugins have none
    AltStable.SetSidebarCompact(true)
    check("icons only on a plugin tab: the window takes the new floor",
          f:GetHeight() >= 30 + AltStable.GetSidebarRequiredHeight(), tostring(f:GetHeight()))
    eq("icons only: Core open is a cap", core._kind, "cap")
    eq("  Plugins closed is a folder", plugins._kind, "folder")
    check("  Core's tabs in one container", core.boxBack:IsShown())
    eq("  from its first tab", select(5, core.boxBack:GetPoint(1)), Y(summary))
    eq("  inset from the rail", select(4, core.boxBack:GetPoint(1)), 5)
    check("  none for a closed group", not plugins.boxBack:IsShown())
    check("  the folder shown", plugins.tile:IsShown())
    check("  inside the rail", plugins.tile:GetWidth() <= f.sidebar:GetWidth() - 10, tostring(plugins.tile:GetWidth()))
    check("  and its row", plugins.tile:GetHeight() <= plugins:GetHeight(), tostring(plugins.tile:GetHeight()))
    check("  the glass asked for: the full small rim, lit from above, no highlight of its own",
          #pillAsks >= 2 and pillAsks[1].size == "small" and pillAsks[1].reflect == true and pillAsks[1].highlight == false)
    eq("  Core's cap: the down arrow, at rest", core.chevD:GetAlpha(), 0.8)
    check("  no right arrow icons only", not core.chevR:IsShown())
    local tileA = plugins.tile:GetAlpha()
    plugins:GetScript("OnEnter")(plugins)
    check("  the folder brighter under the mouse", plugins.tile:GetAlpha() > tileA, plugins.tile:GetAlpha() .. " vs " .. tileA)
    plugins:GetScript("OnLeave")(plugins)
    eq("  and back", plugins.tile:GetAlpha(), tileA)
    -- At the widest step the folder still fits the rail.
    AltStable.SidebarDrawGroups(f.sidebar, { ["g:plugins"] = { y = -8, h = 53, kind = "folder", group = "plugins",
        open = 0, count = 3, alpha = 1 } }, 53, true, "summary")
    check("  at the widest step, inside the rail", plugins.tile:GetWidth() <= f.sidebar:GetWidth() - 10,
          plugins.tile:GetWidth() .. " in " .. f.sidebar:GetWidth())
    -- Core closed on Account Summary: the folder previews what it hides, not
    -- the open tab, which is in view below it.
    AltStable.SidebarDrawGroups(f.sidebar, { ["g:core"] = { y = -8, h = 53, kind = "folder", group = "core",
        open = 0, count = coreN - 1, alpha = 1 } }, 53, true, "summary")
    eq("  a folder on the open tab: its first icon the next tab's", core.mini[1]:GetTexture(), Btn("gear").iconPath)
    local minis = 0
    for i = 1, 4 do if core.mini[i]:IsShown() then minis = minis + 1 end end
    eq("  one icon a hidden tab", minis, math.min(4, coreN - 1))
    if coreN - 1 == 3 then
        eq("  three: the third centred under the two", select(4, core.mini[3]:GetPoint(1)),
           math.floor((core.tile:GetWidth() - core.mini[3]:GetWidth()) / 2))
    end
    f.sidebar.Place()
    -- The open tab (the first plugin) is in view: the folder previews the rest.
    for i = 1, 4 do
        local t = plugs[i + 1]
        eq("  the folder's icon " .. i, plugins.mini[i]:IsShown() and plugins.mini[i]:GetTexture() or nil,
           t and t.iconPath or nil)
    end
    eq("  the floor: a cap, the folder a step, the open tab", AltStable.GetSidebarRequiredHeight(),
       32 + 16 + (coreN + 1 + 1 + 1) * 32)
    -- (The repo's stub records AddLine only: the title, SetText, here.)
    local tipTitle, savedSetText = nil, GameTooltip.SetText
    GameTooltip.SetText = function(self, text, ...) tipTitle = text; return savedSetText(self, text, ...) end
    local function Tip() return tostring(tipTitle) .. "|" .. table.concat(WoW.tooltipLines or {}, "|") end
    WoW.tooltipLines = {}
    plugins:GetScript("OnEnter")(plugins)
    check("  the folder's tooltip", GameTooltip:IsOwned(plugins))
    do
        local p, rel, rp = GameTooltip:GetPoint(1)
        eq("  hanging from the folder's top, to its right (#534)",
           table.concat({ tostring(GameTooltip._ownerAnchor), tostring(p), tostring(rel == plugins), tostring(rp) }, " "),
           "ANCHOR_NONE TOPLEFT true TOPRIGHT")
        eq("  with one point", GameTooltip:GetNumPoints(), 1)
    end
    local tip = Tip()
    check("  names the group", tip:find("Plugins", 1, true) ~= nil, tip)
    check("  lists the tabs it hides", tip:find(pb2.lbl:GetText(), 1, true) ~= nil, tip)
    check("  not the open one, in view", tip:find(pb.lbl:GetText(), 1, true) == nil, tip)
    check("  says a click expands it", tip:find("Click to expand", 1, true) ~= nil, tip)
    -- Half-way from a 16px cap to a 53px folder row (Codex on #638): the
    -- folder fits the row as it is, not the one it's growing into.
    AltStable.SidebarDrawGroups(f.sidebar, { ["g:plugins"] = { y = -8, h = 34.5, kind = "cap", group = "plugins",
        open = 0.5, count = 5, alpha = 1 } }, 53, true, pb.sectionId)
    check("  mid-way, the folder inside its row", plugins.tile:IsShown()
          and plugins.tile:GetHeight() <= plugins:GetHeight(), plugins.tile:GetHeight() .. " in " .. plugins:GetHeight())
    f.sidebar.Place()
    -- Opened under a still pointer: the tooltip follows the new state.
    WoW.tooltipLines = {}
    Click(plugins)
    tick(0.3)
    check("opened under the pointer: the tooltip now collapses", Tip():find("Click to collapse", 1, true) ~= nil, Tip())
    Click(plugins)
    tick(0.3)   -- closed again, settled
    WoW.tooltipLines = {}
    plugins:GetScript("OnLeave")(plugins)
    core:GetScript("OnEnter")(core)
    check("an open cap's tooltip: a click collapses it", Tip():find("Click to collapse", 1, true) ~= nil, Tip())
    core:GetScript("OnLeave")(core)
    WoW.tooltipLines = {}
    plugins:GetScript("OnEnter")(plugins)
    plugins:GetScript("OnLeave")(plugins)
    AltStable.SetSidebarCompact(false)
    pb.iconPath = savedIcon
    eq("expanded again: headers", core._kind .. "/" .. plugins._kind, "header/header")

    -- The drawer (#446) on a tab in a closed group: the drawer's height takes
    -- that tab's row, measured once the tab is picked (Codex on #633). A
    -- sheet tab, which has no floor of its own to raise it.
    Click(core)      -- Core closed
    Click(plugins)   -- Plugins open, its tab lit
    f:Hide()
    AltStable.RegisterPlugin({ id = "dock633", label = "Dock 633", _isPlugin = true,
        OnActivate = function() AltStable.RequestPluginSize(500) end })
    local bank = CreateFrame("Frame", "TestBank633", UIParent)
    bank:SetSize(560, 100)
    bank.GetRight = function() return UIParent:GetWidth() - 1200 end
    local floorBefore
    eq("docked, opening a closed group's tab", AltStable._DockWindow(bank, { open = function()
        floorBefore = AltStable.GetSidebarFloor()
        Click(Btn("gear"))
    end }), true)
    local dockFloor = AltStable.GetSidebarFloor()
    eq("  icons only: Core a folder", core._kind, "folder")
    eq("  the tab adds its row", dockFloor, floorBefore + 32)
    eq("  the drawer as tall as that floor", f:GetHeight(), 30 + dockFloor)
    AltStable._UndockWindow(false)
    f:Hide()
    Click(core)

    -- Off again: every tab, no headers, the flat floor.
    AltStable.ShowSheet()
    if AltStable.FinishOpenAnimation then AltStable.FinishOpenAnimation() end
    f:SetScale(1.0)
    cb:SetChecked(false); Click(cb)
    eq("turned off: saved", AltStableConfig.sidebarGrouped, false)
    check("  no headers", not core:IsShown() and not plugins:IsShown())
    local all = true
    for _, b in ipairs(sidebar.order) do
        if not (b:IsShown() and b:GetAlpha() == 1 and b:IsMouseEnabled()) then all = false end
    end
    check("  every tab shown, clickable", all)
    eq("  the flat floor, Dock 633's tab added (and Late 638's, above)", AltStable.GetSidebarRequiredHeight(), flatFloor + 64)
    f:Hide()
    AltStableConfig.sidebarGroupClosed = {}
    AltStableConfig.enableOpenAnimation, AltStableConfig.sidebarCompact = savedAnim, savedCompact
    f:SetScale(savedScale)
    AltStable.SkinPill = savedPill
    GameTooltip.SetText = savedSetText
end

------------------------------------------------------------
-- Show only this ruleset's characters (#680)
------------------------------------------------------------
-- Off: everyone. On: another ruleset's characters leave the grid and the
-- footer (and Show hidden doesn't bring them back: they aren't hidden); an
-- unknown ruleset stays; the played character always stays; the current
-- ruleset unread leaves everyone in. The Options box saves and repaints.
do
    local realCurrent = AltStable.CurrentRuleset
    local current = "Normal"
    AltStable.CurrentRuleset = function() return current end
    local heldGroup, heldFaction = AltStableConfig.sheetGroupByRealm, AltStableConfig.sheetGroupByFaction
    local heldShow, heldHidden = AltStableConfig.sheetShowHidden, AltStableConfig.hiddenCharacters
    AltStableConfig.sheetGroupByRealm, AltStableConfig.sheetGroupByFaction = false, false
    AltStableConfig.sheetShowHidden, AltStableConfig.hiddenCharacters = false, {}
    AltStableConfig.showRulesetOnly = nil
    AltStable._test.ForgetSessionSorts()
    local me = UnitGUID("player")
    local db = {
        pve  = { guid = "pve",  name = "Aa", class = "MAGE",  level = 60, ilvl = 60, money = 100 * GOLD,
                 ruleset = "Normal", lastUpdate = 1 },
        rp   = { guid = "rp",   name = "Bb", class = "ROGUE", level = 50, ilvl = 20, money = 50 * GOLD,
                 ruleset = "RP", lastUpdate = 1 },
        old  = { guid = "old",  name = "Cc", class = "PRIEST", level = 40, ilvl = 40, money = 10 * GOLD,
                 lastUpdate = 1 },                                    -- no ruleset, no realm: Unknown
        [me] = { guid = me,     name = "Dd", class = "DRUID", level = 30, ilvl = 30, money = 1 * GOLD,
                 ruleset = "PvP", lastUpdate = 1 },                   -- the played one, whatever it says
    }
    local function names()
        local t = AltStable._test.DisplayNames()
        table.sort(t)
        return table.concat(t, ",")
    end
    local foot = build(db)
    eq("#680 off: everyone is listed", names(), "Aa,Bb,Cc,Dd")
    check("  the footer counts four", (foot or ""):find("4%s+chars") ~= nil, foot)

    AltStableConfig.showRulesetOnly = true
    foot = refresh()
    eq("on: another ruleset's character leaves the grid", names(), "Aa,Cc,Dd")
    check("  the footer counts three", (foot or ""):find("3%s+chars") ~= nil, foot)
    check("  its levels are out of the total", (foot or ""):find("130%s+total levels") ~= nil, foot)
    check("  its gold too", (foot or ""):find("111", 1, true) ~= nil and not (foot or ""):find("161", 1, true), foot)
    check("  and its item level from the average", (foot or ""):find("43 avg iLvl", 1, true) ~= nil, foot)
    eq("  it isn't counted as hidden", AltStable.CharacterTotals().hidden, 0)
    eq("  but apart", AltStable.CharacterTotals().otherRuleset, 1)
    eq("  the menu still says it isn't hidden", AltStable.IsCharacterHidden("rp"), false)

    AltStableConfig.sheetShowHidden = true
    refresh()
    eq("Show hidden doesn't bring it back", names(), "Aa,Cc,Dd")
    AltStableConfig.sheetShowHidden = false

    current = "Unknown"
    refresh()
    eq("the played character's ruleset unread: everyone", names(), "Aa,Bb,Cc,Dd")

    current = "RP"
    refresh()
    eq("on RP: the RP one, the unknown one and the played one", names(), "Bb,Cc,Dd")
    current = "Normal"

    -- The Options box.
    local box = AltStable._test.OptRulesetOnly
    check("Options has the ruleset-only box", box ~= nil)
    if box then
        eq("  its label", box.label:GetText(), "Show only this ruleset's characters")
        AltStableConfig.showRulesetOnly = nil
        check("  never chosen: off", box._getter() == false)
        box:SetChecked(true); box:GetScript("OnClick")(box)
        eq("  ticking saves true", AltStableConfig.showRulesetOnly, true)
        eq("  and repaints the grid", names(), "Aa,Cc,Dd")
        box:SetChecked(false); box:GetScript("OnClick")(box)
        eq("  unticking saves false", AltStableConfig.showRulesetOnly, false)
        eq("  and everyone is back", names(), "Aa,Bb,Cc,Dd")
    end

    AltStableConfig.showRulesetOnly = nil
    AltStableConfig.sheetGroupByRealm, AltStableConfig.sheetGroupByFaction = heldGroup, heldFaction
    AltStableConfig.sheetShowHidden, AltStableConfig.hiddenCharacters = heldShow, heldHidden
    AltStable.CurrentRuleset = realCurrent
end

------------------------------------------------------------
-- The window's corner held (#534) and the resize grip (#222)
------------------------------------------------------------

do
    local T = AltStable._test
    AltStable.EnsureSheetVisible()
    local f, W = T.frame, T.WinSize
    local savedAnim, savedSizes = AltStableConfig.enableOpenAnimation, AltStableConfig.windowSizes
    local savedW, savedH = UIParent:GetWidth(), UIParent:GetHeight()
    UIParent:SetWidth(1600); UIParent:SetHeight(1400)
    AltStableConfig.enableOpenAnimation = false
    AltStableConfig.windowSizes = nil
    if AltStable.IsWindowMaximized() then AltStable.SetWindowMaximized(false) end
    local btnFor = {}
    for _, b in ipairs(T.sidebarBtns) do
        if b.sectionId then btnFor[b.sectionId] = b end
    end
    local function Open(id) btnFor[id]:GetScript("OnClick")(btnFor[id]) end
    local function Size() return f:GetWidth() .. "x" .. f:GetHeight() end

    -- Centred (the default), a resize grew around the middle: a wider tab
    -- moved the sidebar out from under the pointer.
    f:ClearAllPoints(); f:SetPoint("CENTER")
    f._GetLeft, f._GetTop = 300, 650
    T.ResizeFrame(900, 500)
    local p, rel, rp, x, y = f:GetPoint(1)
    eq("a resize holds the window's top-left corner", p .. "/" .. rp .. "/" .. x .. "/" .. y,
       "TOPLEFT/BOTTOMLEFT/300/650")
    check("  against the screen", rel == UIParent and f:GetNumPoints() == 1)
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -30)
    T.ResizeFrame(1000, 520)
    p, rel, rp, x, y = f:GetPoint(1)
    eq("  a TOPLEFT anchor already holds it: kept", p .. "/" .. rp .. "/" .. x .. "/" .. y, "TOPLEFT/TOPLEFT/40/-30")
    f:ClearAllPoints(); f:SetPoint("CENTER")
    Open("summary")
    eq("a sheet tab fitting itself holds the corner too", (f:GetPoint(1)), "TOPLEFT")
    f:ClearAllPoints(); f:SetPoint("CENTER")
    AltStable.SetWindowMaximized(true)
    eq("maximized: centred, not pinned", (f:GetPoint(1)), "CENTER")
    local grip = f.resizeGrip
    check("the grip exists", grip ~= nil)
    check("  hidden while maximized", not grip:IsShown())
    T.ResizeFrame(950, 500)
    eq("  a resize while maximized doesn't pin it", (f:GetPoint(1)), "CENTER")
    AltStable.SetWindowMaximized(false)
    check("  shown again on Restore", grip:IsShown())
    eq("  in the bottom-right corner", (grip:GetPoint(1)), "BOTTOMRIGHT")

    -- A plugin tab: its own size, then dragged.
    local relaid = 0
    AltStable.RegisterPlugin({ id = "grip222", label = "Grip 222", _isPlugin = true,
        OnActivate = function()
            AltStable.EnsureWindowMinSize(AltStable.LAYOUT.SIDEBAR_WIDTH + 1 + 300, 400)
            AltStable.RequestPluginSize(500)
        end,
        OnResize = function() relaid = relaid + 1 end })
    AltStable._OpenPluginTab("grip222")
    local own = Size()
    local sideH = select(2, W.Floor())          -- the sidebar's floor: taller than the tab's 400
    eq("the plugin tab at its own size", own,
       (AltStable.LAYOUT.SIDEBAR_WIDTH + 1 + 500) .. "x" .. math.max(AltStable.PLUGIN_WINDOW_H, sideH))

    local sizing, bounds, stopped = nil, nil, 0
    f.StartSizing = function(_, point) sizing = point end
    -- The client may leave the window on another anchor after a drag.
    f.StopMovingOrSizing = function() stopped = stopped + 1; f:ClearAllPoints(); f:SetPoint("CENTER") end
    f.SetResizeBounds = function(_, a, b, c, d) bounds = { a, b, c, d } end
    f.SetResizable = function() end
    grip:GetScript("OnMouseDown")(grip, "RightButton")
    eq("a right click doesn't drag", sizing, nil)
    grip:GetScript("OnMouseDown")(grip, "LeftButton")
    eq("the grip drags the bottom-right corner", sizing, "BOTTOMRIGHT")
    eq("  from the top-left corner held", (f:GetPoint(1)), "TOPLEFT")
    local minW, minH = W.Floor()
    check("  no smaller than the tab's floor", bounds and bounds[1] == minW and bounds[2] == minH
          and minW >= AltStable.LAYOUT.SIDEBAR_WIDTH + 1 + 300 and minH >= 400, tostring(bounds and bounds[1]))
    check("  nor bigger than the screen", bounds and bounds[3] <= 1600 and bounds[4] <= 1400)
    grip:GetScript("OnMouseUp")(grip)
    eq("a click that didn't move it: nothing remembered", AltStableConfig.windowSizes, nil)
    eq("  the drag stopped", stopped, 1)

    grip:GetScript("OnMouseDown")(grip, "LeftButton")
    f:SetSize(1000.4, 1090)                       -- the client sizes it while dragging
    relaid = 0
    grip:GetScript("OnMouseUp")(grip)
    local saved = AltStableConfig.windowSizes and AltStableConfig.windowSizes.grip222
    eq("the dragged size is the tab's", saved and (saved[1] .. "x" .. saved[2]), "1000x1090")
    check("  the tab laid out again at it", relaid > 0)
    eq("  the corner held again after the drag", (f:GetPoint(1)), "TOPLEFT")
    AltStable.SetWindowMaximized(true)
    AltStable.SetWindowMaximized(false)
    eq("  Maximize, then Restore, straight after: the dragged size", Size(), "1000x1090")

    Open("summary")
    check("another tab: its own size", Size() ~= "1000x1090")
    AltStable._OpenPluginTab("grip222")
    eq("back on the tab: the dragged size", Size(), "1000x1090")
    AltStable.SetWindowMaximized(true)
    AltStable.SetWindowMaximized(false)
    eq("  Maximize, then Restore: back to it", Size(), "1000x1090")
    AltStable.EnsureWindowMinSize(1100, 400)
    eq("  a floor above it still grows the window", f:GetWidth(), 1100)
    eq("  and is the grip's minimum", (W.Floor()), 1100)

    -- A sheet tab dragged: the size it fits replaced, down to its floor.
    Open("summary")
    local fitted = Size()
    grip:GetScript("OnMouseDown")(grip, "LeftButton")
    f:SetSize(1200, 1200)
    grip:GetScript("OnMouseUp")(grip)
    eq("a sheet tab keeps its dragged size", Size(), "1200x1200")
    AltStable.RefreshSheet()
    eq("  a refresh doesn't fit it back", Size(), "1200x1200")
    AltStableConfig.windowSizes.summary = { 10, 10 }
    T.ResizeFrameToContent()
    local _, _, _, _, floorW, floorH = T.ComputeContentSize()
    eq("  a size below its floor gets the floor", Size(), floorW .. "x" .. floorH)
    AltStableConfig.windowSizes.summary = { 1200, 1200 }
    T.ResizeFrameToContent()

    -- Double-click: the tab's own size again.
    grip:GetScript("OnDoubleClick")(grip)
    eq("a double-click forgets the sheet tab's size", AltStableConfig.windowSizes.summary, nil)
    eq("  and fits it again", Size(), fitted)
    AltStable._OpenPluginTab("grip222")
    eq("opened again: its floor is this visit's", (W.Floor()), AltStable.LAYOUT.SIDEBAR_WIDTH + 1 + 300)
    grip:GetScript("OnDoubleClick")(grip)
    eq("  a plugin tab's too", AltStableConfig.windowSizes, nil)
    eq("  back to the size it asks for", Size(), own)

    -- Options' "Reset to Default": every tab's size forgotten, the open tab
    -- back at its own, the window centred.
    local rb = T.OptResetWindow
    check("Options has the button", rb ~= nil)
    AltStableConfig.windowSizes = { grip222 = { 1000, 1090 }, summary = { 1200, 1200 } }
    AltStableConfig.windowPosition = { "TOPLEFT", "UIParent", "TOPLEFT", 10, -10 }
    Open("summary")
    AltStable._OpenPluginTab("grip222")
    eq("  before: the dragged size", Size(), "1000x1090")
    rb:GetScript("OnClick")(rb)
    eq("  every tab's size forgotten", AltStableConfig.windowSizes, nil)
    eq("  the position too", AltStableConfig.windowPosition, nil)
    eq("  the open tab at its own size", Size(), own)
    eq("  centred", (f:GetPoint(1)), "CENTER")
    Open("summary")
    eq("  another tab: its own too", Size(), fitted)
    -- Maximized: it stays so, and Restore comes back to the tab's own size.
    AltStableConfig.windowSizes = { grip222 = { 1000, 1090 } }
    AltStable._OpenPluginTab("grip222")
    AltStable.SetWindowMaximized(true)
    rb:GetScript("OnClick")(rb)
    check("  maximized, it stays maximized", AltStable.IsWindowMaximized())
    AltStable.SetWindowMaximized(false)
    eq("  Restore: the tab's own size", Size(), own)
    -- With no dragged size, only the position is reset.
    rb:GetScript("OnClick")(rb)
    eq("  nothing dragged: the size untouched", Size(), own)

    -- A saved size below the tab's floor as it is now: the floor wins, the
    -- saved size kept for when it drops (Codex review of #684: a wider
    -- sidebar, then a later request re-applying the narrow width).
    local floorNow = 0
    AltStable.RegisterPlugin({ id = "floor222", label = "Floor 222", _isPlugin = true,
        OnActivate = function()
            AltStable.EnsureWindowMinSize(floorNow, 0)
            AltStable.RequestPluginSize(500)
        end })
    AltStableConfig.windowSizes = { floor222 = { 700, 1100 } }
    floorNow = 900
    AltStable._OpenPluginTab("floor222")
    eq("a saved size under the floor: the floor's width", f:GetWidth(), 900)
    AltStable.RequestPluginSize(520)
    eq("  a later request keeps it", f:GetWidth(), 900)
    eq("  the saved size untouched", AltStableConfig.windowSizes.floor222[1], 700)
    Open("summary")
    floorNow = 0
    AltStable._OpenPluginTab("floor222")
    eq("  the floor gone: the saved size again", f:GetWidth(), 700)

    -- Tabs that keep their own size: one sizing the window to its grid
    -- (Raids) and Options, laid out for 960 x 760. No grip, no saved size.
    AltStable.RegisterPlugin({ id = "fit222", label = "Fit 222", _isPlugin = true, sizesWindow = true, fixedSize = true,
        OnActivate = function() AltStable.RequestWindowSize(700, 1300) end })
    AltStableConfig.windowSizes = { fit222 = { 1200, 1200 }, options = { 1200, 1200 } }
    AltStable._OpenPluginTab("fit222")
    eq("a tab sizing the window to its grid keeps its size", Size(), "700x1300")
    check("  no grip there", not grip:IsShown())
    sizing = nil
    grip:GetScript("OnMouseDown")(grip, "LeftButton")
    eq("  and no drag", sizing, nil)
    Open("summary")
    check("another tab: the grip again", grip:IsShown())
    AltStable.OpenConfig()
    eq("Options keeps its own size", f:GetWidth(), 960)
    check("  no grip there", not grip:IsShown())
    Open("summary")

    -- `sizesWindow` alone is only the glide's measuring: Armory sets it for
    -- compact cards and clears it for the scene, in the same tab. The saved
    -- size and the grip hold through both (Codex follow-up on #684).
    local compact222 = { id = "compact222", label = "Compact 222", _isPlugin = true,
        OnActivate = function() AltStable.RequestPluginSize(600, 1100) end }
    AltStable.RegisterPlugin(compact222)
    AltStableConfig.windowSizes = { compact222 = { 1250, 1150 } }
    AltStable._OpenPluginTab("compact222")
    eq("a plugin in its scene view: its saved size", Size(), "1250x1150")
    compact222.sizesWindow = true
    AltStable.RequestWindowSize(600, 1100)
    eq("  switched to compact cards: still its saved size", Size(), "1250x1150")
    check("  the grip still there", grip:IsShown())
    sizing = nil
    grip:GetScript("OnMouseDown")(grip, "LeftButton")
    eq("  and it drags", sizing, "BOTTOMRIGHT")
    grip:GetScript("OnMouseUp")(grip, "LeftButton")
    Open("summary")
    AltStable._OpenPluginTab("compact222")
    check("  reopened in compact cards: the grip", grip:IsShown())
    eq("  and the saved size", Size(), "1250x1150")
    compact222.sizesWindow = nil
    AltStableConfig.windowSizes = nil
    Open("summary")

    AltStableConfig.windowSizes = savedSizes
    AltStableConfig.enableOpenAnimation = savedAnim
    f.StartSizing, f.StopMovingOrSizing, f.SetResizeBounds, f.SetResizable = nil, nil, nil, nil
    f._GetLeft, f._GetTop = nil, nil
    UIParent:SetWidth(savedW); UIParent:SetHeight(savedH)
    Open("summary")
end

------------------------------------------------------------
-- A plugin tab opened at a size it wasn't laid out for (#702)
------------------------------------------------------------

-- In game a panel built as its tab opens still measured the LAST tab's window,
-- and the first open was laid out for that. `seen` is what the tab would
-- measure when it is laid out again: it must be the window's own end size.
do
    local T = AltStable._test
    AltStable.EnsureSheetVisible()
    local f = T.frame
    -- Room for heights over the sidebar's floor, which each plugin here raises.
    local savedH = UIParent:GetHeight()
    UIParent:SetHeight(4000)
    local function Tick(dt)
        local r = T.WindowAnimRunner()
        local fn = r and r:GetScript("OnUpdate")
        if fn then fn(r, dt) end
    end
    local function Gliding()
        local r = T.WindowAnimRunner()
        return r ~= nil and r:GetScript("OnUpdate") ~= nil
    end
    local function Plugin(id, w, h)
        local p = { id = id, label = id, _isPlugin = true, w = w, h = h, seen = {} }
        p.OnActivate = function() AltStable.RequestWindowSize(p.w, p.h) end
        p.OnResize = function() p.seen[#p.seen + 1] = f:GetWidth() .. "x" .. f:GetHeight() end
        p.OnDeactivate = function() end
        AltStable.RegisterPlugin(p)
        p.btn = T.sidebarBtns[#T.sidebarBtns]
        p.Open = function() p.btn:GetScript("OnClick")(p.btn) end
        return p
    end
    local small, big = Plugin("test702small", 700, 1500), Plugin("test702big", 900, 1600)

    AltStableConfig.enableOpenAnimation = true
    small.Open(); Tick(1); WoW.flushTimers()
    big.Open()
    check("a first open glides to its size", Gliding())
    WoW.flushTimers()
    eq("  and isn't laid out again on the way", #big.seen, 0)
    Tick(1)
    eq("  nor in the frame the window arrives", #big.seen, 0)
    WoW.flushTimers()
    eq("  but once on the next one, at the window's end size", table.concat(big.seen, " "), "900x1600")

    small.Open(); Tick(1); WoW.flushTimers()
    big.Open(); Tick(1); WoW.flushTimers()
    eq("opened again at that size: not laid out again", #big.seen, 1)

    small.Open(); Tick(1); WoW.flushTimers()
    big.w = 950
    big.Open(); Tick(1); WoW.flushTimers()
    eq("opened at another width: laid out for it", big.seen[2], "950x1600")
    small.Open(); Tick(1); WoW.flushTimers()
    big.h = 1640
    big.Open(); Tick(1); WoW.flushTimers()
    eq("  at another height too", big.seen[3], "950x1640")

    AltStableConfig.enableOpenAnimation = false
    AltStable.SetSidebarCompact(not AltStableConfig.sidebarCompact)
    local n = #big.seen
    small.Open(); WoW.flushTimers()
    big.Open(); WoW.flushTimers()
    eq("the sidebar toggled on the tab itself: already laid out for it", #big.seen, n)
    small.Open(); WoW.flushTimers()
    AltStable.SetSidebarCompact(not AltStableConfig.sidebarCompact)
    big.Open(); WoW.flushTimers()
    eq("  toggled on another tab: laid out again", #big.seen, n + 1)
    AltStable.SetSidebarCompact(not AltStableConfig.sidebarCompact)

    local still = Plugin("test702off", 720, 1540)
    still.Open()
    eq("with the animation off, not in the call that opens it", #still.seen, 0)
    WoW.flushTimers()
    eq("  but on the next frame", table.concat(still.seen, " "), "720x1540")

    AltStableConfig.enableOpenAnimation = true
    local same = Plugin("test702same", 720, 1540)
    same.Open()
    check("a first open at the size the window has makes no trip", not Gliding())
    WoW.flushTimers()
    eq("  and is laid out again all the same", #same.seen, 1)

    local left = Plugin("test702left", 860, 1560)
    small.Open(); Tick(1); WoW.flushTimers()
    local smalls = #small.seen
    left.Open(); Tick(1)
    small.Open(); Tick(1); WoW.flushTimers()
    eq("left before the next frame: not laid out", #left.seen, 0)
    eq("  nor the tab opened instead, laid out at its size before", #small.seen, smalls)
    left.Open(); Tick(1); WoW.flushTimers()
    eq("  and its next open asks again", #left.seen, 1)

    -- The sidebar toggled in that one frame: its glide lays the tab out
    -- itself, so the pending layout doesn't run in the middle of it.
    small.Open(); Tick(1); WoW.flushTimers()
    left.w = 880
    left.Open(); Tick(1)
    AltStable.SetSidebarCompact(not AltStableConfig.sidebarCompact)
    check("the sidebar toggled in that frame glides", Gliding())
    local before = #left.seen
    WoW.flushTimers()
    eq("  and the tab isn't laid out again on the way", #left.seen, before)
    Tick(1)
    AltStable.SetSidebarCompact(not AltStableConfig.sidebarCompact); Tick(1); WoW.flushTimers()

    -- The grip grabbed during the glide (Codex on #717): the layout waits for
    -- its release, since a tab's may size the window.
    local savedSizes = AltStableConfig.windowSizes
    f.StartSizing, f.StopMovingOrSizing = function() end, function() end
    local grip = f.resizeGrip
    local function Grab() grip:GetScript("OnMouseDown")(grip, "LeftButton") end
    local function Release() grip:GetScript("OnMouseUp")(grip, "LeftButton") end
    small.Open(); Tick(1); WoW.flushTimers()
    left.w = 900
    left.Open(); Tick(0.05)
    check("grabbed while it glides", Gliding())
    local n0 = #left.seen
    Grab()
    WoW.flushTimers()
    eq("the grip held: not laid out under it", #left.seen, n0)
    Release()
    WoW.flushTimers()
    eq("  let go without a drag: laid out then", #left.seen, n0 + 1)
    eq("  at the window's size", left.seen[#left.seen], "900x1560")
    Grab(); Release(); WoW.flushTimers()
    eq("  a plain click on the grip: not again", #left.seen, n0 + 1)

    small.Open(); Tick(1); WoW.flushTimers()
    left.w = 910
    left.Open(); Tick(0.05)
    Grab()
    WoW.flushTimers()
    f:SetSize(940, 1580)
    Release()
    eq("dragged to another size: laid out once, by the release", #left.seen, n0 + 2)
    eq("  at the dragged size", left.seen[#left.seen], "940x1580")
    WoW.flushTimers()
    eq("  and no more", #left.seen, n0 + 2)
    Grab(); Release(); WoW.flushTimers()
    eq("  nor by a plain click on the grip after it (Codex on #717)", #left.seen, n0 + 2)
    small.Open(); Tick(1); WoW.flushTimers()
    left.Open(); Tick(1); WoW.flushTimers()
    eq("  nor by opening it again at that size", #left.seen, n0 + 2)

    -- The title bar grabbed during the glide: the same wait (Codex on #720).
    local savedPos = AltStableConfig.windowPosition
    f.StartMoving = function() end
    local title = AltStable._test.titleBar
    local function Drag() title:GetScript("OnDragStart")(title) end
    local function Drop() title:GetScript("OnDragStop")(title) end
    small.Open(); Tick(1); WoW.flushTimers()
    left.w = 925; AltStableConfig.windowSizes = nil
    left.Open(); Tick(0.05)
    check("the title bar grabbed while it glides", Gliding())
    local d0 = #left.seen
    Drag()
    WoW.flushTimers()
    eq("  not laid out under the drag", #left.seen, d0)
    Drop(); WoW.flushTimers()
    eq("  dropped: laid out then, once", #left.seen, d0 + 1)
    Drag(); Drop(); WoW.flushTimers()
    eq("  a drag after that: not again", #left.seen, d0 + 1)
    small.Open(); Tick(1); WoW.flushTimers()
    left.w = 935
    left.Open(); Tick(0.05)
    Drag()
    f:Hide(); f:Show()
    left.Open(); Tick(1); WoW.flushTimers()
    eq("  closed in the middle of a drag: its next open is laid out", left.seen[#left.seen], "935x1560")
    f.StartMoving = nil
    AltStableConfig.windowPosition = savedPos
    f.StartSizing, f.StopMovingOrSizing = nil, nil
    AltStableConfig.windowSizes = savedSizes

    AltStableConfig.enableOpenAnimation = false
    local summary
    for _, b in ipairs(T.sidebarBtns) do if b.sectionId == "summary" then summary = b end end
    summary:GetScript("OnClick")(summary)
    WoW.flushTimers()
    AltStableConfig.enableOpenAnimation = true
    UIParent:SetHeight(savedH)
end

------------------------------------------------------------
-- Put against the screen's right edge, the window stays there
------------------------------------------------------------

-- The stub's GetLeft/GetRight/GetTop are numbers, not worked out from the
-- anchors: a test sets where the window stands, and reads the anchor.
do
    local T = AltStable._test
    AltStable.EnsureSheetVisible()
    local f, W, bar, grip = T.frame, T.WinSize, T.titleBar, T.frame.resizeGrip
    local savedW, savedH, savedScale = UIParent:GetWidth(), UIParent:GetHeight(), f:GetScale()
    local savedPos, savedSizes = AltStableConfig.windowPosition, AltStableConfig.windowSizes
    local savedRemember, savedAnim = AltStableConfig.rememberWindowPosition, AltStableConfig.enableOpenAnimation
    UIParent:SetWidth(2500); UIParent:SetHeight(1600)
    AltStableConfig.rememberWindowPosition, AltStableConfig.enableOpenAnimation = true, false
    AltStableConfig.windowSizes = nil
    f:SetScale(1.25)
    local screen = 2500 * UIParent:GetEffectiveScale() / f:GetEffectiveScale()   -- in the window's units
    local function Anchor()
        local p, rel, rp, x, y = f:GetPoint(1)
        if f:GetNumPoints() ~= 1 or rel ~= UIParent then return "?" end
        return p .. "/" .. rp .. "/" .. x .. "/" .. y
    end
    local function Stand(gap, top)
        f._GetRight = screen - gap
        f._GetLeft, f._GetTop = f._GetRight - f:GetWidth(), top or 700
    end
    -- The client re-anchors a window it moved, wherever it stands.
    f.StartMoving, f.StartSizing = function() end, function() end
    f.StopMovingOrSizing = function() f:ClearAllPoints(); f:SetPoint("RIGHT", UIParent, "RIGHT", -300, 5) end
    f.SetResizable, f.SetResizeBounds = function() end, function() end
    local function Drag(gap, top)
        bar:GetScript("OnDragStart")(bar); Stand(gap, top); bar:GetScript("OnDragStop")(bar)
    end
    local RIGHT = "TOPRIGHT/BOTTOMRIGHT/0/700"

    Drag(37.4)
    eq("let go near the right edge: held by its top-right corner, flush", Anchor(), RIGHT)
    local pos = AltStableConfig.windowPosition
    eq("  and saved so", pos.point .. "/" .. pos.relativePoint .. "/" .. pos.x .. "/" .. pos.y, RIGHT)
    T.ResizeFrame(900, 1100)
    eq("  a tab's own size keeps it", Anchor(), RIGHT)
    local summary
    for _, b in ipairs(T.sidebarBtns) do if b.sectionId == "summary" then summary = b end end
    summary:GetScript("OnClick")(summary)
    T.ResizeFrameToContent()
    eq("  a sheet tab fitting itself too", Anchor(), RIGHT)

    Drag(40); eq("40 from the edge: at it", Anchor(), RIGHT)
    Drag(41)
    check("41 from it: the top-left corner held", Anchor():find("^TOPLEFT/BOTTOMLEFT/") ~= nil, Anchor())
    local free = Anchor()
    -- A wide tab, pushed to the edge by the screen clamp: not put there.
    Stand(0); T.ResizeFrame(1600, 1100)
    eq("pushed to the edge by a wide tab: the corner it had", Anchor(), free)
    T.ResizeFrame(900, 1100)
    eq("  and after it", Anchor(), free)

    -- The grip sizes from the top-left corner whichever is held.
    AltStable._OpenPluginTab("grip222")
    local function Grab() grip:GetScript("OnMouseDown")(grip, "LeftButton") end
    local function Release() grip:GetScript("OnMouseUp")(grip, "LeftButton") end
    Drag(0)
    Grab()
    check("the grip held: from the top-left corner", Anchor():find("^TOPLEFT/") ~= nil, Anchor())
    Release()
    eq("  a click on it: back against the edge", Anchor(), RIGHT)
    Grab(); f:SetSize(f:GetWidth() - 200, f:GetHeight()); Stand(200); Release()
    check("  dragged away from the edge: the top-left corner", Anchor():find("^TOPLEFT/") ~= nil, Anchor())
    -- Pushed to the edge by the clamp, away from where its anchor puts it.
    local held = Anchor()
    Stand(0); Grab(); Release()
    eq("  a click while the clamp has it at the edge: the anchor it had", Anchor(), held)
    Grab(); f:SetSize(f:GetWidth() - 40, f:GetHeight() + 60); Stand(40); Release()
    eq("  its height dragged there, the width hardly: the same (Codex on #720)", Anchor(), held)
    local at = AltStableConfig.windowPosition
    eq("    and saved so", at.point .. "/" .. at.relativePoint .. "/" .. at.x .. "/" .. at.y, held)
    Drag(0); Grab(); f:SetSize(f:GetWidth(), f:GetHeight() - 60); Release()
    eq("  against the edge, only its height dragged: still against it", Anchor(), RIGHT)
    Grab(); f:SetSize(f:GetWidth() - 41, f:GetHeight()); Stand(41); Release()
    check("    its width by more than that: the top-left corner", Anchor():find("^TOPLEFT/") ~= nil, Anchor())
    Drag(0)
    Grab(); f:SetSize(f:GetWidth() - 200, f:GetHeight()); Stand(200); Release()
    Grab(); f:SetSize(f:GetWidth() + 200, f:GetHeight()); Stand(10); Release()
    eq("  dragged to the edge: held there", Anchor(), RIGHT)
    eq("    and saved so", AltStableConfig.windowPosition.point, "TOPRIGHT")

    -- A position saved before this, as the client anchored it.
    local function From(...) f:ClearAllPoints(); f:SetPoint(...); Stand(0); T.ResizeFrame(900, 1100); return Anchor() end
    eq("saved near the edge by an older version: against it", From("RIGHT", UIParent, "RIGHT", -37.4, -29.2), RIGHT)
    eq("  by a corner too", From("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -12, 30), RIGHT)
    check("  further away: the top-left corner",
          From("RIGHT", UIParent, "RIGHT", -60, -29):find("^TOPLEFT/") ~= nil, Anchor())
    check("  right of the screen's middle isn't the edge",
          From("RIGHT", UIParent, "CENTER", 20, 0):find("^TOPLEFT/") ~= nil, Anchor())
    check("  nor its left side near the right edge",
          From("LEFT", UIParent, "RIGHT", -20, 0):find("^TOPLEFT/") ~= nil, Anchor())

    -- Through what moves the window for a while.
    Drag(0)
    AltStable.SetWindowMaximized(true)
    eq("maximized: centred", (f:GetPoint(1)), "CENTER")
    bar:GetScript("OnDragStop")(bar)
    AltStable.SetWindowMaximized(false)
    eq("  restored: against the edge", Anchor(), RIGHT)
    AltStableConfig.enableOpenAnimation = true
    AltStable.AnimateWindowChange(function() T.ResizeFrame(1000, 1150) end)
    local runner = T.WindowAnimRunner()
    check("a glide is on its way", runner:GetScript("OnUpdate") ~= nil)
    bar:GetScript("OnDragStart")(bar)
    check("  a drag of the title bar ends it first", runner:GetScript("OnUpdate") == nil)
    eq("  settled against the edge", Anchor(), RIGHT)
    f:ClearAllPoints(); f:SetPoint("TOPRIGHT", UIParent, "BOTTOMRIGHT", 0, 700)
    AltStableConfig.enableOpenAnimation = false
    AltStable.ResetWindowPosition()
    T.ResizeFrame(900, 1100)
    check("the position reset: no longer against it", Anchor():find("^TOPLEFT/") ~= nil, Anchor())

    f.StartMoving, f.StartSizing, f.StopMovingOrSizing, f.SetResizable, f.SetResizeBounds = nil, nil, nil, nil, nil
    f._GetLeft, f._GetTop, f._GetRight = nil, nil, nil
    f:SetScale(savedScale)
    UIParent:SetWidth(savedW); UIParent:SetHeight(savedH)
    AltStableConfig.windowPosition, AltStableConfig.windowSizes = savedPos, savedSizes
    AltStableConfig.rememberWindowPosition, AltStableConfig.enableOpenAnimation = savedRemember, savedAnim
    f:ClearAllPoints(); f:SetPoint("CENTER")
    summary:GetScript("OnClick")(summary)
end

WoW.finish("test_sheetui", passed, failed)
