-- Loads the FFI module, and uses it to load ocgapi.dll, then passes both the module (ffi) and decrypted dll functions (core)
local ffi = require("ffi")

ffi.cdef[[
    typedef unsigned char uint8_t;
    typedef unsigned short uint16_t;
    typedef unsigned int uint32_t;
    typedef unsigned long long uint64_t;
    typedef signed int int32_t;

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
]]

local dllPath = love.filesystem.getSourceBaseDirectory()
    .. "/YGlOve/native/windows/ocgcore.dll"

local core = ffi.load(dllPath)

return {
    ffi = ffi,
    core = core
}