------------------------------------------------------------
-- test_drawers.lua - the sheet as a drawer beside Blizzard's windows
-- (Drawers.lua: the bank #446, the character window #445, the profession
-- window #442)
--
-- Pinned: each window gets Blizzard's own side tab under its side tabs, once
-- the window exists (the profession window loads on demand); a click docks
-- the sheet on our tab (Warband, Account Summary, Skills) and the window's
-- side tabs ride the drawer's outer edge; a second click, or the window's x,
-- slides it in; out or shut is remembered per window and per character; the
-- window closing takes the drawer at once; one drawer at a time, a click
-- moving it, a visit never taking it; no room opens the sheet floating on a
-- click and nothing on a visit; each window's Options box and the bank's
-- module apply at once. The sheet's docking is SheetUI's (test_sheetui):
-- recorded here.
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
AltStable.SetConfigValue = function(k, v) AltStableConfig[k] = v end
AltStable.IsPluginEnabled = function(k)
    return not (AltStableConfig.plugins and AltStableConfig.plugins[k] == false)
end

-- Blizzard's side tab, as SharedUIPanelTemplates.xml builds it: its icon and
-- selected art, and the mixin's check and mouse-up handler.
WoW.templates.LargeSideTabButtonTemplate = function(f)
    f.Icon = f:CreateTexture(nil, "ARTWORK")
    f.SelectedTexture = f:CreateTexture(nil, "OVERLAY")
    f.SelectedTexture:Hide()
    -- The mixin's interior: the icon's edges trimmed, right side up.
    f.UpdateIconInterior = function(self)
        if self.fillToInterior then self.Icon:SetTexCoord(0.03125, 0.96875, 0.03125, 0.96875) end
    end
    f.SetChecked = function(self, on)
        self.SelectedTexture:SetShown(on and true or false)
        self:UpdateIconInterior()
    end
    f.SetCustomOnMouseUpHandler = function(self, fn) self.customMouseUpHandler = fn end
end
local function Up(tab, button, inside) tab.customMouseUpHandler(tab, button or "LeftButton", inside ~= false) end
local function Lit(tab) return tab.SelectedTexture:IsShown() end
local function Rel(f) return select(2, f:GetPoint(1)) end

-- The bank (BankFrame.lua): a pool released and re-anchored on every
-- refresh, the first page tab at the corner, the rest under it.
BankFrame = CreateFrame("Frame", "BankFrame", UIParent)
local pages = { CreateFrame("Frame", nil, BankFrame), CreateFrame("Frame", nil, BankFrame) }
local active = {}
BankFrame.bankPageTabPool = { EnumerateActive = function() return pairs(active) end }
function BankFrame:RefreshPageTabs(n)
    active = {}
    local last
    for i = 1, n or 1 do
        local t = pages[i]
        t:ClearAllPoints()
        if last then t:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -2)
        else t:SetPoint("TOPLEFT", self, "TOPRIGHT", 0, -60) end
        active[t] = true
        last = t
    end
end
BankFrame:RefreshPageTabs(1)
BankFrame:Hide()

-- The character window (Camelot CharacterFrame.xml): ModeTabs at the top
-- right, its shown tabs stacked inside it by UpdateTabLayout.
CharacterFrame = CreateFrame("Frame", "CharacterFrame", UIParent)
local box = CreateFrame("Frame", nil, CharacterFrame)
CharacterFrame.ModeTabs = box
box:SetPoint("TOPLEFT", CharacterFrame, "TOPRIGHT", 0, -30)
box.Tabs = {}
for i = 1, 6 do box.Tabs[i] = CreateFrame("Frame", nil, box) end
box.Tabs[4]:Hide()   -- the PvP tab, until it has something
box.Tabs[6]:Hide()   -- the Statistics tab
function CharacterFrame:UpdateTabLayout()
    local prev
    for _, t in ipairs(self.ModeTabs.Tabs) do
        t:ClearAllPoints()
        if t:IsShown() then
            if prev then t:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -2)
            else t:SetPoint("TOPLEFT", self.ModeTabs, "TOPLEFT") end
            prev = t
        end
    end
end
CharacterFrame:UpdateTabLayout()
CharacterFrame:Hide()

-- The sheet's dock, recorded: one window, so docking on another host moves
-- it there (its onUndocked first), as SheetUI does.
local win = CreateFrame("Frame", nil, UIParent)
local docked, closing, dockHost, lastOpts, calls = nil, nil, nil, nil, {}
local noRoom = false
local function Undocked()
    local o = docked
    docked, closing, dockHost = nil, nil, nil
    if o and o.onUndocked then o.onUndocked() end
