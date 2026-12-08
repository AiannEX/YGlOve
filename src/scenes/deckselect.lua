-- Deck selection. Modes:
--   "local"  pick a deck for each player and start a hotseat duel
--   "host"   pick your deck and a port, then wait for an opponent
--   "join"   pick your deck, the host's address and port, then connect
local db = require("src.engine.db")
local ydk = require("src.engine.ydk")
local UI = require("src.ui.ui")
local K = require("src.engine.luaconstants")
local Session = require("src.game.session")
local Panel = require("src.ui.widgets.panel")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")
local ListRow = require("src.ui.widgets.listrow")
local TextField = require("src.ui.widgets.textfield")

local Scene = {}
Scene.__index = Scene

local S = K.DECKSELECT
local NET = K.NET
local ROW_H = S.ROW_H
local CONFIG_FILE = NET.CONFIG_FILE

-- Reads every .ydk deck and counts the cards the database does not know. Returns an array of decks
-- ({ main, extra, side, path, name, missing }).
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

-- Reads the address and port remembered from the last run. Returns { address, port } (strings).
local function loadConfig()
    local config = { address = NET.DEFAULT_ADDRESS, port = tostring(NET.JOIN_PORT) }
    local contents = love.filesystem.read(CONFIG_FILE)
    if contents then
        config.address = contents:match("address=([^\r\n]+)") or config.address
        config.port = contents:match("port=(%d+)") or config.port
    end
    return config
end

-- Remembers the address and port for the next run. address, port: strings.
local function saveConfig(address, port)
    love.filesystem.write(CONFIG_FILE, ("address=%s\nport=%s\n"):format(address, port))
end

-- Why a deck cannot be played, or nil. deck: a loaded deck.
local function validationError(deck)
    if #deck.main == 0 then return "Main deck is empty" end
    return nil
end

local TITLES = { ["local"] = "Local duel (hotseat)", host = "Host a game", join = "Join a game" }
local ACTIONS = { ["local"] = "Start Duel", host = "Host", join = "Connect" }

