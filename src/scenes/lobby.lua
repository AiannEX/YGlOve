-- Waiting room for network duels: hosting (waiting for a player) or joining (connecting).
local Lobby = require("src.net.lobby")
local gfx = require("src.ui.gfx")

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
    local lobby = self.lobby
    gfx.beginFrame()
    love.graphics.clear(0.04, 0.05, 0.08)
    love.graphics.setFont(gfx.font(51))
    love.graphics.setColor(1, 0.9, 0.5)
    love.graphics.printf(self.mode == "host" and "Hosting" or "Joining", 0, 225, gfx.W, "center")

    love.graphics.setFont(gfx.font(27))
    if lobby and lobby.failed then
        love.graphics.setColor(1, 0.6, 0.5)
        love.graphics.printf(lobby.failed, 300, 390, gfx.W - 600, "center")
    elseif lobby then
        love.graphics.setColor(0.85, 0.9, 1)
        love.graphics.printf(lobby.status or "", 300, 390, gfx.W - 600, "center")
        if self.mode == "host" and lobby.address then
            love.graphics.setFont(gfx.font(22))
            love.graphics.setColor(0.7, 0.8, 0.95)
            love.graphics.printf(("Your address: %s   Port: %d"):format(lobby.address, self.port), 300, 480, gfx.W - 600, "center")
            if #lobby.addresses > 1 then
                love.graphics.setFont(gfx.font(18))
                love.graphics.setColor(0.55, 0.6, 0.75)
                love.graphics.printf("Other adapters (VPN, virtual machines): " .. table.concat(lobby.addresses, ", ", 2),
                    300, 519, gfx.W - 600, "center")
            end
        end
        local dots = string.rep(".", math.floor(love.timer.getTime() * 2) % 4)
        love.graphics.setColor(0.5, 0.55, 0.7)
        love.graphics.printf(dots, 0, 540, gfx.W, "center")
    end
    self.backRect = gfx.button(lobby and lobby.failed and "Back" or "Cancel", gfx.W / 2 - 150, 660, 300, 72, true, self.mx, self.my, 27)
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
