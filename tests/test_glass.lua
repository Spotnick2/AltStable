------------------------------------------------------------
-- test_glass.lua — the liquid-glass material and the skin seam (#97)
--
-- What this asserts, and what it deliberately does not.
--
-- It does NOT try to judge the look. Nothing here can tell you whether glass
-- over sandstone reads as glass; that is an in-game question and the PR says so.
--
-- What it CAN tell you is whether the layers were built, which frame owns each
-- mask, and what the flat path does - and mask ownership is the one that
-- matters most, because Glass.Mask deliberately puts the mask on the region
-- being clipped while ANCHORING it to the shape to clip against. Get those two
-- the wrong way round and a panel rounds into a floating capsule instead of
-- having a corner trimmed. In game that is a glance; here it is an assertion.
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
-- The library and Glass.lua loaded the way the client does, with the addon
-- NAME: LibGlass derives its media path from the host addon's name, so a wrong
-- one points every texture at a folder that is not there. Worth asserting
-- below rather than trusting: a wrong path draws nothing and throws nothing.
dofile("tests/libglass.lua"); LoadGlass("AltStable")
dofile("Theme.lua")
dofile("Skin.lua")

-- The active skin is resolved ONCE and held for the session, so a test that
-- drives several through one Lua state has to clear it - in game the whole
-- point is that it does not change under the window's feet.
local function useSkin(name)
    AltStableConfig.skin = name
    AltStable._ResetSkinCache()
end

-- The CLASSIC look until the look's own block at the end: everything before
-- it measures the skins' grain, which the clean look (the default, #230)
-- turns off.
AltStableConfig.skinClean = false

local Glass = AltStable.Glass
check("the material loaded", Glass ~= nil)
if not Glass then
    print(("test_glass: %d passed, %d failed"):format(passed, failed + 1))
    os.exit(1)
end

------------------------------------------------------------
-- The media path, and the files actually being on disk
------------------------------------------------------------

-- The material is the embedded LibGlass-1.0 now (#184): its textures are the
-- library's, under the addon's own Libs\LibGlass-1.0. Embedded anywhere else,
-- MEDIA points at nothing and every texture draws blank with no error.
eq("the media path is the embedded library's, under this addon",
   Glass.MEDIA, "Interface\\AddOns\\AltStable\\Libs\\LibGlass-1.0\\Media\\")
eq("the rim keeps the weight it always had here (LibGlass's default is 0.7)",
   Glass.STYLE.rimAlpha, 1)

-- Every texture the material names for BOTH sizes. A missing TGA is silent in
-- game: SetTexture stores the path, the texture draws nothing, and the window
-- comes up with no body and no rim rather than with an error.
local wanted = {}
for _, S in pairs(Glass.SIZES) do
    wanted[S.mask] = true; wanted[S.rim] = true
    wanted[S.dark] = true; wanted[S.shadow] = true
end
wanted["grain"] = true
local missing = {}
for name in pairs(wanted) do
    local f = io.open(LibGlassRoot() .. "/Media/" .. name .. ".tga", "rb")
    if f then f:close() else missing[#missing + 1] = name end
end
check("every texture the material names is in the library",
      #missing == 0, table.concat(missing, ", "))

-- And the .toc loads them in an order that works: Glass before Theme (Skin
-- needs the material), Skin after Theme (it reads AltStable.C).
local toc = {}
do
    local fh = io.open("AltStable.toc", "r")
    if fh then
        local i = 0
        for line in fh:lines() do
            local name = line:match("^%s*([%w_]+%.lua)%s*$")
            if name then i = i + 1; toc[name] = i end
        end
        fh:close()
    end
end
check("Glass.lua is in the .toc", toc["Glass.lua"] ~= nil)
-- The library's XML is the TOC's FIRST file line: Glass.lua calls LibStub for it.
do
    local first
    local fh = io.open("AltStable.toc", "r")
    for line in fh:lines() do
        line = line:gsub("\r", "")
        if not line:match("^%s*$") and not line:match("^##") then first = line; break end
    end
    fh:close()
    eq("the TOC loads LibGlass-1.0 first", first, LIBGLASS_XML)
end
check("no copied material textures are left in Media/Glass",
      io.open("Media/Glass/rim5.tga", "rb") == nil)
check("Skin.lua is in the .toc", toc["Skin.lua"] ~= nil)
check("  the material loads before the palette",
      (toc["Glass.lua"] or 99) < (toc["Theme.lua"] or 0))
check("  and the skin after it, since it reads AltStable.C",
      (toc["Skin.lua"] or 0) > (toc["Theme.lua"] or 99))

------------------------------------------------------------
-- Choosing a skin
------------------------------------------------------------

useSkin(nil)
eq("an unset skin falls back to a default", AltStable.SkinName(), "clear")
check("  which is a glass one", AltStable.SkinIsGlass())

useSkin("smoked")
eq("a chosen skin is honoured", AltStable.SkinName(), "smoked")

-- A value on DISK, so it can be anything. A junk name must not produce a nil
-- preset that then indexes into an error on the next render.
useSkin("chartreuse")
eq("an unknown skin falls back rather than erroring", AltStable.SkinName(), "clear")
useSkin(42)
eq("  and so does a non-string", AltStable.SkinName(), "clear")

useSkin("flat")
check("flat is not glass", AltStable.SkinIsGlass() == false)

-- The presets differ in the BODY only. The rim is deliberately shared:
-- GLASS-MATERIAL.md ranks it the biggest lever for reading as glass rather than
-- plastic, and darkening it along with the body is what turns a smoked preset
-- into a smoked plastic case.
do
    local clear, smoked = AltStable.SKINS.clear, AltStable.SKINS.smoked
    check("smoked is darker than clear", smoked.tint[1] < clear.tint[1])
    check("  and denser", smoked.tint[4] > clear.tint[4])
    check("  while both keep a top-down wash", clear.wash > 0 and smoked.wash > 0)
    check("  and neither carries a rim of its own",
          clear.rim == nil and smoked.rim == nil)
end

------------------------------------------------------------
-- Applying the material
------------------------------------------------------------

-- The active skin is resolved on FIRST USE, not at load.
--
-- The real order is: Skin.lua loads, SavedVariables arrive, the window is built
-- and asks. Capturing at load would freeze the default before the player's
-- choice exists, which is why this is lazy rather than a module-level constant -
-- and a test that sets the config and then clears the cache cannot tell the two
-- apart, because it has already put the value in place. So this reloads the
-- file with nothing on disk, the way the client does.
do
    AltStableConfig.skin = nil
    assert(loadfile("Skin.lua"))("AltStable")     -- loads before the config exists
    AltStableConfig.skin = "smoked"               -- SavedVariables arrive
    eq("a skin saved on disk is honoured, not the default frozen at load",
       AltStable.SkinName(), "smoked")
    useSkin("clear")
end

-- Changing the skin does NOT change the one the window is wearing.
--
-- The command writes the config and asks for a reload. If the active skin
-- followed the config live, the window would still be made of glass while every
-- later hover, tab switch and lazily built panel took the flat path - and a
-- selected button would keep its glass pill, because the flat path paints a
-- backdrop and never hides that texture. Both skins at once until reload.
do
    useSkin("clear")
    eq("the active skin is the stored one to begin with", AltStable.SkinName(), "clear")

    local btn = CreateFrame("Button", nil, UIParent, "BackdropTemplate")
    AltStable.SkinButtonActive(btn)
    check("a selected button has a glass pill", btn._skinState:IsShown())

    -- The command, WITHOUT the cache reset a test would normally do - because
    -- in game there is no reset, and that is the whole point.
    AltStableConfig.skin = "flat"
    eq("the pending choice is recorded", AltStable.PendingSkinName(), "flat")
    eq("  but the window keeps the skin it was built with",
       AltStable.SkinName(), "clear")

    -- Navigating after the command: the pill must still be handled by the glass
    -- path, or it stays lit for ever.
    AltStable.SkinButtonIdle(btn)
    check("  so deselecting still hides the pill rather than leaving it lit",
          btn._skinState:IsShown() == false)

    useSkin("clear")
end

local function freshHost()
    return CreateFrame("Frame", nil, UIParent)
end

useSkin("flat")
do
    local host = freshHost()
    eq("under flat, no material is applied", AltStable.SkinWindow(host), nil)
    eq("  and no panel fill is painted",
       AltStable.SkinPanelFill(host, UIParent, AltStable.C.BG_MAIN), false)
    local tex = host:CreateTexture()
    eq("  and nothing is clipped", AltStable.SkinClipTexture(host, tex, UIParent), false)
    -- The caller's fallback is the untouched status quo, so the flat path must
    -- leave the frame entirely alone rather than half-dressing it.
    eq("  leaving the frame with no fill of ours", host._skinFill, nil)
    eq("  and no mask", host._skinMask, nil)
end

useSkin("clear")
-- The material's STYLE table is SHARED and persists between calls, so a value
-- left by an earlier Apply makes "the preset reached the material" pass for
-- free - a mutation deleting the line that writes it survived exactly that way.
-- Poisoned first, so the assertions below can only pass if THIS call wrote them.
-- TINT as well as grain and wash. The material's file default is
-- {0.13, 0.16, 0.22, 0.24}, byte-identical to SKINS.clear.tint - so under clear
-- the assertion below passed whether or not SkinWindow wrote it, which is the
-- exact failure this poisoning was added to close, stopping one line short.
Glass.STYLE.tint  = { -1, -1, -1, -1 }
Glass.STYLE.grain = -1
Glass.STYLE.wash  = -1
local host = freshHost()
local g = AltStable.SkinWindow(host)
check("under glass, the material is applied", g ~= nil)
if g then
    check("  a shadow is laid down", g.shadow ~= nil)
    check("  a body mask", g.mask ~= nil)
    check("  a tint", g.tint ~= nil)
    check("  a grain", g.grain ~= nil)
    check("  a wash", g.wash ~= nil)
    check("  a dark rim and a light rim", g.dark ~= nil and g.rim ~= nil)
    check("  and a frame above the rim for content", g.top ~= nil)

    -- The stack is only a stack if the parts are ordered. The rim must draw
    -- over the body, and the body over the shadow.
    eq("  the body mask is owned by the window", g.mask._maskOwner, host)
    eq("  the tint is masked by it", g.tint:GetMaskTexture(1), g.mask)
    eq("  and so is the grain", g.grain:GetMaskTexture(1), g.mask)
    eq("  and the wash", g.wash:GetMaskTexture(1), g.mask)
    check("  the rim sits above the body", g.top:GetFrameLevel() > host:GetFrameLevel())

    -- 9-slice, or a rounded corner stretches into a smear when the window is
    -- resized - and this window is resizable.
    check("  the mask is 9-sliced", g.mask:GetTextureSliceMargins() ~= nil)
    check("  and so is the rim", g.rim:GetTextureSliceMargins() ~= nil)

    -- The gradient takes colour OBJECTS on this client, not four numbers.
    -- CreateColor was absent from the stubs until this file needed it.
    check("  the wash is a gradient of colour objects",
          g.wash._gradient ~= nil and type(g.wash._gradient.min) == "table")

    -- ALL THREE body parameters reach the material, not just the tint. The
    -- preset pushes tint, grain and wash into the material's shared STYLE
    -- table, and only the tint was ever checked - so grain and wash could be
    -- dropped from that line with everything still passing.
    local preset = AltStable.Skin()
    check("  the preset's grain reaches the material",
          math.abs((g.grain:GetAlpha() or 0) - preset.grain) < 0.001,
          ("grain alpha %s vs preset %s"):format(
              tostring(g.grain:GetAlpha()), tostring(preset.grain)))
    check("  and its wash",
          math.abs((g.wash._gradient.max.a or 0) - preset.wash) < 0.001,
          ("%s vs %s"):format(tostring(g.wash._gradient.max.a), tostring(preset.wash)))
end

-- The preset reaches the material. Changing skin and re-applying has to change
-- what gets painted, or the presets are decoration.
do
    useSkin("smoked")
    local dark = AltStable.SkinWindow(freshHost())
    check("the smoked preset paints a denser body",
          dark and dark.tint._colorTexture and
          dark.tint._colorTexture[4] > AltStable.SKINS.clear.tint[4],
          tostring(dark and dark.tint._colorTexture and dark.tint._colorTexture[4]))
end

------------------------------------------------------------
-- The corners
------------------------------------------------------------
-- The reason phase 1 could not be "the window and nothing else". Every fill
-- that reaches the frame edge draws the rounded corner straight back on.

useSkin("clear")
do
    local window = freshHost()
    AltStable.SkinWindow(window)
    local footer = CreateFrame("Frame", nil, window)

    check("a corner-owning panel gets a fill",
          AltStable.SkinPanelFill(footer, window, AltStable.C.BG_FOOTER))
    check("  painted as a TEXTURE, because a backdrop cannot be masked",
          footer._skinFill ~= nil)
    -- In the PANE colour, not the flat palette's. BG_FOOTER is opaque - it was
    -- painted on an opaque window - and reusing it here lays a solid slab with
    -- hard edges over the material, which is what the first attempt did and what
    -- it looked like in game: a black box pasted onto the glass.
    local fc = footer._skinFill._colorTexture
    local pane = AltStable.SkinPaneColor()
    check("  in the pane colour, not the flat palette's",
          fc and fc[1] == pane[1] and fc[4] == pane[4],
          fc and ("%s a=%s"):format(tostring(fc[1]), tostring(fc[4])))
    check("  which is translucent, so the material still shows through",
          pane[4] < 1, tostring(pane[4]))
    check("  and darkens with the preset",
          AltStable.SKINS.smoked.pane[4] > AltStable.SKINS.clear.pane[4])

    -- THE point of the whole exercise, and the easiest thing to get backwards.
    eq("  the mask is owned by the PANEL", footer._skinMask._maskOwner, footer)
    eq("  and the fill carries it", footer._skinFill:GetMaskTexture(1), footer._skinMask)

    -- Anchored to the WINDOW, not to the panel. Anchored to the panel it would
    -- round the footer into its own floating capsule; anchored to the window it
    -- clips the footer exactly where the two overlap and nowhere else.
    local _, rel = footer._skinMask:GetPoint(1)
    eq("  but anchored to the WINDOW, so it trims rather than rounds", rel, window)

    -- Calling twice must not stack a second fill and a second mask on top.
    -- ApplyTheme re-runs on every theme change, so this happens for real.
    AltStable.SkinPanelFill(footer, window, AltStable.C.BG_FOOTER)
    eq("  and re-applying reuses them rather than stacking",
       footer._skinFill:GetNumMaskTextures(), 1)

    -- The variant for a panel that already paints with a texture of its own.
    local opts = CreateFrame("Frame", nil, window)
    local optBG = opts:CreateTexture(nil, "BACKGROUND")
    check("an existing texture can be clipped instead of replaced",
          AltStable.SkinClipTexture(opts, optBG, window))
    eq("  by a mask the panel owns", opts._skinMask._maskOwner, opts)
    local _, rel2 = opts._skinMask:GetPoint(1)
    eq("  anchored to the window too", rel2, window)
    eq("  and no second fill is painted over its own", opts._skinFill, nil)
end

------------------------------------------------------------
-- The title band
------------------------------------------------------------
-- It owns BOTH top corners and it painted an opaque fill flush to (0, 0), so
-- before this it drew them square - listed as a corner owner in the plan and
-- then not wired. The assertion is therefore as much about the clipping as
-- about the look.

useSkin("clear")
do
    local window = freshHost()
    AltStable.SkinWindow(window)
    local bar = CreateFrame("Frame", nil, window)
    local bg  = bar:CreateTexture(nil, "BACKGROUND")
    local sep = bar:CreateTexture(nil, "OVERLAY")
    bg:SetColorTexture(0.10, 0.10, 0.10, 1)   -- what it was: opaque and dark
    sep:SetColorTexture(0, 0, 0, 1)

    check("the title band is restyled", AltStable.SkinTitleBand(bar, window, bg, sep))

    -- LIGHTER than the body, not darker. A dark band across the top of a
    -- translucent window reads as a lid laid on the glass.
    local c = bg._colorTexture
    check("  painted light rather than dark", c and c[1] > 0.5, tostring(c and c[1]))

    -- And graded, brightest at the top, agreeing with the body's own wash.
    -- VERTICAL takes min at the BOTTOM, so max is the top edge.
    local grad = bg._gradient
    check("  with a vertical gradient", grad ~= nil and grad.orient == "VERTICAL")
    check("  brightest at the top edge",
          grad and grad.max.a > grad.min.a,
          grad and ("%s -> %s"):format(tostring(grad.min.a), tostring(grad.max.a)))
    -- Translucent, or the world stops showing through and it is just a bar.
    check("  and translucent enough to see through",
          grad and grad.max.a < 0.5, grad and tostring(grad.max.a))

    -- The corner fix, which is the part that was actually broken.
    eq("  clipped by a mask the bar owns", bar._skinMask._maskOwner, bar)
    local _, rel = bar._skinMask:GetPoint(1)
    eq("  anchored to the window", rel, window)
    eq("  and carried by the fill", bg:GetMaskTexture(1), bar._skinMask)

    -- The divider stops being a hard black line across a light band.
    local sc = sep._colorTexture
    check("  the divider is light, not black", sc and sc[1] > 0.5 and sc[4] < 0.5,
          sc and ("%s a=%s"):format(tostring(sc[1]), tostring(sc[4])))
end

useSkin("flat")
do
    local bar = CreateFrame("Frame", nil, UIParent)
    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetColorTexture(0.10, 0.10, 0.10, 1)
    eq("under flat the title band is left alone",
       AltStable.SkinTitleBand(bar, UIParent, bg, nil), false)
    local c = bg._colorTexture
    check("  keeping its opaque dark fill", c and c[1] == 0.10 and c[4] == 1)
    eq("  and gaining no mask", bar._skinMask, nil)
end

-- The dark patch under a title's words (#702): as wide as them, fading out.
useSkin("clear")
do
    local window = freshHost()
    local bar = CreateFrame("Frame", nil, window)
    local fs = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    fs:SetText("Raids"); fs._GetStringWidth = 44
    local clipped = 0
    local function Clip() clipped = clipped + 1 end
    AltStable.SkinTextScrim(fs, bar, 30, { "BORDER", 0 }, Clip)
    local s = fs._scrim
    check("a title gets its patch", s ~= nil)
    eq("  as wide as its words", s.mid:GetWidth(), 44)
    local _, rel = s.mid:GetPoint(1)
    eq("  under them", rel, fs)
    eq("  each piece clipped to the window", clipped, 3)
    check("  dark under the words", s.mid._gradient.min.a == s.mid._gradient.max.a and s.mid._gradient.min.a > 0.3
          and s.mid._gradient.min.r == 0)
    check("  fading in and out at the ends", s.left._gradient.min.a == 0 and s.right._gradient.max.a == 0
          and s.left._gradient.max.a == s.mid._gradient.min.a and s.right._gradient.min.a == s.mid._gradient.min.a)
    fs:SetText("Recipe Book"); fs._GetStringWidth = 90
    AltStable.SkinTextScrim(fs, bar, 30, { "BORDER", 0 }, Clip)
    eq("  other words: the same patch, their width", s.mid:GetWidth(), 90)
    eq("    nothing built again", clipped, 3)
    fs:SetText("")
    AltStable.SkinTextScrim(fs, bar, 30, { "BORDER", 0 }, Clip)
    check("  no words, no patch", not s.mid:IsShown() and not s.left:IsShown() and not s.right:IsShown())
end
useSkin("flat")
do
    local bar = CreateFrame("Frame", nil, UIParent)
    local fs = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    fs:SetText("Raids")
    AltStable.SkinTextScrim(fs, bar, 30, { "BORDER", 0 })
    eq("under flat a title has none", fs._scrim, nil)
end

------------------------------------------------------------
-- The navigation buttons
------------------------------------------------------------
-- Three states sharing one shape: normal is nothing, hover is a faint rounded
-- highlight, selected is a stronger one in the accent colour. The shape and
-- padding are shared deliberately - only brightness and colour differ - so the
-- sidebar reads as one control rather than two unrelated effects.

useSkin("flat")
do
    local btn = CreateFrame("Button", nil, UIParent, "BackdropTemplate")
    AltStable.ApplyBGOnly(btn, 0, 0, 0, 0)
    AltStable.SkinButtonActive(btn)
    eq("under flat the state is still a backdrop", btn._skinState, nil)
    local r, g, b, a = btn:GetBackdropColor()
    check("  painted with the flat palette's active colour",
          a == AltStable.C.BG_BTN_ACTIVE[4], tostring(a))
end

useSkin("clear")
local pillPoints
do
    local btn = CreateFrame("Button", nil, UIParent, "BackdropTemplate")

    AltStable.SkinButtonActive(btn)
    local t = btn._skinState
    check("under glass the selection is a texture, not a backdrop", t ~= nil)
    check("  rounded by a mask", t and t:GetNumMaskTextures() > 0)
    eq("  owned by the button", btn._skinStateMask._maskOwner, btn)

    -- Anchored to the PILL, the opposite of the corner case: there the fill had
    -- to be trimmed by a shape it overlapped, here the fill IS the shape.
    local _, rel = btn._skinStateMask:GetPoint(1)
    eq("  and anchored to the pill itself, so it rounds rather than trims", rel, t)

    -- Inset from the sidebar edges, or it is a full-width rectangle again -
    -- which is the thing being replaced.
    local _, _, _, lx = t:GetPoint(1)
    check("  inset from the button's left edge", (lx or 0) > 0, tostring(lx))

    local accent = { AltStable.GetAccentRGB() }
    local c = t._colorTexture
    check("  tinted with the accent, not a fixed colour",
          c and c[1] == accent[1] and c[2] == accent[2], tostring(c and c[1]))
    -- A TINT, not a button face. At 0.22 this read as a flat mustard block in
    -- game; enough charcoal has to show through that it stays part of the glass.
    check("  and a tint rather than a fill, so charcoal shows through",
          c and c[4] <= 0.16, tostring(c and c[4]))
    local activeAlpha = c[4]

    -- Same shape and padding for hover, differing only in brightness/colour.
    pillPoints = { t:GetPoint(1) }
    AltStable.SkinButtonHover(btn)
    local hoverPoints = { btn._skinState:GetPoint(1) }
    eq("hover uses the same shape as selection", hoverPoints[4], pillPoints[4])
    local hc = btn._skinState._colorTexture
    check("  but quieter", hc[4] < activeAlpha,
          ("hover %s vs active %s"):format(tostring(hc[4]), tostring(activeAlpha)))
    check("  and neutral rather than accented", hc[1] == hc[2] and hc[2] == hc[3])

    AltStable.SkinButtonIdle(btn)
    check("idle shows nothing at all", btn._skinState:IsShown() == false)
end

-- An inactive label reading as "disabled" was the other thing an outside eye
-- caught. TEXT_DIM is 0.50, chosen against a near-black panel.
do
    useSkin("clear")
    local gr = AltStable.SkinNavDim()
    useSkin("flat")
    local fr = AltStable.SkinNavDim()
    check("nav labels are brighter on glass than on the flat panel", gr > fr,
          ("%s vs %s"):format(tostring(gr), tostring(fr)))
    eq("  and unchanged under flat", fr, AltStable.C.TEXT_DIM[1])
end

-- The stripe runs the full height hard against the left edge, so over a
-- rounded selection it cuts across both corners.
do
    useSkin("clear")
    local stripe = CreateFrame("Frame", nil, UIParent):CreateTexture()
    AltStable.SkinStripe(stripe, true, 1, 0.82, 0)
    check("the stripe steps aside under glass", stripe:IsShown() == false)

    useSkin("flat")
    AltStable.SkinStripe(stripe, true, 1, 0.82, 0)
    check("  and is still drawn under flat", stripe:IsShown())
    AltStable.SkinStripe(stripe, false)
    check("  and hidden when not selected", stripe:IsShown() == false)
end

-- The title is white on glass and the accent on flat. Gold was the brightest
-- thing in a near-black window and read as the heading; on a light band it
-- competes with the sidebar's selected item, which is also the accent.
do
    useSkin("clear")
    local r, g, b = AltStable.SkinTitleColor()
    check("the title is white on glass", r == g and g == b and r > 0.9,
          ("%s,%s,%s"):format(tostring(r), tostring(g), tostring(b)))
    -- All THREE components. Gold is (1, 0.82, 0) and white is (1, 1, 1), so
    -- they share a red channel - comparing the first return alone passes
    -- whichever one is handed back, which is exactly what it did.
    local ar, ag, ab = AltStable.GetAccentRGB()
    useSkin("flat")
    local fr, fg, fb = AltStable.SkinTitleColor()
    check("  and the accent on flat",
          fr == ar and fg == ag and fb == ab,
          ("%s,%s,%s vs accent %s,%s,%s"):format(tostring(fr), tostring(fg),
              tostring(fb), tostring(ar), tostring(ag), tostring(ab)))
end

------------------------------------------------------------
-- The floating surfaces (#97 phase 2)
------------------------------------------------------------

-- A popup body is DENSER than the window's. It replaces a backdrop that was
-- 0.95 opaque, and it is a thing you read once while something moves behind it
-- - dropping straight to the window's tint takes the backing out from under
-- class-coloured names and a grey hint, which a text shadow does not put back.
do
    useSkin("clear")
    local win = AltStable.Skin().tint
    local pop = AltStable.SkinPopupTint()
    check("a popup body is denser than the window's", pop[4] > win[4],
          ("%s vs %s"):format(tostring(pop[4]), tostring(win[4])))
    check("  but still translucent, so it is still glass", pop[4] < 1,
          tostring(pop[4]))
    check("  and it darkens with the preset",
          AltStable.SKINS.smoked.popup[4] > AltStable.SKINS.clear.popup[4])
end

-- SkinWindow, not Glass.Apply, is what everything goes through - because it is
-- also what pushes the preset into the material's shared STYLE table. A toast
-- that appeared before the sheet was ever built would otherwise wear the file's
-- default look: clear glass in a smoked window.
do
    useSkin("smoked")
    local popup = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent), "small")
    check("a popup built first still gets the chosen preset", popup ~= nil)
    if popup then
        local c = popup.tint._colorTexture
        check("  the smoked popup body, not the default clear one",
              c and math.abs(c[4] - AltStable.SKINS.smoked.popup[4]) < 0.001,
              tostring(c and c[4]))
    end

    -- And the SIZE reaches the material, not just the tint. The two are
    -- independent: the preset decides the colour, the size decides which
    -- texture set is loaded, and a popup wearing the large set has corners
    -- built for a window.
    if popup then
        local art = popup.mask:GetTexture() or ""
        check("  and the small texture set, not the window's",
              art:find("_small", 1, true) ~= nil, art)
    end

    -- And the window still gets the WINDOW body, not the popup one.
    local win = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent))
    local wc = win.tint._colorTexture
    check("  while a window keeps its own, lighter body",
          wc and math.abs(wc[4] - AltStable.SKINS.smoked.tint[4]) < 0.001,
          tostring(wc and wc[4]))
    local wart = win.mask:GetTexture() or ""
    check("  and the large texture set", wart:find("_small", 1, true) == nil, wart)
    useSkin("clear")
end

-- Rounding a texture that IS the shape, for a menu entry's hover fill.
do
    useSkin("clear")
    local entry = CreateFrame("Button", nil, UIParent)
    local bg = entry:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()

    check("an entry fill is rounded", AltStable.SkinRoundTexture(entry, bg))
    check("  by a mask the entry owns", bg:GetNumMaskTextures() > 0)
    -- Anchored to the TEXTURE, the opposite of the corner case: here the fill
    -- IS the shape rather than something to be trimmed by one.
    local mask = bg:GetMaskTexture(1)
    local _, rel = mask:GetPoint(1)
    eq("  anchored to the fill itself, so it rounds rather than trims", rel, bg)

    -- Called again on a reused entry - the menu pools them - must not stack.
    AltStable.SkinRoundTexture(entry, bg)
    eq("  and rounding it twice does not stack masks", bg:GetNumMaskTextures(), 1)

    useSkin("flat")
    local plain = CreateFrame("Button", nil, UIParent)
    local pbg = plain:CreateTexture(nil, "BACKGROUND")
    eq("under flat nothing is rounded", AltStable.SkinRoundTexture(plain, pbg), false)
    eq("  and no mask is attached", pbg:GetNumMaskTextures(), 0)
    useSkin("clear")
end

------------------------------------------------------------
-- Text on glass
------------------------------------------------------------

do
    useSkin("clear")
    local fs = freshHost():CreateFontString()
    AltStable.SkinText(fs)
    local x, y = fs:GetShadowOffset()
    check("chrome text gains a shadow under glass", x ~= 0 or y ~= 0,
          ("%s,%s"):format(tostring(x), tostring(y)))

    useSkin("flat")
    local plain = freshHost():CreateFontString()
    AltStable.SkinText(plain)
    local px, py = plain:GetShadowOffset()
    check("  and does not under flat", (px or 0) == 0 and (py or 0) == 0)
end

-- The preset tables are never handed to the material by reference.
--
-- `st.tint = preset.tint` would make the instance's STYLE table hold the
-- preset ITSELF, so any in-place write - a debug command, a LibGlass release
-- doing STYLE.tint[4] = x - would edit AltStable.SKINS permanently, for every
-- window, for the rest of the session. The material is a library this addon
-- does not own (#184), which makes shared mutable state exactly the wrong
-- thing to hand it.
do
    useSkin("clear")
    AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent))
    local before = AltStable.SKINS.clear.tint[4]
    Glass.STYLE.tint[4] = 0.99
    eq("writing through the material's style cannot corrupt a preset",
       AltStable.SKINS.clear.tint[4], before)

    AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent), "small")
    local popBefore = AltStable.SKINS.clear.popup[4]
    Glass.STYLE.tint[4] = 0.98
    eq("  and the same for the popup body",
       AltStable.SKINS.clear.popup[4], popBefore)
