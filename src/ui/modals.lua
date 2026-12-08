-- Modal dialogs built from widgets (Dialog, Label, Button, CardGrid, TextField).
-- Every modal returned here exposes:
--   update()        call every frame (refreshes dynamic text/enabled states, hover tracking)
--   destroy()       removes the dialog from the screen
--   hoverCode       code of the card under the mouse, for the card info panel (or nil)
--   wheelmoved(dx, dy)   optional, scrolls card lists
--   automation()    list of { role, label, enabled, run } actions, used by tests and src/game/uisim.lua
-- Sizes and colours come from K.MODAL / K.COLOR in src/engine/luaconstants.lua.
local bit = require("bit")
local UI = require("src.ui.ui")
local K = require("src.engine.luaconstants")
local db = require("src.engine.db")
local text = require("src.engine.text")
local announce = require("src.engine.announce")
local Dialog = require("src.ui.widgets.dialog")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")
local CardGrid = require("src.ui.widgets.cardgrid")
local TextField = require("src.ui.widgets.textfield")

local Modals = {}
local M = K.MODAL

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
    if self.grid then self.grid:scrollBy(-dy * M.CARD_LIST.SCROLL_STEP) end
end

-- The actions a test driver can take, as { role, label, enabled, run }.
function Modal:automation() return self.actions or {} end

----------------------------------------------------------------------------------------------
-- Choice: a message and a vertical list of buttons
----------------------------------------------------------------------------------------------

-- opts: title, text (optional message), options = { {label=, value=, enabled=} }, onChoose(value), width
function Modals.choice(opts)
    local S = M.CHOICE
    local width = opts.width or S.WIDTH
    local innerW = width - S.PAD * 2
    local titleH = math.ceil(UI.lineHeight(S.TITLE_FONT))
    local textH = opts.text and math.ceil(UI.wrappedHeight(opts.text, S.TEXT_FONT, innerW)) or 0
    local height = S.EXTRA_HEIGHT + titleH + S.GAP + (textH > 0 and textH + S.GAP or 0)
        + #opts.options * S.BUTTON_PITCH + S.PAD_BOTTOM

    local dialog = Dialog.new({ w = width, h = height })
    local self = newModal(dialog)
    local cy = S.PAD_TOP
    Label.new({ parent = dialog.panel, x = S.PAD, y = cy, w = innerW, h = titleH, text = opts.title or "",
        size = S.TITLE_FONT, color = K.COLOR.TITLE, align = "center" })
    cy = cy + titleH + S.GAP
    if textH > 0 then
        Label.new({ parent = dialog.panel, x = S.PAD, y = cy, w = innerW, h = textH, text = opts.text,
            size = S.TEXT_FONT, color = K.COLOR.TEXT_SOFT, align = "center", wrap = true })
        cy = cy + textH + S.GAP
    end

    self.actions = {}
    for i, option in ipairs(opts.options) do
        local button = Button.new({
            parent = dialog.panel, x = S.BUTTON_INSET, y = cy, w = width - S.BUTTON_INSET * 2, h = S.BUTTON_H,
            label = option.label, size = S.BUTTON_FONT, enabled = option.enabled ~= false,
            -- Option button click: reports the option's value through opts.onChoose.
            onClick = function() opts.onChoose(option.value) end,
        })
        self.parts[i] = button
        self.actions[i] = { role = "option", label = option.label, enabled = option.enabled ~= false,
            -- Test hook: clicks this option's button.
            run = function() button:click() end }
        cy = cy + S.BUTTON_PITCH
    end
    return self
end

----------------------------------------------------------------------------------------------
-- Card list: grid of cards with captions, selection state and buttons
----------------------------------------------------------------------------------------------

