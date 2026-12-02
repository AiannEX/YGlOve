-- Decoding of ocgcore messages and encoding of responses. Pure Lua (no FFI, no LÖVE).
-- Message framing: each message is [u32 length][u8 type][payload]; length includes the type byte.
-- Selection requests decode to tables with a `kind` field (see P.decodeRequest);
-- everything else decodes to events with a `name` field (see P.decodeEvent).
local bit = require("bit")
local C = require("src.engine.constants")

local P = {}

local MSG = {
    RETRY = 1, HINT = 2, WAITING = 3, START = 4, WIN = 5,
    SELECT_BATTLECMD = 10, SELECT_IDLECMD = 11, SELECT_EFFECTYN = 12, SELECT_YESNO = 13,
    SELECT_OPTION = 14, SELECT_CARD = 15, SELECT_CHAIN = 16, SELECT_PLACE = 18,
    SELECT_POSITION = 19, SELECT_TRIBUTE = 20, SORT_CHAIN = 21, SELECT_COUNTER = 22,
    SELECT_SUM = 23, SELECT_DISFIELD = 24, SORT_CARD = 25, SELECT_UNSELECT_CARD = 26,
    CONFIRM_DECKTOP = 30, CONFIRM_CARDS = 31, SHUFFLE_DECK = 32, SHUFFLE_HAND = 33,
    REFRESH_DECK = 34, SWAP_GRAVE_DECK = 35, SHUFFLE_SET_CARD = 36, REVERSE_DECK = 37,
    DECK_TOP = 38, SHUFFLE_EXTRA = 39, NEW_TURN = 40, NEW_PHASE = 41, CONFIRM_EXTRATOP = 42,
    MOVE = 50, POS_CHANGE = 53, SET = 54, SWAP = 55, FIELD_DISABLED = 56,
    SUMMONING = 60, SUMMONED = 61, SPSUMMONING = 62, SPSUMMONED = 63,
    FLIPSUMMONING = 64, FLIPSUMMONED = 65,
    CHAINING = 70, CHAINED = 71, CHAIN_SOLVING = 72, CHAIN_SOLVED = 73, CHAIN_END = 74,
    CHAIN_NEGATED = 75, CHAIN_DISABLED = 76,
    CARD_SELECTED = 80, RANDOM_SELECTED = 81, BECOME_TARGET = 83,
    DRAW = 90, DAMAGE = 91, RECOVER = 92, EQUIP = 93, LPUPDATE = 94, UNEQUIP = 95,
    CARD_TARGET = 96, CANCEL_TARGET = 97, PAY_LPCOST = 100, ADD_COUNTER = 101,
    REMOVE_COUNTER = 102, ATTACK = 110, BATTLE = 111, ATTACK_DISABLED = 112,
    DAMAGE_STEP_START = 113, DAMAGE_STEP_END = 114, MISSED_EFFECT = 120,
    TOSS_COIN = 130, TOSS_DICE = 131, ROCK_PAPER_SCISSORS = 132, HAND_RES = 133,
    ANNOUNCE_RACE = 140, ANNOUNCE_ATTRIB = 141, ANNOUNCE_CARD = 142, ANNOUNCE_NUMBER = 143,
    CARD_HINT = 160, TAG_SWAP = 161, RELOAD_FIELD = 162, SHOW_HINT = 164, PLAYER_HINT = 165,
    MATCH_KILL = 170, CUSTOM_MSG = 180, REMOVE_CARDS = 190,
}
P.MSG = MSG

local NAMES = {}
for name, id in pairs(MSG) do NAMES[id] = "MSG_" .. name end
P.NAMES = NAMES

P.HINT = {
    EVENT = 1, MESSAGE = 2, SELECTMSG = 3, OPSELECTED = 4, EFFECT = 5, RACE = 6,
    ATTRIB = 7, CODE = 8, NUMBER = 9, CARD = 10, ZONE = 11,
}

