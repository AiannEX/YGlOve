-- A Yu-Gi-Oh! card as an object.
--
-- One class covers every place a card appears:
--   * database entries    db.getCard(code) returns a Card (shared and cached: treat it as read-only)
--   * cards in a duel     Field snapshots hold Cards with live state (controller, location, sequence,
--                         position, current attack / defense, ...) and `info`, the database Card
--   * deck contents       the deck editor keeps Cards in its Main / Extra / Side lists
-- In a local or hosted duel a Card follows its physical card for the whole duel (see src/game/cardtracker.lua),
-- and while the duel screen shows it (in a hand or on the field) it can be animated from a script:
--   card:moveTo(960, 540, 0.4)   card:setHighlight("target")   card:returnToPlace()   (see "On screen" below)
-- A Card is still a table with plain fields (code, name, type, attack, ...), so `card.code` etc. keep
-- working and Cards can be built from decoded network data with Card.wrap(). The methods only add
-- behaviour: type checks, text for the info panels, and visibility rules for hidden information.
local bit = require("bit")
local Constants = require("src.engine.constants")
local text = require("src.engine.text")

local TYPE, LOCATION, POS = Constants.TYPE, Constants.LOCATION, Constants.POSITION
local band, bor = bit.band, bit.bor

local Card = {}
Card.__index = Card

local EXTRA_DECK_TYPES = bor(TYPE.FUSION, TYPE.SYNCHRO, TYPE.XYZ, TYPE.LINK)
local FACE_DOWN = bor(POS.FACEDOWN_ATTACK, POS.FACEDOWN_DEFENSE)
local DEFENSE = bor(POS.FACEUP_DEFENSE, POS.FACEDOWN_DEFENSE)
local LEVEL_MASK = 0xFF -- the low byte of a level field is the level / rank / link rating
local UNKNOWN_STAT = -2 -- "?" ATK / DEF in the database

----------------------------------------------------------------------------------------------
-- Construction
----------------------------------------------------------------------------------------------

-- Makes a Card out of `fields` (the table itself becomes the card, nothing is copied).
function Card.new(fields)
    return setmetatable(fields or {}, Card)
end

-- Adopts a plain table (decoded from the core or from the network) as a Card. Cards stay as they are.
function Card.wrap(fields)
    if getmetatable(fields) == Card then return fields end
    return setmetatable(fields, Card)
end

-- A card in a duel: `data` is what the core reported (controller, location, position, ...) and `info`
-- the database Card with the printed values.
function Card.live(data, info)
    data.info = info
    return Card.wrap(data)
end

local placeholders = {}

-- The database Card for a code; for a code the databases do not know, a placeholder Card (missing = true)
-- so callers never have to deal with nil.
function Card.fromCode(code)
    local card = require("src.engine.db").getCard(code)
    if card then return card end
    local stub = placeholders[code]
    if not stub then
        stub = Card.new({
            code = code, alias = 0, ot = 0, type = 0, level = 0, attack = 0, defense = 0, race = 0, attribute = 0,
            category = 0, name = "", desc = "", setcodes = {}, strings = {}, link_marker = 0, missing = true,
        })
        placeholders[code] = stub
    end
    return stub
end

----------------------------------------------------------------------------------------------
-- What kind of card is it
----------------------------------------------------------------------------------------------

-- True when the card type has a type flag. self: the card; flag: a type bit mask from constants.TYPE.
local function has(self, flag) return band(self.type or 0, flag) ~= 0 end

-- True for monster cards.
function Card:isMonster() return has(self, TYPE.MONSTER) end
-- True for spell cards.
function Card:isSpell() return has(self, TYPE.SPELL) end
-- True for trap cards.
function Card:isTrap() return has(self, TYPE.TRAP) end
-- True for Fusion monsters.
function Card:isFusion() return has(self, TYPE.FUSION) end
-- True for Synchro monsters.
function Card:isSynchro() return has(self, TYPE.SYNCHRO) end
-- True for Xyz monsters.
function Card:isXyz() return has(self, TYPE.XYZ) end
-- True for Link monsters.
function Card:isLink() return has(self, TYPE.LINK) end
-- True for Pendulum monsters.
function Card:isPendulum() return has(self, TYPE.PENDULUM) end
-- True for Token cards.
function Card:isToken() return has(self, TYPE.TOKEN) end

-- Fusion, Synchro, Xyz and Link monsters live in the Extra Deck.
function Card:isExtraDeck() return has(self, EXTRA_DECK_TYPES) end

