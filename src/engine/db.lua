-- Card database (.cdb files, the EDOPro/YGOPro format: `datas` + `texts` tables).
--   db.openDirectory()          -- opens every .cdb under assets/cards (subfolders included)
--   db.open("path/to/x.cdb")    -- or open a single file
--   local card = db.getCard(89631139)     -- a Card (src/engine/card.lua)
-- When several databases are open, the first one that knows a card wins.
local native = require("src.engine.ffi")
local sqlite = require("src.engine.sqlite")
local files = require("src.engine.files")
local Card = require("src.engine.card")

local paths = native.paths

---@class CardDatabase
local db = {}

local databases = {}
local cache = {}

local CARD_SQL = [[
    SELECT d.id, d.ot, d.alias, d.type, d.atk, d.def, d.level, d.race, d.attribute, d.category,
           (d.setcode & 65535) AS sc1, ((d.setcode >> 16) & 65535) AS sc2,
           ((d.setcode >> 32) & 65535) AS sc3, ((d.setcode >> 48) & 65535) AS sc4,
           t.name, t."desc",
           t.str1, t.str2, t.str3, t.str4, t.str5, t.str6, t.str7, t.str8,
           t.str9, t.str10, t.str11, t.str12, t.str13, t.str14, t.str15, t.str16
    FROM datas d LEFT JOIN texts t ON t.id = d.id
]]

local TYPE_LINK = 0x4000000
local band, rshift = bit.band, bit.rshift

-- Builds a Card from a database row. row: table with the columns of the texts/datas tables.
local function buildCard(row)
    local card = Card.new({
        code = row.id,
        alias = row.alias or 0,
        ot = row.ot or 0,
        type = row.type or 0,
        attack = row.atk or 0,
        defense = row.def or 0,
        race = row.race or 0,
        attribute = row.attribute or 0,
        category = row.category or 0,
        name = row.name or "",
        desc = row["desc"] or "",
        setcodes = {},
        strings = {},
    })

    -- `level` packs the monster level (low byte) with the pendulum scales.
    local raw = row.level or 0
    card.level = band(raw, 0xFF)
    card.rscale = band(rshift(raw, 16), 0xFF)
    card.lscale = band(rshift(raw, 24), 0xFF)

    -- Link monsters store their link markers in `def`.
    card.link_marker = 0
    if band(card.type, TYPE_LINK) ~= 0 then
        card.link_marker = card.defense
        card.defense = 0
    end

    for i = 1, 4 do
        local setcode = row["sc" .. i]
        if setcode and setcode ~= 0 then card.setcodes[#card.setcodes + 1] = setcode end
    end
    for i = 1, 16 do
        card.strings[i] = row["str" .. i] or ""
    end

    return card
end

--- Opens a single .cdb file. Returns true on success, or false and an error message.
---@param path string File path of a .cdb
---@return boolean ok
---@return any error
function db.open(path)
    local ok, result = pcall(sqlite.open, path, { readonly = true })
    if not ok then return false, result end
    databases[#databases + 1] = result
    cache = {}
    return true
end

--- Opens every .cdb in a project-relative directory and all of its subfolders
--- (default: assets/cards). Databases in an update layer (a "delta*" folder) are opened first, so their
--- newer card data (e.g. changed archetype setcodes) wins over the base databases.
--- Returns how many databases were opened.
---@param relativeDir? string Default assets/cards
---@return integer opened
function db.openDirectory(relativeDir)
    relativeDir = (relativeDir or "assets/cards"):gsub("\\", "/"):gsub("/+$", "")
    local count = 0
    -- File filter: true for names ending in .cdb. name: file name.
    local found = files.scanLayered(relativeDir, function(name) return name:lower():match("%.cdb$") ~= nil end)
    for _, path in ipairs(found) do
        if db.open(paths.root .. "/" .. path) then count = count + 1 end
    end
    return count
end

--- True when at least one card database file is open.
---@return boolean
function db.isOpen()
    return #databases > 0
end

--- Number of open card database files.
---@return integer
function db.count()
    return #databases
end

--- Returns a Card or nil. Fields: code, alias, type, level, lscale, rscale, attribute, race,
--- attack, defense, link_marker, setcodes (array), name, desc, strings (array of 16), ot, category.
---@param code integer|nil
---@return Card|nil
function db.getCard(code)
    if not code then return nil end
    local card = cache[code]
    if card ~= nil then return card or nil end

    for _, database in ipairs(databases) do
        local row = database:queryOne(CARD_SQL .. " WHERE d.id = ?", { code })
        if row then
            card = buildCard(row)
            cache[code] = card
            return card
        end
    end

    cache[code] = false
    return nil
end

--- Name of a card, or nil when unknown. code: card code.
---@param code integer
---@return string|nil
function db.getName(code)
    local card = db.getCard(code)
    return card and card.name or nil
end

--- Case-insensitive name search. Returns an array of card tables (at most `limit`, default 50).
--- With `includeText`, the card's effect text is searched as well as its name.
---@param text string
---@param limit? integer Default 50
---@param includeText? boolean Also search the effect text
---@return Card[]
function db.searchByName(text, limit, includeText)
    local results, seen = {}, {}
    limit = limit or 50
    for _, database in ipairs(databases) do
        local pattern = "%" .. text .. "%"
        local rows
        if includeText then
            rows = database:query(
                CARD_SQL .. ' WHERE t.name LIKE ? OR t."desc" LIKE ? ORDER BY t.name LIMIT ?',
                { pattern, pattern, limit - #results }
            )
        else
            rows = database:query(
                CARD_SQL .. " WHERE t.name LIKE ? ORDER BY t.name LIMIT ?",
                { pattern, limit - #results }
            )
        end
        for _, row in ipairs(rows) do
            if not seen[row.id] then
                seen[row.id] = true
                results[#results + 1] = db.getCard(row.id) or buildCard(row)
            end
        end
        if #results >= limit then break end
    end
    return results
end

--- Closes every card database and empties the card cache.
function db.close()
    for _, database in ipairs(databases) do database:close() end
    databases, cache = {}, {}
end

return db
