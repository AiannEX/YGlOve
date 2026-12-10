-- Dialog: a modal window. A dimmed full-screen backdrop (which swallows every click so nothing underneath
-- reacts) with a centred Panel on top. Dialogs stack: each new one draws above the previous ones.
--   local dialog = Dialog.new({ w = 660, h = 400 })
--   Label.new({ parent = dialog.panel, ... })      -- put widgets inside dialog.panel
--   d:destroy()
local UI = require("src.ui.ui")
local Config = require("src.config")
local Widget = require("src.ui.widgets.widget")
local Panel = require("src.ui.widgets.panel")

---@class Dialog: Widget
---@field panel Panel Put the dialog's widgets inside this panel
---@field w number
---@field h number
---@field z number
local Dialog = Widget.subclass()

local nextZ = 0

--- Creates a dialog. opts: w, h (size of the window), parent (stage; optional), onBackdropClick() (called when
--- the dimmed area outside the window is clicked), id.
---@param opts {w: number, h: number, parent?: Widget|table, onBackdropClick?: fun(), id?: string}
---@return Dialog
function Dialog.new(opts)
    local self = setmetatable({}, Dialog) --[[@as Dialog]]
    local MODAL = Config.MODAL
    nextZ = nextZ + 2
    self.z = Config.UI.DIALOG_Z + nextZ
    self:createElement({
        id = opts.id, parent = opts.parent, x = 0, y = 0, width = UI.W, height = UI.H,
        backgroundColor = UI.color(Config.COLOR.BLACK, MODAL.DIM_ALPHA), z = self.z,
        -- Backdrop mouse events: a click outside the panel calls opts.onBackdropClick. event: the FlexLove event table.
        onEvent = function(_, event)
            if event.type == "click" and opts.onBackdropClick then
                local panel = self.panel
                local inside = panel and panel.element and event.x >= panel.element.x and event.x <= panel.element.x + panel.element.width
                    and event.y >= panel.element.y and event.y <= panel.element.y + panel.element.height
                if not inside then UI.defer(opts.onBackdropClick) end
            end
        end,
    })
    self.w, self.h = opts.w, opts.h
    self.panel = Panel.standard({
        parent = self.element, x = (UI.W - opts.w) / 2, y = (UI.H - opts.h) / 2, w = opts.w, h = opts.h,
        alpha = MODAL.ALPHA, z = self.z,
    })
    -- the window itself must also swallow clicks (so the backdrop handler above is not triggered by them)
    self.panel.element.onEvent = function() end
    return self
end

--- Removes the dialog and everything in it.
function Dialog:destroy()
    if self.panel then self.panel:destroy() self.panel = nil end
    Widget.destroy(self)
end

return Dialog
