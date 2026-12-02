-- Modal dialogs. Every modal exposes: draw(mx, my), mousepressed(x, y, button) -> consumed,
-- optional wheelmoved / textinput / keypressed, and `hoverCode` (for the card info panel).
local bit = require("bit")
local gfx = require("src.ui.gfx")
local db = require("src.engine.db")
local text = require("src.engine.text")
local announce = require("src.engine.announce")

local Modals = {}

local function dim()
    love.graphics.setColor(0, 0, 0, 0.62)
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
    local self = { buttons = {} }
    local width = opts.width or 660

    function self:draw(mx, my)
        dim()
        local tf, bf = gfx.font(30), gfx.font(21)
        local textH = opts.text and wrappedHeight(bf, opts.text, width - 60) or 0
        local height = 42 + tf:getHeight() + 21 + (textH > 0 and textH + 21 or 0) + #opts.options * 66 + 27
        local x, y = (gfx.W - width) / 2, (gfx.H - height) / 2
        gfx.panel(x, y, width, height, 0.97)

        local cy = y + 27
        love.graphics.setFont(tf)
        love.graphics.setColor(1, 0.9, 0.5)
        love.graphics.printf(opts.title or "", x + 30, cy, width - 60, "center")
        cy = cy + tf:getHeight() + 21
        if textH > 0 then
            love.graphics.setFont(bf)
            love.graphics.setColor(0.9, 0.9, 0.95)
            love.graphics.printf(opts.text, x + 30, cy, width - 60, "center")
            cy = cy + textH + 21
        end

        self.buttons = {}
        for i, option in ipairs(opts.options) do
            local rect = gfx.button(option.label, x + 45, cy, width - 90, 54, option.enabled ~= false, mx, my, 22)
            rect.option = option
            self.buttons[i] = rect
            cy = cy + 66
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
    local self = { scroll = 0, hoverCode = nil, itemRects = {}, buttonRects = {}, items = opts.items }
    local IW, IH, GAP = 132, 189, 18

    local function layout()
        local panelW = math.min(gfx.W - 120, 1350)
        local cols = math.max(1, math.floor((panelW - 60 + GAP) / (IW + GAP)))
        local capH = 69
        local rows = math.ceil(#opts.items / cols)
        local gridH = rows * (IH + capH + GAP)
        local viewH = math.min(gridH, gfx.H - 120 - 225)
        local panelH = 105 + viewH + 105
        return panelW, panelH, cols, capH, gridH, viewH
    end

    function self:draw(mx, my)
        dim()
        local panelW, panelH, cols, capH, gridH, viewH = layout()
        local x, y = (gfx.W - panelW) / 2, (gfx.H - panelH) / 2
        gfx.panel(x, y, panelW, panelH, 0.97)

        love.graphics.setFont(gfx.font(30))
        love.graphics.setColor(1, 0.9, 0.5)
        love.graphics.printf(type(opts.title) == "function" and opts.title() or opts.title or "", x + 30, y + 18, panelW - 60, "center")
        if opts.subtitle then
            love.graphics.setFont(gfx.font(20))
            love.graphics.setColor(0.8, 0.85, 0.95)
            love.graphics.printf(opts.subtitle, x + 30, y + 60, panelW - 60, "center")
        end

        local gx, gy = x + 30, y + 99
        self.maxScroll = math.max(0, gridH - viewH)
        self.scroll = math.max(0, math.min(self.scroll, self.maxScroll))
        local ox, oy, ow, oh = love.graphics.getScissor()
        local sx, sy = love.graphics.transformPoint(gx - 6, gy - 9)
        local ex, ey = love.graphics.transformPoint(gx + panelW - 54, gy + viewH)
        love.graphics.setScissor(sx, sy, ex - sx, ey - sy)

        self.itemRects = {}
        self.hoverCode = nil
        local gridW = cols * (IW + GAP) - GAP
        local startX = gx + (panelW - 60 - gridW) / 2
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
                    gfx.outline(ix, iy, IW, IH, 0.2, 1, 0.4, 4)
                elseif enabled and opts.onItem then
                    gfx.outline(ix, iy, IW, IH, 1, 0.85, 0.2, 2)
                end
                if item.badge then gfx.badge(item.badge, ix + 3, iy + 3, 0, 0, 0) end
                if item.caption then
                    love.graphics.setFont(gfx.font(16))
                    love.graphics.setColor(0.9, 0.9, 0.95)
                    love.graphics.printf(item.caption, ix - 6, iy + IH + 5, IW + 12, "center")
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
        local bw, bh, gap = 195, 51, 18
        local total = #buttons * bw + (#buttons - 1) * gap
        local bx = x + (panelW - total) / 2
        for i, b in ipairs(buttons) do
            local enabled = b.enabled
            if type(enabled) == "function" then enabled = enabled() end
            if enabled == nil then enabled = true end
            local rect = gfx.button(b.label, bx + (i - 1) * (bw + gap), y + panelH - 75, bw, bh, enabled, mx, my, 21)
            rect.button, rect.enabled = b, enabled
            self.buttonRects[i] = rect
        end
    end

    function self:wheelmoved(_, dy)
        self.scroll = math.max(0, math.min(self.maxScroll or 0, self.scroll - dy * 60))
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
        local cols, bw, bh, gap = 3, 225, 48, 12
        local rows = math.ceil(#opts.entries / cols)
        local width = cols * (bw + gap) + 48
        local height = 150 + rows * (bh + gap) + 84
        local x, y = (gfx.W - width) / 2, (gfx.H - height) / 2
        gfx.panel(x, y, width, height, 0.97)
        love.graphics.setFont(gfx.font(30))
        love.graphics.setColor(1, 0.9, 0.5)
        love.graphics.printf(opts.title, x + 24, y + 21, width - 48, "center")
        love.graphics.setFont(gfx.font(20))
        love.graphics.setColor(0.85, 0.9, 1)
        love.graphics.printf(("Choose %d (%d selected)"):format(opts.count, popcount()), x + 24, y + 66, width - 48, "center")

        self.rects = {}
        for i, entry in ipairs(opts.entries) do
            local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
            local bx, by = x + 24 + col * (bw + gap), y + 114 + row * (bh + gap)
            local label = (chosen[entry.mask] and "[x] " or "") .. entry.label
            local rect = gfx.button(label, bx, by, bw, bh, true, mx, my, 20)
            if chosen[entry.mask] then gfx.outline(bx, by, bw, bh, 0.2, 1, 0.4, 3) end
            rect.entry = entry
            self.rects[#self.rects + 1] = rect
        end
        local ok = popcount() == opts.count
        self.confirm = gfx.button("Confirm", x + (width - 210) / 2, y + height - 69, 210, 51, ok, mx, my, 22)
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
        if bit.band(available % 4294967296, entry[1]) ~= 0 then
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
    local self = { query = "", results = {}, rects = {}, hoverCode = nil }

    local function refresh()
        self.results = {}
        if #self.query < 2 then return end
        for _, card in ipairs(db.searchByName(self.query, 300)) do
            if announce.isDeclarable(card, opts.opcodes) then
                self.results[#self.results + 1] = card
                if #self.results >= 12 then break end
            end
        end
    end

    function self:draw(mx, my)
        dim()
        local width, height = 780, 150 + 12 * 45 + 36
        local x, y = (gfx.W - width) / 2, (gfx.H - height) / 2
        gfx.panel(x, y, width, height, 0.97)
        love.graphics.setFont(gfx.font(30))
        love.graphics.setColor(1, 0.9, 0.5)
        love.graphics.printf("Declare a card", x + 24, y + 18, width - 48, "center")

        love.graphics.setColor(0.12, 0.13, 0.18)
        love.graphics.rectangle("fill", x + 30, y + 69, width - 60, 45, 6, 6)
        love.graphics.setColor(0.5, 0.55, 0.7)
        love.graphics.rectangle("line", x + 30, y + 69, width - 60, 45, 6, 6)
        love.graphics.setFont(gfx.font(22))
        love.graphics.setColor(1, 1, 1)
        local shown = self.query ~= "" and self.query or "Type at least 2 letters of the name..."
        if self.query == "" then love.graphics.setColor(0.5, 0.55, 0.65) end
        love.graphics.print(shown .. ((love.timer.getTime() % 1 < 0.5 and self.query ~= "") and "|" or ""), x + 42, y + 78)

        self.rects, self.hoverCode = {}, nil
        for i, card in ipairs(self.results) do
            local rect = { x = x + 30, y = y + 129 + (i - 1) * 45, w = width - 60, h = 42, card = card }
            local hovered = gfx.inside(rect, mx, my)
            love.graphics.setColor(hovered and 0.28 or 0.18, hovered and 0.36 or 0.22, hovered and 0.6 or 0.34)
            love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 6, 6)
            love.graphics.setColor(1, 1, 1)
            love.graphics.setFont(gfx.font(21))
            love.graphics.print(card.name, rect.x + 12, rect.y + 7)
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
