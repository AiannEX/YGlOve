-- Panel: a rectangle with an optional fill, border and rounded corners that holds other widgets.
--   Panel.new({ parent = stage, x = 10, y = 10, w = 300, h = 200, fill = Config.COLOR.PANEL_FILL, alpha = 0.92,
--               border = Config.COLOR.PANEL_BORDER, borderWidth = 1, radius = 6, clip = true, z = 5 })
local UI = require("src.ui.ui")
local Config = require("src.config")
local Widget = require("src.ui.widgets.widget")

---@class PanelOptions
---@field parent? Widget|table|nil
---@field x? number
---@field y? number
---@field w number
---@field h number
---@field fill? PaletteColor nil = transparent
---@field alpha? number Fill opacity
---@field border? PaletteColor
---@field borderWidth? number
---@field radius? number Corner radius
---@field clip? boolean Cut off children that stick out
---@field z? number
---@field id? string

---@class Panel: Widget
local Panel = Widget.subclass()

--- Creates a panel. opts: parent (widget/element), x, y, w, h (pixels), fill (palette colour or nil for
--- transparent), alpha (fill opacity), border (palette colour), borderWidth, radius (corner radius),
--- clip (cut off children that stick out), z (draw order), id.
---@param opts PanelOptions
---@return Panel
function Panel.new(opts)
    local self = setmetatable({}, Panel) --[[@as Panel]]
    local border = opts.border
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0, width = opts.w, height = opts.h,
        backgroundColor = opts.fill and UI.color(opts.fill, opts.alpha) or nil,
        border = border and { top = opts.borderWidth or 1, right = opts.borderWidth or 1,
            bottom = opts.borderWidth or 1, left = opts.borderWidth or 1 } or nil,
        borderColor = border and UI.color(border) or nil,
        cornerRadius = opts.radius,
        overflow = opts.clip and "hidden" or nil,
        z = opts.z,
    })
    return self
end

--- Standard "window" look used by the duel side panels and dialogs (fill, border, rounded corners).
--- opts: same as Panel.new; unset look options take the Config.UI.PANEL defaults.
---@param opts PanelOptions
---@return Panel
function Panel.standard(opts)
    opts.fill = opts.fill or Config.COLOR.PANEL_FILL
    opts.alpha = opts.alpha or Config.UI.PANEL.ALPHA
    opts.border = opts.border or Config.COLOR.PANEL_BORDER
    opts.radius = opts.radius or Config.UI.PANEL.RADIUS
    return Panel.new(opts)
end

--- Changes the fill colour. colour: palette entry; alpha: optional opacity.
---@param colour PaletteColor
---@param alpha? number
function Panel:setFill(colour, alpha)
    self.element.backgroundColor = UI.color(colour, alpha)
end

--- Changes the border colour. colour: palette entry.
---@param colour PaletteColor
function Panel:setBorderColor(colour)
    self.element.borderColor = UI.color(colour)
end

return Panel
