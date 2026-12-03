--[[--
CodeShape for KOReader: read prose like code on e-ink.

Reshapes dense prose paragraphs into one clause per line with indented
subordinate clauses, pulled-out parenthetical asides, and black-and-white
e-ink typographic emphasis.

Inspired by codeshape.vercel.app.
SPDX-License-Identifier: MIT
--]]

local _ = require("gettext")

return {
    name = "codeshape",
    fullname = _("CodeShape"),
    description = _("Read prose like code: one clause per line, indented subordinate clauses, and B&W e-ink typographic emphasis."),
    version = "0.1.0",
}