----------------------------------------------------------------------------------------------
-- Reader
----------------------------------------------------------------------------------------------

local Reader = {}
Reader.__index = Reader

function P.reader(data)
    return setmetatable({ s = data, pos = 1 }, Reader)
end

function Reader:u8()
    local v = self.s:byte(self.pos)
    if not v then error("truncated message", 0) end
    self.pos = self.pos + 1
    return v
end

function Reader:u16()
    local a, b = self:u8(), self:u8()
    return a + b * 256
end

function Reader:u32()
    local a, b, c, d = self:u8(), self:u8(), self:u8(), self:u8()
    return a + b * 256 + c * 65536 + d * 16777216
end

function Reader:i32()
    local v = self:u32()
    if v >= 2147483648 then v = v - 4294967296 end
    return v
end

function Reader:u64()
    local lo = self:u32()
    local hi = self:u32()
    return lo + hi * 4294967296
end

function Reader:skip(n) self.pos = self.pos + n end

function Reader:remaining() return #self.s - self.pos + 1 end

-- loc_info: controller(u8) location(u8) sequence(u32) position(u32)
function Reader:loc()
    local controller, location = self:u8(), self:u8()
    local sequence, position = self:u32(), self:u32()
    return { controller = controller, location = location, sequence = sequence, position = position }
end

-- Shorthand for the 6-byte "code + controller/location/sequence(u8)" form some messages use.
local function list(r, count, fn)
    local out = {}
    for i = 1, count do out[i] = fn(r, i) end
    return out
end

----------------------------------------------------------------------------------------------
-- Writer (responses)
----------------------------------------------------------------------------------------------

local function le(value, bytes)
    value = value % (2 ^ (8 * bytes))
    local out = {}
    for i = 1, bytes do
        out[i] = string.char(value % 256)
        value = math.floor(value / 256)
    end
    return table.concat(out)
end

P.u8 = function(v) return le(v, 1) end
P.u16 = function(v) return le(v, 2) end
P.u32 = function(v) return le(v, 4) end
P.i32 = P.u32
P.u64 = function(v)
    return le(v % 4294967296, 4) .. le(math.floor(v / 4294967296), 4)
end

-- Response builders ----------------------------------------------------------------------

-- Idle/battle commands: low 16 bits = category, high 16 bits = index.
function P.command(category, index)
    return P.i32(category + (index or 0) * 65536)
end

function P.integer(n) return P.i32(n) end

