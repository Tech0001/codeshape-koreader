#!/usr/bin/env luajit
--[[
Automated test suite for codeshape.koplugin (runs on LuaJIT 2.1 — same VM as KOReader).
Usage: luajit tests/run_tests.lua
]]

package.path = "./codeshape.koplugin/?.lua;" .. package.path

local reshaper = require("cs_reshaper")
local css_mod = require("cs_css")
local epub = require("cs_epub")

local passed = 0
local failed = 0

local function assert_eq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s\n  expected: %s\n  actual:   %s", msg or "assert_eq failed", tostring(expected), tostring(actual)), 2)
    end
end

local function assert_true(cond, msg)
    if not cond then
        error(msg or "assert_true failed", 2)
    end
end

local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        io.write(string.format("  [PASS] %s\n", name))
    else
        failed = failed + 1
        io.write(string.format("  [FAIL] %s\n    %s\n", name, tostring(err)))
    end
end

io.write("Running CodeShape KOReader test suite...\n")

test("sentences preserves abbreviations and initials", function()
    local s = reshaper.sentences("Dr. Smith visited the U.S. yesterday. E.g. he saw J. K. Rowling! Did it work? Yes.")
    assert_eq(#s, 4, "sentence count")
    assert_eq(s[1], "Dr. Smith visited the U.S. yesterday.", "s1")
    assert_eq(s[2], "E.g. he saw J. K. Rowling!", "s2")
    assert_eq(s[3], "Did it work?", "s3")
    assert_eq(s[4], "Yes.", "s4")
end)

test("chunks extracts long parentheticals and keeps short ones inline", function()
    local text = "Important words (keywords, names, and numbers) are styled (1) clearly."
    local c = reshaper.chunks(text)
    assert_eq(#c, 3, "chunk count")
    assert_eq(c[1].comment, false)
    assert_eq(c[1].text, "Important words")
    assert_eq(c[2].comment, true)
    assert_eq(c[2].text, "(keywords, names, and numbers)")
    assert_eq(c[3].comment, false)
    assert_eq(c[3].text, "are styled (1) clearly.")
end)

test("chunks handles nested parentheses and trailing punctuation", function()
    local text = "This idea (which includes (nested) details for clarity)."
    local c = reshaper.chunks(text)
    assert_eq(#c, 2, "merged trailing period")
    assert_eq(c[2].comment, true)
    assert_eq(c[2].text, "(which includes (nested) details for clarity).")
end)

test("clauses indents subordinate and coordinate clauses", function()
    local segs = reshaper.clauses(
        "Sentences become statements because clauses step in one level, and words like not are flagged clearly."
    )
    assert_true(#segs >= 3, "expected at least 3 clause segments, got " .. #segs)
    assert_eq(segs[1].depth, 0, "first clause at depth 0")
    assert_true(segs[2].depth >= 1, "subordinate clause indented")
end)

test("clauses keeps compound conjunctions like 'as if' and 'even though' together", function()
    local segs = reshaper.clauses("Seeing it now made Bowman feel as if the vacation was back on track.")
    assert_eq(#segs, 2, "two clauses")
    assert_eq(segs[1].text, "Seeing it now made Bowman feel", "no stranded 'as'")
    assert_eq(segs[2].text, "as if the vacation was back on track.", "'as if' kept together")

    local segs2 = reshaper.clauses("They kept hiking up the ridge even though the storm had already started.")
    assert_eq(#segs2, 2, "two clauses for even though")
    assert_true(segs2[2].text:match("^even though ") ~= nil, "'even though' kept together")
end)

test("clauses handles UTF-8 em-dashes cleanly", function()
    local em = "\226\128\148"
    local segs = reshaper.clauses("The ferry crossed the narrow channel " .. em .. " carrying passengers toward the northern harbor.")
    assert_true(#segs >= 2, "split on em-dash")
    assert_true(segs[1].text:find(em, 1, true) ~= nil, "em-dash attached to preceding segment")
end)

test("wrap prefers breaking before soft words and respects UTF-8 length", function()
    local lines = reshaper.wrap("Code makes reading dense technical prose much easier to scan on e-ink displays", 40)
    assert_true(#lines >= 2, "wrapped into >= 2 lines")
    for _, l in ipairs(lines) do
        assert_true(reshaper.utf8_len(l) <= 44, "line reasonably bounded: " .. l)
    end
end)

test("highlight classifies negations, keywords, acronyms, names, numbers, quotes, URLs", function()
    local h = reshaper.highlight(
        'Alice can\'t ignore ADHD because "proving" 3.5% gains on https://example.com matters.',
        true,
        true
    )
    -- Sentence-start 'Alice' should NOT be tagged cs-ty; mid-sentence names are
    assert_true(not h:find('<span class="cs-ty">Alice</span>', 1, true), "sentence start not cs-ty")
    assert_true(h:find('<b class="cs-ng"><u>can\'t</u></b>', 1, true) ~= nil, "negation tagged")
    assert_true(h:find('<b class="cs-ac">ADHD</b>', 1, true) ~= nil, "acronym tagged")
    assert_true(h:find('<b class="cs-k">because</b>', 1, true) ~= nil, "keyword tagged")
    assert_true(h:find('<i class="cs-s">&quot;proving&quot;</i>', 1, true) ~= nil, "quote tagged")
    assert_true(h:find('<b class="cs-nu">3.5%</b>', 1, true) ~= nil, "number tagged")
    assert_true(h:find('<span class="cs-u">https://example.com</span>', 1, true) ~= nil, "url tagged")

    local h2 = reshaper.highlight("I told Bob not to stop.", true, true)
    assert_true(not h2:find('<span class="cs-ty">I</span>', 1, true), "'I' not tagged cs-ty")
    assert_true(h2:find('<span class="cs-ty">Bob</span>', 1, true) ~= nil, "mid-sentence proper name tagged")
    assert_true(h2:find('<b class="cs-ng"><u>not</u></b>', 1, true) ~= nil, "'not' tagged cs-ng")
end)

test("color mode emits codeshape.vercel.app light-theme semantic colors", function()
    local h = reshaper.highlight(
        'Bob will never skip ADHD because "proving" 120 items matters.',
        true,
        "color"
    )
    assert_true(h:find('color:#d6246e', 1, true) ~= nil, "pink negation")
    assert_true(h:find('color:#8e4ec6', 1, true) ~= nil, "purple keyword")
    assert_true(h:find('color:#297c3b', 1, true) ~= nil, "green quote")
    assert_true(h:find('color:#a35200', 1, true) ~= nil, "amber number")
    assert_true(h:find('color:#0068d6', 1, true) ~= nil, "blue acronym")

    local css = css_mod.build_css({ color_mode = "color" })
    assert_true(css:find("#d6246e", 1, true) ~= nil, "color CSS neg")
    assert_true(css:find("#8e4ec6", 1, true) ~= nil, "color CSS kw")
end)

test("B&W CSS generator honors options", function()
    local c1 = css_mod.build_css({ monospace = true, indent_guides = true, highlight = true, line_spacing = "relaxed" })
    assert_true(c1:find("monospace !important", 1, true) ~= nil, "monospace included")
    assert_true(c1:find(".cs-g", 1, true) ~= nil, "indent guide class included")
    assert_true(c1:find("text-decoration: underline", 1, true) ~= nil, "negation underline included")
    assert_true(c1:find("line-height: 1.62", 1, true) ~= nil, "relaxed spacing included")

    local c2 = css_mod.build_css({ monospace = false, indent_guides = false, highlight = false, line_spacing = "compact" })
    assert_true(not c2:find("monospace !important", 1, true), "no monospace when off")
    assert_true(not c2:find(".cs-ng", 1, true), "no emphasis classes when highlight off")
end)

test("EPUB XHTML transformer reshapes prose, preserves IDs, skips images & short labels", function()
    local src = [[<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>Ch 1</title></head>
<body>
<h1>Chapter 1</h1>
<p class="fig"><img src="img.png" alt="Diagram"/></p>
<p id="p1">Short label.</p>
<p id="p2">The captain logged <em>120 miles</em> before the squall &mdash; and ordered the crew never to drift off course (even when the harbor lights vanished behind thick fog) until dawn.</p>
</body>
</html>]]

    local out, n = epub.transform_xhtml(src, "OEBPS/Text/ch1.xhtml", { width = 56, highlight = true })
    assert_eq(n, 1, "only the prose paragraph reshaped")
    assert_true(out:find('/* codeshape */', 1, true) ~= nil, "inline style block injected")
    assert_true(out:find('<img src="img.png" alt="Diagram"/>', 1, true) ~= nil, "image paragraph preserved")
    assert_true(out:find('<p id="p1">Short label.</p>', 1, true) ~= nil, "short paragraph preserved")
    assert_true(out:find('<div class="cs-p" id="p2"', 1, true) ~= nil, "id preserved on wrapper div")
    assert_true(out:find('&#160;&#160;&#x2502;&#160;', 1, true) ~= nil, "inline Unicode indent rail present")
    assert_true(out:find('<b class="cs-ng"><u>never</u></b>', 1, true) ~= nil, "negation highlighted")
    assert_true(out:find('<i class="cs-c"', 1, true) ~= nil, "parenthetical extracted as comment")

    -- Verify output is 100% strict valid XML via python3 ElementTree
    local tmp_xml = "/tmp/codeshape-test-ch1.xhtml"
    local f = assert(io.open(tmp_xml, "wb"))
    f:write(out)
    f:close()
    local rc = os.execute("python3 -c 'import xml.etree.ElementTree as ET; ET.parse(\"" .. tmp_xml .. "\")'")
    os.remove(tmp_xml)
    assert_eq(rc, 0, "reshaped XHTML must parse as strict XML")
end)

test("Full EPUB archive round-trip creates valid EPUB with uncompressed mimetype and CSS", function()
    local tmp_dir = "/tmp/codeshape-epub-test"
    os.execute("rm -rf " .. tmp_dir .. " && mkdir -p " .. tmp_dir .. "/in/META-INF " .. tmp_dir .. "/in/OEBPS/Text")

    local function write_f(path, content)
        local f = assert(io.open(path, "wb"))
        f:write(content)
        f:close()
    end

    write_f(tmp_dir .. "/in/mimetype", "application/epub+zip")
    write_f(tmp_dir .. "/in/META-INF/container.xml",
        '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        .. '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
    write_f(tmp_dir .. "/in/OEBPS/content.opf",
        '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/" version="2.0"><metadata><dc:title>Sample Book</dc:title></metadata><manifest><item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/></spine></package>')
    write_f(tmp_dir .. "/in/OEBPS/Text/ch1.xhtml",
        '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>T</title></head><body>'
        .. '<p id="intro">The observatory records each comet because every orbit shifts slightly over time, and faint dust trails (measured across three instruments) are never missed across 120 nightly exposures.</p>'
        .. '</body></html>')

    local in_epub = tmp_dir .. "/book.epub"
    local out_epub = tmp_dir .. "/book.codeshape.epub"
    assert_eq(os.execute("cd " .. tmp_dir .. "/in && zip -q -0 -X " .. in_epub .. " mimetype && zip -q -r " .. in_epub .. " META-INF OEBPS"), 0, "zip test epub")

    -- Test backend using host python3 zipfile (mirrors KOReader Archiver.Reader/Writer contract)
    local py_backend = {
        read_all = function(path)
            local entries = {}
            local list_cmd = 'python3 -c \'import zipfile, sys; z=zipfile.ZipFile(sys.argv[1]); [print(n) for n in z.namelist() if not n.endswith("/")]\' "' .. path .. '"'
            local p = assert(io.popen(list_cmd, "r"))
            local names = {}
            for line in p:lines() do names[#names + 1] = line end
            p:close()
            for _, name in ipairs(names) do
                local read_cmd = 'python3 -c \'import zipfile, sys; z=zipfile.ZipFile(sys.argv[1]); sys.stdout.buffer.write(z.read(sys.argv[2]))\' "' .. path .. '" "' .. name .. '"'
                local rp = assert(io.popen(read_cmd, "r"))
                local data = rp:read("*a")
                rp:close()
                entries[#entries + 1] = { path = name, data = data }
            end
            return entries
        end,
        write_all = function(path, entries)
            local stage = tmp_dir .. "/stage"
            os.execute("rm -rf " .. stage .. " && mkdir -p " .. stage)
            for _, e in ipairs(entries) do
                local full = stage .. "/" .. e.path
                local dir = full:match("^(.+)/[^/]+$")
                if dir then os.execute('mkdir -p "' .. dir .. '"') end
                write_f(full, e.data)
            end
            local rc = os.execute('cd "' .. stage .. '" && zip -q -0 -X "' .. path .. '" mimetype && zip -q -r "' .. path .. '" . -x mimetype')
            return rc == 0
        end,
    }

    local stats, err = epub.transform_epub(in_epub, out_epub, { width = 56, highlight = true, indent_guides = true }, py_backend)
    assert_true(stats ~= nil, "transform_epub failed: " .. tostring(err))
    assert_eq(stats.chapters, 1, "1 chapter reshaped")
    assert_eq(stats.paragraphs, 1, "1 paragraph reshaped")

    -- Validate output EPUB via python3: mimetype first & stored, codeshape.css present, ch1 valid XML
    local verify_rc = os.execute([[python3 - "]] .. out_epub .. [[" <<'PY'
import sys, zipfile, xml.etree.ElementTree as ET
with zipfile.ZipFile(sys.argv[1]) as z:
    infos = z.infolist()
    assert infos[0].filename == "mimetype", f"first entry was {infos[0].filename}"
    assert infos[0].compress_type == zipfile.ZIP_STORED, "mimetype must be uncompressed"
    assert "codeshape.css" in z.namelist(), "codeshape.css missing"
    opf = z.read("OEBPS/content.opf").decode("utf-8")
    assert "<dc:title>CodeShape - Sample Book</dc:title>" in opf, f"OPF title not prefixed: {opf}"
    ch1 = z.read("OEBPS/Text/ch1.xhtml").decode("utf-8")
    assert "/* codeshape */" in ch1, "inline style block missing"
    assert "&#160;&#160;&#x2502;&#160;" in ch1, "Unicode indent rails missing"
    assert '<b class="cs-ng"><u>never</u></b>' in ch1, "negation highlight missing"
    ET.fromstring(ch1)
PY]])
    os.execute("rm -rf " .. tmp_dir)
    assert_eq(verify_rc, 0, "output EPUB validation failed")
end)

io.write(string.format("\nSummary: %d passed, %d failed\n", passed, failed))
if failed > 0 then
    os.exit(1)
end
