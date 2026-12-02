-- Draws the duel field from a Field snapshot and records hit targets for mouse input.
-- Perspective: `viewer` (0/1) is shown at the bottom; their opponent at the top.
--
-- Cards in the hand and the monster / spell & trap zones are drawn as Sprites (src/ui/sprite.lua).
-- Whenever a new snapshot arrives the board matches its cards to the previous sprites, so cards
-- slide, turn over and rotate to their new place; new cards fly in and vanished ones fly out.
-- Hit targets always use the final (logical) rectangles, so clicking never depends on animation.
local bit = require("bit")
local C = require("src.engine.constants")
local gfx = require("src.ui.gfx")
local Field = require("src.engine.field")
local Sprite = require("src.ui.sprite")

local Board = {}
Board.__index = Board

local L = C.LOCATION

-- Layout, in virtual 1920x1080 pixels.
local CW, CH = 96, 138         -- field card size
local PITCH = 117              -- column pitch
local LEFT = 225               -- x of column 0
local HAND_W, HAND_H = 96, 138
local OPP_HAND_W, OPP_HAND_H = 66, 96

local ROW = {
    oppHand = 6, oppST = 111, oppM = 258, emz = 405, myM = 552, mySTrow = 699, myHand = 852,
}
Board.ROW = ROW
Board.CW, Board.CH = CW, CH

-- Animation timings (seconds).
Board.MOVE_TIME = 0.3
Board.FLIP_TIME = 0.25
Board.NUDGE_TIME = 0.12

function Board.new()
    return setmetatable({ targets = {}, sprites = {}, ghosts = {}, spriteOf = {} }, Board)
end

-- Rect of a (column, row) cell; `top` mirrors the layout for the upper player.
local function cell(col, rowY, top)
    if top then col = 7 - col end
    return { x = LEFT + col * PITCH, y = rowY, w = CW, h = CH }
end

-- Rect of a zone for a controller relative to the viewer.
function Board:zoneRect(viewer, controller, location, sequence)
    local top = controller ~= viewer
    if location == L.MZONE then
        if sequence >= 5 then
            -- extra monster zones are shared; slot 0 is the left one from player 1's seat
            local slot = controller == 0 and (sequence - 5) or (6 - sequence)
            if viewer == 1 then slot = 1 - slot end
            return cell(2 + slot * 2, ROW.emz, false)
        end
        return cell(1 + sequence, top and ROW.oppM or ROW.myM, top)
    elseif location == L.SZONE then
        if sequence == 5 then return cell(0, top and ROW.oppST or ROW.mySTrow, top) end
        if sequence > 5 then sequence = (sequence == 6) and 0 or 4 end
        return cell(1 + sequence, top and ROW.oppST or ROW.mySTrow, top)
    elseif location == L.EXTRA then
        return cell(0, top and ROW.oppM or ROW.myM, top)
    elseif location == L.GRAVE then
        return cell(6, top and ROW.oppM or ROW.myM, top)
    elseif location == L.REMOVED then
        return cell(7, top and ROW.oppM or ROW.myM, top)
    elseif location == L.DECK then
        return cell(6, top and ROW.oppST or ROW.mySTrow, top)
    end
end

local function faceDown(card) return bit.band(card.position or 0, 0x0A) ~= 0 end

-- Whether the viewer may see the card's identity.
Board.isVisible = Field.isVisible

----------------------------------------------------------------------------------------------
-- Drawing helpers
----------------------------------------------------------------------------------------------

local function drawStats(card, b)
    local info = card.info
    if not info or bit.band(card.type or 0, C.TYPE.MONSTER) == 0 then return end
    local label
    if bit.band(card.type, C.TYPE.LINK) ~= 0 then
        label = tostring(card.attack or 0)
    else
        label = ("%d/%d"):format(card.attack or 0, card.defense or 0)
    end
    local f = gfx.font(15)
    love.graphics.setFont(f)
    local w = f:getWidth(label) + 9
    local x = b.x + (b.w - w) / 2
    local y = b.y + b.h - 21
    love.graphics.setColor(0, 0, 0, 0.75)
    love.graphics.rectangle("fill", x, y, w, 20, 4, 4)
    love.graphics.setColor(1, 1, 1)
    love.graphics.print(label, x + 4, y + 2)
end

