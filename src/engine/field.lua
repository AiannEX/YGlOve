-- Mirrors the duel state by querying the core. Call Field.snapshot(duel) whenever the core is
-- waiting for input; it returns a plain table that UI code can read freely.
local Protocol = require("src.engine.protocol")
local Constants = require("src.engine.constants")
local db = require("src.engine.db")
local Card = require("src.engine.card")
local bit = require("bit")

local Field = {}

local LOCATION = Constants.LOCATION

-- name, location constant, and whether slots are addressed by zone index (true) or list order.
local ZONES = {
    { "deck", LOCATION.DECK }, { "hand", LOCATION.HAND }, { "mzone", LOCATION.MZONE }, { "szone", LOCATION.SZONE },
    { "grave", LOCATION.GRAVE }, { "banished", LOCATION.REMOVED }, { "extra", LOCATION.EXTRA },
}

local Snapshot = {}
Snapshot.__index = Snapshot

-- Packs a card position into one number used as the snapshot's index key. controller: 0|1; location: location constant; sequence: slot number.
local function key(controller, location, sequence)
    return controller * 10000000 + location * 10000 + sequence
end

-- Whether `viewer` (0/1) may see a card's identity (the rules live in Card:isVisibleTo).
function Field.isVisible(card, viewer)
    return Card.isVisibleTo(card, viewer)
end

-- Finds a card by controller/location/sequence, or nil.
function Snapshot:find(controller, location, sequence)
    return self.index[key(controller, location, sequence)]
end

-- Calls fn for every card of both players. fn(card, controller, zoneName, slot).
function Snapshot:forEachCard(fn)
    for playerIndex = 0, 1 do
        local player = self.players[playerIndex]
        for _, zone in ipairs(ZONES) do
            local slots = player[zone[1]]
            if zone[1] == "mzone" or zone[1] == "szone" then
                for _, card in pairs(slots) do fn(card) end
            else
                for _, card in ipairs(slots) do fn(card) end
            end
        end
    end
end

-- Returns an array of the cards in `zone` for `player` regardless of storage style.
function Snapshot:cardsIn(player, zone)
    local slots, out = self.players[player][zone], {}
    if zone == "mzone" or zone == "szone" then
        for seq = 0, 7 do
            if slots[seq] then out[#out + 1] = slots[seq] end
        end
    else
        for i, card in ipairs(slots) do out[i] = card end
    end
    return out
end

-- Replaces every card of the snapshot with fn(card) (which must keep its controller / location / sequence)
-- and rebuilds the lookup index. Match uses it to put its long-lived card objects in place of fresh ones.
function Snapshot:mapCards(fn)
    self.index = {}
    for playerIndex = 0, 1 do
        local player = self.players[playerIndex]
        for _, zone in ipairs(ZONES) do
            local slots = player[zone[1]]
            for slot, card in pairs(slots) do
                local replacement = fn(card)
                slots[slot] = replacement
                self.index[key(replacement.controller, replacement.location, replacement.sequence)] = replacement
            end
        end
    end
end

-- Reads the whole duel state from the core into a Snapshot (players, cards by zone, chain). duel: the engine duel handle.
function Field.snapshot(duel)
    local snap = setmetatable({ players = {}, index = {}, chain = {} }, Snapshot)

    for playerIndex = 0, 1 do
        local player = { lp = 0 }
        snap.players[playerIndex] = player

        for _, zone in ipairs(ZONES) do
            local name, location = zone[1], zone[2]
            local buffer = duel:queryLocation({
                flags = Constants.QUERY_DEFAULT, controller = playerIndex, location = location,
            })
            local decoded = Protocol.decodeLocationQuery(buffer)
            local slots = {}
            local zoned = name == "mzone" or name == "szone"

            for i, card in ipairs(decoded) do
                if card then
                    card.controller, card.location, card.sequence = playerIndex, location, i - 1
                    card = Card.live(card, db.getCard(card.code))
                    if zoned then
                        slots[i - 1] = card
                    else
                        slots[#slots + 1] = card
                    end
                    snap.index[key(playerIndex, location, i - 1)] = card
                end
            end
            player[name] = slots
        end
    end

    -- Protected field query: decodes the core's field query result. Returns the decoded field.
    local ok, field = pcall(function() return Protocol.decodeFieldQuery(duel:queryField()) end)
    if ok then
        snap.players[0].lp = field.players[0].lp
        snap.players[1].lp = field.players[1].lp
        snap.chain = field.chain
        for _, link in ipairs(snap.chain) do link.info = db.getCard(link.code) end
    end

    return snap
end

-- Returns a plain, serializable copy of the snapshot in which every card `viewer` may not see
-- has its identity removed (code = 0, hidden = true). Safe to send to that player's client.
function Snapshot:forViewer(viewer)
    local plain = { players = {}, chain = {} }
    for playerIndex = 0, 1 do
        local source = self.players[playerIndex]
        local out = { lp = source.lp }
        for _, zone in ipairs(ZONES) do
            local slots = {}
            for key, card in pairs(source[zone[1]]) do slots[key] = Card.censoredFor(card, viewer) end
            out[zone[1]] = slots
        end
        plain.players[playerIndex] = out
    end
    for i, link in ipairs(self.chain) do
        local copy = {}
        for key, value in pairs(link) do
            if key ~= "info" then copy[key] = value end
        end
        plain.chain[i] = copy
    end
    return plain
end

-- Rebuilds a usable snapshot (lookup index, card database info) from forViewer's output.
function Field.fromPlain(plain)
    local snap = setmetatable({ players = plain.players, index = {}, chain = plain.chain or {} }, Snapshot)
    for playerIndex = 0, 1 do
        for _, zone in ipairs(ZONES) do
            for _, card in pairs(snap.players[playerIndex][zone[1]]) do
                Card.wrap(card).info = (card.code and card.code ~= 0) and db.getCard(card.code) or nil
                snap.index[key(card.controller, card.location, card.sequence)] = card
            end
        end
    end
    for _, link in ipairs(snap.chain) do link.info = db.getCard(link.code) end
    return snap
end

return Field
