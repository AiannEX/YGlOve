-- Connection setup for network duels. Both lobbies are polled once per frame:
--   local lobby = Lobby.host(7911, deck)        or     Lobby.join("192.168.1.20", 7911, deck)
--   local session = lobby:update()               -- returns a Session when the duel can begin
--   lobby.status / lobby.failed                  -- text for the screen, failure reason if any
--   lobby:close()                                -- cancel (does not close a returned session)
local Connection = require("src.net.connection")
local Session = require("src.game.session")

local Lobby = {}
Lobby.__index = Lobby

Lobby.PROTOCOL = 1

-- Interface the host listens on when no bindAddress option is given.
Lobby.defaultBindAddress = "0.0.0.0"

local MAX_MAIN, MAX_EXTRA = 120, 30

local function validCodes(list, max)
    if type(list) ~= "table" or #list > max then return false end
    for i = 1, #list do
        local code = list[i]
        if type(code) ~= "number" or code < 1 or code ~= math.floor(code) or code > 4294967295 then return false end
    end
    return true
end

local function validDeck(deck)
    return type(deck) == "table" and validCodes(deck.main, MAX_MAIN) and validCodes(deck.extra, MAX_EXTRA)
        and #deck.main > 0
end

local function plainDeck(deck)
    return { main = deck.main, extra = deck.extra }
end

----------------------------------------------------------------------------------------------
-- Host
----------------------------------------------------------------------------------------------

-- Options: bindAddress ("*" by default, "127.0.0.1" for same-machine play), hostPlayer (0/1, random).
function Lobby.host(port, deck, opts)
    opts = opts or {}
    local self = setmetatable({ kind = "host", deck = plainDeck(deck), opts = opts, port = port }, Lobby)
    local server, err = Connection.listen(port, opts.bindAddress or Lobby.defaultBindAddress)
    if not server then
        self.failed = err
        return self
    end
    self.server = server
    self.addresses = Connection.localAddresses()
    self.address = self.addresses[1]
    self.status = "Waiting for an opponent to connect..."
    return self
end

local function hostUpdate(self)
    if not self.conn then
        self.conn = self.server:accept()
        if self.conn then self.status = "Opponent connected, waiting for their deck..." end
        return
    end

    for _, message in ipairs(self.conn:poll()) do
        if message.t == "hello" then
            local reason
            if message.version ~= Lobby.PROTOCOL then
                reason = "Version mismatch (host " .. Lobby.PROTOCOL .. ", you " .. tostring(message.version) .. ")"
            elseif not validDeck(message.deck) then
                reason = "Invalid deck"
            end
            if reason then
                self.conn:send({ t = "reject", reason = reason })
                self.conn:close()
                self.conn = nil
                self.status = "Rejected a connection: " .. reason
                return
            end
            local hostPlayer = self.opts.hostPlayer or love.math.random(0, 1)
            local session = Session.host(self.conn, self.deck, plainDeck(message.deck), hostPlayer)
            self.server:close()
            self.server, self.conn = nil, nil
            return session
        end
    end
    if self.conn and self.conn.closed then
        self.conn = nil
        self.status = "Waiting for an opponent to connect..."
    end
end

----------------------------------------------------------------------------------------------
-- Join
----------------------------------------------------------------------------------------------

function Lobby.join(host, port, deck)
    local self = setmetatable({ kind = "join", deck = plainDeck(deck) }, Lobby)
    self.conn = Connection.connect(host, port, 10)
    self.status = ("Connecting to %s:%d..."):format(host, port)
    return self
end

local function joinUpdate(self)
    local conn = self.conn
    if not self.hello then
        if conn:connected() then
            conn:send({ t = "hello", version = Lobby.PROTOCOL, deck = self.deck })
            self.hello = true
            self.status = "Connected, waiting for the host..."
        elseif conn.closed then
            self.failed = conn.error
        end
        return
    end

    local messages = conn:poll()
    for i, message in ipairs(messages) do
        if message.t == "reject" then
            self.failed = "The host refused the connection: " .. tostring(message.reason)
            conn:close()
            return
        elseif message.t == "welcome" and (message.player == 0 or message.player == 1) then
            local session = Session.client(conn, message.player)
            for j = i + 1, #messages do session:handle(messages[j]) end
            self.conn = nil
            return session
        end
    end
    if conn.closed then self.failed = conn.error or "Connection closed" end
end

----------------------------------------------------------------------------------------------

function Lobby:update()
    if self.failed then return nil end
    if self.kind == "host" then
        return hostUpdate(self)
    else
        return joinUpdate(self)
    end
end

function Lobby:close()
    if self.server then self.server:close() end
    if self.conn then self.conn:close() end
    self.server, self.conn = nil, nil
end

return Lobby
