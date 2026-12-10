-- Example of a script that hooks into the running game. Start the game with:
--   love . --run scripts/highlight.lua
-- then play a local duel. Every face-up monster with 2000 or more ATK gets a highlight frame, and a card
-- that just arrived on the field pops once it has landed.
---@type yglove
local ygo = ...

local lastPlace = setmetatable({}, { __mode = "k" })   -- Card -> slot name at the last board update
local highlighted = setmetatable({}, { __mode = "k" }) -- Cards this script highlighted

ygo.onDuelStart(function(match)
    if not match then return end -- the client of a duel hosted elsewhere has no Match
    local info = match:GetMatchInfo()
    print(("[highlight.lua] duel started, %s goes first"):format(info.PlayingPlayer or "?"))
end)

ygo.onBoardUpdate(function(match)
    if not match then return end
    local info = match:GetMatchInfo()
    local strong = {}
    for _, playerName in ipairs({ "Player1", "Player2" }) do
        for _, entry in ipairs(info[playerName].Field.Cards) do
            local card = entry.Object
            if entry.FaceUp and type(entry.ATK) == "number" and entry.ATK >= 2000 then strong[card] = true end

            local place = entry.Location[3][1]
            if lastPlace[card] ~= place then
                -- wait for the board's own move (0.3 s) to finish, then grow and shrink back
                card:animateSteps({ { scale = 1.25, time = 0.15, delay = 0.3 }, { scale = 1, time = 0.2 } })
            end
            lastPlace[card] = place
        end
    end
    for card in pairs(highlighted) do
        if not strong[card] then card:setHighlight(nil) highlighted[card] = nil end
    end
    for card in pairs(strong) do
        card:setHighlight("target")
        highlighted[card] = true
    end
end)
