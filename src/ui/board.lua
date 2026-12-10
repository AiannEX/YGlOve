-- Draws the duel field from a Field snapshot and records hit targets for mouse input.
-- Perspective: `viewer` (0/1) is shown at the bottom; their opponent at the top, with every one of the
-- opponent's cards turned 180 degrees (Config.BOARD.OPPONENT_ROTATION) so it reads from their side of the table.
--
-- Cards in the hand and the monster / spell & trap zones are drawn as Sprites (src/ui/sprite.lua).
-- Whenever a new snapshot arrives the board matches its cards to the previous sprites, so cards
-- slide, turn over and rotate to their new place; new cards fly in and vanished ones fly out.
-- Hit targets always use the final (logical) rectangles, so clicking never depends on animation.
-- Each sprite is linked to its Card (Card.attachSprite), so scripts can animate a card through the Card itself;
-- a highlight a script set with card:setHighlight wins over the prompt's.
-- All layout numbers live in src/config.lua (Config.BOARD, Constants.ZONE).
local bit = require("bit")
local Constants = require("src.engine.constants")
local Config = require("src.config")
local gfx = require("src.ui.gfx")
local Field = require("src.engine.field")
local Sprite = require("src.ui.sprite")
local Card = require("src.engine.card")

---Draws the duel field and animates its cards.
---@class Board
---@field sprites Sprite[] Sprites of the cards in the hands and on the field
---@field spriteOf table<Card, Sprite>
---@field ghosts Sprite[] Sprites of cards that left, still fading out
---@field snapshot? Snapshot The snapshot drawn last
---@field viewer? PlayerIndex
local Board = {}
Board.__index = Board

local LOCATION = Constants.LOCATION
local BOARD, ZONE = Config.BOARD, Constants.ZONE

-- Layout, in virtual 1920x1080 pixels.
local CARD_W, CARD_H = BOARD.CARD_W, BOARD.CARD_H
local PITCH, LEFT = BOARD.PITCH, BOARD.LEFT
local HAND_W, HAND_H = BOARD.HAND_W, BOARD.HAND_H
local OPP_HAND_W, OPP_HAND_H = BOARD.OPP_HAND_W, BOARD.OPP_HAND_H
local FIELD_W = BOARD.COLUMNS * PITCH - (PITCH - CARD_W) -- width from the first column's left edge to the last one's right edge

local ROW = BOARD.ROW
Board.ROW = ROW
Board.CW, Board.CH = CARD_W, CARD_H

-- Animation timings (seconds).
Board.MOVE_TIME = BOARD.MOVE_TIME
Board.FLIP_TIME = BOARD.FLIP_TIME
Board.NUDGE_TIME = BOARD.NUDGE_TIME

--- Creates an empty board (no targets, sprites or ghosts yet). Returns the Board object.
---@return Board
function Board.new()
    return setmetatable({ targets = {}, sprites = {}, ghosts = {}, spriteOf = {} }, Board)
end

-- Rect of a (column, row) cell; `top` mirrors the layout for the upper player.
local function cell(col, rowY, top)
    if top then col = (BOARD.COLUMNS - 1) - col end
    return { x = LEFT + col * PITCH, y = rowY, w = CARD_W, h = CARD_H }
end

