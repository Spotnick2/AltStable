------------------------------------------------------------
-- EntranceMap.lua - where a dungeon's entrance is, on the zone's map (#771)
--
-- The tiles the world map draws, with the zone's whole explored art over them
-- (RealsMaps.lua: without it a zone is bare parchment), zoomed on the
-- entrance. The camera flies in
-- from the whole continent when the map appears; another dungeon's zone flies
-- out first, then in. The same behaviour as Loremaster's map (#398, the
-- owner's choice), but none of its code is needed: either plugin can be off.
--
-- Every client call is guarded. A zone without a map answers nil from E.Art,
-- and the caller shows something else; a zone the client doesn't place on a
-- continent shows without the flight.
------------------------------------------------------------

local SI = AltStable and AltStable.RaidsPlugin
if not SI then return end

local E = {}
SI.EntranceMap = E

local ZOOM = 1.5                       -- at rest: the zone this much wider than the panel
local ZOOM_IN, ZOOM_OUT = 0.55, 0.35   -- seconds, Loremaster's

local function Call(name, ...)
    local fn = C_Map and C_Map[name]
    if not fn then return nil end
    local ok, a, b, c, d = pcall(fn, ...)
    if ok then return a, b, c, d end
end

-- A map's first layer. Kept once read; one the client doesn't give is asked
-- again at the next drawing.
local arts, zooms = {}, {}
function E.Art(map)
    if not map or arts[map] then return map and arts[map] or nil end
    local layers, tiles = Call("GetMapArtLayers", map), Call("GetMapArtLayerTextures", map, 1)
    local l = type(layers) == "table" and layers[1]
    if not l or type(tiles) ~= "table" or #tiles == 0 then return nil end
    local w, h, tw, th = tonumber(l.layerWidth), tonumber(l.layerHeight), tonumber(l.tileWidth), tonumber(l.tileHeight)
    if not (w and h and tw and th and w > 0 and h > 0 and tw > 0 and th > 0) then return nil end
    arts[map] = { w = w, h = h, tw = tw, th = th, tiles = tiles }
    return arts[map]
end

-- Where a zone sits on its continent (0-1), with the continent's art; or nil.
function E.Continent(map)
    if zooms[map] then return zooms[map] end
    local info = Call("GetMapInfo", map)
    for _ = 1, 6 do
        local parent = type(info) == "table" and tonumber(info.parentMapID)
        if not parent or parent <= 0 then return nil end
        info = Call("GetMapInfo", parent)
        -- 2 = Enum.UIMapType.Continent, 1 = World: the first one up the chain.
        local kind = type(info) == "table" and tonumber(info.mapType)
        if kind and kind <= 2 then
            local art = E.Art(parent)
            local x0, x1, y0, y1 = Call("GetMapRectOnMap", map, parent)
            x0, x1, y0, y1 = tonumber(x0), tonumber(x1), tonumber(y0), tonumber(y1)
            if art and x0 and x1 and y0 and y1 and x1 > x0 and y1 > y0 then
                zooms[map] = { map = parent, art = art, x0 = x0, x1 = x1, y0 = y0, y1 = y1 }
            end
            return zooms[map]
        end
    end
end

function E.Forget() arts, zooms = {}, {} end

------------------------------------------------------------
-- Drawing
------------------------------------------------------------

local function Disc(f, size, level)
    local t = f.zone:CreateTexture(nil, "OVERLAY", nil, level)
    t:SetSize(size, size)
    t:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")     -- a white disc
    if level > 1 then t:SetPoint("CENTER", f.halo, "CENTER", 0, 0) end
    return t
end

function E.Paint(f, r, g, b)
    f.ring:SetVertexColor(r, g, b, 1)
    f.pin:SetVertexColor(r, g, b, 1)
end

function E.Build(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetClipsChildren(true)
    f.back, f.tiles, f.over = {}, {}, {}   -- the continent's, the zone's, its explored art
    f.zone = CreateFrame("Frame", nil, f)      -- a frame, to fade as one
    f.zone:SetAllPoints()
    f.zone:SetFrameLevel(f:GetFrameLevel() + 1)
    -- The entrance: a dot in a ring of the theme's accent, on a dark halo, to
    -- stand out on any map.
    -- One at a time: each of the others is centred on the halo.
    f.halo = Disc(f, 24, 1)
    f.ring = Disc(f, 17, 2)
    f.gap = Disc(f, 13, 3)
    f.pin = Disc(f, 7, 4)
    f.halo:SetVertexColor(0, 0, 0, 0.55)
    f.gap:SetVertexColor(0, 0, 0, 1)
    -- Closed or covered: it flies in again the next time it is seen.
    f:SetScript("OnHide", function(self) self.cam = nil; self:SetScript("OnUpdate", nil) end)
    f:SetScript("OnShow", function(self) if self.place then E.Show(self, self.place) end end)
    return f
end

-- The next texture of a pool, on a piece of a map; nothing outside the panel.
local function Piece(f, pool, n, parent, level, file, x, y, w, h, u, v, shade)
    if x >= f.w or y >= f.h or x + w <= 0 or y + h <= 0 then return n end
    local t = pool[n + 1]
    if not t then
        t = parent:CreateTexture(nil, "ARTWORK", nil, level)
        pool[n + 1] = t
    end
    if t.file ~= file then t:SetTexture(file); t.file = file end
    t:SetTexCoord(0, u, 0, v)
    t:SetVertexColor(shade, shade, shade, 1)
    t:SetSize(w, h)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", f, "TOPLEFT", x, -y)
    t:Show()
    return n + 1
end

local function HideFrom(pool, n) for i = n, #pool do pool[i]:Hide() end end

-- A map's tiles: its top left at x, y, w x h big.
local function LayTiles(f, pool, parent, art, x, y, w, h, shade)
    local cols, n = math.ceil(art.w / art.tw), 0
    local tw, th = art.tw * w / art.w, art.th * h / art.h
    for i, file in ipairs(art.tiles) do
        n = Piece(f, pool, n, parent, 0, file, x + (i - 1) % cols * tw, y + math.floor((i - 1) / cols) * th,
                  tw, th, 1, 1, shade)
    end
    HideFrom(pool, n + 1)
end

-- The part of a 256-pixel tile that is used, and of its file: the last one of
-- a row or a column is cut, its file the next power of two (as Blizzard's
-- MapExplorationDataProvider lays them).
local OVER = 256
local function Cut(size, i)
    local used = math.min(OVER, size - i * OVER)
    local file = 16
    while file < used do file = file * 2 end
    return used, used / file
end

-- The zone's explored art, over its tiles.
local function LayOver(f, map, art, x, y, w, h)
    local sx, sy, n = w / art.w, h / art.h, 0
    for _, o in ipairs(SI.RealsMaps and SI.RealsMaps[map] or {}) do
        local cols = math.ceil(o[1] / OVER)
        for i = 0, #o - 5 do
            local col, line = i % cols, math.floor(i / cols)
            local uw, u = Cut(o[1], col)
            local uh, v = Cut(o[2], line)
            n = Piece(f, f.over, n, f.zone, 1, o[5 + i], x + (o[3] + col * OVER) * sx, y + (o[4] + line * OVER) * sy,
                      uw * sx, uh * sy, u, v, 1)
        end
    end
    HideFrom(f.over, n + 1)
end

-- A start that keeps `size` over the whole of `room`, as near `at` as it can.
local function Over(room, size, at)
    return math.min(0, math.max(room - size, room / 2 - at))
end

local function Ease(t) return t * t * (3 - 2 * t) end

function E.Draw(f)
    local cam, w, h = f.cam, f.w, f.h
    local art, zoom, place = cam.art, cam.zoom, cam.place
    -- The zone at rest, the entrance as near the middle as its edges allow.
    local s = math.max(w * ZOOM / art.w, h / art.h)
    local zw, zh = art.w * s, art.h * s
    -- Another door of the same zone: the camera slides to it.
    local from, m = cam.from or place, cam.from and Ease(cam.slide) or 1
    local zx = Over(w, zw, (from.x + (place.x - from.x) * m) * zw)
    local zy = Over(h, zh, (from.y + (place.y - from.y) * m) * zh)
    local alpha, back = 1, zoom and cam.t < 1
    if back then
        local ca, e = zoom.art, Ease(cam.t)
        local rw, rh = zoom.x1 - zoom.x0, zoom.y1 - zoom.y0
        -- The continent over the panel, the zone in sight; at the end, its
        -- rect lands on the zone at rest. The scale goes by ratio, the point
        -- in the panel's middle in a line.
        local s0 = math.max(w / ca.w, h / ca.h)
        local s1 = zw / (rw * ca.w)
        local x0 = (w / 2 - Over(w, ca.w * s0, (zoom.x0 + rw / 2) * ca.w * s0)) / (ca.w * s0)
        local y0 = (h / 2 - Over(h, ca.h * s0, (zoom.y0 + rh / 2) * ca.h * s0)) / (ca.h * s0)
        local x1, y1 = zoom.x0 + (w / 2 - zx) / (ca.w * s1), zoom.y0 + (h / 2 - zy) / (ca.h * s1)
        local sc = s0 * (s1 / s0) ^ e
        local cw, ch = ca.w * sc, ca.h * sc
        local ox, oy = w / 2 - (x0 + (x1 - x0) * e) * cw, h / 2 - (y0 + (y1 - y0) * e) * ch
        LayTiles(f, f.back, f, ca, ox, oy, cw, ch, 1 - 0.6 * e)
        zx, zy, zw, zh = ox + zoom.x0 * cw, oy + zoom.y0 * ch, rw * cw, rh * ch
        alpha = math.min(1, e * 1.6)
    end
    if not back then HideFrom(f.back, 1) end
    LayTiles(f, f.tiles, f.zone, art, zx, zy, zw, zh, 1)
    LayOver(f, place.map, art, zx, zy, zw, zh)
    f.zone:SetAlpha(alpha)
    f.halo:ClearAllPoints()
    f.halo:SetPoint("CENTER", f, "TOPLEFT", zx + place.x * zw, -(zy + place.y * zh))
end

------------------------------------------------------------
-- The camera
------------------------------------------------------------

-- The world map's own sounds, as Loremaster's zoom plays them.
local function Sound(name)
    local id = SOUNDKIT and SOUNDKIT[name]
    if id then pcall(PlaySound, id) end
end

local function NewCam(place)
    local zoom = E.Continent(place.map)
    if zoom then Sound("IG_QUEST_LOG_OPEN") end
    return { place = place, art = E.Art(place.map), zoom = zoom, t = zoom and 0 or 1 }
end

local function Moving(cam) return cam.next ~= nil or cam.t < 1 or cam.from ~= nil end

function E.Tick(f, elapsed)
    local cam = f.cam
    if cam.next then
        cam.t = cam.t - elapsed / ZOOM_OUT
        if cam.t <= 0 then
            cam = NewCam(cam.next)
            f.cam = cam
        end
    else
        cam.t = math.min(1, cam.t + elapsed / ZOOM_IN)
        if cam.from then
            cam.slide = cam.slide + elapsed / ZOOM_OUT
            if cam.slide >= 1 then cam.from = nil end
        end
    end
    E.Draw(f)
    if not Moving(cam) then f:SetScript("OnUpdate", nil) end
end

-- Shows a place, { map, x, y } (0-1), in a frame of f.w x f.h. The caller has
-- checked E.Art. The same zone again (a redraw, another wing) keeps the
-- camera down, sliding to another door, or turns it back if it was leaving.
function E.Show(f, place)
    f.place = place
    if not f:IsVisible() then return end        -- OnShow draws it
    local cam = f.cam
    if cam and cam.place.map == place.map then
        local was = cam.place
        if was.x ~= place.x or was.y ~= place.y then
            -- From where it is, if it was sliding already.
            local m = cam.from and Ease(cam.slide) or 1
            local x0, y0 = cam.from and cam.from.x or was.x, cam.from and cam.from.y or was.y
            cam.from, cam.slide = { x = x0 + (was.x - x0) * m, y = y0 + (was.y - y0) * m }, 0
        end
        cam.place, cam.next = place, nil
    elseif cam and cam.zoom and cam.t > 0 then
        if not cam.next then Sound("IG_QUEST_LOG_CLOSE") end
        cam.next = place
    else
        f.cam = NewCam(place)
    end
    E.Draw(f)
    f:SetScript("OnUpdate", Moving(f.cam) and E.Tick or nil)
end
