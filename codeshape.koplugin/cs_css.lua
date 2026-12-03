--[[--
Black-and-white 300-PPI e-ink CSS generator for CodeShape in KOReader (crengine).

Translates CodeShape's semantic syntax classes into crisp monochrome typography:
- Indented clauses with subtle left indent guides
- Negations (`not`, `never`, `cannot`): bold + underline so flips in meaning pop
- Clause joiners (`and`, `but`, `because`, `however`): bold
- Parenthetical asides: own indented line in gray italic (like code comments)
- Quotes: italic
- Proper names & acronyms: semibold / small-caps / crisp letter spacing
- Numbers: bold monospace numerals

SPDX-License-Identifier: MIT
--]]

local M = {}

function M.build_css(opts)
    opts = opts or {}
    local monospace = opts.monospace == true
    local indent_guides = opts.indent_guides ~= false
    local highlight = opts.highlight ~= false
    local line_spacing = opts.line_spacing or "normal" -- "compact" | "normal" | "relaxed"

    local lh = "1.42"
    local para_gap = "0.85em"
    if line_spacing == "compact" then
        lh = "1.26"
        para_gap = "0.60em"
    elseif line_spacing == "relaxed" then
        lh = "1.62"
        para_gap = "1.05em"
    end

    local parts = {}

    if monospace then
        parts[#parts + 1] = [[
body, .cs-p, .cs-l {
    font-family: "Droid Sans Mono", "DejaVu Sans Mono", "Terminess Nerd Font Mono", monospace !important;
}
]]
    end

    parts[#parts + 1] = string.format([[
.cs-p {
    margin-top: 0.25em;
    margin-bottom: %s;
    text-align: left !important;
}
.cs-l {
    margin-top: 0 !important;
    margin-bottom: 0.12em !important;
    text-indent: 0 !important;
    text-align: left !important;
    line-height: %s;
    hyphenate: none;
    -webkit-hyphens: none;
    hyphens: none;
}
.cs-i0 {
    margin-left: 0 !important;
    padding-left: 0 !important;
}
]], para_gap, lh)

    if indent_guides then
        parts[#parts + 1] = [[
.cs-i1 {
    margin-left: 1.05em !important;
    padding-left: 0.55em !important;
    border-left: 1px solid #888888;
}
.cs-i2 {
    margin-left: 2.15em !important;
    padding-left: 0.55em !important;
    border-left: 1px solid #888888;
}
.cs-i3 {
    margin-left: 3.25em !important;
    padding-left: 0.55em !important;
    border-left: 1px dotted #888888;
}
]]
    else
        parts[#parts + 1] = [[
.cs-i1 { margin-left: 1.3em !important; padding-left: 0 !important; }
.cs-i2 { margin-left: 2.6em !important; padding-left: 0 !important; }
.cs-i3 { margin-left: 3.9em !important; padding-left: 0 !important; }
]]
    end

    parts[#parts + 1] = [[
.cs-h {
    font-weight: bold;
    font-size: 1.15em;
    margin-top: 0.9em;
    margin-bottom: 0.45em;
    text-indent: 0 !important;
    text-align: left !important;
}
.cs-hash {
    color: #777777;
}
.cs-cm, .cs-c {
    color: #555555;
    font-style: italic;
}
]]

    if highlight then
        parts[#parts + 1] = [[
/* Negations (not, never, cannot, without): impossible to miss on monochrome e-ink */
.cs-ng {
    font-weight: bold;
    text-decoration: underline;
}
/* Clause joiners and discourse adverbs (and, but, because, however) */
.cs-k {
    font-weight: bold;
}
/* Quoted speech */
.cs-s {
    font-style: italic;
}
/* Numbers and units */
.cs-nu {
    font-weight: bold;
    font-family: monospace;
}
/* Acronyms (ADHD, API, PQC) */
.cs-ac {
    font-weight: bold;
    letter-spacing: 0.04em;
}
/* Proper names (mid-sentence capitalized nouns) */
.cs-ty {
    font-variant: small-caps;
    letter-spacing: 0.02em;
}
/* URLs */
.cs-u {
    text-decoration: underline;
    font-family: monospace;
}
/* Subtle punctuation */
.cs-pn {
    color: #444444;
}
]]
    end

    return table.concat(parts, "\n")
end

return M
