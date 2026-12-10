-- .ydk deck files: #main / #extra / !side sections, one card code per line.
---@class DeckFileModule
local ydk = {}

--- Parses the text of a .ydk deck file. contents: file text. Returns { main, extra, side } arrays of card codes.
---@param contents string
---@return Deck
function ydk.parse(contents)
    local deck = { main = {}, extra = {}, side = {} }
    local section = deck.main
    for line in contents:gmatch("[^\r\n]+") do
        line = line:match("^%s*(.-)%s*$")
        if line == "#main" then section = deck.main
        elseif line == "#extra" then section = deck.extra
        elseif line == "!side" then section = deck.side
        elseif line:match("^%d+$") then section[#section + 1] = tonumber(line)
        end
    end
    return deck
end

--- Loads a project-relative .ydk file. Returns the deck table, or nil and an error message.
---@param path string Project-relative .ydk path
---@return Deck|nil deck
---@return string? error
function ydk.load(path)
    local contents, err = love.filesystem.read(path)
    if not contents then return nil, tostring(err or ("cannot read " .. path)) end
    return ydk.parse(contents)
end

--- Lists project-relative paths of the .ydk files in a directory (default: decks).
---@param dir? string Default decks
---@return string[] paths
function ydk.list(dir)
    dir = dir or "decks"
    love.filesystem.createDirectory(dir)
    local files = {}
    for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
        if name:lower():match("%.ydk$") then files[#files + 1] = dir .. "/" .. name end
    end
    table.sort(files)
    return files
end

-- Folder that holds decks/, assets/ ... on disk: the folder of the .exe when fused, else the project folder.
-- (love.filesystem can only write to LÖVE's save folder, so decks are written here with plain io instead.)
local function projectRoot()
    if love.filesystem.isFused() then return love.filesystem.getSourceBaseDirectory() end
    return love.filesystem.getSource()
end

--- Where a project-relative path really is on disk; for files that only exist in LÖVE's save folder, that folder.
---@param path string
---@return string
function ydk.realPath(path)
    local dir = love.filesystem.getRealDirectory(path)
    if dir then return dir .. "/" .. path end
    return projectRoot() .. "/" .. path
end

--- Saves a deck to a project-relative .ydk file (normally ./decks/<name>.ydk next to the game).
--- Returns true on success, or false and an error message.
---@param path string Project-relative .ydk path
---@param deck Deck
---@return boolean ok
---@return string? error
function ydk.save(path, deck)
    if type(path) ~= "string" or path == "" or type(deck) ~= "table" then
        return false, "invalid path or deck"
    end

    local lines = {}

    -- Writes one section (#main / #extra / !side) into `lines`. name: section header; cards: array of card codes.
    local function writeSection(name, cards)
        lines[#lines + 1] = name
        for _, code in ipairs(cards or {}) do
            if type(code) ~= "number" then
                return false, "invalid card code"
            end
            lines[#lines + 1] = tostring(code)
        end
        return true
    end

    local ok, err = writeSection("#main", deck.main)
    if not ok then return false, err end

    ok, err = writeSection("#extra", deck.extra)
    if not ok then return false, err end

    ok, err = writeSection("!side", deck.side)
    if not ok then return false, err end

    local contents = table.concat(lines, "\n") .. "\n"

    -- Write into the real project folder so the file lands in ./decks/ where it can be found and shared.
    local file = io.open(projectRoot() .. "/" .. path, "wb")
    if file then
        local written = file:write(contents)
        file:close()
        if written then
            -- an older copy in LÖVE's save folder would shadow this file when loading; drop it
            love.filesystem.remove(path)
            return true
        end
    end

    -- Fallback (e.g. the game is running from a .love archive): LÖVE's save folder.
    local directory = path:match("^(.*)/[^/]+$")
    if directory then love.filesystem.createDirectory(directory) end
    return love.filesystem.write(path, contents)
end

return ydk
