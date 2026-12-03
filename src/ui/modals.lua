-- Modal dialogs. Every modal exposes: draw(mx, my), mousepressed(x, y, button) -> consumed,
-- optional wheelmoved / textinput / keypressed, and `hoverCode` (for the card info panel).
-- Sizes and colours come from K.MODAL / K.COLOR in src/engine/luaconstants.lua.
local bit = require("bit")
local gfx = require("src.ui.gfx")
local K = require("src.engine.luaconstants")
local db = require("src.engine.db")
local text = require("src.engine.text")
local announce = require("src.engine.announce")

local Modals = {}
local M = K.MODAL

local function dim()
    gfx.color(K.COLOR.BLACK, M.DIM_ALPHA)
    love.graphics.rectangle("fill", 0, 0, gfx.W, gfx.H)
end

local function wrappedHeight(font, str, width)
    local _, lines = font:getWrap(str, width)
    return #lines * font:getHeight()
end

----------------------------------------------------------------------------------------------
-- Choice: a message and a vertical list of buttons
----------------------------------------------------------------------------------------------

-- opts: title, text, options = { {label=, value=, enabled=} }, onChoose(value)
function Modals.choice(opts)
    local S = M.CHOICE
    local self = { buttons = {} }
    local width = opts.width or S.WIDTH

    function self:draw(mx, my)
        dim()
        local tf, bf = gfx.font(S.TITLE_FONT), gfx.font(S.TEXT_FONT)
        local textH = opts.text and wrappedHeight(bf, opts.text, width - S.PAD * 2) or 0
        local height = S.EXTRA_HEIGHT + tf:getHeight() + S.GAP + (textH > 0 and textH + S.GAP or 0)
            + #opts.options * S.BUTTON_PITCH + S.PAD_BOTTOM
        local x, y = (gfx.W - width) / 2, (gfx.H - height) / 2
        gfx.panel(x, y, width, height, M.ALPHA)

        local cy = y + S.PAD_TOP
        love.graphics.setFont(tf)
        gfx.color(K.COLOR.TITLE)
        love.graphics.printf(opts.title or "", x + S.PAD, cy, width - S.PAD * 2, "center")
        cy = cy + tf:getHeight() + S.GAP
        if textH > 0 then
            love.graphics.setFont(bf)
            gfx.color(K.COLOR.TEXT_SOFT)
            love.graphics.printf(opts.text, x + S.PAD, cy, width - S.PAD * 2, "center")
            cy = cy + textH + S.GAP
        end

        self.buttons = {}
        for i, option in ipairs(opts.options) do
            local rect = gfx.button(option.label, x + S.BUTTON_INSET, cy, width - S.BUTTON_INSET * 2, S.BUTTON_H,
                option.enabled ~= false, mx, my, S.BUTTON_FONT)
            rect.option = option
            self.buttons[i] = rect
            cy = cy + S.BUTTON_PITCH
        end
    end

    function self:mousepressed(x, y, button)
        if button ~= 1 then return true end
        for _, rect in ipairs(self.buttons) do
            if rect.option.enabled ~= false and gfx.inside(rect, x, y) then
                opts.onChoose(rect.option.value)
                return true
            end
        end
        return true
    end

    return self
end

----------------------------------------------------------------------------------------------
-- Card list: grid of cards with captions, selection state and buttons
----------------------------------------------------------------------------------------------