-- Rect of a zone for a controller relative to the viewer.
function Board:zoneRect(viewer, controller, location, sequence)
    local top = controller ~= viewer
    local COL = BOARD.COL
    if location == LOCATION.MZONE then
        if sequence >= ZONE.EMZ_FIRST then
            -- extra monster zones are shared; slot 0 is the left one from player 1's seat
            local slot = controller == 0 and (sequence - ZONE.EMZ_FIRST) or (ZONE.EMZ_LAST - sequence)
            if viewer == 1 then slot = 1 - slot end
            return cell(BOARD.EMZ_FIRST_COL + slot * BOARD.EMZ_COL_STEP, ROW.emz, false)
        end
        return cell(COL.FIRST_ZONE + sequence, top and ROW.oppM or ROW.myM, top)
    elseif location == LOCATION.SZONE then
        if sequence == ZONE.FIELD_SEQUENCE then return cell(COL.FIELD, top and ROW.oppST or ROW.mySTrow, top) end
        if sequence > ZONE.FIELD_SEQUENCE then
            -- the two Pendulum zones sit under the outermost Spell/Trap zones
            sequence = (sequence == ZONE.PENDULUM_LEFT) and 0 or (ZONE.MAIN_ZONES - 1)
        end
        return cell(COL.FIRST_ZONE + sequence, top and ROW.oppST or ROW.mySTrow, top)
    elseif location == LOCATION.EXTRA then
        return cell(COL.EXTRA, top and ROW.oppM or ROW.myM, top)
    elseif location == LOCATION.GRAVE then
        return cell(COL.GRAVE, top and ROW.oppM or ROW.myM, top)
    elseif location == LOCATION.REMOVED then
        return cell(COL.BANISHED, top and ROW.oppM or ROW.myM, top)
    elseif location == LOCATION.DECK then
        return cell(COL.DECK, top and ROW.oppST or ROW.mySTrow, top)
    end
end

-- Whether the viewer may see the card's identity.
Board.isVisible = Field.isVisible

-- Rotation (radians) of a card owned by `controller` when `viewer` is looking: the opponent's cards are
-- turned around. `defense` adds the quarter turn of a monster in defense position.
function Board.rotationFor(viewer, controller, defense)
    local rot = defense and BOARD.DEFENSE_ROTATION or 0
    if controller ~= viewer then rot = rot + BOARD.OPPONENT_ROTATION end
    return rot
end

-- True when the card is lying flat enough (0 or 180 degrees) for text to be drawn on it.
local function isFlat(rot)
    local turn = math.abs(rot) % math.pi
    return turn < BOARD.FLAT_EPSILON or math.pi - turn < BOARD.FLAT_EPSILON
end

----------------------------------------------------------------------------------------------
-- Drawing helpers
----------------------------------------------------------------------------------------------

-- Draws ATK/DEF (and level/rank text) under a monster card. card: board card; bounds: its drawn rectangle { x, y, width, h }.
local function drawStats(card, bounds)
    if not card.info or not card:isMonster() then return end
    local statsStyle = BOARD.STATS
    local label
    if card:isLink() then
        label = card:attackText()
    else
        label = card:attackText() .. "/" .. card:defenseText()
    end
    local font = gfx.font(statsStyle.FONT)
    love.graphics.setFont(font)
    local width = font:getWidth(label) + statsStyle.PAD_X
    local x = bounds.x + (bounds.w - width) / 2
    local y = bounds.y + bounds.h - statsStyle.OFFSET_Y
    love.graphics.setColor(0, 0, 0, statsStyle.ALPHA)
    love.graphics.rectangle("fill", x, y, width, statsStyle.HEIGHT, statsStyle.RADIUS, statsStyle.RADIUS)
    love.graphics.setColor(1, 1, 1)
    love.graphics.print(label, x + statsStyle.TEXT_X, y + statsStyle.TEXT_Y)
end

