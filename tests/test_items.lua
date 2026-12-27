------------------------------------------------------------
-- test_items.lua: one hover, link and menu for every item (#584)
--
-- ItemActions.lua on its own: which string an item is drawn and linked from,
-- the clicks, the hover, and the popup. The search drives the same code the
-- way a player does (tests/test_search.lua: the sends, the echoes, the
-- whisper box, the copy line); this file has what the search can't reach: an
-- item known by a link or an item string, a live slot, a view with no window.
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
WoW.flushTimers()

local I = AltStable.Items
check("the module is loaded", I ~= nil)
if not I then
    print(("test_items: %d passed, %d failed"):format(passed, failed))
    os.exit(1)
end
local function Pop() return I._test.Popup() end
local function PopUp() return Pop() ~= nil and Pop():IsShown() end

local SUFFIX = "item:14091::::::::::::1:12721"
WoW.items = {
    [14091] = { name = "Beaded Robe", quality = 2, icon = 1 },
    [2589]  = { name = "Linen Cloth", quality = 1, icon = 2 },
}
WoW.itemStrings = { [SUFFIX] = { name = "Beaded Robe of the Monkey", quality = 2 } }
local uiHidden = AltStable.IsGameUIHidden
AltStable.IsGameUIHidden = function() return false end

------------------------------------------------------------
-- Which string: a link, then the item string, then item:<id>
------------------------------------------------------------
do
    local link = "|cff1eff00|Hitem:14091::::::::42:1487:::1:12721|h[Beaded Robe of the Monkey]|h|r"
    eq("a link wins", I.Hyperlink({ link = link, itemString = SUFFIX, id = 14091 }), link)
    eq("then the item string, suffix and all", I.Hyperlink({ link = "", itemString = SUFFIX, id = 14091 }), SUFFIX)
    eq("then item:<id>", I.Hyperlink({ id = 14091 }), "item:14091")
    eq("nothing to go by: nil", I.Hyperlink({}), nil)
    eq("the id from an item string", I.IdOf({ itemString = SUFFIX }), 14091)
    eq("the id from a link", I.IdOf({ link = link }), 14091)
    eq("a zero id is no id", I.IdOf({ id = 0, itemString = SUFFIX }), 14091)
    eq("the name of the suffix, not the base item", I.NameOf({ itemString = SUFFIX, id = 14091 }),
       "Beaded Robe of the Monkey")
    eq("a name the view gives wins", I.NameOf({ id = 14091, name = "Given" }), "Given")
    eq("an unknown item: its number", I.NameOf({ id = 777 }), "item 777")
    eq("a stored link is the chat link as it is", I.LinkOf({ link = link }), link)
    eq("an item string: the client's link for it", I.LinkOf({ itemString = SUFFIX }),
       "|H" .. SUFFIX .. "|h[Beaded Robe of the Monkey]|h")
end

------------------------------------------------------------
-- The clicks
------------------------------------------------------------
do
    local owner = WoW.makeFrame("Button")
    local realShowMenu, menu = AltStable.ShowMenu, nil
    AltStable.ShowMenu = function(list, onPick) menu = { list = list, pick = onPick }; return true end
    WoW.keys, WoW.dressedUp, WoW.chatBox, WoW.chatActive = {}, {}, nil, nil

    local spec = { itemString = SUFFIX, id = 14091 }
    eq("a plain click is the view's", I.Click(owner, "LeftButton", spec), false)
    check("  nothing done with it", menu == nil and WoW.chatBox == nil and #WoW.dressedUp == 0)

    GameTooltip:SetOwner(owner)
    eq("the right button: taken", I.Click(owner, "RightButton", spec), true)
    check("  the menu, titled with the suffix", menu and menu.list[1].text == "Beaded Robe of the Monkey")
    check("  the hover gives way to it", not GameTooltip:IsOwned(owner))
    eq("  the spec remembers where it was", spec.owner, owner)

    local shown
    menu = nil
    I.Click(owner, "RightButton", spec, { show = function(list) shown = list; return true end })
    check("a view's own menu shower is used when given", shown ~= nil and menu == nil)

    WoW.keys.shift = true
    eq("Shift: taken", I.Click(owner, "LeftButton", spec), true)
    eq("  the link in chat, with its suffix", WoW.chatBox and WoW.chatBox.inserted[1],
       "|H" .. SUFFIX .. "|h[Beaded Robe of the Monkey]|h")
    WoW.keys.shift = nil

    WoW.keys.ctrl = true
    eq("Ctrl: taken", I.Click(owner, "LeftButton", spec), true)
    eq("  the dressing room, with its suffix", WoW.dressedUp[1], "|H" .. SUFFIX .. "|h[Beaded Robe of the Monkey]|h")
    WoW.keys.ctrl = nil

    -- The dressing room hangs on UIParent: with the game UI hidden it would
    -- open unseen (Codex review of #585).
    AltStable.IsGameUIHidden = function() return true end
    WoW.keys.ctrl, WoW.dressedUp = true, {}
    eq("Ctrl with the game UI hidden: taken", I.Click(owner, "LeftButton", spec), true)
    check("  no dressing room opened unseen", #WoW.dressedUp == 0)
    eq("  said why", I.PopupText(), "The dressing room is hidden in presentation mode.")
    WoW.keys.ctrl = nil
    I.Close()
    AltStable.IsGameUIHidden = function() return false end

    -- A live slot: the item worn now, read at the click and kept for the
    -- menu's pick (Codex review of #586): the stored link waits for the
    -- equipment debounce, the hover shows the new piece already.
    local OLD, NEW = "|Hitem:2589|h[Linen Cloth]|h", "|Hitem:14091|h[Beaded Robe]|h"
    local realEquipped = WoW.equipped
    WoW.equipped = { [5] = NEW }
    local worn = { unit = "player", slot = 5, link = OLD, name = "Linen Cloth" }
    WoW.keys.shift, WoW.chatBox, WoW.chatActive = true, nil, nil
    I.Click(owner, "LeftButton", worn)
    eq("Shift on a live slot: the piece worn now", WoW.chatBox and WoW.chatBox.inserted[1], NEW)
    WoW.keys.shift = nil
    menu = nil
    I.Click(owner, "RightButton", worn)
    eq("  the menu: titled with it", menu and menu.list[1].text, "Beaded Robe")
    WoW.equipped[5] = OLD
    menu.pick("copy")
    eq("  a later pick: still that piece, swapped since", Pop().box:GetText(), I.ScriptLine(NEW))
    I.Close()
    WoW.equipped[5] = nil
    WoW.keys.shift, WoW.chatBox, WoW.chatActive = true, nil, nil
    I.Click(owner, "LeftButton", worn)
    eq("  an empty slot: the stored piece, as the hover", WoW.chatBox and WoW.chatBox.inserted[1], OLD)
    WoW.keys.shift = nil
    WoW.equipped = realEquipped

    -- The window: the item's top frame, so closing it takes the popup.
    local win = WoW.makeFrame()
    local inner = WoW.makeFrame("Frame", win)
    local cell = WoW.makeFrame("Button", inner)
    local s = { link = OLD }
    AltStable.IsGameUIHidden = function() return true end
    WoW.keys.shift = true
    I.Click(cell, "LeftButton", s)
    WoW.keys.shift = nil
    AltStable.IsGameUIHidden = function() return false end
    eq("a click learns the item's window: its top frame", s.window, win)
    I.Release(win)
    check("  whose closing takes the popup", not PopUp())
    WoW.equipped = { [5] = NEW }
    AltStable.IsGameUIHidden = function() return true end
    WoW.keys.shift = true
    I.Click(cell, "LeftButton", { unit = "player", slot = 5, link = OLD })
    WoW.keys.shift = nil
    AltStable.IsGameUIHidden = function() return false end
    check("  (a live slot's copy line)", PopUp() and Pop().box:GetText() == I.ScriptLine(NEW))
    I.Release(win)
    check("  a live slot's popup goes with the window too", not PopUp())
    WoW.equipped = realEquipped

    eq("no item: nothing taken", I.Click(owner, "RightButton", nil), false)
    AltStable.ShowMenu = realShowMenu
end

------------------------------------------------------------
-- The hover
------------------------------------------------------------
do
    local owner = WoW.makeFrame("Button")
    local realSet, realInv = GameTooltip.SetHyperlink, GameTooltip.SetInventoryItem
    local drawn, inv
    -- As the client draws a cached item: its name line. An unknown one draws nothing.
    GameTooltip.SetHyperlink = function(self, s)
        drawn = s
        local name = AltStable.API.GetItemInfo(s)
        if name then GameTooltip:AddLine(name) end
    end
    GameTooltip.SetInventoryItem = function(self, unit, slot)
        inv = unit .. ":" .. slot
        if WoW.equipped then GameTooltip:AddLine("Worn thing") end
    end

    WoW.tooltipLines = { "left over from another hover" }
    eq("the item drew: said", I.Tooltip(owner, { itemString = SUFFIX, id = 14091 }), true)
    eq("  from the item string", drawn, SUFFIX)
    eq("  its lines only", table.concat(WoW.tooltipLines, " / "), "Beaded Robe of the Monkey")
    check("  owned by the item", GameTooltip:IsOwned(owner))

    WoW.equipped = true
    I.Tooltip(owner, { unit = "player", slot = 5, link = "|Hitem:2589|h[Linen Cloth]|h" })
    eq("a live slot: the slot", inv, "player:5")
    eq("  only", table.concat(WoW.tooltipLines, " / "), "Worn thing")
    WoW.equipped = nil
    drawn = nil
    I.Tooltip(owner, { unit = "player", slot = 5, link = "|Hitem:2589|h[Linen Cloth]|h" })
    eq("an empty live slot: the stored link", drawn, "|Hitem:2589|h[Linen Cloth]|h")

    eq("an item the client doesn't know: nothing drew", I.Tooltip(owner, { id = 777 }), false)

    GameTooltip.SetHyperlink = function() error("a finicky string") end
    eq("a string the tooltip refuses: nothing drew, no error", I.Tooltip(owner, { id = 14091 }), false)
    GameTooltip.SetHyperlink = realSet
    GameTooltip.SetHyperlink = function(self, s)
        local name = AltStable.API.GetItemInfo(s)
        if name then GameTooltip:AddLine(name) end
    end

    I.ShowTooltip(owner, { id = 2589 })
    eq("the whole hover: the item, then the hint",
       table.concat(WoW.tooltipLines, " / "), "Linen Cloth / " .. I.HINT)
    check("  shown", GameTooltip:IsShown())
    I.ShowTooltip(owner, { id = 777 }, nil, { { "Some ring", 1, 1, 1 }, { "Ring - ilvl 40" } })
    eq("nothing drew: the view's own lines, then the hint",
       table.concat(WoW.tooltipLines, " / "), "Some ring / Ring - ilvl 40 / " .. I.HINT)
    I.ShowTooltip(owner, { id = 777 })
    eq("nothing drew and no lines given: its name, then the hint",
       table.concat(WoW.tooltipLines, " / "), "item 777 / " .. I.HINT)
    eq("no item at all: nothing", I.ShowTooltip(owner, nil), false)

    -- The client rebuilds a tooltip from its item data (TOOLTIP_DATA_UPDATE),
    -- clearing the lines added after the setter; the post-call puts the hint
    -- back (Codex review of #586).
    local function Build(tt, name)
        tt:ClearLines()
        tt:AddLine(name)
        for _, fn in ipairs(WoW.tooltipPostCalls[Enum.TooltipDataType.Item] or {}) do fn(tt, { id = 2589 }) end
    end
    GameTooltip.SetHyperlink = function(self, s)
        local name = AltStable.API.GetItemInfo(s)
        if name then Build(self, name) end
    end
    I.ShowTooltip(owner, { id = 2589 })
    eq("the hint by the post-call: once", table.concat(WoW.tooltipLines, " / "), "Linen Cloth / " .. I.HINT)
    Build(GameTooltip, "Linen Cloth")
    eq("  rebuilt by the client: still there", table.concat(WoW.tooltipLines, " / "), "Linen Cloth / " .. I.HINT)
    -- A view's own lines under the item (the Armory's "No enchant", #534):
    -- above the hint, and kept by a rebuild too (Codex on #699).
    I.ShowTooltip(owner, { id = 2589 }, nil, nil, { { "No enchant", 1, 0.82, 0 } })
    eq("a view's extra line: under the item, above the hint",
       table.concat(WoW.tooltipLines, " / "), "Linen Cloth / No enchant / " .. I.HINT)
    Build(GameTooltip, "Linen Cloth")
    eq("  rebuilt by the client: still there, once", table.concat(WoW.tooltipLines, " / "),
       "Linen Cloth / No enchant / " .. I.HINT)
    I.ShowTooltip(owner, { id = 777 }, nil, { { "Some ring" } }, { { "No enchant" } })
    eq("  nothing drew: under the view's own lines",
       table.concat(WoW.tooltipLines, " / "), "Some ring / No enchant / " .. I.HINT)
    I.ShowTooltip(owner, { id = 2589 })
    Build(GameTooltip, "Linen Cloth")
    eq("  and the next hover without one has none", table.concat(WoW.tooltipLines, " / "),
       "Linen Cloth / " .. I.HINT)
    local other = WoW.makeFrame("Button")
    GameTooltip:SetOwner(other)
    Build(GameTooltip, "Linen Cloth")
    eq("another frame's item tooltip: no hint", table.concat(WoW.tooltipLines, " / "), "Linen Cloth")
    I.ShowTooltip(owner, { id = 2589 })
    local shop = { lines = {} }
    function shop:ClearLines() self.lines = {} end
    function shop:AddLine(t) self.lines[#self.lines + 1] = t end
    function shop:IsOwned(f) return f == owner end
    Build(shop, "Worn Robe")
    eq("a comparison tooltip: no hint", table.concat(shop.lines, " / "), "Worn Robe")
    I.Tooltip(owner, { id = 2589 })
    eq("a view drawing the item itself (Warband): no hint from here",
       table.concat(WoW.tooltipLines, " / "), "Linen Cloth")
    GameTooltip.SetHyperlink, GameTooltip.SetInventoryItem = realSet, realInv
end

------------------------------------------------------------
-- The popup: by the item, above a hidden UI, and a word goes by itself
------------------------------------------------------------
do
    local owner = WoW.makeFrame("Button")
    WoW.inGuild = true
    WoW.chatSent = {}
    I.Copy({ itemString = SUFFIX, owner = owner })
    check("the copy line opens", PopUp() and Pop().mode == "copy")
    local point, rel = Pop():GetPoint()
    eq("  under the item it is about", rel, owner)
    eq("  titled with the suffix", Pop().title:GetText(), "Beaded Robe of the Monkey")
    eq("  parented to nothing (a hidden UI can't hide it)", Pop():GetParent(), nil)
    eq("  above the sheet and the menus' level", Pop():GetFrameStrata(), "FULLSCREEN_DIALOG")
    WoW.flushTimers()
    check("  the copy line waits for the player", PopUp())
    Pop().close:GetScript("OnClick")(Pop().close)
    check("  the close button closes it", not PopUp())
    check("  and the keyboard is let go", not Pop().box:HasFocus())

    I.Say({ id = 2589 }, "A word")
    point, rel = Pop():GetPoint()
    eq("no item to hang by: high in the middle", rel, UIParent)
    check("a word alone: no box", PopUp() and not Pop().box:IsShown())

    -- A send's words: kept up while chat may still echo, gone a moment after.
    local spec = { id = 2589, owner = owner }
    I.Send(spec, "PARTY")
    eq("sending: said", I.PopupText(), "Sending Linen Cloth to party...")
    -- The word's own timer first (STATUS_HOLD < SEND_WAIT), as the clock runs.
    local pending, later = WoW.timers, {}
    WoW.timers = {}
    for _, e in ipairs(pending) do
        if e.delay <= I._test.STATUS_HOLD then e.fn() else later[#later + 1] = e end
    end
    for _, e in ipairs(later) do WoW.timers[#WoW.timers + 1] = e end
    check("  still up while chat may echo", PopUp() and I.PopupText() == "Sending Linen Cloth to party...")
    WoW.flushTimers()
    eq("no echo in time: said, not closed under it", I.PopupText(), "Chat didn't confirm sending Linen Cloth to party.")
    WoW.flushTimers()
    check("  then gone", not PopUp())

    -- A send's outcome after the player moved on to another item: the name
    -- they're typing stays (Codex review of #585).
    I.Send({ id = 2589, owner = owner }, "PARTY")
    local b = { id = 14091, owner = owner }
    I.AskName(b)
    WoW.flushTimers()
    check("a late outcome keeps the other item's name box",
          PopUp() and Pop().mode == "name" and Pop().spec == b and Pop().box:IsShown())
    eq("  the word under the box's own line", I.PopupText(),
       "Whisper Beaded Robe to: type a name, then Enter.\nChat didn't confirm sending Linen Cloth to party.")
    check("  the box keeps the keyboard", Pop().box:HasFocus())
    WoW.flushTimers()
    check("  and stays for the player", PopUp() and Pop().mode == "name")
    I.Say({ id = 2589 }, "A word")
    check("a word the player asked for about another item: its own popup", PopUp() and Pop().mode == "status")
    I.Close()

    -- Left by a key, the keyboard goes back to the view's box, when it's on screen.
    local search = WoW.makeFrame("EditBox")
    search:Show()
    I.Copy({ id = 2589, owner = owner, focus = search })
    Pop().box:GetScript("OnEscapePressed")(Pop().box)
    check("Escape: closed, the keyboard back to the view's box", not PopUp() and search:HasFocus())
    I.AskName({ id = 2589, owner = owner, focus = search })
    Pop().box:GetScript("OnEnterPressed")(Pop().box)
    check("Enter with no name: closed, the keyboard back", not PopUp() and search:HasFocus())
    I.Copy({ id = 2589, owner = owner, focus = search })
    Pop().close:GetScript("OnClick")(Pop().close)
    check("the close button: the keyboard isn't taken back", not search:HasFocus())
    search:Hide()
    I.Copy({ id = 2589, owner = owner, focus = search })
    Pop().box:GetScript("OnEscapePressed")(Pop().box)
    check("a view's box no longer shown: not given the keyboard", not search:HasFocus())

    -- Another view's popup isn't the search's to close.
    local window, other = WoW.makeFrame(), WoW.makeFrame()
    I.Copy({ id = 2589, window = window })
    I.CloseFor(other)
    check("a window closes only its own popup", PopUp())
    I.CloseFor(window)
    check("  its own, it does", not PopUp())
    I.Send({ id = 2589, window = window }, "PARTY")
    I.Release(other)
    check("  and only its own send stops", I.sending ~= nil)
    I.Release(window)
    check("  its own, it does", I.sending == nil and not PopUp())
    I.Send({ id = 2589 }, "PARTY")
    I.Release(window)
    check("a send no window started goes on", I.sending ~= nil)
    WoW.flushTimers(); WoW.flushTimers()

    -- The menu with no view's shower: the shared one.
    local realShowMenu, menu = AltStable.ShowMenu, nil
    AltStable.ShowMenu = function(list, onPick) menu = { list = list, pick = onPick }; return true end
    I.OpenMenu({ itemString = SUFFIX, owner = owner })
    check("the menu, on the shared frame", menu ~= nil and menu.list[1].text == "Beaded Robe of the Monkey")
    menu.pick("copy")
    check("  Copy the link: the copy line", PopUp() and Pop().mode == "copy")
    eq("  of the suffix", Pop().box:GetText(),
       '/script DEFAULT_CHAT_FRAME:AddMessage("\\124H' .. SUFFIX .. '\\124h[Beaded Robe of the Monkey]\\124h");')
    I.Close()
    AltStable.ShowMenu = realShowMenu
    WoW.inGuild = nil
end

AltStable.IsGameUIHidden = uiHidden
print(("test_items: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
