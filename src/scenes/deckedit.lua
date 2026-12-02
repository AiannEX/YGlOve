-- Deck selection and editor scene.
-- Selection and editing happen in this scene; selecting a deck replaces the list
-- with the editor. Escape/Back returns to deck selection.

local db = require("src.engine.db")
local ydk = require("src.engine.ydk")
local gfx = require("src.ui.gfx")

local Scene = {}
Scene.__index = Scene

local SECTION_NAMES = {
    { id = "main", label = "Main Deck", max = 60 },
    { id = "extra", label = "Extra Deck", max = 15 },
    { id = "side", label = "Side Deck", max = 15 },
}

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
            for _, sectionName in ipairs({ "main", "extra", "side" }) do
                for _, code in ipairs(deck[sectionName]) do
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
    if not card then return false end
    local bit = require("bit")
    local extraTypes = bit.bor(0x40, 0x200, 0x800, 0x4000000)
    return bit.band(card.type or 0, extraTypes) ~= 0
end

local function cardDescription(card)
    if not card then return "" end
    return (card.desc or ""):gsub("~", "\n")
end

function Scene.new(switch, mode)
    local self = setmetatable({
        switch = switch,
        mode = mode or "local",
        mx = 0,
        my = 0,
        decks = loadDecks(),
        view = "select",
        selectedDeck = nil,
        selectedCard = nil,
        selectedDeckCard = nil,
        activeSection = "main",
        searchText = "",
        searchResults = {},
        searchScroll = 0,
        deckScroll = 0,
        deckName = "New Deck",
        status = "",
        statusTime = 0,
        rows = {},
        resultRows = {},
        deckRows = {},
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
    local query = self.searchText or ""
    self.searchResults = db.searchByName(query, 500)
    self.searchScroll = math.min(self.searchScroll, math.max(0, #self.searchResults - 1))
end

function Scene:openDeck(index)
    local deck = self.decks[index]
    if not deck then return end

    self.selectedDeck = deck
    self.selectedCard = nil
    self.selectedDeckCard = nil
    self.activeSection = "main"
    self.searchText = ""
    self.searchScroll = 0
    self.deckScroll = 0
    self.deckName = deck.name
    self.status = ""
    self.view = "editor"
    self:refreshSearch()
end

function Scene:createDeck()
    self.selectedDeck = {
        main = {},
        extra = {},
        side = {},
        path = nil,
        name = "New Deck",
        missing = 0,
    }
    self.selectedCard = nil
    self.selectedDeckCard = nil
    self.activeSection = "main"
    self.searchText = ""
    self.searchScroll = 0
    self.deckScroll = 0
    self.deckName = "New Deck"
    self.status = "New deck"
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

function Scene:currentSection()
    return self.selectedDeck and self.selectedDeck[self.activeSection] or {}
end

function Scene:addSelectedCard()
    if not self.selectedCard or not self.selectedDeck then return end

    local section = self:currentSection()
    local maxCards = self.activeSection == "main" and 60 or 15
    if #section >= maxCards then
        self:setStatus(("%s is full (%d cards)"):format(
            self.activeSection == "main" and "Main Deck" or
            (self.activeSection == "extra" and "Extra Deck" or "Side Deck"),
            maxCards
        ))
        return
    end

    section[#section + 1] = self.selectedCard.code
    self.selectedDeckCard = #section
    self.deckScroll = math.max(0, #section - 10)
    self:setStatus("Added " .. (self.selectedCard.name or tostring(self.selectedCard.code)))
end

function Scene:removeSelectedCard()
    local section = self:currentSection()
    local index = self.selectedDeckCard
    if not index or not section[index] then return end

    local removed = table.remove(section, index)
    self.selectedDeckCard = nil
    self:setStatus("Removed card #" .. tostring(removed))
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

    self.selectedDeck.path = path
    self.selectedDeck.name = deckNameFromPath(path)
    self.deckName = self.selectedDeck.name
    self:setStatus("Saved " .. path)
    self.decks = loadDecks()
    for i, deck in ipairs(self.decks) do
        if deck.path == path then
            self.selectedDeck = deck
            break
        end
    end
end

function Scene:drawSelection()
    love.graphics.setFont(gfx.font(51))
    love.graphics.setColor(1, 0.9, 0.5)
    love.graphics.printf("Deck Editor", 0, 54, gfx.W, "center")

    love.graphics.setFont(gfx.font(22))
    love.graphics.setColor(0.7, 0.75, 0.9)
    love.graphics.printf("Select a deck to edit or create a new one", 0, 126, gfx.W, "center")

    gfx.panel(240, 195, 1440, 700, 0.9)

    self.rows = {}
    if #self.decks == 0 then
        love.graphics.setFont(gfx.font(25))
        love.graphics.setColor(1, 0.65, 0.5)
        love.graphics.printf("No decks found. Create a new deck to get started.", 280, 450, 1360, "center")
    else
        for i, deck in ipairs(self.decks) do
            local rect = {
                x = 270, y = 225 + (i - 1) * 68,
                w = 1380, h = 60, index = i,
            }
            if rect.y + rect.h > 865 then break end

            local hovered = gfx.inside(rect, self.mx, self.my)
            love.graphics.setColor(hovered and 0.20 or 0.12, 0.20, hovered and 0.42 or 0.28)
            love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 7, 7)

            love.graphics.setFont(gfx.font(23))
            love.graphics.setColor(1, 1, 1)
            love.graphics.print(deck.name, rect.x + 18, rect.y + 15)

            love.graphics.setFont(gfx.font(18))
            love.graphics.setColor(0.7, 0.8, 0.95)
            local counts = ("%d Main  /  %d Extra  /  %d Side"):format(
                #deck.main, #deck.extra, #deck.side
            )
            love.graphics.printf(counts, rect.x + 650, rect.y + 17, 500, "right")

            if deck.missing > 0 then
                love.graphics.setColor(1, 0.55, 0.4)
                love.graphics.printf(deck.missing .. " missing from database", rect.x + 950, rect.y + 17, 400, "right")
            end

            self.rows[#self.rows + 1] = rect
        end
    end

    self.createRect = gfx.button(
        "Create New Deck", 270, 920, 260, 64, true, self.mx, self.my, 24
    )
    self.backRect = gfx.button("Back", 45, 990, 150, 54, true, self.mx, self.my, 22)
end

function Scene:drawSearchPanel()
    gfx.panel(35, 185, 570, 700, 0.94)

    love.graphics.setFont(gfx.font(27))
    love.graphics.setColor(1, 0.9, 0.6)
    love.graphics.print("Card Database", 58, 202)

    self.searchRect = { x = 55, y = 250, w = 530, h = 48 }
    love.graphics.setColor(0.10, 0.11, 0.16)
    love.graphics.rectangle("fill", self.searchRect.x, self.searchRect.y, self.searchRect.w, self.searchRect.h, 5, 5)
    love.graphics.setColor(0.35, 0.55, 0.9)
    love.graphics.rectangle("line", self.searchRect.x, self.searchRect.y, self.searchRect.w, self.searchRect.h, 5, 5)
    love.graphics.setFont(gfx.font(21))
    love.graphics.setColor(1, 1, 1)
    local caret = (self.searchFocused and love.timer.getTime() % 1 < 0.5) and "|" or ""
    love.graphics.print((self.searchText == "" and not self.searchFocused) and "Search by card name..." .. caret or self.searchText .. caret,
        self.searchRect.x + 12, self.searchRect.y + 11)

    self.resultRows = {}
    local first = self.searchScroll + 1
    for i = first, math.min(#self.searchResults, first + 10) do
        local card = self.searchResults[i]
        local row = {
            x = 55, y = 315 + (i - first) * 49,
            w = 530, h = 44, index = i, card = card,
        }
        local selected = self.selectedCard and self.selectedCard.code == card.code
        local hovered = gfx.inside(row, self.mx, self.my)
        love.graphics.setColor(selected and 0.20 or (hovered and 0.17 or 0.10),
            selected and 0.34 or 0.15, selected and 0.55 or 0.23)
        love.graphics.rectangle("fill", row.x, row.y, row.w, row.h, 4, 4)

        love.graphics.setFont(gfx.font(17))
        love.graphics.setColor(1, 1, 1)
        love.graphics.print(card.name ~= "" and card.name or ("#" .. card.code), row.x + 9, row.y + 4)
        love.graphics.setFont(gfx.font(14))
        love.graphics.setColor(0.7, 0.78, 0.9)
        love.graphics.printf(tostring(card.code), row.x + 9, row.y + 24, row.w - 18, "right")

        self.resultRows[#self.resultRows + 1] = row
    end

    love.graphics.setFont(gfx.font(15))
    love.graphics.setColor(0.6, 0.68, 0.8)
    love.graphics.printf(
        ("%d results  |  Mouse wheel to scroll"):format(#self.searchResults),
        55, 855, 530, "center"
    )
end

function Scene:drawDeckPanel()
    gfx.panel(625, 185, 710, 700, 0.94)

    love.graphics.setFont(gfx.font(27))
    love.graphics.setColor(1, 0.9, 0.6)
    love.graphics.print("Deck Contents", 650, 202)

    self.sectionRects = {}
    local sx = 650
    local tabY = 250
    local tabW = 205
    for i, section in ipairs(SECTION_NAMES) do
        local rect = { x = sx + (i - 1) * 220, y = tabY, w = tabW, h = 46, id = section.id }
        local active = self.activeSection == section.id
        love.graphics.setColor(active and 0.22 or 0.11, active and 0.34 or 0.15, active and 0.55 or 0.24)
        love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 5, 5)
        love.graphics.setFont(gfx.font(17))
        love.graphics.setColor(1, 1, 1)
        love.graphics.printf(section.label, rect.x + 4, rect.y + 5, rect.w - 8, "center")
        local count = #self.selectedDeck[section.id]
        love.graphics.setFont(gfx.font(14))
        love.graphics.setColor(0.72, 0.8, 0.95)
        love.graphics.printf(("%d/%d"):format(count, section.max), rect.x + 4, rect.y + 25, rect.w - 8, "center")
        self.sectionRects[#self.sectionRects + 1] = rect
    end

    local cards = self:currentSection()
    self.deckRows = {}
    local first = self.deckScroll + 1
    for i = first, math.min(#cards, first + 10) do
        local code = cards[i]
        local info = db.getCard(code)
        local row = {
            x = 650, y = 310 + (i - first) * 48,
            w = 660, h = 43, index = i,
        }
        local selected = self.selectedDeckCard == i
        local hovered = gfx.inside(row, self.mx, self.my)
        love.graphics.setColor(selected and 0.22 or (hovered and 0.17 or 0.10),
            selected and 0.34 or 0.15, selected and 0.55 or 0.23)
        love.graphics.rectangle("fill", row.x, row.y, row.w, row.h, 4, 4)

        love.graphics.setFont(gfx.font(17))
        love.graphics.setColor(1, 1, 1)
        local label = info and info.name or ("Unknown card #" .. code)
        love.graphics.print(label, row.x + 10, row.y + 10)
        love.graphics.setFont(gfx.font(14))
        love.graphics.setColor(0.65, 0.75, 0.9)
        love.graphics.printf(tostring(code), row.x + 10, row.y + 12, row.w - 20, "right")
        self.deckRows[#self.deckRows + 1] = row
    end

    self.removeRect = gfx.button(
        "Remove Selected", 650, 845, 210, 44,
        self.selectedDeckCard ~= nil, self.mx, self.my, 17
    )
    self.addRect = gfx.button(
        "Add Selected Card", 880, 845, 250, 44,
        self.selectedCard ~= nil, self.mx, self.my, 17
    )
end

function Scene:drawPreview()
    gfx.panel(1355, 185, 530, 700, 0.94)
    love.graphics.setFont(gfx.font(27))
    love.graphics.setColor(1, 0.9, 0.6)
    love.graphics.print("Card Preview", 1380, 202)

    local card = self.selectedCard
    if not card and self.selectedDeckCard then
        local code = self:currentSection()[self.selectedDeckCard]
        card = code and db.getCard(code)
    end

    if not card then
        love.graphics.setFont(gfx.font(21))
        love.graphics.setColor(0.65, 0.7, 0.82)
        love.graphics.printf("Select a card from the database or deck.", 1390, 500, 460, "center")
        return
    end

    gfx.drawFace(card.code, 1505, 260, 230, 335)

    love.graphics.setFont(gfx.font(21))
    love.graphics.setColor(1, 1, 1)
    love.graphics.printf(card.name or ("#" .. card.code), 1380, 610, 480, "center")

    love.graphics.setFont(gfx.font(16))
    love.graphics.setColor(0.75, 0.82, 0.95)
    local kind = isExtraDeckCard(card) and "Extra Deck monster" or "Main Deck card"
    love.graphics.printf(kind, 1380, 642, 480, "center")

    local stats = ""
    if card.type and require("bit").band(card.type, 0x1) ~= 0 then
        stats = ("ATK %s  /  DEF %s"):format(card.attack or 0, card.defense or 0)
        if card.level and card.level > 0 then
            stats = stats .. ("  /  Level %d"):format(card.level)
        end
    end
    love.graphics.setColor(0.9, 0.82, 0.55)
    love.graphics.printf(stats, 1380, 670, 480, "center")

    love.graphics.setFont(gfx.font(14))
    love.graphics.setColor(0.78, 0.8, 0.86)
    love.graphics.printf(cardDescription(card), 1380, 710, 480, "left")
end

function Scene:drawEditor()
    love.graphics.setFont(gfx.font(42))
    love.graphics.setColor(1, 0.9, 0.5)
    love.graphics.printf("Deck Editor", 0, 35, gfx.W, "center")

    self:drawSearchPanel()
    self:drawDeckPanel()
    self:drawPreview()

    love.graphics.setFont(gfx.font(17))
    love.graphics.setColor(0.75, 0.82, 0.95)
    love.graphics.print("Deck name:", 40, 910)

    self.nameRect = { x = 155, y = 900, w = 470, h = 48 }
    love.graphics.setColor(0.10, 0.11, 0.16)
    love.graphics.rectangle("fill", self.nameRect.x, self.nameRect.y, self.nameRect.w, self.nameRect.h, 5, 5)
    love.graphics.setColor(0.35, 0.55, 0.9)
    love.graphics.rectangle("line", self.nameRect.x, self.nameRect.y, self.nameRect.w, self.nameRect.h, 5, 5)
    love.graphics.setFont(gfx.font(20))
    love.graphics.setColor(1, 1, 1)
    local caret = (self.nameFocused and love.timer.getTime() % 1 < 0.5) and "|" or ""
    love.graphics.print(self.deckName .. caret, self.nameRect.x + 10, self.nameRect.y + 11)

    self.saveRect = gfx.button("Save Deck", 650, 900, 210, 54, true, self.mx, self.my, 21)
    self.editorBackRect = gfx.button("Back to Decks", 1640, 965, 240, 58, true, self.mx, self.my, 20)

    if self.status ~= "" and love.timer.getTime() - self.statusTime < 5 then
        love.graphics.setFont(gfx.font(17))
        love.graphics.setColor(0.85, 0.9, 1)
        love.graphics.printf(self.status, 850, 915, 650, "center")
    end
end

function Scene:draw()
    gfx.beginFrame()
    love.graphics.clear(0.04, 0.05, 0.08)

    if self.view == "select" then
        self:drawSelection()
    else
        self:drawEditor()
    end

    gfx.endFrame()
end

function Scene:mousemoved(x, y)
    self.mx, self.my = gfx.toVirtual(x, y)
end

function Scene:mousepressed(px, py, button)
    if button ~= 1 and button ~= 2 then return end

    local x, y = gfx.toVirtual(px, py)

    -- Right-click actions
    if button == 2 then
        if self.view ~= "editor" then return end

        -- Right-click a database card to add it
        for _, row in ipairs(self.resultRows or {}) do
            if gfx.inside(row, x, y) then
                self.selectedCard = row.card
                self:addSelectedCard()
                return
            end
        end

        -- Right-click a deck card to remove it
        for _, row in ipairs(self.deckRows or {}) do
            if gfx.inside(row, x, y) then
                self.selectedDeckCard = row.index
                self:removeSelectedCard()
                return
            end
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

    if self.editorBackRect and gfx.inside(self.editorBackRect, x, y) then
        self:backToSelection()
        return
    end
    if self.saveRect and gfx.inside(self.saveRect, x, y) then
        self:saveDeck()
        return
    end
    if self.nameRect and gfx.inside(self.nameRect, x, y) then
        self.nameFocused = true
        self.searchFocused = false
        return
    end
    self.nameFocused = false

    if self.searchRect and gfx.inside(self.searchRect, x, y) then
        self.searchFocused = true
        return
    end
    self.searchFocused = false

    for _, rect in ipairs(self.sectionRects or {}) do
        if gfx.inside(rect, x, y) then
            self.activeSection = rect.id
            self.selectedDeckCard = nil
            self.deckScroll = 0
            return
        end
    end
    for _, row in ipairs(self.resultRows or {}) do
        if gfx.inside(row, x, y) then
            self.selectedCard = row.card
            return
        end
    end
    for _, row in ipairs(self.deckRows or {}) do
        if gfx.inside(row, x, y) then
            self.selectedDeckCard = row.index
            local code = self:currentSection()[row.index]
            self.selectedCard = code and db.getCard(code) or nil
            return
        end
    end
    if self.removeRect and gfx.inside(self.removeRect, x, y) then
        self:removeSelectedCard()
        return
    end
    if self.addRect and gfx.inside(self.addRect, x, y) then
        self:addSelectedCard()
    end
end

function Scene:wheelmoved(_, y)
    if self.view ~= "editor" then return end
    local mx, my = gfx.toVirtual(love.mouse.getPosition())
    if mx >= 35 and mx <= 605 and my >= 310 and my <= 850 then
        self.searchScroll = math.max(0, math.min(
            math.max(0, #self.searchResults - 11),
            self.searchScroll - y * 3
        ))
    elseif mx >= 625 and mx <= 1335 and my >= 310 and my <= 835 then
        self.deckScroll = math.max(0, math.min(
            math.max(0, #self:currentSection() - 11),
            self.deckScroll - y * 3
        ))
    end
end

function Scene:textinput(t)
    if self.view ~= "editor" then return end

    if self.searchFocused then
        self.searchText = self.searchText .. t
        self:refreshSearch()
    elseif self.nameFocused then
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
    end
end

return Scene
