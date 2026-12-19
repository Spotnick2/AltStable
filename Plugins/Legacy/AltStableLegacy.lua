------------------------------------------------------------
-- AltStableLegacy - Forever's Legacy Challenges across every alt (#373)
--
-- What the client gives, measured on 1.60.1.70959 (forever-api-notes.md,
-- "Legacy Challenges: one state per Battle.net account"), and the design
-- follows it:
--
--   * A challenge is an achievement worth Legacy points
--     (C_Traits.GetTraitCurrencyForAchievement(4225, id) > 0), found by walking
--     the achievement categories as Blizzard's own Legacy window does. 65 of
--     them, readable from PLAYER_LOGIN on.
--   * Completion AND criteria are one state per Battle.net account: every
--     character of both WoW accounts read the same. So this plugin reads it
--     live and syncs nothing; the other WoW account reads the same thing.
--     wasEarnedByMe is true everywhere and earnedBy empty: nobody is named as
--     the one who earned a challenge.
--   * A craft challenge's criterion holds the account's best skill in that
--     craft, alts we never saw included. A class challenge has no criteria, so
--     its progress comes from the levels AltStable holds for our own alts.
--   * Explorer is the per-character exception: Explore Azeroth's progress is
--     read on the character playing and kept per GUID, here only.
--   * The points are the renown level of the Legacy Track (faction 2802), out
--     of GetMaxAvailableTraitCurrency(4225, false); its rewards are that
--     track's levels.
--
-- What is never shown as a number it does not know: a challenge list that
-- did not read is "Not read yet", a criterion list that did not read keeps
-- the last good one, and a threshold an alt reached on a challenge that is
-- still open is "~" (credit unknown), never "Gain 0 levels".
--
-- AltStableLegacyDB (this WoW account only, never synced):
--   explore[guid] = { parts = { { name, done, n } }, done, at }
--   open[sectionKey] = true   -- a section the owner expanded
--   expanded[achievementID] = true   -- a checklist the owner opened
--   stars[pool][achievementID] = true   -- the Bucket List, per ID set
--   view = "challenges" | "bucket", thisChar = true   -- the last view, filter
--
-- LoadOnDemand: registers on PLAYER_LOGIN, or right away when enabled later.
------------------------------------------------------------

local D = AltStable.LegacyData

AltStableLegacyDB = AltStableLegacyDB or {}

local ADDON_ID = "legacy"
local L = { expanded = {} }

local PAD        = 10
local HEADER_H   = 38     -- the title and the view tab
local ROW_H      = 22
local TITLE_ROW  = 24     -- a grid's title line
local SECTION_H  = 24
local CRIT_H     = 18
local CELL_W     = 58     -- a class tier: "21/45"
local CRAFT_W    = 66     -- a craft tier: "150/225" (about 51) beside its star (12)
local STAR_GAP   = 12   -- a grid cell's star (11) and a hair, kept clear of its text
local GAP        = 12
local GRID_MIN_W = 400    -- two grids side by side from 2 x this
local PREFERRED_PANEL_W = 900
local MIN_PANEL_W, MIN_PANEL_H = 460, 360
L.MIN_PANEL_W = MIN_PANEL_W   -- the Legacy window's drawer declares it (Drawers.lua)

local CHECK = "|TInterface\\RAIDFRAME\\ReadyCheck-Ready:14:14|t"
local DASH  = "|cff666666\226\128\148|r"   -- an em dash
local GOLD  = { 1, 0.82, 0 }

local panel, scroll, content, poolFS, emptyFS

------------------------------------------------------------
-- Small helpers
------------------------------------------------------------

local function DB()
    if type(AltStableLegacyDB) ~= "table" then AltStableLegacyDB = {} end
    local db = AltStableLegacyDB
    if type(db.explore) ~= "table" then db.explore = {} end
    if type(db.open) ~= "table" then db.open = {} end
    if type(db.expanded) ~= "table" then db.expanded = {} end
    if type(db.stars) ~= "table" then db.stars = {} end
    return db
end

-- The Legacy calls are read through rawget: a build without one of them
-- leaves this plugin with nothing to show, never with an error.
local function G(name) return rawget(_G, name) end
local function Api(ns, name)
    local t = rawget(_G, ns)
    return type(t) == "table" and t[name] or nil
end
local function Try(fn, ...)
    if type(fn) ~= "function" then return false end
    return pcall(fn, ...)
end

local function Color(key, fallback)
    local c = AltStable.C and AltStable.C[key]
    return c or fallback
end

local function ClassHex(class)
    if AltStable.ClassColor and class then return AltStable.ClassColor(class) end
    return "|cffffffff"
end

local function HideTip() GameTooltip:Hide() end

