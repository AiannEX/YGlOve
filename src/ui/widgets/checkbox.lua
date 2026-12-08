-- Checkbox: a small box with a text label; click to toggle.
--   local checkbox = Checkbox.new({ parent = panel, x = 10, y = 10, w = 240, label = "Include text search",
--                            checked = true, onChange = function(checked) end })
local UI = require("src.ui.ui")
local Config = require("src.config")
local Widget = require("src.ui.widgets.widget")
local Label = require("src.ui.widgets.label")

---@class CheckboxOptions
---@field parent? Widget|table|nil
---@field x? number
---@field y? number
---@field w? number Box + label width
---@field h? number Clickable height
---@field label? string
---@field size? number Font size
---@field checked? boolean
---@field color? PaletteColor Label and box colour
---@field accent? PaletteColor Colour of the tick
---@field box? {w?: number, h?: number, radius?: number, border?: number, gap?: number}
---@field boxRight? boolean Put the box after the label
---@field onChange? fun(checked: boolean)
---@field z? number
---@field id? string

---@class Checkbox: Widget
---@field checked boolean
---@field onChange? fun(checked: boolean)
---@field accent PaletteColor
---@field size number
---@field filled boolean
---@field boxElement table
---@field text Label
local Checkbox = Widget.subclass()

--- Creates a checkbox. opts: parent, x, y, w (box + label width; with boxRight it is worked out from the text),
--- h (clickable height, default the box size), label, size (font size), checked, color (label and box colour),
--- accent (colour of the tick), box = { w, h, radius, border, gap } (box look, default Config.UI.CHECKBOX),
--- boxRight (put the box after the label instead of before it), onChange(checked), z, id.
---@param opts CheckboxOptions
---@return Checkbox
function Checkbox.new(opts)
    local self = setmetatable({}, Checkbox) --[[@as Checkbox]]
    local checkboxStyle = Config.UI.CHECKBOX
    local box = opts.box or {}
    local boxW, boxH = box.w or checkboxStyle.BOX, box.h or box.w or checkboxStyle.BOX
    local gap = box.gap or checkboxStyle.GAP
    self.checked = opts.checked and true or false
    self.onChange = opts.onChange
    self.accent = opts.accent or Config.COLOR.DECKEDIT.ACCENT
    self.size = opts.size or checkboxStyle.FONT
    self.filled = opts.boxRight and true or false -- boxes after their label are filled in when ticked
    local labelW = opts.boxRight and math.ceil(UI.textWidth(opts.label or "", self.size)) or ((opts.w or 200) - boxW - gap)
    local width = opts.boxRight and (labelW + gap + boxW) or (opts.w or (boxW + gap + 200))
    local height = math.max(opts.h or boxH, boxH)
    local border = box.border or checkboxStyle.BORDER
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0, width = width, height = height,
        -- A left click anywhere on the box or its label toggles the checkbox. event: the FlexLove event table.
        onEvent = function(_, event)
            if event.type == "click" and (event.button or 1) == 1 then self:toggle() end
        end,
        z = opts.z,
    })
    self.boxElement = UI.new({
        parent = self.element, positioning = "absolute", x = opts.boxRight and (labelW + gap) or 0,
        y = (height - boxH) / 2, width = boxW, height = boxH,
        border = { top = border, right = border, bottom = border, left = border },
        borderColor = UI.color(opts.color or Config.COLOR.TEXT), cornerRadius = box.radius or checkboxStyle.RADIUS,
        text = "", textSize = boxH - 4, textAlign = Label.alignment("center", "middle"),
        textColor = UI.color(self.accent),
    })
    self.text = Label.new({
        parent = self.element, x = opts.boxRight and 0 or (boxW + gap), y = 0, w = labelW, h = height,
        text = opts.label or "", size = self.size, color = opts.color or Config.COLOR.TEXT, valign = "middle",
    })
    self:refresh()
    return self
end

-- Redraws the tick for the current state.
function Checkbox:refresh()
    if self.filled then
        self.boxElement.backgroundColor = self.checked and UI.color(self.accent) or UI.color(self.accent, 0)
    else
        self.boxElement:updateText(self.checked and "x" or "")
    end
end

--- Flips the box and reports it through onChange.
function Checkbox:toggle()
    self:setChecked(not self.checked)
    if self.onChange then
        local value = self.checked
        -- Deferred change: reports the new checked state to onChange. value: boolean.
        UI.defer(function() if self.onChange then self.onChange(value) end end)
    end
end

--- Sets the state without calling onChange. checked: boolean.
---@param checked boolean
function Checkbox:setChecked(checked)
    self.checked = checked and true or false
    self:refresh()
end

--- Whether the box is ticked.
---@return boolean
function Checkbox:isChecked() return self.checked end

--- Removes the checkbox and its parts.
function Checkbox:destroy()
    if self.text then self.text:destroy() self.text = nil end
    Widget.destroy(self)
end

return Checkbox
