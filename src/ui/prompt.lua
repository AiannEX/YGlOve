-- Turns a decoded core request into something the player can interact with:
-- highlighted cards/zones on the board, buttons, popup menus and modal dialogs.
--   local prompt = Prompt.create(env, request)   -- env = { snapshot =, respond = function(bytes), log = function(line) }
-- The duel scene calls cardState/zoneState while drawing, forwards clicks to clickCard/clickZone,
-- shows prompt.buttons in its action bar and keeps prompt.modal (if any) on top. The card action menu is a
-- PopupMenu widget owned by the prompt; call prompt:update() every frame and prompt:destroy() when replacing it.
local bit = require("bit")
local Constants = require("src.engine.constants")
local Protocol = require("src.engine.protocol")
local db = require("src.engine.db")
local text = require("src.engine.text")
local sum = require("src.engine.sum")
local Config = require("src.config")
local Modals = require("src.ui.modals")
local PopupMenu = require("src.ui.widgets.popupmenu")
local Autopilot = require("src.game.autopilot")

local LOCATION = Constants.LOCATION
local CMD = Constants.CMD

---Turns a core request into board highlights, menus and dialogs.
---@class Prompt
---@field env {snapshot: Snapshot, respond: fun(bytes: ResponseBytes), setChainMode: fun(enabled: boolean), log: fun(line: string)}
---@field request Request
---@field title string
---@field titleFn? fun(): string
---@field buttons table[] Action bar buttons
---@field actions? table<integer, table[]> Card place key -> actions { label, response }
---@field pileActions? table<integer, boolean>
---@field menu? PopupMenu
---@field modal? Modal
---@field orphans? table[] Actions on cards the board does not show
---@field report? string[] Lines describing how the request was mapped (F3 overlay, action log)
local Prompt = {}
Prompt.__index = Prompt

