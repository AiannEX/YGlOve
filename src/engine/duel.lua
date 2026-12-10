-- High-level wrapper around an ocgcore duel. No FFI knowledge required:
--   local duel = Duel.new({ lp = 8000 })
--   duel:addDeck(0, { 1234, 5678 }, { 9999 })
--   duel:start()
--   local status, messages = duel:run()   -- messages = { { type = 4, data = "<bytes>" }, ... }
--   duel:setResponse(0)
local native = require("src.engine.ffi")
local db = require("src.engine.db")
local Constants = require("src.engine.constants")
local files = require("src.engine.files")

local ffi, core, paths = native.ffi, native.core, native.paths

---The raw ocgcore duel. Match drives one; scripts rarely need it directly.
---@class Duel
---@field handle ffi.cdata* The core's duel pointer
---@field started boolean
---@field seed integer[]
local Duel = {}
Duel.__index = Duel

-- Set to true to also log missing card scripts (c<code>.lua).
Duel.verbose = false

-- Scripts loaded into every new duel, in order.
Duel.baseScripts = { "constant.lua", "utility.lua" }

local suppressYieldError = false

-- Called as handler(message, logType) for core/script logs. Replace it to route logs elsewhere.
-- The core complains once per card that has no script (vanilla monsters); that is not an error.
-- The last core/script log lines (newest last), kept so the duel screen's F3 panel can show script errors.
-- Lines the console filter below hides are kept too, tagged "(hidden)".
Duel.recentLogs = {}
local RECENT_LOG_LIMIT = 40

