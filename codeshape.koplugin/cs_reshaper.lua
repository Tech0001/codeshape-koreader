--[[--
Pure LuaJIT port of the CodeShape prose-to-code reshaper (codeshape.vercel.app).

Zero external dependencies — runs offline in KOReader (LuaJIT 2.1) and standard Lua 5.1+.
Handles UTF-8 smart quotes, em/en-dashes, ellipses, and accented Latin text cleanly.

SPDX-License-Identifier: MIT
--]]

local M = {}

local function make_set(list)
    local t = {}
    for w in list:gmatch("%S+") do
        t[w] = true
    end
    return t
end

local SUBORD = make_set(
    "because since although though while whereas unless until if when whenever "
    .. "which who whom whose where before after once"
)
local COORD = make_set("and but or so yet nor")
local ADVERB = make_set(
    "however therefore thus also instead otherwise meanwhile then still besides "
    .. "moreover furthermore anyway"
)
local NEG = make_set(
    "not no never nor none nothing nobody nowhere cannot can't won't don't "
    .. "doesn't didn't isn't aren't wasn't weren't shouldn't wouldn't couldn't "
    .. "haven't hasn't hadn't without"
)
local SOFT = make_set("that to of in on for with about from into by as than like")
local ABBR = make_set(
    "e.g i.e etc vs mr mrs ms dr st jr sr inc ltd co approx fig no vol "
    .. "u.s a.m p.m jan feb mar apr jun jul aug sep sept oct nov dec"
)

-- UTF-8 punctuation constants
local EM_DASH  = "\226\128\148" -- —
local EN_DASH  = "\226\128\147" -- –
local ELLIPSIS = "\226\128\166" -- …
local LDQUO    = "\226\128\156" -- “
local RDQUO    = "\226\128\157" -- ”
local LSQUO    = "\226\128\152" -- ‘
local RSQUO    = "\226\128\153" -- ’
local EURO     = "\226\130\172" -- €
local POUND    = "\194\163"     -- £

function M.utf8_len(s)
    local _, count = s:gsub("[^\128-\191]", "")
    return count
end

function M.escape_xml(s)
    return (s:gsub("&", "&amp;")
             :gsub("<", "&lt;")
             :gsub(">", "&gt;")
             :gsub('"', "&quot;"))
end

