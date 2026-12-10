-- Developer tool: plays a duel through the real UI code (FlexLove widgets, prompts, modals) by "clicking" the
-- widgets that the scene says are clickable (scene:automation()), to catch errors in prompts/modals that the
-- headless autopilot cannot reach.
--   love . --uisim [steps]
local UI = require("src.ui.ui")
local ydk = require("src.engine.ydk")

-- Picks a random element of a list. rng: love.math random generator; list: non-empty array.
local function pick(rng, list) return list[rng:random(#list)] end

-- Entries of an action list that can be used right now. actions: list of { role, enabled, run }; role: optional filter.
local function usable(actions, role)
    local out = {}
    for _, action in ipairs(actions) do
        if action.enabled ~= false and (role == nil or action.role == role) then out[#out + 1] = action end
    end
    return out
end

-- Does one thing in an open modal dialog. actions: modal:automation(); rng: random generator; stuck: how many
-- steps nothing has changed. Returns true if it did something.
local function stepModal(actions, rng, stuck)
    local options = usable(actions, "option")
    if #options > 0 then pick(rng, options).run() return true end

    local confirm = usable(actions, "confirm")
    if #confirm > 0 then confirm[1].run() return true end

    local types = usable(actions, "type")
    local items = usable(actions, "item")
    if #items > 0 and stuck < 6 then
        items[(stuck % #items) + 1].run()
        return true
    end
    if #types > 0 then types[1].run() return true end

    local buttons = usable(actions, "button")
    if #buttons > 0 then buttons[1].run() return true end
    return false
end

local stats = { pileOpens = 0, pileResponses = 0 }

-- Does one thing on the duel board: answers the action menu, picks a zone / card, or presses a bar button.
-- out: scene:automation(); rng: random generator; stuck: steps without change; hasActions: the prompt is an idle
-- command request. Returns true if it did something.
local function stepBoard(out, rng, stuck, hasActions)
    if out.menu and #out.menu > 0 then
        pick(rng, out.menu).run()
        return true
    end
    if #out.zones > 0 then pick(rng, out.zones).run() return true end

    for _, button in ipairs(out.buttons) do
        if button.enabled and button.label == "Confirm" then button.run() return true end
    end

    if #out.cards > 0 and (not hasActions or rng:random(10) <= 7) and stuck < 8 then
        local card = pick(rng, out.cards)
        if card.pile then stats.pileOpens = stats.pileOpens + 1 end
        card.run()
        return true
    end

    local buttons = usable(out.buttons)
    if #buttons > 0 then pick(rng, buttons).run() return true end
    return false
end

-- Runs the simulation. switch: scene switcher from main.lua; steps: how many clicks to make at most.
return function(switch, steps)
    require("src.ui.sprite").animations = false -- nothing advances time here, so skip card animations
    local decks = ydk.list()
    local deck = assert(ydk.load(assert(decks[1], "no decks found")))
    local scene = switch("duel", require("src.game.session").hotseat(deck, deck))
    local plainRespond = scene.respond
    -- Counts the answers given from the pile browser (so the summary shows that path was exercised).
    function scene:respond(bytes)
        if self.pileModal then stats.pileResponses = stats.pileResponses + 1 end
        return plainRespond(self, bytes)
    end
    local rng = love.math.newRandomGenerator(11)

    local actions, stuck, last, notices, kinds, recent = 0, 0, nil, 0, {}, {}
    for _ = 1, steps do
        local match = scene.session
        if match.finished then break end

        -- Runs one simulated frame (UI update + scene update + draw) under xpcall so errors are reported rather than thrown.
        local ok, err = xpcall(function()
            UI.update(0.016)
            scene:update(0.016)
            UI.draw()
            local out = scene:automation()
            if out.curtain then scene:setCurtain(false) return end
            local request = match.request
            if request then
                kinds[request.kind] = (kinds[request.kind] or 0) + 1
                recent[#recent + 1] = ("%s min=%s max=%s fin=%s n=%s sel=%s"):format(request.kind,
                    tostring(request.min), tostring(request.max), tostring(request.finishable),
                    tostring(request.cards and #request.cards), tostring(request.selected and #request.selected))
                if #recent > 6 then table.remove(recent, 1) end
            end

            -- A new modal (e.g. a card reveal being dismissed) counts as progress.
            local signature = (request and (request.kind .. #match.log) or "none") .. tostring(out.modal ~= nil)
            stuck = (signature == last) and stuck + 1 or 0
            last = signature
            if match.notice then notices = notices + 1 end

            local did
            if out.modal then
                did = stepModal(out.modal, rng, stuck)
            else
                did = stepBoard(out, rng, stuck, scene.prompt and scene.prompt.actions ~= nil)
            end
            if not did then scene:keypressed("escape") end
            actions = actions + 1
        end, debug.traceback)
        if not ok then
            print("UI ERROR: " .. tostring(err))
            return
        end
        if stuck > 40 then
            print("STUCK on request: " .. tostring(scene.session.request and scene.session.request.kind))
            break
        end
    end

    local match = scene.session
    print(("ui actions=%d turn=%d finished=%s invalid-notices=%d pile-opens=%d pile-responses=%d"):format(
        actions, match.turn, tostring(match.finished), notices, stats.pileOpens, stats.pileResponses))
    for kind, count in pairs(kinds) do print("  " .. kind, count) end
    print("-- recent requests --")
    for _, line in ipairs(recent) do print(line) end
    for i = math.max(1, #match.log - 8), #match.log do print(match.log[i]) end
end
