-- Waiting room for network duels: hosting (waiting for a player) or joining (connecting).
local Lobby = require("src.net.lobby")
local gfx = require("src.ui.gfx")
local K = require("src.engine.luaconstants")

local Scene = {}
Scene.__index = Scene

-- mode: "host" | "join"; address is ignored when hosting.
function Scene.new(switch, mode, deck, address, port)
    local self = setmetatable({ switch = switch, mode = mode, mx = 0, my = 0 }, Scene)
    if mode == "host" then
        self.lobby = Lobby.host(port, deck)
    else
        self.lobby = Lobby.join(address, port, deck)
    end
    self.port = port
    return self
end

function Scene:destroy()
    if self.session then self.session:destroy() end
    if self.lobby then self.lobby:close() end
end

function Scene:update()
    local lobby = self.lobby
    if not lobby then return end
    if self.session then
        -- joined: keep reading until the host's first state arrives, then start the duel
        self.session:update()
        if self.session.snapshot then
            local session = self.session
            self.session, self.lobby = nil, nil
            self.switch("duel", session)
        elseif self.session.disconnected then
            self.lobby.failed = self.session.disconnected
            self.session = nil
        end
        return
    end

    local session = lobby:update()
    if not session then return end
    if self.mode == "host" then
        self.lobby = nil
        self.switch("duel", session)
    else
        self.session = session
    end
end

function Scene:draw()
    local S = K.LOBBY
    local lobby = self.lobby
    local textX, textW = S.TEXT_MARGIN, gfx.W - S.TEXT_MARGIN * 2
    gfx.beginFrame()
    gfx.clear()
    love.graphics.setFont(gfx.font(S.TITLE_FONT))
    gfx.color(K.COLOR.TITLE)
    love.graphics.printf(self.mode == "host" and "Hosting" or "Joining", 0, S.TITLE_Y, gfx.W, "center")

    love.graphics.setFont(gfx.font(S.STATUS_FONT))
    if lobby and lobby.failed then
        gfx.color(K.COLOR.ERROR)
        love.graphics.printf(lobby.failed, textX, S.STATUS_Y, textW, "center")
    elseif lobby then
        gfx.color(K.COLOR.TEXT_LIGHT)
        love.graphics.printf(lobby.status or "", textX, S.STATUS_Y, textW, "center")
        if self.mode == "host" and lobby.address then
            love.graphics.setFont(gfx.font(S.ADDRESS_FONT))
            gfx.color(K.COLOR.TEXT_DIM)
            love.graphics.printf(("Your address: %s   Port: %d"):format(lobby.address, self.port), textX, S.ADDRESS_Y, textW, "center")
            if #lobby.addresses > 1 then
                love.graphics.setFont(gfx.font(S.OTHER_ADDRESSES_FONT))
                gfx.color(K.COLOR.TEXT_MUTED)
                love.graphics.printf("Other adapters (VPN, virtual machines): " .. table.concat(lobby.addresses, ", ", 2),
                    textX, S.OTHER_ADDRESSES_Y, textW, "center")
            end
        end
        local dots = string.rep(".", math.floor(love.timer.getTime() * S.DOTS_PER_SECOND) % S.DOTS_MAX)
        gfx.color(K.COLOR.TEXT_FAINT)
        love.graphics.printf(dots, 0, S.DOTS_Y, gfx.W, "center")
    end
    self.backRect = gfx.button(lobby and lobby.failed and "Back" or "Cancel", gfx.W / 2 - S.BUTTON_W / 2, S.BUTTON_Y,
        S.BUTTON_W, S.BUTTON_H, true, self.mx, self.my, S.BUTTON_FONT)
    gfx.endFrame()
end

function Scene:mousemoved(x, y)
    self.mx, self.my = gfx.toVirtual(x, y)
end

function Scene:mousepressed(px, py, button)
    if button ~= 1 then return end
    local x, y = gfx.toVirtual(px, py)
    if self.backRect and gfx.inside(self.backRect, x, y) then self.switch("menu") end
end

function Scene:keypressed(key)
    if key == "escape" then self.switch("menu") end
end

return Scene
