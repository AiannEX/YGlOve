-- Developer tool: plays a duel through the real UI code by simulating mouse clicks, to catch
-- errors in prompts/modals that the headless autopilot cannot reach.
--   love . --uisim [steps]
local gfx = require("src.ui.gfx")
local ydk = require("src.engine.ydk")

local function center(r) return r.x + r.w / 2, r.y + r.h / 2 end

local function click(scene, x, y)
    local wx, wy = gfx.toWindow(x, y)
    scene:mousepressed(wx, wy, 1)
end

local function clickRect(scene, rect) click(scene, center(rect)) end

local function enabledOf(b)
    local e = b.enabled
    if type(e) == "function" then e = e() end
    return e
end

local function pick(rng, list) return list[rng:random(#list)] end

-- Returns true if it did something.
local function stepModal(scene, modal, rng, stuck)
    if modal.buttons and modal.buttons[1] and modal.buttons[1].option then -- Modals.choice
        local options = {}
        for _, r in ipairs(modal.buttons) do
            if r.option.enabled ~= false then options[#options + 1] = r end
        end
        clickRect(scene, pick(rng, options))
        return true
    end
    if modal.confirm and modal.rects then -- Modals.mask
        if modal.confirm.enabled then clickRect(scene, modal.confirm) return true end
        clickRect(scene, modal.rects[(stuck % #modal.rects) + 1])
        return true
    end
    if modal.query ~= nil then -- Modals.announceCard
        if #modal.results > 0 then clickRect(scene, modal.rects[1]) return true end
        modal:textinput("a")
        modal:textinput("e")
        return true
    end
    -- Modals.cardList
    local buttons = {}
    for _, r in ipairs(modal.buttonRects) do
        if r.enabled then buttons[#buttons + 1] = r end
    end
    for _, r in ipairs(buttons) do
        if r.button.label == "Confirm" or r.button.label == "Finish" then clickRect(scene, r) return true end
    end
    if #modal.itemRects > 0 and stuck < 6 then
        local open = {}
        for _, r in ipairs(modal.itemRects) do
            local item = modal.items[r.index]
            if not item.selected and item.enabled ~= false then open[#open + 1] = r end
        end
        if #open > 0 then
            clickRect(scene, open[(stuck % #open) + 1])
            return true
        end
    end
    if #buttons > 0 then clickRect(scene, buttons[1]) return true end
    return false
end

local stats = { pileOpens = 0, pileResponses = 0 }

local function stepBoard(scene, rng, stuck)
    local prompt = scene.prompt
    if not prompt then return false end

    if prompt.menu and prompt.menu.rects then
        clickRect(scene, pick(rng, prompt.menu.rects))
        return true
    end

    local pileRects = {}
    local cards, zones = {}, {}
    for _, t in ipairs(scene.board.targets) do
        if t.card and prompt:cardState(t.card) == "selectable" then cards[#cards + 1] = t.rect end
        if t.pile and prompt:pileState(t.pile.controller, t.pile.location) == "selectable" then
            cards[#cards + 1] = t.rect
            pileRects[t.rect] = true
        end
        if t.zone then
            local z = t.zone
            local s = prompt:zoneState(z.controller, z.location, z.sequence)
                or (z.alt and prompt:zoneState(z.alt.controller, z.alt.location, z.alt.sequence))
            if s == "selectable" then zones[#zones + 1] = t.rect end
        end
    end

    if #zones > 0 then clickRect(scene, pick(rng, zones)) return true end

    for _, b in ipairs(scene.buttonRects or {}) do
        if enabledOf(b.button) and (b.button.label == "Confirm") then clickRect(scene, b) return true end
    end

    if #cards > 0 and (prompt.actions == nil or rng:random(10) <= 7) and stuck < 8 then
        local rect = pick(rng, cards)
        if pileRects[rect] then stats.pileOpens = stats.pileOpens + 1 end
        clickRect(scene, rect)
        return true
    end

    local buttons = {}
    for _, b in ipairs(scene.buttonRects or {}) do
        if enabledOf(b.button) then buttons[#buttons + 1] = b end
    end
    if #buttons > 0 then clickRect(scene, pick(rng, buttons)) return true end
    return false
end

return function(switch, steps)
    require("src.ui.anim").enabled = false -- nothing advances time here, so skip card animations
    local decks = ydk.list()
    local deck = assert(ydk.load(assert(decks[1], "no decks found")))
    local scene = switch("duel", require("src.game.session").hotseat(deck, deck))
    local plainRespond = scene.respond
    function scene:respond(bytes)
        if self.pileModal then stats.pileResponses = stats.pileResponses + 1 end
        return plainRespond(self, bytes)
    end
    local rng = love.math.newRandomGenerator(11)

    local actions, stuck, last, notices, kinds, recent = 0, 0, nil, 0, {}, {}
    for _ = 1, steps do
        local match = scene.session
        if match.finished then break end

        local ok, err = xpcall(function()
            scene:draw()
            if scene.curtain then click(scene, 10, 10) return end
            local request = match.request
            if request then
                kinds[request.kind] = (kinds[request.kind] or 0) + 1
                recent[#recent + 1] = ("%s min=%s max=%s fin=%s n=%s sel=%s"):format(request.kind,
                    tostring(request.min), tostring(request.max), tostring(request.finishable),
                    tostring(request.cards and #request.cards), tostring(request.selected and #request.selected))
                if #recent > 6 then table.remove(recent, 1) end
            end

            local modal = scene:activeModal()
            -- A new modal (e.g. a card reveal being dismissed) counts as progress.
            local signature = (request and (request.kind .. #match.log) or "none") .. tostring(modal)
            stuck = (signature == last) and stuck + 1 or 0
            last = signature
            if match.notice then notices = notices + 1 end

            local did
            if modal then did = stepModal(scene, modal, rng, stuck) else did = stepBoard(scene, rng, stuck) end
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
    for kind, n in pairs(kinds) do print("  " .. kind, n) end
    print("-- recent requests --")
    for _, line in ipairs(recent) do print(line) end
    for i = math.max(1, #match.log - 8), #match.log do print(match.log[i]) end
end