-- Which colour family a card frame has (a key of Config.COLOR.CARD_TYPE); used when there is no picture.
function Card.frameKindOf(cardType)
    -- True when a type bit mask has the given flag. typeFlag: the flag (cardType is taken from the enclosing function).
    local function flag(typeFlag) return band(cardType or 0, typeFlag) ~= 0 end
    if flag(TYPE.SPELL) then return "SPELL" end
    if flag(TYPE.TRAP) then return "TRAP" end
    if flag(TYPE.LINK) then return "LINK" end
    if flag(TYPE.XYZ) then return "XYZ" end
    if flag(TYPE.SYNCHRO) then return "SYNCHRO" end
    if flag(TYPE.FUSION) then return "FUSION" end
    if flag(TYPE.RITUAL) then return "RITUAL" end
    if flag(TYPE.EFFECT) then return "EFFECT" end
    return "NORMAL"
end

-- Frame kind ("SPELL", "XYZ", ...) of this card's type; see Card.frameKindOf.
function Card:frameKind() return Card.frameKindOf(self.type) end

----------------------------------------------------------------------------------------------
-- Text
----------------------------------------------------------------------------------------------

-- Name to show for the card: its name, or "#code" when the database does not know it.
function Card:displayName()
    if self.name and self.name ~= "" then return self.name end
    return "#" .. tostring(self.code)
end

-- "Effect Monster", "Continuous Spell", ...
function Card:kindText()
    return text.cardKind(self.type or 0)
end

-- "Level", "Rank" or "Link": what the level field means for this card.
function Card:levelLabel()
    if self:isLink() then return "Link" end
    if self:isXyz() then return "Rank" end
    return "Level"
end

-- Printed level / rank / link rating of the card (the raw level field without its extra bits).
function Card:levelValue()
    return band(self.level or 0, LEVEL_MASK)
end

-- Turns an ATK/DEF value into text; "?" when unknown. value: number or nil.
local function statText(value)
    if value == nil or value == UNKNOWN_STAT or value < 0 then return "?" end
    return tostring(value)
end

-- ATK as text ("?" when unknown).
function Card:attackText() return statText(self.attack) end
-- DEF as text ("?" when unknown).
function Card:defenseText() return statText(self.defense) end