end

-- A mask that could not be attached is not recorded as attached.
--
-- Setting the sentinel regardless meant a region without AddMaskTexture was
-- marked done, the caller was told it succeeded, and every later retry
-- short-circuited for ever on a texture that had never been masked at all.
do
    useSkin("clear")
    local f = CreateFrame("Frame", nil, UIParent)
    -- A bare table, not a stub texture with the method removed: the stubs chain
    -- unknown lookups through a metatable, so clearing the field just hands
    -- back the chaining default and the region still looks capable.
    local tex = {}
    eq("a texture that cannot take a mask reports failure",
       AltStable.SkinRoundTexture(f, tex), false)
    check("  and is not marked as done", not tex._skinMasked)
end

-- Every tab's background is the same material (#97 phase 3).
--
-- Raids and Warband have had the pane since the corner work - their panels
-- reach the window edge, so they had to be repainted as textures to be
-- clipped, and repainting them meant using the pane colour. The Roster and
-- Options never did, so two tabs showed the material and two were opaque
-- rectangles sitting inside it: same window, same skin, different answer
-- depending on which tab you were looking at.
do
    useSkin("clear")
    local pane = AltStable.SkinPaneColor()
    local r, g, b, a = AltStable.SkinTabBG()
    check("a tab's background is the pane under glass",
          r == pane[1] and a == pane[4], ("%s a=%s"):format(tostring(r), tostring(a)))
    check("  which is translucent, so the material shows through", a < 1, tostring(a))

    useSkin("flat")
    local fr, fg, fb, fa = AltStable.SkinTabBG()
    check("and the flat palette under flat",
          fr == AltStable.C.BG_MAIN[1] and fa == AltStable.C.BG_MAIN[4],
          ("%s a=%s"):format(tostring(fr), tostring(fa)))
    -- Exactly BG_MAIN, which the Options tab already used. The Roster's was a
    -- hand-rolled 0.05/0.05/0.06/1 that had drifted off the palette, so under
    -- flat this tab now agrees with the others too.
    check("  exactly, channel for channel",
          fr == AltStable.C.BG_MAIN[1] and fg == AltStable.C.BG_MAIN[2]
          and fb == AltStable.C.BG_MAIN[3] and fa == AltStable.C.BG_MAIN[4])
    useSkin("clear")
