-- The match info table: the whole duel as plain, readable values, kept up to date by Match.
--
--   local info = match:GetMatchInfo()     -- always the same table; Match refreshes it after every step
--   print(info.TurnCount, info.PlayingPlayer, info.ActivePlayer, info.Player1.LP)
--   for _, entry in ipairs(info.Player1.Hand.Cards) do print(entry.Name, entry.Location[3][1]) end
--
-- "Player1" is the player who went first. Each player has Hand, Field, Graveyard, Banishment, Main (the Deck)
-- and Extra, each { Cards = { entry, ... } } in place order (Field: monster zones, then spell & trap zones).
-- A card's entry is also kept from update to update, so a reference to one stays live while the card moves.
--
-- Entry fields:
--   Object                 the long-lived Card (src/engine/card.lua), also usable to animate the card on screen
--   OriginalCardType/Type  { "Monster", { "Dragon", "Normal" } } or { "Spell", { "Continuous" } }
--   OriginalName/Name      printed name / current name (some effects rename cards)
--   Owner                  "Player1" | "Player2"
--   Location               { controller, place, { slot } }, e.g. { "Player1", "Field", { "mmz3" } }
--                          places / slots: Hand hand#, Field mmz1-5 emz1-2 stz1-5 fz pz1-2, Graveyard gy#,
--                          Banishment ban#, Deck deck#, Extra extra# (piles count from the bottom card up)
--   OriginalEffect/Effect  the card's text (the core does not report changed texts, so both are the printed one)
--   Negated                true while the card's effects are negated
--   FaceUp                 whether the opponent can see the card
--   OriginalLevel/Level, OriginalAttribute/Attribute, OriginalATK/ATK, OriginalDEF/DEF
--                          nil when the card is not a monster (Level is the Rank of Xyz and the Link rating of
--                          Link monsters; DEF is nil for Link monsters; "?" ATK / DEF stay "?")
local bit = require("bit")
local Constants = require("src.engine.constants")
local Card = require("src.engine.card")
local text = require("src.engine.text")

local band = bit.band
local TYPE, LOCATION, POS = Constants.TYPE, Constants.LOCATION, Constants.POSITION
local ZONE = Constants.ZONE

---The whole duel as plain values (match:GetMatchInfo()); the match updates it in place.
---@class MatchInfo
---@field TurnCount integer
---@field PlayingPlayer? PlayerName Whose turn it is
---@field ActivePlayer? PlayerName Who the game is waiting on (nil when nobody has to answer)
---@field Phase? string "Main Phase 1", "Battle Phase" ...
---@field Finished boolean
---@field Winner? PlayerName|"Draw"
---@field Player1 PlayerInfo The player who went first
---@field Player2 PlayerInfo

---@class PlayerInfo
---@field Index PlayerIndex The core's number for this player
---@field LP integer
---@field Hand ZoneInfo
---@field Field ZoneInfo Monster zones, then Spell & Trap zones
---@field Graveyard ZoneInfo From the bottom card up
---@field Banishment ZoneInfo
---@field Main ZoneInfo The Deck, from the bottom card up
---@field Extra ZoneInfo

---@class ZoneInfo
---@field Cards CardEntry[]

---One card of the match info. The same table is kept while the card moves.
---@class CardEntry
---@field Object Card The long-lived Card (can also animate the card on screen)
---@field OriginalCardType [string, string[]] { "Monster", { "Dragon", "Normal" } } as printed
---@field Type [string, string[]] The current card type
---@field OriginalName string
---@field Name string The current name
---@field Owner PlayerName
---@field Location [PlayerName, "Hand"|"Field"|"Graveyard"|"Banishment"|"Deck"|"Extra", string[]] { controller, place, { slot } }
---@field OriginalEffect string
---@field Effect string The printed text (the core does not report changed texts)
---@field Negated boolean True while its effects are negated
---@field FaceUp boolean Whether the opponent can see it
---@field OriginalLevel? integer Level, Rank or Link rating as printed; nil for non-monsters
---@field OriginalAttribute? string
---@field OriginalATK? integer|"?"
---@field OriginalDEF? integer|"?" nil for Link monsters
---@field Level? integer The current Level / Rank / Link rating
---@field Attribute? string
---@field ATK? integer|"?"
---@field DEF? integer|"?"

---@class MatchInfoModule
local MatchInfo = {}

-- Per info table: card -> its entry. Per entry: the original code its printed values were read from.
local entriesOf = setmetatable({}, { __mode = "k" })
local printedCodeOf = setmetatable({}, { __mode = "k" })

