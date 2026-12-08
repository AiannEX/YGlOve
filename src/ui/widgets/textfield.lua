-- TextField: a one-line text box. Replaces the hand-drawn input boxes.
--   local addressField = TextField.new({ parent = panel, x = 0, y = 0, w = 260, h = 40, text = "127.0.0.1",
--                             placeholder = "address", maxLength = 15, filter = "[%d%.]",
--                             onChange = function(text) end, onSubmit = function(text) end })
local UI = require("src.ui.ui")
local Config = require("src.config")
local Widget = require("src.ui.widgets.widget")
local Label = require("src.ui.widgets.label")

---@class TextFieldOptions
---@field parent? Widget|table|nil
---@field x? number
---@field y? number
---@field w number
---@field h number
---@field text? string Initial text
---@field placeholder? string
---@field size? number Font size
---@field maxLength? integer
---@field filter? string Lua pattern; only matching characters can be typed (e.g. "%d")
---@field onChange? fun(text: string)
---@field onSubmit? fun(text: string) Enter was pressed
---@field onFocus? fun()
---@field onBlur? fun()
---@field look? string Key of Config.COLOR.FIELDS
---@field radius? number
---@field borderWidth? number
---@field align? "left"|"center"
---@field padX? number
---@field z? number
---@field id? string

---@class TextField: Widget
---@field filter? string
---@field look string
---@field onChange? fun(text: string)
---@field onSubmit? fun(text: string)
local TextField = Widget.subclass()

--- Creates a text field. opts: parent, x, y, w, h, text (initial), placeholder, size (font size),
--- maxLength (characters), filter (Lua pattern; only characters matching it can be typed, e.g. "%d"),
--- onChange(text) after every edit, onSubmit(text) when Enter is pressed, onFocus()/onBlur(), z, id,
--- look (key of Config.COLOR.FIELDS, default "DEFAULT"), radius, borderWidth, align ("left" default | "center"), padX.
---@param opts TextFieldOptions
---@return TextField
function TextField.new(opts)
    local self = setmetatable({}, TextField) --[[@as TextField]]
    local fieldStyle = Config.UI.FIELD
    self.filter = opts.filter
    self.look = opts.look or "DEFAULT"
    self.onChange, self.onSubmit = opts.onChange, opts.onSubmit
    local pad = opts.padX or fieldStyle.PAD
    local borderWidth = opts.borderWidth or fieldStyle.BORDER
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0, width = opts.w, height = opts.h,
        editable = true, text = opts.text or "", placeholder = opts.placeholder or "",
        maxLength = opts.maxLength or fieldStyle.MAX_LENGTH,
        textSize = opts.size or fieldStyle.FONT, textAlign = Label.alignment(opts.align or "left", "middle"),
        padding = { top = 0, right = pad, bottom = 0, left = pad },
        border = { top = borderWidth, right = borderWidth, bottom = borderWidth, left = borderWidth },
        cornerRadius = opts.radius or fieldStyle.RADIUS, z = opts.z,
        -- Typing filter: returning false rejects the typed text. _: the element; typed: the characters about to be inserted.
        onTextInput = function(_, typed)
            if self.filter and not typed:match("^" .. self.filter .. "+$") then return false end
        end,
        -- Called after every edit. _: the element; typed: the new text; forwards it to onChange after the frame.
        onTextChange = function(_, typed)
            if self.onChange then
                -- Deferred change: reports the new text to onChange. typed: current text.
                UI.defer(function() if self.element and self.onChange then self.onChange(typed) end end)
            end
        end,
        -- Enter pressed: forwards the current text to onSubmit after the frame.
        onEnter = function()
            if self.onSubmit then
                -- Deferred submit: reports the final text to onSubmit (Enter pressed).
                UI.defer(function() if self.element and self.onSubmit then self.onSubmit(self:getText()) end end)
            end
        end,
        -- The field got keyboard focus: updates its look and calls opts.onFocus.
        onFocus = function() self:refresh(); if opts.onFocus then opts.onFocus() end end,
        -- The field lost keyboard focus: updates its look and calls opts.onBlur.
        onBlur = function() self:refresh(); if opts.onBlur then opts.onBlur() end end,
    })
    self:refresh()
    return self
end

-- Re-applies the focus / idle look.
function TextField:refresh()
    local colors = Config.COLOR.FIELDS[self.look] or Config.COLOR.FIELDS.DEFAULT
    local element = self.element
    if not element then return end
    element.backgroundColor = UI.color(colors.FILL)
    element.borderColor = UI.color(self:isFocused() and colors.BORDER_FOCUS or colors.BORDER)
    element.textColor = UI.color(colors.TEXT)
end

--- The text currently in the box.
---@return string
function TextField:getText() return self.element:getText() or "" end

--- Replaces the text (does not call onChange). text: string.
---@param text string
function TextField:setText(text)
    self.element:setText(text or "")
end

--- Gives the box keyboard focus.
function TextField:focus() self.element:focus(); self:refresh() end

--- Takes keyboard focus away.
function TextField:blur() self.element:blur(); self:refresh() end

--- Whether the box has keyboard focus.
---@return boolean
function TextField:isFocused() return self.element ~= nil and self.element:isFocused() end

return TextField
