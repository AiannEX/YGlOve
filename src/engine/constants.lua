-- Constants for ocgapi; Refer to luaconstants.lua for constants related to the frontend
-- Commonly needed constants from api/ocgapi_constants.h and api/ocgapi_types.h.
local ffi = require("ffi")
local bit = require("bit")

local C = {}

C.LOCATION = {
    DECK = 0x01, HAND = 0x02, MZONE = 0x04, SZONE = 0x08,
    GRAVE = 0x10, REMOVED = 0x20, EXTRA = 0x40, OVERLAY = 0x80,
}

C.POSITION = {
    FACEUP_ATTACK = 0x1, FACEDOWN_ATTACK = 0x2,
    FACEUP_DEFENSE = 0x4, FACEDOWN_DEFENSE = 0x8,
}

C.TYPE = {
    MONSTER = 0x1, SPELL = 0x2, TRAP = 0x4, NORMAL = 0x10, EFFECT = 0x20, FUSION = 0x40,
    RITUAL = 0x80, TRAPMONSTER = 0x100, SPIRIT = 0x200, UNION = 0x400, GEMINI = 0x800,
    TUNER = 0x1000, SYNCHRO = 0x2000, TOKEN = 0x4000, MAXIMUM = 0x8000, QUICKPLAY = 0x10000,
    CONTINUOUS = 0x20000, EQUIP = 0x40000, FIELD = 0x80000, COUNTER = 0x100000, FLIP = 0x200000,
    TOON = 0x400000, XYZ = 0x800000, PENDULUM = 0x1000000, SPSUMMON = 0x2000000, LINK = 0x4000000,
}

C.ATTRIBUTE = {
    EARTH = 0x01, WATER = 0x02, FIRE = 0x04, WIND = 0x08, LIGHT = 0x10, DARK = 0x20, DIVINE = 0x40,
}

C.PHASE = {
    DRAW = 0x01, STANDBY = 0x02, MAIN1 = 0x04, BATTLE_START = 0x08, BATTLE_STEP = 0x10,
    DAMAGE = 0x20, DAMAGE_CAL = 0x40, BATTLE = 0x80, MAIN2 = 0x100, END = 0x200,
}

C.QUERY = {
    CODE = 0x1, POSITION = 0x2, ALIAS = 0x4, TYPE = 0x8, LEVEL = 0x10, RANK = 0x20,
    ATTRIBUTE = 0x40, RACE = 0x80, ATTACK = 0x100, DEFENSE = 0x200, BASE_ATTACK = 0x400,
    BASE_DEFENSE = 0x800, REASON = 0x1000, REASON_CARD = 0x2000, EQUIP_CARD = 0x4000,
    TARGET_CARD = 0x8000, OVERLAY_CARD = 0x10000, COUNTERS = 0x20000, OWNER = 0x40000,
    STATUS = 0x80000, IS_PUBLIC = 0x100000, LSCALE = 0x200000, RSCALE = 0x400000,
    LINK = 0x800000, IS_HIDDEN = 0x1000000, COVER = 0x2000000, END = 0x80000000,
}

-- Flags requested when mirroring the field (see src/engine/field.lua).
C.QUERY_DEFAULT = C.QUERY.CODE + C.QUERY.POSITION + C.QUERY.TYPE + C.QUERY.LEVEL + C.QUERY.RANK
    + C.QUERY.ATTRIBUTE + C.QUERY.RACE + C.QUERY.ATTACK + C.QUERY.DEFENSE + C.QUERY.BASE_ATTACK
    + C.QUERY.BASE_DEFENSE + C.QUERY.OVERLAY_CARD + C.QUERY.COUNTERS + C.QUERY.OWNER
    + C.QUERY.STATUS + C.QUERY.LSCALE + C.QUERY.RSCALE + C.QUERY.LINK + C.QUERY.IS_PUBLIC

C.STATUS = { DISABLED = 0x1 }

C.DUEL_STATUS = { END = 0, AWAITING = 1, CONTINUE = 2 }

C.LOG_TYPE = { ERROR = 0, FROM_SCRIPT = 1, FOR_DEBUG = 2, UNDEFINED = 3 }

C.MSG = { RETRY = 1, START = 4 }

-- Duel option flags (several exceed 32 bits, so combine them with C.flags, not bit.bor).
C.DUEL = {
    TEST_MODE = 0x01,
    ATTACK_FIRST_TURN = 0x02,
    PZONE = 0x800,
    SEPARATE_PZONE = 0x1000,
    EMZONE = 0x2000,
    FSX_MMZONE = 0x4000,
    TRAP_MONSTERS_NOT_USE_ZONE = 0x8000,
    RETURN_TO_DECK_TRIGGERS = 0x10000,
    TRIGGER_ONLY_IN_LOCATION = 0x20000,
    SPSUMMON_ONCE_OLD_NEGATE = 0x40000,
    CANNOT_SUMMON_OATH_OLD = 0x80000,
}

-- Combines flag values into a 64-bit value.
function C.flags(...)
    local result = 0ULL
    for i = 1, select("#", ...) do
        result = bit.bor(result, ffi.cast("uint64_t", (select(i, ...))))
    end
    return result
end

-- Master Rule 5 (current ruleset).
C.DUEL_MODE_MR5 = C.flags(
    C.DUEL.PZONE, C.DUEL.EMZONE, C.DUEL.FSX_MMZONE,
    C.DUEL.TRAP_MONSTERS_NOT_USE_ZONE, C.DUEL.TRIGGER_ONLY_IN_LOCATION
)

return C