-- Draws the small badges of a card (overlay material count, counters, ...). card: board card; bounds: its drawn rectangle.
local function drawBadges(card, bounds)
    local badgeStyle = BOARD.BADGE
    local x = bounds.x + badgeStyle.X
    if card.overlay and #card.overlay > 0 then
        gfx.badge("x" .. #card.overlay, x, bounds.y + badgeStyle.Y, badgeStyle.OVERLAY[1], badgeStyle.OVERLAY[2], badgeStyle.OVERLAY[3])
        x = x + badgeStyle.STEP
    end
    local counters = 0
    for _, counter in ipairs(card.counters or {}) do counters = counters + counter.count end
    if counters > 0 then gfx.badge("C" .. counters, x, bounds.y + badgeStyle.Y, badgeStyle.COUNTER[1], badgeStyle.COUNTER[2], badgeStyle.COUNTER[3]) end
end

-- Text, badges and highlight drawn on top of a card's sprite (they follow it while it moves).
local function drawOverlay(entry, sprite)
    local card, bounds = entry.card, sprite:bounds()
    if sprite.alpha < BOARD.SETTLED_ALPHA then return end
    local settled = sprite.flip == 0
    if settled and entry.visible and entry.down then
        love.graphics.setFont(gfx.font(BOARD.SET_LABEL.FONT))
        love.graphics.setColor(1, 1, 1, BOARD.SET_LABEL.ALPHA)
        love.graphics.print("SET", bounds.x + BOARD.SET_LABEL.X, bounds.y + bounds.h - BOARD.SET_LABEL.OFFSET_Y)
    elseif settled and entry.visible and not entry.rotated and not entry.hand and isFlat(sprite.rot) then
        drawStats(card, bounds)
    end
    if not entry.hand then drawBadges(card, bounds) end

    local state = entry.state
    if state == "selectable" then
        gfx.highlight("SELECTABLE", bounds.x, bounds.y, bounds.w, bounds.h)
    elseif state == "selected" then
        gfx.highlight("SELECTED", bounds.x, bounds.y, bounds.w, bounds.h, Config.UI.OUTLINE.WIDTH_SELECTED)
    elseif state == "target" then
        gfx.highlight("TARGET", bounds.x, bounds.y, bounds.w, bounds.h)
    end
end

-- Draws an empty zone frame. rect: { x, y, width, h }; state: highlight kind ("selectable", ...) or nil; label: text inside the zone.
local function drawZoneFrame(rect, state, label)
    local frameStyle = BOARD.ZONE_FRAME
    gfx.color(Config.COLOR.ZONE_FILL)
    love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, frameStyle.RADIUS, frameStyle.RADIUS)
    gfx.color(Config.COLOR.ZONE_BORDER)
    love.graphics.rectangle("line", rect.x, rect.y, rect.w, rect.h, frameStyle.RADIUS, frameStyle.RADIUS)
    if label then
        love.graphics.setFont(gfx.font(frameStyle.LABEL_FONT))
        gfx.color(Config.COLOR.ZONE_LABEL)
        love.graphics.printf(label, rect.x, rect.y + rect.h / 2 - frameStyle.LABEL_OFFSET, rect.w, "center")
    end
    if state == "selectable" then
        gfx.highlight("SELECTABLE", rect.x, rect.y, rect.w, rect.h)
        gfx.color(Config.COLOR.HIGHLIGHT.SELECTABLE, frameStyle.SELECTABLE_TINT)
        love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, frameStyle.RADIUS, frameStyle.RADIUS)
    elseif state == "selected" then
        gfx.highlight("SELECTED", rect.x, rect.y, rect.w, rect.h, Config.UI.OUTLINE.WIDTH_SELECTED)
        gfx.color(Config.COLOR.HIGHLIGHT.SELECTED, frameStyle.SELECTED_TINT)
        love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, frameStyle.RADIUS, frameStyle.RADIUS)
    end
end

