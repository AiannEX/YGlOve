-- Example script. Run it from the project folder with:
--   love . --script scripts/example.lua
-- A script receives the scripting API (src/yglove.lua) as its argument.
---@type yglove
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

-- 3. Read the duel through the match info table ----------------------------------------------
-- GetMatchInfo returns the same table every time; the match keeps it up to date as the duel goes on.
local info = match:GetMatchInfo()
print(("turn %d, %s's turn, waiting for %s"):format(info.TurnCount, info.PlayingPlayer, tostring(info.ActivePlayer)))
for _, playerName in ipairs({ "Player1", "Player2" }) do
    local player = info[playerName]
    print(("%s: %d LP, %d in hand, %d in the Deck, %d in the GY"):format(playerName, player.LP, #player.Hand.Cards,
        #player.Main.Cards, #player.Graveyard.Cards))
    for _, entry in ipairs(player.Field.Cards) do
        local kind = entry.Type[1] .. " [" .. table.concat(entry.Type[2], "/") .. "]"
        local stats = entry.ATK and (" ATK %s/DEF %s"):format(tostring(entry.ATK), tostring(entry.DEF)) or ""
        print(("  %-5s %s, %s%s%s"):format(entry.Location[3][1], entry.Name, kind, stats, entry.FaceUp and "" or " (face-down)"))
    end
end

-- A card's Object is the same Card for the whole duel: follow the first card of Player1's hand
local followed = info.Player1.Hand.Cards[1]
if followed then
    local card = followed.Object
    print(("following %s, now at %s %s"):format(followed.Name, followed.Location[2], followed.Location[3][1]))
    for _ = 1, 40 do
        if not match.request or match.finished then break end
        match:respond(pilot:respond(match.request))
    end
    local entry = assert(match:cardInfo(card)) -- the entry stays the same table too (followed == entry)
    print(("after 40 more steps it is at %s %s (location constant %d)"):format(entry.Location[2], entry.Location[3][1],
        card.location))
end
print("cards in the GY of the player with core number 0:", #match.snapshot:cardsIn(0, "grave"), "(location "
    .. LOCATION.GRAVE .. ")")
match:destroy()
