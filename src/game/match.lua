-- Drives one duel: feeds decks to the core, runs it until it needs input, mirrors the field
-- and keeps an event log. UI code only talks to this object.
--   local match = Match.new({ decks = { deckA, deckB } })
--   match:start()
--   match.request   -- what the core is asking for (decoded, see protocol.lua), nil when over
--   match:respond(protocol.command(0, 3))
--   match:GetMatchInfo()   -- the whole duel as readable values, refreshed in place (see src/game/matchinfo.lua)
--   match:onChange(function(match) ... end)   -- called after every step of the duel
-- The Cards in match.snapshot are long-lived (see src/game/cardtracker.lua): the same Card object follows a
-- physical card through the whole duel, so scripts can keep references to it.
local Duel = require("src.engine.duel")
local db = require("src.engine.db")
local Field = require("src.engine.field")
local Protocol = require("src.engine.protocol")
local Constants = require("src.engine.constants")
local text = require("src.engine.text")
local CardTracker = require("src.game.cardtracker")
local MatchInfo = require("src.game.matchinfo")

---One duel: runs the core, mirrors the field and keeps the log. Also a Session.
---@class Match: Session
---@field duel Duel The raw core duel
---@field firstPlayer? PlayerIndex The player who took the first turn
---@field request? Request What the core is asking, or nil
---@field snapshot Snapshot The field; its Cards are long-lived (the same object follows a card all duel)
---@field onLog? fun(line: string) Called for every new log line
---@field tracker CardTracker Follows each card through the duel
---@field info MatchInfo The table GetMatchInfo returns
---@field listeners fun(match: Match)[] onChange listeners
---@field retried? boolean
---@field hint? table
---@field lastMessages? table[]
local Match = {}
Match.__index = Match

local LOCATION = Constants.LOCATION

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

--- Options: decks = { {main=, extra=}, {main=, extra=} }, duel = options table for Duel.new,
--- shuffle = false to keep the decks in file order (default: both main decks are shuffled).
---@param opts {decks: Deck[], duel?: table, shuffle?: boolean}
---@return Match
function Match.new(opts)
    local self = setmetatable({}, Match)
    self.duel = Duel.new(opts.duel)
    self.log = {}
    self.turn = 0
    self.turnPlayer = 0
    self.firstPlayer = nil  -- the player who took the first turn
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
    self.tracker = CardTracker.new()
    self.info = MatchInfo.new()
    self.listeners = {}
    for player = 0, 1 do
        local deck = opts.decks[player + 1]
        self.duel:addDeck(player, deck.main, deck.extra, opts.shuffle ~= false)
    end
    return self
end

