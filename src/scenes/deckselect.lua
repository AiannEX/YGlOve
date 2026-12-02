-- Deck selection. Modes:
--   "local"  pick a deck for each player and start a hotseat duel
--   "host"   pick your deck and a port, then wait for an opponent
--   "join"   pick your deck, the host's address and port, then connect
local db = require("src.engine.db")
local ydk = require("src.engine.ydk")
local gfx = require("src.ui.gfx")
local Session = require("src.game.session")

local Scene = {}
Scene.__index = Scene

local ROW_H = 60
local CONFIG_FILE = "network.cfg"

local function loadDecks()
    local decks = {}
    for _, path in ipairs(ydk.list()) do
        local deck = ydk.load(path)
        if deck then
            local missing = 0
            for _, section in ipairs({ deck.main, deck.extra }) do
                for _, code in ipairs(section) do
                    if not db.getCard(code) then missing = missing + 1 end
                end
            end
            deck.path = path
            deck.name = path:match("([^/]+)%.ydk$") or path
            deck.missing = missing
            decks[#decks + 1] = deck
        end
    end
    return decks
end

-- Remembers the last address and port between runs.
local function loadConfig()
    local config = { address = "127.0.0.1", port = "7911" }
    local contents = love.filesystem.read(CONFIG_FILE)
    if contents then
        config.address = contents:match("address=([^\r\n]+)") or config.address
        config.port = contents:match("port=(%d+)") or config.port
    end
    return config
end

local function saveConfig(address, port)
    love.filesystem.write(CONFIG_FILE, ("address=%s\nport=%s\n"):format(address, port))
end

local function validationError(deck)
    if #deck.main == 0 then return "Main deck is empty" end
    return nil
end

function Scene.new(switch, mode)
    local self = setmetatable({ switch = switch, mode = mode or "local", mx = 0, my = 0 }, Scene)
    self.decks = loadDecks()
    self.networked = self.mode ~= "local"
    self.selected = { 1, math.min(2, math.max(1, #self.decks)) }
    self.rows = {}

    local config = loadConfig()
    self.fields = {}
    if self.mode == "join" then self.fields[#self.fields + 1] = { id = "address", label = "Host address", value = config.address, filter = "[%w%.%-:]" } end
    if self.networked then
        local hostDefault, joinDefault = "9955", "7911"
        local defaultPort = self.mode == "host" and "9955" or "7911"
        local savedPort = config.port

        -- Don't prefill the field if the saved port is the default.
        if savedPort == defaultPort or savedPort == hostDefault or savedPort == joinDefault then
            savedPort = ""
        end

        self.fields[#self.fields + 1] = {
            id = "port",
            label = "Port",
            value = savedPort,
            filter = "%d",
            max = 5
        }
    end
    self.focus = self.fields[1]
    return self
end

function Scene:destroy() end

function Scene:fieldValue(id)
    for _, f in ipairs(self.fields) do
        if f.id == id then return f.value end
    end
end

function Scene:problem()
    local a = self.decks[self.selected[1]]
    local b = self.decks[self.selected[2]]
    if not a or (not self.networked and not b) then return "Select a deck" .. (self.networked and "" or " for both players") end
    local err = validationError(a) or (not self.networked and validationError(b))
    if err then return err end
    if self.networked then
        local port = tonumber(self:fieldValue("port"))
        --if not port or port < 1 or port > 65535 then return "Enter a port between 1 and 65535" end
        if self.mode == "join" and (self:fieldValue("address") or "") == "" then return "Enter the host's address" end
    end
    return nil
end

local TITLES = { ["local"] = "Local duel (hotseat)", host = "Host a game", join = "Join a game" }
local ACTIONS = { ["local"] = "Start Duel", host = "Host", join = "Connect" }

function Scene:drawDeckList(player, x, title)
    gfx.panel(x, 195, 660, 690, 0.9)
    love.graphics.setFont(gfx.font(30))
    love.graphics.setColor(1, 0.9, 0.6)
    love.graphics.print(title, x + 24, 210)
    for i, deck in ipairs(self.decks) do
        local rect = { x = x + 18, y = 264 + (i - 1) * ROW_H, w = 624, h = ROW_H - 6, player = player, index = i }
        if rect.y + rect.h > 870 then break end
        local chosen = self.selected[player] == i
        local hovered = gfx.inside(rect, self.mx, self.my)
        love.graphics.setColor(chosen and 0.22 or (hovered and 0.17 or 0.12), chosen and 0.38 or 0.19, chosen and 0.62 or 0.28)
        love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 8, 8)
        love.graphics.setFont(gfx.font(22))
        love.graphics.setColor(1, 1, 1)
        love.graphics.print(deck.name, rect.x + 15, rect.y + 12)
        love.graphics.setFont(gfx.font(18))
        love.graphics.setColor(0.7, 0.8, 0.95)
        love.graphics.printf(("%d main / %d extra"):format(#deck.main, #deck.extra), rect.x, rect.y + 15, rect.w - 15, "right")
        if deck.missing > 0 then
            love.graphics.setColor(1, 0.55, 0.4)
            love.graphics.print(("%d not in database"):format(deck.missing), rect.x + 260, rect.y + 15)
        end
        self.rows[#self.rows + 1] = rect
    end
end

function Scene:drawFields(x)
    gfx.panel(x, 195, 660, 360, 0.9)
    love.graphics.setFont(gfx.font(30))
    love.graphics.setColor(1, 0.9, 0.6)
    love.graphics.print("Connection", x + 24, 210)
    for i, f in ipairs(self.fields) do
        local rect = { x = x + 24, y = 300 + (i - 1) * 96, w = 612, h = 51, field = f }
        love.graphics.setFont(gfx.font(20))
        love.graphics.setColor(0.75, 0.8, 0.95)
        love.graphics.print(f.label, rect.x, rect.y - 30)
        love.graphics.setColor(0.10, 0.11, 0.16)
        love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 6, 6)
        love.graphics.setColor(self.focus == f and 0.5 or 0.3, self.focus == f and 0.65 or 0.35, self.focus == f and 1 or 0.5)
        love.graphics.rectangle("line", rect.x, rect.y, rect.w, rect.h, 6, 6)
        love.graphics.setFont(gfx.font(24))
        love.graphics.setColor(1, 1, 1)
        local caret = (self.focus == f and love.timer.getTime() % 1 < 0.5) and "|" or ""
        love.graphics.print(f.value .. caret, rect.x + 12, rect.y + 10)
        self.fieldRects[#self.fieldRects + 1] = rect
    end
    love.graphics.setFont(gfx.font(18))
    love.graphics.setColor(0.6, 0.65, 0.8)
    local note = self.mode == "host"
        and "The other player connects to your IP address and this port.\nOn Windows, allow LOVE through the firewall when asked."
        or "Ask the host for their IP address and port."
    local noteY = 300 + (#self.fields * 96) + 12
    love.graphics.printf(note, x + 24, noteY, 612, "left")
end

function Scene:draw()
    gfx.beginFrame()
    love.graphics.clear(0.04, 0.05, 0.08)

    love.graphics.setFont(gfx.font(51))
    love.graphics.setColor(1, 0.9, 0.5)
    love.graphics.printf(TITLES[self.mode] or "error", 0, 54, gfx.W, "center")
    love.graphics.setFont(gfx.font(22))
    love.graphics.setColor(0.7, 0.75, 0.9)
    love.graphics.printf(self.networked and "Choose your deck" or "Choose a deck for each player", 0, 126, gfx.W, "center")

    self.rows, self.fieldRects = {}, {}
    if #self.decks == 0 then
        love.graphics.setFont(gfx.font(24))
        love.graphics.setColor(1, 0.6, 0.5)
        love.graphics.printf("No decks found. Put .ydk files in the decks/ folder and restart.", 0, 450, gfx.W, "center")
    end

    if self.networked then
        self:drawDeckList(1, 240, "Your deck")
        self:drawFields(1020)
    else
        self:drawDeckList(1, 240, "Player 1")
        self:drawDeckList(2, 1020, "Player 2")
    end

    local problem = self:problem()
    self.startEnabled = problem == nil
    self.startRect = gfx.button(ACTIONS[self.mode], gfx.W / 2 - 165, 930, 330, 72, self.startEnabled, self.mx, self.my, 30)
    self.backRect = gfx.button("Back", 45, 990, 150, 54, true, self.mx, self.my, 22)
    if problem then
        love.graphics.setFont(gfx.font(20))
        love.graphics.setColor(1, 0.6, 0.5)
        love.graphics.printf(problem, 0, 1015, gfx.W, "center")
    end
    gfx.endFrame()
end

function Scene:mousemoved(x, y)
    self.mx, self.my = gfx.toVirtual(x, y)
end

function Scene:start()
    local a, b = self.decks[self.selected[1]], self.decks[self.selected[2]]
    if self.mode == "local" then
        self.switch("duel", Session.hotseat(a, b))
        return
    end
    local address = self:fieldValue("address") or ""
    local portValue = self:fieldValue("port")
    local port = tonumber(portValue)

    if not port then
        port = self.mode == "host" and 9955 or 7911
    end

    saveConfig(address ~= "" and address or loadConfig().address, tostring(port))
    self.switch("lobby", self.mode, a, address, port)
end

function Scene:mousepressed(px, py, button)
    if button ~= 1 then return end
    local x, y = gfx.toVirtual(px, py)
    if self.backRect and gfx.inside(self.backRect, x, y) then self.switch("menu") return end
    for _, rect in ipairs(self.rows) do
        if gfx.inside(rect, x, y) then
            self.selected[rect.player] = rect.index
            return
        end
    end
    for _, rect in ipairs(self.fieldRects or {}) do
        if gfx.inside(rect, x, y) then self.focus = rect.field return end
    end
    if self.startEnabled and self.startRect and gfx.inside(self.startRect, x, y) then self:start() end
end

function Scene:textinput(t)
    local f = self.focus
    if not f then return end
    if t:match("^" .. f.filter .. "$") and #f.value < (f.max or 64) then f.value = f.value .. t end
end

function Scene:keypressed(key)
    local f = self.focus
    if key == "backspace" and f then f.value = f.value:sub(1, -2) end
    if key == "tab" and #self.fields > 1 then self.focus = (self.focus == self.fields[1]) and self.fields[2] or self.fields[1] end
    if key == "return" or key == "kpenter" then
        if self.startEnabled then self:start() end
    end
    if key == "escape" then self.switch("menu") end
end

return Scene