-- SELECT_CARD / SELECT_TRIBUTE / SELECT_SUM: array of 0-based indices, or nil to cancel.
function P.cards(indices)
    if not indices then return P.i32(-1) end
    local out = { P.i32(0), P.u32(#indices) }
    for _, index in ipairs(indices) do out[#out + 1] = P.u32(index) end
    return table.concat(out)
end

-- SELECT_UNSELECT_CARD: pick a single entry (0-based, selectable first then unselectable) or finish.
function P.unselect(index)
    if not index then return P.i32(-1) end
    return P.i32(1) .. P.i32(index)
end

-- SELECT_PLACE / SELECT_DISFIELD: array of { player, location, sequence }.
function P.places(places)
    local out = {}
    for _, p in ipairs(places) do
        out[#out + 1] = string.char(p.player, p.location, p.sequence)
    end
    return table.concat(out)
end

-- SELECT_COUNTER: one int16 per card.
function P.counters(counts)
    local out = {}
    for i, n in ipairs(counts) do out[i] = P.u16(n) end
    return table.concat(out)
end

-- SORT_CARD / SORT_CHAIN: array of 0-based indices, or nil for the default order.
function P.order(indices)
    if not indices then return string.char(255) end
    local out = {}
    for i, index in ipairs(indices) do out[i] = string.char(index) end
    return table.concat(out)
end

----------------------------------------------------------------------------------------------
-- Framing
----------------------------------------------------------------------------------------------

-- Splits a raw buffer into { type = n, data = payload } entries.
function P.split(raw)
    local messages, pos = {}, 1
    while pos + 3 <= #raw do
        local r = P.reader(raw:sub(pos, pos + 3))
        local length = r:u32()
        if length == 0 or pos + 3 + length > #raw then break end
        messages[#messages + 1] = {
            type = raw:byte(pos + 4),
            data = raw:sub(pos + 5, pos + 3 + length),
        }
        pos = pos + 4 + length
    end
    return messages
end

----------------------------------------------------------------------------------------------
-- Requests (messages that need a response)
----------------------------------------------------------------------------------------------

local function simpleCard(r)
    return { code = r:u32(), controller = r:u8(), location = r:u8(), sequence = r:u32() }
end

local function seqByteCard(r)
    return { code = r:u32(), controller = r:u8(), location = r:u8(), sequence = r:u8() }
end

local function effectCard(r)
    local c = simpleCard(r)
    c.desc = r:u64()
    c.mode = r:u8()
    return c
end

local function locCard(r)
    local code = r:u32()
    local loc = r:loc()
    return {
        code = code, controller = loc.controller, location = loc.location,
        sequence = loc.sequence, position = loc.position,
    }
end

local REQUESTS = {}

REQUESTS[MSG.SELECT_IDLECMD] = function(r)
    local q = { kind = "idle", player = r:u8() }
    q.summon = list(r, r:u32(), simpleCard)
    q.spsummon = list(r, r:u32(), simpleCard)
    q.reposition = list(r, r:u32(), seqByteCard)
    q.mset = list(r, r:u32(), simpleCard)
    q.sset = list(r, r:u32(), simpleCard)
    q.activate = list(r, r:u32(), effectCard)
    q.toBattle = r:u8() ~= 0
    q.toEnd = r:u8() ~= 0
    q.canShuffle = r:u8() ~= 0
    return q
end

REQUESTS[MSG.SELECT_BATTLECMD] = function(r)
    local q = { kind = "battle", player = r:u8() }
    q.activate = list(r, r:u32(), effectCard)
    q.attack = list(r, r:u32(), function(rr)
        local c = seqByteCard(rr)
        c.direct = rr:u8() ~= 0
        return c
    end)
    q.toMain2 = r:u8() ~= 0
    q.toEnd = r:u8() ~= 0
    return q
end

REQUESTS[MSG.SELECT_EFFECTYN] = function(r)
    local q = { kind = "effectyn", player = r:u8() }
    q.code = r:u32()
    q.loc = r:loc()
    q.desc = r:u64()
    return q
end

REQUESTS[MSG.SELECT_YESNO] = function(r)
    return { kind = "yesno", player = r:u8(), desc = r:u64() }
end

REQUESTS[MSG.SELECT_OPTION] = function(r)
    local q = { kind = "option", player = r:u8() }
    q.options = list(r, r:u8(), function(rr) return rr:u64() end)
    return q
end

REQUESTS[MSG.SELECT_CARD] = function(r)
    local q = { kind = "card", player = r:u8(), cancelable = r:u8() ~= 0 }
    q.min, q.max = r:u32(), r:u32()
    q.cards = list(r, r:u32(), locCard)
    return q
end

REQUESTS[MSG.SELECT_UNSELECT_CARD] = function(r)
    local q = { kind = "unselect", player = r:u8() }
    q.finishable = r:u8() ~= 0
    q.cancelable = r:u8() ~= 0
    q.min, q.max = r:u32(), r:u32()
    q.cards = list(r, r:u32(), locCard)
    q.selected = list(r, r:u32(), locCard)
    return q
end

REQUESTS[MSG.SELECT_CHAIN] = function(r)
    local q = { kind = "chain", player = r:u8() }
    q.specialCount = r:u8()
    q.forced = r:u8() ~= 0
    q.hintTiming = r:u32()
    q.hintTimingOpponent = r:u32()
    q.chains = list(r, r:u32(), function(rr)
        local c = locCard(rr)
        c.desc = rr:u64()
        c.mode = rr:u8()
        return c
    end)
    return q
end

local function placeRequest(kind)
    return function(r)
        return { kind = kind, player = r:u8(), count = r:u8(), flag = r:u32() }
    end
end
REQUESTS[MSG.SELECT_PLACE] = placeRequest("place")
REQUESTS[MSG.SELECT_DISFIELD] = placeRequest("disfield")

REQUESTS[MSG.SELECT_POSITION] = function(r)
    return { kind = "position", player = r:u8(), code = r:u32(), positions = r:u8() }
end

REQUESTS[MSG.SELECT_TRIBUTE] = function(r)
    local q = { kind = "tribute", player = r:u8(), cancelable = r:u8() ~= 0 }
    q.min, q.max = r:u32(), r:u32()
    q.cards = list(r, r:u32(), function(rr)
        local c = simpleCard(rr)
        c.releaseParam = rr:u8()
        return c
    end)
    return q
end

REQUESTS[MSG.SELECT_COUNTER] = function(r)
    local q = { kind = "counter", player = r:u8(), counterType = r:u16(), count = r:u16() }
    q.cards = list(r, r:u32(), function(rr)
        return {
            code = rr:u32(), controller = rr:u8(), location = rr:u8(),
            sequence = rr:u8(), counters = rr:u16(),
        }
    end)
    return q
end

REQUESTS[MSG.SELECT_SUM] = function(r)
    local q = { kind = "sum", player = r:u8() }
    q.exact = r:u8() == 0 -- 0: sum must hit `acc` exactly, 1: reach at least `acc`
    q.acc = r:u32()
    q.min, q.max = r:u32(), r:u32()
    local function sumCard(rr)
        local c = locCard(rr)
        c.param = rr:u32()
        return c
    end
    q.mustSelect = list(r, r:u32(), sumCard)
    q.cards = list(r, r:u32(), sumCard)
    return q
end

local function sortRequest(kind)
    return function(r)
        local q = { kind = kind, player = r:u8() }
        q.cards = list(r, r:u32(), function(rr)
            return { code = rr:u32(), controller = rr:u8(), location = rr:u32(), sequence = rr:u32() }
        end)
        return q
    end
end
REQUESTS[MSG.SORT_CARD] = sortRequest("sort")
REQUESTS[MSG.SORT_CHAIN] = sortRequest("sortchain")

REQUESTS[MSG.ANNOUNCE_RACE] = function(r)
    return { kind = "race", player = r:u8(), count = r:u8(), available = r:u64() }
end

REQUESTS[MSG.ANNOUNCE_ATTRIB] = function(r)
    return { kind = "attribute", player = r:u8(), count = r:u8(), available = r:u32() }
end

REQUESTS[MSG.ANNOUNCE_NUMBER] = function(r)
    local q = { kind = "number", player = r:u8() }
    q.options = list(r, r:u8(), function(rr) return rr:u64() end)
    return q
end

REQUESTS[MSG.ANNOUNCE_CARD] = function(r)
    local q = { kind = "announce", player = r:u8() }
    q.opcodes = list(r, r:u8(), function(rr) return rr:u64() end)
    return q
end

REQUESTS[MSG.ROCK_PAPER_SCISSORS] = function(r)
    return { kind = "rps", player = r:u8() }
end

function P.isRequest(msgType)
    return REQUESTS[msgType] ~= nil
end

-- Decodes a request message ({type, data}); returns nil if it is not a request.
function P.decodeRequest(message)
    local decoder = REQUESTS[message.type]
    if not decoder then return nil end
    local request = decoder(P.reader(message.data))
    request.msgType = message.type
    return request
end

----------------------------------------------------------------------------------------------
-- Events (informational messages)
----------------------------------------------------------------------------------------------

local EVENTS = {}

EVENTS[MSG.HINT] = function(r) return { hintType = r:u8(), player = r:u8(), data = r:u64() } end
EVENTS[MSG.WIN] = function(r) return { player = r:u8(), reason = r:u8() } end
EVENTS[MSG.NEW_TURN] = function(r) return { player = r:u8() } end
EVENTS[MSG.NEW_PHASE] = function(r) return { phase = r:u16() } end

EVENTS[MSG.DRAW] = function(r)
    local e = { player = r:u8() }
    e.cards = list(r, r:u32(), function(rr) return { code = rr:u32(), position = rr:u32() } end)
    return e
end

for _, id in ipairs({ MSG.DAMAGE, MSG.RECOVER, MSG.PAY_LPCOST }) do
    EVENTS[id] = function(r) return { player = r:u8(), amount = r:u32() } end
end
EVENTS[MSG.LPUPDATE] = function(r) return { player = r:u8(), lp = r:u32() } end

EVENTS[MSG.MOVE] = function(r)
    return { code = r:u32(), from = r:loc(), to = r:loc(), reason = r:u32() }
end

EVENTS[MSG.POS_CHANGE] = function(r)
    return {
        code = r:u32(), controller = r:u8(), location = r:u8(), sequence = r:u8(),
        previousPosition = r:u8(), position = r:u8(),
    }
end

for _, id in ipairs({ MSG.SET, MSG.SUMMONING, MSG.SPSUMMONING, MSG.FLIPSUMMONING }) do
    EVENTS[id] = function(r) return { code = r:u32(), loc = r:loc() } end
end

EVENTS[MSG.CHAINING] = function(r)
    return {
        code = r:u32(), loc = r:loc(), triggerController = r:u8(), triggerLocation = r:u8(),
        triggerSequence = r:u32(), desc = r:u64(), chainCount = r:u32(),
    }
end

for _, id in ipairs({ MSG.CHAINED, MSG.CHAIN_SOLVING, MSG.CHAIN_SOLVED, MSG.CHAIN_NEGATED, MSG.CHAIN_DISABLED }) do
    EVENTS[id] = function(r) return { chain = r:u8() } end
end

EVENTS[MSG.ATTACK] = function(r) return { attacker = r:loc(), target = r:loc() } end

EVENTS[MSG.BATTLE] = function(r)
    local e = { attacker = r:loc() }
    e.attackerAtk, e.attackerDef, e.attackerDestroyed = r:u32(), r:u32(), r:u8() ~= 0
    e.target = r:loc()
    e.targetAtk, e.targetDef, e.targetDestroyed = r:u32(), r:u32(), r:u8() ~= 0
    return e
end

EVENTS[MSG.CONFIRM_CARDS] = function(r)
    local e = { player = r:u8() }
    e.cards = list(r, r:u32(), simpleCard)
    return e
end

EVENTS[MSG.TOSS_COIN] = function(r)
    local e = { player = r:u8() }
    e.results = list(r, r:u8(), function(rr) return rr:u8() end)
    return e
end

EVENTS[MSG.TOSS_DICE] = function(r)
    local e = { player = r:u8() }
    e.results = list(r, r:u8(), function(rr) return rr:u8() end)
    return e
end

EVENTS[MSG.HAND_RES] = function(r)
    local v = r:u8()
    return { hand0 = bit.band(v, 3), hand1 = bit.band(bit.rshift(v, 2), 3) }
end

-- Decodes an informational message into { name = "...", ...fields }. Unknown messages keep `raw`.
function P.decodeEvent(message)
    local name = NAMES[message.type] or ("MSG_" .. message.type)
    local decoder = EVENTS[message.type]
    local ok, event = false, nil
    if decoder then ok, event = pcall(decoder, P.reader(message.data)) end
    if not ok then event = { raw = message.data } end
    event.name = name
    event.msgType = message.type
    return event
end

----------------------------------------------------------------------------------------------
-- Query buffers (OCG_DuelQueryLocation / OCG_DuelQueryField)
----------------------------------------------------------------------------------------------

local Q = C.QUERY

-- Decodes the tagged fields of one card; returns a table, or nil for an empty zone.
local function readQueryCard(r)
    local size = r:u16()
    if size == 0 then return nil end
    local card = { counters = {}, overlay = {} }
    while true do
        local flag = r:u32()
        if flag == Q.END then break end
        local payload = size - 4
        local nextPos = r.pos + payload
        if flag == Q.CODE then card.code = r:u32()
        elseif flag == Q.POSITION then card.position = r:u32()
        elseif flag == Q.ALIAS then card.alias = r:u32()
        elseif flag == Q.TYPE then card.type = r:u32()
        elseif flag == Q.LEVEL then card.level = r:u32()
        elseif flag == Q.RANK then card.rank = r:u32()
        elseif flag == Q.ATTRIBUTE then card.attribute = r:u32()
        elseif flag == Q.RACE then card.race = r:u64()
        elseif flag == Q.ATTACK then card.attack = r:i32()
        elseif flag == Q.DEFENSE then card.defense = r:i32()
        elseif flag == Q.BASE_ATTACK then card.baseAttack = r:i32()
        elseif flag == Q.BASE_DEFENSE then card.baseDefense = r:i32()
        elseif flag == Q.REASON then card.reason = r:u32()
        elseif flag == Q.OVERLAY_CARD then
            local n = r:u32()
            for i = 1, n do card.overlay[i] = r:u32() end
        elseif flag == Q.COUNTERS then
            local n = r:u32()
            for i = 1, n do
                local v = r:u32()
                card.counters[#card.counters + 1] = { type = v % 65536, count = math.floor(v / 65536) }
            end
        elseif flag == Q.OWNER then card.owner = r:u8()
        elseif flag == Q.STATUS then card.status = r:u32()
        elseif flag == Q.IS_PUBLIC then card.isPublic = r:u8() ~= 0
        elseif flag == Q.LSCALE then card.lscale = r:u32()
        elseif flag == Q.RSCALE then card.rscale = r:u32()
        elseif flag == Q.LINK then card.link = r:u32(); card.linkMarker = r:u32()
        elseif flag == Q.IS_HIDDEN then card.isHidden = r:u8() ~= 0
        end
        r.pos = nextPos -- the size prefix lets us skip any field we do not know
        size = r:u16()
    end
    return card
end

-- Returns an array indexed from 1 in zone order; empty zones are `false`.
function P.decodeLocationQuery(buffer)
    local cards = {}
    if #buffer < 4 then return cards end
    local r = P.reader(buffer)
    r:skip(4)
    while r:remaining() >= 2 do
        local card = readQueryCard(r)
        cards[#cards + 1] = card or false
    end
    return cards
end

-- Returns { players = { [0] = {lp, counts = {deck, hand, grave, banished, extra}}, [1] = ... }, chain = {...} }
function P.decodeFieldQuery(buffer)
    local r = P.reader(buffer)
    local field = { options = r:u32(), players = {}, chain = {} }
    for p = 0, 1 do
        local player = { lp = r:i32(), mzone = {}, szone = {} }
        for i = 1, 7 do
            local used = r:u8() ~= 0
            player.mzone[i] = used and { position = r:u8(), materials = r:u32() } or false
        end
        for i = 1, 8 do
            local used = r:u8() ~= 0
            player.szone[i] = used and { position = r:u8(), materials = r:u32() } or false
        end
        player.counts = {
            deck = r:u32(), hand = r:u32(), grave = r:u32(),
            banished = r:u32(), extra = r:u32(), pendulumExtra = r:u32(),
        }
        field.players[p] = player
    end
    local chainCount = r:u32()
    for i = 1, chainCount do
        field.chain[i] = {
            code = r:u32(), loc = r:loc(), triggerController = r:u8(),
            triggerLocation = r:u8(), triggerSequence = r:u32(), desc = r:u64(),
        }
    end
    return field
end

return P
