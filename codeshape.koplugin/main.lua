--[[--
CodeShape for KOReader — read prose like code on black-and-white e-ink.

Features:
1. Whole-book non-destructive EPUB reshaper (Tools -> CodeShape -> Reshape this EPUB):
   - Transforms prose `<p>` paragraphs into indented clauses + B&W e-ink typographic CSS
   - Saves a cached `.codeshape.epub` copy (original book is never modified)
   - Switches cleanly between Original <-> CodeShaped EPUB at the same reading percentage
2. Quick Popup viewer (works on EPUBs, PDFs, DjVu, TXT, MD):
   - Highlight any paragraph and tap "CodeShape" in the selection menu
   - Or open Tools -> CodeShape -> CodeShape this page
3. Configurable settings:
   - Line width: Narrow (40) / Normal (56) / Wide (76)
   - Line spacing: Compact / Normal / Relaxed
   - B&W typographic emphasis (bold joiners, bold+underline negations, italic quotes, gray-italic asides)
   - Indent guides & Monospace font toggle

Inspired by codeshape.vercel.app.
SPDX-License-Identifier: MIT
--]]

local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

local reshaper = require("cs_reshaper")
local epub_mod = require("cs_epub")
local CodeShapeViewer = require("cs_viewer")

local DEFAULT_SETTINGS = {
    width = 56,
    line_spacing = "normal",
    color_mode = "auto", -- "auto" | "bw" | "color" | "off"
    indent_guides = true,
    para_gap = true,
    monospace = false,
}

local CodeShape = WidgetContainer:extend{
    name = "codeshape",
    is_doc_only = true,
}

function CodeShape:init()
    self.settings = self:load_settings()
    self.pairs_store = LuaSettings:open(DataStorage:getSettingsDir() .. "/codeshape_pairs.lua")

    self.ui.menu:registerToMainMenu(self)

    -- Add "CodeShape" button to KOReader's text selection / highlight popup
    if self.ui.highlight and self.ui.highlight.addToHighlightDialog then
        self.ui.highlight:addToHighlightDialog("90_codeshape", function(this)
            return {
                text = _("CodeShape"),
                enabled = this.selected_text ~= nil and this.selected_text.text ~= nil and #this.selected_text.text > 0,
                callback = function()
                    local text = this.selected_text and this.selected_text.text or ""
                    this:onClose()
                    if #text > 0 then
                        self:show_popup(_("CodeShape — Selection"), text)
                    end
                end,
            }
        end)
    end

    -- Register gesture-assignable actions in KOReader's Dispatcher
    Dispatcher:registerAction("codeshape_page_popup", {
        category = "none",
        event = "CodeShapePagePopup",
        title = _("CodeShape: reshape current page"),
        reader = true,
    })
    Dispatcher:registerAction("codeshape_toggle_epub", {
        category = "none",
        event = "CodeShapeToggleEpub",
        title = _("CodeShape: toggle CodeShaped EPUB"),
        reader = true,
    })
end

function CodeShape:load_settings()
    local saved = G_reader_settings:readSetting("codeshape_settings") or {}
    local mode = saved.color_mode
    if not mode then
        if saved.highlight == false then
            mode = "off"
        else
            mode = DEFAULT_SETTINGS.color_mode
        end
    end
    return {
        width = saved.width or DEFAULT_SETTINGS.width,
        line_spacing = saved.line_spacing or DEFAULT_SETTINGS.line_spacing,
        color_mode = mode,
        indent_guides = saved.indent_guides ~= nil and saved.indent_guides or DEFAULT_SETTINGS.indent_guides,
        para_gap = saved.para_gap ~= nil and saved.para_gap or DEFAULT_SETTINGS.para_gap,
        monospace = saved.monospace ~= nil and saved.monospace or DEFAULT_SETTINGS.monospace,
    }
end

function CodeShape:save_settings()
    G_reader_settings:saveSetting("codeshape_settings", {
        width = self.settings.width,
        line_spacing = self.settings.line_spacing,
        color_mode = self.settings.color_mode,
        indent_guides = self.settings.indent_guides,
        para_gap = self.settings.para_gap,
        monospace = self.settings.monospace,
    })
