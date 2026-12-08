-- Constants for ocgapi; Refer to src/config.lua for constants related to the frontend
-- Commonly needed constants from api/ocgapi_constants.h and api/ocgapi_types.h.
local ffi = require("ffi")
local bit = require("bit")

---Rules numbers of the core (LOCATION, POSITION, TYPE ...).
---@class Constants
local Constants = {}

Constants.LOCATION = {
    DECK = 0x01, HAND = 0x02, MZONE = 0x04, SZONE = 0x08,
    GRAVE = 0x10, REMOVED = 0x20, EXTRA = 0x40, OVERLAY = 0x80,
}

Constants.POSITION = {
    FACEUP_ATTACK = 0x1, FACEDOWN_ATTACK = 0x2,
    FACEUP_DEFENSE = 0x4, FACEDOWN_DEFENSE = 0x8,
}

Constants.TYPE = {
    MONSTER = 0x1, SPELL = 0x2, TRAP = 0x4, NORMAL = 0x10, EFFECT = 0x20, FUSION = 0x40,
    RITUAL = 0x80, TRAPMONSTER = 0x100, SPIRIT = 0x200, UNION = 0x400, GEMINI = 0x800,
    TUNER = 0x1000, SYNCHRO = 0x2000, TOKEN = 0x4000, MAXIMUM = 0x8000, QUICKPLAY = 0x10000,
    CONTINUOUS = 0x20000, EQUIP = 0x40000, FIELD = 0x80000, COUNTER = 0x100000, FLIP = 0x200000,
    TOON = 0x400000, XYZ = 0x800000, PENDULUM = 0x1000000, SPSUMMON = 0x2000000, LINK = 0x4000000,
}

Constants.ATTRIBUTE = {
    EARTH = 0x01, WATER = 0x02, FIRE = 0x04, WIND = 0x08, LIGHT = 0x10, DARK = 0x20, DIVINE = 0x40,
}

Constants.PHASE = {
    DRAW = 0x01, STANDBY = 0x02, MAIN1 = 0x04, BATTLE_START = 0x08, BATTLE_STEP = 0x10,
    DAMAGE = 0x20, DAMAGE_CAL = 0x40, BATTLE = 0x80, MAIN2 = 0x100, END = 0x200,
}

Constants.QUERY = {
    CODE = 0x1, POSITION = 0x2, ALIAS = 0x4, TYPE = 0x8, LEVEL = 0x10, RANK = 0x20,
    ATTRIBUTE = 0x40, RACE = 0x80, ATTACK = 0x100, DEFENSE = 0x200, BASE_ATTACK = 0x400,
    BASE_DEFENSE = 0x800, REASON = 0x1000, REASON_CARD = 0x2000, EQUIP_CARD = 0x4000,
    TARGET_CARD = 0x8000, OVERLAY_CARD = 0x10000, COUNTERS = 0x20000, OWNER = 0x40000,
    STATUS = 0x80000, IS_PUBLIC = 0x100000, LSCALE = 0x200000, RSCALE = 0x400000,
    LINK = 0x800000, IS_HIDDEN = 0x1000000, COVER = 0x2000000, END = 0x80000000,
}

-- Flags requested when mirroring the field (see src/engine/field.lua).
Constants.QUERY_DEFAULT = Constants.QUERY.CODE + Constants.QUERY.POSITION + Constants.QUERY.TYPE + Constants.QUERY.LEVEL + Constants.QUERY.RANK
    + Constants.QUERY.ATTRIBUTE + Constants.QUERY.RACE + Constants.QUERY.ATTACK + Constants.QUERY.DEFENSE + Constants.QUERY.BASE_ATTACK
    + Constants.QUERY.BASE_DEFENSE + Constants.QUERY.OVERLAY_CARD + Constants.QUERY.COUNTERS + Constants.QUERY.OWNER
    + Constants.QUERY.STATUS + Constants.QUERY.LSCALE + Constants.QUERY.RSCALE + Constants.QUERY.LINK + Constants.QUERY.IS_PUBLIC

Constants.STATUS = { DISABLED = 0x1 }

Constants.DUEL_STATUS = { END = 0, AWAITING = 1, CONTINUE = 2 }

Constants.LOG_TYPE = { ERROR = 0, FROM_SCRIPT = 1, FOR_DEBUG = 2, UNDEFINED = 3 }

Constants.MSG = { RETRY = 1, START = 4 }

-- Duel option flags (several exceed 32 bits, so combine them with Constants.flags, not bit.bor).
Constants.DUEL = {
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
function Constants.flags(...)
    local result = 0ULL
    for i = 1, select("#", ...) do
        -- (LuaJIT's bit functions accept 64-bit cdata, the editor's type for them does not)
        ---@diagnostic disable-next-line: param-type-mismatch
        result = bit.bor(result, ffi.cast("uint64_t", (select(i, ...))))
    end
    return result
end

-- Master Rule 5 (current ruleset).
Constants.DUEL_MODE_MR5 = Constants.flags(
    Constants.DUEL.PZONE, Constants.DUEL.EMZONE, Constants.DUEL.FSX_MMZONE,
    Constants.DUEL.TRAP_MONSTERS_NOT_USE_ZONE, Constants.DUEL.TRIGGER_ONLY_IN_LOCATION
)

----------------------------------------------------------------------------------------------
-- Numbers of the core's request / response protocol (used by src/ui/prompt.lua and src/ui/board.lua)
----------------------------------------------------------------------------------------------

-- Zone numbering of the core
Constants.ZONE = {
    MAIN_ZONES = 5,       -- monster zones / spell & trap zones 0..4
    EMZ_FIRST = 5,        -- extra monster zones are monster-zone sequences 5 and 6
    EMZ_LAST = 6,
    FIELD_SEQUENCE = 5,   -- the Field Spell zone is spell/trap sequence 5
    PENDULUM_LEFT = 6,    -- sequences 6 and 7 are the Pendulum zones
    SEQUENCE_MAX = 7,
}

-- Multipliers that turn (controller, location, sequence) into one number
Constants.KEY = { CONTROLLER = 10000000, LOCATION = 10000, PILE_CONTROLLER = 100 }

-- Idle / battle command categories (low 16 bits of a command response)
Constants.CMD = {
    IDLE = { SUMMON = 0, SPSUMMON = 1, REPOSITION = 2, MSET = 3, SSET = 4, ACTIVATE = 5, TO_BATTLE = 6, TO_END = 7, SHUFFLE = 8 },
    BATTLE = { ACTIVATE = 0, ATTACK = 1, TO_MAIN2 = 2, TO_END = 3 },
}

Constants.RESPONSE = { DECLINE = -1 }                     -- "no" for a chain / optional prompt
Constants.SUM = { VALUE_MODULO = 65536 }                  -- the low 16 bits of a sum-material's parameter are its value
Constants.PLACE = { OPPONENT_SHIFT = 16, SZONE_SHIFT = 8 } -- bit offsets in the core's zone masks
Constants.RPS = { ROCK = 2, PAPER = 3, SCISSORS = 1 }     -- values the core expects for rock-paper-scissors
Constants.MASK_32 = 4294967296                            -- 2^32: race masks are 64-bit, only the low 32 bits are shown

return Constants
