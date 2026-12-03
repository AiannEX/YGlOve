-- Turns a decoded core request into something the player can interact with:
-- highlighted cards/zones on the board, buttons, popup menus and modal dialogs.
--   local prompt = Prompt.create(env, request)   -- env = { snapshot =, respond = function(bytes) }
-- The duel scene calls cardState/zoneState while drawing, forwards clicks to clickCard/clickZone,
-- draws prompt.buttons in its action bar and draws prompt.modal (if any) on top.
local bit = require("bit")
local C = require("src.engine.constants")
local P = require("src.engine.protocol")
local db = require("src.engine.db")
local text = require("src.engine.text")
local sum = require("src.engine.sum")
local gfx = require("src.ui.gfx")
local K = require("src.engine.luaconstants")
local Modals = require("src.ui.modals")
local Autopilot = require("src.game.autopilot")

local L = C.LOCATION
local CMD = K.CMD

local Prompt = {}
Prompt.__index = Prompt

local function keyOf(c)
    return c.controller * K.KEY.CONTROLLER + c.location * K.KEY.LOCATION + c.sequence
end

-- Key of a pile (controller + location), for the piles that hold a card the player can act with.
local function pileKey(controller, location)
    return controller * K.KEY.PILE_CONTROLLER + location
end

local function nameOf(code)
    return (code and code ~= 0 and db.getName(code)) or "a card"
end

local function describe(desc, code)
    local s = text.describe(desc, db.getCard)
    if s then return s end
    return nil
end

local function hintTitle(request, fallback)
    local hint = request.hint
    local s = hint and hint.data ~= 0 and text.system(hint.data)
    return s or fallback
end

local function isOnBoard(c)
    return c.location == L.HAND or c.location == L.MZONE or c.location == L.SZONE
end

----------------------------------------------------------------------------------------------
-- Shared: action menus for idle/battle commands
----------------------------------------------------------------------------------------------

local function actionPrompt(self, requestKinds)
    self.actions = {}
    -- Cards that live in a pile (GY, banish, Extra Deck, Deck) are reached through the pile's modal.
    self.pileActions = {}
    local function add(items, category, label)
        for i, item in ipairs(items) do
            local key = keyOf(item)
            local list = self.actions[key] or {}
            self.actions[key] = list
            if not isOnBoard(item) then
                self.pileActions[pileKey(item.controller, item.location)] = true
            end
            local text_ = type(label) == "function" and label(item) or label
            list[#list + 1] = { label = text_, response = P.command(category, i - 1) }
        end
    end
    requestKinds(add)
end

local function activateLabel(item)
    local d = describe(item.desc, item.code)
    return d and ("Activate: " .. d) or "Activate"
end

----------------------------------------------------------------------------------------------
-- Handlers
----------------------------------------------------------------------------------------------

local handlers = {}

function handlers.idle(self, q)
    self.title = ("Player %d: choose an action"):format(q.player + 1)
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
        { label = "Battle Phase", enabled = q.toBattle, action = function() respond(P.command(CMD.IDLE.TO_BATTLE)) end },
        { label = "End Turn", enabled = q.toEnd, action = function() respond(P.command(CMD.IDLE.TO_END)) end },
        { label = "Shuffle Hand", enabled = q.canShuffle, action = function() respond(P.command(CMD.IDLE.SHUFFLE)) end },
    }
end

function handlers.battle(self, q)
    self.title = ("Player %d: Battle Phase"):format(q.player + 1)
    local snap = self.env.snapshot
    local opponentHasMonsters = #snap:cardsIn(1 - q.player, "mzone") > 0
    actionPrompt(self, function(add)
        add(q.attack, CMD.BATTLE.ATTACK, function(item)
            return (item.direct and not opponentHasMonsters) and "Direct Attack" or "Attack"
        end)
        add(q.activate, CMD.BATTLE.ACTIVATE, activateLabel)
    end)
    local respond = self.env.respond
    self.buttons = {
        { label = "Main Phase 2", enabled = q.toMain2, action = function() respond(P.command(CMD.BATTLE.TO_MAIN2)) end },
        { label = "End Turn", enabled = q.toEnd, action = function() respond(P.command(CMD.BATTLE.TO_END)) end },
    }
end

