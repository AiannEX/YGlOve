-- Label: a piece of text. Replaces love.graphics.print/printf calls.
--   local label = Label.new({ parent = panel, x = 10, y = 10, w = 200, h = 30, text = "Hello", size = Config.FONT.MD,
--                         color = Config.COLOR.TEXT, align = "center", valign = "middle", wrap = false })
--   label:setText("Bye")
local UI = require("src.ui.ui")
local Config = require("src.config")
local Widget = require("src.ui.widgets.widget")

---@class LabelOptions
---@field parent? Widget|table|nil
---@field x? number
---@field y? number
---@field w? number
---@field h? number Default one line
---@field text? string
---@field size? number Font size
---@field color? PaletteColor
---@field align? "left"|"center"|"right"
---@field valign? "top"|"middle"|"bottom"
---@field wrap? boolean Word-wrap inside w
---@field clip? boolean Cut off overflowing text
---@field outline? PaletteColor Draw an outline of this colour around the letters
---@field outlineSize? number
---@field z? number
---@field id? string

---@class Label: Widget
---@field size number
---@field align? string
---@field color? PaletteColor
---@field outline? PaletteColor
---@field outlineSize? number
---@field shown? string Text of an outlined label
local Label = Widget.subclass()

local H_ALIGN = { left = "start", center = "center", right = "end" }
local V_ALIGN = { top = "start", middle = "center", center = "center", bottom = "end" }

--- Converts "left"/"middle"-style names into FlexLove's textAlign table. horizontal, vertical: alignment names.
---@param horizontal? "left"|"center"|"right"
---@param vertical? "top"|"middle"|"bottom"
---@return table
function Label.alignment(horizontal, vertical)
    return { horizontal = H_ALIGN[horizontal or "left"] or "start", vertical = V_ALIGN[vertical or "top"] or "start" }
end

--- Creates a label. opts: parent, x, y, w, h (pixels; h defaults to one line), text, size (font size),
--- color (palette colour), align ("left"|"center"|"right"), valign ("top"|"middle"|"bottom"),
--- wrap (word-wrap the text inside w), clip (cut off text that overflows the box), outline (palette colour: draws a
--- 1-pixel-step outline of that colour around the letters, like the deck editor headings), outlineSize, z, id.
---@param opts LabelOptions
---@return Label
function Label.new(opts)
    local self = setmetatable({}, Label) --[[@as Label]]
    self.size = opts.size or Config.FONT.MD
    if opts.outline then return Label.newOutlined(self, opts) end
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0,
        width = opts.w, height = opts.h or math.ceil(UI.lineHeight(self.size)),
        text = opts.text or "", textSize = self.size, textColor = UI.color(opts.color or Config.COLOR.TEXT),
        textAlign = Label.alignment(opts.align, opts.valign),
        textWrap = opts.wrap and "word" or false,
        overflow = opts.clip and "hidden" or nil,
        z = opts.z,
    })
    return self
end

-- Builds the outlined variant of a label (text painted by hand so it can be drawn nine times).
-- self: the label table being built; opts: the options given to Label.new.
function Label.newOutlined(self, opts)
    self.outline, self.outlineSize = opts.outline, opts.outlineSize or 2
    self.shown, self.color = opts.text or "", opts.color or Config.COLOR.TEXT
    self.align = opts.align or "left"
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0,
        width = opts.w, height = opts.h or math.ceil(UI.lineHeight(self.size)), z = opts.z,
        -- FlexLove paints the outlined text through this function every frame (see Label:drawOutlined).
        customDraw = function() self:drawOutlined() end,
    })
    return self
end

-- Paints outlined text (called by FlexLove for outlined labels).
function Label:drawOutlined()
    local element = self.element
    if not element then return end
    local outline = self.outlineSize
    love.graphics.setFont(UI.measureFont(self.size))
    love.graphics.setColor(self.outline[1], self.outline[2], self.outline[3], 1)
    for dx = -outline, outline, outline do
        for dy = -outline, outline, outline do
            if dx ~= 0 or dy ~= 0 then love.graphics.printf(self.shown, element.x + dx, element.y + dy, element.width, self.align) end
        end
    end
    love.graphics.setColor(self.color[1], self.color[2], self.color[3], self.color[4] or 1)
    love.graphics.printf(self.shown, element.x, element.y, element.width, self.align)
end

--- Replaces the text. text: string (numbers are converted).
---@param text string|number
function Label:setText(text)
    text = tostring(text or "")
    if self.outline then self.shown = text return end
    if self.element:getText() ~= text then self.element:updateText(text) end
end

--- Returns the current text.
---@return string
function Label:getText()
    if self.outline then return self.shown end
    return self.element:getText()
end

--- Changes the font size. size: pixels (the label keeps its box).
---@param size number
function Label:setSize(size)
    self.size = size
    local element = self.element
    if not element or self.outline then return end
    element.textSize = size
    if element.units and element.units.textSize then element.units.textSize.value = size end
    element:updateText(element:getText())
end

--- Changes the text colour. colour: palette entry; alpha: optional opacity.
---@param colour PaletteColor
---@param alpha? number
function Label:setColor(colour, alpha)
    if self.outline then self.color = { colour[1], colour[2], colour[3], alpha or colour[4] or 1 } return end
    self.element.textColor = UI.color(colour, alpha)
end

return Label
