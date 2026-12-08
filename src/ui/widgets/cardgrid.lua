-- CardGrid: a scrolling grid of cards, painted in one pass. It is the shared building block of the
-- deck editor (database results, Main/Extra/Side Deck) and of the card-list dialogs.
--
--   local grid = CardGrid.new({ parent = panel, x = 0, y = 0, w = 600, h = 500,
--       columns = 6, cardW = 90, cardH = 131, pitchX = 98, pitchY = 140,
--       view = { x = 10, y = 60, w = 580, h = 420 },        -- clip rectangle, relative to the widget
--       origin = { x = 12, y = 60 },                       -- where card 1 sits, relative to the widget
--       onPress = function(index, button, x, y) end })
--   grid:setItems(list)      -- each item needs .code; may also have .faceDown .enabled .caption .badge
--
-- Scrolling is in pixels. All positions handed to callbacks are stage pixels.
local UI = require("src.ui.ui")
local Config = require("src.config")
local Widget = require("src.ui.widgets.widget")
local gfx = require("src.ui.gfx")

---@class CardGridItem
---@field code integer
---@field faceDown? boolean
---@field enabled? boolean
---@field caption? string
---@field badge? string

---@class CardGridOptions
---@field parent? Widget|table|nil
---@field x? number
---@field y? number
---@field w number
---@field h number
---@field columns? integer
---@field cardW number
---@field cardH number
---@field pitchX? number
---@field pitchY? number
---@field view? Rect Clip rectangle relative to the widget
---@field origin? {x: number, y: number} Where card 1 sits, relative to the widget
---@field rows? integer
---@field snap? boolean Scroll by whole rows
---@field centerPartial? boolean Centre a last row that is not full
---@field caption? number Caption height under each card
---@field scrollbar? {x: number, y: number, w: number, h: number, markerHeight?: number, minThumb?: number, radius?: number, color?: PaletteColor, grab?: number, draggable?: boolean}
---@field selected? fun(index: integer, item: CardGridItem): boolean
---@field frame? table Selection frame look
---@field highlight? string
---@field onPress? fun(index: integer|nil, button: integer, x: number, y: number, item: CardGridItem|nil)
---@field drawCard? boolean Always draw the cards themselves (no outline-only look for disabled ones)
---@field badgeOffset? number
---@field captionFont? number
---@field z? number
---@field id? string

---@class CardGrid: Widget
---@field items table[]
---@field scroll number Pixels scrolled from the top
---@field opts CardGridOptions
---@field cols integer
---@field cardW number
---@field cardH number
---@field pitchX number
---@field pitchY number
---@field captionH number
---@field view Rect
---@field origin {x: number, y: number}
---@field centerPartial? boolean
---@field faded? integer
---@field marker? integer
---@field hoverIndex? integer Item under the mouse
---@field thumbDrag? table
local CardGrid = Widget.subclass()

--- Creates a grid. opts:
---   parent, x, y, w, h      the widget rectangle (pixels, relative to the parent)
---   columns, cardW, cardH, pitchX, pitchY     grid geometry in pixels
---   view = {x,y,w,h}        clip rectangle relative to the widget (default: the whole widget)
---   origin = {x,y}          position of the first card relative to the widget (default: top-left of the view)
---   rows                    number of fully visible rows (used to decide where a drag may insert; default from view)
---   snap                    scroll only by whole rows (the deck sections do this; the last row stays fully visible)
---   centerPartial           centre a last row that is not full (the deck sections do this)
---   caption                 height of the caption line under each card (0 = none)
---   scrollbar = { x, w, y, markerHeight, minThumb, radius, color, grab, draggable }  (relative to the widget)
---   selected(index, item)   returns true for items that get the selection frame
---   frame = { color, margin, width }   selection frame look
---   highlight               "SELECTABLE"... outline kind drawn around enabled items when onItem is used
---   onPress(index, button, x, y, item)  a mouse button went down on card `index` (nil index = empty space)
---   z, id
---@param opts CardGridOptions
---@return CardGrid
function CardGrid.new(opts)
    local self = setmetatable({}, CardGrid) --[[@as CardGrid]]
    self.opts = opts
    self.items = {}
    self.scroll = 0
    self.cols = opts.columns or 1
    self.cardW, self.cardH = opts.cardW, opts.cardH
    self.pitchX, self.pitchY = opts.pitchX or opts.cardW, opts.pitchY or opts.cardH
    self.captionH = opts.caption or 0
    self.view = opts.view or { x = 0, y = 0, w = opts.w, h = opts.h }
    self.origin = opts.origin or { x = self.view.x, y = self.view.y }
    self.centerPartial = opts.centerPartial
    self.faded, self.marker, self.hoverIndex = nil, nil, nil
    self.thumbDrag = nil
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0, width = opts.w, height = opts.h,
        -- Custom draw hook: FlexLove calls this to paint the grid.
        z = opts.z, customDraw = function() self:draw() end,
        -- FlexLove mouse events are handled by CardGrid:handleEvent. event: the FlexLove event table.
        onEvent = function(_, event) self:handleEvent(event) end,
    })
    return self
