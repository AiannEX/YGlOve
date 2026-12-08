-- Deck selection and editor scene.
-- Selecting a deck replaces the list with the editor; Escape returns to deck selection.
--
-- Editor layout (see Config.DECKEDIT in src/config.lua; modelled on deckedit.png):
--   left     big preview of the card under the mouse (or the selected one) with its name and text
--   centre   "Database": scrolling grid of search results, search box, Remove / Add buttons, Save + deck name
--   right    Main, Extra and Side Deck shown at the same time as grids of small cards
-- Add Selected (also right-click or double-click a database card) puts the card in the Extra Deck when
-- it is a Fusion / Synchro / Xyz / Link monster and in the Main Deck otherwise; hold Shift to send it to the
-- Side Deck instead. Right-click a card in a deck (or press Remove Selected) to take it out.
--
-- Drag and drop (left button; a press that does not move is just a click):
--   database -> a deck             adds the card where it is dropped (Extra Deck: only Fusion/Synchro/Xyz/Link)
--   deck -> the database panel     removes the card from the deck
--   deck -> a deck                 moves the card there; inside one deck that rearranges it
--   anywhere else, or Esc          cancels; the card flies back
-- Decks hold Card objects (src/engine/card.lua); only the .ydk file stores plain codes.

local Config = require("src.config")
local Card = require("src.engine.card")
local db = require("src.engine.db")
local flux = require("lib.flux")
local ydk = require("src.engine.ydk")
local gfx = require("src.ui.gfx")
local UI = require("src.ui.ui")
local Panel = require("src.ui.widgets.panel")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")
local ListRow = require("src.ui.widgets.listrow")
local TextField = require("src.ui.widgets.textfield")
local Checkbox = require("src.ui.widgets.checkbox")
local CardGrid = require("src.ui.widgets.cardgrid")
local CardView = require("src.ui.widgets.cardview")

local EDITOR = Config.DECKEDIT
local COLOR = Config.COLOR.DECKEDIT

local Scene = {}
Scene.__index = Scene

-- The check boxes under the search box: label and the Scene field each one toggles.
local CHECK_OPTIONS = {
    { label = "INCLUDE TEXT SEARCH", key = "includeText" },
    { label = "HIDE CARDS WITH NO IMAGE", key = "hideNoImage" },
}

----------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------

-- Deck name shown for a deck file. path: "decks/Name.ydk" -> "Name".
local function deckNameFromPath(path)
    return path:match("([^/]+)%.ydk$") or path
end