end

-- The table: one reading surface, and rows as overlays on it (#97).
--
-- The decision recorded here is that the surface is OPAQUE. There is no blur
-- available, so what shows through a translucent table is the world moving
-- sharp behind twenty-one rows of small text. The table was already opaque
-- before any of this, but by accident - the row colours were the flat theme's
-- and nobody had chosen them for a glass window.
do
    -- A white overlay at `s` over a surface at `C` lands at C + s(1 - C), so
    -- the step SHRINKS as the surface brightens. That is why the alphas are not
    -- the thing to assert: what has to survive is the spacing the flat table
    -- had, and these are the two numbers it has to survive at.
    local function over(c, s) return c + s * (1 - c) end
    local FLAT_STRIPE = AltStable.C.BG_ROW_EVEN[1] - AltStable.C.BG_ROW_ODD[1]
    local FLAT_GROUP  = AltStable.C.BG_GROUP[1]    - AltStable.C.BG_ROW_ODD[1]

    for _, name in ipairs({ "clear", "smoked" }) do
        useSkin(name)
        local d = AltStable.SkinDataColor()
        eq(name .. ": the reading surface is opaque", d[4], 1)

        -- The odd row IS the surface. Painting it at all would be a second
        -- layer of the same colour, and under a translucent surface that would
        -- have doubled its density.
        local _, _, _, oddA = AltStable.SkinRowStripe(1)
        eq(name .. ": the odd row paints nothing", oddA, 0)

        local er, eg, eb, ea = AltStable.SkinRowStripe(2)
        -- WHITE, every channel. Asserting red alone lets `return 1, 0, 1, a`
        -- through, which is a magenta stripe across every other row.
        check(name .. ": the even row lifts rather than replaces",
              er == 1 and eg == 1 and eb == 1,
              ("%s,%s,%s"):format(er, eg, eb))
        local step = over(d[1], ea) - d[1]
        check(name .. ": and lands where the flat stripe did",
              math.abs(step - FLAT_STRIPE) < 0.005,
              ("step %.4f vs flat %.4f"):format(step, FLAT_STRIPE))

        local gr, gg, gb, ga = AltStable.SkinGroupBand()
        check(name .. ": the realm band lifts too",
              gr == 1 and gg == 1 and gb == 1, ("%s,%s,%s"):format(gr, gg, gb))
        local gstep = over(d[1], ga) - d[1]
        check(name .. ": and lands where the flat band did",
              math.abs(gstep - FLAT_GROUP) < 0.005,
              ("step %.4f vs flat %.4f"):format(gstep, FLAT_GROUP))

        -- And the band still reads as stronger than the stripe, or the realm
        -- headers stop separating anything.
        check(name .. ": the band is the stronger of the two", gstep > step * 1.5,
              ("%.4f vs %.4f"):format(gstep, step))
    end

    for _, name in ipairs({ "clear", "smoked" }) do
        useSkin(name)
        local d = AltStable.SkinDataColor()
        local hr, hg, hb, ha = AltStable.SkinHeaderBand()
        local FLAT_HEADER = AltStable.C.BG_HEADER[1] - AltStable.C.BG_ROW_ODD[1]
        eq(name .. ": the column header is as opaque as the backing (#639)", ha, AltStable.SkinBackingColor()[4])
        -- EVERY channel takes the step, not just red. `lift(d[1]), lift(d[1]),
        -- lift(d[3])` is a plausible copy-paste and paints the band magenta
        -- over a cool surface, with red alone asserted it ships green.
        for i, got in ipairs({ hr, hg, hb }) do
            check(("%s: channel %d lands where the flat header did"):format(name, i),
                  math.abs((got - d[i]) - FLAT_HEADER) < 0.005,
                  ("step %.4f vs flat %.4f"):format(got - d[i], FLAT_HEADER))
        end
        -- THE ORDER the flat table had: the realm band is the loudest thing on
        -- the table, then the header that labels it, then the stripe. Three
        -- lifts chosen separately can land in any order, and the one that
        -- matters is that a realm break still out-shouts a column label.
        local _, _, _, ga = AltStable.SkinGroupBand()
        local _, _, _, sa = AltStable.SkinRowStripe(2)
        local band, stripe = over(d[1], ga), over(d[1], sa)
        check(name .. ": the realm band still out-shouts the header",
              band > hr, ("band %.4f vs header %.4f"):format(band, hr))
        check(name .. ": and the header out-shouts the stripe",
              hr > stripe, ("header %.4f vs stripe %.4f"):format(hr, stripe))
        -- Which is the order flat has, so the two skins do not disagree about
        -- what the loudest thing on the table is.
        check(name .. ": the same order flat has",
              AltStable.C.BG_GROUP[1] > AltStable.C.BG_HEADER[1]
              and AltStable.C.BG_HEADER[1] > AltStable.C.BG_ROW_EVEN[1])
        -- Channel by channel, so the band keeps the surface's HUE instead of
        -- flattening to grey. Checking each channel merely rose catches
        -- nothing: lifting red three times clears the other two as well,
        -- because the surface is cool and red is its smallest channel.
        check(name .. ": the band keeps the surface's cast",
              (hb - hr) > 0 and (d[3] - d[1]) > 0,
              ("header b-r %.4f, surface b-r %.4f"):format(hb - hr, d[3] - d[1]))
    end

    -- Flat keeps its two absolute greys, to the digit, and its band.
    useSkin("flat")
    local o = { AltStable.SkinRowStripe(1) }
    local e = { AltStable.SkinRowStripe(2) }
    local g = { AltStable.SkinGroupBand() }
    local function same(got, want)
        for i = 1, 4 do if got[i] ~= want[i] then return false end end
        return true
    end
    check("flat odd rows are the palette's, unchanged",
          same(o, AltStable.C.BG_ROW_ODD), table.concat(o, ","))
    check("flat even rows too", same(e, AltStable.C.BG_ROW_EVEN), table.concat(e, ","))
    check("and the realm band", same(g, AltStable.C.BG_GROUP), table.concat(g, ","))
    check("and the column header", same({ AltStable.SkinHeaderBand() },
          AltStable.C.BG_HEADER), table.concat({ AltStable.SkinHeaderBand() }, ","))
    -- AND WHEN THE MATERIAL ITSELF IS MISSING. SkinIsGlass is "this preset
    -- wants material AND Glass loaded", so a dropped Glass.lua sends every other
    -- path to the flat palette. This one keyed off the preset naming a colour
    -- instead, so it would have gone on handing out a glass surface that nothing
    -- else in the window agreed with.
    do
        useSkin("clear")
        -- Skin.lua captures Glass as a file-local at LOAD time, so clearing
        -- AltStable.Glass here proves nothing - the upvalue is already bound.
        -- Loading the file again with it absent is what a dropped Glass.lua
        -- actually looks like, and it is the only way to reach this branch.
        local held, heldUse = AltStable.Glass, AltStable.UseGlassLook
        AltStable.Glass = nil
        dofile("Skin.lua")
        AltStable._ResetSkinCache()
        check("a glass preset with no material falls back like everything else",
              same({ unpack(AltStable.SkinDataColor()) }, AltStable.C.BG_ROW_ODD),
              table.concat(AltStable.SkinDataColor(), ","))
        check("  as its siblings already did", AltStable.SkinIsGlass() == false)

        -- And how the material goes missing now (#185 review): no library
        -- under Libs, as in a git clone or a source zip. Glass.lua must leave
        -- AltStable.Glass nil for the path above, not throw at load.
        local realLibStub = LibStub
        LibStub = function(name, silent)
            if silent then return nil end
            error("Cannot find a library instance of " .. tostring(name))
        end
        local ok, err = pcall(assert(loadfile("Glass.lua")), "AltStable")
        LibStub = realLibStub
        check("no LibGlass under Libs: Glass.lua loads without an error", ok, tostring(err))
        check("  and leaves the material nil, so the skin goes flat", AltStable.Glass == nil)
        check("  and no look to pick (#230)", AltStable.UseGlassLook == nil)
        AltStable._ResetSkinCache()
        AltStableConfig.skinClean = true
        eq("  the clean look asked for anyway is no error", AltStable.SkinClean(), true)
        AltStableConfig.skinClean = false
        AltStable.Glass, AltStable.UseGlassLook = held, heldUse
        dofile("Skin.lua")
        AltStable._ResetSkinCache()
        useSkin("flat")
    end

    -- Flat has no reading surface of its own; the rows ARE the surface there.
    check("flat falls back to the row colour rather than inventing one",
          same({ unpack(AltStable.SkinDataColor()) }, AltStable.C.BG_ROW_ODD))
    useSkin("clear")
end

-- A plate laid ON the material, where there is no reading surface to cut into.
--
-- The Raids grid's rows are separated cards with raid art, not a continuous
-- table, and a plugin section hides the reading surface along with the
-- viewports - so the stripe/band pair above has nothing to lift from there.
-- A card is a colour in its own right, and it reads as laid ON the panel, which
-- is the opposite direction from the figure box.
do
    local function lum(r, g, b) return 0.299 * r + 0.587 * g + 0.114 * b end

    for _, name in ipairs({ "clear", "smoked" }) do
        useSkin(name)
        local p = AltStable.SkinPaneColor()
        local cr, cg, cb, ca = AltStable.SkinCardColor()
        local hr, hg, hb, ha = AltStable.SkinCardGroupColor()
        local pl = lum(p[1], p[2], p[3])

        eq(name .. ": a card is opaque", ca, 1)
        eq(name .. ": so is a group header", ha, 1)
        -- The column header matches a CARD under glass, which is how this grid
        -- has always read. Under flat it does not - see below.
        local xr, _, _, xa = AltStable.SkinCardHeaderColor()
        check(name .. ": the column header reads as a card", xr == cr and xa == ca,
              ("%s a=%s vs card %s"):format(xr, xa, cr))

        -- AGAINST THE PANEL'S FLOOR, which is what it reaches over black
        -- scenery - and what the card has to beat to avoid sinking into the
        -- panel in the common case. NOT against the ceiling: an opaque card
        -- that beat a translucent panel over WHITE scenery would have to be a
        -- mid-grey plate, which is not this UI, and the comment in Skin.lua
        -- says so rather than promising it.
        local floor = pl * p[4]
        check(name .. ": a card is brighter than the panel at its darkest",
              lum(cr, cg, cb) > floor + 0.01,
              ("card %.4f vs floor %.4f"):format(lum(cr, cg, cb), floor))
        check(name .. ": and a group header brighter still",
              lum(hr, hg, hb) > lum(cr, cg, cb),
              ("header %.4f vs card %.4f"):format(lum(hr, hg, hb), lum(cr, cg, cb)))
        -- Channel by channel, so the plate keeps the material's cast instead of
        -- flattening to grey - the same slip the column header shipped. Only
        -- the HELPER is asserted here; whether a preset is cool at all belongs
        -- with the presets, or a neutral one fails this under a name that
        -- points at the wrong code.
        if p[3] > p[1] then
            check(name .. ": a card keeps the material's cast", (cb - cr) > 0,
                  ("card b-r %.4f"):format(cb - cr))
        end
        check(name .. ": and stays a colour the client can draw",
              hr <= 1 and hg <= 1 and hb <= 1)
    end

    -- AND THE GUARANTEE CAN FAIL. A pane thin enough that its floor is dark is
    -- the easy case; the one worth proving is that the margin is real rather
    -- than arithmetic - a card lifted from a pane must clear that pane's floor
    -- for a pane nobody has written yet.
    do
        AltStable.SKINS.cardprobe = { material = true, label = "Probe",
                                      tint = { 0.1, 0.1, 0.1, 0.3 }, grain = 0.4,
                                      wash = 0.1, pane = { 0.62, 0.64, 0.70, 0.95 },
                                      popup = { 0.1, 0.1, 0.1, 0.5 } }
        useSkin("cardprobe")
        local p2 = AltStable.SkinPaneColor()
        local r2, g2, b2 = AltStable.SkinCardColor()
        local floor2 = lum(p2[1], p2[2], p2[3]) * p2[4]
        check("a bright, nearly opaque pane still gets a card above its floor",
              lum(r2, g2, b2) > floor2,
              ("card %.4f vs floor %.4f"):format(lum(r2, g2, b2), floor2))
        AltStable.SKINS.cardprobe = nil
    end

    -- Flat keeps what this plugin had, to the digit - and the three are NOT one
    -- value there: the rows were a translucent 0.11/0.11/0.14, the column
    -- header an opaque neutral 0.11, the group header 0.13. Folding them turned
    -- the flat header translucent and blue-shifted, on the path that is
    -- supposed to be untouched.
    useSkin("flat")
    local function sameAs(got, want)
        for i = 1, 4 do if got[i] ~= want[i] then return false end end
        return true
    end
    check("flat keeps the row card it always had",
          sameAs({ AltStable.SkinCardColor() }, AltStable.C.BG_RAID_ROW),
          table.concat({ AltStable.SkinCardColor() }, ","))
    check("  the column header it always had",
          sameAs({ AltStable.SkinCardHeaderColor() }, AltStable.C.BG_HEADER),
          table.concat({ AltStable.SkinCardHeaderColor() }, ","))
    check("  and the group header it always had",
          sameAs({ AltStable.SkinCardGroupColor() }, AltStable.C.BG_GROUP),
          table.concat({ AltStable.SkinCardGroupColor() }, ","))
    check("  which are three different values, not one",
          AltStable.C.BG_RAID_ROW[4] ~= AltStable.C.BG_HEADER[4]
          and AltStable.C.BG_HEADER[1] ~= AltStable.C.BG_GROUP[1])
    useSkin("clear")
end

-- The well a figure stands in (#97).
--
-- Asserted as a GAP, not as numbers. The old values were absolute - a
-- 0.03/0.03/0.04 fill in a 0.16/0.16/0.18 border - and under smoked the fill
-- was the pane's own three channels, so the inset stopped being an inset and a
-- one-pixel border was holding the box together on its own. Numbers cannot say
-- that; the distance between them can, and it says it for a preset nobody has
-- written yet.
do
    -- Perceptual weights, because the channels here are not equal: a pane that
    -- is cool-blue and a well that is neutral can share a mean and still read
    -- as different surfaces, and the eye follows green.
    local function lum(r, g, b) return 0.299 * r + 0.587 * g + 0.114 * b end

    for _, name in ipairs({ "clear", "smoked" }) do
        useSkin(name)
        local p = AltStable.SkinPaneColor()
        local wr, wg, wb, wa = AltStable.SkinWellColor()
        local er, eg, eb, ea = AltStable.SkinWellEdgeColor()
        local pl, wl, el = lum(p[1], p[2], p[3]), lum(wr, wg, wb), lum(er, eg, eb)

        -- OPAQUE is the load-bearing half. The pane is translucent, so over
        -- bright scenery it lifts clear of the well and over dark scenery it
        -- drops to meet it; a well that also let the world through would move
        -- with it and the box would be legible depending on where you stand.
        eq(name .. ": the well is opaque", wa, 1)
        eq(name .. ": so is its hairline", ea, 1)
        -- Against the pane's FLOOR - what it composites to over black
        -- scenery - not against its nominal colour, which is a surface that is
        -- never on screen. The nominal comparison held for both presets and
        -- inverted below alpha 0.5, which is this failure class with the sign
        -- flipped: an opaque well brighter than the panel it is cut into.
        local floor = pl * p[4]
        check(name .. ": the well is darker than the panel at its darkest",
              wl < floor - 0.002, ("well %.4f vs pane floor %.4f"):format(wl, floor))
        check(name .. ": the hairline is clear of the pane",
              el > pl + 0.15, ("hairline %.4f vs pane %.4f"):format(el, pl))
        check(name .. ": and clear of the well it outlines",
              el > wl + 0.15, ("hairline %.4f vs well %.4f"):format(el, wl))
        check(name .. ": and still a colour the client can draw",
              er <= 1 and eg <= 1 and eb <= 1 and wr >= 0,
              ("%.3f,%.3f,%.3f"):format(er, eg, eb))
    end

    -- AND THEY CAN FAIL. Two of these gaps are algebraically implied by the
    -- formula for the presets that exist - the weights sum to 1, so a uniform
    -- lift IS the luminance gap - and a check that cannot fail is decoration.
    -- Each one gets a preset built to break it.
    local function probe(pane)
        AltStable.SKINS.probe = { material = true, label = "Probe",
                                  tint = { 0.1, 0.1, 0.1, 0.3 }, grain = 0.4,
                                  wash = 0.1, pane = pane, popup = pane }
        useSkin("probe")
        local p = AltStable.SkinPaneColor()
        local wr, wg, wb = AltStable.SkinWellColor()
        local er, eg, eb = AltStable.SkinWellEdgeColor()
        return lum(p[1], p[2], p[3]) * p[4], lum(wr, wg, wb), lum(er, eg, eb),
               lum(p[1], p[2], p[3])
    end

    -- A THIN pane. This is the one the alpha fix exists for: scaling the
    -- nominal colour by 0.5 put the well above a pane that only contributes
    -- 45% of itself, so the inset came out brighter than its surround over
    -- dark scenery. It has to stay an inset here.
    local floor, well = probe({ 0.82, 0.84, 0.88, 0.45 })
    check("a thin pane still has a well cut INTO it, not raised out of it",
          well < floor, ("well %.4f vs pane floor %.4f"):format(well, floor))

    -- A LIGHT pane, which this helper does not cover: 0.85 lifted by 0.22
    -- saturates to white and the outline vanishes into the panel. The clamp
    -- keeps the colour legal, and the gap check is what refuses to pass it -
    -- which is the point. If somebody teaches the hairline to go dark on a
    -- light pane, this is the assertion that should be deleted with it.
    local _, _, hair, nominal = probe({ 0.90, 0.92, 0.95, 0.95 })
    check("a light pane cannot keep its hairline, and the gap check says so",
          not (hair > nominal + 0.15),
          ("hairline %.4f vs pane %.4f"):format(hair, nominal))
    check("  while the colour it returns is still one the client can draw",
          hair <= 1, ("%.4f"):format(hair))
    AltStable.SKINS.probe = nil

    -- Flat is the untouched status quo, to the digit.
    useSkin("flat")
    local fr, fg, fb, fa = AltStable.SkinWellColor()
    check("flat keeps the well it always had",
          fr == 0.03 and fg == 0.03 and fb == 0.04 and fa == 1,
          ("%s,%s,%s,%s"):format(fr, fg, fb, fa))
    local hr, hg, hb, ha = AltStable.SkinWellEdgeColor()
    check("  and the border it always had",
          hr == 0.16 and hg == 0.16 and hb == 0.18 and ha == 1,
          ("%s,%s,%s,%s"):format(hr, hg, hb, ha))
    useSkin("clear")
end

------------------------------------------------------------
-- The shared tooltip, and putting it back
------------------------------------------------------------
-- GameTooltip belongs to everybody, so the material goes on only while we own
-- it. Getting it ON is the easy half and not the one that can hurt: the stock
-- border is hidden by alpha while ours is up, so a failure to RESTORE leaves
-- every tooltip in the game borderless until a reload - the game's own, and
-- every other addon's.
do
    useSkin("clear")
    local tt = _G.GameTooltip
    local ns = tt.NineSlice
    local ours   = CreateFrame("Frame", nil, UIParent)
    local theirs = CreateFrame("Frame", nil, UIParent)
    AltStable.MarkTooltipHost(ours)
    local child = CreateFrame("Frame", nil, ours)   -- a plugin panel, say

    check("the hooks install under glass", AltStable.InstallTooltipSkin() == true)
    check("  and only once", AltStable.InstallTooltipSkin() == false)

    tt:SetOwner(ours, "ANCHOR_RIGHT")
    tt:Show()
    AltStable.ReconcileTooltip()
    local state = AltStable._test.TooltipState()
    check("our own tooltip wears the material", state.applied == true)
    eq("  and the stock border is out of the way", ns:GetAlpha(), 0)

    -- A CHILD of a marked frame counts: the plugins' panels live inside the
    -- window, and marking each of them would be a list that goes stale.
    tt:SetOwner(child, "ANCHOR_RIGHT")
    AltStable.ReconcileTooltip()
    check("a panel inside the window is still us",
          AltStable._test.TooltipState().applied == true)

    -- THE STATE THAT MATTERS. The client reuses one tooltip frame, so it can
    -- change hands with no hide in between - ours, then a quest giver's. An
    -- OnShow hook alone never sees that, which is why SetOwner is hooked too.
    tt:SetOwner(theirs, "ANCHOR_RIGHT")
    check("a tooltip handed to somebody else loses the material",
          AltStable._test.TooltipState().applied == false)
    eq("  and gets its border back", ns:GetAlpha(), 1)

    -- THROUGH THE HOOKS, with no reconcile of our own. Every assertion above
    -- reaches the code either through the SetOwner post-hook or through an
    -- explicit ReconcileTooltip, so both HookScript lines could be deleted with
    -- the suite green - and OnHide is the one that runs in game when the mouse
    -- leaves a row.
    tt:Hide()
    tt:SetOwner(ours, "ANCHOR_RIGHT")
    tt:Show()
    check("showing it fires the hook that puts the material on",
          AltStable._test.TooltipState().applied == true)
    tt:Hide()
    check("and hiding it fires the one that takes it off",
          AltStable._test.TooltipState().applied == false)
    eq("  giving the border back", ns:GetAlpha(), 1)

    -- Hiding restores too, and restoring twice is not an error.
    tt:Show()
    tt:SetOwner(ours, "ANCHOR_RIGHT")
    AltStable.ReconcileTooltip()
    check("ours again", AltStable._test.TooltipState().applied == true)
    tt:Hide()
    AltStable.ReconcileTooltip()
    check("hiding puts it back", AltStable._test.TooltipState().applied == false)
    eq("  to the alpha it had", ns:GetAlpha(), 1)
    AltStable.ReconcileTooltip()
    eq("  and reconciling again changes nothing", ns:GetAlpha(), 1)

    -- WE PUT BACK WHAT WE FOUND, not an assumed 1. Another addon dimming the
    -- border is an opinion; ours is not the only one.
    ns:SetAlpha(0.5)
    tt:Show(); tt:SetOwner(ours, "ANCHOR_RIGHT")
    AltStable.ReconcileTooltip()
    eq("the border is hidden while ours is up", ns:GetAlpha(), 0)
    tt:Hide(); AltStable.ReconcileTooltip()
    eq("  and comes back at the alpha it actually had", ns:GetAlpha(), 0.5)
    ns:SetAlpha(1)

    -- AND WE DO NOT FIGHT. If something else has moved the alpha while our
    -- material is up, it has an opinion more recent than ours.
    tt:Show(); tt:SetOwner(ours, "ANCHOR_RIGHT"); AltStable.ReconcileTooltip()
    ns:SetAlpha(0.25)                       -- somebody else, mid-tooltip
    tt:Hide(); AltStable.ReconcileTooltip()
    eq("a border moved by somebody else is left alone", ns:GetAlpha(), 0.25)
    ns:SetAlpha(1)

    -- THE RIM FOLLOWS THE HOST'S LEVEL. Glass.Apply pins it at host + 10 when
    -- it is built, and this host is shared: the client and other addons raise
    -- tooltips above their owner, and every one of those leaves our rim behind.
    -- The sheet's own reference tooltip hit this on a PRIVATE frame and needed
    -- the same re-pin - a bare panel with no edge from the second hover on.
    tt:Show(); tt:SetOwner(ours, "ANCHOR_RIGHT"); AltStable.ReconcileTooltip()
    local g = AltStable._test.TooltipState().g
    check("the material is built on the tooltip", g and g.top)

    -- A BACKING under the glass: the popup body alone let the Warband grid's
    -- icons read through an item tooltip (2026-11-12). Glass UI's window floor,
    -- as on any surface that opens over other UI.
    local b = g and g.backing
    local c = b and b._colorTexture
    check("our tooltip has a backing under its glass", b ~= nil)
    check("  near-opaque, Glass UI's window floor",
          c and math.abs(c[4] - 0.93) < 0.001, c and tostring(c[4]))
    check("  shown while the tooltip is ours", b and b:IsShown())
    tt:SetOwner(theirs, "ANCHOR_RIGHT")
    check("  and gone the moment it is somebody else's", b and not b:IsShown())
    tt:SetOwner(ours, "ANCHOR_RIGHT"); AltStable.ReconcileTooltip()
    if g and g.top then
        tt:Hide()
        tt:SetFrameLevel(tt:GetFrameLevel() + 40)     -- somebody raises it
        tt:Show(); tt:SetOwner(ours, "ANCHOR_RIGHT"); AltStable.ReconcileTooltip()
        check("  and its rim follows the host that moved under it",
              g.top:GetFrameLevel() > tt:GetFrameLevel(),
              ("rim %s vs host %s"):format(g.top:GetFrameLevel(), tt:GetFrameLevel()))
    end
    tt:Hide()

    -- A RAISE WHILE OUR MATERIAL IS ALREADY UP, which is the case the re-pin
    -- was written for and the case it could not reach: the apply returns early
    -- when it is already applied, so the call inside it only ever ran on a
    -- fresh hover. The first test passed because it HID the tooltip before
    -- raising it, which is not what another addon calling Raise() does.
    tt:Show(); tt:SetOwner(ours, "ANCHOR_RIGHT"); AltStable.ReconcileTooltip()
    local g2 = AltStable._test.TooltipState().g
    if g2 and g2.top then
        -- NO RECONCILE OF OUR OWN. Nothing fires when another addon raises a
        -- tooltip that is already shown - OnShow has run, OnHide has not, and
        -- SetOwner is not involved - so a test that calls the reconciler here
        -- supplies the very trigger the code was missing, and proves only that
        -- the repair works once something asks for it.
        -- EXACTLY ten above, not merely above. "Above" is satisfied by a rim
        -- left behind at an older, higher level - which is how a missing hook
        -- on one of the two methods passed: the other had already repaired the
        -- rim by more than the second call moved the host.
        tt:SetFrameLevel(tt:GetFrameLevel() + 25)   -- raised, still shown, ours
        eq("a raise with the material already up re-pins the rim",
           g2.top:GetFrameLevel(), tt:GetFrameLevel() + 10)
        -- And through Raise(), which is what an addon keeping its tooltip above
        -- its owner actually calls.
        if type(tt.Raise) == "function" then
            tt:Raise()
            eq("  and through Raise as well",
               g2.top:GetFrameLevel(), tt:GetFrameLevel() + 10)
        end

        -- AND ONLY FOR THE HOST THE MATERIAL IS ON. The hook stays installed on
        -- the frame it was hooked to, so if another tooltip becomes the one in
        -- play, the old frame's level changes must not drag a rim that is no
        -- longer ours.
        do
            local state = AltStable._test.TooltipState()
            local heldTip = _G.GameTooltip
            local heldG, heldApplied, heldHost = state.g, state.applied, state.host
            local fresh = CreateFrame("Frame", nil, UIParent)
            fresh.NineSlice = { _a = 1,
                SetAlpha = function(self, a) self._a = a end,
                GetAlpha = function(self) return self._a end }
            fresh.GetOwner = function() return ours end
            fresh.IsShown = function() return true end
            state.g, state.applied = nil, false
            _G.GameTooltip = fresh
            AltStable.ReconcileTooltip()          -- the material moves to `fresh`
            local before = g2.top:GetFrameLevel()
            tt:SetFrameLevel(tt:GetFrameLevel() + 40)
            eq("the old host's rim is left where it was", g2.top:GetFrameLevel(), before)
            _G.GameTooltip = heldTip
            state.g, state.applied, state.host = heldG, heldApplied, heldHost
        end
    end
    tt:Hide()

    -- THE RESTORE BELONGS TO THE FRAME IT WAS RECORDED FROM. Writing a saved
    -- alpha onto a different tooltip puts a number back where it was never
    -- taken from and clears the record - so the frame we actually dimmed keeps
    -- a hidden border with nothing left saying we hid it.
    do
        local state = AltStable._test.TooltipState()
        tt:Show(); tt:SetOwner(ours, "ANCHOR_RIGHT"); AltStable.ReconcileTooltip()
        check("ours is dimmed", state.applied == true and ns:GetAlpha() == 0)
        local impostor = CreateFrame("Frame", nil, UIParent)
        impostor.NineSlice = { _a = 1,
            SetAlpha = function(self, a) self._a = a end,
            GetAlpha = function(self) return self._a end }
        impostor.GetOwner = function() return theirs end
        impostor.IsShown = function() return true end
        local heldTip = _G.GameTooltip
        _G.GameTooltip = impostor
        AltStable.ReconcileTooltip()
        eq("another frame does not get our saved alpha", impostor.NineSlice._a, 1)
        check("  and the record of the one we dimmed survives", state.applied == true)
        _G.GameTooltip = heldTip
        AltStable.ReconcileTooltip()          -- back to the real one
        tt:Hide(); AltStable.ReconcileTooltip()
        eq("  so it can still be put back", ns:GetAlpha(), 1)
    end

    -- A DIFFERENT tooltip frame can become the one in play - another addon
    -- replacing _G.GameTooltip, or a client that swaps it. The host has to be
    -- recorded when the material goes ON, not only when the hooks went in, or
    -- the restore refuses against the frame it is actually holding and the
    -- material never comes off at all.
    do
        local state = AltStable._test.TooltipState()
        local heldTip = _G.GameTooltip
        local fresh = CreateFrame("Frame", nil, UIParent)
        fresh.NineSlice = { _a = 1,
            SetAlpha = function(self, a) self._a = a end,
            GetAlpha = function(self) return self._a end }
        fresh.GetOwner = function() return ours end
        fresh.IsShown = function() return true end
        state.g, state.applied, state.saved = nil, false, nil
        _G.GameTooltip = fresh
        AltStable.ReconcileTooltip()
        check("a replacement tooltip gets the material", state.applied == true)
        eq("  and its border is hidden", fresh.NineSlice._a, 0)
        fresh.IsShown = function() return false end
        AltStable.ReconcileTooltip()
        check("  and the material comes back off it", state.applied == false)
        eq("  border restored", fresh.NineSlice._a, 1)
        _G.GameTooltip = heldTip
        state.g, state.applied, state.saved = nil, false, nil
    end

    -- AND "hooked" MEANS HOOKED. A client with neither HookScript nor SetOwner
    -- has nothing to hang this on, and saying so is the difference between a
    -- capability problem and a silent one - the flag is permanent, so a blind
    -- true would never be retried.
    do
        local state = AltStable._test.TooltipState()
        local heldTip = _G.GameTooltip
        local held = { state.hooked, state.hookedScripts, state.hookedOwner }
        state.hooked, state.hookedScripts, state.hookedOwner = false, false, false
        _G.GameTooltip = { GetOwner = function() end }   -- nothing to hook
        check("a tooltip with nothing to hook reports failure",
              AltStable.InstallTooltipSkin() == false)
        check("  and stays retryable", state.hooked == false)

        -- A PARTIAL install is a failure too, and the two mechanisms are
        -- tracked apart so the retry only installs what is missing. Counting
        -- them together reported success when one worked - permanently, and
        -- the one that can go missing is the SetOwner hook, which is the case
        -- OnShow alone never sees.
        state.hooked, state.hookedScripts, state.hookedOwner = false, false, false
        -- A PLAIN table, not a stub frame: a frame answers every unknown field
        -- with something callable, so `SetOwner = nil` on one is still a
        -- function by the time anybody asks.
        _G.GameTooltip = { HookScript = function() end, GetOwner = function() end }
        check("half a hook is not hooked", AltStable.InstallTooltipSkin() == false)
        check("  but the half that worked is not repeated",
              state.hookedScripts == true and state.hookedOwner ~= true)

        -- A FIELD THAT IS THERE BUT IS NOT A FUNCTION. hooksecurefunc RAISES on
        -- one, and this used to run in the middle of building the window - so
        -- the sheet was left half-built for the session, since its builder
        -- early-returns on a frame that exists. Truthiness cannot tell the two
        -- apart; type can.
        state.hooked, state.hookedScripts, state.hookedOwner = false, false, false
        _G.GameTooltip = { HookScript = function() end, GetOwner = function() end,
                           SetOwner = {} }
        local ok = pcall(AltStable.InstallTooltipSkin)
        check("a SetOwner that is not a function does not raise", ok == true)

        _G.GameTooltip = heldTip
        state.hooked, state.hookedScripts, state.hookedOwner = held[1], held[2], held[3]
    end

    -- A TOOLTIP WHOSE BORDER WE DO NOT RECOGNISE IS LEFT ALONE - which means
    -- no material either, not "material over a stock border". NineSlice is
    -- where an 11.x client keeps it and that is unverified on Forever, so this
    -- is the path a wrong guess actually takes.
    do
        local state = AltStable._test.TooltipState()
        local heldTip, heldG, heldApplied = _G.GameTooltip, state.g, state.applied
        state.g, state.applied = nil, false
        local bare = CreateFrame("Frame", nil, UIParent)   -- no NineSlice
        bare.GetOwner = function() return ours end
        bare.IsShown = function() return true end
        _G.GameTooltip = bare
        AltStable.ReconcileTooltip()
        check("an unrecognised tooltip gets no material at all",
              state.applied == false and state.g == nil,
              ("applied=%s g=%s"):format(tostring(state.applied), tostring(state.g)))
        check("  and nothing was built on it", bare._glass == nil)

        -- A border we can hide but cannot READ is worse than one we cannot
        -- touch: the alpha we would have to give back is the thing we could
        -- not learn, so hiding it is a one-way trip.
        state.g, state.applied = nil, false
        local writeOnly = CreateFrame("Frame", nil, UIParent)
        writeOnly.GetOwner = function() return ours end
        writeOnly.IsShown = function() return true end
        writeOnly.NineSlice = { SetAlpha = function() end }   -- no GetAlpha
        _G.GameTooltip = writeOnly
        AltStable.ReconcileTooltip()
        check("a border we cannot read is left alone too",
              state.applied == false and state.g == nil,
              ("applied=%s"):format(tostring(state.applied)))
        _G.GameTooltip, state.g, state.applied = heldTip, heldG, heldApplied
    end

    -- FLAT NEVER TOUCHES IT. Not "looks the same" - never hooks, never hides.
    useSkin("flat")
    tt:Show(); tt:SetOwner(ours, "ANCHOR_RIGHT")
    AltStable.ReconcileTooltip()
    check("flat leaves the shared tooltip entirely alone",
          AltStable._test.TooltipState().applied == false)
    eq("  border untouched", ns:GetAlpha(), 1)
    tt:Hide()
    useSkin("clear")
end

------------------------------------------------------------
-- The CALL SITES, not the helpers (#97 phase 2)
------------------------------------------------------------
-- Every helper above has its own tests. What those cannot say is whether the
-- three surfaces ASK for the material - and replacing all three calls with
-- `if true then`, shipping the old flat backdrops and no glass at all, left
-- every suite green. The central deliverable was unasserted.

do
    useSkin("clear")
    dofile("Toasts.lua")

    -- The toast, built through its own path.
    if AltStable.ShowAggregateToast then
        pcall(AltStable.ShowAggregateToast, { { name = "A", class = "MAGE", cd = "x" } })
    end
    local toast = AltStable._test.ToastFrame and AltStable._test.ToastFrame()
    check("the toast is built", toast ~= nil)
    -- One profession's cooldowns: its icon, the Salt Shaker's included (#460).
    if toast and toast.icon then
        AltStable.ShowAggregateToast({ { charName = "A", charClass = "MAGE", cdName = "Salt Shaker",
                                         profKey = "Leatherworking" } })
        eq("  a Salt Shaker toast wears Leatherworking's icon", toast.icon:GetTexture(),
           "Interface/Icons/Trade_LeatherWorking")
        AltStable.ShowAggregateToast({ { charName = "A", charClass = "MAGE", cdName = "x", profKey = "Mining" } })
        eq("  a profession with no icon, the pocket watch", toast.icon:GetTexture(),
           "Interface/Icons/INV_Misc_PocketWatch_01")
    end
    if toast then
        check("  and wears the material", toast._glass ~= nil)
        -- Its close button hangs 2px OUTSIDE the frame, which is where the rim
        -- art is opaque - so it has to sit above the rim, not ten below it.
        if toast.closeBtn and toast._glass and toast._glass.top then
            check("  with the close button above the rim",
                  toast.closeBtn:GetFrameLevel() >= toast._glass.top:GetFrameLevel(),
                  ("close %s vs rim %s"):format(
                      tostring(toast.closeBtn:GetFrameLevel()),
                      tostring(toast._glass.top:GetFrameLevel())))
        end
        -- The BODY lines are what the denser popup tint exists to protect, and
        -- were the only text on the toast without a shadow.
        local line = AltStable._test.ToastLine and AltStable._test.ToastLine(1)
        if line then
            local sx, sy = line:GetShadowOffset()
            check("  and its body lines carry a shadow", sx ~= 0 or sy ~= 0,
                  ("%s,%s"):format(tostring(sx), tostring(sy)))
        end
    end
end

------------------------------------------------------------
-- The pill (LibGlass r5's Glass.Pill, #124): the portrait toast's toggle,
-- matching GlassChat's buttons beside the chat
------------------------------------------------------------
do
    useSkin("flat")
    local b = CreateFrame("Button", nil, UIParent)
    b:SetFrameLevel(5)
    eq("under flat, no pill", AltStable.SkinPill(b), nil)

    useSkin("clear")
    -- Poisoned, as for SkinWindow: the shared STYLE must be written by THIS call.
    Glass.STYLE.tint, Glass.STYLE.grain, Glass.STYLE.wash = { -1, -1, -1, -1 }, -1, -1
    b:SetHighlightTexture("Interface\Buttons\ButtonHilight-Square", "ADD")
    local pill, pg = AltStable.SkinPill(b)
    check("under glass, a pill", pill ~= nil and pg ~= nil)
    if pill then
        eq("  on the button", pill:GetParent(), b)
        eq("  one level under it", pill:GetFrameLevel(), 4)
        eq("  its rims there too, under the symbol", pg.top:GetFrameLevel(), 4)
        eq("  no grain", pg.grain:GetAlpha(), 0)
        eq("  no shadow", pg.shadow:GetAlpha(), 0)
        eq("  the highlight softened, not removed", b:GetHighlightTexture():GetAlpha(), 0.4)
        local preset, body = AltStable.Skin(), AltStable.SkinPopupTint()
        eq("  the chosen glass, not the library default: grain", Glass.STYLE.grain, preset.grain)
        eq("  wash", Glass.STYLE.wash, preset.wash)
        eq("  and the small surfaces' tint", Glass.STYLE.tint[4], body[4])
    end

    check("  no reflection unless asked", pg and pg.reflect == nil)
    local _, lit = AltStable.SkinPill(CreateFrame("Button", nil, UIParent), { size = "small", reflect = true })
    check("asked to reflect: lit from above (#633)", lit and lit.reflect and lit.reflect.rim and lit.reflect.top)
    eq("  its size passed on", lit and lit.size, "small")

    -- A library from before Pill (r4 and older) means no pill, not an error.
    local realPill = Glass.Pill
    Glass.Pill = nil
    eq("a library without Pill gives no pill", AltStable.SkinPill(CreateFrame("Button", nil, UIParent)), nil)
    Glass.Pill = realPill
end

-- The class colour on the window's glass: darkened, at the preset's opacity,
-- and only when asked for.
do
    RAID_CLASS_COLORS = RAID_CLASS_COLORS or {}
    local heldColour, heldClass = RAID_CLASS_COLORS.HUNTER, WoW.player.class
    RAID_CLASS_COLORS.HUNTER = { r = 0.67, g = 0.83, b = 0.45 }
    WoW.player.class = "HUNTER"
    local function tintOf(g) return g.tint._colorTexture end

    AltStableConfig.skinClassTint = false
    useSkin("clear")
    local g = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent))
    local before = { unpack(tintOf(g)) }
    eq("off: nothing to do", AltStable.SkinApplyClassTint(g), false)
    eq("  the glass left as built", tintOf(g)[1], before[1])

    AltStableConfig.skinClassTint = true
    useSkin("smoked")
    g = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent))
    eq("on: applied", AltStable.SkinApplyClassTint(g), true)
    local c = tintOf(g)
    -- Smoked takes less of it than clear: at its opacity a light class at 60%
    -- is a near-solid light body (review of #220).
    check("  the class colour at smoked's 30%",
          math.abs(c[1] - 0.201) < 1e-6 and math.abs(c[2] - 0.249) < 1e-6 and math.abs(c[3] - 0.135) < 1e-6,
          table.concat(c, ","))
    eq("  at the preset's own opacity", c[4], AltStable.SKINS.smoked.tint[4])

    -- Held for the session, as the skin is: the window is painted once.
    AltStableConfig.skinClassTint = false
    eq("a change waits for the reload", AltStable.SkinClassTint(), true)
    eq("  while the stored choice says so", AltStable.PendingSkinClassTint(), false)
    AltStableConfig.skinClassTint = true

    WoW.player.class = "NOSUCHCLASS"
    eq("a class with no colour: nothing", AltStable.SkinApplyClassTint(g), false)
    WoW.player.class = "HUNTER"
    eq("no glass (flat): nothing", AltStable.SkinApplyClassTint(nil), false)

    -- Held from the build even with no glass to paint: a flat window built
    -- with it off stays off for the session (review of #220).
    AltStableConfig.skinClassTint = false
    useSkin("flat")
    AltStable.SkinApplyClassTint(AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent)))
    AltStableConfig.skinClassTint = true
    eq("the build holds the choice, glass or not", AltStable.SkinClassTint(), false)

    RAID_CLASS_COLORS.HUNTER, WoW.player.class = heldColour, heldClass
    AltStableConfig.skinClassTint = nil
    useSkin("clear")
end

------------------------------------------------------------
-- The clean look (#230): LibGlass r6's preset, the default, held for the session
------------------------------------------------------------
do
    AltStableConfig.skinClean = nil
    useSkin("clear")
    eq("clean by default", AltStable.SkinClean(), true)
    local g = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent))
    eq("  thin rims", g and g.size, "thin")

    AltStableConfig.skinClean = false
    useSkin("clear")
    eq("Classic when chosen", AltStable.SkinClean(), false)
    g = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent))
    eq("  the classic rims", g and g.size, "large")
    eq("  the skin's grain", g and g.grain:GetAlpha(), AltStable.SKINS.clear.grain)
    local small = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent), "small")
    eq("  and on the small surfaces", small and small.size, "small")

    AltStableConfig.skinClean = true
    useSkin("smoked")
    eq("asked for: clean", AltStable.SkinClean(), true)
    g = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent))
    eq("  thin rims on the window", g and g.size, "thin")
    eq("  no grain, though the skin has some", g and g.grain:GetAlpha(), 0)
    eq("  the skin's wash all the same", Glass.STYLE.wash, AltStable.SKINS.smoked.wash)
    eq("  the body still the skin's", g and g.tint._colorTexture[4], AltStable.SKINS.smoked.tint[4])
    eq("  the rim's weight kept", Glass.STYLE.rimAlpha, 1)
    eq("  the preset's lighter shadow", Glass.STYLE.shadowAlpha, 0.30)
    small = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent), "small")
    eq("  thin rims on the small surfaces", small and small.size, "thin_small")
    local _, pg = AltStable.SkinPill(CreateFrame("Button", nil, UIParent))
    eq("  a pill without grain too", pg and pg.grain:GetAlpha(), 0)

    -- Held for the session: the surfaces are built in the look.
    AltStableConfig.skinClean = false
    eq("a change waits for the reload", AltStable.SkinClean(), true)
    eq("  while the stored choice says so", AltStable.PendingSkinClean(), false)
    g = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent))
    eq("  and later surfaces keep the look", g and g.size, "thin")

    -- The next session's choice takes: classic again, its grain back.
    useSkin("clear")
    g = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent))
    eq("classic again after the reload", g and g.size, "large")
    eq("  its grain back", g and g.grain:GetAlpha(), AltStable.SKINS.clear.grain)
    eq("  and its shadow", Glass.STYLE.shadowAlpha, 1)

    -- Picked with the skin, before any surface: whichever asks first.
    AltStableConfig.skinClean = true
    AltStable._ResetSkinCache()
    AltStable.SkinIsGlass()
    eq("the look is picked with the skin", Glass.STYLE.thinRim, true)
    AltStableConfig.skinClean = nil
    useSkin("clear")
    AltStable.SkinName()
