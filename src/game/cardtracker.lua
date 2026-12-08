-- Keeps one long-lived Card object (src/engine/card.lua) per physical card for the whole duel.
--
-- The core does not give cards an identity: every Field snapshot is a fresh set of tables. The tracker
-- follows each card from one snapshot to the next, so a script can hold on to a Card, and the duel screen
-- can animate it, while it moves from the Deck to the hand, the field and the GY. Match owns one:
--   tracker:observe(event)    for every decoded core message (MSG_MOVE / MSG_DRAW tell where cards went)
--   tracker:adopt(snapshot)   after each Field.snapshot: puts the long-lived Cards in place of the fresh tables
--
-- Matching, best first: the place the card's moves led to (same code), the same card code somewhere else
-- (closest place wins), then whatever card held the same place. Cards seen for the first time get a new object.
-- Every Card remembers `originalCode`, the code it had when it was first seen (before any name change).
local Constants = require("src.engine.constants")
local Card = require("src.engine.card")

local LOCATION = Constants.LOCATION

---@class CardTracker
---@field cards Card[] The Cards of the last snapshot
local CardTracker = {}
CardTracker.__index = CardTracker

-- Locations kept as ordered piles (sequence = position in the list); the others are numbered zones.
local PILES = {
    [LOCATION.DECK] = true, [LOCATION.HAND] = true, [LOCATION.GRAVE] = true,
    [LOCATION.REMOVED] = true, [LOCATION.EXTRA] = true,
}
local ZONES = { [LOCATION.MZONE] = true, [LOCATION.SZONE] = true }
local TRACKED_EVENTS = { MSG_MOVE = true, MSG_DRAW = true }

-- Match scores: lower is better.
local OTHER_LOCATION_PENALTY = 100
local OTHER_CONTROLLER_PENALTY = 1000
local MAX_OFF_FIELD = 60 -- cards remembered while out of play (Xyz materials, tokens that left)

--- Creates an empty tracker (no cards seen yet).
---@return CardTracker
function CardTracker.new()
    return setmetatable({ cards = {}, offField = {}, pending = {} }, CardTracker)
end

