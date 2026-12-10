-- Human-readable text: EDOPro's strings.conf (optional) plus names for common constants.
local Constants = require("src.engine.constants")

---@class TextModule
---@field locationNames table<integer, string> Constants.LOCATION value -> "Hand", "Graveyard" ...
---@field phaseNames table<integer, string> Constants.PHASE value -> "Main Phase 1" ...
---@field attributeNames {[1]: integer, [2]: string}[]
---@field raceNames {[1]: integer, [2]: string}[]
local text = {}

local system = {}
local loaded = false

--- Loads strings.conf (system texts). path: file path, default assets/strings.conf.
---@param path? string Default assets/strings.conf
---@return boolean loaded
function text.load(path)
    path = path or "assets/strings.conf"
    loaded = true
    system = {}
    local contents = love.filesystem.read(path)
    if not contents then return false end
    for line in contents:gmatch("[^\r\n]+") do
        local id, value = line:match("^!system%s+(%d+)%s+(.*)$")
        if id then system[tonumber(id)] = value end
    end
    return true
end

--- System text with an id, or nil. id: number from strings.conf.
---@param id integer
---@return string|nil
function text.system(id)
    if not loaded then text.load() end
    return system[id]
end

-- Card string ids are packed as EDOPro's aux.Stringid builds them: (card code << 20) | string index.
local STRING_ID_SHIFT = 2 ^ 20

--- Resolves an effect/prompt description id. Ids below 2^20 are system strings (strings.conf); larger ones
--- encode (card code << 20 | string index) and point at a card's own strN text.
--- `lookup(code)` must return a card table with a `strings` array (db.getCard).
---@param desc integer|nil Description id (request.activate[i].desc, request.desc ...)
---@param lookup? fun(code: integer): Card|nil Usually ygo.cards.getCard
---@return string|nil
function text.describe(desc, lookup)
    if not desc or desc == 0 then return nil end
    if desc < STRING_ID_SHIFT then return text.system(desc) end
    local code, index = math.floor(desc / STRING_ID_SHIFT), desc % STRING_ID_SHIFT
    local card = lookup and lookup(code)
    local entry = card and card.strings and card.strings[index + 1]
    if entry and entry ~= "" then return entry end
    return nil
end