-- The plain location of a card as the board stores it. The core may add flag bits to a location
-- (Pendulum / Field zone flags 0x100-0x200, and the Overlay bit 0x80 for an Xyz material): those are stripped so
-- an action always maps onto the card that carries it (a material's effect belongs to its Xyz monster).
-- location: the number the core sent. Returns the plain location.
local function plainLocation(location)
    return bit.band(location, 0x7F)
end

-- Unique number of a card slot: controller, location and sequence packed together (see Constants.KEY).
-- card: anything with controller, location and sequence. Returns a number.
local function keyOf(card)
    return card.controller * Constants.KEY.CONTROLLER + plainLocation(card.location) * Constants.KEY.LOCATION + card.sequence
end

-- Key of a pile (controller + location), for the piles that hold a card the player can act with.
-- controller: 0/1; location: pile location constant. Returns a number.
local function pileKey(controller, location)
    return controller * Constants.KEY.PILE_CONTROLLER + plainLocation(location)
end

-- Name of a card for messages. code: card code (nil/0 gives "a card").
local function nameOf(code)
    return (code and code ~= 0 and db.getName(code)) or "a card"
end

-- Text of an effect description id, or nil. desc: description id; code: the card it belongs to.
local function describe(desc, code)
    local found = text.describe(desc, db.getCard)
    if found then return found end
    return nil
end

-- Title of a selection prompt from the core's hint, or `fallback`. request: decoded request; fallback: string.
local function hintTitle(request, fallback)
    local hint = request.hint
    local found = hint and hint.data ~= 0 and text.system(hint.data)
    return found or fallback
end

-- True for cards that are drawn on the board itself (hand and the two zones); other locations are piles.
-- card: anything with a location.
local function isOnBoard(card)
    local loc = plainLocation(card.location)
    return loc == LOCATION.HAND or loc == LOCATION.MZONE or loc == LOCATION.SZONE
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
            local entry = { label = text_, response = Protocol.command(category, i - 1), item = item, category = category }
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
    local description = describe(item.desc, item.code)
    return description and ("Activate: " .. description) or "Activate"
end

----------------------------------------------------------------------------------------------
-- Handlers
----------------------------------------------------------------------------------------------

local handlers = {}

-- Idle command (main phase): summons, sets, activations, phase changes. self: the prompt; request: decoded request.
function handlers.idle(self, request)
    self.title = ("Player %d: choose an action"):format(request.player + 1)
    -- Builds the idle-command action list. add: function(cards, commandKind, label) that registers one action per card.
    actionPrompt(self, function(add)
        add(request.summon, CMD.IDLE.SUMMON, "Normal Summon")
        add(request.spsummon, CMD.IDLE.SPSUMMON, "Special Summon")
        add(request.reposition, CMD.IDLE.REPOSITION, "Change Position")
        add(request.mset, CMD.IDLE.MSET, "Set")
        add(request.sset, CMD.IDLE.SSET, "Set")
        add(request.activate, CMD.IDLE.ACTIVATE, activateLabel)
    end)
    local respond = self.env.respond
    self.buttons = {
        -- Phase button: go to the Battle Phase.
        { label = "Battle Phase", enabled = request.toBattle, action = function() respond(Protocol.command(CMD.IDLE.TO_BATTLE)) end },
        -- Phase button: end the turn.
        { label = "End Turn", enabled = request.toEnd, action = function() respond(Protocol.command(CMD.IDLE.TO_END)) end },
        -- Hand button: shuffle the hand.
        { label = "Shuffle Hand", enabled = request.canShuffle, action = function() respond(Protocol.command(CMD.IDLE.SHUFFLE)) end },
    }
    self:addOrphanButton()
    self:logReport("idle")
end

-- Battle command: attacks, activations, phase changes. self: the prompt; request: decoded request.
function handlers.battle(self, request)
    self.title = ("Player %d: Battle Phase"):format(request.player + 1)
    local snap = self.env.snapshot
    local opponentHasMonsters = #snap:cardsIn(1 - request.player, "mzone") > 0
    -- Builds the battle-command action list. add: function(cards, commandKind, label) that registers one action per card.
    actionPrompt(self, function(add)
        -- Label function: gives the action label for an attacker. item: the attacker entry (item.direct = can attack directly).
        add(request.attack, CMD.BATTLE.ATTACK, function(item)
            return (item.direct and not opponentHasMonsters) and "Direct Attack" or "Attack"
        end)
        add(request.activate, CMD.BATTLE.ACTIVATE, activateLabel)
    end)
    local respond = self.env.respond
    self.buttons = {
        -- Phase button: go to Main Phase 2.
        { label = "Main Phase 2", enabled = request.toMain2, action = function() respond(Protocol.command(CMD.BATTLE.TO_MAIN2)) end },
        -- Phase button: end the turn.
        { label = "End Turn", enabled = request.toEnd, action = function() respond(Protocol.command(CMD.BATTLE.TO_END)) end },
    }
    self:addOrphanButton()
    self:logReport("battle")
end

-- Handler for a core request: asks whether to activate an effect (yes/no with the effect's text). self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.effectyn(self, request)
    local respond = self.env.respond
    local description = describe(request.desc, request.code)
    self.modal = Modals.choice({
        title = "Activate effect?",
        text = nameOf(request.code) .. (description and ("\n" .. description) or ""),
        options = { { label = "Yes", value = 1 }, { label = "No", value = 0 } },
        -- Answer chosen: sends the number v to the core.
        onChoose = function(value) respond(Protocol.integer(value)) end,
    })
end

-- Handler for a core request: a plain yes/no question. self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.yesno(self, request)
    local respond = self.env.respond
    self.modal = Modals.choice({
        title = "Question",
        text = describe(request.desc) or hintTitle(request, "Yes or no?"),
        options = { { label = "Yes", value = 1 }, { label = "No", value = 0 } },
        -- Answer chosen: sends the number v to the core.
        onChoose = function(value) respond(Protocol.integer(value)) end,
    })
end

-- Handler for a core request: choose one of several options. self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.option(self, request)
    local respond = self.env.respond
    local options = {}
    for i, desc in ipairs(request.options) do
        options[i] = { label = describe(desc) or ("Option " .. i), value = i - 1 }
    end
    self.modal = Modals.choice({
        title = hintTitle(request, "Choose an option"),
        options = options,
        -- Answer chosen: sends the number v to the core.
        onChoose = function(value) respond(Protocol.integer(value)) end,
    })
end

-- Handler for a core request: choose a battle / summon position. self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.position(self, request)
    local respond = self.env.respond
    local options = {}
    local POS = Constants.POSITION
    local names = {
        { POS.FACEUP_ATTACK, "Face-up Attack" }, { POS.FACEUP_DEFENSE, "Face-up Defense" },
        { POS.FACEDOWN_ATTACK, "Face-down Attack" }, { POS.FACEDOWN_DEFENSE, "Face-down Defense" },
    }
    for _, entry in ipairs(names) do
        if bit.band(request.positions, entry[1]) ~= 0 then
            options[#options + 1] = { label = entry[2], value = entry[1] }
        end
    end
    self.modal = Modals.choice({
        title = "Choose a position",
        text = nameOf(request.code),
        options = options,
        -- Answer chosen: sends the number v to the core.
        onChoose = function(value) respond(Protocol.integer(value)) end,
    })
end

-- Handler for a core request: choose a chain link to activate (or decline). self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.chain(self, request)
    local respond = self.env.respond
    local items = {}
    for i, card in ipairs(request.chains) do
        local description = describe(card.desc, card.code)
        items[i] = { code = card.code, caption = nameOf(card.code) .. (description and ("\n" .. description) or "") }
    end
    self.modal = Modals.cardList({
        title = request.forced and "Activate an effect" or "Chain an effect?",
        subtitle = request.forced and "You must activate one of these effects." or "Pick an effect to chain, or decline.",
        items = items,
        -- A chain link was picked: answers with its zero-based index. i: its position in the list (1-based).
        onItem = function(i) respond(Protocol.integer(i - 1)) end,
        buttons = {
            -- Chain button: decline to chain anything this time.
            { label = "Don't Chain", enabled = not request.forced, action = function() respond(Protocol.integer(Constants.RESPONSE.DECLINE)) end },
            {
                label = "Chain Off", enabled = not request.forced,
                -- Don't Chain (Off) button: turns chain asking off for this and later duels, then declines.
                action = function()
                    if self.env.setChainMode then self.env.setChainMode(false) end
                    respond(Protocol.integer(Constants.RESPONSE.DECLINE))
                end,
            },
        },
    })
end

-- Selection of cards shared by card / tribute / sum requests -------------------------------

-- Builds the card-selection prompt shared by card / tribute / sum requests. self: the prompt; request: the request; opts: { single, title(chosen), badge(card), valid(chosen) }.
local function selection(self, request, opts)
    local respond = self.env.respond
    local snap = self.env.snapshot
    local cards = request.cards
    local chosen, byKey = {}, {}
    local onBoard = true
    for i, card in ipairs(cards) do
        byKey[keyOf(card)] = i
        if not isOnBoard(card) or not snap:find(card.controller, card.location, card.sequence) then onBoard = false end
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
        respond(Protocol.cards(zeroBased))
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
    if request.cancelable then
        -- Cancel button: finish selecting without choosing a card.
        self.buttons[#self.buttons + 1] = { label = "Cancel", enabled = true, action = function() respond(Protocol.cards(nil)) end }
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
        for i, card in ipairs(cards) do
            items[i] = { code = card.code, caption = nameOf(card.code), badge = opts.badge and opts.badge(card) or nil }
        end
        self.modal = Modals.cardList({
            title = self.titleFn,
            items = items,
            -- A card of the dialog's list was clicked: toggles it and updates the selection frames. i: card number.
            onItem = function(i)
                toggle(i)
                for itemIndex, item in ipairs(items) do item.selected = chosen[itemIndex] or false end
            end,
            buttons = {
                { label = "Confirm", enabled = valid, action = submit },
                -- Cancel button: finish selecting without choosing a card.
                { label = "Cancel", enabled = request.cancelable, action = function() respond(Protocol.cards(nil)) end },
            },
        })
        self.buttons = {}
    end
end

-- Handler for a core request: choose a number of cards. self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.card(self, request)
    local single = request.min == 1 and request.max == 1
    selection(self, request, {
        single = single,
        -- Title of the dialog. Returns a string.
        title = function()
            if request.min == request.max then return hintTitle(request, ("Select %d card%s"):format(request.min, request.min == 1 and "" or "s")) end
            return hintTitle(request, ("Select %d to %d cards"):format(request.min, request.max))
        end,
        -- True when the number of chosen cards is in range. chosen: indices of the chosen cards.
        valid = function(chosen) return #chosen >= request.min and #chosen <= request.max end,
    })
end

-- Handler for a core request: choose cards to tribute (their values must reach request.min). self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.tribute(self, request)
    selection(self, request, {
        -- Title of the dialog. Returns a string.
        title = function() return hintTitle(request, ("Select tribute(s): need %d"):format(request.min)) end,
        -- Badge text on a card: its tribute value when above 1. card: the card entry.
        badge = function(card) return card.releaseParam > 1 and ("x" .. card.releaseParam) or nil end,
        -- True when enough tribute value is chosen. chosen: indices of the chosen cards.
        valid = function(chosen)
            local total = 0
            for _, i in ipairs(chosen) do total = total + request.cards[i].releaseParam end
            return #chosen <= request.max and total >= request.min
        end,
    })
end

-- Handler for a core request: choose cards whose values add up to a total. self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.sum(self, request)
    selection(self, request, {
        -- Title of the dialog, with the running total. chosen: indices of the chosen cards.
        title = function(chosen)
            return hintTitle(request, "Select cards") .. (" (total %d / %d)"):format(sum.total(request, chosen), request.acc)
        end,
        -- Badge text on a card: its value in the sum. card: the card entry.
        badge = function(card) return tostring(card.param % Constants.SUM.VALUE_MODULO) end,
        -- True when the chosen cards form a valid sum. chosen: indices of the chosen cards.
        valid = function(chosen) return sum.isValid(request, chosen) end,
    })
end

-- Handler for a core request: deselect cards from a chosen list (or finish / cancel). self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.unselect(self, request)
    local respond = self.env.respond
    local items = {}
    for _, card in ipairs(request.cards) do
        items[#items + 1] = { code = card.code, caption = nameOf(card.code) }
    end
    for _, card in ipairs(request.selected) do
        items[#items + 1] = { code = card.code, caption = nameOf(card.code), selected = true }
    end
    self.modal = Modals.cardList({
        title = hintTitle(request, ("Select cards (%d to %d)"):format(request.min, request.max)),
        subtitle = #request.selected > 0 and "Click a selected card to unselect it." or nil,
        items = items,
        -- A card was clicked: sends its zero-based index to be deselected. i: card number (1-based).
        onItem = function(i) respond(Protocol.unselect(i - 1)) end,
        buttons = {
            -- Finish button: end an unselect-style selection with the current choices.
            { label = "Finish", enabled = request.finishable, action = function() respond(Protocol.unselect(nil)) end },
            -- Cancel button: back out of an unselect-style selection.
            { label = "Cancel", enabled = request.cancelable and not request.finishable, action = function() respond(Protocol.unselect(nil)) end },
        },
    })
end

-- Zone selection -----------------------------------------------------------------------------

-- Whether a zone can be chosen according to the core's zone mask. request: the request; controller, location, sequence: which zone.
local function placeAvailable(request, controller, location, sequence)
    if location == LOCATION.MZONE and sequence > Constants.ZONE.EMZ_LAST then return false end
    if location == LOCATION.SZONE and sequence > Constants.ZONE.SEQUENCE_MAX then return false end
    if location ~= LOCATION.MZONE and location ~= LOCATION.SZONE then return false end
    -- the core's zone mask: one byte per controller (own first), monster zones before spell/trap zones
    local PLACE = Constants.PLACE
    local bitIndex = (controller == request.player and 0 or PLACE.OPPONENT_SHIFT) + (location == LOCATION.SZONE and PLACE.SZONE_SHIFT or 0) + sequence
    return bit.band(request.flag, bit.lshift(1, bitIndex)) == 0
end

-- Builds the zone-choice prompt (place / disable-field requests). self: the prompt; request: the request (request.flag = mask of unavailable zones, request.count = zones to choose).
local function placePrompt(self, request)
    local respond = self.env.respond
    local chosen = {}

    -- Maps a clicked zone to the zone that is really available (the alternative slot when the first is taken). zone: { controller, location, sequence, alt }.
    local function resolve(zone)
        if placeAvailable(request, zone.controller, zone.location, zone.sequence) then return zone end
        if zone.alt and placeAvailable(request, zone.alt.controller, zone.alt.location, zone.alt.sequence) then
            return zone.alt
        end
    end

    -- Returns the position of a zone in the chosen list, or nil. zone: { controller, location, sequence }.
    local function indexOf(zone)
        for i, chosenZone in ipairs(chosen) do
            if chosenZone.controller == zone.controller and chosenZone.location == zone.location and chosenZone.sequence == zone.sequence then return i end
        end
    end

    self.title = request.kind == "disfield" and ("Select %d zone(s) to disable"):format(request.count)
        or ("Select %d zone%s"):format(request.count, request.count == 1 and "" or "s")

    -- How the board should highlight a zone: "selected", "selectable" or nil. controller, location, sequence: the zone.
    function self:zoneState(controller, location, sequence)
        if indexOf({ controller = controller, location = location, sequence = sequence }) then return "selected" end
        if placeAvailable(request, controller, location, sequence) then return "selectable" end
    end

    -- A zone was clicked: toggles it and answers once enough zones are chosen. zone: the board zone; returns true when handled.
    function self:clickZone(zone)
        local resolved = resolve(zone)
        if not resolved then return false end
        local i = indexOf(resolved)
        if i then
            table.remove(chosen, i)
        else
            chosen[#chosen + 1] = resolved
        end
        if #chosen == request.count then
            local places = {}
            for index, chosenZone in ipairs(chosen) do
                places[index] = { player = chosenZone.controller, location = chosenZone.location, sequence = chosenZone.sequence }
            end
            respond(Protocol.places(places))
        end
        return true
    end
end
handlers.place = placePrompt
handlers.disfield = placePrompt

-- Announcements ---------------------------------------------------------------------------

-- Handler for a core request: declare a monster type (race). self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.race(self, request)
    local respond = self.env.respond
    self.modal = Modals.mask({
        title = "Declare a Type", count = request.count,
        entries = Modals.maskEntries(text.raceNames, request.available),
        -- Mask confirmed: sends it to the core as a 64-bit number. mask: the chosen bits.
        onConfirm = function(mask) respond(Protocol.u64(mask)) end,
    })
end

-- Handler for a core request: declare an attribute. self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.attribute(self, request)
    local respond = self.env.respond
    self.modal = Modals.mask({
        title = "Declare an Attribute", count = request.count,
        entries = Modals.maskEntries(text.attributeNames, request.available),
        -- Mask confirmed: sends it to the core as a 32-bit number. mask: the chosen bits.
        onConfirm = function(mask) respond(Protocol.u32(mask)) end,
    })
end

-- Handler for a core request: choose a number from a list. self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.number(self, request)
    local respond = self.env.respond
    local options = {}
    for i, number in ipairs(request.options) do
        options[i] = { label = tostring(number), value = i - 1 }
    end
    self.modal = Modals.choice({
        title = "Declare a number", options = options,
        -- Answer chosen: sends the number v to the core.
        onChoose = function(value) respond(Protocol.integer(value)) end,
    })
end

-- Handler for a core request: declare a card name. self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.announce(self, request)
    local respond = self.env.respond
    self.modal = Modals.announceCard({
        opcodes = request.opcodes,
        -- Card chosen: sends its code to the core. code: card code.
        onChoose = function(code) respond(Protocol.integer(code)) end,
    })
end

-- Handler for a core request: rock-paper-scissors. self: the prompt being built (sets self.modal or the board hooks); request: the parsed request.
function handlers.rps(self, request)
    local respond = self.env.respond
    self.modal = Modals.choice({
        title = ("Player %d: Rock-Paper-Scissors"):format(request.player + 1),
        options = {
            { label = "Rock", value = Constants.RPS.ROCK }, { label = "Paper", value = Constants.RPS.PAPER },
            { label = "Scissors", value = Constants.RPS.SCISSORS },
        },
        -- Answer chosen: sends the number v to the core.
        onChoose = function(value) respond(Protocol.integer(value)) end,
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

--- Highlight state of a board zone (only zone-selection prompts override this).
---@param _controller PlayerIndex
---@param _location integer
---@param _sequence integer
---@return HighlightKind|nil
function Prompt:zoneState(_controller, _location, _sequence) end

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

--- Zone clicks are only meaningful for zone-selection prompts, which replace this.
---@param _zone Place The clicked zone
---@return boolean handled
function Prompt:clickZone(_zone) return false end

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
        title = "Other actions", options = options, width = Config.MODAL.CHOICE.WIDTH + 200,
        -- Orphan command chosen: closes the dialog and sends the response if one was chosen. response: protocol bytes or nil.
        onChoose = function(response)
            if self.modal then self.modal:destroy() self.modal = nil end
            if response then respond(response) end
        end,
    })
end

-- Writes the list of commands the core offered (and where each one landed on the board) to the duel log and, when
-- Config.DEV.LOG_ACTIONS is set, to the file Config.DEV.ACTION_LOG in the save folder. kind: "idle" / "battle".
function Prompt:logReport(kind)
    local log = self.env.log
    if log and #self.orphans > 0 then
        log(("[%s] %d command(s) belong to cards that are not on the board; see \"Other actions\""):format(kind, #self.orphans))
    end
    if Config.DEV.LOG_ACTIONS and love.filesystem and love.filesystem.append then
        local lines = { ("---- %s request for player %d ----"):format(kind, self.request.player) }
        for _, line in ipairs(self.report) do lines[#lines + 1] = line end
        love.filesystem.append(Config.DEV.ACTION_LOG, table.concat(lines, "\n") .. "\n")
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
