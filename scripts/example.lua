-- Example script. Run it from the project folder with:
--   love . --script scripts/example.lua
-- A script receives the scripting API (src/yglove.lua) as its argument.
local ygo = ...
local LOCATION = ygo.Constants.LOCATION

-- 1. Look cards up ---------------------------------------------------------------------------
local darkMagician = ygo.card(46986414)
print(darkMagician:displayName(), darkMagician:kindText(), "ATK " .. darkMagician:attackText())

for _, card in ipairs(ygo.search("Cubic", 5)) do
    print(("  %-10d %s"):format(card.code, card.name))
end

-- 2. Play a few steps of a duel, answering with the autopilot --------------------------------
local deck = assert(ygo.loadDeck(ygo.deckFile.list()[1]))
local match = ygo.startMatch(deck, deck)
local pilot = ygo.Autopilot.new("random", 1)

for _ = 1, 40 do
    local request = match.request
    if not request or match.finished then break end

    -- In the Main Phase, list the effects the core says can be activated right now
    if request.kind == "idle" then
        for _, entry in ipairs(request.activate) do
            print(("turn %d: player %d can activate %s (%s)"):format(match.turn, request.player + 1,
                ygo.cards.getName(entry.code) or entry.code, ygo.text.describe(entry.desc, ygo.cards.getCard) or "effect"))
        end
    end
    match:respond(pilot:respond(request))
end

-- 3. Read the field --------------------------------------------------------------------------
local snapshot = match.snapshot
for player = 0, 1 do
    local monsters = {}
    for _, card in ipairs(snapshot:cardsIn(player, "mzone")) do
        monsters[#monsters + 1] = card.info and card.info.name or "?"
    end
    print(("player %d: %d LP, monsters: %s"):format(player + 1, snapshot.players[player].lp,
        #monsters > 0 and table.concat(monsters, ", ") or "none"))
end
print("cards in player 1's GY:", #snapshot:cardsIn(0, "grave"), "(location " .. LOCATION.GRAVE .. ")")
match:destroy()
