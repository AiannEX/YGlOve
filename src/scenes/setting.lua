-- Settings screen (placeholder: no options yet). Esc or the Back button returns to the menu.
local UI = require("src.ui.ui")
local K = require("src.engine.luaconstants")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")

local Scene = {}
Scene.__index = Scene

-- Builds the screen. switch: scene switcher from main.lua.
function Scene.new(switch)
    local self = setmetatable({ switch = switch }, Scene)
    local S, B = K.DECKSELECT, K.DECKSELECT.BACK
    self.stage = UI.newStage("setting", K.COLOR.BACKGROUND)
    Label.new({ parent = self.stage, x = 0, y = S.TITLE_Y, w = UI.W, text = "Settings", size = S.TITLE_FONT,
        color = K.COLOR.TITLE, align = "center" })
    Label.new({ parent = self.stage, x = 0, y = S.EMPTY_Y, w = UI.W, text = "There are no settings yet.",
        size = S.EMPTY_FONT, color = K.COLOR.TEXT_MUTED, align = "center" })
    Button.new({ parent = self.stage, x = B.X, y = B.Y, w = B.W, h = B.H, label = "Back", size = B.FONT,
        -- Back button: returns to the menu.
        onClick = function() switch("menu") end })
    return self
end

-- Removes the screen.
function Scene:destroy()
    if self.stage then self.stage:destroy() self.stage = nil end
end

-- Esc goes back. key: LÖVE key name.
function Scene:keypressed(key)
    if key == "escape" then self.switch("menu") end
end

return Scene