-- 42000 as 42,000.
function L.Number(n)
    local s = tostring(math.floor(tonumber(n) or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

------------------------------------------------------------
-- Reading the client
------------------------------------------------------------

-- Every criterion of an achievement, or nil when the list did not read.
function L.ReadCriteria(id)
    local ok, n = Try(G("GetAchievementNumCriteria"), id)
    if not ok or type(n) ~= "number" then return nil end
    local list = {}
    for i = 1, n do
        local okC, text, ctype, done, q, req, _, _, asset, _, cid = Try(G("GetAchievementCriteriaInfo"), id, i)
        if not okC then return nil end
        list[i] = { text = text, type = ctype, done = done and true or false,
                    q = tonumber(q), req = tonumber(req), asset = asset, id = cid }
    end
    return list
end

-- The renown track's rewards, one per level that has one.
function L.ReadRewards()
    local out = {}
    local ok, levels = Try(Api("C_MajorFactions", "GetRenownLevels"), D.FACTION)
    if not ok or type(levels) ~= "table" then return out end
    for _, lv in ipairs(levels) do
        local level = type(lv) == "table" and tonumber(lv.level) or nil
        local okR, rewards = Try(Api("C_MajorFactions", "GetRenownRewardsForLevel"), D.FACTION, level)
        if level and okR and type(rewards) == "table" then
            for _, r in ipairs(rewards) do
                if type(r) == "table" and r.itemID then
                    out[#out + 1] = { level = level, itemID = r.itemID, name = r.name }
                    break
                end
            end
        end
    end
    table.sort(out, function(a, b) return a.level < b.level end)
    return out
end

-- The whole state, read live. `prev` is the last good read: what this read
-- could not see, it keeps.
--   * a challenge seen completed stays completed (a later read never
--     un-earns it);
--   * a criterion list that did not read, or came back empty where the last
--     read had parts, keeps the last one: the full challenge list does not
--     prove the criteria are ready;
--   * a list that is empty, or under half the last one, is not a read at all.
function L.Read(prev)
    local ok, cats = Try(G("GetCategoryList"))
    if not ok or type(cats) ~= "table" then return prev, "no categories" end
    local s = { challenges = {}, order = {}, inA = 0, inB = 0 }
    local before = prev and prev.challenges or {}
    for _, cat in ipairs(cats) do
        local okN, total = Try(G("GetCategoryNumAchievements"), cat, true)
        for i = 1, (okN and tonumber(total) or 0) do
            local okA, id, name, _, completed, month, day, year, desc, _, icon = Try(G("GetAchievementInfo"), cat, i)
            local okP, pts = Try(Api("C_Traits", "GetTraitCurrencyForAchievement"), D.CURRENCY, id)
            if okA and id and okP and (tonumber(pts) or 0) > 0 then
                local old = before[id]
                local c = { id = id, name = name, cat = cat, desc = desc, icon = icon,
                            completed = (completed or (old and old.completed)) and true or false }
                if completed and month and day and year then
                    c.date = ("%d-%02d-%02d"):format(year < 100 and 2000 + year or year, month, day)
                elseif old then
                    c.date = old.date
                end
                local crit = L.ReadCriteria(id)
                if old and old.criteria and (not crit or (#crit == 0 and #old.criteria > 0)) then
                    crit = old.criteria
                end
                c.criteria = crit
                s.challenges[id] = c
                s.order[#s.order + 1] = id
                local g = D.GRID[id]
                if g then
                    if g[4] == "B" then s.inB = s.inB + 1 else s.inA = s.inA + 1 end
                end
            end
        end
    end
    if #s.order == 0 then return prev, "empty list" end
    s.pool = (s.inB > s.inA) and "B" or "A"
    -- Every challenge of the last complete read, in the same pool, must be
    -- here again: a read that lost even one category (a skipped Dungeons)
    -- would otherwise drop its earned challenges and show it as 0 / 0 (Codex
    -- on #381). A list that grew is fine; a new pool is a new list.
    if prev and prev.pool == s.pool then
        for _, id in ipairs(prev.order) do
            if not s.challenges[id] then return prev, "partial list" end
        end
    end
    local okR, level = Try(Api("C_MajorFactions", "GetCurrentRenownLevel"), D.FACTION)
    s.points = (okR and tonumber(level)) or (prev and prev.points) or nil
    local okM, max = Try(Api("C_Traits", "GetMaxAvailableTraitCurrency"), D.CURRENCY, false)
    s.max = (okM and tonumber(max)) or (prev and prev.max) or nil
    s.rewards = L.ReadRewards()
    if #s.rewards == 0 and prev then s.rewards = prev.rewards end
    s.at = time()
    return s
end

-- Explore Azeroth on the character playing: its continents' parts, kept per
-- GUID. A part list that does not read leaves the stored one alone.
function L.ReadExplore()
    local guid = UnitGUID("player")
    if not guid then return end
    local crit = L.ReadCriteria(D.EXPLORE_AZEROTH)
    if not crit or #crit == 0 then return end
    local parts = {}
    for _, c in ipairs(crit) do
        if c.asset and c.asset ~= 0 then
            local sub = L.ReadCriteria(c.asset)
            if not sub or #sub == 0 then return end
            local done = 0
            for _, x in ipairs(sub) do if x.done then done = done + 1 end end
            parts[#parts + 1] = { name = c.text, done = done, n = #sub }
        end
    end
    if #parts == 0 then return end
    local okA, _, _, _, completed = Try(G("GetAchievementInfo"), D.EXPLORE_AZEROTH)
    DB().explore[guid] = { parts = parts, done = (okA and completed) and true or nil, at = time() }
end

------------------------------------------------------------
-- The model: pure, from a read and the alts we hold
------------------------------------------------------------

-- Our own alts only: scanned here, or proven our own account's. A friend's
-- characters in the roster cannot earn our challenges. Hidden ones are left
-- out, as the sheet leaves them out.
function L.OwnAlts()
    local out = {}
    for guid, c in pairs(AltStableDB or {}) do
        if type(c) == "table" and c.name and (c.scannedHere or c.provKind == "own-account")
           and not (AltStable.IsCharacterLeftOut and AltStable.IsCharacterLeftOut(guid)) then
            out[#out + 1] = { guid = guid, name = c.name, class = c.class,
                              level = tonumber(c.level) or 0, rec = c }
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

local function Sectioned(cat)
    for _, sec in ipairs(D.SECTIONS) do if sec.cats[cat] then return true end end
    return false
end

-- One grid row's three cells, given the progress `have` toward each
-- threshold (nil: nobody to advance it).
local function Cells(byKey, kind, key, have)
    local cells, open, done, total = {}, false, 0, 0
    for i, t in ipairs(D.TIERS[kind]) do
        local c = byKey[kind .. ":" .. key .. ":" .. t]
        local cell = { ch = c, need = t, have = have }
        if not c then
            cell.state = "unknown"
        else
            total = total + 1
            if c.completed then
                cell.state = "done"; done = done + 1
            elseif not have or have <= 0 then
                cell.state = "none"
            elseif have >= t then
                cell.state = "credit"
            elseif not open then
                cell.state = "progress"; open = true
            else
                cell.state = "later"
            end
        end
        cells[i] = cell
    end
    return cells, done, total
end

-- A checklist challenge's row: progress, its parts (missing first), and the
-- one thing left when only one is.
function L.ChallengeRow(c, secKey)
    local r = { ch = c, id = c.id, done = c.completed, sec = secKey, parts = {} }
    local crit = c.criteria
    if crit and #crit == 1 and crit[1].type == 8 and crit[1].asset == D.EXPLORE_AZEROTH then
        -- Explorer: per character. The one named is the furthest along of
        -- the characters seen here (each one's own reading, never a sum),
        -- and only once someone has explored anything at all: a name beside
        -- 0/43 would look like a choice.
        r.perChar = true
        r.seen = {}
        local bestDone, bestN, best
        for guid, e in pairs(DB().explore) do
            local rec = AltStableDB and AltStableDB[guid]
            local d, n = 0, 0
            for _, p in ipairs(e.parts or {}) do d = d + (p.done or 0); n = n + (p.n or 0) end
            if type(rec) == "table" and rec.name and n > 0 then
                r.seen[#r.seen + 1] = { name = rec.name, class = rec.class, value = d, total = n }
                if not best or d > bestDone or (d == bestDone and rec.name < best.rec.name) then
                    best, bestDone, bestN = { rec = rec, e = e }, d, n
                end
            end
        end
        table.sort(r.seen, function(a, b)
            if a.value ~= b.value then return a.value > b.value end
            return a.name < b.name
        end)
        r.total = best and bestN or nil
        r.have = best and bestDone or nil
        if best and bestDone > 0 then
            r.char, r.charClass = best.rec.name, best.rec.class
            for _, p in ipairs(best.e.parts) do
                r.parts[#r.parts + 1] = { text = p.name, done = p.done >= p.n, q = p.done, req = p.n }
            end
        end
    elseif not crit then
        r.unknown = true
        return r
    elseif #crit == 0 then
        r.nocrit = true
        return r
    else
        r.char = "Account"
        if #crit == 1 and (crit[1].req or 0) > 1 then
            -- One counted criterion (a reputation): the number is the row;
            -- a part list would only repeat it.
            r.numeric = true
            r.have, r.total = math.min(crit[1].q or 0, crit[1].req), crit[1].req
            return r
        elseif #crit == 1 then
            -- One plain criterion (a Field of Honor week) is the challenge
            -- itself: "0/1" and "Complete <its name>" would say nothing more.
            -- No "Account" either, as on the rank rows beside it: there is no
            -- progress to attribute to anyone.
            r.nocrit, r.char = true, nil
            return r
        end
        local d = 0
        for _, x in ipairs(crit) do if x.done then d = d + 1 end end
        r.have, r.total = d, #crit
        for _, x in ipairs(crit) do
            r.parts[#r.parts + 1] = { text = x.text, done = x.done, q = x.q, req = x.req }
        end
    end
    -- Missing first, each half in the game's order.
    for i, p in ipairs(r.parts) do p.order = i end
    table.sort(r.parts, function(a, b)
        if a.done ~= b.done then return not a.done end
        return a.order < b.order
    end)
    local missing = {}
    for _, p in ipairs(r.parts) do if not p.done then missing[#missing + 1] = p end end
    if not r.done and #missing == 1 and not r.numeric and not r.perChar then
        local verb = (secKey == "dungeons" and "Finish ") or (secKey == "raids" and "Defeat ") or ""
        r.action = verb .. tostring(missing[1].text)
    end
    return r
end

-- Where a section's progress is: the open challenge furthest along (by
-- share done), for its collapsed line. Nothing when nothing has started.
function L.Focus(rows)
    local best, bestShare
    for _, r in ipairs(rows) do
        if not r.done and r.have and r.total and r.total > 0 and r.have > 0 then
            local share = r.have / r.total
            if not best or share > bestShare then best, bestShare = r, share end
        end
    end
    return best
end

local UNITS = { dungeons = " dungeons", raids = " bosses" }

-- "Experienced Spelunker · 2/10 dungeons"
function L.FocusText(sec)
    local r = sec.focus
    if not r then return "" end
    if r.numeric then
        return ("%s \194\183 %s / %s"):format(r.ch.name, L.Number(r.have), L.Number(r.total))
    end
    return ("%s \194\183 %d/%d%s"):format(r.ch.name, r.have, r.total, UNITS[sec.key] or "")
end

function L.Model(s, alts)
    local m = { classes = {}, crafts = {}, sections = {}, read = s ~= nil, pool = s and s.pool }
    local byKey = {}
    if s then
        for id, c in pairs(s.challenges) do
            local g = D.GRID[id]
            if g then byKey[g[1] .. ":" .. g[2] .. ":" .. g[3]] = c end
        end
    end

    m.classDone, m.classTotal = 0, 0
    for _, class in ipairs(D.CLASSES) do
        local best
        for _, a in ipairs(alts) do
            if a.class == class and (not best or a.level > best.level) then best = a end
        end
        local cells, done, total = Cells(byKey, "class", class, best and best.level)
        local others = {}
        for _, a in ipairs(alts) do
            if a.class == class then others[#others + 1] = { name = a.name, class = a.class, value = a.level } end
        end
        table.sort(others, function(x, y) return x.value > y.value end)
        m.classes[#m.classes + 1] = { key = class, label = D.CLASS_NAMES[class], best = best, cells = cells,
                                      others = others }
        m.classDone, m.classTotal = m.classDone + done, m.classTotal + total
    end

    m.craftDone, m.craftTotal = 0, 0
    for _, craft in ipairs(D.CRAFTS) do
        -- The game's figure first: the account's best, alts we never saw too.
        local skill
        for _, t in ipairs(D.TIERS.craft) do
            local c = byKey["craft:" .. craft .. ":" .. t]
            local crit = c and c.criteria and c.criteria[1]
            if crit and crit.q then skill = math.max(skill or 0, crit.q) end
        end
        local derived = 0
        for _, a in ipairs(alts) do
            local v = tonumber(a.rec["prof_" .. craft])
            if v and v > derived then derived = v end
        end
        if not skill and derived > 0 then skill = derived end
        local crafter
        if skill and skill > 0 then
            for _, a in ipairs(alts) do
                if tonumber(a.rec["prof_" .. craft]) == skill then crafter = a; break end
            end
        end
        local cells, done, total = Cells(byKey, "craft", craft, skill)
        local others = {}
        for _, a in ipairs(alts) do
            local v = tonumber(a.rec["prof_" .. craft])
            if v and v > 0 then others[#others + 1] = { name = a.name, class = a.class, value = v } end
        end
        table.sort(others, function(x, y) return x.value > y.value end)
        m.crafts[#m.crafts + 1] = { key = craft, label = craft, skill = skill, crafter = crafter, cells = cells,
                                    others = others }
        m.craftDone, m.craftTotal = m.craftDone + done, m.craftTotal + total
    end

    for _, sec in ipairs(D.SECTIONS) do
        local rows, done = {}, 0
        if s then
            for _, id in ipairs(s.order) do
                local c = s.challenges[id]
                if not D.GRID[id] and (sec.cats[c.cat] or (sec.key == "other" and not Sectioned(c.cat))) then
                    local r = L.ChallengeRow(c, sec.key)
                    rows[#rows + 1] = r
                    if r.done then done = done + 1 end
                end
            end
        end
        if #rows > 0 or sec.key ~= "other" then
            m.sections[#m.sections + 1] = { key = sec.key, label = sec.label, rows = L.GroupMilestones(rows),
                                            done = done, total = #rows, focus = L.Focus(rows) }
        end
    end
    return m
end

-- "Rank 3" -> "3", "Field of Honor: Week 4" -> "Week 4".
function L.ShortName(name)
    name = tostring(name or "")
    return name:match("(Week %d+)$") or name:match("(%d+)$") or name
end

-- A sequence of milestones with nothing to count (the PvP ranks, the Field
-- of Honor weeks) reads as one row of steps, as a class reads as one row of
-- levels; each step keeps its own earned state and tooltip. Rows of other
-- categories pass through, in place.
function L.GroupMilestones(rows)
    local out, byCat = {}, {}
    for _, r in ipairs(rows) do
        local label = D.MILESTONES[r.ch.cat]
        if label then
            local g = byCat[r.ch.cat]
            if not g then
                g = { milestone = true, id = "m" .. r.ch.cat, label = label, icon = r.ch.icon,
                      steps = {}, parts = {}, done = true }
                byCat[r.ch.cat] = g
                out[#out + 1] = g
            end
            g.steps[#g.steps + 1] = { ch = r.ch, done = r.done, short = L.ShortName(r.ch.name) }
            g.done = g.done and r.done and true or false
        else
            out[#out + 1] = r
        end
    end
    return out
end

------------------------------------------------------------
-- The Bucket List: starred challenges, and what each still needs
------------------------------------------------------------

-- The stars of one pool (an ID set): a set's IDs never mean the other's.
function L.Stars(pool)
    local stars = DB().stars
    pool = pool or (L.state and L.state.pool) or "A"
    if type(stars[pool]) ~= "table" then stars[pool] = {} end
    return stars[pool]
end

function L.IsStarred(id)
    return id ~= nil and L.Stars()[id] == true
end

function L.ToggleStar(id)
    if not id then return end
    local s = L.Stars()
    s[id] = not s[id] or nil
    L.Render()
end

-- The highest skill the game reports for a craft, across its tiers' one
-- criterion each (the account's best); `c`'s own when there is no read.
function L.CraftBest(s, craft, c)
    local best
    local function take(ch)
        local crit = ch and ch.criteria and ch.criteria[1]
        if crit and crit.q and (not best or crit.q > best) then best = crit.q end
    end
    if s then
        for id, g in pairs(D.GRID) do
            if g[1] == "craft" and g[2] == craft then take(s.challenges[id]) end
        end
    end
    take(c)
    return best
end

local function SectionKeyOf(cat)
    for _, sec in ipairs(D.SECTIONS) do if sec.cats[cat] then return sec.key end end
    return "other"
end

local function Plural(n, one, many) return n == 1 and one or many end

-- One starred challenge as a Bucket List row: who can advance it, how far
-- along, and what is left - in words a player can act on. With `me` (the
-- "This character" filter), only what that character can advance, with its
-- own level, skill or exploration; nil when it cannot.
function L.BucketItem(c, alts, me, s)
    local it = { id = c.id, ch = c, done = c.completed }
    local g = D.GRID[c.id]
    if g and g[1] == "class" then
        local class, need = g[2], g[3]
        local who
        if me then
            if me.class ~= class then return nil end
            who = me
        else
            for _, a in ipairs(alts) do
                if a.class == class and (not who or a.level > who.level) then who = a end
            end
        end
        it.kind, it.need = "class", need
        if who then it.char, it.charClass, it.have = who.name, who.class, math.min(who.level, need) end
        if it.done then
            it.left = "Earned"
        elseif not who then
            it.left = "No known " .. D.CLASS_NAMES[class]:lower()
        elseif who.level >= need then
            it.left = "Reached; the game has not counted it"
        else
            local n = need - who.level
            it.left = ("Gain %d %s"):format(n, Plural(n, "level", "levels"))
        end
        return it
    end
    if g and g[1] == "craft" then
        local craft, need = g[2], g[3]
        local skill, who
        if me then
            skill = tonumber(me.rec["prof_" .. craft])
            if not skill or skill <= 0 then return nil end
            who = me
        else
            -- The game's figure (the account's best) first, from every tier of
            -- the craft as the grid reads it (Codex on #383: a tier whose
            -- criterion did not read must not hand the answer to an alt's
            -- stored skill); the alts' own skills only when none has one.
            skill = L.CraftBest(s, craft, c)
            if not skill then
                for _, a in ipairs(alts) do
                    local v = tonumber(a.rec["prof_" .. craft])
                    if v and v > 0 and (not skill or v > skill) then skill = v end
                end
            end
            if skill and skill > 0 then
                for _, a in ipairs(alts) do
                    if tonumber(a.rec["prof_" .. craft]) == skill then who = a; break end
                end
            end
        end
        it.kind, it.need = "craft", need
        if skill and skill > 0 then it.have = math.min(skill, need) end
        if who then
            it.char, it.charClass = who.name, who.class
        elseif skill and skill > 0 then
            it.char = "Crafter unknown"
        end
        if it.done then
            it.left = "Earned"
        elseif not skill or skill <= 0 then
            it.left = "No known " .. (D.CRAFT_NOUNS[craft] or craft:lower())
        elseif skill >= need then
            it.left = "Reached; the game has not counted it"
        else
            local n = need - skill
            it.left = ("Gain %d %s skill %s"):format(n, craft, Plural(n, "point", "points"))
        end
        return it
    end

    local sec = SectionKeyOf(c.cat)
    local r = L.ChallengeRow(c, sec)
    it.kind, it.parts = "list", r.parts
    if r.perChar then
        it.kind = "explore"
        if me then
            local e = DB().explore[me.guid]
            local d, n = 0, 0
            for _, p in ipairs(e and e.parts or {}) do d = d + (p.done or 0); n = n + (p.n or 0) end
            it.char, it.charClass = me.name, me.class
            if n > 0 then
                it.have, it.need = d, n
                it.parts = {}
                for _, p in ipairs(e.parts) do
                    it.parts[#it.parts + 1] = { text = p.name, done = p.done >= p.n, q = p.done, req = p.n }
                end
            end
        else
            it.char, it.charClass, it.have, it.need = r.char, r.charClass, r.have, r.total
        end
        if it.done then
            it.left = "Earned"
        elseif it.need then
            local n = it.need - (it.have or 0)
            it.left = ("Explore %d more %s"):format(n, Plural(n, "area", "areas"))
        else
            it.left = "Log in a character to read its exploration"
        end
        return it
    end
    it.char = r.char
    it.have, it.need, it.numeric, it.nocrit, it.unknown = r.have, r.total, r.numeric, r.nocrit, r.unknown
    if it.done then
        it.left = "Earned"
    elseif r.unknown then
        it.left = "Not read yet"
    elseif r.nocrit then
        it.left = c.desc
    elseif r.numeric then
        it.left = ("Gain %s reputation"):format(L.Number(r.total - r.have))
    elseif r.action then
        it.left = r.action
    else
        local n = r.total - r.have
        local unit = (sec == "dungeons" and Plural(n, "dungeon", "dungeons"))
            or (sec == "raids" and Plural(n, "boss", "bosses")) or Plural(n, "part", "parts")
        it.left = ("%d %s left"):format(n, unit)
    end
    return it
end

-- The starred challenges as rows: not earned first, the closest to done on
-- top; earned ones last. `me` filters to what that character can advance.
function L.BucketItems(s, alts, me, stars)
    local items = {}
    if not s then return items end
    for id in pairs(stars or {}) do
        local c = s.challenges[id]
        local it = c and L.BucketItem(c, alts, me, s)
        if it then items[#items + 1] = it end
    end
    local function share(it)
        if not it.have or not it.need or it.need <= 0 then return -1 end
        return it.have / it.need
    end
    table.sort(items, function(a, b)
        if a.done ~= b.done then return not a.done end
        local sa, sb = share(a), share(b)
        if sa ~= sb then return sa > sb end
        return tostring(a.ch.name) < tostring(b.ch.name)
    end)
    return items
end

-- The character playing, as one of our alts; before its first scan, as the
-- client describes it (no professions known yet).
-- Its level and skills are read live (Codex on #383: the saved record lags
-- until the next full scan, so "Gain 4" stayed after a level or a skill
-- point): the level from UnitLevel, the skills through the scanner's own
-- reading. A live figure replaces the saved one craft by craft, so a craft
-- the live list leaves out keeps its saved skill: an empty list, or one whose
-- Professions header is collapsed in the Skills panel (Blizzard's list hides a
-- collapsed header's lines; Codex on #383). A craft dropped this session
-- stays until the next full scan.
function L.Me(alts)
    local guid = UnitGUID("player")
    local saved
    for _, a in ipairs(alts) do if a.guid == guid then saved = a end end
    local me = { guid = guid, name = saved and saved.name or UnitName("player"),
                 class = saved and saved.class or select(2, UnitClass("player")),
                 level = tonumber(UnitLevel("player")) or (saved and saved.level) or 0, rec = {} }
    local live = {}
    if AltStable.ScanSkills then pcall(AltStable.ScanSkills, live) end
    for _, source in ipairs({ (saved and saved.rec) or {}, live }) do
        for k, v in pairs(source) do
            if type(k) == "string" and k:find("^prof_") then me.rec[k] = v end
        end
    end
    return me
end

-- Which view shows: the last one picked, Challenges at first.
function L.View()
    return DB().view == "bucket" and "bucket" or "challenges"
end

function L.SetView(view)
    DB().view = (view == "bucket") and "bucket" or nil
    if L.scrollBar then L.scrollBar:SetValue(0) end
    L.Render()
end

-- How many stars this pool holds that the read knows: the tab's count.
function L.StarCount()
    local n = 0
    local s = L.state
    for id in pairs(L.Stars()) do
        if not s or s.challenges[id] then n = n + 1 end
    end
    return n
end

-- The footer: points earned, out of the account's maximum, and the next
-- reward. The account's total, whatever a view filters.
function L.FooterModel(s)
    if not s then return { unread = true } end
    local done = 0
    for _, c in pairs(s.challenges) do if c.completed then done = done + 1 end end
    local f = { points = s.points or done, max = s.max or #s.order, rewards = s.rewards or {} }
    for _, r in ipairs(f.rewards) do
        if r.level > f.points then f.nextReward = r; break end
    end
    if f.nextReward then f.toGo = f.nextReward.level - f.points end
    return f
end

------------------------------------------------------------
-- Words
------------------------------------------------------------

-- A starred later tier shows its own progress, so the star sits on the goal
-- the Bucket List names ("89/225" beside it, not a dash; GPT-Astra on #389).
function L.CellText(cell, starred)
    local st = cell.state
    if st == "done" then return CHECK end
    if st == "progress" or (st == "later" and starred) then
        return ("%d/%d"):format(cell.have, cell.need)
    end
    if st == "credit" then return "|cffffd100~|r" end
    if st == "unknown" then return "|cff888888?|r" end
    return DASH
end

function L.ProgressText(r)
    if r.done then return CHECK end
    if r.unknown then return "|cff888888Not read yet|r" end
    if r.nocrit then return DASH end
    -- Explorer with no character seen: nothing captured, so no 0/43 either.
    if not r.total then return r.perChar and DASH or "|cff888888?|r" end
    if r.numeric then return L.Number(r.have) .. " / " .. L.Number(r.total) end
    local pct = r.total > 0 and math.floor(100 * r.have / r.total + 0.5) or 0
    return ("%d/%d \194\183 %d%%"):format(r.have, r.total, pct)
end

------------------------------------------------------------
-- Widgets: pooled by kind, laid out top-down on the scroll child
------------------------------------------------------------

local pools = {}
L.pools = pools   -- read by the tests: what a render drew

local function Acquire(kind, make)
    local p = pools[kind]
    if not p then p = { list = {}, used = 0 }; pools[kind] = p end
    p.used = p.used + 1
    local w = p.list[p.used]
    if not w then w = make(); p.list[p.used] = w end
    w:ClearAllPoints()
    w:Show()
    return w
end

local function ReleaseAll()
    for _, p in pairs(pools) do
        for i = 1, #p.list do p.list[i]:Hide() end
        p.used = 0
    end
end

local function FS(parent, template, justify)
    local f = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
    f:SetJustifyH(justify or "LEFT")
    return f
end

-- The Professions wishlist's star (#271): filled when on the Bucket List; a
-- dim outline where one could be added (`offer`); nothing otherwise.
local function SetStar(tex, starred, offer)
    if starred then
        tex:SetAtlas("auctionhouse-icon-favorite")
        tex:SetAlpha(1)
        tex:Show()
    elseif offer then
        tex:SetAtlas("auctionhouse-icon-favorite-off")
        tex:SetAlpha(0.35)
        tex:Show()
    else
        tex:Hide()
    end
end

-- The Bucket List line a starrable thing's tooltip ends with.
local function StarHint(id, done)
    if L.IsStarred(id) then
        GameTooltip:AddLine("Click to take it off your Bucket List.", 0.5, 0.5, 0.5)
    elseif not done then
        GameTooltip:AddLine("Click to add it to your Bucket List.", 0.5, 0.5, 0.5)
    end
end

-- A click on a cell, a step or a row's star: earned challenges can be taken
-- off the list but not put on it.
local function StarClick(id, done)
    if not id then return end
    if done and not L.IsStarred(id) then return end
    L.ToggleStar(id)
end

L.StarClick = StarClick

local function CellOnClick(self)
    local c = self.cell and self.cell.ch
    if c then StarClick(c.id, c.completed) end
end

-- A grid cell's tooltip: the challenge, then where it stands.
local function CellOnEnter(self)
    local cell, row = self.cell, self.row
    if not cell then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local c = cell.ch
    GameTooltip:AddLine(c and c.name or ("Level " .. cell.need), 1, 1, 1)
    if c and c.desc then GameTooltip:AddLine(c.desc, 0.8, 0.8, 0.8, true) end
    local st, who = cell.state, row and row.who
    if st == "done" then
        GameTooltip:AddLine("Earned" .. (c and c.date and (" on " .. c.date) or ""), 0.4, 1, 0.4)
    elseif st == "progress" then
        GameTooltip:AddLine(("%s: %d of %d"):format(who or "Best", cell.have, cell.need), 1, 0.82, 0)
    elseif st == "credit" then
        GameTooltip:AddLine(("%s has reached %d, but the game does not count it as earned."):format(
            who or "An alt", cell.need), 1, 0.82, 0, true)
    elseif st == "none" then
        GameTooltip:AddLine(row and row.noneText or "Nobody on your accounts yet.", 0.7, 0.7, 0.7)
    elseif st == "unknown" then
        GameTooltip:AddLine("Not read yet.", 0.7, 0.7, 0.7)
    end
    if c then StarHint(c.id, c.completed) end
    GameTooltip:Show()
end

local function MakeGridTitle()
    local f = CreateFrame("Frame", nil, content)
    f:SetHeight(TITLE_ROW)
    f.title = FS(f, "GameFontNormalLarge")
    f.title:SetPoint("LEFT", f, "LEFT", 4, 0)
    f.count = FS(f, "GameFontHighlight")
    f.count:SetPoint("LEFT", f.title, "RIGHT", 10, 0)
    return f
end

local function MakeGridHead()
    local f = CreateFrame("Frame", nil, content)
    f:SetHeight(ROW_H)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.name = FS(f, "GameFontNormalSmall")
    f.alt = FS(f, "GameFontNormalSmall")
    f.tiers = {}
    for i = 1, 3 do f.tiers[i] = FS(f, "GameFontNormalSmall", "CENTER") end
    return f
end

-- A grid row's tooltip: every own alt behind it, with its level or skill,
-- so the one named is never a mystery among several.
local function GridRowOnEnter(self)
    local r = self.r
    if not r then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(r.label, 1, 1, 1)
    if r.kind == "craft" and r.skill and r.skill > 0 then
        GameTooltip:AddLine(("Highest skill on the account: %d"):format(r.skill), 1, 0.82, 0)
    end
    if #r.others == 0 then
        GameTooltip:AddLine(r.noneText or "Nobody on your accounts yet.", 0.7, 0.7, 0.7)
    else
        for _, o in ipairs(r.others) do
            GameTooltip:AddDoubleLine(ClassHex(o.class) .. o.name .. "|r",
                (r.kind == "class" and "level " or "") .. o.value, 1, 1, 1, 0.8, 0.8, 0.8)
        end
    end
    if r.kind == "craft" and r.skill and r.skill > 0 and not r.crafter then
        GameTooltip:AddLine("None of the alts AltStable knows has that skill.", 0.5, 0.5, 0.5, true)
    end
    GameTooltip:Show()
end

local function MakeGridRow()
    local f = CreateFrame("Frame", nil, content)
    f:SetHeight(ROW_H)
    f:EnableMouse(true)
    f:SetScript("OnEnter", GridRowOnEnter)
    f:SetScript("OnLeave", HideTip)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(16, 16)
    f.icon:SetPoint("LEFT", f, "LEFT", 6, 0)
    f.name = FS(f)
    f.name:SetPoint("LEFT", f.icon, "RIGHT", 6, 0)
    f.name:SetWordWrap(false)
    f.alt = FS(f)
    f.alt:SetWordWrap(false)
    f.cells = {}
    for i = 1, 3 do
        local b = CreateFrame("Button", nil, f)
        b:SetSize(CELL_W, ROW_H)
        b.text = FS(b, "GameFontHighlight", "CENTER")
        b.text:SetAllPoints()
        b.star = b:CreateTexture(nil, "OVERLAY")
        b.star:SetSize(11, 11)
        b.star:SetPoint("RIGHT", b, "RIGHT", 0, 0)
        b.star:Hide()
        b:SetScript("OnEnter", CellOnEnter)
        b:SetScript("OnLeave", HideTip)
        b:SetScript("OnClick", CellOnClick)
        f.cells[i] = b
    end
    return f
end

-- Where a grid's second column starts: after the icon (28), the widest name
-- and a 12-unit gap. Never past the fixed widths it replaces ("Leatherworking"
-- ran into the crafter at the classes' 116, so crafts had 150): a width the
-- client has not measured yet (0) keeps those.
local NAME_LEAD, NAME_GAP = 28, 12
function L.NameColumnX(kind, widest)
    local fixed = (kind == "class") and 116 or 150
    if not widest or widest <= 0 then return fixed end
    return math.min(fixed, math.ceil(NAME_LEAD + widest + NAME_GAP))
end

function L.CellWidth(kind)
    return kind == "class" and CELL_W or CRAFT_W
end

-- A grid row's second column: the alt or crafter named, or who is missing.
-- Sets the row's tooltip words (`who`, `noneText`) on the way.
function L.GridAltText(r, kind)
    local dim = Color("TEXT_DIM", { 0.6, 0.6, 0.6 })
    local dimHex = ("|cff%02x%02x%02x"):format(dim[1] * 255, dim[2] * 255, dim[3] * 255)
    if kind == "class" then
        r.noneText = "No known " .. r.label:lower() .. " on your accounts."
        if r.best then
            r.who = r.best.name .. " (level " .. r.best.level .. ")"
            return ClassHex(r.key) .. r.best.name .. "|r"
        end
        return dimHex .. "No known " .. r.label:lower() .. "|r"
    end
    local noun = D.CRAFT_NOUNS[r.key] or r.key:lower()
    r.noneText = "No known " .. noun .. " on your accounts."
    if r.crafter then
        r.who = r.crafter.name .. ", the best " .. r.key .. " on the account"
        return ClassHex(r.crafter.class) .. r.crafter.name .. "|r"
    elseif r.skill and r.skill > 0 then
        r.who = "Best " .. r.key .. " on the account"
        return "|cff999999Crafter unknown|r"
    end
    return dimHex .. "No known " .. noun .. "|r"
end

local function TextWidth(text)
    if not L.measure then
        L.measure = FS(content)
        L.measure:Hide()
    end
    L.measure:SetText(text)
    return tonumber(L.measure:GetStringWidth()) or 0
end

-- A grid's name column start, measured from its widest name (GPT-Astra on
-- #389: five of six crafters were cut), and the width the grid needs to show
-- every name and alt whole: names, alts, a gap, the three tiers.
function L.GridLayout(rows, kind)
    local widestName, widestAlt = 0, 0
    for _, r in ipairs(rows) do
        widestName = math.max(widestName, TextWidth(r.label))
        widestAlt = math.max(widestAlt, TextWidth(L.GridAltText(r, kind)))
    end
    local altX = L.NameColumnX(kind, widestName)
    return altX, math.ceil(altX + widestAlt + 6 + 3 * L.CellWidth(kind) + 4)
end

-- Two grids side by side in `w`: each gets what it needs and half of what is
-- left; short of room, each gets its share of it. The classes have room to
-- spare and the crafts' names and wider tiers do not, so an even split cut
-- the crafters (owner's screenshot) while the classes' column stood half empty.
function L.SplitGrids(w, needA, needB)
    local avail = w - GAP
    if needA + needB <= 0 then
        local half = math.floor(avail / 2)
        return half, avail - half
    end
    local a
    if needA + needB <= avail then
        a = needA + math.floor((avail - needA - needB) / 2)
    else
        a = math.floor(avail * needA / (needA + needB))
    end
    return a, avail - a
end

-- One grid: its title, column heads and rows, from (x, y) at width w.
-- Returns the y below it.
function L.DrawGrid(title, rows, kind, x, y, w, done, total)
    local t = Acquire("gridTitle", MakeGridTitle)
    t:SetPoint("TOPLEFT", content, "TOPLEFT", x, -y)
    t:SetWidth(w)
    t.title:SetText(title)
    t.count:SetText(total > 0 and ("%d / %d"):format(done, total) or "")
    y = y + TITLE_ROW

    local cw = L.CellWidth(kind)
    local cellsX = w - 3 * cw - 4
    local altX = L.GridLayout(rows, kind)
    local h = Acquire("gridHead", MakeGridHead)
    h:SetPoint("TOPLEFT", content, "TOPLEFT", x, -y)
    h:SetWidth(w)
    h.bg:SetColorTexture(1, 1, 1, 0.05)
    h.name:SetPoint("LEFT", h, "LEFT", 8, 0)
    h.name:SetText(kind == "class" and "Class" or "Trade")
    h.alt:SetPoint("LEFT", h, "LEFT", altX, 0)
    h.alt:SetText(kind == "class" and "Highest-level alt" or "Highest skill")
    for i, tier in ipairs(D.TIERS[kind]) do
        h.tiers[i]:SetPoint("CENTER", h, "LEFT", cellsX + (i - 0.5) * cw, 0)
        h.tiers[i]:SetText(tostring(tier))
    end
    y = y + ROW_H

    for i, r in ipairs(rows) do
        local f = Acquire("gridRow", MakeGridRow)
        f:SetPoint("TOPLEFT", content, "TOPLEFT", x, -y)
        f:SetWidth(w)
        f.r, r.kind = r, kind
        f.alt:ClearAllPoints()
        f.alt:SetPoint("LEFT", f, "LEFT", altX, 0)
        f.alt:SetWidth(math.max(40, cellsX - altX - 6))
        -- A guaranteed gap before the next column: a name too long for its
        -- cell shortens with an ellipsis instead of running into the alt.
        f.name:SetWidth(altX - 34)
        if kind == "class" then
            local cr, cg, cb = 1, 1, 1
            if AltStable.GetClassRGB then cr, cg, cb = AltStable.GetClassRGB(r.key) end
            f.bg:SetColorTexture(cr, cg, cb, (Color("CLASS_TINT_ALPHA", 0.08)) + 0.04)
            f.icon:SetTexture("Interface\\Icons\\ClassIcon_" .. r.label)
            f.name:SetText(ClassHex(r.key) .. r.label .. "|r")
        else
            f.bg:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.04 or 0.015)
            f.icon:SetTexture(D.CRAFT_ICONS[r.key])
            f.name:SetText(r.label)
        end
        f.alt:SetText(L.GridAltText(r, kind))
        for k, cell in ipairs(r.cells) do
            local b = f.cells[k]
            b:ClearAllPoints()
            b:SetWidth(cw)
            b:SetPoint("LEFT", f, "LEFT", cellsX + (k - 1) * cw, 0)
            b.cell, b.row = cell, r
            -- A starred cell centres its text left of the star: "150/225"
            -- ran under it, then was cut beside it (owner's screenshots).
            local starred = cell.ch and L.IsStarred(cell.ch.id)
            b.text:SetText(L.CellText(cell, starred))
            b.text:ClearAllPoints()
            b.text:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
            b.text:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", starred and -STAR_GAP or 0, 0)
            SetStar(b.star, starred, false)
        end
        y = y + ROW_H
    end
    return y
end

local function SectionOnClick(self)
    local db = DB()
    db.open[self.key] = not db.open[self.key] or nil
    L.Render()
end

local function MakeSection()
    local b = CreateFrame("Button", nil, content)
    b:SetHeight(SECTION_H)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.line = b:CreateTexture(nil, "ARTWORK")
    b.line:SetHeight(1)
    b.line:SetPoint("BOTTOMLEFT")
    b.line:SetPoint("BOTTOMRIGHT")
    b.arrow = b:CreateTexture(nil, "ARTWORK")
    b.arrow:SetSize(14, 14)
    b.arrow:SetPoint("LEFT", b, "LEFT", 6, 0)
    b.label = FS(b, "GameFontNormal")
    b.label:SetPoint("LEFT", b.arrow, "RIGHT", 8, 0)
    b.count = FS(b, "GameFontHighlight")
    b.count:SetPoint("LEFT", b.label, "RIGHT", 10, 0)
    -- Where the progress is, so a closed section still says why to open it.
    b.focus = FS(b, "GameFontHighlight")
    b.focus:SetPoint("LEFT", b.count, "RIGHT", 24, 0)
    b.focus:SetPoint("RIGHT", b, "RIGHT", -8, 0)
    b.focus:SetWordWrap(false)
    b:SetScript("OnClick", SectionOnClick)
    return b
end

local function RowOnClick(self)
    local r = self.r
    if not r or #r.parts == 0 then return end
    -- Remembered: a list opened stays open, and a finished one the owner
    -- never opened stays folded.
    local e = DB().expanded
    e[r.id] = not e[r.id] or nil
    L.Render()
end

-- What a click on a row with parts does to its list, as it is now.
local function PartsHint(id)
    return DB().expanded[id] and "Click to hide its parts." or "Click to list its parts."
end

-- A checklist row's tooltip, as lines: { left, right or nil, r, g, b }.
function L.RowTooltipLines(r)
    local lines = { { r.ch.name, nil, 1, 1, 1 } }
    if r.ch.desc then lines[#lines + 1] = { r.ch.desc, nil, 0.8, 0.8, 0.8 } end
    if r.done then
        lines[#lines + 1] = { "Earned" .. (r.ch.date and (" on " .. r.ch.date) or ""), nil, 0.4, 1, 0.4 }
    end
    -- Explorer's breakdown shows earned or not: the row still names a
    -- character beside the check, and should say why (Codex on #381).
    if r.perChar then
        lines[#lines + 1] = { "Explored per character. Named: the furthest along of the characters "
            .. "logged in on this WoW account since Legacy was installed.", nil, 0.7, 0.7, 0.7 }
        for _, o in ipairs(r.seen or {}) do
            lines[#lines + 1] = { ClassHex(o.class) .. o.name .. "|r", ("%d / %d"):format(o.value, o.total),
                                  1, 1, 1 }
        end
    elseif r.char == "Account" then
        lines[#lines + 1] = { "Counted for the whole Battle.net account.", nil, 0.7, 0.7, 0.7 }
    end
    if #r.parts > 0 then lines[#lines + 1] = { PartsHint(r.id), nil, 0.5, 0.5, 0.5 } end
    return lines
end

local function RowOnEnter(self)
    local r = self.r
    if not r then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    for _, l in ipairs(L.RowTooltipLines(r)) do
        if l[2] then
            GameTooltip:AddDoubleLine(l[1], l[2], l[3], l[4], l[5], 0.8, 0.8, 0.8)
        else
            GameTooltip:AddLine(l[1], l[3], l[4], l[5], true)
        end
    end
    GameTooltip:Show()
end

local function MakeChallengeRow()
    local b = CreateFrame("Button", nil, content)
    b:SetHeight(ROW_H)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.arrow = b:CreateTexture(nil, "ARTWORK")
    b.arrow:SetSize(12, 12)
    b.arrow:SetPoint("LEFT", b, "LEFT", 14, 0)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(16, 16)
    b.icon:SetPoint("LEFT", b, "LEFT", 32, 0)
    b.name = FS(b)
    b.name:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
    b.char = FS(b)
    b.char:SetWordWrap(false)
    b.prog = FS(b)
    b.action = FS(b, "GameFontHighlight")
    b.action:SetWordWrap(false)
    -- Its own button: the row's click opens the checklist, the star's puts
    -- the challenge on the Bucket List.
    b.starBtn = CreateFrame("Button", nil, b)
    b.starBtn:SetSize(13, 13)
    b.starBtn:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.starBtn.tex = b.starBtn:CreateTexture(nil, "OVERLAY")
    b.starBtn.tex:SetAllPoints()
    b.starBtn:SetScript("OnClick", function(self)
        local r = self:GetParent().r
        if r then StarClick(r.id, r.done) end
    end)
    b.starBtn:SetScript("OnEnter", function(self)
        local r = self:GetParent().r
        if not r then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(r.ch.name, 1, 1, 1)
        StarHint(r.id, r.done)
        GameTooltip:Show()
    end)
    b.starBtn:SetScript("OnLeave", HideTip)
    b:SetScript("OnClick", RowOnClick)
    b:SetScript("OnEnter", RowOnEnter)
    b:SetScript("OnLeave", HideTip)
    return b
end

local function MakeCritRow()
    local f = CreateFrame("Frame", nil, content)
    f:SetHeight(CRIT_H)
    f.mark = f:CreateTexture(nil, "ARTWORK")
    f.mark:SetSize(14, 14)
    f.mark:SetPoint("LEFT", f, "LEFT", 54, 0)
    f.text = FS(f, "GameFontHighlightSmall")
    f.text:SetPoint("LEFT", f.mark, "RIGHT", 8, 0)
    f.qty = FS(f, "GameFontHighlightSmall")
    return f
end

-- The Bucket List with nothing on it: its own line, wrapped to the panel. On a
-- checklist part's row it kept that row's width, and was cut (#702).
local function MakeBucketEmpty()
    local f = CreateFrame("Frame", nil, content)
    f.text = FS(f, "GameFontHighlight")
    f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -10)
    f.text:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -10)
    f.text:SetWordWrap(true)
    f.text:SetTextColor(0.7, 0.7, 0.7)
    return f
end

-- One column, or two for a long list of plain parts in a wide panel. Parts
-- that carry a count (Explorer's continents) keep one, with their numbers.
function L.CritColumns(parts, w)
    if #parts < 8 or w < 640 then return 1 end
    for _, p in ipairs(parts) do
        if p.req and p.req > 1 then return 1 end
    end
    return 2
end

-- The columns of a checklist row, as fractions of the width.
local function Columns(w)
    return math.floor(w * 0.40), math.floor(w * 0.60), math.floor(w * 0.60) + 110
end

-- One step of a milestone row: its challenge, and whether it is earned.
local function StepOnEnter(self)
    local st = self.step
    if not st then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(st.ch.name, 1, 1, 1)
    if st.ch.desc then GameTooltip:AddLine(st.ch.desc, 0.8, 0.8, 0.8, true) end
    if st.done then
        GameTooltip:AddLine("Earned" .. (st.ch.date and (" on " .. st.ch.date) or ""), 0.4, 1, 0.4)
    else
        GameTooltip:AddLine("Not earned yet.", 0.7, 0.7, 0.7)
    end
    StarHint(st.ch.id, st.done)
    GameTooltip:Show()
end

local function StepOnClick(self)
    local st = self.step
    if st then StarClick(st.ch.id, st.done) end
end

local MAX_STEPS = 6
local STEP_W = 76
local NAME_END = 140    -- where a milestone row's own name has ended

local WRAP_X = 54       -- where wrapped steps start, under the row's name

-- Where each of a row's n steps goes, so every one ends inside the width
-- (Codex on #382: Rank 14 went past the edge at the panel's minimum, and
-- again where the sheet fits a small display below that minimum). Returns
-- { x, line } per step, the step width, and the number of lines.
--   * Beside the name: what is left after startX, up to STEP_W each.
--   * Too little for the widest label: start earlier, but not before the
--     name ends.
--   * Still too little: wrap onto lines under the name, as many per line as
--     fit.
function L.StepLayout(n, w, startX, minW)
    local out = {}
    if n <= 0 then return out, STEP_W, 1 end
    local stepW = math.min(STEP_W, math.floor((w - startX - 8) / n))
    if stepW >= minW then
        for i = 1, n do out[i] = { x = startX + (i - 1) * stepW, line = 0 } end
        return out, stepW, 1
    end
    if w - 8 - n * minW >= NAME_END then
        local x0 = w - 8 - n * minW
        for i = 1, n do out[i] = { x = x0 + (i - 1) * minW, line = 0 } end
        return out, minW, 1
    end
    local perLine = math.max(1, math.floor((w - 8 - WRAP_X) / minW))
    for i = 1, n do
        out[i] = { x = WRAP_X + ((i - 1) % perLine) * minW, line = 1 + math.floor((i - 1) / perLine) }
    end
    return out, minW, 1 + math.ceil(n / perLine)
end

local function MakeMilestoneRow()
    local f = CreateFrame("Frame", nil, content)
    f:SetHeight(ROW_H)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(16, 16)
    -- On the first line: a wrapped row is taller, its name stays on top.
    f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", 32, -(ROW_H - 16) / 2)
    f.name = FS(f)
    f.name:SetPoint("LEFT", f.icon, "RIGHT", 6, 0)
    f.steps = {}
    for i = 1, MAX_STEPS do
        local b = CreateFrame("Button", nil, f)
        b:SetSize(STEP_W, ROW_H)
        b.text = FS(b, "GameFontHighlight", "LEFT")
        b.text:SetAllPoints()
        b.star = b:CreateTexture(nil, "OVERLAY")
        b.star:SetSize(11, 11)
        b.star:SetPoint("RIGHT", b, "RIGHT", -2, 0)
        b.star:Hide()
        b:SetScript("OnEnter", StepOnEnter)
        b:SetScript("OnLeave", HideTip)
        b:SetScript("OnClick", StepOnClick)
        f.steps[i] = b
    end
    return f
end

-- A sequence as one row: "PvP rank   [check] 3   7   10   13   14", a step
-- earned in green with its check, one not earned yet dim.
function L.DrawMilestones(row, y, w, startX)
    local f = Acquire("milestoneRow", MakeMilestoneRow)
    f:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
    f:SetWidth(w)
    f.icon:SetTexture(row.icon)
    f.name:SetText(row.done and ("|cff9fe09f" .. row.label .. "|r") or row.label)
    -- "[check] 14" needs about 44; "[check] Week 10" about 84.
    local minW = 44
    for _, st in ipairs(row.steps) do if #st.short > 2 then minW = 84 end end
    local pos, stepW, lines = L.StepLayout(math.min(#row.steps, MAX_STEPS), w, startX, minW)
    f:SetHeight(ROW_H * lines)
    for i, b in ipairs(f.steps) do
        local st = row.steps[i]
        b.step = st
        if st and pos[i] then
            b:ClearAllPoints()
            b:SetWidth(stepW)
            b:SetPoint("TOPLEFT", f, "TOPLEFT", pos[i].x, -pos[i].line * ROW_H)
            b.text:SetText(st.done and (CHECK .. " |cff9fe09f" .. st.short .. "|r") or ("|cff9a9a9a" .. st.short .. "|r"))
            SetStar(b.star, L.IsStarred(st.ch.id), false)
            b:Show()
        else
            b:Hide()
        end
    end
    return y + ROW_H * lines
end

function L.DrawSection(sec, y, w)
    local open = DB().open[sec.key] and true or false
    local b = Acquire("section", MakeSection)
    b:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
    b:SetWidth(w)
    b.key = sec.key
    b.bg:SetColorTexture(1, 1, 1, 0.04)
    local sep = Color("SEP", { 0.22, 0.22, 0.22, 1 })
    b.line:SetColorTexture(sep[1], sep[2], sep[3], sep[4] or 1)
    b.arrow:SetTexture(open and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
    b.label:SetText(sec.label)
    b.count:SetText(("%d / %d"):format(sec.done, sec.total or #sec.rows))
    -- Closed only: open, the rows below say the same thing.
    b.focus:SetText((not open and sec.focus) and ("|cffaaaaaa" .. L.FocusText(sec) .. "|r") or "")
    y = y + SECTION_H
    if not open then return y end

    local charX, progX, actX = Columns(w)
    if #sec.rows == 0 then
        local r = Acquire("critRow", MakeCritRow)
        r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        r:SetWidth(w)
        r.mark:Hide()
        r.text:SetText("|cff888888Not read yet|r")
        r.qty:SetText("")
        return y + CRIT_H
    end
    for _, row in ipairs(sec.rows) do
        if row.milestone then
            y = L.DrawMilestones(row, y, w, charX)
        else
        local f = Acquire("challengeRow", MakeChallengeRow)
        f:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        f:SetWidth(w)
        f.r = row
        local expanded = DB().expanded[row.id] and true or false
        f.bg:SetColorTexture(1, 1, 1, expanded and 0.06 or 0.0)
        if #row.parts > 0 then
            f.arrow:SetTexture(expanded and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
            f.arrow:Show()
        else
            f.arrow:Hide()
        end
        local starred = L.IsStarred(row.id)
        f.starBtn:SetShown(starred or not row.done)
        SetStar(f.starBtn.tex, starred, not row.done)
        f.icon:SetTexture(row.ch.icon)
        f.name:SetText(row.done and ("|cff9fe09f" .. row.ch.name .. "|r") or row.ch.name)
        f.name:SetWidth(math.max(60, charX - 60))
        f.char:ClearAllPoints()
        f.char:SetPoint("LEFT", f, "LEFT", charX, 0)
        f.char:SetWidth(progX - charX - 8)
        if row.char == "Account" then
            f.char:SetText("|cff999999Account|r")
        elseif row.char then
            f.char:SetText(ClassHex(row.charClass) .. row.char .. "|r")
        else
            -- Explorer with nobody named: seen but nothing explored, or no
            -- character seen at all. Never a name beside 0.
            f.char:SetText(not row.perChar and ""
                or (row.total and "|cff999999No exploration recorded|r")
                or "|cff999999No character seen yet|r")
        end
        f.prog:ClearAllPoints()
        f.prog:SetPoint("LEFT", f, "LEFT", progX, 0)
        f.prog:SetText(L.ProgressText(row))
        f.action:ClearAllPoints()
        f.action:SetPoint("LEFT", f, "LEFT", actX, 0)
        f.action:SetPoint("RIGHT", f, "RIGHT", -6, 0)
        f.action:SetText(row.action and ("|cffffd100" .. row.action .. "|r") or "")
        AltStable.RefreshHover(f, RowOnEnter, row)
        y = y + ROW_H
        if expanded then y = L.DrawParts(row.parts, y, w, progX) end
        end
    end
    return y
end

-- A checklist's parts under its row, missing first. A long list of plain
-- parts (bosses, dungeons) in two columns when the width allows, read down
-- the first then the second; counted parts keep one, with their numbers at
-- qtyX.
function L.DrawParts(parts, y, w, qtyX)
    local cols = L.CritColumns(parts, w)
    local perCol = math.ceil(#parts / cols)
    local colW = math.floor(w / cols)
    for i, p in ipairs(parts) do
        local col = math.floor((i - 1) / perCol)
        local line = (i - 1) % perCol
        local cr = Acquire("critRow", MakeCritRow)
        cr:SetPoint("TOPLEFT", content, "TOPLEFT", col * (colW - 34), -(y + line * CRIT_H))
        cr:SetWidth(cols == 1 and w or colW)
        cr.mark:Show()
        cr.mark:SetTexture(p.done and "Interface\\RAIDFRAME\\ReadyCheck-Ready"
            or "Interface\\Buttons\\UI-CheckBox-Up")
        cr.mark:SetAlpha(p.done and 1 or 0.9)
        cr.text:SetText(p.done and ("|cffaaaaaa" .. tostring(p.text) .. "|r") or tostring(p.text))
        cr.qty:ClearAllPoints()
        cr.qty:SetPoint("LEFT", cr, "LEFT", qtyX, 0)
        cr.qty:SetText((cols == 1 and p.req and p.req > 1)
            and (L.Number(math.min(p.q or 0, p.req)) .. " / " .. L.Number(p.req)) or "")
    end
    return y + perCol * CRIT_H
end

------------------------------------------------------------
-- The Bucket List view
------------------------------------------------------------

-- The columns of a Bucket List row: character, progress bar, what's left.
local function BucketColumns(w)
    local charX = math.floor(w * 0.34)
    local barX = math.floor(w * 0.54)
    local barW = math.max(80, math.min(160, math.floor(w * 0.18)))
    return charX, barX, barW, barX + barW + 14
end

-- A Bucket List row's right-click menu: the challenge, then what can be done
-- with it (the owner: only Remove for now).
function L.BucketMenuEntries(it)
    return {
        { id = "title", title = true, text = it.ch.name or "" },
        { id = "remove", text = "Remove from Bucket List" },
    }
end

function L.BucketMenuPick(it, id)
    if id == "remove" and L.IsStarred(it.id) then L.ToggleStar(it.id) end
end

-- A click on a Bucket List row: the right button opens its menu (the owner, on
-- the first look: the 14-pixel star alone is easy to miss), on the frame the
-- character menu uses; the left one opens or closes its parts.
function L.BucketRowClick(it, button)
    if not it then return end
    if button == "RightButton" then
        if AltStable.ShowMenu then
            AltStable.ShowMenu(L.BucketMenuEntries(it), function(id) L.BucketMenuPick(it, id) end)
        end
        return
    end
    if not it.parts or #it.parts == 0 then return end
    local e = DB().expanded
    e[it.id] = not e[it.id] or nil
    L.Render()
end

local function BucketRowOnClick(self, button)
    L.BucketRowClick(self.it, button)
end

-- The lines a Bucket List row's tooltip adds under the challenge: the whole
-- instruction, which a narrow column may cut (Codex on #383).
function L.BucketTooltipLines(it)
    local lines = {}
    if it.done then
        lines[#lines + 1] = { "Earned" .. (it.ch.date and (" on " .. it.ch.date) or ""), 0.4, 1, 0.4 }
    elseif it.left and it.left ~= it.ch.desc then
        lines[#lines + 1] = { "What's left: " .. it.left, 1, 0.82, 0 }
    end
    if it.char then lines[#lines + 1] = { "Character: " .. it.char, 0.8, 0.8, 0.8 } end
    if it.parts and #it.parts > 0 then lines[#lines + 1] = { PartsHint(it.id), 0.5, 0.5, 0.5 } end
    lines[#lines + 1] = { "Right-click for options.", 0.5, 0.5, 0.5 }
    return lines
end

local function BucketRowOnEnter(self)
    local it = self.it
    if not it then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(it.ch.name, 1, 1, 1)
    if it.ch.desc then GameTooltip:AddLine(it.ch.desc, 0.8, 0.8, 0.8, true) end
    for _, l in ipairs(L.BucketTooltipLines(it)) do GameTooltip:AddLine(l[1], l[2], l[3], l[4], true) end
    GameTooltip:Show()
end

local function MakeBucketHead()
    local f = CreateFrame("Frame", nil, content)
    f:SetHeight(ROW_H)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.cols = {}
    for i = 1, 4 do f.cols[i] = FS(f, "GameFontNormalSmall") end
    return f
end

local function MakeBucketRow()
    local b = CreateFrame("Button", nil, content)
    b:SetHeight(ROW_H + 4)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.starBtn = CreateFrame("Button", nil, b)
    b.starBtn:SetSize(14, 14)
    b.starBtn:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.starBtn.tex = b.starBtn:CreateTexture(nil, "OVERLAY")
    b.starBtn.tex:SetAllPoints()
    -- The star takes the mouse, so a right-click on it never reaches the row:
    -- it opens the row's menu itself, and a left click still removes (Codex
    -- on #389).
    b.starBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.starBtn:SetScript("OnClick", function(self, button)
        local it = self:GetParent().it
        if not it then return end
        if button == "RightButton" then
            L.BucketRowClick(it, button)
        else
            L.ToggleStar(it.id)
        end
    end)
    b.starBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Click to take it off your Bucket List.", 1, 1, 1)
        GameTooltip:Show()
    end)
    b.starBtn:SetScript("OnLeave", HideTip)
    b.arrow = b:CreateTexture(nil, "ARTWORK")
    b.arrow:SetSize(12, 12)
    b.arrow:SetPoint("LEFT", b, "LEFT", 22, 0)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(18, 18)
    b.icon:SetPoint("LEFT", b, "LEFT", 38, 0)
    b.name = FS(b)
    b.name:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
    b.name:SetWordWrap(false)
    b.char = FS(b)
    b.char:SetWordWrap(false)
    b.bar = CreateFrame("Frame", nil, b)
    b.bar:SetHeight(14)
    b.bar.bg = b.bar:CreateTexture(nil, "BACKGROUND")
    b.bar.bg:SetAllPoints()
    b.bar.bg:SetColorTexture(0, 0, 0, 0.5)
    b.bar.fill = b.bar:CreateTexture(nil, "ARTWORK")
    b.bar.fill:SetPoint("TOPLEFT")
    b.bar.fill:SetPoint("BOTTOMLEFT")
    b.bar.text = FS(b.bar, "GameFontHighlightSmall", "CENTER")
    b.bar.text:SetAllPoints()
    b.left = FS(b, "GameFontHighlight")
    b.left:SetWordWrap(false)
    -- A Button fires OnClick for the left button only, unless asked.
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", BucketRowOnClick)
    b:SetScript("OnEnter", BucketRowOnEnter)
    b:SetScript("OnLeave", HideTip)
    return b
end

-- The progress bar's words: the numbers it stands for.
function L.BucketProgressText(it)
    if it.done then return CHECK end
    if it.nocrit or it.unknown or not it.need or not it.have then return DASH end
    if it.kind == "list" and not it.numeric then
        local pct = it.need > 0 and math.floor(100 * it.have / it.need + 0.5) or 0
        return ("%d/%d \194\183 %d%%"):format(it.have, it.need, pct)
    end
    return L.Number(it.have) .. " / " .. L.Number(it.need)
end

function L.RenderBucket(w, items)
    local charX, barX, barW, leftX = BucketColumns(w)
    local y = 0
    local h = Acquire("bucketHead", MakeBucketHead)
    h:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
    h:SetWidth(w)
    h.bg:SetColorTexture(1, 1, 1, 0.05)
    local heads = { { 40, "Challenge" }, { charX, "Character" }, { barX, "Progress" }, { leftX, "What's left" } }
    for i, c in ipairs(heads) do
        h.cols[i]:ClearAllPoints()
        h.cols[i]:SetPoint("LEFT", h, "LEFT", c[1], 0)
        h.cols[i]:SetText(c[2])
    end
    y = y + ROW_H
    local ar, ag, ab = 0.25, 0.75, 0.25
    for i, it in ipairs(items) do
        local f = Acquire("bucketRow", MakeBucketRow)
        f:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        f:SetWidth(w)
        f.it = it
        local expanded = DB().expanded[it.id] and it.parts and #it.parts > 0
        local cr, cg, cb = 1, 1, 1
        if it.kind == "class" and it.charClass and AltStable.GetClassRGB then
            cr, cg, cb = AltStable.GetClassRGB(it.charClass)
            f.bg:SetColorTexture(cr, cg, cb, (Color("CLASS_TINT_ALPHA", 0.08)) + 0.04)
        else
            f.bg:SetColorTexture(1, 1, 1, expanded and 0.06 or ((i % 2 == 0) and 0.03 or 0))
        end
        SetStar(f.starBtn.tex, true, false)
        if it.parts and #it.parts > 0 then
            f.arrow:SetTexture(expanded and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
            f.arrow:Show()
        else
            f.arrow:Hide()
        end
        f.icon:SetTexture(it.ch.icon)
        f.name:SetText(it.done and ("|cff9fe09f" .. it.ch.name .. "|r") or it.ch.name)
        f.name:SetWidth(math.max(60, charX - 70))
        f.char:ClearAllPoints()
        f.char:SetPoint("LEFT", f, "LEFT", charX, 0)
        f.char:SetWidth(barX - charX - 10)
        if it.char == "Account" or it.char == "Crafter unknown" then
            f.char:SetText("|cff999999" .. it.char .. "|r")
        elseif it.char then
            f.char:SetText(ClassHex(it.charClass) .. it.char .. "|r")
        else
            f.char:SetText("")
        end
        f.bar:ClearAllPoints()
        f.bar:SetPoint("LEFT", f, "LEFT", barX, 0)
        f.bar:SetWidth(barW)
        local share = it.done and 1 or ((it.have and it.need and it.need > 0) and math.min(1, it.have / it.need) or 0)
        if share > 0 then
            f.bar.fill:SetWidth(math.max(1, barW * share))
            f.bar.fill:SetColorTexture(ar, ag, ab, 0.85)
            f.bar.fill:Show()
        else
            f.bar.fill:Hide()
        end
        f.bar.text:SetText(L.BucketProgressText(it))
        f.left:ClearAllPoints()
        f.left:SetPoint("LEFT", f, "LEFT", leftX, 0)
        f.left:SetPoint("RIGHT", f, "RIGHT", -6, 0)
        f.left:SetText(it.done and ("|cff9fe09f" .. it.left .. "|r") or ("|cffffd100" .. tostring(it.left) .. "|r"))
        AltStable.RefreshHover(f, BucketRowOnEnter, it)
        y = y + ROW_H + 4
        if expanded then y = L.DrawParts(it.parts, y, w, barX) end
    end
    if #items == 0 then
        local r = Acquire("bucketEmpty", MakeBucketEmpty)
        r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        r:SetWidth(w)
        r.text:SetText(DB().thisChar
            and "Nothing on your Bucket List that this character can work on."
            or "Star a challenge on the Challenges tab to put it on your Bucket List.")
        local h = math.max(CRIT_H, r.text:GetStringHeight() or 0) + 20
        r:SetHeight(h)
        y = y + h
    end
    return y
end

------------------------------------------------------------
-- The panel
------------------------------------------------------------

function L.UpdateScrollBar()
    local bar = L.scrollBar
    if not (bar and scroll and content) then return end
    local maxS = math.max(0, (content:GetHeight() or 0) - (scroll:GetHeight() or 0))
    bar:SetMinMaxValues(0, maxS)
    local v = math.min(bar:GetValue() or 0, maxS)
    bar:SetValue(v)
    scroll:SetVerticalScroll(v)
    if maxS > 0 then bar:Show() else bar:Hide() end
end

function L.Render()
    if not panel then return end
    local m = L.model or L.Model(nil, {})
    ReleaseAll()
    local w = scroll:GetWidth() or 0
    if w < 100 then w = PREFERRED_PANEL_W - 2 * PAD - 14 end
    content:SetWidth(w)
    poolFS:SetText(m.pool == "B" and "|cff999999Pool B|r" or "")
    emptyFS:SetShown(not m.read)
    L.UpdateTabs()

    local y = m.read and 0 or 22
    if L.View() == "bucket" then
        local alts = L.alts or {}
        local me = DB().thisChar and L.Me(alts) or nil
        y = L.RenderBucket(w, L.BucketItems(L.state, alts, me, L.Stars()))
        content:SetHeight(math.max(1, y + PAD))
        L.UpdateScrollBar()
        return
    end
    local side = w >= 2 * GRID_MIN_W + GAP
    local gw, tw = w, w
    if side then
        local _, classNeed = L.GridLayout(m.classes, "class")
        local _, craftNeed = L.GridLayout(m.crafts, "craft")
        gw, tw = L.SplitGrids(w, classNeed, craftNeed)
    end
    local y1 = L.DrawGrid("Classes", m.classes, "class", 0, y, gw, m.classDone, m.classTotal)
    if side then
        local y2 = L.DrawGrid("Tradeskills", m.crafts, "craft", gw + GAP, y, tw, m.craftDone, m.craftTotal)
        y = math.max(y1, y2)
    else
        y = L.DrawGrid("Tradeskills", m.crafts, "craft", 0, y1 + GAP, gw, m.craftDone, m.craftTotal)
    end
    y = y + GAP
    for _, sec in ipairs(m.sections) do y = L.DrawSection(sec, y, w) end
    content:SetHeight(math.max(1, y + PAD))
    L.UpdateScrollBar()
end

-- The tabs: the underline under the view showing, the Bucket List's count,
-- and the filter, which belongs to the Bucket List only.
function L.UpdateTabs()
    local t = L.tabs
    if not t then return end
    local view = L.View()
    for key, tab in pairs(t) do
        local on = key == view
        tab.sel:SetShown(on)
        tab.text:SetTextColor(on and 1 or 0.7, on and 1 or 0.7, on and 1 or 0.7)
    end
    t.bucket.text:SetText(("Bucket List (%d)"):format(L.StarCount()))
    t.bucket:SetWidth((t.bucket.text:GetStringWidth() or 90) + 34)
    local check = L.thisCharCheck
    if check then
        local show = view == "bucket"
        check:SetShown(show)
        check.label:SetShown(show)
        check:SetChecked(DB().thisChar and true or false)
    end
end

function L.ApplyTheme()
    local tex = L.backing
    if not tex then return end
    local glass = AltStable.SkinIsGlass and AltStable.SkinIsGlass()
    if glass and AltStable.PaintBacking then
        AltStable.PaintBacking(tex)   -- the player's Backing opacity (#639)
        tex:Show()
    else
        tex:Hide()
    end
end

function L.BuildPanel(mainFrame)
    if panel then return end
    local layout = AltStable.LAYOUT or {}
    local sidebarW = layout.SIDEBAR_WIDTH or 230
    local titleH = layout.TITLE_H or 30
    local footerH = layout.FOOTER_HEIGHT or 22
    panel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
    if not (AltStable.AnchorBesideSidebar and AltStable.AnchorBesideSidebar(panel, mainFrame)) then
        panel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", sidebarW + 1, -titleH)
    end
    -- Stops above the footer: the totals bar stays, and carries our points.
    panel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", 0, footerH + 1)
    local bg = Color("BG_MAIN", { 0.05, 0.05, 0.05, 0.95 })
    if not (AltStable.SkinPanelFill and AltStable.SkinPanelFill(panel, mainFrame, bg)) and AltStable.ApplyBGOnly then
        AltStable.ApplyBGOnly(panel, bg[1], bg[2], bg[3], bg[4])
    end
    panel:Hide()

    -- The two views, with the sheet's gold underline under the one showing.
    -- They open the row: the window's title bar already names the tab, so the
    -- "Legacy" heading that stood before them went (#534).
    local function MakeTab(key, label, anchor, gap)
        local tab = CreateFrame("Button", nil, panel)
        tab:SetHeight(24)
        if anchor then
            tab:SetPoint("LEFT", anchor, "RIGHT", gap, 0)
        else
            tab:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -8)
        end
        tab.text = FS(tab, "GameFontHighlight", "CENTER")
        tab.text:SetPoint("CENTER", tab, "CENTER", key == "bucket" and 8 or 0, 0)
        tab.text:SetText(label)
        tab.sel = tab:CreateTexture(nil, "OVERLAY")
        tab.sel:SetPoint("BOTTOMLEFT", tab, "BOTTOMLEFT", 0, -4)
        tab.sel:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", 0, -4)
        tab.sel:SetHeight(2)
        tab.sel:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1)
        tab:SetScript("OnClick", function() L.SetView(key) end)
        return tab
    end
    L.tabs = {}
    L.tabs.challenges = MakeTab("challenges", "Challenges")
    L.tabs.challenges:SetWidth(96)
    L.tabs.bucket = MakeTab("bucket", "Bucket List", L.tabs.challenges, 12)
    L.tabs.bucket.star = L.tabs.bucket:CreateTexture(nil, "OVERLAY")
    L.tabs.bucket.star:SetSize(14, 14)
    L.tabs.bucket.star:SetPoint("RIGHT", L.tabs.bucket.text, "LEFT", -4, 0)
    L.tabs.bucket.star:SetAtlas("auctionhouse-icon-favorite")
    L.tab = L.tabs.challenges

    poolFS = FS(panel, "GameFontHighlightSmall")
    poolFS:SetPoint("LEFT", L.tabs.bucket, "RIGHT", 16, 0)

    -- "This character": the Bucket List narrowed to what the character
    -- playing can advance, with its own level, skill and exploration.
    local mine = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    mine:SetSize(18, 18)
    mine:SetScript("OnClick", function(self)
        DB().thisChar = self:GetChecked() and true or nil
        L.Render()
    end)
    mine.label = FS(panel, "GameFontNormalSmall")
    mine.label:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD - 4, -16)
    mine.label:SetText("This character")
    mine.label:SetTextColor(unpack(Color("TEXT_DIM", { 0.7, 0.7, 0.7 })))
    mine:SetPoint("RIGHT", mine.label, "LEFT", -2, 0)
    L.thisCharCheck = mine

    scroll = CreateFrame("ScrollFrame", nil, panel)
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -HEADER_H)
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD - 14, 4)
    content = CreateFrame("Frame", nil, scroll)
    content:SetSize(1, 1)
    scroll:SetScrollChild(content)

    -- The table is somewhere to read, as the sheet's own (SheetUI's dataBG):
    -- under glass, an opaque reading surface behind the rows, so the world
    -- never shows through a boss name or an empty checkbox. The title band
    -- above it stays glass. The flat look's panel fill is opaque already.
    L.backing = panel:CreateTexture(nil, "BACKGROUND", nil, -3)
    L.backing:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -HEADER_H + 4)
    L.backing:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", 0, 0)
    L.ApplyTheme()
    if AltStable.RegisterThemeCallback and not L._themeHooked then
        AltStable.RegisterThemeCallback(function() L.ApplyTheme() end)
        L._themeHooked = true
    end

    emptyFS = FS(content, "GameFontHighlightSmall")
    emptyFS:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -2)
    emptyFS:SetText("|cff888888The Legacy Challenges have not been read yet.|r")
    emptyFS:Hide()

    local bar = CreateFrame("Slider", nil, panel)
    L.scrollBar = bar
    bar:SetWidth(10)
    bar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -HEADER_H)
    bar:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, 4)
    bar:SetOrientation("VERTICAL")
    bar:SetValueStep(1)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(1, 1, 1, 0.05)
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(1, 1, 1, 0.28)
    thumb:SetSize(10, 32)
    bar:SetThumbTexture(thumb)
    bar:SetScript("OnValueChanged", function(_, value) scroll:SetVerticalScroll(value or 0) end)
    bar:Hide()

    -- The sheet opened again on this tab: catch up on what changed meanwhile.
    -- Always, not only after a missed refresh: exploration and the live
    -- level move without an event this tab listens to (Codex on #383).
    panel:SetScript("OnShow", function()
        if L.isActive then L.Refresh() end
    end)

    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, delta)
        if bar:IsShown() then bar:SetValue((bar:GetValue() or 0) - delta * 3 * ROW_H) end
    end)
end

------------------------------------------------------------
-- The footer: our points, in the sheet's totals bar
------------------------------------------------------------

local function BarOnEnter(self)
    local f = L.footModel
    if not f or f.unread then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(("Legacy Points: %d / %d"):format(f.points, f.max), 1, 1, 1)
    for _, r in ipairs(f.rewards) do
        local name = r.name or L.ItemName(r.itemID) or ("item " .. r.itemID)
        local got = f.points >= r.level
        GameTooltip:AddDoubleLine((got and CHECK .. " " or "") .. name, tostring(r.level),
            got and 0.6 or 1, got and 0.6 or 1, got and 0.6 or 1, 1, 0.82, 0)
    end
    GameTooltip:AddLine("Earned on every character of your Battle.net account.", 0.5, 0.5, 0.5, true)
    GameTooltip:Show()
end

-- The next reward is an item like any other (ItemActions.lua, #584): its
-- tooltip with what a click does, Shift links it, the right button its menu.
local function RewardSpec(r) return r and r.itemID and { id = r.itemID, name = r.name } or nil end

local function RewardOnEnter(self)
    local spec = RewardSpec(self.reward)
    if not spec then return BarOnEnter(self) end
    AltStable.Items.ShowTooltip(self, spec, "ANCHOR_TOPRIGHT")
end

local function RewardOnClick(self, button)
    local spec = RewardSpec(self.reward)
    if spec then AltStable.Items.Click(self, button, spec) end
end

local itemAsked = {}
function L.ItemName(itemID)
    local okN, name = Try(Api("C_Item", "GetItemNameByID"), itemID)
    if okN and name then return name end
    if not itemAsked[itemID] then
        itemAsked[itemID] = true
        Try(Api("C_Item", "RequestLoadItemDataByID"), itemID)
    end
    L.wantItem = itemID
    return nil
end

function L.BuildFooter(mainFrame)
    local tb = mainFrame and mainFrame.totalsBar
    if L.foot or not tb then return end
    local f = CreateFrame("Frame", nil, tb)
    f:SetAllPoints(tb)
    f:Hide()
    f.left = FS(f, "GameFontHighlightSmall")
    f.left:SetPoint("LEFT", f, "LEFT", 10, 0)

    f.reward = CreateFrame("Button", nil, f)
    f.reward:SetHeight(18)
    f.reward:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    f.reward.text = FS(f.reward, "GameFontHighlightSmall", "RIGHT")
    f.reward.text:SetPoint("RIGHT", f.reward, "RIGHT", 0, 0)
    f.reward.icon = f.reward:CreateTexture(nil, "ARTWORK")
    f.reward.icon:SetSize(16, 16)
    f.reward.icon:SetPoint("LEFT", f.reward, "LEFT", 0, 0)
    f.reward:SetScript("OnEnter", RewardOnEnter)
    f.reward:SetScript("OnLeave", HideTip)
    f.reward:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    f.reward:SetScript("OnClick", RewardOnClick)

    -- A plain frame, not a StatusBar: the fill is drawn stretch by stretch.
    local bar = CreateFrame("Frame", nil, f)
    bar:SetHeight(8)
    bar:SetPoint("LEFT", f.left, "RIGHT", 12, 0)
    bar:SetPoint("RIGHT", f.reward, "LEFT", -12, 0)
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetAllPoints()
    bar.bg:SetColorTexture(0, 0, 0, 0.45)
    bar.ticks, bar.segs = {}, {}
    bar:EnableMouse(true)
    bar:SetScript("OnEnter", BarOnEnter)
    bar:SetScript("OnLeave", HideTip)
    bar:SetScript("OnSizeChanged", function() L.PlaceBar() end)
    f.bar = bar
    L.foot = f
end

-- The bar in stretches: one up to each reward, then the rest up to the max.
-- Each takes the next item quality, Common first (the owner: the gear
-- colours), so a reward the game adds later adds a stretch and the colours
-- follow the rewards, never fixed point values. `fill` is the points earned
-- inside the stretch.
local LAST_QUALITY = 7   -- Heirloom; any stretch past it stays Heirloom
function L.BarSegments(m)
    local out, from = {}, 0
    local function add(to)
        if to <= from then return end
        out[#out + 1] = { from = from, to = to, quality = math.min(#out + 1, LAST_QUALITY),
                          fill = math.max(0, math.min(m.points, to) - from) }
        from = to
    end
    for _, r in ipairs(m.rewards) do add(math.min(r.level, m.max)) end
    add(m.max)
    return out
end

local function QualityColor(q)
    if AltStable.QualityRGB then return AltStable.QualityRGB(q) end
    return 1, 1, 1
end

-- Lays the stretches and the reward ticks out along the bar's current width.
function L.PlaceBar()
    local f, m = L.foot, L.footModel
    if not f then return end
    local bar = f.bar
    local segs = (m and not m.unread and m.max > 0) and L.BarSegments(m) or {}
    local w = bar:GetWidth() or 0
    for i, s in ipairs(segs) do
        local t = bar.segs[i]
        if not t then
            t = { track = bar:CreateTexture(nil, "BORDER"), fill = bar:CreateTexture(nil, "ARTWORK") }
            t.fill:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
            bar.segs[i] = t
        end
        local r, g, b = QualityColor(s.quality)
        local x = w * s.from / m.max
        -- What is still to come shows faintly in its colour; what is earned, full.
        t.track:ClearAllPoints()
        t.track:SetPoint("TOPLEFT", bar, "TOPLEFT", x, 0)
        t.track:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", x, 0)
        t.track:SetWidth(math.max(1, w * (s.to - s.from) / m.max))
        t.track:SetColorTexture(r, g, b, 0.18)
        t.track:Show()
        t.fill:ClearAllPoints()
        t.fill:SetPoint("TOPLEFT", bar, "TOPLEFT", x, 0)
        t.fill:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", x, 0)
        t.fill:SetWidth(math.max(1, w * s.fill / m.max))
        t.fill:SetVertexColor(r, g, b, 0.95)
        t.fill:SetShown(s.fill > 0)
    end
    for i = #segs + 1, #bar.segs do
        bar.segs[i].track:Hide()
        bar.segs[i].fill:Hide()
    end

    local rewards = (m and not m.unread) and m.rewards or {}
    for i, r in ipairs(rewards) do
        local t = bar.ticks[i]
        if not t then
            t = bar:CreateTexture(nil, "OVERLAY")
            t:SetSize(2, 12)
            bar.ticks[i] = t
        end
        t:ClearAllPoints()
        t:SetPoint("CENTER", bar, "LEFT", (m.max > 0 and w * math.min(r.level, m.max) / m.max or 0), 0)
        -- A reward reached lights its tick in the colour of the stretch it opens.
        local opens
        for _, s in ipairs(segs) do if s.from == r.level then opens = s end end
        if m.points >= r.level then
            local cr, cg, cb = QualityColor(opens and opens.quality or LAST_QUALITY)
            t:SetColorTexture(cr, cg, cb, 1)
        else
            t:SetColorTexture(0.8, 0.8, 0.8, 0.7)
        end
        t:Show()
    end
    for i = #rewards + 1, #bar.ticks do bar.ticks[i]:Hide() end
end

function L.RenderFooter()
    local f = L.foot
    if not f then return end
    local m = L.FooterModel(L.state)
    L.footModel = m
    local ar, ag, ab = GOLD[1], GOLD[2], GOLD[3]
    if AltStable.GetAccentRGB then ar, ag, ab = AltStable.GetAccentRGB() end
    if m.unread then
        f.left:SetText("|cff888888Legacy Points: not read yet|r")
        f.reward.text:SetText("")
        f.reward.icon:Hide()
        f.reward.reward = nil
        L.PlaceBar()   -- an empty bar, never the last read's
        return
    end
    local hex = ("|cff%02x%02x%02x"):format(ar * 255, ag * 255, ab * 255)
    f.left:SetText(("%s%d|r |cffaaaaaa/ %d Legacy Points|r"):format(hex, m.points, m.max))
    local r = m.nextReward
    if r then
        local name = r.name or L.ItemName(r.itemID) or "next reward"
        local icon = select(2, Try(Api("C_Item", "GetItemIconByID"), r.itemID))
        f.reward.icon:SetTexture(icon)
        f.reward.icon:SetShown(icon ~= nil)
        f.reward.text:SetText(("|cffaaaaaaNext reward:|r %s |cffaaaaaa\194\183 %d %s to go|r"):format(
            name, m.toGo, m.toGo == 1 and "point" or "points"))
        f.reward.reward = r
    else
        f.reward.icon:Hide()
        f.reward.text:SetText(("|cffaaaaaaAll rewards earned \194\183|r %d / %d"):format(m.points, m.max))
        f.reward.reward = nil
    end
    f.reward:SetWidth((f.reward.text:GetStringWidth() or 100) + 22)
    L.PlaceBar()
end

------------------------------------------------------------
-- Refresh, activation, bootstrap
------------------------------------------------------------

function L.Refresh()
    L.dirty = nil
    -- This character's exploration first: an area explored moves Explorer
    -- without any achievement earned (Codex on #383).
    L.ReadExplore()
    L.state = L.Read(L.state)
    L.alts = L.OwnAlts()
    L.model = L.Model(L.state, L.alts)
    L.Render()
    L.RenderFooter()
end

local refreshTimer

-- Exploration read on its own, tab shown or not (#430): an area discovered
-- moves Explorer with no achievement earned, and only CRITERIA_UPDATE says
-- so. One read per 10 s at most (a kill burst is many events; the read is a
-- hundred criteria), never pushed back by later events, and a read still
-- pending at logout is done there, so switching characters right after the
-- discovery keeps it.
local exploreTimer
function L.QueueExplore()
    if exploreTimer then return end
    exploreTimer = C_Timer.NewTimer(10, function()
        exploreTimer = nil
        L.ReadExplore()
    end)
end
function L.FlushExplore()
    if not exploreTimer then return end
    exploreTimer:Cancel()
    exploreTimer = nil
    L.ReadExplore()
end

-- Whether the tab is on screen. Closing the sheet hides the window without
-- calling OnDeactivate (SheetUI's OnHide), so isActive alone would keep a
-- hidden tab re-reading on every burst of CRITERIA_UPDATE (Codex on #381).
function L.Visible()
    return L.isActive and panel ~= nil and panel:IsVisible() and true or false
end

-- A refresh asked for while the tab is not on screen is remembered and done
-- when it shows again (the panel's OnShow).
function L.RequestRefresh(delay)
    if not L.Visible() then
        if L.isActive then L.dirty = true end
        return
    end
    if refreshTimer then return end
    refreshTimer = C_Timer.NewTimer(delay or 1, function()
        refreshTimer = nil
        if L.Visible() then L.Refresh() elseif L.isActive then L.dirty = true end
    end)
end

local function HookRefresh()
    if L._refreshHooked or type(AltStable.RefreshSheet) ~= "function" then return end
    local prev = AltStable.RefreshSheet
    AltStable.RefreshSheet = function(...)
        prev(...)
        if L.isActive then L.RequestRefresh(0) end
    end
    L._refreshHooked = true
end

-- The grid's parts this tab covers. Not the totals bar: it stays, with our
-- points in place of the core's totals.
local GRID_PARTS = { "bodyScroll", "frozenScroll", "headerScroll", "frozenHeader", "hScrollBar" }

function L.HoldMinSize()
    if not AltStable.EnsureWindowMinSize then return end
    local layout = AltStable.LAYOUT or {}
    AltStable.EnsureWindowMinSize((layout.SIDEBAR_WIDTH or 230) + 1 + MIN_PANEL_W,
        (layout.TITLE_H or 30) + (layout.FOOTER_HEIGHT or 22) + 2 + MIN_PANEL_H)
end

function L.Activate(mainFrame)
    -- The panel before the window's size, as Warband does: made after it, a new
    -- panel still measured the window the last tab left, and the first open was
    -- laid out for that one (seen in game, #702).
    L.BuildPanel(mainFrame)
    if AltStable.RequestPluginSize then AltStable.RequestPluginSize(PREFERRED_PANEL_W) end
    L.HoldMinSize()
    L.BuildFooter(mainFrame)
    HookRefresh()
    L.isActive = true
    for _, k in ipairs(GRID_PARTS) do if mainFrame[k] then mainFrame[k]:Hide() end end
    local tb = mainFrame.totalsBar
    if tb then
        tb:Show()
        if tb.core then tb.core:Hide() end
    end
    if L.foot then L.foot:Show() end
    panel:Show()
    L.ReadExplore()
    L.Refresh()
end

function L.Deactivate(mainFrame)
    L.isActive = false
    if panel then panel:Hide() end
    if L.foot then L.foot:Hide() end
    local tb = mainFrame.totalsBar
    if tb and tb.core then tb.core:Show() end
    for _, k in ipairs(GRID_PARTS) do if mainFrame[k] then mainFrame[k]:Show() end end
end

function L.Bootstrap()
    if not AltStable or not AltStable.RegisterPlugin then
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[AltStable Legacy]|r AltStable not found.")
        return
    end
    HookRefresh()
    AltStable.RegisterPlugin({
        id           = ADDON_ID,
        label        = "Legacy Challenges",
        icon         = (AltStable.MEDIA_PATH or "Interface\\AddOns\\AltStable\\Media\\") .. "Icons\\legacy.tga",
        _isPlugin    = true,
        OnActivate   = function(mainFrame) L.Activate(mainFrame) end,
        -- The window changed size under us: maximize, restore, the sidebar (#150).
        OnResize     = function()
            if not L.isActive then return end
            L.HoldMinSize()
            L.Render()
        end,
        OnDeactivate = function(mainFrame) L.Deactivate(mainFrame) end,
        OnForget     = function(guid) if guid then DB().explore[guid] = nil end end,
        -- The Legacy window's drawer (Drawers.lua). Already up, the tab isn't
        -- activated again: its size is asked for here, for the sidebar as it
        -- is now - the drawer's icons only, or the full one floating.
        OnOpen       = function(kind)
            if kind ~= "drawer" or not L.isActive then return end
            if AltStable.RequestPluginSize then AltStable.RequestPluginSize(PREFERRED_PANEL_W) end
            L.HoldMinSize()
        end,
        -- Switched in Options: the Legacy window's tab follows at once.
        OnEnabledChanged = function()
            if AltStable.Drawers then AltStable.Drawers.Apply("legacy") end
        end,
        _test        = L,
    })
    -- Switched on with the Legacy window open: it loads after the window's
    -- show, so its register tells the tab.
    if AltStable.Drawers then AltStable.Drawers.Apply("legacy") end
    -- Explore Azeroth is readable from login on: keep this character's.
    C_Timer.After(3, L.ReadExplore)
end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "PLAYER_LOGIN" then
        C_Timer.After(1, L.Bootstrap)
    elseif event == "PLAYER_LOGOUT" then
        L.FlushExplore()
    elseif event == "ACHIEVEMENT_EARNED" then
        C_Timer.After(1, L.ReadExplore)
        L.RequestRefresh(1)
    elseif event == "GET_ITEM_INFO_RECEIVED" or event == "ITEM_DATA_LOAD_RESULT" then
        -- The reward's name, asked for with RequestLoadItemDataByID: the load
        -- answers with ITEM_DATA_LOAD_RESULT (itemID, success), which may be
        -- the only one to come (Codex on #381).
        local ok = event == "GET_ITEM_INFO_RECEIVED" or arg2
        if ok and L.isActive and L.wantItem and tonumber(arg1) == L.wantItem then L.RenderFooter() end
    else
        -- CRITERIA_UPDATE fires on every kill: debounced, and only read while
        -- the tab shows. The exploration is read either way (#430).
        if event == "CRITERIA_UPDATE" then L.QueueExplore() end
        L.RequestRefresh(2)
    end
end)
for _, ev in ipairs({ "PLAYER_LOGIN", "PLAYER_LOGOUT", "ACHIEVEMENT_EARNED", "CRITERIA_UPDATE", "RECEIVED_ACHIEVEMENT_LIST",
                      "MAJOR_FACTION_RENOWN_LEVEL_CHANGED", "GET_ITEM_INFO_RECEIVED",
                      "ITEM_DATA_LOAD_RESULT" }) do
    frame:RegisterEvent(ev)
end

-- Loaded on demand from the core's PLAYER_LOGIN handler, so PLAYER_LOGIN will
-- not fire for us again.
if IsLoggedIn() then
    C_Timer.After(1, L.Bootstrap)
end
