-- Modal dialogs built from widgets (Dialog, Label, Button, CardGrid, TextField).
-- Every modal returned here exposes:
--   update()        call every frame (refreshes dynamic text/enabled states, hover tracking)
--   destroy()       removes the dialog from the screen
--   hoverCode       code of the card under the mouse, for the card info panel (or nil)
--   wheelmoved(dx, dy)   optional, scrolls card lists
--   automation()    list of { role, label, enabled, run } actions, used by tests and src/game/uisim.lua
-- Sizes and colours come from Config.MODAL / Config.COLOR in src/config.lua.
local bit = require("bit")
local UI = require("src.ui.ui")
local Config = require("src.config")
local Constants = require("src.engine.constants")
local db = require("src.engine.db")
local text = require("src.engine.text")
local announce = require("src.engine.announce")
local Dialog = require("src.ui.widgets.dialog")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")
local CardGrid = require("src.ui.widgets.cardgrid")
local TextField = require("src.ui.widgets.textfield")

---@class Modal
---@field hoverCode? integer Card under the mouse, for the info panel
---@field update fun(self: Modal) Call every frame
---@field destroy fun(self: Modal)
---@field automation fun(self: Modal): table[]
---@field wheelmoved? fun(self: Modal, dx: number, dy: number) Scrolls card lists

---Ready-made dialogs. Each returns a Modal.
---@class ModalsModule
local Modals = {}
local MODAL = Config.MODAL

-- Common behaviour of every modal object.
local Modal = {}
Modal.__index = Modal

-- Creates the shared part of a modal. dialog: the Dialog widget it lives in.
local function newModal(dialog)
    return setmetatable({ dialog = dialog, parts = {}, hoverCode = nil }, Modal)
end

-- Per-frame refresh; modals override pieces through self.refresh.
function Modal:update()
    if self.refresh then self.refresh() end
end

-- Removes the dialog from the screen. Safe to call twice.
function Modal:destroy()
    if self.dialog then self.dialog:destroy() self.dialog = nil end
end

-- Mouse wheel over the modal (only card lists scroll).
function Modal:wheelmoved(_, dy)
    if self.grid then self.grid:scrollBy(-dy * MODAL.CARD_LIST.SCROLL_STEP) end
end

-- The actions a test driver can take, as { role, label, enabled, run }.
function Modal:automation() return self.actions or {} end

----------------------------------------------------------------------------------------------
-- Choice: a message and a vertical list of buttons
----------------------------------------------------------------------------------------------

--- opts: title, text (optional message), options = { {label=, value=, enabled=} }, onChoose(value), width
---@param opts {title?: string, text?: string, options: {label: string, value: any, enabled?: boolean}[], onChoose: fun(value: any), width?: number}
---@return Modal
function Modals.choice(opts)
    local layout = MODAL.CHOICE
    local width = opts.width or layout.WIDTH
    local innerW = width - layout.PAD * 2
    local titleH = math.ceil(UI.lineHeight(layout.TITLE_FONT))
    local textH = opts.text and math.ceil(UI.wrappedHeight(opts.text, layout.TEXT_FONT, innerW)) or 0
    local height = layout.EXTRA_HEIGHT + titleH + layout.GAP + (textH > 0 and textH + layout.GAP or 0)
        + #opts.options * layout.BUTTON_PITCH + layout.PAD_BOTTOM

    local dialog = Dialog.new({ w = width, h = height })
    local self = newModal(dialog)
    local cursorY = layout.PAD_TOP
    Label.new({ parent = dialog.panel, x = layout.PAD, y = cursorY, w = innerW, h = titleH, text = opts.title or "",
        size = layout.TITLE_FONT, color = Config.COLOR.TITLE, align = "center" })
    cursorY = cursorY + titleH + layout.GAP
    if textH > 0 then
        Label.new({ parent = dialog.panel, x = layout.PAD, y = cursorY, w = innerW, h = textH, text = opts.text,
            size = layout.TEXT_FONT, color = Config.COLOR.TEXT_SOFT, align = "center", wrap = true })
        cursorY = cursorY + textH + layout.GAP
    end

    self.actions = {}
    for i, option in ipairs(opts.options) do
        local button = Button.new({
            parent = dialog.panel, x = layout.BUTTON_INSET, y = cursorY, w = width - layout.BUTTON_INSET * 2, h = layout.BUTTON_H,
            label = option.label, size = layout.BUTTON_FONT, enabled = option.enabled ~= false,
            -- Option button click: reports the option's value through opts.onChoose.
            onClick = function() opts.onChoose(option.value) end,
        })
        self.parts[i] = button
        self.actions[i] = { role = "option", label = option.label, enabled = option.enabled ~= false,
            -- Test hook: clicks this option's button.
            run = function() button:click() end }
        cursorY = cursorY + layout.BUTTON_PITCH
    end
    return self
