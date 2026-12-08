----------------------------------------------------------------------------
-- /fp steps as gbank - the guild bank (#512)
--
-- What the Warband plugin would read is unmeasured on Forever. Recorded from
-- the moment the probe loads:
--   * the window and its data events, in order: GUILDBANKFRAME_OPENED /
--     _CLOSED, the interaction manager's GuildBanker SHOW / HIDE,
--     GUILDBANK_UPDATE_TABS, GUILDBANKBAGSLOTS_CHANGED, GUILDBANK_UPDATE_MONEY,
--     GUILDBANK_ITEM_LOCK_CHANGED, each with GetNumGuildBankTabs() and
--     GetCurrentGuildBankTab() at that moment;
--   * a read of the bank: C_GuildBank.IsGuildBankEnabled(), whether
--     GetGuildInfo's realm is empty, the tab count, and for each tab its
--     viewable / deposit / withdrawal flags, whether it has a name and an icon,
--     and its 98 slots: occupied, with a link, a readable count, secrets, and
--     the item total (item IDs and counts only; no tab or guild name is kept).
-- One step asks the server for a tab with QueryGuildBankTab, the call
-- Blizzard's own window makes when a tab is clicked, on the owner's click.
-- Results: the log, and AltStableProbeDB.gbank = { events = last 200,
-- reads = last 20 }. `/fp as gbank` reads the bank now.
----------------------------------------------------------------------------

local _, NS = ...
local Probe = NS.Probe

local function G(name) return rawget(_G, name) end
local Show, Secret = ForeverProbe.Show, ForeverProbe.IsSecret

local SLOTS = 98   -- MAX_GUILDBANK_SLOTS_PER_TAB, local in Blizzard_GuildBankUI
local KEEP_EVENTS, KEEP_READS = 200, 20
local seq = 0

local function DB()
    if type(AltStableProbeDB) ~= "table" then return nil end
    local gb = AltStableProbeDB.gbank
    if type(gb) ~= "table" then gb = {}; AltStableProbeDB.gbank = gb end
    gb.events = gb.events or {}
    gb.reads = gb.reads or {}
    return gb
end

local function Push(list, entry, keep)
    list[#list + 1] = entry
    while #list > keep do table.remove(list, 1) end
end

local function Now()
    local t = G("GetTime")
    return t and t() or 0
end

local function Call(name, ...)
    local fn = G(name)
    if type(fn) ~= "function" then return "absent" end
    local ok, a, b, c, d, e, f, g = pcall(fn, ...)
    if not ok then return "error " .. tostring(a) end
    return a, b, c, d, e, f, g
end

local function TabCounts()
    return ("tabs=%s current=%s"):format(Show((Call("GetNumGuildBankTabs"))), Show((Call("GetCurrentGuildBankTab"))))
end

local function Record(name, detail)
    seq = seq + 1
    local e = { n = seq, t = Now(), at = time(), name = name, detail = detail }
    local db = DB()
    if db then Push(db.events, e, KEEP_EVENTS) end
    Probe:Say(("[gbank] #%d %s %s"):format(seq, name, detail or ""))
    return e
end

-- One tab: its flags and slots. Item IDs and counts only.
local function ReadTab(tab)
    local r = { tab = tab }
    local name, icon, viewable, canDeposit, numWithdrawals, remaining = Call("GetGuildBankTabInfo", tab)
    r.name = name == nil and "nil" or (Secret(name) and "<secret>" or (type(name) == "string" and ("str" .. #name) or Show(name)))
    r.icon = Show(icon)
    r.viewable, r.canDeposit, r.numWithdrawals, r.remaining = Show(viewable), Show(canDeposit), Show(numWithdrawals), Show(remaining)
    local used, linked, counted, secrets, total, errors = 0, 0, 0, 0, 0, 0
    local items = {}
    for slot = 1, SLOTS do
        local ok, err = pcall(function()
            local link = G("GetGuildBankItemLink")(tab, slot)
            local texture, count, locked = G("GetGuildBankItemInfo")(tab, slot)
            if Secret(link) or Secret(count) or Secret(texture) then secrets = secrets + 1; return end
            if link or texture then used = used + 1 end
            if link then linked = linked + 1 end
            if type(count) == "number" and count > 0 then counted = counted + 1 end
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            if id and type(count) == "number" then
                items[id] = (items[id] or 0) + count
                total = total + count
            end
        end)
        if not ok then errors = errors + 1; r.lastError = tostring(err) end
    end
    r.used, r.linked, r.counted, r.secrets, r.total, r.errors = used, linked, counted, secrets, total, errors
    local ids = {}
    for id, n in pairs(items) do ids[#ids + 1] = id .. "x" .. n end
    table.sort(ids)
    r.items = table.concat(ids, ",")
    return r
end

local function TabLine(t)
    return ("tab %d: view=%s deposit=%s withdrawals=%s/%s name=%s icon=%s | slots used=%d linked=%d counted=%d "
            .. "secret=%d errors=%d items=%d"):format(t.tab, t.viewable, t.canDeposit, t.remaining, t.numWithdrawals,
            t.name, t.icon, t.used, t.linked, t.counted, t.secrets, t.errors, t.total)
end

local lastRead
local function Read(why)
    local r = { why = why, at = time(), t = Now(), tabs = {} }
    local gb = G("C_GuildBank")
    if gb and type(gb.IsGuildBankEnabled) == "function" then
        local ok, on = pcall(gb.IsGuildBankEnabled)
        r.enabled = ok and Show(on) or ("error " .. tostring(on))
    else
        r.enabled = "no C_GuildBank.IsGuildBankEnabled"
    end
    r.inGuild = Show((Call("IsInGuild")))
    local guildName, _, _, guildRealm = Call("GetGuildInfo", "player")
    r.guildName = guildName == nil and "nil" or (Secret(guildName) and "<secret>" or "yes")
    r.guildRealm = guildRealm == nil and "nil" or (Secret(guildRealm) and "<secret>" or (guildRealm == "" and "empty" or "set"))
    r.numTabs = Show((Call("GetNumGuildBankTabs")))
    r.current = Show((Call("GetCurrentGuildBankTab")))
    r.money = Show((Call("GetGuildBankMoney")))
    local n = Call("GetNumGuildBankTabs")
    if type(n) == "number" and not Secret(n) then
        for tab = 1, n do r.tabs[#r.tabs + 1] = ReadTab(tab) end
    end
    local db = DB()
    if db then Push(db.reads, r, KEEP_READS) end
    Probe:Say(("[gbank] read (%s): enabled=%s inGuild=%s guild=%s realm=%s tabs=%s current=%s money=%s"):format(
        why, r.enabled, r.inGuild, r.guildName, r.guildRealm, r.numTabs, r.current, r.money))
    for _, t in ipairs(r.tabs) do Probe:Say("[gbank]   " .. TabLine(t)) end
    lastRead = r
    return r
end

------------------------------------------------------------
-- Events, from load
------------------------------------------------------------

local GUILD_BANKER
do
    local enum = G("Enum")
    GUILD_BANKER = enum and enum.PlayerInteractionType and enum.PlayerInteractionType.GuildBanker
end

local last = {}   -- event name -> sequence number of its newest firing

local f = CreateFrame("Frame")
Probe:RegisterEvents(f, {
    "GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
    "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "GUILDBANK_UPDATE_TABS", "GUILDBANKBAGSLOTS_CHANGED",
    "GUILDBANK_UPDATE_MONEY", "GUILDBANK_ITEM_LOCK_CHANGED",
})
f:SetScript("OnEvent", function(_, event, a1)
    if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        if a1 ~= GUILD_BANKER then return end
        Record(event, "GuildBanker " .. TabCounts())
    else
        Record(event, TabCounts())
    end
    last[event] = seq
end)

------------------------------------------------------------
-- The command and the procedure
------------------------------------------------------------

Probe:Command("gbank", function() Read("by hand") end,
    "the guild bank (#512): reads every tab now (no request)")

-- Marks set as the step before a wait is left (PROBES.md pitfalls).
local mark = {}
local function Mark(key) return function() mark[key] = seq; mark[key .. "T"] = Now() end end

-- The first viewable tab that isn't the one shown, or nil.
local function OtherViewableTab()
    local n = Call("GetNumGuildBankTabs")
    local current = Call("GetCurrentGuildBankTab")
    if type(n) ~= "number" or Secret(n) then return nil end
    for tab = 1, n do
        local _, _, viewable = Call("GetGuildBankTabInfo", tab)
        if viewable == true and tab ~= current then return tab end
    end
    return nil
end

local queried   -- the tab QueryGuildBankTab was called for, and the counts before

Probe:Steps("gbank", {
    title = "Guild bank (#512)",
    rev = 2,
    { text = "Go to a guild vault, but don't open it yet. Best on the first visit to a guild bank "
          .. "since you logged in or reloaded. Your guild bank should have at least two tabs you can "
          .. "see, with something in them.\nPress Next." },
    -- GUILDBANKFRAME_OPENED never fired on 71309; the interaction manager's SHOW did.
    { text = "Open the guild bank. Don't click any tab.", event = "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
      leave = Mark("open") },
    { text = "Reading the bank at the open...", auto = true,
      run = function() local r = Read("at the open"); return true, r.numTabs, r.current end },
    { text = "Don't click anything for 5 seconds.",
      wait = function()
          if Now() - (mark.openT or 0) < 5 then return false, "waiting 5 s" end
          local r = Read("5 s after the open")
          return true, ("tabs=%s current=%s; UPDATE_TABS seen=%s BAGSLOTS seen=%s"):format(r.numTabs, r.current,
              tostring((last.GUILDBANK_UPDATE_TABS or 0) > (mark.open or 0)),
              tostring((last.GUILDBANKBAGSLOTS_CHANGED or 0) > (mark.open or 0)))
      end, timeout = 30, screenshot = "guild bank open" },
    { text = "Press Run: the probe asks the server for ANOTHER tab you can see (QueryGuildBankTab), "
          .. "the call Blizzard's window makes when you click a tab. Don't click anything in the "
          .. "window yourself.",
      button = "Run",
      run = function()
          local tab = OtherViewableTab()
          if not tab then return false, "no other viewable tab" end
          local before = Read("before QueryGuildBankTab(" .. tab .. ")")
          queried = { tab = tab, n = seq, t = Now(), before = before.tabs[tab] and before.tabs[tab].used }
          Record("QueryGuildBankTab", "tab " .. tab)
          G("QueryGuildBankTab")(tab)
          return true, "asked for tab " .. tab
      end },
    { text = "Waiting for the tab to arrive (GUILDBANKBAGSLOTS_CHANGED)...",
      wait = function()
          if not queried then return false, "nothing asked" end
          if (last.GUILDBANKBAGSLOTS_CHANGED or 0) <= queried.n then return false, "no answer yet" end
          if Now() - queried.t < 1 then return false, "settling" end
          local r = Read("after QueryGuildBankTab(" .. queried.tab .. ")")
          local t = r.tabs[queried.tab]
          return true, ("tab %d: used before=%s after=%s; current tab now %s"):format(queried.tab,
              tostring(queried.before), tostring(t and t.used), r.current)
      end, timeout = 20 },
    { text = "Look at the guild bank window: does it still show the tab it showed before (the probe's "
          .. "request didn't switch it)?", ask = true, screenshot = "after the probe's tab request" },
    { text = "Now click each other tab you can see in the window, one at a time, then press Next.",
      leave = function() Read("after clicking every tab") end },
    { text = "Close the guild bank.", event = "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" },
    { text = "Reading the bank with the window closed: is the data still there?", auto = true,
      run = function() local r = Read("after the close"); return true, r.numTabs, r.current end },
    { text = "Done. /reload so the results are saved.", reload = true },
})

