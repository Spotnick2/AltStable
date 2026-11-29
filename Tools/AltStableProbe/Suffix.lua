----------------------------------------------------------------------------
-- /fp steps as suffix - random-suffix items in the Warband tab (#578, PR #583)
--
-- The plan's in-game acceptance, measured rather than eyeballed:
--   * for every suffixed item in the bags (and the bank, when open): its link,
--     the plugin's key and item string, what GetItemInfo answers for that
--     string (name, link) beside the base item's;
--   * the real slot's tooltip (C_TooltipInfo.GetBagItem) beside the item
--     string's (C_TooltipInfo.GetHyperlink), line by line: damage, DPS and
--     stats must match, or the key needs more than the bonus IDs;
--   * every copy's full item string, so two copies of one suffix from
--     different sources can be compared field by field;
--   * what the plugin stored (bagsV / bankV).
----------------------------------------------------------------------------

local _, NS = ...
local Probe = NS.Probe
local Show = ForeverProbe.Show

local function Out(s) Probe:Say(("[suffix %s] %s"):format(date("%H:%M:%S"), tostring(s))) end

local function Warband()
    for _, p in ipairs(AltStable and AltStable.plugins or {}) do
        if p.id == "warband" then return p._test end
    end
end

local function Lines(data)
    local out = {}
    for i, l in ipairs(type(data) == "table" and data.lines or {}) do
        out[i] = Show(l.leftText) .. " || " .. Show(l.rightText)
    end
    return out
end

-- A comparison only counts with lines on both sides: a lookup that threw or
-- answered nothing is INCONCLUSIVE, never "0 differ" (Codex review of #583).
local function Compare(tag, bag, slot, itemString)
    local okA, real = pcall(C_TooltipInfo.GetBagItem, bag, slot)
    local okB, built = pcall(C_TooltipInfo.GetHyperlink, itemString)
    local a, b = Lines(okA and real), Lines(okB and built)
    if not okA or not okB or #a == 0 or #b == 0 then
        local why = ("%s TIP INCONCLUSIVE real=%s (%d lines) built=%s (%d lines)"):format(tag,
            okA and Show(type(real)) or ("error " .. tostring(real)), #a,
            okB and Show(type(built)) or ("error " .. tostring(built)), #b)
        Out(why)
        return why
    end
    local diff = 0
    for i = 1, math.max(#a, #b) do
        if a[i] ~= b[i] then
            diff = diff + 1
            Out(("%s TIP line %d real=%s built=%s"):format(tag, i, tostring(a[i]), tostring(b[i])))
        end
    end
    local verdict = ("%s TIP %d real lines, %d built, %d differ"):format(tag, #a, #b, diff)
    Out(verdict)
    return verdict
end

local function ReadSet(label, bags)
    local T = Warband()
    if not T or not T.VariantKey then return "the Warband plugin (#578 build) isn't loaded" end
    local found, results = 0, {}
    for _, bag in ipairs(bags or {}) do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local link = C_Container.GetContainerItemLink(bag, slot)
            local key, readable = T.VariantKey(link)
            if key then
                found = found + 1
                local s = T.VariantItemString(key)
                local name, built = C_Item.GetItemInfo(s)
                local id = tonumber(key:match("^(%d+)"))
                local base = C_Item.GetItemInfo(id)
                local raw = type(link) == "string" and link:match("item:([^|]+)") or "?"
                local tag = ("%s %d/%d"):format(label, bag, slot)
                Out(("%s ITEM link=%s raw=%s key=%s string=%s"):format(tag, Show(link), raw, key, s))
                Out(("%s NAME string=%s base=%s link=%s"):format(tag, Show(name), Show(base), Show(built)))
                results[#results + 1] = Compare(tag, bag, slot, s)
            elseif link and not readable then
                Out(("%s %d/%d UNREADABLE link=%s"):format(label, bag, slot, Show(link)))
            end
        end
    end
    local db = AltStableWarbandDB and AltStableWarbandDB[UnitGUID("player")]
    local section = label == "bank" and "bank" or "bags"
    local v = db and T.VariantsOf(db, section)
    local stored = {}
    for k, n in pairs(v or {}) do stored[#stored + 1] = k .. "=" .. n end
    table.sort(stored)
    Out(("%s STORED %s: %s"):format(label, section, v and table.concat(stored, " ") or "unknown (nil)"))
    if found == 0 then
        local none = ("INCONCLUSIVE: no suffixed item in the %s. Put one there and Run again."):format(label)
        Out(none)
        return none
    end
    return ("%d suffixed in the %s; %s"):format(found, label, table.concat(results, "; "))
end

local function ReadBags() return ReadSet("bags", AltStable.API.GetCarriedBagIDs()) end
local function ReadBank() return ReadSet("bank", AltStable.API.GetCharacterBankTabIDs()) end

Probe:Command("suffix", function() ReadBags() end, "log the suffixed items in the bags (#578)")

Probe:Steps("suffix", {
    title = "Random-suffix items in the Warband tab (#578)",
    rev = 2,
    { text = "Carry at least one green item with a suffix (\"of the Monkey\", \"of Healing\") in your bags. "
          .. "Two copies of the same suffix from different sources would be ideal, but one is fine. "
          .. "Press Run. If it says INCONCLUSIVE, fix what it names and Run again.",
      button = "Read bags", run = function() return ReadBags() end },
    { text = "BANK: open your bank (a suffixed item inside helps), then press Run with it open. "
          .. "(Skip if there's no bank nearby.)",
      button = "Read bank", run = function() return ReadBank() end },
    { text = "Open AltStable's Warband Bank tab and find that item. Is it its own slot, and does its "
          .. "tooltip name the suffix and show the same stats as in your bags?", ask = true },
    { text = "Shift-click that slot into the chat box. Does the link name the suffix?", ask = true },
    { text = "Done. Press Finish, then /reload so the log is saved.", reload = true },
})