local UNKNOWN_STAT = -2 -- "?" ATK / DEF
local FACE_UP = bit.bor(POS.FACEUP_ATTACK, POS.FACEUP_DEFENSE)

-- The zone tables of a player and the snapshot zones they list, in order.
local GROUPS = {
    { "Hand", { "hand" } },
    { "Field", { "mzone", "szone" } },
    { "Graveyard", { "grave" } },
    { "Banishment", { "banished" } },
    { "Main", { "deck" } },
    { "Extra", { "extra" } },
}

-- Words for the extra types of a monster, in the order cards print them ("Dragon/Fusion/Effect").
local MONSTER_TAGS = {
    { TYPE.RITUAL, "Ritual" }, { TYPE.FUSION, "Fusion" }, { TYPE.SYNCHRO, "Synchro" }, { TYPE.XYZ, "Xyz" },
    { TYPE.LINK, "Link" }, { TYPE.PENDULUM, "Pendulum" }, { TYPE.FLIP, "Flip" }, { TYPE.SPIRIT, "Spirit" },
    { TYPE.TOON, "Toon" }, { TYPE.UNION, "Union" }, { TYPE.GEMINI, "Gemini" }, { TYPE.TUNER, "Tuner" },
    { TYPE.TOKEN, "Token" }, { TYPE.NORMAL, "Normal" }, { TYPE.EFFECT, "Effect" },
}

-- The one extra type word of a Spell or Trap.
local SPELL_TRAP_TAGS = {
    { TYPE.QUICKPLAY, "Quick-Play" }, { TYPE.CONTINUOUS, "Continuous" }, { TYPE.EQUIP, "Equip" },
    { TYPE.FIELD, "Field" }, { TYPE.RITUAL, "Ritual" }, { TYPE.COUNTER, "Counter" },
}

