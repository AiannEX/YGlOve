-- Waiting room for network duels: hosting (waiting for a player) or joining (connecting).
local Lobby = require("src.net.lobby")
local UI = require("src.ui.ui")
local Config = require("src.config")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")

local Scene = {}
Scene.__index = Scene

-- Builds the screen and starts hosting/joining. switch: scene switcher; mode: "host" | "join"; deck: the player's
-- deck; address: host address to join (ignored when hosting); port: TCP port.
function Scene.new(switch, mode, deck, address, port)
    local self = setmetatable({ switch = switch, mode = mode }, Scene)
    if mode == "host" then
        self.lobby = Lobby.host(port, deck)
    else
        self.lobby = Lobby.join(address, port, deck)
    end
    self.port = port

    local layout = Config.LOBBY
    local textX, textW = layout.TEXT_MARGIN, UI.W - layout.TEXT_MARGIN * 2
    self.stage = UI.newStage("lobby", Config.COLOR.BACKGROUND)
    Label.new({ parent = self.stage, x = 0, y = layout.TITLE_Y, w = UI.W, text = mode == "host" and "Hosting" or "Joining",
        size = layout.TITLE_FONT, color = Config.COLOR.TITLE, align = "center" })
    self.status = Label.new({ parent = self.stage, x = textX, y = layout.STATUS_Y, w = textW, size = layout.STATUS_FONT,
        color = Config.COLOR.TEXT_LIGHT, align = "center", wrap = true, h = 80 })
    self.address = Label.new({ parent = self.stage, x = textX, y = layout.ADDRESS_Y, w = textW, size = layout.ADDRESS_FONT,
        color = Config.COLOR.TEXT_DIM, align = "center" })
    self.others = Label.new({ parent = self.stage, x = textX, y = layout.OTHER_ADDRESSES_Y, w = textW,
        size = layout.OTHER_ADDRESSES_FONT, color = Config.COLOR.TEXT_MUTED, align = "center" })
    self.dots = Label.new({ parent = self.stage, x = 0, y = layout.DOTS_Y, w = UI.W, size = Config.FONT.MD,
        color = Config.COLOR.TEXT_FAINT, align = "center" })
    self.back = Button.new({ parent = self.stage, x = UI.W / 2 - layout.BUTTON_W / 2, y = layout.BUTTON_Y, w = layout.BUTTON_W,
        -- Cancel click: closes the lobby and returns to the main menu.
        h = layout.BUTTON_H, label = "Cancel", size = layout.BUTTON_FONT, onClick = function() switch("menu") end })
    return self
end

-- Closes the connection and removes the screen.
function Scene:destroy()
    if self.session then self.session:destroy() end
    if self.lobby then self.lobby:close() end
    if self.stage then self.stage:destroy() self.stage = nil end
end

-- Per-frame: polls the lobby / session and starts the duel when both players are connected.
-- dt: seconds since the last frame.
function Scene:update(dt)
    self:refreshLabels()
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

-- Copies the lobby state (status text, addresses, animated dots) into the labels.
function Scene:refreshLabels()
    local layout, lobby = Config.LOBBY, self.lobby
    if lobby and lobby.failed then
        self.status:setColor(Config.COLOR.ERROR)
        self.status:setText(lobby.failed)
    elseif lobby then
        self.status:setColor(Config.COLOR.TEXT_LIGHT)
        self.status:setText(lobby.status or "")
    end
    if lobby and not lobby.failed and self.mode == "host" and lobby.address then
        self.address:setText(("Your address: %s   Port: %d"):format(lobby.address, self.port))
        self.others:setText(#lobby.addresses > 1
            and ("Other adapters (VPN, virtual machines): " .. table.concat(lobby.addresses, ", ", 2)) or "")
    else
        self.address:setText("")
        self.others:setText("")
    end
    self.dots:setText((lobby and not lobby.failed)
        and string.rep(".", math.floor(love.timer.getTime() * layout.DOTS_PER_SECOND) % layout.DOTS_MAX) or "")
    self.back:setLabel(lobby and lobby.failed and "Back" or "Cancel")
end

-- Esc cancels. key: LÖVE key name.
function Scene:keypressed(key)
    if key == "escape" then self.switch("menu") end
end

return Scene