local function drawBadges(card, b)
    local x = b.x + 3
    if card.overlay and #card.overlay > 0 then
        gfx.badge("x" .. #card.overlay, x, b.y + 3, 0.1, 0.1, 0.3)
        x = x + 39
    end
    local counters = 0
    for _, c in ipairs(card.counters or {}) do counters = counters + c.count end
    if counters > 0 then gfx.badge("C" .. counters, x, b.y + 3, 0.4, 0.1, 0.1) end
end

-- Text, badges and highlight drawn on top of a card's sprite (they follow it while it moves).
local function drawOverlay(entry, sprite)
    local card, b = entry.card, sprite:bounds()
    if sprite.alpha < 0.95 then return end
    local settled = sprite.flip == 0
    if settled and entry.visible and entry.down then
        love.graphics.setFont(gfx.font(15))
        love.graphics.setColor(1, 1, 1, 0.9)
        love.graphics.print("SET", b.x + 5, b.y + b.h - 20)
    elseif settled and entry.visible and not entry.rotated and not entry.hand and math.abs(sprite.rot) < 0.05 then
        drawStats(card, b)
    end
    if not entry.hand then drawBadges(card, b) end

    local state = entry.state
    if state == "selectable" then
        gfx.outline(b.x, b.y, b.w, b.h, 1, 0.85, 0.2)
    elseif state == "selected" then
        gfx.outline(b.x, b.y, b.w, b.h, 0.2, 1, 0.4, 6)
    elseif state == "target" then
        gfx.outline(b.x, b.y, b.w, b.h, 1, 0.3, 0.3)
    end
end

local function drawZoneFrame(rect, state, label)
    love.graphics.setColor(0.16, 0.19, 0.27, 0.9)
    love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 6, 6)
    love.graphics.setColor(0.30, 0.35, 0.48)
    love.graphics.rectangle("line", rect.x, rect.y, rect.w, rect.h, 6, 6)
    if label then
        love.graphics.setFont(gfx.font(15))
        love.graphics.setColor(0.45, 0.5, 0.62)
        love.graphics.printf(label, rect.x, rect.y + rect.h / 2 - 9, rect.w, "center")
    end
    if state == "selectable" then
        gfx.outline(rect.x, rect.y, rect.w, rect.h, 1, 0.85, 0.2)
        love.graphics.setColor(1, 0.85, 0.2, 0.18)
        love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 6, 6)
    elseif state == "selected" then
        gfx.outline(rect.x, rect.y, rect.w, rect.h, 0.2, 1, 0.4, 6)
        love.graphics.setColor(0.2, 1, 0.4, 0.25)
        love.graphics.rectangle("fill", rect.x, rect.y, rect.w, rect.h, 6, 6)
    end
end

