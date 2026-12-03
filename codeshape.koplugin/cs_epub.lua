--[[--
Non-destructive EPUB XHTML transformer for CodeShape.

Reads any standard EPUB 2/3 archive, reshapes prose `<p>` paragraphs inside
XHTML/HTML chapters with CodeShape, injects `codeshape.css`, and writes a
fresh `.codeshape.epub` copy while leaving the original book untouched.

Uses KOReader's built-in `ffi/archiver` (`Archiver.Reader` + `Archiver.Writer`)
on device, and accepts an optional `archive_backend` table for host unit tests.

SPDX-License-Identifier: MIT
--]]

local reshaper = require("cs_reshaper")
local css_mod = require("cs_css")

local M = {}

local NAMED_ENTITIES = {
    amp    = "&",
    lt     = "<",
    gt     = ">",
    quot   = '"',
    apos   = "'",
    nbsp   = " ",
    mdash  = "\226\128\148",
    ndash  = "\226\128\147",
    hellip = "\226\128\166",
    lsquo  = "\226\128\152",
    rsquo  = "\226\128\153",
    ldquo  = "\226\128\156",
    rdquo  = "\226\128\157",
    euro   = "\226\130\172",
    pound  = "\194\163",
    copy   = "\194\169",
    reg    = "\194\174",
    trade  = "\226\132\162",
    bull   = "\226\128\162",
    middot = "\194\183",
    laquo  = "\194\171",
    raquo  = "\194\187",
    thinsp = " ",
    ensp   = " ",
    emsp   = " ",
}

local function codepoint_to_utf8(cp)
    if not cp or cp < 0 or cp > 0x10FFFF then
        return ""
    end
    if cp == 0xA0 then -- non-breaking space -> normal space for clean wrapping
        return " "
    end
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(
            0xC0 + math.floor(cp / 0x40),
            0x80 + (cp % 0x40)
        )
    elseif cp < 0x10000 then
        return string.char(
            0xE0 + math.floor(cp / 0x1000),
            0x80 + (math.floor(cp / 0x40) % 0x40),
            0x80 + (cp % 0x40)
        )
    else
        return string.char(
            0xF0 + math.floor(cp / 0x40000),
            0x80 + (math.floor(cp / 0x1000) % 0x40),
            0x80 + (math.floor(cp / 0x40) % 0x40),
            0x80 + (cp % 0x40)
        )
    end
end

function M.decode_entities(s)
    return (s:gsub("&([^;%s]+);", function(ent)
        if ent:sub(1, 2) == "#x" or ent:sub(1, 2) == "#X" then
            local cp = tonumber(ent:sub(3), 16)
            return cp and codepoint_to_utf8(cp) or ("&" .. ent .. ";")
        elseif ent:sub(1, 1) == "#" then
            local cp = tonumber(ent:sub(2), 10)
            return cp and codepoint_to_utf8(cp) or ("&" .. ent .. ";")
        end
        return NAMED_ENTITIES[ent] or NAMED_ENTITIES[ent:lower()] or ("&" .. ent .. ";")
    end))
end

--- Compute relative path from an EPUB member (e.g. "OEBPS/Text/ch1.xhtml")
-- to a root-level asset (e.g. "codeshape.css") -> "../../codeshape.css".
function M.relative_css_href(member_path, css_name)
    css_name = css_name or "codeshape.css"
    local clean = member_path:gsub("^/+", "")
    local _, depth = clean:gsub("/", "")
    if depth == 0 then
        return css_name
    end
    return string.rep("../", depth) .. css_name
end

local function is_opf_member(path)
    return path:lower():match("%.opf$") ~= nil
end