end

------------------------------------------------------------
-- The reflective skin: LIBGLASS-WINDOW-STYLING.md on the sheet
------------------------------------------------------------
-- The shell is lit from above by LibGlass r9's Glass.Reflect, fitted to the
-- title bar; small surfaces are restrained panels with no reflection; the
-- white title band steps aside for the reflection instead of doubling it.

do
    AltStableConfig.skinClean = true
    useSkin("reflective")
    local preset = AltStable.SKINS.reflective
    check("the reflective skin exists", preset ~= nil and preset.reflective == true)
    check("  and is glass", AltStable.SkinIsGlass())

    local win = CreateFrame("Frame", nil, UIParent)
    local g = AltStable.SkinWindow(win, "large", { header = 30 })
    check("the shell is built", g ~= nil)
    local rf = g and g.reflect
    check("  lit by Glass.Reflect", rf ~= nil and rf.rim ~= nil and rf.top ~= nil)
    check("  with a header reflection, fitted to the title bar", rf and rf.header ~= nil
        and rf.header:GetHeight() == 30, rf and rf.header and tostring(rf.header:GetHeight()))
    -- The library reads alphas back in 1/255 steps (LibGlass r9 notes).
    local function near(a, b) return type(a) == "number" and math.abs(a - b) < 0.01 end
    check("  a faint base rim (0.12)", near(g and g.rim:GetAlpha(), 0.12), tostring(g and g.rim:GetAlpha()))
    check("  the dark rim at 0.55", near(g and g.dark:GetAlpha(), 0.55))
    check("  the shadow at 0.18", near(g and g.shadow:GetAlpha(), 0.18))
    check("  a masked backing under the tint", g and g.reflectBacking ~= nil
        and g.reflectBacking._sublevel == -7)
    eq("  the shell's tint alpha", Glass.STYLE.tint[4], 0.78)
    eq("  no wash", Glass.STYLE.wash, 0)

    -- A window with no header: no header layer, the rest still lit.
    local plain = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent), "large")
    check("a shell with no header gets no header reflection", plain and plain.reflect
        and plain.reflect.header == nil and plain.reflect.rim ~= nil)

    -- A popup: the small panel recipe.
    local p = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent), "small")
    check("a popup is not lit like the shell", p ~= nil and p.reflect == nil)
    check("  its rim at 0.22", near(p and p.rim:GetAlpha(), 0.22))
    eq("  in the popup tint", Glass.STYLE.tint[4], preset.popup[4])

    -- The title band steps aside; under clear it is still the white band.
    local bar = CreateFrame("Frame", nil, win)
    local bg, sep = bar:CreateTexture(), bar:CreateTexture()
    check("the title band is handled", AltStable.SkinTitleBand(bar, win, bg, sep))
    check("  and hidden: the reflection lights the header", not bg:IsShown())

    -- The table stays opaque, as in every skin.
    eq("the table is opaque", AltStable.SkinDataColor()[4], 1)

    -- An older library (no Reflect): the plain glass, no error.
    local held = Glass.Reflect
    Glass.Reflect = nil
    local old = AltStable.SkinWindow(CreateFrame("Frame", nil, UIParent), "large", { header = 30 })
    Glass.Reflect = held
    check("without Glass.Reflect the shell is plain glass", old ~= nil and old.reflect == nil)

    AltStableConfig.skinClean = nil
    useSkin("clear")
    AltStable.SkinName()
