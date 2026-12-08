-- Low-level FFI layer: C declarations, native library loading and project paths.
local ffi = require("ffi")

ffi.cdef[[
    typedef unsigned char uint8_t;
    typedef unsigned short uint16_t;
    typedef unsigned int uint32_t;
    typedef unsigned long long uint64_t;
    typedef signed int int32_t;
    typedef signed long long int64_t;

    typedef void* OCG_Duel;

    typedef struct OCG_CardData {
        uint32_t code;
        uint32_t alias;
        uint16_t* setcodes;
        uint32_t type;
        uint32_t level;
        uint32_t attribute;
        uint64_t race;
        int32_t attack;
        int32_t defense;
        uint32_t lscale;
        uint32_t rscale;
        uint32_t link_marker;
    } OCG_CardData;

    typedef struct OCG_Player {
        uint32_t startingLP;
        uint32_t startingDrawCount;
        uint32_t drawCountPerTurn;
    } OCG_Player;

    typedef void (*OCG_DataReader)(
        void*, uint32_t, OCG_CardData*
    );

    typedef void (*OCG_DataReaderDone)(
        void*, OCG_CardData*
    );

    typedef int (*OCG_ScriptReader)(
        void*, OCG_Duel, const char*
    );

    typedef void (*OCG_LogHandler)(
        void*, const char*, int
    );

    typedef struct OCG_DuelOptions {
        uint64_t seed[4];
        uint64_t flags;
        OCG_Player team1;
        OCG_Player team2;
        OCG_DataReader cardReader;
        void* payload1;
        OCG_ScriptReader scriptReader;
        void* payload2;
        OCG_LogHandler logHandler;
        void* payload3;
        OCG_DataReaderDone cardReaderDone;
        void* payload4;
        uint8_t enableUnsafeLibraries;
    } OCG_DuelOptions;

    typedef struct OCG_NewCardInfo {
        uint8_t team;
        uint8_t duelist;
        uint32_t code;
        uint8_t con;
        uint32_t loc;
        uint32_t seq;
        uint32_t pos;
    } OCG_NewCardInfo;

    void OCG_GetVersion(int*, int*);
    int OCG_CreateDuel(OCG_Duel*, const OCG_DuelOptions*);
    void OCG_DestroyDuel(OCG_Duel);
    void OCG_StartDuel(OCG_Duel);
    int OCG_DuelProcess(OCG_Duel);
    void* OCG_DuelGetMessage(OCG_Duel, uint32_t*);
    void OCG_DuelSetResponse(OCG_Duel, const void*, uint32_t);
    void OCG_DuelNewCard(OCG_Duel, const OCG_NewCardInfo*);
    int OCG_LoadScript(OCG_Duel, const char*, uint32_t, const char*);

    typedef struct OCG_QueryInfo {
        uint32_t flags;
        uint8_t con;
        uint32_t loc;
        uint32_t seq;
        uint32_t overlay_seq;
    } OCG_QueryInfo;

    uint32_t OCG_DuelQueryCount(OCG_Duel, uint8_t, uint32_t);
    void* OCG_DuelQuery(OCG_Duel, uint32_t*, const OCG_QueryInfo*);
    void* OCG_DuelQueryLocation(OCG_Duel, uint32_t*, const OCG_QueryInfo*);
    void* OCG_DuelQueryField(OCG_Duel, uint32_t*);

    typedef struct sqlite3 sqlite3;
    typedef struct sqlite3_stmt sqlite3_stmt;

    typedef int (*sqlite3_callback)(void*, int, char**, char**);
    typedef void (*sqlite3_destructor_type)(void*);

    int sqlite3_open_v2(const char* filename, sqlite3** db, int flags, const char* vfs);
    int sqlite3_close(sqlite3* db);
    int sqlite3_exec(sqlite3* db, const char* sql, sqlite3_callback callback, void* data, char** errmsg);
    void sqlite3_free(void* p);
    int sqlite3_prepare_v2(sqlite3* db, const char* zSql, int nByte, sqlite3_stmt** ppStmt, const char** pzTail);
    int sqlite3_step(sqlite3_stmt* stmt);
    int sqlite3_reset(sqlite3_stmt* stmt);
    int sqlite3_clear_bindings(sqlite3_stmt* stmt);
    int sqlite3_finalize(sqlite3_stmt* stmt);
    int sqlite3_bind_null(sqlite3_stmt* stmt, int idx);
    int sqlite3_bind_int64(sqlite3_stmt* stmt, int idx, int64_t value);
    int sqlite3_bind_double(sqlite3_stmt* stmt, int idx, double value);
    int sqlite3_bind_text(sqlite3_stmt* stmt, int idx, const char* text, int n, sqlite3_destructor_type d);
    int sqlite3_bind_blob(sqlite3_stmt* stmt, int idx, const void* data, int n, sqlite3_destructor_type d);
    int sqlite3_column_count(sqlite3_stmt* stmt);
    const char* sqlite3_column_name(sqlite3_stmt* stmt, int iCol);
    int sqlite3_column_type(sqlite3_stmt* stmt, int iCol);
    int64_t sqlite3_column_int64(sqlite3_stmt* stmt, int iCol);
    double sqlite3_column_double(sqlite3_stmt* stmt, int iCol);
    const unsigned char* sqlite3_column_text(sqlite3_stmt* stmt, int iCol);
    const void* sqlite3_column_blob(sqlite3_stmt* stmt, int iCol);
    int sqlite3_column_bytes(sqlite3_stmt* stmt, int iCol);
    int sqlite3_errcode(sqlite3* db);
    const char* sqlite3_errmsg(sqlite3* db);
    int sqlite3_changes(sqlite3* db);
    int64_t sqlite3_last_insert_rowid(sqlite3* db);
]]

-- Absolute path of the project root. Running unfused, the source is the project folder.
local root
if love.filesystem.isFused() then
    root = love.filesystem.getSourceBaseDirectory()
else
    root = love.filesystem.getSource()
end
root = root:gsub("\\", "/"):gsub("/+$", "")

local paths = {
    root = root,
    native = root .. "/native/windows",
    cards = root .. "/assets/cards",
    scripts = root .. "/assets/scripts",
    pics = root .. "/assets/pics",
}

local core = ffi.load(paths.native .. "/ocgcore.dll")
local sqlite = ffi.load(paths.native .. "/sqlite3.dll")

-- Low-level layer: game code should use src/yglove.lua (or the engine modules) instead of touching these directly.
return {
    ffi = ffi,
    core = core,
    sqlite = sqlite,
    paths = paths,
}