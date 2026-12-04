-- Deck selection and editor scene.
-- Selecting a deck replaces the list with the editor; Escape returns to deck selection.
--
-- Editor layout (see K.DECKEDIT in src/engine/luaconstants.lua; modelled on deckedit.png):
--   left     big preview of the card under the mouse (or the selected one) with its name and text
--   centre   "Database": scrolling grid of search results, search box, Remove / Add buttons, Save + deck name
--   right    Main, Extra and Side Deck shown at the same time as grids of small cards
-- Add Selected (also right-click or double-click a database card) puts the card in the Extra Deck when
-- it is a Fusion / Synchro / Xyz / Link monster and in the Main Deck otherwise; hold Shift to send it to the
-- Side Deck instead. Right-click a card in a deck (or press Remove Selected) to take it out.

local bit = require("bit")
local C = require("src.engine.constants")
local K = require("src.engine.luaconstants")
local db = require("src.engine.db")
local ydk = require("src.engine.ydk")
local text = require("src.engine.text")
local gfx = require("src.ui.gfx")

local E = K.DECKEDIT
local COLOR = K.COLOR.DECKEDIT

local Scene = {}
Scene.__index = Scene

local EXTRA_DECK_TYPES = bit.bor(C.TYPE.FUSION, C.TYPE.SYNCHRO, C.TYPE.XYZ, C.TYPE.LINK)

local function deckNameFromPath(path)
    return path:match("([^/]+)%.ydk$") or path
end

