-- Button: a clickable rectangle with a text label. Replaces gfx.button.
--   local b = Button.new({ parent = panel, x = 10, y = 10, w = 160, h = 40, label = "OK", style = "DEFAULT",
--                          onClick = function(button) ... end })
--   b:setEnabled(false)
-- Looks come from K.COLOR.BUTTONS[style]; the click callback runs after drawing (never mid-frame).
local UI = require("src.ui.ui")
local K = require("src.engine.luaconstants")
local Widget = require("src.ui.widgets.widget")
local Label = require("src.ui.widgets.label")

local Button = Widget.subclass()

-- Creates a button. opts: parent, x, y, w, h, label (text), size (font size), style (key of K.COLOR.BUTTONS),
-- align ("center" default | "left" | "right"), padX (side padding), radius (corner radius),
-- enabled (default true), onClick(button) called on a left click, z, id.
function Button.new(opts)
    local self = setmetatable({}, Button)
    self.style = opts.style or "DEFAULT"
    self.enabled = opts.enabled ~= false
    self.hovered, self.pressed = false, false
    self.label = opts.label or ""
    self.onClick = opts.onClick
    self.size = opts.size or K.FONT.SM
    local B = K.UI.BUTTON
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0, width = opts.w, height = opts.h,
        text = self.label, textSize = self.size, textAlign = Label.alignment(opts.align or "center", "middle"),
        padding = opts.padX and { top = 0, right = opts.padX, bottom = 0, left = opts.padX } or nil,
        textColor = UI.color(K.COLOR.TEXT),
        border = { top = B.BORDER, right = B.BORDER, bottom = B.BORDER, left = B.BORDER },
        cornerRadius = opts.radius or B.RADIUS, z = opts.z,
        -- FlexLove mouse events (hover, press, click ...) are handled by Button:handleEvent. event: the FlexLove event table.
        onEvent = function(_, event) self:handleEvent(event) end,
    })
    self:refresh()
    return self
end

-- Receives FlexLove mouse events. event: { type = "hover"|"unhover"|"press"|"release"|"click", button = n }.
function Button:handleEvent(event)
    local kind = event.type
    if kind == "hover" then
        self.hovered = true
    elseif kind == "unhover" then
        self.hovered, self.pressed = false, false
    elseif kind == "press" and (event.button or 1) == 1 then
        self.pressed = true
    elseif kind == "release" then
        self.pressed = false
    elseif kind == "click" and (event.button or 1) == 1 and self.enabled and self.onClick then
        -- Deferred click: calls onClick with the button once the frame's input is done.
        UI.defer(function() if self.element and self.onClick then self.onClick(self) end end)
    end
    self:refresh()
end

-- Re-applies colours for the current state (normal / hover / pressed / disabled).
function Button:refresh()
    local c = K.COLOR.BUTTONS[self.style] or K.COLOR.BUTTONS.DEFAULT
    local e = self.element
    if not e then return end
    local fill, border, text = c.FILL, c.BORDER, c.TEXT
    if not self.enabled then
        fill, border, text = c.DISABLED, c.BORDER_DISABLED, c.TEXT_DISABLED
    elseif self.pressed then
        fill = c.PRESSED or c.HOVER
    elseif self.hovered then
        fill = c.HOVER
    end
    e.backgroundColor = UI.color(fill)
    e.borderColor = UI.color(border)
    e.textColor = UI.color(text)
end

-- Enables or disables the button. enabled: boolean.
function Button:setEnabled(enabled)
    enabled = enabled and true or false
    if self.enabled == enabled then return end
    self.enabled = enabled
    if not enabled then self.hovered, self.pressed = false, false end
    self:refresh()
end

-- Changes the label text. label: string.
function Button:setLabel(label)
    self.label = label or ""
    self.element:updateText(self.label)
end

-- Switches the colour style. style: key of K.COLOR.BUTTONS.
function Button:setStyle(style)
    self.style = style
    self:refresh()
end

-- Clicks the button as if the mouse had (for tests and keyboard shortcuts); ignored while disabled.
function Button:click()
    if self.enabled and self.onClick then self.onClick(self) end
end

return Button
