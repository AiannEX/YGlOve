-- Deck selection. Modes:
--   "local"  pick a deck for each player and start a hotseat duel
--   "host"   pick your deck and a port, then wait for an opponent
--   "join"   pick your deck, the host's address and port, then connect
local db = require("src.engine.db")
local ydk = require("src.engine.ydk")
local UI = require("src.ui.ui")
local Config = require("src.config")
local Session = require("src.game.session")
local Panel = require("src.ui.widgets.panel")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")
local ListRow = require("src.ui.widgets.listrow")
local TextField = require("src.ui.widgets.textfield")

local Scene = {}
Scene.__index = Scene

local DECKSELECT = Config.DECKSELECT
local NET = Config.NET
local ROW_H = DECKSELECT.ROW_H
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
    local stage = UI.newStage("deckselect", Config.COLOR.BACKGROUND)
    self.stage = stage
    Label.new({ parent = stage, x = 0, y = DECKSELECT.TITLE_Y, w = UI.W, text = TITLES[self.mode] or "error",
        size = DECKSELECT.TITLE_FONT, color = Config.COLOR.TITLE, align = "center" })
    Label.new({ parent = stage, x = 0, y = DECKSELECT.SUBTITLE_Y, w = UI.W, size = DECKSELECT.SUBTITLE_FONT, color = Config.COLOR.SUBTITLE,
        text = self.networked and "Choose your deck" or "Choose a deck for each player", align = "center" })
    if #self.decks == 0 then
        Label.new({ parent = stage, x = 0, y = DECKSELECT.EMPTY_Y, w = UI.W, size = DECKSELECT.EMPTY_FONT, color = Config.COLOR.ERROR,
            text = "No decks found. Put .ydk files in the decks/ folder and restart.", align = "center" })
    end

    if self.networked then
        self:buildDeckList(1, DECKSELECT.LEFT_X, "Your deck")
        self:buildFields(DECKSELECT.RIGHT_X)
    else
        self:buildDeckList(1, DECKSELECT.LEFT_X, "Player 1")
        self:buildDeckList(2, DECKSELECT.RIGHT_X, "Player 2")
    end

    self.problemLabel = Label.new({ parent = stage, x = 0, y = DECKSELECT.PROBLEM_Y, w = UI.W, size = DECKSELECT.PROBLEM_FONT,
        color = Config.COLOR.ERROR, align = "center" })
    self.startButton = Button.new({ parent = stage, x = UI.W / 2 - DECKSELECT.START_W / 2, y = DECKSELECT.START_Y, w = DECKSELECT.START_W, h = DECKSELECT.START_H,
        -- Start button click: validates the selection and starts the duel / connection.
        label = ACTIONS[self.mode], size = DECKSELECT.START_FONT, onClick = function() self:start() end })
    Button.new({ parent = stage, x = DECKSELECT.BACK.X, y = DECKSELECT.BACK.Y, w = DECKSELECT.BACK.W, h = DECKSELECT.BACK.H, label = "Back", size = DECKSELECT.BACK.FONT,
        -- Back button: returns to the menu.
        onClick = function() self.switch("menu") end })
end