-- opts: title, subtitle, items = { {code=, faceDown=, caption=, selected=, enabled=, badge=} },
--       onItem(index), buttons = { {label=, enabled=bool|fn, action=fn} }, closeable (adds Close)
function Modals.cardList(opts)
    local S = M.CARD_LIST
    local self = { scroll = 0, hoverCode = nil, itemRects = {}, buttonRects = {}, items = opts.items }
    local IW, IH, GAP = S.ITEM_W, S.ITEM_H, S.GAP

    local function layout()
        local panelW = math.min(gfx.W - S.SCREEN_MARGIN, S.MAX_W)
        local cols = math.max(1, math.floor((panelW - S.SIDE_PAD + GAP) / (IW + GAP)))
        local capH = S.CAPTION_H
        local rows = math.ceil(#opts.items / cols)
        local gridH = rows * (IH + capH + GAP)
        local viewH = math.min(gridH, gfx.H - S.SCREEN_MARGIN - S.RESERVED_H)
        local panelH = S.HEADER_H + viewH + S.FOOTER_H
        return panelW, panelH, cols, capH, gridH, viewH
    end

    function self:draw(mx, my)
        dim()
        local panelW, panelH, cols, capH, gridH, viewH = layout()
        local x, y = (gfx.W - panelW) / 2, (gfx.H - panelH) / 2
        gfx.panel(x, y, panelW, panelH, M.ALPHA)

        love.graphics.setFont(gfx.font(S.TITLE_FONT))
        gfx.color(K.COLOR.TITLE)
        love.graphics.printf(type(opts.title) == "function" and opts.title() or opts.title or "",
            x + S.PAD, y + S.TITLE_Y, panelW - S.PAD * 2, "center")
        if opts.subtitle then
            love.graphics.setFont(gfx.font(S.SUBTITLE_FONT))
            gfx.color(K.COLOR.TEXT_BLURB)
            love.graphics.printf(opts.subtitle, x + S.PAD, y + S.SUBTITLE_Y, panelW - S.PAD * 2, "center")
        end

        local gx, gy = x + S.PAD, y + S.GRID_Y
        self.maxScroll = math.max(0, gridH - viewH)
        self.scroll = math.max(0, math.min(self.scroll, self.maxScroll))
        local ox, oy, ow, oh = love.graphics.getScissor()
        local sx, sy = love.graphics.transformPoint(gx - S.CLIP_LEFT, gy - S.CLIP_TOP)
        local ex, ey = love.graphics.transformPoint(gx + panelW - S.CLIP_RIGHT, gy + viewH)
        love.graphics.setScissor(sx, sy, ex - sx, ey - sy)

        self.itemRects = {}
        self.hoverCode = nil
        local gridW = cols * (IW + GAP) - GAP
        local startX = gx + (panelW - S.SIDE_PAD - gridW) / 2
        for i, item in ipairs(opts.items) do
            local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
            local ix = startX + col * (IW + GAP)
            local iy = gy + row * (IH + capH + GAP) - self.scroll
            local rect = { x = ix, y = iy, w = IW, h = IH, index = i }
            if iy + IH + capH > gy and iy < gy + viewH then
                local enabled = item.enabled ~= false
                gfx.drawCardAt(item.code, ix + IW / 2, iy + IH / 2, IW, IH, {
                    faceDown = item.faceDown, dim = not enabled,
                })
                if item.selected then
                    gfx.highlight("SELECTED", ix, iy, IW, IH, K.UI.OUTLINE.WIDTH)
                elseif enabled and opts.onItem then
                    gfx.highlight("SELECTABLE", ix, iy, IW, IH, K.UI.OUTLINE.WIDTH_THIN)
                end
                if item.badge then gfx.badge(item.badge, ix + S.BADGE_OFFSET, iy + S.BADGE_OFFSET, 0, 0, 0) end
                if item.caption then
                    love.graphics.setFont(gfx.font(S.CAPTION_FONT))
                    gfx.color(K.COLOR.TEXT_SOFT)
                    love.graphics.printf(item.caption, ix - S.CAPTION_BLEED, iy + IH + S.CAPTION_GAP, IW + S.CAPTION_BLEED * 2, "center")
                end
                if gfx.inside(rect, mx, my) and my >= gy and my <= gy + viewH then
                    self.hoverCode = (not item.faceDown) and item.code or nil
                end
            end
            self.itemRects[#self.itemRects + 1] = rect
        end
        if ox then love.graphics.setScissor(ox, oy, ow, oh) else love.graphics.setScissor() end

        -- buttons
        local buttons = opts.buttons or {}
        if opts.closeable then
            buttons = { unpack(buttons) }
            buttons[#buttons + 1] = { label = "Close", action = opts.onClose }
        end
        self.buttonRects = {}
        local bw, bh, gap = S.BUTTON_W, S.BUTTON_H, S.BUTTON_GAP
        local total = #buttons * bw + (#buttons - 1) * gap
        local bx = x + (panelW - total) / 2
        for i, b in ipairs(buttons) do
            local enabled = b.enabled
            if type(enabled) == "function" then enabled = enabled() end
            if enabled == nil then enabled = true end
            local rect = gfx.button(b.label, bx + (i - 1) * (bw + gap), y + panelH - S.BUTTON_FROM_BOTTOM, bw, bh,
                enabled, mx, my, S.BUTTON_FONT)
            rect.button, rect.enabled = b, enabled
            self.buttonRects[i] = rect
        end
    end

    function self:wheelmoved(_, dy)
        self.scroll = math.max(0, math.min(self.maxScroll or 0, self.scroll - dy * S.SCROLL_STEP))
    end

    function self:mousepressed(x, y, button)
        if button ~= 1 then return true end
        for _, rect in ipairs(self.buttonRects) do
            if rect.enabled and gfx.inside(rect, x, y) then
                rect.button.action()
                return true
            end
        end
        if opts.onItem then
            for _, rect in ipairs(self.itemRects) do
                local item = opts.items[rect.index]
                if item.enabled ~= false and gfx.inside(rect, x, y) then
                    opts.onItem(rect.index)
                    return true
                end
            end
        end
        return true
    end

    return self
end

----------------------------------------------------------------------------------------------
-- Bit mask picker (race / attribute announcements)
----------------------------------------------------------------------------------------------

-- opts: title, entries = { {label=, mask=} }, count, onConfirm(mask)
function Modals.mask(opts)
    local S = M.MASK
    local chosen = {}
    local function popcount()
        local n = 0
        for _ in pairs(chosen) do n = n + 1 end
        return n
    end
    local function value()
        local v = 0
        for mask in pairs(chosen) do v = v + mask end
        return v
    end

    local self = { rects = {} }
    function self:draw(mx, my)
        dim()
        local cols, bw, bh, gap = S.COLUMNS, S.BUTTON_W, S.BUTTON_H, S.GAP
        local rows = math.ceil(#opts.entries / cols)
        local width = cols * (bw + gap) + S.PAD * 2
        local height = S.HEADER_H + rows * (bh + gap) + S.FOOTER_H
        local x, y = (gfx.W - width) / 2, (gfx.H - height) / 2
        gfx.panel(x, y, width, height, M.ALPHA)
        love.graphics.setFont(gfx.font(S.TITLE_FONT))
        gfx.color(K.COLOR.TITLE)
        love.graphics.printf(opts.title, x + S.PAD, y + S.TITLE_Y, width - S.PAD * 2, "center")
        love.graphics.setFont(gfx.font(S.HINT_FONT))
        gfx.color(K.COLOR.TEXT_LIGHT)
        love.graphics.printf(("Choose %d (%d selected)"):format(opts.count, popcount()), x + S.PAD, y + S.HINT_Y, width - S.PAD * 2, "center")

        self.rects = {}
        for i, entry in ipairs(opts.entries) do
            local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
            local bx, by = x + S.PAD + col * (bw + gap), y + S.GRID_Y + row * (bh + gap)
            local label = (chosen[entry.mask] and "[x] " or "") .. entry.label
            local rect = gfx.button(label, bx, by, bw, bh, true, mx, my, S.BUTTON_FONT)
            if chosen[entry.mask] then gfx.highlight("SELECTED", bx, by, bw, bh, K.UI.OUTLINE.WIDTH_MEDIUM) end
            rect.entry = entry
            self.rects[#self.rects + 1] = rect
        end
        local ok = popcount() == opts.count
        self.confirm = gfx.button("Confirm", x + (width - S.CONFIRM_W) / 2, y + height - S.CONFIRM_FROM_BOTTOM,
            S.CONFIRM_W, S.CONFIRM_H, ok, mx, my, S.CONFIRM_FONT)
        self.confirm.enabled = ok
    end

    function self:mousepressed(px, py, button)
        if button ~= 1 then return true end
        if self.confirm and self.confirm.enabled and gfx.inside(self.confirm, px, py) then
            opts.onConfirm(value())
            return true
        end
        for _, rect in ipairs(self.rects) do
            if gfx.inside(rect, px, py) then
                local mask = rect.entry.mask
                if chosen[mask] then
                    chosen[mask] = nil
                elseif popcount() < opts.count then
                    chosen[mask] = true
                elseif opts.count == 1 then
                    chosen = { [mask] = true }
                end
                return true
            end
        end
        return true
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
    local self = { query = "", results = {}, rects = {}, hoverCode = nil }

    local function refresh()
        self.results = {}
        if #self.query < S.MIN_QUERY then return end
        for _, card in ipairs(db.searchByName(self.query, S.SEARCH_LIMIT)) do
            if announce.isDeclarable(card, opts.opcodes) then
                self.results[#self.results + 1] = card
                if #self.results >= S.MAX_RESULTS then break end
            end
        end
    end

    function self:draw(mx, my)
        dim()
        local width, height = S.WIDTH, S.HEADER_H + S.MAX_RESULTS * S.ROW_PITCH + S.FOOTER_H
        local x, y = (gfx.W - width) / 2, (gfx.H - height) / 2
        gfx.panel(x, y, width, height, M.ALPHA)
        love.graphics.setFont(gfx.font(S.TITLE_FONT))
        gfx.color(K.COLOR.TITLE)
        love.graphics.printf("Declare a card", x + S.TITLE_PAD, y + S.TITLE_Y, width - S.TITLE_PAD * 2, "center")

        local ix, iy, iw, ih = x + S.PAD, y + S.INPUT_Y, width - S.PAD * 2, S.INPUT_H
        gfx.color(K.COLOR.INPUT_FILL)
        love.graphics.rectangle("fill", ix, iy, iw, ih, S.RADIUS, S.RADIUS)
        gfx.color(K.COLOR.INPUT_BORDER)
        love.graphics.rectangle("line", ix, iy, iw, ih, S.RADIUS, S.RADIUS)
        love.graphics.setFont(gfx.font(S.INPUT_FONT))
        local shown = self.query ~= "" and self.query or ("Type at least " .. S.MIN_QUERY .. " letters of the name...")
        gfx.color(self.query == "" and K.COLOR.TEXT_FAINT or K.COLOR.TEXT)
        love.graphics.print(shown .. ((love.timer.getTime() % 1 < K.UI.CARET_ON and self.query ~= "") and "|" or ""),
            ix + S.INPUT_TEXT_X, iy + S.INPUT_TEXT_Y)

        self.rects, self.hoverCode = {}, nil
        for i, card in ipairs(self.results) do
            local rect = { x = x + S.PAD, y = y + S.ROWS_Y + (i - 1) * S.ROW_PITCH, w = width - S.PAD * 2, h = S.ROW_H, card = card }
            local hovered = gfx.inside(rect, mx, my)
            gfx.color(hovered and K.COLOR.LIST_ROW_HOVER or K.COLOR.LIST_ROW)
            love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, S.RADIUS, S.RADIUS)
            gfx.color(K.COLOR.TEXT)
            love.graphics.setFont(gfx.font(S.ROW_FONT))
            love.graphics.print(card.name, rect.x + S.ROW_TEXT_X, rect.y + S.ROW_TEXT_Y)
            if hovered then self.hoverCode = card.code end
            self.rects[i] = rect
        end
    end

    function self:textinput(t)
        self.query = self.query .. t
        refresh()
    end

    function self:keypressed(key)
        if key == "backspace" then
            self.query = self.query:sub(1, -2)
            refresh()
        end
    end

    function self:mousepressed(x, y, button)
        if button ~= 1 then return true end
        for _, rect in ipairs(self.rects) do
            if gfx.inside(rect, x, y) then
                opts.onChoose(rect.card.code)
                return true
            end
        end
        return true
    end

    return self
end

return Modals