--- Remembers a decoded core event that moves cards. event: Protocol.decodeEvent result.
---@param event table A decoded core event
function CardTracker:observe(event)
    if TRACKED_EVENTS[event.name] then self.pending[#self.pending + 1] = event end
end

----------------------------------------------------------------------------------------------
-- A model of where the known cards are, replayed through the moves of the last batch of messages
----------------------------------------------------------------------------------------------

-- True for a place the tracker models (deck, hand, field zones, GY, banished, Extra Deck; not Xyz materials).
local function tracked(place)
    return place and (PILES[place.location] or ZONES[place.location]) and true or false
end

-- The model's list (pile) or slot table (zone) for a controller and location, created when missing.
local function placeTable(model, controller, location)
    model[controller] = model[controller] or {}
    model[controller][location] = model[controller][location] or {}
    return model[controller][location]
end

-- Removes and returns the card at a place of the model, or nil. place: { controller, location, sequence }.
local function take(model, place)
    if not tracked(place) then return nil end
    local slots = placeTable(model, place.controller, place.location)
    if PILES[place.location] then return table.remove(slots, place.sequence + 1) end
    local card = slots[place.sequence]
    slots[place.sequence] = nil
    return card
end

-- Puts a card at a place of the model. Returns false when the place is not modelled (e.g. Xyz material).
local function put(model, card, place)
    if not tracked(place) then return false end
    local slots = placeTable(model, place.controller, place.location)
    if PILES[place.location] then
        table.insert(slots, math.min(place.sequence + 1, #slots + 1), card)
    else
        slots[place.sequence] = card
    end
    return true
end

-- The card at a place of the model, or nil.
local function peek(model, controller, location, sequence)
    local slots = model[controller] and model[controller][location]
    if not slots then return nil end
    return PILES[location] and slots[sequence + 1] or slots[sequence]
end

-- Builds the model from the cards of the previous snapshot and replays the pending moves on it.
function CardTracker:replay()
    local model = {}
    for _, card in ipairs(self.cards) do
        local slots = placeTable(model, card.controller, card.location)
        if PILES[card.location] then slots[card.sequence + 1] = card else slots[card.sequence] = card end
    end
    -- piles may have holes if the previous snapshot skipped a sequence; close them so table.insert works
    for _, locations in pairs(model) do
        for location, slots in pairs(locations) do
            if PILES[location] then
                local packed = {}
                for _, card in pairs(slots) do packed[#packed + 1] = card end
                table.sort(packed, function(left, right) return left.sequence < right.sequence end)
                locations[location] = packed
            end
        end
    end

    for _, event in ipairs(self.pending) do
        if event.name == "MSG_MOVE" then
            local card = take(model, event.from)
            if card and not put(model, card, event.to) then
                self.offField[#self.offField + 1] = card -- e.g. it became Xyz material: it may come back later
            end
        elseif event.name == "MSG_DRAW" then
            local deck = placeTable(model, event.player, LOCATION.DECK)
            local hand = placeTable(model, event.player, LOCATION.HAND)
            for _ = 1, #(event.cards or {}) do
                local card = table.remove(deck) -- the top of the Deck is its last card
                if card then hand[#hand + 1] = card end
            end
        end
    end
    self.pending = {}
    return model
end

----------------------------------------------------------------------------------------------
-- Matching the new snapshot to the known cards
----------------------------------------------------------------------------------------------

-- Copies freshly queried fields into a long-lived Card, dropping fields the new query no longer has.
local function refresh(card, fields)
    for key in pairs(card) do
        if key ~= "originalCode" and fields[key] == nil then card[key] = nil end
    end
    for key, value in pairs(fields) do card[key] = value end
    return card
end

--- Puts the long-lived Cards in place of the fresh card tables of a Field snapshot (see Snapshot:mapCards).
---@param snapshot Snapshot
function CardTracker:adopt(snapshot)
    local model = self:replay()
    local fresh = {}
    snapshot:forEachCard(function(card) fresh[#fresh + 1] = card end)

    local claimed, chosen = {}, {}
    -- Pairs a fresh card with a known Card.
    local function claim(data, card)
        claimed[card], chosen[data] = true, card
    end

    -- 1: the card the replayed moves put at this place, if it is still the same card
    -- 2: in a monster / spell & trap zone, the card at this place even if its code changed (flipped, renamed)
    for pass = 1, 2 do
        for _, data in ipairs(fresh) do
            if not chosen[data] then
                local card = peek(model, data.controller, data.location, data.sequence)
                if card and not claimed[card] and (card.code == data.code or (pass == 2 and ZONES[data.location])) then
                    claim(data, card)
                end
            end
        end
    end

    -- 3: the same code anywhere (shuffled piles, cards the moves did not explain); the closest place wins
    local candidates = {}
    for _, card in ipairs(self.cards) do candidates[#candidates + 1] = card end
    for _, card in ipairs(self.offField) do candidates[#candidates + 1] = card end
    for _, data in ipairs(fresh) do
        if not chosen[data] then
            local best, bestScore
            for _, card in ipairs(candidates) do
                if not claimed[card] and card.code == data.code then
                    local score = math.abs((card.sequence or 0) - data.sequence)
                    if card.location ~= data.location then score = score + OTHER_LOCATION_PENALTY end
                    if card.controller ~= data.controller then score = score + OTHER_CONTROLLER_PENALTY end
                    if not bestScore or score < bestScore then best, bestScore = card, score end
                end
            end
            if best then claim(data, best) end
        end
    end

    -- 4: whatever card the model has at this place
    for _, data in ipairs(fresh) do
        if not chosen[data] then
            local card = peek(model, data.controller, data.location, data.sequence)
            if card and not claimed[card] then claim(data, card) end
        end
    end

    -- Cards that were not on the field before stay out of play (e.g. Xyz materials) until they are seen again.
    -- (Only the most recent ones are kept: tokens that left the field never come back.)
    local offField, kept = {}, {}
    for i = #candidates, 1, -1 do
        local card = candidates[i]
        if not claimed[card] and not kept[card] and #offField < MAX_OFF_FIELD then
            kept[card] = true
            table.insert(offField, 1, card)
        end
    end
    self.offField = offField

    local cards = {}
    snapshot:mapCards(function(data)
        local card = chosen[data]
        if card then
            refresh(card, data)
        else
            card = Card.wrap(data) -- seen for the first time
            card.originalCode = data.code
        end
        cards[#cards + 1] = card
        return card
    end)
    self.cards = cards
end

return CardTracker
