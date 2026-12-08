-- TextField: a one-line text box. Replaces the hand-drawn input boxes.
--   local f = TextField.new({ parent = panel, x = 0, y = 0, w = 260, h = 40, text = "127.0.0.1",
--                             placeholder = "address", maxLength = 15, filter = "[%d%.]",
--                             onChange = function(text) end, onSubmit = function(text) end })
local UI = require("src.ui.ui")
local K = require("src.engine.luaconstants")
local Widget = require("src.ui.widgets.widget")
local Label = require("src.ui.widgets.label")

local TextField = Widget.subclass()

-- Creates a text field. opts: parent, x, y, w, h, text (initial), placeholder, size (font size),
-- maxLength (characters), filter (Lua pattern; only characters matching it can be typed, e.g. "%d"),
-- onChange(text) after every edit, onSubmit(text) when Enter is pressed, onFocus()/onBlur(), z, id,
-- look (key of K.COLOR.FIELDS, default "DEFAULT"), radius, borderWidth, align ("left" default | "center"), padX.
function TextField.new(opts)
    local self = setmetatable({}, TextField)
    local F = K.UI.FIELD
    self.filter = opts.filter
    self.look = opts.look or "DEFAULT"
    self.onChange, self.onSubmit = opts.onChange, opts.onSubmit
    local pad = opts.padX or F.PAD
    local bw = opts.borderWidth or F.BORDER
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0, width = opts.w, height = opts.h,
        editable = true, text = opts.text or "", placeholder = opts.placeholder or "",
        maxLength = opts.maxLength or F.MAX_LENGTH,
        textSize = opts.size or F.FONT, textAlign = Label.alignment(opts.align or "left", "middle"),
        padding = { top = 0, right = pad, bottom = 0, left = pad },
        border = { top = bw, right = bw, bottom = bw, left = bw },
        cornerRadius = opts.radius or F.RADIUS, z = opts.z,
        -- Typing filter: returning false rejects the typed text. _: the element; t: the characters about to be inserted.
        onTextInput = function(_, t)
            if self.filter and not t:match("^" .. self.filter .. "+$") then return false end
        end,
        -- Called after every edit. _: the element; t: the new text; forwards it to onChange after the frame.
        onTextChange = function(_, t)
            if self.onChange then
                -- Deferred change: reports the new text to onChange. t: current text.
                UI.defer(function() if self.element and self.onChange then self.onChange(t) end end)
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
    local c = K.COLOR.FIELDS[self.look] or K.COLOR.FIELDS.DEFAULT
    local e = self.element
    if not e then return end
    e.backgroundColor = UI.color(c.FILL)
    e.borderColor = UI.color(self:isFocused() and c.BORDER_FOCUS or c.BORDER)
    e.textColor = UI.color(c.TEXT)
end

-- The text currently in the box.
function TextField:getText() return self.element:getText() or "" end

-- Replaces the text (does not call onChange). text: string.
function TextField:setText(text)
    self.element:setText(text or "")
end

-- Gives the box keyboard focus.
function TextField:focus() self.element:focus(); self:refresh() end

-- Takes keyboard focus away.
function TextField:blur() self.element:blur(); self:refresh() end

-- Whether the box has keyboard focus.
function TextField:isFocused() return self.element ~= nil and self.element:isFocused() end

return TextField
