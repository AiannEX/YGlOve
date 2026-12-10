-- Base class of every widget. A widget is a small Lua object that owns one FlexLove element
-- (`self.element`) and exposes a friendlier interface (Button:setEnabled, TextField:getText ...).
--
--   local Foo = Widget.subclass()
--   function Foo.new(opts) local self = setmetatable({}, Foo); self:createElement({ ... }); return self end
--
-- `opts.parent` of any widget may be another widget or a raw FlexLove element.
local UI = require("src.ui.ui")

---Base class of every widget: a Lua object that owns one FlexLove element.
---@class Widget
---@field element table The FlexLove element
local Widget = {}
Widget.__index = Widget

--- Makes a new widget class that inherits everything from Widget.
--- Returns the class table; give it a `new` function that builds a setmetatable({}, Class).
---@return table class
function Widget.subclass()
    local class = {}
    class.__index = class
    return setmetatable(class, { __index = Widget })
end

--- Returns the FlexLove element of a widget, or `thing` itself when it already is an element
--- (nil stays nil). Used to accept either kind as a `parent`.
---@param thing Widget|table|nil
---@return table|nil element
function Widget.elementOf(thing)
    if thing == nil then return nil end
    if thing.element ~= nil then return thing.element end
    return thing
end

--- Creates this widget's element. props: FlexLove properties. `props.parent` may be a widget.
--- Absolute positioning is the default because widgets place themselves with x/y.
---@param props table FlexLove element properties; props.parent may be a widget
---@return table element
function Widget:createElement(props)
    props.parent = Widget.elementOf(props.parent)
    if props.positioning == nil then props.positioning = "absolute" end
    self.element = UI.new(props)
    return self.element
end

--- Removes the widget (and everything inside it) from the screen. Safe to call twice.
function Widget:destroy()
    local element = self.element
    self.element = nil
    if element then element:destroy() end
end

--- Shows or hides the widget. visible: boolean.
---@param visible boolean
function Widget:setVisible(visible)
    if self.element then self.element.display = visible and true or false end
end

--- Whether the widget is currently shown.
---@return boolean
function Widget:isVisible()
    return self.element ~= nil and self.element.display ~= false
end

--- Moves the widget (relative to its parent). x, y: pixels.
---@param x number
---@param y number
function Widget:setPosition(x, y)
    local element = self.element
    if not element then return end
    element.x, element.y = x, y
    if element.layoutChildren then element:layoutChildren() end
end

--- The widget's rectangle on the stage: x, y, width, height.
---@return number x
---@return number y
---@return number width
---@return number height
function Widget:getRect()
    local element = self.element
    return element.x, element.y, element.width, element.height
end

return Widget