end
AltStable._DockWindow = function(host, opts)
    calls[#calls + 1] = "dock"
    lastOpts = opts
    if noRoom then return false, "room" end
    if docked and dockHost == host then closing = false; return true end
    if docked then Undocked() end
    docked, closing, dockHost = opts, false, host
    opts.open()
    return true
end
AltStable._UndockWindow = function(slide)
    calls[#calls + 1] = slide and "slide in" or "undock"
    if not docked then return false end
    if slide then closing = true else Undocked() end
    return true
end
AltStable._DockedWindow = function()
    if docked then return win, closing == true, dockHost end
end
local recheckEdge
AltStable._DockRecheck = function(edge) calls[#calls + 1] = "recheck"; recheckEdge = edge end
AltStable._DockRaise = function() calls[#calls + 1] = "raise" end
local asked, askedOpts = {}, nil
AltStable.OpenSheetOn = function(id, o) asked[#asked + 1] = id; askedOpts = o; return true end
AltStable._OpenSection = function(id, o) asked[#asked + 1] = id; askedOpts = o; return true end
local function Reset() calls, asked, askedOpts = {}, {}, nil end

assert(loadfile("Drawers.lua"))()
local D = AltStable.Drawers
local function Fire(event, ...) D.events:GetScript("OnEvent")(D.events, event, ...) end
local function Mem(key) return D.Remembered(key) end

------------------------------------------------------------
-- Login: the windows that exist get their tab
------------------------------------------------------------
check("four windows", D.hosts.bank and D.hosts.character and D.hosts.profession and D.hosts.legacy and #D.order == 4)
check("no tab before login", D.hosts.bank.tab == nil and D.hosts.character.tab == nil)
eq("a window that doesn't exist: no tab", D.Ensure("profession"), nil)
Fire("PLAYER_LOGIN")
local bankTab, charTab = D.hosts.bank.tab, D.hosts.character.tab
check("login: the bank's tab", bankTab ~= nil and bankTab:GetParent() == BankFrame)
check("  the character window's", charTab ~= nil and charTab:GetParent() == CharacterFrame)
eq("  the profession window's not yet: Blizzard_Professions isn't loaded", D.hosts.profession.tab, nil)
eq("  nor the Legacy window's: Blizzard_LegacySystem isn't", D.hosts.legacy.tab, nil)
eq("Blizzard's side tab", bankTab._template, "LargeSideTabButtonTemplate")
eq("  filling the tab, as the windows' own", charTab.fillToInterior, true)
check("  the bank's: our Warband icon", bankTab.Icon:GetTexture():find("warband%.tga") ~= nil)
check("  the character window's: Account Summary's", charTab.Icon:GetTexture():find("account%-summary%.tga") ~= nil)
-- Our TGAs are stored bottom row first and drawn upside down through the
-- tab's mask: flipped top to bottom, and kept so through SetChecked.
local function Flipped(tab)
    local a = { tab.Icon:GetTexCoord() }
    local n = #a
    if n == 4 then return a[3] > a[4] end            -- left, right, top, bottom
    if n == 8 then return a[2] > a[4] end            -- UL, LL, UR, LR
    return false
end
check("  the icon drawn the right way up (flipped through the mask)", Flipped(bankTab) and Flipped(charTab))
charTab:SetChecked(true); charTab:SetChecked(false)
check("  still after the mixin's SetChecked", Flipped(charTab))
check("  shown", bankTab:IsShown() and charTab:IsShown())
check("  unlit", not Lit(bankTab) and not Lit(charTab))
eq("  nothing docked by a login", #calls, 0)
eq("  built once", D.Ensure("bank"), bankTab)

-- The hover says what it opens.
local lines = {}
local tt = { SetText = function(_, t) lines = { t } end, AddLine = function(_, t) lines[#lines + 1] = t end }
eq("the hover is ours", charTab:GetTooltipTextSetupFunction()(tt), true)
eq("  it names the tab", lines[1], "AltStable: Account Summary")
check("  and says what it shows", (lines[2] or ""):find("side by side") ~= nil)
bankTab:GetTooltipTextSetupFunction()(tt)
eq("  the bank's names Warband", lines[1], "AltStable: Warband Bank")

------------------------------------------------------------
-- The bank (#446)
------------------------------------------------------------
BankFrame:Show()
local p, rel, rp, x, y = bankTab:GetPoint(1)
check("the bank's tab under the last page tab", p == "TOPLEFT" and rel == pages[1] and rp == "BOTTOMLEFT" and y == -2)
eq("  the page tab left at the bank's corner", Rel(pages[1]), BankFrame)
BankFrame:RefreshPageTabs(2)
eq("a refresh re-places it, under the new last page", Rel(bankTab), pages[2])
eq("  placed once", bankTab:GetNumPoints(), 1)

-- No room right of the bank: a click opens the sheet floating, unremembered.
noRoom = true
Up(bankTab)
eq("no room: the dock tried", calls[1], "dock")
eq("  declaring Warband's floor", lastOpts and lastOpts.minPanelW, 740)
eq("  the sheet opened floating, on Warband", asked[1], "warband")
check("  the tab unlit", not Lit(bankTab))
eq("  not remembered out", Mem("bank"), false)
AltStableConfig.drawerOpen = { bank = { [WoW.player.guid] = true } }
Reset()
BankFrame:Hide(); BankFrame:Show()
eq("  left out, no room at the visit: tried", calls[1], "dock")
eq("  but nothing floats up by itself", #asked, 0)
AltStableConfig.drawerOpen = nil
noRoom = false
Reset()

Up(bankTab, "RightButton")
Up(bankTab, "LeftButton", false)
eq("a right-click or a release outside: nothing", #calls, 0)
Up(bankTab)
eq("a click docks the sheet", calls[1], "dock")
eq("  beside the bank", dockHost, BankFrame)
eq("  on the Warband tab", asked[1], "warband")
eq("  keeping the game UI up", askedOpts and askedOpts.keepGameUI, true)
eq("  as the bank's open", askedOpts and askedOpts.args and askedOpts.args[1], "bank")
check("  the tab lit", Lit(bankTab))
eq("  remembered for this character, for the bank", Mem("bank"), true)
eq("  not for the other windows", Mem("character"), false)
p, rel, rp = pages[1]:GetPoint(1)
check("  the first page tab on the drawer's edge", rel == win and rp == "TOPRIGHT", tostring(rel))
eq("  moved alone: one point", pages[1]:GetNumPoints(), 1)
eq("  the second still hangs from it", Rel(pages[2]), pages[1])
eq("  ours under the last", Rel(bankTab), pages[2])
BankFrame:RefreshPageTabs(2)
eq("  a refresh while out: back on the drawer's edge", Rel(pages[1]), win)

Up(bankTab)
eq("a second click slides it in", calls[2], "slide in")
check("  unlit as it goes", not Lit(bankTab))
eq("  shut is remembered", Mem("bank"), false)
Up(bankTab)
eq("a click while it goes in: out again", calls[3], "dock")
check("  lit again", Lit(bankTab))
docked.onClose()   -- the window's x
eq("the window's x slides it in", calls[4], "slide in")
eq("  and shuts it for good", Mem("bank"), false)
Undocked()          -- the slide ends
eq("  undocked: the page tab back at the bank's corner", Rel(pages[1]), BankFrame)
eq("  ours still under the last", Rel(bankTab), pages[2])

-- Left out: the bank closing takes it at once; out again at the next visit.
Up(bankTab)
Reset()
BankFrame:Hide()
eq("the bank closing undocks it at once", calls[1], "undock")
eq("  still remembered out", Mem("bank"), true)
BankFrame:Show()
eq("the next visit: out with the bank", calls[2], "dock")
Fire("BANKFRAME_OPENED")
eq("  once, though the bank's event comes too", #calls, 2)
check("  lit", Lit(bankTab))
local mine = WoW.player.guid
WoW.player.guid = "Player-Other-446"
eq("another character: shut until it opens its own", Mem("bank"), false)
WoW.player.guid = mine

------------------------------------------------------------
-- Two of these windows up: no drawer. The game puts the second beside the
-- first, where the drawer is (the character and profession windows,
-- enchanting gear): the owner's call, any two of them.
------------------------------------------------------------
Reset()
CharacterFrame:Show()
p, rel, rp, x, y = charTab:GetPoint(1)
check("the character window's tab under its last shown tab", rel == box.Tabs[5] and rp == "BOTTOMLEFT" and y == -2, tostring(rel))
eq("  its tabs' box left at its corner", Rel(box), CharacterFrame)
eq("a second window up closes the drawer on the first", calls[1], "undock")
eq("  only that", #calls, 1)
check("  nothing docked", docked == nil)
check("  the bank's tab unlit", not Lit(bankTab))
eq("  the bank's page tabs home", Rel(pages[1]), BankFrame)
eq("  the bank's memory kept", Mem("bank"), true)
Reset()
Up(charTab)
eq("a click with two up: no dock", #calls, 0)
eq("  the sheet opened floating, on Account Summary", asked[1], "summary")
eq("  keeping the game UI up, or the presentation hides both windows", askedOpts and askedOpts.keepGameUI, true)
check("  its tab unlit", not Lit(charTab))
eq("  not remembered out", Mem("character"), false)
Up(bankTab)
eq("  the bank's the same: floating, on Warband", asked[2], "warband")
check("  nothing docked", docked == nil)

-- One of them going: the other, left out, gets its drawer back - a frame
-- later, once Blizzard has moved it back to its slot: no room at the hide
-- itself, room once it's there (Codex on #592).
Reset()
noRoom = true
CharacterFrame:Hide()
eq("the character window going: nothing tried while the panels move", #calls, 0)
noRoom = false
WoW.flushTimers()   -- a frame later: Blizzard has moved the one left
eq("the character window going: the bank's drawer out again", dockHost, BankFrame)
check("  lit", Lit(bankTab))
BankFrame:Hide()
eq("  then the bank going takes it", docked, nil)

-- Both closing in the same frame (Escape): nothing docked beside a window
-- that is gone by then.
BankFrame:Show()
CharacterFrame:Show()
Reset()
CharacterFrame:Hide(); BankFrame:Hide()
WoW.flushTimers()
eq("both closing at once: nothing docked a frame later", #calls, 0)
check("  nothing out", docked == nil)
-- The one left without room once it's back in place: nothing floats up.
BankFrame:Show()
CharacterFrame:Show()
Reset()
noRoom = true
CharacterFrame:Hide()
WoW.flushTimers()
eq("the one left, no room: the dock tried", calls[1], "dock")
eq("  and nothing floating by itself", #asked, 0)
noRoom = false
BankFrame:Hide()

-- A visit beside another window, left out: no drawer and nothing floating.
CharacterFrame:Show()   -- shut: nothing
Reset()
BankFrame:Show()
eq("the bank, left out, opening beside the character window: no dock", #calls, 0)
eq("  and nothing floating", #asked, 0)
BankFrame:Hide()
WoW.flushTimers()
eq("the bank going, the character window shut: nothing out", docked, nil)
BankFrame:Show()
AltStableConfig.drawerBank = false
CharacterFrame:Hide()
WoW.flushTimers()
eq("the character window going, the bank's box off: nothing out", docked, nil)
AltStableConfig.drawerBank = nil
BankFrame:Hide()

-- The character window's own drawer.
D.Remember("character", true)
Reset()
CharacterFrame:Show()
eq("the character window, left out: its drawer", dockHost, CharacterFrame)
eq("  on Account Summary", asked[1], "summary")
eq("  no floor declared: the sheet's own minimum", lastOpts.minPanelW, nil)
check("  its tab lit", Lit(charTab))
-- Alt+Z hides UIParent: the window's OnHide fires with its own flag still set.
-- Not a close: the drawer stays, on the tab it is on (Codex on #592).
Reset()
CharacterFrame:GetScript("OnHide")(CharacterFrame)
eq("hidden with its parent only: nothing undocked", #calls, 0)
eq("  still docked on it", dockHost, CharacterFrame)
p, rel, rp, x, y = box:GetPoint(1)
check("  the tabs' box on the drawer's edge", rel == win and rp == "TOPRIGHT" and y == -30, tostring(rel))
eq("  ours still under its last tab", Rel(charTab), box.Tabs[5])
box.Tabs[6]:Show()
CharacterFrame:UpdateTabLayout()
eq("a tab shown by Blizzard: ours under it", Rel(charTab), box.Tabs[6])

-- The window widening under it: the dock rechecks its room.
Reset()
CharacterFrame:GetScript("OnSizeChanged")(CharacterFrame)
eq("the character window resized while docked: room rechecked", calls[1], "recheck")
BankFrame:GetScript("OnSizeChanged")(BankFrame)
eq("  not for a window it isn't on", #calls, 1)
-- The window raised (the panel manager's relayout): the drawer raised with it,
-- back over whatever came up since it docked (#597, Codex on #598).
Reset()
CharacterFrame:Raise()
eq("the character window raised while docked: the drawer raised", calls[1], "raise")
BankFrame:Raise()
eq("  not for a window it isn't on", #calls, 1)

-- The bank opening with it out: closed, and the bank, left out too, doesn't
-- take it; the bank going gives it back.
Reset()
BankFrame:Show()
eq("the bank opening: the character window's drawer closed", calls[1], "undock")
eq("  the bank, left out too, doesn't take it", #calls, 1)
check("  nothing docked", docked == nil)
eq("  its box home", Rel(box), CharacterFrame)
BankFrame:Hide()
WoW.flushTimers()
eq("the bank going: the character window's out again", dockHost, CharacterFrame)

-- The character window closing takes it.
Reset()
CharacterFrame:Hide()
eq("the character window closing undocks it", calls[1], "undock")
check("  nothing docked", docked == nil)
eq("  its box home", Rel(box), CharacterFrame)
eq("  nothing else up: nothing out", #calls, 1)

------------------------------------------------------------
-- The profession window (#442), loaded on demand
------------------------------------------------------------
ProfessionsFrame = CreateFrame("Frame", "ProfessionsFrame", UIParent)
local overview = CreateFrame("Frame", nil, ProfessionsFrame)
ProfessionsFrame.ProfessionsOverviewTab = overview
overview:SetPoint("TOPLEFT", ProfessionsFrame, "TOPRIGHT", 0, -60)
ProfessionsFrame.rightProfessionTabs = {}
local prev = overview
for i = 1, 4 do
    local t = CreateFrame("Frame", nil, ProfessionsFrame)
    t:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -2)
    ProfessionsFrame.rightProfessionTabs[i] = t
    prev = t
end
function ProfessionsFrame:RefreshRightTabs(n)
    for i, t in ipairs(self.rightProfessionTabs) do t:SetShown(i <= (n or 2)) end
end
ProfessionsFrame:RefreshRightTabs(2)
ProfessionsFrame:Hide()
Fire("ADDON_LOADED", "Blizzard_SomethingElse")
eq("another addon loading: nothing", D.hosts.profession.tab, nil)
Fire("ADDON_LOADED", "Blizzard_Professions")
local profTab = D.hosts.profession.tab
check("Blizzard_Professions loading: its tab", profTab ~= nil and profTab:GetParent() == ProfessionsFrame)
check("  Skills' icon", profTab.Icon:GetTexture():find("skills%.tga") ~= nil)
ProfessionsFrame:Show()
p, rel, rp, x, y = profTab:GetPoint(1)
check("  under the last shown profession tab", rel == ProfessionsFrame.rightProfessionTabs[2] and y == -2, tostring(rel))
ProfessionsFrame:RefreshRightTabs(3)
eq("a profession learned: ours under the new last", Rel(profTab), ProfessionsFrame.rightProfessionTabs[3])
ProfessionsFrame:RefreshRightTabs(0)
eq("  none: under the overview tab", Rel(profTab), overview)
ProfessionsFrame:RefreshRightTabs(2)
Reset()
Up(profTab)
eq("a click docks beside the profession window", dockHost, ProfessionsFrame)
eq("  on Skills", asked[1], "skills")
D.hosts.profession.open()
eq("  its open keeps the game UI up, floating or not", askedOpts and askedOpts.keepGameUI, true)
check("  lit", Lit(profTab))
p, rel, rp, x, y = overview:GetPoint(1)
check("  the overview tab on the drawer's edge", rel == win and rp == "TOPRIGHT" and y == -60, tostring(rel))
eq("  ours under the last profession", Rel(profTab), ProfessionsFrame.rightProfessionTabs[2])
-- The owner's case: enchanting gear, the character window opened beside it.
CharacterFrame:Show()
eq("the character window opened beside it: the drawer closed", docked, nil)
eq("  the overview tab home", Rel(overview), ProfessionsFrame)
check("  unlit", not Lit(profTab))
CharacterFrame:Hide()
WoW.flushTimers()
eq("  the character window gone: out again on the profession window", dockHost, ProfessionsFrame)
Reset()
ProfessionsFrame:Hide()
eq("its window closing undocks it", calls[1], "undock")
eq("  the overview tab home", Rel(overview), ProfessionsFrame)

------------------------------------------------------------
-- The Legacy window, loaded on demand: three fixed side tabs
------------------------------------------------------------
LegacySystemFrame = CreateFrame("Frame", "LegacySystemFrame", UIParent)
LegacySystemFrame.Tabs = {}
prev = nil
for i = 1, 3 do
    local t = CreateFrame("Frame", nil, LegacySystemFrame)
    if prev then t:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -2)
    else t:SetPoint("TOPLEFT", LegacySystemFrame, "TOPRIGHT", 0, -60) end
    LegacySystemFrame.Tabs[i] = t
    prev = t
end
local legacyTabs = LegacySystemFrame.Tabs
LegacySystemFrame:Hide()
Fire("ADDON_LOADED", "Blizzard_Professions")
eq("another window's addon loading: no Legacy tab", D.hosts.legacy.tab, nil)
Fire("ADDON_LOADED", "Blizzard_LegacySystem")
local legTab = D.hosts.legacy.tab
check("Blizzard_LegacySystem loading: its tab", legTab ~= nil and legTab:GetParent() == LegacySystemFrame)
check("  Legacy's icon", legTab.Icon:GetTexture():find("legacy%.tga") ~= nil)
legTab:GetTooltipTextSetupFunction()(tt)
eq("  its hover names the tab", lines[1], "AltStable: Legacy Challenges")
Reset()
LegacySystemFrame:Show()
p, rel, rp, x, y = legTab:GetPoint(1)
check("  under the last of its tabs", rel == legacyTabs[3] and rp == "BOTTOMLEFT" and y == -2, tostring(rel))
eq("  its first tab left at its corner", Rel(legacyTabs[1]), LegacySystemFrame)
eq("  nothing docked by the visit", #calls, 0)
Up(legTab)
eq("a click docks beside the Legacy window", dockHost, LegacySystemFrame)
eq("  declaring the Legacy tab's floor", lastOpts.minPanelW, 460)
eq("  on Legacy Challenges", asked[1], "legacy")
eq("  keeping the game UI up", askedOpts and askedOpts.keepGameUI, true)
eq("  as the drawer's open", askedOpts and askedOpts.args and askedOpts.args[1], "drawer")
check("  lit", Lit(legTab))
eq("  remembered for the Legacy window", Mem("legacy"), true)
p, rel, rp, x, y = legacyTabs[1]:GetPoint(1)
check("  its first tab on the drawer's edge", rel == win and rp == "TOPRIGHT" and y == -60, tostring(rel))
eq("  moved alone: one point", legacyTabs[1]:GetNumPoints(), 1)
eq("  the others still hang from it", Rel(legacyTabs[3]), legacyTabs[2])
eq("  ours under the last", Rel(legTab), legacyTabs[3])
LegacySystemFrame:Hide()
eq("its window closing undocks it", calls[2], "undock")
eq("  its first tab home", Rel(legacyTabs[1]), LegacySystemFrame)
eq("  still remembered out", Mem("legacy"), true)
Reset()
AltStableConfig.plugins = { legacy = false }
LegacySystemFrame:Show()
check("the Legacy module off: no tab", not legTab:IsShown())
eq("  and no drawer, though remembered", #calls, 0)
AltStableConfig.plugins = nil
D.Apply("legacy")
check("  back on with the window open: the tab", legTab:IsShown())
eq("  and the drawer left out", dockHost, LegacySystemFrame)
LegacySystemFrame:Hide()
D.Remember("legacy", false)

-- Three up, one going: two still up, nothing out.
BankFrame:Show()
check("(the bank's drawer out)", dockHost == BankFrame)
CharacterFrame:Show()
LegacySystemFrame:Show()
CharacterFrame:Hide()
WoW.flushTimers()
eq("three up, one going: two left, nothing out", docked, nil)
LegacySystemFrame:Hide()
WoW.flushTimers()
eq("  then one more: the bank alone, out again", dockHost, BankFrame)
BankFrame:Hide()

------------------------------------------------------------
-- Options: each window's box, and the bank's module
------------------------------------------------------------
check("never chosen: on", D.Allowed("character") and D.Allowed("profession") and D.Allowed("bank"))
CharacterFrame:Show()
check("left out, the character window's drawer comes out with it", dockHost == CharacterFrame and closing == false)
Reset()
AltStableConfig.drawerCharacter = false
D.Apply("character")
check("its box off: the tab gone", not charTab:IsShown())
eq("  the drawer undocked at once", calls[1], "undock")
eq("  only that", #calls, 1)
eq("  the memory kept", Mem("character"), true)
check("  the other windows' tabs untouched", bankTab:IsShown() and profTab:IsShown())
CharacterFrame:Hide(); CharacterFrame:Show()
check("  a visit while off: no tab", not charTab:IsShown())
eq("  and no drawer, though remembered", #calls, 1)
AltStableConfig.drawerCharacter = nil
D.Apply("character")
check("  on again with the window open: the tab", charTab:IsShown())
eq("  and the drawer left out", dockHost, CharacterFrame)
check("  lit", Lit(charTab))
CharacterFrame:Hide()

-- The bank's needs the Warband module too.
BankFrame:Show()
check("the bank's drawer out with the bank", dockHost == BankFrame)
Reset()
AltStableConfig.plugins = { warband = false }
D.Apply("bank")
check("the Warband module off: the bank's tab gone", not bankTab:IsShown())
eq("  the drawer undocked at once", calls[1], "undock")
AltStableConfig.plugins = nil
D.Apply("bank")
check("  back on: the tab again", bankTab:IsShown())
eq("  and the drawer", dockHost, BankFrame)
BankFrame:Hide()
D.Apply()   -- every window, none of them showing: no error
check("every window applied, none showing: the tabs follow their boxes", bankTab:IsShown() and charTab:IsShown())
AltStableConfig.drawerBank = false
D.Apply()
check("  a box off while the window is shut: its tab hidden", not bankTab:IsShown())
AltStableConfig.drawerBank = nil

------------------------------------------------------------
-- A skin's layout is kept (#607, a player report): a row of tabs along the
-- character window's bottom, as a UI suite lays them out, is never moved -
-- shut, out, or with our tab off - and ours stands on its own at the right
-- edge. A side layout held by two points (the suite's clipped box) rides the
-- drawer whole, and comes home exactly.
------------------------------------------------------------
do
    local function Points(f)
        local out = {}
        for i = 1, f:GetNumPoints() do out[i] = { f:GetPoint(i) } end
        return out
    end
    local function Same(a, b)
        if #a ~= #b then return false end
        for i = 1, #a do
            for j = 1, 5 do if a[i][j] ~= b[i][j] then return false end end
        end
        return true
    end
    D.Remember("character", false)
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", CharacterFrame, "BOTTOMLEFT", 12, 0)
    box:SetPoint("TOPRIGHT", CharacterFrame, "BOTTOMRIGHT", -12, 0)
    local row = Points(box)
    AltStableConfig.drawerCharacter = false
    Reset()
    CharacterFrame:Show()
    check("our tab off: a skin's bottom row left alone", Same(Points(box), row))
    CharacterFrame:UpdateTabLayout()
    check("  after Blizzard's layout too", Same(Points(box), row))
    CharacterFrame:Hide()
    AltStableConfig.drawerCharacter = nil
    CharacterFrame:Show()
    check("our tab on, the drawer shut: left alone", Same(Points(box), row))
    p, rel, rp, x, y = charTab:GetPoint(1)
    check("  ours on its own at the window's right edge",
          rel == CharacterFrame and rp == "TOPRIGHT" and y == D.CHARACTER_TOP, tostring(rel))
    Up(charTab)
    eq("a click docks it", dockHost, CharacterFrame)
    check("  the bottom row stays with the window", Same(Points(box), row))
    eq("  ours on the drawer's edge", Rel(charTab), win)
    Up(charTab); Undocked()
    check("  in again: still left alone", Same(Points(box), row))
    CharacterFrame:Hide()

    -- A row right-aligned below the window: TOPLEFT on its BOTTOMRIGHT, a
    -- LEFT on a RIGHT, but under the corner, not beside the edge (Codex on #608).
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", CharacterFrame, "BOTTOMRIGHT", -300, -4)
    local rightRow = Points(box)
    CharacterFrame:Show()
    check("a skin's row right-aligned below the window: left alone while shut", Same(Points(box), rightRow))
    eq("  ours on its own at the right edge", Rel(charTab), CharacterFrame)
    Up(charTab)
    eq("  (docked)", dockHost, CharacterFrame)
    check("  out: the row stays with the window", Same(Points(box), rightRow))
    eq("  ours on the drawer's edge", Rel(charTab), win)
    Up(charTab); Undocked()
    CharacterFrame:Hide()

    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", CharacterFrame, "TOPRIGHT")
    box:SetPoint("BOTTOMLEFT", CharacterFrame, "BOTTOMRIGHT", 0, -32)
    local side = Points(box)
    CharacterFrame:Show()
    check("a skin's side box on two points: left alone while shut", Same(Points(box), side))
    eq("  ours under its last tab", Rel(charTab), box.Tabs[6])
    Up(charTab)
    local p1, p2 = { box:GetPoint(1) }, { box:GetPoint(2) }
    check("  out: both points ride the drawer, offsets kept", box:GetNumPoints() == 2
          and p1[1] == "TOPLEFT" and p1[2] == win and p1[3] == "TOPRIGHT"
          and p2[1] == "BOTTOMLEFT" and p2[2] == win and p2[3] == "BOTTOMRIGHT" and p2[5] == -32)
    CharacterFrame:UpdateTabLayout()
    eq("  a layout while out: still on the drawer", Rel(box), win)
    Up(charTab); Undocked()
    check("  in: home exactly", Same(Points(box), side))
    CharacterFrame:Hide()

    -- Centred on the right edge (LEFT on RIGHT): beside it too.
    box:ClearAllPoints()
    box:SetPoint("LEFT", CharacterFrame, "RIGHT", 0, 40)
    CharacterFrame:Show()
    Up(charTab)
    p, rel, rp, x, y = box:GetPoint(1)
    check("a box centred on the right edge rides the drawer", rel == win and p == "LEFT" and rp == "RIGHT" and y == 40, tostring(rel))
    Up(charTab); Undocked()
    eq("  and comes home", Rel(box), CharacterFrame)
    CharacterFrame:Hide()
    D.Remember("character", false)

    -- Blizzard's own layout, never docked, our tab off: never re-anchored.
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", CharacterFrame, "TOPRIGHT", 0, -30)
    local cleared = 0
    local realClear = box.ClearAllPoints
    box.ClearAllPoints = function(self) cleared = cleared + 1; return realClear(self) end
    AltStableConfig.drawerCharacter = false
    CharacterFrame:Show()
    CharacterFrame:UpdateTabLayout()
    D.Apply("character")
    eq("our tab off: Blizzard's box never re-anchored", cleared, 0)
    AltStableConfig.drawerCharacter = nil
    D.Apply("character")
    eq("  on, the drawer shut: nor then", cleared, 0)
    box.ClearAllPoints = realClear
    CharacterFrame:Hide()

    -- The bank's page tabs laid along its bottom by a skin: left there, ours
    -- on its own at the right edge.
    D.Remember("bank", false)
    BankFrame:Show()
    BankFrame:RefreshPageTabs(2)
    pages[1]:ClearAllPoints()
    pages[1]:SetPoint("TOPLEFT", BankFrame, "BOTTOMLEFT", 12, 0)
    local bankRow = Points(pages[1])
    D.Place("bank")
    check("a skin's bank page tabs along the bottom: left alone", Same(Points(pages[1]), bankRow))
    p, rel, rp, x, y = bankTab:GetPoint(1)
    check("  ours on its own at the bank's right edge",
          rel == BankFrame and rp == "TOPRIGHT" and y == D.BANK_TOP, tostring(rel))
    BankFrame:Hide()
end

------------------------------------------------------------
-- A skin that draws the character window wider than its frame (#689, a player
-- report): the frame stays at Blizzard's width, a wider panel in it is the
-- window the player sees, and the tabs hang from that panel. Ours, and the
-- drawer, go by the panel's edge.
------------------------------------------------------------
do
    local function Is(f, pt, rel, rp, x, y)
        local a, b, c, dx, dy = f:GetPoint(1)
        return f:GetNumPoints() == 1 and a == pt and b == rel and c == rp and dx == x and dy == y
    end
    CharacterFrame._GetRight = 631
    local panel = CreateFrame("Frame", nil, CharacterFrame)
    panel._GetRight = 910
    D.Remember("character", false)

    -- The tabs along the panel's bottom.
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 50, 2)
    Reset()
    CharacterFrame:Show()
    check("a wider panel, tabs along its bottom: ours at the panel's right edge",
          Is(charTab, "TOPLEFT", panel, "TOPRIGHT", 0, D.CHARACTER_TOP), tostring(Rel(charTab)))
    check("  the row left alone", Is(box, "TOPLEFT", panel, "BOTTOMLEFT", 50, 2))
    Up(charTab)
    eq("  a click docks on the window", dockHost, CharacterFrame)
    eq("  the drawer out of the panel's edge", lastOpts.edge, panel)
    eq("  ours on the drawer's edge", Rel(charTab), win)
    check("  the row stays with the window", Is(box, "TOPLEFT", panel, "BOTTOMLEFT", 50, 2))
    Up(charTab); Undocked()
    eq("  in: ours back at the panel's edge", Rel(charTab), panel)
    check("  the row still left alone", Is(box, "TOPLEFT", panel, "BOTTOMLEFT", 50, 2))
    CharacterFrame:Hide()

    -- The tabs down the panel's side: they ride the drawer, and come home to
    -- the panel, not to the frame's edge inside it.
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", panel, "TOPRIGHT", 2, -30)
    CharacterFrame:Show()
    eq("tabs down the panel's side: ours under the last", Rel(charTab), box.Tabs[6])
    check("  shut: never moved", Is(box, "TOPLEFT", panel, "TOPRIGHT", 2, -30))
    Up(charTab)
    eq("  the drawer out of the panel's edge", lastOpts.edge, panel)
    check("  out: they ride it, offsets kept", Is(box, "TOPLEFT", win, "TOPRIGHT", 2, -30), tostring(Rel(box)))
    CharacterFrame:UpdateTabLayout()
    check("  a layout while out: still on it", Is(box, "TOPLEFT", win, "TOPRIGHT", 2, -30))
    eq("  the edge asked while they ride: the panel's", D.Edge("character"), panel)
    Up(charTab); Undocked()
    check("  in: home exactly", Is(box, "TOPLEFT", panel, "TOPRIGHT", 2, -30), tostring(Rel(box)))
    CharacterFrame:Hide()

    -- The skin changed with the window open (Codex on #737): Blizzard's layout
    -- never runs, only the box's anchors move. As Chonky does it: cleared, then
    -- one SetPoint.
    local function Bottom() box:ClearAllPoints(); box:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 50, 2) end
    local function Side() box:ClearAllPoints(); box:SetPoint("TOPLEFT", panel, "TOPRIGHT", 2, -30) end
    CharacterFrame:Show()
    Bottom()
    check("side to bottom, the drawer shut: ours off the row, at the panel's edge",
          Is(charTab, "TOPLEFT", panel, "TOPRIGHT", 0, D.CHARACTER_TOP), tostring(Rel(charTab)))
    check("  the row where the skin put it", Is(box, "TOPLEFT", panel, "BOTTOMLEFT", 50, 2))
    Side()
    eq("  and back: ours under the last side tab", Rel(charTab), box.Tabs[6])
    check("  the side tabs where the skin put them", Is(box, "TOPLEFT", panel, "TOPRIGHT", 2, -30))
    Reset()
    Up(charTab)
    eq("our own move of the side tabs isn't taken for the skin's: docked, not refitted", table.concat(calls, ","), "dock")
    Reset()
    Bottom()
    check("side to bottom, the drawer out: ours on the drawer's edge",
          Is(charTab, "TOPLEFT", win, "TOPRIGHT", 0, D.CHARACTER_TOP), tostring(Rel(charTab)))
    check("  the row where the skin put it", Is(box, "TOPLEFT", panel, "BOTTOMLEFT", 50, 2))
    eq("  the drawer refitted, once", table.concat(calls, ","), "recheck")
    eq("  to the panel's edge", recheckEdge, panel)
    Side()
    check("bottom to side, the drawer out: the side tabs on the drawer, not under it",
          Is(box, "TOPLEFT", win, "TOPRIGHT", 2, -30), tostring(Rel(box)))
    eq("  ours under the last", Rel(charTab), box.Tabs[6])

    -- The panel resized alone, the window's own size held (its padding).
    Reset(); recheckEdge = nil
    panel:GetScript("OnSizeChanged")(panel, 1000, 700)
    eq("the panel resized under the drawer: refitted, once", table.concat(calls, ","), "recheck")
    eq("  to its edge", recheckEdge, panel)
    Up(charTab); Undocked()
    check("  in: home exactly", Is(box, "TOPLEFT", panel, "TOPRIGHT", 2, -30), tostring(Rel(box)))
    Reset()
    panel:GetScript("OnSizeChanged")(panel, 900, 700)
    eq("  resized with the drawer in: nothing to fit", #calls, 0)
    -- The tabs back on the window itself: that panel isn't the edge any more.
    box:ClearAllPoints(); box:SetPoint("TOPLEFT", CharacterFrame, "TOPRIGHT", 0, -30)
    Up(charTab)
    Reset()
    panel:GetScript("OnSizeChanged")(panel, 800, 700)
    eq("  a panel no longer the edge: not heard", #calls, 0)
    Up(charTab); Undocked()
    CharacterFrame:Hide()
    Side()

    -- In the panel's own scale; no wider than the window is still its edge.
    panel._GetRight = 700
    panel:SetScale(0.8)   -- 560 on the screen: short of the window's edge
    eq("a panel that ends short of the window's edge, at its scale: the window's", D.Edge("character"), CharacterFrame)
    panel._GetRight = 631 / 0.8
    eq("  one that ends on it: the panel's", D.Edge("character"), panel)
    panel:SetScale(1)

    -- Not the window's: a frame outside it, however far right; the tabs on
    -- the window itself; a panel not laid out yet.
    local outside = CreateFrame("Frame", nil, UIParent)
    outside._GetRight = 1200
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", outside, "BOTTOMLEFT", 0, 0)
    eq("tabs hung from a frame outside the window: the window's edge", D.Edge("character"), CharacterFrame)
    local deep = CreateFrame("Frame", nil, panel)
    deep._GetRight = 910
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", deep, "BOTTOMLEFT", 0, 0)
    eq("  a panel deeper in the window counts", D.Edge("character"), deep)
    deep.GetRight = function() return nil end
    eq("  not laid out yet: the window's", D.Edge("character"), CharacterFrame)
    eq("a window with no such box: its own edge", D.Edge("bank"), BankFrame)

    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", CharacterFrame, "TOPRIGHT", 0, -30)
    eq("Blizzard's own layout: the window's edge", D.Edge("character"), CharacterFrame)
    CharacterFrame._GetRight = nil
    D.Remember("character", false)
end

------------------------------------------------------------
-- A skin that hangs the side tabs another way (#786, a player report): ours
-- never stands on one of them.
------------------------------------------------------------
do
    local function Is(f, pt, rel, rp, x, y)
        local a, b, c, dx, dy = f:GetPoint(1)
        return f:GetNumPoints() == 1 and a == pt and b == rel and c == rp and dx == x and dy == y
    end
    local function At(f, l, r, b) f._GetLeft, f._GetRight, f._GetBottom = l, r, b end
    local function Clear(f) At(f, nil, nil, nil) end
    for _, k in ipairs(D.order) do D.Remember(k, false) end

    -- Hung from the window's backdrop, a panel in it: they ride the drawer.
    local function Backdrop(host, first, key, tab, top)
        host._GetRight = 600
        local bg = CreateFrame("Frame", nil, host)
        bg._GetRight = 601
        local home = { first:GetPoint(1) }
        first:ClearAllPoints(); first:SetPoint("TOPLEFT", bg, "TOPRIGHT", 3, -1)
        host:Show()
        check(key .. ": tabs hung from a backdrop: ours under them, not at its own height",
              select(3, tab:GetPoint(1)) == "BOTTOMLEFT" and Rel(tab) ~= host and Rel(tab) ~= bg, tostring(Rel(tab)))
        check("  shut: never moved", Is(first, "TOPLEFT", bg, "TOPRIGHT", 3, -1))
        Up(tab)
        eq("  the drawer out of the backdrop's edge", lastOpts.edge, bg)
        check("  out: they ride it", Is(first, "TOPLEFT", win, "TOPRIGHT", 3, -1), tostring(Rel(first)))
        Up(tab); Undocked()
        check("  in: home exactly", Is(first, "TOPLEFT", bg, "TOPRIGHT", 3, -1), tostring(Rel(first)))
        host:Hide()
        D.Remember(key, false)
        first:ClearAllPoints(); first:SetPoint(unpack(home, 1, 5))
        host._GetRight = nil
    end
    BankFrame:RefreshPageTabs(2)
    Backdrop(BankFrame, pages[1], "bank", bankTab)
    Backdrop(ProfessionsFrame, overview, "profession", profTab)
    Backdrop(LegacySystemFrame, legacyTabs[1], "legacy", legTab)

    -- The backdrop put on with the drawer already out (Codex on #787): the
    -- bank's tabs are laid out by Blizzard, then by the skin after us.
    do
        BankFrame._GetRight = 600
        local bg = CreateFrame("Frame", nil, BankFrame)
        bg._GetRight = 640
        local function SkinnedRefresh(rel)
            BankFrame:RefreshPageTabs(2)
            pages[1]:ClearAllPoints(); pages[1]:SetPoint("TOPLEFT", rel, "TOPRIGHT", 3, -1)
        end
        BankFrame:RefreshPageTabs(2)
        BankFrame:Show()
        WoW.flushTimers()
        Up(bankTab)
        eq("the drawer out of the bank's own edge", lastOpts.edge, BankFrame)
        Reset(); recheckEdge = nil
        SkinnedRefresh(bg)
        WoW.flushTimers()
        eq("a backdrop put on under it: the drawer refitted, once", table.concat(calls, ","), "recheck")
        eq("  to the backdrop's edge", recheckEdge, bg)
        check("  the tabs on the drawer", Is(pages[1], "TOPLEFT", win, "TOPRIGHT", 3, -1), tostring(Rel(pages[1])))
        Reset()
        SkinnedRefresh(bg)
        WoW.flushTimers()
        eq("  the next refresh, the same edge: not refitted", #calls, 0)
        Reset(); recheckEdge = nil
        BankFrame:RefreshPageTabs(2)
        WoW.flushTimers()
        eq("  the backdrop gone: refitted to the window", recheckEdge, BankFrame)
        -- Put on as the drawer slides in, which the player turns round before
        -- the frame is over: still hung from the old edge, so still refitted.
        Up(bankTab)
        Reset(); recheckEdge = nil
        SkinnedRefresh(bg)
        Up(bankTab)
        check("  turned round mid-slide: out again", docked ~= nil and closing == false)
        WoW.flushTimers()
        eq("  and refitted to the backdrop's edge", recheckEdge, bg)
        Up(bankTab); Undocked()
        Reset()
        SkinnedRefresh(bg)
        WoW.flushTimers()
        eq("  the drawer in: nothing to fit", #calls, 0)
        BankFrame:RefreshPageTabs(2)
        WoW.flushTimers()
        Up(bankTab)
        Reset()
        BankFrame:RefreshPageTabs(2)
        WoW.flushTimers()
        eq("  out again at the window's own edge: a refresh refits nothing", #calls, 0)
        Up(bankTab); Undocked()
        BankFrame:Hide()
        BankFrame:RefreshPageTabs(2)
        WoW.flushTimers()
        BankFrame._GetRight = nil
        D.Remember("bank", false)
    end

    -- Hung from something that tells nothing: by where they stand.
    local far = CreateFrame("Frame", nil, UIParent)
    LegacySystemFrame._GetRight = 600
    legacyTabs[1]:ClearAllPoints(); legacyTabs[1]:SetPoint("CENTER", far, "CENTER", 0, 0)
    At(legacyTabs[1], 603, 633, 500)
    At(legacyTabs[2], 603, 633, 434)
    At(legacyTabs[3], 603, 633, 467)   -- not in their order
    LegacySystemFrame:Show()
    check("tabs hung from elsewhere, beside the edge: ours under the lowest",
          Is(legTab, "TOPLEFT", legacyTabs[2], "BOTTOMLEFT", 0, -2), tostring(Rel(legTab)))
    legacyTabs[2]:SetAlpha(0)
    D.Place("legacy")
    eq("  one a skin keeps unseen doesn't count", Rel(legTab), legacyTabs[3])
    legacyTabs[2]:SetAlpha(1)
    legacyTabs[2]:Hide()
    D.Place("legacy")
    eq("  nor one hidden", Rel(legTab), legacyTabs[3])
    legacyTabs[2]:Show()
    legacyTabs[2]:SetScale(2)   -- 1206 on the screen: well clear of the window
    legacyTabs[2]._GetBottom = 100   -- and the lowest
    D.Place("legacy")
    eq("  nor one far off, at its own scale", Rel(legTab), legacyTabs[3])
    legacyTabs[2]:SetScale(1)
    for i, t in ipairs(legacyTabs) do At(t, 100 + 40 * i, 130 + 40 * i, 80) end
    D.Place("legacy")
    check("  a row inside the window's width: ours at its own height",
          Is(legTab, "TOPLEFT", LegacySystemFrame, "TOPRIGHT", 0, D.LEGACY_TOP), tostring(Rel(legTab)))
    for _, t in ipairs(legacyTabs) do At(t, 603, 633, 467) end
    Up(legTab)
    check("  the drawer out: ours on its edge, not under tabs it covers",
          Is(legTab, "TOPLEFT", win, "TOPRIGHT", 0, D.LEGACY_TOP), tostring(Rel(legTab)))
    Up(legTab); Undocked()

    -- The skin lays them out after us: seen a frame later.
    for _, t in ipairs(legacyTabs) do Clear(t) end
    LegacySystemFrame:Hide()
    WoW.flushTimers()
    LegacySystemFrame:Show()
    eq("before the skin's layout: at its own height", Rel(legTab), LegacySystemFrame)
    At(legacyTabs[1], 603, 633, 500)
    WoW.flushTimers()
    eq("  a frame later: under its tab", Rel(legTab), legacyTabs[1])
    Clear(legacyTabs[1])
    LegacySystemFrame:Hide()
    LegacySystemFrame._GetRight = nil
    legacyTabs[1]:ClearAllPoints(); legacyTabs[1]:SetPoint("TOPLEFT", LegacySystemFrame, "TOPRIGHT", 0, -60)
    D.Remember("legacy", false)

    -- The character window's tabs taken out of their box, hung from the window
    -- by a hook that runs after ours: with the drawer out, on the drawer.
    local tabs = box.Tabs
    local function Skin()
        CharacterFrame:UpdateTabLayout()
        tabs[1]:ClearAllPoints(); tabs[1]:SetPoint("TOPLEFT", CharacterFrame, "TOPRIGHT", 3, -1)
    end
    CharacterFrame:Show()
    Skin()
    WoW.flushTimers()
    check("the character window's tabs hung from it: left alone while shut", Is(tabs[1], "TOPLEFT", CharacterFrame, "TOPRIGHT", 3, -1))
    eq("  ours under the last", Rel(charTab), tabs[6])
    Up(charTab)
    check("  out: they ride the drawer", Is(tabs[1], "TOPLEFT", win, "TOPRIGHT", 3, -1), tostring(Rel(tabs[1])))
    Skin()
    WoW.flushTimers()
    check("  laid out again after us: back on it a frame later", Is(tabs[1], "TOPLEFT", win, "TOPRIGHT", 3, -1), tostring(Rel(tabs[1])))
    Up(charTab); Undocked()
    check("  in: home exactly", Is(tabs[1], "TOPLEFT", CharacterFrame, "TOPRIGHT", 3, -1), tostring(Rel(tabs[1])))
    CharacterFrame:Hide()
    CharacterFrame:UpdateTabLayout()
    WoW.flushTimers()
    D.Remember("character", false)
end

------------------------------------------------------------
-- Loaded already at login: the profession window's tab then
------------------------------------------------------------
do
    local spec = D.hosts.profession
    local held = spec.tab
    spec.tab = nil
    WoW.loaded["Blizzard_Professions"] = true
    AltStableConfig.drawerProfession = false
    Fire("PLAYER_LOGIN")
    check("Blizzard_Professions loaded before login: its tab at login", spec.tab ~= nil and spec.tab ~= held)
    check("  its box off, the window shut: built hidden", not spec.tab:IsShown())
    AltStableConfig.drawerProfession = nil
    WoW.loaded["Blizzard_Professions"] = nil

    spec = D.hosts.legacy
    held = spec.tab
    spec.tab = nil
    WoW.loaded["Blizzard_LegacySystem"] = true
    Fire("PLAYER_LOGIN")
    check("Blizzard_LegacySystem loaded before login: its tab at login", spec.tab ~= nil and spec.tab ~= held)
    WoW.loaded["Blizzard_LegacySystem"] = nil
end

WoW.finish("test_drawers", passed, failed)