local function prefix_opf_title(opf_xml, prefix)
    prefix = prefix or "CodeShape - "
    return (opf_xml:gsub("(<dc:title[^>]*>)(.-)(</dc:title>)", function(open_tag, title, close_tag)
        if title:sub(1, #prefix) == prefix then
            return open_tag .. title .. close_tag
        end
        return open_tag .. prefix .. title .. close_tag
    end, 1))
end

local function is_xhtml_member(path)
    local lower = path:lower()
    if lower:match("^meta%-inf/") then
        return false
    end
    return lower:match("%.xhtml$") ~= nil
        or lower:match("%.html$") ~= nil
        or lower:match("%.htm$") ~= nil
end

local function has_non_prose_markup(inner)
    local lower = inner:lower()
    -- Keep figures, images, math, code blocks, tables, and form controls untouched
    return lower:find("<img[%s/>]") ~= nil
        or lower:find("<svg[%s/>]") ~= nil
        or lower:find("<image[%s/>]") ~= nil
        or lower:find("<table[%s/>]") ~= nil
        or lower:find("<pre[%s/>]") ~= nil
        or lower:find("<code[%s/>]") ~= nil
        or lower:find("<math[%s/>]") ~= nil
        or lower:find("<canvas[%s/>]") ~= nil
        or lower:find("<object[%s/>]") ~= nil
end

local function extract_plain_text(inner)
    -- Replace <br/> with space, strip inline tags, decode entities, collapse whitespace
    local t = inner:gsub("<br%s*/?>", " ")
                   :gsub("<!%-%-.-%-%->", "")
                   :gsub("<[^>]+>", "")
    t = M.decode_entities(t)
    -- Normalize NBSP bytes (0xC2 0xA0) to ASCII space
    t = t:gsub("\194\160", " ")
    t = reshaper.trim(t:gsub("%s+", " "))
    return t
end

local function extract_attr_id(attrs)
    if not attrs then return nil end
    return attrs:match('[%s]id%s*=%s*"([^"]+)"')
        or attrs:match("[%s]id%s*=%s*'([^']+)'")
        or attrs:match('^id%s*=%s*"([^"]+)"')
        or attrs:match("^id%s*=%s*'([^']+)'")
end

--- Transform a single EPUB XHTML chapter document in memory.
-- Returns `(new_xhtml, reshaped_paragraph_count)`.
function M.transform_xhtml(xhtml, member_path, opts)
    opts = opts or {}
    local min_chars = opts.min_para_chars or 24
    local changed = 0

    -- Only reshape `<p ...>...</p>` blocks inside `<body>...</body>`
    local body_open_s, body_open_e = xhtml:find("<[Bb][Oo][Dd][Yy][^>]*>")
    local body_close_s = body_open_e and xhtml:find("</[Bb][Oo][Dd][Yy]>", body_open_e + 1)
    if not body_open_s or not body_close_s then
        return xhtml, 0
    end

    local head_part = xhtml:sub(1, body_open_e)
    local body_inner = xhtml:sub(body_open_e + 1, body_close_s - 1)
    local tail_part = xhtml:sub(body_close_s)

    -- Replace each `<p ...>...</p>` (non-nested, standard prose paragraphs)
    local new_body = body_inner:gsub("<[Pp]([%s>])(.-)</[Pp]>", function(delim, rest)
        local attrs, inner
        if delim == ">" then
            attrs = ""
            inner = rest
        else
            local gt = rest:find(">", 1, true)
            if not gt then
                return "<p" .. delim .. rest .. "</p>"
            end
            attrs = rest:sub(1, gt - 1)
            inner = rest:sub(gt + 1)
            -- Skip self-closing `<p .../>` accidentally spanning to a later `</p>`
            if attrs:sub(-1) == "/" then
                return "<p" .. delim .. rest .. "</p>"
            end
        end

        -- Skip already-reshaped CodeShape paragraphs
        if attrs:find("cs%-", 1) then
            return "<p" .. delim .. rest .. "</p>"
        end
        if has_non_prose_markup(inner) then
            return "<p" .. delim .. rest .. "</p>"
        end

        local plain = extract_plain_text(inner)
        if reshaper.utf8_len(plain) < min_chars then
            return "<p" .. delim .. rest .. "</p>"
        end

        local rows = reshaper.reshape_paragraph(plain, opts)
        if #rows == 0 then
            return "<p" .. delim .. rest .. "</p>"
        end

        changed = changed + 1
        local pid = extract_attr_id(attrs)
        return reshaper.rows_to_xhtml(rows, pid, opts)
    end)

    -- Inject inline `<style>` block at the very end of `<head>` (after publisher stylesheets)
    -- so crengine ALWAYS applies CodeShape styles regardless of OPF manifest or relative paths.
    if changed > 0 then
        if not head_part:find("/* codeshape */", 1, true) then
            local css_text = css_mod.build_css(opts)
            local style_tag = '<style type="text/css">\n/* codeshape */\n' .. css_text .. "\n</style>"
            local updated_head, n = head_part:gsub("(</[Hh][Ee][Aa][Dd]>)", function(closing)
                return style_tag .. "\n" .. closing
            end, 1)
            if n > 0 then
                head_part = updated_head
            end
        end
    end

    return head_part .. new_body .. tail_part, changed
end

--- Default KOReader archive backend using built-in `ffi/archiver`.
local function default_koreader_backend()
    local Archiver = require("ffi/archiver")
    return {
        read_all = function(epub_path)
            local reader = Archiver.Reader:new()
            if not reader:open(epub_path) then
                return nil, reader.err or "failed to open EPUB archive"
            end
            local entries = {}
            for entry in reader:iterate() do
                if entry.mode == "file" then
                    local data = reader:extractToMemory(entry.path)
                    if data then
                        entries[#entries + 1] = { path = entry.path, data = data }
                    end
                end
            end
            reader:close()
            return entries
        end,
        write_all = function(out_path, entries)
            local writer = Archiver.Writer:new()
            if not writer:open(out_path, "epub") then
                return false, writer.err or "failed to create output EPUB"
            end
            -- Write `mimetype` first uncompressed per EPUB specification
            for _, e in ipairs(entries) do
                if e.path == "mimetype" then
                    writer:setZipCompression("store")
                    if not writer:addFileFromMemory(e.path, e.data) then
                        local err = writer.err or "failed writing mimetype"
                        writer:close()
                        return false, err
                    end
                    break
                end
            end
            writer:setZipCompression("deflate")
            for _, e in ipairs(entries) do
                if e.path ~= "mimetype" then
                    if not writer:addFileFromMemory(e.path, e.data) then
                        local err = writer.err or ("failed writing " .. e.path)
                        writer:close()
                        return false, err
                    end
                end
            end
            writer:close()
            return true
        end,
    }
end

--- Transform an entire EPUB file non-destructively into `out_path`.
-- Returns `stats_table` (`{ chapters = N, paragraphs = M }`) or `(nil, err)`.
function M.transform_epub(in_path, out_path, opts, backend)
    opts = opts or {}
    backend = backend or default_koreader_backend()

    local entries, rerr = backend.read_all(in_path)
    if not entries then
        return nil, rerr or "could not read input EPUB"
    end

    local out_entries = {}
    local chapters = 0
    local paragraphs = 0
    local has_mimetype = false

    for _, entry in ipairs(entries) do
        if entry.path == "mimetype" then
            has_mimetype = true
            out_entries[#out_entries + 1] = entry
        elseif entry.path == "codeshape.css" then
            -- Replaced below with fresh CSS matching current options
        elseif is_opf_member(entry.path) then
            out_entries[#out_entries + 1] = {
                path = entry.path,
                data = prefix_opf_title(entry.data, opts.title_prefix or "CodeShape - "),
            }
        elseif is_xhtml_member(entry.path) then
            local transformed, count = M.transform_xhtml(entry.data, entry.path, opts)
            if count > 0 then
                chapters = chapters + 1
                paragraphs = paragraphs + count
            end
            out_entries[#out_entries + 1] = { path = entry.path, data = transformed }
        else
            out_entries[#out_entries + 1] = entry
        end
    end

    if not has_mimetype then
        table.insert(out_entries, 1, { path = "mimetype", data = "application/epub+zip" })
    end

    -- Add generated B&W e-ink stylesheet at archive root
    out_entries[#out_entries + 1] = {
        path = "codeshape.css",
        data = css_mod.build_css(opts),
    }

    local tmp_path = out_path .. ".tmp"
    local ok, werr = backend.write_all(tmp_path, out_entries)
    if not ok then
        os.remove(tmp_path)
        return nil, werr or "failed writing CodeShape EPUB"
    end

    os.remove(out_path)
    local rok, rmsg = os.rename(tmp_path, out_path)
    if not rok then
        os.remove(tmp_path)
        return nil, rmsg or "failed moving CodeShape EPUB into place"
    end

    return { chapters = chapters, paragraphs = paragraphs }
end

return M
