-- Deck selection. Modes:
--   "local"  pick a deck for each player and start a hotseat duel
--   "host"   pick your deck and a port, then wait for an opponent
--   "join"   pick your deck, the host's address and port, then connect
local db = require("src.engine.db")
local ydk = require("src.engine.ydk")
local gfx = require("src.ui.gfx")
local K = require("src.engine.luaconstants")
local Session = require("src.game.session")

local Scene = {}
Scene.__index = Scene

local S = K.DECKSELECT
local NET = K.NET
local ROW_H = S.ROW_H
local CONFIG_FILE = NET.CONFIG_FILE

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
    local config = { address = NET.DEFAULT_ADDRESS, port = tostring(NET.JOIN_PORT) }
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
    if self.mode == "join" then self.fields[#self.fields + 1] = { id = "address", label = "Host address", value = config.address, filter = NET.ADDRESS_FILTER } end
    if self.networked then
        local hostDefault, joinDefault = tostring(NET.HOST_PORT), tostring(NET.JOIN_PORT)
        local defaultPort = self.mode == "host" and hostDefault or joinDefault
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
            max = NET.PORT_MAX_DIGITS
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
    local L = S.LIST
    gfx.panel(x, S.PANEL_Y, L.W, L.H, S.PANEL_ALPHA)
    love.graphics.setFont(gfx.font(S.HEADING_FONT))
    gfx.color(K.COLOR.HEADING)
    love.graphics.print(title, x + S.HEADING_X, S.HEADING_Y)
    for i, deck in ipairs(self.decks) do
        local rect = { x = x + L.ROW_X, y = L.ROW_Y + (i - 1) * ROW_H, w = L.ROW_W, h = ROW_H - L.ROW_GAP, player = player, index = i }
        if rect.y + rect.h > L.BOTTOM then break end
        local chosen = self.selected[player] == i
        local hovered = gfx.inside(rect, self.mx, self.my)
        gfx.color(chosen and K.COLOR.ROW_SELECTED or (hovered and K.COLOR.ROW_HOVER or K.COLOR.ROW))
        love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, L.ROW_RADIUS, L.ROW_RADIUS)
        love.graphics.setFont(gfx.font(L.NAME_FONT))
        gfx.color(K.COLOR.TEXT)
        love.graphics.print(deck.name, rect.x + L.TEXT_X, rect.y + L.NAME_Y)
        love.graphics.setFont(gfx.font(L.INFO_FONT))
        gfx.color(K.COLOR.TEXT_DIM)
        love.graphics.printf(("%d main / %d extra"):format(#deck.main, #deck.extra), rect.x, rect.y + L.INFO_Y, rect.w - L.TEXT_X, "right")
        if deck.missing > 0 then
            gfx.color(K.COLOR.WARNING)
            love.graphics.print(("%d not in database"):format(deck.missing), rect.x + L.MISSING_X, rect.y + L.INFO_Y)
        end
        self.rows[#self.rows + 1] = rect
    end
end

function Scene:drawFields(x)
    local F = S.FIELDS
    gfx.panel(x, S.PANEL_Y, F.PANEL_W, F.PANEL_H, S.PANEL_ALPHA)
    love.graphics.setFont(gfx.font(S.HEADING_FONT))
    gfx.color(K.COLOR.HEADING)
    love.graphics.print("Connection", x + S.HEADING_X, S.HEADING_Y)
    for i, f in ipairs(self.fields) do
        local rect = { x = x + F.PAD, y = F.Y + (i - 1) * F.PITCH, w = F.W, h = F.H, field = f }
        love.graphics.setFont(gfx.font(F.LABEL_FONT))
        gfx.color(K.COLOR.TEXT_DIM)
        love.graphics.print(f.label, rect.x, rect.y - F.LABEL_OFFSET)
        gfx.color(K.COLOR.INPUT_FILL)
        love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, F.RADIUS, F.RADIUS)
        gfx.color(self.focus == f and K.COLOR.INPUT_BORDER_FOCUS or K.COLOR.INPUT_BORDER_IDLE)
        love.graphics.rectangle("line", rect.x, rect.y, rect.w, rect.h, F.RADIUS, F.RADIUS)
        love.graphics.setFont(gfx.font(F.VALUE_FONT))
        gfx.color(K.COLOR.TEXT)
        local caret = (self.focus == f and love.timer.getTime() % 1 < K.UI.CARET_ON) and "|" or ""
        love.graphics.print(f.value .. caret, rect.x + F.TEXT_X, rect.y + F.TEXT_Y)
        self.fieldRects[#self.fieldRects + 1] = rect
    end
    love.graphics.setFont(gfx.font(F.NOTE_FONT))
    gfx.color(K.COLOR.TEXT_MUTED)
    local note = self.mode == "host"
        and "The other player connects to your IP address and this port.\nOn Windows, allow LOVE through the firewall when asked."
        or "Ask the host for their IP address and port."
    local noteY = F.Y + (#self.fields * F.PITCH) + F.NOTE_GAP
    love.graphics.printf(note, x + F.PAD, noteY, F.W, "left")
end

function Scene:draw()
    gfx.beginFrame()
    gfx.clear()

    love.graphics.setFont(gfx.font(S.TITLE_FONT))
    gfx.color(K.COLOR.TITLE)
    love.graphics.printf(TITLES[self.mode] or "error", 0, S.TITLE_Y, gfx.W, "center")
    love.graphics.setFont(gfx.font(S.SUBTITLE_FONT))
    gfx.color(K.COLOR.SUBTITLE)
    love.graphics.printf(self.networked and "Choose your deck" or "Choose a deck for each player", 0, S.SUBTITLE_Y, gfx.W, "center")

    self.rows, self.fieldRects = {}, {}
    if #self.decks == 0 then
        love.graphics.setFont(gfx.font(S.EMPTY_FONT))
        gfx.color(K.COLOR.ERROR)
        love.graphics.printf("No decks found. Put .ydk files in the decks/ folder and restart.", 0, S.EMPTY_Y, gfx.W, "center")
    end

    if self.networked then
        self:drawDeckList(1, S.LEFT_X, "Your deck")
        self:drawFields(S.RIGHT_X)
    else
        self:drawDeckList(1, S.LEFT_X, "Player 1")
        self:drawDeckList(2, S.RIGHT_X, "Player 2")
    end

    local problem = self:problem()
    self.startEnabled = problem == nil
    self.startRect = gfx.button(ACTIONS[self.mode], gfx.W / 2 - S.START_W / 2, S.START_Y, S.START_W, S.START_H,
        self.startEnabled, self.mx, self.my, S.START_FONT)
    self.backRect = gfx.button("Back", S.BACK.X, S.BACK.Y, S.BACK.W, S.BACK.H, true, self.mx, self.my, S.BACK.FONT)
    if problem then
        love.graphics.setFont(gfx.font(S.PROBLEM_FONT))
        gfx.color(K.COLOR.ERROR)
        love.graphics.printf(problem, 0, S.PROBLEM_Y, gfx.W, "center")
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
        port = self.mode == "host" and NET.HOST_PORT or NET.JOIN_PORT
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
    if t:match("^" .. f.filter .. "$") and #f.value < (f.max or NET.FIELD_MAX_LENGTH) then f.value = f.value .. t end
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