function Board:addTarget(rect, data)
    data.rect = rect
    self.targets[#self.targets + 1] = data
end

local PILE_NAME = {
    [L.GRAVE] = "grave", [L.REMOVED] = "banished", [L.DECK] = "deck", [L.EXTRA] = "extra",
}
local PILE_LABEL = {
    [L.GRAVE] = "GY", [L.REMOVED] = "Banish", [L.DECK] = "Deck", [L.EXTRA] = "Extra",
}

function Board:drawPile(snapshot, viewer, controller, location, topUp, state)
    local name = PILE_NAME[location]
    local rect = self:zoneRect(viewer, controller, location, 0)
    local cards = snapshot.players[controller][name]
    drawZoneFrame(rect, nil, PILE_LABEL[location])
    if #cards > 0 then
        local top = cards[#cards]
        local visible = topUp and Board.isVisible(top, viewer)
        gfx.drawCardAt(visible and top.code or 0, rect.x + rect.w / 2, rect.y + rect.h / 2, rect.w, rect.h,
            { faceDown = not visible, sleeve = gfx.sleeveFor(controller) })
        gfx.badge(tostring(#cards), rect.x + 3, rect.y + 3, 0, 0, 0)
    end
    if state == "selectable" then gfx.outline(rect.x, rect.y, rect.w, rect.h, 1, 0.85, 0.2) end
    self:addTarget(rect, { pile = { controller = controller, location = location, name = name } })
end

----------------------------------------------------------------------------------------------
-- Layout: where every sprite-backed card (hand, monster and spell/trap zones) belongs
----------------------------------------------------------------------------------------------

-- Returns a list of entries { card, visible, down, code, hand, rotated, state, goal = {x, y, w, h,
-- rot, lift}, hit } in draw order (field first, then the hands).
function Board:layout(snapshot, viewer, cardState)
    local entries = {}

    local function add(card, rect, extra)
        local visible = Board.isVisible(card, viewer)
        local rotated = card.location == L.MZONE and bit.band(card.position or 0, 0x0C) ~= 0
        local entry = {
            card = card, visible = visible, down = faceDown(card), code = visible and card.code or 0,
            rotated = rotated, state = cardState(card), hand = extra and extra.hand or false,
        }
        local cx, cy = rect.x + rect.w / 2, rect.y + rect.h / 2
        entry.goal = {
            x = cx, y = cy, w = rect.w, h = rect.h, rot = rotated and -math.pi / 2 or 0,
            lift = entry.state == "selectable" and 8 or 3,
        }
        entry.hit = rotated and { x = cx - rect.h / 2, y = cy - rect.w / 2, w = rect.h, h = rect.w } or rect
        entries[#entries + 1] = entry
    end

    for controller = 0, 1 do
        local player = snapshot.players[controller]
        for seq = 0, 7 do
            for _, loc in ipairs({ L.MZONE, L.SZONE }) do
                local card = (loc == L.MZONE and player.mzone or player.szone)[seq]
                if card then add(card, self:zoneRect(viewer, controller, loc, seq)) end
            end
        end
    end

    local avail = 960
    local hand = snapshot.players[viewer].hand
    local n = #hand
    local pitch = n > 1 and math.min(HAND_W + 12, (avail - HAND_W) / (n - 1)) or 0
    local x0 = LEFT + (8 * PITCH - 21 - (HAND_W + pitch * (n - 1))) / 2
    for i, card in ipairs(hand) do
        local lift = cardState(card) == "selectable" and -12 or 0
        add(card, { x = x0 + (i - 1) * pitch, y = ROW.myHand + lift, w = HAND_W, h = HAND_H }, { hand = true })
    end

    local other = snapshot.players[1 - viewer].hand
    local m = #other
    local opitch = m > 1 and math.min(OPP_HAND_W + 9, (avail - OPP_HAND_W) / (m - 1)) or 0
    local ox0 = LEFT + (8 * PITCH - 21 - (OPP_HAND_W + opitch * (m - 1))) / 2
    for i, card in ipairs(other) do
        add(card, { x = ox0 + (i - 1) * opitch, y = ROW.oppHand, w = OPP_HAND_W, h = OPP_HAND_H }, { hand = true })
    end
    return entries
end

----------------------------------------------------------------------------------------------
-- Sprites: matching cards between snapshots and starting their animations
----------------------------------------------------------------------------------------------

local function slotKey(c, l, s) return c * 10000000 + l * 10000 + s end

local function countCode(list, code)
    local n = 0
    for _, card in ipairs(list) do
        if card.code == code then n = n + 1 end
    end
    return n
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
    local far = math.abs(sprite.x - goal.x) + math.abs(sprite.y - goal.y) > 30
    local time = far and Board.MOVE_TIME or Board.NUDGE_TIME
    sprite:animate({ x = goal.x, y = goal.y, w = goal.w, h = goal.h, rot = goal.rot, lift = goal.lift }, time)
end

local function newSprite(entry, x, y, props)
    local goal = entry.goal
    local sprite = Sprite.new({
        code = entry.code, x = x or goal.x, y = y or goal.y, w = goal.w, h = goal.h, rot = goal.rot,
        lift = goal.lift, faceDown = not entry.visible, cardCode = entry.code,
        sleeve = gfx.sleeveFor(entry.card.controller),
    })
    for k, v in pairs(props or {}) do sprite[k] = v end
    sprite.dim = entry.visible and entry.down
    return sprite
end

-- Scoring for matching a card to an old sprite: lower is better, nil = not allowed.
local function distance(sprite, card)
    local s = sprite.slot
    if s.controller ~= card.controller then return nil end
    return (s.location == card.location and 0 or 1000) + math.abs(s.sequence - card.sequence)
end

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
        local s = sprite.slot
        bySlot[slotKey(s.controller, s.location, s.sequence)] = sprite
    end

    local function claim(entry, sprite)
        claimed[sprite] = true
        byCard[entry.card] = sprite
        entry.sprite = sprite
        sprite.slot = { controller = entry.card.controller, location = entry.card.location, sequence = entry.card.sequence }
        syncFace(sprite, entry)
    end

    -- 1: same slot, same card
    for _, entry in ipairs(entries) do
        local c = entry.card
        local sprite = bySlot[slotKey(c.controller, c.location, c.sequence)]
        if sprite and not claimed[sprite] and sprite.cardCode == entry.code then claim(entry, sprite) end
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
            local c = entry.card
            local sprite = bySlot[slotKey(c.controller, c.location, c.sequence)]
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

    self.sprites, self.spriteOf = sprites, byCard
    self.snapshot, self.viewer = snapshot, viewer
end

-- Creates the sprite for a card that just entered the hand or field.
function Board:spawn(entry, oldSnapshot, snapshot, viewer)
    local card, goal = entry.card, entry.goal
    local originController, originLocation
    if card.location == L.HAND then
        originController, originLocation = card.controller, L.DECK
    else
        originController, originLocation = changedPile(oldSnapshot, snapshot, entry.code, -1)
    end

    local sprite
    if originLocation then
        local rect = self:zoneRect(viewer, originController, originLocation, 0)
        local hiddenOrigin = originLocation == L.DECK or originLocation == L.EXTRA
        sprite = newSprite(entry, rect.x + rect.w / 2, rect.y + rect.h / 2, {
            w = rect.w, h = rect.h, rot = 0, faceDown = hiddenOrigin or not entry.visible,
            code = entry.code, sleeve = gfx.sleeveFor(originController),
        })
        sprite:animate({ x = goal.x, y = goal.y, w = goal.w, h = goal.h, rot = goal.rot, lift = goal.lift },
            Board.MOVE_TIME)
    else
        sprite = newSprite(entry, nil, nil, { scale = 0.7, alpha = 0 })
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
    local function remove()
        for i, g in ipairs(self.ghosts) do
            if g == sprite then table.remove(self.ghosts, i) return end
        end
    end
    sprite:stop()
    self.ghosts[#self.ghosts + 1] = sprite
    if location then
        local rect = self:zoneRect(viewer, controller, location, 0)
        sprite:animate({ x = rect.x + rect.w / 2, y = rect.y + rect.h / 2, w = rect.w, h = rect.h, rot = 0 },
            Board.MOVE_TIME)
        sprite:animate({ alpha = 0 }, 0.08, { delay = Board.MOVE_TIME - 0.08, onDone = remove })
    else
        sprite:animate({ alpha = 0, scale = 0.8 }, Board.MOVE_TIME, { onDone = remove })
    end
end

----------------------------------------------------------------------------------------------
-- Draw
----------------------------------------------------------------------------------------------

-- ctx: cardState(card) -> "selectable"|"selected"|"target"|nil, zoneState(controller, location, sequence),
--      pileState(controller, location) -> "selectable"|nil (a pile holding a card the player can act with)
function Board:draw(snapshot, viewer, ctx)
    self.targets = {}
    ctx = ctx or {}
    local cardState = ctx.cardState or function() end
    local zoneState = ctx.zoneState or function() end
    local pileState = ctx.pileState or function() end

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
        for seq = 0, 4 do
            for _, loc in ipairs({ L.MZONE, L.SZONE }) do
                local rect = self:zoneRect(viewer, controller, loc, seq)
                drawZoneFrame(rect, zoneState(controller, loc, seq))
                self:addTarget(rect, { zone = { controller = controller, location = loc, sequence = seq } })
            end
        end
        local fieldRect = self:zoneRect(viewer, controller, L.SZONE, 5)
        drawZoneFrame(fieldRect, zoneState(controller, L.SZONE, 5), "Field")
        self:addTarget(fieldRect, { zone = { controller = controller, location = L.SZONE, sequence = 5 } })

        self:drawPile(snapshot, viewer, controller, L.GRAVE, true, pileState(controller, L.GRAVE))
        self:drawPile(snapshot, viewer, controller, L.REMOVED, true, pileState(controller, L.REMOVED))
        self:drawPile(snapshot, viewer, controller, L.DECK, false, pileState(controller, L.DECK))
        self:drawPile(snapshot, viewer, controller, L.EXTRA, false, pileState(controller, L.EXTRA))
    end

    -- extra monster zone frames drawn under their cards
    for slot = 0, 1 do
        local rect = cell(2 + slot * 2, ROW.emz, false)
        local slot0 = viewer == 1 and 1 - slot or slot -- slot as seen from player 1's seat
        local zone = {
            controller = 0, location = L.MZONE, sequence = 5 + slot0,
            alt = { controller = 1, location = L.MZONE, sequence = 6 - slot0 },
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
        local t = self.targets[i]
        if gfx.inside(t.rect, x, y) then
            if t.card then return t end
            if t.pile and not pileHit then pileHit = t end
            if t.zone and not zoneHit then zoneHit = t end
        end
    end
    return pileHit or zoneHit
end

-- Skips every running card animation (e.g. before taking a screenshot).
function Board:finishAnimations()
    for _, sprite in ipairs(self.sprites) do sprite:finish() end
    for _, ghost in ipairs(self.ghosts) do ghost:finish() end
end

return Board
