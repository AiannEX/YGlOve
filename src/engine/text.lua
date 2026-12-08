-- Human-readable text: EDOPro's strings.conf (optional) plus names for common constants.
local C = require("src.engine.constants")

local text = {}

local system = {}
local loaded = false

-- Loads strings.conf (system texts). path: file path, default assets/strings.conf.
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

-- System text with an id, or nil. id: number from strings.conf.
function text.system(id)
    if not loaded then text.load() end
    return system[id]
end

-- Resolves an effect/prompt description id. Ids below 10000 are system strings; larger ones
-- encode (card code * 16 + string index) and point at a card's own strN text.
-- `lookup(code)` must return a card table with a `strings` array (db.getCard).
function text.describe(desc, lookup)
    if not desc or desc == 0 then return nil end
    if desc < 10000 then return text.system(desc) end
    local code, index = math.floor(desc / 16), desc % 16
    local card = lookup and lookup(code)
    local s = card and card.strings and card.strings[index + 1]
    if s and s ~= "" then return s end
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
    [C.LOCATION.DECK] = "Deck", [C.LOCATION.HAND] = "Hand", [C.LOCATION.MZONE] = "Monster Zone",
    [C.LOCATION.SZONE] = "Spell/Trap Zone", [C.LOCATION.GRAVE] = "Graveyard",
    [C.LOCATION.REMOVED] = "Banished", [C.LOCATION.EXTRA] = "Extra Deck",
    [C.LOCATION.OVERLAY] = "Overlay",
}

text.phaseNames = {
    [C.PHASE.DRAW] = "Draw Phase", [C.PHASE.STANDBY] = "Standby Phase", [C.PHASE.MAIN1] = "Main Phase 1",
    [C.PHASE.BATTLE_START] = "Battle Phase", [C.PHASE.BATTLE_STEP] = "Battle Step",
    [C.PHASE.DAMAGE] = "Damage Step", [C.PHASE.DAMAGE_CAL] = "Damage Calculation",
    [C.PHASE.BATTLE] = "Battle Phase", [C.PHASE.MAIN2] = "Main Phase 2", [C.PHASE.END] = "End Phase",
}

text.attributeNames = {
    { C.ATTRIBUTE.EARTH, "EARTH" }, { C.ATTRIBUTE.WATER, "WATER" }, { C.ATTRIBUTE.FIRE, "FIRE" },
    { C.ATTRIBUTE.WIND, "WIND" }, { C.ATTRIBUTE.LIGHT, "LIGHT" }, { C.ATTRIBUTE.DARK, "DARK" },
    { C.ATTRIBUTE.DIVINE, "DIVINE" },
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

-- Race masks are 64-bit, so only the low 32 bits are matched here.
function text.attributes(value)
    return table.concat(maskNames(value, text.attributeNames), "/")
end

-- Monster type names ("Warrior/Spellcaster") for a race mask. value: 64-bit race mask.
function text.races(value)
    return table.concat(maskNames(value % 4294967296, text.raceNames), "/")
end

-- Short card-kind label such as "Effect Monster", "Quick-Play Spell" or "Continuous Trap".
function text.cardKind(cardType)
    local band = require("bit").band
    local T = C.TYPE
    if band(cardType, T.MONSTER) ~= 0 then
        local parts = {}
        if band(cardType, T.LINK) ~= 0 then parts[#parts + 1] = "Link"
        elseif band(cardType, T.XYZ) ~= 0 then parts[#parts + 1] = "Xyz"
        elseif band(cardType, T.SYNCHRO) ~= 0 then parts[#parts + 1] = "Synchro"
        elseif band(cardType, T.FUSION) ~= 0 then parts[#parts + 1] = "Fusion"
        elseif band(cardType, T.RITUAL) ~= 0 then parts[#parts + 1] = "Ritual" end
        if band(cardType, T.PENDULUM) ~= 0 then parts[#parts + 1] = "Pendulum" end
        if band(cardType, T.TOKEN) ~= 0 then parts[#parts + 1] = "Token"
        elseif band(cardType, T.EFFECT) ~= 0 then parts[#parts + 1] = "Effect"
        elseif band(cardType, T.NORMAL) ~= 0 then parts[#parts + 1] = "Normal" end
        parts[#parts + 1] = "Monster"
        return table.concat(parts, " ")
    end
    local base = band(cardType, T.SPELL) ~= 0 and "Spell" or "Trap"
    if band(cardType, T.QUICKPLAY) ~= 0 then return "Quick-Play Spell" end
    if band(cardType, T.CONTINUOUS) ~= 0 then return "Continuous " .. base end
    if band(cardType, T.EQUIP) ~= 0 then return "Equip Spell" end
    if band(cardType, T.FIELD) ~= 0 then return "Field Spell" end
    if band(cardType, T.RITUAL) ~= 0 then return "Ritual Spell" end
    if band(cardType, T.COUNTER) ~= 0 then return "Counter Trap" end
    return "Normal " .. base
end

return text
