-- Sessions: what the duel screen talks to. Every session exposes the same interface:
--   localPlayer   0/1 for network play, nil when one screen plays both seats (hotseat)
--   snapshot      field snapshot for the local viewer      log          array of log lines
--   request       decoded request waiting for the local player(s), or nil
--   waiting       true while the opponent has to act       notice       message about the last response
--   turn, turnPlayer, phase, finished, winner, revealed, disconnected (reason string)
--   version       increases whenever any of the above changes
--   update()      poll the network      respond(bytes)     addLog(line)     destroy()
--
--   Session.hotseat(deckA, deckB)        local duel, both seats on this screen
--   Session.host(conn, hostDeck, clientDeck, hostPlayer)   authoritative duel, remote player over `conn`
--   Session.client(conn, player)          thin view of a duel running on the host
local Match = require("src.game.match")
local Field = require("src.engine.field")

---@class SessionModule
local Session = {}

--- Starts a local two-player match on one screen. deckA, deckB: decks ({ main, extra }). Returns the match (a Session).
---@param deckA Deck
---@param deckB Deck
---@return Match
function Session.hotseat(deckA, deckB)
    local match = Match.new({ decks = { deckA, deckB } })
    match:start()
    return match
end

----------------------------------------------------------------------------------------------
-- Host: runs the core, plays one seat locally and forwards the other to the client
----------------------------------------------------------------------------------------------

---A duel run on this computer with the other seat played over the network.
---@class HostSession: Session
---@field match Match
---@field conn table Connection to the client
---@field remotePlayer PlayerIndex The client's seat
---@field sentLog integer Log lines already sent
---@field requestId integer
---@field lastRemoteRequest? Request
local Host = {}
Host.__index = Host

--- Starts a network match as host. conn: connection to the client; hostDeck, clientDeck: decks; hostPlayer: seat of the host (0|1, default 0). Returns the host session.
---@param conn table Connection to the client (src/net)
---@param hostDeck Deck
---@param clientDeck Deck
---@param hostPlayer? PlayerIndex Default 0
---@return HostSession
function Session.host(conn, hostDeck, clientDeck, hostPlayer)
    hostPlayer = hostPlayer or 0
    local decks = {}
    decks[hostPlayer + 1] = hostDeck
    decks[2 - hostPlayer] = clientDeck

    local match = Match.new({ decks = decks })
    local self = setmetatable({
        match = match, conn = conn, localPlayer = hostPlayer, remotePlayer = 1 - hostPlayer,
        version = 0, log = match.log, sentLog = 0, requestId = 0,
    }, Host)

    conn:send({ t = "welcome", player = self.remotePlayer })
    match:start()
    self:sync()
    return self
end

-- Adds a line to the duel log.
function Host:addLog(line) self.match:addLog(line) end

-- Copies the match state into the session fields and pushes the client's view to it.
function Host:sync()
    local match = self.match
    self.version = self.version + 1
    self.snapshot = match.snapshot
    self.turn, self.turnPlayer, self.phase = match.turn, match.turnPlayer, match.phase
    self.finished, self.winner = match.finished, match.winner

    local request = match.request
    if request and request.player == self.localPlayer then
        self.request, self.waiting, self.notice = request, false, match.notice
    else
        self.request, self.waiting, self.notice = nil, request ~= nil, nil
    end
    self.revealed = (match.revealed and match.revealed.player == self.localPlayer) and match.revealed or nil
    self:publish()
end

-- Publishes the current state and request to the client: the snapshot (hidden info removed) and what it must answer.
function Host:publish()
    if self.conn.closed then return end
    local match = self.match
    local request = match.request
    local forRemote = request and request.player == self.remotePlayer

    if forRemote and request ~= self.lastRemoteRequest then self.requestId = self.requestId + 1 end
    self.lastRemoteRequest = forRemote and request or nil

    local newLog = {}
    for i = self.sentLog + 1, #match.log do newLog[#newLog + 1] = match.log[i] end
    self.sentLog = #match.log

    self.conn:send({
        t = "state",
        id = self.requestId,
        snapshot = match.snapshot:forViewer(self.remotePlayer),
        log = newLog,
        turn = match.turn, turnPlayer = match.turnPlayer, phase = match.phase,
        finished = match.finished, winner = match.winner,
        request = forRemote and request or nil,
        waiting = (request ~= nil) and not forRemote,
        notice = forRemote and match.notice or nil,
        revealed = (match.revealed and match.revealed.player == self.remotePlayer) and match.revealed or nil,
    })
