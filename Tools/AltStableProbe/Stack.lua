------------------------------------------------------------
-- /fp steps as stack - what draws over the drawer (#597).
-- With the character window's drawer out, record the strata and frame level
-- of the window, the drawer (its clip frame and the sheet), RestedXP's arrow
-- and the frame titled "Active Targets", with each one's parents, so the fix
-- is chosen from what they are rather than guessed.
------------------------------------------------------------

local _, NS = ...
local Probe = NS.Probe

local function Name(f)
    if not f then return "nil" end
    local n = f.GetName and f:GetName()
    if n then return n end
    local p = f.GetParent and f:GetParent()
    return "anon<" .. ((p and p.GetName and p:GetName()) or "?") .. ">"
end

local function One(f)
    if not f then return "nil" end
    local ok, s = pcall(function()
        return string.format("%s strata=%s level=%d toplevel=%s shown=%s",
            Name(f), tostring(f:GetFrameStrata()), f:GetFrameLevel() or -1,
            tostring(f.IsToplevel and f:IsToplevel()), tostring(f:IsVisible()))
    end)
    return ok and s or ("error: " .. tostring(s))
end

-- The frame and its parents, up to UIParent or nothing.
local function Chain(f)
    local out, guard = {}, 0
    while f and guard < 8 do
        out[#out + 1] = One(f)
        if f == UIParent then break end
        f = f.GetParent and f:GetParent()
        guard = guard + 1
    end
    if not f then out[#out + 1] = "(no parent)" end
    return table.concat(out, "  <  ")
end

-- The frame whose own text says "Active Targets" (its name is unknown).
local function FindTitled(text)
    local f = EnumerateFrames()
    while f do
        local ok, regions = pcall(function() return { f:GetRegions() } end)
        if ok then
            for _, r in ipairs(regions) do
                if r.GetText and r:GetObjectType() == "FontString" then
                    local okT, t = pcall(r.GetText, r)
                    if okT and t == text then return f end
                end
            end
        end
        f = EnumerateFrames(f)
    end
end

-- The lowest and highest frame level among a frame's descendants: do they
-- follow it when its level changes?
local function Spread(f)
    local lo, hi, n = math.huge, -1, 0
    local function Walk(x, depth)
        for _, c in ipairs({ x:GetChildren() }) do
            local l = c:GetFrameLevel() or 0
            if l < lo then lo = l end
            if l > hi then hi = l end
            n = n + 1
            if depth < 6 then Walk(c, depth + 1) end
        end
    end
    if f then Walk(f, 1) end
    return string.format("%d descendants, levels %s..%s", n, n > 0 and lo or "-", n > 0 and hi or "-")
end

local function Read()
    local sheet = _G["AltStableSheet"]
    local lines = {
        "window: " .. Chain(_G["CharacterFrame"]),
        "sheet: " .. Chain(sheet),
        "sheet's contents: " .. Spread(sheet),
        "arrow: " .. Chain(_G["RXPG_ARROW"]) .. " | its contents: " .. Spread(_G["RXPG_ARROW"]),
        "active targets: " .. Chain(FindTitled("Active Targets")),
    }
    for _, l in ipairs(lines) do Probe:Say("[stack] " .. l) end
    return true, table.concat(lines, "\n")
end

-- The live drawer raised to level n (its clip frame n, the sheet n + 1).
local function Raise(n)
    local sheet = _G["AltStableSheet"]
    local clip = sheet and sheet:GetParent()
    if not (clip and clip ~= UIParent) then return false, "the sheet isn't in a drawer" end
    clip:SetFrameLevel(n)
    sheet:SetFrameLevel(n + 1)
    local text = string.format("raised: clip %d, sheet %d, %s", clip:GetFrameLevel(), sheet:GetFrameLevel(), Spread(sheet))
    Probe:Say("[stack] " .. text)
    return true, text
end

Probe:Command("stack", function(arg)
    local n = tonumber(arg)
    if n then Raise(n) else Read() end
end, "strata and level of the character window, the drawer, RestedXP's arrow and Active Targets (#597)")

Probe:Steps("stack", {
    { text = "Open the character window with its AltStable drawer out (the Account Summary tab), "
          .. "standing where RestedXP's arrow and the Active Targets frame draw over the drawer. "
          .. "Then press Run.",
      button = "Run", run = Read, screenshot = "drawer with the arrow over it" },
    { text = "Press Run: the drawer is raised to level 50.",
      button = "Run", run = function() return Raise(50) end },
    { text = "Look at the drawer now: are RestedXP's arrow and the Active Targets frame UNDER it, and "
          .. "does everything in the drawer still show (rows, header, sidebar, buttons)?",
      ask = true, screenshot = "drawer raised to 50" },
    { text = "Done. /reload so the results are saved.", reload = true },
})