end

function CodeShape:resolved_opts()
    local mode = self.settings.color_mode or "auto"
    if mode == "auto" then
        local has_color = Device.hasColorScreen and Device:hasColorScreen()
        mode = has_color and "color" or "bw"
    end
    return {
        width = self.settings.width,
        line_spacing = self.settings.line_spacing,
        color_mode = mode,
        indent_guides = self.settings.indent_guides,
        para_gap = self.settings.para_gap,
        monospace = self.settings.monospace,
    }
end

function CodeShape:current_file()
    return self.ui and self.ui.document and self.ui.document.file or nil
end

function CodeShape:is_epub(path)
    if not path then return false end
    return path:lower():match("%.epub$") ~= nil
end

local SHAPED_PREFIX = "CodeShape - "

function CodeShape:is_codeshaped_file(path)
    if not path then return false end
    local _, filename = util.splitFilePathName(path)
    return (filename and filename:sub(1, #SHAPED_PREFIX) == SHAPED_PREFIX)
        or path:lower():match("%.codeshape%.epub$") ~= nil
        or self.pairs_store:readSetting("shaped_to_orig:" .. path) ~= nil
end

function CodeShape:shaped_path_for(orig_path)
    local dir, filename = util.splitFilePathName(orig_path)
    if filename:sub(1, #SHAPED_PREFIX) == SHAPED_PREFIX then
        return orig_path
    end
    return dir .. SHAPED_PREFIX .. filename
end

function CodeShape:original_path_for(shaped_path)
    local mapped = self.pairs_store:readSetting("shaped_to_orig:" .. shaped_path)
    if mapped and lfs.attributes(mapped, "mode") == "file" then
        return mapped
    end
    local dir, filename = util.splitFilePathName(shaped_path)
    if filename and filename:sub(1, #SHAPED_PREFIX) == SHAPED_PREFIX then
        local candidate = dir .. filename:sub(#SHAPED_PREFIX + 1)
        if lfs.attributes(candidate, "mode") == "file" then
            return candidate
        end
    end
    return nil
end

function CodeShape:current_percent()
    if not self.ui or not self.ui.document then return nil end
    local ok, pct = pcall(function()
        if self.ui.document.getCurrentPage and self.ui.document.getPageCount then
            local cur = self.ui.document:getCurrentPage()
            local total = self.ui.document:getPageCount()
            if cur and total and total > 0 then
                return cur / total
            end
        end
        return nil
    end)
    return ok and pct or nil
end

function CodeShape:switch_to_file_at_percent(target_path, pct)
    local after_cb
    if pct and pct > 0 and pct <= 1 then
        after_cb = function()
            UIManager:nextTick(function()
                local ReaderUI = require("apps/reader/readerui")
                if ReaderUI.instance then
                    ReaderUI.instance:handleEvent(Event:new("GotoPercent", pct * 100))
                end
            end)
        end
    end
    self.ui:switchDocument(target_path, false, after_cb)
end

function CodeShape:open_or_build_shaped(force_rebuild)
    local cur = self:current_file()
    if not cur then
        UIManager:show(InfoMessage:new{ text = _("Open an EPUB book first.") })
        return
    end

    local orig_path = cur
    if self:is_codeshaped_file(cur) then
        local mapped = self:original_path_for(cur)
        if not mapped then
            UIManager:show(InfoMessage:new{
                text = _("Original EPUB file not found beside this CodeShape copy."),
            })
            return
        end
        orig_path = mapped
    end

    if not self:is_epub(orig_path) then
        UIManager:show(InfoMessage:new{
            text = _("Whole-book reshaping supports EPUB files. For PDFs or other formats, use 'CodeShape this page' or highlight text."),
        })
        return
    end

    local out_path = self:shaped_path_for(orig_path)
    local pct = self:current_percent()

    -- Fast path: cached reshaped EPUB already exists and matches settings
    local opts = self:resolved_opts()
    local sig = string.format(
        "v5;w=%d;sp=%s;cm=%s;ig=%s;pg=%s;m=%s",
        opts.width,
        opts.line_spacing,
        opts.color_mode,
        tostring(opts.indent_guides),
        tostring(opts.para_gap),
        tostring(opts.monospace)
    )
    local cached_sig = self.pairs_store:readSetting("shaped_sig:" .. out_path)
    local exists = lfs.attributes(out_path, "mode") == "file"

    if exists and not force_rebuild and cached_sig == sig then
        if cur ~= out_path then
            self:switch_to_file_at_percent(out_path, pct)
        else
            UIManager:show(InfoMessage:new{ text = _("Already viewing up-to-date CodeShape EPUB."), timeout = 2 })
        end
        return
    end

    local notice = InfoMessage:new{
        text = _("Reshaping EPUB with CodeShape…\nYour original file will not be modified."),
    }
    UIManager:show(notice)
    UIManager:forceRePaint()

    UIManager:nextTick(function()
        local stats, err = epub_mod.transform_epub(orig_path, out_path, opts)
        UIManager:close(notice)

        if not stats then
            logger.warn("CodeShape: transform_epub failed:", err)
            UIManager:show(InfoMessage:new{
                text = _("Could not reshape EPUB: ") .. tostring(err),
            })
            return
        end

        self.pairs_store:saveSetting("orig_to_shaped:" .. orig_path, out_path)
        self.pairs_store:saveSetting("shaped_to_orig:" .. out_path, orig_path)
        self.pairs_store:saveSetting("shaped_sig:" .. out_path, sig)
        self.pairs_store:flush()

        UIManager:show(InfoMessage:new{
            text = string.format(
                _("Reshaped %d paragraphs across %d chapters. Opening…"),
                stats.paragraphs,
                stats.chapters
            ),
            timeout = 2,
        })
        self:switch_to_file_at_percent(out_path, pct)
    end)
end

function CodeShape:switch_to_original()
    local cur = self:current_file()
    if not cur then return end
    local orig = self:original_path_for(cur)
    if not orig then
        UIManager:show(InfoMessage:new{ text = _("Original EPUB file was not found beside this CodeShape copy.") })
        return
    end
    local pct = self:current_percent()
    self:switch_to_file_at_percent(orig, pct)
end

function CodeShape:extract_current_page_text()
    local doc = self.ui and self.ui.document
    if not doc then return nil end

    -- Reflowable documents (crengine: EPUB, FB2, TXT, MD, HTML)
    if doc.getTextFromPositions and self.ui.view and self.ui.view.dimen then
        local d = self.ui.view.dimen
        local ok, res = pcall(function()
            return doc:getTextFromPositions({ x = 0, y = 0 }, { x = d.w, y = d.h }, true)
        end)
        if ok and res and type(res.text) == "string" and #reshaper.trim(res.text) > 0 then
            return res.text
        end
    end

    -- Paged documents (PDF, DjVu via MuPDF)
    if doc.getPageText and self.ui.view and self.ui.view.state and self.ui.view.state.page then
        local pno = self.ui.view.state.page
        local ok, blocks = pcall(function() return doc:getPageText(pno) end)
        if ok and type(blocks) == "table" then
            local parts = {}
            for _, block in ipairs(blocks) do
                if type(block) == "table" then
                    local words = {}
                    for _, span in ipairs(block) do
                        if type(span) == "table" and span.word then
                            words[#words + 1] = span.word
                        end
                    end
                    if #words > 0 then
                        parts[#parts + 1] = table.concat(words, " ")
                    end
                end
            end
            if #parts > 0 then
                return table.concat(parts, "\n\n")
            end
        end
    end

    return nil
end

function CodeShape:show_popup(title, raw_text)
    local opts_copy = self:resolved_opts()
    local viewer = CodeShapeViewer:new{
        title = title,
        raw_text = raw_text,
        opts = opts_copy,
        on_opts_changed = function(updated)
            self.settings.width = updated.width
            self.settings.color_mode = updated.color_mode
            self.settings.monospace = updated.monospace
            self:save_settings()
        end,
    }
    UIManager:show(viewer)
end

function CodeShape:show_legend()
    local opts = self:resolved_opts()
    local is_color = (opts.color_mode == "color")
    local sample = "# Reading prose like code\n\n"
        .. "Long walls of prose slow your eyes down, because every clause gets buried inside a flat block of text "
        .. "(even when the underlying logic is simple and structured). "
        .. "On an e-ink screen running KOReader, breaking each EPUB paragraph into indented lines makes dense chapters far easier to scan, "
        .. "so you do not lose your place after 120 words.\n\n"
        .. 'When an author writes "never skip the quiet details" or qualifies a claim with "however" and "although", '
        .. "those turning points step in one level, and words like not, never, and without stand out immediately "
        .. "so you never miss the phrase that reverses a sentence's meaning."

    local legend_html
    if is_color then
        legend_html = [[
<p class="cs-h"><span class="cs-hash" style="color:#8e4ec6;">#</span> Color E-Ink Legend</p>
<div class="cs-p">
  <p class="cs-l cs-i0"><span class="cs-k" style="color:#8e4ec6;font-weight:bold;">and but because</span> — purple: joins or qualifies a clause</p>
  <p class="cs-l cs-i0"><b class="cs-ng" style="color:#d6246e;">not never without</b> — pink: flips meaning, never miss it</p>
  <p class="cs-l cs-i0"><span class="cs-ty" style="color:#0068d6;">Names</span> &amp; <b class="cs-ac" style="color:#0068d6;">ADHD</b> — blue: names &amp; acronyms</p>
  <p class="cs-l cs-i0"><span class="cs-nu" style="color:#a35200;font-weight:bold;">120 3.5%</span> — amber: numbers &amp; units</p>
  <p class="cs-l cs-i0"><span class="cs-s" style="color:#297c3b;">"quoted"</span> — green: quoted speech</p>
  <p class="cs-l cs-i1 cs-cm"><span class="cs-g">&#160;&#160;&#x2502;&#160;</span><i class="cs-c" style="color:#6f6f6f;">(parenthetical asides sit on their own indented line)</i></p>
</div>
<p class="cs-h"><span class="cs-hash" style="color:#8e4ec6;">#</span> Live Sample</p>
]]
    else
        legend_html = [[
<p class="cs-h"><span class="cs-hash">#</span> B&amp;W E-Ink Legend</p>
<div class="cs-p">
  <p class="cs-l cs-i0"><b class="cs-k">and</b> <b class="cs-k">but</b> <b class="cs-k">because</b> — bold: joins or qualifies a clause</p>
  <p class="cs-l cs-i0"><b class="cs-ng"><u>not</u></b> <b class="cs-ng"><u>never</u></b> <b class="cs-ng"><u>without</u></b> — bold + underline: flips meaning</p>
  <p class="cs-l cs-i0"><span class="cs-ty">Names</span> &amp; <b class="cs-ac">ADHD</b> — small-caps / bold acronyms</p>
  <p class="cs-l cs-i0"><b class="cs-nu">120</b> <b class="cs-nu">3.5%</b> — bold monospace numbers</p>
  <p class="cs-l cs-i0"><i class="cs-s">"quoted"</i> — italic speech</p>
  <p class="cs-l cs-i1 cs-cm"><span class="cs-g">&#160;&#160;&#x2502;&#160;</span><i class="cs-c">(parenthetical asides sit on their own indented gray-italic line)</i></p>
</div>
<p class="cs-h"><span class="cs-hash">#</span> Live Sample</p>
]]
    end
    legend_html = legend_html .. reshaper.reshape_text_to_html(sample, opts)

    UIManager:show(CodeShapeViewer:new{
        title = is_color and _("CodeShape — Color Legend") or _("CodeShape — B&W Legend"),
        prebuilt_html = legend_html,
        opts = opts,
    })
end

function CodeShape:onCodeShapePagePopup()
    local text = self:extract_current_page_text()
    if not text or #reshaper.trim(text) == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No selectable text found on this page (scanned pages are not supported)."),
        })
        return true
    end
    self:show_popup(_("CodeShape — Current Page"), text)
    return true
end

function CodeShape:onCodeShapeToggleEpub()
    local cur = self:current_file()
    if self:is_codeshaped_file(cur) then
        self:switch_to_original()
    else
        self:open_or_build_shaped(false)
    end
    return true
end

function CodeShape:addToMainMenu(menu_items)
    menu_items.codeshape = {
        text = _("CodeShape"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text_func = function()
                    if self:is_codeshaped_file(self:current_file()) then
                        return _("Switch back to original EPUB")
                    end
                    return _("Reshape this EPUB & open")
                end,
                enabled_func = function()
                    local cur = self:current_file()
                    return self:is_codeshaped_file(cur) or self:is_epub(cur)
                end,
                callback = function()
                    self:onCodeShapeToggleEpub()
                end,
            },
            {
                text = _("Rebuild CodeShape EPUB with current settings"),
                enabled_func = function()
                    local cur = self:current_file()
                    return self:is_codeshaped_file(cur) or self:is_epub(cur)
                end,
                callback = function()
                    self:open_or_build_shaped(true)
                end,
                separator = true,
            },
            {
                text = _("CodeShape this page (popup)"),
                callback = function()
                    self:onCodeShapePagePopup()
                end,
                separator = true,
            },
            {
                text = _("Line width"),
                sub_item_table = {
                    {
                        text = _("Narrow (40 chars)"),
                        checked_func = function() return self.settings.width == 40 end,
                        callback = function() self.settings.width = 40; self:save_settings() end,
                    },
                    {
                        text = _("Normal (56 chars)"),
                        checked_func = function() return self.settings.width == 56 end,
                        callback = function() self.settings.width = 56; self:save_settings() end,
                    },
                    {
                        text = _("Wide (76 chars)"),
                        checked_func = function() return self.settings.width == 76 end,
                        callback = function() self.settings.width = 76; self:save_settings() end,
                    },
                },
            },
            {
                text = _("Line spacing"),
                sub_item_table = {
                    {
                        text = _("Compact"),
                        checked_func = function() return self.settings.line_spacing == "compact" end,
                        callback = function() self.settings.line_spacing = "compact"; self:save_settings() end,
                    },
                    {
                        text = _("Normal"),
                        checked_func = function() return self.settings.line_spacing == "normal" end,
                        callback = function() self.settings.line_spacing = "normal"; self:save_settings() end,
                    },
                    {
                        text = _("Relaxed"),
                        checked_func = function() return self.settings.line_spacing == "relaxed" end,
                        callback = function() self.settings.line_spacing = "relaxed"; self:save_settings() end,
                    },
                },
            },
            {
                text = _("Highlight style"),
                sub_item_table = {
                    {
                        text = _("Auto (Color on color e-ink, B&W on monochrome)"),
                        checked_func = function() return self.settings.color_mode == "auto" end,
                        callback = function() self.settings.color_mode = "auto"; self:save_settings() end,
                    },
                    {
                        text = _("Black & White (bold / underline / italic)"),
                        checked_func = function() return self.settings.color_mode == "bw" end,
                        callback = function() self.settings.color_mode = "bw"; self:save_settings() end,
                    },
                    {
                        text = _("Color (codeshape.vercel.app palette)"),
                        checked_func = function() return self.settings.color_mode == "color" end,
                        callback = function() self.settings.color_mode = "color"; self:save_settings() end,
                    },
                    {
                        text = _("Off (indentation only)"),
                        checked_func = function() return self.settings.color_mode == "off" end,
                        callback = function() self.settings.color_mode = "off"; self:save_settings() end,
                    },
                },
            },
            {
                text = _("Vertical indent guides"),
                checked_func = function() return self.settings.indent_guides end,
                callback = function()
                    self.settings.indent_guides = not self.settings.indent_guides
                    self:save_settings()
                end,
            },
            {
                text = _("Paragraph break spacing"),
                checked_func = function() return self.settings.para_gap end,
                callback = function()
                    self.settings.para_gap = not self.settings.para_gap
                    self:save_settings()
                end,
            },
            {
                text = _("Monospace code font"),
                checked_func = function() return self.settings.monospace end,
                callback = function()
                    self.settings.monospace = not self.settings.monospace
                    self:save_settings()
                end,
                separator = true,
            },
            {
                text = _("Legend & live sample"),
                callback = function()
                    self:show_legend()
                end,
            },
        },
    }
end

return CodeShape