-- Reads every .ydk file into decks of Card objects. Returns an array of decks
-- ({ main, extra, side = arrays of Cards, path, name, missing = count of cards unknown to the database }).
local function loadDecks()
    love.filesystem.createDirectory("decks")

    local decks = {}
    for _, path in ipairs(ydk.list()) do
        local deck = ydk.load(path)
        if deck then
            -- the file stores codes; the editor works with Cards (unknown codes become placeholder Cards)
            local missing = 0
            for _, section in ipairs(EDITOR.SECTIONS) do
                local cards = {}
                for i, code in ipairs(deck[section.id] or {}) do
                    cards[i] = Card.fromCode(code)
                    if cards[i].missing then missing = missing + 1 end
                end
                deck[section.id] = cards
            end

            deck.path = path
            deck.name = deckNameFromPath(path)
            deck.missing = missing
            decks[#decks + 1] = deck
        end
    end
    return decks
end

-- Turns a typed deck name into something safe as a file name. name: string. Returns a string (may be empty).
local function safeFilename(name)
    name = (name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    name = name:gsub("%.ydk$", "")
    name = name:gsub("[/\\:%*%?\"<>|]", "_")
    name = name:gsub("%s+", " ")
    return name
end

-- The plain { main, extra, side } code lists that ydk.save writes. deck: a deck of Cards.
local function deckCodes(deck)
    local out = {}
    for _, section in ipairs(EDITOR.SECTIONS) do
        local codes = {}
        for i, card in ipairs(deck[section.id]) do codes[i] = card.code end
        out[section.id] = codes
    end
    return out
end

-- True while a Shift key is held (sends cards to the Side Deck).
local function shiftDown()
    return love.keyboard.isDown("lshift", "rshift")
end

-- Settings of a deck section. id: "main" | "extra" | "side".
local function sectionConfig(id)
    for _, section in ipairs(EDITOR.SECTIONS) do
        if section.id == id then return section end
    end
end

-- True when a stage point is over the database panel. x, y: stage pixels.
local function overDatabase(x, y)
    local dbLayout = EDITOR.DB
    return x >= dbLayout.PANEL_X and x <= dbLayout.PANEL_X + dbLayout.PANEL_W and y >= dbLayout.PANEL_Y and y <= dbLayout.PANEL_Y + dbLayout.PANEL_H
end

-- First font size of `sizes` (largest first) in which `str` fits on one line of `width` pixels.
local function fitSize(str, width, sizes)
    for _, size in ipairs(sizes) do
        if UI.textWidth(str, size) <= width then return size end
    end
    return sizes[#sizes]
end

-- Outline of a rectangle drawn inside it. color: palette entry; x, y, width, height: pixels; radius: corner; width: line.
local function borderRect(color, x, y, width, height, radius, lineWidth)
    love.graphics.setLineWidth(lineWidth)
    gfx.color(color)
    love.graphics.rectangle("line", x + lineWidth / 2, y + lineWidth / 2, width - lineWidth, height - lineWidth, radius, radius)
    love.graphics.setLineWidth(1)
end

----------------------------------------------------------------------------------------------
-- Scene state
----------------------------------------------------------------------------------------------

-- Creates the scene and shows the deck list. switch: scene switcher from main.lua; mode: unused ("local").
function Scene.new(switch, mode)
    local self = setmetatable({
        switch = switch,
        mode = mode or "local",
        mx = 0,
        my = 0,
        decks = loadDecks(),
        view = "select",
        selectedDeck = nil,
        selectedCard = nil,        -- card picked in the database (or clicked in a deck): what Add Selected adds
        selectedDeckCard = nil,    -- { section = "main"|"extra"|"side", index = n }: what Remove Selected removes
        searchText = "",
        includeText = false,       -- "include text search": also match the effect text
        hideNoImage = true,       -- "hide cards with no image"
        searchResults = {},
        deckName = EDITOR.NEW_DECK_NAME,
        status = "",
        statusTime = 0,
        press = nil,               -- a card the left button went down on: it becomes a drag once the mouse moves
        drag = nil,                -- the card being dragged: { source, card, section, index, ghost, target }
        fadingGhosts = {},         -- cancelled drags flying back
        grids = {},                -- deck section grids by id
        countLabels = {},
    }, Scene)

    self:showSelection()
    return self
end

-- Removes every widget of the scene.
function Scene:destroy()
    self:destroyStages()
end

-- Removes the stage(s) that are on screen.
function Scene:destroyStages()
    if self.selectStage then self.selectStage:destroy() self.selectStage = nil end
    if self.editorStage then self.editorStage:destroy() self.editorStage = nil end
    self.grids, self.countLabels = {}, {}
    self.dbGrid = nil
    self.shownCard = nil
end

-- Shows a message in the editor for a few seconds. message: string.
function Scene:setStatus(message)
    self.status = message or ""
    self.statusTime = love.timer.getTime()
    if self.statusLabel then self.statusLabel:setText(self.status) end
end

-- Runs the card search with the current text / options and shows the results in the database grid.
function Scene:refreshSearch()
    if self.hideNoImage then
        -- pictures are not in the database, so look through more matches and keep the ones that have art
        local found = db.searchByName(self.searchText or "", EDITOR.FILTER_SCAN_LIMIT, self.includeText)
        local results = {}
        for _, card in ipairs(found) do
            if gfx.hasImage(card.code) then
                results[#results + 1] = card
                if #results >= EDITOR.SEARCH_LIMIT then break end
            end
        end
        self.searchResults = results
    else
        self.searchResults = db.searchByName(self.searchText or "", EDITOR.SEARCH_LIMIT, self.includeText)
    end
    if self.dbGrid then
        self.dbGrid:setItems(self.searchResults)
        self.dbGrid:setScroll(0)
        self.dbCount:setText(("%d results"):format(#self.searchResults))
    end
end

-- Pushes the deck's cards and counts into the section grids (call after any change to the deck).
function Scene:refreshGrids()
    if not self.selectedDeck then return end
    for _, cfg in ipairs(EDITOR.SECTIONS) do
        local cards = self.selectedDeck[cfg.id]
        local grid = self.grids[cfg.id]
        if grid then
            grid:setItems(cards)
            local label = self.countLabels[cfg.id]
            label:setText(("%d/%d"):format(#cards, cfg.max))
            label:setColor(#cards > cfg.max and COLOR.OVER_LIMIT or COLOR.COUNT_TEXT)
        end
    end
end

-- Opens the editor for a deck of the list. index: position in self.decks.
function Scene:openDeck(index)
    local deck = self.decks[index]
    if not deck then return end

    self.selectedDeck = deck
    self.deckName = deck.name
    self.searchText = ""
    self.status = ""
    self:showEditor()
end

-- Opens the editor with an empty deck.
function Scene:createDeck()
    self.selectedDeck = { main = {}, extra = {}, side = {}, path = nil, name = EDITOR.NEW_DECK_NAME, missing = 0 }
    self.deckName = EDITOR.NEW_DECK_NAME
    self.searchText = ""
    self:showEditor()
    self:setStatus("New deck")
end

-- Leaves the editor and shows the (reloaded) deck list.
function Scene:backToSelection()
    self.press, self.drag = nil, nil
    self.selectedDeck = nil
    self.selectedCard = nil
    self.selectedDeckCard = nil
    self.decks = loadDecks()
    self.status = ""
    self:showSelection()
end

-- Why `card` may not go into deck section `id`, or nil when it may. `fromId` is the section it is moving
-- out of (a move inside one section never runs into that section's limit).
function Scene:placementProblem(card, id, fromId)
    local cfg = sectionConfig(id)
    if id == "main" and card:isExtraDeck() then
        return "Fusion, Synchro, Xyz and Link monsters go in the Extra Deck or the Side Deck"
    end
    if id == "extra" and not card:isExtraDeck() then
        return "Only Fusion, Synchro, Xyz and Link monsters can go in the Extra Deck"
    end
    if fromId ~= id and #self.selectedDeck[id] >= cfg.max then
        return ("%s is full (%d cards)"):format(cfg.label, cfg.max)
    end
end

-- Puts `card` into section `id` at `index` (default: the end), selects it there and scrolls to it.
-- Returns the index it ended up at.
function Scene:insertCard(card, id, index)
    local section = self.selectedDeck[id] --[[@as Card[] ]]
    index = math.max(1, math.min(index or #section + 1, #section + 1))
    table.insert(section, index, card)
    self.selectedDeckCard = { section = id, index = index }
    self:refreshGrids()
    self.grids[id]:ensureVisible(index)
    return index
end

-- Adds a card to the Extra Deck (Fusion / Synchro / Xyz / Link), the Main Deck, or the Side Deck (toSide).
-- card: a Card; toSide: boolean.
function Scene:addCard(card, toSide)
    if not card or not self.selectedDeck then return end

    local id = toSide and "side" or (card:isExtraDeck() and "extra" or "main")
    local problem = self:placementProblem(card, id)
    if problem then
        self:setStatus(problem)
        return
    end

    self:insertCard(card, id)
    self:setStatus(("Added %s to the %s"):format(card:displayName(), sectionConfig(id).label))
end

-- The Card selected in a deck, or nil.
function Scene:selectedDeckCardObject()
    local selected = self.selectedDeckCard
    return selected and self.selectedDeck and self.selectedDeck[selected.section][selected.index] or nil
end

-- Takes the selected deck card out of its deck.
function Scene:removeSelectedCard()
    local selected = self.selectedDeckCard
    if not selected or not self.selectedDeck then return end
    local section = self.selectedDeck[selected.section] --[[@as Card[] ]]
    if not section[selected.index] then return end

    local removed = table.remove(section, selected.index)
    self.selectedDeckCard = nil
    self:refreshGrids()
    self:setStatus("Removed " .. removed:displayName())
end

-- Writes the deck to decks/<name>.ydk and reloads the list.
function Scene:saveDeck()
    if not self.selectedDeck then return end

    local name = safeFilename(self.deckName)
    if name == "" then
        self:setStatus("Enter a deck name")
        return
    end

    local path = self.selectedDeck.path
    if not path then
        path = "decks/" .. name .. ".ydk"
        if love.filesystem.getInfo(path) then
            self:setStatus("A deck with that filename already exists")
            return
        end
    end

    local ok, err = ydk.save(path, deckCodes(self.selectedDeck))
    if not ok then
        self:setStatus("Save failed: " .. tostring(err))
        return
    end
    local where = ydk.realPath(path)

    self.selectedDeck.path = path
    self.selectedDeck.name = deckNameFromPath(path)
    self.deckName = self.selectedDeck.name
    self.nameField:setText(self.deckName)
    self:setStatus("Saved to " .. where)
    self.decks = loadDecks()
    for _, deck in ipairs(self.decks) do
        if deck.path == path then
            -- keep editing the freshly loaded copy (its cards are what is on disk)
            self.selectedDeck = deck
            self.selectedDeckCard = nil
            self:refreshGrids()
            break
        end
    end
end

----------------------------------------------------------------------------------------------
-- Deck list ("select" view)
----------------------------------------------------------------------------------------------

-- Builds the deck list screen (title, one row per deck, Create and Back buttons).
function Scene:showSelection()
    self:destroyStages()
    self.view = "select"
    local selectLayout = EDITOR.SELECT
    local stage = UI.newStage("deckedit_select", Config.COLOR.BACKGROUND)
    self.selectStage = stage
    Label.new({ parent = stage, x = 0, y = selectLayout.TITLE_Y, w = UI.W, text = "Deck Editor", size = selectLayout.TITLE_FONT,
        color = Config.COLOR.TITLE, align = "center" })
    Label.new({ parent = stage, x = 0, y = selectLayout.SUBTITLE_Y, w = UI.W, text = "Select a deck to edit or create a new one",
        size = selectLayout.SUBTITLE_FONT, color = Config.COLOR.SUBTITLE, align = "center" })
    Panel.standard({ parent = stage, x = selectLayout.PANEL.X, y = selectLayout.PANEL.Y, w = selectLayout.PANEL.W, h = selectLayout.PANEL.H, alpha = selectLayout.PANEL.ALPHA })

    if #self.decks == 0 then
        Label.new({ parent = stage, x = selectLayout.EMPTY_X, y = selectLayout.EMPTY_Y, w = selectLayout.EMPTY_W, size = selectLayout.EMPTY_FONT,
            color = Config.COLOR.WARNING, align = "center", text = "No decks found. Create a new deck to get started." })
    end
    for i, deck in ipairs(self.decks) do
        local y = selectLayout.ROW_Y + (i - 1) * selectLayout.ROW_PITCH
        if y + selectLayout.ROW_H > selectLayout.ROW_BOTTOM then break end
        local row = ListRow.new({ parent = stage, x = selectLayout.ROW_X, y = y, w = selectLayout.ROW_W, h = selectLayout.ROW_H, label = deck.name,
            -- Deck row click: opens deck number i in the editor. i: index of the deck in the list.
            size = selectLayout.NAME_FONT, onClick = function() self:openDeck(i) end })
        Label.new({ parent = row, x = selectLayout.COUNTS_X, y = selectLayout.INFO_Y, w = selectLayout.COUNTS_W, size = selectLayout.INFO_FONT, color = Config.COLOR.TEXT_DIM,
            align = "right", text = ("%d Main  /  %d Extra  /  %d Side"):format(#deck.main, #deck.extra, #deck.side) })
        if deck.missing > 0 then
            Label.new({ parent = row, x = selectLayout.MISSING_X, y = selectLayout.INFO_Y, w = selectLayout.MISSING_W, size = selectLayout.INFO_FONT,
                color = Config.COLOR.WARNING, align = "right", text = deck.missing .. " missing from database" })
        end
    end

    Button.new({ parent = stage, x = selectLayout.CREATE.X, y = selectLayout.CREATE.Y, w = selectLayout.CREATE.W, h = selectLayout.CREATE.H, label = "Create New Deck",
        -- Create button click: makes a new empty deck and opens it.
        size = selectLayout.CREATE.FONT, onClick = function() self:createDeck() end })
    Button.new({ parent = stage, x = selectLayout.BACK.X, y = selectLayout.BACK.Y, w = selectLayout.BACK.W, h = selectLayout.BACK.H, label = "Back",
        -- Back button click: returns to the main menu.
        size = selectLayout.BACK.FONT, onClick = function() self.switch("menu") end })
end

----------------------------------------------------------------------------------------------
-- Editor widgets
----------------------------------------------------------------------------------------------

-- Builds the editor screen for self.selectedDeck.
function Scene:showEditor()
    self:destroyStages()
    self.view = "editor"
    self.selectedCard, self.selectedDeckCard = nil, nil
    self.press, self.drag = nil, nil
    local stage = UI.newStage("deckedit_editor", COLOR.BACKGROUND)
    self.editorStage = stage
    self:buildPreview(stage)
    self:buildDatabase(stage)
    self:buildSearch(stage)
    self:buildButtons(stage)
    self:buildInfo(stage)
    for _, cfg in ipairs(EDITOR.SECTIONS) do self:buildSection(stage, cfg) end
    self:refreshSearch()
    self:refreshGrids()
    self:setPreview(nil, true)
end

-- Builds the card preview panel on the left. stage: the editor's root element.
function Scene:buildPreview(stage)
    local previewLayout = EDITOR.PREVIEW
    local innerW = previewLayout.W - previewLayout.PAD * 2
    Panel.new({ parent = stage, x = previewLayout.X, y = previewLayout.Y, w = previewLayout.W, h = previewLayout.H, fill = COLOR.PANEL, radius = previewLayout.RADIUS })
    self.previewHint = Label.new({ parent = stage, x = previewLayout.X + previewLayout.PAD, y = previewLayout.HINT_Y, w = innerW, h = 60, size = previewLayout.HINT_FONT,
        color = COLOR.MUTED_TEXT, align = "center", wrap = true, text = "Select a card from the database or a deck." })
    self.previewName = Label.new({ parent = stage, x = previewLayout.X + previewLayout.PAD, y = previewLayout.NAME_Y, w = innerW, h = previewLayout.NAME_H,
        size = previewLayout.NAME_FONTS[1], color = COLOR.TEXT, align = "center", valign = "middle" })
    self.previewImage = CardView.new({ parent = stage, x = previewLayout.IMAGE_X, y = previewLayout.IMAGE_Y, w = previewLayout.IMAGE_W, h = previewLayout.IMAGE_H, blank = true })
    self.previewDesc = Label.new({ parent = stage, x = previewLayout.X + previewLayout.PAD, y = previewLayout.DESC_Y, w = innerW,
        h = UI.H - previewLayout.DESC_Y - previewLayout.DESC_BOTTOM_MARGIN, size = previewLayout.DESC_FONTS[1], color = COLOR.TEXT, wrap = true })
end

-- Builds the database panel (search results grid, title, result count). stage: the editor's root element.
function Scene:buildDatabase(stage)
    local dbLayout = EDITOR.DB
    Panel.new({ parent = stage, x = dbLayout.PANEL_X, y = dbLayout.PANEL_Y, w = dbLayout.PANEL_W, h = dbLayout.PANEL_H, fill = COLOR.PANEL, radius = dbLayout.RADIUS })
    Panel.new({ parent = stage, x = dbLayout.PANEL_X + dbLayout.BORDER, y = dbLayout.PANEL_Y + dbLayout.BORDER, w = dbLayout.PANEL_W - dbLayout.BORDER * 2,
        h = dbLayout.PANEL_H - dbLayout.BORDER * 2, fill = COLOR.BACKGROUND, radius = dbLayout.RADIUS - dbLayout.BORDER / 2 })
    self.dbGrid = CardGrid.new({
        parent = stage, x = dbLayout.PANEL_X, y = dbLayout.PANEL_Y, w = dbLayout.PANEL_W, h = dbLayout.PANEL_H,
        columns = dbLayout.COLUMNS, cardW = dbLayout.CARD_W, cardH = dbLayout.CARD_H, pitchX = dbLayout.PITCH_X, pitchY = dbLayout.PITCH_Y,
        view = { x = dbLayout.VIEW_X - dbLayout.PANEL_X, y = dbLayout.VIEW_Y - dbLayout.PANEL_Y, w = dbLayout.VIEW_W, h = dbLayout.VIEW_H },
        origin = { x = dbLayout.GRID_X - dbLayout.PANEL_X, y = dbLayout.GRID_Y - dbLayout.PANEL_Y },
        scrollbar = { x = dbLayout.SCROLLBAR_X - dbLayout.PANEL_X, y = dbLayout.SCROLLBAR_INSET, w = dbLayout.SCROLLBAR_W,
            h = dbLayout.PANEL_H - dbLayout.SCROLLBAR_INSET * 2, minThumb = dbLayout.SCROLLBAR_MIN_THUMB, radius = dbLayout.SCROLLBAR_RADIUS,
            grab = dbLayout.SCROLLBAR_GRAB, color = COLOR.SCROLLBAR },
        frame = { color = COLOR.SELECTED_FRAME, margin = dbLayout.FRAME_MARGIN, width = dbLayout.FRAME_WIDTH },
        -- Marks database cards with the selection frame. _: card number (unused); item: the card.
        selected = function(_, item) return self.selectedCard ~= nil and self.selectedCard.code == item.code end,
        -- A mouse button went down on the database grid; handled by Scene:pressDatabase. index: card number or nil; button: 1|2; x, y: stage pixels.
        onPress = function(index, button, x, y) self:pressDatabase(index, button, x, y) end,
    })
    Label.new({ parent = stage, x = dbLayout.TITLE_X, y = dbLayout.TITLE_Y, w = dbLayout.PANEL_W, text = "Database", size = EDITOR.TITLE_FONT,
        color = COLOR.TITLE_TEXT, outline = COLOR.TITLE_OUTLINE, outlineSize = EDITOR.TITLE_OUTLINE })
    self.dbCount = Label.new({ parent = stage, x = dbLayout.COUNT_RIGHT - dbLayout.COUNT_W, y = dbLayout.COUNT_Y, w = dbLayout.COUNT_W,
        size = dbLayout.COUNT_FONT, color = COLOR.COUNT_TEXT, align = "right", text = "0 results" })
end

-- Builds the search box and the two check boxes under it. stage: the editor's root element.
function Scene:buildSearch(stage)
    local searchLayout = EDITOR.SEARCH
    local searchRect = searchLayout.RECT
    self.searchField = TextField.new({
        parent = stage, x = searchRect.x, y = searchRect.y, w = searchRect.w, h = searchRect.h, text = self.searchText, size = searchLayout.FONT,
        placeholder = "Search by card name...", look = "DECKEDIT", radius = searchLayout.RADIUS, borderWidth = searchLayout.BORDER,
        padX = EDITOR.FIELD_PAD,
        -- The search text changed: stores it and searches again. text: the new text.
        onChange = function(text)
            self.searchText = text
            self:refreshSearch()
        end,
        -- Enter in the search box: gives up keyboard focus.
        onSubmit = function() self.searchField:blur() end,
    })
    local checkboxLayout = searchLayout.CHECKBOX
    self.checkboxes = {}
    for i, option in ipairs(CHECK_OPTIONS) do
        local labelY = searchLayout.FIRST_LABEL_Y + (i - 1) * searchLayout.ROW_PITCH
        self.checkboxes[i] = Checkbox.new({
            parent = stage, x = searchLayout.LABEL_X, y = labelY + searchLayout.CHECK_HIT_DY, h = searchLayout.CHECK_HIT_H, label = option.label,
            size = searchLayout.LABEL_FONT, color = COLOR.TEXT, accent = COLOR.ACCENT, boxRight = true, checked = self[option.key],
            box = { w = checkboxLayout.w, h = checkboxLayout.h, radius = checkboxLayout.radius, border = checkboxLayout.border, gap = checkboxLayout.label_gap },
            -- A check box was toggled: stores the value in the matching option and searches again. value: true when ticked.
            onChange = function(value)
                self[option.key] = value
                self:refreshSearch()
            end,
        })
    end
end

-- Builds the Remove / Add / Save / Back buttons and the deck name box. stage: the editor's root element.
function Scene:buildButtons(stage)
    local buttonLayout = EDITOR.BUTTONS
    self.removeButton = Button.new({ parent = stage, x = buttonLayout.REMOVE.x, y = buttonLayout.REMOVE.y, w = buttonLayout.REMOVE.w, h = buttonLayout.REMOVE.h,
        label = "Remove\nSelected", size = buttonLayout.SMALL_FONT, style = "EDIT_REMOVE", radius = EDITOR.BUTTON_RADIUS, enabled = false,
        -- Remove Selected button: takes the selected deck card out of the deck.
        onClick = function() self:removeSelectedCard() end })
    self.addButton = Button.new({ parent = stage, x = buttonLayout.ADD.x, y = buttonLayout.ADD.y, w = buttonLayout.ADD.w, h = buttonLayout.ADD.h,
        label = "Add\nSelected", size = buttonLayout.SMALL_FONT, style = "EDIT_ADD", radius = EDITOR.BUTTON_RADIUS, enabled = false,
        -- Add Selected button: adds the selected database card (to the Side Deck while Shift is held).
        onClick = function() if self.selectedCard then self:addCard(self.selectedCard, shiftDown()) end end })
    Button.new({ parent = stage, x = buttonLayout.SAVE.x, y = buttonLayout.SAVE.y, w = buttonLayout.SAVE.w, h = buttonLayout.SAVE.h, label = "Save Deck",
        -- Save button click: writes the current deck to its .ydk file.
        size = buttonLayout.BIG_FONT, style = "EDIT_ACCENT", radius = EDITOR.BUTTON_RADIUS, onClick = function() self:saveDeck() end })
    self.nameField = TextField.new({
        parent = stage, x = buttonLayout.NAME.x, y = buttonLayout.NAME.y, w = buttonLayout.NAME.w, h = buttonLayout.NAME.h, text = self.deckName, size = buttonLayout.BIG_FONT,
        placeholder = "Deck name", look = "DECKEDIT", radius = EDITOR.NAME_RADIUS, borderWidth = EDITOR.NAME_BORDER,
        padX = EDITOR.FIELD_PAD, align = "center", maxLength = EDITOR.NAME_MAX_LENGTH,
        -- The deck name changed. text: the new name.
        onChange = function(text) self.deckName = text end,
        -- Enter in the name box: gives up keyboard focus.
        onSubmit = function() self.nameField:blur() end,
    })
    Button.new({ parent = stage, x = buttonLayout.BACK.x, y = buttonLayout.BACK.y, w = buttonLayout.BACK.w, h = buttonLayout.BACK.h, label = "Back", size = buttonLayout.BACK.FONT,
        -- Back button click: leaves the editor and returns to the deck list.
        style = "EDIT_PANEL", radius = EDITOR.BUTTON_RADIUS, onClick = function() self:backToSelection() end })
end

-- Builds the card info text and the status line. stage: the editor's root element.
function Scene:buildInfo(stage)
    local infoLayout = EDITOR.INFO
    self.infoLabel = Label.new({ parent = stage, x = infoLayout.X, y = infoLayout.Y, w = infoLayout.W, h = UI.H - infoLayout.Y, size = infoLayout.FONT,
        color = COLOR.TEXT, wrap = true })
    self.statusLabel = Label.new({ parent = stage, x = infoLayout.STATUS_X, y = infoLayout.STATUS_Y, w = infoLayout.STATUS_W, size = infoLayout.STATUS_FONT,
        color = COLOR.STATUS_TEXT, text = self.status })
end

-- Builds one deck panel on the right (Main / Extra / Side). stage: the editor's root element; cfg: an entry of EDITOR.SECTIONS.
function Scene:buildSection(stage, cfg)
    local rightLayout = EDITOR.RIGHT
    Panel.new({ parent = stage, x = rightLayout.X, y = cfg.y, w = rightLayout.W, h = cfg.h, fill = COLOR.PANEL, radius = rightLayout.RADIUS })
    Panel.new({ parent = stage, x = rightLayout.X + rightLayout.BORDER, y = cfg.y + rightLayout.BORDER, w = rightLayout.W - rightLayout.BORDER * 2, h = cfg.h - rightLayout.BORDER * 2,
        fill = COLOR.BACKGROUND, radius = rightLayout.RADIUS - rightLayout.BORDER / 2 })
    self.grids[cfg.id] = CardGrid.new({
        parent = stage, x = rightLayout.X, y = cfg.y, w = rightLayout.W, h = cfg.h,
        columns = EDITOR.DECK_COLUMNS, cardW = rightLayout.CARD_W, cardH = rightLayout.CARD_H, pitchX = rightLayout.PITCH_X, pitchY = rightLayout.PITCH_Y,
        view = { x = rightLayout.BORDER, y = rightLayout.BORDER, w = rightLayout.W - rightLayout.BORDER * 2, h = cfg.h - rightLayout.BORDER * 2 },
        origin = { x = rightLayout.CARDS_X - rightLayout.X, y = rightLayout.CARDS_DY },
        rows = cfg.rows, snap = true, centerPartial = EDITOR.CENTER_PARTIAL_ROWS,
        scrollbar = { x = rightLayout.W - rightLayout.BORDER - rightLayout.SCROLL_W - rightLayout.SCROLL_RIGHT, y = rightLayout.BORDER + rightLayout.SCROLL_INSET, w = rightLayout.SCROLL_W,
            h = cfg.h - rightLayout.BORDER * 2 - rightLayout.SCROLL_INSET * 2, minThumb = rightLayout.SCROLL_MIN, radius = rightLayout.SCROLL_W / 2,
            color = COLOR.SCROLLBAR, draggable = false },
        frame = { color = COLOR.SELECTED_FRAME, margin = rightLayout.FRAME_MARGIN, width = rightLayout.FRAME_WIDTH },
        -- Marks the selected deck card with the selection frame. i: card number inside this section.
        selected = function(i)
            local selected = self.selectedDeckCard
            return selected ~= nil and selected.section == cfg.id and selected.index == i
        end,
        -- A mouse button went down on this deck section; handled by Scene:pressDeck. index: card number or nil; button: 1|2; x, y: stage pixels.
        onPress = function(index, button, x, y) self:pressDeck(cfg.id, index, button, x, y) end,
    })
    Label.new({ parent = stage, x = rightLayout.TITLE_X, y = cfg.y + rightLayout.TITLE_DY, w = rightLayout.W, text = cfg.label, size = EDITOR.TITLE_FONT,
        color = COLOR.TITLE_TEXT, outline = COLOR.TITLE_OUTLINE, outlineSize = EDITOR.TITLE_OUTLINE })
    self.countLabels[cfg.id] = Label.new({ parent = stage, x = rightLayout.X, y = cfg.y + rightLayout.COUNT_DY, w = rightLayout.W - rightLayout.COUNT_RIGHT,
        size = rightLayout.COUNT_FONT, color = COLOR.COUNT_TEXT, align = "right" })
end

-- The card shown in the preview: the one being dragged or under the mouse, else the selected one.
function Scene:previewCard()
    if self.drag then return self.drag.card end
    if self.hoverCard then return self.hoverCard end
    if self.selectedCard then return self.selectedCard end
    return self:selectedDeckCardObject()
end

-- Shows a card in the preview panel and info block. card: a Card or nil; force: redraw even if unchanged.
function Scene:setPreview(card, force)
    if card == self.shownCard and not force then return end
    self.shownCard = card
    local previewLayout = EDITOR.PREVIEW
    self.previewHint:setVisible(card == nil)
    self.previewName:setVisible(card ~= nil)
    self.previewImage:setVisible(card ~= nil)
    self.previewDesc:setVisible(card ~= nil)
    if not card then
        self.infoLabel:setText("")
        return
    end

    local name = card:displayName()
    self.previewName:setSize(fitSize(name, previewLayout.W - previewLayout.PAD * 2, previewLayout.NAME_FONTS))
    self.previewName:setText(name)
    self.previewImage:setCard(card.code)

    -- effect text: shrink the font until it fits above the bottom of the screen
    local str = card:descriptionText()
    local width = previewLayout.W - previewLayout.PAD * 2
    local size = previewLayout.DESC_FONTS[#previewLayout.DESC_FONTS]
    for _, candidate in ipairs(previewLayout.DESC_FONTS) do
        if previewLayout.DESC_Y + UI.wrappedHeight(str, candidate, width) <= UI.H - previewLayout.DESC_BOTTOM_MARGIN then
            size = candidate
            break
        end
    end
    self.previewDesc:setSize(size)
    self.previewDesc:setText(str)
    self.infoLabel:setText(table.concat(card:infoBlock(), "\n"))
end

----------------------------------------------------------------------------------------------
-- Drag and drop
----------------------------------------------------------------------------------------------

-- The deck section under a stage point (the border strips where two panels meet belong to the inner one).
-- x, y: stage pixels. Returns an entry of EDITOR.SECTIONS or nil.
function Scene:sectionAt(x, y)
    local rightLayout = EDITOR.RIGHT
    if x < rightLayout.X or x > rightLayout.X + rightLayout.W then return nil end
    for _, cfg in ipairs(EDITOR.SECTIONS) do
        if y >= cfg.y + rightLayout.BORDER and y <= cfg.y + cfg.h - rightLayout.BORDER then return cfg end
    end
    for _, cfg in ipairs(EDITOR.SECTIONS) do
        if y >= cfg.y and y <= cfg.y + cfg.h then return cfg end
    end
end

-- What dropping the dragged card at the mouse would do: nil (nothing there), or
-- { kind = "database" } (remove it from the deck) / { kind = "section", section, index, valid, reason }.
-- drag: the current drag.
function Scene:dropTarget(drag)
    local x, y = self.mx, self.my
    if overDatabase(x, y) then
        if drag.source == "deck" then return { kind = "database", valid = true } end
        return nil
    end
    local cfg = self:sectionAt(x, y)
    if not cfg then return nil end
    local reason = self:placementProblem(drag.card, cfg.id, drag.source == "deck" and drag.section or nil)
    return { kind = "section", section = cfg.id, index = self.grids[cfg.id]:insertIndexAt(x, y), valid = reason == nil, reason = reason }
end

-- Turns the pending press into a drag: a ghost of the card now follows the mouse.
function Scene:startDrag()
    local press, dragLayout = self.press, EDITOR.DRAG
    local ghost = { x = self.mx, y = self.my, w = press.w, h = press.h, alpha = dragLayout.GHOST_ALPHA }
    self.drag = { source = press.source, card = press.card, section = press.section, index = press.index, origin = { x = press.cx, y = press.cy }, ghost = ghost }
    if press.source == "deck" then self.grids[press.section]:setFaded(press.index) end
    -- a card taken from the big database grid shrinks to the size it will have in a deck
    flux.to(ghost, dragLayout.SHRINK_TIME, { w = EDITOR.RIGHT.CARD_W, h = EDITOR.RIGHT.CARD_H }):ease("quadout")
end

-- Clears the marks a drag leaves on the grids (faded source card, insertion bar).
function Scene:clearDragMarks()
    for _, grid in pairs(self.grids) do
        grid:setFaded(nil)
        grid:setMarker(nil)
    end
end

-- Ends the drag without changing any deck; the ghost flies back to where the card came from.
-- drag: the drag to cancel (default: the current one).
function Scene:cancelDrag(drag)
    drag = drag or self.drag
    self.drag, self.press = nil, nil
    self:clearDragMarks()
    if not drag then return end
    local ghost, fading = drag.ghost, self.fadingGhosts
    ghost.card = drag.card
    fading[#fading + 1] = ghost
    -- Tween completion: removes the finished ghost from the fading list.
    flux.to(ghost, EDITOR.DRAG.RETURN_TIME, { x = drag.origin.x, y = drag.origin.y, alpha = 0 }):ease("quadout"):oncomplete(function()
        for i, entry in ipairs(fading) do
            if entry == ghost then table.remove(fading, i) break end
        end
    end)
end

-- Carries out a drop that dropTarget() said is fine. drag: the drag; target: what dropTarget returned.
function Scene:performDrop(drag, target)
    local card = drag.card
    if target.kind == "database" then
        self.selectedDeckCard = { section = drag.section, index = drag.index }
        self:removeSelectedCard()
        return
    end

    local cfg = sectionConfig(target.section)
    if drag.source == "db" then
        self:insertCard(card, target.section, target.index)
        self:setStatus(("Added %s to the %s"):format(card:displayName(), cfg.label))
        return
    end

    -- a card of a deck moves to another place in the same deck or to another deck
    local from = self.selectedDeck[drag.section]
    local index = target.index
    if drag.section == target.section and index > drag.index then index = index - 1 end
    if drag.section == target.section and index == drag.index then return end -- dropped where it already is

    table.remove(from, drag.index)
    self:insertCard(card, target.section, index)
    if drag.section == target.section then
        self:setStatus(("Moved %s"):format(card:displayName()))
    else
        self:setStatus(("Moved %s to the %s"):format(card:displayName(), cfg.label))
    end
end

-- The mouse button was let go during a drag: drop the card (or send it back when the drop is not allowed).
function Scene:finishDrag()
    local drag = self.drag
    self.drag, self.press = nil, nil
    self:clearDragMarks()
    if not drag then return end
    local target = self:dropTarget(drag)
    if target and target.valid then
        self:performDrop(drag, target)
    else
        if target and target.reason then self:setStatus(target.reason) end
        self:cancelDrag(drag)
    end
end

-- A mouse button went down on the database grid. index: card number or nil (empty space); button: 1 | 2;
-- x, y: stage pixels.
function Scene:pressDatabase(index, button, x, y)
    if UI.isTyping() then UI.clearFocus() end
    -- (FlexLove also reports a press for every grid the mouse enters while a button is held; those are ignored)
    if self.drag or self.press or not index then return end
    local card = self.searchResults[index]
    if not card then return end

    if button == 2 then
        -- right-click a database card to add it (Shift: to the Side Deck)
        self.selectedCard = card
        self:addCard(card, shiftDown())
        return
    end
    if button ~= 1 then return end

    -- select it (double-click adds it); moving the mouse with the button held drags it
    local now = love.timer.getTime()
    local again = self.lastClick and self.lastClick.code == card.code and now - self.lastClick.time < EDITOR.DOUBLE_CLICK_SECONDS
    self.selectedCard = card
    if again then
        self:addCard(card, shiftDown())
        self.lastClick = nil
    else
        local rect = self.dbGrid:slotRect(index)
        self.lastClick = { code = card.code, time = now }
        self.press = { source = "db", card = card, x = x, y = y, cx = rect.x + rect.w / 2, cy = rect.y + rect.h / 2,
            w = rect.w, h = rect.h }
    end
end

-- A mouse button went down on a deck grid. id: section id; index: card number or nil; button: 1 | 2;
-- x, y: stage pixels.
function Scene:pressDeck(id, index, button, x, y)
    if UI.isTyping() then UI.clearFocus() end
    -- (FlexLove also reports a press for every grid the mouse enters while a button is held; those are ignored)
    if self.drag or self.press or not index then return end
    local card = self.selectedDeck[id][index]
    if not card then return end

    self.selectedDeckCard = { section = id, index = index }
    if button == 2 then
        -- right-click a deck card to remove it
        self:removeSelectedCard()
        return
    end
    if button ~= 1 then return end

    -- select it; moving the mouse with the button held drags it
    self.selectedCard = card
    local rect = self.grids[id]:slotRect(index)
    self.press = { source = "deck", card = card, section = id, index = index, x = x, y = y,
        cx = rect.x + rect.w / 2, cy = rect.y + rect.h / 2, w = rect.w, h = rect.h }
end

----------------------------------------------------------------------------------------------
-- Frame loop and input
----------------------------------------------------------------------------------------------

-- Per-frame work: starts and follows drags, updates hover / preview / button states. dt: seconds since the last frame.
function Scene:update(dt)
    if self.view ~= "editor" or not self.editorStage then return end
    local mx, my = UI.mouse()
    self.mx, self.my = mx, my
    local down = love.mouse.isDown(1)

    self.dbGrid:update(mx, my, false)
    for _, grid in pairs(self.grids) do grid:update(mx, my, false) end

    -- a press that moved far enough becomes a drag
    local press = self.press
    if press and not self.drag then
        local dx, dy = mx - press.x, my - press.y
        if not down then
            self.press = nil
        elseif dx * dx + dy * dy > EDITOR.DRAG.THRESHOLD * EDITOR.DRAG.THRESHOLD then
            self:startDrag()
        end
    end
    if self.drag then
        if down then
            self.drag.ghost.x, self.drag.ghost.y = mx, my
            self.drag.target = self:dropTarget(self.drag)
            for _, grid in pairs(self.grids) do grid:setMarker(nil) end
            local target = self.drag.target
            if target and target.kind == "section" and target.valid then
                self.grids[target.section]:setMarker(target.index)
            end
        else
            self:finishDrag() -- also covers a button released outside the window
        end
    end

    -- which card is the mouse over?
    self.hoverCard = nil
    if self.dbGrid.hoverIndex then self.hoverCard = self.searchResults[self.dbGrid.hoverIndex] end
    for id, grid in pairs(self.grids) do
        if grid.hoverIndex then self.hoverCard = self.selectedDeck[id][grid.hoverIndex] or self.hoverCard end
    end
    self:setPreview(self:previewCard())

    self.removeButton:setEnabled(self.selectedDeckCard ~= nil)
    self.addButton:setEnabled(self.selectedCard ~= nil)
    if self.status ~= "" and love.timer.getTime() - self.statusTime >= EDITOR.STATUS_SECONDS then
        self.status = ""
        self.statusLabel:setText("")
    end
end

-- Paints what floats above the widgets: drop outlines and the dragged card. Called by UI.draw in stage space.
function Scene:drawOverlay()
    if self.view ~= "editor" then return end
    local drag, dragLayout = self.drag, EDITOR.DRAG
    local target = drag and drag.target
    if target and target.kind == "database" then
        local dbLayout = EDITOR.DB
        borderRect(COLOR.DROP_REMOVE, dbLayout.PANEL_X, dbLayout.PANEL_Y, dbLayout.PANEL_W, dbLayout.PANEL_H, dbLayout.RADIUS, dragLayout.OUTLINE)
        love.graphics.setFont(UI.measureFont(EDITOR.TITLE_FONT))
        gfx.color(COLOR.TITLE_TEXT)
        love.graphics.printf(dragLayout.REMOVE_LABEL, dbLayout.PANEL_X, dbLayout.PANEL_Y + dragLayout.REMOVE_LABEL_Y, dbLayout.PANEL_W, "center")
    elseif target and target.kind == "section" then
        local cfg, rightLayout = sectionConfig(target.section), EDITOR.RIGHT
        borderRect(target.valid and COLOR.DROP_VALID or COLOR.DROP_INVALID, rightLayout.X, cfg.y, rightLayout.W, cfg.h, rightLayout.RADIUS, dragLayout.OUTLINE)
    end
    -- Paints one floating card (dragged or flying back). floating: ghost table { x, y, width, height, alpha, card }.
    local function ghost(floating)
        gfx.drawCardAt(floating.card.code, floating.x, floating.y, floating.w, floating.h, { alpha = floating.alpha, shadow = dragLayout.GHOST_SHADOW })
    end
    for _, floating in ipairs(self.fadingGhosts) do ghost(floating) end
    if drag then
        drag.ghost.card = drag.card
        ghost(drag.ghost)
    end
end

-- Mouse wheel: scrolls the database (pixels) or the deck section under the mouse (rows). dx, dy: wheel movement.
function Scene:wheelmoved(_, dy)
    if self.view ~= "editor" or not self.dbGrid then return end
    local mx, my = UI.mouse()
    if overDatabase(mx, my) then
        self.dbGrid:scrollBy(-dy * EDITOR.DB.SCROLL_STEP)
        return
    end
    local cfg = self:sectionAt(mx, my)
    if cfg then self.grids[cfg.id]:scrollRows(-dy) end
end

-- Key presses that are not typing. key: LÖVE key name.
function Scene:keypressed(key)
    if self.view == "select" then
        if key == "escape" then self.switch("menu") end
        return
    end

    if key == "escape" then
        if self.drag then
            self:cancelDrag()
        else
            self:backToSelection()
        end
    elseif key == "tab" then
        if self.searchField:isFocused() then self.nameField:focus() else self.searchField:focus() end
    elseif key == "delete" and not UI.isTyping() then
        self:removeSelectedCard()
    end
end

return Scene
