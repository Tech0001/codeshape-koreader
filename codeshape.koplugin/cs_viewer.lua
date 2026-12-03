--[[--
Scrollable HTML popup viewer for CodeShape passages, pages, and the B&W legend.

Uses KOReader's built-in `ScrollHtmlWidget` (backed by crengine) so B&W
typographic cues (bold+underline negations, vertical indent guides, gray-italic
parentheticals, monospace numerals) render crisply at native e-ink DPI.

SPDX-License-Identifier: MIT
--]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local MovableContainer = require("ui/widget/container/movablecontainer")
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local _ = require("gettext")

local reshaper = require("cs_reshaper")
local css_mod = require("cs_css")

local Screen = Device.screen

local CodeShapeViewer = InputContainer:extend{
    title = nil,
    raw_text = nil,       -- plain text to reshape dynamically when toggles change
    prebuilt_html = nil,  -- optional raw HTML (e.g. for the legend screen)
    opts = nil,           -- { width, highlight, indent_guides, monospace, line_spacing }
    on_opts_changed = nil,
}

local WIDTH_CYCLE = { 40, 56, 76 }
local WIDTH_LABEL = {
    [40] = "Narrow",
    [56] = "Normal",
    [76] = "Wide",
}

local STYLE_CYCLE = { "bw", "color", "off" }
local STYLE_LABEL = {
    bw    = "B&W",
    color = "Color",
    off   = "Off",
}

function CodeShapeViewer:init()
    self.opts = self.opts or {
        width = 56,
        color_mode = "bw",
        indent_guides = true,
        para_gap = true,
        monospace = false,
        line_spacing = "normal",
    }

    self.width = math.floor(Screen:getWidth() * 0.92)
    self.height = math.floor(Screen:getHeight() * 0.88)

    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end

    if Device:isTouchDevice() then
        self.ges_events.TapClose = {
            GestureRange:new{
                ges = "tap",
                range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() },
            },
        }
    end

    self:rebuild()
end

function CodeShapeViewer:build_html_body()
    if self.prebuilt_html then
        return self.prebuilt_html
    end
    return reshaper.reshape_text_to_html(self.raw_text or "", self.opts)
end

function CodeShapeViewer:rebuild()
    local padding = Size.padding.large
    local border = Size.border.window
    local inner_w = self.width - 2 * border

    local title_bar = TitleBar:new{
        width = inner_w,
        align = "left",
        with_bottom_line = true,
        title = self.title or _("CodeShape"),
        close_callback = function()
            self:onClose()
        end,
        show_parent = self,
    }

    local buttons = {}
    if not self.prebuilt_html then
        local w_label = WIDTH_LABEL[self.opts.width] or tostring(self.opts.width)
        buttons = {
            {
                {
                    text = _("Width: ") .. w_label,
                    callback = function()
                        local next_w = WIDTH_CYCLE[1]
                        for i, v in ipairs(WIDTH_CYCLE) do
                            if v == self.opts.width then
                                next_w = WIDTH_CYCLE[(i % #WIDTH_CYCLE) + 1]
                                break
                            end
                        end
                        self.opts.width = next_w
                        self:notify_and_refresh()
                    end,
                },
                {
                    text = _("Style: ") .. (STYLE_LABEL[self.opts.color_mode] or "B&W"),
                    callback = function()
                        local next_s = STYLE_CYCLE[1]
                        for i, v in ipairs(STYLE_CYCLE) do
                            if v == self.opts.color_mode then
                                next_s = STYLE_CYCLE[(i % #STYLE_CYCLE) + 1]
                                break
                            end
                        end
                        self.opts.color_mode = next_s
                        self:notify_and_refresh()
                    end,
                },
                {
                    text = self.opts.monospace and _("Font: Mono") or _("Font: Book"),
                    callback = function()
                        self.opts.monospace = not self.opts.monospace
                        self:notify_and_refresh()
                    end,
                },
                {
                    text = _("Close"),
                    callback = function()
                        self:onClose()
                    end,
                },
            },
        }
    else
        buttons = {
            {
                {
                    text = _("Close"),
                    callback = function()
                        self:onClose()
                    end,
                },
            },
        }
    end

    local button_table = ButtonTable:new{
        width = inner_w - 2 * padding,
        buttons = buttons,
        zero_sep = true,
        show_parent = self,
    }

    local title_h = title_bar:getSize().h
    local btn_h = button_table:getSize().h
    local scroll_h = math.max(
        Screen:scaleBySize(120),
        self.height - 2 * border - title_h - btn_h - 3 * padding
    )

    local body_html = "<html><body>" .. self:build_html_body() .. "</body></html>"
    local css = css_mod.build_css(self.opts) .. [[
body {
    margin: 0;
    padding: 0.35em 0.5em;
    color: #000000;
    background-color: #FFFFFF;
}
]]

    self.scroll_widget = ScrollHtmlWidget:new{
        html_body = body_html,
        css = css,
        default_font_size = Screen:scaleBySize(22),
        width = inner_w - 2 * padding,
        height = scroll_h,
        dialog = self,
    }

    self.frame = FrameContainer:new{
        radius = Size.radius.window,
        bordersize = border,
        padding = 0,
        margin = 0,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            align = "center",
            title_bar,
            FrameContainer:new{
                bordersize = 0,
                padding = padding,
                self.scroll_widget,
            },
            FrameContainer:new{
                bordersize = 0,
                padding_left = padding,
                padding_right = padding,
                padding_bottom = padding,
                button_table,
            },
        },
    }

    self.movable = MovableContainer:new{
        self.frame,
    }

    self[1] = CenterContainer:new{
        dimen = Screen:getSize(),
        self.movable,
    }
end

function CodeShapeViewer:notify_and_refresh()
    if self.on_opts_changed then
        self.on_opts_changed(self.opts)
    end
    self:rebuild()
    UIManager:setDirty(self, function()
        return "ui", self.frame.dimen
    end)
end

function CodeShapeViewer:onTapClose(_, ges)
    if ges and ges.pos and self.frame and self.frame.dimen then
        if ges.pos:notIntersectWith(self.frame.dimen) then
            self:onClose()
            return true
        end
    end
    return false
end

function CodeShapeViewer:onClose()
    UIManager:close(self)
    return true
end

function CodeShapeViewer:onShow()
    UIManager:setDirty(self, function()
        return "ui", self.frame.dimen
    end)
    return true
end

function CodeShapeViewer:onCloseWidget()
    UIManager:setDirty(nil, function()
        return "ui", self.frame.dimen
    end)
end

return CodeShapeViewer
