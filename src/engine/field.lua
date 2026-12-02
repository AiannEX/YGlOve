-- Mirrors the duel state by querying the core. Call Field.snapshot(duel) whenever the core is
-- waiting for input; it returns a plain table that UI code can read freely.
local protocol = require("src.engine.protocol")
local constant = require("src.engine.constants")
local db = require("src.engine.db")
local bit = require("bit")

local Field = {}

local L = constant.LOCATION

-- name, location constant, and whether slots are addressed by zone index (true) or list order.
local ZONES = {
    { "deck", L.DECK }, { "hand", L.HAND }, { "mzone", L.MZONE }, { "szone", L.SZONE },
    { "grave", L.GRAVE }, { "banished", L.REMOVED }, { "extra", L.EXTRA },
}

local Snapshot = {}
Snapshot.__index = Snapshot

local function key(controller, location, sequence)
    return controller * 10000000 + location * 10000 + sequence
end

local function isFaceDown(card) return bit.band(card.position or 0, 0x0A) ~= 0 end

-- Whether `viewer` (0/1) may see a card's identity. This is the one place the rules for hidden
-- information live: the board uses it for drawing and the host uses it to censor what it sends.
function Field.isVisible(card, viewer)
    if card.controller == viewer then return true end
    local loc = card.location
    if loc == L.GRAVE then return true end
    if loc == L.HAND or loc == L.DECK or loc == L.EXTRA then return false end
    return not isFaceDown(card)
end

-- Finds a card by controller/location/sequence, or nil.
function Snapshot:find(controller, location, sequence)
    return self.index[key(controller, location, sequence)]
end

function Snapshot:forEachCard(fn)
    for p = 0, 1 do
        local player = self.players[p]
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

function Field.snapshot(duel)
    local snap = setmetatable({ players = {}, index = {}, chain = {} }, Snapshot)

    for p = 0, 1 do
        local player = { lp = 0 }
        snap.players[p] = player

        for _, zone in ipairs(ZONES) do
            local name, location = zone[1], zone[2]
            local buffer = duel:queryLocation({
                flags = constant.QUERY_DEFAULT, controller = p, location = location,
            })
            local decoded = protocol.decodeLocationQuery(buffer)
            local slots = {}
            local zoned = name == "mzone" or name == "szone"

            for i, card in ipairs(decoded) do
                if card then
                    card.controller, card.location, card.sequence = p, location, i - 1
                    card.info = db.getCard(card.code)
                    if zoned then
                        slots[i - 1] = card
                    else
                        slots[#slots + 1] = card
                    end
                    snap.index[key(p, location, i - 1)] = card
                end
            end
            player[name] = slots
        end
    end

    local ok, field = pcall(function() return protocol.decodeFieldQuery(duel:queryField()) end)
    if ok then
        snap.players[0].lp = field.players[0].lp
        snap.players[1].lp = field.players[1].lp
        snap.chain = field.chain
        for _, link in ipairs(snap.chain) do link.info = db.getCard(link.code) end
    end

    return snap
end

local function censor(card, viewer)
    if not Field.isVisible(card, viewer) then
        return {
            code = 0, hidden = true, controller = card.controller, location = card.location,
            sequence = card.sequence, position = card.position, owner = card.owner,
        }
    end
    local copy = {}
    for k, v in pairs(card) do
        if k ~= "info" then copy[k] = v end
    end
    return copy
end

-- Returns a plain, serializable copy of the snapshot in which every card `viewer` may not see
-- has its identity removed (code = 0, hidden = true). Safe to send to that player's client.
function Snapshot:forViewer(viewer)
    local plain = { players = {}, chain = {} }
    for p = 0, 1 do
        local source = self.players[p]
        local out = { lp = source.lp }
        for _, zone in ipairs(ZONES) do
            local slots = {}
            for k, card in pairs(source[zone[1]]) do slots[k] = censor(card, viewer) end
            out[zone[1]] = slots
        end
        plain.players[p] = out
    end
    for i, link in ipairs(self.chain) do
        local copy = {}
        for k, v in pairs(link) do
            if k ~= "info" then copy[k] = v end
        end
        plain.chain[i] = copy
    end
    return plain
end

-- Rebuilds a usable snapshot (lookup index, card database info) from forViewer's output.
function Field.fromPlain(plain)
    local snap = setmetatable({ players = plain.players, index = {}, chain = plain.chain or {} }, Snapshot)
    for p = 0, 1 do
        for _, zone in ipairs(ZONES) do
            for _, card in pairs(snap.players[p][zone[1]]) do
                if card.code and card.code ~= 0 then card.info = db.getCard(card.code) end
                snap.index[key(card.controller, card.location, card.sequence)] = card
            end
        end
    end
    for _, link in ipairs(snap.chain) do link.info = db.getCard(link.code) end
    return snap
end

return Field
