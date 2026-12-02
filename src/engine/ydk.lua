-- .ydk deck files: #main / #extra / !side sections, one card code per line.
local ydk = {}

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

-- Loads a project-relative .ydk file. Returns the deck table, or nil and an error message.
function ydk.load(path)
    local contents, err = love.filesystem.read(path)
    if not contents then return nil, err or ("cannot read " .. path) end
    return ydk.parse(contents)
end

-- Lists project-relative paths of the .ydk files in a directory (default: decks).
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

-- Saves a deck to a project-relative .ydk file.
-- Returns true on success, or false and an error message.
function ydk.save(path, deck)
    if type(path) ~= "string" or path == "" or type(deck) ~= "table" then
        return false, "invalid path or deck"
    end

    local lines = {}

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

    local directory = path:match("^(.*)/[^/]+$")
    if directory then love.filesystem.createDirectory(directory) end

    return love.filesystem.write(path, table.concat(lines, "\n") .. "\n")
end

return ydk