function M.trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function split_words(text)
    local words = {}
    for w in text:gmatch("%S+") do
        words[#words + 1] = w
    end
    return words
end

function M.bare(w)
    -- Normalize curly apostrophe to ASCII '
    local s = w:gsub(RSQUO, "'"):lower()
    -- Strip leading non-ASCII-letter bytes and trailing non-(letter or ')
    s = s:gsub("^[^a-z]+", ""):gsub("[^a-z']+$", "")
    return s
end

local function ends_with_abbr(s)
    -- Match trailing abbreviation like "Dr." or "e.g." or single-letter initial "J."
    local last = s:match("(%S+)$")
    if not last then return false end
    -- Strip trailing closing quotes/parens if any
    last = last:gsub('["\'%)%]]+$', ""):gsub(RDQUO .. "$", ""):gsub(RSQUO .. "$", "")
    local stem = last:match("^([A-Za-z%.]+)%.$")
    if not stem then return false end
    local clean = stem:gsub("^[^A-Za-z]+", "")
    if #clean == 1 and clean:match("^[A-Z]$") then
        return true
    end
    return ABBR[clean:lower()] == true
end

local function ends_sentence_word(w)
    local s = w
    -- Strip trailing closing quotes / brackets
    while true do
        local prev = s
        s = s:gsub('["\'%)%]]$', "")
             :gsub(RDQUO .. "$", "")
             :gsub(RSQUO .. "$", "")
        if s == prev then break end
    end
    if s:sub(-1):match("[%.!%?]") then
        return true
    end
    if #s >= #ELLIPSIS and s:sub(-#ELLIPSIS) == ELLIPSIS then
        return true
    end
    return false
end

local function starts_sentence_word(w)
    local s = w
    -- Strip leading opening quotes / brackets
    while true do
        local prev = s
        s = s:gsub('^["\'%(%[]', "")
             :gsub("^" .. LDQUO, "")
             :gsub("^" .. LSQUO, "")
        if s == prev then break end
    end
    return s:match("^[A-Z0-9]") ~= nil
end

--- Split prose text into sentences (preserving abbreviations like Dr., e.g., U.S., initials).
function M.sentences(text)
    local words = split_words(text)
    if #words == 0 then return {} end

    local out = {}
    local cur = {}
    for i = 1, #words do
        local w = words[i]
        cur[#cur + 1] = w
        local next_w = words[i + 1]
        if next_w and ends_sentence_word(w) and starts_sentence_word(next_w) then
            local joined = table.concat(cur, " ")
            if not ends_with_abbr(joined) then
                out[#out + 1] = joined
                cur = {}
            end
        end
    end
    if #cur > 0 then
        out[#out + 1] = table.concat(cur, " ")
    end
    return out
end

--- Pull long parentheticals (>= 14 chars inside) out as standalone "comment" chunks.
-- Matches outermost balanced pairs so nested parentheses stay inside their parent comment.
function M.chunks(sentence)
    local pairs_list = {}
    local stack = {}
    for i = 1, #sentence do
        local c = sentence:sub(i, i)
        if c == "(" then
            stack[#stack + 1] = i
        elseif c == ")" and #stack > 0 then
            local open_pos = table.remove(stack)
            pairs_list[#pairs_list + 1] = { open_pos, i }
        end
    end

    table.sort(pairs_list, function(a, b) return a[1] < b[1] end)

    local groups = {}
    for _, pr in ipairs(pairs_list) do
        if #groups == 0 or pr[1] > groups[#groups][2] then
            groups[#groups + 1] = pr
        end
    end

    local res = {}
    local last = 1
    for _, pr in ipairs(groups) do
        local a, b = pr[1], pr[2]
        local inner = sentence:sub(a + 1, b - 1)
        if M.utf8_len(inner) >= 14 then
            local before = M.trim(sentence:sub(last, a - 1))
            if #before > 0 then
                res[#res + 1] = { text = before, comment = false }
            end
            res[#res + 1] = { text = sentence:sub(a, b), comment = true }
            last = b + 1
        end
    end
    local rest = M.trim(sentence:sub(last))
    if #rest > 0 then
        res[#res + 1] = { text = rest, comment = false }
    end

    -- Rejoin stranded trailing punctuation after a parenthetical back onto the previous chunk
    local merged = {}
    for _, ch in ipairs(res) do
        if not ch.comment and ch.text:match("^[%.,;:!%?]+$") and #merged > 0 then
            merged[#merged].text = merged[#merged].text .. ch.text
        else
            merged[#merged + 1] = ch
        end
    end
    return merged
end

local function ends_clause_punct(w)
    if w:sub(-1):match("[,;:]") then
        return true
    end
    if #w >= #EM_DASH and w:sub(-#EM_DASH) == EM_DASH then
        return true
    end
    if #w >= #EN_DASH and w:sub(-#EN_DASH) == EN_DASH then
        return true
    end
    return false
end

-- Two-word compound conjunctions that should never be split across a clause break
-- (e.g., "as if", "even though", "so that", "rather than", "as though").
local COMPOUND_PAIR = {
    ["as|if"]        = true,
    ["as|though"]    = true,
    ["even|if"]      = true,
    ["even|though"]  = true,
    ["even|when"]    = true,
    ["even|while"]   = true,
    ["so|that"]      = true,
    ["only|if"]      = true,
    ["except|if"]    = true,
    ["except|when"]  = true,
    ["just|as"]      = true,
    ["just|before"]  = true,
    ["just|after"]   = true,
    ["not|only"]     = true,
}

--- Break one prose chunk into clause segments with indent depths (0..2).
function M.clauses(text)
    local words = split_words(text)
    local segs = {}
    local cur = {}
    local cur_len = 0
    local depth = 0
    local next_depth = 0
    local total = M.utf8_len(text)
    local consumed = 0

    local function push()
        if #cur > 0 then
            segs[#segs + 1] = { text = table.concat(cur, " "), depth = depth }
            depth = next_depth
            cur = {}
            cur_len = 0
        end
    end

    for _, w in ipairs(words) do
        local b = M.bare(w)
        local remaining = total - consumed
        local is_sub = SUBORD[b]
        local is_coord = COORD[b]
        local is_adv = ADVERB[b]
        local carry = nil
        if #cur > 0 and (is_sub or is_coord or is_adv)
           and cur_len >= (is_coord and 24 or 14)
           and remaining >= 14
        then
            -- Keep compound conjunctions ("as if", "even though", ...) together on the new clause
            if #cur >= 2 then
                local prev_b = M.bare(cur[#cur])
                if COMPOUND_PAIR[prev_b .. "|" .. b] then
                    carry = table.remove(cur)
                end
            end
            next_depth = is_sub and math.min(math.max(depth, 0) + 1, 2) or 1
            push()
        end

        if carry then
            local clen = M.utf8_len(carry)
            cur[#cur + 1] = carry
            cur_len = cur_len + clen + 1
        end
        local wlen = M.utf8_len(w)
        cur[#cur + 1] = w
        cur_len = cur_len + wlen + 1
        consumed = consumed + wlen + 1

        if w == EM_DASH or w == EN_DASH then
            table.remove(cur)
            if #cur > 0 then
                cur[#cur] = cur[#cur] .. " " .. EM_DASH
            end
            next_depth = math.max(depth, 1)
            push()
        elseif ends_clause_punct(w) and cur_len >= 18 and (total - consumed) >= 12 then
            next_depth = math.max(depth, 1)
            push()
        end
    end
    push()

    -- Merge tiny trailing fragments (< 10 chars) back into their predecessor
    for i = #segs, 2, -1 do
        if M.utf8_len(segs[i].text) < 10 then
            segs[i - 1].text = segs[i - 1].text .. " " .. segs[i].text
            table.remove(segs, i)
        end
    end

    return segs
end

--- Greedy line wrapper that prefers breaking before soft words (that, to, of...) near the edge.
function M.wrap(text, width)
    width = math.max(16, width or 56)
    if M.utf8_len(text) <= width then
        return { text }
    end
    local words = split_words(text)
    local lines = {}
    local line = {}
    local line_len = 0

    for _, w in ipairs(words) do
        local wlen = M.utf8_len(w)
        local cand = (#line == 0) and wlen or (line_len + 1 + wlen)
        if #line > 0 and cand > width then
            local cut = #line
            local lo = math.max(1, #line - 3)
            for k = #line, lo, -1 do
                if SOFT[M.bare(line[k])] then
                    cut = k
                    break
                end
            end
            -- Build left half (1..cut-1 if cut < #line else 1..#line)
            if cut == #line and not SOFT[M.bare(line[cut])] then
                lines[#lines + 1] = table.concat(line, " ")
                line = { w }
                line_len = wlen
            else
                -- Wait: match JS behavior: cut is the 1-based index where the soft word starts
                -- JS: cut = k (0-based), lines.push(line.slice(0, cut)), line = line.slice(cut)
                local head = {}
                local tail = {}
                if SOFT[M.bare(line[cut])] and cut > 1 then
                    for j = 1, cut - 1 do head[#head + 1] = line[j] end
                    for j = cut, #line do tail[#tail + 1] = line[j] end
                else
                    for j = 1, #line do head[#head + 1] = line[j] end
                end
                lines[#lines + 1] = table.concat(head, " ")
                tail[#tail + 1] = w
                line = tail
                line_len = M.utf8_len(table.concat(line, " "))
            end
        else
            line[#line + 1] = w
            line_len = cand
        end
    end
    if #line > 0 then
        lines[#lines + 1] = table.concat(line, " ")
    end
    return lines
end

local function is_word_start(s, i)
    local b = s:byte(i)
    if not b then return false end
    -- ASCII letter or Latin-1 supplement UTF-8 lead byte (0xC3)
    if (b >= 65 and b <= 90) or (b >= 97 and b <= 122) then
        return true
    end
    if b == 0xC3 then
        local b2 = s:byte(i + 1)
        if b2 and b2 >= 0x80 and b2 <= 0xBF and b2 ~= 0x97 and b2 ~= 0xB7 then
            return true
        end
    end
    return false
end

local function scan_word_end(s, i)
    local n = #s
    while i <= n do
        local b = s:byte(i)
        if (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
           or (b >= 48 and b <= 57) or b == 39 or b == 45
        then
            i = i + 1
        elseif b == 0xC3 and i + 1 <= n then
            i = i + 2
        elseif s:sub(i, i + #RSQUO - 1) == RSQUO then
            i = i + #RSQUO
        else
            break
        end
    end
    if i <= n and s:byte(i) == 42 then -- trailing '*'
        i = i + 1
    end
    return i - 1
end

local function scan_number_end(s, i)
    local n = #s
    local start = i
    -- Optional currency prefix ($, €, £)
    if s:sub(i, i) == "$" then
        i = i + 1
    elseif s:sub(i, i + #EURO - 1) == EURO then
        i = i + #EURO
    elseif s:sub(i, i + #POUND - 1) == POUND then
        i = i + #POUND
    end
    local dstart = i
    while i <= n and s:byte(i) >= 48 and s:byte(i) <= 57 do
        i = i + 1
    end
    if i == dstart then
        return nil
    end
    -- Decimal/comma/colon continuations like 3.5, 1,200, 10:30
    while i + 1 <= n and s:sub(i, i):match("[.,:]") and s:byte(i + 1) >= 48 and s:byte(i + 1) <= 57 do
        i = i + 1
        while i <= n and s:byte(i) >= 48 and s:byte(i) <= 57 do
            i = i + 1
        end
    end
    -- Optional suffix: %, bn, st, nd, rd, th, k, K, m, M, B, x, s
    local rest = s:sub(i)
    local suf = rest:match("^(bn)") or rest:match("^(st)") or rest:match("^(nd)")
                or rest:match("^(rd)") or rest:match("^(th)") or rest:match("^([%%kKmMBxs])")
    if suf then
        -- Only consume alpha suffix if not followed by another letter
        local after = s:byte(i + #suf)
        if suf == "%" or not (after and ((after >= 65 and after <= 90) or (after >= 97 and after <= 122))) then
            i = i + #suf
        end
    end
    if i > start then return i - 1 end
    return nil
end

local function classify_word(word, is_first)
    local b = M.bare(word)
    if NEG[b] then
        return "cs-ng"
    elseif SUBORD[b] or COORD[b] or ADVERB[b] then
        return "cs-k"
    end
    local stripped = word:gsub(RSQUO .. "s$", ""):gsub("'s$", "")
    if stripped:match("^[A-Z][A-Z]+%*?$") then
        return "cs-ac"
    elseif word:match("^[A-Z][a-z]") and not is_first and word ~= "I" then
        return "cs-ty"
    end
    return nil
end

-- Exact light-theme palette from codeshape.vercel.app (high contrast on Kaleido 3 / Colorsoft)
M.COLORS = {
    kw   = "#8e4ec6", -- purple: clause joiners (and, but, because, however)
    neg  = "#d6246e", -- pink/crimson: negations (not, never, cannot)
    str  = "#297c3b", -- green: quoted speech
    num  = "#a35200", -- amber: numbers and units
    typ  = "#0068d6", -- blue: proper names, acronyms, URLs
    com  = "#6f6f6f", -- gray: parenthetical asides
    rail = "#888888", -- subtle indent guide rail
}

local function resolve_hl_mode(enable_or_mode)
    if enable_or_mode == false or enable_or_mode == "off" then
        return "off"
    elseif enable_or_mode == "color" then
        return "color"
    else
        return "bw"
    end
end

--- Tokenize one line and wrap semantic tokens according to highlight mode ("bw", "color", or "off").
function M.highlight(text, sentence_start, mode_or_bool)
    local mode = resolve_hl_mode(mode_or_bool)
    if mode == "off" then
        return M.escape_xml(text)
    end
    local is_color = (mode == "color")
    local C = M.COLORS
    local out = {}
    local first = sentence_start == true
    local i = 1
    local n = #text

    while i <= n do
        -- 1. Whitespace
        local ws_end = text:match("^%s+()", i)
        if ws_end then
            out[#out + 1] = text:sub(i, ws_end - 1)
            i = ws_end
        else
            -- 2. URL
            local url = text:match("^(https?://[^%s%)]+)", i)
            if url then
                if is_color then
                    out[#out + 1] = '<span class="cs-u" style="color:' .. C.typ .. ';text-decoration:underline;">' .. M.escape_xml(url) .. "</span>"
                else
                    out[#out + 1] = '<span class="cs-u">' .. M.escape_xml(url) .. "</span>"
                end
                i = i + #url
                first = false
            -- 3. Quoted strings (“...”, "...", ‘...’)
            elseif text:sub(i, i) == '"' or text:sub(i, i + #LDQUO - 1) == LDQUO or text:sub(i, i + #LSQUO - 1) == LSQUO then
                local open_q, close_q
                if text:sub(i, i) == '"' then
                    open_q, close_q = '"', '"'
                elseif text:sub(i, i + #LDQUO - 1) == LDQUO then
                    open_q, close_q = LDQUO, RDQUO
                else
                    open_q, close_q = LSQUO, RSQUO
                end
                local close_pos = text:find(close_q, i + #open_q, true)
                if close_pos and (close_pos - i) <= 260 then
                    local tok = text:sub(i, close_pos + #close_q - 1)
                    if is_color then
                        out[#out + 1] = '<span class="cs-s" style="color:' .. C.str .. ';">' .. M.escape_xml(tok) .. "</span>"
                    else
                        out[#out + 1] = '<i class="cs-s">' .. M.escape_xml(tok) .. "</i>"
                    end
                    i = close_pos + #close_q
                    first = false
                else
                    out[#out + 1] = '<span class="cs-pn">' .. M.escape_xml(open_q) .. "</span>"
                    i = i + #open_q
                end
            else
                -- 4. Numbers (including currency & units)
                local num_end = scan_number_end(text, i)
                if num_end then
                    local tok = text:sub(i, num_end)
                    if is_color then
                        out[#out + 1] = '<span class="cs-nu" style="color:' .. C.num .. ';font-weight:bold;">' .. M.escape_xml(tok) .. "</span>"
                    else
                        out[#out + 1] = '<b class="cs-nu">' .. M.escape_xml(tok) .. "</b>"
                    end
                    i = num_end + 1
                    first = false
                -- 5. Words
                elseif is_word_start(text, i) then
                    local w_end = scan_word_end(text, i)
                    local word = text:sub(i, w_end)
                    local cls = classify_word(word, first)
                    local esc_w = M.escape_xml(word)
                    if is_color then
                        if cls == "cs-ng" then
                            out[#out + 1] = '<b class="cs-ng" style="color:' .. C.neg .. ';">' .. esc_w .. "</b>"
                        elseif cls == "cs-k" then
                            out[#out + 1] = '<span class="cs-k" style="color:' .. C.kw .. ';font-weight:bold;">' .. esc_w .. "</span>"
                        elseif cls == "cs-ac" then
                            out[#out + 1] = '<b class="cs-ac" style="color:' .. C.typ .. ';">' .. esc_w .. "</b>"
                        elseif cls == "cs-ty" then
                            out[#out + 1] = '<span class="cs-ty" style="color:' .. C.typ .. ';">' .. esc_w .. "</span>"
                        else
                            out[#out + 1] = esc_w
                        end
                    else
                        if cls == "cs-ng" then
                            out[#out + 1] = '<b class="cs-ng"><u>' .. esc_w .. "</u></b>"
                        elseif cls == "cs-k" or cls == "cs-ac" then
                            out[#out + 1] = '<b class="' .. cls .. '">' .. esc_w .. "</b>"
                        elseif cls then
                            out[#out + 1] = '<span class="' .. cls .. '">' .. esc_w .. "</span>"
                        else
                            out[#out + 1] = esc_w
                        end
                    end
                    i = w_end + 1
                    first = false
                else
                    -- 6. Punctuation (consume one UTF-8 character)
                    local b = text:byte(i)
                    local char_len = 1
                    if b >= 0xF0 then char_len = 4
                    elseif b >= 0xE0 then char_len = 3
                    elseif b >= 0xC0 then char_len = 2
                    end
                    local ch = text:sub(i, math.min(n, i + char_len - 1))
                    out[#out + 1] = '<span class="cs-pn">' .. M.escape_xml(ch) .. "</span>"
                    i = i + char_len
                end
            end
        end
    end

    return table.concat(out)
end

--- Reshape a single prose paragraph string into structured rows:
-- { { indent = 0..3, kind = "prose"|"comment", html = "...", plain = "..." }, ... }
function M.reshape_paragraph(text, opts)
    opts = opts or {}
    local max_len = opts.width or 56
    local hl_mode = opts.color_mode
    if not hl_mode then
        hl_mode = (opts.highlight == false) and "off" or "bw"
    end
    local cleaned = M.trim((text or ""):gsub("%s+", " "))
    if #cleaned == 0 then
        return {}
    end

    local rows = {}
    for _, s in ipairs(M.sentences(cleaned)) do
        if M.utf8_len(s) <= max_len then
            rows[#rows + 1] = {
                indent = 0,
                kind = "prose",
                plain = s,
                html = M.highlight(s, true, hl_mode),
            }
        else
            local first_seg = true
            local last_depth = 0
            for _, ch in ipairs(M.chunks(s)) do
                if ch.comment then
                    local d = math.min(last_depth + 1, 3)
                    for _, ln in ipairs(M.wrap(ch.text, max_len - d * 2)) do
                        rows[#rows + 1] = {
                            indent = d,
                            kind = "comment",
                            plain = ln,
                            html = '<i class="cs-c" style="color:' .. M.COLORS.com .. ';">' .. M.escape_xml(ln) .. "</i>",
                        }
                    end
                else
                    for _, seg in ipairs(M.clauses(ch.text)) do
                        local d = first_seg and 0 or math.max(1, seg.depth)
                        local wrapped = M.wrap(seg.text, max_len - d * 2)
                        for idx, ln in ipairs(wrapped) do
                            rows[#rows + 1] = {
                                indent = d + (idx > 1 and 1 or 0),
                                kind = "prose",
                                plain = ln,
                                html = M.highlight(ln, first_seg and idx == 1, hl_mode),
                            }
                        end
                        last_depth = d
                        first_seg = false
                    end
                end
            end
        end
    end

    return rows
end

--- Render a list of reshaped rows into XHTML lines suitable for crengine / EPUB.
-- Uses inline Unicode indent rails (`&#160;&#160;&#x2502;&#160;`) inside `<span class="cs-g">`
-- so clause indentation and vertical guides render reliably in KOReader/crengine even when
-- "Ignore publisher styles" / "Embedded styles: Off" is enabled.
function M.rows_to_xhtml(rows, wrapper_id, opts)
    opts = opts or {}
    local guides = opts.indent_guides ~= false
    local spacing = opts.line_spacing or "normal"
    local para_mb = spacing == "compact" and "0.55em" or (spacing == "relaxed" and "1.0em" or "0.8em")
    local lh = spacing == "compact" and "1.25" or (spacing == "relaxed" and "1.6" or "1.4")

    local out = {}
    local div_style = 'margin-top:0.2em;margin-bottom:' .. para_mb .. ';text-align:left;'
    if wrapper_id and #wrapper_id > 0 then
        out[#out + 1] = '<div class="cs-p" id="' .. M.escape_xml(wrapper_id) .. '" style="' .. div_style .. '">'
    else
        out[#out + 1] = '<div class="cs-p" style="' .. div_style .. '">'
    end
    for _, r in ipairs(rows) do
        local ind = math.max(0, math.min(3, r.indent or 0))
        local cls = "cs-l cs-i" .. tostring(ind)
        local p_style = "margin-top:0;margin-bottom:0.12em;margin-left:0;text-indent:0;text-align:left;line-height:" .. lh .. ";"
        local prefix = ""
        if ind > 0 then
            if guides then
                local unit = '<span class="cs-g" style="color:#888888;font-weight:normal;font-style:normal;">&#160;&#160;&#x2502;&#160;</span>'
                prefix = string.rep(unit, ind)
            else
                prefix = '<span class="cs-g">' .. string.rep("&#160;&#160;&#160;", ind) .. "</span>"
            end
        end
        if r.kind == "comment" then
            cls = cls .. " cs-cm"
            p_style = p_style .. "color:#555555;font-style:italic;"
        end
        out[#out + 1] = '<p class="' .. cls .. '" style="' .. p_style .. '">' .. prefix .. r.html .. "</p>"
    end
    if opts.para_gap ~= false then
        out[#out + 1] = '<p class="cs-gap" style="margin:0;padding:0;line-height:0.55;font-size:0.65em;">&#160;</p>'
    end
    out[#out + 1] = "</div>"
    return table.concat(out, "\n")
end

--- Reshape multi-paragraph plain text (for Quick Popup / highlighted passages / TXT).
function M.reshape_text_to_html(input, opts)
    opts = opts or {}
    local norm = (input or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    local blocks = {}
    -- Split on blank lines
    local pos = 1
    while pos <= #norm do
        local s, e = norm:find("\n%s*\n", pos)
        if s then
            local blk = M.trim(norm:sub(pos, s - 1))
            if #blk > 0 then blocks[#blocks + 1] = blk end
            pos = e + 1
        else
            local blk = M.trim(norm:sub(pos))
            if #blk > 0 then blocks[#blocks + 1] = blk end
            break
        end
    end

    local out = {}
    for _, blk in ipairs(blocks) do
        -- Detect markdown heading
        local heading = blk:match("^#+%s+(.+)$")
        if heading and not blk:find("\n") then
            out[#out + 1] = '<p class="cs-h"><span class="cs-hash">#</span> ' .. M.escape_xml(heading) .. "</p>"
        else
            local rows = M.reshape_paragraph(blk, opts)
            if #rows > 0 then
                out[#out + 1] = M.rows_to_xhtml(rows, nil, opts)
            end
        end
    end
    return table.concat(out, "\n")
end

return M
