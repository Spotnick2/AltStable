------------------------------------------------------------
-- /fp steps as items - every item's hover, clicks, menu and popup (#584,
-- PRs #585 and #586). A look in game: the popup's place and look, the hint
-- under each view's tooltip, the menu on each view, and the camera
-- presentation's copy line. Nothing here sends a chat message: the menu's
-- sends go to other people, so the steps use Link in chat and Copy only.
------------------------------------------------------------

local _, NS = ...
local Probe = NS.Probe

local HINT = "the grey line \"Shift-click: link. Right-click: send or copy.\""

Probe:Steps("items", {
    title = "One hover, link and menu for every item (#584)",
    rev = 2,
    { text = "Open Find an item (/alts search) and type an item you have. Right-click a row: the "
          .. "item's menu. Pick \"Copy the link\". Does a small box open under the row, titled with "
          .. "the item, with the line selected and \"Selected: press Ctrl+C...\" under it?",
      ask = true, screenshot = "search copy popup" },
    { text = "Press Escape. Is the box gone, the search window still open, and can you type in "
          .. "the search box again without clicking it?", ask = true },
    { text = "Open the Warband Bank tab and hover a slot. Is " .. HINT .. " the LAST line, under "
          .. "the character counts?", ask = true, screenshot = "warband hover" },
    { text = "Right-click that slot. Does the item's menu open (Link in chat, Send to..., Whisper "
          .. "to..., Copy the link)? Pick \"Link in chat\": is the link in your chat box? (Don't "
          .. "send it.)", ask = true },
    { text = "Turn the camera presentation on if it's off (Options, World camera presentation), so "
          .. "the game UI is hidden while the sheet is open. Shift-click a Warband slot. Does the copy "
          .. "box open by the slot, visible over the hidden UI?", ask = true, screenshot = "presentation copy" },
    { text = "Still in presentation mode: right-click a slot. Is \"Link in chat\" greyed, with the "
          .. "reason when you hover it?", ask = true },
    { text = "Still in presentation mode: Ctrl-click a slot. Does a small box by it say the dressing "
          .. "room is hidden in presentation mode (and no dressing room opens)?", ask = true },
    { text = "Turn the camera presentation back off. Armory tab: hover a slot on a character's paper "
          .. "doll. Is " .. HINT .. " at the bottom? Right-click it: the item's menu?", ask = true },
    { text = "Account Summary: hover a gear cell of an ALT (not the character you're on). Does the "
          .. "tooltip show the item as worn, with its enchant and any suffix in the name, and " .. HINT
          .. " at the bottom? Right-click it: the menu?", ask = true, screenshot = "gear cell" },
    { text = "Professions tab: open a recipe that makes an item. Hover the item's name at the top of "
          .. "the pane, then right-click it. The tooltip with the hint, then the menu?", ask = true },
    { text = "Legacy tab: hover the next reward at the bottom right, then right-click it. The item's "
          .. "tooltip with the hint, then its menu? (Skip if every reward is earned.)", ask = true },
    { text = "Anything look wrong or out of place (the box's size, its text, where it opens)? "
          .. "Answer No if all was fine; Yes if not, and tell Claude what.", ask = true },
    { text = "Done. Press Finish, then /reload so the log is saved.", reload = true },
})
