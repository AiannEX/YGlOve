-- Recursive directory scanning on top of love.filesystem (paths are project-relative).
local files = {}

-- Lists every file under `dir` (all subfolders) for which `filter(name)` is true.
-- Breadth-first, alphabetical: files in a folder come before files in its subfolders.
-- `skipDirs` is an optional set of lower-case folder names to leave out.
function files.scan(dir, filter, skipDirs)
    dir = dir:gsub("\\", "/"):gsub("/+$", "")
    local found, queue, head = {}, { dir }, 1
    local fs = love.filesystem

    while queue[head] do
        local current = queue[head]
        head = head + 1
        local items = fs.getDirectoryItems(current)
        table.sort(items)
        for _, name in ipairs(items) do
            local path = current .. "/" .. name
            if not filter or filter(name) then
                found[#found + 1] = path
            elseif not (skipDirs and skipDirs[name:lower()]) and fs.getInfo(path, "directory") then
                queue[#queue + 1] = path
            end
        end
    end
    return found
end

-- Builds { [key] = path } over a recursive scan. `keyOf(name)` returns the lookup key for a
-- file name (or nil to ignore it). The first match in scan order wins on duplicates.
function files.index(dir, keyOf, skipDirs)
    local map = {}
    -- Scan filter: keeps names the key function recognises. name: file name.
    local paths = files.scan(dir, function(name) return keyOf(name) ~= nil end, skipDirs)
    for _, path in ipairs(paths) do
        local key = keyOf(path:match("([^/]+)$"))
        if map[key] == nil then map[key] = path end
    end
    return map
end

-- Update layers directly under `dir`: sub-folders whose name starts with "delta" (EDOPro's update
-- repositories, e.g. "delta-bagooska"). Their files are newer than the base files next to them, so they
-- must win on duplicates. Returns { paths = { "dir/delta-x", ... } (alphabetical), names = { ["delta-x"] = true } }.
function files.layers(dir)
    dir = dir:gsub("\\", "/"):gsub("/+$", "")
    local fs = love.filesystem
    local items = fs.getDirectoryItems(dir)
    table.sort(items)
    local layers = { paths = {}, names = {} }
    for _, name in ipairs(items) do
        local path = dir .. "/" .. name
        if name:lower():match("^delta") and fs.getInfo(path, "directory") then
            layers.paths[#layers.paths + 1] = path
            layers.names[name:lower()] = true
        end
    end
    return layers
end

-- Like files.scan, but the update layers (files.layers) come first, so their files win over the base copies.
function files.scanLayered(dir, filter)
    local layers = files.layers(dir)
    local found = {}
    for _, layer in ipairs(layers.paths) do
        for _, path in ipairs(files.scan(layer, filter)) do found[#found + 1] = path end
    end
    for _, path in ipairs(files.scan(dir, filter, layers.names)) do found[#found + 1] = path end
    return found
end

-- Like files.index, but files in the update layers (files.layers) win over base files with the same name.
function files.indexLayered(dir, keyOf)
    local map = {}
    -- Scan filter: keeps names the key function recognises. name: file name.
    local paths = files.scanLayered(dir, function(name) return keyOf(name) ~= nil end)
    for _, path in ipairs(paths) do
        local key = keyOf(path:match("([^/]+)$"))
        if map[key] == nil then map[key] = path end
    end
    return map
end

return files
