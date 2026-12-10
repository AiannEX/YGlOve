-- Title screen: choose how to play. One Button widget per entry.
local UI = require("src.ui.ui")
local Config = require("src.config")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")

local Scene = {}
Scene.__index = Scene
-- the target describes what action we are trying to actually do; scene is the name of the .lua to load
local ENTRIES = {
    { label = "Local Duel (hotseat)", target = "local", scene = "deckselect" },
    { label = "Host a Game", target = "host", scene = "deckselect" },
    { label = "Join a Game", target = "join", scene = "deckselect" },
    { label = "Settings", target = "setting", scene = "setting" },
    { label = "Edit Decks", target = "deckedit", scene = "deckedit" },
    { label = "Quit", target = "quit", scene = nil},
}

-- Builds the title screen. switch: scene switcher from main.lua.
function Scene.new(switch)
    local self = setmetatable({ switch = switch }, Scene)
    local layout = Config.MENU
    self.stage = UI.newStage("menu", Config.COLOR.BACKGROUND)
    Label.new({ parent = self.stage, x = 0, y = layout.TITLE_Y, w = UI.W, text = "YGlOve", size = layout.TITLE_FONT,
        color = Config.COLOR.TITLE, align = "center" })
    Label.new({ parent = self.stage, x = 0, y = layout.SUBTITLE_Y, w = UI.W, text = "Yu-Gi-Oh! on the EDOPro core",
        size = layout.SUBTITLE_FONT, color = Config.COLOR.SUBTITLE, align = "center" })
    self.buttons = {}
    for i, entry in ipairs(ENTRIES) do
        self.buttons[i] = Button.new({
            parent = self.stage, x = UI.W / 2 - layout.BUTTON_W / 2, y = layout.BUTTON_Y + (i - 1) * layout.BUTTON_PITCH,
            w = layout.BUTTON_W, h = layout.BUTTON_H, label = entry.label, size = layout.BUTTON_FONT,
            -- Button click: runs this menu entry (see Scene:choose). entry: the ENTRIES item of the button.
            onClick = function() self:choose(entry) end,
        })
    end
    return self
end

-- Removes the screen.
function Scene:destroy()
    if self.stage then self.stage:destroy() self.stage = nil end
end

-- Runs a menu entry. entry: one of ENTRIES.
function Scene:choose(entry)
    if entry.target == "quit" then love.event.quit() return end
    self.switch(entry.scene, entry.target)
end

-- Esc quits. key: LÖVE key name.
function Scene:keypressed(key)
    if key == "escape" then love.event.quit() end
end

return Scene
