-- Picks a legal (if unambitious) response for any request. Used by the smoke test and handy as
-- a placeholder opponent. `style`: "random" (default) explores actions, "passive" ends turns.
local P = require("src.engine.protocol")
local C = require("src.engine.constants")
local db = require("src.engine.db")
local sum = require("src.engine.sum")
local announce = require("src.engine.announce")

local bit = require("bit")

local Autopilot = {}
Autopilot.__index = Autopilot

-- Creates an autopilot that answers core requests. style: "random" (random legal choices) or anything else (always the first/safest choice); seed: random seed.
function Autopilot.new(style, seed)
    return setmetatable({ style = style or "random", rng = love and love.math.newRandomGenerator(seed or 1) }, Autopilot)
end

-- Random integer from 1 to n using the autopilot's own generator. n: upper bound.
function Autopilot:random(n)
    return self.rng:random(n)
end

-- Zero-based indices 0..count-1. count: how many.
local function firstIndices(count)
    local out = {}
    for i = 1, count do out[i] = i - 1 end
    return out
end

-- Returns the first `count` available places from a SELECT_PLACE / SELECT_DISFIELD flag.
local function choosePlaces(request)
    local places = {}
    for i = 0, 31 do
        if #places >= request.count then break end
        local inHalf = i % 16
        if bit.band(request.flag, bit.lshift(1, i)) == 0 and inHalf ~= 7 then
            local own = i < 16
            places[#places + 1] = {
                player = own and request.player or 1 - request.player,
                location = inHalf < 8 and C.LOCATION.MZONE or C.LOCATION.SZONE,
                sequence = inHalf < 8 and inHalf or inHalf - 8,
            }
        end
    end
    return places
end

-- Lowest `count` set bits of a mask, as a number. mask: available bits; count: how many to take.
local function lowestBits(mask, count)
    local out, taken = 0, 0
    for i = 0, 31 do
        if taken >= count then break end
        local value = 2 ^ i
        if bit.band(mask % 4294967296, value) ~= 0 then
            out, taken = out + value, taken + 1
        end
    end
    return out
end

local handlers = {}