-- Builds one panel listing the decks. player: 1 or 2 (which selection it controls); x: left edge; title: heading.
function Scene:buildDeckList(player, x, title)
    local listLayout = DECKSELECT.LIST
    local panel = Panel.standard({ parent = self.stage, x = x, y = DECKSELECT.PANEL_Y, w = listLayout.W, h = listLayout.H, alpha = DECKSELECT.PANEL_ALPHA })
    Label.new({ parent = panel, x = DECKSELECT.HEADING_X, y = DECKSELECT.HEADING_Y - DECKSELECT.PANEL_Y, w = listLayout.W, text = title,
        size = DECKSELECT.HEADING_FONT, color = Config.COLOR.HEADING })
    for i, deck in ipairs(self.decks) do
        local y = listLayout.ROW_Y + (i - 1) * ROW_H
        if y + ROW_H - listLayout.ROW_GAP > listLayout.BOTTOM then break end
        local row = ListRow.new({
            parent = self.stage, x = x + listLayout.ROW_X, y = y, w = listLayout.ROW_W, h = ROW_H - listLayout.ROW_GAP, label = deck.name,
            size = listLayout.NAME_FONT, selected = self.selected[player] == i,
            -- Row click: chooses this deck for the player. i: position of the deck in self.decks.
            onClick = function() self:select(player, i) end,
        })
        Label.new({ parent = row, x = 0, y = listLayout.INFO_Y, w = listLayout.ROW_W - listLayout.TEXT_X, size = listLayout.INFO_FONT, color = Config.COLOR.TEXT_DIM,
            text = ("%d main / %d extra"):format(#deck.main, #deck.extra), align = "right" })
        if deck.missing > 0 then
            Label.new({ parent = row, x = listLayout.MISSING_X, y = listLayout.INFO_Y, w = listLayout.ROW_W - listLayout.MISSING_X, size = listLayout.INFO_FONT,
                color = Config.COLOR.WARNING, text = ("%d not in database"):format(deck.missing) })
        end
        self.rows[player][i] = row
    end
end

-- Builds the panel with the address / port fields. x: left edge of the panel.
function Scene:buildFields(x)
    local fieldLayout = DECKSELECT.FIELDS
    local panel = Panel.standard({ parent = self.stage, x = x, y = DECKSELECT.PANEL_Y, w = fieldLayout.PANEL_W, h = fieldLayout.PANEL_H, alpha = DECKSELECT.PANEL_ALPHA })
    Label.new({ parent = panel, x = DECKSELECT.HEADING_X, y = DECKSELECT.HEADING_Y - DECKSELECT.PANEL_Y, w = fieldLayout.PANEL_W, text = "Connection",
        size = DECKSELECT.HEADING_FONT, color = Config.COLOR.HEADING })
    for i, field in ipairs(self.fields) do
        local y = fieldLayout.Y + (i - 1) * fieldLayout.PITCH
        Label.new({ parent = self.stage, x = x + fieldLayout.PAD, y = y - fieldLayout.LABEL_OFFSET, w = fieldLayout.W, text = field.label,
            size = fieldLayout.LABEL_FONT, color = Config.COLOR.TEXT_DIM })
        field.widget = TextField.new({
            parent = self.stage, x = x + fieldLayout.PAD, y = y, w = fieldLayout.W, h = fieldLayout.H, text = field.value, size = fieldLayout.VALUE_FONT,
            filter = field.filter, maxLength = field.max or NET.FIELD_MAX_LENGTH,
            -- A connection field was edited. typed: the new text, stored in the field's value.
            onChange = function(typed) field.value = typed end,
            -- Enter in a connection field: starts when everything is filled in.
            onSubmit = function() if self:problem() == nil then self:start() end end,
        })
    end
    if self.fields[1] then self.fields[1].widget:focus() end
    local note = self.mode == "host"
        and "The other player connects to your IP address and this port.\nOn Windows, allow LOVE through the firewall when asked."
        or "Ask the host for their IP address and port."
    Label.new({ parent = self.stage, x = x + fieldLayout.PAD, y = fieldLayout.Y + #self.fields * fieldLayout.PITCH + fieldLayout.NOTE_GAP, w = fieldLayout.W,
        h = 70, text = note, size = fieldLayout.NOTE_FONT, color = Config.COLOR.TEXT_MUTED, wrap = true })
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
    for _, field in ipairs(self.fields) do
        if field.id == id then return field.value end
    end
end

-- Why the duel cannot start yet, or nil when everything is chosen.
function Scene:problem()
    local deckA = self.decks[self.selected[1]]
    local deckB = self.decks[self.selected[2]]
    if not deckA or (not self.networked and not deckB) then return "Select a deck" .. (self.networked and "" or " for both players") end
    local err = validationError(deckA) or (not self.networked and validationError(deckB))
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
    local deckA, deckB = self.decks[self.selected[1]], self.decks[self.selected[2]]
    if self.mode == "local" then
        self.switch("duel", Session.hotseat(deckA, deckB))
        return
    end
    local address = self:fieldValue("address") or ""
    local port = tonumber(self:fieldValue("port"))
    if not port then
        port = self.mode == "host" and NET.HOST_PORT or NET.JOIN_PORT
    end

    saveConfig(address ~= "" and address or loadConfig().address, tostring(port))
    self.switch("lobby", self.mode, deckA, address, port)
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
