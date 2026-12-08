-- Turns a decoded core request into something the player can interact with:
-- highlighted cards/zones on the board, buttons, popup menus and modal dialogs.
--   local prompt = Prompt.create(env, request)   -- env = { snapshot =, respond = function(bytes), log = function(line) }
-- The duel scene calls cardState/zoneState while drawing, forwards clicks to clickCard/clickZone,
-- shows prompt.buttons in its action bar and keeps prompt.modal (if any) on top. The card action menu is a
-- PopupMenu widget owned by the prompt; call prompt:update() every frame and prompt:destroy() when replacing it.
local bit = require("bit")
local C = require("src.engine.constants")
local P = require("src.engine.protocol")
local db = require("src.engine.db")
local text = require("src.engine.text")
local sum = require("src.engine.sum")
local K = require("src.engine.luaconstants")
local Modals = require("src.ui.modals")
local PopupMenu = require("src.ui.widgets.popupmenu")
local Autopilot = require("src.game.autopilot")

local L = C.LOCATION
local CMD = K.CMD

local Prompt = {}
Prompt.__index = Prompt

-- The plain location of a card as the board stores it. The core may add flag bits to a location
-- (Pendulum / Field zone flags 0x100-0x200, and the Overlay bit 0x80 for an Xyz material): those are stripped so
-- an action always maps onto the card that carries it (a material's effect belongs to its Xyz monster).
-- location: the number the core sent. Returns the plain location.
local function plainLocation(location)
    return bit.band(location, 0x7F)
end

-- Unique number of a card slot: controller, location and sequence packed together (see K.KEY).
-- c: anything with controller, location and sequence. Returns a number.
local function keyOf(c)
    return c.controller * K.KEY.CONTROLLER + plainLocation(c.location) * K.KEY.LOCATION + c.sequence
end

-- Key of a pile (controller + location), for the piles that hold a card the player can act with.
-- controller: 0/1; location: pile location constant. Returns a number.
local function pileKey(controller, location)
    return controller * K.KEY.PILE_CONTROLLER + plainLocation(location)
end

-- Name of a card for messages. code: card code (nil/0 gives "a card").
local function nameOf(code)
    return (code and code ~= 0 and db.getName(code)) or "a card"
end

-- Text of an effect description id, or nil. desc: description id; code: the card it belongs to.
local function describe(desc, code)
    local s = text.describe(desc, db.getCard)
    if s then return s end
    return nil
end

-- Title of a selection prompt from the core's hint, or `fallback`. request: decoded request; fallback: string.
local function hintTitle(request, fallback)
    local hint = request.hint
    local s = hint and hint.data ~= 0 and text.system(hint.data)
    return s or fallback
end

-- True for cards that are drawn on the board itself (hand and the two zones); other locations are piles.
-- c: anything with a location.
local function isOnBoard(c)
    local loc = plainLocation(c.location)
    return loc == L.HAND or loc == L.MZONE or loc == L.SZONE
end

----------------------------------------------------------------------------------------------
-- Shared: action menus for idle/battle commands
----------------------------------------------------------------------------------------------

-- Builds self.actions for an idle / battle request. requestKinds(add) calls add(items, category, label) once per
-- command list; every item becomes an entry { label, response, item } under the slot of its card.
-- Actions whose card cannot be found on the board snapshot are kept in self.orphans so they are never lost.
local function actionPrompt(self, requestKinds)
    self.actions = {}
    self.orphans = {}
    self.report = {}
    -- Cards that live in a pile (GY, banish, Extra Deck, Deck) are reached through the pile's modal.
    self.pileActions = {}
    local snap = self.env.snapshot
    -- Records one idle/battle command for a card. items: the commands the core offered; category: command kind (summon, activate ...); label: button text.
    local function add(items, category, label)
        for i, item in ipairs(items) do
            local key = keyOf(item)
            local list = self.actions[key] or {}
            self.actions[key] = list
            if not isOnBoard(item) then
                self.pileActions[pileKey(item.controller, item.location)] = true
            end
            local text_ = type(label) == "function" and label(item) or label
            local entry = { label = text_, response = P.command(category, i - 1), item = item, category = category }
            list[#list + 1] = entry
            local found = snap and snap:find(item.controller, plainLocation(item.location), item.sequence)
            if not found then self.orphans[#self.orphans + 1] = entry end
            self.report[#self.report + 1] = ("cmd %d/%d  %-28s %s  ctrl=%d loc=0x%X seq=%d desc=%s  %s"):format(
                category, i - 1, nameOf(item.code), text_, item.controller, item.location, item.sequence,
                tostring(item.desc), found and "on board" or "NO CARD AT THIS SLOT")
        end
    end
    requestKinds(add)
end

-- Label of an "activate" command. item: an entry of the request's activate list.
local function activateLabel(item)
    local d = describe(item.desc, item.code)
    return d and ("Activate: " .. d) or "Activate"
end

----------------------------------------------------------------------------------------------
-- Handlers
----------------------------------------------------------------------------------------------

local handlers = {}

-- Idle command (main phase): summons, sets, activations, phase changes. self: the prompt; q: decoded request.
function handlers.idle(self, q)
    self.title = ("Player %d: choose an action"):format(q.player + 1)
    -- Builds the idle-command action list. add: function(cards, commandKind, label) that registers one action per card.
    actionPrompt(self, function(add)
        add(q.summon, CMD.IDLE.SUMMON, "Normal Summon")
        add(q.spsummon, CMD.IDLE.SPSUMMON, "Special Summon")
        add(q.reposition, CMD.IDLE.REPOSITION, "Change Position")
        add(q.mset, CMD.IDLE.MSET, "Set")
        add(q.sset, CMD.IDLE.SSET, "Set")
        add(q.activate, CMD.IDLE.ACTIVATE, activateLabel)
    end)
    local respond = self.env.respond
    self.buttons = {
        -- Phase button: go to the Battle Phase.
        { label = "Battle Phase", enabled = q.toBattle, action = function() respond(P.command(CMD.IDLE.TO_BATTLE)) end },
        -- Phase button: end the turn.
        { label = "End Turn", enabled = q.toEnd, action = function() respond(P.command(CMD.IDLE.TO_END)) end },
        -- Hand button: shuffle the hand.
        { label = "Shuffle Hand", enabled = q.canShuffle, action = function() respond(P.command(CMD.IDLE.SHUFFLE)) end },
    }
    self:addOrphanButton()
    self:logReport("idle")
end

-- Battle command: attacks, activations, phase changes. self: the prompt; q: decoded request.
function handlers.battle(self, q)
    self.title = ("Player %d: Battle Phase"):format(q.player + 1)
    local snap = self.env.snapshot
    local opponentHasMonsters = #snap:cardsIn(1 - q.player, "mzone") > 0
    -- Builds the battle-command action list. add: function(cards, commandKind, label) that registers one action per card.
    actionPrompt(self, function(add)
        -- Label function: gives the action label for an attacker. item: the attacker entry (item.direct = can attack directly).
        add(q.attack, CMD.BATTLE.ATTACK, function(item)
            return (item.direct and not opponentHasMonsters) and "Direct Attack" or "Attack"
        end)
        add(q.activate, CMD.BATTLE.ACTIVATE, activateLabel)
    end)
    local respond = self.env.respond
    self.buttons = {
        -- Phase button: go to Main Phase 2.
        { label = "Main Phase 2", enabled = q.toMain2, action = function() respond(P.command(CMD.BATTLE.TO_MAIN2)) end },
        -- Phase button: end the turn.
        { label = "End Turn", enabled = q.toEnd, action = function() respond(P.command(CMD.BATTLE.TO_END)) end },
    }
    self:addOrphanButton()
    self:logReport("battle")
end

-- Handler for a core request: asks whether to activate an effect (yes/no with the effect's text). self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.effectyn(self, q)
    local respond = self.env.respond
    local d = describe(q.desc, q.code)
    self.modal = Modals.choice({
        title = "Activate effect?",
        text = nameOf(q.code) .. (d and ("\n" .. d) or ""),
        options = { { label = "Yes", value = 1 }, { label = "No", value = 0 } },
        -- Answer chosen: sends the number v to the core.
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

-- Handler for a core request: a plain yes/no question. self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.yesno(self, q)
    local respond = self.env.respond
    self.modal = Modals.choice({
        title = "Question",
        text = describe(q.desc) or hintTitle(q, "Yes or no?"),
        options = { { label = "Yes", value = 1 }, { label = "No", value = 0 } },
        -- Answer chosen: sends the number v to the core.
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

-- Handler for a core request: choose one of several options. self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.option(self, q)
    local respond = self.env.respond
    local options = {}
    for i, desc in ipairs(q.options) do
        options[i] = { label = describe(desc) or ("Option " .. i), value = i - 1 }
    end
    self.modal = Modals.choice({
        title = hintTitle(q, "Choose an option"),
        options = options,
        -- Answer chosen: sends the number v to the core.
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

-- Handler for a core request: choose a battle / summon position. self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.position(self, q)
    local respond = self.env.respond
    local options = {}
    local POS = C.POSITION
    local names = {
        { POS.FACEUP_ATTACK, "Face-up Attack" }, { POS.FACEUP_DEFENSE, "Face-up Defense" },
        { POS.FACEDOWN_ATTACK, "Face-down Attack" }, { POS.FACEDOWN_DEFENSE, "Face-down Defense" },
    }
    for _, entry in ipairs(names) do
        if bit.band(q.positions, entry[1]) ~= 0 then
            options[#options + 1] = { label = entry[2], value = entry[1] }
        end
    end
    self.modal = Modals.choice({
        title = "Choose a position",
        text = nameOf(q.code),
        options = options,
        -- Answer chosen: sends the number v to the core.
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

-- Handler for a core request: choose a chain link to activate (or decline). self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.chain(self, q)
    local respond = self.env.respond
    local items = {}
    for i, c in ipairs(q.chains) do
        local d = describe(c.desc, c.code)
        items[i] = { code = c.code, caption = nameOf(c.code) .. (d and ("\n" .. d) or "") }
    end
    self.modal = Modals.cardList({
        title = q.forced and "Activate an effect" or "Chain an effect?",
        subtitle = q.forced and "You must activate one of these effects." or "Pick an effect to chain, or decline.",
        items = items,
        -- A chain link was picked: answers with its zero-based index. i: its position in the list (1-based).
        onItem = function(i) respond(P.integer(i - 1)) end,
        buttons = {
            -- Chain button: decline to chain anything this time.
            { label = "Don't Chain", enabled = not q.forced, action = function() respond(P.integer(K.RESPONSE.DECLINE)) end },
            {
                label = "Chain Off", enabled = not q.forced,
                -- Don't Chain (Off) button: turns chain asking off for this and later duels, then declines.
                action = function()
                    if self.env.setChainMode then self.env.setChainMode(false) end
                    respond(P.integer(K.RESPONSE.DECLINE))
                end,
            },
        },
    })
end

-- Selection of cards shared by card / tribute / sum requests -------------------------------

-- Builds the card-selection prompt shared by card / tribute / sum requests. self: the prompt; q: the request; opts: { single, title(chosen), badge(card), valid(chosen) }.
local function selection(self, q, opts)
    local respond = self.env.respond
    local snap = self.env.snapshot
    local cards = q.cards
    local chosen, byKey = {}, {}
    local onBoard = true
    for i, c in ipairs(cards) do
        byKey[keyOf(c)] = i
        if not isOnBoard(c) or not snap:find(c.controller, c.location, c.sequence) then onBoard = false end
    end

    -- Returns the indices (1-based, ascending) of the cards chosen so far.
    local function list()
        local out = {}
        for i = 1, #cards do
            if chosen[i] then out[#out + 1] = i end
        end
        return out
    end

    -- True when the current choice satisfies the request (opts.valid).
    local function valid() return opts.valid(list()) end

    -- Sends the chosen cards (zero-based indices) to the core.
    local function submit()
        local zeroBased = {}
        for i, index in ipairs(list()) do zeroBased[i] = index - 1 end
        respond(P.cards(zeroBased))
    end

    -- Chooses or un-chooses a card. i: card number (1-based); in single mode it answers at once.
    local function toggle(i)
        if opts.single then
            chosen = { [i] = true }
            if valid() then submit() end
            return
        end
        chosen[i] = not chosen[i] or nil
    end

    -- Title of the dialog; follows the current choice. Returns a string.
    self.titleFn = function() return opts.title(list()) end
    self.title = self.titleFn()
    self.buttons = {
        { label = "Confirm", enabled = valid, action = submit },
    }
    if q.cancelable then
        -- Cancel button: finish selecting without choosing a card.
        self.buttons[#self.buttons + 1] = { label = "Cancel", enabled = true, action = function() respond(P.cards(nil)) end }
    end

    if onBoard then
        -- How the board should highlight a card: "selected", "selectable" or nil. card: a board card.
        function self:cardState(card)
            local i = byKey[keyOf(card)]
            if not i then return nil end
            return chosen[i] and "selected" or "selectable"
        end
        -- A board card was clicked: toggles it. card: the board card; returns true when it belonged to this prompt.
        function self:clickCard(card)
            local i = byKey[keyOf(card)]
            if i then toggle(i) end
            return i ~= nil
        end
    else
        local items = {}
        for i, c in ipairs(cards) do
            items[i] = { code = c.code, caption = nameOf(c.code), badge = opts.badge and opts.badge(c) or nil }
        end
        self.modal = Modals.cardList({
            title = self.titleFn,
            items = items,
            -- A card of the dialog's list was clicked: toggles it and updates the selection frames. i: card number.
            onItem = function(i)
                toggle(i)
                for k, item in ipairs(items) do item.selected = chosen[k] or false end
            end,
            buttons = {
                { label = "Confirm", enabled = valid, action = submit },
                -- Cancel button: finish selecting without choosing a card.
                { label = "Cancel", enabled = q.cancelable, action = function() respond(P.cards(nil)) end },
            },
        })
        self.buttons = {}
    end
end

-- Handler for a core request: choose a number of cards. self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.card(self, q)
    local single = q.min == 1 and q.max == 1
    selection(self, q, {
        single = single,
        -- Title of the dialog. Returns a string.
        title = function()
            if q.min == q.max then return hintTitle(q, ("Select %d card%s"):format(q.min, q.min == 1 and "" or "s")) end
            return hintTitle(q, ("Select %d to %d cards"):format(q.min, q.max))
        end,
        -- True when the number of chosen cards is in range. chosen: indices of the chosen cards.
        valid = function(chosen) return #chosen >= q.min and #chosen <= q.max end,
    })
end

-- Handler for a core request: choose cards to tribute (their values must reach q.min). self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.tribute(self, q)
    selection(self, q, {
        -- Title of the dialog. Returns a string.
        title = function() return hintTitle(q, ("Select tribute(s): need %d"):format(q.min)) end,
        -- Badge text on a card: its tribute value when above 1. c: the card entry.
        badge = function(c) return c.releaseParam > 1 and ("x" .. c.releaseParam) or nil end,
        -- True when enough tribute value is chosen. chosen: indices of the chosen cards.
        valid = function(chosen)
            local total = 0
            for _, i in ipairs(chosen) do total = total + q.cards[i].releaseParam end
            return #chosen <= q.max and total >= q.min
        end,
    })
end

-- Handler for a core request: choose cards whose values add up to a total. self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.sum(self, q)
    selection(self, q, {
        -- Title of the dialog, with the running total. chosen: indices of the chosen cards.
        title = function(chosen)
            return hintTitle(q, "Select cards") .. (" (total %d / %d)"):format(sum.total(q, chosen), q.acc)
        end,
        -- Badge text on a card: its value in the sum. c: the card entry.
        badge = function(c) return tostring(c.param % K.SUM.VALUE_MODULO) end,
        -- True when the chosen cards form a valid sum. chosen: indices of the chosen cards.
        valid = function(chosen) return sum.isValid(q, chosen) end,
    })
end

-- Handler for a core request: deselect cards from a chosen list (or finish / cancel). self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.unselect(self, q)
    local respond = self.env.respond
    local items = {}
    for _, c in ipairs(q.cards) do
        items[#items + 1] = { code = c.code, caption = nameOf(c.code) }
    end
    for _, c in ipairs(q.selected) do
        items[#items + 1] = { code = c.code, caption = nameOf(c.code), selected = true }
    end
    self.modal = Modals.cardList({
        title = hintTitle(q, ("Select cards (%d to %d)"):format(q.min, q.max)),
        subtitle = #q.selected > 0 and "Click a selected card to unselect it." or nil,
        items = items,
        -- A card was clicked: sends its zero-based index to be deselected. i: card number (1-based).
        onItem = function(i) respond(P.unselect(i - 1)) end,
        buttons = {
            -- Finish button: end an unselect-style selection with the current choices.
            { label = "Finish", enabled = q.finishable, action = function() respond(P.unselect(nil)) end },
            -- Cancel button: back out of an unselect-style selection.
            { label = "Cancel", enabled = q.cancelable and not q.finishable, action = function() respond(P.unselect(nil)) end },
        },
    })
end

-- Zone selection -----------------------------------------------------------------------------

-- Whether a zone can be chosen according to the core's zone mask. q: the request; controller, location, sequence: which zone.
local function placeAvailable(q, controller, location, sequence)
    if location == L.MZONE and sequence > K.ZONE.EMZ_LAST then return false end
    if location == L.SZONE and sequence > K.ZONE.SEQUENCE_MAX then return false end
    if location ~= L.MZONE and location ~= L.SZONE then return false end
    -- the core's zone mask: one byte per controller (own first), monster zones before spell/trap zones
    local P_ = K.PLACE
    local b = (controller == q.player and 0 or P_.OPPONENT_SHIFT) + (location == L.SZONE and P_.SZONE_SHIFT or 0) + sequence
    return bit.band(q.flag, bit.lshift(1, b)) == 0
end

-- Builds the zone-choice prompt (place / disable-field requests). self: the prompt; q: the request (q.flag = mask of unavailable zones, q.count = zones to choose).
local function placePrompt(self, q)
    local respond = self.env.respond
    local chosen = {}

    -- Maps a clicked zone to the zone that is really available (the alternative slot when the first is taken). zone: { controller, location, sequence, alt }.
    local function resolve(zone)
        if placeAvailable(q, zone.controller, zone.location, zone.sequence) then return zone end
        if zone.alt and placeAvailable(q, zone.alt.controller, zone.alt.location, zone.alt.sequence) then
            return zone.alt
        end
    end

    -- Returns the position of a zone in the chosen list, or nil. z: { controller, location, sequence }.
    local function indexOf(z)
        for i, c in ipairs(chosen) do
            if c.controller == z.controller and c.location == z.location and c.sequence == z.sequence then return i end
        end
    end

    self.title = q.kind == "disfield" and ("Select %d zone(s) to disable"):format(q.count)
        or ("Select %d zone%s"):format(q.count, q.count == 1 and "" or "s")

    -- How the board should highlight a zone: "selected", "selectable" or nil. controller, location, sequence: the zone.
    function self:zoneState(controller, location, sequence)
        if indexOf({ controller = controller, location = location, sequence = sequence }) then return "selected" end
        if placeAvailable(q, controller, location, sequence) then return "selectable" end
    end

    -- A zone was clicked: toggles it and answers once enough zones are chosen. zone: the board zone; returns true when handled.
    function self:clickZone(zone)
        local z = resolve(zone)
        if not z then return false end
        local i = indexOf(z)
        if i then
            table.remove(chosen, i)
        else
            chosen[#chosen + 1] = z
        end
        if #chosen == q.count then
            local places = {}
            for k, c in ipairs(chosen) do
                places[k] = { player = c.controller, location = c.location, sequence = c.sequence }
            end
            respond(P.places(places))
        end
        return true
    end
end
handlers.place = placePrompt
handlers.disfield = placePrompt

-- Announcements ---------------------------------------------------------------------------

-- Handler for a core request: declare a monster type (race). self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.race(self, q)
    local respond = self.env.respond
    self.modal = Modals.mask({
        title = "Declare a Type", count = q.count,
        entries = Modals.maskEntries(text.raceNames, q.available),
        -- Mask confirmed: sends it to the core as a 64-bit number. mask: the chosen bits.
        onConfirm = function(mask) respond(P.u64(mask)) end,
    })
end

-- Handler for a core request: declare an attribute. self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.attribute(self, q)
    local respond = self.env.respond
    self.modal = Modals.mask({
        title = "Declare an Attribute", count = q.count,
        entries = Modals.maskEntries(text.attributeNames, q.available),
        -- Mask confirmed: sends it to the core as a 32-bit number. mask: the chosen bits.
        onConfirm = function(mask) respond(P.u32(mask)) end,
    })
end

-- Handler for a core request: choose a number from a list. self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.number(self, q)
    local respond = self.env.respond
    local options = {}
    for i, n in ipairs(q.options) do
        options[i] = { label = tostring(n), value = i - 1 }
    end
    self.modal = Modals.choice({
        title = "Declare a number", options = options,
        -- Answer chosen: sends the number v to the core.
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

-- Handler for a core request: declare a card name. self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.announce(self, q)
    local respond = self.env.respond
    self.modal = Modals.announceCard({
        opcodes = q.opcodes,
        -- Card chosen: sends its code to the core. code: card code.
        onChoose = function(code) respond(P.integer(code)) end,
    })
end

-- Handler for a core request: rock-paper-scissors. self: the prompt being built (sets self.modal or the board hooks); q: the parsed request.
function handlers.rps(self, q)
    local respond = self.env.respond
    self.modal = Modals.choice({
        title = ("Player %d: Rock-Paper-Scissors"):format(q.player + 1),
        options = {
            { label = "Rock", value = K.RPS.ROCK }, { label = "Paper", value = K.RPS.PAPER },
            { label = "Scissors", value = K.RPS.SCISSORS },
        },
        -- Answer chosen: sends the number v to the core.
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

-- Requests that need no decision from a human.
local AUTO = { counter = true, sort = true, sortchain = true }
local auto = Autopilot.new("passive", 1)

----------------------------------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------------------------------

-- Returns a prompt, or nil plus an automatic response (bytes) for requests that need no input.
function Prompt.create(env, request)
    if AUTO[request.kind] then return nil, auto:respond(request) end
    local handler = handlers[request.kind]
    if not handler then return nil, nil end
    local self = setmetatable({ env = env, request = request, buttons = {}, title = "" }, Prompt)
    handler(self, request)
    return self
end

-- Title shown above the action bar. Returns a string.
function Prompt:getTitle()
    if self.titleFn then return self.titleFn() end
    return self.title
end

-- Highlight state of a board card: "selectable" / "selected" / nil. card: a snapshot card.
function Prompt:cardState(card)
    if self.actions and self.actions[keyOf(card)] then return "selectable" end
end

-- Highlight state of a board zone (only zone-selection prompts override this).
function Prompt:zoneState() end

-- Whether any card in this pile (controller, location) has an action the player can take.
-- Returns "selectable" or nil.
function Prompt:pileState(controller, location)
    if self.pileActions and self.pileActions[pileKey(controller, location)] then return "selectable" end
end

-- The actions available for a card (list of { label, response }), or nil. card: a snapshot card.
function Prompt:actionsFor(card)
    return self.actions and self.actions[keyOf(card)]
end

-- Opens the action menu next to the mouse for a clicked card. card: snapshot card; mx, my: mouse in stage pixels.
-- Returns true when the click was consumed (the card has actions).
function Prompt:clickCard(card, mx, my)
    local options = self.actions and self.actions[keyOf(card)]
    if not options then return false end
    self:openMenu(options, mx, my)
    return true
end

-- Shows a PopupMenu of actions. options: list of { label, response }; x, y: where to put it (stage pixels).
function Prompt:openMenu(options, x, y)
    self:closeMenu()
    local items = {}
    for i, option in ipairs(options) do items[i] = { label = option.label, value = option.response } end
    self.menu = PopupMenu.new({
        x = x, y = y, options = items,
        -- Action menu choice: closes the menu and sends the response. response: protocol bytes.
        onChoose = function(response) self.menu = nil; self.env.respond(response) end,
        -- Action menu dismissed without choosing.
        onClose = function() self.menu = nil end,
    })
end

-- Closes the action menu if one is open.
function Prompt:closeMenu()
    if self.menu then self.menu:destroy() self.menu = nil end
end

-- Zone clicks are only meaningful for zone-selection prompts, which replace this.
function Prompt:clickZone() return false end

-- Per-frame refresh (the modal, when there is one, keeps its own state in sync).
function Prompt:update()
    if self.modal and self.modal.update then self.modal:update() end
end

-- Removes everything this prompt put on screen (menu and modal).
function Prompt:destroy()
    self:closeMenu()
    if self.modal then self.modal:destroy() self.modal = nil end
end

-- Adds an "Other actions" button when some commands belong to cards that are not on the board (so they could never be
-- clicked): they are listed in a dialog instead of being lost.
function Prompt:addOrphanButton()
    if not self.orphans or #self.orphans == 0 then return end
    self.buttons[#self.buttons + 1] = {
        label = ("Other actions (%d)"):format(#self.orphans), enabled = true,
        -- Opens the dialog listing commands that could not be tied to a card on the board.
        action = function() self:openOrphanDialog() end,
    }
end

-- Lists the commands that have no card on the board in a choice dialog.
function Prompt:openOrphanDialog()
    local respond = self.env.respond
    local options = {}
    for i, entry in ipairs(self.orphans) do
        options[i] = { label = nameOf(entry.item.code) .. ": " .. entry.label, value = entry.response }
    end
    options[#options + 1] = { label = "Back", value = false }
    self.modal = Modals.choice({
        title = "Other actions", options = options, width = K.MODAL.CHOICE.WIDTH + 200,
        -- Orphan command chosen: closes the dialog and sends the response if one was chosen. response: protocol bytes or nil.
        onChoose = function(response)
            if self.modal then self.modal:destroy() self.modal = nil end
            if response then respond(response) end
        end,
    })
end

-- Writes the list of commands the core offered (and where each one landed on the board) to the duel log and, when
-- K.DEV.LOG_ACTIONS is set, to the file K.DEV.ACTION_LOG in the save folder. kind: "idle" / "battle".
function Prompt:logReport(kind)
    local log = self.env.log
    if log and #self.orphans > 0 then
        log(("[%s] %d command(s) belong to cards that are not on the board; see \"Other actions\""):format(kind, #self.orphans))
    end
    if K.DEV.LOG_ACTIONS and love.filesystem and love.filesystem.append then
        local lines = { ("---- %s request for player %d ----"):format(kind, self.request.player) }
        for _, line in ipairs(self.report) do lines[#lines + 1] = line end
        love.filesystem.append(K.DEV.ACTION_LOG, table.concat(lines, "\n") .. "\n")
    end
end

-- Lines describing what the core offered for this request and how the UI mapped it (for the F3 overlay).
function Prompt:debugReport()
    local lines = { "request: " .. tostring(self.request.kind) .. "  title: " .. tostring(self:getTitle()) }
    for _, line in ipairs(self.report or {}) do lines[#lines + 1] = line end
    if #lines == 1 then lines[2] = "(no card commands in this request)" end
    return lines
end

return Prompt
