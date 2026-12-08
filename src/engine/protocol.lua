-- Decoding of ocgcore messages and encoding of responses. Pure Lua (no FFI, no LÖVE).
-- Message framing: each message is [u32 length][u8 type][payload]; length includes the type byte.
-- Selection requests decode to tables with a `kind` field (see Protocol.decodeRequest);
-- everything else decodes to events with a `name` field (see Protocol.decodeEvent).
local bit = require("bit")
local Constants = require("src.engine.constants")

---@class ProtocolModule
---@field u8 fun(value: integer): ResponseBytes
---@field u16 fun(value: integer): ResponseBytes
---@field u32 fun(value: integer): ResponseBytes
---@field i32 fun(value: integer): ResponseBytes
---@field u64 fun(value: integer): ResponseBytes
local Protocol = {}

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
Protocol.MSG = MSG

local NAMES = {}
for name, id in pairs(MSG) do NAMES[id] = "MSG_" .. name end
Protocol.NAMES = NAMES

Protocol.HINT = {
    EVENT = 1, MESSAGE = 2, SELECTMSG = 3, OPSELECTED = 4, EFFECT = 5, RACE = 6,
    ATTRIB = 7, CODE = 8, NUMBER = 9, CARD = 10, ZONE = 11,
}

----------------------------------------------------------------------------------------------
-- Reader
----------------------------------------------------------------------------------------------

local Reader = {}
Reader.__index = Reader

-- Creates a reader over a binary message from the core. data: the message bytes.
function Protocol.reader(data)
    return setmetatable({ s = data, pos = 1 }, Reader)
end

-- Reads an unsigned 8-bit number.
function Reader:u8()
    local value = self.s:byte(self.pos)
    if not value then error("truncated message", 0) end
    self.pos = self.pos + 1
    return value
end

-- Reads an unsigned 16-bit number (little endian).
function Reader:u16()
    local low, high = self:u8(), self:u8()
    return low + high * 256
end

-- Reads an unsigned 32-bit number (little endian).
function Reader:u32()
    local byte1, byte2, byte3, byte4 = self:u8(), self:u8(), self:u8(), self:u8()
    return byte1 + byte2 * 256 + byte3 * 65536 + byte4 * 16777216
end

-- Reads a signed 32-bit number.
function Reader:i32()
    local value = self:u32()
    if value >= 2147483648 then value = value - 4294967296 end
    return value
end

-- Reads an unsigned 64-bit number (as a Lua number).
function Reader:u64()
    local lo = self:u32()
    local hi = self:u32()
    return lo + hi * 4294967296
end

-- Skips bytes. count: how many.
function Reader:skip(count) self.pos = self.pos + count end

-- Number of bytes left to read.
function Reader:remaining() return #self.s - self.pos + 1 end

-- loc_info: controller(u8) location(u8) sequence(u32) position(u32)
function Reader:loc()
    local controller, location = self:u8(), self:u8()
    local sequence, position = self:u32(), self:u32()
    return { controller = controller, location = location, sequence = sequence, position = position }
end

-- Shorthand for the 6-byte "code + controller/location/sequence(u8)" form some messages use.
local function list(reader, count, fn)
    local out = {}
    for i = 1, count do out[i] = fn(reader, i) end
    return out
end

----------------------------------------------------------------------------------------------
-- Writer (responses)
----------------------------------------------------------------------------------------------

-- Little-endian bytes of a number. value: integer; bytes: how many bytes to write.
local function littleEndian(value, bytes)
    value = value % (2 ^ (8 * bytes))
    local out = {}
    for i = 1, bytes do
        out[i] = string.char(value % 256)
        value = math.floor(value / 256)
    end
    return table.concat(out)
end

-- Encodes an unsigned 8-bit response. value: number.
Protocol.u8 = function(value) return littleEndian(value, 1) end
-- Encodes an unsigned 16-bit response. value: number.
Protocol.u16 = function(value) return littleEndian(value, 2) end
-- Encodes an unsigned 32-bit response. value: number.
Protocol.u32 = function(value) return littleEndian(value, 4) end
Protocol.i32 = Protocol.u32
-- Encodes an unsigned 64-bit response. value: number (e.g. a race mask).
Protocol.u64 = function(value)
    return littleEndian(value % 4294967296, 4) .. littleEndian(math.floor(value / 4294967296), 4)