end

----------------------------------------------------------------------------------------------
-- Items and scrolling
----------------------------------------------------------------------------------------------

--- Replaces the cards shown. items: array of tables with .code (Card objects work as they are).
---@param items CardGridItem[]|Card[]
function CardGrid:setItems(items)
    self.items = items or {}
    self:setScroll(self.scroll)
end

--- Number of rows the items fill.
---@return integer
function CardGrid:rowCount()
    return math.ceil(#self.items / self.cols)
end

--- Furthest the grid can scroll, in pixels.
---@return number
function CardGrid:maxScroll()
    if self.opts.snap then
        return math.max(0, (self:rowCount() - self:visibleRows()) * self.pitchY)
    end
    local contentH = (self.origin.y - self.view.y) + self:rowCount() * self.pitchY
    return math.max(0, contentH - self.view.h)
end

--- Scrolls to `pixels` from the top (clamped to the content).
---@param pixels number
function CardGrid:setScroll(pixels)
    self.scroll = math.max(0, math.min(pixels or 0, self:maxScroll()))
end

--- Scrolls by a number of pixels (positive = down).
---@param pixels number
function CardGrid:scrollBy(pixels) self:setScroll(self.scroll + pixels) end

--- Scrolls by whole rows (positive = down); used by the mouse wheel of deck sections.
---@param rows integer
function CardGrid:scrollRows(rows) self:setScroll(self.scroll + rows * self.pitchY) end

--- Scrolls so that item `index` is inside the view, moving by whole rows.
---@param index integer
function CardGrid:ensureVisible(index)
    local row = math.floor((index - 1) / self.cols)
    local top = row * self.pitchY
    local viewRows = self:visibleRows()
    if top < self.scroll then
        self:setScroll(top)
    elseif top + self.pitchY > self.scroll + viewRows * self.pitchY then
        self:setScroll(top - (viewRows - 1) * self.pitchY)
    end
end

--- How many rows fit in the view.
---@return integer
function CardGrid:visibleRows()
    return self.opts.rows or math.max(1, math.floor(self.view.h / self.pitchY))
end

--- Index of the first and the last item that are (at least partly) inside the view.
---@return integer first
---@return integer last
function CardGrid:visibleRange()
    local firstRow = math.max(0, math.floor((self.scroll - (self.origin.y - self.view.y)) / self.pitchY))
    local lastRow = math.floor((self.scroll + self.view.h - (self.origin.y - self.view.y) - 1) / self.pitchY)
    local first = firstRow * self.cols + 1
    local last = math.min(#self.items, (lastRow + 1) * self.cols)
    return first, math.max(first - 1, last)
end

----------------------------------------------------------------------------------------------
-- Geometry
----------------------------------------------------------------------------------------------

--- Rectangle (stage pixels) of item `index`, whether visible or not. Returns { x, y, w, h }.
---@param index integer
---@return Rect
function CardGrid:slotRect(index)
    local element = self.element
    local row, col = math.floor((index - 1) / self.cols), (index - 1) % self.cols
    local offset = 0
    if self.centerPartial then
        local inRow = math.min(self.cols, #self.items - row * self.cols)
        if inRow < 1 then inRow = 1 end
        if inRow < self.cols then offset = (self.cols - inRow) * self.pitchX / 2 end
    end
    return {
        x = element.x + self.origin.x + offset + col * self.pitchX,
        y = element.y + self.origin.y + row * self.pitchY - self.scroll,
        w = self.cardW, h = self.cardH,
    }
end

--- The view rectangle in stage pixels.
---@return Rect
function CardGrid:viewRect()
    local element = self.element
    return { x = element.x + self.view.x, y = element.y + self.view.y, w = self.view.w, h = self.view.h }
end

--- Item under a stage point, or nil. Only the part of a card inside the view counts.
---@param x number
---@param y number
---@return integer|nil
function CardGrid:indexAt(x, y)
    if not self.element or not gfx.inside(self:viewRect(), x, y) then return nil end
    local first, last = self:visibleRange()
    for i = last, first, -1 do
        if gfx.inside(self:slotRect(i), x, y) then return i end
    end
end

--- Where a card dropped at (x, y) would be inserted: before the nearest card when the point is on its left
--- half, after it on the right half; the empty slot after the last card counts too.
---@param x number
---@param y number
---@return integer
function CardGrid:insertIndexAt(x, y)
    local first, last = self:visibleRange()
    local best, bestRect, bestDistance
    -- Remembers the slot nearest to the mouse. index: slot number; rect: that slot's rectangle.
    local function consider(index, rect)
        local dx, dy = x - (rect.x + rect.w / 2), y - (rect.y + rect.h / 2)
        local distance = dx * dx + dy * dy
        if not bestDistance or distance < bestDistance then best, bestRect, bestDistance = index, rect, distance end
    end
    for i = first, last do consider(i, self:slotRect(i)) end
    local used = last - first + 1
    if used < self:visibleRows() * self.cols then
        local rect = self:slotRect(last + 1)
        consider(last + 1, rect)
    end
    if not best then return first end
    local index = best
    if best <= last and x > bestRect.x + bestRect.w / 2 then index = best + 1 end
    return math.max(1, math.min(#self.items + 1, index))
end

-- Stage position of the insertion bar for a card that would become number `index`: x, top y, height.
function CardGrid:markerPosition(index)
    local gap = self.pitchX - self.cardW
    local first, last = self:visibleRange()
    if last < first then
        local rect = self:slotRect(1)
        return rect.x - gap / 2, rect.y, rect.h
    end
    if index <= last then
        local rect = self:slotRect(math.max(index, first))
        return rect.x - gap / 2, rect.y, rect.h
    end
    local rect = self:slotRect(last)
    return rect.x + rect.w + gap / 2, rect.y, rect.h
end

-- Scroll bar geometry in stage pixels: track rect and thumb rect (thumb nil when nothing scrolls).
function CardGrid:scrollbar()
    local scrollbar, element = self.opts.scrollbar, self.element
    if not scrollbar then return nil, nil end
    local track = { x = element.x + scrollbar.x, y = element.y + scrollbar.y, w = scrollbar.w, h = scrollbar.h }
    local maxScroll = self:maxScroll()
    if maxScroll <= 0 then return track, nil end
    local contentH = maxScroll + self.view.h
    local thumbH = math.max(scrollbar.minThumb or 20, track.h * self.view.h / contentH)
    local thumbY = track.y + (track.h - thumbH) * (self.scroll / maxScroll)
    return track, { x = track.x, y = thumbY, w = track.w, h = thumbH }
end

----------------------------------------------------------------------------------------------
-- Marks
----------------------------------------------------------------------------------------------

--- Fades the card at `index` (the source of a drag); nil clears it.
---@param index integer|nil
function CardGrid:setFaded(index) self.faded = index end

--- Shows the insertion bar before card `index`; nil hides it.
---@param index integer|nil
function CardGrid:setMarker(index) self.marker = index end

----------------------------------------------------------------------------------------------
-- Mouse
----------------------------------------------------------------------------------------------

-- Receives FlexLove events for the whole widget. event: { type, button, x, y }.
function CardGrid:handleEvent(event)
    if event.type ~= "press" then return end
    local x, y, button = event.x, event.y, event.button or 1
    local track, thumb = self:scrollbar()
    local scrollbar = self.opts.scrollbar
    if scrollbar and track and thumb and button == 1 and (scrollbar.draggable ~= false) then
        local grab = scrollbar.grab or 0
        if gfx.inside({ x = track.x - grab, y = track.y, w = track.w + grab * 2, h = track.h }, x, y) then
            self.thumbDrag = { offset = (y >= thumb.y and y <= thumb.y + thumb.h) and (y - thumb.y) or thumb.h / 2 }
            self:dragThumbTo(y)
            return
        end
    end
    local index = self:indexAt(x, y)
    if self.opts.onPress then
        local item = index and self.items[index] or nil
        self.opts.onPress(index, button, x, y, item)
    end
end

-- Moves the scroll position so the thumb follows stage y.
function CardGrid:dragThumbTo(y)
    local track, thumb = self:scrollbar()
    if not track or not thumb then return end
    local range = track.h - thumb.h
    if range <= 0 then return end
    local top = y - (self.thumbDrag and self.thumbDrag.offset or thumb.h / 2) - track.y
    self:setScroll(top / range * self:maxScroll())
end

-- Per-frame work: keeps a scroll-bar drag going and tracks which card the mouse is over.
-- mx, my: mouse in stage pixels; blocked: true while something else (a dialog) covers the grid.
function CardGrid:update(mx, my, blocked)
    if self.thumbDrag then
        if love.mouse.isDown(1) then self:dragThumbTo(my) else self.thumbDrag = nil end
    end
    self.hoverIndex = (not blocked and not self.thumbDrag) and self:indexAt(mx, my) or nil
end

--- True when the stage point is inside the grid's whole rectangle (not only the card area).
---@param x number
---@param y number
---@return boolean
function CardGrid:contains(x, y)
    local element = self.element
    return element ~= nil and x >= element.x and x <= element.x + element.width and y >= element.y and y <= element.y + element.height
end

----------------------------------------------------------------------------------------------
-- Painting
----------------------------------------------------------------------------------------------

-- Paints the visible cards, selection frames, the insertion bar and the scroll bar (called by FlexLove).
function CardGrid:draw()
    local options, element = self.opts, self.element
    if not element then return end
    local view = self:viewRect()
    gfx.pushClip(view.x, view.y, view.w, view.h)
    local first, last = self:visibleRange()
    for i = first, last do
        local item = self.items[i]
        local rect = self:slotRect(i)
        local enabled = item.enabled ~= false
        if self.faded == i then
            gfx.drawCardAt(item.code, rect.x + rect.w / 2, rect.y + rect.h / 2, rect.w, rect.h, { alpha = Config.DECKEDIT.DRAG.SOURCE_ALPHA })
        elseif item.faceDown or not enabled or options.drawCard then
            gfx.drawCardAt(item.code, rect.x + rect.w / 2, rect.y + rect.h / 2, rect.w, rect.h, { faceDown = item.faceDown, dim = not enabled })
        else
            gfx.drawFace(item.code, rect.x, rect.y, rect.w, rect.h)
        end
        local frame = options.frame
        if item.selected or (options.selected and options.selected(i, item)) then
            if frame then
                love.graphics.setLineWidth(frame.width)
                gfx.color(frame.color)
                love.graphics.rectangle("line", rect.x - frame.margin + frame.width / 2, rect.y - frame.margin + frame.width / 2,
                    rect.w + frame.margin * 2 - frame.width, rect.h + frame.margin * 2 - frame.width)
                love.graphics.setLineWidth(1)
            else
                gfx.highlight("SELECTED", rect.x, rect.y, rect.w, rect.h, Config.UI.OUTLINE.WIDTH)
            end
        elseif options.highlight and enabled then
            gfx.highlight(options.highlight, rect.x, rect.y, rect.w, rect.h, Config.UI.OUTLINE.WIDTH_THIN)
        end
        if item.badge then gfx.badge(item.badge, rect.x + (options.badgeOffset or 4), rect.y + (options.badgeOffset or 4), 0, 0, 0) end
        if item.caption and self.captionH > 0 then
            love.graphics.setFont(gfx.font(options.captionFont or Config.FONT.XS))
            gfx.color(Config.COLOR.TEXT_SOFT)
            love.graphics.printf(item.caption, rect.x - 6, rect.y + rect.h + 4, rect.w + 12, "center")
        end
    end
    if self.marker then
        local x, y, markerHeight = self:markerPosition(self.marker)
        gfx.color(Config.COLOR.DECKEDIT.DROP_MARKER)
        love.graphics.rectangle("fill", x - 2, y, 4, markerHeight)
    end
    gfx.popClip()

    local scrollbar = options.scrollbar
    local _, thumb = self:scrollbar()
    if scrollbar and thumb then
        gfx.color(scrollbar.color or Config.COLOR.DECKEDIT.SCROLLBAR)
        love.graphics.rectangle("fill", thumb.x, thumb.y, thumb.w, thumb.h, scrollbar.radius or 0, scrollbar.radius or 0)
    end
end

return CardGrid