-- Names of the entries of a table whose bit is set in a value. value: bit mask; names: array of { bit, name }.
local function maskNames(value, names)
    local out = {}
    for _, entry in ipairs(names) do
        if require("bit").band(value, entry[1]) ~= 0 then out[#out + 1] = entry[2] end
    end
    return out
end

text.locationNames = {
    [Constants.LOCATION.DECK] = "Deck", [Constants.LOCATION.HAND] = "Hand", [Constants.LOCATION.MZONE] = "Monster Zone",
    [Constants.LOCATION.SZONE] = "Spell/Trap Zone", [Constants.LOCATION.GRAVE] = "Graveyard",
    [Constants.LOCATION.REMOVED] = "Banished", [Constants.LOCATION.EXTRA] = "Extra Deck",
    [Constants.LOCATION.OVERLAY] = "Overlay",
}

text.phaseNames = {
    [Constants.PHASE.DRAW] = "Draw Phase", [Constants.PHASE.STANDBY] = "Standby Phase", [Constants.PHASE.MAIN1] = "Main Phase 1",
    [Constants.PHASE.BATTLE_START] = "Battle Phase", [Constants.PHASE.BATTLE_STEP] = "Battle Step",
    [Constants.PHASE.DAMAGE] = "Damage Step", [Constants.PHASE.DAMAGE_CAL] = "Damage Calculation",
    [Constants.PHASE.BATTLE] = "Battle Phase", [Constants.PHASE.MAIN2] = "Main Phase 2", [Constants.PHASE.END] = "End Phase",
}

text.attributeNames = {
    { Constants.ATTRIBUTE.EARTH, "EARTH" }, { Constants.ATTRIBUTE.WATER, "WATER" }, { Constants.ATTRIBUTE.FIRE, "FIRE" },
    { Constants.ATTRIBUTE.WIND, "WIND" }, { Constants.ATTRIBUTE.LIGHT, "LIGHT" }, { Constants.ATTRIBUTE.DARK, "DARK" },
    { Constants.ATTRIBUTE.DIVINE, "DIVINE" },
}

text.raceNames = {
    { 0x1, "Warrior" }, { 0x2, "Spellcaster" }, { 0x4, "Fairy" }, { 0x8, "Fiend" },
    { 0x10, "Zombie" }, { 0x20, "Machine" }, { 0x40, "Aqua" }, { 0x80, "Pyro" },
    { 0x100, "Rock" }, { 0x200, "Winged Beast" }, { 0x400, "Plant" }, { 0x800, "Insect" },
    { 0x1000, "Thunder" }, { 0x2000, "Dragon" }, { 0x4000, "Beast" }, { 0x8000, "Beast-Warrior" },
    { 0x10000, "Dinosaur" }, { 0x20000, "Fish" }, { 0x40000, "Sea Serpent" }, { 0x80000, "Reptile" },
    { 0x100000, "Psychic" }, { 0x200000, "Divine-Beast" }, { 0x400000, "Creator God" },
    { 0x800000, "Wyrm" }, { 0x1000000, "Cyberse" }, { 0x2000000, "Illusion" },
}

--- Race masks are 64-bit, so only the low 32 bits are matched here.
---@param value integer Constants.ATTRIBUTE mask
---@return string
function text.attributes(value)
    return table.concat(maskNames(value, text.attributeNames), "/")
end

--- Monster type names ("Warrior/Spellcaster") for a race mask. value: 64-bit race mask.
---@param value integer Monster type mask
---@return string
function text.races(value)
    return table.concat(maskNames(value % 4294967296, text.raceNames), "/")
end

--- Short card-kind label such as "Effect Monster", "Quick-Play Spell" or "Continuous Trap".
---@param cardType integer Constants.TYPE mask
---@return string
function text.cardKind(cardType)
    local band = require("bit").band
    local TYPE = Constants.TYPE
    if band(cardType, TYPE.MONSTER) ~= 0 then
        local parts = {}
        if band(cardType, TYPE.LINK) ~= 0 then parts[#parts + 1] = "Link"
        elseif band(cardType, TYPE.XYZ) ~= 0 then parts[#parts + 1] = "Xyz"
        elseif band(cardType, TYPE.SYNCHRO) ~= 0 then parts[#parts + 1] = "Synchro"
        elseif band(cardType, TYPE.FUSION) ~= 0 then parts[#parts + 1] = "Fusion"
        elseif band(cardType, TYPE.RITUAL) ~= 0 then parts[#parts + 1] = "Ritual" end
        if band(cardType, TYPE.PENDULUM) ~= 0 then parts[#parts + 1] = "Pendulum" end
        if band(cardType, TYPE.TOKEN) ~= 0 then parts[#parts + 1] = "Token"
        elseif band(cardType, TYPE.EFFECT) ~= 0 then parts[#parts + 1] = "Effect"
        elseif band(cardType, TYPE.NORMAL) ~= 0 then parts[#parts + 1] = "Normal" end
        parts[#parts + 1] = "Monster"
        return table.concat(parts, " ")
    end
    local base = band(cardType, TYPE.SPELL) ~= 0 and "Spell" or "Trap"
    if band(cardType, TYPE.QUICKPLAY) ~= 0 then return "Quick-Play Spell" end
    if band(cardType, TYPE.CONTINUOUS) ~= 0 then return "Continuous " .. base end
    if band(cardType, TYPE.EQUIP) ~= 0 then return "Equip Spell" end
    if band(cardType, TYPE.FIELD) ~= 0 then return "Field Spell" end
    if band(cardType, TYPE.RITUAL) ~= 0 then return "Ritual Spell" end
    if band(cardType, TYPE.COUNTER) ~= 0 then return "Counter Trap" end
    return "Normal " .. base
end

return text
