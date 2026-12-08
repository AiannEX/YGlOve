-- UI core: the one place that talks to FlexLove (lib/FlexLove.lua) directly.
--
-- Every screen is laid out on a fixed 1920x1080 "stage". FlexLove only ever sees stage pixels:
-- the window is scaled with a LÖVE transform in UI.draw and the mouse is converted back to
-- stage pixels every frame in UI.update. Widgets (src/ui/widgets) build FlexLove elements through UI.new.
--
--   UI.init()                      once, in love.load
--   UI.update(dt) / UI.draw()      every frame, from main.lua
--   UI.textinput / keypressed / wheelmoved   forwarded from the love callbacks
local Config = require("src.config")

---The 1920x1080 stage and FlexLove set-up.
---@class UIModule
---@field W number Stage width (1920)
---@field H number Stage height (1080)
local UI = {}

UI.W, UI.H = Config.SCREEN.W, Config.SCREEN.H

local flex, Context, Input, Color
local scale, offsetX, offsetY = 1, 0, 0
local measuring = {}
local mouseDown = { false, false, false }
local pressSerial = 0 -- counts mouse-button presses; see UI.guard
local applyScale

----------------------------------------------------------------------------------------------
-- Start-up
----------------------------------------------------------------------------------------------

-- FlexLove requires its own files as "lib.modules.<Name>", but they sit flat in lib/. This adds a
-- package searcher that maps "lib.modules.a.b" to "lib/a/b.lua" (works inside a fused game too).
-- LuaJIT (what LÖVE runs) calls the searcher list `package.loaders`; Lua 5.2+ calls it `package.searchers`.
local function installSearcher()
    ---@diagnostic disable-next-line: deprecated
    local searchers = package.searchers or package.loaders
    -- Package searcher: maps `lib.modules.X` requires onto FlexLove's module path. name: module name being required.
    table.insert(searchers, 2, function(name)
        local rest = name:match("^lib%.modules%.(.+)$")
        if not rest then return nil end
        local path = "lib/" .. rest:gsub("%.", "/") .. ".lua"
        if not love.filesystem.getInfo(path, "file") then
            return "\n\tno file '" .. path .. "' (FlexLove module)"
        end
        local chunk, err = love.filesystem.load(path)
        if not chunk then error(err) end
        return chunk, name
    end)
end

-- Loads and configures FlexLove. Safe to call twice; the second call does nothing.
function UI.init()
    if flex then return end
    installSearcher()
    flex = require("lib.FlexLove")
    Context = require("lib.modules.Context")
    Input = flex.Input
    Color = flex.Color
    flex.init({
        immediateMode = false,
        performanceMonitoring = false,
        keyboardNavigation = false,
        reportingLogLevel = Config.UI.FLEX_LOG_LEVEL,
    })
    -- FlexLove lays out against this viewport instead of the real window (see the file comment)
    Context._cachedViewport = { width = UI.W, height = UI.H }
    Input.useVirtual(true)
    -- Count every press (real or simulated) so elements can tell whether a click belongs to them (see UI.guard)
    local setButton = Input.setButton
    -- Replacement for Input.setButton that counts presses before passing the call on. button: 1-3, down: boolean.
    Input.setButton = function(button, down)
        if down then pressSerial = pressSerial + 1 end
        return setButton(button, down)
    end
    applyScale()
end

-- Number of mouse presses seen so far. Compare two readings to learn whether a press happened in between.
function UI.pressSerial() return pressSerial end

