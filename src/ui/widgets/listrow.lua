-- ListRow: one full-width row of a list (a deck name, a lobby entry ...). A Button with the "ROW" look
-- whose text is left-aligned, which can be marked as selected.
--   local row = ListRow.new({ parent = panel, x = 0, y = 0, w = 600, h = 44, label = "My deck", onClick = fn })
--   row:setSelected(true)
local UI = require("src.ui.ui")
local Config = require("src.config")
local Button = require("src.ui.widgets.button")

---@class ListRowOptions: ButtonOptions
---@field selected? boolean

---@class ListRow: Button
---@field selected boolean
local ListRow = setmetatable({}, { __index = Button })
ListRow.__index = ListRow

--- Creates a row. opts: parent, x, y, w, h, label, size (font size), selected, onClick(row), z, id.
---@param opts ListRowOptions
---@return ListRow
function ListRow.new(opts)
    local rowStyle = Config.UI.LIST_ROW
    opts.style = opts.selected and "SELECTED" or "ROW"
    opts.size = opts.size or rowStyle.FONT
    opts.align, opts.padX, opts.radius = "left", rowStyle.PAD, rowStyle.RADIUS
    local self = setmetatable(Button.new(opts), ListRow) --[[@as ListRow]]
    self.selected = opts.selected and true or false
    return self
end

--- Marks the row as the selected one (or not). selected: boolean.
---@param selected boolean
function ListRow:setSelected(selected)
    self.selected = selected and true or false
    self:setStyle(self.selected and "SELECTED" or "ROW")
end

return ListRow
