-- Developer tool: renders the duel screen at a chosen moment and saves a screenshot.
--   love . --shot idle 3        stop at the 3rd "idle" request (any request kind works)
-- The PNG is written to the LÖVE save directory as shot.png.
local ydk = require("src.engine.ydk")
local Autopilot = require("src.game.autopilot")

-- Sets up a duel and plays it (with a random autopilot) up to the nth request of the given kind.
-- switch: scene switcher from main.lua; kind: request kind to stop at ("idle", "select_card", ...) or "deckselect";
-- nth: how many requests of that kind to skip (default: stop at the first). Returns the duel scene.
return function(switch, kind, nth)
    if kind == "deckselect" then return switch("deckselect") end
    local decks = ydk.list()
    local deck = assert(ydk.load(assert(decks[1], "no decks found")))
    local scene = switch("duel", require("src.game.session").hotseat(deck, deck))
    scene:setCurtain(false)

    local pilot = Autopilot.new("random", 7)
    local seen = 0
    for _ = 1, 5000 do
        local request = scene.session.request
        if not request then break end
        if request.kind == kind then
            seen = seen + 1
            if seen >= (nth or 1) then break end
        end
        scene:respond(pilot:respond(request))
    end
    scene:setCurtain(false)
    return scene
end
