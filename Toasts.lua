------------------------------------------------------------
-- AltStable Toasts
-- Shows ONE aggregate notification whenever any tracked
-- profession cooldown has become ready since the last time
-- we notified about it, at login and during play (#627).
-- The toast sits above the chat, dressed as the portrait
-- countdown (AutoCapture.lua) and Blizzard's world-refresh
-- toast are. It auto-dismisses after TOAST_DURATION seconds,
-- and closes immediately on click. Alt+drag moves it, with the
-- portrait countdown, which shares its place; Alt+right-click
-- puts both back above the chat (#759).
--
-- Config keys (in AltStableConfig):
--   toastsEnabled       : boolean (master toggle, default true)
--   toastProfessions    : { Tailoring=true, Alchemy=true, ... }
--   toastsShown         : { [notifyKey]=expiryTimestamp }  (persistent)
--   toastScale          : its size, 0.7 to 1.5 (nil: 1)
--   toastRemindMinutes  : also this long before one is ready (nil, 0: never)
--   toastsReminded      : { ["guid:cdKey"]=expiryTimestamp }, those reminded of
--   portraitToastPos    : where the player put it (AutoCapture.lua)
--
-- A "notifyKey" is "guid:cdKey:expiry" — same as before, but
-- now persisted across sessions so a CD that has already been
-- announced once is never announced again, no matter how many
-- times you log between alts. The same cooldown re-read a few
-- seconds off (a sync, a reading) counts as announced too.
------------------------------------------------------------

AltStable = AltStable or {}

------------------------------------------------------------
-- Constants
------------------------------------------------------------

local TOAST_DURATION    = 10      -- seconds the toast stays visible
local TOAST_FADE_TIME   = 1       -- seconds to fade out
local TOAST_WIDTH       = 300     -- the portrait toast's box and icon (AutoCapture.lua)
local TOAST_ONE_LINE_H  = 52
local TOAST_LINE_H      = 14
local TOAST_ICON        = 24
local TOAST_ICON_GAP    = 6
local TOAST_MAX_LINES   = 8       -- more than this ends in "and n more"
local NOTIFIED_TTL      = 7*24*3600   -- prune persisted entries older than 7 days
local SAME_COOLDOWN     = 300     -- two expiries this close are one cooldown (the shortest is 10 min)

------------------------------------------------------------
-- Craft cooldowns are dynamic cd_<prof>@<label> fields on each character record
-- (written generically by the Professions plugin), so there's no fixed list to
-- mirror here — ScanCooldowns discovers them directly.
------------------------------------------------------------

------------------------------------------------------------
-- Helpers
------------------------------------------------------------

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable]|r " .. msg)
end

local function IsToastEnabled(profKey)
    AltStableConfig = AltStableConfig or {}
    if AltStableConfig.toastsEnabled == false then return false end
    local profs = AltStableConfig.toastProfessions
    if not profs then return true end
    if profs[profKey] == false then return false end
    return true
end

local CLASS_COLORS = {
    WARRIOR = "ffc69b6d", PALADIN = "fff48cba", HUNTER  = "ffaad372",
    ROGUE   = "fffff468", PRIEST  = "ffffffff", SHAMAN  = "ff0070dd",
    MAGE    = "ff3fc7eb", WARLOCK = "ff8788ee", DRUID   = "ffff7c0a",
}

local PROF_ICONS = {
    Tailoring     = "Interface/Icons/Trade_Tailoring",
    Alchemy       = "Interface/Icons/Trade_Alchemy",
    Leatherworking = "Interface/Icons/Trade_LeatherWorking",   -- the Salt Shaker (#460)
}

------------------------------------------------------------
-- Persistent notified-set management
-- Stored as  AltStableConfig.toastsShown[key] = expiry
-- We keep the expiry as the value (not just `true`) so we
-- can GC entries whose expiry is far in the past.
------------------------------------------------------------

local function GetShownSet()
    AltStableConfig = AltStableConfig or {}
    AltStableConfig.toastsShown = AltStableConfig.toastsShown or {}
    return AltStableConfig.toastsShown
end

local function PruneShownSet()
    local set = GetShownSet()
    -- SAME_COOLDOWN longer than a cooldown can toast: a record moved later by a
    -- sync outlives the announced one by that much (Codex on #753).
    local cutoff = time() - NOTIFIED_TTL - SAME_COOLDOWN
    local pruned = false
    for k, expiry in pairs(set) do
        if type(expiry) ~= "number" or expiry < cutoff then
            set[k] = nil
            pruned = true
        end
    end
    -- Written through a local alias, which the config-write lint cannot see,
    -- so report it by hand.
    if pruned then AltStable.OnConfigChanged("toastsShown") end
end

------------------------------------------------------------
-- Aggregate toast frame (built lazily, reused for each toast)
------------------------------------------------------------

local toastFrame
local toastLines = {}   -- reusable FontStrings for list entries

AltStable._test = AltStable._test or {}
AltStable._test.ToastFrame = function() return toastFrame end
AltStable._test.ToastLine  = function(i) return toastLines and toastLines[i] end

local function ToastScale()
    local s = tonumber(AltStableConfig and AltStableConfig.toastScale) or 1
    return math.max(0.7, math.min(1.5, s))
end

local BOX_REACH = (TOAST_ONE_LINE_H - TOAST_ICON) / 2   -- the box reaches this far past its icon
local OVER_PORTRAIT = BOX_REACH + 6                     -- its box's bottom, above the portrait's icon

-- The toast's size on screen, against UIParent's: they differ from its own scale
-- while the sample is lifted off UIParent, for a hidden game UI.
local function UIScale(f) return f:GetParent() and 1 or UIParent:GetEffectiveScale() end

-- Out from under the hidden game UI (the showcase), or back.
local function Lift(f, state)
    if AltStable.LiftAboveHiddenUI then AltStable.LiftAboveHiddenUI(f, state) end
end

local placedAt, dragging
local StartFade

local function Unfade(f)
    if f._fadeTimer then f._fadeTimer:Cancel(); f._fadeTimer = nil end
    if f.fadeGroup:IsPlaying() then f.fadeGroup:Stop() end
    f:SetAlpha(1)
end

-- Where the player put the toasts, or nil for above the chat. Both go there.
local function SavePlace(pos)
    AltStable.SetConfigValue("portraitToastPos", pos)
    if AltStable.PlacePortraitToast then AltStable.PlacePortraitToast() end
    placedAt = nil      -- StartMoving re-anchored it: put it where it was saved
    AltStable.PlaceCooldownToast()
end

-- It stays while it is dragged, and starts its time over once dropped.
local function DragStart(f)
    if not IsAltKeyDown() then return end
    dragging = true
    Unfade(f)
    f:StartMoving()
end
local function DragStop(f)
    if not dragging then return end
    dragging = nil
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)      -- ours to keep, not the client's layout cache
    -- Its icon's bottom left, against UIParent's: what the portrait toast saves.
    local scale = f:GetScale() / UIScale(f)
    local x, y = f.badge:GetLeft(), f.badge:GetBottom()
    if x and y then
        x, y = x * scale, y * scale
        -- Over the portrait toast: that one goes under where this was dropped.
        if AltStable.PortraitToastIcon and AltStable.PortraitToastIcon() then
            y = y - TOAST_ICON - OVER_PORTRAIT - BOX_REACH * scale
        end
        SavePlace({ x = math.max(0, math.floor(x + 0.5)), y = math.max(0, math.floor(y + 0.5)) })
    end
    if f:IsShown() then StartFade(f) end
end

local function BuildToastFrame()
    if toastFrame then return toastFrame end

    local f = CreateFrame("Frame", "AltStableAggregateToast", UIParent, "BackdropTemplate")
    f:SetSize(TOAST_WIDTH, TOAST_ONE_LINE_H)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(2)
    f:SetClampedToScreen(true)
    f:SetClampRectInsets(-(TOAST_ICON + TOAST_ICON_GAP), 0, 0, 0)   -- its icon too
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", DragStart)
    f:SetScript("OnDragStop", DragStop)
    -- The material, or the tooltip backdrop it has always had.
    --
    -- The toast animates its ALPHA from 1 to 0 and back, and every region the
    -- material makes belongs to this frame or to a child of it, so the whole
    -- thing fades together - nothing here opts out of parent alpha. There is no
    -- translation animation and no ADD-blended layer in Glass.Apply; the ADD
    -- highlights live in Glass.Bar and Glass.Sheen, which this addon does not
    -- call.
    if not (AltStable.SkinWindow and AltStable.SkinWindow(f, "small")) then
        f:SetBackdrop({
            bgFile   = "Interface/Tooltips/UI-Tooltip-Background",
            edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        f:SetBackdropColor(0.08, 0.08, 0.12, 0.95)
        f:SetBackdropBorderColor(0.4, 0.4, 0.5, 0.9)
    end

    -- The icon, on its own pill left of the box, as the portrait toast's. Part of
    -- this toast (a child), so it fades and hides with it.
    local badge = CreateFrame("Frame", nil, f)
    badge:SetSize(TOAST_ICON, TOAST_ICON)
    badge:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", -TOAST_ICON_GAP, (TOAST_ONE_LINE_H - TOAST_ICON) / 2)
    badge:SetFrameLevel((f:GetFrameLevel() or 0) + 2)   -- the pill goes one level under it
    if not (AltStable.SkinPill and AltStable.SkinPill(badge, { highlight = false })) then
        local bg = badge:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.08, 0.08, 0.1, 0.85)
    end
    f.badge = badge

    -- Changes per call, by the professions listed.
    local icon = badge:CreateTexture(nil, "OVERLAY")
    icon:SetSize(16, 16)
    icon:SetPoint("CENTER")
    icon:SetTexture("Interface/Icons/INV_Misc_PocketWatch_01")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.icon = icon

    local title = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    title:SetPoint("TOPLEFT", 10, -9)
    title:SetPoint("RIGHT", f, "RIGHT", -28, 0)
    title:SetJustifyH("LEFT")
    AltStable.SkinText(title)
    f.title = title

    -- Close button (clickable X)
    -- ABOVE the rim. The material puts its rim on a child frame at host + 10,
    -- and this button defaults to host + 1 while being anchored 2px OUTSIDE the
    -- frame - which is exactly where the rim art is opaque. Under the old
    -- tooltip border nothing covered it; under glass the rim line was drawn
    -- straight across the X.
    f.closeBtn = nil
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetFrameLevel((f:GetFrameLevel() or 0) + 12)
    close:SetSize(24, 24)
    f.closeBtn = close
    close:SetPoint("TOPRIGHT", 2, 2)
    close:SetScript("OnClick", function()
        if AltStable.DismissToast then AltStable.DismissToast() end
    end)
    f.close = close

    -- Whole frame also clickable
    f:EnableMouse(true)
    f:SetScript("OnMouseDown", function(self, button)
        if IsAltKeyDown() then      -- a drag, or put back above the chat
            if button == "RightButton" then SavePlace(nil) end
        elseif button == "LeftButton" then
            if AltStable.DismissToast then AltStable.DismissToast() end
        end
    end)
    f:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Click to close.", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("Alt+drag to move it; Alt+right-click to put it back.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    -- Hidden with the interface mid-drag: the release may never be reported.
    f:SetScript("OnHide", function(self)
        DragStop(self)
        Lift(self, false)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)

    -- Fade-out animation
    local ag = f:CreateAnimationGroup()
    local fadeOut = ag:CreateAnimation("Alpha")
    fadeOut:SetFromAlpha(1)
    fadeOut:SetToAlpha(0)
    fadeOut:SetDuration(TOAST_FADE_TIME)
    fadeOut:SetSmoothing("OUT")
    ag:SetScript("OnFinished", function()
        f:Hide()
        f:SetAlpha(1)
        f.list = nil
    end)
    f.fadeGroup = ag

    f:Hide()
    toastFrame = f
    return f
end

local function GetToastLine(index, parent)
    if toastLines[index] then return toastLines[index] end
    local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    fs:SetJustifyH("LEFT")
    -- These are the lines the denser popup body exists to protect - the
    -- class-coloured name and the cooldown, the one thing the toast is for -
    -- and they were the only text on it NOT given a shadow. The header above
    -- them had one, which is the wrong way round: the header is static and
    -- these are what you actually read.
    --
    -- Here rather than at each use, because the lines are pooled and created
    -- once.
    AltStable.SkinText(fs)
    toastLines[index] = fs
    return fs
end

------------------------------------------------------------
-- Dismiss / show
------------------------------------------------------------

function AltStable.DismissToast()
    if toastFrame and toastFrame:IsShown() then
        Unfade(toastFrame)
        toastFrame:Hide()
        toastFrame.list = nil
    end
end

-- Above the chat, where Blizzard's own toasts appear, or where the player moved
-- the portrait toast: that toast's rule (AutoCapture.lua), so the two agree.
-- While it is up, this one goes above it. AutoCapture calls this again when its
-- toast comes, goes or moves. Offsets are in the toast's own scale.
function AltStable.PlaceCooldownToast()
    local f = toastFrame
    if not f or dragging or not (f:IsShown() or f._placing) then return end
    local scale = ToastScale()
    local rel, relPoint, x, y
    local portrait = AltStable.PortraitToastIcon and AltStable.PortraitToastIcon()
    if portrait then
        rel, relPoint, x, y = portrait, "TOPLEFT", 0, OVER_PORTRAIT + BOX_REACH * scale
    elseif AltStable.ChatToastAnchor then
        rel, relPoint, x, y = AltStable.ChatToastAnchor()
    else
        rel, relPoint, x, y = UIParent, "BOTTOMLEFT", 20, 220
    end
    local own = scale * UIScale(f)
    -- The parent too: lifted or dropped, its scale changed under this one's feet.
    local key = tostring(f:GetParent()) .. tostring(rel) .. relPoint .. x .. "," .. y .. "," .. own
    if placedAt == key then return end
    placedAt = key
    f:SetScale(own)
    f:ClearAllPoints()
    f:SetPoint("BOTTOMLEFT", rel, relPoint, x / scale + TOAST_ICON + TOAST_ICON_GAP, y / scale - BOX_REACH)
end

function StartFade(f)
    Unfade(f)
    f._fadeTimer = C_Timer.NewTimer(TOAST_DURATION, function()
        f._fadeTimer = nil
        if f:IsShown() and not dragging then
            f.fadeGroup:Play()
        end
    end)
end

-- readyList = { { charName, charClass, cdName, profKey, key, soon }, ... }; key
-- is "guid:cdKey", and soon the minutes left on a reminder, nil when ready.
function AltStable.ShowAggregateToast(readyList)
    if not readyList or #readyList == 0 then return end

    local f = BuildToastFrame()

    -- One that comes up while the toast is still there joins the list, at the top:
    -- a full toast names only its first lines (Codex on #753).
    -- A cooldown's new line replaces its old one: ready now, reminded of before.
    if f:IsShown() and f.list and not f.list.sample then
        local all, new = {}, {}
        for _, r in ipairs(readyList) do
            all[#all + 1] = r
            if r.key then new[r.key] = true end
        end
        for _, r in ipairs(f.list) do
            if not new[r.key or false] then all[#all + 1] = r end
        end
        readyList = all
    end

    -- Title
    local n, soon = #readyList, 0
    for _, r in ipairs(readyList) do if r.soon then soon = soon + 1 end end
    if soon > 0 and soon < n then
        f.title:SetText(("Cooldowns: %d ready, %d soon"):format(n - soon, soon))
    else
        f.title:SetText((n == 1 and "Cooldown ready" or n .. " cooldowns ready") .. (soon > 0 and " soon" or ""))
    end

    -- Icon: single-profession → prof icon; mixed → pocket watch
    local seenProfs = {}
    for _, r in ipairs(readyList) do seenProfs[r.profKey or ""] = true end
    local profCount = 0
    local singleProf
    for k in pairs(seenProfs) do profCount = profCount + 1; singleProf = k end
    if profCount == 1 and PROF_ICONS[singleProf] then
        f.icon:SetTexture(PROF_ICONS[singleProf])
    else
        f.icon:SetTexture("Interface/Icons/INV_Misc_PocketWatch_01")
    end

    -- Layout lines
    for _, fs in ipairs(toastLines) do fs:Hide(); fs:SetText("") end

    local lines = {}
    for i, r in ipairs(readyList) do
        if i == TOAST_MAX_LINES and n > TOAST_MAX_LINES then
            lines[i] = ("and %d more"):format(n - i + 1)
            break
        end
        local color = CLASS_COLORS[r.charClass or ""] or "ffffffff"
        lines[i] = string.format("|c%s%s|r  —  %s", color, r.charName, r.cdName)
            .. (r.soon and (", in %d min"):format(r.soon) or "")
    end
    for i, text in ipairs(lines) do
        local fs = GetToastLine(i, f)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT",  f.title, "BOTTOMLEFT", 0, -3 - (i - 1) * TOAST_LINE_H)
        fs:SetPoint("RIGHT", f, "RIGHT", -10, 0)
        fs:SetText(text)
        fs:Show()
    end

    -- It grows upwards: its bottom stays by the chat.
    f:SetSize(TOAST_WIDTH, TOAST_ONE_LINE_H + (#lines - 1) * TOAST_LINE_H)
    f._placing = true
    AltStable.PlaceCooldownToast()
    f._placing = nil
    f:Show()
    f.list = readyList

    StartFade(f)
end

-- For Options: something to look at while sizing it, and to drag. A real toast
-- that is up serves as well. Options is often open with the game UI hidden.
function AltStable.ShowToastSample()
    local f = BuildToastFrame()
    if AltStable.IsGameUIHidden then Lift(f, AltStable.IsGameUIHidden()) end
    if f:IsShown() and f.list and not f.list.sample then
        AltStable.PlaceCooldownToast()
        StartFade(f)
        return
    end
    AltStable.ShowAggregateToast({ sample = true, {
        charName = UnitName("player") or "You", charClass = select(2, UnitClass("player")),
        cdName = "Mooncloth (sample)", profKey = "Tailoring",
    } })
end

-- For a portrait capture: hiding the game UI doesn't hide a lifted one.
function AltStable.CloseLiftedToast()
    if toastFrame and not toastFrame:GetParent() then AltStable.DismissToast() end
end

------------------------------------------------------------
-- Cooldown scanner
-- Collects every character (own AND synced accounts) that has
-- a newly-ready CD, and raises a single aggregate toast.
------------------------------------------------------------

-- Every recorded cooldown the player wants toasts for: fn(guid, char, key,
-- profKey, label, expiry).
local function EachCooldown(fn)
    for guid, char in pairs(AltStableDB or {}) do
        -- #680: no toast for another ruleset's character with the switch on.
        if type(char) == "table" and char.name
           and not (AltStable.IsCharacterOnOtherRuleset and AltStable.IsCharacterOnOtherRuleset(guid, char)) then
            -- Discover cooldowns directly from the character's dynamic
            -- cd_<prof>@<label> fields. A present field means the character has
            -- that profession and cast the recipe; once its expiry has passed the
            -- craft is ready to run again.
            for k, v in pairs(char) do
                if type(k) == "string" then
                    local profKey, label = k:match("^cd_(.-)@(.+)$")
                    local expiry = label and tonumber(v)
                    if profKey and expiry and expiry > 0
                    and IsToastEnabled(profKey)
                    -- The Cooldowns view's rule: a record it doesn't believe
                    -- (a talent reset since, a Shaker under its skill) says
                    -- nothing here either (Codex review of #559).
                    and not (AltStable.Cooldowns and not AltStable.Cooldowns.Believed(char, k)) then
                        fn(guid, char, k, profKey, label, expiry)
                    end
                end
            end
        end
    end
end

-- What this session's looks have found: [guid:cdKey] = expiry, nil before the
-- first one.
local sighted
-- Those cast this session with less time than the reminder's: none until a relog.
local short = {}

local function Same(a, b) return a ~= nil and math.abs(a - b) <= SAME_COOLDOWN end

-- The reminders due (#759), added to `list`. Once for each cooldown.
local function AddReminders(list, now)
    local lead = (tonumber(AltStableConfig.toastRemindMinutes) or 0) * 60
    local set = AltStableConfig.toastsReminded or {}
    local seen, changed = {}, false
    for base, expiry in pairs(set) do
        -- Kept that much longer: the same one re-read a little later is no new one.
        if type(expiry) ~= "number" or expiry <= now - SAME_COOLDOWN then set[base] = nil; changed = true end
    end
    EachCooldown(function(guid, char, k, profKey, label, expiry)
        if expiry <= now then return end
        local base, left = guid .. ":" .. k, expiry - now
        seen[base] = expiry
        if left > lead or Same(set[base], expiry) or Same(short[base], expiry) then return end
        -- One that shows up during play already this close was just cast, and is
        -- shorter than the reminder: nothing to remind of.
        if sighted and not Same(sighted[base], expiry) then short[base] = expiry; return end
        set[base], changed = expiry, true
        list[#list + 1] = {
            charName = char.name, charClass = char.class or "WARRIOR", cdName = label, profKey = profKey,
            key = base, soon = math.ceil(left / 60),
        }
    end)
    sighted = seen
    if changed then AltStable.SetConfigValue("toastsReminded", set) end
end

local function ScanCooldowns()
    AltStableDB = AltStableDB or {}
    AltStableConfig = AltStableConfig or {}

    if AltStableConfig.toastsEnabled == false then return end

    PruneShownSet()
    local shown = GetShownSet()
    local now   = time()

    -- The latest expiry announced for each character's cooldown.
    local announced = {}
    for key, expiry in pairs(shown) do
        local base = key:match("^(.*):[^:]*$")
        if base and expiry > (announced[base] or 0) then announced[base] = expiry end
    end

    local ready          = {}
    local newlyNotified  = {}

    EachCooldown(function(guid, char, k, profKey, label, expiry)
        -- Ready within the last NOTIFIED_TTL only. The field itself stays (the
        -- grid shows "Ready!"), but the shown-set forgets an entry after
        -- NOTIFIED_TTL - without this bound, a cooldown that came up weeks ago
        -- toasted again at every login (review of #132).
        if expiry > now or expiry <= now - NOTIFIED_TTL then return end
        local base = guid .. ":" .. k
        if announced[base] and expiry <= announced[base] + SAME_COOLDOWN then return end
        table.insert(ready, {
            charName  = char.name,
            charClass = char.class or "WARRIOR",
            cdName    = label,
            profKey   = profKey,
            key       = base,
        })
        newlyNotified[base .. ":" .. expiry] = expiry
    end)

    AddReminders(ready, now)

    if #ready > 0 then
        table.sort(ready, function(a, b)
            if (a.soon == nil) ~= (b.soon == nil) then return a.soon == nil end
            if a.charName ~= b.charName then return a.charName < b.charName end
            return a.cdName < b.cdName
        end)
        AltStable.ShowAggregateToast(ready)
        if next(newlyNotified) then
            for k, v in pairs(newlyNotified) do shown[k] = v end
            AltStable.OnConfigChanged("toastsShown")
        end
    end
end

-- Expose for manual testing / debug
AltStable.ScanCooldowns = ScanCooldowns
AltStable.IsToastEnabled = IsToastEnabled   -- the Cooldowns view's note (#543)

------------------------------------------------------------
-- When to scan
--
-- Once shortly after login, then during play (#627): at the next expiry it
-- knows of, and at least every RECHECK seconds. That look is what finds a
-- cooldown cast, synced or switched on since, with no hook in each of the
-- places that write one. What was announced is remembered, so looking again
-- never repeats a toast.
--
-- A toast nobody would see waits: for the end of combat, and for the interface
-- to be back (Alt+Z, the showcase). Nothing is marked as announced meanwhile.
--
-- The 15-second login delay gives the AltStable sync protocol a
-- chance to finish pulling fresh data from whitelisted
-- accounts before we build the toast, so cooldowns on alts
-- from your other account show up in the same single toast.
------------------------------------------------------------

local LOGIN_SCAN_DELAY = 15      -- seconds after PLAYER_LOGIN
local RECHECK          = 60
local HIDDEN_RETRY     = 5
local AFTER_COMBAT     = 2

local timer, waitingForCombat
local Watch

local function WatchIn(delay)
    if timer then timer:Cancel() end
    timer = C_Timer.NewTimer(delay, function()
        timer = nil
        Watch()
    end)
end

function Watch()
    if InCombatLockdown and InCombatLockdown() then
        waitingForCombat = true
        return
    end
    waitingForCombat = nil
    if UIParent and not UIParent:IsShown() then return WatchIn(HIDDEN_RETRY) end
    ScanCooldowns()
    local now, delay = time(), RECHECK
    EachCooldown(function(_, _, _, _, _, expiry)
        if expiry > now then delay = math.min(delay, expiry - now + 1) end
    end)
    WatchIn(delay)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        sighted, short = nil, {}
        WatchIn(LOGIN_SCAN_DELAY)
    elseif waitingForCombat then
        waitingForCombat = nil
        WatchIn(AFTER_COMBAT)
    end
end)
AltStable._test.toastEvents = events