-- opts: title (string or function), subtitle, items = { {code=, faceDown=, caption=, selected=, enabled=, badge=} },
--       onItem(index), buttons = { {label=, enabled=bool|fn, action=fn} }, closeable (adds Close), onClose
function Modals.cardList(opts)
    local S = M.CARD_LIST
    local IW, IH, GAP, capH = S.ITEM_W, S.ITEM_H, S.GAP, S.CAPTION_H
    local panelW = math.min(UI.W - S.SCREEN_MARGIN, S.MAX_W)
    local cols = math.max(1, math.floor((panelW - S.SIDE_PAD + GAP) / (IW + GAP)))
    local rows = math.ceil(#opts.items / cols)
    local gridH = rows * (IH + capH + GAP)
    local viewH = math.min(gridH, UI.H - S.SCREEN_MARGIN - S.RESERVED_H)
    local panelH = S.HEADER_H + viewH + S.FOOTER_H

    local dialog = Dialog.new({ w = panelW, h = panelH })
    local self = newModal(dialog)
    self.items = opts.items
    -- Title text: opts.title may be a string or a function returning one. Returns the string.
    local function currentTitle() return type(opts.title) == "function" and opts.title() or opts.title or "" end

    local title = Label.new({ parent = dialog.panel, x = S.PAD, y = S.TITLE_Y, w = panelW - S.PAD * 2,
        h = math.ceil(UI.lineHeight(S.TITLE_FONT)), text = currentTitle(), size = S.TITLE_FONT,
        color = K.COLOR.TITLE, align = "center" })
    if opts.subtitle then
        Label.new({ parent = dialog.panel, x = S.PAD, y = S.SUBTITLE_Y, w = panelW - S.PAD * 2,
            h = math.ceil(UI.lineHeight(S.SUBTITLE_FONT)), text = opts.subtitle, size = S.SUBTITLE_FONT,
            color = K.COLOR.TEXT_BLURB, align = "center" })
    end

    local gridW = cols * (IW + GAP) - GAP
    local startX = S.CLIP_LEFT + (panelW - S.SIDE_PAD - gridW) / 2
    self.grid = CardGrid.new({
        parent = dialog.panel, x = S.PAD - S.CLIP_LEFT, y = S.GRID_Y - S.CLIP_TOP,
        w = panelW - S.PAD + S.CLIP_LEFT - S.CLIP_RIGHT, h = viewH + S.CLIP_TOP,
        columns = cols, cardW = IW, cardH = IH, pitchX = IW + GAP, pitchY = IH + capH + GAP,
        origin = { x = startX, y = S.CLIP_TOP }, caption = capH, captionFont = S.CAPTION_FONT, badgeOffset = S.BADGE_OFFSET,
        highlight = opts.onItem and "SELECTABLE" or nil,
        -- A press on a card of the list: a left click on an enabled card calls opts.onItem(index) after the frame. index: card number; button: mouse button; item: the card entry.
        onPress = function(index, button, _, _, item)
            if button == 1 and item and item.enabled ~= false and opts.onItem then
                -- Deferred item pick: reports the chosen index to opts.onItem. index: position of the item.
                UI.defer(function() opts.onItem(index) end)
            end
        end,
    })
    self.grid:setItems(opts.items)

    -- buttons
    local defs = {}
    for _, b in ipairs(opts.buttons or {}) do defs[#defs + 1] = b end
    if opts.closeable then defs[#defs + 1] = { label = "Close", action = opts.onClose } end
    local bw, bh, bgap = S.BUTTON_W, S.BUTTON_H, S.BUTTON_GAP
    local total = #defs * bw + (#defs - 1) * bgap
    local bx = (panelW - total) / 2
    self.buttons = {}
    -- Whether a button definition is enabled now. def: { enabled = boolean | function | nil (= enabled) }.
    local function enabledOf(def)
        local e = def.enabled
        if type(e) == "function" then e = e() end
        if e == nil then e = true end
        return e
    end
    for i, def in ipairs(defs) do
        self.buttons[i] = Button.new({
            parent = dialog.panel, x = bx + (i - 1) * (bw + bgap), y = panelH - S.BUTTON_FROM_BOTTOM, w = bw, h = bh,
            label = def.label, size = S.BUTTON_FONT, enabled = enabledOf(def),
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

-- opts: title, entries = { {label=, mask=} }, count, onConfirm(mask)
function Modals.mask(opts)
    local S = M.MASK
    local cols, bw, bh, gap = S.COLUMNS, S.BUTTON_W, S.BUTTON_H, S.GAP
    local rows = math.ceil(#opts.entries / cols)
    local width = cols * (bw + gap) + S.PAD * 2
    local height = S.HEADER_H + rows * (bh + gap) + S.FOOTER_H
    local dialog = Dialog.new({ w = width, h = height })
    local self = newModal(dialog)
    local chosen = {}

    -- number of chosen entries / the combined mask
    local function popcount()
        local n = 0
        for _ in pairs(chosen) do n = n + 1 end
        return n
    end
    -- Adds up the chosen bit masks. Returns the combined mask.
    local function value()
        local v = 0
        for mask in pairs(chosen) do v = v + mask end
        return v
    end

    Label.new({ parent = dialog.panel, x = S.PAD, y = S.TITLE_Y, w = width - S.PAD * 2,
        h = math.ceil(UI.lineHeight(S.TITLE_FONT)), text = opts.title, size = S.TITLE_FONT,
        color = K.COLOR.TITLE, align = "center" })
    local hint = Label.new({ parent = dialog.panel, x = S.PAD, y = S.HINT_Y, w = width - S.PAD * 2,
        h = math.ceil(UI.lineHeight(S.HINT_FONT)), text = "", size = S.HINT_FONT,
        color = K.COLOR.TEXT_LIGHT, align = "center" })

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
            parent = dialog.panel, x = S.PAD + col * (bw + gap), y = S.GRID_Y + row * (bh + gap), w = bw, h = bh,
            -- Toggle button click: flips the bit of this entry in the selection. entry.mask: bit to toggle.
            label = entry.label, size = S.BUTTON_FONT, onClick = function() toggle(entry.mask) end,
        })
    end
    local confirm = Button.new({
        parent = dialog.panel, x = (width - S.CONFIRM_W) / 2, y = height - S.CONFIRM_FROM_BOTTOM,
        w = S.CONFIRM_W, h = S.CONFIRM_H, label = "Confirm", size = S.CONFIRM_FONT, enabled = false,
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

-- Entries for Modals.mask built from an availability bit mask.
function Modals.maskEntries(names, available)
    local entries = {}
    for _, entry in ipairs(names) do
        if bit.band(available % K.MASK_32, entry[1]) ~= 0 then
            entries[#entries + 1] = { label = entry[2], mask = entry[1] }
        end
    end
    return entries
end

----------------------------------------------------------------------------------------------
-- Announce a card by name (ANNOUNCE_CARD)
----------------------------------------------------------------------------------------------

-- opts: opcodes (from the request), onChoose(code)
function Modals.announceCard(opts)
    local S = M.ANNOUNCE
    local width, height = S.WIDTH, S.HEADER_H + S.MAX_RESULTS * S.ROW_PITCH + S.FOOTER_H
    local dialog = Dialog.new({ w = width, h = height })
    local self = newModal(dialog)
    self.query, self.results = "", {}

    Label.new({ parent = dialog.panel, x = S.TITLE_PAD, y = S.TITLE_Y, w = width - S.TITLE_PAD * 2,
        h = math.ceil(UI.lineHeight(S.TITLE_FONT)), text = "Declare a card", size = S.TITLE_FONT,
        color = K.COLOR.TITLE, align = "center" })

    local rowButtons = {}
    -- Re-runs the search for the text in the box and fills the result rows.
    local function refreshResults()
        self.results = {}
        if #self.query >= S.MIN_QUERY then
            for _, card in ipairs(db.searchByName(self.query, S.SEARCH_LIMIT)) do
                if announce.isDeclarable(card, opts.opcodes) then
                    self.results[#self.results + 1] = card
                    if #self.results >= S.MAX_RESULTS then break end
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
        parent = dialog.panel, x = S.PAD, y = S.INPUT_Y, w = width - S.PAD * 2, h = S.INPUT_H, size = S.INPUT_FONT,
        placeholder = "Type at least " .. S.MIN_QUERY .. " letters of the name...",
        -- The search text changed. t: the new text; the result list is refreshed.
        onChange = function(t) self.query = t; refreshResults() end,
    })
    self.field:focus()

    for i = 1, S.MAX_RESULTS do
        rowButtons[i] = require("src.ui.widgets.listrow").new({
            parent = dialog.panel, x = S.PAD, y = S.ROWS_Y + (i - 1) * S.ROW_PITCH, w = width - S.PAD * 2, h = S.ROW_H,
            label = "", size = S.ROW_FONT,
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
            local e = button.element
            if self.results[i] and mx >= e.x and mx <= e.x + e.width and my >= e.y and my <= e.y + e.height then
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