-- Lines for the card info panel in a duel. `live` is the Card in play when there is one: its current
-- ATK / DEF / level replace the printed ones.
function Card:statLines(live)
    local lines = { self:kindText() }
    if not self:isMonster() then return lines end

    lines[#lines + 1] = text.attributes(self.attribute or 0) .. " / " .. text.races(self.race or 0)
    local atk = statText(live and live.attack or self.attack)
    if self:isLink() then
        lines[#lines + 1] = ("LINK-%d"):format(self:levelValue())
        lines[#lines + 1] = "ATK " .. atk
    else
        local level = self:levelValue()
        if live and live.rank and live.rank > 0 then
            level = live.rank
        elseif live and live.level then
            level = live.level
        end
        lines[#lines + 1] = ("%s %d"):format(self:levelLabel(), level)
        lines[#lines + 1] = ("ATK %s / DEF %s"):format(atk, statText(live and live.defense or self.defense))
    end
    return lines
end

-- Lines for the info block of the deck editor ("[code]", "Category/", ...).
function Card:infoBlock()
    local lines = { "[" .. tostring(self.code) .. "]", "Category/", self:kindText() .. " Card" }
    if self:isMonster() then
        lines[#lines + 1] = self:levelLabel() .. "/" .. self:levelValue()
        lines[#lines + 1] = "Type/" .. text.races(self.race or 0)
        lines[#lines + 1] = "Attribute/" .. text.attributes(self.attribute or 0)
        if self:isLink() then
            lines[#lines + 1] = "ATK/" .. self:attackText()
        else
            lines[#lines + 1] = ("ATK/%s DEF/%s"):format(self:attackText(), self:defenseText())
        end
    end
    return lines
end

-- The effect text with the database's "~" line breaks turned into newlines.
function Card:descriptionText()
    return (((self.desc or ""):gsub("~", "\n")))
end

----------------------------------------------------------------------------------------------
-- State of a card in a duel (controller, location, sequence, position)
----------------------------------------------------------------------------------------------

-- True when the card lies face down (its position has the face-down flag).
function Card:isFaceDown()
    return band(self.position or 0, FACE_DOWN) ~= 0
end

-- A monster lying in defense position (face-up or face-down).
function Card:isDefense()
    return self.location == LOCATION.MZONE and band(self.position or 0, DEFENSE) ~= 0
end

-- (These duel-state methods only read fields, so they also work as Card.isVisibleTo(plainTable, viewer).)
-- Whether `viewer` (0 or 1) may see which card this is. This is the one place the rules for hidden
-- information live: the board uses it for drawing and the host uses it to censor what it sends.
function Card:isVisibleTo(viewer)
    if self.controller == viewer then return true end
    local location = self.location
    if location == LOCATION.GRAVE then return true end
    if location == LOCATION.HAND or location == LOCATION.DECK or location == LOCATION.EXTRA then return false end
    return not Card.isFaceDown(self)
end

-- The database Card of the code this card had when the duel first saw it (before any name change).
-- Falls back to the current code for cards that are not tracked by a duel.
function Card:originalInfo()
    return Card.fromCode(self.originalCode or self.code)
end

-- A plain, serializable copy for `viewer`'s client: the same card, or for a card the viewer may not see,
-- a stand-in without its identity (code = 0, hidden = true).
function Card:censoredFor(viewer)
    if not Card.isVisibleTo(self, viewer) then
        return {
            code = 0, hidden = true, controller = self.controller, location = self.location,
            sequence = self.sequence, position = self.position, owner = self.owner,
        }
    end
    local copy = {}
    for key, value in pairs(self) do
        if key ~= "info" then copy[key] = value end
    end
    return copy
end

----------------------------------------------------------------------------------------------
-- On screen: animating a duel card from a script
----------------------------------------------------------------------------------------------
-- The duel screen's Board draws every card in a hand or on the field as a Sprite (src/ui/sprite.lua) and
-- links it to its Card here. These methods do nothing (and return nil) while the card has no sprite: before
-- the screen first draws, when no duel screen is open, or for cards in the Deck, GY, banishment or Extra Deck.
-- Positions are stage pixels (the 1920x1080 canvas); x, y is the card's centre.
-- The board keeps a card where a script moved it until the card changes place in the duel or
-- card:returnToPlace() is called; turning a card over lasts until the field next changes.

local spriteOf = setmetatable({}, { __mode = "k" })
local highlightOf = setmetatable({}, { __mode = "k" })

-- Links a card to the sprite that shows it (nil to unlink). Called by src/ui/board.lua.
function Card.attachSprite(card, sprite)
    spriteOf[card] = sprite
end

-- The Sprite that shows this card on the duel screen, or nil.
function Card:sprite()
    return spriteOf[self]
end

-- True while the duel screen shows this card with a sprite (hand or field).
function Card:isOnScreen()
    return spriteOf[self] ~= nil
end

-- Sprite methods a card passes on to its sprite: card name = sprite method name. See src/ui/sprite.lua for
-- their arguments: animate(props, duration, opts), animateSteps(steps, opts) (= sprite:sequence), moveTo(x, y, duration, opts),
-- rotateTo(radians, duration, opts), fadeTo(alpha, duration, opts), scaleTo(factor, duration, opts),
-- resizeTo(width, height, duration, opts), flipTo(faceDown, duration, opts), snap(props), stopAnimation(),
-- finishAnimation(), isAnimating(), screenBounds() -> { x, y, w, h }.
local SPRITE_METHODS = {
    animate = "animate", animateSteps = "sequence", moveTo = "moveTo", rotateTo = "rotateTo", fadeTo = "fadeTo",
    scaleTo = "scaleTo", resizeTo = "resizeTo", flipTo = "flipTo", snap = "snap", stopAnimation = "stop",
    finishAnimation = "finish", isAnimating = "isAnimating", screenBounds = "bounds",
}
for cardMethod, spriteMethod in pairs(SPRITE_METHODS) do
    -- Runs the sprite method on this card's sprite; does nothing without a sprite.
    Card[cardMethod] = function(self, ...)
        local sprite = spriteOf[self]
        if sprite then return sprite[spriteMethod](sprite, ...) end
    end
end

-- Sends the card back to its place on the board (after a script moved, turned or scaled it).
-- duration: seconds (default: the board's usual move time).
function Card:returnToPlace(duration)
    local sprite = spriteOf[self]
    local goal = sprite and sprite.goal -- where the board last placed it
    if not goal then return end
    return sprite:animate({ x = goal.x, y = goal.y, w = goal.w, h = goal.h, rot = goal.rot, lift = goal.lift, scale = 1, alpha = 1 },
        duration or require("src.config").BOARD.MOVE_TIME)
end

-- Draws a highlight frame around the card until it is cleared, whatever the current prompt highlights.
-- kind: "selectable", "selected", "target", or nil to go back to the prompt's highlight.
function Card:setHighlight(kind)
    highlightOf[self] = kind
end

-- The highlight a script set on a card, or nil. Used by src/ui/board.lua.
function Card.highlightOf(card)
    return highlightOf[card]
end

return Card
