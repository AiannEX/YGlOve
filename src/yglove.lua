-- YGlOve's one entry point for scripts. Require this single module and reach everything through it:
--
--   local ygo = require("src.yglove")
--   local card = ygo.card(89631139)               -- a Card from the database
--   if card:isMonster() then print(card.name, card:attackText()) end
--   for _, found in ipairs(ygo.search("Cubic")) do print(found.code, found.name) end
--
-- Every module below is loaded the first time it is used (ygo.Match loads src/game/match.lua), so requiring
-- this file costs nothing and never causes a require cycle. The game's own modules may require their files
-- directly; scripts should only need this one.
--
-- WHAT LIVES WHERE
--
--   Cards and card data
--     ygo.Card        src/engine/card.lua        A card: card:isMonster(), card:isLink(), card:displayName(),
--                                                card:statLines(), card:isVisibleTo(player) ...; in a duel
--                                                also card:moveTo(x, y, time), card:setHighlight(kind) ...
--     ygo.cards       src/engine/db.lua          The card databases: cards.getCard(code), cards.getName(code),
--                                                cards.searchByName(text, limit, includeText)
--     ygo.text        src/engine/text.lua        Card / system strings: text.describe(desc), text.races(mask) ...
--     ygo.deckFile    src/engine/ydk.lua         .ydk files: deckFile.load(path) -> { main, extra, side }
--
--   Running a duel
--     ygo.Match       src/game/match.lua         A whole duel: Match.new({ decks = { deckA, deckB } }), match:start(),
--                                                match.request (what the core is asking), match:respond(bytes),
--                                                match.snapshot (the field), match.log,
--                                                match:GetMatchInfo() (live table of the whole duel),
--                                                match:onChange(fn)
--     ygo.MatchInfo   src/game/matchinfo.lua     The format of match:GetMatchInfo() (documented at its top)
--     ygo.Session     src/game/session.lua       What the duel screen plays: Session.hotseat / host / client
--     ygo.Field       src/engine/field.lua       Field snapshots: snapshot:find(controller, location, sequence),
--                                                snapshot:cardsIn(player, "mzone"), snapshot:forEachCard(fn)
--     ygo.Duel        src/engine/duel.lua        The raw ocgcore duel (Match uses it; rarely needed directly)
--     ygo.Protocol    src/engine/protocol.lua    Core messages and responses: Protocol.command(category, index),
--                                                Protocol.cards(indices), Protocol.integer(n) ...
--     ygo.Autopilot   src/game/autopilot.lua     Answers requests automatically: Autopilot.new("random", seed)
--
--   Numbers
--     ygo.Constants   src/engine/constants.lua   Rules numbers: LOCATION, POSITION, TYPE, ATTRIBUTE, PHASE, ZONE,
--                                                CMD (idle / battle command categories), RESPONSE ...
--     ygo.Config      src/config.lua             Look and layout: SCREEN, FONT, COLOR, BOARD, DUEL, DECKEDIT ...
--
--   Screen
--     ygo.ui          src/ui/ui.lua              The 1920x1080 stage, FlexLove set-up, mouse in stage pixels
--     ygo.widgets.*   src/ui/widgets/*.lua       Button, Label, Panel, Dialog, TextField, Checkbox, ListRow,
--                                                PopupMenu, CardView, CardGrid, BoardView (all X.new({ ... }))
--     ygo.Modals      src/ui/modals.lua          Ready-made dialogs: Modals.choice, cardList, mask, announceCard
--     ygo.Board       src/ui/board.lua           Draws the duel field and its animated cards
--     ygo.Sprite      src/ui/sprite.lua          One animated card on screen (moveTo, flipTo, fadeTo ...)
--     ygo.Prompt      src/ui/prompt.lua          Turns a core request into board highlights, menus and dialogs
--     ygo.gfx         src/ui/gfx.lua             Drawing helpers: fonts, colours, card faces / backs
--
--   Hooking into the game (start it with: love . --run myscript.lua)
--     ygo.onDuelStart(fn)  fn(match, screen) runs whenever a duel screen opens; match:GetMatchInfo() and
--                          match:onChange(fn) work from there
--     ygo.onBoardUpdate(fn) fn(match, screen) runs once the screen has placed the cards of a new field state:
--                          the place to animate cards (card:moveTo, card:setHighlight ...)
--     ygo.currentMatch()   the Match of the open duel screen, or nil
--
-- NAMING
--   Modules are named after what they are (Constants, Config, Protocol), never single letters.
--   Players are 0 and 1. A card's place is (controller, location, sequence); location is a Constants.LOCATION value.
--   Sizes and positions are stage pixels (the 1920x1080 canvas), whatever the window size is.

local MODULES = {
    Card = "src.engine.card",
    cards = "src.engine.db",
    text = "src.engine.text",
    deckFile = "src.engine.ydk",

    Match = "src.game.match",
    Session = "src.game.session",
    Field = "src.engine.field",
    Duel = "src.engine.duel",
    Protocol = "src.engine.protocol",
    Autopilot = "src.game.autopilot",
    MatchInfo = "src.game.matchinfo",

    Constants = "src.engine.constants",
    Config = "src.config",

    ui = "src.ui.ui",
    Modals = "src.ui.modals",
    Board = "src.ui.board",
    Sprite = "src.ui.sprite",
    Prompt = "src.ui.prompt",
    gfx = "src.ui.gfx",
}

local WIDGETS = {
    Widget = "src.ui.widgets.widget",
    Button = "src.ui.widgets.button",
    Label = "src.ui.widgets.label",
    Panel = "src.ui.widgets.panel",
    Dialog = "src.ui.widgets.dialog",
    TextField = "src.ui.widgets.textfield",
    Checkbox = "src.ui.widgets.checkbox",
    ListRow = "src.ui.widgets.listrow",
    PopupMenu = "src.ui.widgets.popupmenu",
    CardView = "src.ui.widgets.cardview",
    CardGrid = "src.ui.widgets.cardgrid",
    BoardView = "src.ui.widgets.boardview",
}

-- Builds a table whose fields load their module on first use. paths: { fieldName = "module.path" };
-- what: name used in the error for an unknown field. Returns the table.
local function lazyTable(paths, what)
    return setmetatable({}, {
        -- Loads and caches the module behind an unknown field. tbl: this table; name: the field asked for.
        __index = function(tbl, name)
            local path = paths[name]
            if not path then error(("%s has no member '%s'"):format(what, tostring(name)), 2) end
            local module = require(path)
            rawset(tbl, name, module)
            return module
        end,
    })
end

---The scripting API. Every module is loaded the first time it is used.
---@class yglove
---@field Card Card Cards and card checks (src/engine/card.lua)
---@field cards CardDatabase The card databases (src/engine/db.lua)
---@field text TextModule Card / system strings and names of constants (src/engine/text.lua)
---@field deckFile DeckFileModule .ydk deck files (src/engine/ydk.lua)
---@field Match Match A whole duel (src/game/match.lua)
---@field MatchInfo MatchInfoModule The format of match:GetMatchInfo() (src/game/matchinfo.lua)
---@field Session SessionModule What the duel screen plays: hotseat, host, client (src/game/session.lua)
---@field Field FieldModule Field snapshots (src/engine/field.lua)
---@field Duel Duel The raw ocgcore duel (src/engine/duel.lua)
---@field Protocol ProtocolModule Core messages and response builders (src/engine/protocol.lua)
---@field Autopilot Autopilot Automatic answers to requests (src/game/autopilot.lua)
---@field Constants Constants Rules numbers: LOCATION, POSITION, TYPE ... (src/engine/constants.lua)
---@field Config Config Look and layout numbers (src/config.lua)
---@field ui UIModule The 1920x1080 stage and FlexLove set-up (src/ui/ui.lua)
---@field Modals ModalsModule Ready-made dialogs (src/ui/modals.lua)
---@field Board Board The duel field drawing (src/ui/board.lua)
---@field Sprite Sprite Animated card on screen (src/ui/sprite.lua)
---@field Prompt Prompt Turns requests into highlights, menus and dialogs (src/ui/prompt.lua)
---@field gfx GfxModule Drawing helpers: fonts, colours, card faces (src/ui/gfx.lua)
---@field widgets YgloveWidgets The widget classes
local ygo = lazyTable(MODULES, "yglove")
---@class YgloveWidgets
---@field Widget Widget
---@field Button Button
---@field Label Label
---@field Panel Panel
---@field Dialog Dialog
---@field TextField TextField
---@field Checkbox Checkbox
---@field ListRow ListRow
---@field PopupMenu PopupMenu
---@field CardView CardView
---@field CardGrid CardGrid
---@field BoardView BoardView
ygo.widgets = lazyTable(WIDGETS, "yglove.widgets")

--- Every module name this table can load, sorted (handy in a console: print(table.concat(ygo.modules(), ", "))).
---@return string[] names
function ygo.modules()
    local names = {}
    for name in pairs(MODULES) do names[#names + 1] = name end
    for name in pairs(WIDGETS) do names[#names + 1] = "widgets." .. name end
    table.sort(names)
    return names
end

----------------------------------------------------------------------------------------------
-- Start-up
----------------------------------------------------------------------------------------------

--- Loads the card data: every card database under assets/cards and the card / system strings.
--- Safe to call more than once. Returns the number of card databases that are open.
---@return integer databases
function ygo.loadCardData()
    local cards = ygo.cards
    if not cards.isOpen() then cards.openDirectory() end
    ygo.text.load()
    return cards.count()
end

--- Version of the loaded ocgcore library as "major.minor".
---@return string version
function ygo.coreVersion()
    local major, minor = ygo.Duel.version()
    return major .. "." .. minor
end

----------------------------------------------------------------------------------------------
-- Shortcuts for the most common things a script does
----------------------------------------------------------------------------------------------

--- The database Card for a code. Unknown codes give a placeholder Card (card.missing == true), never nil.
---@param code integer Card code (passcode)
---@return Card
function ygo.card(code)
    return ygo.Card.fromCode(code)
end

--- Cards whose name contains `query` (case-insensitive). limit: most results (default 50);
--- includeText: also search the effect text. Returns an array of Cards.
---@param query string
---@param limit? integer Default 50
---@param includeText? boolean Also search the effect text
---@return Card[]
function ygo.search(query, limit, includeText)
    return ygo.cards.searchByName(query, limit, includeText)
end

--- Reads a deck file. path: project-relative .ydk path (e.g. "decks/Cubic.ydk").
--- Returns { main, extra, side } arrays of card codes, or nil and an error message.
---@param path string Project-relative .ydk path
---@return Deck|nil deck
---@return string? error
function ygo.loadDeck(path)
    return ygo.deckFile.load(path)
end

--- Starts a duel between two decks and plays it until the core first needs an answer.
--- deckA, deckB: { main, extra } (as ygo.loadDeck returns); opts: more Match.new options (duel, shuffle).
--- Returns the Match: read match.request / match.snapshot, answer with match:respond(...).
---@param deckA Deck The deck of the player with core number 0
---@param deckB Deck The deck of the player with core number 1
---@param opts? {duel?: table, shuffle?: boolean} More Match.new options
---@return Match
function ygo.startMatch(deckA, deckB, opts)
    local options = {}
    for key, value in pairs(opts or {}) do options[key] = value end
    options.decks = { deckA, deckB }
    local match = ygo.Match.new(options)
    match:start()
    return match
end

----------------------------------------------------------------------------------------------
-- Hooks into the running game
----------------------------------------------------------------------------------------------

local duelStartListeners, duelEndListeners, boardListeners = {}, {}, {}
local openMatch = nil

--- Calls fn(match, screen) whenever a duel screen opens. match is the Match (nil when this game is the client
--- of a duel hosted elsewhere); screen is the duel scene (src/scenes/duel.lua). The cards are not drawn yet at
--- this point: animate them from ygo.onBoardUpdate.
---@param fn fun(match: Match|nil, screen: table)
function ygo.onDuelStart(fn)
    duelStartListeners[#duelStartListeners + 1] = fn
end

--- Calls fn(match, screen) each time the duel screen has placed the cards of a new field state (the first
--- frame of a duel, and after every change). Card sprites exist then, and the board's own moves have started,
--- so card:moveTo, card:scaleTo, card:setHighlight ... take effect on top of them.
---@param fn fun(match: Match|nil, screen: table)
function ygo.onBoardUpdate(fn)
    boardListeners[#boardListeners + 1] = fn
end

--- Calls fn(match, screen) when a duel screen closes (back to the menu).
---@param fn fun(match: Match|nil, screen: table)
function ygo.onDuelEnd(fn)
    duelEndListeners[#duelEndListeners + 1] = fn
end

--- The Match of the open duel screen, or nil (no duel open, or the duel runs on another computer).
---@return Match|nil
function ygo.currentMatch()
    return openMatch
end

--- Called by the duel screen when it opens. match: its Match or nil; screen: the scene.
---@param match Match|nil
---@param screen table
function ygo.duelStarted(match, screen)
    openMatch = match
    for _, fn in ipairs(duelStartListeners) do fn(match, screen) end
end

--- Called by the duel screen after it placed the cards of a new field state. match: its Match or nil; screen: the scene.
---@param match Match|nil
---@param screen table
function ygo.boardUpdated(match, screen)
    for _, fn in ipairs(boardListeners) do fn(match, screen) end
end

--- Called by the duel screen when it closes. match: its Match or nil; screen: the scene.
---@param match Match|nil
---@param screen table
function ygo.duelEnded(match, screen)
    for _, fn in ipairs(duelEndListeners) do fn(match, screen) end
    if openMatch == match then openMatch = nil end
end

return ygo
