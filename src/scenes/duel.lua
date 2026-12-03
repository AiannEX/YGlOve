-- The duel screen: board, hover info, log, action bar, and every modal that can appear.
local bit = require("bit")
local C = require("src.engine.constants")
local P = require("src.engine.protocol")
local db = require("src.engine.db")
local text = require("src.engine.text")
local Board = require("src.ui.board")
local Prompt = require("src.ui.prompt")
local Modals = require("src.ui.modals")
local gfx = require("src.ui.gfx")
local K = require("src.engine.luaconstants")

local DuelScene = {}
DuelScene.__index = DuelScene

local L = C.LOCATION
local D = K.DUEL
local PANEL_X = D.PANEL_X

-- Whether the player is asked about chaining effects; kept across duels until the program exits.
local chainEnabled = true

-- `session` is any object implementing the Session interface (see src/game/session.lua):
-- a local hotseat session, a hosted duel or a client view of a remote duel.
function DuelScene.new(switch, session)
    local self = setmetatable({}, DuelScene)
    self.switch = switch
    self.board = Board.new()
    self.session = session
    self.viewer = session.localPlayer or 0
    self.mx, self.my = 0, 0
    self.hotseatCurtain = session.localPlayer == nil

    self:refreshPrompt()
    return self
end

function DuelScene:destroy()
    self.session:destroy()
end

----------------------------------------------------------------------------------------------
-- Request handling
----------------------------------------------------------------------------------------------

function DuelScene:respond(bytes)
    self.session:respond(bytes)
    self:refreshPrompt()
end

function DuelScene:update()
    self.session:update()
    if self.session.version ~= self.seenVersion then self:refreshPrompt() end
end

function DuelScene:setChainMode(on)
    chainEnabled = on and true or false
end

function DuelScene:toggleChainMode()
    self:setChainMode(not chainEnabled)
    self.session:addLog(chainEnabled and "Chaining on: you will be asked to chain effects."
        or "Chaining off: optional chain windows are declined automatically.")
end

-- Builds the prompt for the pending request, silently answering requests that need no input.
function DuelScene:refreshPrompt()
    local session = self.session
    self.prompt, self.unsupported = nil, nil
    self.pileModal = nil

    while session.request do
        local request = session.request
        if request.kind == "chain" and not request.forced and not chainEnabled then
            session:respond(P.integer(K.RESPONSE.DECLINE))
        else
            local env = {
                snapshot = session.snapshot,
                respond = function(bytes) self:respond(bytes) end,
                setChainMode = function(on) self:setChainMode(on) end,
            }
            local prompt, autoBytes = Prompt.create(env, request)
            if prompt then
                self.prompt = prompt
                if session.localPlayer == nil and self.viewer ~= request.player then
                    self.viewer = request.player
                    self.curtain = self.hotseatCurtain
                end
                break
            end
            if autoBytes then
                session:addLog("(automatic " .. request.kind .. " response)")
                session:respond(autoBytes)
            else
                self.unsupported = request.kind
                break
            end
        end
    end
    self.seenVersion = session.version
end
----------------------------------------------------------------------------------------------
-- Drawing
----------------------------------------------------------------------------------------------

local function drawLP(session, snapshot, viewer)
    local S = D.LP
    local entries = {
        { player = 1 - viewer, y = S.TOP_Y },
        { player = viewer, y = S.BOTTOM_Y },
    }
    for _, e in ipairs(entries) do
        local lp = snapshot.players[e.player].lp
        love.graphics.setFont(gfx.font(S.NAME_FONT))
        gfx.color(K.COLOR.TEXT_DIM)
        love.graphics.print(("Player %d"):format(e.player + 1) .. (session.turnPlayer == e.player and "  *" or "")
            .. (session.localPlayer == e.player and "  (you)" or ""), S.X, e.y)
        love.graphics.setFont(gfx.font(S.VALUE_FONT))
        gfx.color(K.COLOR.LP_VALUE)
        love.graphics.print(tostring(math.max(lp, 0)), S.X, e.y + S.VALUE_DY)
    end
end

local function drawTurnInfo(session)
    local S = D.TURN
    love.graphics.setFont(gfx.font(S.FONT))
    gfx.color(K.COLOR.TEXT_BLURB)
    love.graphics.printf(("Turn %d"):format(session.turn), S.X, S.Y, S.W, "left")
    love.graphics.printf(session.phase and text.phaseNames[session.phase] or "", S.X, S.Y + S.LINE, S.W, "left")
    love.graphics.printf(("Player %d's turn"):format(session.turnPlayer + 1), S.X, S.Y + S.LINE * 2, S.W, "left")
end