-- Wraps a FlexLove onEvent handler so it ignores "press" and "click" events that belong to a mouse press made
-- BEFORE the element existed. Without this, the click that opens a dialog (the mouse is still down, now over the
-- dialog's new button) is also delivered to that button. fn: the handler(element, event); returns the wrapped handler.
function UI.guard(fn)
    local born = pressSerial
    -- Guarded handler: drops press/click events until a new press has happened since the element was created.
    return function(element, event)
        local kind = event and event.type
        if (kind == "press" or kind == "click") and pressSerial == born then return end
        return fn(element, event)
    end
end

-- The FlexLove module (for code that needs something UI.new does not wrap).
function UI.flex() return flex end

----------------------------------------------------------------------------------------------
-- Building blocks
----------------------------------------------------------------------------------------------

--- Turns a palette entry { r, g, b [, a] } into a FlexLove Color; `alpha` overrides the entry's own.
---@param color PaletteColor
---@param alpha? number
---@return table flexColor
function UI.color(color, alpha)
    color = color or Config.COLOR.TEXT
    return Color.new(color[1], color[2], color[3], alpha or color[4] or 1)
end

-- True when the optional UI font file exists (Config.FONT.PATH).
function UI.fontExists()
    return Config.FONT.PATH ~= nil and love.filesystem.getInfo(Config.FONT.PATH, "file") ~= nil
end

--- Creates a FlexLove element from a property table. props: any FlexLove element property; the UI
--- font is added automatically when the project ships one. Returns the element.
---@param props table FlexLove element properties
---@return table element
function UI.new(props)
    if props.fontFamily == nil and UI.fontExists() then props.fontFamily = Config.FONT.PATH end
    -- Widgets draw their own pressed look, so FlexLove's grey "pressed" overlay is switched off
    if props.disableHighlight == nil then props.disableHighlight = true end
    if props.onEvent then props.onEvent = UI.guard(props.onEvent) end
    return flex.new(props)
end

--- Creates a stage-sized element that every element of one screen hangs from. id: unique name;
--- fill: optional palette colour for the background. Destroy the returned element to remove the screen.
---@param id string
---@param fill? PaletteColor
---@return table element
function UI.newStage(id, fill)
    return UI.new({
        id = id, positioning = "absolute", x = 0, y = 0, width = UI.W, height = UI.H,
        backgroundColor = fill and UI.color(fill) or nil,
    })
end

--- Runs fn after the current draw pass (FlexLove callbacks must not change the element tree mid-frame).
--- A failing callback prints its traceback to the console (it would otherwise be a quiet FlexLove warning).
---@param fn fun()
function UI.defer(fn)
    if not fn then return end
    -- Deferred callback: runs fn under xpcall and prints any error with a traceback.
    flex.deferCallback(function()
        local ok, err = xpcall(fn, debug.traceback)
        if not ok then print("UI callback error: " .. tostring(err)) end
    end)
end

--- Size in pixels of a text at a font size: UI.textWidth(text, size).
---@param text string
---@param size number
---@return number
function UI.textWidth(text, size)
    return UI.measureFont(size):getWidth(text)
end

-- A font used only for measuring text (cached per size).
function UI.measureFont(size)
    local font = measuring[size]
    if not font then
        font = UI.fontExists() and love.graphics.newFont(Config.FONT.PATH, size) or love.graphics.newFont(size)
        measuring[size] = font
    end
    return font
end

--- Height of one line of text at a font size.
---@param size number
---@return number
function UI.lineHeight(size) return UI.measureFont(size):getHeight() end

--- Height of `text` wrapped to `width` pixels at a font size.
---@param text string
---@param size number
---@param width number
---@return number
function UI.wrappedHeight(text, size, width)
    local font = UI.measureFont(size)
    local _, lines = font:getWrap(text, width)
    return #lines * font:getHeight()
end

----------------------------------------------------------------------------------------------
-- Window <-> stage conversion
----------------------------------------------------------------------------------------------

-- Recomputes the stage scale and offset from the window size (letterboxed, centred).
function applyScale()
    local width, height = love.graphics.getDimensions()
    scale = math.min(width / UI.W, height / UI.H)
    offsetX, offsetY = (width - UI.W * scale) / 2, (height - UI.H * scale) / 2
end

--- Converts window pixels (love mouse events) to stage pixels.
---@param x number
---@param y number
---@return number x
---@return number y
function UI.toVirtual(x, y)
    return (x - offsetX) / scale, (y - offsetY) / scale
end

--- Converts stage pixels to window pixels (used by tools that simulate the mouse).
---@param x number
---@param y number
---@return number x
---@return number y
function UI.toWindow(x, y)
    return x * scale + offsetX, y * scale + offsetY
end

--- Mouse position in stage pixels.
---@return number x
---@return number y
function UI.mouse()
    return UI.toVirtual(love.mouse.getPosition())
end

----------------------------------------------------------------------------------------------
-- Frame loop
----------------------------------------------------------------------------------------------

-- Per-frame update: feeds the stage-space mouse to FlexLove and lets it process events.
-- dt: seconds since the last frame.
function UI.update(dt)
    if not flex then return end
    applyScale()
    local mx, my = UI.mouse()
    Input.setPosition(mx, my)
    for button = 1, 3 do
        local down = love.mouse.isDown(button)
        if down ~= mouseDown[button] then
            mouseDown[button] = down
            Input.setButton(button, down)
        end
    end
    flex.update(dt)
end

-- Starts drawing in stage space. Scissor calls made inside are converted from stage to window
-- pixels so FlexLove (and gfx.pushClip) can clip using stage coordinates.
local realSetScissor, realGetScissor
-- Starts drawing in stage space: scales and centres the 1920x1080 stage inside the window and makes scissor calls
-- use stage pixels. No parameters.
function UI.beginStage()
    applyScale()
    love.graphics.push()
    love.graphics.translate(offsetX, offsetY)
    love.graphics.scale(scale)
    if not realSetScissor then
        realSetScissor, realGetScissor = love.graphics.setScissor, love.graphics.getScissor
        -- stage pixels in, window pixels out; nil clears back to the letterbox
        ---@diagnostic disable-next-line: duplicate-set-field
        love.graphics.setScissor = function(x, y, width, height)
            if x == nil then
                realSetScissor(math.floor(offsetX), math.floor(offsetY), math.ceil(UI.W * scale), math.ceil(UI.H * scale))
            else
                realSetScissor(math.floor(x * scale + offsetX), math.floor(y * scale + offsetY),
                    math.ceil(width * scale), math.ceil(height * scale))
            end
        end
        -- Replacement for love.graphics.getScissor that reports the clip in stage pixels. Returns x, y, width, h or nil when no clip is set.
        ---@diagnostic disable-next-line: duplicate-set-field
        love.graphics.getScissor = function()
            local x, y, width, height = realGetScissor()
            if not x then return nil end
            return (x - offsetX) / scale, (y - offsetY) / scale, width / scale, height / scale
        end
    end
    love.graphics.setScissor()
end

-- Ends the stage started by UI.beginStage.
function UI.endStage()
    realSetScissor()
    love.graphics.pop()
end

-- Draws every element. beforeUI: optional function (drawn in stage space under the elements), used by the
-- duel scene for the board; afterUI: optional function drawn over everything (drag ghosts of the deck editor).
-- Deferred callbacks run last, after nothing is drawing any more.
function UI.draw(beforeUI, afterUI)
    if not flex then return end
    UI.beginStage()
    if beforeUI then beforeUI() end
    flex.draw()
    if afterUI then afterUI() end
    UI.endStage()
    flex.executeDeferredCallbacks()
end

-- Forwards typed characters to the focused text field.
function UI.textinput(text) if flex then flex.textinput(text) end end

-- Forwards key presses (editing keys for the focused text field).
function UI.keypressed(key, scancode, isrepeat) if flex then flex.keypressed(key, scancode, isrepeat) end end

-- Forwards the mouse wheel to the scrollable element under the cursor.
function UI.wheelmoved(dx, dy) if flex then flex.wheelmoved(dx, dy) end end

--- True while a text field has keyboard focus (so single-letter shortcuts must be ignored).
---@return boolean
function UI.isTyping()
    local focused = flex and flex.getFocusedElement()
    return focused ~= nil and (focused.editable or focused._textEditor ~= nil)
end

-- Removes keyboard focus from whatever has it.
function UI.clearFocus() if flex then flex.clearFocus() end end

return UI
