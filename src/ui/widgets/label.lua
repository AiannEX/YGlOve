-- Label: a piece of text. Replaces love.graphics.print/printf calls.
--   local l = Label.new({ parent = panel, x = 10, y = 10, w = 200, h = 30, text = "Hello", size = K.FONT.MD,
--                         color = K.COLOR.TEXT, align = "center", valign = "middle", wrap = false })
--   l:setText("Bye")
local UI = require("src.ui.ui")
local K = require("src.engine.luaconstants")
local Widget = require("src.ui.widgets.widget")

local Label = Widget.subclass()

local H_ALIGN = { left = "start", center = "center", right = "end" }
local V_ALIGN = { top = "start", middle = "center", center = "center", bottom = "end" }

-- Converts "left"/"middle"-style names into FlexLove's textAlign table. h, v: alignment names.
function Label.alignment(h, v)
    return { horizontal = H_ALIGN[h or "left"] or "start", vertical = V_ALIGN[v or "top"] or "start" }
end

-- Creates a label. opts: parent, x, y, w, h (pixels; h defaults to one line), text, size (font size),
-- color (palette colour), align ("left"|"center"|"right"), valign ("top"|"middle"|"bottom"),
-- wrap (word-wrap the text inside w), clip (cut off text that overflows the box), outline (palette colour: draws a
-- 1-pixel-step outline of that colour around the letters, like the deck editor headings), outlineSize, z, id.
function Label.new(opts)
    local self = setmetatable({}, Label)
    self.size = opts.size or K.FONT.MD
    if opts.outline then return Label.newOutlined(self, opts) end
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0,
        width = opts.w, height = opts.h or math.ceil(UI.lineHeight(self.size)),
        text = opts.text or "", textSize = self.size, textColor = UI.color(opts.color or K.COLOR.TEXT),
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
    self.shown, self.color = opts.text or "", opts.color or K.COLOR.TEXT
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
    local e = self.element
    if not e then return end
    local o = self.outlineSize
    love.graphics.setFont(UI.measureFont(self.size))
    love.graphics.setColor(self.outline[1], self.outline[2], self.outline[3], 1)
    for dx = -o, o, o do
        for dy = -o, o, o do
            if dx ~= 0 or dy ~= 0 then love.graphics.printf(self.shown, e.x + dx, e.y + dy, e.width, self.align) end
        end
    end
    love.graphics.setColor(self.color[1], self.color[2], self.color[3], self.color[4] or 1)
    love.graphics.printf(self.shown, e.x, e.y, e.width, self.align)
end

-- Replaces the text. text: string (numbers are converted).
function Label:setText(text)
    text = tostring(text or "")
    if self.outline then self.shown = text return end
    if self.element:getText() ~= text then self.element:updateText(text) end
end

-- Returns the current text.
function Label:getText()
    if self.outline then return self.shown end
    return self.element:getText()
end

-- Changes the font size. size: pixels (the label keeps its box).
function Label:setSize(size)
    self.size = size
    local e = self.element
    if not e or self.outline then return end
    e.textSize = size
    if e.units and e.units.textSize then e.units.textSize.value = size end
    e:updateText(e:getText())
end

-- Changes the text colour. colour: palette entry; alpha: optional opacity.
function Label:setColor(colour, alpha)
    if self.outline then self.color = { colour[1], colour[2], colour[3], alpha or colour[4] or 1 } return end
    self.element.textColor = UI.color(colour, alpha)
end

return Label
