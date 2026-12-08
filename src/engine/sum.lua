-- Validation of SELECT_SUM selections, mirroring the checks ocgcore performs on the response.
local sum = {}

-- Splits a sum value into its two possible values (low 16 bits, high 16 bits). param: card's sum parameter.
local function options(param)
    return param % 65536, math.floor(param / 65536)
end

-- True when the cards from `index` on can add up to exactly `acc`. params: sum parameters; size: how many; index: first card to use; acc: remaining total.
local function reachesExactly(params, size, index, acc)
    if acc == 0 or index > size then return false end
    local firstValue, secondValue = options(params[index])
    if index == size then return acc == firstValue or acc == secondValue end
    return (acc > firstValue and reachesExactly(params, size, index + 1, acc - firstValue))
        or (secondValue > 0 and acc > secondValue and reachesExactly(params, size, index + 1, acc - secondValue))
end

-- request: decoded SELECT_SUM request; chosen: array of 1-based indices into request.cards.
function sum.isValid(request, chosen)
    local params = {}
    for _, card in ipairs(request.mustSelect) do params[#params + 1] = card.param end
    for _, index in ipairs(chosen) do params[#params + 1] = request.cards[index].param end

    if request.exact then
        if #chosen < request.min or #chosen > request.max then return false end
        return reachesExactly(params, #params, 1, request.acc)
    end

    local total, maximum, minimum = 0, 0, math.huge
    for _, param in ipairs(params) do
        local firstValue, secondValue = options(param)
        local small = (secondValue ~= 0 and secondValue < firstValue) and secondValue or firstValue
        total = total + small
        maximum = maximum + math.max(firstValue, secondValue)
        minimum = math.min(minimum, small)
    end
    return maximum >= request.acc and total - minimum < request.acc
end

-- Current total using each card's smallest value; handy for showing progress in a UI.
function sum.total(request, chosen)
    local total = 0
    -- Adds the smallest value of a card to the running total. param: the card's sum parameter.
    local function add(param)
        local firstValue, secondValue = options(param)
        total = total + ((secondValue ~= 0 and secondValue < firstValue) and secondValue or firstValue)
    end
    for _, card in ipairs(request.mustSelect) do add(card.param) end
    for _, index in ipairs(chosen) do add(request.cards[index].param) end
    return total
end

-- Finds any valid selection (array of 1-based indices) by depth-first search, or nil.
function sum.find(request)
    local chosen = {}
    -- Depth-first search for a valid selection. start: first card index to consider.
    local function search(start)
        if sum.isValid(request, chosen) then return true end
        if #chosen >= 8 then return false end
        for i = start, #request.cards do
            chosen[#chosen + 1] = i
            if search(i + 1) then return true end
            chosen[#chosen] = nil
        end
        return false
    end
    if search(1) then return chosen end
    return nil
end

return sum