function handlers.effectyn(self, q)
    local respond = self.env.respond
    local d = describe(q.desc, q.code)
    self.modal = Modals.choice({
        title = "Activate effect?",
        text = nameOf(q.code) .. (d and ("\n" .. d) or ""),
        options = { { label = "Yes", value = 1 }, { label = "No", value = 0 } },
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

function handlers.yesno(self, q)
    local respond = self.env.respond
    self.modal = Modals.choice({
        title = "Question",
        text = describe(q.desc) or hintTitle(q, "Yes or no?"),
        options = { { label = "Yes", value = 1 }, { label = "No", value = 0 } },
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

function handlers.option(self, q)
    local respond = self.env.respond
    local options = {}
    for i, desc in ipairs(q.options) do
        options[i] = { label = describe(desc) or ("Option " .. i), value = i - 1 }
    end
    self.modal = Modals.choice({
        title = hintTitle(q, "Choose an option"),
        options = options,
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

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
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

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
        onItem = function(i) respond(P.integer(i - 1)) end,
        buttons = {
            { label = "Don't Chain", enabled = not q.forced, action = function() respond(P.integer(K.RESPONSE.DECLINE)) end },
            {
                label = "Chain Off", enabled = not q.forced,
                action = function()
                    if self.env.setChainMode then self.env.setChainMode(false) end
                    respond(P.integer(K.RESPONSE.DECLINE))
                end,
            },
        },
    })
end

-- Selection of cards shared by card / tribute / sum requests -------------------------------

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

    local function list()
        local out = {}
        for i = 1, #cards do
            if chosen[i] then out[#out + 1] = i end
        end
        return out
    end

    local function valid() return opts.valid(list()) end

    local function submit()
        local zeroBased = {}
        for i, index in ipairs(list()) do zeroBased[i] = index - 1 end
        respond(P.cards(zeroBased))
    end

    local function toggle(i)
        if opts.single then
            chosen = { [i] = true }
            if valid() then submit() end
            return
        end
        chosen[i] = not chosen[i] or nil
    end

    self.titleFn = function() return opts.title(list()) end
    self.title = self.titleFn()
    self.buttons = {
        { label = "Confirm", enabled = valid, action = submit },
    }
    if q.cancelable then
        self.buttons[#self.buttons + 1] = { label = "Cancel", enabled = true, action = function() respond(P.cards(nil)) end }
    end

    if onBoard then
        function self:cardState(card)
            local i = byKey[keyOf(card)]
            if not i then return nil end
            return chosen[i] and "selected" or "selectable"
        end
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
            onItem = function(i)
                toggle(i)
                for k, item in ipairs(items) do item.selected = chosen[k] or false end
            end,
            buttons = {
                { label = "Confirm", enabled = valid, action = submit },
                { label = "Cancel", enabled = q.cancelable, action = function() respond(P.cards(nil)) end },
            },
        })
        self.buttons = {}
    end
end

function handlers.card(self, q)
    local single = q.min == 1 and q.max == 1
    selection(self, q, {
        single = single,
        title = function()
            if q.min == q.max then return hintTitle(q, ("Select %d card%s"):format(q.min, q.min == 1 and "" or "s")) end
            return hintTitle(q, ("Select %d to %d cards"):format(q.min, q.max))
        end,
        valid = function(chosen) return #chosen >= q.min and #chosen <= q.max end,
    })
end

function handlers.tribute(self, q)
    selection(self, q, {
        title = function() return hintTitle(q, ("Select tribute(s): need %d"):format(q.min)) end,
        badge = function(c) return c.releaseParam > 1 and ("x" .. c.releaseParam) or nil end,
        valid = function(chosen)
            local total = 0
            for _, i in ipairs(chosen) do total = total + q.cards[i].releaseParam end
            return #chosen <= q.max and total >= q.min
        end,
    })
end

function handlers.sum(self, q)
    selection(self, q, {
        title = function(chosen)
            return hintTitle(q, "Select cards") .. (" (total %d / %d)"):format(sum.total(q, chosen), q.acc)
        end,
        badge = function(c) return tostring(c.param % K.SUM.VALUE_MODULO) end,
        valid = function(chosen) return sum.isValid(q, chosen) end,
    })
end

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
        onItem = function(i) respond(P.unselect(i - 1)) end,
        buttons = {
            { label = "Finish", enabled = q.finishable, action = function() respond(P.unselect(nil)) end },
            { label = "Cancel", enabled = q.cancelable and not q.finishable, action = function() respond(P.unselect(nil)) end },
        },
    })
end

-- Zone selection -----------------------------------------------------------------------------

local function placeAvailable(q, controller, location, sequence)
    if location == L.MZONE and sequence > K.ZONE.EMZ_LAST then return false end
    if location == L.SZONE and sequence > K.ZONE.SEQUENCE_MAX then return false end
    if location ~= L.MZONE and location ~= L.SZONE then return false end
    -- the core's zone mask: one byte per controller (own first), monster zones before spell/trap zones
    local P_ = K.PLACE
    local b = (controller == q.player and 0 or P_.OPPONENT_SHIFT) + (location == L.SZONE and P_.SZONE_SHIFT or 0) + sequence
    return bit.band(q.flag, bit.lshift(1, b)) == 0
end

local function placePrompt(self, q)
    local respond = self.env.respond
    local chosen = {}

    local function resolve(zone)
        if placeAvailable(q, zone.controller, zone.location, zone.sequence) then return zone end
        if zone.alt and placeAvailable(q, zone.alt.controller, zone.alt.location, zone.alt.sequence) then
            return zone.alt
        end
    end

    local function indexOf(z)
        for i, c in ipairs(chosen) do
            if c.controller == z.controller and c.location == z.location and c.sequence == z.sequence then return i end
        end
    end

    self.title = q.kind == "disfield" and ("Select %d zone(s) to disable"):format(q.count)
        or ("Select %d zone%s"):format(q.count, q.count == 1 and "" or "s")

    function self:zoneState(controller, location, sequence)
        if indexOf({ controller = controller, location = location, sequence = sequence }) then return "selected" end
        if placeAvailable(q, controller, location, sequence) then return "selectable" end
    end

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

function handlers.race(self, q)
    local respond = self.env.respond
    self.modal = Modals.mask({
        title = "Declare a Type", count = q.count,
        entries = Modals.maskEntries(text.raceNames, q.available),
        onConfirm = function(mask) respond(P.u64(mask)) end,
    })
end

function handlers.attribute(self, q)
    local respond = self.env.respond
    self.modal = Modals.mask({
        title = "Declare an Attribute", count = q.count,
        entries = Modals.maskEntries(text.attributeNames, q.available),
        onConfirm = function(mask) respond(P.u32(mask)) end,
    })
end

function handlers.number(self, q)
    local respond = self.env.respond
    local options = {}
    for i, n in ipairs(q.options) do
        options[i] = { label = tostring(n), value = i - 1 }
    end
    self.modal = Modals.choice({
        title = "Declare a number", options = options,
        onChoose = function(v) respond(P.integer(v)) end,
    })
end

function handlers.announce(self, q)
    local respond = self.env.respond
    self.modal = Modals.announceCard({
        opcodes = q.opcodes,
        onChoose = function(code) respond(P.integer(code)) end,
    })
end

function handlers.rps(self, q)
    local respond = self.env.respond
    self.modal = Modals.choice({
        title = ("Player %d: Rock-Paper-Scissors"):format(q.player + 1),
        options = {
            { label = "Rock", value = K.RPS.ROCK }, { label = "Paper", value = K.RPS.PAPER },
            { label = "Scissors", value = K.RPS.SCISSORS },
        },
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

function Prompt:getTitle()
    if self.titleFn then return self.titleFn() end
    return self.title
end

function Prompt:cardState(card)
    if self.actions and self.actions[keyOf(card)] then return "selectable" end
end

function Prompt:zoneState() end

-- Whether any card in this pile (controller, location) has an action the player can take.
function Prompt:pileState(controller, location)
    if self.pileActions and self.pileActions[pileKey(controller, location)] then return "selectable" end
end

-- The actions available for a card (list of { label, response }), or nil.
function Prompt:actionsFor(card)
    return self.actions and self.actions[keyOf(card)]
end

-- Returns true when the click was consumed.
function Prompt:clickCard(card, mx, my)
    local options = self.actions and self.actions[keyOf(card)]
    if not options then return false end
    self.menu = { options = options, x = mx, y = my, code = card.code }
    return true
end

function Prompt:clickZone() return false end

function Prompt:drawOverlay(mx, my)
    local menu = self.menu
    if not menu then return end
    local M = K.PROMPT.MENU
    local w, rowH = M.W, M.ROW_H
    local h = #menu.options * rowH + M.PAD * 2
    local x = math.min(menu.x, gfx.W - w - M.SCREEN_MARGIN)
    local y = math.max(M.SCREEN_MARGIN, math.min(menu.y - h / 2, gfx.H - h - M.SCREEN_MARGIN))
    gfx.panel(x, y, w, h, M.ALPHA)
    menu.rects = {}
    for i, option in ipairs(menu.options) do
        local rect = gfx.button(option.label, x + M.PAD, y + M.PAD + (i - 1) * rowH, w - M.PAD * 2, rowH - M.ROW_GAP,
            true, mx, my, M.FONT)
        rect.option = option
        menu.rects[i] = rect
    end
end

-- Handles clicks on the popup menu; returns true if consumed.
function Prompt:mousepressed(x, y, button)
    local menu = self.menu
    if not menu then return false end
    if button == 1 and menu.rects then
        for _, rect in ipairs(menu.rects) do
            if gfx.inside(rect, x, y) then
                self.menu = nil
                self.env.respond(rect.option.response)
                return true
            end
        end
    end
    self.menu = nil
    return true
end

return Prompt
