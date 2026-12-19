------------------------------------------------------------
-- ItemActions.lua: one hover, link and menu for every item AltStable shows (#584)
--
-- Every view that shows an item (a Warband slot, a search row, a gear slot, a
-- recipe, a Legacy reward) hands this file a SPEC, the item as it knows it:
--   { link, itemString, id, unit, slot, name, owner }
-- The best one it has wins: a live slot (unit + slot), then a full link, then
-- the synced item string (which keeps a Forever suffix, #578), then item:<id>.
-- `owner` is the frame the player pointed at: the popup hangs by it. Two more
-- a view may set: `window`, the window whose closing takes the popup and a
-- send with it (Items.Release); `focus`, the box the keyboard goes back to when
-- the popup is left by a key.
--
-- What it gives every item the same way:
--   * the item's tooltip, with one hint line (Items.Tooltip, Items.AddHint);
--   * the clicks (Items.Click): Shift links it in chat, Ctrl puts it on in the
--     dressing room, the right button opens the menu;
--   * the menu: link in chat, send to guild / party / raid / the target,
--     whisper to a name, copy the link;
--   * the popup, for what needs a box or a word back: the copy line (selected,
--     for Ctrl+C: CopyToClipboard is forbidden to addons), the name to whisper,
--     and how a send went.
--
-- Moved here from the item search (Search.lua, #561), as it was, with its
-- reviews' reasons kept beside the code.
--
-- The popup follows Prompt.lua: parented to nothing, so a hidden interface (the
-- camera showcase, Alt+Z) can't hide it, and FULLSCREEN_DIALOG, above the
-- sheet and the search. Never a StaticPopup (Prompt.lua says why).
------------------------------------------------------------

AltStable = AltStable or {}
local I = {}
AltStable.Items = I

local SEND_WAIT   = 5     -- seconds for chat to echo a send back
local STATUS_HOLD = 4     -- seconds a word alone stays up after it was said
local WIDTH, PAD  = 340, 10

I.HINT = "Shift-click: link. Right-click: send or copy."

------------------------------------------------------------
-- The item
------------------------------------------------------------

local function NonEmpty(s) return type(s) == "string" and s ~= "" and s or nil end
local function IsLink(s) return NonEmpty(s) ~= nil and s:find("|H", 1, true) ~= nil end

function I.IdOf(spec)
    if not spec then return nil end
    if tonumber(spec.id) and tonumber(spec.id) > 0 then return tonumber(spec.id) end
    local s = NonEmpty(spec.link) or NonEmpty(spec.itemString)
    return s and tonumber(s:match("item:(%d+)")) or nil
end

-- What the tooltip and GetItemInfo take: the link, else the item string, else
-- item:<id>. Never cut down to the ID: that drops a suffix (#578), an enchant.
function I.Hyperlink(spec)
    if not spec then return nil end
    local s = NonEmpty(spec.link) or NonEmpty(spec.itemString)
    if s then return s end
    local id = I.IdOf(spec)
    return id and ("item:" .. id) or nil
end

function I.NameOf(spec)
    if spec and NonEmpty(spec.name) then return spec.name end
    local h = I.Hyperlink(spec)
    local name = h and AltStable.API.GetItemInfo(h)
    if NonEmpty(name) then return name end
    return "item " .. tostring(I.IdOf(spec) or "?")
end

------------------------------------------------------------
-- The popup: a title, a box (copy or name) and a status line
------------------------------------------------------------

local pop
local Close

-- The keyboard back to where it was, after the popup was left by a key
-- (Escape, Enter): the spec's `focus`, a box still on screen (the item
-- search's, which typing and its arrows need; Codex review of #585). Not
-- after a click elsewhere: that click chose where the keyboard goes.
local function GiveBack(spec)
    local box = spec and spec.focus
    if box and box.IsVisible and box:IsVisible() then box:SetFocus() end
end

local function QualityColor(spec)
    local h = I.Hyperlink(spec)
    local q = h and select(3, AltStable.API.GetItemInfo(h))
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if c then return c.r or 1, c.g or 1, c.b or 1 end
    return 1, 1, 1
end

local function Layout()
    local h = PAD + (tonumber(pop.title:GetStringHeight()) or 14)
    if pop.box:IsShown() then
        pop.box:ClearAllPoints()
        pop.box:SetPoint("TOPLEFT", pop, "TOPLEFT", PAD + 6, -(h + 6))
        h = h + 30
    end
    pop.status:ClearAllPoints()
    pop.status:SetPoint("TOPLEFT", pop, "TOPLEFT", PAD, -(h + 4))
    h = h + 4 + (tonumber(pop.status:GetStringHeight()) or 12) + PAD
    pop:SetHeight(h)
end

-- By the item it is about: under it, or wherever the screen leaves room
-- (clamped). Without one, high in the middle, as the prompts are.
local function Place(owner)
    pop:ClearAllPoints()
    if owner and owner.GetObjectType then
        pop:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -4)
    else
        pop:SetPoint("TOP", UIParent, "TOP", 0, -180)
    end
end

local function Build()
    if pop then return pop end
    local f = CreateFrame("Frame", "AltStableItemPopup", nil, "BackdropTemplate")
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetWidth(WIDTH)
    f:EnableMouse(true)
    if not (AltStable.SkinWindow and AltStable.SkinWindow(f, "small")) then
        if AltStable.ApplyBackdrop then AltStable.ApplyBackdrop(f, 0.05, 0.05, 0.05, 0.96) end
    end
    f:Hide()

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -PAD)
    title:SetWidth(WIDTH - 2 * PAD - 24)
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    f.title = title

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetSize(24, 24)
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function() Close() end)
    f.close = close

    -- The copy line (read-only, selected) or a name to whisper (typed).
    local box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    box:SetSize(WIDTH - 2 * PAD - 12, 20)
    box:SetAutoFocus(false)
    box:SetMaxLetters(0)          -- a link cut short is a wrong link
    box:Hide()
    -- The copy line is read-only: typing over it puts it back, selected.
    box:SetScript("OnTextChanged", function(self)
        if f.mode ~= "copy" or self._restoring then return end
        if self:GetText() ~= f.fixed then
            self._restoring = true
            self:SetText(f.fixed)
            self:HighlightText()
            self._restoring = nil
        end
    end)
    -- Still selected after a key (Ctrl alone, an arrow), so Ctrl+C copies it all.
    box:SetScript("OnKeyUp", function(self) if f.mode == "copy" then self:HighlightText() end end)
    box:SetScript("OnEnterPressed", function(self)
        local spec, name = f.spec, (f.mode == "name") and (self:GetText() or ""):match("^%s*(.-)%s*$")
        Close()
        GiveBack(spec)
        if spec and name and name ~= "" then I.Send(spec, "WHISPER", name) end
    end)
    box:SetScript("OnEscapePressed", function()
        local spec = f.spec
        Close()
        GiveBack(spec)
    end)
    -- A click elsewhere ends it, as Escape does.
    box:SetScript("OnEditFocusLost", function() if f.mode ~= "status" then Close() end end)
    f.box = box

    local status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetWidth(WIDTH - 2 * PAD)
    status:SetJustifyH("LEFT")
    f.status = status

    -- Every way out: the box lets the keyboard go (a focused box keeps it
    -- after its frame is gone, Prompt.lua).
    f:SetScript("OnHide", function(self)
        self.box:ClearFocus()
        self.mode, self.spec, self.fixed = nil, nil, nil
    end)
    pop = f
    return f
end

Close = function()
    if pop and pop:IsShown() then pop:Hide() end
end
I.Close = function() Close() end

local function Open(spec, mode, text, status)
    Build()
    pop.mode, pop.spec, pop.fixed = mode, spec, (mode == "copy") and text or nil
    pop.base = status or ""
    pop.title:SetText(I.NameOf(spec))
    pop.title:SetTextColor(QualityColor(spec))
    pop.status:SetText(pop.base)
    pop.box:SetShown(mode ~= "status")
    if mode ~= "status" then
        pop.box._restoring = true; pop.box:SetText(text or ""); pop.box._restoring = nil
    end
    Layout()
    Place(spec.owner)
    pop:Show()
    if pop.Raise then pop:Raise() end
    if mode ~= "status" then
        pop.box:SetFocus()
        if mode == "copy" then pop.box:HighlightText() end
    end
end

-- A word about this item. The popup shows it alone, and goes a few seconds
-- after the last one (not while a send still waits for its echo). With a box
-- up (a copy line, a name being typed), the box stays and the word goes under
-- its own line: when the box is this item's, or when the word is `late`, a
-- send's outcome arriving after the player moved on to another item (Codex
-- review of #585: it hid the name they were typing).
local said = 0
function I.Say(spec, text, late)
    if pop and pop:IsShown() and pop.mode ~= "status" and (pop.spec == spec or late) then
        pop.status:SetText(pop.base ~= "" and (pop.base .. "\n" .. text) or text)
        Layout()
        return
    end
    Open(spec, "status", nil, text)
    said = said + 1
    local mine = said
    C_Timer.After(STATUS_HOLD, function()
        if said == mine and not I.sending and pop and pop:IsShown() and pop.mode == "status" then Close() end
    end)
end

-- What the popup says now (tests, and a view that wants to know).
function I.PopupText()
    if not (pop and pop:IsShown()) then return nil end
    return pop.status:GetText()
end

------------------------------------------------------------
-- The link
------------------------------------------------------------

-- The item's chat link, or nil once it has been asked for (and that is said).
local function LinkOf(spec)
    if IsLink(spec.link) then return spec.link end
    local h = I.Hyperlink(spec)
    local _, link = AltStable.API.GetItemInfo(h or 0)
    if NonEmpty(link) then return link end
    local id = I.IdOf(spec)
    if id and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
    I.Say(spec, "Item link loading, try again.")
    return nil
end
I.LinkOf = LinkOf

-- Into the chat box, never sent. Straight into the box, not
-- ChatFrameUtil.InsertLink, which may hand it to the auction house's search
-- instead. Presentation mode: chat is under the hidden UI, and bringing it back
-- would end the showcase look, so the link to copy instead (owner, 2026-11-28).
function I.Link(spec)
    if not spec then return false end
    if AltStable.IsGameUIHidden and AltStable.IsGameUIHidden() then return I.Copy(spec) end
    local link = LinkOf(spec)
    if not link then return false end
    local eb = ChatFrameUtil.GetActiveWindow()
    if not eb then
        eb = ChatFrameUtil.ChooseBoxForSend()
        if eb then ChatFrameUtil.ActivateChat(eb) end
        -- Activation can be refused (a box that may not open).
        if not eb or ChatFrameUtil.GetActiveWindow() ~= eb then
            I.Say(spec, "Chat isn't available.")
            return false
        end
    end
    eb:Insert(link)
    eb:SetFocus()          -- Blizzard's own order for an open draft
    return true
end

-- A chat line that prints the link, as item sites give them: pasted into chat
-- later, it shows the link, which a Shift-click then puts in a message.
-- Copying is the player's Ctrl+C on a selected box: CopyToClipboard is
-- forbidden to addons (PORTING-TBC-TO-FOREVER.md).
function I.ScriptLine(link)
    local s = link:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("|", "\\124")
    return '/script DEFAULT_CHAT_FRAME:AddMessage("' .. s .. '");'
end

I.COPY_TEXT = "Selected: press Ctrl+C. Pasted into chat, it shows the link."

function I.Copy(spec)
    if not spec then return false end
    local link = LinkOf(spec)
    if not link then return false end
    Open(spec, "copy", I.ScriptLine(link), I.COPY_TEXT)
    return true
end

function I.AskName(spec)
    if not spec then return false end
    Open(spec, "name", "", "Whisper " .. I.NameOf(spec) .. " to: type a name, then Enter.")
    return true
end

------------------------------------------------------------
-- Sending: straight out, no chat box, so it works in presentation mode too.
-- A whisper's target is "Name Surname", the form a whisper was measured to
-- route with (docs/forever-api-notes.md).
--
-- SendChatMessage returns nothing, and a whisper to someone not online fails
-- with a system message in chat, which presentation mode hides (Codex review
-- of #561). So "Sending...", then "Sent" when chat echoes the link back, or
-- what went wrong; nothing heard in SEND_WAIT seconds is said too.
--
-- Guild is the exception (#677): the game blocks an addon's GUILD send that
-- isn't from a key press when the guild chat is linked to Discord, a mouse
-- click included, and pcall can't tell (Stanzilla/WoWUIBugs#904, closed as not
-- planned). So the link goes into the chat box set to Guild, as Blizzard's own
-- chat menu sets one (ChatFrameMenuButton.lua, SetChatTypeAttribute), and the
-- player's Enter sends it. The main chat box, chosen and activated as "Link in
-- chat" does, never OpenChat: with the Guild & Communities box holding the chat
-- focus override, OpenChat writes into it and returns nil (Codex review of #678).
------------------------------------------------------------

I.SENT_TO = { GUILD = "guild", PARTY = "party", RAID = "raid" }
I.ECHOES = { GUILD = { "CHAT_MSG_GUILD" }, PARTY = { "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER" },
             RAID = { "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER" }, WHISPER = { "CHAT_MSG_WHISPER_INFORM" } }

local events = CreateFrame("Frame")
I.events = events

local function StopListening()
    local p = I.sending
    I.sending = nil
    if not p then return end
    for _, ev in ipairs(I.ECHOES[p.chatType] or {}) do events:UnregisterEvent(ev) end
    events:UnregisterEvent("CHAT_MSG_SYSTEM")
end

local function Heard(p, text)
    StopListening()
    I.Say(p.spec, text, true)
end

-- Readable: a string that isn't secret. A secret one can't even be compared
-- (PORTING-TBC-TO-FOREVER.md); it is left to the wait, which says nothing was
-- confirmed.
local function Readable(v)
    local isSecret = rawget(_G, "issecretvalue")
    if isSecret and isSecret(v) then return nil end
    return type(v) == "string" and v or nil
end

-- "Name Surname", or with a "-realm" the client may add: compared without it,
-- either case.
local function SameName(a, b)
    a, b = a:lower(), b:lower()
    return a == b or a:match("^(.-)%-") == b
end

-- The event's arguments are chat's (CHAT_MSG_*): the text, then the other
-- player's name (an outgoing whisper's recipient), ..., the 12th the
-- sender's GUID. Only the pending send's own echo confirms it (Codex review
-- of #561): a guildmate linking the same item, or a whisper to someone else,
-- doesn't; and nothing readable to tell by leaves it unconfirmed.
function I.OnChatEvent(event, text, who, ...)
    local p = I.sending
    if not p then return end
    text = Readable(text)
    if not text then return end
    if event == "CHAT_MSG_SYSTEM" then
        -- Blizzard's own test for it (ChatFrameOverrides.lua).
        local err = rawget(_G, "ERR_CHAT_PLAYER_NOT_FOUND_S")
        if p.target and type(err) == "string" and text:lower() == err:format(p.target):lower() then
            Heard(p, "No player named " .. p.target .. " is playing.")
        end
        return
    end
    if not text:find("|Hitem:" .. p.id .. "[:|]") then return end
    if p.target then
        -- An outgoing whisper: to the one this send was for.
        who = Readable(who)
        if not (who and SameName(who, p.target)) then return end
    else
        -- Guild, party, raid: said by this character.
        local guid = Readable((select(10, ...)))
        if not (guid and guid == UnitGUID("player")) then return end
    end
    Heard(p, "Sent to " .. p.to .. ": " .. p.name .. ".")
end
events:SetScript("OnEvent", function(_, event, ...) I.OnChatEvent(event, ...) end)

I.DRAFTED = { GUILD = true }

-- The link in a chat box of `chatType`, for the player's Enter. A draft
-- already being typed is never replaced: the player sends or clears it first.
-- Presentation mode hides chat: the link to copy, as "Link in chat" does.
function I.Draft(spec, chatType)
    if not spec then return false end
    if AltStable.IsGameUIHidden and AltStable.IsGameUIHidden() then return I.Copy(spec) end
    local link = LinkOf(spec)
    if not link then return false end
    local eb = ChatFrameUtil.GetActiveWindow() or ChatFrameUtil.ChooseBoxForSend()
    if eb and (eb:GetText() or ""):find("%S") then
        I.Say(spec, "Send or clear your chat message first.")
        return false
    end
    if eb then ChatFrameUtil.ActivateChat(eb) end
    if not eb or ChatFrameUtil.GetActiveWindow() ~= eb then
        I.Say(spec, "Chat isn't available.")
        return false
    end
    eb:SetChatType(chatType)
    eb:UpdateHeader()
    eb:SetText(link)
    eb:SetFocus()
    I.Say(spec, "In the chat box: press Enter to send " .. I.NameOf(spec) .. " to "
          .. (I.SENT_TO[chatType] or chatType) .. ".")
    return true
end

function I.Send(spec, chatType, target)
    if not spec then return false end
    if I.DRAFTED[chatType] and not target then return I.Draft(spec, chatType) end
    if C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
        I.Say(spec, "Chat can't be sent right now.")
        return false
    end
    local link = LinkOf(spec)
    if not link then return false end
    StopListening()
    local p = { chatType = chatType, target = target, id = I.IdOf(spec), name = I.NameOf(spec),
                to = target or I.SENT_TO[chatType] or chatType, spec = spec }
    I.sending = p
    for _, ev in ipairs(I.ECHOES[chatType] or {}) do events:RegisterEvent(ev) end
    if target then events:RegisterEvent("CHAT_MSG_SYSTEM") end
    C_ChatInfo.SendChatMessage(link, chatType, nil, target)
    I.Say(spec, "Sending " .. p.name .. " to " .. p.to .. "...")
    C_Timer.After(SEND_WAIT, function()
        if I.sending == p then Heard(p, "Chat didn't confirm sending " .. p.name .. " to " .. p.to .. ".") end
    end)
    return true
end

-- A window that opened the popup, or a send, is closing: both go with it. The
-- window is the spec's `window` (the item search sets it); a view that sets
-- none leaves them be.
function I.CloseFor(window)
    if window and pop and pop:IsShown() and pop.spec and pop.spec.window == window then Close() end
end

function I.Release(window)
    if not window then return end
    if I.sending and I.sending.spec and I.sending.spec.window == window then StopListening() end
    I.CloseFor(window)
end

------------------------------------------------------------
-- The menu (right-click). Unavailable entries stay, greyed, with why.
------------------------------------------------------------

function I.MenuEntries(spec)
    local hidden = AltStable.IsGameUIHidden and AltStable.IsGameUIHidden()
    local list = { { id = "title", text = I.NameOf(spec), title = true } }
    local function add(id, text, why)
        list[#list + 1] = { id = id, text = text, disabled = why and true or nil, why = why }
    end
    add("link", "Link in chat", hidden and "Chat is hidden in presentation mode: copy it instead." or nil)
    add("GUILD", "Send to guild", not IsInGuild() and "You aren't in a guild." or nil)
    add("PARTY", "Send to party", not IsInGroup() and "You aren't in a group." or nil)
    add("RAID", "Send to raid", not IsInRaid() and "You aren't in a raid." or nil)
    if UnitIsPlayer("target") and not UnitIsUnit("target", "player") then
        add("target", "Whisper " .. (GetUnitName("target", false) or "your target"),
            not UnitIsFriend("player", "target") and "Whispers don't reach the other faction." or nil)
    end
    add("whisper", "Whisper to...")
    add("copy", "Copy the link")
    return list
end

function I.MenuPick(spec, id, targetName)
    if id == "link" then return I.Link(spec)
    elseif I.SENT_TO[id] then return I.Send(spec, id)
    elseif id == "target" then return targetName and I.Send(spec, "WHISPER", targetName)
    elseif id == "whisper" then return I.AskName(spec)
    elseif id == "copy" then return I.Copy(spec) end
end

-- The menu's entries and what a pick does, with the target as it is now: the
-- pick comes later. opts.show(list, onPick) puts it up (the search's own, which
-- closes with its window); AltStable.ShowMenu otherwise.
function I.OpenMenu(spec, opts)
    if not (spec and AltStable.ShowMenu) then return false end
    opts = opts or {}
    local targetName = UnitIsPlayer("target") and GetUnitName("target", false) or nil
    local list = I.MenuEntries(spec)
    local function pick(id) return I.MenuPick(spec, id, targetName) end
    if opts.show then return opts.show(list, pick) end
    return AltStable.ShowMenu(list, pick)
end

------------------------------------------------------------
-- The clicks and the hover
------------------------------------------------------------

-- The window an item sits in: its top frame, under UIParent or lifted off it
-- (LibShowcase lifts with SetParent(nil)). The sheet's views set no `window`
-- of their own; this one lets the sheet's close take their popup with it
-- (Items.Release, Codex review of #586).
local function WindowOf(f)
    local p = f.GetParent and f:GetParent()
    while p and p ~= UIParent do
        f = p
        p = f.GetParent and f:GetParent()
    end
    return f
end

-- A live slot is read when the player acts on it, and that item is kept for
-- the menu's pick that comes later: the stored link can be a piece swapped out
-- since the last scan, which waits for the equipment debounce, while the hover
-- already shows the new one (Codex review of #586). An empty slot keeps the
-- stored item, as the hover does.
local function Pinned(spec)
    if not (spec.unit and spec.slot) then return spec end
    local live = GetInventoryItemLink(spec.unit, spec.slot)
    if not NonEmpty(live) then return spec end
    return { link = live, owner = spec.owner, window = spec.window, focus = spec.focus }
end

-- The right button: the menu. Shift (CHATLINK): the link. Ctrl (DRESSUP): the
-- dressing room. Returns true when it took the click, so the view keeps its
-- own plain click (the search reveals the item; most do nothing).
function I.Click(owner, button, spec, opts)
    if not spec then return false end
    if owner then
        spec.owner = owner
        spec.window = spec.window or WindowOf(owner)
    end
    spec = Pinned(spec)
    if button == "RightButton" then
        if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
        I.OpenMenu(spec, opts)
        return true
    end
    if IsModifiedClick("CHATLINK") then I.Link(spec); return true end
    if IsModifiedClick("DRESSUP") then
        -- The dressing room is a child of UIParent: with the game UI hidden it
        -- would open unseen (Codex review of #585).
        if AltStable.IsGameUIHidden and AltStable.IsGameUIHidden() then
            I.Say(spec, "The dressing room is hidden in presentation mode.")
            return true
        end
        local link = LinkOf(spec)
        local dress = rawget(_G, "DressUpLink")
        if link and dress then pcall(dress, link) end
        return true
    end
    return false
end

-- The hint of a ShowTooltip hover, drawn by an item post-call: the client
-- rebuilds a tooltip from its item data (TOOLTIP_DATA_UPDATE), which clears
-- every line added after the setter, and the post-call runs on every build
-- (Codex review of #586). Only on GameTooltip while `hintFor` owns it: not
-- the comparison tooltips, not another view's hover. Warband draws its own,
-- under its counts (CellBreakdown).
-- `hintExtra`: a view's lines under the item, above the hint, redrawn with
-- it (the Armory's "No enchant", #534).
local hintFor, hintDrawn, hintExtra
local Draw
local function AddExtra(tt)
    for _, l in ipairs(hintExtra or {}) do tt:AddLine(l[1], l[2] or 1, l[3] or 1, l[4] or 1) end
end
local function HookHint()
    if I._hintHooked ~= nil then return end
    I._hintHooked = AltStable.HookItemTooltip and AltStable.HookItemTooltip(function(tt)
        if hintFor and tt == GameTooltip and tt:IsOwned(hintFor) then
            AddExtra(tt)
            I.AddHint(tt)
            hintDrawn = true
        end
    end) or false
end

-- The item's own tooltip on GameTooltip, owned by `owner`: the live slot, else
-- the best string (pcalled: a finicky string must never abort a hover). Not
-- shown, and no hint: the view adds its lines, then AddHint, then Show.
-- Returns whether the item drew anything, so the view can draw its own words.
function I.Tooltip(owner, spec, anchor)
    hintFor = nil
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    GameTooltip:ClearLines()      -- "drew anything" counts this item's lines only
    if not spec then return false end
    return Draw(spec)
end

Draw = function(spec)
    local drew = false
    if spec.unit and spec.slot then
        drew = pcall(GameTooltip.SetInventoryItem, GameTooltip, spec.unit, spec.slot)
               and (GameTooltip:NumLines() or 0) > 0
    end
    if not drew then
        local h = I.Hyperlink(spec)
        drew = h ~= nil and pcall(GameTooltip.SetHyperlink, GameTooltip, h)
               and (GameTooltip:NumLines() or 0) > 0
    end
    return drew
end

function I.AddHint(tt)
    tt = tt or GameTooltip
    tt:AddLine(I.HINT, 0.5, 0.5, 0.5)
end

-- The whole hover in one call, for a view with nothing to add: the item, or
-- when it drew nothing (not cached yet) the view's fallback lines ({ text, r,
-- g, b }), else its name in its quality's colour; then `extra` lines, if any,
-- and the hint (both by the post-call when the item drew, so a rebuild keeps
-- them).
function I.ShowTooltip(owner, spec, anchor, fallback, extra)
    if not spec then return false end
    HookHint()
    I.Tooltip(owner, nil, anchor)
    hintFor, hintDrawn, hintExtra = owner, false, extra
    local drew = Draw(spec)
    if not drew then
        if not (fallback and #fallback > 0) then
            local r, g, b = QualityColor(spec)
            fallback = { { I.NameOf(spec), r, g, b } }
        end
        for _, l in ipairs(fallback) do GameTooltip:AddLine(l[1], l[2] or 1, l[3] or 1, l[4] or 1) end
    end
    if not hintDrawn then
        AddExtra(GameTooltip)
        I.AddHint()
    end
    GameTooltip:Show()
    return true
end

I._test = { Popup = function() return pop end, STATUS_HOLD = STATUS_HOLD, SEND_WAIT = SEND_WAIT }
