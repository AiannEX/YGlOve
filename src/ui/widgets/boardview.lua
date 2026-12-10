-- BoardView: the duel field. It owns no children; FlexLove calls its customDraw, which asks the Board
-- (src/ui/board.lua: zones, piles, animated card sprites) to paint, and clicks on it become `onPress`.
--   local view = BoardView.new({ parent = stage, board = board,
--       getContext = function() return snapshot, viewer, ctx end,
--       onPress = function(hit, x, y, button) end })
local UI = require("src.ui.ui")
local Widget = require("src.ui.widgets.widget")

---@class BoardViewOptions
---@field parent? Widget|table
---@field board Board
---@field getContext fun(): Snapshot|nil, PlayerIndex, BoardContext What to draw: snapshot, viewer, highlight callbacks
---@field onPress? fun(hit: table|nil, x: number, y: number, button: integer) hit is Board:hit's result
---@field z? number
---@field id? string

---@class BoardView: Widget
---@field board Board
---@field getContext fun(): Snapshot|nil, PlayerIndex, BoardContext
---@field onPress? fun(hit: table|nil, x: number, y: number, button: integer)
local BoardView = Widget.subclass()

--- Creates the view over the whole stage. opts: parent, board (a Board), getContext() -> snapshot, viewer, ctx
--- (what Board:draw wants), onPress(hit, x, y, button) where hit is Board:hit's result (may be nil), z, id.
---@param opts BoardViewOptions
---@return BoardView
function BoardView.new(opts)
    local self = setmetatable({}, BoardView) --[[@as BoardView]]
    self.board = opts.board
    self.getContext = opts.getContext
    self.onPress = opts.onPress
    self:createElement({
        id = opts.id, parent = opts.parent, x = 0, y = 0, width = UI.W, height = UI.H, z = opts.z or 0,
        -- FlexLove paints the board through this function every frame (see BoardView:draw).
        customDraw = function() self:draw() end,
        -- FlexLove mouse events for the board. event: { type, button, x, y }; a press is forwarded to onPress with the hit target.
        onEvent = function(_, event)
            if event.type == "press" and self.onPress then
                local button = event.button or 1
                local x, y = event.x, event.y
                -- Deferred press: reports the board hit under the mouse to onPress. x, y: stage coordinates; button: mouse button.
                UI.defer(function() if self.onPress then self.onPress(self.board:hit(x, y), x, y, button) end end)
            end
        end,
    })
    return self
end

-- Paints the board (called by FlexLove). Does nothing until the scene has a snapshot to show.
function BoardView:draw()
    local snapshot, viewer, ctx = self.getContext()
    if snapshot then self.board:draw(snapshot, viewer, ctx) end
end

return BoardView