local function loadDecks()
    love.filesystem.createDirectory("decks")

    local decks = {}
    for _, path in ipairs(ydk.list()) do
        local deck = ydk.load(path)
        if deck then
            deck.main = deck.main or {}
            deck.extra = deck.extra or {}
            deck.side = deck.side or {}

            local missing = 0
            for _, section in ipairs(E.SECTIONS) do
                for _, code in ipairs(deck[section.id]) do
                    if not db.getCard(code) then missing = missing + 1 end
                end
            end

            deck.path = path
            deck.name = deckNameFromPath(path)
            deck.missing = missing
            decks[#decks + 1] = deck
        end
    end
    return decks
end

local function safeFilename(name)
    name = (name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    name = name:gsub("%.ydk$", "")
    name = name:gsub("[/\\:%*%?\"<>|]", "_")
    name = name:gsub("%s+", " ")
    return name
end

local function isExtraDeckCard(card)
    return card ~= nil and bit.band(card.type or 0, EXTRA_DECK_TYPES) ~= 0
end

local function cardDescription(card)
    if not card then return "" end
    return (((card.desc or ""):gsub("~", "\n")))
end

local function shiftDown()
    return love.keyboard.isDown("lshift", "rshift")
end

-- The check boxes under the search box: label and the Scene field each one toggles.
local CHECK_OPTIONS = {
    { label = "INCLUDE TEXT SEARCH", key = "includeText" },
    { label = "HIDE CARDS WITH NO IMAGE", key = "hideNoImage" },
}

local function sectionConfig(id)
    for _, section in ipairs(E.SECTIONS) do
        if section.id == id then return section end
    end
end

----------------------------------------------------------------------------------------------
-- Small drawing helpers
----------------------------------------------------------------------------------------------

local function fillRect(color, x, y, w, h, radius, alpha)
    gfx.color(color, alpha)
    love.graphics.rectangle("fill", x, y, w, h, radius, radius)
end

-- Border drawn inside the rectangle (a plain "line" rectangle is centred on its edge).
local function borderRect(color, x, y, w, h, radius, width, alpha)
    width = width or 1
    love.graphics.setLineWidth(width)
    gfx.color(color, alpha)
    love.graphics.rectangle("line", x + width / 2, y + width / 2, w - width, h - width, radius, radius)
    love.graphics.setLineWidth(1)
end

-- Heading with a dark outline, like the panel titles in the mockup.
local function outlinedText(str, x, y, font, limit, align)
    local o = E.TITLE_OUTLINE
    love.graphics.setFont(font)
    gfx.color(COLOR.TITLE_OUTLINE)
    for dx = -o, o, o do
        for dy = -o, o, o do
            if dx ~= 0 or dy ~= 0 then love.graphics.printf(str, x + dx, y + dy, limit, align or "left") end
        end
    end
    gfx.color(COLOR.TITLE_TEXT)
    love.graphics.printf(str, x, y, limit, align or "left")
end

-- Largest font from `sizes` (descending) in which `str` fits on one line within `maxWidth`.
local function fitFont(str, maxWidth, sizes)
    for _, size in ipairs(sizes) do
        local f = gfx.font(size)
        if f:getWidth(str) <= maxWidth then return f end
    end
    return gfx.font(sizes[#sizes])
end

-- Single line of text in a box: when it is wider than the box, its end stays visible (typing).
local function drawFieldText(str, caret, rect, size, color, align)
    local f = gfx.font(size)
    love.graphics.setFont(f)
    local avail = rect.w - E.FIELD_PAD * 2
    local shown = str .. caret
    local w = f:getWidth(shown)
    local y = rect.y + (rect.h - f:getHeight()) / 2
    gfx.pushClip(rect.x + E.FIELD_PAD, rect.y, avail, rect.h)
    gfx.color(color)
    if w > avail then
        love.graphics.print(shown, rect.x + E.FIELD_PAD + avail - w, y)
    elseif align == "center" then
        love.graphics.print(shown, rect.x + (rect.w - w) / 2, y)
    else
        love.graphics.print(shown, rect.x + E.FIELD_PAD, y)
    end
    gfx.popClip()
end

local function caretOn(focused)
    return (focused and love.timer.getTime() % 1 < K.UI.CARET_ON) and "|" or ""
end

----------------------------------------------------------------------------------------------
-- Scene state
----------------------------------------------------------------------------------------------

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
        hideNoImage = false,       -- "hide cards with no image"
        searchResults = {},
        dbScroll = 0,              -- pixels
        sectionScroll = { main = 0, extra = 0, side = 0 }, -- rows
        deckName = E.NEW_DECK_NAME,
        status = "",
        statusTime = 0,
        rows = {},
        dbRects = {},
        deckRects = {},
    }, Scene)

    self:refreshSearch()
    return self
end

function Scene:destroy() end

function Scene:setStatus(message)
    self.status = message or ""
    self.statusTime = love.timer.getTime()
end

function Scene:refreshSearch()
    if self.hideNoImage then
        -- pictures are not in the database, so look through more matches and keep the ones that have art
        local found = db.searchByName(self.searchText or "", E.FILTER_SCAN_LIMIT, self.includeText)
        local results = {}
        for _, card in ipairs(found) do
            if gfx.hasImage(card.code) then
                results[#results + 1] = card
                if #results >= E.SEARCH_LIMIT then break end
            end
        end
        self.searchResults = results
    else
        self.searchResults = db.searchByName(self.searchText or "", E.SEARCH_LIMIT, self.includeText)
    end
    self.dbScroll = 0
end

function Scene:resetEditorState()
    self.selectedCard = nil
    self.selectedDeckCard = nil
    self.searchText = ""
    self.dragging = nil
    self.sectionScroll = { main = 0, extra = 0, side = 0 }
    self.searchFocused, self.nameFocused = false, false
end

function Scene:openDeck(index)
    local deck = self.decks[index]
    if not deck then return end

    self.selectedDeck = deck
    self:resetEditorState()
    self.deckName = deck.name
    self.status = ""
    self.view = "editor"
    self:refreshSearch()
end

function Scene:createDeck()
    self.selectedDeck = { main = {}, extra = {}, side = {}, path = nil, name = E.NEW_DECK_NAME, missing = 0 }
    self:resetEditorState()
    self.deckName = E.NEW_DECK_NAME
    self:setStatus("New deck")
    self.view = "editor"
    self:refreshSearch()
end

function Scene:backToSelection()
    self.view = "select"
    self.selectedDeck = nil
    self.selectedCard = nil
    self.selectedDeckCard = nil
    self.decks = loadDecks()
    self.status = ""
end

-- Keeps the card at `index` of a section inside the visible rows.
function Scene:ensureVisible(id, index)
    local cfg = sectionConfig(id)
    local row = math.floor((index - 1) / E.DECK_COLUMNS)
    local scroll = self.sectionScroll[id]
    if row < scroll then scroll = row end
    if row >= scroll + cfg.rows then scroll = row - cfg.rows + 1 end
    self.sectionScroll[id] = scroll
end

function Scene:clampSectionScroll(id)
    local cfg = sectionConfig(id)
    local totalRows = math.ceil(#self.selectedDeck[id] / E.DECK_COLUMNS)
    self.sectionScroll[id] = math.max(0, math.min(self.sectionScroll[id], totalRows - cfg.rows))
end

-- Adds a card to the Extra Deck (Fusion / Synchro / Xyz / Link), the Main Deck, or the Side Deck (toSide).
function Scene:addCard(card, toSide)
    if not card or not self.selectedDeck then return end

    local id = toSide and "side" or (isExtraDeckCard(card) and "extra" or "main")
    local cfg = sectionConfig(id)
    local section = self.selectedDeck[id]
    if #section >= cfg.max then
        self:setStatus(("%s is full (%d cards)"):format(cfg.label, cfg.max))
        return
    end

    section[#section + 1] = card.code
    self.deckRects = {}
    self.selectedDeckCard = { section = id, index = #section }
    self:ensureVisible(id, #section)
    self:setStatus(("Added %s to the %s"):format(card.name ~= "" and card.name or tostring(card.code), cfg.label))
end

function Scene:selectedDeckCardCode()
    local s = self.selectedDeckCard
    return s and self.selectedDeck and self.selectedDeck[s.section][s.index] or nil
end

function Scene:removeSelectedCard()
    local s = self.selectedDeckCard
    if not s or not self.selectedDeck then return end
    local section = self.selectedDeck[s.section]
    if not section[s.index] then return end

    local removed = table.remove(section, s.index)
    self.deckRects = {}
    self.selectedDeckCard = nil
    self:clampSectionScroll(s.section)
    self:setStatus("Removed " .. (db.getName(removed) or ("card #" .. tostring(removed))))
end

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

    local ok, err = ydk.save(path, self.selectedDeck)
    if not ok then
        self:setStatus("Save failed: " .. tostring(err))
        return
    end
    local where = ydk.realPath(path)

    self.selectedDeck.path = path
    self.selectedDeck.name = deckNameFromPath(path)
    self.deckName = self.selectedDeck.name
    self:setStatus("Saved to " .. where)
    self.decks = loadDecks()
    for _, deck in ipairs(self.decks) do
        if deck.path == path then
            self.selectedDeck = deck
            break
        end
    end
end

----------------------------------------------------------------------------------------------
-- Deck list ("select" view)
----------------------------------------------------------------------------------------------

function Scene:drawSelection()
    local S = E.SELECT
    love.graphics.setFont(gfx.font(S.TITLE_FONT))
    gfx.color(K.COLOR.TITLE)
    love.graphics.printf("Deck Editor", 0, S.TITLE_Y, gfx.W, "center")

    love.graphics.setFont(gfx.font(S.SUBTITLE_FONT))
    gfx.color(K.COLOR.SUBTITLE)
    love.graphics.printf("Select a deck to edit or create a new one", 0, S.SUBTITLE_Y, gfx.W, "center")

    gfx.panel(S.PANEL.X, S.PANEL.Y, S.PANEL.W, S.PANEL.H, S.PANEL.ALPHA)

    self.rows = {}
    if #self.decks == 0 then
        love.graphics.setFont(gfx.font(S.EMPTY_FONT))
        gfx.color(K.COLOR.WARNING)
        love.graphics.printf("No decks found. Create a new deck to get started.", S.EMPTY_X, S.EMPTY_Y, S.EMPTY_W, "center")
    else
        for i, deck in ipairs(self.decks) do
            local rect = {
                x = S.ROW_X, y = S.ROW_Y + (i - 1) * S.ROW_PITCH,
                w = S.ROW_W, h = S.ROW_H, index = i,
            }
            if rect.y + rect.h > S.ROW_BOTTOM then break end

            local hovered = gfx.inside(rect, self.mx, self.my)
            fillRect(hovered and K.COLOR.ROW_SELECTED or K.COLOR.ROW, rect.x, rect.y, rect.w, rect.h, S.ROW_RADIUS)

            love.graphics.setFont(gfx.font(S.NAME_FONT))
            gfx.color(K.COLOR.TEXT)
            love.graphics.print(deck.name, rect.x + S.TEXT_X, rect.y + S.NAME_Y)

            love.graphics.setFont(gfx.font(S.INFO_FONT))
            gfx.color(K.COLOR.TEXT_DIM)
            local counts = ("%d Main  /  %d Extra  /  %d Side"):format(#deck.main, #deck.extra, #deck.side)
            love.graphics.printf(counts, rect.x + S.COUNTS_X, rect.y + S.INFO_Y, S.COUNTS_W, "right")

            if deck.missing > 0 then
                gfx.color(K.COLOR.WARNING)
                love.graphics.printf(deck.missing .. " missing from database", rect.x + S.MISSING_X, rect.y + S.INFO_Y, S.MISSING_W, "right")
            end

            self.rows[#self.rows + 1] = rect
        end
    end

    self.createRect = gfx.button("Create New Deck", S.CREATE.X, S.CREATE.Y, S.CREATE.W, S.CREATE.H, true, self.mx, self.my, S.CREATE.FONT)
    self.backRect = gfx.button("Back", S.BACK.X, S.BACK.Y, S.BACK.W, S.BACK.H, true, self.mx, self.my, S.BACK.FONT)
end

----------------------------------------------------------------------------------------------
-- Editor: preview (left)
----------------------------------------------------------------------------------------------

-- The card shown in the preview: the one under the mouse, else the selected one.
function Scene:previewCard()
    if self.hoverCard then return self.hoverCard end
    if self.selectedCard then return self.selectedCard end
    local code = self:selectedDeckCardCode()
    return code and db.getCard(code) or nil
end

local function statText(value)
    return value < 0 and "?" or tostring(value)
end

-- Lines of the info block under the Database panel.
local function infoLines(card)
    local lines = { "[" .. card.code .. "]", "Category/", text.cardKind(card.type or 0) .. " Card" }
    if bit.band(card.type or 0, C.TYPE.MONSTER) ~= 0 then
        if bit.band(card.type, C.TYPE.LINK) ~= 0 then
            lines[#lines + 1] = "Link/" .. card.level
        elseif bit.band(card.type, C.TYPE.XYZ) ~= 0 then
            lines[#lines + 1] = "Rank/" .. card.level
        else
            lines[#lines + 1] = "Level/" .. card.level
        end
        lines[#lines + 1] = "Type/" .. text.races(card.race or 0)
        lines[#lines + 1] = "Attribute/" .. text.attributes(card.attribute or 0)
        if bit.band(card.type, C.TYPE.LINK) ~= 0 then
            lines[#lines + 1] = "ATK/" .. statText(card.attack or 0)
        else
            lines[#lines + 1] = ("ATK/%s DEF/%s"):format(statText(card.attack or 0), statText(card.defense or 0))
        end
    end
    return lines
end

function Scene:drawPreview()
    local P = E.PREVIEW
    fillRect(COLOR.PANEL, P.X, P.Y, P.W, P.H, P.RADIUS)

    local card = self:previewCard()
    if not card then
        love.graphics.setFont(gfx.font(P.HINT_FONT))
        gfx.color(COLOR.MUTED_TEXT)
        love.graphics.printf("Select a card from the database or a deck.", P.X + P.PAD, P.HINT_Y, P.W - P.PAD * 2, "center")
        return
    end

    local name = card.name ~= "" and card.name or ("#" .. card.code)
    love.graphics.setFont(fitFont(name, P.W - P.PAD * 2, P.NAME_FONTS))
    gfx.color(COLOR.TEXT)
    local f = love.graphics.getFont()
    love.graphics.printf(name, P.X + P.PAD, P.NAME_Y + (P.NAME_H - f:getHeight()) / 2, P.W - P.PAD * 2, "center")

    gfx.drawFace(card.code, P.IMAGE_X, P.IMAGE_Y, P.IMAGE_W, P.IMAGE_H)

    -- effect text: shrink the font until it fits above the bottom of the screen
    local str = cardDescription(card)
    local width = P.W - P.PAD * 2
    local font = gfx.font(P.DESC_FONTS[#P.DESC_FONTS])
    for _, size in ipairs(P.DESC_FONTS) do
        local candidate = gfx.font(size)
        local _, lines = candidate:getWrap(str, width)
        if P.DESC_Y + #lines * candidate:getHeight() <= gfx.H - P.DESC_BOTTOM_MARGIN then
            font = candidate
            break
        end
    end
    love.graphics.setFont(font)
    gfx.color(COLOR.TEXT)
    love.graphics.printf(str, P.X + P.PAD, P.DESC_Y, width, "left")
end

----------------------------------------------------------------------------------------------
-- Editor: database (centre)
----------------------------------------------------------------------------------------------

function Scene:dbMaxScroll()
    local D = E.DB
    local rows = math.ceil(#self.searchResults / D.COLUMNS)
    return math.max(0, (D.GRID_Y - D.VIEW_Y) + rows * D.PITCH_Y - D.VIEW_H)
end

-- Geometry of the scroll bar: track rect and thumb rect.
function Scene:dbScrollbar()
    local D = E.DB
    local track = { x = D.SCROLLBAR_X, y = D.PANEL_Y + D.SCROLLBAR_INSET, w = D.SCROLLBAR_W, h = D.PANEL_H - D.SCROLLBAR_INSET * 2 }
    local maxScroll = self:dbMaxScroll()
    if maxScroll <= 0 then return track, nil end
    local contentH = maxScroll + D.VIEW_H
    local thumbH = math.max(D.SCROLLBAR_MIN_THUMB, track.h * D.VIEW_H / contentH)
    local thumbY = track.y + (track.h - thumbH) * (self.dbScroll / maxScroll)
    return track, { x = track.x, y = thumbY, w = track.w, h = thumbH }
end

function Scene:drawDatabase()
    local D = E.DB
    -- panel: thick dark border around the background colour
    fillRect(COLOR.PANEL, D.PANEL_X, D.PANEL_Y, D.PANEL_W, D.PANEL_H, D.RADIUS)
    fillRect(COLOR.BACKGROUND, D.PANEL_X + D.BORDER, D.PANEL_Y + D.BORDER, D.PANEL_W - D.BORDER * 2, D.PANEL_H - D.BORDER * 2, D.RADIUS - D.BORDER / 2)

    self.dbScroll = math.max(0, math.min(self.dbScroll, self:dbMaxScroll()))
    self.dbRects = {}
    gfx.pushClip(D.VIEW_X, D.VIEW_Y, D.VIEW_W, D.VIEW_H)
    local firstRow = math.max(0, math.floor((self.dbScroll - (D.GRID_Y - D.VIEW_Y)) / D.PITCH_Y))
    local lastRow = math.floor((self.dbScroll + D.VIEW_H) / D.PITCH_Y)
    for row = firstRow, lastRow do
        for col = 0, D.COLUMNS - 1 do
            local i = row * D.COLUMNS + col + 1
            local card = self.searchResults[i]
            if card then
                local rect = { x = D.GRID_X + col * D.PITCH_X, y = D.GRID_Y + row * D.PITCH_Y - self.dbScroll, w = D.CARD_W, h = D.CARD_H, card = card }
                gfx.drawFace(card.code, rect.x, rect.y, rect.w, rect.h)
                if self.selectedCard and self.selectedCard.code == card.code then
                    borderRect(COLOR.SELECTED_FRAME, rect.x - D.FRAME_MARGIN, rect.y - D.FRAME_MARGIN,
                        rect.w + D.FRAME_MARGIN * 2, rect.h + D.FRAME_MARGIN * 2, 0, D.FRAME_WIDTH)
                end
                -- only the part inside the panel can be clicked
                local hit = { x = rect.x, y = math.max(rect.y, D.VIEW_Y), w = rect.w,
                    h = math.min(rect.y + rect.h, D.VIEW_Y + D.VIEW_H) - math.max(rect.y, D.VIEW_Y), card = card }
                if hit.h > 0 then self.dbRects[#self.dbRects + 1] = hit end
            end
        end
    end
    gfx.popClip()

    -- scroll bar
    local track, thumb = self:dbScrollbar()
    if thumb then fillRect(COLOR.SCROLLBAR, thumb.x, thumb.y, thumb.w, thumb.h, D.SCROLLBAR_RADIUS) end
    self.scrollTrack, self.scrollThumb = track, thumb

    outlinedText("Database", D.TITLE_X, D.TITLE_Y, gfx.font(E.TITLE_FONT), D.PANEL_W)
    love.graphics.setFont(gfx.font(D.COUNT_FONT))
    gfx.color(COLOR.COUNT_TEXT)
    love.graphics.printf(("%d results"):format(#self.searchResults), D.COUNT_RIGHT - D.COUNT_W, D.COUNT_Y, D.COUNT_W, "right")
end

function Scene:drawSearch()
    local S = E.SEARCH
    local r = S.RECT
    self.searchRect = r
    fillRect(COLOR.BACKGROUND, r.x, r.y, r.w, r.h, S.RADIUS)
    borderRect(COLOR.ACCENT, r.x, r.y, r.w, r.h, S.RADIUS, S.BORDER)
    if self.searchText == "" and not self.searchFocused then
        drawFieldText("Search by card name...", "", r, S.FONT, COLOR.PLACEHOLDER)
    else
        drawFieldText(self.searchText, caretOn(self.searchFocused), r, S.FONT, COLOR.TEXT)
    end

    -- check boxes under the search box
    local c = S.CHECKBOX
    local labelFont = gfx.font(S.LABEL_FONT)
    love.graphics.setFont(labelFont)
    self.checkRects = {}
    for i, option in ipairs(CHECK_OPTIONS) do
        local labelY = S.FIRST_LABEL_Y + (i - 1) * S.ROW_PITCH
        gfx.color(COLOR.TEXT)
        love.graphics.print(option.label, S.LABEL_X, labelY)
        local boxX = S.LABEL_X + labelFont:getWidth(option.label) + c.label_gap
        local boxY = labelY + c.dy
        borderRect(COLOR.TEXT, boxX, boxY, c.w, c.h, c.radius, c.border)
        if self[option.key] then
            local inset = c.border + c.gap
            fillRect(COLOR.ACCENT, boxX + inset, boxY + inset, c.w - inset * 2, c.h - inset * 2, c.radius)
        end
        self.checkRects[i] = { x = S.LABEL_X, y = labelY + S.CHECK_HIT_DY, w = boxX + c.w - S.LABEL_X, h = S.CHECK_HIT_H, key = option.key }
    end
end

-- Rounded button with centred (possibly two-line) text.
local function drawButton(rect, label, color, enabled, mx, my, size, textColor)
    local hovered = enabled and gfx.inside(rect, mx, my)
    local alpha = enabled and 1 or E.BUTTON_DISABLED_ALPHA
    fillRect(color, rect.x, rect.y, rect.w, rect.h, E.BUTTON_RADIUS, alpha)
    if hovered then fillRect(COLOR.TEXT, rect.x, rect.y, rect.w, rect.h, E.BUTTON_RADIUS, E.BUTTON_HOVER_TINT) end
    local f = gfx.font(size)
    love.graphics.setFont(f)
    gfx.color(textColor or COLOR.TEXT, alpha)
    local _, lines = f:getWrap(label, rect.w)
    love.graphics.printf(label, rect.x, rect.y + (rect.h - #lines * f:getHeight()) / 2, rect.w, "center")
    return rect
end

function Scene:drawButtons()
    local B = E.BUTTONS
    local mx, my = self.mx, self.my
    drawButton(B.REMOVE, "Remove\nSelected", COLOR.REMOVE, self.selectedDeckCard ~= nil, mx, my, B.SMALL_FONT, COLOR.REMOVE_TEXT)
    drawButton(B.ADD, "Add\nSelected", COLOR.ADD, self.selectedCard ~= nil, mx, my, B.SMALL_FONT)
    drawButton(B.SAVE, "Save Deck", COLOR.ACCENT, true, mx, my, B.BIG_FONT)

    local n = B.NAME
    self.nameRect = n
    fillRect(COLOR.BACKGROUND, n.x, n.y, n.w, n.h, E.NAME_RADIUS)
    borderRect(COLOR.ACCENT, n.x, n.y, n.w, n.h, E.NAME_RADIUS, E.NAME_BORDER)
    if self.deckName == "" and not self.nameFocused then
        drawFieldText("Deck name", "", n, B.BIG_FONT, COLOR.PLACEHOLDER, "center")
    else
        drawFieldText(self.deckName, caretOn(self.nameFocused), n, B.BIG_FONT, COLOR.TEXT, "center")
    end

    local b = B.BACK
    drawButton(b, "Back", COLOR.PANEL, true, mx, my, b.FONT)
end

function Scene:drawInfoBlock()
    local I = E.INFO
    local card = self:previewCard()
    if card then
        love.graphics.setFont(gfx.font(I.FONT))
        gfx.color(COLOR.TEXT)
        love.graphics.printf(table.concat(infoLines(card), "\n"), I.X, I.Y, I.W, "left")
    end
    if self.status ~= "" and love.timer.getTime() - self.statusTime < E.STATUS_SECONDS then
        love.graphics.setFont(gfx.font(I.STATUS_FONT))
        gfx.color(COLOR.STATUS_TEXT)
        love.graphics.printf(self.status, I.STATUS_X, I.STATUS_Y, I.STATUS_W, "left")
    end
end

----------------------------------------------------------------------------------------------
-- Editor: Main / Extra / Side Deck (right)
----------------------------------------------------------------------------------------------

function Scene:drawSection(cfg)
    local R = E.RIGHT
    fillRect(COLOR.PANEL, R.X, cfg.y, R.W, cfg.h, R.RADIUS)
    fillRect(COLOR.BACKGROUND, R.X + R.BORDER, cfg.y + R.BORDER, R.W - R.BORDER * 2, cfg.h - R.BORDER * 2, R.RADIUS - R.BORDER / 2)

    local cards = self.selectedDeck[cfg.id]
    local scroll = self.sectionScroll[cfg.id]
    local cols = E.DECK_COLUMNS
    gfx.pushClip(R.X + R.BORDER, cfg.y + R.BORDER, R.W - R.BORDER * 2, cfg.h - R.BORDER * 2)
    local first = scroll * cols + 1
    local last = math.min(#cards, (scroll + cfg.rows) * cols)
    local selected = self.selectedDeckCard
    for i = first, last do
        local slot = i - first
        local row, col = math.floor(slot / cols), slot % cols
        -- a last, partly filled row is centred under the full ones
        local inRow = math.min(cols, #cards - (first - 1) - row * cols)
        local offset = (E.CENTER_PARTIAL_ROWS and inRow < cols) and (cols - inRow) * R.PITCH_X / 2 or 0
        local rect = {
            x = R.CARDS_X + offset + col * R.PITCH_X, y = cfg.y + R.CARDS_DY + row * R.PITCH_Y,
            w = R.CARD_W, h = R.CARD_H, section = cfg.id, index = i,
        }
        gfx.drawFace(cards[i], rect.x, rect.y, rect.w, rect.h)
        if selected and selected.section == cfg.id and selected.index == i then
            borderRect(COLOR.SELECTED_FRAME, rect.x - R.FRAME_MARGIN, rect.y - R.FRAME_MARGIN,
                rect.w + R.FRAME_MARGIN * 2, rect.h + R.FRAME_MARGIN * 2, 0, R.FRAME_WIDTH)
        end
        self.deckRects[#self.deckRects + 1] = rect
    end
    gfx.popClip()

    -- more cards than rows: a thin scroll bar on the right edge
    local totalRows = math.ceil(#cards / cols)
    if totalRows > cfg.rows then
        local trackH = cfg.h - R.BORDER * 2 - R.SCROLL_INSET * 2
        local thumbH = math.max(R.SCROLL_MIN, trackH * cfg.rows / totalRows)
        local thumbY = cfg.y + R.BORDER + R.SCROLL_INSET + (trackH - thumbH) * (scroll / (totalRows - cfg.rows))
        fillRect(COLOR.SCROLLBAR, R.X + R.W - R.BORDER - R.SCROLL_W - R.SCROLL_RIGHT, thumbY, R.SCROLL_W, thumbH, R.SCROLL_W / 2)
    end

    outlinedText(cfg.label, R.TITLE_X, cfg.y + R.TITLE_DY, gfx.font(E.TITLE_FONT), R.W)
    love.graphics.setFont(gfx.font(R.COUNT_FONT))
    gfx.color(#cards > cfg.max and COLOR.OVER_LIMIT or COLOR.COUNT_TEXT)
    love.graphics.printf(("%d/%d"):format(#cards, cfg.max), R.X, cfg.y + R.COUNT_DY, R.W - R.COUNT_RIGHT, "right")
end

function Scene:drawEditor()
    -- which card is the mouse over? (rects are from the previous frame)
    self.hoverCard = nil
    for _, rect in ipairs(self.dbRects) do
        if gfx.inside(rect, self.mx, self.my) then self.hoverCard = rect.card end
    end
    for _, rect in ipairs(self.deckRects) do
        if gfx.inside(rect, self.mx, self.my) then
            -- the deck may have changed since these rects were made (a card was just removed), so check the slot
            local code = self.selectedDeck[rect.section][rect.index]
            self.hoverCard = code and db.getCard(code) or nil
        end
    end

    self.deckRects = {}
    self:drawPreview()
    self:drawDatabase()
    self:drawSearch()
    self:drawButtons()
    for _, cfg in ipairs(E.SECTIONS) do self:drawSection(cfg) end
    self:drawInfoBlock()
end

function Scene:draw()
    gfx.beginFrame()
    gfx.clear(self.view == "select" and K.COLOR.BACKGROUND or COLOR.BACKGROUND)

    if self.view == "select" then
        self:drawSelection()
    else
        self:drawEditor()
    end

    gfx.endFrame()
end

----------------------------------------------------------------------------------------------
-- Input
----------------------------------------------------------------------------------------------

function Scene:setDbScrollFromThumb(my)
    local track, thumb = self:dbScrollbar()
    if not thumb then return end
    local range = track.h - thumb.h
    if range <= 0 then return end
    local top = my - (self.dragging and self.dragging.offset or thumb.h / 2) - track.y
    self.dbScroll = math.max(0, math.min(self:dbMaxScroll(), top / range * self:dbMaxScroll()))
end

function Scene:mousemoved(x, y)
    self.mx, self.my = gfx.toVirtual(x, y)
    if self.dragging then
        if love.mouse.isDown(1) then
            self:setDbScrollFromThumb(self.my)
        else
            self.dragging = nil
        end
    end
end

function Scene:mousereleased()
    self.dragging = nil
end

function Scene:cardRectAt(list, x, y)
    for _, rect in ipairs(list or {}) do
        if gfx.inside(rect, x, y) then return rect end
    end
end

function Scene:mousepressed(px, py, button)
    if button ~= 1 and button ~= 2 then return end

    local x, y = gfx.toVirtual(px, py)

    -- Right-click actions
    if button == 2 then
        if self.view ~= "editor" then return end

        -- Right-click a database card to add it (Shift: to the Side Deck)
        local rect = self:cardRectAt(self.dbRects, x, y)
        if rect then
            self.selectedCard = rect.card
            self:addCard(rect.card, shiftDown())
            return
        end

        -- Right-click a deck card to remove it
        rect = self:cardRectAt(self.deckRects, x, y)
        if rect then
            self.selectedDeckCard = { section = rect.section, index = rect.index }
            self:removeSelectedCard()
        end
        return
    end

    if self.view == "select" then
        if self.backRect and gfx.inside(self.backRect, x, y) then
            self.switch("menu")
            return
        end
        if self.createRect and gfx.inside(self.createRect, x, y) then
            self:createDeck()
            return
        end
        for _, row in ipairs(self.rows) do
            if gfx.inside(row, x, y) then
                self:openDeck(row.index)
                return
            end
        end
        return
    end

    local B = E.BUTTONS
    if gfx.inside(B.BACK, x, y) then
        self:backToSelection()
        return
    end
    if gfx.inside(B.SAVE, x, y) then
        self:saveDeck()
        return
    end
    if gfx.inside(B.REMOVE, x, y) then
        self:removeSelectedCard()
        return
    end
    if gfx.inside(B.ADD, x, y) then
        if self.selectedCard then self:addCard(self.selectedCard, shiftDown()) end
        return
    end

    -- text fields
    self.nameFocused = gfx.inside(B.NAME, x, y)
    self.searchFocused = gfx.inside(E.SEARCH.RECT, x, y)
    if self.nameFocused or self.searchFocused then return end

    for _, rect in ipairs(self.checkRects or {}) do
        if gfx.inside(rect, x, y) then
            self[rect.key] = not self[rect.key]
            self:refreshSearch()
            return
        end
    end

    -- database scroll bar
    if self.scrollTrack and self.scrollThumb and gfx.inside({
        x = self.scrollTrack.x - E.DB.SCROLLBAR_GRAB, y = self.scrollTrack.y,
        w = self.scrollTrack.w + E.DB.SCROLLBAR_GRAB * 2, h = self.scrollTrack.h,
    }, x, y) then
        local thumb = self.scrollThumb
        if y >= thumb.y and y <= thumb.y + thumb.h then
            self.dragging = { offset = y - thumb.y }
        else
            self.dragging = { offset = thumb.h / 2 }
            self:setDbScrollFromThumb(y)
        end
        return
    end

    local rect = self:cardRectAt(self.dbRects, x, y)
    if rect then
        local now = love.timer.getTime()
        local again = self.lastClick and self.lastClick.code == rect.card.code and now - self.lastClick.time < E.DOUBLE_CLICK_SECONDS
        self.selectedCard = rect.card
        if again then
            self:addCard(rect.card, shiftDown())
            self.lastClick = nil
        else
            self.lastClick = { code = rect.card.code, time = now }
        end
        return
    end

    rect = self:cardRectAt(self.deckRects, x, y)
    if rect then
        self.selectedDeckCard = { section = rect.section, index = rect.index }
        local code = self.selectedDeck[rect.section][rect.index]
        self.selectedCard = code and db.getCard(code) or nil
    end
end

function Scene:wheelmoved(_, y)
    if self.view ~= "editor" then return end
    local mx, my = gfx.toVirtual(love.mouse.getPosition())
    local D = E.DB
    if mx >= D.PANEL_X and mx <= D.PANEL_X + D.PANEL_W and my >= D.PANEL_Y and my <= D.PANEL_Y + D.PANEL_H then
        self.dbScroll = math.max(0, math.min(self:dbMaxScroll(), self.dbScroll - y * D.SCROLL_STEP))
        return
    end
    for _, cfg in ipairs(E.SECTIONS) do
        if mx >= E.RIGHT.X and mx <= E.RIGHT.X + E.RIGHT.W and my >= cfg.y and my <= cfg.y + cfg.h then
            self.sectionScroll[cfg.id] = self.sectionScroll[cfg.id] - y
            self:clampSectionScroll(cfg.id)
            return
        end
    end
end

function Scene:textinput(t)
    if self.view ~= "editor" then return end

    if self.searchFocused then
        self.searchText = self.searchText .. t
        self:refreshSearch()
    elseif self.nameFocused and #self.deckName < E.NAME_MAX_LENGTH then
        self.deckName = self.deckName .. t
    end
end

function Scene:keypressed(key)
    if self.view == "select" then
        if key == "escape" then self.switch("menu") end
        return
    end

    if key == "escape" then
        self:backToSelection()
        return
    end

    if key == "backspace" then
        if self.searchFocused then
            self.searchText = self.searchText:sub(1, -2)
            self:refreshSearch()
        elseif self.nameFocused then
            self.deckName = self.deckName:sub(1, -2)
        end
    elseif key == "return" or key == "kpenter" then
        if self.nameFocused then
            self.nameFocused = false
        elseif self.searchFocused then
            self.searchFocused = false
        end
    elseif key == "tab" then
        self.searchFocused = not self.searchFocused
        self.nameFocused = false
    elseif key == "delete" then
        self:removeSelectedCard()
    end
end

return Scene
