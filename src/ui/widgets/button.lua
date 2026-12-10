-- Button: a clickable rectangle with a text label. Replaces gfx.button.
--   local okButton = Button.new({ parent = panel, x = 10, y = 10, w = 160, h = 40, label = "OK", style = "DEFAULT",
--                          onClick = function(button) ... end })
--   okButton:setEnabled(false)
-- Looks come from Config.COLOR.BUTTONS[style]; the click callback runs after drawing (never mid-frame).
local UI = require("src.ui.ui")
local Config = require("src.config")
local Widget = require("src.ui.widgets.widget")
local Label = require("src.ui.widgets.label")

---@class ButtonOptions
---@field parent? Widget|table|nil
---@field x? number
---@field y? number
---@field w number
---@field h number
---@field label? string
---@field size? number Font size
---@field style? string Key of Config.COLOR.BUTTONS (default "DEFAULT")
---@field align? "center"|"left"|"right"
---@field padX? number
---@field radius? number
---@field enabled? boolean Default true
---@field onClick? fun(button: Button)
---@field z? number
---@field id? string

---@class Button: Widget
---@field label string
---@field enabled boolean
---@field style string Key of Config.COLOR.BUTTONS
---@field onClick? fun(button: Button)
---@field size number Font size
---@field hovered? boolean
---@field pressed? boolean
local Button = Widget.subclass()

--- Creates a button. opts: parent, x, y, w, h, label (text), size (font size), style (key of Config.COLOR.BUTTONS),
--- align ("center" default | "left" | "right"), padX (side padding), radius (corner radius),
--- enabled (default true), onClick(button) called on a left click, z, id.
---@param opts ButtonOptions
---@return Button
function Button.new(opts)
    local self = setmetatable({}, Button) --[[@as Button]]
    self.style = opts.style or "DEFAULT"
    self.enabled = opts.enabled ~= false
    self.hovered, self.pressed = false, false
    self.label = opts.label or ""
    self.onClick = opts.onClick
    self.size = opts.size or Config.FONT.SM
    local buttonStyle = Config.UI.BUTTON
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0, width = opts.w, height = opts.h,
        text = self.label, textSize = self.size, textAlign = Label.alignment(opts.align or "center", "middle"),
        padding = opts.padX and { top = 0, right = opts.padX, bottom = 0, left = opts.padX } or nil,
        textColor = UI.color(Config.COLOR.TEXT),
        border = { top = buttonStyle.BORDER, right = buttonStyle.BORDER, bottom = buttonStyle.BORDER, left = buttonStyle.BORDER },
        cornerRadius = opts.radius or buttonStyle.RADIUS, z = opts.z,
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
    local colors = Config.COLOR.BUTTONS[self.style] or Config.COLOR.BUTTONS.DEFAULT
    local element = self.element
    if not element then return end
    local fill, border, text = colors.FILL, colors.BORDER, colors.TEXT
    if not self.enabled then
        fill, border, text = colors.DISABLED, colors.BORDER_DISABLED, colors.TEXT_DISABLED
    elseif self.pressed then
        fill = colors.PRESSED or colors.HOVER
    elseif self.hovered then
        fill = colors.HOVER
    end
    element.backgroundColor = UI.color(fill)
    element.borderColor = UI.color(border)
    element.textColor = UI.color(text)
end

--- Enables or disables the button. enabled: boolean.
---@param enabled boolean
function Button:setEnabled(enabled)
    enabled = enabled and true or false
    if self.enabled == enabled then return end
    self.enabled = enabled
    if not enabled then self.hovered, self.pressed = false, false end
    self:refresh()
end

--- Changes the label text. label: string.
---@param label string
function Button:setLabel(label)
    self.label = label or ""
    self.element:updateText(self.label)
end

--- Switches the colour style. style: key of Config.COLOR.BUTTONS.
---@param style string
function Button:setStyle(style)
    self.style = style
    self:refresh()
end

--- Clicks the button as if the mouse had (for tests and keyboard shortcuts); ignored while disabled.
function Button:click()
    if self.enabled and self.onClick then self.onClick(self) end
end

return Button
