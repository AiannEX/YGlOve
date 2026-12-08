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

return files
