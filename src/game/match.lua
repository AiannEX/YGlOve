-- Drives one duel: feeds decks to the core, runs it until it needs input, mirrors the field
-- and keeps an event log. UI code only talks to this object.
--   local match = Match.new({ decks = { deckA, deckB } })
--   match:start()
--   match.request   -- what the core is asking for (decoded, see protocol.lua), nil when over
--   match:respond(protocol.command(0, 3))
local Duel = require("src.engine.duel")
local db = require("src.engine.db")
local Field = require("src.engine.field")
local P = require("src.engine.protocol")
local C = require("src.engine.constants")
local text = require("src.engine.text")

local Match = {}
Match.__index = Match

local L = C.LOCATION

-- Display name of a player. player: 0|1.
local function playerName(player) return "Player " .. (player + 1) end

-- Display name of a card for the log. code: card code (0/nil = unknown card).
local function cardName(code)
    if not code or code == 0 then return "a card" end
    return db.getName(code) or ("#" .. code)
end

-- Name of a location for the log. loc: location constant.
local function zoneName(loc)
    return text.locationNames[loc] or "?"
end

-- Options: decks = { {main=, extra=}, {main=, extra=} }, duel = options table for Duel.new,
-- shuffle = false to keep the decks in file order (default: both main decks are shuffled).
function Match.new(opts)
    local self = setmetatable({}, Match)
    self.duel = Duel.new(opts.duel)
    self.log = {}
    self.turn = 0
    self.turnPlayer = 0
    self.phase = nil
    self.finished = false
    self.winner = nil
    self.request = nil
    self.snapshot = nil
    self.notice = nil
    self.revealed = nil
    self.hint = nil
    self.version = 0        -- bumped whenever the visible state changes (see the Session interface)
    self.localPlayer = nil  -- nil: one screen plays both seats (hotseat)
    for player = 0, 1 do
        local deck = opts.decks[player + 1]
        self.duel:addDeck(player, deck.main, deck.extra, opts.shuffle ~= false)
    end
    return self
end

