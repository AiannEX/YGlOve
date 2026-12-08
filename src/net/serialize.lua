-- Safe serializer for network messages: plain tables, strings, numbers and booleans only.
-- The decoder never executes remote data (no load/loadstring) and enforces size limits.
local serialize = {}

local MAX_DEPTH = 32
local MAX_ITEMS = 500000

-- Appends the text form of a value to `out`. value: nil/boolean/number/string/table; out: array of string pieces; depth: current table nesting.
local function encode(value, out, depth)
    local valueType = type(value)
    if valueType == "nil" then
        out[#out + 1] = "n"
    elseif valueType == "boolean" then
        out[#out + 1] = value and "T" or "F"
    elseif valueType == "number" then
        if value == math.floor(value) and value > -2 ^ 53 and value < 2 ^ 53 then
            out[#out + 1] = ("i%d;"):format(value)
        else
            out[#out + 1] = ("d%.17g;"):format(value)
        end
    elseif valueType == "string" then
        out[#out + 1] = ("s%d:"):format(#value)
        out[#out + 1] = value
    elseif valueType == "table" then
        if depth > MAX_DEPTH then error("table nesting too deep", 0) end
        out[#out + 1] = "{"
        for key, value in pairs(value) do
            encode(key, out, depth + 1)
            encode(value, out, depth + 1)
        end
        out[#out + 1] = "}"
    else
        error("cannot serialize a " .. valueType, 0)
    end
end

-- Converts a Lua value (nested tables of plain values) into a string for the network. value: the value to send.
function serialize.encode(value)
    local out = {}
    encode(value, out, 0)
    return table.concat(out)
end

-- Reads one value from text. text: the text; pos: where to start; depth: current nesting; budget: how many more values may be read. Returns value, next position.
local function decode(text, pos, depth, budget)
    if depth > MAX_DEPTH then error("table nesting too deep", 0) end
    local tag = text:sub(pos, pos)
    if tag == "n" then return nil, pos + 1 end
    if tag == "T" then return true, pos + 1 end
    if tag == "F" then return false, pos + 1 end
    if tag == "i" or tag == "d" then
        local stop = text:find(";", pos + 1, true)
        if not stop or stop - pos > 40 then error("bad number", 0) end
        local number = tonumber(text:sub(pos + 1, stop - 1))
        if not number then error("bad number", 0) end
        return number, stop + 1
    end
    if tag == "s" then
        local colon = text:find(":", pos + 1, true)
        if not colon or colon - pos > 12 then error("bad string header", 0) end
        local length = tonumber(text:sub(pos + 1, colon - 1))
        if not length or length < 0 or colon + length > #text then error("bad string length", 0) end
        return text:sub(colon + 1, colon + length), colon + length + 1
    end
    if tag == "{" then
        local result = {}
        pos = pos + 1
        while text:sub(pos, pos) ~= "}" do
            if pos > #text then error("unterminated table", 0) end
            budget.items = budget.items + 1
            if budget.items > MAX_ITEMS then error("too many items", 0) end
            local key, value
            key, pos = decode(text, pos, depth + 1, budget)
            value, pos = decode(text, pos, depth + 1, budget)
            if key == nil then error("nil key", 0) end
            ---@diagnostic disable-next-line: need-check-nil
            result[key] = value
        end
        return result, pos + 1
    end
    error("bad tag at " .. pos, 0)
end

-- Returns the decoded value, or nil and an error message.
function serialize.decode(text)
    local ok, value, pos = pcall(decode, text, 1, 0, { items = 0 })
    if not ok then return nil, value end
    if pos ~= #text + 1 then return nil, "trailing data" end
    return value
end

return serialize
