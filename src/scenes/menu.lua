-- Title screen: choose how to play.
local gfx = require("src.ui.gfx")
local K = require("src.engine.luaconstants")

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
    local S = K.MENU
    gfx.beginFrame()
    gfx.clear()
    love.graphics.setFont(gfx.font(S.TITLE_FONT))
    gfx.color(K.COLOR.TITLE)
    love.graphics.printf("YGlOve", 0, S.TITLE_Y, gfx.W, "center")
    love.graphics.setFont(gfx.font(S.SUBTITLE_FONT))
    gfx.color(K.COLOR.SUBTITLE)
    love.graphics.printf("Yu-Gi-Oh! on the EDOPro core", 0, S.SUBTITLE_Y, gfx.W, "center")

    self.rects = {}
    for i, entry in ipairs(ENTRIES) do
        local rect = gfx.button(entry.label, gfx.W / 2 - S.BUTTON_W / 2, S.BUTTON_Y + (i - 1) * S.BUTTON_PITCH,
            S.BUTTON_W, S.BUTTON_H, true, self.mx, self.my, S.BUTTON_FONT)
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