-- Remembers a clickable area for hit testing. rect: { x, y, width, h }; data: what it stands for ({ card } / { zone } / { pile }).
function Board:addTarget(rect, data)
    data.rect = rect
    self.targets[#self.targets + 1] = data
end

local PILE_NAME = {
    [LOCATION.GRAVE] = "grave", [LOCATION.REMOVED] = "banished", [LOCATION.DECK] = "deck", [LOCATION.EXTRA] = "extra",
}
local PILE_LABEL = {
    [LOCATION.GRAVE] = "GY", [LOCATION.REMOVED] = "Banish", [LOCATION.DECK] = "Deck", [LOCATION.EXTRA] = "Extra",
}

-- Draws a pile (deck, grave, banished, extra). snapshot: duel state; viewer: player whose view it is; controller: owner (0|1); location: pile location constant; topUp: show the top card face up; state: highlight kind or nil.
function Board:drawPile(snapshot, viewer, controller, location, topUp, state)
    local name = PILE_NAME[location]
    local rect = self:zoneRect(viewer, controller, location, 0)
    local cards = snapshot.players[controller][name]
    drawZoneFrame(rect, nil, PILE_LABEL[location])
    if #cards > 0 then
        local top = cards[#cards]
        local visible = topUp and Board.isVisible(top, viewer)
        gfx.drawCardAt(visible and top.code or 0, rect.x + rect.w / 2, rect.y + rect.h / 2, rect.w, rect.h,
            { faceDown = not visible, sleeve = gfx.sleeveFor(controller), opponent = controller ~= viewer })
        gfx.badge(tostring(#cards), rect.x + BOARD.PILE_BADGE, rect.y + BOARD.PILE_BADGE, 0, 0, 0)
    end
    if state == "selectable" then gfx.highlight("SELECTABLE", rect.x, rect.y, rect.w, rect.h) end
    self:addTarget(rect, { pile = { controller = controller, location = location, name = name } })
end

----------------------------------------------------------------------------------------------
-- Layout: where every sprite-backed card (hand, monster and spell/trap zones) belongs
----------------------------------------------------------------------------------------------

-- Returns a list of entries { card, visible, down, code, hand, rotated, state, goal = {x, y, width, h,
-- rot, lift}, hit } in draw order (field first, then the hands).
function Board:layout(snapshot, viewer, cardState)
    local entries = {}

    -- Adds one card to the layout list. card: board card; rect: where it is drawn; extra: optional { hand = true }.
    local function add(card, rect, extra)
        local visible = Board.isVisible(card, viewer)
        local rotated = card:isDefense()
        local entry = {
            card = card, visible = visible, down = card:isFaceDown(), code = visible and card.code or 0,
            rotated = rotated, state = Card.highlightOf(card) or cardState(card), hand = extra and extra.hand or false,
        }
        local cx, cy = rect.x + rect.w / 2, rect.y + rect.h / 2
        entry.goal = {
            x = cx, y = cy, w = rect.w, h = rect.h, rot = Board.rotationFor(viewer, card.controller, rotated),
            lift = entry.state == "selectable" and BOARD.LIFT_SELECTABLE or BOARD.LIFT_DEFAULT,
        }
        -- a half turn does not change the footprint, a quarter turn swaps width and height
        entry.hit = rotated and { x = cx - rect.h / 2, y = cy - rect.w / 2, w = rect.h, h = rect.w } or rect
        entries[#entries + 1] = entry
    end

    for controller = 0, 1 do
        local player = snapshot.players[controller]
        for seq = 0, ZONE.SEQUENCE_MAX do
            for _, loc in ipairs({ LOCATION.MZONE, LOCATION.SZONE }) do
                local card = (loc == LOCATION.MZONE and player.mzone or player.szone)[seq]
                if card then add(card, self:zoneRect(viewer, controller, loc, seq)) end
            end
        end
    end

    local avail = BOARD.HAND_SPAN
    local hand = snapshot.players[viewer].hand
    local handCount = #hand
    local pitch = handCount > 1 and math.min(HAND_W + BOARD.HAND_GAP, (avail - HAND_W) / (handCount - 1)) or 0
    local startX = LEFT + (FIELD_W - (HAND_W + pitch * (handCount - 1))) / 2
    for i, card in ipairs(hand) do
        local lift = cardState(card) == "selectable" and -BOARD.HAND_LIFT or 0
        add(card, { x = startX + (i - 1) * pitch, y = ROW.myHand + lift, w = HAND_W, h = HAND_H }, { hand = true })
    end

    local other = snapshot.players[1 - viewer].hand
    local otherCount = #other
    local opitch = otherCount > 1 and math.min(OPP_HAND_W + BOARD.OPP_HAND_GAP, (avail - OPP_HAND_W) / (otherCount - 1)) or 0
    local ox0 = LEFT + (FIELD_W - (OPP_HAND_W + opitch * (otherCount - 1))) / 2
    for i, card in ipairs(other) do
        add(card, { x = ox0 + (i - 1) * opitch, y = ROW.oppHand, w = OPP_HAND_W, h = OPP_HAND_H }, { hand = true })
    end
    return entries
end

----------------------------------------------------------------------------------------------
-- Sprites: matching cards between snapshots and starting their animations
----------------------------------------------------------------------------------------------

-- Identifies a board slot as one number. controller, location, sequence: controller, location, sequence.
local function slotKey(controller, location, sequence) return controller * Constants.KEY.CONTROLLER + location * Constants.KEY.LOCATION + sequence end

-- Counts the cards with a given code. list: array of cards; code: card code.
local function countCode(list, code)
    local count = 0
    for _, card in ipairs(list) do
        if card.code == code then count = count + 1 end
    end
    return count
end

-- Finds the pile (controller, location) whose copies of `code` changed in the direction `sign`
-- (-1 = lost a copy, +1 = gained one) between two snapshots.
local function changedPile(old, new, code, sign)
    if not old or not new or not code or code == 0 then return nil end
    for controller = 0, 1 do
        for location, name in pairs(PILE_NAME) do
            local before = countCode(old.players[controller][name], code)
            local after = countCode(new.players[controller][name], code)
            if (after - before) * sign > 0 then return controller, location end
        end
    end
end

-- Brings a sprite's face in line with what the viewer may see.
local function syncFace(sprite, entry)
    sprite.cardCode = entry.code
    sprite.dim = entry.visible and entry.down
    if entry.visible then
        sprite.code = entry.code
        sprite:flipTo(false, Board.FLIP_TIME)
    else
        -- keep the art until the card has turned over, otherwise it would flash a blank face
        sprite:flipTo(true, Board.FLIP_TIME, { onDone = function() sprite.code = 0 end })
    end
end

-- Moves a sprite towards the goal of its entry (a no-op when it is already heading there).
local function steer(sprite, goal)
    local last = sprite.goal
    if last and last.x == goal.x and last.y == goal.y and last.w == goal.w and last.h == goal.h
        and last.rot == goal.rot and last.lift == goal.lift then
        return
    end
    sprite.goal = goal
    local far = math.abs(sprite.x - goal.x) + math.abs(sprite.y - goal.y) > BOARD.FAR_DISTANCE
    local time = far and Board.MOVE_TIME or Board.NUDGE_TIME
    sprite:animate({ x = goal.x, y = goal.y, w = goal.w, h = goal.h, rot = goal.rot, lift = goal.lift }, time)
end

-- Creates the Sprite of a laid-out card. entry: layout entry; x, y: start position (default its goal); props: extra sprite fields.
local function newSprite(entry, x, y, props)
    local goal = entry.goal
    local sprite = Sprite.new({
        code = entry.code, x = x or goal.x, y = y or goal.y, w = goal.w, h = goal.h, rot = goal.rot,
        lift = goal.lift, faceDown = not entry.visible, cardCode = entry.code,
        sleeve = gfx.sleeveFor(entry.card.controller),
    })
    for key, value in pairs(props or {}) do sprite[key] = value end
    sprite.dim = entry.visible and entry.down
    return sprite
end

-- Scoring for matching a card to an old sprite: lower is better, nil = not allowed.
local function distance(sprite, card)
    local slot = sprite.slot
    if slot.controller ~= card.controller then return nil end
    return (slot.location == card.location and 0 or BOARD.OTHER_LOCATION_PENALTY) + math.abs(slot.sequence - card.sequence)
end

-- Matches the new layout to the sprites of the previous one and starts their animations. entries: layout entries; snapshot: new duel state; viewer: player whose view it is.
function Board:reconcile(entries, snapshot, viewer)
    local old, oldSnapshot = self.sprites, self.snapshot
    local instant = oldSnapshot == nil or self.viewer ~= viewer

    if instant then
        for _, sprite in ipairs(old) do sprite:stop() end
        for _, ghost in ipairs(self.ghosts) do ghost:stop() end
        self.ghosts = {}
        old = {}
    end

    local claimed, bySlot, byCard = {}, {}, {}
    for _, sprite in ipairs(old) do
        local slot = sprite.slot --[[@as Place]] -- every sprite on the board has been placed
        bySlot[slotKey(slot.controller, slot.location, slot.sequence)] = sprite
    end

    -- Gives an entry the sprite that was matched to it. entry: layout entry; sprite: the sprite.
    local function claim(entry, sprite)
        claimed[sprite] = true
        byCard[entry.card] = sprite
        entry.sprite = sprite
        sprite.slot = { controller = entry.card.controller, location = entry.card.location, sequence = entry.card.sequence }
        syncFace(sprite, entry)
    end

    -- 0: the very same Card object (a local duel keeps one Card per physical card, see src/game/cardtracker.lua)
    local previous = self.spriteOf
    local inOld = {}
    for _, sprite in ipairs(old) do inOld[sprite] = true end
    for _, entry in ipairs(entries) do
        local sprite = previous[entry.card]
        if sprite and inOld[sprite] and not claimed[sprite] then claim(entry, sprite) end
    end

    -- 1: same slot, same card
    for _, entry in ipairs(entries) do
        local card = entry.card
        local sprite = bySlot[slotKey(card.controller, card.location, card.sequence)]
        if not entry.sprite and sprite and not claimed[sprite] and sprite.cardCode == entry.code then claim(entry, sprite) end
    end

    -- 2/3: the same card (or a hidden one) somewhere else; the closest old sprite wins
    for pass = 2, 3 do
        for _, entry in ipairs(entries) do
            if not entry.sprite and ((pass == 2 and entry.code ~= 0) or (pass == 3 and entry.code == 0)) then
                local best, bestScore
                for _, sprite in ipairs(old) do
                    if not claimed[sprite] and sprite.cardCode == entry.code then
                        local score = distance(sprite, entry.card)
                        if score and (not bestScore or score < bestScore) then best, bestScore = sprite, score end
                    end
                end
                if best then claim(entry, best) end
            end
        end
    end

    -- 4: same slot, different identity (a card turned face-up or face-down in place)
    for _, entry in ipairs(entries) do
        if not entry.sprite then
            local card = entry.card
            local sprite = bySlot[slotKey(card.controller, card.location, card.sequence)]
            if sprite and not claimed[sprite] then claim(entry, sprite) end
        end
    end

    -- new cards
    local sprites = {}
    for _, entry in ipairs(entries) do
        local sprite = entry.sprite
        if sprite then
            steer(sprite, entry.goal)
        elseif instant then
            sprite = newSprite(entry)
            sprite.slot = { controller = entry.card.controller, location = entry.card.location, sequence = entry.card.sequence }
            sprite.goal = entry.goal
            syncFace(sprite, entry)
            claimed[sprite] = true
            byCard[entry.card] = sprite
            entry.sprite = sprite
        else
            sprite = self:spawn(entry, oldSnapshot, snapshot, viewer)
            claimed[sprite] = true
            byCard[entry.card] = sprite
            entry.sprite = sprite
        end
        sprites[#sprites + 1] = sprite
    end

    -- old sprites that no longer have a card leave the field
    for _, sprite in ipairs(old) do
        if not claimed[sprite] then self:retire(sprite, oldSnapshot, snapshot, viewer) end
    end

    for card in pairs(previous) do
        if not byCard[card] then Card.attachSprite(card, nil) end
    end
    for card, sprite in pairs(byCard) do Card.attachSprite(card, sprite) end
    self.sprites, self.spriteOf = sprites, byCard
    self.snapshot, self.viewer = snapshot, viewer
end

-- Creates the sprite for a card that just entered the hand or field.
function Board:spawn(entry, oldSnapshot, snapshot, viewer)
    local card, goal = entry.card, entry.goal
    local originController, originLocation
    if card.location == LOCATION.HAND then
        originController, originLocation = card.controller, LOCATION.DECK
    else
        originController, originLocation = changedPile(oldSnapshot, snapshot, entry.code, -1)
    end

    local sprite
    if originLocation then
        -- starts out lying the way that pile's cards lie (so a card drawn by the opponent is already upside down)
        local rect = self:zoneRect(viewer, originController, originLocation, 0)
        local hiddenOrigin = originLocation == LOCATION.DECK or originLocation == LOCATION.EXTRA
        sprite = newSprite(entry, rect.x + rect.w / 2, rect.y + rect.h / 2, {
            w = rect.w, h = rect.h, rot = Board.rotationFor(viewer, originController, false),
            faceDown = hiddenOrigin or not entry.visible,
            code = entry.code, sleeve = gfx.sleeveFor(originController),
        })
        sprite:animate({ x = goal.x, y = goal.y, w = goal.w, h = goal.h, rot = goal.rot, lift = goal.lift },
            Board.MOVE_TIME)
    else
        sprite = newSprite(entry, nil, nil, { scale = BOARD.SPAWN_SCALE, alpha = 0 })
        sprite:animate({ scale = 1, alpha = 1 }, Board.MOVE_TIME)
    end
    sprite.slot = { controller = card.controller, location = card.location, sequence = card.sequence }
    sprite.goal = goal
    syncFace(sprite, entry)
    return sprite
end

-- A sprite whose card is gone: fly to the pile the card went to, or fade out.
function Board:retire(sprite, oldSnapshot, snapshot, viewer)
    local controller, location = changedPile(oldSnapshot, snapshot, sprite.cardCode, 1)
    -- Removes a finished ghost sprite from the ghost list.
    local function remove()
        for i, ghost in ipairs(self.ghosts) do
            if ghost == sprite then table.remove(self.ghosts, i) return end
        end
    end
    sprite:stop()
    self.ghosts[#self.ghosts + 1] = sprite
    if location then
        local rect = self:zoneRect(viewer, controller, location, 0)
        sprite:animate({
            x = rect.x + rect.w / 2, y = rect.y + rect.h / 2, w = rect.w, h = rect.h,
            rot = Board.rotationFor(viewer, controller, false),
        }, Board.MOVE_TIME)
        sprite:animate({ alpha = 0 }, BOARD.PILE_FADE_TIME, { delay = Board.MOVE_TIME - BOARD.PILE_FADE_TIME, onDone = remove })
    else
        sprite:animate({ alpha = 0, scale = BOARD.RETIRE_SCALE }, Board.MOVE_TIME, { onDone = remove })
    end
end

----------------------------------------------------------------------------------------------
-- Draw
----------------------------------------------------------------------------------------------

---How the current prompt wants the board highlighted (all optional).
---@class BoardContext
---@field cardState? fun(card: Card): HighlightKind|nil
---@field zoneState? fun(controller: PlayerIndex, location: integer, sequence: integer): HighlightKind|nil
---@field pileState? fun(controller: PlayerIndex, location: integer): HighlightKind|nil A pile holding a card the player can act with

--- Draws the whole field: zones, piles and the card sprites. viewer is shown at the bottom.
---@param snapshot Snapshot
---@param viewer PlayerIndex
---@param ctx? BoardContext
function Board:draw(snapshot, viewer, ctx)
    self.targets = {}
    ctx = ctx or {}
    -- No-op default card-state callback (no highlighting).
    local cardState = ctx.cardState or function(_card) end
    -- No-op default zone-state callback (no highlighting).
    local zoneState = ctx.zoneState or function(_controller, _location, _sequence) end
    -- No-op default pile-state callback (no highlighting).
    local pileState = ctx.pileState or function(_controller, _location) end

    local entries = self:layout(snapshot, viewer, cardState)
    if snapshot ~= self.snapshot or viewer ~= self.viewer then
        self:reconcile(entries, snapshot, viewer)
    else
        for _, entry in ipairs(entries) do
            entry.sprite = self.spriteOf[entry.card]
            if entry.sprite then steer(entry.sprite, entry.goal) end
        end
    end

    -- zone frames and piles
    for controller = 0, 1 do
        for seq = 0, ZONE.MAIN_ZONES - 1 do
            for _, loc in ipairs({ LOCATION.MZONE, LOCATION.SZONE }) do
                local rect = self:zoneRect(viewer, controller, loc, seq)
                drawZoneFrame(rect, zoneState(controller, loc, seq))
                self:addTarget(rect, { zone = { controller = controller, location = loc, sequence = seq } })
            end
        end
        local fieldRect = self:zoneRect(viewer, controller, LOCATION.SZONE, ZONE.FIELD_SEQUENCE)
        drawZoneFrame(fieldRect, zoneState(controller, LOCATION.SZONE, ZONE.FIELD_SEQUENCE), "Field")
        self:addTarget(fieldRect, { zone = { controller = controller, location = LOCATION.SZONE, sequence = ZONE.FIELD_SEQUENCE } })

        self:drawPile(snapshot, viewer, controller, LOCATION.GRAVE, true, pileState(controller, LOCATION.GRAVE))
        self:drawPile(snapshot, viewer, controller, LOCATION.REMOVED, true, pileState(controller, LOCATION.REMOVED))
        self:drawPile(snapshot, viewer, controller, LOCATION.DECK, false, pileState(controller, LOCATION.DECK))
        self:drawPile(snapshot, viewer, controller, LOCATION.EXTRA, false, pileState(controller, LOCATION.EXTRA))
    end

    -- extra monster zone frames drawn under their cards
    for slot = 0, 1 do
        local rect = cell(BOARD.EMZ_FIRST_COL + slot * BOARD.EMZ_COL_STEP, ROW.emz, false)
        local slot0 = viewer == 1 and 1 - slot or slot -- slot as seen from player 1's seat
        local zone = {
            controller = 0, location = LOCATION.MZONE, sequence = ZONE.EMZ_FIRST + slot0,
            alt = { controller = 1, location = LOCATION.MZONE, sequence = ZONE.EMZ_LAST - slot0 },
        }
        drawZoneFrame(rect, zoneState(zone.controller, zone.location, zone.sequence)
            or zoneState(zone.alt.controller, zone.alt.location, zone.alt.sequence), "EMZ")
        self:addTarget(rect, { zone = zone })
    end

    -- cards: settled ones first so that moving cards are drawn above everything else
    for pass = 1, 2 do
        for _, entry in ipairs(entries) do
            local sprite = entry.sprite
            if sprite and (sprite:isAnimating() and 2 or 1) == pass then
                sprite:draw()
                drawOverlay(entry, sprite)
            end
        end
    end
    for _, ghost in ipairs(self.ghosts) do ghost:draw() end

    for _, entry in ipairs(entries) do
        self:addTarget(entry.hit, { card = entry.card })
    end
end

-- Returns the topmost target under the point: { card = } | { zone = } | { pile = }, or nil.
-- Cards win over zones, which win over piles drawn beneath them.
function Board:hit(x, y)
    local zoneHit, pileHit
    for i = #self.targets, 1, -1 do
        local target = self.targets[i]
        if gfx.inside(target.rect, x, y) then
            if target.card then return target end
            if target.pile and not pileHit then pileHit = target end
            if target.zone and not zoneHit then zoneHit = target end
        end
    end
    return pileHit or zoneHit
end

--- Skips every running card animation (e.g. before taking a screenshot).
function Board:finishAnimations()
    for _, sprite in ipairs(self.sprites) do sprite:finish() end
    for _, ghost in ipairs(self.ghosts) do ghost:finish() end
end

return Board
