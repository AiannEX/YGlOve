-- Public engine facade: `local engine = require("src.engine.core")`.
-- Everything game code needs, with no FFI calls required.
local ffi_layer = require("src.engine.ffi")

local engine = {
    db = require("src.engine.db"),
    sqlite = require("src.engine.sqlite"),
    Duel = require("src.engine.duel"),
    constants = require("src.engine.constants"),
    paths = ffi_layer.paths,
}

-- Returns the ocgcore version as "major.minor".
function engine.version()
    local major, minor = engine.Duel.version()
    return major .. "." .. minor
end

-- Opens the card databases (every .cdb under assets/cards). Returns the number opened.
function engine.init()
    return engine.db.openDirectory()
end

return engine

--[[
paths table reference
{
    paths = {
        root = root,
        native = root .. "/native/windows",
        cards = root .. "/assets/cards",
        scripts = root .. "/assets/scripts",
        pics = root .. "/assets/pics",
    }
]]