end

-- Whether bytes are an acceptable response from the client. bytes: string from the network.
local function validBytes(bytes)
    return type(bytes) == "string" and #bytes <= 4096
end

-- Per-frame: reads the client's messages (responses, leave) and plays them.
function Host:update()
    for _, message in ipairs(self.conn:poll()) do
        if message.t == "response" then
            local request = self.match.request
            if request and request.player == self.remotePlayer and message.id == self.requestId
                and validBytes(message.bytes) then
                self.match:respond(message.bytes)
                self:sync()
            end
        elseif message.t == "leave" then
            self.conn:fail("Opponent left the game")
        end
    end
    if self.conn.closed and not self.disconnected and not self.finished then
        self.disconnected = self.conn.error or "Opponent disconnected"
        self.version = self.version + 1
    end
end

-- Plays the host's own answer. bytes: protocol response.
function Host:respond(bytes)
    self.match:respond(bytes)
    self:sync()
end

-- Ends the match and tells the client.
function Host:destroy()
    if not self.conn.closed then
        self.conn:send({ t = "leave" })
        self.conn:close()
    end
    self.match:destroy()
end

----------------------------------------------------------------------------------------------
-- Client: displays what the host sends and returns the player's decisions
----------------------------------------------------------------------------------------------

---This computer's view of a duel run by the host.
---@class ClientSession: Session
---@field conn table Connection to the host
---@field requestId integer
---@field handle fun(self: ClientSession, message: table) Applies a message from the host
local Client = {}
Client.__index = Client

--- Creates the client side of a network match. conn: connection to the host; player: the client's seat (0|1).
---@param conn table Connection to the host (src/net)
---@param player PlayerIndex
---@return ClientSession
function Session.client(conn, player)
    return setmetatable({
        conn = conn, localPlayer = player, version = 0, log = {}, turn = 0, turnPlayer = 0,
        finished = false, waiting = true, requestId = 0,
    }, Client)
end

-- Adds a line to the local copy of the log.
function Client:addLog(line) self.log[#self.log + 1] = line end

-- Handles a message from the host (state, request, finish ...). message: decoded network message with .t.
function Client:handle(message)
    if message.t == "state" then
        self.snapshot = Field.fromPlain(message.snapshot)
        for _, line in ipairs(message.log or {}) do self.log[#self.log + 1] = line end
        self.turn, self.turnPlayer, self.phase = message.turn, message.turnPlayer, message.phase
        self.finished, self.winner = message.finished, message.winner
        self.request, self.waiting, self.notice = message.request, message.waiting, message.notice
        self.revealed = message.revealed
        self.requestId = message.id
        self.version = self.version + 1
    elseif message.t == "leave" then
        self.conn:fail("The host left the game")
    end
end

-- Per-frame: reads the host's messages and notices a lost connection.
function Client:update()
    for _, message in ipairs(self.conn:poll()) do self:handle(message) end
    if self.conn.closed and not self.disconnected and not self.finished then
        self.disconnected = self.conn.error or "Disconnected from the host"
        self.version = self.version + 1
    end
end

-- Sends the client's answer to the host. bytes: protocol response.
function Client:respond(bytes)
    if not self.request then return end
    self.conn:send({ t = "response", id = self.requestId, bytes = bytes })
    self.request, self.waiting, self.notice = nil, true, nil
    self.version = self.version + 1
end

-- Leaves the match and closes the connection.
function Client:destroy()
    if not self.conn.closed then
        self.conn:send({ t = "leave" })
        self.conn:close()
    end
end

return Session
