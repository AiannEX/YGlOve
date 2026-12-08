-- PopupMenu: a small list of buttons that appears next to the mouse (the card action menu in the duel).
-- Clicking anywhere outside it closes it.
--   local menu = PopupMenu.new({ x = mx, y = my, options = { { label = "Normal Summon", value = response } },
--                             onChoose = function(value, option) end, onClose = function() end })
local UI = require("src.ui.ui")
local Config = require("src.config")
local Widget = require("src.ui.widgets.widget")
local Panel = require("src.ui.widgets.panel")
local Button = require("src.ui.widgets.button")

---@class PopupMenuOption
---@field label string
---@field value any Passed to onChoose
---@field enabled? boolean

---@class PopupMenu: Widget
---@field opts table
---@field panel Panel
---@field buttons Button[]
local PopupMenu = Widget.subclass()

--- Creates a menu. opts: x, y (where the mouse was, stage pixels), options (array of { label, value, enabled }),
--- onChoose(value, option), onClose() called when it is dismissed without a choice.
---@param opts {x: number, y: number, options: PopupMenuOption[], onChoose?: fun(value: any, option: PopupMenuOption), onClose?: fun()}
---@return PopupMenu
function PopupMenu.new(opts)
    local self = setmetatable({}, PopupMenu) --[[@as PopupMenu]]
    local menuStyle = Config.PROMPT.MENU
    self.opts = opts
    local width = menuStyle.W
    local height = #opts.options * menuStyle.ROW_H + menuStyle.PAD * 2
    local x = math.min(opts.x, UI.W - width - menuStyle.SCREEN_MARGIN)
    local y = math.max(menuStyle.SCREEN_MARGIN, math.min(opts.y - height / 2, UI.H - height - menuStyle.SCREEN_MARGIN))
    -- the catcher covers the screen so that any click outside the menu dismisses it
    self:createElement({
        x = 0, y = 0, width = UI.W, height = UI.H, z = Config.UI.POPUP_Z,
        -- Backdrop events: any press outside the menu closes it. event: the FlexLove event table.
        onEvent = function(_, event)
            if event.type == "press" or event.type == "click" then
                if event.type == "press" then self:dismiss() end
            end
        end,
    })
    self.panel = Panel.standard({ parent = self.element, x = x, y = y, w = width, h = height, alpha = menuStyle.ALPHA, z = Config.UI.POPUP_Z })
    -- The menu panel itself swallows mouse events so clicks on it do not reach the backdrop.
    self.panel.element.onEvent = function() end
    self.buttons = {}
    for i, option in ipairs(opts.options) do
        self.buttons[i] = Button.new({
            parent = self.panel, x = menuStyle.PAD, y = menuStyle.PAD + (i - 1) * menuStyle.ROW_H, w = width - menuStyle.PAD * 2, h = menuStyle.ROW_H - menuStyle.ROW_GAP,
            label = option.label, size = menuStyle.FONT, enabled = option.enabled ~= false, z = Config.UI.POPUP_Z,
            -- Button click: closes the menu and reports the chosen option through opts.onChoose(value, option).
            onClick = function()
                self:destroy()
                if opts.onChoose then opts.onChoose(option.value, option) end
            end,
        })
    end
    return self
end

--- Closes the menu without choosing anything.
function PopupMenu:dismiss()
    local onClose = self.opts.onClose
    -- Deferred close: destroys the popup and then calls onClose if given.
    UI.defer(function()
        if self.element then self:destroy() end
        if onClose then onClose() end
    end)
end

--- Removes the menu from the screen.
function PopupMenu:destroy()
    if self.panel then self.panel:destroy() self.panel = nil end
    Widget.destroy(self)
end

return PopupMenu
