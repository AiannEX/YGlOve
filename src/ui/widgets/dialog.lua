-- Dialog: a modal window. A dimmed full-screen backdrop (which swallows every click so nothing underneath
-- reacts) with a centred Panel on top. Dialogs stack: each new one draws above the previous ones.
--   local d = Dialog.new({ w = 660, h = 400 })
--   Label.new({ parent = d.panel, ... })           -- put widgets inside d.panel
--   d:destroy()
local UI = require("src.ui.ui")
local K = require("src.engine.luaconstants")
local Widget = require("src.ui.widgets.widget")
local Panel = require("src.ui.widgets.panel")

local Dialog = Widget.subclass()

local nextZ = 0

-- Creates a dialog. opts: w, h (size of the window), parent (stage; optional), onBackdropClick() (called when
-- the dimmed area outside the window is clicked), id.
function Dialog.new(opts)
    local self = setmetatable({}, Dialog)
    local M = K.MODAL
    nextZ = nextZ + 2
    self.z = K.UI.DIALOG_Z + nextZ
    self:createElement({
        id = opts.id, parent = opts.parent, x = 0, y = 0, width = UI.W, height = UI.H,
        backgroundColor = UI.color(K.COLOR.BLACK, M.DIM_ALPHA), z = self.z,
        -- Backdrop mouse events: a click outside the panel calls opts.onBackdropClick. event: the FlexLove event table.
        onEvent = function(_, event)
            if event.type == "click" and opts.onBackdropClick then
                local p = self.panel
                local inside = p and p.element and event.x >= p.element.x and event.x <= p.element.x + p.element.width
                    and event.y >= p.element.y and event.y <= p.element.y + p.element.height
                if not inside then UI.defer(opts.onBackdropClick) end
            end
        end,
    })
    self.w, self.h = opts.w, opts.h
    self.panel = Panel.standard({
        parent = self.element, x = (UI.W - opts.w) / 2, y = (UI.H - opts.h) / 2, w = opts.w, h = opts.h,
        alpha = M.ALPHA, z = self.z,
    })
    -- the window itself must also swallow clicks (so the backdrop handler above is not triggered by them)
    self.panel.element.onEvent = function() end
    return self
end

-- Removes the dialog and everything in it.
function Dialog:destroy()
    if self.panel then self.panel:destroy() self.panel = nil end
    Widget.destroy(self)
end

return Dialog
