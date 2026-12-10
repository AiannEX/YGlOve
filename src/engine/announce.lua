-- Evaluates the opcode filters ocgcore sends with ANNOUNCE_CARD, so a UI can list only
-- the cards the player is actually allowed to declare.
local bit = require("bit")
local Constants = require("src.engine.constants")

local announce = {}

local TWO32 = 4294967296

-- Splits a 64-bit number into its low and high 32-bit halves. number: the 64-bit value; returns low, high.
local function split(number) return number % TWO32, math.floor(number / TWO32) end

-- Applies a 32-bit bit operation to two 64-bit numbers. fn: bit.band/bor/bxor; first, second: the operands; returns the 64-bit result.
local function bitwise(fn, first, second)
    local firstLow, firstHigh = split(first)
    local secondLow, secondHigh = split(second)
    return (fn(firstLow, secondLow) % TWO32) + (fn(firstHigh, secondHigh) % TWO32) * TWO32
end

-- 64-bit AND. first, second: the operands.
local band = function(first, second) return bitwise(bit.band, first, second) end

-- Opcode id = high 32 bits of the 64-bit opcode (all opcodes have 0x40000000 set).
local OPCODE_NAMES = {
    [0x40000000] = "add", [0x40000001] = "sub", [0x40000002] = "mul", [0x40000003] = "div",
    [0x40000004] = "and", [0x40000005] = "or", [0x40000006] = "neg", [0x40000007] = "not",
    [0x40000008] = "band", [0x40000009] = "bor", [0x40000010] = "bnot", [0x40000011] = "bxor",
    [0x40000012] = "lshift", [0x40000013] = "rshift", [0x40000014] = "aliases", [0x40000015] = "tokens",
    [0x40000100] = "iscode", [0x40000101] = "issetcard", [0x40000102] = "istype",
    [0x40000103] = "israce", [0x40000104] = "isattribute", [0x40000105] = "getcode",
    [0x40000107] = "gettype", [0x40000108] = "getrace", [0x40000109] = "getattribute",
}

local MARINE_DOLPHIN, TWINKLE_MOSS = 78734254, 13857930

-- Converts a boolean to 1 or 0. value: any value (truthy = 1).
local function b2n(value) return value and 1 or 0 end

-- card: db card table; opcodes: array of u64 numbers from the request.
function announce.isDeclarable(card, opcodes)
    local stack = {}
    local aliases, tokens = false, false

    -- Removes and returns the top value of the opcode stack.
    local function pop() return table.remove(stack) end
    -- Pushes a value on the opcode stack. value: the value.
    local function push(value) stack[#stack + 1] = value end

    for _, value in ipairs(opcodes) do
        local name = value >= 2 ^ 62 and OPCODE_NAMES[math.floor(value / TWO32)] or nil
        if not name then
            push(value)
        elseif name == "aliases" then aliases = true
        elseif name == "tokens" then tokens = true
        elseif name == "getcode" then push(card.code)
        elseif name == "gettype" then push(card.type)
        elseif name == "getrace" then push(card.race)
        elseif name == "getattribute" then push(card.attribute)
        elseif name == "iscode" then if #stack >= 1 then push(b2n(pop() == card.code)) end
        elseif name == "istype" then if #stack >= 1 then push(b2n(band(pop(), card.type) ~= 0)) end
        elseif name == "israce" then if #stack >= 1 then push(b2n(band(pop(), card.race) ~= 0)) end
        elseif name == "isattribute" then if #stack >= 1 then push(b2n(band(pop(), card.attribute) ~= 0)) end
        elseif name == "issetcard" then
            if #stack >= 1 then
                local wanted = pop()
                local base, sub = bit.band(wanted, 0xfff), bit.band(wanted, 0xf000)
                local found = false
                for _, setcode in ipairs(card.setcodes) do
                    if bit.band(setcode, 0xfff) == base and bit.band(setcode, 0xf000, sub) == sub then
                        found = true
                        break
                    end
                end
                push(b2n(found))
            end
        elseif name == "neg" or name == "not" or name == "bnot" then
            if #stack >= 1 then
                local value = pop()
                if name == "neg" then push(-value) elseif name == "not" then push(b2n(value == 0)) else push(-value - 1) end
            end
        elseif #stack >= 2 then
            local rhs, lhs = pop(), pop()
            if name == "add" then push(lhs + rhs)
            elseif name == "sub" then push(lhs - rhs)
            elseif name == "mul" then push(lhs * rhs)
            elseif name == "div" then push(rhs ~= 0 and math.floor(lhs / rhs) or 0)
            elseif name == "and" then push(b2n(lhs ~= 0 and rhs ~= 0))
            elseif name == "or" then push(b2n(lhs ~= 0 or rhs ~= 0))
            elseif name == "band" then push(band(lhs, rhs))
            elseif name == "bor" then push(bitwise(bit.bor, lhs, rhs))
            elseif name == "bxor" then push(bitwise(bit.bxor, lhs, rhs))
            elseif name == "lshift" then push(lhs * 2 ^ rhs)
            elseif name == "rshift" then push(math.floor(lhs / 2 ^ rhs))
            end
        end
    end

    if #stack ~= 1 or stack[1] == 0 then return false end
    if card.code == MARINE_DOLPHIN or card.code == TWINKLE_MOSS then return true end

    local isToken = band(card.type, Constants.TYPE.MONSTER + Constants.TYPE.TOKEN) == Constants.TYPE.MONSTER + Constants.TYPE.TOKEN
    return (aliases or card.alias == 0) and (tokens or not isToken)
end

return announce
