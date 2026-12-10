-- CardView: shows one card (face or back) at a fixed size. Used for the card preview / info panels.
--   local preview = CardView.new({ parent = panel, x = 20, y = 20, w = 300, h = 438 })
--   preview:setCard(code)          -- 0 / nil draws the card back (or nothing when `blank` is set)
local Widget = require("src.ui.widgets.widget")
local gfx = require("src.ui.gfx")

---@class CardView: Widget
---@field code? integer
---@field blank? boolean
---@field sleeve? string
local CardView = Widget.subclass()

--- Creates a card view. opts: parent, x, y, w, h, code (card to show), blank (draw nothing when no card),
--- sleeve (name of the card back to use), z, id.
---@param opts {parent?: Widget|table, x?: number, y?: number, w: number, h: number, code?: integer, blank?: boolean, sleeve?: string, z?: number, id?: string}
---@return CardView
function CardView.new(opts)
    local self = setmetatable({}, CardView) --[[@as CardView]]
    self.code = opts.code
    self.blank = opts.blank
    self.sleeve = opts.sleeve
    self:createElement({
        id = opts.id, parent = opts.parent, x = opts.x or 0, y = opts.y or 0, width = opts.w, height = opts.h,
        -- Custom draw hook: FlexLove calls this to paint the card preview.
        z = opts.z, customDraw = function() self:draw() end,
    })
    return self
end

--- Chooses the card to show. code: card code, or nil/0 for none.
---@param code integer|nil
function CardView:setCard(code) self.code = code end

-- Paints the card (called by FlexLove while drawing the element).
function CardView:draw()
    local element = self.element
    if not element then return end
    if self.code and self.code ~= 0 then
        gfx.drawFace(self.code, element.x, element.y, element.width, element.height)
    elseif not self.blank then
        gfx.drawBack(element.x, element.y, element.width, element.height, self.sleeve)
    end
end

return CardView