-- Builds the screen. switch: scene switcher from main.lua; mode: "local" | "host" | "join".
function Scene.new(switch, mode)
    local self = setmetatable({ switch = switch, mode = mode or "local" }, Scene)
    self.decks = loadDecks()
    self.networked = self.mode ~= "local"
    self.selected = { 1, math.min(2, math.max(1, #self.decks)) }
    self.rows = { {}, {} }

    local config = loadConfig()
    self.fields = {}
    if self.mode == "join" then
        self.fields[#self.fields + 1] = { id = "address", label = "Host address", value = config.address, filter = NET.ADDRESS_FILTER }
    end
    if self.networked then
        local hostDefault, joinDefault = tostring(NET.HOST_PORT), tostring(NET.JOIN_PORT)
        local savedPort = config.port
        -- Don't prefill the field if the saved port is one of the defaults.
        if savedPort == hostDefault or savedPort == joinDefault then savedPort = "" end
        self.fields[#self.fields + 1] = { id = "port", label = "Port", value = savedPort, filter = "%d", max = NET.PORT_MAX_DIGITS }
    end

    self:build()
    return self
end

-- Creates the widgets: titles, deck lists (or connection fields), Start and Back buttons.
function Scene:build()
    local stage = UI.newStage("deckselect", K.COLOR.BACKGROUND)
    self.stage = stage
    Label.new({ parent = stage, x = 0, y = S.TITLE_Y, w = UI.W, text = TITLES[self.mode] or "error",
        size = S.TITLE_FONT, color = K.COLOR.TITLE, align = "center" })
    Label.new({ parent = stage, x = 0, y = S.SUBTITLE_Y, w = UI.W, size = S.SUBTITLE_FONT, color = K.COLOR.SUBTITLE,
        text = self.networked and "Choose your deck" or "Choose a deck for each player", align = "center" })
    if #self.decks == 0 then
        Label.new({ parent = stage, x = 0, y = S.EMPTY_Y, w = UI.W, size = S.EMPTY_FONT, color = K.COLOR.ERROR,
            text = "No decks found. Put .ydk files in the decks/ folder and restart.", align = "center" })
    end

    if self.networked then
        self:buildDeckList(1, S.LEFT_X, "Your deck")
        self:buildFields(S.RIGHT_X)
    else
        self:buildDeckList(1, S.LEFT_X, "Player 1")
        self:buildDeckList(2, S.RIGHT_X, "Player 2")
    end

    self.problemLabel = Label.new({ parent = stage, x = 0, y = S.PROBLEM_Y, w = UI.W, size = S.PROBLEM_FONT,
        color = K.COLOR.ERROR, align = "center" })
    self.startButton = Button.new({ parent = stage, x = UI.W / 2 - S.START_W / 2, y = S.START_Y, w = S.START_W, h = S.START_H,
        -- Start button click: validates the selection and starts the duel / connection.
        label = ACTIONS[self.mode], size = S.START_FONT, onClick = function() self:start() end })
    Button.new({ parent = stage, x = S.BACK.X, y = S.BACK.Y, w = S.BACK.W, h = S.BACK.H, label = "Back", size = S.BACK.FONT,
        -- Back button: returns to the menu.
        onClick = function() self.switch("menu") end })
end

-- Builds one panel listing the decks. player: 1 or 2 (which selection it controls); x: left edge; title: heading.
function Scene:buildDeckList(player, x, title)
    local L = S.LIST
    local panel = Panel.standard({ parent = self.stage, x = x, y = S.PANEL_Y, w = L.W, h = L.H, alpha = S.PANEL_ALPHA })
    Label.new({ parent = panel, x = S.HEADING_X, y = S.HEADING_Y - S.PANEL_Y, w = L.W, text = title,
        size = S.HEADING_FONT, color = K.COLOR.HEADING })
    for i, deck in ipairs(self.decks) do
        local y = L.ROW_Y + (i - 1) * ROW_H
        if y + ROW_H - L.ROW_GAP > L.BOTTOM then break end
        local row = ListRow.new({
            parent = self.stage, x = x + L.ROW_X, y = y, w = L.ROW_W, h = ROW_H - L.ROW_GAP, label = deck.name,
            size = L.NAME_FONT, selected = self.selected[player] == i,
            -- Row click: chooses this deck for the player. i: position of the deck in self.decks.
            onClick = function() self:select(player, i) end,
        })
        Label.new({ parent = row, x = 0, y = L.INFO_Y, w = L.ROW_W - L.TEXT_X, size = L.INFO_FONT, color = K.COLOR.TEXT_DIM,
            text = ("%d main / %d extra"):format(#deck.main, #deck.extra), align = "right" })
        if deck.missing > 0 then
            Label.new({ parent = row, x = L.MISSING_X, y = L.INFO_Y, w = L.ROW_W - L.MISSING_X, size = L.INFO_FONT,
                color = K.COLOR.WARNING, text = ("%d not in database"):format(deck.missing) })
        end
        self.rows[player][i] = row
    end
end

-- Builds the panel with the address / port fields. x: left edge of the panel.
function Scene:buildFields(x)
    local F = S.FIELDS
    local panel = Panel.standard({ parent = self.stage, x = x, y = S.PANEL_Y, w = F.PANEL_W, h = F.PANEL_H, alpha = S.PANEL_ALPHA })
    Label.new({ parent = panel, x = S.HEADING_X, y = S.HEADING_Y - S.PANEL_Y, w = F.PANEL_W, text = "Connection",
        size = S.HEADING_FONT, color = K.COLOR.HEADING })
    for i, f in ipairs(self.fields) do
        local y = F.Y + (i - 1) * F.PITCH
        Label.new({ parent = self.stage, x = x + F.PAD, y = y - F.LABEL_OFFSET, w = F.W, text = f.label,
            size = F.LABEL_FONT, color = K.COLOR.TEXT_DIM })
        f.widget = TextField.new({
            parent = self.stage, x = x + F.PAD, y = y, w = F.W, h = F.H, text = f.value, size = F.VALUE_FONT,
            filter = f.filter, maxLength = f.max or NET.FIELD_MAX_LENGTH,
            -- A connection field was edited. t: the new text, stored in the field's value.
            onChange = function(t) f.value = t end,
            -- Enter in a connection field: starts when everything is filled in.
            onSubmit = function() if self:problem() == nil then self:start() end end,
        })
    end
    if self.fields[1] then self.fields[1].widget:focus() end
    local note = self.mode == "host"
        and "The other player connects to your IP address and this port.\nOn Windows, allow LOVE through the firewall when asked."
        or "Ask the host for their IP address and port."
    Label.new({ parent = self.stage, x = x + F.PAD, y = F.Y + #self.fields * F.PITCH + F.NOTE_GAP, w = F.W,
        h = 70, text = note, size = F.NOTE_FONT, color = K.COLOR.TEXT_MUTED, wrap = true })
end

-- Removes the screen.
function Scene:destroy()
    if self.stage then self.stage:destroy() self.stage = nil end
end

-- Chooses a deck in a list. player: 1 or 2; index: position in self.decks.
function Scene:select(player, index)
    self.selected[player] = index
    for i, row in pairs(self.rows[player]) do row:setSelected(i == index) end
end

-- Current text of a connection field. id: "address" or "port".
function Scene:fieldValue(id)
    for _, f in ipairs(self.fields) do
        if f.id == id then return f.value end
    end
end

-- Why the duel cannot start yet, or nil when everything is chosen.
function Scene:problem()
    local a = self.decks[self.selected[1]]
    local b = self.decks[self.selected[2]]
    if not a or (not self.networked and not b) then return "Select a deck" .. (self.networked and "" or " for both players") end
    local err = validationError(a) or (not self.networked and validationError(b))
    if err then return err end
    if self.networked then
        --if not port or port < 1 or port > 65535 then return "Enter a port between 1 and 65535" end
        if self.mode == "join" and (self:fieldValue("address") or "") == "" then return "Enter the host's address" end
    end
    return nil
end

-- Per-frame: shows the current problem (if any) and enables the Start button accordingly.
function Scene:update()
    local problem = self:problem()
    self.problemLabel:setText(problem or "")
    self.startButton:setEnabled(problem == nil)
end

-- Starts the duel (local) or opens the lobby (host / join).
function Scene:start()
    local a, b = self.decks[self.selected[1]], self.decks[self.selected[2]]
    if self.mode == "local" then
        self.switch("duel", Session.hotseat(a, b))
        return
    end
    local address = self:fieldValue("address") or ""
    local port = tonumber(self:fieldValue("port"))
    if not port then
        port = self.mode == "host" and NET.HOST_PORT or NET.JOIN_PORT
    end

    saveConfig(address ~= "" and address or loadConfig().address, tostring(port))
    self.switch("lobby", self.mode, a, address, port)
end

-- Tab switches field, Esc goes back. key: LÖVE key name.
function Scene:keypressed(key)
    if key == "tab" and #self.fields > 1 then
        local first, second = self.fields[1].widget, self.fields[2].widget
        if first:isFocused() then second:focus() else first:focus() end
    end
    if key == "escape" then self.switch("menu") end
end

return Scene
