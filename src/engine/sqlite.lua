-- Lua-friendly SQLite wrapper: no FFI needed by callers.
--   local database = sqlite.open(path, { readonly = true })
--   local rows = database:query("SELECT * FROM datas WHERE id = ?", { 123 })
--   database:close()
local native = require("src.engine.ffi")

local ffi, lib = native.ffi, native.sqlite

local SQLITE_ROW, SQLITE_DONE = 100, 101
local OPEN_READONLY, OPEN_READWRITE, OPEN_CREATE = 0x1, 0x2, 0x4
local TYPE_INTEGER, TYPE_FLOAT, TYPE_TEXT, TYPE_BLOB = 1, 2, 3, 4
local TRANSIENT = ffi.cast("sqlite3_destructor_type", -1)

local SQLite = {}

local Database = {}
Database.__index = Database

-- Opens a database file. Options: readonly (default false), create (default false when readonly).
function SQLite.open(path, options)
    options = options or {}
    local flags
    if options.readonly then
        flags = OPEN_READONLY
    else
        flags = OPEN_READWRITE + OPEN_CREATE
    end

    local ptr = ffi.new("sqlite3*[1]")
    local resultCode = lib.sqlite3_open_v2(path, ptr, flags, nil)
    if resultCode ~= 0 then
        local msg = ffi.string(lib.sqlite3_errmsg(ptr[0]))
        lib.sqlite3_close(ptr[0])
        error(("Failed to open database '%s': %s"):format(path, msg), 2)
    end

    return setmetatable({ handle = ptr[0], path = path }, Database)
end

-- Builds an error message with SQLite's last error text. self: the database; what: what was being done.
function Database:_error(what)
    return ("%s: %s"):format(what, ffi.string(lib.sqlite3_errmsg(self.handle)))
end

-- Binds the values of a query's ? placeholders. stmt: SQLite statement; params: array of numbers/strings/nil.
local function bind(stmt, params)
    for i, value in ipairs(params) do
        local valueType = type(value)
        local resultCode
        if valueType == "number" then
            if value % 1 == 0 then
                resultCode = lib.sqlite3_bind_int64(stmt, i, value)
            else
                resultCode = lib.sqlite3_bind_double(stmt, i, value)
            end
        elseif valueType == "string" then
            resultCode = lib.sqlite3_bind_text(stmt, i, value, #value, TRANSIENT)
        elseif valueType == "boolean" then
            resultCode = lib.sqlite3_bind_int64(stmt, i, value and 1 or 0)
        elseif valueType == "cdata" then
            resultCode = lib.sqlite3_bind_int64(stmt, i, value)
        else
            resultCode = lib.sqlite3_bind_null(stmt, i)
        end
        if resultCode ~= 0 then return resultCode end
    end
    return 0
end

-- Reads one column of the current result row. stmt: SQLite statement; i: zero-based column.
local function readColumn(stmt, i)
    local valueType = lib.sqlite3_column_type(stmt, i)
    if valueType == TYPE_INTEGER then
        return tonumber(lib.sqlite3_column_int64(stmt, i))
    elseif valueType == TYPE_FLOAT then
        return lib.sqlite3_column_double(stmt, i)
    elseif valueType == TYPE_TEXT then
        return ffi.string(lib.sqlite3_column_text(stmt, i), lib.sqlite3_column_bytes(stmt, i))
    elseif valueType == TYPE_BLOB then
        return ffi.string(lib.sqlite3_column_blob(stmt, i), lib.sqlite3_column_bytes(stmt, i))
    end
    return nil
end

-- Runs a statement and returns an array of rows (tables keyed by column name).
-- `limit` stops reading after that many rows.
function Database:query(sql, params, limit)
    local ptr = ffi.new("sqlite3_stmt*[1]")
    if lib.sqlite3_prepare_v2(self.handle, sql, #sql, ptr, nil) ~= 0 then
        error(self:_error("Failed to prepare statement"), 2)
    end
    local stmt = ptr[0]

    if params and bind(stmt, params) ~= 0 then
        local msg = self:_error("Failed to bind parameters")
        lib.sqlite3_finalize(stmt)
        error(msg, 2)
    end

    local rows = {}
    local names, count
    while true do
        local resultCode = lib.sqlite3_step(stmt)
        if resultCode == SQLITE_ROW then
            if not names then
                names, count = {}, lib.sqlite3_column_count(stmt)
                for i = 0, count - 1 do
                    names[i] = ffi.string(lib.sqlite3_column_name(stmt, i))
                end
            end
            local row = {}
            for i = 0, count - 1 do
                row[names[i]] = readColumn(stmt, i)
            end
            rows[#rows + 1] = row
            if limit and #rows >= limit then break end
        elseif resultCode == SQLITE_DONE then
            break
        else
            local msg = self:_error("Failed to execute statement")
            lib.sqlite3_finalize(stmt)
            error(msg, 2)
        end
    end

    lib.sqlite3_finalize(stmt)
    return rows
end

-- Returns the first row of a query, or nil.
function Database:queryOne(sql, params)
    return self:query(sql, params, 1)[1]
end

-- Runs statements that return no rows (INSERT/UPDATE/CREATE...). Returns the number of changed rows.
function Database:exec(sql, params)
    if params then
        self:query(sql, params)
    else
        local err = ffi.new("char*[1]")
        if lib.sqlite3_exec(self.handle, sql, nil, nil, err) ~= 0 then
            local msg = err[0] ~= nil and ffi.string(err[0]) or "unknown error"
            lib.sqlite3_free(err[0])
            error("Failed to execute SQL: " .. msg, 2)
        end
    end
    return lib.sqlite3_changes(self.handle)
end

-- Row id of the last inserted row.
function Database:lastInsertId()
    return tonumber(lib.sqlite3_last_insert_rowid(self.handle))
end

-- Closes the database. Safe to call twice.
function Database:close()
    if self.handle ~= nil then
        lib.sqlite3_close(self.handle)
        self.handle = nil
    end
end

return SQLite