-- Remembers one log line for Duel.recentLogs. message: the text; logType: the core's log level; hidden: true when the console filter drops it.
local function remember(message, logType, hidden)
    local logs = Duel.recentLogs
    logs[#logs + 1] = ("[%d]%s %s"):format(logType, hidden and " (hidden)" or "", message)
    if #logs > RECENT_LOG_LIMIT then table.remove(logs, 1) end
end

-- Default log handler: remembers the line, hides known noise, prints the rest. message: log text; logType: the core's log level.
Duel.logHandler = function(message, logType)
    local hidden = (suppressYieldError and message:find("yield from outside a coroutine", 1, true))
        or (not Duel.verbose and message:find("initial_effect): attempt to call an error function", 1, true))
    remember(message, logType, hidden)
    if suppressYieldError and message:find("yield from outside a coroutine", 1, true) then return end
    if not Duel.verbose and message:find("initial_effect): attempt to call an error function", 1, true) then
        return
    end
    print(("[ocgcore:%d] %s"):format(logType, message))
end

-- setcodes arrays handed to the core must stay valid until cardReaderDone.
local cardKeepAlive = {}

-- Wraps a callback that the core calls so an error in it is printed instead of crashing the core. fn: the callback; fallback: value returned when it fails.
local function protect(fn, fallback)
    -- Wrapper returned for a core callback: runs fn under pcall so Lua errors are logged instead of crossing into C. ...: forwarded callback arguments.
    return function(...)
        local ok, result = pcall(fn, ...)
        if not ok then
            print("[engine] callback error: " .. tostring(result))
            return fallback
        end
        return result
    end
end

-- Callbacks are module-level so they are never garbage collected while a duel exists.
local cardReader = ffi.cast("OCG_DataReader", protect(function(_, code, data)
    local card = db.getCard(code)
    if not card then return end

    data.code = card.code
    data.alias = card.alias
    data.type = card.type
    data.level = card.level
    data.attribute = card.attribute
    data.race = card.race
    data.attack = card.attack
    data.defense = card.defense
    data.lscale = card.lscale
    data.rscale = card.rscale
    data.link_marker = card.link_marker

    local count = #card.setcodes
    if count > 0 then
        local setcodes = ffi.new("uint16_t[?]", count + 1) -- zero-terminated
        for i = 1, count do setcodes[i - 1] = card.setcodes[i] end
        cardKeepAlive[code] = setcodes
        data.setcodes = setcodes
    end
end))

-- Core callback: the core is done with a card-data record, so release the kept-alive copy. data: card data struct (uses data.code).
local cardReaderDone = ffi.cast("OCG_DataReaderDone", protect(function(_, data)
    cardKeepAlive[data.code] = nil
end))

-- Scripts are found by file name anywhere under assets/scripts (all subfolders). When the same
-- name exists in several folders, an update layer ("delta*" folder, see files.layers) wins first, then the
-- one closest to the root, then alphabetical order.
local scriptIndex
-- Update layer folders under assets/scripts, relative to the project root (newest first wins).
local scriptLayers

-- Scans assets/scripts and remembers every .lua file by name (scriptIndex), so card scripts can be found in sub-folders.
local function indexScripts()
    scriptLayers = files.layers("assets/scripts").paths
    -- Index filter: keeps only .lua script files, returning the name (or nil to skip). name: file name.
    scriptIndex = files.indexLayered("assets/scripts", function(name)
        return name:lower():match("%.lua$") and name or nil
    end)
end

-- Forget the cached script list (call after adding scripts while the game is running).
function Duel.refreshScripts() scriptIndex = nil end

-- Reads a whole file as a string, or nil when it cannot be opened. path: file path on disk.
local function readFile(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local contents = file:read("*a")
    file:close()
    return contents
end

-- Finds and reads a card script for the core. name: script name the core asks for (e.g. "c12345.lua" or "utility.lua"); returns the source or nil.
local function readScript(name)
    local rest = name:gsub("\\", "/"):gsub("^%./", ""):gsub("^script/", "")
    if not scriptIndex then indexScripts() end

    -- exact relative path first: inside each update layer, then in the base folder
    for _, layer in ipairs(scriptLayers) do
        local contents = readFile(paths.root .. "/" .. layer .. "/" .. rest)
        if contents then return contents end
    end
    local contents = readFile(paths.scripts .. "/" .. rest)
    if contents then return contents end

    local found = scriptIndex[rest:match("([^/]+)$")]
    return found and readFile(paths.root .. "/" .. found) or nil
end

-- Core callback: the core asks for a script by name; loads it and hands it to the core. duel: duel handle, name: C string script name.
local scriptReader = ffi.cast("OCG_ScriptReader", protect(function(_, duel, name)
    local scriptName = ffi.string(name)
    local contents = readScript(scriptName)
    if not contents then
        -- The core probes c<code>.lua for every card (and c0.lua for its internal dummy card);
        -- cards without a script are normal, so only report missing support scripts.
        if Duel.verbose or not scriptName:match("c%d+%.lua$") then
            print("[engine] could not find script: " .. scriptName)
        end
        return 0
    end
    return core.OCG_LoadScript(duel, contents, #contents, scriptName)
end, 0))

-- Core callback: forwards a core log line to Duel.logHandler. message: C string, logType: log level number.
local logHandler = ffi.cast("OCG_LogHandler", protect(function(_, message, logType)
    if Duel.logHandler then Duel.logHandler(ffi.string(message), logType) end
end))

-- Four non-zero 53-bit values for the core's RNG, mixed from several sources so duels started
-- in the same second still differ.
local function randomSeed()
    local address = tonumber((tostring({}):match("0x(%x+)")) or "0", 16) or 0
    local low = (os.time() + address) % 4294967296
    local high = (math.floor(os.clock() * 1e6) + address * 31) % 4294967296
    local generator = love.math.newRandomGenerator(low, high)
    local seed = {}
    for i = 1, 4 do
        seed[i] = math.floor(generator:random() * 2 ^ 53)
        if seed[i] == 0 then seed[i] = i end
    end
    return seed
end

-- Copies player options onto a duel options table. target: the core's player struct; opts: this player's options (lp, startHand, draw); defaults: values used when opts has none.
local function configurePlayer(target, opts, defaults)
    opts = opts or {}
    target.startingLP = opts.lp or defaults.lp or 8000
    target.startingDrawCount = opts.startHand or defaults.startHand or 5
    target.drawCountPerTurn = opts.draw or defaults.draw or 1
end

--- Returns the (major, minor) version of the loaded core.
---@return integer major
---@return integer minor
function Duel.version()
    local major, minor = ffi.new("int[1]"), ffi.new("int[1]")
    core.OCG_GetVersion(major, minor)
    return major[0], minor[0]
end

--- Options (all optional):
---   seed = {n1, n2, n3, n4} (non-zero), flags = number/cdata (default Constants.DUEL_MODE_MR5),
---   lp, startHand, draw = defaults for both players, team1 / team2 = { lp, startHand, draw },
---   unsafeLibraries = boolean (default false)
---@param opts? {seed?: integer[], flags?: any, lp?: integer, startHand?: integer, draw?: integer, team1?: table, team2?: table, unsafeLibraries?: boolean}
---@return Duel
function Duel.new(opts)
    opts = opts or {}

    if not db.isOpen() then db.openDirectory() end

    local options = ffi.new("OCG_DuelOptions[1]")
    local duelOptions = options[0]

    local seed = opts.seed or randomSeed()
    for i = 0, 3 do duelOptions.seed[i] = seed[i + 1] end

    duelOptions.flags = opts.flags or Constants.DUEL_MODE_MR5
    configurePlayer(duelOptions.team1, opts.team1, opts)
    configurePlayer(duelOptions.team2, opts.team2, opts)

    duelOptions.cardReader = cardReader
    duelOptions.scriptReader = scriptReader
    duelOptions.logHandler = logHandler
    duelOptions.cardReaderDone = cardReaderDone
    duelOptions.enableUnsafeLibraries = opts.unsafeLibraries and 1 or 0

    local ptr = ffi.new("OCG_Duel[1]")
    local status = core.OCG_CreateDuel(ptr, options)
    if status ~= 0 then
        error("Failed to create duel! Status: " .. status, 2)
    end

    local self = setmetatable({}, Duel)
    self.handle = ffi.gc(ptr[0], core.OCG_DestroyDuel)
    self.started = false
    self.seed = seed

    -- The core does not load its own support scripts; utility.lua pulls in the proc_*.lua files.
    for _, name in ipairs(Duel.baseScripts) do
        local contents = readScript(name)
        if not contents then
            print("[engine] missing base script: " .. name .. " (expected in assets/scripts)")
        elseif not self:loadScript(name, contents) then
            print("[engine] failed to load base script: " .. name)
        end
    end
    return self
end

--- Adds a card. Fields: code, team (0/1, default 0), duelist (default 0), controller (default team),
--- location (default DECK), sequence (default 0), position (default FACEDOWN_DEFENSE).
---@param card {code: integer, team?: PlayerIndex, duelist?: integer, controller?: PlayerIndex, location?: integer, sequence?: integer, position?: integer}
function Duel:addCard(card)
    local info = ffi.new("OCG_NewCardInfo[1]")
    local team = card.team or 0
    info[0].team = team
    info[0].duelist = card.duelist or 0
    info[0].code = card.code
    info[0].con = card.controller or team
    info[0].loc = card.location or Constants.LOCATION.DECK
    info[0].seq = card.sequence or 0
    info[0].pos = card.position or Constants.POSITION.FACEDOWN_DEFENSE
    core.OCG_DuelNewCard(self.handle, info)
end

--- Adds a main deck and extra deck (arrays of card codes) for a player (0 or 1).
--- The core keeps cards in the order they are added, so pass shuffle = true (or call
--- shuffleDeck afterwards) to randomize the main deck with the duel's seeded RNG.
---@param player PlayerIndex
---@param main integer[]
---@param extra? integer[]
---@param shuffle? boolean
function Duel:addDeck(player, main, extra, shuffle)
    for _, code in ipairs(main or {}) do
        self:addCard({ code = code, team = player, location = Constants.LOCATION.DECK })
    end
    for _, code in ipairs(extra or {}) do
        self:addCard({ code = code, team = player, location = Constants.LOCATION.EXTRA })
    end
    if shuffle then self:shuffleDeck(player) end
end

--- Loads a script from a string. Returns true on success.
---@param name string
---@param source string
---@return boolean
function Duel:loadScript(name, source)
    return core.OCG_LoadScript(self.handle, source, #source, name) ~= 0
end

--- Shuffles a player's main deck using the core's RNG (same as a card effect would).
--- Duel.ShuffleDeck tries to yield, which is only valid inside a running duel; the shuffle itself
--- is already done by then, so that one expected error is swallowed.
---@param player PlayerIndex
function Duel:shuffleDeck(player)
    suppressYieldError = true
    self:loadScript("shuffle.lua", ("Duel.ShuffleDeck(%d)"):format(player))
    suppressYieldError = false
end

-- Starts the duel (once). Does nothing when already started.
function Duel:start()
    if self.started then return end
    core.OCG_StartDuel(self.handle)
    self.started = true
end

--- Runs one processing step. Returns a Constants.DUEL_STATUS value.
---@return integer status A Constants.DUEL_STATUS value
function Duel:process()
    return core.OCG_DuelProcess(self.handle)
end

-- Returns the pending raw message buffer as a Lua string (empty if none).
function Duel:getRawMessages()
    local length = ffi.new("uint32_t[1]")
    local buffer = core.OCG_DuelGetMessage(self.handle, length)
    if buffer == nil or length[0] == 0 then return "" end
    return ffi.string(buffer, length[0])
end

--- Returns pending messages as an array of { type = number, data = string }.
---@return {type: integer, data: string}[]
function Duel:getMessages()
    local raw = self:getRawMessages()
    local messages, pos = {}, 1
    while pos + 4 <= #raw + 1 do
        local length = ffi.cast("const uint32_t*", ffi.cast("const char*", raw) + pos - 1)[0]
        if length == 0 or pos + 4 + length - 1 > #raw then break end
        messages[#messages + 1] = {
            type = raw:byte(pos + 4),
            data = raw:sub(pos + 5, pos + 3 + length),
        }
        pos = pos + 4 + length
    end
    return messages
end

--- Processes until the core needs a response (or the duel ends).
--- Returns the final status and every message produced along the way.
---@return integer status
---@return {type: integer, data: string}[] messages
function Duel:run()
    local all = {}
    while true do
        local status = self:process()
        for _, message in ipairs(self:getMessages()) do
            all[#all + 1] = message
        end
        if status ~= Constants.DUEL_STATUS.CONTINUE then
            return status, all
        end
    end
end

--- Sends a response. Accepts an integer (sent as uint32), a string of raw bytes,
--- or an array of byte values.
---@param response integer|string|integer[]
function Duel:setResponse(response)
    local buffer, length
    if type(response) == "number" then
        buffer = ffi.new("uint32_t[1]", response)
        length = 4
    elseif type(response) == "string" then
        buffer, length = response, #response
    else
        length = #response
        buffer = ffi.new("uint8_t[?]", length)
        for i = 1, length do buffer[i - 1] = response[i] end
    end
    core.OCG_DuelSetResponse(self.handle, buffer, length)
end

--- Number of cards in a location. team: player 0|1; location: location constant (Constants.LOCATION).
---@param team PlayerIndex
---@param location integer
---@return integer
function Duel:queryCount(team, location)
    return core.OCG_DuelQueryCount(self.handle, team, location)
end

-- Builds the core's query request struct. info: { flags, controller, location, sequence }.
local function queryInfo(info)
    local queryStruct = ffi.new("OCG_QueryInfo[1]")
    queryStruct[0].flags = info.flags
    queryStruct[0].con = info.controller or 0
    queryStruct[0].loc = info.location or 0
    queryStruct[0].seq = info.sequence or 0
    queryStruct[0].overlay_seq = info.overlaySequence or 0
    return queryStruct
end

-- Copies a core buffer into a Lua string. buffer: pointer returned by the core (or nil); length: one-element array with its size.
local function bufferToString(buffer, length)
    if buffer == nil or length[0] == 0 then return "" end
    return ffi.string(buffer, length[0])
end

-- Query helpers return the raw query buffer as a string.
-- info = { flags, controller, location, sequence, overlaySequence }
function Duel:query(info)
    local length = ffi.new("uint32_t[1]")
    return bufferToString(core.OCG_DuelQuery(self.handle, length, queryInfo(info)), length)
end

--- Queries the cards of one location (raw buffer). info: { flags, controller, location, sequence }.
---@param info {flags: integer, controller: PlayerIndex, location: integer, sequence?: integer}
---@return string buffer
function Duel:queryLocation(info)
    local length = ffi.new("uint32_t[1]")
    return bufferToString(core.OCG_DuelQueryLocation(self.handle, length, queryInfo(info)), length)
end

--- Queries the whole field (raw buffer): life points, zones and counts of both players.
---@return string buffer
function Duel:queryField()
    local length = ffi.new("uint32_t[1]")
    return bufferToString(core.OCG_DuelQueryField(self.handle, length), length)
end

-- Frees the duel in the core. Safe to call twice.
function Duel:destroy()
    if self.handle ~= nil then
        core.OCG_DestroyDuel(ffi.gc(self.handle, nil))
        self.handle = nil
        self.started = false
    end
end

-- LuaJIT cannot run FFI callbacks from inside JIT-compiled code, and the core calls back into
-- Lua (card/script readers, log handler) from almost every one of these functions.
if jit then
    for _, fn in pairs(Duel) do
        if type(fn) == "function" then jit.off(fn) end
    end
end

return Duel