--- Adds a line to the duel log (and tells the onLog callback). line: text.
---@param line string
function Match:addLog(line)
    self.log[#self.log + 1] = line
    if self.onLog then self.onLog(line) end
end

--- Starts the duel and plays on until the first request.
function Match:start()
    self.duel:start()
    self:advance()
end

--- Frees the duel.
function Match:destroy()
    self.duel:destroy()
end

-- Part of the Session interface (see src/game/session.lua); a local match has nothing to poll.
function Match:update() end

-- Turns one core message into log lines and state changes (turn, phase, life points ...). self: the match; event: decoded message with .name.
local function describe(self, event)
    local name = event.name
    if name == "MSG_NEW_TURN" then
        self.turn = self.turn + 1
        self.turnPlayer = event.player
        if self.firstPlayer == nil then self.firstPlayer = event.player end
        return ("-- Turn %d: %s --"):format(self.turn, playerName(event.player))
    elseif name == "MSG_NEW_PHASE" then
        self.phase = event.phase
        return text.phaseNames[event.phase]
    elseif name == "MSG_DRAW" then
        return ("%s draws %d card%s"):format(playerName(event.player), #event.cards, #event.cards == 1 and "" or "s")
    elseif name == "MSG_DAMAGE" then
        return ("%s takes %d damage"):format(playerName(event.player), event.amount)
    elseif name == "MSG_RECOVER" then
        return ("%s gains %d LP"):format(playerName(event.player), event.amount)
    elseif name == "MSG_PAY_LPCOST" then
        return ("%s pays %d LP"):format(playerName(event.player), event.amount)
    elseif name == "MSG_SUMMONING" then
        return ("%s Normal Summons %s"):format(playerName(event.loc.controller), cardName(event.code))
    elseif name == "MSG_SPSUMMONING" then
        return ("%s Special Summons %s"):format(playerName(event.loc.controller), cardName(event.code))
    elseif name == "MSG_FLIPSUMMONING" then
        return ("%s Flip Summons %s"):format(playerName(event.loc.controller), cardName(event.code))
    elseif name == "MSG_SET" then
        return ("%s Sets a card"):format(playerName(event.loc.controller))
    elseif name == "MSG_CHAINING" then
        return ("Chain %d: %s activates %s"):format(event.chainCount, playerName(event.triggerController), cardName(event.code))
    elseif name == "MSG_CHAIN_NEGATED" then
        return ("Chain %d negated"):format(event.chain)
    elseif name == "MSG_CHAIN_DISABLED" then
        return ("Chain %d's effect negated"):format(event.chain)
    elseif name == "MSG_ATTACK" then
        local target = event.target.location == 0 and "directly" or "a monster"
        return ("%s attacks %s"):format(playerName(event.attacker.controller), target)
    elseif name == "MSG_BATTLE" then
        return "Damage calculation"
    elseif name == "MSG_MOVE" then
        local from, to = event.from.location, event.to.location
        if from ~= to and (to == LOCATION.GRAVE or to == LOCATION.REMOVED or from == LOCATION.GRAVE or from == LOCATION.REMOVED
            or to == LOCATION.EXTRA or to == LOCATION.HAND and from ~= LOCATION.DECK) then
            return ("%s: %s -> %s"):format(cardName(event.code), zoneName(from), zoneName(to))
        end
    elseif name == "MSG_POS_CHANGE" then
        return ("%s changes position"):format(cardName(event.code))
    elseif name == "MSG_CONFIRM_CARDS" then
        local names = {}
        for i, card in ipairs(event.cards) do names[i] = cardName(card.code) end
        self.revealed = { player = event.player, cards = event.cards }
        return ("%s reveals: %s"):format(playerName(1 - event.player), table.concat(names, ", "))
    elseif name == "MSG_TOSS_COIN" then
        local out = {}
        for i, result in ipairs(event.results) do out[i] = result == 1 and "heads" or "tails" end
        return "Coin toss: " .. table.concat(out, ", ")
    elseif name == "MSG_TOSS_DICE" then
        return "Dice: " .. table.concat(event.results, ", ")
    elseif name == "MSG_WIN" then
        self.winner = event.player
        if event.player == 2 then return "The duel is a draw" end
        return ("%s wins the duel"):format(playerName(event.player))
    elseif name == "MSG_HINT" and event.hintType == Protocol.HINT.SELECTMSG then
        self.hint = event
    elseif name == "MSG_RETRY" then
        self.retried = true
    end
    return nil
end

-- Processes the messages the core produced: updates the log/state and keeps the first request that needs an answer. self: the match; messages: list of raw messages.
local function ingest(self, messages)
    local pending
    for _, message in ipairs(messages) do
        if Protocol.isRequest(message.type) then
            local ok, request = pcall(Protocol.decodeRequest, message)
            if ok then
                pending = request
            else
                self:addLog("[engine] could not decode " .. (Protocol.NAMES[message.type] or message.type))
            end
        else
            local event = Protocol.decodeEvent(message)
            self.tracker:observe(event)
            local line = describe(self, event)
            if line then self:addLog(line) end
        end
    end
    return pending
end

--- Runs the core until it needs a response or the duel ends.
---@package
function Match:advance()
    self.version = self.version + 1
    local status, messages = self.duel:run()
    self.lastMessages = messages
    local pending = ingest(self, messages)
    self.snapshot = Field.snapshot(self.duel)
    self.tracker:adopt(self.snapshot)

    if pending then
        pending.hint = self.hint
        self.hint = nil
        self.request = pending
    end
    if status == Constants.DUEL_STATUS.END or self.winner ~= nil then
        self.finished = true
        self.request = nil
        return self:changed()
    end

    -- Chain windows with nothing to chain are answered silently, like the official client does.
    local req = self.request
    if req and req.kind == "chain" and #req.chains == 0 and not req.forced then
        self.request = nil
        self.duel:setResponse(Protocol.integer(-1))
        return self:advance()
    end
    self:changed()
end

--- Sends a response (bytes built with protocol.lua) and advances.
--- Returns false if the core rejected it, in which case the same request stays pending.
---@param bytes ResponseBytes Built with the Protocol functions, or pilot:respond(request)
---@return boolean accepted
function Match:respond(bytes)
    local previous = self.request
    self.request, self.retried, self.notice, self.revealed = nil, false, nil, nil
    self.duel:setResponse(bytes)
    self:advance()
    if self.retried and not self.request and not self.finished then
        self.request = previous
        self.notice = "That selection is not valid."
        self:changed()
        return false
    end
    return true
end

----------------------------------------------------------------------------------------------
-- Scripting
----------------------------------------------------------------------------------------------

--- Refreshes the match info table and tells the onChange listeners that the duel moved on.
---@package
function Match:changed()
    MatchInfo.update(self.info, self)
    for _, listener in ipairs(self.listeners) do listener(self) end
end

--- The match info table (see src/game/matchinfo.lua). It is always the same table: the match updates it in
--- place after every step, so a script can keep the reference.
---@return MatchInfo
function Match:GetMatchInfo()
    return self.info
end

--- The match info entry of one of the match's Cards (the table that also sits in its zone's Cards list), or nil.
---@param card Card
---@return CardEntry|nil
function Match:cardInfo(card)
    return MatchInfo.entryOf(self.info, card)
end

--- Calls listener(match) after every step of the duel (a response, a new request, the end of the duel).
--- Returns a function that removes the listener again.
---@param listener fun(match: Match)
---@return fun() remove Removes the listener again
function Match:onChange(listener)
    self.listeners[#self.listeners + 1] = listener
    return function()
        for i, registered in ipairs(self.listeners) do
            if registered == listener then table.remove(self.listeners, i) return end
        end
    end
end

return Match
