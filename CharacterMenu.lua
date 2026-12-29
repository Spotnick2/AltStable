------------------------------------------------------------
-- CharacterMenu.lua — one right-click menu on a character (#69)
--
-- Four things want the right-click gesture and there is only one of it:
-- favourite (#66), hide (#21), unhide, and forget (#65). Stacking them on
-- modifiers - shift-right-click, alt-right-click - is how a UI becomes
-- unusable, so they share one menu, built once and used by BOTH the sheet row
-- and the Roster card. Two menus would drift.
--
-- Why this is a hand-rolled frame and not the client's menu API
-- -------------------------------------------------------------
-- MenuUtil is present on this client (32 functions) and is the modern route.
-- It is still not used here, on purpose:
--
--   * Present is not behaves. That assumption has been wrong repeatedly on this
--     port, and a menu is not something you can check from Lua the way you can
--     check a return value.
--   * The showcase hides the game UI outright while the sheet is open, and a
--     frame the menu API owns is parented under UIParent - no strata makes the
--     child of a hidden parent draw. The fix for that here is
--     AltStable.LiftAboveHiddenUI, which needs a handle to the frame. A menu
--     built by somebody else does not reliably hand one over.
--   * The addon already has its own dark theme. A Blizzard-styled menu popping
--     up over it would be the inconsistent choice, not the consistent one.
--
-- What that buys in exchange is the whole input lifecycle: dismissal, layering,
-- Escape, cursor scaling, and not leaking an invisible click-catcher over the
-- screen. Each of those is handled below and each is marked, because the cost
-- of this decision is exactly that list.
------------------------------------------------------------

local ENTRY_H, TITLE_H, PAD = 17, 19, 6
local MIN_W, MAX_W = 150, 280

------------------------------------------------------------
-- What is on the menu
------------------------------------------------------------

-- The client's invite (#448): C_PartyInfo.InviteUnit, declared in 71037, which
-- Blizzard's own friends list, calendar and /invite call with a bare name.
-- Names are unique region-wide, so the stored name (with its surname, when it
-- has one) is the whole target; the realm is hidden anyway.
local function InviteFunc()
    local p = rawget(_G, "C_PartyInfo")
    local f = type(p) == "table" and rawget(p, "InviteUnit")
    return type(f) == "function" and f or nil
end

-- Why this character can't be invited, or nil. Re-asked on invoke: the menu
-- can sit open while things change.
--   * the one being played;
--   * one of the other faction (only a recorded Alliance or Horde counts: an
--     unknown faction is no claim);
--   * one of THIS WoW account: SavedVariables are per account, and scannedHere
--     (true, the boolean only this client's scan writes) marks this account's
--     own alts, which can't be online while another of them is played. A
--     `scannedHere:1` merged from a peer before #281 is the number 1, not
--     true, and stays invitable (Codex review of the #448 plan).
-- Not an online check: an alt of the other account is the point of this, and
-- an offline name only gets the game's own "not found". Another ruleset is
-- unmeasured, so it is not refused here.
local function InviteBlocked(char)
    if char.guid == (UnitGUID and UnitGUID("player")) then return "You are playing this character." end
    local theirs = char.faction
    local mine = UnitFactionGroup and UnitFactionGroup("player")
    if (theirs == "Alliance" or theirs == "Horde") and (mine == "Alliance" or mine == "Horde") and theirs ~= mine then
        return "Another faction can't be invited."
    end
    if char.scannedHere == true then return "On this account: it can't be online while you play." end
    return nil
end

-- Frame-free, but NOT pure: it reads the config and who you are playing. That
-- is the point - it is the one place the four states turn into labels, so a
-- test can assert the menu a given character gets without building any UI.
function AltStable.CharacterMenuEntries(char)
    if type(char) ~= "table" or not char.guid then return {} end
    local guid = char.guid
    local out = {}

    out[#out + 1] = { id = "title", title = true,
                      text = AltStable.ClassColor(char.class) .. (char.name or "?") .. "|r" }

    if AltStable.IsCharacterFavourite and AltStable.IsCharacterFavourite(guid) then
        out[#out + 1] = { id = "unfavourite", text = "Remove favourite" }
    else
        out[#out + 1] = { id = "favourite", text = "Favourite" }
    end

    -- Invite to group (#448), for an alt logged in on another account at the
    -- same time. Offered disabled, with the reason, when it can't work.
    if InviteFunc() and type(char.name) == "string" and char.name ~= "" then
        local why = InviteBlocked(char)
        out[#out + 1] = { id = "invite", text = "Invite to group", disabled = why and true or nil, why = why }
    end

    -- Roster camps (#152), only while the Roster plugin is loaded: the camps
    -- are what its scene shows, and mean nothing without it. Ensured first, so
    -- a camp chosen from the sheet before the Roster was ever opened does not
    -- stop the first camp being seeded with the top characters.
    if AltStable.EnsureRosterCamps and AltStable.GetCamps then
        AltStable.EnsureRosterCamps()
        local mine = AltStable.CampOf(guid)
        if mine then
            out[#out + 1] = { id = "camp:remove", text = "Remove from " .. (mine.name or "camp") }
        end
        for _, c in ipairs(AltStable.GetCamps()) do
            if c ~= mine then
                local verb = mine and "Move to " or "Add to "
                if #(c.members or {}) >= (AltStable.CAMP_SIZE or 4) then
                    out[#out + 1] = { id = "camp:add:" .. c.id, text = verb .. (c.name or "camp"),
                                      disabled = true, why = "That camp is full." }
                else
                    out[#out + 1] = { id = "camp:add:" .. c.id, text = verb .. (c.name or "camp") }
                end
            end
        end
        local newText = mine and "Move to a new camp" or "Add to a new camp"
        if AltStable.CanCreateCamp and not AltStable.CanCreateCamp() then
            -- At the camp limit (#427): offered, disabled, with the reason.
            out[#out + 1] = { id = "camp:new", text = newText, disabled = true,
                              why = ("%d camps at most: a longer list can't sync to your other account.")
                                  :format(AltStable.MAX_CAMPS or 50) }
        else
            out[#out + 1] = { id = "camp:new", text = newText }
        end
    end

    -- The look recorded at a barber (Appearance.lua). Disabled rather than
    -- absent until one has been, for the reason Forget is below - and the
    -- reason is the only place the player learns how to record it.
    if AltStable.CharacterLookState then
        local state = AltStable.CharacterLookState(char)
        if state == "ok" then
            out[#out + 1] = { id = "look", text = "Appearance\226\128\166" }
        elseif state == "newer" then
            out[#out + 1] = { id = "look", text = "Appearance\226\128\166", disabled = true,
                              why = "Recorded by a newer AltStable. Update it to see this look." }
        else
            out[#out + 1] = { id = "look", text = "Appearance\226\128\166", disabled = true,
                              why = "Not recorded yet. Sit in a barber's chair on this character"
                                 .. " and AltStable records the look. Getting up again costs nothing." }
        end
    end

    -- Which best-in-slot list the sheet uses for it (#16): its talents', or one
    -- chosen. Only for a class with lists.
    if AltStable.Bis and #AltStable.Bis.ListsFor(char.class) > 0 then
        out[#out + 1] = { id = "bis", text = "Best-in-slot list\226\128\166" }
    end

    if AltStable.IsCharacterHidden and AltStable.IsCharacterHidden(guid) then
        out[#out + 1] = { id = "unhide", text = "Unhide" }
    else
        out[#out + 1] = { id = "hide", text = "Hide" }
    end

    -- Offered but disabled on the character you are playing, rather than
    -- quietly absent. ForgetCharacter refuses that case anyway - the record
    -- would be rewritten by the next scan seconds later - and a menu that is a
    -- different length depending on who you right-click reads as a glitch.
    if guid == (UnitGUID and UnitGUID("player")) then
        out[#out + 1] = { id = "forget", text = "Forget", disabled = true,
                          why = "You are playing this character." }
    else
        out[#out + 1] = { id = "forget", text = "Forget\226\128\166", danger = true }
    end

    return out
end

------------------------------------------------------------
-- Doing it
------------------------------------------------------------

-- Explicit setters, never a toggle.
--
-- The menu is built from state and then sits on screen; anything - a sync
-- landing, the other view, a slash command - can change that state underneath
-- it. A toggle would then do the opposite of what the entry the user is looking
-- at says. "Favourite" must always favourite.
function AltStable.CharacterMenuInvoke(id, char)
    if type(char) ~= "table" or not char.guid then return false end
    local guid = char.guid

    if id == "favourite" or id == "unfavourite" then
        if not AltStable.SetCharacterFavourite then return false end
        AltStable.SetCharacterFavourite(guid, id == "favourite")
        -- Favourites sort first, so the row moves: repaint.
        if AltStable.RefreshSheet then AltStable.RefreshSheet() end
        return true
    end

    if id == "invite" then
        local invite = InviteFunc()
        if not invite or type(char.name) ~= "string" or char.name == "" or InviteBlocked(char) then
            return false
        end
        return pcall(invite, char.name) and true or false
    end

    if id == "hide" then
        if not AltStable.HideCharacter then return false end
        AltStable.HideCharacter(guid)
        return true
    end

    if id == "unhide" then
        if not AltStable.ShowCharacter then return false end
        AltStable.ShowCharacter(guid)
        return true
    end

    if id == "forget" then
        if not AltStable.RequestForgetCharacter then return false end
        AltStable.RequestForgetCharacter(char)
        return true
    end

    if id == "bis" then
        if not (AltStable.Bis and AltStable.Bis.ShowChooser) then return false end
        return AltStable.Bis.ShowChooser(char)
    end

    if id == "look" then
        if not AltStable.ShowCharacterLook then return false end
        return AltStable.ShowCharacterLook(char)
    end

    -- Roster camps (#152). The scene shows the camp the character went to.
    if type(id) == "string" and id:sub(1, 5) == "camp:" and AltStable.GetCamps then
        local done = false
        if id == "camp:remove" then
            done = AltStable.RemoveFromCamp(guid)
        elseif id == "camp:new" then
            local newId = AltStable.CreateCamp(nil, { guid })
            done = AltStable.SelectCamp(newId)
        else
            local campId = tonumber(id:match("^camp:add:(%d+)$"))
            done = campId and AltStable.AddToCamp(guid, campId) and AltStable.SelectCamp(campId) or false
        end
        if done and AltStable.RefreshSheet then AltStable.RefreshSheet() end
        return done and true or false
    end

    return false
end

------------------------------------------------------------
-- The frame
------------------------------------------------------------

-- `pick` is what a chosen entry does: the character's actions here, or the
-- caller's own for a menu opened through AltStable.ShowMenu (the Legacy
-- Bucket List's). One frame for every right-click menu, so they cannot drift.
local root, panel, catcher, entries, pick
-- A menu that stays open on a pick (#378, the column chooser): the function
-- that lists its entries again once the pick has run. Nil for every other
-- menu, which closes first.
local stay
-- A menu opened from a button (#523, the Columns button): the frame it hangs
-- under instead of the cursor, and what to tell its opener when it closes.
local anchorTo, onClosed

-- Cursor position is in PHYSICAL pixels; frame offsets are in the frame's own
-- scaled units. Dividing by the effective scale is not optional - skip it and
-- the menu appears at a multiple of the distance from the corner, which on a
-- scaled UI looks like it opened somewhere random.
-- The panel's top-left corner at (x, y), in its own units from the screen's
-- bottom-left, pulled back on screen. Kept, to clamp again in place.
local placedX, placedY
local function PlaceAt(x, y)
    -- Clamp so a right-click near an edge does not open the menu off-screen.
    -- root spans UIParent: its size over the panel's own scale (1 unless the
    -- menu fits a button) is the screen in the units the offsets are in.
    local scale = panel:GetScale() or 1
    if scale <= 0 then scale = 1 end
    local sw, sh = (root:GetWidth() or 0) / scale, (root:GetHeight() or 0) / scale
    local pw, ph = panel:GetWidth() or 0, panel:GetHeight() or 0
    -- The material's drop shadow hangs OUTSIDE the panel - 12px right and 14px
    -- below for the small set - so a clamp that knows only the panel's own size
    -- puts it flush to the edge and clips the shadow off on that side alone.
    -- The menu then reads as a card lit from a different direction depending on
    -- where it happened to open.
    local padR, padB = 0, 0
    if AltStable.SkinIsGlass and AltStable.SkinIsGlass()
       and AltStable.Glass and AltStable.Glass.SIZES then
        local sp = AltStable.Glass.SIZES.small.shadowPad
        padR, padB = sp[3] or 0, -(sp[4] or 0)
    end

    if sw > 0 then x = math.max(0, math.min(x, sw - pw - padR)) end
    if sh > 0 then y = math.max(ph + padB, math.min(y, sh)) end

    panel:ClearAllPoints()
    panel:SetPoint("TOPLEFT", root, "BOTTOMLEFT", x, y)
    placedX, placedY = x, y
end

local function PlaceAtCursor()
    local x, y = GetCursorPosition()
    local scale = panel:GetEffectiveScale()
    if not x or not y or not scale or scale == 0 then
        placedX, placedY = nil, nil
        panel:ClearAllPoints()
        panel:SetPoint("CENTER", root, "CENTER", 0, 0)   -- no cursor: still reachable
        return
    end
    -- The panel hangs DOWN and RIGHT from the cursor, like every other menu.
    PlaceAt(x / scale, y / scale)
end

-- Under a button (#523), right-aligned with it, and clamped like the rest: a
-- narrow window by the screen's left edge would otherwise hang the menu off
-- it (Codex review of #524). The button's edges are in its own scale.
-- `fit`: at the button's own scale and width, so the two line up on both sides.
local function PlaceUnder(anchor)
    local r, b = anchor:GetRight(), anchor:GetBottom()
    local as, ps = anchor:GetEffectiveScale(), panel:GetEffectiveScale()
    if not (r and b and as and ps and ps ~= 0) then
        placedX, placedY = nil, nil
        panel:ClearAllPoints()
        panel:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -4)
        return
    end
    PlaceAt(r * as / ps - (panel:GetWidth() or 0), b * as / ps - 4)
end

local fitTo              -- the button the open menu matches in width and scale

local Open

local function EntryButton(index)
    entries = entries or {}
    if entries[index] then return entries[index] end

    local b = CreateFrame("Button", nil, panel)
    -- Both buttons, because the menu was OPENED with a right-click and
    -- right-clicking the entry is the natural continuation of that gesture.
    -- The entry takes the mouse, so an unregistered right-click is not passed
    -- down to the catcher either: it does nothing at all, which reads as a
    -- dead menu rather than as a button that only likes left-clicks.
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetHeight(ENTRY_H)
    b:SetPoint("LEFT", panel, "LEFT", PAD, 0)
    b:SetPoint("RIGHT", panel, "RIGHT", -PAD, 0)

    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(1, 1, 1, 0.10)
    b.bg:Hide()
    -- Rounded under glass, keeping its own full-entry bounds and its existing
    -- show/hide - the hover colour is already the neutral white the sidebar
    -- uses, so only the shape changes. The disabled guard in OnEnter is
    -- untouched: a rounded highlight on an entry you cannot press would be a
    -- new bug, not a nicer one.
    AltStable.SkinRoundTexture(b, b.bg)

    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.label:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.label:SetJustifyH("LEFT")
    b.label:SetWordWrap(false)
    -- Over a translucent panel with the world behind it, the shadow is what
    -- keeps a label readable when something bright passes behind the menu.
    AltStable.SkinText(b.label)

    b:SetScript("OnEnter", function(self)
        if not self._disabled then self.bg:Show() end
        if self._why then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(self._why, 1, 0.82, 0, true)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function(self)
        self.bg:Hide()
        if self._why then GameTooltip:Hide() end
    end)
    b:SetScript("OnClick", function(self)
        if self._disabled then return end
        local id, fn = self._id, pick
        -- Staying open: the pick runs with the menu up, then the menu shows
        -- its entries again where it is - unless the pick closed it or opened
        -- another menu in its place.
        if stay and fn then
            local again = stay
            fn(id)
            if pick == fn and stay == again then
                local list = again()
                if type(list) == "table" and #list > 0 then Open(list, true)
                else AltStable.CloseCharacterMenu() end
            end
            return
        end
        -- Closed BEFORE the action runs. Forget raises a confirmation, and a
        -- menu still sitting on screen underneath it - with a full-screen
        -- catcher swallowing the first click at the dialog - is the same bug
        -- as an invisible confirmation, wearing the other hat.
        AltStable.CloseCharacterMenu()
        if fn then fn(id) end
    end)

    entries[index] = b
    return b
end

local function Build()
    if root then return end

    -- One full-screen root holding TWO SIBLINGS: the catcher below, the panel
    -- above. Lifting the root out from under UIParent carries both, so the
    -- pair cannot come apart when the showcase is on.
    root = CreateFrame("Frame", "AltStableCharacterMenu", UIParent)
    root:SetAllPoints(UIParent)
    root:SetFrameStrata("FULLSCREEN_DIALOG")
    root:Hide()

    -- Outside clicks DISMISS ONLY. They are deliberately not passed through to
    -- whatever is underneath: closing a menu is an action in itself, and a
    -- stray click that both closed the menu and re-sorted the grid behind it
    -- would be indistinguishable from a bug.
    catcher = CreateFrame("Button", nil, root)
    catcher:SetAllPoints(root)
    catcher:EnableMouse(true)
    catcher:RegisterForClicks("AnyUp")
    catcher:SetScript("OnClick", function() AltStable.CloseCharacterMenu() end)

    panel = CreateFrame("Frame", nil, root)
    panel:EnableMouse(true)      -- a click on the panel's padding must not fall
                                 -- through to the catcher and close the menu
    if panel.SetFrameLevel and catcher.GetFrameLevel then
        panel:SetFrameLevel((catcher:GetFrameLevel() or 0) + 10)
    end

    -- The material, on the PANEL and never on root: root is full-screen, and a
    -- rounded body with a drop shadow stretched across the whole display is not
    -- a menu.
    --
    -- Applied AFTER the frame level above, because the material puts its rim on
    -- a child frame at host level + 10 and that child takes the level the host
    -- has at Apply time. Applied before it, the rim would sit ten above the
    -- CATCHER instead of ten above the panel.
    --
    -- The shadow is a texture owned by the panel, not another frame, so it does
    -- not enlarge the click area: a click on the visible shadow still reaches
    -- the catcher and dismisses the menu, which is what it looks like it should
    -- do. Same for the transparent rounded corners.
    -- The menu stands on its own rather than inside the sheet, so the parent
    -- walk from a tooltip owner never reaches the window's mark.
    if AltStable.MarkTooltipHost then AltStable.MarkTooltipHost(panel) end
    local g = AltStable.SkinWindow and AltStable.SkinWindow(panel, "small")
    if g then
        -- The popup glass alone is see-through, and a menu opens over the
        -- grid: its rows read through the entries (the Columns menu, in game,
        -- #523). The tooltip's backing, as the Warband menus have it:
        -- BACKGROUND -7, over the shadow (-8), under the tint (-6), masked to
        -- the glass's corners. See AltStable.TOOLTIP_BACKING.
        local b = panel:CreateTexture(nil, "BACKGROUND", nil, -7)
        b:SetAllPoints(panel)
        if g.mask and b.AddMaskTexture then b:AddMaskTexture(g.mask) end
        local c = AltStable.TOOLTIP_BACKING or { 0.04, 0.05, 0.07, 0.93 }
        b:SetColorTexture(c[1], c[2], c[3], c[4])
        panel.backing = b
    elseif AltStable.ApplyBackdrop then
        local c = AltStable.C.BG_HEADER
        AltStable.ApplyBackdrop(panel, c[1], c[2], c[3], 0.98)
    end

    -- Escape.
    --
    -- UISpecialFrames is NOT enough here: the sheet is registered in it too and
    -- is earlier in the list, so one Escape would close the whole window and
    -- leave the menu behind. Handling the key on the menu and propagating
    -- everything else keeps movement keys working while it is open.
    -- SetPropagateKeyboardInput is a PROTECTED method: Mainline's API docs mark
    -- it restricted, and Forever's own DialogueUI guards it with
    -- InCombatLockdown. Whether this client actually throws is NOT measured
    -- here - the dump proves the method exists, not how it behaves in combat -
    -- so this is written to be correct either way rather than on a guess:
    --
    --   * pcall, so a restriction cannot take out the handler and with it the
    --     Escape that closes the menu. An error here would fire on EVERY
    --     keypress while the menu is open, in combat, which is the worst
    --     possible moment for a wall of Lua errors.
    --   * close on Escape regardless of whether the propagation call took. The
    --     degradation if it did not is that Escape also reaches the sheet and
    --     closes both, which is tolerable; a menu that will not close is not.
    --   * GIVE THE KEYBOARD BACK when the call fails, which is the part a
    --     pcall alone does not do. Catching the error preserves the handler and
    --     leaves the frame keyboard-enabled with its last propagation state -
    --     and that state is false whenever the previous key was Escape. So:
    --     open the menu, press Escape, open it again, enter combat, press W -
    --     the restricted call fails silently, propagation is still false from
    --     the Escape, and the player cannot walk. Releasing the keyboard is the
    --     only thing that actually restores movement, because it stops the keys
    --     arriving here at all.
    root:SetScript("OnKeyDown", function(self, key)
        local stop = (key == "ESCAPE")
        local handed = true
        if type(self.SetPropagateKeyboardInput) == "function" then
            handed = pcall(self.SetPropagateKeyboardInput, self, not stop)
        end
        if not handed and type(self.EnableKeyboard) == "function" then
            pcall(self.EnableKeyboard, self, false)
        end
        if stop then AltStable.CloseCharacterMenu() end
    end)

    -- Combat starting with the menu ALREADY open.
    --
    -- The guard when the menu opens cannot see this: the menu was opened out of
    -- combat and is still sitting there when the pull happens. Releasing the
    -- keyboard here means no key is ever swallowed - the handler above is the
    -- safety net for a restriction that arrives some other way, and a net that
    -- only catches the SECOND keypress is not much of one when the first is the
    -- one you needed to run away.
    root:RegisterEvent("PLAYER_REGEN_DISABLED")
    root:SetScript("OnEvent", function(self)
        if type(self.EnableKeyboard) == "function" then
            pcall(self.EnableKeyboard, self, false)
        end
    end)
end

function AltStable.CloseCharacterMenu()
    if not root then return end
    if fitTo then panel:SetScale(1) end
    pick, stay, anchorTo, fitTo = nil, nil, nil, nil
    local closed = onClosed
    onClosed = nil
    if closed then pcall(closed) end
    -- Let the list stop marking the row.
    --
    -- After the `if not root then return end` above, not before it - which is
    -- fine only because Build() always runs before a menu can be shown, so a
    -- nil root means nothing was ever marked. An earlier comment here claimed
    -- this ran ahead of that guard; it does not, and describing a guard that is
    -- not there is how the next person reasons from the wrong shape.
    if AltStable.SetMenuSubject then AltStable.SetMenuSubject(nil) end
    if type(root.EnableKeyboard) == "function" then root:EnableKeyboard(false) end
    -- Put the root back under UIParent. Leaving it reparented would strand a
    -- full-screen mouse-enabled frame outside the hierarchy that the showcase's
    -- restore path walks.
    if AltStable.LiftAboveHiddenUI then AltStable.LiftAboveHiddenUI(root, false) end
    root:Hide()
end

function AltStable.ShowCharacterMenu(char)
    if type(char) ~= "table" or not char.guid then return false end
    Build()

    local list = AltStable.CharacterMenuEntries(char)
    if #list == 0 then return false end
    AltStable.CloseCharacterMenu()   -- whatever menu was open gives way
    pick = function(id) AltStable.CharacterMenuInvoke(id, char) end
    -- Mark the row this menu belongs to. Set AFTER the empty-list bail, so a
    -- menu that never opens does not leave a row lit with nothing to explain
    -- it.
    if AltStable.SetMenuSubject then AltStable.SetMenuSubject(char.guid) end
    return Open(list)
end

-- Any other right-click menu, on the same frame: `list` takes the entries'
-- shape above ({ id, text, title?, disabled?, why?, danger? }), and
-- onPick(id) runs once the menu has closed. With `again` (a function giving
-- the entries anew), the menu stays open on a pick instead: onPick runs, then
-- the menu shows again() in place. Escape and a click outside still close it.
-- opts (optional): anchor, a frame the menu hangs under, right-aligned, instead
-- of opening at the cursor; onClose, called once when the menu closes.
function AltStable.ShowMenu(list, onPick, again, opts)
    if type(list) ~= "table" or #list == 0 then return false end
    Build()
    AltStable.CloseCharacterMenu()
    pick = onPick
    stay = type(again) == "function" and again or nil
    opts = type(opts) == "table" and opts or {}
    anchorTo = opts.anchor
    fitTo = opts.fit and opts.anchor or nil
    onClosed = type(opts.onClose) == "function" and opts.onClose or nil
    return Open(list)
end

-- A staying menu shown again in place, its entries listed anew: for a change
-- made elsewhere while it is open (the column chooser after a settings sync,
-- #378), so its marks never show the opposite of what a pick will do. Closed
-- when it has nothing to show. Nothing for any other menu.
function AltStable.RefreshStayingMenu()
    if not (root and stay) then return false end   -- closing clears stay
    local list = stay()
    if type(list) == "table" and #list > 0 then return Open(list, true) end
    AltStable.CloseCharacterMenu()
    return false
end

-- At most this share of the screen's height; a longer list wraps into more
-- columns (the Reputations tab can have forty and more).
local MAX_SCREEN_SHARE = 0.85

Open = function(list, inPlace)
    local width = fitTo and fitTo:GetWidth() or MIN_W
    for i, e in ipairs(list) do
        local b = EntryButton(i)
        b._id, b._disabled, b._why = e.id, e.disabled and true or false, e.why
        b:SetHeight(e.title and TITLE_H or ENTRY_H)
        b.label:SetText(e.text or "")

        if e.title then
            b:EnableMouse(false)
            -- Gold, set every time: the buttons are pooled, and a title on a
            -- button last drawn as an entry kept that entry's colour (the BiS
            -- menu's second title was white, 2026-12-15).
            local a = AltStable.C.ACCENT
            b.label:SetTextColor(a[1], a[2], a[3])
        elseif e.disabled then
            b:EnableMouse(true)                    -- still hoverable: the tooltip says why
            b.label:SetTextColor(0.42, 0.42, 0.42)
        elseif e.danger then
            b:EnableMouse(true)
            b.label:SetTextColor(1, 0.35, 0.35)
        else
            b:EnableMouse(true)
            local t = AltStable.C.TEXT_NORM
            b.label:SetTextColor(t[1], t[2], t[3])
        end

        b:Show()
        local lw = (b.label.GetStringWidth and b.label:GetStringWidth()) or 0
        if lw + PAD * 4 > width then width = lw + PAD * 4 end
    end
    -- Recycled buttons from a longer menu must not linger under the backdrop.
    for i = #list + 1, #(entries or {}) do entries[i]:Hide() end

    -- Placed once the widest label is known: one column, or more when the
    -- list is taller than the screen allows. Anchors replaced, never added:
    -- the buttons are pooled.
    local colW = math.min(width, MAX_W) - PAD * 2
    local maxH = ((root:GetHeight() or 0) / panel:GetScale() * MAX_SCREEN_SHARE) - PAD * 2
    local col, y, lowest = 0, -PAD, -PAD
    for i = 1, #list do
        local b = entries[i]
        local h = b:GetHeight()
        if maxH > 0 and y < -PAD and (-y + h) > maxH then
            col, y = col + 1, -PAD
        end
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + col * colW, y)
        b:SetWidth(colW)
        y = y - h
        if y < lowest then lowest = y end
    end

    panel:SetSize(PAD * 2 + (col + 1) * colW, -lowest + PAD)
    -- Shown again after a pick that stays open: same place, same lift, same
    -- keyboard. Moving it to the cursor would make it walk with every click.
    -- Clamped again where it stands, in case the list grew past an edge.
    if inPlace then
        if placedX then PlaceAt(placedX, placedY) end
        return true
    end

    -- Lift BEFORE placing: the lift changes the panel's effective scale, and
    -- the cursor maths divides by it.
    if AltStable.LiftAboveHiddenUI and AltStable.IsGameUIHidden then
        AltStable.LiftAboveHiddenUI(root, AltStable.IsGameUIHidden())
    end
    root:Show()
    if fitTo then
        local as, rs = fitTo:GetEffectiveScale(), root:GetEffectiveScale()
        if as and rs and as > 0 and rs > 0 then panel:SetScale(as / rs) end
    end
    if anchorTo then PlaceUnder(anchorTo) else PlaceAtCursor() end
    -- The keyboard is taken OUT OF COMBAT ONLY.
    --
    -- Grabbing it means every key arrives here and has to be handed back one at
    -- a time through SetPropagateKeyboardInput. If that method is restricted in
    -- combat on this client - see the note on the handler; unmeasured - then
    -- grabbing the keyboard in combat would swallow the movement keys with no
    -- way to release them. Not grabbing it costs Escape, which the sheet's own
    -- registration still answers; grabbing it and failing costs walking.
    if type(root.EnableKeyboard) == "function"
        and not (InCombatLockdown and InCombatLockdown()) then
        root:EnableKeyboard(true)
        -- Propagation is frame state that OUTLIVES the menu, and the last key
        -- of the previous opening is usually Escape - which set it to false.
        -- Reopening without resetting it means the first key of this opening is
        -- swallowed if the call to hand it back ever fails. Out of combat this
        -- always takes; doing it here is what makes "false" impossible to
        -- inherit.
        if type(root.SetPropagateKeyboardInput) == "function" then
            pcall(root.SetPropagateKeyboardInput, root, true)
        end
    end
    return true
end

------------------------------------------------------------
-- Test seams
------------------------------------------------------------

AltStable._test = AltStable._test or {}

AltStable._test.MenuIsShown = function() return root ~= nil and root:IsShown() and true or false end

-- The panel and the catcher, so a test can check the material did not disturb
-- the input hierarchy: the catcher is a SIBLING below the panel, and the
-- material adds a child frame ten levels above its host.
AltStable._test.MenuRoot    = function() return root end
AltStable._test.MenuPanel   = function() return panel end
AltStable._test.MenuCatcher = function() return catcher end
AltStable._test.MenuEntryBG = function(i)
    local b = entries and entries[i]
    return b and b.bg
end
AltStable._test.MenuEntryLabel = function(i)
    local b = entries and entries[i]
    return b and b.label
end

-- The labels actually WRITTEN on the buttons, not the generator's output: the
-- two can disagree, and the renderer is where they would.
AltStable._test.MenuLabels = function()
    local out = {}
    if not root or not root:IsShown() then return out end
    for _, b in ipairs(entries or {}) do
        if b:IsShown() then out[#out + 1] = b.label:GetText() end
    end
    return out
end

AltStable._test.MenuClick = function(id)
    for _, b in ipairs(entries or {}) do
        if b:IsShown() and b._id == id then
            local fn = b:GetScript("OnClick")
            if fn then fn(b) end
            return true
        end
    end
    return false
end

AltStable._test.MenuEscape = function()
    if not root then return false end
    local fn = root:GetScript("OnKeyDown")
    if not fn then return false end
    fn(root, "ESCAPE")
    return true
end

AltStable._test.MenuClickOutside = function()
    if not catcher then return false end
    local fn = catcher:GetScript("OnClick")
    if not fn then return false end
    fn(catcher)
    return true
end

-- One entry button by id, so a test can ask what the CLIENT would ask it:
-- which buttons does it listen for, where is it anchored.
AltStable._test.MenuEntry = function(id)
    for _, b in ipairs(entries or {}) do
        if b:IsShown() and b._id == id then return b end
    end
    return nil
end

AltStable._test.MenuRoot    = function() return root end
AltStable._test.MenuPanel   = function() return panel end
AltStable._test.MenuCatcher = function() return catcher end

-- The key handler's verdict on one key, without a frame to press it on: true
-- when the menu swallowed it, false when it let it through to the game. A menu
-- that eats W is a menu you cannot walk away from.
-- Would a key pressed right now be eaten?
--
-- The question the movement tests actually need, and not the same as "did the
-- handler throw": a handler that survives while the frame keeps the keyboard
-- and propagation is false swallows the key just as completely as one that
-- errored. Keyboard released, or propagation on, means the key reaches the
-- game.
AltStable._test.MenuSwallowsKeys = function()
    if not root then return false end
    if type(root.IsKeyboardEnabled) == "function" and not root:IsKeyboardEnabled() then
        return false
    end
    return root._propagate == false
end

AltStable._test.MenuCombat = function()
    if not root then return false end
    local fn = root:GetScript("OnEvent")
    if not fn then return false end
    fn(root, "PLAYER_REGEN_DISABLED")
    return true
end

AltStable._test.MenuKey = function(key)
    if not root then return nil end
    local fn = root:GetScript("OnKeyDown")
    if not fn then return nil end
    fn(root, key)
    return root._propagate == false
end