local function drawChain(snapshot)
    if #snapshot.chain == 0 then return end
    local S = D.CHAIN
    love.graphics.setFont(gfx.font(S.FONT))
    gfx.color(K.COLOR.CHAIN_HEADING)
    love.graphics.print("Chain", S.X, S.Y)
    gfx.color(K.COLOR.TEXT_SOFT)
    for i, link in ipairs(snapshot.chain) do
        local name = link.info and link.info.name or ("#" .. link.code)
        love.graphics.printf(("%d. %s"):format(i, name), S.X, S.Y + i * S.LINE, S.W, "left")
    end
end

-- Card info panel (top right). `card` is a live field card when available (current ATK/DEF).
local function drawInfo(card, code)
    local S = D.INFO
    gfx.panel(PANEL_X, S.Y, S.W, S.H, S.ALPHA)
    if not code then
        love.graphics.setFont(gfx.font(S.PLACEHOLDER_FONT))
        gfx.color(K.COLOR.TEXT_FAINT)
        love.graphics.printf("Hover a card to see its details", PANEL_X + S.PAD, S.PLACEHOLDER_Y, S.W - S.PAD * 2, "center")
        return
    end
    local info = db.getCard(code)
    gfx.drawCardAt(code, PANEL_X + S.CARD_DX, S.CARD_CY, S.CARD_W, S.CARD_H)
    local x = PANEL_X + S.TEXT_DX
    gfx.color(K.COLOR.INFO_NAME)
    love.graphics.setFont(gfx.font(S.NAME_FONT))
    love.graphics.printf(info and info.name or ("#" .. code), x, S.NAME_Y, S.TEXT_W, "left")
    love.graphics.setFont(gfx.font(S.BODY_FONT))
    gfx.color(K.COLOR.TEXT_LIGHT)
    local lines = {}
    if info then
        lines[#lines + 1] = text.cardKind(info.type)
        if bit.band(info.type, C.TYPE.MONSTER) ~= 0 then
            lines[#lines + 1] = text.attributes(info.attribute) .. " / " .. text.races(info.race)
            if bit.band(info.type, C.TYPE.LINK) ~= 0 then
                lines[#lines + 1] = ("LINK-%d"):format(bit.band(info.level, K.CARD.LEVEL_MASK))
                lines[#lines + 1] = ("ATK %d"):format(card and card.attack or info.attack)
            else
                local lv = info.level
                if card and card.rank and card.rank > 0 then lv = card.rank
                elseif card and card.level then lv = card.level end
                local label = bit.band(info.type, C.TYPE.XYZ) ~= 0 and "Rank" or "Level"
                lines[#lines + 1] = ("%s %d"):format(label, lv or 0)
                lines[#lines + 1] = ("ATK %d / DEF %d"):format(
                    card and card.attack or info.attack, card and card.defense or info.defense)
            end
        end
    end
    love.graphics.printf(table.concat(lines, "\n"), x, S.STATS_Y, S.TEXT_W, "left")
    gfx.color(K.COLOR.INFO_DESC)
    love.graphics.printf(info and info.desc or "", PANEL_X + S.DESC_DX, S.DESC_Y, S.DESC_W, "left")
end

local function drawLog(session)
    local S = D.LOG
    gfx.panel(PANEL_X, S.Y, D.INFO.W, S.H, S.ALPHA)
    local f = gfx.font(S.FONT)
    love.graphics.setFont(f)
    local y = S.Y + S.H - S.PAD_BOTTOM
    for i = #session.log, 1, -1 do
        local line = session.log[i]
        local _, wrapped = f:getWrap(line, S.TEXT_W)
        local h = #wrapped * f:getHeight()
        y = y - h
        if y < S.MIN_Y then break end
        gfx.color(K.COLOR.LOG_TEXT)
        love.graphics.printf(line, PANEL_X + S.PAD_X, y, S.TEXT_W, "left")
    end
end

function DuelScene:actionBar(mx, my)
    local session, prompt = self.session, self.prompt
    local S = D.BAR
    local barW = PANEL_X - S.GAP_TO_PANEL
    gfx.color(K.COLOR.PANEL_FILL)
    love.graphics.rectangle("fill", 0, S.Y, barW, S.H)

    self.buttonRects = {}
    local title = prompt and prompt:getTitle() or ""
    if self.unsupported then title = "Unsupported request: " .. self.unsupported end
    if not prompt and session.waiting then title = "Waiting for the opponent..." end
    love.graphics.setFont(gfx.font(S.TITLE_FONT))
    gfx.color(K.COLOR.PROMPT_TITLE)
    love.graphics.printf(title, S.MARGIN, S.TITLE_Y, S.TITLE_W, "left")

    if session.notice then
        love.graphics.setFont(gfx.font(S.NOTICE_FONT))
        gfx.color(K.COLOR.NOTICE)
        love.graphics.print(session.notice, S.MARGIN, S.NOTICE_Y)
    end

    if prompt then
        local x = barW - S.MARGIN
        for i = #prompt.buttons, 1, -1 do
            local b = prompt.buttons[i]
            local enabled = b.enabled
            if type(enabled) == "function" then enabled = enabled() end
            x = x - S.BUTTON_W
            local rect = gfx.button(b.label, x, S.BUTTON_Y, S.BUTTON_W, S.BUTTON_H, enabled and true or false, mx, my, S.BUTTON_FONT)
            rect.button, rect.enabled = b, enabled
            self.buttonRects[#self.buttonRects + 1] = rect
            x = x - S.BUTTON_GAP
        end
    end
end

function DuelScene:draw()
    local session = self.session
    local snapshot = session.snapshot
    local mx, my = self.mx, self.my
    local prompt = self.prompt

    gfx.beginFrame()
    gfx.clear()
    local F = D.FIELD_BG
    gfx.color(K.COLOR.DUEL_FIELD)
    love.graphics.rectangle("fill", F.X, F.Y, F.W, F.H, F.RADIUS, F.RADIUS)

    local ctx = {
        cardState = function(card) return prompt and prompt:cardState(card) end,
        zoneState = function(c, l, s) return prompt and prompt:zoneState(c, l, s) end,
        pileState = function(c, l) return prompt and prompt:pileState(c, l) end,
    }
    self.board:draw(snapshot, self.viewer, ctx)
    drawLP(session, snapshot, self.viewer)
    drawTurnInfo(session)
    drawChain(snapshot)
    local CB = D.CHAIN_BUTTON
    self.chainRect = gfx.button(chainEnabled and "Chain: On" or "Chain: Off", CB.X, CB.Y, CB.W, CB.H, true, mx, my, CB.FONT)

    local modal = self:activeModal()
    local hover = (not modal) and self.board:hit(mx, my) or nil
    local hoverCard, hoverCode
    if hover and hover.card and Board.isVisible(hover.card, self.viewer) then
        hoverCard, hoverCode = hover.card, hover.card.code
    end
    if modal and modal.hoverCode then hoverCode = modal.hoverCode end
    drawInfo(hoverCard, hoverCode)
    drawLog(session)
    self:actionBar(mx, my)

    if prompt then prompt:drawOverlay(mx, my) end
    if modal then modal:draw(mx, my) end

    if session.finished or session.disconnected then self:drawResult(mx, my) end
    if self.curtain then self:drawCurtain() end
    gfx.endFrame()
end

function DuelScene:activeModal()
    if self.leaveModal then return self.leaveModal end
    if self.pileModal then return self.pileModal end
    if self.session.revealed and not self.session.finished then return self:revealModal() end
    return self.prompt and self.prompt.modal or nil
end

function DuelScene:revealModal()
    if not self.reveal or self.reveal.source ~= self.session.revealed then
        local items = {}
        for i, c in ipairs(self.session.revealed.cards) do
            items[i] = { code = c.code, caption = db.getName(c.code) or "" }
        end
        self.reveal = {
            source = self.session.revealed,
            modal = Modals.cardList({
                title = "Revealed cards", items = items, closeable = true,
                onClose = function() self.session.revealed = nil; self.reveal = nil end,
            }),
        }
    end
    return self.reveal.modal
end

function DuelScene:drawResult(mx, my)
    local R = D.RESULT
    gfx.color(K.COLOR.BLACK, R.OVERLAY_ALPHA)
    love.graphics.rectangle("fill", 0, 0, gfx.W, gfx.H)
    love.graphics.setFont(gfx.font(R.FONT))
    gfx.color(K.COLOR.RESULT_TITLE)
    local session = self.session
    local winner = session.winner
    local message
    if session.finished then
        if winner == nil or winner > 1 then
            message = "Draw"
        elseif session.localPlayer ~= nil then
            message = winner == session.localPlayer and "You win!" or "You lose"
        else
            message = ("Player %d wins!"):format(winner + 1)
        end
    else
        message = "Disconnected"
        love.graphics.setFont(gfx.font(R.DETAIL_FONT))
        gfx.color(K.COLOR.DISCONNECT)
        love.graphics.printf(session.disconnected, 0, R.DETAIL_Y, gfx.W, "center")
        love.graphics.setFont(gfx.font(R.FONT))
        gfx.color(K.COLOR.RESULT_TITLE)
    end
    love.graphics.printf(message, 0, R.TITLE_Y, gfx.W, "center")
    self.resultButton = gfx.button("Back to menu", gfx.W / 2 - R.BUTTON_W / 2, R.BUTTON_Y, R.BUTTON_W, R.BUTTON_H,
        true, mx, my, R.BUTTON_FONT)
end

function DuelScene:drawCurtain()
    local S = D.CURTAIN
    gfx.color(K.COLOR.CURTAIN_FILL)
    love.graphics.rectangle("fill", 0, 0, gfx.W, gfx.H)
    love.graphics.setFont(gfx.font(S.TITLE_FONT))
    gfx.color(K.COLOR.TITLE)
    love.graphics.printf(("Player %d"):format(self.viewer + 1), 0, S.TITLE_Y, gfx.W, "center")
    love.graphics.setFont(gfx.font(S.HINT_FONT))
    gfx.color(K.COLOR.TEXT_BLURB)
    love.graphics.printf("Pass the controls over, then click to continue", 0, S.HINT_Y, gfx.W, "center")
end

----------------------------------------------------------------------------------------------
-- Input
----------------------------------------------------------------------------------------------

function DuelScene:mousemoved(x, y)
    self.mx, self.my = gfx.toVirtual(x, y)
end

function DuelScene:openPile(hit)
    local p = hit.pile
    local prompt = self.prompt
    local actionable = prompt and prompt:pileState(p.controller, p.location) == "selectable"
    if not actionable then
        if p.location == L.DECK then return end
        if p.location == L.EXTRA and p.controller ~= self.viewer then return end
    end

    local names = { [L.GRAVE] = "Graveyard", [L.REMOVED] = "Banished", [L.EXTRA] = "Extra Deck", [L.DECK] = "Deck" }
    local cards = self.session.snapshot.players[p.controller][p.name]
    local items, entries = {}, {}
    for i = #cards, 1, -1 do
        local card = cards[i]
        local options = actionable and prompt:actionsFor(card) or nil
        -- The Deck is hidden information: only show the cards the player can actually use.
        if p.location ~= L.DECK or options then
            items[#items + 1] = {
                code = card.code, caption = db.getName(card.code) or "",
                enabled = (not actionable) or options ~= nil,
            }
            entries[#items] = options
        end
    end

    local function close() self.pileModal = nil end
    self.pileModal = Modals.cardList({
        title = ("Player %d - %s (%d)"):format(p.controller + 1, names[p.location], #items),
        subtitle = actionable and "Click a highlighted card to use it." or nil,
        items = items, closeable = true, onClose = close,
        onItem = actionable and function(i)
            local options = {}
            for k, option in ipairs(entries[i]) do options[k] = { label = option.label, value = option.response } end
            options[#options + 1] = { label = "Back", value = false }
            self.pileModal = Modals.choice({
                title = items[i].caption,
                options = options,
                onChoose = function(response)
                    if response then self:respond(response) else self:openPile(hit) end
                end,
            })
        end or nil,
    })
end

function DuelScene:mousepressed(px, py, button)
    local x, y = gfx.toVirtual(px, py)
    self.mx, self.my = x, y
    local session, prompt = self.session, self.prompt

    if self.curtain then self.curtain = false return end

    if session.finished or session.disconnected then
        if self.resultButton and gfx.inside(self.resultButton, x, y) then self.switch("menu") end
        return
    end

    local modal = self:activeModal()
    if modal then modal:mousepressed(x, y, button) return end

    if button == 1 and self.chainRect and gfx.inside(self.chainRect, x, y) then
        self:toggleChainMode()
        return
    end

    if prompt and prompt:mousepressed(x, y, button) then return end

    if button == 1 then
        for _, rect in ipairs(self.buttonRects or {}) do
            if rect.enabled and gfx.inside(rect, x, y) then rect.button.action() return end
        end
    end

    local hit = self.board:hit(x, y)
    if not hit then return end
    if button == 1 and prompt then
        if hit.card and prompt:clickCard(hit.card, x, y) then return end
        if hit.zone and prompt:clickZone(hit.zone) then return end
    end
    if hit.pile then self:openPile(hit) end
end

function DuelScene:wheelmoved(dx, dy)
    local modal = self:activeModal()
    if modal and modal.wheelmoved then modal:wheelmoved(dx, dy) end
end

function DuelScene:textinput(t)
    local modal = self:activeModal()
    if modal and modal.textinput then modal:textinput(t) end
end

function DuelScene:keypressed(key)
    local modal = self:activeModal()
    if modal and modal.keypressed then modal:keypressed(key) end
    if key == "c" and not modal and not self.curtain and not (self.session.finished or self.session.disconnected) then
        self:toggleChainMode()
    end
    if key == "escape" then
        if self.pileModal then self.pileModal = nil return end
        if self.leaveModal then self.leaveModal = nil return end
        self.leaveModal = Modals.choice({
            title = "Leave the duel?",
            options = { { label = "Keep playing", value = false }, { label = "Leave", value = true } },
            onChoose = function(leave)
                self.leaveModal = nil
                if leave then self.switch("menu") end
            end,
        })
    end
end

return DuelScene
