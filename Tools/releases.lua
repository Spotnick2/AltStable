-- Tools/releases.lua: writes Releases.lua (the What's new window's notes,
-- #511) from CHANGELOG.md. Never shipped (.pkgmeta ignores Tools). Taken from
-- ParsePartout's (its #45), for AltStable's changelog.
--
--   lua Tools\releases.lua            (from the repo root)
--
-- Run it after every change to CHANGELOG.md, the release prep's included:
-- tests\test_whatsnew.lua fails while the two disagree. A test loads this
-- file with dofile and gets the module (parse, render) without writing.
--
-- The changelog's shape: one "## vX.Y.Z - date" heading per release (any
-- other "##" heading is skipped). Under it, the summary in prose, then "###"
-- sections (New, Changed, Fixed) of "- " bullets, wrapped lines indented, and
-- "  - " sub-bullets. Kept for the window:
--   * the summary, without its build line ("Built for client ...") and its
--     sync line ("vX syncs with everything vY does"), and without the
--     paragraph on restarting or /reload (the player has already updated);
--   * each section but "AltStable Companion" (the same words every release)
--     and "For addon authors";
--   * each bullet and sub-bullet as one line of client text: its lines
--     joined, "|" doubled, a link's text without its address, `code` in a
--     light blue. Gold only for a top-level bullet's lead (a **bold** it
--     starts with, the feature's name); any other **bold** (a menu path or a
--     key a sub-bullet starts with, the summary's highlights) is plain text,
--     so the names stand out (owner and Codex review of #628, 2026-12-06).
-- Only the newest KEEP releases: the window shows what was skipped since the
-- last one seen, and the whole changelog would ship 120 KB.

local M = {}

M.KEEP = 10
M.GOLD = "|cffffd100"
M.CODE = "|cffa8d8f0"
M.BULLET = "\226\128\162 "   -- U+2022 and a space
M.SUB = "    \226\128\147 "  -- an indent, U+2013 and a space
M.SKIP_SECTIONS = { ["AltStable Companion"] = true, ["For addon authors"] = true }

-- One note's markdown, its lines already joined, as client text. `lead`: a
-- bullet, whose leading **bold** is gold; every other **bold** is plain.
function M.inline(s, lead)
    s = s:gsub("|", "||")   -- first: the codes below add the only single bars
    s = s:gsub("%[([^%]]+)%]%([^%)]+%)", "%1")
    local head = ""
    if lead then
        local b, rest = s:match("^%*%*(.-)%*%*(.*)$")
        -- A code span in the lead stays gold: colours don't nest.
        if b then head, s = M.GOLD .. b:gsub("`", "") .. "|r", rest end
    end
    s = s:gsub("%*%*(.-)%*%*", "%1")
    s = s:gsub("`([^`]+)`", function(x) return M.CODE .. x .. "|r" end)
    return head .. s
end

-- "## v1.21.0 - 2026-12-05" -> "1.21.0", "2026-12-05"; nil for any other heading.
function M.heading(line)
    local v, rest = line:match("^##%s+[vV](%d[%w%.%-]*)(.*)$")
    if not v then return nil end
    return v, rest:match("(%d%d%d%d%-%d%d%-%d%d)")
end

-- The summary's paragraphs, without what only matters while updating.
local function summary(paras)
    local out = {}
    for _, p in ipairs(paras) do
        if not (p:find("^%*%*Updating with the game running") or p:find("^A `/reload` is enough")) then
            p = p:gsub("%s*Built for client [%d%.]+[^%.]*%.", "")
            p = p:gsub("%s*v%d[%d%.]* syncs with .-%sdoes%.", "")
            p = p:match("^%s*(.-)%s*$")
            if p ~= "" then out[#out + 1] = M.inline(p) end
        end
    end
    return out
end

-- CHANGELOG.md's text -> { { version, date, summary = {...}, sections =
-- { { title, items = {...} } } }, ... }, newest first, at most KEEP.
function M.parse(text)
    text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
    local releases = {}
    local rel, paras, para, section, item
    local function flushItem()
        if item and section then section.items[#section.items + 1] = item.prefix .. M.inline(table.concat(item, " "), item.prefix == M.BULLET) end
        item = nil
    end
    local function flushPara()
        if para then paras[#paras + 1] = table.concat(para, " ") end
        para = nil
    end
    local function close()
        flushItem(); flushPara()
        if rel then
            rel.summary = summary(paras)
            releases[#releases + 1] = rel
        end
        rel, section = nil, nil
    end
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        local h2 = line:match("^##%s") and not line:match("^###")
        if h2 then
            close()
            local v, date = M.heading(line)
            if v then rel, paras = { version = v, date = date, sections = {} }, {} end
        elseif rel and line:match("^###%s") then
            flushItem(); flushPara()
            local title = line:match("^###%s+(.-)%s*$")
            if M.SKIP_SECTIONS[title] then
                section = { skip = true, items = {} }
            else
                section = { title = title, items = {} }
                rel.sections[#rel.sections + 1] = section
            end
        elseif rel then
            local text = line:match("^%s*(.-)%s*$")
            if not section then
                if text == "" then flushPara()
                else para = para or {}; para[#para + 1] = text end
            elseif section.skip then
                -- nothing kept
            elseif line:match("^%- ") then
                flushItem()
                item = { prefix = M.BULLET, (line:sub(3):match("^%s*(.-)%s*$")) }
            elseif line:match("^%s+%- ") then
                flushItem()
                item = { prefix = M.SUB, (line:match("^%s+%- (.-)%s*$")) }
            elseif text == "" then
                flushItem()
            elseif item then
                item[#item + 1] = text
            end
        end
    end
    close()
    -- Sections left empty (a skipped one had nothing else) drop out.
    for _, r in ipairs(releases) do
        for i = #r.sections, 1, -1 do
            if #r.sections[i].items == 0 then table.remove(r.sections, i) end
        end
    end
    while #releases > M.KEEP do table.remove(releases) end
    return releases
end

-- The releases as Releases.lua's source.
function M.render(releases)
    local q = function(s) return string.format("%q", s) end
    local out = {
        "-- Releases.lua: the What's new window's notes (WhatsNew.lua), newest first.",
        "-- Generated by Tools/releases.lua from CHANGELOG.md: do not edit. After a",
        "-- change to the changelog, run: lua Tools\\releases.lua",
        "",
        "AltStable = AltStable or {}",
        "AltStable.RELEASES = {",
    }
    for _, r in ipairs(releases) do
        out[#out + 1] = "    {"
        out[#out + 1] = "        version = " .. q(r.version) .. ","
        if r.date then out[#out + 1] = "        date = " .. q(r.date) .. "," end
        out[#out + 1] = "        summary = {"
        for _, s in ipairs(r.summary) do out[#out + 1] = "            " .. q(s) .. "," end
        out[#out + 1] = "        },"
        out[#out + 1] = "        sections = {"
        for _, s in ipairs(r.sections) do
            out[#out + 1] = "            {"
            out[#out + 1] = "                title = " .. q(s.title) .. ","
            out[#out + 1] = "                items = {"
            for _, it in ipairs(s.items) do out[#out + 1] = "                    " .. q(it) .. "," end
            out[#out + 1] = "                },"
            out[#out + 1] = "            },"
        end
        out[#out + 1] = "        },"
        out[#out + 1] = "    },"
    end
    out[#out + 1] = "}"
    return table.concat(out, "\n") .. "\n"
end

-- Run as a script (not loaded by a test): write Releases.lua.
local script = arg and arg[0] and arg[0]:gsub("\\", "/"):match("Tools/releases%.lua$")
if script then
    local f = assert(io.open("CHANGELOG.md", "rb"), "run from the repo root: CHANGELOG.md not found")
    local releases = M.parse(f:read("*a"))
    f:close()
    local w = assert(io.open("Releases.lua", "wb"))
    w:write(M.render(releases))
    w:close()
    io.write(string.format("Releases.lua: %d releases\n", #releases))
end

return M