end

----------------------------------------------------------------------------------------------
-- Card list: grid of cards with captions, selection state and buttons
----------------------------------------------------------------------------------------------

--- opts: title (string or function), subtitle, items = { {code=, faceDown=, caption=, selected=, enabled=, badge=} },
---       onItem(index), buttons = { {label=, enabled=bool|fn, action=fn} }, closeable (adds Close), onClose
---@param opts {title?: string|(fun(): string), subtitle?: string, items: {code: integer, faceDown?: boolean, caption?: string, selected?: boolean, enabled?: boolean, badge?: string}[], onItem?: fun(index: integer), buttons?: {label: string, enabled?: boolean|(fun(): boolean), action: fun()}[], closeable?: boolean, onClose?: fun()}
---@return Modal
function Modals.cardList(opts)
    local layout = MODAL.CARD_LIST
    local itemW, itemH, GAP, capH = layout.ITEM_W, layout.ITEM_H, layout.GAP, layout.CAPTION_H
    local panelW = math.min(UI.W - layout.SCREEN_MARGIN, layout.MAX_W)
    local cols = math.max(1, math.floor((panelW - layout.SIDE_PAD + GAP) / (itemW + GAP)))
    local rows = math.ceil(#opts.items / cols)
    local gridH = rows * (itemH + capH + GAP)
    local viewH = math.min(gridH, UI.H - layout.SCREEN_MARGIN - layout.RESERVED_H)
    local panelH = layout.HEADER_H + viewH + layout.FOOTER_H

    local dialog = Dialog.new({ w = panelW, h = panelH })
    local self = newModal(dialog)
    self.items = opts.items
    -- Title text: opts.title may be a string or a function returning one. Returns the string.
    ---@return string
    local function currentTitle()
        local title = opts.title
        if type(title) == "function" then return title() end
        return title or ""
    end

    local title = Label.new({ parent = dialog.panel, x = layout.PAD, y = layout.TITLE_Y, w = panelW - layout.PAD * 2,
        h = math.ceil(UI.lineHeight(layout.TITLE_FONT)), text = currentTitle(), size = layout.TITLE_FONT,
        color = Config.COLOR.TITLE, align = "center" })
    if opts.subtitle then
        Label.new({ parent = dialog.panel, x = layout.PAD, y = layout.SUBTITLE_Y, w = panelW - layout.PAD * 2,
            h = math.ceil(UI.lineHeight(layout.SUBTITLE_FONT)), text = opts.subtitle, size = layout.SUBTITLE_FONT,
            color = Config.COLOR.TEXT_BLURB, align = "center" })
    end

    local gridW = cols * (itemW + GAP) - GAP
    local startX = layout.CLIP_LEFT + (panelW - layout.SIDE_PAD - gridW) / 2
    self.grid = CardGrid.new({
        parent = dialog.panel, x = layout.PAD - layout.CLIP_LEFT, y = layout.GRID_Y - layout.CLIP_TOP,
        w = panelW - layout.PAD + layout.CLIP_LEFT - layout.CLIP_RIGHT, h = viewH + layout.CLIP_TOP,
        columns = cols, cardW = itemW, cardH = itemH, pitchX = itemW + GAP, pitchY = itemH + capH + GAP,
        origin = { x = startX, y = layout.CLIP_TOP }, caption = capH, captionFont = layout.CAPTION_FONT, badgeOffset = layout.BADGE_OFFSET,
        highlight = opts.onItem and "SELECTABLE" or nil,
        -- A press on a card of the list: a left click on an enabled card calls opts.onItem(index) after the frame. index: card number; button: mouse button; item: the card entry.
        onPress = function(index, button, _, _, item)
            if button == 1 and index and item and item.enabled ~= false and opts.onItem then
                -- Deferred item pick: reports the chosen index to opts.onItem. index: position of the item.
                UI.defer(function() opts.onItem(index) end)
            end
        end,
    })
    self.grid:setItems(opts.items)

    -- buttons
    local defs = {}
    for _, button in ipairs(opts.buttons or {}) do defs[#defs + 1] = button end
    if opts.closeable then defs[#defs + 1] = { label = "Close", action = opts.onClose } end
    local buttonW, buttonH, bgap = layout.BUTTON_W, layout.BUTTON_H, layout.BUTTON_GAP
    local total = #defs * buttonW + (#defs - 1) * bgap
    local buttonX = (panelW - total) / 2
    self.buttons = {}
    -- Whether a button definition is enabled now. def: { enabled = boolean | function | nil (= enabled) }.
    local function enabledOf(def)
        local enabled = def.enabled
        if type(enabled) == "function" then enabled = enabled() end
        if enabled == nil then enabled = true end
        return enabled
    end
    for i, def in ipairs(defs) do
        self.buttons[i] = Button.new({
            parent = dialog.panel, x = buttonX + (i - 1) * (buttonW + bgap), y = panelH - layout.BUTTON_FROM_BOTTOM, w = buttonW, h = buttonH,
            label = def.label, size = layout.BUTTON_FONT, enabled = enabledOf(def),
            -- Button click: runs the button's action.
            onClick = function() if def.action then def.action() end end,
        })
    end

    -- Per-frame refresh: updates the title, enables/disables buttons, tracks the hovered card.
    function self.refresh()
        title:setText(currentTitle())
        for i, def in ipairs(defs) do self.buttons[i]:setEnabled(enabledOf(def)) end
        local mx, my = UI.mouse()
        self.grid:update(mx, my, false)
        local item = self.grid.hoverIndex and opts.items[self.grid.hoverIndex]
        self.hoverCode = (item and not item.faceDown) and item.code or nil
    end

    -- Lists everything a test driver can do: button and card-click actions with { role, label, enabled, run }.
    function self.automationActions()
        local out = {}
        for i, def in ipairs(defs) do
            out[#out + 1] = { role = (def.label == "Confirm" or def.label == "Finish") and "confirm" or "button",
                -- Automation hook: clicks the button for this entry (i = button index).
                label = def.label, enabled = enabledOf(def), run = function() self.buttons[i]:click() end }
        end
        for i, item in ipairs(opts.items) do
            out[#out + 1] = { role = "item", label = item.caption or tostring(item.code),
                enabled = item.enabled ~= false and opts.onItem ~= nil and not item.selected,
                -- Test hook: clicks card number i.
                run = function() opts.onItem(i) end }
        end
        return out
    end
    -- Test hook: returns the actions (see automationActions).
    self.automation = function() return self.automationActions() end
    return self
end

----------------------------------------------------------------------------------------------
-- Bit mask picker (race / attribute announcements)
----------------------------------------------------------------------------------------------

--- opts: title, entries = { {label=, mask=} }, count, onConfirm(mask)
---@param opts {title?: string, entries: {label: string, mask: integer}[], count: integer, onConfirm: fun(mask: integer)}
---@return Modal
function Modals.mask(opts)
    local layout = MODAL.MASK
    local cols, buttonW, buttonH, gap = layout.COLUMNS, layout.BUTTON_W, layout.BUTTON_H, layout.GAP
    local rows = math.ceil(#opts.entries / cols)
    local width = cols * (buttonW + gap) + layout.PAD * 2
    local height = layout.HEADER_H + rows * (buttonH + gap) + layout.FOOTER_H
    local dialog = Dialog.new({ w = width, h = height })
    local self = newModal(dialog)
    local chosen = {}

    -- number of chosen entries / the combined mask
    local function popcount()
        local count = 0
        for _ in pairs(chosen) do count = count + 1 end
        return count
    end
    -- Adds up the chosen bit masks. Returns the combined mask.
    local function value()
        local total = 0
        for mask in pairs(chosen) do total = total + mask end
        return total
    end

    Label.new({ parent = dialog.panel, x = layout.PAD, y = layout.TITLE_Y, w = width - layout.PAD * 2,
        h = math.ceil(UI.lineHeight(layout.TITLE_FONT)), text = opts.title, size = layout.TITLE_FONT,
        color = Config.COLOR.TITLE, align = "center" })
    local hint = Label.new({ parent = dialog.panel, x = layout.PAD, y = layout.HINT_Y, w = width - layout.PAD * 2,
        h = math.ceil(UI.lineHeight(layout.HINT_FONT)), text = "", size = layout.HINT_FONT,
        color = Config.COLOR.TEXT_LIGHT, align = "center" })

    local buttons = {}
    -- Toggles an entry. mask: the entry's bit.
    local function toggle(mask)
        if chosen[mask] then
            chosen[mask] = nil
        elseif popcount() < opts.count then
            chosen[mask] = true
        elseif opts.count == 1 then
            chosen = { [mask] = true }
        end
    end
    for i, entry in ipairs(opts.entries) do
        local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
        buttons[i] = Button.new({
            parent = dialog.panel, x = layout.PAD + col * (buttonW + gap), y = layout.GRID_Y + row * (buttonH + gap), w = buttonW, h = buttonH,
            -- Toggle button click: flips the bit of this entry in the selection. entry.mask: bit to toggle.
            label = entry.label, size = layout.BUTTON_FONT, onClick = function() toggle(entry.mask) end,
        })
    end
    local confirm = Button.new({
        parent = dialog.panel, x = (width - layout.CONFIRM_W) / 2, y = height - layout.CONFIRM_FROM_BOTTOM,
        w = layout.CONFIRM_W, h = layout.CONFIRM_H, label = "Confirm", size = layout.CONFIRM_FONT, enabled = false,
        -- Confirm button click: reports the chosen mask through opts.onConfirm.
        onClick = function() opts.onConfirm(value()) end,
    })

    -- Per-frame refresh: updates the hint text, which entries look chosen, and whether Confirm can be used.
    function self.refresh()
        hint:setText(("Choose %d (%d selected)"):format(opts.count, popcount()))
        for i, entry in ipairs(opts.entries) do
            buttons[i]:setStyle(chosen[entry.mask] and "SELECTED" or "DEFAULT")
        end
        confirm:setEnabled(popcount() == opts.count)
    end
    self.refresh()

    -- Lists the actions a test driver can take: each entry plus Confirm, as { role, label, enabled, run }.
    self.automation = function()
        local out = {}
        for i, entry in ipairs(opts.entries) do
            -- Automation hook: clicks the toggle button for this entry (i = button index).
            out[#out + 1] = { role = "item", label = entry.label, enabled = true, run = function() buttons[i]:click() end }
        end
        -- Automation hook: clicks the Confirm button.
        out[#out + 1] = { role = "confirm", label = "Confirm", enabled = popcount() == opts.count, run = function() confirm:click() end }
        return out
    end
    return self
end

--- Entries for Modals.mask built from an availability bit mask.
---@param names {[1]: integer, [2]: string}[] e.g. text.raceNames
---@param available integer Mask of the allowed choices
---@return {label: string, mask: integer}[]
function Modals.maskEntries(names, available)
    local entries = {}
    for _, entry in ipairs(names) do
        if bit.band(available % Constants.MASK_32, entry[1]) ~= 0 then
            entries[#entries + 1] = { label = entry[2], mask = entry[1] }
        end
    end
    return entries
end

----------------------------------------------------------------------------------------------
-- Announce a card by name (ANNOUNCE_CARD)
----------------------------------------------------------------------------------------------

--- opts: opcodes (from the request), onChoose(code)
---@param opts {opcodes: integer[], onChoose: fun(code: integer)}
---@return Modal
function Modals.announceCard(opts)
    local layout = MODAL.ANNOUNCE
    local width, height = layout.WIDTH, layout.HEADER_H + layout.MAX_RESULTS * layout.ROW_PITCH + layout.FOOTER_H
    local dialog = Dialog.new({ w = width, h = height })
    local self = newModal(dialog)
    self.query, self.results = "", {}

    Label.new({ parent = dialog.panel, x = layout.TITLE_PAD, y = layout.TITLE_Y, w = width - layout.TITLE_PAD * 2,
        h = math.ceil(UI.lineHeight(layout.TITLE_FONT)), text = "Declare a card", size = layout.TITLE_FONT,
        color = Config.COLOR.TITLE, align = "center" })

    local rowButtons = {}
    -- Re-runs the search for the text in the box and fills the result rows.
    local function refreshResults()
        self.results = {}
        if #self.query >= layout.MIN_QUERY then
            for _, card in ipairs(db.searchByName(self.query, layout.SEARCH_LIMIT)) do
                if announce.isDeclarable(card, opts.opcodes) then
                    self.results[#self.results + 1] = card
                    if #self.results >= layout.MAX_RESULTS then break end
                end
            end
        end
        for i, button in ipairs(rowButtons) do
            local card = self.results[i]
            button:setVisible(card ~= nil)
            if card then button:setLabel(card.name) end
        end
    end

    self.field = TextField.new({
        parent = dialog.panel, x = layout.PAD, y = layout.INPUT_Y, w = width - layout.PAD * 2, h = layout.INPUT_H, size = layout.INPUT_FONT,
        placeholder = "Type at least " .. layout.MIN_QUERY .. " letters of the name...",
        -- The search text changed. query: the new text; the result list is refreshed.
        onChange = function(query) self.query = query; refreshResults() end,
    })
    self.field:focus()

    for i = 1, layout.MAX_RESULTS do
        rowButtons[i] = require("src.ui.widgets.listrow").new({
            parent = dialog.panel, x = layout.PAD, y = layout.ROWS_Y + (i - 1) * layout.ROW_PITCH, w = width - layout.PAD * 2, h = layout.ROW_H,
            label = "", size = layout.ROW_FONT,
            -- A result row was clicked: announces that card. (Row i of the result list.)
            onClick = function()
                local card = self.results[i]
                if card then opts.onChoose(card.code) end
            end,
        })
        rowButtons[i]:setVisible(false)
    end

    -- Per-frame refresh: shows the result rows and finds the card under the mouse for the info panel.
    function self.refresh()
        local hovered
        local mx, my = UI.mouse()
        for i, button in ipairs(rowButtons) do
            local element = button.element
            if self.results[i] and mx >= element.x and mx <= element.x + element.width and my >= element.y and my <= element.y + element.height then
                hovered = self.results[i].code
            end
        end
        self.hoverCode = hovered
    end

    -- Lists the actions a test driver can take: one per result, or a typing action when nothing is found yet.
    self.automation = function()
        local out = {}
        for i, card in ipairs(self.results) do
            -- Automation hook: clicks the result row for this card (i = row index).
            out[#out + 1] = { role = "item", label = card.name, enabled = true, run = function() rowButtons[i]:click() end }
        end
        if #out == 0 then
            -- Automation hook: types a search query into the text field and refreshes the results.
            out[1] = { role = "type", label = "type", enabled = true, run = function()
                self.query = "a"; self.field:setText("ae"); self.query = "ae"; refreshResults()
            end }
        end
        return out
    end
    return self
end

return Modals