end

------------------------------------------------------------
-- The backing's opacity (#639): the player's, under every tab's table
------------------------------------------------------------
do
    useSkin("clear")
    local B = AltStable.BACKING
    AltStableConfig.backingOpacity = nil
    local d = AltStable.SkinDataColor()
    eq("the base surface stays opaque, for the popups over the sheet", d[4], 1)
    eq("the backing starts slightly translucent", AltStable.SkinBackingColor()[4], B.default)
    check("  in the surface's own colour",
          AltStable.SkinBackingColor()[1] == d[1] and AltStable.SkinBackingColor()[3] == d[3])
    eq("  the default is 95%", B.default, 0.95)

    local tex = CreateFrame("Frame", nil, UIParent):CreateTexture()
    local band = CreateFrame("Frame", nil, UIParent):CreateTexture()
    AltStable.PaintBacking(tex)
    AltStable.PaintBacking(band, "header")
    eq("a backing is painted at it", tex._colorTexture[4], 0.95)
    eq("  and its header band too", band._colorTexture[4], 0.95)
    check("  the band lifted from the surface", band._colorTexture[1] > d[1])

    eq("set: saved and returned", AltStable.SetBackingOpacity(0.7), 0.7)
    check("  saved", math.abs(AltStableConfig.backingOpacity - 0.7) < 1e-9)
    check("  every backing repainted at once", math.abs(tex._colorTexture[4] - 0.7) < 1e-9, tostring(tex._colorTexture[4]))
    check("  the header band too", math.abs(band._colorTexture[4] - 0.7) < 1e-9)
    check("  a band stays a band", band._colorTexture[1] > tex._colorTexture[1])
    check("to the step", math.abs(AltStable.SetBackingOpacity(0.83) - 0.85) < 1e-9)
    eq("never under the floor", AltStable.SetBackingOpacity(0.1), 0.5)
    eq("  saved at the floor", AltStableConfig.backingOpacity, 0.5)
    eq("never over opaque", AltStable.SetBackingOpacity(3), 1)
    eq("  opaque is the old table", tex._colorTexture[4], 1)
    AltStable.SetBackingOpacity(0.95)
    eq("the default saves as nothing", AltStableConfig.backingOpacity, nil)
    AltStableConfig.backingOpacity = 0.2
    eq("a value out of bounds on disk reads in bounds", AltStable.BackingOpacity(), 0.5)
    AltStableConfig.backingOpacity = "x"
    eq("  a value that isn't a number reads as the default", AltStable.BackingOpacity(), 0.95)
    AltStableConfig.backingOpacity = nil

    useSkin("flat")
    AltStable.SkinName()
    AltStableConfig.backingOpacity = 0.6
    check("flat: untouched", AltStable.SkinBackingColor()[4] == AltStable.C.BG_ROW_ODD[4])
    AltStable.PaintBacking(band, "header")
    eq("  its header too", band._colorTexture[4], AltStable.C.BG_HEADER[4])
    AltStableConfig.backingOpacity = nil
    useSkin("clear")
    AltStable.SkinName()
