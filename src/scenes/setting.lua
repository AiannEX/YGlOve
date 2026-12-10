-- Settings screen (placeholder: no options yet). Esc or the Back button returns to the menu.
local UI = require("src.ui.ui")
local Config = require("src.config")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")

local Scene = {}
Scene.__index = Scene

local SETTINGS = {

}

-- Builds the screen. switch: scene switcher from main.lua.
function Scene.new(switch)
    local self = setmetatable({ switch = switch }, Scene)
    local layout, backLayout = Config.DECKSELECT, Config.DECKSELECT.BACK
    self.stage = UI.newStage("setting", Config.COLOR.BACKGROUND)
    Label.new({ parent = self.stage, x = 0, y = layout.TITLE_Y, w = UI.W, text = "Settings", size = layout.TITLE_FONT,
        color = Config.COLOR.TITLE, align = "center" })
    Label.new({ parent = self.stage, x = 0, y = layout.EMPTY_Y, w = UI.W, text = "There are no settings yet.",
        size = layout.EMPTY_FONT, color = Config.COLOR.TEXT_MUTED, align = "center" })
    self.backBtn = Button.new({ parent = self.stage, x = backLayout.X, y = backLayout.Y, w = backLayout.W, h = backLayout.H, label = "Back", size = backLayout.FONT,
        -- Back button: returns to the menu.
        onClick = function() self.switch("menu") end })
    return self
end

-- Removes the screen.
function Scene:destroy()
    if self.stage then self.stage:destroy() self.stage = nil end
end

-- Esc goes back. key: LÖVE key name.
function Scene:keypressed(key)
    if key == "escape" then
        self.switch("menu")
    end
end

function Scene:changesetting()

end

function Scene:switchscene(entry)
    self.scene(entry.scene, entry.target)
end

return Scene
