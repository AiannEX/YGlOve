-- Headless self-test: plays a duel with the autopilot and prints a summary.
-- Run with:  love . --smoke [steps] [deck.ydk]
local ygo = require("src.yglove")
local ydk = require("src.engine.ydk")
local Match = require("src.game.match")
local Autopilot = require("src.game.autopilot")
local Protocol = require("src.engine.protocol")
local db = require("src.engine.db")

-- Entry point of the headless smoke test: plays a duel with the auto pilot. steps: max loop iterations (default 300), deckPath: optional deck file.
return function(steps, deckPath)
    steps = steps or 300
    ygo.loadCardData()

    local files = ydk.list()
    deckPath = deckPath or files[1]
    assert(deckPath, "no .ydk files found in decks/")
    local deck = assert(ydk.load(deckPath))
    print(("deck %s: %d main, %d extra"):format(deckPath, #deck.main, #deck.extra))
    for _, section in ipairs({ deck.main, deck.extra }) do
        for _, code in ipairs(section) do
            if not db.getCard(code) then print("  warning: card " .. code .. " is not in any .cdb") end
        end
    end

    local match = Match.new({ decks = { deck, deck } })
    match:start()
    local pilot = Autopilot.new("random", 7)

    local kinds, retries, played, retryKinds = {}, 0, 0, {}
    local recent = {}
    for _ = 1, steps do
        local request = match.request
        if match.finished or not request then break end
        kinds[request.kind] = (kinds[request.kind] or 0) + 1
        recent[#recent + 1] = ("%s p%d min=%s max=%s fin=%s n=%s sel=%s"):format(request.kind, request.player,
            tostring(request.min), tostring(request.max), tostring(request.finishable),
            tostring(request.cards and #request.cards), tostring(request.selected and #request.selected))
        if #recent > 8 then table.remove(recent, 1) end
        if not match:respond(pilot:respond(request)) then
            retries = retries + 1
            retryKinds[request.kind] = (retryKinds[request.kind] or 0) + 1
            if retries <= 3 then
                -- Replaces each byte of the response string with two hex digits. character: single character.
                local hex = pilot:respond(request):gsub(".", function(character) return ("%02x"):format(character:byte()) end)
                print("rejected", request.kind, "forced=" .. tostring(request.forced), "n=" .. #(request.chains or {}), hex)
            end
            -- a rejected response leaves the request pending; answer it passively to keep going
            local fallback = Autopilot.new("passive", played)
            match:respond(fallback:respond(request))
        end
        played = played + 1
    end

    print(("steps=%d retries=%d turn=%d finished=%s"):format(played, retries, match.turn, tostring(match.finished)))
    if not match.request and not match.finished then
        local types = {}
        for i, message in ipairs(match.lastMessages) do types[i] = Protocol.NAMES[message.type] or message.type end
        print("STALLED after messages: " .. table.concat(types, ", "))
    end
    for kind, count in pairs(kinds) do print("  " .. kind, count, "rejected: " .. (retryKinds[kind] or 0)) end
    local snap = match.snapshot
    for playerIndex = 0, 1 do
        local playerState = snap.players[playerIndex]
        print(("P%d lp=%d deck=%d hand=%d grave=%d extra=%d"):format(
            playerIndex + 1, playerState.lp, #playerState.deck, #playerState.hand, #playerState.grave, #playerState.extra))
    end
    print("-- last requests --")
    for _, line in ipairs(recent) do print(line) end
    print("-- last log lines --")
    for i = math.max(1, #match.log - 14), #match.log do print(match.log[i]) end
    match:destroy()
end