-- Adds a line to the duel log (and tells the onLog callback). line: text.
function Match:addLog(line)
    self.log[#self.log + 1] = line
    if self.onLog then self.onLog(line) end
end

-- Starts the duel and plays on until the first request.
function Match:start()
    self.duel:start()
    self:advance()
end

-- Frees the duel.
function Match:destroy()
    self.duel:destroy()
end

-- Part of the Session interface (see src/game/session.lua); a local match has nothing to poll.
function Match:update() end

-- Turns one core message into log lines and state changes (turn, phase, life points ...). self: the match; e: decoded message with .name.
local function describe(self, e)
    local name = e.name
    if name == "MSG_NEW_TURN" then
        self.turn = self.turn + 1
        self.turnPlayer = e.player
        return ("-- Turn %d: %s --"):format(self.turn, playerName(e.player))
    elseif name == "MSG_NEW_PHASE" then
        self.phase = e.phase
        return text.phaseNames[e.phase]
    elseif name == "MSG_DRAW" then
        return ("%s draws %d card%s"):format(playerName(e.player), #e.cards, #e.cards == 1 and "" or "s")
    elseif name == "MSG_DAMAGE" then
        return ("%s takes %d damage"):format(playerName(e.player), e.amount)
    elseif name == "MSG_RECOVER" then
        return ("%s gains %d LP"):format(playerName(e.player), e.amount)
    elseif name == "MSG_PAY_LPCOST" then
        return ("%s pays %d LP"):format(playerName(e.player), e.amount)
    elseif name == "MSG_SUMMONING" then
        return ("%s Normal Summons %s"):format(playerName(e.loc.controller), cardName(e.code))
    elseif name == "MSG_SPSUMMONING" then
        return ("%s Special Summons %s"):format(playerName(e.loc.controller), cardName(e.code))
    elseif name == "MSG_FLIPSUMMONING" then
        return ("%s Flip Summons %s"):format(playerName(e.loc.controller), cardName(e.code))
    elseif name == "MSG_SET" then
        return ("%s Sets a card"):format(playerName(e.loc.controller))
    elseif name == "MSG_CHAINING" then
        return ("Chain %d: %s activates %s"):format(e.chainCount, playerName(e.triggerController), cardName(e.code))
    elseif name == "MSG_CHAIN_NEGATED" then
        return ("Chain %d negated"):format(e.chain)
    elseif name == "MSG_CHAIN_DISABLED" then
        return ("Chain %d's effect negated"):format(e.chain)
    elseif name == "MSG_ATTACK" then
        local target = e.target.location == 0 and "directly" or "a monster"
        return ("%s attacks %s"):format(playerName(e.attacker.controller), target)
    elseif name == "MSG_BATTLE" then
        return "Damage calculation"
    elseif name == "MSG_MOVE" then
        local from, to = e.from.location, e.to.location
        if from ~= to and (to == L.GRAVE or to == L.REMOVED or from == L.GRAVE or from == L.REMOVED
            or to == L.EXTRA or to == L.HAND and from ~= L.DECK) then
            return ("%s: %s -> %s"):format(cardName(e.code), zoneName(from), zoneName(to))
        end
    elseif name == "MSG_POS_CHANGE" then
        return ("%s changes position"):format(cardName(e.code))
    elseif name == "MSG_CONFIRM_CARDS" then
        local names = {}
        for i, c in ipairs(e.cards) do names[i] = cardName(c.code) end
        self.revealed = { player = e.player, cards = e.cards }
        return ("%s reveals: %s"):format(playerName(1 - e.player), table.concat(names, ", "))
    elseif name == "MSG_TOSS_COIN" then
        local out = {}
        for i, r in ipairs(e.results) do out[i] = r == 1 and "heads" or "tails" end
        return "Coin toss: " .. table.concat(out, ", ")
    elseif name == "MSG_TOSS_DICE" then
        return "Dice: " .. table.concat(e.results, ", ")
    elseif name == "MSG_WIN" then
        self.winner = e.player
        if e.player == 2 then return "The duel is a draw" end
        return ("%s wins the duel"):format(playerName(e.player))
    elseif name == "MSG_HINT" and e.hintType == P.HINT.SELECTMSG then
        self.hint = e
    elseif name == "MSG_RETRY" then
        self.retried = true
    end
    return nil
end

-- Processes the messages the core produced: updates the log/state and keeps the first request that needs an answer. self: the match; messages: list of raw messages.
local function ingest(self, messages)
    local pending
    for _, message in ipairs(messages) do
        if P.isRequest(message.type) then
            local ok, request = pcall(P.decodeRequest, message)
            if ok then
                pending = request
            else
                self:addLog("[engine] could not decode " .. (P.NAMES[message.type] or message.type))
            end
        else
            local event = P.decodeEvent(message)
            local line = describe(self, event)
            if line then self:addLog(line) end
        end
    end
    return pending
end

-- Runs the core until it needs a response or the duel ends.
function Match:advance()
    self.version = self.version + 1
    local status, messages = self.duel:run()
    self.lastMessages = messages
    local pending = ingest(self, messages)
    self.snapshot = Field.snapshot(self.duel)

    if pending then
        pending.hint = self.hint
        self.hint = nil
        self.request = pending
    end
    if status == C.DUEL_STATUS.END or self.winner ~= nil then
        self.finished = true
        self.request = nil
        return
    end

    -- Chain windows with nothing to chain are answered silently, like the official client does.
    local req = self.request
    if req and req.kind == "chain" and #req.chains == 0 and not req.forced then
        self.request = nil
        self.duel:setResponse(P.integer(-1))
        return self:advance()
    end
end

-- Sends a response (bytes built with protocol.lua) and advances.
-- Returns false if the core rejected it, in which case the same request stays pending.
function Match:respond(bytes)
    local previous = self.request
    self.request, self.retried, self.notice, self.revealed = nil, false, nil, nil
    self.duel:setResponse(bytes)
    self:advance()
    if self.retried and not self.request and not self.finished then
        self.request = previous
        self.notice = "That selection is not valid."
        return false
    end
    return true
end

return Match