end

-- Response builders ----------------------------------------------------------------------

--- Idle/battle commands: low 16 bits = category, high 16 bits = index.
---@param category integer A Constants.CMD.IDLE / Constants.CMD.BATTLE value
---@param index? integer 0-based position in the request's list for that command
---@return ResponseBytes
function Protocol.command(category, index)
    return Protocol.i32(category + (index or 0) * 65536)
end

--- Encodes a signed integer response (choices, yes/no). count: number.
---@param count integer
---@return ResponseBytes
function Protocol.integer(count) return Protocol.i32(count) end

--- SELECT_CARD / SELECT_TRIBUTE / SELECT_SUM: array of 0-based indices, or nil to cancel.
---@param indices integer[]|nil 0-based indices into request.cards; nil cancels
---@return ResponseBytes
function Protocol.cards(indices)
    if not indices then return Protocol.i32(-1) end
    local out = { Protocol.i32(0), Protocol.u32(#indices) }
    for _, index in ipairs(indices) do out[#out + 1] = Protocol.u32(index) end
    return table.concat(out)
end

--- SELECT_UNSELECT_CARD: pick a single entry (0-based, selectable first then unselectable) or finish.
---@param index integer|nil 0-based; nil finishes
---@return ResponseBytes
function Protocol.unselect(index)
    if not index then return Protocol.i32(-1) end
    return Protocol.i32(1) .. Protocol.i32(index)
end

--- SELECT_PLACE / SELECT_DISFIELD: array of { player, location, sequence }.
---@param places {player: PlayerIndex, location: integer, sequence: integer}[]
---@return ResponseBytes
function Protocol.places(places)
    local out = {}
    for _, place in ipairs(places) do
        out[#out + 1] = string.char(place.player, place.location, place.sequence)
    end
    return table.concat(out)
end

--- SELECT_COUNTER: one int16 per card.
---@param counts integer[] One count per card of the request
---@return ResponseBytes
function Protocol.counters(counts)
    local out = {}
    for i, count in ipairs(counts) do out[i] = Protocol.u16(count) end
    return table.concat(out)
end

--- SORT_CARD / SORT_CHAIN: array of 0-based indices, or nil for the default order.
---@param indices integer[]|nil 0-based; nil keeps the default order
---@return ResponseBytes
function Protocol.order(indices)
    if not indices then return string.char(255) end
    local out = {}
    for i, index in ipairs(indices) do out[i] = string.char(index) end
    return table.concat(out)
end

----------------------------------------------------------------------------------------------
-- Framing
----------------------------------------------------------------------------------------------

-- Splits a raw buffer into { type = count, data = payload } entries.
function Protocol.split(raw)
    local messages, pos = {}, 1
    while pos + 3 <= #raw do
        local reader = Protocol.reader(raw:sub(pos, pos + 3))
        local length = reader:u32()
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

-- Reads a card entry: code, controller, location, sequence (32-bit). reader: the message reader.
local function simpleCard(reader)
    return { code = reader:u32(), controller = reader:u8(), location = reader:u8(), sequence = reader:u32() }
end

-- Reads a card entry whose sequence is one byte. reader: the message reader.
local function seqByteCard(reader)
    return { code = reader:u32(), controller = reader:u8(), location = reader:u8(), sequence = reader:u8() }
end

-- Reads a card entry that also has the effect description and mode (chain / activation choices). reader: the message reader.
local function effectCard(reader)
    local card = simpleCard(reader)
    card.desc = reader:u64()
    card.mode = reader:u8()
    return card
end

-- Reads a card entry written as code + location info. reader: the message reader.
local function locCard(reader)
    local code = reader:u32()
    local loc = reader:loc()
    return {
        code = code, controller = loc.controller, location = loc.location,
        sequence = loc.sequence, position = loc.position,
    }
end

local REQUESTS = {}

-- Decodes SELECT_IDLECMD (the Main Phase action menu): summonable, special-summonable, repositionable, settable and activatable cards plus phase-change flags.
REQUESTS[MSG.SELECT_IDLECMD] = function(reader)
    local request = { kind = "idle", player = reader:u8() }
    request.summon = list(reader, reader:u32(), simpleCard)
    request.spsummon = list(reader, reader:u32(), simpleCard)
    request.reposition = list(reader, reader:u32(), seqByteCard)
    request.mset = list(reader, reader:u32(), simpleCard)
    request.sset = list(reader, reader:u32(), simpleCard)
    request.activate = list(reader, reader:u32(), effectCard)
    request.toBattle = reader:u8() ~= 0
    request.toEnd = reader:u8() ~= 0
    request.canShuffle = reader:u8() ~= 0
    return request
end

-- Decodes SELECT_BATTLECMD: cards that can activate effects, cards that can attack, and whether Main Phase 2 / End Phase can be entered.
REQUESTS[MSG.SELECT_BATTLECMD] = function(reader)
    local request = { kind = "battle", player = reader:u8() }
    request.activate = list(reader, reader:u32(), effectCard)
    -- Row reader for an attacker: card location plus whether it can attack directly. rowReader: the message reader.
    request.attack = list(reader, reader:u32(), function(rowReader)
        local card = seqByteCard(rowReader)
        card.direct = rowReader:u8() ~= 0
        return card
    end)
    request.toMain2 = reader:u8() ~= 0
    request.toEnd = reader:u8() ~= 0
    return request
end

-- Decodes SELECT_EFFECTYN: asks whether to activate an effect of a card (code, location, description).
REQUESTS[MSG.SELECT_EFFECTYN] = function(reader)
    local request = { kind = "effectyn", player = reader:u8() }
    request.code = reader:u32()
    request.loc = reader:loc()
    request.desc = reader:u64()
    return request
end

-- Decodes SELECT_YESNO: a plain yes/no question identified by a description id.
REQUESTS[MSG.SELECT_YESNO] = function(reader)
    return { kind = "yesno", player = reader:u8(), desc = reader:u64() }
end

-- Decodes SELECT_OPTION: a list of description ids to choose one from.
REQUESTS[MSG.SELECT_OPTION] = function(reader)
    local request = { kind = "option", player = reader:u8() }
    -- Row reader for a list of 64-bit values. rowReader: the message reader.
    request.options = list(reader, reader:u8(), function(rowReader) return rowReader:u64() end)
    return request
end

-- Decodes SELECT_CARD: choose min..max cards from a list (optionally cancelable).
REQUESTS[MSG.SELECT_CARD] = function(reader)
    local request = { kind = "card", player = reader:u8(), cancelable = reader:u8() ~= 0 }
    request.min, request.max = reader:u32(), reader:u32()
    request.cards = list(reader, reader:u32(), locCard)
    return request
end

-- Decodes SELECT_UNSELECT_CARD: step-wise card selection with selectable and already-selected lists.
REQUESTS[MSG.SELECT_UNSELECT_CARD] = function(reader)
    local request = { kind = "unselect", player = reader:u8() }
    request.finishable = reader:u8() ~= 0
    request.cancelable = reader:u8() ~= 0
    request.min, request.max = reader:u32(), reader:u32()
    request.cards = list(reader, reader:u32(), locCard)
    request.selected = list(reader, reader:u32(), locCard)
    return request
end

-- Decodes SELECT_CHAIN: the chain-window prompt listing cards that can respond, plus forced-chain info.
REQUESTS[MSG.SELECT_CHAIN] = function(reader)
    local request = { kind = "chain", player = reader:u8() }
    request.specialCount = reader:u8()
    request.forced = reader:u8() ~= 0
    request.hintTiming = reader:u32()
    request.hintTimingOpponent = reader:u32()
    -- Row reader for a chainable card: location, effect description id and flags. rowReader: the message reader.
    request.chains = list(reader, reader:u32(), function(rowReader)
        local card = locCard(rowReader)
        card.desc = rowReader:u64()
        card.mode = rowReader:u8()
        return card
    end)
    return request
end

-- Makes a reader function for a zone-selection request. kind: request name stored in the result.
local function placeRequest(kind)
    -- Returned reader decodes a zone-selection request (player, count, zone bitmask). reader: the message reader.
    return function(reader)
        return { kind = kind, player = reader:u8(), count = reader:u8(), flag = reader:u32() }
    end
end
REQUESTS[MSG.SELECT_PLACE] = placeRequest("place")
REQUESTS[MSG.SELECT_DISFIELD] = placeRequest("disfield")

-- Decodes SELECT_POSITION: which battle positions a card may be summoned in (bitmask).
REQUESTS[MSG.SELECT_POSITION] = function(reader)
    return { kind = "position", player = reader:u8(), code = reader:u32(), positions = reader:u8() }
end

-- Decodes SELECT_TRIBUTE: choose tributes (min..max) with each card's release value.
REQUESTS[MSG.SELECT_TRIBUTE] = function(reader)
    local request = { kind = "tribute", player = reader:u8(), cancelable = reader:u8() ~= 0 }
    request.min, request.max = reader:u32(), reader:u32()
    -- Row reader for a tribute candidate: card entry plus its release parameter. rowReader: the message reader.
    request.cards = list(reader, reader:u32(), function(rowReader)
        local card = simpleCard(rowReader)
        card.releaseParam = rowReader:u8()
        return card
    end)
    return request
end

-- Decodes SELECT_COUNTER: distribute counters of one type over a list of cards.
REQUESTS[MSG.SELECT_COUNTER] = function(reader)
    local request = { kind = "counter", player = reader:u8(), counterType = reader:u16(), count = reader:u16() }
    -- Row reader for a counter candidate: card location plus how many counters it holds. rowReader: the message reader.
    request.cards = list(reader, reader:u32(), function(rowReader)
        return {
            code = rowReader:u32(), controller = rowReader:u8(), location = rowReader:u8(),
            sequence = rowReader:u8(), counters = rowReader:u16(),
        }
    end)
    return request
end

-- Decodes SELECT_SUM: choose cards whose values add up to a target (exactly or at least).
REQUESTS[MSG.SELECT_SUM] = function(reader)
    local request = { kind = "sum", player = reader:u8() }
    request.exact = reader:u8() == 0 -- 0: sum must hit `acc` exactly, 1: reach at least `acc`
    request.acc = reader:u32()
    request.min, request.max = reader:u32(), reader:u32()
    -- Reads a card of a sum request (location card plus its sum parameter). rowReader: the message reader.
    local function sumCard(rowReader)
        local card = locCard(rowReader)
        card.param = rowReader:u32()
        return card
    end
    request.mustSelect = list(reader, reader:u32(), sumCard)
    request.cards = list(reader, reader:u32(), sumCard)
    return request
end

-- Makes a reader function for a sort-cards request. kind: request name stored in the result.
local function sortRequest(kind)
    -- Returned reader decodes a sort-cards request (order a list of cards). reader: the message reader.
    return function(reader)
        local request = { kind = kind, player = reader:u8() }
        -- Row reader for a card to be sorted: code and full location. rowReader: the message reader.
        request.cards = list(reader, reader:u32(), function(rowReader)
            return { code = rowReader:u32(), controller = rowReader:u8(), location = rowReader:u32(), sequence = rowReader:u32() }
        end)
        return request
    end
end
REQUESTS[MSG.SORT_CARD] = sortRequest("sort")
REQUESTS[MSG.SORT_CHAIN] = sortRequest("sortchain")

-- Decodes ANNOUNCE_RACE: declare one or more monster races from an availability bitmask.
REQUESTS[MSG.ANNOUNCE_RACE] = function(reader)
    return { kind = "race", player = reader:u8(), count = reader:u8(), available = reader:u64() }
end

-- Decodes ANNOUNCE_ATTRIB: declare one or more attributes from an availability bitmask.
REQUESTS[MSG.ANNOUNCE_ATTRIB] = function(reader)
    return { kind = "attribute", player = reader:u8(), count = reader:u8(), available = reader:u32() }
end

-- Decodes ANNOUNCE_NUMBER: pick a number from a list of options.
REQUESTS[MSG.ANNOUNCE_NUMBER] = function(reader)
    local request = { kind = "number", player = reader:u8() }
    -- Row reader for a list of 64-bit values. rowReader: the message reader.
    request.options = list(reader, reader:u8(), function(rowReader) return rowReader:u64() end)
    return request
end

-- Decodes ANNOUNCE_CARD: declare a card name, filtered by an opcode program.
REQUESTS[MSG.ANNOUNCE_CARD] = function(reader)
    local request = { kind = "announce", player = reader:u8() }
    -- Row reader for one opcode of the declare-card filter. rowReader: the message reader.
    request.opcodes = list(reader, reader:u8(), function(rowReader) return rowReader:u64() end)
    return request
end

-- Decodes ROCK_PAPER_SCISSORS: the player must pick a hand.
REQUESTS[MSG.ROCK_PAPER_SCISSORS] = function(reader)
    return { kind = "rps", player = reader:u8() }
end

--- True when a core message is one that needs an answer from the player. msgType: message id.
---@param msgType integer
---@return boolean
function Protocol.isRequest(msgType)
    return REQUESTS[msgType] ~= nil
end

--- Decodes a request message ({type, data}); returns nil if it is not a request.
---@param message {type: integer, data: string}
---@return Request|nil
function Protocol.decodeRequest(message)
    local decoder = REQUESTS[message.type]
    if not decoder then return nil end
    local request = decoder(Protocol.reader(message.data))
    request.msgType = message.type
    return request
end

----------------------------------------------------------------------------------------------
-- Events (informational messages)
----------------------------------------------------------------------------------------------

local EVENTS = {}

-- Decodes MSG_HINT: a hint message (type, player, data).
EVENTS[MSG.HINT] = function(reader) return { hintType = reader:u8(), player = reader:u8(), data = reader:u64() } end
-- Decodes MSG_WIN: the winning player and the reason code.
EVENTS[MSG.WIN] = function(reader) return { player = reader:u8(), reason = reader:u8() } end
-- Decodes MSG_NEW_TURN: the player whose turn starts.
EVENTS[MSG.NEW_TURN] = function(reader) return { player = reader:u8() } end
-- Decodes MSG_NEW_PHASE: the phase that begins.
EVENTS[MSG.NEW_PHASE] = function(reader) return { phase = reader:u16() } end

-- Decodes MSG_DRAW: the drawing player and the list of drawn cards.
EVENTS[MSG.DRAW] = function(reader)
    local event = { player = reader:u8() }
    -- Row reader for a drawn card: code and position. rowReader: the message reader.
    event.cards = list(reader, reader:u32(), function(rowReader) return { code = rowReader:u32(), position = rowReader:u32() } end)
    return event
end

for _, id in ipairs({ MSG.DAMAGE, MSG.RECOVER, MSG.PAY_LPCOST }) do
    -- Decodes damage / recover / pay-LP events: player and amount.
    EVENTS[id] = function(reader) return { player = reader:u8(), amount = reader:u32() } end
end
-- Decodes MSG_LPUPDATE: a player's new life points.
EVENTS[MSG.LPUPDATE] = function(reader) return { player = reader:u8(), lp = reader:u32() } end

-- Decodes MSG_MOVE: a card moving from one location to another with a reason.
EVENTS[MSG.MOVE] = function(reader)
    return { code = reader:u32(), from = reader:loc(), to = reader:loc(), reason = reader:u32() }
end

-- Decodes MSG_POS_CHANGE: a card's battle position changing.
EVENTS[MSG.POS_CHANGE] = function(reader)
    return {
        code = reader:u32(), controller = reader:u8(), location = reader:u8(), sequence = reader:u8(),
        previousPosition = reader:u8(), position = reader:u8(),
    }
end

for _, id in ipairs({ MSG.SET, MSG.SUMMONING, MSG.SPSUMMONING, MSG.FLIPSUMMONING }) do
    -- Decodes set / summoning / special-summoning / flip-summoning events: card code and location.
    EVENTS[id] = function(reader) return { code = reader:u32(), loc = reader:loc() } end
end

-- Decodes MSG_CHAINING: a chain link being added (card, trigger source, description, chain count).
EVENTS[MSG.CHAINING] = function(reader)
    return {
        code = reader:u32(), loc = reader:loc(), triggerController = reader:u8(), triggerLocation = reader:u8(),
        triggerSequence = reader:u32(), desc = reader:u64(), chainCount = reader:u32(),
    }
end

for _, id in ipairs({ MSG.CHAINED, MSG.CHAIN_SOLVING, MSG.CHAIN_SOLVED, MSG.CHAIN_NEGATED, MSG.CHAIN_DISABLED }) do
    -- Decodes chained / solving / solved / negated / disabled events: the chain link number.
    EVENTS[id] = function(reader) return { chain = reader:u8() } end
end

-- Decodes MSG_ATTACK: attacker and target locations.
EVENTS[MSG.ATTACK] = function(reader) return { attacker = reader:loc(), target = reader:loc() } end

-- Decodes MSG_BATTLE: damage-step results for attacker and target.
EVENTS[MSG.BATTLE] = function(reader)
    local event = { attacker = reader:loc() }
    event.attackerAtk, event.attackerDef, event.attackerDestroyed = reader:u32(), reader:u32(), reader:u8() ~= 0
    event.target = reader:loc()
    event.targetAtk, event.targetDef, event.targetDestroyed = reader:u32(), reader:u32(), reader:u8() ~= 0
    return event
end

-- Decodes MSG_CONFIRM_CARDS: cards revealed to a player.
EVENTS[MSG.CONFIRM_CARDS] = function(reader)
    local event = { player = reader:u8() }
    event.cards = list(reader, reader:u32(), simpleCard)
    return event
end

-- Decodes MSG_TOSS_COIN: player and coin results.
EVENTS[MSG.TOSS_COIN] = function(reader)
    local event = { player = reader:u8() }
    -- Row reader for one coin result. rowReader: the message reader.
    event.results = list(reader, reader:u8(), function(rowReader) return rowReader:u8() end)
    return event
end

-- Decodes MSG_TOSS_DICE: player and dice results.
EVENTS[MSG.TOSS_DICE] = function(reader)
    local event = { player = reader:u8() }
    -- Row reader for one die result. rowReader: the message reader.
    event.results = list(reader, reader:u8(), function(rowReader) return rowReader:u8() end)
    return event
end

-- Decodes MSG_HAND_RES: the two players' rock-paper-scissors hands.
EVENTS[MSG.HAND_RES] = function(reader)
    local value = reader:u8()
    return { hand0 = bit.band(value, 3), hand1 = bit.band(bit.rshift(value, 2), 3) }
end

--- Decodes an informational message into { name = "...", ...fields }. Unknown messages keep `raw`.
---@param message {type: integer, data: string}
---@return table event With .name ("MSG_MOVE" ...) and the message's fields
function Protocol.decodeEvent(message)
    local name = NAMES[message.type] or ("MSG_" .. message.type)
    local decoder = EVENTS[message.type]
    local ok, event = false, nil
    if decoder then ok, event = pcall(decoder, Protocol.reader(message.data)) end
    if not ok then event = { raw = message.data } end
    event.name = name
    event.msgType = message.type
    return event
end

----------------------------------------------------------------------------------------------
-- Query buffers (OCG_DuelQueryLocation / OCG_DuelQueryField)
----------------------------------------------------------------------------------------------

local QUERY = Constants.QUERY

-- Decodes the tagged fields of one card; returns a table, or nil for an empty zone.
local function readQueryCard(reader)
    local size = reader:u16()
    if size == 0 then return nil end
    local card = { counters = {}, overlay = {} }
    while true do
        local flag = reader:u32()
        if flag == QUERY.END then break end
        local payload = size - 4
        local nextPos = reader.pos + payload
        if flag == QUERY.CODE then card.code = reader:u32()
        elseif flag == QUERY.POSITION then card.position = reader:u32()
        elseif flag == QUERY.ALIAS then card.alias = reader:u32()
        elseif flag == QUERY.TYPE then card.type = reader:u32()
        elseif flag == QUERY.LEVEL then card.level = reader:u32()
        elseif flag == QUERY.RANK then card.rank = reader:u32()
        elseif flag == QUERY.ATTRIBUTE then card.attribute = reader:u32()
        elseif flag == QUERY.RACE then card.race = reader:u64()
        elseif flag == QUERY.ATTACK then card.attack = reader:i32()
        elseif flag == QUERY.DEFENSE then card.defense = reader:i32()
        elseif flag == QUERY.BASE_ATTACK then card.baseAttack = reader:i32()
        elseif flag == QUERY.BASE_DEFENSE then card.baseDefense = reader:i32()
        elseif flag == QUERY.REASON then card.reason = reader:u32()
        elseif flag == QUERY.OVERLAY_CARD then
            local count = reader:u32()
            for i = 1, count do card.overlay[i] = reader:u32() end
        elseif flag == QUERY.COUNTERS then
            local count = reader:u32()
            for i = 1, count do
                local value = reader:u32()
                card.counters[#card.counters + 1] = { type = value % 65536, count = math.floor(value / 65536) }
            end
        elseif flag == QUERY.OWNER then card.owner = reader:u8()
        elseif flag == QUERY.STATUS then card.status = reader:u32()
        elseif flag == QUERY.IS_PUBLIC then card.isPublic = reader:u8() ~= 0
        elseif flag == QUERY.LSCALE then card.lscale = reader:u32()
        elseif flag == QUERY.RSCALE then card.rscale = reader:u32()
        elseif flag == QUERY.LINK then card.link = reader:u32(); card.linkMarker = reader:u32()
        elseif flag == QUERY.IS_HIDDEN then card.isHidden = reader:u8() ~= 0
        end
        reader.pos = nextPos -- the size prefix lets us skip any field we do not know
        size = reader:u16()
    end
    return card
end

-- Returns an array indexed from 1 in zone order; empty zones are `false`.
function Protocol.decodeLocationQuery(buffer)
    local cards = {}
    if #buffer < 4 then return cards end
    local reader = Protocol.reader(buffer)
    reader:skip(4)
    while reader:remaining() >= 2 do
        local card = readQueryCard(reader)
        cards[#cards + 1] = card or false
    end
    return cards
end

-- Returns { players = { [0] = {lp, counts = {deck, hand, grave, banished, extra}}, [1] = ... }, chain = {...} }
function Protocol.decodeFieldQuery(buffer)
    local reader = Protocol.reader(buffer)
    local field = { options = reader:u32(), players = {}, chain = {} }
    for playerIndex = 0, 1 do
        local player = { lp = reader:i32(), mzone = {}, szone = {} }
        for i = 1, 7 do
            local used = reader:u8() ~= 0
            player.mzone[i] = used and { position = reader:u8(), materials = reader:u32() } or false
        end
        for i = 1, 8 do
            local used = reader:u8() ~= 0
            player.szone[i] = used and { position = reader:u8(), materials = reader:u32() } or false
        end
        player.counts = {
            deck = reader:u32(), hand = reader:u32(), grave = reader:u32(),
            banished = reader:u32(), extra = reader:u32(), pendulumExtra = reader:u32(),
        }
        field.players[playerIndex] = player
    end
    local chainCount = reader:u32()
    for i = 1, chainCount do
        field.chain[i] = {
            code = reader:u32(), loc = reader:loc(), triggerController = reader:u8(),
            triggerLocation = reader:u8(), triggerSequence = reader:u32(), desc = reader:u64(),
        }
    end
    return field
end

return Protocol
