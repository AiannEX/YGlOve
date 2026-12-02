-- Title screen: choose how to play.
local gfx = require("src.ui.gfx")

local Scene = {}
Scene.__index = Scene

local ENTRIES = {
    { label = "Local Duel (hotseat)", target = "local" },
    { label = "Host a Game", target = "host" },
    { label = "Join a Game", target = "join" },
    { label = "Settings", target = "setting" },
    { label = "Edit Decks", target = "deckedit" },
    { label = "Quit", target = "quit" },
}

function Scene.new(switch)
    return setmetatable({ switch = switch, mx = 0, my = 0, rects = {} }, Scene)
end

function Scene:destroy() end

function Scene:draw()
    gfx.beginFrame()
    love.graphics.clear(0.04, 0.05, 0.08)
    love.graphics.setFont(gfx.font(84))
    love.graphics.setColor(1, 0.9, 0.5)
    love.graphics.printf("YGlOve", 0, 180, gfx.W, "center")
    love.graphics.setFont(gfx.font(24))
    love.graphics.setColor(0.7, 0.75, 0.9)
    love.graphics.printf("Yu-Gi-Oh! on the EDOPro core", 0, 288, gfx.W, "center")

    self.rects = {}
    for i, entry in ipairs(ENTRIES) do
        local rect = gfx.button(entry.label, gfx.W / 2 - 240, 405 + (i - 1) * 105, 480, 81, true, self.mx, self.my, 30)
        rect.entry = entry
        self.rects[i] = rect
    end
    gfx.endFrame()
end

function Scene:mousemoved(x, y)
    self.mx, self.my = gfx.toVirtual(x, y)
end

function Scene:mousepressed(px, py, button)
    if button ~= 1 then return end
    local x, y = gfx.toVirtual(px, py)
    for _, rect in ipairs(self.rects) do
        if gfx.inside(rect, x, y) then
            if rect.entry.target == "quit" then
                love.event.quit()
            elseif rect.entry.target == "deckedit" then
                self.switch("deckedit", rect.entry.target)
            elseif rect.entry.target == "setting" then
                self.switch("setting", rect.entry.target)
            else
                self.switch("deckselect", rect.entry.target)
            end
            return
        end
    end
end

function Scene:keypressed(key)
    if key == "escape" then love.event.quit() end
end

return Scene