end

------------------------------------------------------------
-- The addon's button (#702): the game's red one stood out of every skin
------------------------------------------------------------
for _, skin in ipairs({ "clear", "flat" }) do
    useSkin(skin)
    local b = AltStable.MakeButton(UIParent, 110, 22, "Close")
    local function Fill() return b.bg._colorTexture end
    local function Run(script, ...) local fn = b:GetScript(script); if fn then fn(b, ...) end end
    local idle = Fill()[1]
    eq(skin .. ": a button says what it was given", b:GetText(), "Close")
    local r, g = b.label:GetTextColor()
    check("  in gold", r == 1 and g > 0.7 and g < 0.9)
    check("  with a thin edge in the accent", #b.edges == 4 and b.edges[1]._colorTexture[2] == select(2, AltStable.GetAccentRGB()))
    Run("OnEnter")
    local hover = Fill()[1]
    check("  hovered: lighter", hover > idle)
    Run("OnMouseDown")
    check("  pressed: darker than either", Fill()[1] < idle)
    Run("OnMouseUp")
    eq("  let go: hovered again", Fill()[1], hover)
    Run("OnMouseDown"); Run("OnHide")
    eq("  hidden while pressed: idle when it shows again", Fill()[1], idle)

    local edge = b.edges[1]._colorTexture[4]
    b:SetEnabled(false); Run("OnDisable")
    r = b.label:GetTextColor()
    check("  disabled: grey words, a fainter edge", r < 0.5 and b.edges[1]._colorTexture[4] < edge)
    Run("OnEnter")
    eq("    and no lighter under the mouse", Fill()[1], idle)
    Run("OnLeave")
    b:SetEnabled(true); Run("OnEnable")

    b:SetSelected(true)
    r, g = b.label:GetTextColor()
    check("  selected: white words, the accent in the well", r == 1 and g == 1 and Fill()[1] > idle)
    eq("    its edge whole", b.edges[1]._colorTexture[4], 1)
    b:SetEnabled(false); Run("OnDisable")
    r, g = b.label:GetTextColor()
    check("    also while disabled, as the tab you are on is", r == 1 and g == 1)
    b:SetEnabled(true); Run("OnEnable")
    b:SetSelected(false)
    eq("    and back", Fill()[1], idle)

    -- A coloured run in the label stays as it was given.
    b:SetText("Audit |cffffd100(6)|r")
    Run("OnEnter"); b:SetSelected(true)
    eq("  a colour in the words is kept", b:GetText(), "Audit |cffffd100(6)|r")
    b:SetSelected(false); Run("OnLeave")
    b.textColor = { 1, 1, 1 }; b:Paint()
    r, g = b.label:GetTextColor()
    check("  other words' colour than gold", r == 1 and g == 1)
end
-- The accent changed in Options: every button made follows.
do
    local heldAccent = AltStable.GetAccentRGB
    local b = AltStable.MakeButton(UIParent, 110, 22, "Close")
    AltStable.GetAccentRGB = function() return 0.2, 0.3, 0.4 end
    AltStable.ApplyTheme()
    eq("another accent: the edge follows", b.edges[1]._colorTexture[1], 0.2)
    AltStable.GetAccentRGB = heldAccent
end

WoW.finish("test_glass", passed, failed)