-- Autopilot answer for an idle command request: picks a summon / set / activate / phase change. self: the autopilot (style, rng); q: the request.
function handlers.idle(self, q)
    local choices = {}
    -- Adds every item of a category as a possible choice. category: command category number; items: the commands the core offered.
    local function add(category, items)
        for i = 1, #items do choices[#choices + 1] = { category, i - 1 } end
    end
    if self.style == "random" then
        add(0, q.summon); add(1, q.spsummon); add(2, q.reposition)
        add(3, q.mset); add(4, q.sset); add(5, q.activate)
        if q.toBattle then choices[#choices + 1] = { 6, 0 } end
    end
    if q.toEnd then choices[#choices + 1] = { 7, 0 } end
    if #choices == 0 and q.toBattle then choices[1] = { 6, 0 } end
    local pick = choices[self:random(#choices)]
    return P.command(pick[1], pick[2])
end

-- Autopilot answer for a battle command request: attack, activate or end the battle phase. self: the autopilot (style, rng); q: the request.
function handlers.battle(self, q)
    local choices = {}
    if self.style == "random" then
        for i = 1, #q.attack do choices[#choices + 1] = { 1, i - 1 } end
        for i = 1, #q.activate do choices[#choices + 1] = { 0, i - 1 } end
    end
    if q.toMain2 then choices[#choices + 1] = { 2, 0 } end
    if q.toEnd then choices[#choices + 1] = { 3, 0 } end
    local pick = choices[self:random(#choices)]
    return P.command(pick[1], pick[2])
end

-- Autopilot answer for an effect yes/no question (random or no).
function handlers.effectyn(self) return P.integer(self.style == "random" and self:random(2) - 1 or 0) end
-- Autopilot answer for a yes/no question (random or no).
function handlers.yesno(self) return P.integer(self.style == "random" and self:random(2) - 1 or 0) end
-- Autopilot answer for an option list: the first option.
function handlers.option() return P.integer(0) end

-- Autopilot answer for a card selection: the first cards (or nothing when allowed). self: the autopilot (style, rng); q: the request.
function handlers.card(_, q)
    if q.min == 0 and q.cancelable then return P.cards({}) end
    return P.cards(firstIndices(math.max(q.min, 1)))
end

-- Autopilot answer for a card deselection: finish when possible, otherwise deselect the first card. self: the autopilot (style, rng); q: the request.
function handlers.unselect(_, q)
    if q.finishable then return P.unselect(nil) end
    if #q.cards > 0 then return P.unselect(0) end
    return P.unselect(nil)
end

-- Autopilot answer for a tribute selection: takes cards until the tribute value is enough. self: the autopilot (style, rng); q: the request.
function handlers.tribute(_, q)
    local picked, total = {}, 0
    for i, card in ipairs(q.cards) do
        if total >= q.min then break end
        picked[#picked + 1] = i - 1
        total = total + card.releaseParam
    end
    return P.cards(picked)
end

-- Autopilot answer for a chain request: random decline or accept. self: the autopilot (style, rng); q: the request.
function handlers.chain(self, q)
    if q.forced then return P.integer(0) end
    if self.style == "random" and self:random(3) == 1 then return P.integer(0) end
    return P.integer(-1)
end

-- Autopilot answer for a zone request: the first free zones.
function handlers.place(_, q) return P.places(choosePlaces(q)) end
handlers.disfield = handlers.place

-- Autopilot answer for a position choice: the first allowed position. self: the autopilot (style, rng); q: the request.
function handlers.position(_, q)
    for _, pos in ipairs({ 1, 4, 8, 2 }) do
        if bit.band(q.positions, pos) ~= 0 then return P.integer(pos) end
    end
    return P.integer(1)
end

-- Autopilot answer for removing counters: takes them from the first cards. self: the autopilot (style, rng); q: the request.
function handlers.counter(_, q)
    local counts, remaining = {}, q.count
    for i, card in ipairs(q.cards) do
        local take = math.min(card.counters, remaining)
        counts[i] = take
        remaining = remaining - take
    end
    return P.counters(counts)
end

-- Autopilot answer for a sum selection: a combination found by sum.find. self: the autopilot (style, rng); q: the request.
function handlers.sum(_, q)
    local chosen = sum.find(q) or {}
    local zeroBased = {}
    for i, index in ipairs(chosen) do zeroBased[i] = index - 1 end
    return P.cards(zeroBased)
end

-- Autopilot answer for sorting cards: keep the default order.
function handlers.sort() return P.order(nil) end
handlers.sortchain = handlers.sort

-- Autopilot answer for a type declaration: the lowest available bits.
function handlers.race(_, q) return P.u64(lowestBits(q.available, q.count)) end
-- Autopilot answer for an attribute declaration: the lowest available bits.
function handlers.attribute(_, q) return P.u32(lowestBits(q.available, q.count)) end
-- Autopilot answer for a number choice: the first number.
function handlers.number() return P.integer(0) end
-- Autopilot answer for rock-paper-scissors: random.
function handlers.rps(self) return P.integer(self:random(3)) end

-- Autopilot answer for a card name declaration: the first declarable card. self: the autopilot (style, rng); q: the request.
function handlers.announce(_, q)
    for _, card in ipairs(db.searchByName("", 3000)) do
        if announce.isDeclarable(card, q.opcodes) then return P.integer(card.code) end
    end
    return P.integer(0)
end

-- Answers a core request. request: decoded request table (has .kind); returns the response bytes. Errors for unknown kinds.
function Autopilot:respond(request)
    local handler = handlers[request.kind]
    if not handler then error("no autopilot handler for request kind " .. tostring(request.kind)) end
    return handler(self, request)
end

return Autopilot
