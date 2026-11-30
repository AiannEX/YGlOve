local engine = require("src.engine.ffi")

local ffi = engine.ffi
local core = engine.core

local Duel = {}
Duel.__index = Duel

-- Placeholder card reader.
-- We'll connect this to the card database later.
local cardReader = ffi.cast(
    "OCG_DataReader",
    function(payload, code, data)
        -- Card data is already zero-initialized by the core.
        -- TODO: Retrieve actual card information from cards.cdb.
    end
)

-- Script reader.
local scriptReader = ffi.cast(
    "OCG_ScriptReader",
    function(payload, duel, name)
        local scriptName = ffi.string(name)

        local success, contents = pcall(
            love.filesystem.read,
            scriptName
        )

        if not success or not contents then
            print("Could not find script:", scriptName)
            return 0
        end

        local result = core.OCG_LoadScript(
            duel,
            contents,
            #contents,
            scriptName
        )

        return result
    end
)

function Duel.new()
    local options = ffi.new("OCG_DuelOptions[1]")

    -- RNG seed: all four values must not be zero.
    options[0].seed[0] = 12345
    options[0].seed[1] = 67890
    options[0].seed[2] = 13579
    options[0].seed[3] = 24680

    options[0].flags = 0

    -- Player 1 defaults
    options[0].team1.startingLP = 8000
    options[0].team1.startingDrawCount = 5
    options[0].team1.drawCountPerTurn = 1

    -- Player 2 defaults
    options[0].team2.startingLP = 8000
    options[0].team2.startingDrawCount = 5
    options[0].team2.drawCountPerTurn = 1

    -- Required callbacks
    options[0].cardReader = cardReader
    options[0].scriptReader = scriptReader

    -- Disable unsafe Lua libraries.
    options[0].enableUnsafeLibraries = 1

    local duelPtr = ffi.new("OCG_Duel[1]")

    local status = core.OCG_CreateDuel(
        duelPtr,
        options
    )

    if status ~= 0 then
        error("Failed to create duel! Status: " .. status)
    end

    local self = setmetatable({}, Duel)

    self.handle = duelPtr[0]
    self.started = false

    return self
end

function Duel:start()
    if self.started then
        return
    end

    core.OCG_StartDuel(self.handle)
    self.started = true

    print("Duel started!")
end

function Duel:destroy()
    if self.handle ~= nil then
        core.OCG_DestroyDuel(self.handle)
        self.handle = nil
        self.started = false
    end
end

-- Keep callback objects alive for the lifetime of the engine.
Duel.callbacks = {
    cardReader = cardReader,
    scriptReader = scriptReader
}

return Duel