-- { "Monster", { race, tags... } } / { "Spell", { "Continuous" } } for a type mask and race mask.
local function cardType(typeMask, race)
    typeMask = typeMask or 0
    if band(typeMask, TYPE.MONSTER) ~= 0 then
        local tags = {}
        for name in text.races(race or 0):gmatch("[^/]+") do tags[#tags + 1] = name end
        for _, tag in ipairs(MONSTER_TAGS) do
            if band(typeMask, tag[1]) ~= 0 then tags[#tags + 1] = tag[2] end
        end
        return { "Monster", tags }
    end
    local kind = band(typeMask, TYPE.SPELL) ~= 0 and "Spell" or "Trap"
    for _, tag in ipairs(SPELL_TRAP_TAGS) do
        if band(typeMask, tag[1]) ~= 0 then return { kind, { tag[2] } } end
    end
    return { kind, { "Normal" } }
end

-- An ATK / DEF value as shown: the number, or "?" when the card has an unknown stat.
local function stat(value)
    if value == UNKNOWN_STAT then return "?" end
    return value
end

-- Name of a card place's slot ("hand1", "mmz3", "fz", "gy2" ...).
local function slotName(location, sequence)
    if location == LOCATION.MZONE then
        if sequence >= ZONE.EMZ_FIRST then return "emz" .. (sequence - ZONE.EMZ_FIRST + 1) end
        return "mmz" .. (sequence + 1)
    elseif location == LOCATION.SZONE then
        if sequence == ZONE.FIELD_SEQUENCE then return "fz" end
        if sequence > ZONE.FIELD_SEQUENCE then return "pz" .. (sequence - ZONE.PENDULUM_LEFT + 1) end
        return "stz" .. (sequence + 1)
    end
    local prefix = ({
        [LOCATION.HAND] = "hand", [LOCATION.GRAVE] = "gy", [LOCATION.REMOVED] = "ban",
        [LOCATION.DECK] = "deck", [LOCATION.EXTRA] = "extra",
    })[location] or "?"
    return prefix .. (sequence + 1)
end

local PLACE_NAMES = {
    [LOCATION.HAND] = "Hand", [LOCATION.MZONE] = "Field", [LOCATION.SZONE] = "Field", [LOCATION.GRAVE] = "Graveyard",
    [LOCATION.REMOVED] = "Banishment", [LOCATION.DECK] = "Deck", [LOCATION.EXTRA] = "Extra",
}

-- Whether the opponent of the card's controller can see it.
local function isFaceUp(card)
    if card.location == LOCATION.HAND then return card.isPublic == true end
    if card.location == LOCATION.GRAVE then return true end
    return band(card.position or 0, FACE_UP) ~= 0
end

-- Level / Rank / Link rating, Attribute, ATK and DEF of a monster. source: a Card with those fields;
-- levels: the level number to report. Returns four values, all nil for a non-monster.
local function monsterStats(source, level)
    if not source:isMonster() then return nil, nil, nil, nil end
    local defense = (not source:isLink()) and stat(source.defense) or nil
    return level, text.attributes(source.attribute or 0), stat(source.attack), defense
end

-- Level a live card has right now: the Rank of an Xyz monster, the Link rating of a Link monster.
local function currentLevel(card)
    if card:isXyz() then return card.rank or card:levelValue() end
    if card:isLink() then return card.link or card:levelValue() end
    return card.level or card:levelValue()
end

-- Fills (or refreshes) the entry of one card. playerName: function(player) -> "Player1"/"Player2".
local function fillEntry(entry, card, playerName)
    local original = Card.fromCode(card.originalCode or card.code)
    local current = card.info or Card.fromCode(card.code)

    entry.Object = card
    if printedCodeOf[entry] ~= original.code then -- the printed values never change, so they are set once
        printedCodeOf[entry] = original.code
        entry.OriginalCardType = cardType(original.type, original.race)
        entry.OriginalName = original:displayName()
        entry.OriginalEffect = original.desc or ""
        entry.OriginalLevel, entry.OriginalAttribute, entry.OriginalATK, entry.OriginalDEF =
            monsterStats(original, original:levelValue())
    end

    entry.Type = cardType(card.type or original.type, card.race or original.race)
    entry.Name = current:displayName()
    entry.Effect = entry.OriginalEffect
    entry.Negated = band(card.status or 0, Constants.STATUS.DISABLED) ~= 0
    entry.Owner = playerName(card.owner or card.controller)
    entry.Location = { playerName(card.controller), PLACE_NAMES[card.location] or "?", { slotName(card.location, card.sequence) } }
    entry.FaceUp = isFaceUp(card)
    entry.Level, entry.Attribute, entry.ATK, entry.DEF = monsterStats(card, currentLevel(card))
end

--- An empty info table (before the duel has started).
---@return MatchInfo
function MatchInfo.new()
    local info = { TurnCount = 0 } ---@type table<string, any>
    entriesOf[info] = setmetatable({}, { __mode = "k" })
    for _, name in ipairs({ "Player1", "Player2" }) do
        local player = { LP = 0 } ---@type table<string, any>
        for _, group in ipairs(GROUPS) do player[group[1]] = { Cards = {} } end
        info[name] = player
    end
    return info --[[@as MatchInfo]]
end

--- Brings an info table up to date with a Match (turn, players, every card).
---@param info MatchInfo
---@param match Match
---@return MatchInfo
function MatchInfo.update(info, match)
    local firstPlayer = match.firstPlayer or 0
    -- "Player1" for the player who went first, "Player2" for the other. player: 0 | 1.
    local function playerName(player)
        if player == nil then return nil end
        return player == firstPlayer and "Player1" or "Player2"
    end

    info.TurnCount = match.turn
    info.PlayingPlayer = playerName(match.turnPlayer)
    info.ActivePlayer = (not match.finished and match.request) and playerName(match.request.player) or nil
    info.Phase = match.phase and text.phaseNames[match.phase] or nil
    info.Finished = match.finished
    info.Winner = match.winner == 2 and "Draw" or playerName(match.winner)

    local snapshot = match.snapshot
    if not snapshot then return info end
    local entries = entriesOf[info]
    for player = 0, 1 do
        local out = info[playerName(player)]
        out.Index = player -- the core's number for this player (0 or 1)
        out.LP = snapshot.players[player].lp
        for _, group in ipairs(GROUPS) do
            local cards = out[group[1]].Cards
            for i = #cards, 1, -1 do cards[i] = nil end
            for _, zone in ipairs(group[2]) do
                for _, card in ipairs(snapshot:cardsIn(player, zone)) do
                    local entry = entries[card]
                    if not entry then
                        entry = {}
                        entries[card] = entry
                    end
                    fillEntry(entry, card, playerName)
                    cards[#cards + 1] = entry
                end
            end
        end
    end
    return info
end

--- The entry of a card in an info table, or nil when the card is not in the duel. card: a Card of the match.
---@param info MatchInfo
---@param card Card
---@return CardEntry|nil
function MatchInfo.entryOf(info, card)
    return entriesOf[info][card]
end

return MatchInfo
